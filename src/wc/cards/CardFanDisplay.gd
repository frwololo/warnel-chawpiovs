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
# Kiosk mode (kiosk_delay > 0): when the same cards have been shown for
# kiosk_delay seconds, each card is showcased in turn, like a deck being
# browsed: the card on top of the pile (the last one) comes to the middle
# and zooms in while the others fade, then it is tucked to the back of the
# pile (the first place of the fan), the other cards move one place up and
# the next card is showcased. It stops when the cards change (setup), when
# the display is hidden or resized, or with stop_kiosk().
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
#kiosk mode: seconds before it starts (0: never)
export var kiosk_delay := 0.0
#size of the showcased card (at most the size of the display), and
#opacity of the other cards meanwhile
export var kiosk_zoom := 1.25
export var kiosk_fade := 0.45
#seconds: zoom in, showcased, tucked to the back, pause before the next one
export var kiosk_zoom_duration := 0.45
export var kiosk_hold := 1.4
export var kiosk_to_back_duration := 0.6
export var kiosk_pause := 0.15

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
#where each card of the fan goes, in its order: [{"pos", "rotation", "pivot", "size"}]
var _slot_targets := []
var _kiosk_tween: Tween = null
var _kiosk_timer: Timer = null
var _kiosk_active := false
#the cards in their place in the fan during the kiosk mode (the last one
#is the top of the pile)
var _kiosk_order := []
#increased when the kiosk mode stops: callbacks of a previous run do nothing
var _kiosk_run := 0

func _ready():
	_tween = Tween.new()
	add_child(_tween)
	_kiosk_tween = Tween.new()
	add_child(_kiosk_tween)
	_kiosk_timer = Timer.new()
	_kiosk_timer.one_shot = true
	add_child(_kiosk_timer)
	# warning-ignore:return_value_discarded
	_kiosk_timer.connect("timeout", self, "_on_kiosk_timer_timeout")
	# warning-ignore:return_value_discarded
	connect("visibility_changed", self, "_on_visibility_changed")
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
	_kiosk_reset()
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
	_restart_kiosk_timer()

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
			var fan_rotation = t * step_deg * (in_row - 1) / 2.0
			#a horizontal card has its center where a card of the place
			#would have its center (turned around its bottom center)
			var shift = _horizontal_shift(card_h, fan_rotation) if horizontal else Vector2.ZERO
			targets.append({
				"pos": Vector2(i * spacing, row * row_h + t * t * card_h * arc_height_ratio) + shift,
				"shift": shift,
				#a horizontal card turns around its center, the others
				#around their bottom center (the fan)
				"rotation": fan_rotation + (90.0 if horizontal else 0.0),
				#the angle of the place in the fan, for any card (kiosk mode)
				"fan_rotation": fan_rotation,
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
	#resized during the kiosk mode: back to the fan, the kiosk mode starts again later
	if _kiosk_active:
		_kiosk_reset()
		_restart_kiosk_timer()
	_slot_targets = targets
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
		card.rect_scale = Vector2.ONE
		card.modulate = Color.white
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
	if !interactive or !_rest_positions.has(card) or _tween.is_active() or _kiosk_active:
		return
	#Controls have no z_index in Godot 3: the last child is drawn on top
	card.raise()
	card.rect_position = _rest_positions[card] - Vector2(0, card.rect_size.y * hover_rise_ratio)
	emit_signal("card_hovered", card_id)

func _on_card_mouse_exited(card, card_id) -> void:
	if !_rest_positions.has(card) or _tween.is_active() or _kiosk_active:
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

#
# Kiosk mode
#

func is_kiosk_active() -> bool:
	return _kiosk_active

#starts showcasing the cards one after the other (see kiosk_delay)
func start_kiosk() -> void:
	if _kiosk_active or _card_nodes.size() < 2 or _slot_targets.size() != _card_nodes.size():
		return
	if !is_visible_in_tree():
		return
	_kiosk_timer.stop()
	#the fan animation ends now
	_tween.remove_all()
	_kiosk_active = true
	_kiosk_run += 1
	_kiosk_order = _card_nodes.duplicate()
	#during the kiosk mode the cards turn and zoom around their center
	for i in _card_nodes.size():
		var card = _card_nodes[i]
		var slot = _kiosk_slot(i, card)
		card_area.move_child(card, i)
		card.rect_pivot_offset = slot["size"] / 2.0
		card.rect_position = slot["pos"]
		card.rect_rotation = slot["rotation"]
		card.rect_scale = Vector2.ONE
		card.modulate = Color.white
	_kiosk_showcase(_kiosk_run)

#back to the fan (in its order); the kiosk mode starts again after kiosk_delay
func stop_kiosk() -> void:
	var was_active = _kiosk_active
	_kiosk_reset()
	if was_active:
		_queue_layout()
	_restart_kiosk_timer()

func _restart_kiosk_timer() -> void:
	if !_kiosk_timer:
		return
	_kiosk_timer.stop()
	if kiosk_delay > 0 and _card_ids.size() >= 2 and is_visible_in_tree():
		_kiosk_timer.start(kiosk_delay)

func _on_kiosk_timer_timeout() -> void:
	if kiosk_delay > 0:
		start_kiosk()

func _on_visibility_changed() -> void:
	if is_visible_in_tree():
		_restart_kiosk_timer()
	else:
		stop_kiosk()
		if _kiosk_timer:
			_kiosk_timer.stop()

#stops the kiosk animation, the cards back in their order (not in place:
#the caller lays them out)
func _kiosk_reset() -> void:
	if _kiosk_tween:
		_kiosk_tween.remove_all()
	_kiosk_run += 1
	if !_kiosk_active:
		return
	_kiosk_active = false
	_kiosk_order = []
	for i in _card_nodes.size():
		var card = _card_nodes[i]
		if is_instance_valid(card):
			card_area.move_child(card, i)
			card.rect_scale = Vector2.ONE
			card.modulate = Color.white

#a place in the fan, for the card going there (in the kiosk mode the
#cards change places: the place's own card may be horizontal and this one
#not, or the other way round), turning around its center
func _kiosk_slot(index: int, card) -> Dictionary:
	var target: Dictionary = _slot_targets[index]
	var size: Vector2 = target["size"]
	var center: Vector2 = size / 2.0
	var horizontal = _is_card_horizontal(card)
	#as laid out in _compute_targets: a horizontal card turned by 90 degrees
	#more around its center, the others around their bottom center
	var rotation = target["fan_rotation"] + (90.0 if horizontal else 0.0)
	var pivot: Vector2 = center if horizontal else Vector2(size.x / 2.0, size.y)
	var angle = deg2rad(rotation)
	#the place as laid out for a card that is not horizontal
	var place_pos: Vector2 = target["pos"] - target["shift"]
	if horizontal:
		place_pos += _horizontal_shift(size.y, target["fan_rotation"])
	#same picture on screen with the center as pivot
	return {
		"pos": place_pos + (pivot - center) - (pivot - center).rotated(angle),
		"rotation": rotation,
		"size": size,
	}

#a horizontal card turns around its center, the others around their bottom
#center: how much a horizontal card moves to have the center of a card of
#its place, at the place's fan angle
func _horizontal_shift(card_h: float, fan_rotation: float) -> Vector2:
	var angle = deg2rad(fan_rotation)
	return Vector2(card_h / 2.0 * sin(angle), card_h / 2.0 * (1.0 - cos(angle)))

func _is_card_horizontal(card) -> bool:
	var index = _card_nodes.find(card)
	return index >= 0 and index < _card_horizontal.size() and _card_horizontal[index]

#the card on top of the pile comes to the middle of the display and zooms in
func _kiosk_showcase(run: int) -> void:
	if run != _kiosk_run or !_kiosk_active:
		return
	_kiosk_tween.remove_all()
	var count = _kiosk_order.size()
	var card = _kiosk_order[count - 1]
	card.raise()
	var size: Vector2 = card.rect_size
	var horizontal = _is_card_horizontal(card)
	var shown_size = Vector2(size.y, size.x) if horizontal else size
	#as large as kiosk_zoom, at most the size of the display (inside its margins)
	var room = rect_size - Vector2(2, 2) * (content_margin + border_width)
	var zoom = kiosk_zoom
	if shown_size.x > 0 and shown_size.y > 0:
		zoom = min(zoom, min(room.x / shown_size.x, room.y / shown_size.y))
	zoom = max(zoom, 1.0)
	#in the middle of the display (the card area is a part of it)
	var middle = rect_global_position + rect_size / 2.0 - card_area.rect_global_position
	var rotation = 90.0 if horizontal else 0.0
	_kiosk_tween.interpolate_property(card, "rect_position", card.rect_position, middle - size / 2.0,
			kiosk_zoom_duration, Tween.TRANS_BACK, Tween.EASE_OUT)
	_kiosk_tween.interpolate_property(card, "rect_rotation", card.rect_rotation, rotation,
			kiosk_zoom_duration, Tween.TRANS_CUBIC, Tween.EASE_OUT)
	_kiosk_tween.interpolate_property(card, "rect_scale", card.rect_scale, Vector2(zoom, zoom),
			kiosk_zoom_duration, Tween.TRANS_BACK, Tween.EASE_OUT)
	for other in _kiosk_order:
		if other != card:
			_kiosk_tween.interpolate_property(other, "modulate", other.modulate, Color(1, 1, 1, kiosk_fade),
					kiosk_zoom_duration, Tween.TRANS_SINE, Tween.EASE_OUT)
	_kiosk_tween.interpolate_callback(self, kiosk_zoom_duration + kiosk_hold, "_kiosk_phase_done", "_kiosk_to_back", run)
	_kiosk_tween.start()

#the showcased card is tucked under the pile (the first place of the fan)
#while the other cards move one place up: the next one is on top
func _kiosk_to_back(run: int) -> void:
	if run != _kiosk_run or !_kiosk_active:
		return
	_kiosk_tween.remove_all()
	var count = _kiosk_order.size()
	var card = _kiosk_order[count - 1]
	_kiosk_order.pop_back()
	_kiosk_order.push_front(card)
	var out_time = kiosk_to_back_duration * 0.45
	var in_time = kiosk_to_back_duration - out_time
	var first = _kiosk_slot(0, card)
	var size: Vector2 = card.rect_size
	#first out of the pile, above and before its first card...
	var out_pos = first["pos"] - Vector2(size.x * 0.55, size.y * 0.12)
	_kiosk_tween.interpolate_property(card, "rect_position", card.rect_position, out_pos,
			out_time, Tween.TRANS_SINE, Tween.EASE_IN_OUT)
	_kiosk_tween.interpolate_property(card, "rect_scale", card.rect_scale, Vector2.ONE,
			out_time, Tween.TRANS_SINE, Tween.EASE_IN_OUT)
	_kiosk_tween.interpolate_property(card, "rect_rotation", card.rect_rotation, first["rotation"] - 12.0,
			out_time, Tween.TRANS_SINE, Tween.EASE_IN_OUT)
	#...then under the pile, into the first place
	_kiosk_tween.interpolate_callback(self, out_time, "_kiosk_tuck", card, run)
	_kiosk_tween.interpolate_property(card, "rect_position", out_pos, first["pos"],
			in_time, Tween.TRANS_CUBIC, Tween.EASE_OUT, out_time)
	_kiosk_tween.interpolate_property(card, "rect_rotation", first["rotation"] - 12.0, first["rotation"],
			in_time, Tween.TRANS_CUBIC, Tween.EASE_OUT, out_time)
	for i in range(1, count):
		var other = _kiosk_order[i]
		var slot = _kiosk_slot(i, other)
		_kiosk_tween.interpolate_property(other, "rect_position", other.rect_position, slot["pos"],
				kiosk_to_back_duration, Tween.TRANS_CUBIC, Tween.EASE_IN_OUT)
		_kiosk_tween.interpolate_property(other, "rect_rotation", other.rect_rotation, slot["rotation"],
				kiosk_to_back_duration, Tween.TRANS_CUBIC, Tween.EASE_IN_OUT)
		_kiosk_tween.interpolate_property(other, "modulate", other.modulate, Color.white,
				kiosk_to_back_duration, Tween.TRANS_SINE, Tween.EASE_OUT)
	_kiosk_tween.interpolate_callback(self, kiosk_to_back_duration + kiosk_pause, "_kiosk_phase_done", "_kiosk_showcase", run)
	_kiosk_tween.start()

func _kiosk_tuck(card, run: int) -> void:
	if run != _kiosk_run or !_kiosk_active or !is_instance_valid(card):
		return
	card_area.move_child(card, 0)

#the next step runs after the tween is done with its callbacks (a tween
#cannot be changed safely from one of its own callbacks)
func _kiosk_phase_done(next_step: String, run: int) -> void:
	if run != _kiosk_run or !_kiosk_active:
		return
	call_deferred(next_step, run)
