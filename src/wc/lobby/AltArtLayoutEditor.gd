#TEMPORARY tool, only created when the game runs from the Godot editor
#(HeroDeckSelect, TeamSelection): over the hero / alter-ego picture and the
#scenario's villain picture of the team selection,
#positions the side icons, the traits and the portrait area of the art shown,
#and saves them as "_side_icons_meta" and "wc_meta"/"portrait":
# - alternate art: in res://Sets/_alternate_art.json, for that art
# - normal art: in res://Sets/_cdb_patches.json, for the card (the other keys
#   of the card's patch, e.g. "overlay", are kept)
# - "Layout" shows the icons (drawn as SideIcons draws them, semi-transparent)
#   and the portrait area: drag them. Mouse wheel on an icon: scale of
#   all the icons; on the portrait: its size (shift: height only, ctrl: width
#   only)
# - "Save" writes the json (and updates the card data in memory): only the
#   values that differ from the defaults (normal art: the type's defaults;
#   alternate art: the type's defaults, except the portrait: the card's) (a value moved back to its
#   default is removed)
#Icons are in SideIcons units (a CFConst.CARD_SIZE card), the portrait in
#pixels of the image.
extends Control

const JSON_PATH := "res://Sets/_alternate_art.json"
const PATCHES_PATH := "res://Sets/_cdb_patches.json"
const PORTRAIT_COLOR := Color(1, 1, 1, 0.25)
const ICON_SIZE := 38.0

var picture: TextureRect
var card_id := ""
var art_name := ""
var icons := {}        # icon -> Vector2 (card units)
var icon_scale := 1.0
var portrait := Rect2()  # image pixels
var icon_offset := Vector2()  # offsets_by_type_code / _side_icons_meta "offsets" x, y
var traits_center := Vector2()  # SideIcons reference pixels (TRAITS_REFERENCE_SIZE)
#the values without this art's overrides: what is saved only when it differs
var _defaults := {}
var _traits_font_height := 11.0
const TRAITS_SAMPLE := "AVENGER. WEB-WARRIOR."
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

#the card shown changed (HeroDeckSelect.reload_texture,
#TeamSelection.display_scenario_picture)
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
	var default_offsets: Dictionary = side_icons.offsets_by_type_code.get(type_code, {})
	var default_scale = default_offsets.get("scale", 1.0)
	var default_traits = side_icons.get_default_traits_center(type_code)
	_traits_font_height = side_icons.traits_font_height
	side_icons.free()
	#what is edited: the alternate art's values, or the card's (normal art)
	var art = card.get("alt_art", {}).get(art_name, {}) if art_name else card
	var meta = art.get("_side_icons_meta", {})
	if typeof(meta) != TYPE_DICTIONARY:
		meta = {}
	icons = {}
	_icon_sizes = {}
	for icon in defaults:
		var v = meta.get("icons", {}).get(icon, defaults[icon])
		icons[icon] = Vector2(v[0], v[1])
		if v.size() > 3:
			_icon_sizes[icon] = Vector2(v[2], v[3])
	var offsets = meta.get("offsets", {})
	icon_scale = float(offsets.get("scale", default_scale))
	icon_offset = Vector2(offsets.get("x", default_offsets.get("x", 0)), offsets.get("y", default_offsets.get("y", 0)))
	var default_area = Rect2(60, 40, 170, 180) if type_code in ["hero", "alter_ego"] else Rect2(65, 45, 155, 155)
	#an alternate art's portrait defaults to the card's, the card's to the type's
	var card_portrait = _area(card.get("wc_meta", {}).get("portrait", {}), default_area) if art_name else default_area
	portrait = _area(art.get("wc_meta", {}).get("portrait", {}), card_portrait)
	var t = meta.get("traits", {})
	traits_center = Vector2(t.get("x", default_traits.x), t.get("y", default_traits.y))
	var default_icons = {}
	for icon in defaults:
		default_icons[icon] = Vector2(defaults[icon][0], defaults[icon][1])
	_defaults = {
		"icons": default_icons,
		"scale": float(default_scale),
		"portrait": card_portrait,
		"traits": default_traits,
	}
	handles["portrait"] = _handle("portrait", PORTRAIT_COLOR)
	handles["traits"] = _traits_handle()
	for icon in icons:
		handles[icon] = _icon_handle(icon)
	_on_layout_toggled()
	_place_handles()

func _area(p: Dictionary, default_area: Rect2) -> Rect2:
	return Rect2(p.get("x", default_area.position.x), p.get("y", default_area.position.y),
			p.get("w", default_area.size.x), p.get("h", default_area.size.y))

#the traits label with a sample text, in SideIcons' font, on a
#semi-transparent background
func _traits_handle() -> ColorRect:
	var h = ColorRect.new()
	h.color = Color(1, 1, 1, 0.45)
	h.mouse_filter = MOUSE_FILTER_STOP
	h.hint_tooltip = "traits"
	var l = Label.new()
	l.name = "Label"
	l.text = TRAITS_SAMPLE
	l.add_font_override("font", load("res://src/wc/SideIcons.gd").get_traits_font())
	l.add_color_override("font_color", Color(0, 0, 0))
	l.mouse_filter = MOUSE_FILTER_IGNORE
	h.add_child(l)
	h.connect("gui_input", self, "_on_handle_input", ["traits"])
	add_child(h)
	return h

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

#an icon as SideIcons draws it (same texture, expand, keep aspect centered),
#semi-transparent
func _icon_handle(icon) -> TextureRect:
	var h = TextureRect.new()
	h.texture = load(CFConst.PATH_ASSETS + "icons/" + icon + ".png")
	h.expand = true
	h.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	h.modulate = Color(1, 1, 1, 0.55)
	h.mouse_filter = MOUSE_FILTER_STOP
	h.hint_tooltip = icon
	h.connect("gui_input", self, "_on_handle_input", [icon])
	add_child(h)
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

var _icon_sizes := {}
func _icon_size(icon) -> Vector2:
	return _icon_sizes.get(icon, Vector2(ICON_SIZE, ICON_SIZE))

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
		#as SideIcons.set_icons: (x, y) + offset, texture size * scale
		handles[icon].rect_position = r.position + (icons[icon] + icon_offset) * u
		handles[icon].rect_min_size = _icon_size(icon) * icon_scale * u
		handles[icon].rect_size = handles[icon].rect_min_size
	#traits: as SideIcons._update_traits_label, centered on traits_center
	var t = handles["traits"]
	var l: Label = t.get_node("Label")
	var font = l.get_font("font")
	var text_size = font.get_string_size(TRAITS_SAMPLE)
	var ref_scale = _traits_font_height / max(1.0, font.get_height())
	var k_traits = r.size / load("res://src/wc/SideIcons.gd").TRAITS_REFERENCE_SIZE
	l.rect_size = text_size
	l.rect_scale = Vector2.ONE * ref_scale * k_traits
	t.rect_size = text_size * ref_scale * k_traits
	t.rect_position = r.position + traits_center * k_traits - t.rect_size / 2
	var k = _pixels_to_screen()
	handles["portrait"].rect_position = r.position + portrait.position * k
	handles["portrait"].rect_size = portrait.size * k
	_info.text = "%s %s - icons scale %.2f - portrait %d,%d %dx%d - traits %d,%d" % [card_id,
			art_name if art_name else "(normal art)", icon_scale, portrait.position.x,
			portrait.position.y, portrait.size.x, portrait.size.y, traits_center.x, traits_center.y]

func _on_handle_input(event, name) -> void:
	if event is InputEventMouseButton:
		if event.button_index == BUTTON_LEFT:
			_dragging = name if event.pressed else ""
			_drag_offset = handles[name].get_local_mouse_position()
		elif event.pressed and event.button_index in [BUTTON_WHEEL_UP, BUTTON_WHEEL_DOWN]:
			var step = 1 if event.button_index == BUTTON_WHEEL_UP else -1
			if name == "traits":
				pass
			elif name == "portrait":
				var d = Vector2(0 if event.control else 2, 0 if event.shift else 2) * step
				portrait.size += d
				portrait.position -= d / 2
			else:
				var center = icons[name] + _icon_size(name) * icon_scale / 2
				icon_scale = max(0.1, icon_scale + 0.01 * step)
				#keeps the icon under the mouse centered
				icons[name] = center - _icon_size(name) * icon_scale / 2
			_place_handles()
		accept_event()
	elif event is InputEventMouseMotion and _dragging == name:
		var pos = get_local_mouse_position() - _drag_offset - _image_rect().position
		if name == "portrait":
			portrait.position = pos / _pixels_to_screen()
		elif name == "traits":
			var k_traits = _image_rect().size / load("res://src/wc/SideIcons.gd").TRAITS_REFERENCE_SIZE
			traits_center = (pos + handles["traits"].rect_size / 2) / k_traits
		else:
			icons[name] = pos / _units_to_screen() - icon_offset
		_place_handles()
		accept_event()

func _set_or_erase(dict: Dictionary, key, value, erase: bool) -> void:
	if erase:
		dict.erase(key)
	else:
		dict[key] = value

func _on_layout_toggled() -> void:
	var on = _layout_button.pressed
	for h in handles.values():
		h.visible = on
	_save_button.visible = on
	_info.visible = on

func _on_save() -> void:
	var path = JSON_PATH if art_name else PATCHES_PATH
	var data = WCUtils.read_json_file(path)
	if typeof(data) != TYPE_DICTIONARY:
		data = {}
	if !data.has(card_id):
		data[card_id] = {}
	#the alternate art's entry, or the card's patch (normal art)
	var art: Dictionary = data[card_id]
	if art_name:
		if !art.has(art_name):
			art[art_name] = {}
		art = art[art_name]
	#only what differs from the defaults is written (and a value moved back
	#to its default is removed)
	var meta: Dictionary = art.get("_side_icons_meta", {})
	var offsets: Dictionary = meta.get("offsets", {})
	_set_or_erase(offsets, "scale", stepify(icon_scale, 0.01), abs(icon_scale - _defaults["scale"]) < 0.005)
	_set_or_erase(meta, "offsets", offsets, offsets.empty())
	var saved_icons = {}
	var icons_moved = abs(icon_scale - _defaults["scale"]) >= 0.005
	for icon in icons:
		saved_icons[icon] = [stepify(icons[icon].x, 0.1), stepify(icons[icon].y, 0.1)]
		if _icon_sizes.has(icon):
			saved_icons[icon] += [_icon_sizes[icon].x, _icon_sizes[icon].y]
		if icons[icon].distance_to(_defaults["icons"].get(icon, Vector2(-999, -999))) >= 0.05:
			icons_moved = true
	_set_or_erase(meta, "icons", saved_icons, !icons_moved)
	_set_or_erase(meta, "traits", {"x": stepify(traits_center.x, 0.1), "y": stepify(traits_center.y, 0.1)},
			traits_center.distance_to(_defaults["traits"]) < 0.05)
	_set_or_erase(art, "_side_icons_meta", meta, meta.empty())
	var wc_meta: Dictionary = art.get("wc_meta", {})
	var rounded = Rect2(portrait.position.round(), portrait.size.round())
	_set_or_erase(wc_meta, "portrait", {"x": int(rounded.position.x), "y": int(rounded.position.y),
			"w": int(rounded.size.x), "h": int(rounded.size.y)}, rounded == Rect2(_defaults["portrait"].position.round(), _defaults["portrait"].size.round()))
	_set_or_erase(art, "wc_meta", wc_meta, wc_meta.empty())
	if !art_name and art.empty():
		data.erase(card_id)
	var file = File.new()
	if file.open(path, File.WRITE) != OK:
		_info.text = "could not write " + path
		return
	#[x, y] on one line, as the other tools write them
	var one_line = RegEx.new()
	one_line.compile("\\[\\s*(-?[0-9.]+),\\s*(-?[0-9.]+)\\s*\\]")
	file.store_string(one_line.sub(JSON.print(data, "\t"), "[$1, $2]", true) + "\n")
	file.close()
	#the card data in memory too (SideIcons, portraits)
	var card = cfc.get_card_by_id(card_id)
	if card and art_name:
		if !card.has("alt_art"):
			card["alt_art"] = {}
		card["alt_art"][art_name] = art
	elif card:
		for key in ["_side_icons_meta", "wc_meta"]:
			_set_or_erase(card, key, art.get(key), !art.has(key))
	_info.text = "saved %s %s" % [card_id, art_name if art_name else "(normal art)"]
