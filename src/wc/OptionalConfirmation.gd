# This scene creates a popup confirmation dialogue
# Which confirms with the player to execute a card script.
extends Container

signal selected

var is_accepted := false
var is_master := true
var dialog_text
var has_been_centered = false
var _msg_id = ""

enum MODES {
	OPTIONAL_CONFIRMATION,
	MESSAGE
}

func get_checkbox():
	return get_node("%CheckBox")

func get_msgbox():
	return get_node("%RichMessage")

func get_cancel():
	return get_node("%NoButton")

func get_ok():
	return get_node("%YesButton")

func _ready() -> void:
	var no_button = get_cancel()
	var yes_button = get_ok()
	no_button.text = "No"
	
	# warning-ignore:return_value_discarded
	no_button.connect("pressed", self, "_on_OptionalConfirmation_cancelled")
	no_button.icon = gamepadHandler.get_icon_for_action("ui_cancel")	
	# warning-ignore:return_value_discarded	
	yes_button.connect("pressed", self, "_on_OptionalConfirmation_confirmed")	

	for button in[no_button, yes_button]:
		button.connect("mouse_entered", self, "_mouse_entered", [button])

	#the panel grows after the first frame: a RichTextLabel with
	#fit_content_height gets its height once its text is laid out (a long
	#message: the scenario descriptions). The window is centered again and
	#the highlights follow it
	$Panel.connect("resized", self, "_layout")

func prep(card_name: String, task_name: String, _is_master:bool = true) -> void:
		dialog_text =  card_name + ": Do you want to activate " + task_name + "?"
		get_node("%Title").text = dialog_text

		set_mode(MODES.OPTIONAL_CONFIRMATION)

		
		#cfc.NMAP.board.add_child(self) #TODO shouldn't that be removed from the board eventually ?
		cfc.NMAP.board.add_child_to_top_layer(self)		
		is_master = _is_master
		if (!is_master):
			get_ok().disabled = true
			get_cancel().disabled = true
		
		# We spawn the dialogue at the middle of the screen.
		#popup_centered()
		#self.set_as_toplevel(true)


		scripting_bus.emit_signal(
			"optional_window_opened",
			self,
			{"card_name": card_name, "is_master": is_master}
		)		

func set_mode(mode):
	var msgbox = get_msgbox()	
	match mode:
		MODES.OPTIONAL_CONFIRMATION:
			msgbox.visible = false
			get_checkbox().visible = false
			get_ok().text = "Yes"
		MODES.MESSAGE:
			$Panel.rect_min_size.x = 850
			msgbox.visible = true			
			get_cancel().visible = false
			get_ok().text = "  OK  "
			get_checkbox().visible = (_msg_id != "")				

func simple_message(title, message, msg_id = ""):
	_local_only = true
	_msg_id = msg_id
	get_node("%Title").text = title	
	set_mode(MODES.MESSAGE)
	if message.length() > 1100:
		get_ok().text = "I ain't reading all that. I'm happy for U tho"
	var msgbox = get_msgbox()	
	msgbox.bbcode_text = message
	cfc.NMAP.board.add_child_to_top_layer(self)		

func _process(_delta):
	popup_centered()

func popup_centered():
	if has_been_centered:
		return	
	
	if !$Panel.rect_size:
		return

	_layout()
	has_been_centered = true

	call_deferred("init_default_focus")	

#centered on the screen, the highlights the size of the panel. Again each
#time the panel's size changes (see _ready)
func _layout():
	var container = $Panel
	if !container.rect_size or !is_inside_tree():
		return

	var size = container.rect_size * self.rect_scale
	var view_size =  get_viewport().size/cfc.screen_scale
	self.rect_position = view_size/2	- size/2
	
	# One again we need two different Panels due to 
	# https://github.com/godotengine/godot/issues/32030
	$HorizontalHighlights.rect_size = container.rect_size
	$HorizontalHighlights.rect_position = Vector2(0,0)
	$VerticalHighlights.rect_size = container.rect_size
	$VerticalHighlights.rect_position = Vector2(0,0)	


#an optional confirmation is answered by its player for everyone (each
#client has the same window). A message (simple_message) is only on this
#client: answered here, nothing to send (sent, it reached no window on the
#others: "Node not found: .../OptionalConfirmation")
var _local_only := false

func _on_OptionalConfirmation_confirmed() -> void:
	if _local_only:
		confirmed()
		return
	cfc._rpc(self,"confirmed")


func _on_OptionalConfirmation_cancelled() -> void:
	if _local_only:
		cancelled()
		return
	cfc._rpc(self,"cancelled")		

remotesync func confirmed() -> void:
	is_accepted = true
	if _msg_id and get_checkbox().pressed:
		cfc.set_setting('dont_show_msg/' + _msg_id, true)
	GameRecorder.add_entry(GameRecorder.ACTIONS.CHOOSE, "yes", dialog_text)
	emit_signal("selected")
	scripting_bus.emit_signal(
		"optional_window_closed",
		self,
		{"is_accepted": is_accepted}
	)
	
remotesync func cancelled() -> void:
	is_accepted = false
	GameRecorder.add_entry(GameRecorder.ACTIONS.CHOOSE, "no" , dialog_text)	
	emit_signal("selected")
	scripting_bus.emit_signal(
		"optional_window_closed",
		self,
		{"is_accepted": is_accepted}
	)					

func _mouse_entered(button):
	button.grab_focus()

func force_select_by_title(keyword: String):
	#one answer: both were sent, the second one to a window already freed
	if keyword in ["yes", "ok", "confirm"]:
		_on_OptionalConfirmation_confirmed()
		return
	_on_OptionalConfirmation_cancelled()

func init_default_focus():
	cfc.default_button_focus($Panel)

func _input(event):	
	if gamepadHandler.is_ui_cancel_pressed(event):
		get_tree().is_input_handled()
		_on_OptionalConfirmation_cancelled()
		return
