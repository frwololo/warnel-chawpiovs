extends Node2D


# Declare member variables here. Examples:
# var a = 2
# var b = "text"

var scenario_data: ScenarioDeckData
var active_villain = null
var villains = {}

# a temporary variable to move cards after all clients have loaded them,
# to avoid scripts triggering incorrectly
var _post_load_move:= {}
var _cards_loaded:= {}

#things to do after everything is properly loaded.
#This will trigger execute_scripts
#so all clients need to be loaded before calling this
func post_load_move(details):
	for card in _post_load_move:
		var data = _post_load_move[card]
		var pile_name = data.get("pile", "")
		var slot = data.get("slot", null)
		
		if (pile_name):
			card.move_to(cfc.NMAP[pile_name])
		if slot:
			card.move_to(cfc.NMAP.board, -1, slot)
			card.set_is_faceup(true)
		
	
				
#	for card in _post_load_move:				
#		#card.interruptTweening()
#		card.reorganize_self()	
	_post_load_move = {} #reset
	if details.get("shuffle", false):		
		shuffle_deck()	
	
	return			


remotesync func cards_preloaded(details):
	var client_id = cfc.get_rpc_sender_id() 	
	_cards_loaded[client_id] = true
	if _cards_loaded.size() == gameData.network_players.size():
		_cards_loaded = {} #reset just in case
		post_load_move(details)

# Called when the node enters the scene tree for the first time.
func _ready():
	scenario_data = gameData.scenario
	scripting_bus.connect("card_moved_to_hand", self, "_card_moved_to_pile")
	scripting_bus.connect("card_moved_to_board", self, "_card_moved_to_board")
	scripting_bus.connect("card_moved_to_pile", self, "_card_moved_to_pile")	
	
	pass # Replace with function body.

func _card_moved_to_board(card, _details):	
	add_villain(card)

func _card_moved_to_pile(card, _details):
	if !card.is_card_type("villain"):
		return	
	
	remove_villain(card)	

func get_all_cards():
	#todo
	var cardsArray := []
	for obj in get_children():
		if obj as Card: cardsArray.append(obj)	
	return(cardsArray)	


func load_deck(encounter_deck_data, target_deck = "deck_villain"):
	var card_array = []
	for card_data in encounter_deck_data:
		var quantity = card_data.get("quantity", 1)
		#cards.append(ckey)
		for _i in range (quantity):
			var ckey = card_data["_code"]
			#the villain's, unless the card is a player's (campaign cards
			#set aside: ScenarioDeckData._add_campaign_set_aside)
			card_array.append(cfc.instance_card(ckey, int(card_data.get("_owner_hero_id", 0))))

	for card in card_array:
		cfc.NMAP[target_deck].add_child(card)
		#card.set_is_faceup(false,true)
		card._determine_idle_state()	

func load_scenario():
	# DONE in ScenarioDeckData.gd
	# select the villain
	# set all villain cards aside, and based on difficulty, put one of them in play
	# find all "main scheme" cards that belong to that villain and set them aside
	# retrieve the setup instructions for the first main scheme
	# Create encounter deck, add hero obligations
		# remaining villain cards
		# encounter sets
		# suggested modular
	
	#Create Draw Pile from encounter deck
	load_deck(scenario_data.get_encounter_deck())
	load_deck(scenario_data.get_aside_deck(), "set_aside")

	var extra_decks = scenario_data.get_extra_decks()
	for extra_deck in extra_decks:
		load_deck(extra_deck["deck_contents"], extra_deck["name"])
		#shuffled right away, before the setup goes on: shuffle_deck waits
		#for the animations and shuffles after its own, so the game's rng
		#was drawn from in a different order on each client (multiplayer
		#desync: each client revealed a different card from the deck)
		cfc.NMAP[extra_deck["name"]].shuffle_cards(!gameData.testSuite, false)

	var scheme_data = scenario_data.schemes[0]
	var scheme_ckey = scheme_data["_code"] 
	load_scheme(scheme_ckey)	
	
	var villains_data = init_scenario_villains()

	#check if we have a rules override
	var sceng = gameData.theGameObserver._get_script_sceng("override_get_next_villain")
	if sceng:
		var villain_loaded = false
		var sceng_return = sceng.execute(CFInt.RunType.PRIME_ONLY)
		#if not sceng.all_tasks_completed:
		if sceng_return is GDScriptFunctionState && sceng_return.is_valid():				
			yield(sceng_return,"completed")	
		for potential_villain in sceng.all_subjects_so_far:
			if potential_villain.is_card_type("villain"):
				var ckey = potential_villain.get_property("_code")
				load_villain(ckey)
				villain_loaded = true
		if !villain_loaded:
			cfc._rpc(self,"cards_preloaded", {"shuffle" : true})	
		return null	

	if !villains_data:
		return null
	
	if scenario_data.get_scenario_option("randomize_villain_activation_order"):
		CFUtils.shuffle_array(villains_data)
		
	for villain_data in villains_data:
		var ckey = villain_data["_code"] 
		load_villain(ckey)

	if scenario_data.get_scenario_option("randomize_villain_activation_order"):
		var i = 1
		for card in villains.values():
			card.properties["activation_order"] = i	
			i += 1

func init_scenario_villains():
	var villains_data = scenario_data.get_villains()
	var count_villains = villains_data.size()
	if !count_villains:
		var _error = 1
		return []
	
	var grid_spacer = 100
	if count_villains > 3:
		grid_spacer = 0
	#creating the appropriate number of slots for villains in the scenario
	var grid: BoardPlacementGrid = cfc.NMAP.board.get_grid("villain")
	if grid:
		grid.set_h_separation(grid_spacer *  cfc.hardcoded_positions_modifier.x)
		if grid.get_slot_count() != count_villains:
			grid.delete_all_slots_but_one()
			for i in count_villains-1:
				#todo need to shift the position of schemes?
				grid.add_slot()
	
	return villains_data
	
func load_villain(card_id, call_preloaded = {"shuffle" : true}):	
	var card = gameData.retrieve_from_side_or_instance(card_id, 0)
	card.set_is_faceup(true)	
	#TODO cleaner way to add the villain there?
	#cfc.NMAP["deck_villain"].add_child(card)
	var grid: BoardPlacementGrid = cfc.NMAP.board.get_grid("villain")
	var slot: BoardPlacementSlot
	if grid:
		slot = grid.find_available_slot()
		if slot:
			slot.reserve(card)
			villains[slot] = card
			_post_load_move[card] = {
				"slot": slot
			}
		else:
			var _error = 1
	if !active_villain:
		set_active_villain(card)
	if call_preloaded:
		cfc._rpc(self,"cards_preloaded", call_preloaded)
	return active_villain
	

func load_scheme(card_id, call_preloaded = {}):	
	# Put first main scheme in play --> this should trigger its "put in play" abilitiies
	# TODO how to "flip" a card...
	var card = gameData.retrieve_from_side_or_instance(card_id, 0)
	card.set_is_faceup(true)
	#card.set_is_faceup(true)	
	#TODO cleaner way to add the villain there?
	if !card.get_parent():
		cfc.NMAP["deck_villain"].add_child(card)
	card._determine_idle_state()
	
	
	var grid: BoardPlacementGrid = cfc.NMAP.board.get_grid("schemes")
	var slot: BoardPlacementSlot
	if grid:
		slot = grid.find_available_slot()
		if slot:
			_post_load_move[card] = {
				"slot": slot,
			}
	if call_preloaded:
		cfc._rpc(self,"cards_preloaded", call_preloaded)		
	return card	
	pass


func shuffle_deck(target_deck = "deck_villain") -> void:
	var pile = cfc.NMAP[target_deck]
	while pile.are_cards_still_animating():
		yield(pile.get_tree().create_timer(gameData.scaled_time(0.2)), "timeout")
	if gameData.testSuite:
		#accelerate for testSuite stuff (remove animation)
		pile.shuffle_cards(false)
	else:	
		#normal gameplay
		pile.shuffle_cards()

func get_villains():
	var result = []
	for key in villains:
		var villain = villains[key]
		if !villain.is_onboard:
			continue
		result.append(villains[key])
	return result
	
func get_villain():
	return active_villain

func set_active_villain(card):			
	active_villain = card

func add_villain(card):
	if !card.is_card_type("villain"):
		return
			
	villains[card._placement_slot] = card

func remove_villain(card):
	var key_to_remove = ""
	for key in villains:
		var villain = villains[key]	
		if villain == card:
			key_to_remove = key
			break
	if key_to_remove:
		villains.erase(key_to_remove)
	
	if card == active_villain:
		set_active_villain(null)
		for key in villains:
			set_active_villain(villains[key])
			break
#	if !active_villain:
#		var _error = 1
#		#revert to avoid crashes
#		set_active_villain(card)

func reset():
	set_active_villain(null)
	villains = {}
	_post_load_move= {}
	_cards_loaded= {}	
