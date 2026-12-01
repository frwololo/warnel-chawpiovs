# CFConst.INTERRUPT_ICON above a card that can interrupt the current event,
# with a shadow (the same picture, in the shadow colour). See
# WCCard.set_interrupt_icon.
#
# In the card's $Control, which turns with the card (hand fan, exhausted,
# horizontal): it stays aligned with the card. Centred on its position.
extends Node2D

#the card (WCCard) whose $Control this icon is in
var card = null

var _shadow: TextureRect
var _icon: TextureRect

func _init():
	name = "InterruptIcon"

#false if the picture can't be loaded
func setup(texture: Texture) -> bool:
	if !texture:
		return false
	var settings: Dictionary = CFConst.INTERRUPT_ICON
	#height given, width from the picture's proportions
	var height: float = settings.get("height", 40.0)
	var picture_size = texture.get_size()
	var size = Vector2(height * picture_size.x / max(1.0, picture_size.y), height)

	_shadow = _make_rect(texture, size)
	_shadow.rect_position += settings.get("shadow_offset", Vector2(3, 3))
	#self_modulate multiplies the picture: black keeps only its shape
	_shadow.self_modulate = settings.get("shadow_color", Color(0, 0, 0, 0.5))
	add_child(_shadow)

	_icon = _make_rect(texture, size)
	add_child(_icon)
	return true

func _make_rect(texture: Texture, size: Vector2) -> TextureRect:
	var rect = TextureRect.new()
	rect.texture = texture
	rect.expand = true
	rect.stretch_mode = TextureRect.STRETCH_SCALE
	rect.rect_size = size
	#centred on this node
	rect.rect_position = -size / 2
	rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return rect

func _ready():
	update_layout()

#the card can be exhausted or readied while the icon shows
func _process(_delta):
	if visible:
		update_layout()

#in the card's $Control, which turns with the card:
#- above the middle of its top edge, not turned: follows the card
#- card turned by 90 degrees (exhausted, horizontal: +90): next to the
#  middle of its left edge, which is then its top, turned by -90: shown
#  upright, centred above the card
func update_layout():
	if !is_instance_valid(card) or !is_instance_valid(_icon):
		return
	var gap: float = CFConst.INTERRUPT_ICON.get("gap", 6.0)
	var card_size: Vector2 = card.card_size
	#from the edge on top to the icon's centre
	var distance = gap + _icon.rect_size.y / 2
	#to the right (on screen) of the card's centre
	var shift = CFConst.INTERRUPT_ICON.get("shift_right", 0.0) * _icon.rect_size.x
	var new_position: Vector2
	var new_rotation: float
	if card.is_shown_sideways():
		#turned by +90: the screen's right is the card's -y
		new_position = Vector2(-distance, card_size.y / 2 - shift)
		new_rotation = -90.0
	else:
		new_position = Vector2(card_size.x / 2 + shift, -distance)
		new_rotation = 0.0
	#a transform write sends a command to the renderer: only on changes
	if position != new_position:
		position = new_position
	if rotation_degrees != new_rotation:
		rotation_degrees = new_rotation
