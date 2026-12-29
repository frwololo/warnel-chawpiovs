# SP stands for "ScriptProperties".
#
# This dummy class exists to allow games to extend 
# the core [ScriptProperties] class provided by CGF, with their own requirements.
# 
# This is particularly useful when needing to adjust filters for the game's needs.
class_name SP
extends ScriptProperties

# A demonstration filter setup. If you specify this value in your
# card script definition for a filter, then it will look for the same key
# in the trigger dictionary. If it does not, or the value does not match
# then it will consider this trigger invalid for execution.
#TODO delete
const FILTER_DEMONSTRATION = "is_demonstration"

const KEY_SUBJECT_V_HOST := "host"
const KEY_SUBJECT_V_MY_HERO := "my_hero"
const KEY_SUBJECT_V_MY_ALTER_EGO := "my_alter_ego"
const KEY_SUBJECT_V_MY_IDENTITY := "my_identity"
const KEY_SUBJECT_V_MY_NEMESIS := "my_nemesis"
const KEY_SUBJECT_V_A_IDENTITY := "identity_"
const KEY_SUBJECT_V_VILLAIN := "villain"
const KEY_SUBJECT_V_MAIN_SCHEME := "main_scheme"
#discard cards from the top of src_container until one matches
#filter_state_discard_until (it is discarded too) or the container runs out.
#The matching card is then the subject "discard_until_found"
const KEY_SUBJECT_V_DISCARD_UNTIL := "discard_until"
const KEY_SUBJECT_V_DISCARD_UNTIL_FOUND := "discard_until_found"
const KEY_SUBJECT_CURRENT_ACTIVATION_ENEMY:= "current_activation_enemy"
const KEY_SUBJECT_CURRENT_ACTIVATION_TARGET:= "current_activation_target"
const KEY_SUBJECT_CURRENT_HERO_TARGET:= "current_hero_target"
const KEY_SUBJECT_EVENT_SOURCE_HERO:= "event_source_hero"
const KEY_SUBJECT_V_ATTACHMENTS:= "attachments"
const KEY_SUBJECT_V_CARDS_PLAYED_THIS_PHASE:= "cards_played_this_phase"
const KEY_SUBJECT_V_CARDS_PLAYED_THIS_ROUND:= "cards_played_this_round"
const KEY_ATTACHMENTS_HOST:= "attachments_host"

const FILTER_HOST_OF := "filter_is_host_of"
const FILTER_HOSTED_BY  := "filter_is_hosted_by"
const FILTER_INCLUDED_IN  := "filter_is_included_in"
const FILTER_SAME_CONTROLLER := "filter_same_controller"
const FILTER_PLAYER_CARD := "filter_player_card"
const FILTER_CONTROLLER_NAME := "filter_controller_name"
const FILTER_SHARES_A_TITLE := "filter_shares_a_title_with_card_in_play"
const FILTER_EVENT_SOURCE:= "filter_event_source"
const FILTER_SOURCE_CONTROLLED_BY := "filter_source_controlled_by"
const FILTER_SHARES_TRAIT_WITH_IDENTITY := "filter_shares_trait_with_identity"
const FILTER_EXHAUSTED := "filter_is_exhausted"
const FILTER_MAX_PER_HERO := "filter_max_per_hero"
const FILTER_MAX_PER_HOST := "filter_max_per_host"
const FILTER_FUNC := "filter_func"

const TRIGGER_TARGET_HERO = "target_hero"
const TRIGGER_SUBJECT = "trigger_subject"

#stack subjects
const KEY_SUBJECT_V_CURRENT_ACTIVATION := "current_activation"
const KEY_SUBJECT_V_CURRENT_ATTACK := "current_attack"
const KEY_SUBJECT_V_CURRENT_ATTACKER := "current_attacker"
const KEY_SUBJECT_V_INTERUPTED_EVENT := "interrupted_event"

# This call has been setup to call the original, and allow futher extension
# simply create new filter
static func filter_trigger(
		card_scripts,
		trigger_card,
		owner_card,
		trigger_details) -> bool:
			
	#historically this function was not checking for the is_boost and the check was performed somewhere
	#else. We enforce a similar pattern here
	var validity_options = {
		"ignore_boost_check": true,
		"trigger_details": trigger_details
	}
	# The trigger's own filters (task, property name, tags...) first: they
	# are cheap, and the card filters can read properties themselves. An
	# "attack" alterant filtering on get_remaining_damage (Righteous Purpose)
	# read the card's health, whose alterants ran that filter again before
	# seeing it wasn't about health: stack overflow
	var is_valid := .filter_trigger_no_validity_check(card_scripts,
		trigger_card,
		owner_card,
		trigger_details)

	if !is_valid:
		return false

	if !check_validity(trigger_card, card_scripts, "trigger", owner_card, validity_options):
		return false
		
	if !check_validity(owner_card, card_scripts, "self", owner_card, validity_options):
		return false			
	# Here we check that the trigger matches the _request_ for trigger
	# A trigger which requires "another" card, should not trigger
	# when itself causes the effect.
	# For example, a card which rotates itself whenever another card
	# is rotated, should not automatically rotate when itself rotates.
	if !subject_matches(trigger_card, card_scripts.get("trigger"), owner_card):
		return false

	# Card Host filter checks
	if card_scripts.get(FILTER_HOST_OF):
		if !check_host_filter(trigger_card,owner_card,card_scripts.get(FILTER_HOST_OF)):
			return false

	if card_scripts.get(FILTER_HOSTED_BY):
		if !check_hosted_by_filter(trigger_card,owner_card,card_scripts.get(FILTER_HOSTED_BY)):
			return false

	if card_scripts.get(FILTER_INCLUDED_IN):
		if !check_included_in_filter(trigger_card,owner_card,card_scripts.get(FILTER_INCLUDED_IN)):
			return false

	# Same Controller filter check
	if card_scripts.get(FILTER_SAME_CONTROLLER) \
			and !check_same_controller_filter(trigger_card,owner_card,card_scripts.get(FILTER_SAME_CONTROLLER),
				_played_by_hero_id(trigger_card, trigger_details)):
		return false

	# Player Card filter check
	if card_scripts.get(FILTER_PLAYER_CARD) \
			and !check_player_card_filter(trigger_card,owner_card,card_scripts.get(FILTER_PLAYER_CARD)):
		return false
		
	if card_scripts.get("filter_" + TRIGGER_TARGET_HERO):
		var expected_hero = _get_subjects_simplified(card_scripts.get("filter_" + TRIGGER_TARGET_HERO), owner_card)
		var actual_target = find_hero_by_name(trigger_details.get(TRIGGER_TARGET_HERO))
		if expected_hero != actual_target:
			return false		

	if card_scripts.get(TRIGGER_SUBJECT):
		match card_scripts.get(TRIGGER_SUBJECT):
			"self":
				var subjects = trigger_details.get("subjects", [])
				if !(owner_card in (subjects)):
					return false
			_: 
				return false

	if card_scripts.get(FILTER_SOURCE_CONTROLLED_BY) \
			and !check_source_controlled_by_filter(trigger_card,owner_card,trigger_details, card_scripts.get(FILTER_SOURCE_CONTROLLED_BY)):
		return false	

	if card_scripts.get(FILTER_SHARES_TRAIT_WITH_IDENTITY) \
			and !check_trigger_shares_trait_with_identity(trigger_card,owner_card,trigger_details):
		return false	
		
	if card_scripts.get(FILTER_EVENT_SOURCE) \
			and !check_filter_event_source(trigger_card,owner_card,trigger_details, card_scripts.get(FILTER_EVENT_SOURCE)):
		return false	
	
	for key in card_scripts:
		if key.ends_with("_same_as_identity"):
			var property = key.replace("filter_", "").replace("_same_as_identity", "")
			if !check_trigger_shares_property_with_identity(trigger_card,owner_card,property):
				return false

	return true

static func find_hero_by_name(hero_name):
	return cfc.NMAP.board.find_card_by_name(hero_name, false, false, {"type_code": "hero"})
	
static func subject_matches(card, string_value, owner_card):
	if !string_value:
		return true
			
	match string_value:			
		"another":
			if card == owner_card:
				return false		
		_:
			#anything else we try to compare it to the found subject(s)
			var potential_matches = _get_subjects_simplified(string_value, owner_card)
			if typeof(potential_matches) == TYPE_ARRAY:
				return card in potential_matches
			else:
				return card == potential_matches		
	return true

static func _get_subjects_simplified(string_value, owner_card):
	if !string_value:
		return null

	if string_value.begins_with("identity_"):
		var hero_id = int(string_value.substr(9))
		return gameData.get_identity_card(hero_id)

	var res = owner_card.script_variables.get(string_value, null)
	if res and typeof(res) == TYPE_ARRAY:
		return res.duplicate()
		
	match string_value:
		KEY_SUBJECT_V_MY_HERO:
			var my_identity = owner_card.get_controller_hero_card()
			if !my_identity:
				return null
			if !my_identity.is_hero_form():
				return null
			return my_identity
		KEY_SUBJECT_V_MY_IDENTITY:
			#todo there should be a difference here, need to work it out
			return owner_card.get_controller_hero_card()	
		KEY_SUBJECT_V_MY_NEMESIS:
			return owner_card.get_nemesis_minions()						
		KEY_SUBJECT_V_VILLAIN:
			return gameData.get_villains()
		KEY_SUBJECT_V_CURRENT_ATTACKER:
			var attacker = gameData.theStack.get_context_details("attack", "attacker")
			if attacker:
				return attacker
		KEY_SUBJECT_CURRENT_HERO_TARGET:
			return gameData.get_identity_card(gameData.get_current_activity_hero_target())											
		KEY_SUBJECT_V_MAIN_SCHEME:
			return gameData.get_main_schemes()
		"self":
			return owner_card
		"first_player":
			return gameData.get_first_player()			
		"host":
			return owner_card.current_host_card			
		_:
			if string_value.begins_with("group_"):
				return cfc.get_tree().get_nodes_in_group(string_value)
			#anything else we try to find a card by that name on the board
			return cfc.NMAP.board.find_card_by_name(string_value)

static func check_trigger_shares_property_with_identity(trigger_card,owner_card,property) -> bool:
	if !is_instance_valid(trigger_card): return false
	if !is_instance_valid(owner_card): return false

	var identity = owner_card.get_controller_hero_card()
	if  !is_instance_valid(identity): return false
	
	var value1 = str(trigger_card.get_property(property, "", true)).to_lower()
	var value2 = str(identity.get_property(property, "", true)).to_lower()
	
	return value1 == value2

static func check_trigger_shares_trait_with_identity(trigger_card,owner_card,_trigger_details) -> bool:
	if !is_instance_valid(trigger_card): return false
	if !is_instance_valid(owner_card): return false

	var identity = owner_card.get_controller_hero_card()
	if  !is_instance_valid(identity): return false

	var trigger_traits = trigger_card.get_all_traits()	
	var identity_traits = identity.get_all_traits()
	for trait in trigger_traits:
		if identity_traits.has(trait):
			return true
	return false
				
# Returns true if owner_card is attached to a card matching host_description
#a description starting with "!" negates the check (Wingman: "another ally":
#"filter_is_host_of": "!self", the trigger is not the card hosting this one)
static func check_host_filter(trigger_card, owner_card, host_description : String) -> bool:
	if host_description.begins_with("!"):
		return !check_host_filter(trigger_card, owner_card, host_description.substr(1))
	if !is_instance_valid(trigger_card): return false
	if !is_instance_valid(owner_card): return false
	
	var expected_hosts = _get_subjects_simplified(host_description, trigger_card)
	if typeof(expected_hosts) != TYPE_ARRAY:
		expected_hosts = [expected_hosts]	
		
	if owner_card.current_host_card in expected_hosts:
		return true
	
	return false
	
static func check_hosted_by_filter(trigger_card, owner_card, host_description : String) -> bool:
	return check_host_filter(owner_card, trigger_card, host_description) 	

# Returns true if the trigger is included in a variable of the owner, false otherwise
static func check_included_in_filter(trigger_card, owner_card, variable_name : String) -> bool:
	if !is_instance_valid(trigger_card): return false
	if !is_instance_valid(owner_card): return false
	
	if !owner_card.script_variables:
		return false
		
	var res = owner_card.script_variables.get(variable_name, null)
	if !res:
		return false
		
	match typeof(res):
		TYPE_ARRAY:
			if trigger_card in res:
				return true
			else:
				return false
		_:
			return false		

# Returns true if the trigger and the owner belong to the same hero, false otherwise
static func check_source_controlled_by_filter(_trigger_card, owner_card, trigger_details, expected_controller) -> bool:
	var source = trigger_details.get("source", null)
	if guidMaster.is_guid(source):
		source = guidMaster.get_object_by_guid(source)
	
	if !is_instance_valid(source):
		return false
		
	#unfortunately "source" is overused and can sometimes be used to designate a container name
	if typeof(source) != TYPE_OBJECT: 
		return false
		
	match expected_controller:
		"my_hero":
			var controller_hero_id = source.get_controller_hero_id()
			if controller_hero_id == owner_card.get_controller_hero_id():
				return true
			return false
		#any player's card (an encounter card's ability any player may
		#trigger: Rescue Captives "after you defeat a Sentinel minion")
		"any_hero":
			return source.get_controller_hero_id() > 0
		_: #not implemented
			pass
	return false

# Returns true if
static func check_filter_event_source(_trigger_card, owner_card, trigger_details, _expected_event_source) -> bool:
	var source = trigger_details.get("source", null)
	if guidMaster.is_guid(source):
		source = guidMaster.get_object_by_guid(source)
		
	if !source:
		return false	

	#unfortunately "source" is overused and can sometimes be used to designate a container name
	if typeof(source) != TYPE_OBJECT: 
		return false
		
	match _expected_event_source:
		"self":
			if source == owner_card:
				return true
			return false
		"my_hero":
			if source == owner_card.get_controller_hero_card():
				return true
			return false			
		_: #not implemented
			pass
	return false	
	
# Returns true if the trigger and the owner belong to the same hero, false otherwise
#trigger_controller_id: the controller to compare with instead of the
#card's current one (0: the card's), see _played_by_hero_id
static func check_same_controller_filter(trigger_card, owner_card, true_false : bool, trigger_controller_id := 0) -> bool:
	if !trigger_controller_id:
		trigger_controller_id = trigger_card.get_controller_hero_id()
	var same_controller: bool = (owner_card.get_controller_hero_id() == trigger_controller_id)
	if (same_controller and true_false): return true
	if ((not same_controller) and (not true_false)): return true
	return false

#"card_played" (and "<type>_played") on this card: the player who played it.
#A response can be offered after the card's controller changed (Echo's Watch
#and Learn makes an event another player played hers when she tucks it):
#"after you play an event" (Echo's Katana) is about the player who played it
static func _played_by_hero_id(_trigger_card, trigger_details) -> int:
	if typeof(trigger_details) != TYPE_DICTIONARY:
		return 0
	if !trigger_details.has("played_by_hero_id"):
		return 0
	return int(trigger_details.get("played_by_hero_id", 0))

# Returns true if the trigger is a player card, flase otherwise
static func check_player_card_filter(trigger_card, _owner_card, true_false : bool) -> bool:
	var is_player_card: bool = (trigger_card.get_property("type_code") in CFConst.PLAYER_CARD_TYPES)
	if (is_player_card and true_false): return true
	if ((not is_player_card) and (not true_false)): return true
	return false
	
# Returns true if the trigger' and the owner belong to the same hero, false otherwises controller name matches the filter'
static func check_controller_name_filter(trigger_card, _owner_card, expected_name: String) -> bool:
	var hero_controller = trigger_card.get_controller_hero_card()
	if !hero_controller:
		return false
	var shortname = hero_controller.get_property("shortname", "").to_lower()
	expected_name = expected_name.to_lower()
	return (shortname == expected_name)
	
# Returns true if the trigger' shares a title
static func check_shares_title_filter(trigger_card, _owner_card, true_false : bool) -> bool:
	var shares_title_with_card_in_play = cfc.NMAP.board.unique_card_in_play(trigger_card)
	if (shares_title_with_card_in_play and true_false): return true
	if ((not shares_title_with_card_in_play) and (not true_false)): return true
	return false

#checks if owner_card already exists equal_or_more than max_value times
# under the control 
# of target_card's hero id
static func check_max_per_hero(target_card, max_value, owner_card) -> bool:
	var hero_id = target_card.get_controller_hero_id()
	
	var is_team_restriction = owner_card.get_property("trait_team", 0, true)
	
	var count
	if is_team_restriction:
		var card_exists = cfc.NMAP.board.find_card_by_property("trait_team", 1, hero_id)
		if card_exists:
			#TODO fix hack here, we make it max even if max is more than 1
			count = max_value
	else:
		count = cfc.NMAP.board.count_card_per_player_in_play(owner_card, hero_id, true)
	
	if count >= max_value:
		return false
	return true

#checks if target_card already hosts equal_or_more than max_value a card named like owner_card
static func check_max_per_host(target_card, max_value, owner_card) -> bool:
	if !max_value:
		return true
		
	var attachments = target_card.attachments
	var is_training_restriction = owner_card.get_property("trait_training", 0, true)
	var count = 0
	for card in attachments:
		if card == owner_card:
			var _error = 1
			continue
		if is_training_restriction:
			if card.get_property("trait_training", 0, true):
				count+=1
		else:
			if card.get_unique_name() == owner_card.get_unique_name():
				count+=1
	if count >= max_value:
		return false
	return true

static func check_func_filter(card, owner_card, filter_details) -> bool:
	var func_name = filter_details["func_name"]
	var func_params = filter_details.get("func_params", {})
			
	var check = cfc.ov_utils.dummy_func_name_run(owner_card, card, func_name, func_params)
	return check	

static func check_attachment_validity(host, hosted):
	if host.get_property("cannot_have_attachments", 0, true):
		return false

	if host.get_property("cannot_have_upgrade_attachments", 0, true):
		if hosted.get_property("type_code", "") == "upgrade":
			return false	

	if host.get_property("cannot_have_player_card_attachments", 0, true):
		if hosted.is_player_card():
			return false	
			
	return true	

static func can_be_thwarted(card, thwarting_card, tags = []) -> bool:
	
	if card.get_property("cannot_be_thwarted", 0, true):
		return false
		
	var action_character = thwarting_card.get_action_character() if thwarting_card else null
	if action_character:
		var type_code = card.get_property("type_code", "")		
		#cannot thwart side schemes
		if action_character.get_property("cannot_thwart_" + type_code, 0, true):
			return false	
					
	#thwart is patroled and cannot proceed
	if !thwart_unpatroled(card, action_character, thwarting_card, tags):
		return false	
		
	return true

static func thwart_unpatroled(card, action_character, owner_card, tags = []):
	var result = {
		"result": "ok",
		"signals": [] 
	}		
	var bypass_patrol = action_character.get_property("bypass_patrol", 0, true) if action_character else 0		
	bypass_patrol = bypass_patrol or ("bypass_patrol" in tags)
	#check for special patrol condition	on thwart	
	if card in gameData.get_main_schemes():
		var all_cards = cfc.NMAP.board.get_all_cards()
		if owner_card:		
			var hero_id = owner_card.get_controller_hero_id()
			if hero_id:
				all_cards =  cfc.NMAP.board.get_enemies_engaged_with(hero_id)
		for other_card in all_cards:
			if other_card == card:
				continue
			if other_card.get_property("patrol", 0, true) and other_card.is_faceup: #TODO better way to ignore face down cards?
				if card in other_card.get_active_main_schemes(): #last verification to make sure that the patrol card considers this main scheme as an active main scheme
					if bypass_patrol:
						result["signals"].append({
							"name": "bypass_patrol_happened",
							"card": action_character,
							"details": {"target": other_card}
						})						
					else:
						return false
	return result

static func can_be_attacked(card, attacking_card) -> bool:
	var owner_card = attacking_card
	if card.get_property("cannot_be_attacked", 0, true):
		return false
				
	var action_character = owner_card.get_action_character() if owner_card else null					
	if action_character:
		#Check for "can only attack this card" restriction (e.g. Encased in Ice)	
		var can_only_attack =  action_character.get_property("can_only_attack_card", "")
		if can_only_attack:
			var valid_targets = _get_subjects_simplified(can_only_attack, action_character)
			if not card in valid_targets:
				return false
		
		var type_code = card.get_property("type_code", "")		
		if action_character.get_property("cannot_attack_" + type_code, 0, true):
			return false
		
	#attack is guarded and cannot proceed
	var guard_status = attack_guarded_status(card, action_character, owner_card)
	if guard_status.get("is_guarded", false):
		return false
		
	return true		
#returns false if attack is blocked by guard, a dictionary with details otherwise
static func attack_guarded_status(card, action_character, owner_card): # , card_scripts, type := "trigger", owner_card = null):
	var result = {
		"is_guarded": false,
		"signals": [] 
	}
	var bypass_guard = action_character.get_property("bypass_guard", 0, true) if action_character else 0
	#check for "Guard" keyword			
	if card in gameData.get_villains():
		var all_cards = cfc.NMAP.board.get_all_cards()
		
		#guard_all keyword
		for other_card in all_cards:
			if other_card == card:
				continue
			if other_card.get_property("guard_all", 0, true) and other_card.is_faceup: #TODO better way to ignore face down cards?
				result["is_guarded"] = other_card
				return result
		
		#guard keyword				
		if owner_card:		
			var hero_id = owner_card.get_controller_hero_id()
			if hero_id:
				all_cards =  cfc.NMAP.board.get_enemies_engaged_with(hero_id)
		for other_card in all_cards:
			if other_card == card:
				continue
			if other_card.get_property("guard", 0, true) and !other_card.get_property("cannot_guard", 0, true) and other_card.is_faceup : #TODO better way to ignore face down cards?
				if other_card.is_card_type("villain"):
					#if another villain has "guard" and I don't have it myself,
					#it means that other villain is protecting me
					if !card.get_property("guard", 0, true) or (card.get_property("cannot_guard", 0, true)):
						result["is_guarded"] = other_card
						return result
				else:
					if bypass_guard:
						result["signals"].append({
							"name": "bypass_guard_happened",
							"card": action_character,
							"details": {"target": other_card}
						})
					else:
						result["is_guarded"] = other_card
						return result
	return result	
#Age of Apocalypse: cards in the mission area "cannot be affected by card
#abilities unless the ability refers to the mission area". A card in the
#mission area is a valid subject only for a script mentioning the mission
#(group_mission_*, mission_* tasks or tags), for its own scripts, or to
#attach an upgrade to it (players may attach upgrades to allies there)
static func mission_area_allows(card, card_scripts, _type, owner_card) -> bool:
	if !card.is_in_group("group_mission"):
		return true
	if card == owner_card:
		return true
	if !is_instance_valid(owner_card):
		return false
		
	#If the card is attached to a card in mission area, its effects apply(upgrades can be attached)	
	if owner_card.current_host_card == card:
		return true
	if card_scripts.get("name", "") == "attach_to_card" and owner_card.is_card_type("upgrade"):
		return true
	
	#cards that directly target the mission area are ok	
	return to_json(card_scripts).find("mission") != -1

# Check if the card is a valid subject or trigger, according to its state.
static func check_validity(card, card_scripts, type := "trigger", owner_card = null, options:= {}) -> bool:
	#for legacy reasons, if the passed card is null, we consider the card valid
	if !is_instance_valid(card):
		return true
		
	var is_valid = .check_validity(card, card_scripts, type, owner_card)
	if (!is_valid):
		return is_valid

	var tags = card_scripts.get("tags", [])
	var script_name = card_scripts.get("name", "")

	if !mission_area_allows(card, card_scripts, type, owner_card):
		return false

	if card_scripts.get("exclude_unique_rule", false):
		if cfc.NMAP.board.unique_card_in_play(card):
			return false

	#more complex handling of validity for some cards that define additional filters
	#attempt to avoid inifinite loop here
	if options.get("trigger_details", {}).get("_trigger") != "is_valid_target_filters":
		var validity_extra_scripts = card.get_potential_scripts("is_valid_target_filters") 
		if validity_extra_scripts:
			var found = false
			for key in [script_name] + tags:
				if validity_extra_scripts.has(key):
					validity_extra_scripts = validity_extra_scripts[key]
					found = true
					break
					
			if found:
				var source_validity_script = validity_extra_scripts.get("source_condition", {})
				if source_validity_script and !check_func_filter(owner_card,owner_card,source_validity_script):
					return false			
		if owner_card and (owner_card != card):
			#(owner_card != card) test above is to always allow the card itself to enable its own scripts
			#I'm not really sure why I need this but otherwise it prevents even adding a given script to the card itself
			var action_character = owner_card.get_action_character() if owner_card else null
			if action_character:
				validity_extra_scripts = action_character.get_potential_scripts("is_valid_target_filters") 
				if validity_extra_scripts:
					var found = false
					for key in [script_name] + tags:
						if validity_extra_scripts.has(key):
							validity_extra_scripts = validity_extra_scripts[key]
							found = true
							break
							
					if found:
						var target_validity_script = validity_extra_scripts.get("target_condition", {})
						if target_validity_script and !check_func_filter(card,action_character,target_validity_script):
							return false	

	var type_code = card.get_property("type_code", "")
	
	#For certain effects,
	#permanent cards cannot be targeted by cards of a different set code
	#this is a hardcoded blacklist approach for now. Not great but...
	#the type check here is annoying, but I've had time where heroes would trigger a reaction that targeted something else but couldn't procced
	if gameData._game_started:
		if type in ["subject", "tutor", "seek", "index"]:
			var needs_permanent_check = card.get_property("permanent", 0) or card.get_property("cannot_leave_play_from_abilities", 0)
			# heroes and alter ego also cannot be moved, discard, etc...
			if type_code in ["hero", "alter_ego"] and card.is_onboard(): 
				needs_permanent_check = true
				
			if needs_permanent_check:
				var check_required = false
				if script_name in ["move_card_to_container", "discard", "shuffle_card_into_container", "tuck_under_card", "tuck_card_under_me"]:
					check_required = true
				if script_name in ["attach_to_card", "host_card", "move_card_to_board"]:
					if "facedown" in tags:
						check_required = true
						
				if check_required:
					# "cannot_leave_play_from_abilities" use case:
					if card.get_property("cannot_leave_play_from_abilities", 0):
						return false
						
					#"permanent" use case :	
					var set_code = card.get_property("card_set_code", "")
					var parent_set_code = card.get_property("card_set_parent_code", "")
					var owner_set_code = owner_card.get_property("card_set_code", "")
					if (set_code != owner_set_code) and (parent_set_code != owner_set_code):
						return false

	
	#generally speaking, boost cards are not valid targets...
	if card.is_boost() and !card_scripts.get("force_valid_boost_target", false) and !options.get("ignore_boost_check", false):
		#...but we want them to be able to target themselves ("put this card into play")
		if card != owner_card:
			return false	

	# inactive attachments can only
	#be targeted by their set (like permanents)
	#or the card that attached them,
	#UNLESS were are explicitly counting/checking attachments
	#(a tucked card played as if in hand is its own subject)
	if card.is_inactive_attachment() and ! (type in ["attachment", "trigger"])\
			and !(card == owner_card and card.is_playable_tucked_card()):
		#the printed set code: an inactive attachment's get_property() is
		#blank ("" never matched: Hall of Nastrond couldn't find Odin under
		#Odin's Torment, all three in the Hela set)
		var set_code = card.properties.get("card_set_code", "")
		var owner_set_code = owner_card.get_property("card_set_code", "")
		var host_set_code = card.current_host_card.get_property("card_set_code", "") 
		if ((set_code == owner_set_code) and (set_code == host_set_code) ) or (owner_card == card.current_host_card):
			pass
		else:
			return false	


	
	if script_name in ["attach_to_card", "host_card"]:
		var host = card
		var hosted = owner_card
		if script_name == "host_card":
			#TODO host might be different with variable "host" in the script
			host = owner_card
			hosted = card

		if !check_attachment_validity(host, hosted):
			return false
					
	#check for special conditions if card is an attack
	elif ((script_name == "attack") or ("attack" in tags)):
		if !can_be_attacked(card, owner_card):
			return false


	#check for condition preventing thwart
	elif ((script_name == "thwart") or ("thwart" in tags)):
		if !can_be_thwarted(card, owner_card, tags):
			return false		


	var card_matches = true
	if !is_instance_valid(card):
		return false
		
	if card_scripts.get(ScriptProperties.FILTER_STATE + type):
		# each "filter_state_" FILTER is an array.
		# Each element in this array is dictionary of "AND" conditions
		# The filter will fail, only if ALL the or elements in this array
		# fail to match.
		var state_filters_array : Array = card_scripts.get(ScriptProperties.FILTER_STATE + type)
		#with several "or" elements, the core filters (filter_properties...)
		#checked by the parent must match the same element as the filters
		#below: the parent found one element matching its filters, this loop
		#another one matching its own, and the card passed with no element
		#matching all of them (Echo's Watch and Learn, "an aspect event or a
		#basic event": any event passed, Deposition got tucked)
		var single_element_scripts = null
		if state_filters_array.size() > 1:
			single_element_scripts = card_scripts.duplicate()
		# state_limits is the variable which will hold the dictionary
		# detailing which card state which the subjects must match
		# to satisfy this filter
		for state_filters in state_filters_array:
			card_matches = true
			if single_element_scripts != null:
				single_element_scripts[ScriptProperties.FILTER_STATE + type] = [state_filters]
				if !.check_validity(card, single_element_scripts, type, owner_card):
					card_matches = false
					continue
			for filter in state_filters:
				var state_filter = preprocess_numbers(state_filters[filter], card, owner_card)

				# We check with like this, as it allows us to provide an "AND"
				# check, by simply apprending something into the state string
				# I.e. if we have filter_properties and filter_properties2
				# It will treat these two states as an "AND"				
				if filter == FILTER_MAX_PER_HERO\
						and not check_max_per_hero(card, state_filter, owner_card):
					card_matches = false
				elif filter == FILTER_MAX_PER_HOST\
						and not check_max_per_host(card, state_filter, owner_card):
					card_matches = false
				elif filter == FILTER_EXHAUSTED and (card.is_exhausted() != state_filter):
					card_matches = false
				elif filter == FILTER_HOSTED_BY:
					if !check_hosted_by_filter(card,owner_card,state_filter):
						card_matches =  false	
				elif filter == FILTER_INCLUDED_IN:
					if !check_included_in_filter(card,owner_card,state_filter):
						card_matches =  false							
				elif FILTER_FUNC in filter:
					if !check_func_filter(card,owner_card,state_filter):
						card_matches =  false	
				elif filter == "is_script_owner":
					if (card == owner_card) != state_filter:
						card_matches =  false	
				elif filter == FILTER_SAME_CONTROLLER:
					var played_by = 0
					if type == "trigger":
						played_by = _played_by_hero_id(card, options.get("trigger_details", {}))
					if !check_same_controller_filter(card,owner_card,state_filter, played_by):
						card_matches = false	
				elif filter == FILTER_PLAYER_CARD:
					if !check_player_card_filter(card,owner_card,state_filter):
						card_matches = false							
				elif filter == FILTER_CONTROLLER_NAME:
					if !check_controller_name_filter(card,owner_card,state_filter):
						card_matches = false
				elif filter == FILTER_SHARES_A_TITLE:
					if !check_shares_title_filter(card,owner_card,state_filter):
						card_matches = false	
				elif filter == FILTER_SHARES_TRAIT_WITH_IDENTITY:
					if !check_trigger_shares_trait_with_identity(card,owner_card,state_filter):
						card_matches = false																									
				if filter.ends_with("_same_as_identity"):
					var property = filter.replace("filter_", "").replace("_same_as_identity", "")
					if !check_trigger_shares_property_with_identity(card,owner_card,property):
						card_matches = false
																									
			if card_matches:
				break
	return(card_matches)


#todo in the future this needs to redo targeting, etc...
static func retrieve_subjects(value:String, script, overrides := {}):
	overrides["subject"] = value
	var subjects = script._local_find_subjects(0, CFInt.RunType.NORMAL, overrides)
	#var subjects = _get_subjects_simplified(value, script.owner)

	if !subjects:
		return []

	if typeof(subjects) == TYPE_ARRAY:
		return subjects
		
	return [subjects]	
					

static func card_matches_properties (card, filter_properties = {}):
	for key in filter_properties:
		var expected = filter_properties[key]
		var default = ""
		match typeof(expected):
			TYPE_INT, TYPE_REAL:
				default = 0		
		var value
		if typeof(card) == TYPE_DICTIONARY:
			value = card.get(key, default)
		else:
			value = card.get_property(key)
		
		if typeof(expected) == TYPE_STRING:
			match expected:
				"__nonzero__":
					if !value:
						return false
					else:
						expected = value
			
		if value != expected:
			return false 

	return true
