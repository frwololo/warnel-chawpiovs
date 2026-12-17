# Age of Apocalypse mission attempts: which ally each discarded card is
# assigned to (ScriptingEngine.mission_attempt). The assignment is automatic:
# the most participants, then the most ATK + THW.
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

#{ally: card} for the participating allies
static func best_assignment(cards: Array, allies: Array, unique_icons := false) -> Dictionary:
	var card_icons = []
	for card in cards:
		card_icons.append(icons_of(card))
	var ally_icons = []
	for ally in allies:
		ally_icons.append(icons_of(ally))
	var state = {"best": {}, "best_score": [-1, -1]}
	_search(0, cards, card_icons, allies, ally_icons, unique_icons, {}, [], state)
	return state["best"]

static func _score(assignment: Dictionary) -> Array:
	var stats = 0
	for ally in assignment:
		stats += int(ally.get_property("attack", 0)) + int(ally.get_property("thwart", 0))
	return [assignment.size(), stats]

static func _better(a: Array, b: Array) -> bool:
	return a[0] > b[0] or (a[0] == b[0] and a[1] > b[1])

#tries each ally (or none) for the card at index
static func _search(index, cards, card_icons, allies, ally_icons, unique_icons, assignment: Dictionary, used_icons: Array, state: Dictionary):
	if index >= cards.size():
		var score = _score(assignment)
		if _better(score, state["best_score"]):
			state["best_score"] = score
			state["best"] = assignment.duplicate()
		return
	#this card assigned to no participating ally
	_search(index + 1, cards, card_icons, allies, ally_icons, unique_icons, assignment, used_icons, state)
	for i in range(allies.size()):
		var ally = allies[i]
		if assignment.has(ally):
			continue
		for icon in matching_icons(card_icons[index], ally_icons[i]):
			if unique_icons and icon in used_icons:
				continue
			assignment[ally] = cards[index]
			used_icons.append(icon)
			_search(index + 1, cards, card_icons, allies, ally_icons, unique_icons, assignment, used_icons, state)
			used_icons.pop_back()
			assignment.erase(ally)
			if !unique_icons:
				#any matching icon gives the same result
				break
