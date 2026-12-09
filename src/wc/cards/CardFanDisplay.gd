# Displays a set of cards fanned out like a hand: slightly rotated along an
# arc and overlapping, inside a dark rounded panel with a white border, with
# an optional title, subtitle and buttons.
#
# Works from full screen down to a small side panel: the card size, the
# overlap and the number of rows are computed from the space available.
# When the cards would overlap too much on one row, they wrap into more rows.
#
# Usage:
#	var fan = preload("res://src/wc/cards/CardFanDisplay.tscn").instance()
#	parent.add_child(fan)
#	fan.setup(["01094", "01095"], "Title", "Subtitle")
#	fan.add_button("Decline", "decline")
#	fan.connect("button_pressed", self, "_on_fan_button")
#
# Cards can be card ids (the canonical id, e.g. "01094") or card objects
# (WCCard): their id is used.
class_name CardFanDisplay
extends PanelContainer

signal card_clicked(card_id)
signal card_hovered(card_id)
signal card_unhovered(card_id)
signal button_pressed(button_id)

const CARD_ASPECT := 419.0 / 300.0 #height / width of a card picture

export var background_color := Color(0.05, 0.06, 0.09, 0.92) setget set_background_color
export var border_color := Color(1, 1, 1, 1) setget set_border_color
export var border_width := 2 setget set_border_width
export var corner_radius := 14 setget set_corner_radius
export var content_margin := 12 setget set_content_margin
#largest card height, in pixels (a card picture is 300x419)
export var max_card_height := 419.0
#rows: by default (0) the number of rows giving the largest cards.
#max_rows 1: always a single row (the cards overlap more, or get smaller).
#max_cards_per_row: more rows rather than more cards in a row
export var max_rows := 0
export var max_cards_per_row := 0
#smallest visible part of a card under the next one, as a ratio of its width
export var min_visible_ratio := 0.22
#overlap between cards when there is plenty of room (0: side by side)
export var preferred_overlap := 0.3
#rotation between two neighbour cards, and for the whole row at most
export var degrees_per_card := 4.0
export var max_total_degrees := 24.0
#how far the cards at the ends of a row sink, as a ratio of the card height
export var arc_height_ratio := 0.06
#hovered cards rise and come to the front
export var hover_rise_ratio := 0.08
#fan out animation when the cards are set: duration, and delay between cards
export var fan_duration := 0.35
export var fan_stagger := 0.025
#false: display only (no click, no hover, mouse goes through)
export var interactive := true setget set_interactive

onready var title_label: Label = get_node("%Title")
onready var subtitle_label: Label = get_node("%Subtitle")
onready var card_area: Control = get_node("%CardArea")
onready var buttons_box: HBoxContainer = get_node("%Buttons")

var _card_ids := []
#per card: true for a horizontal card (schemes): shown turned by 90 degrees
var _card_horizontal := []
var _card_nodes := []
var _rest_positions := {}
var _style: StyleBoxFlat = null
var _pending_title := ""
var _pending_subtitle := ""
var _layout_queued := false
var _animate_next := false
var _tween: Tween = null

func _ready():
	_tween = Tween.new()
	add_child(_tween)
	_style = StyleBoxFlat.new()
	_apply_style()
	add_stylebox_override("panel", _style)
	# warning-ignore:return_value_discarded
	card_area.connect("resized", self, "_queue_layout")
	set_title(_pending_title)
	set_subtitle(_pending_subtitle)
	_update_buttons_visibility()
	set_interactive(interactive)
	if _card_ids:
		_rebuild_cards()

# cards: Array of card ids or card objects
func setup(cards: Array, title := "", subtitle := "") -> void:
	_card_ids = []
	_card_horizontal = []
	for card in cards:
		var card_id = _to_card_id(card)
		if card_id:
			_card_ids.append(card_id)
			_card_horizontal.append(_is_horizontal(card, card_id))
	set_title(title)
	set_subtitle(subtitle)
	if is_inside_tree() and card_area:
		_rebuild_cards()

func get_card_ids() -> Array:
	return _card_ids.duplicate()

func clear() -> void:
	setup([], "", "")
	clear_buttons()

func set_title(value: String) -> void:
	_pending_title = value
	if title_label:
		title_label.text = value
		title_label.visible = value != ""

func set_subtitle(value: String) -> void:
	_pending_subtitle = value
	if subtitle_label:
		subtitle_label.text = value
		subtitle_label.visible = value != ""

#adds a button below the cards; pressing it emits button_pressed(button_id)
func add_button(text: String, button_id = null) -> Button:
	var button := Button.new()
	button.text = text
	button.focus_mode = Control.FOCUS_ALL
	# warning-ignore:return_value_discarded
	button.connect("pressed", self, "_on_button_pressed", [button_id if button_id != null else text])
	buttons_box.add_child(button)
	_update_buttons_visibility()
	return button

func clear_buttons() -> void:
	for child in buttons_box.get_children():
		buttons_box.remove_child(child)
		child.queue_free()
	_update_buttons_visibility()

#
# Style
#

func set_background_color(value: Color) -> void:
	background_color = value
	_apply_style()

func set_border_color(value: Color) -> void:
	border_color = value
	_apply_style()

func set_border_width(value: int) -> void:
	border_width = value
	_apply_style()

func set_corner_radius(value: int) -> void:
	corner_radius = value
	_apply_style()

func set_content_margin(value: int) -> void:
	content_margin = value
	_apply_style()

func set_interactive(value: bool) -> void:
	interactive = value
	mouse_filter = Control.MOUSE_FILTER_STOP if interactive else Control.MOUSE_FILTER_IGNORE
	for card in _card_nodes:
		if is_instance_valid(card):
			card.mouse_filter = Control.MOUSE_FILTER_STOP if interactive else Control.MOUSE_FILTER_IGNORE

func _apply_style() -> void:
	if !_style:
		return
	_style.bg_color = background_color
	_style.border_color = border_color
	_style.set_border_width_all(border_width)
	_style.set_corner_radius_all(corner_radius)
	_style.content_margin_left = content_margin
	_style.content_margin_right = content_margin
	_style.content_margin_top = content_margin
	_style.content_margin_bottom = content_margin
	_style.anti_aliasing = true
	update()

func _update_buttons_visibility() -> void:
	if buttons_box:
		buttons_box.visible = buttons_box.get_child_count() > 0

#
# Cards
#

#horizontal cards (main and side schemes, CFConst.FORCE_HORIZONTAL_CARDS):
#their picture is stored portrait, it is turned by 90 degrees to be read
func _is_horizontal(card, card_id: String) -> bool:
	if typeof(card) == TYPE_OBJECT and is_instance_valid(card) and "_horizontal" in card:
		return bool(card._horizontal)
	var card_data = cfc.get_card_by_id(card_id)
	if card_data:
		return bool(card_data.get("_horizontal", false))
	return false

func _to_card_id(card) -> String:
	match typeof(card):
		TYPE_STRING:
			return card
		TYPE_OBJECT:
			if !is_instance_valid(card):
				return ""
			if "canonical_id" in card and card.canonical_id:
				return card.canonical_id
			if "properties" in card:
				return str(card.properties.get("_code", ""))
	return ""

func _rebuild_cards() -> void:
	if _tween:
		_tween.remove_all()
	for card in _card_nodes:
		if is_instance_valid(card):
			card_area.remove_child(card)
			card.queue_free()
	_card_nodes = []
	_rest_positions = {}
	for card_id in _card_ids:
		var card := SimpleCardDisplay.new()
		card_area.add_child(card)
		card.load_card(card_id)
		card.mouse_filter = Control.MOUSE_FILTER_STOP if interactive else Control.MOUSE_FILTER_IGNORE
		# warning-ignore:return_value_discarded
		card.connect("mouse_entered", self, "_on_card_mouse_entered", [card, card_id])
		# warning-ignore:return_value_discarded
		card.connect("mouse_exited", self, "_on_card_mouse_exited", [card, card_id])
		# warning-ignore:return_value_discarded
		card.connect("pressed", self, "_on_card_pressed", [card_id])
		_card_nodes.append(card)
	_animate_next = true
	_queue_layout()

func _queue_layout() -> void:
	if _layout_queued:
		return
	_layout_queued = true
	call_deferred("_layout_cards")

#number of rows and card size that give the largest cards in the area
func _compute_grid(count: int, area: Vector2) -> Dictionary:
	var best = {"rows": 1, "per_row": count, "height": 0.0}
	if count <= 0 or area.x <= 0 or area.y <= 0:
		return best
	#the rows allowed by max_rows / max_cards_per_row (max_rows wins)
	var last_rows = count if max_rows <= 0 else min(max_rows, count)
	var first_rows = 1
	if max_cards_per_row > 0:
		first_rows = int(ceil(float(count) / max_cards_per_row))
	first_rows = int(clamp(first_rows, 1, last_rows))
	best["rows"] = first_rows
	best["per_row"] = int(ceil(float(count) / first_rows))
	for rows in range(first_rows, last_rows + 1):
		var per_row = int(ceil(float(count) / rows))
		#room for the rotation and the arc of each row
		var height_by_rows = area.y / (rows * (1.0 + arc_height_ratio + hover_rise_ratio))
		var width_needed_ratio = 1.0 + (per_row - 1) * min_visible_ratio
		var height_by_width = (area.x / width_needed_ratio) * CARD_ASPECT * 0.92
		var height = min(min(height_by_rows, height_by_width), max_card_height)
		if height > best["height"]:
			best = {"rows": rows, "per_row": per_row, "height": height}
		elif rows > first_rows:
			#more rows only make the cards smaller from here on
			break
	return best

#where each card goes for a card height: [{"pos", "rotation", "size"}]
#avail_width: the width the cards of a row can spread over
func _compute_targets(card_h: float, rows: int, per_row: int, avail_width: float) -> Array:
	var targets = []
	var count = _card_nodes.size()
	var card_w: float = card_h / CARD_ASPECT
	var row_h = card_h * (1.0 + arc_height_ratio + hover_rise_ratio)
	var index = 0
	for row in rows:
		var in_row = min(per_row, count - index)
		var spacing = card_w * (1.0 - preferred_overlap)
		if in_row > 1:
			spacing = max(0.0, min(spacing, (avail_width - card_w) / (in_row - 1)))
		var step_deg = degrees_per_card
		if in_row > 1 and step_deg * (in_row - 1) > max_total_degrees:
			step_deg = max_total_degrees / (in_row - 1)
		for i in in_row:
			#-1 (left end) to 1 (right end)
			var t = 0.0 if in_row == 1 else (float(i) / (in_row - 1)) * 2.0 - 1.0
			var horizontal = index < _card_horizontal.size() and _card_horizontal[index]
			targets.append({
				"pos": Vector2(i * spacing, row * row_h + t * t * card_h * arc_height_ratio),
				#a horizontal card turns around its center, the others
				#around their bottom center (the fan)
				"rotation": t * step_deg * (in_row - 1) / 2.0 + (90.0 if horizontal else 0.0),
				"pivot": Vector2(card_w / 2.0, card_h / 2.0 if horizontal else card_h),
				"size": Vector2(card_w, card_h),
			})
			index += 1
	return targets

#bounding box of the cards once rotated (around their bottom center), with
#the room a hovered card needs to rise
func _targets_bounds(targets: Array) -> Rect2:
	var bounds = null
	for target in targets:
		var size: Vector2 = target["size"]
		var pivot: Vector2 = target["pos"] + target["pivot"]
		var angle = deg2rad(target["rotation"])
		var rise = Vector2(0, -size.y * hover_rise_ratio)
		for corner in [Vector2(0, 0), Vector2(size.x, 0), Vector2(0, size.y), size]:
			var point: Vector2 = pivot + (target["pos"] + corner - pivot).rotated(angle)
			for p in [point, point + rise]:
				if bounds == null:
					bounds = Rect2(p, Vector2.ZERO)
				else:
					bounds = bounds.expand(p)
	return bounds if bounds != null else Rect2()

func _layout_cards() -> void:
	_layout_queued = false
	if !card_area:
		return
	var count = _card_nodes.size()
	if !count:
		return
	var area: Vector2 = card_area.rect_size
	if area.x <= 0 or area.y <= 0:
		return
	var grid = _compute_grid(count, area)
	var card_h: float = grid["height"]
	if card_h <= 0:
		return
	var rows: int = grid["rows"]
	var per_row: int = grid["per_row"]
	#the rotation, the arc and the hover rise make the fan larger than the
	#cards: the cards overlap more, and get smaller, until it fits
	var avail_width = area.x
	var targets = _compute_targets(card_h, rows, per_row, avail_width)
	var bounds = _targets_bounds(targets)
	for _i in 10:
		if bounds.size.x <= area.x + 0.5 and bounds.size.y <= area.y + 0.5:
			break
		if bounds.size.y > area.y:
			card_h *= area.y / bounds.size.y * 0.99
		if bounds.size.x > area.x:
			avail_width -= bounds.size.x - area.x + 0.5
			#no more overlap possible (or the cards are too large): smaller
			var card_w = card_h / CARD_ASPECT
			if avail_width < card_w or (per_row > 1 and (avail_width - card_w) / (per_row - 1) < card_w * min_visible_ratio * 0.5):
				card_h *= area.x / bounds.size.x * 0.99
		targets = _compute_targets(card_h, rows, per_row, avail_width)
		bounds = _targets_bounds(targets)
	#centered in the area
	var offset = (area - bounds.size) / 2.0 - bounds.position
	for target in targets:
		target["pos"] += offset
	_apply_targets(targets, area)

func _apply_targets(targets: Array, area: Vector2) -> void:
	var animate = _animate_next
	_animate_next = false
	var was_animating = _tween.is_active()
	#remove_all, not stop_all: stopped interpolations stay in the tween and
	#start() runs them again, on cards that may have been freed since
	_tween.remove_all()
	_rest_positions = {}
	for i in targets.size():
		var card: SimpleCardDisplay = _card_nodes[i]
		var target = targets[i]
		var size: Vector2 = target["size"]
		card.set_card_size(size)
		card.rect_pivot_offset = target["pivot"]
		_rest_positions[card] = target["pos"]
		if animate:
			#all the cards start in a pile in the middle, then fan out
			card.rect_position = (area - size) / 2.0
			card.rect_rotation = 0.0
		if animate or was_animating:
			var delay = i * fan_stagger if animate else 0.0
			_tween.interpolate_property(card, "rect_position", card.rect_position, target["pos"],
					fan_duration, Tween.TRANS_CUBIC, Tween.EASE_OUT, delay)
			_tween.interpolate_property(card, "rect_rotation", card.rect_rotation, target["rotation"],
					fan_duration, Tween.TRANS_CUBIC, Tween.EASE_OUT, delay)
		else:
			card.rect_position = target["pos"]
			card.rect_rotation = target["rotation"]
	if animate or was_animating:
		_tween.start()

func _on_card_mouse_entered(card, card_id) -> void:
	if !interactive or !_rest_positions.has(card) or _tween.is_active():
		return
	#Controls have no z_index in Godot 3: the last child is drawn on top
	card.raise()
	card.rect_position = _rest_positions[card] - Vector2(0, card.rect_size.y * hover_rise_ratio)
	emit_signal("card_hovered", card_id)

func _on_card_mouse_exited(card, card_id) -> void:
	if !_rest_positions.has(card) or _tween.is_active():
		return
	#back to its place in the fan (the cards are drawn in their order)
	var index = _card_nodes.find(card)
	if index >= 0:
		card_area.move_child(card, index)
	card.rect_position = _rest_positions[card]
	emit_signal("card_unhovered", card_id)

func _on_card_pressed(card_id) -> void:
	if interactive:
		emit_signal("card_clicked", card_id)

func _on_button_pressed(button_id) -> void:
	emit_signal("button_pressed", button_id)
