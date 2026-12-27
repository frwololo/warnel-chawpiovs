# The "split" card effect (a defeated ally or minion): a picture of the card
# (taken from the screen before it moved, or its art: CFConst.SPLIT_PICTURE)
# is torn in two where the card was, its two halves are pushed apart
# violently, hold a moment, then fly to the card's pile while coming back
# together, and the rip closes up there.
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
#the last screen read (static: shared by all)
const _screen_cache := {}

#where the card is and how it is drawn now, for the effect (its center and
#width in board units, its rotation on screen), with a picture of it taken
#from the screen: the last frame drawn, so call it before the card moves
#(move_to calls it before changing the card's parent: once in its pile, the
#card is drawn below other cards). "picture" is null if the card isn't on
#screen
static func capture(card) -> Dictionary:
	var ctrl: Control = card.get_node("Control")
	var viewport = card.get_viewport()
	if !viewport:
		return {}
	#board units to screen pixels
	var to_screen: Transform2D = viewport.get_final_transform() \
			* card.get_canvas_transform()
	var card_xform: Transform2D = ctrl.get_global_transform()
	var screen_xform = to_screen * card_xform
	var size = ctrl.rect_size
	var captured := {
		"center": card_xform.xform(size / 2.0),
		"rotation": screen_xform.get_rotation(),
		"width": size.x * card_xform.get_scale().x,
		"size": size,
		"picture": null,
	}
	var picture = _picture_from_screen(viewport, screen_xform, size)
	if picture:
		captured["picture"] = picture
		#the screen picture is turned like the card already
		captured["pixel_scale"] = Vector2.ONE / to_screen.get_scale()
		captured["unit"] = size.x * screen_xform.get_scale().x
	return captured

#places the sprite over the card, with its picture: the screen capture
#taken before the card moved (captured, see capture()) or the card's art,
#in the order of CFConst.SPLIT_PICTURE. False if there's neither
func setup(card, captured := {}) -> bool:
	_card = card
	if !captured:
		captured = capture(card)
	if !captured:
		return false
	_source_rotation = captured["rotation"]
	_source_width = captured["width"]
	var size: Vector2 = captured["size"]

	var picture: Image = null
	#the picture's pixels to board units, and its rotation
	var pixel_scale := Vector2.ONE
	var picture_rotation := 0.0
	#the card's width, in the picture's pixels
	var picture_unit := 1.0
	var sources = ["screen", "art"]
	if CFConst.SPLIT_PICTURE == "art":
		sources = ["art", "screen"]
	for source in sources:
		if source == "screen" and captured["picture"]:
			picture = captured["picture"]
			pixel_scale = captured["pixel_scale"]
			picture_unit = captured["unit"]
			picture_rotation = 0.0
			break
		if source == "art":
			picture = _picture_from_art(card, size)
			if picture:
				pixel_scale = Vector2.ONE * _source_width / picture.get_width()
				#the art is upright: the sprite turns like the card
				picture_rotation = _source_rotation
				picture_unit = picture.get_width()
				break
	if !picture:
		return false
	picture.convert(Image.FORMAT_RGBA8)
	#transparent room around the picture for the halves pushed apart
	var pad = int(ceil(max(picture.get_width(), picture.get_height())
			* (0.5 + CFConst.SPLIT_DISTANCE)))
	var padded := Image.new()
	padded.create(picture.get_width() + 2 * pad,
			picture.get_height() + 2 * pad, false, Image.FORMAT_RGBA8)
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
	shader_material.set_shader_param("unit", picture_unit)
	shader_material.set_shader_param("separation", 0.0)
	shader_material.set_shader_param("kick", 0.0)
	material = shader_material

	z_as_relative = false
	z_index = CFConst.Z_INDEX_BOARD_CARDS_ABOVE + 50
	_tween = Tween.new()
	add_child(_tween)
	#on the card's canvas, where the card was
	cfc.NMAP.board.add_child(self)
	global_position = captured["center"]
	scale = pixel_scale
	rotation = picture_rotation
	return true

#the card's art (its front's picture), cropped like the card shows it
#(keep aspect, covered: centered, to the card's proportions). Null if the
#card is face down or has no art
static func _picture_from_art(card, size: Vector2):
	if !card.is_faceup or !card.card_front:
		return null
	var art = card.card_front.get("art")
	if !art or !art.texture:
		return null
	var image: Image = art.texture.get_data()
	if !image or image.is_empty():
		return null
	if image.is_compressed():
		if image.decompress() != OK:
			return null
	var image_size = image.get_size()
	var cover = max(size.x / image_size.x, size.y / image_size.y)
	var crop_size = (size / cover).floor()
	var crop = Rect2(((image_size - crop_size) / 2.0).floor(), crop_size)
	return image.get_rect(crop)

#the card as drawn on the screen now (whatever is drawn over it included).
#Null if it isn't on screen
static func _picture_from_screen(viewport, screen_xform: Transform2D, size: Vector2):
	var corners = [Vector2.ZERO, Vector2(size.x, 0), Vector2(0, size.y), size]
	var bbox := Rect2(screen_xform.xform(corners[0]), Vector2.ZERO)
	for corner in corners:
		bbox = bbox.expand(screen_xform.xform(corner))
	#one screen read per frame, if several cards are pictured together
	var frame = Engine.get_idle_frames()
	if _screen_cache.get("frame", -1) != frame \
			or _screen_cache.get("viewport") != viewport:
		var image: Image = viewport.get_texture().get_data()
		if image:
			image.flip_y()
		_screen_cache["frame"] = frame
		_screen_cache["viewport"] = viewport
		_screen_cache["image"] = image
	var screen: Image = _screen_cache["image"]
	if !screen:
		return null
	var area = bbox.clip(Rect2(Vector2.ZERO, screen.get_size()))
	if area.size.x < 4 or area.size.y < 4:
		return null
	return screen.get_rect(Rect2(area.position.floor(), area.size.floor()))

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
			destination["rotation"] - _source_rotation, -PI, PI)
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
