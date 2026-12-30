class_name OptionsMenu
extends Node2D


onready var v_box_container = $PanelContainer/general/VBoxContainer
onready var file_dialog = get_node("%FileDialog")
onready var h_box_container = $PanelContainer/general/VBoxContainer/DebugContainer
onready var advanced_settings_container = get_node("%AdvancedSettingsContainer")
const NOTIFICATION_LEVELS := [
	"noob",
	"normal",
	"expert",
	"debug"
]

# warning-ignore:unused_signal
signal exit_options_menu

var board_mode = true
enum FILE_DIALOG_MODES {
	IMPORT_CARD_BACK,
	IMPORT_BATTLE_BG
}
var file_dialog_mode = FILE_DIALOG_MODES.IMPORT_BATTLE_BG

#saving and loading games (the file dialog is for importing pictures)
const SaveLoadScreen = preload("res://src/wc/menus/saves/SaveLoadScreen.gd")
const SaveLoadScreenScene = preload("res://src/wc/menus/saves/SaveLoadScreen.tscn")
var _save_screen = null

func init_button_signals(node):
	if node.has_signal('pressed'):			
		node.connect('pressed', self, 'on_button_pressed', [node.name])
		node.connect('mouse_entered', node, 'grab_focus')		

	for child in node.get_children():
		init_button_signals(child)

func _ready():	
	init_button_signals(self)
	
	file_dialog.connect("file_selected", self, "_on_file_selected")	
	file_dialog.set_theme(load("res://themes/darktheme/darktheme.theme"))
	resize()
	self.visible = false
	select_tab("general")
	update_mods_button_text()
	
	if cfc.get_internal_setting("disable_mods"):
		get_node("%ModsButton").visible = false

	if cfc.get_internal_setting("disable_tests"):
		get_node("%TestContainer").visible = false
	else:
		var test_options_btn:OptionButton = get_node("%TestOptions")
		test_options_btn.select(1)	
			
func on_button_pressed(_button_name : String) -> void:
	match _button_name:
		"BackButton":
			# warning-ignore:return_value_discarded
			close_me()
		"TestsButton":
			# warning-ignore:return_value_discarded
			var test_options_btn:OptionButton = get_node("%TestOptions")
			var test_option = test_options_btn.get_item_text(test_options_btn.selected)
			var split:PoolStringArray = test_option.split(" ")
			var test_options:= []
			for option in split:
				option = option.strip_edges().to_lower()
				if option:
					test_options.append(option)
			gameData.start_tests(test_options)
			close_me()
		"DebugButton":
			var debug_button:CheckButton = get_node("%DebugButton")
			var value = debug_button.pressed
			cfc._debug = value
			var piles = cfc.get_tree().get_nodes_in_group("piles")
			for pile in piles:
				pile.allow_facedown_popup = cfc._debug
			if cfc._debug:
				cfc.output_perf_monitors()	
			gameData.phaseContainer.toggle_display_debug(value)
			close_me()			
		"SaveButton":
			save_game()	
		"ForceResyncButton":
			var json = gameData.save_gamedata()
			gameData.load_gamedata(json)
			close_me()				
		"LoadButton":
			load_game()	
		"MainMenuButton":
			back_to_main_menu()
		"CreditsButton":
			# warning-ignore:return_value_discarded
			get_tree().change_scene(CFConst.PATH_CUSTOM + 'menus/Credits.tscn')
#MODS	
		"ModsBackButton":
			hide_mods_options()
		"ModsButton":
			show_mods_options()	
		"LoadBgButton":
			load_bg()
		"LoadCardBackButton":
			load_card_back()	
		"DeleteGfxButton":
			delete_custom_gfx()									
		"EnableModsButton":
			enable_disable_mods()
		"EnableBetaButton":
			enable_disable_beta()			
							
		"RestartButton":
			restart_game()	
		"Controls":
			show_controls()
		"GameplayBackButton":
			hide_gameplay_options()
		"GameplayOptionsButton":
			show_gameplay_options()
	
		"ClearCacheButton":
			clear_cache()			
		"ClearAllButton":
			delete_all()				
		"AdvancedSettingsButton":
			show_advanced_settings()
		"AdvancedSettingsBackButton":
			hide_advanced_settings()
		"ResetSettingsButton":
			reset_settings()
		"DeleteResourcesButton":
			delete_resources()
		"DeleteImgButton":
			delete_images()			

func get_cancel_button(tab_name):
	match tab_name:
		"gameplay":
			return get_node("%GameplayBackButton")
		_:
			return get_node("%BackButton")

func select_tab(tab_name):
	match tab_name:
		"gameplay", "mods":
			load_options()
		"advanced":
			load_advanced_settings()	
	
	for tab in $PanelContainer.get_children():
		tab.visible = false

	get_node("%" + tab_name).visible = true
	cfc.default_button_focus(get_node("%" + tab_name))
	#get_node("%" + tab_name).set_as_toplevel(true)	

func hide_mods_options():
	save_options()
	select_tab("general")

func show_mods_options():
	select_tab("mods")

func hide_gameplay_options():
	save_options()
	select_tab("general")

func show_gameplay_options():
	select_tab("gameplay")

func hide_advanced_settings():
	save_advanced_settings()
	select_tab("general")

func show_advanced_settings():	
	select_tab("advanced")

func clear_cache():
	cfc.clear_cards_cache($PanelContainer)
	
	#also delete failed images
	var dir = Directory.new()
	var _op_result = dir.remove("user://failed_image_downloads.json")
	

func message(msg, display_container):
	var msg_dialog:AcceptDialog = AcceptDialog.new()
	msg_dialog.window_title = tr(msg)
	display_container.add_child(msg_dialog)
	msg_dialog.popup_centered()		

func warning(title, message, action):
	var dialog:ConfirmationDialog = ConfirmationDialog.new()
	dialog.window_title = tr(title)
	dialog.set_text(tr(message))		

	dialog.connect("confirmed", self, action)
	add_child(dialog)
	dialog.popup_centered()			

func reset_settings():
	warning ("TITLE_RESET_SETTINGS", "MSG_RESET_SETTINGS", "confirm_reset_settings")
func delete_resources():
	warning ("TITLE_DELETE_RESOURCES", "MSG_DELETE_RESOURCES", "confirm_delete_resources")
func delete_images():
	warning ("TITLE_DELETE_IMAGES", "MSG_DELETE_IMAGES", "confirm_delete_images")			
func delete_all():
	warning ("TITLE_DELETE_EVERYTHING", "MSG_DELETE_EVERYTHING", "confirm_delete_all")			

func delete_custom_gfx():
	var result = WCUtils.delete_dir_recursive("user://Gfx", false)
	var msg = "MSG_GFX_DELETE_FAILED"
	if result:
		msg  = "MSG_GFX_DELETED"
	message(msg, $PanelContainer)	

func confirm_reset_settings():
	cfc.reset_settings_to_default()
	load_advanced_settings()
		
func confirm_delete_resources():
	WCUtils.mark_all_pck_for_deletion()
	
func confirm_delete_images():
	cfc.delete_all_images()

func confirm_delete_all():
	gameData.theAudioManager.stop_all()	
	cfc.delete_all_user()
	
func load_options():
	var notifications_level = cfc.game_settings.get("notifications_level", "normal").to_lower()
	var options_button:OptionButton = get_node("%NotificationsLevel")
	options_button.select(1) #normal
	
	for i in NOTIFICATION_LEVELS.size():
		if NOTIFICATION_LEVELS[i] == notifications_level: 
			options_button.select(i)
			break
			
	var adventure_mode = cfc.game_settings.get("adventure_mode", true)
	var adv_check:CheckBox = get_node("%AdventureMode")
	adv_check.set_pressed_no_signal(adventure_mode)		

	var sequential_check:CheckBox = get_node("%SequentialCardAnimations")
	sequential_check.set_pressed_no_signal(cfc.game_settings.get("sequential_card_animations", true))

	var music_vol_slider:HSlider = get_node("%MusicVol")
	var music_vol = cfc.game_settings["music_volume"]
	music_vol_slider.value = int (music_vol)
	
	var sfx_vol_slider:HSlider = get_node("%SfxVol")
	var sfx_vol = cfc.game_settings["sfx_volume"]
	sfx_vol_slider.value = int (sfx_vol)	

func save_options():
	var options_button:OptionButton = get_node("%NotificationsLevel")
	cfc.game_settings["notifications_level"] = NOTIFICATION_LEVELS[options_button.selected]
	gameData.theAnnouncer.init_notifications_level()
	
	var adv_check:CheckBox = get_node("%AdventureMode")
	cfc.game_settings["adventure_mode"] = adv_check.pressed

	var sequential_check:CheckBox = get_node("%SequentialCardAnimations")
	cfc.game_settings["sequential_card_animations"] = sequential_check.pressed

	var music_vol_slider:HSlider = get_node("%MusicVol")
	var music_vol = music_vol_slider.value
	cfc.game_settings["music_volume"] = music_vol
	
	var sfx_vol_slider:HSlider = get_node("%SfxVol")
	var sfx_vol = sfx_vol_slider.value
	cfc.game_settings["sfx_volume"] = sfx_vol	

	cfc.save_settings()

#these options already have menus/buttons to access them and
#should not be surfaced in advanced settings
const NON_ADVANCED_OPTIONS = [ 
	"adventure_mode",
	"enable_beta_sets",	
	"enable_fanmade_sets",
	"fullscreen",
	"lang",
	"music_volume", 	 
	"notifications_level",
	"sequential_card_animations",
	"sfx_volume",	
]
	
func load_advanced_settings():
	for child in advanced_settings_container.get_children():
		advanced_settings_container.remove_child(child)
	
	var setting_keys = cfc.game_settings.keys() 
	setting_keys.sort()
	
	for setting_key in setting_keys:
		if setting_key in NON_ADVANCED_OPTIONS:
			continue
		var value = cfc.game_settings.get(setting_key, null)
		if value == null:
			continue		
		var element = null		
		match typeof(value):
			TYPE_STRING:
				element = LineEdit.new()
				element.rect_min_size.x = 700
				element.text = value
			TYPE_BOOL:
				element = CheckBox.new()
				element.pressed = value
			TYPE_INT, TYPE_REAL:
				element = LineEdit.new()
				element.rect_min_size.x = 50
				element.text = str(value)
		if element:
			var container = HBoxContainer.new()
			container.name = setting_key
			var label = Label.new()
			label.text = setting_key
			container.add_child(label)			
			container.add_child(element)
			advanced_settings_container.add_child(container)

func save_advanced_settings():
	for child in advanced_settings_container.get_children():
		var setting_key = child.name
		var element = child.get_children()[1]
		var old_value = cfc.game_settings.get(setting_key, null)
		if old_value == null:
			continue				
		match typeof(old_value):
			TYPE_STRING:
				cfc.game_settings[setting_key] = element.text
			TYPE_BOOL:
				cfc.game_settings[setting_key] = element.pressed
			TYPE_INT, TYPE_REAL:
				var value = element.text
				if value.is_valid_integer():
					 cfc.game_settings[setting_key] = int(value)
				else:
					cfc.game_settings[setting_key] = float(value)

	cfc.save_settings()

func show_controls():
	var overlay = get_node("%Overlay")
	var overlay_texture = overlay.get_children()[0]
	if !overlay_texture.texture:
		overlay_texture.texture = load("res://assets/other/controls_switch.png")
	if !overlay.visible:			
		overlay.visible = true
		hide_menu()
		
func hide_controls() -> bool:
	var overlay = get_node("%Overlay")	
	if overlay.visible:			
		overlay.visible = false
		show_menu()
		return true
	return false

func hide_menu():
	var overlay = get_node("%Overlay")
	if !overlay.visible:			
		var overlay2 = get_node("%Overlay2")
		overlay2.visible = true
		
	$PanelContainer.hide()
	
func show_menu():
	#doing a pause here to not react to a previous button press
	yield(get_tree().create_timer(0.1), "timeout")

	var overlay = get_node("%Overlay")			
	var overlay2 = get_node("%Overlay2")
	overlay2.visible = false
	overlay.visible = false
	
	$PanelContainer.show()
	

	cfc.default_button_focus($PanelContainer)
	
func _input(event):
	if !self.visible:
		return
	#the save/load screen handles its own keys
	if is_instance_valid(_save_screen) and _save_screen.visible:
		return
	if event.is_pressed() and !event.is_echo():
		if hide_controls():
			return

	if gamepadHandler.is_ui_cancel_pressed(event):
#		get_tree().is_input_handled()
		for tab in ["general", "gameplay"]:
			if get_node("%" + tab).visible:
				var button:Button = get_cancel_button(tab)
#				get_tree().is_input_handled()
				on_button_pressed(button.name)
				return

var _temporary_disabled_nodes = {}
var disabled_container = null
		
func close_me():
	#set_process(false)
	cfc.set_game_paused(false)
	visible = false
	#doing a pause here to not react to a previous button press
	yield(get_tree().create_timer(0.1), "timeout")
	if cfc.NMAP.has("board"):	
		cfc.NMAP.board.enable_focus_mode()
		cfc.NMAP.board.visible = true

	if _temporary_disabled_nodes:
		cfc.enable_focus_mode(_temporary_disabled_nodes)
	if disabled_container:
		cfc.default_button_focus(disabled_container)

func show_me(container_to_disable = null, subpage = ""):

	get_node("%GameplayBackButton").icon = gamepadHandler.get_icon_for_action("ui_cancel")
	get_node("%BackButton").icon = gamepadHandler.get_icon_for_action("ui_cancel")


	if container_to_disable:
		_temporary_disabled_nodes= cfc.disable_focus_mode(container_to_disable) 
		disabled_container = container_to_disable
		
	get_node("%Controls").visible = gamepadHandler.is_controller_input()
	get_node("%ForceResyncButton").visible = gameData.is_multiplayer_game and cfc.is_game_master()
	#loading replaces everyone's game, and only the host keeps checkpoints
	get_node("%LoadSave").visible = !gameData.is_multiplayer_game or cfc.is_game_master()

	if !cfc.NMAP.has("board"):
		board_mode = false
	
	if !board_mode:
		for button_name in ["%LoadSave", "%DebugContainer", "%RestartButton", "%MainMenuButton"]:
			get_node(button_name).visible = false
		$PanelContainer.self_modulate.a = 1	
	#credits leave the current screen: from the main menu only
	get_node("%CreditsButton").visible = !board_mode
		
	visible = true
	cfc.set_game_paused(true)
	if cfc.NMAP.has("board"):
		cfc.NMAP.board.disable_focus_mode()
		cfc.NMAP.board.visible = false 		
		
	cfc.default_button_focus(v_box_container)
	if subpage:
		select_tab(subpage)

func enable_disable_mods():
	enable_disable_cached_feature('enable_fanmade_sets')
	return

func enable_disable_beta():
	enable_disable_cached_feature('enable_beta_sets')
	return

func enable_disable_cached_feature(feature_name):
	if cfc.get_setting(feature_name):
		cfc.set_setting(feature_name, false)	
	else:
		cfc.set_setting(feature_name,true)
	update_mods_button_text()
	cfc.clear_cards_cache($PanelContainer)
	return		
	

func update_mods_button_text():
	if cfc.get_setting('enable_fanmade_sets'):
		get_node("%EnableModsButton").text = "BTN_DISABLE_FANMADE_SETS"
	else:
		get_node("%EnableModsButton").text = "BTN_ENABLE_FANMADE_SETS"

	if cfc.get_setting('enable_beta_sets'):
		get_node("%EnableBetaButton").text = "BTN_DISABLE_BETA_SETS"
	else:
		get_node("%EnableBetaButton").text = "BTN_ENABLE_BETA_SETS"
	
func restart_game():
	var path = gameData.saves.restart_path(gameData.get_players_count(), gameData.is_campaign_game())
	var json = WCUtils.read_json_file(path)
	if (json):
		gameData.load_gamedata(json)
	close_me()		

func back_to_main_menu():
	cfc.quit_game()
	get_tree().change_scene(CFConst.PATH_CUSTOM + 'MainMenu.tscn')

func save_game():
	_open_save_screen(SaveLoadScreen.MODE.SAVE)
	
func load_game():
	_open_save_screen(SaveLoadScreen.MODE.LOAD)

#the save/load screen (SaveLoadScreen.tscn), made the first time
func _open_save_screen(mode):
	hide_menu()
	if !is_instance_valid(_save_screen):
		_save_screen = SaveLoadScreenScene.instance()
		add_child(_save_screen)
		_save_screen.connect("closed", self, "_on_save_screen_closed")
	#the options menu is hidden while a save takes its screenshot
	_save_screen.capture_root = self
	_save_screen.open(mode)

func _on_save_screen_closed(loaded):
	if loaded:
		close_me()
	else:
		show_menu()

func load_bg():
	hide_menu()	
	file_dialog.set_access(FileDialog.ACCESS_FILESYSTEM)
	file_dialog.set_filters(["*.png", "*.jpeg", "*.jpg"])
	file_dialog.set_current_path(OS.get_system_dir(OS.SYSTEM_DIR_DOWNLOADS))
	file_dialog_mode = FILE_DIALOG_MODES.IMPORT_BATTLE_BG
	file_dialog.mode = FileDialog.MODE_OPEN_FILE
	file_dialog.popup_centered()

func load_card_back():
	hide_menu()	
	file_dialog.set_access(FileDialog.ACCESS_FILESYSTEM)
	file_dialog.set_filters(["*.png", "*.jpeg", "*.jpg"])	
	file_dialog.set_current_path(OS.get_system_dir(OS.SYSTEM_DIR_DOWNLOADS))
	file_dialog_mode = FILE_DIALOG_MODES.IMPORT_CARD_BACK
	file_dialog.mode = FileDialog.MODE_OPEN_FILE
	file_dialog.popup_centered()

func _on_file_selected(path):
	show_menu()	
	print("Selected file: ", path)
	match file_dialog_mode:
		FILE_DIALOG_MODES.IMPORT_BATTLE_BG:
			var result = WCUtils.import_battle_background(path)
			var msg = "NOT OK - Couldn't import"
			if result:
				msg  = "OK - Imported Succesfully"
			message(msg, $PanelContainer)
				
		FILE_DIALOG_MODES.IMPORT_CARD_BACK:
			var result = WCUtils.import_card_back(path)
			var msg = "NOT OK - Couldn't import"
			if result:
				msg  = "OK - Imported Succesfully"
			message(msg, $PanelContainer)


func _on_FileDialog_popup_hide():
	show_menu()
	pass # Replace with function body.


func resize():
	self.scale = cfc.hardcoded_positions_modifier
	pass
