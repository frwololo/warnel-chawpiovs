# Age of Apocalypse: a zoomed in view of the mission area, on top of the
# game. Opened when a mission attempt is resolved (with its result) and
# when a card at the mission is clicked (Board.show_mission_window).
# Read only: the MISSION scheme and the enemies at the mission on top, the
# allies at the mission below, a status line (threat, damage, the attempt)
extends CanvasLayer

export var title_text := "Mission"
export var close_text := "BTN_CLOSE"
#{discarded} {participants} {attack} {thwart}
export var attempt_text := "Mission attempt: {discarded} card(s) discarded, {participants} ally(ies) participating, {attack} damage, {thwart} threat removed"
export var no_attempt_text := ""

onready var title: Label = get_node("%Title")
onready var status: Label = get_node("%Status")
onready var top_fan = get_node("%TopFan")
onready var allies_fan = get_node("%AlliesFan")
onready var close_button: Button = get_node("%Close")

func _ready():
	close_button.text = close_text
	close_button.connect("pressed", self, "queue_free")
	title.text = title_text

func _unhandled_input(event):
	if event.is_action_pressed("ui_cancel"):
		get_tree().set_input_as_handled()
		queue_free()

func setup(details: Dictionary = {}):
	var tree = Engine.get_main_loop()
	var top = tree.get_nodes_in_group("group_mission_schemes") + tree.get_nodes_in_group("group_mission_enemies")
	var allies = tree.get_nodes_in_group("group_mission_allies")
	top_fan.setup(top)
	allies_fan.setup(allies)
	var lines = []
	for card in top:
		var threat = card.tokens.get_token_count("threat")
		var damage = card.tokens.get_token_count("damage")
		if card.get_property("type_code", "") == "side_scheme":
			lines.append("%s: %d threat" % [card.get_property("shortname", card.canonical_name), threat])
		else:
			lines.append("%s: %d/%d" % [card.get_property("shortname", card.canonical_name), damage, int(card.get_property("health", 0))])
	if details:
		lines.append(attempt_text.format({
			"discarded": details.get("discarded", []).size(),
			"participants": details.get("participants", []).size(),
			"attack": details.get("attack", 0),
			"thwart": details.get("thwart", 0)}))
	elif no_attempt_text:
		lines.append(no_attempt_text)
	status.text = PoolStringArray(lines).join("\n")
