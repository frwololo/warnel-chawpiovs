# Prints halftone dots on a Panel's or PanelContainer's own StyleBox (the
# theme's, or an override), not on its children. Attach this script to the
# node; the look comes from the theme: the "halftone_*" items of the node's
# type (or of its theme_type_variation), see themes/comic/comic.tres:
#   colors: halftone_dot_color, halftone_ink_color (the border, left plain)
#   constants: halftone_cell (pixels), halftone_strength (percent)
# Without them, the defaults below. The dots grow from the top left to the
# bottom right.
# The script keeps the shader's panel_size up to date. A material set on the
# node (halftone_panel.gdshader) is used as it is, for other directions or
# sizes.
# It only runs in the game (no "tool"): in the editor, the material it makes
# would be saved in the scene, and then taken for a custom one
extends Control

const SHADER = preload("res://src/wc/shaders/halftone_panel.gdshader")
const DEFAULT_DOT_COLOR = Color(0.02, 0.02, 0.03)
const DEFAULT_INK_COLOR = Color(0.02, 0.02, 0.03)
const DEFAULT_CELL = 9
const DEFAULT_STRENGTH = 35

var _own_material := false

func _ready():
	if !material:
		material = ShaderMaterial.new()
		material.shader = SHADER
		_own_material = true
	if !is_connected("resized", self, "_update_size"):
		connect("resized", self, "_update_size")
	_update_theme()
	_update_size()

func _notification(what):
	if what == NOTIFICATION_THEME_CHANGED and is_inside_tree():
		_update_theme()

func _update_size():
	if material is ShaderMaterial:
		material.set_shader_param("panel_size", rect_size)

func _update_theme():
	if !_own_material or !(material is ShaderMaterial):
		return
	material.set_shader_param("dot_color", _theme_color("halftone_dot_color", DEFAULT_DOT_COLOR))
	material.set_shader_param("ink_color", _theme_color("halftone_ink_color", DEFAULT_INK_COLOR))
	material.set_shader_param("cell", float(_theme_constant("halftone_cell", DEFAULT_CELL)))
	material.set_shader_param("strength", _theme_constant("halftone_strength", DEFAULT_STRENGTH) / 100.0)

func _theme_color(item: String, default: Color) -> Color:
	return get_color(item) if has_color(item) else default

func _theme_constant(item: String, default: int) -> int:
	return get_constant(item) if has_constant(item) else default
