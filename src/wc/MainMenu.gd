# warning-ignore-all:UNUSED_ARGUMENT
# warning-ignore-all:RETURN_VALUE_DISCARDED

extends Panel

# The time it takes to switch from one menu tab to another
const menu_switch_time = 0.35

const CampaignStateScript = preload("res://src/wc/campaign/CampaignState.gd")
const CampaignDataScript = preload("res://src/wc/campaign/CampaignData.gd")
#text buttons' backgrounds: halftone dots (MENU_SETTINGS buttons "halftone")
const HALFTONE_BG_SHADER = preload("res://src/wc/shaders/halftone_bg.gdshader")

#
# LAYOUT: the menu is drawn on a canvas the size of the background image
# (main_menu.png): every position and scale below is in that image's pixels.
# The canvas is then scaled to the screen ("scale_mode")
# Images are in MENU_DIR. Background layers: a player's own in
# user://assets/menu/ comes first. Other images are localized
# (WCUtils.get_localized_path: an example_fr.png next to example.png is
# used in French)
#
const MENU_DIR = "res://assets/menu/"
const MENU_SETTINGS = {
	"design_size": Vector2(1920, 1080),
	#"fit": the whole image is shown, with bars on the sides when the
	#screen's ratio differs. "cover": it fills the screen, cropped
	"scale_mode": "fit",
	"font": "res://fonts/Chunk Five Print.otf",
	#when "font" is missing
	"fallback_font": "res://themes/darktheme/fonts/Bangers/Bangers-Regular.ttf",

	#from bottom to top. "animation" (optional):
	# - "random_fade": fades in and out forever, with random alphas, durations
	#   and pauses within the ranges given (each layer on its own)
	# - "pulse": fades between alpha_min and alpha_max forever, "duration" each way
	# - "fade_in": from transparent to alpha_max once, after "delay"
	#"position": the image's top left corner, "scale": its size.
	#"frames": the image is a spritesheet of "columns" x "rows" frames, played
	#at "fps" frames per second; "mode": "loop" (1 2 3 4 1 2...) or
	#"ping_pong" (1 2 3 4 3 2 1...). With "pause_min"/"pause_max" (seconds),
	#it rests on its first frame for a random time, plays its animation a
	#random number of times ("cycles_min"/"cycles_max"), and rests again
	"layers": [
		{"name": "Background", "image": "main_menu.png"},
		{"name": "Character", "image": "character.png", "position": Vector2(1495, 270), "scale": 0.5,
			"frames": {"columns": 4, "rows": 2, "fps": 6, "mode": "ping_pong",
				"pause_min": 4.0, "pause_max": 32.0, "cycles_min": 3, "cycles_max": 6}},
		{"name": "LightsGlow1", "image": "main_menu_lights_glow1.png",
			"animation": {"type": "random_fade", "alpha_min": 0.1, "alpha_max": 3.0,
				"duration_min": 0.6, "duration_max": 2.0, "pause_min": 0.0, "pause_max": 1.5}},
		{"name": "LightsGlow2", "image": "main_menu_lights_glow2.png",
			"animation": {"type": "random_fade", "alpha_min": 0.1, "alpha_max": 2.0,
				"duration_min": 0.6, "duration_max": 2.0, "pause_min": 0.0, "pause_max": 1.5}},
		{"name": "Title", "image": "main_menu_title.png"},
	],

	#clicking the character: a thought bubble above its head. Shown on the
	#first click, then every "every_min" to "every_max" clicks. "tail_tip":
	#where the bubble image's tail ends (its pixels), placed at "anchor" (the
	#character's head). "text_rect": where the text goes in the bubble image;
	#the font shrinks (down to "font_size_min") until the text fits
	"think_bubble": {"layer": "Character", "image": "think.png", "scale": 1.0,
		"anchor": Vector2(1500, 272), "tail_tip": Vector2(232, 148),
		"text_rect": Rect2(30, 28, 180, 88),
		"font": "res://fonts/yew/YEWBB___.ttf", "font_size": 26, "font_size_min": 14,
		"color": Color(0, 0, 0),
		"duration": 3.0, "fade": 0.25, "every_min": 2, "every_max": 4,
		"texts": [
			"With great power...",
			"I must protect the city",
			"Just play the game already!",
			"Stop bothering me",
			"I swear, if you touch me again...",
			"The city is in danger",
			"I had a terrible childhood",
			"I can do this all night",
			"Hello darkness my old friend",
			"Look behind you, a 3 Headed Monkey!",
			"Crime never sleeps",
			"Fear is the mind killer",
			"You're a wizard, Harry!",
			"I am the law",
			"Did I forget to turn the oven off?"
		]},

	#image buttons, by the name on_button_pressed() knows. "center": where the
	#image's center goes, "rotation": degrees, clockwise.
	#"text": shown instead when the image is missing
	#"text_rect": the button is a text button: "image" is its background and
	#"text" (a translation key) is written in Bangers inside text_rect (in the
	#image's pixels, it may go past the image: a line is taller than the
	#letters), centered, as big as fits (see "text_buttons"), turned
	#by "text_rotation" (degrees, clockwise). "text_lines": how many lines the
	#text may wrap on (1). "text_color", "text_hover_color",
	#"text_outline_size", "text_font_size" replace the "text_buttons" ones
	#"hover_modulate": the button's image (not its text) is tinted with this
	#color when hovered or focused
	#"click_area": where the mouse hovers and clicks the button. "image" (the
	#default): its visible pixels only (overlapping images don't steal each
	#other's clicks). "rect": the whole image, transparent parts included. A
	#number: the visible pixels grown by that many pixels
	"buttons": {
		"SinglePlayer": {"image": "single_bg.png", "center": Vector2(930, 680), "scale": Vector2(1.1, 1.1), "text": "BTN_SINGLE_PLAYER",
			"text_rect": Rect2(100, 30, 500, 110),
			"halftone": {"from": Vector2(0.55, 0.4), "to": Vector2(0.95, 0.9), "cell": 12.0, "max_radius": 0.32}},

		"Multiplayer": {"image": "multi_bg.png", "center": Vector2(999, 860), "scale": Vector2(1.1, 1.1), "text": "BTN_MULTIPLAYER",
			"text_rect": Rect2(65, 25, 480, 100),
			"halftone": {"from": Vector2(0.45, 0.4), "to": Vector2(0.05, 0.9), "cell": 12.0, "max_radius": 0.32}},
		"DeckBuilder": {"image": "deck_editor_bg.png", "center": Vector2(1570, 574), "scale": Vector2(0.72, 0.72), "text": "BTN_DECK_EDITOR",
			"text_rect": Rect2(60, 90, 320, 215), "text_rotation": -20.0, "text_lines": 2, "text_font_size": 80,
			"halftone": {"from": Vector2(0.45, 0.45), "to": Vector2(0.55, 1.0), "cell": 16.0, "max_radius": 0.35}},
		"Options": {"image": "options.png", "center": Vector2(199, 1017), "scale": Vector2(0.85, 0.85), "text": "BTN_OPTIONS"},
		"Exit": {"image": "exit_bg.png", "center": Vector2(1772, 994), "scale": Vector2(0.55, 0.55), "rotation": -23.2, "text": "BTN_EXIT",
			"click_area": "rect", "text_rect": Rect2(30, -25, 245, 135),
			"text_color": Color(0.93, 0.92, 0.88), "text_outline_size": 3,
			"hover_modulate": Color(0.75, 0.06, 0.13)},
		"Credits": {"image": "credits.png", "center": Vector2(160, 150), "scale": Vector2(0.9, 0.9), "text": "BTN_CREDITS"},		

	},
	#keyboard / gamepad: where each direction goes from each control (image
	#buttons by name, the others by their unique name in MainMenu.tscn). A
	#hidden or disabled neighbour is skipped: Godot carries on with that
	#neighbour's own neighbour in the same direction. A direction not given
	#stays put. "focus_order": Tab / Shift+Tab
	"focus": {
		"Credits": {"down": "Tests", "right": "SinglePlayer"},		
		"SinglePlayer": {"down": "Multiplayer", "right": "DeckBuilder", "left": "LangButton", "up": "LinkButton"},
		"Multiplayer": {"up": "SinglePlayer", "down": "Options", "right": "Exit", "left": "FullscreenCheck"},
		"DeckBuilder": {"left": "SinglePlayer", "down": "Exit", "up": "LinkButton"},
		"Exit": {"up": "DeckBuilder", "left": "Multiplayer"},
		"Options": {"up": "FullscreenCheck", "right": "Multiplayer"},
		"FullscreenCheck": {"up": "LangButton", "down": "Options", "right": "Multiplayer"},
		"LangButton": {"up": "Tests", "down": "FullscreenCheck", "right": "SinglePlayer"},
		"Tests": {"down": "LangButton", "right": "SinglePlayer", "up": "Credits"},
		"LinkButton": {"down": "DeckBuilder", "left": "SinglePlayer"},
	},
	"focus_order": ["SinglePlayer", "Multiplayer", "DeckBuilder", "Exit", "Options",
		"FullscreenCheck", "LangButton", "Tests", "Credits", "LinkButton"],

	#text buttons ("text_rect" in "buttons"): font, largest and smallest size
	#(the text shrinks until it fits its text_rect), colors (hover: under the
	#mouse or the gamepad's focus), outline
	"text_buttons": {"font": "res://themes/darktheme/fonts/Bangers/Bangers-Regular.ttf",
		"halftone_color": Color(0.55, 0.55, 0.58), "halftone_hover_color": Color(0.75, 0.06, 0.13),
		"font_size": 120, "font_size_min": 24, "color": Color(0.02, 0.02, 0.03),
		"hover_color": Color(0.75, 0.06, 0.13), "outline_size": 0, "outline_color": Color(0.02, 0.02, 0.03)},

	#an image button under the mouse (or the gamepad's focus) zooms
	"hover_scale": 1.15,
	"hover_duration": 0.12,
	#text under a button when its image doesn't say it all ("toggle full screen")
	"caption_font_size": 32,
	"caption_color": Color(1, 1, 1),

	#top left: "position" is where the text's left side and vertical center go
	"top_left_text": {"text": "LBL_MENU_PRESENTS", "position": Vector2(30, 71),
		"font_size": 40, "color": Color("edebe0")},

	#top right: version, number of cards, what's new
	"version_box": {"image": "version.png", "center": Vector2(1716, 118), "scale": 0.9,
		"color": Color("2E2E30"), "version_font_size": 50, "small_font_size": 22, "separation": 8},

	#bottom left, above the Options button: one stripe per option, growing
	#upwards from "bottom" (the bottom of the lowest stripe). Each stripe's
	#right end is "padding_right" past its option, the rest goes off the left
	#"element_scale": the options (and their icons) are drawn this much bigger.
	#"stripe_scale": the stripe image's smallest scale. All stripes share one
	#scale (keeping their ratio), big enough for each option to fit in the top
	#"stripe_content" of the stripe (the part above its bottom band) with
	#"padding_vertical" above and below; the option is centered there
	"options_stack": {"stripe": "stripe.png", "stripe_scale": 0.45, "bottom": 953, "separation": 20,
		"margin_left": 25, "padding_right": 65, "element_scale": 1.0, "color": Color(1, 1, 1),
		"stripe_content": 0.85, "padding_vertical": -4},
}

onready var menu_canvas := get_node("%MenuCanvas")
onready var v_buttons := get_node("%Buttons")
onready var options_stack := get_node("%OptionsStack")
onready var v_folder_label := get_node("%FolderLabel")
onready var main_title :=  get_node("%MainTitle")
var exit_button: BaseButton = null
var deckbuild_button: BaseButton = null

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

	
	#no language chosen yet (first launch): use English.
	var user_locale = cfc.get_setting("lang").to_lower()
	var options:OptionButton = get_node("%LangButton")
	var available = []
	for i in options.get_item_count():
		available.append(options.get_item_text(i).to_lower())
	if !user_locale:
		user_locale = "en"
	for i in available.size():
		if available[i] == user_locale:
			options.select(i)
	TranslationServer.set_locale(user_locale)
	if user_locale != "en":
		cfc.load_card_translations()		
	#after the language is set: localized images (example_fr.png)
	_build_menu()
		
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
		deckbuild_button.modulate.a = 0.5
		_set_button_caption(deckbuild_button, "BTN_DECK_EDITOR_NO_GAMEPAD")
		deckbuild_button.focus_mode = Control.FOCUS_NONE

	if cfc.get_internal_setting("exit_is_toggle_fullscreen"):
		_set_button_caption(exit_button, "BTN_TOGGLE_FULLSCREEN")
	#the debug test run: from the editor or a debug build
	get_node("%Tests").visible = OS.has_feature("editor") or OS.is_debug_build()
	_layout_options_stack()
	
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
	_loading_text_prefix = tr("LBL_LOADING_CARD_DEFINITIONS")
	set_info_text(_loading_text_prefix)
	main_title.text = "TITLE_LOADING"
	get_node("%VersionLabel").text = "#" + display_version()
	get_node("%CardsLabel").text = ""
		
	self.connect("one_download_completed", self, "_one_download_completed")
	self.connect("sets_download_completed", self, "_sets_download_completed")	
	cfc.connect("json_parse_error", self, "loading_error")
	fileDownloader.connect("file_downloaded", self, "_file_downloaded")	
	get_viewport().connect("size_changed", self, 'resize')	
	cfc.connect("locale_changed", self, "_on_locale_changed")

	_load_status = LOAD_STATUS.NOT_STARTED
	if cfc.all_loaded:
		_load_status = LOAD_STATUS.COMPLETE
		_all_downloads_completed()	
		
	if gameData.menu_command:
		process_menu_command()

func display_version():
	var ver = CFConst.GAME_VERSION
	var array_ver = ver.split(".")
	return array_ver[1]
		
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

#
# MENU LAYOUT (MENU_SETTINGS)
#

var _rng := RandomNumberGenerator.new()
var _fonts := {}

func _build_menu():
	_rng.randomize()
	_build_layers()
	_build_think_bubble()
	_build_buttons()
	_style_top_left_text()
	_style_version_box()
	_style_options_stack()
	_set_focus_neighbours()

func _menu_image(file_name: String) -> Texture:
	return WCUtils.load_localized_texture(MENU_DIR + file_name)

#background layers: the player's own (user://assets/menu/) first, not localized
func _layer_image(file_name: String) -> Texture:
	return WCUtils.load_texture_with_user_override(MENU_DIR.replace("res://", "") + file_name)

#the menu font at that size (cached), the fallback font when it's missing.
#font_path: another font than MENU_SETTINGS "font". outline_size: a black outline
func _menu_font(size: int, font_path: String = "", outline_size: int = 0) -> DynamicFont:
	var path = font_path if font_path else MENU_SETTINGS["font"]
	var key = [size, path, outline_size]
	if _fonts.has(key):
		return _fonts[key]
	if !ResourceLoader.exists(path):
		path = MENU_SETTINGS["fallback_font"]
	var font = DynamicFont.new()
	font.font_data = load(path)
	font.size = size
	if outline_size > 0:
		font.outline_size = outline_size
		font.outline_color = MENU_SETTINGS["text_buttons"]["outline_color"]
	#the canvas is scaled down: smoother text
	font.use_filter = true
	font.use_mipmaps = true
	_fonts[key] = font
	return font

func _build_layers():
	var layers = get_node("%Layers")
	for settings in MENU_SETTINGS["layers"]:
		var layer = TextureRect.new()
		layer.name = settings["name"]
		layer.mouse_filter = Control.MOUSE_FILTER_IGNORE
		layer.set_meta("image", settings["image"])
		layer.texture = _layer_image(settings["image"])
		layer.rect_position = settings.get("position", Vector2(0, 0))
		var scale = settings.get("scale", 1.0)
		layer.rect_scale = scale if scale is Vector2 else Vector2(scale, scale)
		layers.add_child(layer)
		if settings.has("frames") and layer.texture:
			_animate_frames(layer, settings["frames"])
		_animate_layer(layer, settings.get("animation", {}))

#THOUGHT BUBBLE: clicking the character

var _think_bubble: TextureRect = null
var _think_label: Label = null
var _think_tween: SceneTreeTween = null
#clicks since the bubble last showed, and how many it takes to show it
#again (the first click always does)
var _think_clicks := 0
var _think_next := 1
var _think_last_text := ""

func _build_think_bubble():
	var settings = MENU_SETTINGS["think_bubble"]
	var character: Control = get_node("%Layers").get_node_or_null(settings["layer"])
	var texture = _menu_image(settings["image"])
	if !character or !texture:
		return
	#the character can be clicked
	character.mouse_filter = Control.MOUSE_FILTER_STOP
	character.connect("gui_input", self, "_on_character_gui_input")

	_think_bubble = TextureRect.new()
	_think_bubble.name = "ThinkBubble"
	_think_bubble.texture = texture
	_think_bubble.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_think_bubble.rect_scale = Vector2(settings["scale"], settings["scale"])
	_think_bubble.rect_position = settings["anchor"] - settings["tail_tip"] * settings["scale"]
	_think_bubble.modulate.a = 0.0
	_think_bubble.visible = false
	#above every layer, under the buttons
	get_node("%Layers").add_child(_think_bubble)

	_think_label = Label.new()
	_think_label.autowrap = true
	_think_label.align = Label.ALIGN_CENTER
	_think_label.valign = Label.VALIGN_CENTER
	_think_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_think_label.rect_position = settings["text_rect"].position
	_think_label.rect_size = settings["text_rect"].size
	_think_label.add_color_override("font_color", settings["color"])
	_think_bubble.add_child(_think_label)

func _on_character_gui_input(event: InputEvent):
	if not (event is InputEventMouseButton and event.pressed and event.button_index == BUTTON_LEFT):
		return
	_think_clicks += 1
	if _think_clicks < _think_next:
		return
	var settings = MENU_SETTINGS["think_bubble"]
	_think_clicks = 0
	_think_next = _rng.randi_range(settings["every_min"], settings["every_max"])
	_show_thought(_pick_thought())

#a random text, not the last one shown
func _pick_thought() -> String:
	var texts: Array = MENU_SETTINGS["think_bubble"]["texts"]
	var candidates = []
	for text in texts:
		if text != _think_last_text:
			candidates.append(text)
	if candidates.empty():
		candidates = texts
	_think_last_text = candidates[_rng.randi_range(0, candidates.size() - 1)]
	return _think_last_text

func _show_thought(text: String):
	if !_think_bubble:
		return
	var settings = MENU_SETTINGS["think_bubble"]
	_think_label.text = text
	_fit_thought_text(settings)
	if _think_tween and _think_tween.is_valid():
		_think_tween.kill()
	_think_bubble.visible = true
	_think_tween = _think_bubble.create_tween()
	_think_tween.tween_property(_think_bubble, "modulate:a", 1.0, settings["fade"])
	_think_tween.tween_interval(settings["duration"])
	_think_tween.tween_property(_think_bubble, "modulate:a", 0.0, settings["fade"])
	_think_tween.tween_callback(_think_bubble, "hide")

#the largest font size (font_size down to font_size_min) whose lines fit
#in the text area
func _fit_thought_text(settings: Dictionary):
	var path = settings["font"] if ResourceLoader.exists(settings["font"]) else MENU_SETTINGS["fallback_font"]
	var size = settings["font_size"]
	while true:
		var font = DynamicFont.new()
		font.font_data = load(path)
		font.size = size
		font.use_filter = true
		_think_label.add_font_override("font", font)
		var height = _think_label.get_line_count() * (font.get_height() + _think_label.get_constant("line_spacing"))
		if height <= settings["text_rect"].size.y or size <= settings["font_size_min"]:
			return
		size -= 2

#a spritesheet layer: shows one frame at a time (an AtlasTexture on the
#sheet), the next one every 1/fps seconds
func _animate_frames(layer: TextureRect, frames: Dictionary):
	var sheet: Texture = layer.texture
	var columns = int(frames.get("columns", 1))
	var rows = int(frames.get("rows", 1))
	var frame_size = Vector2(sheet.get_width() / columns, sheet.get_height() / rows)
	var atlas = AtlasTexture.new()
	atlas.atlas = sheet
	atlas.region = Rect2(Vector2(0, 0), frame_size)
	layer.texture = atlas
	var count = columns * rows
	#the order frames are shown in
	var sequence = range(count)
	if frames.get("mode", "loop") == "ping_pong" and count > 2:
		sequence += range(count - 2, 0, -1)
	layer.set_meta("frame_sequence", sequence)
	layer.set_meta("frame_columns", columns)
	layer.set_meta("frame_step", 0)
	layer.set_meta("frames", frames)
	var timer = Timer.new()
	timer.name = "FrameTimer"
	timer.wait_time = 1.0 / max(0.1, float(frames.get("fps", 6)))
	timer.connect("timeout", self, "_next_frame", [layer])
	layer.add_child(timer)
	if frames.has("pause_max"):
		#rests, then plays now and then
		var pause = Timer.new()
		pause.name = "PauseTimer"
		pause.one_shot = true
		pause.connect("timeout", self, "_play_frames", [layer])
		layer.add_child(pause)
		_rest_frames(layer)
	else:
		layer.set_meta("cycles_left", -1)
		timer.start()

#on the first frame for a random time, then _play_frames
func _rest_frames(layer: TextureRect):
	var frames = layer.get_meta("frames")
	layer.get_node("FrameTimer").stop()
	var pause: Timer = layer.get_node("PauseTimer")
	pause.wait_time = max(0.05, _rng.randf_range(frames.get("pause_min", 0.0), frames.get("pause_max", 1.0)))
	pause.start()

#plays the animation a random number of times
func _play_frames(layer: TextureRect):
	var frames = layer.get_meta("frames")
	layer.set_meta("cycles_left", _rng.randi_range(int(frames.get("cycles_min", 1)), int(frames.get("cycles_max", 1))))
	layer.get_node("FrameTimer").start()

func _next_frame(layer: TextureRect):
	var sequence: Array = layer.get_meta("frame_sequence")
	var step = (layer.get_meta("frame_step") + 1) % sequence.size()
	layer.set_meta("frame_step", step)
	var frame = sequence[step]
	var columns = layer.get_meta("frame_columns")
	var atlas: AtlasTexture = layer.texture
	var frame_size = atlas.region.size
	atlas.region = Rect2(Vector2(frame % columns, frame / columns) * frame_size, frame_size)
	#back on the first frame: one cycle played
	if step == 0 and layer.get_meta("cycles_left") > 0:
		var cycles_left = layer.get_meta("cycles_left") - 1
		layer.set_meta("cycles_left", cycles_left)
		if cycles_left == 0:
			_rest_frames(layer)

func _animate_layer(layer: CanvasItem, animation: Dictionary):
	match animation.get("type", ""):
		"random_fade":
			#each layer starts at a random point, so they are not in sync
			layer.modulate.a = _rng.randf_range(animation.get("alpha_min", 0.0), animation.get("alpha_max", 1.0))
			_random_fade_step(layer, animation)
		"pulse":
			var alpha_min = animation.get("alpha_min", 0.0)
			var alpha_max = animation.get("alpha_max", 1.0)
			var duration = animation.get("duration", 1.0)
			layer.modulate.a = alpha_max
			var tween = layer.create_tween().set_loops().set_trans(Tween.TRANS_SINE)
			tween.tween_property(layer, "modulate:a", alpha_min, duration)
			tween.tween_property(layer, "modulate:a", alpha_max, duration)
		"fade_in":
			layer.modulate.a = 0.0
			var tween = layer.create_tween().set_trans(Tween.TRANS_SINE)
			tween.tween_interval(animation.get("delay", 0.0))
			tween.tween_property(layer, "modulate:a", animation.get("alpha_max", 1.0), animation.get("duration", 1.0))

#random_fade: from the current alpha to a random one on the other side of
#the range's middle (a fade in after a fade out), after a random pause
func _random_fade_step(layer: CanvasItem, animation: Dictionary):
	if !is_instance_valid(layer):
		return
	var alpha_min = animation.get("alpha_min", 0.0)
	var alpha_max = animation.get("alpha_max", 1.0)
	var middle = (alpha_min + alpha_max) / 2.0
	var target = _rng.randf_range(alpha_min, middle) if layer.modulate.a > middle else _rng.randf_range(middle, alpha_max)
	var tween = layer.create_tween().set_trans(Tween.TRANS_SINE)
	tween.tween_interval(_rng.randf_range(animation.get("pause_min", 0.0), animation.get("pause_max", 1.0)))
	tween.tween_property(layer, "modulate:a", target,
			_rng.randf_range(animation.get("duration_min", 0.5), animation.get("duration_max", 2.0)))
	tween.tween_callback(self, "_random_fade_step", [layer, animation])

func _build_buttons():
	var buttons = MENU_SETTINGS["buttons"]
	for button_name in buttons:
		var settings = buttons[button_name]
		var texture = _menu_image(settings["image"])
		var button: BaseButton
		if texture:
			button = TextureButton.new()
			button.texture_normal = texture
			_set_click_mask(button, texture, settings)
		else:
			#image missing: a plain button
			button = Button.new()
			button.text = settings.get("text", button_name)
			button.add_font_override("font", _menu_font(MENU_SETTINGS["caption_font_size"]))
		button.name = button_name
		button.focus_mode = Control.FOCUS_ALL
		button.set_meta("settings", settings)
		if button is TextureButton and settings.has("text_rect"):
			_add_button_text(button, settings)
		if button is TextureButton and settings.has("halftone"):
			_set_halftone(button, settings["halftone"])
		v_buttons.add_child(button)
		#once in the tree: the label counts its lines only then
		_fit_button_text(button)
		_place_button(button)
		button.connect("focus_entered", self, "_on_menu_button_focus", [button, true])
		button.connect("focus_exited", self, "_on_menu_button_focus", [button, false])
		button.connect("mouse_exited", self, "_on_menu_button_focus", [button, false])
		button.connect("mouse_entered", self, "_on_menu_button_focus", [button, true])		
	exit_button = v_buttons.get_node("Exit")
	deckbuild_button = v_buttons.get_node("DeckBuilder")

#a text button: its label, inside its background (MENU_SETTINGS "buttons"
#"text_rect"). Not clickable itself: the button under it is
func _add_button_text(button: TextureButton, settings: Dictionary):
	var label = Label.new()
	label.name = "Text"
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.align = Label.ALIGN_CENTER
	label.valign = Label.VALIGN_CENTER
	label.text = settings["text"]
	button.add_child(label)
	_style_button_text(button, false)

#halftone dots on a button's background (MENU_SETTINGS "buttons" "halftone")
func _set_halftone(button: TextureButton, halftone: Dictionary):
	var defaults = MENU_SETTINGS["text_buttons"]
	var material = ShaderMaterial.new()
	material.shader = HALFTONE_BG_SHADER
	material.set_shader_param("dot_color", defaults["halftone_color"])
	material.set_shader_param("hover_color", defaults["halftone_hover_color"])
	material.set_shader_param("hover", 0.0)
	for param in ["from", "to", "cell", "max_radius"]:
		if halftone.has(param):
			material.set_shader_param(param, halftone[param])
	button.material = material

#its color: hovered (or focused) or not
func _style_button_text(button: Control, hovered: bool):
	var label: Label = button.get_node_or_null("Text")
	if !label:
		return
	var settings = button.get_meta("settings")
	var defaults = MENU_SETTINGS["text_buttons"]
	var color = settings.get("text_color", defaults["color"])
	if hovered:
		color = settings.get("text_hover_color", defaults["hover_color"])
	label.add_color_override("font_color", color)

#the largest font size at which the (translated) text fits its text_rect, on
#at most "text_lines" lines
func _fit_button_text(button: Control):
	var label: Label = button.get_node_or_null("Text")
	if !label:
		return
	var settings = button.get_meta("settings")
	var defaults = MENU_SETTINGS["text_buttons"]
	var rect: Rect2 = settings["text_rect"]
	var lines = settings.get("text_lines", 1)
	var outline = settings.get("text_outline_size", defaults["outline_size"])
	var text = tr(settings["text"])
	var size = settings.get("text_font_size", defaults["font_size"])
	label.autowrap = lines > 1
	label.max_lines_visible = -1
	label.rect_position = rect.position
	label.rect_size = rect.size
	var font: DynamicFont
	while true:
		font = _menu_font(size, defaults["font"], outline)
		label.add_font_override("font", font)
		label.rect_size = rect.size
		if size <= defaults["font_size_min"] or _label_fits(label, font, text, rect.size, lines):
			break
		size -= 2
	label.max_lines_visible = lines
	label.rect_pivot_offset = rect.size / 2
	label.rect_rotation = settings.get("text_rotation", 0.0)

#the label's text fits in size, on at most lines lines (one: no wrapping).
#Wrapped: the label's own line count (its word wrap differs from the font's
#measure: "Editor de mazos" took 3 lines where the font counted 2)
static func _label_fits(label: Label, font: Font, text: String, size: Vector2, lines: int) -> bool:
	if lines <= 1:
		var one_line = font.get_string_size(text)
		return one_line.x <= size.x and font.get_height() <= size.y
	var line_count = label.get_line_count()
	var height = line_count * (font.get_height() + label.get_constant("line_spacing"))
	return line_count <= lines and height <= size.y

#where the button can be hovered and clicked: settings "click_area" (see
#MENU_SETTINGS["buttons"]). By default only the image's visible pixels (the
#speech bubbles overlap). No mask: the whole image
func _set_click_mask(button: TextureButton, texture: Texture, settings: Dictionary = {}):
	var click_area = settings.get("click_area", "image")
	var whole_image = typeof(click_area) == TYPE_STRING and click_area == "rect"
	var image = null if whole_image else texture.get_data()
	if !image:
		button.texture_click_mask = null
		return
	var mask = BitMap.new()
	mask.create_from_image_alpha(image)
	if typeof(click_area) in [TYPE_INT, TYPE_REAL] and click_area > 0:
		mask.grow_mask(int(click_area), Rect2(Vector2.ZERO, mask.get_size()))
	button.texture_click_mask = mask

#"center", "scale" and "rotation" around the image's center
func _place_button(button: Control):
	var settings = button.get_meta("settings")
	var size = button.texture_normal.get_size() if button is TextureButton else button.get_combined_minimum_size()
	button.rect_size = size
	button.rect_pivot_offset = size / 2
	button.rect_position = settings["center"] - size / 2
	button.rect_rotation = settings.get("rotation", 0.0)
	var scale = settings.get("scale", Vector2(1, 1))
	button.set_meta("base_scale", scale)
	button.rect_scale = scale

func _on_menu_button_focus(button: Control, focused: bool):
	var scale = button.get_meta("base_scale")
	if focused:
		scale *= MENU_SETTINGS["hover_scale"]
	var tween = button.create_tween().set_trans(Tween.TRANS_SINE).set_parallel(true)
	tween.tween_property(button, "rect_scale", scale, MENU_SETTINGS["hover_duration"])
	var hover_modulate = button.get_meta("settings").get("hover_modulate") if button.has_meta("settings") else null
	if typeof(hover_modulate) == TYPE_COLOR:
		tween.tween_property(button, "self_modulate", hover_modulate if focused else Color(1, 1, 1),
				MENU_SETTINGS["hover_duration"])
	if button.material is ShaderMaterial:
		tween.tween_property(button.material, "shader_param/hover", 1.0 if focused else 0.0,
				MENU_SETTINGS["hover_duration"])
	_style_button_text(button, focused)

#the control a "focus" entry names: an image button, or a unique name
func _menu_control(control_name: String) -> Control:
	var control = v_buttons.get_node_or_null(control_name)
	if !control:
		control = get_node_or_null("%" + control_name)
	return control

func _set_focus_neighbours():
	var margins = {"left": MARGIN_LEFT, "top": MARGIN_TOP, "up": MARGIN_TOP,
			"right": MARGIN_RIGHT, "bottom": MARGIN_BOTTOM, "down": MARGIN_BOTTOM}
	var focus = MENU_SETTINGS["focus"]
	for control_name in focus:
		var control = _menu_control(control_name)
		if !control:
			continue
		#a direction not given stays put (rather than Godot's guess)
		for margin in [MARGIN_LEFT, MARGIN_TOP, MARGIN_RIGHT, MARGIN_BOTTOM]:
			control.set_focus_neighbour(margin, NodePath("."))
		for direction in focus[control_name]:
			var target = _menu_control(focus[control_name][direction])
			if target:
				control.set_focus_neighbour(margins[direction], control.get_path_to(target))
	var order = []
	for control_name in MENU_SETTINGS["focus_order"]:
		var control = _menu_control(control_name)
		if control:
			order.append(control)
	for i in order.size():
		order[i].focus_next = order[i].get_path_to(order[(i + 1) % order.size()])
		order[i].focus_previous = order[i].get_path_to(order[i - 1])

#a text under an image button, when the image doesn't say it all:
#exit toggles full screen, exit clears the cache, no deck editor with a gamepad
func _set_button_caption(button: Control, text: String):
	if button is Button:
		button.text = text
		return
	var caption: Label = button.get_node_or_null("Caption")
	if !caption:
		caption = Label.new()
		caption.name = "Caption"
		caption.align = Label.ALIGN_CENTER
		caption.add_font_override("font", _menu_font(MENU_SETTINGS["caption_font_size"]))
		caption.add_color_override("font_color", MENU_SETTINGS["caption_color"])
		caption.add_color_override("font_color_shadow", Color(0, 0, 0))
		caption.mouse_filter = Control.MOUSE_FILTER_IGNORE
		button.add_child(caption)
	caption.text = text
	#under the image, at its own size whatever the button's scale
	var scale = button.get_meta("base_scale")
	caption.rect_scale = Vector2(1.0 / scale.x, 1.0 / scale.y)
	caption.rect_size = Vector2(button.rect_size.x * scale.x, 0)
	caption.rect_position = Vector2(0, button.rect_size.y)

func _style_top_left_text():
	var settings = MENU_SETTINGS["top_left_text"]
	var label: Label = get_node("%TopLeftLabel")
	label.text = settings["text"]
	label.add_font_override("font", _menu_font(settings["font_size"]))
	label.add_color_override("font_color", settings["color"])
	label.rect_size = Vector2(0, 0)
	var height = label.get_combined_minimum_size().y
	label.rect_position = settings["position"] - Vector2(0, height / 2)

func _style_version_box():
	var settings = MENU_SETTINGS["version_box"]
	var box: TextureRect = get_node("%VersionBox")
	box.texture = _menu_image(settings["image"])
	var size = box.texture.get_size() * settings["scale"] if box.texture else Vector2(488, 488)
	box.rect_size = size
	box.rect_position = settings["center"] - size / 2
	var big = _menu_font(settings["version_font_size"])
	var small = _menu_font(settings["small_font_size"])
	for node_name in ["%VersionLabel", "%CardsLabel", "%LinkButton"]:
		var node = get_node(node_name)
		node.add_font_override("font", big if node_name == "%VersionLabel" else small)
		node.add_color_override("font_color", settings["color"])
	box.get_node("VBox").add_constant_override("separation", settings["separation"])
	var link: LinkButton = get_node("%LinkButton")
	#reachable with the keyboard / gamepad, and zooms like the image buttons
	link.focus_mode = Control.FOCUS_ALL
	link.rect_pivot_offset = link.get_combined_minimum_size() / 2
	if !link.has_meta("base_scale"):
		link.set_meta("base_scale", Vector2(1, 1))
		link.connect("focus_entered", self, "_on_menu_button_focus", [link, true])
		link.connect("focus_exited", self, "_on_menu_button_focus", [link, false])
	link.add_color_override("font_color_hover", settings["color"].lightened(0.3))
	link.add_color_override("font_color_pressed", settings["color"].darkened(0.2))

func _style_options_stack():
	var settings = MENU_SETTINGS["options_stack"]
	var stripe_texture = _menu_image(settings["stripe"])
	options_stack.add_constant_override("separation", settings["separation"])
	for row in options_stack.get_children():
		var stripe: TextureRect = row.get_node("Stripe")
		stripe.texture = stripe_texture
		stripe.expand = true
		stripe.set_meta("image", settings["stripe"])
		for element in row.get_children():
			if element == stripe:
				continue
			element.rect_scale = Vector2(settings["element_scale"], settings["element_scale"])
			element.add_color_override("font_color", settings["color"])
			#hovered or focused: the theme's orange, as a Button (the theme
			#has no highlight for a CheckButton, nor a focus style)
			for color_name in ["font_color_hover", "font_color_focus"]:
				element.add_color_override(color_name, get_color(color_name, "Button"))
			element.connect("minimum_size_changed", self, "_layout_options_stack")
	_layout_options_stack()

#each row: its option at margin_left, vertically centered on its stripe; the
#stripe ends padding_right after the option. The stack's bottom stays put
func _layout_options_stack():
	if !is_instance_valid(options_stack):
		return
	var settings = MENU_SETTINGS["options_stack"]
	var content_share = settings.get("stripe_content", 1.0)
	var padding = settings.get("padding_vertical", 0)
	#the scale all stripes share: the tallest option fits
	var stripe_scale = settings["stripe_scale"]
	for row in options_stack.get_children():
		var stripe: TextureRect = row.get_node("Stripe")
		var element = _options_row_element(row)
		if !element or !element.visible or !stripe.texture:
			continue
		var drawn_height = element.get_combined_minimum_size().y * element.rect_scale.y
		var needed = (drawn_height + 2 * padding) / (stripe.texture.get_size().y * content_share)
		stripe_scale = max(stripe_scale, needed)
	var width = 0.0
	for row in options_stack.get_children():
		var stripe: TextureRect = row.get_node("Stripe")
		var element = _options_row_element(row)
		row.visible = element.visible
		if !element.visible:
			continue
		var element_size = element.get_combined_minimum_size()
		var drawn_size = element_size * element.rect_scale
		var stripe_size = stripe.texture.get_size() * stripe_scale if stripe.texture else Vector2(element_size.x, element_size.y)
		var row_height = max(stripe_size.y, drawn_size.y)
		var right = settings["margin_left"] + drawn_size.x + settings["padding_right"]
		stripe.rect_size = stripe_size
		var stripe_top = (row_height - stripe_size.y) / 2
		stripe.rect_position = Vector2(right - stripe_size.x, stripe_top)
		element.rect_size = element_size
		#centered in the stripe's content (above its bottom band)
		var content_height = stripe_size.y * content_share if stripe.texture else row_height
		element.rect_position = Vector2(settings["margin_left"], stripe_top + (content_height - drawn_size.y) / 2)
		row.rect_min_size = Vector2(right, row_height)
		width = max(width, right)
	options_stack.rect_size = Vector2(width, 0)
	var height = options_stack.get_combined_minimum_size().y
	options_stack.rect_size = Vector2(width, height)
	options_stack.rect_position = Vector2(0, settings["bottom"] - height)

#the option of an options stack row (its child other than the stripe)
func _options_row_element(row) -> Control:
	for child in row.get_children():
		if child.name != "Stripe":
			return child
	return null

#localized images (example_fr.png) for the new language
func _on_locale_changed(_locale):
	for button in v_buttons.get_children():
		if button is TextureButton:
			var settings = button.get_meta("settings")
			button.texture_normal = _menu_image(settings["image"])
			_set_click_mask(button, button.texture_normal, settings)
			_place_button(button)
			_fit_button_text(button)
	_style_top_left_text()
	_style_version_box()
	var stripe_texture = _menu_image(MENU_SETTINGS["options_stack"]["stripe"])
	for row in options_stack.get_children():
		row.get_node("Stripe").texture = stripe_texture
	_layout_options_stack()

func set_info_text(msg):
	v_folder_label.text = tr(msg)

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
		v_folder_label.text = tr("LBL_ERROR").format({"msg": msg})
	main_title.text = "TITLE_SCRIPT_ERROR"
	_set_button_caption(exit_button, "BTN_CLEAR_CACHE_EXIT")
	_loading_error  = true
	#we force deactivate fanmade mods here
	cfc.set_setting('enable_fanmade_sets',false)

func network_error(msg, high_priority = true):
	
	#a high priority error is already displayed and we don't wan't to override that
	if _network_error and !high_priority:
		return
	v_folder_label.text = tr("LBL_NETWORK_ERROR").format({"msg": msg})
	_network_error = msg +"(" + _current_url + ")"
	#push_error(msg)

func display_folder_info():
	if _network_error:
		v_folder_label.add_color_override("font_color", Color8(255, 0,0))
		v_folder_label.text = tr("MSG_DOWNLOAD_NETWORK_ERROR").format({"error": _network_error})
		return
	var stats = fileDownloader.get_stats()
	if "music.zip" in stats["file_name"] and stats["downloaded_percent"] < 100:	
		set_info_text("LBL_DOWNLOADING_MUSIC")
		return		
	if cfc.game_settings.get("hide_folder_label", false):
		v_folder_label.text = " "
	else:	
		v_folder_label.text = tr("LBL_USER_FOLDER").format({"path": ProjectSettings.globalize_path("user://")})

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

	#the title is in the background (main_menu_title.png)
	main_title.visible = false

	cfc.all_loaded = true
	get_node("%CardsLabel").text = tr("LBL_CARD_COUNT").format({"cards": cfc.count_unique_cards()})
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
	v_folder_label.bbcode_text = "[color=green]" + tr("LBL_NEW_VERSION_AVAILABLE").format({"version": version}) + "[/color][color=aqua][url=" + CFConst.GITHUB_URL + "]" + tr("LBL_DOWNLOAD_PAGE") + "[/url][/color]"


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
		set_info_text("LBL_DOWNLOADING_MUSIC")
	var dl_stats = gameData.cardImageDownloader.get_stats()
	var remaining = dl_stats["remaining"]
	if remaining:
		if needs_music_download:
			set_info_text("LBL_DOWNLOADING_ASSETS")
		else:
			set_info_text("LBL_DOWNLOADING_IMAGES")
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
	set_info_text("LBL_CACHING_CARDS")
	yield(get_tree(), "idle_frame")
	load_cards_database()

func load_cards_database():
	cfc.load_cards_database()
	if cfc.scripts_loading:
		yield(cfc,"scripts_loaded")

	if (_loading_error):
		return	
	set_info_text("LBL_CHECKING_ASSETS")	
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
		dl_info.text = tr("LBL_IMAGE_DOWNLOADS").format({"remaining": dl_stats["remaining"],
				"ok": dl_stats["downloaded_ok"], "errors": dl_stats["download_errors"], "current": dl_stats["current_url"]})
	elif dl_stats["local_convert_remaining"] > 0:
		dl_info.visible = true
		dl_info.text = tr("LBL_IMAGE_CONVERSION").format({"remaining": dl_stats["local_convert_remaining"],
				"ok": dl_stats["local_converted_ok"], "errors": dl_stats["local_converted_error"], "current": dl_stats["current_local_path"]})	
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
	#the menu behind does not take the focus while the popup is open: all of
	#it (not only the main buttons: the link, language, fullscreen, tests...)
	if !_menu_focus_modes:
		_menu_focus_modes = cfc.disable_focus_mode($MenuCanvas)
	#single player: adventure mode applies (gameData starts as multiplayer)
	gameData.init_1player()
	get_node("%SinglePlayerMenu").open_root()

#leaving the popup for another screen (or the menu): the menu's focus back
func _leave_single_player_menu():
	cfc.enable_focus_mode(_menu_focus_modes)
	_menu_focus_modes = {}

func _on_single_player_menu_closed():
	_leave_single_player_menu()
	v_buttons.get_node("SinglePlayer").grab_focus()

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
		set_info_text("LBL_CANT_CONTINUE_CAMPAIGN_GAME")
	# warning-ignore:return_value_discarded
	next_scene(CFConst.PATH_CUSTOM + 'campaign/CampaignMenu.tscn')

#the 1-player current game (SaveManager), where it was left
func _continue_single_player():
	gameData.init_1player()
	if !gameData.continue_game(gameData.saves.get_current_game(1)):
		set_info_text("LBL_CANT_CONTINUE_LAST_GAME")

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
	$OptionsMenu.show_me(menu_canvas, subpage)

func exit():
	get_tree().quit()

func next_scene(scene_path):
	get_node("%LoadingPanel").visible = true
	_next_scene_counter = 2
	_next_scene = scene_path

func resize():
	var target_size = get_viewport().size / cfc.screen_scale
	self.margin_right = target_size.x
	self.margin_bottom = target_size.y
	self.rect_size = target_size

	#the canvas (background image size) scaled to the screen, centered
	var design_size: Vector2 = MENU_SETTINGS["design_size"]
	var ratio = Vector2(target_size.x / design_size.x, target_size.y / design_size.y)
	var canvas_scale = max(ratio.x, ratio.y) if MENU_SETTINGS["scale_mode"] == "cover" else min(ratio.x, ratio.y)
	menu_canvas.rect_size = design_size
	menu_canvas.rect_scale = Vector2(canvas_scale, canvas_scale)
	menu_canvas.rect_position = (target_size - design_size * canvas_scale) / 2

	v_folder_label.rect_min_size.x = min(1080, target_size.x - 450)
	$CenterContainer.rect_size = target_size
	$CenterContainer/LoadingPanel/ColorRect.rect_min_size = target_size
	$CenterContainer/LoadingPanel/ColorRect.rect_size = target_size
	$CenterContainer/LoadingPanel.rect_min_size = target_size
	$CenterContainer/LoadingPanel.rect_size = target_size

func _file_downloaded(url, filename):
	if "music.zip" in url:
		set_info_text("LBL_MUSIC_DOWNLOADED")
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
	var test_filters = ["all"] #["sanity"]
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
