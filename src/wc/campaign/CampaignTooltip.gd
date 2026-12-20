# A box of text (bbcode) following the mouse, kept inside the screen: the
# campaign screen shows a scenario's description in it while its title is
# hovered (CampaignMenu)
extends PanelContainer

#from the mouse to the box's top left corner
export var mouse_offset := Vector2(24, 20)
#how fast the box catches up with the mouse (0: sticks to it)
export var follow_speed := 12.0

onready var text_label: RichTextLabel = get_node("%Text")

func _ready():
	set_as_toplevel(true)
	set_process(false)

func show_text(bbcode: String):
	if !bbcode:
		hide_text()
		return
	text_label.bbcode_text = bbcode
	rect_size = Vector2()
	visible = true
	rect_global_position = _target()
	set_process(true)

func hide_text():
	visible = false
	set_process(false)

func _process(delta):
	var target = _target()
	if follow_speed <= 0:
		rect_global_position = target
	else:
		rect_global_position = rect_global_position.linear_interpolate(target, min(1.0, delta * follow_speed))

#below right of the mouse, on its other side near the screen's edges
func _target() -> Vector2:
	var mouse = get_global_mouse_position()
	var screen = get_viewport_rect().size
	var size = get_combined_minimum_size()
	var position = mouse + mouse_offset
	if position.x + size.x > screen.x:
		position.x = mouse.x - mouse_offset.x - size.x
	if position.y + size.y > screen.y:
		position.y = mouse.y - mouse_offset.y - size.y
	return Vector2(max(0, position.x), max(0, position.y))
