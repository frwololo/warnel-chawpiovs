# The rules a team must follow to play the next scenario of a campaign, in
# one place: TeamSelection checks them before launching, the multiplayer
# host will too. Also the campaign's copy of a deck (campaign_deck).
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
	#them (campaign_deck)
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

#expert campaign: the decks whose aspect or basic cards changed since the
#first scenario, one line each ("" if none). Not a problem: a warning
#(CampaignState.deck_lock_differences)
static func deck_warnings(state, heroes: Array) -> String:
	if !state:
		return ""
	var lines = []
	for i in heroes.size():
		var deck_data = heroes[i].get("deck_data", {})
		var differences = state.deck_lock_differences(i, deck_data)
		if !differences:
			continue
		var deck = "the deck of " + cfc.get_card_name_by_id(heroes[i].get("hero_id", ""))
		if typeof(deck_data) == TYPE_DICTIONARY and deck_data.get("name", ""):
			deck = "\"" + str(deck_data["name"]) + "\""
		var changed = cfc.get_card_name_by_id(differences[0])
		if differences.size() > 1:
			changed += " and " + str(differences.size() - 1) + " more"
		lines.append(deck + " (" + changed + ")")
	return PoolStringArray(lines).join("\n")

#the campaign's copy of a player's deck (player: seat, 0 indexed): the deck
#with the cards the campaign added (rewards), without the cards it took
#away (allies in Hydra Prison), as the game will load it. The deck itself
#(its file) is left alone.
#{"deck_data": the copy, "added": [card ids], "removed": [card ids]}
static func campaign_deck(state, player_index: int, deck_data: Dictionary) -> Dictionary:
	var result = {"deck_data": deck_data, "added": [], "removed": []}
	if !state or !deck_data.has("slots"):
		return result
	var copy = deck_data.duplicate(true)
	var slots: Dictionary = copy["slots"]
	for card_id in state.get_campaign_cards(player_index):
		slots[card_id] = slots.get(card_id, 0) + 1
		result["added"].append(card_id)
	var banned = state.get_banned_cards()
	for card_id in slots.keys():
		if _contains_card(banned, card_id):
			slots.erase(card_id)
			result["removed"].append(card_id)
			result["added"].erase(card_id)
	if result["added"] or result["removed"]:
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
