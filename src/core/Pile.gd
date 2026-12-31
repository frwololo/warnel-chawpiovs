# A type of [CardContainer] that stores its [Card] objects optional visibility
# to the player and provides methods for retrieving and viewing them
class_name Pile
extends CardContainer

signal popup_closed


var is_popup_open := false
# Used to avoid performance-heavy checks in process
var _has_cards := false
var emit_pile_activity = false
var allow_facedown_popup = false

# The pile's name. If this value is changed, it will change the
# `pile_name_label` text.
export(String) var pile_name : String setget set_pile_name
# The shuffle style chosen for this pile. See CFConst.ShuffleStyle documentation.
export(CFConst.ShuffleStyle) var shuffle_style = CFConst.ShuffleStyle.AUTO
# If this is set to true, cards on this stack will be placed face-up.
# Otherwise they will be placed face-down.
export var faceup_cards := false
# When true, when the cards are displayed in a popup, they will be sorted by name
# and not in their actual order
export var sorted_popup := false

var can_view_if_faceup := true

# The popup node
onready var pile_popup := $ViewPopup
onready var _popup_grid := $ViewPopup/Container/CardView
onready var _popup_close_button := $ViewPopup/Container/ClosePopup
# Popup View button for Piles
onready var view_button := $Control/ManipulationButtons/View
onready var view_sorted_button := $Control/ManipulationButtons/ViewSorted
# The label node where the pile_name is written.
onready var pile_name_label := $Control/CenterContainer/VBoxContainer/Label
# The label node which shows the amount of cards in the pile.
onready var card_count_label := $Control/CenterContainer/VBoxContainer\
		/PanelContainer/CenterContainer/CardCount
onready var panel_container := get_node("%PanelContainer")

# The popup node
onready var _opacity_tween := $OpacityTween
onready var _tween := $Tween
var on_empty_modulate = 1.0
#the pile is not shown at all while it has no card (not even its faint
#"floor": it can't be seen, hovered or clicked)
var hidden_when_empty := false
#the popup shows duplicates of the cards: the cards themselves stay in the
#pile (scripts looking for them there, e.g. a mission attempt's discarded
#cards, still find them while a player looks at the pile). card -> duplicate
var _popup_duplicates := {}
#the pile's z_index before its popup opened: the open popup is drawn above
#the cards on the board and the stack display (Z_INDEX_ANNOUNCER)
var _z_index_before_popup = null

var is_shuffling:= false
# Animation-only randomness, for local stuff that shouldn't impact multiplayer RND
var _cosmetic_rng := RandomNumberGenerator.new()



func _ready():
	_cosmetic_rng.randomize()
	add_to_group("piles")
	# warning-ignore:return_value_discarded
	view_button.connect("pressed",self,'_on_View_Button_pressed')
	# warning-ignore:return_value_discarded
	view_sorted_button.connect("pressed",self,'_on_ViewSorted_Button_pressed')
	# warning-ignore:return_value_discarded
	$ViewPopup.connect("popup_hide",self,'_on_ViewPopup_popup_hide')
	# warning-ignore:return_value_discarded
	$ViewPopup.connect("about_to_show",self,'_on_ViewPopup_about_to_show')
	#the board cards under the popup can't take the mouse from the cards
	#shown in it (see MousePointer.MOUSE_BLOCKERS_GROUP)
	$ViewPopup.add_to_group(MousePointer.MOUSE_BLOCKERS_GROUP)
	set_pile_name(pile_name)
	# warning-ignore:return_value_discarded
	if CFConst.FACEUP_PILE_VIEW_ON_CLICK:
		show_manipulation_buttons = false
		manipulation_buttons.visible = false
		$Control.connect("gui_input", self, "_on_Pile_gui_input")

	if CFConst.HIDE_PILE_DETAILS:
		pile_name_label.modulate = Color(0,0,0,0)
		on_empty_modulate = 0.05
		$Control.self_modulate = Color(0,0,0.2,on_empty_modulate)
		panel_container.visible = false	
		
	$Control/Highlight.visible = false




func _cosmetic_shuffle(array: Array) -> void:
	for i in range(array.size() - 1, 0, -1):
		var j = _cosmetic_rng.randi() % (i + 1)
		var tmp = array[j]
		array[j] = array[i]
		array[i] = tmp
	
func _on_Pile_gui_input(event) -> void:
	if !faceup_cards and !allow_facedown_popup:
		return
	if !can_view_if_faceup:	
		return
		
	if show_manipulation_buttons: #show manipulation buttons override this
		return
			
	if event is InputEventMouseButton and cfc.NMAP.has("board"):	
		if event.is_pressed() and event.get_button_index() == 1:
			_on_View_Button_pressed()
	if gamepadHandler.is_ui_accept_pressed(event):
		_on_View_Button_pressed()


func _process(_delta) -> void:			
	# This performs a bit of garbage collection to make sure no Control temp objects
	# are leftover empty in the popup
	for obj in _popup_grid.get_children():
		if not obj.get_child_count():
			obj.queue_free()
	# We make sure to adjust our popup if cards were removed from it while it's open
	# (only while it's open: this resized the hidden popup every frame)
	if pile_popup.visible:
		pile_popup.set_as_minsize()
	if gamepadHandler.is_mouse_input():
		check_mouse_overlap()
	
	var view_size = get_viewport().size / cfc.screen_scale	
	if $ViewPopup.visible:
		var size = $ViewPopup.rect_size * $ViewPopup.rect_scale
		if size.y > view_size.y or size.x > view_size.x:
			$ViewPopup.rect_scale *= 0.9
		

# Populates the popup view window with all the cards in the deck
# then displays it
func _on_View_Button_pressed() -> void:
	populate_popup()


# Populates the popup view window with all the cards in the deck sorted by name
# then displays it
func _on_ViewSorted_Button_pressed() -> void:
	populate_popup(true)


# Ensures the popup window interpolates to visibility when opened
func _on_ViewPopup_about_to_show() -> void:
	if not $ViewPopup/Tween.is_active():
		$ViewPopup/Tween.interpolate_property($ViewPopup,'modulate',
				Color(1,1,1,0), Color(1,1,1,1), 0.5,
				Tween.TRANS_EXPO, Tween.EASE_IN)
		$ViewPopup/Tween.start()


# Puts all [Card] objects to the root node once the popup view window closes
func _on_ViewPopup_popup_hide() -> void:
	$ViewPopup/Tween.remove_all()
	$ViewPopup/Tween.interpolate_property($ViewPopup,'modulate',
			Color(1,1,1,1), Color(1,1,1,0), 0.5,
			Tween.TRANS_EXPO, Tween.EASE_OUT)
	$ViewPopup/Tween.start()
	yield($ViewPopup/Tween, "tween_all_completed")
	_clear_popup_duplicates()
	#the pile's top card may have been put in VIEWED_IN_PILE while the popup
	#was open (the mouse over the pile, behind the popup, or the keyboard
	#focus given back to the pile when the popup closed): it would stay
	#there, asking the focus view for its preview every frame
	_mouse_was_over = false
	lose_focus()
	if _z_index_before_popup != null:
		z_index = _z_index_before_popup
		_z_index_before_popup = null
	reorganize_stack()
	if show_manipulation_buttons:
		manipulation_buttons.visible = true
	emit_signal("popup_closed")
	is_popup_open = false

func _clear_popup_duplicates() -> void:
	for card in _popup_duplicates:
		_free_popup_duplicate(_popup_duplicates[card])
	_popup_duplicates.clear()

func _free_popup_duplicate(dupe) -> void:
	if !is_instance_valid(dupe):
		return
	var slot = dupe.get_parent()
	if slot:
		slot.remove_child(dupe)
		slot.queue_free()
	dupe.queue_free()


func disable_pile_activity_signals():
	emit_pile_activity = false
	
func enable_pile_activity_signals():
	emit_pile_activity = true

# Populated the popup card viewer with the cards and displays them
func populate_popup(sorted:= sorted_popup) -> void:
	# We prevent the button from being pressed twice while the popup is open
	# as it will bug-out
	manipulation_buttons.visible = false
	# We set the size of the grid to hold slightly scaled-down cards
	var card_array := get_all_cards(false)
	card_array.invert()
	if sorted:
		card_array.sort_custom(CFUtils, "sort_scriptables_by_name")
	#the top card stops being viewed: the popup shows the cards
	lose_focus()
	_clear_popup_duplicates()
	for card in card_array:
		_slot_card_into_popup(card)
	if _z_index_before_popup == null:
		_z_index_before_popup = z_index
	z_index = CFConst.Z_INDEX_ANNOUNCER + 1
	# Finally we Pop the Up :)
	_popup_close_button.icon = gamepadHandler.get_icon_for_action("ui_cancel")
	$ViewPopup.popup_centered()
	is_popup_open = true
	card_count_label.text = str(get_card_count())



# Setter for pile_name.
# Also sets `pile_name_label` to the provided value.
func set_hidden_when_empty(value: bool) -> void:
	hidden_when_empty = value
	if hidden_when_empty:
		visible = get_card_count() > 0

func set_pile_name(value: String) -> void:
	# If the pile name has not been specified
	# we default to the node name instead
	if not pile_name:
		pile_name = name
	else:
		pile_name = value
	# if the pile name has been specified in the editor
	# this function will run before the onready calls
	# so the pile_name_will be empty
	if is_inside_tree():
		if CFConst.HIDE_PILE_DETAILS:
			pile_name_label.text = "____"
		else:
			pile_name_label.text = value


# Overrides the built-in add_child() method,
# To make sure the control node is set to be the last one among siblings.
# This way the control node intercepts any inputs.
#
# Also checks if the popup window is currently open, and puts the card
# directly there in that case.
func add_child(node, _legible_unique_name=false) -> void:
	var current_top_card = get_top_card()
	.add_child(node)
	# a card added while the popup is open is shown there too
	if $ViewPopup.visible and node as Card:
		_slot_card_into_popup(node)
	if node as Card:
		if hidden_when_empty:
			visible = true
		#TODO there might be cases where this node was explicitly disabled for focus,
		#and this overrides that. Might lead to bugs ?
		enable_focus_mode()
		_has_cards = true
		# By raising the $Control every time a card is added
		# we ensure it's always drawn on top of the card objects
		$Control.raise()
		if CFConst.HIDE_PILE_DETAILS:
			panel_container.visible = true			
		# If this was the first card which enterred this pile
		# We hide the pile "floor" by making it transparent
		if get_card_count() == 1:
			_opacity_tween.remove_all()
			if not _opacity_tween.is_active():
				_opacity_tween.remove($Control,'self_modulate:a')
				_opacity_tween.interpolate_property($Control,'self_modulate:a',
						$Control.self_modulate.a, on_empty_modulate,1 ,
						Tween.TRANS_SINE, Tween.EASE_OUT)
				_opacity_tween.start()
		card_count_label.text = str(get_card_count())
	check_top_card(current_top_card)

func check_top_card(last_checked):
	_wake_edge_cards()
	var top_card = get_top_card()
	if last_checked != top_card:
		if emit_pile_activity:
			scripting_bus.emit_signal_on_stack("pile_top_card_changed", top_card, {"pile_name" : self.name.to_lower(), "before": last_checked, "after": top_card} )
	

#Cards in a pile may stop processing (see wc CardTemplate.wake_processing).
#The shadows of the top cards and of the bottom card depend on the pile's
#content: they are woken up whenever it changes
func _wake_edge_cards():
	var cards = get_all_cards(false)
	if !cards:
		return
	var edges = [cards[0], cards[-1]]
	if cards.size() > 1:
		edges.append(cards[1])
		edges.append(cards[-2])
	for card in edges:
		if card.has_method("wake_processing"):
			card.wake_processing()

# Overrides the function which removed chilren nodes so that it detects
# when a Card class is removed. In that case it also shows
# this container's "floor" if it was the last card in the pile.
func remove_child(node, _legible_unique_name=false) -> void:
	var current_top_card = get_top_card()
	.remove_child(node)
	# a card leaving the pile leaves the popup too
	if _popup_duplicates.has(node):
		_free_popup_duplicate(_popup_duplicates[node])
		_popup_duplicates.erase(node)
	card_count_label.text = str(get_card_count())
	# When we put the first card in the pile, we make sure the
	# Panel is made transparent so that the card backs are seen instead
	if get_card_count() == 0:
		if node as Card and emit_pile_activity:
			scripting_bus.emit_signal_on_stack("pile_emptied", node, {"pile_name" : self.name.to_lower()} )
		_has_cards = false
		disable_focus_mode()
		reorganize_stack()
		if hidden_when_empty:
			visible = false
		if CFConst.HIDE_PILE_DETAILS:
			panel_container.visible = false	
		if not _opacity_tween.is_active():
			_opacity_tween.remove($Control,'self_modulate:a')
			_opacity_tween.interpolate_property($Control,'self_modulate:a',
					$Control.self_modulate.a, on_empty_modulate, 0.5,
					Tween.TRANS_SINE, Tween.EASE_IN)
			_opacity_tween.start()
	else:
		$Control.self_modulate.a = 0.0
	check_top_card(current_top_card)	


# Rearranges the position of the contained cards slightly
# so that they appear to be stacked on top of each other
func reorganize_stack() -> void:
	if are_cards_still_animating():
		return
#	while are_cards_still_animating():
#		yield(get_tree().create_timer(0.3), "timeout")
	for c in get_all_cards():
		#a card still on its way here (its movement not started yet: waiting
		#its turn when cards are discarded together, or started on the next
		#frame) keeps its position: placed now, it would jump to the pile
		#and then "fly" from the pile to the pile. The cache of
		#are_cards_still_animating() doesn't see it: computed before that
		#card was moved this frame, or not computed while the pile sleeps
		#Its destination is updated though: its place in the pile may have
		#changed (a shuffle) since it started
		if c.state == c.CardState.MOVING_TO_CONTAINER:
			c._set_target_position(get_stack_position(c))
			continue
		if c.position != get_stack_position(c):
			c.position = get_stack_position(c)
	# The size of the panel has to be modified to be as large as the size
	# of the card stack
	# TODO: This logic has to be adapted depending on where on the viewport
	# This pile is anchored. The below calculations assume bottom-left.
	$Control.rect_size = Vector2(card_size.x + 3 + _shift_x() * get_card_count(),
			card_size.y + 6 + _shift_y() * get_card_count())
	$Control/Highlight.rect_size = $Control.rect_size
	# The highlight has to also be shifted higher or else it will just extend
	# below the viewport
#	$Control/Highlight.rect_position.y = -get_card_count()
	.re_place()
	# since we're adding cards towards the top, we do not want the re_place()
	# function to push the pile higher than the edge of the screen
	# it is supposed to be
	$Control.rect_position = Vector2(0,0)
	$Control.rect_position.y -= get_card_count()
	if "top" in get_groups():
		position.y += get_card_count() * _shift_y()
	if "right" in get_groups():
		position.x -= get_card_count() * _shift_x()
	$CollisionShape2D.shape.extents = $Control.rect_size / 2
	$CollisionShape2D.position = $Control.rect_position + $Control.rect_size /2


# Override the godot builtin move_child() method,
# to make sure the $Control node is always drawn on top of Card nodes
func move_child(child_node, to_position) -> void:
	var current_top_card = get_top_card()
	.move_child(child_node, to_position)
	check_top_card(current_top_card)
	$Control.raise()

# The top position of a pile, is always the lowest
func move_card_to_top(card: Card) -> void:
	var current_top_card = get_top_card()
	var lowest_index = get_children().size() - 1
	move_child(card, lowest_index)
	reorganize_stack()
	check_top_card(current_top_card)	

# Overrides [CardContainer] function to include cards in the popup window
# Returns an array with all children nodes which are of Card class
func get_all_cards(_scanViewPopup := true) -> Array:
	return(.get_all_cards())


# A wrapper for the CardContainer's get_last_card()
# which make sense for the cards' index in a pile
func get_top_card() -> Card:
	return(get_last_card())


# A wrapper for the CardContainer's get_first_card()
# which make sense for the cards' index in a pile
func get_bottom_card() -> Card:
	return(get_first_card())


# Returns the position among other cards the specified card should have.
func get_stack_position(card: Card) -> Vector2:
	# warning-ignore:unused_variable
	var shift_x = 0.5 - 0.0014 * get_card_count()
	return Vector2(_shift_x() * get_card_index(card), -_shift_y() * get_card_index(card))

func _shift_x() -> float:
	return(0.5 - 0.0014 * get_card_count())

func _shift_y() -> float:
	return(1 - 0.0022 * get_card_count())

# Shows a duplicate of a [Card] in the popup grid (display only: it
# can't be dragged and isn't scripted, the card itself stays in the pile)
func _slot_card_into_popup(card: Card) -> void:
	var dupe = card.get_duplicate_no_cache()
	dupe.disable_dragging_from_pile = true
	_popup_duplicates[card] = dupe
	# We scale-down the cards to be able to see more at the same time.
	# We need to do it before we add the card object to the control temp,
	# otherwise it will default to the pre-scaled size
	dupe.scale = Vector2(0.75,0.75)
	# The grid container will only grid control objects
	# and the card nodes have an Area2D as a root
	# Therefore we instantatiate a new Control container
	# in which to put the card objects.
	var card_slot := Control.new()
	card_slot.set_name("CardPopUpSlot")
	card_slot.rect_min_size = card.get_node("Control").rect_min_size * dupe.scale
	_popup_grid.add_child(card_slot)
	card_slot.add_child(dupe)
	dupe.visible = true
	dupe.modulate.a = 1
	# warning-ignore:return_value_discarded
	dupe.set_is_faceup(true,true)
	dupe.position = Vector2(0,0)
	dupe.set_state(dupe.CardState.IN_POPUP)




# Randomly rearranges the order of the [Card] nodes.
# Pile shuffling includes a fancy animation
func shuffle_cards(animate = true, shuffle_after_animation = true) -> void:
	var current_top_card = get_top_card()
	disable_pile_activity_signals()
	is_shuffling = true
	if !shuffle_after_animation:
		#this is where the real, network-syncronized shuffle happens
		.shuffle_cards()
	cfc.play_sfx("shuffle")
	# Optimally the CFConst.ShuffleStyle enum should be defined in this class
	# but if we did so, we would not be able to refer to it from the Card
	# class, as that would cause a cyclic dependency on the parser
	# So we've placed it in CFConst instead.
	if not _tween.is_active() \
			and animate \
			and shuffle_style != CFConst.ShuffleStyle.NONE \
			and get_card_count() > 1:
		# The placement of this container in respect to the board.
		var init_position = position
		# The following calculation figures out the direction
		# towards the center of the viewport from the center of the card
		var view_size = get_viewport().size / cfc.screen_scale
		var shuffle_direction = (global_position + $Control.rect_size/2)\
				.direction_to(view_size / 2)
		# We increase the intensity of the y direction, to make the shuffle
		# position move higher up or down respective to its position.
		shuffle_direction.y *= 2
		# Position of the container when shuffling. This is just the default
		# It can be overriden in each shuffle definition
		var shuffle_position = position + shuffle_direction * 300
		# Angle of the container when shuffling
		# The below calculation will be 10 if the card is on the left
		# or 10 if the card is on the right of the viewport center.
		var shuffle_rotation = (shuffle_position.x - position.x) \
				/ abs(shuffle_position.x - position.x) * 10
		# To make sure the shuffle draws above other objects
		z_index = CFConst.Z_INDEX_BOARD_CARDS_ABOVE + 1
		# Handles how fast cards start animating after another.
		# If not used, all cards animate at the same time (e.g. see splash)
		var next_card_speed: float
		# How fast the tween animating the cards will go.
		var anim_speed: float
		var style: int
		var card_count = get_card_count()
		# If the style is auto, we've predefined some animations that fit
		# The amount of cards in the deck
		if shuffle_style == CFConst.ShuffleStyle.AUTO:
			if card_count <= 30:
				style = CFConst.ShuffleStyle.CORGI
			elif card_count <= 60:
				style = CFConst.ShuffleStyle.SPLASH
			else:
				style = CFConst.ShuffleStyle.OVERHAND
		# if the style is random, we select a random shuffle animation among
		# the predefined ones.
		elif shuffle_style == CFConst.ShuffleStyle.RANDOM:
			style = _cosmetic_rng.randi_range(3, len(CFConst.ShuffleStyle) - 1)
		else:
			style = shuffle_style
		if style == CFConst.ShuffleStyle.CORGI:
			_add_tween_position(position,shuffle_position,0.2)
			_add_tween_rotation(rotation_degrees,shuffle_rotation,0.2)
			_tween.start()
			# We move the pile to a more central location to see the anim
			yield(_tween, "tween_all_completed")
			# The animation speeds have been empirically tested to look good
			next_card_speed = 0.05 - 0.002 * card_count
			if next_card_speed < 0.01:
				next_card_speed = 0.01
			anim_speed = 0.4 - 0.005 * card_count
			if anim_speed < 0.05:
				anim_speed = 0.05
			var random_cards = get_all_cards().duplicate()
			_cosmetic_shuffle(random_cards)
			for card in random_cards:
				card.animate_shuffle(anim_speed,CFConst.ShuffleStyle.CORGI)
				yield(get_tree().create_timer(next_card_speed), "timeout")

			if shuffle_after_animation:
				#this is where the real, network-syncronized shuffle happens
				.shuffle_cards()
			# This wait gives the cards enough time to return to
			# their original position.
			yield(get_tree().create_timer(anim_speed * 2.5), "timeout")
		elif style == CFConst.ShuffleStyle.SPLASH:
			_add_tween_position(position,shuffle_position,0.2)
			_add_tween_rotation(rotation_degrees,shuffle_rotation,0.2)
			_tween.start()
			yield(_tween, "tween_all_completed")
			# The animation speeds have been empirically tested to look good
			anim_speed = 0.6
			for card in get_all_cards():
				card.animate_shuffle(anim_speed, CFConst.ShuffleStyle.SPLASH)
			# This has been timed to "splash" the cards at the exact moment
			# The shuffle happens, which makes the z-index change
			# unnoticeable to the player
			yield(get_tree().create_timer(anim_speed - 0.5), "timeout")
			if shuffle_after_animation:
				#this is where the real, network-syncronized shuffle happens
				.shuffle_cards()
			# The extra time is to give the cards enough time to return
			# To the starting location, and let reorganize_stack() do its magic
			yield(get_tree().create_timer(anim_speed + 0.6), "timeout")
		elif style == CFConst.ShuffleStyle.SNAP:
			_add_tween_position(position,shuffle_position,0.2)
			_add_tween_rotation(rotation_degrees,shuffle_rotation,0.2)
			_tween.start()
			yield(_tween, "tween_all_completed")
			anim_speed = 0.2
			var all_cards = get_all_cards()
			var card = all_cards[_cosmetic_rng.randi() % all_cards.size()]
			card.animate_shuffle(anim_speed, CFConst.ShuffleStyle.SNAP)
			yield(get_tree().create_timer(anim_speed * 2.5), "timeout")
			if shuffle_after_animation:
				#this is where the real, network-syncronized shuffle happens
				.shuffle_cards()
		elif style == CFConst.ShuffleStyle.OVERHAND:
			anim_speed = 0.15
			for _i in range(3):
				var random_cards = get_all_cards().duplicate()
				_cosmetic_shuffle(random_cards)
				# This calulcation prevents us from trying to tween too many
				# cards at the same time,when the deck is too big
				# The bigger the deck, the smallest the percentage of cards
				# in it, that will bounce
				var resize_div: float = 2 + 0.1 * random_cards.size()
				random_cards.resize(random_cards.size() / resize_div)
				for card in random_cards:
					card.animate_shuffle(anim_speed, CFConst.ShuffleStyle.OVERHAND)
				yield(get_tree().create_timer(anim_speed * 2.3), "timeout")
				# The shuffle after every jump in a face-up pile
				# really sells it :)
				if shuffle_after_animation:
					#this is where the real, network-syncronized shuffle happens
					.shuffle_cards()
				reorganize_stack()
		if position != init_position:
			_add_tween_position(position,init_position,0.2)
			_add_tween_rotation(rotation_degrees,0,0.2)
			_tween.start()
		z_index = CFConst.Z_INDEX_BOARD_CARDS_NORMAL
	else:
		# if we're already running another animation, just shuffle
		if shuffle_after_animation:
			#this is where the real, network-syncronized shuffle happens
			.shuffle_cards()
	reorganize_stack()
	
	is_shuffling = false
	emit_signal("shuffle_completed", self)
	scripting_bus.emit_signal("shuffle_completed", self, {"source": name})
	enable_pile_activity_signals()
	check_top_card(current_top_card)


# Overrides the re_place() function of [Pile] in order
# to also restack the cards
func re_place() -> void:
	# reorganize_stack() calls .re_place() at the end
	reorganize_stack()


# Card rotation animation
func _add_tween_rotation(
		expected_rotation: float,
		target_rotation: float,
		runtime := 0.3,
		trans_type = Tween.TRANS_BACK,
		ease_type = Tween.EASE_IN_OUT):
	_tween.remove(self,'rotation_degrees')
	_tween.interpolate_property(self,'rotation_degrees',
			expected_rotation, target_rotation, runtime,
			trans_type, ease_type)


# Card position animation
func _add_tween_position(
		expected_position: Vector2,
		target_position: Vector2,
		runtime := 0.3,
		trans_type = Tween.TRANS_CUBIC,
		ease_type = Tween.EASE_OUT):
	_tween.remove(self,'position')
	_tween.interpolate_property(self,'position',
			expected_position, target_position, runtime,
			trans_type, ease_type)

func enable_focus_mode():
	if !_has_cards:
		return
	$Control.focus_mode = Control.FOCUS_ALL

func disable_focus_mode():
	$Control.focus_mode = Control.FOCUS_NONE

func _on_Control_focus_entered():
	gain_focus()

func gain_focus():
	#while the popup is open, its duplicates are shown, not the pile
	if is_popup_open:
		return
	if !gamepadHandler.is_mouse_input():
		$Control/Highlight.set_highlight(true, CFConst.FOCUS_COLOUR_ACTIVE)
	var top_card = get_top_card()
	if top_card and top_card.state == Card.CardState.IN_PILE:
		top_card.set_state(Card.CardState.VIEWED_IN_PILE)

func _on_Control_focus_exited():
	lose_focus()

func lose_focus():
	$Control/Highlight.visible = false	
	var top_card = get_top_card()
	if top_card and top_card.state == Card.CardState.VIEWED_IN_PILE:
		top_card.set_state(Card.CardState.IN_PILE)

#ran every frame for every pile: overlaps_area instead of building the
#list of overlapping areas, and lose_focus only when the mouse just left
var _mouse_was_over := false
func check_mouse_overlap():		
	if _has_cards and cfc.game_settings.focus_style:
		if overlaps_area(cfc.NMAP.board.mouse_pointer)\
				and not cfc.card_drag_ongoing:
			gain_focus()
			_mouse_was_over = true
		elif _mouse_was_over:
			lose_focus() 
			_mouse_was_over = false


func _on_ClosePopup_pressed():
	$ViewPopup.hide()
	pass # Replace with function body.
