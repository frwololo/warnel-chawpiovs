# The rules a team must follow to play the next scenario of a campaign, in
# one place: TeamSelection checks them before launching, the multiplayer
# host will too. Also the campaign's copy of a deck (strip_banned).
extends Reference

const CampaignData = preload("res://src/wc/campaign/CampaignData.gd")

#a hero isn't the campaign's (seat order)
const PROBLEM_HERO := "hero"
#a card the campaign never allows (prohibited_cards)
const PROBLEM_PROHIBITED := "prohibited"

#heroes: [{"hero_id", "deck_data"}], in seat order. The problems that stop
#the team from playing: [{"player": seat (0 indexed), "kind", "card_id"}]
#(card_id: the hero for PROBLEM_HERO). Empty: the team can play
static func check_team(state, heroes: Array) -> Array:
	var result = []
	if !state:
		return result
	#the heroes, once the campaign has some
	if state.has_players():
		var campaign_heroes = state.get_hero_ids()
		for i in heroes.size():
			var hero_id = str(heroes[i].get("hero_id", ""))
			if i >= campaign_heroes.size() or hero_id != str(campaign_heroes[i]):
				result.append({"player": i, "kind": PROBLEM_HERO, "card_id": hero_id})
	#cards the campaign took away (a "banned" log entry: allies in Hydra
	#Prison) are not a problem: the campaign's copy of a deck goes without
	#them (strip_banned)
	var prohibited = CampaignData.get_prohibited_cards(state.campaign_id)
	for i in heroes.size():
		var deck_data = heroes[i].get("deck_data", {})
		var slots = deck_data.get("slots", {}) if typeof(deck_data) == TYPE_DICTIONARY else {}
		for card_id in slots:
			if _contains_card(prohibited, card_id):
				result.append({"player": i, "kind": PROBLEM_PROHIBITED, "card_id": card_id})
	return result

#one line per problem, for the player
static func describe_problems(problems: Array, heroes: Array) -> String:
	var lines = []
	for problem in problems:
		var card_name = cfc.get_card_name_by_id(problem["card_id"])
		var player = problem["player"]
		var hero_id = heroes[player].get("hero_id", "") if player < heroes.size() else ""
		var deck_data = heroes[player].get("deck_data", {}) if player < heroes.size() else {}
		var deck = "the deck of " + cfc.get_card_name_by_id(hero_id)
		if typeof(deck_data) == TYPE_DICTIONARY and deck_data.get("name", ""):
			deck = "\"" + str(deck_data["name"]) + "\""
		match problem["kind"]:
			PROBLEM_HERO:
				lines.append("Player " + str(player + 1) + " must play the campaign's hero, not " + card_name)
			PROBLEM_PROHIBITED:
				lines.append(card_name + " (in " + deck + ") can't be used in this campaign")
	return PoolStringArray(lines).join("\n")

#the campaign's copy of a deck: the deck without the cards the campaign
#took away. The deck itself (its file) is left alone.
#{"deck_data": the copy, "removed": [card ids taken out]}
static func strip_banned(state, deck_data: Dictionary) -> Dictionary:
	var result = {"deck_data": deck_data, "removed": []}
	if !state or !deck_data.has("slots"):
		return result
	var banned = state.get_banned_cards()
	if !banned:
		return result
	var copy = deck_data.duplicate(true)
	for card_id in deck_data["slots"]:
		if _contains_card(banned, card_id):
			copy["slots"].erase(card_id)
			result["removed"].append(card_id)
	if result["removed"]:
		result["deck_data"] = copy
	return result

#card_id is in cards, as itself or as a reprint (duplicate_of_code)
static func _contains_card(cards: Array, card_id) -> bool:
	if !cards:
		return false
	var ids = [str(card_id)]
	var card_data = cfc.get_card_by_id(str(card_id))
	if card_data and card_data.get("duplicate_of_code", ""):
		ids.append(str(card_data["duplicate_of_code"]))
	ids += cfc.reverse_duplicates.get(str(card_id), [])
	for one_id in ids:
		if one_id in cards:
			return true
	return false
