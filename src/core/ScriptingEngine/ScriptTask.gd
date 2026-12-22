# This contains information about one specific task requested by the card
# automation
#
# It also contains methods to return properties of the task and to find
# the required objects in the game
class_name ScriptTask
extends ScriptObject


const _ASK_INTEGER_SCENE_FILE = CFConst.PATH_CUSTOM + "AskInteger.tscn"
const _ASK_INTEGER_SCENE = preload(_ASK_INTEGER_SCENE_FILE)


# If true if this task has been confirmed to run by the player
# Only relevant for optional tasks (see [SP].KEY_IS_OPTIONAL)
var is_accepted := true
var is_skipped := false
var is_cost := false
var is_else := false
var needs_subject := false
var force_run_at_prime := false

#if this script generates some object outcome, it will be stored here
var process_result = null


# prepares the script_definition needed by the task to function.
func _init(owner,
		script: Dictionary,
		_trigger_object,
		_trigger_details).(owner, script, _trigger_object, _trigger_details) -> void:
	# The function name to be called gets its own var
	script_name = get_property("name")

	is_cost = get_property(SP.KEY_IS_COST)
	force_run_at_prime = get_property("force_run_at_prime", false )
	needs_subject = get_property(SP.KEY_NEEDS_SUBJECT)
	is_else = get_property(SP.KEY_IS_ELSE)
	if not SP.filter_trigger(
			script,
			trigger_object,
			owner,
			trigger_details):
		is_skipped = true

#pre-sets the subjects from the "network_prepaid" variable
#this is for network-initiated evetns that already have their costs paid
func prime_from_network_prepaid():		
	if self.script_name == "ask_integer":
		return prime_integer_from_network_prepaid()
	return set_subjects_from_network_prepaid()

#Prime is the act of choosing subjects and valid targets in preparation for the script
func prime(_prev_subjects: Array, run_type: int, sceng_stored_int: int, _all_prev_subjects: Array) -> void:

	#special case for ask_integer which is looking for an int, not subjects
	if self.script_name == "ask_integer":
		return prime_ask_integer(run_type)

	cfc.add_ongoing_process(self)
	
	var only_cost_check = ((run_type == CFInt.RunType.COST_CHECK) or
		 (run_type == CFInt.RunType.BACKGROUND_COST_CHECK))

	# We store the prev_subjects we sent to this task in case we need to
	# refer to them later	
	set_prev_subjects(_prev_subjects)
	all_prev_subjects = _all_prev_subjects
	if ((!only_cost_check
			and not is_cost and not needs_subject)
			# This is the typical spot we're checking
			# for non-cost optional confirmations.
			# The only time we're testing here during a cost-dry-run
			# is when its an "is_cost" task requiring targeting.
			# We want to avoid targeting and THEN ask for confirmation.
			# Non-targeting is_cost tasks are confirmed in the
			# ScriptingEngine loop
			or (only_cost_check
			and (is_cost or needs_subject)
			and get_property_raw(SP.KEY_SUBJECT) == "target")):
		# If this task has been specified as optional
		# We check if the player confirms it, before looking for targets
		# We check for optional confirmations only during
		# The normal run (i.e. not in a cost dry-run)
		var confirm_return = check_confirm()
		if confirm_return is GDScriptFunctionState: # Still working.
			yield(confirm_return, "completed")
	# If any confirmation is accepted, then we only draw a target
	# if either the card is a cost and we're doing a cost-dry run,
	# or the card is not a cost and we're in the normal run
	if not is_skipped and is_accepted and (!only_cost_check
			or (only_cost_check
			and (is_cost or needs_subject))):
		# We discover which other card this task will affect, if any
		var ret =_find_subjects(sceng_stored_int, run_type)
		if ret is GDScriptFunctionState && ret.is_valid(): # Still working.
			ret = yield(ret, "completed")
		if !is_valid:
			owner.cant_pay_cost_report("subjects", "no valid target for " + str(script_name) + " (subject: " + str(get_property_raw(SP.KEY_SUBJECT)) + ")")
	#print_debug(str(subjects), str(cost_dry_run))
	# We emit a signal when done so that our ScriptingEngine
	# knows we're ready to continue
	_set_primed()
	cfc.remove_ongoing_process(self)	
#	print_debug("skipped: " + str(is_skipped) +  " valid: " + str(is_valid))

func prime_integer_from_network_prepaid():
	var prepayment = get_property("network_prepaid", null)
	_network_prepaid_called = true
	if typeof(prepayment) == TYPE_DICTIONARY:
		prepayment = prepayment["subjects"]
		
	#the number may be missing (empty subjects: a task that wasn't primed
	#when the costs were paid): no prepaid number then
	if typeof(prepayment) == TYPE_ARRAY and !prepayment.empty():
		var number = prepayment[0]
		if typeof(number) == TYPE_INT:
			subjects = [number]
			return {
				"result": number
			}	
	return {}

func prime_ask_integer(_run_type: int) -> int:
	#check first if the number was already provided from an online call
	var prepaid = prime_integer_from_network_prepaid()
	if prepaid:
		#same as the player's answer below: later tasks read it as
		#"my_stored_integer" (the card's script variable). Without this,
		#a client that did not answer used 0 (Fury's Watch removed no threat
		#on the other client: desync, test_2p_nick_fury_s_watch_double_use)
		set_stored_integer(prepaid["result"])
		_set_primed()
		return prepaid["result"]

	# AskInteger tasks have to always provide a min and max value.
	# They can be computed (Dragon Punch: up to the chi counters on Iron Fist)
	var minimum = _ask_integer_bound(SP.KEY_ASK_INTEGER_MIN)
	var maximum = _ask_integer_bound(SP.KEY_ASK_INTEGER_MAX)
	if maximum < minimum:
		#no number can be chosen: as a cost, it can't be paid
		is_valid = false
		subjects = [minimum]
		_set_primed()
		return minimum

	#a background cost check ("can this card be played?", run all the time)
	#must not ask the player: the dialog kept popping up for a card with an
	#is_cost ask_integer that the player wasn't playing (Dragon Punch).
	#Any number in range will do, the smallest is used. Nothing is stored
	#(the card's my_stored_integer is game state): the number is only kept in
	#this task, for the next tasks of the check ("retrieve_integer": Maximum
	#Effort's deal_damage cost had 0 damage to deal, and couldn't be paid)
	if _run_type == CFInt.RunType.BACKGROUND_COST_CHECK:
		my_stored_integer = minimum
		subjects = [minimum]
		_set_primed()
		return minimum

	cfc.add_ongoing_process(self)
	var integer_dialog = _ASK_INTEGER_SCENE.instance()
	cfc.add_modal_menu(integer_dialog)
	integer_dialog.prep(self.owner.canonical_name, minimum, maximum)
	# We have to wait until the player has finished selecting an option
	
	yield(integer_dialog,"popup_hide")
	var number = integer_dialog.number
	set_stored_integer(number)
	# Garbage cleanup
	cfc.remove_modal_menu(integer_dialog)
	integer_dialog.queue_free()
	cfc.remove_ongoing_process(self)
	#this is a hack to store the value in "subjects"
	subjects = [number]
	_set_primed()
	return number



#min/max of an ask_integer: a number, or anything retrieve_integer_property
#understands (a func_name dictionary, a script variable)
func _ask_integer_bound(property: String) -> int:
	var value = self.get_property(property)
	if typeof(value) == TYPE_INT:
		return value
	if typeof(value) == TYPE_REAL:
		return int(value)
	return retrieve_integer_property(property)

func _set_primed():
	is_primed = true
	script_definition = cfc.ov_utils.parse_post_prime_replacements(self)		
	emit_signal("primed")

func check_confirm() -> bool:
	var owner_name = ''
	if is_instance_valid(owner):
		owner_name = owner.canonical_name
	var confirm_return = cfc.ov_utils.confirm(
			owner,
			script_definition,
			owner_name,
			script_name)
	cfc.add_ongoing_process(self)		
	if confirm_return is GDScriptFunctionState: # Still working.
		is_accepted = yield(confirm_return, "completed")
	cfc.remove_ongoing_process(self)	
	return(is_accepted)

func serialize_to_json():
	var result = .serialize_to_json()

# Stores the details arg passed the signal to use for filtering
	result["trigger_details"] = trigger_details
# If true if this task has been confirmed to run by the player
# Only relevant for optional tasks (see [SP].KEY_IS_OPTIONAL)
	result["is_accepted"] = is_accepted
	result["is_skipped"] = is_skipped
	result["is_cost"] = is_cost
	result["is_else"] = is_else
	result["needs_subject"] = needs_subject

#if this script generates some object outcome, it will be stored here
	result["process_result"] = "TODO"
	
	return result
