# Shows the other players' choices: while a player has a SelectionWindow
# (choose cards) or a CardChoices menu (choose an option) open, the other
# clients see
#  - a small read-only panel next to that player's hero zone: who is
#    choosing, the window's title, the cards (selected ones outlined) or
#    the menu options (the one under their mouse outlined)
#  - on their own board, the candidate cards marked: corners for the cards
#    that can be chosen, a full frame for the ones selected so far
#
# Display only: nothing here is game state, and nothing is clickable. The
# whole feature is this file, switched by CFConst.SHOW_REMOTE_CHOICES (see
# VisualCues._ready) and, like all cues, by the "hide_remote_activity"
# setting.
extends "res://src/wc/visual_cues/VisualCue.gd"

const CueAnchors = preload("res://src/wc/visual_cues/CueAnchors.gd")

#at most this many cards are sent and shown
const MAX_CARDS := 24
const THUMB_SIZE := Vector2(36, 50)
const PANEL_WIDTH := 230
const PANEL_MARGIN := 12
#board highlights
const CORNER_LENGTH := 14.0
const LINE_WIDTH := 3.0

#the local SelectionWindow, if one is open (selection_window_opened)
var _local_selection = null

#peer id -> {"panel": Control, "data": last data, "cards": [Card],
# "selected": [Card], "hero_id": int, "last_msec": int, "key": layout key}
var _remote := {}

func _init():
	cue_type = "choice"
	send_interval_msec = 150
	stale_after_msec = 3000

func _ready():
	# warning-ignore:return_value_discarded
	scripting_bus.connect("selection_window_opened", self, "_on_selection_window_opened")

func _on_selection_window_opened(window, _details = {}):
	_local_selection = window

#
# Sending
#

#{"k": "sel", "h": hero id, "t": title, "c": [card guids], "s": [selected guids]}
#{"k": "menu", "h": hero id, "t": title, "i": [options], "f": option under the mouse}
#{"off": 1} when nothing is open
func sample():
	var hero_id = gameData.get_current_local_hero_id()
	var window = _open_selection_window()
	if window:
		var cards = []
		for card in window.card_array:
			if is_instance_valid(card) and cards.size() < MAX_CARDS:
				cards.append(card.get_guid())
		var selected = []
		for card in window.selected_cards:
			if is_instance_valid(card):
				selected.append(card.get_guid())
		return {"k": "sel", "h": hero_id, "t": str(window.window_title), "c": cards, "s": selected}

	var menu = _open_card_choices()
	if menu:
		var options = []
		var focused = -1
		for item in menu.items:
			options.append(str(item.get("display_text", "")))
		var focus_owner = menu.get_focus_owner()
		if focus_owner and focus_owner is Button and menu.is_a_parent_of(focus_owner):
			focused = options.find(focus_owner.text)
		return {"k": "menu", "h": hero_id, "t": str(menu.title), "i": options, "f": focused}

	return {"off": 1}

func _open_selection_window():
	var window = _local_selection
	if !is_instance_valid(window) or !window.is_inside_tree() or !window.is_visible_in_tree():
		return null
	if window.is_cancelled:
		return null
	return window

#the CardChoices menu (src/wc/CardChoices.gd) is put on the board's top layer
func _open_card_choices():
	var board = cfc.NMAP.get("board")
	if !board:
		return null
	var top = board.get_node_or_null("%TopMenuControl")
	if !top:
		return null
	for child in top.get_children():
		if child.has_method("select_by_title") and "items" in child and child.is_visible_in_tree():
			return child
	return null

#
# Receiving
#

func apply(peer_id: int, data: Dictionary) -> void:
	if data.has("off"):
		forget_peer(peer_id)
		return
	var rdata = _remote.get(peer_id, {})
	rdata["hero_id"] = int(data.get("h", 0))
	rdata["last_msec"] = OS.get_ticks_msec()
	rdata["data"] = data
	rdata["cards"] = _cards_from_guids(data.get("c", []))
	rdata["selected"] = _cards_from_guids(data.get("s", []))
	if !rdata.has("panel") or !is_instance_valid(rdata["panel"]):
		rdata["panel"] = _new_panel(peer_id)
		add_child(rdata["panel"])
		rdata["key"] = ""
	_remote[peer_id] = rdata
	_fill_panel(peer_id, rdata)
	update()

func _cards_from_guids(guids) -> Array:
	var result = []
	if typeof(guids) != TYPE_ARRAY:
		return result
	for guid in guids:
		var card = guidMaster.get_object_by_guid(str(guid))
		if is_instance_valid(card):
			result.append(card)
	return result

func _process(_delta):
	var now = OS.get_ticks_msec()
	for peer_id in _remote.keys():
		if now - _remote[peer_id]["last_msec"] > stale_after_msec:
			forget_peer(peer_id)
			continue
		_place_panel(_remote[peer_id])
	if _remote:
		update()

func forget_peer(peer_id: int) -> void:
	var rdata = _remote.get(peer_id)
	if rdata and is_instance_valid(rdata.get("panel")):
		rdata["panel"].queue_free()
	_remote.erase(peer_id)
	update()

func forget_all() -> void:
	for peer_id in _remote.keys():
		forget_peer(peer_id)

#
# Panel (A)
#

func _new_panel(peer_id: int) -> PanelContainer:
	var panel = PanelContainer.new()
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel.rect_min_size = Vector2(PANEL_WIDTH, 0)
	var style = StyleBoxFlat.new()
	style.bg_color = Color(0.08, 0.08, 0.1, 0.88)
	style.border_color = player_color(peer_id)
	style.set_border_width_all(2)
	style.set_corner_radius_all(6)
	style.content_margin_left = 8
	style.content_margin_right = 8
	style.content_margin_top = 6
	style.content_margin_bottom = 8
	panel.add_stylebox_override("panel", style)

	var box = VBoxContainer.new()
	box.name = "Box"
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel.add_child(box)

	var header = Label.new()
	header.name = "Header"
	header.text = tr("LBL_PLAYER_IS_CHOOSING").format({"player": player_name(peer_id)})
	header.add_color_override("font_color", player_color(peer_id))
	box.add_child(header)

	var title = Label.new()
	title.name = "Title"
	title.autowrap = true
	title.rect_min_size = Vector2(PANEL_WIDTH - 16, 0)
	box.add_child(title)

	var content = GridContainer.new()
	content.name = "Content"
	content.columns = int((PANEL_WIDTH - 16) / (THUMB_SIZE.x + 4))
	content.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(content)

	var options = VBoxContainer.new()
	options.name = "Options"
	options.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(options)
	return panel

func _fill_panel(peer_id: int, rdata: Dictionary):
	var panel = rdata["panel"]
	var data = rdata["data"]
	var box = panel.get_node("Box")
	box.get_node("Title").text = str(data.get("t", ""))
	var content: GridContainer = box.get_node("Content")
	var options: VBoxContainer = box.get_node("Options")
	var color = player_color(peer_id)

	#rebuild the children only when the cards or options change
	var key = str(data.get("k", "")) + str(data.get("c", [])) + str(data.get("i", []))
	if key != rdata.get("key", ""):
		rdata["key"] = key
		for child in content.get_children() + options.get_children():
			child.queue_free()
		if data.get("k") == "sel":
			for card in rdata["cards"]:
				content.add_child(_new_thumb(card))
		else:
			for option in data.get("i", []):
				var label = Label.new()
				label.text = str(option)
				label.mouse_filter = Control.MOUSE_FILTER_IGNORE
				options.add_child(label)

	#selection
	if data.get("k") == "sel":
		var i = 0
		for thumb in content.get_children():
			if thumb.is_queued_for_deletion():
				continue
			var card = rdata["cards"][i] if i < rdata["cards"].size() else null
			var style: StyleBoxFlat = thumb.get_stylebox("panel")
			style.border_color = color if card in rdata["selected"] else Color(0, 0, 0, 0)
			i += 1
	else:
		var focused = int(data.get("f", -1))
		var i = 0
		for label in options.get_children():
			if label.is_queued_for_deletion():
				continue
			label.add_color_override("font_color", color if i == focused else Color(0.85, 0.85, 0.85))
			i += 1

func _new_thumb(card) -> PanelContainer:
	var frame = PanelContainer.new()
	frame.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var style = StyleBoxFlat.new()
	style.bg_color = Color(0, 0, 0, 0)
	style.border_color = Color(0, 0, 0, 0)
	style.set_border_width_all(2)
	style.set_corner_radius_all(3)
	style.content_margin_left = 2
	style.content_margin_right = 2
	style.content_margin_top = 2
	style.content_margin_bottom = 2
	frame.add_stylebox_override("panel", style)
	var picture = TextureRect.new()
	picture.mouse_filter = Control.MOUSE_FILTER_IGNORE
	picture.expand = true
	picture.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	picture.rect_min_size = THUMB_SIZE
	#like the other cues: cards in the other player's hand are shown
	picture.texture = card.get_art_texture(true)
	picture.hint_tooltip = card.canonical_name
	frame.add_child(picture)
	return frame

#to the right of the player's hero zone, inside the screen
func _place_panel(rdata: Dictionary):
	var panel = rdata.get("panel")
	if !is_instance_valid(panel):
		return
	var zone = CueAnchors._zone_rect(rdata["hero_id"])
	var screen = get_viewport_rect()
	var position = Vector2(PANEL_MARGIN, screen.size.y / 3)
	if typeof(zone) == TYPE_RECT2:
		position = Vector2(zone.end.x + PANEL_MARGIN, zone.position.y)
	position.x = clamp(position.x, 0, max(0, screen.size.x - panel.rect_size.x))
	position.y = clamp(position.y, 0, max(0, screen.size.y - panel.rect_size.y))
	panel.rect_global_position = position

#
# Board highlights (C)
#

func _draw():
	for peer_id in _remote:
		var rdata = _remote[peer_id]
		if rdata["data"].get("k") != "sel":
			continue
		var color = player_color(peer_id)
		for card in rdata["cards"]:
			if !_is_card_shown(card):
				continue
			var rect = _card_rect(card)
			if card in rdata["selected"]:
				draw_rect(rect, color, false, LINE_WIDTH)
			else:
				_draw_corners(rect, color)

func _draw_corners(rect: Rect2, color: Color):
	var l = min(CORNER_LENGTH, rect.size.x / 3)
	var corners = [
		[rect.position, Vector2(1, 0), Vector2(0, 1)],
		[Vector2(rect.end.x, rect.position.y), Vector2(-1, 0), Vector2(0, 1)],
		[Vector2(rect.position.x, rect.end.y), Vector2(1, 0), Vector2(0, -1)],
		[rect.end, Vector2(-1, 0), Vector2(0, -1)],
	]
	for corner in corners:
		draw_line(corner[0], corner[0] + corner[1] * l, color, LINE_WIDTH)
		draw_line(corner[0], corner[0] + corner[2] * l, color, LINE_WIDTH)

#a card on this client's board (not in a pile or a hidden hand)
func _is_card_shown(card) -> bool:
	if !is_instance_valid(card) or !card.is_visible_in_tree():
		return false
	if !card.get_state_exec() == "board":
		return false
	return get_viewport_rect().has_point(card.global_position)

func _card_rect(card) -> Rect2:
	var size = card.card_size * card.scale
	if card.is_shown_sideways():
		size = Vector2(size.y, size.x)
	var origin = to_local(card.global_position)
	return Rect2(origin, size).grow(2)
