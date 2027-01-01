# warning-ignore-all:UNUSED_ARGUMENT
# warning-ignore-all:RETURN_VALUE_DISCARDED

class_name WCCard
extends Card

const _SPINBOX_SCENE_FILE = CFConst.PATH_CUSTOM + "cards/SpinPanel.tscn"
const _SPINBOX_SCENE = preload(_SPINBOX_SCENE_FILE)

#this is emitted from front_card_container
# warning-ignore:unused_signal
signal card_texture_changed(card)

var has_focus = false


# -1 uninitialized, 0 Villain, any positive value: hero
var _owner_hero_id  := -1
var _controller_hero_id  := -1 setget set_controller_hero_id, get_controller_hero_id

var _check_play_costs_cache: Dictionary = {}
#hero_id -> names of the "manual" actions that can be paid for, see
#get_affordable_manual_actions. Refreshed with _check_play_costs_cache
var _affordable_actions_cache: Dictionary = {}
var cant_pay_cost_reasons:= {}
var _cache_resource_value: = {}
var _cache_refresh_needed:= false
var _cached_all_traits = null
var _script_alter_cache := {}

#used by selectionWindow for special mana resources
var _resource_special_sceng = null
var _resource_special_precompute_cache = {}

var _on_ready_load_from_json:Dictionary = {}

#marvel champions specific variables
#a card being played waits in the being_played pile (rules: a card
#being played is not in play, nor in the pile it is played from). The pile it
#came from, and the hero controlling that pile, for its "card_played" event
#(ScriptingEngine.start_playing_card, play_card)
var played_from:= ""
var played_from_controller:= 0
var _is_exhausted:= false
var _is_boost:=false
var _is_inactive_attachment:= false

#an array of ManaCost variables representing everything that's been used to pay for this card
var _last_paid_with := []
var _last_cost: ManaCost = null
var last_overpay
var my_last_target = null

#when this card gets "cloned" into a ghost card, we keep a reference here
var _ghost_card = null

var extra_scripts := {}
var extra_script_uid := 0
#trigger -> script: replaces only that trigger of the card's scripts (printed,
#or `scripts` for a facedown card given an identity). Every other trigger is
#untouched. Unlike `scripts`, which replaces all of the card's scripts.
#Used by skip_attach_rule for card_moved_to_board while the card is being
#attached. Not saved: it lasts until its restore step resolves.
var script_overrides := {}
var script_variables = {}
var _get_extra_scripts_cache := {}

# The node with number manipulation box on this card
var spinbox = null
#healthbar on top of characters, allies, villains, etc...
var healthbar
var info_icon
var side_icons
var _unused_nodes_detached:= false

var _removed_control_nodes:= []

var hints:= []

#activity script tied to a villain/minion attacking or scheming
#might be used for other stuff eventually
var activity_script
#threat placed by this enemy's current scheme activation (enemy_scheme_threat),
#sent as "amount" with enemy_scheme_happened (Entrapment)
var scheme_threat_placed := 0
#status of this card as an encounter (see GameData)
var encounter_status = gameData.EncounterStatus.NONE

# Setter for canonical_name
# Also changes the card label and the node name
func set_card_name(value : String, set_label := true) -> void:
	.set_card_name(value, set_label)
	name += "-" + guidMaster.get_guid(self) #a unique identifier that will also work for network calls	
	if name.ends_with("guid_unknown"):
		name +=  " - " + str(get_owner_hero_id())


func warning():
	if card_front:
		card_front.warning()

func hint (text, color, details = {}):
	var position = details.get("position", "")
	var pos_x = 50
	var pos_y = 50
	match position:
		"bottom_right":
			pos_x = 100
			pos_y = 200
		_:
			pos_x += (randi() % 100) - 50
			pos_y += (randi() % 100) - 50
		
	var _hint_label = Label.new()
	var _hint= Node2D.new()
	var _hint_control= Control.new()
	_hint.add_child(_hint_control)
	_hint_label.text = text
	var dynamic_font = cfc.get_font("res://fonts/Bangers-Regular.ttf", 32)	
	_hint_label.add_font_override("font", dynamic_font)	
	_hint_label.add_color_override("font_color", color)
	var dir_x = randf() * 10 
	var dir_y = randf() * 10
	
	var settings = {
		"hint_node": _hint,
		"hint_control": _hint_control,
		"lifetime": details.get("lifetime", 1.0),
		"direction": Vector2(dir_x, dir_y),
		"sound": "hint_" + text.to_lower().replace("!", "") + "*"
	}
	hints.append(settings)
	var _hint_label_shadow = _hint_label.duplicate(DUPLICATE_USE_INSTANCING)
	_hint_label_shadow.add_color_override("font_color", Color8(0,0,0,150))
	_hint_control.add_child(_hint_label_shadow)	
	_hint_control.add_child(_hint_label)
	_hint_label_shadow.rect_position = _hint_label.rect_position + Vector2(10, 10)
	$Control.add_child(_hint)
	_hint.z_as_relative = false
	_hint.z_index = CFConst.Z_INDEX_HAND_CARDS_NORMAL
	_hint_control.rect_position = Vector2(pos_x, pos_y)
	#a card in a pile may not be processing (_process_card_state): the hint
	#animates in _process, processing stops again once the hints are done
	wake_processing()

func add_extra_script(script_definition, allowed_hero_id = 0):
	extra_script_uid+= 1
	extra_scripts[extra_script_uid] = {
		"script_definition" : script_definition
	}
	if allowed_hero_id:
		extra_scripts[extra_script_uid]["controller_id"] = allowed_hero_id
	
	_get_extra_scripts_cache = {}	
	check_ghost_card()
	register_signals()
	
	scripting_bus.emit_signal("card_script_added", self, extra_scripts[extra_script_uid])
	return extra_script_uid

#to call whenever the card's instance scripts (the `scripts` variable) change.
#_get_extra_scripts caches what get_instance_runtime_scripts returns per
#trigger, and with no extra scripts that comes from `scripts`. An Ultron
#drone (a player card put facedown into play as a minion) gets the enemy
#scripts: a "manual" lookup while it was a drone cached
#"scripts_exist_but_not_for_your_use_case", and that stayed after the card
#was turned faceup and its scripts cleared. Back in hand, the card had no
#play script (cost check "no_manual_sceng"): it could never be played again
func instance_scripts_changed():
	_get_extra_scripts_cache = {}
	queue_refresh_cache()

func remove_extra_script(script_uid):
	var details = extra_scripts.get(script_uid, {})
	extra_scripts.erase(script_uid)
	_get_extra_scripts_cache = {}
	check_ghost_card()
	#stop listening to the triggers of the removed script (a response given
	#by can_play_as_if_in_hand), as add_extra_script started listening to them
	register_signals()
	scripting_bus.emit_signal("card_script_removed", self, details)
	return extra_script_uid

func set_is_inactive_attachment(value:=true):
	self._is_inactive_attachment = value

	#removing the card from this group will prevent
	#triggering alterants
	if value and self.is_in_group("cards"):
		self.remove_from_group("cards") 
	if !value and !self.is_in_group("cards"):
		self.add_to_group("cards")

func set_is_boost(value:=true):
	self._is_boost = value
	
#	#removing the card from this group will prevent
#	#triggering incorrect interrupts
	if value and self.is_in_group("cards"):
		self.remove_from_group("cards")
		self.add_to_group("scriptables")
	if !value and !self.is_in_group("cards"):
		self.add_to_group("cards")
		self.remove_from_group("scriptables")


func get_alterants_key():
	if is_boost():
		if is_faceup:
			return "boost_alterants"
		return ""
	
	if is_inactive_attachment():
		return ""	
	
	return SP.KEY_ALTERANTS
	


func is_inactive_attachment():
	#last minute check
	if !self.current_host_card:
		return false
		
	return self._is_inactive_attachment

#a tucked card (inactive attachment, not in play) that can be played as if
#it were in hand (Contingency Planning). It stays out of play (no alterants,
#no icons, no other scripts) but its properties can be read (cost, type,
#targets) and its "play as if in hand" scripts run
func is_playable_tucked_card() -> bool:
	return is_inactive_attachment() and _dummy_alterants_cache.has("can_play_as_if_in_hand")

#the copy of its hand scripts a card gets with can_play_as_if_in_hand
#(see refresh_alterant_can_play_as_if_in_hand), {} if none
func _play_as_if_in_hand_scripts() -> Dictionary:
	var uid = _dummy_alterants_cache.get("can_play_as_if_in_hand", null)
	if uid == null:
		return {}
	return extra_scripts.get(uid, {}).get("script_definition", {})

#what to do when I'm an attachement and my host is removed from the table
func host_is_gone(former_host, tags := []):
	#an attachment or upgrade with Victory goes to the victory display when
	#the card it was attached to is defeated (Defeat the Hydra)
	if "defeated" in tags and has_victory() and !is_inactive_attachment():
		gameData.move_to_victory(self)
		return
	# Attachments typically go to their discard
	discard()

#true if the card (or the "subject" of params) has the Victory keyword
#(Victory 0 included)
func has_victory(params = {}, script = null) -> bool:
	var subject = self
	if params and params.has("subject"):
		subject = get_param_subject(params, script)
	if !is_instance_valid(subject):
		return false
	return subject.properties.get("victory", null) != null

func init_owner_hero_id(hero_id:int):
	if _owner_hero_id >=0: #already initialized
		return
	if (hero_id == -1):
		var _error = 1		
	_owner_hero_id = hero_id
	
func get_owner_hero_id() -> int:
	return _owner_hero_id	

var _controller_hero_is_locked = false
#temporarily locks the controller id until the card moves to a pile
func lock_controller_hero_id():
	_controller_hero_is_locked = true
	
func unlock_controller_hero_id():
	_controller_hero_is_locked = false		

#an encounter card attached to a villain or a minion
func is_attached_to_enemy_encounter() -> bool:
	if !is_encounter():
		return false
	var host = current_host_card
	if !host or !is_instance_valid(host):
		return false
	return host.is_card_type("villain") or host.is_card_type("minion")

func set_controller_hero_id(hero_id:int, lock = false):
	#an encounter card attached to an enemy (villain, minion) is the
	#villain's, whoever it was revealed for (Experimental Weapons revealed in
	#a hero's reveal zone, then attached to the villain): no player controls it
	if is_attached_to_enemy_encounter():
		hero_id = 0
		_controller_hero_is_locked = false
		lock = false
	if _controller_hero_is_locked:
		return
	if lock:
		lock_controller_hero_id()
		
	_controller_hero_id = hero_id		
	update_hero_groups()

func queue_refresh_cache():
	#step 4d: the data caches are cleared right away. Waiting for this card's
	#_process meant a read in the same frame got the old value, and on
	#which frame a read falls differs between clients.
	#The display (side icons, tokens) still refreshes in _process
	if gameData.EAGER_CACHE_INVALIDATION:
		invalidate_data_caches()
	_cache_refresh_needed = true

#the cached values that game logic reads (properties, traits, costs,
#resource value, state). Recomputed on the next read
func invalidate_data_caches():
	refresh_cost_cache(true)
	_cache_resource_value = {}
	_resource_special_precompute_cache = {}
	_state_exec_cache = ""
	_cached_all_traits = null
	_script_alter_cache = {}

#refresh cache for all data
func refresh_cache(forced=false):
	if !forced and ! _cache_refresh_needed:
		return
		
	refresh_cost_cache(forced)	

	#step 4d: the automated death check is a game flow source
	#(GameData.FLOW_ORDER "death"), picked at the same point on every client
	if !gameData.DEATH_CHECK_IN_FLOW:
		check_death()
	_cache_resource_value = {}
	_resource_special_precompute_cache = {}
		
	_state_exec_cache = ""
	if side_icons:
		side_icons.update_state(true)
	if tokens:
		tokens.refresh_display()
	_cache_refresh_needed = false
	_cached_all_traits = null
	_script_alter_cache = {}
	
	refresh_dummy_alterants()

func refresh_cost_cache(forced=false):
	if !forced and ! _cache_refresh_needed:
		return

	for i in gameData.get_team_size():
		var hero_id = i+1
		_check_play_costs_cache[hero_id] = CFConst.CostsState.CACHE_INVALID	
	

# Functions to periodically refresh effects of complex alterants
#This is for alterants that are "rare" but also have complicated impacts on
#card properties, etc...
var _dummy_alterants_cache = {}
#alterants that only change how the card looks: refreshed within a per
#frame budget (process_pending_visual_alterants), not all in the flush frame
const VISUAL_DUMMY_ALTERANTS = ["trait_aerial"]
var _pending_visual_alterants := []

func refresh_dummy_alterants():
	for alterant in [
		"can_play_as_if_in_hand", 
		"blank_printed_text_box",
		"trait_aerial"
	]:
		if !CFScriptUtils.game_has_alterants(alterant):
			continue	
		if alterant in VISUAL_DUMMY_ALTERANTS:
			if !alterant in _pending_visual_alterants:
				_pending_visual_alterants.append(alterant)
			continue
		_refresh_dummy_alterant(alterant)

#called every frame: queued visual alterants, within the frame budget
func process_pending_visual_alterants():
	while _pending_visual_alterants:
		if !cfc.has_frame_budget("visual_alterants"):
			return
		var start_usec = OS.get_ticks_usec()
		var alterant = _pending_visual_alterants.pop_front()
		_refresh_dummy_alterant(alterant)
		cfc.spend_frame_budget("visual_alterants", OS.get_ticks_usec() - start_usec)

func _refresh_dummy_alterant(alterant):
	var before = _dummy_alterants_cache.get(alterant, null)			
	var after = get_property(alterant, 0, true)

	if ((before != null) and !after) or (after and (before == null)):
		var func_name = "refresh_alterant_" + alterant
		var result = self.call(func_name, before, after)
		if result == null:
			_dummy_alterants_cache.erase(alterant)
		else:
			_dummy_alterants_cache[alterant] = result
		#a tucked card's state depends on can_play_as_if_in_hand
		_state_exec_cache = ""
	
#"play as if it were in your hand": the card gets a copy of its hand
#scripts (all triggers: manual, interrupts, responses), moved to the state
#it is in now ("pile" for a card in a deck or discard pile, "board" for a
#card tucked under another one, e.g. Echo's Photographic Reflexes).
#The cards granting it (the sources of the can_play_as_if_in_hand
#alterant) can add their own rules to that copy with a
#"play_as_if_in_hand" section in their scripts:
#	"play_as_if_in_hand": {
#		"additional_scripts": [...], appended to each script (costs paid
#			after the regular ones, e.g. "discard Photographic Reflexes")
#		"additional_tags": [...]  added to each task but constraints
#	}
func refresh_alterant_can_play_as_if_in_hand(before, after):		
	var can_play_as_if_in_hand = after
	var _can_play_as_if_in_hand = before
	
	#newly asked to be able to play as if in hand
	if can_play_as_if_in_hand and !_can_play_as_if_in_hand:
		var subscript = {}
		var seek_state = "hand"
		var fetched_scripts = self.retrieve_scripts_by_state(seek_state)
		var new_state = get_state_exec()
		#a tucked card's state is "NONE" until it is playable (see
		#get_state_exec_no_cache): its copy runs on the board
		if is_inactive_attachment() and is_onboard():
			new_state = "board"
		if !(new_state in ["board", "pile"]):
			new_state = "pile"
		var rules = _play_as_if_in_hand_rules()
		for key in fetched_scripts:
			var fetched_script = fetched_scripts[key]
			if typeof(fetched_script) != TYPE_DICTIONARY:
				continue
			fetched_script[new_state] = _apply_play_as_if_in_hand_rules(fetched_script[seek_state], rules)
			fetched_script.erase(seek_state)
			for prefix in ["is_optional_", "condition_"]:
				if fetched_script.has(prefix + seek_state):
					fetched_script[prefix + new_state] = fetched_script[prefix + seek_state]
					fetched_script.erase(prefix + seek_state)
			subscript[key] = fetched_script
			
		return self.add_extra_script( subscript, self.get_controller_hero_id())		

	#conversely, when I was able to play as if in hand and am being asked to stop
	elif _can_play_as_if_in_hand and !can_play_as_if_in_hand:
		self.remove_extra_script(_can_play_as_if_in_hand)
		return null

#the "play_as_if_in_hand" sections of the cards that let this card be
#played as if in hand, merged. A source counted twice (two copies of a
#card granting it) adds its rules once
func _play_as_if_in_hand_rules() -> Dictionary:
	var rules = {"additional_scripts": [], "additional_tags": []}
	var alteration = get_property_and_alterants("can_play_as_if_in_hand", false, 0).get("alteration", {})
	var seen = []
	for source in alteration.get("alterants_details", {}):
		if !is_instance_valid(source) or !source.has_method("retrieve_scripts"):
			continue
		if source.canonical_id in seen:
			continue
		seen.append(source.canonical_id)
		var source_rules = source.retrieve_scripts("play_as_if_in_hand")
		rules["additional_scripts"] += source_rules.get("additional_scripts", []).duplicate(true)
		for tag in source_rules.get("additional_tags", []):
			if !tag in rules["additional_tags"]:
				rules["additional_tags"].append(tag)
	return rules

#same as ScriptingEngine.add_tags_to_tags (not referenced from here: cyclic
#dependency), tags can be a list or an if/then/else dictionary
static func _add_tags_to_tags(existing_tags, additional_tags:Array):
	match typeof(existing_tags):
		TYPE_ARRAY:
			return existing_tags + additional_tags
		TYPE_DICTIONARY:
			var result = existing_tags.duplicate(true)
			for key in ["then", "else"]:
				if existing_tags.has(key):
					result[key] = existing_tags.get(key) + additional_tags
			return result
	return additional_tags.duplicate()

func _apply_play_as_if_in_hand_rules(state_scripts, rules:Dictionary):
	if !rules["additional_scripts"] and !rules["additional_tags"]:
		return state_scripts
	match typeof(state_scripts):
		TYPE_ARRAY:
			var result = []
			for task in state_scripts:
				if typeof(task) != TYPE_DICTIONARY:
					result.append(task)
					continue
				task = task.duplicate(true)
				#a constraints task's tags are the constraints themselves
				if rules["additional_tags"] and task.get("name", "") != "constraints":
					task["tags"] = _add_tags_to_tags(task.get("tags", []), rules["additional_tags"])
				result.append(task)
			return result + rules["additional_scripts"].duplicate(true)
		TYPE_DICTIONARY:
			#a choice between several scripts: the rules apply to each of them
			var result = {}
			for key in state_scripts:
				if key in ["_rules", "macro_name"]:
					result[key] = state_scripts[key]
				else:
					result[key] = _apply_play_as_if_in_hand_rules(state_scripts[key], rules)
			return result
	return state_scripts

func refresh_alterant_blank_printed_text_box(before, after):	
	var is_altered = after
	var previous_state = before
	
	#newly asked to blank text
	if is_altered and (previous_state == null):
		var backup_properties = {}
		for keyword in cfc.TEXT_BOX_KEYWORDS:
			var value = properties.get(keyword, 0)
			if value:
				backup_properties[keyword] = value 
				properties.erase(keyword)
		return backup_properties	

	#revert properties
	elif (previous_state != null) and !is_altered:
		var backup_properties = previous_state
		for keyword in backup_properties:
			properties[keyword] = backup_properties[keyword]
		execute_scripts(self, "unblank")
		return null	

func compute_expected_scale():
	if is_flying():
		return scale
			
	return .compute_expected_scale()

#the scale without the flying animation
func compute_base_expected_scale():
	return .compute_expected_scale()

var _is_flying = 0
func is_flying():
	if !_is_flying:
		return false
	
	if !is_onboard():
		return false
	
	#graphically it's awkward to show the flying effect
	#when under another card
	if current_host_card:
		return false
	
	return true
	
func fly_animation():
	if !is_flying():
		return
	if $SpecialTween.is_active():
		return
	
	var expected_scale = .compute_expected_scale()
	match _is_flying:
		1: 
			$SpecialTween.interpolate_property(self,'scale',
					scale, Vector2(expected_scale*1.05, expected_scale*1.05), 2,
					Tween.TRANS_QUAD, Tween.EASE_IN_OUT)
			_is_flying = 2
		2:
			$SpecialTween.interpolate_property(self,'scale',
				scale, Vector2(expected_scale*1.02, expected_scale*1.02), 2,
				Tween.TRANS_QUAD, Tween.EASE_IN_OUT)
			_is_flying = 1	 
	$SpecialTween.start()
		
func stop_fly_animation():
	if !is_flying():
		return
		
	$SpecialTween.remove_all()
	var expected_scale = .compute_expected_scale()
	scale = Vector2(expected_scale, expected_scale)
	$SpecialTween.interpolate_property(self,'scale',
			scale, Vector2(expected_scale, expected_scale), 2,
			Tween.TRANS_QUAD, Tween.EASE_OUT)
	$SpecialTween.start()


func stop_extra_animations():
	if !is_flying():
		return
		
	$SpecialTween.remove_all()
	var expected_scale = .compute_expected_scale()
	scale = Vector2(expected_scale, expected_scale)

	
func refresh_alterant_trait_aerial(before, after):	
	if after and !before:
		_is_flying = 1
		return 1
	elif before and !after:
		_is_flying = 0
		stop_fly_animation()
		return null


func get_all_traits() -> Dictionary:
	if _cached_all_traits == null:
		_cached_all_traits = {}
		for trait in cfc.all_traits:
			var trait_property = "trait_" + trait
			if get_property(trait_property, 0, true):
				_cached_all_traits[trait] = true
	
	return _cached_all_traits

func considered_in_play()-> bool:
	if is_boost():
		return false
	var type = get_property("type_code", "")
	if type in ["treachery", "event"]:
		return false
	
	if is_inactive_attachment():
		return false	
		
	return true



static func is_character_type(type_code)-> bool:
	return type_code in CFConst.CHARACTER_CARD_TYPES

func is_card_type(type_code):
	var result = cfc.ov_utils.compare_string_properties({
		"type_code": type_code}, self, "type_code", "eq")	
	return result

func _stack_event_deleted(event):
	match event.get_first_task_name():
		"card_dies":
			var scripts = event.get_tasks()
			if scripts:
				var script = scripts[0]
				if script.subjects and script.subjects[0] == self:
					_died_signal_sent = false

var _died_signal_sent = false

#true if this card's current state kills it. script: the damage that is
#being checked, null for the automated check (which also applies vulnerable)
func is_lethal(script = null) -> bool:
	if get_property("cannot_leave_play", 0, true):
		return false
	var total_damage:int =  tokens.get_token_count("damage")
	var health = get_property("health", null)
	#things that don't have health cannot die
	if health == null:
		return false
	if !script:
		if get_property("vulnerable", 0, true) and (is_stunned() or is_confused()):
			return true
	return total_damage >= health

#step 4d: would the automated check kill this card now? No side effect
#beyond refreshing a stale cache, so the flow can ask it every frame
func needs_automated_death() -> bool:
	if _died_signal_sent:
		return false
	#a scheme whose defeat at 0 threat was blocked by "cannot_leave_play"
	#(a MISSION side scheme while a minion is at the mission): defeated as
	#soon as nothing blocks it
	if _scheme_defeat_blocked_by:
		if _cache_refresh_needed:
			refresh_cache()
		return is_onboard() and get_current_threat() <= 0 \
				and !get_property("cannot_leave_play", 0, true)
	#no "no damage, no death" shortcut: a character can enter play with
	#0 health (Wasp - Janet Van Dyne #13012)
	if !is_character():
		return false
	if !is_onboard():
		return false
	#a stale cache (health altered this frame) would answer differently
	#depending on whether this card's _process already ran this frame
	if _cache_refresh_needed:
		refresh_cache()
	return is_lethal()

func check_death(script = null) -> bool:
	if _died_signal_sent:
		return true
	if !script and _scheme_defeat_blocked_by:
		var blocked_by = _scheme_defeat_blocked_by
		_scheme_defeat_blocked_by = null
		if is_instance_valid(blocked_by.owner):
			check_scheme_defeat(blocked_by)
		return true
	#if no script is passed, this is an automated check (during _process), we only perform
	#it for character cards that are on the board, and with an empty stack to avoid a race condition
	if !script:
		if !is_character():
			return false
		if !is_onboard():
			return false
		if !gameData.theStack.is_idle():
			return false
	
	if !is_lethal(script):
		return false
	
	var total_damage:int =  tokens.get_token_count("damage")
	var health = get_property("health", null)
	if !script:
		#step 5: kept while 4d is new (deaths and stack_idle to watch in 2p games)
		gameData.theStack.log_flow("death", canonical_name + " (automated check)", true)
	var excess_damage = total_damage - health
	
	var tags = []
	var trigger_details = {}
	var trigger_card = self
		
	if script:
		tags = [script.script_name, "Scripted"] + script.get_property(SP.KEY_TAGS)	
		trigger_card = script.trigger_object
		trigger_details = script.trigger_details.duplicate(true)
		trigger_details["source"] = guidMaster.get_guid(script.owner)
	
		#if the damage comes from an "attack", ensure the source is properly categorized as
		#the hero (or villain) owner rather than the event card itself
		if ("attack" in tags):
			var owner = WCScriptingEngine.get_actual_action_source_from_script(script)	
			trigger_details["secondary_source"] = trigger_details["source"]
			trigger_details["source"] = guidMaster.get_guid(owner)
			trigger_details["actual_source"] = guidMaster.get_guid(owner)

	var card_dies_definition = {
		"name": "card_dies",
		"tags": tags,
		"excess_damage": excess_damage
	}
	for param in ["source", "secondary_source", "actual_source"]:
		if trigger_details.has(param):
			card_dies_definition[param] = trigger_details[param]
	#force changing the trigger here. Might not be the best idea but it's useful for UI display
	trigger_details["trigger_type"] = "card_dies"	
	trigger_details["excess_damage"] = excess_damage
	var card_dies_script:ScriptTask = ScriptTask.new(self, card_dies_definition, trigger_card, trigger_details)
	card_dies_script.set_subjects(self)
	var task_event = SimplifiedStackScript.new(card_dies_script)
	gameData.theStack.add_script(task_event)

	scripting_bus.emit_signal_on_stack("character_dies", self, card_dies_definition)
	#TODO this might need to move to another place, there are other ways a card could leave play than dying
	#a villain stage followed by a stage of the same villain does not leave
	#play: its attachments stay (e.g. Iceman's Frostbite)
	if !(is_card_type("villain") and gameData.villain_stage_continues(self)):
		scripting_bus.emit_signal_on_stack("card_leaves_play", self, {})
	
	_died_signal_sent = true
	return true
	
func get_controller_hero_id() -> int:
	return _controller_hero_id	

func get_controller_hero_card():
	return gameData.get_identity_card(_controller_hero_id)	

func get_action_character():
	var action_character = self
	if !is_character():
		action_character = get_controller_hero_card()
	return action_character	
	
func get_controller_player_network_id() -> int:
	var player_data:PlayerData = gameData.get_hero_owner(get_controller_hero_id())
	if (!player_data):
		return 0 #TODO error handling? This shouldn't happen
	return player_data.get_network_id()	
	
func get_controller_player_id() -> int:
	var player_data:PlayerData = gameData.get_hero_owner(get_controller_hero_id())
	if (!player_data):
		return 0 #TODO error handling? This shouldn't happen
	return player_data.get_id()		

func _runtime_properties_setup():
	_horizontal = self.get_property("_horizontal", false)
	
	var base_threat = self.get_property("base_threat",0)
	var base_threat_fixed = get_property("base_threat_fixed", true)
	if base_threat and !base_threat_fixed:
		base_threat *= gameData.team.size()
		properties["base_threat"] = base_threat

	var health = get_property("health",0)
	var health_per_hero = get_property("health_per_hero", false)
	if health and health_per_hero:
		health *= gameData.team.size()
		properties["health"] = health
		
	var threat = get_property("threat",0)
	var threat_fixed = get_property("threat_fixed", true)
	if threat and !threat_fixed:
		threat *= gameData.team.size()
		properties["threat"] = threat		

func get_display_name(force_canonical = false):
#	if is_faceup:
#		return 	get_translated_property("Name")
	
	var shortname =  get_translated_property("shortname")
	if !shortname:
		shortname = "---"
	return shortname

func get_duplicate(refresh_variables = true):
	var duplicate = .get_duplicate(refresh_variables)
	duplicate._hide_spinbox()
	return _duplicate

#reloads content of the card from a nw card_id
#this function reloads all properties
#and cleans up temporary variables from the older card
func load_from_card_id(card_id):
	var previous_id = canonical_id
	canonical_name = cfc.card_definitions[card_id]["Name"]
	canonical_id = card_id	

	#reload properties from new id
	properties = {}
	var read_properties = cfc.card_definitions.get(canonical_id, {})
	for property in read_properties.keys():
		# warning-ignore:return_value_discarded
		modify_property(
				property,
				read_properties[property],
				false,
				["Init"])
				
	_init_card_name()
	#force reload card art
	set_card_art(true)
	_runtime_properties_setup()
	
	_get_extra_scripts_cache = {}
	#listen to the triggers of the new id, not the previous one
	if cfc.NMAP.has("board"):
		register_signals()
	
	update_groups()
	side_icons.set_icons()
	_duplicate = null
	
	var func_return = self.execute_scripts_no_stack(self, "on_load")
	if func_return is GDScriptFunctionState && func_return.is_valid():
		yield(func_return, "completed")	
				
	CFScriptUtils.add_update_alterant_super_cache_object(self)
	scripting_bus.emit_signal("card_reloaded", self, {"before_id": previous_id })
	
func setup() -> void:
	var ingame = cfc.NMAP.has("board")
	
	if ingame:
		register_signals()
	
	.setup()
	_runtime_properties_setup()
	
	if !ingame:
		return
		
	update_groups()
	init_token_drawer()	
	position_ui_elements()
	_ready_load_from_json()
	
	gameData.connect("game_state_changed", self, "_game_state_changed")
	scripting_bus.connect("step_about_to_start", self, "_game_step_about_to_start")	
	scripting_bus.connect("round_ended", self, "_round_ended")	
	scripting_bus.connect("phase_ended", self, "_phase_ended")	
	
	
	scripting_bus.connect("card_token_modified", self, "_card_token_modified")

	scripting_bus.connect("card_moved_to_hand", self, "_card_moved")
	scripting_bus.connect("card_moved_to_pile", self, "_card_moved")
	scripting_bus.connect("card_moved_to_board", self, "_card_moved")		
	scripting_bus.connect("card_properties_modified", self, "_card_properties_modified")		

	cfc.connect("cache_cleared", self, "_cfc_cache_cleared")
	scripting_bus.connect("stack_event_deleted", self, "_stack_event_deleted")
	
	scripting_bus.connect("card_selected", self, "_window_selection_confirmed")
	scripting_bus.connect("current_playing_hero_changed", self, "_current_playing_hero_changed")
	
	attachment_mode = AttachmentMode.ATTACH_BEHIND
	
	#this prevents moving cards around. A bit annoying but avoids weird double click envents leading to a drag and drop
	disable_dragging_from_board = true	
	disable_dropping_to_cardcontainers = true


func _current_playing_hero_changed (trigger_details: Dictionary = {}):
	if CFConst.PERFORMANCE_HACKS:
		if _controller_hero_id == gameData.get_current_local_hero_id():
			set_process_recursive(true)

#		scripting_bus.emit_signal(
#				"card_properties_modified",
#				self,
#				{
#					"property_name": property,
#					"new_property_value": value,
#					"previous_property_value": previous_value,
#					"tags": tags
#				}
#		)	
func _card_properties_modified(owner_card, details):
	if owner_card == self and details.get("property_name", "") == "type_code":
		var previous_value = details.get("previous_property_value", "")
		var new_value = details.get("new_property_value", "")
		if new_value in ["villain", "leader", "minion"] and new_value != previous_value  and "emit_signal" in details["tags"]:
			scripts = SetScripts_All.get_enemy_scripts()
			instance_scripts_changed()
		update_groups()
		update_hero_groups()
	queue_refresh_cache()
		
#		scripting_bus.emit_signal(
#				"card_token_modified",
#				owner_card,
#				{SP.TRIGGER_TOKEN_NAME: token.get_token_name(),
#				SP.TRIGGER_PREV_COUNT: prev_value,
#				SP.TRIGGER_NEW_COUNT: new_value,
#				"tags": tags})
func _card_token_modified(owner_card, details):
	if owner_card != self:
		return
	if details[SP.TRIGGER_TOKEN_NAME] == "damage":
		#display_health()
		pass
	if details[SP.TRIGGER_TOKEN_NAME] == "threat":
		display_threat()

#("card_moved_to_hand",
#					self,
#					 {
#						"destination": targetHost.name,
#						"source": parentHost.name,
#						"tags": tags
#					}
#			)

func _card_moved(owner_card, details):
	if owner_card != self:
		return
	display_debug(canonical_name + " moved from " + details["source"] + " to " + details["destination"])

func display_threat():
	if !healthbar:
		return
	if get_state_exec() != "board":
		healthbar.set_visible(false)
		return

	var type_code = get_property("type_code", 0)
	if !(type_code in ["main_scheme"]):
		return

	var total_threat = get_property("threat", 0)
	if !total_threat:
		return
	var current_threat = self.tokens.get_token_count("threat")
	healthbar.set_threat(total_threat, current_threat)
	pass
	
func display_health():
	if !healthbar:
		return
	if get_state_exec() != "board":
		healthbar.set_visible(false)
		return

	var type_code = get_property("type_code", 0)
	if !(type_code in ["hero", "alter_ego", "villain", "leader"]):
		return

	var total_health = get_property("health", 0)
	if !total_health:
		return
	var total_damage = self.tokens.get_token_count("damage")
	var remaining_health = total_health-total_damage
	if remaining_health<0:
		remaining_health= 0
	healthbar.set_health(total_health, remaining_health)
	pass

func position_ui_elements():
	if _horizontal:
		#reposition the token drawer for horizontal cards
		tokens.set_is_horizontal()

func execute_before_scripts(
		trigger_card: Card = self,
		trigger: String = "manual",
		trigger_details: Dictionary = {},
		run_type := CFInt.RunType.NORMAL):
	#a duplicate (display only: focus view, pile popup) is not scripted
	if is_duplicate_of:
		return null
	return execute_scripts(trigger_card, "before_" + trigger, trigger_details, run_type) 

func _class_specific_ready():
	._class_specific_ready()
	healthbar = $Control/HealthPanel/healthbar
	info_icon = get_node("%info_icon")
	side_icons = get_node("%SideIcons")
	#deactivate collision support for performance
	if CFConst.PERFORMANCE_HACKS:
		self.monitoring = false
		$Debug.queue_free()
		$Control/ManipulationButtons.queue_free()
		buttons = null

func get_spinbox():
	if !spinbox:
		var spinbox_panel = _SPINBOX_SCENE.instance()
		$Control.add_child(spinbox_panel)
		spinbox = spinbox_panel.get_node("SpinBox")

	_show_spinbox()
	return spinbox		

func _hide_spinbox():
	if !spinbox:
		return
	spinbox.get_parent().visible = false
		
func _show_spinbox():
	if !spinbox:
		return
	spinbox.get_parent().visible = true

func _ready():
	scripting_bus.connect("scripting_event_about_to_trigger", self, "execute_before_scripts")
	cfc.connect("locale_changed", self, "_game_locale_changed")

func _game_locale_changed(new_locale):
	#force reload art
	set_card_art(true)
#
# Keyboard/Gamepad focus related functions
#
func reorganize_attachments_focus_mode():
	var previous_control:Control = self.get_focus_control()
	previous_control.focus_neighbour_left = ""
	previous_control.focus_neighbour_right = ""
	previous_control.focus_neighbour_bottom = ""
	previous_control.focus_neighbour_top = ""		
	for card in attachments:
		var control = card.get_focus_control()
		control.focus_neighbour_left = ""
		control.focus_neighbour_right = ""
		control.focus_neighbour_bottom = ""
		control.focus_neighbour_top = ""		
		if previous_control:
			#attachments are slightly below, slightly to the right of each other
			control.focus_neighbour_left = previous_control.get_path()	
			control.focus_neighbour_top = control.focus_neighbour_left			
			previous_control.focus_neighbour_right = control.get_path()
			previous_control.focus_neighbour_bottom = previous_control.focus_neighbour_right
		previous_control = control

func _on_Control_focus_entered():	
	#doing the focus thing only for non mouse inputs
	if !gamepadHandler.is_mouse_input():
		gain_focus()
	
func _on_Control_focus_exited():
	lose_focus()

func grab_focus():
	_control.grab_focus()

func get_focus_control():
	return _control

func gain_focus():
	has_focus = true
	
	#TODO this is a lame attempt to make it clearer which card is being 
	#currently selected. Doesn"t work so well tbh..
	if !gamepadHandler.is_mouse_input():
		if get_state_exec()!= "hand":
			if card_front and card_front.art:
				card_front.art.self_modulate = CFConst.FOCUS_CARD_MODULATE
				card_front.art.self_modulate.a = 1.0
	.gain_focus()
	
func lose_focus():
	has_focus = false
#	if card_front and card_front.art:
#		card_front.art.set_material(null)
	if card_front and card_front.art:
		card_front.art.self_modulate = Color(1.0,1.0,1.0,1.0)
	.lose_focus()
	
func enable_focus_mode():
	_control.focus_mode = Control.FOCUS_ALL
	set_control_mouse_filters(true)

func disable_focus_mode():
	_control.focus_mode = Control.FOCUS_NONE
	set_control_mouse_filters(false)
#
# User Interface/Input functions
#

func _class_specific_input(event) -> void:
	if event is InputEventMouseButton and not event.is_pressed():
		if targeting_arrow and targeting_arrow.is_targeting:
			if event.get_button_index() == 2: #todo have a cancel button on screen instead
				targeting_arrow.cancel_targeting()
			else:
				targeting_arrow.complete_targeting()
		if  event.get_button_index() == 1:
			# On depressed left mouse click anywhere on the board
			# We stop all attempts at dragging this card
			# We cannot do this in gui_input, because some thing
			# like the targetting arrow, will trigger dragging
			# because the click depress will not trigger on the card for some reason
			Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
			$Control.set_default_cursor_shape(Input.CURSOR_ARROW)
			cfc.card_drag_ongoing = null
	elif event is InputEvent:
		if targeting_arrow and targeting_arrow.is_targeting:
			if gamepadHandler.is_ui_accept_pressed(event):
				targeting_arrow.complete_targeting()
			elif gamepadHandler.is_ui_cancel_pressed(event):
				targeting_arrow.cancel_targeting()		

	

var _state_skipped_this_frame = false
func _class_specific_process(delta):
	
	if !CFConst.PERFORMANCE_HACKS:
		if cfc._debug and not get_parent().is_in_group("piles"):
			var stateslist = [
				"IN_HAND",
				"FOCUSED_IN_HAND",
				"MOVING_TO_CONTAINER",
				"REORGANIZING",
				"PUSHED_ASIDE",
				"DRAGGED",
				"DROPPING_TO_BOARD",
				"ON_PLAY_BOARD",
				"FOCUSED_ON_BOARD",
				"IN_PILE",
				"VIEWED_IN_PILE",
				"IN_POPUP",
				"FOCUSED_IN_POPUP",
				"VIEWPORT_FOCUS",
				"PREVIEW",
				"DECKBUILDER_GRID",
				"MOVING_TO_SPAWN_DESTINATION",
			]	
			$Debug.visible = true
			$Debug/Panel/V/id.text = "ID:  " + str(self)
			$Debug/Panel/V/state.text = "STATE: " + stateslist[state]
			$Debug/Panel/V/index.text = "INDEX: " + str(get_index())
			$Debug/Panel/V/parent.text = "PARENT: " + str(get_parent().name)

			#display traits in debug
			var traits = ""
			var separator = "/"
			for trait in cfc.all_traits:
				var value = get_property("trait_" + trait, 0, true)
				if value:
					traits += trait +"(" + str(value) +")" + separator
			$Debug/Panel/V/misc.text = "TRAITS: " + str(traits)
			$Debug.rect_scale = Vector2(2.0, 2.0)
		else:
			$Debug.visible = false	
	if _tween.is_active() and not cfc.ut: # Debug code for catch potential Tween deadlocks
		_tween_stuck_time += delta
		if _tween_stuck_time > 5 and int(fmod(_tween_stuck_time,3)) == 2 :
			print_debug("Tween Stuck for ",_tween_stuck_time,
					"seconds. Reports leftover runtime: ",_tween.get_runtime ( ))
			_tween.remove_all()
			_tween_stuck_time = 0
	else:
		_tween_stuck_time = 0
	_state_skipped_this_frame = false
	_process_card_state()
	#the state signature covers what the shadow depends on
	if !_state_skipped_this_frame:
		cfc.start_performance_tick("card: display_shadow")
		display_shadow()
		cfc.stop_performance_tick("card: display_shadow")
	pass
		

var _last_loaded_texture = ""
func reload_shadow_tex(file_name):
	if file_name == _last_loaded_texture:
		return
	_shadow.texture = load(file_name)		
	_last_loaded_texture = file_name

	
#computes the shadow, then only writes what differs: visibility, size and
#position writes trigger a redraw even with the same value
func display_shadow():
	var parent = get_parent()	
	var is_in_pile = parent and parent.is_in_group("piles")	
	if is_onboard() or (is_in_pile and self == parent.get_card(1)):
		var texture_file = "res://assets/card_backs/card_shadow.png"
		var size = _card_front_container.rect_min_size
		var offset = 3.5 / scale.x
		var alpha_modulate = 1.0		
		if highlight.visible:
			size = _card_front_container.rect_min_size + Vector2(6.0, 6.0)
			texture_file = "res://assets/card_backs/card_shadow_highlight.png"
			offset = 1.0
			
		if is_flying():
			texture_file = "res://assets/card_backs/card_shadow_far.png"
			var target_scale = .compute_expected_scale()
			var percent_diff = 100 * (scale.x - target_scale) / target_scale
			offset = 10.0 * percent_diff
			alpha_modulate = 1.0 / (percent_diff * percent_diff / 13)
		if offset < 0:
			offset = 0
			alpha_modulate = 1.0
		var offset_x = (sin(deg2rad(_control.rect_rotation)) + cos(deg2rad(_control.rect_rotation))) * offset
		var offset_y = (cos(deg2rad(_control.rect_rotation)) - sin(deg2rad(_control.rect_rotation))) * offset
		_set_shadow(true, texture_file, size, _control.rect_position + (Vector2(offset_x, offset_y)), alpha_modulate)
	elif get_state_exec() == "hand":
		var size = _card_front_container.rect_min_size + Vector2(20.0, 20.0)
		var offset = 20.0
		var alpha_modulate = 0.8
		if scale.x > 1.0:
			var multiplier = scale.x  * scale.x * scale.x 
			alpha_modulate = 0.8  / (multiplier)	
			offset *= multiplier
		var offset_x = (sin(deg2rad(_control.rect_rotation)) + cos(deg2rad(_control.rect_rotation))) * offset
		var offset_y = (cos(deg2rad(_control.rect_rotation)) - sin(deg2rad(_control.rect_rotation))) * offset
		_set_shadow(true, "res://assets/card_backs/card_shadow_far.png", size,
				_control.rect_position + (Vector2(offset_x, offset_y)), alpha_modulate)
	elif is_in_pile and !is_animating() and self == parent.get_bottom_card():
		var offset_x = 25.0 + (float(parent.get_card_count()) * 1.4)
		var offset_y =  25.0 + (float(parent.get_card_count())) * 1.3
		_set_shadow(true, "res://assets/card_backs/card_shadow_volume.png",
				_card_front_container.rect_min_size + Vector2(offset_x, offset_y),
				_control.rect_position + (Vector2(-2.0, 0)), 1.0)
	else:
		_set_shadow(false)

func _set_shadow(shadow_visible:bool, texture_file:String = "", shadow_size = null, shadow_position = null, alpha:float = 1.0):
	if _shadow.visible != shadow_visible:
		_shadow.visible = shadow_visible
	if !shadow_visible:
		return
	reload_shadow_tex(texture_file)
	if _shadow.rect_min_size != shadow_size:
		_shadow.rect_min_size = shadow_size
	if _shadow.rect_size != shadow_size:
		_shadow.rect_size = shadow_size
	if _shadow.rect_position != shadow_position:
		_shadow.rect_position = shadow_position
	if _shadow.self_modulate.a != alpha:
		_shadow.self_modulate.a = alpha
	
func _process(delta) -> void:
	if cfc.game_paused:
		return
	cfc.start_performance_tick("card: _process (wc)")
	_wc_process(delta)
	cfc.stop_performance_tick("card: _process (wc)")

func _wc_process(delta) -> void:

	var force_refresh = false
	
	#TODO there is a bug where some cards have the wrong information
	#after moving zones
	#we force refreshing the cache a few seconds after the move happened,
	#in order to make things right
	#step 4d: replaced by EAGER_CACHE_INVALIDATION (caches cleared when
	#the card changes state); this timer ran at a different point on
	#each client
	if !gameData.EAGER_CACHE_INVALIDATION:
		var current_time = Time.get_ticks_msec()
		var move_time = last_move_result.get("time", current_time)
		if (current_time - move_time > 2000) and !last_move_result.get("_forced_cache_refresh_happened", false):
			last_move_result["_forced_cache_refresh_happened"] = true
			force_refresh = true
	#/TODO	
		
	refresh_cache(force_refresh)
	if _pending_visual_alterants:
		process_pending_visual_alterants()

	if info_icon and info_icon.visible:
		info_icon.modulate.a -= delta
		if info_icon.modulate.a < 0.01:
			info_icon.visible = false

	#hints
	var hints_to_erase = []
	var stop = false
	for _hint_data in hints:
		var hint_node = _hint_data.get("hint_node", null)
		if hint_node:
			hint_node.visible = false
		
	for _hint_data in hints:
		if stop:
			break
		var hint_node = _hint_data.get("hint_node", null)
		var hint_object = _hint_data.get("hint_control", null)		
		if hint_node:
			var sound_emitted = _hint_data.get("sound_emitted", false)
			if !sound_emitted:
				_hint_data["sound_emitted"] = true
				var sound = _hint_data.get("sound", "")
				if sound:
					gameData.play_sfx(sound)
			
			hint_node.visible = true
			hint_object.modulate.a -= delta / 3
			hint_object.rect_scale += Vector2(delta *3, delta *3)
			hint_object.rect_position+= _hint_data.get("direction") * delta
		if self._is_exhausted or self._horizontal:
			hint_object.rect_rotation = -90
		var lifetime = _hint_data.get("lifetime", 0)
		lifetime -= delta
		if lifetime < 0.2 or hint_object.modulate.a <=0.2:
			stop = false
		else:
			stop = true
		if lifetime < 0 or hint_object.modulate.a <=0:
			hints_to_erase.append(_hint_data)
		_hint_data["lifetime"] = lifetime
	for data in hints_to_erase:
		$Control.remove_child(data["hint_node"])
		data["hint_node"].queue_free()
		hints.erase(data)
	hints_to_erase = []
	
	fly_animation()
	
	if (cfc.is_modal_event_ongoing()):
		return
	if (gameData.is_targeting_ongoing()):
		return
		
	display_play_highlight()	


const _INTERRUPT_ICON_SCRIPT = preload("res://src/wc/visual_cues/InterruptIcon.gd")
var _interrupt_icon = null

#CFConst.INTERRUPT_ICON above the card, centred, with a shadow, while it can
#interrupt the current event (GlobalScriptStack.set_current_interrupting_cards).
#In the card's $Control: it turns with the card (shows face down too). For
#an exhausted or horizontal card (turned by 90 degrees) it is turned back,
#centred above it (see InterruptIcon.update_layout)
func set_interrupt_icon(enabled: bool) -> void:
	if !enabled:
		if is_instance_valid(_interrupt_icon):
			_interrupt_icon.visible = false
		return
	if !is_instance_valid(_interrupt_icon):
		#loaded from the file (cached), as other icons: no import needed
		var texture = cfc.get_external_texture(CFConst.INTERRUPT_ICON.get("path", ""))
		var icon = _INTERRUPT_ICON_SCRIPT.new()
		if !icon.setup(texture):
			icon.free()
			return
		icon.card = self
		#above the cards next to this one
		icon.z_index = 100
		_interrupt_icon = icon
		_control.add_child(_interrupt_icon)
	_interrupt_icon.visible = true
	_interrupt_icon.update_layout()

#true if the card is shown turned by 90 degrees (exhausted, or horizontal)
func is_shown_sideways() -> bool:
	return _is_exhausted or _horizontal

func display_play_highlight():
	if not gameData.is_game_started():
		return

	#cost checks (~1ms each) share a per frame budget: a card whose check
	#doesn't fit keeps its current highlight until a later frame
	var can_play
	var hero_id = gameData.get_current_local_hero_id()
	if _check_play_costs_cache.get(hero_id, CFConst.CostsState.CACHE_INVALID) == CFConst.CostsState.CACHE_INVALID:
		if !cfc.has_frame_budget("cost_checks"):
			cfc.add_performance_call_count("costs: highlight check deferred (frame budget)")
			return
		var start_usec = OS.get_ticks_usec()
		can_play = check_play_costs()
		cfc.spend_frame_budget("cost_checks", OS.get_ticks_usec() - start_usec)
	else:
		can_play = check_play_costs()
	if (can_play == CFConst.CostsState.OK):
		#if modal menu is displayed we don't want to mess up those cards highlights
		var colour = can_play
		var enable_highlight = true
		if !gamepadHandler.is_mouse_input():
			colour = CFConst.CostsState.OK_NO_MOUSE
		if gameData.is_interrupt_mode():
			if self in gameData.theStack.get_allowed_interrupting_cards():
				colour = CFConst.CostsState.OK_INTERRUPT
			else:
				enable_highlight = false
		if enable_highlight:		
			set_target_highlight(colour)
			if has_focus and !gamepadHandler.is_mouse_input():
				set_target_highlight(CFConst.FOCUS_COLOUR_ACTIVE)	
		else:
			clear_highlight()		
	else:
		#pass
		clear_highlight()
		#card with focus overrides previous highlight color	
		if has_focus and !gamepadHandler.is_mouse_input():
			set_target_highlight(CFConst.FOCUS_COLOUR_INACTIVE)		

func set_target_highlight(colour):
	highlight.set_target_highlight(colour)


#flush caches and states when game state changes
func _game_state_changed(_details:Dictionary):
	queue_refresh_cache()	
	display_health()

func _cfc_cache_cleared():
	queue_refresh_cache()

func _round_ended():
	cleanup_temporary_tokens(["__used_once_per_round"])
	if is_onboard():
		if get_property("temporary", 0, true) and !get_property("not_temporary", 0, true):
			self.discard()

func _phase_ended(_card, _details):
	cleanup_temporary_tokens(["__used_once_per_phase"])

func cleanup_temporary_tokens(prefix_list:Array):
	for token_prefix in prefix_list:
		for token_name in tokens.get_all_tokens():
			if token_name.begins_with(token_prefix):
				tokens.mod_token(token_name, 0, true)


#reset some variables at new turn
func _game_step_about_to_start(_trigger_object, details:Dictionary):
	var current_step = details["step"]
	match current_step:
		CFConst.PHASE_STEP.PLAYER_TURN:
			if is_instance_valid(tokens):
				if get_property("type_code") in ["hero", "alter_ego"]:
					self.tokens.mod_token("__can_change_form", 1)
	return	
	

func get_card_back_code() -> String:
	var back_code = get_property("back_card_code")

	if !back_code:
		var type_code = get_property("type_code")	
		if type_code == "hero":
			#multiple hero modes sometimes don't have the matching back card, e.g. Ant-Man giant form
			var alter_ego_data = cfc.get_alter_ego_data(canonical_id)
			back_code = alter_ego_data["_code"]
	
	return back_code
	

#how SideIcons are laid out on this card's art: an alternate art shown
#(cfc.get_selected_alt_art) has its own _side_icons_meta, replacing the card's
func get_side_icons_meta() -> Dictionary:
	var alt_meta = cfc.get_alt_art_side_icons_meta(get_property("_code"))
	if alt_meta != null:
		return alt_meta
	return get_property("_side_icons_meta", {})

func get_art_filename(force_if_facedown: = true):
	if force_if_facedown or is_faceup:
		if cfc.get_setting("disable_card_images"):
			return ""
		var card_code = get_property("_code")
		return cfc.get_img_filename(card_code)		

	return ("res://assets/card_backs/generic_back.png")

func get_art_texture(force_if_facedown: = true):
	return cfc.get_card_texture(self, force_if_facedown)

func get_cropped_art_texture(force_if_facedown = true, force_cache_reset = false):
	return cfc.get_cropped_card_texture(self, force_if_facedown, force_cache_reset)

#the whole card image (landscape for a horizontal card)
func get_full_art_texture(force_if_facedown = true, force_cache_reset = false):
	return cfc.get_full_card_texture(self, force_if_facedown, force_cache_reset)

func set_card_art(forced=false):
	if card_front.art_filename and !forced:
		return
	var filename = get_art_filename()
	card_front.set_card_art(filename)

# Determines which play position (board, pile or hand)
# a script should look for to find card scripts
# based on the card's state.
#
# Returns either "board", "hand", "pile" or "NONE".
var _state_exec_cache := ""

func set_state(value: int) -> void:
	if state == CardState.DRAGGED:
		pass
	var prev_state = state
	
	state = value
	if prev_state != state:					
		wake_processing()
		emit_signal("state_changed", self, prev_state, state)
		
		#TODO hack refreshing cost if we hover the card, because sometimes cost gets incorrectly stuck
		if state in [CardState.FOCUSED_IN_HAND, CardState.FOCUSED_ON_BOARD]:
			refresh_cost_cache(true)
		
		_state_exec_cache = ""
		#step 4d: values computed while the card was moving (properties
		#that depend on where it is) are stale once it lands. This used to
		#be fixed by a forced refresh 2 s after each move
		if gameData.EAGER_CACHE_INVALIDATION:
			queue_refresh_cache()

func get_state_exec() -> String:
	#return get_state_exec_no_cache()
	
	# I can't cache CardState.MOVING_TO_CONTAINER:
	#I've seen cases where it keeps that state while moving between multiple places,
	#which makes the cached value stale
	
	if !_state_exec_cache or state == CardState.MOVING_TO_CONTAINER:
		 _state_exec_cache = get_state_exec_no_cache()
	return _state_exec_cache
	
func get_state_exec_no_cache() -> String:	
	var state_exec := "NONE"
	# We don't check according to the parent name
	# as that can change.
	# Might consier checking on the parent class if this gets too complicated.
	match state:
		CardState.ON_PLAY_BOARD,\
				CardState.FOCUSED_ON_BOARD,\
				CardState.DROPPING_TO_BOARD:
			# cards that have a type_code 'i.e faceup cards and facedown cards with modifiers)
			#are allowed to run scripts
			if get_property("type_code", "") and (!is_inactive_attachment() or is_playable_tucked_card()):
				state_exec = "board"
		CardState.IN_HAND,\
				CardState.FOCUSED_IN_HAND,\
				CardState.REORGANIZING,\
				CardState.PUSHED_ASIDE:
			state_exec = "hand"
		CardState.IN_POPUP,\
				CardState.FOCUSED_IN_POPUP,\
				CardState.IN_PILE,\
				CardState.VIEWED_IN_PILE:
			state_exec = "pile"
		CardState.MOVING_TO_CONTAINER:
			if get_parent() and get_parent().is_in_group("hands"):
				state_exec = "hand"
			else:
				state_exec = "pile"
	return(state_exec)

#adds our card to group names matching its type and hero owner
# e.g. "allies2" means allies belonging to hero 2
# 0 is valid and represents the villain
#the card cannot enter play: its "cannot_enter_play" property, or a name
#containing one of the scenario option "cannot_enter_play" (a campaign
#rule: Age of Apocalypse's En Sabah Nur, "Professor X cannot enter play")
func cannot_enter_play() -> bool:
	if get_property("cannot_enter_play", 0, true):
		return true
	var names = gameData.scenario.get_scenario_option("cannot_enter_play") if gameData.scenario else null
	if typeof(names) == TYPE_ARRAY:
		for name in names:
			if str(name) in canonical_name:
				return true
	return false

#the card is in the mission area (Age of Apocalypse): see CFConst.MISSION_GROUPS
func is_in_mission_area() -> bool:
	var grid = get_grid_name()
	return grid != null and str(grid).begins_with("mission_") and is_onboard()

func update_hero_groups():
	var type_code = properties.get("type_code", "")
	var secondary_type_code = properties.get("secondary_type_code", "")
		
	var all_groups:Array = CFConst.ALL_TYPE_GROUPS
	for group in all_groups:
		for i in range (gameData.team.size() + 1):
			var hero_group = group + str(i)
			if self.is_in_group(hero_group):
				self.remove_from_group(hero_group)	
	
	if is_in_mission_area():
		return
	var groups:Array = CFConst.TYPES_TO_GROUPS.get(type_code, [])
	if secondary_type_code:
		groups += CFConst.TYPES_TO_GROUPS.get(secondary_type_code, [])
		
	for group in groups:
		if group == "play_area" and !self.is_onboard():
			continue
		for i in range (gameData.team.size() + 1):
			var hero_group = group + str(i)
			if self.get_controller_hero_id() == i:
				self.add_to_group(hero_group)

func update_groups() -> void :
	var type_code = properties.get("type_code", "")
	var secondary_type_code = properties.get("secondary_type_code", "")
	
	var all_groups:Array = CFConst.ALL_TYPE_GROUPS
	for group in all_groups:
		if self.is_in_group(group):
			self.remove_from_group(group)	
			
	if is_in_mission_area():
		var mission_groups = CFConst.MISSION_GROUPS.get(type_code, ["group_mission"])
		if secondary_type_code:
			mission_groups = CFConst.MISSION_GROUPS.get(secondary_type_code, mission_groups)
		for group in mission_groups:
			self.add_to_group(group)
		return

	var groups:Array = CFConst.TYPES_TO_GROUPS.get(type_code, [])
	if secondary_type_code:
		groups += CFConst.TYPES_TO_GROUPS.get(secondary_type_code, [])
			
	for group in groups:
		if group == "play_area" and !self.is_onboard():
			continue		
		self.add_to_group(group)

func remove_attachment(card):
	attachments.erase(card)
	reorganize_attachments_focus_mode()

func attach_to_host(
			host: Card,
			is_following_previous_host = false,
			tags := ["Manual"]) -> void:
				
	var alterants_cache_refresh_needed = true
					
	if "as_boost" in tags:
		alterants_cache_refresh_needed = false
		set_is_boost(true)
	else:
		if self.is_boost():
			set_is_boost(false)
			tags+= ["force_emit_card_moved_signal", "force_emit_attached_signal"]

	if "as_inactive_attachment" in tags:
		alterants_cache_refresh_needed = true
		set_is_inactive_attachment(true)
		tags.append("disable_move_signals")
	elif is_playable_tucked_card() and host != current_host_card:
		#a tucked card playable as if in hand, attached somewhere else: it
		#was played from under Contingency Planning, it is now in play.
		#(Not any inactive attachment: loading a game attaches a tucked card
		#to its host while it is not attached yet, a villain stage change
		#moves the cards tucked under it to the new stage)
		set_is_inactive_attachment(false)

	if alterants_cache_refresh_needed:
		cfc.flush_cache()

	var old_parent = get_parent()
	var result = .attach_to_host(host, is_following_previous_host, tags)

	#a card tucked from a deck sends no move signal ("disable_move_signals"):
	#an empty deck is refilled here (Zaran tucks the last card of a deck)
	if "disable_move_signals" in tags and old_parent and old_parent != cfc.NMAP.board:
		gameData.check_empty_decks(old_parent.name.to_lower())
	
	if "facedown" in tags and is_faceup:
		set_is_faceup(false)

	#TODO Hack
	#one thing we want to ensure is that encounter cards that move away from
	#player zones are now considered to be controlled by the villain
	#this is because a lot of logic of the game for example
	#assumes that an enemy engaged with a player is "controlled" by that player,
	#while an enemy in any non player zone is controlled by the villain
	
	#current logic is that an encounter card is controlled by the same controller
	#as the host card. Not sure if this holds well
	if self.is_encounter():
		var new_controller = host.get_controller_hero_id()
		self.set_controller_hero_id(new_controller)
	
	if !result.get("moved_to_board", false):		
		if ("force_emit_card_moved_signal" in tags) and !("disable_move_signals" in tags):

			self.execute_scripts(self, "self_moved_to_board")
	
			scripting_bus.emit_signal_on_stack("card_moved_to_board",
					self,
					 {
						"destination": "others",
						"destination_grid": "",					
						"source": "as_boost",
						"source_grid": "",
						"tags": tags
					}
			)


	host.reorganize_attachments_focus_mode()
	if "as_boost" in tags:			
		set_is_faceup(false)
		
func common_post_move_scripts(new_host: String, old_host: String, _move_tags: Array) -> void:


	var moved_to_board = (new_host.to_lower() == "board")
	var moved_to_pile = !moved_to_board
	#card_leaves_play: sent by die() for a card defeated. A card leaving play
	#another way (discarded by the ally, restricted or player side scheme
	#limit, or by an effect, returned to hand...) sends it here: Abduct
	#Superhumans ("When an ally leaves play"), Cyclops, the Inhumans
	if old_host.to_lower() == "board" and !moved_to_board and !_died_signal_sent \
			and !("disable_move_signals" in _move_tags):
		scripting_bus.emit_signal_on_stack("card_leaves_play", self,
				{"source": old_host, "destination": new_host, "tags": _move_tags})
	#remove controller lock if moved out of board
	if moved_to_pile:
		_controller_hero_is_locked = false
			
	if self.canonical_name == "Advance":
		var _tmp = 1
		
	#change controller as needed
	var new_grid = get_grid_name()
	var new_hero_id = 0
	if (new_grid):
		new_hero_id = gameData.get_grid_controller_hero_id(new_grid)
	else:
		#attempt for piles/containers
		new_hero_id = gameData.get_grid_controller_hero_id(new_host)
	
	if (new_hero_id or (self.get_controller_hero_id() < 0) ): #only change if we were able to establish an owner, or if uninitialized
		self.set_controller_hero_id(new_hero_id)
		if moved_to_board:
			unlock_controller_hero_id()
	#the mission area is controlled by no player (its cards still go to
	#their owner's piles when they leave play)
	if moved_to_board and is_in_mission_area():
		self.set_controller_hero_id(0)
	#where it runs its scripts may have changed (a card moving between
	#grids keeps its state)
	_state_exec_cache = ""
	
	#kind of hack, if a card is moving to board (including from the board itself)
	# and is an encounter, we force its controller to being the villain depending on where it lands 
	if moved_to_board and !new_hero_id and self.is_encounter():
		self.set_controller_hero_id(0)
	
	#init owner once and only once, if not already done
	init_owner_hero_id(new_hero_id)

	#a player card owned by the villain (an encounter set or campaign card:
	#Mutant Genesis' Captive allies, Magneto, Jubilee) that comes into play
	#under a player's control becomes that player's card: it goes to that
	#player's piles from then on (discard, return to its owner's hand...)
	if moved_to_board and _owner_hero_id == 0 and new_hero_id > 0:
		#we use the printed properties here to avoid mistakenly taking ownership of a facedown card
		var printed_type_code = _hidden_properties.get("type_code", properties.get("type_code", ""))	
		if printed_type_code in CFConst.PLAYER_CARD_TYPES:
			_owner_hero_id = get_controller_hero_id() if get_controller_hero_id() > 0 else new_hero_id

	update_groups()
	update_hero_groups()		
	
	#display_health()
	display_threat()
	
	#cached data and flag updates for new zone
	if moved_to_board:
			if !is_faceup:
				get_card_back().start_card_back_animation()
	else:
			_is_exhausted = false
			#reset some cache data
			_died_signal_sent = false
			#if the card moves to anything else than the board
			#it loses its boost status
			set_is_boost(false) 
			set_is_inactive_attachment(false)

	if CFConst.PERFORMANCE_HACKS:
		set_process_recursive(true)
		if ! get_state_exec() in ["pile"]:
			reattach_removed_nodes()						
		else:
			detach_unused_nodes()
			

	set_is_viewed(false)
	
	#determine if this card can be selected with a controller	
	cfc.NMAP.board.update_card_focus(self, {"new_host" : new_host, "old_host": old_host} )

func detach_unused_nodes():
	if _unused_nodes_detached:
		return
	var to_remove = [tokens, healthbar.get_parent(),  info_icon]
	
	for node in _control.get_children():
		if node in to_remove:
			_removed_control_nodes.append(node)
	for node in _removed_control_nodes:
		if !is_instance_valid(node):
			continue
		_control.remove_child(node)
	
	if is_instance_valid(targeting_arrow) and !(targeting_arrow.is_targeting):	
		if self.is_a_parent_of(targeting_arrow):
			self.remove_child(targeting_arrow)	

	_unused_nodes_detached = true

func reattach_removed_nodes():
	if !_unused_nodes_detached:
		return	
	
	for node in _removed_control_nodes:
		if !is_instance_valid(node):
			continue		
		if !_control.is_a_parent_of(node):			
			_control.add_child(node)
	_removed_control_nodes = []
			
	for node in [targeting_arrow]:
		if !is_instance_valid(node):
			continue 	
		if !self.is_a_parent_of(node):
			self.add_child(node)

	_unused_nodes_detached = false

#Cards in a pile stop processing once their state and shadow are up to date
#(PERFORMANCE_HACKS): with 4 heroes, decks and discard piles are most of
#the cards, and each cost ~25 us per frame just to find out that nothing
#changed. Not while a hint animates on it, nor a card that can be played
#from its pile (ghost card).
#They are woken up (wake_processing) when they move, change state, are
#viewed or turned, get a ghost card, get a hint, and when the cards around
#them in their pile change (Pile.check_top_card: the shadows of the top
#and bottom cards depend on the pile)
func _can_sleep_in_pile() -> bool:
	if !CFConst.PERFORMANCE_HACKS:
		return false
	if state != CardState.IN_PILE or hints:
		return false
	#its targeting arrow (a child) follows the mouse in _process: an event
	#played, then tucked or put in a pile while it still picks targets
	#(See No Evil, Hear No Evil's second choice, after Echo's Watch and
	#Learn tucked it), kept a frozen arrow
	if is_instance_valid(targeting_arrow) and targeting_arrow.is_targeting:
		return false
	return !is_playable_card_state()

func wake_processing():
	if CFConst.PERFORMANCE_HACKS and !is_processing():
		set_process_recursive(true)

func set_process_recursive(value, node = self):
	if node.has_method("set_process"):
		node.set_process(value)
	if node.has_method("get_children"):
		for c in node.get_children():
			set_process_recursive(value, c)

			
#Override of the parent's
# Retrieves the value of a property. This should always be used instead of
# properties.get() as it takes into account the temp_properties_modifiers var
# and also checks for alterant scripts
func get_property(property: String, default = null, force_alterant_check = false):
	if not (properties.has(property)) and not force_alterant_check:
		return default
	
	if self.is_inactive_attachment():
		#there are a few exceptions we accept to return for inactive attachment cards
		#a tucked card playable as if in hand (Contingency Planning) needs its
		#properties to be played (cost, type...): it is still not in play,
		#board-wide checks skip inactive attachments (icons, alterants)
		if !property in ["_code", "can_play_as_if_in_hand"] and !is_playable_tucked_card():
			return default

	#a boost card is not in play: its keywords (guard, patrol, toughness...)
	#and its scheme icons (crisis, acceleration, amplify, hazard) do not
	#apply.
	if _is_boost and (property in CFConst.AUTO_KEYWORDS or property in CFConst.EXTRA_TEXT_BOX_KEYWORDS or property in CFConst.MORE_KEYWORDS):
		return default
		
	if CFConst.PERFORMANCE_HACKS:
		if !state in [
				CardState.ON_PLAY_BOARD,
				CardState.FOCUSED_ON_BOARD,
				CardState.DROPPING_TO_BOARD,
				CardState.IN_HAND,
				CardState.FOCUSED_IN_HAND,
				CardState.REORGANIZING,
				CardState.PUSHED_ASIDE,
		] and !get_ghost_card()\
		and property!= "can_play_as_if_in_hand":
			return properties.get(property, default)
	
	#hack for Haywire
	if property.begins_with("resource_"):
		if get_property("printed_resource_is_energy", 0, true):
			match property:
				"resource_energy":
					var result = 0
					for resource_type in ManaCost.RESOURCE_TEXT:
						resource_type = "resource_" + resource_type.to_lower()
						result += properties.get(resource_type)
					return result
				_:
					return 0
	
	#replace atk/thw with defense
	if property == "attack" and get_property("replace_atk_with_def", 0, true):
		return get_property("defense", default, force_alterant_check)
	if property == "thwart" and get_property("replace_thw_with_def", 0, true):
		return get_property("defense", default, force_alterant_check)	
		
	return(get_property_and_alterants(property, false, default).value)		
			


func register_signals():
	scripting_bus.unregister_card(self)
	#cards without extra scripts use their printed scripts only: what they
	#listen to is the same for every copy of the card id, computed once.
	#(Each lookup is 62 recursive walks of the script tree, plus a deep
	#copy of it in retrieve_all_scripts)
	var registrations = null
	var use_cache = extra_scripts.empty() and scripts.empty()
	#only regular cards: subclasses override retrieve_all_scripts (ghost
	#cards use their real card's scripts, game observers their own)
	if get_script().resource_path != "res://src/wc/CardTemplate.gd":
		use_cache = false
	if use_cache:
		registrations = cfc.signal_registration_cache.get(canonical_id, null)
	if registrations == null:
		var tmp_scripts = cfc.set_scripts.get(canonical_id, {}) if use_cache else retrieve_all_scripts()
		registrations = _compute_signal_registrations(tmp_scripts)
		if use_cache:
			cfc.signal_registration_cache[canonical_id] = registrations
	for registration in registrations:
		scripting_bus.register_card_signal(self, registration[0], registration[1])

#[[signal name, has interrupt or response], ...]. Read only: scripts aren't modified
static func _compute_signal_registrations(tmp_scripts) -> Array:
	var result = []
	for trigger in CFConst.OPTIONAL_SIGNALS + CFConst.NO_STACK_BY_DEFAULT_SIGNALS + CFConst.OPTIONAL_STACK_TASKS:
		if WCUtils.has_interrupt_or_response (tmp_scripts, trigger):
			result.append([trigger, true])
		else:
			if WCUtils.is_string_in_variant(tmp_scripts, trigger):
				result.append([trigger, false])
	return result
		

#Tries to play the card assuming costs aren't impossible to pay
#Also used for automated tests
func attempt_to_play(user_click:bool = false, origin_event = null):
	#don't try to activate the card if the click was the result of targeting
	if user_click:
		if gameData.is_targeting_ongoing():
			_log_click_refused("targeting ongoing")
			return false
		if gameData.manual_action_happened_too_recently():
			_log_click_refused("another action happened too recently")
			return false
		#we already sent a request and should be waiting for full resolution	

		#checked for the hero acting on an encounter card, as the action
		#will run below (_add_encounter_action_hero) and as the highlight
		#checks it (get_affordable_manual_actions). Without it, with several
		#heroes on this client, another hero could pass the check (the
		#obligation's own hero), and the action then ran for the acting
		#hero, who isn't allowed: it waited for a decision from nobody
		var authority_details = {}
		_add_encounter_action_hero(authority_details, gameData.get_current_local_hero_id())
		var interaction_authority:UserInteractionAuthority = UserInteractionAuthority.new(self, null, "manual", authority_details)
		var interaction_authorized = interaction_authority.interaction_authorized()			
		
		if !interaction_authorized:
			_log_click_refused("not authorized: " + str(interaction_authority.compute_authority().get("error", "")))
			network_request_rejected()
			return false
		if !gameData.theStack.is_player_allowed_to_click(self):
			_log_click_refused("the stack doesn't allow clicks (run mode " + str(gameData.theStack.run_mode) + ")")
			network_request_rejected()
			return false
		
		#gamedata is running some automated clicks from a previous request	
		if gameData.sequence_blocks_player_clicks():
			_log_click_refused("a sequence of automated clicks is running")
			return false

		#step 4d: a death or stack_idle is the next pick but the flow is held
		#(animation, announce): it goes first on every client
		if gameData.flow_blocks_new_action():
			_log_click_refused("the flow is held (death, stack idle)")
			return false
		
	#for manual attempts to play we only allow board or hand
	var state_exec = get_state_exec()
	if user_click and !(state_exec in ["hand", "board"]):
		_log_click_refused("card state " + state_exec + " (state " + str(state) + ")")
		return false

	if user_click:
		match state_exec:
			"hand":
				GameRecorder.add_entry(GameRecorder.ACTIONS.PLAY, canonical_id, "playing " + canonical_name)
			_:
				GameRecorder.add_entry(GameRecorder.ACTIONS.ACTIVATE, canonical_id, "activating " + canonical_name)
				

	var details = {}
	if origin_event:
		details["origin_event"] = origin_event
	#a hero's click only: forced interrupts of encounter cards also come here
	#(GlobalScriptStack.force_play_card), and must keep their controller
	#(Advanced Ultron Drone engaged with hero 1, defeated by hero 2's ally:
	#the drone comes from hero 1's deck)
	if user_click:
		_add_encounter_action_hero(details, gameData.get_current_local_hero_id())
	
	if _get_extra_scripts("manual_override"):
		return execute_scripts(self,"manual_override", details)
	
	match state_exec:
		"hand":
			#unique rule: shown on both cards, else the click seems to do
			#nothing (the cost check also refuses it, see
			#check_play_cost_refresh)
			var already_in_play = cfc.NMAP.board.unique_card_in_play(self)
			if already_in_play:
				if user_click:
					_log_click_refused("unique rule: " + already_in_play.canonical_name + " is already in play")
					self.hint("Unique!", Color8(200,50,50))
					already_in_play.hint("Unique!", Color8(200,50,50))
				return false
			if check_play_costs() == CFConst.CostsState.IMPOSSIBLE:
				return false


	cfc.card_drag_ongoing = null
	#tells gamedata that a manual action just happened
	gameData.restart_manual_action_stopwatch()
	if user_click:
		_resume_finished_hero()
		_log_click("click accepted, running its manual scripts " + to_json(details))
	return execute_scripts(self,"manual",details)

#{click} log lines: a click on a card that does nothing says why
func _log_click(message: String):
	cfc.LOG("{click} " + canonical_name + " (" + str(get_state_exec()) + "): " + message, true)

func _log_click_refused(reason: String):
	_log_click("click refused: " + reason)

#A player who clicked "finished" for this player turn and now chooses to
#play or activate a card is playing again: their hero badge goes back to
#active
func _resume_finished_hero():
	if !gameData.phaseContainer or !is_instance_valid(gameData.phaseContainer):
		return
	var hero_id = get_controller_hero_id()
	if !(hero_id in gameData.get_my_heroes()):
		hero_id = gameData.get_current_local_hero_id()
	gameData.phaseContainer.resume_finished_hero(hero_id)


func network_request_rejected():
	if info_icon:
		info_icon.visible = true
		info_icon.modulate = Color(1,1,1,1)

func find_interrupt_script(trigger_card, trigger_details):
	#select valid scripts that match the current trigger
	var event_name = trigger_details.get("event_name", "")
	
	#TODO move to config
	#attack events that are "collateral" should generally not trigger interrupts
	var is_attack_interrupt = false
	var is_thwart_interrupt = false	
	if event_name in ["attack", "attack_started"]:
		is_attack_interrupt = true
		var event_object = trigger_details.get("event_object", null)
		if is_instance_valid(event_object) and event_object.has_tag("collateral_attack"):
			return {}
	elif event_name in ["thwart", "thwart_started"]:
		is_thwart_interrupt = true
		var event_object = trigger_details.get("event_object", null)
		if is_instance_valid(event_object) and event_object.has_tag("collateral_thwart"):
			return {}			
	for trigger_name in  ["interrupt_" + event_name, "interrupt"]:
		var card_scripts = retrieve_filtered_scripts(trigger_card, trigger_name, trigger_details)
		if card_scripts:
			var state_scripts_dict = get_state_scripts_dict(card_scripts, trigger_card, trigger_details)
			var state_scripts = state_scripts_dict["state_scripts"]
			if state_scripts:
#				var meta = trigger_details.get("meta_response", {})
#				if meta:
#					is_attack_interrupt = meta.get("is_attack_filter", is_attack_interrupt)
				return {
					"card_scripts": card_scripts,
					"state_scripts": state_scripts,
					"state_exec": state_scripts_dict["state_exec"],
					"trigger": trigger_name,
					"context": {
						"is_attack_interrupt": is_attack_interrupt,
						"is_thwart_interrupt": is_thwart_interrupt						
					}
				}
	return {}

func script_breakpoint():
	var _tmp = 1
	
#returns true if this card has some ability that can interrupt
#the current action (and if hero_id is the one who can play it)
func can_interrupt(
		hero_id,
		trigger_card: WCCard = self,
		trigger_details: Dictionary = {}) -> int:
	if cfc.game_paused:
		return CFConst.CanInterrupt.NO
	# Just in case the card is displayed outside the main game
	# and somehow its script is triggered.
	if not cfc.NMAP.has('board'):
		return CFConst.CanInterrupt.NO
	
	var _debug = false
#	if canonical_name == "Molecular Acceleration" and trigger_card:
#		if trigger_details["event_name"] == "discard":
#			_debug = true

	if (_debug):
		display_debug("{interrupt} Hero:" + str(hero_id) + " Checks for " + canonical_name + " vs " + trigger_details.get("event_name") + " - " + trigger_card.canonical_name)		

	var interrupt_data = find_interrupt_script(trigger_card, trigger_details)
	if !interrupt_data:
		return CFConst.CanInterrupt.NO	
	#select valid scripts that match the current trigger
	var card_scripts = interrupt_data["card_scripts"]
	var state_scripts = interrupt_data["state_scripts"]
	
	if card_scripts.get("_breakpoint"):
		script_breakpoint()
			
	if (_debug):
		display_debug("card_scripts: " + to_json(card_scripts))

	if (_debug):
		display_debug("state_scripts: " + to_json(state_scripts))	
	if (!state_scripts):
		if (_debug):
			display_debug("no state scripts found")
		return CFConst.CanInterrupt.NO
	
	#card has potential interrupts. Last we check if I'm the player who can play them
	var may_interrupt =  CFConst.CanInterrupt.NO


	if gameData.can_hero_play_this_ability(hero_id,self):
		#TODO: "is_optional_all" should make the script optional as well
		#however this triggers a cascade of problems, because the card might not
		#be on the board while we expect it to be "clickable"
		#a solution would be to consider it as optional here,
		#but then take the proper action upstream in globalscriptstack (attempt_to_play instead of add_to_interrupters when card is not on board?)
		#for now, marking it as "must" when is_optional_all is set to true seems to "work", there are not that many cards relying on this
		#and they all seem to be ok with this being a MUST instead of a MAY
		var script_is_optional = card_scripts.get("is_optional_" + get_state_exec(), false)# or  card_scripts.get("is_optional_all", false)

		#costs, and the tasks that need a subject (a target), are checked for
		#optional interrupts and responses, and for the forced ones of a
		#player card in hand or in play: one that can't resolve (no second
		#enemy for Two-Gun Kid, no S.H.I.E.L.D. support for Nick Fury)
		#doesn't wait for the player to pass, the game moves on.
		#Not for encounter cards (their cost check runs for the hero acting
		#on them, not for their controller as force_play_card plays them)
		#nor for cards elsewhere (the cost check refuses any card that isn't
		#in hand or in play): those keep their forced interrupt
		var check_costs = script_is_optional \
				or (!is_encounter() and is_playable_card_state())
		if check_costs:
			var cost_check_params = {"state_exec": interrupt_data["state_exec"]}
			if check_play_costs_no_cache(hero_id, cost_check_params, _debug) == CFConst.CostsState.IMPOSSIBLE:
				if (_debug):
					display_debug("allowed to interrupt but can't pay cost (or no subject)")
				return CFConst.CanInterrupt.NO
		if script_is_optional:
			may_interrupt =  CFConst.CanInterrupt.MAY
		else:
			may_interrupt =  CFConst.CanInterrupt.MUST
	else:
		if (_debug):
			display_debug("not allowed to inbterrupt according to can_hero_play_this_ability")
		pass
	if (may_interrupt != CFConst.CanInterrupt.NO and canonical_name == "Spider-Man"):
		display_debug("can interrupt " + trigger_card.canonical_name + ". Details: " + to_json(trigger_details))

	if (_debug):
		display_debug("{interrupt} END OF CHECKS for " + canonical_name + " vs " + trigger_details.get("event_name") + " - " + trigger_card.canonical_name)		


	return may_interrupt


#true when this task will stop to let the player choose (see the optional
#confirmation dialog in execute_scripts): a target, or a choice among cards
#found on the board that won't close on its own (SelectionWindow selects
#everything right away when the candidates are just enough for an "equal" or
#"min" selection)
func _lets_player_back_out(script: Dictionary, trigger_card, trigger_details: Dictionary) -> bool:
	var subject = script.get(SP.KEY_SUBJECT, "")
	if subject == SP.KEY_SUBJECT_V_TARGET:
		return true
	if subject != SP.KEY_SUBJECT_V_BOARDSEEK or !script.get(SP.KEY_NEEDS_SELECTION, false):
		return false
	var task = ScriptObject.new(self, script, trigger_card, trigger_details)
	var candidates = task._boardseek_subjects(0).size()
	var selection_count = task.get_property(SP.KEY_SELECTION_COUNT)
	if !(typeof(selection_count) in [TYPE_INT, TYPE_REAL]):
		#a count computed later (per, retrieve_integer): the window should open
		return true
	match str(task.get_property(SP.KEY_SELECTION_TYPE)):
		"equal", "min":
			return candidates > int(selection_count)
		_:
			return candidates > 0

func execute_scripts_no_stack(
		trigger_card: Card = self,
		trigger: String = "manual",
		trigger_details: Dictionary = {},
		run_type := CFInt.RunType.NORMAL):
	var new_trigger_details = trigger_details
	new_trigger_details["use_stack"] = false
	return execute_scripts(trigger_card, trigger, new_trigger_details, run_type)	


func retrieve_altered_scripts(trigger: String, filters := {}):	
	var alterant_cache_key = {
		"trigger": trigger,
		"filters": filters,
	}.hash()	
	
	if _script_alter_cache.has(alterant_cache_key):
		return _script_alter_cache[alterant_cache_key]

	var scriptables_array :Array = CFScriptUtils.game_has_script_alterants(trigger).keys()
		
	#remove duplicates
	var unique:= {}
	for key in scriptables_array:
		unique[key] = true
	scriptables_array = unique.keys()
	
	var result = {}
		
	for obj in scriptables_array:
		if !is_instance_valid(obj):
			var _error = 1
			continue			
		var obj_scripts = obj.retrieve_scripts("script_alterants")
		if !obj_scripts:
			continue
		# We select which scripts to run from the card, based on it state
		var state_scripts_data =  obj.retrieve_current_state_scripts(obj_scripts)
		var state_scripts = state_scripts_data["state_scripts"]		
			
		for script in state_scripts:
			if not SP.filter_trigger(
				script,
				self,
				obj,
				{"_trigger": trigger}):
				continue
			#this card is considered a valid target for alteration by obj
			result = WCUtils.merge_dict(result, script.get("script", {}), true)
		
	result = result.get(trigger, {})
	_script_alter_cache[alterant_cache_key] = result
	return 	_script_alter_cache[alterant_cache_key]

#adds the basic thwart/attack actions to the "manual" scripts of a card
#that is an ally at runtime only (facedown with set_properties)
func _add_basic_power_actions(manual_scripts:Dictionary) -> Dictionary:
	if properties.get("type_code", "") != "ally":
		return manual_scripts
	if _hidden_properties.get("type_code", "") in ["ally", "hero"]:
		return manual_scripts
	var board = manual_scripts.get("board", {})
	if typeof(board) != TYPE_DICTIONARY:
		#a single unnamed ability: leave it alone
		return manual_scripts
	var actions = SetScripts_All.get_basic_power_actions(get_can_action("thwart"), get_can_action("attack"))
	if !actions:
		return manual_scripts
	var result = manual_scripts.duplicate(true)
	var new_board = board.duplicate(true)
	for action in actions:
		if !new_board.has(action):
			new_board[action] = actions[action]
	result["board"] = new_board
	return result

func retrieve_engine_scripts(trigger, filter) -> Dictionary:
	var result = {}	
	match trigger:
		"card_moved_to_board":
			if self.get_property("quickstrike", 0, true):
				var quickstrike_ability = {
					"trigger": "self",
					"display_name": "Quickstrike",
					"board": [
						{
							"name": "constraints",
							"is_cost": true,
							"tags": [
								"hero_form"
							]
						},
						{
							"name": "enemy_attacks_you",
							"subject": "self"
						}
					]
				}
				result = WCUtils.merge_dict(result, quickstrike_ability, true)			 		
		"self_moved_to_board":
			if self.get_property("toughness", 0, true):
				var toughness_ability = {
					"board": [
						{
							"name": "mod_tokens",
							"subject": "self",
							"modification": 1,
							"token_name":  "tough",
						},					
					]
				}
				result = WCUtils.merge_dict(result, toughness_ability, true)
			if self.get_property("teamwork", 0 ,true):
				for trait in cfc.all_traits:
					if self.get_property("teamwork_" + trait, 0 ,true):
						var teamwork_ability = {
							"board": [
								{
									"name": "conditional_script",
									"options": [
										{
											"condition": {
												"func_name": "count_cards>1",
												"func_params": {
													"subject": "boardseek",
													"subject_count": "all",
													"filter_state_seek": [
														{
															"filter_group": "group_enemies",
															"filter_properties": {
																"type_code": "minion"
															},
															"filter_properties2": {
																"trait_" + trait: 1,
																"comparison": "ge"
															}
														}
													]
												}
											},
											"nested_tasks": [
												{
													"name": "enemy_activates",
													"subject": "self"
												}
											]
										}
									]
								}
							]
						}
						result = WCUtils.merge_dict(result, teamwork_ability, true)					
	return result

func retrieve_scripts(trigger: String, filters := {}) -> Dictionary:
	if self.is_onboard() && self.get_property("blank_abilities", 0, true):
		return {}
	
	var result = .retrieve_scripts(trigger, filters)

	#a tucked card playable as if in hand (Contingency Planning): for the
	#triggers of the copy of its hand scripts, only that copy. Merged with
	#its printed scripts, its board abilities came with it (Dance with the
	#Devil's "deal 3 damage to attached enemy" ran on Contingency Planning,
	#its host, when it was played). Other keys (attach_upgrade_to_target)
	#are kept, its other triggers don't run (can_execute_scripts)
	if is_playable_tucked_card():
		var play_scripts = _play_as_if_in_hand_scripts()
		if play_scripts.has(trigger):
			result = play_scripts[trigger].duplicate(true)

	#a facedown card on the board that has been given an identity
	#(Beguiled's Enthralled minion: set_properties type_code "minion") has
	#a blank text box: its printed scripts are hidden with its properties.
	#Only the scripts given to it (enemy scripts) apply. Without this,
	#core retrieve_scripts falls back to the printed ones (Mockingbird's
	#"after enters play, stun an enemy" fired for the Enthralled minion)
	if _hidden_properties and properties.get("type_code", ""):
		result = get_instance_runtime_scripts(trigger, filters)
		#a card that became an ally this way (Black Cat minion, "treat as
		#an ally") gets the basic thwart/attack actions of allies, which
		#are otherwise only added to printed allies. Actions it was given
		#explicitly (Rogue's Karma "Controlled" minion) are kept
		if trigger == "manual":
			result = _add_basic_power_actions(result)

	if script_overrides.has(trigger):
		result = script_overrides[trigger].duplicate(true)

	#a player card in the mission area has a blank text box (Age of
	#Apocalypse: allies at the mission only count for mission attempts)
	if is_in_mission_area() and !is_encounter():
		return {}
	#while a mission side scheme is in play, an ally is played either in
	#its controller's area or at the mission
	if trigger == "manual" and get_property("type_code", "") == "ally" \
			and typeof(result.get("hand", null)) == TYPE_ARRAY and gameData.is_mission_in_play():
		result = result.duplicate(true)
		result["hand"] = {
			"Play": result["hand"],
			#tagged "to_mission": Mission Team's cost reduction
			"Play to the mission": WCUtils.add_tag_in_tasks(
				WCUtils.set_in_tasks(result["hand"].duplicate(true), "play_card", "to_mission", true), "to_mission"),
		}

	var engine_addons = retrieve_engine_scripts(trigger, filters)
	if engine_addons:
		result = WCUtils.merge_dict(result, engine_addons.duplicate(), true)
				
	if CFScriptUtils.game_has_script_alterants(trigger):
		var altered_results = retrieve_altered_scripts(trigger, filters)
		if altered_results:
			result = WCUtils.merge_dict(result, altered_results.duplicate(), true)
	
	if !result:
		return result
	
	if result.get("scripts_exist_but_not_for_your_use_case", false):
		return {}

	#Induced Panic blanks all triggered abilities
	#we mimic that by only surfacing default "game rule" abilities when a card is impacted
	#notably, alterants has to be ignored as it is not a triggered ability
	#Some other cards also "blank" a text box and we use the same logic block
	#More things we ignore when a "text box is blank" are bean counting macros
	#for now those are "once_per_phase" and "once_per_round" which add important tokens to the card,
	#but there might be more
	#Warning, I had an infinite loop in alterants engine here when calling get_property before checking for alterants
	var macro_name = result.get("macro_name", "")
	var force_even_if_blank = (macro_name in ["once_per_phase", "once_per_round"])
	var is_triggered_ability = !trigger in ["alterants"]
	if !force_even_if_blank:	
		if (is_triggered_ability and self.get_property("blank_printed_trigger_abilities", 0, true)) or self.get_property("blank_printed_text_box", 0, true):
				var found_scripts = _get_extra_scripts(trigger, filters)
				if found_scripts:
					return found_scripts
				var base_scripts = SetScripts_All.get_scripts({}, self.canonical_id)
				return base_scripts.get(trigger, {}).duplicate(true)
	return result


func retrieve_script_by_path(path:String):
	var found_scripts = get_instance_runtime_scripts()
	if !found_scripts:
		# This retrieves all the script from the card, stored in cfc
		# The seeks in them the specific trigger we're using in this
		# execution
		found_scripts = cfc.set_scripts.get(canonical_id,{}).duplicate(true)	
	found_scripts = apply_script_overrides(found_scripts)
	var nodes = path.split("/")
	for node in nodes:
		
		found_scripts = found_scripts.get(node, {})
	
	return found_scripts

#all scripts (trigger -> script) with script_overrides on top
func apply_script_overrides(all_scripts: Dictionary) -> Dictionary:
	if !script_overrides:
		return all_scripts
	var result = all_scripts.duplicate(true)
	for trigger in script_overrides:
		result[trigger] = script_overrides[trigger].duplicate(true)
	return result

func retrieve_all_scripts() -> Dictionary:
	return apply_script_overrides(.retrieve_all_scripts())

func set_script_override(trigger: String, script_definition: Dictionary) -> void:
	script_overrides[trigger] = script_definition.duplicate(true)
	instance_scripts_changed()

func remove_script_override(trigger: String) -> void:
	if !script_overrides.has(trigger):
		return
	script_overrides.erase(trigger)
	instance_scripts_changed()

func retrieve_scripts_by_state(seek_state:String):
	# The card's printed scripts (stored in cfc), with its runtime scripts
	# on top, trigger by trigger. Runtime scripts used to replace the
	# printed ones entirely: Contingency Planning tucks a card with
	# skip_attach_rule (which then put a card_moved_to_board override
	# there; it now uses script_overrides), then fetches its "*/hand"
	# scripts, which came back empty: the tucked card could not be played
	var my_scripts = cfc.set_scripts.get(canonical_id,{}).duplicate(true)
	var runtime_scripts = get_instance_runtime_scripts()
	for key in runtime_scripts:
		my_scripts[key] = runtime_scripts[key]
	my_scripts = apply_script_overrides(my_scripts)
	
	var results = {}
	for key in my_scripts:
		var subscript = my_scripts[key]
		if typeof(subscript) != TYPE_DICTIONARY:
			var _error = 1
			continue
		if subscript.has(seek_state):
			results[key] = subscript.duplicate(true)
			for other_state in ["board", "pile", "hand", ]:
				if other_state != seek_state:
					results[key].erase(other_state)
					
	
	return results

#returns true if no condition is set for a script,
#or if the condition is met in the current game state,
#false if the condition is not met
#example:
#					"condition_board":{
#						"func_name": "current_activation_status",
#						"func_params": {
#							"undefended": true
#						}
#					},	
func script_passes_condition(card_scripts, key, trigger_card, trigger_details = {}):
	if typeof(card_scripts) != TYPE_DICTIONARY:
		return true
	
	var conditions = card_scripts.get("condition_" + key, {})
	if !conditions:
		return true
	
	if typeof(conditions) == TYPE_DICTIONARY:
		conditions = [conditions]
	
	for condition in conditions: 	
		var func_name = condition.get("func_name", "")
		if !func_name:
			continue
			
		var func_params = condition.get("func_params", {})
		var check = cfc.ov_utils.dummy_func_name_run(self, trigger_card, func_name, func_params, trigger_details)
		if !check:
			return false
	return true

func retrieve_filtered_scripts(trigger_card,trigger, trigger_details):
	# I use this spot to add a breakpoint when testing script behaviour
	# especially on filters
	if _debugger_hook:
		pass

	if trigger == CFConst.SCRIPT_BREAKPOINT_TRIGGER_NAME and canonical_name == CFConst.SCRIPT_BREAKPOINT_CARD_NAME:
		pass	

	var card_scripts = retrieve_scripts(trigger)		
	# We check the trigger against the filter defined
	# If it does not match, then we don't pass any scripts for this trigger.
	if !card_scripts:
		return card_scripts

	#tmp_card_scripts here is a copy that will be modified
	#with _my_hero etc.. replaced with the appropriate value,
	#but because there are other modifciations down the line (for_each_player)
	#we need to return the unmodified one ultimately
	#this is probably going to lead to some bug eventually, but that's what works for now
	#as we can't afford to modify card_scripts here
	var tmp_card_scripts = card_scripts.duplicate(true)
	tmp_card_scripts = cfc.ov_utils.static_pre_task_prime(tmp_card_scripts,self)
		
	if not SP.filter_trigger(
			tmp_card_scripts,
			trigger_card,
			self,
			trigger_details):
		card_scripts.clear()
		return card_scripts
	
	
	#additional filter check for interrupts/responses
	var event_data = cfc.ov_utils.filter_trigger(
			trigger,
			tmp_card_scripts,
			trigger_card,
			self,
			trigger_details)
	if !event_data:
		card_scripts.clear()
		return card_scripts
	
	#TODO we write in the caller... not clean
	trigger_details["meta_response"] = event_data.get("meta", {})
		
	var to_erase = []

	for key in tmp_card_scripts:
		if !script_passes_condition(tmp_card_scripts, key, trigger_card, trigger_details):
			to_erase.append(key)
			to_erase.append("condition_" + key)		
	for key in to_erase:
		card_scripts.erase(key)
		
	return card_scripts


#a quick check fnction for performance to return early in execute_scripts
func get_potential_scripts(trigger):
	var card_scripts = retrieve_scripts(trigger)
	if !card_scripts:
		return false
	var state_scripts_data = retrieve_current_state_scripts(card_scripts)
	var state_scripts = state_scripts_data["state_scripts"]
	return state_scripts

#returns true if something is going on that prevents execution of card scripts
func script_exec_temporarily_blocked(run_type) -> bool:
	if cfc.game_paused: 
		return true
	#background cost check is awlays acceptable
	#in particular, we don't want to block/delay can_interrupt checks!
	if run_type == CFInt.RunType.BACKGROUND_COST_CHECK:
		return false
		
	if cfc.is_modal_event_ongoing():
		return true
	if gameData.is_targeting_ongoing():
		return true
		
	
	return false

#cards that are considered playable:
# cards in hand and on board
#cards that are ghost cards 
func is_playable_card_state():
	if get_state_exec()	in ["hand", "board"]:
		return true
	if _ghost_card:
		return true
	if ("_real_card" in self) and self._real_card:
		return true
	return false
	
# Executes the tasks defined in the card's scripts in order.
#
# Returns a [ScriptingEngine] object but that it not statically typed
# As it causes the parser think there's a cyclic dependency.

	# there is a bug in the original engine that will create duplicate card
	# in selectionWindow.gd. These cards should get triggered but they do
	# There has to be a better way to fix this (see their attempted fix in ScriptingBus)
	# but I'm not sure for now
func execute_scripts(
		trigger_card: Card = self,
		trigger: String = "manual",
		orig_trigger_details: Dictionary = {},
		run_type := CFInt.RunType.NORMAL):

#	if (trigger == "manual") and canonical_name == "Molecular Acceleration":# and run_type == CFInt.RunType.BACKGROUND_COST_CHECK:
#		var _tmp = 1


	if script_exec_temporarily_blocked(run_type):
		if get_parent() and !("tree_" in trigger): #dirty check to avoid crashes
			if get_potential_scripts(trigger):
				gameData.add_script_to_execute(self, trigger_card, trigger, orig_trigger_details, run_type)
			return null
		else:
			return null

	# Just in case the card is displayed outside the main game
	# and somehow its script is triggered.
	if not cfc.NMAP.has('board'):
		return null

	
	var _debug = orig_trigger_details.get("_debug", false)
			
	#temporary bug fix: prevent uninitalized cards from running scripts
	#these cards are duplicates that shouldn't exist?
	if (get_owner_hero_id() == -1):
		return null
	
	var can_i_run = can_execute_scripts()
	if typeof(can_i_run) == TYPE_BOOL:
		if !can_i_run:
			if trigger == "manual" and run_type == CFInt.RunType.NORMAL:
				_log_click("manual scripts can't run (inactive attachment)")
			return null
	else:
		if !(trigger in (can_i_run)):
			#if this trigger doesn't match, we try one above, this is for specific
			#cases where a card calls a script within another e.g. execute_scripts for a boost
			# e.g. For Whom the Bell Tolls
			# Also a sequence step this card started on itself (it could only
			# start it from a script it was allowed to run: Out for Blood's
			# "boost": sequence do_blood), and an event this card caused
			# (Out for Blood as a boost: "If that character is defeated this
			# way, repeat this effect", card_defeated whose source is the card)
			var parent_script = orig_trigger_details.get("parent_script", null)
			var parent_trigger = parent_script.trigger if parent_script else ""
			var own_sequence_step = orig_trigger_details.get("triggered_by_card", null) == self \
					and orig_trigger_details.get("additional_script_definition", {}).get("is_sequence", false)
			if !(parent_trigger in (can_i_run)) and !own_sequence_step and !is_own_event(orig_trigger_details):
				return null

	#Force execute some previously selected scripts, bypassing the rest of the process
	var exec_config = orig_trigger_details.get("exec_config", {})
	var state_scripts_dict = orig_trigger_details.get("state_scripts_dict", {})
	if state_scripts_dict:
		#erase the variables to avoid re_running them
		orig_trigger_details.erase("exec_config")
		orig_trigger_details.erase("state_scripts_dict")
		return choose_and_execute_scripts(state_scripts_dict, trigger_card, trigger, orig_trigger_details, run_type, exec_config)

	#last minute swap for hero vs alter ego reveals
	if trigger == "reveal":
		var hero_id_to_check = gameData.get_villain_current_hero_target()
		var identity_card = gameData.get_identity_card(hero_id_to_check)
		if !is_instance_valid(identity_card):
			var _error = 1
			return null
		var specific_trigger = "reveal_alter_ego" if identity_card.is_alter_ego_form() else "reveal_hero"
		var specific_reveal = cfc.set_scripts.get(canonical_id,{}).get(specific_trigger,{})
		if specific_reveal:
			trigger = specific_trigger		
				
	if _debug:
		display_debug("executing scripts :" +trigger_card.canonical_name + "-'"+ to_json(orig_trigger_details))	


	
	#if set to false we'll skip the (potential) optional confirmation
	#this is useful e.g. in interrupt mode where we have a better UI
	var show_optional_confirmation_menu = true

	var force_user_interaction_required = false
	if trigger == "manual":
		force_user_interaction_required = true
		if gameData.is_forced_interrupt_mode():
			force_user_interaction_required = false
	#A script that only one client runs (a hero's setup, run by its owner) is
	#sent to the other clients like a decision, even when it needs none.
	#Otherwise it stays local: scripts without a decision are expected to run
	#on every client, and the others never see its effect (X-23's Claws put
	#into play at setup by Laura Kinney, Captain America's Shield...)
	if orig_trigger_details.get("replicate_to_all_clients", false) and gameData.is_multiplayer_game:
		force_user_interaction_required = true

	var actual_trigger_type = trigger
	orig_trigger_details["trigger_type"] = actual_trigger_type
#	orig_trigger_details.erase("is_interrupt_or_response")
		
	#we're playing a card manually but in interrupt mode.
	#What we want to do here is play the optional triggered effect instead
	if (trigger == "manual" and gameData.is_interrupt_mode()):
		#TODO very flaky code, how to fix?
		if (canonical_name == CFConst.SCRIPT_BREAKPOINT_CARD_NAME):
			var _tmp =1
		var interrupted_event_data = gameData.theStack.get_current_interrupted_event()
		trigger_card = interrupted_event_data["event_object"].owner #this is geting gross, how to clear that?
		if (!trigger_card):
#			return null	
			trigger_card = self	
		var interrupt_script_data = find_interrupt_script(trigger_card, interrupted_event_data)
		trigger = interrupt_script_data["trigger"] if interrupt_script_data else ""
		if (!trigger):
			return null
		orig_trigger_details.merge(gameData.theStack.get_current_interrupted_event(), true)
		#network_prepaid causing trouble as usual...
		orig_trigger_details.erase("network_prepaid")
		if (!orig_trigger_details):
			return null
		orig_trigger_details["context"] = interrupt_script_data.get("context", {})
		#skip optional confirmation menu for interrupts,
		#we have a different gui signal
		if is_playable_card_state():
			show_optional_confirmation_menu = false	
		orig_trigger_details["is_interrupt_or_response"] = true


	
	if ! get_potential_scripts(trigger):
		if trigger == "manual" and run_type == CFInt.RunType.NORMAL:
			_log_click("no manual script")
			#a card at the mission: the zoomed in view of the mission area
			if is_in_mission_area():
				cfc.NMAP.board.show_mission_window()
		return null

	#from this point we work on a copy of the passed trigger_details,
	#to avoid modifying the original ones
	var trigger_details = orig_trigger_details.duplicate()

	var checksum = trigger
	if trigger_card:
		checksum += " - " + trigger_card.canonical_name
	if _debug:
		cfc.LOG("reached step 1 for: " + checksum  )	
	#var only_cost_check = is_dry_run(run_type)
		
#	var cost_check_mode = \
#		CFInt.RunType.BACKGROUND_COST_CHECK if run_type == CFInt.RunType.BACKGROUND_COST_CHECK \
#		else CFInt.RunType.COST_CHECK
	
	common_pre_execution_scripts(trigger_card, trigger, trigger_details)
	
	#select valid scripts that match the current trigger
	var card_scripts = retrieve_filtered_scripts(trigger_card, trigger, trigger_details)

	if card_scripts.get("_breakpoint"):
		script_breakpoint()	

	
	#tells the game engine to not display this event prominently to the users
	if card_scripts.get("_silent", false):
		trigger_details["_silent"] = true

	#some events explicitly tell us not to use the stack
	#these should be used cautiously and should only be ok for
	#"internal" stuff
	#at the time of writing, this is used for
	#once_per_phase, once_per_round internal token macro,
	#to ensure the tokens are added as soon as possible
	if card_scripts.has("_use_stack"):
		trigger_details["use_stack"] = card_scripts.get("_use_stack")
	
	for key in ["macro_name", "display_section"]:
		if card_scripts.has(key):
			trigger_details[key] = card_scripts[key]
	
	trigger_details["_display_name"] = card_scripts.get("display_name", trigger_details.get("_display_name", ""))

	var script_is_optional = card_scripts.get("is_optional_" + get_state_exec(), false) or  card_scripts.get("is_optional_all", false)

	show_optional_confirmation_menu = show_optional_confirmation_menu and script_is_optional		

	exec_config = {
		"show_optional_confirmation_menu" : show_optional_confirmation_menu,
		"checksum": checksum,
		"force_user_interaction_required": force_user_interaction_required
	}

	# We select which scripts to run from the card, based on it state	
	state_scripts_dict = get_state_scripts_dict(card_scripts, trigger_card, trigger_details, exec_config)

	#delete this to avoid sending "script_executed" over and over
	#trigger_details["action_name_id"] = ""
	trigger_details["action_name_id"] = card_scripts.get("action_name_id","")
	trigger_details.erase("script_executed_trigger")
	trigger_details["trigger_type"] = actual_trigger_type
		
	var rules = state_scripts_dict.get("rules", {})

	var sceng = null
	if rules.get("for_each_player", false):
		rules.erase("for_each_player")
		for i in gameData.get_team_size():
			var hero_id = i+1
			
			if rules.get("exclude_first_player", false):
				if hero_id == gameData.first_player_hero_id():
					rules.erase("exclude_first_player")
					continue
					
			var hero_triggers = trigger_details.duplicate()
			hero_triggers["override_hero_id"] = hero_id
			hero_triggers["state_scripts_dict"] = state_scripts_dict.duplicate()
			hero_triggers["exec_config"] = exec_config.duplicate()
			gameData.add_script_to_execute(self, trigger_card, trigger, hero_triggers, run_type)
		#kickstart the process to return a sceng object if possible
		gameData.execute_priority_scripts()	
	else:	
		sceng = choose_and_execute_scripts(state_scripts_dict, trigger_card, trigger, trigger_details, run_type, exec_config)
		if sceng is GDScriptFunctionState: # Still working.
			if !trigger in ["manual", "manual_override"]:
				var origin_event = trigger_details.get("origin_event", null)
				gameData.theAnnouncer.choices_menu(self, trigger, origin_event, cfc.get_modal_menu())			
			
			sceng = yield(sceng, "completed")
	return sceng
	
func choose_and_execute_scripts(state_scripts_dict, trigger_card, trigger, trigger_details, run_type, exec_config = {}):	
	var state_scripts = state_scripts_dict["state_scripts"]
	var was_choice = state_scripts_dict.get("was_choice", false)
	if !state_scripts and !was_choice:
		return null
		
	var rules = state_scripts_dict.get("rules", {})



	var show_optional_confirmation_menu = exec_config.get("show_optional_confirmation_menu", false)
	var checksum = exec_config.get("checksum", "")
	var force_user_interaction_required = exec_config.get("force_user_interaction_required", false)	
	#Check if this script is exected from remote (another online player has been paying for the cost)
	var is_network_call = trigger_details.has("network_prepaid") #TODO MOVE OUTSIDE OF Core
	var origin_event = trigger_details.get("origin_event", null)
	
	#semaphores
	cfc.add_ongoing_process(self, "core_execute_scripts")
	
	var action_name = state_scripts_dict["action_name"]


	var _debug = trigger_details.get("_debug", false)

	var interaction_authority:UserInteractionAuthority = UserInteractionAuthority.new(self, trigger_card, trigger, trigger_details, run_type)
	var interaction_authorized = interaction_authority.interaction_authorized()	
	var authorized_heroes = interaction_authority.expected_hero_ids()
	#decision slot reserved by this script, if it needs a decision (see GlobalScriptStack).
	#Already set when this is a decision that was deferred and now resumes
	var decision_slot = exec_config.get("resumed_decision_slot", -1)
	if is_network_call and run_type != CFInt.RunType.BACKGROUND_COST_CHECK:
		gameData.theStack.log_decision_path(checksum, trigger, "runs as already paid (network_prepaid in its trigger details)", interaction_authorized)
	if _debug:
		cfc.LOG("reached step 2 for: " + checksum + ". InteractionAuthority says " + to_json(interaction_authority.compute_authority())  )

	#A multiple choice is decided by one client only. The options were filtered
	#down to the ones this client can pay for, and that filter can give a
	#different result on each client, so the other clients neither filter nor
	#pick anything themselves: they wait for the decision, even when only one
	#option (or none) is left on their side.
	if was_choice and run_type != CFInt.RunType.BACKGROUND_COST_CHECK and !is_network_call \
			and gameData.theStack.is_decision_slot_candidate(trigger, trigger_details):
		if decision_slot < 1:
			decision_slot = gameData.theStack.reserve_decision_slot(checksum, "choice", interaction_authorized)
		if !interaction_authorized:
			gameData.theStack.set_pending_network_interaction(interaction_authority, checksum, "not authorized to multiple choice (" + str(trigger) + ")")
			cfc.remove_ongoing_process(self, "core_execute_scripts")
			return null
		if gameData.theStack.should_defer_decision(exec_config):
			gameData.theStack.defer_decision(self, [state_scripts_dict, trigger_card, trigger, trigger_details, run_type, exec_config], decision_slot, checksum, "choice")
			cfc.remove_ongoing_process(self, "core_execute_scripts")
			return null
		if !state_scripts:
			#no option can be paid: nothing will be sent, but the others are waiting
			gameData.theStack.resume_operations_to_all(checksum, decision_slot)
			cfc.remove_ongoing_process(self, "core_execute_scripts")
			return null
		if typeof(state_scripts) != TYPE_DICTIONARY:
			#a single option left was picked automatically: it is still sent
			#to everyone, as if the player had picked it
			force_user_interaction_required = true
	if !state_scripts:
		if trigger == "manual" and run_type == CFInt.RunType.NORMAL:
			_log_click("no manual script for state " + get_state_exec() + " (filtered out)")
		cfc.remove_ongoing_process(self, "core_execute_scripts")
		return null
	

	#choose interacting hero based on authorized information and current player
	#todo this might need to move somewhere else?	
	var interacting_hero
	if gameData.get_current_local_hero_id() in authorized_heroes:
		interacting_hero = gameData.get_current_local_hero_id()
	else:
		var found = false
		for id in authorized_heroes:
			if id in gameData.get_my_heroes():
				found = true
				interacting_hero = id
				break
		if !found:
			interacting_hero = authorized_heroes[0]

	# Here we check for confirmation of optional trigger effects
	# There should be an SP.KEY_IS_OPTIONAL definition per state
	# E.g. if board scripts are optional, but hand scripts are not
	# Then you'd include an "is_optional_board" key at the same level as "board"
	# Here we check for confirmation of optional trigger effects
	# There should be an SP.KEY_IS_OPTIONAL definition per state
	# E.g. if board scripts are optional, but hand scripts are not
	# Then you'd include an "is_optional_board" key at the same level as "board"

	#The yes/no dialog is skipped when the player gets another chance to back
	#out: a target, or a choice window that will really open. A choice among
	#cards on the board closes on its own when there are just enough
	#candidates (Web of Life and Destiny: "choose a player", one player in a
	#solo game): the dialog is then the only barrier. A boardseek without a
	#choice never opens a window
	if show_optional_confirmation_menu:
		if typeof(state_scripts) == TYPE_ARRAY:
			for script in state_scripts:
				if typeof(script) != TYPE_DICTIONARY:
					continue
				if _lets_player_back_out(script, trigger_card, trigger_details):
					show_optional_confirmation_menu = false
					break
	if show_optional_confirmation_menu and !is_network_call:
		if run_type == CFInt.RunType.BACKGROUND_COST_CHECK:
			pass
		else:
			var is_slot_candidate = gameData.theStack.is_decision_slot_candidate(trigger, trigger_details)
			if is_slot_candidate and decision_slot < 1:
				decision_slot = gameData.theStack.reserve_decision_slot(checksum, "dialog", interaction_authorized)
			if !interaction_authorized:
				cfc.remove_ongoing_process(self, "core_execute_scripts")
				gameData.theStack.set_pending_network_interaction(interaction_authority, checksum, "pending interaction because of optional dialog")		
				return null
			if is_slot_candidate and gameData.theStack.should_defer_decision(exec_config):
				gameData.theStack.defer_decision(self, [state_scripts_dict, trigger_card, trigger, trigger_details, run_type, exec_config], decision_slot, checksum, "dialog")
				cfc.remove_ongoing_process(self, "core_execute_scripts")
				return null

			gameData.select_current_playing_hero(interacting_hero)
			force_user_interaction_required = true	
			
			var confirm_return = cfc.ov_utils.confirm(
				self,
				{
					"is_optional_" + get_state_exec() : true,
					"announcer_data": {
						"origin_event": origin_event,
						"interacting_hero": interacting_hero
					}
				},
				canonical_name,
				trigger,
				get_state_exec())
			if confirm_return is GDScriptFunctionState: # Still working.			
				confirm_return = yield(confirm_return, "completed")
				# If the player chooses not to play an optional cost
				# We consider the whole cost dry run unsuccesful
				if not confirm_return:
					if origin_event and trigger_details.get("is_interrupt_or_response", false):
						gameData.theStack.pass_interrupt_for_card(origin_event, self)
					gameData.theStack.resume_operations_to_all(checksum, decision_slot)
					state_scripts = []
	
	# If the state_scripts return a dictionary entry
	# it means it's a multiple choice between two scripts
	if typeof(state_scripts) == TYPE_DICTIONARY:	
		var selected_key = ""
		if run_type == CFInt.RunType.BACKGROUND_COST_CHECK:
			selected_key = state_scripts.keys()[0]
			#TODO need to help check costs here as well?
		else:
			if decision_slot < 1 and gameData.theStack.is_decision_slot_candidate(trigger, trigger_details):
				decision_slot = gameData.theStack.reserve_decision_slot(checksum, "choice", interaction_authorized)
			if !interaction_authorized:
				gameData.theStack.set_pending_network_interaction(interaction_authority, checksum, "not authorized to multiple choice " + to_json(state_scripts))
				cfc.remove_ongoing_process(self, "core_execute_scripts")
				return null	
			force_user_interaction_required = true				
			gameData.select_current_playing_hero(interacting_hero)
			cfc.game_paused = true
			
			#enrich display title as needed
			var msg_suffixes = rules.get("choice_msg_suffix", [])
			if typeof(msg_suffixes) == TYPE_STRING:
				msg_suffixes = [msg_suffixes]
			var msg_suffix = ""	
			if msg_suffixes:
				for msg_fragment in msg_suffixes:
					msg_suffix += compute_message_fragment(msg_fragment, trigger_details)
			var title_reference = WCUtils.get_translated_property(canonical_id, "Name")
			if msg_suffix:
				title_reference += " " + msg_suffix
				
			var choices_menu = _CARD_CHOICES_SCENE.instance()
			cfc.add_modal_menu(choices_menu)
			choices_menu.prep(title_reference,state_scripts, rules)
#			if trigger != "manual":
#				gameData.theAnnouncer.choices_menu(self, origin_event, choices_menu, interacting_hero)			
			# We have to wait until the player has finished selecting an option
			yield(choices_menu,"id_pressed")
			# If the player just closed the pop-up without choosing
			# an option, we don't execute anything
			selected_key = choices_menu.selected_key if choices_menu.id_selected else ""
			# Garbage cleanup
			cfc.remove_modal_menu(choices_menu)
			choices_menu.queue_free()
			cfc.game_paused = false
			if !selected_key:
				gameData.theStack.resume_operations_to_all(checksum, decision_slot)
		if selected_key:
			state_scripts = state_scripts[selected_key]
			action_name = selected_key
			trigger_details["action_name_id"] = action_name.to_lower().replace(" ", "_")
		else: 
			state_scripts = []

	# To avoid unnecessary operations
	# we evoke the ScriptingEngine only if we have something to execute
	# We do not statically type it as this causes a circular reference
	var sceng = null
	var shortname = properties.get("shortname", canonical_name)
	if len(state_scripts):
		if ! trigger_details.get("action_name_id", ""):
			trigger_details["action_name_id"] = action_name
		if action_name:
			action_name = shortname + "(" + action_name + ")"
		else:
			action_name = shortname
		action_name = action_name + " - " + trigger
		action_name =  trigger_details.get("_display_name", action_name) #override		
		
		var next_step_config = {
			"trigger": trigger,
			"checksum": checksum,
			"rules": rules,
			"action_name": action_name,
			"force_user_interaction_required": force_user_interaction_required,
			"interaction_authority": interaction_authority,
			"decision_slot": decision_slot,
		}
		sceng = execute_chosen_script(state_scripts, trigger_card, trigger_details, run_type, next_step_config)
		if sceng is GDScriptFunctionState && sceng.is_valid():		
			yield(sceng,"completed")
		
	cfc.remove_ongoing_process(self, "core_execute_scripts")	
	emit_signal("scripts_executed", self, sceng, trigger)
	return(sceng)

func execute_chosen_script(state_scripts, trigger_card,  trigger_details, run_type, exec_config: = {} ):
	var sceng = null
	is_executing_scripts = true

	var rules = exec_config.get("rules",{})
	var trigger = exec_config.get("trigger", "")
	var checksum = exec_config.get("checksum", "")
	var action_name = exec_config.get("action_name", "")
	var force_user_interaction_required = exec_config.get("force_user_interaction_required", false)
	var interaction_authority = exec_config.get("interaction_authority", null)
	
	var cost_check_mode = \
		CFInt.RunType.BACKGROUND_COST_CHECK if run_type == CFInt.RunType.BACKGROUND_COST_CHECK \
		else CFInt.RunType.COST_CHECK

	#Check if this script is exected from remote (another online player has been paying for the cost)
	var is_network_call = trigger_details.has("network_prepaid") #TODO MOVE OUTSIDE OF Core

	var only_cost_check = is_dry_run(run_type)

	#if optional tags are passed, merge them with this invocation
	if trigger_details.has("additional_tags"):
		var tags = trigger_details["additional_tags"]
		for t in state_scripts:
			t["tags"] = t.get("tags", []) + tags

	if trigger_details.has("additional_script_definition"):
		var additional_def = trigger_details["additional_script_definition"]
		for t in state_scripts:
			for def in additional_def:
				t[def] = additional_def[def]
			
	# This evocation of the ScriptingEngine, checks the card for
	# cost-defined tasks, and performs a dry-run on them
	# to ascertain whether they can all be paid,
	# before executing the card script.
	sceng = cfc.scripting_engine.new(
			state_scripts,
			self,
			trigger_card,
			trigger_details)

	sceng.add_rules(rules)				

	#decision slot: reserved earlier by a dialog or a choice, or by the first
	#task that needs a target or a selection (never for dry runs)
	sceng.decision_checksum = checksum
	sceng.decision_slot = exec_config.get("decision_slot", -1)
	sceng.decision_slots_allowed = !is_network_call and !only_cost_check \
			and gameData.theStack.is_decision_slot_candidate(trigger, trigger_details)
			
	common_pre_run(sceng)
	
	# 1) Client A selects payments for ability locally
	# In case the script involves targetting, we need to wait on further
	# execution until targetting has completed
	var sceng_return = sceng.execute(cost_check_mode)
	#if not sceng.all_tasks_completed:
	if sceng_return is GDScriptFunctionState && sceng_return.is_valid():		
		yield(sceng_return,"completed")
	
	# If the dry-run of the ScriptingEngine returns that all
	# costs can be paid, then we proceed with the actual run
	# we add the script to the server stack for execution
	if (!is_network_call and not only_cost_check):
		if trigger == "manual" and run_type == CFInt.RunType.NORMAL:
			if sceng.user_interaction_status == CFConst.USER_INTERACTION_STATUS.NOK_UNAUTHORIZED_USER:
				_log_click("not authorized to pay the cost")
			elif !(sceng.can_all_costs_be_paid or sceng.has_else_condition()):
				_log_click("costs can't be paid")
		if sceng.user_interaction_status == CFConst.USER_INTERACTION_STATUS.NOK_UNAUTHORIZED_USER:
			gameData.theStack.set_pending_network_interaction(interaction_authority,  checksum, "not authorized to pay cost")
			cfc.remove_ongoing_process(self, "core_execute_scripts")
			return sceng			
		if (sceng.can_all_costs_be_paid or sceng.has_else_condition()):
			#1.5) We run the script in "prime" mode again to choose targets
			# for all tasks that aren't costs but still need targets
			# (is_cost = false and needs_subject = false)
			sceng_return = sceng.execute(CFInt.RunType.PRIME_ONLY)
			#if not sceng.all_tasks_completed:
			if sceng_return is GDScriptFunctionState && sceng_return.is_valid():				
				yield(sceng_return,"completed")
			
			if sceng.user_interaction_status == CFConst.USER_INTERACTION_STATUS.NOK_UNAUTHORIZED_USER:
				gameData.theStack.set_pending_network_interaction(interaction_authority, checksum, "not authorized to prime")
				cfc.remove_ongoing_process(self, "core_execute_scripts")
				return sceng
			if sceng.user_interaction_status == CFConst.USER_INTERACTION_STATUS.DONE_INTERACTION_NOT_REQUIRED:
				if force_user_interaction_required:
					sceng.user_interaction_status = CFConst.USER_INTERACTION_STATUS.DONE_AUTHORIZED_USER
			
			
			# 2) Once done with payment, Client A sends ability + payment information to all clients (including itself)
			# 3) That data is added to all clients stacks

			if sceng.decision_slots_allowed and sceng.decision_slot < 1 and interaction_authority \
					and !interaction_authority.interaction_authorized():
				gameData.theStack.log_decision_path(checksum, trigger, "ran on the waiting side without reaching a decision (" + str(sceng.user_interaction_status) + ")", false)
			if trigger_details.get("use_stack", true):
				var func_return = add_script_to_stack(sceng, run_type, trigger, trigger_details, action_name, checksum)
				while func_return is GDScriptFunctionState && func_return.is_valid():
					func_return = func_return.resume()
			else:
				sceng_return = sceng.execute(run_type)
				while sceng_return is GDScriptFunctionState && sceng_return.is_valid():
					sceng_return = sceng_return.resume()	

		else:
			#A decision that ends here (payment cancelled or impossible) sends
			#nothing else, but the other clients reached the same decision and
			#are waiting for it: release them as a declined decision would
			#(test_2p_nebula_gamora_clobber: the waiting client stayed in
			#PENDING_USER_INTERACTION and Clobber never returned to hand)
			if sceng.decision_slot > 0:
				gameData.theStack.resume_operations_to_all(checksum, sceng.decision_slot)
			#cleanup after cost failure
			if sceng and sceng.network_prepaid:
				for prepaid_data in sceng.network_prepaid:
					var prepaid_subjects = prepaid_data["subjects"]
					for card in prepaid_subjects:
						if card as Card:
							card.remove_resource_lock()
							card.tokens.remove_resource_lock()
	is_executing_scripts = false
	return sceng

func add_script_to_stack(sceng, run_type, trigger, trigger_details, action_name, checksum):
	gameData.theStack.create_and_add_script(sceng, run_type, trigger, trigger_details, action_name, checksum) 
	
	return


# A signal for whenever the player clicks on a card
func _on_Card_gui_input(event) -> void:
	if !cfc.NMAP.has("board"):
		return
	
	if cfc.game_paused:
		if event is InputEventMouseButton and event.is_pressed():
			_log_click_refused("game paused")
		return

	#a click on an overlay (pile popup, StackEventDisplay) that reached this
	#card drawn behind it: no card is focused there (MousePointer skips the
	#cards hidden by an overlay), the click isn't for this card
	if event is InputEventMouseButton:
		var mouse_pointer = cfc.NMAP.board.mouse_pointer
		if !mouse_pointer.current_focused_card \
				and mouse_pointer.is_card_hidden_by_overlay(self):
			if event.is_pressed():
				_log_click_refused("hidden by an overlay")
			return

	cfc.add_ongoing_process(self, "_on_Card_gui_input_" + canonical_name)

	if event is InputEventMouseButton:	
		# because of https://github.com/godotengine/godot/issues/44138
		# we need to double check that the card which is receiving the
		# gui input, is actually the one with the highest index.
		# We use our mouse pointer which is tracking this info.
		if event.is_pressed() and event.get_button_index() == 1 \
				and self == cfc.NMAP.board.mouse_pointer.current_focused_card \
				and (are_hovered_manipulation_buttons() or tokens.are_hovered()):
			_log_click("click on the card's buttons or tokens, not on the card")
		if cfc.NMAP.board.mouse_pointer.current_focused_card \
				and self != cfc.NMAP.board.mouse_pointer.current_focused_card:
			if event.is_pressed():
				_log_click("click passed on to the focused card " + cfc.NMAP.board.mouse_pointer.current_focused_card.canonical_name)
			cfc.NMAP.board.mouse_pointer.current_focused_card._on_Card_gui_input(event)
		# If the player left clicks, we need to see if it's a double-click
		# or a long click
		elif event.is_pressed() \
				and event.get_button_index() == 1 \
				and not are_hovered_manipulation_buttons() \
				and not tokens.are_hovered():

			if event.doubleclick and (get_state_exec() == "hand"):
				attempt_to_play(true)
			# If it's a long click it might be because
			# they want to drag the card

			if state in [CardState.FOCUSED_IN_HAND]:
				# But first we check if the player does a long-press.
				# We don't want to start dragging the card immediately.
				cfc.card_drag_ongoing = self
				# We need to wait a bit to make sure the other card has a chance
				# to go through their scripts
				yield(get_tree().create_timer(0.1), "timeout")
				# If this variable is still set to true,
				# it means the mouse-button is still pressed
				# We also check if another card is already selected for dragging,
				# to prevent from picking 2 cards at the same time.
				if cfc.card_drag_ongoing == self:
					if state == CardState.FOCUSED_IN_HAND\
							and  _has_targeting_cost_hand_script()\
							and check_play_costs() != CFConst.CostsState.IMPOSSIBLE:
						cfc.card_drag_ongoing = null
						var _sceng = execute_scripts()
					elif state == CardState.FOCUSED_IN_HAND\
							and (disable_dragging_from_hand
							or check_play_costs() == CFConst.CostsState.IMPOSSIBLE):
						cfc.card_drag_ongoing = null
					elif state == CardState.FOCUSED_ON_BOARD \
							and disable_dragging_from_board:
						cfc.card_drag_ongoing = null
					elif state == CardState.FOCUSED_IN_POPUP \
							and disable_dragging_from_pile:
						cfc.card_drag_ongoing = null
					else:
						# While the mouse is kept pressed, we tell the engine
						# that a card is being dragged
						_start_dragging(event.position)
		# If the mouse button was released we drop the dragged card
		# This also means a card clicked once won't try to immediately drag
		elif not event.is_pressed() and event.get_button_index() == 1:
			Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
			$Control.set_default_cursor_shape(Input.CURSOR_ARROW)
			cfc.card_drag_ongoing = null
			match state:
				CardState.DRAGGED:
					# if the card was being dragged, it's index is very high
					# to always draw above other objects
					# We need to reset it to the default of 0
					z_index = CFConst.Z_INDEX_BOARD_CARDS_NORMAL
					for attachment in self.attachments:
						attachment.z_index = CFConst.Z_INDEX_BOARD_CARDS_NORMAL

					var destination = cfc.NMAP.board
					if potential_container:
						destination = potential_container
						potential_container.highlight.set_highlight(false)

					#TODO
					#NOTE ERWAN
					#Modified here so that drag to board mimics the effect of a double click	
					var parentHost = get_parent()
					if (destination == cfc.NMAP.board) and (parentHost.is_in_group("hands")):
						move_to(parentHost)
						attempt_to_play(true)
					else :	
						move_to(destination)
					_focus_completed = false
				_:
					if state != CardState.FOCUSED_IN_HAND:
						attempt_to_play(true)
		else:
			_process_more_card_inputs(event)
	elif event is InputEvent:
		if event.is_action_pressed("ui_accept"):
			attempt_to_play(true)
			
	cfc.remove_ongoing_process(self, "_on_Card_gui_input_"  + canonical_name)	

func compute_message_fragment(message_data, trigger_details):
	var script = trigger_details.get("event_object", null)
	match typeof(message_data):
		TYPE_STRING:
			if message_data.begins_with("trigger_details_"):
				var property = message_data.replace("trigger_details_", "")
				return str(trigger_details.get(property))				
			return message_data
		TYPE_INT, TYPE_REAL:
			return str(message_data)
		TYPE_DICTIONARY:
			var func_name = message_data.get("func_name", "")
			var func_params = message_data.get("func_params", "")
			var result = self.call(func_name, func_params, script)
			return str(result)
# Game specific code and/or shortcuts
func readyme(toggle := false,
			start_tween := true,
			check := false,
			tags := ["Manual"]) :
	
	if get_property("cannot_ready", 0, true):
		return CFConst.ReturnCode.FAILED
	
	if current_host_card and (is_inactive_attachment() or !is_faceup):
		#we won't ready inactive/facedown attachments
		#this is a cosmetic thing to avoid them switching to 90 degrees at the beginning of phase
		return CFConst.ReturnCode.FAILED
	
	var rot = 0
	if CFConst.OPTIONS.get("enable_fuzzy_rotations", false):
		if (is_exhausted()):			
			rot = randi() % 11 - 5
			tags = tags + ["force"]
	
	if !check :
		_set_target_rotation(rot)
		
	if 	!is_exhausted()	and not toggle:
		return CFConst.ReturnCode.OK		
			
	var retcode = set_card_rotation(rot, toggle, start_tween, check, tags)
	if !check and retcode != CFConst.ReturnCode.FAILED:
		var before = _is_exhausted
		_is_exhausted = false
		if before:
			scripting_bus.emit_signal_on_stack("card_readied", self, {})
	return retcode
	
func exhaustme(toggle := false,
			start_tween := true,
			check := false,
			tags := ["Manual"]) :

	if get_property("cannot_exhaust", 0, true):
		if check:
			cant_pay_cost_report("exhaust", "card cannot be exhausted")
		return CFConst.ReturnCode.FAILED
				
	var rot = 90	
	if CFConst.OPTIONS.get("enable_fuzzy_rotations",false):
		if (!is_exhausted()):			
			rot = randi() % 16 + 80
			tags = tags + ["force"]
	
	if !check:
		_set_target_rotation(rot)
			
	if 	(is_exhausted() or get_cost_context("exhausted"))	and not toggle:
		if check:
			cant_pay_cost_report("exhaust", "card already exhausted")		
		return CFConst.ReturnCode.OK		
					
	var retcode = set_card_rotation(rot, toggle, start_tween, check, tags)
	if retcode == CFConst.ReturnCode.FAILED:
		if check:
			cant_pay_cost_report("exhaust", "rotation error??")			
	else:
		if check:
			set_cost_context("exhausted", true)
		else:
			_is_exhausted = true
			scripting_bus.emit_signal_on_stack("card_exhausted", self, {})
	return retcode	
	
func add_threat(threat : int):
	tokens.mod_token("threat",threat)

func get_current_threat():
	return tokens.get_token_count("threat")

#the threat removal whose scheme defeat "cannot_leave_play" blocked: the
#automated check defeats the scheme once nothing blocks it (still at 0)
var _scheme_defeat_blocked_by = null

func check_scheme_defeat(script):
	if get_current_threat() <= 0:
	#card.die(script)
		if get_property("cannot_leave_play", 0, true):
			_scheme_defeat_blocked_by = script
			return
		_scheme_defeat_blocked_by = null

		if get_property("permanent", 0):
			var set_code = get_property("card_set_code", "")
			var owner_set_code = script.owner.get_property("card_set_code", "")
			if set_code != owner_set_code:
				return 

		var tags = script.get_property(SP.KEY_TAGS)
		var trigger_details = script.trigger_details.duplicate(true)
		trigger_details["source"] = guidMaster.get_guid(script.owner)
				
		#if the threat removal comes from a "thwart", ensure the source is properly categorized as
		#the character owner rather than the event card itself
		if ("thwart" in tags):
			var owner = WCScriptingEngine.get_actual_action_source_from_script(script)	
			trigger_details["secondary_source"] = trigger_details["source"]
			trigger_details["source"] = guidMaster.get_guid(owner)
			trigger_details["actual_source"] = guidMaster.get_guid(owner)
		#a player card removing threat without thwarting (Foggy Nelson's
		#Alter-Ego Action): the actual source is still the character or
		#identity behind it ("after an Attorney character or support defeats
		#a side scheme", Nelson and Murdock: no actual_source, no response).
		#Replaces one that came with the trigger (a response to an attack)
		elif is_instance_valid(script.owner) and script.owner.is_player_card():
			var owner = WCScriptingEngine.get_actual_action_source_from_script(script)
			if owner:
				trigger_details["actual_source"] = guidMaster.get_guid(owner)
			
		var card_dies_definition = {
			"name": "card_dies",
			"tags": ["remove_threat", "Scripted"] + tags
		}
		
		for param in ["source", "secondary_source", "actual_source"]:
			if trigger_details.has(param):
				card_dies_definition[param] = trigger_details[param]
			
		var card_dies_script:ScriptTask = ScriptTask.new(self, card_dies_definition, script.trigger_object, trigger_details)
		card_dies_script.set_subjects(self)

		var task_event = SimplifiedStackScript.new( card_dies_script)
		gameData.theStack.add_script(task_event)


func is_threat_removal_blocked(script = null):
	var token_name = "threat"
	var current_tokens = tokens.get_token_count(token_name)	
	if current_tokens == 0:
		#not technically true but we don't "care" when there's no threat to remove
		return false
	
	#try a fake removal of 1 threat
	var attempt = remove_threat(1, script, true)	
	return (attempt == 0)

#attempts to remove threat from a card (generally a scheme)
#returns the amount that was actually removed
func remove_threat(modification: int, script = null, check_only = false) -> int:	
	var action_owner = null
	if script:
		action_owner = script.owner
		var type = action_owner.get_property("type_code", "")
		if !type in CFConst.CONSIDERED_AS_ACTION_OWNER:
			action_owner = WCScriptingEngine._get_identity_from_script(script)
	
	var bypass_crisis = action_owner.get_property("bypass_crisis", 0, true) if action_owner else 0
	bypass_crisis = bypass_crisis or (script and script.has_tag("bypass_crisis"))
	#Crisis special case: player cards can't remove threat from main scheme.
	#Abilities on encounter cards are not affected (The King's Gambit's own
	#Hero Action removes threat from itself)
	var from_encounter_card = script and is_instance_valid(script.owner) and !script.owner.is_player_card()
	if "main_scheme" == properties.get("type_code", "false") and !from_encounter_card:
		var all_cards:Array = cfc.NMAP.board.get_all_cards()
		#some main schemes such as countdown to oblivion give themselves crisis,
		#so it's ok to include the card itself in there
		for card in all_cards:
			if card.is_inactive_attachment(): #tucked cards are not in play
				continue
			#we add all crisis tokens	
			var crisis = card.get_property("scheme_crisis", 0, true)
			if crisis:
				if !self in card.get_active_main_schemes(): #last verification to make sure that the crisis card considers this main scheme as an active main scheme
					crisis = false
			if crisis:
				if bypass_crisis:
					if !check_only:
						scripting_bus.emit_signal_on_stack("bypass_crisis_happened", action_owner, {"target": card})
						card.hint("Bypassed!", Color8(50, 200, 50))
						self.hint("Bypassed!", Color8(50, 200, 50))				
				else:
					if !check_only:
						card.hint("Crisis!", Color8(200, 50, 50))
						self.hint("Crisis!", Color8(200, 50, 50))
					return 0
	
	if get_property("cannot_remove_threat", 0, true):
		if !check_only:
			self.hint("Protected!", Color8(200, 50, 50))
		return 0
					
	var token_name = "threat"
	
	var current_tokens = tokens.get_token_count(token_name)
	var excess = modification - current_tokens
	
	if excess > 0:
		modification = current_tokens
	else:
		excess = 0
	
	if check_only:
		return modification	
		
	var _result = tokens.mod_token(token_name,-modification)
	
	var new_amount = tokens.get_token_count(token_name)
	if current_tokens > 0 and !new_amount:	
		var signal_details = {}
		if script:	
			signal_details = {
				"source":  script.owner,
				"actual_source": action_owner,
				"tags": script.get_property(SP.KEY_TAGS),
				"excess": excess	
			}
		scripting_bus.emit_signal_on_stack("last_threat_removed", self, signal_details)		

	if self.is_card_type("side_scheme"):
		self.check_scheme_defeat(script)

	return modification

#the discard pile this card goes to: its owner's. A player card owned by
#the villain (an ally or upgrade of an encounter set or a campaign: Mutant
#Genesis' Captive allies, Magneto, Jubilee) goes to the discard pile of the
#player who controls it, if any, not to the encounter discard pile
func get_discard_pile_name() -> String:
	var hero_owner_id = get_owner_hero_id()
	if hero_owner_id > 0:
		return "discard" + str(hero_owner_id)
	var type_code = get_property("type_code", "")
	if type_code in CFConst.PLAYER_CARD_TYPES and !(type_code in ["hero", "alter_ego"]):
		var controller_id = get_controller_hero_id()
		if controller_id > 0 and cfc.NMAP.has("discard" + str(controller_id)):
			return "discard" + str(controller_id)
	return "discard_villain"

#the container this encounter card was dealt from before being revealed
#(GameData.deal_one_encounter_to)
var revealed_from_container := ""

#true if this encounter card was dealt from one of params "container" (a
#name or a list of names): {"func_name": "revealed_from",
#"func_params": {"container": "deck_villain"}}
func revealed_from(params:Dictionary, _script:ScriptTask = null) -> bool:
	var containers = params.get("container", [])
	if typeof(containers) == TYPE_STRING:
		containers = [containers]
	return revealed_from_container in containers

#script: the discard task discarding this card, if any (who discards it)
func discard(script = null):	
	var parent = get_parent()
	var source = parent.get_name().to_lower() if parent else ""
	var previous_host = current_host_card
	var hero_id = WCScriptingEngine.get_hero_id_from_script(script) if script else get_controller_hero_id()
	var tags = script.get_property(SP.KEY_TAGS, []) if script else []
	#a boost card discarded once resolved (Loki the Rascal: "after you resolve
	#a boost card"): "event_filters": {"tags": ["boost"]}
	if is_boost():
		tags = WCScriptingEngine.add_tags_to_tags(tags if tags else [], ["boost"])

	#move to correct pile
	self.move_to(cfc.NMAP[get_discard_pile_name()])

	#cleanup some variables
	set_is_boost(false)
	set_is_inactive_attachment(false)

	#card_discarded (Mojo in the Middle: "after a player discards an
	#obligation": "event_filters": {"source": "board"}). tags: the discard
	#task's, plus "boost" for a boost card. host: the card it was attached
	#or tucked under (subject trigger_details_host). event_object: the discard
	#task (filter_state_event_source)
	var details = {
		"source": source,
		"trigger_identity_id": hero_id,
		"tags": tags,
	}
	if is_instance_valid(previous_host):
		details["host"] = previous_host
	if script:
		details["event_object"] = script
	scripting_bus.emit_signal_on_stack("card_discarded", self, details)

func can_attack():
	var atk = get_property("attack", null)
	if atk == null:
		return false

	if get_property("cannot_attack", false):
		return false
	
	return get_can_action("attack")

#can_attack / can_thwart / can_scheme are set from the card data at load
#(CFControlExtended). A card that got its stats another way (facedown with
#set_properties, saved facedown_properties, e.g. Ultron's drones) doesn't
#have them: same rule, computed when read. An explicit value always wins
func get_can_action(action: String) -> bool:
	var explicit = get_property("can_" + action, null)
	if explicit != null:
		return bool(explicit)
	return get_property("type_code", "") in CFConst.CHARACTER_CARD_TYPES \
		and get_property(action, null) != null

#returns the amount of healing that could happen for a given heal value
func can_heal(value):
	var current_damage = tokens.get_token_count("damage")
	return min(value, current_damage)	

func heal(value, set_to_mod = false):
	if set_to_mod:
		var health = get_property("health", 0)
		return tokens.mod_token("damage",health-value, true)
	else:
		var current_damage = tokens.get_token_count("damage")			
		var heal_value = min(value, current_damage)
		return tokens.mod_token("damage",-heal_value)


func common_pre_execution_scripts(_trigger_card, _trigger: String, _trigger_details: Dictionary) -> void:
	match _trigger:
		"enemy_attack":
			gameData.compute_potential_defenders(gameData.get_current_activity_hero_target(), _trigger_card)

#checks if a character can defend for the "normal" defender selection step
func can_defend(hero_id = 0):
	if is_exhausted() : return false

	var type_code = get_property("type_code", "")
	if type_code != "hero" and type_code != "ally": return false
	
	var controller_hero_id = get_controller_hero_id()
	if controller_hero_id <= 0:
		return false
	
	if hero_id:
		if controller_hero_id != hero_id:
			return false

	if get_property("cannot_defend_basic", 0, true):
		return false

	if get_property("cannot_defend", 0, true):
		return false
	
	return true

func post_death_move():
	var card = self
	#a defeated ally or minion is torn on its way to its pile
	#(CFConst.DEFEAT_EFFECT), and reconstitutes there
	#"defeated": its attachments with Victory go to the victory display
	#(host_is_gone)
	var tags = ["Manual", "defeated"]
	if properties.get("type_code", "") in ["ally", "minion"] \
			and CFConst.DEFEAT_EFFECT:
		tags.append("effect_" + CFConst.DEFEAT_EFFECT)
	var victory_property = card.get_property("victory", null)
	if victory_property != null:
		gameData.move_to_victory(card, tags)
	else:
		card.move_to(cfc.NMAP[card.get_discard_pile_name()], -1, null, tags)


func die(script):
	var type_code = properties.get("type_code", "")
	if !script.trigger_details:
		script.trigger_details = {}
#	var trigger_details = script.trigger_details.duplicate() if script.trigger_details else []
	if !script.trigger_details.get("tags", []):
		script.trigger_details["tags"] = []
	script.trigger_details["tags"] += script.get_property("tags", [])
#	if script and !script.trigger_details.get("tags", []):
#		script.trigger_details["tags"] = script.get_property("tags", [])

	#need to check before discarding the card (it moves away from groups afterwards)
	var is_enemy = self.is_in_group("group_enemies")

	match type_code:
		"hero", "alter_ego":
			gameData.hero_died(self, script)
		"ally", "minion":
			gameData.character_died(self, script)
		"side_scheme", "player_side_scheme":
			post_death_move()
#			move_to(cfc.NMAP["discard_villain"])	
		"villain", "leader":
			gameData.villain_died(self, script)
		_:
			self.discard()

	var defeated_details = script.trigger_details.duplicate()
	defeated_details["is_enemy"] = is_enemy
	scripting_bus.emit_signal_on_stack("card_defeated", self, defeated_details)			
	#scripting_bus.emit_signal("card_defeated", self, trigger_details)			
	return CFConst.ReturnCode.OK		

#the objects (stack displays) that raised this card above their arrows:
#see raise_above_overlays
var _raised_above_overlays := {}

#a stack display points to this card with an arrow: the card is drawn above
#the arrows (CFConst.Z_INDEX_STACK_DISPLAY_SUBJECTS) until the display
#lowers it (raised false), whatever its state
func raise_above_overlays(requester, raised: bool) -> void:
	if raised:
		_raised_above_overlays[requester] = true
	else:
		# warning-ignore:return_value_discarded
		_raised_above_overlays.erase(requester)
	_apply_raised_above_overlays()
	#a card sleeping in its pile: its state sets its z_index back
	wake_processing()

func _apply_raised_above_overlays() -> void:
	for requester in _raised_above_overlays.keys():
		if !is_instance_valid(requester):
			# warning-ignore:return_value_discarded
			_raised_above_overlays.erase(requester)
	if _raised_above_overlays:
		z_as_relative = false
		z_index = CFConst.Z_INDEX_STACK_DISPLAY_SUBJECTS
	elif !z_as_relative:
		#back to its state's z_index (set again when the state is processed:
		#the z_index is in the state signature)
		z_as_relative = true
		_state_signature = null

var _cached_state = -1
#The core state machine applies the whole state every frame. For cards in a
#pile or idle on the board, it is skipped (with the shadow) while nothing it
#depends on changed: _get_state_signature lists those values
var _state_signature = null

#null: always process (other states)
func _get_state_signature():
	var parent = get_parent()
	match state:
		CardState.IN_PILE:
			#place in the pile, card count and animation are for the shadow
			return [state, parent, parent.get("faceup_cards") if parent else null, is_viewed, is_faceup,
					_card_back_container.visible, scale, _control.rect_rotation, z_index,
					highlight.visible if highlight else null,
					get_index(), parent.get_card_count() if parent and parent.has_method("get_card_count") else 0,
					is_animating(), _control.rect_position, _card_front_container.rect_min_size]
		CardState.ON_PLAY_BOARD:
			return _get_board_state_signature()
	return null

#the card's placement and tween, its host (attachments follow it), its
#attachments, the board's child count (draw order), and the shadow's inputs
func _get_board_state_signature() -> Array:
	var parent = get_parent()
	var host_data = null
	if current_host_card and is_instance_valid(current_host_card):
		host_data = [current_host_card, current_host_card.state, current_host_card.position, current_host_card.get_index()]
	var attachments_data = []
	for card in attachments:
		if is_instance_valid(card):
			attachments_data.append([card, card.position, card.state, card.get_index(), card._tween.is_active()])
	return [state, parent, parent.get_child_count() if parent else 0, get_index(),
			position, _target_position, scale, compute_expected_scale(), _tween.is_active(),
			z_index, is_faceup, _card_back_container.visible, _control.rect_rotation, _horizontal, _is_boost,
			highlight.visible if highlight else null, _control.mouse_filter, monitorable,
			host_data, attachments_data,
			_control.rect_position, _card_front_container.rect_min_size, is_flying()]

func _process_card_state() -> void:
	
	#if state hasn't changed and we're on a low fps machine,
	#reduce calls to this function
	if _cached_state == state:
		#low fps: the state (and the shadow, which depends on it) is
		#processed one frame out of 10
		if cfc.throttle_process_for_performance():
			_state_skipped_this_frame = true
			return
	
	var signature = _get_state_signature() if _cached_state == state else null
	if signature != null and signature == _state_signature:
		_state_skipped_this_frame = true
		#a pile card whose state and shadow are up to date has nothing to
		#do until something changes for it: wake_processing()
		if _can_sleep_in_pile():
			set_process_recursive(false)
		return
	_state_signature = signature

	_cached_state = state	
	._process_card_state()
	#a card in hand choosing targets (its targeting arrow out) is drawn above
	#its neighbours, as when it is focused
	if state in [CardState.IN_HAND, CardState.REORGANIZING, CardState.PUSHED_ASIDE] \
			and is_instance_valid(targeting_arrow) and targeting_arrow.is_targeting:
		z_index = CFConst.Z_INDEX_HAND_CARDS_NORMAL + 10
	#the states set the card's z_index: a raised card stays raised
	if _raised_above_overlays:
		_apply_raised_above_overlays()

	#TODO bug?
	#sometimes the card reports being "faceup" while actually showing the back
	#this is a fix for that
	if _card_back_container.visible == is_faceup:
		is_faceup = !is_faceup
		set_is_faceup(!is_faceup, true)
	match state:
		CardState.ON_PLAY_BOARD:
			#horizontal cards are always forced to horizontal
			#does that need to change eventually ?	
			#note: setting tweening to false otherwise it causes issues with
			#tweening never ending
			if _horizontal and not _is_boost:
				set_card_rotation(90, false, false)
	
		




#checks executable scripts for cards in discard pile,
#and attempts to create a "ghost" card in hand if needed
func check_ghost_card():
	for i in range(gameData.get_team_size()):
		cfc.NMAP["ghosthand" + str(i+1)].check_ghost_card(self)
	
# This function can be overriden by any class extending Card, in order to provide
# a way of checking if a card can be played before dragging it out of the hand.
#
# This method will be called while the card is being focused by the player
# If it returns true, the card will be highlighted as normal and the player
# will be able to drag it out of the hand
#
# If it returns false, the card will be highlighted with a red tint, and the
# player will not be able to drag it out of the hand.
func check_play_costs_no_cache(hero_id = 0, params = {},  _debug = false)-> Color:
	if !hero_id:
		hero_id = gameData.get_current_local_hero_id()
	_check_play_costs_cache[hero_id] = CFConst.CostsState.CACHE_INVALID
	params["hero_id"] = hero_id
	return check_play_costs(params, _debug)

func check_play_costs(params:Dictionary = {}, _debug = false) -> Color:
	#return .check_play_costs();
	var hero_id = params.get("hero_id", gameData.get_current_local_hero_id())

	if (_check_play_costs_cache.get(hero_id,CFConst.CostsState.CACHE_INVALID) != CFConst.CostsState.CACHE_INVALID):
		return _check_play_costs_cache[hero_id]

	cfc.start_performance_tick("costs: check_play_cost_refresh (cache miss)")
	var result = check_play_cost_refresh(hero_id, params, _debug)
	cfc.stop_performance_tick("costs: check_play_cost_refresh (cache miss)")
	return result["status"]

#an action on an encounter card (Flight Serum: "Hero action: discard an
#ATTACK event from your hand") can be used by any hero, and runs for that
#hero: "hand", "discard"... are the acting hero's. Without this they were
#the card's controller's, i.e. its host's (an attachment on the villain: 0,
#no zone at all, the cost could never be paid; on a minion engaged with
#another hero: that hero's)
#Same for a player card any player may use (_authority_override, Thunder
#Dojo: "Any player may trigger this ability"): it runs for the hero using it
#(its alter-ego form for the constraints, its discard pile and deck), not
#for the card's controller
func _add_encounter_action_hero(trigger_details: Dictionary, hero_id: int):
	if !hero_id:
		return
	if is_encounter():
		trigger_details["override_controller_id"] = hero_id
		return
	var controller_id = get_controller_hero_id()
	if controller_id > 0 and controller_id != hero_id \
			and cfc.set_scripts.get(canonical_id, {}).has("_authority_override"):
		trigger_details["override_controller_id"] = hero_id

#names of the "manual" actions of this card that hero_id can pay for right
#now (e.g. ["attack", "Change Form"] for an identity). A card with a single
#unnamed action returns [""]. Empty if nothing can be played.
#Only computed for a card whose check_play_costs is OK, and cached until
#its cost cache is refreshed: each named action is a background cost check
func get_affordable_manual_actions(hero_id) -> Array:
	if _check_play_costs_cache.get(hero_id, CFConst.CostsState.CACHE_INVALID) != CFConst.CostsState.OK:
		return []
	if _affordable_actions_cache.has(hero_id):
		return _affordable_actions_cache[hero_id]

	var result = []
	var trigger_details = {
		"for_hero_id": hero_id,
		"trigger_type": "manual",
	}
	_add_encounter_action_hero(trigger_details, hero_id)
	var card_scripts = retrieve_filtered_scripts(self, "manual", trigger_details)
	if card_scripts:
		#get_state_scripts_dict removes the options that can't be paid for
		var data = get_state_scripts_dict(card_scripts.duplicate(true), self, trigger_details, {})
		var state_scripts = data["state_scripts"]
		if typeof(state_scripts) == TYPE_DICTIONARY:
			result = state_scripts.keys()
		elif state_scripts:
			result = [data["action_name"]]
	_affordable_actions_cache[hero_id] = result
	return result

func cant_pay_cost_report(category, message):
	if 	!cant_pay_cost_reasons.has(category):
		cant_pay_cost_reasons[category] = []
	cant_pay_cost_reasons[category].append(message)

func get_cant_pay_cost_status():
	if !cant_pay_cost_reasons:
		return ""
	var msg = ""
	var separator = ""
	for key in cant_pay_cost_reasons:
		for reason in cant_pay_cost_reasons[key]:
			msg +=  separator + reason 
			separator = "\n"
	return msg

func check_play_cost_refresh(hero_id, params:Dictionary = {}, _debug = false) -> Dictionary:
	#init the result to "can't play" (IMPOSSIBLE) then move the status
	#to "OK" only if all costs can be paid
	_check_play_costs_cache[hero_id] = CFConst.CostsState.IMPOSSIBLE
	_affordable_actions_cache.erase(hero_id)
	cant_pay_cost_reasons = {}

	#cards that can be played:
	#cards in hand or on board
	#cards that are "ghost" cards 
	#(that is, cards in piles that can exceptionally be played from outside of board/hand)
	var all_states_allowed = (params.get("state_exec", "") == "all")
	if !is_playable_card_state() and !all_states_allowed:
		cant_pay_cost_report("card state", "card not in play or in hand")
		return {
				"reason": "is_playable_card_state",
				"status" :_check_play_costs_cache[hero_id]
			}
	
	#unique rule: a card in hand that shares its title with a unique card in
	#play can't be played. It used to be checked only on click, after the
	#cost check: the card looked playable and the click did nothing
	if get_state_exec() == "hand":
		var already_in_play = cfc.NMAP.board.unique_card_in_play(self)
		if already_in_play:
			cant_pay_cost_report("unique", "Unique: " + already_in_play.get_property("shortname", "") + " is already in play")
			return {
					"reason": "unique_rule",
					"status" :_check_play_costs_cache[hero_id]
				}

	var trigger_details = {
		"for_hero_id": hero_id,
		"_debug": _debug
	}
	_add_encounter_action_hero(trigger_details, hero_id)



	var sceng = execute_scripts(self,"manual",trigger_details,CFInt.RunType.BACKGROUND_COST_CHECK)

	if (!sceng): #TODO is this an error?
		_check_play_costs_cache[hero_id] = CFConst.CostsState.IMPOSSIBLE	
		return {
				"reason": "no_manual_sceng",
				"status" :_check_play_costs_cache[hero_id]
			}

		
	while sceng is GDScriptFunctionState && sceng.is_valid(): # Still working.
		sceng = sceng.resume()
		#sceng = yield(sceng, "completed")

	if (!sceng): #TODO is this an error?
		_check_play_costs_cache[hero_id] = CFConst.CostsState.IMPOSSIBLE	
		return {
				"reason": "invalid_sceng",
				"status" :_check_play_costs_cache[hero_id]
			}

	
	if (!sceng.can_all_costs_be_paid):
		_check_play_costs_cache[hero_id] = CFConst.CostsState.IMPOSSIBLE	
		return {
				"reason": "cant_pay_costs",
				"status" :_check_play_costs_cache[hero_id]
			}




	_check_play_costs_cache[hero_id] = CFConst.CostsState.OK
	return {
			"reason": "all_ok",
			"status" :_check_play_costs_cache[hero_id]
		}


# This function can be overriden by any class extending Card, in order to provide
# a way of running special functions on an extended scripting engine.
#
# It is called after the scripting engine is initiated, but before it's run
# the first time
#
# Used to hijack the scripts at runtime if needed
func common_pre_run(sceng) -> void:
	var trigger_details = sceng.trigger_details
	
	var controller_hero_id = trigger_details.get("override_controller_id", self.get_controller_hero_id())
	
	var rules = sceng.additional_rules
	var scripts_queue: Array = sceng.scripts_queue
	var new_queue: Array = []
	var temp_queue: Array = []
	
	var zones = ["hand"] + CFConst.HERO_GRID_SETUP.keys() + cfc.NMAP.board.heroes_extra_deck_names()
		
				
	for task in scripts_queue:
		var script: ScriptTask = task
		var script_definition = script.script_definition
		var scripts = [script]
		if script_definition.get("for_each_player", false):	
			scripts = []
			for i in gameData.get_team_size():
				var hero_id = i+1

				if script_definition.get("exclude_first_player", false):
					if hero_id == gameData.first_player_hero_id():
						script_definition.erase("exclude_first_player")
						continue
				
				var new_script_definition = script_definition.duplicate(true)
				new_script_definition.erase("for_each_player")
				for v in zones: #["hand", "encounters_facedown","deck" ,"discard","enemies","identity","allies","upgrade_support"]:
					new_script_definition = WCUtils.search_and_replace(new_script_definition, v, v+str(hero_id), true)	

				var new_script = ScriptTask.new(script.owner, new_script_definition, script.trigger_object, script.trigger_details)
				scripts.append(new_script)
		for _script in scripts:
			temp_queue.append(_script)
	
	scripts_queue = temp_queue	

	var pay_resource_index = 0
	
	for task in scripts_queue:
		var script: ScriptTask = task
		var script_definition = script.script_definition			
		var replacements = {}
		for v in zones:
			replacements[v + "_first_player"] = v+str(gameData.first_player_hero_id())
			replacements[v + "_active_player"] = v+str(gameData.get_currently_acting_identity_id())			
		#first player explcitely mentioned
		script_definition = WCUtils.search_and_replace_multi(script_definition, replacements , true)	
		replacements = {}
		
		if (controller_hero_id <=0 ):
			var card_type = task.owner.get_property("type_code")
			if card_type in ["scheme", "main_scheme", "minion", "side_scheme", "treachery"]:
				pass
			else:
				cfc.LOG("error controller hero id is not set for script:" + task.script_name )
		else:
			#var current_hero_id = gameData.get_current_hero_id()
			for v in zones:
				#TODO move to const
				replacements[v] = v+str(controller_hero_id)


		#any_discard, etc gets replaced with ["discard1","discard2"] 
		var team_size = gameData.get_team_size()
		for v in zones:
			var any_container_def = []
			for i in range (team_size):
				any_container_def.append(v + str(i+1))
			if any_container_def.size() == 1:
				any_container_def = any_container_def[0]
			replacements["any_" + v] = any_container_def	
		script_definition = WCUtils.search_and_replace_multi(script_definition, replacements , true)	
	
		#put back the modified script			
		script.script_definition = script_definition
				
		match script_definition["name"]:
			# To pay for cards:
			"pay_cost",\
			"pay_regular_cost":
				var new_script = pay_regular_cost_replacement(script, trigger_details)
				if (new_script) :
					pay_resource_index+= 1
					new_script["_pay_resource_index"] = pay_resource_index
					script.script_definition = new_script
					script.script_name = script.get_property("name") #TODO something cleaner? Maybe part of the script itself?
					new_queue.append(script)
			"indirect_damage":
				var subject = get_param_subject(script.script_definition, script)
				if !subject:
					subject = script.owner
				var new_script = subject.indirect_damage_replacement(script_definition, trigger_details)
				if (new_script) :
					script.script_definition = new_script
					script.script_name = script.get_property("name") #TODO something cleaner? Maybe part of the script itself?
					new_queue.append(script)					
			"end_phase_discard":
				#end phase discard is either optional, or forced if we're above max_hand_size
				var hero = script.owner
				var max_hand_size = hero.get_max_hand_size()
				var hero_id = hero.get_controller_hero_id()
				var hand:Hand = cfc.NMAP["hand" + str(hero_id)]
				var current_hand_size = hand.get_card_count()
				var min_to_discard = 0
				if (current_hand_size > max_hand_size):
					min_to_discard = current_hand_size - max_hand_size
				script.script_name = "discard"
				script.script_definition["name"] = script.script_name
				if (min_to_discard > 0):
					script.script_definition["selection_optional"] = false
					script.script_definition["selection_count"] = min_to_discard

				new_queue.append(script)
			"enemy_attack":
				var attacker = script.owner
				if attacker.activity_script and attacker.activity_script.subjects:
					#erase subject selection if we already have a defender
					#this bypasses the set defenders step + bypasses some interactionStatus verification 
					script.script_definition.erase("subject")
					script.script_definition.erase(SP.KEY_NEEDS_SELECTION)
					
				var modifiers = attacker.retrieve_scripts("modifiers")
				var defense_selection_modifier = modifiers.get("defense_selection", "")
				match defense_selection_modifier:
					#TODO this is split with GameData.compute_potential_defenders(), need a cleaner, centralized place
					"my_allies_if_able":
						var defenders = cfc.get_tree().get_nodes_in_group("group_defenders")
						var found_ally = false
						for c in defenders:
							if c.get_property("type_code") == "ally" and c.get_controller_hero_id() == controller_hero_id:
								found_ally = true
								break
						if found_ally:
							script.script_definition[SP.KEY_SELECTION_TYPE] = "equal"
							script.script_definition[SP.KEY_SELECTION_OPTIONAL] = false
				new_queue.append(script)
			"change_form":
				if script_definition.has("form_family") or script_definition.has("form_name"):
					var new_script = change_form_script_replacement(script_definition, trigger_details)
					if (new_script) :
						script.script_definition = new_script
						script.script_name = script.get_property("name") #TODO something cleaner? Maybe part of the script itself?
						new_queue.append(script)	
				else:
					new_queue.append(task)
			"remove_threat":
				if !script_definition.has("source"):
					var source = script.get_property("source", script.owner)

					var source_character = WCScriptingEngine.get_actual_action_source_from_script(script)
					script.script_definition["source"] = source
					script.script_definition["actual_source"] = source_character		
				new_queue.append(script)														
			_:
				new_queue.append(task)
	
	#if script is marked as forced, 
	#we force selections to be non-optional
	# see Tests/test_1p_drang_blind_side.json
	if rules.get("forced", false):
		for task in new_queue:
			var script: ScriptTask = task
			var script_definition = script.script_definition
			if script_definition.get("needs_selection", false):
				script_definition[SP.KEY_SELECTION_OPTIONAL] = false
	
	sceng.scripts_queue = new_queue	

func change_form_script_replacement(script_definition: Dictionary, trigger_details) -> Dictionary:	
	var controller_hero_id = trigger_details.get("override_controller_id", self.get_controller_hero_id())
	var hero_card = gameData.get_identity_card(controller_hero_id)
	var set_name = hero_card.get_property("card_set_code","").to_lower()
			
	var family = script_definition.get("form_family", "")
	var new_form = script_definition.get("form_name", "")
	if !family and new_form:
		var new_form_card = cfc.NMAP.board.find_card_by_name(new_form, false, true, {"form_family": "__nonzero__"})
		family = new_form_card.get_property("form_family", "")
			
	if !family:
		return {}
	
	#get list of cards we can change to
	#they are specific to the hero set, to avoid conflicts (e.g. Shadowcat and Vision both use mass)
	var available_forms = []
	for card in cfc.NMAP["set_aside"].get_all_cards():
		var card_family = card.get_property("form_family", "")
		var card_set_name = card.get_property("card_set_code", "").to_lower()
		if (card_family == family) and (card_set_name == set_name):
			available_forms.append(card)	
	
	#if we can't switch to anything, we fail
	if !available_forms:
		return {}
	
	#get current form if any
#	var current_form = cfc.NMAP.board.find_card_by_property("form_family", family, owner_hero_id)
			

	var change_form_script = []
	#a new form is provided, we want to change to that
	if new_form:
		# if we want to switch to a form that isn't available
		# (possibly because we're already in that form), we fail
		var new_form_available = false
		for card in available_forms:
			if card.canonical_name.to_lower() == new_form.to_lower():
				new_form_available = true
				break
		if !new_form_available:
			return {}
		
		#new form is available, we return the script
		change_form_script = {
			"name": "change_secondary_form",
			"src_container": "set_aside",
			"subject": "tutor",
			"subject_count": 1,
			"filter_state_tutor": [
				{
					"filter_properties": {
						"Name": new_form
					}
				},
			]
		}
			
	#no new form is provided, leave user the choice
	else:
		change_form_script = {
			"name": "change_secondary_form",
			"src_container": "set_aside",
			"subject": "tutor",
			"subject_count": "all",
			"selection_count": 1,
			"selection_type": "equal",
			"needs_selection": true,
			"filter_state_tutor": [
				{
					"filter_properties": {
						"form_family": family
					}
				},
			]
		}

	return change_form_script

#TODO cleanup, probably doesn't need to be a replacement
func indirect_damage_replacement(script_definition: Dictionary, trigger_details) -> Dictionary:	
	var controller_hero_id = trigger_details.get("override_controller_id", self.get_controller_hero_id())

	# For cards owned by the Villain, owner_hero_id is zero.
	# we set it to the current playing hero, meaning the currently active user
	# can pay the cost
	#TODO how does it work in Multiplayer?
	if (!controller_hero_id):
		controller_hero_id = gameData.get_current_local_hero_id()
	
	if script_definition.get("all_players", false):
		controller_hero_id = ""
			
	var filter_state_seek = script_definition.get("filter_state_seek", {})
	
	var amount = script_definition.get("amount", 1)
	
	
	#Note: amount in this case is actually set into selection_count, 
	# due to how "assign_" works in selectionwindow			
	var result = WCScriptingEngine.indirect_damage_script_definition (amount, controller_hero_id, filter_state_seek)	
	
	result = WCUtils.merge_dict(script_definition, result, true)

	return result	

		

#TODO cleanup, probably doesn't need to be a replacement
func pay_regular_cost_replacement(script, trigger_details) -> Dictionary:	
	#the hero paying: the one using the card (override_controller_id, e.g. an
	#encounter card's action), else the player of the current pass of a
	#for_each_player rule (override_hero_id: Mitigated Threat, "each player
	#may spend 1 resource"; it was paid by the card's owner every time), else
	#the card's owner
	var owner_hero_id = trigger_details.get("override_controller_id", 0)
	if !owner_hero_id:
		owner_hero_id = trigger_details.get("override_hero_id", 0)
	if !owner_hero_id:
		owner_hero_id = self.get_owner_hero_id()
	var script_definition = script.script_definition
	# For cards owned by the Villain, owner_hero_id is zero.
	# we set it to the current playing hero, meaning the currently active user
	# can pay the cost
	#TODO how does it work in Multiplayer?
	if (!owner_hero_id):
		owner_hero_id = gameData.get_current_local_hero_id()
			
	var manacost:ManaCost = ManaCost.new()
	var cost = script_definition["cost"]
	var is_optional = script_definition.get(SP.KEY_SELECTION_OPTIONAL, true)


			
	var subject = self
	#precompute cost replacement macros
	if (typeof(cost) == TYPE_STRING):

		match cost:
			"subject_cost":
				subject = get_param_subject(script_definition, script)
				if !subject:
					var _error = 1
					subject = self			
		#the cost alterants see the tags of the script paying it
		subject.alterant_context_tags = script.get_property(SP.KEY_TAGS, [])
		var int_cost = subject.get_property("cost")
		subject.alterant_context_tags = []
	
		var requirements = subject.get_property("play_cost_requirements", {} )
		if requirements:
			requirements = requirements.duplicate(true)
			#compare the requirements cost to actual cost,
			#and adjust the uncolored mana requirement accordingly
			var req_manacost = ManaCost.new()
			req_manacost.init_from_dictionary(requirements)
			var int_req = req_manacost.converted_mana_cost()
			if int_req < int_cost:
				requirements["unc"] = int_cost - int_req
				
		cost = requirements if requirements else int_cost

	if (typeof(cost) == TYPE_INT):	
		if subject.get_property("cost_per_player", false):
			cost = cost * gameData.get_team_size()
			
		var exclusive_resource = subject.get_property("play_cost_exclusive", {})
		if exclusive_resource:
			for key in exclusive_resource:
				if exclusive_resource[key]:
					exclusive_resource[key] = exclusive_resource[key] * cost
			cost = 	exclusive_resource.duplicate(true)					
	var selection_additional_constraints = null

	if (typeof(cost) == TYPE_DICTIONARY):
		for key in cost:
			if ManaCost.get_resource_from_keyword(key) != -1:
				var _tmp = script.retrieve_integer_subproperty(key, cost)
				cost[key] = _tmp
		manacost.init_from_dictionary(cost)
		if manacost.converted_mana_cost():
			selection_additional_constraints = {
				"func_name": "can_pay_as_resource",
				"using": "all_selection",
				"func_params": cost 
			}
		else:
			cost = 0
			
	if (typeof(cost) != TYPE_DICTIONARY):
		#historically we do not show the pay window for zero cost cards
		#this doesn't respect the rules but ensures smoother gameplay
		#TODO make it an option
		if (typeof(cost) == TYPE_INT) and cost == 0:
			var all_my_scripts = retrieve_all_scripts()
			var has_overpaid_check = WCUtils.is_string_in_variant(all_my_scripts, "overpaid")	
			if !has_overpaid_check:
				return {}
		
			
		manacost.init_from_expression(cost) #TODO better name?
	
	var hero_ids = [owner_hero_id]
	if self.get_property("alliance", 0, true):
		hero_ids = []
		for i in gameData.get_team_size():
			var hero_id = i+1
			hero_ids.append(hero_id)
				
	var resource_container_names = ["hand", "identity","allies","upgrade_support"]
	var resource_containers = []
	for v in resource_container_names:
		for h in hero_ids:
			resource_containers.append(v + str(h) )

	#cards in another player's hand that can be spent for this player (The
	#Defenders: "can be spent for another player whose identity has the
	#Defender trait"). Their "_spendable_for_other_players" func is checked
	#against the paying identity. Their hand is added, but only those cards
	#can be picked there (filter_state_index below)
	var shared_resources_hands = []
	var paying_identity = gameData.get_identity_card(owner_hero_id)
	if paying_identity:
		for i in gameData.get_team_size():
			var other_id = i + 1
			if other_id in hero_ids:
				continue
			var other_hand = cfc.NMAP.get("hand" + str(other_id), null)
			if !other_hand:
				continue
			for card in other_hand.get_all_cards():
				var shared = cfc.set_scripts.get(card.canonical_id, {}).get("_spendable_for_other_players", {})
				if !shared:
					continue
				if cfc.ov_utils.dummy_func_name_run(paying_identity, card, shared.get("func_name", ""), shared.get("func_params", {})):
					shared_resources_hands.append("hand" + str(other_id))
					break
	resource_containers += shared_resources_hands

	#a cost without resource types only counts the selected resources. A card
	#that can only overpay (resource_overpay_only, Mr. Hollywood) needs the
	#full check: the cost must be paid without it (can_pay_as_resource)
	if !selection_additional_constraints and manacost.converted_mana_cost():
		var has_overpay_only := false
		#only cards in play have it (Mr. Hollywood's alterant is on "board")
		for hero_id in hero_ids:
			for card in cfc.NMAP.board.get_all_cards_controlled_by(hero_id):
				if card.get_property("resource_overpay_only", 0, true):
					has_overpay_only = true
					break
		if has_overpay_only:
			selection_additional_constraints = {
				"func_name": "can_pay_as_resource",
				"using": "all_selection",
				"func_params": {"unc": manacost.converted_mana_cost()}
			}

	var result  ={
				"name": "pay_as_resource",
				"is_cost": true,
				"subject": "index",
				"subject_count": "all",
				"subject_index": "top",
				SP.KEY_NEEDS_SELECTION: true,
				SP.KEY_SELECTION_COUNT: manacost.converted_mana_cost(), 
				SP.KEY_SELECTION_TYPE: "min",
				SP.KEY_SELECTION_OPTIONAL: is_optional,
				SP.KEY_SELECTION_IGNORE_SELF: true,
				"selection_what_to_count": "get_resource_value_as_int",
				"selection_additional_constraints": selection_additional_constraints,
				"src_container": resource_containers
			}
	if shared_resources_hands:
		result["filter_state_index"] = [
			{"filter_same_controller": true},
			{"filter_func": {
				"func_name": "has_printed_script",
				"func_params": {"subject": "trigger", "trigger_name": "_spendable_for_other_players"}
			}}
		]

	var alternative_payment = retrieve_scripts(script_definition["name"] + "_alternative")
	if alternative_payment:
		result["alternative_ok"] = alternative_payment

	return result	

func to_grayscale():
	if card_front:
		card_front.to_grayscale()

func to_color():
	if card_front:
		card_front.to_color()

#
#Marvel Champions Specific functionality
#



func get_associated_villain():
	var sceng = _get_script_sceng("associated_villain")
	if sceng:		
		var sceng_return = sceng.execute(CFInt.RunType.PRIME_ONLY)
		#if not sceng.all_tasks_completed:
		if sceng_return is GDScriptFunctionState && sceng_return.is_valid():				
			yield(sceng_return,"completed")	
		for potential_villain in sceng.all_subjects_so_far:
			if potential_villain.is_card_type("villain"):
				return potential_villain
		
	return gameData.get_villain()

#easy access functions for tokens that are either 1 or 0

func enable_token(token_name, value:bool):
	if value:
		tokens.mod_token(token_name, 1)
	else:
		tokens.mod_token(token_name, 0, true)	


func get_max_tokens(token_name) -> int:
	if token_name in ["stunned", "confused"]:
		if self.get_property("steady", 0, true):
			return 2

	var max_tokens = self.get_property("max_tokens_" + token_name, 0, true)
	if max_tokens:
		return max_tokens
	
	if CFConst.DEFAULT_TOKEN_MAX_VALUE.has(token_name):
		return CFConst.DEFAULT_TOKEN_MAX_VALUE[token_name]
	
	return 0

func set_stunned(value:bool = true):
	enable_token("stunned", value)

func remove_stun():
	set_stunned(false)

func set_confused(value:bool = true):
	enable_token("confused", value)

func remove_confused():
	set_confused(false)

func can_change_form(voluntary:= false, to_card_id = "") -> bool:
	if self.get_property("cannot_change_form", 0, true):
		return false
	
	#cannot change to alter ego" restriction
	var expected_form = "alter_ego"
	if self.is_alter_ego_form():
		expected_form = "hero"
	if to_card_id:
		var card_data = cfc.get_card_by_id(to_card_id)
		expected_form = card_data["type_code"]		
	if expected_form == "alter_ego":
		if self.get_property("cannot_change_to_alter_ego", 0, true):
			return false	
		
	if voluntary:
		return self.tokens.get_token_count("__can_change_form") > 0
	return true

func changed_form(details):
	var before = details.get("before")
	#in general, after and before are different, but this isn't always the case
	#e.g. Ant-Man can switchbetween giant and tiny hero forms
	var after = "alter_ego" if self.is_alter_ego_form() else "hero"		
	scripting_bus.emit_signal_on_stack("identity_changed_form", self, {"before": before , "after" : after })	


func flip_doublesided_card(to_card_id = ""):
	if !self.is_onboard({"include_zones" : ["encounters_reveal"]}):
		return false
	var new_card = cfc.NMAP.board.flip_doublesided_card(self, to_card_id)

	if !new_card:
		var _error = 1
		return false

		
	return new_card

func change_form(voluntary = true, to_card_id = "") -> bool:
	if to_card_id == self.canonical_id:
		return false
	#players have one voluntary change form per turn
	#we check for that
	if !can_change_form(voluntary, to_card_id):	
		return false
	if (voluntary):
		self.tokens.mod_token("__can_change_form", 0, true)

	return flip_doublesided_card(to_card_id)

	
func copy_modifiers_to(to_card:WCCard):
	var modifiers = export_modifiers()
	to_card.import_modifiers(modifiers)	

#a way to copy all modifications of this card to another card
#used e.g. when flipping card
func export_modifiers():
	var result = {
		"tokens" : tokens.export_to_json(),
		"exhausted" : self.is_exhausted(),
		"inactive_attachment": self.is_inactive_attachment(),
		"script_variables": self.script_variables
	}
	return result

#changes data of the card based on a dictionary
#this is different from loading from json because
# 1) it only impacts some variables, not all,
# 2) it doesn't reset to a default value if the modifier isn't set
func import_modifiers(modifiers:Dictionary, keep_existing = false):
	var token_data = modifiers.get("tokens", {})
	if token_data:
		tokens.load_from_json(token_data, keep_existing)
	
	#TODO decode/encode subjects?
	var variables =  modifiers.get("script_variables", {})
	for key in variables:
		self.script_variables[key] = variables[key]
	
	if modifiers.has("exhausted"):
		if modifiers["exhausted"]:
			exhaustme()
		else:
			readyme()
			
	if modifiers.has("inactive_attachment"):
		self.set_is_inactive_attachment(modifiers["inactive_attachment"])	
	
func is_onboard(params = {}):
	if state in [
		CardState.ON_PLAY_BOARD,
		CardState.FOCUSED_ON_BOARD, 
		CardState.DROPPING_TO_BOARD
	]:
		return true

	if !params:
		return false
	
	var include_zones = params.get("include_zones", [])
	if include_zones:
		var parent = get_parent()
		if !parent:
			return false
		var container_name = parent.name.to_lower()	
		for zone in include_zones:
			if container_name.begins_with(zone):
				return true
		
	return false
func is_onboard_facedown():
	return !is_faceup and is_onboard()

var _hidden_properties = {}
func set_is_faceup(
			value: bool,
			instant := false,
			check := false,
			tags := ["Manual"]) -> int:
	var _before = is_faceup			
	var retcode = .set_is_faceup(value, instant, check, tags)
	var _after = is_faceup
	if _before != _after:
		wake_processing()
	
#issues with facedown cards if I do this?	
#	if _before == _after:
#		return retcode
	
	if check:
		return retcode
		
	if value:
		#initiate the card art if it's the first time we're setting this faceup
		set_card_art()
	else:
		#there's a bug where sometimes the front remains visible
		self._card_front_container.visible = false		
	#we remove all of the card's properties as long as it's facedown on the board,
	#to avoid triggering any weird things
	if is_onboard_facedown():
		if !_hidden_properties:
			_hidden_properties = properties
			properties = {}
			#a few variables we still need to avoid a crash:
			for property in ["_code", "code"]:
				properties[property] = _hidden_properties.get(property, "")
	else:
		if _hidden_properties:
			var temp_properties = properties
			properties = _hidden_properties
			
			for property in temp_properties:
				if property in ["_code", "code"]:
					continue
				scripting_bus.emit_signal(
						"card_properties_modified",
						self,
						{
							"property_name": property,
							"new_property_value": properties.get(property),
							"previous_property_value": temp_properties[property],
							"tags": ["Scripted", "set_is_faceup"]
						}
				)				
			if scripts:
				cfc.LOG("removing extra scripts from card " + canonical_name + " as we turn it faceup")
				scripts = {}
				instance_scripts_changed()
			
			_hidden_properties = {}

	if _before != _after and is_onboard() and !is_boost():
		cfc.flush_cache()
		#the side icons are built from the type_code, and show the
		#facedown name (Karma's "Controlled" ally) as their title: rebuild
		#them from the properties of the new side. They were only rebuilt
		#when the card moved to the board, not when it flipped there
		if side_icons:
			side_icons.reinit_children()
			side_icons.update_state(true)

	return retcode
		


func draw_boost_card(src_container = ""):
	if !src_container:
		src_container = "deck_villain"
	var villain_deck:Pile = cfc.NMAP.get(src_container, null)
	if !villain_deck:
		return	
	var boost_card:Card = villain_deck.get_top_card()
	if boost_card:
#		boost_card.set_is_boost(true)
		boost_card.attach_to_host(self, false, ["as_boost"]) #,false, ["facedown"])
#		boost_card.set_is_faceup(false)

func draw_boost_cards(action_type):
	var amount = self.get_property("boost_cards_per_" + action_type, 1, true)
	for i in amount:
		add_boost_card_event()

#giving this enemy a facedown boost card, as its own event on the stack, so
#it can be interrupted (Public Support: "remove 1 support counter
#instead"). "_stack_event": the task the event runs gives the card
func add_boost_card_event(src_container = ""):
	var definition = {
		"name": "draw_boost_card",
		"_silent": true,
		"_stack_event": true
	}
	if src_container:
		definition["src_container"] = src_container
	var task = ScriptTask.new(self, definition, self, {})
	task.set_subjects([self])
	var stackEvent = SimplifiedStackScript.new(task)									
	gameData.theStack.add_script(stackEvent)
	#TODO if pile empty...need to reshuffle ?

#the event of these trigger details comes from this card ("source": this
#card or its guid, as check_death sets it)
func is_own_event(trigger_details: Dictionary) -> bool:
	var source = trigger_details.get("source", null)
	if typeof(source) == TYPE_STRING:
		return source != "" and source != "guid_unknown" and source == guidMaster.get_guid(self)
	return typeof(source) == TYPE_OBJECT and source == self

#returns an array of allowed triggers,
# or "true" if all scripts allowed
func can_execute_scripts():
	#checks for cases where we don't want to execute scripts on this card	
	if self.is_boost():
		#boost_basic_power: its ability when revealed for a player
		#character's basic power (player_boost_activity)
		return ['boost', 'boost_basic_power']
	#if it's tucked under another card in most cases we don't want to execute, but there are execptions	
	if self.is_inactive_attachment():
		#tucked but playable as if in hand: only the copy of its hand
		#scripts (see refresh_alterant_can_play_as_if_in_hand)
		if is_playable_tucked_card():
			return _play_as_if_in_hand_scripts().keys()
		return false
	return true

func get_boost_cards(flip_status:int = CFConst.FLIP_STATUS.BOTH):
	var results = []
	for card in self.attachments:
		if (!card.is_boost()):
			continue
		if (card.is_faceup and flip_status == CFConst.FLIP_STATUS.FACEDOWN):
			continue
		if (!card.is_faceup and flip_status == CFConst.FLIP_STATUS.FACEUP):
			continue			
		results.append(card)

	return results	 

func next_boost_card_to_reveal():
	var boost_card = null
	for card in self.attachments:
		if (!card.is_boost()):
			continue
		if (card.is_faceup):
			continue
		boost_card = card
		break
	return boost_card

#returns extra scripts
func _get_extra_scripts(trigger:String = "", filters:= {}, do_merge = false) -> Dictionary:
	var requesting_hero_id = filters.get("requesting_hero_id", 0)
	var cache_key = {
		"requesting_hero_id": requesting_hero_id,
		"do_merge": do_merge,
		"trigger": trigger,
	}.hash()
	
	if !_get_extra_scripts_cache.has(cache_key):
		_get_extra_scripts_cache[cache_key] = _get_extra_scripts_no_cache(trigger, requesting_hero_id, do_merge).duplicate(true)

	return _get_extra_scripts_cache[cache_key].duplicate(true)
			
func _get_extra_scripts_no_cache(trigger, requesting_hero_id = 0, do_merge = false) -> Dictionary:
	#if we have no extra scripts we stick with parent behavior
	if !extra_scripts:
		return .get_instance_runtime_scripts(trigger)
		
	#if we have extra scripts, we'll do a merge of extra scripts
	#with the cards script, then retrieve from the merged dictionary
	var merged_scripts:Dictionary = .get_instance_runtime_scripts()
	if !merged_scripts and do_merge:
		merged_scripts = cfc.set_scripts.get(canonical_id,{}).duplicate(true)
	
	#additional scripts to merge with what we found
	for key in extra_scripts:
		var extra_script = extra_scripts[key]["script_definition"]
		var controller_id = extra_scripts[key].get("controller_id", 0)
		if requesting_hero_id and controller_id and (requesting_hero_id != controller_id):
			continue
		merged_scripts = _merge_extra_script(merged_scripts, extra_script)

	match trigger:
		"":
			return merged_scripts
		_:
			return merged_scripts.get(trigger, {})

#alterants a card is given (add_script) apply on top of the ones it already
#has. retrieve_current_state_scripts takes the scripts of the card's state
#("board") and only falls back to "all" when there are none: an "all"
#alterant given to an enemy that has its own "board" alterants was ignored
#(Heightened Hearing's -3 ATK on Maggia Enforcers, whose SCH is a board
#alterant). Each side's "all" alterants are copied into the states only the
#other side has, so the merge keeps both
const _ALTERANT_TRIGGERS = ["alterants", "boost_alterants"]
static func _is_script_state_key(key) -> bool:
	key = str(key)
	return key in ["board", "hand", "pile"] or key.begins_with("pile_")

func _merge_extra_script(merged_scripts:Dictionary, extra_script:Dictionary) -> Dictionary:
	var base = merged_scripts
	var extra = extra_script
	for trigger in _ALTERANT_TRIGGERS:
		var base_trigger = base.get(trigger, null)
		var extra_trigger = extra.get(trigger, null)
		if typeof(base_trigger) != TYPE_DICTIONARY or typeof(extra_trigger) != TYPE_DICTIONARY:
			continue
		var base_all = base_trigger.get("all", null)
		var extra_all = extra_trigger.get("all", null)
		var new_base_trigger = base_trigger.duplicate(true)
		var new_extra_trigger = extra_trigger.duplicate(true)
		if typeof(extra_all) == TYPE_ARRAY:
			for state in base_trigger:
				if _is_script_state_key(state) and !extra_trigger.has(state):
					new_extra_trigger[state] = extra_all.duplicate(true)
		if typeof(base_all) == TYPE_ARRAY:
			for state in extra_trigger:
				if _is_script_state_key(state) and !base_trigger.has(state):
					new_base_trigger[state] = base_all.duplicate(true)
		if base == merged_scripts:
			base = merged_scripts.duplicate()
		if extra == extra_script:
			extra = extra_script.duplicate()
		base[trigger] = new_base_trigger
		extra[trigger] = new_extra_trigger
	return WCUtils.merge_dict(base, extra, true, true)

#returns scripts specific to this instance
func get_instance_runtime_scripts(trigger:String = "", filters:={}) -> Dictionary:
	return _get_extra_scripts(trigger, filters, true)


func set_ghost_card(card):
	_ghost_card = card
	#playable from its pile now: its highlight has to be refreshed
	wake_processing()

#a viewed card in a pile is shown faceup (IN_PILE / VIEWED_IN_PILE)
func set_is_viewed(value: bool) -> int:
	var retcode = .set_is_viewed(value)
	wake_processing()
	return retcode

func get_ghost_card():
	if is_instance_valid(_ghost_card):
		return _ghost_card
	return null				

func set_activity_script(script):
	activity_script = script
	if script:
		gameData.set_latest_activity_script(script)

# For boost cards to know who's calling them
var _current_activation_details = null
func set_current_activation(script):
	if _current_activation_details:
		var _error = 1
	_current_activation_details = script

func get_current_activation_details():
	return _current_activation_details
	
func remove_current_activation(script):	
	if _current_activation_details != script:
		var _error = 1
	_current_activation_details = null

#returns a list of active main schemes **from this card's perspective**
#typically it contains only one element, but in some cases (e.g. Tower defense)
# it might be multiple entries
# Also see Venom Goblin Scenario in Sinister Motives which has multiple main schemes
func get_active_main_schemes():
	var scenario = gameData.scenario
	if gameData.is_main_scheme_per_player():
		return gameData.get_main_schemes_for(self)
	if !self.is_encounter():
		return [gameData.get_main_scheme()]
	var setting = scenario.get_setting("encounter_requests_main_scheme", "")
	match setting:
		"all_main_schemes":
			return gameData.get_main_schemes()
		_:
			return [gameData.get_main_scheme()]
			

#############################
#FUNCTIONS USED DIRECTLY BY JSON SCRIPTS
# These might not be always directly called by the code but instead
# called as part of json script processing (through a .call run)
#############################

func is_attached(params := {}, script:ScriptObject= null) -> bool:
	var subject = get_param_subject(params, script)
	if !subject:
		return false

	if !subject:
		return false

	var host_str = params.get("host", "")
	var expected_host = null 
	if host_str:
		expected_host = get_param_subject({"subject": host_str}, script)

	if !subject.current_host_card:
		return false
		
	if host_str:
		return subject.current_host_card == expected_host
				
	return true

func is_character(params := {}, script:ScriptObject= null) -> bool:
	var subject = get_param_subject(params, script)
	if !subject:
		return false
			
	var type_code = subject.get_property("type_code", "")
	return is_character_type(type_code)

func is_ready(params := {}, script:ScriptObject= null) :
	var subject = get_param_subject(params, script)
	if !subject:
		return 0
			
	return !subject._is_exhausted

func is_exhausted(params := {}, script:ScriptObject= null):
	var subject = get_param_subject(params, script)
	if !subject:
		return 0
			
	return subject._is_exhausted

func is_token_status(params := {}, script:ScriptObject= null) -> int:
	var token_name = params.get("status_name", "")
	if !token_name:
		return 0

	var subject = get_param_subject(params, script)
	if !subject:
		return 0
	
	var forced_status = subject.get_property("force_" + token_name, 0)
	if forced_status:
		return 1
	
	#if a card gains stalwart, we remove its stunned and confused tokens immediately
	#I found that the easiest way to do it is to do it any time we check for the stunned/confused status
	if token_name in ["stunned", "confused"]:
		if subject.get_property("stalwart", 0, true):
			subject.tokens.mod_token(token_name, 0, true)			
	
	var trigger_value = subject.get_max_tokens(token_name)

	#if there is no max, we consider the trigger to be at 1
	if !trigger_value:
		trigger_value = 1

	var result = subject.tokens.get_token_count(token_name)

	if result >= trigger_value:
		return 1
	
	return 0
	 
	
func is_stunned(params := {}, script:ScriptObject= null) -> int:
	params["status_name"] = "stunned"
	return is_token_status(params, script)

func is_confused(params := {}, script:ScriptObject= null) -> int:
	params["status_name"] = "confused"
	return is_token_status(params, script)

func check_validity(params, script:ScriptObject= null) -> int:
	var subject = get_param_subject(params, script)
	if !subject:
		return 0
	if SP.check_validity(subject, params):
		return 1	
	return 0 

func get_property_from_current_attack(params = {}, script:ScriptObject  = null) -> int:
	var property = params.get("property", "")
	if !property:
		return 0
	var value = gameData.theStack.get_context_details("attack", property)
	if value == null:
		value = 0
	return value
	

func get_stage_level(params = {}, script:ScriptObject  = null) -> int:
	var subject = get_param_subject(params, script)
						
	if !subject:
		return 0	
	
	return subject.get_property("stage_int", 0)
	
func count_attachments(params = {}, script:ScriptObject = null) -> int:
	var subjects =  get_param_subjects(params, script)	
				
	if !subjects:
		return 0	
	
	var ret := 0
	
	if params.get("filter_state_attachment", []):
		for card in subjects:
			for attachment in card.attachments:
				var script_owner = self
				if script:
					script_owner = script.owner 
				if SP.check_validity(attachment, params, "attachment", script_owner):
					ret+= 1
	else:
		for card in subjects:
			ret += card.attachments.size()
	return(ret)

func is_hero_form(params = {}, script:ScriptObject = null) -> bool:
	var subject = get_param_subject(params, script)
					
	if !subject:
		return false	
	
	if "hero" == subject.properties.get("type_code", ""):
		return true
	return false
	
func is_alter_ego_form(params = {}, script:ScriptObject = null) -> bool:
	var subject = get_param_subject(params, script)

	if !subject:
		return false
		
	if "alter_ego" == subject.properties.get("type_code", ""):
		return true
	return false

func is_defending(params = {}, script:ScriptObject = null) -> bool:
	var subject = get_param_subject(params, script)

	if !subject:
		return false
		
	var current_defender = gameData.get_attack_defender()
	if !current_defender:
		return false
		
	return current_defender == subject

func get_script_bool_property(params, script:ScriptObject = null) -> bool:
	var property = params.get("property", "")
	if !property:
		return false
	return script.get_property(property, false)

func get_param_subject(params, script:ScriptObject = null):
	var subject = self
	
	if typeof(params) != TYPE_DICTIONARY:
		return subject
		
	if script and params.get("subject", ""):
		var subjects = script._local_find_subjects(0, CFInt.RunType.NORMAL, params)
		subject = subjects[0] if subjects else null
	return subject	

func get_param_subjects(params, script:ScriptObject = null):
	var subjects = [self]

	if typeof(params) != TYPE_DICTIONARY:
		return subjects
	
	if script and params.get("subject", ""):
		var new_subjects = script._local_find_subjects(0, CFInt.RunType.NORMAL, params)
		return new_subjects
	return subjects		

#1 if the subject card can be played by this card's controller where it is:
#in their hand, or as if it were in their hand (can_play_as_if_in_hand: it
#has a ghost card in their ghost hand, e.g. the top of Daredevil's Sense
#deck). Doesn't check its cost or timing (Deft Focus: "is there a card my
#discount can apply to")
func can_be_played(params = {}, script:ScriptObject = null) -> int:
	var subject = get_param_subject(params, script)
	if !subject:
		return 0
	var hero_id = str(get_controller_hero_id())
	var parent = subject.get_parent()
	if parent and parent.name.to_lower() == "hand" + hero_id:
		return 1
	var ghost = subject.get_ghost_card() if subject.has_method("get_ghost_card") else null
	if ghost and ghost.get_parent() and ghost.get_parent().name.to_lower() == "ghosthand" + hero_id:
		return 1
	return 0

func script_constraints(params = {}, script:ScriptObject = null):
	var subject = get_param_subject(params, script)
	if !subject:
		return false
		
	var result = WCScriptingEngine.script_constraints(subject, params)
	if result == CFConst.ReturnCode.CHANGED:
		return true
	return false

#1 if a card has the Team-Up keyword, 0 otherwise (the "team-up" property
#isn't set: the keyword is written "Team-Up (A and B)"). Uses the team_up
#constraint of its scripts (WCUtils.get_team_up_cards). params:
#- "subject": the card to check (default: the trigger, i.e. the card a
#  filter_func checks)
func is_team_up_card(params = {}, script:ScriptObject = null) -> int:
	var subject = self
	if script:
		var subject_params = {"subject": "trigger"}
		if typeof(params) == TYPE_DICTIONARY and params.get("subject", ""):
			subject_params = {"subject": params["subject"]}
		subject = get_param_subject(subject_params, script)
	if !is_instance_valid(subject):
		return 0
	return 1 if WCUtils.get_team_up_cards().has(subject.canonical_id) else 0

#1 if a card is named by the Team-Up keyword of another card, 0 otherwise
#(Dynamic Duo: "a Team-Up card and an ally named by that card's Team-Up
#keyword"). params:
#- "subject": the card to check (default: the trigger, i.e. the card a
#  filter_func checks)
#- "team_up_card": a subject (e.g. a variable saved before) with the Team-Up
#  keyword
func is_named_in_team_up(params = {}, script:ScriptObject = null) -> int:
	if typeof(params) != TYPE_DICTIONARY or !script:
		return 0
	var subject_params = {"subject": params.get("subject", "trigger")}
	var subject = get_param_subject(subject_params, script)
	var team_up_card = get_param_subject({"subject": params.get("team_up_card", "")}, script)
	if !is_instance_valid(subject) or !is_instance_valid(team_up_card):
		return 0
	var team_members = WCUtils.get_team_up_cards().get(team_up_card.canonical_id, [])
	if !team_members:
		return 0
	for name in [subject.get_property("shortname", ""), subject.canonical_name]:
		if name and name.to_lower() in team_members:
			return 1
	return 0

func is_first_player(params = {}, script:ScriptObject = null):
	var subject = get_param_subject(params, script)
	if !subject:
		return false
		
	var controller_id = subject.get_controller_hero_id()
	if controller_id == gameData.first_player_hero_id():
		return 1
	return 0

func is_player_card(params = {}, script:ScriptObject = null):
	var subject = get_param_subject(params, script)
	if !subject:
		return false
		
	var type = subject.get_property("type_code", "")
	return type in CFConst.PLAYER_CARD_TYPES

func is_aspect_card(params = {}, script:ScriptObject = null):
	var subject = get_param_subject(params, script)
	if !subject:
		return false
		
	var faction = subject.get_property("faction_code", "")
	return faction in CFConst.ASPECTS

func is_encounter(params = {}, script:ScriptObject = null):
	var subject = get_param_subject(params, script)
	if !subject:
		return false
		
	var type = subject.get_property("type_code", "")
	return type in CFConst.ENCOUNTER_CARD_TYPES

func count_unique_property_value(params, script:ScriptObject = null) -> int:
	var subjects = get_param_subjects(params, script)
	
	var property = params.get("property", "")
	if !property:
		return 0
	var count = {}
	for subject in subjects:
		var value = subject.get_property(property, 0)
		if !value:
			continue
		count[value] = 1
		
	return count.size()

#returns number of heroes on the team
#Todo Versus support
func get_team_size(params, script:ScriptObject= null) -> int:
	return gameData.get_team_size()

func count_engaged_minions(params, script:ScriptObject= null) -> int:
	var subject = get_param_subject(params, script)
	
	if !subject:
		return 0
	
	var controller_hero_id = subject.get_controller_hero_id()
	if controller_hero_id <1:
		return 0
	var my_cards = get_tree().get_nodes_in_group("group_enemies" + str(controller_hero_id))
	var count = 0
	for card in my_cards:
		if card.get_property("type_code", "") == "minion":
			count +=1
	return count

func count_most_common(params, script:ScriptObject= null) -> int:
	var subjects = get_param_subjects(params, script)
	
	if !subjects:
		return 0
	
	var counts = {}
	var max_value = 0
	var property = params.get("property", "")
	if not property:
		return 0
			
	for card in subjects:
		var value = card.get_property(property, "")
		if value:
			if !counts.has(value):
				counts[value] = 0
			counts[value]+= 1
			if counts[value] > max_value:
				max_value = counts[value]
				
	return max_value

#counts the different traits among the subjects
#(a trait shared by several subjects counts once)
func count_traits(params, script:ScriptObject= null) -> int:
	var subjects = get_param_subjects(params, script)
	var all_traits = {}
	for subject in subjects:
		if !subject:
			continue
		for trait in subject.get_all_traits():
			all_traits[trait] = true
	return all_traits.size()
			
	
func get_subject_int_property(params, script:ScriptObject= null) -> int:
	var subjects = get_param_subjects(params, script)
	
	var property = params.get("property", "")
	if !property:
		return 0
			
	var expected_value = params.get("property_value", "")	
			
	var count = 0
	for subject in subjects:
		#force the alterant check: a property the card doesn't print
		#(Rogue's trait_aerial/retaliate/stalwart from Touched) only exists
		#through alterants
		var value = subject.get_property(property, 0, true)
		if expected_value:
			if typeof(value) != typeof(expected_value):
				value = 0
			else:
				var comparison_type = params.get("comparison", "eq")
				var property_filters = {property: expected_value}
				if cfc.ov_utils.compare_string_properties (property_filters, subject,property, comparison_type):
					value = 1
				else:
					value = 0	
		if typeof(value) != TYPE_INT:
			if value:
				value = 1
			else:
				value = 0
		count+= value
	return count

func get_property_from_matrix(params, script:ScriptObject = null) -> int:
	var matrix = gameData.scenario.get_scenario_data("decision_matrix")
	if !matrix:
		return 0

	var subject = get_param_subject(params, script)
	if !subject:
		return 0
	
	var sequence = params.get("sequence", [])
	if !sequence:
		return 0
	var actual_sequence = []
	for element in sequence:
		var element_name = ""
		var variable = subject.get_subject_variable(element)
		if variable:
			if typeof(variable) == TYPE_STRING:
				element_name = variable
			elif typeof(variable) == TYPE_ARRAY:
				element_name = variable[0].canonical_name
		else:
			element_name = element

		if element_name:
			actual_sequence.append(element_name)
		else:
			var _error = 1
			return 0
	var expected_value = params.get("property_value", [])
	if !expected_value:
		return 0	
	
	var matrix_data = matrix.get(expected_value, [] )	
	if !matrix_data:
		return 0
	
	for attempt in matrix_data:
		if attempt.size() != actual_sequence.size():
			return 0
		var found = true
		for i in attempt.size():
			var str1 = attempt[i].to_lower()
			var str2 = actual_sequence[i].to_lower()
			if str1 != str2:
				found = false
				break
		if found:
			return 1
	return 0
		
	
	

func compare_subject_variables(params, script:ScriptObject = null) -> int:
	var subject = get_param_subject(params, script)
	if !subject:
		return 0
	
	var var_name1 = params.get("variable1", "")
	var var_name2 = params.get("variable2", "")
	#TODO handle comparison
	var _comparison = params.get("comparison", "eq")
	var result1 = subject.script_variables.get(var_name2, 0)
	var result2 = subject.script_variables.get(var_name1, 0)
	
	if typeof(result1) != typeof(result2):
		return 0
	match typeof(result1):
		TYPE_ARRAY:
			if result1.size() != result2.size():
				return 0
			for i in result1.size():
				var var1 = result1[i]
				var var2 = result2[i]
				if var1 != var2:
					return 0
			return 1
		TYPE_STRING:
			if result1.to_lower() != result2.to_lower():
				return 0
			return 1
		_:
			pass
			#TODO	
	
	return 0

func get_subject_variable(params, script:ScriptObject = null):
	var subject = get_param_subject(params, script)
	if !subject:
		return 0
	
	var var_name
	
	if typeof(params) == TYPE_STRING:
		var_name = params
	else:
		var_name = params.get("variable", "")
	var result = subject.script_variables.get(var_name, 0)
	
	return result
	
func get_subject_int_variable(params, script:ScriptObject= null) -> int:
	var subject = get_param_subject(params, script)
	if !subject:
		return 0
	
	var var_name = params.get("variable", "")
	var result = subject.script_variables.get(var_name, 0)
	if typeof(result) in [TYPE_INT, TYPE_REAL]:
		return result

	#for non numbers, we return a "bool" int equivalent
	if result:
		return 1
	return 0

func get_trigger_details_property(params, script:ScriptObject= null) -> int:
	if !script:
		return 0
	
	var trigger_details = script.trigger_details	
	var property = params.get("property", "")
	var expected_value = params.get("property_value", null)
	if !property:
		return 0
		

	var value = trigger_details.get(property, null)
	if expected_value == null:
		#missing (total_attack of an attack that isn't an enemy attack): 0
		if typeof(value) in [TYPE_INT, TYPE_REAL, TYPE_BOOL]:
			return int(value)
		return 0
	
	if value == expected_value:
		return 1
	return 0

#returns the property of a given subject
#returns the sum if multiple subjects	
func get_subject_int_printed_property(params, script:ScriptObject = null) -> int:
	var subjects = get_param_subjects(params, script)
	
	if !subjects:
		return 0
	
	var property = params.get("property", "")
	if !property:
		return 0
	
	var result = 0
	for subject in subjects:	
		var id = subject.get_property("_code", "")
		if !id:
			continue
		
		var card_data = cfc.get_card_by_id(id)
		var tmp_result = card_data.get(property, 0)
		if typeof(tmp_result) == TYPE_BOOL:
			if tmp_result:
				tmp_result = 1
			else:
				tmp_result = 0
		result += tmp_result
	return int(result)

#a scenario option. An option with a value per player (a dictionary keyed
#by player id, e.g. "previous_game_lost") gives the value of:
#  "player": a player id, or "my_hero" (default): the player of this card's
#      controller (owner if none)
#0 for an option or player not set
func get_scenario_option_value(params, script:ScriptObject = null) -> int:
	if !params.has("option_name"):
		return 0
	var result = gameData.scenario.get_scenario_option(params["option_name"])
	if typeof(result) == TYPE_DICTIONARY:
		result = result.get(str(_scenario_option_player_id(params.get("player", "my_hero"))), 0)
	if typeof(result) == TYPE_BOOL:
		return 1 if result else 0
	return result

func _scenario_option_player_id(player) -> int:
	if typeof(player) in [TYPE_INT, TYPE_REAL]:
		return int(player)
	var hero_id = get_controller_hero_id()
	if hero_id < 1:
		hero_id = get_owner_hero_id()
	var owner = gameData.get_hero_owner(hero_id)
	return owner.get_id() if owner else 0

#a value of the campaign log (CampaignState.get_int_value): counters,
#flags (1/0), the number of cards of a card list. 0 outside a campaign game.
#  "key": the log entry
#  "player": for player entries, "my_hero" (default: this card's
#      controller) or a player index (from 0)
func get_campaign_value(params, script:ScriptObject = null) -> int:
	var state = gameData.campaign
	if !state or !gameData.scenario.get_scenario_option("campaign"):
		return 0
	var key = str(params.get("key", ""))
	if !key:
		return 0
	var player = params.get("player", "my_hero")
	var player_index = 0
	if typeof(player) == TYPE_STRING:
		var hero_id = get_controller_hero_id()
		if hero_id < 1:
			hero_id = get_owner_hero_id()
		player_index = int(max(hero_id, 1)) - 1
	else:
		player_index = int(player)
	return state.get_int_value(key, player_index)

func count_cards(params, script:ScriptObject = null) -> int:
	var subjects = get_param_subjects(params, script)
	
	if !subjects:
		return 0
	
	return subjects.size()


func count_tokens(params, script:ScriptObject = null) -> int:
	var subjects = get_param_subjects(params, script)
	
	if !subjects:
		return 0
		
	var token_names = params.get("token_name", [])
	if typeof(token_names) == TYPE_STRING:
		token_names = [token_names]
	
	var count = 0
	for subject in subjects:	
		#when no token names are passed, we count all tokens, except engine internal ones
		if !token_names:
			token_names = subject.tokens.get_all_tokens(false).keys()
		for token_name in token_names:
			count+= subject.tokens.get_token_count(token_name)
	
	return count

func precompute_value(params, script:ScriptObject = null):
	if params.get("subject", "") != "interrupted_event":
		#unsupported for now
		return 0	

	var task = script

	if (!task):	
		return 0

	var find_by_name = 	params.get("func_find_in_definition","")
	if !find_by_name:
		return 0
		
	var path:Array = WCUtils.find_string_in_variant(task.script_definition,find_by_name )
	if path.size() <2:
		return 0
	path.pop_back()
	path.pop_back()
	var root = task.script_definition
	var to_request = ""
	for i in path.size():
		if i == path.size() -1:
			to_request = path[i]
		else:
			var subkey = path[i]
			root = root[subkey]
	
	var result = task.get_property(to_request, null, null, root)
	return result

func has_printed_script(params, script:ScriptObject = null) -> int:
	var subject = get_param_subject(params, script)
	if !subject:
		return 0
		
	var trigger_name = params.get("trigger_name", "")
	if !trigger_name:
		return 0
	
	var potential_scripts = cfc.set_scripts.get(subject.canonical_id,{}).get(trigger_name,{})	

	if potential_scripts:
		return 1
	return 0	
#returns true if this card (or script subject)'s property contains specified text
func property_contains(params, script:ScriptObject = null) -> int:
	var subjects = get_param_subjects(params, script)
	if !subjects:
		return 0
		
	var and_or =  params.get("and_or", "or")
	var values = params.get("value", [])
	if typeof (values) == TYPE_STRING:
		values = [values]

	var property = params.get("property", "")
	if !property:
		return 0
	


	if !values:
		return 0
		
	for subject in subjects:
		var text = subject.get_property(property, "", true)
		text = text.to_lower()
		for value in values:
			value = value.to_lower()
			if and_or == "or":
				if value in text:
					return 1
			else:
				if !value in text:
					return 0
	if and_or =="or":
		return 0
	return 1

func is_boost(params = {}, script:ScriptObject = null):
	var subject = get_param_subject(params, script)
	if !subject:
		return false
			
	return subject._is_boost

#returns true if this card (or script subject) has a given trait
func has_trait(params, script:ScriptObject = null) -> int:
	var subjects = get_param_subjects(params, script)
	if !subjects:
		return 0
		
	var and_or = "or"

	var traits = []
	match typeof(params):
		TYPE_DICTIONARY:
			and_or = params.get("and_or", and_or)
			traits = params.get("trait", "")
		TYPE_STRING:
			traits = params
		_:
			return 0

	if typeof(traits) == TYPE_STRING:
		traits = [traits]

	if !traits:
		return 0
	for subject in subjects:
		for trait in traits:
			trait = "trait_" + trait
			if and_or == "or":
				if subject.get_property(trait, 0, true):
					return 1
			else:
				if !subject.get_property(trait, 0, true):
					return 0
	if and_or == "or":
		return 0
	return 1

func count_trait(params, script:ScriptObject = null) -> int:	
	var subjects = get_param_subjects(params, script)
	if !subjects:
		return 0
	
			
	var traits = []
	match typeof(params):
		TYPE_DICTIONARY:
			traits = params.get("trait", "")
		TYPE_STRING:
			traits = params
		_:
			return 0

	if typeof(traits) == TYPE_STRING:
		traits = [traits]

	if !traits:
		return 0
		
	var count = 0
	for subject in subjects:
		for trait in traits:
			trait = "trait_" + trait
			if subject.get_property(trait, 0, true):
				count += 1
	return count

func identity_has_trait(params, script:ScriptTask = null) -> bool:
	var hero = get_controller_hero_card()
	return hero.has_trait(params)	

func get_hero_id(params, script:ScriptTask = null) -> int:
	var hero_name = params.get("card_name")
	if !hero_name:
		return 1 #default to avoid crashes

	var hero_card = cfc.NMAP.board.find_card_by_name(hero_name, true)
	if !hero_card:
		return 1 #default to avoid crashes
	
	return hero_card.get_controller_hero_id()	

func count_card_types(params, script:ScriptObject = null) -> int:
	var subjects = get_param_subjects(params, script)
	if !subjects:
		return 0
	var results = {}
	for subject in subjects:
		var value = subject.get_property("type_code", "")
		if not results.has(value):
			results[value] = 0
		results[value] += 1
	
	return results.size()
			

func count_different_aspects(params, script:ScriptObject = null) -> int:
	var subjects = get_param_subjects(params, script)
	if !subjects:
		return 0
	var aspects = {}
	for subject in subjects:
		var aspect = subject.get_property("faction_code", "")
		if aspect in CFConst.ASPECTS:
			if not aspects.has(aspect):
				aspects[aspect] = 0
			aspects[aspect] += 1
	
	return aspects.size()
			
		
func get_aspect_name(params, script:ScriptTask = null) -> String:
	var subject = self
	
	if script and params.has("subject"):
		subject = null
		var subjects = script._local_find_subjects(0, CFInt.RunType.NORMAL, params)
		if subjects:
			subject = subjects[0]
			
	if !subject:
		return ""
	
	var aspect = subject.get_property("faction_code", "").to_lower()
	if !(aspect in CFConst.ASPECTS):
		return ""
	return aspect

func card_is_in_play(params, script:ScriptTask = null) -> bool:
	var subject = get_param_subject(params, script)
			
	var card_name = params.get("card_name", "")
	if card_name:
		subject = cfc.NMAP.board.find_card_by_name(card_name)
		
	if !subject:
		return false
	if !subject.is_onboard():
		return false
		
	return true

func get_interrupted_event_property(params:Dictionary, _script:ScriptTask = null) -> int:
#	var script = get_current_activation_details()
	var event = gameData.theStack.get_current_interrupted_event()
	if !event:
		return 0
	var property = params.get("property", "")
	if !property:
		return 0
	
	var value = event.get(property, 0)
	return value


func current_activation_status(params:Dictionary, _script:ScriptTask = null) -> bool:
#	var script = get_current_activation_details()
	var script = gameData.get_latest_activity_script()
	if !script:
		return false
	var expected_activation_type = params.get("type", "")	
	var undefended = params.get("undefended", null)
	if null != undefended:
		expected_activation_type = "attack"
	
	match expected_activation_type:
		"attack":
			if not script.script_name in ["enemy_attack"]:
				return false
		"scheme":
			if not script.script_name in ["commit_scheme"]:
				return false
		"":
			pass			
		_:
			return false	
	
	if null != undefended:
		if undefended and script.subjects:
			if !script.has_tag("undefended"):
				return false
		if !undefended and !script.subjects:
			return false
			
	return true				 	

#returns true if this card was paid for with (at least) resources described by params
#e.g if you paid 3 physical plus 1 mental for a card, 
#it would say true to {"mental": 1}, to {"physical" : 2}, or to {"mental" :1, "physical": 1}
#but false to {"mental": 2}, or {"mental": 1, "wild": 1} 
func paid_with_includes(params:Dictionary, script:ScriptTask = null) -> int:
	var subject = get_param_subject(params, script)
	if !subject:
		return 0
		
	var paid_with = ManaPool.new()
	for data in subject._last_paid_with:
		var resource = data.get("resource", "")
		paid_with.add_manacost(resource)

	var compared_to = ManaCost.new()
	compared_to.init_from_dictionary(params)
	
	var result = paid_with.can_pay_total_cost(compared_to)
	if !result:
		return 0
	
	if !params.has("filter_state_source"):
		#no additional checks and we passed the rest
		return 1
	
	for data in subject._last_paid_with:
		var source = data["source"]
		var owner = script.owner if script else subject
		if SP.check_validity(source, params, "source", owner):
			return 1
	
	return 0
	
func get_overpaid_amount(params:Dictionary, script:ScriptTask = null) -> int:
	if ! _last_cost:
		_last_cost = ManaCost.new()

	var paid_with = ManaPool.new()
	for data in _last_paid_with:
		var resource = data.get("resource", "")
		paid_with.add_manacost(resource)
		
	var remaining_mana = paid_with.can_pay_total_cost(_last_cost)
	var result = 0
	
	var resource_type = params.get("resource", "")
	if resource_type:
		result = remaining_mana.get_resource(resource_type)
		if resource_type != "wild":
			result += remaining_mana.get_resource("WILD")
			
	else:
		result = remaining_mana.converted_mana_cost()
	return result
	
func count_paid_resources(params:Dictionary, script:ScriptTask = null) -> int:
	var subject = get_param_subject(params, script)
	if !subject:
		return 0
		
	var paid_with = ManaPool.new()
	
	
	for data in subject._last_paid_with:
		var source = data["source"]
		var resource = data["resource"]
		if params.has("filter_state_source"):
			var owner = script.owner if script else subject
			if !SP.check_validity(source, params, "source", owner):
				continue			
		paid_with.add_manacost(resource)		

	
	var cost_filters = params.get("filters", {})
	if cost_filters:
		paid_with.filter(cost_filters)

	return paid_with.converted_mana_cost()
	

#number of different resource types (energy, mental, physical, wild)
#used to pay for the subject (Jubilee). Wild counts as its own type.
#Summing paid_with_includes per type doesn't work for this: a wild
#resource "includes" every type, so a single wild would count as 4
func count_paid_resource_types(params:Dictionary, script:ScriptTask = null) -> int:
	var subject = get_param_subject(params, script)
	if !subject:
		return 0

	var paid_with = ManaPool.new()
	for data in subject._last_paid_with:
		paid_with.add_manacost(data.get("resource", null))
	paid_with.pool[ManaCost.ResourceMana.UNCOLOR] = 0
	return paid_with.count_resource_types()

func count_printed_resources(params:Dictionary, script) -> int:
	var mana = ManaCost.new()
	var subjects = get_param_subjects(params, script)
	if !subjects:
		return 0
			
	for subject in subjects:
		var printed_resource = subject.get_printed_resource_value_as_mana()
		mana.add_manacost(printed_resource)
	var count = 0
	var resource_types = params.get("resource_type", [])
	if resource_types:
		if typeof(resource_types) == TYPE_STRING:
			resource_types = [resource_types]
		for resource_type in resource_types:
			count += mana.get_resource(resource_type)
	else:
		count = mana.converted_mana_cost()
	return count
	
#1 if a printed resource of the subject card beats a printed resource of the
#"other" card. "beats": {winner type: [types it beats]}
#(Rock, Paper, Scissors: mental beats physical, physical beats energy,
#energy beats mental, wild beats the three others)
#A single function: conditions spread over nested "if" tasks can't add up
#to a variable, the nested tasks resolve later on the stack
func printed_resources_beat(params:Dictionary, script = null) -> int:
	var subjects = get_param_subjects(params, script)
	var others = get_param_subjects({"subject": params.get("other", "")}, script)
	if !subjects or !others:
		return 0
	var beats = params.get("beats", {})
	for subject in subjects:
		if !(is_instance_valid(subject) and typeof(subject) == TYPE_OBJECT and subject.has_method("get_printed_resource_value_as_mana")):
			continue
		var mana = subject.get_printed_resource_value_as_mana()
		for other in others:
			if !(is_instance_valid(other) and typeof(other) == TYPE_OBJECT and other.has_method("get_printed_resource_value_as_mana")):
				continue
			var other_mana = other.get_printed_resource_value_as_mana()
			for winner in beats:
				if !mana.get_resource(winner):
					continue
				var losers = beats[winner]
				if typeof(losers) == TYPE_STRING:
					losers = [losers]
				for loser in losers:
					if other_mana.get_resource(loser):
						return 1
	return 0

#lowest / highest count among several tokens of the subject ("token_names")
#(Tic-Tac-Toe: a resource type with no space left, all types with 2 or less)
func min_token_count(params:Dictionary, script = null) -> int:
	return _token_count_extreme(params, script, true)

func max_token_count(params:Dictionary, script = null) -> int:
	return _token_count_extreme(params, script, false)

func _token_count_extreme(params:Dictionary, script, lowest:bool) -> int:
	var subject = get_param_subject(params, script)
	if !is_instance_valid(subject) or !subject.tokens:
		return 0
	var result = null
	for token_name in params.get("token_names", []):
		var count = subject.tokens.get_token_count(token_name)
		if result == null or (lowest and count < result) or (!lowest and count > result):
			result = count
	return result if result != null else 0

func count_boost_icons(params:Dictionary, script) -> int:
	var subjects = get_param_subjects(params, script)
	if !subjects:
		return 0
	var count = 0
	
	var count_star_icons = params.get("count_star_icons", false)
		
	for subject in subjects:
		var boost_icons = subject.get_property("boost", 0)
		count+= boost_icons
		if count_star_icons:
			var star = 1 if subject.get_property("boost_star", false) else 0
			count += star

	return count	

#the number of [crisis], [acceleration], [amplify] and [hazard] icons in play
#(Deadpool: Barely a Scratch, Da Bomb, 'Pool Inspection, Bazooka, Laser
#Swords). Each icon counts, not each card with an icon. Tucked cards and
#boost cards are not in play. "icons": a subset of the icon properties
func count_scheme_icons(params:Dictionary, script = null) -> int:
	var icons = params.get("icons", ["scheme_crisis", "scheme_acceleration", "scheme_amplify", "scheme_hazard"])
	if typeof(icons) == TYPE_STRING:
		icons = [icons]
	var total = 0
	for card in cfc.NMAP.board.get_all_cards():
		if card.is_boost() or card.is_inactive_attachment():
			continue
		for icon in icons:
			var value = card.get_property(icon, 0, true)
			if typeof(value) in [TYPE_INT, TYPE_REAL]:
				total += int(value)
	return total

func count_resource_types(params:Dictionary, script) -> int:
	var mana = ManaCost.new()
	var subjects = script._local_find_subjects(0, CFInt.RunType.NORMAL, params)	
	for subject in subjects:
		var printed_resource = subject.get_printed_resource_value_as_mana()
		mana.add_manacost(printed_resource)
	var count = mana.count_resource_types()
	return count
	
func get_sustained_damage(params:Dictionary = {}, script = null) -> int:
	var subject = get_param_subject(params, script)
	if !subject:
		return 0
		
	return subject.tokens.get_token_count("damage")

#returns how much damage this card can sustain before reaching zero life
# returns 0 if <= 0
#for multiple targets, returns the sum (<0 converted to 0 for each target before sum)
func get_remaining_damage(params:Dictionary = {}, script = null) -> int:
	var subjects = get_param_subjects(params, script)
	
	if !subjects:
		return 0
	
	var total = 0
	for subject in subjects:
		var current_damage = subject.tokens.get_token_count("damage")
		var health = subject.get_property("health", 0)
		var diff = health - current_damage
		if diff <= 0:
			diff = 0
		if !diff:
			#semi hack for 4 Horsemen 
			var minimum_override = subject.get_property("minimum_hit_points_override", 0, true)
			diff+= minimum_override
		total+=diff
	return total

#
# RESOURCE FUNCTIONS
#

func set_last_paid_with(manacost_array:Array, expected_cost = null):
	_last_paid_with = manacost_array
	_last_cost = expected_cost
#	scripting_bus.emit_signal(
#			"card_selected",
#			self,
#			{"selected_cards": selected_cards}
#	)

#resource lock
#checks to see if a given card is being used a payment, in which case
#it is locked from being used in other scripts ( etc...)
var _locked_for_resource = null

#checks to see if a given card is being used a payment, in which case
#it is locked from being used in other scripts *as a subject*
var _lockable_for_subject = true


#token locks this card's resource script put on cards, its own or another
#one's (Phoenix: the power of Phoenix Force): [{drawer, token_name, signature}]
var _payment_token_locks := []

func remove_resource_lock():
	_locked_for_resource = null
	#tokens.remove_resource_lock() only clears this card's own tokens: a lock
	#on another card's tokens stayed after the payment, and blocked the next
	#use of those tokens (Phoenix Firebird "Ready Phoenix" paid with Phoenix's
	#resource: its own "spend 1 power" cost failed, 1 power left instead of 0)
	for lock in _payment_token_locks:
		if is_instance_valid(lock["drawer"]):
			lock["drawer"].unlock_for_payment(lock["token_name"], lock["signature"])
	_payment_token_locks = []

func _lock_tokens_for_payment(target, token_name, modification, task, owner = null):
	var signature = target.tokens.lock_for_payment(token_name, modification, task, owner)
	#the lock is renewed each time the payment is primed again
	for lock in _payment_token_locks:
		if lock["drawer"] == target.tokens and lock["token_name"] == token_name \
				and lock["signature"] == signature:
			return
	_payment_token_locks.append({
		"drawer": target.tokens,
		"token_name": token_name,
		"signature": signature
	})

#script can either be a script object (in which case its owner will be computed)
#or a dict script definition (in which case the owner object also needs to be passed as parameter)			
func set_resource_lock(script, owner = null):
	
	#special use case introduced to "lock" token uses for SpiderHam
	#this is to avoid use cases where the player can use the same token both to pay
	#for a card cost AND to pay for its text effect (e.g "I don't think so!")
	
	#special mana: not locking for now... but this might lead to issues?
	#TODO we should lock for special use case as well
	var special_mana = get_resource_value_as_int_special("get_mana", script)
	if special_mana:
		return

	var sceng = _get_resource_sceng(script)
	if sceng:		
		if (sceng.can_all_costs_be_paid):
			for script in sceng.scripts_queue:
				if script.is_cost and script.script_name in ["mod_tokens"]:
					var token_name = script.script_definition["token_name"]
					var modification = script.retrieve_integer_property("modification")
					var subjects = script.subjects
					for s in subjects:
						_lock_tokens_for_payment(s, token_name, modification, script, owner)

	var signature = WCUtils.script_signature(script, owner)
	_locked_for_resource = signature
	


#the token part of set_resource_lock, decided from the board and the payment
#data only (not from what this client primed in a payment window), so that
#every client makes the same reservation. Same signatures as
#set_resource_lock: the deciding client's window lock is simply renewed
func lock_tokens_for_network_payment(script):
	#special payments do not lock (see set_resource_lock)
	if _get_network_resource_special_data(script):
		cfc.LOG("{payment} " + canonical_name + ": special payment, no token lock", true)
		return
	if get_potential_scripts("precompute_resource_special"):
		cfc.LOG("{payment} " + canonical_name + ": has precompute_resource_special, no token lock", true)
		return
	var sceng = _get_resource_sceng(script)
	if !sceng or !sceng.can_all_costs_be_paid:
		cfc.LOG("{payment} " + canonical_name + ": resource script " + ("cannot be paid" if sceng else "missing") + ", no token lock", true)
		return
	var locked = 0
	for task in sceng.scripts_queue:
		if task.is_cost and task.script_name in ["mod_tokens"]:
			var token_name = task.script_definition["token_name"]
			var modification = task.retrieve_integer_property("modification")
			var targets = task.subjects
			#the cost check may leave "self" unprimed
			if !targets and task.script_definition.get("subject", "") == "self":
				targets = [self]
			for s in targets:
				_lock_tokens_for_payment(s, token_name, modification, task)
				locked += 1
				cfc.LOG("{payment} " + canonical_name + ": locked " + str(modification) + " " + token_name + " on " + s.canonical_name, true)
	if !locked:
		cfc.LOG("{payment} " + canonical_name + ": no token cost in its resource script, no token lock", true)

func is_subject_locked_as_resource(script,owner = null):
	return is_resource_locked(script, owner, true)
#script can either be a script object (in which case its owner will be computed)
#or a dict script definition (in which case the owner object also needs to be passed as parameter)				
func is_resource_locked(script, owner = null, only_check_subject = false):
	if !_locked_for_resource:
		return false
	
	if !script:
		return false
	
	var script_definition = script
	if typeof(script_definition) != TYPE_DICTIONARY:
		script_definition = script.script_definition
			
	if script_definition.has("network_prepaid"):
		return false
		
	var signature = WCUtils.script_signature(script, owner)
	if _locked_for_resource != signature:
		if only_check_subject:
			return _lockable_for_subject 
		return true
	
	return false
	
func _window_selection_confirmed(window, details):
	var selected_cards = details.get("selected_cards", [])
	

	if (!self in selected_cards) and (self != window.get_script_owner()):
		#clean whatever cache might be remaining from payment attempt, when I'm not concerned
		refresh_special_mana_resource_cache()

	if !self in selected_cards:
		return
	var script = window.my_script
	if !script:
		return
	if script.script_name == "pay_as_resource":
		set_resource_lock(script)

func pay_as_resource(script):
	if is_resource_locked(script):
		return null
		
	cfc.add_ongoing_process(self, "pay_as_resource")

	#complex resource paid through the stack: every client (the one who chose
	#included) rebuilds the special payment from the choices in network_prepaid
	var special_data = _get_network_resource_special_data(script)
	if special_data:
		_cache_resource_value = {}
		_resource_special_precompute_cache = {}
		var special_sceng = _build_resource_special_sceng_from_network(script, special_data)
		if special_sceng:
			set_resource_special_sceng(special_sceng)
		else:
			cfc.LOG("{error} " + canonical_name + ": could not rebuild its special resource payment from network_prepaid", true)

	#generate a summary of resources generated
	var result_mana:ManaCost = get_resource_value_as_mana(script)


	#reload and re_run the script from scratch, up to execution
	#var exe_sceng = self.execute_scripts(self, "resource", {})	
	#below is a convoluted way to force execute the sript locally without going through the network stack,
	#specifically for payments
	#two reasons for that:
	#1) spare a network trip
	#2) because of the Network delay, I suspect I've seen bugs where the payment is processed
	# after the card is played, leading to desync between the players
	var pay_trigger_details = {}
	var hero_id = 0
	var owner_card = script.owner
	if owner_card:
		hero_id = owner_card.get_controller_hero_id()
	else:
		owner_card = self
	if hero_id:
		pay_trigger_details = {"for_hero_id" : hero_id}

	var context_uid =  script.get_property("context_uid")
	if context_uid:
		pay_trigger_details["context_uid"] = context_uid
	#either pay the special resource, or go through the normal process
	var paid_special_resource = get_resource_value_as_int_special("execute", script)

	if !paid_special_resource:
		var exe_sceng = self.execute_scripts_no_stack(owner_card, "resource", pay_trigger_details)				
		while exe_sceng is GDScriptFunctionState && exe_sceng.is_valid():
			exe_sceng  = exe_sceng.resume()	

	var state_exec = get_state_exec()
	if state_exec == "hand":	
		self.discard()

	
	remove_resource_lock()
	tokens.remove_resource_lock()
	
	cfc.remove_ongoing_process(self, "pay_as_resource")
	var trigger_details = script.trigger_details.duplicate()
	trigger_details.erase("network_prepaid")
	if !result_mana:
		#should never happen: seen once after two decisions were answered out
		#of order in a 2 player game (Justice Served paid with Determination)
		cfc.LOG("{error} " + canonical_name + " paid as a resource without a resource value", true)
		trigger_details["converted_amount"] = 0
		return result_mana
	trigger_details["converted_amount"] = result_mana.converted_mana_cost()
	scripting_bus.emit_signal_on_stack("paid_as_resource", self, trigger_details)
	return result_mana

func _get_resource_sceng(script = null):	
	return _get_script_sceng( "resource", script)

func _get_script_sceng(trigger, script = null, run_bg_cost_check = true, extra_trigger_details := {}):
	#var my_state = _state if _state else get_state_exec()
	var trigger_card = script.owner if script else self
	var trigger_details = extra_trigger_details.duplicate()
	var card_scripts = retrieve_filtered_scripts(trigger_card, trigger, trigger_details)	
	var state_scripts = get_state_scripts(card_scripts, trigger_card, trigger_details)
	
	if !state_scripts:
		return null
	
	var sceng = cfc.scripting_engine.new(
		state_scripts,
			self,
			trigger_card,
			trigger_details)	
	
	if run_bg_cost_check:		
		common_pre_run(sceng)
		
		var func_return = sceng.execute(CFInt.RunType.BACKGROUND_COST_CHECK)
		while func_return is GDScriptFunctionState && func_return.is_valid():
			func_return = func_return.resume()			
	
	return sceng



#computes how much resources this card would generate as part of a payment
#this uses its "resource" script in priority (for card that have either special resource abilities,
#or cards that modify their resource based on some scripted conditions - e.g. The Power of Justice
func get_resource_value_as_mana(script):
	if is_resource_locked(script):
		return null
		
	var cache_key = {
		"owner": script.owner
	}.hash()
	
	if _cache_resource_value.has(cache_key):
		return _cache_resource_value[cache_key]

	_cache_resource_value[cache_key] = get_resource_value_as_mana_no_cache(script)
	return _cache_resource_value[cache_key]

func get_resource_value_as_mana_no_cache(script, precompute_method = ""):
	if is_resource_locked(script):
		return null

	var result_mana = null
	
	if !precompute_method:		
		result_mana = get_resource_value_as_int_special("get_mana", script)
	
	if !result_mana:		
		var my_state = get_state_exec()
		var sceng:ScriptingEngine
		if precompute_method:
			sceng = _get_script_sceng(precompute_method, script)
		else:
			sceng = _get_resource_sceng(script)
		
		#whether this card, once chosen to pay, can still be a subject of
		#the script it pays for. Only decided by the script that will
		#actually pay: a precompute_resource_special whose condition fails
		#(no sceng) must not overwrite what the "resource" script decided.
		#It did for SP//dr Suit paying with a single Interface upgrade:
		#set_resource_lock recomputed the special value, flipped this back to
		#true, and Limitless Stamina could not ready the hero that paid for it
		var lockable_for_subject = true
		
		if sceng:		
			if (sceng.can_all_costs_be_paid):
				
				#alternate means of payment (i.e. not discarding from hand) do not discard, by default, and therefore can be subjects
				lockable_for_subject = false			
				#But there are exceptions where the payment involves discarding, moving, etc...
				#which would invalidate it as a subject
				for task in sceng.scripts_queue:
					if task.script_name in ["discard", "move_to_container"]:
						lockable_for_subject = true
				
				result_mana = compute_resource_value_as_mana(sceng)		

		if sceng or !precompute_method:
			_lockable_for_subject = lockable_for_subject
		
		#if the compute didn't get through, we return the regular printed value
		if !result_mana and (my_state == "hand"):	
			result_mana = get_printed_resource_value_as_mana({}, script)	
	
	if result_mana:
		var trigger_object = script.trigger_object
		if trigger_object:
			if trigger_object.get_property("double_wild_resources",0):
				result_mana.add_resource("wild", result_mana.get_resource("wild"))
	
	
	return result_mana


#computes how much mana a specific sceng would return when paid as part of a cost
#This assumes the sceng has been primed
func compute_resource_value_as_mana(sceng):
	if !sceng:
		return null
			
	if (!sceng.can_all_costs_be_paid):
		return null
								 
	# run in precompute mode to try and calculate how much resources this would give us
	var func_return = sceng.execute(CFInt.RunType.PRECOMPUTE)
	while func_return is GDScriptFunctionState && func_return.is_valid():
		func_return = func_return.resume()
		
	var results = sceng.get_precompute_objects()
	if !results:
		return null

	var result_mana:ManaCost = ManaCost.new()
	for result in results:
		if result as ManaCost:
			result_mana.add_manacost(result)
	return result_mana

func refresh_special_mana_resource_cache():
	
	#special mana cost cancel
	if canonical_name == "Organizational Support":
		var _tmp = 1
	_resource_special_precompute_cache = {}				
	set_resource_special_sceng(null)	

#the cards this card's special payment (primed in a payment window) uses up:
#the cards Organizational Support exhausts. The same payment can't use them
#again (Support Staff exhausted for Organizational Support, then paying with
#its own resource)
func get_payment_reserved_subjects() -> Array:
	var result = []
	if !_resource_special_sceng:
		return result
	for task in _resource_special_sceng.scripts_queue:
		if !task.is_cost:
			continue
		for subject in task.subjects:
			if typeof(subject) == TYPE_OBJECT and is_instance_valid(subject) \
					and subject != self and !subject in result:
				result.append(subject)
	return result

func set_resource_special_sceng(new_sceng):
	if _resource_special_sceng:
		if !new_sceng:
			var _erase = 1
		else:
			var _error = 1
	else:
		if new_sceng:
			var _new = 1		
	_resource_special_sceng = new_sceng
	
		

#multiplayer: the choices made for this card's special resource payment
#(resource_special script primed in the payment window), so that every client
#pays it the same way. null if this card has no special payment in progress
func get_resource_special_network_data():
	if !_resource_special_sceng:
		return null
	var prepaid_uids = []
	for entry in _resource_special_sceng.network_prepaid:
		var subjects = entry.get("subjects", null)
		if subjects != null:
			subjects = guidMaster.array_of_objects_to_guid(subjects, true)
		prepaid_uids.append({"is_valid": entry.get("is_valid", true), "subjects": subjects})
	if !prepaid_uids:
		return null
	return {
		"network_prepaid": prepaid_uids,
		"stored_integers": _resource_special_sceng.stored_integers.duplicate()
	}

#the special payment data for this card in a pay_as_resource task that came
#through the stack, null if none
func _get_network_resource_special_data(script):
	if !script or typeof(script) == TYPE_DICTIONARY:
		return null
	var prepaid = script.script_definition.get("network_prepaid", null)
	if typeof(prepaid) != TYPE_DICTIONARY:
		return null
	var special = prepaid.get("special", {})
	if typeof(special) != TYPE_DICTIONARY:
		return null
	return special.get(guidMaster.get_guid(self), null)

#the resource_special script engine, primed from the choices sent over the
#network instead of asking the player again
func _build_resource_special_sceng_from_network(script, special_data):
	var trigger_card = script.owner if script else self
	var card_scripts = retrieve_filtered_scripts(trigger_card, "resource_special", {})
	var state_scripts = get_state_scripts(card_scripts, trigger_card, {})
	if !state_scripts:
		return null
	var prepaid = special_data.get("network_prepaid", [])
	if prepaid.size() != state_scripts.size():
		cfc.LOG("{error} " + canonical_name + ": special resource prepaid has " + str(prepaid.size()) \
				+ " entries for " + str(state_scripts.size()) + " tasks", true)
		return null
	var sceng = cfc.scripting_engine.new(
			state_scripts,
			self,
			trigger_card,
			{"network_prepaid": prepaid.duplicate(true)})
	sceng.stored_integers = special_data.get("stored_integers", []).duplicate()
	sceng.network_prepaid_prime()
	return sceng

#params (mode "prime"): "excluded_subjects", the cards already used for the
#same payment, which this card's special payment can't use too
func get_resource_value_as_int_special(mode, script, params := {}):
	var cache_key = {
		"owner": script.owner
	}.hash()

	if canonical_name == "Organizational Support" and script.owner.canonical_name == "Wong":
		var _tmp = 1
		
	match mode:
		"get_mana":
			if !_resource_special_sceng: #Doesn't exist or not computed yet
				if !get_potential_scripts("precompute_resource_special"):
					return null
				if _resource_special_precompute_cache.has(cache_key):
					return _resource_special_precompute_cache[cache_key]
				_resource_special_precompute_cache[cache_key] = get_resource_value_as_mana_no_cache(script, "precompute_resource_special")
				return _resource_special_precompute_cache[cache_key]		
			var result = compute_resource_value_as_mana(_resource_special_sceng)
			return result				
		"prime":
			_cache_resource_value.erase(cache_key)	
			_resource_special_precompute_cache.erase(cache_key)	
			var extra_details = {}
			if params.get("excluded_subjects"):
				extra_details[CFConst.PAYMENT_EXCLUDED_SUBJECTS] = params["excluded_subjects"]
			set_resource_special_sceng(_get_script_sceng("resource_special", script, false, extra_details))
			if !_resource_special_sceng:
				return null		
			var sceng_return = _resource_special_sceng.execute(CFInt.RunType.PRIME_ONLY)
			#if not sceng.all_tasks_completed:
			if sceng_return is GDScriptFunctionState && sceng_return.is_valid():				
				yield(sceng_return,"completed")			
		"cancel":
			_cache_resource_value = {}
			_resource_special_precompute_cache = {}				
			set_resource_special_sceng(null)
		"execute":
			_cache_resource_value = {}
			_resource_special_precompute_cache = {}			
			var sceng = _resource_special_sceng
			if !sceng:
				return null
			#TODO more subtlety here?	
			var force_user_interaction_required = false	
			if sceng.user_interaction_status == CFConst.USER_INTERACTION_STATUS.DONE_INTERACTION_NOT_REQUIRED:
				if force_user_interaction_required:
					sceng.user_interaction_status = CFConst.USER_INTERACTION_STATUS.DONE_AUTHORIZED_USER
						
			#TODO might need to use stack for other users?
			var use_stack = false
			var run_type = CFInt.RunType.NORMAL
			if use_stack:
				pass
#				var func_return = add_script_to_stack(sceng, run_type, trigger, trigger_details, action_name, checksum)
#				while func_return is GDScriptFunctionState && func_return.is_valid():
#					func_return = func_return.resume()
			else:
				var sceng_return = sceng.execute(run_type)
				while sceng_return is GDScriptFunctionState && sceng_return.is_valid():
					sceng_return = sceng_return.resume()				
			set_resource_special_sceng(null)
			return true
		
			
		

		
func get_resource_value_as_int(script):
#	if (canonical_name == "The Power of Justice" and get_state_exec() == "hand"):
#		var _tmp = 1
	var result_mana:ManaCost = get_resource_value_as_mana(script)
	
	if !result_mana:		
		return 0
	
	return result_mana.converted_mana_cost()


func merge_params_with_override(func_name, trigger, params):
	var function_override = gameData.theGameObserver.get_function_override(func_name, trigger)
	if !function_override:
		return params
	
	var additional_params = function_override.get("additional_params", {})
	for key in additional_params:
		params[key] = additional_params[key]	
	
	return params

func get_printed_resource_value_as_mana(params:Dictionary = {}, script= null):
	var subject = get_param_subject(params, script)
	
	#TODO we might have to do something more generic eventually for this
	params = merge_params_with_override("get_printed_resource_value_as_mana", subject, params)
				
	var resource_dict = {}
	for resource_name in ManaCost.RESOURCE_TEXT:
		var lc_name = resource_name.to_lower()
		var value = get_property("resource_" + lc_name, 0)
		var modifiers = params.get("per_resource_modifier", {}).get(lc_name, "")
		if modifiers:
			var multiplier = modifiers.get("multiplier", 1)
			value = value * multiplier
		if value:
			resource_dict[lc_name] = value
	var resource_mana = ManaCost.new()
	resource_mana.init_from_dictionary(resource_dict)
	return resource_mana

func get_printed_resource_value_as_int(script):
	var total = 0
	for resource_name in ManaCost.RESOURCE_TEXT:
		var lc_name = resource_name.to_lower()
		total += get_property("resource_" + lc_name, 0)
	return total

#
# OTHER FUNCTIONS
#

func display_debug(msg):
	gameData.display_debug("(WCCard - " + canonical_name +") " + msg)



func get_remaining_threat():
	var current_threat = self.tokens.get_token_count("threat")
	return current_threat

#used for some scripts
func get_remaining_indirect_damage():
	return get_remaining_damage()

# "assign_any_damage" in scripts
#assigning "any" damage means we can go over the limit.
#As such, remaining is always non zero	
func get_remaining_any_damage():
	return 666	
	
func get_max_hand_size():
	var max_hand_size = get_property("max_hand_size", 0)
	var hand_size =  get_property("hand_size", 0)

	if max_hand_size:
		hand_size = min(max_hand_size, hand_size)
		
	return hand_size

func init_token_drawer():
	#set token drawer to disable manipulation buttons
	tokens.show_manipulation_buttons = false

func get_keywords () -> Dictionary:
	return get_property("keywords", {})

func get_keyword(name):
	var keywords:Dictionary = get_keywords ()
	return keywords.get(name.to_lower(), false)
	
func get_unique_name() -> String:
	var subname = get_property("subname")
	if !subname:
		subname = ""		
	return canonical_name + " - " + subname

func get_nemesis_minions(in_play_only:= true):
	var nemesis_data = get_nemesis_data()
	var result = []
	var my_nemesis = nemesis_data["nemesis"]
	if !in_play_only:
		return my_nemesis
		
	for nemesis in my_nemesis:
		if nemesis.is_onboard():
			result.append(nemesis)
	return result

func get_nemesis_data():	
	var raw_nemesis_data = cfc.get_nemesis_data(canonical_id)
	if !raw_nemesis_data:
		return {}			

	var my_nemesis = []
	var my_nemesis_scheme = null
	var other_nemesis_cards = []	
	
	for card in cfc.NMAP.board.get_all_cards(true):		
		if card.canonical_id in raw_nemesis_data["nemesis_minions"]:
			my_nemesis.append(card)
		elif card.canonical_id in raw_nemesis_data["nemesis_schemes"]:
			my_nemesis_scheme = card
		elif card.canonical_id in raw_nemesis_data["nemesis_others"]:
			other_nemesis_cards.append(card)

	return {
		"nemesis": my_nemesis,
		"nemesis_scheme":my_nemesis_scheme,
		"nemesis_other":other_nemesis_cards
	}	


func get_guid():
	return guidMaster.get_guid(self)

#used for save/load	
func export_to_json():
	var owner_hero_id = self.get_owner_hero_id()
	var card_id = self.properties.get("_code", "")
	var tokens_to_json = self.tokens.export_to_json() if self.tokens else {}
	var card_description = {
		"card" : canonical_name + " #" + card_id,
		"owner_hero_id": owner_hero_id,
		"guid": get_guid()
	}
	if is_exhausted():
		card_description["exhausted"] = true
	if is_inactive_attachment():
		card_description["inactive_attachment"] = true		
	if is_viewed:
		card_description["is_viewed"] = true
	
	if (tokens_to_json):
		card_description["tokens"] = tokens_to_json
	
	if (self.current_host_card):
		card_description["host"] = current_host_card.properties.get("_code")
		card_description["host_guid"] = current_host_card.get_guid()
		
	if self.encounter_status != gameData.EncounterStatus.NONE:
		card_description["encounter_status"] = self.encounter_status

	if is_onboard_facedown():
		card_description["facedown_properties"] = self.properties
	
	if script_variables:
		card_description["script_variables"] = {}
		for key in script_variables:
			var value = script_variables[key]
			match typeof(value):
				TYPE_ARRAY:
					value = guidMaster.array_of_objects_to_guid(value)
				
			card_description["script_variables"][key] = value
	
	if extra_scripts:
		card_description["extra_scripts"] = extra_scripts
		card_description["extra_scripts_uid"] = extra_script_uid
		
	#visual-only alterants (trait_aerial) are refreshed within a per frame
	#budget, so each client gets to them at a different time: they stay out
	#of the saved board (and of the systems check hash). They come back on
	#their own after a load.
	var saved_dummy_alterants = {}
	for alterant in _dummy_alterants_cache:
		if !alterant in VISUAL_DUMMY_ALTERANTS:
			saved_dummy_alterants[alterant] = _dummy_alterants_cache[alterant]
	if saved_dummy_alterants:
		card_description["_dummy_alterants_cache"] = saved_dummy_alterants
		
	return card_description

func load_from_json(card_description):
	if (tokens):
		_ready_load_from_json(card_description)
	else:
		_on_ready_load_from_json = card_description
	return self

func _ready_load_from_json(card_description: Dictionary = {}):
	if (!card_description):
		card_description = _on_ready_load_from_json
	if !card_description:
		return self

	#owner_id and card_id should already be done or this card wouldn't exist
	var tokens_to_json = card_description.get("tokens", {})
	if (tokens_to_json):
		tokens.load_from_json(tokens_to_json)


	var exhausted = card_description.get("exhausted", false)
	if exhausted:
		# 2nd paramters set to false: 
		# we don't start the tween here to give time for the card to arrive on board
		exhaustme(false, false) 
	else:
		readyme()

	var inactive_attachment = card_description.get("inactive_attachment", false)
	set_is_inactive_attachment(inactive_attachment)

	var viewed = card_description.get("is_viewed", false)
	if viewed:
		set_is_viewed(true)
	else:
		set_is_viewed(false)
			
	self.encounter_status = int(card_description.get("encounter_status", gameData.EncounterStatus.NONE))

	var facedown_properties = card_description.get("facedown_properties", {})
	if facedown_properties:
		set_is_faceup(false, true)
		for property in facedown_properties:
			if property in ["code", "_code"]:
				continue
			self.modify_property(
					property,
					facedown_properties[property],
					false,
					["Init", "emit_signal"])
		cfc.flush_cache()
	else:
		if state in[CardState.ON_PLAY_BOARD, CardState.IN_HAND]:
			set_is_faceup(true, true)
	
	var _extra_scripts = card_description.get("extra_scripts", [])
	if _extra_scripts:
		extra_scripts = card_description["extra_scripts"]
		extra_script_uid = card_description["extra_scripts_uid"]
		
	var _dummy_alterants = card_description.get("_dummy_alterants_cache", {})
	if _dummy_alterants:
		 _dummy_alterants_cache = _dummy_alterants

	var _properties =  card_description.get("properties", {})
	for property in _properties:
		properties[property] = _properties[property]

	#we don't handle the attachment/host content here, it is done by the board loading, after all cards are loaded

	return self

#Load json content that depends on all GUIds being assigned
func second_pass_load_json(card_description:Dictionary):
	var _script_variables = card_description.get("script_variables", {})
	if _script_variables:
		for key in _script_variables:
			var value = _script_variables[key]
			if typeof(value) == TYPE_ARRAY:
				var new_value = []
				for saved_guid in value:
					var actual_guid = cfc.NMAP.board.loadgame_translate_guid(saved_guid)
					new_value.append(guidMaster.get_object_by_guid(actual_guid))
				value = new_value
			script_variables[key] = value

func get_global_center():
	var xy = get_global_position()
	var card_scale = scale
	var real_card_size = card_size
	if state in [CardState.IN_PILE, CardState.VIEWED_IN_PILE]:
		var parent = get_parent()
		if parent:
			card_scale = parent.scale
			real_card_size = parent.card_size
	if _placement_slot:
		card_scale = _placement_slot.get_scale_modifier()
	var center = (xy + real_card_size/2 * card_scale)
	return center

func serialize_to_json():
	return export_to_json()

const section_name_tr := {
	"fr": {
		"response":"réponse",
		"hero response": "réponse de héros",
		"hero action" : "action de héros",
		"hero interrupt": "interruption de héros",
		"interrupt": "interruption",
		"when completed": "une fois achevé",
		"when defeated": "une fois déjouée",
		"when revealed": "une fois révélée",
		"alter-ego action": "action d'alter ego",
		"alter-ego response": "réponse d'alter ego",
		"forced response": "réponse forcée",
		"forced interrupt": "interruption forcée",
		"special": "spécial",
		"when revealed (alter-ego)": "une fois révélée (alter ego)",
		"when revealed (hero)": "une fois révélée (héros)",
	},
	"es": {
		"action": "acción",
		"response":"respuesta",
		"hero response": "respuesta de héroe",
		"hero action" : "acción de héroe",
		"hero interrupt": "interrupción de héroe",
		"interrupt": "interrupción",
		"when completed": "cuando se complete esta etapa",		
		"when defeated": "cuando se derrote esta carta",
		"when revealed": "cuando se muestre esta carta",
		"alter-ego action": "acción de alter ego",
		"alter-ego response": "respuesta alter ego",
		"forced response": "respuesta obligada",
		"forced interrupt": "interrupción obligada",
		"special": "especial",
		"when revealed (alter-ego)": "cuando se muestre esta carta (alter ego)",
		"when revealed (hero)": "cuando se muestre esta carta (héroe)",
	}	
}
func get_printed_text(section = "", locale = ""):
	#a facedown card on the board (an Ultron drone) shows its back and its
	#printed properties are hidden (see set_is_faceup). Its printed text is
	#hidden too: only text given to it at runtime (set_properties) is shown.
	#The printed text comes from the card database (canonical_id), which
	#doesn't know the card is facedown: a Drone that was a facedown
	#Helicarrier attacking displayed "Max 1 per player. Action: Exhaust
	#Helicarrier..." in StackEventDisplay
	if is_onboard_facedown():
		return properties.get("text", "") if !section else ""
	if !locale:
		locale = TranslationServer.get_locale().to_lower()
	
	if !section:
		return WCUtils.get_translated_property(canonical_id, "text")	
	
	var section_l = section.to_lower()
	var data = cfc.get_printed_text_data(canonical_id, locale)


	if section_name_tr.has(locale):
		section_l = section_name_tr[locale].get(section_l, section_l)

	if data.has(section_l):
		return data[section_l]
	elif locale != "en":
		#fallback to en version just in case
		return get_printed_text(section, "en")
	return ""

#override from parent
func get_translated_property(property):
	var original_value = get_property(property, "")
	
	var locale = TranslationServer.get_locale().to_lower()
	#skip translation process for en
	if locale == "en":
		return original_value

	var card_data = cfc.get_card_by_id(canonical_id)
	if !card_data:
		return original_value
		
	#if our current property differs from what's in the database,
	#it means a runtime modification happened, in that case we don't want the hardcoded
	#translation, we'll need something more clever (todo) 	
	if card_data.get(property, "") != original_value:
		return original_value

	#we're good to go, go with the hardcoded translation
	return WCUtils.get_translated_property(canonical_id, property)


# Nodes removed by detach_unused_nodes() have no parent, so they are NOT
# deleted along with the card. queue_free() below reattaches them, but cards
# are often deleted without their own queue_free() being called: when an
# ancestor is freed (e.g. Main in quit_game), the engine memdeletes the
# children directly. PREDELETE catches every deletion path.
func _notification(what):
	if what == NOTIFICATION_PREDELETE:
		_free_orphaned_nodes()
		#queue_free() unregisters too, but isn't called on every deletion
		#path: a deleted card that stayed registered (Acute Tactility's
		#interrupt_last_threat_removed, from a previous test) put
		#last_threat_removed on the stack on one client only
		#(test_2p_encounter_highway-robbery_return desync).
		#At quit, the scripting bus can be freed first
		if is_instance_valid(scripting_bus):
			scripting_bus.unregister_card(self)

func _free_orphaned_nodes():
	var orphans = _removed_control_nodes.duplicate()
	orphans.append(targeting_arrow)
	#cached duplicate from get_duplicate(), usually never added to the tree
	orphans.append(_duplicate)
	for node in orphans:
		if node == null or !is_instance_valid(node):
			continue
		#only free nodes nobody else owns (detached, or never added to the tree)
		if !node.get_parent():
			node.free()
	_removed_control_nodes = []
	_unused_nodes_detached = false

func queue_free():
	reattach_removed_nodes()
	scripting_bus.unregister_card(self)
	.queue_free()
