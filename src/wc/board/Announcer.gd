# warning-ignore-all:UNUSED_ARGUMENT
# warning-ignore-all:UNUSED_VARIABLE
# warning-ignore-all:RETURN_VALUE_DISCARDED

class_name Announcer
extends Node

# warning-ignore:unused_signal
signal announce_text_loaded(announce_object, text)

var ignore_stack_events := {}

var default_announcer_minimum_time: float= 2
var announcer_minimum_time: float= 2

#
#{
#	"announce",
#	"object"
#	"is_blocking",
#	"storage",
#	"current_delta"
#}
var ongoing_announces = []
var _skip_announcer := false
var right_screen_announces = 0

const _SIMPLE_ANNOUNCE_SCENE_FILE = CFConst.PATH_CUSTOM + "Announce.tscn"
const _SIMPLE_ANNOUNCE_SCENE = preload(_SIMPLE_ANNOUNCE_SCENE_FILE)

const _STACK_GENERIC_SCENE_FILE = CFConst.PATH_CUSTOM + "board/StackEventDisplay.tscn"
const _STACK_GENERIC_SCENE = preload(_STACK_GENERIC_SCENE_FILE)


const DEFAULT_TOP_COLOR:= Color8(50, 50, 50, 255)
const DEFAULT_BOTTOM_COLOR:= Color8(18, 18, 18, 255)
#the background veil and its speed lines (Announce.tscn, speed_lines.gdshader)
const DEFAULT_BG_COLOR = Color8(10,10,16,150)
#the hero's own color when the player phase starts (else the default accent)
const VILLAIN_ACCENT_COLOR := Color(0.75, 0.06, 0.13, 1)

const GENERIC_STACK_POSITION = Vector2(1500, 150)

const _script_name_to_function:={
	"receive_damage": "receive_damage",
	"phase_starts" : "simple_announce",
	"simple_announce" : "simple_announce",
	"generic_stack": "generic_stack",
	"choices_menu": "choices_menu",
	"black_cover" : "black_cover"
}

func add_child_to_board(child, details = {}):
	var container = cfc.NMAP.board
	if !is_instance_valid(container):
		return
		
	if details.get("set_as_toplevel", false):
		container.add_child_to_top_layer(child)
	else:
		container.add_child(child)
		if "z_index" in child:
			child.z_index = CFConst.Z_INDEX_ANNOUNCER



func remove_child_from_board(child,details = {}):
	var container = cfc.NMAP.board
	container.remove_child_from_top_layer(child)

var _last_notifications_level = ""
func init_notifications_level():
	var notifications_level = cfc.game_settings.get("notifications_level", "normal").to_lower()	
	if notifications_level == _last_notifications_level:
		return
	_last_notifications_level = notifications_level
	match notifications_level:
		"noob":
			ignore_stack_events = CFConst.NOOB_SKIP_ANNOUNCE_STACK_EVENTS.duplicate(true)
		"debug":
			ignore_stack_events = {}
		_:
			ignore_stack_events = CFConst.SKIP_ANNOUNCE_STACK_EVENTS.duplicate(true)
	#failsafe
	for key in ["trigger", "boost", "cards", "script_name", "reveal"]:
		if !ignore_stack_events.has(key):
			ignore_stack_events[key] = {}

func _ready():
	init_notifications_level()

	gameData.theStack.connect("stack_interrupt", self, "_stack_interrupt")			
	scripting_bus.connect("step_started", self, "_step_started")
	scripting_bus.connect("stack_event_deleted", self, "_stack_event_deleted")
	if CFConst.DISABLE_ANNOUNCER:
		skip_announcer()


func skip_announcer(value:bool=true):
	_skip_announcer = value

func _stack_event_deleted(event):
	for announce in ongoing_announces:
		var ongoing_announce_object = announce.get("object", null)
		if ongoing_announce_object == event:
			announce["object_deleted"] = true


func _step_started(_trigger_object, details:Dictionary):
#	if (_skip_announcer):
#		return

	var current_step = details["step"]
	var settings = {}
	match current_step:
		CFConst.PHASE_STEP.PLAYER_TURN:
			settings["text"] = tr("TITLE_PLAYER_PHASE")
			settings["subtitle_text"] = tr("LBL_ROUND_N").format({"round": gameData.current_round})
			var my_heroes = gameData.get_my_heroes()
			var first_player_id = gameData.first_player_hero_id()
			var hero_to_display = 1
			if first_player_id in my_heroes:
				hero_to_display = first_player_id
			elif my_heroes:
				hero_to_display = my_heroes[0]
			var hero_card = gameData.get_identity_card(hero_to_display)
			var meta_colors = gameData.get_hero_meta_colors(hero_to_display)
			if meta_colors and typeof(meta_colors) == TYPE_ARRAY:
				settings["accent_color"] = meta_colors[0]
			if hero_card:
				var filename = hero_card.get_art_filename()
				settings["top_texture_filename"] = filename
			gameData.play_sfx("player_phase")
		CFConst.PHASE_STEP.VILLAIN_THREAT:
			settings["text"] = tr("TITLE_VILLAIN_PHASE")
			settings["accent_color"] = VILLAIN_ACCENT_COLOR
			settings["subtitle_text"] = tr("LBL_ROUND_N").format({"round": gameData.current_round})
			var villain_card = gameData.get_villain()
			if villain_card:
				var filename = villain_card.get_art_filename()
				settings["top_texture_filename"] = filename	
			gameData.play_sfx("villain_phase")
		CFConst.PHASE_STEP.VILLAIN_DEAL_ENCOUNTER:
			var villain = gameData.get_villain()
			var texture_filename = villain.get_art_filename() if villain else ""
			settings = {
					"top_text": "Reveal",
					"bottom_text" : "Encounters",
					"top_color": Color8(50,18,18,255),
					"bottom_color": Color8(50,18,18,255),
					"bg_color" : Color8(0,0,0,0),
					"scale": 0.6,
					"duration": 2,
					"animation_style": Announce.ANIMATION_STYLE.SPEED_OUT,
					"top_texture_filename": texture_filename,
			}		
	if settings:
		var announce = {
			"announce" :"phase_starts",
			"object" : current_step,
			"is_blocking" : true, #false,
			"storage": {},
			"current_delta" : 0.0,
			"set_as_toplevel": true
		}
		ongoing_announces.append(announce)		
		var func_return = call("init_simple_announce", settings, announce)
		while func_return is GDScriptFunctionState && func_return.is_valid():
			func_return = func_return.resume()
	return

func _process(delta: float):
	var to_cleanup = []	
	if (_skip_announcer):
		for announce in ongoing_announces:
			var ongoing_announce_object = announce["object"]
			if typeof(ongoing_announce_object) == TYPE_DICTIONARY and ongoing_announce_object.get("_forced", false):
				break
			else:
				var storage = announce["storage"]
				var scene = storage.get("scene", null)
				if scene and scene as StackEventDisplay:
					if scene.text_loaded:
						to_cleanup.append(announce)
				else:	
					to_cleanup.append(announce)
		for announce in to_cleanup:		
			cleanup(announce)
		to_cleanup = []		
	
	for announce in ongoing_announces:
		announce["current_delta"] += delta
				
		var still_processing = call("process_" + _script_name_to_function[announce["announce"]], announce)
		if !still_processing:
			to_cleanup.append(announce)

	for announce in to_cleanup:		
		cleanup(announce)
			



func set_announcer_minimum_time(_time):
	announcer_minimum_time = _time

func get_blocking_announce():
	for announce in ongoing_announces:	
		var is_blocking = announce["is_blocking"]
		if is_blocking:
			return announce["announce"]
	return null

func is_announce_ongoing():
	if ongoing_announces:
		return true
	return false

func add_right_announce():
	right_screen_announces +=1
	
	#ask the focused card to move if it's in the way
	if is_instance_valid(cfc.NMAP.main):
		cfc.NMAP.main.reposition()

func remove_right_announce():
	right_screen_announces -=1

func hide_right_announces():
	for announce in ongoing_announces:
		var storage = announce["storage"]
		var scene = storage.get("scene", null)
		if scene and (scene.has_method("collapse")):
			scene.collapse()
	return false	

func show_right_announces():
	for announce in ongoing_announces:
		var storage = announce["storage"]
		var scene = storage.get("scene", null)
		if scene and (scene.has_method("reveal")):
			scene.reveal()
	return false	
	
func is_right_side_announce_ongoing(count_hidden = true):
	#generic case, count all
	if count_hidden: 
		return right_screen_announces
	
	#some cases only care if the annouce is fully visible	
	for announce in ongoing_announces:
		var storage = announce["storage"]
		var scene = storage.get("scene", null)
		if scene and ("is_collapsed" in scene):
			var is_collapsed = scene.is_collapsed
			if !is_collapsed:
				return true
	return false

func cleanup(announce = null):
	#not passing anything means cleanup everything
	if !announce:
		for a in ongoing_announces:
			cleanup(a)
		return
	var ongoing_announce = announce["announce"]		
	var func_return = call("cleanup_" + _script_name_to_function[ongoing_announce], announce)
	while func_return is GDScriptFunctionState && func_return.is_valid():
		func_return = func_return.resume()

	announcer_minimum_time = default_announcer_minimum_time
	ongoing_announces.erase(announce)

#At most one StackEventDisplay at a time (generic_stack and choices_menu
#announces): the newest one replaces the others, except while an event is
#being interrupted ("Interrupt!" display): that event stays shown. A newer
#"Interrupt!" (an interrupt on the interrupting card) replaces it
const _STACK_DISPLAY_ANNOUNCES = ["generic_stack", "choices_menu"]

func _is_live_stack_display(announce) -> bool:
	if !(announce["announce"] in _STACK_DISPLAY_ANNOUNCES):
		return false
	var scene = announce["storage"].get("scene", null)
	if !is_instance_valid(scene) or scene.is_finished() \
			or scene.status == StackEventDisplay.ANIMATION_STATUS.STOPPING:
		return false
	return true

#the "Interrupt!" display currently shown, null if none
func _get_interrupt_display():
	for announce in ongoing_announces:
		if announce["announce"] == "generic_stack" and !announce.get("show_ok", false) \
				and _is_live_stack_display(announce):
			return announce
	return null

#closes every StackEventDisplay but keep's
func _close_stack_displays(keep = null):
	var to_close = []
	for announce in ongoing_announces:
		if announce != keep and announce["announce"] in _STACK_DISPLAY_ANNOUNCES:
			to_close.append(announce)
	for announce in to_close:
		var scene = announce["storage"].get("scene", null)
		if is_instance_valid(scene) and !scene.is_finished():
			scene.force_close()
		cleanup(announce)

func choices_menu(owner_card, trigger, origin_event, choices_menu, interacting_hero = 0):
	#an event is being interrupted: it stays the one shown
	if _get_interrupt_display():
		return
	var announce = {
		"announce" :"choices_menu",
		"object" : origin_event,
		"is_blocking" : false,
		"storage": {
			"owner_card": owner_card,
			"choices_menu": choices_menu,
			"interacting_hero": interacting_hero,
			"trigger": trigger			
		},
		"current_delta" : 0.0,
	}			
	var func_return = init_choices_menu(origin_event, announce)
	if (func_return):
		_close_stack_displays()
		ongoing_announces.append(announce)					
		#set_announcer_minimum_time(3.0)
	return #exit after the first one	

func init_choices_menu(stack_object, announce):
	if !gameData._game_started:
		return null
		
#	if stack_object and !can_display_stack_event(stack_object):
#		return false
		
	var storage = announce["storage"]
	var trigger = storage.get("trigger", "")
	if trigger:
		var to_skip = CFConst.SKIP_ANNOUNCE_CHOICE_MENU.get("trigger", {})
		if to_skip.get(trigger, false):
			return false
	
	var announce_scene = _STACK_GENERIC_SCENE.instance()
	announce_scene.load_from_past_event(stack_object, storage)
	
	#var announce_scene = StackEventDisplay.new(script)
	storage["scene"] = announce_scene
	add_child_to_board(announce_scene)
	announce_scene.set_target_position(GENERIC_STACK_POSITION * cfc.hardcoded_positions_modifier)
	self.add_right_announce()	
	return true
	
#the process_* functions in Announcer return false if they are finished,
#true if they still have stuff to display		
func process_choices_menu(announce):		
	var storage = announce["storage"]
	if !cfc.get_modal_menu() and !gameData.is_targeting_ongoing():
		return false
	return true

func cleanup_choices_menu(announce):
	var storage = announce["storage"]
	var announce_scene = storage["scene"]
	if !announce_scene or not is_instance_valid(announce_scene):
		return		
	announce_scene.force_close()	
	remove_child_from_board(announce_scene)	
	self.remove_right_announce()	
	announce_scene.queue_free()

#those are events that happen when a card is on board
#but we want them to be taken into account by
#the general "trigger" case
const _force_general_notification := [
	"card_dies",
	"character_died",
	"mulligan"
]
func get_ignore_list_path(owner_card, stack_event):
	var card_name = ""
	var is_boost = false
	var trigger = stack_event.get_trigger()
	if !trigger:
		trigger = stack_event.get_first_task_name()
	if is_instance_valid(owner_card) and ! (trigger in _force_general_notification):
		card_name = owner_card.properties.get("shortname", "")
		if owner_card.is_boost():
			if trigger == "boost":
				return ["cards", card_name, trigger]
			return ["boost", trigger]
		elif trigger == "reveal_encounter":
			return ["reveal", card_name, trigger]
		elif owner_card.get_state_exec() == "board":
			return ["cards", card_name, trigger]

	return ["trigger", trigger]
	
func add_event_to_ignore_list(owner_card, stack_event):
	var path = get_ignore_list_path (owner_card, stack_event)
	var root = ignore_stack_events
	var last_index = path.size() -1
	for i in range (path.size()):
		var key = path[i]
		if i > 0 and i < last_index:
			if !root.has(key):
				root[key] = {}
		elif i == last_index:
			root[key] = true
		root = root[key]

#	var _tmp = ignore_stack_events
#	_tmp = 1


func can_display_stack_event(stack_object, mode = GlobalScriptStack.InterruptMode.NONE) -> bool:
#	if (_skip_announcer):
#		return false

	if !gameData._game_started:
		return false

	if is_right_side_announce_ongoing():
		#already showing something and for now I don't have a good
		#mechanism to show multiples
		return false
		
	var notifications_level = cfc.game_settings.get("notifications_level", "normal").to_lower()	
	if notifications_level == "expert":
		return false
			
	if !is_instance_valid(stack_object):
		return false
		
	#we intentionally ignore a bunch of events to not make it noisy for the user	
	var trigger = stack_object.get_trigger()
	var script_name =  stack_object.get_first_task_name()
	
	if ignore_stack_events["script_name"].get(script_name, false):
		return false
	
	if !trigger:
		trigger = script_name
	
#	if trigger == "card_defeated":
#		var _tmp = 1
			
	if ignore_stack_events["trigger"].get(trigger, false):
		return false



	var owner_card = stack_object.get_owner()
	if is_instance_valid(owner_card):
		var path = get_ignore_list_path(owner_card, stack_object)
		var root = ignore_stack_events	
		for node in path:
			root = root.get(node, {})
		if root:
			return false
			
#	if is_instance_valid(owner_card):
#		var card_name = owner_card.get_property("shortname", "")
#		if owner_card.is_boost():
#			if ignore_stack_events["boost"].get(trigger, false):
#				return false
#		elif trigger == "reveal_encounter":
#			if ignore_stack_events["reveal"].get(card_name, {}).get(trigger, false):
#				return false			
#		else:
#			if ignore_stack_events["cards"].get(card_name, {}).get(trigger, false):
#				return false
				
	return true

func show_stack_announce(stack_object, mode = GlobalScriptStack.InterruptMode.NONE) -> bool:
		
	#if we're interrupting, we'll be showing another message 
	if mode == GlobalScriptStack.InterruptMode.OPTIONAL_INTERRUPT_CHECK:
		return false
#	if mode == GlobalScriptStack.InterruptMode.FORCED_INTERRUPT_CHECK:
#		var _tmp = 1
	
	if !can_display_stack_event(stack_object, mode):
		return false

	var notifications_level = cfc.game_settings.get("notifications_level", "normal").to_lower()	
	if stack_object.is_silent() and notifications_level != "debug":
		var force_show_interrupt = (mode == GlobalScriptStack.InterruptMode.FORCED_INTERRUPT_CHECK) and (!stack_object.owner or !stack_object.owner.is_player_card())
		if !force_show_interrupt:
			return false	

	init_generic_stack_display(stack_object, true )
	return true
		
func _stack_interrupt(stack_object, mode = GlobalScriptStack.InterruptMode.NONE):
	#we're skipping forced interrupts...
	if mode != GlobalScriptStack.InterruptMode.OPTIONAL_INTERRUPT_CHECK:
		return	
	init_generic_stack_display(stack_object, false )

#the generic stack display already showing for this event (or, for an
#"Interrupt!" display, showing the same text), null if none
func _find_generic_stack_announce(stack_object, show_ok):
	var text = ""
	if !show_ok and is_instance_valid(stack_object) and stack_object.has_method("get_display_text"):
		text = stack_object.get_display_text()
	for announce in ongoing_announces:
		if announce["announce"] != "generic_stack":
			continue
		var scene = announce["storage"].get("scene", null)
		if !is_instance_valid(scene) or scene.is_finished() \
				or scene.status == StackEventDisplay.ANIMATION_STATUS.STOPPING:
			continue
		if announce["object"] == stack_object:
			return announce
		if text and !announce.get("show_ok", false) and scene.text_loaded == text:
			return announce
	return null

func init_generic_stack_display(stack_object, show_ok):
	#the same event shows again (an interrupt window that opens again on
	#it, e.g. after another card responded): there was a new display on top
	#of the previous one, with the same text. An "Interrupt!" display is
	#brought back instead; one of the other kind is replaced
	var existing = _find_generic_stack_announce(stack_object, show_ok)
	if existing and !show_ok and !existing.get("show_ok", false):
		_close_stack_displays(existing)
		existing["storage"]["scene"].remind()
		return

	#only one display: an event being interrupted stays shown
	if show_ok and _get_interrupt_display():
		return
	_close_stack_displays()

	var storage = {}
	#while a player decides on an optional interrupt (no OK button) to an
	#event that would not be shown (a player's own action, e.g. Bishop's
	#attack and his "Interrupt"), and a single card can interrupt it: show
	#that card's interrupt text instead. It shows before the interrupt is
	#played, instead of after
	if !show_ok and StackEventDisplay.is_hidden_as_prepaid(stack_object):
		var interrupter = gameData.theStack.get_single_interrupter_for(stack_object)
		if interrupter:
			storage["interrupter"] = interrupter

	var announce = {
		"announce" :"generic_stack",
		"object" : stack_object,
		"is_blocking" : show_ok, #when not showing the ok button, it means it's an interrupt
		"storage": storage,
		"current_delta" : 0.0,
		"show_ok": show_ok,
	}			
	var func_return = init_generic_stack(stack_object, announce)
	if (func_return):
		ongoing_announces.append(announce)					
		#set_announcer_minimum_time(3.0)
	return #exit after the first one			

func announce_from_stack(script):
#	if (_skip_announcer):
#		return
			
	var tasks = script.get_tasks()
	for task in tasks:		
		if _script_name_to_function.has(task.script_name):
			var announce = {
				"announce" :task.script_name,
				"object" : script,
				"is_blocking" : false,
				"storage": {},
				"current_delta" : 0.0,
			}			
			var func_return = call("init_" + _script_name_to_function[task.script_name], task, announce)
			while func_return is GDScriptFunctionState && func_return.is_valid():
				func_return = func_return.resume()
			if (func_return):
				ongoing_announces.append(announce)					
				set_announcer_minimum_time(3.0)
			return #found one so we exit early	
			


func init_generic_stack(script, announce):
	var storage = announce["storage"]
	var announce_scene = _STACK_GENERIC_SCENE.instance()
	var interrupter = storage.get("interrupter", {})
	if interrupter:
		announce_scene.load_from_interrupter(script, interrupter["card"], interrupter.get("trigger", ""))
	else:
		announce_scene.load_from_event(script)
	
	#var announce_scene = StackEventDisplay.new(script)
	storage["scene"] = announce_scene

	if announce.get("show_ok", false):
		announce_scene.show_ok_button()	
	else:
		#"Interrupt!": semi-transparent over the cards that can interrupt
		announce_scene.fade_over_interrupting_cards = true
			
	add_child_to_board(announce_scene)


				
	announce_scene.set_target_position(GENERIC_STACK_POSITION * cfc.hardcoded_positions_modifier)
	self.add_right_announce()		
	return true
	
#the process_* functions in Announcer return false if they are finished,
#true if they still have stuff to display		
func process_generic_stack(announce):		
	var storage = announce["storage"]
	var announce_scene:StackEventDisplay = storage["scene"]
	if announce_scene.is_finished():
		return false
	
	return true

func cleanup_generic_stack(announce):
	var storage = announce["storage"]
	var announce_scene = storage["scene"]
	if !announce_scene or not is_instance_valid(announce_scene):
		return		
	remove_child_from_board(announce_scene)	
	self.remove_right_announce()
	announce_scene.queue_free()
	
func init_receive_damage(script:ScriptTask, announce:Dictionary) -> bool:
	var storage = announce["storage"]
	storage["arrows"] = []
		

	var owner = script.owner
	var is_player_card = owner.is_player_card()

	#if the owner of the damage is a player,
	#we want to skip this thing to avoid
	#making a long announce of an event the players initiated themselves
	if is_player_card:
		return false	
	
	var amount = WCScriptingEngine.calculate_damage(script) #script.retrieve_integer_property("amount")

	#consolidate subjects. If the same subject is chosen multiple times, we'll multipy the damage
	# e.g. Spider man gets 3*1 damage = 3 damage
	var consolidated_subjects:= {}
	for card in script.subjects:
		if !consolidated_subjects.has(card):
			consolidated_subjects[card] = 0
		consolidated_subjects[card] += 1
	
	for card in consolidated_subjects.keys():
		var damage = amount * consolidated_subjects[card]
		
		var targeting_arrow = owner.targeting_arrow
		if !targeting_arrow:
			continue
		targeting_arrow = targeting_arrow.duplicate(DUPLICATE_USE_INSTANCING)
		owner.add_child(targeting_arrow)
		targeting_arrow.set_color_from_script(script.script_definition)		
		storage["arrows"].append(targeting_arrow)
		targeting_arrow.set_text(tr("LBL_N_DAMAGE").format({"n": damage}))
		targeting_arrow.show_me()
		targeting_arrow.set_destination(card)
		targeting_arrow._draw_targeting_arrow()

	announce["is_blocking"] = true
	return true
	
func process_receive_damage(announce) -> bool:
	var storage = announce["storage"]
	var arrows = storage["arrows"]
	for arrow in arrows:
		arrow._draw_targeting_arrow()
	
	var object_deleted = announce.get("object_deleted", false)
	if object_deleted:
		announce["is_blocking"] = false
		return false
	
#	is_blocking = true
#	if current_delta > 	announcer_minimum_time:
#		return false
#	return true
	var interrupt_mode = gameData.theStack.interrupt_mode
	match interrupt_mode:
		GlobalScriptStack.InterruptMode.NOBODY_IS_INTERRUPTING :		
			announce["is_blocking"] = true
			if announce["current_delta"] > 	announcer_minimum_time:
				return false
			return true
#		GlobalScriptStack.InterruptMode.HERO_IS_INTERRUPTING,\
#		GlobalScriptStack.InterruptMode.FORCED_INTERRUPT_CHECK,\
#		GlobalScriptStack.InterruptMode.OPTIONAL_INTERRUPT_CHECK:
		_:
			announce["is_blocking"] = false
			if !gameData.theStack.has_script(announce["object"]) and\
				 (announce["current_delta"]  > 	announcer_minimum_time):
				return false
			return true
#		_:
#			is_blocking = true
#			if current_delta > 	announcer_minimum_time:
#				return false
#
#			return true		
	
func cleanup_receive_damage(announce):
	var storage = announce["storage"]	
	var arrows = storage["arrows"]
	for arrow in arrows:
		if arrow and is_instance_valid(arrow):	
			arrow.get_parent().remove_child(arrow)
			arrow.queue_free()


func init_simple_announce(settings:Dictionary, announce):
	var top_color:Color = settings.get("top_color", DEFAULT_TOP_COLOR)
	var bottom_color:Color = settings.get("bottom_color", DEFAULT_BOTTOM_COLOR)
	var bg_color:Color = settings.get("bg_color", DEFAULT_BG_COLOR)
	
	
	announce["is_blocking"] = true
	var storage = announce["storage"]
	var announce_scene = _SIMPLE_ANNOUNCE_SCENE.instance()
	if (settings.has("text")):
		 announce_scene .set_text(settings["text"])

	if (settings.has("bottom_text")):
		 announce_scene .set_text_bottom(settings["bottom_text"])	

	if (settings.has("top_text")):
		 announce_scene .set_text_top(settings["top_text"])	

	if (settings.has("subtitle_text")):
		 announce_scene .set_text_subtitle(settings["subtitle_text"])	
	
	if (settings.has("animation_style")):
		announce_scene .set_animation_style(settings["animation_style"])

	if (settings.has("accent_color")):
		announce_scene.set_accent_color(settings["accent_color"])
		
	announce_scene.set_bg_colors(top_color, bottom_color)
	announce_scene.set_bg_color(bg_color)	
	
	if settings.has("top_texture_filename"):
		announce_scene.set_top_texture(settings["top_texture_filename"])
	if settings.has("bottom_texture_filename"):
		announce_scene.set_bottom_texture(settings["bottom_texture_filename"])		

	if settings.has("duration"):
		 announce_scene.set_duration(settings["duration"])

	if settings.has("scale"):
		announce_scene.set_scale(settings["scale"])

	add_child_to_board(announce_scene, announce)
	storage["announce"] = announce_scene
	
func process_simple_announce(announce) -> bool:
	var storage=announce["storage"]
#	var tmp = 1
	if !storage["announce"].ongoing:
		return false
	return true
	
func cleanup_simple_announce(announce):
	var storage=announce["storage"]	
	var announce_scene = storage["announce"]
	if !announce_scene or not is_instance_valid(announce_scene):
		return	
	remove_child_from_board(announce_scene)
	announce_scene.queue_free()
	pass

func simple_announce (settings:Dictionary, force:bool = false):
	if is_announce_ongoing():
		if (force):
			cleanup()
		else:
			return false
	var announce = {
		"announce" :"simple_announce",
		"object" : settings,
		"is_blocking" : false,
		"storage": {},
		"current_delta" : 0.0,
		"set_as_toplevel": true
	}	
	var func_return = call("init_simple_announce", settings, announce)
	while func_return is GDScriptFunctionState && func_return.is_valid():
		func_return = func_return.resume()
	ongoing_announces.append(announce)	
	return true


func init_black_cover(top_object, announce):
	var storage = announce["storage"]
	
	var announce_scene = ColorRect.new()
	announce_scene.self_modulate = Color(0,0,0,0.4)
	var screen_size = get_viewport().size/cfc.screen_scale
	announce_scene.rect_size = screen_size
	announce_scene.rect_position = Vector2(0, 0)

	add_child_to_board(announce_scene, announce)
	storage["z_index"] = top_object.z_index
	top_object.z_index = cfc.NMAP.board.get_options_menu_z_index() + 10
	storage["announce"] = announce_scene
	storage["is_ongoing"] = true
	
func process_black_cover(announce) -> bool:
	var storage=announce["storage"]
	if storage["is_ongoing"]:
		return true
	return false
	
func cleanup_black_cover(announce):
	var storage=announce["storage"]	
	var announce_scene = storage["announce"]
	if !announce_scene or not is_instance_valid(announce_scene):
		return
	remove_child_from_board(announce_scene)
	announce_scene.queue_free()
	var top_object = announce["object"]
	top_object.z_index = storage["z_index"]

func black_cover (top_object, force:bool = false):
	var announce = {
		"announce" :"black_cover",
		"object" : top_object,
		"is_blocking" : false,
		"storage": {},
		"current_delta" : 0.0,
		"set_as_toplevel": true
	}	
	var func_return = call("init_black_cover", top_object, announce)
	while func_return is GDScriptFunctionState && func_return.is_valid():
		func_return = func_return.resume()
	ongoing_announces.append(announce)	
	return true

func stop_black_cover():
	for announce in ongoing_announces:
		if announce["announce"] == "black_cover":
			announce["storage"]["is_ongoing"] = false
		
func reset():
	for announce in ongoing_announces:
		cleanup(announce)
	ongoing_announces = []
	right_screen_announces = 0	
	
