#a menu screen's background image (TeamSelection, GetReady). Scaled to the
#screen's height (or width, if the screen is wider than the image). An image
#wider than the screen shows its part given by "scroll": 0 its left part, 1
#its right part. slide_to() moves it (TeamSelection: a parallax when the
#Team and Scenario tabs slide). A player's own image in user://<image> comes
#first (as the main menu's background layers)
extends TextureRect

const DEFAULT_IMAGE = "assets/menu/other_menus.png"

#relative to res:// (and user:// for a player's own)
export var image := DEFAULT_IMAGE
#0: the image's left part shows, 1: its right part
export(float, 0.0, 1.0) var scroll := 0.0 setget set_scroll

var _tween: SceneTreeTween = null

func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	expand = true
	stretch_mode = TextureRect.STRETCH_SCALE
	texture = WCUtils.load_texture_with_user_override(image)
	#no image: the screen's own background shows
	visible = texture != null
	get_parent().connect("resized", self, "_layout")
	_layout()

func set_scroll(value: float) -> void:
	scroll = clamp(value, 0.0, 1.0)
	_layout()

#slides to "target" (0: left part, 1: right part) in "duration" seconds
func slide_to(target: float, duration: float = 0.3) -> void:
	if _tween and _tween.is_valid():
		_tween.kill()
	_tween = create_tween().set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
	_tween.tween_property(self, "scroll", clamp(target, 0.0, 1.0), duration)

func _layout() -> void:
	if !texture or !is_inside_tree():
		return
	var screen_size: Vector2 = get_parent().rect_size
	var image_size: Vector2 = texture.get_size()
	var scale = max(screen_size.y / image_size.y, screen_size.x / image_size.x)
	rect_size = image_size * scale
	rect_position = Vector2(-scroll * (rect_size.x - screen_size.x), (screen_size.y - rect_size.y) / 2)
