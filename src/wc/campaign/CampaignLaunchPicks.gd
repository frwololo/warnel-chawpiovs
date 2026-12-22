# The cards each player may pick when a campaign scenario is launched, for
# that game only (Mutant Genesis: role-building), shown by TeamSelection.
# One row per hero: its name and role, then a search field and the cards:
# the ones picked, then those whose name has the text searched
# (CampaignSteps.get_launch_pick_pool). Picking more cards of a type than
# the campaign allows ("limits") drops the oldest pick of that type. With
# "unique", a card picked by a player isn't shown to the others. With a
# "cost", each pick shows what pays it (Agents of S.H.I.E.L.D.: the Board
# Member a secret counter is added to).
extends ConfirmationDialog

signal picks_made(values)

const CampaignData = preload("res://src/wc/campaign/CampaignData.gd")
const CampaignSteps = preload("res://src/wc/campaign/CampaignSteps.gd")
const CampaignCardChoiceScene = preload("res://src/wc/campaign/CampaignCardChoice.tscn")

#{hero}: the hero's name, {choice}: what the cards depend on (the role)
export var hero_label_format := "{hero}\n{choice}"
export var search_placeholder := "LBL_SEARCH_CARD_BY_NAME"
#a player with no card to pick (no role)
export var nothing_to_pick_text := "LBL_NO_CARD_TO_PICK"
export var start_button_text := "BTN_START"
#one per limits key ("protection upgrade"), shown above a player's cards
export var status_format := "{key}: {count}/{limit}"
#the cards shown at most per player (picks included)
export var search_max_shown := 8
export var card_height := 150.0
export var name_min_width := 220.0
export var search_min_width := 320.0

onready var rows: VBoxContainer = get_node("%Rows")
onready var intro: Label = get_node("%Intro")

var _state
#{player index: [card ids]}: what each player can pick
var _pools := {}
#{player index: [card ids]}: what each player picked, oldest first
var _picks := {}
#{player index: HBoxContainer}: the cards shown
var _card_rows := {}
#{player index: LineEdit}
var _search := {}
#{player index: Label}: what each player picked of each type, out of how many
var _status := {}
#{player index: {card id: cost option index}}: how each pick is paid
var _paid := {}

func _ready():
	connect("confirmed", self, "_on_confirmed")
	get_ok().text = start_button_text

#heroes: [{"hero_id", "deck_data"}] in seat order. choices: each player's
#value of the choice the pool depends on (their role), in seat order
func setup(state, heroes: Array, choices: Array):
	_state = state
	var definition = CampaignData.get_launch_picks(state.campaign_id)
	if definition.has("title"):
		window_title = str(definition["title"])
	intro.text = CampaignSteps.launch_picks_text(state)
	intro.visible = !intro.text.empty()
	var choice_key = str(definition.get("aspects", {}).get("choice", ""))
	var choice_definition = CampaignData.get_log_schema(state.campaign_id).get(choice_key, {})
	for child in rows.get_children():
		child.queue_free()
	_pools = {}
	_picks = {}
	_card_rows = {}
	_search = {}
	_status = {}
	_paid = {}
	for i in heroes.size():
		var choice = choices[i] if i < choices.size() else ""
		var slots = heroes[i].get("deck_data", {}).get("slots", {})
		if typeof(slots) != TYPE_DICTIONARY:
			slots = {}
		#the campaign cards of the deck too, once the team is the campaign's
		var player_index = i if state.has_players() else -1
		_pools[i] = CampaignSteps.get_launch_pick_pool(state, choice, slots, player_index)
		_picks[i] = []
		_paid[i] = {}
		var row = HBoxContainer.new()
		row.add_constant_override("separation", 20)
		var name_label = Label.new()
		name_label.text = hero_label_format.format({
			"hero": cfc.get_card_name_by_id(str(heroes[i].get("hero_id", ""))),
			"choice": CampaignSteps.choice_text(choice_definition, choice)})
		name_label.rect_min_size.x = name_min_width
		name_label.autowrap = true
		row.add_child(name_label)
		var column = VBoxContainer.new()
		column.size_flags_horizontal = SIZE_EXPAND_FILL
		if _pools[i]:
			var status = Label.new()
			column.add_child(status)
			_status[i] = status
			var search = LineEdit.new()
			search.placeholder_text = tr(search_placeholder)
			search.rect_min_size.x = search_min_width
			search.size_flags_horizontal = 0
			search.connect("text_changed", self, "_on_search_changed", [i])
			column.add_child(search)
			_search[i] = search
			var cards = HBoxContainer.new()
			cards.add_constant_override("separation", 8)
			cards.rect_min_size.y = card_height
			column.add_child(cards)
			_card_rows[i] = cards
		else:
			var nothing = Label.new()
			nothing.text = nothing_to_pick_text
			column.add_child(nothing)
		row.add_child(column)
		rows.add_child(row)
	#the status of each player's picks
	_show_all_cards()

#the cost option index of each pick, all players
func get_paid() -> Array:
	var result = []
	for i in _paid:
		result += _paid[i].values()
	return result

#the cards picked by the other players ("unique")
func _picked_by_others(player_index: int) -> Array:
	var result = []
	if CampaignData.get_launch_picks(_state.campaign_id).get("unique", false):
		for i in _picks:
			if i != player_index:
				result += _picks[i]
	return result

#{player index: [card ids]}
func get_values() -> Dictionary:
	var result = {}
	for i in _picks:
		result[i] = _picks[i].duplicate()
	return result

func _on_search_changed(_text: String, player_index: int):
	_show_cards(player_index)

#the picks, then the cards whose name has the text searched
func _show_cards(player_index: int):
	if !_card_rows.has(player_index):
		return
	var shown = _picks[player_index].duplicate()
	var text = _search[player_index].text.strip_edges().to_lower()
	var excluded = _picked_by_others(player_index)
	if text:
		for card_id in _pools[player_index]:
			if shown.size() >= search_max_shown:
				break
			if card_id in shown or card_id in excluded:
				continue
			if text in cfc.get_card_name_by_id(card_id).to_lower():
				shown.append(card_id)
	var lines = []
	var limits = CampaignSteps.get_launch_pick_limits(_state)
	for key in limits:
		var count = 0
		for picked in _picks[player_index]:
			if CampaignSteps.get_launch_pick_key(_state, picked) == key:
				count += 1
		lines.append(status_format.format({"key": key.capitalize(), "count": count, "limit": limits[key]}))
	_status[player_index].text = PoolStringArray(lines).join("   ")
	var cards: HBoxContainer = _card_rows[player_index]
	for child in cards.get_children():
		child.queue_free()
	for card_id in shown:
		var button = CampaignCardChoiceScene.instance()
		button.setup(card_id)
		button.set_card_height(card_height)
		button.pressed = card_id in _picks[player_index]
		button.connect("toggled", self, "_on_card_toggled", [player_index, card_id])
		if !_paid[player_index].has(card_id):
			cards.add_child(button)
			continue
		var column = VBoxContainer.new()
		column.add_child(button)
		column.add_child(_cost_button(player_index, card_id))
		cards.add_child(column)

#the options paying a pick: their value once the other picks are paid,
#the ones that can't pay it disabled
func _cost_button(player_index: int, card_id: String) -> OptionButton:
	var cost = CampaignData.get_launch_picks(_state.campaign_id).get("cost", {})
	var options = CampaignSteps.get_launch_pick_cost_options(_state)
	var chosen = _paid[player_index][card_id]
	var others = get_paid()
	others.erase(chosen)
	var button = OptionButton.new()
	button.hint_tooltip = str(cost.get("text", ""))
	for index in options.size():
		var value = CampaignSteps.get_launch_pick_cost_value(_state, index, others)
		button.add_item(str(options[index].get("text", "")).format({"value": value}), index)
		button.set_item_disabled(index, !CampaignSteps.launch_pick_cost_allowed(_state, index, others))
	button.select(chosen)
	button.connect("item_selected", self, "_on_cost_selected", [player_index, card_id])
	return button

func _on_cost_selected(index: int, player_index: int, card_id: String):
	_paid[player_index][card_id] = index
	call_deferred("_show_all_cards")

func _show_all_cards():
	for i in _card_rows:
		_show_cards(i)

#the first option that can pay one more pick, -1 when none
func _first_cost_option() -> int:
	var paid = get_paid()
	for index in CampaignSteps.get_launch_pick_cost_options(_state).size():
		if CampaignSteps.launch_pick_cost_allowed(_state, index, paid):
			return index
	return -1

func _on_card_toggled(pressed: bool, player_index: int, card_id: String):
	var picks: Array = _picks[player_index]
	var paid: Dictionary = _paid[player_index]
	if pressed and !(card_id in picks):
		#over the limit of its type: the oldest pick of that type goes
		var key = CampaignSteps.get_launch_pick_key(_state, card_id)
		var same_type = []
		for picked in picks:
			if CampaignSteps.get_launch_pick_key(_state, picked) == key:
				same_type.append(picked)
		while same_type and same_type.size() >= CampaignSteps.get_launch_pick_limit(_state, key):
			var dropped = same_type.pop_front()
			picks.erase(dropped)
			paid.erase(dropped)
		#a cost no option can pay any more: not picked
		var option = _first_cost_option() if CampaignSteps.get_launch_pick_cost_options(_state) else -2
		if option != -1:
			picks.append(card_id)
			if option >= 0:
				paid[card_id] = option
	elif !pressed:
		picks.erase(card_id)
		paid.erase(card_id)
	#not while the button that was clicked handles its signal (the other
	#rows too: unique picks, the costs' values)
	call_deferred("_show_all_cards")

func _on_confirmed():
	emit_signal("picks_made", get_values())
