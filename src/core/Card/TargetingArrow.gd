# Handles drawing an Object's (primarily a card's) targeting arrow
# and specifying the final target
class_name TargetingArrow
extends Line2D

# Emitted whenever the object spawns a targeting arrow.
signal initiated_targeting
# Emitted whenever the object has selected a target.
signal target_selected(target)
# Emitted whenever the target arrow hovers over a valid target.
signal potential_target_found(target)
# We use this to track multiple potential target objects
# when our owner_card is about to target them.
var _potential_targets := []
# If true, the targeting arrow will be drawn towards the mouse cursor
var is_targeting := false
# Used to store a card succesfully targeted.
# It should be cleared from whichever effect requires a target.
# once it is used
var target_object : Node = null
# Stores a reference to the Card that is hosting this node
onready var owner_object = get_parent()
onready var z_index_owner_object = get_parent()
onready var label = $PanelContainer/Label
var is_optional = true

enum DISPLAY_MODE {
	NORMAL,
	SHADOW
}

var display_mode = DISPLAY_MODE.NORMAL

func set_display_mode(mode):
	display_mode = mode

var valid_targets: Array = []
var _stored_destination = null
var _show_arrow_head = true

func set_destination(_dest):
	_stored_destination = _dest

func get_stored_destination_position():
	if !_stored_destination:
		return Vector2(0,0)
		
	if (_stored_destination is Vector2):
		return _stored_destination
	#else it's an object.
	if !is_instance_valid(_stored_destination):
		return Vector2(0,0)
		
	if _stored_destination.has_method("get_global_center"):
		  return _stored_destination.get_global_center()
	
	return _stored_destination.get_global_position() + Vector2(40,40)

func reset_destination():
	set_destination(null)
	
func set_valid_targets (objects):
	valid_targets = objects

func get_valid_targets():
	return valid_targets

func _ready() -> void:
	# We set the targetting arrow modulation to match our config specification
	set_arrow_color(CFConst.TARGETTING_ARROW_COLOUR)
	# warning-ignore:return_value_discarded
	$ArrowHead/Area2D.connect("area_entered", self, "_on_ArrowHead_area_entered")
	# warning-ignore:return_value_discarded
	$ArrowHead/Area2D.connect("area_exited", self, "_on_ArrowHead_area_exited")
	self.z_index = CFConst.Z_INDEX_BOARD_CARDS_ABOVE + 1

func show_arrow_head():
	_show_arrow_head = true
	
func hide_arrow_head():
	_show_arrow_head = false
	
func set_text(_text):
	label.text = _text
	var dynamic_font = cfc.get_font("res://fonts/Bangers-Regular.ttf", 32)	
	label.add_font_override("font", dynamic_font)	
	label.visible = true
	$PanelContainer.visible = true
	if !_text:
		$PanelContainer.visible = false
		label.visible = false

var _modulate_direction = 1
func _process(_delta: float) -> void:
	if is_targeting:
		var destination = get_stored_destination_position()
		var pointing_to = destination
		if !pointing_to:
			if gamepadHandler.is_mouse_input():
				pointing_to = cfc.NMAP.board.mouse_pointer.determine_global_mouse_pos()	
			else:
				pointing_to = gamepadHandler.get_approx_position()
		_draw_targeting_arrow(pointing_to)
		
	match display_mode:
		DISPLAY_MODE.SHADOW:
			$Highlight.width = 5
			
			if _stored_destination and is_instance_valid(_stored_destination):
				if _stored_destination.visible:
					self.visible = true
				else:
					self.visible = false
					return
			
			var min_z_index = CFConst.Z_INDEX_BOARD_CARDS_ABOVE
			var owner_z_index = CFConst.Z_INDEX_ANNOUNCER
			if z_index_owner_object and is_instance_valid(z_index_owner_object) and "z_index" in z_index_owner_object:
				owner_z_index = z_index_owner_object.z_index
			
			var base_index = min(owner_z_index, min_z_index)
				
			self.z_as_relative = false
			self.z_index = base_index - 1

			if _stored_destination and is_instance_valid(_stored_destination):
				if "z_index" in _stored_destination:
					_stored_destination.z_as_relative = false
					_stored_destination.z_index = base_index
				else:
					var parent = _stored_destination.get_parent()
					if parent and  "z_index" in parent:
						parent.z_index = base_index

			$Highlight.z_as_relative = false
			$Highlight.z_index = self.z_index -1
			var modulate_modification = 1 + _delta * _modulate_direction
			var the_max = $Highlight.modulate.r
			if $Highlight.modulate.g > the_max:
				the_max = $Highlight.modulate.g 
			if $Highlight.modulate.b > the_max:
				the_max = $Highlight.modulate.b
			if the_max * modulate_modification < 0.5:
				_modulate_direction = 1	 
			elif the_max * modulate_modification > 2:
				_modulate_direction = -1
			else:	 					
				$Highlight.modulate *= modulate_modification
				$HighlightArrowHead.modulate *= modulate_modification

				if $Highlight.modulate.a > 1:
					$Highlight.modulate.a = 1
				if $HighlightArrowHead.modulate.a > 1:
					$HighlightArrowHead.modulate.a = 1														

#colours brighter than 1 glow (e.g. Color(0, 0.4, 1) * 1.3). Only the red,
#green and blue go above 1: multiplying a Color also multiplies its alpha,
#and an alpha above 1 blends "negatively", subtracting what is drawn under
#(the highlight): a green arrow showed purple inside
#Inner line and outer line (highlight): the colour times
#CFConst.TARGET_ARROW_INNER_BRIGHTNESS / TARGET_ARROW_OUTER_BRIGHTNESS
func set_arrow_color(_color):
	var inner_color = _opaque(_color * CFConst.TARGET_ARROW_INNER_BRIGHTNESS)
	default_color = inner_color
	$ArrowHead.color = inner_color
	$Line.default_color = inner_color

	var outer_color = _opaque(_color * CFConst.TARGET_ARROW_OUTER_BRIGHTNESS)
	outer_color.a = CFConst.TARGET_ARROW_OUTER_ALPHA
	$Highlight.default_color = outer_color
	$HighlightArrowHead.color = outer_color
	#the shadow arrows pulse by changing these (see _process): white is
	#"as is". (They used to be the colour too, which squared it)
	$Highlight.modulate = Color.white
	$HighlightArrowHead.modulate = Color.white

#the colour, with its alpha back to at most 1
static func _opaque(color: Color) -> Color:
	color.a = min(color.a, 1.0)
	return color
	
	
func show_me():
	$ArrowHead/Area2D.monitoring = true
	$Highlight.visible =  true
	match display_mode:
		DISPLAY_MODE.SHADOW:
			$Line.visible = false
			$ArrowHead.visible = false			
		_:
			$Line.visible = true	
			$ArrowHead.visible = _show_arrow_head			
	$HighlightArrowHead.visible = _show_arrow_head
		
func hide_me():
	$ArrowHead.visible = false
	$ArrowHead/Area2D.monitoring = false
	$Highlight.visible = false
	$Line.visible = false
	$HighlightArrowHead.visible = false
	label.visible = false
	$PanelContainer.visible = false

func clear_points():
	.clear_points()
	$Line.clear_points()
	$Highlight.clear_points()
	
#The arrow's colour, from the task that picks the target and the tasks
#that then act on that target (related_definitions: the next tasks of the
#script whose subject is "previous", e.g. Sonic Rifle's "nop" picks an
#enemy, then deal_damage and mod_tokens confused act on it). First match,
#over all of these tasks, in this order:
# 1. a mod_tokens placing a token of TARGET_ARROW_COLOR_BY_TOKEN (stunned
#    green, confused purple): the rarest, most specific effect
# 2. a task name of TARGET_ARROW_COLOR_BY_NAME (attack, damage: red)
# 3. a tag of TARGET_ARROW_COLOR_BY_TAG (attack red, thwart blue)
#Otherwise the default colour (blue)
func set_color_from_script(script_definition, related_definitions := []):
	set_arrow_color(_color_for_definitions([script_definition] + related_definitions))

static func _color_for_definitions(definitions: Array) -> Color:
	for definition in definitions:
		if definition.get("name", "") != "mod_tokens":
			continue
		var token_name = definition.get("token_name", "")
		if typeof(token_name) != TYPE_STRING or !CFConst.TARGET_ARROW_COLOR_BY_TOKEN.has(token_name):
			continue
		#removing a stun is not stunning
		var modification = definition.get("modification", 1)
		if typeof(modification) in [TYPE_INT, TYPE_REAL] and modification <= 0:
			continue
		return CFConst.TARGET_ARROW_COLOR_BY_TOKEN[token_name]
	for definition in definitions:
		var s_name = definition.get("name", "")
		if CFConst.TARGET_ARROW_COLOR_BY_NAME.has(s_name):
			return CFConst.TARGET_ARROW_COLOR_BY_NAME[s_name]
	for definition in definitions:
		var tags = definition.get("tags", [])
		if typeof(tags) != TYPE_ARRAY:
			continue
		for tag in tags:
			if CFConst.TARGET_ARROW_COLOR_BY_TAG.has(tag):
				return CFConst.TARGET_ARROW_COLOR_BY_TAG[tag]
	return CFConst.TARGETTING_ARROW_COLOUR


# Will generate a targeting arrow on the card which will follow the mouse cursor.
# The top card hovered over by the mouse cursor will be highlighted
# and will become the target when complete_targeting() is called
#related_definitions: the tasks acting on the target afterwards (colour,
#see set_color_from_script)
func initiate_targeting(_valid_targets, _script_definition:Dictionary = {}, emit_signal = true, related_definitions := []) -> void:
	#for performance reasons it is sometimes possible the owner has removed this arrow from its children list
	if !owner_object.is_a_parent_of(self):
		owner_object.add_child(self)
	#the owner may have stopped processing (a card asleep in a pile,
	#CardTemplate._can_sleep_in_pile): the arrow follows the mouse in
	#_process, without it, it stays frozen where it was last drawn
	set_process(true)
	if owner_object.has_method("wake_processing"):
		owner_object.wake_processing()
	set_valid_targets(_valid_targets)
	set_color_from_script(_script_definition, related_definitions)
	if !_script_definition.get("is_optional_target", true):
		is_optional = false
	is_targeting = true
	show_me()
	emit_signal("initiated_targeting")
	if emit_signal:
		scripting_bus.emit_signal("initiated_targeting", owner_object)


func cancel_targeting() -> void:
	#TODO send another signal
	if !is_targeting:
		return
	
	if !is_optional:
		return
	
	reset_destination()		
	is_targeting = false
	clear_points()
	hide_me()	
	emit_signal("target_selected",target_object)
	scripting_bus.emit_signal("target_selected", owner_object, {"target": target_object})		
# Will end the targeting process.
#
# The top targetable object which is hovered (if any) will become the target and inserted
# into the target_object property for future use.
func complete_targeting() -> void:
	if !is_targeting:
		return
		
	if !len(_potential_targets):
		return
		
	var tc = _potential_targets.back()
	if !(tc in valid_targets):
		return
		
	# We don't want to emit a signal, if the card is a dummy viewport card
	# or we already selected a target during dry-run
	if owner_object.get_parent() != null \
			and owner_object.get_parent().name != "Viewport":
		# We make the targeted card also emit a targeting signal for automation
		scripting_bus.emit_signal("card_targeted", tc,
				{"targeting_source": owner_object})
	target_object = tc
	reset_destination()	
	is_targeting = false
	clear_points()
	hide_me()

	GameRecorder.add_entry(GameRecorder.ACTIONS.TARGET, target_object.canonical_id, "targeting " + target_object.canonical_name)	
	scripting_bus.emit_signal("target_selected", owner_object, {"target": target_object})	
	emit_signal("target_selected",target_object)

#for internal testing
func force_select_target(target) -> bool:
	if !(target in valid_targets):
		return false
	_potential_targets.append(target)
	complete_targeting()
	return true

# Triggers when a targetting arrow hovers over another card while being dragged
#
# It takes care to highlight potential cards which can serve as targets.
func _on_ArrowHead_area_entered(area: Area2D) -> void:
	
	#Code for targeting Top card of Piles
	var area_class = area.get_class()
	if area_class == "CardContainer" and area.has_method("get_top_card"):
		var top_card = area.get_top_card()
		if top_card:
			area = top_card
			
	if !(area in valid_targets):
		return
			
	if area.get_class() == 'Card' and not area in _potential_targets:

		_potential_targets.append(area)
		if 'highlight' in owner_object:
			owner_object.highlight.highlight_potential_card(
					CFConst.TARGET_HOVER_COLOUR, _potential_targets)
		emit_signal("potential_target_found", area)


# Triggers when a targetting arrow stops hovering over a card
#
# It clears potential highlights and adjusts potential cards as targets
func _on_ArrowHead_area_exited(area: Area2D) -> void:
	#Code for targeting Top card of Piles
	var area_class = area.get_class()
	if area_class == "CardContainer" and area.has_method("get_top_card"):
		var top_card = area.get_top_card()
		if top_card:
			area = top_card
				
	if area.get_class() == 'Card' and area in _potential_targets:
		# We remove the card we stopped hovering from the _potential_targets
		_potential_targets.erase(area)
		# And we explicitly hide its cards focus since we don't care about it anymore
		if 'highlight' in area:
			area.highlight.set_highlight(false)
		# Finally, we make sure we highlight any other cards we're still hovering
		if not _potential_targets.empty() and 'highlight' in owner_object:
			owner_object.highlight.highlight_potential_card(
				CFConst.TARGET_HOVER_COLOUR,
				_potential_targets)


# Draws a curved arrow, from the center of a card, to the mouse pointer
#see _draw_targeting_arrow
const MAX_ARROW_POINTS := 300
#length of the line the arrowhead covers (pixels)
const ARROW_HEAD_COVERS := 15.0

#a point can be drawn to if it is on screen, or off screen by less than the
#size of the screen (the set_aside pile is), and is a real number
func _is_drawable_position(point) -> bool:
	if typeof(point) != TYPE_VECTOR2:
		return false
	if is_nan(point.x) or is_nan(point.y) or is_inf(point.x) or is_inf(point.y):
		return false
	var screen = get_viewport_rect()
	return screen.grow_individual(screen.size.x, screen.size.y, screen.size.x, screen.size.y).has_point(point)

func _draw_targeting_arrow(destination = null) -> void:
	if (!destination):
		destination = get_stored_destination_position()
	# This variable calculates the card center's position on the whole board
	var card_half_size
	if "rect_size" in owner_object:
		card_half_size = owner_object.rect_size/2 * owner_object.rect_scale #* cfc.screen_scale
	else: 
		card_half_size = owner_object.card_size/2 * owner_object.scale #* cfc.screen_scale
	var centerpos = global_position + card_half_size #* scale
	# We want the line to be drawn anew every frame
	clear_points()
	#an end far off screen (another player's hand is, on purpose): don't
	#draw. The line would be thousands of points long, more than the canvas
	#polygon buffer takes ("buffer_ofs_after > data.polygon_buffer_size")
	if !_is_drawable_position(centerpos) or !_is_drawable_position(destination):
		modulate.a = 0.0
		return
	modulate.a = 1.0
	# The final position is the mouse position,
	# but we offset it by the position of the card center on the map
	var final_point =  destination \
			- (position + card_half_size)
	var curve = Curve2D.new()
#		var middle_point = centerpos + (get_global_mouse_position() - centerpos)/2
#		var middle_dir_to_vpcenter = middle_point.direction_to(get_viewport().size/2)
#		var offmid = middle_point + middle_dir_to_vpcenter * 50
	# Our starting point has to be translated to the local position of the Line2D node
	# The out control point is the direction to the screen center,
	# with a magnitude that I found via trial and error to look good
	curve.add_point(to_local(centerpos),
			Vector2(0,0),
			centerpos.direction_to(get_viewport().size/2) * 75)
#		curve.add_point($TargetLine.to_local(offmid), Vector2(0,0), Vector2(0,0))
	# Our end point also has to be translated to the local position of the Line2D node
	# The in control point is likewise the direction to the screen center
	# with a magnitude that I found via trial and error to look good
	curve.add_point(to_local(position +
			card_half_size + final_point),
			Vector2(0, 0), Vector2(0, 0))
	# Finally we use the Curve2D object to get the points which will be drawn
	# by our lined2D
	#at most MAX_ARROW_POINTS points, whatever the length (the default bake
	#interval, 5px, is kept for arrows up to MAX_ARROW_POINTS * 5px)
	curve.bake_interval = max(5.0, curve.get_baked_length() / MAX_ARROW_POINTS)
	var curve_points = curve.get_baked_points()
	#set_points(curve_points)
	$Highlight.set_points(curve_points)
	$Line.set_points(curve_points)
	
	# We place the arrowhead to start from the last point in the line2D
	$ArrowHead.position = $Highlight.get_point_position(
			$Highlight.get_point_count( ) - 1)
	# We delete the last Line2D points, because the arrowhead will be
	# covering those areas: the ones less than ARROW_HEAD_COVERS from its tip
	# (3 points at the default bake interval, as before)
	var arrow_tip = $ArrowHead.position
	while $Highlight.get_point_count() > 2:
		var last_point = $Highlight.get_point_position($Highlight.get_point_count() - 1)
		if last_point.distance_to(arrow_tip) >= ARROW_HEAD_COVERS:
			break
		$Line.remove_point($Line.get_point_count( ) - 1)
		$Highlight.remove_point($Highlight.get_point_count( ) - 1)
	# We setup the angle the arrowhead is pointing by finding the angle of
	# the last point on the line towards the mouse position
	$ArrowHead.rotation = $Highlight.get_point_position(
				$Highlight.get_point_count( ) - 1).direction_to(
				to_local(position + card_half_size + final_point)).angle()

	$HighlightArrowHead.position = $ArrowHead.position
	$HighlightArrowHead.rotation =  $ArrowHead.rotation
	$PanelContainer.rect_position = $ArrowHead.position + Vector2(15, -15)
