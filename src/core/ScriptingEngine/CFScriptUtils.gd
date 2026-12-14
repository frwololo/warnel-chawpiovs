# Card Gaming Framework ScriptingEngine Utilities
#
# This is a library of static functions we had to separate to avoid
# cyclic dependencies
#
# This class needs to have no references to [ScriptingObject]
class_name CFScriptUtils
extends Reference

const _alteration_super_cache := {
	"properties": {},
	"wildcard_properties" : {},
	#wildcard alterants with "trigger": "self": they only alter their own
	#card. {property prefix: {obj: true}}
	"wildcard_self_properties" : {},
	#altered_properties_with_prefix results, for one frame
	"prefix_results": {},
	"prefix_results_frame": -1,
	"container_names": [],
	"script_alterants": {},
	"initialized": false
}


# Finds all values in a dictionary (including nested dictionaries)
# where the key matches the given target_key.
# Supports nested dictionaries and lists containing dictionaries.
static func find_all_values_by_key(container, target_key: String) -> Array:
	var results: Array = []

	if typeof(container) == TYPE_DICTIONARY:
		for key in container.keys():
			if str(key) == target_key:
				results.append(container[key])
			else:
				results+= find_all_values_by_key(container[key], target_key)  # Recursively search deeper
	elif typeof(container) == TYPE_ARRAY:
		for item in container:
			results+= find_all_values_by_key(item, target_key) # Search inside arrays too	
	else:
		return []
			

	return results

#the dictionaries (at any depth) that have this key
static func find_all_dicts_with_key(container, target_key: String) -> Array:
	var results: Array = []
	if typeof(container) == TYPE_DICTIONARY:
		if container.has(target_key):
			results.append(container)
		for key in container.keys():
			results += find_all_dicts_with_key(container[key], target_key)
	elif typeof(container) == TYPE_ARRAY:
		for item in container:
			results += find_all_dicts_with_key(item, target_key)
	return results

static func game_has_script_alterants(trigger):
	if !_alteration_super_cache["initialized"]:
		return {}
	return _alteration_super_cache["script_alterants"].get(trigger, {})

static func game_has_alterants(trigger):
	if !_alteration_super_cache["initialized"]:
		return {}
	return _alteration_super_cache["properties"].get(trigger, {})


#which properties starting with prefix can be altered by something in the
#game: {"wildcard": true if an alterant alters all of them (trait_*),
#"names": the ones altered by name}. Before the cache is initialized,
#anything can be altered (wildcard)
#"wildcard_cards": when every wildcard alterant has "trigger": "self", the
#cards they can alter ({card: true}), wildcard is then false for the others.
#"names" leaves out the names only expanded from those self wildcards
static func altered_properties_with_prefix(prefix: String) -> Dictionary:
	var frame = Engine.get_idle_frames()
	if _alteration_super_cache["prefix_results_frame"] != frame:
		_alteration_super_cache["prefix_results"] = {}
		_alteration_super_cache["prefix_results_frame"] = frame
	if _alteration_super_cache["prefix_results"].has(prefix):
		return _alteration_super_cache["prefix_results"][prefix]
	var result = _altered_properties_with_prefix(prefix)
	_alteration_super_cache["prefix_results"][prefix] = result
	return result

static func _altered_properties_with_prefix(prefix: String) -> Dictionary:
	var result = {"wildcard": false, "names": [], "wildcard_cards": {}}
	if !_alteration_super_cache["initialized"]:
		result["wildcard"] = true
		return result
	var self_sources = {}
	for key in _alteration_super_cache["wildcard_properties"]:
		if !_alteration_super_cache["wildcard_properties"][key]:
			continue
		if !(prefix.begins_with(key) or key.begins_with(prefix)):
			continue
		var self_objs = _alteration_super_cache["wildcard_self_properties"].get(key, {})
		for obj in _alteration_super_cache["wildcard_properties"][key]:
			if self_objs.has(obj):
				self_sources[obj] = true
			else:
				#this wildcard can alter any card
				result["wildcard"] = true
				return result
	result["wildcard_cards"] = self_sources
	for key in _alteration_super_cache["properties"]:
		if !key.begins_with(prefix):
			continue
		for obj in _alteration_super_cache["properties"][key]:
			if !self_sources.has(obj):
				result["names"].append(key)
				break
	return result

static func is_alterants_super_cache_initialized() -> bool:
	return _alteration_super_cache["initialized"]

static func reset_alterants_super_cache():
	_alteration_super_cache["properties"] = {}
	_alteration_super_cache["wildcard_properties"] = {}
	_alteration_super_cache["wildcard_self_properties"] = {}
	_alteration_super_cache["prefix_results"] = {}
	_alteration_super_cache["container_names"] = []
	_alteration_super_cache["script_alterants"] = {}
	_alteration_super_cache["initialized"] = false
	#values cached so far were computed against the previous list of
	#alterant sources
	cfc.flush_cache(true)
	
static func init_alterants_super_cache():
	reset_alterants_super_cache()
		
	var scriptables_array :Array =\
		cfc.get_tree().get_nodes_in_group("scriptables")
	
	scriptables_array +=\
			cfc.get_tree().get_nodes_in_group("cards")
	
	for obj in scriptables_array:
		add_update_alterant_super_cache_object(obj)

	if CFConst.ALTERANTS_ALLOWED_PILES:
		var hero_zones = ["hand"] + CFConst.HERO_GRID_SETUP.keys()
		_alteration_super_cache["container_names"] = ["board"]
		for zone in CFConst.ALTERANTS_ALLOWED_PILES:
			if zone in hero_zones:
				for i in gameData.get_team_size():
					var hero_id = i+1
					_alteration_super_cache["container_names"].append(zone + str(hero_id))
			else:
				_alteration_super_cache["container_names"].append(zone)

	_alteration_super_cache["initialized"] = true
	#values computed while the list was being rebuilt (or before, during a
	#load) may have missed alterant cards: they are computed again
	cfc.flush_cache(true)
	return

static func add_update_alterant_super_cache_object(obj):
	_alteration_super_cache["prefix_results"] = {}
	var all_scripts = obj.retrieve_all_scripts()
	if all_scripts.has("script_alterants"):
		var data = all_scripts["script_alterants"]
		for board_state in data:
			var scripts = data[board_state]
			for entry in scripts:
				var script = entry["script"]
				for trigger in script:
					if !_alteration_super_cache["script_alterants"].has(trigger):
						_alteration_super_cache["script_alterants"][trigger] = {}
					_alteration_super_cache["script_alterants"][trigger][obj] = true
		
	for alterant in find_all_dicts_with_key(all_scripts, "filter_property_name"):
		var wildcard_property = str(alterant["filter_property_name"])
		if wildcard_property.ends_with("*") and alterant.get("trigger", "") == "self":
			wildcard_property = wildcard_property.substr(0, wildcard_property.length() - 1)
			if !_alteration_super_cache["wildcard_self_properties"].has(wildcard_property):
				_alteration_super_cache["wildcard_self_properties"][wildcard_property] = {}
			_alteration_super_cache["wildcard_self_properties"][wildcard_property][obj] = true
	var altered_properties = find_all_values_by_key(all_scripts, "filter_property_name")
	for property in altered_properties:
		if property.ends_with("*"):
			property = property.substr(0, property.length() - 1)
			if ! _alteration_super_cache["wildcard_properties"].has(property):
				_alteration_super_cache["wildcard_properties"][property] = {}
			_alteration_super_cache["wildcard_properties"][property][obj] = true
		else:
			if ! _alteration_super_cache["properties"].has(property):
				_alteration_super_cache["properties"][property] = {}				
			_alteration_super_cache["properties"][property][obj] = true

# Handles modifying the intensity of tasks based on altering scripts on cards
#
# Returns a Dictionary holding two keys
# * value_alteration: The total modification found from all alterants
# * alterants_details: A dictionary where each key is the Card object
# 	of each alterant, and each value is the modification done by that
#	specific alterant.
static func get_altered_value(
		_owner,
		task_name: String,
		task_properties: Dictionary,
		value: int,
		subject = null) -> Dictionary:

#	var fn = "CFScriptUtils.get_altered_value"
#	var fn_uncached = fn + " uncached"
#	cfc.start_performance_tick(fn)

#	if task_properties.get("property_name", "") == "health" and !_owner.is_faceup:
#		var _tmp = 1

	var property_name = task_properties.get(SP.KEY_PROPERTY_NAME, "")
	var preloaded_objs = []
	#bypass the whole calculation if we know that no item in the game alters this
	if _alteration_super_cache["initialized"] and property_name:	
		for key in _alteration_super_cache["wildcard_properties"]:
			if property_name.begins_with(key):
				if ! _alteration_super_cache["properties"].has(property_name):	
					_alteration_super_cache["properties"][property_name] = _alteration_super_cache["wildcard_properties"][key].duplicate()
				else:
					for obj in _alteration_super_cache["wildcard_properties"][key]:
						_alteration_super_cache["properties"][property_name][obj] = _alteration_super_cache["wildcard_properties"][key][obj]
				break			

		preloaded_objs = _alteration_super_cache["properties"].get(property_name, {}).keys()
		if !preloaded_objs:
#			cfc.stop_performance_tick(fn)
			return {
					"value_alteration": 0,
					"alterants_details": {}
				}			
					
	# The key for the alterant cache is the hash of the
	# values passed to this function.
	# This is the only way to compare dicts.
	var alterant_cache_key = {
		"_owner_card": _owner,
		"task_name": task_name,
		"task_properties": task_properties,
		"value": value,
		"subject": subject,
	}.hash()
	var return_dict: Dictionary
	# If we've already performed this alterant engine run, we just
	# use the previously discovered value.
	if cfc.alterant_cache.get(alterant_cache_key):
		return_dict = cfc.alterant_cache[alterant_cache_key]
	else:
		cfc.start_performance_tick("alterants: computed (cache miss)")
		var value_alteration := 0
		var alterants_details := {}
		var scriptables_array :Array =\
			cfc.get_tree().get_nodes_in_group("scriptables")
		
		if preloaded_objs:
			var container_names = _alteration_super_cache.get("container_names", [])
			if container_names:
				for obj in preloaded_objs:
					if !is_instance_valid(obj):
						continue
					if obj.get_parent().name.to_lower() in container_names:
						scriptables_array.append(obj)
			else:				
				scriptables_array += preloaded_objs
			scriptables_array += gameData.theGameObserver.get_cards_with_extra_scripts()
		else:
			scriptables_array +=\
					cfc.get_tree().get_nodes_in_group("cards")
		
		#remove duplicates
		var unique:= {}
		for key in scriptables_array:
			if !is_instance_valid(key):
				continue
			unique[key] = true
		scriptables_array = unique.keys()

#		if task_properties.get("property_name", "") == "trait_aerial" and _owner.get_property("shortname", "") == "Hope Summers":
#			var _tmp = 1
		
		for obj in scriptables_array:
			var alterants_key = obj.get_alterants_key()
			if !alterants_key:
				continue				
			var scripts = obj.retrieve_scripts(alterants_key)
			# We select which scripts to run from the card, based on it state
			var state_scripts_data = obj.retrieve_current_state_scripts(scripts)
			var state_scripts = state_scripts_data["state_scripts"]
			if scripts.get("_breakpoint"):
				obj.script_breakpoint()
			# To avoid unnecessary operations
			# we evoke the AlterantEngine only if we have something to execute
			var task_details = _generate_trigger_details(task_name, task_properties)
			if len(state_scripts):
#				if task_properties.get("property_name", "") == "thwart" and _owner.get_property("shortname", "") == "Rocket Raccoon":
#					var _tmp = 1				
				var alteng = cfc.alterant_engine.new(
						_owner,
						obj,
						state_scripts,
						task_details,
						subject)
				if not alteng.all_alterations_completed:
					yield(alteng,"alterations_completed")
				value_alteration += alteng.alteration
				# We don't want to register alterants which didn't modify the number.
				if alteng.alteration != 0:
					# Each key in the alterants_details dictionary is the
					# card object of the alterant. The value is the alteration
					# this alterant has added to the total.
					alterants_details[obj] = alteng.alteration
		# As a general rule, we don't want a positive number to turn
		# negative (and the other way around) due to an alteration
		# For example: if a card says, "decrease all costs by 3",
		# we don't want a card with 1 cost, to end up giving the player 2 money.
		if !(property_name in CFConst.ALTERANTS_CAN_CHANGE_SIGN):
			if value < 0 and value + value_alteration > 0:
				# warning-ignore:narrowing_conversion
				value_alteration = abs(value)
			elif value > 0 and value + value_alteration < 0:
				value_alteration = -value
		return_dict = {
			"value_alteration": value_alteration,
			"alterants_details": alterants_details
		}
		# If this is the first time we discover this alteration value
		# we also store it in our alterant cache
		cfc.alterant_cache[alterant_cache_key] = return_dict
		cfc.stop_performance_tick("alterants: computed (cache miss)")
#	cfc.stop_performance_tick(fn)
	return(return_dict)

# Parses a [ScriptTask]'s properties and extracts the details a [ScriptAlter]
# needs to check if its allowed to modify that task.
static func _generate_trigger_details(task_name, task_properties) -> Dictionary:
	var details = {
		SP.KEY_TAGS: task_properties.get(SP.KEY_TAGS),
		SP.TRIGGER_TASK_NAME: task_name}
	# This dictionary key is a ScriptEngine task name which can be modified
	# by alterants. The value is an array or task properties we need to pass
	# to the trigger filter, to check if this task is relevant to be altered.
	var details_needed_per_task := {
		"mod_tokens": [SP.KEY_TOKEN_NAME,],
		"mod_counter": [SP.KEY_COUNTER_NAME,],
		"modify_properties": [
			SP.TRIGGER_PROPERTY_NAME,
			SP.KEY_MODIFICATION,
			SP.TRIGGER_PREV_COUNT,
			SP.TRIGGER_NEW_COUNT,
		],
		"spawn_card": [SP.KEY_CARD_NAME,],
		"get_token": [SP.KEY_TOKEN_NAME,],
		"get_property": [SP.KEY_PROPERTY_NAME,],
		"get_counter": [SP.KEY_COUNTER_NAME,],}
	for property in details_needed_per_task.get(task_name,[]):
		details[property] = task_properties.get(property)
	return(details)
