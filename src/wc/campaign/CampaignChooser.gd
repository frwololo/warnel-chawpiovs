# warning-ignore-all:RETURN_VALUE_DISCARDED

# NEW CAMPAIGN: choose a campaign and start it.
# - Left: a button per available campaign (one at a time, like radio
#   buttons). Available: all of them in multiplayer or out of adventure
#   mode; in adventure mode, the campaigns of a box with an unlocked scenario
# - Right: the villains of the campaign hovered (or focused), else of the
#   campaign clicked (CardFanDisplay); under them, the campaign's options:
#   Expert campaign, and the options of its file ("options": [{"key",
#   "label", "default"}], each a group flag of the campaign log)
# - LAUNCH: a campaign already saved for this number of players is replaced
#   (asked first); the campaign starts and its first scenario opens in the
#   team selection, as PLAY does on the campaign screen
#Multiplayer: the host chooses, clients see the host's clicks and options
#(not its hovering) and wait for LAUNCH.
#The layout is in CampaignChooser.tscn.
extends Panel

const CampaignData = preload("res://src/wc/campaign/CampaignData.gd")
const CampaignState = preload("res://src/wc/campaign/CampaignState.gd")
const GameSummaryScreen = preload("res://src/wc/board/GameSummaryScreen.gd")

const TITLE_FONT_SIZE := 64
const SUBTITLE_FONT_SIZE := 32
const CAMPAIGN_BUTTON_HEIGHT := 70
const CAMPAIGN_BUTTON_SEPARATION := 10
#too many campaigns for the list's height: the buttons (height, font,
#separation) shrink to fit, down to this ratio (then the list scrolls)
const CAMPAIGN_LIST_MIN_RATIO := 0.5

#the campaign buttons, one pressed at a time (set in the scene)
export var campaign_group: ButtonGroup = null

#the campaign clicked, "" if none
var _chosen := ""
#{campaign code: Button}
var _buttons := {}
#{option key: CheckBox}: the options of the chosen campaign's file
var _option_boxes := {}

func _ready():
	if not get_tree().get_network_peer():
		gameData.init_1player()
	gameData.campaign_launch = {}
	if !campaign_group:
		campaign_group = ButtonGroup.new()
	get_node("%Title").add_font_override("font", GameSummaryScreen.title_font(TITLE_FONT_SIZE))
	get_node("%Title").add_color_override("font_color", GameSummaryScreen.VICTORY_COLOR)
	get_node("%Subtitle").add_font_override("font", GameSummaryScreen.title_font(SUBTITLE_FONT_SIZE))
	_build_campaign_list()
	get_node("%Campaigns").get_parent().get_parent().connect("resized", self, "_fit_campaign_list")
	cfc.buttons_grab_focus_on_mouse_entered(self)
	if _is_client():
		get_node("%Subtitle").text = "LBL_HOST_CHOOSING_CAMPAIGN"
		var launch = get_node("%Launch")
		launch.text = "BTN_WAITING_FOR_HOST"
		launch.disabled = true
		get_node("%ExpertCampaign").disabled = true
	_choose(_chosen)
	cfc.default_button_focus(get_node("%Campaigns"))

#a multiplayer client: the host chooses
static func _is_client() -> bool:
	return gameData.is_multiplayer_game and !cfc.is_game_master()

static func _human_players() -> int:
	return int(max(1, gameData.network_players.size()))

#
# The list of campaigns
#

#the campaigns that can be played, in the order of their first scenario's
#id. In adventure mode (single player only): those of a box with at least
#one unlocked scenario
static func available_campaigns() -> Array:
	var codes = CampaignData.get_campaign_codes()
	var boxes = ScenarioDeckData.get_unlocked_boxes() if cfc.is_adventure_mode() else {}
	var sorted = []
	for code in codes:
		if cfc.is_adventure_mode() and !boxes.has(str(CampaignData.get_campaign(code).get("box", ""))):
			continue
		var first_scheme = CampaignData.get_node_scheme_id(code, CampaignData.get_start_node(code))
		#strings: Array.sort() can't compare arrays ([scheme, code] pairs
		#came out in any order)
		sorted.append(str(first_scheme) + "|" + str(code))
	sorted.sort()
	var result = []
	for entry in sorted:
		result.append(entry.split("|", true, 1)[1])
	return result

func _build_campaign_list():
	var container = get_node("%Campaigns")
	for child in container.get_children():
		container.remove_child(child)
		child.queue_free()
	_buttons = {}
	var codes = available_campaigns()
	if !codes:
		get_node("%Subtitle").text = "LBL_NO_CAMPAIGN_AVAILABLE"
	for code in codes:
		var button = Button.new()
		button.text = CampaignData.get_campaign_name(code)
		button.toggle_mode = true
		button.group = campaign_group
		button.rect_min_size = Vector2(0, CAMPAIGN_BUTTON_HEIGHT)
		button.size_flags_horizontal = SIZE_EXPAND_FILL
		button.connect("pressed", self, "_on_campaign_pressed", [code])
		#hovered or focused: its villains, until it is left
		button.connect("mouse_entered", self, "_show_villains", [code])
		button.connect("focus_entered", self, "_show_villains", [code])
		button.connect("mouse_exited", self, "_on_campaign_mouse_exited", [button])
		button.connect("focus_exited", self, "_show_villains", [""])
		container.add_child(button)
		_buttons[code] = button
	call_deferred("_fit_campaign_list")

#the buttons shrink (height, font size, separation) when they don't fit in
#the list's height, rather than showing a scroll bar
func _fit_campaign_list():
	var container = get_node("%Campaigns")
	var scroll = container.get_parent().get_parent()
	var count = _buttons.size()
	if !count or !is_instance_valid(scroll):
		return
	var margins = container.get_parent()
	var available = scroll.rect_size.y - margins.get_constant("margin_top") - margins.get_constant("margin_bottom")
	var needed = count * CAMPAIGN_BUTTON_HEIGHT + (count - 1) * CAMPAIGN_BUTTON_SEPARATION
	var ratio = 1.0
	if available > 0 and needed > available:
		ratio = max(CAMPAIGN_LIST_MIN_RATIO, available / float(needed))
	container.add_constant_override("separation", int(floor(CAMPAIGN_BUTTON_SEPARATION * ratio)))
	var font = null
	if ratio < 1.0:
		var base_font = container.get_font("font", "Button")
		if base_font is DynamicFont:
			font = base_font.duplicate()
			font.size = max(8, int(floor(base_font.size * ratio)))
	for code in _buttons:
		var button = _buttons[code]
		button.rect_min_size = Vector2(0, floor(CAMPAIGN_BUTTON_HEIGHT * ratio))
		#null: back to the theme's font
		button.add_font_override("font", font)

#the mouse leaves a campaign: it doesn't keep the focus (it would look
#chosen too): the focus goes back to the campaign chosen, else nowhere
func _on_campaign_mouse_exited(button: Button):
	_show_villains("")
	if gamepadHandler.is_controller_input() or !button.has_focus():
		return
	if _chosen and _buttons.has(_chosen):
		_buttons[_chosen].grab_focus()
	else:
		button.release_focus()

func _on_campaign_pressed(code: String):
	if _is_client():
		#the host's choice stays shown
		_choose(_chosen)
		return
	_choose(code)
	_share_choice()

#the campaign clicked: its villains, its options, LAUNCH on
func _choose(code: String):
	_chosen = code
	for one_code in _buttons:
		_buttons[one_code].pressed = one_code == code
	_build_options(code)
	_show_villains("")
	if !_is_client():
		get_node("%Launch").disabled = code == ""

#the villains of the campaign code, of the campaign clicked when ""
func _show_villains(code: String):
	if !code:
		code = _chosen
	var display = get_node("%Villains")
	if !code:
		display.setup([], "", "")
		return
	var villains = campaign_villains(code)
	var scenarios = CampaignData.get_ordered_nodes(code).size()
	display.setup(villains, CampaignData.get_campaign_name(code), str(scenarios) + (" scenarios" if scenarios != 1 else " scenario"))

#the first villain of each scenario of a campaign, in order (card ids)
static func campaign_villains(code: String) -> Array:
	#the scenarios' data is loaded the first time it is asked for
	ScenarioDeckData.get_unlocked_scenarios()
	var result = []
	for node_id in CampaignData.get_ordered_nodes(code):
		var scheme_id = CampaignData.get_node_scheme_id(code, node_id)
		var groups = ScenarioDeckData.get_villain_id_groups_from_scheme(scheme_id) if scheme_id else []
		var villain_id = ""
		if groups and groups[0]:
			villain_id = str(groups[0][0])
		#no villain found: its main scheme
		if !villain_id:
			villain_id = scheme_id
		if villain_id and !(villain_id in result):
			result.append(villain_id)
	return result

#
# Options
#

#Expert campaign (when the campaign has one), and the campaign file's options
func _build_options(code: String):
	var expert = get_node("%ExpertCampaign")
	expert.visible = code != "" and !CampaignData.get_expert(code).empty()
	if !expert.visible:
		expert.pressed = false
	var container = get_node("%CampaignOptions")
	for child in container.get_children():
		container.remove_child(child)
		child.queue_free()
	_option_boxes = {}
	var options = CampaignData.get_campaign(code).get("options", []) if code else []
	for option in options:
		if typeof(option) != TYPE_DICTIONARY or !option.get("key", ""):
			continue
		var box = CheckBox.new()
		box.text = str(option.get("label", option["key"]))
		box.pressed = bool(option.get("default", false))
		box.disabled = _is_client()
		box.connect("toggled", self, "_on_option_toggled")
		container.add_child(box)
		_option_boxes[str(option["key"])] = box
	get_node("%Options").visible = expert.visible or !_option_boxes.empty()

func _on_option_toggled(_pressed: bool):
	if !_is_client():
		_share_choice()

#{key: true/false} for the options shown
func _option_values() -> Dictionary:
	var result = {}
	for key in _option_boxes:
		result[key] = _option_boxes[key].pressed
	return result

#
# Multiplayer: the clients see the host's choice
#

func _share_choice():
	if !gameData.is_multiplayer_game or !cfc.is_game_master():
		return
	cfc._rpc(self, "receive_choice", _chosen, get_node("%ExpertCampaign").pressed, _option_values())

remotesync func receive_choice(code: String, expert: bool, options: Dictionary):
	if !_is_client():
		return
	if code != _chosen:
		_choose(code)
	get_node("%ExpertCampaign").pressed = expert
	for key in options:
		if _option_boxes.has(key):
			_option_boxes[key].pressed = bool(options[key])

#
# LAUNCH
#

func _on_Launch_pressed():
	if _is_client() or !_chosen:
		return
	var existing = CampaignState.load_for(_human_players())
	if existing:
		var dialog: ConfirmationDialog = get_node("%ReplaceDialog")
		dialog.dialog_text = tr("MSG_REPLACE_ACTIVE_CAMPAIGN").format({"name": existing.get_name()})
		dialog.popup_centered()
		return
	_start_campaign()

func _on_ReplaceDialog_confirmed():
	_start_campaign()

#the campaign saved before (and its game in progress) is replaced; the new
#one opens its first scenario in the team selection
func _start_campaign():
	var code = _chosen
	var players = _human_players()
	var node_id = CampaignData.get_start_node(code)
	var scheme_id = CampaignData.get_node_scheme_id(code, node_id)
	if !scheme_id:
		get_node("%Subtitle").text = "LBL_FIRST_SCENARIO_NOT_FOUND"
		return
	CampaignState.delete_for(players)
	gameData.saves.clear_current_game(players, true)
	var state = CampaignState.new_campaign(code, get_node("%ExpertCampaign").pressed, players)
	var options = _option_values()
	for key in options:
		if options[key]:
			state.apply({"op": "set", "key": key, "value": true})
	state.save()
	gameData.campaign = state
	#"free" layout (Fear No Evil): the group chooses the first scenario on
	#the campaign screen
	if CampaignData.is_free_layout(code):
		if gameData.is_multiplayer_game:
			gameData.campaign_change_scene(CFConst.PATH_CUSTOM + "campaign/CampaignMenu.tscn")
		else:
			get_tree().change_scene(CFConst.PATH_CUSTOM + "campaign/CampaignMenu.tscn")
		return
	var launch = {
		"id": code,
		"node": state.current_node,
		"scheme_id": CampaignData.get_node_scheme_id(code, state.current_node),
		"heroes": [],
		"heroes_fixed": false,
	}
	#multiplayer: everyone goes to the team selection
	if gameData.is_multiplayer_game:
		gameData.share_campaign()
		cfc._rpc(self, "open_team_selection", launch)
		return
	open_team_selection(launch)

remotesync func open_team_selection(launch: Dictionary):
	gameData.campaign_launch = launch
	get_tree().change_scene(CFConst.PATH_CUSTOM + "lobby/TeamSelection.tscn")

func _on_Back_pressed():
	get_tree().change_scene(CFConst.PATH_CUSTOM + "MainMenu.tscn")

func _input(event):
	if gamepadHandler.is_ui_cancel_pressed(event) and !get_node("%ReplaceDialog").visible:
		get_tree().set_input_as_handled()
		_on_Back_pressed()
