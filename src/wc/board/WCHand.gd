extends Hand


func _ready() -> void:
	# warning-ignore:return_value_discarded
	$Control/ManipulationButtons/DiscardRandom.connect("pressed",self,'_on_DiscardRandom_Button_pressed')
	excess_cards = ExcessCardsBehaviour.ALLOW
	card_size = card_size * cfc.hardcoded_positions_modifier

	scripting_bus.connect("card_moved_to_hand", self, "_on_card_moved")
	scripting_bus.connect("card_moved_to_board", self, "_on_card_moved")
	scripting_bus.connect("card_moved_to_pile", self, "_on_card_moved")	
	gameData.connect("game_started", self, "_on_game_started")	

func _process(_delta: float) -> void:
	var hero_id = get_my_hero_id()
	var hero = gameData.get_identity_card(hero_id)
	if hero and is_instance_valid(hero):
		var previous = self.hand_size 
		self.hand_size = hero.get_max_hand_size()
		if previous != self.hand_size:
			update_card_count_text()
	check_ghost_cards()

# Takes the top card from the specified [CardContainer]
# and adds it to this node
# Returns a card object drawn
func draw_card(pile : Pile = cfc.NMAP.deck) -> Card:
	var card = .draw_card(pile)
	if card:
		gameData.play_sfx("draw_card*")
	return(card)
	
func set_control_size(x, y):
	$Control.rect_min_size = Vector2(x,y)
	$Control.rect_size = $Control.rect_min_size

func calculate_others_offset()-> Vector2:
	var result = Vector2(0,0) 
	for group in ["top","bottom", "left", "right"]:
		var my_groups = get_groups()
		if group in my_groups:
			# We check how many other containers are in the same row/column
			for other in get_tree().get_nodes_in_group(group):
				if !other.visible:
					continue
				if other == self:
					continue
				if other.position.x + other.control.rect_size.x > result.x:
						result.x = other.position.x + other.control.rect_size.x	

	return result

# Overrides the re_place() function of [CardContainer] in order
# to also resize the hand rect, according to how many other
# CardContainers exist in the same row/column
func re_place() -> void:
	if self.name.to_lower().begins_with("ghost"):
		var my_cards = get_all_cards()
		if !my_cards or get_my_hero_id() != gameData.get_current_local_hero_id():
			self.visible = false
			self.disable()
		else:
			self.visible = true
			self.enable()

	if !self.visible:
		return			

	
	reset_location()

	#$Control.rect_size.y = card_size.y	

	var view_size = get_viewport().size/cfc.screen_scale

	if self.name.to_lower().begins_with("ghost"):
		#ghosthand has an absolute position
		var total_cards = get_all_cards().size()
		var expected_size_x = total_cards * card_size.x
		if expected_size_x:
			expected_size_x = max(expected_size_x, view_size.x/3)
		expected_size_x = min (view_size.x/2, expected_size_x)
		set_control_size(expected_size_x, card_size.y)
		position.x = 100 * cfc.hardcoded_positions_modifier.x
	
	else:
		#hand's position depends on ghosthand 
		var offset = calculate_others_offset()
		var offset_right = Vector2(200,0) *  cfc.hardcoded_positions_modifier
		var control_size = view_size - offset_right  - offset
		position.x = offset.x
		set_control_size(control_size.x, card_size.y)

	# If the hand is supposed to be shifted slightly outside the viewport
	# we do it now.
	if placement == Anchors.CONTROL:
		# When the hand is adjusted by the parent control, its default position should always be 0
		position.y = bottom_margin
	else:
		# When the hand is adjusted by its anchor
		# we need to move adjust it according to the margin
		position.y += bottom_margin
	# Finally we make sure the cards organize according to the new
	# hand-size.

	_adjust_collision_area()

	if not cfc.ut:
		yield(get_tree(), "idle_frame")
	for c in get_all_cards():
		c.interruptTweening()
		c.reorganize_self()
		
func _adjust_collision_area() -> void:
	if ($CollisionShape2D.disabled):
		return
	#$CollisionShape2D.disabled = true
		
	var control_size = $Control.rect_size
	var _position = self.position
	var _extents = $CollisionShape2D.shape.extents
	var new_extents = Vector2(round(control_size.x/2), round(control_size.y/2))

	$CollisionShape2D.shape.extents =  new_extents #control_size / 2
	$CollisionShape2D.position = control_size / 2
	highlight.rect_size = control_size		



	if self.name.to_lower().begins_with("ghost"):
		pass
	else:
		pass

func get_my_hero_id():
	var hero_id = self.name.substr(self.name.length()-1)
	return int(hero_id)

func reorganize_hands():
	if self.name.to_lower().begins_with("ghost"):
		self.re_place()	
		cfc.NMAP["hand" + str(get_my_hero_id())].re_place()	
		
func add_child(node:Node, legible_unique_name:bool=false):
	.add_child(node, legible_unique_name)
	reorganize_hands()
	reorganize_focus_mode()
	
	
func remove_child(node:Node):
	.remove_child(node)
	clear_focus_mode(node)
	reorganize_hands()	
	reorganize_focus_mode()	

func clear_focus_mode(node):
	if !node as Card:
		return
	var control = node._control
	control.focus_neighbour_left = ""				
	control.focus_neighbour_right = ""


func retrieve_ghostable_scripts(card):
	if !is_instance_valid(card):
		return null
		
	var state_exec = card.get_state_exec()
	
	if (state_exec != "pile"):
		return null

	var parent = card.get_parent()
	if !parent:
		return null

	#player_ghostable_pile: another pile whose cards can get a ghost
	#(Daredevil's Sense deck, extra_player_decks "groups")
	if !parent.is_in_group("player_discard") and !parent.is_in_group("player_deck") \
			and !parent.is_in_group("player_ghostable_pile"):
		return	null
		
	var card_scripts = card.retrieve_scripts("manual", {"requesting_hero_id" :  get_my_hero_id()})
	if !card_scripts:
		return null
		
	var state_scripts_data = card.retrieve_current_state_scripts(card_scripts)
	var state_scripts = state_scripts_data["state_scripts"]
	return state_scripts

func check_ghost_card(card):
	var has_card = null
	for c in self.get_all_cards():
		if c.get_real_card() == card:
			has_card = c
			break
			
	var scripts = retrieve_ghostable_scripts(card)
	if (scripts):
		if (!has_card):
			has_card = cfc.instance_ghost_card(card, get_my_hero_id())
			add_child(has_card)
			#cards come as facedown by default, forcing it as faceup loads the front card art
			has_card.set_is_faceup(true, true)
	else:
		if (has_card):
			remove_child(has_card)
			has_card.queue_free()
			
var _refresh_ghost_cards_needed = false
func refresh_ghost_cards():
	if self.name.to_lower().begins_with("ghost"):
		_refresh_ghost_cards_needed = true

#removes the ghosts whose real card is gone (deleted, or about to be).
#check_ghost_card can't: it finds a ghost from its real card. Ghosts left
#from a previous game stayed in the ghost hand, still listening to signals:
#two Acute Tactility ghosts from a Daredevil test put last_threat_removed on
#the stack on one client only (test_2p_encounter_highway-robbery_return)
func purge_orphan_ghosts():
	if !self.name.to_lower().begins_with("ghost"):
		return
	for c in self.get_all_cards():
		if !c.has_method("get_real_card"):
			continue
		var real_card = c.get_real_card()
		if is_instance_valid(real_card) and !real_card.is_queued_for_deletion() \
				and real_card.is_inside_tree():
			continue
		remove_child(c)
		c.queue_free()

func check_ghost_cards():
	if !_refresh_ghost_cards_needed:
		return
	purge_orphan_ghosts()
	var hero_id = get_my_hero_id()
	for pile_name_prefix in ["discard", "deck"]:
		var pile_name = pile_name_prefix + str(hero_id)
		var pile = cfc.NMAP.get(pile_name, null)
		if !pile:
			return
		var cards = pile.get_all_cards()
		for card in cards:
			check_ghost_card(card)

	for card in self.get_all_cards():
		check_ghost_card(card.get_real_card())
		
	_refresh_ghost_cards_needed = false

func _on_card_moved(_card, _details):
	refresh_ghost_cards()

func _on_game_started():
	refresh_ghost_cards()
