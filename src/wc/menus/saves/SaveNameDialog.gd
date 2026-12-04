#"New save" (SaveLoadScreen): asks for the save's name. Enter or SAVE
#confirms, Esc or CANCEL cancels. The layout is in SaveNameDialog.tscn.
extends Control

signal confirmed(display_name)
signal cancelled()

func _ready():
	get_node("%SaveButton").connect("pressed", self, "_confirm")
	get_node("%CancelButton").connect("pressed", self, "_cancel")
	get_node("%NameEdit").connect("text_entered", self, "_on_text_entered")
	for button in [get_node("%SaveButton"), get_node("%CancelButton")]:
		button.connect("mouse_entered", button, "grab_focus")

func open(default_name: String) -> void:
	var edit: LineEdit = get_node("%NameEdit")
	edit.text = default_name
	visible = true
	edit.grab_focus()
	edit.select_all()
	edit.caret_position = edit.text.length()

func _confirm() -> void:
	var display_name = get_node("%NameEdit").text.strip_edges()
	if !display_name:
		get_node("%NameEdit").grab_focus()
		return
	visible = false
	emit_signal("confirmed", display_name)

func _cancel() -> void:
	visible = false
	emit_signal("cancelled")

func _on_text_entered(_text) -> void:
	_confirm()

func _input(event):
	if !is_visible_in_tree():
		return
	if gamepadHandler.is_ui_cancel_pressed(event):
		get_tree().set_input_as_handled()
		_cancel()
