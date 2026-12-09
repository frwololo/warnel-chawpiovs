# A CheckBox whose tooltip is drawn above the board overlays.
#
# Godot 3 adds a tooltip under the topmost Control of its owner (here the
# StackEventDisplay's Control), top level, at z_index 0 in the board's
# canvas: it is hidden by what is drawn above the cards (a StackEventDisplay,
# at CFConst.Z_INDEX_ANNOUNCER).
# The tooltip made here looks like the default one (a TooltipPanel with a
# TooltipLabel: a custom tooltip is not put in a panel by Godot 3) and is
# raised above everything.
# Used by the OK checkbox of StackEventDisplay ("Don't show this tip again").
extends CheckBox

func _make_custom_tooltip(for_text):
	var panel = PanelContainer.new()
	panel.add_stylebox_override("panel", get_stylebox("panel", "TooltipPanel"))
	var label = Label.new()
	label.text = for_text
	label.add_font_override("font", get_font("font", "TooltipLabel"))
	label.add_color_override("font_color", get_color("font_color", "TooltipLabel"))
	label.add_color_override("font_color_shadow", get_color("font_color_shadow", "TooltipLabel"))
	label.add_constant_override("shadow_offset_x", get_constant("shadow_offset_x", "TooltipLabel"))
	label.add_constant_override("shadow_offset_y", get_constant("shadow_offset_y", "TooltipLabel"))
	panel.add_child(label)
	# warning-ignore:return_value_discarded
	panel.connect("tree_entered", self, "_raise_tooltip", [panel])
	return panel

#the tooltip itself is raised (a Control has no z_index in Godot 3, its
#canvas item has one), not relative to the Control it is added to
func _raise_tooltip(panel) -> void:
	if !is_instance_valid(panel):
		return
	var item = panel.get_canvas_item()
	VisualServer.canvas_item_set_z_as_relative_to_parent(item, false)
	VisualServer.canvas_item_set_z_index(item, VisualServer.CANVAS_ITEM_Z_MAX)
