# This is a parent class containing the methods for lookup of subjects
# and script properties.
#
# It is typically never instanced directly.
class_name ScriptObject
extends Reference

var interaction_authorized_user_id
var user_interaction_status =  CFConst.USER_INTERACTION_STATUS.NOT_CHECKED_YET

var user
# Sent when the _init() method has completed
# warning-ignore:unused_signal
signal primed

# Stores the details arg passed the signal to use for filtering
var trigger_details : Dictionary
#the scripting engine running this task, if any (decision slots)
var parent_sceng = null
var trigger: String
# The object which owns this Task
var owner
# The subjects is typically a `Card` object
# in the future might be other things
var subjects := []

# The name of the method to call in the ScriptingEngine
# to implement this task
var script_name: String
# Storage for all details of the task definition
var script_definition : Dictionary
# Used by the ScriptingEngine to know if the task
# has finished processing targetting and optional confirmations
var is_primed := false
# If true if this task is valid to run.
# A task is invalid to run if some filter does not match.
var is_valid := true
# The amount of subjects card the script requested to modify
# We use this to compare against costs during dry_runs
#
# This is typically set during the _find_subjects() call
var requested_subjects: int
# The card which triggered this script.
var trigger_object: Node
# Stores the subjects discovered by the task previous to this one
var prev_subjects := []
var all_prev_subjects := []
var alternate_cost_required = null


var my_stored_integer = null

#the definitions of the next tasks of the same script that act on this
#task's subjects (subject "previous", in a row): what a target picked here
#will undergo (targeting arrow colour)
func _tasks_acting_on_my_subjects() -> Array:
	var result = []
	if !parent_sceng or !is_instance_valid(parent_sceng) or !"scripts_queue" in parent_sceng:
		return result
	var queue: Array = parent_sceng.scripts_queue
	var index = queue.find(self)
	if index < 0:
		return result
	for i in range(index + 1, queue.size()):
		var definition = queue[i].script_definition
		if typeof(definition) != TYPE_DICTIONARY or definition.get(SP.KEY_SUBJECT, "") != SP.KEY_SUBJECT_V_PREVIOUS:
			break
		result.append(definition)
	return result

func set_stored_integer(value:int):
	my_stored_integer = int(value)
	owner.script_variables["my_stored_integer"] = my_stored_integer

func get_stored_integer_as_int() -> int:
	if my_stored_integer:
		return my_stored_integer
	return 0

func set_prev_subjects(new_subjects):
	#A script run by execute_scripts starts with the parent task's previous
	#subjects (trigger_details "prev_subjects"). They only stand in until a
	#task of this script has subjects: after that, "previous" is that task.
	#Okoye's Special: "nop" chooses a Wakanda character, then add_script on
	#"previous" went to the parent's previous (Dora Milaje) instead
	if prev_subjects and trigger_details.get("prev_subjects") and !new_subjects:
		#keep the previous subjects forced by the parent script
		return
	prev_subjects = new_subjects
	parse_prev_subject_replacements()	

# prepares the properties needed by the script to function.
func _init(_owner, script: Dictionary,  _trigger_object = null, 	_trigger_details := {}) -> void:
	# We store the card which executes this task
	owner = _owner
	if _trigger_details.has("trigger_type"):
		trigger = _trigger_details["trigger_type"]
	else:
		trigger = ""
		
	if _trigger_details.has("prev_subjects"):
		set_prev_subjects(_trigger_details["prev_subjects"])
		
	trigger_details = _trigger_details
	# We store all the task properties in our own dictionary
	script_definition = script
	trigger_object = _trigger_object
	user_interaction_status =  CFConst.USER_INTERACTION_STATUS.NOT_CHECKED_YET
	parse_replacements()
	cfc.ov_utils.parse_additional_script_replacements(self)

func get_property_raw(property: String, default = null):
	if default == null:
		default = SP.get_default(property)
	
	return script_definition.get(property,default)
	
# Returns the specified property of the string.
# Also sets appropriate defaults when then property has not beend defined.
# A default value can also be passed directly, which is useful when
# ScriptingEngine has been extended by custom tasks.
#
# property can also compute an if/then/else dictionary
func get_property(property: String, default = null, subscript_definition = null, root = null):
	if default == null:
		default = SP.get_default(property)
#	var found_value = lookup_script_property(script_definition.get(property,default))

	if !is_instance_valid(owner):
		return default

	
	var result = ""

	if owner.script_variables:
		var res = owner.script_variables.get(property, null)
		if res != null:
			match typeof(res):
				TYPE_ARRAY:
					result = res.duplicate()
					return result
				_:
					return res	

	if (subscript_definition != null):
			#used for recursive calls of if/then/else
		result = subscript_definition
	elif root!= null:
		result = root.get(property,default)
	else:
		result = script_definition.get(property,default)
	
	if (typeof (result) == TYPE_STRING):
		if result.begins_with("trigger_details_"):
			result = result.replace("trigger_details_", "")
			result = trigger_details.get(result)
		elif owner.script_variables:
			var res = owner.script_variables.get(result, null)
			if res != null:
				match typeof(res):
					TYPE_ARRAY:
						result = res.duplicate()
						return result
					_:
						return res	
	
	#if then else special case. Todo could this maybe go into a more generic location to work on all script variables ?
	if (typeof (result) == TYPE_DICTIONARY):
		if result.has("if"):
			var _if = result["if"]
			var func_name = _if["func_name"]
			var params = _if.get("func_params", {})
			var if_check_result = cfc.ov_utils.func_name_run(owner, func_name, params, self)	
#			var if_check_result = owner.call(func_name, params, self)

			#asked to compare int results
			var comparison = _if.get("comparison", "")
			if comparison:
				var value = retrieve_integer_subproperty("comparison_value", _if, 0)
				if_check_result = CFUtils.compare_numbers(if_check_result,value,comparison)
			if (if_check_result):
				return get_property(property, default, result.get("then", null), root)
			else:
				return get_property(property, default, result.get("else", null), root)
		elif result.has("func_name"):
			var params = result.get("func_params", {})
			result = cfc.ov_utils.func_name_run(self.owner, result["func_name"], params, self)

	if property in [SP.KEY_DEST_CONTAINER, SP.KEY_SRC_CONTAINER]:
		result = get_container_property(result)
			
	return result

func get_container_property(value):
	var from_card = null
	var from_container = null
	match value:
		"previous":
			if !prev_subjects:
				return ""
			from_card = prev_subjects[0]
		"last_target":
			from_card = gameData.last_target
		"last_target_container":
			from_container = gameData.last_target_container
		"find": 
			var all_containers = ["deck_villain", "discard_villain", "set_aside", "board"]
			for i in gameData.get_team_size():
				var hero_id = i + 1
				for zone in ["hand", "deck", "discard"]:
					all_containers.append(zone + str(hero_id))
			return all_containers				
				
	if from_card:
		from_container = from_card.get_parent()
		if !from_container or from_container == cfc.NMAP.board:
			return ""
	if from_container:
		var result =  from_container.name.to_lower()
		return result		
	
	return value
	
func get_sub_property(property: String, root, default = null):
	return get_property(property, default, null, root)	
#
#
#func lookup_script_property(found_value):
#	if typeof(found_value) == TYPE_DICTIONARY and found_value.has("lookup_property"):
#		var lookup_property = found_value.get("lookup_property")
#		var value_key = found_value.get("value_key")
#		var default_value = found_value.get("default")
#		var owner_name = owner.name
#		if "canonical_name" in owner:
#			owner_name = owner.canonical_name
#		var value = cfc.card_definitions[owner.canonical_name]\
#				.get(lookup_property, {}).get(value_key, default_value)
#		if found_value.get("is_inverted"):
#			value *= 1
#		return(value)
#	return(found_value)

#Subjects the engine found by itself when the task was primed (tutor,
#boardseek or "find" without a selection, or "previous"): the
#ScriptingEngine finds them again when the task runs, after the costs are
#paid (see ScriptingEngine._find_subjects_after_costs). Cleared whenever the
#subjects are set from elsewhere (replacement effects, tasks built by code)
var find_again_after_costs := false

func set_subjects(new_subjects):
	find_again_after_costs = false
	match typeof(new_subjects):
		TYPE_ARRAY:
			subjects = new_subjects
		TYPE_OBJECT:
			if new_subjects as Card:
				subjects = [new_subjects]
			else:
				var _error = 1
		_:
			var _error = 1
			

func network_prepaid_sanity_check(enable_correction = true) -> bool:
	var prepayment = get_property("network_prepaid", null)
	if null == prepayment:
		return true
	#prepayment should be an array of GUID
	var result = []
	var to_return = true
	for uid in prepayment["subjects"]:
		if guidMaster.is_guid(uid):
			result.append(guidMaster.get_object_by_guid(uid))
		else:
			result.append(uid)
		
	if result.size() != subjects.size():
		to_return = false
	else:
		for i in result.size():
			if result[i] != subjects[i]:
				to_return = false
				break

	if !to_return:
		if enable_correction:
			subjects = result
			var backup = cfc._debug
			cfc.LOG_DICT(
				{
					"error": "BUG: Subjects incorrect",
					"network_prepaid" :prepayment,
					"script_name": script_name,
					"script_definition": script_definition
						
				}
				)
			
			cfc._debug = backup
	return to_return
		
		
#TODO MULTIPLAYER_MODIFICATION
#TODO move this outside of core classes
var _network_prepaid_called = false
func _network_prepaid():
	_network_prepaid_called = true
	var prepayment = get_property("network_prepaid", null)
	if null == prepayment:
		return null
	#prepayment should be an array of GUID
	var result = []
	for uid in prepayment["subjects"]:
		if guidMaster.is_guid(uid):
			result.append(guidMaster.get_object_by_guid(uid))
		else:
			result.append(uid)
		
	return {
		"is_valid": prepayment["is_valid"],
		"subjects": result
		}

func set_subjects_from_network_prepaid():
	var prepaid = _network_prepaid()
	if (null != prepaid):
		user_interaction_status =  CFConst.USER_INTERACTION_STATUS.DONE_NETWORK_PREPAID
		set_subjects(prepaid["subjects"])
		is_valid = prepaid["is_valid"]
		return prepaid
	return null		
	
# Figures out what the subjects of this script is supposed to be.
#
# Returns a Card object if subjects is defined, else returns null.
func _find_subjects(stored_integer := 0, run_type:int = CFInt.RunType.NORMAL) -> Array:
	#TODO MULTIPLAYER_MODIFICATION
	var prepaid = set_subjects_from_network_prepaid()
	if (null != prepaid):
		find_again_after_costs = _subjects_found_by_engine()
		return prepaid["subjects"]

	var result = _local_find_subjects(stored_integer, run_type)

	if result is GDScriptFunctionState: # Still working.
		result = yield(result, "completed")	
	
	set_subjects(result)
	find_again_after_costs = _subjects_found_by_engine()
	return subjects

#true for the subjects of a non-cost task that no player chose (see
#find_again_after_costs). A selection or a target is a decision, made once
func _subjects_found_by_engine() -> bool:
	if get_property(SP.KEY_IS_COST):
		return false
	if get_property(SP.KEY_NEEDS_SELECTION):
		return false
	#a random pick is made once, when primed: finding again would draw again
	#and pick another card than the one announced (StackEventDisplay shows
	#the primed subjects). Stop the Presses!: "move card to board (Robbie
	#Robertson)" announced, another Daily Bugle support put into play
	if get_property(SP.KEY_SORT_BY) == "random":
		return false
	#a card at an index of a pile ("top"): the pile as it is when the task
	#runs. The Hood's Foul Play, "discard the top card" twice: primed
	#together, both were the same card, discarded once. Not a random index
	#(same reason as sort_by random)
	if get_property_raw(SP.KEY_SUBJECT) == SP.KEY_SUBJECT_V_INDEX:
		return str(get_property(SP.KEY_SUBJECT_INDEX)) != SP.KEY_SUBJECT_INDEX_V_RANDOM
	#"find" is a tutor once primed (preprocess_subject_definition)
	return get_property_raw(SP.KEY_SUBJECT) in [
		SP.KEY_SUBJECT_V_TUTOR,
		SP.KEY_SUBJECT_V_BOARDSEEK,
		SP.KEY_SUBJECT_V_PREVIOUS,
		"find"
	]


#cards of the collection matching "collection_filter" (card definition
#properties; a list is any of its values), one per name, put in
#removed_from_game for a tutor (Armed to the Teeth: a Weapon upgrade from any
#aspect). Owned by the script's owner, who puts them into play
func preload_collection():
	var filter: Dictionary = get_property("collection_filter", {})
	var owner_id = owner.get_owner_hero_id()
	var existing = {}
	for card in cfc.NMAP["removed_from_game"].get_all_cards():
		existing[card.get_property("_code")] = card
	var names = {}
	for code in cfc.card_definitions:
		var definition = cfc.card_definitions[code]
		var matches = true
		for key in filter:
			var value = definition.get(key)
			var wanted = filter[key]
			if typeof(wanted) == TYPE_ARRAY:
				matches = value in wanted
			else:
				matches = (str(value) == str(wanted))
			if !matches:
				break
		if !matches or names.has(definition.get("Name")):
			continue
		names[definition.get("Name")] = true
		if existing.has(code):
			continue
		var card = cfc.instance_card(code, owner_id)
		if card:
			cfc.NMAP["removed_from_game"].add_child(card)
			#its idle state and scale, as for any card put in a pile
			#(it was shown at its full size once attached somewhere)
			card._determine_idle_state()

func preload_hero_collection():
	var collection = gameData.globals.get("hero_collection")
	if collection:
		return collection
		
	var existing_heroes = {}
	var existing_cards = cfc.NMAP["removed_from_game"].get_all_cards()
	for card in existing_cards:
		if card.get_property("type_code") == "hero":
			existing_heroes[card.get_property("_code")] = card
	for hero_id in cfc.hero_ids:
		if existing_heroes.has(hero_id):
			continue
		var card = cfc.instance_card(hero_id, 0)
		cfc.NMAP["removed_from_game"].add_child(card)
		card._determine_idle_state()
		existing_heroes[hero_id] = card
	
	gameData.globals["hero_collection"] = existing_heroes
	return  gameData.globals["hero_collection"]

#Every client reaches this point, deciding or not: the slot is reserved here,
#before the authority check, so that all clients reserve it in the same order
func _reserve_decision_slot(task_run_type: int, origin: String, authorized: bool) -> void:
	if parent_sceng and is_instance_valid(parent_sceng) and parent_sceng.has_method("reserve_decision_slot"):
		parent_sceng.reserve_decision_slot(task_run_type, origin + " " + str(script_name), authorized)

#deciding client: a target or selection waits for this client's earlier
#deferred decisions (see GlobalScriptStack.wait_for_earlier_deferred_decisions)
func _wait_for_earlier_decisions(task_run_type: int):
	if task_run_type == CFInt.RunType.BACKGROUND_COST_CHECK:
		return null
	if parent_sceng and is_instance_valid(parent_sceng) and parent_sceng.has_method("wait_for_earlier_decisions"):
		var wait = parent_sceng.wait_for_earlier_decisions()
		if wait is GDScriptFunctionState and wait.is_valid():
			yield(wait, "completed")
			return true
	return null

#A background cost check of a triggered script only asks "could this be done?",
#so the answer must not depend on which client decides: before, it failed on
#every client but the deciding one (no target allowed), the optional script was
#dropped there, and those clients never waited for the decision (Daredevil's
#thwart_happened: two 5s timeouts). Manual plays keep the check, it tells
#whether this player may play the card.
func _blocked_by_authority(task_run_type: int, authorized: bool) -> bool:
	if authorized:
		return false
	if task_run_type == CFInt.RunType.BACKGROUND_COST_CHECK and !str(trigger).begins_with("manual"):
		return false
	return true

#runs "find_subjects" locally, does not store the result
#this allows to run a "find subjects" activity within
#the context of this scrpt, without impacting it
#useful for sub scripts	
func _local_find_subjects(stored_integer := 0, run_type:int = CFInt.RunType.NORMAL, overrides:Dictionary = {}):
	cfc.add_ongoing_process(self, "_local_find_subjects")		
	var subjects_array := []

	var interaction_authority:UserInteractionAuthority = UserInteractionAuthority.new(owner, trigger_object, trigger, trigger_details, run_type)
	var interaction_authorized = interaction_authority.interaction_authorized()
	
	var backup_definition = self.script_definition
	#a lookup with overrides (get_param_subject, retrieve_subjects...) only
	#returns cards: it leaves this task's validity as it was. Midtown
	#Manhattan's indirect damage (subject: current_hero_target) was invalid
	#once the replacement looked its subject up, and was then skipped
	var backup_is_valid = is_valid
	if overrides:
		self.script_definition = overrides
#	for key in overrides:
#		self.script_definition[key] = overrides[key]
	
	self.script_definition = cfc.ov_utils.preprocess_subject_definition(self)
	
#	var subject = overrides.get("subject", get_property(SP.KEY_SUBJECT))
	var subject = get_property_raw(SP.KEY_SUBJECT)

	var preload_func = get_property_raw("preload")
	if preload_func:
		call(preload_func)
	
	#replace targeting with selection (optional)
	if CFConst.OPTIONS.get("replace_targetting_with_selection", false):
		if subject == SP.KEY_SUBJECT_V_TARGET:
			script_definition[SP.KEY_SUBJECT] = SP.KEY_SUBJECT_V_BOARDSEEK
			script_definition[SP.KEY_SELECTION_TYPE] = "equal" 
			script_definition[SP.KEY_SELECTION_COUNT] = 1
			script_definition[SP.KEY_NEEDS_SELECTION] = true
			script_definition[SP.KEY_SUBJECT_COUNT] = "all"
			script_definition["filter_state_seek"] = script_definition["filter_state_subject"]	
	# See SP.KEY_SUBJECT doc
	
	var to_exclude = get_excluded_subjects(run_type, stored_integer)
	
	match subject:
		# Ever task retrieves the subjects used in the previous task.
		# if the value "previous" is given to the "subjects" key,
		# it simple reuses the same ones.
		SP.KEY_SUBJECT_V_PREVIOUS:
			if get_property(SP.KEY_FILTER_EACH_PREVIOUS_SUBJECT):
				# We still check all previous subjects to check that they match the filters
				# If not, we remove them from the subject list
				for c in prev_subjects:
					if SP.check_validity(c, script_definition, "subject", owner):
						subjects_array.append(c)
				if subjects_array.size() == 0:
					is_valid = false
			# With this approach, if any of the previous subjects doesn't
			# match the filter, the whole task is considered invalid.
			# But the subjects lists remains intact
			else:
				subjects_array = prev_subjects
				for c in subjects_array:
					if not SP.check_validity(c, script_definition, "subject", owner):
						is_valid = false
		SP.KEY_SUBJECT_V_ALL_PREVIOUS:
			if get_property(SP.KEY_FILTER_EACH_PREVIOUS_SUBJECT):
				# We still check all previous subjects to check that they match the filters
				# If not, we remove them from the subject list
				for c in all_prev_subjects:
					if SP.check_validity(c, script_definition, "subject", owner):
						subjects_array.append(c)
				if subjects_array.size() == 0:
					is_valid = false
			# With this approach, if any of the previous subjects doesn't
			# match the filter, the whole task is considered invalid.
			# But the subjects lists remains intact
			else:
				subjects_array = all_prev_subjects
				for c in subjects_array:
					if not SP.check_validity(c, script_definition, "subject", owner):
						is_valid = false						
		SP.KEY_SUBJECT_V_TARGET:
			_reserve_decision_slot(run_type, "target", interaction_authorized)
			if _blocked_by_authority(run_type, interaction_authorized):
				user_interaction_status = CFConst.USER_INTERACTION_STATUS.NOK_UNAUTHORIZED_USER
				cfc.remove_ongoing_process(self, "_local_find_subjects")
				if overrides:
					self.script_definition = backup_definition
					is_valid = backup_is_valid
				return []
			var c = null
			if (run_type == CFInt.RunType.BACKGROUND_COST_CHECK):
				c = _dry_run_card_targeting(script_definition, to_exclude)
			else:
				var waited = _wait_for_earlier_decisions(run_type)
				if waited is GDScriptFunctionState and waited.is_valid():
					yield(waited, "completed")
				c = _initiate_card_targeting(to_exclude)
				if c is GDScriptFunctionState && c.is_valid(): # Still working.
					c = yield(c, "completed")
			# If the target is null, it means the player pointed at nothing
			if c:
				is_valid = SP.check_validity(c, script_definition, "subject", owner)
				subjects_array.append(c)
			else:
				# If the script required a target and it didn't find any
				# we consider it invalid
				is_valid = false
			user_interaction_status = CFConst.USER_INTERACTION_STATUS.DONE_AUTHORIZED_USER	
		SP.KEY_SUBJECT_V_BOARDSEEK:
			subjects_array = _boardseek_subjects(stored_integer)
		SP.KEY_SUBJECT_V_TUTOR:
			subjects_array = _tutor_subjects(stored_integer)
		SP.KEY_SUBJECT_V_INDEX:
			subjects_array = _index_seek_subjects(stored_integer)
		SP.KEY_SUBJECT_V_TRIGGER:
			# We check, just to make sure we didn't mess up
			if trigger_object:
				is_valid = SP.check_validity(trigger_object, script_definition, "subject", owner)
				subjects_array.append(trigger_object)
			else:
				print_debug("WARNING: Subject: trigger requested, but no trigger card passed")
		SP.KEY_SUBJECT_V_SELF:
			is_valid = SP.check_validity(owner, script_definition, "subject", owner)
			subjects_array.append(owner)
		_:
			var subjects_result = cfc.ov_utils.get_subjects(self, 
					get_property_raw(SP.KEY_SUBJECT), stored_integer, run_type, trigger_details)
			if typeof(subjects_result) == TYPE_DICTIONARY:
				subjects_array = subjects_result["subjects"]
				var to_store = subjects_result.get("stored_integer", null)
				if to_store != null:
					 self.set_stored_integer(to_store)
			else:
				subjects_array = subjects_result
			for c in subjects_array:
				if not SP.check_validity(c, script_definition, "subject", owner):
					is_valid = false

	#second pass of subject exclusion for cases that need it
	if typeof(to_exclude) == TYPE_ARRAY:
		for exclude in to_exclude:
			subjects_array.erase(exclude)

	if get_property(SP.KEY_NEEDS_SELECTION):
		_reserve_decision_slot(run_type, "selection", interaction_authorized)
		if _blocked_by_authority(run_type, interaction_authorized):
			user_interaction_status = CFConst.USER_INTERACTION_STATUS.NOK_UNAUTHORIZED_USER
			cfc.remove_ongoing_process(self, "_local_find_subjects")
			if overrides:
				self.script_definition = backup_definition
				is_valid = backup_is_valid
			return []	
		if get_property(SP.KEY_SELECTION_IGNORE_SELF):
			subjects_array.erase(owner)
		var waited = _wait_for_earlier_decisions(run_type)
		if waited is GDScriptFunctionState and waited.is_valid():
			yield(waited, "completed")
		var select_return = cfc.ov_utils.select_card(
				subjects_array,  script_definition, cfc.NMAP.board, self, run_type, stored_integer)
		# In case the owner card is still focused (say because script was triggered
		# on double-click and card was not moved
		# Then we need to ensure it's unfocused
		# Otherwise its z-index will make it draw on top of the popup.
		if owner as Card and (run_type != CFInt.RunType.BACKGROUND_COST_CHECK):
			if owner.state in [Card.CardState.FOCUSED_IN_HAND]:
				# We also reorganize the whole hand to avoid it getting
				# stuck like this.
				for c in owner.get_parent().get_all_cards():
					c.interruptTweening()
					c.reorganize_self()
		if select_return is GDScriptFunctionState: # Still working.
			select_return = yield(select_return, "completed")
		# If the return is not an array, it means that the selection
		# was cancelled (either because there were not enough cards
		# or because the player pressed cancel
		# in which case we consider the task invalid
		match typeof(select_return):
			TYPE_ARRAY:
				subjects_array = select_return
			TYPE_DICTIONARY:
				alternate_cost_required = select_return["alternate_cost"]
				cfc.remove_ongoing_process(self, "_local_find_subjects")
				subjects_array = []				
				return(subjects_array)				
			_:
				#not invalid if the selection is "max"
				if get_property(SP.KEY_SELECTION_TYPE) == "max":
					pass
				else:
					is_valid = false
				subjects_array = []
		user_interaction_status = CFConst.USER_INTERACTION_STATUS.DONE_AUTHORIZED_USER	
	
	#all other use cases are handled above. If our user_interaction_status is still unset,
	#it means no interaction was required
	if user_interaction_status ==  CFConst.USER_INTERACTION_STATUS.NOT_CHECKED_YET:
		user_interaction_status =  CFConst.USER_INTERACTION_STATUS.DONE_INTERACTION_NOT_REQUIRED


	

	#post selection validity check
	var to_erase = []
	for card in subjects_array:
		if !cfc.ov_utils.check_validity_post_selection(card, self):
			to_erase.append(card)
	if to_erase:
		is_valid = false
		for c in to_erase:
			subjects_array.erase(c)
		
	if overrides:
		self.script_definition = backup_definition
		is_valid = backup_is_valid			
	cfc.remove_ongoing_process(self, "_local_find_subjects")
	return(subjects_array)


func get_excluded_subjects(run_type, stored_integer):
	var exclude_definition = get_property("subject_exclude", null)
	var to_exclude = []
	if exclude_definition:
		if typeof(exclude_definition) == TYPE_OBJECT:
			to_exclude = [exclude_definition]
		elif typeof(exclude_definition) == TYPE_ARRAY:
			pass		
		else:
			to_exclude = _local_find_subjects(stored_integer, run_type, {"subject" : exclude_definition, "subject_exclude" : ""})
	#a special payment primed in a payment window can't use the cards
	#already used for the same payment (CardTemplate.get_resource_value_as_int_special)
	for card in trigger_details.get(CFConst.PAYMENT_EXCLUDED_SUBJECTS, []):
		if !card in to_exclude:
			to_exclude.append(card)
	return to_exclude	

func _boardseek_subjects(stored_integer: int) -> Array:
	var subjects_array := []
	var subject_count = get_property(SP.KEY_SUBJECT_COUNT)
	if SP.VALUE_PER in str(subject_count):
		subject_count = count_per(
				get_property(SP.KEY_SUBJECT_COUNT),
				owner,
				get_property(get_property(SP.KEY_SUBJECT_COUNT)))
	elif str(subject_count) == SP.KEY_SUBJECT_COUNT_V_ALL:
		# When the value is set to -1, the seek will retrieve as many
		# cards as it can find, since the subject_count will
		# never be 0
		subject_count = -1
	# If the script requests a number of subjects equal to a
	# player-inputed number, we retrieve the integer
	# stored from the previous ask_integer task.
	elif str(subject_count) == SP.VALUE_RETRIEVE_INTEGER:
		subject_count = stored_integer
		if get_property(SP.KEY_IS_INVERTED):
			subject_count *= -1
	requested_subjects = int(subject_count)
	var subject_list :Array = cfc.NMAP.board.get_all_scriptables()
	
	for pile_name in CFConst.PILES_INCLUDED_IN_BOARDSEEK:
		if cfc.NMAP.has(pile_name):
			subject_list += cfc.NMAP[pile_name].get_all_cards()

	subject_list = sort_subjects(subject_list)
	var to_exclude = get_excluded_subjects(CFInt.RunType.NORMAL, stored_integer)
	for c in subject_list:
		if c in to_exclude:
			continue
		if SP.check_validity(c, script_definition, "seek", owner):
			subjects_array.append(c)
			subject_count -= 1
			if subject_count == 0:
				break
	if requested_subjects > 0\
			and subjects_array.size() < requested_subjects:
		is_valid = false
	return(subjects_array)

func get_all_containers(container_names) -> Array:
	var result = []
	if (typeof(container_names) != TYPE_ARRAY):
		container_names = [container_names]
		
	for container_name in container_names:
		var container = cfc.NMAP.get(container_name, null)
		if container:
			result.append(container)
		else: #if it's not a pile, it might be a grid
			var grid = cfc.NMAP.board.get_grid(container_name)
			if grid:
				result.append(grid)
	return result


func _tutor_subjects(stored_integer: int) -> Array:
	var subjects_array := []
	# When we're tutoring for a subjects, we expect a
	# source CardContainer to have been provided.
	var subject_count = get_property(SP.KEY_SUBJECT_COUNT)
#	if (owner.canonical_name == CFConst.SCRIPT_BREAKPOINT_CARD_NAME ):
#		var _tmp = 1
	if SP.VALUE_PER in str(subject_count):
		subject_count = count_per(
				get_property(SP.KEY_SUBJECT_COUNT),
				owner,
				get_property(get_property(SP.KEY_SUBJECT_COUNT)))
	elif str(subject_count) == SP.KEY_SUBJECT_COUNT_V_ALL:
		subject_count = -1
	elif str(subject_count) == SP.VALUE_RETRIEVE_INTEGER:
		subject_count = stored_integer
		if get_property(SP.KEY_IS_INVERTED):
			subject_count *= -1
	else:
		subject_count = retrieve_integer_property(SP.KEY_SUBJECT_COUNT)
	requested_subjects = subject_count
	if !requested_subjects:
		return []
		
	var src_container = get_property(SP.KEY_SRC_CONTAINER)
	var subject_list :Array = cfc.get_all_cards_from_containers(src_container)
	subject_list = sort_subjects(subject_list)
	for c in subject_list:
		if CFConst.TUTOR_INDEX_EXCLUDE_SOURCE:
			if c == self.owner:
				continue		
		if SP.check_validity(c, script_definition, "tutor", owner):
			subjects_array.append(c)
			subject_count -= 1
			if subject_count == 0:
				break
	if requested_subjects > 0:
		if get_property(SP.KEY_UP_TO):
			if subjects_array.size() < 1:
				is_valid = false
		else:
			if subjects_array.size() < requested_subjects:
				is_valid = false
	return(subjects_array)


func _index_seek_subjects(stored_integer: int) -> Array:
	var subjects_array := []
	# When we're seeking for index, we expect a
	# source CardContainer to have been provided.
	var src_container_names = get_property(SP.KEY_SRC_CONTAINER)
	#var src_containers:Array = get_all_containers(src_container_names)
	#var first_container: CardContainer = src_containers[0]
	var all_cards:Array = cfc.get_all_cards_from_containers(src_container_names)
	
	#validity check
	var to_remove = []	
	for c in all_cards:
		if CFConst.TUTOR_INDEX_EXCLUDE_SOURCE:
			if c == self.owner:
				to_remove.append(c)
		if !SP.check_validity(c, script_definition, "index", owner):
			to_remove.append(c)
	for c in to_remove:
		all_cards.erase(c)
	
	var index = get_property(SP.KEY_SUBJECT_INDEX)
	if str(index) == SP.KEY_SUBJECT_INDEX_V_TOP:
		# We use the CardContainer functions, inctead of the Piles ones
		# to allow this value to be used on Hand classes as well
		#index = first_container.get_card_index(first_container.get_last_card())
		index = all_cards.size() - 1
	elif str(index) == SP.KEY_SUBJECT_INDEX_V_BOTTOM:
		#index = first_container.get_card_index(first_container.get_first_card())
		index = 0
	elif str(index) == SP.KEY_SUBJECT_INDEX_V_RANDOM:
		if (all_cards):
			index = CFUtils.randi() % (all_cards.size())
		else:
			index = -1
	elif str(index) == SP.VALUE_RETRIEVE_INTEGER:
		index = stored_integer
		if get_property(SP.KEY_IS_INVERTED):
			index *= -1
	# Just to prevent typos since we don't enforce integers on index
	elif not str(index).is_valid_integer():
		index = 0
	
	var subject_count = get_property(SP.KEY_SUBJECT_COUNT)
	# If the subject count is ALL, we retrieve as many cards as
	# possible after the specified index
	if SP.VALUE_PER in str(subject_count):
		subject_count = count_per(
				get_property(SP.KEY_SUBJECT_COUNT),
				owner,
				get_property(get_property(SP.KEY_SUBJECT_COUNT)))
	elif str(subject_count) == SP.KEY_SUBJECT_COUNT_V_ALL:
		# This variable is used to only retrieve as many cards
		# Up to the maximum that exist below the specified index
		var adjust_count = index
		# If we're searching from the "top", then the card will
		# have the last index. In that case the maximum would be
		# the whole deck
		# we have to ensure the value is a string, as KEY_SUBJECT_INDEX
		# can contain either integers of strings
		if str(get_property(SP.KEY_SUBJECT_INDEX)) == SP.KEY_SUBJECT_INDEX_V_TOP:
			adjust_count = 0
		subject_count = all_cards.size() - adjust_count
	elif str(subject_count) == SP.VALUE_RETRIEVE_INTEGER:
		subject_count = stored_integer
		if get_property(SP.KEY_IS_INVERTED):
			subject_count *= -1
	requested_subjects = subject_count
	
	#bail if the index is invalid
	if index ==-1:
		if requested_subjects > 0:
			if get_property(SP.KEY_IS_COST):
				is_valid = false
		return []
	
	# If KEY_SUBJECT_COUNT is more than 1, we seek a number
	# of cards from this index equal to the amount
	for iter in range(subject_count):
		# Specifically when retrieving cards from the bottom
		# we move up the pile, instead of down.
		# This is useful for effects which mention something like:
		# "...the last X cards from the deck"
		if str(get_property(SP.KEY_SUBJECT_INDEX)) != SP.KEY_SUBJECT_INDEX_V_TOP:
			if index + iter >=  all_cards.size():
				break
			subjects_array.append(all_cards[index + iter])
		# When retrieving cards from any other index,
		# we always move down the pile from the starting index point.
		else:
			if index - iter < 0:
				break
			subjects_array.append(all_cards[index - iter])
	if requested_subjects > 0\
			and subjects_array.size() < requested_subjects:
		if get_property(SP.KEY_IS_COST):
			is_valid = false
		else:
			requested_subjects = subjects_array.size()
	return(subjects_array)


#Tries to find an arbitrary valid target for an ability (for cost check purposes)
#return the first we find on the board if we find one, null otherwise
#The same cards as the targeting itself (_initiate_card_targeting): a target
#among the piles (target_include_piles: Global Logistics, the top card of a
#deck) was never found by the cost check, and the card could not be played
#once its target was chosen with the costs (needs_subject)
func _dry_run_card_targeting(_script_definition, to_exclude = []):
	var all_cards = _targeting_candidates(_script_definition)
	
	for c in all_cards:
		if c in to_exclude:
			continue
		var _is_valid = SP.check_validity(c, _script_definition, "subject", owner)
		if (_is_valid):
			return c
	return null

#the cards a targeting can point at, before the filters
func _targeting_candidates(_script_definition) -> Array:
	var all_cards = [] 
	var include_board = _script_definition.get("target_include_board", true)
	var include_piles = _script_definition.get("target_include_piles", false)	
	
	if include_board:
		all_cards+=	cfc.NMAP.board.get_all_cards()
		for pile_name in CFConst.PILES_INCLUDED_IN_BOARDSEEK:
			if cfc.NMAP.has(pile_name):
				all_cards += cfc.NMAP[pile_name].get_all_cards()		
	if include_piles:
		all_cards+=cfc.NMAP.board.get_top_card_of_each_pile()
	return all_cards

# Handles initiation of target seeking.
# and yields until it's found.
#
# Returns a Card object.
func _initiate_card_targeting(to_exclude = []) -> Card:
	cfc.add_ongoing_process(self, owner.canonical_name)

	var all_cards = _targeting_candidates(script_definition)
	var valid_targets = []
	#TODO also check cards in piles ?
	for c in all_cards:
		if c in to_exclude:
			continue		
		var _is_valid = SP.check_validity(c, script_definition, "subject", owner)
		if (_is_valid):
			valid_targets.append(c)
	
	var target = null		
	if (valid_targets):	
		scripting_bus.emit_signal("about_to_initiate_targeting", owner)
		# We wait a centisecond, to prevent the card's _input function from seeing
		# The double-click which started the script and immediately triggerring
		# the target completion
		yield(owner.get_tree().create_timer(0.1), "timeout")
				
		owner.targeting_arrow.initiate_targeting(valid_targets, self.script_definition, true,
				_tasks_acting_on_my_subjects())
		# We wait until the targetting has been completed to continue
		yield(owner.targeting_arrow,"target_selected")
		target = owner.targeting_arrow.target_object
		owner.targeting_arrow.target_object = null
		#owner_card.target_object = null
	

	cfc.remove_ongoing_process(self, owner.canonical_name)	
	return(target)


# Handles looking for intensifiers of a current effect via the board state
#
# Returns the amount of things the script is trying to count.
static func count_per(
			per_seek: String,
			script_owner: Card,
			per_definitions: Dictionary,
			_trigger_object = null) -> int:
	var per_msg := perMessage.new(
			per_seek,
			script_owner,
			per_definitions,
			_trigger_object)
	return(per_msg.found_things)


func retrieve_integer_subproperty(property, root, stored_integer:int = 0):
	return retrieve_integer_property(property, stored_integer,root)
	
func retrieve_integer_property(property, stored_integer  = 0,root = null):
	var value = get_property(property, null, null, root)
	if value == null:
		return 0
	
	var int_multiplier = 1
	var reverse_result = false
	
	if typeof (value) == TYPE_STRING and value.begins_with("-"):
		value = value.substr(1)
		int_multiplier = -1

	if typeof (value) == TYPE_STRING and value.begins_with("!"):
		value = value.substr(1)
		reverse_result = true
		
	var value_str = str(value)	
	if SP.VALUE_PER in value_str:
		var per_property = get_property(value)
		if per_property == null:
			var _error = 1
			return 0
		value = count_per(value, owner, per_property)
	elif value_str ==  SP.KEY_COUNT_PREVIOUS_SUBJECTS:
		value = self.prev_subjects.size()	
	elif value_str == SP.KEY_SUBJECT_COUNT_V_ALL:
		value = 666 #TODO hack
	elif value_str == "count_players":
		value =  cfc.count_players()
	#a value of the campaign log (in a card script: Zemo's Manipulations,
	#the secret counters recorded), 0 outside a campaign game
	elif typeof(value) == TYPE_DICTIONARY and value.has("campaign_value") and owner.has_method("get_campaign_value"):
		value = owner.get_campaign_value({"key": value["campaign_value"]}, self)
	#the number of an earlier ask_integer (or any task storing one) of this
	#script, when not given: "amount": "retrieve_integer" was 0 in the tasks
	#reading their amount without it (deal_damage, thwart, attack...)
	elif value_str == SP.VALUE_RETRIEVE_INTEGER and !stored_integer\
			and parent_sceng and is_instance_valid(parent_sceng)\
			and parent_sceng.has_method("get_stored_integer"):
		value = parent_sceng.get_stored_integer(self)
	elif value_str.ends_with("p") and value_str.trim_suffix("p").is_valid_integer():
			value = int(value_str.trim_suffix("p")) * cfc.count_players()				
	else:
		value = get_int_value (value, stored_integer)

	value *= int_multiplier

	var plus_value = retrieve_integer_property("plus_" + property, stored_integer, root )
	if plus_value:
		value += plus_value		
	
	#done differently here for max_ to allow values of zero
	# zero means max_amount is literally zero, while non defined means there is no max
	var has_max = false
	var max_name = "max_" + property
	if root:
		has_max = root.has(max_name)
	else:
		has_max = script_definition.has(max_name) 
	if has_max:
		var max_value = retrieve_integer_property(max_name, stored_integer, root)
		#only positive numbers accepted. Todo might want to verify this is always true?
		if max_value < 0:
			max_value = 0
		value = min(value, max_value)

	var min_value = retrieve_integer_property("min_" + property, stored_integer, root)
	if min_value:
		value = max(value, min_value)			

	var multiplier_value = retrieve_integer_property("multiplier_" + property, stored_integer, root)
	if multiplier_value:
		value = value * multiplier_value


	if typeof(value) in [TYPE_INT, TYPE_BOOL] and reverse_result:
		if value:
			value = 0
		else:
			value = 1	
		
	return value	

static func get_int_value (value, retrieved_integer):
	if typeof(value) == TYPE_STRING and value == SP.VALUE_RETRIEVE_INTEGER:
		return retrieved_integer
	if typeof(value) == TYPE_INT:
		return value
	return int(value)

func has_tag(tag) -> bool:
	var tags = get_property("tags", [])
	return tag in tags

# Sorts the subjects list
# according to the directives in the following three keys
# * [KEY_SORT_BY](ScriptProperties#KEY_SORT_BY)
# * [KEY_SORT_NAME](ScriptProperties#KEY_SORT_NAME)
# * [KEY_SORT_DESCENDING](ScriptProperties#KEY_SORT_DESCENDING)
func sort_subjects(subject_list: Array) -> Array:
	var sorted_subjects := []
	var sort_by : String = get_property(SP.KEY_SORT_BY)
	if sort_by == "node_index":
		sorted_subjects = subject_list.duplicate()
	elif sort_by == "random":
		sorted_subjects = subject_list.duplicate()
		CFUtils.shuffle_array(sorted_subjects)
	# If the player forgot to fill in the SORT_NAME, we don't change the sort.
	# But we put out a warning instead
	elif not get_property(SP.KEY_SORT_NAME):
		print_debug("Warning: sort_by " + sort_by + ' requested '\
				+ 'but key ' + SP.KEY_SORT_NAME + ' is missing!')
		#unsorted, but all the subjects (they were all dropped: Gene Therapy
		#found no enemy to attach to)
		sorted_subjects = subject_list.duplicate()
	else:
		# I don't know if it's going to be a token name
		# or a property name, so I name the variable accordingly.
		var thing : String = get_property(SP.KEY_SORT_NAME)
		var sorting_list := []
		if sort_by == "function":
			var params = get_property("func_params", {})
			for c in subject_list:
				# We create a list of dictionaries
				# because we cannot tell the sort_custom()
				# method what to search for
				sorting_list.append({
					"card": c,
					"value": c.call(thing, params, self)
				})		
		if sort_by == "property":
			for c in subject_list:
				# We create a list of dictionaries
				# because we cannot tell the sort_custom()
				# method what to search for
				sorting_list.append({
					"card": c,
					"value": c.get_property(thing)
				})
		if sort_by == "token":
			for c in subject_list:
				sorting_list.append({
					"card": c,
					"value": c.tokens.get_token_count(thing)
				})
		sorting_list.sort_custom(CFUtils,'sort_by_card_field')
		# Once we've sorted the items, we put just the card objects
		# in a new list, which we return to the player.
		for d in sorting_list:
			sorted_subjects.append(d.card)
	# If we want a descending list, we invert the subject list
	if get_property(SP.KEY_SORT_DESCENDING):
		sorted_subjects.invert()
	return(sorted_subjects)


# Goes through the provided scripts and replaces certain keyword values
# with variables retireved from specified location.
#
# This allows us for example to filter cards sought based on the properties
# of the card running the script.
func parse_replacements() -> void:
	# We need a deep copy because of all the nested dictionaries
	var wip_definitions := script_definition#.duplicate(true)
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
							if  str_pty in\
									[SP.VALUE_COMPARE_WITH_OWNER,
									SP.VALUE_COMPARE_WITH_TRIGGER]:
								var card: Card
								match str_pty:
									SP.VALUE_COMPARE_WITH_OWNER:
										card = owner
									SP.VALUE_COMPARE_WITH_TRIGGER:	
										card = trigger_object
								# Card name is always grabbed from
								# Card.canonical_name
								if property == "Name":
									property_filters[property] =\
											card.canonical_name
								else:
									property_filters[property] =\
											card.get_property(property)
					# This branch checks for replacements for
					# filter_tokens
					# We have to go to each dictionary for filter_tokens
					# filters and check all values if they contain a
					# relevant keyword
					if SP.FILTER_TOKENS in filter:
						var token_filters_array = state_filters[filter]
						for token_filters in token_filters_array:
							if str(token_filters.get(SP.FILTER_COUNT)) in\
									[SP.VALUE_COMPARE_WITH_OWNER,
									SP.VALUE_COMPARE_WITH_TRIGGER]:
								var card: Card
								if str(token_filters.get(SP.FILTER_COUNT)) ==\
										SP.VALUE_COMPARE_WITH_OWNER:
									card = owner
								else:
									card = trigger_object
								var owner_token_count :=\
										card.tokens.get_token_count(
										token_filters["filter_" + SP.KEY_TOKEN_NAME])
								token_filters[SP.FILTER_COUNT] =\
										owner_token_count
					if SP.FILTER_DEGREES in filter:
						if str(state_filters[filter]) == SP.VALUE_COMPARE_WITH_OWNER:
							var card: Card = owner
							state_filters[filter] = card.card_rotation
						if str(state_filters[filter]) == SP.VALUE_COMPARE_WITH_TRIGGER:
							var card: Card = trigger_object
							state_filters[filter] = card.card_rotation
					if SP.FILTER_FACEUP in filter:
						if str(state_filters[filter]) == SP.VALUE_COMPARE_WITH_OWNER:
							var card: Card = owner
							state_filters[filter] = card.is_faceup
						if str(state_filters[filter]) == SP.VALUE_COMPARE_WITH_TRIGGER:
							var card: Card = trigger_object
							state_filters[filter] = card.is_faceup
					if SP.FILTER_PARENT in filter:
						if str(state_filters[filter]) == SP.VALUE_COMPARE_WITH_OWNER:
							var card: Card = owner
							state_filters[filter] = card.get_parent()
						if str(state_filters[filter]) == SP.VALUE_COMPARE_WITH_TRIGGER:
							var card: Card = trigger_object
							state_filters[filter] = card.get_parent()
#	script_definition = wip_definitions

func parse_prev_subject_replacements() -> void:
	# We need a deep copy because of all the nested dictionaries
	var wip_definitions := script_definition#.duplicate(true)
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
							if  str_pty in\
									[SP.VALUE_COMPARE_WITH_PREVIOUS]:
								var card: Card
								match str_pty:
									SP.VALUE_COMPARE_WITH_PREVIOUS:
										card = owner
										if prev_subjects:
											card = prev_subjects[0]	
								# Card name is always grabbed from
								# Card.canonical_name
								if property == "Name":
									property_filters[property] =\
											card.canonical_name
								else:
									property_filters[property] =\
											card.get_property(property)
	#script_definition = wip_definitions

func serialize_to_json() -> Dictionary:
	var result = {}
	
	result["owner"] = cfc.serialize_object(owner)

	
	result["subjects"] = []
	for subject in subjects:
		result["subjects"].append(cfc.serialize_object(subject))
	
	result["script_name"] = script_name
# Storage for all details of the task definition
	result ["script_definition"] = script_definition
# Used by the ScriptingEngine to know if the task
# has finished processing targetting and optional confirmations
	result["is_primed"] = is_primed
# If true if this task is valid to run.
# A task is invalid to run if some filter does not match.
	result["is_valid"] = is_valid

	result["requested_subjects"] = requested_subjects


	result["trigger_object"] = cfc.serialize_object(trigger_object)

	result["prev_subjects"] = []
	for subject in prev_subjects:
		result["prev_subjects"].append(cfc.serialize_object(subject))

	result["all_prev_subjects"] = []
	for subject in all_prev_subjects:
		result["all_prev_subjects"].append(cfc.serialize_object(subject))
		
	
	return result
