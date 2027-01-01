# warning-ignore-all:UNUSED_ARGUMENT
# warning-ignore-all:RETURN_VALUE_DISCARDED

class_name PhaseContainer
extends Node2D

const CampaignSteps = preload("res://src/wc/campaign/CampaignSteps.gd")

var phaseLabel:Label
var heroesStatus = []
var heroPhaseScene = preload("res://src/wc/board/HeroPhase.tscn")
onready var container = $MarginContainer/VBoxContainer
#space between the hero badges and the phase name under them (pixels)
const PHASE_LABEL_GAP = 20
var positioned = false
var target_cancel_button = null
var please_start_next_step = false

#debug display for 
#TODO something fancier
var text_edit:TextEdit = null
var show_text_edit = false
#quick and dirty way to filter out some messages.
#whitelist has priority, if it's set, only messages containing
#specific words will go through
#if blackslit is set,, messages containing specific words will be explicitly banned 
const _debug_msg_whitelist = [] #["executing", "owner", "villain target"] #"script", "all clients", "error"]
const _debug_msg_blacklist = []

func toggle_display_debug(on_off):
	show_text_edit =  on_off
	if text_edit:
		text_edit.visible = on_off

func create_text_edit():
	if not cfc.NMAP.has("board") or not is_instance_valid(cfc.NMAP.board):
		return
	text_edit = TextEdit.new()  # Create a new TextEdit node
	text_edit.text = ""  # Set default text
	text_edit.rect_min_size = Vector2(400, 200)  # Set minimum size
	text_edit.wrap_enabled = true  # Enable text wrapping
	cfc.NMAP.board.add_child(text_edit)  # Add it to the current scene
	text_edit.anchor_left = 0.6
	text_edit.anchor_right = 1
	text_edit.anchor_top = 0.5
	text_edit.visible = false
	#text_edit.anchor_bottom = 0.5	

var _previous_debug_msg = ""
var _previous_equal_count := 0

func flush_debug_display():
	if !text_edit:
		return
	text_edit.text = ""	
	
func display_debug(msg:String, prefix = "phase"):
	if !CFConst.DISPLAY_DEBUG_MSG:
		return
	
	var good_to_display = true
	var lc_msg = msg.to_lower()
	if _debug_msg_whitelist:
		good_to_display = false
		for word in _debug_msg_whitelist:
			if word in lc_msg:
				good_to_display = true
	elif _debug_msg_blacklist:
		for word in _debug_msg_blacklist:
			if word in lc_msg:
				good_to_display = false
		
	if !good_to_display:
		return
		
	if !text_edit:
		create_text_edit()
	if !text_edit:
		return
			
	text_edit.visible = show_text_edit
	
	if (!msg):
		return	
	
	if (prefix):
		msg = "(" + prefix  +") " + msg
	
	if _previous_debug_msg == msg:
		_previous_equal_count +=1
#		if _previous_equal_count < 10:
		msg = " ."
#		else:
#			msg = ""
	else:
		_previous_debug_msg = msg
		_previous_equal_count = 0	
		if (text_edit.text):
			text_edit.text += "\n"	
		cfc.LOG(msg)	

	text_edit.text += msg
		
	if text_edit.text.length() > 1000:
		flush_debug_display()
	
	var last_line = text_edit.get_line_count() - 1
	text_edit.cursor_set_line(last_line)
	text_edit.center_viewport_to_cursor()	

#WARNING: These are just strings, the actual enum is in CFConst
const StepStrings = [
	"GAME_NOT_STARTED",
	"PLAYER_MULLIGAN",
	"MULLIGAN_DONE",
	"IDENTITY_SETUP",
	"GAME_READY",
	"PLAYER_TURN",
	"PLAYER_DISCARD",
	"PLAYER_DRAW",
	"PLAYER_READY",
	"PLAYER_END",
	"VILLAIN_THREAT",
	"VILLAIN_ACTIVATES",
	"VILLAIN_DEAL_ENCOUNTER",
	"VILLAIN_REVEAL_ENCOUNTER",
	"VILLAIN_PASS_PLAYER_TOKEN",
	"VILLAIN_END",
	"ROUND_END",
	"SYSTEMS_CHECK"	
]

const DEFAULT_HERO_STATUS: = {
	CFConst.PHASE_STEP.PLAYER_TURN: HeroPhase.State.ACTIVE
}

var current_step = CFConst.PHASE_STEP.GAME_NOT_STARTED
var current_step_complete:bool = false
var clients_ready_for_next_phase:Dictionary = {}
#network_id -> the step (see _step_key) the other clients last asked to move on
#from, i.e. finished. Unlike clients_ready_for_next_phase, known by all clients
var clients_step_done:Dictionary = {}

func step_string_to_step_id(stepString:String) -> int:
	for i in CFConst.PHASE_STEP.values():
		if stepString.to_upper() == StepStrings[i]:
			return i
	return CFConst.PHASE_STEP.PLAYER_TURN #Default

func update_text():
	phaseLabel.text = StepStrings[current_step].capitalize()

# Called when the node enters the scene tree for the first time.
func _ready():
	reset(true)	
	gameData.registerPhaseContainer(self)
	update_text()
	
	
func _init():
	scripting_bus.connect("step_started", self, "_step_started")
	scripting_bus.connect("step_ended", self, "_step_ended")
	if gameData.run_auto_tests or CFConst.SKIP_MULLIGAN:
		current_step = CFConst.PHASE_STEP.MULLIGAN_DONE

func show_target_cancel_button():
	if target_cancel_button:
		target_cancel_button.visible = true

func hide_target_cancel_button():
	if target_cancel_button:
		target_cancel_button.visible = false
		
func _on_target_cancel():
	var owner_card = gameData.is_targeting_ongoing()
	if !owner_card:
		return
	owner_card.cancel_targeting()		

func reset(reset_phase:= true):
	clients_step_done = {}
	for child in container.get_children():
		container.remove_child(child)
		child.queue_free()
	heroesStatus = []
	
	#Target cancel button
	target_cancel_button = Button.new()
	target_cancel_button.text = "BTN_CANCEL"
	container.add_child(target_cancel_button)
	target_cancel_button.visible = false
	target_cancel_button.connect("pressed", self, "_on_target_cancel")
	
	#create the hero face buttons
	for i in range(gameData.get_team_size()):
		var hero_index = i+1
		var heroButton = heroPhaseScene.instance()
		heroButton.init_hero(hero_index)
		heroButton.name = "HeroButton" + str(hero_index)
		container.add_child(heroButton)
		heroesStatus.append(heroButton)
			
	#Create label, a bit below the hero badges
	var gap = Control.new()
	gap.rect_min_size.y = PHASE_LABEL_GAP
	gap.mouse_filter = Control.MOUSE_FILTER_IGNORE
	container.add_child(gap)
	phaseLabel = Label.new()
	phaseLabel.theme_type_variation = "BadgeLabel"
	container.add_child(phaseLabel)
	update_text()	
	
	if text_edit:
		flush_debug_display()
		text_edit.text = ""
	
	#reinit misc variables	
	set_current_step_complete(false, "reset") 	
	if (reset_phase):
		start_current_step()
		
#Moving to next step needs to happen outside of the signal processing to avoid infinite loops or recursive signals
var _dbg_cfc_ongoing_processes_timer := 0.0

var _process_status_msg = ""

func _process(delta: float) -> void:
	#before the game starts, only the setup flow (GameData.is_setup_flow):
	#what setup scripts start, no phase step
	if !gameData.is_game_started() and !gameData.is_setup_flow():
		_process_status_msg = "Game not started"
		return
	_log_if_phase_request_stuck()
	
	#don't move if the stack has something going on
	#NOTE: calling theStack.is_processing() here doesn't work: if the stack is idle
	#but not empty, it means it is waiting for some playing interruption
	if !gameData.theStack.is_phasecontainer_allowed_to_process():
		_process_status_msg = "!is_phasecontainer_allowed_to_process"
		return
			
	if gameData.user_input_ongoing or gameData.is_targeting_ongoing():
		_process_status_msg = "user_input_ongoing"
		return
		
	if cfc.game_paused:
		_process_status_msg = "game paused"
		return
		
	if cfc.get_modal_menu():
		_process_status_msg = "modal menu"
		return
		
	if gameData.is_announce_ongoing():
		_process_status_msg = "announce ongoing"
		return	
		
	if gameData.pending_network_ack():
		_process_status_msg = "pending network ack"
		return	

	if cfc.is_process_ongoing():
		_dbg_cfc_ongoing_processes_timer += delta
		if _dbg_cfc_ongoing_processes_timer > 5:
			var _error = 1
			print_debug("Error With ongoing processes")
			var _tmp = cfc._ongoing_processes.duplicate(true)
			for obj in _tmp:
				var _value = _tmp[obj]
			cfc.reset_ongoing_process_stack()
		_process_status_msg = "cfc process ongoing"	
		return
	_dbg_cfc_ongoing_processes_timer = 0.0

	#Step 4c: one pick for game flow. next_ready_work() returns the first
	#source in GameData.FLOW_ORDER that has work ready; only that one runs.
	var work = gameData.next_ready_work()
	match work:
		"inbox":
			#older than any priority script: the stack drains it
			_process_status_msg = "next_work: inbox"
			return
		"priority":
			var forced_scripts = gameData.execute_priority_scripts()
			if forced_scripts: #it either returns a bool (true if executing script) of a function (ongoing compute)
				_process_status_msg = "gameData priorirty scripts"
				return
			#priority scripts that just ran may have started something on the stack
			#(e.g. Blood to Spare's reveal activating an enemy). Whether it is still
			#running at this point depends on the client, so wait for the next frame,
			#where the checks above see the stack as it really is
			_process_status_msg = "gameData priority scripts just ran"
			return
		"death":
			#step 4d: a character with lethal damage dies before any new work
			_process_status_msg = "gameData death"
			gameData.process_next_death()
			return
		"sequence", "sequence_low":
			#played by GameData._process, which keeps the sequence gates
			_process_status_msg = "next_work: " + work
			return
		"immediate_encounter":
			#some encounters need to be revealed outside of their regular schedule
			# e.g. with surge
			_process_status_msg = "gameData immediate encounter"
			gameData.reveal_encounter(delta)
			return
		"attacker":
			#scheme and attack can happen outside of specific phases
			_process_status_msg = "gameData attackers"
			gameData.enemy_activates(delta)
			return
	#"encounter" and "phase": the step's own work below
	if !gameData.is_game_started():
		_process_status_msg = "setup flow: no phase step"
		return

	#step 4d: nothing left but the phase step, after a new stack object
	if work == "phase" and gameData.check_stack_idle():
		_process_status_msg = "stack_idle"
		return

	#a step change asked for while other work was ready
	if _deferred_phase_request and work == "phase":
		var request = _deferred_phase_request
		_deferred_phase_request = {}
		_process_status_msg = "deferred phase request"
		request_next_phase(request["caller"], request["mode"])
		return

	if please_start_next_step: 
		_process_status_msg = "please_start_next_step"
		request_next_phase("phaseContainer _process", 1)
		return

	_process_status_msg = "regular phase stuff"
	#phases that do something particular  in their process step
	match current_step:			
		CFConst.PHASE_STEP.PLAYER_TURN:
			#nothing automated in player turn, they will tell us when they're done
			return
		CFConst.PHASE_STEP.VILLAIN_ACTIVATES:
			#villain activate phase is doing some automated stuff in its process step
			gameData.enemy_activates(delta)
			return		
		CFConst.PHASE_STEP.VILLAIN_REVEAL_ENCOUNTER:
			if (!current_step_complete):
				gameData.reveal_encounter(delta)
			return	
	
	_process_status_msg = "last third"
	#other phases are just constantly requesting to move to the next step if they can	
	if (!current_step_complete) :
		_process_status_msg = "!current_step_complete"
		return		

	#sequence scripts were not ready but are still in the pipeline, we're not allowned to proceed
	if gameData.get_sequence_scripts(true):
		_process_status_msg = "gameData get_sequence_scripts"
		return
		
	match current_step:
		CFConst.PHASE_STEP.SYSTEMS_CHECK:
			if !gameData._multiplayer_desync:
				request_next_phase("from _process systems_check")	
		_:
			request_next_phase("from _process _:")				

	_process_status_msg = ""

func get_current_status():
	return {
		"_process_status_msg": _process_status_msg
	}

func offer_to_mulligan() -> void:
	cfc.add_ongoing_process(self, "offer_to_mulligan")
	var my_heroes = gameData.get_my_heroes()
	#campaign: more mulligans (Sinister Motives' reputation track)
	var mulligans = 1 + int(CampaignSteps.campaign_game_rule("extra_mulligans", 0))
	for hero_id in my_heroes:	
		var hero_card = gameData.get_identity_card(hero_id)
		for i in mulligans:
			#the next mulligan waits for the cards of the previous one to
			#be discarded and drawn: execute_scripts is over once the cards
			#are chosen, the stack then moves and draws them
			if i > 0:
				var waiting = _wait_for_stack_idle()
				if waiting is GDScriptFunctionState && waiting.is_valid():
					yield(waiting, "completed")
			var func_return = hero_card.execute_scripts(hero_card, "mulligan")
			if func_return is GDScriptFunctionState && func_return.is_valid():
				yield(func_return, "completed")	
	set_current_step_complete(true, "offer_to_mulligan")		
	cfc.remove_ongoing_process(self, "offer_to_mulligan")

#a few frames for the script just chosen to reach the stack, then until the
#stack is done with it
func _wait_for_stack_idle():
	for _i in 3:
		yield(get_tree(), "idle_frame")
	while !gameData.theStack.is_idle():
		yield(get_tree(), "idle_frame")

func identity_setup() -> void:
	cfc.add_ongoing_process(self, "identity_setup")	
	for i in range (gameData.get_team_size()): 
		var hero_id = i+1
		if hero_id in gameData.get_my_heroes():
			var identity_card = gameData.get_identity_card(hero_id)
			#only the owner runs it: replicated to the other clients
			var func_return = identity_card.execute_scripts(identity_card, "setup", {"replicate_to_all_clients": true})
			if func_return is GDScriptFunctionState && func_return.is_valid():
				yield(func_return, "completed")
	set_current_step_complete(true, "identity_setup")		
	cfc.remove_ongoing_process(self, "identity_setup")				

#called by gamedata once all encounters are revealed for the current hero
func all_encounters_done():
	if (current_step != CFConst.PHASE_STEP.VILLAIN_REVEAL_ENCOUNTER):
		var _error = 1
		return
	if current_step_complete:
		display_debug("calling all_encounters_done but it should already be the case")
		return
	display_debug("all_encounters_done for the current target hero")
	var result = _force_go_to_next_phase("all_encounters_done")	
	if !result:
		display_debug("all_encounters_done: tried to move to the next phase but got rejected")
		set_current_step_complete(false, "all_encounters_done (failure to go to next phase)")
	#request next phase forces the current step to be marked as incomplete
	#this doesn't work well for this case so I'm moving it	
	#set_current_step_complete(result, "all_encounters_done")
	
#called by gamedata once all enemy attacks are finished for the current hero
func all_enemy_attacks_finished():
	if (current_step != CFConst.PHASE_STEP.VILLAIN_ACTIVATES):
		var _error = 1
		return
	_force_go_to_next_phase("all_enemy_attacks_finished")	

func check_end_of_player_phase():
	if (current_step != CFConst.PHASE_STEP.PLAYER_TURN):
		return
		
	for hero_phase in heroesStatus:
		if hero_phase.current_state == HeroPhase.State.ACTIVE :
			return
		
	_force_go_to_next_phase()
	
#TODO - Actually verify with server what happens:
#- Ask server to update phase
#- Server tells us phase has changed
#- Update information
func _force_go_to_next_phase(caller = "") -> bool:
	if !caller:
		caller = "_force_go_to_next_phase"
	set_current_step_complete(true, caller + ", _force_go_to_next_phase")
	var result = request_next_phase(caller)
	return result

func _step_ended(
		_trigger_object = null,	
		trigger_details: Dictionary = {}):
	var step = trigger_details["step"]
	match step:
		CFConst.PHASE_STEP.GAME_READY:
			if gameData.run_auto_tests and cfc.is_game_master():
				if gameData.is_multiplayer_game:
					#in multiplayer, wait before starting auto tests, so that all clients are settled
					yield(get_tree().create_timer(5.0), "timeout")
				gameData.start_tests(gameData.run_auto_tests)
				gameData.run_auto_tests = []	
			pass	

func deactivate_hero(hero_id):
	var hero_phase = heroesStatus[hero_id -1]
	hero_phase.switch_status(HeroPhase.State.FINISHED)

func activate_hero(hero_id):
	var hero_phase = heroesStatus[hero_id -1]
	hero_phase.switch_status(HeroPhase.State.ACTIVE)	

#During the player turn, a hero whose player clicked "finished" and then
#plays or activates a card themselves is active again (their choice, so
#remembered in chosen_state). Not when the badge is only active for an
#interrupt or a response they are asked for: answering it does not resume
#their turn
func resume_finished_hero(hero_id):
	if current_step != CFConst.PHASE_STEP.PLAYER_TURN:
		return
	if hero_id < 1 or hero_id > heroesStatus.size():
		return
	var hero_phase = heroesStatus[hero_id -1]
	if hero_phase.chosen_state != HeroPhase.State.FINISHED:
		return
	if hero_phase.current_state != HeroPhase.State.FINISHED:
		return
	cfc._rpc(hero_phase, "switch_status", HeroPhase.State.ACTIVE, true)

#Makes the hero badge active to pass an interrupt or request next phase.
#new_step: a step starts, every hero gets its default status. Otherwise
#(the stack ran something, an interrupt is over...), during the player
#turn a hero goes back to what its player chose: a hero who clicked
#"finished" stays finished while the others play cards. An interrupt or a
#response they have to answer still makes them active meanwhile
#(GlobalScriptStack.activate_exclusive_hero)
func reset_hero_activation_for_step(hero_id, new_step := false):
	var hero_phase = heroesStatus[hero_id -1]
	var new_status = DEFAULT_HERO_STATUS.get(current_step, HeroPhase.State.FINISHED)
	if new_step:
		hero_phase.chosen_state = new_status
	elif current_step == CFConst.PHASE_STEP.PLAYER_TURN:
		new_status = hero_phase.chosen_state
	hero_phase.switch_status(new_status)	

func _step_started(	
		_trigger_object = null,
		trigger_details: Dictionary = {}):
	var step = trigger_details["step"]
	set_current_step_complete(false, "_step_started")

	#All heroes can now play
	if (step >= CFConst.PHASE_STEP.PLAYER_TURN):
		for i in range(gameData.get_team_size()):
			var hero_index = i+1
			reset_hero_activation_for_step(hero_index, true)
	
	match step:	
		CFConst.PHASE_STEP.PLAYER_MULLIGAN:
			offer_to_mulligan()
		CFConst.PHASE_STEP.IDENTITY_SETUP:
			identity_setup()			
		CFConst.PHASE_STEP.PLAYER_TURN:
			GameRecorder.add_entry(GameRecorder.ACTIONS.WAIT, "wait_for_player_turn")
			return
		CFConst.PHASE_STEP.PLAYER_DISCARD:
			_player_discard()
		CFConst.PHASE_STEP.PLAYER_DRAW:
			_player_draw()			
		CFConst.PHASE_STEP.PLAYER_READY:
			_player_ready()						
		CFConst.PHASE_STEP.PLAYER_END:
			_player_end()
		CFConst.PHASE_STEP.VILLAIN_THREAT:
			_villain_threat()
		CFConst.PHASE_STEP.VILLAIN_ACTIVATES:
			gameData.villain_init_attackers()
			#_villain_activates()						
		CFConst.PHASE_STEP.VILLAIN_DEAL_ENCOUNTER:
			_deal_encounters()	
		CFConst.PHASE_STEP.VILLAIN_REVEAL_ENCOUNTER:
			pass #do nothing but we don't want to mark it as complete	
		CFConst.PHASE_STEP.VILLAIN_PASS_PLAYER_TOKEN:
			gameData.next_first_player()
			set_current_step_complete(true, "_step_started")							
		CFConst.PHASE_STEP.ROUND_END:
			_round_end()
		CFConst.PHASE_STEP.SYSTEMS_CHECK:
			_systems_check()
		_:
			set_current_step_complete(true, "_step_started") # Do nothing				
	return 0

# a function to check if the phaseContainer is still running automatically
# through phases
# notably we don't want to be able to do interactions (from users, from automated test suite)
# while the phases are automatically proceeding
func is_in_progress()-> bool:
	return is_ready_for_next_phase() 

#returns true if nothing prevents me (player) from *asking* for next phase	
func would_be_ready_for_next_phase() -> bool:
	#don't move if the stack has something going on
	#NOTE: calling theStack.is_processing() here doesn't work: if the stack is idle
	#but not empty, it means it is waiting for some playing interruption
	if !gameData.theStack.is_phasecontainer_allowed_to_next_step():
		return false

	#encounters waiting to be revealed
	if (gameData.immediate_encounters):
		return false

	if gameData.gui_activity_ongoing():
		return false

	return true

#returns true if nothing prevents me (player) from *asking* for next phase			
func is_ready_for_next_phase() -> bool :
	if (!current_step_complete) :
		return	false
	return would_be_ready_for_next_phase()	


mastersync func client_ready_for_next_phase(current_phase, mode = 0):
	if (not cfc.is_game_master()):
		return -1
	var client_id = cfc.get_rpc_sender_id() 
	display_debug(str(client_id) + " is ready for next phase Their current phase is" + StepStrings[current_phase])
	
	#potential desync and tentative to fix, we only go up
	if clients_ready_for_next_phase.has(client_id):
		if current_phase > clients_ready_for_next_phase[client_id]:
			clients_ready_for_next_phase[client_id] = current_phase
	
	clients_ready_for_next_phase[client_id] = current_phase
	if (clients_ready_for_next_phase.size() == gameData.network_players.size()):
		#desync check. All clients should be at the same phase
		var _expected_current_phase = -1
		var desync = false
		for network_id in gameData.network_players:
			if _expected_current_phase == -1:
				_expected_current_phase = clients_ready_for_next_phase[network_id]
			if clients_ready_for_next_phase[network_id] != _expected_current_phase:
				desync = true
		if desync:
			display_debug("we have a discrepancy in next_phase attempts")
			display_debug(to_json(clients_ready_for_next_phase))
		else:
			clients_ready_for_next_phase = {}
			display_debug("everyone is ready for next phase, go")
			cfc._rpc(self,"proceed_to_next_phase", mode)
		
		
mastersync func client_unready_for_next_phase():
	if (not cfc.is_game_master()):
		return -1
	var client_id = cfc.get_rpc_sender_id() 

	if clients_ready_for_next_phase.has(client_id):
		clients_ready_for_next_phase.erase(client_id)


var _pending_next_phase_reply = false		
#a step change asked for while other game flow work was ready (step 4c):
#{caller, mode}, asked again by _process once the phase step is the pick
var _deferred_phase_request := {}
#when the current held request started waiting, and when it was last
#reported, to catch a step change that never happens (a held request and
#the sequence it waits for waiting on each other:
#test_1p_four_horsemen_pestilence_effect, next phase during Golden Horse's
#do_discard)
const PHASE_HELD_REPORT_DELAY_MS := 3000
var _phase_held_since_ms := 0
var _phase_held_last_report_ms := 0

#why the game can't move on: what the step change waits for, and why the
#next sequence step doesn't start
func _get_phase_held_details() -> String:
	var details = "flow " + to_json(gameData.get_flow_waiting_summary())
	if gameData.get_sequence_scripts(true):
		details += ", sequence: " + gameData.get_sequence_wait_reason()
	details += ", step_complete " + str(current_step_complete)
	return details

func _log_if_phase_request_stuck():
	if !_deferred_phase_request:
		_phase_held_since_ms = 0
		return
	var now = OS.get_ticks_msec()
	if !_phase_held_since_ms:
		_phase_held_since_ms = now
		_phase_held_last_report_ms = now
		return
	if now - _phase_held_last_report_ms < PHASE_HELD_REPORT_DELAY_MS:
		return
	_phase_held_last_report_ms = now
	gameData.theStack.log_flow("phase_still_held", "request after " + StepStrings[current_step] \
			+ " (" + str(_deferred_phase_request.get("caller", "")) + ") held for " \
			+ str((now - _phase_held_since_ms) / 1000) + "s, " + _get_phase_held_details(), true)
func request_next_phase(caller = "", mode = 0):
	if (!is_ready_for_next_phase()):
		return false
	if _pending_next_phase_reply:
		return true

	#the reveal step ends with this request, before it is marked complete
	var done_source = "encounter" if caller == "all_encounters_done" else ""
	var work = gameData.next_ready_work(done_source)
	#a sequence still pending belongs to the step that queued it, even when
	#it is not ready this frame (Thanos's Infinity Stone specials, queued at the
	#end of the attack). Only a player sequence that cannot start outside the
	#player turn lets the step end
	if work == "phase" and gameData.get_sequence_scripts(true):
		var reason = gameData.get_sequence_wait_reason()
		if reason != "player sequence: player not allowed to click":
			work = "sequence (" + reason + ")"
	if work != "phase":
		if !_deferred_phase_request:
			gameData.theStack.log_flow("phase_held", "request after " + StepStrings[current_step] + " (" + caller + ") waits for " + work \
					+ " - " + _get_phase_held_details(), true)
		_deferred_phase_request = {"caller": caller, "mode": mode}
		return false
	_deferred_phase_request = {}
	
	_pending_next_phase_reply = true	
	gameData.check_flow_start("phase", StepStrings[current_step], done_source)
	gameData.theStack.log_flow("phase", "request after " + StepStrings[current_step] + " (" + caller + ")")
	display_debug("I'm asking the master to move to next phase (" + caller +  "). I'm currently at " + StepStrings[current_step])	
	#set_current_step_complete(false, caller + ", request_next_phase")
	cfc._rpc_id(self,1, "client_ready_for_next_phase", current_step, mode)
	if gameData.is_multiplayer_game:
		cfc._rpc(self, "client_step_done", _step_key())
	return true
	
func unrequest_next_phase():
	_pending_next_phase_reply = false
	cfc._rpc_id(self,1, "client_unready_for_next_phase")	
	if gameData.is_multiplayer_game:
		cfc._rpc(self, "client_step_done", "")

#the round is part of the key: the same steps come back every round
func _step_key() -> String:
	return str(gameData.current_round) + ":" + str(current_step)

remote func client_step_done(step_key):
	clients_step_done[cfc.get_rpc_sender_id()] = step_key

#heroes of the other clients that haven't finished the current step yet,
#once this client has finished it (asked to move to the next one)
func get_heroes_not_done_with_step() -> Array:
	if !gameData.is_multiplayer_game or !_pending_next_phase_reply:
		return []
	var step_key = _step_key()
	var my_network_id = cfc.get_network_unique_id()
	var result = []
	for network_id in gameData.network_players:
		if network_id == my_network_id:
			continue
		if clients_step_done.get(network_id, "") == step_key:
			continue
		result += gameData.get_heroes_of_network_id(network_id)
	return result

func set_current_step_complete(value:bool, caller = ""):
	if value:
		if !caller:
			caller = "unknown"
	else:
		#cancel potential double-@hased ask to move to next step to avoid a deadlock
		please_start_next_step = false
	display_debug("marking current_step_complete as " + str(value) + " per request of " + caller )
	current_step_complete = value

func step_signal(signal_name):
	scripting_bus.emit_signal_on_stack(signal_name, null,  {"step" : current_step, "step_name":StepStrings[current_step] })
	
remotesync func proceed_to_next_phase(mode = 0):
	_pending_next_phase_reply = false
	_deferred_phase_request = {}
	current_step_complete = false #hardcoded here to avoid calling the function and create a deadlock		
	match mode:
		0:
			display_debug("master tells me to move to next phase, I'm currently at " + StepStrings[current_step] )	
			step_signal("step_about_to_end")
			step_signal("step_ended")
			please_start_next_step = true
			set_current_step_complete(true, "proceed_to_next_phase")
		1:	
			if !please_start_next_step:
				return
			
			if !gameData.theStack.is_phasecontainer_allowed_to_next_step():
				return
				
			please_start_next_step = false	
			#first step change of a new game (usually GAME_NOT_STARTED ->
			#PLAYER_MULLIGAN): setup has fully resolved. Not on step_started:
			#start_phaseContainer starts the current step again when all
			#clients are loaded, before the immediate encounters are revealed
			gameData.save_restart_point(StepStrings[current_step])
			if (current_step == CFConst.PHASE_STEP.SYSTEMS_CHECK):
				current_step = CFConst.PHASE_STEP.PLAYER_TURN
			elif current_step == CFConst.PHASE_STEP.PLAYER_END and gameData.skip_villain_phases > 0:
				#"Skip the next villain phase": the round ends
				gameData.skip_villain_phases -= 1
				current_step = CFConst.PHASE_STEP.ROUND_END
			elif ((current_step == CFConst.PHASE_STEP.VILLAIN_ACTIVATES) and gameData.villain_next_target(true, "proceed_to_next_phase")):
				current_step = CFConst.PHASE_STEP.VILLAIN_ACTIVATES
			elif ((current_step == CFConst.PHASE_STEP.VILLAIN_REVEAL_ENCOUNTER) and gameData.villain_next_target(true, "proceed_to_next_phase")):
				current_step = CFConst.PHASE_STEP.VILLAIN_REVEAL_ENCOUNTER		
			else:
				current_step+=1
			start_current_step()

func start_current_step():		
	step_signal("step_about_to_start")
	step_signal("step_started")	
	update_text()

func is_villain_phase():
	return (current_step >= CFConst.PHASE_STEP.VILLAIN_THREAT)

func is_player_phase():
	return !is_villain_phase()

func get_current_phase_name():
	return StepStrings[current_step]

func _player_draw():
	gameData.draw_all_players()
	set_current_step_complete(true, "_player_draw")
	pass	
	
func _player_ready():
	gameData.ready_all_player_cards()
	set_current_step_complete(true, "_player_ready")	
	pass	

func _player_discard():
	cfc.add_ongoing_process(self)
	var my_heroes = gameData.get_my_heroes()
	for hero_id in my_heroes:
		var hero_card = gameData.get_identity_card(hero_id)
		var _func_return = hero_card.execute_scripts(hero_card, "end_phase_discard")
		#while _func_return is GDScriptFunctionState && _func_return.is_valid():
		#	_func_return = _func_return.resume()
		while cfc.get_modal_menu():
			yield(get_tree().create_timer(0.05), "timeout")
	cfc.remove_ongoing_process(self)

	set_current_step_complete(true, "_player_discard")
	
func _villain_threat():
	gameData.villain_threat()
	set_current_step_complete(true, "_villain_threat")
	pass	

func _after_villain_threat():
	gameData.villain_init_attackers()
	set_current_step_complete(true, "_after_villain_threat")
	pass				

func _deal_encounters():
	gameData.deal_encounters()
	#yield(get_tree().create_timer(2), "timeout")
	set_current_step_complete(true, "_deal_encounters")
	pass

func _player_end():
	scripting_bus.emit_signal( "phase_ended", null, {"phase": "player_phase"})
	#give time to create the discard option
	set_current_step_complete(true, "_player_end") # Do nothing	

func _round_end():
	scripting_bus.emit_signal("phase_ended",null,  {"phase": "villain_phase"})
	gameData.end_round()
	set_current_step_complete(true, "_round_end")	
	pass

func savestate_to_json() -> Dictionary:
	var json_data:Dictionary = {
		"phase": StepStrings[current_step]
	}
	return json_data
	
func loadstate_from_json(json:Dictionary):
	var json_data = json.get("phase", null)
	if (null == json_data):
		return #TODO Error msg

	current_step = step_string_to_step_id(json_data)
	set_current_step_complete(true, "loadstate_from_json")

func _systems_check():
	while !would_be_ready_for_next_phase():
		yield(get_tree().create_timer(gameData.scaled_time(2.0)), "timeout")
	gameData.systems_check()
	#setting the step complete here.
	set_current_step_complete(true, "_systems_check") 
	pass
		
# Ensures proper cleanup when a card is queue_free() for any reason
func _on_tree_exiting():	
	flush_debug_display()

func _notification(what):
	if what == MainLoop.NOTIFICATION_WM_QUIT_REQUEST:
		flush_debug_display()

func resize():
		
	var screen_size = get_viewport().size /cfc.screen_scale
	#self.scale = cfc.screen_scale
	var margin_container = $MarginContainer
	margin_container.rect_scale = cfc.hardcoded_positions_modifier
	margin_container.margin_right = screen_size.x  /cfc.hardcoded_positions_modifier.x
	margin_container.margin_bottom = screen_size.y  /cfc.hardcoded_positions_modifier.y
