class_name SelectionWindow
extends Container

signal confirmed()

# The path to the GridCardObject scene.
const _GRID_CARD_OBJECT_SCENE_FILE = CFConst.PATH_CORE\
		+ "CardViewer/CVGridCardObject.tscn"
const _GRID_CARD_OBJECT_SCENE = preload(_GRID_CARD_OBJECT_SCENE_FILE)
const _INFO_PANEL_SCENE_FILE = CFConst.PATH_CORE\
		+ "CardViewer/CVInfoPanel.tscn"
const _INFO_PANEL_SCENE = preload(_INFO_PANEL_SCENE_FILE)

export(PackedScene) var grid_card_object_scene := _GRID_CARD_OBJECT_SCENE
export(PackedScene) var info_panel_scene := _INFO_PANEL_SCENE

var selected_cards := []
var alternate_cost_chosen = null
var selection_count : int

#accepted values:
#min: at least x cards
#max: at most x cards
#equal: exactly x cards
#as_much_as_possible: as much as possible (used e.g. for bomb threat)
#as_evenly_as_possible: as evenly as possible (used e.g. for bombshell)
#display: only for information
#all: need to select all cards, typically order matters
var selection_type: String
var selection_different:= false
var is_selection_optional: bool
var is_cancelled := false
var _card_dupe_map := {}
var what_to_count = null
var alternative_ok:= {}
var selection_additional_constraints = null
var my_script
var card_array
var stored_integer
var hide_ok_on_zero = false
var show_cards_with_zero_value: = false
var can_select_cards_with_zero_value: = false

onready var _card_grid = get_node("%GridContainer")
onready var _tween = get_node("%Tween")
onready var cancel_button:Button = get_node("%cancel")
onready var third_button:Button = get_node("%alternate_ok")

var _assign_mode := false
var _assign_max_function := ""
var has_been_centered := false
var focus_grabbed = false
var window_title:= ""
var exclude_subjects:= []

#note: this is not _init !
func init(
		params: Dictionary,
		_script: ScriptObject = null,
		_stored_integer: int = 0):

	stored_integer = _stored_integer #a value that may be passed from previous script executions
	my_script = _script

	if _script:
		selection_count = _script.retrieve_integer_property(SP.KEY_SELECTION_COUNT, stored_integer)
		exclude_subjects = _script.get_excluded_subjects(CFInt.RunType.NORMAL, stored_integer)
	else:
		selection_count = ScriptObject.get_int_value(params.get(SP.KEY_SELECTION_COUNT,0), stored_integer)

	selection_different = params.get("selection_different", false)
	selection_type = params.get(SP.KEY_SELECTION_TYPE, "min")
	is_selection_optional = params.get(SP.KEY_SELECTION_OPTIONAL, false)
	what_to_count = params.get(SP.KEY_SELECTION_WHAT_TO_COUNT, "")
	show_cards_with_zero_value = params.get("selection_show_cards_with_zero_value", false)
	selection_additional_constraints = params.get("selection_additional_constraints", {})
	hide_ok_on_zero = params.get("hide_ok_on_zero", false)	
	alternative_ok = params.get("alternative_ok", {})

	_assign_mode = params.get("selection_assign_mode", false)
	if _assign_mode:
		can_select_cards_with_zero_value = true

	if typeof(what_to_count) == TYPE_STRING:
		
		#TODO technically not possible but these modes allow
		#for cards to start at value zero, and otherwise this crashes
		#the game
		can_select_cards_with_zero_value = !show_cards_with_zero_value
		if what_to_count.begins_with("assign_"):
			_assign_mode = true
			var function_suffix = what_to_count.substr(7)
			_assign_max_function = "get_remaining_" + function_suffix		
			what_to_count = "assign"
		elif what_to_count.begins_with("remove_"):
			_assign_mode = true
			var function_suffix = what_to_count.substr(7)
			_assign_max_function = "get_current_" + function_suffix		
			what_to_count = "assign"		
		
func _ready() -> void:
	# warning-ignore:return_value_discarded
	connect("confirmed", self, "_on_card_selection_confirmed")


func init_default_focus():
	if _card_grid.get_children().size():
		_card_grid.get_children()[0].grab_focus()
	else:
		cfc.default_button_focus(get_node("%buttons"))

func _process(_delta):
	popup_centered()
	var _result = check_ok_button()

var _force_compressed_view = false
func _compute_columns():
	_card_grid.columns = 7
	if cfc.screen_resolution.x > CFConst.LARGE_SCREEN_WIDTH:
		_card_grid.columns = 8
	
	if !card_array:
		return
	
	var counts:= {}
	for card in card_array:
		var parent = card.get_parent()
		var parent_count = counts.get(parent, 0)
		parent_count += 1
		counts[parent] = parent_count
	
	#if we have a big amount of cards, we will try to show them in a compressed way
	var most_kids_per_parent = counts.values().max()
	if cfc.screen_resolution.x < CFConst.LARGE_SCREEN_WIDTH:
		if counts.size() > 2 or\
			((most_kids_per_parent > _card_grid.columns) and counts.size() > 1):
				_force_compressed_view = true
			
	if counts:
		_card_grid.columns =  min (_card_grid.columns, most_kids_per_parent )
#	var _tmp =1

# Populates the selection window with duplicates of the possible cards
# Then displays them in a popup for the player to select them.
func initiate_selection(_card_array: Array) -> void:
#	if OS.has_feature("debug") and not cfc.is_testing:
#		print("DEBUG INFO:SelectionWindow: Initiated Selection")
	
	#only include cards that can actually be used 
	card_array = []
	for card in _card_array:
		if (show_cards_with_zero_value or _assign_mode or get_count([card]) >= 1): #TODO better way for assign mode ?
			card_array.append(card)
	
	_compute_columns()
		

	
	for c in _card_grid.get_children():
		c.queue_free()
		#remove_child(c)
	# We use this to quickly store a copy of a card object to use to get
	# the card sizes for adjusting the size of the popup
	var card_sample: Card
	# for each card that the player needs to select amonst
	# we create a duplicate card inside a Card Grid object
	var current_parent = null
	var current_column = -1
	var previous_card_grid_obj = null
	for card in card_array:
		current_column += 1
		if current_column == _card_grid.columns:
			current_column = 0
		var dupe_selection: Card
		if typeof(card) == TYPE_STRING:
			dupe_selection = cfc.instance_card(card, -20)
		else:
			#add separator for cards from different zones
			if (current_parent and (card.get_parent() != current_parent) and current_column !=0):
				if _force_compressed_view:
					_card_grid.add_child(grid_card_object_scene.instance())
					current_column += 1
				else:
					for _i in range (current_column, _card_grid.columns):
						_card_grid.add_child(grid_card_object_scene.instance())
					current_column = 0
			current_parent = card.get_parent()
			
			dupe_selection = card.get_duplicate()

		card_sample = dupe_selection
		var card_grid_obj = grid_card_object_scene.instance()
		_card_grid.add_child(card_grid_obj)
		# This is necessary setup for the card grid container
		card_grid_obj.preview_popup.focus_info.info_panel_scene = info_panel_scene
		card_grid_obj.preview_popup.focus_info.setup()
		card_grid_obj.setup(dupe_selection)
		_extra_dupe_ready(dupe_selection, card)
		_card_dupe_map[card] = dupe_selection
		# warning-ignore:return_value_discarded
		dupe_selection.set_is_faceup(true,true)
		if !can_select_cards_with_zero_value and (get_count([card]) <= 0):
			dupe_selection.to_grayscale()
		else:
			dupe_selection.to_color()
		dupe_selection.ensure_proper()
		dupe_selection.side_icons.update_state(true)
#		dupe_selection.enable_focus_mode()

		# We connect each card grid's gui input into a call which will handle
		# The selections
		if _assign_mode:
			var max_assign_value = 0
			if _assign_max_function:
				max_assign_value = card.call(_assign_max_function)
			elif typeof(what_to_count) == TYPE_DICTIONARY:
				var func_name = what_to_count.get("func_name")
				var func_params = what_to_count.get("func_params")
				max_assign_value =  card.call(func_name, func_params, my_script)
			
			var spinbox = dupe_selection.get_spinbox()
			spinbox.init_plus_minus_mode(0, 0, max_assign_value)
			spinbox.connect("value_changed", self, "spinbox_value_changed", [dupe_selection, card])
		card_grid_obj.connect("gui_input", self, "on_selection_gui_input", [dupe_selection, card])
		card_grid_obj.focus_mode = Control.FOCUS_ALL
		if previous_card_grid_obj:
			previous_card_grid_obj.focus_neighbour_right = card_grid_obj.get_path()
			card_grid_obj.focus_neighbour_left = previous_card_grid_obj.get_path()
		previous_card_grid_obj = card_grid_obj
	# We don't want to show a popup longer than the cards. So the width is based on the lowest
	# between the grid columns or the amount of cards

	post_initiate_checks()

	var shown_columns = min(_card_grid.columns, card_array.size())
	var card_size = CFConst.CARD_SIZE
	var thumbnail_scale = CFConst.THUMBNAIL_SCALE
	if card_sample as Card:
		card_size = card_sample.canonical_size
		thumbnail_scale = card_sample.thumbnail_scale
	var popup_size_x = (card_size.x * thumbnail_scale * shown_columns * cfc.curr_scale)\
			+ _card_grid.get("custom_constants/vseparation") * shown_columns
			
	#TODO There is a bug where the ok button doesn't show up if the length is lower than 600 px
	popup_size_x = max(popup_size_x, 600)		
	# The height will be automatically adjusted based on the amount of cards
	rect_size = Vector2(popup_size_x,0)

	# Spawning all the duplicates is a bit heavy
	# So we delay showing the tween to avoid having it look choppy
	_tween.remove_all()
	# We do a nice alpha-modulate tween
	_tween.interpolate_property(self,'modulate:a',
			0, 1, 0.5,
			Tween.TRANS_SINE, Tween.EASE_IN)
	_tween.start()
	scripting_bus.emit_signal(
			"selection_window_opened",
			self,
			{"card_selection_options": _card_dupe_map.keys()}
	)
#	if OS.has_feature("debug") and not cfc.is_testing:
#		print("DEBUG INFO:SelectionWindow: Started Card Display with a %s card selection" % [_card_grid.get_child_count()])

func popup_centered():
	if has_been_centered:
		return	
		
	if !$Panel.rect_size:
		return

	var viewport = get_viewport()
	var view_size = viewport.size/cfc.screen_scale
	
	var size = $Panel.rect_size * self.rect_scale
	#we've had cases where this display is bigger than the screen,
	#this is to accomodate for that
	while size.x > view_size.x or size.y > view_size.y:
		self.rect_scale *= .9
		size = $Panel.rect_size * self.rect_scale

	self.rect_position = view_size/(2)	- size/2
	has_been_centered = true

	call_deferred("init_default_focus")	

func add_cancel(text) -> Button:
	if cancel_button.visible:
		return cancel_button
	cancel_button.text = text
	cancel_button.visible = true
	cancel_button.icon = gamepadHandler.get_icon_for_action("ui_cancel")
	# warning-ignore:return_value_discarded
	cancel_button.connect("pressed",self, "_on_cancel_pressed")	
	return cancel_button

func add_third_button(text) -> Button:
	if third_button.visible:
		return third_button
	third_button.text = text
	third_button.visible = true
	# warning-ignore:return_value_discarded
	third_button.connect("pressed",self, "_on_alternate_ok_pressed")	
	return third_button

func get_ok():
	return get_node("%ok")
	
func post_initiate_checks():
		
	# If the selection is optional, we allow the player to cancel out
	# of the popup	
	if is_selection_optional:	
		var _button = add_cancel(tr("Cancel"))

	if alternative_ok:
		for key in alternative_ok:
			if can_pay_alternative_cost():
				var _new_button = add_third_button(key)
				set_window_title()
				return
		
	# If the amount of cards available for the choice are below the requirements
	# We return that the selection was canceled
	if get_count(card_array) < get_selection_count()\
			and selection_type in ["equal", "min"]:
		if show_cards_with_zero_value:
			var _button = add_cancel(tr("Cancel"))
			hide_ok_on_zero = true	
		else:			
			force_cancel()
			return
	# If the selection count is 0 (e.g. reduced with an alterant)
	# And we're looking for max or equal amount of cards, we return cancelled.
	elif get_selection_count() == 0:
		if selection_type in ["equal", "max", "as_much_as_possible", "as_evenly_as_possible"]:
			force_cancel()
			return

	if !card_array.size() and _assign_mode:
			force_cancel()
			return			

	# When we have 0 cards to select from, we consider the selection cancelled
	elif get_count(card_array) == 0 and get_selection_count():
			#if show_cards_with_zero_value is set to true we want to show the selection even if there is nothing to choose from,
			#so that the player can see that they fetched nothing (e.g. Jessica Drew's Apartment, Hawkeye's Quiver)
			if (!show_cards_with_zero_value) and (!_assign_mode):
				force_cancel()
				return
			if show_cards_with_zero_value:
				var _button = add_cancel("Cancel")
				hide_ok_on_zero = true
		
	if !(check_additional_constraints(card_array)):
		force_cancel()
		return

	# If the amount of cards available for the choice are exactly the requirements
	# And we're looking for equal or minimum amount
	# We immediately return what is there.
	if get_count(card_array) == get_selection_count()\
			and selection_type in ["equal", "min"]:
		if !show_cards_with_zero_value:
			var primed = false
			for card in card_array:
				if _has_special_payment(card):
					primed = true
				var ret = _add_card_to_selection(card)	
				if ret is GDScriptFunctionState && ret.is_valid(): # Still working.
					ret = yield(ret, "completed")
			#a special payment counts what it can generate at most until it
			#is primed (SP//dr Suit: all the ready Interface upgrades); the
			#player may then pick less (one Interface for a 2 cost card).
			#Counted again: short, the window stays open with the cards
			#selected, the player picks more or cancels
			if !primed or _primed_selection_covers_cost():
				emit_signal("confirmed")
				return
			for card in selected_cards:
				if _card_dupe_map.has(card):
					var dupe = _card_dupe_map[card]
					dupe.highlight.set_highlight(true)
					dupe.get_parent().set_selected(true)
	
	set_window_title()

func set_window_title():
	match selection_type:
		"min":
			window_title = tr("LBL_SELECT_AT_LEAST").format({"n": selection_count})
		"max":
			window_title = tr("LBL_SELECT_AT_MOST").format({"n": selection_count})
		"equal":
			window_title = tr("LBL_SELECT_EXACTLY").format({"n": selection_count})
		"as_much_as_possible":
			if _assign_mode:
				window_title = tr("LBL_ASSIGN_POINTS").format({"n": selection_count})
			else:
				window_title = tr("LBL_SELECT_AS_MANY").format({"n": selection_count})
		"as_evenly_as_possible":
			if _assign_mode:
				window_title = tr("LBL_ASSIGN_POINTS").format({"n": selection_count})
			else:
				window_title = tr("LBL_SELECT_AS_EVENLY").format({"n": selection_count})

		"display":
			window_title = tr("LBL_PRESS_OK_TO_CONTINUE")
		"all":
			window_title = tr("LBL_SELECT_ALL_ORDER")			
	
	if (my_script):
		window_title = cfc.enrich_window_title(self, my_script, window_title)

	get_node("%Title").text = window_title	


func additional_constraints_to_text():
	if (!selection_additional_constraints):
		return ""
	
	var result = ""
	var separator = ""
	#this is kind of hardcoded to only work with "pay as resources" for now,
	#might need to evolve
	var constraints = selection_additional_constraints.get("func_params", {})
	for key in constraints:
		result += separator + str(constraints[key]) + " " + key
		separator = ", "
	return result
	
#example of constraints
#{
#	"func_name": "can_pay_as_resource",
#	"using": "all_selection",
#	"param": cost 
#}
func check_additional_constraints(_cards:Array = selected_cards) -> bool:
	if (!selection_additional_constraints):
		return true	
	
	var send_for_comparison:= []
	match selection_additional_constraints.get("using", "all_selection"):
		"all_selection":
			send_for_comparison = _cards
		_:
			#error, we skip
			return true
	
	var result = cfc.ov_utils.call(selection_additional_constraints["func_name"],selection_additional_constraints["func_params"], send_for_comparison, my_script )
	return result
	
func check_ok_button() -> bool:
	var current_count = get_count(selected_cards)
	# We disable the OK button, if the amount of cards to be
	# chosen do not match our expectations
	
	#if current count is zero, we disable it all the time, to make it
	# clear that nothing has been selected
	#clicking on cancel should have the same effect
	if current_count == 0 and hide_ok_on_zero:
		get_ok().disabled = true
	else:
		match selection_type:
			"min":
				if current_count < get_selection_count(selected_cards):
					get_ok().disabled = true
				else:
					get_ok().disabled = false
			"equal":
				if current_count != get_selection_count(selected_cards):
					get_ok().disabled = true
				else:
					get_ok().disabled = false
			"max":
				if current_count > get_selection_count(selected_cards):
					get_ok().disabled = true
				else:
					get_ok().disabled = false
			"as_much_as_possible":
				if (current_count < get_selection_count(selected_cards) and can_still_select_more()):
					get_ok().disabled = true
				else:
					get_ok().disabled = false
			"as_evenly_as_possible":
				if (current_count < get_selection_count(selected_cards) and can_still_select_more()):
					get_ok().disabled = true
				else:
					get_ok().disabled = false					
			"all":
				if current_count < card_array.size():
					get_ok().disabled = true
				else:
					get_ok().disabled = false				
	
	if (!get_ok().disabled):
		if selection_different:
			var existing = {}
			for card in selected_cards:
				if existing.has(card.canonical_name):
					get_ok().disabled = true
					return false
				existing[card.canonical_name] = true
		if !check_additional_constraints():
			 get_ok().disabled = true
	
	return !(get_ok().disabled)

#function when asked to select "as much as possible"
#to check if we can still select more cards/points based on the constraints
func can_still_select_more() -> bool :
	if !(selection_type in ["as_much_as_possible", "as_evenly_as_possible"]):
		#basically not implemented in other cases
		return true
	
	if _assign_mode:	
		#no window (a cost check, dry_run): its "as much as possible" already
		#assigned all it could
		if !_card_dupe_map:
			return false
		var current_count = get_count(card_array)
		if current_count >= get_selection_count():
			return false
		
		for card in card_array:
			var spinbox = _card_dupe_map[card].get_spinbox()
			var remaining = spinbox.max_value
			var currently_assigned = spinbox.value
			if remaining > currently_assigned:
				return true
	else:
		var _card_array = []
		for card in card_array:
			if !card in exclude_subjects:
				_card_array.append(card)
		if selected_cards.size() < _card_array.size():
			return true
			
	return false			

var _cache_count_per_card = {}
var _selection_modifier_per_card = {}
func get_selection_count(selected_card_array: Array = []):
	if !selected_card_array and is_instance_valid(self.card_array):
		selected_card_array = self.card_array
		
	var result = selection_count
	for card in selected_card_array:
		result -= _selection_modifier_per_card.get(card, 0)
	
	if result < 0:
		result = 0
	return result


func get_count(the_card_array: Array) -> int:
	var _card_array = []
	for card in the_card_array:
		if !card in exclude_subjects:
			_card_array.append(card)

	if _assign_mode:
		#no window (a cost check, dry_run): each entry of the array is one
		#point assigned (dry_run adds a card once per point)
		if !_card_dupe_map:
			return _card_array.size()
		var total = 0
		for card in card_array: #for "assign" we actually ignore the passed array and use our currently displayed one
			var spinbox = _card_dupe_map[card].get_spinbox()
			total = total + spinbox.value
		return total	
		
	if typeof(what_to_count) == TYPE_STRING:
		match what_to_count:		
			"":
				return _card_array.size()
			_:
				var total = 0
				var func_name = what_to_count
				for card in _card_array:
					if card and is_instance_valid(card):
						if !_cache_count_per_card.has(card):
							var tmp_result =  card.call(func_name, my_script)
							#as a convention, negative numbers in this case are a cost reduction
							if tmp_result >= 0:
								_cache_count_per_card[card] = tmp_result
							else:
								_cache_count_per_card[card] = 0
								_selection_modifier_per_card[card] = tmp_result
						total = total + _cache_count_per_card[card]
				return total
	elif typeof(what_to_count) == TYPE_DICTIONARY and what_to_count.has("func_name"):
		var params = what_to_count.get("func_params", {})
		var total = 0
		var func_name = what_to_count.get("func_name")
		for card in _card_array:
			if card and is_instance_valid(card):
				if !_cache_count_per_card.has(card):
					var number = cfc.ov_utils.func_name_run(card, func_name, params, my_script)
					#this allows using even string or bool returns as counters
					if typeof(number) != TYPE_INT:
						number = 1 if number else 0
					_cache_count_per_card[card] = number
				total = total + _cache_count_per_card[card]
		return total
	
	return 0		

var _can_pay_alternative_cost_cache = {}
func can_pay_alternative_cost():
	if !alternative_ok:
		return false
	if _can_pay_alternative_cost_cache:
		return _can_pay_alternative_cost_cache["result"]
	
	var state_scripts = []
	for key in alternative_ok:
		state_scripts = alternative_ok[key]
	
	var trigger_card = my_script.owner
	
	var sceng = cfc.scripting_engine.new(
		state_scripts,
			trigger_card,
			trigger_card,
			{})	
			
	trigger_card.common_pre_run(sceng)
		
	var func_return = sceng.execute(CFInt.RunType.BACKGROUND_COST_CHECK)
	while func_return is GDScriptFunctionState && func_return.is_valid():
		func_return = func_return.resume()	
		
	_can_pay_alternative_cost_cache["result"] =  sceng.can_all_costs_be_paid		
	
	return _can_pay_alternative_cost_cache["result"]

func get_chosen_alternate_cost():
	for key in alternative_ok:
		return alternative_ok[key]
	return []
	
#Returns arbitrary (valid) targets for the purpose of cost check
func dry_run(_card_array: Array) -> void:	
			
	if (selection_type in ["display"]): #or is_selection_optional
		force_cancel()
		return
	
	#if there is an alternative cost, need to check it too
	if can_pay_alternative_cost():
		alternate_cost_chosen = get_chosen_alternate_cost()
		emit_signal("confirmed")
		return
		
	# If the amount of cards available for the choice are below the requirements
	# We return that the selection was canceled
	if get_count(_card_array) < get_selection_count()\
			and selection_type in ["equal", "min"]:
		force_cancel()
		return
	# If the selection count is 0 (e.g. reduced with an alterant)
	# And we're looking for max or equal amount of cards, we return cancelled.
	if get_selection_count() == 0\
			and selection_type in ["equal", "max"]:
		force_cancel()
		return
	# If the amount of cards available for the choice are exactly the requirements
	# And we're looking for equal or minimum amount
	# We immediately select
	if get_count(_card_array) == get_selection_count()\
			and selection_type in ["equal", "min"]:
		selected_cards = _card_array
		
	if selection_type == "all":
		selected_cards = _card_array

	# When we have 0 cards to select from, we consider the selection cancelled
	if get_count(_card_array) == 0\
			and !_assign_mode and get_selection_count() >0:
		force_cancel()
		return
	
	if (!selected_cards):	
		#generic case	
		match selection_type:
			"min":
				var total = 0
				var i = 0
				while total < get_selection_count(selected_cards) and i < _card_array.size():
					selected_cards.append(_card_array[i])
					total = get_count(selected_cards)
					i += 1
			"max":
				selected_cards = _card_array.slice(0, 1)
			"equal":
				var total = 0
				var i = 0
				while total < get_selection_count(selected_cards) and i < _card_array.size():
					selected_cards.append(_card_array[i])
					total = get_count(selected_cards)
					i += 1			
					#TODO we might have an error here where we don't get the exact number if we add 2 or more in one step
			"as_much_as_possible":
				if _assign_mode:
					var remaining = get_selection_count()
					for card in _card_array:
						var can_assign = 0
						if _assign_max_function:
							can_assign = card.call(_assign_max_function)
						elif typeof(what_to_count) == TYPE_DICTIONARY:
							var func_name = what_to_count.get("func_name")
							var func_params = what_to_count.get("func_params")
							can_assign = card.call(func_name, func_params, my_script)
						
						if can_assign > remaining:
							can_assign = remaining
						remaining -= can_assign
						for _i in range (can_assign):
							selected_cards.append(card)
						if remaining <= 0:
							break	
				else:
					var total = 0
					var i = 0
					while total < get_selection_count() and i < _card_array.size():
						selected_cards.append(_card_array[i])
						total = get_count(selected_cards)
						i += 1	
			"as_evenly_as_possible":
				if _assign_mode:
					var remaining = get_selection_count()
					for card in _card_array:
						var can_assign = card.call(_assign_max_function)
						if can_assign > remaining:
							can_assign = remaining
						remaining -= can_assign
						for _i in range (can_assign):
							selected_cards.append(card)
						if remaining <= 0:
							break	
				else:
					var total = 0
					var i = 0
					while total < get_selection_count() and i < _card_array.size():
						selected_cards.append(_card_array[i])
						total = get_count(selected_cards)
						i += 1							
	
	#we tried our best, we might still be failing
	if (!check_ok_button()):
		#we're not meeting some constraint, try to change the selection
		#todo need to do something much more clever here
		match selection_type:
			"min":
				selected_cards = _card_array
			_:
				#todo
				pass

		if (!check_ok_button()):
			force_cancel()
			return
	emit_signal("confirmed")
	return

# Overridable function for games to extend processing of dupe card
# after adding it to the scene
func _extra_dupe_ready(_dupe_selection: Card, _card: Card) -> void:
	pass

# integer up_down manipulation buttons
func spinbox_value_changed( new_value,  dupe_selection: Card, origin_card) -> void:
	var current_total = get_count(card_array)
	#we added too much, this is a problem in general. set the value again and let it call us back
	if current_total > get_selection_count() and selection_type in ["max", "equal", "as_much_as_possible", "as_evenly_as_possible"]:
		var diff = current_total - get_selection_count()
		var spinbox = dupe_selection.get_spinbox()
		spinbox.value -= diff
		return
	
	var count = selected_cards.count(origin_card)
	var to_add = new_value - count
	
	if to_add > 0:
		for _i in range(to_add):
			var ret = _add_card_to_selection(origin_card)
			if ret is GDScriptFunctionState && ret.is_valid(): # Still working.
				ret = yield(ret, "completed")			
	else:
		for _i in range (-to_add):
			selected_cards.erase(origin_card)
		
	
	pass
	
func card_clicked(dupe_selection: Card, origin_card) -> void:
	#clear cache
	_cache_count_per_card.erase(dupe_selection)
	_cache_count_per_card.erase(origin_card)
	
	if !can_select_cards_with_zero_value:
		if get_count([origin_card]) <= 0:
			return
	if selection_type in ["as_much_as_possible", "as_evenly_as_possible"] and _assign_mode:
		var current_total = get_count(card_array)
		var spinbox = dupe_selection.get_spinbox()
		if current_total >= get_selection_count():
			#we're already at max, go back to zero
			spinbox.set_value(0)
		else:
			spinbox.set_value(spinbox.get_value() + 1)
		return
		
	# Each time a card is clicked, it's selected/unselected
	var grid_card_obj = dupe_selection.get_parent()
	
	if origin_card in selected_cards:
		if typeof(what_to_count) == TYPE_STRING:
			var additional_method = what_to_count + "_special"
			if origin_card.has_method(additional_method):
				origin_card.call(additional_method, "cancel", my_script)		
		selected_cards.erase(origin_card)
		dupe_selection.highlight.set_highlight(false)
		grid_card_obj.set_selected(false)
	else:
		#a card a selected card's special payment already uses (Support
		#Staff exhausted by Organizational Support) can't pay a second time
		if origin_card in _get_reserved_by_selection():
			return
		var ret = _add_card_to_selection(origin_card)
		if ret is GDScriptFunctionState && ret.is_valid(): # Still working.
			ret = yield(ret, "completed")
			
		dupe_selection.highlight.set_highlight(true)
		grid_card_obj.set_selected(true)
	# We want to avoid the player being able to select more cards than
	# the max, even if the OK button is disabled
	# So whenever they exceed the max, we unselect the first card in the array.
	#TODO should use get_count
	if selection_type in ["equal", "max", "as_much_as_possible", "as_evenly_as_possible"]  and selected_cards.size() > get_selection_count():
		var dupe = _card_dupe_map[selected_cards[0]]
		dupe.highlight.set_highlight(false)
		dupe.get_parent().set_selected(false)
		selected_cards.remove(0)	

#a card whose payment value is decided when it is selected (primed)
func _has_special_payment(card) -> bool:
	return typeof(what_to_count) == TYPE_STRING and what_to_count \
			and is_instance_valid(card) and card.has_method(what_to_count + "_special")

#the selection, counted again once its special payments are primed
func _primed_selection_covers_cost() -> bool:
	for card in selected_cards:
		if _has_special_payment(card):
			_cache_count_per_card.erase(card)
			_selection_modifier_per_card.erase(card)
	return get_count(selected_cards) >= get_selection_count(selected_cards)

#the cards the special payments of the selected cards use up
func _get_reserved_by_selection() -> Array:
	var result = []
	for card in selected_cards:
		if is_instance_valid(card) and card.has_method("get_payment_reserved_subjects"):
			result += card.get_payment_reserved_subjects()
	return result

func _add_card_to_selection(origin_card):
	if typeof(what_to_count) == TYPE_STRING:
		var additional_method = what_to_count + "_special"
		if origin_card.has_method(additional_method):
			#the cards already selected, and those their own special payments
			#use, can't be used by this card's special payment too
			var excluded = selected_cards + _get_reserved_by_selection()
			var ret = origin_card.call(additional_method, "prime", my_script, {"excluded_subjects": excluded})
			if ret is GDScriptFunctionState && ret.is_valid(): # Still working.
				self.visible = false
				ret = yield(ret, "completed")
				self.visible = true	
				
	selected_cards.append(origin_card)

# The player can select the cards using a simple left-click.
func on_selection_gui_input(event: InputEvent, dupe_selection: Card, origin_card) -> void:
	if selection_type == 'display':
		return
		
	if event is InputEventMouseButton\
			and event.is_pressed()\
			and event.get_button_index() == 1:		
		card_clicked(dupe_selection, origin_card)
	elif event is InputEvent:
		if event.is_action_pressed("ui_accept"):	
			card_clicked(dupe_selection, origin_card)

#used mostly for testing
func select_cards_by_name(names :Array = []) -> Dictionary:
	var all_choices = _card_dupe_map.keys()
	var ok_closed = false
	for name_or_id in names:
		for card in all_choices:
			if (card.canonical_name.to_lower() == name_or_id.to_lower()) \
					or (card.get_property("_code", "").to_lower() == name_or_id.to_lower()):
				var dupe_card = _card_dupe_map[card]
				if _assign_mode:
					var spinbox = dupe_card.get_spinbox()
					spinbox.value +=1
				else:
					card_clicked(dupe_card, card)
					
	if check_ok_button() and selected_cards:
		ok_closed = true	
		emit_signal("confirmed")			
	return({
		"window_closed": ok_closed,
		"selected_cards": selected_cards
	}
	)


#every card of the window selected (TestSuite: select "all")
func select_all_cards() -> Dictionary:
	for card in _card_dupe_map.keys():
		if !card in selected_cards:
			card_clicked(_card_dupe_map[card], card)
	var ok_closed = false
	if check_ok_button() and selected_cards:
		ok_closed = true	
		emit_signal("confirmed")			
	return({
		"window_closed": ok_closed,
		"selected_cards": selected_cards
	})

func get_script_owner():
	if !my_script:
		return null
	return my_script.owner

func get_all_card_options() -> Array:
	return(_card_dupe_map.keys())

func force_cancel():
	_trigger_cancel()

func attempt_cancel() -> bool:
	if !cancel_button.visible or cancel_button.disabled:
		return false
	force_cancel()
	return true

func attempt_ok() -> bool:
	if !check_ok_button():
		return false
	emit_signal("confirmed")
	return true

# Cancels out of the selection window
func _on_cancel_pressed() -> void:
	GameRecorder.add_entry(GameRecorder.ACTIONS.SELECT, "cancel", "cancel " + window_title)
	_trigger_cancel()
	
# Cancels out of the selection window
func _trigger_cancel() -> void:	
	selected_cards.clear()
	is_cancelled = true
	# The signal is the same, but the calling method, should be checking the
	# is_cancelled bool.
	# This is to be able to yield to only one specific signal.
	#_on_card_selection_confirmed()
	scripting_bus.emit_signal(
			"selection_window_canceled",
			self,
			{"selected_cards": selected_cards}
	)	
	emit_signal("confirmed")

func _on_card_selection_confirmed() -> void:
	#TODO 2025-03-01 Bug here, when hitting cancel, this doesn't send the card_selected signal, blocking execution
	# Arguably, it is ok to still send the signal, with an array of 0. 
	#if is_cancelled:
	#	return
	scripting_bus.emit_signal(
			"card_selected",
			self,
			{"selected_cards": selected_cards, "alternate_cost_chosen": alternate_cost_chosen}
	)

func _on_ok_pressed() -> void:
	
	var selected_ids = []
	var selected_str = ""
	var separator = ""
	for card in selected_cards:
		selected_str += separator + card.get_property("shortname", "")
		separator = ","
		selected_ids.append(card.canonical_id)
	GameRecorder.add_entry(GameRecorder.ACTIONS.SELECT, selected_ids, "selected " + selected_str + " for " + window_title )
	
	emit_signal("confirmed")

func _on_alternate_ok_pressed() -> void:
	selected_cards = []
	alternate_cost_chosen = get_chosen_alternate_cost()
	emit_signal("confirmed")

func _input(event):	
	if gamepadHandler.is_ui_cancel_pressed(event):
		get_tree().is_input_handled()
		_on_cancel_pressed()
		return
