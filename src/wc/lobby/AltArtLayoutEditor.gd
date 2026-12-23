#TEMPORARY tool, only created when the game runs from the Godot editor
#(HeroDeckSelect): over the hero / alter-ego picture of the team selection,
#positions the side icons and the portrait area of the alternate art shown,
#and saves them in res://Sets/_alternate_art.json ("_side_icons_meta" and
#"wc_meta"/"portrait" of that art).
# - "Layout" shows the handles: drag them. Mouse wheel on an icon: scale of
#   all the icons; on the portrait: its size (shift: height only, ctrl: width
#   only)
# - "Save" writes the json (and updates the card data in memory)
#Icons are in SideIcons units (a CFConst.CARD_SIZE card), the portrait in
#pixels of the image.
extends Control

const JSON_PATH := "res://Sets/_alternate_art.json"
const ICON_COLORS := {
	"thwart": Color(0.2, 0.4, 1, 0.6),
	"attack": Color(1, 0.15, 0.15, 0.6),
	"defense": Color(0.1, 0.8, 0.2, 0.6),
	"recover": Color(1, 0.8, 0, 0.6),
	"heart": Color(1, 0.4, 0.7, 0.6),
}
const PORTRAIT_COLOR := Color(1, 1, 1, 0.25)
const ICON_SIZE := 38.0

var picture: TextureRect
var card_id := ""
var art_name := ""
var icons := {}        # icon -> Vector2 (card units)
var icon_scale := 1.0
var portrait := Rect2()  # image pixels
var handles := {}
var _dragging := ""
var _drag_offset := Vector2()
var _layout_button: Button
var _save_button: Button
var _info: Label

func setup(_picture: TextureRect) -> void:
	picture = _picture
	anchor_right = 1
	anchor_bottom = 1
	mouse_filter = MOUSE_FILTER_IGNORE
	_layout_button = _button("Layout", Vector2(4, 4), "_on_layout_toggled")
	_layout_button.toggle_mode = true
	_save_button = _button("Save", Vector2(70, 4), "_on_save")
	_info = Label.new()
	_info.rect_position = Vector2(4, 30)
	_info.add_color_override("font_color", Color(1, 1, 0))
	_info.add_color_override("font_color_shadow", Color(0, 0, 0))
	add_child(_info)
	connect("resized", self, "_place_handles")

func _button(text, pos, method) -> Button:
	var b = Button.new()
	b.text = text
	b.rect_position = pos
	b.connect("pressed", self, method)
	add_child(b)
	return b

#the card shown changed (HeroDeckSelect.reload_texture)
func refresh(_card_id) -> void:
	card_id = str(_card_id) if _card_id else ""
	art_name = cfc.get_selected_alt_art(card_id) if card_id else ""
	for h in handles.values():
		h.queue_free()
	handles = {}
	var card = cfc.get_card_by_id(card_id) if card_id else null
	visible = card != null
	if !card:
		return
	var type_code = card.get("type_code", "")
	var side_icons = load("res://src/wc/SideIcons.gd").new()
	var defaults: Dictionary = side_icons.icons_by_type_code.get(type_code, {})
	var default_scale = side_icons.offsets_by_type_code.get(type_code, {}).get("scale", 1.0)
	side_icons.free()
	var art = card.get("alt_art", {}).get(art_name, {}) if art_name else {}
	var meta = art.get("_side_icons_meta", {})
	icons = {}
	for icon in defaults:
		var v = meta.get("icons", {}).get(icon, defaults[icon])
		icons[icon] = Vector2(v[0], v[1])
	icon_scale = float(meta.get("offsets", {}).get("scale", default_scale))
	var p = cfc.get_wc_meta(card_id).get("portrait", {})
	var default_area = Rect2(60, 40, 170, 180) if type_code in ["hero", "alter_ego"] else Rect2(65, 45, 155, 155)
	portrait = Rect2(p.get("x", default_area.position.x), p.get("y", default_area.position.y),
			p.get("w", default_area.size.x), p.get("h", default_area.size.y))
	for icon in icons:
		handles[icon] = _handle(icon, ICON_COLORS.get(icon, Color(1, 1, 1, 0.6)))
	handles["portrait"] = _handle("portrait", PORTRAIT_COLOR)
	_on_layout_toggled()
	_place_handles()

func _handle(name, color) -> ColorRect:
	var h = ColorRect.new()
	h.color = color
	h.mouse_filter = MOUSE_FILTER_STOP
	var l = Label.new()
	l.text = name.substr(0, 3).to_upper() if name != "portrait" else "PORTRAIT"
	l.add_color_override("font_color_shadow", Color(0, 0, 0))
	l.mouse_filter = MOUSE_FILTER_IGNORE
	h.add_child(l)
	h.connect("gui_input", self, "_on_handle_input", [name])
	add_child(h)
	if name == "portrait":
		move_child(h, 0)
	return h

#where the image is drawn in the picture (stretch mode "keep aspect covered")
func _image_rect() -> Rect2:
	var tex = picture.texture if picture else null
	if !tex:
		return Rect2(Vector2(), rect_size)
	var ts = tex.get_size()
	var s = max(rect_size.x / ts.x, rect_size.y / ts.y) if picture.stretch_mode == TextureRect.STRETCH_KEEP_ASPECT_COVERED \
			else min(rect_size.x / ts.x, rect_size.y / ts.y)
	var ds = ts * s
	return Rect2((rect_size - ds) / 2, ds)

func _units_to_screen() -> Vector2:
	return _image_rect().size / CFConst.CARD_SIZE

func _pixels_to_screen() -> float:
	var tex = picture.texture if picture else null
	return _image_rect().size.x / tex.get_size().x if tex else 1.0

func _place_handles() -> void:
	if !handles:
		return
	var r = _image_rect()
	var u = _units_to_screen()
	for icon in icons:
		handles[icon].rect_position = r.position + icons[icon] * u
		handles[icon].rect_size = Vector2(ICON_SIZE, ICON_SIZE) * icon_scale * u
	var k = _pixels_to_screen()
	handles["portrait"].rect_position = r.position + portrait.position * k
	handles["portrait"].rect_size = portrait.size * k
	_info.text = "%s %s - icons scale %.2f - portrait %d,%d %dx%d" % [card_id, art_name if art_name else "(normal art: not saved)",
			icon_scale, portrait.position.x, portrait.position.y, portrait.size.x, portrait.size.y]

func _on_handle_input(event, name) -> void:
	if event is InputEventMouseButton:
		if event.button_index == BUTTON_LEFT:
			_dragging = name if event.pressed else ""
			_drag_offset = handles[name].get_local_mouse_position()
		elif event.pressed and event.button_index in [BUTTON_WHEEL_UP, BUTTON_WHEEL_DOWN]:
			var step = 1 if event.button_index == BUTTON_WHEEL_UP else -1
			if name == "portrait":
				var d = Vector2(0 if event.control else 2, 0 if event.shift else 2) * step
				portrait.size += d
				portrait.position -= d / 2
			else:
				var center = icons[name] + Vector2(ICON_SIZE, ICON_SIZE) * icon_scale / 2
				icon_scale = max(0.1, icon_scale + 0.01 * step)
				#keeps the icon under the mouse centered
				icons[name] = center - Vector2(ICON_SIZE, ICON_SIZE) * icon_scale / 2
			_place_handles()
		accept_event()
	elif event is InputEventMouseMotion and _dragging == name:
		var pos = get_local_mouse_position() - _drag_offset - _image_rect().position
		if name == "portrait":
			portrait.position = pos / _pixels_to_screen()
		else:
			icons[name] = pos / _units_to_screen()
		_place_handles()
		accept_event()

func _on_layout_toggled() -> void:
	var on = _layout_button.pressed
	for h in handles.values():
		h.visible = on
	_save_button.visible = on
	_info.visible = on

func _on_save() -> void:
	if !art_name:
		_info.text = "normal art shown: choose an alternate art to save"
		return
	var data = WCUtils.read_json_file(JSON_PATH)
	if typeof(data) != TYPE_DICTIONARY:
		data = {}
	if !data.has(card_id):
		data[card_id] = {}
	if !data[card_id].has(art_name):
		data[card_id][art_name] = {}
	var art: Dictionary = data[card_id][art_name]
	var meta: Dictionary = art.get("_side_icons_meta", {})
	var offsets: Dictionary = meta.get("offsets", {})
	offsets["scale"] = stepify(icon_scale, 0.01)
	meta["offsets"] = offsets
	var saved_icons = {}
	for icon in icons:
		saved_icons[icon] = [stepify(icons[icon].x, 0.1), stepify(icons[icon].y, 0.1)]
	meta["icons"] = saved_icons
	art["_side_icons_meta"] = meta
	var wc_meta: Dictionary = art.get("wc_meta", {})
	wc_meta["portrait"] = {"x": int(round(portrait.position.x)), "y": int(round(portrait.position.y)),
			"w": int(round(portrait.size.x)), "h": int(round(portrait.size.y))}
	art["wc_meta"] = wc_meta
	var file = File.new()
	if file.open(JSON_PATH, File.WRITE) != OK:
		_info.text = "could not write " + JSON_PATH
		return
	#[x, y] on one line, as the other tools write them
	var one_line = RegEx.new()
	one_line.compile("\\[\\s*(-?[0-9.]+),\\s*(-?[0-9.]+)\\s*\\]")
	file.store_string(one_line.sub(JSON.print(data, "\t"), "[$1, $2]", true) + "\n")
	file.close()
	#the card data in memory too (SideIcons, portraits)
	var card = cfc.get_card_by_id(card_id)
	if card:
		if !card.has("alt_art"):
			card["alt_art"] = {}
		card["alt_art"][art_name] = art
	_info.text = "saved %s %s" % [card_id, art_name]
