# warning-ignore-all:RETURN_VALUE_DISCARDED
class_name StackEventDisplay
extends Node2D


# Declare member variables here. Examples:
# var a = 2
# var b = "text"

#singals defined in scriptingbus
#signal stack_event_display_finished(details) 

const _TARGETING_SCENE_FILE = CFConst.PATH_CORE + "Card/TargetingArrow.tscn"
const _TARGETING_SCENE = preload(_TARGETING_SCENE_FILE)
const SCALE = 1.7

enum ANIMATION_STATUS {
	NONE,
	STARTING,
	RUNNING,
	STOPPING,
	STOPPED,
}

var stack_event: StackObject = null
var owner_card
var subjects:= []
var status = ANIMATION_STATUS.NONE
var initialized = false
var text_loaded = ""
var arrows_initialized = false
var arrows := []
var rect_size = Vector2(200, 200)
var rect_position = Vector2(0, 0)
var target_position = Vector2(0,0)
var trigger = ""
var is_collapsed = false

const last_shown_message := {
	"msg": "",
	"owner": null
}

#if set to true, when the stack event goes off the stack, this will close this message
#if set to false, you need another way to call terminate()
var terminate_on_event_completion = true
#if set to false, will show text from event in priorirty
var prioritize_text_from_owner_card = false

onready var card_texture:TextureRect = get_node("%Card")
onready var control:Control= get_node("%Control")
onready var display_text:RichTextLabel = get_node("%DisplayText")
onready var shadow:ColorRect = get_node("%Shadow")
onready var tween:Tween = get_node("Tween")
onready var ok_checkbox:CheckBox = get_node("%OKCheckBox")
onready var ok_button = get_node("%OKButton")
var show_ok = false
var ok_button_initialized = false

#an "Interrupt!" display: placed where it doesn't cover the cards that can
#interrupt (see pick_target_position). The position the Announcer gives
#(set_target_position) is the default, and the fallback
var avoid_interrupting_cards = false
var default_target_position = Vector2(0, 0)
#size of the display before its text is laid out (StackEventDisplay.tscn:
#the Control and its content), in reference pixels, before SCALE
const ESTIMATED_SIZE = Vector2(250, 260)
#where to look for a free position, relative to the default, in reference
#pixels: the default, then higher, then more and more to the left (and
#higher). Never lower: the bottom right of the screen has the HeroPhase
#buttons
const CANDIDATE_OFFSETS = [
	Vector2(0, 0),
	Vector2(0, -130),
	Vector2(-150, 0),
	Vector2(-150, -130),
	Vector2(-300, 0),
	Vector2(-300, -130),
	Vector2(-450, 0),
	Vector2(-450, -130),
	Vector2(-600, 0),
	Vector2(-600, -130),
	Vector2(-750, 0),
	Vector2(-750, -130),
	Vector2(-900, 0),
	Vector2(-900, -130),
]
#an interrupting card covered up to this share of its area is still usable:
#the position doesn't count as covering it
const MAX_COVERED_SHARE = 0.2


func _init():
	self.visible = false
# Called when the node enters the scene tree for the first time.
func _ready():
	#the board cards under this display can't take the mouse hover
	#(MousePointer collides with every card, whatever is drawn above it)
	control.add_to_group(MousePointer.MOUSE_BLOCKERS_GROUP)
	#and stays after the board cards in the tree, for clicks (see
	#CFConst.BOARD_OVERLAYS_GROUP)
	add_to_group(CFConst.BOARD_OVERLAYS_GROUP)
	load_text()
	if show_ok and !text_loaded:
		force_close()
		return

	scripting_bus.connect("stack_event_deleted", self, "_stack_event_deleted")	
	gameData.theStack.connect("script_executed_from_stack", self, "_script_executed_from_stack")

	if status == ANIMATION_STATUS.NONE:
		self.visible = true
		start_animation()
		
	resize()	
	pass # Replace with function body.


#there is an issue where the theme of this control
#isn't the same between godot 3.6 (default theme) and godot 3.5 (darktheme)
#possibly this ? https://github.com/godotengine/godot/pull/61588
#this leads to size issues on 3.5 at runtime
func handle_size_bug():
	if tween.is_active():
		return
	var bottom_right = control.rect_size * control.rect_scale + control.rect_position
	var view_size = get_viewport().size / cfc.screen_scale
	if bottom_right.y >  view_size.y:
		display_text.rect_min_size = Vector2(display_text.rect_min_size.x + 10,0)
		display_text.rect_size = Vector2(display_text.rect_min_size.x, display_text.rect_min_size.y)

	control.rect_min_size = Vector2(control.rect_min_size.x, 0)
	control.rect_size = control.rect_min_size
	if bottom_right.x >  view_size.x:
		if get_node("%Button").text !="<":
			control.rect_position.x -= 100	
			set_target_position(control.rect_position)	

# Called every frame. 'delta' is the elapsed time since the previous frame.
func _process(_delta):
	if control:
		handle_size_bug()
		if shadow:
			shadow.rect_min_size = control.rect_min_size
			shadow.rect_size = control.rect_size
			shadow.rect_position = control.rect_position + (Vector2(10, 10) * SCALE)

		rect_size = control.rect_size
		rect_position = control.rect_position
	init_display()
	show_arrows()

	_display_ok_button()

	for arrow in arrows:
		arrow.owner_object = control
		arrow.set_global_position(control.get_global_position())
		arrow._draw_targeting_arrow()
	
	match status:
		ANIMATION_STATUS.STOPPED:		
			self.visible = false
		ANIMATION_STATUS.STARTING:
			status = ANIMATION_STATUS.RUNNING
		ANIMATION_STATUS.STOPPING:
			force_close()
	pass

func force_close():
	status = ANIMATION_STATUS.STOPPED
	for arrow in arrows:
		var container = self  #cfc.NMAP.board
		container.remove_child(arrow)
		arrow.queue_free()
	arrows = []
	scripting_bus.emit_signal("stack_event_display_finished", {"object" : self, "event": stack_event})


func init_display(forced = false):
	#abort if not ready
	if !is_instance_valid(owner_card) or !card_texture or !display_text:
		return

	#abort if already initialized		
	if !forced and initialized:
		return
	
	control.rect_position = owner_card.global_position

	if avoid_interrupting_cards:
		set_target_position(pick_target_position(), false)
	move_to_target_position()	
	display_text.bbcode_text = text_loaded
	initialized = load_card_texture()

	init_arrows()
	$Control.rect_scale = Vector2(SCALE,SCALE) *  cfc.hardcoded_positions_modifier
	$Shadow.rect_scale = Vector2(SCALE,SCALE) *  cfc.hardcoded_positions_modifier

func move_to_target_position():
	if tween.is_active():
		# warning-ignore:return_value_discarded
		tween.remove_all()
	# warning-ignore:return_value_discarded
	tween.interpolate_property(control, "rect_position",
			control.rect_position, target_position, 0.2,
			Tween.TRANS_LINEAR, Tween.EASE_IN_OUT)
	# warning-ignore:return_value_discarded		
	tween.interpolate_property(self, "modulate",
			Color(1,1,1,0), Color(1,1,1,1), 0.2,
			Tween.TRANS_LINEAR, Tween.EASE_IN_OUT)	
	# warning-ignore:return_value_discarded			
	tween.start()	

func show_arrows():
	if arrows_initialized:
		return
	

	if !control or control.rect_size.y < 100:
		control.visible = false
		control.call_deferred("set_visible", true)
		return
		
	rect_size = control.rect_size
	rect_position = control.rect_position		
	self.visible = true
	self.z_index = CFConst.Z_INDEX_BOARD_CARDS_ABOVE
	
	arrows_initialized = true	

func is_finished() -> bool:
	return (status == ANIMATION_STATUS.STOPPED)

func init_arrows():
	if !owner_card:
		return
	
	
	if arrows:
		return
		
	init_one_arrow(owner_card, Color(1, 1, 0,1) * 1.3 )
	
	for subject in subjects:
		init_one_arrow(subject, Color(0.7, 0.5, 0,1) * 1.3 )
	
func init_one_arrow(object, color):		
	var owner_arrow = _TARGETING_SCENE.instance()
#	var container = cfc.NMAP.board
	self.add_child(owner_arrow)
	owner_arrow.set_display_mode(TargetingArrow.DISPLAY_MODE.SHADOW)	
	owner_arrow.hide_arrow_head()
	owner_arrow.set_arrow_color(color)
	owner_arrow.set_destination(object)
	owner_arrow.show_me()
	arrows.append(owner_arrow)


func card_image_download_complete(card_id):
	if !owner_card:
		return false	

	if !card_texture:
		return false
	
	if owner_card.canonical_id != card_id:
		return
	
	card_texture.texture =  owner_card.get_cropped_art_texture(false, true)
	card_texture.self_modulate = Color(1,1,1)

func load_card_texture() -> bool:
	if !owner_card:
		return false

	if !card_texture:
		return false
		
	var tex = owner_card.get_cropped_art_texture(false)
	if tex:
		card_texture.texture = tex
	else:
		gameData.urgent_image_download(owner_card.canonical_id, self)
		

	#card_texture.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	# In case the generic art has been modulated, we switch it back to normal colour
	card_texture.self_modulate = Color(1,1,1)
	return true

func set_text_loaded(value):
	text_loaded = value
	
	#there is a bug where the exact same message sometimes shows up twice,
	#possibly because the same event goes on the stack twice and
	#triggers this display
	#the easiest way I have found is to not show the same message twice in a row
	#this might catch some false positvies but I feel
	#that for now this is a better experience
	if show_ok and text_loaded == last_shown_message.msg:
		force_close()
		return
	last_shown_message.msg = text_loaded
		
	
	gameData.theAnnouncer.emit_signal("announce_text_loaded", self, text_loaded)
func load_text():
	if text_loaded:
		return

	if prioritize_text_from_owner_card and owner_card:
		if owner_card.is_boost():
			var text = owner_card.get_printed_text("boost")
			if text:
				text_loaded = text
				set_text_loaded(text_loaded)
				return
		else: #there are cases where an interrupt is coming but we're not in interrupt mode, so
			#I am forced to guess this is what's happening here
			var sections = CFConst.INTERRUPT_SECTION_KEYWORDS
			if trigger:
				var potential_scripts = owner_card.retrieve_scripts(trigger)
				if potential_scripts and typeof(potential_scripts) == TYPE_DICTIONARY:
					var display_section = potential_scripts.get("display_section", "")
					if display_section:
						sections = [display_section] + sections
			for id in sections:
				var text = owner_card.get_printed_text(id)
				if text:
					text_loaded = text
					set_text_loaded(text_loaded)
					return		
		text_loaded = owner_card.get_printed_text()
		set_text_loaded(text_loaded)
		return
			
	if stack_event:
		text_loaded = stack_event.get_display_text()
	else:
		if owner_card:
			text_loaded = owner_card.get_printed_text()
		else:
			text_loaded = ""

	set_text_loaded(text_loaded)	

#ignore_prepaid: show it even if the event was paid for manually (see below)
func load_from_event(event, ignore_prepaid := false):
	stack_event = event
	
	#don't show the message if this was paid for manually: the player chose
	#to do it. Unless its script names the text to show ("display_section"):
	#that text is meant to be seen (Bishop - Lucas Bishop: his "Interrupt"
	#and "Response" are optional, so accepting them made them "paid for")
	if !ignore_prepaid and is_hidden_as_prepaid(stack_event):
		terminate()
		return
		
	owner_card = stack_event.get_owner()
	if !owner_card:
		#There's an edge case where only irrelevant actions (e.g. only nop) are in the stack_event
		#at which point this will return a weird empty event with no text. We don't want to display that		
		terminate()
		return	
	subjects = stack_event.get_subjects()

#the event is about to be interrupted by a single card: show that card and
#its interrupt text (as load_from_past_event does), with an arrow to the
#card of the event. Closes with the event, like load_from_event
func load_from_interrupter(event, interrupter, interrupt_trigger := ""):
	#the text shown is the interrupter's, not the event's: whether the event
	#was paid for manually (a player's attack, e.g. Bishop's own interrupt
	#on his attack) doesn't matter
	load_from_event(event, true)
	if status == ANIMATION_STATUS.STOPPING:
		return
	var trigger_card = owner_card
	owner_card = interrupter
	prioritize_text_from_owner_card = true
	trigger = interrupt_trigger
	subjects = []
	if is_instance_valid(trigger_card) and trigger_card != interrupter:
		subjects.append(trigger_card)

#true if load_from_event doesn't show this event: paid for manually, and no
#explicit display_section
static func is_hidden_as_prepaid(event) -> bool:
	if !is_instance_valid(event):
		return false
	var sceng = event.get_sceng()
	if !sceng or !sceng.trigger_details.get("network_prepaid", {}):
		return false
	return !_has_explicit_display_section(event)

#true if the script of the event names the section of the card text to show
static func _has_explicit_display_section(event) -> bool:
	if !is_instance_valid(event):
		return false
	var task = event.get_first_task()
	if !task or !("trigger_details" in task):
		return false
	if task.trigger_details.get("display_section", ""):
		return true
	return false

func load_from_past_event(event, storage):
	terminate_on_event_completion = false
	prioritize_text_from_owner_card = true
	stack_event = event
	trigger =  storage.get("trigger", "")
	
	owner_card = storage.get("owner_card", null)
	if !owner_card:
		#There's an edge case where only irrelevant actions (e.g. only nop) are in the stack_event
		#at which point this will return a weird empty event with no text. We don't want to display that		
		terminate()
		return
	
	if stack_event:
		var owner_card_2 = stack_event.get_owner()
		if owner_card_2 and owner_card_2!= owner_card:
			if owner_card:
				subjects.append(owner_card_2)
			else:
				owner_card = owner_card_2
	
	if !owner_card:
		return
		
	var hero_id = storage.get("interacting_hero", 0)
	if hero_id:
		subjects.append(gameData.get_identity_card(hero_id))

	var choices_menu = storage.get("choices_menu", null)
	if choices_menu:
		subjects.append(choices_menu)

func start_animation():
	status = ANIMATION_STATUS.STARTING

func terminate():
	status = ANIMATION_STATUS.STOPPING


func _stack_event_deleted(event):
	if event != stack_event:
		return
	if ! terminate_on_event_completion:
		return	
	terminate()
	
func _script_executed_from_stack(event):
	if event != stack_event:
		return	
	if ! terminate_on_event_completion:
		return				
	terminate()




func set_rect_position(pos):
	$Control.set_global_position(pos)
	$Control.rect_position = pos
	rect_position = pos

func get_global_position():
	return rect_position

#keep_as_default: the position the Announcer gives, used when nothing better
#is found (pick_target_position)
func set_target_position(pos, keep_as_default := true):
	target_position = pos
	if keep_as_default:
		default_target_position = pos

#the default position if it doesn't cover any card that can interrupt (more
#than MAX_COVERED_SHARE of it);
#else, among CANDIDATE_OFFSETS that don't, the one covering the least of the
#other cards (the first one on a tie: closest to the default); else the
#default
func pick_target_position() -> Vector2:
	var interrupting_cards = []
	for card in gameData.theStack.get_allowed_interrupting_cards():
		if is_instance_valid(card) and card.is_visible_in_tree():
			interrupting_cards.append(card)
	if !interrupting_cards:
		return default_target_position

	var display_size = ESTIMATED_SIZE * SCALE * cfc.hardcoded_positions_modifier
	if control:
		var current_size = control.rect_size * control.rect_scale
		display_size = Vector2(max(display_size.x, current_size.x), max(display_size.y, current_size.y))
	var view_size = get_viewport().size / cfc.screen_scale

	var other_cards = []
	for card in get_tree().get_nodes_in_group("cards"):
		if card in interrupting_cards or !is_instance_valid(card):
			continue
		if card.is_visible_in_tree() and card.get_parent() == cfc.NMAP.board:
			other_cards.append(card)

	var best_position = null
	var best_overlap = -1.0
	for offset in CANDIDATE_OFFSETS:
		var candidate = default_target_position + offset * cfc.hardcoded_positions_modifier
		#stay on screen
		candidate.x = clamp(candidate.x, 0, max(0, view_size.x - display_size.x))
		candidate.y = clamp(candidate.y, 0, max(0, view_size.y - display_size.y))
		var rect = Rect2(candidate, display_size)
		if _covers_a_card(rect, interrupting_cards):
			continue
		if offset == Vector2(0, 0):
			return candidate
		var overlap = _overlap_area(rect, other_cards)
		if best_position == null or overlap < best_overlap:
			best_position = candidate
			best_overlap = overlap
			if !overlap:
				break
	if best_position == null:
		return default_target_position
	return best_position

#where a card is drawn: rotated around its center when exhausted (90/270)
static func _card_rect(card) -> Rect2:
	var card_size = card.card_size * card.global_scale
	var center = card.global_position + card_size / 2
	if card.has_method("get_card_rotation") and card.get_card_rotation() in [90, 270]:
		card_size = Vector2(card_size.y, card_size.x)
	return Rect2(center - card_size / 2, card_size)

static func _covered_area(rect:Rect2, card_rect:Rect2) -> float:
	if !rect.intersects(card_rect):
		return 0.0
	var clipped = rect.clip(card_rect)
	return clipped.size.x * clipped.size.y

#true if rect covers more than MAX_COVERED_SHARE of one of these cards
static func _covers_a_card(rect:Rect2, cards:Array) -> bool:
	for card in cards:
		var card_rect = _card_rect(card)
		var card_area = card_rect.size.x * card_rect.size.y
		if card_area <= 0:
			continue
		if _covered_area(rect, card_rect) > card_area * MAX_COVERED_SHARE:
			return true
	return false

#total area of rect covering these cards
static func _overlap_area(rect:Rect2, cards:Array) -> float:
	var result = 0.0
	for card in cards:
		result += _covered_area(rect, _card_rect(card))
	return result

#the same event is showing this again (another card can react to it):
#bring it back into view, at a position that doesn't cover the cards that
#can react now, and flash it
func remind():
	if status in [ANIMATION_STATUS.STOPPING, ANIMATION_STATUS.STOPPED]:
		return
	if avoid_interrupting_cards and initialized:
		set_target_position(pick_target_position(), false)
	if is_collapsed:
		reveal()
	elif initialized:
		if tween.is_active():
			# warning-ignore:return_value_discarded
			tween.remove_all()
		# warning-ignore:return_value_discarded
		tween.interpolate_property(control, "rect_position",
				control.rect_position, target_position, 0.2,
				Tween.TRANS_LINEAR, Tween.EASE_IN_OUT)
	# warning-ignore:return_value_discarded
	tween.interpolate_property(self, "modulate",
			Color(1,1,1,0.3), Color(1,1,1,1), 0.4,
			Tween.TRANS_LINEAR, Tween.EASE_IN_OUT)
	# warning-ignore:return_value_discarded
	tween.start()

func collapse():
	var button = get_node("%Button")	
	if button.text == "<":
		return
			
	var hidden_position = Vector2(1870 *  cfc.hardcoded_positions_modifier.x, target_position.y)
	var before = target_position
	var after = hidden_position
		
	button.text = "<"
	is_collapsed = true		

	tween.interpolate_property(control, "rect_position",
			before, after, 0.2,
			Tween.TRANS_LINEAR, Tween.EASE_IN_OUT)
	tween.start()	
		
func reveal():
	var button = get_node("%Button")	
	if button.text == ">":
		return
		
	var hidden_position = Vector2(1870 *  cfc.hardcoded_positions_modifier.x, target_position.y)
	var before = hidden_position 
	var after =	target_position
				
	button.text = ">"
	is_collapsed = false
	
	tween.interpolate_property(control, "rect_position",
			before, after, 0.2,
			Tween.TRANS_LINEAR, Tween.EASE_IN_OUT)
	tween.start()	


func _on_Button_pressed():
	var button = get_node("%Button")

	match button.text:
		">":
			collapse()
		"<":
			reveal()


func show_ok_button():
	show_ok = true

func _display_ok_button():
	if ok_button_initialized:
		return
		
	if !show_ok:
		if gameData.is_interrupt_mode():
			ok_button.text = "Interrupt!"
		return
	
		
	show_ok = false
	ok_button.visible = true
	ok_button.flat = false	
	ok_button.text = "OK"
	ok_button.disabled = false
	ok_checkbox.visible = true
	var tooltip_data = gameData.theAnnouncer.get_ignore_list_path(owner_card, stack_event)
	
	var separator = ""
	var tooltip = ""
	for key in tooltip_data:
		if key in ["trigger", "cards"]:
			continue
		tooltip+= separator + key 
		separator = "/"
	ok_checkbox.hint_tooltip = tooltip
	
	z_index = 0
	ok_button.icon = gamepadHandler.get_icon_for_action("ui_cancel")
	
	ok_button.grab_focus()
	ok_button_initialized = true
	
func _on_OKButton_pressed():
	if ok_checkbox.pressed:
		gameData.theAnnouncer.add_event_to_ignore_list(owner_card, stack_event)
	terminate()

func _input(event):	
	if gamepadHandler.is_ui_cancel_pressed(event):
		get_tree().is_input_handled()
		_on_OKButton_pressed()
		return

func resize():
	if !cfc.game_settings.get("gui_bigger_buttons", false):
		return
		
	var dynamic_font = cfc.get_font("res://fonts/Bangers-Regular.ttf", 32)	
	ok_button.add_font_override("font", dynamic_font)
	var texture =load("res://assets/icons/checkbox_checked.png")
	ok_checkbox.add_icon_override("checked", texture)
	texture = load("res://assets/icons/checkbox_unchecked.png")
	ok_checkbox.add_icon_override("unchecked", texture)
