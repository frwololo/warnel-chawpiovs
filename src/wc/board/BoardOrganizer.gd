# warning-ignore-all:RETURN_VALUE_DISCARDED
class_name BoardOrganizer
extends Reference

enum BOX_TYPES {
	HORIZONTAL,
	VERTICAL
}

var card_size := CFConst.CARD_SIZE
var card_play_scale := CFConst.PLAY_AREA_SCALE

var my_name
#hero whose zone this organizer lays out (0 for none)
var my_hero_id := 0
var box_type = BOX_TYPES.HORIZONTAL
var my_children:= []
var my_absolute_position: Vector2
var my_size:= Vector2(1,1)
var my_scale: float = 1

#a background drawn behind the whole box (the def's "bg_color", with
#"bg_corner_radius" and "bg_margin" in pixels), e.g. the mission area
var bg_color = null
var bg_corner_radius := 12
var bg_margin := 8
var _bg_panel: Panel = null

#"movable": true in the def: an icon (MOVE_ICON) at the top left of the
#box, dragged to move the whole box and its cards
const MOVE_ICON := "res://assets/icons/move.png"
const MOVE_ICON_SIZE := 20
var movable := false
var _move_icon: TextureRect = null
var _dragging := false
var _drag_offset := Vector2()
#while dragged, the box isn't laid out again (a full layout and every card
#moved, each mouse motion): its cards are hidden, only its background and
#icon follow the mouse, the box is laid out where it's dropped
var _drag_start := Vector2()
var _drag_bg_start := Vector2()
var _drag_icon_start := Vector2()
var _drag_hidden := []

#"tooltip": "text" (bbcode) in the def: a question mark icon (HELP_ICON),
#left of the move icon, showing the text in a panel while hovered
const HELP_ICON := "res://assets/icons/question.png"
const HELP_PANEL_WIDTH := 420
var tooltip := ""
var _help_icon: TextureRect = null
var _help_panel: PanelContainer = null
var _drag_help_start := Vector2()

#to compute scale
var max_size: Vector2
var min_size: Vector2
var spacer:Vector2
# Declare member variables here. Examples:
# var a = 2
# var b = "text"

func string_to_box_type(string):
	if string.to_lower() == "vertical":
		return BOX_TYPES.VERTICAL
	return BOX_TYPES.HORIZONTAL

func set_absolute_position(position):
	my_absolute_position = position

func setup(def:Dictionary, hero_id, _scale = 0):
	my_name = def.get("name", "")
	my_hero_id = int(hero_id) if hero_id else 0
	my_scale = _scale if _scale else def.get("scale", 1)
	
	spacer = Vector2(50,50) *  cfc.hardcoded_positions_modifier.x
	
	box_type = string_to_box_type(def.get("type", "horizontal"))
	if def.has("bg_color"):
		bg_color = Color(def["bg_color"])
		bg_corner_radius = def.get("bg_corner_radius", bg_corner_radius)
		bg_margin = def.get("bg_margin", bg_margin)
	movable = def.get("movable", false)
	tooltip = def.get("tooltip", "")
	var x = def.get("x", 0)
	var y = def.get("y", 0)
	my_absolute_position = Vector2(x, y)
	var hero_id_str = ""
	if hero_id:
		hero_id_str = str(hero_id)

	var width = def.get("width", 1)
	var height = def.get("height", 1)
	my_size = Vector2(width, height)

	var max_width = def.get("max_width", 0)
	if max_width and gameData.get_team_size() == 1:
		max_width = max_width * 1.2
	var max_height = def.get("max_height", 0)
	max_size = Vector2(max_width, max_height)

	var min_width = def.get("min_width", 1)
	var min_height = def.get("min_height", 1)
	min_size = Vector2(min_width, min_height)
	
	var children = def.get("children", [])
	for child in children:
		var type = child.get("type", "")
		var new_child
		match type:
			"horizontal","vertical":
				new_child = new_instance()
				new_child.setup(child, hero_id, my_scale)
			"pile":
				new_child = cfc.NMAP.get(child.get("name", "") + hero_id_str, null)
				if new_child:
					new_child.faceup_cards = child.get("faceup", new_child.faceup_cards)
					new_child.can_view_if_faceup = child.get("can_view", new_child.can_view_if_faceup)
					#extra_player_decks "groups" (Daredevil's Sense deck: player_ghostable_pile)
					for group in child.get("groups", []):
						new_child.add_to_group(group)
			"grid":
				new_child = cfc.NMAP.board.get_grid(child.get("name", "") + hero_id_str)
			_:
				new_child = null
		if new_child:		
			var child_data = {
				"name": child.get("name", "") + hero_id_str,
				"absolute_position": Vector2(0, 0),			
				"position": Vector2(0, 0),
				"size": Vector2(0,0),
				"scale" : child.get("scale", 1),
				"cards_to_display": 0,
				"item" : new_child,
				"type" : type,
				#an empty grid with this flag takes no room at all (by default,
				#an empty grid still takes a spacer)
				"take_no_space_if_empty": child.get("take_no_space_if_empty", false),
			}
			my_children.append(child_data)


func compute_spacer_size(child_data):
	var new_scale = my_scale * child_data["scale"] 
	#add a bit of spacing
	var size = CFConst.CARD_SIZE + spacer
	return new_scale * size 

func compute_pile_size(child_data):
	var child = child_data["item"]
	if !child as Pile:
		return Vector2(1,1)	
		
	var new_scale = my_scale * child_data["scale"] 

	#add a bit of spacing

	var size = child.card_size + spacer


	return new_scale * size 

func compute_grid_size(child_data):	
	var child = child_data["item"]
	if !child as BoardPlacementGrid:
		return Vector2(1,1)
	
	var cards = child.get_all_cards()
	if !cards:
		if child_data.get("take_no_space_if_empty", false):
			return Vector2(0, 0)
		return  my_scale * spacer
	
	#grids have this square shape
	var tmp = child.card_size
	var max_axis = max(tmp.x, tmp.y)
	var _card_size:Vector2 = Vector2(max_axis, max_axis)
	
	var new_scale = my_scale * child_data["scale"] * CFConst.PLAY_AREA_SCALE
	var x = new_scale * (_card_size.x * cards.size() + spacer.x)
	var y = new_scale * (_card_size.y + spacer.y) 
	#attachments stick out below their host: make room for them so that
	#they don't cover what comes under the grid (e.g. the hero's deck and
	#discard pile under the identity).
	#reposition_as_attachment offsets them from the unscaled card size, times
	#the host's scale relative to PLAY_AREA_SCALE: no PLAY_AREA_SCALE here
	y += my_scale * child_data["scale"] * cfc.hardcoded_positions_modifier.y \
			* compute_attachments_overhang(cards)
		
	return Vector2(x, y)

#how far (in unscaled pixels) the attachments of these cards go below their
#host, following CardTemplate.reposition_as_attachment
func compute_attachments_overhang(cards:Array) -> float:
	var result:float = 0.0
	for card in cards:
		if !is_instance_valid(card):
			continue
		var count_attachments = card.attachments.size()
		if !count_attachments:
			continue
		var offset_y = CFConst.ATTACHMENT_OFFSET[card.attachment_offset].y
		if offset_y <= 0:
			continue
		#reposition_as_attachment brings them closer past 2 attachments
		var steps:float = count_attachments
		if count_attachments > 2:
			steps = 1 + 0.3 * count_attachments
		var overhang = steps * card.card_size.y * offset_y
		if overhang > result:
			result = overhang
	return result

func _attachments_signature(cards:Array) -> Array:
	var result = []
	for card in cards:
		if is_instance_valid(card):
			result.append(card.attachments.size())
	return result



func compute_hbox_min_size() -> Vector2:
	var size = Vector2(1, 1)
	
	for child_data in my_children:
		child_data["position"] = Vector2(size.x, 0)
		var child = child_data["item"]
		if !is_instance_valid(child):
			continue
		if child as BoardPlacementGrid:
			var child_size = compute_grid_size(child_data)
			child_data["size"] = child_size
			size.y = child_size.y if size.y < child_size.y else size.y
			size.x += child_size.x
		elif child as Pile:
			var child_size = compute_pile_size(child_data)			
			child_data["size"] = child_size			
			size.y = child_size.y if size.y < child_size.y else size.y
			size.x += child_size.x
		elif child_data["type"] == "spacer":
			var child_size = compute_spacer_size(child_data)			
			child_data["size"] = child_size			
			size.y = child_size.y if size.y < child_size.y else size.y
			size.x += child_size.x		
		else: #this is a hbox/vbox entiry		
			var _min_size = child.compute_min_size()
			child_data["size"] = _min_size
			size.y = _min_size.y if _min_size.y > size.y else size.y
			size.x += _min_size.x
	return size
	
func compute_vbox_min_size() -> Vector2:
	var size = Vector2(0, 0)
	
	for child_data in my_children:
		var child = child_data["item"]
		if !is_instance_valid(child):
			continue
		child_data["position"] = Vector2(0, size.y)
		if child as BoardPlacementGrid:
			var child_size = compute_grid_size(child_data)
			child_data["size"] = child_size
			size.y += child_size.y
			size.x = child_size.x if child_size.x > size.x else size.x
		elif child as Pile:
			var child_size = compute_pile_size(child_data)			
			child_data["size"] = child_size	
			size.y +=child_size.y
			size.x = child_size.x if size.x < child_size.x else size.x
		elif child_data["type"] == "spacer":
			var child_size = compute_spacer_size(child_data)			
			child_data["size"] = child_size	
			size.y +=child_size.y
			size.x = child_size.x if size.x < child_size.x else size.x						
		else: #this is a hbox/vbox entiry
			var _min_size = child.compute_min_size()
			child_data["size"] = _min_size
			size.x = _min_size.x if _min_size.x > size.x else size.x
			size.y += _min_size.y
	return size
	
func compute_min_size() -> Vector2:
	match box_type:
		BOX_TYPES.HORIZONTAL:
			my_size = compute_hbox_min_size()
			return my_size
		BOX_TYPES.VERTICAL:
			my_size = compute_vbox_min_size()
			return my_size	
		_:
			#error
			return Vector2(1,1)

func compute_allowed_scale():
	#we assume min_size has been computed before this!!!
	var final_scale = 1
	
	if !my_size.x or !my_size.y:
		var _error = 1
		return final_scale
	
	var _min_size = min_size #* my_scale
	var _max_size = max_size #* my_scale
	
	if _min_size:
		var min_scale_x = _min_size.x / my_size.x
		var min_scale_y = _min_size.y / my_size.y	
		var min_scale = max(min_scale_x, min_scale_y)
		
		if min_scale > 1 and (min_scale > final_scale):
			final_scale = min_scale
	if _max_size:
		var max_scale_x = _max_size.x / my_size.x
		var max_scale_y = _max_size.y / my_size.y	
		var max_scale = min(max_scale_x, max_scale_y)	

		if max_scale < 1 or (max_scale > final_scale):
			final_scale = max_scale
	
	return final_scale	

#we assume min_size has been computed before this!!!
#inherited_scale: the scale the parent box applies to this box (its own
#max/min size), which applies to everything inside this box too.
#Returns the scale applied to this box's content.
func rescale(inherited_scale:float = 1) -> float:
	var scale = compute_allowed_scale() * inherited_scale
	for child_data in my_children:
		var child = child_data["item"]
		if !is_instance_valid(child):
			continue
		if child as BoardPlacementGrid:
			if child.get_all_cards():
				child_data["rescale"] = scale	
			pass
		elif child as Pile:
			#TODO
			pass
		elif child_data["type"] == "spacer":
			#TODO
			pass					
		else: #this is a hbox/vbox entiry
			#its size was computed unscaled: the parent box moves past it
			#by its size times the scale it gets
			child_data["rescale"] = child.rescale(scale)
	return scale

#assumes that sizes have been computed for children
func reposition_children():		
	var current_position = my_absolute_position
		
	for child_data in my_children:
		child_data["absolute_position"] = current_position 
		var child = child_data["item"]
		if !is_instance_valid(child):
			continue
		if child as BoardPlacementGrid:
			pass
		elif child as Pile:			
			pass
		elif child_data["type"] == "spacer":
			pass
		else: #this is a hbox/vbox entiry		
			child.my_absolute_position = child_data["absolute_position"] 
			child.reposition_children()
		match box_type:
			BOX_TYPES.HORIZONTAL:
				current_position.x = child_data["absolute_position"].x + child_data["size"].x * child_data.get("rescale", 1)
			_:
				current_position.y = child_data["absolute_position"].y + child_data["size"].y * child_data.get("rescale", 1)		
					
	
#assums positions have been computed	
func display_new_positions():		
	for child_data in my_children:
		var child = child_data["item"]
		if !is_instance_valid(child):
			continue
		var new_position = child_data["absolute_position"]
		var rescale = child_data.get("rescale", 1)
		if child as BoardPlacementGrid:
			child.reposition(new_position)
			var new_scale = my_scale * rescale * child_data["scale"] * CFConst.PLAY_AREA_SCALE
			child.rescale(new_scale)
		elif child as Pile:
			#moving a pile notifies all its cards, even to the same place
			if child.position != new_position:
				child.set_position(new_position)
			if child.global_position != new_position:
				child.set_global_position(new_position)
			var new_scale =  my_scale * rescale * child_data["scale"]
			if child.scale != Vector2(new_scale, new_scale):
				child.scale = Vector2(new_scale, new_scale)				
		elif child_data["type"] == "spacer":
			pass			
		else: #this is a hbox/vbox entiry
			child.display_new_positions()
			
var _last_layout_signature = null

func organize():
	if _dragging:
		return
	_update_move_icon()
	_update_help_icon()
	#nothing to do while the layout inputs are unchanged (checked first:
	#are_cards_still_animating goes through the whole board)
	var signature = _layout_signature()
	if signature == _last_layout_signature:
		return
	if cfc.NMAP.board.are_cards_still_animating():
		return
#	var previous_data = to_json(retrieve_all_children_data())	
	
	# warning-ignore:return_value_discarded
	compute_min_size()
	rescale()
	reposition_children()
	display_new_positions()
	_update_background()
	#taken after the piles are placed, so that it holds where they ended up
	_last_layout_signature = _layout_signature()

#	var new_data = to_json(retrieve_all_children_data())	
#	if new_data != previous_data:
#		cfc.LOG_DICT({"positions" : retrieve_all_children_data()})

func _layout_signature() -> Array:
	var result = [my_absolute_position, my_scale, cfc.hardcoded_positions_modifier]
	for child_data in my_children:
		var child = child_data["item"]
		if !is_instance_valid(child):
			result.append(null)
		elif child as BoardPlacementGrid:
			var cards = child.get_all_cards()
			result.append(cards)
			result.append(_attachments_signature(cards))
		elif child as Pile:
			#where the pile is, not only what it is: anything else that moves
			#it (e.g. during the board setup) gets corrected on the next pass
			result.append([child, child.card_size, child.global_position, child.scale])
		elif child_data["type"] == "spacer":
			result.append("spacer")
		else: #this is a hbox/vbox entiry
			result.append(child._layout_signature())
	return result

#the background panel covers the grids holding cards and the piles of this
#box, plus a margin; hidden when they are all empty
func _update_background():
	if bg_color == null:
		return
	var bounds = _content_bounds()
	if bounds == null:
		if is_instance_valid(_bg_panel):
			_bg_panel.visible = false
		return
	if !is_instance_valid(_bg_panel):
		_bg_panel = Panel.new()
		_bg_panel.name = "bg_" + str(my_name)
		_bg_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var style = StyleBoxFlat.new()
		style.bg_color = bg_color
		style.set_corner_radius_all(bg_corner_radius)
		_bg_panel.add_stylebox_override("panel", style)
		#freed when the organizers are built again (Board.init_board_organizers)
		_bg_panel.add_to_group("board_organizer_bg")
		cfc.NMAP.board.add_child(_bg_panel)
		#drawn first: behind the grids and cards
		cfc.NMAP.board.move_child(_bg_panel, 0)
	_bg_panel.visible = true
	_bg_panel.rect_position = bounds.position - Vector2(bg_margin, bg_margin)
	_bg_panel.rect_size = bounds.size + Vector2(bg_margin, bg_margin) * 2

#the area covered by the grids holding cards and the piles of this box
#(null when they are all empty)
func _content_bounds():
	var bounds = null
	for item_data in get_item_nodes():
		var item = item_data["item"]
		var rect
		if item as BoardPlacementGrid:
			if !item.visible or !item.get_all_cards():
				continue
			rect = Rect2(item.rect_position, item.rect_size * item.rect_scale)
		else:
			if !item.get_card_count():
				continue
			rect = Rect2(item.position, item.card_size * item.scale)
		bounds = rect if bounds == null else bounds.merge(rect)
	return bounds

#the move icon of a movable box: at the top left of its cards (of its
#position when it has none), hidden when it has no cards
func _update_move_icon():
	if !movable:
		return
	if !is_instance_valid(_move_icon):
		_move_icon = TextureRect.new()
		_move_icon.name = "move_" + str(my_name)
		if ResourceLoader.exists(MOVE_ICON):
			_move_icon.texture = load(MOVE_ICON)
			if bg_color:
				_move_icon.modulate = bg_color + Color(0.1,0.1,0.1)
		_move_icon.expand = true
		_move_icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		_move_icon.mouse_filter = Control.MOUSE_FILTER_STOP
		_move_icon.mouse_default_cursor_shape = Control.CURSOR_MOVE
		_move_icon.hint_tooltip = tr("TIP_DRAG_TO_MOVE")
		# warning-ignore:return_value_discarded
		_move_icon.connect("gui_input", self, "_on_move_icon_gui_input")
		#freed with the backgrounds (Board.init_board_organizers)
		_move_icon.add_to_group("board_organizer_bg")
		cfc.NMAP.board.add_child(_move_icon)
	var slot = _icon_slot()
	_move_icon.rect_size = slot["size"]
	_move_icon.visible = slot["visible"]
	_move_icon.rect_position = slot["position"]

func _icon_size() -> Vector2:
	return Vector2(MOVE_ICON_SIZE, MOVE_ICON_SIZE) * cfc.hardcoded_positions_modifier.x

#where the move icon goes (the help icon goes on its left): at the top right
#of the box's cards, outside the background's corner (no card over it)
func _icon_slot() -> Dictionary:
	var size = _icon_size()
	var bounds = _content_bounds()
	var top_left = bounds.position + Vector2(bounds.size.x + bg_corner_radius, MOVE_ICON_SIZE) if bounds != null else my_absolute_position
	return {"size": size, "visible": bounds != null or _dragging,
		"position": top_left - Vector2(bg_margin, bg_margin) - size}

func _update_help_icon():
	if !tooltip:
		return
	if !is_instance_valid(_help_icon):
		_help_icon = TextureRect.new()
		_help_icon.name = "help_" + str(my_name)
		if ResourceLoader.exists(HELP_ICON):
			_help_icon.texture = load(HELP_ICON)
			if bg_color:
				_help_icon.modulate = bg_color + Color(0.1,0.1,0.1)
		_help_icon.expand = true
		_help_icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		_help_icon.mouse_filter = Control.MOUSE_FILTER_STOP
		_help_icon.mouse_default_cursor_shape = Control.CURSOR_HELP
		# warning-ignore:return_value_discarded
		_help_icon.connect("mouse_entered", self, "_show_help_panel")
		# warning-ignore:return_value_discarded
		_help_icon.connect("mouse_exited", self, "_hide_help_panel")
		_help_icon.add_to_group("board_organizer_bg")
		cfc.NMAP.board.add_child(_help_icon)
	var slot = _icon_slot()
	_help_icon.rect_size = slot["size"]
	_help_icon.visible = slot["visible"]
	var position = slot["position"]
	#left of the move icon, when there is one
	if movable:
		position.x -= slot["size"].x * 1.25
	_help_icon.rect_position = position

func _show_help_panel():
	if !is_instance_valid(_help_panel):
		_help_panel = PanelContainer.new()
		_help_panel.name = "help_panel_" + str(my_name)
		_help_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var text = RichTextLabel.new()
		text.bbcode_enabled = true
		text.bbcode_text = tooltip
		text.fit_content_height = true
		text.scroll_active = false
		text.mouse_filter = Control.MOUSE_FILTER_IGNORE
		text.rect_min_size.x = HELP_PANEL_WIDTH * cfc.hardcoded_positions_modifier.x
		_help_panel.add_child(text)
		_help_panel.add_to_group("board_organizer_bg")
		cfc.NMAP.board.add_child(_help_panel)
	#drawn above the board's other nodes
	cfc.NMAP.board.move_child(_help_panel, cfc.NMAP.board.get_child_count() - 1)
	_help_panel.visible = true
	_help_panel.rect_size = Vector2()
	#below the icon, kept inside the board
	var position = _help_icon.rect_position + Vector2(0, _help_icon.rect_size.y)
	var board_size = cfc.NMAP.board.rect_size
	var panel_size = _help_panel.get_combined_minimum_size()
	position.x = clamp(position.x + _help_icon.rect_size.x - panel_size.x, 0, max(0, board_size.x - panel_size.x))
	position.y = clamp(position.y, 0, max(0, board_size.y - panel_size.y))
	_help_panel.rect_position = position

func _hide_help_panel():
	if is_instance_valid(_help_panel):
		_help_panel.visible = false

func _on_move_icon_gui_input(event):
	if event is InputEventMouseButton and event.button_index == BUTTON_LEFT:
		if event.pressed and !_dragging:
			_start_drag()
		elif !event.pressed and _dragging:
			_end_drag()
		_move_icon.accept_event()
	elif event is InputEventMouseMotion and _dragging:
		var delta = _drag_target() - _drag_start
		_move_icon.rect_position = _drag_icon_start + delta
		if is_instance_valid(_help_icon):
			_help_icon.rect_position = _drag_help_start + delta
		if is_instance_valid(_bg_panel):
			_bg_panel.rect_position = _drag_bg_start + delta
		_move_icon.accept_event()

#identifies the zone across rebuilds of the organizers
func position_key() -> String:
	return str(my_name) + "_" + str(my_hero_id)

func _drag_target() -> Vector2:
	return cfc.NMAP.board.get_local_mouse_position() - _drag_offset

func _start_drag():
	_dragging = true
	_drag_start = my_absolute_position
	_drag_offset = cfc.NMAP.board.get_local_mouse_position() - my_absolute_position
	_drag_icon_start = _move_icon.rect_position
	if is_instance_valid(_help_icon):
		_drag_help_start = _help_icon.rect_position
	if is_instance_valid(_bg_panel):
		_drag_bg_start = _bg_panel.rect_position
	_drag_hidden = []
	for item_data in get_item_nodes():
		var item = item_data["item"]
		var cards = item.get_all_cards()
		if item as BoardPlacementGrid:
			_drag_hidden.append(item)
		for card in cards:
			_drag_hidden.append(card)
			_drag_hidden += card.attachments
	for node in _drag_hidden:
		node.visible = false

func _end_drag():
	_dragging = false
	my_absolute_position = _drag_target()
	#kept when the organizers are built again (Board.init_board_organizers)
	cfc.NMAP.board.moved_organizer_positions[position_key()] = my_absolute_position
	for node in _drag_hidden:
		if is_instance_valid(node):
			node.visible = true
	_drag_hidden = []
	organize()

#the piles and grids laid out by this organizer and its sub boxes:
#[{"name": "allies2", "item": node}, ...]
func get_item_nodes() -> Array:
	var result = []
	for child_data in my_children:
		var child = child_data["item"]
		if !is_instance_valid(child):
			continue
		if child as BoardPlacementGrid or child as Pile:
			result.append({"name": child_data["name"], "item": child})
		elif child_data["type"] in ["horizontal", "vertical"]:
			result += child.get_item_nodes()
	return result

func retrieve_all_children_data():
	var children = []
	for child_data in my_children:
		var result = child_data.duplicate()
		var child = child_data["item"]
		if child as BoardPlacementGrid:
			children.append(result)
		elif child as Pile:
			children.append(result)
		elif child_data["type"] == "spacer":
			children.append(result)			
		else: #this is a hbox/vbox entiry
			result["children"] = child.retrieve_all_children_data() 
			children.append(result)	
	return children
			
# Called when the node enters the scene tree for the first time.
func _ready():
	pass # Replace with function body.


func new_instance():
	# var obj = MyRef.new() # this would result in a circular reference
	var obj = load(get_script().resource_path).new() # at runtime, the script is already loaded
	return obj

