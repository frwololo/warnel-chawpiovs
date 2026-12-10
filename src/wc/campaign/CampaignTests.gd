# Campaign tests (TestSuite): a test's "init_campaign" is the campaign
# before the game, a partial campaign.json; its "end_campaign" the campaign
# after it, compared key by key as "end" is. The campaign lives in memory
# during a test (CampaignState.in_memory): no file is read or written.
extends Reference

const CampaignData = preload("res://src/wc/campaign/CampaignData.gd")
const CampaignState = preload("res://src/wc/campaign/CampaignState.gd")

#the campaign of a test. heroes: [{"hero_id", "deck_data"}], the team of
#"init", in seat order. Anything init_campaign leaves out takes its default
#(a new campaign of those heroes); "players" entries are merged with the
#default players, seat by seat
static func build_state(init_campaign: Dictionary, heroes: Array):
	var code = str(init_campaign.get("campaign_id", ""))
	if !CampaignData.get_campaign(code):
		return null
	var state = CampaignState.new_campaign(code, bool(init_campaign.get("expert_campaign", false)))
	state.set_players(heroes)
	var data = state.to_dict()
	for key in init_campaign:
		var value = init_campaign[key]
		match key:
			"players":
				for i in value.size():
					if i >= data["players"].size():
						break
					for player_key in value[i]:
						if player_key == "values":
							for value_key in value[i]["values"]:
								data["players"][i]["values"][value_key] = value[i]["values"][value_key]
						else:
							data["players"][i][player_key] = value[i][player_key]
			"group", "nodes":
				for sub_key in value:
					data[key][sub_key] = value[sub_key]
			_:
				data[key] = value
	data = normalize(data)
	var result = CampaignState.from_dict(data)
	if result:
		result.in_memory = true
	return result

#the scenario option "campaign" of the test's game
static func campaign_option(state) -> Dictionary:
	return {
		"id": state.campaign_id,
		"node": state.current_node,
		"expert_campaign": state.expert_campaign,
	}

#the scheme of the campaign's current node, for an init without scenario
static func scheme_code(init_campaign: Dictionary) -> String:
	var code = str(init_campaign.get("campaign_id", ""))
	var node = str(init_campaign.get("current_node", CampaignData.get_start_node(code)))
	var scenario = CampaignData.get_node_scenario(code, node)
	return str(scenario.get("scheme_id", ""))

#the state as a test compares it: JSON values, card names turned into ids
#in the card lists ("campaign_cards", "cards" log entries)
static func state_dict(state) -> Dictionary:
	return normalize(WCUtils.replace_real_to_int(parse_json(to_json(state.to_dict()))))

#card names (or "name #id") as ids in the card lists, so that a test can
#write either. code: the campaign, for data that doesn't say it (an
#"end_campaign" usually doesn't)
static func normalize(data: Dictionary, code = "") -> Dictionary:
	if !code:
		code = str(data.get("campaign_id", ""))
	var schema = CampaignData.get_log_schema(code) if code else {}
	var result = data.duplicate(true)
	for player in result.get("players", []):
		if typeof(player) != TYPE_DICTIONARY:
			continue
		if player.has("hero_id"):
			player["hero_id"] = _card_id(player["hero_id"])
		if player.has("campaign_cards"):
			player["campaign_cards"] = _card_ids(player["campaign_cards"])
		var values = player.get("values", {})
		for key in values:
			if schema.get(key, {}).get("type", "") == "cards":
				values[key] = _card_ids(values[key])
	var group = result.get("group", {})
	for key in group:
		if schema.get(key, {}).get("type", "") == "cards":
			group[key] = _card_ids(group[key])
	return result

static func _card_ids(cards) -> Array:
	var result = []
	if typeof(cards) != TYPE_ARRAY:
		return result
	for card in cards:
		result.append(_card_id(card))
	return result

static func _card_id(card) -> String:
	var text = str(card)
	if "#" in text:
		text = text.split("#")[1].strip_edges()
	var card_id = cfc.get_corrected_card_id(text)
	return card_id if card_id else text
