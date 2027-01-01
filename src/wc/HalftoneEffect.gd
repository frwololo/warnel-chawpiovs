# Prints halftone dots on its parent's own StyleBox (a Panel or
# PanelContainer: the theme's style, or an override), not on the parent's
# children. Add it as a child node (a plain Node) of the panel: this works on
# panels that have a script of their own. HalftonePanel.gd does it for the
# panel it is attached to.
# The look comes from the theme: the "halftone_*" items of the parent's type
# (or of its theme_type_variation), see themes/comic/comic.tres:
#   colors: halftone_dot_color, halftone_ink_color (the border, left plain)
#   constants: halftone_cell (pixels), halftone_strength (percent)
# Without them, the defaults below. The dots grow from the top left to the
# bottom right.
# It keeps the shader's panel_size up to date. A material already set on the
# parent (halftone_panel.gdshader) is used as it is, for other directions or
# sizes.
# It only runs in the game (no "tool"): in the editor, the material it makes
# would be saved in the scene, and then taken for a custom one
extends Node

const SHADER = preload("res://src/wc/shaders/halftone_panel.gdshader")
const DEFAULT_DOT_COLOR = Color(0.02, 0.02, 0.03)
const DEFAULT_INK_COLOR = Color(0.02, 0.02, 0.03)
const DEFAULT_CELL = 9
const DEFAULT_STRENGTH = 35

var _target: Control = null

func _ready():
	_target = get_parent() as Control
	if !_target:
		return
	var own_material = false
	if !_target.material:
		_target.material = ShaderMaterial.new()
		_target.material.shader = SHADER
		own_material = true
	if !_target.is_connected("resized", self, "_update_size"):
		_target.connect("resized", self, "_update_size")
	if own_material:
		_update_theme()
	_update_size()

func _update_size():
	if _target.material is ShaderMaterial:
		_target.material.set_shader_param("panel_size", _target.rect_size)

func _update_theme():
	var m: ShaderMaterial = _target.material
	m.set_shader_param("dot_color", _theme_color("halftone_dot_color", DEFAULT_DOT_COLOR))
	m.set_shader_param("ink_color", _theme_color("halftone_ink_color", DEFAULT_INK_COLOR))
	m.set_shader_param("cell", float(_theme_constant("halftone_cell", DEFAULT_CELL)))
	m.set_shader_param("strength", _theme_constant("halftone_strength", DEFAULT_STRENGTH) / 100.0)

func _theme_color(item: String, default: Color) -> Color:
	return _target.get_color(item) if _target.has_color(item) else default

func _theme_constant(item: String, default: int) -> int:
	return _target.get_constant(item) if _target.has_constant(item) else default
