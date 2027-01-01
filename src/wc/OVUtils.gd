extends OVUtils

func get_script_identity(script, trigger_details):
	var hero_id = 0
	
	var override_hero_id = script_override_hero_id(trigger_details)
	if override_hero_id:
		hero_id = override_hero_id
	else:
		var owner:WCCard = script.owner
		hero_id = owner.get_controller_hero_id()
	
	if not hero_id:
		hero_id = gameData.get_currently_acting_identity_id()
		
	return gameData.get_identity_card(hero_id)
		
#the hero a script runs for instead of its card's controller: the player of
#the current pass of a for_each_player rule (override_hero_id), else the hero
#using an action of an encounter card (override_controller_id, see
#WCCard._add_encounter_action_hero: Impossible Object's "attach this card to
#your hero" went to the currently acting hero, not the one paying), 0 if none
static func script_override_hero_id(trigger_details) -> int:
	var hero_id = trigger_details.get("override_hero_id", 0)
	if !hero_id:
		hero_id = trigger_details.get("override_controller_id", 0)
	return int(hero_id) if hero_id else 0

func preprocess_subject_definition(script: ScriptObject):
#	var subject = overrides.get("subject", get_property(SP.KEY_SUBJECT))
	var subject = script.get_property(SP.KEY_SUBJECT)
	var subject_str = subject if (typeof(subject) == TYPE_STRING) else ""
	var script_definition = script.script_definition.duplicate()		
	#replace targeting with selection (optional)
	if CFConst.OPTIONS.get("replace_targetting_with_selection", false):
		if subject == SP.KEY_SUBJECT_V_TARGET:
			script_definition[SP.KEY_SUBJECT] = SP.KEY_SUBJECT_V_BOARDSEEK
			script_definition[SP.KEY_SELECTION_TYPE] = "equal" 
			script_definition[SP.KEY_SELECTION_COUNT] = 1
			script_definition[SP.KEY_NEEDS_SELECTION] = true
			script_definition[SP.KEY_SUBJECT_COUNT] = "all"
			script_definition["filter_state_seek"] = script_definition["filter_state_subject"]	
	
	match subject_str:
		"find":
			script_definition[SP.KEY_SUBJECT] = SP.KEY_SUBJECT_V_TUTOR
			if !script_definition.has("src_contrainer"):
				var all_containers = ["deck_villain", "discard_villain", "set_aside", "board"]
				for i in gameData.get_team_size():
					var hero_id = i + 1
					for zone in ["hand", "deck", "discard"]:
						all_containers.append(zone + str(hero_id))
				script_definition["src_container"] = all_containers
	
		#more than 1 villain, need to modify some cards rules in real time
		SP.KEY_SUBJECT_V_VILLAIN:
			var villains = gameData.get_villains()
			if villains.size() > 1:
				if !script.owner.is_encounter():
					script_definition[SP.KEY_SUBJECT] = SP.KEY_SUBJECT_V_BOARDSEEK
					script_definition[SP.KEY_SELECTION_TYPE] = "equal" 
					script_definition[SP.KEY_SELECTION_COUNT] = 1
					script_definition[SP.KEY_NEEDS_SELECTION] = true
					script_definition[SP.KEY_SUBJECT_COUNT] = "all"
					script_definition["filter_state_seek"] = [
						{
							"filter_properties": {
								"type_code": "villain"
							}
						}
					]
		#more than 1 main scheme, need to modify some cards rules in real time
		SP.KEY_SUBJECT_V_MAIN_SCHEME:
			var schemes = gameData.get_main_schemes()
			#one main scheme per player: no choice, see get_main_schemes_for
			if schemes.size() > 1 and !gameData.is_main_scheme_per_player():
				if !script.owner.is_encounter():
					script_definition[SP.KEY_SUBJECT] = SP.KEY_SUBJECT_V_BOARDSEEK
					script_definition[SP.KEY_SELECTION_TYPE] = "equal" 
					script_definition[SP.KEY_SELECTION_COUNT] = 1
					script_definition[SP.KEY_NEEDS_SELECTION] = true
					script_definition[SP.KEY_SUBJECT_COUNT] = "all"
					script_definition["filter_state_seek"] = [
						{
							"filter_properties": {
								"type_code": "main_scheme"
							}
						}
					]
		
		#PvP (Civil War) related subjects. 
		#TODO
		#in the meantime we replace those with automated decisions by the engine
		"enemy_team_tutor_and_choose":
			script_definition[SP.KEY_SUBJECT] = "tutor"
			script_definition[SP.KEY_SORT_BY] = "random" 
			script_definition[SP.KEY_SUBJECT_COUNT] = 1

		"enemy_team_boardseek_and_choose":
			script_definition[SP.KEY_SUBJECT] = "boardseek"
			script_definition[SP.KEY_SUBJECT_INDEX] = "random" 
			script_definition[SP.KEY_SUBJECT_COUNT] = 1
						
						
	return script_definition 

#"attachments" subject: keep at most subject_count cards, as boardseek does.
#It used to return all matching attachments whatever subject_count said
#(Davos shuffled every tucked Crane Daughter into the encounter deck, not 1).
#Only when subject_count is written in the script (its default value would
#limit scripts relying on getting all attachments), and not when the cards
#are then selected: subject_count is the number of candidates there
#(Plot Convenience, Jet Belt: subject_count 1 + needs_selection)
func _limit_attachments_subject_count(script: ScriptObject, subjects: Array, stored_integer: int) -> Array:
	if !script.script_definition.has(SP.KEY_SUBJECT_COUNT):
		return subjects
	if script.get_property(SP.KEY_NEEDS_SELECTION):
		return subjects
	var subject_count = script.script_definition[SP.KEY_SUBJECT_COUNT]
	if str(subject_count) == SP.KEY_SUBJECT_COUNT_V_ALL:
		return subjects
	if str(subject_count) == SP.VALUE_RETRIEVE_INTEGER:
		subject_count = stored_integer
	else:
		subject_count = script.retrieve_integer_property(SP.KEY_SUBJECT_COUNT)
	if subject_count < 0 or subjects.size() <= subject_count:
		return subjects
	return subjects.slice(0, subject_count - 1) if subject_count > 0 else []

func get_subjects(script: ScriptObject, _subject_request, _stored_integer : int = 0, run_type = CFInt.RunType.NORMAL, trigger_details :={}) -> Array:
	var results = []
	
	if typeof(_subject_request) == TYPE_DICTIONARY:
		if _subject_request.has("func_name"):
			var func_name = _subject_request["func_name"]
			var params = _subject_request.get("func_params", {})
			results = cfc.ov_utils.func_name_run(script.owner, func_name, params, script)	
			return results
		else:
			#unsupported
			return results
	
	if _subject_request.begins_with("trigger_details_"):
		if !trigger_details:
			return results
		var property = _subject_request.substr(16)
		var value = trigger_details.get(property, null)
		if value:
			if typeof(value) == TYPE_ARRAY:
				return guidMaster.replace_guids_to_objects(value)
			results.append(guidMaster.replace_guids_to_objects(value))
		return results
	
	if _subject_request.begins_with(SP.KEY_SUBJECT_V_A_IDENTITY):
		var hero_id = _subject_request.substr(SP.KEY_SUBJECT_V_A_IDENTITY.length())
		var hero_card = gameData.get_identity_card(int(hero_id))
		results.append(hero_card)	
		return results	

	#anything that starts with "campaign_", we retrieve the matching campaign log data
	#and convert it to cards
	if _subject_request.begins_with("campaign_"):
		var campaign_key = _subject_request.replace("campaign_", "")
		var campaign_data = gameData.campaign.get_value(campaign_key)
		if typeof(campaign_data) == TYPE_ARRAY:
			for key in campaign_data:
				var card = cfc.NMAP.board.find_card_by_name(key, false, true)
				if card:
					results.append(card)	
			#"sort_by" and "subject_count" when given (Age of Apocalypse: one
			#available MISSION side scheme at random). Without them, all
			if script.script_definition.has(SP.KEY_SORT_BY):
				results = script.sort_subjects(results)
			var count = script.script_definition.get(SP.KEY_SUBJECT_COUNT, null)
			if typeof(count) in [TYPE_INT, TYPE_REAL] and int(count) > 0 and results.size() > int(count):
				results = results.slice(0, int(count) - 1)
			return results
		return []	
	
	var owner:WCCard = script.owner
	
	var res = owner.script_variables.get(_subject_request, null)
	if res and typeof(res) == TYPE_ARRAY:
		results = res.duplicate()
		return results
					
	match _subject_request:
		"function":
			var func_name = script.get_property("subject_func_name", {})
			var func_params = script.get_property("subject_func_params", {})
			if func_name:
				var subjects = call(func_name, func_params, script)
				results += subjects
		"flip_side":
			var back_code = owner.get_card_back_code()
			if (back_code):
				var new_card = gameData.retrieve_from_side_or_instance(back_code,owner.get_owner_hero_id())
				if new_card:
					results.append(new_card)
		"trigger_flip_side":
			var trigger_object:WCCard = script.trigger_object
			var back_code = trigger_object.get_card_back_code() if trigger_object else ""
			if (back_code):
				var new_card = gameData.retrieve_from_side_or_instance(back_code,trigger_object.get_owner_hero_id())
				if new_card:
					results.append(new_card)
		"last_target":
			var card = gameData.last_target
			if card:
				results.append(card)	
		"my_last_target":
			var card = owner.my_last_target
			if card:
				results.append(card)		
		"my_last_subjects":
			if owner.last_subjects:
				results.append(owner.last_subjects.duplicate())												
		#when an existing subject already exists for the script
		"current_subject":
			results = script.subjects	
		SP.KEY_SUBJECT_V_CURRENT_ATTACKER:
			var attacker = gameData.theStack.get_context_details("attack", "attacker")
			if attacker:
				results.append(attacker)		
		SP.KEY_SUBJECT_V_HOST:
			if (owner.current_host_card):
				results.append(owner.current_host_card)
		SP.KEY_SUBJECT_V_ATTACHMENTS:
			var host = script.script_definition.get(SP.KEY_ATTACHMENTS_HOST, "")
			if host:
				host = script._local_find_subjects(0, CFInt.RunType.NORMAL, {"subject" : host})
			if host:
				host = host[0]
				var subjects_array = host.attachments
				for c in subjects_array:
					if SP.check_validity(c, script.script_definition, "attachment", owner):
						results.append(c)
			else:
				for potential_host in cfc.NMAP.board.get_all_cards():
					var subjects_array = potential_host.attachments
					for c in subjects_array:
						if SP.check_validity(c, script.script_definition, "attachment", owner):
							results.append(c)
			results = _limit_attachments_subject_count(script, results, _stored_integer)
		#the cards used to pay for this card's last cost (Spectrum: "tuck 1 card
		#used to pay for her"), filtered by filter_state_paid_with
		"paid_with":
			for data in owner._last_paid_with:
				var c = data.get("source", null)
				if !is_instance_valid(c) or !(c is WCCard) or c in results:
					continue
				if SP.check_validity(c, script.script_definition, "paid_with", owner):
					results.append(c)
		SP.KEY_SUBJECT_V_CARDS_PLAYED_THIS_PHASE:
			var subjects_array = gameData.get_cards_played_this_phase()
			for c in subjects_array:
				if SP.check_validity(c, script.script_definition, "card_played", owner):
					results.append(c)									
		SP.KEY_SUBJECT_V_CARDS_PLAYED_THIS_ROUND:
			var subjects_array = gameData.get_cards_played_this_round()
			for c in subjects_array:
				if SP.check_validity(c, script.script_definition, "card_played", owner):
					results.append(c)	
		SP.KEY_SUBJECT_V_MY_HERO:
			var hero_card = get_script_identity(script, trigger_details)
			if (hero_card and hero_card.is_hero_form()):
				results.append(hero_card)
		SP.KEY_SUBJECT_V_MY_IDENTITY:
			var hero_card = get_script_identity(script, trigger_details)
			if (hero_card): #At load time it is possible the hero isn't set yet
				results.append(hero_card)
		SP.KEY_SUBJECT_V_MY_NEMESIS:
			var hero_card = get_script_identity(script, trigger_details)
			if (hero_card): #At load time it is possible the hero isn't set yet			
				var src_containers = script.get_property(SP.KEY_SRC_CONTAINER, [])
				if src_containers:
					#nemesis minion(s) in the given containers, e.g. "set_aside"
					#(The King's Gambit), only those matching filter_state_subject,
					#so that a cost with no matching nemesis fails
					if typeof(src_containers) == TYPE_STRING:
						src_containers = [src_containers]
					for nemesis in hero_card.get_nemesis_minions(false):
						var in_containers = false
						for src_container in src_containers:
							var pile = cfc.NMAP.get(src_container, null)
							if pile and pile.has_card(nemesis):
								in_containers = true
						if !in_containers:
							continue
						if SP.check_validity(nemesis, script.script_definition, "subject", owner):
							results.append(nemesis)
				else:
					var nemesis = hero_card.get_nemesis_minions()
					if nemesis:
						results += nemesis					
		SP.KEY_SUBJECT_V_MY_ALTER_EGO:
			var hero_card = get_script_identity(script, trigger_details)
			if (hero_card and hero_card.is_alter_ego_form()):
				results.append(hero_card)	
		"first_player":
			var first_player_card = gameData.get_first_player()
			if first_player_card:
				results.append(first_player_card)									
		SP.KEY_SUBJECT_V_VILLAIN:
			var villain = gameData.get_villain()
			if villain:
				results.append(villain)
		SP.KEY_SUBJECT_V_MAIN_SCHEME:
			results += gameData.get_main_schemes_for(script.owner)
		SP.KEY_SUBJECT_V_DISCARD_UNTIL:
			results = _discard_until_find(script, run_type)
		SP.KEY_SUBJECT_CURRENT_ACTIVATION_ENEMY:
			var activation_script = script.owner.get_current_activation_details()
			if !activation_script:
				activation_script = gameData.get_latest_activity_script()			
			if activation_script:
				results.append(activation_script.owner)
		SP.KEY_SUBJECT_CURRENT_ACTIVATION_TARGET:
			var activation_script = script.owner.get_current_activation_details()
			if !activation_script:
				activation_script = gameData.get_latest_activity_script()			
			if activation_script and activation_script.subjects:
				results+= activation_script.subjects				
		#the identity of the player controlling the trigger card (Grim Reaper:
		#"deal that ally's controller a facedown encounter card")
		"trigger_controller":
			var trigger_card = script.trigger_object
			if is_instance_valid(trigger_card) and trigger_card.has_method("get_controller_hero_id"):
				var controller_id = trigger_card.get_controller_hero_id()
				if controller_id > 0:
					results.append(gameData.get_identity_card(controller_id))
		SP.KEY_SUBJECT_CURRENT_HERO_TARGET:
			results.append(gameData.get_identity_card(gameData.get_current_activity_hero_target()))							
		SP.KEY_SUBJECT_EVENT_SOURCE_HERO:
			var event_source_hero_id = get_event_source_hero_id(trigger_details)
			if event_source_hero_id > 0:
				var event_source_hero = gameData.get_identity_card(event_source_hero_id)
				results.append(event_source_hero)
		"":
			pass
		_: 
			#anything else we try to find a card by that name on the board
			var search_both_sides = script.get_property("search_both_sides", false)
			var card = cfc.NMAP.board.find_card_by_name(_subject_request, search_both_sides)
			if card:
				results.append(card)
	return results

#subject "discard_until": the cards from the top of src_container down to the
#first one matching filter_state_discard_until, that one included (all of
#them get discarded), or the whole container if none matches.
#The matching card is saved in the owner's script variable
#"discard_until_found" (an empty array if none), the subject the next tasks
#use to act on it. It is followed as a card, not as a position: discarding
#the last card of a deck can shuffle the discard pile (with that card) back
#into the deck (GameData.check_empty_decks), so it is not always the top
#card of the discard pile
func _discard_until_find(script: ScriptObject, _run_type) -> Array:
	var subjects_array := []
	var found := []
	var src_container = script.get_property(SP.KEY_SRC_CONTAINER)
	src_container = cfc.NMAP.get(src_container, null)
	if src_container:
		var src_cards:Array = src_container.get_all_cards()
		for i in range(src_cards.size() - 1, -1, -1):
			var card = src_cards[i]
			subjects_array.append(card)
			if SP.check_validity(card, script.script_definition, SP.KEY_SUBJECT_V_DISCARD_UNTIL, script.owner):
				found.append(card)
				break
	script.owner.script_variables[SP.KEY_SUBJECT_V_DISCARD_UNTIL_FOUND] = found
	return subjects_array


func can_pay_as_resource(to_pay:Dictionary, resource_cards:Array, script = null):
	var total_resources: ManaPool = ManaPool.new()
	#resources without the cards that can only overpay (resource_overpay_only)
	var cost_resources: ManaPool = ManaPool.new()
	var has_overpay_only := false
	for card in resource_cards:
		var mana = card.get_resource_value_as_mana(script)
		total_resources.add_manacost(mana)
		if card.get_property("resource_overpay_only", 0, true):
			has_overpay_only = true
		else:
			cost_resources.add_manacost(mana)
	
	var to_pay_as_cost : ManaCost = ManaCost.new()
	to_pay_as_cost.init_from_dictionary(to_pay)
	#Mr. Hollywood: "generate a resource to overpay for a card", the cost is
	#paid without it
	if has_overpay_only and !cost_resources.can_pay_total_cost(to_pay_as_cost):
		return false
	var post_payment_pool = total_resources.can_pay_total_cost(to_pay_as_cost)
	if post_payment_pool:
		return post_payment_pool
	return false

func parse_post_prime_replacements(script_task:ScriptObject) -> Dictionary:
	if !script_task.is_primed:
		var _error = 1
		#TODO error handling
		return script_task.script_definition

	var wip_definitions := script_task.script_definition.duplicate(true)
	var subjects = script_task.subjects
	if !subjects and script_task.owner.has_method("get_parent_script"):
		subjects = script_task.owner.parent_script.subjects if script_task.owner.parent_script else []
	var subject_controller_hero = 0
	if subjects:
		if typeof(subjects[0]) != TYPE_INT: #AskInteger passes an int, not a card, we need to skip that case
			subject_controller_hero = subjects[0].get_controller_hero_id()
			wip_definitions = WCUtils.search_and_replace(wip_definitions, "{__subject_hero_id__}", str(subject_controller_hero), false)	
			
	return wip_definitions

static func next_activation_order_villain(func_params, _script = null):
	var token_name = func_params.get("token_name", "active_counter")
	var counter_name = func_params.get("counter_name", "activation_order")
	var start_value = 0
	
	var source = cfc.NMAP.board.find_card_with_token(token_name) if token_name else null
	if source:
		start_value = source.get_property(counter_name, start_value)
	
	var chosen_villain = null
	var current_villains = gameData.get_villains()
	var sorting_list:= []
	for villain in current_villains:
		var value = villain.get_property(counter_name, 0)
		if !value:
			#TODO in testsuite the activation_order property is not available
			#the same problem will exist in savegames, this property needs to be saved somehow
			value = villain.tokens.get_token_count("__" + counter_name)
		sorting_list.append({
			"card": villain,
			"value": value
		})
	sorting_list.sort_custom(CFUtils,'sort_by_card_field')	
				
	for i in sorting_list.size():
		var element = sorting_list[i]
		if element["value"] > start_value:
			chosen_villain = element["card"]
			break
	if sorting_list and !chosen_villain:
		chosen_villain = sorting_list[0]["card"]
	if chosen_villain:
		return [chosen_villain]
	return []
		

static func func_name_run(object, func_name, func_params, script = null):
	if "||" in func_name:
		var func_names = func_name.split("||")
		var result = false
		for fn in func_names:
			result = result or func_name_run(object, fn, func_params, script)
		return result
		
	if "&&" in func_name:
		var func_names = func_name.split("&&")
		var result = true
		for fn in func_names:
			result = result and func_name_run(object, fn, func_params, script)
		return result		
	
	var reverse_result = false
	if func_name.begins_with("!"):
		func_name = func_name.substr(1)
		reverse_result = true

	#func_name: "foo_bar>=5"
	var comparison = ""
	var comparison_value = 0
	for comparison_str in ["==", ">=", "<=", ">", "<"]:
		var str_position = func_name.find(comparison_str)
		if str_position == -1:
			continue
		comparison = comparison_str
		comparison_value = func_name.substr(str_position + comparison_str.length())
		if comparison_value.is_valid_integer():
			comparison_value = int(comparison_value)
		elif comparison_value.trim_suffix("p").is_valid_integer():
			comparison_value = int(comparison_value.trim_suffix("p")) * cfc.count_players()	
		elif script:
			comparison_value = script.retrieve_integer_property(comparison_value,0, func_params)
		else:
			print_debug("error in script for " + func_name)
			comparison_value = 0
		
		func_name = func_name.substr(0, str_position)
		break
	var result = object.call(func_name, func_params, script)



	if typeof(result) == TYPE_BOOL:
		if result:
			result = 1
		else:
			result = 0

	var multiplier = 1
	var divider: int = 1
	var plus:int = 0
	if func_params.has("multiplier"):
		multiplier = script.retrieve_integer_property("multiplier",0, func_params)
	if func_params.has("divider"):
		divider = script.retrieve_integer_property("divider",0, func_params)
	if func_params.has("plus"):
		plus = script.retrieve_integer_property("plus",0, func_params)
		
	if typeof(result) in [TYPE_INT]:
		result = (result + plus) * multiplier / divider
	
	if typeof(result) in [TYPE_INT, TYPE_BOOL] and reverse_result:
		if result:
			result = 0
		else:
			result = 1

	var prefix = func_params.get("prefix", "")
	var suffix = func_params.get("suffix", "")
	if typeof(result) in [TYPE_STRING] and prefix or suffix:
		result = prefix + result + suffix	
	
	if typeof(result) == TYPE_INT:
		var max_value =  func_params.get("max", null)
		if max_value != null:
			result = min(result, max_value)
		var min_value =  func_params.get("min", null)
		if min_value != null:
			result = max(result, min_value)		
		
		match comparison:
			"==":
				if result == comparison_value:
					result = 1
				else:
					result = 0
			">=":
				if result >= comparison_value:
					result = 1
				else:
					result = 0
			"<=":
				if result <= comparison_value:
					result = 1
				else:
					result = 0			
			">":
				if result > comparison_value:
					result = 1
				else:
					result = 0			
			"<":
				if result < comparison_value:
					result = 1
				else:
					result = 0			
		
	return result

static func dummy_func_name_run(owner_card, trigger_card, func_name, func_params, trigger_details = {}):
	func_params = static_pre_task_prime(func_params, owner_card)
	var dummy_script = ScriptTask.new(owner_card, {"name": "nop"}, trigger_card, trigger_details)	
	return func_name_run(owner_card, func_name, func_params, dummy_script)	

#TODO all calls to this method are in core which isn't good
#Need to move something, somehow
func confirm(
		owner,
		script: Dictionary,
		card_name: String,
		task_name: String,
		type := "task") -> bool:
	cfc.add_ongoing_process(owner, "confirm")
	var is_accepted := true
	# We do not use SP.KEY_IS_OPTIONAL here to avoid causing cyclical
	# references when calling CFUtils from SP
	if script.get("is_optional_" + type):
		cfc.game_paused = true
		var deciding_network_id = _confirm_network_id(owner, script)
		gameData._acquire_user_input_lock(deciding_network_id)
		var my_network_id = cfc.get_network_unique_id()
		var is_master:bool =  (deciding_network_id == my_network_id)
		var confirm = _OPTIONAL_CONFIRM_SCENE.instance()

#Showing this menu here has led to weird side effects such as non trigger of some ability, need to dig
#		if task_name != "manual":
#			var announcer_data = script.get("announcer_data", {})
#			if announcer_data:
#				gameData.theAnnouncer.choices_menu(owner, announcer_data["origin_event"] ,confirm ,announcer_data["interacting_hero"] )			
					
		cfc.add_modal_menu(confirm)
		confirm.prep(card_name,task_name, is_master)
		# We have to wait until the player has finished selecting an option
		yield(confirm,"selected")
		# If the player selected "No", we don't execute anything
		if not confirm.is_accepted:
			is_accepted = false
		# Garbage cleanup
		confirm.hide()
		cfc.remove_modal_menu(confirm)
		confirm.queue_free()
		gameData._release_user_input_lock(deciding_network_id)
		cfc.game_paused = false
	cfc.remove_ongoing_process(owner, "confirm")	
	return(is_accepted)

#the network id of the player who answers an optional confirmation: the
#hero UserInteractionAuthority allowed to make the decision (CardTemplate
#passes it as announcer_data.interacting_hero), else the card's controller.
#An encounter card (Thanos's Helmet, Head of Steam...) has no controller
#(hero 0, network id 0): nobody was master, the Yes/No buttons were disabled
#for everyone (the test suite answers with force_select_by_title, which
#doesn't check the buttons)
func _confirm_network_id(owner, script: Dictionary) -> int:
	var interacting_hero = 0
	var announcer_data = script.get("announcer_data", {})
	if typeof(announcer_data) == TYPE_DICTIONARY:
		interacting_hero = int(announcer_data.get("interacting_hero", 0))
	if !interacting_hero and is_instance_valid(owner) and owner.has_method("get_controller_hero_id"):
		interacting_hero = owner.get_controller_hero_id()
	if interacting_hero <= 0:
		#an encounter card's ability without an authorized hero: the
		#hero currently playing (first player outside of player turns)
		var playing = gameData.get_currently_playing_hero_ids()
		interacting_hero = playing[0] if playing else gameData.first_player_hero_id()
	var player_data = gameData.get_hero_owner(interacting_hero)
	if !player_data:
		return 0
	return player_data.get_network_id()
	
func select_card(
		card_list: Array, 
		selection_params: Dictionary,
		parent_node,
		script : ScriptObject = null,
		run_type:int = CFInt.RunType.NORMAL,
		stored_integer: int = 0,
		card_select_scene = _CARD_SELECT_SCENE):
	
	cfc.add_ongoing_process(self)
	if parent_node == cfc.NMAP.get("board")  and (run_type != CFInt.RunType.BACKGROUND_COST_CHECK):
		cfc.game_paused = true
	var selected_cards
	var alternate_cost = null
	# This way we can override the card select scene with a custom one
	var selection = card_select_scene.instance()
	selection.init(selection_params, script, stored_integer)
	if (run_type == CFInt.RunType.BACKGROUND_COST_CHECK):
		selection.dry_run(card_list)	
	else:
		gameData.attempt_user_input_lock()
		cfc.NMAP.board.add_child_to_top_layer(selection)		
		cfc.add_modal_menu(selection) #keep a pointer to the variable for external cleanup if needed
		selection.call_deferred("initiate_selection", card_list)
		# We have to wait until the player has finished selecting their cards
		yield(selection,"confirmed")
		cfc.remove_modal_menu(selection)
		gameData.attempt_user_input_unlock()	
	if selection.is_cancelled:
		selected_cards = false
	else:
		selected_cards = selection.selected_cards
		alternate_cost = selection.alternate_cost_chosen			
	selection.queue_free()
		
	if parent_node == cfc.NMAP.get("board") and cfc.game_paused:
		cfc.game_paused = false
		
	cfc.remove_ongoing_process(self)
	if alternate_cost:
		return {"alternate_cost": alternate_cost}	
	return(selected_cards)


func is_boost_trigger_accepted(
			trigger:String,
		card_scripts,
		trigger_card,
		owner_card,
		_trigger_details):
	
	#Generally speaking I don't want to trigger
	#on facedown cards such as boost cards
	#(e.g. bug with Hawkeye, Charge, and a bunch of others)
	if trigger_card and is_instance_valid(trigger_card):
		#facedown cards won't have a type_code unless they are used on the board (e.g. facedown ultron drones)
		if !trigger_card.get_property("type_code", null):
			if !trigger in ["card_attached", "card_detached"]:
				return false
		if trigger_card.is_boost(): 
			#... but there are exceptions
			#resources are acceptable as they can be requested by the boost itself...?
			if trigger == "resource":
				return true
			#interrupt/response for events wontaining the name "boost" e.g. boost_card_revealed		
			if trigger.begins_with("interrupt"):
				if !"boost" in trigger:
					var expected_trigger_names = card_scripts.get("event_name", "")	
					var trigger_chain = ""
					if typeof(expected_trigger_names) == TYPE_STRING:
						expected_trigger_names = [expected_trigger_names]
					for expected_trigger_name in expected_trigger_names:
						trigger_chain += expected_trigger_name + "-"
					if 	!"boost" in trigger_chain:
						return false			
			else:
				if trigger_card == owner_card:
					return true
				return false			

	if owner_card and is_instance_valid(owner_card):
		#facedown cards won't have a type_code unless they are used on the board (e.g. facedown ultron drones)
		if !owner_card.get_property("type_code", null):
			if !trigger in ["card_attached", "card_detached"]:
				return false
		if owner_card.is_boost(): 
			#... but there are exceptions
			#The boost trigger is accepted
#			if trigger == "boost": 
#				if trigger_card!= owner_card:
#					return false
			#interrupt/response for events wontaining the name "boost" e.g. boost_card_revealed		
			if trigger.begins_with("interrupt"):
				if !"boost" in trigger:
					var expected_trigger_names = card_scripts.get("event_name", "")	
					var trigger_chain = ""
					if typeof(expected_trigger_names) == TYPE_STRING:
						expected_trigger_names = [expected_trigger_names]
					for expected_trigger_name in expected_trigger_names:
						trigger_chain += expected_trigger_name + "-"
					if 	!"boost" in trigger_chain:
						return false			
			else:
				#its own events, and the events it caused (Out for Blood as a
				#boost: card_defeated of the character it damaged, to repeat)
				if trigger_card!= owner_card and !owner_card.is_own_event(_trigger_details):
					return false	
	
	return true


# Additional filter for triggers,
# also see core/ScriptProperties.gd
func filter_trigger(
		trigger:String,
		card_scripts,
		trigger_card,
		owner_card,
		_trigger_details):

	#Generally speaking I don't want to trigger
	#on facedown cards such as boost cards
	#(e.g. bug with Hawkeye, Charge, and a bunch of others)
	if !is_boost_trigger_accepted(trigger, card_scripts, trigger_card,owner_card, _trigger_details):
		return {}


	#from this point this is only checks for interrupts

	#if this is not an interrupt, I let it through
	if (!trigger.begins_with("interrupt")):
		var trigger_filters = card_scripts.get("event_filters", {})
		if trigger_filters:
			return matches_filters(trigger_filters, owner_card, _trigger_details)
		return {
			"result": true,
		}
	
	#If this *is* an interrupt but I don't have an answer, I'll fail it
	
	#if this card has no scripts to handle interrupts, we fail
	if !card_scripts:
		return {}

	var event_name = _trigger_details["event_name"]
	var trigger_type = _trigger_details.get("trigger_type", "")
	
	var expected_trigger_type = card_scripts.get("event_type", "")
	if expected_trigger_type and (expected_trigger_type != trigger_type):
		return {}	
	
	var expected_trigger_names = card_scripts.get("event_name", [])
	if typeof(expected_trigger_names) == TYPE_STRING:
		expected_trigger_names = [expected_trigger_names]
	if expected_trigger_names and !(event_name in expected_trigger_names):
		return {}
	
	
	var expected_definitions = 	card_scripts.get("event_definition_contains", [])
	if typeof(expected_definitions) == TYPE_STRING:
		expected_definitions = [expected_definitions]
	var found_definition = false	
	for expected_definition in expected_definitions:
	#skip if we're expecting an interrupt but not this one
		var triggered_object = _trigger_details.get("event_object", "null")
		if !triggered_object:
			continue
		var script_def = triggered_object.script_definition	
		if WCUtils.is_string_in_variant(script_def, expected_definition):
			found_definition = true
			break	
	
	if expected_definitions and !found_definition:
		return {}
		
	var event_details = {
		"event_name":  event_name,
		"event_type": expected_trigger_type
	}	
		
	var trigger_filters = card_scripts.get("event_filters", {})
	var event_data = gameData.theStack.find_event(event_details, trigger_filters, owner_card, _trigger_details)

	if event_data:		
		return event_data 
		
	return {}



func matches_filters(_filters:Dictionary, owner_card, _trigger_details):
	var filters = _filters #.duplicate(true)


	if filters.has("_breakpoint"):
		owner_card.script_breakpoint()
		filters.erase("_breakpoint")

	var controller_hero_id = _trigger_details.get("override_hero_id", 	owner_card.get_controller_hero_id())

	var replacements = {
		"self": owner_card,
		"host": owner_card.current_host_card,
		"current_hero_target": gameData.get_identity_card(gameData.get_current_activity_hero_target())
	}
	
	for variable_name in owner_card.script_variables:
		var subjects = owner_card.script_variables[variable_name]
		if typeof(subjects) == TYPE_ARRAY:
			var subject = subjects[0]
			if typeof(subject) == TYPE_OBJECT and subject as WCCard:
				replacements[variable_name] = subject
	
	if gameData.get_villain():
		replacements["villain"] = gameData.get_villain()	
	var my_main_schemes = gameData.get_main_schemes_for(owner_card)
	if my_main_schemes:
		replacements["main_scheme"] = my_main_schemes[0]
					
	if (controller_hero_id > 0):
		#TODO historically my_hero here represents my_identity
		#need to clean this up in card scripts where appropriate
		replacements["my_hero"] = gameData.get_identity_card(controller_hero_id)
		replacements["my_identity"] = gameData.get_identity_card(controller_hero_id)
	else:
		replacements["my_hero"] = gameData.get_identity_card(gameData.get_current_activity_hero_target())
		replacements["my_identity"] = gameData.get_identity_card(gameData.get_current_activity_hero_target())

	var trigger_details = guidMaster.replace_guids_to_objects(_trigger_details)
	var event_source_hero_id = get_event_source_hero_id(trigger_details)

	var zone_replacements = [
		{"from":"_my_hero" , "to": controller_hero_id },
		{"from":"_first_player" , "to": gameData.first_player_hero_id() },
		{"from":"_active_player" , "to": gameData.get_currently_acting_identity_id() },				
#		{"from":"_previous_subject" , "to": previous_hero_id},
#		{"from":"_current_hero_target" , "to": current_hero_target},
		{"from":"_event_source_hero" , "to": event_source_hero_id},					
	]

	var zones = ["hand", "all"] +\
	 CFConst.HERO_GRID_SETUP.keys() +\
	 CFConst.ALL_TYPE_GROUPS +\
	 CFConst.PER_PLAYER_MODIFIABLE_KEYS +\
	 cfc.NMAP.board.heroes_extra_deck_names()
	for zone in zones :
		for replacement in zone_replacements:
			var from_str = replacement["from"]
			var to = replacement["to"]
			if !to:
				continue
			replacements[zone + from_str] = zone+str(to)


	filters = WCUtils.search_and_replace_multi(filters, replacements, true)

	#proxy for defender
	if filters.has("defender"):
		filters["subject"] = filters["defender"]
		
	if filters.has("subject"):
		var script = trigger_details.get("event_object")
		if !script:
			return false
		#switcheroo of the script for some particular events	
		if script.script_name in ["enemy_attack_damage", "enemy_scheme_threat", "enemy_attack", "enemy_boost_reveal", "enemy_boost_activity"]:
			script = script.owner.activity_script
			if !script:
				return false
		var subjects = script.subjects
		var subject = script.subjects[0] if subjects else null
		if !subject:
			return false		
		if subject !=  filters["subject"]:
			return false
		filters.erase("subject")
	
	if filters.has("filter_state_event_target"):
		var script = trigger_details.get("event_object")
		if !script:
			return false
		var subject = null	
		if "subjects" in script:
			var subjects = script.subjects
			subject = script.subjects[0] if subjects else null
		else:
			subject = trigger_details.get("target", null)
		if !subject:
			return false		
		var is_valid = SP.check_validity(subject, filters, "event_target", owner_card)
		if !is_valid:
			return false
		filters.erase("filter_state_event_target")
	
	if filters.has("filter_state_event_source"):
		var script = trigger_details.get("event_object")
		if !script:
			return false
		var owner = script.owner
		if !owner:
			return false		
		var is_valid = SP.check_validity(owner, filters, "event_source", owner_card)
		if !is_valid:
			return false
		filters.erase("filter_state_event_source")

	#defender: the character that took an enemy attack (enemy_attack_happened,
	#Get in Front of Me!)
	for filter_state_name in ["actual_source", "secondary_source", "attacker", "defender"]:
		if filters.has("filter_state_" + filter_state_name):
			var to_validate = trigger_details.get(filter_state_name, null)
			if !to_validate:
				return false	
			var is_valid = SP.check_validity(to_validate, filters, filter_state_name, owner_card)
			if !is_valid:
				return false
			filters.erase("filter_state_" + filter_state_name)


	for filter_key in filters.keys():
		var value = filters[filter_key]
#		var value_obj = null
		var comparator = ""
		if typeof(value) == TYPE_STRING:
			for potential_comparator in ["!=", "!", ">=", "<=", ">", "<"]:
				if value.begins_with(potential_comparator):
					comparator = potential_comparator
					value = value.substr(comparator.length())
					break
				
		var compared_to_str = trigger_details.get(filter_key, "")
		var compared_to_int = 0
		match typeof(compared_to_str):
			TYPE_STRING, TYPE_INT:
				compared_to_int = int(compared_to_str)
			TYPE_OBJECT:
				if (compared_to_str as Card):
					compared_to_str = compared_to_str.get_property("shortname", "")
#					var subjects = SP._get_subjects_simplified(value, owner_card)
#					if subjects:
#						value_obj = subjects[0]		
		
		if typeof(value) == TYPE_STRING:
			if comparator:
				match comparator:
					">=":
						value = int(value)
						if compared_to_int >= value:
							filters.erase(filter_key)
						else:
							return false
					"<=":
						value = int(value)
						if compared_to_int <= value:
							filters.erase(filter_key)
						else:
							return false				
					">":
						value = int(value)
						if compared_to_int > value:
							filters.erase(filter_key)	
						else:
							return false								
					"<":
						value = int(value)
						if compared_to_int < value:
							filters.erase(filter_key)
						else:
							return false
					"!", "!=":						
						if value.to_lower() !=  compared_to_str.to_lower():
							filters.erase(filter_key)	
						else:
							return false
			elif value.ends_with("_any_hero"):
				for i in gameData.get_team_size():
					var hero_id = i+1
					var comp_value = value.replace("_any_hero", str(hero_id))
					if compared_to_str == comp_value:
						filters.erase(filter_key)
						break									
			elif value.ends_with("_any"):
				var found = false
				for i in gameData.get_team_size():
					var hero_id = i+1
					var comp_value = value.replace("_any", str(hero_id))
					if compared_to_str == comp_value:
						filters.erase(filter_key)
						found = true
						break	
				if !found:
					var comp_value = value.replace("_any", "_villain")
					if compared_to_str == comp_value:
						filters.erase(filter_key)				

	var is_attack_filter = false
	if filters.has("tags"):
		var to_remove = []
		var tags = filters["tags"]
		
		if "attack" in tags:
			is_attack_filter = true
#			if !("!collateral_attack" in tags) and !("collateral_attack" in tags):
#				tags.append("!collateral_attack")
			
		for tag in tags:
			if tag.begins_with("!") or tag.begins_with("-"):
				var real_tag = tag.substr(1)
				if trigger_details.get("tags", []).has(real_tag):
					return false
				to_remove.append(tag)
		for tag in to_remove:
			filters["tags"].erase(tag)
		if !filters["tags"]:
			filters.erase("tags")
		
#	if (filters):
#		var _tmp = 0	
	#var script_details = task.script_definition
	var result = WCUtils.is_element1_in_element2(filters, trigger_details, ["tags"])
	if !result:
		return false
		
	return {
		"result":  true,
		"meta": {
			"is_attack_filter": is_attack_filter
		}
	}

func compare_string_properties(property_filters, card, property, comparison_type):
	var card_property
	var use_printed_property: bool = property_filters.get("use_printed_property", false)
	
	if property == "Name":
		card_property = card.canonical_name
	else:
		if use_printed_property:
			card_property = card.properties.get(property, "")
		else:
			card_property = card.get_property(property, "")
	var result =  CFUtils.compare_strings(
					str(property_filters[property]),
					str(card_property),
					comparison_type)
	if result:
		return true
		
	#fallback to secondary property, used in a handful of cards
	#that have two types (e.g. environment + scheme)
	var secondary_property = "secondary_" + property
	if use_printed_property:
		card_property = card.properties.get( secondary_property, "")
	else:
		card_property = card.get_property( secondary_property, "", true)		

	
	#if there's nothing to compare to for secondary, we fail
	if !card_property:
		return false
		
	return CFUtils.compare_strings(
					str(property_filters[property]),
					str(card_property),
					comparison_type)
		
#checks that some cards used for resource aren't also used for other subjects
#in a multi-script series
func check_validity_post_selection(card, script):
	if !is_instance_valid(card):
		return false
	var trigger = script.trigger
	if trigger == "resource":
		return true
	
	#adding an exception for "self" targeting cards, to get them some agency
	#this might be a bad design, but currently is required at least for cards with "use" keywords
	if card == script.owner:
		return true

	#a constraint only looks at the board (e.g. "play only if you control a
	#Web-Warrior card", checked before the cost is paid): a card paying for
	#the same script still counts there. Otherwise paying Spider-Ham with
	#SP//dr Suit's resource made SP//dr Suit stop being a Web-Warrior card
	#you control
	if script.script_name == "constraints":
		return true
		
	if card.is_subject_locked_as_resource(script):
		return false
	return true

static func static_pre_task_prime(script_definition, owner, script = null, prev_subjects:= []):
	var previous_hero = prev_subjects[0] if prev_subjects else null
	#previous_subjects can sometimes contain ints (for ask_integer) instead of cards
	if typeof(previous_hero) == TYPE_INT:
		previous_hero = 0
		
	var previous_hero_id = 0
	if previous_hero:
		previous_hero_id = previous_hero.get_controller_hero_id()

	var controller_hero_id = owner.get_controller_hero_id()
	
	#the target of the ongoing activation (a defender of another player
	#becomes it, set_current_attack_target), else the player the villain
	#phase is activating against
	var current_hero_target = gameData.get_current_activity_hero_target()

	var event_source_hero_id = gameData.get_current_local_hero_id()
	if script:
		var trigger_details = script.trigger_details
		event_source_hero_id = get_event_source_hero_id(trigger_details)
		var override_hero_id = script_override_hero_id(trigger_details)
		if override_hero_id:
			controller_hero_id = override_hero_id
	
	var replacements = {}
			
	var _replacements = [
		{"from":"_my_hero" , "to": controller_hero_id },
		{"from":"_first_player" , "to": gameData.first_player_hero_id() },
		{"from":"_active_player" , "to": gameData.get_currently_acting_identity_id() },		
		{"from":"_previous_subject" , "to": previous_hero_id},
		{"from":"_current_hero_target" , "to": current_hero_target},
		{"from":"_event_source_hero" , "to": event_source_hero_id},					
	]

	if script:
		var more_replacements = script.get_property("zone_name_replacement", {})
		for replacement in more_replacements:
			var key = replacement
			var value = script.retrieve_integer_subproperty(key, more_replacements, 0)
			_replacements.append ({"from" : "_" + key, "to": value})

	var zones = ["", "hand", "all"] +\
	 CFConst.HERO_GRID_SETUP.keys() +\
	 CFConst.ALL_TYPE_GROUPS +\
	 CFConst.PER_PLAYER_MODIFIABLE_KEYS +\
	 cfc.NMAP.board.heroes_extra_deck_names()
	for zone in zones :
		for replacement in _replacements:
			var from_str = replacement["from"]
			var to = replacement["to"]
			if !to:
				to = current_hero_target
			replacements[zone + from_str] = zone+str(to)
	script_definition = WCUtils.search_and_replace_multi(script_definition, replacements, true)	
	

	return script_definition

static func get_event_source_hero_id(trigger_details):
	var event_source_hero_id = gameData.get_current_local_hero_id()
	
	var source = null
	if trigger_details.has("event_object"):
		var event_object = trigger_details.get("event_object")		
		if event_object and "trigger_details" in event_object and event_object.trigger_details.has("source"):
			source = event_object.trigger_details.get("source", null)
	elif trigger_details.get("trigger_identity_id", 0):
		#this one is set e.g. in gameData.start_play_sequence()
		#used for example in mutants genesis "Zeal for the Cause"
		event_source_hero_id = trigger_details.get("trigger_identity_id", 0)
	elif trigger_details.has("triggered_by_card"):
		#this one is set e.g. in gameData.start_play_sequence()
		#used for example in mutants genesis "Zeal for the Cause"
		source = trigger_details["triggered_by_card"]
		
	if source:	
		if guidMaster.is_guid(source):
			source = guidMaster.get_object_by_guid(source)
		if (is_instance_valid(source)) and (typeof(source) == TYPE_OBJECT) and (source as WCCard):
			var hero_id = source.get_controller_hero_id()
			if hero_id > 0:
				event_source_hero_id = hero_id		
		
	return event_source_hero_id

func parse_additional_script_replacements(script):
	var wip_definitions :Dictionary = script.script_definition#.duplicate(true)
	for key in wip_definitions:
		# We have to go through all the state filters
		# Because they have variable names
		if SP.FILTER_STATE in key:
			var state_filters_array : Array =  wip_definitions[key]
			for state_filters in state_filters_array:
				for filter in state_filters:
					# This branch checks for replacements for
					# filter_properties
					# We have to go to each dictionary for filter_properties
					# filters and check all values if they contain a
					# relevant keyword
					if SP.FILTER_PROPERTIES in filter:
						var property_filters = state_filters[filter]
						for property in property_filters:
							var str_pty = str(property_filters[property])
							if str_pty.begins_with("[villain_"):
								var actual_property = str_pty.replace("[villain_", "").replace("]","")
								var villain = gameData.get_villain()
								if villain:
									var actual_str_pty = villain.get_property(actual_property, "")
									property_filters[property] = actual_str_pty
							elif str_pty.begins_with("[nemesis_set_"):
								var hero_target = str_pty.replace("[nemesis_set_", "").replace("]","")
								var heroes = cfc.ov_utils.get_subjects(script, hero_target)
								if heroes:
									var hero = heroes[0]
									var nemesis_set = WCUtils.get_nemesis_set_name(hero.canonical_id)
									property_filters[property] = nemesis_set
