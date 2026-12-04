# warning-ignore-all:RETURN_VALUE_DISCARDED

#SINGLE PLAYER's popup in the main menu (MainMenu), shown when a 1-player
#current game exists: in front of the menu (dimmed), NEW, CONTINUE (with a
#one-line summary of that game under it: "Spider-Man / Rocket Raccoon vs
#Rhino") and BACK, and the game's details (SaveDetails) while CONTINUE is
#hovered or focused. BACK, Esc / B close it.
#The layout is in SinglePlayerMenu.tscn.
extends Control

signal new_pressed()
signal continue_pressed()
signal closed()

const SaveDetailsScript = preload("res://src/wc/menus/saves/SaveDetails.gd")

func _ready():
	var buttons = {"NewButton": "_on_new", "ContinueButton": "_on_continue", "BackButton": "close"}
	for button_name in buttons:
		var button = get_node("%" + button_name)
		button.connect("pressed", self, buttons[button_name])
		button.connect("mouse_entered", button, "grab_focus")
	var continue_button = get_node("%ContinueButton")
	continue_button.connect("focus_entered", self, "_show_details", [true])
	continue_button.connect("mouse_entered", self, "_show_details", [true])
	continue_button.connect("focus_exited", self, "_show_details", [false])
	continue_button.connect("mouse_exited", self, "_show_details", [false])

#meta: the current game's save_meta (SaveManager.get_current_meta)
func open(meta: Dictionary, thumbnail_path: String) -> void:
	get_node("%Summary").text = SaveDetailsScript.summary_text(meta)
	get_node("%Details").show_save(meta, thumbnail_path)
	visible = true
	get_node("%ContinueButton").grab_focus()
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

func _on_continue() -> void:
	visible = false
	emit_signal("continue_pressed")

func _input(event):
	if visible and gamepadHandler.is_ui_cancel_pressed(event):
		get_tree().set_input_as_handled()
		close()
