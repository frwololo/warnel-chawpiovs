#a scriptable object that allows having alterants, etc...
#without being attached to a card
#to make it easier I make it inherit a WCCard object,
#but that means a lot of functions fail...
#A better approach would be for it to "implement" methods of an abstract class,
#but I got lazy and wanted a wayt to benefit from all WCCard stuff without having to rewrite all...
class_name GameObserver
extends Node2D


var _objects:= []
var removal_conditions:= []
var extra_script_removal_conditions:= []
var cards_with_extra_scripts:= []
var function_overrides:= {}

# Declare member variables here. Examples:
# var a = 2
# var b = "text"

func reset():
	_objects = []
	_remove_all_children()
	function_overrides = {}

func setup(scenario:ScenarioDeckData):
	var extra_rules = scenario.scenario_data.get("extra_rules", [])
	if extra_rules:
		for extra_rule in extra_rules:			
			add_scenario_rule(scenario, extra_rule)

func add_scenario_rule(scenario, rule):
	if typeof(rule) != TYPE_DICTIONARY:
		var _error = 1
		return
	for key in rule.keys():
		if typeof(rule[key]) != TYPE_DICTIONARY:
			scenario.set_scenario_option(key, rule[key])
			rule.erase(key)
	if rule:	
		add_script(null, rule)


func add_function_overrides(owner, dict):
	if !dict:
		return
	for key in dict:
		var override_rule = dict[key]
		if !function_overrides.has(key):
			function_overrides[key] = []
		function_overrides[key].append({"owner": owner, "override": override_rule.duplicate()})

func get_function_override(func_name, trigger_object):
	if !function_overrides.has(func_name):
		return null
	for potential_override_data in function_overrides[func_name]:
		var potential_override = potential_override_data["override"]
		var owner = potential_override_data["owner"]
		
		#this addresses the case where the owner's card is supposed to be blanked
		if !owner.retrieve_scripts("function_overrides"):
			continue 
		if potential_override.has("filter_state_trigger"):
			var is_match = SP.check_validity(trigger_object, potential_override, "trigger", potential_override_data["owner"])
			if is_match:
				return potential_override
	return null

func execute_scripts(trigger):
	for child in get_children():
		child.execute_scripts(child, trigger)

func _get_script_sceng(trigger, script = null, run_bg_cost_check = true):
	for child in get_children():
		var sceng = child._get_script_sceng(trigger, script, run_bg_cost_check)
		if sceng:
			return sceng
	return null	

#cleans up everything during reset phase (new game, etc...)
func _remove_all_children():
	for removal_condition in removal_conditions:
			var object = removal_condition["object"]
			if !is_instance_valid(object):
				continue
			_objects.erase(object)
			remove_child(object)
			object.queue_free()

	for removal_condition in extra_script_removal_conditions:
			var card = removal_condition["card"]
			var script_id= removal_condition["script_id"]
			card.remove_extra_script(script_id)

	removal_conditions = []
	extra_script_removal_conditions = []
	cards_with_extra_scripts = []
	for child in get_children():
		remove_child(child)
		child.queue_free()
	_objects = []
	cfc.flush_cache()

# Called when the node enters the scene tree for the first time.
func _ready():
	scripting_bus.connect("after_scripting_event_triggered", self, "removal_checks")
	scripting_bus.connect("scripting_event_about_to_trigger", self, "early_removal_checks")


func add_script(parent_script, script_definition, remove_condition = null):
	var new_script = GameObserverItem.new()
	new_script.set_values(parent_script, script_definition)
	_objects.append(new_script)
	add_child(new_script)
	cfc.flush_cache()
	if remove_condition:
		add_script_removal_effect(parent_script, new_script, 0, remove_condition)
		
func add_script_removal_effect(_parent_script,subject, script_id = 0, remove_condition = null):
	if !remove_condition:
		return false

	var remove_condition_arr = remove_condition
	var filters = {}
	if typeof(remove_condition) == TYPE_DICTIONARY:
		remove_condition_arr = remove_condition.get("event", "")
		filters = remove_condition.get("event_filters", {})
	
	if typeof(remove_condition_arr) == TYPE_STRING:
		remove_condition_arr = [remove_condition_arr]
	
	#the events already on the stack can't end it: the effect starts during
	#them (Enhanced Olfaction's discount "until the next card played", gained
	#in response to a card being played: that card's card_played event is
	#sent once its responses are done)
	var events_in_progress = gameData.theStack.stack.duplicate()
	for remove_condition_str in remove_condition_arr:
		if script_id:
			extra_script_removal_conditions.append({"event": remove_condition_str, "event_filters": filters, "card": subject, "script_id": script_id, "events_in_progress": events_in_progress})
			cards_with_extra_scripts.append(subject)
		else:
			removal_conditions.append({"event": remove_condition_str, "filters": filters, "object": subject, "events_in_progress": events_in_progress})

func early_removal_checks(
		trigger_card = null,
		trigger: String = "manual",
		trigger_details: Dictionary = {},
		run_type := CFInt.RunType.NORMAL):
	return removal_checks(trigger_card, "before_" + trigger, trigger_details, run_type)

func removal_checks(
		trigger_card = null,
		trigger: String = "manual",
		trigger_details: Dictionary = {},
		run_type := CFInt.RunType.NORMAL):

#TODO maybe when game is paused, need to add a callback
#if we give up then we lose some signals which isn't good
#	if cfc.game_paused:		
#		return

	if run_type != CFInt.RunType.NORMAL:
		return
	
	var to_remove = []
	
	for removal_condition in removal_conditions:
		if matches_condition(trigger_card, trigger, trigger_details, removal_condition):
			var object = removal_condition["object"]
			_objects.erase(object)
			remove_child(object)
			object.queue_free()
			to_remove.append(removal_condition)
	if to_remove:
		cfc.flush_cache()
	for v in to_remove:
		removal_conditions.erase(v)
	
	to_remove = []	
	for removal_condition in extra_script_removal_conditions:
		if matches_condition(trigger_card, trigger, trigger_details, removal_condition):
			var card = removal_condition["card"]
			var script_id = removal_condition["script_id"]
			card.remove_extra_script(script_id)
			to_remove.append(removal_condition)
			cards_with_extra_scripts.erase(card)
	for v in to_remove:
		extra_script_removal_conditions.erase(v)	

func get_cards_with_extra_scripts():
	return cards_with_extra_scripts

func matches_condition(
		trigger_card = null,
		trigger: String = "manual",
		trigger_details: Dictionary = {},
		removal_condition: Dictionary = {}):
	if !removal_condition:
		return false
		
	if removal_condition.get("event", "") != trigger:
		return false

	var origin_event = trigger_details.get("origin_event", null)
	if origin_event and origin_event in removal_condition.get("events_in_progress", []):
		return false
		
	var filters = removal_condition.get("event_filters", {}).duplicate()
	if !filters:
		return true

	var owner_card = removal_condition.get("card", trigger_card)
	
	if filters.has("trigger"):
		var to_compare_trigger = filters.get("trigger")
		to_compare_trigger = SP._get_subjects_simplified(to_compare_trigger,owner_card )
		if to_compare_trigger != trigger_card:
			return false
		filters.erase("trigger")

	#the trigger card's state (Recruitment Drive: ends when an ally is played)
	if filters.has("filter_state_trigger"):
		if !is_instance_valid(trigger_card)\
				or !SP.check_validity(trigger_card, filters, "trigger", owner_card):
			return false
		filters.erase("filter_state_trigger")

	#fishy, not sure what card to compare it to at the moment...
	var result =  cfc.ov_utils.matches_filters( filters, owner_card, trigger_details)
	return result

func load_from_json(dict):
	if !dict:
		#this is a valid use case at least with Testsuite, we need to bail before reset
		#because Testsuite has preloaded the scenario rules and we don't want to reset them
		return
			
	reset()
		
	var _overrides = dict["function_overrides"]
	for key in 	_overrides:
		function_overrides[key] = []
		var overrides = _overrides[key]
		for override in overrides:
			var saved_guid = override.owner_guid
			var actual_guid = cfc.NMAP.board.loadgame_translate_guid(saved_guid)
			function_overrides[key].append(
				{
					"owner": guidMaster.get_object_by_guid(actual_guid),
					"override": override.override
				}
			)
			
	var _my_objects = dict["_objects"]
	for obj in _my_objects:
		add_script(obj["parent_script"], obj["script_definition"])

	var _removal_conditions = dict["removal_conditions"]
	for removal_condition in _removal_conditions: 
		var saved_guid = removal_condition.object_guid
		var actual_guid = cfc.NMAP.board.loadgame_translate_guid(saved_guid)		
		removal_conditions.append({
			"event": removal_condition.event,
			"filters": removal_condition.filters,
			"object": guidMaster.get_object_by_guid(actual_guid)
		})
	

	var _extra_script_removal_conditions = dict["extra_script_removal_conditions"]
	for extra_script_removal_condition in _extra_script_removal_conditions: 
		var saved_guid = extra_script_removal_condition.card_guid
		var actual_guid = cfc.NMAP.board.loadgame_translate_guid(saved_guid)			
		extra_script_removal_conditions.append({
			"event": extra_script_removal_condition.event,
			"event_filters": extra_script_removal_condition.event_filters,
			"card": guidMaster.get_object_by_guid(actual_guid),
			"script_id": extra_script_removal_condition.script_id
		})	

	var _cards_with_extra_scripts = dict["cards_with_extra_scripts"]
	for card in _cards_with_extra_scripts: 
		var saved_guid = card
		var actual_guid = cfc.NMAP.board.loadgame_translate_guid(saved_guid)
		_cards_with_extra_scripts.append(guidMaster.get_object_by_guid(actual_guid))
	

func export_to_json():	
	var _overrides = {}
	for key in 	function_overrides:
		_overrides[key] = []
		var overrides = function_overrides[key]
		for override in overrides:
			_overrides[key].append(
				{
					"owner_guid": guidMaster.get_guid(override.owner),
					"override": override.override
				}
			)
	var _my_objects = []
	for obj in _objects:
		var data = obj.export_to_json()
		_my_objects.append(data)

   #{"event": remove_condition_str, "filters": filters, "object": subject}
	var _removal_conditions := []
	for removal_condition in removal_conditions: 
		_removal_conditions.append({
			"event": removal_condition.event,
			"filters": removal_condition.filters,
			"object_guid": guidMaster.get_guid(removal_condition.object)
		})
	

	#{"event": remove_condition_str, "event_filters": filters, "card": subject, "script_id": script_id}
	var _extra_script_removal_conditions:= []
	for extra_script_removal_condition in extra_script_removal_conditions: 
		_extra_script_removal_conditions.append({
			"event": extra_script_removal_condition.event,
			"event_filters": extra_script_removal_condition.event_filters,
			"card_guid": guidMaster.get_guid(extra_script_removal_condition.card), 
			"script_id": extra_script_removal_condition.script_id
		})	

	var _cards_with_extra_scripts:= []
	for card in cards_with_extra_scripts: 
		_cards_with_extra_scripts.append(card.get_guid())	
		
	var result = {
		"removal_conditions": _removal_conditions,
		"extra_script_removal_conditions":  _extra_script_removal_conditions,
		"cards_with_extra_scripts": _cards_with_extra_scripts,
		"function_overrides" : _overrides,
		"_objects": _my_objects
	}	
	
	return result	
