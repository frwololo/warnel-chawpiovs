# warning-ignore-all:UNUSED_ARGUMENT
# warning-ignore-all:RETURN_VALUE_DISCARDED

extends Panel

# The time it takes to switch from one menu tab to another
const menu_switch_time = 0.35

const CampaignStateScript = preload("res://src/wc/campaign/CampaignState.gd")
const CampaignDataScript = preload("res://src/wc/campaign/CampaignData.gd")

onready var v_buttons := $CenterContainer/VBox/VButtons
onready var exit_button := get_node("%Exit")
onready var v_folder_label := get_node("%FolderLabel")
onready var main_title :=  get_node("%MainTitle")
onready var texture_rect = get_node("%TextureRect")
onready var deckbuild_button = get_node("%DeckBuilder")

var http_request: HTTPRequest = null
var _current_destination = ""
var _current_url = ""
var _current_card_key = ""
var _current_percent = 0.0
var _loading_text_prefix =""

enum LOAD_STATUS {
	NOT_STARTED,
	IN_PROGRESS,
	COMPLETE
}

var _load_status = LOAD_STATUS.NOT_STARTED
var _loading_error = false
var _network_error = ""

signal one_download_completed()
signal sets_download_completed()
signal release_check_completed()

var _next_scene = ""
var _next_scene_counter = 0

# WebRTC prototype: "--webrtc-probe" on the command line,
# or "?webrtc_probe" in the page URL for the HTML5 build
func _webrtc_probe_requested() -> bool:
	if "--webrtc-probe" in Array(OS.get_cmdline_args()):
		return true
	if OS.has_feature("JavaScript"):
		return JavaScript.eval("new URLSearchParams(window.location.search).has('webrtc_probe')", true) == true
	return false

# Called when the node enters the scene tree for the first time.
func _ready() -> void:
	if _webrtc_probe_requested():
		get_tree().call_deferred("change_scene", "res://src/wc/lobby/webrtc_probe/WebRTCProbe.tscn")
		return
	if cfc.game_settings.has("fullscreen"):
		cfc.set_fullscreen(cfc.game_settings["fullscreen"])
	

	
	#no language chosen yet (first launch): the system's language if the
	#selector offers it (fr_FR -> fr), else English. Always set, with the
	#selector showing it: left unset, Godot used the system's locale under
	#an "EN" selector (French buttons, and "EN" couldn't be selected again)
	var user_locale = cfc.get_setting("lang").to_lower()
	var options:OptionButton = get_node("%LangButton")
	var available = []
	for i in options.get_item_count():
		available.append(options.get_item_text(i).to_lower())
	if !user_locale:
		var system_lang = OS.get_locale_language().to_lower()
		user_locale = system_lang if system_lang in available else "en"
	for i in available.size():
		if available[i] == user_locale:
			options.select(i)
	TranslationServer.set_locale(user_locale)
	if user_locale != "en":
		cfc.load_card_translations()		
		
	gameData.disconnect_from_network()
	gameData.sanity_cleanup()	
	#back from the campaign screens: not launching a campaign scenario
	gameData.campaign_launch = {}
	create_default_folders()
	#hide all buttons while we load, but keep the exit button
	_hide_buttons()	
	exit_button.visible = true
	exit_button.grab_focus()

	if gamepadHandler.is_controller_input() or !cfc.game_settings.get("can_toggle_fullscreen", true):
			get_node("%FullscreenCheck").visible = false

	if gamepadHandler.is_controller_input():
		#disabling options not compatible with gamepad
		deckbuild_button.disabled = true
		deckbuild_button.text = "Deck Editor (not compatible with gamepad input)"
		deckbuild_button.focus_mode = Control.FOCUS_NONE

	if cfc.get_internal_setting("exit_is_toggle_fullscreen"):
		get_node("%Exit").text = "Toggle Fullscreen"
	
	if cfc.get_internal_setting("hide_whats_new"):
		get_node("%LinkButton").visible = false
		
	init_button_signals(v_buttons)
	var single_player_menu = get_node("%SinglePlayerMenu")
	single_player_menu.connect("scenario_pressed", self, "_on_single_player_scenario")
	single_player_menu.connect("campaign_pressed", self, "_on_single_player_campaign")
	single_player_menu.connect("draft_pressed", self, "_on_single_player_draft")
	single_player_menu.connect("new_pressed", self, "_on_single_player_new")
	single_player_menu.connect("continue_pressed", self, "_on_single_player_continue")
	single_player_menu.connect("load_pressed", self, "_on_single_player_load")
	single_player_menu.connect("closed", self, "_on_single_player_menu_closed")
	# warning-ignore:return_value_discarded
	resize()
	_loading_text_prefix = "Loading Card Definitions - "
	set_info_text(_loading_text_prefix)
	main_title.text = "LOADING..."
	get_node("%VersionLabel").text = "v. " + CFConst.GAME_VERSION
		
	self.connect("one_download_completed", self, "_one_download_completed")
	self.connect("sets_download_completed", self, "_sets_download_completed")	
	cfc.connect("json_parse_error", self, "loading_error")
	fileDownloader.connect("file_downloaded", self, "_file_downloaded")	
	get_viewport().connect("size_changed", self, 'resize')	

	_load_status = LOAD_STATUS.NOT_STARTED
	if cfc.all_loaded:
		_load_status = LOAD_STATUS.COMPLETE
		_all_downloads_completed()	
		
	if gameData.menu_command:
		process_menu_command()
		
func process_menu_command():
	if !gameData.menu_command:
		return
	var page = 	gameData.menu_command.get("page", "")
	if ! page:
		return
	match page:
		"options":
			var subpage = 	gameData.menu_command.get("subpage", "")
			show_options(subpage)
	gameData.menu_command = {}		

func set_info_text(msg):
	v_folder_label.text = msg

#generic function to call for random checks 
func debug_stuff():
	#TestSuite.generate_missing_tests()
	pass	

func init_button_signals(node):
	if node.has_signal('pressed'):			
		node.connect('pressed', self, 'on_button_pressed', [node.name])
		node.connect('mouse_entered', node, 'grab_focus')		

	for child in node.get_children():
		init_button_signals(child)

func loading_error(msg):
	if !_loading_error:
		v_folder_label.text = "ERROR: " + msg
	main_title.text = "SCRIPT ERROR :("
	exit_button.text = "Clear Cache & Exit"
	_loading_error  = true
	#we force deactivate fanmade mods here
	cfc.set_setting('enable_fanmade_sets',false)

func network_error(msg, high_priority = true):
	
	#a high priority error is already displayed and we don't wan't to override that
	if _network_error and !high_priority:
		return
	v_folder_label.text = "NETWORK ERROR: " + msg
	_network_error = msg +"(" + _current_url + ")"
	#push_error(msg)

func display_folder_info():
	if _network_error:
		v_folder_label.add_color_override("font_color", Color8(255, 0,0))
		v_folder_label.text = "There was a network error while downloading game resources. Gameplay might be impacted.\n" +  _network_error
		return
	var stats = fileDownloader.get_stats()
	if "music.zip" in stats["file_name"] and stats["downloaded_percent"] < 100:	
		set_info_text("Downloading Music/Sfx")
		return		
	if cfc.game_settings.get("hide_folder_label", false):
		v_folder_label.text = " "
	else:	
		v_folder_label.text = "user folder:" + ProjectSettings.globalize_path("user://")

func _set_download_completed(result, response_code, headers, body):
	if result != HTTPRequest.RESULT_SUCCESS:
		network_error("Set couldn't be downloaded.")
	else:
		var content = body.get_string_from_utf8()

		var json_result:JSONParseResult = JSON.parse(content)
		if (json_result.error != OK):
			network_error("Set couldn't be downloaded.")
		else:
			var file = File.new()
			var filename = _current_destination
			var to_print = JSON.print(json_result.result, "\t")
			file.open(filename, File.WRITE)
			file.store_string(to_print)
			file.close()  		
	
	emit_signal("one_download_completed")

func download_database():	
	var database = cfc.game_settings.get("database", {})
	if typeof(database) != TYPE_DICTIONARY:
		var _error = 1
		#TODO error
		return
		
	for set in database.keys():
		yield(get_tree(), "idle_frame")	
		var url = database[set]
		var filename = "Sets/" + CFConst.CARD_SET_NAME_PREPEND  + set + ".json"		
		if WCUtils.file_exists(filename):
			continue
		if !url:
			continue
		if !http_request:
			http_request = HTTPRequest.new()
			add_child(http_request)	
			http_request.connect("request_completed", self, "_set_download_completed")

			
		# Perform the HTTP request. should return a json file
		self._current_destination = "user://" + filename
		self._current_url = url
		var error = http_request.request(url)
		if error != OK:
			network_error("An error occurred in the HTTP request.")
			continue
		yield(self, "one_download_completed")
	if http_request:
		remove_child(http_request)
		http_request.queue_free()
	emit_signal ("sets_download_completed")			



func _recursive_visible_buttons(node, value = true):
	if node.has_signal('pressed'):			
		node.visible = value	

	if node.name == "Multiplayer" and cfc.get_internal_setting("disable_multiplayer"):
		node.visible = false
	
	if node.name == "Tests" and !OS.has_feature("editor") and !OS.is_debug_build():
		node.visible = false

	for child in node.get_children():
		_recursive_visible_buttons(child, value)

func _hide_buttons():
	#activate the interface buttons after download is finished
	_recursive_visible_buttons(v_buttons, false)
	
func _show_buttons():
	#activate the interface buttons after download is finished
	_recursive_visible_buttons(v_buttons)

	cfc.default_button_focus(v_buttons)
	
func _all_downloads_completed():
	if (_loading_error):
		return
			
	_show_buttons()
	display_folder_info()

	main_title.text = "WARNEL CHAWPIOVS"
	main_title.visible = false

#	texture_rect.rect_size = Vector2(50,50)
#	texture_rect.rect_scale = Vector2(0.5,0.5)
#	texture_rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	texture_rect.visible = true
#	texture_rect.get_parent().rect_min_size = texture_rect.rect_size * texture_rect.rect_scale
#	texture_rect.get_parent().rect_size = texture_rect.rect_size * texture_rect.rect_scale
	cfc.all_loaded = true
	get_node("%VersionLabel").text = "v. " + CFConst.GAME_VERSION + " (" + str(cfc.count_unique_cards()) +" cards)"
	gameData.play_music("menu")
	check_for_new_release()

	#test suite requested from the command line (see TestShards.gd)
	var shards = cfc.get_test_shards()
	if shards.run_tests and !shards.autostart_done:
		shards.autostart_done = true
		#workers are started once the card database cache is up to date,
		#so they only read it
		shards.start_workers()
		call_deferred("_start_test_run", shards.filters)

	debug_stuff()	


func check_for_new_release():
	http_request = HTTPRequest.new()
	add_child(http_request)	
	http_request.connect("request_completed", self, "_version_check_completed")	
	var url = CFConst.VERSION_CHECK_URL
	var error = http_request.request(url)
	
	if error != OK:
		network_error("Couldn't check for latest release", false)
		return
		
	yield(get_tree(), "idle_frame")
	yield(self, "release_check_completed")
	remove_child(http_request)
	http_request.queue_free()	

func _version_check_completed(result, response_code, headers, body):
	var latest_release_data = {}
	if result != HTTPRequest.RESULT_SUCCESS:
		network_error("Couldn't check for version update", false)

	else:
		var content = body.get_string_from_utf8()

		var json_result:JSONParseResult = JSON.parse(content)
		if (json_result.error != OK):
			network_error("Couldn't check for version update", false)
		else:
			var json_data = json_result.result
			if typeof(json_data) == TYPE_ARRAY and json_data:
				latest_release_data = json_data[0]
			else:
				if typeof(json_data) == TYPE_DICTIONARY and json_data:
					var msg = json_data.get("message", "")
					if msg:
						#github error. we skip this error to not frighten the user
						emit_signal("release_check_completed")
						return	
				network_error("Couldn't check for version update", false)
	
	if latest_release_data:
		var version = latest_release_data.get("tag_name", "")
		var is_newer = cfc.v1_newer_than_v2(version, CFConst.GAME_VERSION)
		if is_newer:
			message_newer_version_available(version)

	emit_signal("release_check_completed")	

func message_newer_version_available(version):
	v_folder_label.bbcode_text = "[color=green]New Version " + version + " available. [/color][color=aqua][url=" + CFConst.GITHUB_URL + "]Download Page[/url][/color]"


func create_default_folders():
	var dir = Directory.new()
	for folder in ["Sets", "Sets_fanmade", "Decks", "Saves", "Music", "Sfx", "Gfx", "cache", "Mods"]:
		dir.make_dir_recursive("user://" + folder + "/")

func download_music():
	if WCUtils.file_exists("music.zip"):
		return ""
	
	var music_url = serverConfig.get_server_url(CFConst.SERVER_RESOURCES_URL) + "music.zip"	
	var urls = PoolStringArray([music_url])
	fileDownloader.start_download(urls)
	return music_url

func start_images_dl():
	#if cfc.get_setting("dl_cards_at_startup"):
	gameData.cardImageDownloader.load_pending_images()
	
	#we run this step here right after load_pending_images
	#because load_pending_images is a heavy, blocking call
	#we've had issues on Nintendo Switch where music.zip wouldn't download:
	#the http request would timeout because of load_pending_images blocking everything and delaying http sync
	var needs_music_download = download_music()	
	if needs_music_download:
		set_info_text("Downloading Music/Sfx")
	var dl_stats = gameData.cardImageDownloader.get_stats()
	var remaining = dl_stats["remaining"]
	if remaining:
		if needs_music_download:
			set_info_text("Downloading assets")
		else:
			set_info_text("Downloading images")
#		var dialog:AcceptDialog = AcceptDialog.new()
#		dialog.window_title = "Image Download"
#		dialog.set_text(str(remaining) + " card images will be downloaded in the background.\nYou can play while this happens.\nMake sure you have an internet connection enabled")
#		dialog.connect("modal_closed", self, "_all_downloads_completed")
#		dialog.get_close_button().connect("pressed", self, "_all_downloads_completed")
#		dialog.connect("confirmed", self, "_all_downloads_completed")
#		add_child(dialog)
#		dialog.popup_centered()			

	_all_downloads_completed()
	
func _sets_download_completed():
	#database download is complete, we load all sets then start the images
	set_info_text("Loading/caching card objects. This can take a while...")
	yield(get_tree(), "idle_frame")
	load_cards_database()

func load_cards_database():
	cfc.load_cards_database()
	if cfc.scripts_loading:
		yield(cfc,"scripts_loaded")

	if (_loading_error):
		return	
	set_info_text("Checking for missing images/assets...")	
	yield(get_tree(), "idle_frame")	
	start_images_dl()

func _process(delta):
	get_node("%FullscreenCheck").pressed = OS.window_fullscreen
	
	var dl_info = get_node("%DownloadInfo")
	var dl_stats = gameData.cardImageDownloader.get_stats()
	if dl_stats.get("high_priority_error_msg"):
		dl_info.visible = true
		dl_info.text = dl_stats.get("high_priority_error_msg")	
	elif dl_stats["remaining"] > 0:
		dl_info.visible = true
		dl_info.text = "image downloads: " + str(dl_stats["remaining"]) +\
		 " remaining. (OK: " + str(dl_stats["downloaded_ok"]) + ", ERR: " +\
		  str(dl_stats["download_errors"]) + ") - " + dl_stats["current_url"]
	elif dl_stats["local_convert_remaining"] > 0:
		dl_info.visible = true
		dl_info.text = "local image conversion: " + str(dl_stats["local_convert_remaining"]) +\
		 " remaining. (OK: " + str(dl_stats["local_converted_ok"]) + ", ERR: " +\
		  str(dl_stats["local_converted_error"]) + ") - " + dl_stats["current_local_path"]	
	else:
		dl_info.visible = false
		dl_info.text = ""
		
	if (_loading_error):
		return
	
	if _load_status == LOAD_STATUS.NOT_STARTED:	
		_load_status = LOAD_STATUS.IN_PROGRESS
		if cfc.game_settings.get("load_cards_online", true):
			download_database()
		else:
			_load_status = LOAD_STATUS.COMPLETE
			_all_downloads_completed()

	if cfc._cards_loaded <  cfc._total_cards :
		#warning-ignore:INTEGER_DIVISION
		var percent_loaded:int = (100*cfc._cards_loaded) / cfc._total_cards
		set_info_text(_loading_text_prefix +  str(percent_loaded) + "%")
	
	if 	_next_scene_counter:
		_next_scene_counter-=1
		if !_next_scene_counter:
			var new_scene = _next_scene
			_next_scene = ""
			get_tree().call_deferred("change_scene", new_scene)	
	
func _one_download_completed():
	if (_loading_error):
		return
			
	set_info_text(_loading_text_prefix +  str(_current_percent) + "% - " + _current_url)

func on_button_pressed(_button_name : String) -> void:
	match _button_name:
		"SinglePlayer":
			_on_single_player()
		"Multiplayer":		
			get_tree().change_scene(CFConst.PATH_CUSTOM + 'menus/MultiplayerMenu1.tscn')
		"DeckBuilder":		
			get_tree().change_scene(CFConst.PATH_CUSTOM + 'deckbuilder/DeckManagement.tscn')
		"Credits":
			get_tree().change_scene(CFConst.PATH_CUSTOM + 'menus/Credits.tscn')
		"Options":
			show_options()

		"Exit":
			if cfc.get_internal_setting("exit_is_toggle_fullscreen"):
				cfc.set_fullscreen(!OS.is_window_fullscreen())
			else:
				if _loading_error:
					cfc.clear_cards_cache()				
				exit()

#
# SINGLE PLAYER: a popup in front of the menu (SinglePlayerMenu.tscn):
# SCENARIO, CAMPAIGN, DRAFT. SCENARIO and CAMPAIGN open their own page (NEW,
# CONTINUE when the current save exists, LOAD when other saves can be
# loaded), skipped for NEW when it would offer nothing else
#

const SaveLoadScreenScene = preload("res://src/wc/menus/saves/SaveLoadScreen.tscn")
const SaveLoadScreenScript = preload("res://src/wc/menus/saves/SaveLoadScreen.gd")

var _menu_focus_modes := {}
var _save_screen = null

func _on_single_player():
	#the menu behind does not take the focus while the popup is open
	if !_menu_focus_modes:
		_menu_focus_modes = cfc.disable_focus_mode(v_buttons)
	#single player: adventure mode applies (gameData starts as multiplayer)
	gameData.init_1player()
	get_node("%SinglePlayerMenu").open_root()

#leaving the popup for another screen (or the menu): the menu's focus back
func _leave_single_player_menu():
	cfc.enable_focus_mode(_menu_focus_modes)
	_menu_focus_modes = {}

func _on_single_player_menu_closed():
	_leave_single_player_menu()
	get_node("%SinglePlayer").grab_focus()

func _on_single_player_scenario():
	var meta = gameData.saves.get_current_meta(1)
	var can_load = !_loadable_saves(SaveLoadScreenScript.KIND_SCENARIO).empty()
	if !meta and !can_load:
		_on_single_player_new("scenario")
		return
	get_node("%SinglePlayerMenu").open_kind("scenario", meta if meta else {}, gameData.saves.current_thumbnail_path(1), "", can_load)

func _on_single_player_campaign():
	var campaign_summary = _campaign_summary()
	var can_load = !_loadable_saves(SaveLoadScreenScript.KIND_CAMPAIGN).empty()
	if !campaign_summary and !can_load:
		_on_single_player_new("campaign")
		return
	#the campaign's game in progress, else the campaign itself
	var campaign_meta = {}
	var campaign_thumbnail = ""
	if campaign_summary:
		campaign_meta = gameData.saves.get_current_meta(1, true)
		campaign_thumbnail = gameData.saves.current_thumbnail_path(1, true)
		if campaign_meta:
			campaign_meta["name"] = gameData.campaign.get_title()
		else:
			campaign_meta = gameData.campaign.get_save_meta()
			campaign_thumbnail = CampaignStateScript.thumbnail_path_for(1)
	get_node("%SinglePlayerMenu").open_kind("campaign", campaign_meta, campaign_thumbnail, campaign_summary, can_load)

func _on_single_player_draft():
	_leave_single_player_menu()
	#no hero given: the Drafter asks for one
	gameData.menu_command = {}
	#a single player draft (adventure mode's unlocked heroes)
	gameData.init_1player()
	# warning-ignore:return_value_discarded
	next_scene(CFConst.PATH_CUSTOM + 'deckbuilder/Drafter.tscn')

#the 1-player campaign saved, for the campaign page: "The Rise of Red
#Skull - next: Absorbing Man", "" if none
func _campaign_summary() -> String:
	var state = CampaignStateScript.load_for(1)
	if !state:
		return ""
	gameData.campaign = state
	if state.is_over():
		return state.get_name() + " - " + ("won" if state.phase == CampaignStateScript.PHASE_WON else "lost")
	var node_name = CampaignDataScript.get_node_name(state.campaign_id, state.current_node)
	#a game of the campaign in progress
	var game_meta = gameData.saves.get_current_meta(1, true)
	if game_meta:
		return state.get_name() + " - " + node_name + ", round " + str(game_meta.get("round", 1))
	return state.get_name() + " - next: " + node_name

func _on_single_player_new(kind: String):
	_leave_single_player_menu()
	if kind == "campaign":
		#the list of campaigns
		gameData.campaign = null
		# warning-ignore:return_value_discarded
		next_scene(CFConst.PATH_CUSTOM + 'campaign/CampaignChooser.tscn')
		return
	# warning-ignore:return_value_discarded
	next_scene(CFConst.PATH_CUSTOM + 'lobby/TeamSelection.tscn')

func _on_single_player_continue(kind: String):
	_leave_single_player_menu()
	if kind == "campaign":
		_continue_campaign()
	else:
		_continue_single_player()

#the campaign's game in progress, where it was left, or the campaign screen
func _continue_campaign():
	gameData.init_1player()
	if gameData.saves.has_current_game(1, true):
		if gameData.continue_game(gameData.saves.get_current_game(1, true)):
			return
		set_info_text("Could not continue the campaign's game")
	# warning-ignore:return_value_discarded
	next_scene(CFConst.PATH_CUSTOM + 'campaign/CampaignMenu.tscn')

#the 1-player current game (SaveManager), where it was left
func _continue_single_player():
	gameData.init_1player()
	if !gameData.continue_game(gameData.saves.get_current_game(1)):
		set_info_text("Could not continue the last game")

#
# LOAD: the saves of single scenarios (SaveLoadScreen.tscn, as in the
# options menu), loaded as CONTINUE does
#

#the saves the single player scenario / campaign page can load: 1 player,
#single scenarios (not a campaign's game) or campaigns (with their campaign)
func _loadable_saves(kind: String) -> Array:
	return SaveLoadScreenScript.filter_saves(gameData.saves.list_saves(), 1, kind)

#the page LOAD was opened from: back there when nothing is loaded
var _load_kind := ""

func _on_single_player_load(kind: String):
	#a single player game (gameData starts as multiplayer until told)
	gameData.init_1player()
	_load_kind = kind
	if !is_instance_valid(_save_screen):
		_save_screen = SaveLoadScreenScene.instance()
		add_child(_save_screen)
		_save_screen.connect("closed", self, "_on_save_screen_closed")
	_save_screen.from_main_menu = true
	_save_screen.only_players = 1
	_save_screen.saves_kind = SaveLoadScreenScript.KIND_CAMPAIGN if kind == "campaign" else SaveLoadScreenScript.KIND_SCENARIO
	_save_screen.open(SaveLoadScreenScript.MODE.LOAD)

#back from LOAD without loading: the page it was opened from
func _on_save_screen_closed(loaded):
	if loaded:
		_leave_single_player_menu()
		return
	if _load_kind == "campaign":
		_on_single_player_campaign()
	else:
		_on_single_player_scenario()

func show_options(subpage = ""):
	$OptionsMenu.show_me($CenterContainer, subpage)

func exit():
	get_tree().quit()

func next_scene(scene_path):
	get_node("%LoadingPanel").visible = true
	_next_scene_counter = 2
	_next_scene = scene_path

func resize():
#	var stretch_mode = cfc.get_screen_stretch_mode()
#	if stretch_mode != SceneTree.STRETCH_MODE_VIEWPORT:
#		return	
	var target_size = get_viewport().size / cfc.screen_scale
	if target_size.x > CFConst.LARGE_SCREEN_WIDTH:
		#loading a higher res title screen
		texture_rect.texture = load("res://assets/icons/title.png")
		texture_rect.rect_min_size = Vector2(1616, 604)
		texture_rect.rect_size = texture_rect.rect_min_size


	v_folder_label.rect_min_size.x = target_size.x - 450
	self.margin_right = target_size.x
	self.margin_bottom = target_size.y
	self.rect_size = target_size
	$CenterContainer.rect_size = target_size
	$CenterContainer/LoadingPanel/ColorRect.rect_min_size = target_size
#	$CenterContainer/LoadingPanel/Panel.rect_min_size = target_size
	$CenterContainer/LoadingPanel/ColorRect.rect_size = target_size
#	$CenterContainer/LoadingPanel/Panel.rect_size = target_size	
	$CenterContainer/LoadingPanel.rect_min_size = target_size
	$CenterContainer/LoadingPanel.rect_size = target_size

func _file_downloaded(url, filename):
	if "music.zip" in url:
		set_info_text("Music/Sfx Downloaded")
	else:
		display_folder_info()

func _on_FolderLabel_meta_clicked(meta):
	# `meta` is of Variant type, so convert it to a String to avoid script errors at run-time.
	OS.shell_open(str(meta))


func _on_FullscreenCheck_toggled(button_pressed):
	cfc.set_fullscreen(button_pressed)


func _on_LinkButton_pressed():
	OS.shell_open("https://wololo.net/warnel-chawpiovs-changelog/")


func _on_OptionButton_item_selected(index):
	var new_locale = get_node("%LangButton").get_item_text(index).to_lower()
	cfc.change_locale(new_locale)


#if test list exists, runs the test suite single threaded for more visual control,
#otherwise
#runs the sanity test suite in parallel instances (see TestShards.gd)
func _on_Tests_pressed():
	var test_filters = ["sanity"]
	var file:File = File.new()
	if file.file_exists("res://Test/_tests.txt"):
		_start_test_run(test_filters, false)
	else:	
		var shards = cfc.get_test_shards()
		shards.setup_parallel_run(9, test_filters) #shards.default_instance_count(), test_filters)
		shards.start_workers()
		_start_test_run(test_filters)

func _start_test_run(test_filters:Array, parallelized = true):
	if parallelized:
		#parallel run: each instance takes a quarter of the screen
		cfc.get_test_shards().apply_window_layout()
	gameData.init_1player()
	var hd = HeroDeckData.new()
	hd.set_hero_id("01001a")
	hd.load_deck_data_from_local_id(5)
	gameData.set_team_data({1: hd})

	var launch_data = {
		"scheme_id" : "01097a", 
		"modular_encounters":["bomb_scare"],
		"expert_mode": false,
		"scenario_options": { "testsuite" : test_filters},
	}	
	
	gameData.set_scenario_data(launch_data)
	get_tree().change_scene(CFConst.PATH_CUSTOM + 'menus/GetReady.tscn')
	self.queue_free()
