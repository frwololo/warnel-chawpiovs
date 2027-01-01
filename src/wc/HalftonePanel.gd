# Prints halftone dots on the Panel's or PanelContainer's own StyleBox it is
# attached to, not on its children (see HalftoneEffect.gd: the look comes
# from the theme's "halftone_*" items). For a panel that has a script of its
# own, add a HalftoneEffect node as its child instead
extends Control

const HalftoneEffect = preload("res://src/wc/HalftoneEffect.gd")

func _ready():
	var effect = HalftoneEffect.new()
	effect.name = "HalftoneEffect"
	add_child(effect)
