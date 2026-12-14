# The cards each player may pick when a campaign scenario is launched, for
# that game only (Mutant Genesis: role-building), shown by TeamSelection.
# One row per hero: its name and role, then a search field and the cards:
# the ones picked, then those whose name has the text searched
# (CampaignSteps.get_launch_pick_pool). Picking more cards of a type than
# the campaign allows ("limits") drops the oldest pick of that type.
extends ConfirmationDialog

signal picks_made(values)

const CampaignData = preload("res://src/wc/campaign/CampaignData.gd")
const CampaignSteps = preload("res://src/wc/campaign/CampaignSteps.gd")
const CampaignCardChoiceScene = preload("res://src/wc/campaign/CampaignCardChoice.tscn")

#{hero}: the hero's name, {choice}: what the cards depend on (the role)
export var hero_label_format := "{hero}\n{choice}"
export var search_placeholder := "Search a card by name"
#a player with no card to pick (no role)
export var nothing_to_pick_text := "No card to pick"
export var start_button_text := "Start"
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

func _ready():
	connect("confirmed", self, "_on_confirmed")
	get_ok().text = start_button_text

#heroes: [{"hero_id", "deck_data"}] in seat order. choices: each player's
#value of the choice the pool depends on (their role), in seat order
func setup(state, heroes: Array, choices: Array):
	_state = state
	var definition = CampaignData.get_launch_picks(state.campaign_id)
	intro.text = str(definition.get("text", ""))
	intro.visible = !intro.text.empty()
	var choice_key = str(definition.get("aspects", {}).get("choice", ""))
	var choice_definition = CampaignData.get_log_schema(state.campaign_id).get(choice_key, {})
	for child in rows.get_children():
		child.queue_free()
	_pools = {}
	_picks = {}
	_card_rows = {}
	_search = {}
	for i in heroes.size():
		var choice = choices[i] if i < choices.size() else ""
		var slots = heroes[i].get("deck_data", {}).get("slots", {})
		if typeof(slots) != TYPE_DICTIONARY:
			slots = {}
		#the campaign cards of the deck too, once the team is the campaign's
		var player_index = i if state.has_players() else -1
		_pools[i] = CampaignSteps.get_launch_pick_pool(state, choice, slots, player_index)
		_picks[i] = []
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
			var search = LineEdit.new()
			search.placeholder_text = search_placeholder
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
	if text:
		for card_id in _pools[player_index]:
			if shown.size() >= search_max_shown:
				break
			if card_id in shown:
				continue
			if text in cfc.get_card_name_by_id(card_id).to_lower():
				shown.append(card_id)
	var cards: HBoxContainer = _card_rows[player_index]
	for child in cards.get_children():
		child.queue_free()
	for card_id in shown:
		var button = CampaignCardChoiceScene.instance()
		button.setup(card_id)
		button.set_card_height(card_height)
		button.pressed = card_id in _picks[player_index]
		button.connect("toggled", self, "_on_card_toggled", [player_index, card_id])
		cards.add_child(button)

func _on_card_toggled(pressed: bool, player_index: int, card_id: String):
	var picks: Array = _picks[player_index]
	if pressed:
		if !(card_id in picks):
			picks.append(card_id)
		#over the limit of its type: the oldest pick of that type goes
		var type_code = str(cfc.card_definitions.get(card_id, {}).get("type_code", ""))
		var limit = CampaignSteps.get_launch_pick_limit(_state, type_code)
		var same_type = []
		for picked in picks:
			if str(cfc.card_definitions.get(picked, {}).get("type_code", "")) == type_code:
				same_type.append(picked)
		while same_type.size() > limit:
			picks.erase(same_type.pop_front())
	else:
		picks.erase(card_id)
	#not while the button that was clicked handles its signal
	call_deferred("_show_cards", player_index)

func _on_confirmed():
	emit_signal("picks_made", get_values())
