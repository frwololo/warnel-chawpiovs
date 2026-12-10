# warning-ignore-all:RETURN_VALUE_DISCARDED

#SINGLE PLAYER's popup in the main menu (MainMenu), shown when a 1-player
#current game or campaign exists: in front of the menu (dimmed), NEW,
#CONTINUE CAMPAIGN (with the campaign and its next scenario under it, when a
#campaign is saved: CONTINUE then reads CONTINUE SINGLE SCENARIO), CONTINUE (with a
#one-line summary of that game under it: "Spider-Man / Rocket Raccoon vs
#Rhino") and BACK, and the game's details (SaveDetails) while CONTINUE is
#hovered or focused. BACK, Esc / B close it.
#The layout is in SinglePlayerMenu.tscn.
extends Control

signal new_pressed()
signal continue_pressed()
signal continue_campaign_pressed()
signal closed()

const SaveDetailsScript = preload("res://src/wc/menus/saves/SaveDetails.gd")

func _ready():
	var buttons = {"NewButton": "_on_new", "ContinueButton": "_on_continue", "ContinueCampaignButton": "_on_continue_campaign", "BackButton": "close"}
	for button_name in buttons:
		var button = get_node("%" + button_name)
		button.connect("pressed", self, buttons[button_name])
		button.connect("mouse_entered", button, "grab_focus")
	#the details of what each CONTINUE goes on with, while it is hovered or
	#focused
	for button_name in ["ContinueButton", "ContinueCampaignButton"]:
		var button = get_node("%" + button_name)
		button.connect("focus_entered", self, "_show_details_of", [button_name])
		button.connect("mouse_entered", self, "_show_details_of", [button_name])
		button.connect("focus_exited", self, "_show_details", [false])
		button.connect("mouse_exited", self, "_show_details", [false])

#the details shown for each CONTINUE: [meta, thumbnail path]
var _details := {}

#meta: the current game's save_meta (SaveManager.get_current_meta), empty if
#none. campaign_summary: the saved campaign ("The Rise of Red Skull - next:
#Absorbing Man"), "" if none; campaign_meta / campaign_thumbnail: its details
#(its game in progress, or the campaign screen)
func open(meta: Dictionary, thumbnail_path: String, campaign_summary := "", campaign_meta := {}, campaign_thumbnail := "") -> void:
	_details = {
		"ContinueButton": [meta, thumbnail_path],
		"ContinueCampaignButton": [campaign_meta, campaign_thumbnail],
	}
	var has_game = !meta.empty()
	var has_campaign = campaign_summary != ""
	var continue_button = get_node("%ContinueButton")
	continue_button.visible = has_game
	continue_button.text = "CONTINUE SINGLE SCENARIO" if has_campaign else "CONTINUE"
	get_node("%Summary").visible = has_game
	get_node("%ContinueCampaignButton").visible = has_campaign
	get_node("%CampaignSummary").visible = has_campaign
	get_node("%CampaignSummary").text = campaign_summary
	if has_game:
		get_node("%Summary").text = SaveDetailsScript.summary_text(meta)
	visible = true
	if has_campaign:
		get_node("%ContinueCampaignButton").grab_focus()
		_show_details_of("ContinueCampaignButton")
	else:
		continue_button.grab_focus()
		_show_details_of("ContinueButton")

func _show_details_of(button_name: String) -> void:
	var details = _details.get(button_name, [])
	if !details or !details[0]:
		_show_details(false)
		return
	get_node("%Details").show_save(details[0], details[1])
	_show_details(true)

func close() -> void:
	if !visible:
		return
	visible = false
	emit_signal("closed")

#the details keep their place when hidden: the popup does not change size
func _show_details(value: bool) -> void:
	get_node("%Details").modulate.a = 1.0 if value else 0.0

func _on_new() -> void:
	visible = false
	emit_signal("new_pressed")

func _on_continue_campaign() -> void:
	visible = false
	emit_signal("continue_campaign_pressed")

func _on_continue() -> void:
	visible = false
	emit_signal("continue_pressed")

func _input(event):
	if visible and gamepadHandler.is_ui_cancel_pressed(event):
		get_tree().set_input_as_handled()
		close()
