# What each player chooses with their hero when a campaign starts (Mutant
# Genesis: a role), before the first scenario (TeamSelection). One row per
# hero: its name, then one OptionButton per choice of the campaign
# (CampaignData.get_team_choices). "unique" choices must differ.
extends ConfirmationDialog

signal choices_made(values)

const CampaignData = preload("res://src/wc/campaign/CampaignData.gd")

#{hero}: the hero's name
export var hero_label_format := "{hero}"
#{label}: the choice's label (several heroes picked the same option)
export var not_unique_message := "Each player needs a different {label}."
export var choice_min_width := 360

onready var rows: VBoxContainer = get_node("%Rows")
onready var intro: Label = get_node("%Intro")
onready var error_label: Label = get_node("%Error")

var _choices := {}
#[{key: OptionButton}] per player, in seat order
var _buttons := []

func _ready():
	connect("confirmed", self, "_on_confirmed")
	get_ok().text = "BTN_START"

#heroes: [{"hero_id"}] in seat order
func setup(campaign_id: String, heroes: Array):
	_choices = CampaignData.get_team_choices(campaign_id)
	var schema = CampaignData.get_log_schema(campaign_id)
	for child in rows.get_children():
		child.queue_free()
	_buttons = []
	var texts = []
	for key in _choices:
		if _choices[key].get("text"):
			texts.append(str(_choices[key]["text"]))
	intro.text = PoolStringArray(texts).join("\n")
	intro.visible = !texts.empty()
	error_label.text = ""
	for i in heroes.size():
		var row = HBoxContainer.new()
		row.add_constant_override("separation", 20)
		var name_label = Label.new()
		name_label.text = hero_label_format.format({"hero": cfc.get_card_name_by_id(str(heroes[i].get("hero_id", "")))})
		name_label.size_flags_horizontal = SIZE_EXPAND_FILL
		row.add_child(name_label)
		var player_buttons = {}
		var option_index = 0
		for key in _choices:
			var button = OptionButton.new()
			button.rect_min_size.x = choice_min_width
			var options = schema.get(key, {}).get("options", {})
			for value in options:
				button.add_item(str(options[value]))
				button.set_item_metadata(button.get_item_count() - 1, str(value))
			#a different option for each player to start with
			if _choices[key].get("unique", false) and button.get_item_count():
				button.select(i % button.get_item_count())
			row.add_child(button)
			player_buttons[key] = button
			option_index += 1
		rows.add_child(row)
		_buttons.append(player_buttons)

#{player index: {key: value}}
func get_values() -> Dictionary:
	var result = {}
	for i in _buttons.size():
		result[i] = {}
		for key in _buttons[i]:
			var button: OptionButton = _buttons[i][key]
			if button.selected >= 0:
				result[i][key] = button.get_selected_metadata()
	return result

func _on_confirmed():
	var values = get_values()
	for key in _choices:
		if !_choices[key].get("unique", false):
			continue
		var seen = {}
		for i in values:
			var value = values[i].get(key, "")
			if seen.has(value):
				error_label.text = not_unique_message.format({"label": str(_choices[key].get("label", key)).to_lower()})
				call_deferred("popup_centered")
				return
			seen[value] = true
	emit_signal("choices_made", values)
