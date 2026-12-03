#A small icon showing a value: a background texture (e.g. a heart) with
#a number centered on it, in the font of SideIcons (with a shadow).
#Generic: preload this script, build it with .new(texture_path), then
#set_value().
#Used by HeroPhase (health, cards in hand)
extends Control

const ICON_SIZE := Vector2(32, 32)
#SideIcons' font. cfc.get_font shares one DynamicFont per path and sets its
#size on each call: ask for the same size as SideIcons, and scale the labels
const FONT_PATH := "res://fonts/Bangers-Regular.ttf"
const FONT_SIZE := 32
const LABEL_SCALE := 0.75
const SHADOW_OFFSET := Vector2(2, 2)

var texture_rect: TextureRect
var label: Label
var label_shadow: Label
var _value = null

func _init(texture_path: String = "", tooltip: String = ""):
	rect_min_size = ICON_SIZE
	mouse_filter = Control.MOUSE_FILTER_PASS
	hint_tooltip = tooltip

	texture_rect = TextureRect.new()
	texture_rect.expand = true
	texture_rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	texture_rect.rect_size = ICON_SIZE
	texture_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	if texture_path:
		texture_rect.texture = load(texture_path)
	add_child(texture_rect)

	label_shadow = _new_label(Color8(0, 0, 0))
	add_child(label_shadow)
	label = _new_label(Color8(255, 255, 255))
	add_child(label)

func _new_label(color: Color) -> Label:
	var new_label = Label.new()
	new_label.add_font_override("font", cfc.get_font(FONT_PATH, FONT_SIZE))
	new_label.add_color_override("font_color", color)
	new_label.align = Label.ALIGN_CENTER
	new_label.valign = Label.VALIGN_CENTER
	#the label centers its text itself (align/valign), see _place_labels
	new_label.rect_size = ICON_SIZE
	new_label.rect_pivot_offset = ICON_SIZE / 2
	new_label.rect_scale = Vector2(LABEL_SCALE, LABEL_SCALE)
	new_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return new_label

#only touches the labels (a new text is a new layout) when the value changes
func set_value(value):
	if value == _value:
		return
	_value = value
	var text = str(value)
	label.text = text
	label_shadow.text = text
	_place_labels()

#a label can't be smaller than its text (here often wider/taller than the
#icon), and it grows to the right and bottom: give it its final size,
#centered on the icon, scaled around its own center
func _place_labels():
	for l in [label, label_shadow]:
		var size = l.get_combined_minimum_size()
		size.x = max(size.x, ICON_SIZE.x)
		size.y = max(size.y, ICON_SIZE.y)
		l.rect_size = size
		l.rect_pivot_offset = size / 2
		l.rect_position = (ICON_SIZE - size) / 2
	label_shadow.rect_position += SHADOW_OFFSET
