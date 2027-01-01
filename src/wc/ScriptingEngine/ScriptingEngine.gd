# warning-ignore-all:UNUSED_ARGUMENT
# warning-ignore-all:RETURN_VALUE_DISCARDED

class_name WCScriptingEngine
extends ScriptingEngine

#Decision slot of this run (step 3 of the Deterministic Stack Sync design,
#see GlobalScriptStack). At most one per run: the waiting client stops at the
#first task that needs a choice, so the deciding client must not reserve more.
var decision_slot := -1
var decision_checksum := ""
var decision_slots_allowed := false

#called by a task on the deciding client, right before it shows a target or
#a selection: waits while an earlier decision of this client is deferred
func wait_for_earlier_decisions():
	if !decision_slots_allowed or decision_slot < 1:
		return null
	var wait = gameData.theStack.wait_for_earlier_deferred_decisions(decision_slot)
	if wait is GDScriptFunctionState and wait.is_valid():
		yield(wait, "completed")
	return true

#called by a task right before it asks for a target or a selection
func reserve_decision_slot(task_run_type: int, origin := "", authorized = null) -> void:
	if !decision_slots_allowed or decision_slot > 0:
		return
	if not task_run_type in [CFInt.RunType.COST_CHECK, CFInt.RunType.PRIME_ONLY]:
		return
	decision_slot = gameData.theStack.reserve_decision_slot(decision_checksum, origin, authorized)



# Just calls the parent class.
func _init(state_scripts: Array,
		owner,
		_trigger_object: Node,
		_trigger_details: Dictionary).(state_scripts,
		owner,
		_trigger_object,
		_trigger_details) -> void:
	pass

#If a player triggers a labeled ability while their identity
#has one or more status cards that cancel any of the
#labeled ability types, the entire ability (except for its
#costs) is canceled.
#» That identity is not considered to have attacked,
#defended, or thwarted.
#» Each status card on the player’s identity that
#cancels any of the labeled ability’s types is removed
#when that ability is canceled. For example, an
#ability labeled “(attack/thwart)” would remove both
#a confused status and a stunned status from the 
#identity of the player who triggered the ability
func _pre_execution_run():
	if !run_type in [CFInt.RunType.NORMAL, CFInt.RunType.ELSE]:
		var _error = 1
		return
		
	var has_attack = []
	var has_thwart = []
	for script in scripts_queue:
		if script.is_cost and !(script.script_name in ["constraints"]):
			continue
		if run_type == CFInt.RunType.ELSE and not script.is_else:
			continue
		if run_type == CFInt.RunType.NORMAL and script.is_else:
			continue
		if script.script_name == "attack" or script.has_tag("attack") or script.has_tag("attack_ability"):
			var attack_owner = get_actual_action_source_from_script(script)
			has_attack.append(attack_owner)
		if script.script_name == "thwart" or script.has_tag("thwart") or script.has_tag("thwart_ability"):
			var thwart_owner = get_actual_action_source_from_script(script)
			has_thwart.append(thwart_owner)
	
	var fail_all = {}
	
	if has_attack:
		var attack_owner = has_attack[0]
		if (attack_owner.is_stunned()):
			attack_owner.hint("Stunned!", Color8(50,200,50))
			attack_owner.remove_stun()
			fail_all["attack"] = true

	if has_thwart:
		var thwart_owner = has_thwart[0]
		if (thwart_owner.is_confused()):
			thwart_owner.remove_confused()
			thwart_owner.hint("Confused!", Color8(240,110,255))
			fail_all["thwart"] = true
	
	if fail_all:
		var count_attacks = 0
		var count_thwarts = 0
		for script in scripts_queue:
			if script.is_cost:
				continue
			if run_type == CFInt.RunType.ELSE and not script.is_else:
				continue
			if run_type == CFInt.RunType.NORMAL and script.is_else:
				continue
			if script.script_name in ["play_card"]:
				continue
			#we stop the stun if there is a second attack, and let it proceed
			if fail_all.get("attack", false):
				if script.script_name == "attack" and not script.has_tag("collateral_attack"):
					count_attacks += 1
					if count_attacks == 2:
						break
			#we stop the confused if there is a second thwart, and let it proceed
			if fail_all.get("thwart", false):
				if script.script_name == "thwart" and not script.has_tag("collateral_thwart"):
					count_thwarts += 1
					if count_thwarts == 2:
						break
			script.is_skipped = true		

func _execute_before_instructions(script: ScriptTask):
	if !is_instance_valid(script):
		return
	var before_instructions = script.script_definition.get("_before_execute", [])
	for inst in before_instructions:
		match inst:
			"reset_all_previous_counter":
				self.all_subjects_so_far = []

#Scripting functions 

func pay_as_resource(script: ScriptTask) -> int:
	var retcode: int = CFConst.ReturnCode.CHANGED
	if (costs_dry_run()): #Shouldn't be allowed as a cost?
		return retcode

	var resources_paid := []
#	if !script.subjects:
#		var _tmp = 1
	var context = {
			"context_name": "pay_as_resource",
			"original_script": script,
			"stack_event": null
	}
	var context_uid = gameData.theStack.open_context(context)
	script.script_definition["context_uid"] = context_uid
	for subject in script.subjects:
		var resource = subject.pay_as_resource(script)
		resources_paid.append({"source": subject, "resource" : resource})
	
	#todo compute actual expected cost a bit better
	var expected_cost:ManaCost = ManaCost.new()
	expected_cost.init_from_expression(script.get_property("selection_count", 0))
	script.owner.set_last_paid_with(resources_paid, expected_cost)
	
	for card in cfc.NMAP.board.get_all_cards(true):
		card.refresh_special_mana_resource_cache()
	
	
	return retcode		

#empty ability, used for filtering and script failure
# see KEY_FAIL_COST_ON_SKIP
func nop(script: ScriptTask) -> int:
	return CFConst.ReturnCode.CHANGED

const _hint_counter = [0]
const _hint_colors = [
	Color8(50,50,255),
	Color8(255,50,50),
	Color8(255,200,200),		
	Color8(255,255,50),
	Color8(255,255,255),
]
func say(script: ScriptTask) -> int:
	var retcode: int = CFConst.ReturnCode.CHANGED

	
	var text = script.get_property("text", "")
	if !text:
		return  CFConst.ReturnCode.FAILED


	if (costs_dry_run()): #Shouldn't be allowed as a cost?
		return retcode
	
	var color = script.get_property("color", _hint_colors[_hint_counter[0]])

	var sound = script.get_property("sound","")	
	
	var subjects = [script.owner]
	if script.subjects:
		subjects = script.subjects

	
	for subject in subjects:
		subject.hint(text, color)
	
	if sound:
		cfc.play_sfx(sound)	
	
	_hint_counter[0] += 1
	if _hint_counter[0] >= 	_hint_colors.size():
		_hint_counter[0] = 0
	return retcode

#Abilities that add energy	
func add_resource(script: ScriptTask) -> int:
	var retcode: int = CFConst.ReturnCode.CHANGED
	if (costs_dry_run()): #Shouldn't be allowed as a cost?
		return retcode

	var counter_name: String = script.get_property("resource_name")
	#TODO the scripting engine has better ways to handle alterations, etc... need to mimic that? See mod_counter		
	var modification: int  = script.retrieve_integer_property("amount")
	# var set_to_mod: bool = script.get_property(SP.KEY_SET_TO_MOD)
	var is_cost_reduction: bool  = script.get_property("is_cost_reduction", false)

	if run_type == CFInt.RunType.PRECOMPUTE:
		var pre_result:ManaCost = ManaCost.new()
		pre_result.add_resource(counter_name, modification)
		pre_result.is_cost_reduction = is_cost_reduction
		script.process_result = pre_result	
		return retcode
	
	return retcode	

static func _compute_move_zones(subject, script):
	var script_definition = script.script_definition.duplicate()
	var override_properties = script.get_property("set_properties", {})	
	
	if !script.get_property("grid_name"):
		var type_code = override_properties.get("type_code", subject.get_property("type_code"))
		script_definition["grid_name"] = CFConst.TYPECODE_TO_GRID.get(type_code, "villain_misc")


	#Replace all occurrences of un_numberd "discard", etc... with the actual id
	#This ensures we use e.g. the correct discard pile, etc...
	var owner_hero_id = script.trigger_details.get("override_controller_id")
	if !owner_hero_id and script.get_property("target_identity"):
		var target_identity = _find_target_identity(script)
		target_identity = target_identity[0] if target_identity else null
		owner_hero_id = target_identity.get_controller_hero_id() if target_identity else 0				
	if !owner_hero_id:
		owner_hero_id = script.trigger_details.get("override_hero_id")	
	if !owner_hero_id and subject:
		owner_hero_id = subject.get_controller_hero_id()
	if !owner_hero_id:
		owner_hero_id = script.owner.get_owner_hero_id()
	if !owner_hero_id:
		owner_hero_id = gameData.get_villain_current_hero_target()
	
	var replacements = {}	
	for zone in CFConst.HERO_GRID_SETUP:
		replacements[zone] = zone+str(owner_hero_id)
		
	return WCUtils.search_and_replace_multi(script_definition, replacements, true)

#override for parent
func move_card_to_board(script: ScriptTask) -> int:

	#unique rule, max 1 per player, etc...
	#A card put into play facedown (an Ultron drone) has no title: these rules
	#don't apply to it (Board's counts already skip facedown cards). Without
	#this, Ultron's Imperative put a single Drone into play when one of the
	#top 2 cards was e.g. a Helicarrier while one was already in play
	var is_facedown_move = "facedown" in script.get_property(SP.KEY_TAGS, [])
	var to_remove = []
	for card in script.subjects:
		#var type_code = card.get_property("type_code")
		#Villain cards are a notable exception, they get into play no matter what
		if card.is_card_type("villain"):
			continue
		if is_facedown_move:
			continue
		if card.cannot_enter_play():
			to_remove.append(card)
			continue
		if cfc.NMAP.board.unique_card_in_play(card):
			to_remove.append(card)
		
		#If attempt to move card to board, that has "max 1 per player"	
		if card.get_property("max 1 per player", 0, true):
			var finalized_script_definition =  _compute_move_zones(card, script)
			var grid_name = finalized_script_definition.get("grid_name", "")
			if grid_name:
				var hero_id = gameData.get_grid_controller_hero_id(grid_name)
				if hero_id:
					var existing = cfc.NMAP.board.count_card_per_player_in_play(card, hero_id)
					if existing: 
						to_remove.append(card)
						
	for card in to_remove:
		script.subjects.erase(card)

	if !script.subjects:
		return CFConst.ReturnCode.FAILED

	if (costs_dry_run()): 
		return .move_card_to_board(script)

	#TODO might be better to be able to duplicate scriptTasks ?
	#var modified_script:ScriptTask = script.duplicate

	var backup:Dictionary = script.script_definition.duplicate()
	var subjects = script.subjects.duplicate()
	
	var result = CFConst.ReturnCode.FAILED

	for card in subjects:
	
		script.script_definition = backup.duplicate()

		var subject = card
		script.set_subjects(subject)

		script.script_definition = _compute_move_zones(subject, script)	

		#a card in play can interrupt or respond to a minion engaging
		#(Target Spotter): the engagement becomes its own stack event,
		#which moves the card when it resolves (engage_minion)
		if !script.script_definition.get("_engage_now", false):
			var engage_grid = script.script_definition.get("grid_name", "")
			if gameData.engage_minion_needs_stack(card, engage_grid):
				gameData.add_engage_minion_to_stack(card, engage_grid, script.owner, script.get_property(SP.KEY_TAGS, []))
				result = CFConst.ReturnCode.CHANGED
				continue

		if card.is_boost():
			card.set_is_boost(false)
			card._clear_attachment_status()
			script.script_definition[SP.KEY_TAGS] = ["force_emit_card_moved_signal"] +  script.get_property(SP.KEY_TAGS)
		elif card.is_inactive_attachment():
			#a card tucked under another one, put into play (a facedown Captive
			#ally under Rescue Captives): it leaves its host and is turned
			#faceup (a move from the board to the board doesn't do it)
			card.set_is_inactive_attachment(false)
			card._clear_attachment_status()
			if !card.is_faceup and !("facedown" in script.get_property(SP.KEY_TAGS, [])):
				card.set_is_faceup(true)
			script.script_definition[SP.KEY_TAGS] = ["force_emit_card_moved_signal"] +  script.get_property(SP.KEY_TAGS)

		var set_properties =  script.get_property("set_properties", {})	
		if card.is_card_type("villain"):
			cfc.NMAP.board.load_villain(card.canonical_id)
			result = CFConst.ReturnCode.CHANGED
		else:
			if set_properties:
				#if setting properties, we'll emit the "card moved to board" signal *after* setting the properties
				script.script_definition[SP.KEY_TAGS].append("disable_move_signals")
			result = .move_card_to_board(script)
			
			if set_properties:
				var tags: Array = ["emit_signal"] + script.get_property(SP.KEY_TAGS)
				script.script_definition[SP.KEY_TAGS] = tags
				modify_properties(script)
				scripting_bus.emit_signal_on_stack("card_moved_to_board",card,card.last_move_result)

	
	script.set_subjects(subjects)
	script.script_definition = backup
	return result

#a minion engaging a player, as its own stack event (see
#GameData.add_engage_minion_to_stack): the move itself
func engage_minion(script: ScriptTask) -> int:
	if !script.subjects:
		return CFConst.ReturnCode.FAILED
	if (costs_dry_run()):
		return CFConst.ReturnCode.CHANGED
	script.script_definition["_engage_now"] = true
	return move_card_to_board(script)

func engage_player(script: ScriptTask) -> int:
	script.script_definition["tags"] = add_tags_to_tags(script.get_property("tags", []), ["force_detach"])
	return move_card_to_board(script)
		

func init_properties(script: ScriptTask) -> int:

	if !script.subjects:
		return CFConst.ReturnCode.FAILED

	if (costs_dry_run()): 
		return CFConst.ReturnCode.CHANGED

	var retcode = CFConst.ReturnCode.CHANGED
	for card in script.subjects:
		var properties = script.get_property(SP.KEY_MODIFY_PROPERTIES)
		for property in properties:
			var value = properties[property]
			if typeof(value) == TYPE_DICTIONARY and value.has("precompute"):
				value = script.retrieve_integer_subproperty("precompute", properties[property], 0)	
			var ret_once = card.modify_property(
					property,
					value,
					costs_dry_run(),
					["Init"])
			if ret_once == CFConst.ReturnCode.FAILED:
				retcode = ret_once
			elif ret_once == CFConst.ReturnCode.CHANGED\
					and retcode != CFConst.ReturnCode.FAILED:
				# We only need one of the properties requested to be
				# modified before we consider that we changed something.
				# But only if any of the other modifications hasn't failed
				retcode = ret_once
	return(retcode)

func shuffle_container(script) -> int:
	var dest_container_array = script.get_property(SP.KEY_DEST_CONTAINER, "")
	if typeof(dest_container_array) == TYPE_STRING:
		dest_container_array = [dest_container_array]
		
	var result = CFConst.ReturnCode.FAILED
	for dest_container_str in dest_container_array:
		dest_container_str = dest_container_str.to_lower()
		var dest_container: CardContainer = cfc.get_container(dest_container_str)
		if dest_container:
			result = CFConst.ReturnCode.CHANGED

			#in cost tests we only care that at least one container is valid
			if (costs_dry_run()): 
				return result		
	
			var animate = script.get_property("animate", true)	
			dest_container.shuffle_cards(animate, false) #"true, false": force shuffling before the animation, to ensure cards are actually shuffled

	return result


func shuffle_card_into_owner_deck(script:ScriptTask) -> int:
	var containers_to_shuffle = {}
	if !script.subjects:
		return CFConst.ReturnCode.FAILED
		
	var backup_subjects = script.subjects.duplicate(true)
	for subject in backup_subjects:
		script.set_subjects([subject])
		var dest_container_name = "deck"
		var owner_hero_id = subject.get_owner_hero_id()
		if owner_hero_id:
			dest_container_name += str(owner_hero_id)
		else:
			dest_container_name += "_villain"
		script.script_definition["dest_container"] = dest_container_name
		var _result = move_card_to_container(script)
		containers_to_shuffle[dest_container_name] = true
	
	for container_name in containers_to_shuffle:
		script.script_definition["dest_container"] = container_name
		shuffle_container(script)

	
	return CFConst.ReturnCode.CHANGED
	
#Choose "count" (default 1) set-aside modular encounter sets at random and
#shuffle them into the encounter deck (The Hood, MojoMania). A modular set is set aside
#when its cards are in "set_aside" (scenario option modular_set_aside)
func shuffle_set_aside_modular(script:ScriptTask) -> int:
	var set_aside = cfc.get_container("set_aside")
	var deck = cfc.get_container("deck_villain")
	if !set_aside or !deck:
		return CFConst.ReturnCode.FAILED

	#modular sets in the set aside pile, in the order their cards are found
	var set_codes = []
	var cards_per_set = {}
	for card in set_aside.get_all_cards():
		var set_code = str(card.get_property("card_set_code", "")).to_lower()
		if !cfc.modular_encounters.has(set_code):
			continue
		if !cards_per_set.has(set_code):
			cards_per_set[set_code] = []
			set_codes.append(set_code)
		cards_per_set[set_code].append(card)

	if !set_codes:
		return CFConst.ReturnCode.FAILED

	if costs_dry_run():
		return CFConst.ReturnCode.CHANGED

	var count = int(script.get_property("count", 1))
	#"reveal_trait": the chosen set's card(s) with that trait are revealed
	#instead (MojoMania, Wheel of Genres: "reveal its SHOW environment")
	var reveal_trait = str(script.get_property("reveal_trait", "")).to_lower()
	#"dest_index": "top": the cards go on top of the encounter deck,
	#shuffled among themselves (Wheel of Genres)
	var on_top = str(script.get_property(SP.KEY_DEST_INDEX, "")) == "top"
	var moved = 0
	var to_reveal = []
	for _i in range(min(count, set_codes.size())):
		#game rng: the same set on every client
		var index = cfc.game_rng.randi_range(0, set_codes.size() - 1)
		for card in cards_per_set[set_codes[index]]:
			if reveal_trait and card.get_property("trait_" + reveal_trait, 0):
				to_reveal.append(card)
				continue
			card.move_to(deck)
			moved += 1
		set_codes.remove(index)

	if on_top:
		deck.shuffle_top_cards(moved)
	else:
		deck.shuffle_cards(script.get_property("animate", true), false)
	if to_reveal:
		var hero_id = _reveal_hero_id(script)
		for card in to_reveal:
			gameData.deal_one_encounter_to(hero_id, true, card)
	return CFConst.ReturnCode.CHANGED

#"into_top": N shuffles the cards into the top N cards of the container
#only (Double-Cross): they're put on top, then the top N + their number
#are shuffled
func shuffle_card_into_container(script:ScriptTask) -> int:
	var into_top = script.retrieve_integer_property("into_top") if script.script_definition.has("into_top") else 0
	if into_top > 0:
		script.script_definition[SP.KEY_DEST_INDEX] = -1
	var moved_count = script.subjects.size()
	var result = move_card_to_container(script)
	if into_top > 0:
		if !costs_dry_run():
			var dest_container = cfc.get_container(str(script.get_property(SP.KEY_DEST_CONTAINER, "")).to_lower())
			if dest_container:
				dest_container.shuffle_top_cards(into_top + moved_count)
		return result
	shuffle_container(script)

	
	return result
	
#override for parent
func move_card_to_container(script: ScriptTask) -> int:
	#TODO might be better to be able to duplicate scriptTasks ?
	#var modified_script:ScriptTask = script.duplicate
	var backup:Dictionary = script.script_definition.duplicate()
	
	var owner = script.owner
	var owner_hero_id = owner.get_owner_hero_id()
	var controller_hero_id = owner.get_controller_hero_id()
	
	var previous_hero = script.prev_subjects[0] if script.prev_subjects else null
	var previous_hero_id = 0
	if previous_hero and typeof(previous_hero) == TYPE_OBJECT:
		previous_hero_id = previous_hero.get_controller_hero_id()
	
	#the target of the ongoing activation (a defender of another player
	#becomes it), else the player the villain phase is activating against
	var enemy_target_hero_id = gameData.get_current_activity_hero_target()
	var _replacements = [
		{"from":"" , "to": owner_hero_id },
		{"from":"_my_hero" , "to": controller_hero_id },
		{"from":"_first_player" , "to": gameData.first_player_hero_id() },
		{"from":"_active_player" , "to": gameData.get_currently_acting_identity_id() },		
		{"from":"_previous_subject" , "to": previous_hero_id},
		{"from":"_current_hero_target" , "to": enemy_target_hero_id},			
	]

	var more_replacements = script.get_property("zone_name_replacement", {})
	for replacement in more_replacements:
		var key = replacement
		var value = script.retrieve_integer_subproperty(key, more_replacements, 0)
		_replacements.append ({"from" : "_" + key, "to": value})


	var replacements = {}

	var zones = ["hand"] + CFConst.HERO_GRID_SETUP.keys() + cfc.NMAP.board.heroes_extra_deck_names()
	for zone in zones :
		for replacement in _replacements:
			var from_str = replacement["from"]
			var to = replacement["to"]
			if !to:
				to = enemy_target_hero_id
			replacements[zone + from_str] = zone+str(to)
			
	script.script_definition = WCUtils.search_and_replace_multi(script.script_definition, replacements, true)	
	
	if !costs_dry_run():
		for subject in script.subjects:
			if subject.is_card_type("villain"):
				cfc.NMAP.board.remove_villain(subject)
	
	var result = .move_card_to_container(script)
	script.script_definition = backup
	return result

func return_card_to_owner_hand(script: ScriptTask) -> int:
	if !script.subjects:
		return CFConst.ReturnCode.FAILED
		
	if costs_dry_run():
		return CFConst.ReturnCode.CHANGED
	
	var all_subjects = script.subjects.duplicate()	
	for subject in all_subjects:
		var owner_id = subject.get_owner_hero_id()
		if owner_id:
			script.script_definition["dest_container"] = "hand" + str(owner_id)
			script.subjects = [subject]
			move_card_to_container(script)
	
	
	script.subjects = all_subjects
	return CFConst.ReturnCode.CHANGED

func return_card_to_owner_board(script: ScriptTask) -> int:
	if !script.subjects:
		return CFConst.ReturnCode.FAILED
		
	if costs_dry_run():
		return CFConst.ReturnCode.CHANGED
	
	var all_subjects = script.subjects.duplicate()	
	for subject in all_subjects:
		var owner_id = subject.get_owner_hero_id()
		if owner_id:
			script.script_definition["override_controller_id"] = owner_id
			script.subjects = [subject]
			move_card_to_board(script)
	
	
	script.subjects = all_subjects
	return CFConst.ReturnCode.CHANGED
	
func draw_cards (script: ScriptTask) -> int:
	var retcode: int = CFConst.ReturnCode.CHANGED

	var amount = script.retrieve_integer_property("amount")

	var to_hand_size = script.get_property("to_hand_size", false)
	
	
	if !amount and !to_hand_size:
		return CFConst.ReturnCode.FAILED
	
	var allow_retry = script.get_property("allow_retry", true)
	
	if (costs_dry_run()): #Shouldn't be allowed as a cost?
		return retcode			



	
	var subjects = [script.owner]	
	if script.subjects:
		subjects = script.subjects
	else:
		#the player of the current pass of a for_each_player rule: an
		#encounter card's "each player draws 1 card" (The Champion) has no
		#hero controller
		var override_hero_id = cfc.ov_utils.script_override_hero_id(script.trigger_details)
		if override_hero_id:
			subjects = [gameData.get_identity_card(override_hero_id)]

	for subject in subjects:
		var controller_id = subject.get_controller_hero_id()

		if controller_id <= 0:
			cfc.LOG("{ScriptingEngine}{error}, attempt to draw cards for villain")
			cfc.LOG_DICT(script.serialize_to_json())
			continue

		var hand:Hand = cfc.NMAP["hand" + str(controller_id)]
		var deck = cfc.NMAP["deck" + str(controller_id)]
		var discard = cfc.NMAP["discard" + str(controller_id)]


		var remaining_to_draw = amount
		
		if to_hand_size:
			var my_hero_card = subject.get_controller_hero_card()	
			var hand_size = my_hero_card.get_max_hand_size()		
			var current_cards = hand.get_all_cards()
			var current_count = 0
			for hand_card in current_cards:
				current_count += hand_card.get_property("count_for_hand_size", 1)
			
			remaining_to_draw = hand_size - current_count		
		
		while remaining_to_draw:
			var card = hand.draw_card(deck)
			if card:
				remaining_to_draw -= 1
				if to_hand_size:
					#we do a recompute every step of the way, to accomodate for cards such as
					#Connection to the Worldmind
					var my_hero_card = subject.get_controller_hero_card()	
					var hand_size = my_hero_card.get_max_hand_size()		
					var current_cards = hand.get_all_cards()
					var current_count = 0
					for hand_card in current_cards:
						current_count += hand_card.get_property("count_for_hand_size", 1)
					
					remaining_to_draw = hand_size - current_count					
			elif allow_retry:
				if (discard.get_card_count() or deck.get_card_count()):
					#draw failed while the deck was reshuffling,
					#we attempt another draw
					var definition = {
						"name": "draw_cards",
						"amount": remaining_to_draw,
						"allow_retry": false, #to avoid infinite loops
					}
					var task = SimplifiedStackScript.new(definition, subject)
					gameData.theStack.add_script(task)
					return retcode
				return CFConst.ReturnCode.FAILED
			else:
				return CFConst.ReturnCode.FAILED				
	return retcode
	
func draw_to_hand_size (script: ScriptTask) -> int:
	var retcode: int = CFConst.ReturnCode.CHANGED

	if (costs_dry_run()): #Shouldn't be allowed as a cost?
		return retcode	
	
	script.script_definition["to_hand_size"] = true
	return draw_cards(script)

#A card being played is not in play, nor in the pile it is played from
#(rules: "If playing a card, the player places that card faceup on the table
#in front of them. (This card is not in play.)"). Once its cost is paid, it
#waits in the being_played pile (shared by all players, the card keeps its
#controller) until play_card puts it where it goes. Without this, Spiritual Meditation played from the top of Magik's deck
#drew itself, and its "card_played" then came from the hand (Magik's once per
#phase was not used up).
#A card played from somewhere else than a pile or the hand (a tucked card) stays
#where it is
func start_playing_card(script: ScriptTask) -> int:
	var retcode: int = CFConst.ReturnCode.CHANGED
	if !script.subjects:
		return CFConst.ReturnCode.FAILED
	if (costs_dry_run()):
		return retcode
	var card = script.subjects[0]
	if typeof(card) != TYPE_OBJECT or !is_instance_valid(card):
		return CFConst.ReturnCode.FAILED
	var parentHost = card.get_parent()
	if !parentHost or !(parentHost.is_in_group("piles") or parentHost.is_in_group("hands")):
		return retcode
	var pile = cfc.NMAP.get("being_played", null)
	if !pile or pile == parentHost:
		return retcode
	card.played_from = parentHost.name.to_lower()
	card.played_from_controller = cfc.NMAP.board.get_controller_from_pile_name(card.played_from)
	card.move_to(pile, -1, null, ["Scripted"])
	return retcode

#play card and move it either to a pile or a container
#sends the signal "card played" to the scripting engine
func play_card(script: ScriptTask) -> int:
	var retcode: int = CFConst.ReturnCode.CHANGED


	if !script.subjects:
		return CFConst.ReturnCode.FAILED

	var card_to_play = script.subjects[0]
	

	if card_to_play.get_property("cannot_play", 0, true):
		return CFConst.ReturnCode.FAILED

	if (costs_dry_run()): #Shouldn't be allowed as a cost?
		return retcode	

	var type_code:String = card_to_play.get_property("type_code", "")
	var grid_name = CFConst.TYPECODE_TO_GRID.get(type_code, "")
	#an ally played at the mission (Age of Apocalypse)
	if script.get_property("to_mission", false):
		grid_name = "mission_allies"
	var dest_container = CFConst.TYPECODE_TO_PILE.get(type_code, "")
	
	var from = ""
	var from_controller = 0
	var parentHost = card_to_play.get_parent()
	if parentHost:
		from = parentHost.name.to_lower()
		from_controller = cfc.NMAP.board.get_controller_from_pile_name(from)
		#waiting in the being_played pile (start_playing_card): it was played
		#from the pile it was in before
		if from.begins_with("being_played") and card_to_play.played_from:
			from = card_to_play.played_from
			from_controller = card_to_play.played_from_controller
	card_to_play.played_from = ""
	card_to_play.played_from_controller = 0
#		for i in CFConst.MAX_TEAM_SIZE:
#			var hero_id = i+1
#			if (from.ends_with(str(hero_id))):
#				from = from.trim_suffix(str(hero_id))
#				break
		
		
	#the player who plays it: responses to "card_played" can run after its
	#controller changed (Echo's Watch and Learn makes an event she tucks
	#hers), "after you play an event" checks this one (SP.FILTER_SAME_CONTROLLER)
	var played_by_hero_id = card_to_play.get_controller_hero_id()
	var definition:Dictionary =  script.script_definition
	if dest_container:
		definition.name="move_card_to_container"
		definition["dest_container"] = dest_container
		retcode = move_card_to_container(script)	
	else:
		definition.name="move_card_to_board"
		definition["grid_name"] = grid_name
		retcode =  move_card_to_board(script)
	
	var signal_details = {
		"from": from,
		"from_controller": from_controller,
		"played_by_hero_id": played_by_hero_id,
		"tags": script.get_property(SP.KEY_TAGS)
	}		
	scripting_bus.emit_signal_on_stack("card_played", card_to_play, signal_details)		
	scripting_bus.emit_signal_on_stack(type_code + "_played", card_to_play, signal_details)
	return retcode	

func force_play_card(script: ScriptTask) -> int:
	var retcode: int = CFConst.ReturnCode.CHANGED
	
	if !script.subjects:
		return CFConst.ReturnCode.FAILED

	if (costs_dry_run()): #Shouldn't be allowed as a cost?
		return retcode		

	var my_hero_id = script.owner.get_controller_hero_id()
	
	for subject in script.subjects:
		
		var fetched_script = subject.retrieve_script_by_path("manual/hand")
		if !fetched_script:
			retcode = CFConst.ReturnCode.FAILED
			continue
			
		match typeof(fetched_script):
			TYPE_ARRAY:
				fetched_script = _pre_process_script_list(fetched_script, script)
			TYPE_DICTIONARY:
				var new_list = {}
				for key in fetched_script:
					new_list[key] = _pre_process_script_list(fetched_script[key], script)
				fetched_script = new_list
			_:
				retcode = CFConst.ReturnCode.FAILED
				continue			
		
		var subscript = {
			"manual_override": {
				"all": fetched_script
			}
		}
		var subscript_id = subject.add_extra_script( subscript, my_hero_id)
		#removed when this card is played, not when any card is: if it can't be
		#paid for, the override would otherwise stay on it (in the deck, for
		#Shuri's Inventor) until another card is played
		var removal_condition = {
			"event": "card_played",
			"event_filters": {"trigger": "self"}
		}
		gameData.theGameObserver.add_script_removal_effect(script, subject, subscript_id, removal_condition)
		subject.attempt_to_play()			
		
	return retcode


static func add_tags_to_tags(existing_tags, additional_tags):
	var result = []
	match typeof (existing_tags):
		TYPE_ARRAY:
			result = existing_tags + additional_tags
		#there's a special case for tags where a dictionary is accepted for if/the/else simple case	
		TYPE_DICTIONARY:
			result = existing_tags.duplicate(true)
			for key in ["then", "else"]:
				if existing_tags.has(key):
					result[key] = existing_tags.get(key) + additional_tags
		_:
			var _error = 1	
	return result

static func _pre_process_script_list(script_list:Array, script):
	var result = []
	var ignore_resource_cost = script.get_property("ignore_resource_cost", false)
	var additional_scripts = script.get_property("additional_scripts", [])
	var additional_tags = script.get_property("additional_tags", [])

	for entry in script_list:
		if ignore_resource_cost:
			if entry.get("name", "") == "pay_regular_cost":
				continue
		if additional_tags:
			var existing_tags = entry.get("tags", [])
			entry["tags"] = add_tags_to_tags(existing_tags, additional_tags)
		result.append(entry)
	result += additional_scripts
	return result
	
func is_part_of_attack_ability():
	for script in scripts_queue:
		if script.script_name == "attack" or script.has_tag("attack"):
			return true			
	return false

func attack(script: ScriptTask) -> int:
	var retcode: int = CFConst.ReturnCode.CHANGED
	
	if !script.subjects:
		return CFConst.ReturnCode.FAILED

	var owner = get_actual_action_source_from_script(script)
	
	if owner.get_property("cannot_attack", 0, true):
		return CFConst.ReturnCode.FAILED 	
	
	if (costs_dry_run()):
		return retcode	

	if (owner.is_stunned()):
		owner.hint("Stunned!", Color8(50,200,50))
		owner.remove_stun()
		return CFConst.ReturnCode.FAILED
		


	var new_script = duplicate_script(script)
	new_script.script_name = "attack_started"
	new_script.script_definition["name"] = new_script.script_name
	new_script.script_definition["attacker"] = owner
	#
	# Hacks
	#
	# Below are a few things we do to massage the new script
	# I'm not always sure they make sense but they've been necessary to
	# get some tests to pass
	
	# at least One by One needs us to stop transmitting tags endlesly
	# see test_1p_winter_soldier_cybernetic_arm.json
	new_script.trigger_details.erase("tags")
	#in some cases we precompute the damage because some cards
	#rely on the amount being calculated based on some conditions
	#of the board *before* the next event resolves.
	#for example Hawkeye's Sonic Arrow which checks if enemy is confused 
	if new_script.script_definition.has("amount"):
		var needs_precompute = false
		var def = new_script.script_definition["amount"]
		if typeof(def) == TYPE_DICTIONARY:
			if WCUtils.is_string_in_variant(def, "previous"):
				needs_precompute = true
		
		if needs_precompute:		
			new_script.script_definition["amount"] = script.retrieve_integer_property("amount")	
			for value in ["plus_amount", "multiplier_amount"]:
				new_script.script_definition.erase(value)

	var predicted_damage = 0 
	if new_script.script_definition.has("amount"):
		predicted_damage = new_script.retrieve_integer_property("amount")
	else:
		predicted_damage = owner.get_property("attack", 0)			
	
	#
	# END Hacks
	#		
			

	#boost cards of a player character: its attack starts after them
	if script.has_tag("basic power") and !script.has_tag("collateral_attack") \
			and _add_player_boost_events(owner, new_script, "attack"):
		new_script.script_definition["predicted_damage"] = predicted_damage
		return retcode

	#context creation for multiple damage attacks
	var context_uid = 0
	if !script.has_tag("collateral_attack"):
		context_uid = gameData.theStack.add_context_and_script("attack", new_script)
	else:
		var task_event = SimplifiedStackScript.new(new_script)
		gameData.theStack.add_script(task_event)		
		context_uid = gameData.theStack.get_context_event_uid("attack")
			
	gameData.theStack.add_context_details(context_uid, {
		"attacker": owner, 
		"amount": predicted_damage,  
	})
	script.script_definition["context_uid"] = context_uid
	new_script.script_definition["context_uid"] = context_uid	
	
	return retcode			

func attack_started(script) -> int:	
	var retcode: int = CFConst.ReturnCode.CHANGED
	
	if !script.subjects:
		return CFConst.ReturnCode.FAILED

	var owner = get_actual_action_source_from_script(script)

	if (costs_dry_run()):
		return retcode

	#the attacker left play, or was dealt lethal damage, before its attack
	#resolved (an interrupt to the attack: Speed Demon attacks first): the
	#attack doesn't happen
	if _attacker_is_gone(owner):
		return CFConst.ReturnCode.FAILED

	var damage = 0
	if script.script_definition.has("amount"):
		damage = script.retrieve_integer_property("amount")
	else:
		damage = owner.get_property("attack", 0)		
	#boost cards revealed for a basic power (player_boost_activity)
	damage += _player_boost_total(script)
	
	_discard_player_boost_cards(owner, script)
	var script_modifications = {
		"additional_tags" : ["attack", "Scripted"],
	}
	_add_pre_receive_damage_on_stack (damage, script, script_modifications)	
	
	#emit signals if this was e.g. an attack that bypassed guards
	#bypass_guard_happened
	for subject in script.subjects:
		var guard_check = SP.attack_guarded_status(subject, owner, script.owner )
		var is_guarded = guard_check.get("is_guarded", false)
		if is_guarded:
			is_guarded.hint("Guard!", Color8(200, 5, 50))
			subject.hint("Guarded!", Color8(200, 5, 50))
		else:
			var signals = guard_check.get("signals", [])
			if signals:
				subject.hint("Bypassed!", Color8(50, 200, 50))

			for my_signal in signals:
				var details_target = my_signal["details"].get("target", null)
				if details_target:
					details_target.hint("Bypassed!", Color8(50, 200, 50))
				scripting_bus.emit_signal_on_stack(my_signal["name"], my_signal["card"], my_signal["details"])
				

	return retcode	

#a character attacking no longer able to: out of play, or dying (its death
#not processed yet)
static func _attacker_is_gone(attacker) -> bool:
	if !is_instance_valid(attacker):
		return true
	if !attacker.is_character():
		return false
	if !attacker.is_onboard():
		return true
	return attacker.is_lethal()

func character_died(script: ScriptTask) -> int:
	var retcode: int = CFConst.ReturnCode.CHANGED
	if (costs_dry_run()): #Shouldn't be allowed as a cost?
		return retcode
	
	for card in script.subjects:
		var type = card.get_property("type_code", "")
		if type:			
			scripting_bus.emit_signal_on_stack(type + "_died", card, script.trigger_details)			
		if type in ["minion", "villain", "leader"]: #TODO more generic way to handle this?			
			scripting_bus.emit_signal_on_stack("enemy_died", card, script.trigger_details)			

		card.post_death_move()
	
	return retcode


func save_variable(script:ScriptTask) -> int:
	var retcode = CFConst.ReturnCode.CHANGED

	var var_name = script.script_definition.get("var_name", "")
	if !var_name:
		return CFConst.ReturnCode.FAILED

	var value = script.script_definition.get("value", null)
	if value == null:
		return CFConst.ReturnCode.FAILED

	var var_type = script.script_definition.get("var_type", "")
	if !var_type in ["subject", "int", "str"]:
		if typeof(value) == TYPE_INT:
			var_type = "int"
		else:
			return CFConst.ReturnCode.FAILED




	if costs_dry_run():
		return retcode
	
	var subjects = [script.owner]
	if script.subjects:
		subjects = script.subjects

	var result = null 
	var mode =  script.script_definition.get("mode", "replace")
	match var_type:
		"subject":
			match typeof(value):
				TYPE_STRING:
					value = {"subject" : value}
				TYPE_DICTIONARY: 
					#two cases for dictionary: complex subject retrieval (thunderbolt backup),
					#or function call (magneto's armor)
					if !value.has("subject"):
						value = {"subject" : value}
			result = script._local_find_subjects(0, CFInt.RunType.NORMAL,value )
			if !result:
				return CFConst.ReturnCode.FAILED
		"int":
			result = script.retrieve_integer_property("value", 0)
		"str":
			result = str(value)
		_:
			return CFConst.ReturnCode.FAILED

	match mode:
		"add":
			#each subject adds to its own value: the variable can be saved
			#on another card than the owner (Energy Transfer saves the
			#touched character on Rogue). The owner's value was used before,
			#which is the same when no subject is given
			var empty_value = []
			match var_type:
				"int":
					empty_value = 0
				"str":
					empty_value = ""
			for subject in subjects:
				var subject_value = subject.script_variables.get(var_name, null)
				if subject_value == null:
					subject_value = empty_value
				subject.script_variables[var_name] = subject_value + result
		_: #default is replace
			for subject in subjects:
				subject.script_variables[var_name] = result
	#alterants can read a variable (Rogue's traits): cached properties
	#must be computed again.
	#Not for a resource precompute (Organizational Support's
	#"force_run_at_prime" my_precompute_subjects): the variable only feeds that
	#computation, and the flush made every card check its costs again, which
	#precomputed Organizational Support's resources again, which flushed
	#again... every frame, as long as it sat in hand
	if run_type != CFInt.RunType.PRECOMPUTE:
		cfc.flush_cache()
	return retcode


#
# Campaign mode (gameData.campaign, see CampaignState)
#

#the player index (CampaignState) of a campaign task: the controller of the
#card that runs it
static func _campaign_player_index(script: ScriptTask) -> int:
	if !script.owner or !is_instance_valid(script.owner):
		return 0
	var hero_id = script.owner.get_controller_hero_id()
	if hero_id < 1:
		hero_id = script.owner.get_owner_hero_id()
	return int(max(hero_id, 1)) - 1

#writes the campaign log ("remove it from the campaign log"). During a game
#the change waits in the scenario option "campaign_pending" (saved with the
#game): it is made if the game is won (CampaignSteps.game_ended), forgotten
#if it is lost (the scenario is played again as it was):
#  "key": a log entry, or "campaign_cards" (the cards the campaign added to
#      the deck of the card's controller)
#  "op": "set", "add", "remove", "increment" (CampaignState.apply)
#  "value": a value, or "self" (this card's id)
#Does nothing outside a campaign game
func campaign_log(script: ScriptTask) -> int:
	var retcode = CFConst.ReturnCode.CHANGED
	if costs_dry_run():
		return retcode
	var state = gameData.campaign
	if !state or !gameData.scenario.get_scenario_option("campaign"):
		return retcode
	var value = script.get_property("value", null)
	if typeof(value) == TYPE_STRING and value == "self":
		value = script.owner.canonical_id
	elif typeof(value) == TYPE_DICTIONARY:
		value = script.retrieve_integer_property("value", 0)
	var change = {
		"op": script.get_property("op", "set"),
		"key": script.get_property("key", ""),
		"value": value,
		"player": _campaign_player_index(script),
	}
	var pending = gameData.scenario.get_scenario_option("campaign_pending")
	if typeof(pending) != TYPE_ARRAY:
		pending = []
	pending.append(change)
	gameData.scenario.set_scenario_option("campaign_pending", pending)
	return retcode

#puts the cards of a campaign log entry ("cards" type) into a container,
#e.g. the Experimental attachments shuffled into the encounter deck at
#setup: "key", "dest_container" (shuffle it with a shuffle_container task).
#Or the cards the campaign adds to the scenario: "cards": [ids or names]
#(The Galaxy's Most Wanted: Badoon Headhunter, the campaign side schemes,
#set aside to be revealed)
#"except_key": the cards of another log entry are left out (Agents of
#S.H.I.E.L.D.: the S.H.I.E.L.D. envelope minus the evidence gained)
func campaign_load_cards(script: ScriptTask) -> int:
	var retcode = CFConst.ReturnCode.CHANGED
	if costs_dry_run():
		return retcode
	var state = gameData.campaign
	if !state or !gameData.scenario.get_scenario_option("campaign"):
		return retcode
	var cards = script.get_property("cards", [])
	if !cards:
		cards = state.get_value(script.get_property("key", ""))
	if typeof(cards) != TYPE_ARRAY or !cards:
		return retcode
	var excepted = state.get_value(script.get_property("except_key", ""))
	if typeof(excepted) == TYPE_ARRAY:
		var left = []
		for card_id in cards:
			if !(card_id in excepted):
				left.append(card_id)
		cards = left
	var dest = script.get_property(SP.KEY_DEST_CONTAINER, "")
	if !dest or !cfc.NMAP.has(dest):
		return CFConst.ReturnCode.FAILED
	#the cards belong to the pile's owner (a player's deck: Shawarma, The Mad
	#Titan's Shadow), unless "owner_hero_id" says otherwise
	var card_data = []
	for card_id in cards:
		var one_card = {"card": str(card_id)}
		if script.get_property("owner_hero_id", null) != null:
			one_card["owner_hero_id"] = int(script.get_property("owner_hero_id", 0))
		card_data.append(one_card)
	cfc.NMAP.board.load_cards_to_pile(card_data, dest)
	return retcode

#reveals an encounter card at campaign setup (the first player's), with
#additional threat (Pincer Maneuver, The Galaxy's Most Wanted: 3 minus the
#evasion counters recorded). Other campaign cards are set aside before the
#game ("campaign_set_aside", ScenarioDeckData) and revealed with
#deal_encounter
# - "card_name": a card of that name in "src_container" (pile names,
#   default the encounter deck and its discard pile)
# - "extra_threat": threat placed on it when it enters play, after its own
#   ("multiplier_extra_threat": "count_players": per player)
func campaign_reveal(script: ScriptTask) -> int:
	var retcode = CFConst.ReturnCode.CHANGED
	if costs_dry_run():
		return retcode
	if !gameData.campaign or !gameData.scenario.get_scenario_option("campaign"):
		return retcode
	var cards = []
	var card_name = str(script.get_property("card_name", ""))
	if card_name:
		var containers = script.get_property(SP.KEY_SRC_CONTAINER, ["deck_villain", "discard_villain"])
		if typeof(containers) == TYPE_STRING:
			containers = [containers]
		var card_id = cfc.get_corrected_card_id(card_name)
		for container in containers:
			if cards or !cfc.NMAP.has(container):
				continue
			for card in cfc.NMAP[container].get_all_cards():
				if card.canonical_id == card_id or card.canonical_name == card_name:
					cards.append(card)
					break
	if !cards:
		return CFConst.ReturnCode.FAILED
	#"multiplier_extra_threat": "count_players" for a threat per player
	#(retrieve_integer_property)
	var extra_threat = script.retrieve_integer_property("extra_threat") if script.script_definition.has("extra_threat") else 0
	for card in cards:
		if extra_threat > 0:
			card.set_meta("campaign_extra_threat", extra_threat)
		gameData.deal_one_encounter_to(gameData.first_player_hero_id(), true, card)
	return retcode

#each player whose campaign log flag "key" is set is dealt an encounter card
#(The Rise of Red Skull, expert: each player engaged with an enemy at the
#end of Zola)
func campaign_deal_encounter(script: ScriptTask) -> int:
	var retcode = CFConst.ReturnCode.CHANGED
	if costs_dry_run():
		return retcode
	var state = gameData.campaign
	if !state or !gameData.scenario.get_scenario_option("campaign"):
		return retcode
	var key = script.get_property("key", "")
	for i in gameData.get_team_size():
		if state.get_int_value(key, i):
			gameData.deal_one_encounter_to(i + 1, false)
	return retcode

func forget_variable(script:ScriptTask) -> int:
	var retcode = CFConst.ReturnCode.CHANGED

	var var_name = script.script_definition.get("var_name", "")
	if !var_name:
		return CFConst.ReturnCode.FAILED

	if costs_dry_run():
		return retcode
	

	#flush only if there was something to forget
	if script.owner.script_variables.erase(var_name):
		cfc.flush_cache()
	return retcode

func deal_damage(script:ScriptTask) -> int:
	var retcode = CFConst.ReturnCode.FAILED

	#I've had issues where computing the damage afterwards leads to inconsistency
	#calculating it now
	var base_amount = script.retrieve_integer_property("amount")

	if costs_dry_run():
		if !script.subjects:
			return CFConst.ReturnCode.FAILED
		if !base_amount:
			return CFConst.ReturnCode.FAILED
		return CFConst.ReturnCode.CHANGED
	#we split the damage into multiple "receive_damage" events, one per subject


	
	#consolidate subjects. If the same subject is chosen multiple times, we'll multipy the damage
	# e.g. Spider man gets 3*1 damage = 3 damage
	var consolidated_subjects:= {}
	var backup_subjects = script.subjects.duplicate()
	#TODO BUG sometimes subjects contains a null card?
	for card in script.subjects:
		if !consolidated_subjects.has(card):
			consolidated_subjects[card] = 0
		consolidated_subjects[card] += 1
	
	for card in consolidated_subjects.keys():
		var multiplier = consolidated_subjects[card]
		var amount = base_amount * multiplier
		
		#it's ok to modify directly script here because 
		# _add_receive_damage_on_stack creates a copy
		script.set_subjects(card)
	
		_add_pre_receive_damage_on_stack(amount, script)
		retcode = CFConst.ReturnCode.CHANGED
#	return receive_damage(script)
	script.set_subjects(backup_subjects)
	return retcode

func scheme_base_threat(script:ScriptTask) -> int:
	var scheme = script.owner
	var tags = script.get_property("tags", [])
	var base_threat = scheme.get_property("base_threat", 0)
	#per_hero_as_one (Embody Pathos: "treating each [per_hero] on it as 1"):
	#base_threat was multiplied by the number of players at setup
	var per_hero_multiplier = gameData.get_team_size()
	if scheme.get_property("per_hero_as_one", 0, true):
		if !scheme.get_property("base_threat_fixed", true) and per_hero_multiplier:
			base_threat = base_threat / per_hero_multiplier
		per_hero_multiplier = 1
	
	#TODO in theory hinder is not always "per hero" but in practice it is always the case
	#for schemes as of 2026/08
	var hinder = scheme.get_property("hinder", 0) * per_hero_multiplier
	#threat a campaign adds when it reveals the scheme (campaign_reveal)
	if scheme.has_meta("campaign_extra_threat") and !costs_dry_run():
		hinder += int(scheme.get_meta("campaign_extra_threat"))
		scheme.remove_meta("campaign_extra_threat")
	
	var retcode = scheme.tokens.mod_token("threat", base_threat + hinder, false,costs_dry_run(), tags)
	return retcode


func return_attachments_to(script: ScriptTask) -> int:
	var retcode: int = CFConst.ReturnCode.CHANGED

	var host = script.owner
	
	if script.subjects:
		host = script.subjects[0]
	
	if !host.attachments:
		return 	CFConst.ReturnCode.FAILED
	

	var tags = script.get_property("tags", [])
	var destination_name = script.get_property("dest_container")
	var destination_prefix = destination_name
	if destination_prefix:
		destination_prefix = get_zone_basename(destination_prefix)
	else:
		destination_prefix = "discard"	
	
	if (costs_dry_run()): #Shouldn't be allowed as a cost?
		return retcode
	

	var to_move = []
	for card in host.attachments:
		if "facedown" in tags:
			if card.is_faceup:
				continue
		to_move.append(card)
		
	for card in to_move:
		host.remove_attachment(card)
		card.current_host_card = null
		var destination = destination_name
		if script.get_property("return_to", "") == "owner":	
			destination = destination_prefix	
			var card_owner = card.get_owner_hero_id()
			if card_owner < 0:
				card_owner = 1 #TODO hack to avoid crashes
			#TODO bit of a hack here
			#unfortunately my code already added a suffix number priori to this, so I have to be sneaky :(
#			var zones = ["hand"] + CFConst.HERO_GRID_SETUP.keys()
#			for zone in zones:
#				if zone in destination:
#					destination = zone
#					break
			if !card_owner:
				destination += "_villain"
			else:
				destination += str(card_owner)

		var pile_or_grid = cfc.pile_or_grid(destination)
		match pile_or_grid:
			"pile":
				card.move_to(cfc.NMAP[destination])
			_:
				card.move_to(cfc.NMAP.board, -1, destination)		


	return retcode	
	
func return_attachments_to_owner(script: ScriptTask) -> int:
	script.script_definition["return_to"] = "owner"
	return return_attachments_to(script)	

func return_to_owner_hand(script:ScriptTask) -> int:
	var retcode: int = CFConst.ReturnCode.CHANGED
	
	if !script.subjects:
		return CFConst.ReturnCode.FAILED
	
	if (costs_dry_run()): #Shouldn't be allowed as a cost?
		return retcode
		
	for card in script.subjects:		
		var destination = "hand"	
		var card_owner = card.get_owner_hero_id()
		if card_owner < 0:
			card_owner = 1 #TODO hack to avoid crashes

		if !card_owner:
			destination = "discard_villain"
		else:
			destination += str(card_owner)

		card.move_to(cfc.NMAP[destination])

	return retcode	

func card_dies(script:ScriptTask) -> int:
	var retcode: int = CFConst.ReturnCode.FAILED
	if (costs_dry_run()): #Shouldn't be allowed as a cost?
		return retcode
		
	for card in script.subjects:		
		card.die(script)
		retcode = CFConst.ReturnCode.CHANGED

	return retcode

#shortcut just in case these two concepts end up being different somehow
func defeat_card(script:ScriptTask) -> int:
	return card_dies(script)

static func calculate_damage(script: ScriptTask) -> int:
	if script.script_name != "receive_damage":
		return 0
		
	if !script.subjects:
		return 0

	#damages don't always come from an attacker, but it's easier to compute it here
	#var attacker = get_actual_action_source_from_script(script)
		
	var base_amount = script.retrieve_integer_property("amount")
	
	#consolidate subjects. If the same subject is chosen multiple times, we'll multipy the damage
	# e.g. Spider man gets 3*1 damage = 3 damage
	var consolidated_subjects:= {}
	for card in script.subjects:
		if !consolidated_subjects.has(card):
			consolidated_subjects[card] = 0
		consolidated_subjects[card] += 1
	
	#this is a for loop but in reality we return at the first iteration
	for card in consolidated_subjects.keys():
		var multiplier = consolidated_subjects[card]
		var amount = base_amount * multiplier
		
		if !amount:
			return 0
		
		if card.get_property("invincible", 0):
			return 0

		var tough = card.tokens.get_token_count("tough")
		if (amount and script.has_tag("piercing") or script.has_tag("ignore_tough")):
			tough = 0
		if tough: 
			return 0
			
		return amount
		
	return 0	
		

func get_context_increase(context_name, event_names):
	if typeof(event_names) == TYPE_STRING:
		event_names = [event_names]
	var context_increase_amount = 0
	for event_name in event_names:
		var context_data = gameData.theStack.get_context_details(context_name, "increases_" + event_name)
		if context_data:
			for inc in context_data:
				context_increase_amount+= inc
	return context_increase_amount

func pre_receive_damage(script: ScriptTask) -> int:
	var retcode: int = CFConst.ReturnCode.CHANGED

	if !script.subjects:
		return CFConst.ReturnCode.FAILED
	
	if (costs_dry_run()): #Shouldn't be allowed as a cost?
		return retcode
	

	#damages don't always come from an attacker, but it's easier to compute it here
	#var attacker = get_actual_action_source_from_script(script)
		 
	var base_amount = script.retrieve_integer_property("amount")
	
	#consolidate subjects. If the same subject is chosen multiple times, we'll multipy the damage
	# e.g. Spider man gets 3*1 damage = 3 damage
	var consolidated_subjects:= {}
	#TODO BUG sometimes subjects contains a null card?
	for card in script.subjects:
		if !consolidated_subjects.has(card):
			consolidated_subjects[card] = 0
		consolidated_subjects[card] += 1
	
	var subject_counter = 0
	var tags = script.get_property(SP.KEY_TAGS)

	#damages don't always come from an attacker, but it's easier to compute it here
	var attacker = get_actual_action_source_from_script(script)
	#fallback if null
	if !attacker:
		attacker = script.owner

	#Hack for directed force
	var has_attack_keyword = false
	var overkill = attacker.get_property("overkill", 0, true) or (script.retrieve_integer_property("overkill"))	or ("overkill" in tags)			
	if script.has_tag("piercing") or script.has_tag("ranged") or overkill:
		has_attack_keyword = true	

	var context_increase = 0
	if "attack" in tags:
		var context_uid = script.get_property("context_uid", 0)
		if context_uid:
			gameData.theStack.add_context_details(context_uid, {"script_history": [script]})				
			context_increase = get_context_increase(context_uid, ["attack_started", "pre_receive_damage"])
			var _tmp =1
			
	for card in consolidated_subjects.keys():
		subject_counter +=1
		var multiplier = consolidated_subjects[card]
		var amount = base_amount * multiplier
		
		amount += context_increase
		
		var increase = script.retrieve_integer_property("increase_amount", 0)	
		if increase:
			amount += increase
		
		#some "increases" can be negative
		if amount < 0:
			amount = 0

		#an interrupt prevented all the damage (prevent "amount": "all",
		#Bulletproof Belle): increases included, and the tough status is
		#kept, as no damage would be dealt
		if script.get_property("amount_all_prevented", false):
			amount = 0

		if card.get_property("invincible", 0):
			continue

		if (amount and script.has_tag("piercing")):
			var tough = card.tokens.get_token_count("tough")

			if tough:
				if card.get_property("cannot_be_pierced", 0, true):
					card.hint("Immune!", Color8(255,50,50))
				else:
					card.tokens.mod_token("tough", 0, true)	
					card.hint("Piercing!", Color8(255,50,50))
		
		var tough = card.tokens.get_token_count("tough")		
		if script.has_tag("ignore_tough"):
			tough = 0

		if (amount and tough):
			card.tokens.mod_token("tough", -1)
			card.hint("Tough!", Color8(50,50,255))
			amount = 0
		var script_modifications = {
			"subjects": [card],
			"additional_tags" : []
		}
	
 
		if has_attack_keyword:
			script_modifications["additional_tags"].append("has_attack_keyword")
			
		#for an attack on multiple enemies, we do the consequential damage only for the first one
		if "attack" in tags and subject_counter > 1:
			script_modifications["additional_tags"].append("skip_consequential_damage")
		_add_receive_damage_on_stack (amount, script, script_modifications)
	
	return retcode		

func receive_damage(script: ScriptTask) -> int:
	var retcode: int = CFConst.ReturnCode.CHANGED

	if !script.subjects:
		return CFConst.ReturnCode.FAILED
	
	if (costs_dry_run()): #Shouldn't be allowed as a cost?
		return retcode
	

	#damages don't always come from an attacker, but it's easier to compute it here
	var attacker = get_actual_action_source_from_script(script)
	#fallback if null
	if !attacker:
		attacker = script.owner
		
	var tags: Array = script.get_property(SP.KEY_TAGS) 
	var amount = script.retrieve_integer_property("amount")

	var context_increase = 0
	if "attack" in tags:
		var context_uid = script.get_property("context_uid", 0)
		if context_uid:	
			gameData.theStack.add_context_details(context_uid, {"script_history": [script]})				
			context_increase = get_context_increase(context_uid, "receive_damage")

	
	#consolidate subjects. If the same subject is chosen multiple times, we'll multipy the damage
	# e.g. Spider man gets 3*1 damage = 3 damage
	var consolidated_subjects:= {}
	#TODO BUG sometimes subjects contains a null card?
	for card in script.subjects:
		if !consolidated_subjects.has(card):
			consolidated_subjects[card] = 0
		consolidated_subjects[card] += 1
	
	for card in consolidated_subjects.keys():
		amount += context_increase

		#some "increases" can be negative	
		if amount < 0:
			amount = 0			
		
		var damage_happened = 0
		#indirect damage in attack, we replace all damages with an indirect damage command
		if amount and ("attack" in tags) and (!"indirect_damage" in tags) and (attacker.get_property("attack_indirect_damage", 0, true) or ("attack_indirect_damage" in tags)):
			var indirect_damage_script_definition = \
				indirect_damage_script_definition(amount, card.get_controller_hero_id())
			indirect_damage_script_definition["tags"] = indirect_damage_script_definition.get("tags", []) + tags
			var state_scripts_dict = {
				"state_scripts": [
					indirect_damage_script_definition
				],
				"action_name": "indirect_damage"
			}
			var new_action = {
				"state_scripts_dict": state_scripts_dict
			}

			attacker.execute_scripts(attacker, "__damage_replacement__", new_action)
			#TODO the return here implies that this replacement to indirect damage will only
			#ever work if there's only one target. I'm not sure how future proof this is
			return retcode	
			#continue

			
		var remaining_damage:int =  card.get_remaining_damage()
		
		var excess_damage = int(max(amount - remaining_damage, 0))	

		if excess_damage:
			var excess_damage_boost = attacker.get_property("excess_damage_boost", 0, true)
			amount+= excess_damage_boost
			excess_damage += excess_damage_boost
			
		retcode = card.tokens.mod_token("damage",
				amount,false,costs_dry_run(), tags)	
		if amount:
			var hint_str = str(amount)
			if "overkill_splash" in tags and !"attack" in tags:
				hint_str = "Overkill " + str(amount)
			card.hint(hint_str, Color8(255,50,50))
			damage_happened = amount
			if amount == 1:
				gameData.play_sfx("small_damage*")	
			elif amount > 6:
				gameData.play_sfx("massive_damage*")					
			elif amount > 3:
				gameData.play_sfx("large_damage*")
			else:
				gameData.play_sfx("damage*")	
			
			if ("stun_if_damage" in tags):
				card.set_stunned()
			if ("confuse_if_damage" in tags):
				card.set_confused()				
			if ("exhaust_if_damage" in tags):
				card.exhaustme()
			if ("run_post_damage_script" in tags):
				script.owner.execute_scripts(script.owner, "post_damage_script", {})
			
			for i in 2:
				var count_str = str(i+1)
				var tag = count_str + "_threat_on_main_scheme_if_damage"		
				if (tag in tags):
					var task = ScriptTask.new(script.owner, {"name": "add_threat", "amount": count_str}, card, {})
					task.set_subjects(gameData.get_main_schemes_for(script.owner))
					var stackEvent = SimplifiedStackScript.new(task)
					gameData.theStack.add_script(stackEvent)
			
			var if_damage: Dictionary = script.get_property("if_damage", {})
			if if_damage:
				var post_damage_trigger = if_damage["trigger"]
				var params = if_damage.get("func_params", {})
				params = WCUtils.search_and_replace(params, "damage", amount, true)
				var trigger_details = {}
				if params:
					trigger_details["additional_script_definition"] = params
				script.owner.execute_scripts(script.owner, post_damage_trigger, trigger_details)
		
		if !damage_happened:
			var if_no_damage = script.get_property("if_no_damage", {})
			if if_no_damage:
				var backup = script.script_definition.get("nested_tasks", [])
				script.script_definition["nested_tasks"] = if_no_damage
				nested_script(script)
				script.script_definition["nested_tasks"] = backup

		#check for death
		var lethal = false
		if damage_happened:
			lethal = card.check_death(script)
		if lethal:
			tags.append("lethal")
		if ("attack" in tags):
			var context_uid = script.get_property("context_uid", 0)
			if context_uid:
				var context_details = {
					"attacks": [
						{
							"attacker": attacker,
							"secondary_source": script.script_definition.get("secondary_source", ""),
							"actual_source": script.script_definition.get("actual_source", ""),
							"target": card,
							"damage": damage_happened,
							"lethal": lethal,
							"tags": tags,
						}
					]
				}
				gameData.theStack.add_context_details(context_uid, context_details)			
			#overkill attack
			#TODO this only handles ally/hero attack for now,
			#enemy overkill is handled in another part of the code
			#Note that this only happens for attacks		
			if damage_happened and excess_damage:
				var overkill = attacker.get_property("overkill", 0, true) or (script.retrieve_integer_property("overkill"))	or ("overkill" in tags)
				if overkill:
					var defender = script.subjects[0]
					var defender_type = defender.get_property("type_code")
					if defender_type in ["minion", "ally"]:
						var overkill_subjects = []
						match defender_type:
							"minion":	
								var villain = gameData.get_villain()
								overkill_subjects = [villain] if villain else []
							"ally":
								var hero = defender.get_controller_hero_card()
								overkill_subjects = [hero] if hero else []
						if overkill_subjects:
							var script_modifications = {
								"tags" : ["Scripted", "overkill_splash"], #notably, overkill isn't an attack
								"subjects": overkill_subjects
							}
							_add_pre_receive_damage_on_stack (excess_damage, script, script_modifications)
			

		if damage_happened:			
			var signal_details = {
				"attacker": attacker,
				"damage_script_owner_card": script.owner, 
				"target": card,
				"damage": damage_happened,
				"amount": damage_happened,
				"excess_damage": excess_damage,
				"tags": tags,
			}
			scripting_bus.emit_signal_on_stack("card_damaged", card, signal_details)

		#enemy attacks do not use the context window (TODO can we migrate to it?), 
		#so we have to call attack_finished here
		if ("enemy_attack" in tags):
			#the attack was undefended when its damage was dealt, then a
			#character became its defender (Backflip, set_defender): its tags
			#were copied into this damage script before that
			if ("undefended" in tags) and is_instance_valid(attacker) and attacker.activity_script \
					and !attacker.activity_script.has_tag("undefended"):
				tags.erase("undefended")
			#the attack's value before the defense (Redirection Mastery:
			#"exactly defend", the attack equals the defender's DEF)
			var total_attack = null
			if is_instance_valid(attacker) and attacker.activity_script:
				total_attack = attacker.activity_script.get_property("attack_details", {}).get("total_attack", null)
			var details = {
				"attacks": [
					{
						"attacker": attacker,
						"target": card,
						"damage": damage_happened,
						"tags": tags,
						"lethal": lethal,						
						"total_attack": total_attack,
					}
				],
				"script_history": [
					script
				]
			}
			attack_finished(details)

	return retcode

func thwart_finished( details)-> int:
	var thwarts = details.get("thwarts", [])
	var scripts = details.get("script_history", [])
	if !scripts:
		var _error = 1
		return CFConst.ReturnCode.FAILED
	var script = scripts[scripts.size()-1]
	
	if !thwarts:
		var _error = 1
		return CFConst.ReturnCode.FAILED
		
	var aggregated_thwarts = {}
	for thwart in thwarts:
		var thwarter = thwart["actual_source"]
		if !aggregated_thwarts.has(thwarter):
			aggregated_thwarts[thwarter] = {}
		var thwarter_data = aggregated_thwarts[thwarter]
		var target = thwart["target"]
		if !thwarter_data.has(target):
			thwarter_data[target] = {
				"amount": 0,
				"amount_removed": 0,
				"tags": []
			}
		var target_data = thwarter_data[target]
		for key in ["actual_source", "secondary_source"]:
			target_data[key] = thwart[key]			
		target_data["amount"] += thwart["amount"]
		target_data["amount_removed"] += thwart["amount_removed"]		
		target_data["tags"] = WCUtils.merge_array(target_data["tags"],thwart["tags"])
		
	for thwarter in aggregated_thwarts:
		for target in aggregated_thwarts[thwarter]:
			var thwart_details = aggregated_thwarts[thwarter][target]
	
			var signal_details = {
				"source": thwarter ,				
				"target" : target,
			}
			for key in ["amount", "amount_removed", "actual_source", "secondary_source"]:
				signal_details[key] = thwart_details[key]

			if (script.has_tag("basic power")):
				scripting_bus.emit_signal_on_stack("basic_thwart_happened",  thwarter ,  signal_details)			
			if script.has_tag("thwart"):			
				consequential_damage(script)
				scripting_bus.emit_signal_on_stack("thwart_happened", thwarter ,  signal_details)
	
	return CFConst.ReturnCode.CHANGED
	
func attack_finished( details)-> int:
	var attacks = details.get("attacks", [])
	var scripts = details.get("script_history", [])
	if !scripts:
		var _error = 1
		return CFConst.ReturnCode.FAILED
	var script = scripts[scripts.size()-1]
	
	#note: a legit use case of "attack_finished"
	#with no attacks in the details is when replacement effects happened
	#e.g. Bell Tower (Venom scenario) which replaces attack event with mod_tokens
	#we still want to get through this for consequential damage
		
	var aggregated_attacks = {}
	for attack in attacks:
		var attacker = attack["attacker"]
		if !aggregated_attacks.has(attacker):
			aggregated_attacks[attacker] = {}
		var attacker_data = aggregated_attacks[attacker]
		var target = attack["target"]
		if !attacker_data.has(target):
			attacker_data[target] = {
				"damage": 0,
				"tags": []
			}
		var target_data = attacker_data[target]
		for key in ["actual_source", "secondary_source"]:
			target_data[key] = attack.get(key, "")				
		if attack.get("total_attack", null) != null:
			target_data["total_attack"] = attack["total_attack"]
		target_data["damage"] += attack["damage"]
		target_data["lethal"] = attack.get("lethal", false)
		target_data["tags"] = WCUtils.merge_array(target_data["tags"], attack["tags"])
		
	for attacker in aggregated_attacks:
		for target in aggregated_attacks[attacker]:
			var attack_details = aggregated_attacks[attacker][target]
			var tags = attack_details["tags"]
			var lethal = attack_details["lethal"]
			var signal_details = {
				"attacker": attacker,
				"target": target,
				"damage": attack_details["damage"],
				"lethal": lethal,
				"tags": tags,
			}
			
			for key in ["actual_source", "secondary_source"]:
				signal_details[key] = attack_details[key]
			if attack_details.has("total_attack"):
				signal_details["total_attack"] = attack_details["total_attack"]
			
			scripting_bus.emit_signal_on_stack("attack_happened",  attacker,  signal_details)			
				
			if ("basic power" in tags):
				scripting_bus.emit_signal_on_stack("basic_attack_happened",  attacker,  signal_details)				

			if !("undefended" in tags):
				scripting_bus.emit_signal_on_stack("defense_happened", target,  signal_details)
			if ("basic_defense" in tags):
				scripting_bus.emit_signal_on_stack("basic_defense_happened",  target,  signal_details)				

			
			if ("attack" in tags) and target.is_onboard() and !lethal:
				#retaliate against an attack only if I didn't die
				#TODO "is_onboard() check not enough it seems ? Why ?
				var retaliate = target.get_property("retaliate", 0, true)
				if retaliate:
					if script.has_tag("ranged") and !attacker.get_property("cannot_ranged", 0, true):
						attacker.hint("Ranged!", Color8(50,50,255))
					else:
						target.hint("Retaliate!", Color8(255,50,50))
						var script_modifications = {
							"tags" : ["retaliate", "Scripted"],
							"subjects": [attacker],
							"owner": target,
						}
						_add_pre_receive_damage_on_stack(retaliate, null, script_modifications)
					
	consequential_damage(script)
	return CFConst.ReturnCode.CHANGED

#called when the context window of a specific action gets closed
#e.g. this is closed when all events related to an attack are done,
#to allow calling the "attack happened" event			
func context_closed(_script: ScriptTask) -> int:
	var retcode: int = CFConst.ReturnCode.CHANGED
	
	if (costs_dry_run()): 
		return retcode
			
	var context_name = _script.get_property("context_name", "")
	var details = _script.get_property("context_details", "")
	match context_name:
		"attack":
			return attack_finished(details)		
		"thwart":
			return thwart_finished(details)			
		_:
			#unsupported
			pass
	return retcode		

func _receive_threat(script: ScriptTask) -> int:
	var retcode: int = CFConst.ReturnCode.CHANGED
	
	var tags: Array = script.get_property(SP.KEY_TAGS) #TODO Maybe inaccurate?
	var amount = script.retrieve_integer_property("amount")
	var increase = script.retrieve_integer_property("increase_amount", 0)	

	if !script.subjects:
		return CFConst.ReturnCode.FAILED
	if !amount and !increase:
		return CFConst.ReturnCode.FAILED

	if (costs_dry_run()): 
		return retcode
	
	#consolidate subjects. If the same subject is chosen multiple times, we'll multipy the damage
	# e.g. Spider man gets 3*1 damage = 3 damage
	var consolidated_subjects:= {}
	for card in script.subjects:
		if !consolidated_subjects.has(card):
			consolidated_subjects[card] = 0
		consolidated_subjects[card] += 1
	
	for card in consolidated_subjects.keys():
		var multiplier = consolidated_subjects[card]
		var threat_amount = amount * multiplier
		
		if increase:
			threat_amount+= increase
		
		retcode = card.tokens.mod_token("threat",
				threat_amount,false,costs_dry_run(), tags)	
		if threat_amount:
			card.warning()				
			if "villain_step_one_threat" in script.get_property(SP.KEY_TAGS):
#			if gameData.phaseContainer.current_step == CFConst.PHASE_STEP.VILLAIN_THREAT:
				scripting_bus.emit_signal_on_stack("villain_step_one_threat_added", card, {"amount" : threat_amount})					
						
	return retcode

#Replacement effects occasionally prevent some signals to be sent
# This is a poor man's hack to fix that
# Basically if we know some specific effects (that need to send a signal)
# were replaced (and thus will lose the opportunity to send their signal),
# we force send the signal here.
# Example in Tests/test_1p_spider_man_miles_morales_damage_replacement.json
func post_action_events(script: ScriptTask) -> int:
	if costs_dry_run():
		return CFConst.ReturnCode.CHANGED
	
	var prevented_action = script.get_property("replaced_script_name", "")
	if !prevented_action: 
		return CFConst.ReturnCode.FAILED
	
	var tags: Array = script.get_property(SP.KEY_TAGS) 
		
	if prevented_action in ["receive_damage"]:
		if ("attack" in tags):
			var attacker = get_actual_action_source_from_script(script)
								 
			var target = script.subjects[0]	if script.subjects else null			
			var signal_details = {
				"attacker": attacker,
				"target": target,
				"damage": 0,
				"tags": tags,
			}
			scripting_bus.emit_signal_on_stack("attack_happened",  attacker,  signal_details)			
						
			if ("basic power" in tags):
				scripting_bus.emit_signal_on_stack("basic_attack_happened",  attacker,  signal_details)				
			return CFConst.ReturnCode.CHANGED	
		
	return CFConst.ReturnCode.FAILED	


func add_threat(script: ScriptTask) -> int:
	return _receive_threat(script)

func tuck_under_card(script: ScriptTask) -> int:
	script.script_definition["tags"] = ["as_inactive_attachment"] + script.get_property(SP.KEY_TAGS)
	return attach_to_card(script)

func tuck_card_under_me(script: ScriptTask) -> int:
	script.script_definition["tags"] = ["as_inactive_attachment"] + script.get_property(SP.KEY_TAGS)
	if put_task_on_stack_if_interrupted(script, {"host_card": _get_host_from_script(script)}):
		return CFConst.ReturnCode.CHANGED
	return host_card(script)

#the card a host_card / tuck_card_under_me task attaches its subjects to
func _get_host_from_script(script: ScriptTask):
	var host = script.owner
	var host_str = script.get_property_raw("host", "")
	if host_str and typeof(host_str) == TYPE_STRING:
		host = script._local_find_subjects(0, CFInt.RunType.NORMAL, {"subject" : host_str})
		host = host[0] if host else null
	return host

#Tasks of CFConst.OPTIONAL_STACK_TASKS run right away, unless a card in play
#can interrupt them: then they become a stack event (interrupt_<task name>,
#replacement_effect on the interrupted event: Silk Sense Overload changes
#the host of tuck_card_under_me). Costs always run right away.
#details: added to the stack event's definition and trigger details (event
#filters). Returns true if the task was put on the stack
func put_task_on_stack_if_interrupted(script: ScriptTask, details := {}) -> bool:
	if costs_dry_run() or script.is_cost:
		return false
	if script.get_property("_stack_event", false):
		return false
	if !gameData.task_has_interrupt_in_play(script.script_name):
		return false
	var definition = script.script_definition.duplicate()
	definition["_stack_event"] = true
	var trigger_details = script.trigger_details.duplicate() if script.trigger_details else {}
	for key in details:
		definition[key] = details[key]
		trigger_details[key] = details[key]
	var task = ScriptTask.new(script.owner, definition, script.trigger_object, trigger_details)
	task.set_subjects(script.subjects.duplicate())
	var stack_event = SimplifiedStackScript.new(task)
	stack_event.add_log(script.script_name + " put on the stack (interrupt in play)")
	gameData.theStack.add_script(stack_event)
	return true


func detach(script: ScriptTask) -> int:	
	if !script.subjects:
		return CFConst.ReturnCode.FAILED
	
	if costs_dry_run():
		return CFConst.ReturnCode.CHANGED
	
	var result = CFConst.ReturnCode.CHANGED
	for subject in script.subjects:
		result = subject.detach_self()
	
	return result
	
func attach_to_card(script: ScriptTask) -> int:
	if !script.subjects:
		return CFConst.ReturnCode.FAILED

	var host = script.subjects[0]
	if !SP.check_attachment_validity(host, script.owner):
		return CFConst.ReturnCode.FAILED
	
	#Fixer: "interrupt_attach_to_card", replacement_effect on its subject
	if put_task_on_stack_if_interrupted(script, {"host_card": host}):
		return CFConst.ReturnCode.CHANGED

	if !costs_dry_run():
		if script.has_tag("skip_attach_rule"):
			skip_attach_rules(script)
	
	var result = .attach_to_card(script)
	
	return result


func host_card(script: ScriptTask) -> int:
	if !costs_dry_run():
		if script.has_tag("skip_attach_rule"):
			skip_attach_rules(script)
	
	var result = .host_card(script)
	
	
	return result

#skip_attach_rule: a task that attaches a card somewhere (host_card,
#attach_to_card) wins over the attachment's own attach rule. The
#attachment's "card_moved_to_board" script is replaced temporarily.
static func skip_attach_rules(script: ScriptTask):
	for subject in script.subjects:
		var replacement = { 
			"trigger": "self",
			"board" : [
				{
					"name": "remove_script_overrides",
					"subject" :"self",
					"triggers": ["card_moved_to_board"],
				}
			] 
		}
		subject.set_script_override("card_moved_to_board", replacement)

func remove_script_overrides(script: ScriptTask) -> int:
	var retcode: int = CFConst.ReturnCode.CHANGED
	
	if !script.subjects:
		return CFConst.ReturnCode.FAILED

	var triggers_to_remove = script.get_property("triggers")
	if !triggers_to_remove:	
		return CFConst.ReturnCode.FAILED
		
	if (costs_dry_run()): 
		return retcode	
		

	for subject in script.subjects:
		for trigger in triggers_to_remove:
			subject.remove_script_override(trigger)
	
	return retcode		

func set_active_villain(script:ScriptTask) -> int:
	var retcode: int = CFConst.ReturnCode.CHANGED
	
	if !script.subjects:
		return CFConst.ReturnCode.FAILED
	
	if (costs_dry_run()): 
		return retcode	
		
	var villain = script.subjects[0]
	if !villain.is_card_type("villain"):
		villain = villain.get_associated_villain()
	
	gameData.set_active_villain(villain)
	return CFConst.ReturnCode.CHANGED

func set_active_main_scheme(script:ScriptTask) -> int:
	var retcode: int = CFConst.ReturnCode.CHANGED
	
	if !script.subjects:
		return CFConst.ReturnCode.FAILED

	var scheme = script.subjects[0]
	if scheme.get_property("type_code") != "main_scheme":
		return CFConst.ReturnCode.FAILED
	
	if (costs_dry_run()): 
		return retcode	
			
	gameData.set_active_main_scheme(scheme)
	return CFConst.ReturnCode.CHANGED
	
func conditional_script(script:ScriptTask) -> int:
	var retcode: int = CFConst.ReturnCode.CHANGED
	
	if (costs_dry_run()): 
		return retcode	

	var options = script.get_property("options")

	#erase inconvenient variables temporarily
	var backup = script.trigger_details
	
	script.trigger_details = backup.duplicate()
	script.trigger_details.erase("network_prepaid")
	script.trigger_details.erase("action_name_id")
	
	var at_least_one_condition_met = false
	
	var condition_number = null
	var has_condition_number = script.script_definition.has("condition_number")
	if has_condition_number:
		condition_number =  script.retrieve_integer_property("condition_number")
		
	for option in options:
		var subscript = script.get_sub_property("nested_tasks", option, {})
		var condition = script.retrieve_integer_subproperty("condition", option, 0)
		var condition_met = condition
		if has_condition_number:
			condition_met = (condition == condition_number)
		if condition_met:
			at_least_one_condition_met = true
			script.script_definition["nested_tasks"] = subscript
			#wait for the nested tasks (a target to pick): otherwise this
			#task, and the script it belongs to, ended while they were still
			#waiting (Improvisation's "deal 1 damage to an enemy" showed a
			#targeting arrow, then picking an enemy did nothing), and the
			#next option ran at the same time
			var nested_return = nested_script(script)
			if nested_return is GDScriptFunctionState and nested_return.is_valid():
				yield(nested_return, "completed")
	
	if !at_least_one_condition_met:
		var else_script = script.get_property("else")
		if else_script:
			script.script_definition["nested_tasks"] = else_script
			var nested_return = nested_script(script)
			if nested_return is GDScriptFunctionState and nested_return.is_valid():
				yield(nested_return, "completed")
			
	script.trigger_details = backup
	return retcode

func move_token_to(script: ScriptTask) -> int:
	var retcode: int = CFConst.ReturnCode.CHANGED
	
	if !script.subjects:
		return CFConst.ReturnCode.FAILED
	
	if (costs_dry_run()): 
		return retcode
	
	var tags: Array = script.get_property(SP.KEY_TAGS) #TODO Maybe inaccurate?
	var amount_str = str(script.get_property_raw("amount", ""))
	var amount = 0
	if amount_str == "all":
		#TODO hack
		amount = 666
	else:
		amount = script.retrieve_integer_property("amount")
	var token_name = script.get_property("token_name")
	
	var target = script.subjects[0]
	
	var source =  null
	var source_str = script.get_property("source", "")
	
	#if source says "current" we move a unique token from its current "owner" to a new one
	if source_str == "current":
		source = cfc.NMAP.board.find_card_with_token(token_name)
	else:
		var sources = SP.retrieve_subjects(source_str, script)	
		source = sources[0] if sources else script.owner
	
	match source_str:
		"current":
			if !script.script_definition.has("amount"):
				amount = 1
		_:
			if !source:
				return CFConst.ReturnCode.FAILED
		
	if source == target:
		return retcode
		
	if source:		
		var tokens_amount = source.tokens.get_token_count(token_name)
		amount = min(tokens_amount, amount)
		if token_name == "threat":
			amount = source.remove_threat(amount, script)
		else:		
			source.tokens.mod_token(token_name, -amount)
	
	if token_name == "damage" and ("attack" in tags):
		var backup = script.script_definition.duplicate()
		script.script_definition["amount"] = amount
		
		#quick fix for an issue with Black Panther's move damage sequence
		if source:
			script.script_definition["source"] =  source
		else:
			script.script_definition.erase("source")
		retcode = attack(script)
		script.script_definition = backup
		return retcode
	else:
		target.tokens.mod_token(token_name, amount, false, false, ["forced"])
						
	return retcode

func remove_all_counters(script: ScriptTask) -> int:
	var exclude = ["stunned","damage", "confused", "tough"]
	
	if !script.subjects:
		return CFConst.ReturnCode.FAILED
	
	if costs_dry_run():
		return CFConst.ReturnCode.CHANGED
	
	var tags = script.get_property(SP.KEY_TAGS, [])
	var result = CFConst.ReturnCode.CHANGED
	
	for subject in script.subjects:
		var tokens = subject.tokens
		for token_name in tokens.get_all_tokens():
			if token_name in exclude:
				continue
			tokens.mod_token(token_name,0,true,costs_dry_run(), tags)
	
	return result
	
	
func check_main_scheme_defeat(script: ScriptTask) -> int:
	var retcode: int = CFConst.ReturnCode.CHANGED

	if (costs_dry_run()):
		return retcode	
		
	gameData.check_main_scheme_defeat()
	return retcode

	
func increase(script: ScriptTask) -> int:
	var retcode: int = CFConst.ReturnCode.CHANGED


	var subject_target = script.script_definition.get("subject")

	match subject_target:
		"current_attack":
			#TODO
			return retcode	
		"current_activation":
			if script.script_definition.has("amount"): #this is a partial increase effect		
				if (costs_dry_run()):
					return retcode	
				gameData.apply_mods_to_current_activity_script(script)	
			else:	
				#TODO
				#unsupported
				return CFConst.ReturnCode.FAILED
		_:
			if script.script_definition.has("amount"): #this is a partial increase effect
				var stack_object = script.trigger_details.get("stack_object", null) 
				var task_object = script.trigger_details.get("event_object", null)

				#var stack_object = gameData.theStack.find_last_event_before_me(script)
				if (!stack_object):	
					return CFConst.ReturnCode.FAILED
					
				if (costs_dry_run()):
					return retcode	
				
				var found = false
				for event in ["attack", "thwart"]:							
					if script.trigger_details.get("context", {}).get("is_" + event + "_interrupt", false):
						var amount = script.retrieve_integer_property("amount")
						var event_name = script.trigger_details.get("event_name", "")
						var context_uid = task_object.get_property("context_uid", 0)
						if context_uid:
							gameData.theStack.add_context_details(context_uid, {"increases_" + event_name: [amount]})
							found = true
							break
						else:
							var _error = 1

				if !found:					
					var _results = gameData.theStack.modify_object(stack_object, script, task_object)
			else:	
				#TODO
				#unsupported
				return CFConst.ReturnCode.FAILED
	return retcode		

func prevent(script: ScriptTask) -> int:
	var retcode: int = CFConst.ReturnCode.CHANGED

	var amount = null
	if script.script_definition.has("amount"): #force compute the amount
		amount = script.retrieve_integer_property("amount")
		for value in ["plus_amount", "multiplier_amount"]:
			script.script_definition.erase(value)		
		script.script_definition["amount"] = amount

	var subject_target = script.script_definition.get("subject")
	var amount_prevented = 0
	match subject_target:
		"current_attack":
			gameData.theStack.add_context_details("attack", {"increases_receive_damage": [-amount]})
			return retcode			
		"boost_icons_and_ability":
			gameData.terminate_current_boost()
		"boost_ability":
			#cancels the boost ability of the boost card being revealed
			#(its icons still count): Killer Instinct
			if (costs_dry_run()):
				return retcode
			var activity_script = gameData.get_latest_activity_script()
			if !activity_script or !activity_script.script_definition.get("current_boost_card", null):
				return CFConst.ReturnCode.FAILED
			activity_script.script_definition["cancel_current_boost_ability"] = true
		"boost_icons":
			#cancels the boost icons of the boost card being resolved
			#(its boost ability still resolves): Preemptive Strike
			if (costs_dry_run()):
				return retcode
			var activity_script = gameData.get_latest_activity_script()
			if !activity_script or !activity_script.script_definition.get("current_boost_card", null):
				return CFConst.ReturnCode.FAILED
			activity_script.script_definition["cancel_current_boost_icons"] = true
		"current_activation":
			if amount != null : #this is a partial prevention effect		
				if (costs_dry_run()):
					return retcode	
				gameData.apply_mods_to_current_activity_script(script)	
			else:	
				#TODO
				#unsupported
				return CFConst.ReturnCode.FAILED
		_:
			var stack_object = script.trigger_details.get("stack_object", null) 
			var task_object = script.trigger_details.get("event_object", null)

			#var stack_object = gameData.theStack.find_last_event_before_me(script)
			if (!stack_object):
				return CFConst.ReturnCode.FAILED
			#unpreventable damage (Luke Cage's Unbreakable Skin, Internal
			#Injury): no effect can prevent any of it. As a cost, the
			#preventing card can't be played/triggered at all
			if is_instance_valid(task_object) and task_object.has_method("has_tag") \
					and task_object.has_tag("unpreventable"):
				return CFConst.ReturnCode.FAILED
			if amount != null: #this is a partial prevention effect

				if (costs_dry_run()):
					return retcode					
				var results = gameData.theStack.modify_object(stack_object, script, task_object)
				if results.has("amount_prevented"):
					amount_prevented = results["amount_prevented"]		
			else:	
				#Find the event on the stack and remove it
				#TOdo take into action subject, etc...
#
#				var _event = gameData.theStack.retrieve_last_event(script)
#				if !_event:
#					return CFConst.ReturnCode.FAILED
				var event_owner = stack_object.get_owner()
				if event_owner and event_owner.get_property("cannot_be_canceled", 0, true):
					return CFConst.ReturnCode.FAILED
					
				if (costs_dry_run()):
					return retcode
				script.script_definition["pay_costs_anyway"] = true						
				gameData.theStack.delete_event(stack_object, script)
				#todo find amount prevented
	if amount_prevented:
		var trigger_details = script.trigger_details.duplicate()
		trigger_details["amount_prevented"] =  amount_prevented
		scripting_bus.emit_signal_on_stack("event_prevented", script.owner, trigger_details )
		
	return retcode		
	

func replacement_effect(script: ScriptTask) -> int:
	var retcode: int = CFConst.ReturnCode.CHANGED
	if (costs_dry_run()): #Shouldn't be allowed as a cost?
		return retcode	
	
	var subject = script.get_property("subject", SP.KEY_SUBJECT_V_INTERUPTED_EVENT)
	#Find the event on the stack and modifiy it
	#TOdo take into action subject, etc...
	match subject:
		SP.KEY_SUBJECT_V_CURRENT_ATTACK:
			var current_context = gameData.theStack.get_context_details("attack", "script_history")			
			if current_context:
				var latest_script = current_context.back()
				var replacements = script.get_property("replacements", {})
				for property in replacements.keys():
					var value = replacements[property]
					match property:
						"subject_params":
							pass
						"subject":
							var new_subjects = SP.retrieve_subjects(value, script, replacements.get("subject_params", {}))
							latest_script.subjects = new_subjects
						"name":
							pass
							#TODO
						"additional_tags":
							pass
							#TODO
						_:
							pass
			return retcode			
		SP.KEY_SUBJECT_V_INTERUPTED_EVENT:
			var stack_object = script.trigger_details.get("stack_object", null) 
			var task_object = script.trigger_details.get("event_object", null)
			#var stack_object = gameData.theStack.find_last_event_before_me(script)
			if (!stack_object):	
				return CFConst.ReturnCode.FAILED
			
			gameData.theStack.modify_object(stack_object, script, task_object)
		SP.KEY_SUBJECT_V_CURRENT_ACTIVATION:
			var activation_script = script.owner.get_current_activation_details()
			if !activation_script:
				activation_script = gameData.get_latest_activity_script()
				if !activation_script:
					return CFConst.ReturnCode.FAILED
			var stack_object = SimplifiedStackScript.new(activation_script)	
			if (!stack_object):	
				return CFConst.ReturnCode.FAILED
			#this works because SimplifiedStackScript does not create a copy of the script
			#so it lets us manipulate it directly
			gameData.theStack.modify_object(stack_object, script)		
		_: #unsupported
			pass
		
	
	return retcode					

func ready_card(script: ScriptTask) -> int:
	var retcode: int = CFConst.ReturnCode.CHANGED
	
	if !script.subjects:
		return CFConst.ReturnCode.FAILED
		
	# We inject the tags from the script into the tags sent by the signal
	var tags: Array = ["Scripted"] + script.get_property(SP.KEY_TAGS)
	for card in script.subjects:
		if card.get_property("cannot_ready_by_player_card", 0, true):
			#TODO use WC/CardTemplate's is_player_card()
			retcode = CFConst.ReturnCode.FAILED
			continue
		retcode = card.readyme(false, true, costs_dry_run(), tags)
	return(retcode)

func exhaust_card(script: ScriptTask) -> int:
	var retcode: int = CFConst.ReturnCode.CHANGED
	
	if !script.subjects:
		return CFConst.ReturnCode.FAILED
	
	# We inject the tags from the script into the tags sent by the signal
	var tags: Array = ["Scripted"] + script.get_property(SP.KEY_TAGS)
	for card in script.subjects:
		retcode = card.exhaustme(false, true, costs_dry_run(), tags)
	return(retcode)

#Age of Apocalypse: resolves a mission attempt, after its cards were
#discarded from the top of the deck (the script's subjects, e.g. a saved
#variable: the ones no longer in a discard pile or a deck, e.g. attached to
#Abyss, don't count; a deck emptied by the discard gets its discard pile
#shuffled back into it). Each card is assigned to a different ally at the mission,
#which participates if a resource icon matches (wild matches any icon):
#the assignment with the most participants (then the most ATK + THW) is
#used. The participants' ATK is dealt to the enemies at the mission one at
#a time (the Overseer last), their THW removed from the MISSION scheme
func mission_attempt(script: ScriptTask) -> int:
	if costs_dry_run():
		return CFConst.ReturnCode.CHANGED
	var cards = []
	for card in script.subjects:
		if !is_instance_valid(card) or !card.get_parent():
			continue
		var pile_name = card.get_parent().get_name().to_lower()
		if pile_name.begins_with("discard") or pile_name.begins_with("deck"):
			cards.append(card)
	var tree = cfc.get_tree()
	var allies = tree.get_nodes_in_group("group_mission_allies")
	#an Overseer (Mister Sinister): each resource icon used once
	var unique_icons = false
	for card in tree.get_nodes_in_group("group_mission"):
		#data in its script (Mister Sinister), not a card property
		if cfc.set_scripts.get(card.canonical_id, {}).get("mission_unique_resource_icons", false):
			unique_icons = true
	var MA = preload("res://src/wc/mission/MissionAttempt.gd")
	var options = MA.options(cards, allies, unique_icons)
	if options.size() <= 1:
		_resolve_mission_attempt(script, cards, options[0]["assignment"] if options else {})
		return CFConst.ReturnCode.CHANGED
	#several results worth choosing between (more ATK or more THW): the
	#player making the attempt chooses, a choice script on the owner
	#("mission_choice"), each option running mission_attempt_option
	var choices = {}
	for i in options.size():
		choices[MA.option_label(options[i])] = [{"name": "mission_attempt_option", "option": i}]
	script.owner.set_meta("mission_attempt", {"cards": cards, "options": options})
	script.owner.script_overrides["mission_choice"] = {"all": choices}
	var sceng = script.owner.execute_scripts(script.owner, "mission_choice", script.trigger_details.duplicate())
	if sceng is GDScriptFunctionState && sceng.is_valid():
		yield(sceng, "completed")
	script.owner.script_overrides.erase("mission_choice")
	return CFConst.ReturnCode.CHANGED

#1 point of a mission attempt's damage pool, to the first enemy at the
#mission when it resolves (the Overseer last). Nothing when none is left
func mission_damage_point(script: ScriptTask) -> int:
	if costs_dry_run():
		return CFConst.ReturnCode.CHANGED
	var target = null
	for enemy in cfc.get_tree().get_nodes_in_group("group_mission_enemies"):
		if !is_instance_valid(enemy):
			continue
		var overseer = enemy.get_property("card_set_code", "") == "overseer"
		if target == null or (!overseer and target.get_property("card_set_code", "") == "overseer"):
			target = enemy
	if target == null:
		return CFConst.ReturnCode.CHANGED
	script.subjects = [target]
	var result = deal_damage(script)
	if result is GDScriptFunctionState && result.is_valid():
		result = yield(result, "completed")
	return result

#the option chosen for a mission attempt (mission_attempt): "option", its
#index in the options saved on the owner
func mission_attempt_option(script: ScriptTask) -> int:
	if costs_dry_run():
		return CFConst.ReturnCode.CHANGED
	var data = script.owner.get_meta("mission_attempt") if script.owner.has_meta("mission_attempt") else {}
	var options = data.get("options", [])
	var index = int(script.script_definition.get("option", 0))
	if index < 0 or index >= options.size():
		return CFConst.ReturnCode.FAILED
	_resolve_mission_attempt(script, data["cards"], options[index]["assignment"])
	return CFConst.ReturnCode.CHANGED

#the allies in the assignment ({ally: card}) participate: their damage to
#the enemies at the mission, their thwart on the MISSION scheme
func _resolve_mission_attempt(script: ScriptTask, cards: Array, best: Dictionary) -> void:
	var tree = cfc.get_tree()
	var attack = 0
	var thwart = 0
	var participants = []
	for ally in best:
		if !is_instance_valid(ally):
			continue
		participants.append(ally)
		attack += int(ally.get_property("attack", 0))
		thwart += int(ally.get_property("thwart", 0))

	#the damage pool is dealt 1 point at a time, each point to the first enemy
	#still at the mission (mission_damage_point: a tough status stops 1 point
	#only), the threat removed 1 point at a time too
	for _i in range(attack):
		_add_task_on_stack(script, {"name": "mission_damage_point", "amount": 1, "tags": ["mission_attempt"]}, [])
	var schemes = tree.get_nodes_in_group("group_mission_schemes")
	if schemes:
		for _i in range(thwart):
			_add_task_on_stack(script, {"name": "remove_threat", "amount": 1, "tags": ["mission_attempt"]}, [schemes[0]])

	var details = {"participants": participants, "attack": attack, "thwart": thwart, "discarded": cards, "assignment": best}
	cfc.NMAP.board.show_mission_window(details)
	scripting_bus.emit_signal_on_stack("mission_attempt_resolved", script.owner, details)

#Age of Apocalypse: the discard of a mission attempt: the top cards of the
#deck of the hero making it, 1 per ally at the mission, saved on the owner
#(Mission Team) as the subject variable "mission_discarded" (for
#mission_attempt). Then the Mission Response of each Overseer at the
#mission, from its script's "mission_response" (data, not a trigger):
#  {"icon": "mental", "task": {definition}, "target": ...}
#the task runs once per card discarded with that icon on the target:
#"mission_scheme", "self", "mission_ally" (the ally at the mission with the
#most hit points left), or "cards" (the cards with that icon themselves,
#e.g. Abyss attaching them facedown)
func mission_discard(script: ScriptTask) -> int:
	if costs_dry_run():
		return CFConst.ReturnCode.CHANGED
	var tree = cfc.get_tree()
	var count = tree.get_nodes_in_group("group_mission_allies").size()
	var hero_id = script.owner.get_controller_hero_id()
	var override_hero_id = cfc.ov_utils.script_override_hero_id(script.trigger_details)
	if override_hero_id:
		hero_id = override_hero_id
	var deck = cfc.NMAP.get("deck" + str(hero_id), null)
	var cards = []
	if deck:
		var deck_cards = deck.get_all_cards()
		for i in range(min(count, deck_cards.size())):
			cards.append(deck_cards[deck_cards.size() - 1 - i])
	for card in cards:
		card.discard()
	script.owner.script_variables["mission_discarded"] = cards
	for overseer in tree.get_nodes_in_group("group_mission_enemies"):
		var response = cfc.set_scripts.get(overseer.canonical_id, {}).get("mission_response", {})
		if !response:
			continue
		var icon = "resource_" + str(response.get("icon", ""))
		var matching = []
		for card in cards:
			if int(card.get_property(icon, 0)) > 0:
				matching.append(card)
		if !matching:
			continue
		var target = response.get("target", "self")
		var definition = response.get("task", {})
		if target == "cards":
			_add_task_on_stack_as(overseer, script, definition, matching)
			continue
		var subjects = [overseer]
		match target:
			"mission_scheme":
				subjects = tree.get_nodes_in_group("group_mission_schemes").slice(0, 0)
			"mission_ally":
				var allies = tree.get_nodes_in_group("group_mission_allies")
				var best = null
				for ally in allies:
					if !best or _health_left(ally) > _health_left(best):
						best = ally
				subjects = [best] if best else []
		if !subjects or !subjects[0]:
			continue
		for _i in range(matching.size()):
			_add_task_on_stack_as(overseer, script, definition, subjects)
	return CFConst.ReturnCode.CHANGED

static func _health_left(card) -> int:
	return int(card.get_property("health", 0)) - card.tokens.get_token_count("damage")

#each subject goes into its owner's deck, then those decks are shuffled
#(Age of Apocalypse: the player cards at the mission when it is defeated)
func shuffle_into_owner_deck(script: ScriptTask) -> int:
	if costs_dry_run():
		return CFConst.ReturnCode.CHANGED
	var decks = []
	for card in script.subjects:
		var deck = cfc.NMAP.get("deck" + str(card.get_owner_hero_id()), null)
		if !deck:
			continue
		card.move_to(deck)
		if !(deck in decks):
			decks.append(deck)
	for deck in decks:
		deck.shuffle_cards()
	return CFConst.ReturnCode.CHANGED

func _add_task_on_stack_as(owner_card, script: ScriptTask, definition: Dictionary, subjects: Array):
	var task = ScriptTask.new(owner_card, definition, owner_card, script.trigger_details)
	task.set_subjects(subjects)
	gameData.theStack.add_script(SimplifiedStackScript.new(task))

func _add_task_on_stack(script: ScriptTask, definition: Dictionary, subjects: Array):
	var task = ScriptTask.new(script.owner, definition, script.owner, script.trigger_details)
	task.set_subjects(subjects)
	gameData.theStack.add_script(SimplifiedStackScript.new(task))

func discard(script: ScriptTask):
	if !script.subjects and !script.script_definition.has("subject"):
		script.subjects = [script.owner]

	if !script.subjects:
		return CFConst.ReturnCode.FAILED
				
	if (costs_dry_run()):
		return CFConst.ReturnCode.CHANGED

	var from_top_of_deck = false
	var subject = script.subjects[0]
	var parent = subject.get_parent()
	if parent:
		var source_str = parent.get_name().to_lower()
		if source_str.to_lower().begins_with("deck"):
			var top_card = parent.get_top_card()
			for s in script.subjects:
				if top_card == s:
					from_top_of_deck = parent	


	if script.subjects.size() == 1:
		var card = script.subjects[0]
		card.discard(script)
	else:
		#discard_until: the next tasks act on the matching card, discarded
		#with the others (discard_until_found): it must be in the discard
		#pile before they run
		if script.has_tag("immediate") or script.get_property(SP.KEY_SUBJECT) == SP.KEY_SUBJECT_V_DISCARD_UNTIL:
			for card in script.subjects:
				card.discard(script)
		else:		
			#slightly cool effect to delay when discarding multiple cards
			#unfortunately this has side effects such as discarding cards *after* other scripts of the same sceng
			#are being called. This causes problems e.g. if wanting to discard cards *then* move them somewhere else		
			for card in script.subjects:
				var discard_event = simple_discard_task(card, {"_silent": true})
				gameData.theStack.add_script(discard_event)	
	
		if from_top_of_deck:
			var controller_hero = script.subjects[0].get_controller_hero_card()
			var signal_details = {
				"amount": script.subjects.size(),
				"source": from_top_of_deck.get_name().to_lower(),
				"deck_owner":  controller_hero,
				"player_deck": (controller_hero != null),
				"tags": script.get_property(SP.KEY_TAGS, []),
			}
			scripting_bus.emit_signal_on_stack("cards_discarded_from_top_of_deck", script.subjects[0],	signal_details)
		return CFConst.ReturnCode.CHANGED	


static func simple_discard_task(target_card, details = {}):	
	var discard_script  = {
				"name": "discard",
	}
	for detail in details:
		discard_script[detail] = details[detail]
		
	var discard_task = ScriptTask.new(target_card, discard_script, target_card, {})	
	discard_task.set_subjects([target_card])
	var task_event = SimplifiedStackScript.new(discard_task)
	return task_event


#adds attackers against you
func enemy_attacks_you(script: ScriptTask) -> int:
	var retcode = CFConst.ReturnCode.FAILED

	#here we try to predict if the attack will actually happen, but we'll need something better,
	#signal based... (e.g. for Titania's Fury
	if (costs_dry_run()):
		if !script.subjects:
			return CFConst.ReturnCode.FAILED
		for card in script.subjects:
			if (card.can_attack() and !card.is_stunned()):
				retcode = CFConst.ReturnCode.CHANGED
		return retcode	

	var target_id = get_hero_id_from_script(script)
	#"target_identity": the player attacked, when it's not the script's
	#(Ulik: "Ulik attacks that player", the player who damaged Enchantress:
	#"target_identity": "event_source_hero")
	var target_identity = script.get_property("target_identity", "")
	if target_identity:
		var identities = script._local_find_subjects(0, CFInt.RunType.NORMAL, {"subject": target_identity})
		if identities and is_instance_valid(identities[0]):
			var identity_id = identities[0].get_controller_hero_id()
			if identity_id > 0:
				target_id = identity_id

	#"resolve_first": see GameData.add_enemy_activation (Ready for a Fight:
	#the attack replacing a scheme resolves before the next enemy activates)
	var resolve_first = script.get_property("resolve_first", false)
	for card in script.subjects:
		retcode = gameData.add_enemy_activation(card, "attack", script, target_id, resolve_first)
	return retcode

func enemy_activates_against_you(script: ScriptTask) -> int:
	var retcode = CFConst.ReturnCode.FAILED

	#here we try to predict if the attack will actually happen, but we'll need something better,
	#signal based... (e.g. for Titania's Fury
	if (costs_dry_run()):
		if !script.subjects:
			return CFConst.ReturnCode.FAILED
		var target_hero = _get_identity_from_script(script)
		for card in script.subjects:
			if target_hero.is_hero_form():
				if (card.can_attack() and !card.is_stunned()):
					retcode = CFConst.ReturnCode.CHANGED
			else:
				if (!card.is_confused()):
					retcode = CFConst.ReturnCode.CHANGED				
		return retcode	

	var target_id = get_hero_id_from_script(script)

	for card in script.subjects:
		retcode = gameData.add_enemy_activation(card, "activate", script, target_id)
	return retcode

	
func enemy_attacks_engaged_hero(script: ScriptTask) -> int:
	var retcode = CFConst.ReturnCode.FAILED

	#here we try to predict if the attack will actually happen, but we'll need something better,
	#signal based... (e.g. for Titania's Fury
	
	var subjects = script.subjects
	var to_remove = []
	var even_alter_ego = script.get_property("even_if_alter_ego", false)	
	for card in subjects:
		var target = card.get_controller_hero_card()
		if !target:
			cfc.LOG("subject error in enemy_attacks_engaged_hero, no engaged hero for " + card.canonical_name)
			to_remove.append(card)
			continue
		if !target.is_hero_form() and !even_alter_ego:
			to_remove.append(card)

	for c in to_remove:
		subjects.erase(c)

	if !subjects:
		return CFConst.ReturnCode.FAILED
	
	if (costs_dry_run()):
		for card in script.subjects:
			if (card.can_attack() and !card.is_stunned()):
				return CFConst.ReturnCode.CHANGED
		return retcode	

	for card in subjects:
		var target_id = card.get_controller_hero_id()
		retcode = gameData.add_enemy_activation(card, "attack", script, target_id)
	return retcode	
	
#adds one attacker against multiple heroes
func i_attack(script: ScriptTask) -> int:
	var retcode = CFConst.ReturnCode.FAILED

	var attacker = get_action_owner_from_script(script)

	if !attacker:
		return CFConst.ReturnCode.FAILED
	#here we try to predict if the attack will actually happen, but we'll need something better,
	#signal based... (e.g. for Titania's Fury
	if (costs_dry_run()):
		if !script.subjects:
			return CFConst.ReturnCode.FAILED
		return CFConst.ReturnCode.CHANGED	

	#"resolve_first": the attack resolves before what is on the stack
	#(Speed Demon: "Speed Demon attacks that character. Resolve Speed Demon's
	#attack first."), see GameData.add_enemy_activation
	var resolve_first = script.get_property("resolve_first", false)

	for card in script.subjects:
		var target = card 
		if !target.get_property("type_code") in CFConst.CONSIDERED_AS_ACTION_OWNER:
			target = card.get_controller_hero_id()
			
		retcode = gameData.add_enemy_activation(attacker, "attack", script, target, resolve_first)
	return retcode

func swap_villain(script:ScriptTask) -> int:
	var retcode = CFConst.ReturnCode.CHANGED
	
	if !script.subjects:
		retcode = CFConst.ReturnCode.FAILED

	if (costs_dry_run()):
		return retcode		
	
	var options = script.get_property("options", {})	
	var subject = script.subjects[0]
	gameData.swap_villain(gameData.get_active_villain(), subject.get_property("_code"), options)
	return retcode

func move_to_next_scheme(script:ScriptTask)-> int:
	var retcode = CFConst.ReturnCode.CHANGED
	
	if !script.subjects:
		retcode = CFConst.ReturnCode.FAILED

	if (costs_dry_run()):
		return retcode		
		
	var scheme = script.subjects[0]
	gameData.move_to_next_scheme(scheme)
	return retcode	
	

func draw_boost_card(script:ScriptTask) ->int:
	var retcode = CFConst.ReturnCode.CHANGED
	
	if !script.subjects:
		return CFConst.ReturnCode.FAILED
	
	var amount = 1
	if script.script_definition.has("amount"):
		amount = script.retrieve_integer_property("amount")

	if !amount:
		return CFConst.ReturnCode.FAILED

	if (costs_dry_run()):
		return retcode	

	var src_container = script.get_property(SP.KEY_SRC_CONTAINER, "")
	
	#a card script giving boost cards (James Wesley's When Revealed): each
	#one is its own event on the stack, like an enemy activation's, so it
	#can be interrupted (Public Support). The event's own task gives it
	var as_event = !script.get_property("_stack_event", false)
	for card in script.subjects:
		for i in amount:
			if as_event:
				card.add_boost_card_event(src_container)
			else:
				card.draw_boost_card(src_container )
			retcode = CFConst.ReturnCode.CHANGED
	return retcode

func give_as_boost_card(script:ScriptTask) ->int:
	var retcode = CFConst.ReturnCode.CHANGED
	
	if !script.subjects:
		return CFConst.ReturnCode.FAILED

	var host = null
	var host_str = script.get_property("host", "")
	if host_str:
		host = script._local_find_subjects(0, CFInt.RunType.NORMAL, {"subject" : host_str})
		if host:
			host = host[0]
	
	if !host:
		return CFConst.ReturnCode.FAILED


	if (costs_dry_run()):
		return retcode	
	
	for card in script.subjects:
		var boost_card	= card
		boost_card.attach_to_host(host, false, ["as_boost"])	

	return retcode

func move_boost_cards(script:ScriptTask) ->int:
	var retcode = CFConst.ReturnCode.CHANGED
	
	if !script.subjects:
		return CFConst.ReturnCode.FAILED

	var source_str = script.get_property("source", "")
	if !source_str:
		return CFConst.ReturnCode.FAILED
	var source = script._local_find_subjects(0, CFInt.RunType.NORMAL, {"subject" : source_str})
	if source:
		source = source[0]

	if !source:
		return CFConst.ReturnCode.FAILED

	if costs_dry_run():
		return retcode

	var subject = script.subjects[0]

	var boost_cards = []
	var filters = script.get_property("filter_state_boost", [])
	if filters:
		var all_boost_cards = source.get_boost_cards()
		for card in all_boost_cards:
			if SP.check_validity(card, script.script_definition, "boost", card):
				boost_cards.append(card)
	else:
		#"historical" use case: move facedown boosts from villain to hero (venom goblin)
		boost_cards = source.get_boost_cards(CFConst.FLIP_STATUS.FACEDOWN)
	
	#"as_encounter": dealt to the subject as facedown encounter cards (Mysterio,
	#Master Key). Otherwise attached to the subject as boosts (Venom Goblin)
	var as_encounter = script.get_property("as_encounter", false)
	for card in boost_cards:
		if as_encounter:
			gameData.deal_one_encounter_to(subject.get_controller_hero_id(), false, card)
		else:
			card.attach_to_host(subject, false, ["as_boost"])

	return retcode
	
func villain_attacks_you(script:ScriptTask) ->int:
	var villain = gameData.get_villain()
	if !villain:
		return CFConst.ReturnCode.FAILED
	script.set_subjects(villain)
	return enemy_attacks_you(script)

func villain_and_enemies_attack_you(script:ScriptTask) ->int:
	var hero = _get_identity_from_script(script)
	var subjects = []
	var villain = gameData.get_villain()
	if villain:
		subjects.append(villain)
	script.set_subjects (subjects + gameData.get_minions_engaged_with_hero(hero.get_controller_hero_id()))
	return enemy_attacks_you(script)

	
#the ability that is triggered by enemy_attack
func enemy_attack(script: ScriptTask) -> int:
	var retcode: int = CFConst.ReturnCode.CHANGED

	var attacker = script.owner
	
	
	#this is a pre_initialized activity script, designed to allow for
	#defense abilities to modify the attack before it begins
	#see set_defender() and gameData.enemy_activates()
	var activity_script = attacker.activity_script

	var defender = null
	var is_basic_defense = false

	if script.subjects:
		#this is a basic defense (there might be other things involved,
		#but here we know that a basic defender was chosen and needs to exhaust
		defender = script.subjects[0]
		is_basic_defense = true
		#force the exhaust here because most card abilities set it to false,
		#possibly by mistake
		#If we have subjects here, it means we went through the basic defense selection screen,
		#the character HAS to exhaust
		if activity_script:	
			activity_script.script_definition["exhaust_defenders"] = true
	
	#check if subjects have been "inserted" into the activity script instead of the new attack script
	#e.g. with Mutant Protectors
	var non_basic_defender = null
	if activity_script:	
		if activity_script.subjects:
			script.set_subjects(activity_script.subjects)
			is_basic_defense = true
			defender = script.subjects[0]
		elif activity_script.script_definition.has("chosen_defender"):
			non_basic_defender = activity_script.script_definition["chosen_defender"]
			script.script_definition["chosen_defender"] = non_basic_defender


	if non_basic_defender and !is_basic_defense:
		defender = non_basic_defender
		is_basic_defense = false	
		script.set_subjects([defender])
		
	#Everything is computed, stop here for cost checks
	if (costs_dry_run()): #Shouldn't be allowed as a cost?
		for card in script.subjects:
			if (not card.can_defend()):
				return CFConst.ReturnCode.FAILED
		return retcode
		
			
	if defender:
		if activity_script:
			#e.g. Draw Their Fire: the defender does not exhaust to defend
			if activity_script.script_definition.get("exhaust_defenders", true) \
					and !defender.get_property("no_exhaust_on_defense", 0, true):
				defender.exhaustme()
			if is_basic_defense:	
				if !script.has_tag("basic_defense"):
					script.script_definition["tags"].append("basic_defense")					
		else:
			#old school mecanism, shouldn't happen
			var _error = 1
			defender.exhaustme()
			script.script_definition["tags"].append("basic_defense")
		#a player other than the attacked player defends with a character
		#they control: they become the new target of the attack (Melter's
		#boost, "exhaust each ally you control", exhausted the allies of the
		#attacked player)
		var defender_hero_id = defender.get_controller_hero_id()
		if defender_hero_id > 0 and defender_hero_id != gameData.get_current_activity_hero_target():
			gameData.set_current_attack_target(defender_hero_id)
		var signal_trigger_details = {
			"tags": script.script_definition["tags"],
			"attacker": attacker
		}	
		scripting_bus.emit_signal_on_stack("defender_chosen", defender, signal_trigger_details)	
	else:
		scripting_bus.emit_signal_on_stack("undefended_enemy_attack", attacker, {})
		
	if !script.has_tag("attack"):
		script.script_definition["tags"].append("attack")
	attacker.set_activity_script(script)


	return retcode

func enemy_boost_reveal(boost_script: ScriptTask) -> int:
	var retcode: int = CFConst.ReturnCode.CHANGED
	
	#reveal one boost card
	var attacker = boost_script.owner

	#Retrieve the attacker's ongoing attack script,
	#which stores all the current information for the activity
	var script = attacker.activity_script
	
	var script_definition = script.script_definition
	if !script_definition.has("boost"):
		script_definition["boost"] = []
		
	var boost_card
	#boost reveal is done in three phases, this is phase "0"
	#phase 1 and 2 happen in enemy_boost_activity
	var current_step = "boost_reveal"
	boost_card = attacker.next_boost_card_to_reveal()
	
	if !boost_card:
		return CFConst.ReturnCode.OK

	boost_card.set_is_faceup(true)		
	boost_card.set_current_activation(script)	

	var boost_icons = boost_card.get_property("boost",0, true)
	var boost_amount = boost_icons
	var tags = script.get_property(SP.KEY_TAGS, [])
	var target_friendly = boost_script.trigger_details.get("target", null)		
	var defender = script.subjects[0] if script.subjects else null	
	
	var boost_trigger_details = {
		"boost_amount" : boost_amount, 
		"boost_icons": boost_icons, 
		"tags": tags , 
		"target": target_friendly, 
		"target_identity": boost_script.trigger_details.get("target_identity", null),	
		"attacker": attacker, 
		"defender": defender
	}

	script_definition["current_boost_step"] = current_step
	script_definition["current_boost_card"] = boost_card
		
	scripting_bus.emit_signal_on_stack("boost_card_revealed", boost_card, boost_trigger_details)
	
	#shortcut for visual/audio satisfaction:
	#If nobody reacts to the boost_card_revealed effect, we move directly to the activity
	if !scripting_bus.get_signal_registered("boost_card_revealed"):
		return enemy_boost_activity(boost_script)
							
	return retcode

func enemy_boost_activity(boost_script: ScriptTask) -> int:
	var retcode: int = CFConst.ReturnCode.CHANGED
	
	#reveal one boost card
	var attacker = boost_script.owner

	#Retrieve the attacker's ongoing attack script,
	#which stores all the current information for the activity
	var script = attacker.activity_script
	
	var script_definition = script.script_definition
	if !script_definition.has("boost"):
		script_definition["boost"] = []
		
	#boost activity is done in 2 phases (reveal happened before, in "enemy_boost"),
	#with this function called
	# twice separate intervals by a GameData signal on the stack:
	# 1) boost ability (if the card has one),
	# 2) boost icons
	if !script_definition.get("current_boost_card", null):
		var _error = 1
		#this shouldn't happen as the reveal should have happened in the previous step
		return CFConst.ReturnCode.FAILED
	
	var boost_card = script_definition.get("current_boost_card")
	var previous_step = script_definition.get("current_boost_step")			
	var current_step = "boost_ability"
	
	if !boost_card:
		return CFConst.ReturnCode.FAILED

	match previous_step:
		"boost_reveal":
			current_step = "boost_ability"
		"boost_ability": 
			current_step = "boost_icons"
		_:
			#this shouldn't happen
			var _error = 1
			return CFConst.ReturnCode.FAILED
		
	
	#skip boost ability if none
	if current_step == "boost_ability" and !boost_card.retrieve_scripts("boost"):
		current_step = "boost_icons"
		
	boost_card.set_current_activation(script)	

	var boost_icons = boost_card.get_property("boost",0, true)
	var boost_amount = boost_icons
	var tags = script.get_property(SP.KEY_TAGS, [])
	var target_friendly = boost_script.trigger_details.get("target", null)		
	var defender = script.subjects[0] if script.subjects else null	
	
	var boost_trigger_details = {
		"boost_amount" : boost_amount, 
		"boost_icons": boost_icons, 
		"tags": tags , 
		"target": target_friendly, 
		"target_identity": boost_script.trigger_details.get("target_identity", null),	
		"attacker": attacker, 
		"defender": defender
	}

	script_definition["current_boost_step"] = current_step
	script_definition["current_boost_card"] = boost_card
		
	match current_step:						
		"boost_ability":
			if script.has_tag("skip_boost_ability") \
					or script_definition.get("cancel_current_boost_ability", false):
				pass
			else:
				var func_return = boost_card.execute_scripts(boost_card, "boost", boost_trigger_details)
				if func_return is GDScriptFunctionState && func_return.is_valid():
					yield(func_return, "completed")	
	

		"boost_icons":
			if script.has_tag("skip_boost_icons"):
				pass
			elif script_definition.get("cancel_current_boost_icons", false):
				#prevent "boost_icons": all icons of this card are cancelled,
				#including the ones amplify adds to it
				pass
			else:
				boost_amount += cfc.NMAP.board.count_amplify_icons()
				if script.has_tag("amplify"):
					attacker.hint("Amplify", Color8(100,255,150))
					boost_amount += 1
				if boost_amount:
					boost_card.hint("+" + str(boost_amount), Color8(100,255,150), {"position": "bottom_right"})
				script_definition["boost"].append(boost_amount)
				cfc.play_sfx("enemy_boost")
			#this is the final step so we arease everything
			gameData.terminate_current_boost(script)

			scripting_bus.emit_signal_on_stack("boost_card_resolved", boost_card, boost_trigger_details)

		_:
			#this shouldn't happen
			var _error = 1
			return CFConst.ReturnCode.FAILED

	return retcode

func add_boost(boost_script: ScriptTask) -> int:
	var retcode: int = CFConst.ReturnCode.CHANGED

	if !boost_script.subjects:
		return CFConst.ReturnCode.FAILED
	var boost_card = boost_script.subjects[0]
	var attacker = boost_card.current_host_card
	if !attacker:
		return CFConst.ReturnCode.FAILED	
	var script = attacker.activity_script
	if !script:
		return CFConst.ReturnCode.FAILED
	
	var boost_amount = boost_script.retrieve_integer_property("amount", 0)
	
	if (costs_dry_run()):
		if !boost_amount:
			return CFConst.ReturnCode.OK
		return retcode	
	
	
	var script_definition = script.script_definition
	if !script_definition.has("boost"):
		script_definition["boost"] = []
		
	
	script_definition["boost"].append(boost_amount)


	return retcode	


#Boost cards given to a player character (Elektra) are turned faceup when it
#uses a basic power, as an enemy's are during its activation, and each
#boost icon adds 1 to the power. Villainous: the character is given a boost
#card first. The steps are stack events, each one adding the next (events
#added by one task resolve in the order they were added):
#player_boost_reveal (boost_card_revealed can be interrupted: Killer
#Instinct), player_boost_activity (its "boost_basic_power", or else "boost",
#ability, then its icons), the next card's player_boost_reveal, and at last
#the power's own event (attack_started / thwart_started), which adds the
#total. The power's script is the character's activity script meanwhile
#(add_boost, prevent boost_*). Returns true when the power waits for them
static func _add_player_boost_events(owner, power_script, power_name) -> bool:
	var villainous = owner.get_property("villainous", 0, true)
	if !villainous and !owner.next_boost_card_to_reveal():
		return false
	power_script.script_definition["boost"] = []
	power_script.script_definition["player_boost_power"] = power_name
	power_script.script_definition["player_boost_villainous"] = villainous
	owner.set_activity_script(power_script)
	_add_player_boost_step("player_boost_reveal", owner)
	return true

#Defense: a basic defender's boost cards (and Villainous), once the enemy's
#are resolved (GameData, EnemyAttackStatus.BOOST_CARDS). Its total is added
#to its DEF in enemy_attack_damage. Returns true when there is something to
#resolve
static func start_player_defense_boost(defender, attack_script) -> bool:
	#an ally's defense is not a basic power (only its attack and thwart are):
	#no Villainous boost card, no boost cards turned faceup (Black Cat)
	if defender.get_property("type_code", "") == "ally":
		return false
	var power_script = ScriptTask.new(defender, {"name": "defense", "tags": ["basic_defense"]}, defender, {})
	if !_add_player_boost_events(defender, power_script, "defense"):
		return false
	power_script.script_definition["attack_script"] = attack_script
	attack_script.script_definition["defender_boost_script"] = power_script
	return true

#the total of the boost cards of an attack's basic defender
static func defender_boost_total(attack_script) -> int:
	var power_script = attack_script.script_definition.get("defender_boost_script", null)
	if !power_script:
		return 0
	var total = 0
	for amount in power_script.script_definition.get("boost", []):
		total += amount
	return total

static func _add_player_boost_step(step_name, owner):
	var stack_event = SimplifiedStackScript.new({"name": step_name}, owner, owner, {})
	gameData.theStack.add_script(stack_event)

#the power's event, once its boost cards are resolved (as attack() and
#thwart() add it otherwise)
func _start_player_boosted_power(owner, power_script):
	var power_name = power_script.get_property("player_boost_power", "")
	var context_uid = gameData.theStack.add_context_and_script(power_name, power_script)
	if power_name == "attack":
		gameData.theStack.add_context_details(context_uid, {
			"attacker": owner,
			"amount": power_script.get_property("predicted_damage", 0),
		})
	power_script.script_definition["context_uid"] = context_uid

func _player_boost_trigger_details(owner, power_script, boost_card) -> Dictionary:
	var boost_icons = boost_card.get_property("boost", 0, true)
	return {
		"boost_amount" : boost_icons,
		"boost_icons": boost_icons,
		"tags": power_script.get_property(SP.KEY_TAGS, []),
		"player_boost_power": power_script.get_property("player_boost_power", ""),
		"attacker": owner,
	}

func player_boost_reveal(boost_script: ScriptTask) -> int:
	var owner = boost_script.owner
	var power_script = owner.activity_script
	if !power_script or !power_script.script_definition.has("player_boost_power"):
		return CFConst.ReturnCode.FAILED
	if (costs_dry_run()):
		return CFConst.ReturnCode.CHANGED
	#Villainous: "when this character uses a basic power, give it a boost card"
	if power_script.script_definition.get("player_boost_villainous", false):
		power_script.script_definition.erase("player_boost_villainous")
		owner.draw_boost_card()
	var boost_card = owner.next_boost_card_to_reveal()
	if !boost_card:
		var attack_script = power_script.get_property("attack_script", null)
		if attack_script:
			#defense: the enemy's attack goes on (GameData), with the total
			owner.activity_script = null
			gameData.set_latest_activity_script(attack_script)
		else:
			_start_player_boosted_power(owner, power_script)
		return CFConst.ReturnCode.CHANGED
	boost_card.set_is_faceup(true)
	boost_card.set_current_activation(power_script)
	power_script.script_definition["current_boost_card"] = boost_card
	scripting_bus.emit_signal_on_stack("boost_card_revealed", boost_card,
			_player_boost_trigger_details(owner, power_script, boost_card))
	_add_player_boost_step("player_boost_activity", owner)
	return CFConst.ReturnCode.CHANGED

func player_boost_activity(boost_script: ScriptTask) -> int:
	var owner = boost_script.owner
	var power_script = owner.activity_script
	if !power_script or !power_script.script_definition.has("player_boost_power"):
		return CFConst.ReturnCode.FAILED
	var script_definition = power_script.script_definition
	var boost_card = script_definition.get("current_boost_card", null)
	if !boost_card:
		return CFConst.ReturnCode.FAILED
	if (costs_dry_run()):
		return CFConst.ReturnCode.CHANGED
	var boost_trigger_details = _player_boost_trigger_details(owner, power_script, boost_card)

	#its ability, unless cancelled (prevent boost_ability: Killer Instinct).
	#It resolves now, without the stack: through the stack it would only run
	#after the next steps, once the power is over ("she gets +3 to that power")
	if !script_definition.get("cancel_current_boost_ability", false):
		var trigger = "boost_basic_power" if boost_card.retrieve_scripts("boost_basic_power") else "boost"
		var func_return = boost_card.execute_scripts_no_stack(boost_card, trigger, boost_trigger_details.duplicate())
		if func_return is GDScriptFunctionState && func_return.is_valid():
			yield(func_return, "completed")

	#its icons, unless cancelled (prevent boost_icons). A card the ability
	#moved away (shuffled into the Ninja deck) still counts its icons
	if !script_definition.get("cancel_current_boost_icons", false):
		var boost_amount = boost_card.get_property("boost", 0, true)
		if boost_amount:
			boost_card.hint("+" + str(boost_amount), Color8(100,255,150), {"position": "bottom_right"})
			script_definition["boost"].append(boost_amount)
	gameData.terminate_current_boost(power_script)

	scripting_bus.emit_signal_on_stack("boost_card_resolved", boost_card, boost_trigger_details)
	#the next boost card, or the power itself
	_add_player_boost_step("player_boost_reveal", owner)
	return CFConst.ReturnCode.CHANGED

#sum of the boost icons (and add_boost amounts) of a basic power
func _player_boost_total(power_script) -> int:
	if !power_script.script_definition.has("player_boost_power"):
		return 0
	var total = 0
	for amount in power_script.script_definition.get("boost", []):
		total += amount
	return total

#after the power, the boost cards still attached to the character are
#discarded (as an enemy's after its activation)
func _discard_player_boost_cards(owner, power_script):
	if !power_script.script_definition.has("player_boost_power"):
		return
	if owner.activity_script == power_script:
		owner.activity_script = null
	for boost_card in owner.get_boost_cards(CFConst.FLIP_STATUS.FACEUP):
		var discard_event = simple_discard_task(boost_card)
		gameData.theStack.add_script(discard_event)

#assigns defender to attack
#this only works if there isn't a defender chosen already,
#or if the defender was already the same as the one requested
# this happens when playing a defense event
func declare_defender(script: ScriptTask) -> int:
	script.script_definition["basic_defense"] = true
	return set_defender(script)
	
#assigns defender to attack
#this only works if there isn't a defender chosen already,
#or if the defender was already the same as the one requested
# this happens when playing a defense event
func set_defender(script: ScriptTask) -> int:
	if !script.subjects:
		return CFConst.ReturnCode.FAILED

	var attack_script = gameData.get_latest_activity_script()
	if !attack_script:
		return CFConst.ReturnCode.FAILED

	var defender = script.subjects[0]

	if (costs_dry_run()):
		if defender.get_property("cannot_defend", 0, true):
			return CFConst.ReturnCode.FAILED 
		#Taunt: only the attacked player's identity can defend (see
		#GameData.compute_potential_defenders)
		if attack_script.has_tag("other_characters_cannot_defend") \
				and defender != gameData.get_identity_card(gameData.get_current_activity_hero_target()):
			return CFConst.ReturnCode.FAILED
	
	if attack_script.subjects:
		if attack_script.subjects[0] != defender:
			return CFConst.ReturnCode.FAILED
		#an undefended attack against this character (its target, set by
		#enemy_attack_damage): it becomes the defender, at the time the
		#damage is dealt (Backflip). The attack is no longer undefended, so
		#"after you defend" responses trigger (Unflappable: defense_happened,
		#see receive_damage and attack_finished)
		if attack_script.has_tag("undefended") and !costs_dry_run():
			attack_script.script_definition["tags"].erase("undefended")
			attack_script.script_definition["chosen_defender"] = defender
			attack_script.script_definition["basic_defense"] = false
		return CFConst.ReturnCode.CHANGED

	if attack_script.script_definition.has("chosen_defender"):
		if attack_script.get_property("chosen_defender") != defender:
			return CFConst.ReturnCode.FAILED
		return CFConst.ReturnCode.CHANGED
		
	if costs_dry_run():
		return CFConst.ReturnCode.CHANGED
	
	#when no defender was previously set
	attack_script.script_definition["exhaust_defenders"] = script.get_property("exhaust_defenders",false)
	var is_basic_defense = script.get_property("basic_defense",false)
	if is_basic_defense:
		attack_script.subjects = [defender]
	else:
		attack_script.script_definition["chosen_defender"] = defender
		attack_script.script_definition["basic_defense"] = false
	
	return CFConst.ReturnCode.CHANGED
	


func enemy_attack_damage(_script: ScriptTask) -> int:
	var retcode: int = CFConst.ReturnCode.CHANGED

	var attacker = _script.owner

		
	var script = attacker.activity_script

	#merge potential changes from this script into the attacker's script
	transfer_default_damage_properties(_script, script)
	var target_friendly = _script.get_property("target")		
	var defender = script.subjects[0] if script.subjects else null
#	var defender_type = defender.get_property("type_code") if defender else ""
	
	

	if !target_friendly:
		target_friendly = gameData.get_current_target_hero()
	
#	var my_hero:Card = target_friendly.get_controller_hero_card()
	
	var amount = attacker.get_property("attack", 0)
	#no printed attack (e.g. Norman Osborn after Green Goblin flipped
	#mid-attack): the attack resolves with a base attack of 0 (official ruling)
	if amount == null:
		amount = 0
	var boost_data = script.get_property("boost", [])
	for boost_amount in boost_data:
		amount+= boost_amount	

	#attack_details contains a "log" of the attack event that will be send down
	#the line to add details to events (enemy_attack_happened, etc)
	var attack_details = {
		"total_attack": amount
	}

	var prevent = script.retrieve_integer_property("prevent_amount", 0)	
	if prevent:
		amount-= prevent
	
	amount = 0 if amount <0 else amount

			
	if defender:
#		if defender_type == "ally":
#			my_hero = defender.get_controller_hero_card()
		if script.has_tag("basic_defense"):
			var damage_reduction = defender.get_property("defense", 0)
			#its boost cards (start_player_defense_boost)
			damage_reduction += defender_boost_total(script)
			amount = max(amount-damage_reduction, 0)
			if damage_reduction and (amount == 0):
				gameData.play_sfx("hint_tough")	
	else:
		script.subjects.append(target_friendly)
		script.script_definition["tags"].append("undefended")
		
	script.script_definition["attack_details"] = attack_details
	
	#we want to send the damage even if zero, to trigger retaliate, etc...
	var script_modifications = {
		"additional_tags" : ["attack", "Scripted", "enemy_attack"],
	}
	_add_pre_receive_damage_on_stack (amount, script, script_modifications)
	
	return retcode


func _modify_script(script, modifications:Dictionary = {}, script_definition_replacement_mode = "add"):
		var output = duplicate_script(script)
		var modified_script_definition = modifications.get("script_definition", {})

		if (script_definition_replacement_mode == "add"):
			for k in modified_script_definition.keys():
				output.script_definition[k] = modified_script_definition[k]			
		else: #replace entirely
			output.script_definition = modified_script_definition

		var add_tags = modifications.get("additional_tags", [])
		if add_tags:
			output.script_definition["tags"] = add_tags_to_tags(script.get_property("tags", []), add_tags)
			
		output.set_subjects (modifications.get("subjects", output.subjects))
		output.owner =  modifications.get("owner", output.owner)	
		
		if modified_script_definition.has("name"):
			output.script_name = modified_script_definition["name"]
			
		return output

static func transfer_default_properties(from_script, to_script, properties):
	for additional_data in properties:
		if from_script.script_definition.has(additional_data):
			var type = typeof(from_script.script_definition[additional_data])
			match type:
				TYPE_DICTIONARY, TYPE_ARRAY:
					to_script.script_definition[additional_data] = from_script.script_definition[additional_data].duplicate()
				_:
					to_script.script_definition[additional_data] = from_script.script_definition[additional_data]

static func transfer_default_damage_properties(from_script, to_script):
	transfer_default_properties(from_script, to_script, CFConst.DAMAGE_TRANSFER_SCRIPT_PROPERTIES)

static func transfer_default_thwart_properties(from_script, to_script):
	transfer_default_properties(from_script, to_script, CFConst.THWART_TRANSFER_SCRIPT_PROPERTIES)


func _add_pre_receive_damage_on_stack(amount, original_script, modifications:Dictionary = {}):
		if !original_script:
			var definition = {
				"name": "deal_damage",
				"amount": 0
			}
			original_script = 	ScriptTask.new(owner, definition, owner, {})	
				
		var source = original_script.get_property("source", owner)

		var source_character = get_actual_action_source_from_script(original_script)
		
		var receive_damage_script_definition = {
			"name": "pre_receive_damage",
			"amount": amount,
			"source": source,
			"secondary_source": source,
			"actual_source": source_character,
			"tags": modifications.get("tags", original_script.get_property("tags", []))
		}


		
		modifications["script_definition"] =  receive_damage_script_definition	
		var receive_damage_script = _modify_script(original_script, modifications, "replace")
	
		transfer_default_damage_properties(original_script, receive_damage_script)
		
		var task_event = SimplifiedStackScript.new(receive_damage_script)
		gameData.theStack.add_script(task_event)			

func _add_receive_damage_on_stack(amount, original_script, modifications:Dictionary = {}):		
		var source = original_script.get_property("source", owner)
		var source_character = get_actual_action_source_from_script(original_script)
			
		var receive_damage_script_definition = {
			"name": "receive_damage",
			"amount": amount,
			"source": source,
			"secondary_source": source,
			"actual_source": source_character,			
			"tags": modifications.get("tags", original_script.get_property("tags", []))
		}
		
		modifications["script_definition"] =  receive_damage_script_definition	
		var receive_damage_script = _modify_script(original_script, modifications, "replace")
	
		transfer_default_damage_properties(original_script, receive_damage_script)
		
		var task_event = SimplifiedStackScript.new(receive_damage_script)
		gameData.theStack.add_script(task_event)	

func _add_remove_threat_on_stack(amount, original_script, modifications:Dictionary = {}):		
		var source = original_script.get_property("source", owner)

		var source_character = get_actual_action_source_from_script(original_script)
	
		var remove_threat_script_definition = {
			"name": "remove_threat",
			"amount": amount,
			"source": source,
			"secondary_source": source,
			"actual_source": source_character,
			"tags": modifications.get("tags", original_script.get_property("tags", []))
		}	
		
		
		modifications["script_definition"] =  remove_threat_script_definition	
		var remove_threat_script = _modify_script(original_script, modifications, "replace")
	
		transfer_default_thwart_properties(original_script, remove_threat_script)

	
		var task_event = SimplifiedStackScript.new(remove_threat_script)
		gameData.theStack.add_script(task_event)

func _add_receive_threat_on_stack(amount, original_script, modifications:Dictionary = {}):		
		var receive_threat_script_definition = {
			"name": "add_threat",
			"amount": amount,
		}
		modifications["script_definition"] =  receive_threat_script_definition	
		var receive_threat_script = _modify_script(original_script, modifications, "replace")
	
		var task_event = SimplifiedStackScript.new(receive_threat_script)
		task_event.add_log("created in WCScriptingEngine:_add_receive_threat_on_stack")
		gameData.theStack.add_script(task_event)

	
func consequential_damage(script: ScriptTask) -> int:	
	var retcode: int = CFConst.ReturnCode.OK
	
	var tags = script.get_property(SP.KEY_TAGS)
	if "skip_consequential_damage" in tags:
		return CFConst.ReturnCode.FAILED
		
	if (costs_dry_run()): #Shouldn't be allowed as a cost?
		return retcode

#	var tags = script.get_property(SP.KEY_TAGS, [])
#	if !("basic power" in tags):
#		return CFConst.ReturnCode.OK

	var owner = script.owner
	var damage = owner.get_property("attack_cost", 0, true)
	
	match script.script_name:
		"thwart", "remove_threat":
			damage = owner.get_property("thwart_cost",0, true)

	#skip the whole thing if no consequential damage
	if !damage:
		return CFConst.ReturnCode.OK

	var new_tags = ["consequential_damage"]
	#what it comes from (Group Assault, Rescue Operation: "prevent all
	#consequential damage each ally would take from attacking/thwarting")
	match script.script_name:
		"thwart", "remove_threat":
			new_tags.append("consequential_thwart")
		_:
			new_tags.append("consequential_attack")
	var additional_task := ScriptTask.new(
		script.owner,
		{"name": "pre_receive_damage", "amount" : damage, "subject" : "self", "tags" : new_tags}, 
		script.trigger_object,
		script.trigger_details)
	additional_task.set_subjects(script.owner)
	#additional_task.prime([], CFInt.RunType.NORMAL,0, []) #TODO gross
	#retcode = receive_damage(additional_task)	
	_add_pre_receive_damage_on_stack (damage, additional_task, {})	
	return CFConst.ReturnCode.CHANGED

func commit_scheme(script: ScriptTask):
	var retcode: int = CFConst.ReturnCode.CHANGED
			
	var owner = script.owner
	
	var main_scheme = gameData.find_main_scheme()
	#one main scheme per player: an engaged minion schemes against the main
	#scheme in its play area. The villain (no play area) schemes against
	#the main scheme of the player it activates against (find_main_scheme)
	if gameData.is_main_scheme_per_player() and owner.get_controller_hero_id() > 0:
		var my_schemes = gameData.get_main_schemes_for(owner)
		if my_schemes:
			main_scheme = my_schemes[0]
	if (!main_scheme):
		return CFConst.ReturnCode.FAILED

	if (costs_dry_run()): #Shouldn't be allowed as a cost?
		return retcode

	script.set_subjects ([main_scheme])
	if !script.has_tag("scheme"):
		script.script_definition["tags"].append("scheme")
		
	owner.set_activity_script(script)
	return retcode

func enemy_scheme_threat(_script: ScriptTask) -> int:
	var retcode: int = CFConst.ReturnCode.CHANGED

	var attacker = _script.owner
	#We retrieve the attacker's ongoing real attack script
	var script = attacker.activity_script

	var scheme_amount = attacker.get_property("scheme", 0)
	var boost_data = script.get_property("boost", [])
	for boost_amount in boost_data:
		scheme_amount+= boost_amount	
				
	var prevent = script.retrieve_integer_property("prevent_amount", 0)	
	if prevent:
		scheme_amount-= prevent
	
	scheme_amount = 0 if scheme_amount <0 else scheme_amount
	if !scheme_amount:
		if !costs_dry_run():
			attacker.scheme_threat_placed = 0
		return CFConst.ReturnCode.OK
	
	#psychic manipulation converts a "add threat" into "remove threat"
	if script.script_definition.has("amount_multiplier"):
		var multiplier = script.retrieve_integer_property("amount_multiplier", 0)
		scheme_amount *= multiplier	
		
	if costs_dry_run():
		return retcode

	#"the amount of threat placed by that activation" (Entrapment)
	attacker.scheme_threat_placed = max(scheme_amount, 0)
		
	var script_modifications = {
		"additional_tags" : ["scheme", "Scripted"],
	}
	if scheme_amount >=0:
		_add_receive_threat_on_stack (scheme_amount, script, script_modifications)
	else:
		_add_remove_threat_on_stack (-scheme_amount, script, script_modifications)
	attacker.set_activity_script(null)
	
	return retcode

func enemy_activates(script: ScriptTask) -> int:
	var retcode: int = CFConst.ReturnCode.CHANGED
	if !script.subjects:
		return CFConst.ReturnCode.FAILED
		
	if (costs_dry_run()): #Shouldn't be allowed as a cost?
		return retcode
	retcode = CFConst.ReturnCode.FAILED
	
	var target_hero_id = script.retrieve_integer_property("target_hero_id")
	if script.get_property("target_identity"):
		script.script_definition["search_both_sides"] = script.script_definition.get("search_both_sides", true)
		var target_identity = _find_target_identity(script)
		target_identity = target_identity[0] if target_identity else null
		target_hero_id = target_identity.get_controller_hero_id() if target_identity else 1				
	
	for card in script.subjects:
		retcode = CFConst.ReturnCode.CHANGED
		gameData.add_enemy_activation(card, "activate", script, target_hero_id)
	return retcode	

func enemy_schemes(script: ScriptTask) -> int:
	var retcode: int = CFConst.ReturnCode.CHANGED
	if (costs_dry_run()): #Shouldn't be allowed as a cost?
		return retcode
	retcode = CFConst.ReturnCode.FAILED
	#"resolve_first": see GameData.add_enemy_activation (Stealth: the scheme
	#replacing an attack resolves before the next enemy attacks)
	var resolve_first = script.get_property("resolve_first", false)
	for card in script.subjects:
		retcode = gameData.add_enemy_activation(card, "scheme", script, 0, resolve_first)
	return retcode	

func remove_threat(script: ScriptTask) -> int:
	var retcode: int = CFConst.ReturnCode.CHANGED
	
	if !script.subjects:
		return CFConst.ReturnCode.FAILED
	
	var any_has_threat = false
	for card in script.subjects:
		if !card.tokens:
			continue	
		if card.tokens.get_token_count("threat"):
			any_has_threat = true
			break

	if !any_has_threat:
		return CFConst.ReturnCode.FAILED
	
	if (costs_dry_run()): #Shouldn't be allowed as a cost?
		return retcode

	var amount = script.retrieve_integer_property("amount")

	var thwarter = get_actual_action_source_from_script(script)
	#fallback if null
	if !thwarter:
		thwarter = script.owner

	var tags: Array = script.get_property(SP.KEY_TAGS) 

	var context_increase = 0
	if "thwart" in tags:
		var context_uid = script.get_property("context_uid", 0)
		if context_uid:	
			gameData.theStack.add_context_details(context_uid, {"script_history": [script]})				
			context_increase = get_context_increase(context_uid, "remove_threat")

	amount += context_increase
	
	#some "increases" can be negative	
	if amount < 0:
		amount = 0		
	
	for card in script.subjects:
		var amount_removed = card.remove_threat(amount, script)
		if amount_removed:
			retcode = CFConst.ReturnCode.CHANGED

		if ("thwart" in tags):
			var context_uid = script.get_property("context_uid", 0)
			if context_uid:
				var context_details = {
					"thwarts": [
						{
							"actual_source": thwarter,
							"secondary_source": script.owner,
							"target": card,
							"amount": amount,
							"amount_removed": amount_removed,
							"tags": tags,
						}
					]
				}
				gameData.theStack.add_context_details(context_uid, context_details)			



		

	return retcode	

func thwart(script: ScriptTask) -> int:
	var retcode: int = CFConst.ReturnCode.CHANGED
	
	if !script.subjects:
		return CFConst.ReturnCode.FAILED

	var owner = get_actual_action_source_from_script(script)
	
	if owner.get_property("cannot_thwart", 0, true):
		return CFConst.ReturnCode.FAILED 	
	
	if (costs_dry_run()):
		return retcode	

	if (owner.is_confused()):
		owner.remove_confused()
		owner.hint("Confused!", Color8(240,110,255))
		return CFConst.ReturnCode.FAILED
		


	var new_script = duplicate_script(script)
	new_script.script_name = "thwart_started"
	new_script.script_definition["name"] = new_script.script_name
	new_script.script_definition["attacker"] = owner
	new_script.script_definition["actual_source"] = owner
	#
	# Hacks
	#
	# Below are a few things we do to massage the new script
	# I'm not always sure they make sense but they've been necessary to
	# get some tests to pass
	
	# this is logic copied from attack, not sure if needed
	new_script.trigger_details.erase("tags")
	#in some cases we precompute the damage because some cards
	#rely on the amount being calculated based on some conditions
	#of the board *before* the next event resolves.
	#for example Hawkeye's Sonic Arrow which checks if enemy is confused 
	if new_script.script_definition.has("amount"):
		var needs_precompute = false
		var def = new_script.script_definition["amount"]
		if typeof(def) == TYPE_DICTIONARY:
			if WCUtils.is_string_in_variant(def, "previous"):
				needs_precompute = true
		
		if needs_precompute:		
			new_script.script_definition["amount"] = script.retrieve_integer_property("amount")	
			for value in ["plus_amount", "multiplier_amount"]:
				new_script.script_definition.erase(value)
	#
	# END Hacks
	#		

	#boost cards of a player character: its thwart starts after them
	if script.has_tag("basic power") and !script.has_tag("collateral_thwart") \
			and _add_player_boost_events(owner, new_script, "thwart"):
		return retcode

	#context creation for multiple removal thwarts
	var context_uid = 0
	if !script.has_tag("collateral_thwart"):
		context_uid = gameData.theStack.add_context_and_script("thwart", new_script)
	else:
		var task_event = SimplifiedStackScript.new(new_script)
		gameData.theStack.add_script(task_event)		
		context_uid = gameData.theStack.get_context_event_uid("thwart")
	script.script_definition["context_uid"] = context_uid
	new_script.script_definition["context_uid"] = context_uid	
			
	return retcode		
	
func thwart_started(script: ScriptTask) -> int:
	var retcode: int = CFConst.ReturnCode.CHANGED

	var owner = get_actual_action_source_from_script(script)
	#we can provide a thwart amount in the script,
	#otherwise we use the thwart property if the script owner is a friendly character
	var amount = 0
	if script.script_definition.has("amount"):
		amount = script.retrieve_integer_property("amount")
	else:
		amount = owner.get_property("thwart", 0)
		if script.has_tag("basic power"):
			var subject = script.subjects[0] if script.subjects else null
			if subject and subject.get_property("assault", 0, true):
				amount = owner.get_property("attack", 0)

	if !amount:
		amount = 0
	#boost cards revealed for a basic power (player_boost_activity)
	amount += _player_boost_total(script)

	var context_increase = 0
	var context_uid = script.get_property("context_uid", 0)
	if context_uid:	
		gameData.theStack.add_context_details(context_uid, {"script_history": [script]})				
		context_increase = get_context_increase(context_uid, "thwart_started")
	
	amount += context_increase

	#some "increases" can be negative	
	if amount < 0:
		amount = 0	
	
	if (costs_dry_run()):
		return retcode	
	
	var tags = script.get_property("tags", [])
	_discard_player_boost_cards(owner, script)
	
	for card in script.subjects:
		var script_modifications = {
			"additional_tags" : ["thwart"],
			"subjects": [card],
		}			
		_add_remove_threat_on_stack(amount, script, script_modifications )
		retcode = CFConst.ReturnCode.CHANGED
	
		#emit signals if this was e.g. a thwart that bypassed patrol
		var patrol_check = SP.thwart_unpatroled( card, owner,script.owner, tags)
		if patrol_check:
			var signals = patrol_check.get("signals", [])
			if signals:
				card.hint("Bypassed!", Color8(50, 200, 50))
			for my_signal in signals:
				var details_target = my_signal["details"].get("target", null)
				if details_target:
					details_target.hint("Bypassed!", Color8(50, 200, 50))						
				scripting_bus.emit_signal_on_stack(my_signal["name"], my_signal["card"], my_signal["details"])
	

	return retcode	

#sends a user-created signal
func send_signal(script: ScriptTask) -> int:
	var user_signal = script.get_property("signal_name", "")
	if !user_signal:
		return CFConst.ReturnCod.FAILED
	
	if (costs_dry_run()):
		return CFConst.ReturnCode.CHANGED

	scripting_bus.add_card_signal(user_signal)

	scripting_bus.emit_signal_on_stack(user_signal, script.owner, script.script_definition )		
	return CFConst.ReturnCode.CHANGED
		
# Task for executing nested tasks
# This task will execute internal non-cost cripts accordin to its own
# nested cost instructions.
# Therefore if you set this task as a cost,
# it will modify the board, even if other costs of this script
# could not be paid.
# You can use [SP.KEY_ABORT_ON_COST_FAILURE](SP#KEY_ABORT_ON_COST_FAILURE)
# to control this behaviour better
func nested_script(script: ScriptTask) -> int:
	cfc.add_ongoing_process(self, "nested_script")
	var retcode : int = CFConst.ReturnCode.CHANGED
	var nested_task_list: Array = script.get_property(SP.KEY_NESTED_TASKS)
	
	var exec_config = {
		"trigger": "",
		"checksum": "nested_script",
		"rules": {},
		"action_name": "nested_script",
		"force_user_interaction_required": false
	}
	var trigger_details = script.trigger_details.duplicate()
	trigger_details.erase("network_prepaid")

	if script.prev_subjects:
		trigger_details["prev_subjects"] = script.prev_subjects

	var card = script.owner
	var sceng = card.execute_chosen_script(nested_task_list, script.trigger_object, trigger_details, CFInt.RunType.NORMAL, exec_config)
	if sceng is GDScriptFunctionState && sceng.is_valid():		
		yield(sceng,"completed")
		
	cfc.remove_ongoing_process(self, "nested_script")	

	return(retcode)

#Runs "nested_tasks" once for each subject of this task, one after the other.
#Inside the nested tasks, "trigger" is the current subject (e.g. "host":
#"trigger" in host_card, or "subject": "trigger"), and
#trigger_details["for_each_index"] its position (0, 1, ...).
#The subjects are found once, before the first run: what the nested tasks
#change on the board doesn't change the list.
#No subject (e.g. no minion engaged) is not a failure: nothing happens.
#Not usable as a cost.
#Example (Ice Blast): attach a set-aside Frostbite to each minion engaged
#with the chosen player
#	{
#		"name": "for_each",
#		"subject": "boardseek",
#		"subject_count": "all",
#		"filter_state_seek": ["group_enemies_previous_subject", "minion"],
#		"nested_tasks": [
#			{
#				"name": "host_card",
#				"host": "trigger",
#				"subject": "tutor",
#				"src_container": "set_aside",
#				"filter_state_tutor": ["Frostbite"]
#			}
#		]
#	}
func for_each(script: ScriptTask) -> int:
	if costs_dry_run():
		return CFConst.ReturnCode.CHANGED

	var nested_task_list: Array = script.get_property(SP.KEY_NESTED_TASKS)
	if !nested_task_list:
		return CFConst.ReturnCode.FAILED
	if !script.subjects:
		return CFConst.ReturnCode.OK

	cfc.add_ongoing_process(self, "for_each")
	var exec_config = {
		"trigger": "",
		"checksum": "for_each",
		"rules": {},
		"action_name": "for_each",
		"force_user_interaction_required": false
	}
	var trigger_details = script.trigger_details.duplicate()
	trigger_details.erase("network_prepaid")
	trigger_details.erase("action_name_id")

	var index = 0
	for subject in script.subjects.duplicate():
		if !is_instance_valid(subject):
			continue
		var details = trigger_details.duplicate()
		details["for_each_index"] = index
		index += 1
		#execute_chosen_script can modify the task definitions (tags):
		#each run gets its own copy
		var sceng = script.owner.execute_chosen_script(nested_task_list.duplicate(true),
				subject, details, CFInt.RunType.NORMAL, exec_config)
		while sceng is GDScriptFunctionState and sceng.is_valid():
			sceng = yield(sceng, "completed")

	cfc.remove_ongoing_process(self, "for_each")
	return CFConst.ReturnCode.CHANGED


func heal(script: ScriptTask) -> int:
	var retcode: int = CFConst.ReturnCode.FAILED
	if (costs_dry_run()):
		retcode = CFConst.ReturnCode.CHANGED
	
	if !script.subjects:
		return CFConst.ReturnCode.FAILED
	
	var amount = script.retrieve_integer_property("amount")	
	var set_to_mod = script.get_property("set_to_mod", false)
		
	for subject in script.subjects:
		if subject.get_property("cannot_be_healed_by_player_cards", 0, true):
			if script.owner.is_player_card(): 
				#if attempt to heal with a player card on a target that cannot,
				#fail for cost checks, skips this card for actual run
				if (costs_dry_run()):
					return CFConst.ReturnCode.FAILED	
				else:
					continue		
			
		if (costs_dry_run()): #healing as a cost can be used for "is_else" conditions, when saying "if no healing happened,..."
			#failed check above, we abort for a cost check
			if (!subject.can_heal(amount)):
				return CFConst.ReturnCode.FAILED #if at least one subject can't pay, we fail it
		else:		
			var result = subject.heal(amount, set_to_mod)
			if (result == CFConst.ReturnCode.CHANGED): #if at least one healing happened, the result is a change
				retcode = CFConst.ReturnCode.CHANGED

	return retcode

func cancel_current_encounter(script: ScriptTask) -> int:
	
	var current_encounter = gameData._current_encounter
	if ! current_encounter:
		return CFConst.ReturnCode.FAILED
	
	#villains and main schems cannot be canceled	
	var type_code = current_encounter.get_property("type_code")
	if type_code in ["villain", "leader", "main_scheme"]:
		return CFConst.ReturnCode.FAILED
	
	if (costs_dry_run()): #not allowed ?
		return CFConst.ReturnCode.CHANGED
			
	gameData.cancel_current_encounter()
	return CFConst.ReturnCode.CHANGED

func deal_encounter(script: ScriptTask) -> int:

	var retcode: int = CFConst.ReturnCode.FAILED
	
	if !script.subjects:
		return retcode


	if (costs_dry_run()): 
		return CFConst.ReturnCode.CHANGED

	var owner = script.owner
	var owner_hero_id = owner.get_controller_hero_id()

	#TODO
	#If not specified, Probably need to deal to the first player instead of hero #1
	if !owner_hero_id:
		owner_hero_id = gameData.first_player_hero_id()
	
	var immediate_reveal = script.script_definition.get("immediate_reveal", false)
	
	for subject in script.subjects:
		match subject.get_property("type_code", ""):
			"hero", "alter_ego": #subject is a hero, we deal them an encounter from the deck
				var amount = script.get_property("amount", 1)
				for i in amount:
					gameData.deal_one_encounter_to(subject.get_controller_hero_id(), immediate_reveal)
			_: #other uses cases, we assume that's the card we want to reveal
				var target_hero_id = script.get_property("target_hero_id", owner_hero_id)
				if script.get_property("target_identity"):
					var target_identity = _find_target_identity(script)
					if target_identity:
						target_identity = target_identity[0]
						target_hero_id = target_identity.get_controller_hero_id() if target_identity else 1				
				gameData.deal_one_encounter_to(target_hero_id, immediate_reveal, subject)
		
		retcode = CFConst.ReturnCode.CHANGED

	return retcode

#rotates a card to the next player
# cf The Crazy Gang
func rotate_next(script: ScriptTask) -> int:
	var retcode: int = CFConst.ReturnCode.CHANGED
			
	if !script.subjects:
		return CFConst.ReturnCode.FAILED
	
	if gameData.get_team_size() < 2:
		return CFConst.ReturnCode.FAILED
	


	if (costs_dry_run()): #not allowed ?
		return retcode	
	
	#1 is clockwise, -1 is counter clockwise
	var rotate_direction = script.get_property("direction", 1) 
	
	for subject in script.subjects:
		var current_controller_id = subject.get_controller_hero_id()
		#skip cards hat are not engaged with a player
		if !current_controller_id:
			continue
		var next_controller_id = current_controller_id + rotate_direction
		if  next_controller_id > gameData.get_team_size():
			next_controller_id = 1
		if  next_controller_id < 0:
			next_controller_id = gameData.get_team_size()			
		if subject.is_onbard():
			var current_grid_name = subject.get_grid_name()
			var new_grid_name = current_grid_name.replace(str(current_controller_id), str(next_controller_id))
			var grid: BoardPlacementGrid = cfc.NMAP.board.get_grid(new_grid_name)
			var slot: BoardPlacementSlot
			if grid:
				slot = grid.find_available_slot()			
				subject.move_to(cfc.NMAP.board, -1, slot)
				retcode = CFConst.ReturnCode.CHANGED	
		else:
			var current_pile_name = subject.get_parent().name.to_lower()
			var new_pile_name = current_pile_name.replace(str(current_controller_id), str(next_controller_id))
			subject.move_to(cfc.NMAP[new_pile_name])
	return retcode

# Task for executing scripts on subject cards.
# * Supports [KEY_IS_COST](ScriptProperties#KEY_IS_COST). If it is set, the cost check
#	will fail, if any of the target card's cost checks also fail.
# * Requires the following keys:
#	* [KEY_SUBJECT](ScriptProperties#KEY_SUBJECT)
# * Optionally uses the following keys:
#	* [KEY_REQUIRE_EXEC_STATE](ScriptProperties#KEY_REQUIRE_EXEC_STATE)
#	* [KEY_EXEC_TEMP_MOD_PROPERTIES](ScriptProperties#KEY_EXEC_TEMP_MOD_PROPERTIES)
#	* [KEY_EXEC_TEMP_MOD_COUNTERS](ScriptProperties#KEY_EXEC_TEMP_MOD_COUNTERS)
#	* [KEY_EXEC_TRIGGER](ScriptProperties#KEY_EXEC_TRIGGER)
func execute_scripts(script: ScriptTask) -> int:
	if costs_dry_run():
		return CFConst.ReturnCode.CHANGED
		
	cfc.add_ongoing_process(self)
	var retcode : int = CFConst.ReturnCode.CHANGED
	# If your subject is "self" make sure you know what you're doing
	# or you might end up in an inifinite loop

	var trigger_identity_id = 0
	var trigger_identity = script.get_property("trigger_identity", null)
	if trigger_identity:
		trigger_identity = script._local_find_subjects(0, CFInt.RunType.NORMAL, {"subject" : script.get_property("trigger_identity")})		
		if trigger_identity:
			trigger_identity = trigger_identity[0]
	if !trigger_identity:
		trigger_identity = script.owner.get_controller_hero_card()
	if trigger_identity:
		trigger_identity_id = trigger_identity.get_controller_hero_id()
	
	var _trigger_details = {
		"prev_subjects" : script.prev_subjects,
		"parent_script": script,
		"interrupt_parent_stack_uid": script.trigger_details.get("parent_stack_uid",0),
		"trigger_identity_id": trigger_identity_id, 
		"additional_tags": script.get_property(SP.KEY_TAGS)
	}
	var delayed = script.get_property("delayed", false)
	#"exec_as_self": each subject is its own trigger card, so its
	#"trigger": "self" scripts run, e.g. Elaborate Trap resolving the
	#When Defeated abilities of Trap! side schemes "as if you defeated it"
	var exec_as_self = script.get_property("exec_as_self", false)
	
	for card in script.subjects:
		var exec_trigger_card = card if exec_as_self else script.owner
		var requested_exec_state = script.get_property(SP.KEY_REQUIRE_EXEC_STATE)
		# If not specific exec_state has been requested
		# we execute whatever scripts of the state the card is currently in.
		if not requested_exec_state or requested_exec_state == card.get_state_exec():
			if delayed:
				gameData.add_script_to_execute(card, exec_trigger_card, script.get_property(SP.KEY_EXEC_TRIGGER), _trigger_details, run_type)
			else:
				var sceng = card.execute_scripts(
						exec_trigger_card,
						script.get_property(SP.KEY_EXEC_TRIGGER),
						_trigger_details, run_type)
				# We make sure we wait until the execution is finished
				# before cleaning out the temp properties/counters
				while sceng is GDScriptFunctionState and sceng.is_valid():
					sceng = yield(sceng, "completed")
				# Executing scripts on other cards need to noy only check their
				# own costs are possible, but the target cards as well
				# but only if the subject is explictly specified, such as
				# target. We don't want to play a card which will not affect its
				# explicit target, but we do want to be able to play a card
				# which, for example, tries to affect all cards on the table,
				# but none of them is actually affected.
				if sceng is GDScriptFunctionState:
					#I'm not sure why this happens, but when it does I consider the script as ok for now
					#clearly a bug, but...
					if !sceng.is_valid():
						var _tmp = 1
						cfc.remove_ongoing_process(self)
						return(retcode)
				if sceng and not sceng.can_all_costs_be_paid\
						and not script.get_property(SP.KEY_SUBJECT)\
						in [SP.KEY_SUBJECT_V_BOARDSEEK, SP.KEY_SUBJECT_V_TUTOR]:
					retcode = CFConst.ReturnCode.FAILED
	cfc.remove_ongoing_process(self)
	return(retcode)

func sequence(script: ScriptTask) -> int:
	var retcode: int = CFConst.ReturnCode.CHANGED

	var ability = script.get_property("sequence_ability", "")
	if !ability:
		return CFConst.ReturnCode.FAILED

	var count = 1
	if script.script_definition.has("count"):
		count = script.retrieve_integer_property("count")

	if !count:
		return CFConst.ReturnCode.FAILED
	
	#if we didn't explicitly pass a subject, we assume it's the script owner card
	if !script.subjects and !script.script_definition.has("subject"):
		script.subjects = [script.owner]
		
	if !script.subjects:
		return CFConst.ReturnCode.FAILED

	var at_least_one_valid_subject = false
	for subject in script.subjects:
		if subject.get_potential_scripts(ability):
			at_least_one_valid_subject = true
			break
	
	if !at_least_one_valid_subject:
		return 	CFConst.ReturnCode.FAILED	
				
	if (costs_dry_run()): #not allowed ?
		return retcode


	gameData.start_play_sequence(script.subjects, ability, script)


	
	return retcode	

#the player an encounter card is revealed to: in an "each player" script
#(_rules for_each_player), the player of the current pass
#(trigger_details override_hero_id), otherwise the controller of the card
#running the script. The Raft Breakout's setup (a main scheme, no
#controller) and Zola - 3 revealed every minion to the first player.
#Then the hero using an action of an encounter card (override_controller_id):
#The King's Gambit's Hero Action (a main scheme, no controller) revealed
#its minion to the villain's current target, not to the hero using it
static func _reveal_hero_id(script) -> int:
	var hero_id = cfc.ov_utils.script_override_hero_id(script.trigger_details)
	if hero_id:
		return hero_id
	return script.owner.get_controller_hero_id()

func reveal_encounter(script: ScriptTask) -> int:
	var retcode: int = CFConst.ReturnCode.CHANGED

	if script.script_definition.has("subject") and !script.subjects:
		return CFConst.ReturnCode.FAILED

	if (costs_dry_run()):
		return retcode
	var hero_id = _reveal_hero_id(script)
	
	#If we passed a subject card, that's what we try to reveal

	if script.subjects:
		gameData.deal_one_encounter_to(hero_id, true, script.subjects[0])
		return  CFConst.ReturnCode.CHANGED
	
	#else if there is a source container, we get the top card from that	
	var src_container = script.get_property(SP.KEY_SRC_CONTAINER)
	src_container = cfc.NMAP.get(src_container, null)
	if src_container:
		var card = src_container.get_top_card()
		if card:
			gameData.deal_one_encounter_to(hero_id, true, card)
			return  CFConst.ReturnCode.CHANGED
		return  CFConst.ReturnCode.FAILED
		
	#finally, if nothing is specified, we get a regular encounter from the
	#villain deck
	gameData.reveal_current_encounter(hero_id)

	return CFConst.ReturnCode.CHANGED

func reveal_encounters(script: ScriptTask) -> int:
	var retcode: int = CFConst.ReturnCode.CHANGED

	if !script.subjects:
		return CFConst.ReturnCode.FAILED

	if (costs_dry_run()): #not allowed ?
		return retcode
	var hero_id = _reveal_hero_id(script)
	
	for subject in script.subjects:
		gameData.deal_one_encounter_to(hero_id, true, subject)
	return  CFConst.ReturnCode.CHANGED
	
#"Skip the next villain phase" (Run Them to Ground): the round goes from the
#end of the player phase to its end. "amount": how many villain phases
#(default 1)
func skip_villain_phase(script: ScriptTask) -> int:
	var retcode: int = CFConst.ReturnCode.CHANGED
	if (costs_dry_run()):
		return retcode
	var amount = 1
	if script.script_definition.has("amount"):
		amount = script.retrieve_integer_property("amount")
	if amount <= 0:
		return CFConst.ReturnCode.FAILED
	gameData.skip_villain_phases += amount
	return retcode

func surge(script: ScriptTask) -> int:

	var retcode: int = CFConst.ReturnCode.CHANGED

	var amount = 1
	if script.script_definition.has("amount"):
		amount = script.retrieve_integer_property("amount")

	if !amount:
		return CFConst.ReturnCode.FAILED

	if (costs_dry_run()): #not allowed ?
		return retcode
	var owner = script.owner
	var hero_id = owner.get_controller_hero_id()
		
	for _i in amount:
		owner.hint("Surge", Color8(255,50,50))

		#update 08/2026: Surge now doesn't do an immediate reveal, per v1.8 rules
		#gameData.deal_one_encounter_to(hero_id, true)
		gameData.deal_one_encounter_to(hero_id)
	return CFConst.ReturnCode.CHANGED

func recovery(script: ScriptTask) -> int:
	var retcode: int = CFConst.ReturnCode.CHANGED
	
	if (costs_dry_run()):
		if owner.get_property("cannot_recover", 0, true):
			return CFConst.ReturnCode.FAILED 

		#if no damage, this action cannot be performed
		var found = false		
		for subject in script.subjects:
			if subject.get_sustained_damage():
				found = true
				break
		if !found:
			return CFConst.ReturnCode.FAILED

		return retcode	
			
	for subject in script.subjects: #should be really one subject only, generally
		var hero = subject
		
		hero.heal(hero.get_property("recover", 0))
		var signal_details = {}
		scripting_bus.emit_signal_on_stack("recovery_happened",  hero,  signal_details)

	return CFConst.ReturnCode.CHANGED


func victory(script: ScriptTask) -> int:
	if (costs_dry_run()):
		return CFConst.ReturnCode.CHANGED	
	
	gameData.victory("card_effect", script.owner)
	return CFConst.ReturnCode.CHANGED

func defeat(script: ScriptTask) -> int:
	if (costs_dry_run()):
		return CFConst.ReturnCode.CHANGED	
	
	gameData.defeat("card_effect", script.owner)
	return CFConst.ReturnCode.CHANGED	

func flip_doublesided_card(script: ScriptTask) -> int:	
	var subjects = []

	if !script.subjects and !script.script_definition.has("subject"):
		script.subjects = [script.owner]
		
	for subject in script.subjects:
		if subject.get_property("cannot_flip", 0, true):
			continue
		subjects.append(subject)

	if (!subjects):	
		return CFConst.ReturnCode.FAILED
	
	if (costs_dry_run()):
		return CFConst.ReturnCode.CHANGED
	
	for subject in subjects:
		subject.flip_doublesided_card()
	
	return CFConst.ReturnCode.CHANGED


func change_secondary_form(script: ScriptTask) -> int:	
	var retcode = CFConst.ReturnCode.CHANGED
	if !script.subjects:
		return CFConst.ReturnCode.FAILED
		

	var hero = null
	var my_hero_id = get_hero_id_from_script(script)
	if my_hero_id:
		hero = gameData.get_identity_card(my_hero_id)	
			
	var new_form = script.subjects[0] #the form to change to
		
	var family = new_form.get_property("form_family", "")
	if !family:
		return CFConst.ReturnCode.FAILED

	#get current form if any
	var current_form = cfc.NMAP.board.find_card_by_property("form_family", family, my_hero_id)
	
	if current_form == new_form:
		#no change
		return CFConst.ReturnCode.OK

	var signal_details = {
		"before": "",
		"after": new_form.canonical_name,
		"form_family": family,
	}
	
	if current_form and current_form.get_card_back_code() == new_form.canonical_id:
		#if this is a double sided card (e.g. shadowcat),
		#we flip the card				
		script.subjects = [current_form]
		retcode = flip_doublesided_card(script)
	else:
		#otherwise (e.g. Spectrum), we exchange cards
		if costs_dry_run():
			return CFConst.ReturnCode.CHANGED
				
		#remove current form card
		if current_form:
			signal_details["before"] =  current_form.canonical_name		
			current_form.move_to(cfc.NMAP["set_aside"])
		
		move_card_to_board(script)
		#new_form.move_to(cfc.NMAP.board)

	if costs_dry_run():
		return retcode
	
	if retcode == CFConst.ReturnCode.CHANGED:
		scripting_bus.emit_signal_on_stack("identity_changed_form", hero, signal_details)	

	return retcode
		
					
func change_form(script: ScriptTask) -> int:

	var form_family:String = script.get_property("form_family", "")
	if form_family:
		return change_secondary_form(script)

	var tags: Array = script.get_property(SP.KEY_TAGS)
	var is_manual = "player_initiated" in tags
	
	if !script.subjects and !script.script_definition.has("subject"):
		script.set_subjects(_get_identity_from_script(script))

	var to_card = script.get_property("change_to", "").replace("#", "")
	
	for subject in script.subjects: #should be really one subject only, generally
		var character = subject

			
		var to_card_id = to_card
		match to_card_id:
			"other_hero_form":
				var found = false
				var card_set_code = character.get_property("card_set_code", "")
				if !card_set_code:
					return CFConst.ReturnCode.FAILED
				var set_cards = cfc.cards_by_set.get(card_set_code, [])
				for card_data in set_cards:
					if card_data["type_code"] == "hero" and card_data["_code"]!= character.canonical_id:
						to_card_id = card_data["_code"]
						found  = true
						break
				if !found:
					return CFConst.ReturnCode.FAILED	
			"alter_ego":
				#can't change from alter_ego to alter_ego
				if character.is_alter_ego_form():
					return CFConst.ReturnCode.FAILED
				to_card_id = ""	
			"hero":
				#can't change from hero to hero
				if character.is_hero_form():
					return CFConst.ReturnCode.FAILED
				to_card_id = ""	
			_:
				if to_card_id.begins_with("trait_"):
					var found = false	
					var card_set_code = character.get_property("card_set_code", "")
					if !card_set_code:
						return CFConst.ReturnCode.FAILED
					var set_cards = cfc.cards_by_set.get(card_set_code, [])
					for card_data in set_cards:
						if card_data["Name"] == character.canonical_name and card_data["_code"]!= character.canonical_id:
							if card_data.get(to_card_id, 0):
								to_card_id = card_data["_code"]
								found  = true
								break
					if !found:
						return CFConst.ReturnCode.FAILED						
					
		#todo check that subject is indeed a hero
		if !character.can_change_form(is_manual, to_card_id):
			return CFConst.ReturnCode.FAILED
		
		if (!costs_dry_run()):
			var result = character.change_form(is_manual, to_card_id)
			if result:
				scripting_bus.emit_signal_on_stack("card_changed_form", result, {})	
	

	return CFConst.ReturnCode.CHANGED

func swap_card(script: ScriptTask) -> int:
	if !script.subjects and !script.script_definition.has("subject"):
		script.set_subjects(script.owner)

	var to_card = script.get_property("change_to", "").replace("#", "")
	
	if costs_dry_run():
		return CFConst.ReturnCode.CHANGED
	
	for subject in script.subjects: #should be really one subject only, generally		
		var to_card_id = to_card
		cfc.NMAP.board.swap_card(subject, to_card_id)


	return CFConst.ReturnCode.CHANGED
		
func move_to_player_zone(script: ScriptTask) -> int:
	var retcode: int = CFConst.ReturnCode.CHANGED
	
	if !script.subjects:
		return CFConst.ReturnCode.FAILED
		
	if (costs_dry_run()):
		return retcode

	var this_card = get_action_owner_from_script(script)
	
	for subject in script.subjects:
		retcode = CFConst.ReturnCode.FAILED
		var hero = subject
		if hero == this_card.get_controller_hero_card() and this_card.is_onboard():
			continue
		#Get expected zone
		var type_code:String = this_card.get_property("type_code", "")
		var grid_name = CFConst.TYPECODE_TO_GRID.get(type_code, "")
		if !grid_name:
			var _error = 1
			retcode = CFConst.ReturnCode.FAILED	
			continue
		grid_name += str(hero.get_owner_hero_id())
		var grid: BoardPlacementGrid = cfc.NMAP.board.get_grid(grid_name)
		var slot: BoardPlacementSlot
		if grid:
			slot = grid.find_available_slot()			
			this_card.move_to(cfc.NMAP.board, -1, slot)
			retcode = CFConst.ReturnCode.CHANGED	

	return retcode

#temporarily change controller id of a card
#useful for obligations
func change_controller_hero(script:ScriptTask) -> int:
	var retcode: int = CFConst.ReturnCode.CHANGED
	if (costs_dry_run()): #Shouldn't be allowed as a cost?
		return retcode
	
	var new_controller_id = 0;
		
	var target_identity = script.get_property("target_identity", "")
	if (typeof(target_identity) == TYPE_STRING):
		var new_hero = cfc.NMAP.board.find_card_by_name(target_identity, true)
		if new_hero:
			new_controller_id = new_hero.get_controller_hero_id()
	else:
		#not supported yet
		retcode = CFConst.ReturnCode.FAILED
	
	if new_controller_id <= 0:
		retcode = CFConst.ReturnCode.FAILED
	else:
		for card in script.subjects:
			card.set_controller_hero_id(new_controller_id, true)
		retcode = CFConst.ReturnCode.CHANGED
		
	return retcode	

func remove_card_from_game (script:ScriptTask) -> int:
	var retcode: int = CFConst.ReturnCode.CHANGED
	
	if !script.subjects:
		return CFConst.ReturnCode.FAILED
	
	if (costs_dry_run()): #Shouldn't be allowed as a cost?
		return retcode
		
	for card in script.subjects:
		gameData.remove_from_game(card)
	
	return retcode

func engage_nemesis (script:ScriptTask) -> int:
	script.script_definition["put_into_play_only"] = true
	return reveal_nemesis(script)

func get_nemesis_data(script:ScriptTask):
	var my_hero_card = _get_identity_from_script(script)
	var nemesis_data = my_hero_card.get_nemesis_data()	

	var my_nemesis = []
	var my_nemesis_scheme = null
	var other_nemesis_cards = []	

	var src_containers = script.get_property("src_container", "set_aside")
	if typeof(src_containers) == TYPE_STRING:
		src_containers = [src_containers]
	
	#we retrieved all of our nemesis cards in game and now filter them by container
	#there has to be a more efficient way to do this
	for src_container in src_containers:
		for card in cfc.NMAP[src_container].get_all_cards():		
				if card in nemesis_data["nemesis"]:
					my_nemesis.append(card)
				elif card == nemesis_data["nemesis_scheme"]:
					my_nemesis_scheme = card
				elif card in nemesis_data["nemesis_other"]:
					other_nemesis_cards.append(card)	
	return {
		"nemesis":my_nemesis,
		"nemesis_scheme":my_nemesis_scheme,
		"nemesis_other":other_nemesis_cards
	}	

func reveal_nemesis (script:ScriptTask) -> int:
	var retcode: int = CFConst.ReturnCode.CHANGED
	if (costs_dry_run()):
		#as a cost, it fails if the nemesis minion can't be found, so that
		#an "is_else" alternative runs (Endgame, Unrelenting Hate: "if you
		#cannot find it, find an Underling minion")
		if script.is_cost and !get_nemesis_data(script)["nemesis"]:
			return CFConst.ReturnCode.FAILED
		return retcode

	var do_surge = false
	var nemesis_data = get_nemesis_data(script)
	var my_nemesis = nemesis_data["nemesis"]	

	var my_hero_card = _get_identity_from_script(script)
	var my_hero_id = my_hero_card.get_controller_hero_id()	

	var put_into_play_only = script.get_property("put_into_play_only", false)
	
	if (my_nemesis):
		if put_into_play_only:
			#engaged with the hero: put into play in their enemies grid.
			#move_card_to_container has no destination for this (no
			#dest_container: FAILED, the nemesis stayed where it was)
			script.set_subjects(my_nemesis)
			var backup = script.script_definition.duplicate()
			script.script_definition.name = "move_card_to_board"
			script.script_definition[SP.KEY_GRID_NAME] = "enemies" + str(my_hero_id)
			retcode = move_card_to_board(script)
			script.script_definition = backup
		else:
			for card in my_nemesis:	
				gameData.deal_one_encounter_to(my_hero_id, true, card)	
	else:
		do_surge = script.get_property("surge_on_failure", false)

	
	if (do_surge):
		return surge(script)

	return retcode	

func reveal_nemesis_scheme (script:ScriptTask) -> int:
	var retcode: int = CFConst.ReturnCode.CHANGED
	if (costs_dry_run()): #Shouldn't be allowed as a cost?
		return retcode	
	
	var nemesis_data = get_nemesis_data(script)
	var my_nemesis_scheme = nemesis_data["nemesis_scheme"]	
	var put_into_play_only = script.get_property("put_into_play_only", false)
		
	if (my_nemesis_scheme):
		var scheme_script = {
				"name": "deal_encounter",
				"immediate_reveal": true
		}		

		if put_into_play_only:
			scheme_script  = {
				"name": "move_card_to_board",
			}		
		var scheme_task = ScriptTask.new(script.owner, scheme_script, script.owner, {})	
		scheme_task.set_subjects([my_nemesis_scheme])
		var task_event = SimplifiedStackScript.new(scheme_task)		
		gameData.theStack.add_script(task_event)	
	
	return retcode

func shuffle_nemesis_other (script:ScriptTask) -> int:
	var retcode: int = CFConst.ReturnCode.CHANGED
	if (costs_dry_run()): #Shouldn't be allowed as a cost?
		return retcode	
	
	var nemesis_data = get_nemesis_data(script)
	var other_nemesis_cards = nemesis_data["nemesis_other"]	
			
	if other_nemesis_cards:
		var other_script = {
				"name": "shuffle_card_into_container",
				"dest_container": "deck_villain"
		}	
		var other_task = ScriptTask.new(script.owner, other_script, script.owner, {})	
		other_task.set_subjects(other_nemesis_cards)
		var task_event = SimplifiedStackScript.new(other_task)		
		gameData.theStack.add_script(task_event)	
	


	return retcode	

#action can only be played during player turn, while nothing is on the stack
#interrupt can be played pretty much anytime
#resource can only be used to pay for something
const _tags_to_tags: = {
	"hero_action" : ["hero_form", "action_ability"],
	"hero_interrupt": ["hero_form", "interrupt_ability"],
	"hero_response": ["hero_form", "interrupt_ability"],	
	"hero_resource": ["hero_form", "resource_ability"],
	"alter_ego_action": ["alter_ego_form", "action_ability"], 
	"alter_ego_interrupt": ["alter_ego_form", "interrupt_ability"], 
	"alter_ego_response": ["alter_ego_form", "interrupt_ability"],	
	"alter_ego_resource": ["alter_ego_form", "resource_ability"],
	"as_action": ["action_ability"] 	
}

#used only as a cost, checks a series of constraints to see if a card can be played or not
func constraints(script: ScriptTask) -> int:
	var details = script.script_definition.duplicate(true)
	var detail_overrides = {
		"tags": script.get_property(SP.KEY_TAGS)		
	}
	for key in detail_overrides:
		details[key] = detail_overrides[key]
		
	return script_constraints(script.owner, details, script)

static func script_constraints(subject, params, script = null) -> int:
	var retcode = CFConst.ReturnCode.CHANGED	
	

	var this_card = subject
	var my_hero_id = this_card.get_controller_hero_id()
	#a card used by another hero than its controller (an encounter card's
	#action, _authority_override): that hero's form, phase...
	if script and typeof(script) == TYPE_OBJECT and "trigger_details" in script:
		var override_hero_id = cfc.ov_utils.script_override_hero_id(script.trigger_details)
		if override_hero_id:
			my_hero_id = override_hero_id
	if !my_hero_id:
		#trying to activate on a villain card
		my_hero_id = gameData.get_current_local_hero_id()
	
		
	var my_hero_card = gameData.get_identity_card(my_hero_id)
	
	if !my_hero_card:
		cfc.LOG("{scriptEngine}{error}: missing hero card in constraints check")
		cfc.LOG_DICT(params)
	
	var _tags: Array = params.get(SP.KEY_TAGS, [])
	
	if "ignore_constraints" in _tags:
		return CFConst.ReturnCode.CHANGED

	#a card that is never played by itself, with the reason shown to the
	#player (focused card): "unplayable": "You don't play this card..."
	#(Photographic Reflexes). Contradicting tags (hero_form + alter_ego_form)
	#used to do it, and showed the wrong form as the reason
	var unplayable = params.get("unplayable", "")
	if unplayable:
		subject.cant_pay_cost_report("unplayable", str(unplayable))
		return CFConst.ReturnCode.FAILED
	
	var tags = []
	for i in range (_tags.size()):
		if _tags_to_tags.has(_tags[i]):
			tags += _tags_to_tags[_tags[i]]
		else:
			tags.append(_tags[i])
	
	for tag in tags:
		var negative = false
		if tag.begins_with("!"):
			tag = tag.substr(1)
			negative = true
			#TODO support negative for all use cases
		match tag:
			"hero_form" :
				if !my_hero_card or !my_hero_card.is_hero_form():
					subject.cant_pay_cost_report("identity", "Must be in hero form")
					return CFConst.ReturnCode.FAILED
			"alter_ego_form":
				if !my_hero_card or !my_hero_card.is_alter_ego_form():
					subject.cant_pay_cost_report("identity", "Must be in alter-ego form")
					return CFConst.ReturnCode.FAILED
			"action_ability":
				if gameData.phaseContainer.current_step != CFConst.PHASE_STEP.PLAYER_TURN:
					return 	CFConst.ReturnCode.FAILED
				if cfc.is_modal_event_ongoing():
					return 	CFConst.ReturnCode.FAILED
				if gameData.is_interrupt_mode():
					return 	CFConst.ReturnCode.FAILED
				if gameData.get_sequence_scripts(true):
					return 	CFConst.ReturnCode.FAILED
			"villain_phase":
				if !gameData.phaseContainer.is_villain_phase():
					return CFConst.ReturnCode.FAILED
			"first_player":
				var first_player_id = gameData.first_player_hero_id()
				if !gameData.can_i_play_this_hero(first_player_id):
					return 	CFConst.ReturnCode.FAILED
				if 	my_hero_id != first_player_id:
					gameData.select_current_playing_hero(first_player_id)
			"defense_ability":
				#once a player resolves a defense labeled ability during an enemy attack,
				#other players cannot resolve defense-labelled abilities for that same attack
				#this is checked here, by ensuring that there isn't a defender set for the attack,
				#or, if a defender is set, they are controlled by me
				#this works because any defense ability that resolves will forcefully set
				#my hero as defender if no other defender is set yet
				var defender = gameData.get_attack_defender()
				if defender and defender.get_controller_hero_id() != my_hero_id:
					return 	CFConst.ReturnCode.FAILED			
					
		for trait in ["attack", "defense", "thwart"]:
			if tag == trait + "_ability":			
				if my_hero_card and my_hero_card.get_property("cannot_" + trait, 0, true):
					return 	CFConst.ReturnCode.FAILED
		
		if tag.begins_with("PHASE_"):
			var actual_tag =  tag.replace("PHASE_", "")
			if actual_tag in PhaseContainer.StepStrings:
				if negative:
					if actual_tag == gameData.phaseContainer.get_current_phase_name():
						return 	CFConst.ReturnCode.FAILED
				elif actual_tag != gameData.phaseContainer.get_current_phase_name():
					return 	CFConst.ReturnCode.FAILED	
	
	var board:Board = cfc.NMAP.board
	#a card that cannot enter play (CardTemplate.cannot_enter_play)
	if params.get("can_enter_play", false) and this_card.cannot_enter_play():
		return CFConst.ReturnCode.FAILED
	#Max per player rule to play
	var max_per_hero = params.get("max_per_hero", 0)
	if max_per_hero:
		var already_in_play = board.count_card_per_player_in_play(this_card, my_hero_id)
		if already_in_play >= max_per_hero:
			return 	CFConst.ReturnCode.FAILED			

	#Max per player rule to play with "play under any player's control"
	var max_per_hero_any = params.get("max_per_hero_any", 0)
	if max_per_hero_any:
		var is_team_restriction = this_card.get_property("trait_team", 0, true)
		if is_team_restriction:
			var count = 0
			for i in gameData.get_team_size():
				var hero_id = i + 1
				var card_exists = cfc.NMAP.board.find_card_by_property("trait_team", 1, hero_id)
				if card_exists:	
					count += 1
			if count >= gameData.get_team_size():
				return 	CFConst.ReturnCode.FAILED
		else:	
			var already_in_play = cfc.NMAP.board.count_card_per_player_in_play(this_card)
			if already_in_play >= max_per_hero_any * gameData.get_team_size():
				return 	CFConst.ReturnCode.FAILED		

	#Max per phase rule to play
	var max_per_phase = params.get("max_per_phase", 0)
	if max_per_phase:
		var count = 0 
		var played_this_phase = gameData.get_cards_played_this_phase()
		for card in played_this_phase:
			if this_card.canonical_name == card.canonical_name:
				count += 1
				if count >= max_per_phase:
					return 	CFConst.ReturnCode.FAILED	

	#Max per round rule to play
	var max_per_round = params.get("max_per_round", 0)
	if max_per_round:
		var count = 0 
		var played_this_round = gameData.get_cards_played_this_round()
		for card in played_this_round:
			if this_card.canonical_name == card.canonical_name:
				count += 1
				if count >= max_per_round:
					return 	CFConst.ReturnCode.FAILED	


	var teamup = params.get("team_up", [])
	if teamup:
		for identity_name in teamup:
			var title = identity_name.to_lower()
			var subtitle = ""
			if "/" in title:
				var both = title.split("/")
				title = both[0]
				subtitle = both[1]
			if subtitle:
				var my_card = null
				var all_cards = board.get_all_cards()
				#search by full name first 
				for card in all_cards:
					if !card.considered_in_play():
						continue						
					var team_up_data = WCUtils.team_up_data(card)
					if !team_up_data:
						continue
					if team_up_data["subtitle"]:
						if team_up_data["subtitle"] == subtitle and team_up_data["title"] == title:
							my_card = card
							break
					else:
						if team_up_data["title"] == subtitle or team_up_data["title"] == title:
							my_card = card							
							break	
				if !my_card:
					return 	CFConst.ReturnCode.FAILED	
			else:
				#legacy case, most of the cases
				var my_card = board.find_card_by_name(title) #TODO this should be only ally/identity
				if !my_card:
					return 	CFConst.ReturnCode.FAILED
				if !my_card.considered_in_play():
					return 	CFConst.ReturnCode.FAILED		


	var constraints: Array = params.get("constraints", [])
	for constraint in constraints:
		var result = cfc.ov_utils.func_name_run(this_card, constraint["func_name"], constraint["func_params"], script)
		if !result:
			return CFConst.ReturnCode.FAILED

	return retcode

#one main scheme per player (Protection Racket): an acceleration token that
#would be placed on a main scheme is placed near the villain instead
#(it counts for each main scheme, see GameData.villain_threat)
func mod_tokens(script: ScriptTask) -> int:
	if gameData.is_main_scheme_per_player() \
			and script.get_property(SP.KEY_TOKEN_NAME, "") == "acceleration" \
			and gameData.get_villain():
		var new_subjects = []
		var redirected = false
		for subject in script.subjects:
			if subject.get_property("type_code", "") == "main_scheme":
				subject = gameData.get_villain()
				redirected = true
			if !(subject in new_subjects):
				new_subjects.append(subject)
		if redirected:
			script.set_subjects(new_subjects)
	return .mod_tokens(script)

func temporary_effect(script:ScriptTask) -> int:
	var retcode: int = CFConst.ReturnCode.CHANGED
	if (costs_dry_run()): #Shouldn't be allowed as a cost?
		return retcode

	var temporary_script = script.get_property("effect", {})
	var end_condition = script.get_property("end_condition", "")


	gameData.theGameObserver.add_script(script, temporary_script, end_condition)

	if temporary_script.has("alterants"):
		cfc.flush_cache(true)
	
	return retcode


func add_script(script: ScriptTask) -> int:
	var retcode: int = CFConst.ReturnCode.CHANGED
	if (costs_dry_run()): #Shouldn't be allowed as a cost?
		return retcode

	var subscript = script.get_property("script", {})
	var fetch_script = script.get_property("fetch_script", {})
	var end_condition = script.get_property("end_condition", "")
	var start_condition = script.get_property("start_condition", "")
	var subjects = script.subjects
		
	var this_card = script.owner
	var my_hero_id = this_card.get_controller_hero_id()
	
	for subject in subjects:
		if fetch_script:
			var fetched_script_path = fetch_script["script_path"]
			if fetched_script_path.begins_with("*/"):
				var seek_state = fetched_script_path.substr(2)
				var fetched_scripts = subject.retrieve_scripts_by_state(seek_state)
				var new_state = fetch_script["replace_to_state"]
				for key in fetched_scripts:
					var fetched_script = fetched_scripts[key]
					if new_state != seek_state:
						fetched_script[new_state] = fetched_script[seek_state]
						fetched_script.erase(seek_state)
						if fetched_script.has("is_optional_" + seek_state):
							fetched_script["is_optional_" + new_state] = fetched_script["is_optional_" + seek_state]
						subscript[key] = fetched_script						
			else:
				var fetched_script = subject.retrieve_script_by_path()
				subscript = fetch_script["result"]
				subscript = WCUtils.search_and_replace (subscript, "__fetched_script__", fetched_script, true)
		if start_condition:
			var new_script = {
				#very specific stuff here to make it work with Threat or Menace.
				#might need tobe more clever ultimately
				start_condition: {
					"board": [
						{
							"name": "add_script",
							"script": subscript,
							"subject": "self"
						}
					]
				}
			}
			#notably here the end condition is "start_condition"
			#we're telling the GameObserver to add a script that will itself add a subscript when the start
			#condition is triggered, then delete itself
			var subscript_id = subject.add_extra_script( new_script, my_hero_id)
			if (end_condition):
					gameData.theGameObserver.add_script_removal_effect(script, subject, subscript_id, end_condition)
			
			#gameData.theGameObserver.add_script(script, new_script, start_condition)
		else:		
			var subscript_id = subject.add_extra_script( subscript, my_hero_id)
			if (end_condition):
					gameData.theGameObserver.add_script_removal_effect(script, subject, subscript_id, end_condition)

	if subscript.has("alterants"):
		cfc.flush_cache(true)
	
	
	return retcode		

func remove_card_script(script: ScriptTask) -> int:
	var retcode: int = CFConst.ReturnCode.CHANGED
	if (costs_dry_run()): #Shouldn't be allowed as a cost?
		return retcode

	var script_trigger = script.get_property("script_trigger", "")
	if !script_trigger:
		return CFConst.ReturnCode.FAILED
	
	for subject in script.subjects:
		var uid_to_remove = 0
		for uid in 	subject.extra_scripts:
			var def = subject.extra_scripts[uid]["script_definition"]
			if def and typeof(def) == TYPE_DICTIONARY:
				if def.has(script_trigger):
					uid_to_remove = uid
					break

		if uid_to_remove: 
			subject.remove_extra_script(uid_to_remove)
	
	
	return retcode

func message(script: ScriptTask) -> int:
	var message = script.script_definition["message"]
	var msg_dialog:AcceptDialog = AcceptDialog.new()
	msg_dialog.window_title = message
	cfc.NMAP.board.add_child(msg_dialog)
	msg_dialog.popup_centered()	
	
	return CFConst.ReturnCode.OK

#returns the source of a given script action
#in most cases this is the script owner (the card which executes the script)
#but there are exceptions
static func get_action_owner_from_script(script:ScriptTask):
	var action_owner_desc = script.get_property("action_owner", null)

	if !action_owner_desc:
		return script.owner

	if typeof(action_owner_desc) == TYPE_OBJECT:
		#calculated in another cycle already
		return action_owner_desc

	if typeof(action_owner_desc) == TYPE_STRING:
		action_owner_desc = { "subject" : action_owner_desc }

	var action_owners = script._local_find_subjects(0, CFInt.RunType.NORMAL, action_owner_desc)		
	if !action_owners:
		return null
	return action_owners[0]


#returns thecurrent hero id based on a script.
#typically that's the hero associated to the script owner
#the cards matching the script's "target_identity": a subject name
#("first_player", "previous"...) or a whole subject definition (Mister Fish:
#{"subject": "boardseek", "sort_by": ..., "filter_state_seek": ...}). The
#definition used to be wrapped as {"subject": <definition>}: nothing was
#found, and Mister Fish stayed with the player who revealed him
static func _find_target_identity(script) -> Array:
	var target_identity = script.get_property("target_identity")
	if typeof(target_identity) == TYPE_ARRAY:
		#already computed in a previous cycle?
		return target_identity
	var overrides = {"subject": target_identity}
	if typeof(target_identity) == TYPE_DICTIONARY and target_identity.has("subject"):
		overrides = target_identity.duplicate()
	var result = script._local_find_subjects(0, CFInt.RunType.NORMAL, overrides)
	if typeof(result) != TYPE_ARRAY:
		return [result] if result else []
	return result

static func get_hero_id_from_script(script):
	var this_card = script.owner
	var my_hero_id = this_card.get_controller_hero_id()
	if !my_hero_id:
		my_hero_id = gameData.get_currently_acting_identity_id()
		
	return my_hero_id	
	
#returns thecurrent hero card based on a script.
#typically that's the hero associated to the script owner
static func _get_identity_from_script(script):
	var my_hero_id = get_hero_id_from_script(script)
	if my_hero_id:
		var my_hero_card = gameData.get_identity_card(my_hero_id)	
		return my_hero_card
	return null

#returns the action source based on a a script
static func get_actual_action_source_from_script(script):
	var owner = script.owner
	
	var type = owner.get_property("type_code", "")
	if type in CFConst.CONSIDERED_AS_ACTION_OWNER:
		return owner
		
	#not considered as an action owner, we need to dig deeper
	
	#if upgrades are attached to an action owner card, that card is the action owner
	# see "You" section in FFG Rules 
	if type == "upgrade":
		var current_host = owner.current_host_card
		if current_host:
			var host_type = current_host.get_property("type_code", "")
			if host_type in CFConst.CONSIDERED_AS_ACTION_OWNER:
				return current_host
	
	#else we return the hero who owns the script
	return _get_identity_from_script(script)		
	
	
static func duplicate_script(script):
	var result = ScriptTask.new(script.owner, script.script_definition, script.trigger_object, script.trigger_details)
	result.trigger = script.trigger
	
	if (script.subjects):
		result.set_subjects(script.subjects.duplicate())

	result.is_primed = script.is_primed
	result.is_valid = script.is_valid

	result.requested_subjects = script.requested_subjects

	if (script.prev_subjects):
		result.prev_subjects = script.prev_subjects.duplicate()

	result.is_accepted = script.is_accepted
	result.is_skipped = script.is_skipped
	if (script.process_result):
		result.process_result = script.process_result.duplicate
	
	return result

static func indirect_damage_script_definition(amount, controller_hero_id, filter_state_seek = {}):
	if !filter_state_seek:
		filter_state_seek = [
		{
			"filter_group": "group_friendly" + str(controller_hero_id)
		}
	]

	return	{
		"name": "deal_damage",
		"amount": 1,
		"subject": "boardseek",
		"abort_on_cost_failure": true,
		"subject_count": "all",
		"selection_count": amount,
		"selection_type": "as_much_as_possible",
		"selection_what_to_count": "assign_indirect_damage",
		"needs_selection": true,
		"filter_state_seek": filter_state_seek,
		"tags": ["indirect_damage"]
	}

# Extendable function to perform extra checks on the script
# according to game logic
func _pre_task_prime(script: ScriptTask, prev_subjects:= []) -> void:
	if script.prev_subjects:
		prev_subjects = script.prev_subjects
	
	script.script_definition = cfc.ov_utils.static_pre_task_prime(script.script_definition, script.owner, script, prev_subjects)



	

	
static func get_zone_basename(zone_name):
	if !zone_name:
		return ""
	if zone_name.ends_with("_villain"):
		return zone_name.replace("_villain", "")
	
	var last_char = zone_name[-1]  # Get last character
	if last_char.is_valid_integer():
		return zone_name.replace(last_char, "")	
		
	return zone_name
