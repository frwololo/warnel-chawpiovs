# warning-ignore-all:RETURN_VALUE_DISCARDED
# warning-ignore-all:UNUSED_ARGUMENT

#Records what happens in a game, once, as a list of entries. The live log,
#the stats and the replay each read it at the level they need (design doc:
#"Game log, stats and replay: design").
#
#An entry is a small dictionary of plain values (cards as guid, canonical id
#and name, never objects), so it can be shown, counted, saved and compared
#as is. Every client builds its own log from its own stack: nothing goes
#over the network.
#
#Grouping: the first script added to an idle stack opens a group, a level 1
#line. A script added while the group is open belongs to the line that was
#running when it was added (or to the line it interrupts). It gets a nested
#line of its own when it comes from another card (an interrupt, a response,
#a boost card), and merges into that line otherwise. Effects (level 2) go
#under the line whose script was running when they happened. The group
#closes once the stack is empty and idle.
#
#Files: user://logs/ holds finished games only, written once at the end of
#the game (save()). An unfinished game's log belongs to its save
#(SaveManager: a manual save's <base>.log.json, the current game's log.json),
#and a game loaded from a save goes on from that copy (resume_from_data).
extends Node

const GameSummary = preload("res://src/wc/log/GameSummary.gd")
const DeckSignature = preload("res://src/wc/log/DeckSignature.gd")
const ScenarioDeckDataScript = preload("res://src/wc/data/ScenarioDeckData.gd")

signal entry_added(entry)
#a line got more information after it was added (its targets, its text,
#"played", "cancelled")
signal entry_updated(entry)
signal group_closed(entry)
#the log was emptied (a new game)
signal log_reset()

enum LEVEL {
	MILESTONE = 0, #round start, villain or scheme stage, game over
	ACTION = 1, #one line per card played, ability used, enemy activation
	EFFECT = 2, #each result on its own: damage, threat, heal, status...
	STACK = 3, #every stack object and signal (debug setting only)
	REPLAY = 4, #"R" in the design doc: the player decisions
}

#tags an entry can carry, combined freely
const TAGS := [
	"player", "encounter", "villain", "minion", "attack", "thwart", "scheme",
	"defense", "heal", "event", "ally", "upgrade", "support", "boost",
	"interrupt", "response", "forced",
]

#milestones kept for the stats only: the live log and the log window don't
#show them
const QUIET_MILESTONES := ["phase_started"]

#finished games only
const LOG_FOLDER := "user://logs/"
const MAX_LOG_FILES := 20
#2: meta has the scenario (scheme_id, villain_key, villain_id, expert_mode)
#and the decks, for the stats (StatsManager)
const FILE_VERSION := 2

#tokens whose changes are logged as effects (kind, tags)
const TOKEN_EFFECTS := {
	"threat": ["threat", ["scheme"]],
	"acceleration": ["threat", ["scheme"]],
	"stunned": ["status", []],
	"confused": ["status", []],
	"tough": ["status", []],
}

#engine bookkeeping scripts (first task name): they never get a line of
#their own, their effects go to the line that caused them
const MERGED_ABILITIES := ["card_dies"]

#level 3 entries (every stack object) are only kept with this on
#(setting "log_stack_level")
var record_stack_level := false
#false in the TestSuite: the log stays in memory, where tests check it
var save_to_disk := true

var entries := []
var meta := {}
#a rollback is reloading the game: start_game() keeps the log
var _continuing := false
#seq -> seqs of the entries whose parent it is
var _children := {}
var _seq := 0
var _start_msec := 0
var _file_name := ""
var _stack = null

#the group being built
var _root = null #its level 1 entry, null while the stack is idle
var _line_for_uid := {} #stack_uid -> the line (entry) a stack object belongs to
var _line_opener_uid := {} #line seq -> stack_uid of the script that opened it
var _line_cards := {} #line seq -> card of that line
var _executing := [] #stack objects being executed, innermost last
var _logged_signals := {} #SignalStackScripts already logged when added
#basic_thwart_happened comes just before its thwart_happened:
#"<thwarter guid>/<target guid>" of the basic thwarts not logged yet
var _basic_thwarts := {}

func setup(stack) -> void:
	_stack = stack
	stack.connect("script_added_to_stack", self, "_script_added_to_stack")
	stack.connect("script_execution_started", self, "_script_execution_started")
	stack.connect("script_execution_ended", self, "_script_execution_ended")
	scripting_bus.connect("after_scripting_event_triggered", self, "_scripting_event")
	scripting_bus.connect("stack_event_deleted", self, "_stack_event_deleted")

func reset() -> void:
	_continuing = false
	entries = []
	_children = {}
	_seq = 0
	_start_msec = OS.get_ticks_msec()
	_file_name = ""
	_clear_group()
	record_stack_level = cfc.game_settings.get("log_stack_level", false)
	meta = {
		"version": FILE_VERSION,
		"started": _datetime_string(),
		"multiplayer": gameData.is_multiplayer_game,
	}
	emit_signal("log_reset")

func start_game() -> void:
	#a rollback reloads the game (GameData.remote_load_gamedata), and the
	#reload ends here: it is the same game, the log goes on
	if _continuing:
		_continuing = false
		return
	reset()
	var heroes = []
	for i in gameData.get_team_size():
		var identity = gameData.get_identity_card(i + 1)
		if _is_card(identity):
			heroes.append(identity.canonical_id)
	meta["heroes"] = heroes
	var villain = gameData.get_villain()
	if _is_card(villain):
		meta["villain"] = villain.canonical_id
	_add_scenario_meta()
	meta["decks"] = _decks_meta()
	var entry = _new_entry(LEVEL.MILESTONE, "game_started")
	entry["values"]["round"] = gameData.current_round
	entry["values"]["snapshot"] = snapshot()
	_add(entry)

#result: "victory" or "defeat". cause: why (CAUSES), and the card it came
#from if any (a card effect)
func end_game(result: String, cause := "", cause_card = null) -> void:
	if meta.has("result"):
		return
	var entry = _new_entry(LEVEL.MILESTONE, "game_over")
	entry["values"]["result"] = result
	if cause:
		entry["values"]["cause"] = cause
	_set_source(entry, cause_card)
	entry["values"]["snapshot"] = snapshot()
	_add(entry)
	meta["result"] = result
	meta["cause"] = cause
	meta["rounds"] = gameData.current_round
	meta["duration_msec"] = OS.get_ticks_msec() - _start_msec
	#the end of game summary goes with the log, and the stats
	meta["summary"] = GameSummary.build(self, _hero_info())
	save()
	#the stats (StatsManager) record the game from the log's meta
	if save_to_disk and _file_name and gameData.stats:
		gameData.stats.record_game(meta, _file_name.get_file())

#why a game ended (end_game)
const CAUSES := {
	"villain_defeated": "the villain was defeated",
	"scheme_completed": "the main scheme was completed",
	"heroes_defeated": "a hero was defeated",
	"card_effect": "a card effect",
}

#the state of the game, for the timeline of the end of game summary: kept
#on the game_started, round_started and game_over milestones
func snapshot() -> Dictionary:
	var result = {"heroes": {}}
	var villain = gameData.get_villain()
	if _is_card(villain):
		result["villain"] = {
			"id": villain.canonical_id,
			"name": villain.canonical_name,
			"health": _health_left(villain),
			"max_health": int(villain.get_property("health", 0, true)),
		}
	var threat = 0
	var threshold = 0
	var scheme_names = []
	for scheme in gameData.find_main_schemes():
		if !_is_card(scheme):
			continue
		threat += int(scheme.get_current_threat())
		threshold += int(scheme.get_property("threat", 0, true))
		scheme_names.append(scheme.canonical_name)
	if scheme_names:
		result["scheme"] = {"name": PoolStringArray(scheme_names).join(", "), "threat": threat, "threshold": threshold}
	for i in gameData.get_team_size():
		var hero_id = i + 1
		var identity = gameData.get_identity_card(hero_id)
		if !_is_card(identity):
			continue
		var hero = {
			"health": _health_left(identity),
			"max_health": int(identity.get_property("health", 0, true)),
			"form": identity.get_property("type_code", ""),
		}
		var hand_name = "hand" + str(hero_id)
		if cfc.NMAP.has(hand_name):
			hero["hand"] = cfc.NMAP[hand_name].get_card_count()
		#JSON keys are strings
		result["heroes"][str(hero_id)] = hero
	return result

#{"<hero id>": {"name", "hero_code"}}: names and portraits for the summary
#the scenario, for the stats: its starting scheme, the villain chosen (for
#scenarios offering a choice), the first villain's stage 1 (standard stages,
#whatever the mode: an expert game starts at stage 2)
func _add_scenario_meta() -> void:
	var scenario = gameData.scenario
	if !scenario:
		return
	var scheme_id = str(scenario.scheme_card_id)
	var villain_key = scenario.get_scenario_option("villain_key")
	if typeof(villain_key) != TYPE_STRING:
		villain_key = ""
	meta["scheme_id"] = scheme_id
	meta["villain_key"] = villain_key
	meta["expert_mode"] = bool(scenario.is_expert_mode)
	#a campaign game: {"id", "node", "expert_campaign"}
	var campaign = scenario.get_scenario_option("campaign")
	if typeof(campaign) == TYPE_DICTIONARY and campaign:
		meta["campaign"] = campaign.duplicate()
	var villain_id = ""
	if scheme_id:
		var first = ScenarioDeckDataScript.get_first_villain_from_scheme(scheme_id, false, villain_key)
		if typeof(first) == TYPE_DICTIONARY:
			villain_id = str(first.get("_code", ""))
	#not in the scenario data: the villain on the board
	meta["villain_id"] = villain_id if villain_id else str(meta.get("villain", ""))

#one per hero: its deck (cards as their original printing, DeckSignature),
#and whether it is played on this client
func _decks_meta() -> Array:
	var result = []
	for i in gameData.get_team_size():
		var hero_id = i + 1
		var member = gameData.get_team_member(hero_id)
		if typeof(member) != TYPE_DICTIONARY or !member.get("hero_data"):
			continue
		var hero_deck_data = member["hero_data"]
		var deck_data = hero_deck_data.deck_data
		var slots = deck_data.get("slots", {}) if typeof(deck_data) == TYPE_DICTIONARY else {}
		if typeof(slots) != TYPE_DICTIONARY:
			slots = {}
		var hero_code = DeckSignature.original_id(str(hero_deck_data.get_hero_id()), cfc.duplicates)
		result.append({
			"hero_id": hero_id,
			"hero_code": hero_code,
			"deck_id": deck_data.get("id", 0) if typeof(deck_data) == TYPE_DICTIONARY else 0,
			"name": str(deck_data.get("name", "")) if typeof(deck_data) == TYPE_DICTIONARY else "",
			"cards": DeckSignature.original_slots(slots, cfc.duplicates),
			"signature": DeckSignature.compute(slots, hero_code, cfc.duplicates),
			"local": gameData.can_i_play_this_hero(hero_id),
		})
	return result

func _hero_info() -> Dictionary:
	var result = {}
	for i in gameData.get_team_size():
		var hero_id = i + 1
		var info = {"name": gameData.get_hero_name(hero_id)}
		var member = gameData.get_team_member(hero_id)
		if typeof(member) == TYPE_DICTIONARY and member.get("hero_data"):
			info["hero_code"] = member["hero_data"].get_hero_id()
		result[str(hero_id)] = info
	return result

func _health_left(card) -> int:
	var damage = card.tokens.get_token_count("damage") if card.tokens else 0
	return int(max(0, int(card.get_property("health", 0, true)) - damage))

#a player decision (GameRecorder): play, activate, select, target, choose,
#pass, next_phase
#comment: any text, or null (a confirmation window without text)
func add_decision(type: String, value, comment = "") -> void:
	var entry = _new_entry(LEVEL.REPLAY, "decision")
	entry["hero"] = gameData.get_current_local_hero_id()
	entry["values"] = {"type": type, "value": value}
	if typeof(comment) != TYPE_NIL and str(comment):
		entry["values"]["comment"] = str(comment)
	_add(entry)

#
# Stack listeners
#

func _process(_delta: float) -> void:
	if !_is_line(_root) or !_stack:
		return
	if !_stack.stack.empty() or _stack.run_mode != GlobalScriptStack.RUN_MODE.NOTHING_TO_RUN:
		return
	#a script can still be working outside the stack (paying costs, a
	#targeting it started: Wolverine's Claws playing Lunging Strike)
	if cfc.is_process_ongoing():
		return
	_close_group()

func _script_added_to_stack(stack_object) -> void:
	if !_is_recording():
		return
	if stack_object is SignalStackScript:
		_line_for_uid[stack_object.stack_uid] = _current_line()
		if _record_event(stack_object.script_name, stack_object.owner, stack_object.script_definition):
			_logged_signals[stack_object] = true
		_add_stack_entry(stack_object)
		return

	var line = _line_for_new_script(stack_object)
	_line_for_uid[stack_object.stack_uid] = line
	_add_stack_entry(stack_object)

func _script_execution_started(stack_object) -> void:
	_executing.append(stack_object)

func _script_execution_ended(stack_object) -> void:
	_executing.erase(stack_object)
	if !_is_recording():
		return
	#the line's own script ran: its targets and text are known now
	var line = _line_for_uid.get(stack_object.stack_uid)
	if !_is_line(line) or _line_opener_uid.get(line["seq"]) != stack_object.stack_uid:
		return
	var changed = false
	if !line.has("text"):
		var text = stack_object.get_display_text()
		if text:
			line["text"] = text
			#the card's printed text, or the stack's generic
			#"<shortname>-<script name>" (it starts with the display name)
			#("exhaust_card" in the name, "exhaust card" in the text)
			var display_name = str(stack_object.get_display_name()).replace("_", " ")
			line["text_is_printed"] = !(display_name and text.replace("_", " ").begins_with(display_name))
			changed = true
	if !line.has("targets"):
		var targets = []
		for subject in stack_object.get_subjects():
			if _is_card(subject):
				targets.append(subject)
		if targets:
			_set_targets(line, targets)
			changed = true
	if changed:
		emit_signal("entry_updated", line)

func _stack_event_deleted(stack_object) -> void:
	if !is_instance_valid(stack_object) or !("stack_uid" in stack_object):
		return
	var line = _line_for_uid.get(stack_object.stack_uid)
	if !_is_line(line) or _line_opener_uid.get(line["seq"]) != stack_object.stack_uid:
		return
	line["values"]["cancelled"] = true
	emit_signal("entry_updated", line)

#bus events that did not go through the stack, or that the stack did not
#log when it got them
func _scripting_event(card, trigger: String, details: Dictionary) -> void:
	if !_is_recording():
		return
	var origin = details.get("origin_event")
	if origin and is_instance_valid(origin) and _logged_signals.has(origin):
		_logged_signals.erase(origin)
		return
	_record_event(trigger, card, details)

#an optional signal nobody listens to is not emitted at all
#(ScriptingBus.emit_signal_on_stack): it still happened
func record_unemitted_event(trigger: String, card, details) -> void:
	if !_is_recording():
		return
	if typeof(details) != TYPE_DICTIONARY:
		details = {}
	_record_event(trigger, card, details)

#
# Grouping
#

func _line_for_new_script(stack_object):
	var owner = stack_object.get_owner()
	var meaningful = _is_card(owner) and !_is_silent(stack_object) \
			and !(stack_object.get_first_task_name() in MERGED_ABILITIES)
	if !_is_line(_root):
		if !meaningful:
			return null
		_root = _open_line(stack_object, null)
		return _root

	var context = _context_line_for(stack_object)
	if !meaningful or owner == _line_cards.get(context["seq"]):
		return context
	return _open_line(stack_object, context)

#the line a new script belongs to: the one running now, or else the one it
#interrupts (the stack object under it), or else the group
func _context_line_for(stack_object) -> Dictionary:
	var line = _current_line()
	if _is_line(line) and !_executing.empty():
		return line
	for i in range(_stack.stack.size() - 1, -1, -1):
		var other = _stack.stack[i]
		if other == stack_object or other.interrupt_marker or other.context_marker:
			continue
		var other_line = _line_for_uid.get(other.stack_uid)
		if _is_line(other_line):
			return other_line
	return _root

#the line of the innermost script being executed, the group otherwise
func _current_line():
	for i in range(_executing.size() - 1, -1, -1):
		var line = _line_for_uid.get(_executing[i].stack_uid)
		if _is_line(line):
			return line
	return _root

func _open_line(stack_object, parent_line) -> Dictionary:
	var owner = stack_object.get_owner()
	var is_player = _is_player_card(owner)
	var entry = _new_entry(LEVEL.ACTION, "action" if is_player else "encounter", [], parent_line)
	_set_source(entry, owner)
	entry["tags"] = _card_tags(owner)
	var trigger = stack_object.get_trigger()
	if _is_line(parent_line):
		if trigger == "interrupt":
			_add_tag(entry, "interrupt")
		elif trigger and trigger != "manual":
			_add_tag(entry, "response")
	entry["values"]["ability"] = stack_object.get_first_task_name()
	entry["values"]["trigger"] = trigger
	entry["text_key"] = "log_" + entry["kind"]
	#an encounter card's action that a player uses (Library Labyrinth, The
	#Great Escape's "remove threat"): it is that player's action, the hero
	#playing now (the same on every client)
	if !entry["hero"] and trigger == "manual":
		var playing = gameData.get_currently_playing_hero_ids()
		if playing:
			entry["hero"] = int(playing[0])
	_add(entry)
	_line_cards[entry["seq"]] = owner
	_line_opener_uid[entry["seq"]] = stack_object.stack_uid
	return entry

func _close_group() -> void:
	var root = _root
	_clear_group()
	if _is_line(root):
		emit_signal("group_closed", root)

func _clear_group() -> void:
	_root = null
	_line_for_uid = {}
	_line_opener_uid = {}
	_line_cards = {}
	_executing = []
	_logged_signals = {}
	_basic_thwarts = {}

#
# Events
#

#returns true if the event was handled (usually: it made an entry)
func _record_event(trigger: String, card, details: Dictionary) -> bool:
	var entry = null
	match trigger:
		"card_damaged":
			entry = _new_effect("damage")
			var attacker = details.get("attacker")
			var via = details.get("damage_script_owner_card")
			_set_source(entry, attacker if _is_card(attacker) else via)
			if _is_card(via) and via != attacker:
				entry["values"]["via_id"] = via.canonical_id
			_set_targets(entry, [card])
			entry["values"]["amount"] = int(details.get("amount", 0))
			var damage_tags = _string_tags(details)
			if "attack" in damage_tags:
				_add_tag(entry, "attack")
			#what kind of damage, for the display
			for flag in [["basic power", "basic_power"], ["consequential_damage", "consequential"], ["retaliate", "retaliate"]]:
				if flag[0] in damage_tags:
					entry["values"][flag[1]] = true
		"card_token_modified":
			var token = str(details.get(SP.TRIGGER_TOKEN_NAME, ""))
			var amount = int(details.get("amount", 0))
			#tokens taken off a card that left play are not a game effect
			if !_is_card(card) or !card.is_onboard():
				return false
			if token == "damage" and amount < 0:
				entry = _new_effect("heal", ["heal"])
				entry["values"]["amount"] = -amount
			elif TOKEN_EFFECTS.has(token) and amount:
				entry = _new_effect(TOKEN_EFFECTS[token][0], TOKEN_EFFECTS[token][1].duplicate())
				entry["values"]["token"] = token
				entry["values"]["amount"] = amount
			else:
				return false
			_set_targets(entry, [card])
		"basic_thwart_happened":
			_basic_thwarts[_thwart_key(details.get("source", card), details.get("target"))] = true
			#handled (no entry): not again when the stacked signal runs
			return true
		"thwart_happened":
			entry = _new_effect("thwart", ["thwart"])
			_set_source(entry, details.get("source", card))
			_set_targets(entry, [details.get("target")])
			entry["values"]["amount"] = int(details.get("amount", 0))
			entry["values"]["amount_removed"] = int(details.get("amount_removed", 0))
			var key = _thwart_key(details.get("source", card), details.get("target"))
			if _basic_thwarts.has(key):
				_basic_thwarts.erase(key)
				entry["values"]["basic_power"] = true
		"attack_happened":
			entry = _new_effect("attack", ["attack"])
			_set_source(entry, details.get("attacker", card))
			_set_targets(entry, [details.get("target")])
			entry["values"]["damage"] = int(details.get("damage", 0))
			var tags = _string_tags(details)
			for tag in ["undefended", "basic power"]:
				if tag in tags:
					entry["values"][tag.replace(" ", "_")] = true
		"card_defeated":
			entry = _new_effect("defeated")
			_set_targets(entry, [card])
		"card_played":
			entry = _new_effect("played")
			_set_source(entry, card)
			_mark_line_played(card)
		"identity_changed_form":
			entry = _new_effect("form")
			_set_source(entry, card)
			entry["values"]["before"] = str(details.get("before", ""))
			entry["values"]["after"] = str(details.get("after", ""))
		"boost_card_revealed":
			entry = _new_effect("boost", ["boost", "encounter"])
			_set_source(entry, card)
		"about_to_reveal":
			entry = _new_effect("revealed", ["encounter"])
			_set_source(entry, card)
		"event_prevented":
			entry = _new_effect("prevented")
			_set_source(entry, card)
		"enemy_initiates_attack":
			entry = _new_effect("enemy_attack", ["attack"])
			_set_source(entry, card)
		"enemy_initiates_scheme":
			entry = _new_effect("enemy_scheme", ["scheme"])
			_set_source(entry, card)
		"villain_swapped":
			entry = _new_entry(LEVEL.MILESTONE, "villain_stage", ["villain"])
			_set_source(entry, card)
		"stage_completed":
			entry = _new_entry(LEVEL.MILESTONE, "scheme_stage", ["scheme"])
			_set_source(entry, card)
		"step_started":
			#the villain phase starts: a snapshot for the summary's timeline
			#(two points per round: player phase, villain phase)
			if int(details.get("step", -1)) != CFConst.PHASE_STEP.VILLAIN_THREAT:
				return false
			#a reloaded game starts its current step again
			if _villain_phase_logged(gameData.current_round):
				return false
			entry = _new_entry(LEVEL.MILESTONE, "phase_started")
			entry["values"]["round"] = gameData.current_round
			entry["values"]["phase"] = "villain"
			entry["values"]["snapshot"] = snapshot()
		"round_ended":
			#end_round has already moved to the next round
			entry = _new_entry(LEVEL.MILESTONE, "round_started")
			entry["values"]["round"] = gameData.current_round
			entry["values"]["snapshot"] = snapshot()
			_add(entry)
			save()
			return true
		_:
			return false

	if entry["level"] == LEVEL.EFFECT and !entry["hero"]:
		var line = _current_line()
		if _is_line(line):
			entry["hero"] = line["hero"]
	_add(entry)
	return true

#this round's villain phase already has its milestone
func _villain_phase_logged(round_id: int) -> bool:
	for i in range(entries.size() - 1, -1, -1):
		var entry = entries[i]
		if entry["level"] != LEVEL.MILESTONE:
			continue
		match entry["kind"]:
			"phase_started":
				return entry["round"] == round_id
			"round_started", "game_started":
				return false
	return false

#a card was played: its line (if it opened one) is a card play
func _mark_line_played(card) -> void:
	for seq in _line_cards:
		if _line_cards[seq] != card:
			continue
		var line = entries[seq - 1]
		if line["values"].get("played", false):
			continue
		line["values"]["played"] = true
		emit_signal("entry_updated", line)
		return

func _add_stack_entry(stack_object) -> void:
	if !record_stack_level:
		return
	var line = _line_for_uid.get(stack_object.stack_uid)
	var entry = _new_entry(LEVEL.STACK, "stack", [], line)
	entry["values"] = {
		"uid": stack_object.stack_uid,
		"name": stack_object.get_display_name(),
		"class": stack_object.get_class(),
	}
	_set_source(entry, stack_object.get_owner())
	_add(entry)

#
# Entries
#

func _new_entry(level: int, kind: String, tags := [], parent = null) -> Dictionary:
	return {
		"seq": 0,
		"round": gameData.current_round,
		"step": _get_step_name(),
		"msec": OS.get_ticks_msec() - _start_msec,
		"level": level,
		"kind": kind,
		#a copy: default arguments are shared between calls
		"tags": tags.duplicate(),
		"hero": 0,
		"parent": parent["seq"] if _is_line(parent) else 0,
		"values": {},
	}

func _new_effect(kind: String, tags := []) -> Dictionary:
	return _new_entry(LEVEL.EFFECT, kind, tags, _current_line())

func _add(entry: Dictionary) -> void:
	_seq += 1
	entry["seq"] = _seq
	entries.append(entry)
	if entry["parent"]:
		if !_children.has(entry["parent"]):
			_children[entry["parent"]] = []
		_children[entry["parent"]].append(_seq)
	emit_signal("entry_added", entry)

func _set_source(entry: Dictionary, card) -> void:
	if !_is_card(card):
		return
	entry["source"] = guidMaster.get_guid(card)
	entry["source_id"] = card.canonical_id
	entry["source_name"] = card.canonical_name
	entry["source_type"] = card.get_property("type_code", "")
	if !entry["hero"]:
		entry["hero"] = card.get_controller_hero_id()
	for tag in _card_tags(card):
		_add_tag(entry, tag)

func _set_targets(entry: Dictionary, cards: Array) -> void:
	var guids = []
	var ids = []
	var names = []
	var types = []
	var heroes = []
	for card in cards:
		if !_is_card(card):
			continue
		guids.append(guidMaster.get_guid(card))
		ids.append(card.canonical_id)
		names.append(card.canonical_name)
		types.append(card.get_property("type_code", ""))
		#who controls it (0 for the encounter cards): for the stats
		heroes.append(card.get_controller_hero_id())
	entry["targets"] = guids
	entry["target_ids"] = ids
	entry["target_names"] = names
	entry["target_types"] = types
	entry["target_heroes"] = heroes

func _thwart_key(thwarter, target) -> String:
	var thwarter_guid = guidMaster.get_guid(thwarter) if _is_card(thwarter) else ""
	var target_guid = guidMaster.get_guid(target) if _is_card(target) else ""
	return str(thwarter_guid) + "/" + str(target_guid)

func _add_tag(entry: Dictionary, tag: String) -> void:
	if !(tag in entry["tags"]):
		entry["tags"].append(tag)

func _card_tags(card) -> Array:
	if !_is_card(card):
		return []
	var type_code = card.get_property("type_code", "")
	var tags = ["player"] if type_code in CFConst.PLAYER_CARD_TYPES else ["encounter"]
	if type_code in ["villain", "minion", "event", "ally", "upgrade", "support"]:
		tags.append(type_code)
	return tags

func _string_tags(details: Dictionary) -> Array:
	var tags = details.get("tags", [])
	if typeof(tags) != TYPE_ARRAY:
		return []
	var result = []
	for tag in tags:
		if typeof(tag) == TYPE_STRING:
			result.append(tag)
	return result

func _is_line(thing) -> bool:
	return typeof(thing) == TYPE_DICTIONARY

func _is_card(thing) -> bool:
	return typeof(thing) == TYPE_OBJECT and is_instance_valid(thing) and thing is Card

func _is_player_card(card) -> bool:
	return _is_card(card) and card.get_property("type_code", "") in CFConst.PLAYER_CARD_TYPES

func _is_silent(stack_object) -> bool:
	if stack_object.has_method("get_sceng") and !stack_object.get_sceng():
		return true
	return stack_object.is_silent()

func _is_recording() -> bool:
	#a continued game first goes through a new game's setup, then loads its
	#save over it: that setup is not part of the game
	if gameData.pending_continue:
		return false
	return gameData._is_engine_ready

func _get_step_name() -> String:
	var phase_container = gameData.phaseContainer
	if !phase_container or !is_instance_valid(phase_container):
		return ""
	var steps = CFConst.PHASE_STEP.keys()
	var step = phase_container.current_step
	if step >= 0 and step < steps.size():
		return steps[step]
	return ""

#
# Reading
#

#null if there is no such entry
func get_entry(seq: int):
	if seq < 1 or seq > entries.size():
		return null
	return entries[seq - 1]

#the entries directly under an entry, in order
func get_children_of(seq: int) -> Array:
	var result = []
	for child_seq in _children.get(seq, []):
		result.append(entries[child_seq - 1])
	return result

#Rollback (the board's undo button, a desync recovery): the game went back
#to the start of a round. What happened after it is taken out of the log
#(and so out of the stats): everything from that round on, but its
#round_started (or game_started) milestone, which has the state at its
#start. A "rewind" milestone tells it happened ("game_continued" for a game
#continued from a save)
func rewind_to_round(round_id: int, kind := "rewind") -> void:
	_cut_to(_round_cut(round_id), round_id, kind)

#the number of entries kept when going back to the start of a round
func _round_cut(round_id: int) -> int:
	var cut = entries.size()
	for i in entries.size():
		if entries[i]["round"] >= round_id:
			cut = i
			if entries[i]["kind"] in ["round_started", "game_started"] and entries[i]["round"] == round_id:
				cut = i + 1
			break
	return cut

#keeps the first cut entries, then a milestone (kind) says it happened
func _cut_to(cut: int, round_id: int, kind: String) -> void:
	_continuing = true
	cut = int(clamp(cut, 0, entries.size()))
	var removed = entries.size() - cut
	if removed > 0:
		entries.resize(cut)
		_seq = cut
		var children = {}
		for parent in _children:
			if parent > cut:
				continue
			var kept = []
			for child in _children[parent]:
				if child <= cut:
					kept.append(child)
			if kept:
				children[parent] = kept
		_children = children
	_clear_group()
	#the displays start again from what is left
	emit_signal("log_reset")
	var entry = _new_entry(LEVEL.MILESTONE, kind)
	entry["values"]["round"] = round_id
	entry["values"]["removed"] = removed
	_add(entry)

#the level 1 line an entry belongs to (itself for a line), null for none
func get_line_of(entry: Dictionary):
	var current = entry
	var guard = 0
	while guard < 100:
		if current["level"] <= LEVEL.ACTION:
			return current
		if !current["parent"]:
			return null
		current = entries[current["parent"] - 1]
		guard += 1
	return null

#
# Saving
#

func to_dict() -> Dictionary:
	return {"meta": meta, "entries": entries}

#a game going on from a save (GameData.remote_load_gamedata: continue, a
#save loaded): its log is the save's own copy (to_dict(), SaveManager), back
#to where the save was made: its first seq entries (save_meta.log_seq), or
#the start of its round for saves without one. Numbers are expected as ints
#(GameData.load_gamedata converts the save). false when the copy has no
#entries: start_game then starts a new log
func resume_from_data(data, round_id: int, seq := -1) -> bool:
	if typeof(data) != TYPE_DICTIONARY:
		return false
	var loaded = data.get("entries", [])
	if typeof(loaded) != TYPE_ARRAY or loaded.empty():
		cfc.LOG("game log: the save's log has no entries, a new log starts")
		return false
	reset()
	if typeof(data.get("meta")) == TYPE_DICTIONARY:
		meta = data["meta"]
	entries = loaded
	_seq = entries.size()
	for entry in entries:
		if entry.get("parent"):
			if !_children.has(entry["parent"]):
				_children[entry["parent"]] = []
			_children[entry["parent"]].append(entry["seq"])
	var cut = seq if seq >= 0 else _round_cut(round_id)
	cut = int(min(cut, entries.size()))
	#the duration goes on from the time played until then
	var last_msec = 0
	for i in cut:
		last_msec = max(last_msec, int(entries[i].get("msec", 0)))
	_start_msec = OS.get_ticks_msec() - last_msec
	_cut_to(cut, round_id, "game_continued")
	cfc.LOG("game log: goes on from its save, after entry " + str(cut) + " (round " + str(round_id) + ")")
	return true

#the file of this game's log in user://logs/, "" until the game is over
func get_file_name() -> String:
	return _file_name

#a finished game's log to user://logs/ (end_game); nothing for a game not
#over (its log goes with its saves). A game continued from a save and
#finished again goes to a file of its own, with the same meta.started
func save() -> void:
	if !save_to_disk or entries.empty() or !meta.has("result"):
		return
	var dir = Directory.new()
	if !dir.dir_exists(LOG_FOLDER):
		dir.make_dir_recursive(LOG_FOLDER)
	if !_file_name:
		_file_name = LOG_FOLDER + "game_" + str(meta.get("started", _datetime_string())) + ".json"
		if dir.file_exists(_file_name):
			_file_name = LOG_FOLDER + "game_" + str(meta.get("started", "")) + "_" + _datetime_string() + ".json"
		_prune_old_logs()
	var file = File.new()
	if file.open(_file_name, File.WRITE) != OK:
		return
	file.store_string(JSON.print(to_dict()))
	file.close()

func _prune_old_logs() -> void:
	var dir = Directory.new()
	if dir.open(LOG_FOLDER) != OK:
		return
	var files = []
	dir.list_dir_begin(true, true)
	var file_name = dir.get_next()
	while file_name:
		if !dir.current_is_dir() and file_name.begins_with("game_") and file_name.ends_with(".json"):
			files.append(file_name)
		file_name = dir.get_next()
	dir.list_dir_end()
	#names sort by date; keep room for the new one
	files.sort()
	while files.size() >= MAX_LOG_FILES:
		dir.remove(LOG_FOLDER + files.pop_front())

func _datetime_string() -> String:
	var d = OS.get_datetime()
	return "%04d%02d%02d_%02d%02d%02d" % [d["year"], d["month"], d["day"], d["hour"], d["minute"], d["second"]]

#
# Tests and debugging
#

#One line per entry, indented under its parent
func dump_text(min_level := LEVEL.MILESTONE, max_level := LEVEL.REPLAY) -> String:
	var result = ""
	for entry in entries:
		if entry["level"] < min_level or entry["level"] > max_level:
			continue
		var line = "#" + str(entry["seq"]) + " "
		for _i in _depth(entry):
			line += "  "
		line += "L" + str(entry["level"]) + " " + entry["kind"]
		if entry["hero"]:
			line += " h" + str(entry["hero"])
		if entry.has("source_name"):
			line += " " + entry["source_name"] + " (" + entry["source_id"] + ")"
		if entry.get("target_names"):
			line += " -> " + PoolStringArray(entry["target_names"]).join(", ")
		if entry["values"]:
			line += " " + to_json(entry["values"])
		result += line + "\n"
	return result

func _depth(entry: Dictionary) -> int:
	var depth = 0
	var parent = entry["parent"]
	while parent > 0 and depth < 50:
		depth += 1
		parent = entries[parent - 1]["parent"]
	return depth

func is_descendant(entry: Dictionary, ancestor_seq: int) -> bool:
	var parent = entry["parent"]
	var guard = 0
	while parent > 0 and guard < 100:
		if parent == ancestor_seq:
			return true
		parent = entries[parent - 1]["parent"]
		guard += 1
	return false

#Checks the log against a test's "expected_log": every expected entry must
#match a different log entry (in any order). An expected entry lists only
#the keys to check:
# - names (source_name, target_names) compare without case,
# - target_ids, target_names and tags: each expected value must be there,
# - values: each expected key must be equal,
# - "_group": n, the entry must be inside the group of the entry that
#   matched expected entry n (n earlier in the list).
#Returns "" when it matches, else what is missing.
func check_expected(expected: Array) -> String:
	var used := {}
	var matched := []
	for i in expected.size():
		var found = null
		for entry in entries:
			if used.has(entry["seq"]):
				continue
			if _entry_matches(expected[i], entry, matched):
				found = entry
				break
		if typeof(found) != TYPE_DICTIONARY:
			return "expected log entry #" + str(i) + " not found: " + to_json(expected[i])
		used[found["seq"]] = true
		matched.append(found)
	return ""

func _entry_matches(expected: Dictionary, entry: Dictionary, matched: Array) -> bool:
	for key in expected:
		var value = expected[key]
		match key:
			"_group":
				var index = int(value)
				if index < 0 or index >= matched.size():
					return false
				if !is_descendant(entry, matched[index]["seq"]):
					return false
			"source_name":
				if str(entry.get(key, "")).to_lower() != str(value).to_lower():
					return false
			"target_ids", "target_names", "tags":
				var actual = []
				for item in entry.get(key, []):
					actual.append(str(item).to_lower())
				for item in value:
					if !(str(item).to_lower() in actual):
						return false
			"values":
				var actual_values = entry["values"]
				for sub_key in value:
					if !actual_values.has(sub_key) or !_same_value(actual_values[sub_key], value[sub_key]):
						return false
			_:
				if !entry.has(key) or !_same_value(entry[key], value):
					return false
	return true

func _same_value(a, b) -> bool:
	if typeof(a) in [TYPE_INT, TYPE_REAL] and typeof(b) in [TYPE_INT, TYPE_REAL]:
		return float(a) == float(b)
	if typeof(a) != typeof(b):
		return false
	return a == b
