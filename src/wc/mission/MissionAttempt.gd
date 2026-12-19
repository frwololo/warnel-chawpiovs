# Age of Apocalypse mission attempts: which ally each discarded card is
# assigned to (ScriptingEngine.mission_attempt). options(): the assignments
# worth choosing between (one per ATK/THW result, none worse than another on
# both); the player chooses when there is more than one.
# A card matches an ally when they share a resource icon; a wild icon (on
# either) matches any icon. With unique_icons (Mister Sinister at the
# mission), each icon is used by one assignment at most
extends Reference

const ICONS = ["energy", "mental", "physical", "wild"]

static func icons_of(card) -> Array:
	var result = []
	for icon in ICONS:
		if int(card.get_property("resource_" + icon, 0)) > 0:
			result.append(icon)
	return result

#the icon a card is matched to an ally with, "" when they don't match
static func matching_icons(card_icons: Array, ally_icons: Array) -> Array:
	if !card_icons or !ally_icons:
		return []
	if "wild" in card_icons or "wild" in ally_icons:
		return card_icons
	var result = []
	for icon in card_icons:
		if icon in ally_icons:
			result.append(icon)
	return result

#the assignments a player may want, [{"assignment": {ally: card},
#"attack": int, "thwart": int}], the most ATK first: one per ATK/THW result,
#and none with less ATK and less THW than another (or less of one, as much
#of the other)
static func options(cards: Array, allies: Array, unique_icons := false) -> Array:
	var card_icons = []
	for card in cards:
		card_icons.append(icons_of(card))
	var ally_icons = []
	for ally in allies:
		ally_icons.append(icons_of(ally))
	var state = {"results": {}}
	_collect(0, cards, card_icons, allies, ally_icons, unique_icons, {}, [], state)
	var all = state["results"].values()
	var result = []
	for option in all:
		var dominated = false
		for other in all:
			if other["attack"] >= option["attack"] and other["thwart"] >= option["thwart"] \
					and (other["attack"] > option["attack"] or other["thwart"] > option["thwart"]):
				dominated = true
				break
		if !dominated:
			result.append(option)
	result.sort_custom(MissionAttemptSorter, "by_attack")
	return result

class MissionAttemptSorter:
	static func by_attack(a, b) -> bool:
		return a["attack"] > b["attack"]

static func _stats(assignment: Dictionary) -> Dictionary:
	var attack = 0
	var thwart = 0
	for ally in assignment:
		attack += int(ally.get_property("attack", 0))
		thwart += int(ally.get_property("thwart", 0))
	return {"assignment": assignment.duplicate(), "attack": attack, "thwart": thwart}

#each possible assignment, the first one found for each ATK/THW result
static func _collect(index, cards, card_icons, allies, ally_icons, unique_icons, assignment: Dictionary, used_icons: Array, state: Dictionary):
	if index >= cards.size():
		var option = _stats(assignment)
		var key = str(option["attack"]) + "/" + str(option["thwart"])
		if !state["results"].has(key):
			state["results"][key] = option
		return
	_collect(index + 1, cards, card_icons, allies, ally_icons, unique_icons, assignment, used_icons, state)
	for i in range(allies.size()):
		var ally = allies[i]
		if assignment.has(ally):
			continue
		for icon in matching_icons(card_icons[index], ally_icons[i]):
			if unique_icons and icon in used_icons:
				continue
			assignment[ally] = cards[index]
			used_icons.append(icon)
			_collect(index + 1, cards, card_icons, allies, ally_icons, unique_icons, assignment, used_icons, state)
			used_icons.pop_back()
			assignment.erase(ally)
			if !unique_icons:
				break

#"2 ATK, 3 THW (Agent 13, Black Cat)"
static func option_label(option: Dictionary) -> String:
	var names = []
	for ally in option["assignment"]:
		names.append(ally.canonical_name)
	names.sort()
	var label = str(option["attack"]) + " ATK, " + str(option["thwart"]) + " THW"
	if names:
		label += " (" + PoolStringArray(names).join(", ") + ")"
	return label
