# warning-ignore-all:UNUSED_ARGUMENT
# warning-ignore-all:RETURN_VALUE_DISCARDED

#Stores all global game data, multiplayer info, etc...

# Hero vs Player:
# Generally speaking: Player is the physical person, Hero is the currently playing Hero
# Important distinction since you can play multiple heroes per player
class_name GameData
extends Node


enum EnemyAttackStatus {
	NONE,
	ENEMY_WOULD_ACTIVATE,	
	PENDING_INTERRUPT,
	OK_TO_START_ATTACK,
	PENDING_DEFENDERS,
	BOOST_CARDS,
	DAMAGE_OR_THREAT,
	ATTACK_COMPLETE,
	ATTACK_POST_COMPLETE
}
const EnemyAttackStatusStr =  [
	"NONE",
	"ENEMY_WOULD_ACTIVATE",	
	"PENDING_INTERRUPT",
	"OK_TO_START_ATTACK",
	"PENDING_DEFENDERS",
	"BOOST_CARDS",
	"DAMAGE_OR_THREAT",
	"ATTACK_COMPLETE",
	"ATTACK_POST_COMPLETE"
]

#Multiplier applied to the fixed in-game pauses (encounter dealing, etc.).
#The test suite lowers it to run games faster.
var timer_scale := 1.0
func scaled_time(seconds: float) -> float:
	return seconds * timer_scale

var _current_enemy_attack_step: int = EnemyAttackStatus.NONE

enum EncounterStatus {
	NONE,
	BEFORE_REVEAL
	ABOUT_TO_REVEAL,
	PENDING_REVEAL_INTERRUPT,
	OK_TO_EXECUTE,
	PENDING_COMPLETE,
	ENCOUNTER_COMPLETE,
	ENCOUNTER_POST_COMPLETE,
	PENDING_ENGAGE, #a revealed minion's engage_minion is on the stack
	ENGAGED, #that engage_minion was executed or prevented
}


const EncounterStatusStr = [
	"NONE",
	"BEFORE_REVEAL",
	"ABOUT_TO_REVEAL",
	"PENDING_REVEAL_INTERRUPT",
	"OK_TO_EXECUTE",
	"PENDING_COMPLETE",
	"ENCOUNTER_COMPLETE",
	"ENCOUNTER_POST_COMPLETE",
	"PENDING_ENGAGE",
	"ENGAGED",
]

const _GAME_OVER_SCENE_FILE = CFConst.PATH_CUSTOM + "board/GameOver.tscn"
const _GAME_OVER_SCENE = preload(_GAME_OVER_SCENE_FILE)

var _current_encounter = null #WCCard

#emit whenever something changes in the game state. This will trigger some recomputes
signal game_state_changed(details)
signal first_player_changed(details)
signal game_started(details)

#Singleton for game data shared across menus and views
#network_players, indexed by network_id
var network_players := {}
var id_to_network_id:= {}
var is_multiplayer_game:bool = true

#keep a track of those to restart a game
var _orig_team:= {}
var _orig_scenario:= {}

#1 indexed {hero_id: {"hero_data": HeroDeckData, "manapool" : ManaPool}}
var team := {}

var dead_heroes := []

var gamesave_load_status:= {}
var current_round :int = 1
#villain phases to skip ("Skip the next villain phase", Run Them to Ground):
#the round goes from the end of the player phase to its end
#(PhaseContainer.proceed_to_next_phase). Saved
var skip_villain_phases :int = 0

var scenario:ScenarioDeckData
var phaseContainer: PhaseContainer #reference link to the phaseContainer
var theStack: GlobalScriptStack
#what happens in the game, for the live log, the stats and the replay
const GameLogScript = preload("res://src/wc/log/GameLog.gd")
var game_log = null
#the local stats (user://stats.json): every finished game
const StatsManagerScript = preload("res://src/wc/log/StatsManager.gd")
var stats = null
#every save file (SaveManager): manual saves, current game checkpoints
const SaveManagerScript = preload("res://src/wc/data/SaveManager.gd")
var saves = null
#the running campaign (CampaignState), null outside campaign mode. A game of
#the campaign has the scenario option "campaign": {"id", "node"}
const CampaignStepsScript = preload("res://src/wc/campaign/CampaignSteps.gd")
const CampaignStateScript = preload("res://src/wc/campaign/CampaignState.gd")
var campaign = null
#the scenario the campaign map launches (TeamSelection in campaign mode):
#{"id", "node", "scheme_id", "heroes": [{"hero_id", "deck_data"}]}, empty
#outside campaign mode
var campaign_launch := {}
#the save of a game being continued (continue_game), until it starts
var pending_continue := {}
#false: the continued save is not the current game (a save loaded from the
#save list), whose checkpoints are of another game
var continue_keeps_checkpoints := true
var testSuite: TestSuite = null
var theAnnouncer: Announcer = null
var theGameObserver = null
var theAudioManager:AudioManager = null
var cardImageDownloader:CardImageDownloader = null

# Hero that I am currently controlling
var current_local_hero_id := 1
var scripted_play_sequence:= []
var scripted_play_sequence_low_priority:= []


#
#temp vars for bean counting
#
var run_auto_tests := []
var globals := {}
#Hero being currently attacked by/schemed by by the villain
var _villain_current_hero_target :=1

var _first_player_hero_id := 1
#Hero/Identity that last played an ability, and/or is generally considered to 
#be refrenced by "you" on cards
var _currently_acting_hero_id:= 1

#list of enemies with a current attack intent
var attackers: = []
#list of encounters that need to be revealed asap
var immediate_encounters: = []
#a new game was set up and its restart point is not saved yet
var restart_point_pending := false
var user_input_ongoing:int = 0 #ID of the current player (or remote player) doing a blocking game interraction
var _garbage:= []
var _targeting_ongoing= null

var _desync_recovery_enabled = true
var last_target = null
var last_target_container = null

var cards_played_this_phase := []
var cards_played_this_round := []

var _clients_current_activation = {}
var _clients_activation_counter = {}
var _clients_desync_start_time: int = 0
var _catch_up_timer:= 0.0	


#a timer to avoid double registering a click on a target
# as a click for its abilities
var _targeting_timer:= 0.2
var _stack_idle_timer:= 5.0
var _stack_idle_signal_sent = false 

var _network_ack: Dictionary = {}
var _multiplayer_desync = null
var _game_over := ""
var _game_started := false 

#data passed to deckbuilder
var editor_deck_data:= {}
var menu_command:= {}

func stop_game():
	_game_started = false
	_setup_flow = false

#TODO hack: I've had issues where a new game would start with
#remaining bits of previous games
func sanity_cleanup():
	if is_instance_valid(theStack):
		theStack.reset()
	pending_continue = {}
	_stage_completion_pending = {}

var _remote_load_requester = 0
func start_game():
	cfc.LOG("game starting")
	#a continued game has loaded its save by now
	pending_continue = {}
	emit_signal("game_started")
	GameRecorder.init_game()
	game_log.start_game()
	theGameObserver.execute_scripts("setup")

	var piles = cfc.get_tree().get_nodes_in_group("piles")
	for pile in piles:
		pile.enable_pile_activity_signals()
	
	_game_started = true
	_game_over = ""
	_stage_completion_pending = {}
	_leaving_after_disconnect = false

	remote_load_finalize()

func is_game_started():
	return _game_started

#
# The setup flow: during the setup steps (Board, LOADING_STEPS SETUP_*),
# before the game starts, the game flow plays what setup scripts start
# (sequences, encounter cards revealed, attacks, priority scripts): the
# rules reveal cards at setup (The Raft Breakout's Prisoner minions), and a
# later setup step acts on them (the campaign's). No phase step: the game
# isn't started (PhaseContainer._process)
#
var _setup_flow := false
#a setup step waiting this long for the game flow goes on anyway (logged):
#a script waiting for something that only comes once the game starts
const SETUP_FLOW_TIMEOUT := 20.0

func start_setup_flow():
	_setup_flow = true

func stop_setup_flow():
	_setup_flow = false

func is_setup_flow() -> bool:
	return _setup_flow and !_game_started

#what the setup flow still has to do ("": nothing)
func get_setup_flow_work() -> String:
	if !theStack.is_idle():
		return "stack"
	if theStack.has_local_inbox_entries():
		return "inbox"
	if _priority_scripts or _current_priority_script:
		return "priority"
	if scripted_play_sequence or scripted_play_sequence_low_priority or !_ready_for_next_sequence:
		return "sequence"
	if immediate_encounters or (_current_encounter and is_instance_valid(_current_encounter)):
		return "encounter"
	if attackers:
		return "attackers"
	if cfc.get_modal_menu():
		return "menu"
	return ""

#until the game flow is done with what the setup step started
func wait_for_setup_flow():
	#a few frames for what the step started to reach the flow
	for _i in 3:
		yield(get_tree(), "idle_frame")
	var waited := 0.0
	while get_setup_flow_work():
		if waited >= SETUP_FLOW_TIMEOUT:
			cfc.LOG("{warning} setup step: the game flow still has " + get_setup_flow_work() + " work after " + str(SETUP_FLOW_TIMEOUT) + "s, going on", true)
			return
		yield(get_tree().create_timer(0.05), "timeout")
		waited += 0.05

func is_announce_ongoing():
	return theAnnouncer and theAnnouncer.is_announce_ongoing()

func is_ongoing_blocking_announce():
	return theAnnouncer and theAnnouncer.get_blocking_announce()	

func should_hide_viewport_focus():
	if !is_ongoing_blocking_announce():
		return false
	
	#blocking anounce ongoing but which one?
	if theAnnouncer.is_right_side_announce_ongoing():
		return false
	
	#blocking announce and it'sone that might occupy the whole screen: 
	# we should hide the viewport card
	return true

func _init():
	scenario = ScenarioDeckData.new()
	theStack = GlobalScriptStack.new()
	game_log = GameLogScript.new()
	stats = StatsManagerScript.new()
	saves = SaveManagerScript.new()
	theAnnouncer = Announcer.new()
	theGameObserver = GameObserver.new()
	theAudioManager = AudioManager.new()
	cardImageDownloader = CardImageDownloader.new()

# Called when the node enters the scene tree for the first time.
func _ready():	
	#Signals

# Network setup
	get_tree().connect("network_peer_connected", self, "_player_connected")
	get_tree().connect("network_peer_disconnected", self, "_player_disconnected")
	get_tree().connect("connected_to_server", self, "_connected_ok")
	# deferred: these are emitted while the network peer is being polled, and
	# the handlers close it (a client crashed when the host left a game)
	get_tree().connect("connection_failed", self, "_connected_fail", [], CONNECT_DEFERRED)
	get_tree().connect("server_disconnected", self, "_server_disconnected", [], CONNECT_DEFERRED)		
	
	#TODO: the attempt to lock should happen BEFORE we actually open the windows
	#scripting_bus.connect("selection_window_opened", self, "attempt_user_input_lock")
	#scripting_bus.connect("card_selected", self, "_selection_window_closed")	
	scripting_bus.connect("scripting_event_triggered", self, "_scripting_event_triggered")
	scripting_bus.connect("scripting_event_about_to_trigger", self, "_scripting_event_about_to_trigger")

	scripting_bus.connect("about_to_initiate_targeting", self, "_initiated_targeting")
#	scripting_bus.connect("initiated_targeting", self, "_initiated_targeting")
	scripting_bus.connect("target_selected", self, "_target_selected")
	
	scripting_bus.connect("stack_event_deleted", self, "_stack_event_deleted")
	scripting_bus.connect("all_clients_game_loaded", self, "_all_clients_game_loaded")
	
	
	theStack.connect("script_executed_from_stack", self, "_script_executed_from_stack")
	theStack.connect("script_added_to_stack", self, "_script_added_to_stack")

	cardImageDownloader.connect("download_complete", self, "_card_img_download_complete")
	fileDownloader.connect("file_downloaded", self, "_file_downloaded")
	
	self.add_child(theStack) #Stack needs to be in the tree for rpc calls	
	game_log.setup(theStack)
	self.add_child(game_log)
	self.add_child(stats)
	self.add_child(theAnnouncer)
	self.add_child(theGameObserver)
	self.add_child(theAudioManager)
	self.add_child(cardImageDownloader)
	
	


var _image_download_callbacks := {}
func _card_img_download_complete(card_id):
	cfc.invalidate_texture_cache(card_id)
	var callbacks = _image_download_callbacks.get(card_id, [])
	for callback in callbacks:
		if !is_instance_valid(callback):
			continue
		if !callback.has_method("card_image_download_complete"):
			continue
		callback.card_image_download_complete(card_id)
	_image_download_callbacks[card_id] = []

func urgent_image_download(card_id, callback_owner):
	if !_image_download_callbacks.has(card_id):
		_image_download_callbacks[card_id] = []
	_image_download_callbacks[card_id].append(callback_owner)
	cardImageDownloader.add_card(card_id, true)
	

func _file_downloaded(url, destination):
	if url == serverConfig.get_server_url(CFConst.SERVER_RESOURCES_URL) + "music.zip":
		var dir:Directory = Directory.new()	
		var filename = "user://music.zip"		
		dir.rename(destination, filename)

		var success_res = WCUtils.load_resource_pack_erase_on_failure(filename)
		if success_res:
			theAudioManager.reset()
			play_music("menu")


func play_sfx(sfx_data):
	if typeof(sfx_data) == TYPE_STRING:
		var sfx_name:String = sfx_data
		if sfx_name.ends_with("*"):
			sfx_name = sfx_name.substr(0, sfx_name.length() -1)
			theAudioManager.play_random_sfx_starts_with(sfx_name)
		else:	
			theAudioManager.play_sfx_from_path([sfx_name])
	else:
		theAudioManager.play_sfx(sfx_data)
		
func play_music(shortname):
	if shortname.ends_with("*"):
		shortname = shortname.substr(0, shortname.length() -1)
		theAudioManager.play_all_random(shortname)
	else:
		theAudioManager.play_music_by_shortname(shortname)

func _all_clients_game_loaded(status):
	cfc._rpc(self,"start_phaseContainer")
	pass

func _script_added_to_stack (script):
	theAnnouncer.announce_from_stack(script)


func _script_executed_from_stack (script):
	match script.get_first_task_name():
		"enemy_attack":
			defenders_chosen()
			return
		"reveal_encounter":	
			encounter_revealed() #this forces passing to the next step		
			return
		"engage_minion":
			encounter_engaged(script)
			return
		"enemy_attack_happened", "enemy_scheme_happened":	
			enemy_action_happened() #this forces passing to the next step
			return
		
func _initiated_targeting(owner_card) -> void:
	_targeting_ongoing = owner_card

func _target_selected(owner_card, details) -> void:	
	_targeting_ongoing = null
	last_target = details.get("target")
	if last_target:
		owner_card.my_last_target = last_target
		var parent = last_target.get_parent()
		if parent and parent!= cfc.NMAP.board:
			last_target_container = parent
	
func is_targeting_ongoing():
	return _targeting_ongoing	


func end_game(result:String):
	#hide hands to not disrupt the game over display
	var the_hand = cfc.NMAP.get("hand1", null)
	if the_hand: 
		the_hand.visible = false
		
	#the cards' play highlights and interrupt icons would show over the
	#summary: the game is paused below, they would stay as they are
	for card in get_tree().get_nodes_in_group("cards"):
		if !is_instance_valid(card):
			continue
		card.clear_highlight()
		if card.has_method("set_interrupt_icon"):
			card.set_interrupt_icon(false)

	var game_over_screen = _GAME_OVER_SCENE.instance()
	#the end of game summary, from the game log (GameLog.end_game)
	game_over_screen.set_summary(game_log.meta.get("summary", {}))
	#before cleanup_post_game, which resets the scenario
	game_over_screen.set_campaign_game(is_campaign_game())
	match _game_over:
		"victory":
			game_over_screen.victory()
		"defeat":
			game_over_screen.defeat()
			
	#the game is over: nothing to continue
	end_current_game_saves()
	cleanup_post_game()	
	cfc.set_game_paused(true)

	if cfc.NMAP.has("board") and is_instance_valid(cfc.NMAP.board):
		cfc.NMAP.board.add_child(game_over_screen)

func restart_game(requester = null):
	if requester:
		if cfc.NMAP.has("board") and is_instance_valid(cfc.NMAP.board):
			cfc.NMAP.board.remove_child(requester)
			requester.queue_free()

	#stop current game
	cfc.quit_game()	
	#reload initial team and scenario data
	set_team_data(_orig_team)
	set_scenario_data(_orig_scenario)	
	#Restart game
	get_tree().change_scene(CFConst.PATH_CUSTOM + 'menus/GetReady.tscn')

#for testing
func disable_desync_recovery():
	_desync_recovery_enabled = false

var _log_tick = 0
func send_log_to_master(value):
	_log_tick += 1
	cfc._rpc_id(self, 1, "master_log", str(_log_tick) + "-" + value)

master func master_log(value):
	var client_id = cfc.get_rpc_sender_id()	
	cfc.LOG("from " + str(client_id) +": " + value  , true )	

remotesync func report_overall_status():
	var report = {
		"stack": theStack.get_current_status(),
		"phaseContainer": phaseContainer.get_current_status(),
		"gameData": self.get_current_status()
	}
	send_log_to_master(JSON.print(report))

var _logs_requested = false
func attempt_resync(result:String):
	if cfc.is_network_master() and !_logs_requested:
		cfc._rpc(self, "report_overall_status")
		_logs_requested = true
	if ! _desync_recovery_enabled:
		return
	_clients_system_status = {}	
	reload_round_savegame(current_round)
	
#	cfc.set_game_paused(true)
#	var end_dialog:AcceptDialog = AcceptDialog.new()
#	end_dialog.window_title = result
#	end_dialog.add_button ( "reload", true, "reload")
#	end_dialog.connect("custom_action", cfc.NMAP.board, "_reload_last_save")
#	end_dialog.connect("confirmed", cfc.NMAP.board, "_close_game")
#	cfc.NMAP.board.add_child(end_dialog)
#	end_dialog.popup_centered()

func manual_action_happened_too_recently():
	return (_targeting_timer > 0)

#Cooldown during which card clicks are ignored after a targeting click
#(prevents misclicks on some touch devices). The test suite sets it to 0.
var manual_action_cooldown := 0.2
func restart_manual_action_stopwatch():
	_targeting_timer = manual_action_cooldown

func _process(_delta: float):
	#cache to refresh every tick:
	_auto_gui_activity_ongoing = []
	_gui_activity_ongoing = []
	cfc.performance_checks()
	
	_update_pending_thumbnail(_delta)

	if _game_started:
		#mechanism to avoid processing
		#a target click as an action click
		if is_instance_valid(_targeting_ongoing):
			restart_manual_action_stopwatch()
			if _targeting_ongoing.targeting_arrow.is_optional:
				phaseContainer.show_target_cancel_button()
		else:
			_targeting_timer -= _delta
			_targeting_timer = max(0, _targeting_timer)
			phaseContainer.hide_target_cancel_button()
		
		if STACK_IDLE_IN_FLOW:
			pass #fired by the flow, see check_stack_idle
		elif theStack.is_idle() and !gui_activity_ongoing():
			_stack_idle_timer -= _delta
			if _stack_idle_timer <=0 and !_stack_idle_signal_sent:
				theStack.log_flow("stack_idle")
				scripting_bus.emit_signal("stack_idle")
				_stack_idle_signal_sent = true
		else:
			_stack_idle_timer = 5.0
			_stack_idle_signal_sent = false
		
	if theAnnouncer.get_blocking_announce():
		return
		
	if _game_over: 
		if _game_over in ["victory", "defeat"]:
			end_game("game over")
		return
		
	if _multiplayer_desync:
			attempt_resync("desync")
			
	#step 4c: a sequence step starts only when it is the game flow's pick
	if next_ready_work() in ["sequence", "sequence_low"]:
		play_scripted_sequence()		

puppetsync func user_input_lock_denied():
	return #TODO ?
	
puppetsync func user_input_unlock_denied():
	return #TODO ?	

mastersync func request_user_input_lock():
	var requester = cfc.get_rpc_sender_id()
	if (user_input_ongoing && (user_input_ongoing != requester)):
		cfc._rpc_id(self, requester,"user_input_lock_denied") # tell the sender their request is denied
	cfc._rpc(self,"acquire_user_input_lock", requester)	

mastersync func request_user_input_unlock():
	var requester = cfc.get_rpc_sender_id()
	if (!user_input_ongoing || (user_input_ongoing != requester)):
		cfc._rpc_id(self,requester,"user_input_unlock_denied") # tell the sender their request is denied
	cfc._rpc(self,"release_user_input_lock", requester)

puppetsync func acquire_user_input_lock(requester:int, details = {}):
	_acquire_user_input_lock(requester, details)
	
puppetsync func release_user_input_lock(requester:int,details = {}):
	_release_user_input_lock(requester, details)

func _acquire_user_input_lock(requester:int, _details = {}):
	user_input_ongoing = requester
	
func _release_user_input_lock(_requester:int,_details = {}):
	user_input_ongoing = 0
	#TODO error check: if requester not equal to current user_input_ongoing, we have a desync 
	
func attempt_user_input_lock(_request_object = null,details = {}):
	#if "is_master" key is set, we use this to check whether we are authorized to request the lock
	var is_master = details.get("is_master", true)
	if (!is_master):
		return
			
	cfc._rpc_id(self,1, "request_user_input_lock" )		
	
func attempt_user_input_unlock(_request_object = null,_details = {}):	
	cfc._rpc_id(self,1, "request_user_input_unlock")	

func _selection_window_closed(request_object = null,details = {}):	
	attempt_user_input_unlock(request_object, details)
	
#Returns true if I am allowed to play cards/abilities
#This is a more complex question than might seem
#even if I am allowed to play by this function, I might not be able to play all cards/abilities at a given time)
func can_i_play() -> bool:
	
	#If there is blocking user input ongoing and it isn't me, I can't play
	if (user_input_ongoing):
		if (user_input_ongoing != cfc.get_network_unique_id()):
			return false
	
	return true 	

func start_tests(test_options = []):
	cfc._rpc(self,"init_client_tests", test_options)

remotesync func init_client_tests(test_options = []):
	if !testSuite:
		testSuite = TestSuite.new()
		testSuite.name = "testSuite"
		self.add_child(testSuite) #Test suite needs to be in the tree for rpc calls	
	else:
		testSuite.reset()
	
	testSuite.set_test_options(test_options)

func registerPhaseContainer(phasecont:PhaseContainer):
	phaseContainer = phasecont

func _scripting_event_about_to_trigger(_trigger_object = null,
		trigger: String = "manual",
		_trigger_details: Dictionary = {}):
	
	match trigger:
		"card_moved_to_board":
			check_ally_limit()
			check_restricted_limit()
			check_player_side_scheme_limit()
	return

#emit sub _signals for convenience
func _emit_additional_signals(_trigger_object = null,
		trigger: String = "manual",
		_trigger_details: Dictionary = {}):
	match trigger:
		"card_moved_to_board":
			var card_type = _trigger_object.get_property("type_code", "")
			if card_type:
				var signal = card_type + "_moved_to_board"
				scripting_bus.emit_signal(signal, _trigger_object, _trigger_details)
				

func _scripting_event_triggered(trigger_object = null,
		trigger: String = "manual",
		_trigger_details: Dictionary = {}):
	
	match trigger:
		"card_moved_to_board":
			_emit_additional_signals(trigger_object, trigger, _trigger_details)	
		"card_played":
			add_card_played(trigger_object, _trigger_details)
		"phase_ended":
			cards_played_this_phase = []	
	match trigger:
		"card_token_modified":
			check_main_scheme_defeat()
		"card_moved_to_board",\
				"card_moved_to_pile", \
				"card_moved_to_hand" :
			check_empty_decks(_trigger_details["source"])		
		"enemy_initiates_attack",\
				"enemy_initiates_scheme":
			pre_attack_interrupts_done()
		"stage_completed": 
			main_scheme_stage_completed(trigger_object)				

	match trigger:
		"card_moved_to_pile":
			if _trigger_details["destination"] == "victory_display":
				cleanup_post_victory_display_move(trigger_object)

	#Game state changed signal (to compute card costs, etc...)
	match trigger:
		"card_reloaded",\
		"card_moved_to_hand",\
		"card_moved_to_board", \
				"card_played", \
				"card_token_modified",\
				"card_properties_modified",\
				"step_started" :		
			game_state_changed(trigger_object, trigger, _trigger_details)

	

	return

#the script playing a card ended (or was deleted) without play_card putting
#the card where it goes (its effects cancelled: GlobalScriptStack.delete_event
#removes them, play_card with them): a card still in a being_played pile
#(ScriptingEngine.start_playing_card) goes to its owner's discard pile.
#sceng: the script of a stack event. Only the script that put its owner in
#the being_played pile does this (not another of its scripts, run while it
#is being played)
func finish_card_being_played(sceng):
	if !sceng or !is_instance_valid(sceng.owner):
		return
	var card = sceng.owner
	var parentHost = card.get_parent()
	if !parentHost or !parentHost.name.to_lower().begins_with("being_played"):
		return
	var is_play_script = false
	for task in sceng.scripts_queue:
		if task.script_name == "start_playing_card":
			is_play_script = true
			break
	if !is_play_script:
		return
	var hero_id = card.get_owner_hero_id()
	if hero_id <= 0:
		hero_id = card.get_controller_hero_id()
	var discard = cfc.NMAP.get("discard" + str(hero_id), null)
	if !discard:
		return
	card.played_from = ""
	card.played_from_controller = 0
	card.move_to(discard, -1, null, ["Scripted"])

func add_card_played(card, trigger_details):
	cards_played_this_phase.append(card)
	cards_played_this_round.append(card)

func get_cards_played_this_phase():
	return cards_played_this_phase
	
func get_cards_played_this_round():
	return cards_played_this_round	

#a function that checks if any deck becomes empty after a card is moved,
#and triggers the appropriate measures as needed
func check_empty_decks(pile_to_check):
	if (pile_to_check == "deck_villain"):
		var villain_deck:Pile = cfc.NMAP[pile_to_check]
		if (villain_deck.get_card_count() == 0):
			#shuffle discard into deck
			var villain_discard:Pile = cfc.NMAP["discard_villain"]
			var all_discarded = villain_discard.get_all_cards()
			for card in all_discarded:
				card.move_to(villain_deck)
			display_debug("shuffle villain deck after empty")
			villain_deck.shuffle_cards(true, false)
			#add acceleration to main scheme
			var scheme = find_main_scheme()
			#one main scheme per player: the token goes near the villain,
			#and counts for each main scheme (see villain_threat)
			if is_main_scheme_per_player() and get_villain():
				scheme = get_villain()
			if (scheme):
				scheme.tokens.mod_token("acceleration", 1)
			else:
				var _error = 1 #TODO error handling 
		return

	elif (pile_to_check.begins_with("deck_")): #other, non player decks
		var suffix = pile_to_check.substr(5)
		var deck:Pile = cfc.NMAP[pile_to_check]
		if (deck.get_card_count() == 0):
			var discard:Pile = cfc.NMAP.get("discard_" + suffix, null)
			if discard:
				var all_discarded = discard.get_all_cards()
				for card in all_discarded:
					card.move_to(deck)
				display_debug("shuffle " + pile_to_check + " after empty")
				deck.shuffle_cards(true, false)
		return	
	
	elif (pile_to_check.begins_with("deck")): #player decks
		var hero_id_str = pile_to_check.substr(4,1)
		var hero_deck:Pile = cfc.NMAP[pile_to_check]
		if (hero_deck.get_card_count() == 0):
			#shuffle discard into deck
			var hero_discard:Pile = cfc.NMAP["discard" + hero_id_str]
			var all_discarded = hero_discard.get_all_cards()
			for card in all_discarded:
				card.move_to(hero_deck)
			display_debug("shuffle hero deck after empty:" + hero_id_str)
			hero_deck.shuffle_cards(true, false)
			#deal a new encounter
			deal_one_encounter_to(int(hero_id_str))
		return		

#This is a bit of a convoluted way to retrieve the current schemes
#for the current scenario
#this allows for cards such as Mister sinister (Next Evolution) and his scheme randomization
#to work without any significant changes, all we need to do is shuffle the set_aside deck
func get_current_game_schemes(set_code):
	var schemes = []
	var set_aside_cards = cfc.NMAP["set_aside"].get_all_cards()
	for card in set_aside_cards:
		var card_set_code = card.get_property("card_set_code", "").to_lower()
		if card_set_code != set_code:
			continue
		var card_type = card.get_property("type_code", "")
		if card_type != "main_scheme":
			continue
		var card_stage = card.get_property("stage", "")
		if !card_stage.ends_with("A"):
			continue			
		schemes.append(card)
	return schemes

func move_to_next_scheme(current_scheme):
	#I've seen occasional bugs where "move_to_next_scheme"
	#was called twice on the same scheme, causing false "defat" messages
	var all_current_schemes = find_main_schemes()
	if !current_scheme in all_current_schemes:
		var _error = 1
		return
		
	var ckey
	#check to see if we have an override in the rules on how to retrieve the next villain
	var sceng = theGameObserver._get_script_sceng("override_get_next_scheme")
	if sceng:	
		var sceng_return = sceng.execute(CFInt.RunType.PRIME_ONLY)
		#if not sceng.all_tasks_completed:
		if sceng_return is GDScriptFunctionState && sceng_return.is_valid():				
			yield(sceng_return,"completed")	
		for potential_scheme in sceng.all_subjects_so_far:
			var type_code = potential_scheme.get_property("type_code")
			if type_code == "main_scheme":
				ckey = potential_scheme.get_property("_code")	
		if !ckey:
			return null		
	else:
		var set_code = current_scheme.get_property("card_set_code", "").to_lower()
		var stage = current_scheme.get_property("stage_int")
		
		var next_stage = stage + 1
		var set_schemes = get_current_game_schemes(set_code)
		var _tmp = cfc.schemes[set_code]
		for scheme in set_schemes:
			if (scheme.get_property("stage_int", 0) == next_stage):
				ckey = scheme.canonical_id
				break
		
	if !ckey:
		return null	
		
	var board = cfc.NMAP.board
	#hacky way to move the current card out of the way
	#while still leaving it on the board
	if current_scheme._placement_slot:
		current_scheme._placement_slot.remove_occupying_card(current_scheme)


	#load without the cards_preloaded rpc: waiting for every client to report
	#the load put the new scheme on the board whenever the last network
	#message arrived (on one client before the reveal, on the other after).
	#move_to_next_scheme runs at the same stack point on every client, so
	#the order below is the same everywhere. A main scheme does not go
	#through the encounter reveal pile: it moves to the board
	#(self_moved_to_board, card_moved_to_board), then is revealed, then
	#post_reveal runs. This is the order single player always had.
	var new_card = board.load_scheme(ckey, {})
	#some tokens such as acceleration need to be preserved
	current_scheme.copy_tokens_to(new_card, {"to_copy":["acceleration"]})
	set_aside(current_scheme)	

	board.villain.post_load_move({})

	var func_return = new_card.execute_scripts(new_card, "reveal")
	while func_return is GDScriptFunctionState && func_return.is_valid():
		func_return = func_return.resume()			

	func_return = new_card.execute_scripts(new_card, "post_reveal")
	while func_return is GDScriptFunctionState && func_return.is_valid():
		func_return = func_return.resume()			

	return new_card


func check_player_side_scheme_limit():
	var player_side_scheme_limit = 1
	match gameData.get_team_size():
		3, 4:
			player_side_scheme_limit = 2
			

	var my_cards = cfc.NMAP.board.get_grid("schemes").get_all_cards()
	var count = 0
	
	for card in my_cards:
		if !card.is_card_type("player_side_scheme"):
			continue		
		#Piecing It All Together
		if card.get_property("exclude_from_player_side_scheme_limit", 0, true):
			continue

		count += 1
	if (count) > player_side_scheme_limit:
		var identity_card = get_identity_card(1)
		identity_card.execute_scripts(identity_card, "player_side_scheme_limit_rule")

func check_ally_limit():
	var my_heroes = gameData.get_my_heroes()
	for hero_id in my_heroes:
		var identity_card = get_identity_card(hero_id)
		if !identity_card:
			continue #this can happen at setup time
		var ally_limit = identity_card.get_property("ally_limit", 0)
		var my_cards = cfc.NMAP.board.get_grid("allies" + String(hero_id)).get_all_cards()
		var count = 0
		for card in my_cards:
			if card.get_property("exclude_from_ally_limit", 0, true):
				continue
			count += 1
		if (count) > ally_limit:
			identity_card.execute_scripts(identity_card, "ally_limit_rule")

func check_restricted_limit():
	var my_heroes = gameData.get_my_heroes()
	for hero_id in my_heroes:
		var identity_card = get_identity_card(hero_id)
		if !identity_card:
			continue #this can happen at setup time
		var restricted_limit = identity_card.get_property("restricted_limit", 0)
		var my_cards = get_tree().get_nodes_in_group("play_area" + str(hero_id))
		var count = 0
		for card in my_cards:
			if card.get_property("restricted", 0):
				count += card.get_property("restricted_count", 1)
		if (count) > restricted_limit:
			identity_card.execute_scripts(identity_card, "restricted_limit_rule")

		
#a function that checks regularly (specifically, whenever threat changes) if the main scheme has too much threat	
#main schemes whose stage_completed was emitted, until their threat goes
#back under their threshold (check_main_scheme_defeat)
var _stage_completion_pending := {}

func check_main_scheme_defeat():
	if !is_game_started():
		return
	if _game_over:
		return
		
	var schemes = find_main_schemes()
	if (!schemes):
		var _error = 1 #TODO error handling
		return
	
	for scheme in schemes:
		#skip schemes with no threat
		#error case: Side A improperly taken into account
		if !scheme.get_property("threat", 0, true):
			continue
		if scheme.get_current_threat() >= scheme.get_property("threat", 0, true):
			#one completion per crossing of the threshold: further token
			#changes before it resolves (several threat changes in the same
			#step) must not complete it again. Else a Forced Interrupt that
			#prevents the completion resolved twice (Melee in the Mojo-seum
			#1B: 2x 2 ratings counters on The Champion)
			if _stage_completion_pending.has(scheme):
				continue
			_stage_completion_pending[scheme] = true
			scripting_bus.emit_signal_on_stack("stage_completed", scheme, {})
		else:
			#back under its threshold (the completion was prevented and its
			#threat removed): it can be completed again
			_stage_completion_pending.erase(scheme)

func main_scheme_stage_completed(scheme):
	#the same stage can be completed twice before the first completion
	#resolves (two token changes each emit stage_completed while the scheme is
	#still in play). Once the scheme has been replaced, a later completion
	#of it is stale: it is not a defeat
	if !scheme in find_main_schemes():
		theStack.log_flow("scheme", "stage_completed ignored, no longer the main scheme: " + str(scheme.canonical_name if is_instance_valid(scheme) else scheme), true)
		return
	var next_scheme = move_to_next_scheme(scheme)
	
	if (!next_scheme):		
		defeat("scheme_completed", scheme)	
	
func game_state_changed(_trigger_object = null,
		trigger: String = "manual",
		_trigger_details: Dictionary = {}):
	emit_signal("game_state_changed",{})
	cfc.flush_cache()

func init_network_players(players:Dictionary):
	#start from scratch: a previous game (e.g. single player, network id 1)
	#must not leave its players behind
	network_players = {}
	id_to_network_id = {}
	for player_network_id in players:
		if is_multiplayer_game and (player_network_id != cfc.get_network_unique_id()):
				networkManager.set_peer_timeout(player_network_id, 1000, 5000, 15000)
		var info = players[player_network_id]
		var new_player_data := PlayerData.new(info.name, info.id, player_network_id)
		new_player_data.previous_game_lost = bool(info.get("previous_game_lost", false))
		network_players[player_network_id] = new_player_data 
		id_to_network_id[info.id] = player_network_id
	


func set_team_data(_team:Dictionary):
	#filter out empty slots
	_orig_team = _team
	team = {}
	var hero_count = 0;
	for hero_idx in _team:
		var hero_data:HeroDeckData = _team[hero_idx]
		if (hero_data.get_deck_id() and hero_data.get_hero_id()):
			hero_count += 1
			team[hero_count] = { 
				"hero_data" : hero_data,
				"manapool" : ManaPool.new(),
				}
	return 0				

func set_scenario_data(_scenario:Dictionary):
	_orig_scenario = _scenario
	if (!scenario):
		print_debug("scenario variable is not set")
		return
	scenario.load_from_dict(_scenario)
	
	run_auto_tests = _scenario.get("scenario_options", {}).get("testsuite", [])
	if run_auto_tests:
		theAnnouncer.skip_announcer()


func get_network_id_by_hero_id(hero_id):
	var hero_deck_data:HeroDeckData = team[hero_id]["hero_data"]
	var owner:PlayerData = hero_deck_data.owner
	return owner.network_id

func get_player_by_network_id(network_id) -> PlayerData:
	return network_players.get(network_id, null)

func get_player_by_index(id) -> PlayerData:
	return network_players[id_to_network_id[id]]

#setup default for 1player mode	
func init_1player():
	is_multiplayer_game = false
	#init_as_server()
	var dic = {1 : {"name" : "Player1", "id" : 1,
		"previous_game_lost": stats.previous_game_lost() if stats else false}}
	init_network_players(dic)
	
func init_as_server(port = 0):
	return networkManager.host_enet(port)

#number of players of this game, for its current game folder (SaveManager):
#a single player game is 1 whatever its number of heroes
func get_players_count() -> int:
	return int(clamp(network_players.size(), 1, 4))

#tests and parallel test workers leave the player's saves alone; in
#multiplayer, only the host keeps the checkpoints
func _keeps_current_game() -> bool:
	if testSuite or run_auto_tests or cfc.is_test_worker():
		return false
	return cfc.is_game_master()

#a new game starts: the previous current game of this number of players is
#gone (it used to be archived in previous_game/)
func start_current_game_saves():
	if !_keeps_current_game():
		return
	saves.start_current_game(get_players_count(), is_campaign_game())

#the game is over (game over screen)
func end_current_game_saves():
	if !_keeps_current_game():
		return
	saves.clear_current_game(get_players_count(), is_campaign_game())

#the latest checkpoint of the current game of this number of players
func get_ongoing_game():
	return saves.get_current_game(get_players_count(), is_campaign_game())

func save_round(round_id):
	#don't save when test suite is running
	if testSuite:
		return
	var data = save_gamedata()
	if !data:
		return
	#the log goes with the checkpoints (the current game's log.json; each
	#checkpoint knows its length, save_meta.log_seq)
	var meta = build_save_meta(SaveManagerScript.CURRENT_NAME, data)
	saves.save_round(get_players_count(), round_id, data, meta, null, game_log.to_dict(), is_campaign_game())
	#a checkpoint is taken at systems check, or right after a load (continue,
	#undo): the screen may still show the loading, shuffling piles or a
	#"rollback" message. Its picture waits for a quiet board
	_thumbnail_pending = _keeps_current_game()
	_thumbnail_quiet_time = 0.0

func reload_round_savegame(round_id):
	if !cfc.is_game_master():
		return
	var json = saves.read_round(get_players_count(), round_id, is_campaign_game())
	if round_id >1 and !json:
		reload_round_savegame(round_id-1)
		return
	if !json:
		display_debug("no game to load, sorry")
		return
	gameData.load_gamedata(json)

#resumes a saved game (a current game, or a save): the team and scenario come
#from the save, the board is built as for a new game (GetReady, Board), then
#the Board loads the save instead of running setup (READY_TO_START). The game
#log goes on from the save's own copy (SaveManager.LOG_KEY), when the host
#loads it for everyone (remote_load_gamedata).
#Called on every client (the lobby host sends it); network players are set.
#keep_checkpoints: false when the save is not the current game (the current
#game's checkpoints are then of another game, and go).
#false if the save cannot be used
func continue_game(save: Dictionary, keep_checkpoints := true) -> bool:
	if !save or typeof(save.get("heroes")) != TYPE_ARRAY or typeof(save.get("scenario")) != TYPE_DICTIONARY:
		return false
	save = WCUtils.replace_real_to_int(save.duplicate(true))
	var _team = {}
	for i in save["heroes"].size():
		var saved_item = save["heroes"][i]
		if typeof(saved_item) != TYPE_DICTIONARY or typeof(saved_item.get("herodeckdata")) != TYPE_DICTIONARY:
			return false
		#single player plays every hero, whoever had them
		if !is_multiplayer_game:
			saved_item["herodeckdata"]["owner"] = 1
		var hero_deck_data: HeroDeckData = HeroDeckData.new()
		if !hero_deck_data.loadstate_from_json(saved_item):
			return false
		_team[i] = hero_deck_data
	set_team_data(_team)
	set_scenario_data(save["scenario"])
	pending_continue = save
	continue_keeps_checkpoints = keep_checkpoints
	get_tree().change_scene(CFConst.PATH_CUSTOM + 'menus/GetReady.tscn')
	return true

#loads a save from the save list (SaveLoadScreen) in a game in progress.
#Single player: a new board for the save's heroes (their number may differ),
#as a continue. Multiplayer (host, same players and heroes): loaded over
#everyone's game, as an undo. Either way the checkpoints of the game left go
func load_save(save: Dictionary) -> bool:
	if !save:
		return false
	if !is_multiplayer_game:
		cfc.quit_game()
		return continue_game(save, false)
	start_current_game_saves()
	load_gamedata(save)
	return true

#a manual save at the root of the saves folder: a new one, or over the save
#overwrite_base (SaveManager.list_saves "base"). Returns its base name, ""
#on failure
func write_save(display_name: String, overwrite_base := "") -> String:
	var data = save_gamedata()
	if !data:
		return ""
	#the save keeps its own copy of the log (<base>.log.json)
	var meta = build_save_meta(display_name, data)
	#a campaign's game: its campaign too (load_campaign_save)
	if is_campaign_game() and campaign:
		data["campaign"] = campaign.to_dict()
		meta["campaign_state"] = true
	return saves.write_save(data, meta, overwrite_base, capture_thumbnail(), game_log.to_dict())

#a manual save from the campaign screen: {"campaign":
#CampaignState.to_dict()}, with the campaign's game in progress when there
#is one (its latest checkpoint and log); its picture the campaign screen.
#Returns its base name, "" on failure
func write_campaign_save(display_name: String, overwrite_base := "") -> String:
	if !campaign:
		return ""
	var players = campaign.get_save_player_count()
	var data = saves.get_current_game(players, true)
	var meta = {}
	var saved_log = {}
	if data:
		data = data.duplicate()
		meta = data.get("save_meta", {}).duplicate(true)
		saved_log = data.get(SaveManagerScript.LOG_KEY, {})
		data.erase(SaveManagerScript.LOG_KEY)
		data.erase("save_meta")
	else:
		data = {}
		meta = campaign.get_save_meta()
	meta["version"] = SaveManagerScript.META_VERSION
	meta["name"] = display_name
	meta["created"] = OS.get_unix_time()
	meta["players"] = players
	meta["campaign"] = campaign.campaign_id
	meta["campaign_state"] = true
	meta["game_version"] = CFConst.GAME_VERSION
	data["campaign"] = campaign.to_dict()
	return saves.write_save(data, meta, overwrite_base, capture_thumbnail(), saved_log)

#a save with its campaign (save meta "campaign_state"): the campaign
#becomes the campaign of its number of players (replacing the one saved,
#and its game in progress), then its game goes on, or its screen opens.
#Single player. false if the save cannot be used
func load_campaign_save(save: Dictionary) -> bool:
	if typeof(save.get("campaign")) != TYPE_DICTIONARY:
		return false
	var state = CampaignStateScript.from_dict(WCUtils.replace_real_to_int(save["campaign"]))
	if !state:
		return false
	init_1player()
	var players = state.get_save_player_count()
	CampaignStateScript.delete_for(players)
	saves.clear_current_game(players, true)
	campaign = state
	state.save()
	var game = save.duplicate()
	game.erase("campaign")
	if typeof(game.get("heroes")) == TYPE_ARRAY and typeof(game.get("scenario")) == TYPE_DICTIONARY:
		return continue_game(game, false)
	get_tree().change_scene(CFConst.PATH_CUSTOM + "campaign/CampaignMenu.tscn")
	return true

#what the save lists and "continue" show about a save (SaveManager)
func build_save_meta(display_name: String, data: Dictionary) -> Dictionary:
	var heroes = []
	for i in get_team_size():
		var hero_id = i + 1
		var hero_deck_data: HeroDeckData = get_team_member(hero_id)["hero_data"]
		heroes.append({
			"hero_id": hero_deck_data.get_hero_id(),
			"name": get_hero_name(hero_id),
			"owner": hero_deck_data.owner.get_id() if hero_deck_data.owner else 1,
		})
	var snapshot = game_log.snapshot()
	var villain = snapshot.get("villain", {})
	var scheme = snapshot.get("scheme", {})
	return {
		"version": SaveManagerScript.META_VERSION,
		"name": display_name,
		"created": OS.get_unix_time(),
		"round": current_round,
		"phase": data.get("phase", ""),
		"players": get_players_count(),
		"heroes": heroes,
		"villain": {"card_id": villain.get("id", ""), "name": villain.get("name", "")},
		"scheme": {"scheme_id": scenario.scheme_card_id, "name": scheme.get("name", "")},
		"expert_mode": scenario.is_expert_mode,
		#a campaign's game: its campaign id (single scenario saves leave it out)
		"campaign": str(scenario.get_scenario_option("campaign").get("id", "")) if scenario.get_scenario_option("campaign") else "",
		"game_version": CFConst.GAME_VERSION,
		#where the game was in its log (GameLog.resume_from_data)
		"log_seq": game_log.entries.size(),
	}

#the current game's picture (current.png) waits until the board has been
#quiet for this long (seconds): game started, nothing loading, announced,
#on the stack or shuffling, no menu in front
const THUMBNAIL_QUIET_DELAY := 1.0
var _thumbnail_pending := false
var _thumbnail_quiet_time := 0.0

func _update_pending_thumbnail(delta: float) -> void:
	if !_thumbnail_pending:
		return
	if !_is_board_quiet():
		_thumbnail_quiet_time = 0.0
		return
	_thumbnail_quiet_time += delta
	if _thumbnail_quiet_time < THUMBNAIL_QUIET_DELAY:
		return
	_thumbnail_pending = false
	var image = capture_thumbnail()
	if image:
		saves.save_current_thumbnail(get_players_count(), image, is_campaign_game())

func _is_board_quiet() -> bool:
	if !_game_started or _game_over or cfc.game_paused:
		return false
	if !cfc.NMAP.has("board") or !is_instance_valid(cfc.NMAP.board):
		return false
	var board = cfc.NMAP.board
	if !board.visible or board._pending_reload or board.get_node("%Loading").visible:
		return false
	if is_announce_ongoing() or cfc.get_modal_menu() or cfc.is_process_ongoing():
		return false
	if !theStack.is_idle():
		return false
	for pile in get_tree().get_nodes_in_group("piles"):
		if pile.get("is_shuffling"):
			return false
	return true

#a small picture of the screen for the save lists, null when there is none
#(no renderer: headless runs, tests)
func capture_thumbnail() -> Image:
	if testSuite or cfc.is_test_worker():
		return null
	var texture = get_viewport().get_texture() if get_viewport() else null
	if !texture:
		return null
	var image: Image = texture.get_data()
	if !image or image.is_empty():
		return null
	image.flip_y()
	var width = SaveManagerScript.THUMBNAIL_WIDTH
	var height = int(round(width * image.get_height() / float(max(1, image.get_width()))))
	image.resize(width, max(1, height), Image.INTERPOLATE_BILINEAR)
	return image
			
func get_team_size():
	return team.size()

func get_team_member(id:int):
	return team[id]
		
func get_current_local_hero_id():
	return self.current_local_hero_id

var _forced_currently_playing_hero_id = 0
func force_current_playing_hero(override_hero):
	_forced_currently_playing_hero_id = override_hero
	select_current_playing_hero(_forced_currently_playing_hero_id)

func reset_forced_current_playing_hero(override_hero = 0):
	if override_hero != _forced_currently_playing_hero_id:
		var _error = 1
	_forced_currently_playing_hero_id = 0

#returns a list of hero ids that are currently allowed to play
#(outside of asking them for possible interruptions)
func get_currently_playing_hero_ids():
	
	if _forced_currently_playing_hero_id:
		return [_forced_currently_playing_hero_id]
	
	#interruption takes precedence, if a player is interrupting,only them can interract with the game
	#we have a hacky wayt to set interrupting_hero_id to 0 when checking for interrupts
	#in order to bypass this check,
	#see compute_interrupts
	if is_interrupt_mode() and theStack.interrupting_hero_id:
		return [theStack.interrupting_hero_id]
	
	#if some attacks are ongoing or enouncters are being revealed, the
	#target player is the one being returned
	if !attackers.empty():
		var current_hero_target = get_current_activity_hero_target()
		return [current_hero_target]
		#return [_villain_current_hero_target]
	
	if !immediate_encounters.empty():
		return [_villain_current_hero_target]
		
	if phaseContainer.current_step in [
		CFConst.PHASE_STEP.VILLAIN_ACTIVATES,
		CFConst.PHASE_STEP.VILLAIN_REVEAL_ENCOUNTER
	]:
		var current_hero_target = get_current_activity_hero_target()
		return [current_hero_target]
		#return [_villain_current_hero_target]
	
	#during player turn and outside of all other considerations, all heroes can play simultaneously
	if phaseContainer.current_step in [CFConst.PHASE_STEP.PLAYER_TURN, CFConst.PHASE_STEP.PLAYER_MULLIGAN, CFConst.PHASE_STEP.PLAYER_DISCARD]:
		var all = []
		for i in range (team.size()):
			all.append(i+1)
		return all
	
	#early game, we let player 1 activate stuff for setup
	if phaseContainer.current_step < CFConst.PHASE_STEP.PLAYER_TURN:
		return[1]
		
	#outside of these events, players can't play ?	
	return []
	
#what is waiting to start outside the stack, for the {flow} log lines
func get_flow_waiting_summary() -> Dictionary:
	var local := []
	for entry in theStack.get_local_inbox_entries():
		local.append(str(entry.get("type", "script")))
	var result = {}
	if local:
		result["inbox"] = local
	if _priority_scripts or _current_priority_script:
		result["priority"] = _priority_scripts.size() + (1 if _current_priority_script else 0)
	if scripted_play_sequence:
		result["sequence"] = scripted_play_sequence.size()
	if scripted_play_sequence_low_priority:
		result["sequence_low"] = scripted_play_sequence_low_priority.size()
	if immediate_encounters:
		result["immediate_encounters"] = immediate_encounters.size()
	if attackers:
		result["attackers"] = attackers.size()
	if _current_encounter and is_instance_valid(_current_encounter):
		result["encounter"] = _current_encounter.canonical_name + " " + EncounterStatusStr[_current_encounter.encounter_status]
	return result

#Step 4c: the order game flow starts work in, highest first. Reorder to try
#another order. PhaseContainer._process and GameData._process start only
#next_ready_work(): the first source whose work is ready. next_work() (the
#first source with work, ready or not) is still compared with every start
#(check_flow_start), so "{flow} mismatch" lines show where a source with work
#was skipped because it was not ready.
#"inbox" and "priority" are one queue in time order: whichever was queued
#first goes first (priority scripts move into the inbox in step 4b).
#"in_progress" = an attack or an encounter that has started and not finished;
#what it caused (an attack, a sequence) runs before it goes on.
#Deaths (step 4d) come right after the inbox and priority scripts: they are
#a state check, so they go before any new work, but they wait for a decision
#in progress (on the deciding client the decision holds the flow, on the
#others it is a pending entry at the head of the inbox).
const FLOW_ORDER = [
	"inbox",
	"priority",
	"death",
	"sequence",
	"immediate_encounter",
	"attacker",
	"sequence_low",
	"in_progress",
	"encounter",
	"phase"
]

#the source name if that source has work right now, else ""
func _flow_source_work(source: String) -> String:
	match source:
		"inbox":
			return source if theStack.has_local_inbox_entries() else ""
		"priority":
			return source if (_priority_scripts or is_priority_script_waiting()) else ""
		"in_progress":
			if _current_enemy_attack_step != EnemyAttackStatus.NONE:
				return "attacker"
			if _current_encounter and is_instance_valid(_current_encounter) \
					and !(_current_encounter.encounter_status in [EncounterStatus.NONE, EncounterStatus.ENCOUNTER_COMPLETE]):
				return "immediate_encounter" if immediate_encounters else "encounter"
			return ""
		"sequence":
			return source if scripted_play_sequence else ""
		"death":
			return source if next_dying_character() else ""
		"immediate_encounter":
			return source if immediate_encounters else ""
		"attacker":
			return source if attackers else ""
		"sequence_low":
			return source if scripted_play_sequence_low_priority else ""
		"encounter":
			if phaseContainer and is_instance_valid(phaseContainer) \
					and phaseContainer.current_step == CFConst.PHASE_STEP.VILLAIN_REVEAL_ENCOUNTER \
					and !phaseContainer.current_step_complete:
				return source
			return ""
		"phase":
			return source
	return ""

#done_source: a source the caller knows has just finished (its own test
#would still see work, e.g. the encounter step before it is marked complete)
func next_work(done_source := "") -> String:
	for source in FLOW_ORDER:
		if source == done_source:
			continue
		if source in ["inbox", "priority"]:
			var queued = _oldest_inbox_or_priority()
			if queued:
				return queued
			continue
		var work = _flow_source_work(source)
		if work:
			return work
	return ""

#Step 4d: stack_idle (Stealth, Embiggen!, Shrink, Gambit, Strong Inhuman's
#threat reset: per-event state to clear) fires once when the flow has nothing
#left but the phase step, after any new stack object. It used to fire after
#5 s of idle stack, which happened at different points on each client.
#false restores the timer.
const STACK_IDLE_IN_FLOW = true
var _stack_idle_sent_uid = -1
var _stack_idle_settling = false

#the stack is idle and stack_idle has not fired since the last stack object
func stack_idle_pending() -> bool:
	if !STACK_IDLE_IN_FLOW or !theStack.is_idle():
		return false
	return theStack.current_stack_uid != _stack_idle_sent_uid

#a manual action now would start before the death or the stack_idle that
#the flow is about to pick (once its hold clears); the other clients, with
#no hold, already picked it
func flow_blocks_new_action() -> bool:
	#a decision in progress holds the flow until it is made, and the click
	#may be part of it (Daredevil's thwart_happened target): only holds that
	#clear by themselves (animation, announce) delay a new action
	if is_targeting_ongoing() or user_input_ongoing or cfc.get_modal_menu():
		return false
	var work = next_ready_work()
	if work == "death":
		return true
	#also while the stack_idle just fired is settling: the flow's next "phase"
	#pick takes the stack objects created since as stack_idle's own, and
	#doesn't fire stack_idle for them. A click in between (the very next
	#frame) would get its stack_idle swallowed (Echo's Watch and Learn: the
	#event tucked from another player never became Echo's player's)
	return work == "phase" and (stack_idle_pending() or _stack_idle_settling)

#called by PhaseContainer when the pick is "phase". Returns true if it just
#emitted stack_idle: the phase step waits a frame for what it triggered
func check_stack_idle() -> bool:
	if !STACK_IDLE_IN_FLOW:
		return false
	var uid = theStack.current_stack_uid
	if _stack_idle_settling:
		#what stack_idle itself put on the stack does not fire it again
		_stack_idle_settling = false
		_stack_idle_sent_uid = uid
		return false
	if uid == _stack_idle_sent_uid:
		return false
	_stack_idle_sent_uid = uid
	_stack_idle_settling = true
	#step 5: kept while 4d is new (deaths and stack_idle to watch in 2p games)
	theStack.log_flow("stack_idle", "", true)
	scripting_bus.emit_signal("stack_idle")
	return true

#Step 4d: false falls back to the per-card check in CardTemplate.refresh_cache
#(each card's _process, whenever the stack is idle)
const DEATH_CHECK_IN_FLOW = true

#Step 4d: card caches are cleared when the game state or the card's state
#changes, not at the card's next _process, and there is no forced refresh
#2 s after a move. false restores both
const EAGER_CACHE_INVALIDATION = true

#the first character on the board (in guid order) that the automated death
#check would kill now, null if none
func next_dying_character():
	if !DEATH_CHECK_IN_FLOW:
		return null
	if !cfc.NMAP.has("board") or !is_instance_valid(cfc.NMAP.board):
		return null
	var result = null
	var result_guid = -1
	for card in cfc.NMAP.board.get_all_cards():
		if !is_instance_valid(card) or !card.needs_automated_death():
			continue
		var guid = guidMaster.get_guid(card)
		if result == null or guid < result_guid:
			result = card
			result_guid = guid
	return result

#runs the automated death check of the first dying character; it puts
#card_dies on the stack, which holds the flow until it resolves
func process_next_death():
	var card = next_dying_character()
	if !card:
		return
	check_flow_start("death", card.canonical_name)
	card.check_death()

#"inbox" or "priority", whichever was queued first, "" if neither has work
func _oldest_inbox_or_priority() -> String:
	var has_inbox = _flow_source_work("inbox") != ""
	var has_priority = _flow_source_work("priority") != ""
	if !has_priority:
		return "inbox" if has_inbox else ""
	if !has_inbox:
		return "priority"
	#a priority script already started (waiting for a decision) comes first
	if is_priority_script_waiting():
		return "priority"
	#so does a decision in progress recorded in the inbox: on the waiting
	#client, the choice of the priority script that just ran (Blood to Spare's
	#do_get_minion, hero 1) before the next priority script (hero 2)
	if theStack.local_inbox_head_is_decision():
		return "inbox"
	#an inbox entry created after the last priority script started is part
	#of that script (a conditional_script's nested tasks run when it resolves
	#on the stack): it goes before the next priority script. With
	#for_each_player, hero 2's copy used to run between hero 1's condition
	#and hero 1's discard (Unleashing the Mutagen - 1B,
	#test_2p_mutagen_formula_complete)
	#(any such entry, not only the oldest one: an older entry can still be
	#waiting in front of it)
	if _priority_started_seq >= 0 and theStack.last_local_inbox_seq() > _priority_started_seq:
		return "inbox"
	var priority_seq = _priority_scripts.front().get("seq", -1)
	if priority_seq < 0:
		return "inbox"
	return "priority" if priority_seq < theStack.first_local_inbox_seq() else "inbox"

#Step 4c: the first source in FLOW_ORDER whose work is ready to start.
#A source with work that is not ready (a sequence waiting for its gates) is
#skipped; check_flow_start logs it as a mismatch against next_work().
func next_ready_work(done_source := "") -> String:
	for source in FLOW_ORDER:
		if source == done_source:
			continue
		match source:
			"inbox", "priority":
				var queued = _oldest_inbox_or_priority()
				if queued:
					return queued
			"sequence":
				if scripted_play_sequence and _sequence_holds_flow():
					return source
			"sequence_low":
				if !scripted_play_sequence and scripted_play_sequence_low_priority and _sequence_holds_flow():
					return source
			_:
				var work = _flow_source_work(source)
				if work:
					return work
	return ""

#A pending sequence is the pick when it is ready, and also while it waits
#for something that clears by itself with no other work (the targeting
#timer, the clients lining up, the stack settling): skipping it then
#depended on timing, and the clients did not skip it alike (Shadow of the
#Past's reveal_nemesis_scheme vs the next encounter, desync at uid 240).
#Other reasons (a step still running, a player sequence outside the player
#turn...) still let the next source go, as before.
const SEQUENCE_TRANSIENT_WAITS = [
	"targeting",
	"blocking announce",
	"stack not idle",
	"villain sequence: phase container not allowed to next step",
]
func _sequence_holds_flow() -> bool:
	if sequence_queue_is_ready():
		return true
	return get_sequence_wait_reason() in SEQUENCE_TRANSIENT_WAITS

var next_work_stats = {"match": 0, "mismatch": 0}
#called by today's code right before it starts a piece of work from `source`
func check_flow_start(source: String, detail := "", done_source := "") -> void:
	if !theStack or !is_game_started():
		return
	var expected = next_work(done_source)
	if expected == source:
		next_work_stats["match"] += 1
		return
	next_work_stats["mismatch"] += 1
	theStack.log_flow("mismatch", "started " + source + (" " + detail if detail else "") + ", next_work says " + expected, true)

var _priority_scripts = []
#inbox seq taken when the last priority script started, -1 if none
var _priority_started_seq := -1
var _current_priority_script = {}
func add_script_to_execute(owner, trigger_card, trigger, trigger_details = {}, run_type = CFInt.RunType.NORMAL):
	_priority_scripts.append(
		{
			"owner": owner,
			"trigger_card": trigger_card,
			"trigger": trigger,
			"trigger_details": trigger_details,
			"run_type": run_type,
			#its place in time against the inbox entries (step 4c shadow mode)
			"seq": theStack.inbox.take_seq()
		}
	)

#a priority script that started and is waiting (e.g. for a player's choice)
func is_priority_script_waiting() -> bool:
	if !_current_priority_script:
		return false
	var sceng = _current_priority_script.get("sceng", null)
	return sceng is GDScriptFunctionState && sceng.is_valid()

#releases the priority script that was waiting (e.g. for a player's choice)
#and the hero it forced. Called the moment that script completes (the
#"completed" signal of its function state), the same point in the game on
#every client. Before step 4c this only happened on the next frame, inside
#execute_priority_scripts, which PhaseContainer called every frame; with 4c
#that call only happens when priority scripts are the pick, so the hero
#stayed forced (test_1p_ultron_assault_on_norad - drone: Ultron never attacked)
var _priority_script_token := 0
#the "completed" signal passes the function's return value, or nothing at
#all depending on how the function ends: the bound token is the last argument
func _on_priority_script_completed(first_arg = null, second_arg = null) -> void:
	var token = second_arg if second_arg != null else first_arg
	if _current_priority_script.get("token", -1) != token:
		return
	_release_current_priority_script()

func _release_current_priority_script() -> void:
	var override_hero = _current_priority_script.get("override_hero", 0)
	if override_hero:  #else this is done later
		reset_forced_current_playing_hero(override_hero)
	_current_priority_script = {}

func execute_priority_scripts() -> bool:	
	if _current_priority_script:
		var sceng = _current_priority_script.get("sceng", null)
		if sceng is GDScriptFunctionState && sceng.is_valid():
			return sceng
		else:
			#normally already released when it completed
			_release_current_priority_script()
		
	if !_priority_scripts:
		_current_priority_script = {}
		return false
		
	var sceng = null
	var override_hero = 0
	#print_debug("priority scripts pending:" +str(_priority_scripts.size()))
	while (_priority_scripts and !sceng):
		if !theStack.is_phasecontainer_allowed_to_process():
			return false
			
		#an inbox entry queued before the next priority script goes first
		if _oldest_inbox_or_priority() != "priority":
			break
		var next_owner = _priority_scripts.front().get("owner", null)
		check_flow_start("priority", next_owner.canonical_name if is_instance_valid(next_owner) else "")
		var script_data = _priority_scripts.pop_front()
		#what this script creates later (scripts nested in it, created while
		#it resolves on the stack) gets a newer seq: see _oldest_inbox_or_priority
		_priority_started_seq = theStack.inbox.take_seq()
		_current_priority_script = script_data
		var script_owner = script_data.get("owner", null)
		var trigger_card = script_data.get("trigger_card", null)
		var trigger = script_data.get("trigger", "")
		var trigger_details = script_data.get("trigger_details", {})
		var run_type = script_data.get("run_type", CFInt.RunType.NORMAL)
		
		if !is_instance_valid(script_owner):
			_current_priority_script = {}
			continue
		override_hero = trigger_details.get("override_hero_id", 0)
		theStack.log_flow("priority", script_owner.canonical_name + " " + str(trigger) + (" hero " + str(override_hero) if override_hero else ""))
		if override_hero:
			force_current_playing_hero(override_hero)
			_current_priority_script["override_hero"] = override_hero

		#this priority script is being drained: what it creates
		#takes its place instead of going behind later inbox entries
		var was_draining = theStack._draining_yielded_script
		theStack._draining_yielded_script = true
		sceng = script_owner.execute_scripts(trigger_card, trigger, trigger_details, run_type)
		theStack._draining_yielded_script = was_draining
		
		#either this returned nothing or execution was instant (no user interaction required),
		#so we cleanup and move to the next candidate
		if !(sceng is GDScriptFunctionState && sceng.is_valid()):
			_current_priority_script = {}
			sceng = null
			if override_hero:  #else this is done later
				reset_forced_current_playing_hero(override_hero)
				override_hero = 0

	#print_debug("priority scripts pending after run:" +str(_priority_scripts.size()))
	if sceng is GDScriptFunctionState && sceng.is_valid():
		_current_priority_script["sceng"] = sceng		
		_priority_script_token += 1
		_current_priority_script["token"] = _priority_script_token
		sceng.connect("completed", self, "_on_priority_script_completed", [_priority_script_token], CONNECT_ONESHOT)
		return sceng
			
	_current_priority_script = {}
	return sceng
	

func players_pre_setup():
	for hero_id in team.keys():
		var identity = get_identity_card(hero_id)
		var func_return = identity.execute_scripts_no_stack(identity, "pre_setup")
		if func_return is GDScriptFunctionState && func_return.is_valid():
			yield(func_return, "completed")		
	
func draw_all_players() :
	for hero_id in team.keys():
		var identity = get_identity_card(hero_id)
		var definition = {
			"name": "draw_to_hand_size",
		}
		var task = SimplifiedStackScript.new(definition, identity)
		task.execute()		
#		for _j in range(to_draw):
#			hand.draw_card (cfc.NMAP["deck" + str(hero_id)])	

func ready_all_player_cards():
		var cards:Array = cfc.NMAP["board"].get_all_cards() #TODO hero cards only
		for card in cards:
			if card.get_controller_hero_id() > 0:
				if not card._horizontal and not card.is_ready():
					var definition = {
						"name": "ready_card",
						"_silent": true
					}
					var task = ScriptTask.new(card, definition, card, {})
					task.set_subjects([card])
					var stackEvent = SimplifiedStackScript.new(task)									
					gameData.theStack.add_script(stackEvent)


func end_round():
	current_round+=1
	cards_played_this_round = []
	
	reset_villain_current_hero_target(true, "end_round")
	scripting_bus.emit_signal("round_ended")

func get_hero_name(hero_id):
	var hero_card = self.get_identity_card(hero_id)
	if !hero_card:
		return ""
		
	return hero_card.canonical_name

func reset_villain_current_hero_target( force_switch_ui:= true, caller = ""):
	set_villain_current_hero_target(first_player_hero_id(), force_switch_ui, caller)


func set_villain_current_hero_target(value, force_switch_ui:= true, caller:= ""):
	var previous = _villain_current_hero_target
	_villain_current_hero_target = value
	if previous!=value:
		display_debug("(gamedata) new villain target:" + get_hero_name(value) + "(called by " + caller +")")
	if force_switch_ui and previous!= value:
		#in practice this will only switch for players that control the hero
		self.select_current_playing_hero(value)
		
	set_current_acting_identity(_villain_current_hero_target)	 

func get_current_activity_hero_target():
	if attackers:
		var attacker_data = attackers.front()
		if (typeof (attacker_data) == TYPE_DICTIONARY):
			var target = attacker_data.get("target_id", 0)
			if !target:
				target = _villain_current_hero_target
			if typeof(target) == TYPE_INT:
				return target
			return target.get_controller_hero_id()
	
	return _villain_current_hero_target

func get_villain_current_hero_target():
	return _villain_current_hero_target

#"If a player other than the attacked player defends the attack with a
#character they control, that player becomes the new target of that attack"
#(ScriptingEngine.enemy_attack). Only the ongoing attack changes target
#(get_current_activity_hero_target): the villain phase goes on with the
#player it was activating against (_villain_current_hero_target)
func set_current_attack_target(hero_id: int):
	if !attackers or !hero_id:
		return
	var attacker_data = attackers.front()
	match typeof(attacker_data):
		TYPE_DICTIONARY:
			attacker_data["target_id"] = hero_id
		TYPE_OBJECT:
			#an activation of the villain phase's list (a card): made a
			#dictionary, as add_enemy_activation's
			attackers[0] = {"subject": attacker_data, "type": "attack", "script": null, "target_id": hero_id}

func villain_init_attackers():
	attackers = []
	if get_villain():
		attackers.append(get_villain())
	attackers.append("load_minions")

func villain_next_target(force_switch_ui:= true, caller:= "") -> int:
	var previous_value = _villain_current_hero_target
	var new_value = previous_value + 1
	var to_return = new_value
	caller += " through villain_next_target"
	if new_value > get_team_size():
		new_value = 1 #Is this the right place? Causes lots of errors otherwise...
	if new_value == first_player_hero_id():
		to_return = 0
	set_villain_current_hero_target(new_value, force_switch_ui, caller)
	return 	to_return


func all_attackers_finished():
	phaseContainer.all_enemy_attacks_finished()

func activation_prevented():
	current_enemy_finished()

func current_enemy_finished():
	_current_enemy_attack_step = EnemyAttackStatus.NONE
	
	#shouldn't happen	
	if !attackers.size():
		var _error = 1
		return
	var attacker_data = get_current_attacker_data()
	var enemy = attacker_data.get("subject", null)	
	var _pop = attackers.pop_front()

	#the events that waited for this activation go on
	if attacker_data.get("held_events", []):
		theStack.resume_held_event()

	scripting_bus.emit_signal("enemy_activation_finished", enemy, {})
	#cfc._rpc(self,"remove_client_status")

func attack_is_ongoing():
	return _current_enemy_attack_step != EnemyAttackStatus.NONE

func pre_attack_interrupts_done():
	if _current_enemy_attack_step != EnemyAttackStatus.PENDING_INTERRUPT:
		display_debug("I'm being told to move to EnemyAttackStatus.OK_TO_START_ATTACK but I'm not at EnemyAttackStatus.PENDING_INTERRUPT")
		var _error = 1 #maybe this happens in network games ?
		return
	display_debug("pre attack interrupts are done, OK to start attack")	
	_current_enemy_attack_step = EnemyAttackStatus.OK_TO_START_ATTACK

#activation_type accepted values: activate, attack, scheme
#resolve_first: this activation resolves before what is on the stack (an
#interrupt's attack: Speed Demon). It goes first in line, and the stack
#objects below the one running (the interrupt itself, which called this) wait
#until it is over ("held_events"). An activation already in progress can't be
#interrupted that way: then nothing waits, and this one goes right after it,
#before the other enemies' activations (Stealth: the scheme replacing an
#attack resolves before the next enemy attacks, each scheme placing its threat
#on Stealth in turn), after the ones already added that way (in order)
func add_enemy_activation(enemy, activation_type:String = "attack", script = null, target_id = 0, resolve_first := false):
	var attacker_data = {"subject":enemy, "type": activation_type, "script" : script, "target_id" : target_id}
	if resolve_first and !attack_is_ongoing():
		var held_events = theStack.stack.duplicate()
		#the top object is the script running now
		held_events.pop_back()
		attacker_data["held_events"] = held_events
		attackers.push_front(attacker_data)
	elif resolve_first and attackers.size():
		attacker_data["resolve_next"] = true
		var index = 1
		while index < attackers.size() and typeof(attackers[index]) == TYPE_DICTIONARY \
				and attackers[index].get("resolve_next", false):
			index += 1
		attackers.insert(index, attacker_data)
	else:
		attackers.append(attacker_data)
	return CFConst.ReturnCode.CHANGED

#a stack object waiting for an enemy activation (add_enemy_activation)
func is_stack_event_held(stack_object) -> bool:
	if !stack_object:
		return false
	for attacker_data in attackers:
		if typeof(attacker_data) == TYPE_DICTIONARY and stack_object in attacker_data.get("held_events", []):
			return true
	return false
	
func start_activity(enemy, action, script, target = 0):

	if !target:
		target = _villain_current_hero_target
		
	display_debug("drawing boost cards")
	var type_code = enemy.get_property("type_code")
	if enemy.is_card_type("villain") or enemy.get_property("villainous", 0, true):
		display_debug("villain confirmed, drawing boost cards")
		if script and script.has_tag("no_boost"):
			pass
		else:
			enemy.draw_boost_cards(action)
	else:
		 display_debug("not a villain, won't draw boost cards")
	var script_name
	var next_step

	
	var target_friendly = get_identity_card(target) if (typeof(target) == TYPE_INT) else target
	if action == "activate":
		if target_friendly.is_hero_form():
			action = "attack"
		else:
			action = "scheme" 
			
	match action:
		"scheme":
			script_name = "commit_scheme"
			next_step = EnemyAttackStatus.BOOST_CARDS
		"attack":
			script_name = "enemy_attack"
			if !type_code in ["villain", "leader", "minion"]:
				var attack_script = {
					"enemy_attack": {
						"board": [
							{
								"name": "enemy_attack",
								"subject": "boardseek",	
								"subject_count": "all",
								"hide_ok_on_zero": true,
								SP.KEY_NEEDS_SELECTION: true,
								SP.KEY_SELECTION_COUNT: 1,
								SP.KEY_SELECTION_TYPE: "max",
								SP.KEY_SELECTION_OPTIONAL: true,
								"filter_state_seek": [{
									"filter_group": "group_defenders"
								},],
							}					
						]
					}
				}
				var subscript_id = enemy.add_extra_script(attack_script, target)
				gameData.theGameObserver.add_script_removal_effect(script, enemy, subscript_id, "enemy_activation_finished")

			if target_friendly.get_controller_hero_id():
				next_step = EnemyAttackStatus.PENDING_DEFENDERS
			else:
				#attack from an enemy to an enemy (ex: Moondragon ability)
				#we force defender to be the target, with no exhaust
				var activity_script = enemy.activity_script
				activity_script.subjects = [target_friendly]
				activity_script.script_definition["exhaust_defenders"] = false
				next_step = EnemyAttackStatus.BOOST_CARDS


	var trigger_details = {
		"additional_tags": [],
		"target": target_friendly,
		SP.TRIGGER_TARGET_HERO : target_friendly.canonical_name,
		"target_identity": target_friendly.get_controller_hero_card()
	}
	if script:
		trigger_details["additional_tags"] += script.get_property(SP.KEY_TAGS, [])
		trigger_details["_display_name"] = "enemy " + action + " (" + enemy.canonical_name + " -> " + target_friendly.canonical_name +")" 	
	var _sceng = enemy.execute_scripts(enemy, script_name,trigger_details)
	_current_enemy_attack_step = next_step

func get_current_attacker_data():
	if !attackers.size():
		return {}
	var attacker_data = attackers.front()
	if (typeof (attacker_data) == TYPE_DICTIONARY):
		return attacker_data

	return {
		"subject": attacker_data
	}	

var _last_flow_attack_msg = ""
func enemy_activates(delta) :
	var target_hero_id = _villain_current_hero_target
	var target_friendly = null
	var target_identity = null

	var attacker_data = attackers.front() if attackers else null
	if (typeof (attacker_data) == TYPE_STRING):
		match attacker_data:
			"load_minions":
				attackers += get_minions_engaged_with_hero(target_hero_id)
				attackers.pop_front()

	if !attackers.size():
		all_attackers_finished()
		return

	if !can_proceed_activation(delta):
		return

	#a new attack waits for the scripts already in the inbox (see GlobalScriptStack)
	if _current_enemy_attack_step == EnemyAttackStatus.NONE and theStack.has_local_inbox_entries():
		return

	#there is an enemy, we'll try to attack
	var heroZone:WCHeroZone = cfc.NMAP.board.heroZones[target_hero_id]
	var action = "attack" if (heroZone.is_hero_form()) else "scheme"
	var script = null
	
	attacker_data = get_current_attacker_data()
	var enemy = attacker_data.get("subject", null)
	action = attacker_data.get("type", action)

	script = attacker_data.get("script", script)
	var override_target_id = attacker_data.get("target_id", 0)
	if override_target_id:
		if typeof(override_target_id) == TYPE_INT:
			target_hero_id = override_target_id
		else:
			target_friendly = override_target_id
			target_hero_id = target_friendly.get_controller_hero_id()			


	if target_hero_id and !target_friendly:
		target_friendly = get_identity_card(target_hero_id)
				
	if action == "activate":
		if target_friendly.is_hero_form():
			action = "attack"
		else:
			action = "scheme" 	

	var status = "stunned" if (action=="attack") else "confused"
	var hint_color = Color8(50,200,50) if (action=="attack") else Color8(240,110,255)
	if target_friendly.get_controller_hero_id() != get_current_local_hero_id():
		self.select_current_playing_hero(target_hero_id) 
	
	var guid = guidMaster.get_guid(enemy)
	var flow_msg = enemy.canonical_name + " " + action + " step " + str(_current_enemy_attack_step) + " -> hero " + str(target_hero_id)
	if flow_msg != _last_flow_attack_msg:
		_last_flow_attack_msg = flow_msg
		if _current_enemy_attack_step == EnemyAttackStatus.NONE:
			check_flow_start("attacker", enemy.canonical_name)
		theStack.log_flow("attacker", flow_msg)
	cfc._rpc(self,"set_client_status",  "activation", guid,  _current_enemy_attack_step)	

	if !enemy.is_onboard():
		current_enemy_finished()
		return	

	if enemy.get_property("cannot_activate", 0, true):
		current_enemy_finished()
		return		

	target_identity = target_friendly.get_controller_hero_card()

	var signal_details = {
		"target" : target_friendly,
		SP.TRIGGER_TARGET_HERO : target_friendly.canonical_name,
		"target_identity": target_identity
	}
	
	if script and script.get_property(SP.KEY_TAGS, []):
		signal_details["tags"] = script.get_property(SP.KEY_TAGS, [])
	
	match _current_enemy_attack_step:
		EnemyAttackStatus.NONE:	
				#check for stun/confused
				var is_status = enemy.is_token_status({"status_name": status})
				if (is_status):
					enemy.tokens.mod_token(status, 0, true)
					enemy.hint(status + "!", hint_color)
					current_enemy_finished()
					return			
			
				#not stunned, proceed
				#GUI announce
				var top_color = Color8(40,20,20,255)
				if action == "scheme":
					top_color = Color8(40,20,40,255)
				var announce_settings = {
					"top_text": enemy.get_property("shortname", ""),
					"bottom_text" : action + "s",
					"top_color": top_color,
					"bottom_color": Color8(18,18,18,255),
					"bg_color" : Color8(0,0,0,0),
					"scale": 0.6,
					"duration": 2,
					"animation_style": Announce.ANIMATION_STYLE.SPEED_OUT,
					"top_texture_filename": enemy.get_art_filename(false),
					"bottom_texture_filename": target_friendly.get_art_filename(),
				}
				theAnnouncer.simple_announce(announce_settings )
							

				 #some cleanup to prevent any misunderstanding
				 #activity script will be set once the activity actually starts (which might be a mistake...?)
				#with the tags of the script that started this activation:
				#the defenders are chosen with this script (Taunt:
				#"other_characters_cannot_defend", compute_potential_defenders)
				var tmp_definition = {"name": "uninitialized_activity_script"}
				if script:
					tmp_definition["tags"] = script.get_property(SP.KEY_TAGS, []).duplicate()
				var tmp_script = ScriptTask.new(enemy, tmp_definition, enemy, {})
				enemy.set_activity_script(tmp_script)
				scripting_bus.emit_signal_on_stack("enemy_would_" + action, enemy,  signal_details)
				_current_enemy_attack_step = EnemyAttackStatus.ENEMY_WOULD_ACTIVATE
				return

		EnemyAttackStatus.ENEMY_WOULD_ACTIVATE:					
				scripting_bus.emit_signal_on_stack("enemy_initiates_" + action, enemy,  signal_details)
				_current_enemy_attack_step = EnemyAttackStatus.PENDING_INTERRUPT
				return
				
		EnemyAttackStatus.OK_TO_START_ATTACK:
			start_activity(enemy, action, script, target_friendly)
			return
		
		EnemyAttackStatus.BOOST_CARDS:
			#The "commit_scheme" or "enemy_attack" steps have set this variable,
			#this is a good way to check that activity happened
			if !enemy.activity_script:
				display_debug("can't draw boost cards yet, enemy doesn't have an activity script")
				return
			if enemy.activity_script.get_property("current_boost_card", null)  : #TODO better way?
				display_debug("card boost stage 2 and 3")
				var stackEvent = SimplifiedStackScript.new({"name": "enemy_boost_activity"}, enemy, enemy, signal_details)
				theStack.add_script(stackEvent)
			else:
				if enemy.next_boost_card_to_reveal():
					display_debug("go for one card boost reveal")
					var stackEvent = SimplifiedStackScript.new({"name": "enemy_boost_reveal"}, enemy, enemy, signal_details)
					theStack.add_script(stackEvent)
				else:
					#a basic defender's boost cards (Elektra), once
					#(WCScriptingEngine.start_player_defense_boost)
					var attack_script = enemy.activity_script
					if action == "attack" and !attack_script.script_definition.get("defender_boost_started", false):
						attack_script.script_definition["defender_boost_started"] = true
						var defender = attack_script.subjects[0] if attack_script.subjects else null
						if defender and attack_script.has_tag("basic_defense") \
								and WCScriptingEngine.start_player_defense_boost(defender, attack_script):
							display_debug("defender boost cards")
							return
					display_debug("no more card boosts, going to the next step")
					_current_enemy_attack_step = EnemyAttackStatus.DAMAGE_OR_THREAT
		
		EnemyAttackStatus.DAMAGE_OR_THREAT:
			var script_name			
			match action:
				"scheme":
					script_name = "enemy_scheme_threat"
				"attack":
					script_name = "enemy_attack_damage"
					if enemy.activity_script.subjects:
						signal_details["defender"] = enemy.activity_script.subjects[0]
				
			var script_definition = {
				"name": script_name, 
				"target_hero_id" : target_hero_id,
				"tags": enemy.activity_script.get_property(SP.KEY_TAGS),
				"target_identity": target_identity
			}
			#most filters check on script definition instead of trigger_details (because _current_interrupted_event in globalstack script is based on script definition for some reason)
			script_definition.merge(signal_details)
						
			var stackEvent = SimplifiedStackScript.new(script_definition, enemy, enemy, signal_details)
			theStack.add_script(stackEvent)
			_current_enemy_attack_step = EnemyAttackStatus.ATTACK_COMPLETE
			
		EnemyAttackStatus.ATTACK_COMPLETE:
			var boost_cards = enemy.get_boost_cards(CFConst.FLIP_STATUS.FACEUP)
			#and the basic defender's (start_player_defense_boost)
			if is_instance_valid(enemy.activity_script):
				var defender_boost_script = enemy.activity_script.get_property("defender_boost_script", null)
				if defender_boost_script and is_instance_valid(defender_boost_script.owner):
					boost_cards += defender_boost_script.owner.get_boost_cards(CFConst.FLIP_STATUS.FACEUP)
			for boost_card in boost_cards:
				var discard_event = WCScriptingEngine.simple_discard_task(boost_card)
				gameData.theStack.add_script(discard_event)	

			if is_instance_valid(enemy.activity_script) and enemy.activity_script.subjects:
				signal_details["defender"] = enemy.activity_script.subjects[0]
				
				#total_attack, damage, etc...
				var attack_details =  enemy.activity_script.get_property("attack_details", {})
				for key in attack_details: 
					signal_details[key] = attack_details[key]
			else:
				signal_details["defender"] = target_friendly	

			#We're done, cleanup attacker script
			enemy.set_activity_script(null)					

			#the threat placed by this scheme activation (Entrapment). Its
			#activity script was cleared by enemy_scheme_threat already
			if action == "scheme":
				signal_details["amount"] = enemy.scheme_threat_placed
				enemy.scheme_threat_placed = 0
									
			scripting_bus.emit_signal_on_stack("enemy_" + action + "_happened", enemy,  signal_details)
			#scripting_bus.emit_signal("enemy_" + action + "_happened", enemy, {})
			return 
		EnemyAttackStatus.ATTACK_POST_COMPLETE:	
			current_enemy_finished()
			return 

	return


var _current_activity_script_modifiers = []
var _latest_activity_script = null
func set_latest_activity_script(script):
	_latest_activity_script = script
	if !_latest_activity_script:
		_current_activity_script_modifiers = []
	if _current_activity_script_modifiers:	
		apply_mods_to_current_activity_script()

func get_latest_activity_script():
	return _latest_activity_script
	
func get_attack_defender(script = null):
	if !script:
		script = get_latest_activity_script()
	if !script:
		return null
	if script.has_tag("undefended"):
		return null
	var defender = script.subjects[0] if script.subjects else null
	if !defender:
		defender = script.script_definition.get("chosen_defender", null)
	return defender	

func prevent_value(script, property, amount_prevented):
		var script_definition = script.script_definition
		if script_definition.has(property):
			var value = script.retrieve_integer_property(property)
			value = max(0, value-amount_prevented)
			script_definition[property] = value
		else:
			#if the script doesn't have the expected property, we try to pass it along
			var prevent = "prevent_" + property
			var value = script.retrieve_integer_property(prevent, 0)
			script_definition[prevent] = value + amount_prevented			
			#todo what if zero


func increase_value(script, property, amount_increased):
		var script_definition = script.script_definition
		if script_definition.has(property):
			var value = script.retrieve_integer_property(property)
			value += amount_increased
			script_definition[property] = value
		else:
			#if the script doesn't have the expected property, we try to pass it along
			var increase = "increase_" + property
			var value = script.retrieve_integer_property(increase, 0)
			script_definition[increase] = value + amount_increased			
			#todo what if zero

func apply_mods_to_current_activity_script(modification_script = null):
	if modification_script:
		_current_activity_script_modifiers.append(modification_script)
	
	#if activity scriptisn't set yet, we'll apply the modifications later
	if !_latest_activity_script:
		return
	for script in _current_activity_script_modifiers:
		match script.script_name:
			"increase":
				var amount = script.retrieve_integer_property("amount")
				if !amount:
					var _error = 1
				else:
					increase_value(_latest_activity_script, "amount", amount)			
			"prevent":
				var amount = script.retrieve_integer_property("amount")
				if !amount:
					var _error = 1
				else:
					prevent_value(_latest_activity_script, "amount", amount)
			_:
				#TODO
				pass	
	_current_activity_script_modifiers = []

func enemy_action_happened():
	if  _current_enemy_attack_step != EnemyAttackStatus.ATTACK_COMPLETE:
		display_debug("enemy_action_happened: I'm being told to move to ATTACK_POST_COMPLETE but I'm not at ATTACK_COMPLETE")
		return
	display_debug("enemy_action_happened: going from EnemyAttackStatus.ATTACK_COMPLETE to EnemyAttackStatus.ATTACK_POST_COMPLETE")

	_current_enemy_attack_step  = EnemyAttackStatus.ATTACK_POST_COMPLETE
	return


func defenders_chosen():
	if _current_enemy_attack_step != EnemyAttackStatus.PENDING_DEFENDERS:
		display_debug("defenders_chosen: I'm being told that defenders have been chosen but I'm not in the PENDING_DEFENDERS state, I'm at" + EnemyAttackStatusStr[_current_enemy_attack_step])

		if _current_enemy_attack_step == EnemyAttackStatus.OK_TO_START_ATTACK:
			display_debug("defenders_chosen: I might be off by 1? Attempting to catch up")
			var attacker_data = attackers.front()
			var enemy = null
			var script = null
			var action = "attack"
			if (typeof (attacker_data) == TYPE_DICTIONARY):
				enemy = attacker_data["subject"]
				action = attacker_data["type"]
				script = attacker_data["script"]
			else:
				enemy = attacker_data
					
			start_activity(enemy, action, script)
		
		if _current_enemy_attack_step != EnemyAttackStatus.PENDING_DEFENDERS:
			display_debug("defenders_chosen: I wasn't able to fix my PENDING_DEFENDERS issue :(")
			return

	display_debug("defenders_chosen: Defenders have been chosen, moving to boost cards")
	_current_enemy_attack_step = EnemyAttackStatus.BOOST_CARDS
	return	

func set_aside(card):
	card.move_to(cfc.NMAP["set_aside"])

func remove_from_game(card):
	card.move_to(cfc.NMAP["removed_from_game"])

func move_to_victory(card, tags := ["Manual"]):
	card.move_to(cfc.NMAP["victory_display"], -1, null, tags)
	cleanup_post_victory_display_move(card)

func cleanup_post_victory_display_move(card):	
	#remove its back code from set_aside to avoid any confusion
	var back_code = card.get_card_back_code()
	if back_code:
		var back_card = cfc.NMAP["set_aside"].has_card_id(back_code)
		if back_card:
			back_card.move_to(cfc.NMAP["removed_from_game"])

func retrieve_from_side_or_instance(card_id, owner_id):
	var card = cfc.NMAP["set_aside"].has_card_id(card_id)
	if card:
		return card
	#a card created during the game: its card should be set aside at setup
	#instead ("additional_cards_set_aside" of the card it is the other side
	#of). Multiplayer: every client must create it at the same point
	if _game_started:
		cfc.LOG("{warning} card created during the game (not set aside at setup): " + str(card_id))
	card = cfc.instance_card(card_id, owner_id)
	cfc.NMAP["set_aside"].add_child(card)
	card._determine_idle_state()
	return card

# Adds threat to main schemes in the first villain step	
func villain_threat():
	var main_schemes:Array = find_main_schemes()
	if not main_schemes:
		return CFConst.ReturnCode.FAILED

	var modifiers = []

	var all_cards:Array = cfc.NMAP.board.get_all_cards()
	for main_scheme in main_schemes:		
		#basic threat computation, check if it's a constant or multiplied by numbers of players	
		var escalation_threat = main_scheme.get_property("escalation_threat", 0)	
		var escalation_threat_fixed = main_scheme.properties["escalation_threat_fixed"]
		if (not escalation_threat_fixed):
			escalation_threat *= get_team_size()
		modifiers.append({"source": main_scheme, "name": "base", "amount": escalation_threat})
		#venom goblin scenario (sinister motives) states that main schemes ignore other counters
		#unless they are the active scheme. This is achieved by setting the "ignore_external_acceleration" on non active main schemes
		if main_scheme.get_property("ignore_external_acceleration", 0, true):
			var self_acceleration = main_scheme.tokens.get_token_count("acceleration")
			if self_acceleration:
				escalation_threat += self_acceleration
				modifiers.append({"source": main_scheme, "name": "acceleration", "amount": self_acceleration})
		else:
			for card in all_cards:
				#we add all acceleration tokens	
				var acceleration = card.tokens.get_token_count("acceleration")
				if acceleration:
					escalation_threat += acceleration
					modifiers.append({"source": card, "name": "acceleration token (" +card.get_translated_property("shortname") +")", "amount": acceleration})
				
				#we also add acceleration icons from other schemes
				#(not from tucked cards: not in play)
				var scheme_acceleration = 0 if card.is_inactive_attachment() else card.get_property("scheme_acceleration", 0, true)
				if scheme_acceleration:
					escalation_threat += scheme_acceleration
					modifiers.append({"source": card, "name": "acceleration (" +card.get_translated_property("shortname") +")", "amount": scheme_acceleration})
		if escalation_threat:
			#todo maybe threat source should always be the scheme itself?
			#nothing in the rules states it should be the villain
			var threat_source = gameData.get_villain()
			if !threat_source:
				threat_source = main_scheme
			var details = {
				"modifiers_log": modifiers
			}	
			var task = ScriptTask.new(threat_source, {"name": "add_threat", "amount": escalation_threat, "tags": ["villain_step_one_threat"]}, threat_source, details)
			task.set_subjects ([main_scheme])
			var stackEvent = SimplifiedStackScript.new(task)
			gameData.theStack.add_script(stackEvent)			
			#main_scheme.add_threat(escalation_threat)

func get_facedown_encounters_pile(target_id = 0) -> Pile :
	if (!target_id):
		target_id = _villain_current_hero_target
	var pile  = cfc.NMAP.get("encounters_facedown" + str(target_id), null)
	return pile
	
func get_revealed_encounters_pile(target_id = 0) :
	if (!target_id):
		target_id = _villain_current_hero_target
	var pile  = cfc.NMAP.get("encounters_reveal" + str(target_id), null)
	return pile
	
func get_enemies_grid(target_id = 0) -> BoardPlacementGrid :
	if (!target_id):
		target_id = _villain_current_hero_target	
	var grid  = cfc.NMAP.board.get_grid("enemies" + str(target_id))

	return grid	


func deal_encounters():
	cfc.add_ongoing_process(self, "deal_encounters")
	var finished = false
	while !finished: #loop through all heroes. see villain_next_target call below
		deal_one_encounter_to(_villain_current_hero_target)
		yield(get_tree().create_timer(scaled_time(1)), "timeout")
		 # This forces to change the next facedown destination
		#the "false" flags prevents from tirggering UI changes
		if (!villain_next_target(false, "deal encounters")):
			finished = true

	#reset _villain_current_hero_target for cleanup	
	#it should already be at 1 here but...
	reset_villain_current_hero_target(false, "deal_encounters")
	
	#Hazard cards
	var hazard = 0		
	var all_cards:Array = cfc.NMAP.board.get_all_cards()
	for card in all_cards:
		#we add all hazard icons (not from tucked cards: not in play)
		if card.is_inactive_attachment():
			continue
		hazard  += card.get_property("scheme_hazard", 0, true)
	
	while hazard:
		deal_one_encounter_to(_villain_current_hero_target)
		yield(get_tree().create_timer(scaled_time(1)), "timeout")
		villain_next_target(false, "deal encounters")
		hazard -=1
		
	#reset _villain_current_hero_target for cleanup	
	reset_villain_current_hero_target(false, "deal_encounters")
	cfc.remove_ongoing_process(self, "deal_encounters")

func deal_one_encounter_to(hero_id, immediate = false, encounter = null):
	var villain_deck:Pile = cfc.NMAP["deck_villain"]
	if !encounter:
		encounter = villain_deck.get_top_card()
	if encounter:
		var destination  =  get_facedown_encounters_pile(hero_id) 
		#where it was dealt from (the Show environments only surge when
		#revealed from the encounter deck: func revealed_from)
		var from_container = encounter.get_parent()
		encounter.revealed_from_container = from_container.name.to_lower() if from_container else ""
		
		if (immediate):
			immediate_encounters.append({
				"encounter": encounter,
				"target_id" : hero_id
			})
			encounter.move_to(destination, 0) #add it to the bottom to ensure it gets chosen first
		else:
			encounter.move_to(destination)
	else:
		#this shouldn't happen as we constantly reshuffle the encounter deck as soon as it empties
		var _error = 1
		pass		

func all_encounters_finished():
	phaseContainer.all_encounters_done()
	pass

#peril: while an encounter card with peril resolves, the other players
#can't play cards or use abilities (hero id of the player resolving it)
var peril_hero_id := 0

func current_encounter_finished():
	peril_hero_id = 0
	for i in immediate_encounters.size():
		if immediate_encounters[i]["encounter"] == _current_encounter:
			immediate_encounters.remove(i)
			break
	if _current_encounter and is_instance_valid(_current_encounter):
		_current_encounter.encounter_status = EncounterStatus.NONE			
	_current_encounter = null
	#cfc._rpc(self,"remove_client_status")
	pass

#actual reveal of the current encounter
func reveal_current_encounter(target_id = 0):
	if (!target_id):
		target_id = _villain_current_hero_target
		
	#todo should we be doing something about target_id ?	
	
	if !_current_encounter:
		#this is a bug. This function should only be called when there's an encounter about to be revealed
		return

	theAudioManager.play_sfx_from_path(["reveal"], _current_encounter)
	if _current_encounter.get_property("peril", 0):
		peril_hero_id = target_id
	_current_encounter.execute_scripts(_current_encounter, "reveal") 
#	_current_encounter.execute_scripts(_current_encounter, "post_reveal") 

func is_client_aligned(a, b):
	if !a or !b:
		return false
	if a["counter"] != b["counter"]:
		return false
	if a["status"] != b["status"]:
		return false
	return true
	
func is_catching_up(a, b):
	if !a:
		return true
	if !b:
		return false
	if a["counter"] < b["counter"]:
		return true
	if a["counter"] > b["counter"]:
		return false
	
	#counter is equal
	if a["status"] < b["status"]:
		return true
	return false

var _last_clients_aligned_dbg_msg = ""	
func client_aligned_or_catching_up():
	var my_id = cfc.get_network_unique_id()

	var result =  {
		"result": true,
		"catching_up": false
	}
	
	if !_clients_current_activation:
		return result
#	if _clients_current_activation.size() != network_players.size():
#		return false
	var expected_status ={
		"counter": 0,
		"status": -1
	}	
	for client_id in _clients_current_activation:
		var data = _clients_current_activation[client_id]
		if is_catching_up(expected_status, data):
			expected_status = data

	var all_aligned = true
	if _clients_current_activation.size() != network_players.size():
		all_aligned = false		
	else:
		for client_id in _clients_current_activation:
			var data = _clients_current_activation[client_id]
			if !is_client_aligned(expected_status, data):
				all_aligned = false

	if all_aligned:
		return result
	
	result["catching_up"] = true
	var my_data = _clients_current_activation.get(my_id, {})
	#if I'm catching up, allow to run

	if is_catching_up(my_data, expected_status):
		return result

	var msg = "clients are not aligned, can't proceed in activation/encounter: " + to_json(_clients_current_activation)
	if msg != _last_clients_aligned_dbg_msg:
		_last_clients_aligned_dbg_msg = msg
		display_debug(msg) 

	return false
	
remotesync func set_client_status(type, guid, value):
	var client_id = cfc.get_rpc_sender_id()
	var status_str = ""

	
	match type:
		"activation":
			status_str = EnemyAttackStatusStr[value]
		"encounter":
			 status_str = EncounterStatusStr[value]

	var renew = false
	var existing_data = _clients_current_activation.get(client_id, {})
	if !existing_data:
		renew = true
	else:
		if existing_data["type"]!= type or existing_data["guid"]!= guid or existing_data["status"] > value:
			renew = true
	
	if renew:
		if !_clients_activation_counter.has(client_id):
			 _clients_activation_counter[client_id] = 0
		_clients_activation_counter[client_id]+= 1
						
		_clients_current_activation[client_id] = {
			"type" : type,
			"guid" : guid,
			"status" : value,
			"status_str": status_str,
			"counter" : _clients_activation_counter[client_id]
		}
	else:
		_clients_current_activation[client_id]["status"] = value
		_clients_current_activation[client_id]["status_str"] = status_str	
	
#remotesync func remove_client_status():
#	var client_id = cfc.get_rpc_sender_id() 
#	_clients_current_activation.erase(client_id)	

#attempt to pace encounters in order to avoid race conditions
func can_proceed_encounter(delta:float)-> bool:
	return can_proceed_activation(delta)


func can_proceed_activation(delta:float)-> bool:	
	#not sure if this section is needed but for now it doesn't hurt
	if _priority_scripts or _current_priority_script:
		return false
		
	if gui_activity_ongoing():
		return false
	
	var aligned =  client_aligned_or_catching_up()
	if !aligned:
		if not self._clients_desync_start_time:
			_clients_desync_start_time = Time.get_ticks_msec()
		if Time.get_ticks_msec() - self._clients_desync_start_time > (CFConst.DESYNC_TIMEOUT * network_players.size() * 1000):
			#The recovery that used to start here (save_round + init_desync_recover)
			#never really worked: report the misalignment loudly instead, and keep waiting
			self._clients_desync_start_time = 0
			cfc.LOG("{desync} clients still not aligned after " + str(CFConst.DESYNC_TIMEOUT * network_players.size()) \
					+ "s in can_proceed_activation: " + to_json(_clients_current_activation), true)
		return false

	self._clients_desync_start_time = 0

	if typeof(aligned) == TYPE_DICTIONARY:
		var catching_up = aligned.get("catching_up", false)
		if catching_up:
			var can_proceed = theStack.is_idle(1)
			if can_proceed:
				_catch_up_timer = 0
				return true
			
			#give the stack a few ticks to align itself
			_catch_up_timer += delta
			if _catch_up_timer >= 2.0:
				#waited long enough, we return a more permissive version of is_idle
				_catch_up_timer = 0
				return theStack.is_idle(0)
			return false

	return theStack.is_idle()

func count_all_facedown_encounters():
	var total = 0
	for i in self.get_team_size():
		var hero_id = i+1
		var facedown_pile = get_facedown_encounters_pile(hero_id)
		total+= facedown_pile.get_card_count()
	return total

func cancel_current_encounter():
	if !_current_encounter:
		return false
	_current_encounter.move_to(cfc.NMAP["discard_villain"])
	current_encounter_finished()	

var _local_encounter_uid = 0
var _last_encounter_dbg_msg = ""		
#TODO need something much more advanced here, per player, etc...
var _last_flow_encounter_msg = ""
func reveal_encounter(delta:float):
	var target_id = _villain_current_hero_target
	

	if immediate_encounters:
		for immediate_encounter_data in immediate_encounters:
			var immediate_encounter = immediate_encounter_data["encounter"]
			match immediate_encounter.state:
				Card.CardState.DROPPING_TO_BOARD,\
						Card.CardState.MOVING_TO_CONTAINER:
					return
	
	if immediate_encounters:
		var next = immediate_encounters.back()
		if !_current_encounter:
			_current_encounter = next["encounter"]
		if _current_encounter == next["encounter"]:
			#retrieve the correct target_id if _current_encounter is an immediate encounter
			target_id = next["target_id"]

	if !_current_encounter:
		var faceup_encounters:Pile = get_revealed_encounters_pile(target_id)
		_current_encounter = faceup_encounters.get_top_card()
		
	if !_current_encounter:
		var facedown_encounters:Pile = get_facedown_encounters_pile(target_id)
		_current_encounter = facedown_encounters.get_bottom_card()

	
	var current_encounter_str = "[empty]"
	if _current_encounter:
		current_encounter_str = _current_encounter.canonical_name
		var msg = "current_encounter: " + current_encounter_str + ". Status:" + EncounterStatusStr[_current_encounter.encounter_status]
		if msg != _last_encounter_dbg_msg:
			_last_encounter_dbg_msg = msg
			display_debug(msg)
	
	if !_current_encounter:
		#We've done a full cycle of available encounters, 
		#but we keep rotating on players in order until all encounters are gone
		#(some new encounters might have been received after surge, etc...)
		var remaining_encounters = count_all_facedown_encounters()
		if remaining_encounters:
			villain_next_target()
			return
		else:
			display_debug("didn't get any encounter from the facedown pile of " + str(target_id) +", we're done here")
			all_encounters_finished()
		return

	match _current_encounter.state:
		Card.CardState.DROPPING_TO_BOARD,\
				Card.CardState.MOVING_TO_CONTAINER:
			return

	if !can_proceed_encounter(delta):
		return

	#a new encounter waits for the scripts already in the inbox (see GlobalScriptStack)
	if _current_encounter.encounter_status == EncounterStatus.NONE and theStack.has_local_inbox_entries():
		return
	
	var flow_msg = _current_encounter.canonical_name + " " + EncounterStatusStr[_current_encounter.encounter_status] \
			+ (" (immediate)" if immediate_encounters else "")
	if flow_msg != _last_flow_encounter_msg:
		_last_flow_encounter_msg = flow_msg
		if _current_encounter.encounter_status == EncounterStatus.NONE:
			check_flow_start("immediate_encounter" if immediate_encounters else "encounter", _current_encounter.canonical_name)
		theStack.log_flow("encounter", flow_msg)

	var guid = guidMaster.get_guid(_current_encounter)
	cfc._rpc(self,"set_client_status", "encounter", guid, _current_encounter.encounter_status)
	#an encounter is available, proceed
	match _current_encounter.encounter_status:
		EncounterStatus.NONE:
			scripting_bus.emit_signal_on_stack("would_reveal", _current_encounter)	
			_current_encounter.encounter_status = EncounterStatus.BEFORE_REVEAL
			return
		EncounterStatus.BEFORE_REVEAL:
			var pile = get_revealed_encounters_pile(target_id)
			_current_encounter.set_is_faceup(true,false)
			_current_encounter.move_to(pile)
			
			#if a unique card with the same name already exists,
			#we cancel the reveal and deal a new encounter, per 1.7 rules
			if cfc.NMAP.board.unique_card_in_play(_current_encounter):
				_current_encounter.hint("Unique!", Color8(200,50,50))
				cancel_current_encounter()
				deal_one_encounter_to(target_id)
				return
				
			scripting_bus.emit_signal_on_stack("about_to_reveal", _current_encounter)	
			_current_encounter.encounter_status = EncounterStatus.ABOUT_TO_REVEAL
			return
		EncounterStatus.ABOUT_TO_REVEAL:
			var reveal_script  = {
				"name": "reveal_encounter",
			}
			var reveal_task = ScriptTask.new(_current_encounter, reveal_script, _current_encounter, {})	
			var task_event = SimplifiedStackScript.new(reveal_task)
			task_event.add_log("created in GameData: EncounterStatus.ABOUT_TO_REVEAL")
			theStack.add_script(task_event)
			_current_encounter.encounter_status = EncounterStatus.PENDING_REVEAL_INTERRUPT
			return
					
		EncounterStatus.OK_TO_EXECUTE:
			var pile = get_revealed_encounters_pile(target_id)
			if !pile.has_card(_current_encounter):
				#there is a somewhat valid use case here with some encounters that are moved (as part of their script) as soon as they come into play
				# (e.g. obligations). Depending on Network conditions, the "move" script might have been sent through
				#the wire already, and in that case we skip this step
				#this prevents bugs such as an obligation resolving then coming back from the discard to the encounters reveal pile
				display_debug("encounter: " + _current_encounter.canonical_name + "is not in " + pile.name + ". Assuming it has moved already")
				_current_encounter.encounter_status = EncounterStatus.PENDING_COMPLETE
				return
			
			#lock the encounter's controller to its current controller, so
			#that scripts that target based on same controller still trigger until the end
			_current_encounter.lock_controller_hero_id()
					
			var grid: BoardPlacementGrid = get_encounter_target_grid(_current_encounter)
			#a card in play can interrupt or respond to a minion engaging
			#(Target Spotter): the engagement is its own stack event
			if grid and engage_minion_needs_stack(_current_encounter, grid.name):
				#status first: encounter_engaged only acts in PENDING_ENGAGE
				display_debug("encounter: " + _current_encounter.canonical_name + " moving to PENDING_ENGAGE. Target_id " + str(target_id))
				_current_encounter.encounter_status = EncounterStatus.PENDING_ENGAGE
				add_engage_minion_to_stack(_current_encounter, grid.name)
				return
			var slot: BoardPlacementSlot = grid.find_available_slot()
			if slot:
				_current_encounter.move_to(cfc.NMAP.board, -1, slot)
				_current_encounter.execute_scripts(_current_encounter, "post_reveal") 
				display_debug("encounter: " + _current_encounter.canonical_name + " moving to PENDING_COMPLETE. Target_id " + str(target_id))
				_current_encounter.encounter_status = EncounterStatus.PENDING_COMPLETE
			else:
				push_error("encounter ERROR: Missing target grid in reval_encounters")
		EncounterStatus.PENDING_ENGAGE:
			#waiting for the engage_minion stack event (encounter_engaged)
			return
		EncounterStatus.ENGAGED:
			#the engagement may have been prevented (the minion is still in
			#the revealed encounters pile, or was engaged elsewhere by the
			#interrupt): post_reveal only for a minion that made it to the board
			if _current_encounter.get_parent() == cfc.NMAP.board:
				_current_encounter.execute_scripts(_current_encounter, "post_reveal") 
			display_debug("encounter: " + _current_encounter.canonical_name + " moving to PENDING_COMPLETE. Target_id " + str(target_id))
			_current_encounter.encounter_status = EncounterStatus.PENDING_COMPLETE	
		EncounterStatus.PENDING_COMPLETE:
			#there has to be a better way.... wait for a signal somehow ?
			if cfc.get_modal_menu():
				return
			display_debug("encounter: " + _current_encounter.canonical_name + " moving to ENCOUNTER_COMPLETE. Target_id " + str(target_id))
			_current_encounter.encounter_status = EncounterStatus.ENCOUNTER_COMPLETE
			return
			
		EncounterStatus.ENCOUNTER_COMPLETE:
			scripting_bus.emit_signal_on_stack("encounter_complete", _current_encounter, {})		
			var target_pile = get_encounter_target_pile(_current_encounter)		
			if encounter_needs_to_be_discarded(_current_encounter):
				display_debug("encounter: " + _current_encounter.canonical_name + " moving to pile. Target_id " + str(target_id))
				_current_encounter.move_to(target_pile)
				_current_encounter.encounter_status = EncounterStatus.ENCOUNTER_POST_COMPLETE
			else:
				display_debug("encounter: not moving : " + _current_encounter.canonical_name + ". Finishing it already. Target_id " + str(target_id))
				current_encounter_finished()
		EncounterStatus.ENCOUNTER_POST_COMPLETE:
			if !encounter_needs_to_be_discarded(_current_encounter):
				display_debug("encounter:" + _current_encounter.canonical_name + "is in its target pile. Calling for end of encounter. Target_id " + str(target_id))
				current_encounter_finished()
			return 
	return

func encounter_needs_to_be_discarded(encounter):
	var target_pile = get_encounter_target_pile(encounter)
	if !target_pile:
		return false
		
	if target_pile.has_card(encounter):
		return false
	
	#If the encounter is faceup either on the board or in a an encounter revealed piles, it needs to be discarded
	if encounter.is_faceup:
		var parent = encounter.get_parent()
		if !parent:
			var _error = null
			return true
		if parent == cfc.NMAP.board:
			return true
		if parent.name.to_lower().begins_with("encounters_reveal"):
			return true
	
	return false
	


func encounter_revealed():
	if !_current_encounter:
		display_debug("encounter_revealed: I'm being told to move to OK_TO_EXECUTE but there is no encounter")
		return
	if _current_encounter.encounter_status !=EncounterStatus.PENDING_REVEAL_INTERRUPT:
		display_debug("encounter_revealed: I'm being told to move to OK_TO_EXECUTE but I'm not at PENDING_REVEAL_INTERRUPT")
		return
	display_debug("encounter_revealed: going from PENDING_REVEAL_INTERRUPT to OK_TO_EXECUTE")

	_current_encounter.encounter_status = EncounterStatus.OK_TO_EXECUTE
	return

#the revealed minion's engage_minion was executed or prevented
func encounter_engaged(stack_event):
	if !_current_encounter:
		return
	if _current_encounter.encounter_status != EncounterStatus.PENDING_ENGAGE:
		return
	var task = stack_event.get_tasks()[0] if stack_event.get_tasks() else null
	if !task or !(_current_encounter in task.subjects):
		return
	display_debug("encounter_engaged: going from PENDING_ENGAGE to ENGAGED")
	_current_encounter.encounter_status = EncounterStatus.ENGAGED

#A minion engaging a player is a stack event (engage_minion, interruptible
#and respondable like any task: "interrupt_engage_minion") only when a card
#in play has an interrupt or response for it (Target Spotter). Otherwise the
#minion is moved right away as before: no stack event, no pause (same idea as
#boost_card_revealed). Only plain minions: a card put into play facedown as
#a minion (Ultron drone) keeps its direct move
func engage_minion_needs_stack(card, grid_name:String) -> bool:
	if !is_instance_valid(card):
		return false
	if !grid_name.begins_with("enemies"):
		return false
	if card.get_property("type_code", "") != "minion":
		return false
	#already engaged with that player
	if card.get_parent() == cfc.NMAP.board and card.get_grid_name() == grid_name:
		return false
	if scripting_bus.get_signal_registered("engage_minion") != WCScriptingBus.SignalLevel.INTERRUPT:
		return false
	#every card registers its triggers wherever it is (deck, hand...): only a
	#card in play can interrupt the engagement (Target Spotter). Else a
	#Target Spotter still in the deck turned each engagement into a stack
	#event, resolved after the rest of the script that put the minion into
	#play (Hunted stunned the minion while it was still in the encounter deck)
	for listener in scripting_bus.registered_interrupt_signals.get("engage_minion", {}):
		if is_instance_valid(listener) and listener.get_parent() == cfc.NMAP.board:
			return true
	return false

#true if a card in play has an interrupt or response for this task
#(CFConst.OPTIONAL_STACK_TASKS: tuck_card_under_me for Silk Sense Overload)
func task_has_interrupt_in_play(task_name:String) -> bool:
	if scripting_bus.get_signal_registered(task_name) != WCScriptingBus.SignalLevel.INTERRUPT:
		return false
	for listener in scripting_bus.registered_interrupt_signals.get(task_name, {}):
		if is_instance_valid(listener) and listener.get_parent() == cfc.NMAP.board:
			return true
	return false

#engage_minion moves the card to grid_name when the stack executes it
func add_engage_minion_to_stack(card, grid_name:String, owner = null, tags = []):
	if !owner:
		owner = card
	#tags can also be an if/then/else dictionary (see add_tags_to_tags)
	tags = tags.duplicate(true) if typeof(tags) in [TYPE_ARRAY, TYPE_DICTIONARY] else []
	var hero_id = get_grid_controller_hero_id(grid_name)
	var definition = {
		"name": "engage_minion",
		"grid_name": grid_name,
		"target_hero_id": hero_id,
		"tags": tags,
	}
	var details = {
		"target_identity": get_identity_card(hero_id),
		"target_hero_id": hero_id,
	}
	var task = ScriptTask.new(owner, definition, card, details)
	task.set_subjects([card])
	var stack_event = SimplifiedStackScript.new(task)
	stack_event.add_log("engage_minion: " + card.canonical_name + " to " + grid_name)
	theStack.add_script(stack_event)

#TODO need to move this to some configuration driven logic
func get_encounter_target_grid (encounter) -> BoardPlacementGrid:
	var typecode = encounter.properties.get("type_code", "")
	var grid_name = CFConst.TYPECODE_TO_GRID.get(typecode, "villain_misc")
	
	match grid_name:
		"villain_misc":
			pass
		"schemes":
			pass
		_:
			grid_name = grid_name + str(encounter.get_controller_hero_id())
	
	var grid: BoardPlacementGrid = cfc.NMAP.board.get_grid(grid_name)
	
	return grid	
	
func get_encounter_target_pile (encounter):
	var typecode = encounter.properties.get("type_code", "")
	var pile_name = CFConst.TYPECODE_TO_PILE.get(typecode, "")
	
	if !pile_name:
		return null

	return cfc.NMAP.get(pile_name, null)

#what happens when events get prevented
func _stack_event_deleted(event):
	match event.get_first_task_name():
		"enemy_would_attack", "enemy_initiates_attack":
			activation_prevented()
		"enemy_would_scheme", "enemy_initiates_scheme":
			activation_prevented()		
#		"enemy_attack":
#			defenders_chosen()
		"reveal_encounter":	
			encounter_revealed()				
		"engage_minion":
			encounter_engaged(event)

var _active_main_scheme = null
func set_active_main_scheme(new_scheme):
	_active_main_scheme = new_scheme

func set_active_villain(new_villain):
	cfc.NMAP.board.set_active_villain(new_villain)
	
func get_active_villain() -> Card:
	return get_villain()

func get_villain() -> Card :
	return cfc.NMAP.board.get_villain_card()

func get_villains() :
	var result :=[] 
	
	 #we ensure first subject is the active villain
	var active_villain = get_villain()
	if active_villain:
		result.append(active_villain)

	var cards:Array = cfc.NMAP.board.get_grid("villain").get_all_cards()
	for card in cards:
		if !card in result:
			if card.is_card_type("villain"):
				result.append(card)
	return result	

	

func get_main_scheme() -> Card :
	return find_main_scheme()
	
func find_main_scheme() : 
	var schemes = get_main_schemes()
	if !schemes:
		return null
	if schemes.size() == 1:
		return schemes[0]
	
	#one main scheme per player (Protection Racket): the scheme of the player
	#currently targeted by the villain. Callers that know which card asks
	#should use get_main_schemes_for(card) instead
	if is_main_scheme_per_player():
		var target_scheme = get_hero_main_scheme(get_current_activity_hero_target())
		if target_scheme:
			return target_scheme
		return schemes[0]

	#multiple schemes. We return the scheme associated to the current villain if possible
	var active_villain = get_active_villain()
	for card in schemes:
		var associated_villain = card.get_associated_villain()
		if associated_villain == active_villain:
			return card
	#fallback, return the first scheme		
	return schemes[0]

func get_main_schemes() :
	return find_main_schemes()

#TODO some caching ?		
func find_main_schemes() :
	var result = []
	var schemes_grid = cfc.NMAP.board.get_grid("schemes")
	if !schemes_grid:
		var _error =1
		return result
			
	var cards:Array = schemes_grid.get_all_cards()

	#active main scheme goes first in all cases,
	#to ensure that subjects[0] prioritize it 
	if _active_main_scheme and 	(_active_main_scheme in cards):
		result.append(_active_main_scheme)
	
	for card in cards:
		if card in result:
			continue
		if "main_scheme" == card.properties.get("type_code", "false"):
			result.append(card)

	#one main scheme per player (Protection Racket): in each player's area
	if is_main_scheme_per_player():
		for hero_id in team.keys():
			var scheme = get_hero_main_scheme(hero_id)
			if scheme and !(scheme in result):
				result.append(scheme)
	return result	

#Scenarios where each player has their own main scheme, in their play area
#(Protection Racket, scenario setting "main_scheme_per_player")
func is_main_scheme_per_player() -> bool:
	if !scenario:
		return false
	return scenario.get_setting("main_scheme_per_player", false)

#the main scheme in a player's play area (misc_encounter grid)
func get_hero_main_scheme(hero_id):
	if !hero_id:
		return null
	if !cfc.NMAP.has("board") or !is_instance_valid(cfc.NMAP.board):
		return null
	var grid = cfc.NMAP.board.get_grid("misc_encounter" + str(hero_id))
	if !grid:
		return null
	for card in grid.get_all_cards():
		if "main_scheme" == card.properties.get("type_code", "false"):
			return card
	return null

#"the main scheme", from the point of view of a card.
#Usually one scheme. With one main scheme per player:
# - a card in a player's play area (identity, allies, upgrades, engaged
#   minions, attachments, a treachery that player reveals, events that
#   player plays) refers to the main scheme in that play area
# - a card in no play area (villain, side schemes, environments) refers
#   to all main schemes
func get_main_schemes_for(card) -> Array:
	if !is_main_scheme_per_player():
		var main_scheme = find_main_scheme()
		return [main_scheme] if main_scheme else []
	var hero_id = 0
	if card and is_instance_valid(card):
		hero_id = card.get_controller_hero_id()
	if hero_id > 0:
		var scheme = get_hero_main_scheme(hero_id)
		if scheme:
			return [scheme]
	return find_main_schemes()
	
func get_minions_engaged_with_hero(hero_id:int):
	var results = []
	var minionsGrid:BoardPlacementGrid = get_enemies_grid(hero_id)
	if minionsGrid:
		for card in minionsGrid.get_all_cards():
			if card.get_property("type_code", "") == "minion":
				results.append(card)
	return results
	
func get_identity_card(owner_id) -> Card:
	if !cfc.NMAP.has("board"):
		return null
	var board:Board = cfc.NMAP.board

	if !board.heroZones.has(owner_id):
		return null
	
	var heroZone:WCHeroZone = board.heroZones[owner_id]
	return heroZone.get_identity_card()	

#Returns Hero currently being targeted by the villain and his minions	
func get_current_target_hero() -> Card:
	return get_identity_card(_villain_current_hero_target)

#finishes/cancel the current boost activation
func terminate_current_boost(activity_script = null):
	if !activity_script:
		activity_script = self.get_latest_activity_script()
	
	var script_definition = activity_script.script_definition
	script_definition.erase("current_boost_card")
	script_definition.erase("current_boost_step")
	#prevent "boost_icons" only applies to the boost card it interrupted
	script_definition.erase("cancel_current_boost_icons")
	script_definition.erase("cancel_current_boost_ability")
	

#Adds a "group_defenders" tag to all cards that can block an attack
func compute_potential_defenders(hero_id, attacker):		
	var board:Board = cfc.NMAP.board
	var defenders = []
	var script = self.get_latest_activity_script()

	#clear old stuff
	for node in cfc.get_tree().get_nodes_in_group("group_defenders"):
		node.remove_from_group("group_defenders")

	if attacker.get_property("cannot_be_blocked", 0, true):
		return []

	var pre_determined_defender = null
	if script.subjects:
		pre_determined_defender = script.subjects[0]
	elif script.script_definition.has("chosen_defender"):
		pre_determined_defender = script.get_property("chosen_defender")
	
	var all_cards = []
	if pre_determined_defender:
		all_cards = [pre_determined_defender]
	else:
		all_cards = board.get_all_cards()
		
	for c in all_cards:
		if c.can_defend(): #hero_id):
			defenders.append(c)

	#"other_characters_cannot_defend" (Taunt: "Other characters cannot defend
	#against this attack"): only the attacked player's identity
	if script and script.has_tag("other_characters_cannot_defend"):
		var identity = get_identity_card(hero_id)
		defenders = [identity] if identity in defenders else []

	var modifiers = attacker.retrieve_scripts("modifiers")
	var defense_selection_modifier = modifiers.get("defense_selection", "")
	match defense_selection_modifier:
		"my_allies_if_able":
			var found_ally = false
			var to_erase = []
			for c in defenders:
				if c.get_property("type_code") == "ally" and c.get_controller_hero_id() == hero_id:
					found_ally = true
				else:
					to_erase.append(c)
			if found_ally:
				for c in to_erase:
					defenders.erase(c)
		_:
			pass

	for c in defenders:
		c.add_to_group("group_defenders")
		

func character_died(card:Card, script = null):
	var character_died_definition = {
		"name": "character_died",
	}
	var trigger_details = {
		"source" : script.trigger_details.get("source", ""),
		"tags": script.get_property("tags", [])
	}
	
	var character_died_script:ScriptTask = ScriptTask.new(card, character_died_definition, card, trigger_details)
	character_died_script.set_subjects(card)
	
	var task_event = SimplifiedStackScript.new(character_died_script)
	theStack.add_script(task_event)

#cause: why (GameLog.CAUSES), for the end of game summary; cause_card: the
#card whose effect ended the game, if any
func defeat(cause := "", cause_card = null):
	#the test suite records the defeat and the game goes on: the encounter
	#being resolved must finish (see erase_pending_scripts)
	erase_pending_scripts(testSuite != null)

	game_log.end_game("defeat", cause, cause_card)
	#a test's campaign too (in memory): end_campaign checks it
	_campaign_game_ended("defeat")
	if testSuite:
		_game_over = "testsuite_defeat"
		get_first_player().tokens.mod_token("defeat",1)
		return
	
	_game_over = "defeat"
	var announce_settings = {
		"text": "Defeat Defeat",
		"top_color": Color8(25,20,20,255),
		"bottom_color": Color8(18,18,18,255)
	}
	theAnnouncer.simple_announce(announce_settings, true)	

func victory(cause := "", cause_card = null):
	erase_pending_scripts(testSuite != null)
	
	game_log.end_game("victory", cause, cause_card)
	#a test's campaign too (in memory): end_campaign checks it
	_campaign_game_ended("victory")
	if testSuite:
		_game_over = "testsuite_victory"
		get_first_player().tokens.mod_token("victory",1)
		return
	
	_game_over = "victory"
	var announce_settings = {
		"text": "Victory Victory",
		"top_color": Color8(50,50,200, 255),
		"bottom_color": Color8(200,50,50,255),
		"accent_color": Color8(212,175,55,255)
	}

	var meta_colors = get_hero_meta_colors(get_current_local_hero_id())
	if meta_colors and typeof(meta_colors) == TYPE_ARRAY and meta_colors.size() >=2:
		announce_settings["top_color"] = meta_colors[0]
		announce_settings["bottom_color"] = meta_colors[1]		
	theAnnouncer.simple_announce(announce_settings, true )

#what the last campaign game's end changed in its campaign (lines, bbcode)
var last_campaign_changes := []

#a game of the campaign ended: its Victory or Defeat steps read the board as
#the game left it, then the campaign moves on (CampaignSteps.game_ended).
#Once per game: the campaign option is cleared
func _campaign_game_ended(result: String):
	if !is_campaign_game() or scenario.get_scenario_option("campaign_ended"):
		return
	var info = scenario.get_scenario_option("campaign")
	var node_id = str(info.get("node", ""))
	var pending = scenario.get_scenario_option("campaign_pending")
	var before = campaign.to_dict().duplicate(true)
	CampaignStepsScript.game_ended(campaign, node_id, result, game_log.get_file_name().get_file(), pending if typeof(pending) == TYPE_ARRAY else [])
	#what the game changed, for the end of game screen (GameOver)
	last_campaign_changes = CampaignStepsScript.describe_changes(before, campaign)
	scenario.set_scenario_option("campaign_ended", result)
	#every peer ran the steps on the same board; the host's result is the one
	share_campaign()

#a game of the running campaign, still going or just finished. A campaign
#game continued from the main menu loads its campaign
func is_campaign_game() -> bool:
	if !scenario:
		return false
	var info = scenario.get_scenario_option("campaign")
	if typeof(info) != TYPE_DICTIONARY or !info:
		return false
	#a test's campaign is given by the test, never read from the saves. A
	#multiplayer client's is the host's (receive_campaign)
	if !campaign and !testSuite and cfc.is_game_master():
		campaign = CampaignStateScript.load_for(int(max(1, network_players.size())))
	return campaign != null and str(info.get("id", "")) == campaign.campaign_id

#
# Multiplayer campaigns: the host owns the campaign (the only one to save
# it). The clients get a copy of it, whole, before each game and after each
# change: every peer runs the game's setup (campaign cards, log values),
# and the campaign screen shows it to everyone.
#

signal campaign_received()

#host: the campaign as it is now, to every client (no campaign: none)
func share_campaign():
	if !is_multiplayer_game or !cfc.is_game_master():
		return
	cfc._rpc(self, "receive_campaign", campaign.to_dict() if campaign else {})

#remotesync, not remote: NetworkManager calls a large (compressed) rpc on
#the sender too, which a "remote" method refuses with an error
remotesync func receive_campaign(data: Dictionary):
	if cfc.is_game_master():
		return
	campaign = CampaignStateScript.from_dict(WCUtils.replace_real_to_int(data)) if data else null
	if campaign:
		campaign.in_memory = true
	emit_signal("campaign_received")

#host: everyone to a campaign screen (scene path), leaving the game if one
#is on. The network stays: the campaign goes on with the same players
func campaign_change_scene(scene_path: String):
	if !cfc.is_game_master():
		return
	share_campaign()
	cfc._rpc(self, "campaign_scene_changed", scene_path)

remotesync func campaign_scene_changed(scene_path: String):
	if cfc.NMAP.has("board") and is_instance_valid(cfc.NMAP.board):
		cfc.NMAP.board._close_game(scene_path)
	else:
		get_tree().change_scene(scene_path)

#the player (1 indexed, as in the lobby) this peer is
func get_my_player_id() -> int:
	var me = network_players.get(cfc.get_network_unique_id())
	return me.get_id() if me else 1

func get_hero_meta_colors(hero_index):
	var hero_deck_data = get_team_member(hero_index)["hero_data"]
	var hero_card_data = cfc.get_card_by_id(hero_deck_data.get_hero_id())	
	if !hero_card_data:
		return []
	
	var meta_colors = hero_card_data.get("meta", {}).get("colors", [])
	return meta_colors
	
	
func first_player_hero_id():
	return _first_player_hero_id

func get_first_player():
	return self.get_identity_card(first_player_hero_id())

func next_first_player():
	var previous = _first_player_hero_id
	_first_player_hero_id += 1
	if _first_player_hero_id > get_team_size():
		_first_player_hero_id = 1
	if _first_player_hero_id!= previous:
		emit_signal("first_player_changed", {"before": previous, "after": _first_player_hero_id})

func get_currently_acting_identity():
	var id = get_currently_acting_identity_id()
	return self.get_identity_card(id)
	
func get_currently_acting_identity_id():
	return _currently_acting_hero_id

func set_current_acting_identity(new_id):
	#id=0/null is the villain. It can never be the current acting player
	if !new_id:
		return
		
	if typeof(new_id) == TYPE_OBJECT:
		new_id = new_id.get_controller_hero_id()
			
	_currently_acting_hero_id = new_id

func get_ordered_hero_id(i):
	var hero_id = first_player_hero_id() + i
	if hero_id > get_team_size():
		hero_id = hero_id - get_team_size()
	return hero_id

var _ready_for_next_sequence = true
#number of villain sequence steps this client started in this game. Sent to the other
#clients with the run mode (GlobalScriptStack.update_local_client_status):
#all clients run the same steps in the same order, so a client with a higher
#count has already started the step this client is about to start
var sequence_steps_started:int = 0
#the sequence step whose execute_scripts is still running, for the F9 dump
var _sequence_step_waiting = ""
func get_sequence_scripts(include_low_priority = false):
	if include_low_priority:
		return scripted_play_sequence + scripted_play_sequence_low_priority
		
	return scripted_play_sequence

#why the next sequence step is not starting, "" if it would start (F9 dump)
func get_sequence_wait_reason() -> String:
	if !scripted_play_sequence and !scripted_play_sequence_low_priority:
		return "no sequence"
	if theAnnouncer.get_blocking_announce():
		return "blocking announce"
	if _game_over:
		return "game over: " + str(_game_over)
	if !_ready_for_next_sequence:
		return "previous step still running: " + _sequence_step_waiting
	if theStack.has_local_inbox_entries():
		return "inbox not empty"
	if !_priority_scripts.empty():
		return "priority scripts pending"
	if is_priority_script_waiting():
		return "priority script waiting for a decision"
	if is_targeting_ongoing():
		return "targeting"
	#step 4d: the 0.2 s targeting timer only guards clicks (attempt_to_play),
	#it no longer delays game flow
	var next_play_event = scripted_play_sequence.front() if scripted_play_sequence else scripted_play_sequence_low_priority.front()
	if !scripted_play_sequence:
		if immediate_encounters:
			return "immediate encounters"
		if attackers:
			return "attackers"
		if !theStack.is_idle():
			return "stack not idle"
	if next_play_event["is_villain"]:
		if !theStack.is_phasecontainer_allowed_to_next_step(true):
			return "villain sequence: phase container not allowed to next step"
	elif !theStack.is_player_allowed_to_click():
		return "player sequence: player not allowed to click"
	return ""

#a queued sequence step refuses player clicks (CardTemplate.attempt_to_play):
#it is about to run automated actions. Not a villain step waiting for the
#phase container while the stack has events: it can't start before the stack
#resolves, and the stack may be waiting for that very click (an interrupt
#window: The Raft after Rhino left play, killed by Vibranium Suit's Special
#whose "do_discard_opt" step was queued: soft lock)
func sequence_blocks_player_clicks() -> bool:
	if !scripted_play_sequence:
		return false
	if !theStack.stack.empty() \
			and get_sequence_wait_reason() == "villain sequence: phase container not allowed to next step":
		return false
	#the stack waits for an interrupt decision: only the interrupting cards
	#can be clicked (GlobalScriptStack.is_player_allowed_to_click), and the
	#sequence comes after it. Moon Knight's sequence (queued while Target
	#Spotter could interrupt the engagement of its minion) refused the click
	#on Target Spotter: soft lock
	if !theStack.stack.empty() and theStack.run_mode == theStack.RUN_MODE.PENDING_USER_INTERACTION:
		return false
	return true

func sequence_queue_is_ready():
	if !scripted_play_sequence and !scripted_play_sequence_low_priority:
		return false

	if !_ready_for_next_sequence:
		return false

	#the next step waits for the scripts already in the inbox, like a new
	#attack or encounter does (see GlobalScriptStack)
	if theStack.has_local_inbox_entries():
		return false

	#scripts set aside because they could not run when triggered came
	#first: they run before the next step (they live in the inbox once
	#priority scripts move there)
	if !_priority_scripts.empty() or is_priority_script_waiting():
		return false
		
	if is_targeting_ongoing():
		return false
	
		
	var next_play_event = null

	var result = null
	if scripted_play_sequence:
		next_play_event = scripted_play_sequence.front()
		result = scripted_play_sequence
	else:
		next_play_event = scripted_play_sequence_low_priority.front() 
		result = scripted_play_sequence_low_priority
		
		if immediate_encounters:
			return false
		if attackers:
			return false
		if !theStack.is_idle():
			return false
		var _tmp = 1
	
	if next_play_event["is_villain"]:
		if !gameData.theStack.is_phasecontainer_allowed_to_next_step(true):
			return false		
	else:	
		#we already sent a request and should be waiting for full resolution	
		if !gameData.theStack.is_player_allowed_to_click():
			return false		
	
	return result

func play_scripted_sequence():

	var ok_queue = sequence_queue_is_ready()
	if !ok_queue:
		return
		
	_ready_for_next_sequence = false
	#sequence_queue_is_ready() picks the high priority queue whenever it has something
	var is_high_priority = !scripted_play_sequence.empty()
	#only villain steps: every client starts them, through the same check
	if ok_queue.front()["is_villain"]:
		sequence_steps_started += 1
	check_flow_start("sequence" if is_high_priority else "sequence_low", str(ok_queue.front()["card"].canonical_name))
	var next_play_event = ok_queue.pop_front()
	theStack.log_flow("sequence" if is_high_priority else "sequence_low", \
			str(next_play_event["card"].canonical_name) + " " + str(next_play_event["trigger"]))

	var subject = next_play_event["card"]
	var trigger = next_play_event["trigger"]	
		
	var trigger_details = next_play_event["trigger_details"]
	trigger_details["additional_script_definition"] =  {
		"sequence_trigger": trigger,
		"is_sequence": true,
		"sequence_is_last": (scripted_play_sequence.empty())
	} 
	var func_return = subject.execute_scripts(subject, trigger, trigger_details)
	if func_return is GDScriptFunctionState: # Still working.
		#the next step waits for this one: say so, a step that never completes
		#blocks every later sequence (and the phase step) for good
		theStack.log_flow("sequence_waits", str(subject.canonical_name) + " " + str(trigger))
		_sequence_step_waiting = str(subject.canonical_name) + " " + str(trigger)
		func_return = yield(func_return, "completed")
		theStack.log_flow("sequence_done", _sequence_step_waiting)
		_sequence_step_waiting = ""
			
	_ready_for_next_sequence = true

#script requests some manual triggers of cards
func start_play_sequence(cards, trigger, script):
	if !cards:
		return
		
	var owner_hero_id = WCScriptingEngine.get_hero_id_from_script(script)
	var is_villain = false
	#an encounter card's sequence is a villain sequence even when its steps
	#run on player cards: it waits for the phase container, not for the
	#player to be allowed to click. Chain Lightning (revealed in the villain
	#phase, a step on each character you control) was queued as a player
	#sequence: it waited for the player turn, the reveal step waited for the
	#sequence, and the game was stuck
	var owner_is_encounter = is_instance_valid(script.owner) and script.owner.is_encounter()
	#the same for a player card's sequence started in the villain phase: the
	#player isn't allowed to click before the player turn, while the villain
	#phase step waits for the sequence. Vibranium Suit (its Special, used as
	#Black Panther's response to an attack, then "do_discard_opt" as a
	#sequence) stopped the game
	var in_villain_phase = phaseContainer and is_instance_valid(phaseContainer) \
			and phaseContainer.is_villain_phase()
	if cards[0].is_encounter() or owner_is_encounter or !owner_hero_id or in_villain_phase:
		if !owner_hero_id:
			owner_hero_id = self.get_current_activity_hero_target()
		is_villain = true
#	if !owner_hero_id in (self.get_my_heroes()):
#		return
	var low_priority = script.get_property("delay_until_no_activity", false)
	var count = 1
	if script.script_definition.has("count"):
		count = script.retrieve_integer_property("count")

	var trigger_identity_id = 0	
	var trigger_identity = script.get_property("trigger_identity", null)
	if trigger_identity:
		trigger_identity = script._local_find_subjects(0, CFInt.RunType.NORMAL, {"subject" : script.get_property("trigger_identity")})		
		if trigger_identity:
			trigger_identity = trigger_identity[0]
	if !trigger_identity:
		trigger_identity = script.owner.get_controller_hero_card()
	if trigger_identity:
		trigger_identity_id = trigger_identity.get_controller_hero_id()
	
	for i in count:
		for subject in cards:
			var target_queue = scripted_play_sequence
			if low_priority:
				target_queue = scripted_play_sequence_low_priority
			target_queue.append({
				"card" : subject,
				"trigger" : trigger,
				"is_villain": is_villain,
				"trigger_details": {
					"triggered_by_card": script.owner,
					"trigger_identity_id": trigger_identity_id
				}
			})

	
			

func hero_died(card:Card, script = null):
	#TODO dead heroes can't play
	dead_heroes.append(card.get_owner_hero_id())
	if (dead_heroes.size() == team.size()):
		defeat("heroes_defeated", card)
	else:
		#for now if one hero dies, we lose. Will see what I do about this later
		defeat("heroes_defeated", card)

func swap_villain(current_villain, next_villain_key, options = {}):

	var next_villain_data = cfc.get_card_by_id(next_villain_key)
	var previous_card = current_villain
	var new_card = null

	
	#if it's the same villain name, per the rules, it is considered to be the same character
	#we address this by doing a swap of their rather than changing the card
	if next_villain_data["shortname"] == current_villain.get_property("shortname"):
		new_card = current_villain
		previous_card = gameData.retrieve_from_side_or_instance(next_villain_key, 0)
		previous_card.load_from_card_id(new_card.canonical_id)		
		new_card.load_from_card_id(next_villain_key)
		var copy_damage = options.get("copy_damage", false)
		if !copy_damage:
			new_card.tokens.mod_token("damage", 0, true)
		#TODO Historically swapping villain meant triggering the "card_moved_to_board" and "self_moved_to_board"
		#signals. Is this required ? Not sure. Weird in particular since it happens before the reveal effect
		scripting_bus.emit_signal_on_stack(
			"card_moved_to_board",
			new_card,
			 {
				"destination": "board",
				"destination_grid": "",
				"source": "board",
				"tags": ["change_form"]
			}
		)
		new_card.execute_scripts(new_card, "self_moved_to_board")
		#TODO hack here otherwise it then refuses to die
		new_card._died_signal_sent = false
		var event = SignalStackScript.new("next_stage", new_card)
		play_sfx(event)
	else:	
		#hacky way to move the current card out of the way
		#while still leaving it on the board		
		if current_villain._placement_slot:
			current_villain._placement_slot.remove_occupying_card(current_villain)
		cfc.NMAP.board.set_active_villain(null)
		
		new_card = cfc.NMAP.board.load_villain(next_villain_key)

	var died = options.get("died", false)
	if died:
		var has_victory = previous_card.get_property("victory", null)		
		if has_victory != null:
			move_to_victory(previous_card)
		else:
			set_aside(previous_card) #todo remove from game
	else:
		scripting_bus.emit_signal_on_stack("villain_swapped", new_card, {})
		set_aside(previous_card)	
	var func_return = new_card.execute_scripts(new_card, "reveal")
	while func_return is GDScriptFunctionState && func_return.is_valid():
		func_return = func_return.resume()	
	
	var unique_conflict = cfc.NMAP.board.unique_card_in_play(new_card)
	if unique_conflict:
		unique_conflict.hint("Unique!", Color8(200,50,50))
		scripting_bus.emit_signal_on_stack("villain_unique_card_conflict", unique_conflict, {"controller_id": unique_conflict.get_controller_hero_id()})

	return {
		"previous": previous_card, 
		"new": new_card
	}
		
func move_to_next_villain(current_villain):
	cfc.add_ongoing_process(self, "move_to_next_villain")
	var ckey
	
	#check to see if we have an override in the rules on how to retrieve the next villain
	var sceng = theGameObserver._get_script_sceng("override_get_next_villain")
	if sceng:	
		var sceng_return = sceng.execute(CFInt.RunType.PRIME_ONLY)
		#if not sceng.all_tasks_completed:
		if sceng_return is GDScriptFunctionState && sceng_return.is_valid():				
			yield(sceng_return,"completed")	
		for potential_villain in sceng.all_subjects_so_far:
			if potential_villain.is_card_type("villain"):
				ckey = potential_villain.get_property("_code")	
		if !ckey:
			return null	
	else:
		ckey = get_next_villain_key(current_villain)
		if !ckey:
			return null

	var result = swap_villain(current_villain, ckey, {"died": true})
		
	cfc.remove_ongoing_process(self, "move_to_next_villain")
	return result		

#the card id of the villain stage that follows this one ("" if it is the
#last stage). Not for scenarios that override how the next villain is found
#(override_get_next_villain, see move_to_next_villain)
func get_next_villain_key(current_villain) -> String:
	if current_villain.get_property("next_villain_on_death", ""):
		return current_villain.get_property("next_villain_on_death", "").replace("#", "")
	var villains = scenario.get_villain_family(current_villain)
	for i in range (villains.size() - 1): #-1 here because we want to get the +1 if we find it
		if (villains[i]["Name"] == current_villain.get_property("Name", "")):
			return str(villains[i+1]["_code"])
	return ""

#a defeated villain stage followed by a stage of the same villain (same
#shortname): the same character goes on (swap_villain keeps the card), it
#does not leave play. Attachments, status cards, counters and non-damage
#tokens stay on it (Rules Reference, Villain). false when the next stage is
#a different villain, the last stage, or unknown (scenario override)
func villain_stage_continues(current_villain) -> bool:
	if theGameObserver._get_script_sceng("override_get_next_villain"):
		return false
	var next_key = get_next_villain_key(current_villain)
	if !next_key:
		return false
	var next_data = cfc.get_card_by_id(next_key)
	if !next_data:
		return false
	return next_data.get("shortname") == current_villain.get_property("shortname")

func villain_died(card:Card, script = null):
	var villain_died_data = move_to_next_villain(card)
	if !villain_died_data or !villain_died_data.get("new", null):
		victory("villain_defeated", card)
	else:
		scripting_bus.emit_signal_on_stack("enemy_died", villain_died_data["previous"], script.trigger_details)			
		var villain = 	get_villain()
		var texture_filename = villain.get_art_filename() if villain else ""
		var announce_settings = {
			"top_color": Color8(18,18,30,255),
			"bottom_color": Color8(18,18,30,255),
			"bg_color" : Color8(0,0,0,0),
			"scale": 0.6,
			"duration": 2,
			"animation_style": Announce.ANIMATION_STYLE.SPEED_OUT,			
			"top_text": "Next Stage",
			"top_texture_filename": texture_filename
		}
		theAnnouncer.simple_announce(announce_settings )			


	
#selects a hero for my interface (useful for multiplayer)
func select_current_playing_hero(hero_index):
	if (not can_i_play_this_hero(hero_index)):
		return
	var previous_hero_id = current_local_hero_id
	current_local_hero_id = hero_index
	scripting_bus.emit_signal("current_playing_hero_changed",  {"before": previous_hero_id,"after": current_local_hero_id })

func can_i_play_this_ability(card, trigger := "") -> int:
	var my_heroes = get_my_heroes()
	for hero_id in my_heroes:
		if can_hero_play_this_ability(hero_id, card, trigger):
			return hero_id
	return 0
	
#Action abilities ("manual"): players trigger them on the cards they
#control and on encounter cards, except the obligations of other players.
#Some encounter cards have a hero as controller here (a minion engaged with
#them...): that doesn't keep the other players from their actions
const ACTION_TRIGGERS := ["manual", "manual_override"]

func is_encounter_action_for_all(card, trigger) -> bool:
	if !(trigger in ACTION_TRIGGERS):
		return false
	if !card.has_method("is_encounter") or !card.is_encounter() or card.is_card_type("obligation"):
		return false
	return true

func can_hero_play_this_ability(hero_index, card, trigger := "") -> bool:
	var card_controller_id = card.get_controller_hero_id()
	var hero_card = get_identity_card(hero_index)

	#peril: only the player resolving the encounter acts (player cards)
	if peril_hero_id and hero_index != peril_hero_id \
			and card.get_property("faction_code", "") != "encounter":
		return false

	if is_encounter_action_for_all(card, trigger):
		return true
	
	#TODO hack here where for an enemy attack trigger, we force 
	#the allowed user id based on the attack target id
	#required at least for Whirlwind
	match trigger:
		"enemy_attack":
			var attacker_data = get_current_attacker_data()
			var enemy = attacker_data.get("subject", null)
			if enemy:
				var target_id = attacker_data.get("target_id", 0)
				if target_id:
					if typeof(target_id) == TYPE_INT:
						return hero_index == target_id
					else:
						return (hero_index == target_id.get_controller_hero_id())
					

	if (card_controller_id <= 0 or card_controller_id == hero_index):
		return true

	#more complex handling of authority for some cards that define additional filters
	#written as {"func_name", "func_params"} (Support Staff, Danger Room,
	#Thunder Dojo...): get_potential_scripts looks for state keys ("board",
	#"all") in it, found none, and the override never applied
	var authority_scripts = card.retrieve_scripts("_authority_override")
	if authority_scripts and !authority_scripts.has("func_name"):
		authority_scripts = card.get_potential_scripts("_authority_override")
	if authority_scripts and typeof(authority_scripts) == TYPE_DICTIONARY \
			and authority_scripts.has("func_name"):
		var func_name = authority_scripts["func_name"]
		var func_params = authority_scripts.get("func_params", {})
				
		var check = cfc.ov_utils.dummy_func_name_run(hero_card, card, func_name, func_params)
		return check
		
	return false

func can_i_play_this_hero(hero_index)-> bool:
	#Errors. If hero index is out of range I can't use it
	if hero_index < 1 or hero_index> get_team_size():
		return false
		
	#if this isn't a network game, I can play all valid heroes	
	if (!get_tree().get_network_peer()):
		return true
		
	var network_id = cfc.get_network_unique_id()	
	var hero_deck_data:HeroDeckData = get_team_member(hero_index)["hero_data"]
	var owner_player:PlayerData = hero_deck_data.owner
	if (owner_player.network_id == network_id):
		return true
	return false

func get_my_heroes() -> Array:
	return get_heroes_of_network_id(cfc.get_network_unique_id())

#heroes controlled by the client with that network id
func get_heroes_of_network_id(network_id) -> Array:
	var result = []
	for hero_index in team.keys():
		var hero_data = team[hero_index]
		var hero_deck_data:HeroDeckData = hero_data["hero_data"]
		var owner_player:PlayerData = hero_deck_data.owner
		if (owner_player.network_id == network_id):
			result.append(hero_index)
	return result

#Returns player id who owns a specific hero (by hero card id)	
func get_hero_owner(hero_index)->PlayerData:
	#Errors. If hero index is out of range I can't use it
	if hero_index < 1 or hero_index> get_team_size():
		return null
			
	var hero_deck_data:HeroDeckData = get_team_member(hero_index)["hero_data"]
	return hero_deck_data.owner

#picks a first hero for a network player
func assign_starting_hero():
	for i in range(get_team_size()):
		var hero_id = i+1
		if (can_i_play_this_hero(hero_id)):
			select_current_playing_hero(hero_id)
			return hero_id
	# error
	return 0

#TODO error handling?
#a MISSION side scheme is in play (Age of Apocalypse): allies can be
#played at the mission
func is_mission_in_play() -> bool:
	return !get_tree().get_nodes_in_group("group_mission_schemes").empty()

func get_grid_controller_hero_id(grid_name:String) -> int:
	var potential_hero_id = grid_name.right(1).to_int()
	return potential_hero_id




func is_interrupt_mode() -> bool:
	return theStack.is_interrupt_mode() 

func is_optional_interrupt_mode() -> bool:
	return theStack.is_optional_interrupt_mode() 
	
func is_forced_interrupt_mode() -> bool:
	return theStack.is_forced_interrupt_mode() 	
	
func interrupt_player_pressed_pass(hero_id):
	theStack.pass_interrupt(hero_id)



#some gui activity is ongoing, not controlled by any player (animations, etc...)
var _auto_gui_activity_ongoing = []
func auto_gui_activity_ongoing() -> bool:		
	if !_auto_gui_activity_ongoing:
		_auto_gui_activity_ongoing.append(auto_gui_activity_ongoing_no_cache())		
	return _auto_gui_activity_ongoing[0]
	
func auto_gui_activity_ongoing_no_cache() -> bool:
	#error cases and deckbuilder
	if !cfc.NMAP.has("board") or !is_instance_valid(cfc.NMAP.board):
		return false
				
	if cfc.NMAP.board.are_cards_still_animating():
		return true
		
	if is_ongoing_blocking_announce():
		return true
	
	return false	

var _gui_activity_ongoing = []
func gui_activity_ongoing() -> bool:		
	if !_gui_activity_ongoing:
		_gui_activity_ongoing.append(gui_activity_ongoing_no_cache())		
	return _gui_activity_ongoing[0]
	
#some gui_activity ongoing, aither player controlled or automated
func gui_activity_ongoing_no_cache()-> bool:	
	# if modal user input is being requested, can't move on
	if (user_input_ongoing):
		return true
	
	if cfc.get_modal_menu():
		return true

	if auto_gui_activity_ongoing():
		return true
		
	return false


#keep_current_encounter: the game goes on (test suite defeat/victory).
#Resetting the encounter being resolved made reveal_encounter (driven by
#PhaseContainer, which a test suite game over doesn't stop) pick it again
#from the revealed encounters pile and reveal it a second time: Caught Off
#Guard discarded a Daily Bugle support, Stop the Presses! defeated the
#players, Caught Off Guard was revealed again and surged
func erase_pending_scripts(keep_current_encounter := false):
	attackers = []
	
	_current_priority_script = {}
	_priority_scripts = []
	scripted_play_sequence = []
	scripted_play_sequence_low_priority = []
	sequence_steps_started = 0
	#a step left running by the previous game or test must not block the next one
	_ready_for_next_sequence = true
	_sequence_step_waiting = ""

	_current_enemy_attack_step = EnemyAttackStatus.NONE
	if !keep_current_encounter:
		if _current_encounter and is_instance_valid(_current_encounter):
			_current_encounter.encounter_status = EncounterStatus.NONE
		_current_encounter = null
		immediate_encounters = []
		peril_hero_id = 0
	restart_point_pending = false
	

func get_current_status():
	return {
		"_clients_current_activation": _clients_current_activation
	}

	
func cleanup_post_game():
	cfc.LOG("\n###\ngameData cleanup_post_game")
	#the game left keeps the picture it has
	_thumbnail_pending = false
	cfc.set_game_paused(true)
	#stack messages still queued belong to the game being cleaned up
	cfc.cancel_pending_stack_rpcs()
	
	GameRecorder.finalize_game()
	game_log.save()
	
	if is_instance_valid(_targeting_ongoing):
		_targeting_ongoing.cancel_targeting()
		
	
	erase_pending_scripts()

	globals = {}
	run_auto_tests = []
	
	_clients_current_activation = {}
	_clients_activation_counter = {}	

	_clients_desync_start_time = 0
	_catch_up_timer = 0.0	
	
	current_round = 1
	skip_villain_phases = 0
	last_target = null
	last_target_container = null
	
	cards_played_this_phase = []
	cards_played_this_round = []
	
	_multiplayer_desync = null
	_clients_system_status = {}
	_villain_current_hero_target = 1
	_first_player_hero_id = 1
	_active_main_scheme = null
	
	theAnnouncer.reset()

	theStack.flush_logs()	
	flush_debug_display()
	theStack.reset()		
	
	if cfc.NMAP.has("board") and is_instance_valid(cfc.NMAP.board):
		#in case of game over we want to be able to see the board post game.
		#Not between tests: a test loading a scenario (no "board" section)
		#would start with the previous test's cards, a test won or lost
		#(testsuite_victory/defeat) leaving its villain and schemes in play
		if !_game_over or testSuite:
			cfc.NMAP.board.reset_board()
		_game_over= ""
	scenario.reset()

	theGameObserver.reset()
	cfc.cleanup_modal_menu()
	cfc.reset_ongoing_process_stack()
	cfc.flush_cache()
	guidMaster.reset()
	

	cfc.set_game_paused(false)

	
#saves current game data into a json structure	
func save_gamedata() -> Dictionary:
	var json_data:Dictionary = {}
	#save current phase
	if !is_instance_valid(phaseContainer):
		return {}
	var phase_data:Dictionary = phaseContainer.savestate_to_json()
	json_data.merge(phase_data)
	
	
	#Save Hero data (the bulk: Hero Deck Data (hero id, owner), Manapool, Board state)
	json_data["heroes"] = []
	for i in range(get_team_size()):
		var saved_item:Dictionary = {}
		var hero_deck_data: HeroDeckData = get_team_member(i+1)["hero_data"]
		var hero_deck_data_json = hero_deck_data.savestate_to_json()
		saved_item.merge(hero_deck_data_json)
		

		
		#Merge result with the saved data
		json_data["heroes"].append(saved_item)
	
	#Board state
	var boardstate_json = cfc.NMAP.board.savestate_to_json()
	json_data.merge(boardstate_json)
	
	#Save scenario data
	json_data["scenario"] = scenario.save_to_json()
	
	#other stuff
	json_data["round"] = current_round
	if skip_villain_phases:
		json_data["skip_villain_phases"] = skip_villain_phases
	json_data["rng"] = cfc.game_rng_seed
	json_data["rng_state"] = cfc.game_rng.state
	
	json_data["game_observer"] = theGameObserver.export_to_json()
	
	#encounters state
	#TODO this has caused significant issues in game
	#for now it's better to avoid saving in the middle of an encounter...?
#	json_data["encounters"] = {
#		"immediate_encounters": replace_cards_to_cardids(immediate_encounters)
#	}
#	if _current_encounter:
#		json_data["encounters"]["current_encounter"] = replace_cards_to_cardids(_current_encounter)
#

	return json_data

#"Restart" (OptionsMenu.restart_game) loads this file. It used to be saved at
#the end of Board.post_cards_moved_load, but setup was not over then:
#encounters dealt with immediate_reveal (Sinister Synchronization's Light at
#the End) and setup scripts that go through the stack resolve afterwards,
#and immediate_encounters is not part of a save, so on restart Light at the
#End stayed in the facedown encounters.
#Saved instead when the phase moves on for the first time (it cannot while
#immediate encounters or the stack are pending), with the step being left
#as the phase: on load, that step is marked complete and the game moves on
#to the next one, so the mulligan is offered again.
func save_restart_point(step_left:String):
	if !restart_point_pending:
		return
	restart_point_pending = false
	#it belongs to the current game (SaveManager): only the host keeps one,
	#tests leave it alone
	if !_keeps_current_game():
		return
	var savedata = save_gamedata()
	if !savedata:
		return
	savedata["phase"] = step_left
	var file = File.new()
	if file.open(saves.restart_path(get_players_count(), is_campaign_game()), File.WRITE) != OK:
		cfc.LOG("{error} could not save the restart point", true)
		return
	file.store_string(JSON.print(savedata, "\t"))
	file.close()

#loads current game data from a json structure (rpc call to all clients)
#ids of all the cards of a saved board, including attachments ("others").
#Used to find the scenario of saves without one (test suite)
func _get_board_card_ids(json_data:Dictionary) -> Array:
	var result = []
	var board = json_data.get("board", {})
	for grid_name in board:
		var cards = board[grid_name]
		if typeof(cards) != TYPE_ARRAY:
			continue
		for card_def in cards:
			if typeof(card_def) != TYPE_DICTIONARY or !card_def.get("card", ""):
				continue
			var card_id = cfc.get_corrected_card_id(card_def["card"])
			if card_id:
				result.append(card_id)
	return result

func load_gamedata(json_data:Dictionary):
	json_data = WCUtils.replace_real_to_int(json_data)
	gamesave_load_status = {}
	cfc._rpc(self,"remote_load_gamedata",json_data)

remotesync func remote_load_game_data_finished(result:int):
	var caller_id = cfc.get_rpc_sender_id()
	gamesave_load_status[caller_id] = result
	if (gamesave_load_status.size() == network_players.size()):
		gamesave_load_status = {}
		scripting_bus.emit_signal("all_clients_game_loaded",  gamesave_load_status)


#loads current game data from a json structure
var _is_engine_ready = true
remotesync func remote_load_gamedata(json_data:Dictionary):
	_is_engine_ready = false
	#a loaded game (including the restart itself) keeps the restart point it had
	restart_point_pending = false

	var previous_pause_state = cfc.game_paused
	cfc.set_game_paused(true)
	var caller_id = cfc.get_rpc_sender_id()
	_remote_load_requester  = caller_id
	#TODO sanity check of the save file
	cleanup_post_game()
	
	current_round = json_data.get("round", 1)
	skip_villain_phases = int(json_data.get("skip_villain_phases", 0))
	#a save loaded to go on (continue, a save from the save list) comes with
	#its own log (SaveManager.LOG_KEY; the host's, sent to every client): the
	#log goes on from it. A rollback in a game in progress (undo, desync
	#recovery): the log goes back to that round too. Either way it goes on
	#through the reload (which ends with start_game). A new game, a test, or
	#"try again" after a game over start a new log
	var log_save_meta = json_data.get("save_meta", {})
	var log_seq = int(log_save_meta.get("log_seq", -1)) if typeof(log_save_meta) == TYPE_DICTIONARY else -1
	var resumed = false
	if typeof(json_data.get(SaveManagerScript.LOG_KEY)) == TYPE_DICTIONARY:
		resumed = game_log.resume_from_data(json_data[SaveManagerScript.LOG_KEY], current_round, log_seq)
	if !resumed and is_game_started() and game_log.entries and !game_log.meta.has("result"):
		game_log.rewind_to_round(current_round)

	var hero_data:Array = json_data["heroes"]
	
	
	team = {}


	#phase
	phaseContainer.loadstate_from_json(json_data)
	
	#hero Deck data	
	var _team:Dictionary = {}
	for i in range(hero_data.size()):
		var saved_item:Dictionary = hero_data[i]
		var hero_deck_data: HeroDeckData = HeroDeckData.new()
		#if owner isn't set in the save game, we force it to 1 hero per player
		var default_owner_id = (i % gameData.network_players.size() ) + 1
		saved_item["herodeckdata"]["owner"] = 	int(saved_item["herodeckdata"].get("owner", default_owner_id ))
		hero_deck_data.loadstate_from_json(saved_item)
		_team[i] = hero_deck_data
	set_team_data(_team)
	
	#Manapools
#	for i in range(hero_data.size()):
#		var saved_item:Dictionary = hero_data[i]
#		var hero_manapool: ManaPool = get_team_member(i+1)["manapool"]
#		hero_manapool.loadstate_from_json(saved_item)

	#scenario
	var scenario_data = json_data.get("scenario", {})
	if scenario_data:
		scenario.load_from_dict(scenario_data)
	else:
		#backup for incomplete saves, typically Testsuite
		var villain_def = json_data.get("board", {}).get("villain", {})
		if villain_def:
			villain_def = villain_def[0].get("card", {})
		if villain_def:
			var villain_id = cfc.get_corrected_card_id(villain_def)
			#save_meta.expert_mode (build_save_meta; optional in tests): the
			#villain's expert or standard stages
			var save_meta = json_data.get("save_meta", {})
			var expert_mode = save_meta.get("expert_mode", null) if typeof(save_meta) == TYPE_DICTIONARY else null
			scenario.load_from_villain(villain_id, _get_board_card_ids(json_data), expert_mode)
			#save_meta.scenario_options (optional in tests), e.g.
			#"previous_game_lost": true
			var options = save_meta.get("scenario_options", {}) if typeof(save_meta) == TYPE_DICTIONARY else {}
			for key in options:
				scenario.set_scenario_option(key, options[key])
			#a board with cards in the mission area (a test): its grids
			for grid_name in json_data.get("board", {}):
				if str(grid_name).begins_with("mission_"):
					scenario.grid_setup.merge(CFConst.MISSION_GRID_SETUP.duplicate(true))
					break

	#Board State ()
	cfc.NMAP.board.loadstate_from_json(json_data)

	#ghosts of the previous game's cards
	for i in range(get_team_size()):
		var ghosthand = cfc.NMAP.get("ghosthand" + str(i+1), null)
		if is_instance_valid(ghosthand) and ghosthand.has_method("purge_orphan_ghosts"):
			ghosthand.purge_orphan_ghosts()

	#start_phaseContainer starts the loaded step again once all clients are
	#loaded, and step_about_to_start isn't on the stack: its card effects
	#(a hero's __can_change_form at PLAYER_TURN) happened at a different time
	#on each client (the master runs the rpc right away, the others when it
	#arrives), while the stack already ran (Daredevil's
	#signal_enable_daredevil_top_sense): tokens desync in
	#test_2p_echo_katana_other_player_event (Echo, no token in the save).
	#Applied here, during the load, on every client; the restart changes nothing
	var step_details = {"step" : phaseContainer.current_step, "step_name": phaseContainer.get_current_phase_name()}
	for card in cfc.NMAP.board.get_all_cards(true):
		if is_instance_valid(card) and card.has_method("_game_step_about_to_start"):
			card._game_step_about_to_start(null, step_details)

	#gameobserver
	theGameObserver.load_from_json(json_data.get("game_observer", {}))
	
	#This reloads hero faces, etc...
	#we don't start the phaseContainer just yet, we'll wait for other players to be ready
	phaseContainer.reset(false) 

	var rng = json_data.get("rng", "")
	if rng:
		var rng_state = int(json_data.get("rng_state", 0))
		cfc.set_seed(rng, rng_state)
	
	
	cfc.set_game_paused(previous_pause_state)
	assign_starting_hero()
	_is_engine_ready = true	
	
func remote_load_finalize():
	if !_remote_load_requester:
		_remote_load_requester = 1	
	cfc._rpc_id(self, _remote_load_requester,"remote_load_game_data_finished",CFConst.ReturnCode.OK)
	_remote_load_requester = 0
	
remotesync func start_phaseContainer():
	phaseContainer.start_current_step()

func display_debug(msg, prefix = ""):
	if(phaseContainer and is_instance_valid(phaseContainer)):
		phaseContainer.display_debug(msg, prefix)

	#print_debug(prefix + msg)

func _player_connected(network_id):
	pass
	
#a player left during a game: there is no way to go on without them
#(their hero, their decisions...), and the others would wait forever
#("clients still not aligned" in can_proceed_activation). End the game
#for everyone left, as when the host leaves (_server_disconnected)
func _player_disconnected(network_id):
	if !is_multiplayer_game or !network_players.has(network_id):
		return
	#a client losing the host also gets server_disconnected
	if network_id == 1 and !get_tree().is_network_server():
		return
	if !is_game_started() or _game_over:
		return #lobby, or the game over screen: nothing to wait for
	if testSuite and is_instance_valid(testSuite) and testSuite.finished:
		return
	var player_name = network_players[network_id].name if network_players[network_id] else str(network_id)
	cfc.LOG("{network} player " + str(player_name) + " (" + str(network_id) + ") disconnected during the game, leaving the game", true)
	#deferred: emitted while the network peer is being polled, and leaving closes it
	call_deferred("_leave_game_after_disconnect")
	
	
func _connected_ok():
	pass
	
func _connected_fail():
	pass

func disconnect_from_network():
	#var network_id = cfc.get_network_unique_id()
	#a client's copy of the host's campaign goes with the host
	if campaign and campaign.in_memory and !testSuite:
		campaign = null
	networkManager.close()
	network_players = {}
	id_to_network_id = {}

func _server_disconnected():
	display_debug("SERVER DISCONNECTED")
	_leave_game_after_disconnect()

#set until the next game starts: a client losing the host gets both
#server_disconnected and (deferred) network_peer_disconnected
var _leaving_after_disconnect := false
func _leave_game_after_disconnect():
	if _leaving_after_disconnect:
		return
	_leaving_after_disconnect = true
	disconnect_from_network()
	#the whole game goes, as when leaving it from the menu (OptionsMenu):
	#cfc.NMAP is emptied too. Kept, its board, piles and hero zones (freed
	#with the scene) were found again by the next game's setup (a second
	#multiplayer game stuck on "game not started")
	cfc.quit_game()
	if testSuite and is_instance_valid(testSuite):
		testSuite.finished = true
	get_tree().change_scene("res://src/wc/MainMenu.tscn")
	
#TODO check for game integrity, save game for undo/save, etc...
func systems_check():
	if !self.is_multiplayer_game:
		save_round(current_round -1 ) #save the current round for a potential rollback	
		return
		
	cfc.LOG ("initiated systems check")
	_clients_system_status[cfc.get_network_unique_id()] = "pending"
	cfc._rpc(self,"clients_send_system_status")	
#	pass
#	initiate_network_ack("get_my_system_status")

func init_desync_recover():
	_multiplayer_desync = true
	var announce_settings = {
		"top_text": "DESYNC :(",
		"bottom_text" : "DESYNC :(",
		"top_color": Color8(0,0,0,0),
		"bottom_color": Color8(0,0,0,0),
		"bg_color" : Color8(0,0,0,0),
		"duration": 5,
		"animation_style": Announce.ANIMATION_STYLE.SLOW_BLINK,
		"_forced" : true
	}
	theAnnouncer.simple_announce(announce_settings )

func finalize_get_my_system_status(all_status):
	var my_status = get_my_system_status()
	if cfc.is_game_master():
		save_round(current_round -1 ) #save the current round for a potential rollback
	
	for k in all_status:
		var other_status = all_status[k]
		if !(WCUtils.json_equal(my_status, other_status)):
			cfc.LOG("{error} Desync at Systems Check Step", true)
			if !theStack.VERBOSE_SYNC_LOGS:
				cfc.LOG("{systems_check} round " + str(current_round) + " board " + to_json(_last_systems_check_board), true)
			cfc.LOG("My Status:", true)
			cfc.LOG_DICT(my_status, true)
			cfc.LOG("Their Status:{" +str(k) +"}", true)
			cfc.LOG_DICT(other_status, true)			
			init_desync_recover()			
			return false
	return true

var _last_systems_check_board := {}
func get_my_system_status() -> Dictionary:
	var board_status = save_gamedata()
	var guid_status = guidMaster.get_guids_check_data()
	#diagnostics: the full board this client hashes, to diff the clients' logs
	#when the hashes differ. Written by finalize_get_my_system_status only on
	#a desync (every line when VERBOSE_SYNC_LOGS is on)
	_last_systems_check_board = board_status
	if theStack.VERBOSE_SYNC_LOGS:
		cfc.LOG("{systems_check} round " + str(current_round) + " board " + to_json(board_status), true)

	#reduces bandwidth by only sending hash values for comparison
	if (CFConst.SYSTEMS_CHECK_HASH_ONLY):
		var board_hash = WCUtils.ordered_hash(board_status)
		var guid_hash = WCUtils.ordered_hash(guid_status)
		board_status = board_hash
		guid_status = guid_hash
			
	var status = {
		"board": board_status,
		"guids": guid_status
	}
	
	if (CFConst.SYSTEMS_CHECK_HASH_ONLY):
		display_debug("SYSTEMS CHECK: " + to_json(status))
	
	return status


var _clients_system_status:= {}

remotesync func receive_system_status(status:Dictionary):
	var client_id = cfc.get_rpc_sender_id() 	
	_clients_system_status[client_id] = status
	cfc.LOG ("received status from" + str(client_id))
	if _clients_system_status.size() == gameData.network_players.size():
		var status_ok = finalize_get_my_system_status(_clients_system_status)
		if status_ok:
			_clients_system_status = {} #reset just in case
		else:
			if !cfc.is_game_master():
				#cleanup anyway if we're a client and hope that the master will handle it
				_clients_system_status = {} #reset just in case
			pass
			#TODO handle desync

remotesync func clients_send_system_status():
	var client_id  = cfc.get_rpc_sender_id() 
	var my_status = get_my_system_status()
	cfc._rpc_id(self, client_id, "receive_system_status", my_status)


func pending_network_ack():
	if _clients_system_status:
		return true
	return false

func flush_debug_display():
	if (phaseContainer and is_instance_valid(phaseContainer)):
		phaseContainer.flush_debug_display()


func _notification(what):
	if what == MainLoop.NOTIFICATION_WM_QUIT_REQUEST:
		cleanup_post_game()
		cfc.set_game_paused(true)
		#init_save_folder()


func replace_cards_to_cardids (script_definition):
	var result
	match typeof(script_definition):
		TYPE_DICTIONARY:
			result = {}	
			for key in script_definition.keys():
				result[key] = replace_cards_to_cardids(script_definition[key])
		TYPE_ARRAY:	
			result = []
			for value in script_definition:
				result.append(replace_cards_to_cardids(value))
		TYPE_OBJECT:
			if (script_definition is Card):
				result = script_definition.canonical_id
			else:
				result = script_definition	
		_:
			result = script_definition
	return result;	
	
func replace_cardids_to_cards (script_definition):
	var result
	match typeof(script_definition):
		TYPE_DICTIONARY:
			result = {}	
			for key in script_definition.keys():
				result[key] = replace_cardids_to_cards(script_definition[key])
		TYPE_ARRAY:	
			result = []
			for value in script_definition:
				result.append(replace_cardids_to_cards(value))
		TYPE_STRING:
			if cfc.get_card_by_id(script_definition):
				result = cfc.NMAP.board.find_card_by_name(script_definition)
			else:
				result = script_definition
		_:
			result = script_definition
	return result;
