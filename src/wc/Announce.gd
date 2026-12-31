class_name Announce
extends Container

onready var top_text = $Top/Margin/Label
onready var bottom_text = $Bottom/Margin/Label
onready var top_color = $Top/ColorRect
onready var bottom_color = $Bottom/ColorRect
onready var bg_color = $ColorRect
onready var top_texture = $Top/TextureRect
onready var bottom_texture = $Bottom/TextureRect
onready var top = $Top
onready var bottom = $Bottom
onready var subtitle_text = $Top/Margin/Label2
onready var top_shadow = $Top/Shadow
onready var bottom_shadow = $Bottom/Shadow

enum ANIMATION_STYLE {
	DEFAULT,
	SPEED_OUT,
	SLOW_BLINK
}

var _top_text := ""
var _bottom_text:= ""
var _subtitle_text:= ""
var _top_texture_filename := ""
var _bottom_texture_filename:= ""
var _top_color:= Color8(50, 50, 50, 255)
var _bottom_color := Color8(18, 18, 18, 255)
var _bg_color := Color8(255,255,255,75)
var delta_max := 3.0
var bottom_target_x_offset = 0
var delta_total: float = 0
var _animation_style = ANIMATION_STYLE.DEFAULT
var ongoing = true
var fade_duration := 0.5
#DEFAULT and SPEED_OUT: the panels come in fast from opposite sides and
#slow down until they leave, fast, each one carrying on in the direction it
#came from
const EXIT_DURATION := 0.3
#deceleration: the higher, the faster the panels arrive and the longer they
#seem to stay put
const ENTER_DECELERATION := 6.0
#where the top panel's right end is (fraction of this container's width; the
#bottom panel mirrors it): off screen, when the exit starts, gone
const PANEL_START := 0.15
const PANEL_STOP := 0.6
const PANEL_GONE := 1.15
const FADE_IN_DURATION := 0.12
const FADE_OUT_DURATION := 0.25
#accent color: the panels' stripe and halftone dots, the subtitle tag's bar
const DEFAULT_ACCENT_COLOR := Color(0.75, 0.06, 0.13, 1)
var _accent_color:= DEFAULT_ACCENT_COLOR

func fade(object, modulation):
	if "modulate" in object:
		object.modulate.a = modulation
	for child in object.get_children():
		fade(child, modulation)

func set_animation_style(style):
	_animation_style = style

func continuous_fade():
	self.fade(self, sin(delta_total))

func fade_in_out():
	if fade_duration <=0:
		self.fade(self, 1)
		return
		
	if delta_total <= fade_duration:
		var modulation = log(1 + (exp(1)-1) * delta_total/fade_duration)
		self.fade(self, modulation)
		return
		
	if delta_max-delta_total <= fade_duration:
		var modulation = log(1 + (exp(1)-1) * (delta_max-delta_total)/fade_duration)
		self.fade(self, modulation	)	
		return
		
	self.fade(self, 1)
		
func _process(delta):
	delta_total+=delta
	
	if delta_total >delta_max:
		ongoing = false
		return
	var view_size =  get_viewport().size/cfc.screen_scale
	self.rect_position = view_size/2 - rect_scale*self.rect_size/2

	match _animation_style:
		ANIMATION_STYLE.DEFAULT, ANIMATION_STYLE.SPEED_OUT:
			_slide_in_and_out()
		
		ANIMATION_STYLE.SLOW_BLINK:
			continuous_fade()
			var pos_top_x_end = rect_size.x *0.7
			var pos_top_x = pos_top_x_end - top.rect_size.x
			var pos_bottom_x = rect_size.x  - pos_top_x_end  + bottom_target_x_offset	
			
			top.rect_position = Vector2(pos_top_x , top.rect_position.y)
			bottom.rect_position = Vector2(pos_bottom_x, bottom.rect_position.y)			
		
	top_text.rect_position.x  = top_texture.rect_position.x + top_texture.rect_size.x + 20			
	subtitle_text.rect_position.x = top_text.rect_position.x + 700 - (delta_total * 100)
	subtitle_text.rect_position.y = top_text.rect_position.y + 180

#position of the top panel's right end at this time (see PANEL_*)
func _panel_progress() -> float:
	var exit_start = max(delta_max - EXIT_DURATION, 0.001)
	if delta_total < exit_start:
		var k = ENTER_DECELERATION
		var progress = delta_total / exit_start
		return lerp(PANEL_START, PANEL_STOP, (1.0 - exp(-k * progress)) / (1.0 - exp(-k)))
	var t = clamp((delta_total - exit_start) / EXIT_DURATION, 0.0, 1.0)
	return lerp(PANEL_STOP, PANEL_GONE, t * t)

func _slide_in_and_out():
	fade_in_out_quick()
	var target_x_multiplier = _panel_progress()
	var pos_top_x_end = rect_size.x * target_x_multiplier
	var pos_top_x = pos_top_x_end - top.rect_size.x
	var pos_bottom_x = rect_size.x  - pos_top_x_end  + bottom_target_x_offset
	top.rect_position = Vector2(pos_top_x, top.rect_position.y)
	bottom.rect_position = Vector2(pos_bottom_x, bottom.rect_position.y)

#fast fade in, fade out during the exit
func fade_in_out_quick():
	if delta_total <= FADE_IN_DURATION:
		self.fade(self, delta_total / FADE_IN_DURATION)
	elif delta_max - delta_total <= FADE_OUT_DURATION:
		self.fade(self, max(delta_max - delta_total, 0.0) / FADE_OUT_DURATION)
	else:
		self.fade(self, 1)

func _ready():
	_apply_accent_color()
	top_text.text = _top_text
	bottom_text.text = _bottom_text
	
	subtitle_text.visible = true if _subtitle_text else false
	subtitle_text.text = _subtitle_text
	top_color.color = _top_color
	bottom_color.color = _bottom_color
	_update_shadows()
	bg_color.color = _bg_color
	load_texture(top_texture, _top_texture_filename)
	load_texture(bottom_texture, _bottom_texture_filename)	
	self.fade(self, 0)
	var view_size =  get_viewport().size/cfc.screen_scale
	self.rect_position = view_size/2 - self.rect_size/2

func _init():
	set_scale(1)


func set_bg_color(color):
	_bg_color = color
	if bg_color:
		bg_color.color = _bg_color

func set_bg_colors(_top, _bottom):
	_top_color = _top
	_bottom_color = _bottom
	if top_color:
		top_color.color = _top_color
	if bottom_color:
		bottom_color.color = _bottom_color			
	_update_shadows()

#a panel's hard shadow is shown only if the panel is (a transparent panel
#color hides both)
func _update_shadows():
	if top_shadow:
		top_shadow.color = Color(1, 1, 1, _top_color.a)
	if bottom_shadow:
		bottom_shadow.color = Color(1, 1, 1, _bottom_color.a)

#color: a Color or an html color string ("#aa0000", as in the cards' meta
#colors)
func set_accent_color(color):
	if typeof(color) == TYPE_STRING:
		color = Color(color)
	if typeof(color) != TYPE_COLOR:
		return
	_accent_color = color
	_apply_accent_color()

func _apply_accent_color():
	if !top_color:
		return
	for panel in [top_color, bottom_color]:
		if panel.material:
			panel.material.set_shader_param("accent_color", _accent_color)
	var tag_style = subtitle_text.get_stylebox("normal")
	if tag_style is StyleBoxFlat:
		tag_style.border_color = _accent_color
	
func set_text_top(text):
	_top_text = text
	if top_text:
		top_text.text = _top_text

func set_text_subtitle (text):
	_subtitle_text = text
	if subtitle_text:
		subtitle_text.visible = true if _subtitle_text else false
		subtitle_text.text = _subtitle_text

func set_text_bottom(text):
	_bottom_text = text
	if bottom_text:
		bottom_text.text = _bottom_text
	
func set_text(text:String):
	#warning-ignore:INTEGER_DIVISION
	var half_size = int(text.length()/2)
	var left_string = text.substr(0, half_size)

	var right = text.find(" ", half_size)
	var left = left_string.rfind(" ")
	
	var found = left
	if right-half_size < left_string.length()-left:
		found = right
	
	var left_text = text.substr(0, found)
	var right_text = text.substr(found)
	set_text_top(left_text)
	set_text_bottom(right_text)
	 
func set_top_texture(filename):
	_top_texture_filename = filename
	if top_texture:
		load_texture(top_texture, filename)

func set_bottom_texture(filename):
	_bottom_texture_filename = filename
	if bottom_texture:
		load_texture(bottom_texture, filename)

func set_duration(delta):
	delta_max = delta
	
func set_scale(scale):
	self.rect_scale = Vector2(scale, scale) * cfc.hardcoded_positions_modifier

		
func load_texture(target, filename):
	if !filename:
		return
	var new_img = WCUtils.load_img(filename)
	if not new_img:
		return	
	var imgtex = ImageTexture.new()
	imgtex.create_from_image(new_img)	
	target.texture = imgtex
	target.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT
	target.expand = true
	# In case the generic art has been modulated, we switch it back to normal colour
	#art.self_modulate = Color(1,1,1)
