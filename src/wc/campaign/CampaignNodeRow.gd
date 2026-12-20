# One scenario of the campaign screen's list (CampaignMenu): its title, a
# button when the group can choose it as the next scenario ("free" layout:
# Fear No Evil), its status in color, and its progress boxes (the map's
# "progression": a box marked each time it progresses, failed when all are).
# Hovering it shows its description (CampaignMenu's tooltip).
extends HBoxContainer

signal chosen(node_id)
signal hovered(node_id)
signal unhovered(node_id)

const CampaignData = preload("res://src/wc/campaign/CampaignData.gd")
const CampaignState = preload("res://src/wc/campaign/CampaignState.gd")

#{index}. {name}, then the games played
export var title_format := "{index}. {name}"
export var current_prefix := "> "
export var attempts_format := "  ({attempts})"
export var completed_color := Color("#ffd479")
export var failed_color := Color("#e07070")
#progressing (marked, not failed yet): the theme's orange ("font_color_hover"
#of Button) unless set here
export var progressing_color := Color(0, 0, 0, 0)
export var current_color := Color("#ffd479")
export var box_size := 14.0
export var box_gap := 4.0
export var box_color := Color(0.6, 0.6, 0.65)

onready var title_button: Button = get_node("%NodeTitle")
onready var boxes: Control = get_node("%ProgressBoxes")

var node_id := ""
var _marked := 0
var _boxes := 0
var _box_color := Color()

func _ready():
	boxes.connect("draw", self, "_draw_boxes")
	title_button.connect("pressed", self, "_on_pressed")
	title_button.connect("mouse_entered", self, "_on_mouse_entered")
	title_button.connect("mouse_exited", self, "_on_mouse_exited")

func show_node(state, id: String, index: int):
	node_id = id
	var code = state.campaign_id
	var text = title_format.format({"index": index, "name": CampaignData.get_node_name(code, id)})
	var status = state.get_node_status(id)
	var progress = state.get_node_progress(id)
	var color = null
	if status == CampaignState.STATUS_COMPLETED:
		color = completed_color
	elif status == CampaignState.STATUS_FAILED:
		color = failed_color
	elif progress > 0:
		color = progressing_color if progressing_color.a > 0 else get_color("font_color_hover", "Button")
	if id == state.current_node and !state.is_over() and !state.is_node_resolved(id):
		text = current_prefix + text
		if color == null:
			color = current_color
	var attempts = state.get_node_attempts(id)
	if attempts:
		text += attempts_format.format({"attempts": str(attempts) + (" games" if attempts > 1 else " game")})
	title_button.text = text
	if color == null:
		#not a button (can't be chosen): the color of a title
		title_button.add_color_override("font_color_disabled", get_color("font_color", "Button"))
	else:
		for key in ["font_color", "font_color_hover", "font_color_pressed", "font_color_disabled", "font_color_focus"]:
			title_button.add_color_override(key, color)
	#a button only when it can be chosen: otherwise a plain title
	var choosable = state.can_choose_node(id) and id != state.current_node
	title_button.disabled = !choosable
	title_button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND if choosable else Control.CURSOR_ARROW
	title_button.focus_mode = Control.FOCUS_ALL if choosable else Control.FOCUS_NONE
	#progress boxes: campaigns with a progression, not the final scenario
	_boxes = 0
	if CampaignData.get_progression(code) and !CampaignData.is_final_node(code, id):
		_boxes = state.get_fail_at()
		_marked = min(progress, _boxes)
		_box_color = color if color != null else box_color
	boxes.rect_min_size = Vector2(_boxes * (box_size + box_gap), box_size) if _boxes else Vector2()
	boxes.visible = _boxes > 0
	boxes.update()

func _on_pressed():
	emit_signal("chosen", node_id)

func _on_mouse_entered():
	emit_signal("hovered", node_id)

func _on_mouse_exited():
	emit_signal("unhovered", node_id)

#one box per mark before failing, crossed when marked
func _draw_boxes():
	var top = (boxes.rect_size.y - box_size) / 2.0
	for i in _boxes:
		var rect = Rect2(Vector2(i * (box_size + box_gap), top), Vector2(box_size, box_size))
		boxes.draw_rect(rect, _box_color, false, 2.0)
		if i < _marked:
			boxes.draw_line(rect.position + Vector2(3, 3), rect.end - Vector2(3, 3), _box_color, 2.0)
			boxes.draw_line(Vector2(rect.position.x + 3, rect.end.y - 3), Vector2(rect.end.x - 3, rect.position.y + 3), _box_color, 2.0)
