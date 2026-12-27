# The "split" card effect (a defeated ally or minion): a picture of the card,
# taken from the screen, is torn in two where the card was, its two halves
# are pushed apart violently, hold a moment, then fly to the card's pile
# while coming back together, and the rip closes up there.
# The card itself is hidden meanwhile (it is already in its pile): the card
# creates this effect, starts it with play(), and shows itself again when it
# gets the "finished" signal. The effect frees itself then.
# (No class_name: the card preloads this script.)
# The tearing is tear.gdshader in split mode: the halves are drawn by one
# sprite, the shader pushing and turning each one away from the rip.
extends Sprite

signal finished

var _card
var _tween: Tween
#the card's rotation on screen when the picture was taken
var _source_rotation := 0.0
#the card's width, in board units, when the picture was taken
var _source_width := 1.0

#takes the picture of card where it is drawn now, and places the sprite
#over it. False if it can't (the card isn't on screen)
func setup(card) -> bool:
	_card = card
	var ctrl: Control = card.get_node("Control")
	var viewport = card.get_viewport()
	if !viewport:
		return false
	#board units to screen pixels
	var to_screen: Transform2D = viewport.get_final_transform() \
			* card.get_canvas_transform()
	var card_xform: Transform2D = ctrl.get_global_transform()
	var screen_xform = to_screen * card_xform
	var size = ctrl.rect_size
	var corners = [Vector2.ZERO, Vector2(size.x, 0), Vector2(0, size.y), size]
	var bbox := Rect2(screen_xform.xform(corners[0]), Vector2.ZERO)
	for corner in corners:
		bbox = bbox.expand(screen_xform.xform(corner))
	var screen: Image = viewport.get_texture().get_data()
	if !screen:
		return false
	screen.flip_y()
	var area = bbox.clip(Rect2(Vector2.ZERO, screen.get_size()))
	if area.size.x < 4 or area.size.y < 4:
		return false
	var picture: Image = screen.get_rect(Rect2(area.position.floor(),
			area.size.floor()))
	picture.convert(Image.FORMAT_RGBA8)
	#transparent room around the picture for the halves pushed apart
	var pad = int(ceil(max(area.size.x, area.size.y)
			* (0.5 + CFConst.SPLIT_DISTANCE)))
	var padded := Image.new()
	padded.create(int(area.size.x) + 2 * pad, int(area.size.y) + 2 * pad,
			false, Image.FORMAT_RGBA8)
	padded.fill(Color(0, 0, 0, 0))
	padded.blit_rect(picture, Rect2(Vector2.ZERO, picture.get_size()),
			Vector2(pad, pad))
	var texture := ImageTexture.new()
	texture.create_from_image(padded, Texture.FLAG_FILTER)
	self.texture = texture
	centered = true

	var shader_material = ShaderMaterial.new()
	shader_material.shader = load(CFConst.PATH_CUSTOM + "shaders/tear.gdshader")
	shader_material.set_shader_param("split_mode", true)
	shader_material.set_shader_param("random_seed", randf())
	shader_material.set_shader_param("progress", 0.0)
	shader_material.set_shader_param("tex_size", padded.get_size())
	shader_material.set_shader_param("content_pad", Vector2(pad, pad))
	shader_material.set_shader_param("card_size", picture.get_size())
	shader_material.set_shader_param("unit",
			size.x * screen_xform.get_scale().x)
	shader_material.set_shader_param("separation", 0.0)
	shader_material.set_shader_param("kick", 0.0)
	material = shader_material

	z_as_relative = false
	z_index = CFConst.Z_INDEX_BOARD_CARDS_ABOVE + 50
	_tween = Tween.new()
	add_child(_tween)
	#on the card's canvas, where the card was: the picture's center, back
	#from screen pixels to board units
	var board = cfc.NMAP.board
	board.add_child(self)
	var from_screen = to_screen.affine_inverse()
	global_position = from_screen.xform(area.position + area.size / 2.0
			+ Vector2(-pad, -pad) + padded.get_size() / 2.0)
	scale = Vector2.ONE / to_screen.get_scale()
	_source_rotation = screen_xform.get_rotation()
	_source_width = size.x * card_xform.get_scale().x
	return true

#the tween runs faster while the user is prompted, like the card's
func _process(_delta) -> void:
	if is_instance_valid(_card) and _tween:
		_tween.playback_speed = _card._move_queue_speed()

func _param(name: String, value) -> void:
	material.set_shader_param(name, value)

func _set_progress(value: float) -> void:
	_param("progress", value)

func _set_separation(value: float) -> void:
	_param("separation", value)

func _set_kick(value: float) -> void:
	_param("kick", value)

#plays the effect, then emits "finished" and frees itself
func play() -> void:
	#the card is torn in two where it is
	_tween.interpolate_method(self, "_set_progress", 0.0, 1.0,
			CFConst.SPLIT_TEAR_DURATION)
	_tween.start()
	yield(_tween, "tween_all_completed")
	#its halves are pushed apart, violently
	_tween.interpolate_method(self, "_set_separation", 0.0,
			CFConst.SPLIT_DISTANCE, CFConst.SPLIT_SEPARATE_DURATION,
			Tween.TRANS_EXPO, Tween.EASE_OUT)
	_tween.interpolate_method(self, "_set_kick", 0.0,
			CFConst.SPLIT_ROTATION, CFConst.SPLIT_SEPARATE_DURATION,
			Tween.TRANS_EXPO, Tween.EASE_OUT)
	_tween.start()
	yield(_tween, "tween_all_completed")
	#they hold a moment, then fly to the card's place in its pile, its size
	#and upright, coming back together on the way
	var destination = _card.get_split_destination()
	var target_rotation = rotation + wrapf(
			destination["rotation"] - _source_rotation - rotation, -PI, PI)
	var target_scale = scale * destination["width"] / max(_source_width, 0.01)
	_tween.interpolate_property(self, "global_position", global_position,
			destination["center"], CFConst.SPLIT_FLY_DURATION,
			Tween.TRANS_SINE, Tween.EASE_IN_OUT, CFConst.SPLIT_HOLD_DURATION)
	_tween.interpolate_property(self, "rotation", rotation, target_rotation,
			CFConst.SPLIT_FLY_DURATION, Tween.TRANS_SINE, Tween.EASE_IN_OUT,
			CFConst.SPLIT_HOLD_DURATION)
	_tween.interpolate_property(self, "scale", scale, target_scale,
			CFConst.SPLIT_FLY_DURATION, Tween.TRANS_SINE, Tween.EASE_IN_OUT,
			CFConst.SPLIT_HOLD_DURATION)
	_tween.interpolate_method(self, "_set_separation", CFConst.SPLIT_DISTANCE,
			0.0, CFConst.SPLIT_FLY_DURATION, Tween.TRANS_SINE,
			Tween.EASE_IN_OUT, CFConst.SPLIT_HOLD_DURATION)
	_tween.interpolate_method(self, "_set_kick", CFConst.SPLIT_ROTATION,
			0.0, CFConst.SPLIT_FLY_DURATION, Tween.TRANS_SINE,
			Tween.EASE_IN_OUT, CFConst.SPLIT_HOLD_DURATION)
	_tween.start()
	yield(_tween, "tween_all_completed")
	#there, the rip closes up, after a moment
	_tween.interpolate_method(self, "_set_progress", 1.0, 0.0,
			CFConst.CARD_EFFECT_REVERSE_DURATION, Tween.TRANS_LINEAR,
			Tween.EASE_IN_OUT, CFConst.CARD_EFFECT_HOLD_DURATION)
	_tween.start()
	yield(_tween, "tween_all_completed")
	emit_signal("finished")
	queue_free()
