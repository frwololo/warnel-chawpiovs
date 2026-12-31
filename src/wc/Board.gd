# warning-ignore-all:UNUSED_ARGUMENT
# warning-ignore-all:RETURN_VALUE_DISCARDED

# Code for a sample playspace, you're expected to provide your own ;)
extends Board

const _OPTIONAL_CONFIRM_SCENE_FILE = CFConst.PATH_CUSTOM + "OptionalConfirmation.tscn"
const _OPTIONAL_CONFIRM_SCENE = preload(_OPTIONAL_CONFIRM_SCENE_FILE)


var heroZone = preload("res://src/wc/board/WCHeroZone.tscn")
const VisualCuesScript = preload("res://src/wc/visual_cues/VisualCues.gd")
const LogDisplayScript = preload("res://src/wc/log/LogDisplay.gd")
var basicGrid = preload("res://src/wc/grids/BasicGrid.tscn")
var basicPile = preload("res://src/core/Pile.tscn")

onready var villain := $VillainZone
onready var rollback_button := get_node("%RollbackButton")

onready var _server_activity = get_node("%ServerActivity")
var board_organizers: Array = []
var _has_victory_cards = false
var _actions_happened_this_turn = 0
var _pending_reload = 0

var uses_default_wallpaper = true

# heroZones is 1 indexed (index is hero_id)
var heroZones: Dictionary = {}

const HERO_GRID_SETUP = CFConst.HERO_GRID_SETUP

enum LOADING_STEPS {
	NONE,
	RNG_INIT,
	READY_TO_LOAD,
	CARDS_PRELOADED,
	CARDS_PRELOADED_SKIP_LOAD,	
	CARDS_MOVED,
	#the setup steps, each one done by every client (its scripts, their
	#reveals, sequences, choices: the setup flow) before the next one starts
	SETUP_SCHEME,
	SETUP_CAMPAIGN,
	SETUP_FINISH,
	READY_TO_START,
	SCENARIO_DESCRIPTION,	
	START_GAME
}

# a temporary variable to move cards after all clients have loaded them,
# to avoid scripts triggering incorrectly
var _post_load_move:= {}
#the sides flipped away during setup (swap_card): no Setup for them
var _flipped_away_at_setup := {}
#the cards (sides flipped to) revealed during setup: {card: true}
var _revealed_at_setup := {}
var _guid_translation = {}
var card_to_card_data := {}

var _cards_loaded:= {}
var _hero_zones_initialized:= {}
var _ready_to_load:= {}

var _team_size = 0
var _total_delta:float = 0.0
var card_focus_allowed = true
var _cached_pile_data = {}
var current_containers = []

var _extra_deck_names_cache = {}
var _hero_grid_layout_cache = {}

func get_team_size():
	if !_team_size:
		_team_size = gameData.get_team_size()
	return _team_size

func _init():
	gameData.stop_game()
	init_hero_zones()

func set_groups(grid_or_pile, additional_groups:= []):
	var grid_name = grid_or_pile.name
	if grid_name.begins_with("discard"):
		grid_or_pile.add_to_group("discard")
	
	for group in additional_groups:
		grid_or_pile.add_to_group(group)
	
# Called when the node enters the scene tree for the first time.
func _ready() -> void:
	init_wallpaper()
	get_node("%Loading").visible = false
	get_node("%GeneralError").visible = false	
	
	gameData.play_music("battle*")
	cfc.map_node(self)	
	counters = $Counters

	$Debug.pressed = cfc._debug
	
	_has_victory_cards = false	

	#Signals
	scripting_bus.connect("initiated_targeting", self, "_initiated_targeting")
	scripting_bus.connect("target_selected", self, "_target_selected")
	scripting_bus.connect("current_playing_hero_changed", self, "_current_playing_hero_changed")

	scripting_bus.connect("card_damaged", self, "_card_damaged")
	scripting_bus.connect("step_started", self, "_step_started")
	scripting_bus.connect("all_clients_game_loaded", self, "_all_clients_game_loaded")	
	gameData.theStack.connect("manual_interaction_added_to_stack", self, "_manual_action_happened")	
	#setup the controller handler
	gamepadHandler.connect_viewport()	

	#other players' mouse cursors and such, in multiplayer games
	var visual_cues = VisualCuesScript.new()
	visual_cues.name = "VisualCues"
	add_child(visual_cues)
		
	board_ready()

func init_wallpaper():
	var new_img = WCUtils.load_img("user://Gfx/wallpaper.png")
	if not new_img:
		return	
	var imgtex = ImageTexture.new()
	imgtex.create_from_image(new_img)
	var wallpaper:TextureRect = get_node("%Wallpaper")
	wallpaper.texture = imgtex
	uses_default_wallpaper = false
	get_node("%WallpaperEffect").visible = false	

func _card_damaged(card, details):
	var hero_id = card.get_controller_hero_id()
	if hero_id != gameData.get_current_local_hero_id():
		return
	if !card.is_card_type("hero") and !card.is_card_type("alter_ego"):
		return
		
	var amount = details["amount"]
	if !amount:
		return	
		
	damage_wallpaper_effect(amount)

func damage_wallpaper_effect(amount):
	if !uses_default_wallpaper:
		return

	var wallpaper_effect = get_node("%WallpaperEffect")
	wallpaper_effect.visible = true
	var intensity = min (4.0, 1.5 * amount)
	var duration = max (1.5, 1.0 * amount)
	$Tween.interpolate_property(
		wallpaper_effect,'self_modulate', Color(intensity ,1.0, 1.0, intensity),
		Color(1.0,1.0, 1.0, 0.0),
		duration, Tween.TRANS_QUART, Tween.EASE_OUT)
	$Tween.start()	
	

func _all_clients_game_loaded(_details):
	_pending_reload = 0
	$Background.z_index = -5
	get_node("%Loading").visible = false
	


func _manual_action_happened(_details):
	_actions_happened_this_turn += 1
	rollback_button.hint_tooltip = tr("TIP_ROLLBACK_ROUND_START").format({"round": gameData.current_round})
	rollback_button.visible = true
	rollback_button.modulate = Color(1.0, 1.0, 1.0)
	
func _step_started(_trigger_object, details:Dictionary):
	var current_step = details["step"]
	match current_step:
		CFConst.PHASE_STEP.PLAYER_TURN:
			_actions_happened_this_turn = 0
			var current_round = gameData.current_round
			if current_round == 1:
				gameData.save_round(0) 
				rollback_button.visible = false
			else:
				rollback_button.visible = true
			rollback_button.hint_tooltip = tr("TIP_ROLLBACK_PREVIOUS_ROUND").format({"round": current_round - 1})
			rollback_button.modulate =  Color(1.2, 0.7, 0.7)			
		_:
			rollback_button.visible = false
			
func board_ready(init_rng = true):
	_extra_deck_names_cache = {}
	_hero_grid_layout_cache = {}
	grid_setup()
	ui_setup()
	if init_rng:
		_announce_board_ready()
	else:
		cfc._rpc(self,"ready_for_step", LOADING_STEPS.READY_TO_LOAD)	

#The first loading step (RNG_INIT) is sent as soon as this board exists. The
#other players' boards may not exist yet: GetReady starts the game on every
#player at once, but each one builds its board at its own pace (faster the
#second time, Main.tscn being cached), and an rpc to a board that doesn't
#exist yet is lost (a multiplayer game stuck on "game not started"). So it is
#sent again until the seed comes back (set_random_seed): then every board
#got it
const BOARD_READY_RESEND_DELAY := 1.0
var _random_seed_received := false

func _announce_board_ready():
	var attempts = 0
	while !_random_seed_received and is_inside_tree():
		if attempts:
			cfc.LOG("{network} board ready: no random seed yet, telling the other players again (" + str(attempts) + ")", true)
		cfc._rpc(self,"ready_for_step", LOADING_STEPS.RNG_INIT)
		attempts += 1
		if !gameData.is_multiplayer_game:
			return
		yield(get_tree().create_timer(BOARD_READY_RESEND_DELAY), "timeout")

var _clients_ready_for_step = {}
remotesync func ready_for_step(next_step):
	#a board ready sent again (_announce_board_ready) after the seed came:
	#the step is done, it must not count for the next one
	if next_step == LOADING_STEPS.RNG_INIT and _random_seed_received:
		return
	var client_id = cfc.get_rpc_sender_id() 	
	_clients_ready_for_step[client_id] = next_step
	if _clients_ready_for_step.size() != gameData.network_players.size():
		return
	for network_id in _clients_ready_for_step:
		if _clients_ready_for_step[network_id] != next_step:
			return
	
	_clients_ready_for_step = {}		
	load_next_step(next_step)	

func load_next_step(next_step):
	match next_step:
		LOADING_STEPS.RNG_INIT:
			if cfc.is_game_master():
				var my_seed = CFUtils.generate_random_seed()
				cfc._rpc(self,"set_random_seed", my_seed)
		LOADING_STEPS.READY_TO_LOAD:
			CFScriptUtils.reset_alterants_super_cache()
			load_cards()
			cfc._rpc(self,"ready_for_step", LOADING_STEPS.CARDS_PRELOADED)
		LOADING_STEPS.CARDS_PRELOADED:
			post_load_move()
			cfc._rpc(self,"ready_for_step", LOADING_STEPS.CARDS_MOVED)
		LOADING_STEPS.CARDS_PRELOADED_SKIP_LOAD:
			post_load_move()
			cfc._rpc(self,"ready_for_step", LOADING_STEPS.SCENARIO_DESCRIPTION)			
		LOADING_STEPS.CARDS_MOVED:
			gameData.start_setup_flow()
			post_cards_moved_load()
			#next steps called from within the setup functions
		LOADING_STEPS.SETUP_SCHEME:
			setup_scheme()
		LOADING_STEPS.SETUP_CAMPAIGN:
			setup_campaign()
		LOADING_STEPS.SETUP_FINISH:
			setup_finish()
		LOADING_STEPS.READY_TO_START:
			if gameData.pending_continue:
				#a continued game (GameData.continue_game): the board went through
				#a new game's setup; the host now loads the save over it for
				#everyone (as a test or an undo does), which goes on to
				#CARDS_PRELOADED_SKIP_LOAD, then START_GAME. The current game's
				#checkpoints are kept (a save from the save list replaces them)
				if !gameData.continue_keeps_checkpoints:
					gameData.start_current_game_saves()
				if cfc.is_game_master():
					gameData.load_gamedata(gameData.pending_continue)
			else:
				#a new game: the previous current game of this number of
				#players is gone
				gameData.start_current_game_saves()
				cfc._rpc(self,"ready_for_step", LOADING_STEPS.SCENARIO_DESCRIPTION)
			#need to move gamePadHandler below any potential dialog box to ensure it captures events beforehand
			get_tree().root.move_child(gamepadHandler, get_tree().root.get_children().size()-1)
		LOADING_STEPS.SCENARIO_DESCRIPTION:
			scenario_description()
		LOADING_STEPS.START_GAME:
			grab_default_focus()
			
			#refresh game session specific cache
			_cached_pile_data = {}
			CFScriptUtils.init_alterants_super_cache()
			#start game
			gameData.start_game()

func scenario_description():
	var scenario = gameData.scenario
	var description = scenario.get_description()
	var msg_id = "scenario_description_" + scenario.scheme_card_id
	#we skip the whole thing if testsuite is running
	#(and when continuing a game: it was shown when it started)
	if !gameData.testSuite and !gameData.pending_continue:
		if description and !cfc.get_setting("dont_show_msg/" + msg_id):
			
			description = cfc.convert_to_bbcode(description)
			var title  = scenario.get_display_name()
			while cfc.get_modal_menu():
				yield(cfc.get_tree(), "idle_frame")		
			var confirm = _OPTIONAL_CONFIRM_SCENE.instance()
			cfc.add_modal_menu(confirm)
			confirm.simple_message(title, description, msg_id)
			# We have to wait until the player has finished selecting an option
			yield(confirm,"selected")
			# Garbage cleanup
			cfc.remove_modal_menu(confirm)
			confirm.queue_free()	
		#a campaign's scenario: what the campaign did at setup
		var campaign_message = _campaign_setup_message()
		if campaign_message:
			while cfc.get_modal_menu():
				yield(cfc.get_tree(), "idle_frame")
			var confirm = _OPTIONAL_CONFIRM_SCENE.instance()
			cfc.add_modal_menu(confirm)
			confirm.simple_message(tr("TITLE_CAMPAIGN_SETUP"), campaign_message)
			yield(confirm,"selected")
			cfc.remove_modal_menu(confirm)
			confirm.queue_free()
	
	cfc._rpc(self,"ready_for_step", LOADING_STEPS.START_GAME)	

#a campaign game: what its campaign did at setup (CampaignSteps.setup_message),
#"" otherwise
func _campaign_setup_message() -> String:
	if !gameData.is_campaign_game():
		return ""
	var scenario = gameData.scenario
	var info = scenario.get_scenario_option("campaign")
	var summaries = scenario.get_scenario_option("campaign_setup_summary")
	return gameData.CampaignStepsScript.setup_message(gameData.campaign, str(info.get("node", "")), summaries if typeof(summaries) == TYPE_ARRAY else [])

			
remotesync func set_random_seed(my_seed):
	_random_seed_received = true
	cfc.LOG("setting random seed to " + str(my_seed))
	cfc.game_rng_seed = my_seed
	cfc._rpc(self,"ready_for_step", LOADING_STEPS.READY_TO_LOAD)


func blocking_activity_ongoing():
	if !gameData.theStack.is_player_allowed_to_click():
		return true
	if _server_activity.visible:
		return true
	if gameData.is_ongoing_blocking_announce():
		return true
	
func _process(delta:float):
	_total_delta += delta
	#todo this is a heavy call, maybe do it only when cards move
	
	if cfc.throttle_process_for_performance():
		return


	var viewboard = get_node("%ViewBoard")
	var phasebar = get_node("%PhaseBar")
	var last_index = get_child_count() - 1
	#overlays (StackEventDisplay) after the cards, for the clicks
	#(see CFConst.BOARD_OVERLAYS_GROUP), but before the top menu
	for overlay in get_tree().get_nodes_in_group(CFConst.BOARD_OVERLAYS_GROUP):
		if overlay.get_parent() == self and overlay.get_index() != last_index:
			move_child(overlay, last_index)
	#hack to ensure the top menu remains at the top
	move_child(phasebar, last_index)
	move_child(get_node("%TopMenu"), last_index)
	move_child(viewboard, last_index)
		
	if OS.get_name() == "HTML5":
		if cfc.get_low_fps_counts() > 50:
			get_node("%GeneralError").visible = true
		else:
			get_node("%GeneralError").visible = false

	
	if !cfc.is_game_master():
		rollback_button.visible = false
	
	#offering possibility to view board while making a modal decision
	var modal_menu = cfc.get_modal_menu()

	var wallpaper = get_node("%Wallpaper")

	var need_lights_down = false	
	
	if modal_menu:
		need_lights_down = true
		if modal_menu.visible and modal_menu.rect_position and !viewboard.visible:
#			var x = modal_menu.rect_position.x + modal_menu.rect_size.x/2 - viewboard.rect_size.x/2
#			viewboard.rect_position = Vector2(x,modal_menu.rect_position.y - 85)
			viewboard.visible = true
			viewboard.self_modulate = Color(1.0,1.0,1.0)
			#the selection window is shown
			_set_viewboard_text(viewboard, "BTN_VIEW_BOARD", "View Board")
			need_lights_down = true

		#wallpaper.self_modulate = Color(0.5,0.5,0.5)
	else:
		viewboard.visible = false

	#phasebar and viewboard are conflicting geographically
	#todo something better than this
	if viewboard.visible:
		phasebar.modulate.a = 0.3
	else:
		phasebar.modulate.a = 1.0

	#a remote player is blocking us: only once it has lasted
	#CFConst.REMOTE_ACTIVITY_DISPLAY_DELAY, short "background" activity made
	#the wallpaper flicker. Both conditions together: the remote activity
	#alone can last (a player still in their turn) while we can't click only
	#for a moment
	var remote_blocking = false
	if gameData.is_multiplayer_game:
		var remote_activity = gameData.theStack.is_waiting_for_remote_player()
		remote_blocking = remote_activity and !gameData.theStack.is_player_allowed_to_click()
	if remote_blocking:
		var now = OS.get_ticks_msec()
		if !_remote_blocking_since:
			_remote_blocking_since = now
		elif now - _remote_blocking_since >= CFConst.REMOTE_ACTIVITY_DISPLAY_DELAY * 1000:
			need_lights_down = true
	else:
		_remote_blocking_since = 0
	
	#show a "darker" ambiance when a remote player is blocking us,
	#or when we're making a decision
	if need_lights_down:
		if wallpaper.self_modulate == Color(1,1,1):
			$Tween.interpolate_property(
			wallpaper,'self_modulate', wallpaper.self_modulate,
			Color(0.5,0.5,0.5),
			0.2, Tween.TRANS_LINEAR, Tween.EASE_OUT)
			$Tween.start()	
	else:
		wallpaper.self_modulate = Color(1,1,1)			
	#
	#logic to rollback game
	#
	
	#hide rollback button in some cases
	if !cfc.is_game_master():
		rollback_button.visible = false
	if gamepadHandler.is_controller_input() or gameData.testSuite:
		#TODO support these buttons in controller mode
		rollback_button.visible = false	
		viewboard.visible = false
	if gameData.phaseContainer.is_villain_phase():
		rollback_button.visible = false	
	
	if _pending_reload:
		if _pending_reload == 1:
			var show_meme = randi() % 100
			if ((_actions_happened_this_turn > 3) or (_actions_happened_this_turn == 0)) and (show_meme > 60):
				get_node("%meme").visible = true
			else:
				get_node("%meme").visible = false
		$Background.z_index = 1000
		wallpaper.self_modulate = Color(0.5,0.5,0.5)
		get_node("%Loading").visible = true
		_pending_reload+= 1
		if _pending_reload == 5:
			var target_round_id = gameData.current_round - 1
			if !_actions_happened_this_turn:
				target_round_id -= 1		
			gameData.reload_round_savegame(target_round_id)
		
	
	if board_organizers:
		for board_organizer in board_organizers:
			board_organizer.organize()
			
	if blocking_activity_ongoing():
		move_child(_server_activity, last_index)
		_server_activity.visible = true
		if gamepadHandler.is_mouse_input():
			_server_activity.rect_position = self.mouse_pointer.determine_global_mouse_pos() - _server_activity.rect_size * _server_activity.rect_scale
		else:
			_server_activity.rect_position = get_viewport_rect().size/2
		_server_activity.modulate = Color(1, 1, 1, sin(_total_delta*2)*0.4 + 0.5)
		_server_activity.rect_rotation = _total_delta * 100

			
	
	

#todo move to a config file
func get_hero_grid_start_coordinates():
	var start_ys = [230,0,0,0]
	var start_xs = [500,0,0,0]
	match get_team_size():
		2:
			start_ys = [230,420]
		3:
			start_ys = [230,320, 520]
		4:
			start_ys = [230, 220, 420, 620]
		_:
			start_ys = [300,0,0,0]
			start_xs = [150,0,0,0]
	
	return {
		"x": start_xs,
		"y": start_ys,
	}

func erase_grids_and_piles():
	for container in current_containers:
		cfc.unmap_node(container)
		remove_child(container)
#		#to avoid them showing up in stray nodes...
		$Garbage.add_child(container)				
		container.queue_free()
	current_containers = []
	_cached_pile_data = {}

func get_grid_setup_override(name, default = {}):
	return gameData.scenario.get_grid_setup_override(name, {})
	
func grid_setup():
	_team_size = 0 #reset team size to fetch it from gameData
	var default_grid_columns = 8 if gameData.get_team_size() == 1 else 6	
	erase_grids_and_piles()
	var GRID_SETUP = gameData.scenario.grid_setup
	for grid_name in GRID_SETUP.keys():
		var grid_info = GRID_SETUP[grid_name]
		var scenario_overrides = get_grid_setup_override(grid_name)
		var x = scenario_overrides.get("x", grid_info["x"])
		var y = scenario_overrides.get("y", grid_info["y"])
		if "pile" == grid_info.get("type", ""):
			if cfc.NMAP.has(grid_name): #skip if already exists
				continue
			var scene = grid_info.get("scene", basicPile)
			var pile: Pile = scene.instance()
			pile.add_to_group("piles")
			pile.name = grid_name
			pile.set_pile_name(grid_name)
			pile.set_position(Vector2(x, y))
			pile.set_global_position(Vector2(x, y))
			var pile_scale = grid_info.get("scale", 1)
			pile.scale = Vector2(pile_scale, pile_scale)
			pile.faceup_cards = grid_info.get("faceup", false)
			add_child(pile)
			current_containers.append(pile)
			set_groups(pile, grid_info.get("groups", []))
			pile.set_hidden_when_empty(grid_info.get("hidden_when_empty", false))
			if x < 0 or y <0:
				pile.visible = false
		else:
			if has_node(grid_name): #skip if already exists
				continue
			var grid_scene = grid_info.get("scene", basicGrid)
			var grid: BoardPlacementGrid = grid_scene.instance()
			grid.add_to_group("placement_grid")
			var grid_columns = scenario_overrides.get("columns", 0)
			if !grid_columns:
				grid_columns = grid_info.get("columns", default_grid_columns)
			grid.set_columns(grid_columns)			
			var grid_scale = grid_info.get("scale", 1)				
			grid.rescale(CFConst.PLAY_AREA_SCALE  * grid_scale)
			# A small delay to allow the instance to be added
			add_child(grid)
			current_containers.append(grid)
			grid.name = grid_name
			#grid.name_label.text = grid_name
			grid.rect_position = Vector2(x, y)			
			grid.auto_extend = grid_info.get("auto_extend", true)
			grid.set_display_name(grid_info.get("display_name", ""))
			var bg_color = grid_info.get("bg_color", Color(0.0, 0.0,0.0))
			grid.set_bg_color(bg_color)			
			set_groups(grid, grid_info.get("groups", []))

	
	var start_coords = get_hero_grid_start_coordinates()
	var start_xs = start_coords["x"]
	var start_ys = start_coords["y"]	
	
	var hero_grid_setup = get_hero_grid_setup()
	var overall_scale = cfc.hardcoded_positions_modifier
	for i in range(get_team_size()):
		var hero_id = i+1
		var scale = 1
		var start_x = start_xs[i] * overall_scale.x
		var start_y = start_ys[i] * overall_scale.y
		
		if (hero_id > 1):
			scale = 0.3
			start_x = start_xs[i]
			start_y = start_ys[i] * overall_scale.y
			
		for grid_name in hero_grid_setup.keys():
			var grid_info = hero_grid_setup[grid_name]
			var x = start_x + grid_info["x"]*scale
			var y = start_y + grid_info["y"]*scale	
			var real_grid_name = grid_name + str(hero_id)		
			if "pile" == grid_info.get("type", ""):
				if cfc.NMAP.has(real_grid_name): #skip if already exists
					continue
				var scene = grid_info.get("scene", basicPile)
				var pile: Pile = scene.instance()
				pile.add_to_group("piles")
				pile.name = real_grid_name
				pile.set_pile_name(real_grid_name)
				pile.set_position(Vector2(x,y))
				pile.set_global_position(Vector2(x,y))
				var pile_scale = grid_info.get("scale", 1)
				pile.scale = Vector2(scale*pile_scale,scale*pile_scale)
				pile.faceup_cards = grid_info.get("faceup", false)
				add_child(pile)
				current_containers.append(pile)
				set_groups(pile, grid_info.get("groups", []))
				if x < 0 or y <0:
					pile.visible = false
			else:
				if has_node(real_grid_name): #skip if already exists
					continue
				var grid_scene = grid_info.get("scene", basicGrid)
				var grid: BoardPlacementGrid = grid_scene.instance()
				grid.add_to_group("placement_grid")
				var grid_columns = grid_info.get("columns", default_grid_columns)
				grid.set_columns(grid_columns)
				# Need to rescale before adding ???
				var grid_scale = grid_info.get("scale", 1)				
				grid.rescale(CFConst.PLAY_AREA_SCALE * scale * grid_scale)
				add_child(grid)
				current_containers.append(grid)
				grid.name = real_grid_name
				#grid.name_label.text = real_grid_name
				grid.rect_position = Vector2(x,y)
				grid.auto_extend = grid_info.get("auto_extend", true)
				grid.set_display_name(grid_info.get("display_name", ""))
				var bg_color = grid_info.get("bg_color", Color(0.0, 0.0,0.0))
				if typeof(bg_color) == TYPE_STRING and (bg_color == "hero_color"):
					#set to 0 as a backup
					bg_color = Color(0.0, 0.0,0.0)
					var meta_colors = gameData.get_hero_meta_colors(hero_id)
					if meta_colors.size() > 0:
						bg_color = meta_colors[0]
				grid.set_bg_color(bg_color)
				set_groups(grid, grid_info.get("groups", []))

	#a new board: the zones are back where their layout puts them
	moved_organizer_positions = {}
	init_board_organizers(1)
#	board_organizer.organize()
	villain_displacement(gameData.scenario.villain_displacement_x)

func get_hero_grid_setup() :
	if _hero_grid_layout_cache:
		return _hero_grid_layout_cache
		
	_hero_grid_layout_cache = HERO_GRID_SETUP.duplicate()
	var more_decks = heroes_extra_deck_names()
	for deck_name in more_decks:
		if _hero_grid_layout_cache.has(deck_name):
			continue
		else:
			_hero_grid_layout_cache[deck_name] = {
				"type" : "pile",		
				"x" : 3500,
				"y" : 4400,
			}	
	return _hero_grid_layout_cache
	

func heroes_extra_deck_names():
	if _extra_deck_names_cache:
		return _extra_deck_names_cache ["names"]
		
	var extra_decks = load_extra_decks()
	var names = []
	for deck in extra_decks:
		var deck_name = deck.get("name", "")
		if !deck_name or (deck_name in names):
			continue
		names.append(deck_name)
	_extra_deck_names_cache ["names"] = names
	return _extra_deck_names_cache ["names"]

func load_extra_decks(hero_id = 0):
	if !hero_id:
		var extra_decks = []
		for i in gameData.get_team_size():
			var tmp_hero_id = i+1
			extra_decks += load_extra_decks(tmp_hero_id)
		return extra_decks
		
	var hero_deck_data = gameData.get_team_member(hero_id)["hero_data"]
	var hero_card_data = cfc.get_card_by_id(hero_deck_data.get_hero_id())
	var alter_ego_id = hero_card_data.get("back_card_code", "")
	if !alter_ego_id:
		#TODO error
		return []
			
	var extra_decks = cfc.set_scripts.get(alter_ego_id,{}).get("extra_player_decks",[]).duplicate(true)
	return extra_decks

func replace_in_grid(grid_parent, position_name, new_data):
	for child in grid_parent.get("children", []):
		var child_name = child.get("name", "")
		if child_name == position_name:
			for key in new_data:
				child[key] = new_data[key]
			return
		replace_in_grid(child, position_name, new_data)

func grid_layout_delete_optional(grid_parent):
	var to_delete = []
	var children:Array = grid_parent.get("children", [])
	var had_children = children.size()
	for child in children:
		var needs_deletion = grid_layout_delete_optional(child)
		var child_name = child.get("name", "")
		if child_name.begins_with("optional_"):
			to_delete.append(child)
		elif needs_deletion:
			to_delete.append(child)
	for child in to_delete:
		children.erase(child)
	if !children:
		grid_parent.erase("children")
		if had_children:
			return true
	return false

func prepare_hero_grid_layout(hero_id):
	var grid_layout = CFConst.HERO_GRID_LAYOUT.duplicate(true)
	var extra_decks = load_extra_decks(hero_id)
	for deck in extra_decks:
		var deck_name = deck.get("name", "")
		if !deck_name: 
			continue
		var deck_position = deck.get("position", "")
		if !deck_position:
			if deck_name.begins_with("discard_"):
				deck_position = "optional_discard_a"
			else:
				deck_position = "optional_deck_a"
		replace_in_grid(grid_layout, deck_position, deck)

	grid_layout_delete_optional(grid_layout)
	return grid_layout


#where the player dragged movable zones (BoardOrganizer.position_key ->
#position): kept when the organizers are built again (e.g. when the shown
#hero changes), until the next board setup
var moved_organizer_positions := {}

#a zone dragged by the player stays where it was dropped
func _apply_moved_position(board_organizer):
	var key = board_organizer.position_key()
	if moved_organizer_positions.has(key):
		board_organizer.set_absolute_position(moved_organizer_positions[key])

func init_board_organizers(current_hero_id):
	#the backgrounds of the previous organizers (the mission area of the
	#previous game, e.g. between two tests)
	for bg_panel in get_tree().get_nodes_in_group("board_organizer_bg"):
		bg_panel.queue_free()
	board_organizers = []
	var other_counter = 0
	
	var start_coords = get_hero_grid_start_coordinates()
	var start_xs = start_coords["x"]
	var start_ys = start_coords["y"]	
	var overall_scale = cfc.hardcoded_positions_modifier
	
	for i in range(get_team_size()):
		var hero_id = i+1
		var scale = 1
		var start_x = start_xs[0] * overall_scale.x
		var start_y = start_ys[0] * overall_scale.y
		var grid_layout = prepare_hero_grid_layout(hero_id)
		
		if (hero_id != current_hero_id):
			scale = 0.3
			start_x = start_xs[other_counter + 1]
			start_y = start_ys[other_counter + 1] * overall_scale.y
			other_counter+=1
			#hacky way to force resize
			var children = grid_layout["children"]
			var right_container_def = children[1]
			for child in children:
				if child.get("name","") == "right":
					right_container_def = child
					break
			right_container_def["max_width"] = 400	
			right_container_def["max_height"] = 200
		var board_organizer = BoardOrganizer.new()
		board_organizer.setup(grid_layout,hero_id, scale)
		board_organizer.set_absolute_position(Vector2(start_x, start_y))
		_apply_moved_position(board_organizer)
		board_organizers.append(board_organizer)
		board_organizer.organize()
	#the mission area (Age of Apocalypse), when the scenario has one
	if gameData.scenario.has_mission_area():
		var mission_layout = CFConst.MISSION_GRID_LAYOUT
		var mission_organizer = BoardOrganizer.new()
		mission_organizer.setup(mission_layout, 0)
		mission_organizer.set_absolute_position(Vector2(mission_layout["x"], mission_layout["y"]) * overall_scale)
		_apply_moved_position(mission_organizer)
		board_organizers.append(mission_organizer)
		mission_organizer.organize()

	

#Age of Apocalypse: the zoomed in view of the mission area (one at a time),
#with the result of a mission attempt when given
const MissionWindowScene = preload("res://src/wc/mission/MissionWindow.tscn")
var _mission_window = null

func show_mission_window(attempt_details: Dictionary = {}):
	#not while tests run (nothing would close it)
	if gameData.testSuite or gameData.run_auto_tests or cfc.is_test_worker():
		return
	if is_instance_valid(_mission_window):
		_mission_window.queue_free()
	_mission_window = MissionWindowScene.instance()
	add_child(_mission_window)
	_mission_window.setup(attempt_details)

func post_cards_moved_load():
	hide_all_hands()
	gameData.assign_starting_hero()

	
	load_heroes()
	#loading heroes requires moving cards around, this can interfere with
	#the shuffling afterwards
	var hero_count: int = get_team_size()
	for i in range (hero_count): 
		while (heroZones[i+1].post_move_modifiers or heroZones[i+1]._post_load_move):
			yield(get_tree().create_timer(0.5), "timeout")
		
	shuffle_decks()
	#Need to wait after shuffling decks
	yield(get_tree().create_timer(0.5), "timeout")		
	for i in range(gameData.get_team_size()):
		var pile = cfc.NMAP["deck" + str(i+1)]	
		while pile.is_shuffling:
			yield(get_tree().create_timer(0.05), "timeout")		
	
	starting_cards()
	
	villain.load_scenario()
	while villain._post_load_move or cfc.NMAP["deck_villain"].is_shuffling:
		yield(get_tree().create_timer(0.05), "timeout")	


	
	gameData.players_pre_setup()

	############
	#Setup Step 11: Put Setup Cards Into Play. Search each deck and the
	# set aside area for any cards with the setup keyword and
	# put them into play.
	#############
	
	#a scenario can optionally force skip the setup keyword 
	#this is to avoid cases where we bring those to the table, only to take them
	#back right after
	var ignore_setup_keywords = {}
	var ignore_setup_cards = gameData.scenario.get_scenario_option("ignore_setup_keyword")
	if ignore_setup_cards:
		for fuzzy_card_name in ignore_setup_cards:
			var card_id = cfc.get_corrected_card_id(fuzzy_card_name)
			if card_id:
				ignore_setup_keywords[card_id] = true
				
	#Loop through all cards in the game to put into play those with the setup keyword			
	for card in get_all_cards(true):
		if ignore_setup_keywords.get(card.canonical_id):
			continue		
		var func_return = card.execute_scripts_no_stack(card, "setup_keyword")
		if func_return is GDScriptFunctionState && func_return.is_valid():
			yield(func_return, "completed")

	############
	#Setup Step 13: If playing in campaign mode,
	# resolve the Setup campaign instructions listed for the
	#scenario in its associated rulebook.
	############
	
	#campaign mode: after the scenario's own setup (the main scheme's "setup"
	#script, setup_scheme), see setup_campaign
	_end_setup_step(LOADING_STEPS.SETUP_SCHEME)

#Setup Step 12 (the scenario's own setup: its main scheme's "setup" script)
func setup_scheme():


	
	
	#Tests
	#draw_cheat_ghost("Web-Shooter")
	#draw_cheat_ghost("Combat Training")
	#draw_cheat_ghost("Jessica Jones")
	#draw_cheat("Mockingbird")
	#draw_cheat("Sector Scan", 2)
	#draw_cheat("Energy")
	#draw_cheat("Genius")
	#draw_cheat("Agent 13 - Sharon Carter")						
	

	cfc.LOG_DICT(guidMaster.guid_to_object)
		
	for i in range (get_team_size()): 
		heroZones[i+1].reorganize()

	while are_cards_still_animating():
		yield(get_tree().create_timer(0.1), "timeout")



	var scheme = null
	while !scheme: #in network settings, this varialbe sometimes takes some time to get to us
		scheme = gameData.get_main_scheme()
		yield(get_tree().create_timer(0.1), "timeout")
		
	var func_return = scheme.execute_scripts_no_stack(scheme, "setup")
	if func_return is GDScriptFunctionState && func_return.is_valid():
		yield(func_return, "completed")		
	_end_setup_step(LOADING_STEPS.SETUP_CAMPAIGN)

#Setup Step 13 (campaign mode), once the scenario is set up (its main
#scheme is on its playing side, the cards its setup revealed in play)
func setup_campaign():
	var func_return = run_campaign_setup()
	if func_return is GDScriptFunctionState && func_return.is_valid():
		yield(func_return, "completed")
	_end_setup_step(LOADING_STEPS.SETUP_FINISH)

func setup_finish():
	var scheme = gameData.get_main_scheme()
	var func_return = null

	############
	#Setup Step 14: Draw Cards. Each player draws cards from their deck
	# until they have cards equal in number to their hand size
	# (including modifiers), as listed near the bottom of their
	# identity card.

	#############
	draw_starting_hand()	
		

#	#test printed texts output
#	var all_printed_text = {}
#	for card in get_all_cards(true):
#		card.get_printed_text("no_an_actual_id")
#		all_printed_text[card.canonical_name + " #" + card.canonical_id] = cfc._cached_printed_text[TranslationServer.get_locale().to_lower()][card.canonical_id]
#
#	var file:File = File.new()
#	var error = file.open("user://printed_texts.json", File.WRITE)
#	if error == OK:
#		file.store_string(JSON.print(all_printed_text, '\t'))
#		file.close()	
	
		
	#execute setup for remaining cards, if any
	execute_cards_on_load()
	for card in get_all_cards(true):
		# we want to avoid running setup 
		# for scheme and heroes, because we run them already in some other part of the code
		var type_code = card.get_property("type_code")
		var has_victory = card.get_property("victory", null)
		if has_victory != null:
			_has_victory_cards = true
		if _flipped_away_at_setup.has(card):
			continue
		if !type_code in ["side_scheme", "main_scheme", "hero", "alter_ego"]: 
			func_return = card.execute_scripts_no_stack(card, "setup")
			if func_return is GDScriptFunctionState && func_return.is_valid():
				yield(func_return, "completed")
				
	#function overrides e.g. for Domino		
	load_function_overrides()			

	func_return = scheme.execute_scripts_no_stack(scheme, "post_setup")
	if func_return is GDScriptFunctionState && func_return.is_valid():
		yield(func_return, "completed")	


	while villain._post_load_move or cfc.NMAP["deck_villain"].is_shuffling:
		yield(get_tree().create_timer(0.05), "timeout")	


	#TODO better way to do a reveal ?
	#a villain or scheme already revealed during setup (a side it flipped to:
	#Attack on Knowhere - 1A flips to 1B, revealed then, now that the setup
	#flow plays its "for each player" reveal) isn't revealed again
	var current_villain = get_villain_card()
	if current_villain and _revealed_at_setup.has(current_villain):
		pass
	elif current_villain:
		func_return = current_villain.execute_scripts_no_stack(current_villain, "reveal")
		if func_return is GDScriptFunctionState && func_return.is_valid():
			yield(func_return, "completed")	
	else:
		var _error = 1		
				

	if !_revealed_at_setup.has(scheme):
		func_return = scheme.execute_scripts_no_stack(scheme, "reveal")
		if func_return is GDScriptFunctionState && func_return.is_valid():
			yield(func_return, "completed")
	_revealed_at_setup = {}		

	if !_has_victory_cards:
		cfc.NMAP["victory_display"].visible = false
		
	#the restart point (SaveManager.restart_path) is saved once setup has fully
	#resolved, when the first step starts (see GameData.save_restart_point)
	gameData.restart_point_pending = true

	_end_setup_step(LOADING_STEPS.READY_TO_START)

#a setup step is over once the game flow has nothing left (the scripts it
#started: sequences, cards revealed, choices): then this client is ready for
#the next one. After the last one the setup flow stops (the game flow then
#waits for the game to start)
func _end_setup_step(next_step):
	var func_return = gameData.wait_for_setup_flow()
	if func_return is GDScriptFunctionState && func_return.is_valid():
		yield(func_return, "completed")
	if next_step == LOADING_STEPS.READY_TO_START:
		gameData.stop_setup_flow()
	cfc._rpc(self,"ready_for_step", next_step)

#the campaign's Setup steps: a "campaign_setup" rule of the game observer
#(ScenarioDeckData._add_campaign_setup). The cards the campaign added to the
#decks are already in play if they have the setup keyword (step 11)
func run_campaign_setup():
	#expert campaign: each hero starts with the hit points it had at the end
	#of the last scenario won (CampaignState, -1: all)
	if gameData.is_campaign_game() and gameData.campaign.expert_campaign:
		for i in get_team_size():
			var hit_points = gameData.campaign.get_hit_points(i)
			if hit_points < 0:
				continue
			var identity = gameData.get_identity_card(i + 1)
			if !identity:
				continue
			var damage = int(identity.get_property("health", 0)) - hit_points
			if damage > 0:
				identity.tokens.mod_token("damage", damage)
	var func_return = _run_campaign_setup_rule("campaign_setup")
	if func_return is GDScriptFunctionState && func_return.is_valid():
		yield(func_return, "completed")
	#then each player's tasks (their choices, their reveals), in player order
	var first = gameData.first_player_hero_id()
	for i in get_team_size():
		var hero_id = (first - 1 + i) % get_team_size() + 1
		#that player is the one playing during their tasks (as for a priority
		#script with override_hero_id, GameData): a decision of theirs is
		#only authorized while they're the current local hero (2 heroes on
		#one client: hero 2's choice waited for a remote decision)
		gameData.force_current_playing_hero(hero_id)
		func_return = _run_campaign_setup_rule("campaign_setup_player" + str(hero_id), {"override_hero_id": hero_id})
		if func_return is GDScriptFunctionState && func_return.is_valid():
			yield(func_return, "completed")
		gameData.reset_forced_current_playing_hero(hero_id)
	gameData.select_current_playing_hero(first)

func _run_campaign_setup_rule(trigger: String, trigger_details := {}):
	for scriptable in gameData.theGameObserver.get_children():
		if !scriptable.has_method("retrieve_scripts") or !scriptable.retrieve_scripts(trigger):
			continue
		var func_return = scriptable.execute_scripts_no_stack(scriptable, trigger, trigger_details.duplicate())
		if func_return is GDScriptFunctionState && func_return.is_valid():
			yield(func_return, "completed")

func remove_villain(card):
	return villain.remove_villain(card)

func get_villain_card():
	return villain.get_villain()

func set_active_villain(card):
	villain.set_active_villain(card)

func load_villain(card_id, call_preloaded = {"shuffle" : false}):
	return villain.load_villain(card_id, call_preloaded)

func load_scheme(card_id, call_preloaded = {"shuffle" : false}):
	return villain.load_scheme(card_id, call_preloaded)

func load_heroes():
	var hero_count: int = get_team_size()
	for i in range (hero_count): 
		var _alter_ego = heroZones[i+1].load_starting_identity()


	
func count_amplify_icons(display_hint = true):
	var total_amplify = 0
	for card in get_all_cards():
		if card.is_boost(): #skip boost cards
			continue
		if card.is_inactive_attachment(): #tucked cards are not in play
			continue
		var amplify = card.get_property("scheme_amplify", 0, true)
		if amplify and display_hint:
			card.hint("Amplify", Color8(100,255,150))
		total_amplify += amplify
	return total_amplify	

func hide_all_hands():
	#exchange hands
	for i in range (CFConst.MAX_TEAM_SIZE):
		for v in ["GhostHand", "Hand"]:
			var old_hand: Hand = get_node("%" + v + str(i+1))
			if old_hand.is_in_group("bottom"):	
				old_hand.remove_from_group("bottom") #todo fix hack
			WCUtils.disable_and_hide_node(old_hand)
			old_hand.re_place()	
			old_hand.position = Vector2(20000, 20000)	

	

func init_hero_zones():
	var hero_count: int = get_team_size()
	if hero_count == heroZones.size():
		return
	while hero_count < heroZones.size():
		var last_index = heroZones.size()
		heroZones[last_index].queue_free()
		heroZones.erase(last_index)
	
	while hero_count > heroZones.size():
		var index = heroZones.size()+1
		var new_hero_zone = heroZone.instance()
		new_hero_zone.name = "HeroZone" + str(index)
		add_child(new_hero_zone)
		new_hero_zone.set_player(index)
		new_hero_zone.rect_position = Vector2(500, 600) #TODO better than this
		heroZones[index] = new_hero_zone		

# Returns an array with all children nodes which are of Card class
func get_all_cards(include_piles = false) -> Array:
	var cardsArray := []
	for obj in get_children():
		if obj as Card: cardsArray.append(obj)
	#The order of the board's children is local: it depends on when each
	#client finished moving a card onto the board (animations, frame rate).
	#Anything that loops over these cards to add scripts to the stack must
	#see the same order on every client, e.g. readying cards in PLAYER_READY
	#(ready_card desync: Nick Fury before Stark Tower on one client only)
	if gameData.is_multiplayer_game:
		cardsArray.sort_custom(WCUtils, "sort_objects_by_guid")
	cardsArray += $VillainZone.get_all_cards() #technically villain zone has no cards AFAIK

	if !include_piles:
		return(cardsArray)
		
	#get everything in hands	
	for i in range(get_team_size()):
		var hand:Hand = cfc.NMAP["hand" + str(i+1)]
		cardsArray +=hand.get_all_cards()
		var ghost_hand:Hand = cfc.NMAP["ghosthand" + str(i+1)]
		cardsArray +=ghost_hand.get_all_cards()		
		
	#get everything in other piles
	#villain piles
	var GRID_SETUP = gameData.scenario.grid_setup	
	for grid_name in GRID_SETUP.keys():
		var grid_info = GRID_SETUP[grid_name]
		if "pile" == grid_info.get("type", ""):
			var pile:Pile = cfc.NMAP[grid_name]
			cardsArray +=pile.get_all_cards()
			
	#hero piles
	var hero_grid_setup = get_hero_grid_setup()
	for i in range(get_team_size()):
		var hero_id = i+1
		for grid_name in hero_grid_setup.keys():
			var grid_info = hero_grid_setup[grid_name]
			var real_grid_name = grid_name + str(hero_id)		
			if "pile" == grid_info.get("type", ""):
				var pile:Pile = cfc.NMAP.get(real_grid_name, null)
				if pile:
					cardsArray += pile.get_all_cards()
	
	return cardsArray		

func get_top_card_of_each_pile():
	var cardsArray := []

	#get everything in other piles
	#villain piles
	var GRID_SETUP = gameData.scenario.grid_setup	
	for grid_name in GRID_SETUP.keys():
		var grid_info = GRID_SETUP[grid_name]
		if "pile" == grid_info.get("type", ""):
			var pile:Pile = cfc.NMAP[grid_name]
			var top_card = pile.get_top_card()
			if top_card: 
				cardsArray.append(top_card)
			
	#hero piles
	var hero_grid_setup = get_hero_grid_setup()
	for i in range(get_team_size()):
		var hero_id = i+1
		for grid_name in hero_grid_setup.keys():
			var grid_info = hero_grid_setup[grid_name]
			var real_grid_name = grid_name + str(hero_id)		
			if "pile" == grid_info.get("type", ""):
				var pile:Pile = cfc.NMAP[real_grid_name]
				var top_card = pile.get_top_card()
				if top_card: 
					cardsArray.append(top_card)
	
	return cardsArray	

func get_all_cards_controlled_by(hero_id):
	var cardsArray := []
	for obj in get_children():
		if obj as Card: 
			if (obj.get_controller_hero_id() == hero_id):
				cardsArray.append(obj)
	return cardsArray	

func reset_board():
	
	for group in ["cards", "scriptables"]:
		cfc.clear_group(group)
	
	_extra_deck_names_cache = {}
	_hero_grid_layout_cache = {}
	_on_load_called = {}
	_load_override_called = {}
	gameData.stop_game()
	CVGridCardObject.queue_free_cache()
	delete_all_cards()
	_team_size = 0
	villain.reset()
	init_hero_zones()
	grid_setup()

func server_activity(on = true):
	_server_activity.visible = on
	pass

func delete_all_cards():
	#delete everything on board and grids
	var cards:Array = get_all_cards()
	for obj in cards:
		remove_child(obj)
		$Garbage.add_child(obj)
		obj.queue_free()
		
	#delete everything in hands	
	for i in range(get_team_size()):
		var hand:Hand = cfc.NMAP["hand" + str(i+1)]
		hand.delete_all_cards()
		
	#delete everything in other piles
	var GRID_SETUP = gameData.scenario.grid_setup	
	for grid_name in GRID_SETUP.keys():
		var grid_info = GRID_SETUP[grid_name]
		if "pile" == grid_info.get("type", ""):
			var pile:Pile = cfc.NMAP.get(grid_name, null)
			if pile:
				pile.delete_all_cards()
		else: #it's a grid
			var grid: BoardPlacementGrid = cfc.NMAP.board.get_grid(grid_name)
			if grid:
				grid.delete_all_slots_but_one()
			
	var hero_grid_setup = get_hero_grid_setup()
	for i in range(get_team_size()):
		var hero_id = i+1
		for grid_name in hero_grid_setup.keys():
			var grid_info = hero_grid_setup[grid_name]
			var real_grid_name = grid_name + str(hero_id)		
			if "pile" == grid_info.get("type", ""):
				var pile:Pile = cfc.NMAP.get(real_grid_name)
				if pile:
					pile.delete_all_cards()
			else: #it's a grid
				var grid: BoardPlacementGrid = cfc.NMAP.board.get_grid(real_grid_name)
				if grid:
					grid.delete_all_slots_but_one()								

func _close_game(next_scene = "res://src/wc/MainMenu.tscn"):
	cfc.quit_game()
	get_tree().change_scene(next_scene)
	

func _reload_last_save():
	gameData.reload_round_savegame(gameData.current_round)

	
# This function is to avoid relating the logic in the card objects
# to a node which might not be there in another game
# You can remove this function and the FancyMovementToggle button
# without issues
func _on_FancyMovementToggle_toggled(_button_pressed) -> void:
#	cfc.game_settings.fancy_movement = $FancyMovementToggle.pressed
	cfc.set_setting('fancy_movement', $FancyMovementToggle.pressed)


func _on_OvalHandToggle_toggled(_button_pressed: bool) -> void:
	cfc.set_setting("hand_use_oval_shape", $OvalHandToggle.pressed)
	for c in cfc.NMAP.hand1.get_all_cards(): #TODO fix? Or delete
		c.reorganize_self()


# Reshuffles all Card objects created back into the deck
func _on_ReshuffleAllDeck_pressed() -> void:
	reshuffle_all_in_pile(cfc.NMAP.deck)


func get_enemies_engaged_with(hero_id, include_villains = true):
	var grid = get_grid("enemies" + str(hero_id))
	var result = grid.get_all_cards()
	if include_villains:
		result+= gameData.get_villains()
	return result
	
func _on_ReshuffleAllDiscard_pressed() -> void:
	reshuffle_all_in_pile(cfc.NMAP.discard)

func reshuffle_all_in_pile(pile = cfc.NMAP.deck):
	cfc.add_ongoing_process(self, "reshuffle_all_in_pile")
	for c in get_tree().get_nodes_in_group("cards"):
		if c.get_parent() != pile and c.state != Card.CardState.DECKBUILDER_GRID:
			c.move_to(pile)
			yield(get_tree().create_timer(0.1), "timeout")
	# Last card in, is the top card of the pile
	var last_card : Card = pile.get_top_card()
	if last_card._tween.is_active():
		yield(last_card._tween, "tween_all_completed")
	yield(get_tree().create_timer(0.2), "timeout")
	pile.shuffle_cards()
	cfc.remove_ongoing_process(self, "reshuffle_all_in_pile")


# Button to change focus mode
func _on_ScalingFocusOptions_item_selected(index) -> void:
	cfc.set_setting('focus_style', index)


# Button to make all cards act as attachments
func _on_EnableAttach_toggled(button_pressed: bool) -> void:
	for c in get_tree().get_nodes_in_group("cards"):
		if button_pressed:
			c.attachment_mode = Card.AttachmentMode.ATTACH_BEHIND
		else:
			c.attachment_mode = Card.AttachmentMode.DO_NOT_ATTACH


func _on_Debug_toggled(button_pressed: bool) -> void:
	cfc._debug = button_pressed

# Loads card decks
func load_cards() -> void:
	for i in range(gameData.get_team_size()):
		var hero_id = i+1
		var hero_deck_data: HeroDeckData = gameData.get_team_member(hero_id)["hero_data"] 
		var card_datas = hero_deck_data.get_deck_cards()

		#campaign mode: the cards the campaign added to this deck, and the
		#cards it banned (allies under Hydra Prison)
		var campaign_banned = []
		#the cards this deck loses for this scenario only (one copy each)
		var campaign_removed = []
		if gameData.is_campaign_game():
			campaign_banned = gameData.CampaignStepsScript.get_banned_cards(gameData.campaign)
			var campaign_info = gameData.scenario.get_scenario_option("campaign")
			campaign_removed = gameData.CampaignStepsScript.get_removed_cards(gameData.campaign, str(campaign_info.get("node", "")))
			#the deck's own list is cached: not to be changed
			card_datas = card_datas.duplicate()
			for campaign_card_id in gameData.CampaignStepsScript.get_extra_deck_cards(gameData.campaign, hero_id):
				var campaign_card_data = cfc.get_card_by_id(campaign_card_id)
				if campaign_card_data:
					card_datas.append(campaign_card_data)
	
		var card_info:Array = []
		var set_aside_info: Array = []
		for card_data in card_datas:
			var card_id = card_data["code"]
			var type_code = card_data["type_code"]
			if card_id in campaign_banned:
				continue
			if card_id in campaign_removed:
				campaign_removed.erase(card_id)
				continue
			if type_code in ["hero", "alter_ego"]:
				var _error = 1
				continue
			if card_data.get("permanent", false):
				set_aside_info.append({
					"card" : card_id,
					"owner_hero_id": hero_id
				})					
			else:	
				card_info.append({
					"card" : card_id,
					"owner_hero_id": hero_id
				})

		var set_aside_datas = hero_deck_data.get_extra_deck_cards()
		
		
		#we also load the hero side of the card to set aside
		set_aside_datas.append(hero_deck_data.get_hero_card_data())
		for card_data in set_aside_datas:
			var card_id = card_data["code"]
			
			#address cases where the deck info already contains the extra card_id (e.g. Vision)
			var already_exists = false
			for existing_card_id in set_aside_info:
				if existing_card_id["card"] == card_id:
					already_exists = true
					break
			if already_exists:
				continue
			var quantity = card_data.get("_setup_quantity", 1)
			for _q in quantity:
				set_aside_info.append({
					"card" : card_id,
					"owner_hero_id": hero_id
				})					

		#Linked" cards need to be added to the set_aside area
		for card_data in card_datas:
			var card_id = card_data["code"]
			var other_cards = cfc.get_cards_linked_to(card_id)
			for other_card in other_cards:
				set_aside_info.append({
					"card" : other_card,
					"owner_hero_id": hero_id
				}					)
							
		load_cards_to_pile(card_info, "deck" + str(hero_id))
		load_cards_to_pile(set_aside_info, "set_aside")
	unique_team_up_replace()

#Since MC 1.8, when playing with multiple heroes, 
#if one of the identity-specific allies conflicts with
#a hero, we replace it with a team-up card
func unique_team_up_replace():
	if gameData.get_team_size() < 2:
		return
	var all_unique_allies = []
	var to_replace = []
	for i in range(gameData.get_team_size()):
		var hero_id = i+1
		var deck:Pile = cfc.NMAP.get("deck" + str(hero_id))
		if !deck:
			return
		for card in deck.get_all_cards():
			if card.get_property("type_code") == "ally":
				if card.get_property("is_unique", false):
					if card.get_property("faction_code", "") == "hero":
						all_unique_allies.append({"deck_id": hero_id, "card": card})

	for i in range(gameData.get_team_size()):
		var hero_id = i+1
		var hero_deck_data = gameData.get_team_member(hero_id)["hero_data"]
		var hero_card_data = cfc.get_card_by_id(hero_deck_data.get_hero_id())
		var alter_ego_id = hero_card_data.get("back_card_code", "")	
		var alter_ego_card_data = cfc.get_card_by_id(alter_ego_id)			

		var unique_data = {
			"alter_ego_title":  alter_ego_card_data["shortname"].to_lower(),
			"subtitle" : alter_ego_card_data.get("subname", "").to_lower(),
			"title": hero_card_data["shortname"].to_lower()
		}
		for card_info in all_unique_allies:
			var card = card_info["card"]
			var card_data = {
				"title":  card.get_property("shortname", "").to_lower(),
				"subtitle" : card.get_property("subname", "").to_lower(),			
			}
			var card_match = WCUtils.unique_cards_match(unique_data, card_data)
			if card_match:
				var other_hero_id = card_info["deck_id"]
				var other_hero_deck_data = gameData.get_team_member(other_hero_id)["hero_data"]
				var other_hero_card_data = cfc.get_card_by_id(other_hero_deck_data.get_hero_id())
				var other_alter_ego_id = other_hero_card_data.get("back_card_code", "")	
				var other_alter_ego_card_data = cfc.get_card_by_id(other_alter_ego_id)			

				var other_unique_data = {
					"alter_ego_title":  other_alter_ego_card_data["shortname"].to_lower(),
					"subtitle" : other_alter_ego_card_data.get("subname", "").to_lower(),
					"title": other_hero_card_data["shortname"].to_lower()
				}				
				to_replace.append({"deck_id": card_info["deck_id"], "card": card, "team_up": [unique_data, other_unique_data]})

	var replacement_happened:PoolStringArray = []
	for replacement in to_replace:
		var card = replacement["card"]
		var new_code = WCUtils.find_team_up_card(replacement["team_up"])
		if can_add_card_to_deck(new_code, replacement["deck_id"]):
			var desc = card.canonical_name
			card.load_from_card_id(new_code)
			desc+= " --> " + card.canonical_name
			replacement_happened.append(desc)
	
	if replacement_happened:
		var description = replacement_happened.join("\n")
		while cfc.get_modal_menu():
			yield(cfc.get_tree(), "idle_frame")		
		var confirm = _OPTIONAL_CONFIRM_SCENE.instance()
		cfc.add_modal_menu(confirm)
		confirm.simple_message(tr("TITLE_CARDS_REPLACED_AT_SETUP"), description, "rules_1.8_teamup_replacement")
		# We have to wait until the player has finished selecting an option
		yield(confirm,"selected")
		# Garbage cleanup
		cfc.remove_modal_menu(confirm)
		confirm.queue_free()	
		

var _enforce_deckbuilding_rules = true
func can_add_card_to_deck(card_id, deck_id):
	if !card_id:
		return false

	if !_enforce_deckbuilding_rules:
		return true

	var deck:Pile = cfc.NMAP.get("deck" + str(deck_id))
	if !deck:
		return false
		
	return WCUtils.can_add_card_to_deck(card_id, deck.get_all_cards())






func get_owner_from_pile_name(pile_name:String):
	#exception for piles controlled by the player but where cards belong to villain
	#tmp_pile1..3 are not a player's piles: their number is not a hero id
	if pile_name.begins_with("encounters") or pile_name.begins_with("enemies") or pile_name.begins_with("tmp_pile"):
		return 0 #villain
		
	for i in CFConst.MAX_TEAM_SIZE:
		var hero_id = i+1
		if (pile_name.ends_with(str(hero_id))):
			return hero_id
	return 0 #villain
	
func get_controller_from_pile_name(pile_name:String):	
	return gameData.get_grid_controller_hero_id(pile_name)
#things to do after everything is properly loaded.
#This will trigger execute_scripts
#so all clients need to be loaded before calling this
func post_load_move():
	for card in _post_load_move:
		var data = _post_load_move[card]
		var pile_name = data.get("grid", "")
		var host_guid = data.get("host_guid", "")
		var host_id = data.get("host_id", "")
		var facedown = data.get("facedown", false)
		
		if (pile_name):
			var grid: BoardPlacementGrid = cfc.NMAP.board.get_grid(pile_name)
			var slot: BoardPlacementSlot
			if grid:
				slot = grid.find_available_slot()
				if slot:
					card.move_to(cfc.NMAP.board, -1, slot)
					if card.is_card_type("villain"):
						villain.add_villain(card)
		var host_card
		if host_guid:
			host_card = guidMaster.get_object_by_guid(host_guid)
		elif host_id:
			host_card = find_card_by_name(host_id)
			
		if host_card:
			card.attach_to_host(host_card,false, ["disable_attached_signal"])
			if facedown:
				card.set_is_faceup(false, false)
				
	for card in _post_load_move:				
		#card.interruptTweening()
		#refresh potential abilities (used e.g. for Magik)
		card.execute_scripts(card, "unblank")
		card.reorganize_self()	
	 
	#reset temp load variables	
	_post_load_move = {}
	
	execute_cards_on_load()
	load_function_overrides()
		
	return			

var _on_load_called = {}
func execute_cards_on_load():
	for card in get_all_cards(true):
		if _on_load_called.get(card,false):
			continue
		var func_return = card.execute_scripts_no_stack(card, "on_load")
		_on_load_called[card] = true
		if func_return is GDScriptFunctionState && func_return.is_valid():
			yield(func_return, "completed")	

var _load_override_called = {}
func load_function_overrides():
	for card in get_all_cards(true):
		if _load_override_called.get(card,false):
			continue
		_load_override_called[card] = true		
		var function_overrides = card.retrieve_scripts("function_overrides") 
		if function_overrides:		
			gameData.theGameObserver.add_function_overrides(card, function_overrides)


func load_cards_to_pile(card_data:Array, pile_name):
	var card_array = []
	var pile_owner = get_owner_from_pile_name(pile_name)
	var pile_controller = get_controller_from_pile_name(pile_name)	


	for card in card_data:
		var card_id_or_name:String = card["card"]
		var card_owner = card.get("owner_hero_id", pile_owner)
		
		#card_id here is either a card id or a card name, we try to accomodate for both
		var card_id = cfc.get_corrected_card_id(card_id_or_name)
		if !card_id:
			var _error = 1
			cfc.LOG("error, couldn't find card named " + str(card_id_or_name))
			continue
		var new_card:WCCard = cfc.instance_card(card_id, card_owner)
		if card.has("guid"):
			_guid_translation[card["guid"]] = new_card.get_guid()
			#transforming inplace. Dangerous ?
			#card["guid"] = new_card.get_guid()
		#a player card attached to another card ("others", loaded with an
		#empty pile name) is controlled by its owner. The controller is not
		#saved, and that pile has no controller (0): a loaded event tucked
		#under Echo, controlled by nobody, was out of reach of its owner's
		#scripts ("hand" did not become "hand1": Photographic Reflexes could
		#not be discarded) and its effects had no hero. Encounter
		#attachments get the controller of their host when attached
		#(attach_to_host)
		var keep_owner_as_controller = (pile_name == "" and card_owner > 0)
		if card_owner != pile_controller and !keep_owner_as_controller:
			new_card.set_controller_hero_id(pile_controller)
		#new_card.load_from_json(card)
		card_array.append(new_card)
		card_to_card_data[new_card] = card

	for card in card_array:
		if (pile_name and cfc.NMAP.has(pile_name)): #it's a pile
			cfc.NMAP[pile_name].add_child(card)
			card._determine_idle_state()
		else: #it's a grid or the board
			#TODO cleaner way to add the card there?
			#card.set_is_faceup(true)	
			add_child(card)
			card._determine_idle_state()
			var host_guid = card_to_card_data[card].get("host_guid", "")
			var host_id = card_to_card_data[card].get("host", "")
			if "#" in host_id:
				var tmp_id = cfc.get_corrected_card_id(host_id)
				if tmp_id:
					host_id = tmp_id
				
			_post_load_move[card] = {
				"grid": pile_name, 
				"host_id": host_id,
				"host_guid": host_guid,
				"facedown": card_to_card_data[card].get("facedown", {})
			} 

		card.load_from_json(card_to_card_data[card])

		#dirty way to set some important variables
		if (pile_name == "villain"):
			villain.set_active_villain(card)
		if (pile_name.begins_with("identity")):
			heroZones[pile_owner].set_identity_card(card)

	for card in card_array:				
		#card.interruptTweening()
		card.reorganize_self()		
	if (pile_name and cfc.NMAP.has(pile_name)): #it's a pile
		cfc.NMAP[pile_name].re_place()
	return card_array
			
func load_cards_to_grid(card_data:Array, grid_name):
	load_cards_to_pile(card_data, grid_name)	
	return

func export_cards_to_json(pile_name, cards) -> Dictionary:
	var export_arr:Array = []
	for card in cards:
		var card_description = card.export_to_json()
		export_arr.append(card_description)
	var result:Dictionary = {pile_name : export_arr}	
	return result	

func export_pile_to_json(pile_name, seen_cards:= {}) -> Dictionary:
	var pile: CardContainer = cfc.NMAP[pile_name]
	var cards:Array = pile.get_all_cards()
	for card in cards:
		seen_cards[card] = true
	return export_cards_to_json(pile_name, cards)
	
func export_grid_to_json(grid_name, seen_cards:= {}) -> Dictionary:
	var grid:BoardPlacementGrid = get_grid(grid_name)
	var cards:Array = grid.get_all_cards()	
	for card in cards:
		seen_cards[card] = true
	return export_cards_to_json(grid_name, cards)	

#starting keyword:
#A card with starting may be added to its owner’s starting
#hand during setup. Each deck cannot include more than
#one card with starting. Before drawing their starting hand
#during player setup, each player with a starting card in their
#deck may search their deck for that card and add it as the first
#card of their starting hand. That card does count against their
#hand size and can be discarded for the mulligan.

#TODO hack: for now we force put it at the top of the drawing pile if it exists
#expected long term: thep layer should have a choice
func starting_cards():
	for i in range(gameData.get_team_size()):
		var to_move = []
		var pile_name = "deck" + str(i+1)
		var pile:Pile = cfc.NMAP[pile_name]
		for card in pile.get_all_cards():
			if card.get_property("starting", 0, true):
				to_move.append(card)
		for card in to_move:
			pile.move_card_to_top(card)
	
		
func shuffle_decks() -> void:
	for i in range(gameData.get_team_size()):
		var pile_name = "deck" + str(i+1)
		var pile = cfc.NMAP[pile_name]
		while pile.are_cards_still_animating():
			yield(pile.get_tree().create_timer(0.2), "timeout")
		cfc.LOG("shuffling deck " + str(pile_name))
		if gameData.testSuite:
			#accelerate for testSuite stuff (remove animation)
			pile.shuffle_cards(false)
		else:	
			#normal gameplay
			pile.shuffle_cards()
	
func draw_starting_hand() -> void:
	gameData.draw_all_players()


func draw_cheat(cardName : String, hero_id = 1) -> void:
	var hero_str = str(hero_id)
	var card_key = cfc.get_corrected_card_id(cardName)
	var card = cfc.instance_card(card_key, hero_id)
	var pile = cfc.NMAP["deck" + hero_str]
	var hand = cfc.NMAP["hand" + hero_str]
	pile.add_child(card)
	hand.draw_card (pile)

func draw_cheat_ghost(cardName : String) -> void:
	draw_cheat(cardName, "ghosthand1")
	
	
func are_cards_still_animating(check_everything:bool = true) -> bool:
	for c in get_all_cards():
		if c.is_animating_with_watchdog():
			return(true)
	
	if (!check_everything):
		return false

	#check hands	
	for i in range(gameData.get_team_size()):
		var hand:Hand = cfc.NMAP["hand" + str(i+1)]
		if (hand.are_cards_still_animating()):
			return true
		
	#check other piles
	#Villain piles
	var GRID_SETUP = gameData.scenario.grid_setup	
	for grid_name in GRID_SETUP.keys():
		var grid_info = GRID_SETUP[grid_name]
		if "pile" == grid_info.get("type", ""):
			var pile:Pile = cfc.NMAP.get(grid_name, null)
			if (pile and pile.are_cards_still_animating()):
				return true
	#hero piles
	var hero_grid_setup = get_hero_grid_setup()		
	for i in range(gameData.get_team_size()):
		var hero_id = i+1
		for grid_name in hero_grid_setup.keys():
			var grid_info = hero_grid_setup[grid_name]
			var real_grid_name = grid_name + str(hero_id)		
			if "pile" == grid_info.get("type", ""):
				var pile:Pile = cfc.NMAP.get(real_grid_name, null)
				if (pile and pile.are_cards_still_animating()):
					return true					
			
	return(false)				

func _on_DeckBuilder_pressed() -> void:
	cfc.game_paused = true
	$DeckBuilderPopup.popup_centered_minsize()

func _on_DeckBuilder_hide() -> void:
	cfc.game_paused = false


func _on_BackToMain_pressed() -> void:
	cfc.quit_game()
	get_tree().change_scene("res://src/wc/MainMenu.tscn")

#the hero whose board layout and hand are shown: the current local hero,
#or for a moment another player's hero whose HeroPhase badge is hovered
#(peek_hero / end_peek)
var _shown_hero_id := 0
var _peeked_hero_id := 0

func _current_playing_hero_changed (trigger_details: Dictionary = {}):
	var previous_hero_id = trigger_details["before"]
	#a peek may be showing another hero: that's the one to hide
	if _shown_hero_id:
		previous_hero_id = _shown_hero_id
	#a real change of hero ends a peek
	_peeked_hero_id = 0
	show_hero_view(trigger_details["after"], previous_hero_id)

#multiplayer: shows another player's hero board and hand while the mouse
#is over their HeroPhase badge. end_peek() goes back to the local hero
func peek_hero(hero_id: int):
	if !_shown_hero_id:
		_shown_hero_id = gameData.get_current_local_hero_id()
	if !hero_id or !_shown_hero_id or hero_id == _shown_hero_id:
		return
	#not while a card is being targeted or dragged: the cards would move
	#under the arrow
	if gameData.is_targeting_ongoing() or cfc.card_drag_ongoing:
		return
	_peeked_hero_id = hero_id
	show_hero_view(hero_id, _shown_hero_id)

func end_peek(hero_id: int):
	if !_peeked_hero_id or hero_id != _peeked_hero_id:
		return
	_peeked_hero_id = 0
	show_hero_view(gameData.get_current_local_hero_id(), _shown_hero_id)

func is_peeking() -> bool:
	return _peeked_hero_id != 0

#shows a hero's board layout (their zones in front, the others small) and
#their hand
func show_hero_view(new_hero_id, previous_hero_id):
	_shown_hero_id = new_hero_id
	for container in get_tree().get_nodes_in_group("hands"):
		container.disable()
	for v in ["GhostHand", "Hand"]:
		var new_hand: Hand = get_node("%" + v + str(new_hero_id))	
		new_hand.add_to_group("bottom")		
		WCUtils.enable_and_show_node(new_hand)
		new_hand.enable()
		new_hand.re_place()	

	init_board_organizers(new_hero_id)

	if (previous_hero_id == new_hero_id):
		return

	#exchange hands
	for v in ["GhostHand", "Hand"]:
		var old_hand: Hand = get_node("%" + v + str(previous_hero_id))	
		if old_hand.is_in_group("bottom"):
			old_hand.remove_from_group("bottom") #todo fix hack
		WCUtils.disable_and_hide_node(old_hand)
		old_hand.re_place()	
		old_hand.position = Vector2(20000, 20000)	
		var new_hand: Hand = get_node("%" + v + str(new_hero_id))
		new_hand.add_to_group("bottom")		
		WCUtils.enable_and_show_node(new_hand)
		new_hand.enable()					

	for v in ["GhostHand", "Hand"]:
		var new_hand: Hand = get_node("%" + v + str(new_hero_id))
		new_hand.re_place()

	#disable and reenable focus to update cards accessible by keyboard
	disable_focus_mode()
	enable_focus_mode()





func savestate_to_json() -> Dictionary:
	
	#force refresh card status before saving game
	#we try to minimize expensive calls, so this only calls
	#functions for which I've seen errors in the past	
	for card in get_all_cards(true):
		card.refresh_dummy_alterants()
		
	var json_data:Dictionary = {}
	var seen_cards:= {}
	var GRID_SETUP = gameData.scenario.grid_setup	
	for grid_name in GRID_SETUP.keys():
		var grid_info = GRID_SETUP[grid_name]
		if "pile" == grid_info.get("type", ""):
			json_data.merge(export_pile_to_json(grid_name, seen_cards))
		else:
			json_data.merge(export_grid_to_json(grid_name, seen_cards))

	var hero_grid_setup = get_hero_grid_setup()
	for i in range(gameData.get_team_size()):
		var hero_id = i+1

		for grid_name in hero_grid_setup.keys():
			var grid_info = hero_grid_setup[grid_name]
			var real_grid_name = grid_name + str(hero_id)		
			if "pile" == grid_info.get("type", ""):
				json_data.merge(export_pile_to_json(real_grid_name, seen_cards))
			else:
				json_data.merge(export_grid_to_json(real_grid_name, seen_cards))
				
		#save hand	
		var hand_name = "hand" + str(hero_id)
		json_data.merge(export_pile_to_json(hand_name, seen_cards))	
	
	#orphan cards (not in pile or grid)
	var other_cards = []
	for card in get_all_cards():
		if ! seen_cards.get(card, false):
			other_cards.append(card)
	if other_cards:
		#other cards don't come back in the right order, due to how cards
		#are added to the game in the first place
		#doing this sort for now until I figure out something better
		var json_dict = export_cards_to_json("others", other_cards)
		json_dict["others"].sort_custom(WCUtils, "sort_cards")
		json_data.merge(json_dict)
		
	var result: Dictionary = {"board" : json_data}
	return result

#takes a saved guid (in a save file) and returns the matching guid in the current game
func loadgame_translate_guid(saved_guid):
	return _guid_translation.get(saved_guid, "")
	
func loadstate_from_json(json:Dictionary):
	gameData.stop_game()
	cfc.set_game_paused(true)
	_guid_translation = {}
	card_to_card_data = {}	
	
	var json_data = json.get("board", null)
	if (null == json_data):
		return #TODO Error msg

	reset_board()
	#the alterant sources listed so far are the previous game's cards (now
	#freed): until START_GAME lists the loaded ones, alterants scan every card,
	#as they do when a game is first loaded (READY_TO_LOAD)
	CFScriptUtils.reset_alterants_super_cache()
	villain.init_scenario_villains()
	
	#Load all grids with matching data
	var GRID_SETUP = gameData.scenario.grid_setup	
	for grid_name in GRID_SETUP.keys():
		var grid_info = GRID_SETUP[grid_name]
		var card_data = json_data.get(grid_name, [])
		if "pile" == grid_info.get("type", ""):
			load_cards_to_pile(card_data, grid_name)
		else:
			load_cards_to_grid(card_data, grid_name)

	var hero_grid_setup = get_hero_grid_setup()
	for i in range(gameData.get_team_size()):
		var hero_id = i+1

		for grid_name in hero_grid_setup.keys():
			var grid_info = hero_grid_setup[grid_name]
			var real_grid_name = grid_name + str(hero_id)
			var card_data = json_data.get(real_grid_name, [])		
			if "pile" == grid_info.get("type", ""):
				load_cards_to_pile(card_data, real_grid_name)
			else:
				load_cards_to_grid(card_data, real_grid_name)

		#load everything in hands	
		var hand_name = "hand" + str(hero_id)
		var card_data = json_data.get(hand_name, [])
		load_cards_to_pile(card_data, hand_name)

	#load cards that aren't on any grid or piles
	var other_data = json_data.get("others", [])
	load_cards_to_pile(other_data, "")
	
	#Post load once all GUIDs are setup
	for card_obj in _post_load_move:
		var card_data = _post_load_move[card_obj]
		var host_guid = card_data.get("host_guid", "")
		if host_guid:
			card_data["host_guid"] = _guid_translation[host_guid]
	
	for card in card_to_card_data:
		var card_data = card_to_card_data[card]
		card.second_pass_load_json(card_data)
	
	cfc._rpc(self,"ready_for_step", LOADING_STEPS.CARDS_PRELOADED_SKIP_LOAD) #tell everyone we're done preloading
	
	return
#The game engine doesn't really have a concept of double sided cards, so instead,
#when flipping such a card, we exchange it with a card from the set_aside board
func flip_doublesided_card(card:WCCard, to_card_id = ""):

	if card.get_property("cannot_flip", 0, true):
		return null	
	
	var back_code = to_card_id if to_card_id else card.get_card_back_code()
	var type_code = card.get_property("type_code")	
	
	var result = swap_card(card, back_code)
	if !result:
		return null
		
		
	if type_code in ["hero", "alter_ego"]:
		result.changed_form({"before": type_code})
		
	return result

		
func swap_card(card:WCCard, to_card_id):
	if !to_card_id:
		return null
		

	var type_code = card.get_property("type_code")			
	if type_code in ["hero", "alter_ego"]:
		card.load_from_card_id(to_card_id)
		#TODO Historically changing form meant triggering the "card_moved_to_board" and "self_moved_to_board"
		#signals. It is still required (e.g. to add specific tokens)
		#Will want to change this in the future but for now it is needed
		scripting_bus.emit_signal_on_stack(
			"card_moved_to_board",
			card,
			 {
				"destination": "board",
				"destination_grid": "",
				"source": "board",
				"tags": ["change_form"]
			}
		)
		card.execute_scripts(card, "self_moved_to_board")
		return card

	elif type_code == "villain" and to_card_id == card.get_card_back_code():
		return _flip_villain_in_place(card, to_card_id)
		
	else:
		var new_card = gameData.retrieve_from_side_or_instance(to_card_id,card.get_owner_hero_id())
		var slot = card._placement_slot
		var host = card.current_host_card
		#an attachment flipping to a card that isn't one (Mary Walker, attached
		#to the villain, flipping back to the Establish Trust side scheme):
		#the new side goes to its own grid instead of staying attached.
		#Other attached cards (boosts, attachment<->attachment or upgrade flips)
		#keep their host
		if host and !slot and _flips_out_of_attachment(card, new_card):
			host = null
			slot = _get_grid_slot_for(new_card)

		#no animation: the card is replaced in place
		if new_card.get_parent():
			if slot:
				new_card.move_to(cfc.NMAP.board, -1, slot, ["Manual", "no_animation"])
			else:
				new_card.move_to(cfc.NMAP.board, -1, null, ["Manual", "no_animation"])
		else:
			add_child(new_card)
		card.copy_modifiers_to(new_card)

		var attachments_to_move = []
		for attachment in card.attachments:
			attachments_to_move.append(attachment)
		for attachment in attachments_to_move:
			var tags = []
			if attachment.is_boost():
				tags = ["as_boost"]	
			#cards tucked under the card stay tucked (Find the Prisoners'
			#allies, under Rescue Captives once it flips)
			elif attachment.is_inactive_attachment():
				tags = ["as_inactive_attachment"]
				if !attachment.is_faceup:
					tags.append("facedown")
			tags.append("no_animation")
			attachment.attach_to_host(new_card,false, tags)			
		
		if type_code == "main_scheme":
			card.move_to(cfc.NMAP["removed_from_game"], -1, null, ["Manual", "no_animation"])
		else:
			#is more required to remove it?
			card.move_to(cfc.NMAP["set_aside"], -1, null, ["Manual", "no_animation"])
		#a side flipped away during setup doesn't run its Setup (setup_finish:
		#the cards' "setup" scripts run in any pile, Art Museum Heist's
		#Completed side, flipped to its Failed side by the campaign setup)
		if !gameData.is_game_started():
			_flipped_away_at_setup[card] = true
		#new_card._determine_idle_state()
		#new_card.move_to(cfc.NMAP.board, -1, slot)	
		if is_instance_valid(slot):
			new_card.position = slot.rect_global_position
			slot.set_occupying_card(new_card)
		new_card.set_state(Card.CardState.ON_PLAY_BOARD)

		if host:
			new_card.attach_to_host(host, false, ["Manual", "no_animation"])

		var func_return = new_card.execute_scripts(new_card, "reveal")
		while func_return is GDScriptFunctionState && func_return.is_valid():
			func_return = func_return.resume()	
		#revealed during setup: setup_finish doesn't reveal it again
		if !gameData.is_game_started():
			_revealed_at_setup[new_card] = true
			
		func_return = new_card.execute_scripts(new_card, "post_reveal")
		while func_return is GDScriptFunctionState && func_return.is_valid():
			func_return = func_return.resume()									
		#new_card.reorganize_self()
		return new_card


const _ATTACHMENT_TYPES := ["attachment", "upgrade"]

#true if card is a real attachment (not a boost) and new_card isn't one
func _flips_out_of_attachment(card, new_card) -> bool:
	if card.is_boost():
		return false
	if !(card.get_property("type_code", "") in _ATTACHMENT_TYPES):
		return false
	return !(new_card.get_property("type_code", "") in _ATTACHMENT_TYPES)

#a free slot in the grid where a card of this type enters play
#(side schemes: "schemes"), null if the type has no grid
func _get_grid_slot_for(new_card):
	var type_code = new_card.get_property("type_code", "")
	if !CFConst.TYPECODE_TO_GRID.has(type_code):
		return null
	var grid = gameData.get_encounter_target_grid(new_card)
	if !grid:
		return null
	return grid.find_available_slot()

#A villain flipping to its other side (e.g. Green Goblin and Norman Osborn)
#never leaves play: it stays the same card, like heroes changing form, so its
#attack in progress, boost cards, tokens, attachments, queued activations and
#guid all stay with it. The set aside card of the other side takes the side
#we are leaving, so that there is still one card per side (same approach as
#swap_villain for two stages of the same character)
func _flip_villain_in_place(card:WCCard, to_card_id):
	var other_side = gameData.retrieve_from_side_or_instance(to_card_id, card.get_owner_hero_id())
	other_side.load_from_card_id(card.canonical_id)
	card.load_from_card_id(to_card_id)

	#properties the new side sets up when the game loads (e.g. next_villain_on_death)
#	var func_return = card.execute_scripts_no_stack(card, "on_load")
#	while func_return is GDScriptFunctionState && func_return.is_valid():
#		func_return = func_return.resume()

	#same signals as the other in-place changes (heroes, swap_villain)
	scripting_bus.emit_signal_on_stack(
		"card_moved_to_board",
		card,
		 {
			"destination": "board",
			"destination_grid": "",
			"source": "board",
			"tags": ["change_form"]
		}
	)
	card.execute_scripts(card, "self_moved_to_board")

	var func_return = card.execute_scripts(card, "reveal")
	while func_return is GDScriptFunctionState && func_return.is_valid():
		func_return = func_return.resume()
	func_return = card.execute_scripts(card, "post_reveal")
	while func_return is GDScriptFunctionState && func_return.is_valid():
		func_return = func_return.resume()
		
	gameData.play_sfx("type_villain-next_stage")	
	return card


func count_card_per_player_in_play(unique_card:WCCard, hero_id = 0, exclude_self = false):
	var unique_name = unique_card.get_unique_name().to_lower()
	var all_cards
	if hero_id:
		all_cards = self.get_all_cards_controlled_by(hero_id)
	else:
		all_cards = self.get_all_cards()
	var result = 0
	for card in all_cards:
		if !card.is_faceup:
			continue
		if card == unique_card and exclude_self:
			continue		
		var card_unique_name = card.get_unique_name().to_lower()
		if card_unique_name == unique_name:
			result +=1
	return result
	
func unique_card_in_play(unique_card:WCCard):
	if ! unique_card.get_property("is_unique", 0, true):
		return null
		
	var unique_data = {
		"title":  unique_card.get_property("shortname", "").to_lower(),
		"subtitle" : unique_card.get_property("subname", "").to_lower(),
	}
	var type_code = unique_card.get_property("type_code", "")
	if type_code in ["hero", "alter_ego"]:
		var alter_ego_data = cfc.get_alter_ego_data(unique_card.canonical_id)
		unique_data["alter_ego_title"] = alter_ego_data.get("shortname", "").to_lower()

	
	var all_cards = self.get_all_cards()
	for card in all_cards:
		if !card.is_faceup:
			continue
		if card.is_inactive_attachment():
			continue
		if card == unique_card:
			continue
		if ! card.get_property("is_unique", 0, true):
			continue	
		var card_data = {
			"title":  card.get_property("shortname", "").to_lower(),
			"subtitle" : card.get_property("subname", "").to_lower(),
		}			
		var card_type_code = card.get_property("type_code", "")
		if card_type_code in ["hero", "alter_ego"]:
			var alter_ego_data = cfc.get_alter_ego_data(card.canonical_id)
			card_data["alter_ego_title"] = alter_ego_data.get("shortname", "").to_lower()
	
		var cards_match = WCUtils.unique_cards_match(unique_data, card_data)
		if cards_match:
			return card

		
	return null

func _on_OptionsButton_pressed():
	show_options_menu()

func show_options_menu():
	cfc.NMAP.main.show_options_menu()




#card_id_or_name can be an id, a shortname, or a name
func find_card_by_name(card_id_or_name, include_back:= false, include_piles := false, extra_properties = {}):
	if !card_id_or_name:
		return null
		
	var card_name = cfc.get_card_name_by_id(card_id_or_name)
	if !card_name:
		card_name = card_id_or_name
	card_name = card_name.to_lower()
	
	var all_cards = get_all_cards(include_piles)
	#search by full name first 
	for card in all_cards:
		if (card.canonical_name.to_lower() == card_name) and (SP.card_matches_properties (card, extra_properties)):
			return card
		if (include_back):
			var back_code = card.get_card_back_code()
			if (back_code):
				var back_data = cfc.get_card_by_id(back_code)
				if !back_data:
					continue				
				var back_name = cfc.get_card_name_by_id(back_code)
				if back_name.to_lower() == card_name and (SP.card_matches_properties (back_data, extra_properties)):
					return card
					
	#then we try shortname or subname
	for card in all_cards:
		var shortname = card.get_property("shortname", "").to_lower()
		var subname = card.get_property("subname", "").to_lower()
		if (shortname == card_name)  and (SP.card_matches_properties (card, extra_properties)):
			return card
		if (subname == card_name):
			return card			
		if (include_back):
			var back_code = card.get_card_back_code()
			if (back_code):
				var back_data = cfc.get_card_by_id(back_code)
				if !back_data:
					continue
				var back_shortname = back_data.get("shortname", "").to_lower()
				var back_subname = back_data.get("subname", "").to_lower()
				if !(SP.card_matches_properties (back_data, extra_properties)):
					continue
				if (back_shortname == card_name):
					return card
				if (back_subname == card_name):
					return card	
					
	return null

func find_card_by_property(property_name, property_value, controller_hero_id = 0):		
	for card in get_all_cards():
		if controller_hero_id:
			var controller_id = card.get_controller_hero_id()
			if controller_id != controller_hero_id:
				continue
		var property = card.get_property(property_name, null)
		if property and property == property_value:
			return card
	return null

func find_card_with_token(token_name):
	var all_cards = get_all_cards()
	for card in all_cards:
		var tokens_amount = card.tokens.get_token_count(token_name)
		if tokens_amount:
			return card
	return null

func _on_ServerActivity_gui_input(event):
	if event is InputEventMouseButton:
		if event.doubleclick and cfc.is_game_master():
			gameData.theStack.attempt_unlock()
		


func get_all_focusable_cards():
	var cards_array = get_all_cards()

	#hand, only for the current hero	
	var my_hero_id = gameData.get_current_local_hero_id()
	var hand:Hand = cfc.NMAP["hand" + str(my_hero_id)]
	cards_array += hand.get_all_cards()
	var ghost_hand:Hand = cfc.NMAP["ghosthand" + str(my_hero_id)]
	cards_array += ghost_hand.get_all_cards()
			
	return cards_array		


func get_all_pile_data():
	if !_cached_pile_data:
		_cached_pile_data = get_all_pile_data_no_cache()
	return _cached_pile_data
	
func get_all_pile_data_no_cache():	
	var pile_info = {}
	
	var GRID_SETUP = gameData.scenario.grid_setup	
	for grid_name in GRID_SETUP.keys():
		var grid_info = GRID_SETUP[grid_name]
		if "pile" == grid_info.get("type", ""):
			pile_info[grid_name] = grid_info
	#hero piles	
	var hero_grid_setup = get_hero_grid_setup()	
	for i in range(gameData.get_team_size()):
		var hero_id = i+1
		for grid_name in hero_grid_setup.keys():
			var grid_info = hero_grid_setup[grid_name]
			var real_grid_name = grid_name + str(hero_id)		
			if "pile" == grid_info.get("type", ""):
				pile_info[real_grid_name] = grid_info
	
	return pile_info	

func get_options_menu_z_index():
	return get_node("%TopMenu").z_index

func add_child_to_top_layer(child):
	var control = get_node("%TopMenuControl")
	control.add_child(child)
	#ensure the top layer stays on top for user clicks
	var last_index = get_child_count() - 1	
	move_child(get_node("%TopMenu"), last_index)

func remove_child_from_top_layer(child):
	var control = get_node("%TopMenuControl")
	if child in control.get_children():
		control.remove_child(child)
	else:
		remove_child(child)

#
# Game Controller related functions, to handle focus grabbing,
# determine which components can be reached by the controller,
# etc
#
	
func grab_default_focus():
	if !card_focus_allowed:
		return
	var hero_id = gameData.get_current_local_hero_id()
#	var hand:Hand = cfc.NMAP["hand" + str(hero_id)]
#	var card = hand.get_leftmost_card()
#	if card and card._control.focus_mode:
#		card.grab_focus()
#	else:
	var hero = gameData.get_identity_card(hero_id)
	if hero:
		hero.grab_focus()


func update_card_focus(card, details = {}):
	var control:Control = card.get_focus_control()
	control.focus_neighbour_left = ""
	control.focus_neighbour_right = ""
	control.focus_neighbour_top = ""
	control.focus_neighbour_bottom = ""
	
	if !card_focus_allowed:
		card.disable_focus_mode()
		return
	
	var parent = card.get_parent()
	if !parent:
		card.disable_focus_mode()
		return
	
	if parent == self:
		card.enable_focus_mode()
		if card == gameData.get_identity_card(gameData.get_current_local_hero_id()):
			#force grab focus when an identity comes into play. Needed because
			#otherwise we lose focus when changing form
			card.grab_focus()
		return

	card.disable_focus_mode()
	
	var hero_id = gameData.get_current_local_hero_id()
	var need_hand_reorganize = {}
	var checks = [parent.name.to_lower()]
	for key in ["new_host", "old_host"]:
		var to_check = details.get(key, "")
		if !to_check:
			continue
		checks.append(to_check.to_lower())
	for to_check in checks:
		if to_check.to_lower() in ["hand" + str(hero_id), "ghosthand" + str(hero_id)]:
			need_hand_reorganize[to_check] = true
			if to_check == parent.name.to_lower():
				card.enable_focus_mode()
	
	if need_hand_reorganize:
		for key in need_hand_reorganize:
			cfc.NMAP[key].reorganize_focus_mode()

func _initiated_targeting(owner_card):
	if !owner_card:
		return
		
	var arrow = owner_card.targeting_arrow
	if !arrow:
		return
	var valid_targets = arrow.get_valid_targets()
	if !valid_targets:return
	
	disable_focus_mode()
	enable_focus_mode(valid_targets, valid_targets[0])
	

func _target_selected(owner_card, _target):
	enable_focus_mode(null, owner_card)

#Called when no modal menus are shown on the screen:
#enables back all valid cards/piles as focusable
#can get an optional array of cards to only enable those
func enable_focus_mode(cards = null, default_grab = null):
	
	var cards_only = true
	#Cards
	if !cards:
		cards_only = false
		cards = get_all_focusable_cards()

	for card in cards:
		card.enable_focus_mode()

	if !cards_only:
		#Piles
		var pile_data = get_all_pile_data()
		for pile_name in pile_data:
			var pile_info = pile_data[pile_name]
			if pile_info.get("focusable", true):
				var pile = cfc.NMAP.get(pile_name, null)
				if pile:
					pile.enable_focus_mode()
				
		#Hero faces	
		for i in range(gameData.get_team_size()):
			var heroPhase:HeroPhase = gameData.phaseContainer.heroesStatus[i]
			heroPhase.enable_focus_mode()	
		#Done
	card_focus_allowed = true
	if default_grab: # and default_grab.get_state_exec() == "board": piles are allowed in some cases...
		default_grab.enable_focus_mode()
		default_grab.grab_focus()
	else:
		grab_default_focus()

#called when a modal menu is shown on screen:
#we disable focus grabbing for all game elements on the board
#TODO: I'm sure there's a better way to do that without
# disabling all the elements... focus layer?
func disable_focus_mode():
	var cards = get_all_cards(true)

	for card in cards:
		card.disable_focus_mode()

	#Piles
	var pile_data = get_all_pile_data()
	for pile_name in pile_data:
		var pile = cfc.NMAP[pile_name]
		if pile:
			pile.disable_focus_mode()
			
	#Hero faces	
	for i in range(gameData.get_team_size()):
		var heroPhase:HeroPhase = gameData.phaseContainer.heroesStatus[i]
		heroPhase.disable_focus_mode()
		
	#Done	
	card_focus_allowed = false
		
func _unhandled_input(event):
	if event is InputEvent:
		if event.is_action_pressed("ui_options"):	
			show_options_menu()

		if event.is_action_pressed("ui_focus_character"):	
			var heroPhase:HeroPhase = gameData.phaseContainer.heroesStatus[0]
			heroPhase.grab_focus()
	
	#safeguard if we ever lose all focus
	if !get_focus_owner():
		grab_default_focus()
		
func ui_setup():
	if gamepadHandler.is_controller_input():
		var options_button = get_node("%OptionsButton")


		var new_img = WCUtils.load_img("res://assets/icons/options_switch.png")
		if not new_img:
			return	
		var imgtex = ImageTexture.new()
		imgtex.create_from_image(new_img)	
			
		options_button.texture_normal = imgtex

	var display_size = cfc.get_display_size()

	#small screens and/or low power devices, some elements don't get shown
	if display_size.x < CFConst.LARGE_SCREEN_WIDTH:
		get_node("%PhaseBar").visible = false
	else:
		#the live game log: last lines bottom right, full log on demand
		var log_display = LogDisplayScript.new()
		log_display.name = "GameLogDisplay"
		add_child(log_display)			
		
		
	resize(display_size)

func resize(new_size):

	rect_min_size = new_size
	rect_size = new_size

	$PhaseContainer.resize()	


var _backup_mouse_disabled = false

#OS.get_ticks_msec() when "a remote player is blocking us" became true, 0
#when it is false (see _process)
var _remote_blocking_since := 0
func _on_ViewBoard_pressed():
	var modal_menu = cfc.get_modal_menu()
	var viewboard = get_node("%ViewBoard")
	if !modal_menu:
		var _error = 1
		viewboard.visible = false
		return
	if modal_menu.visible:
		modal_menu.visible = false
		gameData.theAnnouncer.hide_right_announces()
		#the board is shown
		_set_viewboard_text(viewboard, "BTN_VIEW_SELECTION", "View Selection")
		_backup_mouse_disabled = mouse_pointer.is_disabled
		mouse_pointer.set_disabled(false)
		enable_focus_mode()
		$Tween.interpolate_property(
					viewboard,'self_modulate', viewboard.self_modulate,
					Color(3.0,1.0,1.0),
					0.1, Tween.TRANS_LINEAR, Tween.EASE_OUT)
		$Tween.start()		
	else:
		modal_menu.visible = true
		gameData.theAnnouncer.show_right_announces()		
		#the selection window is shown
		_set_viewboard_text(viewboard, "BTN_VIEW_BOARD", "View Board")
		disable_focus_mode()
		mouse_pointer.set_disabled(_backup_mouse_disabled)
		$Tween.interpolate_property(
					viewboard,'self_modulate', viewboard.self_modulate,
					Color(1.0,1.0,1.0),
					0.1, Tween.TRANS_LINEAR, Tween.EASE_OUT)
		$Tween.start()		
	
	pass # Replace with function body.


#text (and tooltip) of the ViewBoard button: translation key, or the
#english text if the key isn't translated (yet: the .translation files are
#only rebuilt when the editor imports the csv)
func _set_viewboard_text(viewboard, key: String, default_text: String):
	var text = tr(key)
	if text == key:
		text = default_text
	if viewboard.text != text:
		viewboard.text = text
		viewboard.hint_tooltip = text

func _on_RollbackButton_pressed():
	_pending_reload = 1

#called if multiplevillains cause things to shift on the board
func villain_displacement(x):
	get_node("%PhaseBar").position.x = 650 + x
	
