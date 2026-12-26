class_name UserInteractionAuthority
extends Reference

var owner_card = null
var trigger_card = null
var trigger
var trigger_details
var run_type
var rules := {}
var authority_cache := {}

var _last_error

func _init (
		_owner_card,
		_trigger_card = null,
		_trigger: String = "manual",
		_trigger_details: Dictionary = {},
		_run_type := CFInt.RunType.NORMAL,
		_rules:= {}):
	owner_card = _owner_card
	trigger_card = _trigger_card
	if !trigger_card:
		trigger_card = owner_card
	trigger = _trigger
	trigger_details = _trigger_details
	run_type = _run_type
	rules = _rules

func interaction_authorized() -> bool:
	var authority_status = compute_authority()
	return authority_status["authorized"]

func authorized_hero_id() -> int:
	var authority_status = compute_authority()
	return authority_status["authorized_hero_id"]

#The heroes who can make this decision, mine or not. Unlike authorized_hero_id,
#also valid on a client that isn't authorized itself (the one waiting for the
#decision). Empty when any player can make the decision
func expected_hero_ids() -> Array:
	var authority_status = compute_authority()
	return authority_status["expected_hero_ids"]

func compute_authority() -> Dictionary:
	if authority_cache:
		return authority_cache
	
	authority_cache = {
		"authorized": false,
		"authorized_hero_id": 0,
		"authorized_network_id": 0,
		"expected_hero_ids": [],
		"error": ""
	}	
	
	if !owner_card:
		authority_cache["error"] = "UserInteractionAuthority uninitialized"
		return authority_cache

	if (owner_card.get_owner_hero_id() == -1):
		authority_cache["error"] = "Requesting card has no owner"
		return authority_cache
	
#	if owner_card.canonical_name == CFConst.SCRIPT_BREAKPOINT_CARD_NAME and trigger == CFConst.SCRIPT_BREAKPOINT_TRIGGER_NAME:
#		var _tmp = 1

	var override_controller_id = trigger_details.get("override_controller_id", 0)
	if !override_controller_id:
		override_controller_id= trigger_details.get("override_hero_id", 0)
		
	var for_hero_id = trigger_details.get("for_hero_id", 0)

	var authorized_hero_id = override_controller_id if override_controller_id else for_hero_id

	#enemy cards, multiple players can react except when they're the specific target
	var is_enemy_card = owner_card.get_controller_hero_id() <= 0
	#the action abilities of an encounter card (not an obligation) are for
	#every player, whoever controls the card (a minion engaged with a hero)
	if gameData.is_encounter_action_for_all(owner_card, trigger):
		is_enemy_card = true
	var allowed_heroes = []
	if is_enemy_card:
		allowed_heroes = gameData.get_currently_playing_hero_ids()
		if !allowed_heroes:
#			cfc.LOG("error in compute_authority : no allowed heroes to play " + trigger + " for " + owner_card.canonical_name)
			allowed_heroes = [gameData.first_player_hero_id()] 
		#ran into a bug were an encounter ability triggered twice,
		#executed once by each player. We want to avoid that
		if trigger != "manual" and allowed_heroes.size() > 1:
			if trigger_details.get("use_stack", true):
				#might need to find a better approach
				allowed_heroes = [allowed_heroes[0]]

	#heroes who can make this decision, whether or not they're mine.
	#Computed before the checks below, which return early on the clients
	#that aren't authorized
	var expected_hero_ids = []
	if rules.get("any_player_can_use", false):
		pass
	elif authorized_hero_id:
		expected_hero_ids = [authorized_hero_id]
	elif is_enemy_card:
		expected_hero_ids = allowed_heroes.duplicate()
	else:
		expected_hero_ids = [owner_card.get_controller_hero_id()]
	authority_cache["expected_hero_ids"] = expected_hero_ids

	#check for authorised hero id to use player cards
	if rules.get("any_player_can_use", false):
		pass
	else:
		if override_controller_id:
			if gameData.get_current_local_hero_id() != override_controller_id:
				authority_cache["error"] = "Current Local hero id (" +  str(gameData.get_current_local_hero_id()) + ") not matching override " + str(override_controller_id)
				return authority_cache
			#an action on an obligation: only its hero (the acting hero is
			#given for every encounter card, see WCCard._add_encounter_action_hero)
			if trigger in gameData.ACTION_TRIGGERS and owner_card.has_method("is_encounter") and owner_card.is_encounter() \
					and !gameData.can_hero_play_this_ability(override_controller_id, owner_card, trigger):
				authority_cache["error"] = "Hero " + str(override_controller_id) + " cannot play " + owner_card.canonical_name + " (another player's)"
				return authority_cache
		else:
		#can only trigger if I'm the controller of the ability or if enemy card (will send online to other clients)

			if for_hero_id:
				#the trigger only for actions (enemy_attack has its own rule there)
				var action_trigger = trigger if trigger in gameData.ACTION_TRIGGERS else ""
				if !gameData.can_hero_play_this_ability(for_hero_id, owner_card, action_trigger):
					authority_cache["error"] = "Requested for_hero_id (" +  str(for_hero_id) + ") cannot play this ability"
					return authority_cache
			else:
				var allowed_hero_id = gameData.can_i_play_this_ability(owner_card, trigger)
				if allowed_hero_id:
					authorized_hero_id = allowed_hero_id
				else:
					authority_cache["error"] = "I am not allowed to play " + owner_card.canonical_name
					return authority_cache
	
	#check for authorised hero id to use enemy cards	
	if is_enemy_card:
		var can_i_play_enemy_card = false
		#the hero using the action of an encounter card (override_controller_id,
		#see WCCard._add_encounter_action_hero), else the requested one
		var requested_hero_id = override_controller_id if override_controller_id else for_hero_id
		if requested_hero_id:
			if requested_hero_id in allowed_heroes:
				can_i_play_enemy_card = true
			#a script run once for each player (_rules for_each_player: Green
			#Goblin's "deal 3 indirect damage to each player") is that
			#player's decision, whoever is playing right now. Without this,
			#during the player turn (every hero playing) it went to the first
			#playing hero only: hero 2's pass was authorized on no client, and
			#both clients waited for each other. Only one client controls
			#that hero (the override check above), so it still runs once
			elif trigger_details.has("override_hero_id") and !(trigger in gameData.ACTION_TRIGGERS):
				can_i_play_enemy_card = true
		else:	
			for my_hero in (gameData.get_my_heroes()):
				if my_hero in (allowed_heroes):
					can_i_play_enemy_card = true
					authorized_hero_id = my_hero
		if !can_i_play_enemy_card:
			authority_cache["error"] = "not allowed to play enemy card"
			return authority_cache

	#looks like I'm good to go!
	authority_cache = {
		"authorized": true,
		"authorized_hero_id": authorized_hero_id,
		"authorized_network_id": cfc.get_network_unique_id(),
		"expected_hero_ids": expected_hero_ids,
		"error": ""
	}
	return authority_cache	
