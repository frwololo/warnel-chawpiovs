# Multiplayer version of the stack synchronization layer, see StackSync.gd.
#
# Desync diagnostics and recovery:
# - fingerprint check: after each stack object, every client sends the master a
#   fingerprint of its state; the master compares them and schedules a resync
#   check on mismatch
# - insert journal: each client records its stack insertions; on a mismatch the
#   master collects all journals and logs where the clients diverged
# - resync: when the stack is idle everywhere, the master compares full board
#   states (logs only for now)
# - state dump (F9): every client logs its state and sends it to the master
extends "res://src/wc/ScriptingEngine/StackSync.gd"

#Insert journal: a debug record of every stack insertion on this client.
#When the master detects a fingerprint mismatch, it collects all journals
#and logs the first insertion where clients diverged, with the source
#of that insertion (local, network, yielded, signal, sequence...)
const INSERT_JOURNAL_MAX_SIZE := 300
const STATE_DUMP_JOURNAL_TAIL := 15

var _insert_journal := []
var _journals_received := {}
var _journal_diff_requested := false
var _last_reported_divergence_uid := -1

#0: no resync, 1: scheduled, 2: board status sent to the master
var _resync_scheduled = 0
var _force_resync_timer = 0.0

#fingerprints and board statuses received by the master, by checksum then client id
var _acks := {}

#Token state (damage, threat, counters... on every card) after each of the last
#TOKEN_SNAPSHOTS_MAX stack objects, by stack uid. Only its hash goes into the
#fingerprint; the full state is sent to the master when it asks for journals, so
#the desync report can say which cards differ.
const TOKEN_SNAPSHOTS_MAX := 30
var _token_snapshots := {}
var _token_snapshot_uids := []
var _token_snapshots_received := {}

func is_multiplayer() -> bool:
	return true


###
### Hooks
###

func on_stack_insert(stack_event, pos) -> void:
	_journal_insert(stack_event, pos)

func on_process(delta: float) -> bool:
	#resync is supposed to happened but might get stuck here
	if _resync_scheduled:
		_force_resync_timer += delta
		if _force_resync_timer > 5:
			attempt_resync()
			return true
	return false

func on_process_idle() -> bool:
	#nothing on the stack and we're aware of a desync, attempt to fix
	if _resync_scheduled:
		if _resync_scheduled == 1:
			attempt_resync()
		return true
	return false

func reset() -> void:
	.reset()
	_clear_queued_manual_requests()
	if _resync_scheduled:
		cfc.LOG("error in stack reset: resync was scheduled: " + str(_resync_scheduled))
	_resync_scheduled = 0
	_force_resync_timer = 0.0
	_acks = {}
	_token_snapshots = {}
	_token_snapshot_uids = []
	_token_snapshots_received = {}
	_insert_journal = []
	_journals_received = {}
	_journal_diff_requested = false
	_last_reported_divergence_uid = -1



###
### Manual plays that meet another player's action
###
#A player chooses the costs and targets of a card while another player's
#card or ability resolves. When they clicked ok, their play used to be
#dropped: the stack refused manual scripts while it was busy, and the master
#rejected them while another client was busy or an interrupt window was
#open. They wait here instead, and are sent again once the game is idle, if
#what they paid with and targeted did not change in between

#false: such plays are dropped, as in single player
const QUEUE_BLOCKED_MANUAL_PLAYS := true
const MANUAL_RETRY_DELAY_MSEC := 300
#after that long, the play is dropped
const MANUAL_QUEUE_TIMEOUT_MSEC := 60000

var _queued_manual_requests := []
#manual requests sent to the master, by checksum: sent again if the master
#rejected them because the game was busy
var _sent_manual_requests := {}
#the queued request being sent again: if it waits again, it keeps its place
#and its start time. {} when none (Godot 3 can't compare a Dictionary to null)
var _retrying_manual_request := {}
var _next_manual_retry_msec := 0

func queue_blocked_manual_request(yield_data, reason, entry := {}) -> bool:
	if !QUEUE_BLOCKED_MANUAL_PLAYS or !the_stack.sync_enabled:
		return false
	var is_retry = false
	if entry.empty() and !_retrying_manual_request.empty():
		entry = _retrying_manual_request
		is_retry = true
	if entry.empty():
		entry = _new_manual_request_entry(yield_data)
	if entry["answers_own_window"]:
		return false
	if OS.get_ticks_msec() - entry["queued_msec"] > MANUAL_QUEUE_TIMEOUT_MSEC:
		cfc.LOG("manual request dropped, waited too long: " + str(yield_data["checksum"]))
		return false
	var changes = _manual_request_changes(entry)
	if changes:
		cfc.LOG("manual request dropped (" + changes + "): " + str(yield_data["checksum"]))
		return false
	if is_retry:
		#keeps its place at the front
		_queued_manual_requests.push_front(entry)
	else:
		_queued_manual_requests.append(entry)
	_next_manual_retry_msec = OS.get_ticks_msec() + MANUAL_RETRY_DELAY_MSEC
	the_stack.display_debug("manual request waits (" + reason + "): " + str(yield_data["checksum"]))
	return true

func on_manual_request_sent(checksum, yield_data) -> void:
	var entry = _retrying_manual_request
	if entry.empty():
		entry = _new_manual_request_entry(yield_data)
	_sent_manual_requests[checksum] = entry

func take_sent_manual_request(checksum, owner_uid) -> Dictionary:
	var result = _sent_manual_requests.get(checksum, {})
	for key in _sent_manual_requests.keys():
		var sceng = _sent_manual_requests[key]["yield_data"]["sceng"]
		if key == checksum or !is_instance_valid(sceng) or !is_instance_valid(sceng.owner) \
				or guidMaster.get_guid(sceng.owner) == owner_uid:
			_sent_manual_requests.erase(key)
	return result

func process_queued_manual_requests() -> void:
	if _queued_manual_requests.empty():
		return
	var now = OS.get_ticks_msec()
	#drop what can no longer be played as chosen
	for entry in _queued_manual_requests.duplicate():
		var yield_data = entry["yield_data"]
		var changes = _manual_request_changes(entry)
		if !changes and now - entry["queued_msec"] > MANUAL_QUEUE_TIMEOUT_MSEC:
			changes = "waited too long"
		if changes:
			cfc.LOG("manual request dropped (" + changes + "): " + str(yield_data["checksum"]))
			_queued_manual_requests.erase(entry)
			if is_instance_valid(yield_data["sceng"]):
				the_stack.display_stack_error_for_card(yield_data["sceng"].owner)
				the_stack.release_manual_request_locks(yield_data["sceng"])
	if _queued_manual_requests.empty() or now < _next_manual_retry_msec:
		return
	if !_can_send_queued_manual_request():
		return
	var entry = _queued_manual_requests.pop_front()
	var yield_data = entry["yield_data"]
	the_stack.display_debug("sending waiting manual request again: " + str(yield_data["checksum"]))
	_retrying_manual_request = entry
	the_stack.create_and_add_script(
		yield_data["sceng"],
		yield_data["run_type"],
		yield_data["trigger"],
		yield_data["trigger_details"],
		yield_data["action_name"] ,
		yield_data["checksum"] )
	_retrying_manual_request = {}

func _new_manual_request_entry(yield_data) -> Dictionary:
	var sceng = yield_data["sceng"]
	return {
		"yield_data": yield_data,
		"queued_msec": OS.get_ticks_msec(),
		"step": gameData.phaseContainer.current_step if is_instance_valid(gameData.phaseContainer) else -1,
		#a card played to answer this player's own interrupt window
		#belongs to that window: it is not played later as a normal card
		"answers_own_window": (the_stack.interrupting_hero_id in gameData.get_my_heroes()) \
				and !the_stack.get_allowed_interrupting_cards().empty(),
		"snapshot": _manual_request_snapshot(sceng),
	}

#where the cards the play depends on are: the card itself, what pays for it,
#its targets
func _manual_request_snapshot(sceng) -> Array:
	var result = []
	var objects = [sceng.owner]
	for prepaid in sceng.network_prepaid:
		objects += prepaid.get("subjects", [])
	for object in objects:
		if typeof(object) != TYPE_OBJECT or !is_instance_valid(object):
			continue
		if !object.has_method("get_state_exec") or !("_is_exhausted" in object):
			continue
		result.append({
			"card": object,
			"parent": object.get_parent(),
			"exhausted": object._is_exhausted,
		})
	return result

#"" if nothing the play depends on changed, otherwise what changed
func _manual_request_changes(entry) -> String:
	var sceng = entry["yield_data"]["sceng"]
	if !is_instance_valid(sceng) or !is_instance_valid(sceng.owner):
		return "the card is gone"
	if is_instance_valid(gameData.phaseContainer) and gameData.phaseContainer.current_step != entry["step"]:
		return "the step changed"
	for item in entry["snapshot"]:
		var card = item["card"]
		if !is_instance_valid(card):
			return "a card it uses is gone"
		if card.get_parent() != item["parent"]:
			return card.canonical_name + " moved"
		if card._is_exhausted != item["exhausted"]:
			return card.canonical_name + " was exhausted or readied"
	return ""

#nothing is resolving or waiting, here or (as far as this client knows) on
#the other clients: what the master checks before accepting a manual play
func _can_send_queued_manual_request() -> bool:
	var RUN_MODE = the_stack.RUN_MODE
	if !the_stack.run_mode in [RUN_MODE.NOTHING_TO_RUN, RUN_MODE.PENDING_USER_INTERACTION]:
		return false
	if the_stack.is_interrupt_mode() or !the_stack.get_allowed_interrupting_cards().empty():
		return false
	#(an event waiting for an enemy activation doesn't count: the players
	#may play during that activation)
	if (!the_stack.stack.empty() and !the_stack.is_back_held()) or !the_stack._pending_flush.empty():
		return false
	if the_stack.inbox.has(StackInbox.LOCAL) or the_stack.inbox.has(StackInbox.NETWORK):
		return false
	if the_stack.my_script_requests_pending_execution > 0 or !the_stack.pending_interaction_checksums.empty():
		return false
	if gameData.get_sequence_scripts() or gameData.flow_blocks_new_action():
		return false
	for network_id in the_stack.all_clients_status.keys():
		if network_id == cfc.get_network_unique_id():
			continue
		if !the_stack.get_client_status(network_id, "run_mode") in [RUN_MODE.NOTHING_TO_RUN, RUN_MODE.PENDING_USER_INTERACTION]:
			return false
	return true

func _clear_queued_manual_requests():
	for entry in _queued_manual_requests:
		the_stack.release_manual_request_locks(entry["yield_data"]["sceng"])
	_queued_manual_requests = []
	_sent_manual_requests = {}
	_retrying_manual_request = {}

###
### Incoming network events
###

#returns "" if the event can be applied now, otherwise what we're waiting for
func get_network_event_wait_reason(ev) -> String:
	if ev.requester == cfc.get_network_unique_id() or !the_stack.sync_enabled:
		return ""
	if is_resume_for_unknown_manual_interaction(ev):
		return ""
	if the_stack.run_mode != ev.expected_run_mode:
		return "run_mode " + the_stack.RunModeStr[ev.expected_run_mode]
	if ev.type == "add_stack_object" and _requires_matching_interaction_point(ev):
		if !the_stack.pending_interaction_checksums.has(ev.checksum):
			return "interaction point " + str(ev.checksum)
	return ""

#A script decided by another client (defender choice, multiple choice,
#optional confirmation, targeting...) can only be applied once this client has
#itself reached that same decision point, which it signals by registering the
#same checksum in set_pending_network_interaction.
#Matching run_mode alone is not enough: PENDING_USER_INTERACTION is also the
#run_mode of an interrupt check. Without this, Whirlwind's attack decision from
#the defending client got inserted on the master while the master was still
#resolving Whirlwind's forced interrupt, and the master later waited forever
#for a decision it had already consumed.
#
#Excluded, because the other clients never register a checksum for them:
# - player-initiated plays ("manual", "manual_override")
# - interrupts and responses played during an interrupt window: the other clients
#   are already stopped by the interrupt check itself (e.g. "interrupt - Stampede")
func _requires_matching_interaction_point(ev) -> bool:
	var trigger = str(ev.details.get("trigger", ""))
	for prefix in ["manual", "interrupt", "response"]:
		if trigger.begins_with(prefix):
			return false
	var remote_trigger_details = ev.details.get("remote_trigger_details", {})
	if typeof(remote_trigger_details) == TYPE_DICTIONARY \
			and remote_trigger_details.get("is_interrupt_or_response", false):
		return false
	return true


###
### Fingerprint check
###

#Sanity check: every client sends the master a fingerprint of the state after
#each stack object it executes, the master compares them.
#tokens_hash catches state that diverges while the event order stays identical
#(e.g. a card dying on one client only because its damage already differed)
func on_script_flushed(stack_object) -> void:
	var uid = stack_object.stack_uid
	var owner_guid = 0
	var owner_name = ""
	var owner = stack_object.get_owner()
	if owner:
		owner_guid = guidMaster.get_guid(owner)
		owner_name = owner.canonical_name
	var fingerprint = {
		"uid": uid, 
		"task_name": stack_object.get_first_task_name(),
		"rng": cfc.game_rng.state,
		"owner_guid": owner_guid,
		"owner_name": owner_name,
		"all_guids_hash": guidMaster.get_guids_check_data(true)
	}
	var tokens_state = _get_tokens_state()
	_store_token_snapshot(uid, tokens_state)
	fingerprint["tokens_hash"] = WCUtils.ordered_hash(tokens_state)
	cfc._rpc_id(self, 1, "master_check_fingerprint", fingerprint)

#{guid: {token_name: count}} for every card that currently has tokens
func _get_tokens_state() -> Dictionary:
	var state := {}
	for guid in guidMaster.guid_to_object:
		#ghost cards: created on each client's own schedule
		if guidMaster.is_local_guid(guid):
			continue
		var object = guidMaster.guid_to_object[guid]
		if typeof(object) != TYPE_OBJECT or !is_instance_valid(object) or !("tokens" in object):
			continue
		var drawer = object.tokens
		if !is_instance_valid(drawer) or !drawer.has_method("get_all_tokens"):
			continue
		var card_tokens := {}
		var all_tokens = drawer.get_all_tokens()
		for token_name in all_tokens:
			var count = all_tokens[token_name].get_count()
			if count:
				card_tokens[token_name] = count
		if card_tokens:
			state[guid] = card_tokens
	return state

func _store_token_snapshot(uid, tokens_state:Dictionary) -> void:
	_token_snapshots[uid] = tokens_state
	_token_snapshot_uids.append(uid)
	while _token_snapshot_uids.size() > TOKEN_SNAPSHOTS_MAX:
		_token_snapshots.erase(_token_snapshot_uids.pop_front())

master func master_check_fingerprint(fingerprint):
	var uid = fingerprint.uid
	var checksum = "fingerprint_" + str(uid)
	var acks = _acks.get(checksum, {})
	var client_id = cfc.get_rpc_sender_id()
	acks[client_id] = fingerprint
	_acks[checksum] = acks
	if acks.size() == gameData.network_players.size():
		var my_network_id = cfc.get_network_unique_id()
		var my_status = acks[my_network_id]
		var mismatch = false
		for k in acks:
			var other_status = acks[k]
			if !(WCUtils.json_equal(my_status, other_status)):
				mismatch = true
				cfc.LOG("{error} Desync at fingerprint Step", true)
				the_stack.record_sync_problem("desync at fingerprint uid " + str(my_status.get("uid", "?")))
				cfc.LOG("My Status:", true)
				cfc.LOG_DICT(my_status, true)
				cfc.LOG("Their Status:{" +str(k) +"}", true)
				cfc.LOG_DICT(other_status, true)
				the_stack.record_sync_problem_detail(_fingerprint_diff(my_status, other_status, k))
				cfc._rpc(self,"clients_schedule_resync")
		_acks.erase(checksum)
		if mismatch:
			master_request_insert_journals(uid)


#the fingerprint fields that differ between the master and client_id
func _fingerprint_diff(my_status:Dictionary, other_status:Dictionary, client_id) -> String:
	var lines = ["{desync} fingerprint uid " + str(my_status.get("uid", "?")) \
		+ " (" + str(my_status.get("task_name", "")) + " of " + str(my_status.get("owner_name", "")) \
		+ "), master vs client " + str(client_id) + ":"]
	var keys = {}
	for key in my_status:
		keys[key] = true
	for key in other_status:
		keys[key] = true
	for key in keys:
		var mine = my_status.get(key, null)
		var theirs = other_status.get(key, null)
		if !WCUtils.json_equal(mine, theirs):
			lines.append("   " + str(key) + ": " + to_json(mine) + " vs " + to_json(theirs))
	return PoolStringArray(lines).join("\n")

###
### Resync
###

remotesync func clients_schedule_resync():
	_resync_scheduled = 1

#a desync happened, we're going to try and fix it when the stack is idle everywhere
func attempt_resync():
	var board_status = gameData.save_gamedata()	
	_resync_scheduled =  2
	cfc._rpc_id(self, 1, "master_resync", board_status)

remotesync func clients_resync_attempted():
	_resync_scheduled = 0
	_force_resync_timer = 0.0
	_journal_diff_requested = false

master func master_resync(board_status):
	var checksum = "resync"
	var acks = _acks.get(checksum, {})
	var client_id = cfc.get_rpc_sender_id()
	acks[client_id] = board_status
	_acks[checksum] = acks
	var _error_msg = ""
	if acks.size() == gameData.network_players.size():
		var my_network_id = cfc.get_network_unique_id()
		var my_status = acks[my_network_id]
		var needs_reload = false
		for k in acks:
			var other_status = acks[k]
			if !(WCUtils.json_equal(my_status, other_status)):
				_error_msg = JSON.print({"my_status": my_status, "their_status" : other_status})
				needs_reload = true					
		_acks.erase(checksum)

		if needs_reload:
			cfc.LOG("{error} desync confirmed, should attempt to resync, but not doing it because of bugs", true)
#			if gameData.testSuite:
#				gameData.testSuite.force_fail_current_test("clients out of sync" + error_msg )
#			else:			
#				gameData.load_gamedata(my_status)	
		else:
			cfc.LOG("{warning} There was a desync but everything seems in order right now, won't do anything", true)
			
		cfc._rpc(self,"clients_resync_attempted")


###
### Insert journal
###


#records one stack insertion. Only "key" and "pos" are compared between clients,
#the rest is context to help understand why the insertion happened when it did
func _journal_insert(stackEvent, pos):
	var owner = stackEvent.get_owner()
	var owner_guid = ""
	var owner_name = ""
	if is_instance_valid(owner):
		owner_guid = guidMaster.get_guid(owner)
		var canonical_name = owner.get("canonical_name")
		if canonical_name:
			owner_name = str(canonical_name)

	var task_name = ""
	if stackEvent.interrupt_marker:
		task_name = "<interrupt_marker>"
	elif stackEvent.context_marker:
		task_name = "<context:" + str(_journal_context_name(stackEvent)) + ">"
	else:
		task_name = str(stackEvent.get_first_task_name())

	var step_name = ""
	if gameData.phaseContainer and is_instance_valid(gameData.phaseContainer):
		step_name = gameData.phaseContainer.get_current_phase_name()

	var entry = {
		#compared between clients
		"uid": stackEvent.stack_uid,
		"key": task_name + "@" + owner_guid,
		"pos": pos,
		#context, for humans
		"owner_name": owner_name,
		"trigger": str(stackEvent.get_trigger()),
		"source": _journal_source(stackEvent),
		"stack_size": the_stack.stack.size(),
		"run_mode": the_stack.RunModeStr[the_stack.run_mode],
		"interrupt_mode": the_stack.InterruptModeStr[the_stack.interrupt_mode],
		"step": step_name,
		"frame": Engine.get_frames_drawn(),
	}
	_insert_journal.append(entry)
	if _insert_journal.size() > INSERT_JOURNAL_MAX_SIZE:
		_insert_journal.pop_front()

func _journal_context_name(stackEvent):
	if "task" in stackEvent and stackEvent.task and stackEvent.task.has_method("get_property"):
		return stackEvent.task.get_property("context_name")
	return ""

#where an insertion comes from: "local" (triggered by this client's own simulation),
#"network" (script received from the master), "yielded" (deferred by create_and_add_script),
#with "/signal" or "/sequence" suffixes when relevant
func _journal_source(stackEvent) -> String:
	if stackEvent.interrupt_marker or stackEvent.context_marker:
		return "marker"
	var source = the_stack._insert_source if the_stack._insert_source else "local"
	if stackEvent is SignalStackScript:
		return source + "/signal"
	var sceng = stackEvent.get_sceng()
	if sceng:
		var details = sceng.trigger_details
		if typeof(details) == TYPE_DICTIONARY:
			var additional = details.get("additional_script_definition", {})
			if typeof(additional) == TYPE_DICTIONARY and additional.get("is_sequence", false):
				return source + "/sequence"
	return source

#master only: ask all clients for their journal, once per desync
func master_request_insert_journals(fingerprint_uid):
	if _journal_diff_requested:
		return
	_journal_diff_requested = true
	_journals_received = {}
	cfc._rpc(self, "clients_send_insert_journal", fingerprint_uid)

remotesync func clients_send_insert_journal(fingerprint_uid):
	#always a dictionary (never null) so that cfc._rpc_id doesn't drop the argument
	var tokens = {
		"available": _token_snapshots.has(fingerprint_uid),
		"state": _token_snapshots.get(fingerprint_uid, {}),
	}
	cfc._rpc_id(self, 1, "master_receive_insert_journal", fingerprint_uid, _insert_journal, tokens)

master func master_receive_insert_journal(fingerprint_uid, journal, tokens := {}):
	var client_id = cfc.get_rpc_sender_id()
	_journals_received[client_id] = journal
	_token_snapshots_received[client_id] = tokens
	if _journals_received.size() < gameData.network_players.size():
		return
	var journals = _journals_received
	var token_snapshots = _token_snapshots_received
	_journals_received = {}
	_token_snapshots_received = {}
	var report = _diff_insert_journals(fingerprint_uid, journals)
	cfc.LOG(report, true)
	var tokens_report = _diff_token_snapshots(fingerprint_uid, token_snapshots)
	cfc.LOG(tokens_report, true)
	the_stack.record_sync_problem_detail(report)
	the_stack.record_sync_problem_detail(tokens_report)

#lists the cards whose tokens differ between clients after stack object uid
func _diff_token_snapshots(uid, snapshots:Dictionary) -> String:
	var reference_id = cfc.get_network_unique_id()
	if !snapshots.has(reference_id):
		reference_id = snapshots.keys()[0]
	var ref = snapshots[reference_id]
	if !ref.get("available", false):
		return "{desync} tokens at uid " + str(uid) + ": snapshot no longer available on client " + str(reference_id)
	var lines = []
	for client_id in snapshots:
		if client_id == reference_id:
			continue
		var other = snapshots[client_id]
		if !other.get("available", false):
			lines.append("   snapshot no longer available on client " + str(client_id))
			continue
		var ref_state = ref.get("state", {})
		var other_state = other.get("state", {})
		var guids = {}
		for guid in ref_state:
			guids[guid] = true
		for guid in other_state:
			guids[guid] = true
		var sorted_guids = guids.keys()
		sorted_guids.sort()
		for guid in sorted_guids:
			var a = ref_state.get(guid, {})
			var b = other_state.get(guid, {})
			#both ways: json_equal(a, b) only checks that a's keys are in b
			#(a token only the other client has was reported as identical,
			#test_2p_echo_katana_other_player_event)
			if !WCUtils.json_equal(a, b) or !WCUtils.json_equal(b, a):
				lines.append("   " + str(guid) + " (" + str(guidMaster.guid_to_name.get(guid, "?")) + "): client " \
					+ str(reference_id) + " " + to_json(a) + " vs client " + str(client_id) + " " + to_json(b))
	if !lines:
		return "{desync} tokens at uid " + str(uid) + ": identical on all clients"
	return "{desync} TOKEN DIFFERENCES after uid " + str(uid) + ":\n" + PoolStringArray(lines).join("\n")

#finds the first uid where clients inserted a different event (or the same event
#at a different stack position) and returns a printable report around that point
func _diff_insert_journals(fingerprint_uid, journals:Dictionary) -> String:
	var reference_id = cfc.get_network_unique_id()
	if !journals.has(reference_id):
		reference_id = journals.keys()[0]

	var by_uid := {}
	var max_uid := {}
	var lo = -1
	var hi = -1
	for client_id in journals:
		var journal = journals[client_id]
		var map = {}
		for entry in journal:
			map[int(entry["uid"])] = entry
		by_uid[client_id] = map
		var client_min = int(journal.front()["uid"]) if journal else 0
		var client_max = int(journal.back()["uid"]) if journal else 0
		max_uid[client_id] = client_max
		lo = client_min if lo == -1 else int(max(lo, client_min))
		hi = client_max if hi == -1 else int(min(hi, client_max))

	var lines = []
	lines.append("{desync} insert journal diff (fingerprint uid " + str(fingerprint_uid) \
		+ "), comparing uids " + str(lo) + ".." + str(hi) + " against client " + str(reference_id))

	#find the first divergent uid that starts a new divergence run after the ones
	#already reported (a swap of 2 events makes 2 consecutive uids diverge)
	var divergence_uid = -1
	var reason = ""
	var previous_uid_diverged = false
	for uid in range(lo, hi + 1):
		var uid_reason = _journal_uid_divergence(by_uid, reference_id, uid)
		if uid_reason and !previous_uid_diverged and uid > _last_reported_divergence_uid:
			divergence_uid = uid
			reason = uid_reason
			break
		previous_uid_diverged = (uid_reason != "")

	if divergence_uid == -1 and _last_reported_divergence_uid >= lo:
		return "{desync} insert journal: no new divergence since uid " + str(_last_reported_divergence_uid) + " (already reported)"

	if divergence_uid == -1:
		lines.append("No insertion divergence in the common window. Last insert uid per client: " + to_json(max_uid))
		lines.append("If last uids match, the mismatch likely comes from state changed outside the stack (RNG, guids, direct calls)")
		lines.append("If they differ, one client inserted extra events after uid " + str(hi))
		if lo > 1:
			lines.append("(the divergence could also be older than the journal window of " + str(INSERT_JOURNAL_MAX_SIZE) + " entries)")
		return PoolStringArray(lines).join("\n")

	_last_reported_divergence_uid = divergence_uid

	lines.append("DIVERGENCE at uid " + str(divergence_uid) + ": " + reason)
	for client_id in by_uid:
		var label = " (master)" if client_id == cfc.get_network_unique_id() else ""
		lines.append("-- client " + str(client_id) + label)
		var start = int(max(lo, divergence_uid - 3))
		var end = int(min(divergence_uid + 5, max_uid[client_id]))
		for uid in range(start, end + 1):
			var e = by_uid[client_id].get(uid, null)
			if e:
				var marker = ">> " if uid == divergence_uid else "   "
				lines.append(marker + _format_journal_entry(e))
	return PoolStringArray(lines).join("\n")

#returns "" if all clients agree on this uid, otherwise a short reason
func _journal_uid_divergence(by_uid:Dictionary, reference_id, uid) -> String:
	var ref = by_uid[reference_id].get(uid, null)
	for client_id in by_uid:
		if client_id == reference_id:
			continue
		var other = by_uid[client_id].get(uid, null)
		if !ref or !other:
			return "missing entry"
		if ref["key"] != other["key"]:
			#most common case: two events inserted in opposite order
			var ref_next = by_uid[reference_id].get(uid + 1, null)
			var other_next = by_uid[client_id].get(uid + 1, null)
			if ref_next and other_next and ref_next["key"] == other["key"] and other_next["key"] == ref["key"]:
				return "two events swapped (" + str(ref["source"]) + " vs " + str(other["source"]) + ")"
			return "different event"
		if ref["pos"] != other["pos"]:
			return "same event, different stack position"
	return ""

func _format_journal_entry(e) -> String:
	return "uid " + str(e["uid"]) + " pos " + str(e["pos"]) + "/" + str(e["stack_size"]) \
		+ " | " + str(e["key"]) + " (" + str(e["owner_name"]) + ")" \
		+ " | src=" + str(e["source"]) + " trigger=" + str(e["trigger"]) \
		+ " | run=" + str(e["run_mode"]) + " int=" + str(e["interrupt_mode"]) + " step=" + str(e["step"]) \
		+ " | frame " + str(e["frame"])


###
### State dump (F9): broadcast to every client, collected by the master
###

func request_state_dump(reason := "") -> void:
	cfc.LOG("{state_dump} requested: " + reason, true)
	cfc._rpc(self, "clients_dump_state", reason)

remotesync func clients_dump_state(reason := ""):
	var dump = get_state_dump()
	dump["reason"] = reason
	cfc.LOG("{state_dump} local state of client " + str(cfc.get_network_unique_id()) + ":", true)
	cfc.LOG_DICT(dump, true)
	cfc._rpc_id(self, 1, "master_receive_state_dump", dump)

master func master_receive_state_dump(dump):
	var client_id = cfc.get_rpc_sender_id()
	if client_id == cfc.get_network_unique_id():
		return #already logged locally
	cfc.LOG("{state_dump} received from client " + str(client_id) + ":", true)
	cfc.LOG_DICT(dump, true)

func get_extra_state_dump() -> Dictionary:
	var journal_tail = []
	for i in range(max(0, _insert_journal.size() - STATE_DUMP_JOURNAL_TAIL), _insert_journal.size()):
		journal_tail.append(_format_journal_entry(_insert_journal[i]))
	return {
		"resync_scheduled": _resync_scheduled,
		"journal_tail": journal_tail,
	}
