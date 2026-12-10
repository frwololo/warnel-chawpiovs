# warning-ignore-all:RETURN_VALUE_DISCARDED

#The stats screen (design doc: "Game log, stats and replay", Local stats):
#shown on top of the current page, from a stats icon (a deck, a hero, a
#villain...):
#	StatsScreen.open_over(self, "deck", signature)
#Tabs Decks / Heroes / Villains / Scenarios; the tab's items on the left
#(most played first, StatsRow), the selected one's stats on the right
#(StatsDetails). "My decks only" (on by default) keeps the decks played on
#this client. Numbers: StatsManager.get_stats().
#A CanvasLayer, so it is drawn above the board. BACK or ui_cancel closes it
#(freed).
#The layout is in StatsScreen.tscn.
extends CanvasLayer

signal closed()

const SCENE_PATH := "res://src/wc/menus/stats/StatsScreen.tscn"
const StatsRowScene = preload("res://src/wc/menus/stats/StatsRow.tscn")
const StatsDetailsScript = preload("res://src/wc/menus/stats/StatsDetails.gd")

#a kind -> its group in StatsManager.get_stats(), and its tab
const KINDS := {
	"deck": "decks",
	"hero": "heroes",
	"villain": "villains",
	"scenario": "scenarios",
}

var kind := "hero"
var local_only := true
var _selected_id := ""
var _tab_group := ButtonGroup.new()
var _row_group := ButtonGroup.new()

#a stats screen added to parent, open on that item (kind: "deck",
#"hero", "villain" or "scenario"; id: a deck signature, a hero code, a
#villain's stage 1 id, a scheme id; "" for the most played)
static func open_over(parent: Node, new_kind := "hero", id := "") -> Node:
	var screen = load(SCENE_PATH).instance()
	parent.add_child(screen)
	screen.open(new_kind, id)
	return screen

func _ready():
	for kind_name in KINDS:
		var tab: Button = _tab(kind_name)
		tab.group = _tab_group
		tab.connect("pressed", self, "_on_tab_pressed", [kind_name])
	get_node("%LocalOnly").connect("toggled", self, "_on_local_only_toggled")
	get_node("%BackButton").connect("pressed", self, "close")

func _unhandled_input(event):
	if event.is_action_pressed("ui_cancel"):
		get_tree().set_input_as_handled()
		close()

#opens on an item; when "my decks only" hides it but the other players'
#decks have it, the filter is off
func open(new_kind := "hero", id := "") -> void:
	kind = new_kind if KINDS.has(new_kind) else "hero"
	_selected_id = str(id)
	local_only = true
	if _selected_id and !_group(true).has(_selected_id) and _group(false).has(_selected_id):
		local_only = false
	get_node("%LocalOnly").set_pressed_no_signal(local_only)
	_tab(kind).pressed = true
	refresh()

func close() -> void:
	emit_signal("closed")
	queue_free()

func _tab(kind_name: String) -> Button:
	return get_node("%" + kind_name.capitalize() + "Tab") as Button

func _group(only_local: bool) -> Dictionary:
	return gameData.stats.get_stats(only_local).get(KINDS[kind], {})

#rebuilds the list (most played first) and selects _selected_id, or the
#first item. An item asked for with no games is listed too, at the end
func refresh() -> void:
	var group = _group(local_only)
	var items = []
	for id in group:
		items.append({"id": id, "name": StatsDetailsScript.item_name(kind, id), "stats": group[id]})
	items.sort_custom(self, "_most_played_first")
	if _selected_id and !group.has(_selected_id):
		items.append({"id": _selected_id, "name": StatsDetailsScript.item_name(kind, _selected_id), "stats": {}})
	var rows = get_node("%Rows")
	for child in rows.get_children():
		rows.remove_child(child)
		child.queue_free()
	var to_select = null
	for item in items:
		var row = StatsRowScene.instance()
		rows.add_child(row)
		row.setup(item["id"], item["name"], StatsDetailsScript.portrait(kind, item["id"]), item["stats"])
		row.group = _row_group
		row.connect("pressed", self, "_select", [item])
		if !to_select or item["id"] == _selected_id:
			to_select = row
	get_node("%EmptyLabel").visible = items.empty()
	get_node("%Details").visible = !items.empty()
	if to_select:
		to_select.pressed = true
		_select(items[to_select.get_index()])
		to_select.call_deferred("grab_focus")
	else:
		_tab(kind).call_deferred("grab_focus")

func _most_played_first(a: Dictionary, b: Dictionary) -> bool:
	var games_a = int(a["stats"].get("games", 0))
	var games_b = int(b["stats"].get("games", 0))
	if games_a != games_b:
		return games_a > games_b
	return a["name"] < b["name"]

func _select(item: Dictionary) -> void:
	_selected_id = item["id"]
	get_node("%Details").show_item(kind, item["id"], item["stats"])

func _on_tab_pressed(kind_name: String) -> void:
	if kind_name == kind:
		return
	kind = kind_name
	_selected_id = ""
	refresh()

func _on_local_only_toggled(pressed: bool) -> void:
	local_only = pressed
	refresh()
