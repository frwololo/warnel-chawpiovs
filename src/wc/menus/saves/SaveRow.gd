#One save in the list of the save/load screen (SaveLoadScreen): its name,
#its number of players (multiplayer only) and its date. A toggle button:
#the screen puts all rows in one ButtonGroup, the pressed one is selected.
#Selected with a click (not on hover), double click: activated (the screen
#loads it, or asks to overwrite it).
#The layout is in SaveRow.tscn.
extends Button

signal activated()

const SaveDetailsScript = preload("res://src/wc/menus/saves/SaveDetails.gd")

#the save's SaveManager save_meta ("base" is its file)
var save_meta := {}

func _gui_input(event):
	if event is InputEventMouseButton and event.pressed and event.doubleclick \
			and event.button_index == BUTTON_LEFT:
		emit_signal("activated")

func setup(meta: Dictionary) -> void:
	save_meta = meta
	get_node("%Name").text = str(meta.get("name", ""))
	var players = int(meta.get("players", 1))
	get_node("%Players").text = tr("{n}P").format({"n": players}) if players > 1 else ""
	get_node("%Date").text = SaveDetailsScript.format_date(int(meta.get("created", 0)))
