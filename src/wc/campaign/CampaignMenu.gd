# The campaign screen (bare map): see where the
# running campaign is and its log, do the steps between two scenarios
# (reward screens), launch the next scenario (TeamSelection in campaign
# mode), abandon the campaign.
extends Panel

const CampaignData = preload("res://src/wc/campaign/CampaignData.gd")
const CampaignState = preload("res://src/wc/campaign/CampaignState.gd")
const CampaignSteps = preload("res://src/wc/campaign/CampaignSteps.gd")
const GameSummaryScreen = preload("res://src/wc/board/GameSummaryScreen.gd")
const CampaignCardChoiceScene = preload("res://src/wc/campaign/CampaignCardChoice.tscn")

#the log entries shown in a panel of their own next to the log (not in its
#text): entry type -> scene, with show_entry(state, key, definition,
#player_index). A new kind of panel (a checklist...) is a new entry here
const PANEL_SCENES := {
	"track": preload("res://src/wc/campaign/CampaignTrack.tscn"),
}

const TITLE_FONT_SIZE := 64
const SUBTITLE_FONT_SIZE := 32
#the smallest height of a reward card, when the cards shrink to fit
#the cards can get small (the large preview shows them): a shop has many
const STEP_CARD_MIN_HEIGHT := 40

#a "searchable" step (a pool too big to show: Aspect Advantage): the cards
#shown at most, the text of the search field
export var search_max_shown := 12
export var search_placeholder := "LBL_SEARCH_CARD_BY_NAME"

#the current reward step: {player index: [card ids picked]}
var _step_choices := {}
#{player index: {card id: CampaignCardChoice}}
var _step_buttons := {}

onready var title_label: Label = get_node("%Title")
onready var subtitle_label: Label = get_node("%Subtitle")
onready var nodes_container: VBoxContainer = get_node("%Nodes")
onready var log_label: RichTextLabel = get_node("%Log")
onready var side_panels: VBoxContainer = get_node("%SidePanels")
onready var step_panel: Control = get_node("%StepPanel")
onready var play_button: Button = get_node("%Play")
onready var abandon_button: Button = get_node("%Abandon")

const NODE_ROW_SCENE = preload("res://src/wc/campaign/CampaignNodeRow.tscn")
const TOOLTIP_SCENE = preload("res://src/wc/campaign/CampaignTooltip.tscn")
#a scenario's description while its title is hovered
var _tooltip = null


#the screen's sizes as the scene has them (see _set_step_layout)
var _left_column_min_width := 0.0
var _log_min_height := 0.0
var _log_size_flags := 0

func _ready():
	_tooltip = TOOLTIP_SCENE.instance()
	add_child(_tooltip)
	_left_column_min_width = get_node("%LeftColumn").rect_min_size.x
	_log_min_height = log_label.rect_min_size.y
	_log_size_flags = get_node("%LogRow").size_flags_vertical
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
	button.text = "BTN_WAITING_FOR_HOST"
	button.disabled = true

func _human_players() -> int:
	return int(max(1, gameData.network_players.size()))

func refresh():
	if _tooltip:
		_tooltip.hide_text()
	_clear(nodes_container)
	_clear(get_node("%HealPanel"))
	_clear(side_panels)
	side_panels.visible = false
	step_panel.visible = false
	_set_step_layout(false)
	get_node("%HealPanel").visible = false
	if !gameData.campaign:
		_open_chooser()
	else:
		_show_campaign()

static func _clear(container: Node):
	for child in container.get_children():
		container.remove_child(child)
		child.queue_free()

#
# No campaign running: the list of campaigns (CampaignChooser)
#

const CHOOSER_SCENE := "campaign/CampaignChooser.tscn"

#the host (or the single player) goes to the list of campaigns, everyone
#with it
func _open_chooser():
	title_label.text = "TITLE_CAMPAIGN"
	get_node("%NodesTitle").text = ""
	log_label.bbcode_text = ""
	abandon_button.visible = false
	get_node("%Save").visible = false
	if _is_client():
		subtitle_label.text = "LBL_HOST_CHOOSING_CAMPAIGN"
		play_button.visible = true
		_waiting_button(play_button)
		return
	if gameData.is_multiplayer_game:
		gameData.call_deferred("campaign_change_scene", CFConst.PATH_CUSTOM + CHOOSER_SCENE)
	else:
		get_tree().call_deferred("change_scene", CFConst.PATH_CUSTOM + CHOOSER_SCENE)

#
# A campaign running
#

func _show_campaign():
	var state = gameData.campaign
	var code = state.campaign_id
	title_label.text = state.get_title()
	get_node("%NodesTitle").text = "TITLE_SCENARIOS"
	match state.phase:
		CampaignState.PHASE_WON:
			subtitle_label.text = "LBL_CAMPAIGN_WON"
		CampaignState.PHASE_LOST:
			subtitle_label.text = "LBL_CAMPAIGN_LOST"
		CampaignState.PHASE_STEPS:
			subtitle_label.text = "LBL_BETWEEN_TWO_SCENARIOS"
		_:
			subtitle_label.text = tr("LBL_NEXT_NODE").format({"name": CampaignData.get_node_name(code, state.current_node)})
	var index = 1
	for node_id in CampaignData.get_ordered_nodes(code):
		var row = NODE_ROW_SCENE.instance()
		nodes_container.add_child(row)
		row.show_node(state, node_id, index)
		row.connect("chosen", self, "_on_node_chosen")
		row.connect("hovered", self, "_on_node_hovered")
		row.connect("unhovered", self, "_on_node_unhovered")
		index += 1
	if CampaignData.is_free_layout(code) and state.phase == CampaignState.PHASE_MAP and !state.is_over():
		get_node("%NodesTitle").text = "TITLE_SCENARIOS_CLICK_TO_PLAY"
	log_label.bbcode_text = _log_text(state)
	_show_side_panels(state)

	play_button.visible = state.phase == CampaignState.PHASE_MAP
	#a defeated hero (expert campaign) heals before the next scenario
	play_button.disabled = !state.can_play()
	var node_name = CampaignData.get_node_name(code, state.current_node).to_upper()
	if _has_campaign_game():
		play_button.text = tr("BTN_CONTINUE_NODE") % node_name
	elif state.get_node_attempts(state.current_node):
		play_button.text = tr("BTN_RETRY_NODE") % node_name
	else:
		play_button.text = tr("BTN_PLAY_NODE") % node_name
	if state.expert_campaign and state.phase == CampaignState.PHASE_MAP:
		_show_heal(state)
	abandon_button.visible = true
	abandon_button.text = "BTN_END_CAMPAIGN" if state.is_over() else "BTN_ABANDON_CAMPAIGN"
	#a save of the campaign (single player: loaded from Single player >
	#Campaign > LOAD)
	get_node("%Save").visible = !gameData.is_multiplayer_game and !state.is_over()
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
	return CampaignSteps.choice_text(definition, value)

#the log entries with a panel of their own (PANEL_SCENES): group entries,
#then each player's
#"free" layout (Fear No Evil): the group picks the next scenario. Host only
#(the campaign is the host's), shared like any change
func _on_node_chosen(node_id: String):
	if _is_client() or !gameData.campaign:
		return
	if gameData.campaign.choose_node(node_id):
		_campaign_changed()

#the hovered scenario's description, next to the mouse
func _on_node_hovered(node_id: String):
	var state = gameData.campaign
	if !state:
		return
	var scheme_id = CampaignData.get_node_scheme_id(state.campaign_id, node_id)
	var text = ScenarioDeckData.get_scheme_description(scheme_id) if scheme_id else ""
	var villain = state.get_node_villain(node_id)
	if villain:
		text = "Villain: " + villain + ("\n\n" + text if text else "")
	if text:
		text = "[b]" + CampaignData.get_node_name(state.campaign_id, node_id) + "[/b]\n\n" + cfc.convert_to_bbcode(text)
	_tooltip.show_text(text)

func _on_node_unhovered(_node_id: String):
	_tooltip.hide_text()

func _show_side_panels(state):
	var schema = CampaignData.get_log_schema(state.campaign_id)
	for key in schema:
		var definition = schema[key]
		var type = str(definition.get("type", ""))
		if !PANEL_SCENES.has(type) or definition.get("hidden", false):
			continue
		var player_indexes = [-1]
		if definition.get("scope", "group") == "player":
			player_indexes = range(state.get_player_count())
		for player_index in player_indexes:
			var panel = PANEL_SCENES[type].instance()
			side_panels.add_child(panel)
			panel.show_entry(state, key, definition, player_index)
	side_panels.visible = side_panels.get_child_count() > 0

static func _has_panel(definition: Dictionary) -> bool:
	return PANEL_SCENES.has(str(definition.get("type", "")))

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
			if definition.get("scope", "group") != "player" or definition.get("hidden", false) or _has_panel(definition):
				continue
			lines.append("  " + str(definition.get("label", key)) + ": " + _value_text(definition, state.get_value(key, i)))
	var group_lines = []
	for key in schema:
		var definition = schema[key]
		if definition.get("scope", "group") != "group" or definition.get("hidden", false) or _has_panel(definition):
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
	var heal_text = str(CampaignData.get_expert(state.campaign_id).get("heal", {}).get("text", tr("TIP_HEAL_TO_FULL")))
	var any = false
	#"defeated_only": the others heal in the game (Agents of S.H.I.E.L.D.:
	#a secret counter for REC, at setup)
	var defeated_only = CampaignData.get_expert(state.campaign_id).get("heal", {}).get("defeated_only", false)
	for i in state.get_player_count():
		if !state.is_defeated(i) and (defeated_only or !state.is_hurt(i)):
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
		#"button_label": the heal isn't to full (Fear No Evil: REC)
		button.text = str(CampaignData.get_expert(state.campaign_id).get("heal", {}).get("button_label", "BTN_HEAL_TO_FULL"))
		#healing may cost a currency (units)
		var price = state.get_heal_price(i)
		if price:
			button.text = tr(button.text) + " (" + str(price["price"]) + " " + str(price["currency"]) + ")"
		var acceleration = int(CampaignData.get_expert(state.campaign_id).get("heal", {}).get("acceleration", 0))
		if acceleration:
			button.text = tr(button.text) + tr("LBL_N_ACCELERATION").format({"n": acceleration})
		#a price paid at the next setup (heal_owed): the campaign names it
		var heal = CampaignData.get_expert(state.campaign_id).get("heal", {})
		if heal.get("owed", 0) and heal.get("button_text"):
			button.text = tr(button.text) + " (" + str(heal["button_text"]) + ")"
		button.hint_tooltip = heal_text
		button.rect_min_size = Vector2(250, 50)
		button.connect("pressed", self, "_on_heal_pressed", [i])
		#multiplayer: the hero's player heals it
		button.disabled = !_is_mine(i) or !state.can_heal(i)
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
	if !state.can_heal(player_index):
		return
	var card_id = state.heal_player(player_index)
	_campaign_changed()
	if card_id:
		subtitle_label.text = tr("LBL_HERO_HEALED").format({"hero": cfc.get_card_name_by_id(state.players[player_index]["hero_id"]), "card": cfc.get_card_name_by_id(card_id)})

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

#a player's cards go on up to this many rows, whichever number of rows gives
#the largest cards
const STEP_MAX_ROWS := 4
const STEP_CARD_SEPARATION := 6
#{player index: GridContainer}
var _step_grids := {}
#{player index: Label}: the player's name (and what they can spend)
var _step_labels := {}
#{player index: rows of cards}
var _step_rows := {}

func _show_step():
	var state = gameData.campaign
	var step = _current_step_definition()
	var currency = CampaignSteps.has_currency(step)
	_step_choices = {}
	_step_buttons = {}
	_step_labels = {}
	_step_rows = {}
	_step_grids = {}
	var players_container = get_node("%StepPlayers")
	_clear(players_container)
	var players = CampaignSteps.get_step_players(state, step) if step else []
	var has_choices = false
	_step_all_choices = {}
	_step_search = {}
	var searchable = step.get("searchable", false)
	for i in players:
		var choices = CampaignSteps.get_step_choices(state, step, i)
		if !choices:
			continue
		has_choices = true
		_step_choices[i] = []
		_step_buttons[i] = {}
		_step_all_choices[i] = choices
		if searchable:
			#the cards matching the search only
			choices = []
		var row = HBoxContainer.new()
		row.add_constant_override("separation", 10)
		var name_label = Label.new()
		name_label.text = cfc.get_card_name_by_id(state.players[i]["hero_id"])
		name_label.rect_min_size = Vector2(220, 0)
		name_label.autowrap = true
		row.add_child(name_label)
		_step_labels[i] = name_label
		#the cards: one row for now, _fit_step_cards picks the number of rows
		var grid = GridContainer.new()
		grid.columns = choices.size()
		grid.add_constant_override("hseparation", STEP_CARD_SEPARATION)
		grid.add_constant_override("vseparation", STEP_CARD_SEPARATION)
		if searchable:
			var column = VBoxContainer.new()
			var search = LineEdit.new()
			search.placeholder_text = tr(search_placeholder)
			search.rect_min_size = Vector2(320, 0)
			search.size_flags_horizontal = 0
			search.editable = _is_mine(i)
			search.connect("text_changed", self, "_on_step_search_changed", [i])
			column.add_child(search)
			column.add_child(grid)
			row.add_child(column)
			_step_search[i] = search
		else:
			row.add_child(grid)
		_step_grids[i] = grid
		_step_rows[i] = 1
		for card_id in choices:
			_add_step_button(i, card_id)
		players_container.add_child(row)
		_update_step_row(i)
	if !has_choices:
		#nothing to choose (every card taken, no player concerned): done.
		#The host moves on, and tells the clients
		if !_is_client():
			CampaignSteps.apply_step(state, step, {})
			_campaign_changed()
		return
	step_panel.visible = true
	_set_step_layout(true)
	get_node("%StepText").text = str(step.get("text", ""))
	get_node("%StepSkip").visible = CampaignSteps.is_optional(step) and !_is_client()
	_update_step_confirm()
	#once the rest of the screen is laid out
	call_deferred("_fit_step_cards")

#{player index: [card ids]}: all the cards a player can pick (a searchable
#step shows those matching the search)
var _step_all_choices := {}
#{player index: LineEdit}
var _step_search := {}

func _add_step_button(player_index: int, card_id: String):
	var step = _current_step_definition()
	var button = CampaignCardChoiceScene.instance()
	button.setup(card_id)
	if CampaignSteps.has_currency(step):
		button.hint_tooltip += " (" + str(CampaignSteps.get_price(step, card_id)) + " " + _currency_name(step) + ")"
	#multiplayer: the hero's player picks
	button.disabled = !_is_mine(player_index)
	button.pressed = card_id in _step_choices.get(player_index, [])
	button.connect("toggled", self, "_step_card_toggled", [player_index, card_id])
	_step_grids[player_index].add_child(button)
	_step_buttons[player_index][card_id] = button

#a searchable step: the cards picked, then those whose name has the text
#(search_max_shown at most)
func _on_step_search_changed(text: String, player_index: int):
	_show_step_matches(player_index, text)

func _show_step_matches(player_index: int, text: String):
	if !_step_grids.has(player_index):
		return
	var shown = _step_choices.get(player_index, []).duplicate()
	text = text.strip_edges().to_lower()
	if text:
		for card_id in _step_all_choices.get(player_index, []):
			if shown.size() >= search_max_shown:
				break
			if card_id in shown:
				continue
			if text in cfc.get_card_name_by_id(card_id).to_lower():
				shown.append(card_id)
	for card_id in _step_buttons[player_index].keys():
		_step_buttons[player_index][card_id].queue_free()
	_step_buttons[player_index] = {}
	_showing_host_picks = true
	for card_id in shown:
		_add_step_button(player_index, card_id)
	_showing_host_picks = false
	_step_grids[player_index].columns = max(1, shown.size())
	_update_step_row(player_index)
	call_deferred("_fit_step_cards")

#a step's cards take all the room they can: the scenarios column as narrow
#as its text, the log as short as its text (up to its height in the scene,
#then it scrolls)
func _set_step_layout(step_shown: bool):
	get_node("%LeftColumn").rect_min_size.x = 0.0 if step_shown else _left_column_min_width
	log_label.fit_content_height = step_shown
	log_label.rect_min_size.y = 0.0 if step_shown else _log_min_height
	get_node("%LogRow").size_flags_vertical = 0 if step_shown else _log_size_flags

#a log taller than its height in the scene: back to that height (it scrolls)
func _limit_log_height():
	if log_label.fit_content_height and log_label.get_content_height() > _log_min_height:
		log_label.fit_content_height = false
		log_label.rect_min_size.y = _log_min_height

#the reward cards shrink (all rows alike) until the screen holds them all,
#in height (the rows of all players) and in width (the longest row)
func _fit_step_cards():
	if !step_panel.visible or !_step_buttons:
		return
	#a searchable step before any search: no cards shown
	var any_button = false
	for player_index in _step_buttons:
		if _step_buttons[player_index]:
			any_button = true
	if !any_button:
		return
	_limit_log_height()
	var buttons = []
	var rows = 0
	var columns = 1
	for player_index in _step_buttons:
		for card_id in _step_buttons[player_index]:
			buttons.append(_step_buttons[player_index][card_id])
		rows += _step_rows.get(player_index, 1)
		columns = max(columns, ceil(_step_buttons[player_index].size() / float(_step_rows.get(player_index, 1))))
	var full_size: Vector2 = buttons[0].default_size
	for button in buttons:
		button.set_card_height(full_size.y)
	if _step_grids:
		_fit_step_rows(full_size)
		rows = 0
		columns = 1
		for player_index in _step_buttons:
			rows += _step_rows.get(player_index, 1)
			columns = max(columns, ceil(_step_buttons[player_index].size() / float(_step_rows.get(player_index, 1))))
	#the screen's content is bigger than the screen by this much
	var overflow: Vector2 = get_node("Margin").get_combined_minimum_size() - rect_size
	if overflow.x <= 0 and overflow.y <= 0:
		return
	var height = full_size.y
	if overflow.y > 0:
		height = min(height, full_size.y - ceil(overflow.y / rows))
	if overflow.x > 0:
		var width = full_size.x - ceil(overflow.x / columns)
		height = min(height, floor(width * full_size.y / full_size.x))
	var min_height = STEP_CARD_MIN_HEIGHT
	height = clamp(height, min_height, full_size.y)
	for button in buttons:
		button.set_card_height(height)
	#text wraps differently once the cards are smaller: shrink a bit more
	#if needed, once the screen has been laid out again
	_shrink_step_cards_more(buttons, height, rows, min_height)

func _shrink_step_cards_more(buttons: Array, height: float, rows: int, min_height: float):
	for _i in range(3):
		yield(get_tree(), "idle_frame")
		if !is_instance_valid(buttons[0]) or !buttons[0].is_inside_tree():
			return
		var still_over = get_node("Margin").get_combined_minimum_size().y - rect_size.y
		if still_over <= 0 or height <= min_height:
			return
		height = max(min_height, height - ceil(still_over / rows))
		for button in buttons:
			button.set_card_height(height)

#the number of rows (the same for all players) that gives the largest cards.
#Cards are at full size: what isn't cards in the screen's size doesn't change
func _fit_step_rows(full_size: Vector2):
	var players_count = _step_grids.size()
	var most_cards = 1
	for player_index in _step_grids:
		most_cards = max(most_cards, _step_buttons[player_index].size())
	#what isn't cards, with all grids on 1 row
	for player_index in _step_grids:
		_step_grids[player_index].columns = max(1, _step_buttons[player_index].size())
	var content: Vector2 = get_node("Margin").get_combined_minimum_size()
	var fixed = Vector2(content.x - most_cards * full_size.x - (most_cards - 1) * STEP_CARD_SEPARATION,
			content.y - players_count * full_size.y)
	var space = rect_size - fixed
	var best_rows = 1
	var best_height = 0.0
	for grid_rows in range(1, STEP_MAX_ROWS + 1):
		var columns = ceil(most_cards / float(grid_rows))
		var width = (space.x - (columns - 1) * STEP_CARD_SEPARATION) / columns
		var height = (space.y - players_count * (grid_rows - 1) * STEP_CARD_SEPARATION) / (players_count * grid_rows)
		height = min(min(height, width * full_size.y / full_size.x), full_size.y)
		#more rows only for larger cards
		if height > best_height + 0.5:
			best_height = height
			best_rows = grid_rows
	for player_index in _step_grids:
		var count = max(1, _step_buttons[player_index].size())
		_step_grids[player_index].columns = int(ceil(count / float(best_rows)))
		_step_rows[player_index] = int(ceil(count / float(_step_grids[player_index].columns)))

static func _currency_name(step: Dictionary) -> String:
	return str(step.get("currency_label", step.get("currency", "units")))

#what a player has spent on the cards they picked
func _step_spent(step: Dictionary, player_index: int) -> int:
	var spent = 0
	for card_id in _step_choices.get(player_index, []):
		spent += CampaignSteps.get_price(step, card_id)
	return spent

#a player's row: what they have left to spend (with a currency), the cards
#they can't afford even with nothing else picked dimmed
func _update_step_row(player_index: int):
	var step = _current_step_definition()
	if !_step_buttons.has(player_index):
		return
	var state = gameData.campaign
	var budget = CampaignSteps.get_budget(state, step, player_index)
	if CampaignSteps.has_currency(step):
		var left = budget - _step_spent(step, player_index)
		_step_labels[player_index].text = cfc.get_card_name_by_id(state.players[player_index]["hero_id"]) \
				+ "\n" + _currency_name(step).capitalize() + ": " + str(left) + " / " + str(budget)
	for card_id in _step_buttons[player_index]:
		var affordable = CampaignSteps.get_price(step, card_id) <= budget
		_step_buttons[player_index][card_id].set_available(affordable, _is_mine(player_index))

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
	if !_step_buttons.has(player_index):
		return
	if !_step_buttons[player_index].has(card_id):
		#a searchable step: the card may not be shown on the host's screen
		if card_id in _step_all_choices.get(player_index, []) and pressed != (card_id in _step_choices[player_index]):
			_pick_step_card(pressed, player_index, card_id)
			_share_step_choices()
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
	#a searchable step: the picks shown
	for player_index in _step_search:
		_show_step_matches(player_index, _step_search[player_index].text)
	for player_index in _step_buttons:
		_update_step_row(player_index)
	_update_step_confirm()

func _pick_step_card(pressed: bool, player_index: int, card_id: String):
	var step = _current_step_definition()
	var budget = CampaignSteps.get_budget(gameData.campaign, step, player_index)
	var picked: Array = _step_choices[player_index]
	if pressed and CampaignSteps.get_price(step, card_id) > budget:
		if _step_buttons[player_index].has(card_id):
			_step_buttons[player_index][card_id].pressed = false
		return
	if pressed:
		if !(card_id in picked):
			picked.append(card_id)
		#one copy of each card: not for another player too
		if step.get("unique", true):
			for other in _step_buttons:
				if other != player_index and _step_buttons[other].has(card_id):
					_step_buttons[other][card_id].pressed = false
		#over the budget: the oldest picks go
		while _step_spent(step, player_index) > budget and picked[0] != card_id:
			var dropped = picked.pop_front()
			if _step_buttons[player_index].has(dropped):
				_step_buttons[player_index][dropped].pressed = false
	else:
		picked.erase(card_id)
	for one_player in _step_buttons:
		_update_step_row(one_player)
	_update_step_confirm()

func _update_step_confirm():
	var step = _current_step_definition()
	var ready = true
	if !CampaignSteps.is_optional(step):
		for player_index in _step_choices:
			if _can_pick_more(step, player_index):
				ready = false
	get_node("%StepConfirm").disabled = !ready
	#multiplayer: the host confirms, once everyone picked
	if _is_client():
		_waiting_button(get_node("%StepConfirm"))

#a card the player could still add to their picks (not another player's
#when cards are unique)
func _can_pick_more(step: Dictionary, player_index: int) -> bool:
	var left = CampaignSteps.get_budget(gameData.campaign, step, player_index) - _step_spent(step, player_index)
	var picked = _step_choices[player_index]
	#a searchable step: the cards shown are not all the cards
	if step.get("searchable", false):
		return left > 0
	for card_id in _step_buttons[player_index]:
		if card_id in picked or CampaignSteps.get_price(step, card_id) > left:
			continue
		var taken = false
		if step.get("unique", true):
			for other in _step_choices:
				if other != player_index and card_id in _step_choices[other]:
					taken = true
		if !taken:
			return true
	return false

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
		return
	if state.phase != CampaignState.PHASE_MAP or !state.can_play():
		return
	#the game in progress, where it was left
	if _has_campaign_game():
		if gameData.continue_game(gameData.saves.get_current_game(_human_players(), true)):
			return
	var scheme_id = CampaignData.get_node_scheme_id(state.campaign_id, state.current_node)
	if !scheme_id:
		subtitle_label.text = "LBL_SCENARIO_NOT_FOUND"
		return
	#a campaign linking villains to its scenarios (Fear No Evil): the
	#scenario's villain is drawn now, before the team selection shows it
	var villain_choice = ScenarioDeckData.get_villain_choice(scheme_id)
	if villain_choice:
		CampaignSteps.link_villain(state, state.current_node, villain_choice.keys())
		state.save()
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

#
# SAVE CAMPAIGN: the save list (SaveLoadScreen) of campaign saves, a new save
# or over one of them; the campaign's game in progress is saved with it
#

const SaveLoadScreenScene = preload("res://src/wc/menus/saves/SaveLoadScreen.tscn")
const SaveLoadScreenScript = preload("res://src/wc/menus/saves/SaveLoadScreen.gd")
var _save_screen = null

func _on_Save_pressed():
	if !gameData.campaign:
		return
	if !is_instance_valid(_save_screen):
		_save_screen = SaveLoadScreenScene.instance()
		add_child(_save_screen)
		_save_screen.connect("closed", self, "_on_save_screen_closed")
	_save_screen.campaign_screen = true
	_save_screen.only_players = gameData.campaign.get_save_player_count()
	_save_screen.saves_kind = SaveLoadScreenScript.KIND_CAMPAIGN
	#the picture is of the campaign screen: the save list hides meanwhile
	_save_screen.capture_root = _save_screen
	_save_screen.open(SaveLoadScreenScript.MODE.SAVE)

func _on_save_screen_closed(_loaded):
	get_node("%Save").grab_focus()

func _on_Back_pressed():
	get_tree().change_scene(CFConst.PATH_CUSTOM + "MainMenu.tscn")
