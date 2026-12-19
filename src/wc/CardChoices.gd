# Pops up a menu for the player to choose on of the card
# options
extends Container


signal id_pressed(id)

var id_selected := 0
var selected_key: String
var rules: Dictionary = {}
onready var menu = get_node("%MenuItems")
onready var title_label = get_node("%Title")
var items:= []
var text_to_id:= {}
var id_to_button:= {}
var title = "test title"
var has_been_centered = false

var SCALE = 1.2
# Called from Card.execute_scripts() when a card has multiple options.
#
# It prepares the menu items based on the dictionary keys and bring the
# popup to the front.
func prep(title_reference: String, script_with_choices: Dictionary, _rules:Dictionary = {}) -> void:
		var my_title = tr("Please choose option for {title}")
		my_title = my_title.replace("{title}", title_reference)
		set_title(my_title)


		# The dictionary passed is a card script which contains
		# an extra dictionary before the task definitions
		# When that happens, it specifies multiple choice
		# and the dictionary keys, are the choices in human-readable text.
		for key in script_with_choices.keys():
			add_item(key)

		rules = _rules
		var forced = rules.get("forced", false)
		if !forced and !gamepadHandler.is_mouse_input():
			add_item("cancel")	
			
		cfc.NMAP.board.add_child_to_top_layer(self)


		# We spawn the dialogue at the middle of the screen.

func _ready():
	mouse_filter = Control.MOUSE_FILTER_STOP
	if items:
		for child in menu.get_children():
			menu.remove_child(child)
			child.queue_free()
	title_label.text = title
	var i = 0
	for item in items:
		i+=1		
		var button:Button = Button.new()
		# warning-ignore:return_value_discarded
		button.connect("pressed", self, "_button_pressed", [button])
		# warning-ignore:return_value_discarded
		button.connect("mouse_entered", self, "_mouse_entered", [button])
		button.text = item.display_text	
		text_to_id[item.display_text.to_lower()] = i
		id_to_button[i] = button
		if item.code == "cancel":
			button.icon = gamepadHandler.get_icon_for_action("ui_cancel")
			text_to_id[item.display_text.to_lower()] = 0	
				
		menu.add_child(button)
		
	cfc.default_button_focus(menu)
	self.rect_scale = Vector2(SCALE, SCALE)

func _process(_delta:float):
	popup_centered()	
	$HorizontalHighlights.rect_size = $Panel.rect_size
	#$HorizontalHighlights.rect_position = rect_position
	$VerticalHighlights.rect_size = $Panel.rect_size
	#$VerticalHighlights.rect_position = rect_position

	
func _mouse_entered(button):
	button.grab_focus()
	
	
func _button_pressed(button):
	var text = button.text
	select_by_title(text)
	get_tree().root.set_input_as_handled()
	
func set_title(text):
	title = text

func add_item(text):
	items.append(
		{
			"code": text,
			"display_text": tr(text)
		}
	)

func popup_centered():
	if has_been_centered:
		return	
		
	if !$Panel.rect_size:
		return

	var size = $Panel.rect_size * self.rect_scale
	var view_size =  get_viewport().size/cfc.screen_scale
	self.rect_position = view_size/2	- size/2
	has_been_centered = true
		
func force_select_by_title(keyword: String):
	select_by_title(keyword)

func select_by_title(keyword):
	
	var lc_keyword = keyword.to_lower()
	var id = text_to_id.get(lc_keyword, -1)
	
	#if didn't find exact, try "contains"
	if id == -1 and (lc_keyword != "cancel"): 
		for key in text_to_id:
			if lc_keyword in key:
				id = text_to_id[key]
				break
	
	GameRecorder.add_entry(GameRecorder.ACTIONS.CHOOSE, keyword)

	var forced = rules.get("forced", false)	
	var is_valid_entry = false
	if id >= 0:
		is_valid_entry = true
	else:
		#if not a forced menu, cancel on invalid entry
		if !forced:
			id = 0
			is_valid_entry = true
		
	if keyword == "cancel":
		is_valid_entry = true
		id = 0
	
	id_selected = id
	
	if id_selected > 0:
		var button  = id_to_button.get(id_selected, null)
		#this handles the case where TestSuite clicked on a disabled button
		if button and button.disabled:
			var _error = 1
			return
		selected_key = items[id_selected-1].code
	
	if is_valid_entry:
		emit_signal("id_pressed", id_selected)

func cancel_input():
	select_by_title("cancel")
	
#handling input outside of the window for cancel

func force_cancel():
	cancel_input()

#Logic to force close the menu when clicking outside of it
#Most of the code here is to *prevent* from closing it when it is not allowed
func _input(event):
	#get_viewport().set_input_as_handled()  # Prevents further propagation
	var forced = rules.get("forced", false)
	if forced:
		return
	
	if gamepadHandler.is_ui_cancel_pressed(event):
		cancel_input()
		return
	
	if !self.visible:
		return
		
	if not event is InputEventMouseButton: return
	if not event.pressed: return
	
	for ui_element in [$Panel, cfc.NMAP.board.get_node("%ViewBoard")]:	
		var control_rect = ui_element.get_rect()
		control_rect.position = ui_element.get_global_position()
		control_rect.size *= SCALE
		var local_rect = control_rect
		var xy = cfc.NMAP.board.mouse_pointer.determine_global_mouse_pos()
		if local_rect.has_point(xy): 
			return
	cancel_input()
