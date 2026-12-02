# This handles the mouse pointer collision shape 2D interactions
# It is used for detecting when a card and its elements is being hovered
# As we cannot rely on Control node relevant signals due to Godot bugs
# such as:
# * https://github.com/godotengine/godot/issues/16854
# * https://github.com/godotengine/godot/issues/44138
class_name MousePointer
extends Area2D

# The amount of radius in pixels that the mouse collision area
#
# This const is sometimes looked-up by other nodes to determine
# their own properties
const MOUSE_RADIUS := 2

# The card that is currently highlighted as a result of this
# mouse cursor hovering over it.
var current_focused_card : Card = null
# The amount of cards the cursor is hovering. We're using our own
# Array instead of get_overlapping_areas() because those are updated
# every tick, which causes glitches when the player moves the mouse too fast.
#
# Instead we populate according to signals,which are more immediate
var overlaps := []
# When set to false, prevents the player from disable interacting with the game.
var is_disabled := false setget set_disabled

#CFUtils function to use to determine priority for card selection
var priority_sort_function := "sort_index_ascending"

#Controls drawn above the board cards (a pile's popup view, StackEventDisplay)
#join this group. The mouse pointer collides with every card under it, whatever
#is drawn on top: a card covered by one of these, under the mouse, can't be
#focused (it took the hover, and the clicks forwarded to the focused card,
#from the cards shown in a pile's popup)
const MOUSE_BLOCKERS_GROUP := "mouse_blockers"
#the blockers under the mouse during the last frame: when they change
#(an overlay opens or closes, the mouse leaves one) the focus is discovered
#again, even if no card area was entered or exited
var _blockers_under_mouse := []

# Called when the node enters the scene tree for the first time.
func _ready() -> void:
	$CollisionShape2D.shape.radius = MOUSE_RADIUS
	# warning-ignore:return_value_discarded
	connect("area_entered",self,"_on_MousePointer_area_entered")
	# warning-ignore:return_value_discarded
	connect("area_exited",self,"_on_MousePointer_area_exited")
	if cfc._debug:
		$DebugShape.visible = true
	self.z_index = CFConst.Z_INDEX_MOUSE_POINTER


func _process(_delta: float) -> void:
	if is_disabled:
		return

	global_position = determine_global_mouse_pos()

	var blockers = get_blockers_under_mouse()
	if blockers != _blockers_under_mouse:
		_blockers_under_mouse = blockers
		_discover_focus()

	if current_focused_card:
		# After a card has been dragged, it generally clears its
		# focused state. This check ensures that if the mouse hovers over
		# the card still after the drag, we focus it again
		if cfc.NMAP.has("board") and current_focused_card.get_parent() == cfc.NMAP.board \
				and current_focused_card.state == Card.CardState.ON_PLAY_BOARD:
			current_focused_card.set_state(Card.CardState.FOCUSED_ON_BOARD)
		if current_focused_card.get_parent().is_in_group("hands") \
				and current_focused_card.state == Card.CardState.IN_HAND:
			current_focused_card.set_state(Card.CardState.FOCUSED_IN_HAND)
	if cfc.card_drag_ongoing and cfc.card_drag_ongoing != current_focused_card:
		#current_focused_card = cfc.card_drag_ongoing
		set_current_focused_card(cfc.card_drag_ongoing)
	if cfc._debug:
		$DebugShape/current_focused_card.text = "MOUSE: " + str(current_focused_card)
#	print([position,get_overlapping_areas()])


# Adds the overlapping area to the list of overlaps, and triggers the
# discover_focus()
func _on_MousePointer_area_entered(area: Area2D) -> void:
	if not is_disabled:
		# We add an extra check in case that the card was not cleared from overlaps 
		# through the _on_MousePointer_area_exited function 
		# (sometimes it happens. Haven't figured out what causes it)
		_check_for_stale_overlaps()
		overlaps.append(area)
		#print("enter:",area.name)
		_discover_focus()

func _check_for_stale_overlaps() -> void:
#	print_debug([overlaps])
	var reset_mouse := false
	for a in overlaps:
#		print_debug([a,overlaps_area(a),a.monitorable, a.get_parent()])
		if not a.monitorable:
			overlaps.erase(a)
			reset_mouse = true
	# so, this is a workaround to what seems to be a Godot bug
	# seems to like #https://github.com/godotengine/godot/issues/35927
	# but this is apparently fixed. Well I seem to be catching some sort of edge case of it
	# Sometimes, after playing a card and moving the mouse quickly out of it, the get_overlaping_areas()
	# will get stuck reporting that that card is still overlapping. 
	# Not only that, but the mouse will also stop registering enterring/exiting that area.
	# Nothing we do will fix this except reseting this area's monitoring variable
	# The below workaround does exactly that. As such cards will go first to a pile and have deactivated monitoring
	# The below code ensures that we'll notice if a card with deactivated monitoring is still considered 
	# to be overlaping, and then trigger this workaround
	if reset_mouse:
		set_deferred("monitoring", false)
		yield(get_tree().create_timer(0.1), "timeout")
		set_deferred("monitoring", true)
#		call_deferred("set_monitoring", true)
			
	

# Removes the overlapping area from the list of overlaps, and triggers the
# discover_focus()
func _on_MousePointer_area_exited(area: Area2D) -> void:
	if not is_disabled:
		# We stop the highlight on any areas we exit with the mouse.
		if area as Card :
			var _temp = 1
		elif area as CardContainer:
			area.highlight.set_highlight(false)
		elif area.get_parent() as BoardPlacementSlot:
			area.get_parent().set_highlight(false)
		overlaps.erase(area)
		#print("exit:",area.name)
		_discover_focus()


# We're using this helper function, to allow our mouse-position relevant code
# to work during integration testing
# Returns either the adjusted global mouse position
# or a fake mouse position provided by integration testing
func determine_global_mouse_pos() -> Vector2:

	var mouse_position
	var zoom = Vector2(1,1)
	# We have to do the below offset hack due to godotengine/godot#30215
	# This is caused because we're using a viewport node and
	# scaling the game in full-creen.
	if get_viewport() and get_viewport().has_node("Camera2D"):
		zoom = get_viewport().get_node("Camera2D").zoom
	var offset_mouse_position = \
		get_tree().current_scene.get_global_mouse_position() \
		- get_viewport_transform().origin
	offset_mouse_position *= zoom
	#var scaling_offset = get_tree().get_root().get_node('Main').get_viewport().get_size_override() * OS.window_size
	if cfc.ut and cfc.NMAP.get("board"):
		mouse_position = cfc.NMAP.board._UT_mouse_position
	else: mouse_position = offset_mouse_position
	return mouse_position

func move_mouse(movement):
	var viewport = get_viewport()
	if !viewport:
		return
	
	var modified_movement = movement
	var zoom = Vector2(1,1)	
	if get_viewport() and get_viewport().has_node("Camera2D"):
		zoom = get_viewport().get_node("Camera2D").zoom
	
	modified_movement *= zoom
		
	viewport.warp_mouse(determine_global_mouse_pos() + modified_movement)

# Disables the mouse from interacting with the board
func disable() -> void:
	is_disabled = true
	set_process(false)
	for area in overlaps:
		# We stop the highlight on any areas we were currently highlighting
		if area as Card or area as CardContainer:
			area.highlight.set_highlight(false)
		elif area.get_parent() as BoardPlacementSlot:
			area.get_parent().set_highlight(false)
	overlaps.clear()


# Re-enables the mouse interacting with the board
func enable() -> void:
	is_disabled = false
	set_process(true)
	overlaps = get_overlapping_areas().duplicate()
	_discover_focus()


func forget_focus() -> void:
	#current_focused_card = null
	set_current_focused_card(null)

func set_current_focused_card(value):
	if current_focused_card == value:
		return
	if current_focused_card:
		current_focused_card._on_Card_mouse_exited()
	
	current_focused_card = value
	if current_focused_card:
		current_focused_card._on_Card_mouse_entered()
		
func set_disabled(value) -> void:
	forget_focus()
	overlaps.clear()
	is_disabled = value

# Parses all collided objects and figures out which card, if any, to focus on and
# also while a card is being dragged, figures out which potential area to highlight
# for the drop effect.
#
# For dropping dragged cards, there is a general priority which is used
#  when figuring out which area to highlight
# * CardContainers have priority over potential hosts and placement slots.
#	This means if a card is being dragged and the mouse is over a CardContainer,
#	then the CardContainer will be highlighted.
# * Potential Hosts have priority over placement slots.
# * Potential board grid placement slots have the lowest priority. They
#	will only be highlighted if a the mouse is not over a CardContainer or
#	potential host.
func _discover_focus() -> void:
	var potential_cards := []
	var potential_slots := []
	var potential_containers := []
	var potential_hosts := []
	var blockers = get_blockers_under_mouse()
	# We might overlap cards or their token drawers, but we hihglight
	# only cards.
	for area in overlaps:
		if area as Card and area != cfc.card_drag_ongoing \
				and _is_hidden_by_blockers(area, blockers):
			continue
		if area as Card:
			potential_cards.append(area)
			# To check for potential hosts, the card has to be dragged
			# And it has to be an attachment
			# and the checked area has to not be the dragged card
			# and the checked area has to not be an attachment to the
			# dragged card
			# and the checked area has to be on the board
			if current_focused_card \
					and current_focused_card == cfc.card_drag_ongoing \
					and (current_focused_card.attachment_mode != Card.AttachmentMode.DO_NOT_ATTACH) \
					and area != current_focused_card \
					and not area in current_focused_card.attachments \
					and area.state == Card.CardState.ON_PLAY_BOARD:
						potential_hosts.append(area)
		if area.get_parent() as BoardPlacementSlot \
				and _is_placement_slot_valid(area.get_parent(),potential_cards):
			potential_slots.append(area.get_parent())
#		if area.get_parent() as BoardPlacementSlot and cfc.card_drag_ongoing and cfc.card_drag_ongoing.is_attachment and not potential_cards.empty():
#			print_debug(potential_cards)
		if area as CardContainer and cfc.card_drag_ongoing:
		# If disable_dropping_to_cardcontainers is set to true, we still
		# Allow the player to return the card where they got it.
			if not cfc.card_drag_ongoing.disable_dropping_to_cardcontainers\
					or (cfc.card_drag_ongoing.disable_dropping_to_cardcontainers
					and cfc.card_drag_ongoing.get_parent() == area):
				potential_containers.append(area)
	# Dragging into containers takes priority over draggging onto board
	if not potential_containers.empty():
		cfc.card_drag_ongoing.potential_container = \
				Highlight.highlight_potential_container(
				CFConst.TARGET_HOVER_COLOUR,
				potential_containers,
				potential_cards,
				potential_slots)
	# Dragging onto cards, takes priority over board placement grid slots
	elif not potential_cards.empty():
		if cfc.card_drag_ongoing:
			cfc.card_drag_ongoing.potential_container = null
		# We sort the potential cards by their index on the board
		potential_cards.sort_custom(CFUtils,priority_sort_function)
		# The candidate always has the highest index as it's drawn on top of
		# others.
		var card : Card = potential_cards.back()
		# if this card was not already focused...
		if current_focused_card != card:
			# We don't want to change focus while we're either dragging
			# a card around, or we're hovering over a previously
			# focused card's token drawer.
			if not (current_focused_card
					and current_focused_card.state == Card.CardState.DRAGGED) \
				and not (current_focused_card
					and is_instance_valid(current_focused_card.tokens)
					and current_focused_card.tokens.are_hovered()
					and current_focused_card.tokens.is_drawer_open):
				# If we already highlighted a card that is lower in index
				# we remove it's focus state
				if current_focused_card:
					current_focused_card._on_Card_mouse_exited()
				if not cfc.card_drag_ongoing:
					set_current_focused_card(card)
					#card._on_Card_mouse_entered()
					#current_focused_card = card
		# If we have potential hosts, then we highlight the highest index one
		if not potential_hosts.empty() and !CFConst.DISABLE_MANUAL_ATTACHMENTS:
			cfc.card_drag_ongoing.potential_host = \
					current_focused_card.highlight.highlight_potential_card(
					CFConst.HOST_HOVER_COLOUR,potential_hosts,potential_slots)
		# If we have potential placements, then there should be only 1
		# as their placement should not allow the mouse to overlap more than 1
		# We also clear potential hosts since there potential_hosts was emty
		elif not potential_slots.empty():
			cfc.card_drag_ongoing.potential_host = null
			if CFConst.DEACTIVATE_SLOTS_HIGHLIGHT:
				pass
			else:
				potential_slots.back().set_highlight(true)
		# If card is being dragged, but has no potential target
		# We ensure we clear potential hosts
		elif cfc.card_drag_ongoing:
			cfc.card_drag_ongoing.potential_host = null
	# If we don't collide with any objects, but we have been focusing until
	# now, we make sure we're not hovering over the card drawer.
	# if not, then we remove focus.
	#
	# Because sometimes the mouse moves faster than a dragged card,
	# We make sure we don't try to change the current_focused_card while
	# in the process of dragging one.
	elif current_focused_card and current_focused_card.state != Card.CardState.DRAGGED:
		if not is_instance_valid(current_focused_card.tokens) \
				or not current_focused_card.tokens.are_hovered() \
				or not current_focused_card.tokens.is_drawer_open:
			current_focused_card._on_Card_mouse_exited()
			current_focused_card = null

# A number of checks to see if a hovered grid placement slot is a valid target
# to highlight.
#
# We only populate potential_slots if the card is not hovering over
# potential hosts.
#
# There is a lot of checks to consider a BoardPlacementHost a
# potential drop point.
# * A card has to be currently dragged
# * It has to not be occupied by another card
# * The card being dragged cannot be an attachment
# or if it is an attachment, there have to be no potential hosts
# currently highlighted
func _is_placement_slot_valid(slot: BoardPlacementSlot, potential_cards := []) -> bool:
	var is_valid := true
	# We only hihglight slots if a card is not currently being dragged
	if not cfc.card_drag_ongoing:
		is_valid = false
	else:
		# We only hihglight a slot if it is not hosting a different card.
		if slot.occupying_card and slot.occupying_card != cfc.card_drag_ongoing:
			is_valid = false
		# We only hihglight a slot if the dragged card is not an attachment
		# with a potential host highlighted.
		if cfc.card_drag_ongoing.attachment_mode != Card.AttachmentMode.DO_NOT_ATTACH \
			and not potential_cards.empty():
			# The card being dragged is usually part of the potential_cards
			# So we want to make sure we still highlight a potential slot
			# if it's only the dragged card in there.
			if potential_cards.size() == 1 \
					and not cfc.card_drag_ongoing in potential_cards:
				is_valid = false
			# If the card is an attachment and the mouse is hovering over
			# more than one card, there's is definitielly a potential host
			# TODO: The logic of this check has to be improved when
			# a game specifies not all cards are potential hosts.
			elif potential_cards.size() > 1:
				is_valid = false
		# If a card is only allowed to be placed on specific grids,
		# We do not highlight slots in other grids when it's hovering them
		if cfc.card_drag_ongoing.board_placement in [
				Card.BoardPlacement.GRID_AUTOPLACEMENT,
				Card.BoardPlacement.SPECIFIC_GRID]:
			if slot.get_grid_name() != cfc.card_drag_ongoing.mandatory_grid_name:
				is_valid = false
		# If a card is not allowed on the board
		# We do not highlight grid slots when it's hovering them
		if cfc.card_drag_ongoing.board_placement in [Card.BoardPlacement.NONE]:
				is_valid = false
	return(is_valid)


#the visible Controls of MOUSE_BLOCKERS_GROUP under the mouse
func get_blockers_under_mouse() -> Array:
	var result := []
	if !is_inside_tree():
		return result
	for blocker in get_tree().get_nodes_in_group(MOUSE_BLOCKERS_GROUP):
		if !(blocker is Control) or !blocker.is_visible_in_tree():
			continue
		#in the blocker's own coordinates: takes its rect_scale into account
		#(get_global_rect doesn't). The mouse pointer and the blockers
		#share the board's canvas, a popup set as toplevel too
		var local_pos = blocker.get_global_transform().affine_inverse().xform(global_position)
		if Rect2(Vector2.ZERO, blocker.rect_size).has_point(local_pos):
			result.append(blocker)
	return result

#true if the card is under one of these blockers, and not shown inside it
#(the cards of a pile's popup are inside its popup)
func _is_hidden_by_blockers(card, blockers: Array) -> bool:
	for blocker in blockers:
		if !is_instance_valid(blocker):
			continue
		if !blocker.is_a_parent_of(card):
			return true
	return false

#true if the card is under the mouse, but hidden by a blocker drawn above it
func is_card_hidden_by_overlay(card) -> bool:
	return _is_hidden_by_blockers(card, get_blockers_under_mouse())
