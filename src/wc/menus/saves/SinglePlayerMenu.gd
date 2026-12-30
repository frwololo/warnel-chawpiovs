# warning-ignore-all:RETURN_VALUE_DISCARDED

#SINGLE PLAYER's popup in the main menu (MainMenu), in front of the menu
#(dimmed). Two pages:
# - the single player menu: SCENARIO, CAMPAIGN, DRAFT, BACK (open_root)
# - a scenario or campaign menu: NEW SCENARIO / NEW CAMPAIGN, CONTINUE (with
#   a one-line summary of what it goes on with under it: "Spider-Man /
#   Rocket Raccoon vs Rhino"), LOAD and BACK, and the details of what
#   CONTINUE goes on with (SaveDetails) while it is hovered or focused
#   (open_kind). MainMenu skips this page when it would only offer NEW.
#On the single player menu, the button hovered or focused is described on the
#right (the texts are exported: SinglePlayerMenu.tscn's inspector).
#BACK, Esc / B: from a scenario or campaign menu back to the single player
#menu, from there the popup closes.
#The layout is in SinglePlayerMenu.tscn.
extends Control

#the single player menu's buttons
signal scenario_pressed()
signal campaign_pressed()
signal draft_pressed()
#a scenario or campaign menu's buttons, kind: "scenario" or "campaign"
signal new_pressed(kind)
signal continue_pressed(kind)
signal load_pressed(kind)
signal closed()

const SaveDetailsScript = preload("res://src/wc/menus/saves/SaveDetails.gd")
const CampaignChooserScript = preload("res://src/wc/campaign/CampaignChooser.gd")

const ROOT_BUTTONS := ["ScenarioButton", "CampaignButton", "DraftButton"]
#adventure mode: DRAFT is off until this many heroes are unlocked
const DRAFT_MIN_UNLOCKED_HEROES := 5
const KIND_BUTTONS := ["NewButton", "ContinueButton", "LoadButton"]

#the single player menu's descriptions, shown beside it
export(String, MULTILINE) var scenario_description := "MSG_SCENARIO_DESCRIPTION"
export(String, MULTILINE) var campaign_description := "MSG_CAMPAIGN_DESCRIPTION"
export(String, MULTILINE) var draft_description := "MSG_DRAFT_DESCRIPTION"
#added to the campaign's description while no campaign is available
#(adventure mode)
export(String, MULTILINE) var campaign_locked_description := "MSG_CAMPAIGN_LOCKED"
#added to the draft's description while too few heroes are unlocked
#(adventure mode)
export(String, MULTILINE) var draft_locked_description := "MSG_DRAFT_LOCKED"
export(String, MULTILINE) var adventure_description := "MSG_ADVENTURE_DESCRIPTION"

#"" on the single player menu, else "scenario" or "campaign"
var kind := ""
#what CONTINUE goes on with: [meta, thumbnail path]
var _details := []

func _ready():
	var buttons = {
		"ScenarioButton": "_on_scenario",
		"CampaignButton": "_on_campaign",
		"DraftButton": "_on_draft",
		"NewButton": "_on_new",
		"ContinueButton": "_on_continue",
		"LoadButton": "_on_load",
		"BackButton": "_on_back",
	}
	for button_name in buttons:
		var button = get_node("%" + button_name)
		button.connect("pressed", self, buttons[button_name])
		button.connect("mouse_entered", button, "grab_focus")
	#the single player menu: the button hovered or focused is described
	for button_name in ROOT_BUTTONS + ["BackButton", "AdventureMode"]:
		var button = get_node("%" + button_name)
		button.connect("focus_entered", self, "_show_description", [button_name])
	var adventure = get_node("%AdventureMode")
	adventure.connect("mouse_entered", adventure, "grab_focus")
	adventure.connect("toggled", self, "_on_adventure_toggled")
	#the details of what CONTINUE goes on with, while it is hovered or focused
	var continue_button = get_node("%ContinueButton")
	continue_button.connect("focus_entered", self, "_show_details", [true])
	continue_button.connect("mouse_entered", self, "_show_details", [true])
	continue_button.connect("focus_exited", self, "_show_details", [false])
	continue_button.connect("mouse_exited", self, "_show_details", [false])

#the single player menu
func open_root() -> void:
	kind = ""
	_details = []
	get_node("%Title").text = "TITLE_SINGLE_PLAYER"
	_show_buttons(ROOT_BUTTONS)
	_show_details(false)
	get_node("%Details").visible = false
	get_node("%Description").visible = true
	var adventure = get_node("%AdventureMode")
	adventure.visible = true
	adventure.set_pressed_no_signal(cfc.game_settings.get("adventure_mode", true))
	_update_campaign_button()
	visible = true
	get_node("%ScenarioButton").grab_focus()
	_show_description("ScenarioButton")

#CAMPAIGN is off while no campaign can be played (adventure mode: no box
#with a campaign has an unlocked scenario yet)
func _update_campaign_button() -> void:
	get_node("%CampaignButton").disabled = CampaignChooserScript.available_campaigns().empty()
	_update_draft_button()

#DRAFT is off while fewer than DRAFT_MIN_UNLOCKED_HEROES heroes are unlocked
#(adventure mode)
func _update_draft_button() -> void:
	get_node("%DraftButton").disabled = _count_unlocked_heroes() < DRAFT_MIN_UNLOCKED_HEROES

#all heroes outside adventure mode. Not cfc.get_unlocked_heroes(): with no
#hero unlocked yet, it unlocks one
func _count_unlocked_heroes() -> int:
	if !cfc.is_adventure_mode():
		return cfc.idx_hero_to_deck_ids.size()
	var count = 0
	for hero_id in cfc.game_settings.get("unlocked_heroes", []):
		if cfc.idx_hero_to_deck_ids.has(hero_id):
			count += 1
	return count

#the adventure mode setting (as in the options menu), saved at once
func _on_adventure_toggled(pressed: bool) -> void:
	cfc.game_settings["adventure_mode"] = pressed
	cfc.save_settings()
	_update_campaign_button()

#a scenario or campaign menu. meta / thumbnail_path: what CONTINUE goes on
#with (empty: no CONTINUE), summary: the line under it (scenario: from the
#meta when ""), can_load: LOAD shown
func open_kind(new_kind: String, meta: Dictionary, thumbnail_path: String, summary := "", can_load := false) -> void:
	kind = new_kind
	get_node("%AdventureMode").visible = false
	get_node("%Description").visible = false
	get_node("%Details").visible = true
	var campaign = kind == "campaign"
	get_node("%Title").text = "TITLE_CAMPAIGN" if campaign else "TITLE_SCENARIO"
	get_node("%NewButton").text = "BTN_NEW_CAMPAIGN" if campaign else "BTN_NEW_SCENARIO"
	var has_continue = !meta.empty() or summary != ""
	var shown = ["NewButton"]
	if has_continue:
		shown.append("ContinueButton")
	if can_load:
		shown.append("LoadButton")
	_show_buttons(shown)
	if has_continue and !summary:
		summary = SaveDetailsScript.summary_text(meta)
	get_node("%Summary").visible = has_continue and summary != ""
	get_node("%Summary").text = summary
	_details = [meta, thumbnail_path] if !meta.empty() else []
	visible = true
	if has_continue:
		get_node("%ContinueButton").grab_focus()
		_show_details(true)
	else:
		_show_details(false)
		get_node("%NewButton").grab_focus()

#the single player menu's button described (BACK: nothing). The text keeps its
#place when hidden: the popup does not change size
func _show_description(button_name: String) -> void:
	if kind:
		return
	var texts = {
		"ScenarioButton": ["TITLE_SCENARIO", tr(scenario_description)],
		"CampaignButton": ["TITLE_CAMPAIGN", tr(campaign_description)],
		"DraftButton": ["TITLE_DRAFT", tr(draft_description)],
		"AdventureMode": ["TITLE_ADVENTURE_MODE", tr(adventure_description)],
	}
	if get_node("%CampaignButton").disabled:
		texts["CampaignButton"][1] = tr(campaign_locked_description) + "\n\n" + texts["CampaignButton"][1]
	if get_node("%DraftButton").disabled:
		texts["DraftButton"][1] = tr(draft_locked_description) + "\n\n" + texts["DraftButton"][1]
	var description = get_node("%Description")
	if !texts.has(button_name):
		description.modulate.a = 0.0
		return
	get_node("%DescriptionTitle").text = tr(texts[button_name][0])
	get_node("%DescriptionText").text = texts[button_name][1]
	description.modulate.a = 1.0

#only these buttons (and BACK) are shown
func _show_buttons(shown: Array) -> void:
	for button_name in ROOT_BUTTONS + KIND_BUTTONS:
		get_node("%" + button_name).visible = button_name in shown
	get_node("%Summary").visible = false

func close() -> void:
	if !visible:
		return
	visible = false
	emit_signal("closed")

#the details keep their place when hidden: the popup does not change size
func _show_details(value: bool) -> void:
	if value and _details:
		get_node("%Details").show_save(_details[0], _details[1])
	get_node("%Details").modulate.a = 1.0 if value and _details else 0.0

func _on_scenario() -> void:
	emit_signal("scenario_pressed")

func _on_campaign() -> void:
	emit_signal("campaign_pressed")

func _on_draft() -> void:
	visible = false
	emit_signal("draft_pressed")

func _on_new() -> void:
	visible = false
	emit_signal("new_pressed", kind)

func _on_continue() -> void:
	visible = false
	emit_signal("continue_pressed", kind)

func _on_load() -> void:
	visible = false
	emit_signal("load_pressed", kind)

func _on_back() -> void:
	if kind:
		var was_campaign = kind == "campaign"
		open_root()
		get_node("%CampaignButton" if was_campaign else "%ScenarioButton").grab_focus()
	else:
		close()

func _input(event):
	if visible and gamepadHandler.is_ui_cancel_pressed(event):
		get_tree().set_input_as_handled()
		_on_back()
