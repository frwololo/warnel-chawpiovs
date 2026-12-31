# This class contains all the functionality required to perform
# full rules enforcement on any card.
#
# The automation is based on [ScriptTask]s. Each such "task" performs a very specific
# manipulation of the board state, based on using existing functions
# in the object manipulated. Therefore each task function effectively provides a text-based API.
#
# This class is loaded by each card invidually during execution.
class_name ScriptingEngine
extends Reference

const _ASK_INTEGER_SCENE_FILE = CFConst.PATH_CUSTOM + "AskInteger.tscn"
const _ASK_INTEGER_SCENE = preload(_ASK_INTEGER_SCENE_FILE)

# Emitted when all tasks have been run succesfully
signal tasks_completed
# Emited when each task is completed.
signal single_task_completed(task)


var run_type : int = CFInt.RunType.NORMAL

# This is set to true whenever we're doing a cost dry-run
# and any task marked "is_cost" will not be able to manipulate the
# game state as required, either because the board is already at the
# requested state, or because something prevents it.
var can_all_costs_be_paid := true

var user_interaction_status =  CFConst.USER_INTERACTION_STATUS.NOT_CHECKED_YET

# This is checked by the yield in [Card] execute_scripts()
# to know when the cost dry-run has completed, so that it can
# check the state of `can_all_costs_be_paid`.
var all_tasks_completed := false
# Stores the inputed integer from the ask_integer task
var stored_integer: int
var scripts_queue: Array

#needs to exactly match the scripts_queue order.
#We can't do a dictionary mapping because this needs to 
#survive network transfer
#array of arrays [bool, int] 
#  where bool means initialized or not, 
#   and int is the actual value to return
var stored_integers: Array = [] 

# Each ScriptingEngine execution gets an ID.
# This can be used by games to be able to take a "snapshot" of the changes
# in the board state as the script would execute and therefore know what the 
# state of the board would be mid-execution, even during dry-runs
var snapshot_id : float = 0

 #only used to keep track for network calls
var trigger_details : Dictionary
#true if I am the client triggering this script, false if I am a peer
var is_network_master: bool = true 
#this contains the list of subjects selected remotelyby another peer to pay for the script costs
#this will allow to automatically pay for them on this client and mimic the results without having to select
var network_prepaid:Array = []

var all_subjects_so_far:= []
var additional_rules:= {}
var full_execution_complete = false

var owner
var trigger
var trigger_object
var state_scripts
var costs_executed = false
var non_costs_executed = false

#adds context to an ongoing cost calculation, 
#to avoid accepting costs that cannot be paid
var cost_context = []

# Simply initiates the [run_next_script()](#run_next_script) loop
func _init(_state_scripts: Array,
		_owner,
		_trigger_object: Node,
		_trigger_details: Dictionary) -> void:
	owner = _owner

	#if optional tags are passed, merge them with this invocation
	if _trigger_details.has("additional_tags"):
		var tags = _trigger_details["additional_tags"]
		for t in _state_scripts:
			t["tags"] = t.get("tags", []) + tags

	if _trigger_details.has("additional_script_definition"):
		var additional_def = _trigger_details["additional_script_definition"]
		for t in _state_scripts:
			for def in additional_def:
				t[def] = additional_def[def]
	
	if _trigger_details.has("trigger_type"):
		trigger = _trigger_details["trigger_type"]
	else:
		trigger = ""
	
	trigger_object = _trigger_object
	trigger_details = _trigger_details.duplicate()
	var children_trigger_details = trigger_details.duplicate()
	for redundant in CFConst.SCENG_TRIGGER_DETAILS_ERASE_FROM_CHILDREN_SCRIPTS:
		children_trigger_details.erase(redundant)
	state_scripts = _state_scripts.duplicate() 	
	add_scripts(state_scripts, owner,  trigger_object, children_trigger_details)

	fill_network_prepaid()

func fill_network_prepaid():
	# We execute the scripts locally, but in multiplayer only one player has to select
	# payments. Once they do, we send the payment information to other players,
	# and instead of selecting manually, the cost is paid automatically with the network_prepaid data
	network_prepaid = []
	if !trigger_details.has("network_prepaid"):
		return null
	
	var prepaid = trigger_details["network_prepaid"]
	if scripts_queue.size() != prepaid.size():
		var _error = 1
		print_debug ("ScriptingEngine: prepaid not same size as scripts queue" + JSON.print(trigger_details, '\t'))
		return false
	for i in range(prepaid.size()):
		scripts_queue[i].script_definition["network_prepaid"] =  prepaid[i]	

	return true


func add_update_trigger_details_recursive(details):
	for key in details:
		trigger_details[key] = details[key]
		for script in scripts_queue:
			script.trigger_details[key] = details[key]

func add_scripts(_state_scripts,
		_owner,
		_trigger_object: Node,
		_trigger_details: Dictionary,
		fifo:bool = true) -> void:
			
		var tmp_array: Array = []
		for t in _state_scripts: 	
		# We do a duplicate to allow repeat to modify tasks without danger.
			var task: Dictionary = t.duplicate(true)
			# This is the only script property which we use outside of the
			# ScriptTask object. The repeat property duplicates the whole task
			# definition in multiple tasks
			var repeat = task.get(SP.KEY_REPEAT, 1)
			if SP.VALUE_PER in str(repeat):
				var per_msg = perMessage.new(
						repeat,
						_owner,
						task.get(repeat),
						_trigger_object,
						[],
						[])
				repeat = per_msg.found_things
			# If there are no targets to repeat,  and the task was targetting
			# It means it might have fired off of a dragging action, and we want to avoid
			# it triggering when the player tries to drag it from hand and doing nothing.
			if repeat == 0 \
					and cfc.card_drag_ongoing == _owner\
					and task.get(SP.KEY_SUBJECT) == SP.KEY_SUBJECT_V_TARGET\
					and (task.get(SP.KEY_IS_COST) or task.get(SP.KEY_NEEDS_SUBJECT)):
				can_all_costs_be_paid = false
			for iter in range(repeat):
				# In case it's a targeting task, we assume we don't want to
				# spawn X targeting arrows at the same time, so we convert
				# all subsequent repeats into "previous" targets
				if iter > 0 and task.has("subject") and task["subject"] == "target":
					task["subject"] = "previous"
				var script_task := ScriptTask.new(
						_owner,
						task,
						_trigger_object,
						_trigger_details)
				script_task.parent_sceng = self
				if (fifo):
					scripts_queue.append(script_task)
				else:
					tmp_array.append(script_task)
		if (!fifo):
			tmp_array.append_array(scripts_queue)
			scripts_queue = tmp_array
		
		for _i in range (scripts_queue.size()):
			stored_integers.append([false, 0])								

func remove_script(script_ref):
	var i = 0
	var found = false
	for task in scripts_queue:
		if task == script_ref:
			found = true
			break
		i += 1
	if !found:
		return -1
	scripts_queue.remove(i)
	state_scripts.remove(i)
	if trigger_details.has("network_prepaid"):
		trigger_details["network_prepaid"].remove(i)
	return i

func insert_scripts(scripts_def, i):

	var children_trigger_details = trigger_details.duplicate()
	for redundant in CFConst.SCENG_TRIGGER_DETAILS_ERASE_FROM_CHILDREN_SCRIPTS:
		children_trigger_details.erase(redundant)
	
	for task in scripts_def:
		var script_task := ScriptTask.new(
				owner,
				task,
				trigger_object,
				children_trigger_details)		
		script_task.parent_sceng = self
		scripts_queue.insert(i, script_task)
		state_scripts.insert(i, task)
		i += 1

	if trigger_details.has("network_prepaid"):
		#TODO
		pass

# This flag will be true if we're attempting to find if the card
# has costs that need to be paid, before the effects take place.
func costs_dry_run() -> bool:
	return ((run_type == CFInt.RunType.COST_CHECK) or 
		(run_type == CFInt.RunType.BACKGROUND_COST_CHECK))


func add_rules(dict:Dictionary):
	additional_rules = dict

func has_else_condition():
	for task in scripts_queue:
		if task.is_else:
			return true
	return false

func has_cost_scripts():
	for task in scripts_queue:
		if task.is_cost:
			return true
	return false	

func has_non_cost_scripts():
	for task in scripts_queue:
		if !task.is_cost:
			return true
	return false

#sets the stored_integer for future use. 
#Also sets it in the current ongoing script so we can refer to it
func set_stored_integer(value, script: ScriptTask):
	stored_integer = value
	var index = scripts_queue.find(script)
	stored_integers[index] = [true, value]

#get the stored integer. If it's been initialized during this run,
#we retrieve that (to stay compatible with legacy)
#otherwise, try to get the most recent script before ours that had a stored value 
func get_stored_integer(starting_element: ScriptTask = null):		
	#else go through all scripts and find the latest with a stored integer 
	var start_index = scripts_queue.size()
	if starting_element:
		start_index = scripts_queue.find(starting_element)
	for i in range(start_index - 1, -1, -1):
		var stored_data = stored_integers[i]
		if (stored_data[0]):
			return stored_data[1]

	return 0


func get_precompute_objects(keep_null:= false):
	var result: = []
	for task in scripts_queue:
		if keep_null or task.process_result:
			result.append(task.process_result)
	return result

func precompute(script):
	if (!script.script_name in (CFConst.CAN_PRECOMPUTE)):
		return null
	var _tmp_run_type = run_type
	run_type = CFInt.RunType.PRECOMPUTE
	call(script.script_name, script)
	run_type = _tmp_run_type
	return script.process_result

func network_prepaid_prime():
	for task in scripts_queue:
		task.prime_from_network_prepaid()

# The main engine starts here.
# It receives array with all the tasks to execute,
# then turns each array element into a [ScriptTask] object and
# send it to the appropriate tasks.
#
# execute_mode is only used when _run_type is set to CFInt.RunType.NORMAL
# BOTH: executes both costs and non costs, this is the default
# COST_SCRIPTS_ONLY,  NON_COST_SCRIPTS_ONLY: self exeplanatory. 2 executes should be called in a row
# variables costs_executed and non_costs_executed will be set to "true" accordingly after running
func execute(_run_type, execute_mode = CFInt.RunMode.BOTH) -> void:
	snapshot_id = rand_range(1,10000000)
	all_tasks_completed = false
	run_type = _run_type	
	var only_cost_check = ((run_type == CFInt.RunType.COST_CHECK) or
		 (run_type == CFInt.RunType.BACKGROUND_COST_CHECK))
	
#	if (owner.canonical_name == CFConst.SCRIPT_BREAKPOINT_CARD_NAME ):
#		var _tmp = 1
			
	cfc.add_ongoing_process(self, "scriptingengine execute")
	# We execute the scripts locally, but in multiplayer only one player has to select
	# payments. Once they do, we send the payment information to other players,
	# and instead of selecting manually, the cost is paid automatically with the network_prepaid data
	network_prepaid = []
	if trigger_details.has("network_prepaid"):
		is_network_master = false
		self.user_interaction_status = CFConst.USER_INTERACTION_STATUS.DONE_NETWORK_PREPAID		
		var prepaid_ok = fill_network_prepaid()
		if !prepaid_ok:
			var _error = 1
			reset_cost_context()
			return false
	
		
	var prev_subjects := []
	#a task of this run was executed: prev_subjects holds its subjects (the
	#first task keeps the "previous" it was given: a nested script's comes
	#from its parent, trigger_details["prev_subjects"])
	var a_task_ran := false
	var has_else = self.has_else_condition()
	#a task found other subjects once the costs were paid: the "previous"
	#tasks after it are found again too
	var subjects_changed_after_costs := false

	if run_type in [CFInt.RunType.NORMAL, CFInt.RunType.ELSE]:
		_pre_execution_run()
	
	for task in scripts_queue:
		if !can_all_costs_be_paid and !has_else and CFConst.ABORT_EARLY_ON_COST_FAILURE:
			break
		# Failsafe for GUT tearing down while Sceng is running
		if not cfc.NMAP.has("board") or not is_instance_valid(cfc.NMAP.board): return
		# We put it into another variable to allow Static Typing benefits
		var script: ScriptTask = task
		if !only_cost_check:
			_execute_before_instructions(script)
		if is_network_master:# and not costs_dry_run():
			if script.is_else:
				network_prepaid.append({"is_valid": true, "subjects": null})
			else:
				network_prepaid.append({"is_valid": true, "subjects": []})
				
		if ((only_cost_check and not script.is_cost and not script.needs_subject)
				or (run_type == CFInt.RunType.ELSE and not script.is_else)
				or (not run_type in[CFInt.RunType.ELSE,CFInt.RunType.PRIME_ONLY]  and script.is_else)):
			continue
			
		if script.is_else and run_type == CFInt.RunType.PRIME_ONLY and can_all_costs_be_paid:
			if is_network_master:# and not costs_dry_run():
				network_prepaid.pop_back()
				network_prepaid.append({"is_valid": true, "subjects": []})			
			continue	
		# We store the temp modifiers to counters, so that things like
		# info during targetting can take them into account
		cfc.NMAP.board.counters.set_temp_counter_modifiers(
			self, task, script.owner, _retrieve_temp_modifiers(script,"counters"))
		# This is provisionally stored for games which need to use this
		# information before card subjects have been selected.
		cfc.card_temp_property_modifiers[self] = {
			"requesting_object": script.owner,
			"modifier": _retrieve_temp_modifiers(script, "properties")
		}
		if not script.is_primed:
			# Since the costs are processed serially, we can mark some costs
			# to only be paid, if all previous costs have been paid as well.
			# This allows us to avoid opening popup windows for cost selection
			# when previous costs have not been achieved (e.g. targeting)
			if script.get_property(SP.KEY_ABORT_ON_COST_FAILURE) and not can_all_costs_be_paid:
				continue
			
			_pre_task_prime(script, prev_subjects)	
			# If we have requested to use the previous target,
			# but the subject_array is empty, we check if
			# subject available in the next task and try to use that instead.
			# This allows a "previous" subject task, to be placed before
			# the task which requires a target, as long as the targetting task
			# "is_cost".
			# This is useful for example, when the targeting task would move
			# The subject to another pile but we want to check (#SUBJECT_PARENT)
			# against the parent it had before it was moved.
			if script.get_property_raw(SP.KEY_SUBJECT) == SP.KEY_SUBJECT_V_PREVIOUS\
					and prev_subjects.size() == 0:
				var current_index := scripts_queue.find(task)
				var next_task: ScriptTask = null if scripts_queue.size() <= (current_index +1) else  scripts_queue[current_index + 1]
				if next_task and next_task.subjects.size() > 0:
					prev_subjects = next_task.subjects.duplicate()
			var retrieved_integer = get_stored_integer(script)
			var all_prev_subjects = all_subjects_so_far.duplicate()
			script.prime(prev_subjects,run_type,retrieved_integer, all_prev_subjects)
			# In case the task involves targetting, we need to wait on further
			# execution until targetting has completed
			if not script.is_primed:
				yield(script,"primed")
			
			
			if script.alternate_cost_required:
				var idx = remove_script(script)
				if idx != -1:
					insert_scripts(script.alternate_cost_required, idx)
					cfc.remove_ongoing_process(self, "scriptingengine execute")
					reset_cost_context()
					return execute(_run_type)
			
			for card in script.subjects:
				if typeof(card) == TYPE_OBJECT: 
					cost_context.append(card)
			all_subjects_so_far += 	script.subjects

		if script.is_primed:
			#if authentication issue, exit early
			match script.user_interaction_status:
				CFConst.USER_INTERACTION_STATUS.NOK_UNAUTHORIZED_USER:
					self.user_interaction_status = CFConst.USER_INTERACTION_STATUS.NOK_UNAUTHORIZED_USER
					can_all_costs_be_paid = false
					break
				CFConst.USER_INTERACTION_STATUS.DONE_AUTHORIZED_USER:
					#we set this one to surface the fact that interaction was indeed required
					self.user_interaction_status = CFConst.USER_INTERACTION_STATUS.DONE_AUTHORIZED_USER
					
				
			#Add to list of prepaid stuff only if I'm the one paying the costs and actually paying them
			if is_network_master:# and not costs_dry_run():
				network_prepaid.pop_back()
				network_prepaid.append({"is_valid": script.is_valid, "subjects": script.subjects.duplicate()}) #2025-03-01 added a duplicate here attempt at bug fix
			
			if script.my_stored_integer != null:
				set_stored_integer(script.my_stored_integer,script)
			
			if script.force_run_at_prime:
				call_task(script.script_name, script)
			
		if (run_type == CFInt.RunType.PRIME_ONLY):
			#TODO There was a bug e.g. with black cat not getting its previous subjects at prime step
			#This solves it but might lead to other issues in the future, because
			#modifications are normally possible before setting prev_subjects
			if not script.get_property(SP.KEY_PROTECT_PREVIOUS):
				prev_subjects = script.subjects.duplicate()
				
			continue
		
		if script.is_primed:
			#sanity check for subjects
			var subjects_ok = script.network_prepaid_sanity_check()
			if !subjects_ok:
				var _error = 1	
			#"previous" is the subjects of the task before this one as it ran.
			#A task primed earlier (the cost check, before any task ran) kept
			#the ones found then. When an earlier task found other subjects
			#once the costs were paid (subjects_changed_after_costs, as for the
			#"previous" subjects found again below), a conditional_script's
			#condition and nested tasks looked at the wrong card (The Hood's
			#Foul Play: the second card discarded was checked as the first
			#one). Otherwise the primed ones are kept: the subjects of a task
			#can change while it runs (Tap In: engage_player, then
			#save_variable of the minion engaged)
			if run_type == CFInt.RunType.NORMAL \
					and execute_mode != CFInt.RunMode.COST_SCRIPTS_ONLY \
					and not script.is_cost and a_task_ran and subjects_changed_after_costs:
				script.prev_subjects = prev_subjects.duplicate()
			#the subjects were found before the costs were paid, the effect
			#looks at the board as it is now (Cloak's "Fetch Dagger" paid
			#with Dagger: she was locked as a resource in hand when primed,
			#she is in the discard pile now)
			if run_type == CFInt.RunType.NORMAL \
					and execute_mode != CFInt.RunMode.COST_SCRIPTS_ONLY \
					and not script.is_cost and script.find_again_after_costs:
				var changed = _find_subjects_after_costs(script, prev_subjects, subjects_changed_after_costs)
				if changed is GDScriptFunctionState:
					changed = yield(changed, "completed")
				if changed:
					subjects_changed_after_costs = true
			_pre_task_exec(script)
			
			#for some scripts we have a possibility to precompute their result
			precompute(script)
			if (run_type == CFInt.RunType.PRECOMPUTE):
				#need save previous subjects here since we bail before doing it
				script.owner.last_subjects = script.subjects
				if not script.get_property(SP.KEY_PROTECT_PREVIOUS):
					prev_subjects = script.subjects				
				continue
				
			#print("Scripting Subjects: " + str(script.subjects)) # Debug
			if script.script_name == "custom_script"\
					and not script.is_skipped and script.is_valid:
				# This class contains the customly defined scripts for each
				# card.
				var custom := CustomScripts.new(costs_dry_run())
				custom.custom_script(script)
			elif not script.is_skipped and script.is_valid\
					and (not costs_dry_run()
						or (costs_dry_run() and script.is_cost)):
				#print(script.is_valid,':',costs_dry_run())
				for card in script.subjects.duplicate():
					#ask_integer keeps its number as its subject: not a card,
					#but it must stay. Erased, the number paid as a cost was
					#lost (empty network_prepaid) and asked again (Dragon Punch)
					if typeof(card) == TYPE_INT:
						continue
					if not is_instance_valid(card):
						script.subjects.erase(card)
						continue
					card.temp_properties_modifiers[self] = {
						"requesting_object": script.owner,
						"modifier": _retrieve_temp_modifiers(script, "properties")
					}
					
				var do_execute = true
				var retcode
				if run_type ==	CFInt.RunType.NORMAL:
					match execute_mode:
						CFInt.RunMode.BOTH:
							do_execute = true
							costs_executed = true
							non_costs_executed = true
						CFInt.RunMode.COST_SCRIPTS_ONLY:
							do_execute = (script.is_cost)
							costs_executed = true
						CFInt.RunMode.NON_COST_SCRIPTS_ONLY:
							do_execute = !(script.is_cost)
							non_costs_executed = true
				
				if script.force_run_at_prime:
					#skip execute here because this was already ran during prime
					do_execute = false	
												
				if do_execute:
					retcode = call_task(script.script_name, script)
					if retcode is GDScriptFunctionState:
						retcode = yield(retcode, "completed")
				else:
					var _skipped = script.script_name
					var _tmp =1
				# We set the previous subjects only after the execution, because some tasks
				# might change the previous subjects for the future tasks
				script.owner.last_subjects = script.subjects
				if not script.get_property(SP.KEY_PROTECT_PREVIOUS):
					prev_subjects = script.subjects
				if costs_dry_run():
					#the dry run leaves a cost context on its subjects
					#(exhaustme: "exhausted"), cleared at the end of this run
					#for the cards in cost_context. Those are only recorded
					#when the task is primed above: a script checked again
					#once on the stack (same engine, already primed) kept the
					#context, and the real run then took the card as already
					#exhausted (Sowing Discord exhausted no ally)
					for card in script.subjects:
						if typeof(card) == TYPE_OBJECT and is_instance_valid(card) \
								and card.has_method("reset_cost_context") \
								and !(card in cost_context):
							cost_context.append(card)
					if retcode != CFConst.ReturnCode.CHANGED:
						can_all_costs_be_paid = false
					else:
						# We check for confirmation of optional cost tasks
						# only after checking that they are feasible
						# because there's no point in asking the player
						# about a task they cannot perform anyway.
						var confirm_return = script.check_confirm()
						if confirm_return is GDScriptFunctionState: # Still working.
							yield(confirm_return, "completed")
						if not script.is_accepted:
							can_all_costs_be_paid = false
			# If a cost script is not valid
			# (such as because the subjects cannot be matched)
			# Then we consider the costs cannot be paid.
			# However is the task was merely skipped (because filters didn't match)
			# we don't consider the whole script failed.
			# This allows us to have conditional costs based on the board state
			# which will not abort the overall script.
			elif not script.is_valid and script.is_cost:
				can_all_costs_be_paid = false
			# This allows a skipped board state filter such as filter_per_counter
			# placed in an is_cost task, to block all other tasks.
			elif script.is_skipped\
					and script.get_property(SP.KEY_FAIL_COST_ON_SKIP)\
					and script.is_cost:
				can_all_costs_be_paid = false
			# This allows a script which is not a cost to be evaluated
			# along with the costs, but only for having subjects.
			elif not script.is_valid\
					and script.needs_subject:
				can_all_costs_be_paid = false
			# If this is a dry run and the script needs a target
			# we need to set the previous_subjects now
			# because these are typically only set before the script executes.
			elif costs_dry_run() \
					and script.needs_subject \
					and not script.get_property(SP.KEY_PROTECT_PREVIOUS):
				prev_subjects = script.subjects
			
			# At the end of the task run, we loop back to the start, but of course
			# with one less item in our scripts_queue.			
			a_task_ran = true
			emit_signal("single_task_completed", task)
			cfc.card_temp_property_modifiers.erase(self)
			for card in script.subjects:
				# Some cards might be removed from the game after their execution
				if is_instance_valid(card):
					card.temp_properties_modifiers.erase(self)
#	print_debug(str(card_owner) + 'Scripting: All done!') # Debug
	all_tasks_completed = true
	if run_type in [CFInt.RunType.NORMAL, CFInt.RunType.ELSE]:
		full_execution_complete = true
	#reset cost context
	reset_cost_context()
	#all other use cases are handled above. If our user_interaction_status is still unset,
	#it means no interaction was required
	if self.user_interaction_status ==  CFConst.USER_INTERACTION_STATUS.NOT_CHECKED_YET:
		self.user_interaction_status =  CFConst.USER_INTERACTION_STATUS.DONE_INTERACTION_NOT_REQUIRED
	cfc.remove_ongoing_process(self, "scriptingengine execute")
	emit_signal("tasks_completed")

	# checking costs on multiple targeted cards in the same script,
	# is not supported at the moment due to the exponential complexities
#	elif costs_dry_run() and ta.target_dry_run_card and \
#				scripts_queue[0].get(SP.KEY_SUBJECT) == "target":
#			scripts_queue.pop_front()
#			run_next_script(card_owner,
#					scripts_queue,prev_subjects)

#Finds again the subjects of a task primed before the costs were paid, when
#no player chose them (ScriptObject.find_again_after_costs). Every client
#does it on the same board, so the payment data isn't needed for them.
#A "previous" task is only found again if an earlier task changed its
#subjects this way: otherwise its subjects can't have changed.
#Returns true if the subjects changed.
func _find_subjects_after_costs(script: ScriptTask, current_prev_subjects: Array, earlier_changed: bool) -> bool:
	if script.get_property_raw(SP.KEY_SUBJECT) == SP.KEY_SUBJECT_V_PREVIOUS:
		if !earlier_changed:
			return false
		script.set_prev_subjects(current_prev_subjects)
	var before = script.subjects.duplicate()
	script.is_valid = true
	var result = script._local_find_subjects(get_stored_integer(script), run_type)
	if result is GDScriptFunctionState:
		result = yield(result, "completed")
	script.set_subjects(result)
	return result != before

func call_task(_script_name, script) -> int: 
	#a previous task of the same script may have changed the board (a card
	#moved: flush_cache() only requests a flush, done at the next frame).
	#Without this, a task run in the same frame read stale alterants:
	#Doctor Octopus moved to set aside (Taunting Presence discarded with it),
	#then remove_threat on Light at the End was still refused by Taunting
	#Presence's cannot_remove_threat (test_1p_sinister_six_villain_defeat_taunting_presence,
	#failed or passed depending on frame timing)
	if !costs_dry_run():
		cfc.flush_cache_as_needed()
	var retcode = self.call(script.script_name, script)
	if retcode is GDScriptFunctionState:
		retcode = yield(retcode, "completed")
	post_action_events(script)
	return retcode	

func _pre_execution_run():
	pass

func _execute_before_instructions(_script: ScriptTask):
	pass

func post_action_events(_script: ScriptTask) -> int:
	return CFConst.ReturnCode.OK

func reset_cost_context():
	for card in cost_context:
		card.reset_cost_context()
	cost_context = []

# Task for rotating cards
# * Supports [KEY_IS_COST](ScriptProperties#KEY_IS_COST).
# * Requires the following keys:
#	* [KEY_SUBJECT](ScriptProperties#KEY_SUBJECT)
#	* [KEY_DEGREES](ScriptProperties#KEY_DEGREES)
func rotate_card(script: ScriptTask) -> int:
	var retcode: int
	# We inject the tags from the script into the tags sent by the signal
	var tags: Array = ["Scripted"] + script.get_property(SP.KEY_TAGS)
	for card in script.subjects:
		# The last arg is the "check" flag.
		# Unfortunately Godot does not support passing named vars
		# (See https://github.com/godotengine/godot-proposals/issues/902)
		retcode = card.set_card_rotation(script.get_property(SP.KEY_DEGREES),
				false, true, costs_dry_run(), tags)
	return(retcode)


# Task for flipping cards
# * Supports [KEY_IS_COST](ScriptProperties#KEY_IS_COST).
# * Requires the following keys:
#	* [KEY_SUBJECT](ScriptProperties#KEY_SUBJECT)
#	* [KEY_SET_FACEUP](ScriptProperties#KEY_SET_FACEUP)
func flip_card(script: ScriptTask) -> int:
	var retcode: int
	# We inject the tags from the script into the tags sent by the signal
	var tags: Array = ["Scripted"] + script.get_property(SP.KEY_TAGS)
	for card in script.subjects:
		retcode = card.set_is_faceup(script.get_property(SP.KEY_SET_FACEUP),
				false,costs_dry_run(), tags)
	return(retcode)


# Task for viewing face-down cards
# * Requires the following keys:
#	* [KEY_SUBJECT](ScriptProperties#KEY_SUBJECT)
func view_card(script: ScriptTask) -> int:
	var retcode: int

	if !script.subjects:
		return CFConst.ReturnCode.FAILED

	if costs_dry_run():
		return CFConst.ReturnCode.CHANGED
	
	for card in script.subjects:
		retcode = card.set_is_viewed(true)
	return(retcode)


# Task for moving card to a [CardContainer]
# * Supports [KEY_IS_COST](ScriptProperties#KEY_IS_COST).
# * Requires the following keys:
#	* [KEY_SUBJECT](ScriptProperties#KEY_SUBJECT)
#	* [KEY_DEST_CONTAINER](ScriptProperties#KEY_DEST_CONTAINER)
# * Optionally uses the following keys:
#	* [KEY_DEST_INDEX](ScriptProperties#KEY_DEST_INDEX)
#	* [KEY_SUBJECT_INDEX](ScriptProperties#KEY_SUBJECT_INDEX)
#	* [KEY_SRC_CONTAINER](ScriptProperties#KEY_SRC_CONTAINER)
func move_card_to_container(script: ScriptTask) -> int:
	var retcode: int = CFConst.ReturnCode.CHANGED
	if !script.subjects:
		return CFConst.ReturnCode.FAILED
		
	if not costs_dry_run():
		# We inject the tags from the script into the tags sent by the signal
		var tags: Array = ["Scripted"] + script.get_property(SP.KEY_TAGS)
		var dest_str = script.get_property(SP.KEY_DEST_CONTAINER)
		if !dest_str:
			return CFConst.ReturnCode.FAILED
		var dest_container: CardContainer = cfc.NMAP.get(dest_str.to_lower(), null)
		if !dest_container:
			return CFConst.ReturnCode.FAILED
		var dest_index = script.get_property(SP.KEY_DEST_INDEX)
		if str(dest_index) == SP.KEY_SUBJECT_INDEX_V_TOP:
			dest_index = -1
		elif str(dest_index) == SP.KEY_SUBJECT_INDEX_V_BOTTOM:
			dest_index = 0
		# If we're placing in a random index, we're simply choosing a random
		# card in the container, and placing in its position
		elif str(dest_index) == SP.KEY_SUBJECT_INDEX_V_RANDOM:
			dest_index = dest_container.get_card_index(dest_container.get_random_card())
		for card in script.subjects:
			# We don't allow to draw more cards than the hand size
			# But we don't consider it a failed cost (as most games allow you
			# to try and draw more cards when you're full but just won't draw any)
			card.move_to(dest_container,dest_index, null, tags)
	return(retcode)


# Task for playing a card to the board directly.
# * Supports [KEY_IS_COST](ScriptProperties#KEY_IS_COST).
# * Requires the following keys
#	* [KEY_SUBJECT](ScriptProperties#KEY_SUBJECT)
#	* One of the following:
#		* [KEY_GRID_NAME](ScriptProperties#KEY_GRID_NAME)
#		* [KEY_BOARD_POSITION](ScriptProperties#KEY_BOARD_POSITION)
# * Optionally uses the following keys:
#	* [KEY_SUBJECT_INDEX](ScriptProperties#KEY_SUBJECT_INDEX)
#	* [KEY_SRC_CONTAINER](ScriptProperties#KEY_SRC_CONTAINER)
func move_card_to_board(script: ScriptTask) -> int:
	var retcode: int = CFConst.ReturnCode.CHANGED
	var grid_name: String = script.get_property(SP.KEY_GRID_NAME)
	# We inject the tags from the script into the tags sent by the signal
	var tags: Array = ["Scripted"] + script.get_property(SP.KEY_TAGS)
	if grid_name:
		var grid: BoardPlacementGrid
		var slot: BoardPlacementSlot
		grid = cfc.NMAP.board.get_grid(grid_name)
		if grid:
			# If there's more subjects to move than available slots
			# we don't move anything
			if script.subjects.size() > grid.count_available_slots() \
					and not grid.auto_extend:
				# If the found grid was full and not allowed to auto-extend,
				# we return FAILED for cost_checking purposes.
				retcode = CFConst.ReturnCode.FAILED
			elif not costs_dry_run():
				for card in script.subjects:
					if card.get_grid_name() == grid_name:
						#skip if we're trying to move to the same place
						continue
					slot = grid.find_available_slot()

					if slot:
						# Setting the highlight lets the move_to() method
						# Know we're moving into that slot
						card.move_to(cfc.NMAP.board, -1, slot, tags)
		else:
			# If the named grid  was not found, we inform the developer.
			print_debug("WARNING: Script from card '"
					+ script.owner.canonical_name
					+ "' requested card move to grid '"
					+ grid_name + "', but no grid of such name was found.")
	else:
		var board_position = script.get_property(SP.KEY_BOARD_POSITION)
		var count = 0
		for card in script.subjects:
			# To avoid overlapping on the board, we spawn the cards
			# Next to each other.
			board_position.x += \
					count * card.canonical_size.x * card.play_area_scale
			count += 1
			# We assume cards moving to board want to be face-up
			if not costs_dry_run():
				card.move_to(cfc.NMAP.board, -1, board_position, tags)

	return(retcode)


# Task from modifying tokens on a card
# * Supports [KEY_IS_COST](ScriptProperties#KEY_IS_COST).
# * Can be affected by [Alterants](ScriptProperties#KEY_ALTERANTS).
# * Requires the following keys:
#	* [KEY_SUBJECT](ScriptProperties#KEY_SUBJECT)
#	* [KEY_TOKEN_NAME](ScriptProperties#KEY_TOKEN_NAME)
#	* [KEY_MODIFICATION](ScriptProperties#KEY_MODIFICATION)
# * Optionally uses the following keys:
#	* [KEY_SET_TO_MOD](ScriptProperties#KEY_SET_TO_MOD)
func mod_tokens(script: ScriptTask) -> int:
	cfc.add_ongoing_process(self)
	var retcode: int
	var modification: int
	var alteration = 0
	var token_name: String = script.get_property(SP.KEY_TOKEN_NAME, "")
	if !token_name:
		return CFConst.ReturnCode.FAILED
	# We inject the tags from the script into the tags sent by the signal
	var tags: Array = ["Scripted"] + script.get_property(SP.KEY_TAGS)
	if str(script.get_property(SP.KEY_MODIFICATION)) == SP.VALUE_RETRIEVE_INTEGER:
		modification = get_stored_integer(script)
		if script.get_property(SP.KEY_IS_INVERTED):
			modification *= -1
		modification += script.get_property(SP.KEY_ADJUST_RETRIEVED_INTEGER)
	elif SP.VALUE_PER in str(script.get_property(SP.KEY_MODIFICATION)):
		var per_msg = perMessage.new(
				script.get_property(SP.KEY_MODIFICATION),
				script.owner,
				script.get_property(script.get_property(SP.KEY_MODIFICATION)),
				null,
				script.subjects,
				script.prev_subjects)
		modification = per_msg.found_things
		if script.get_property(SP.KEY_IS_INVERTED):
			modification *= -1		
	else:
		modification = script.retrieve_integer_property(SP.KEY_MODIFICATION)
		if script.get_property(SP.KEY_IS_INVERTED):
			modification *= -1		
	var set_to_mod: bool = script.get_property(SP.KEY_SET_TO_MOD)
	if not set_to_mod:
		alteration = _check_for_alterants(script, modification)
		if alteration is GDScriptFunctionState:
			alteration = yield(alteration, "completed")
	var token_diff := 0
	
	if !script.subjects and !script.script_definition.has("subject"):
		script.subjects = [script.owner]
		
	for card in script.subjects:
		var current_tokens: int
		# If we're storing the integer, we want to store the difference
		# cumulative difference between the current and modified tokens
		# among all the cards
		# If if se set tokens to 1, and one card had 3 tokens,
		# while another had 0
		# The total stored integer would be -1
		# This allows us to do an effect like
		# Remove all Poison tokens from all cards, draw a card for each token removed.
		if script.get_property(SP.KEY_STORE_INTEGER):
			current_tokens = card.tokens.get_token_count(token_name)
			if set_to_mod:
				token_diff += modification + alteration - current_tokens
			elif current_tokens + modification + alteration < 0:
				token_diff += -current_tokens
			else:
				token_diff = modification + alteration
		if card.tokens.is_payment_locked(token_name, modification + alteration, script):
			retcode = CFConst.ReturnCode.FAILED
			continue
		retcode = card.tokens.mod_token(token_name,
				modification + alteration,set_to_mod,costs_dry_run(), tags)
	if script.get_property(SP.KEY_STORE_INTEGER):
		set_stored_integer(token_diff, script)
		
	cfc.remove_ongoing_process(self)	
	return(retcode)


# Task from creating a new card instance on the board
# * Can be affected by [Alterants](ScriptProperties#KEY_ALTERANTS)
# * Requires the following keys:
#	* [KEY_CARD_NAME](ScriptProperties#KEY_CARD_NAME): name of the Card as per card definitions
#	* One of the following:
#		* [KEY_GRID_NAME](ScriptProperties#KEY_GRID_NAME)
#		* [KEY_BOARD_POSITION](ScriptProperties#KEY_BOARD_POSITION)
# * Optionally uses the following keys:
#	* [KEY_OBJECT_COUNT](ScriptProperties#KEY_OBJECT_COUNT)
func spawn_card(script: ScriptTask) -> void:
	cfc.add_ongoing_process(self)
	var card: Card
	var count: int
	var alteration = 0
	var canonical_name: String = script.get_property(SP.KEY_CARD_NAME)	
	var constraints: String = script.get_property("constraints", {})
	#TODO this will not always work
	var canonical_id = cfc.get_corrected_card_id(canonical_name, constraints)
	var grid_name: String = script.get_property(SP.KEY_GRID_NAME)
	var tags: Array = ["Scripted"] + script.get_property(SP.KEY_TAGS)
	if str(script.get_property(SP.KEY_OBJECT_COUNT)) == SP.VALUE_RETRIEVE_INTEGER:
		count = get_stored_integer(script)
		if script.get_property(SP.KEY_IS_INVERTED):
			count *= -1
		count += script.get_property(SP.KEY_ADJUST_RETRIEVED_INTEGER)
	elif SP.VALUE_PER in str(script.get_property(SP.KEY_OBJECT_COUNT)):
		var per_msg = perMessage.new(
				script.get_property(SP.KEY_OBJECT_COUNT),
				script.owner,
				script.get_property(script.get_property(SP.KEY_OBJECT_COUNT)),
				null,
				script.subjects,
				script.prev_subjects)
		count = per_msg.found_things
	else:
		count = script.get_property(SP.KEY_OBJECT_COUNT)
	alteration = _check_for_alterants(script, count)
	if alteration is GDScriptFunctionState:
		alteration = yield(alteration, "completed")
	var spawned_cards := []
	if grid_name:
		var grid: BoardPlacementGrid
		var slot: BoardPlacementSlot
		grid = cfc.NMAP.board.get_grid(grid_name)
		if grid:
			for _iter in range(count + alteration):
				slot = grid.find_available_slot()
				# We need a small delay, to allow a potential new slot to instance
				yield(script.owner.get_tree().create_timer(0.05), "timeout")
				if slot:
					card = cfc.instance_card(canonical_id, -2)
					cfc.NMAP.board.add_child(card)
					card.position = slot.rect_global_position
					slot.set_occupying_card(card)
					card.set_state(Card.CardState.ON_PLAY_BOARD)
					spawned_cards.append(card)
					scripting_bus.emit_signal("card_spawned", card, {"tags": tags})
	else:
		for iter in range(count + alteration):
			card = cfc.instance_card(canonical_id, -2)
			var board_position: Vector2 = script.get_property(SP.KEY_BOARD_POSITION)
			cfc.NMAP.board.add_child(card)
			card.position = board_position
			# If we're spawning more than 1 card, we place the extra ones
			# +1 card-length to the right each.
			card.position.x += \
					iter * card.canonical_size.x * card.play_area_scale
			card.set_state(Card.CardState.ON_PLAY_BOARD)
			card.set_to_idle()
			spawned_cards.append(card)
			scripting_bus.emit_signal("card_spawned", card, {"tags": tags})
	# We set the spawned cards as the subjects, so that they can be
	# used by other followup scripts
	script.set_subjects(spawned_cards)
	# Adding a small delay to allow the cards to finish instancing and setting their
	# properties
	yield(script.owner.get_tree().create_timer(0.1), "timeout")
	cfc.remove_ongoing_process(self)

# Task from creating a new card instance in a CardContainer
# * Can be affected by [Alterants](ScriptProperties#KEY_ALTERANTS)
# * Requires the following keys:
#	* One of the following:
#		* [KEY_CARD_NAME](ScriptProperties#KEY_CARD_NAME): name of the Card as per card definitions
#		* [KEY_CARD_FILTERS](ScriptProperties#KEY_CARD_FILTERS): A dictionary to pass to CardFilter to filter possible cards from the card pool
#			if KEY_CARD_FILTERS is specified then the following key has to also be specified:
#			* if [KEY_SELECTION_CHOICES_AMOUNT](ScriptProperties#KEY_SELECTION_CHOICES_AMOUNT): How to select cards based on the specified filters
#	* [KEY_DEST_CONTAINER](ScriptProperties#KEY_DEST_CONTAINER): The container in which to place the created card
# * Optionally uses the following keys:
#	* [KEY_OBJECT_COUNT](ScriptProperties#KEY_OBJECT_COUNT)
func spawn_card_to_container(script: ScriptTask) -> void:
	var card: Card
	var count: int
	var alteration = 0
	var canonical_name = script.get_property(SP.KEY_CARD_NAME)
	
	var card_filters = script.get_property(SP.KEY_CARD_FILTERS)
	var tags: Array = ["Scripted"] + script.get_property(SP.KEY_TAGS)
	if card_filters:
		var selection_amount = script.get_property(SP.KEY_SELECTION_CHOICES_AMOUNT)
		var compiled_filters := []
		for filter_props in card_filters:
			var card_filter := CardFilter.new(
					filter_props.property,
					filter_props.value,
					filter_props.get("comparison", "eq"),
					filter_props.get("compare_int_as_str", false))
			compiled_filters.append(card_filter)
		var filtered_cards : Array = cfc.ov_utils.filter_card_pool(compiled_filters)
		# If we found less potential cards than the amount to select from, we adjust
		if filtered_cards.size() < selection_amount:
			selection_amount = filtered_cards.size()
		CFUtils.shuffle_array(filtered_cards)
		if filtered_cards.size() == 0:
			printerr("WARN: Cannot find any cards to spawn with the selected filter for script:\n" + str(script.script_definition))
			return
		if selection_amount < 0:
			 return
		if selection_amount == 1:
			canonical_name = filtered_cards[0]
		else:
			filtered_cards = filtered_cards.slice(0,selection_amount - 1)
			var select_params = {
				SP.KEY_SELECTION_COUNT: 1,
				SP.KEY_SELECTION_TYPE: "min",
			}
			var select_return = cfc.ov_utils.select_card(
					filtered_cards, select_params, cfc.NMAP.board, script)
			if select_return is GDScriptFunctionState: # Still working.
				select_return = yield(select_return, "completed")
			if typeof(select_return) == TYPE_ARRAY:
				canonical_name = select_return[0]
			else:
				return
	var dest_container: CardContainer = cfc.NMAP[script.get_property(SP.KEY_DEST_CONTAINER).to_lower()]
	if str(script.get_property(SP.KEY_OBJECT_COUNT)) == SP.VALUE_RETRIEVE_INTEGER:
		count = get_stored_integer(script)
		if script.get_property(SP.KEY_IS_INVERTED):
			count *= -1
		count += script.get_property(SP.KEY_ADJUST_RETRIEVED_INTEGER)
	elif SP.VALUE_PER in str(script.get_property(SP.KEY_OBJECT_COUNT)):
		var per_msg = perMessage.new(
				script.get_property(SP.KEY_OBJECT_COUNT),
				script.owner,
				script.get_property(script.get_property(SP.KEY_OBJECT_COUNT)),
				null,
				script.subjects,
				script.prev_subjects)
		count = per_msg.found_things
	else:
		count = script.get_property(SP.KEY_OBJECT_COUNT)
	alteration = _check_for_alterants(script, count)
	if alteration is GDScriptFunctionState:
		alteration = yield(alteration, "completed")
	var spawned_cards := []
	for iter in range(count + alteration):
		#TODO this will not always work
		var canonical_id = cfc.get_corrected_card_id(canonical_name)
			
		card = cfc.instance_card(canonical_id, -2)
		if not script.get_property(SP.KEY_IMMEDIATE_PLACEMENT):
			cfc.NMAP.board.add_child(card)
			card.scale = Vector2(0.1,0.1)
			if 'rect_global_position' in script.owner:
				card.global_position = script.owner.rect_global_position
			else:
				card.global_position = script.owner.global_position
			card.global_position.x += \
					iter * CFConst.CARD_SIZE.x * 0.2
			card.spawn_destination = dest_container
			card.set_state(Card.CardState.MOVING_TO_SPAWN_DESTINATION)
		else:
			dest_container.add_child(card)
			card.set_to_idle()
			scripting_bus.emit_signal("card_spawned", card, {"tags": tags})
		# We set the drawn cards as the subjects, so that they can be
		# used by other followup scripts
		yield(cfc.get_tree().create_timer(0.2), "timeout")
		spawned_cards.append(card)
	script.set_subjects(spawned_cards)

# Task from shuffling a CardContainer
# * Requires the following keys:
#	* [KEY_DEST_CONTAINER](ScriptProperties#KEY_DEST_CONTAINER)
func shuffle_container(script: ScriptTask) -> void:
	cfc.add_ongoing_process(self)
	var container: CardContainer = cfc.NMAP[script.get_property(SP.KEY_DEST_CONTAINER).to_lower()]
	while container.are_cards_still_animating():
		yield(container.get_tree().create_timer(0.2), "timeout")
	container.shuffle_cards()
	# If there's no shuffle aniumation, we will get stuck if we yield.
	if container.is_in_group("piles") and container.shuffle_style != CFConst.ShuffleStyle.NONE:
		yield(container, "shuffle_completed")
	cfc.remove_ongoing_process(self)

# Task from making the owner card an attachment to the subject card.
# * Requires the following keys:
#	* [KEY_SUBJECT](ScriptProperties#KEY_SUBJECT)
func attach_to_card(script: ScriptTask) -> int:	
	if !script.subjects:
		return CFConst.ReturnCode.FAILED
		
	if costs_dry_run():
		return CFConst.ReturnCode.CHANGED
	# We inject the tags from the script into the tags sent by the signal
	var tags: Array = ["Scripted"] + script.get_property(SP.KEY_TAGS)

	script.owner.attach_to_host(script.subjects[0], false, tags)

	return CFConst.ReturnCode.CHANGED

# Task from making the subject card an attachment to the owner card.
# * Requires the following keys:
#	* [KEY_SUBJECT](ScriptProperties#KEY_SUBJECT)
func host_card(script: ScriptTask) -> int:	
	if !script.subjects:
		return CFConst.ReturnCode.FAILED
		
	var tags: Array = ["Scripted"] + script.get_property(SP.KEY_TAGS)
	
	var host = script.owner
	var host_str = script.get_property_raw("host", "")
	if host_str and typeof(host_str) == TYPE_STRING:
		host = script._local_find_subjects(0, CFInt.RunType.NORMAL, {"subject" : host_str})
		if host:
			host = host[0]
	
	if !host:
		return CFConst.ReturnCode.FAILED
	
	for card in script.subjects:
		card.attach_to_host(host, false, tags)

	return CFConst.ReturnCode.CHANGED

# Task for modifying a card's properties
# * Requires the following keys:
#	* [KEY_SUBJECT](ScriptProperties#KEY_SUBJECT)
#	* [KEY_MODIFY_PROPERTIES](ScriptProperties#KEY_MODIFY_PROPERTIES)
func modify_properties(script: ScriptTask) -> int:
	var retcode: int = CFConst.ReturnCode.OK
	# We inject the tags from the script into the tags sent by the signal
	var tags: Array = ["Scripted"] + script.get_property(SP.KEY_TAGS)
	for card in script.subjects:
		var properties = script.get_property(SP.KEY_MODIFY_PROPERTIES)
		for property in properties:
			var alteration = null
			# We can only alter numerical properties
			var modification : int
			if property in CardConfig.PROPERTIES_NUMBERS:
				var new_value : int
				# We need to calculate what the future value would be, to pass
				# it to the alterant as the modification properties
				# As we might have alterants that modify values increasing
				# or decreasing specifically.
				if typeof(properties[property]) == TYPE_STRING:
					# A per value can also be in the form of
					# "+per_..." which signifies adjusting the existing value
					# by the value of the per calculation
					if SP.VALUE_PER in properties[property]:
						var per_msg = perMessage.new(
								# We remove any plus sign which marks
								# adjustment of property
								properties[property].lstrip('+'),
								script.owner,
								# This retrieves the dictionary named after the
								# per_value
								# -per is not supported!
								script.get_property(properties[property].lstrip('+')),
								null,
								script.subjects,
								script.prev_subjects)
						modification = per_msg.found_things
						# We cannot check for +/- using .is_valid_integer() because
						# the value might be something like '+per_counter'
						if '+' in properties[property] or '-' in properties[property]:
							new_value = card.get_property(property)\
									+ modification
						else:
							new_value = modification
					# if the value is not a per, then it might be a +/- adjustemnt
					# which we only handle if the current card property is an actual integer
					elif properties[property].is_valid_integer()\
							and typeof(card.get_property(property)) == TYPE_INT:
						modification = int(properties[property])
						new_value = card.get_property(property) + modification
					# If the string in the modification is not a valid integer
					# Then there's no point in checking for alterants,
					# and we just assign it as is to the card's property
					# (i.e. we do nothing at this point,
					# and it is assigned later in the code)
				else:
					modification = script.retrieve_integer_property(property, 0, properties) # properties[property]
					new_value = modification
				# We do not check for alterants on card numer properties
				# which are set as strings (e.g. things like 'X')
				if typeof(card.get_property(property)) == TYPE_INT:
					alteration = _check_for_property_alterants(
							script,
							card.get_property(property),
							new_value,
							modification,
							property)
					cfc.add_ongoing_process(self)		
					if alteration is GDScriptFunctionState:
						alteration = yield(alteration, "completed")
					cfc.remove_ongoing_process(self)
			# We set the value according to whatever was in the script
			# which covers string and array values
			# but integers will need some processing for alterants.
			var value = properties[property]
			if typeof(properties[property]) != TYPE_STRING:
				value = script.retrieve_integer_property(property, 0, properties)
			# Alteration should work on both property sets and mods
			# Since mods are specified with a string (e.g. "+3")
			# We need to convert the value + alteration into a string as well
			if alteration != null:
				value = modification + alteration
				# We cannot check for +/- using .is_valid_integer() because
				# the value might be something like '+per_counter'
				if typeof(properties[property]) == TYPE_STRING\
						and ('+' in properties[property] or '-' in properties[property]):
					# If the value is positive, we need to put the '+' in front
					if value >= 0:
						value = '+' + str(value)
					# If the value is negative, the '-' in front will be there
					else:
						# modify_property(), always expects a string for a value
						value = str(value)
			var ret_once = card.modify_property(
					property,
					value,
					costs_dry_run(),
					tags)
			if ret_once == CFConst.ReturnCode.FAILED:
				retcode = ret_once
			elif ret_once == CFConst.ReturnCode.CHANGED\
					and retcode != CFConst.ReturnCode.FAILED:
				# We only need one of the properties requested to be
				# modified before we consider that we changed something.
				# But only if any of the other modifications hasn't failed
				retcode = ret_once
	return(retcode)


# Requests the player input an integer, then stores it in a script-global
# variable to be used by any subsequent task
# * Requires the following keys:
#	* [KEY_ASK_INTEGER_MIN](ScriptProperties#KEY_ASK_INTEGER_MIN)
#	* [KEY_ASK_INTEGER_MAX](ScriptProperties#KEY_ASK_INTEGER_MAX)
# moved all functionality to the prime function in ScriptObject
func ask_integer(_script: ScriptTask) -> int:
	return CFConst.ReturnCode.CHANGED
	

# counts the number of subjects of a task, then stores that number in stored_integer
func count_subjects(script: ScriptTask) -> int:
	var retcode = CFConst.ReturnCode.CHANGED #always succeeds
	
	set_stored_integer(script.subjects.size(), script)
	
	return retcode

# counts the number of a specific token on a subject, then stores that number in stored_integer
#the returned in isn't the count, only returns OK if >0 
func count_tokens(script: ScriptTask) -> int:
	var token_name = script.get_property(SP.KEY_TOKEN_NAME)
	if !script.subjects.size():
		return CFConst.ReturnCode.FAILED
	
	var card = script.subjects[0]
	set_stored_integer(card.tokens.get_token_count(token_name), script)
	return CFConst.ReturnCode.CHANGED

# Adds a specified BoardPlacementGrid scene to the board at the specified position
# * Requires the following keys:
#	* [KEY_SCENE_PATH](ScriptProperties#KEY_SCENE_PATH): path to BoardPlacementGrid .tscn file
#	* One of the following:
#		* [KEY_BOARD_POSITION](ScriptProperties#KEY_BOARD_POSITION)
#		* [KEY_GRID_NAME](ScriptProperties#KEY_GRID_NAME)
# * Optionally uses the following keys:
#	* [KEY_OBJECT_COUNT](ScriptProperties#KEY_OBJECT_COUNT)
#	* [KEY_GRID_NAME](ScriptProperties#KEY_GRID_NAME)
func add_grid(script: ScriptTask) -> void:
	var count: int
	var grid_name : String = script.get_property(SP.KEY_GRID_NAME)
	var board_position: Vector2 = script.get_property(SP.KEY_BOARD_POSITION)
	var grid_scene: String = script.get_property(SP.KEY_SCENE_PATH)
	if str(script.get_property(SP.KEY_OBJECT_COUNT)) == SP.VALUE_RETRIEVE_INTEGER:
		count = get_stored_integer(script)
		if script.get_property(SP.KEY_IS_INVERTED):
			count *= -1
		count += script.get_property(SP.KEY_ADJUST_RETRIEVED_INTEGER)
	else:
		count = script.get_property(SP.KEY_OBJECT_COUNT)
	for iter in range(count):
		var grid: BoardPlacementGrid = load(grid_scene).instance()
		# A small delay to allow the instance to be added
		yield(script.owner.get_tree().create_timer(0.05), "timeout")
		cfc.NMAP.board.add_child(grid)
		# If the grid name is empty, we use the predefined names in the scene.
		if grid_name != "":
			grid.name = grid_name
			grid.name_label.text = grid_name
		grid.rect_position = board_position
		# If we're spawning more than 1 grid, we place the extra ones
		# +1 card-width below, becase we assume they're spanwining with more
		# than 1 column.
		grid.rect_position.y += \
				iter * grid.card_size.y * grid.card_play_scale

# Task for modifying a a counter.
# If this task is specified, the variable [counters](Board#counters) **has** to be set
# inside the board script
# * Supports [KEY_IS_COST](ScriptProperties#KEY_IS_COST).
# * Can be affected by [Alterants](ScriptProperties#KEY_ALTERANTS)
# * Requires the following keys:
#	* [KEY_COUNTER_NAME](ScriptProperties#KEY_COUNTER_NAME)
#	* [KEY_MODIFICATION](ScriptProperties#KEY_MODIFICATION)
# * Optionally uses the following keys:
#	* [KEY_SET_TO_MOD](ScriptProperties#KEY_SET_TO_MOD)
func mod_counter(script: ScriptTask) -> int:
	cfc.add_ongoing_process(self)
	var counter_name: String = script.get_property(SP.KEY_COUNTER_NAME)
	var modification: int
	var alteration = 0
	# We inject the tags from the script into the tags sent by the signal
	var tags: Array = ["Scripted"] + script.get_property(SP.KEY_TAGS)
	if str(script.get_property(SP.KEY_MODIFICATION)) == SP.VALUE_RETRIEVE_INTEGER:
		# If the modification is requested, is only applies to stored integers
		# so we flip the stored_integer's value.
		modification = get_stored_integer(script)
		if script.get_property(SP.KEY_IS_INVERTED):
			modification *= -1
		modification += script.get_property(SP.KEY_ADJUST_RETRIEVED_INTEGER)
	elif SP.VALUE_PER in str(script.get_property(SP.KEY_MODIFICATION)):
		var per_msg = perMessage.new(
				script.get_property(SP.KEY_MODIFICATION),
				script.owner,
				script.get_property(script.get_property(SP.KEY_MODIFICATION)),
				null,
				script.subjects,
				script.prev_subjects)
		modification = per_msg.found_things
	else:
		modification = script.get_property(SP.KEY_MODIFICATION)
	var set_to_mod: bool = script.get_property(SP.KEY_SET_TO_MOD)
	if not set_to_mod:
		alteration = _check_for_alterants(script, modification)
		if alteration is GDScriptFunctionState:
			alteration = yield(alteration, "completed")
	if script.get_property(SP.KEY_STORE_INTEGER):
		var current_count = cfc.NMAP.board.counters.get_counter(
				counter_name, script.owner)
		if set_to_mod:
			set_stored_integer(modification + alteration - current_count, script)
		elif current_count + modification + alteration < 0:
			set_stored_integer(-current_count, script)
		else:
			set_stored_integer(modification + alteration, script)
	var retcode: int = cfc.NMAP.board.counters.mod_counter(
			counter_name,
			modification + alteration,
			set_to_mod,
			costs_dry_run(),
			script.owner,
			tags)
	cfc.remove_ongoing_process(self)		
	return(retcode)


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
	cfc.add_ongoing_process(self)
	var retcode : int = CFConst.ReturnCode.CHANGED
	# If your subject is "self" make sure you know what you're doing
	# or you might end up in an inifinite loop
	var _trigger_details = {
		"prev_subjects" : script.prev_subjects,
		"parent_script": script 
	}
	for card in script.subjects:
		var requested_exec_state = script.get_property(SP.KEY_REQUIRE_EXEC_STATE)
		# If not specific exec_state has been requested
		# we execute whatever scripts of the state the card is currently in.
		if not requested_exec_state or requested_exec_state == card.get_state_exec():
			var sceng = card.execute_scripts(
					script.owner,
					script.get_property(SP.KEY_EXEC_TRIGGER),
					_trigger_details, run_type)
			# We make sure we wait until the execution is finished
			# before cleaning out the temp properties/counters
			if sceng is GDScriptFunctionState:
				sceng = yield(sceng, "completed")
			# Executing scripts on other cards need to noy only check their
			# own costs are possible, but the target cards as well
			# but only if the subject is explictly specified, such as
			# target. We don't want to play a card which will not affect its
			# explicit target, but we do want to be able to play a card
			# which, for example, tries to affect all cards on the table,
			# but none of them is actually affected.
			if sceng and not sceng.can_all_costs_be_paid\
					and not script.get_property(SP.KEY_SUBJECT)\
					in [SP.KEY_SUBJECT_V_BOARDSEEK, SP.KEY_SUBJECT_V_TUTOR]:
				retcode = CFConst.ReturnCode.FAILED
	cfc.remove_ongoing_process(self)
	return(retcode)


# Task for executing nested tasks
# This task will execute internal non-cost cripts accordin to its own
# nested cost instructions.
# Therefore if you set this task as a cost,
# it will modify the board, even if other costs of this script
# could not be paid.
# You can use [SP.KEY_ABORT_ON_COST_FAILURE](SP#KEY_ABORT_ON_COST_FAILURE)
# to control this behaviour better
func nested_script(script: ScriptTask) -> int:
	cfc.add_ongoing_process(self)
	var retcode : int = CFConst.ReturnCode.CHANGED
	var nested_task_list: Array = script.get_property(SP.KEY_NESTED_TASKS)
	var sceng = cfc.scripting_engine.new(
			nested_task_list,
			script.owner,
			script.trigger_object,
			script.trigger_details)
	# In case the script involves targetting, we need to wait on further
	# execution until targetting has completed
	sceng.execute(CFInt.RunType.COST_CHECK)
	if not sceng.all_tasks_completed:
		yield(sceng,"tasks_completed")
	# If the dry-run of the ScriptingEngine returns that all
	# costs can be paid, then we proceed with the actual run
	if sceng.can_all_costs_be_paid:
		sceng.execute(CFInt.RunType.NORMAL)
		if not sceng.all_tasks_completed:
			yield(sceng,"tasks_completed")
	# This will only trigger when costs could not be paid, and will
	# execute the "is_else" tasks
	elif not sceng.can_all_costs_be_paid:
		sceng.execute(CFInt.RunType.ELSE)
	# If the nested task had a cost which could not be paid
	# we return a failed result. This means that if the nested_script task
	# was also marked as a cost itself, then it will block execution of
	# further non-cost tasks.
	if not sceng.can_all_costs_be_paid:
		retcode = CFConst.ReturnCode.FAILED
	cfc.remove_ongoing_process(self)	
	return(retcode)


# Does nothing. Useful for selecting subjects to pass to further filters etc.
# warning-ignore:unused_argument
func null_script(script: ScriptTask) -> int:
	return(CFConst.ReturnCode.CHANGED)


# Initiates a seek through the table to see if there's any cards
# which have scripts which modify the intensity of the current task.
func _check_for_alterants(script: ScriptTask, value: int, subject = null) -> int:
	var alteration = CFScriptUtils.get_altered_value(
		script.owner,
		script.script_name,
		script.script_definition,
		value,
		subject)
	if alteration is GDScriptFunctionState:
		alteration = yield(alteration, "completed")
	return(alteration.value_alteration)


# Initiates a seek through the table to see if there's any cards
# which have scripts which modify the intensity of modify_properties tasks
# This is very much like _check_for_alterants, but it requires a customized
# dictionary to be sent, so we need more complex inputs as well
func _check_for_property_alterants(
		script: ScriptTask,
		old_value: int,
		new_value: int,
		value: int,
		property: String) -> int:
	var script_def = script.script_definition.duplicate()
	# When altering properties, we want to search for alterants
	# only for the specific property we're changing
	script_def[SP.TRIGGER_PROPERTY_NAME] = property
	script_def[SP.KEY_MODIFICATION] =\
			script_def[SP.KEY_MODIFY_PROPERTIES][property]
	script_def[SP.TRIGGER_PREV_COUNT] = old_value
	script_def[SP.TRIGGER_NEW_COUNT] = new_value
	var alteration = CFScriptUtils.get_altered_value(
		script.owner,
		script.script_name,
		script_def,
		value)
	if alteration is GDScriptFunctionState:
		alteration = yield(alteration, "completed")
	return(alteration.value_alteration)


func _retrieve_temp_modifiers(script: ScriptTask, type: String) -> Dictionary:
	var temp_modifiers: Dictionary
	if type == "properties":
		temp_modifiers = script.get_property(
				SP.KEY_TEMP_MOD_PROPERTIES).duplicate()
	else:
		temp_modifiers = script.get_property(
				SP.KEY_TEMP_MOD_COUNTERS).duplicate()
	for value in temp_modifiers:
		if str(temp_modifiers[value]) == SP.VALUE_RETRIEVE_INTEGER:
			temp_modifiers[value] = get_stored_integer(script)
			if script.get_property(SP.KEY_IS_INVERTED):
				temp_modifiers[value] *= -1
			temp_modifiers[value] += script.get_property(SP.KEY_ADJUST_RETRIEVED_INTEGER)
	return(temp_modifiers)

# Extendable function to perform extra checks on the script
# according to game logic
func _pre_task_prime(_script: ScriptTask, _prev_subjects:=[]) -> void:
	pass

# Extendable function to perform extra checks on the script
# according to game logic
func _pre_task_exec(_script: ScriptTask) -> void:
	pass

