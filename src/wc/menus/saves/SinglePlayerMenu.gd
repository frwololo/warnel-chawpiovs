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
	var continue_button = get_node("%ContinueButton")
	continue_button.connect("focus_entered", self, "_show_details", [true])
	continue_button.connect("mouse_entered", self, "_show_details", [true])
	continue_button.connect("focus_exited", self, "_show_details", [false])
	continue_button.connect("mouse_exited", self, "_show_details", [false])

#meta: the current game's save_meta (SaveManager.get_current_meta), empty if
#none. campaign_summary: the saved campaign ("The Rise of Red Skull - next:
#Absorbing Man"), "" if none
func open(meta: Dictionary, thumbnail_path: String, campaign_summary := "") -> void:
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
		get_node("%Details").show_save(meta, thumbnail_path)
	visible = true
	if has_campaign:
		get_node("%ContinueCampaignButton").grab_focus()
		_show_details(false)
	else:
		continue_button.grab_focus()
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
