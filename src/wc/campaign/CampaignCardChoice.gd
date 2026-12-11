# A card to pick on a campaign reward screen: the card's picture, a
# highlight when picked (and when focused with a gamepad), a large preview
# of the card on hover/focus.
extends TextureButton

#the highlight of a picked card, and of the focused card (gamepad)
const SELECTED_COLOUR = CFConst.HOST_HOVER_COLOUR
const FOCUS_COLOUR = CFConst.FOCUS_COLOUR_ACTIVE

var card_id := ""
#the card's size as the scene sets it: its largest
var default_size := Vector2.ZERO
var _has_focus := false

onready var highlight: Control = get_node("%Highlight")
onready var large_picture: TextureRect = get_node("%LargePicture")

func _ready():
	_update_highlight()

#smaller cards when the screen is short of room, same proportions
func set_card_height(height: float):
	rect_min_size = Vector2(round(default_size.x * height / default_size.y), height)

#a card the player can't take (too expensive): dimmed, not clickable
const UNAVAILABLE_MODULATE := Color(0.45, 0.45, 0.45, 1)

func set_available(value: bool, clickable := true):
	modulate = Color(1, 1, 1, 1) if value else UNAVAILABLE_MODULATE
	disabled = !value or !clickable

func setup(_card_id: String):
	card_id = _card_id
	default_size = rect_min_size
	texture_normal = cfc.get_external_texture(cfc.get_img_filename(card_id))
	hint_tooltip = cfc.get_card_name_by_id(card_id)

func _process(_delta):
	if large_picture.visible:
		WCUtils.large_card_preview_offset(large_picture, self)

func _toggled(_pressed: bool):
	_update_highlight()

func _update_highlight():
	if !highlight:
		return
	if pressed:
		highlight.visible = true
		highlight.modulate = SELECTED_COLOUR
	elif _has_focus and !gamepadHandler.is_mouse_input():
		highlight.visible = true
		highlight.modulate = FOCUS_COLOUR
	else:
		highlight.visible = false

func _gain_focus():
	_has_focus = true
	_update_highlight()
	WCUtils.show_preview(card_id, large_picture)

func _lose_focus():
	_has_focus = false
	_update_highlight()
	#no texture: a preview still waiting to show won't show
	large_picture.texture = null
	large_picture.visible = false

func _on_mouse_entered():
	_gain_focus()

func _on_mouse_exited():
	_lose_focus()

func _on_focus_entered():
	_gain_focus()

func _on_focus_exited():
	_lose_focus()
