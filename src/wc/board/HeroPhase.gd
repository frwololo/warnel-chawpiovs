# warning-ignore-all:UNUSED_ARGUMENT
# warning-ignore-all:RETURN_VALUE_DISCARDED

class_name HeroPhase
extends Control

enum State {
	ACTIVE,
	FINISHED
}

var textures:= {}

var hero_index
var current_state = State.ACTIVE
#the state the player chose by clicking the badge ("finished" for this
#player turn), as opposed to the temporary changes of interrupts. The
#badge goes back to it when an interrupt is over (see
#PhaseContainer.reset_hero_activation_for_step)
var chosen_state = State.ACTIVE
var grayscale_tex:Texture
var color_tex:Texture

const face_size := Vector2(100, 100)

onready var heroNode : TextureRect = get_node("%hero")
onready var label := get_node("%Label")
onready var player_hint :TextureRect  = get_node("%PlayerHint")
onready var selected :=  get_node("%ColorRect")
onready var ping :=  get_node("%Ping")
onready var first_player :=  get_node("%FirstPlayer")
onready var control = get_node("%Control")
var _ping_color = null

#information icons (see InfoIcon.gd), in the "icons" grid
const InfoIcon = preload("res://src/wc/board/InfoIcon.gd")
onready var icons_grid: GridContainer = get_node("%Icons")
var health_icon
var hand_icon

#the highlight shader (selected) is only on when clicking the badge does
#something worth attracting the eye to, see should_highlight()
const HIGHLIGHT_REFRESH_DELAY := 0.2
#multiplayer: how long the mouse stays on another player's badge before
#their board is shown (moving across the badges doesn't switch boards)
const PEEK_DELAY := 0.5
#counting down while waiting to show the board, -1 when not waiting
var _peek_timer := -1.0
var _highlight_refresh_timer := 0.0
var _highlight_on := false
#gameData.auto_gui_activity_ongoing(), refreshed with the highlight
var _auto_gui_activity := false
#last "nothing left to do" answer, kept while some cards' cost checks
#are not known yet (they are refreshed over several frames)
var _nothing_left_to_do := false
#cards checked by is_nothing_left_to_do: rebuilt when cards move or are
#attached/detached, and at least every CARDS_TO_CHECK_MAX_AGE seconds in
#case a change happens without a signal (e.g. loading a game)
const CARDS_TO_CHECK_MAX_AGE := 2.0
var _cards_to_check_cache = null
var _cards_to_check_age := 0.0

# Declare member variables here. Examples:
# var a = 2
# var b = "text"

# Called when the node enters the scene tree for the first time.
func _ready():
	selected.visible = false
	player_hint.visible = false
	
	update_picture()
	scripting_bus.connect("current_playing_hero_changed", self, "_current_playing_hero_changed")
	gameData.connect("game_state_changed", self, "_game_state_changed")
	gameData.connect("first_player_changed", self, "_first_player_changed")
	
	scripting_bus.connect("card_moved_to_hand", self, "_card_moved_zone")
	scripting_bus.connect("card_moved_to_board", self, "_card_moved_zone")
	scripting_bus.connect("card_moved_to_pile", self, "_card_moved_zone")		
	for signal_name in ["card_moved_to_hand", "card_moved_to_board", "card_moved_to_pile", "card_attached", "card_unattached", "card_flipped"]:
		scripting_bus.connect(signal_name, self, "_invalidate_cards_to_check")
	_update_labels()
	init_info_icons()

	if gameData.get_team_size() == 1:
		icons_grid.visible = false
	else:
		icons_grid.visible = true

	if hero_index == gameData.first_player_hero_id():
		first_player.visible = true
	else:
		first_player.visible = false	
	
	get_node("%VerticalHighlights").self_modulate = CFConst.FOCUS_COLOUR_ACTIVE
	get_node("%HorizontalHighlights").self_modulate = CFConst.FOCUS_COLOUR_ACTIVE
	compute_focus_neighbors()
	
	emphasize_label()
	control.connect("mouse_entered", self, "_on_Control_mouse_entered")
	control.connect("mouse_exited", self, "_on_Control_mouse_exited")

#mouse over the badge: the label takes the hover colour of the game's
#buttons (theme "font_color_hover" of Button, orange), if clicking does
#something right now
var _hovered := false
var _label_hover_shown := false
#the label's own colour, restored when the hover ends (Godot 3 has no way
#to remove a colour override)
var _label_default_color = null

func _on_Control_mouse_entered():
	_hovered = true
	update_label_hover()
	#multiplayer: another player's hero, their board and hand are shown
	#while the mouse is over the badge
	if gameData.is_multiplayer_game and gameData.is_game_started() \
			and !gameData.can_i_play_this_hero(hero_index):
		_peek_timer = PEEK_DELAY

func _on_Control_mouse_exited():
	_hovered = false
	update_label_hover()
	_peek_timer = -1.0
	if cfc.NMAP.has("board") and is_instance_valid(cfc.NMAP.board):
		cfc.NMAP.board.end_peek(hero_index)

func update_label_hover():
	var show = _hovered and can_hero_phase_action() and gameData.can_i_play_this_hero(hero_index)
	if show == _label_hover_shown:
		return
	_label_hover_shown = show
	if _label_default_color == null:
		_label_default_color = label.get_color("font_color")
	if show:
		label.add_color_override("font_color", get_color("font_color_hover", "Button"))
	else:
		label.add_color_override("font_color", _label_default_color)
	
func emphasize_label():
	label.add_color_override("font_color_shadow", Color(0, 0, 0, 0.8))
	label.add_constant_override("shadow_offset_x", 1)
	label.add_constant_override("shadow_offset_y", 1)
	#label.add_constant_override("shadow_as_outline", 1)

func _process(_delta):
	if _peek_timer >= 0:
		_peek_timer -= _delta
		if _peek_timer < 0 and _hovered:
			cfc.NMAP.board.peek_hero(hero_index)
	_highlight_refresh_timer -= _delta
	_cards_to_check_age += _delta
	if _highlight_refresh_timer <= 0:
		_highlight_refresh_timer = HIGHLIGHT_REFRESH_DELAY
		_highlight_on = should_highlight()
		update_label_hover()
		update_info_icons()
		#cards moving on the board grey the badge out. Checked here, not
		#every frame: the check looks at every card in play, in the hands
		#and in the piles (~0.6 ms), and HeroPhase was the one paying for
		#it on most frames
		_auto_gui_activity = gameData.auto_gui_activity_ongoing()
	selected.visible = _highlight_on
	
	var network_owner = gameData.get_network_id_by_hero_id(hero_index)
	var ping_int = cfc.get_avg_ping(network_owner)
	var ping_text
	var ping_color
	if ping_int:
		ping_text = str(ping_int) + " ms"
		if ping_int < 100:
			ping_color = Color8(50, 255, 50)
		elif ping_int < 200:
			ping_color = Color8(220, 150, 50)
		else:
			ping_color = Color8(255, 50, 50)
	else:
		var fps = Performance.get_monitor(Performance.TIME_FPS)
		ping_text = str(fps) + " fps"
		if fps > 40:
			ping_color = Color8(50, 255, 50)
		elif fps > 20:
			ping_color = Color8(220, 150, 50)
		else:
			ping_color = Color8(255, 50, 50)
	#a colour override is a theme change for the label (and a new layout
	#of its container), even with the same colour: only on changes
	if ping.text != ping_text:
		ping.text = ping_text
	if ping_color != _ping_color:
		_ping_color = ping_color
		ping.add_color_override("font_color", ping_color)

	var show_player_hint = false
	var hero_texture = grayscale_tex
	var hint_texture = null

	if gameData.phaseContainer.current_step == CFConst.PHASE_STEP.PLAYER_TURN:
		if current_state == State.ACTIVE:
			hero_texture = color_tex
		elif is_ready_for_villain():
			show_player_hint = true	
			hint_texture = get_texture("finished") 	
	else:			
		if hero_index in gameData.get_currently_playing_hero_ids():
			hero_texture = color_tex

	#automated gui activity overrides previous decision
	if _auto_gui_activity:
		hero_texture = grayscale_tex


	if gameData.is_multiplayer_game:
		var remote_activity = gameData.theStack.get_lasting_remote_activity()
		if hero_index in remote_activity:
			hint_texture = get_texture("network_activity") 
			show_player_hint = true

	#setting a TextureRect's texture redraws it and lays out its container
	#again, even with the same texture: only on changes
	if heroNode.texture != hero_texture:
		heroNode.texture = hero_texture
	if hint_texture and player_hint.texture != hint_texture:
		player_hint.texture = hint_texture
	player_hint.visible = show_player_hint
			

func init_info_icons():
	health_icon = InfoIcon.new("res://assets/icons/heart.png", "Health")
	icons_grid.add_child(health_icon)
	hand_icon = InfoIcon.new("res://assets/icons/cards_hand.png", tr("TIP_CARDS_IN_HAND"))
	icons_grid.add_child(hand_icon)

#health left (hero or alter-ego) and cards in hand
func update_info_icons():
	var identity = gameData.get_identity_card(hero_index)
	if identity and is_instance_valid(identity):
		var health = identity.get_property("health", 0, true)
		var damage = identity.tokens.get_token_count("damage")
		health_icon.set_value(max(0, health - damage))
	var hand_name = "hand" + str(hero_index)
	if cfc.NMAP.has(hand_name):
		hand_icon.set_value(cfc.NMAP[hand_name].get_card_count())

func get_texture(texture_key):
	if !textures.has(texture_key):
		var filename = ""
		match texture_key:
			"network_activity":
				filename = "res://assets/icons/network_action.png"
			"finished":
				filename = "res://assets/icons/player_finished.png"
			_:
				#unsupported
				pass
				
		if filename:
			var new_img = WCUtils.load_img(filename)
			if not new_img:
				return null	
			var imgtex = ImageTexture.new()
			imgtex.create_from_image(new_img)	
			textures[texture_key] = imgtex
	
	return textures.get(texture_key, null)		

func init_hero(_hero_index):
	hero_index = _hero_index

	
func update_picture():	
	var hero_deck_data = gameData.get_team_member(hero_index)["hero_data"]
 
	var imgtex = cfc.get_hero_portrait(hero_deck_data.get_hero_id())
	if (imgtex):
		color_tex = imgtex
		grayscale_tex = WCUtils.to_grayscale(color_tex)
		heroNode.texture = imgtex
		heroNode.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED

#We keep a lot of logic outside of this GUI function to allow for automated tests		
func _on_HeroPhase_gui_input(event):	
	if event is InputEventMouseButton: #TODO better way to handle Tablets and consoles
		if event.button_index == BUTTON_LEFT and event.pressed:
			var _result = heroPhase_action()
	elif event is InputEvent:
		if event.is_action_pressed("ui_accept"):
			var _result = heroPhase_action()
			if _result:
				#the black cover event (used in gamepad input)
				#prevents the game from proceeding because it is an Announcer's announce
				#we force remove it here to proceed to next phase or interrupt 
				gameData.theAnnouncer.stop_black_cover()

func can_hero_phase_action() -> bool:
	if !gameData.theStack.is_player_allowed_to_click():
		return false
	
	if gameData.gui_activity_ongoing():
		return false
	
	if (hero_index == gameData.get_current_local_hero_id()):
		#special case: cannot switch my status from inactive to active outside of main player phase
		if (current_state == State.FINISHED) and (gameData.phaseContainer.current_step != CFConst.PHASE_STEP.PLAYER_TURN):
			return false
	return true	

var _last_can_hero_pass_msg = ""
func can_hero_pass_warning_msg(string):
	if string == _last_can_hero_pass_msg:
		return
	_last_can_hero_pass_msg = string
	gameData.display_debug(_last_can_hero_pass_msg )
	
func can_hero_pass() -> bool:
	if (hero_index != gameData.get_current_local_hero_id()):
		can_hero_pass_warning_msg("can_hero_pass refused because not local_hero_id")
		return false
		
	if (!gameData.is_interrupt_mode()):
		return false
	
	if !hero_index in (gameData.get_currently_playing_hero_ids()):
		can_hero_pass_warning_msg("can_hero_pass refused because get_currently_playing_hero_ids")
		return false
		
	if !hero_index in (gameData.get_my_heroes()):
		can_hero_pass_warning_msg("can_hero_pass refused because not my hero")		
		return false
		
	if !gameData.theStack.is_player_allowed_to_pass():
		can_hero_pass_warning_msg("can_hero_pass refused because theStack.is_player_allowed_to_pass")		
		return false
	
	return true

#true when clicking the badge does something the player should notice:
#- passing an interrupt
#- during the player turn, finishing the turn, but only once there is
#  (almost) nothing left to do, see is_nothing_left_to_do()
#- during the player turn, selecting another of my heroes who hasn't
#  finished their turn, once the current hero has (almost) nothing left
#  to do or has finished
func should_highlight() -> bool:
	if !gameData.is_game_started():
		return false
	if !gameData.can_i_play_this_hero(hero_index):
		return false
	if !can_hero_phase_action():
		return false

	if hero_index == gameData.get_current_local_hero_id():
		if can_hero_pass():
			return true
		if gameData.is_interrupt_mode():
			return false
		if gameData.phaseContainer.current_step != CFConst.PHASE_STEP.PLAYER_TURN:
			return false
		if current_state != State.ACTIVE:
			return false
		return is_nothing_left_to_do()

	#another of my heroes, who hasn't finished their turn, but only once the
	#current hero has (almost) nothing left to do, or has finished
	if gameData.is_interrupt_mode():
		return false
	if gameData.phaseContainer.current_step != CFConst.PHASE_STEP.PLAYER_TURN:
		return false
	if current_state != State.ACTIVE:
		return false
	var current_hero_phase = _get_hero_phase(gameData.get_current_local_hero_id())
	if !current_hero_phase or current_hero_phase.current_state == State.FINISHED:
		return true
	return current_hero_phase.is_nothing_left_to_do()

func _get_hero_phase(hero_id):
	for hero_phase in gameData.phaseContainer.heroesStatus:
		if hero_phase.hero_index == hero_id:
			return hero_phase
	return null

#the encounter zones where the cards may have actions for the players
const ENEMY_GRIDS := ["schemes", "villain", "villain_misc"]

#true if none of my cards (hand, my zones on the board) and none of the
#enemy cards (schemes, villain, villain_misc zones) can be played or
#activated, other than my identity changing form. Cards in other heroes'
#zones are ignored, including heroes I control.
#Uses the cost checks that cards refresh for their play highlight: while
#some of them are not known yet, the previous answer is kept
func is_nothing_left_to_do() -> bool:
	var cards = _get_cards_to_check()
	var identity = gameData.get_identity_card(hero_index)

	for card in cards:
		if !is_instance_valid(card):
			_cards_to_check_cache = null
			continue
		var state = card._check_play_costs_cache.get(hero_index, CFConst.CostsState.CACHE_INVALID)
		if state == CFConst.CostsState.CACHE_INVALID:
			if card.is_playable_card_state():
				return _nothing_left_to_do
			continue
		if state != CFConst.CostsState.OK:
			continue
		if card == identity and _only_change_form(card):
			continue
		_nothing_left_to_do = false
		return false

	_nothing_left_to_do = true
	return true

func _invalidate_cards_to_check(_card = null, _details = {}):
	_cards_to_check_cache = null

func _get_cards_to_check() -> Array:
	if _cards_to_check_cache != null and _cards_to_check_age < CARDS_TO_CHECK_MAX_AGE:
		return _cards_to_check_cache
	_cards_to_check_age = 0.0

	var board = cfc.NMAP.board
	var grid_names = ENEMY_GRIDS.duplicate()
	var hero_grids = board.get_hero_grid_setup()
	for grid_name in hero_grids:
		if hero_grids[grid_name].get("type", "") != "pile":
			grid_names.append(grid_name + str(hero_index))

	var zone_cards := {}
	for grid_name in grid_names:
		var grid = board.get_grid(grid_name)
		if grid:
			for card in grid.get_all_cards():
				zone_cards[card] = true

	var result = zone_cards.keys()
	#attachments are in no zone: they go with their host
	for card in board.get_all_cards():
		if zone_cards.has(card):
			continue
		var host = card.current_host_card
		while host and is_instance_valid(host) and !zone_cards.has(host):
			host = host.current_host_card
		if host and is_instance_valid(host):
			result.append(card)

	var hand_name = "hand" + str(hero_index)
	if cfc.NMAP.has(hand_name):
		result += cfc.NMAP[hand_name].get_all_cards()
	_cards_to_check_cache = result
	return result

func _only_change_form(identity) -> bool:
	var actions = identity.get_affordable_manual_actions(hero_index)
	for action in actions:
		if !action.to_lower().begins_with("change form"):
			return false
	return true

func heroPhase_action() -> bool:
	if !can_hero_phase_action():
		return false	
	if (hero_index == gameData.get_current_local_hero_id()):
		#passing an interrupt is not choosing to finish the turn
		var player_choice = true
		if can_hero_pass():
			GameRecorder.add_entry(GameRecorder.ACTIONS.PASS, str(self.hero_index) )
			gameData.interrupt_player_pressed_pass(self.hero_index)		
			#return to default
			cfc.NMAP.board.grab_default_focus()
			player_choice = false
		else:
			GameRecorder.add_entry(GameRecorder.ACTIONS.NEXT_PHASE, str(self.hero_index))
		cfc._rpc(self,"switch_status", -1, player_choice)
	else:	
		gameData.select_current_playing_hero(hero_index)
	return true
	
#player_choice: the player clicked to finish (or resume) their turn,
#remembered in chosen_state
remotesync func switch_status(forced_state:int = -1, player_choice:bool = false):
	var old_state = current_state
	if (forced_state == -1):
		current_state+=1
	else:
		current_state = forced_state
		
	if (current_state > State.FINISHED):
		current_state = State.ACTIVE

	if player_choice:
		chosen_state = current_state
		
	if current_state == old_state:
		#don't do anything if no change
		return
			
	_update_labels()
	scripting_bus.emit_signal("hero_phase_status_changed", {
		"hero_id": hero_index,
		"before": old_state,
		"after": current_state,
		"player_choice": player_choice,
	})
	var parent = gameData.phaseContainer
	if parent and is_instance_valid(parent):
		parent.check_end_of_player_phase()
				
func _current_playing_hero_changed (trigger_details: Dictionary = {}):
	var new_hero_index = trigger_details["after"]
	if (new_hero_index == hero_index) and (current_state == State.FINISHED):
		cfc._rpc(self,"switch_status") #This also calls update_labels
	else:		
		_update_labels()
			
	compute_focus_neighbors()		

func get_label_text():
	return label.text

#the player finished their turn: their badge is FINISHED and they chose it.
#The badge is also FINISHED while another hero handles an interrupt
#(GlobalScriptStack.activate_exclusive_hero deactivates the others): that
#isn't "LBL_READY_FOR_VILLAIN" (a player who hadn't played yet showed it)
func is_ready_for_villain() -> bool:
	return current_state == State.FINISHED and chosen_state == State.FINISHED

func _update_labels():
	var new_hero_index = gameData.get_current_local_hero_id()
	if (gameData.can_i_play_this_hero(hero_index)):
		if (new_hero_index == hero_index):
			if (can_hero_pass()):
				label.text = "LBL_PASS"
			else:
				label.text = "LBL_END_TURN"
		else:
			label.text = "LBL_SELECT"
			if is_ready_for_villain():
				label.text = "LBL_READY_FOR_VILLAIN"
	else:
		label.text = "LBL_YOUR_FRIEND"
	if is_ready_for_villain():
		label.text = "LBL_READY_FOR_VILLAIN"
	
	if label.text == "LBL_READY_FOR_VILLAIN" and gameData.phaseContainer.current_step != CFConst.PHASE_STEP.PLAYER_TURN:
		label.text = "--"					

func _game_state_changed(_details:Dictionary):
	_update_labels()

func _first_player_changed(details:Dictionary):
	var new_first_player = details["after"]
	if new_first_player == hero_index:
		first_player.visible = true
	else:
		first_player.visible = false

#
# Game controller related functions
#

func compute_focus_neighbors():
	var target_control = null
	var hero_id = gameData.get_current_local_hero_id()
			
	#but we're trting to get to the rightmost card in the current hand
	var hand_name = "hand" + str(hero_id)	
	if cfc.NMAP.has(hand_name):
		var rightmost_card = cfc.NMAP[hand_name].get_rightmost_card()
		if rightmost_card:
			target_control = rightmost_card.get_focus_control()

	#fallback is hero card
	if !target_control:
		var target_card = gameData.get_identity_card(hero_id)
		if target_card:
			target_control = target_card.get_focus_control()	

		
	if target_control:	
		 control .focus_neighbour_left = target_control.get_path()

func _card_moved_zone(_card, details):
	var hero_id = gameData.get_current_local_hero_id()
	var hand_name = "hand" + str(hero_id)
	for k in ["source", "destination"]:
		if details[k].to_lower() == hand_name:
			compute_focus_neighbors()
			return	


func gain_focus():
	if gamepadHandler.is_mouse_input():
		return
	gameData.theAnnouncer.black_cover(gameData.phaseContainer)	
	get_node("%VerticalHighlights").visible = true
	get_node("%HorizontalHighlights").visible = true
	#this is a small picture so we make it brighter than cards when it gains focus
	heroNode.self_modulate = CFConst.FOCUS_CARD_MODULATE * 1.1
	heroNode.self_modulate.a = 1.0	

	
func lose_focus():
	get_node("%VerticalHighlights").visible = false
	get_node("%HorizontalHighlights").visible = false
	heroNode.self_modulate = Color(1.0, 1.0, 1.0, 1.0)
	gameData.theAnnouncer.stop_black_cover()
	
func enable_focus_mode():
	 control .focus_mode = Control.FOCUS_ALL

func disable_focus_mode():
	 control .focus_mode = Control.FOCUS_NONE


func _on_Control_focus_entered():
	gain_focus()


func _on_Control_focus_exited():
	lose_focus()
	
func grab_focus():
	control.grab_focus()

func _input(event):
	if gamepadHandler.is_ui_cancel_pressed(event):
		if !can_hero_pass():
			return
		grab_focus()
		heroPhase_action()	
