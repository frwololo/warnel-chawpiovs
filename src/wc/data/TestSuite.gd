# warning-ignore-all:UNUSED_ARGUMENT
# warning-ignore-all:UNUSED_VARIABLE
# warning-ignore-all:RETURN_VALUE_DISCARDED

class_name TestSuite
extends Node

const CampaignTestsScript = preload("res://src/wc/campaign/CampaignTests.gd")

#smaller numbers means the tests will run faster, but might lead to issues
#to visually see what a test is doing, set this value to e.g. 1.0 or 1.5
var min_time_between_steps: float = 2 #2
#if set to true, the min_time_between_steps value above will be replaced
#with either sped_up_time_between_steps or multiplayer_sped_up_time_between_steps
# (depending on 1 instance running or more), to run tests
#faster if there are lots of them
const adapt_speed_to_number_of_tests := true
const sped_up_time_between_steps: float = 0.2
const multiplayer_sped_up_time_between_steps: float = 0.5

var time_between_tests = 0.3 #waiting between tests to clean stuff up
#long amount of time to wait if the game state is not the one we expect
var long_wait_time: float = 1.2 #seen some failure at 1 s
var multiplayer_long_wait_time: float = 2.0 #below 2 sec fails for multiplayer
#same as above but for events that require a shorter patience time
var short_wait_time: = 0.3 #below 0.4 has had failures formultiplayer
var multiplayer_short_wait_time: = 0.8 #below 0.4 has had failures formultiplayer
#amount of time to wait if the test explicitely requests it
var max_wait_time: = 1.0
#"select" without a window yet: how long (seconds, total time, times the
#delay multiplier) to wait for it before failing the step. Proceeding
#without the window lost the action, and the next "select" answered the
#wrong prompt (test_2p_whirlwind_attack: the "cancel" against Whirlwind was
#lost, "Captain Marvel" defended against Whirlwind instead of Rhino, and the
#test timed out at Rhino's attack). Steps with "expected_to_fail" keep the
#short wait: no window is a possible, intended, outcome for them
const SELECT_WINDOW_MAX_WAIT := 10.0
var multiplayer_max_wait_time = 2.0
const shorten_animations = true
const STOP_AFTER_FIRST_FAILURE = true
#multiplayer: fail a test when a client timed out waiting for another one
#or a fingerprint desync was found, even if the end state is right
const FAIL_ON_SYNC_PROBLEMS = true

#Idle-based waits: instead of always sleeping for the full fixed duration
#(wait_a_bit, wait_a_lot, min_time_between_steps), we move on as soon as the
#game has been "settled" (waiting for user input, nothing animating, nothing
#running on any client) for this many consecutive frames.
#The fixed durations above remain the upper bound (safety net), so a wait
#is never longer than before.
#Set to false to get the old fixed-time behavior back.
const USE_IDLE_WAITS = true
#run_action wait loops check every frame instead of every 0.1s
const POLL_EVERY_FRAME = true
#fast flip animations and in-game pauses (gameData.timer_scale)
const SPEED_UP_GAME = true
const SETTLE_FRAMES_SOLO := 10
const SETTLE_FRAMES_MULTIPLAYER := 20
#remote clients: how long finalize_test_allclients waits at most for the
#master's last stack event to be resolved locally before checking the end state
const REMOTE_FINALIZE_MAX_WAIT_MS := 5000
#minimum delay between two test steps, even when the game is settled
const MIN_STEP_TIME_IDLE := 0.05
#longest wait for the game to be done after the last action, before
#checking the end state anyway (seconds, multiplied by get_delay_multiplier)
const FINALIZE_MAX_WAIT := 10.0
var _settled_frames := 0
#after an action, a client (master or remote) reports it complete once it is
#done processing it locally (is_locally_done), instead of waiting until
#"allowed to click" or the full timer. Set to false for the old behavior
const COMPLETE_WHEN_LOCALLY_DONE = true
var _locally_done_frames := 0
#master only: the last remote action ended with an input window open there
var _remote_waiting_for_input := false
#snapshot of the game state the last frame, the game is only considered
#settled if it doesn't change for SETTLE_FRAMES frames
var _last_game_signature = null
#timeline of the current test (state changes, actions, early exits),
#printed in the results file when the test fails
const TRACE_TESTS = true
var _trace := []
#per test durations, to report the slowest tests
var test_durations := {}
#parallel runs: tests run by the other instances, merged by the coordinator
var _merged_test_count := 0
var _test_start_ms := 0
#the test _test_start_ms belongs to. In multiplayer, the last client's result
#can arrive after reset_between_tests cleared current_test_file: every
#duration was then stored under "" and only the last one was reported
var _test_start_file := ""
var announce_verbose = false
var announce_verbose_whitelist:= ["running", "rng", "error", "warning"]
var last_rng_state = 0
var start_time = 0
var end_time = 0
var test_list_filters:= []
#texts of the announces (StackEventDisplay) shown during the current test,
#in order, lowercase and without bbcode. assert_announce_text looks for its
#text in the ones shown since the previous assert_announce_text matched
var _announce_log := []
var _announce_log_cursor := 0
#test file -> errors of its assert_announce_text steps (reported in results)
var text_errors = {}
#if true, a failed assert_announce_text also fails its test. A step can
#override this with "fail_test": true/false
var announce_text_errors_fail_tests := false

enum TestStatus {
	NONE,
	PASSED,
	SKIPPED,
	FAILED,
}

var count_delays = {}
var delays_timer = {}

const GRID_SETUP = CFConst.GRID_SETUP
const HERO_GRID_SETUP = CFConst.HERO_GRID_SETUP

#GUI components required for interaction
var initialized:bool = false
var text_edit:TextEdit = null

#All tests
var test_files:Array
var current_test:int = 0
var current_test_file:String = ""

var passed: Array = []
var failed: Array = []
var skipped: Array = []
var failed_reason: Array = []
var fail_details: Array = []

var skipped_reason: Array = []
var finished: bool = false
var forced_status: int = TestStatus.NONE

#current tests
var initial_state:Dictionary
var end_state:Dictionary
#campaign tests (CampaignTests): the campaign before and after the game
var init_campaign:Dictionary
var end_campaign:Dictionary
var additional_checks: Array
#optional: entries the game log must contain (see GameLog.check_expected)
var expected_log: Array
var test_conditions: Dictionary
var actions:Array
var current_action:int = 0
var current_playing_hero_id: int = 0
var _force_failed = ""

var game_loaded:bool = false

var delta:float = 0

#temporary variables to keep track of objects to interact with
var _current_selection_windows = []
var _current_targeting_card = null
var _current_targeted_card = null
var _action_ongoing: int = 0
var _cards_by_nickname:= {"initialized": false} 

var _allclients_finalized: = {}

func get_current_selection_window():
	if !_current_selection_windows:
		return null
	return _current_selection_windows.back()

#a selection window this client can answer (registered, not being freed)
func has_open_selection_window() -> bool:
	var window = get_current_selection_window()
	if !is_instance_valid(window):
		return false
	if window.is_queued_for_deletion():
		return false
	return true

func remove_selection_window(object):
	_current_selection_windows.erase(object)

func clean_selection_window():
	var to_append = []
	for obj in _current_selection_windows:
		if is_instance_valid(obj):
			to_append.append(obj)
	
	_current_selection_windows = to_append

func add_selection_window(window):
	_current_selection_windows.append(window)		

#for internal statistics to find slow stuff
func count_delay(_name):
	display_debug("test suite delayed by " + _name)
	if !count_delays.has(_name):
		count_delays[_name] = 0

	count_delays[_name] += 1	
		
func start_timer(func_name):
	if !delays_timer.has(func_name):
		delays_timer[func_name] = {}
	
	if delays_timer[func_name].get("start_time",0):
		return
	
	delays_timer[func_name]["start_time"] = OS.get_ticks_msec()
	
	
func stop_timer(func_name):
	if !delays_timer.has(func_name):
		delays_timer[func_name] = {}
			
	var my_start_time = delays_timer[func_name].get("start_time",0)
	if !my_start_time:
		return	
	
	var my_end_time = 	OS.get_ticks_msec()
	
	if !delays_timer[func_name].has("total"):
		delays_timer[func_name]["total"] = 0
	
	if !delays_timer[func_name].has("time"):
		delays_timer[func_name]["time"] = 0
		
	delays_timer[func_name]["total"] += 1
	delays_timer[func_name]["time"]+= (my_end_time - my_start_time)
	delays_timer[func_name]["start_time"] = 0

#adds an already measured duration to the "time details" report
func add_elapsed(func_name, ms:int, calls:int = 1):
	if !delays_timer.has(func_name):
		delays_timer[func_name] = {}
	delays_timer[func_name]["total"] = delays_timer[func_name].get("total", 0) + calls
	delays_timer[func_name]["time"] = delays_timer[func_name].get("time", 0) + ms

###
### Idle detection
###

#true if the game is waiting for a player decision and nothing is
#progressing on its own (locally, or on any client we know of)
func is_game_settled() -> bool:
	if !cfc.NMAP.has("board") or !is_instance_valid(cfc.NMAP.board):
		return false
	if cfc.NMAP.board.are_cards_still_animating():
		return false
	if gameData.immediate_encounters:
		return false
	if gameData.is_ongoing_blocking_announce():
		return false

	var stack = gameData.theStack
	for client_id in stack.all_clients_status:
		var client_mode = stack.get_client_status(client_id, "run_mode")
		if client_mode in [GlobalScriptStack.RUN_MODE.NO_BRAKES, GlobalScriptStack.RUN_MODE.PENDING_REQUEST_ACK]:
			return false
	if stack.run_mode in [GlobalScriptStack.RUN_MODE.NO_BRAKES, GlobalScriptStack.RUN_MODE.PENDING_REQUEST_ACK]:
		return false
	#a request was sent or a network event is still to be processed:
	#the game is about to change even if it still shows the previous
	#interaction window
	if !stack.is_idle(0) or stack._has_network_event_blocking_idle():
		return false

	#Explicitly waiting on a UI element the test interacts with
	#(the script that opened it is an ongoing process, that's expected)
	if cfc.get_modal_menu():
		return true
	if is_instance_valid(get_current_selection_window()):
		return true
	if is_instance_valid(_current_targeting_card) and _current_targeting_card.targeting_arrow.is_targeting:
		return true

	#Scripts still executing locally (costs, targeting results, card
	#movements...) can keep the stack looking idle for many frames
	#before anything is sent to the stack
	if cfc.is_process_ongoing():
		return false

	#a remote client reported it waits for its player's input
	if _remote_waiting_for_input:
		return true

	#Waiting for a player decision (e.g. interrupt window)
	if stack.run_mode == GlobalScriptStack.RUN_MODE.PENDING_USER_INTERACTION:
		return true

	#Main player turn with nothing running: the game won't move without input.
	#Game flow work still queued (a sequence, priority scripts, attackers...)
	#runs on its own: a "next_phase" sent before Golden Horse's do_discard
	#(test_1p_four_horsemen_pestilence_effect) was held and the game got stuck
	if phaseContainer().current_step == CFConst.PHASE_STEP.PLAYER_TURN and stack.is_idle() \
			and gameData.get_flow_waiting_summary().empty():
		return true

	#any other phase progresses on its own
	return false

#cheap fingerprint of the game state. Any change resets the settled counter
func _get_game_signature() -> Array:
	var stack = gameData.theStack
	return [
		stack.run_mode,
		stack.stack.size(),
		stack.my_script_requests_pending_execution,
		stack.pending_stack_yield.size(),
		stack.inbox._entries.size(),
		stack.interrupting_hero_id,
		stack.current_stack_uid,
		phaseContainer().current_step,
		cfc.is_process_ongoing(),
		is_instance_valid(get_current_selection_window()),
		cfc.get_modal_menu() != null,
		is_instance_valid(_current_targeting_card) and _current_targeting_card.targeting_arrow.is_targeting,
		to_json(gameData.get_flow_waiting_summary()),
	]

func trace(msg:String):
	if !TRACE_TESTS or _trace.size() > 500:
		return
	var t = OS.get_ticks_msec() - _test_start_ms if _test_start_ms else 0
	_trace.append(str(t) + "ms f" + str(Engine.get_idle_frames()) + " " + msg)

func _sort_by_duration_desc(a, b):
	return a[0] > b[0]

func _update_settled_frames():
	var signature = _get_game_signature()
	var changed = (signature != _last_game_signature)
	#remote clients too: their trace is the only view of their local work
	if changed and (game_loaded or !cfc.is_game_master()):
		trace("state [run_mode, stack, requests, yields, inbox, interrupting_hero, stack_uid, step, processes, selection, menu, targeting, flow] = " + str(signature) + " settled_check=" + str(is_game_settled()))
	_last_game_signature = signature
	if !changed and is_game_settled():
		_settled_frames += 1
	else:
		_settled_frames = 0
	if !changed and is_locally_done():
		_locally_done_frames += 1
	else:
		_locally_done_frames = 0

#called whenever the test suite does something to the game:
#settledness has to be observed again from scratch
func reset_settled():
	_settled_frames = 0
	_locally_done_frames = 0
	_last_game_signature = null

#game has been settled long enough that we can assume nothing else
#will happen without a player action
func is_settled() -> bool:
	return _settled_frames >= _settle_frames_needed()

func _settle_frames_needed() -> int:
	if gameData.is_multiplayer_game:
		return SETTLE_FRAMES_MULTIPLAYER
	return SETTLE_FRAMES_SOLO

#true if a window, menu or targeting arrow on this client waits for input
func _is_waiting_for_local_input() -> bool:
	if cfc.get_modal_menu():
		return true
	if is_instance_valid(get_current_selection_window()):
		return true
	if is_instance_valid(_current_targeting_card) and _current_targeting_card.targeting_arrow.is_targeting:
		return true
	return false

#true if this client has finished processing what its last action caused.
#Unlike is_game_settled, this doesn't look at the other clients or at the
#phase: whether the game as a whole is ready for the next step is the
#master's call (next_action waits for its own is_settled)
func is_locally_done() -> bool:
	if !cfc.NMAP.has("board") or !is_instance_valid(cfc.NMAP.board):
		return false
	if cfc.NMAP.board.are_cards_still_animating():
		return false
	if gameData.is_ongoing_blocking_announce():
		return false
	var stack = gameData.theStack
	#something was sent and is still to come back: the window on screen may
	#be about to change
	if stack.run_mode == GlobalScriptStack.RUN_MODE.PENDING_REQUEST_ACK:
		return false
	if !stack.is_idle(0) or stack._has_network_event_blocking_idle():
		return false
	#a script (even one still running) waits for this player's input
	if _is_waiting_for_local_input():
		return true
	if stack.run_mode == GlobalScriptStack.RUN_MODE.NO_BRAKES:
		return false
	if cfc.is_process_ongoing():
		return false
	return true

#short description of what this client is waiting on, for the reports
func get_local_wait_reason() -> String:
	var stack = gameData.theStack
	var parts = [GlobalScriptStack.RunModeStr[stack.run_mode]]
	if stack.run_mode == GlobalScriptStack.RUN_MODE.PENDING_USER_INTERACTION:
		parts.append("interrupting hero " + str(stack.interrupting_hero_id) \
			+ (" (mine)" if stack.interrupting_hero_id in gameData.get_my_heroes() else " (other)"))
	if phaseContainer().current_step != CFConst.PHASE_STEP.PLAYER_TURN:
		parts.append("step " + str(phaseContainer().current_step))
	if cfc.is_process_ongoing():
		parts.append("process ongoing")
	if _is_waiting_for_local_input():
		parts.append("local input window")
	if !stack.is_idle(0):
		parts.append("request pending")
	if stack._has_network_event_blocking_idle():
		parts.append("network event")
	if cfc.NMAP.board.are_cards_still_animating():
		parts.append("animating")
	if !stack.is_player_allowed_to_click():
		parts.append("not allowed to click")
	if !is_settled():
		parts.append("not settled")
	return PoolStringArray(parts).join(", ")

func _init():
	scripting_bus.connect("all_clients_game_loaded", self, "all_clients_game_loaded")
	scripting_bus.connect("selection_window_opened", self, "_selection_window_opened")
	scripting_bus.connect("card_selected", self, "_selection_window_closed")
	scripting_bus.connect("selection_window_canceled", self, "_selection_window_closed")
	scripting_bus.connect("initiated_targeting", self, "_initiated_targeting")	
	gameData.theAnnouncer.connect("announce_text_loaded", self, "_announce_text_loaded")
	create_text_edit()

func _announce_text_loaded(object, text):
	_announce_log.append(_normalize_announce_text(text))

func _normalize_announce_text(text) -> String:
	return cfc.remove_bbcode(str(text)).to_lower().strip_edges()

#index in _announce_log of the first announce (from the cursor on) that
#contains the text, -1 if none
func _find_announce_text(text) -> int:
	var my_text = _normalize_announce_text(text)
	for i in range(_announce_log_cursor, _announce_log.size()):
		if my_text in _announce_log[i]:
			return i
	return -1

func reset_between_tests():
	start_timer("reset_between_tests")
	cfc.set_game_paused(true)
	display_debug("reset_between_tests")
	#force close any open window:
	while _current_selection_windows:
		cancel_current_selection_window()
	game_loaded = false

	_cards_by_nickname = {"initialized": false} 
	gameData.cleanup_post_game()
	current_test_file= ""
	forced_status = TestStatus.NONE
	
	#current tests
	initial_state = {}
	end_state = {}
	init_campaign = {}
	end_campaign = {}
	gameData.campaign = null
	additional_checks = []
	expected_log = []
	test_conditions = {}
	actions = []
	current_action= 0
	current_playing_hero_id = 0



	delta = 0

	#temporary variables to keep track of objects to interact with
	_current_selection_windows = []
	_current_targeting_card = null
	_current_targeted_card = null
	_action_ongoing = 0
	_remote_waiting_for_input = false
	_force_failed = ""	
	_announce_log = []
	_announce_log_cursor = 0
	if cfc.is_game_master():
		var my_seed = "test suite"
		var my_state = 0
		cfc._rpc(self,"set_random_seed", my_seed, my_state)
		
		
	cfc.set_game_paused(false)
	stop_timer("reset_between_tests")
	
remotesync func set_random_seed(my_seed, my_state):
	cfc.LOG("setting random seed to " + str(my_seed) + ", state " + str(my_state))
	cfc.set_seed(my_seed, my_state)
		
func reset():
	start_time = Time.get_ticks_msec()
	end_time = 0
	if is_instance_valid(text_edit):
		text_edit.text = ""

	count_delays = {}
	delays_timer = {}
	test_durations = {}
	_test_start_ms = 0
	_merged_test_count = 0
	
	reset_between_tests()

	test_files = []
	current_test = 0


	passed = []
	failed = []
	skipped = []
	failed_reason = []
	fail_details = []

	skipped_reason = []
	text_errors = {}
	finished = false

	gameData.theAnnouncer.skip_announcer()
	Engine.set_target_fps(0)
	GameRecorder.deactivate()
	gameData.game_log.save_to_disk = false
	gameData.disable_desync_recovery()
		
	if 1 != cfc.get_network_unique_id():
		return
		
	load_test_files()
	var _next = next_test()
		
func _ready():
	cfc.connect("json_parse_error", self, "_loading_error")	
	reset()

func _loading_error(msg):
	text_edit.text = "ERROR: " + msg + "\n"
	

func create_text_edit():
	text_edit = TextEdit.new()  # Create a new TextEdit node
	text_edit.text = ""  # Set default text
	text_edit.rect_min_size = Vector2(300, 200)  # Set minimum size
	text_edit.wrap_enabled = true  # Enable text wrapping
	cfc.NMAP.board.add_child(text_edit)  # Add it to the current scene

	text_edit.anchor_left = 0.5
	text_edit.anchor_right = 0.9
	text_edit.anchor_top = 0
	text_edit.anchor_bottom = 0.2
	
	text_edit.set_syntax_coloring(true)
	text_edit.add_color_override("number_color", Color(0.88, 0.88, 0.88))
	text_edit.add_color_override("function_color", Color(0.88, 0.88, 0.88))
	text_edit.add_color_override("member_variable_color", Color(0.88, 0.88, 0.88))
	text_edit.add_color_region("<", ">", Color(1,1,0))
	text_edit.add_color_region("{", "}", Color(1,0.1,0.1))
	#text_edit.anchor_bottom = 0.5	


func announce(text:String, include_test_number:= true):
	if !is_instance_valid(text_edit):
		create_text_edit()
	start_timer("announce")
	if include_test_number:
		if !announce_verbose:
			var found = false
			for pattern in announce_verbose_whitelist:
				if pattern in text:
					found = true
					break
			if !found:
				stop_timer("announce")
				return
		text = str(current_test) + "/"+ str(test_files.size()) +"-" + text
	if text_edit.text.length() > 2000:
		text_edit.text = ""
		
	text_edit.text += text
	text_edit.text = text_edit.text	
	var last_line = text_edit.get_line_count() - 1
	text_edit.cursor_set_line(last_line)
	text_edit.center_viewport_to_cursor()
	
	stop_timer("announce")
	

#Gathers GUI objects from the game that we will be calling
func initialize_components():
	initialized = true

func phaseContainer():
	return gameData.phaseContainer

func _process(_delta: float) -> void:
	start_timer("_process")
	_timed_process(_delta)
	stop_timer("_process")

func _timed_process(_delta: float) -> void:			
	if (finished):
		return
	
	if (!initialized):
		initialize_components()

#	if phaseContainer.is_in_progress():
#		count_delay("phaseContainer")
#		return

	if !cfc.NMAP.has("board") or !is_instance_valid(cfc.NMAP.board):
		_settled_frames = 0
		return

	#runs on every client: wait loops in run_action may run on remote clients
	_update_settled_frames()

	if cfc.NMAP.board.are_cards_still_animating():
		count_delay("cards_animating")
		if game_loaded:
			add_elapsed("cards_animating (frames blocked)", int(_delta * 1000), 0)
		return
		
	#Game is still loading on some clients, do not run tests yet
	if (!game_loaded):
		return
		
	if !_cards_by_nickname.get("initialized", true):		
		_cards_by_nickname = {}
		for card in cfc.NMAP.board.get_all_cards(true):
			if card.properties.has("nickname"):
				var nickname = card.properties["nickname"].to_lower()
				_cards_by_nickname[nickname] = card	

	
	if (_action_ongoing):
		return	
	
	
	#only server is allowed to run the main process	
	if 1 != cfc.get_network_unique_id():
		return

	delta += _delta
	
	start_timer("next_action")	
	next_action()		
	stop_timer("next_action")
	return	

func get_delay_multiplier(my_action = {}):
	var wait_multiplier = 1
	if CFConst.DEBUG_ENABLE_NETWORK_TEST and CFConst.DEBUG_SIMULATE_NETWORK_DELAY:
		wait_multiplier = 40 *gameData.network_players.size() *gameData.network_players.size()
		var expected_to_fail = false
		if my_action:
			#if the test tells us the action is expcted to fail
			# (to test an evenement that shouldn't happen)
			#then we reduce the waiting time
			expected_to_fail = my_action.get("expected_to_fail", false)
			if expected_to_fail:
				wait_multiplier = 5
	if my_action:
		var wait_longer = my_action.get("wait_longer", false)	
		if wait_longer:
			wait_multiplier = wait_multiplier * 10
	return wait_multiplier	

func set_test_options(test_options:Array):
	test_list_filters = test_options

#_ready_delta: the part of _delta during which the stack accepted user
#interaction. The timeouts for the action's own window (select, target,
#choose...) count only that time: on a remote client, the action can arrive
#while the stack is still busy with what the previous action caused (the
#master moves on as soon as it is settled itself), and that wait used to eat
#the whole timeout, so the action ran before its window opened
func should_wait(my_action, _delta, _ready_delta = -1.0):
	var action_type = my_action.get("type", "")
	var action_value = my_action.get("value", "")	
	var expected_to_fail = my_action.get("expected_to_fail", false)		
	
	#I unfortunately have cases where the modal menu shows
	#up while not marked as "pending user interaction"
	#ritual combat is such an example, at the time of writing
	#see execute_scripts in Scriptingengine, for the culprit
	#For "select", only once its selection window is there: another modal
	#menu doesn't take the selection
	if cfc.get_modal_menu() and _delta > 0.2:
		if action_type == "choose":
			return false
		if action_type == "select" and has_open_selection_window():
			return false

	#a targeting arrow is waiting for its target: that is the user
	#interaction. A target chosen while a script is running (Vibranium Suit's
	#Special, run by Black Panther's response: the stack is running, neither
	#pending user interaction nor idle) waited below for the stack, the stack
	#waited for the target, until someone clicked
	if action_type == "target" and is_instance_valid(_current_targeting_card) \
			and _current_targeting_card.targeting_arrow.is_targeting:
		return false

	var delay_multiplier = get_delay_multiplier(my_action)

	#the master only starts a test step once its own cards are still, but a
	#remote client can still be moving cards (test loaded just before): a
	#click on a card still on its way to the hand is refused (state_exec is
	#not "hand" yet), and the action is lost (test_2p_spdr_suit_resource:
	#"play Psychic Link" did nothing, its payment window never opened)
	if action_type in ["play", "activate"] and cfc.NMAP.has("board") \
			and is_instance_valid(cfc.NMAP.board) and cfc.NMAP.board.are_cards_still_animating() \
			and _delta < max_wait_time * delay_multiplier:
		count_delay("cards_animating_before_action")
		return true

	#an announce is shown whenever its event goes on the stack, whatever the
	#test is doing: it can be on screen before this step (a reveal during the
	#villain phase) or come a bit later (the effect of the previous step). Wait
	#for it, but not for the game: a window waiting for the next step (the
	#defense choice of an attack) must not block it
	if action_type == "assert_announce_text":
		if _find_announce_text(action_value) >= 0:
			return false
		if _delta >= SELECT_WINDOW_MAX_WAIT * delay_multiplier:
			return false
		#nothing else will happen without a player action
		if _delta >= long_wait_time * delay_multiplier \
				and _locally_done_frames >= _settle_frames_needed():
			return false
		count_delay("action_assert_announce_text")
		return true

	if (action_type == "other"):
		match action_value:
			"wait_for_interrupt":
				if gameData.theStack.is_player_allowed_to_pass():
					return false
				if (!expected_to_fail) or (_delta <max_wait_time * delay_multiplier):
					count_delay("action_wait_for_interrupt")
					return true			
			"wait_for_player_turn":
				if (phaseContainer().current_step != CFConst.PHASE_STEP.PLAYER_TURN):
					if (!expected_to_fail) or (_delta <max_wait_time * delay_multiplier):
						count_delay("action_wait_for_player_turn")
						return true
					elif !expected_to_fail:
						announce("{warning} Timeout for "  + action_type + " " + str(action_value))					
						
			"wait_a_bit":
				if (_delta < max_wait_time   *gameData.network_players.size() *gameData.network_players.size()):
					if USE_IDLE_WAITS and _delta >= MIN_STEP_TIME_IDLE and is_settled():
						trace("wait_a_bit ends early after " + str(_delta) + "s")
						return false
					count_delay("action_wait_a_bit")
					return true
			"wait_a_lot":
				if (_delta < max_wait_time * 5 *gameData.network_players.size() *gameData.network_players.size()):
					if USE_IDLE_WAITS and _delta >= MIN_STEP_TIME_IDLE and is_settled():
						return false
					count_delay("action_wait_a_lot")
					return true
			"wait_for_select_menu":
				if !is_instance_valid(get_current_selection_window()):
					if (!expected_to_fail) or (_delta <max_wait_time * delay_multiplier):
						count_delay("action_wait_for_select_menu")
						return true	
			"gain_control":
				return false
			_:
				announce("{error}: unsupported request :" + action_value + "\n")
		return false				
	


	if (!gameData.theStack.is_accepting_user_interaction()):
		count_delay("stack")			
		return true	

	var wait_delta = _ready_delta if _ready_delta >= 0 else _delta

	#step 4d: a play now would be refused (a death or stack_idle goes first)
	if action_type in ["play", "activate"] and gameData.flow_blocks_new_action():
		count_delay("flow")
		return true

	#a pending sequence step makes attempt_to_play refuse the click: the
	#action would be lost (test_2p_on_the_run_sequencing_bug: "activate
	#Storm" sent while a sequence step was still pending, no Weather Control
	#menu, then every following action timed out)
	if action_type in ["play", "activate"] and gameData.sequence_blocks_player_clicks():
		count_delay("sequence")
		return true
	
		#wait a bit if we need to choose from a selection window but that window isn't there
	if (action_type == "select"):
		if !has_open_selection_window():
			if expected_to_fail:
				if (wait_delta <long_wait_time  * delay_multiplier):
					count_delay("action_select")
					return true
			#the window is expected: wait for it (an action sent while the
			#game was still getting to it), up to SELECT_WINDOW_MAX_WAIT of
			#total time. Then action_select fails the test
			elif (_delta < max(SELECT_WINDOW_MAX_WAIT, long_wait_time) * delay_multiplier):
				count_delay("action_select")
				return true
			else:
				announce("{warning} Timeout for "  + action_type + " " + str(action_value))
 
	if (action_type == "target"):
		if (!_current_targeting_card) :
			if wait_delta <long_wait_time  * delay_multiplier:
				count_delay("action_target")
				return true
			elif !expected_to_fail:
				announce("{warning} Timeout for "  + action_type + " " + str(action_value))	

	if (action_type == "choose"):
		if (!cfc.get_modal_menu()):
			if  wait_delta <long_wait_time  * delay_multiplier:
				count_delay("action_choose")
				return true
			elif !expected_to_fail:
				announce("{warning} Timeout for "  + action_type + " " + str(action_value))					

	#there's an issue where the offer to "pass" sometimes takes a few cycles
	if (action_type == "pass"):
		var hero_id = int(action_value)
		var heroPhase:HeroPhase = phaseContainer().heroesStatus[hero_id-1]
		if (! heroPhase.can_hero_phase_action() or ! heroPhase.can_hero_pass()) :
			if ( wait_delta <short_wait_time * delay_multiplier):
				count_delay("action_pass")
				if ( wait_delta >0.2):
					var _tmp = 1
				return true
			elif !expected_to_fail:
				announce("{warning} Timeout for "  + action_type + " " + str(action_value))					
	
	if (action_type == "next_phase"):
		var hero_id = int(action_value)
		var heroPhase:HeroPhase = phaseContainer().heroesStatus[hero_id-1]
		if (!heroPhase.can_hero_phase_action()):
			if ( wait_delta <long_wait_time * delay_multiplier):
				count_delay("action_nextphase")
				return true
			elif !expected_to_fail:
				announce("{warning} Timeout for "  + action_type + " " + str(action_value))					
			
	if (action_type in["play", "activate"]):
		var hero_id = self.get_hero_for_action(my_action)
		var card = get_card(action_value, hero_id)

		if !gameData.theStack.is_player_allowed_to_click(card):
			if  wait_delta <long_wait_time * delay_multiplier:
				count_delay("action_play")
				return	true		
			elif !expected_to_fail:
				announce("{warning} Timeout for "  + action_type + " " + str(action_value))					
								
	return false		

func should_wait_after_action(my_action, _delta):
	#checks a log, changes nothing in the game
	if my_action.get("type", "") == "assert_announce_text":
		return false
	var wait_time = long_wait_time *gameData.network_players.size() *gameData.network_players.size()
	if _delta >= wait_time:
		#the action is reported complete only because the timer ran out:
		#this is the wait we want to get rid of, record why it happened
		var reason = get_local_wait_reason()
		count_delay("after_action_timeout: " + str(my_action.get("type", "")) + " / " + reason)
		trace("after_action timeout (" + str(wait_time) + "s) for " + to_json(my_action) + ": " + reason)
		return false
	#old rule: done once clicking is allowed again (and, on a remote client,
	#once it is settled). It answers on the first frame in most cases
	#(play, activate, pass: 0 ms in the 2p suite)
	var allowed_to_click = gameData.theStack.is_player_allowed_to_click()
	if allowed_to_click and (cfc.is_game_master() or is_settled()):
		return false
	#remote client: the master only sees this client's work once it reaches
	#the stack. Report the action complete only when this client is settled
	#itself (the payment it just confirmed has been processed and sent, or a
	#window is waiting for the next action). Reported earlier, the master
	#saw nothing going on and sent the next action while the previous one
	#was still being paid locally (test_2p_spdr_suit_resource: "play
	#Tenacity" ran before Psychic Link was paid and played)
	if allowed_to_click:
		count_delay("remote_settle")
	#but "allowed to click" stays false while another hero has the
	#interrupt window, outside the player turn, or while a script waits for
	#this player's own target: the client then waited for the full timer.
	#So it's also done as soon as it has finished processing its own action
	#locally (the master checks the whole game before the next step)
	if COMPLETE_WHEN_LOCALLY_DONE:
		if _delta >= MIN_STEP_TIME_IDLE and _locally_done_frames >= _settle_frames_needed():
			return false
		count_delay("after_action_not_locally_done")
	return true


#processes the next action for the current test
#If no actions remaining, check final state and load the next test
#the campaign of a campaign test (init_campaign), with the team of the game
func _init_test_campaign():
	var heroes = []
	#the team, by hero id (from 1)
	for hero_id in range(1, gameData.team.size() + 1):
		var data: HeroDeckData = gameData.team[hero_id]["hero_data"]
		heroes.append({"hero_id": data.get_hero_id(), "deck_data": data.deck_data})
	gameData.campaign = CampaignTestsScript.build_state(init_campaign, heroes)
	if !gameData.campaign:
		force_fail_current_test("init_campaign: unknown campaign " + str(init_campaign.get("campaign_id", "")))

#a campaign test starting mid-game (init with a board): the game gets the
#campaign once it is loaded
func _ensure_test_campaign():
	if !init_campaign or !gameData.scenario:
		return
	if typeof(gameData.scenario.get_scenario_option("campaign")) == TYPE_DICTIONARY:
		return
	if !gameData.campaign:
		_init_test_campaign()
	if gameData.campaign:
		gameData.scenario.set_scenario_option("campaign", CampaignTestsScript.campaign_option(gameData.campaign))

func next_action():
	#TODO need to ensure the previous action and its effects are completed before moving to the next
	_ensure_test_campaign()

	if cfc.NMAP.board.are_cards_still_animating():
		return	
		

	#bug fix. Introduced to temporize tests
	#to let actions happen
	#TODO shouldn't be needed!
	#With idle waits, min_time_between_steps is only an upper bound: we move
	#on as soon as the game is settled
	if delta < min_time_between_steps:
		if !(USE_IDLE_WAITS and delta >= MIN_STEP_TIME_IDLE and is_settled()):
			add_elapsed("min_time_between_steps (frames waited)", int(get_process_delta_time() * 1000), 0)
			return
		trace("next step " + str(current_action) + " starts early after " + str(delta) + "s")
		
	if (actions.size() <= current_action):
#		if (delta < time_between_tests): 
#			#crappy way to wait for current actions to finish before finalizing test.
#			# Enable only if we can't find better ways to wait for animation
#			return
		#TODO bug fix
		#currently the phaseContainer runs its stuff independently
		#of the test suite, this can lead to desyncs at the test time
		#crappy way of dealing with it is to let the phase container run a bit
		#before finalizing the test
		var expected_phase = phaseContainer().step_string_to_step_id(end_state["phase"])
		var current_phase = phaseContainer().current_step
		var delay_multiplier = get_delay_multiplier()
		if ((expected_phase != current_phase) && delta < long_wait_time * delay_multiplier):
			count_delay("expected_phase")
			return
		#the last action can be reported complete by its timeout
		#(should_wait_after_action) while its effects still resolve: with
		#several test suites running in parallel, the end state was checked
		#with the stack still busy (test_1p_black_widow_villain_preparation:
		#Maria Hill's damage from the Grappling Hook not dealt yet). Wait for
		#this client to be done, within a limit (a test can end on a game
		#that never settles)
		if _locally_done_frames < _settle_frames_needed():
			if delta < FINALIZE_MAX_WAIT * delay_multiplier:
				count_delay("finalize_not_locally_done")
				return
			trace("finalize: not locally done after " + str(delta) + "s (" + get_local_wait_reason() + ")")
			
		game_loaded = false
		var func_return = finalize_test()
		return false	

	var my_action = actions[current_action]
	var action_type = my_action.get("type", "")
	var action_value = my_action.get("value", "")

			

	delta = 0

	#look ahead (targeting, etc...)
	if actions.size() > current_action + 1:
		var next_action = actions[current_action + 1]
		var next_action_type = next_action.get("type", "")
		var next_action_value = next_action.get("value", "")
		match next_action_type:
			"target":
				cfc._rpc(self,"set_upcoming_target", next_action_value)			
	
	process_action(my_action)
	if my_action.get("simultaneous_action", {}):
		var simultaneous_action = my_action["simultaneous_action"]
		process_action(simultaneous_action, true)
	
	current_action += 1

	#look ahead (messaging)
	if actions.size() > current_action:
		var next_action = actions[current_action]
		var next_action_type = next_action.get("type", "")
		var next_action_value = next_action.get("value", "")	
		announce("upcoming: " + next_action_type + " - " + str(next_action_value) + ")\n")
	return

func get_hero_for_action(my_action:Dictionary):
	var hero: int = int(my_action.get("hero", 0))
	#If hero is 0 we'll try to guess it from the card
	#hero 1 belongs to the master player, runing the test suite
	#Other heroes will receive the test request via rpc

	if (!hero):
		#guessing hero from action/card
		hero = 1 #default
		var action_type: String = my_action.get("type", "play")
		var action_value = 	my_action.get("value", "")
		match action_type:
			"activate":
				hero = get_card_owner_hero_id(action_value)
			"play":
				hero = get_card_owner_hero_id(action_value)
			"choose":
				hero = get_default_hero()
			"target":
				hero = get_default_hero()
			"select":
				hero = get_default_hero()
			"next_phase",\
			"pass":
				hero = int(action_value)
				
	
			"other":
				hero = get_default_hero()
			_:
				hero = get_default_hero()
				
	#finally if nothing else works
	if !hero:
		hero = 1
	return hero	

#The bulk of the GUI control to process one event	
func process_action(my_action:Dictionary, skip_play_tests:= false):
			
	
	current_playing_hero_id = get_hero_for_action(my_action)
	_remote_waiting_for_input = false
	my_action["hero"] = current_playing_hero_id #This will pass the determined hero id to the rpc call 
	var network_player_id = get_hero_player_network_owner(current_playing_hero_id)
	_action_ongoing +=1
	cfc._rpc_id(self, network_player_id, "run_action", my_action, skip_play_tests)

func get_hero_player_network_owner(hero_id):
	var player = 1
	var player_data:PlayerData = gameData.get_hero_owner(hero_id)
	if (player_data):
		player = player_data.get_id()		
	return gameData.id_to_network_id[player]
	
mastersync func action_complete(waiting_for_input = false):
	if !_action_ongoing:
		var _error = 1
		return
		
	_action_ongoing -=1
	#a remote client finished its action with a window, menu or targeting
	#arrow open: the game waits for its input, even if the master sees
	#nothing to do locally (e.g. outside the player turn)
	var sender = cfc.get_rpc_sender_id()
	_remote_waiting_for_input = bool(waiting_for_input) and sender and sender != 1
	#master side: next step only once the game is settled again
	reset_settled()

	
remotesync func run_action(my_action:Dictionary,  skip_play_tests:= false):	
	#valid types: play, activate, choose, target, select, pass ("next_phase" is a synonym), other
	# Play: play a card
	# activate: double click on a card to activate its ability 
	#For "other", valid values are TBD
	display_debug("running " + to_json(my_action))
	trace("run_action requested " + to_json(my_action))
	var _delta = 0
	var _ready_delta = 0.0
	if !skip_play_tests:
		start_timer("should_wait")
		while should_wait(my_action, _delta, _ready_delta):
			display_debug("waiting for " + to_json(my_action))
			#poll every frame (used to be every 0.1s, rounding every wait up)
			if POLL_EVERY_FRAME:
				var _before_ms = OS.get_ticks_msec()
				yield(get_tree(), "idle_frame")
				var frame_time = (OS.get_ticks_msec() - _before_ms) / 1000.0
				_delta += frame_time
				if gameData.theStack.is_accepting_user_interaction():
					_ready_delta += frame_time
			else:
				yield(get_tree().create_timer(0.1), "timeout")
				_delta += 0.1
				if gameData.theStack.is_accepting_user_interaction():
					_ready_delta += 0.1
		stop_timer("should_wait")
	
	display_debug("executing test step: " + to_json(my_action))
	var action_type: String = my_action.get("type", "play")
	var action_value = 	my_action.get("value", "")
	var action_hero = my_action["hero"]
	
	if (!action_value):
		#TODO error
		return
	
	announce("action: " + action_type + " - " + str(action_value) + " (hero " + str(action_hero) +")\n")
	var action_comment = my_action.get("_comments", "")
	if (action_comment):
		announce("<" + action_comment + ">\n")
	
	if gameData.get_current_local_hero_id() != action_hero:
		gameData.select_current_playing_hero(action_hero)
		
	match action_type:
		 #activate and play are actually the same behavior
		"activate":
			action_activate(action_hero, action_value)
		"play":
			action_play(action_hero, action_value)
		"select":
			action_select(action_hero, action_value, my_action.get("expected_to_fail", false))
		"target":
			action_target(action_hero, action_value)
		"choose":
			action_choose(action_hero, action_value)
		"next_phase",\
		"pass":
			action_pass(action_hero)			
		"other":
			action_other(my_action)
		"assert_announce_text":
			action_assert_announce_text(my_action)			
		_:
			#TODO error
			var _error = 1
			
	trace("action performed " + to_json(my_action))
	reset_settled()
	_delta = 0
	start_timer("should_wait_after_action")
	while should_wait_after_action(my_action, _delta):
		if POLL_EVERY_FRAME:
			var _before_ms = OS.get_ticks_msec()
			yield(get_tree(), "idle_frame")
			_delta += (OS.get_ticks_msec() - _before_ms) / 1000.0
		else:
			yield(get_tree().create_timer(0.1), "timeout")
			_delta += 0.1
	stop_timer("should_wait_after_action")				
	#per action type, to see which kind of step the clients wait on
	add_elapsed("after_action " + action_type, int(_delta * 1000))
	trace("action complete after " + str(_delta) + "s")
	cfc._rpc_id(self,1, "action_complete", _is_waiting_for_local_input())

	var new_rng_state = cfc.game_rng.state
	if new_rng_state != last_rng_state:
		announce("new rng state:" + str(cfc.game_rng.state) + "(previously: " + str(last_rng_state) +")\n")
		last_rng_state = new_rng_state
	return

func display_debug(text):
	gameData.display_debug("{testsuite} " + text)

func action_other(action):
	var action_value = action["value"]
	match action_value:
		"gain_control":
			gameData.theAnnouncer.skip_announcer(false)
			var enable_piles = action.get("enable_piles", true)
			if enable_piles:
				var piles = cfc.get_tree().get_nodes_in_group("piles")
				for pile in piles:
					pile.allow_facedown_popup = true
			finished = true #forces pause the test suite to give user control

func action_play(hero_id, card_id_or_name):
	var card:WCCard = get_card(card_id_or_name, hero_id)
	if !card:
		var _error = 1
		announce("error, couldn't find card " + str(card_id_or_name))
		return
	card.attempt_to_play(true)
	return
	
func action_activate(hero_id, card_id_or_name):
	return action_play(hero_id, card_id_or_name)

func action_select(hero_id, action_value, expected_to_fail = false):
	var chosen_cards: Array = []
	if typeof(action_value) == TYPE_ARRAY:
		chosen_cards = action_value
	else:
		action_value = action_value.to_lower()
		match action_value:
			"ok":
				var ok_result = ok_current_selection_window()
				if ok_result != "done":
					_select_action_failed(hero_id, action_value, ok_result, expected_to_fail)
				return
			"cancel":
				var cancel_result = cancel_current_selection_window(false)
				if cancel_result != "done":
					_select_action_failed(hero_id, action_value, cancel_result, expected_to_fail)
				return
			_:
				chosen_cards = [action_value]
	
	if !is_instance_valid(get_current_selection_window()):
		var _error = 1
		clean_selection_window()
		_select_action_failed(hero_id, action_value, "no_window", expected_to_fail)
		return
	
	for i in range (chosen_cards.size()):
		chosen_cards[i] = get_corrected_card_id(chosen_cards[i])
	
	var result = {}
	var current_window = get_current_selection_window()	
	if (chosen_cards):
		result = current_window.select_cards_by_name(chosen_cards)
		chosen_cards = result.get("selected_cards", [])
		#diagnostics: what the window counted, and whether it closed
		var selected_names = []
		for c in chosen_cards:
			selected_names.append(c.canonical_name if is_instance_valid(c) else str(c))
		trace("select in '" + str(current_window.window_title) + "': selected " + to_json(selected_names) \
				+ " count=" + str(current_window.get_count(chosen_cards)) \
				+ " needed=" + str(current_window.get_selection_count(chosen_cards)) \
				+ " type=" + str(current_window.selection_type) \
				+ " closed=" + str(result.get("window_closed", false)))
		
	if (chosen_cards and result.get("window_closed", false)):
		remove_selection_window(current_window)
	return

#"done", "refused" (the window didn't accept it) or "no_window"
func ok_current_selection_window() -> String:
	if !is_instance_valid(get_current_selection_window()):
		var _error = 1
		clean_selection_window()
	
	var current_window = get_current_selection_window()		
	if (current_window):
		var closed_ok = current_window.attempt_ok()
		if closed_ok:
			remove_selection_window(current_window)
			return "done"
		return "refused"
	return "no_window"

#"done", "refused" (the window can't be canceled) or "no_window"
func cancel_current_selection_window(force_cancel = true) -> String:
	if !is_instance_valid(get_current_selection_window()):
		var _error = 1
		clean_selection_window()
	
	var current_window = get_current_selection_window()		
	if (current_window):
		var closed_ok = true
		if force_cancel:
			current_window.force_cancel()
		else:
			closed_ok = current_window.attempt_cancel()
		if closed_ok:
			remove_selection_window(current_window)
			return "done"
		return "refused"
	return "no_window"

#a "select" (cards, ok or cancel) that could not be done. It used to be
#silently skipped and the test went on, one answer behind. Traced either
#way; with "expected_to_fail" that's an intended outcome, otherwise the
#test fails at this step and stops (the next actions would answer the wrong
#prompts, and a wait for the player turn would never end)
func _select_action_failed(hero_id, action_value, reason, expected_to_fail):
	var msg = "select " + str(action_value) + " (hero " + str(hero_id) + "): "
	match reason:
		"no_window":
			msg += "no selection window"
		"refused":
			msg += "the selection window refused it"
		_:
			msg += str(reason)
	if expected_to_fail:
		trace(msg + " (expected_to_fail)")
		return
	trace("STEP FAILED: " + msg)
	announce("{error} " + msg + "\n")
	force_fail_current_test("step failed: " + msg)
	cfc._rpc_id(self, 1, "abort_current_test", "step failed on client " + str(cfc.get_network_unique_id()) + ": " + msg)

#master: a step failed (see _select_action_failed). The test is failed and
#finalized once that action completes, instead of running the remaining
#actions against the wrong prompts
mastersync func abort_current_test(msg):
	if !_force_failed:
		force_fail_current_test(msg)
	trace("aborting test: " + str(msg))
	current_action = actions.size()

func cancel_targeting():
	if (_current_targeting_card):
		var result = _current_targeting_card.targeting_arrow.cancel_targeting()
		_current_targeting_card = null	
	
func action_target(hero_id, action_value):
	if action_value.to_lower() == "cancel":
		cancel_targeting()
		return
	var target_card = get_card(action_value, hero_id)

	if (_current_targeting_card):
		var result = _current_targeting_card.targeting_arrow.force_select_target(target_card)
		if result:
			_current_targeting_card = null
	return
	
func action_choose(hero_id, action_value):
	var menu = cfc.get_modal_menu()
	if !menu:
		#TODO error handling
		var _error =1	
		return
		
	if !menu.has_method("force_select_by_title"):
		#TODO error handling
		var _error =1	
		return
	if typeof(action_value) != TYPE_STRING:
		action_value = str(action_value)			
	menu.force_select_by_title(action_value.to_lower())

#clicked on next phase. Value is the hero id	
func action_pass(hero_id):
	var heroPhase:HeroPhase = phaseContainer().heroesStatus[hero_id -1]
	var result = heroPhase.heroPhase_action()
	return		

#{"type": "assert_announce_text", "value": "<text>"}: an announce containing
#<text> (case and bbcode ignored) was shown since the previous
#assert_announce_text matched (or since the test started). Asserts are
#matched in order: two asserts need two announces.
#Optional "fail_test": true/false, default announce_text_errors_fail_tests.
#Errors are listed under "Text Errors" in the results
func action_assert_announce_text(action):
	var my_text = str(action.get("value", ""))
	var index = _find_announce_text(my_text)
	if index >= 0:
		trace("announce text found: " + my_text)
		_announce_log_cursor = index + 1
		return
	var msg = "expected:\n" + _normalize_announce_text(my_text) + "\nannounces shown:\n"
	if _announce_log_cursor >= _announce_log.size():
		msg += "(none)\n"
	for i in range(_announce_log_cursor, _announce_log.size()):
		msg += "- " + _announce_log[i] + "\n"
	trace("announce text not found: " + my_text)
	var fail_test = action.get("fail_test", announce_text_errors_fail_tests)
	cfc._rpc_id(self, 1, "announce_text_error", msg, fail_test)

#master: results are reported from the master. The step can run on a
#remote client (the hero it's for belongs to that client)
mastersync func announce_text_error(msg, fail_test):
	if !text_errors.has(current_test_file):
		text_errors[current_test_file] = []
	text_errors[current_test_file].append(msg + "\n")
	if fail_test and !_force_failed:
		force_fail_current_test("announce text: " + msg)

func get_default_hero() -> int:
	#TODO error handling
	return 1
	
func get_card_owner_hero_id(card_id_or_name:String)-> int:
	var card:WCCard = get_card(card_id_or_name, 1)
	if (!is_instance_valid(card)):
		return 0 #TODO error handling
	return card.get_controller_hero_id()

func get_card_from_pile(card_id_or_name:String, pile:CardContainer):
	var card_id = get_corrected_card_id(card_id_or_name)
	if (!pile):
		return null
		
	var pile_cards = pile.get_all_cards()
	for card in pile_cards:
		if !is_instance_valid(card):
			continue
		if card.canonical_id == card_id:
			return card 
	return null	

func get_any_card():
	var board_cards = cfc.NMAP.board.get_all_cards()
	for c in board_cards:
		if !is_instance_valid(c):
			continue
		return c
	return null
					
#Find a card object (on the board, etc...)
#requesting_hero_id is an indicator to help choosing the right card in case there are multiple cards of the same name on the board
func get_card(card_id_or_name:String, requesting_hero_id):
	
	#attempt to get by nickname first
	var lc_card = card_id_or_name.to_lower()
	if _cards_by_nickname.get(lc_card, null):
		return _cards_by_nickname[lc_card]	
	
	var card_id = get_corrected_card_id(card_id_or_name)
	#TODO Search in modal windows?
	
	#look for playing hero board first
	var card = get_card_in_hero_board(card_id, requesting_hero_id)
	if card:
		return card
	
	#didn't find it, we look in other hero piles	
	for i in range(gameData.get_team_size()):
		var hero_id = i+1
		if hero_id == requesting_hero_id:
			continue

		card = get_card_in_hero_board(card_id, hero_id)
		if card:
			return card
			
	#search on board
	var board_cards = cfc.NMAP.board.get_all_cards()
	for c in board_cards:
		if !is_instance_valid(c):
			continue
		if c.canonical_id == card_id:
			return c

	#look at top of piles
	var pile_cards = cfc.NMAP.board.get_top_card_of_each_pile()
	for c in pile_cards:
		if !is_instance_valid(c):
			continue
		if c.canonical_id == card_id:
			return c

	#look again in all cards, including in all piles
	var all_cards = cfc.NMAP.board.get_all_cards(true)
	for c in all_cards:
		if !is_instance_valid(c):
			continue
		if c.canonical_id == card_id:
			return c
	
	#Try to search by name on the board:
	var found = cfc.NMAP.board.find_card_by_name(card_id_or_name)
	if found:
		return found
		
	#try by including piles
	found = cfc.NMAP.board.find_card_by_name(card_id_or_name, false, true)
	if found:
		return found

	#try by including back of cards
	found = cfc.NMAP.board.find_card_by_name(card_id_or_name, true, true)
	if found:
		return found
	
	return null

func get_card_in_hero_board(card_id, hero_id):
	#search in hero ghosthands in priority

	var hand_name = "ghosthand" + str(hero_id)
	var pile:CardContainer = cfc.NMAP.get(hand_name)
	var card:WCCard = get_card_from_pile(card_id,  pile)	
	if (card and is_instance_valid(card)):
		return card	
	
	#prioritize requesting hero id board
	#search in my hero hand
	hand_name = "hand" + str(hero_id)
	pile = cfc.NMAP.get(hand_name)
	card = get_card_from_pile(card_id, pile)	
	if (card and is_instance_valid(card)):
		return card	
	
	#search in hero piles and grids
	for grid_name in HERO_GRID_SETUP.keys():
		var grid_info = HERO_GRID_SETUP[grid_name]
		var real_grid_name = grid_name + str(hero_id)	
		if "pile" == grid_info.get("type", ""):
			pile = cfc.NMAP.get(real_grid_name)
			card = get_card_from_pile(card_id, pile)	
			if (card and is_instance_valid(card)):
				return card
		else:	
			var grid = cfc.NMAP.board.get_grid(real_grid_name)
			for c in grid.get_all_cards():
				if c.canonical_id == card_id:
					return c
					
#Check the end state for the current test
func finalize_test():
	cfc._rpc(self,"finalize_test_allclients", forced_status, 1, gameData.theStack.current_stack_uid)
	return

mastersync func test_finalized(result):
	var client_id = cfc.get_rpc_sender_id() 
	_allclients_finalized[client_id] = result
	if _allclients_finalized.size() == gameData.network_players.size():
		if _test_start_ms:
			test_durations[_test_start_file] = OS.get_ticks_msec() - _test_start_ms
			_test_start_ms = 0
		for id in _allclients_finalized:
			var success = _allclients_finalized[id]
			if success == TestStatus.FAILED:
				if _allclients_finalized[1] == TestStatus.PASSED:
					announce("fail on remote client")
					passed.erase(current_test_file)
					failed.append(current_test_file)
					self.fail_details.append("failure on remote client " + str(id))
				if STOP_AFTER_FIRST_FAILURE:
					current_test = test_files.size()
					announce("failed one test, ABORTING EARLY\n", false)
		_allclients_finalized = {}
		var _next = next_test()

#converts test data in place into json format loadable by the game engine
func format_for_game(gamestate):
	var board_data = gamestate.get("board", {})
	for zone in board_data.keys():
		var new_zone_data = []
		var zone_data = board_data[zone]
		for card_data in zone_data:
			if typeof(card_data) == TYPE_STRING:
				card_data = {"card": card_data}
			new_zone_data.append(card_data)
		board_data[zone] = new_zone_data
		

func force_fail_current_test(msg):
	_force_failed = msg

func check_test_passed(current_gamestate):
	if _force_failed:
		failed_reason.append(_force_failed)
		return false
		
	if !(is_element1_in_element2(end_state, current_gamestate)):
		return false

	#campaign tests: the campaign after the game (the master's)
	if end_campaign and cfc.is_game_master():
		if !gameData.campaign:
			failed_reason.append("end_campaign: no campaign")
			return false
		var actual = CampaignTestsScript.state_dict(gameData.campaign)
		var expected = CampaignTestsScript.normalize(end_campaign, gameData.campaign.campaign_id)
		if !is_element1_in_element2(expected, actual, "campaign"):
			failed_reason.append("campaign: " + JSON.print(actual, "\t"))
			return false

	#multiplayer: a timeout or a desync means the clients took different
	#paths, even when the end state comes out right
	if FAIL_ON_SYNC_PROBLEMS and gameData.is_multiplayer_game and gameData.theStack.sync_problems:
		var sync_reason = "sync problems: " + to_json(gameData.theStack.sync_problems)
		#what the master found out about them (also in the log)
		for detail in gameData.theStack.sync_problem_details:
			sync_reason += "\n\t\t" + str(detail).replace("\n", "\n\t\t")
		failed_reason.append(sync_reason)
		return false

	#opt-in per test: fail when the game started a piece of work that
	#next_work() (the flow order) did not expect. Catches out-of-order
	#flow even when both clients made the same mistake (no desync)
	if test_conditions.get("fail_on_flow_mismatch", false) and gameData.next_work_stats["mismatch"]:
		failed_reason.append("flow out of order: " + str(gameData.next_work_stats["mismatch"]) + " next_work mismatch(es), see {flow} mismatch in logs")
		return false
	
	for check in additional_checks:
		var func_name = check.get("func_name", "")
		var func_params = check.get("func_params", {})
		var owner_card = get_any_card()
		var value = cfc.ov_utils.dummy_func_name_run(owner_card, owner_card, func_name, func_params)
		if !value:
			failed_reason.append("failed additional check" + JSON.print(check))
			return false

	if expected_log:
		var log_error = gameData.game_log.check_expected(expected_log)
		if log_error:
			failed_reason.append(log_error + "\n***Game log:\n" + gameData.game_log.dump_text())
			return false
	
	return true

#master_stack_uid: the master's current_stack_uid when it decided the test
#was over. The master only waits for its own state to settle: a slower
#remote client could still be resolving the last action (or not have
#received it yet) and was checked too early, then once more 0.3 s later.
#test_2p_hand_cannon failed this way on the remote client (villain without
#damage: the Hand Cannon attack hadn't resolved there yet)
remotesync func finalize_test_allclients(force_status:int, attempts = 1, master_stack_uid = -1):
	var result = force_status
	#last minute cleanup
	cancel_targeting()
	
	if (force_status != TestStatus.NONE):
		match force_status:
			TestStatus.PASSED:
				passed.append(current_test_file)
			TestStatus.FAILED:
				failed.append(current_test_file)
			TestStatus.SKIPPED:
				skipped.append(current_test_file)
		return

	if master_stack_uid >= 0 and !cfc.is_game_master():
		var wait_start = OS.get_ticks_msec()
		var max_wait_ms = REMOTE_FINALIZE_MAX_WAIT_MS * get_delay_multiplier()
		while OS.get_ticks_msec() - wait_start < max_wait_ms:
			if gameData.theStack.current_stack_uid >= master_stack_uid and is_locally_done():
				break
			yield(get_tree(), "idle_frame")
		var waited = OS.get_ticks_msec() - wait_start
		if waited > 0:
			add_elapsed("remote finalize wait for the master's stack", waited, 1)
		trace("finalize: local stack uid " + str(gameData.theStack.current_stack_uid) \
				+ ", master " + str(master_stack_uid) + ", waited " + str(waited) + "ms")

	var current_gamestate = gameData.save_gamedata()
	
	if check_test_passed(current_gamestate):
		passed.append(current_test_file)
		result = TestStatus.PASSED
	else:
		if attempts:
			#might be a timing thing, we retry
			announce("test failure, retrying\n")
			yield(get_tree().create_timer(0.3), "timeout")			
			finalize_test_allclients(force_status, attempts-1, master_stack_uid)
			return
		failed.append(current_test_file)
		var trace_text = ""
		if TRACE_TESTS and _trace:
			trace_text = "\n***Trace:\n" + PoolStringArray(_trace).join("\n")
		self.fail_details.append("***expected:\n" + JSON.print(end_state, '\t') + "\n***Actual:\n" + JSON.print(current_gamestate, '\t') + trace_text)	
		result = TestStatus.FAILED
		
	#Remove crap that might still be lurking around
	if gameData.is_multiplayer_game:
		reset_between_tests()
	cfc._rpc_id(self,1, "test_finalized", result)

	return

func sort_card_array(array):
	var result = []
	for card in array:
		var card_id = get_corrected_card_id(card["card"])
		var card_data = cfc.get_card_by_id(card_id)
		var card_display_name = card_id
		if card_data:
			card_display_name = card_data["Name"] + " #" + card_id
		card["card"] = card_display_name
	array.sort_custom(WCUtils, "sort_cards")		

#card here is either a card id or a card name, we try to accomodate for both
func get_corrected_card_id (card, constraints = {}) -> String:
	var lc_card = card.to_lower()
	if lc_card == "any_card":
		return "any_card"
	return cfc.get_corrected_card_id(card, constraints)


func _get_display_name(element):
	var display1 = cfc.get_card_name_by_id(element)
	if display1:
		return display1
	return element
	
func _get_shortname(element):
	var card_id = get_corrected_card_id(element)
	var card_data = cfc.get_card_by_id(card_id)
	if !card_data:
		return element
	return card_data.get("shortname", card_data.get("Name", element))


#check if all elements of dict1 can be found in dict2
#This doesn't mean the dictionaries are necessarily equal
func is_element1_in_element2 (element1, element2, _parent_name = "")-> bool:
	
	if (typeof(element1) != typeof(element2)):
		failed_reason.append ("different types of data:" + str(typeof(element1)) +" - " + str(typeof(element2)))
		return false
	
	var parent_append = ""
	if (_parent_name):
		parent_append = _parent_name + "/"
	
	match typeof(element1):	
		TYPE_DICTIONARY:
			var ignore_order = test_conditions.get("ignore_order", [])
			ignore_order.append("others")
	
			for key in element1:
				var value = element1[key]
				#special case of deck_id which was deprecated
				if key == "deck_id":
					if !element2.has(key):
						element2[key] = value
				#special case to test for exhausted = false
				if key == "exhausted":				
					if value == false:
						if !element2.has(key):
							element2[key] = false				
				if not element2.has(key):
					#special case of missing tokens
					if key == "tokens":
						element2["tokens"] = {}
					else:
						failed_reason.append ("(" + _parent_name +")missing key :" + key)
						return false
				var val1 = element1[key]
				var val2 = element2[key]
						
				#handle special cases of card names vs id	
				if (key in ["hero", "card", "host"]):
					if "#" in val1: #we are explicit for id in the test comparison
						val1 = get_corrected_card_id(val1)
						val2 = get_corrected_card_id(val2)
					else:
						val1 = _get_shortname(val1)
						val2 = _get_shortname(val2)				
				#special case to test for tokens 0
				if key =="tokens":
					for child_key in element1[key]:
						var sub_value = element1[key][child_key]
						if sub_value == 0:
							var el2_tokens = element2[key]
							if !el2_tokens.has(child_key):
								el2_tokens[child_key] = 0
			
				if key in (ignore_order):
					if (typeof(val1) == TYPE_ARRAY and typeof(val2) == TYPE_ARRAY):
							sort_card_array(val1)
							sort_card_array(val2)		
				if !is_element1_in_element2(val1, val2, parent_append + key):
					return false
		TYPE_ARRAY:
			if (element1.size() > element2.size()): #Should we rather check for not equal here?
				failed_reason.append ("arrays not same size (" + _parent_name  + ")\n" + String(element1) + "\n" + String(element2))
				return false
			var i:int = 0
			for value in element1:
				if !is_element1_in_element2(element1[i], element2[i], _parent_name):
					return false
				i+=1
		TYPE_STRING:
			#special case
			if (element1.to_lower() == "any_card" or element2.to_lower() =="any_card"):
				return true
			#we don't care for the case	
			if (element1.to_lower() != element2.to_lower()):
				failed_reason.append ("(" + _parent_name + ") expected: "\
				 	+ _get_display_name(element1) + " - got: " + _get_display_name(element2))
				return false
		_:	
			if (element1 != element2):
				failed_reason.append ("(" + _parent_name + ")expected: " + str(element1) + " - got: " + str(element2))
				return false
	return true
	
#load list of test files from test folder
#we either load all files named in a _tests.txt file, OR all files starting with test_ in the folder
func load_test_files():
	var file:File = File.new()
	if file.file_exists("res://Test/_tests.txt"):
		var _file_ok = file.open("res://Test/_tests.txt", File.READ)
		while file.get_position() < file.get_len():
			var line:String = file.get_line()
			if !("#" in line): #We skip comments
				test_files.append("res://Test/" + line)	
	if file.file_exists("user://Test/_tests.txt"):
		var _file_ok = file.open("user://Test/_tests.txt", File.READ)
		while file.get_position() < file.get_len():
			var line:String = file.get_line()
			if !("#" in line): #We skip comments
				test_files.append("user://Test/" + line)
	if !test_files:
		test_files = CFUtils.list_files_in_directory(
				"res://Test/", "test_", true)
		test_files += (CFUtils.list_files_in_directory(
				"user://Test/", "test_", true))

	var to_delete = []
	for test_file in test_files:				
		if "fanmade" in test_file:
			if !cfc.get_setting("enable_fanmade_sets"):
				to_delete.append(test_file)
	
	for test_file in to_delete:
		test_files.erase(test_file)			

	#parallel run: only keep this instance's slice of the tests
	var shards = cfc.get_test_shards()
	if shards.is_sharded():
		#same order in every instance, whatever the file system returns
		test_files.sort()
		var my_files = []
		for index in test_files.size():
			if shards.keeps_test(index):
				my_files.append(test_files[index])
		announce("parallel run: slice " + str(shards.shard_index) + "/" + str(shards.shard_count) \
			+ ", " + str(my_files.size()) + " of " + str(test_files.size()) + " tests\n", false)
		test_files = my_files

	if (adapt_speed_to_number_of_tests):
		if (test_files.size() >= 5) :
			min_time_between_steps = sped_up_time_between_steps
		if (test_files.size() < 2):
			announce_verbose = true
	if gameData.is_multiplayer_game:
		min_time_between_steps = multiplayer_sped_up_time_between_steps
		long_wait_time = multiplayer_long_wait_time
		short_wait_time = multiplayer_short_wait_time
		max_wait_time = multiplayer_max_wait_time			
	file.close()		

#Lightweight initialize remote clients with just enough data for them to run the final state comparison
remote func initialize_clients_test(details:Dictionary):
	end_state = details["end_state"]
	current_test_file = details["current_test_file"]
	test_conditions = details["test_conditions"]
	additional_checks = details.get("additional_checks", [])
	expected_log = details.get("expected_log", [])
	if !cfc.is_game_master():
		gameData.game_log.reset()
	delta = 0
	if test_conditions.has("setup"):
		for card_id in test_conditions["setup"]:
			var card:WCCard = get_card(card_id, 1)
			card.execute_scripts_no_stack(card, "setup")
	if !cfc.is_game_master():
		announce("running test: " + current_test_file+"\n")


func test_integrity(json_card_data) -> Array:
	var errors = []
	if !json_card_data.has("init"):
		errors.append("missing init section")
	if !json_card_data.has("actions"):
		errors.append("missing actions section")	
	if !json_card_data.has("end"):
		errors.append("missing end section")

	if errors:
		return errors
	
	#TODO check integrity for scenarios
	if json_card_data["init"].has("scenario"):
		return errors
	#a campaign test with no board starts the campaign's scenario (it gets
	#its "scenario" when it runs, see the init_campaign defaults)
	if json_card_data.get("init_campaign", {}) and !json_card_data["init"].has("board"):
		return errors
		
	
	for section_name in ["init", "end"]:
		var section = json_card_data[section_name]
		var board = section["board"]
		for pile in board:
			var lc_name = pile.to_lower()
			if lc_name.begins_with("identity"):
				var identity_data = board[pile]
				if identity_data.size() != 1:
					errors.append("identity data incorrect")
					
	for action in json_card_data["actions"]:
		for key in ["type", "value"]:
			if !action.has(key):
				errors.append("missing action data")				
	return errors


#the modular sets of a test that doesn't choose them: the scenario's
#recommended ones, as many as its "modular_rules" count for this team
#(Apprehending Rogue Agents: 1 + 1 per player), the first ones, not at
#random (tests are deterministic)
func _default_test_modulars(scenario_data: Dictionary, hero_count: int) -> Array:
	var defaults = scenario_data.get("modular_default", []).duplicate()
	var rules = scenario_data.get("modular_rules", {})
	if typeof(rules) != TYPE_DICTIONARY or !rules:
		return defaults
	var count = WCUtils.retrieve_integer_property("count", rules, {"hero_count": hero_count})
	if count <= 0 or count >= defaults.size():
		return defaults
	return defaults.slice(0, count - 1)

func load_scenario(init_state):
	var team:= {}
	var i = 0
	var serialized_team = init_state["heroes"]	
	for saved_item in serialized_team:
		var hero_deck_data: HeroDeckData = HeroDeckData.new()
		#if owner isn't set in the save game, we force it to 1 hero per player
		var default_owner_id = 1
		saved_item["herodeckdata"]["owner"] = 	int(saved_item["herodeckdata"].get("owner", default_owner_id ))
		hero_deck_data.loadstate_from_json(saved_item)
		team[i] = hero_deck_data			
		i+= 1

	var scenario_load_data = init_state["scenario"]
	var scenario_name = scenario_load_data.get("name", "")
	var scenario_code = scenario_load_data.get("code", "")
	var scenario_data
	if scenario_name:
		scenario_data = ScenarioDeckData.get_primitive_by_attribute("name", scenario_name)
	elif scenario_code:
		scenario_data = ScenarioDeckData.get_primitive_by_attribute("code", scenario_code)
	else:
		return
		
	if !scenario_data:
		return	
	gameData.set_team_data(team)
	#a campaign test: its campaign, before the setup (campaign cards, Setup
	#steps)
	var scenario_options = scenario_load_data.get("options", {}).duplicate()
	if init_campaign:
		_init_test_campaign()
		if gameData.campaign:
			scenario_options["campaign"] = CampaignTestsScript.campaign_option(gameData.campaign)

	var launch_data = {
		"team": serialized_team,
		"scheme_id" : ScenarioDeckData._get_corrected_scheme_card_id(scenario_data["code"]), 
		#a test can choose the modular sets (The Hood: 7 among 9 at random)
		"modular_encounters":scenario_load_data.get("modular_encounters", _default_test_modulars(scenario_data, serialized_team.size())).duplicate(),
		"expert_mode": false,
		"scenario_options": scenario_options,
		#the mission area (Age of Apocalypse) outside a campaign test
		"mission_area": scenario_load_data.get("mission_area", false),
	}
		
	gameData.set_scenario_data(launch_data)
	gameData.phaseContainer.loadstate_from_json(init_state)
	cfc.NMAP.board.board_ready(false)
	#todo should be done via rpc
	

	game_loaded = true

#Loads a single test file 	
func load_test(test_file)-> bool:
	current_test_file = test_file
	var file:File = File.new()
	if !file.file_exists(test_file):
		skipped.append(test_file)
		skipped_reason.append("file does not exist")
		announce("skipped (file doesn't exist)\n")
		return false
				
	var json_test_data:Dictionary = WCUtils.read_json_file(test_file)
	if !json_test_data:
		skipped.append(test_file)
		skipped_reason.append("script error")
		announce("skipped (script error)\n")		
		return false
	json_test_data = WCUtils.replace_real_to_int(json_test_data)
	WCUtils.erase_key_recursive(json_test_data, "_comments")
	
	start_timer("test_integrity")
	var integrity_errors = test_integrity(json_test_data)
	stop_timer("test_integrity")
	
	if integrity_errors:
		var integrity_errors_str = ""
		for error in integrity_errors:
			integrity_errors_str+= error + " - "
		skipped.append(test_file)
		skipped_reason.append("script error - data integrity" + integrity_errors_str)
		announce("skipped (data integrity)\n")		
		return false		
	
	if gameData.is_multiplayer_game:
		var heroes = json_test_data["init"]["heroes"]
		if heroes.size() < 2:
			skipped.append(test_file)
			skipped_reason.append("multiplayer game - skip 1P test")
			return false

	test_conditions = json_test_data.get("test_conditions", {})
	for test_list_filter in test_list_filters:
		if !test_matches_filter(test_file, json_test_data, test_list_filter):
			return false
	
	additional_checks = json_test_data.get("additional_checks", [])
	expected_log = json_test_data.get("expected_log", [])
	
	announce("running test: " + test_file +"\n")	
	initial_state = json_test_data["init"]
	format_for_game(initial_state)
	actions = json_test_data["actions"]
	for action in actions:
		var type = action.get("type", "")
		type = type.to_lower()
		action["type"] = type
		
	end_state = json_test_data["end"]
	format_for_game(end_state)
	init_campaign = json_test_data.get("init_campaign", {})
	end_campaign = json_test_data.get("end_campaign", {})
	#a campaign test starting a scenario: by default, the campaign's
	#current one
	if init_campaign and !initial_state.has("scenario") and !initial_state.has("board"):
		initial_state["scenario"] = {"code": CampaignTestsScript.scheme_code(init_campaign)}

	
	#init remote clients
	var remote_init_data = {
		"end_state" : end_state,
		"current_test_file" : current_test_file,
		"test_conditions" : test_conditions,
		"additional_checks" : additional_checks,
		"expected_log" : expected_log,
	}
	_test_start_ms = OS.get_ticks_msec()
	_test_start_file = current_test_file
	_trace = []
	start_timer("load_game (until all clients loaded)")
	gameData.game_log.reset()
	if initial_state.has("scenario"):
		load_scenario(initial_state)
	else:
		#"scenario_state" (a test with a board): the scenario of the game, as
		#a saved game has it: {"code" (default: the campaign's), 
		#"modular_encounters", "expert_mode"} (MojoMania: the modular sets a
		#campaign scenario won checks off)
		if initial_state.has("scenario_state"):
			initial_state = initial_state.duplicate()
			var scenario_state = initial_state["scenario_state"]
			var code = str(scenario_state.get("code", CampaignTestsScript.scheme_code(init_campaign) if init_campaign else ""))
			initial_state["scenario"] = {
				"scheme_id": ScenarioDeckData._get_corrected_scheme_card_id(code),
				"modular_encounters": scenario_state.get("modular_encounters", []),
				"expert_mode": scenario_state.get("expert_mode", false),
			}
			initial_state.erase("scenario_state")
		gameData.load_gamedata(initial_state)
		
		
	cfc._rpc(self,"initialize_clients_test", remote_init_data)
	
	return true

func test_matches_filter(test_file, json_test_data, filter):
	var inverse = false
	if filter.begins_with("-"):
		inverse = true
		filter = filter.substr(1)
	
	var is_match = true
	var skip_reason = ""
	
	#historically, tests with no meta information are considered engine/sanity tests
	var bug_type = test_conditions.get("bug_type", "sanity")		
	
	match filter:
		"all":
			pass
		"scenario":
			#for scenario tests we only test scenarios	
			skip_reason = "Scenario checks - skip non scenario tests"
			if !json_test_data["init"].has("scenario"):								
				is_match =  false						
		_:
			#test specific type of bug
			#for sanity/engine tests we skip other bugs and scenario tests
			skip_reason = filter + " checks - skip non " + filter + " tests"
			if bug_type != filter:
				is_match = false	
			if json_test_data["init"].has("scenario"):			
				is_match =  false	
	
	var result = is_match			
	if inverse:
		result = !is_match
	
	if !result:
		skipped.append(test_file)
		skipped_reason.append(skip_reason)				
		
	return result			

remotesync func set_card_speeds():
	if (!shorten_animations):
		return
	#fixed in-game pauses (dealing encounters 1s per card, systems check
	#polling every 2s...)
	if SPEED_UP_GAME:
		gameData.timer_scale = 0.02
	#the post-targeting click cooldown only protects against touch misclicks,
	#but silently drops an "activate" sent right after a "target" action
	gameData.manual_action_cooldown = 0.0
	#cards created later in the game (drawn encounter cards, tokens, etc.)
	#need the short durations too
	if !get_tree().is_connected("node_added", self, "_on_node_added"):
		get_tree().connect("node_added", self, "_on_node_added")
	var cards = get_tree().get_nodes_in_group("cards")
	for card in cards:
		_shorten_card_animations(card)

func _on_node_added(node):
	if node is Card:
		_shorten_card_animations(node)

func _shorten_card_animations(card):
	card.in_hand_tween_duration = 0.001
	card.reorganization_tween_duration = 0.001
	card.focus_tween_duration = 0.001
	card.to_container_tween_duration = 0.001
	card.pushed_aside_tween_duration = 0.001
	card.to_board_tween_duration = 0.001
	card.on_board_tween_duration = 0.001
	card.dragged_tween_duration = 0.001
	card.rotation_tween_duration = 0.001
	card.position_tween_duration = 0.001
	if SPEED_UP_GAME:
		card.flip_tween_duration = 0.001

func all_clients_game_loaded(details = {}):
	#increase speed
	cfc._rpc(self,"set_card_speeds")	
	
	#only server is allowed to run the main process	
	if 1 != cfc.get_network_unique_id():
		return
	
	stop_timer("load_game (until all clients loaded)")
	game_loaded = true

	for value in details.values():
		if value != CFConst.ReturnCode.OK:
			actions = [] #empty the actions stack, this will force a finalize test
			cfc._rpc(self,"add_skipped_msg", "error loading game (wrong number of players?)") #weird that I have to send this kind of info to remote clients, ideally they would compute their own issues
			forced_status = TestStatus.SKIPPED
			return
							

remotesync func add_skipped_msg(msg):
	skipped_reason.append (msg)
	
#Loads the next test. If no next test, returns false	
func next_test() -> bool:
	var multiplier = 1
	if CFConst.DEBUG_ENABLE_NETWORK_TEST:
		multiplier = 5
	
	start_timer("yield_time_between_tests")
	if USE_IDLE_WAITS:
		#only need the previous game's queue_free() calls to be processed
		for _i in range(3):
			yield(get_tree(), "idle_frame")
	else:
		yield(get_tree().create_timer(time_between_tests * multiplier), "timeout")
	stop_timer("yield_time_between_tests")
	if (test_files.size() <= current_test):
		finished = true
		cfc._rpc(self,"save_results")
		return false

	reset_between_tests()		
		
	var found = false
	while !found and current_test < test_files.size():
		current_test+=1		
		found = load_test(test_files[current_test-1])
	if (!found):
		finished = true
		cfc._rpc(self,"save_results")
		return false

	return found

#Save test results to an output file
remotesync func save_results():
	var shards = cfc.get_test_shards()
	if shards.is_worker():
		#machine readable results, merged by the coordinator
		shards.write_results(_results_as_dict())
	if shards.is_coordinator():
		announce("waiting for the other test instances to finish\n", false)
		var worker_results = yield(shards.wait_for_workers(), "completed")
		_merge_worker_results(worker_results)

	end_time = Time.get_ticks_msec()
	
	var total_tests = test_files.size() + _merged_test_count
	var delta_time_sec:float = (end_time - start_time) /1000
	var delta_time_min = stepify(delta_time_sec/60.0, 0.01)
	var divider = total_tests if total_tests else 1
	var time_per_test:float = stepify(delta_time_sec / divider , 0.1)
	
	announce("all tests complete, saving\n", false)
	announce("total time:" + str(delta_time_min) + " mins (" + str(time_per_test) + " secs per test)\n", false)
	var file = File.new()
	var to_print := ""
	if (failed.size()):
		to_print+= "FAILED!\n\n"
	else:
		to_print+= "SUCCESS! (passed " +String(passed.size()) + "/" + str(total_tests) \
		 + ", skipped " +  String(skipped.size()) + "/" + str(total_tests)  + ")\n\n" 

	announce (to_print, false)
	to_print += "total tests: " + str(total_tests) + "\n"
	var run_tests = total_tests - skipped.size()
	to_print += "total time: " + str(delta_time_min) + " mins (" \
		+ str(stepify(delta_time_sec / (run_tests if run_tests > 0 else 1), 0.1)) + " secs per test run)\n"
	if shards.is_coordinator():
		to_print += "parallel run: " + str(shards.shard_count) + " instances, " \
			+ str(delta_time_min) + " mins\n"
	to_print +=  "###\nskipped: " + str(skipped.size()) + "\n"

	var i = 0;
	for skipped_file in skipped:
		to_print = to_print + "\t" + skipped_file + "\n"
		to_print = to_print + "\t\t" + skipped_reason[i]+ "\n"	
		i += 1	
	
		
	to_print = to_print +  "###\nfailed: " + str(failed.size()) + "\n"

	if text_errors:
		to_print+= "###\nText Errors\n"
		for key in text_errors:
			to_print+= "#" + key + "\n"
			var errors = text_errors[key]
			for error in errors:
				to_print+= error

	i = 0;
	for failed_file in failed:
		to_print = to_print + "\t" + failed_file + "\n"
		if i < failed_reason.size():
			to_print = to_print + "\t\t" + failed_reason[i]+ "\n"	
		else:
			to_print = to_print + "\t\t" + "error, failed_reason content missing "+ "\n"	
		i += 1
	
	to_print = to_print +  "###\npassed: " + str(passed.size()) + "\n"

	for passed_file in passed:
		to_print = to_print + "\t" + passed_file + "\n"	

	for fail_detail in fail_details:
		to_print +=  fail_detail + "\n"	

	to_print+= "###\ntime details\n"
	for key in count_delays:
		to_print+= key + " - " + str(count_delays[key]) + "\n"

	for key in delays_timer:
		to_print+= key + " - " + str(delays_timer[key].get("total", 0)) + " calls  - " +  str(delays_timer[key].get("time", 0)) +  " ms\n"

	if test_durations:
		var durations = []
		for test_file in test_durations:
			durations.append([test_durations[test_file], test_file])
		durations.sort_custom(self, "_sort_by_duration_desc")
		to_print+= "###\nslowest tests (ms, from load to finalize)\n"
		for d in range(min(20, durations.size())):
			to_print+= str(durations[d][0]) + " - " + durations[d][1] + "\n"


		

	if cfc.is_perf_profiling():
		to_print += "###\nperformance (perf_profiling setting)\n" + cfc.get_perf_report() + "\n"

	var player = gameData.get_player_by_network_id(cfc.get_network_unique_id())
	var player_id = player.get_id() if player else 0
	var filename = "user://test_results_" + str(player_id) + shards.file_suffix() + ".txt"
	
	file.open(filename, File.WRITE)
	file.store_string(to_print + "\n")
	file.close() 	

	if (shards.is_worker() and shards.coordinated) or shards.quit_when_done:
		cfc.FLUSH_LOG()
		get_tree().quit()

#this instance's results, for the coordinator of a parallel run
func _results_as_dict() -> Dictionary:
	var timers = {}
	for key in delays_timer:
		timers[key] = {
			"total": delays_timer[key].get("total", 0),
			"time": delays_timer[key].get("time", 0),
		}
	return {
		"total_tests": test_files.size(),
		"passed": passed,
		"failed": failed,
		"failed_reason": failed_reason,
		"skipped": skipped,
		"skipped_reason": skipped_reason,
		"fail_details": fail_details,
		"count_delays": count_delays,
		"delays_timer": timers,
		"test_durations": test_durations,
	}

#adds the results of the other instances of a parallel run to ours
func _merge_worker_results(worker_results: Dictionary):
	var keys = worker_results.keys()
	keys.sort()
	for shard in keys:
		var data = worker_results[shard]
		#keep failed/failed_reason (and skipped/skipped_reason) aligned
		while failed_reason.size() < failed.size():
			failed_reason.append("")
		while skipped_reason.size() < skipped.size():
			skipped_reason.append("")
		if typeof(data) != TYPE_DICTIONARY:
			failed.append("test instance " + str(shard))
			failed_reason.append("stopped responding or crashed, some of its tests didn't run (see log_1_shard" + str(shard) + ".txt and test_results_1_shard" + str(shard) + ".txt)")
			continue
		_merged_test_count += int(data.get("total_tests", 0))
		passed += data.get("passed", [])
		var worker_failed = data.get("failed", [])
		var worker_failed_reason = data.get("failed_reason", [])
		for j in worker_failed.size():
			failed.append(worker_failed[j])
			failed_reason.append(worker_failed_reason[j] if j < worker_failed_reason.size() else "")
		var worker_skipped = data.get("skipped", [])
		var worker_skipped_reason = data.get("skipped_reason", [])
		for j in worker_skipped.size():
			skipped.append(worker_skipped[j])
			skipped_reason.append(worker_skipped_reason[j] if j < worker_skipped_reason.size() else "")
		fail_details += data.get("fail_details", [])
		var worker_delays = data.get("count_delays", {})
		for key in worker_delays:
			count_delays[key] = count_delays.get(key, 0) + int(worker_delays[key])
		var worker_timers = data.get("delays_timer", {})
		for key in worker_timers:
			add_elapsed(key, int(worker_timers[key].get("time", 0)), int(worker_timers[key].get("total", 0)))
		var worker_durations = data.get("test_durations", {})
		for key in worker_durations:
			test_durations[key] = int(worker_durations[key])

remotesync func set_upcoming_target(value:String):
	_current_targeted_card = get_card(value, 1)

func _initiated_targeting(_request_object = null):
	

	_current_targeting_card = _request_object
	
	#is_instance_valid_check below:
	#I've had cases where the wrong target was selected (race condition somewhere 
	#when tests run fast),leading to issues
	#Since this is only needed for cosmetics (graphically showing the arrow pointing at the right target),
	#skipping if the target is invalid doesn't matter too much
	if (_current_targeted_card):
		_current_targeting_card.targeting_arrow.set_destination(_current_targeted_card.global_position + Vector2(70, 70))

func _selection_window_opened(request_object,details = {}):
	add_selection_window(request_object)

func _selection_window_closed(request_object,details = {}):
	remove_selection_window(request_object)


static func get_all_card_ids(json_data):
	var result = []
	match typeof(json_data):
		TYPE_DICTIONARY:
			for key in json_data.keys():
				if key == "card":
					result.append(json_data[key])
				else:
					result+= get_all_card_ids(json_data[key])
		TYPE_ARRAY:
			for item in json_data:
				#zones can list cards by name only ("discard1": ["Energy"])
				if typeof(item) == TYPE_STRING:
					result.append(item)
				else:
					result+= get_all_card_ids(item)
		_ :
			return []
	return result

static func generate_missing_tests():
	var missing_card_ids = []
	var tested_card_ids = {}
	var duplicates = cfc.duplicates
	var reverse_duplicates = {}
	for key in duplicates:
		var duplicate_id = duplicates[key]
		if !reverse_duplicates.has(duplicate_id):
			reverse_duplicates[duplicate_id] = []
		reverse_duplicates[duplicate_id].append(key)
	
	var _test_files = CFUtils.list_files_in_directory(
		"res://Test/", "test_", true)
	_test_files += (CFUtils.list_files_in_directory(
		"user://Test/", "test_", true))	

	var file:File = File.new()
	for test_file in _test_files:
		if !file.file_exists(test_file):
			continue
				
		var json_card_data:Dictionary = WCUtils.read_json_file(test_file)
		if !json_card_data:
			continue
			
		var tested_cards = get_all_card_ids(json_card_data["init"])
		for card_id_or_name in tested_cards:
			var card_id = cfc.get_corrected_card_id(card_id_or_name)
			if card_id:
				tested_card_ids[card_id] = true
				
	for card_id in cfc.card_definitions:
		if tested_card_ids.has(card_id):
			continue
		var card_data = cfc.card_definitions[card_id]

		var type_code = card_data["type_code"]
		if card_id.ends_with("a") and type_code =="main_scheme":
			continue
		var faction_code = card_data["faction_code"]
		if faction_code in ["campaign"]:
			continue
		
		#Maybe this card has a duplicate which is already tested
		var found_duplicate = false		
		var duplicate_list = duplicates.get(card_id, [])
		if duplicate_list:
			var reverse_duplicate = reverse_duplicates.get(duplicate_list, [])
			duplicate_list = [duplicate_list] + reverse_duplicate

		duplicate_list += reverse_duplicates.get(card_id, [])
		for duplicate_of in duplicate_list:
			if tested_card_ids.has(duplicate_of):
				found_duplicate = true
				break
		if found_duplicate:
			continue
		
			
		missing_card_ids.append(card_id)

	var dir = Directory.new()
	var test_folder = "user://missing_tests/"
	dir.make_dir_recursive(test_folder)
		
	for card_id in missing_card_ids:
		var card_data = cfc.card_definitions[card_id]
		var pack_code = card_data["pack_code"]
		dir.make_dir_recursive(test_folder + pack_code)
		
		var card_fullname = card_data["Name"] + " #" + card_id
		var card_path = card_data["Name"].to_lower()
		
		
		var card_set = cfc.cards_by_set.get(card_data["card_set_code"], [])
		var card_type = card_data["type_code"]
		var faction = card_data["faction_code"]
		var belongs_to_hero = false
		var belongs_to_villain = false
		for adjacent_card_data in card_set:
			if adjacent_card_data["type_code"] == "hero":
				belongs_to_hero = adjacent_card_data
				card_path = adjacent_card_data["shortname"].to_lower() + "_" + card_path
				break
			if adjacent_card_data["type_code"] == "villain":
				belongs_to_villain = adjacent_card_data
				card_path = adjacent_card_data["shortname"].to_lower() + "_" + card_path	
				break			
		if !belongs_to_hero and !belongs_to_villain:
			for adjacent_card_id in cfc.card_definitions:
				var adjacent_card = cfc.card_definitions[adjacent_card_id]
				if adjacent_card["pack_code"] != pack_code:
					continue
				if faction == "encounter":
					if adjacent_card["type_code"] == "villain" :
						belongs_to_villain = adjacent_card
						card_path = adjacent_card["shortname"].to_lower() + "_"	 + card_path
						break
				else:
					if adjacent_card["type_code"] == "hero":
						belongs_to_hero = adjacent_card
						card_path = adjacent_card["shortname"].to_lower() + "_"	 + card_path
						break
		
		card_path = card_path.replace(" ","_")
		for symbol in ["!", ",", "\"", ":", ".", "'", "?"]:
			card_path = card_path.replace(symbol, "")
		
		var hero_shortname = belongs_to_hero["shortname"] if belongs_to_hero else "Spider-Man"
		var hero_name = belongs_to_hero["Name"] if belongs_to_hero else "Spider-Man"
		var villain_name = belongs_to_villain["Name"] if belongs_to_villain else "Rhino - 1"
		var scheme_info = ScenarioDeckData.get_scheme_from_villain(belongs_to_villain["_code"])  if belongs_to_villain else {}
		var scheme_name = "01097b"
		if scheme_info:
			var scheme_id = scheme_info["scheme_id"]
			scheme_name = cfc.card_definitions[scheme_id]["Name"]
			scheme_name = scheme_name + " #" + scheme_id
		var filepath = test_folder + pack_code + "/test_1p_" + card_path + ".json"
		var board_data = {
			"villain": [
				{
					"card": villain_name
				}
			],
			"deck_villain": [
				{
					"card": "Advance"
				},
				{
					"card": "Hydra Mercenary"
				},				
			],			
			"schemes": [
				{
					"card": scheme_name
				}
			],
			"deck1": [
				{
					"card": "Energy"
				},
			],
			"identity1": [
				{
					"card": hero_name
				}
			],
			"upgrade_support1": [
				{
					"card": "Combat Training"
				},
			],
			"enemies1": [
				{
					"card": "Hydra Regular"
				},				
			],
			"allies1": [
				
			],		
			"hand1": [
				{
					"card": "Mockingbird"
				},
				{
					"card": "Strength"
				},
				
			]
		}
		var the_data = {"card": card_fullname}
		var phase = "PLAYER_TURN"
		var test_actions = [
			{
				"type": "other",
				"value": "gain_control"
			}
		]
		match card_type:
			"treachery":
				board_data["deck_villain"].append(the_data)
				phase = "VILLAIN_DEAL_ENCOUNTER"
				test_actions.append({"type": "other", "value": "wait_for_player_turn"})
			"main_scheme":
				board_data["schemes"][0] = the_data
			"side_scheme":
				the_data["tokens"] = {"threat": 2}
				board_data["schemes"].append(the_data)
			"minion":
				board_data["enemies1"][0] = the_data
			"ally": 
				board_data["allies1"].append(the_data)
			"support", "upgrade":
				board_data["upgrade_support1"][0] = the_data
			"villain":
				board_data["villain"][0] = the_data
			_:
				board_data["hand1"].append(the_data)
		var json_data = {
			"_comments": "Automated Test for " + card_fullname,
			"init": {
				"phase": phase,
				"heroes": [
					{
						"herodeckdata": {
							"hero": hero_shortname
						}
					}
				],
				"board":board_data,
			}, 
			"actions": test_actions,
			"end": {
				"phase": "PLAYER_TURN",
					"heroes": [
						{
							"herodeckdata": {
								"hero": hero_shortname
							}
						}
					],
				"board": board_data
			}
		}
		
		var error = file.open(filepath, File.WRITE)
		if error == OK:
			file.store_string(JSON.print(json_data, '\t'))
			file.close()
		else:
			print_debug("could not open " + filepath)
