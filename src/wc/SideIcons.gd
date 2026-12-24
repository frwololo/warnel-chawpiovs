# warning-ignore:return_value_discarded
class_name SideIcons
extends Node2D

const SHOW_SHIELDS = true

onready var control = get_parent()
onready var owner_card = get_parent().get_parent()
var title:Label
var overlay: ColorRect

#TODO this should move to an external config file
# to accomodate different renderings
var icons_by_type_code : = {
	"hero" : {
		"thwart" : [0, 34], 
		"attack" :  [0,74.5], 
		"defense" :  [0,114.5],
		"heart": [0, 155],
	},
	"alter_ego": {
		"recover":  [0,34],	
		"heart": [0, 145],
		 
	},
	"ally": {
		"thwart" :  [0,45],  
		"attack" :  [0,103], 
		"health" :  [150,154,28,28], 
	},
	"minion": {
		"scheme" :  [0,38],  
		"attack" :  [0,75], 
		"health" :  [153,141,28,28], 		
	},
	"villain": {
		"scheme" :  [0,38],  
		"attack" :  [0,74.5], 
		"heart": [0, 145],
	},	
	"leader": {
		"scheme" :  [0,38],  
		"attack" :  [0,74.5], 
		"heart": [0, 145],
	}
				
}

var icons_to_property: = {
	"heart": {"func_name": "get_remaining_damage"}
}

var default_font_offset = Vector2(-2, 10)

var font_offset_by_icon:= {
	"health": Vector2(-5, 0),
	"heart": Vector2(-2, 5)					
}

#A card's (or its alternate art's) _side_icons_meta can override these:
# "icons": {icon: [x, y(, w, h)]} replaces the positions of icons_by_type_code
#   for this card (icon by icon)
# "offsets": {"x", "y", "scale"} replaces the values of offsets_by_type_code
# "overlay": a color drawn behind the icons
# "traits": {"x", "y"} the center of the traits label, in pixels of a
#   TRAITS_REFERENCE_SIZE card picture (default: traits_y_by_type_code...)
var offsets_by_type_code : = {
	"ally": {
		"scale" : 1.15, 
		"x": 0
	}
}


#_side_icons_meta "offsets" of the card shown (set_icons)
var _offsets_override := {}
var cache_dynamic_font = null
var icons = []
var icons_initialized = false

#Traits label: shown when the card's current traits (alterants, set
#properties...) differ from its printed ones. It is drawn over the printed
#traits line of the card picture, with a background hiding that line.
#Positions are in pixels of a TRAITS_REFERENCE_SIZE card picture, scaled to
#the card's size. x is the center of the label: the center of the card, plus
#an offset by type_code. y is the vertical center of the label, by type_code
const TRAITS_FONT := "res://fonts/yew/YEWBB___.ttf"
#all DynamicFonts of a path share their size (cfc.get_font): always ask for
#this size, the label is scaled
const TRAITS_FONT_LOAD_SIZE := 16
const TRAITS_REFERENCE_SIZE := Vector2(300, 419)
#height of the text, in reference pixels
var traits_font_height := 11.0
#the label is scaled down to fit this width, in reference pixels
var traits_max_width := 250.0
var traits_default_y := 260.0
var traits_y_by_type_code := {
	"hero": 270.0,
	"alter_ego": 270.0,
	"villain": 255.0,
	"minion": 255.0
}
var traits_x_offset_by_type_code := {}
var traits_text_color := Color(0, 0, 0)
#the text colour on a dark background (luminance under
#traits_light_text_under, 0 to 1): the background's colour is computed by
#a shader, the label uses the same shader to choose (text_mode)
var traits_text_light_color := Color(0.85, 0.85, 0.85)
var traits_light_text_under := 0.4
#spacing added to the font's own kerning, in pixels of the font at
#TRAITS_FONT_LOAD_SIZE (negative: tighter). Between every two letters, and
#on spaces (also the gap between two traits). Read once, when the first
#traits label is created
const TRAITS_LETTER_SPACING := -3
const TRAITS_SPACE_SPACING := -6
var traits_background_color := Color(0.9, 0.9, 0.9)
#space between the text and the edges of its background (left/right,
#top/bottom), in reference pixels: the background fits the text
var traits_background_padding := Vector2(2, 2)
#the background takes the dominant colour of the card picture around it
#(shaders/average_color.gdshader). traits_background_color when off, or
#without a picture
var traits_background_average_color := true
#how far outside the background the colour is sampled, in reference pixels
var traits_background_sample_margin := 2.0
#with the colour above: the edges of the background fade to transparent over
#this distance (left/right, top/bottom), in reference pixels. Added outside
#the padding, so the background stays opaque behind the text
var traits_background_fade := Vector2(24, 6)
const AVERAGE_COLOR_SHADER = preload("res://src/wc/shaders/average_color.gdshader")
var traits_label: Label
var traits_background: ColorRect
#the traits computation waits for the frame budget (wildcard trait alterant)
var _traits_refresh_pending := false
#current traits of the card, computed once per refresh (update_state(true)):
#a forced refresh runs display_icons twice. null: to compute
var _current_traits_cache = null
#all the traits of a card altered by a wildcard alterant (Rogue): the
#expensive case (every trait of the game, with alterants). Kept for
#TRAITS_WILDCARD_CACHE_MS whatever the refreshes (cache flushes are frequent)
const TRAITS_WILDCARD_CACHE_MS := 1000
var _wildcard_traits_cache = null
var _wildcard_traits_time := 0
#the wildcard traits are computed a few at a time, within the frame budget:
#the traits still to check (null: not started), and the ones found so far
var _wildcard_candidates = null
var _wildcard_partial := {}
#a refresh used the kept wildcard traits: they are computed again once
#TRAITS_WILDCARD_CACHE_MS has passed. Otherwise the label stayed on the
#kept traits until the next refresh (Rogue's traits still shown after the
#round ended, the refresh of the round end being within the delay)
var _wildcard_recheck_pending := false
var show_icons = false
var _refresh_icon_passes = 0

#
# Protection shields: a card protected from an effect shows a shield
# (centered, at 2/3 of the card's height), in that effect's color, glowing. Protected from
# several: one shield per effect, one inside the other (the ones behind
# slightly bigger, so their outline shows)
#
const SHIELD_TEXTURE_PATH := "res://assets/icons/shield.png"
#ability (a property of the card, get_property(key, 0, true)) -> the effects
#it protects from
const PROTECT_ABILITIES := {
	"stalwart": ["stunned", "confused"],
	"cannot_be_stunned": ["stunned"],
	"cannot_be_confused": ["confused"],
	"cannot_remove_threat": ["threat"],
	"invincible": ["damage"],
	"meta_warn_threat": ["threat"],
	"meta_warn_damage": ["damage"],		
}
#checks that aren't a property: a function ("SP.<name>": a static function of
#SP, called with the card and no acting card; "<name>": a method of the
#card), the "result" meaning the card is protected, and the effects
const PROTECT_CHECKS := [
	{"func": "SP.can_be_attacked", "result": false, "effects": ["damage"]},
	{"func": "SP.can_be_thwarted", "result": false, "effects": ["threat"]},
	{"func": "is_threat_removal_blocked", "result": true, "effects": ["threat"]},
]
#effect -> shield color. The order: back (biggest) to front
const PROTECT_COLORS := {
	"confused": Color(0.45, 0.3, 0.95),	
	"stunned": Color(0.2, 0.65, 0.3),	
	"threat": Color(0.2, 0.45, 1.0),	
	"damage": Color(0.9, 0.15, 0.15),
}
#size of the front shield, in pixels of a CFConst.CARD_SIZE card, and how
#much bigger each shield behind it is
var shield_size := 64.0
var shield_size_step := 7.0
#the shields' center, as a fraction of the card's width and height
var shield_center := Vector2(0.5, 3.0 / 4.0)
#the glow: modulate pulsing up to this (alpha > 1: brighter), and back
var shield_glow_alpha := 1.8
var shield_pulse_time := 1.5
var _shields: Control
var _shield_effects := []
var _shield_tween = null
# Called when the node enters the scene tree for the first time.

func _init():
	pass

func _ready():
	reinit_children()
	owner_card.connect("state_changed", self, "owner_state_changed")
	# warning-ignore:return_value_discarded
	scripting_bus.connect("card_moved_to_board", self, "_card_moved_to_board")
	update_state()
	
func init_font() -> DynamicFont:
	if cache_dynamic_font:
		return cache_dynamic_font
	cache_dynamic_font = cfc.get_font("res://fonts/Bangers-Regular.ttf", 32)
	return cache_dynamic_font

func reinit_children():
	for child in get_children():
		child.queue_free()
		remove_child(child)
	_shields = null
	_shield_effects = []
	if _shield_tween:
		_shield_tween.kill()
		_shield_tween = null
	icons = []
	icons_initialized = false
	self.visible = false		

func set_icons():
	reinit_children()
	self.visible = false
	_create_traits_label()
	var side_icons_meta = owner_card.get_side_icons_meta() if owner_card.has_method("get_side_icons_meta") \
			else owner_card.get_property("_side_icons_meta", {})
	if typeof(side_icons_meta) != TYPE_DICTIONARY:
		side_icons_meta = {}
	icons = icons_by_type_code.get(owner_card.get_property("type_code", ""), {})
	if side_icons_meta.get("icons", {}) and icons:
		icons = icons.duplicate()
		for icon in side_icons_meta["icons"]:
			icons[icon] = side_icons_meta["icons"][icon]
	_offsets_override = side_icons_meta.get("offsets", {})

	if !icons:
		icons_initialized = true
		return

	var overlay_color_str = side_icons_meta.get("overlay", "")
	if overlay_color_str:
		overlay = ColorRect.new()
		overlay.color = Color(overlay_color_str)
		add_child(overlay)

	title = Label.new()
	var dynamic_font = init_font()	
	title.add_font_override("font", dynamic_font)
	title.set_h_size_flags(Control.SIZE_SHRINK_CENTER)
	add_child(title)
		
	for icon in icons:
		var textrect: TextureRect = TextureRect.new()
		var new_texture = ImageTexture.new()
		var img_path = CFConst.PATH_ASSETS + "icons/" + icon  + ".png"
		var tex = load(img_path)
		if tex:		
			var image = tex.get_data()
			new_texture.create_from_image(image)
			textrect.texture = new_texture
			textrect.name = "texture_" + icon
			textrect.expand = true
			textrect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
			#textrect.rect_position = Vector2(0, y_positions[icon])
			#textrect.rect_size = Vector2(20, 20)
			add_child(textrect)	


			var label_shadow = Label.new()
			label_shadow.add_font_override("font", dynamic_font)
			label_shadow.add_color_override("font_color", Color8(0, 0, 0))
			label_shadow.name = "shadow_" + icon
			add_child(label_shadow )	
			
			var label:Label = Label.new()
			label.add_font_override("font", dynamic_font)
			label.name = "label_" + icon
			label.set_h_size_flags(Control.SIZE_SHRINK_CENTER)
			add_child(label)

	icons_initialized = true

#when my card owner moves to board, I'm resetting everything
func _card_moved_to_board(card, _details):
	var origin = owner_card
	
	if owner_card.is_duplicate_of:
		origin = owner_card.is_duplicate_of
	
	if card != origin:
		return
	
	reinit_children()	
	

func owner_state_changed(_card, _before, _after):
	update_state()

func update_state(forced = false):
	var previous_show_icons = show_icons

	show_icons = true

	if !owner_card.state in [Card.CardState.PREVIEW, Card.CardState.DECKBUILDER_GRID, Card.CardState.VIEWPORT_FOCUS, Card.CardState.ON_PLAY_BOARD,Card.CardState.FOCUSED_ON_BOARD, Card.CardState.DROPPING_TO_BOARD]:
		show_icons = false
	elif owner_card.is_duplicate_of:
		var origin = owner_card.is_duplicate_of
		if !origin or !is_instance_valid(origin) or !origin.is_onboard():
			show_icons = false

	if forced:
		_current_traits_cache = null
	if forced or (show_icons != previous_show_icons):
		#two iterations of _process are needed to take into account scale changes of some items...
		_refresh_icon_passes = 2

func _process(_delta):
	#a horizontal card turned (or not) after its icons were placed (the focus
	#preview turns its container once shown): place them again
	if owner_card._horizontal and show_icons and !_refresh_icon_passes and _is_turned() != _turned_applied:
		_refresh_icon_passes = 1
	#nothing to refresh (the usual case): return before the other checks,
	#this runs every frame for every card
	if _wildcard_recheck_pending and !_refresh_icon_passes and !_traits_refresh_pending:
		if OS.get_ticks_msec() - _wildcard_traits_time >= TRAITS_WILDCARD_CACHE_MS:
			_wildcard_recheck_pending = false
			_current_traits_cache = null
			_traits_refresh_pending = true
	if !_refresh_icon_passes and !_traits_refresh_pending:
		return
	if !_refresh_icon_passes:
		#the traits label waits for the frame budget
		if cfc.has_frame_budget("traits_label") and !gameData.auto_gui_activity_ongoing():
			var shown = display_traits()
			if !_traits_refresh_pending and !icons:
				self.visible = shown and show_icons
		return
	if cfc.throttle_process_for_performance():
		return
	
	#don't update if something else is going on,
	#we'll wait for idle time
	if gameData.auto_gui_activity_ongoing(): #gui_activity_ongoing():
		return
	
	if _refresh_icon_passes:
		display_icons()
		_refresh_icon_passes -= 1
	pass
	
func display_icons():
	if !show_icons:
		self.visible = false
		return	
	if !icons_initialized:
		set_icons()
	_orient()
	var traits_shown = display_traits()
	var shields_shown = display_shields()
	if !icons:
		#no stat icons for this type (support, upgrade, schemes...): visible
		#for the traits label and the shields only
		self.visible = traits_shown or shields_shown
		return

	var data_source = owner_card 
	if owner_card.is_duplicate_of:
		data_source = owner_card.is_duplicate_of
	if !data_source or ! is_instance_valid(data_source):
		self.visible = false
		return


	var up_left_corner = Vector2(10000,10000)
	var bottom_right_corner = Vector2(0, 0)
	
	if !owner_card.is_faceup:
		title.text = data_source.get_display_name()
		title.rect_position = Vector2(get_local_size().x/2 - title.rect_size.x/2, 10) # * owner_card.card_size / CFConst.CARD_SIZE
		title.rect_scale =  owner_card.card_size / CFConst.CARD_SIZE	
	for icon in icons:
		var offset_data = offsets_by_type_code.get(data_source.get_property("type_code", ""), {}).duplicate()
		for key in _offsets_override:
			offset_data[key] = _offsets_override[key]
		var offset_y = offset_data.get("y", 0)
		var offset_x = offset_data.get("x", 0)		
		var offset_scale = offset_data.get("scale", 1)
		var child = get_node("texture_" + icon)
		if child:
			var x_y = icons[icon]
			var x = x_y[0]
			var y = x_y[1] 
			var texture_size = Vector2(38, 38)
			if x_y.size()> 2:
				texture_size.x = x_y[2]
				texture_size.y = x_y[3]
			
			child.rect_position = (Vector2(x, y) + Vector2(offset_x, offset_y)) * owner_card.card_size / CFConst.CARD_SIZE
			#child.rect_scale = Vector2(0.15, 0.15) * offset_scale * owner_card.card_size / CFConst.CARD_SIZE
			child.rect_min_size =  texture_size * offset_scale * owner_card.card_size / CFConst.CARD_SIZE
			child.rect_size = child.rect_min_size
			
			if is_instance_valid(overlay) and icon != "heart":
				if child.rect_position.x < up_left_corner.x:
					up_left_corner.x = child.rect_position.x
				if child.rect_position.y < up_left_corner.y:
					up_left_corner.y = child.rect_position.y	
				if child.rect_position.x + child.rect_size.x > bottom_right_corner.x:
					bottom_right_corner.x = child.rect_position.x + child.rect_size.x
				if child.rect_position.y + child.rect_size.y > bottom_right_corner.y:
					bottom_right_corner.y = child.rect_position.y	+ child.rect_size.y						
			var property = icons_to_property.get(icon, icon)
			var text = ""
			match typeof(property):
				TYPE_STRING:
					text = data_source.get_property(property)
				TYPE_DICTIONARY:
					if property.has("func_name"):
						var params = property.get("func_params", {})
						text = cfc.ov_utils.func_name_run(data_source, property["func_name"], params)
	
			if text:
				text = str(text)
			else:
				var can = false
				if typeof(property) == TYPE_STRING:
					if property in ["attack", "thwart", "scheme"] and data_source.has_method("get_can_action"):
						can = data_source.get_can_action(property)
					else:
						can = data_source.get_property("can_" + property, false)
				text = "0" if can else "-"
				
			var label = get_node("label_" + icon)
			var shadow = get_node("shadow_" + icon)			
			label.text = text
			shadow.text = text	
			
			#label.rect_min_size = Vector2(10, 10) *  offset_scale *owner_card.card_size / CFConst.CARD_SIZE
			label.rect_scale = Vector2(0.75, 0.75) *  offset_scale *owner_card.card_size / CFConst.CARD_SIZE
			var font_offset = font_offset_by_icon.get(icon, default_font_offset)
			label.rect_position.x = child.rect_position.x  + child.rect_size.x*child.rect_scale.x / 2  - label.rect_size.x*label.rect_scale.x/2 + (font_offset.x * label.rect_scale.x)#child.rect_position
			label.rect_position.y = child.rect_position.y + (font_offset * label.rect_scale).y
			#shadow.rect_min_size = label.rect_min_size 
			shadow.rect_scale = label.rect_scale
			shadow.rect_position = label.rect_position + (Vector2(3,3) * label.rect_scale)#child.rect_position
		else:
			#bug ?
			show_icons = false
			set_icons()
		
		if is_instance_valid(overlay):
			overlay.rect_position = up_left_corner
			overlay.rect_min_size = bottom_right_corner - up_left_corner
			overlay.rect_size = overlay.rect_min_size
		
		if show_icons:
			self.visible = true
		else:
			self.visible = false	
		pass


#horizontal cards (_horizontal: schemes...) are laid out like the others and
#turned 90 degrees on screen: their control on the board, or a parent (the
#focus preview turns its container, ViewportCardFocus $VBC). The icons turn
#back -90, in a landscape space (get_local_size), so they read upright. Not
#turned: nothing to undo
func _is_turned() -> bool:
	if !owner_card._horizontal:
		return false
	var degrees = fposmod(rad2deg(control.get_global_transform().get_rotation()), 360.0)
	return abs(degrees - 90.0) < 1.0

#the orientation the icons were last placed for (_orient)
var _turned_applied := false

func _orient():
	_turned_applied = _is_turned()
	if _turned_applied:
		rotation_degrees = -90
		position = Vector2(0, control.rect_size.y)
	else:
		rotation_degrees = 0
		position = Vector2()

#the size of the space the icons are placed in: the card's, landscape for a
#horizontal card
func get_local_size() -> Vector2:
	if _is_turned():
		return Vector2(control.rect_size.y, control.rect_size.x)
	return control.rect_size

#the effects the card is protected from, back to front (PROTECT_COLORS order)
func get_protected_effects(card) -> Array:
	var protected := {}
	for ability in PROTECT_ABILITIES:
		if card.get_property(ability, 0, true):
			for effect in PROTECT_ABILITIES[ability]:
				protected[effect] = true
	for check in PROTECT_CHECKS:
		var effects = check["effects"]
		#no need to run it: already protected from all its effects
		var needed = false
		for effect in effects:
			if !protected.has(effect):
				needed = true
		if !needed:
			continue
		var value = _run_protect_check(card, check["func"])
		#null: not available for this card (no such method)
		if value != null and bool(value) == check["result"]:
			for effect in effects:
				protected[effect] = true
	var result := []
	for effect in PROTECT_COLORS:
		if protected.has(effect):
			result.append(effect)
	return result

func _run_protect_check(card, func_name: String):
	match func_name:
		"SP.can_be_attacked":
			return SP.can_be_attacked(card, null)
		"SP.can_be_thwarted":
			return SP.can_be_thwarted(card, null)
	if card.has_method(func_name):
		return card.call(func_name)
	return null

#shows the shields of the effects the card is protected from: true if any
func display_shields() -> bool:
	if !SHOW_SHIELDS:
		return false
	var data_source = owner_card
	if owner_card.is_duplicate_of:
		data_source = owner_card.is_duplicate_of
	var effects = []
	if data_source and is_instance_valid(data_source) and owner_card.is_faceup:
		effects = get_protected_effects(data_source)
	if effects != _shield_effects or (effects and !is_instance_valid(_shields)):
		_build_shields(effects)
	if !effects:
		return false
	#placed each time: the card's size changes (focus, preview)
	var ratio = owner_card.card_size / CFConst.CARD_SIZE
	var center = get_local_size() * shield_center
	var count = _shields.get_child_count()
	for i in count:
		var shield: TextureRect = _shields.get_child(i)
		var size = (shield_size + shield_size_step * (count - 1 - i)) * ratio.x
		shield.rect_min_size = Vector2(size, size)
		shield.rect_size = shield.rect_min_size
		shield.rect_position = center - shield.rect_size / 2
	return true

func _build_shields(effects: Array):
	_shield_effects = effects
	if _shield_tween:
		_shield_tween.kill()
		_shield_tween = null
	if is_instance_valid(_shields):
		_shields.queue_free()
		remove_child(_shields)
	_shields = null
	var texture = load(SHIELD_TEXTURE_PATH) if effects and ResourceLoader.exists(SHIELD_TEXTURE_PATH) else null
	if !texture:
		return
	_shields = Control.new()
	_shields.name = "protection_shields"
	_shields.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_shields)
	#back (biggest) first: drawn behind
	for effect in effects:
		var shield = TextureRect.new()
		shield.name = "shield_" + effect
		shield.texture = texture
		shield.expand = true
		shield.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		shield.mouse_filter = Control.MOUSE_FILTER_IGNORE
		shield.self_modulate = PROTECT_COLORS[effect]
		_shields.add_child(shield)
	#the glow: the whole group's modulate pulses (alpha > 1)
	_shield_tween = _shields.create_tween().set_loops()
	_shield_tween.tween_property(_shields, "modulate", Color(1, 1, 1, shield_glow_alpha), shield_pulse_time).set_trans(Tween.TRANS_SINE)
	_shield_tween.tween_property(_shields, "modulate", Color(1, 1, 1, 0), shield_pulse_time).set_trans(Tween.TRANS_SINE)

#where the traits label is centered on a card of this type, in pixels of a
#TRAITS_REFERENCE_SIZE picture, without the card's _side_icons_meta
func get_default_traits_center(type_code) -> Vector2:
	return Vector2(TRAITS_REFERENCE_SIZE.x / 2 + traits_x_offset_by_type_code.get(type_code, 0.0),
			traits_y_by_type_code.get(type_code, traits_default_y))

#with the card's (or its alternate art's) _side_icons_meta "traits"
func get_traits_center(type_code) -> Vector2:
	var center = get_default_traits_center(type_code)
	var meta = owner_card.get_side_icons_meta() if owner_card.has_method("get_side_icons_meta") \
			else owner_card.get_property("_side_icons_meta", {})
	if typeof(meta) == TYPE_DICTIONARY and typeof(meta.get("traits")) == TYPE_DICTIONARY:
		center.x = float(meta["traits"].get("x", center.x))
		center.y = float(meta["traits"].get("y", center.y))
	return center

func _create_traits_label():
	traits_background = ColorRect.new()
	traits_background.name = "traits_background"
	traits_background.color = traits_background_color
	traits_background.mouse_filter = Control.MOUSE_FILTER_IGNORE
	traits_background.visible = false
	add_child(traits_background)

	traits_label = Label.new()
	traits_label.name = "traits_label"
	traits_label.add_font_override("font", get_traits_font())
	traits_label.add_color_override("font_color", traits_text_color)
	traits_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	traits_label.visible = false
	add_child(traits_label)

#the traits label's own copy of its font: cfc.get_font shares one
#DynamicFont per file, its spacing would change for every other user.
#Created once, shared by all the traits labels
static func get_traits_font() -> DynamicFont:
	var key = TRAITS_FONT + "|traits_label"
	if cfc.fonts.has(key):
		return cfc.fonts[key]
	var font: DynamicFont = cfc.get_font(TRAITS_FONT, TRAITS_FONT_LOAD_SIZE).duplicate()
	font.size = TRAITS_FONT_LOAD_SIZE
	font.extra_spacing_char = TRAITS_LETTER_SPACING
	font.extra_spacing_space = TRAITS_SPACE_SPACING
	cfc.fonts[key] = font
	return font

#the traits with a non zero trait_ property, printed ones first (in their
#printed order), then the others
static func _ordered_traits(traits: Dictionary, printed_order: Array) -> Array:
	var result = []
	for trait in printed_order:
		if traits.has(trait):
			result.append(trait)
	for trait in traits:
		if !trait in result:
			result.append(trait)
	return result

#"brotherhood_of_mutants" -> "BROTHERHOOD OF MUTANTS."
static func trait_display_text(trait: String) -> String:
	var text = trait.replace("_", " ").to_upper()
	if !text.ends_with("."):
		text += "."
	return text

#the printed traits of the card: {trait: true}, and their printed order
#(cached for the card's code)
var _printed_traits_code = null
var _printed_traits_cache := []
func _get_printed_traits(card) -> Array:
	var code = card.get_property("_code", "")
	if code == _printed_traits_code:
		return _printed_traits_cache
	var printed := {}
	var order := []
	_printed_traits_code = code
	_printed_traits_cache = [printed, order]
	var card_data = cfc.get_card_by_id(code)
	if !card_data:
		return _printed_traits_cache
	for key in card_data:
		if key.begins_with("trait_") and card_data[key]:
			printed[key.trim_prefix("trait_")] = true
	var printed_string = card_data.get("traits", "")
	if typeof(printed_string) == TYPE_STRING and printed_string:
		order += cfc._split_traits(printed_string)
	return _printed_traits_cache

#shows the traits label if the card's traits differ from its printed ones.
#Returns true if it is shown
#the card's own trait_ properties (no alterants): {trait: true}
static func _own_traits(card) -> Dictionary:
	var result := {}
	for key in card.properties:
		if key.begins_with("trait_") and card.properties[key]:
			result[key.trim_prefix("trait_")] = true
	return result

#the card's current traits, computed as cheaply as possible: alterants are
#only run for the traits something in the game can alter. With a wildcard
#trait alterant (Rogue, Absorbing Man), all traits are checked, within the
#frame budget: returns null when out of budget (retried next frame)
func _get_current_traits(card, printed: Dictionary):
	var own = _own_traits(card)
	var altered = CFScriptUtils.altered_properties_with_prefix("trait_")
	#wildcard alterants with "trigger": "self" (Rogue, Absorbing Man) only
	#alter their own card
	if altered["wildcard"] or altered["wildcard_cards"].has(card):
		return _get_wildcard_traits(card, printed, own, altered["names"])
	if !altered["names"]:
		return own
	var candidates = {}
	for trait in own:
		candidates[trait] = true
	for trait in printed:
		candidates[trait] = true
	for property in altered["names"]:
		candidates[property.trim_prefix("trait_")] = true
	var result = {}
	for trait in candidates:
		if card.get_property("trait_" + trait, 0, true):
			result[trait] = true
	return result

#the traits a wildcard alterant (Rogue, Absorbing Man, Hope Summers) can
#give: the ones printed on the cards in play, and on the cards saved in the
#card's variables (Rogue's touched characters, even after they left play),
#plus the card's printed and own traits and the ones altered by name.
#Checking every trait of the game took ~300 ms (each with its alterants)
func _wildcard_candidate_traits(card, printed: Dictionary, own: Dictionary, names: Array) -> Array:
	var candidates = {}
	for trait in printed:
		candidates[trait] = true
	for trait in own:
		candidates[trait] = true
	for property in names:
		candidates[property.trim_prefix("trait_")] = true
	var sources = []
	if cfc.NMAP.has("board") and is_instance_valid(cfc.NMAP.board):
		sources += cfc.NMAP.board.get_all_cards()
	for value in card.script_variables.values():
		if typeof(value) == TYPE_ARRAY:
			for item in value:
				if typeof(item) == TYPE_OBJECT and is_instance_valid(item) and item.get("properties") != null:
					sources.append(item)
	for source in sources:
		if source == card or !is_instance_valid(source):
			continue
		for trait in _own_traits(source):
			candidates[trait] = true
	return candidates.keys()

#the current traits of a card altered by a wildcard alterant, checked a few
#candidates at a time within the frame budget. null until complete (the
#label keeps its previous state). Kept TRAITS_WILDCARD_CACHE_MS once complete
func _get_wildcard_traits(card, printed: Dictionary, own: Dictionary, names: Array):
	var now = OS.get_ticks_msec()
	if _wildcard_candidates == null:
		if _wildcard_traits_cache != null and now - _wildcard_traits_time < TRAITS_WILDCARD_CACHE_MS:
			_wildcard_recheck_pending = true
			return _wildcard_traits_cache
		_wildcard_candidates = _wildcard_candidate_traits(card, printed, own, names)
		_wildcard_partial = {}
	while _wildcard_candidates:
		if !cfc.has_frame_budget("traits_label"):
			return null
		var trait = _wildcard_candidates.pop_back()
		var start_usec = OS.get_ticks_usec()
		if card.get_property("trait_" + trait, 0, true):
			_wildcard_partial[trait] = true
		cfc.spend_frame_budget("traits_label", OS.get_ticks_usec() - start_usec)
	_wildcard_candidates = null
	_wildcard_traits_cache = _wildcard_partial
	_wildcard_traits_time = now
	return _wildcard_traits_cache

#returns true if this card should display traits override (when available)
#cards on the board only
#A facedown card has no traits to show (its properties are hidden)
#Also don't display it for attachments, I've seen weird bugs with tucked cards, etc...
func can_display_traits_override(data_source) -> bool:
	if !data_source or !is_instance_valid(data_source):
		return false
		
	if !data_source.is_onboard():
		return false
	if !data_source.is_faceup:
		return false
		
	if !data_source.has_method("get_all_traits"):
		return false	
	
	#skip attachments
	if data_source.current_host_card:
		return false
	
	return true

func display_traits() -> bool:
	_traits_refresh_pending = false
	if !is_instance_valid(traits_label):
		return false

	#cards on the board only, and the duplicates (preview, zoom) of a card on
	#the board
	var data_source = owner_card
	if owner_card.is_duplicate_of:
		data_source = owner_card.is_duplicate_of
	if !can_display_traits_override(data_source):
		traits_label.visible = false
		traits_background.visible = false
		return false

	var printed_data = _get_printed_traits(data_source)
	var printed: Dictionary = printed_data[0]
	var current = _current_traits_cache
	#a duplicate reuses what the original's side icons computed
	if current == null and data_source != owner_card:
		var origin_icons = data_source.get("side_icons")
		if origin_icons and is_instance_valid(origin_icons):
			current = origin_icons._current_traits_cache
	if current == null:
		current = _get_current_traits(data_source, printed)
		if current == null:
			#out of frame budget: the label keeps its state until next frame
			_traits_refresh_pending = true
			return traits_label.visible
		_current_traits_cache = current
	traits_label.visible = false
	traits_background.visible = false
	if current.size() == printed.size():
		var same = true
		for trait in current:
			if !printed.has(trait):
				same = false
				break
		if same:
			return false
	#all printed traits lost: no text, the background still hides them

	var texts = []
	for trait in _ordered_traits(current, printed_data[1]):
		texts.append(trait_display_text(trait))
	var text = PoolStringArray(texts).join(" ")
	traits_label.text = text

	var type_code = data_source.get_property("type_code", "")
	var card_scale = owner_card.card_size / TRAITS_REFERENCE_SIZE
	var font = traits_label.get_font("font")
	var text_size = font.get_string_size(text) if text else Vector2(0, font.get_height())
	#scale of the label, in reference pixels
	var ref_scale = traits_font_height / max(1.0, font.get_height())
	if text_size.x * ref_scale > traits_max_width:
		ref_scale = traits_max_width / text_size.x
	var label_ref_size = text_size * ref_scale
	var center = get_traits_center(type_code)
	var center_x = center.x
	var center_y = center.y
	var label_ref_position = Vector2(center_x, center_y) - label_ref_size / 2

	traits_label.rect_size = text_size
	traits_label.rect_scale = Vector2.ONE * ref_scale * card_scale
	traits_label.rect_position = label_ref_position * card_scale
	traits_label.visible = true

	#the background fits the text. No text (all printed traits lost): it
	#still hides the whole printed traits line
	var background_ref_size = label_ref_size
	if !text:
		background_ref_size.x = traits_max_width
	background_ref_size += traits_background_padding * 2
	var fade = _traits_background_fade()
	background_ref_size += fade * 2
	traits_background.rect_position = (Vector2(center_x, center_y) - background_ref_size / 2) * card_scale
	traits_background.rect_size = background_ref_size * card_scale
	_update_traits_background_color()
	traits_background.visible = true
	return true

#the fade of the background's edges, in reference pixels: only with the
#colour from the picture (a flat traits_background_color has no shader)
func _traits_background_fade() -> Vector2:
	if !traits_background_average_color:
		return Vector2.ZERO
	return traits_background_fade

#the background's colour: the dominant colour of the card picture around it
#(a shader samples the picture's texture just outside the background:
#under it and on the lower part of its sides, i.e. the text box, not the
#art), or traits_background_color
func _update_traits_background_color():
	var art = null
	if traits_background_average_color and is_instance_valid(owner_card.card_front):
		art = owner_card.card_front.get("art")
	var texture = art.texture if is_instance_valid(art) else null
	if !texture:
		if traits_background.material:
			traits_background.material = null
		traits_background.color = traits_background_color
		traits_label.material = null
		var luminance = 0.299 * traits_background_color.r + 0.587 * traits_background_color.g + 0.114 * traits_background_color.b
		traits_label.add_color_override("font_color",
				traits_text_light_color if luminance < traits_light_text_under else traits_text_color)
		return
	var art_size = art.rect_size
	if !art_size.x or !art_size.y:
		art_size = owner_card.card_size
	var texture_size = texture.get_size()
	if !texture_size.x or !texture_size.y:
		return
	#the picture is shown STRETCH_KEEP_ASPECT_COVERED (CardFront.set_texture):
	#scaled to cover the card, centred
	var cover_scale = max(art_size.x / texture_size.x, art_size.y / texture_size.y)
	var shown_size = texture_size * cover_scale
	var shown_position = art.rect_position + (art_size - shown_size) / 2
	var region_position = (traits_background.rect_position - shown_position) / shown_size
	var region_size = traits_background.rect_size / shown_size
	var card_scale = owner_card.card_size / TRAITS_REFERENCE_SIZE
	var margin = traits_background_sample_margin * card_scale / shown_size

	if !traits_background.material:
		var material = ShaderMaterial.new()
		material.shader = AVERAGE_COLOR_SHADER
		traits_background.material = material
	traits_background.material.set_shader_param("source", texture)
	traits_background.material.set_shader_param("region",
			Color(region_position.x, region_position.y, region_size.x, region_size.y))
	traits_background.material.set_shader_param("margin", margin)
	#the fade, in uv of the background
	var fade = _traits_background_fade() * card_scale
	var background_size = traits_background.rect_size
	traits_background.material.set_shader_param("fade", Vector2(
			fade.x / max(1.0, background_size.x), fade.y / max(1.0, background_size.y)))
	#the shader multiplies its colour by the ColorRect's
	traits_background.color = Color(1, 1, 1)

	#the text: the same colour computation, black or light grey depending on it
	if !traits_label.material:
		var label_material = ShaderMaterial.new()
		label_material.shader = AVERAGE_COLOR_SHADER
		label_material.set_shader_param("text_mode", true)
		traits_label.material = label_material
	var text_material: ShaderMaterial = traits_label.material
	text_material.set_shader_param("source", texture)
	text_material.set_shader_param("region",
			Color(region_position.x, region_position.y, region_size.x, region_size.y))
	text_material.set_shader_param("margin", margin)
	text_material.set_shader_param("text_dark", traits_text_color)
	text_material.set_shader_param("text_light", traits_text_light_color)
	text_material.set_shader_param("light_text_under", traits_light_text_under)
	#the shader only keeps the glyphs' alpha
	traits_label.add_color_override("font_color", Color(1, 1, 1))
