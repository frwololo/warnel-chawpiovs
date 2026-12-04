# warning-ignore-all:RETURN_VALUE_DISCARDED

#Turns game log entries (GameLog.gd) into display lines, as BBCode for a
#RichTextLabel. A level 1 line folds in its level 2 effects:
#  "Wolverine played Lunging Strike: 8 damage to Hydra Bomber, Hydra Bomber defeated"
#Texts are English templates passed through _t(), so they can be translated
#(Lang/translation.*.csv) with their {placeholders}.
#Anything without a template falls back to the stack's own display text,
#kept on the line by GameLog.
extends Reference

const VisualCue = preload("res://src/wc/visual_cues/VisualCue.gd")

const CARD_COLOR := "#ffd479"
const ENCOUNTER_COLOR := "#e0a0a0"
const MILESTONE_COLOR := "#9fd3ff"

const ICONS := {
	"attack": "res://assets/icons/attack.png",
	"thwart": "res://assets/icons/thwart.png",
	"threat": "res://assets/icons/threat.png",
	"heal": "res://assets/icons/recover.png",
	"defense": "res://assets/icons/defense.png",
	"milestone": "res://assets/icons/exclamation.png",
}
const ICON_SIZE := 22

#how a hero or ally line starts, by its ability (first task name)
const ABILITY_HEADS := {
	"attack": "{name} attacked",
	"thwart": "{name} thwarted",
	"defend": "{name} defended",
	"change_form": "{name} changed form",
}

#options: "links" (card names as [url=card:<id>], for previews),
#"icon" (an icon before the line)
static func line_text(game_log, entry: Dictionary, options := {}) -> String:
	if entry["level"] == 0:
		return milestone_text(entry, options)
	var links = options.get("links", false)
	var effects = []
	var kinds = {}
	var children = game_log.get_children_of(entry["seq"])
	#a thwart says who removed the threat: the threat token change on the
	#same scheme is not repeated
	var thwarted = {}
	for child in children:
		if child["level"] == 2 and child["kind"] == "thwart":
			thwarted[str(child.get("target_ids", []))] = true
	for child in children:
		if child["level"] != 2:
			continue
		kinds[child["kind"]] = true
		if child["kind"] == "threat" and int(child["values"].get("amount", 0)) < 0 \
				and thwarted.has(str(child.get("target_ids", []))):
			continue
		var text = effect_text(child, links)
		if text and !(text in effects):
			effects.append(text)

	var head = _line_head(entry, kinds, links)
	var result = head
	if effects:
		result = _t("{head}: {effects}").format({"head": head, "effects": PoolStringArray(effects).join(", ")})
	elif entry.has("text") and !kinds.has("played"):
		#no template: the stack's own text
		result = _stack_text_line(entry, links)
	if entry["values"].get("cancelled", false):
		result += " " + _t("(cancelled)")
	if options.get("icon", false):
		var icon = line_icon(game_log, entry)
		if icon:
			result = "[img=" + str(ICON_SIZE) + "x" + str(ICON_SIZE) + "]" + icon + "[/img] " + result
	return result

static func milestone_text(entry: Dictionary, options := {}) -> String:
	var links = options.get("links", false)
	var text = ""
	match entry["kind"]:
		"game_started":
			text = _t("Game started")
		"round_started":
			text = _t("Round {round}").format({"round": entry["values"].get("round", "")})
		"villain_stage":
			text = _t("{card} enters the game").format({"card": card_name(entry, "source", links)})
		"scheme_stage":
			text = _t("{card}: stage completed").format({"card": card_name(entry, "source", links)})
		"game_over":
			text = _t("Victory!") if entry["values"].get("result", "") == "victory" else _t("Defeat")
		"rewind":
			text = _t("Rolled back to round {round}").format({"round": entry["values"].get("round", "")})
		"game_continued":
			text = _t("Game continued at round {round}").format({"round": entry["values"].get("round", "")})
		_:
			text = entry["kind"]
	text = "[color=" + MILESTONE_COLOR + "]" + text + "[/color]"
	if options.get("icon", false):
		text = "[img=" + str(ICON_SIZE) + "x" + str(ICON_SIZE) + "]" + ICONS["milestone"] + "[/img] " + text
	return text

#one effect, on its own (level 2)
static func effect_text(entry: Dictionary, links := false) -> String:
	var values = entry["values"]
	var target = targets_name(entry, links)
	var source = card_name(entry, "source", links)
	match entry["kind"]:
		"damage":
			var text = _t("{amount} damage to {target}").format({"amount": values.get("amount", 0), "target": target})
			if values.get("basic_power", false):
				text += " " + _t("(basic attack)")
			if values.get("consequential", false):
				text += " " + _t("(consequential damage)")
			if values.get("retaliate", false):
				text += " " + _t("(retaliate)")
			return text
		"thwart":
			var text = _t("{amount} threat removed from {target}").format({"amount": values.get("amount_removed", 0), "target": target})
			if values.get("basic_power", false):
				text += " " + _t("(basic thwart)")
			return text
		"heal":
			return _t("{target} healed {amount}").format({"amount": values.get("amount", 0), "target": target})
		"threat":
			var amount = int(values.get("amount", 0))
			if amount > 0:
				return _t("+{amount} threat on {target}").format({"amount": amount, "target": target})
			return _t("{amount} threat removed from {target}").format({"amount": -amount, "target": target})
		"status":
			var token = _t(str(values.get("token", "")))
			if int(values.get("amount", 0)) > 0:
				return _t("{target} {status}").format({"target": target, "status": token})
			return _t("{target} lost {status}").format({"target": target, "status": token})
		"defeated":
			return _t("{target} defeated").format({"target": target})
		"form":
			return _t("{card} changed form").format({"card": source})
		"boost":
			return _t("boost {card}").format({"card": source})
		"prevented":
			return _t("prevented by {card}").format({"card": source})
		"revealed":
			return _t("{card} revealed").format({"card": source})
	#played, attack, enemy_attack, enemy_scheme: part of the head,
	#or the same as the damage / threat entries
	return ""

static func _line_head(entry: Dictionary, kinds: Dictionary, links: bool) -> String:
	var values = entry["values"]
	var card = card_name(entry, "source", links)
	if entry["kind"] == "encounter":
		if kinds.has("enemy_attack"):
			return _t("{card} attacked").format({"card": card})
		if kinds.has("enemy_scheme"):
			return _t("{card} schemed").format({"card": card})
		if kinds.has("revealed"):
			return _t("{card} was revealed").format({"card": card})
		return card

	var hero = hero_name(entry["hero"])
	if values.get("played", false):
		return _t("{hero} played {card}").format({"hero": hero, "card": card})
	var source_type = entry.get("source_type", "")
	if source_type in ["hero", "alter_ego", "ally"]:
		var name = hero if source_type != "ally" else card
		var template = ABILITY_HEADS.get(values.get("ability", ""), "")
		if template:
			return _t(template).format({"name": name})
		return name
	if !hero:
		return card
	return _t("{hero} used {card}").format({"hero": hero, "card": card})

#the icon of a line, from what happened in it ("" for none)
static func line_icon(game_log, entry: Dictionary) -> String:
	if entry["level"] == 0:
		return ICONS["milestone"]
	var found = {}
	for child in game_log.get_children_of(entry["seq"]):
		match child["kind"]:
			"damage", "attack", "enemy_attack":
				found["attack"] = true
			"thwart":
				found["thwart"] = true
			"threat":
				found["thwart" if int(child["values"].get("amount", 0)) < 0 else "threat"] = true
			"enemy_scheme":
				found["threat"] = true
			"heal":
				found["heal"] = true
	if "defense" in entry["tags"]:
		return ICONS["defense"]
	for key in ["attack", "thwart", "threat", "heal"]:
		if found.has(key):
			return ICONS[key]
	return ""

static func hero_name(hero_id: int) -> String:
	if hero_id <= 0:
		return ""
	var name = gameData.get_hero_name(hero_id)
	if !name:
		name = _t("Player {id}").format({"id": hero_id})
	return "[color=#" + hero_color(hero_id).to_html(false) + "]" + _escape(name) + "[/color]"

static func hero_color(hero_id: int) -> Color:
	var colors = VisualCue.PLAYER_COLORS
	return colors[int(max(hero_id - 1, 0)) % colors.size()]

static func card_name(entry: Dictionary, key := "source", links := false) -> String:
	var name = entry.get(key + "_name", "")
	if !name:
		return "?"
	var color = CARD_COLOR if "player" in entry["tags"] or key != "source" else ENCOUNTER_COLOR
	if key == "source" and entry.get("source_type", "") in ["villain", "minion", "treachery", "attachment", "side_scheme", "main_scheme", "environment", "obligation"]:
		color = ENCOUNTER_COLOR
	return _card_bbcode(name, entry.get(key + "_id", ""), color, links)

static func targets_name(entry: Dictionary, links := false) -> String:
	var names = entry.get("target_names", [])
	var ids = entry.get("target_ids", [])
	var parts = []
	for i in names.size():
		var id = ids[i] if i < ids.size() else ""
		parts.append(_card_bbcode(names[i], id, CARD_COLOR, links))
	if !parts:
		return "?"
	return PoolStringArray(parts).join(", ")

#"{card}: {text} ({targets})". The card and its targets come from the
#stack object (GameLog keeps them); the stack's text (the card's printed
#text, already BBCode, e.g. [b]) is not searched for names
static func _stack_text_line(entry: Dictionary, links: bool) -> String:
	var card = card_name(entry, "source", links)
	var text = ""
	if entry.get("text_is_printed", true):
		text = entry["text"].replace("\n", " ")
	else:
		#"<shortname>-<script name>": the ability's name reads better
		text = str(entry["values"].get("ability", "")).replace("_", " ")
	var result = card
	if text:
		result = _t("{card}: {text}").format({"card": card, "text": text})
	#targets other than the card itself
	var target_ids = entry.get("target_ids", [])
	var target_guids = entry.get("targets", [])
	if target_ids and !(target_guids.size() == 1 and target_guids[0] == entry.get("source", "")):
		result += " (" + targets_name(entry, links) + ")"
	return result

static func _card_bbcode(name: String, card_id: String, color: String, links: bool) -> String:
	var text = "[color=" + color + "]" + _escape(name) + "[/color]"
	if links and card_id:
		#the name too: the log window measures it for the preview
		text = "[url=card:" + card_id + "|" + name.replace("]", "") + "]" + text + "[/url]"
	return text

static func _escape(text: String) -> String:
	return text.replace("[", "[lb]")

#a static function can't call Object.tr(): TranslationServer does the same
static func _t(text: String) -> String:
	return TranslationServer.translate(text)
