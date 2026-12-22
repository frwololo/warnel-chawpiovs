# The choice the group makes when a campaign scenario is launched (NeXt
# Evolution: the campaign player side scheme), shown by TeamSelection: the
# campaign's text, then the cards that can be chosen. One card is chosen
# (clicking another one changes the choice); Start is enabled once one is.
# See CampaignSteps.launch_choice_needed
extends ConfirmationDialog

signal choice_made(card_id)

const CampaignData = preload("res://src/wc/campaign/CampaignData.gd")
const CampaignSteps = preload("res://src/wc/campaign/CampaignSteps.gd")
const CampaignCardChoiceScene = preload("res://src/wc/campaign/CampaignCardChoice.tscn")

export var start_button_text := "BTN_START"
#used when the campaign file gives no title
export var default_title := "TITLE_CAMPAIGN_CHOICE"
export var card_height := 260.0

onready var intro: Label = get_node("%Intro")
onready var cards: HBoxContainer = get_node("%Cards")

var _choice := ""
var _group := ButtonGroup.new()

func _ready():
	connect("confirmed", self, "_on_confirmed")
	get_ok().text = start_button_text

func setup(state):
	var definition = CampaignData.get_launch_choice(state.campaign_id)
	window_title = tr(str(definition.get("title", default_title)))
	intro.text = str(definition.get("text", ""))
	intro.visible = !intro.text.empty()
	for child in cards.get_children():
		child.queue_free()
	_choice = ""
	for card_id in CampaignSteps.get_launch_choice_options(state):
		var button = CampaignCardChoiceScene.instance()
		button.setup(card_id)
		button.group = _group
		cards.add_child(button)
		button.set_card_height(card_height)
		button.connect("toggled", self, "_on_card_toggled", [card_id])
	get_ok().disabled = true

func get_choice() -> String:
	return _choice

func _on_card_toggled(pressed: bool, card_id: String):
	if pressed:
		_choice = card_id
	elif _choice == card_id:
		_choice = ""
	get_ok().disabled = _choice.empty()

func _on_confirmed():
	if _choice:
		emit_signal("choice_made", _choice)
