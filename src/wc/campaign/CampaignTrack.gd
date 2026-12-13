# A track of the campaign log (type "track": Sinister Motives' reputation
# track), next to the log on the campaign screen: its nodes, those marked,
# and its boxes (the "milestones" of the log entry), those reached.
#
# One of the campaign screen's side panels (CampaignMenu.PANEL_SCENES: a log
# entry type -> the scene showing it). A side panel has
# show_entry(state, key, definition, player_index): player_index -1 for a
# group entry
extends PanelContainer

const CampaignSteps = preload("res://src/wc/campaign/CampaignSteps.gd")

#{label}: the entry's label, {hero}: the player's hero (player entries)
export var title_format := "{label}"
export var player_title_format := "{label} ({hero})"
#{value}: the nodes marked, {primary}: the nodes of the track before its
#extra small nodes, {max}: all nodes, {extra}: the extra nodes marked
export var value_format := "{value} / {primary}"
export var extra_value_format := "{primary} / {primary} (+{extra})"
export var milestone_format := "{node}. {text}"
#before a box's text: its node is marked, or not yet
export var reached_prefix := "[x] "
export var open_prefix := "[  ] "
export var marked_color := Color(0.85, 0.45, 0.95)
export var unmarked_color := Color(0.35, 0.35, 0.4)
#the ring around a node with boxes
export var milestone_ring_color := Color(1.0, 0.85, 0.3)
#the texts of the boxes: reached (left, right side of the track), not yet
export var left_reached_color := Color(0.6, 0.95, 0.6)
export var right_reached_color := Color(1.0, 0.6, 0.55)
export var open_color := Color(0.6, 0.6, 0.65)
export var node_radius := 9.0
#the extra small nodes after the track's "primary" nodes
export var extra_node_radius := 5.0
export var node_gap := 5.0
#the number under every n-th node (0: none)
export var number_every := 5
export var number_color := Color(0.75, 0.75, 0.8)

onready var title_label: Label = get_node("%TrackTitle")
onready var value_label: Label = get_node("%TrackValue")
onready var track_bar: Control = get_node("%TrackBar")
onready var milestones_label: RichTextLabel = get_node("%TrackMilestones")

var _value := 0
var _max := 0
var _primary := 0
#node -> true: the nodes with boxes
var _milestone_nodes := {}

func _ready():
	track_bar.connect("draw", self, "_draw_track")
	track_bar.connect("resized", self, "_fit_track_height")

func show_entry(state, key: String, definition: Dictionary, player_index := -1):
	var label = str(definition.get("label", key))
	var hero = ""
	if player_index >= 0 and player_index < state.get_player_count():
		hero = cfc.get_card_name_by_id(str(state.players[player_index].get("hero_id", "")))
	var title_text = player_title_format if hero else title_format
	title_label.text = title_text.format({"label": label, "hero": hero})
	_value = state.get_int_value(key, player_index)
	_milestone_nodes.clear()
	var milestones = CampaignSteps.track_milestones_between(definition, 0, 1 << 30)
	var last_node = 0
	for milestone in milestones:
		_milestone_nodes[int(milestone.get("node", 0))] = true
		last_node = int(max(last_node, int(milestone.get("node", 0))))
	_max = int(definition.get("max", max(last_node, _value)))
	_primary = int(definition.get("primary", _max))
	var values = {"value": _value, "primary": _primary, "max": _max, "extra": int(max(0, _value - _primary))}
	value_label.text = (extra_value_format if _value > _primary else value_format).format(values)
	var lines = []
	for milestone in milestones:
		var node = int(milestone.get("node", 0))
		var reached = node <= _value
		var color = open_color
		if reached:
			color = right_reached_color if str(milestone.get("side", "left")) == "right" else left_reached_color
		var text = milestone_format.format({"node": node, "text": str(milestone.get("text", ""))})
		lines.append("[color=#" + color.to_html(false) + "]" + (reached_prefix if reached else open_prefix) + text + "[/color]")
	milestones_label.bbcode_text = PoolStringArray(lines).join("\n")
	_fit_track_height()
	track_bar.update()

#
# The nodes: the primary ones in rows, then the extra small ones
#

#[{"node", "position", "radius"}] for the bar's width
func _layout() -> Array:
	var result = []
	var width = max(track_bar.rect_size.x, node_radius * 4)
	var y = node_radius
	var x = node_radius
	for node in range(1, _primary + 1):
		if x + node_radius > width:
			x = node_radius
			y += node_radius * 2 + node_gap + _number_height()
		result.append({"node": node, "position": Vector2(x, y), "radius": node_radius})
		x += node_radius * 2 + node_gap
	if _max > _primary:
		y += node_radius + _number_height() + node_gap + extra_node_radius
		x = extra_node_radius
		for node in range(_primary + 1, _max + 1):
			if x + extra_node_radius > width:
				x = extra_node_radius
				y += extra_node_radius * 2 + node_gap
			result.append({"node": node, "position": Vector2(x, y), "radius": extra_node_radius})
			x += extra_node_radius * 2 + node_gap
	return result

func _number_height() -> float:
	if number_every <= 0:
		return 0.0
	return track_bar.get_font("font").get_height()

func _fit_track_height():
	var layout = _layout()
	var height = 0.0
	for one in layout:
		height = max(height, one["position"].y + one["radius"])
	height += _number_height() + 2
	if abs(track_bar.rect_min_size.y - height) > 0.5:
		track_bar.rect_min_size.y = height

func _draw_track():
	var font = track_bar.get_font("font")
	for one in _layout():
		var node = one["node"]
		var position: Vector2 = one["position"]
		var radius: float = one["radius"]
		track_bar.draw_circle(position, radius, marked_color if node <= _value else unmarked_color)
		if _milestone_nodes.has(node):
			track_bar.draw_arc(position, radius + 1.5, 0, TAU, 24, milestone_ring_color, 2.0, true)
		if number_every > 0 and node % number_every == 0 and node <= _primary:
			var text = str(node)
			var text_size = font.get_string_size(text)
			track_bar.draw_string(font, position + Vector2(-text_size.x / 2, radius + font.get_ascent()), text, number_color)
