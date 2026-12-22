# warning-ignore-all:UNUSED_ARGUMENT
# warning-ignore-all:RETURN_VALUE_DISCARDED

class_name StackObject
extends Reference

var stack_uid:int = 0
var display_name: = ""
var interrupt_marker = false
var context_marker = false
var owner_identity = null
var object_log = []

#task elements, generally speaking, should be ScriptTask objects
#at the very least, they need a script_definition and a script_name value
var tasks:= []

#
#Debug functions
#
func add_log(value):
	object_log.append(value)

func print_log():
	var result = ""
	for stuff in object_log:
		result += stuff + "\n"
	return result
	
#	
# END Debug functions	
#
	
func set_stack_uid(uid):
	stack_uid = uid

#can be overriden by children classes
func get_tasks():
	return tasks

func get_owner():
	var my_tasks = get_tasks()
	if my_tasks:
		return my_tasks[0].owner
	return null

func remove_non_cost_tasks():
	pass

#can be overriden by children classes
func get_script_by_event_details(_details):
	return null

func print_modifiers_log():
	return ""

func get_user_interaction_status():
	var status = CFConst.USER_INTERACTION_STATUS.NOT_CHECKED_YET
	for t in get_tasks():
		var t_status = t.user_interaction_status
		match t_status:
			CFConst.USER_INTERACTION_STATUS.NOK_UNAUTHORIZED_USER:
				#unauthorized, return immediately
				return CFConst.USER_INTERACTION_STATUS.NOK_UNAUTHORIZED_USER
			CFConst.USER_INTERACTION_STATUS.DONE_AUTHORIZED_USER:
				status = CFConst.USER_INTERACTION_STATUS.DONE_AUTHORIZED_USER
			CFConst.USER_INTERACTION_STATUS.NOT_CHECKED_YET:
				var _error = 1
				#this shouldn't happen
	if status == CFConst.USER_INTERACTION_STATUS.NOT_CHECKED_YET:
		status = CFConst.USER_INTERACTION_STATUS.DONE_AUTHORIZED_USER
	
	return status
		
func next_execute_mode():
	return CFInt.RunMode.BOTH

#can be overriden by children classes
func execute():
	pass

func get_sceng():
	return null

#replacement tasks
func add_tags(new_tags:Array, task_object = null):
	for task in get_tasks():
		if task_object and task != task_object:
			continue
		var tags = task.get_property("tags", [])
		tags+= new_tags
		task.script_definition["tags"] = tags

func replace_subjects(new_subjects:Array,  task_object = null):
	pass
	
func replace_ability(new_ability_name:String, task_object = null):
	pass	

func prevent_value(property, amount_prevented, task_object = null):
	pass		

func increase_value(property, amount_increased, task_object = null):
	pass	

func replace_script_property(key, value, task_object = null):
	for task in get_tasks():
		if task_object and task != task_object:
			continue
		if typeof(value) == TYPE_STRING:
			if value.begins_with("interrupted_event_"):
				value = value.replace("interrupted_event_", "")
				value = task_object.get_property(value)		

		#complex modification mechanism for Scarlet Witch's Crest
		if typeof(value) == TYPE_DICTIONARY and value.get("find_in_definition",""):
			var find_by_name = 	value.get("find_in_definition","")
			var alteration = value.get("alteration")
			if typeof(alteration) == TYPE_REAL:
				alteration = int(alteration)
			var path:Array = WCUtils.find_string_in_variant(task.script_definition,find_by_name )
			var modify_path_str = value.get("modify_path","")
			var modify_path_arr:PoolStringArray = modify_path_str.split("/")
			for modify_path in modify_path_arr:
				match modify_path:
					"..":
						path.pop_back()
					_:
						path.append(modify_path)
			var root = task.script_definition
			for i in path.size():
				var subkey = path[i]
				if i == path.size()-1:
					if !root.has(subkey) or typeof(root[subkey]) != typeof(alteration):
						if typeof(alteration) == TYPE_INT:
							root[subkey] = 0
						else:
							root[subkey] = ""
							
					root[subkey] = root[subkey] + alteration
				else:
					root = root[subkey]
		else:								
				
			task.script_definition[key] = value

func is_silent():
	return false

func get_trigger():
	#TODO I've seen cases where the stackobject trigger is "interrupt" but all is children are "manual".
	# Where does this come from and how to fix?
	if "trigger" in self and self.trigger:
		return self.trigger 
	for task in get_tasks():
		if "trigger" in task and task.trigger:
			return task.trigger
	return ""


#modification scripts such as partial prevent and replacement effects
func modify(script, task_object = null):
	var result = {}
	match script.script_name:
		"increase":
			var amount = script.retrieve_integer_property("amount")
			if !amount:
				var _error = 1
				return {}
			else:
				var increased_amount = self.increase_value("amount", amount, task_object)
				return {"amount_increase" : increased_amount}		
		"prevent":
			var amount = script.retrieve_integer_property("amount")
			if !amount:
				var _error = 1
				return {}
			else:
				var prevented_amount = self.prevent_value("amount", amount, task_object)
				#"all": the increases applied later to this event (attack
				#increases added in pre_receive_damage) are prevented too
				if str(script.get_property_raw("amount", "")) == SP.KEY_SUBJECT_COUNT_V_ALL:
					for task in get_tasks():
						if task_object and task != task_object:
							continue
						task.script_definition["amount_all_prevented"] = true
				return {"amount_prevented" : prevented_amount}
		_:
			var replacements = script.get_property("replacements", {})
			for property in replacements.keys():
				var value = replacements[property]
				match property:
					"subject_params":
						pass
					"subject":
						var new_subjects = SP.retrieve_subjects(value, script, replacements.get("subject_params", {}))
						replace_subjects(new_subjects, task_object)
						result["TODO"] =  "todo"
					"name":
						replace_ability(value, task_object)
						result["TODO"] =  "todo"
					"additional_tags":
						add_tags(value, task_object)
						result["additional_tags"] = value #TODO only the ones that are new?
					_:
						if typeof(value) == TYPE_DICTIONARY:
							#need to precompute here
							if value.has("alteration"):
								value["alteration"] = script.retrieve_integer_property("alteration",0, replacements[property])
						replace_script_property( property, value, task_object)
						result["TODO"] =  "todo"
	return result



func get_subjects():
	var first_task = get_first_task()
	
	if first_task and ("subjects" in first_task):
		return first_task.subjects
	return []		


func get_display_name():
	if display_name and !display_name in ["nested_script", "for_each"]: 
		return display_name
		
	var task = get_first_task()
	if is_instance_valid(task) and is_instance_valid(task.owner):
		var owner_name = task.owner.get_property("shortname", "")
		if !task.owner.is_faceup and !task.owner.is_onboard():
			 owner_name = "facedown card"		
		return  owner_name + "-" + task.script_name

	return ""

var _cache_display_text = ""
func get_display_text():
	if !_cache_display_text:
		_cache_display_text = _get_display_text_nocache()		
	return _cache_display_text

func _get_display_text_nocache():	
	var task = get_first_task()
	var result = get_display_name()
#	if result == "conditional script":
#		var _tmp = 1
	var subjects = ""	
	if task: 	
		var owner = task.owner
		if !is_instance_valid(owner):
			return ""
			
		var owner_name = owner.get_property("shortname", "") if owner else ""
		#facedown cards won't have a type_code unless they are used on the board (e.g. facedown ultron drones)
		if !owner.is_faceup and !owner.is_onboard():
			 owner_name = "facedown card"	
		#display_section override in script json always gets precedence
		var display_section = task.trigger_details.get("display_section", "")
		#the reveal_encounter event is created by GameData, not from the
		#card's scripts: its display_section is the one of the card's "reveal"
		#script (a card whose When Revealed text has no plain "When Revealed"
		#section, e.g. Mad Genius: "When Revealed (Green Goblin)")
		if !display_section and task.script_name == "reveal_encounter" and owner:
			var reveal_scripts = owner.retrieve_scripts("reveal")
			if typeof(reveal_scripts) == TYPE_DICTIONARY:
				display_section = reveal_scripts.get("display_section", "")
		if display_section and owner:
			var text = owner.get_printed_text(display_section)
			if text:
				return text


		#very specific trigger displays				
		var trigger = self.get_trigger()

		if trigger.begins_with("interrupt"):
			var macro_name = task.trigger_details.get("macro_name", "")
			match macro_name:
				"attacks_gain":
					var replacements = task.get_property("replacements", {})
					var additional_tags = replacements.get("additional_tags", [])
					var tags = PoolStringArray(additional_tags).join(", ")
					return owner_name + " - attacks gain " + tags
			if owner:
				for id in CFConst.INTERRUPT_SECTION_KEYWORDS:
					var text = owner.get_printed_text(id)
					if text:
						return text		
		match trigger:	
			"":
				pass								
			"card_defeated", "card_dies":
				if owner:
					var text = owner.get_printed_text("When Defeated")
					if text:
						return text	
			"stage_completed":
				if owner:
					var text = owner.get_printed_text("When Completed")
					if text:
						return text							
			_:
				var trigger_str = trigger.replace("_", " ")
				var text = owner.get_printed_text(trigger_str)
				if text:
					return text						
									
		var separator = ""
		if "subjects" in task:
			for subject in task.subjects:
				if typeof(subject) != TYPE_OBJECT:
					continue
				var shortname = subject.get_property("shortname","") if subject.is_faceup else "facedown card"
				subjects += separator + shortname
				separator = ", "
			if subjects:
				subjects = " (" + subjects + ")"
										
		match task.script_name:
			"add_threat":
				var amount = task.retrieve_integer_property("amount", 0)
				result = owner_name + " adds " + str(amount) + " threat"	
			"reveal_encounter":
				if owner:
					var text = owner.get_printed_text("when revealed")
					if text:
						result = text
					else:
						var text_alter_ego = owner.get_printed_text("When Revealed (Alter-Ego)")	
						var text_hero = owner.get_printed_text("When Revealed (Hero)")
						var controller_hero = owner.get_controller_hero_card()
						if !controller_hero:
							result = text_alter_ego + text_hero
						elif controller_hero.is_alter_ego_form() and text_alter_ego:
							result = text_alter_ego
						elif text_hero:
							result = text_hero
			"surge":
				result = owner_name + " - Surge"
			"mod_tokens":
				var token_name = task.get_property("token_name", "")
				var modification = task.retrieve_integer_property("modification", 0)
				if modification:
					match token_name:
						"stunned", "confused", "tough":
							var action = "add status:"
							if modification < 0:
								action = "remove status:"						
							result = owner_name + " - " + action + token_name
			"receive_damage":
				var tags = task.get_property("tags")
				if "retaliate" in tags:
					result = owner_name + " - Retaliate Damage "
							
	result = result.replace("_", " ")
	result = result + subjects
#	if "conditional script" in result:
#		var _tmp =1
	
	var modifiers_log = print_modifiers_log()
	if modifiers_log:
		result += "\n" + modifiers_log

	return result
			


func set_display_name(_name):
#	if "constraints" in _name:
#		var _tmp = 1
	display_name = _name

func get_first_task_name(meaningful = true):
	var first_task = get_first_task(meaningful)
	if first_task:
		return first_task.script_name
	return ""

const _meaningless_tasks := ["nop", "constraints", "save_variable", "forget_variable"]
func get_first_task(meaningful = true):
	for skip_cost_tasks in [true, false]:
		for task in get_tasks():
			if meaningful and (task.script_name in _meaningless_tasks):
				continue
			if skip_cost_tasks and task.has_method("get_property"):
				if task.get_property("is_cost", false):
					continue	
			if task.script_name == "mod_tokens":
				var token_name = task.get_property("token_name", "")
				if typeof(token_name) == TYPE_STRING and token_name.begins_with("_"):
					continue
				
			#trying to avoid showing "else" messages when inappropriate
			if !is_task_on_executed_branch(task):
				continue
									
			return task
	return null

#false for a task of the branch that won't run: "is_else" tasks when the
#costs can be paid, the others when they can't
func is_task_on_executed_branch(task) -> bool:
	var sceng = get_sceng()
	if !sceng or !task.has_method("get_property"):
		return true
	var is_else = task.get_property("is_else", false)
	return is_else != sceng.can_all_costs_be_paid


static func sort_stack(a, b):
	if a.stack_uid < b.stack_uid:
		return true
	return false
