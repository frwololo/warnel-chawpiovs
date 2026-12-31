# warning-ignore-all:UNUSED_ARGUMENT
# warning-ignore-all:RETURN_VALUE_DISCARDED

extends Node

const StatsScreen = preload("res://src/wc/menus/stats/StatsScreen.gd")
const CampaignData = preload("res://src/wc/campaign/CampaignData.gd")
const CampaignStateScript = preload("res://src/wc/campaign/CampaignState.gd")
const CampaignRules = preload("res://src/wc/campaign/CampaignRules.gd")
const CampaignSteps = preload("res://src/wc/campaign/CampaignSteps.gd")

#
#constants
#

var HERO_COUNT = 4 #TODO move to config

#
#sub scenes
#
#Selector drag and drop on the left panel
#Deck Selection element once in the team (right panel)
var heroDeckSelect = preload("res://src/wc/lobby/HeroDeckSelect.tscn")

var scenarioSelect = preload("res://src/wc/lobby/ScenarioSelect.tscn")

var modularSelect = preload("res://src/wc/lobby/ModularSelect.tscn")
#the modular selection's title: the font and colour of the game over title
const GameSummaryScreen = preload("res://src/wc/board/GameSummaryScreen.gd")
const MODULAR_TITLE_FONT_SIZE := 44


#
#data
#
var team := {} #container for the team information, indexed by slot id (0,1,2,3)
var _scenario:= ""
var _scenario_options:= {}
var selected_modulars:= []
var _rotation = 0
var _preview_rotation = 0
var launch_data

#animation/loading
var scenarios_pipeline:= {}
var loading = false
const loading_delay = 0 #increase to delay displaying of each individual hero/scenario
var current_loading_delay = 0
var no_scenario_loaded = true
var selected_tab = "HeroSelectionTab"
var select_tab_animating = false

var ERROR_COLOR := 	Color(1,0.11,0.1)
var OK_COLOR := 	Color(0.1,11,0.1)
#
# download info
#
var _current_dl_url := ""

#
# Team selection state, multiplayer (see apply_team_state)
#
#host: the version of the state, raised each time it is broadcast
#client: the last version applied
var _state_version := 0
#host: a broadcast is scheduled (changes made in the same frame are sent once)
var _broadcast_pending := false
#host: network_id -> last state version that client applied
var _client_state_versions := {}
#host: what the host decided for the tab, scenario and expert mode
var _host_tab := "HeroSelectionTab"
var _host_scenario := ""
var _host_expert := false
#what is displayed, per slot: {"owner", "hero", "deck_id"}
var _applied_slots := {}
#heroes taken in the displayed state (disabled in the heroes grid)
var _taken_heroes := []
#true while a state is being displayed: GUI callbacks must not send requests
var _applying_state := false
#
# shortcuts
#
onready var main_menu := $MainMenu
onready var expert_mode: CheckBox = get_node("%ExpertMode")
#the heroes to choose from (HeroSelection.tscn)
onready var hero_selection = get_node("%HeroesPanel")
onready var all_heroes_container:GridContainer = hero_selection.heroes_grid
onready var heroes_container = get_node("%TeamContainer")
onready var launch_button = get_node("%LaunchButton")
onready var step2_button = get_node("%ButtonNext")
onready var all_scenarios_container = get_node("%Scenarios")
onready var v_folder_label = get_node("%FolderLabel")
onready var modular_selection = $MainMenu/ModularSelection
onready var team_in_scenario = get_node("%TheTeam")
onready var h_tab = get_node("%HeroSelectionTab")
onready var s_tab = get_node("%ScenarioSelectionTab")
onready var team_panel = get_node("%TeamPanel")
onready var expert_set_block = get_node("%ExpertSetOptions")
onready var expert_set_options:OptionButton = get_node("%ExpertSetOption")
onready var stats_button:TextureButton = get_node("%VillainStats")

#campaign mode (gameData.campaign_launch): the scenario is the campaign's,
#and after the first scenario the heroes are the campaign's
var _campaign_launch := {}
var _campaign_scenario_selected := false
var large_picture_id = ""
var modular_one_or_more = 1

func grab_scenario_focus():
	for child in all_scenarios_container.get_children():
		child.grab_focus()	
		return	

func grab_default_focus(skip_mouse = true):
	#skip on mouse input
	if skip_mouse and gamepadHandler.is_mouse_input():	
		return
		
	if modular_selection.visible:
		get_node("%ModularOK").grab_focus()
		return
	
	match selected_tab:
		"HeroSelectionTab":
			for child in all_heroes_container.get_children():
				child.grab_focus()	
				return
		_:
			for child in all_scenarios_container.get_children():
				child.grab_focus()	
				return			
	#last hope
	get_node("%CancelButton").grab_focus()

func critical_error():
	var label =  get_node("%AdventureModeWarning")
	label.visible = true
	label.add_color_override("font_color", Color8(255, 50,50))
	label.text = "MSG_DATABASE_ERROR"

func _ready():
	# If nothing's setup, start server for Single player mode
	if (not get_tree().get_network_peer()):
		gameData.init_1player()
	_campaign_launch = gameData.campaign_launch

	
	var adventure_mode = cfc.is_adventure_mode()
	get_node("%AdventureModeWarning").visible = adventure_mode
	get_node("%LinkButton").visible = adventure_mode
	if adventure_mode:
		var heroes_left_to_unlock = cfc.get_locked_heroes().size()
		if heroes_left_to_unlock:
			hero_selection.set_title(tr("TITLE_CHOOSE_HEROES_LEFT_TO_UNLOCK").format({"n": heroes_left_to_unlock}))
		else:
			hero_selection.set_title(tr("TITLE_CHOOSE_HEROES_ALL_UNLOCKED"))

		var scenarios_left_to_unlock = ScenarioDeckData.get_locked_scenarios().size()
		if scenarios_left_to_unlock:
			get_node("%ScenarioHeader").text = tr("TITLE_CHOOSE_VILLAIN_LEFT_TO_UNLOCK").format({"n": scenarios_left_to_unlock})
		else:
			get_node("%ScenarioHeader").text = "TITLE_CHOOSE_VILLAIN_ALL_UNLOCKED"
	
	if cfc.game_settings.get("hide_folder_label", false) or cfc.get_internal_setting("hide_folder_label_team_selection"):
		v_folder_label.text = ""
	else:
		v_folder_label.text = tr("LBL_USER_FOLDER").format({"path": ProjectSettings.globalize_path("user://")})
		#clip_content doesn't seem to work the way I want, so reducing the size of the string here
		if v_folder_label.text.length() > 70:
			v_folder_label.text = v_folder_label.text.substr(0, 67) + "..."


	get_viewport().connect("gui_focus_changed", self, "gui_focus_changed")	
	get_viewport().connect("size_changed", self, '_on_Menu_resized')
	_create_hero_container()
	_create_team_container()
	_load_scenarios()
	get_node("%ModularButton").disabled = true
	
	launch_button.connect('pressed', self, 'on_button_pressed', [launch_button.name])

	if !cfc.is_game_master():
		get_node("%ExpertMode").disabled = true

	fileDownloader.connect("file_downloaded", self, "_file_downloaded")
	fileDownloader.connect("download_error", self, "_download_error")
	_create_villain_alt_art_button()
	#editor only: positions the villain's side icons and traits
	#(AltArtLayoutEditor, as in HeroDeckSelect)
	if OS.has_feature("editor"):
		var picture = get_node("%ScenarioTexture")
		_villain_layout_editor = load("res://src/wc/lobby/AltArtLayoutEditor.gd").new()
		picture.add_child(_villain_layout_editor)
		_villain_layout_editor.setup(picture)
	gameData.cardImageDownloader.connect("download_complete", self, "_on_villain_alt_art_downloaded")

	cfc.buttons_grab_focus_on_mouse_entered(self)
	disable_launch_button()
	disable_step2_button()
	_start_state_sync()
	#select_tab("HeroSelectionTab")
	
	# More ui changes
	var style_box = WCUtils.theme_flatbox_1()
	get_node("%PanelContainerYourTeam").add_stylebox_override("panel", style_box)
	get_node("%ScenarioOptionsContainer").add_stylebox_override("panel", style_box)

	var tween_h = h_tab.get_node("Tween")
	var tween_s = s_tab.get_node("Tween")	
	s_tab.rect_global_position = Vector2(1921, s_tab.rect_global_position.y)
	s_tab.visible = false
	h_tab.visible = true
	tween_h.connect("tween_all_completed", self, "_tween_h_completed")
	tween_s.connect("tween_all_completed", self, "_tween_s_completed")
	team_panel.modulate.a = 0
	
	
			
#Quickstart for tests
#TODO remove
	if (cfc.is_game_master() and (CFConst.DEBUG_AUTO_START_MULTIPLAYER or gameData.run_auto_tests)):
		if (gameData.is_multiplayer_game):
			yield(get_tree().create_timer(0.5), "timeout")	
			owner_changed(1, 1)
			var hero1 = "01001a"
			var hero2 = "01010a"
			host_set_slot(0, hero1, _default_deck_for_hero(hero1))
			host_set_slot(1, hero2, _default_deck_for_hero(hero2))
			yield(get_tree().create_timer(0.5), "timeout")
			scenario_select("01097a")
			yield(get_tree().create_timer(0.5), "timeout")				
			_launch_server_game()
		pass	

	resize()
		
	
	if gameData.menu_command:
		process_menu_command(gameData.menu_command)
		gameData.menu_command = {}
	_campaign_setup_team()

func get_menu_command_callback_data():
	var heroes = []
	for i in HERO_COUNT:
		var data: HeroDeckData = team[i]
		if (data.get_hero_id()): 
			heroes.append({"hero_id": data.get_hero_id(), "deck_data": data.deck_data})
	return {
		"heroes": heroes
	}
		
func process_menu_command(command):
	if typeof(command) != TYPE_DICTIONARY:
		return
	var heroes = command.get("heroes", "")
	if !heroes:
		#unsupported for now
		return
	if !cfc.is_game_master():
		return

	var slot = 0
	for hero in heroes:
		host_set_slot(slot, hero["hero_id"], hero["deck_data"])
		slot +=1
		


func _tween_h_completed():
	if h_tab.rect_global_position.x < 0:
		h_tab.visible = false
	select_tab_animating = false

func _tween_s_completed():
	if s_tab.rect_global_position.x > 1920:
		s_tab.visible = false
	select_tab_animating = false			

func enable_button(button):
	if !button.disabled:
		return
			
	button.disabled = false
	button.focus_mode = Control.FOCUS_ALL	
	button.connect("mouse_entered", button, "grab_focus")

func enable_step2_button():
	enable_button(step2_button)
	
func enable_launch_button():
	enable_button(launch_button)

func disable_button(button):
	if button.disabled:
		return
		
	button.disabled = true
	button.focus_mode = Control.FOCUS_NONE	
	if button.has_focus():
		grab_default_focus(false)
	button.disconnect("mouse_entered", button, "grab_focus")	

func disable_launch_button():
	disable_button(launch_button)

func disable_step2_button():
	disable_button(step2_button)

#TODO: need to do this hack because gamepadHandler "gui_focus_changed" only works automatically when the
#board has been set up
#this is because a new viewport is created for the board
func gui_focus_changed(control):
	gamepadHandler.gui_focus_changed(control)


var _preselected = false
func _process(delta:float):
	if !select_tab_animating:
		match selected_tab:
			"HeroSelectionTab":
				s_tab.visible = false
			_:
				h_tab.visible = false			
	
	var animate_menu = cfc.get_setting("animate_menu")

	if loading and !animate_menu:
		while loading:
			process_loading_pipelines()
	else:
		process_loading_pipelines()
	
	if loading:
		return
		
	var large_picture = get_node("%LargePicture")
	if gamepadHandler.is_mouse_input():		
		large_picture.rect_position = get_tree().current_scene.get_global_mouse_position()
	else:
		var focused = get_focus_owner()
		if focused:
			large_picture.rect_position = focused.get_global_position() + focused.rect_size/2
	var target_size = Vector2(450, 630) * cfc.hardcoded_positions_modifier
	large_picture.rect_rotation = _preview_rotation
	
	WCUtils.large_card_preview_offset(large_picture, self, target_size)	
	
	if !_preselected:
		if all_scenarios_container.get_child_count() == 1:
			all_scenarios_container.get_child(0).action()

#		if all_heroes_container.get_child_count() == 1:
#			all_heroes_container.get_child(0).action()	
		_preselected = true	


func process_loading_pipelines():
	if !loading:
		return
	
	if current_loading_delay:
		current_loading_delay -= 1
		return
	current_loading_delay = loading_delay	
	
	if !hero_selection.is_loading() and !scenarios_pipeline:
		loading = false
		resize()
		#a state received while the heroes were being added: grey out the
		#heroes taken that weren't there yet
		_update_taken_heroes()
		if hero_selection.no_hero_loaded or no_scenario_loaded:
			critical_error()
		_campaign_select_scenario()
		return
		
	#the heroes: one more tile (HeroSelection)
	hero_selection.step()

	if scenarios_pipeline:
		var ordered_scenarios = scenarios_pipeline["ordered_scenarios"]
		#there is a weird bug where ordered_scenarios gets repopulated after removing the last element
		#maybe "pop_front" isn't liked by the engine here
		var is_last = (ordered_scenarios.size() == 1)
		if !scenarios_pipeline.has("animation"):
			scenarios_pipeline["animation"] = {}
		if !scenarios_pipeline["animation"].has("current_id"):
			scenarios_pipeline["animation"]["current_id"] = 0	
		if ordered_scenarios:
			var scenario_id = ordered_scenarios.pop_front()
			var new_scenario = scenarioSelect.instance()
			#a campaign scenario with its villain (Fear No Evil)
			if is_campaign_mode():
				new_scenario.villain_key = CampaignSteps.get_linked_villain(gameData.campaign, str(_campaign_launch.get("node", "")))
			var load_success = new_scenario.load_scenario(scenario_id)
			if load_success:
				new_scenario.name = "scenario_" + scenario_id
				#animation
				var current_id = scenarios_pipeline["animation"]["current_id"]
				var columns = all_scenarios_container.columns
				var x = current_id % columns
				var y = current_id / columns
				var target_index = Vector2(x, y)
				new_scenario.start_migration_to(target_index, current_id, scenarios_pipeline["total_scenarios"]) #,all_scenarios_container)
				all_scenarios_container.add_child(new_scenario)
				#add_child(new_scenario)			
				no_scenario_loaded = false
				scenarios_pipeline["animation"]["current_id"] +=1
			else:
				new_scenario.queue_free()
		if is_last or !ordered_scenarios:
			#finished
			scenarios_pipeline.erase("ordered_scenarios")
			scenarios_pipeline = {}



func resize():
	var screen_size = get_viewport().size/cfc.screen_scale
	var scenario_picture:TextureRect = get_node("%ScenarioTexture") 
	if screen_size.x > 1800:
		get_node("%LeftRight").add_constant_override("separation", 10)
		get_node("%TeamScenarioPanel").add_constant_override("separation", 10)
		get_node("%ScenarioOverContainer").add_constant_override("separation", 10)		
		scenario_picture.rect_min_size = Vector2(400, 500)
		scenario_picture.rect_size = scenario_picture.rect_min_size
		get_node("%VBoxContainer").add_constant_override("separation", 20)	
		get_node("%ModularColorRect").rect_min_size = Vector2(1900, 1000)
		$MainMenu.rect_position.y = 5	
		if gameData.is_multiplayer_game:
			#squeezing as much space as we can because multiplayer has additional components
			get_node("%TeamScenarioPanel").add_constant_override("separation", 0)
			get_node("%HeroesPanel").add_constant_override("separation", 0)
			$MainMenu.rect_position.y = 1
			$MainMenu/Outercontainer.add_constant_override("separation", -4)
			get_node("%TeamPanel").add_constant_override("separation", 2)
	else:	
		get_node("%DLLabel2").visible = false	
		get_node("%LeftRight").add_constant_override("separation", 10)
		get_node("%TeamScenarioPanel").add_constant_override("separation", 5)
		get_node("%ScenarioOverContainer").add_constant_override("separation", 2)
		get_node("%VBoxContainer").add_constant_override("separation", 5)
		get_node("%ModularButton").rect_min_size = Vector2(100, 10)
		get_node("%ModularButton").rect_size = Vector2(100, 10)
		get_node("%ScenarioTexture").rect_min_size = Vector2(100, 100)
		get_node("%ScenarioTexture").rect_size = Vector2(100, 100)
		get_node("%VBoxContainer").rect_min_size = Vector2(100, 100)
		get_node("%VBoxContainer").rect_size = Vector2(100, 100)
		get_node("%ScenarioOptionsContainer").rect_min_size = Vector2(100, 100)
		get_node("%ScenarioOptionsContainer").rect_size = Vector2(100, 100)					
		get_node("%ScenarioLabel").text = "TITLE_SCENARIO_N"
		#get_node("%MarginContainer").add_constant_override("margin_top", 5)
		#get_node("%MarginContainer").add_constant_override("margin_bottom", 5)
		v_folder_label.visible = false
		scenario_picture.rect_min_size = Vector2(200, 200)
		scenario_picture.rect_size = scenario_picture.rect_min_size
		$MainMenu.rect_position.y = 5
		

	scenario_picture.rect_pivot_offset = scenario_picture.rect_size / 2
	scenario_picture.rect_rotation = _rotation



		
func _load_scenarios():
	var y_size = get_container_y_size(CFConst.TEAM_SELECTION_GUI["SCENARIO_LARGE_GRID_HEIGHT"]) * cfc.hardcoded_positions_modifier.y
	var x_size = (CFConst.TEAM_SELECTION_GUI["SCENARIO_LARGE_GRID_WIDTH"] + 20) * cfc.hardcoded_positions_modifier.x
	get_node("%Scenarios").rect_min_size = Vector2(x_size, y_size)
	

	var ordered_scenarios = ScenarioDeckData.get_unlocked_scenarios() #names_to_id.keys()
	ordered_scenarios.sort()
	if is_campaign_mode():
		ordered_scenarios = [_campaign_launch["scheme_id"]]

	#to test rendering
	#ordered_scenarios = ordered_scenarios.slice(1, 18)

	#rows are a whole number (ceil): the quadratic used before assumed
	#total/columns rows, e.g. 6.1 rows of 9 for 55 scenarios when there are 7.
	#30 approximates what a row needs besides the picture (name label and
	#separations, see ScenarioSelect.resize, which sizes the pictures exactly)
	var grid_columns = calc_columns(Vector2(x_size, y_size), Vector2(0, 30), ordered_scenarios.size())
	grid_columns = max(grid_columns, 3)
	all_scenarios_container.columns = grid_columns
	
	scenarios_pipeline = {
		"ordered_scenarios": ordered_scenarios,
		"total_scenarios": ordered_scenarios.size()
	}
	loading = true


func get_container_y_size(expected_size):
	if get_node("%AdventureModeWarning").visible:
		return expected_size - get_node("%AdventureModeWarning").rect_size.y
	return expected_size

#height left for the heroes grid itself (HeroSelection)
func get_heroes_grid_height() -> float:
	return hero_selection.get_heroes_grid_height()

#calculates optimal number of columns for grid containing square items:
#the column count that gives the largest items, fewest columns on a tie.
#All counts are tried: the size isn't monotonic (whole rows), so stopping
#at the first count that doesn't improve could miss a better one, and the
#count returned used to be that first non-improving one, not the best
func calc_columns(container_size, containee_offset, total_items):
	var t = total_items
	if t <= 0:
		return 1
	var max_size = -INF
	var best_cols = 1
	for cols in range(1, t + 1):
		var rows = int(ceil(float(t) / float(cols)))
		var h = container_size.y / rows - containee_offset.y
		var w = container_size.x / cols - containee_offset.x
		var size = min(h, w)
		if size > max_size:
			max_size = size
			best_cols = cols
	return best_cols

func _create_hero_container():
	var y_size = get_container_y_size(CFConst.TEAM_SELECTION_GUI["HEROES_LARGE_GRID_HEIGHT"]) * cfc.hardcoded_positions_modifier.y
	var x_size = CFConst.TEAM_SELECTION_GUI["HEROES_LARGE_GRID_WIDTH"] * cfc.hardcoded_positions_modifier.x
	#TODO what about small screens
	hero_selection.grid_size = Vector2(x_size, y_size)
	#the tiles are added by process_loading_pipelines, with the scenarios
	hero_selection.auto_load = false
	hero_selection.connect("hero_requested", self, "request_hero_slot")
	hero_selection.connect("hero_release_requested", self, "request_release_hero_slot")
	hero_selection.connect("hero_focused", self, "show_preview")
	hero_selection.connect("hero_unfocused", self, "hide_preview")
	hero_selection.connect("heroes_loaded", self, "_on_heroes_loaded")
	hero_selection.load_heroes()
	loading = true

#the team selection box appears
func _on_heroes_loaded():
	var tween_h = h_tab.get_node("Tween")
	tween_h.interpolate_property(
			team_panel,'modulate', team_panel.modulate,
			Color(1,1,1,1),
			1.5, Tween.TRANS_LINEAR, Tween.EASE_OUT)
	tween_h.start()

#
# modular encounters functions
#

func is_modular_valid(set_id, rules):
	var contain_rules = rules.get("contains", {})
	if !contain_rules:
		return true
		
	var set_cards = cfc.cards_by_set[set_id]

	for card in set_cards:
		for ruleset in contain_rules:
			var card_matches_this_filter = true
			for key in ruleset:
				if key.begins_with("filter_properties"):
					if !SP.card_matches_properties(card, ruleset[key]):
						card_matches_this_filter = false
						break
			if card_matches_this_filter:
				return true
	return false

var _mainmenu_focus_nodes = {}
func display_download_menu():
	$MainMenu/DownloadMenu.visible = true
	get_node("%DownloadDeckNumber").text = ""
	get_node("%DeckDownloadError").text = ""
	
	_mainmenu_focus_nodes = cfc.disable_focus_mode($MainMenu/Outercontainer) 
	grab_default_focus()	

func hide_download_menu():
	cfc.enable_focus_mode(_mainmenu_focus_nodes)
	$MainMenu/DownloadMenu.visible = false
	
func display_modular_selection():
	var title = get_node("%ModularSelectionTitle")
	var default_modulars = ScenarioDeckData.get_recommended_modular_encounters(_scenario, get_current_context())
	var modular_rules = ScenarioDeckData.get_dict_data(_scenario, "modular_rules")

	var nb_modulars = default_modulars.size()

	if modular_rules: 
		var count = WCUtils.retrieve_integer_property("count", modular_rules, get_current_context())			
		if count:
			nb_modulars = count
	if nb_modulars > default_modulars.size():
		var _error = 1
		nb_modulars = default_modulars.size()
	
	var villain = ScenarioDeckData.get_first_villain_from_scheme(_scenario)
	var villain_name = ""
	if villain:
		villain_name = villain["shortname"]
	
	title.text = tr("TITLE_SELECT_MODULAR_SETS").format({"villain": villain_name, "n": nb_modulars}) 
	title.align = Label.ALIGN_CENTER
	title.add_font_override("font", GameSummaryScreen.title_font(MODULAR_TITLE_FONT_SIZE))
	title.add_color_override("font_color", GameSummaryScreen.VICTORY_COLOR)
	
	var grid:GridContainer = get_node("%ModularGrid")
	for child in grid.get_children():
		var modular_id = child.get_modular_id()
		if modular_id in selected_modulars:
			child.init_status(true)
		else:
			child.init_status(false)
		if is_modular_valid(modular_id, modular_rules) and !_campaign_hides_modular(modular_id):
			child.visible = true
		else:
			child.visible = false
	modular_selection.visible = true
	_mainmenu_focus_nodes = cfc.disable_focus_mode($MainMenu/Outercontainer) 
	grab_default_focus()


func _load_expert_sets(expert_mode):
	if !expert_mode:
		expert_set_block.visible = false
		return
				
	var keys = ScenarioDeckData.get_expert_sets()
	if keys.size() < 2:
		expert_set_block.visible = false
		return
	else:
		expert_set_block.visible = true
		expert_set_options.clear()
		var index = 0
		for k in keys:
			expert_set_options.add_item(k)
			expert_set_options.set_item_metadata(index, k)
			index += 1
		_scenario_options["expert_override"] = expert_set_options			

#load modulars
var _modulars_init_done = false
func _load_modulars(scenario_id):
	if _modulars_init_done:
		return
	var grid:GridContainer = get_node("%ModularGrid")
	#in adventure mode, only those of the boxes with an unlocked villain
	var modular_sets = ScenarioDeckData.get_unlocked_modulars()
	#in the order of their names, as the buttons show them
	modular_sets.sort_custom(self, "_modular_name_sort")
	var sets_per_column = 20
	var columns = modular_sets.size()/sets_per_column
	if modular_sets.size() % sets_per_column:
		columns+=1
	#a grid has at least one column (no modular set unlocked yet)
	grid.columns = max(columns, 1)
	for modular_set in modular_sets:			
		var new_modular = modularSelect.instance()		
		grid.add_child(new_modular)	
		new_modular.load_modular(modular_set)
	
	var button = get_node("%ModularButton")
	if cfc.is_game_master():
		button.disabled = false	
	_modulars_init_done = true


#a modular set's name (its cards' card_set_name), its code when it has none
static func modular_set_name(modular_id) -> String:
	for card_data in cfc.modular_encounters.get(modular_id, []):
		if card_data.get("card_set_name", ""):
			return card_data["card_set_name"]
	return modular_id

func _modular_name_sort(a, b) -> bool:
	return modular_set_name(a).to_lower() < modular_set_name(b).to_lower()

func _update_modular_button():
	var button:Button = get_node("%ModularButton")
	button.text =  ""
	var separator = ""
	for modular in get_selected_modulars():
		button.text+= separator + modular
		separator = ","		
	button.set_tooltip(button.text)

#returns a dictionary with current state of the team selection
func get_current_context():
	return {
		"hero_count": get_team_size()
	}

var _first_time_in_scenario_panel = true
func select_tab(tab_name):
	if (not cfc.is_game_master()):
		return
	_host_tab = tab_name
	_host_state_changed()

func _show_tab(tab_name):
	for tab in get_node("%MainContainer").get_children():
		tab.visible = true

	selected_tab = tab_name
	select_tab_animating = true
	#parallax: the background slides a bit with the tabs (its left part
	#behind the Team tab, its right part behind the Scenario tab)
	$Background.slide_to(1.0 if tab_name == "ScenarioSelectionTab" else 0.0, 0.3)

	var tween_h = h_tab.get_node("Tween")
	var tween_s = s_tab.get_node("Tween")	
	match tab_name:
		"HeroSelectionTab":
			h_tab.rect_global_position = Vector2(-1921, h_tab.rect_global_position.y)
			tween_h.interpolate_property(
					h_tab,'rect_global_position', h_tab.rect_global_position,
					Vector2(0,h_tab.rect_global_position.y),
					0.3, Tween.TRANS_LINEAR, Tween.EASE_OUT)
			tween_h.start()	

			tween_s.interpolate_property(
					s_tab,'rect_global_position', s_tab.rect_global_position,
					Vector2(1921,s_tab.rect_global_position.y),
					0.3, Tween.TRANS_LINEAR, Tween.EASE_OUT)
			tween_s.start()	
					
		"ScenarioSelectionTab":
			s_tab.rect_global_position = Vector2(1921, s_tab.rect_global_position.y)
			tween_h.interpolate_property(
					h_tab,'rect_global_position', h_tab.rect_global_position,
					Vector2(-1921,h_tab.rect_global_position.y),
					0.3, Tween.TRANS_LINEAR, Tween.EASE_OUT)
			tween_h.start()	

			tween_s.interpolate_property(
					s_tab,'rect_global_position', s_tab.rect_global_position,
					Vector2(0,s_tab.rect_global_position.y),
					0.3, Tween.TRANS_LINEAR, Tween.EASE_OUT)
			tween_s.start()		
	#get_node("%" + tab_name).visible = true
	cfc.default_button_focus(get_node("%" + tab_name))
	
	verify_launch_button()
	verify_step2_button()
	
	
	
	if tab_name == "ScenarioSelectionTab" and _first_time_in_scenario_panel:
		_first_time_in_scenario_panel = false
		animate_scenario_tab()

func animate_scenario_tab():
	var children = all_scenarios_container.get_children()
	children.shuffle()
	var total_scenarios = children.size()
	var delay_offset = (int(total_scenarios * 2.5))
	for c in children:
		c.do_animate(delay_offset)

#checks if modular selection is still valid after a change in the current context
func check_modulars_validity():
	var scenario_id = _scenario
	if !scenario_id:
		return
	var default_modulars = ScenarioDeckData.get_recommended_modular_encounters(scenario_id, get_current_context())
	if default_modulars.size() != selected_modulars.size():
		_select_default_modular(scenario_id)

func _select_default_modular(scenario_id):
	var default_modulars = ScenarioDeckData.get_recommended_modular_encounters(scenario_id, get_current_context())
	if !default_modulars:
		return
	default_modulars = _campaign_default_modulars(scenario_id, default_modulars)
	reset_selected_modulars()
	for modular in default_modulars:
		modular_select(modular)
	_update_modular_button()	

#campaign mode: the modular sets the campaign excludes (prohibited, checked
#off in its log: MojoMania)
func _campaign_excluded_modulars() -> Array:
	if !is_campaign_mode():
		return []
	return CampaignData.get_excluded_modular_sets(gameData.campaign)

#the scenario's own modular sets left to a campaign scenario aren't enough
#(MojoMania: "if there are not enough sets remaining, you may choose
#checked-off sets once all others are chosen"): the excluded ones can be
#chosen too
func _campaign_modulars_short(scenario_id) -> bool:
	var excluded = _campaign_excluded_modulars()
	if !excluded:
		return false
	var needed = ScenarioDeckData.get_recommended_modular_encounters(scenario_id, get_current_context()).size()
	var left = 0
	for modular_id in ScenarioDeckData.get_array_data(scenario_id, "modular_default"):
		if !(modular_id in excluded):
			left += 1
	return left < needed

#a modular set the campaign excludes isn't shown in the modular selection
func _campaign_hides_modular(modular_id) -> bool:
	var excluded = _campaign_excluded_modulars()
	return modular_id in excluded and !_campaign_modulars_short(_scenario)

#the recommended modular sets without those the campaign excludes: replaced
#by the scenario's other ones (at random), then, if still short, by
#excluded ones
func _campaign_default_modulars(scenario_id, recommended: Array) -> Array:
	var excluded = _campaign_excluded_modulars()
	if !excluded:
		return recommended
	var result = []
	for modular_id in recommended:
		if !(modular_id in excluded):
			result.append(modular_id)
	var pool = ScenarioDeckData.get_array_data(scenario_id, "modular_default").duplicate()
	randomize()
	pool.shuffle()
	for allow_excluded in [false, true]:
		for modular_id in pool:
			if result.size() >= recommended.size():
				return result
			if modular_id in result or (modular_id in excluded) != allow_excluded:
				continue
			result.append(modular_id)
	return result

func reset_selected_modulars():
	selected_modulars = []

func _update_modular_data():
	var default_modulars = ScenarioDeckData.get_recommended_modular_encounters(_scenario, get_current_context())		
	var nb_modulars = default_modulars.size()

	var disable_all = false
	var disable_ok = false
	
	if selected_modulars.size() >= nb_modulars:
		disable_all = true

	if selected_modulars.size() < nb_modulars:
		disable_ok = true

	
	var grid:GridContainer = get_node("%ModularGrid")
	for child in grid.get_children():
		var modular_id = child.get_modular_id()
		if modular_id in selected_modulars:
			child.set_disabled(false)
		else:
			child.set_disabled(disable_all)

	get_node("%ModularOK").disabled = disable_ok
	
	_update_modular_button()


func get_selected_modulars():
	return selected_modulars
	
#
# Preview of a modular set's cards, on the side of the modular selection
#
const CARD_FAN_DISPLAY = preload("res://src/wc/cards/CardFanDisplay.tscn")
var _modular_preview = null
var _modular_preview_id = ""

func show_modular_preview(modular_id):
	if !modular_selection.visible:
		return
	#already shown (e.g. the mouse is on the set and its button gets the
	#focus): unchanged, a running showcase of its cards goes on
	if _modular_preview and _modular_preview.visible and _modular_preview_id == modular_id:
		return
	var cards_data = cfc.modular_encounters.get(modular_id, [])
	if !cards_data:
		hide_modular_preview()
		return
	if !_modular_preview:
		_modular_preview = CARD_FAN_DISPLAY.instance()
		_modular_preview.interactive = false
		_modular_preview.max_rows = MODULAR_PREVIEW_MAX_ROWS
		#the same set shown for a while: its cards are showcased one by one
		_modular_preview.kiosk_delay = MODULAR_PREVIEW_KIOSK_DELAY
		_modular_preview.mouse_filter = Control.MOUSE_FILTER_IGNORE
		#above the modular selection. Not in MainMenu: it is a
		#MarginContainer, it would stretch the preview to the whole screen
		main_menu.get_parent().add_child(_modular_preview)
	_modular_preview_id = modular_id
	var card_ids = []
	var set_name = modular_id
	var nb_cards = 0
	for card_data in cards_data:
		#the back of a double sided card is shown with its front
		if card_data.get("hidden", false):
			continue
		card_ids.append(card_data["code"])
		nb_cards += int(card_data.get("quantity", 1))
		set_name = card_data.get("card_set_name", set_name)
	var plural = "s" if nb_cards > 1 else ""
	_modular_preview.setup(card_ids, set_name, str(nb_cards) + " card" + plural)
	_place_modular_preview()
	_modular_preview.visible = true

func hide_modular_preview(modular_id = ""):
	if !_modular_preview:
		return
	#leaving a set after entering another one: keep the new one
	if modular_id and modular_id != _modular_preview_id:
		return
	_modular_preview.visible = false
	_modular_preview_id = ""

#in a top corner of the screen, away from the mouse pointer: top right when
#the pointer is in the left half of the screen, top left otherwise
const MODULAR_PREVIEW_SCREEN_RATIO := Vector2(0.4, 0.5)
#rows of cards in the preview (0: as many as gives the largest cards)
const MODULAR_PREVIEW_MAX_ROWS := 1
#seconds on the same set before its cards are showcased one by one (0: never)
const MODULAR_PREVIEW_KIOSK_DELAY := 2.0
const MODULAR_PREVIEW_MARGIN := 10.0

func _place_modular_preview():
	var root: Control = main_menu.get_parent()
	var screen_size: Vector2 = root.rect_size
	var mouse: Vector2 = root.get_local_mouse_position()
	var size = screen_size * MODULAR_PREVIEW_SCREEN_RATIO
	var margin = MODULAR_PREVIEW_MARGIN
	var left = margin
	if mouse.x < screen_size.x / 2.0:
		left = screen_size.x - size.x - margin
	_modular_preview.rect_position = Vector2(left, margin)
	_modular_preview.rect_size = size

func modular_select(modular_id):
	if !modular_id in selected_modulars:
		selected_modulars.append(modular_id)
	_update_modular_data()
	
func modular_deselect(modular_id):
	selected_modulars.erase(modular_id)
	_update_modular_data()		

func _on_ModularButton_pressed():
	display_modular_selection()
	pass # Replace with function body.


func _on_ModularOK_pressed():	
	cfc.enable_focus_mode(_mainmenu_focus_nodes)
	modular_selection.visible = false
	hide_modular_preview()
	pass # Replace with function body.
		
func _create_team_container():
	for i in HERO_COUNT: 
		var new_team_member:HeroDeckSelect = heroDeckSelect.instance()
		new_team_member.set_idx(i)
		if gameData.is_multiplayer_game:
			new_team_member.players_mode = 4
		else:
			new_team_member.players_mode = 1
			new_team_member.rect_min_size.y = get_node("%HeroesPanel").rect_min_size.y
			if i > 0:
				new_team_member.visible = false
					
		heroes_container.add_child(new_team_member)
		team[i] = HeroDeckData.new()
		_applied_slots[i] = {"owner": 1, "hero": "", "deck_id": 0}
		

	
func scenario_select(scenario_id):
	if (not cfc.is_game_master()):
		return
	_host_scenario = scenario_id
	_host_state_changed()

func _show_scenario(scenario_id):
	_scenario = scenario_id

	_load_modulars(scenario_id)
	_select_default_modular(scenario_id)

	
	var scenario_scene = all_scenarios_container.get_node("scenario_" + scenario_id)
	if (scenario_scene):
		display_scenario_picture()
		var scenario_title = get_node("%ScenarioTitle")
		scenario_title.text = scenario_scene.get_text()
	
		load_scenario_options(scenario_id)

#the villain of the stats icon next to the scenario picture: the villain
#shown, at its stage 1 (the stats' villain id), "" for none
var _stats_villain_id := ""

#the villain picture's arguments, to redraw it after an alternate art change
var _shown_villain_key = ""
var _shown_expert_mode := false
#the villain shown (alternate art button's tooltip), "" for none
var _shown_villain_id := ""
var _villain_layout_editor = null

func display_scenario_picture(villain_key = "", is_expert_mode = false):
	_shown_villain_key = villain_key
	_shown_expert_mode = is_expert_mode
	_update_villain_stats(villain_key)
	var villain = ScenarioDeckData.get_first_villain_from_scheme(_scenario, is_expert_mode, villain_key)
	_shown_villain_id = str(villain["code"]) if villain else ""
	_update_villain_alt_art_button(true)
	if !villain:
		if _villain_layout_editor:
			_villain_layout_editor.refresh("")
		var _error = 1
		return
	var villain_id = villain["code"]
	var filename = cfc.get_img_filename(villain_id)	
	var new_img = WCUtils.load_img(filename)
	if new_img:
		var imgtex = ImageTexture.new()
		imgtex.create_from_image(new_img)	
		var scenario_picture: TextureRect = get_node("%ScenarioTexture")
		if (imgtex):
			scenario_picture.texture = imgtex
			resize()
	if _villain_layout_editor:
		_villain_layout_editor.refresh(_shown_villain_id)
			
#		"options": [
#			{
#				"name": "tower_initial_damage",
#				"display_name": "Tower start DMG",
#				"type": "option_button",
#				"options": [
#					{
#						"display_name": "None",
#						"value": 0
#					},					
#					{
#						"display_name": "Standard (1)",
#						"value": 1
#					},
#					{
#						"display_name": "Expert (2)",
#						"value": 3
#					},
#					{
#						"display_name": "Heroic (3)",
#						"value": 2
#					},
#
#				]
#			}
#		],
# Loads options for a given scenario and displays them for user to choose
func load_scenario_options(_scenario_id):
	var container = get_node("%ScenarioOptions")
	
	#cleanup previous values
	_scenario_options = {}
	for child in container.get_children():
		container.remove_child(child)
		child.queue_free()
		
	for option_data in ScenarioDeckData.get_scenario_options(_scenario_id):
		#integrity check
		if !option_data.has("name"):
			continue
		if !option_data.has("options"):
			continue
					
		var h_container := HBoxContainer.new()
		
		var label:= Label.new()
		label.text = option_data.get("display_name",  option_data.get("name", "error") )
		
		var option_menu:= OptionButton.new()
		var index = 0
		for option_item in option_data["options"]:
			option_menu.add_item(option_item.get("display_name", "error"))
			option_menu.set_item_metadata(index, option_item["value"])
			if option_item.get("default", false):
				option_menu.select(index)
			index+=1
		
		h_container.add_child(label)
		h_container.add_child(option_menu)
		_scenario_options[option_data["name"]] = option_menu
		container.add_child(h_container)
		
		if option_data.get("name") == "villain_key":
			option_menu.connect("item_selected", self, "_scenario_villain_changed", [option_menu])
			_campaign_villain_option(option_menu)
	
	#reset expert_mode button
	expert_mode.set_pressed(false)

#the stats icon follows the villain shown (scenarios offering a choice of
#villains: Art Museum Heist...); none for a random villain
func _update_villain_stats(villain_key) -> void:
	_stats_villain_id = ""
	if _scenario and str(villain_key) != ScenarioDeckData.RANDOM_VILLAIN_KEY:
		var stage_1 = ScenarioDeckData.get_first_villain_from_scheme(_scenario, false, villain_key)
		if stage_1:
			_stats_villain_id = str(stage_1.get("_code", stage_1.get("code", "")))
	stats_button.visible = _stats_villain_id != ""

#the alternate art button, under the villain stats icon: one choice for the
#whole scenario, applied to all stages of all its villains (a villain or a
#stage without that art keeps its normal art)
var villain_alt_art_button: TextureButton = null

func _create_villain_alt_art_button() -> void:
	var column = VBoxContainer.new()
	column.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	column.add_constant_override("separation", 4)
	var container = stats_button.get_parent()
	container.add_child_below_node(stats_button, column)
	container.remove_child(stats_button)
	column.add_child(stats_button)
	villain_alt_art_button = TextureButton.new()
	villain_alt_art_button.name = "VillainAltArt"
	for property in ["texture_normal", "texture_hover"]:
		var suffix = "" if property == "texture_normal" else "_hover"
		var icon = "res://assets/icons/alt_art%s.png" % suffix
		if !ResourceLoader.exists(icon):
			icon = "res://assets/icons/stats%s.png" % suffix
		villain_alt_art_button.set(property, load(icon))
	villain_alt_art_button.expand = true
	villain_alt_art_button.stretch_mode = TextureButton.STRETCH_KEEP_ASPECT_CENTERED
	villain_alt_art_button.rect_min_size = stats_button.rect_min_size
	villain_alt_art_button.visible = false
	villain_alt_art_button.connect("pressed", self, "_on_VillainAltArt_pressed")
	column.add_child(villain_alt_art_button)

#the alternate arts of the scenario: those of any of its villain cards
func _villain_alt_arts() -> Array:
	var arts = []
	if _scenario:
		for villain_id in ScenarioDeckData.get_all_villain_ids(_scenario):
			for art_name in cfc.get_available_alt_arts(villain_id):
				if !(art_name in arts):
					arts.append(art_name)
	return arts

#the scenario's choice: the art of the villain shown, else of any of its
#villain cards ("" for the normal art)
func _selected_villain_alt_art(arts: Array) -> String:
	var ids = ScenarioDeckData.get_all_villain_ids(_scenario) if _scenario else []
	if _shown_villain_id:
		ids.push_front(_shown_villain_id)
	for villain_id in ids:
		var art_name = cfc.get_selected_alt_art(villain_id)
		if art_name in arts: #else chosen in another language
			return art_name
	return ""

func _update_villain_alt_art_button(download := false) -> void:
	if !villain_alt_art_button:
		return
	if download and _scenario:
		for villain_id in ScenarioDeckData.get_all_villain_ids(_scenario):
			gameData.cardImageDownloader.add_alt_arts(villain_id, true)
	var arts = _villain_alt_arts()
	villain_alt_art_button.visible = !arts.empty()
	if !arts.empty():
		var current = _selected_villain_alt_art(arts)
		villain_alt_art_button.hint_tooltip = current if current else tr("TIP_NORMAL_ART")

#next alternate art of the scenario (normal art after the last one), for
#every villain card that has it, the normal art for the others
func _on_VillainAltArt_pressed():
	var arts = [""] + _villain_alt_arts()
	var idx = max(0, arts.find(_selected_villain_alt_art(arts)))
	var next_art = arts[(idx + 1) % arts.size()]
	for villain_id in ScenarioDeckData.get_all_villain_ids(_scenario):
		var art_name = next_art if (next_art and next_art in cfc.get_available_alt_arts(villain_id)) else ""
		cfc.set_selected_alt_art(villain_id, art_name)
	display_scenario_picture(_shown_villain_key, _shown_expert_mode)

func _on_villain_alt_art_downloaded(card_id) -> void:
	if _scenario and card_id in ScenarioDeckData.get_all_villain_ids(_scenario):
		_update_villain_alt_art_button()

func _on_VillainStats_pressed():
	if _stats_villain_id:
		StatsScreen.open_over(self, "villain", _stats_villain_id)

#a campaign linking villains to its scenarios (Fear No Evil): the villain is
#the scenario's, or one at random when the game is launched (not one another
#scenario got), not a choice
func _campaign_villain_option(option_menu: OptionButton):
	if !is_campaign_mode() or !CampaignData.has_unique_villains(gameData.campaign.campaign_id):
		return
	var linked = CampaignSteps.get_linked_villain(gameData.campaign, str(_campaign_launch.get("node", "")))
	option_menu.clear()
	option_menu.add_item(linked if linked else tr("OPT_RANDOM"))
	option_menu.set_item_metadata(0, linked if linked else ScenarioDeckData.RANDOM_VILLAIN_KEY)
	option_menu.disabled = true
	display_scenario_picture(linked if linked else ScenarioDeckData.RANDOM_VILLAIN_KEY)

func _scenario_villain_changed(index, option_button):
	var villain_key = option_button.get_selected_metadata()
	display_scenario_picture(villain_key)

func _on_ExpertMode_toggled(button_pressed):
	if (not cfc.is_game_master()):
		return
	_host_expert = button_pressed
	_load_expert_sets(button_pressed)	
	_host_state_changed()

func _on_ExpertSetOption_item_selected(index):
	if (not cfc.is_game_master()):
		return
	_host_state_changed()	

#Calls the network master to ask for a hero slot
#send hero_id information as well as the deck I want to start with
func request_hero_slot(hero_id):
	cfc._rpc_id(self, 1, "request_hero", hero_id, _default_deck_for_hero(hero_id))

#Attempt to get a slot for a given hero for a given player
#If succesful, everyone gets the new state. If not, the requester gets the
#current state back (its display may be behind)
mastersync func request_hero(hero_id, deck_data) -> int:
	if (not cfc.is_game_master()):
		return -1
	var client_id = cfc.get_rpc_sender_id()
	#the campaign's heroes are set: only the decks change
	if campaign_heroes_locked():
		_send_team_state_to(client_id)
		return -1
	for i in HERO_COUNT:
		var data: HeroDeckData = team[i]
		if (data.get_hero_id() == hero_id):
			_send_team_state_to(client_id)
			return -1

	for i in HERO_COUNT:
		var data: HeroDeckData = team[i]
		if (data.owner.network_id == client_id and data.get_hero_id() == ""):
			host_set_slot(i, hero_id, deck_data)
			return i
	_send_team_state_to(client_id)
	return -1

func _hero_count_changed():
	check_modulars_validity()

func heroes_container_update(hero_id, slot):
	var hero_deck_select = heroes_container.get_child(slot)
	#multiplayer: an empty slot stays visible, it shows its owner (and the
	#host can change it). Hiding a released slot also hid that, and the slot
	#could not be given to anyone else
	if hero_id or gameData.is_multiplayer_game:
		hero_deck_select.visible = true
	else:
		hero_deck_select.visible = false

	var count_visible = 0
	for c in heroes_container.get_children():
		if c.visible:
			count_visible += 1
	for c in heroes_container.get_children():
		c.set_players_mode(count_visible)

#enables/disables some scenarios depending on current state of the selection
#e.g. if some specific heroes are selected, vilains of the same name cannot be chosen
const ENABLE_SAME_NAME_VILLAIN = false
func scenarios_availability_update():
	if ENABLE_SAME_NAME_VILLAIN:
		return
	var shortnames = []
	for i in HERO_COUNT:
		var hero_data: HeroDeckData = team[i]
		var hero_id = hero_data.get_hero_id()
		if hero_id:
			var card_data = cfc.get_card_by_id(hero_id)
			var shortname = card_data["shortname"]
			shortnames.append(shortname.to_lower())
	 
				
	for villain in all_scenarios_container.get_children():
		villain.enable()
		var villain_id = villain.villain_id
		if villain_id:
			var card_data = cfc.get_card_by_id(villain_id)
			var shortname = card_data["shortname"].to_lower()
			if shortname in shortnames:
				villain.disable()		

#The host is the only one changing the team (owners, heroes, decks), the tab,
#the scenario and expert mode. Players send requests to it (request_hero,
#request_release_hero, request_deck), it checks them, and after any change
#it broadcasts the whole state (apply_team_state) with a version number.
#Everyone, the host included, displays the state it receives, and clients
#tell the host which version they applied (master_state_applied): launching
#waits until all connected players have the latest one.
#A client entering this screen asks for the state (request_team_state):
#messages sent before its scene was ready are lost, and nothing else would
#bring it up to date (that left clients thinking another player owned
#their slot, and never sending their deck)

func _start_state_sync():
	if !gameData.is_multiplayer_game:
		return
	if cfc.is_game_master():
		_host_state_changed()
	else:
		cfc._rpc_id(self, 1, "request_team_state")

#host: the state changed, broadcast it (once per frame)
func _host_state_changed():
	if (not cfc.is_game_master()):
		return
	if _broadcast_pending:
		return
	_broadcast_pending = true
	call_deferred("_broadcast_team_state")

#the clients whose team selection is up (they asked for the state,
#request_team_state): the others don't have this node yet, a message to them
#is lost (a "Node not found: TeamSelection" error) and they ask for the
#state anyway when ready
var _clients_ready := {}

func _broadcast_team_state():
	_broadcast_pending = false
	_state_version += 1
	var state = _build_team_state()
	apply_team_state(state)
	var connected = Array(get_tree().get_network_connected_peers()) if get_tree().network_peer else []
	for network_id in _clients_ready:
		if network_id in connected:
			cfc._rpc_id(self, network_id, "apply_team_state", state)

func _build_team_state() -> Dictionary:
	var slots = []
	for i in HERO_COUNT:
		var data: HeroDeckData = team[i]
		slots.append({
			"owner": data.owner.id,
			"hero": data.get_hero_id(),
			"deck": data.deck_data if data.get_hero_id() else {},
		})
	return {
		"version": _state_version,
		"slots": slots,
		"tab": _host_tab,
		"scenario": _host_scenario,
		"expert": _host_expert,
	}

#host: the current state for one player (it just arrived, or its request
#could not be done)
func _send_team_state_to(network_id):
	if (not cfc.is_game_master()):
		return
	if network_id == cfc.get_network_unique_id():
		return
	cfc._rpc_id(self, network_id, "apply_team_state", _build_team_state())

mastersync func request_team_state():
	_clients_ready[cfc.get_rpc_sender_id()] = true
	_send_team_state_to(cfc.get_rpc_sender_id())

mastersync func master_state_applied(version):
	var client_id = cfc.get_rpc_sender_id()
	_client_state_versions[client_id] = max(_client_state_versions.get(client_id, 0), version)
	verify_launch_button()
	verify_step2_button()

#host: puts a hero (and its deck) in a slot, or empties it (hero_id "")
func host_set_slot(slot, hero_id, deck_data = {}):
	if (not cfc.is_game_master()):
		return
	var data: HeroDeckData = team[slot]
	data.set_hero_id(hero_id) #also clears the deck
	if hero_id and _is_deck_for_hero(deck_data, hero_id):
		data.set_deck_data(deck_data)
	_host_state_changed()

#a deck can only go with its own hero (any of its forms)
func _is_deck_for_hero(deck_data, hero_id) -> bool:
	if typeof(deck_data) != TYPE_DICTIONARY or !deck_data:
		return false
	if !deck_data.get("id") or !deck_data.has("slots"):
		return false
	var deck_hero_id = cfc.get_deck_hero_id(deck_data)
	if !deck_hero_id or !hero_id:
		return false
	if deck_hero_id == hero_id:
		return true
	return cfc.get_base_hero_form(deck_hero_id) == cfc.get_base_hero_form(hero_id)

#the deck a player starts with when picking a hero: the last one used, or
#the first one
func _default_deck_for_hero(hero_id) -> Dictionary:
	var decks = cfc.get_deck_data_for_hero(hero_id)
	if !decks:
		return {}
	var last_deck_id = cfc.game_settings.get("last_deck", {}).get(hero_id, 0)
	for deck in decks:
		if str(deck.get("id")) == str(last_deck_id):
			return deck
	return decks[0]

func is_applying_state() -> bool:
	return _applying_state

#everyone: display the state decided by the host
remotesync func apply_team_state(state:Dictionary):
	var version = state.get("version", 0)
	var is_host = cfc.is_game_master()
	if !is_host:
		if version < _state_version:
			return #an older state, arrived late
		_state_version = version

	_applying_state = true
	var slots = state.get("slots", [])
	for i in min(HERO_COUNT, slots.size()):
		_apply_slot_state(i, slots[i])
	_update_taken_heroes()
	scenarios_availability_update()
	_hero_count_changed()

	if state.get("expert", false) != expert_mode.pressed:
		expert_mode.set_pressed_no_signal(state.get("expert", false))
	var scenario_id = state.get("scenario", "")
	if scenario_id != _scenario:
		_show_scenario(scenario_id)
	var tab = state.get("tab", "HeroSelectionTab")
	if tab != selected_tab:
		_show_tab(tab)
	_applying_state = false

	verify_launch_button()
	verify_step2_button()
	if !is_host:
		cfc._rpc_id(self, 1, "master_state_applied", version)

func _apply_slot_state(slot, slot_state:Dictionary):
	var data: HeroDeckData = team[slot]
	var owner_index = slot_state.get("owner", 1)
	var hero_id = slot_state.get("hero", "")
	var deck_data = slot_state.get("deck", {})
	var deck_id = deck_data.get("id", 0) if deck_data else 0
	var previous = _applied_slots.get(slot, {"owner": 0, "hero": "", "deck_id": 0})

	#data
	if gameData.id_to_network_id.has(owner_index):
		data.owner = gameData.get_player_by_index(owner_index)
	#deck ids are ints, or strings ("base_<hero>"): compared as strings
	if data.get_hero_id() != hero_id or str(data.get_deck_id()) != str(deck_id):
		data.set_hero_id(hero_id) #also clears the deck
		if hero_id and deck_data:
			data.set_deck_data(deck_data)

	#gui
	var hero_deck_select = heroes_container.get_child(slot)
	if previous["owner"] != owner_index:
		hero_deck_select.set_owner(owner_index)
	var hero_changed = previous["hero"] != hero_id
	if hero_changed:
		heroes_container_update(hero_id, slot)
		#counterpart in scenario panel
		var text_rect:TextureRect = team_in_scenario.get_children()[slot+1]
		if hero_id:
			text_rect.texture = cfc.get_hero_portrait(hero_id)
			text_rect.visible = true
		else:
			text_rect.texture = null
			text_rect.visible = false
	if hero_changed or previous["owner"] != owner_index or str(previous["deck_id"]) != str(deck_id):
		hero_deck_select.show_hero_deck(hero_id, deck_data, _decks_to_list(slot, hero_id, deck_data))

	_applied_slots[slot] = {"owner": owner_index, "hero": hero_id, "deck_id": deck_id}

#decks listed for a slot: mine for this hero if the slot is mine (the chosen
#one included), otherwise only the chosen one (I can't change it)
func _decks_to_list(slot, hero_id, deck_data) -> Array:
	if !hero_id:
		return []
	var data: HeroDeckData = team[slot]
	if data.owner and data.owner.network_id == cfc.get_network_unique_id():
		var decks = cfc.get_deck_data_for_hero(hero_id).duplicate()
		if deck_data:
			var found = false
			for deck in decks:
				if str(deck.get("id")) == str(deck_data.get("id")):
					found = true
					break
			if !found:
				decks.append(deck_data)
		return decks
	if deck_data:
		return [deck_data]
	return []

#heroes grid: heroes in the team are disabled, the others enabled
func _update_taken_heroes():
	var taken = []
	for i in HERO_COUNT:
		var hero_id = team[i].get_hero_id()
		if hero_id:
			taken.append(hero_id)
	#campaign: the heroes are set, none can be picked
	var all_taken = campaign_heroes_locked()
	for child in all_heroes_container.get_children():
		if all_taken or child.hero_id in taken:
			if child.available:
				child.disable()
		elif child.hero_id in _taken_heroes:
			child.enable()
	_taken_heroes = taken

#the buttons (and the focus) are only changed when being ready changes: they
#are checked each time a state is displayed, and moving the focus there
#would take it away from a player using a deck list
var _step2_ready = null
var _launch_ready = null

func verify_step2_button():
	if selected_tab != "HeroSelectionTab":
		_step2_ready = null
		return
	var ready = check_ready_for_step2()
	if ready == _step2_ready:
		return
	_step2_ready = ready
			
	if ready:
		enable_step2_button()
		step2_button.grab_focus()
	else:
		disable_step2_button()
		grab_default_focus()
		
func verify_launch_button():
	if selected_tab != "ScenarioSelectionTab":
		_launch_ready = null
		return
	var ready = check_ready_to_launch()
	if ready == _launch_ready:
		return
	_launch_ready = ready
			
	if ready:
		enable_launch_button()
		launch_button.grab_focus()
	else:
		disable_launch_button()
		
		if all_players_have_a_hero() and (selected_tab == "ScenarioSelectionTab"):
			grab_scenario_focus()
		
		if !get_focus_owner():
			grab_default_focus()

#shortcut for cleanliness because get_focus_owner needs a control node...
func get_focus_owner():
	var focus_owner = launch_button.get_focus_owner()
	if !focus_owner:
		grab_default_focus()
		focus_owner = launch_button.get_focus_owner()
	return focus_owner

func check_ready_for_step2() -> bool:
	#only the host moves everyone to the scenario tab
	if !cfc.is_game_master():
		return false

	if !all_players_have_a_hero():
		return false

	if selected_tab != "HeroSelectionTab":
		return false
	
	return true	

func check_ready_to_launch() -> bool:
	if !cfc.is_game_master():
		return false
	
	#can't launch without scenario	
	if (!_scenario):
		return false
	
	#some clients are still processing stuff
	if are_acks_pending():
		return false
	
	if !all_players_have_a_hero():
		return false

	if selected_tab != "ScenarioSelectionTab":
		return false

	if !campaign_team_matches():
		return false
	
	return true

func all_players_have_a_hero() -> bool:
	#can't launch if all players don't have at least one hero
	var players_with_heroes:= {}

	for i in HERO_COUNT:
		var data: HeroDeckData = team[i]
		if (data.get_hero_id()):
			if (data.owner.network_id):
				players_with_heroes[data.owner.network_id] = true
			#the deck is in the team data (set by the host from the owner's
			#request), whatever the deck list displayed here shows
			if (!data.get_deck_id()):
				return false
	if players_with_heroes.size() != gameData.network_players.size():
		return false

	return true

func get_team_size():
	var count = 0
	for i in HERO_COUNT:
		var data: HeroDeckData = team[i]
		if (data.get_hero_id()): 
			count += 1
	return count		
	
func request_release_hero_slot(hero_id):
	cfc._rpc_id(self,1, "request_release_hero", hero_id)

#Attempt to release a slot for a given hero for a given player
#If succesful, everyone gets the new state (the slot keeps its owner)
mastersync func request_release_hero(hero_id) -> int:
	if (not cfc.is_game_master()):
		return -1
	var client_id = cfc.get_rpc_sender_id()
	if !hero_id or campaign_heroes_locked():
		_send_team_state_to(client_id)
		return -1

	for i in HERO_COUNT:
		var data: HeroDeckData = team[i]
		if (data.owner.network_id == client_id and data.get_hero_id() == hero_id):
			host_set_slot(i, "")
			return i
	_send_team_state_to(client_id)
	return -1

#host: owner dropdown of a slot (id: 0 indexed player)
func owner_changed(id, index):
	if (not cfc.is_game_master()):
		return
	#item_selected passes the id which is 0 indexed, but players are 1 indexed
	var player : PlayerData = gameData.get_player_by_index(id+1)
	team[index].owner = player
	_host_state_changed()

#the owner of a slot picked a deck in its list
func deck_changed(deck_data, hero_index, _force_refresh = false):
	cfc._rpc_id(self, 1, "request_deck", hero_index, deck_data)

mastersync func request_deck(slot, deck_data):
	if (not cfc.is_game_master()):
		return
	var client_id = cfc.get_rpc_sender_id()
	var data: HeroDeckData = team.get(slot)
	#only the owner of a slot with a hero, and only a deck for that hero
	#(a deck must never put a hero back in an empty slot)
	if !data or data.owner.network_id != client_id or !data.get_hero_id() \
			or !_is_deck_for_hero(deck_data, data.get_hero_id()):
		_send_team_state_to(client_id)
		return
	host_set_slot(slot, data.get_hero_id(), deck_data)


func request_deck_data(caller_id, _deck_id):
	cfc._rpc_id(self, caller_id, "upload_deck_data", _deck_id)

remotesync func upload_deck_data(_deck_id):
	var client_id =  cfc.get_rpc_sender_id() 
	var deck_data = cfc.deck_definitions[_deck_id]
	cfc._rpc_id(self,client_id, "receive_deck_data", _deck_id, deck_data)

remotesync func receive_deck_data(_deck_id, deck_data):
	var _client_id =  cfc.get_rpc_sender_id() 
	var existing_data = cfc.deck_definitions.get(_deck_id, {})
	if existing_data:
		var checksum1= WCUtils.ordered_hash(existing_data)
		var checksum2 = WCUtils.ordered_hash(deck_data)
		if checksum1 != checksum2:
			#TODO error handling
			var _error = 1
		#return
	process_deck_download(deck_data)

func deck_download_error(msg):
	var label = get_node("%DeckDownloadError")
	label.add_color_override("font_color", ERROR_COLOR)	
	label.text = msg
	push_error(msg)
	
func process_deck_download(deck_data):
	cfc.load_one_deck(deck_data)
	cfc.save_one_deck_to_file(deck_data)
	var hero_id = cfc.get_deck_hero_id(deck_data)
	var decks_data = cfc.get_deck_data_for_hero(hero_id)
	refresh_deck_containers(hero_id, decks_data)

	if cfc._last_deck_error_msg:
		deck_download_error(cfc._last_deck_error_msg)
	else:
		var label = get_node("%DeckDownloadError")
		label.add_color_override("font_color", OK_COLOR)
		label.text = tr("LBL_DECK_DOWNLOADED").format({"id": deck_data["id"]}) 
	

func refresh_deck_containers(hero_id, decks_data):
	for child in heroes_container.get_children():
		#only my slots: the others show the deck their owner picked
		if child.get_hero_id() == hero_id and child.is_mine():
			child.refresh_decks(decks_data)

var _ready_to_launch:= {}
mastersync func ready_to_launch():
	var client_id =  cfc.get_rpc_sender_id()
	_ready_to_launch[client_id] = true
	if _ready_to_launch.size() == gameData.network_players.size():
		_ready_to_launch = {}
		cfc._rpc(self,"launch_client_game")

func save_last_used_deck(hero_id, deck_id):
	if !cfc.game_settings.has("last_deck"):
		cfc.game_settings["last_deck"] = {}
		
	var last_deck_used = cfc.game_settings.get("last_deck", {})
	last_deck_used[hero_id] = deck_id
	cfc.save_settings()
	

func _launch_server_game():
	#a campaign's rules (heroes, prohibited and banned cards): the game
	#doesn't start until the team follows them
	if is_campaign_mode() and _show_campaign_problems(gameData.campaign):
		return
	#expert campaign: a deck changed since the first scenario. A warning, the
	#players decide (launches when confirmed)
	if is_campaign_mode() and !_deck_warning_accepted and _show_campaign_deck_warning(gameData.campaign):
		return
	#the first scenario of a campaign with choices for each player (Mutant
	#Genesis: roles): asked once the team is set (launches when made)
	if is_campaign_mode() and _show_campaign_team_choices(gameData.campaign):
		return
	#the choice the group makes for this scenario (NeXt Evolution: the
	#campaign player side scheme), launches when made
	if is_campaign_mode() and _show_campaign_launch_choice(gameData.campaign):
		return
	#the cards each player may add to their deck for this game (Mutant
	#Genesis: role-building), once their deck and role are known
	if is_campaign_mode() and _show_campaign_launch_picks(gameData.campaign):
		return
	_deck_warning_accepted = false
	disable_launch_button()
	var serialized_team = {}
	for key in team.keys():
		var hero_data = team[key]
		serialized_team[key] = hero_data.savestate_to_json()
		save_last_used_deck(hero_data.get_hero_id(), hero_data.get_deck_id())
	
	var scenario_options = {}
	if gameData.run_auto_tests:
		scenario_options["testsuite"] = gameData.run_auto_tests
	for key in _scenario_options:
		var option_button:OptionButton =  _scenario_options[key]
		scenario_options[key] = option_button.get_selected_metadata()
	#each player's previous game (Git Gud), by player id: decided once at
	#launch and saved with the game, the same on every client
	var previous_game_lost = {}
	for network_id in gameData.network_players:
		var player:PlayerData = gameData.network_players[network_id]
		previous_game_lost[str(player.get_id())] = player.previous_game_lost
	scenario_options["previous_game_lost"] = previous_game_lost
	if scenario_options.has("villain_key"):
		#a campaign linking villains to its scenarios: the scenario's
		if is_campaign_mode() and CampaignData.has_unique_villains(gameData.campaign.campaign_id):
			scenario_options["villain_key"] = CampaignSteps.link_villain(gameData.campaign, str(_campaign_launch.get("node", "")), ScenarioDeckData.get_villain_choice(_scenario).keys())
		scenario_options["villain_key"] = ScenarioDeckData.resolve_random_villain_key(_scenario, scenario_options["villain_key"])
	if is_campaign_mode():
		scenario_options["campaign"] = _campaign_start_game()
		#multiplayer: every player sets the game up with the campaign
		gameData.share_campaign()
	launch_data = {
		"team": serialized_team,
		"scheme_id" : _scenario, 
		"modular_encounters":get_selected_modulars(),
		"expert_mode": is_expert_mode(),
		"scenario_options": scenario_options,
	}
	cfc._rpc(self, "get_launch_data_from_server", launch_data)	
	#_launch_game()
	
remotesync func get_launch_data_from_server(_scenario_data):
	launch_data = _scenario_data
	cfc._rpc_id(self, 1, "ready_to_launch")
	
remotesync func launch_client_game():
	_launch_game() 	

	
func is_expert_mode():
	return expert_mode.pressed
	
func _launch_game():	
	# server pressed on launch, start the game!
	if !launch_data:
		var _error = 1
		return
		#panic!
	var serialized_team = launch_data["team"]
	#team = {} 
	for key in serialized_team.keys():
		team[key].loadstate_from_json(serialized_team[key])
	gameData.set_team_data(team)
	
	gameData.set_scenario_data(launch_data)
	gameData.campaign_launch = {}
#	set_process(false) #prevents calling process on variables being deleted during scene change
	get_tree().change_scene(CFConst.PATH_CUSTOM + 'menus/GetReady.tscn')
	self.queue_free()

#
# Campaign mode
#

func is_campaign_mode() -> bool:
	return !_campaign_launch.empty() and gameData.campaign != null

#the heroes of the campaign, once it has some: they are set, the player
#can change their deck
func _campaign_setup_team():
	if !is_campaign_mode():
		return
	get_node("%ScenarioHeader").text = gameData.campaign.get_title()
	if !cfc.is_game_master():
		return
	var slot = 0
	for hero in _campaign_launch.get("heroes", []):
		var hero_id = hero.get("hero_id", "")
		var deck_data = hero.get("deck_data", {})
		if !_is_deck_for_hero(deck_data, hero_id):
			deck_data = _default_deck_for_hero(hero_id)
		#multiplayer: each hero with the player who played it so far
		var owner_id = int(hero.get("owner", 1))
		if gameData.id_to_network_id.has(owner_id):
			team[slot].owner = gameData.get_player_by_index(owner_id)
		host_set_slot(slot, hero_id, deck_data)
		slot += 1

#the campaign's scenario, selected when the scenarios are loaded
func _campaign_select_scenario():
	if !is_campaign_mode() or _campaign_scenario_selected:
		return
	_campaign_scenario_selected = true
	scenario_select(_campaign_launch["scheme_id"])

#after the first scenario, the heroes are the campaign's: they can't be
#changed, only their decks
func campaign_heroes_locked() -> bool:
	return is_campaign_mode() and _campaign_launch.get("heroes_fixed", false)

#the cards the campaign took away (allies in Hydra Prison): the decks
#shown go without them
func campaign_state_for_decks():
	return gameData.campaign if is_campaign_mode() else null

#the team, as the campaign sees it: [{"hero_id", "deck_data", "owner"}], in
#seat order (owner: the player, 1 indexed)
func _campaign_team() -> Array:
	var heroes = []
	for i in HERO_COUNT:
		var data: HeroDeckData = team[i]
		if data.get_hero_id():
			var owner = data.owner.get_id() if data.owner else 1
			heroes.append({"hero_id": data.get_hero_id(), "deck_data": data.deck_data, "owner": owner})
	return heroes

#expert campaign, a deck changed since the first scenario: shown before
#launching. Exported: the text before the list of decks
export var expert_deck_warning := "MSG_EXPERT_DECK_WARNING"
var _deck_warning_accepted := false

func _show_campaign_deck_warning(state) -> bool:
	var warnings = CampaignRules.deck_warnings(state, _campaign_team())
	if !warnings:
		return false
	var dialog: ConfirmationDialog = get_node("%CampaignDeckWarningDialog")
	dialog.dialog_text = tr("MSG_CHANGED_SINCE_FIRST_SCENARIO").format({"warning": tr(expert_deck_warning), "changes": warnings})
	dialog.popup_centered()
	return true

func _on_CampaignDeckWarningDialog_confirmed():
	_deck_warning_accepted = true
	_launch_server_game()

#the team's campaign choices (CampaignTeamChoices: {player index: {key:
#value}}), recorded with the team (_campaign_start_game). The host makes
#them for every player
const CampaignTeamChoicesScene = preload("res://src/wc/campaign/CampaignTeamChoices.tscn")
var _team_choice_values = null

func _show_campaign_team_choices(state) -> bool:
	if state.has_players() or _team_choice_values != null:
		return false
	if CampaignData.get_team_choices(state.campaign_id).empty():
		return false
	var dialog = CampaignTeamChoicesScene.instance()
	add_child(dialog)
	dialog.setup(state.campaign_id, _campaign_team())
	dialog.connect("choices_made", self, "_on_campaign_team_choices_made", [dialog])
	dialog.connect("popup_hide", self, "_on_campaign_team_choices_hidden", [dialog])
	dialog.popup_centered()
	return true

func _on_campaign_team_choices_made(values, dialog):
	_team_choice_values = values
	dialog.queue_free()
	_launch_server_game()

#the choice the group makes when launching (a card id, NeXt Evolution: the
#campaign player side scheme), recorded with the team (_campaign_start_game).
#Not asked again when the scenario is played again after a defeat (the log
#keeps it until the scenario is won). The host makes it
const CampaignLaunchChoiceScene = preload("res://src/wc/campaign/CampaignLaunchChoice.tscn")
var _launch_choice_value = null

func _show_campaign_launch_choice(state) -> bool:
	if _launch_choice_value != null:
		return false
	if !CampaignSteps.launch_choice_needed(state, str(_campaign_launch.get("node", ""))):
		return false
	var dialog = CampaignLaunchChoiceScene.instance()
	add_child(dialog)
	dialog.setup(state)
	dialog.connect("choice_made", self, "_on_campaign_launch_choice_made", [dialog])
	dialog.connect("popup_hide", self, "_on_campaign_launch_choice_hidden", [dialog])
	dialog.popup_centered()
	return true

func _on_campaign_launch_choice_made(card_id, dialog):
	_launch_choice_value = card_id
	dialog.queue_free()
	_launch_server_game()

func _on_campaign_launch_choice_hidden(dialog):
	#canceled: asked again at the next launch
	if is_instance_valid(dialog) and _launch_choice_value == null:
		yield(get_tree(), "idle_frame")
		if is_instance_valid(dialog) and !dialog.visible:
			dialog.queue_free()

#the picks made when launching ({player index: [card ids]}, Mutant Genesis:
#role-building), recorded with the team (_campaign_start_game). The host
#makes them for every player
const CampaignLaunchPicksScene = preload("res://src/wc/campaign/CampaignLaunchPicks.tscn")
var _launch_pick_values = null
#the cost option index of each pick (CampaignLaunchPicks.get_paid)
var _launch_pick_paid := []

func _show_campaign_launch_picks(state) -> bool:
	if _launch_pick_values != null:
		return false
	if !CampaignSteps.launch_picks_enabled(state, str(_campaign_launch.get("node", ""))):
		return false
	var choice_key = str(CampaignData.get_launch_picks(state.campaign_id).get("aspects", {}).get("choice", ""))
	var heroes = _campaign_team()
	#each player's role: just chosen (first scenario), or the campaign's
	var choices = []
	for i in heroes.size():
		var choice = ""
		if _team_choice_values and _team_choice_values.has(i):
			choice = str(_team_choice_values[i].get(choice_key, ""))
		elif state.has_players():
			var value = state.get_value(choice_key, i)
			choice = str(value) if value != null else ""
		choices.append(choice)
	var dialog = CampaignLaunchPicksScene.instance()
	add_child(dialog)
	dialog.setup(state, heroes, choices)
	dialog.connect("picks_made", self, "_on_campaign_launch_picks_made", [dialog])
	dialog.connect("popup_hide", self, "_on_campaign_launch_picks_hidden", [dialog])
	dialog.popup_centered()
	return true

func _on_campaign_launch_picks_made(values, dialog):
	_launch_pick_values = values
	_launch_pick_paid = dialog.get_paid()
	dialog.queue_free()
	_launch_server_game()

func _on_campaign_launch_picks_hidden(dialog):
	#canceled: asked again at the next launch
	if is_instance_valid(dialog) and _launch_pick_values == null:
		yield(get_tree(), "idle_frame")
		if is_instance_valid(dialog) and !dialog.visible:
			dialog.queue_free()

func _on_campaign_team_choices_hidden(dialog):
	#canceled (or hidden to show an error: it pops up again)
	if is_instance_valid(dialog) and _team_choice_values == null:
		yield(get_tree(), "idle_frame")
		if is_instance_valid(dialog) and !dialog.visible:
			dialog.queue_free()

#the team breaks the campaign's rules: a dialog says how, true
func _show_campaign_problems(state) -> bool:
	var heroes = _campaign_team()
	var problems = CampaignRules.check_team(state, heroes)
	if !problems:
		return false
	var dialog: AcceptDialog = get_node("%CampaignProblemsDialog")
	dialog.dialog_text = tr("MSG_TEAM_CANT_PLAY_CAMPAIGN").format({"problems": CampaignRules.describe_problems(problems, heroes)})
	dialog.popup_centered()
	return true

#after the first scenario, the heroes are the campaign's, in the same seats
func campaign_team_matches() -> bool:
	if !is_campaign_mode():
		return true
	var heroes = _campaign_launch.get("heroes", [])
	if !heroes or !_campaign_launch.get("heroes_fixed", false):
		return true
	if get_team_size() != heroes.size():
		return false
	for i in heroes.size():
		var data: HeroDeckData = team[i]
		if str(data.get_hero_id()) != str(heroes[i].get("hero_id", "")):
			return false
	return true

#the campaign records the team (its heroes at the first scenario, the decks
#chosen for this one) and the game gets the campaign option
func _campaign_start_game() -> Dictionary:
	var state = gameData.campaign
	var heroes = _campaign_team()
	if !state.has_players():
		state.set_players(heroes)
		if _team_choice_values:
			for i in _team_choice_values:
				for key in _team_choice_values[i]:
					state.apply({"op": "set", "key": key, "value": _team_choice_values[i][key], "player": int(i)})
		_team_choice_values = null
	else:
		for i in heroes.size():
			state.set_player_deck(i, heroes[i]["deck_data"])
	#the group's choice for this scenario (the campaign player side scheme)
	if _launch_choice_value:
		CampaignSteps.apply_launch_choice(state, str(_launch_choice_value))
	_launch_choice_value = null
	#this game's picks (role-building), none when the scenario has none
	var picks_key = str(CampaignData.get_launch_picks(state.campaign_id).get("log_key", ""))
	if picks_key:
		for i in heroes.size():
			var picks = []
			if _launch_pick_values and _launch_pick_values.has(i):
				picks = _launch_pick_values[i]
			state.apply({"op": "set", "key": picks_key, "value": picks, "player": i})
		CampaignSteps.set_launch_pick_costs(state, _launch_pick_paid)
	_launch_pick_values = null
	_launch_pick_paid = []
	state.save()
	return {
		"id": state.campaign_id,
		"node": _campaign_launch.get("node", ""),
		"expert_campaign": state.expert_campaign,
	}

func on_button_pressed(_button_name : String) -> void:
	match _button_name:
		"LaunchButton":
			_launch_server_game()		
		#"Cancel":
			#TODO disconnect?
		#	get_tree().change_scene(CFConst.PATH_CUSTOM + 'MainMenu.tscn')

func _on_Menu_resized() -> void:
	resize()


#
# Network Sanity functions
#

#host: some players haven't displayed the latest state yet (players who left
#are not waited for)
func are_acks_pending():
	if _broadcast_pending:
		return true
	if !gameData.is_multiplayer_game:
		return false
	for client_id in get_tree().get_network_connected_peers():
		if !gameData.network_players.has(client_id):
			continue
		if _client_state_versions.get(client_id, 0) < _state_version:
			return true
	return false

#
# Deck Download functions
#


var _deck_dl_backup = false
func _download_error(url, filename):
	if _current_dl_url != url:
		#this download doesn't concern us
		return false
	
	#try again with the other alternate url for decks		
	if !_deck_dl_backup:
		_deck_dl_backup = true
		_on_DownloadDeck_pressed()
		return false

	push_error("Deck couldn't be downloaded.")

	#if we reached this point, the download is confirmed failed
	#so we reinit theGUI 		
	reinit_deck_dl_gui()	
	
	return true

func _file_downloaded(url, filename):
	if _current_dl_url != url:
		#this download doesn't concern us
		return
			
#	var result = true
	var content = WCUtils.read_json_file(filename)

	if content:
		process_deck_download(content)
		#if we reached this point, the download is complete
		#so we reinit theGUI 		
		reinit_deck_dl_gui()			
	else:
		_download_error(url, filename)
		

func start_deck_download(deck_id_str):
	var button = get_node("%DownloadDeckButton")
	button.disabled = true
	var base_url = cfc.game_settings.get("decks_base_url","")
	if _deck_dl_backup:
		base_url = cfc.game_settings.get("decks_base_url_backup","")
	if !base_url:
		deck_download_error("missing download url in settings file")
		button.disabled = false
		return
	_current_dl_url = base_url + deck_id_str + ".json"
	
	fileDownloader.start_download([_current_dl_url])
	

func reinit_deck_dl_gui():
	_deck_dl_backup = false
	var button = get_node("%DownloadDeckButton")
	button.disabled = false	



func _on_DownloadDeck_pressed():
	var to_download:LineEdit = get_node("%DownloadDeckNumber")
	if !to_download.text.is_valid_integer():
		return
	start_deck_download(to_download.text)
	pass # Replace with function body.


var _debug_show_preview_counter = 0
func show_preview(card_id):
	if loading:
		return
	if select_tab_animating:
		return	
	#there's a bug where the preview looks huge for a split second when loadingthe screen
	#and I'm too lazy to figure it out
	if !_debug_show_preview_counter:
		_debug_show_preview_counter = 1
		return
	if cfc.get_setting("disable_card_images"):
		return
		#TODO support for text mode
			
	var large_picture = get_node("%LargePicture")

	var card_data = cfc.get_card_by_id(card_id)
	var horizontal = card_data["_horizontal"]
	var filename = cfc.get_img_filename(card_id)	
	var new_img = WCUtils.load_img(filename)
	if not new_img:
		return	
	var imgtex = ImageTexture.new()
	imgtex.create_from_image(new_img)	
	large_picture.texture = imgtex
	large_picture.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	# In case the generic art has been modulated, we switch it back to normal colour
	large_picture.self_modulate = Color(1,1,1)
	large_picture.visible = true
	if horizontal:
		_preview_rotation = 90
	else:
		_preview_rotation = 0
	large_picture.rect_size = Vector2(300, 420)
	large_picture_id = card_id
	
func hide_preview(card_id):
	if large_picture_id!= card_id:
		return
	var large_picture = get_node("%LargePicture")		
	large_picture.visible = false


func _on_CancelButton_pressed():
	#campaign mode: back to the campaign
	if is_campaign_mode():
		gameData.campaign_launch = {}
		#multiplayer: the host takes everyone back, a client leaves
		if gameData.is_multiplayer_game:
			if cfc.is_game_master():
				gameData.campaign_change_scene(CFConst.PATH_CUSTOM + 'campaign/CampaignMenu.tscn')
				return
		else:
			get_tree().change_scene(CFConst.PATH_CUSTOM + 'campaign/CampaignMenu.tscn')
			return
	self.queue_free()
	gameData.disconnect_from_network()
	get_tree().change_scene(CFConst.PATH_CUSTOM + 'MainMenu.tscn')




func _on_FolderLabel_pressed():
	OS.shell_open(ProjectSettings.globalize_path("user://"))
	pass # Replace with function body.


func _on_ButtonNext_pressed():
	select_tab("ScenarioSelectionTab")


func _on_ButtonBackToHeroes_pressed():
	select_tab("HeroSelectionTab")



func _on_DLCancelButton_pressed():
	hide_download_menu()



func _on_LinkButton_pressed():
	self.queue_free()
	gameData.disconnect_from_network()
	gameData.menu_command = {
		"page": "options",
		"subpage": "gameplay"
	}
	get_tree().change_scene(CFConst.PATH_CUSTOM + 'MainMenu.tscn')
