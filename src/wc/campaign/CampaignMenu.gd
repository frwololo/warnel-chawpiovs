# The campaign screen (bare map): choose and start a campaign, see where the
# running campaign is and its log, do the steps between two scenarios
# (reward screens), launch the next scenario (TeamSelection in campaign
# mode), abandon the campaign.
extends Panel

const CampaignData = preload("res://src/wc/campaign/CampaignData.gd")
const CampaignState = preload("res://src/wc/campaign/CampaignState.gd")
const CampaignSteps = preload("res://src/wc/campaign/CampaignSteps.gd")
const GameSummaryScreen = preload("res://src/wc/board/GameSummaryScreen.gd")
const CampaignCardChoiceScene = preload("res://src/wc/campaign/CampaignCardChoice.tscn")

const TITLE_FONT_SIZE := 64
const SUBTITLE_FONT_SIZE := 32
#the smallest height of a reward card, when the cards shrink to fit
const STEP_CARD_MIN_HEIGHT := 80

#the campaign chosen in the list, before it starts
var _chosen_campaign := ""
#the current reward step: {player index: [card ids picked]}
var _step_choices := {}
#{player index: {card id: CampaignCardChoice}}
var _step_buttons := {}

onready var title_label: Label = get_node("%Title")
onready var subtitle_label: Label = get_node("%Subtitle")
onready var nodes_container: VBoxContainer = get_node("%Nodes")
onready var log_label: RichTextLabel = get_node("%Log")
onready var step_panel: Control = get_node("%StepPanel")
onready var play_button: Button = get_node("%Play")
onready var abandon_button: Button = get_node("%Abandon")


func _ready():
	if not get_tree().get_network_peer():
		gameData.init_1player()
	gameData.campaign_launch = {}
	title_label.add_font_override("font", GameSummaryScreen.title_font(TITLE_FONT_SIZE))
	title_label.add_color_override("font_color", GameSummaryScreen.VICTORY_COLOR)
	subtitle_label.add_font_override("font", GameSummaryScreen.title_font(SUBTITLE_FONT_SIZE))
	var humans = _human_players()
	#multiplayer: a client's campaign is the host's (GameData.receive_campaign)
	if !_is_client() and (!gameData.campaign or gameData.campaign.get_save_player_count() != humans):
		gameData.campaign = CampaignState.load_for(humans)
	gameData.connect("campaign_received", self, "refresh")
	cfc.buttons_grab_focus_on_mouse_entered(self)
	connect("resized", self, "_fit_step_cards")
	refresh()
	gameData.share_campaign()

func _exit_tree():
	if gameData.is_connected("campaign_received", self, "refresh"):
		gameData.disconnect("campaign_received", self, "refresh")

#
# Multiplayer: the host owns the campaign and runs this screen (it starts the
# scenarios, confirms the steps). Each player picks for their own heroes
# (rewards, heal): a client's picks are requests to the host, the host
# shares the result
#

#a multiplayer client
static func _is_client() -> bool:
	return gameData.is_multiplayer_game and !cfc.is_game_master()

#this peer plays the hero (player_index: seat). Single player: every hero
static func _is_mine(player_index: int) -> bool:
	if !gameData.is_multiplayer_game or !gameData.campaign:
		return true
	return gameData.campaign.get_owner(player_index) == gameData.get_my_player_id()

#host: the player who sent the request plays the hero
static func _sender_owns(player_index: int) -> bool:
	var sender = gameData.network_players.get(cfc.get_rpc_sender_id())
	if !sender or !gameData.campaign:
		return false
	return gameData.campaign.get_owner(player_index) == sender.get_id()

#host: the campaign changed (saved, shared), every screen shows it
func _campaign_changed():
	gameData.campaign.save()
	gameData.share_campaign()
	refresh()

#a client waits for the host to do this
func _waiting_button(button: Button):
	button.text = "WAITING FOR THE HOST..."
	button.disabled = true

func _human_players() -> int:
	return int(max(1, gameData.network_players.size()))

func refresh():
	_clear(nodes_container)
	_clear(get_node("%HealPanel"))
	step_panel.visible = false
	get_node("%HealPanel").visible = false
	get_node("%ExpertCampaign").visible = false
	if !gameData.campaign:
		_show_chooser()
	else:
		_show_campaign()

static func _clear(container: Node):
	for child in container.get_children():
		container.remove_child(child)
		child.queue_free()

#
# No campaign running: the list of campaigns
#

func _show_chooser():
	title_label.text = "CAMPAIGN"
	if _is_client():
		subtitle_label.text = "The host is choosing a campaign"
		get_node("%NodesTitle").text = ""
		log_label.bbcode_text = ""
		play_button.visible = true
		_waiting_button(play_button)
		abandon_button.visible = false
		return
	var codes = CampaignData.get_campaign_codes()
	subtitle_label.text = "Choose a campaign" if codes else "No campaign available"
	get_node("%NodesTitle").text = "CAMPAIGNS"
	var group = ButtonGroup.new()
	for code in codes:
		var button = Button.new()
		button.text = CampaignData.get_campaign_name(code)
		button.toggle_mode = true
		button.group = group
		button.rect_min_size = Vector2(0, 60)
		button.connect("pressed", self, "_choose_campaign", [code])
		nodes_container.add_child(button)
		if code == _chosen_campaign:
			button.pressed = true
	play_button.text = "START CAMPAIGN"
	get_node("%ExpertCampaign").visible = true
	play_button.visible = true
	play_button.disabled = !_chosen_campaign
	abandon_button.visible = false
	_show_campaign_description(_chosen_campaign)
	cfc.default_button_focus(nodes_container)

func _choose_campaign(code):
	_chosen_campaign = code
	play_button.disabled = false
	_show_campaign_description(code)

func _show_campaign_description(code):
	if !code:
		log_label.bbcode_text = ""
		return
	var lines = ["[b]" + CampaignData.get_campaign_name(code) + "[/b]", ""]
	var index = 1
	for node_id in CampaignData.get_ordered_nodes(code):
		lines.append(str(index) + ". " + CampaignData.get_node_name(code, node_id))
		index += 1
	log_label.bbcode_text = PoolStringArray(lines).join("\n")

func _start_campaign():
	if !_chosen_campaign:
		return
	var state = CampaignState.new_campaign(_chosen_campaign, get_node("%ExpertCampaign").pressed, _human_players())
	state.save()
	gameData.campaign = state
	gameData.share_campaign()

#
# A campaign running
#

func _show_campaign():
	var state = gameData.campaign
	var code = state.campaign_id
	title_label.text = state.get_title()
	get_node("%NodesTitle").text = "SCENARIOS"
	var other_campaign = _chosen_campaign and _chosen_campaign != code
	match state.phase:
		CampaignState.PHASE_WON:
			subtitle_label.text = "Campaign won!"
		CampaignState.PHASE_LOST:
			subtitle_label.text = "Campaign lost"
		CampaignState.PHASE_STEPS:
			subtitle_label.text = "Between two scenarios"
		_:
			subtitle_label.text = "Next: " + CampaignData.get_node_name(code, state.current_node)
	if other_campaign:
		subtitle_label.text = "Another campaign is running: abandon it to start " + CampaignData.get_campaign_name(_chosen_campaign)
	var index = 1
	for node_id in CampaignData.get_ordered_nodes(code):
		var label = Label.new()
		var text = str(index) + ". " + CampaignData.get_node_name(code, node_id)
		var attempts = state.get_node_attempts(node_id)
		if state.get_node_status(node_id) == CampaignState.STATUS_COMPLETED:
			text = "[done] " + text
		elif node_id == state.current_node and !state.is_over():
			text = "> " + text
			label.add_color_override("font_color", GameSummaryScreen.VICTORY_COLOR)
		if attempts:
			text += "  (" + str(attempts) + (" games" if attempts > 1 else " game") + ")"
		label.text = text
		nodes_container.add_child(label)
		index += 1
	log_label.bbcode_text = _log_text(state)

	play_button.visible = state.phase == CampaignState.PHASE_MAP
	#a defeated hero (expert campaign) heals before the next scenario
	play_button.disabled = !state.can_play()
	var node_name = CampaignData.get_node_name(code, state.current_node).to_upper()
	if _has_campaign_game():
		play_button.text = "CONTINUE: " + node_name
	elif state.get_node_attempts(state.current_node):
		play_button.text = "RETRY: " + node_name
	else:
		play_button.text = "PLAY: " + node_name
	if state.expert_campaign and state.phase == CampaignState.PHASE_MAP:
		_show_heal(state)
	abandon_button.visible = true
	abandon_button.text = "END CAMPAIGN" if state.is_over() else "ABANDON CAMPAIGN"
	if _is_client():
		abandon_button.visible = false
		if play_button.visible:
			_waiting_button(play_button)
	if state.phase == CampaignState.PHASE_STEPS:
		_show_step()
	if play_button.visible:
		play_button.grab_focus()
	_save_thumbnail()

static func _card_names(card_ids) -> String:
	if typeof(card_ids) != TYPE_ARRAY or !card_ids:
		return "-"
	var names = []
	for card_id in card_ids:
		names.append(cfc.get_card_name_by_id(str(card_id)))
	return PoolStringArray(names).join(", ")

static func _value_text(definition: Dictionary, value) -> String:
	match definition.get("type", ""):
		"cards":
			return _card_names(value)
		"flag":
			return "yes" if value else "no"
	return str(value)

func _log_text(state) -> String:
	var schema = CampaignData.get_log_schema(state.campaign_id)
	var lines = []
	if state.expert_campaign:
		lines.append("[i]Expert campaign[/i]")
	if !state.has_players():
		lines.append("The heroes chosen for the first scenario play the whole campaign.")
	for i in state.get_player_count():
		var player = state.players[i]
		lines.append("[b]" + cfc.get_card_name_by_id(player["hero_id"]) + "[/b]")
		if state.expert_campaign:
			lines.append("  Hit points: " + _hit_points_text(state, i))
		lines.append("  Campaign cards: " + _card_names(player["campaign_cards"]))
		for key in schema:
			var definition = schema[key]
			if definition.get("scope", "group") != "player" or definition.get("hidden", false):
				continue
			lines.append("  " + str(definition.get("label", key)) + ": " + _value_text(definition, state.get_value(key, i)))
	var group_lines = []
	for key in schema:
		var definition = schema[key]
		if definition.get("scope", "group") != "group" or definition.get("hidden", false):
			continue
		group_lines.append(str(definition.get("label", key)) + ": " + _value_text(definition, state.get_value(key)))
	if group_lines:
		lines.append("")
		lines += group_lines
	return PoolStringArray(lines).join("\n")

static func _hit_points_text(state, player_index) -> String:
	if state.is_defeated(player_index):
		return "defeated (heal to play the next scenario)"
	var hit_points = state.get_hit_points(player_index)
	var base = state.get_base_hit_points(player_index)
	if hit_points < 0:
		return str(base) + " / " + str(base)
	return str(hit_points) + " / " + str(base)

#a picture of this screen for the main menu's CONTINUE CAMPAIGN, once it is
#drawn (a game in progress has its own, from the board)
var _thumbnail_request := 0

func _save_thumbnail():
	#a client has no campaign files
	if _is_client():
		return
	_thumbnail_request += 1
	var request = _thumbnail_request
	yield(get_tree().create_timer(0.3), "timeout")
	if request != _thumbnail_request or !is_inside_tree() or !gameData.campaign:
		return
	var image = gameData.capture_thumbnail()
	if !image:
		return
	var count = gameData.campaign.get_save_player_count()
	var dir = Directory.new()
	if !dir.dir_exists(CampaignState.folder_for(count)):
		dir.make_dir_recursive(CampaignState.folder_for(count))
	image.save_png(CampaignState.thumbnail_path_for(count))

#
# Expert campaign: heal before the next scenario
#

func _show_heal(state):
	var panel = get_node("%HealPanel")
	var heal_text = str(CampaignData.get_expert(state.campaign_id).get("heal", {}).get("text", "Heal to full"))
	var any = false
	for i in state.get_player_count():
		if !state.is_defeated(i) and !state.is_hurt(i):
			continue
		any = true
		var row = HBoxContainer.new()
		row.add_constant_override("separation", 20)
		var label = Label.new()
		label.text = cfc.get_card_name_by_id(state.players[i]["hero_id"]) + ": " + _hit_points_text(state, i)
		label.rect_min_size = Vector2(500, 0)
		label.autowrap = true
		row.add_child(label)
		var button = Button.new()
		button.text = "HEAL TO FULL"
		button.hint_tooltip = heal_text
		button.rect_min_size = Vector2(250, 50)
		button.connect("pressed", self, "_on_heal_pressed", [i])
		#multiplayer: the hero's player heals it
		button.disabled = !_is_mine(i)
		row.add_child(button)
		panel.add_child(row)
	if any:
		var hint = Label.new()
		hint.text = heal_text
		hint.autowrap = true
		panel.add_child(hint)
	panel.visible = any

func _on_heal_pressed(player_index: int):
	if _is_client():
		cfc._rpc_id(self, 1, "request_heal", player_index)
		return
	_heal(player_index)

mastersync func request_heal(player_index: int):
	if !cfc.is_game_master() or !_sender_owns(player_index):
		return
	_heal(player_index)

func _heal(player_index: int):
	var state = gameData.campaign
	if !state.is_defeated(player_index) and !state.is_hurt(player_index):
		return
	var card_id = state.heal_player(player_index)
	_campaign_changed()
	if card_id:
		subtitle_label.text = cfc.get_card_name_by_id(state.players[player_index]["hero_id"]) + " healed: " + cfc.get_card_name_by_id(card_id) + " added to the deck"

#a game of the campaign left in progress (its checkpoints). Not continued
#in multiplayer (yet): the scenario starts again
func _has_campaign_game() -> bool:
	if gameData.is_multiplayer_game:
		return false
	return gameData.saves.has_current_game(_human_players(), true)

#
# Steps between two scenarios
#

func _current_step_definition() -> Dictionary:
	var state = gameData.campaign
	var current = state.get_current_step()
	if !current:
		return {}
	return CampaignData.get_step(state.campaign_id, current.get("step", ""))

func _show_step():
	var state = gameData.campaign
	var step = _current_step_definition()
	_step_choices = {}
	_step_buttons = {}
	var players_container = get_node("%StepPlayers")
	_clear(players_container)
	var players = CampaignSteps.get_step_players(state, step) if step else []
	var has_choices = false
	for i in players:
		var choices = CampaignSteps.get_step_choices(state, step, i)
		if !choices:
			continue
		has_choices = true
		_step_choices[i] = []
		_step_buttons[i] = {}
		var row = HBoxContainer.new()
		row.add_constant_override("separation", 10)
		var name_label = Label.new()
		name_label.text = cfc.get_card_name_by_id(state.players[i]["hero_id"])
		name_label.rect_min_size = Vector2(220, 0)
		name_label.autowrap = true
		row.add_child(name_label)
		for card_id in choices:
			var button = CampaignCardChoiceScene.instance()
			button.setup(card_id)
			#multiplayer: the hero's player picks
			button.disabled = !_is_mine(i)
			button.connect("toggled", self, "_step_card_toggled", [i, card_id])
			row.add_child(button)
			_step_buttons[i][card_id] = button
		players_container.add_child(row)
	if !has_choices:
		#nothing to choose (every card taken, no player concerned): done.
		#The host moves on, and tells the clients
		if !_is_client():
			CampaignSteps.apply_step(state, step, {})
			_campaign_changed()
		return
	step_panel.visible = true
	get_node("%StepText").text = str(step.get("text", ""))
	get_node("%StepSkip").visible = step.get("optional", false) and !_is_client()
	_update_step_confirm()
	#once the rest of the screen is laid out
	call_deferred("_fit_step_cards")

#the reward cards shrink (all rows alike) until the screen holds them all
func _fit_step_cards():
	if !step_panel.visible or !_step_buttons:
		return
	var buttons = []
	for player_index in _step_buttons:
		for card_id in _step_buttons[player_index]:
			buttons.append(_step_buttons[player_index][card_id])
	var full_size: Vector2 = buttons[0].default_size
	for button in buttons:
		button.set_card_height(full_size.y)
	#the screen's content is taller than the screen by this much
	var overflow = get_node("Margin").get_combined_minimum_size().y - rect_size.y
	if overflow <= 0:
		return
	var height = full_size.y - ceil(overflow / _step_buttons.size())
	height = clamp(height, STEP_CARD_MIN_HEIGHT, full_size.y)
	for button in buttons:
		button.set_card_height(height)

#the picks the host sent being shown: not picks of this player
var _showing_host_picks := false

func _step_card_toggled(pressed: bool, player_index: int, card_id: String):
	if _showing_host_picks:
		return
	#a client's pick is the host's to make: it shares the picks of everyone
	if _is_client():
		cfc._rpc_id(self, 1, "request_step_pick", player_index, card_id, pressed)
		return
	_pick_step_card(pressed, player_index, card_id)
	_share_step_choices()

mastersync func request_step_pick(player_index: int, card_id: String, pressed: bool):
	if !cfc.is_game_master() or !_sender_owns(player_index):
		return
	if !_step_buttons.has(player_index) or !_step_buttons[player_index].has(card_id):
		return
	var button = _step_buttons[player_index][card_id]
	if button.pressed != pressed:
		#toggled: _step_card_toggled picks, and shares
		button.pressed = pressed
	else:
		_share_step_choices()

#host: the picks of everyone, to every client
func _share_step_choices():
	if gameData.is_multiplayer_game and cfc.is_game_master():
		cfc._rpc(self, "receive_step_choices", _step_choices)

#remotesync (see GameData.receive_campaign): the host has them already
remotesync func receive_step_choices(choices: Dictionary):
	if cfc.is_game_master():
		return
	_showing_host_picks = true
	for player_index in _step_buttons:
		var picked = choices.get(player_index, [])
		_step_choices[player_index] = picked.duplicate()
		for card_id in _step_buttons[player_index]:
			_step_buttons[player_index][card_id].pressed = card_id in picked
	_showing_host_picks = false
	_update_step_confirm()

func _pick_step_card(pressed: bool, player_index: int, card_id: String):
	var step = _current_step_definition()
	var keep = int(step.get("keep", 1))
	var picked: Array = _step_choices[player_index]
	if pressed:
		if !(card_id in picked):
			picked.append(card_id)
		#one copy of each card: not for another player too
		if step.get("unique", true):
			for other in _step_buttons:
				if other != player_index and _step_buttons[other].has(card_id):
					_step_buttons[other][card_id].pressed = false
		while picked.size() > keep:
			var dropped = picked.pop_front()
			_step_buttons[player_index][dropped].pressed = false
	else:
		picked.erase(card_id)
	_update_step_confirm()

func _update_step_confirm():
	var step = _current_step_definition()
	var keep = int(step.get("keep", 1))
	var ready = true
	if !step.get("optional", false):
		for player_index in _step_choices:
			var available = _step_buttons[player_index].size()
			if _step_choices[player_index].size() < min(keep, available):
				ready = false
	get_node("%StepConfirm").disabled = !ready
	#multiplayer: the host confirms, once everyone picked
	if _is_client():
		_waiting_button(get_node("%StepConfirm"))

func _on_StepConfirm_pressed():
	if _is_client():
		return
	CampaignSteps.apply_step(gameData.campaign, _current_step_definition(), _step_choices)
	_campaign_changed()

func _on_StepSkip_pressed():
	if _is_client():
		return
	CampaignSteps.apply_step(gameData.campaign, _current_step_definition(), {})
	_campaign_changed()

#
# Buttons
#

func _on_Play_pressed():
	if _is_client():
		return
	var state = gameData.campaign
	if !state:
		_start_campaign()
		refresh()
		return
	if state.phase != CampaignState.PHASE_MAP or !state.can_play():
		return
	#the game in progress, where it was left
	if _has_campaign_game():
		if gameData.continue_game(gameData.saves.get_current_game(_human_players(), true)):
			return
	var scheme_id = CampaignData.get_node_scheme_id(state.campaign_id, state.current_node)
	if !scheme_id:
		subtitle_label.text = "This scenario could not be found"
		return
	var launch = {
		"id": state.campaign_id,
		"node": state.current_node,
		"scheme_id": scheme_id,
		"heroes": state.get_team(),
		"heroes_fixed": state.has_players(),
	}
	#multiplayer: everyone goes to the team selection
	if gameData.is_multiplayer_game:
		gameData.share_campaign()
		cfc._rpc(self, "open_team_selection", launch)
		return
	open_team_selection(launch)

remotesync func open_team_selection(launch: Dictionary):
	gameData.campaign_launch = launch
	get_tree().change_scene(CFConst.PATH_CUSTOM + "lobby/TeamSelection.tscn")

#a campaign still going asks first (its progress is lost); a campaign over
#(won or lost) has nothing left to lose: END CAMPAIGN ends it right away
func _on_Abandon_pressed():
	if gameData.campaign and gameData.campaign.is_over():
		_on_AbandonDialog_confirmed()
		return
	get_node("%AbandonDialog").popup_centered()

#the campaign and its game in progress, if any, are deleted (its games stay
#in the game logs and the stats)
func _on_AbandonDialog_confirmed():
	if _is_client():
		return
	CampaignState.delete_for(_human_players())
	gameData.saves.clear_current_game(_human_players(), true)
	gameData.campaign = null
	gameData.share_campaign()
	refresh()

func _on_Back_pressed():
	get_tree().change_scene(CFConst.PATH_CUSTOM + "MainMenu.tscn")
