# warning-ignore-all:UNUSED_ARGUMENT
# warning-ignore-all:RETURN_VALUE_DISCARDED

class_name StackScript
extends StackObject

var sceng
var run_type
var trigger
var trigger_details
var costs_executed = false

func _init(_sceng = null, _run_type = 0, _trigger = "", _trigger_details = {}):
	sceng = _sceng
	run_type = _run_type
	trigger = _trigger
	trigger_details = _trigger_details

	if is_instance_valid(sceng) and is_instance_valid(sceng.owner):
		var owner_card = sceng.owner
		owner_identity = owner_card.get_controller_hero_card()

func set_stack_uid(uid):
	.set_stack_uid(uid)
	trigger_details["parent_stack_uid"] = uid
	if sceng:
		sceng.add_update_trigger_details_recursive(
			{
				"parent_stack_uid": uid
			}
		)

func get_sceng():
	return sceng

#replacement task
func replace_subjects(new_subjects:Array, task_object = null):
	for task in get_tasks():
		if task_object and task != task_object:
			continue		
		task.set_subjects(new_subjects)
		#TODO hack
		#we erase network prepaid to bypass the sanity check that confirms subjects
		#match their predefined value. 
		#Might have to just edit its content instead of deleting ?
		#or more globally, cleanup/erase network_prepaid once its fulfuilled its purpose
		task.trigger_details.erase("network_prepaid")
		task.script_definition.erase("network_prepaid")
		get_sceng().trigger_details.erase("network_prepaid")
		#Marking it as primed ensure the subjects aren't recalculated later on
		task.is_primed = true

#replacement task
func replace_ability(new_ability:String, task_object = null):
	for task in get_tasks():
		if task_object and task != task_object:
			continue	
		task.script_definition["replaced_script_name"] = task.script_name				
		task.script_name = new_ability
		task.script_definition["name"] = new_ability

	return	

func prevent_value(property, amount_prevented, task_object = null):
	var prevented = 0
	for task in get_tasks():
		if task_object and task != task_object:
			continue		
		var script_definition = task.script_definition
		if script_definition.has(property):
			var value = task.retrieve_integer_property(property)
			prevented = min(value, amount_prevented)
			value = value-prevented
			script_definition[property] = value
		else:
			#if the script doesn't have the expected property, we try to pass it along
			var prevent = "prevent_" + property
			var value = task.retrieve_integer_property(prevent, 0)
			script_definition[prevent] = value + amount_prevented			
			#todo what if zero
	return prevented

func increase_value(property, amount_increased, task_object = null):
	var increased = amount_increased
	for task in get_tasks():
		if task_object and task != task_object:
			continue		
		var script_definition = task.script_definition
		if script_definition.has(property):
			var value = task.retrieve_integer_property(property)
			value += amount_increased
			script_definition[property] = value
		else:
			#if the script doesn't have the expected property, we try to pass it along
			var increase = "increase_" + property
			var value = task.retrieve_integer_property(increase, 0)
			script_definition[increase] = value + amount_increased			
			#todo what if zero
	return increased

func is_silent():
	if sceng.trigger_details.get("_silent", false):
		return true
	
	var do_show = get_tasks().size()
	for task in get_tasks():
		if task.trigger_details.get("_silent", false):
			return true
		if task.script_definition.get("_silent", false):
			return true	
		if task.script_name == "send_signal":
			return true		
		if task.script_name == "mod_tokens":
			var token_name = task.get_property("token_name", "")
			if typeof(token_name) == TYPE_STRING and token_name.begins_with("_"):
				do_show -=1
		#don't show for some categories of scripts where amount is 0	
		if task.script_name in ["surge"] and task.script_definition.has("amount"):		
			var amount = task.retrieve_integer_property("amount", 0)
			if !amount:
				do_show -=1
	if do_show:
		return false
	return true

func remove_non_cost_tasks():
	var to_remove = []
	for task in sceng.scripts_queue:
		if !task.is_cost:
			to_remove.append(task)
	
	for task in to_remove:
		sceng.remove_script(task)

func next_execute_mode():
	if run_type != CFInt.RunType.NORMAL:
		return CFInt.RunMode.BOTH

	if costs_executed:
		return CFInt.RunMode.NON_COST_SCRIPTS_ONLY
	return CFInt.RunMode.COST_SCRIPTS_ONLY	

#Every client reserves the tokens its chosen resources will spend before
#checking the costs, as the deciding client did in its payment window
#(CardTemplate.set_resource_lock). Only the deciding client had that lock, so
#a token could pay both the resource and a token cost on the other clients
#(Spider-Ham's toon for "I Don't Think So!": refused on the deciding client,
#paid elsewhere, desync in test_2p_spider_ham_i_dont_think_so_resource_bug)
#cards whose tokens _lock_prepaid_payments locked, unlocked again if the
#costs are refused (see the error case at the end of execute)
var _payment_locked_cards := []

func _lock_prepaid_payments():
	_payment_locked_cards = []
	for task in sceng.scripts_queue:
		if task.script_name != "pay_as_resource" or !task.is_cost:
			continue
		#the subjects are not always primed yet at this point (none were
		#locked in test_2p_spider_ham_i_dont_think_so_resource_bug): read
		#them from the payment data, which is what will be paid
		var subjects = task.subjects
		var prepaid = task.script_definition.get("network_prepaid", null)
		if typeof(prepaid) == TYPE_DICTIONARY and prepaid.get("subjects", null):
			subjects = guidMaster.array_of_guid_to_objects(prepaid["subjects"], true)
		if !subjects:
			cfc.LOG("{payment} " + (sceng.owner.canonical_name if is_instance_valid(sceng.owner) else "?") \
					+ ": pay_as_resource without subjects, no token lock", true)
		for subject in subjects:
			if typeof(subject) == TYPE_OBJECT and is_instance_valid(subject) \
					and subject.has_method("lock_tokens_for_network_payment"):
				subject.lock_tokens_for_network_payment(task)
				_payment_locked_cards.append(subject)
			else:
				cfc.LOG("{payment} pay_as_resource subject skipped: " + str(subject), true)

#Narrow version of the payment plan (design doc): add up the tokens the
#action removes, its own mod_tokens costs plus the "self" token costs of the
#resource scripts of the cards paying for it, and compare with what each
#card holds. Static: script definitions, primed subjects, payment data.
#Special payments (resource_special) are not counted yet.
func _tokens_suffice_for_payment() -> bool:
	var needed = {}
	for task in sceng.scripts_queue:
		if !task.is_cost:
			continue
		if task.script_name == "mod_tokens":
			var modification = task.script_definition.get("modification", 0)
			if !(typeof(modification) in [TYPE_INT, TYPE_REAL]) or modification >= 0:
				continue
			var targets = task.subjects
			var subject_kind = task.script_definition.get("subject", "")
			if !targets and subject_kind == "self":
				targets = [sceng.owner]
			elif !targets and subject_kind == "my_identity" and is_instance_valid(sceng.owner):
				targets = [gameData.get_identity_card(sceng.owner.get_controller_hero_id())]
			for card in targets:
				_add_token_need(needed, card, task.script_definition.get("token_name", ""), -int(modification))
		elif task.script_name == "pay_as_resource":
			for card in _paying_cards(task):
				if card._get_network_resource_special_data(task):
					continue
				var card_scripts = card.retrieve_filtered_scripts(sceng.owner, "resource", {})
				for definition in card.get_state_scripts(card_scripts, sceng.owner, {}):
					if typeof(definition) != TYPE_DICTIONARY:
						continue
					if definition.get("name", "") != "mod_tokens" or !definition.get("is_cost", false) \
							or definition.get("subject", "") != "self":
						continue
					var modification = definition.get("modification", 0)
					if typeof(modification) in [TYPE_INT, TYPE_REAL] and modification < 0:
						_add_token_need(needed, card, definition.get("token_name", ""), -int(modification))
	for card in needed:
		for token_name in needed[card]:
			var available = card.tokens.get_token_count(token_name)
			if needed[card][token_name] > available:
				cfc.LOG("{payment} " + (sceng.owner.canonical_name if is_instance_valid(sceng.owner) else "?") \
						+ " refused: needs " + str(needed[card][token_name]) + " " + token_name \
						+ " on " + card.canonical_name + ", has " + str(available), true)
				return false
	return true

func _add_token_need(needed: Dictionary, card, token_name: String, amount: int) -> void:
	if !token_name or !(typeof(card) == TYPE_OBJECT and is_instance_valid(card)) or !card.get("tokens"):
		return
	if !needed.has(card):
		needed[card] = {}
	needed[card][token_name] = needed[card].get(token_name, 0) + amount

#the cards paying in a pay_as_resource task: from the payment data when
#there is some (what will be paid), else from the primed subjects
func _paying_cards(task) -> Array:
	var result = []
	var subjects = task.subjects
	var prepaid = task.script_definition.get("network_prepaid", null)
	if typeof(prepaid) == TYPE_DICTIONARY and prepaid.get("subjects", null):
		subjects = guidMaster.array_of_guid_to_objects(prepaid["subjects"], true)
	for card in subjects:
		if typeof(card) == TYPE_OBJECT and is_instance_valid(card) and card.has_method("_get_network_resource_special_data"):
			result.append(card)
	cfc.LOG("{payment} " + (sceng.owner.canonical_name if is_instance_valid(sceng.owner) else "?") \
			+ " paid with " + str(result.size()) + " card(s) (task subjects " + str(task.subjects.size()) \
			+ ", prepaid " + str(typeof(prepaid) == TYPE_DICTIONARY) + ")", true)
	return result

func execute():
	var run_mode = next_execute_mode()

	if run_mode != CFInt.RunMode.COST_SCRIPTS_ONLY:
		for t in get_tasks():
			gameData.play_sfx(t)	

	if run_mode == 	CFInt.RunMode.BOTH:
		return execute_both()
	
	cfc.add_ongoing_process(self)
	var owner = sceng.owner

	if !is_instance_valid(owner):
		var _error = 1
		cfc.remove_ongoing_process(self)
		return
	if run_mode == CFInt.RunMode.COST_SCRIPTS_ONLY:
		_lock_prepaid_payments()
		#we re-run some pre-execution scripts here to set everything right
		owner.common_pre_run(sceng)
		# In case the script involves targetting, we need to wait on further
		# execution until targetting has completed
		sceng.execute(CFInt.RunType.COST_CHECK)
		if not sceng.all_tasks_completed:
			#TODO this shouldn't happen because at this stage all costs should have been prepaid
			var _error = 1
			yield(sceng,"tasks_completed")	
		#every client checks that the tokens this action spends (its own token
		#costs plus the token costs of the resources paying for it) are
		#there, from the board and the payment data only. The payment window
		#lock did this on the deciding client only
		if sceng.can_all_costs_be_paid and !_tokens_suffice_for_payment():
			sceng.can_all_costs_be_paid = false
		#diagnostics (complex resources): which cost refused the script
		var cost_report = []
		for task in sceng.scripts_queue:
			if task.is_cost:
				cost_report.append(task.script_name + (" valid" if task.is_valid else " INVALID"))
		cfc.LOG("{payment} cost check for " + (owner.canonical_name if is_instance_valid(owner) else "?") \
				+ ": " + ("paid" if sceng.can_all_costs_be_paid else "refused") + " " + to_json(cost_report), true)
		
		if sceng.can_all_costs_be_paid:

			#1.5) We run the script in "prime" mode again to choose targets
			# for all tasks that aren't costs but still need targets
			# (is_cost = false and needs_subject = false)
			sceng.execute(CFInt.RunType.PRIME_ONLY)
			if not sceng.all_tasks_completed:
				yield(sceng,"tasks_completed")
	
			sceng.execute(run_type, run_mode)
			if not sceng.all_tasks_completed:
				yield(sceng,"tasks_completed")
			# warning-ignore:void_assignment
			var func_return = owner.common_post_execution_scripts(trigger)
			# We make sure this function does to return until all
			# custom post execution scripts have also finished
			if func_return is GDScriptFunctionState: # Still working.
				func_return = yield(func_return, "completed")
		costs_executed = true
	else:
		if (sceng.can_all_costs_be_paid or sceng.has_else_condition()):
			if sceng.can_all_costs_be_paid:

				#1.5) We run the script in "prime" mode again to choose targets
				# for all tasks that aren't costs but still need targets
				# (is_cost = false and needs_subject = false)
				sceng.execute(CFInt.RunType.PRIME_ONLY)
				if not sceng.all_tasks_completed:
					yield(sceng,"tasks_completed")
		
				sceng.execute(run_type, run_mode)
				if not sceng.all_tasks_completed:
					yield(sceng,"tasks_completed")
				# warning-ignore:void_assignment
				var func_return = owner.common_post_execution_scripts(trigger)
				# We make sure this function does to return until all
				# custom post execution scripts have also finished
				if func_return is GDScriptFunctionState: # Still working.
					func_return = yield(func_return, "completed")		
			# This will only trigger when costs could not be paid, and will
			# execute the "is_else" tasks
			else:
				#print("DEBUG:" + str(state_scripts))
				sceng.execute(CFInt.RunType.ELSE)
				if not sceng.all_tasks_completed:
					yield(sceng,"tasks_completed")	
		else:
			#error case. Happens at least when trying to pay with more tokens than I can use 
			#in SpiderHam's "I don't think so"
			var _error = 1
			for script in sceng.scripts_queue:
				for card in script.subjects:
					if card as Card:
						card.remove_resource_lock()
						card.tokens.remove_resource_lock()			
			#the locks set before the cost check, whether or not the
			#subjects above were primed
			for card in _payment_locked_cards:
				if is_instance_valid(card):
					card.remove_resource_lock()
					card.tokens.remove_resource_lock()
			_payment_locked_cards = []
				
	cfc.remove_ongoing_process(self)
	return run_mode

func execute_both():
	cfc.add_ongoing_process(self)
	var owner = sceng.owner

	if !is_instance_valid(owner):
		var _error = 1
		cfc.remove_ongoing_process(self)
		return

	#we re-run some pre-execution scripts here to set everything right
	owner.common_pre_run(sceng)
	# In case the script involves targetting, we need to wait on further
	# execution until targetting has completed
	sceng.execute(CFInt.RunType.COST_CHECK)
	if not sceng.all_tasks_completed:
		#TODO this shouldn't happen because at this stage all costs should have been prepaid
		var _error = 1
		yield(sceng,"tasks_completed")	
	
	if sceng.can_all_costs_be_paid:

		#1.5) We run the script in "prime" mode again to choose targets
		# for all tasks that aren't costs but still need targets
		# (is_cost = false and needs_subject = false)
		sceng.execute(CFInt.RunType.PRIME_ONLY)
		if not sceng.all_tasks_completed:
			yield(sceng,"tasks_completed")

		sceng.execute(run_type)
		if not sceng.all_tasks_completed:
			yield(sceng,"tasks_completed")
		# warning-ignore:void_assignment
		var func_return = owner.common_post_execution_scripts(trigger)
		# We make sure this function does to return until all
		# custom post execution scripts have also finished
		if func_return is GDScriptFunctionState: # Still working.
			func_return = yield(func_return, "completed")
		
	else:
		#print("DEBUG:" + str(state_scripts))
		sceng.execute(CFInt.RunType.ELSE)
		if not sceng.all_tasks_completed:
			yield(sceng,"tasks_completed")	
				
	cfc.remove_ongoing_process(self)

func get_tasks() -> Array:
	return sceng.scripts_queue

func get_script_by_event_details(event_details):
	
	#TODO should this be on a per task basis ?
	var _type = event_details["event_type"]
	if (_type):
		if !(("trigger_" + _type) in (trigger_details["tags"])):
			return null

	var _names = event_details["event_name"]		
	if typeof(_names) == TYPE_STRING:
		_names = [_names]
	for _name in _names:
		for task in get_tasks():
			var my_name = task.script_name
			if _name and (my_name != _name):
				continue
			#a task that won't run can't be interrupted (Assault in hero
			#form: its "is_else" surge, for Espionage's interrupt_surge)
			if !is_task_on_executed_branch(task):
				continue
			return task		
		return null
	
func print_modifiers_log():
	var result = ""
	var modifiers_log = trigger_details.get("modifiers_log",[])
	
	#don't add this information if only base element
	if modifiers_log.size() <=1:
		return ""
	
	var plus_prefix = ""
	var minus_prefix = "-"
	
	var skip_names_for = [self.get_owner()]
	var first_task = get_first_task()
	if first_task: 
		var subjects = first_task.subjects
		skip_names_for += subjects	
	for data in modifiers_log:
		var amount = data.amount
		if amount == 0:
			continue
		if amount > 0:
			result += plus_prefix + str(abs(amount))
		else:
			result += minus_prefix + str(abs(amount))
		plus_prefix = " +"
		minus_prefix= " -"
		var source = data.source
		if !(source in skip_names_for):
			result+= "(" + source.get_translated_property("shortname") +")"
	if result:
		result = "(" + result + ")"
				
	return result
