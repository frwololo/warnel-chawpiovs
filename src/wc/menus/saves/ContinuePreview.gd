# warning-ignore-all:RETURN_VALUE_DISCARDED

#The details of what a CONTINUE button goes on with (SaveDetails), in a frame
#tied to the button by a tab (the frame's left side opens onto it).
# - idle: grey frame (the border of the theme's Button "normal" style), the
#   details in black and white, darker
# - hot (the button hovered, or focused with a gamepad): the frame in the
#   color of the Button "hover" style's border, the details as they are
#Only the details are greyed: what is behind (halftones) is left alone.
#Used by the single player menu (scenario, campaign) and the multiplayer
#lobby (game, campaign). The layout is in ContinuePreview.tscn
extends MarginContainer

const GREY_SHADER = preload("res://src/wc/shaders/greyscale.gdshader")

#the tab between the button and the frame: its height (pixels)
export var tab_height := 24.0
#idle: the details' brightness (1: as bright as they are, in black and white)
export(float, 0.0, 1.0) var idle_brightness := 0.6
#a background inside the frame (the theme's panel color), over a busy screen
export var background := false

onready var details = get_node("%Details")

var _button: Control = null
var _hovered := false
var _hot := false
var _grey: ShaderMaterial
#where the button was when the frame was last drawn (it can move, and be
#drawn before the button's container has placed it): redrawn when it changes
var _last_geometry = null

func _ready():
	mouse_filter = MOUSE_FILTER_IGNORE
	_grey = ShaderMaterial.new()
	_grey.shader = GREY_SHADER
	_grey.set_shader_param("brightness", idle_brightness)
	_update_look()

func show_save(meta: Dictionary, thumbnail_path := "") -> void:
	details.show_save(meta, thumbnail_path)
	#the hero portraits are made again by show_save
	_use_parent_material(details)
	_update_look()

#the button it is tied to (null: none); its hover / focus make it hot
func link(button: Control) -> void:
	if _button == button:
		return
	if _button and is_instance_valid(_button):
		for signal_name in ["mouse_entered", "mouse_exited"]:
			if _button.is_connected(signal_name, self, "_on_hover"):
				_button.disconnect(signal_name, self, "_on_hover")
	_button = button
	_hovered = false
	if button:
		button.connect("mouse_entered", self, "_on_hover", [true])
		button.connect("mouse_exited", self, "_on_hover", [false])
		#it can be linked while the mouse is already over it
		_hovered = button.is_visible_in_tree() \
				and button.get_global_rect().has_point(button.get_global_mouse_position())
	_last_geometry = null
	_update_hot()

func _on_hover(value: bool) -> void:
	_hovered = value
	_update_hot()

func _process(_delta):
	if !is_visible_in_tree():
		return
	#the focus with a gamepad (the input can change without a signal)
	_update_hot()
	if _tab_geometry() != _last_geometry:
		update()

func _update_hot() -> void:
	var hot = false
	if _button and is_instance_valid(_button) and _button.is_visible_in_tree():
		hot = _hovered or (_button.has_focus() and !gamepadHandler.is_mouse_input())
	if hot != _hot:
		_hot = hot
		_update_look()

func _update_look() -> void:
	if details:
		details.material = null if _hot else _grey
	update()

func _use_parent_material(node: Node) -> void:
	for child in node.get_children():
		if child is CanvasItem:
			child.use_parent_material = true
		_use_parent_material(child)

#the frame's color and width: the buttons' border (normal / hover)
func _border() -> Array:
	var style = get_stylebox("hover" if _hot else "normal", "Button")
	if style is StyleBoxFlat:
		return [style.border_color, float(style.border_width_left)]
	return [Color(0.55, 0.57, 0.62) if !_hot else Color(0.5, 0.64, 0.9), 3.0]

#[x of the button's right side, y of the tab's center], in local
#coordinates; null without a button
func _tab_geometry():
	if !_button or !is_instance_valid(_button) or !_button.is_visible_in_tree():
		return null
	var rect = _button.get_global_rect()
	#the button's box can be drawn past its rect (the theme's expand margin)
	var style = _button.get_stylebox("normal")
	var right = rect.end.x + (style.expand_margin_right if style else 0.0)
	var inv = get_global_transform().affine_inverse()
	return [inv.xform(Vector2(right, 0)).x, inv.xform(rect.position + rect.size / 2).y]

func _draw():
	var border = _border()
	var color: Color = border[0]
	var width: float = border[1]
	var half = width / 2.0
	var left = half
	var top = half
	var right = rect_size.x - half
	var bottom = rect_size.y - half
	if background:
		var panel = get_stylebox("panel", "PanelContainer")
		if panel is StyleBoxFlat:
			draw_rect(Rect2(Vector2.ZERO, rect_size), panel.bg_color)
	draw_line(Vector2(0, top), Vector2(rect_size.x, top), color, width)
	draw_line(Vector2(right, 0), Vector2(right, rect_size.y), color, width)
	draw_line(Vector2(0, bottom), Vector2(rect_size.x, bottom), color, width)
	var tab = _tab_geometry()
	_last_geometry = tab
	if tab == null or tab[0] > 0:
		draw_line(Vector2(left, 0), Vector2(left, rect_size.y), color, width)
		return
	#the left side opens onto the tab, from the button's right side
	var center = clamp(tab[1], width + tab_height / 2.0, rect_size.y - width - tab_height / 2.0)
	var y0 = center - tab_height / 2.0
	var y1 = center + tab_height / 2.0
	draw_line(Vector2(left, 0), Vector2(left, y0 + half), color, width)
	draw_line(Vector2(left, y1 - half), Vector2(left, rect_size.y), color, width)
	draw_line(Vector2(tab[0], y0), Vector2(left + half, y0), color, width)
	draw_line(Vector2(tab[0], y1), Vector2(left + half, y1), color, width)
