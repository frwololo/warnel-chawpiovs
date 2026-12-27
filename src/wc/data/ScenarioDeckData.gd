# Data that represents the Scenario / Villain Deck
class_name ScenarioDeckData
extends Reference

#card definitions
var _villains:= []
var _villains_by_level:= {}



var scheme_card_id:= ""
var schemes:Array
var modular_sets:=[]
var is_expert_mode:= false
var encounter_deck:Array
var scenario_options:= {}
var extra_decks: = []
var grid_setup:= {}
var villain_displacement_x = 0

var scenario_data: = {}
var set_aside := []
var set_aside_index := {}


const all_scenarios:= []
const RANDOM_VILLAIN_KEY:= "__random__"
const primitives:= {}
const globals:= {}


func _init():
	pass


static func _get_corrected_scheme_card_id(key):
	if !cfc.get_card_by_id(key):
		key = key + "a"
		if !cfc.get_card_by_id(key):
			key = ""
			var _error = 1
	return key	

#eg: "get_primitive_by_attribute("name", "The Break-In!")
static func get_primitive_by_attribute(attribute, value):
	if !primitives:
		_load_card_scenarios()	
	if typeof(value) == TYPE_STRING:
		value = value.to_lower()
		
	for key in primitives:
		var primitive = primitives[key]
		var to_compare = primitive.get(attribute, null)
		if !to_compare:
			continue
		if typeof(to_compare) != typeof(value):
			continue
		if typeof(to_compare) == TYPE_STRING:
			to_compare = to_compare.to_lower()
		if to_compare == value:
			return primitive
	return {}

static func get_scenario_display_name(scenario_id):
	if !primitives:
		_load_card_scenarios()	
	
	var scheme_primitive = primitives.get(scenario_id, {})	
	if !scheme_primitive:
		return ""
	var display_name = scheme_primitive.get("scenario_display_name", "")
	return display_name

#the scenario's name for the player, in order of priority: its
#"scenario_display_name", its "name" (_scenarios.json), the short name of
#its scheme card ("Attack on Mount Athena", not "... - 1A")
static func get_scenario_name(scenario_id) -> String:
	if !scenario_id:
		return ""
	var display_name = str(get_scenario_display_name(scenario_id))
	if display_name:
		return display_name
	var scenario_name = str(primitives.get(scenario_id, {}).get("name", ""))
	if scenario_name:
		return scenario_name
	var card_data = cfc.card_definitions.get(scenario_id, {})
	return str(card_data.get("shortname", card_data.get("Name", scenario_id))) if card_data else str(scenario_id)

static func _load_card_scenarios():
	var json_card_data : Dictionary
	json_card_data = WCUtils.read_json_file_with_user_override("Sets/_scenarios.json")
	
	#load scenarios from boxes and fanmade content
	var boxes = cfc.box_contents_by_name
	for box_name in boxes:
		var folders = ["Sets"]
		if cfc.get_setting("enable_fanmade_sets"):
			folders.append("Sets_fanmade")
		for folder in folders:
			var filename = folder + "/_scenarios_" + box_name + ".json"
			if !WCUtils.file_exists(filename):
				continue
			var additional_json = WCUtils.read_json_file_with_user_override(filename)
			if typeof(additional_json) != TYPE_DICTIONARY:
				continue
			for key in additional_json:
				json_card_data[key] = additional_json[key]	
		
	for key in json_card_data:
		var card_data = json_card_data[key]
		#error correction
		var actual_key = _get_corrected_scheme_card_id(key)
		if !actual_key:
			continue
		var card_code = _get_corrected_scheme_card_id(card_data["code"])
		if !card_code:
			continue
		if card_data.has("encounter_sets"):
			WCUtils.array_to_lowercase(card_data["encounter_sets"])
		var expert_data = card_data.get("expert", {})	
		if 	expert_data and expert_data.has("encounter_sets"):
				WCUtils.array_to_lowercase(expert_data["encounter_sets"])		
		primitives[card_code] = card_data
		all_scenarios.append(actual_key)




static func get_array_data(scheme_id, key):
	var scheme_primitive = primitives.get(scheme_id, {})
	if !scheme_primitive:
		return []
	
	var data = scheme_primitive.get(key, [])
	if typeof(data) == TYPE_ARRAY:
		return data
	return []
	
static func get_dict_data(scheme_id, key):
	var scheme_primitive = primitives.get(scheme_id, {})
	if !scheme_primitive:
		return {}
	
	var data = scheme_primitive.get(key, {})
	if typeof(data) == TYPE_DICTIONARY:
		return data
	return {}	
	
static func get_recommended_modular_encounters(scheme_id, context = {}):
	#a copy: get_array_data returns the scenario's own array, and the
	#shuffle below reordered "modular_default" for the rest of the session
	#(the next game or test of that scenario built its encounter deck in
	#another order: test_1p_scenario_citizenv_vs_x23)
	var default_modulars = get_array_data(scheme_id,"modular_default").duplicate()
	var rules = get_dict_data(scheme_id, "modular_rules")
	var how_many = default_modulars.size()
	var result = []
	if rules:
		var count = WCUtils.retrieve_integer_property("count", rules, context)			
		if count:
			how_many = count
		if how_many > default_modulars.size():
			how_many = default_modulars.size()
			var _error = 1
	if how_many == default_modulars.size():
		return default_modulars
	
	randomize()
	default_modulars.shuffle()
	for i in how_many:
		result.append(default_modulars[i])
	return result

func get_scenario_data( key):
	var the_data = scenario_data.get("data", {})
	return the_data.get(key, null)

static func get_expert_sets():
	return cfc.expert_encounters.keys()		
		
static func get_scenario_options(scheme_id):
	var the_options = []
	
	var villain_choice = get_villain_choice(scheme_id)
	if villain_choice:
		var options = []
		#"villain_random_choice": the villain is picked at random when the game is launched
		#(e.g. Shadowland's Dark Protege)
		if primitives.get(scheme_id, {}).get("villain_random_choice", false):
			options.append(
				{
					"display_name": "Random",
					"value": RANDOM_VILLAIN_KEY,
					"default": true
				}
			)
		for key in villain_choice:
			options.append(
				{
					"display_name": key,
					"value": key
				}
			)
		globals["villain_key_option"] = [
			{
				"name": "villain_key",
				"display_name": "Villain",
				"type": "option_button",
				"options": options
			}
		]			
		the_options += globals["villain_key_option"]
	
	the_options += get_array_data(scheme_id,"options")
	var encounter_sets : Array = get_array_data(scheme_id,"encounter_sets")
	

	var has_standard = false
	for encounter_set in encounter_sets:
		if encounter_set.to_lower() == "standard":
			has_standard = true
			break
	if has_standard:
		if globals.has("standard_modular_option"):
			the_options += globals["standard_modular_option"]
		else:	
			var all_standard = cfc.standard_encounters.keys()		
			if all_standard.size() > 1:
				all_standard.sort()					
				var options = []
				for key in all_standard:
					options.append(
						{
							"display_name": key,
							"value": key
						}
					)
				globals["standard_modular_option"] = [
					{
						"name": "standard_override",
						"display_name": "Standard Set",
						"type": "option_button",
						"options": options
					}
				]	
				the_options += globals["standard_modular_option"]
			else:
				globals["standard_modular_option"] = []
	return the_options

static func get_villain_choice(scenario_id):
	if !primitives:
		_load_card_scenarios()	
	
	var scheme_primitive = primitives.get(scenario_id, {})	
	if !scheme_primitive:
		return false
	
	var villain_data = scheme_primitive["villains"]	
	if typeof(villain_data) == TYPE_DICTIONARY:
		return villain_data
	return {}

#gets the villain data as an array
#backward compatibility function to not break previous functionality
static func get_villain_array_data(scenario_id, villain_key = "", expert = false):
	if !primitives:
		_load_card_scenarios()	
	
	var scheme_primitive = primitives.get(scenario_id, {})	
	if !scheme_primitive:
		return []
		
	var villain_data = scheme_primitive.get("villains", [])	
	match typeof(villain_data):
		TYPE_ARRAY:
			if expert:
				return scheme_primitive.get("expert", {}).get("villains", [])
			return villain_data	
			
		TYPE_DICTIONARY:
			if !villain_key or !villain_data.has(villain_key):
				villain_key = ""
				for key in villain_data:
					villain_key = key
					break
					
			if expert:
				return villain_data[villain_key]["villains_expert"]
			else:
				return villain_data[villain_key]["villains"]
		_:
			#unsupported
			return []

#resolves a "Random" villain choice into an actual villain key
#to be called once (by the game master) before the scenario options are shared
static func resolve_random_villain_key(scenario_id, villain_key):
	if villain_key != RANDOM_VILLAIN_KEY:
		return villain_key
	var villain_choice = get_villain_choice(scenario_id)
	if !villain_choice:
		return ""
	var keys = villain_choice.keys()
	randomize()
	return keys[randi() % keys.size()]

static func get_villain_info(scenario_id, villain_key, key):
	if !primitives:
		_load_card_scenarios()	
	
	var scheme_primitive = primitives.get(scenario_id, {})	
	if !scheme_primitive:
		return []
		
	var villain_data = scheme_primitive.get("villains", [])	
	match typeof(villain_data):
		TYPE_DICTIONARY:
			return villain_data.get(villain_key, {}).get(key, "")
		_:
			#unsupported
			return ""			
		
static func get_first_villain_from_scheme(scheme_id, expert_mode:= false, villain_key = ""):
	var villains = get_villains_from_scheme(scheme_id, expert_mode, villain_key)
	if !villains or !villains[0]:
		return null
	return villains[0][0]
	
static func get_villains_from_scheme(scheme_id, expert_mode:= false, villain_key = ""):
	var villain_groups = get_villain_id_groups_from_scheme (scheme_id, expert_mode, villain_key)

	var results = []
	#get villains in order, split strings to get name and stage.
	for villain_ids in villain_groups:
		var result = []
		for villain_id in villain_ids:
			result.append(cfc.card_definitions[villain_id])
		results.append(result)
		
	return results

#every villain card id of a scenario: all stages of all its villains, normal
#and expert, for every villain choice, and their back sides (Norman Osborn's
#Green Goblin - 1) (alternate art chosen for the scenario)
static func get_all_villain_ids(scheme_id) -> Array:
	var keys = [""]
	var choice = get_villain_choice(scheme_id)
	if typeof(choice) == TYPE_DICTIONARY:
		keys += choice.keys()
	var results = []
	for villain_key in keys:
		for expert_mode in [false, true]:
			for villain_ids in get_villain_id_groups_from_scheme(scheme_id, expert_mode, villain_key):
				for villain_id in villain_ids:
					var card = cfc.get_card_by_id(villain_id)
					var back_id = str(card.get("back_card_code", "")) if card else ""
					if back_id:
						back_id = cfc.get_corrected_card_id(back_id, {}, false)
					for card_id in [villain_id, back_id]:
						if card_id and !(card_id in results):
							results.append(card_id)
	return results

#returns an array of arrays, representing multiple stages of several villains
#[["1234", "2345"], ["a234", "b234"]]	
#the typical use case is just one villain though, with multiple stages
#[["1234", "2345"]]
static func get_villain_id_groups_from_scheme(scheme_id, expert_mode:= false, villain_key = ""):
	var scheme_primitive = primitives.get(scheme_id, {})
	if !scheme_primitive:
		return []
		
	var villain_data:Array = get_villain_array_data(scheme_id,villain_key, expert_mode)

		
	if (not villain_data or villain_data.empty()):
		print_debug("villains missing in ScenarioDeckData")
		return []			
	
	var check = villain_data[0]
	if typeof(check) == TYPE_STRING:
		villain_data = [villain_data]
	
	var results = []
	#get villains in order, split strings to get name and stage.
	for villain_strings in villain_data:
		var result = []
		for villain_string in villain_strings:
				var card_id = cfc.get_corrected_card_id(villain_string)
				if card_id:
					result.append(card_id)
				else:
					var _error = 1
					
		results.append(result)

	return results	

func get_villain_family(current_villain):
	if !current_villain:
		return []
	var the_name = current_villain.get_property("Name", "")
	for villain_data in _villains:
		for villain in villain_data:
			if villain.get("Name", "") == the_name:
				return villain_data
	
	return []

func get_villains(index = 0):
	if (!scenario_data):
		print_debug("data not loaded in ScenarioDeckData")
		return []
	if (_villains.empty()):
		load_villains()


	if !_villains_by_level:
		for villains_data in _villains:
			var i = 0
			for villain_data in villains_data:
				if !_villains_by_level.has(i):
					_villains_by_level[i] = []
				_villains_by_level[i].append(villain_data)
				i+= 1
		
	if _villains_by_level.size() < index+1:
		return []
			
	return _villains_by_level[index]

static func get_villains_ids_from_set(card_set_code):
	var result = []
	var card_set = cfc.cards_by_set.get(card_set_code, [])
	for card_data in card_set:
		var card_type = card_data["type_code"]
		if card_type in ["villain", "leader"]:
			result.append(card_data["code"])
	return result

static func get_scheme_from_villain(villain_id):
	var candidates = get_schemes_from_villain(villain_id)
	return candidates[0] if candidates else {}

#all the scenarios villain_id can be found in, as {scheme_id, expert}, in
#_scenarios.json order. A villain can be in several scenarios (Electro in
#5 of them in the Daredevil box)
static func get_schemes_from_villain(villain_id) -> Array:
	if !primitives:
		_load_card_scenarios()	
			
	if !villain_id:
		return []
		
	var villain_data = cfc.get_card_by_id(villain_id)
	if !villain_data:
		return []
		
	var results = []
	for scheme_id in primitives:
		for expert in [false, true]:
			var villain_groups = get_villain_id_groups_from_scheme(scheme_id, expert)
			for villain_ids in villain_groups:
				if villain_id in villain_ids:
					results.append({
						"scheme_id": scheme_id,
						"expert": expert
					})
					break
	if results:
		return results
	
	#fallback, we try all villains in the set
	var all_associated_villains = get_villains_ids_from_set(villain_data["card_set_code"])	
	for scheme_id in primitives:
		for expert in [false, true]:
			var villain_groups = get_villain_id_groups_from_scheme(scheme_id, expert)
			var found = false
			for villain_ids in villain_groups:
				for potential_match in all_associated_villains:
					if potential_match in villain_ids:
						found = true
						break
				if found:
					break
			if found:
				results.append({
					"scheme_id": scheme_id,
					"expert": expert
				})
	return results

#board_card_ids: ids of the cards in play. When the villain is in several
#scenarios, the scenario owning one of these cards as a scheme is picked
#(e.g. a test with Electro and Hung Out to Dry in play is Protection Racket,
#with its "main_scheme_per_player" setting)
#expert_mode: null to guess it (standard first), or true/false (a test's
#save_meta.expert_mode, e.g. Zola - 2 is followed by Zola - 3 in expert only)
func load_from_villain(villain_id, board_card_ids:Array = [], expert_mode = null):
	var candidates = get_schemes_from_villain(villain_id)
	if !candidates:
		var _error = 1
		return
	if expert_mode != null:
		var same_mode = []
		for candidate in candidates:
			if candidate["expert"] == bool(expert_mode):
				same_mode.append(candidate)
		if same_mode:
			candidates = same_mode
	var scheme_info = candidates[0]
	if candidates.size() > 1 and board_card_ids:
		for candidate in candidates:
			var found = false
			for scheme in get_schemes(candidate["scheme_id"]):
				if scheme.get("_code", "") in board_card_ids:
					found = true
					break
			if found:
				scheme_info = candidate
				break

	var scheme_id = scheme_info["scheme_id"]
	var expert = scheme_info["expert"]

	return load_from_dict(
		{
			"scheme_id": scheme_id,
			"modular_encounters": get_recommended_modular_encounters(scheme_id),
			"expert_mode": expert
		}
	)


func load_from_dict(_scenario:Dictionary):
	reset()
	if !primitives:
		_load_card_scenarios()
	grid_setup = CFConst.GRID_SETUP.duplicate(true)	
	if _uses_mission_area(_scenario):
		grid_setup.merge(CFConst.MISSION_GRID_SETUP.duplicate(true))
	villain_displacement_x = 0
	scheme_card_id = _scenario.get("scheme_id")
	if !scheme_card_id:
		var _error =1
		print_debug("Scheme ID not set in load_from_dict")
		return
	
	schemes = get_schemes(scheme_card_id)
	if !schemes:
		var _error =1
		print_debug("Can't find schemes for " + scheme_card_id)
		return	
		
	scenario_data = primitives[scheme_card_id].duplicate(true)
	
	is_expert_mode =  _scenario.get("expert_mode", false)
	set_scenario_option("expert_mode",is_expert_mode)
	
	modular_sets = _scenario.get("modular_encounters", [])
	
	var my_options = _scenario.get("scenario_options", {})
	for key in my_options:
		set_scenario_option(key,my_options[key])
	_add_campaign_setup()
	
	#Preload
	_villains = []
	load_villains(scheme_card_id)
	_remove_campaign_villains()
	
	set_aside = []
	set_aside_index = {}
	encounter_deck = []
	get_encounter_deck()
	_add_campaign_set_aside()
	_load_extra_rules_from_encounters()
	setup_grid()
	gameData.theGameObserver.setup(self)	

#a campaign game (scenario option "campaign": {"id", "node",
#"expert_campaign"}): the campaign's Setup steps for this scenario run at
#setup step 13 (Board), as a "campaign_setup" rule of the game observer
func _add_campaign_setup():
	var info = get_scenario_option("campaign")
	if typeof(info) != TYPE_DICTIONARY or !info:
		return
	#scripts tell a campaign game with get_scenario_option_value (like
	#"expert_mode"): Zemo's Manipulations takes its setup from the log
	set_scenario_option("campaign_mode", 1)
	var campaign_data = load("res://src/wc/campaign/CampaignData.gd")
	var overrides = campaign_data.get_scenario_overrides(str(info.get("id", "")), str(info.get("node", "")))
	for key in overrides:
		scenario_data[key] = overrides[key]
	var tasks = campaign_data.get_node_script(str(info.get("id", "")), str(info.get("node", "")), "setup", bool(info.get("expert_campaign", false)))
	#"if" tasks on the campaign log, one task per player... (the same on
	#every client: they all have the campaign, GameData.receive_campaign)
	var campaign_steps = load("res://src/wc/campaign/CampaignSteps.gd")
	#then those of the boxes reached on the campaign's tracks (Sinister
	#Motives' reputation)
	tasks += campaign_steps.track_setup_tasks(gameData.campaign)
	var context = {"expert_mode": get_scenario_option("expert_mode"),
			"scenario_set": campaign_data.get_node_scenario(str(info.get("id", "")), str(info.get("node", ""))).get("set_code", "")}
	tasks = campaign_steps.expand_setup_tasks(gameData.campaign, tasks, 0, context)
	#what they do, told at the start of the game (Board)
	set_scenario_option("campaign_setup_summary", campaign_steps.setup_summaries(tasks))
	#the cards the campaign adds to the scenario, set aside before the game
	#(_add_campaign_set_aside): {"name": "campaign_set_aside", "cards": [ids]}
	#"tasks", resolved with the others ("if", "for_each_player"). The setup
	#tasks then find them in set_aside with the usual tasks (a "tutor" finds
	#the cards there when the setup script starts)
	#{"name": "campaign_rule", "rule": {trigger: script}}: a rule of the game
	#observer for the whole game, for what Setup can't do yet: a card not in
	#play when the campaign's Setup runs (Light at the End, revealed at
	#setup: its threat added when it enters play, "card_moved_to_board")
	_campaign_set_aside = []
	_campaign_removed_villains = []
	var game_tasks = []
	var campaign_rules = []
	for task in tasks:
		match str(task.get("name", "")):
			"campaign_set_aside":
				var cards = task.get("cards", [])
				if typeof(cards) == TYPE_ARRAY:
					_campaign_set_aside += cards
				else: #string. We retrieve a group from the campaign state
					_campaign_set_aside += gameData.campaign.get_value(cards)
			"campaign_remove_villains":
				var removed = task.get("cards", [])
				if typeof(removed) == TYPE_ARRAY:
					_campaign_removed_villains += removed
			"campaign_rule":
				var rule = task.get("rule", {})
				if typeof(rule) == TYPE_DICTIONARY and rule:
					campaign_rules.append(rule)
			_:
				game_tasks.append(task)
	tasks = game_tasks
	if !tasks and !campaign_rules:
		return
	if !scenario_data.has("extra_rules"):
		scenario_data["extra_rules"] = []
	scenario_data["extra_rules"] += campaign_rules
	#the tasks a player runs (their choices: for_each_player "as_player"),
	#one rule per player: "campaign_setup_player<hero_id>" (Board)
	var common = []
	var per_player = {}
	for task in tasks:
		var player = int(task.get("_campaign_player", 0))
		if player:
			if !per_player.has(player):
				per_player[player] = []
			per_player[player].append(task)
		else:
			common.append(task)
	if common:
		scenario_data["extra_rules"].append({"campaign_setup": {"all": common}})
	for player in per_player:
		scenario_data["extra_rules"].append({"campaign_setup_player" + str(player): {"all": per_player[player]}})

#the campaign's cards, in the set aside area at the start of the game
#(_add_campaign_setup). They belong to the villain unless they name their
#owner ("owner_hero_id"). Player cards for a player's deck are loaded there
#instead (campaign_load_cards)
var _campaign_set_aside := []

#villains the campaign removes from the scenario before the game (NeXt
#Evolution's On the Run: the Marauders defeated in Morlock Siege can't be
#chosen), by card id: {"name": "campaign_remove_villains", "cards": [ids]}.
#Every villain of those titles is out, whichever side was recorded
var _campaign_removed_villains := []

func _remove_campaign_villains():
	if !_campaign_removed_villains:
		return
	var names = {}
	for card in _campaign_removed_villains:
		var card_id = cfc.get_corrected_card_id(str(card))
		var card_data = cfc.get_card_by_id(card_id) if card_id else null
		if card_data:
			names[str(card_data.get("Name", card_data.get("name", "")))] = true
	var kept = []
	for group in _villains:
		var kept_group = []
		for villain in group:
			if !names.has(str(villain.get("Name", ""))):
				kept_group.append(villain)
		if kept_group:
			kept.append(kept_group)
	_villains = kept
	_villains_by_level = {}
	_campaign_removed_villains = []

#A card is its id, or {"card": id, "owner_hero_id": n}: a player's card (the
#Sinister Motives' Venom ally, under the first player's control)
#The cards a campaign card brings with it ("additional_cards_set_aside":
#the other side of a campaign side scheme, Enemy of My Enemy's Magneto) are
#set aside too, as for the cards of the encounter sets (get_extra_cards_aside):
#a card flipping during the game then finds its other side there. Created
#during the game instead (GameData.retrieve_from_side_or_instance), it
#would miss what is set up at the start of the game, and a multiplayer
#game's cards must be created in the same order everywhere (guids)
func _add_campaign_set_aside():
	var added = []
	for card in _campaign_set_aside:
		var owner_hero_id = 0
		if typeof(card) == TYPE_DICTIONARY:
			owner_hero_id = int(card.get("owner_hero_id", 0))
			card = card.get("card", "")
		var card_id = cfc.get_corrected_card_id(str(card))
		var card_data = cfc.get_card_by_id(card_id) if card_id else null
		if !card_data:
			cfc.LOG("campaign: unknown set aside card " + str(card))
			continue
		if owner_hero_id:
			#the database's card stays as it is
			card_data = card_data.duplicate()
			card_data["_owner_hero_id"] = owner_hero_id
		add_to_set_aside(card_data)
		added.append([card_id, owner_hero_id])
	#once the campaign's own cards are all set aside: a card the campaign
	#also sets aside itself (The Mad Titan's Shadow's Cosmo, Black Swan)
	#isn't set aside twice
	for entry in added:
		_add_campaign_extra_cards_aside(entry[0], entry[1])
	_campaign_set_aside = []

func _add_campaign_extra_cards_aside(card_id: String, owner_hero_id: int):
	var extra_cards = cfc.set_scripts.get(card_id, {}).get("additional_cards_set_aside", [])
	for card in extra_cards:
		var extra_card_id = cfc.get_corrected_card_id(str(card.get("card", "")))
		if !extra_card_id or set_aside_index.has(extra_card_id):
			continue
		var card_data = cfc.get_card_by_id(extra_card_id)
		if !card_data:
			cfc.LOG("campaign: unknown additional set aside card " + str(card))
			continue
		if owner_hero_id:
			card_data = card_data.duplicate()
			card_data["_owner_hero_id"] = owner_hero_id
		add_to_set_aside(card_data)

func set_scenario_option(key, value):
	scenario_options[key] = value

#returns all schemes belonging to the same collection as scheme_id,
#sorted in expected appearance order
#result will be overridden if the "schemes" variable is set in the scenario		
static func get_schemes(scheme_id):	
	if !primitives:
		_load_card_scenarios()	
	
	var override = primitives.get(scheme_id, {}).get("schemes")
	
	var my_schemes = []
	
	if override:
		for scheme_id in override:
			var side_a = cfc.get_card_by_id(scheme_id + "a")
			var side_b =  cfc.get_card_by_id(scheme_id + "b")
			if !side_a or !side_b:
				var _error = 1
				continue
			my_schemes.append(side_a)
			my_schemes.append(side_b)
	else:				
		#todo error handling
		var scheme = cfc.get_card_by_id(scheme_id)
		#error correction
		if !scheme:
			scheme = cfc.get_card_by_id(scheme_id + "b")
		if !scheme:
			return []
		 
		var set_name = scheme["card_set_code"]
		if !set_name:
			return []
			
		my_schemes = cfc.schemes.get(set_name.to_lower(), [])
		my_schemes.sort_custom(WCUtils, "sort_stage")
	
	return my_schemes

func get_setting(key, default = null):
	return scenario_data.get("settings", {}).get(key, default)	

func get_value(key):
	return scenario_data.get(key, "")

func get_scenario_option(key):
	return scenario_options.get(key, 0)

func get_description():
	return get_scheme_description(scheme_card_id, get_value("description"))

#a scenario's description: its "description" (_scenarios.json), else the
#flavor text of its main scheme's sides (the campaign screen shows it too)
static func get_scheme_description(a_scheme_card_id, description = null):
	if description == null:
		if !primitives:
			_load_card_scenarios()
		description = primitives.get(str(a_scheme_card_id), {}).get("description", "")
	if !description:
		description = []
		var a_side_code = _get_corrected_scheme_card_id(a_scheme_card_id)
		var a_side_data = cfc.get_card_by_id(a_side_code)
		if a_side_data:
			var flavor = WCUtils.get_translated_property(a_side_code, "flavor")
			if flavor:
				description.append(flavor)
			var b_side_code = a_side_data.get("back_card_code", "")
			if b_side_code:
				var flavor_b = WCUtils.get_translated_property(b_side_code, "flavor")
				if flavor_b:
					description.append(flavor_b)
	
	if !description:
		return ""
						
	match typeof(description):
		TYPE_ARRAY:
			var compiled_name: PoolStringArray = description
			var result = compiled_name.join("\n\n")
			return result
		TYPE_STRING:
			return description
		_:
			return ""

func get_display_name():
	var display_name = get_value("scenario_display_name")
	if !display_name:
		var villain = _villains[0][0]
		var shortname = villain["shortname"]
		display_name = get_value("name") + " - " + shortname
	return display_name

func _load_extra_rules_from_encounters():
	var the_deck: Array = get_encounter_deck()
	the_deck += get_aside_deck()
	for card_data in the_deck:
		var canonical_id = card_data["code"]
		var encounter_extra_decks = cfc.set_scripts.get(canonical_id,{}).get("extra_decks",{}).duplicate(true)
		if encounter_extra_decks:
			if ! scenario_data.has("extra_decks"):
				scenario_data["extra_decks"] = []
			scenario_data["extra_decks"] += encounter_extra_decks
			
		var extra_rules = cfc.set_scripts.get(canonical_id,{}).get("extra_rules",[]).duplicate(true)
		if extra_rules:
			if ! scenario_data.has("extra_rules"):
				scenario_data["extra_rules"] = []
			scenario_data["extra_rules"] += extra_rules			

#the scenario (a test's "mission_area": true) or the campaign (Age of
#Apocalypse) uses the mission area: its grids are created
func _uses_mission_area(_scenario:Dictionary) -> bool:
	if _scenario.get("mission_area", false):
		return true
	if gameData.campaign:
		return load("res://src/wc/campaign/CampaignData.gd").get_campaign(gameData.campaign.campaign_id).get("mission_area", false)
	return false

func has_mission_area() -> bool:
	return grid_setup.has("mission_allies")

func get_grid_setup_override(name, default = null):
	return scenario_data.get("grid_setup_overrides", {}).get(name, default)

func setup_grid():
	if (!scenario_data):
		print_debug("data not loaded in ScenarioDeckData")
		return []	
	var extra_decks_data = scenario_data.get("extra_decks", [])

	var spacing = 120
	var villain_space = 250
	#shift everything to the right if there are additional villains
	var count_villains = get_villains().size()
	if count_villains > 1:
		spacing = 0
		villain_space = 90
		var villain_x = grid_setup["villain"]["x"]
		var displacement_count = get_grid_setup_override("x_displacement_count_villains", count_villains)
		var displacement = villain_space * displacement_count *  cfc.hardcoded_positions_modifier.x
		for key in grid_setup: 
			if grid_setup[key].has("x"):
				#if it's on the left we don't move it
				if grid_setup[key]["x"] <= villain_x:
					continue
				#we don't want to push stuff outside of the screen
				if grid_setup[key]["x"] + displacement > cfc.screen_resolution.x - ((villain_space + spacing) *  cfc.hardcoded_positions_modifier.x):
					pass
				else:
					grid_setup[key]["x"] += displacement	
		
		villain_displacement_x = displacement
		
	
	var coord_source = grid_setup["discard_villain"]
	var x = 0
	var y = coord_source.get("y", 20)
	var scale = coord_source.get("scale", 1)
	#we invert the deck as we add items to the beginning of the screen,
	#pushing the previous, this way it makes more sense when reading the _scenarios.json file
	extra_decks_data.invert() 
	for extra_deck_data in extra_decks_data:
		var name = extra_deck_data.get("name", "deck_unknown")
		var sets = extra_deck_data.get("encounter_sets", [])
		var deck = get_simple_encounter_deck(sets)
		extra_decks.append(
			{ "name": name,
			  "deck_contents": deck
			}
		)
		
#	"deck_villain" :{
#		"x" : 0,
#		"y" : 20,
#		"type" : "pile",
#		"scale" : 0.5			
#	},		
		
		for key in grid_setup: 
			if grid_setup[key].has("x"):
				#we don't want to push stuff outside of the screen
				if grid_setup[key]["x"] > cfc.screen_resolution.x - ((villain_space + spacing) *  cfc.hardcoded_positions_modifier.x):
					pass
				else:
					grid_setup[key]["x"] += spacing *  cfc.hardcoded_positions_modifier.x
		grid_setup[name] = {
			"x" : x,
			"y" : y,
			"scale": scale,
			"type": "pile",
		} 
		for key in ["faceup", "auto_extend", "focusable", "display_name"]:
			if extra_deck_data.has(key):
				grid_setup[name][key] = extra_deck_data[key] 

func get_extra_decks():
	return extra_decks		
		
func load_villains(scheme_id = ""):
	if (!scenario_data):
		print_debug("data not loaded in ScenarioDeckData")
		return []
	if (not _villains.empty()):
		return _villains
	
	if !scheme_id:	
		var first_scheme = schemes[0]
		scheme_id = first_scheme["_code"]
	
	var villain_key = get_scenario_option("villain_key")
	_villains = get_villains_from_scheme(scheme_id, is_expert_mode, villain_key)
	return _villains

func villain_is_in_scenario(villain_data):
	if _villains.empty():
		var _error = 1
		return false
	for villain_group in _villains:
		for villain in villain_group:
			if villain["Name"] == villain_data["Name"]:
				return true
	return false

#"Linked" encounter cards (e.g. Shadowland's Dark Protege set) are only
#added to the scenario if one of the villains they are linked to is part of it
func linked_card_is_in_scenario(card_data):
	if card_data.get("faction_code", "") != "encounter":
		return true
	var linked_names = card_data.get("linked_to_names", [])
	if !linked_names:
		return true
	for villain_group in _villains:
		for villain in villain_group:
			var shortname = villain.get("shortname", villain.get("Name", "")).to_lower()
			if shortname in linked_names:
				return true
	return false

func get_simple_encounter_deck(encounter_sets):
	#integrity checks
	if !scheme_card_id:
		var _error = 1
		return []
	
	var result_deck = []
	# Add sets (from scenario, standard + modular sets)
	var modular_set_count = 0
	for encounter_set_code in encounter_sets:
		var positions = {}
		if (encounter_set_code.to_lower() == "modular"): #special case for modular sets
			encounter_set_code = modular_sets[modular_set_count]
			modular_set_count += 1
		elif (encounter_set_code.to_lower() == "standard"): #special case for standard sets
			if get_scenario_option("standard_override"):
				encounter_set_code = get_scenario_option("standard_override")	
		elif (encounter_set_code.to_lower() == "expert"): #special case for standard sets
			if get_scenario_option("expert_override"):
				encounter_set_code = get_scenario_option("expert_override")					
		elif (encounter_set_code.to_lower() == "villain_modular"): #special case for villain choice set
			var villain_key = get_scenario_option("villain_key")
			if villain_key:
				encounter_set_code = get_villain_info(scheme_card_id,villain_key, "modular")
				var _tmp = 1
			else:
				#missing encounter deck data at this stage is acceptable for test Suite only,
				#because test suite loads its own card anyway
				#any other use case considered as an error for now
				if !gameData.testSuite:
					var _error = 1
			
											
		var encounter_set : Array = cfc.get_encounter_cards(encounter_set_code)
		
		#in some cases (e.g. Civil War) the Main scheme doesn't come from
		#the scenario's included sets
		#So we force include them here
		#if some scheme cards are duplicated by this step, they get pruned in the loop below
		encounter_set += schemes
		
		for card_data in encounter_set:
			var code = card_data["code"]		
			var added_to_scenario = true
			var card_type = card_data["type_code"]
			if (card_type == "main_scheme"): #skip villain and schemes from the deck
				if set_aside_index.has(code):
					added_to_scenario = false
				else:
					add_to_set_aside(card_data)
			elif(card_type in ["villain", "leader"]):
				if villain_is_in_scenario(card_data) and ! set_aside_index.has(code):
					add_to_set_aside(card_data)	
				else:
					added_to_scenario = false
			elif !linked_card_is_in_scenario(card_data):
				added_to_scenario = false
			else:
				var add_to_encounter_deck = true
				var card_set_position = card_data.get("set_position", 0)
				if positions.has(card_set_position):
					#conflict e.g. android efficiency
					var existing_card_data = positions[card_set_position]
					var existing_code = existing_card_data["code"]
					if code.begins_with(existing_code): #we have the more precise
						result_deck.erase(existing_card_data)
						set_aside.erase(existing_card_data)
					#the two sides of a double sided card (Mutants at the Mall
					#and Jubilee): the B side is set aside, not shuffled in the
					#encounter deck (a card flipping takes its other side from
					#set_aside: found in the deck, another copy was created)
					elif _are_sides_of_one_card(card_data, existing_card_data):
						if code.ends_with("b"):
							add_to_encounter_deck = false
							if !set_aside_index.has(code):
								add_to_set_aside(card_data)
						else:
							result_deck.erase(existing_card_data)
							if !set_aside_index.has(existing_code):
								add_to_set_aside(existing_card_data)
					else:
						if card_data["Name"] == existing_card_data["Name"]:
							add_to_encounter_deck = false
				if add_to_encounter_deck:
					#permanent cards are set aside in setup
					if card_data.get("permanent", false):
						add_to_set_aside(card_data)
					else:
						result_deck.push_back(card_data)
					positions[card_set_position] = card_data
				else:
					added_to_scenario = false	
			if added_to_scenario:
				get_extra_cards_aside(code)	
	return result_deck

static func _are_sides_of_one_card(card_data: Dictionary, other_data: Dictionary) -> bool:
	return str(card_data.get("back_card_code", "")) == str(other_data.get("code", "")) \
			or str(other_data.get("back_card_code", "")) == str(card_data.get("code", ""))

func get_aside_deck():
	if (encounter_deck.empty()):
		get_encounter_deck()
		
	return set_aside

func add_to_set_aside(card_data:Dictionary):
	var card_id = card_data["code"]
	set_aside.append(card_data)
	set_aside_index[card_id] = card_data

func get_extra_cards_aside(card_id):
	var extra_cards_str = "additional_cards_set_aside"		
	var extra_cards = cfc.set_scripts.get(card_id,{}).get(extra_cards_str,[]).duplicate(true)

	for card in extra_cards:
		var card_id_or_name = card.get("card", "")
		if !card_id_or_name:
			continue
		var extra_card_id = cfc.get_corrected_card_id(card_id_or_name)
		var card_data = cfc.get_card_by_id(extra_card_id)
		add_to_set_aside(card_data)
		
func get_encounter_deck():
	if (not encounter_deck.empty()):
		return encounter_deck
		
	if (!scenario_data):
		print_debug("data not loaded in ScenarioDeckData")
		return []

	encounter_deck = []
		

	var encounter_sets : Array = scenario_data["encounter_sets"]		
	
	if is_expert_mode and scenario_data.has("expert"):		
		encounter_sets = scenario_data["expert"].get("encounter_sets", encounter_sets)

	#"modulars" is replaced by a count of modular size
	if "modulars" in encounter_sets:
		var modulars = modular_sets.size()
		for i in modulars:
			encounter_sets.append("modular")
		encounter_sets.erase("modulars")

	#modular sets set aside instead of shuffled into the encounter deck
	#(The Hood: "Choose 7 modular encounter sets and set them aside"),
	#scripts shuffle them in later (shuffle_set_aside_modular)
	var set_aside_modulars = []
	if scenario_data.get("modular_set_aside", false):
		encounter_sets = encounter_sets.duplicate()
		for encounter_set_code in encounter_sets.duplicate():
			if encounter_set_code.to_lower() == "modular":
				set_aside_modulars.append(encounter_set_code)
				encounter_sets.erase(encounter_set_code)

	encounter_deck = get_simple_encounter_deck(encounter_sets)
	if set_aside_modulars:
		for card_data in get_simple_encounter_deck(set_aside_modulars):
			add_to_set_aside(card_data)
				
	#add hero obligations
	#for all heroes in game data, add hero's obligation
	for hero in gameData.team.values():
		var hero_data = hero["hero_data"]
		var obligation_card = cfc.get_hero_obligation(hero_data.get_hero_id())
		if obligation_card:
			encounter_deck.push_back(obligation_card)
		else:
			print_debug("missing obligation card for " + hero_data.get_hero_card_data()["Name"])
	
	#add extra cards from the scenario
	var additional_cards = scenario_data.get("additional_cards", [])
	for card_id in additional_cards:
		var card = cfc.get_card_by_id(card_id)
		if card:
			encounter_deck.push_back(card)
			
	return encounter_deck
			
#
# Adventure mode functions
#

static func _get_corrected_scenario_ids(settings_key = "unlocked_villains"):
	var _unlocked_scenarios_ids = cfc.game_settings.get(settings_key, [])

	var unlocked_scenarios_ids = []
	for key in _unlocked_scenarios_ids:
		key = _get_corrected_scheme_card_id(key)
		if !key:
			continue
		unlocked_scenarios_ids.append(key)
	
	return 	unlocked_scenarios_ids

static func get_unlocked_scenarios():
	if !all_scenarios:
		_load_card_scenarios()
		
	if !cfc.is_adventure_mode():
		return all_scenarios
	
	var unlocked_scenarios_ids = _get_corrected_scenario_ids()
	
	if !unlocked_scenarios_ids:
		var _scenario_id = adventure_unlock_next_scenario()
		unlocked_scenarios_ids = cfc.game_settings.get("unlocked_villains", [])
	
	return unlocked_scenarios_ids

#the boxes (box_name) with at least one unlocked scenario: {box_name: true}
#(the box of its first villain, else of its main scheme)
static func get_unlocked_boxes() -> Dictionary:
	var unlocked_boxes = {}
	for scenario_id in get_unlocked_scenarios():
		var villain = get_first_villain_from_scheme(scenario_id)
		if villain:
			unlocked_boxes[villain.get("box_name", "")] = true
		else:
			var scheme = cfc.get_card_by_id(scenario_id)
			if scheme:
				unlocked_boxes[scheme.get("box_name", "")] = true
	return unlocked_boxes

#modular sets that can be chosen: in adventure mode, the modular sets of the
#boxes with at least one unlocked villain (the cards of a box are the cards
#of a SetDefinition_<box>.json file: their box_name, which is also their
#pack_code), and the modular sets recommended by the unlocked scenarios
#(some come from another box: Legions of Hydra for Attack on Mount Athena)
static func get_unlocked_modulars():
	if !cfc.is_adventure_mode():
		return cfc.modular_encounters.keys()

	var unlocked_boxes = get_unlocked_boxes()
	var recommended = {}
	for scenario_id in get_unlocked_scenarios():
		for modular_id in get_array_data(scenario_id, "modular_default"):
			recommended[str(modular_id).to_lower()] = true

	var result = []
	for modular_id in cfc.modular_encounters:
		if recommended.has(modular_id):
			result.append(modular_id)
			continue
		for card_data in cfc.modular_encounters[modular_id]:
			if unlocked_boxes.has(card_data.get("box_name", "")):
				result.append(modular_id)
				break
	return result

static func get_locked_scenarios():
	var unlocked_scenarios = get_unlocked_scenarios()

	var result = all_scenarios.duplicate()
	for scenario_id in unlocked_scenarios:
			result.erase(scenario_id)
	return result

static func adventure_unlock_next_scenario():
	if !cfc.game_settings.has("unlocked_villains"):
		cfc.game_settings["unlocked_villains"] = []
		
	var unlocked_scenario_ids = _get_corrected_scenario_ids()

		
	var all_scenario_ids = 	all_scenarios.duplicate()
	for scenario_id in unlocked_scenario_ids:
		all_scenario_ids.erase(scenario_id)

	#nothing left to unlock
	if !all_scenario_ids:
		return ""
		
#	var selected_scenario_id = all_scenario_ids[randi() % all_scenario_ids.size()]
	var selected_scenario_id = all_scenario_ids[0]
	cfc.game_settings["unlocked_villains"].append(selected_scenario_id)
	cfc.save_settings()
	return selected_scenario_id	


#
# Utility functions
#

func reset():
	scheme_card_id= ""
	schemes = []
	modular_sets=[]
	is_expert_mode = false
	encounter_deck = []
	set_aside = []
	extra_decks = []
	_villains = []
	grid_setup = {}
	villain_displacement_x = 0
	scenario_data = {}
	_villains_by_level = {}
	scenario_options = {}

#		"scheme_id" : "01097", 
#		"modular_encounters": ["bomb_scare"],
#		"expert_mode": true,false	
func save_to_json():
	return {
		"scheme_id" : scheme_card_id,
		"modular_encounters" : self.modular_sets,
		"expert_mode": self.is_expert_mode,
		"scenario_options": self.scenario_options,
		"mission_area": has_mission_area(),
	}
	
