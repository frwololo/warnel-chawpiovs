# What the campaign does around a game: the cards it adds to the decks when
# the board loads, and the Victory / Defeat steps when a game ends, which
# read the board as the game left it ("record the delay counters on the main
# scheme") and write the campaign log.
#
# The Setup steps run during the game setup (Board, setup step 13) as
# ScriptingEngine tasks: see ScenarioDeckData.load_from_dict and the
# "campaign_*" tasks of the ScriptingEngine. The Victory steps run here, as
# soon as the game ends, without the stack: they only read the board and
# write the log. Their tasks:
#   {"name": "campaign_log", "op", "key", "value" or "collect"}
#   {"name": "add_campaign_cards", "collect"}: each player gets the cards
#       collected for them (the Captive allies they rescued)
#   {"name": "step", "step": step id}: a reward screen, done on the map
#       (choose_card, upgrade_card)
#   {"name": "if", "condition", "then": [...], "else": [...]}
#   {"name": "lose_campaign"}
#   {"name": "check_off_modulars"}: the flag of each modular set the game
#       used, in the campaign's "modular_log" (MojoMania), is set
#   {"name": "progress_node", "node" (default: the scenario played),
#       "amount": 1}: Fear No Evil, a scenario lost in an expert campaign
#   {"name": "fail_node", "from": "completed"}: a node of that status at
#       random gets failed (Fear No Evil, Kingpin lost in an expert campaign)
# "collect" reads the board, see collect()
extends Reference

const CampaignData = preload("res://src/wc/campaign/CampaignData.gd")

#
# The villain of a scenario offering a choice of them ("unique_villains":
# Fear No Evil)
#

#the villain a node has, or "" (none yet, or the campaign doesn't link them)
static func get_linked_villain(state, node_id: String) -> String:
	if !state or !CampaignData.has_unique_villains(state.campaign_id):
		return ""
	return state.get_node_villain(node_id)

#the node's villain, picked at random when it has none (not one another
#node got) and linked to it: called when the scenario is launched
static func link_villain(state, node_id: String, villain_keys: Array) -> String:
	var linked = get_linked_villain(state, node_id)
	if linked or !state or !CampaignData.has_unique_villains(state.campaign_id) or !villain_keys:
		return linked
	var left = []
	var used = state.get_used_villains(node_id)
	#"exclude_hero_villains" (Shadowland): no villain named as a player's
	#hero (a Daredevil player: no Daredevil villain)
	if CampaignData.excludes_hero_villains(state.campaign_id):
		for player in state.players:
			var hero = cfc.card_definitions.get(cfc.get_corrected_card_id(str(player.get("hero_id", ""))), {})
			used.append(str(hero.get("Name", hero.get("name", ""))))
	for key in villain_keys:
		if !(str(key) in used):
			left.append(str(key))
	if !left:
		left = villain_keys.duplicate()
	randomize()
	var result = str(left[randi() % left.size()])
	state.set_node_villain(node_id, result)
	return result

#
# Loading the decks
#

#the cards the campaign adds to a hero's deck (hero_id: the board's, from 1)
#(and the cards picked for this game when it was launched: role-building)
static func get_extra_deck_cards(state, hero_id: int) -> Array:
	if !state:
		return []
	var result = state.get_campaign_cards(hero_id - 1)
	result += get_launch_picks_of(state, hero_id - 1)
	return result

#
# The picks made when a scenario is launched (Mutant Genesis: role-building:
# "each player may add up to one event and/or one upgrade from their role's
# aspects to their deck, for this game", not counting toward deck size, not
# a card the deck already has). The campaign's "launch_picks":
#   {"log_key": a player card list of the log (hidden), where the picks are
#       kept until the scenario is won,
#    "title": the dialog's title (default: Role-building),
#    "text": shown above the picks. With "limits_from", one line per card of
#        its log list, where "[limits_from]" is that card's limits key and
#        "[<log key>:<property>]" a property of that card ("shortname"),
#    "aspects": {"choice": a player choice of the log (role), "map": {value:
#        [aspects]}}: the aspects a player picks from,
#    "limits": {type_code: how many}: the types picked, and how many of each
#        (a key may also be "<aspect> <type_code>": "protection ally"),
#    "limits_from": {"log_key": a card list of the log, "cards": {card id:
#        a limits key}}: more limits, one per card of the log (Agents of
#        S.H.I.E.L.D.: each evidence gained lets each player pick a card),
#    "unique": true: a card a player picked can't be picked by another,
#    "keep_deck_titles": true: the titles the deck has can be picked too,
#    "cost": {"text", "options": [{"text" ({value}: the value of the log),
#        "value_key": a counter of the log, "below": the pick is possible
#        while value_key + what is already paid is below it ("below_expert":
#        in an expert campaign), "log_key": a counter of the log set to how
#        many picks were paid with this option}]}: what each pick costs}
# A scenario asks for them with "launch_picks": {"condition": ...} (checked
# with the log when the game is launched)
#

static func launch_picks_enabled(state, node_id: String) -> bool:
	if !state or !CampaignData.get_launch_picks(state.campaign_id):
		return false
	var node_picks = CampaignData.get_node_scenario(state.campaign_id, node_id).get("launch_picks", null)
	if typeof(node_picks) != TYPE_DICTIONARY:
		return false
	if !check_condition(state, node_picks.get("condition", {})):
		return false
	for value in get_launch_pick_limits(state).values():
		if value > 0:
			return true
	return false

#{limits key: how many}: "limits", plus one per log card of "limits_from"
static func get_launch_pick_limits(state) -> Dictionary:
	var definition = CampaignData.get_launch_picks(state.campaign_id)
	var result = definition.get("limits", {}).duplicate()
	var from = definition.get("limits_from", {})
	if from:
		var cards = state.get_value(str(from.get("log_key", "")))
		if typeof(cards) == TYPE_ARRAY:
			for card in cards:
				var key = from.get("cards", {}).get(str(card), "")
				if key:
					result[key] = int(result.get(key, 0)) + 1
	return result

#the text shown above the picks (see "text")
static func launch_picks_text(state) -> String:
	var definition = CampaignData.get_launch_picks(state.campaign_id)
	var text = str(definition.get("text", ""))
	var from = definition.get("limits_from", {})
	if !from:
		return text
	var log_key = str(from.get("log_key", ""))
	var cards = state.get_value(log_key)
	var lines = []
	if typeof(cards) == TYPE_ARRAY:
		for card in cards:
			var key = str(from.get("cards", {}).get(str(card), ""))
			if !key:
				continue
			var line = text.replace("[limits_from]", key)
			var card_id = cfc.get_corrected_card_id(str(card))
			var properties = cfc.card_definitions.get(card_id, {})
			var start = line.find("[" + log_key + ":")
			while start >= 0:
				var end = line.find("]", start)
				if end < 0:
					break
				var property = line.substr(start + log_key.length() + 2, end - start - log_key.length() - 2)
				line = line.substr(0, start) + str(properties.get(property, "")) + line.substr(end + 1)
				start = line.find("[" + log_key + ":")
			lines.append(line)
	return PoolStringArray(lines).join("\n")

#the limits key a card counts for ("" when none)
static func get_launch_pick_key(state, card_id: String) -> String:
	var card = cfc.card_definitions.get(card_id, {})
	var type_code = str(card.get("type_code", ""))
	var limits = get_launch_pick_limits(state)
	for key in [str(card.get("faction_code", "")) + " " + type_code, type_code]:
		if int(limits.get(key, 0)) > 0:
			return key
	return ""

#
# The choice the group makes when a scenario is launched (NeXt Evolution:
# "choose a campaign player side scheme that has not been chosen yet"). The
# campaign's "launch_choice":
#   {"log_key": a group card list of the log, where the card chosen is kept
#       until the scenario is won (its victory steps clear it): a scenario
#       played again after a defeat keeps the same choice, without asking,
#    "exclude_key": a group card list: the cards no longer offered,
#    "title", "text": shown by the dialog,
#    "options": [{"card": id, "log": [changes applied when it is chosen]}]}
# A scenario asks for it with "launch_choice": {"condition": ...} (checked
# with the log when the game is launched)
#

#a choice to make before this scenario starts
static func launch_choice_needed(state, node_id: String) -> bool:
	if !state:
		return false
	var definition = CampaignData.get_launch_choice(state.campaign_id)
	if !definition:
		return false
	var node_choice = CampaignData.get_node_scenario(state.campaign_id, node_id).get("launch_choice", null)
	if typeof(node_choice) != TYPE_DICTIONARY:
		return false
	if !check_condition(state, node_choice.get("condition", {})):
		return false
	#already made (the scenario played again after a defeat)
	if state.get_int_value(str(definition.get("log_key", ""))):
		return false
	return !get_launch_choice_options(state).empty()

#the cards that can be chosen (card ids)
static func get_launch_choice_options(state) -> Array:
	var definition = CampaignData.get_launch_choice(state.campaign_id)
	var excluded = state.get_value(str(definition.get("exclude_key", ""))) if definition.get("exclude_key") else []
	if typeof(excluded) != TYPE_ARRAY:
		excluded = []
	var result = []
	for option in definition.get("options", []):
		if typeof(option) != TYPE_DICTIONARY:
			continue
		var card_id = cfc.get_corrected_card_id(str(option.get("card", "")))
		if card_id and !(card_id in excluded):
			result.append(card_id)
	return result

#records the card chosen and applies its changes to the log
static func apply_launch_choice(state, card_id: String):
	var definition = CampaignData.get_launch_choice(state.campaign_id)
	var key = str(definition.get("log_key", ""))
	if !key or !card_id:
		return
	state.apply({"op": "set", "key": key, "value": [card_id]})
	for option in definition.get("options", []):
		if typeof(option) != TYPE_DICTIONARY:
			continue
		if cfc.get_corrected_card_id(str(option.get("card", ""))) != card_id:
			continue
		for change in option.get("log", []):
			if typeof(change) == TYPE_DICTIONARY:
				state.apply(change)

#the cards a player picked for this game
static func get_launch_picks_of(state, player_index: int) -> Array:
	var key = str(CampaignData.get_launch_picks(state.campaign_id).get("log_key", ""))
	if !key:
		return []
	var cards = state.get_value(key, player_index)
	var result = []
	if typeof(cards) == TYPE_ARRAY:
		for card in cards:
			result.append(str(card))
	return result

#the picks are for one scenario: forgotten once it is won
static func clear_launch_picks(state):
	var key = str(CampaignData.get_launch_picks(state.campaign_id).get("log_key", ""))
	if !key:
		return
	for player_index in state.get_player_count():
		if get_launch_picks_of(state, player_index):
			state.apply({"op": "set", "key": key, "value": [], "player": player_index})
	set_launch_pick_costs(state, [])

#the cost options of the picks (launch_picks "cost")
static func get_launch_pick_cost_options(state) -> Array:
	return CampaignData.get_launch_picks(state.campaign_id).get("cost", {}).get("options", [])

#records the costs paid: paid, the option index of each pick
static func set_launch_pick_costs(state, paid: Array):
	var options = get_launch_pick_cost_options(state)
	for i in options.size():
		var key = str(options[i].get("log_key", ""))
		if key:
			state.apply({"op": "set", "key": key, "value": paid.count(i)})

#the value of a cost option once the picks are paid (paid: option indexes)
static func get_launch_pick_cost_value(state, option_index: int, paid: Array) -> int:
	var option = get_launch_pick_cost_options(state)[option_index]
	return state.get_int_value(str(option.get("value_key", ""))) + paid.count(option_index)

#can one more pick be paid with this option
static func launch_pick_cost_allowed(state, option_index: int, paid: Array) -> bool:
	var option = get_launch_pick_cost_options(state)[option_index]
	var below = option.get("below_expert", option.get("below")) if state.expert_campaign else option.get("below")
	return below == null or get_launch_pick_cost_value(state, option_index, paid) < int(below)

#the cards a player can pick: the aspect cards of the types in "limits",
#from the aspects of their choice (role_value), one per title, minus the
#titles their deck already has (deck_slots: {card id: quantity}, their
#campaign cards too) and the cards the campaign banned
static func get_launch_pick_pool(state, role_value, deck_slots: Dictionary, player_index := -1) -> Array:
	var definition = CampaignData.get_launch_picks(state.campaign_id)
	#no "aspects": the limits keys name them ("protection ally")
	var aspects = definition.get("aspects", {}).get("map", {}).get(str(role_value), [])
	var in_deck = {}
	var deck_ids = deck_slots.keys()
	if player_index >= 0:
		deck_ids += state.get_campaign_cards(player_index)
	if definition.get("keep_deck_titles", false):
		deck_ids = []
	for card in deck_ids:
		var card_id = cfc.get_corrected_card_id(str(card))
		if card_id:
			in_deck[_card_title(card_id)] = true
	var banned = state.get_banned_cards()
	var result = []
	var titles = {}
	var ids = cfc.card_definitions.keys()
	ids.sort()
	for card_id in ids:
		var card = cfc.card_definitions[card_id]
		if definition.has("aspects") and !(str(card.get("faction_code", "")) in aspects):
			continue
		if !get_launch_pick_key(state, card_id):
			continue
		var title = _card_title(card_id)
		if !title or titles.has(title) or in_deck.has(title) or card_id in banned:
			continue
		titles[title] = true
		result.append(card_id)
	return result

static func _card_title(card_id: String) -> String:
	var card = cfc.card_definitions.get(card_id, {})
	return str(card.get("Name", card.get("name", "")))

#how many cards of a limits key a player may pick
static func get_launch_pick_limit(state, key: String) -> int:
	return int(get_launch_pick_limits(state).get(key, 0))

#cards no deck may use in this campaign any more
static func get_banned_cards(state) -> Array:
	if !state:
		return []
	return state.get_banned_cards()

#cards each deck loses for this scenario only (CampaignState.get_removed_cards)
static func get_removed_cards(state, node_id: String) -> Array:
	if !state:
		return []
	return state.get_removed_cards(node_id)

#
# The Setup steps
#

#the Setup tasks of a scenario, as the game runs them: the "if" tasks
#resolved with the campaign log (conditions on the board can't be checked
#before the game: only "campaign_value", "campaign_has_card",
#"expert_campaign"), "for_each_player" tasks made one per player, and
#{"campaign_value": key, ...} values replaced by their number:
#  {"name": "if", "condition", "then": [...], "else": [...]}
#  {"name": "for_each_player", "condition" (checked with each player's
#      values), "tasks": [...], "as_player": false}: "{hero_id}" in the
#      tasks is that player's hero id (from 1). "as_player": the tasks run
#      for that player (their choices, their reveals: "_campaign_player" on
#      each task, ScenarioDeckData)
#  {"campaign_value": key, "player": index, "multiplier": 1, "add": 0,
#      "min": none}: e.g. 3 minus the evasion counters recorded
#context: {"expert_mode": the scenario's mode} (the "expert_mode" condition)
static func expand_setup_tasks(state, tasks: Array, hero_id := 0, context := {}) -> Array:
	var result = []
	for task in tasks:
		if typeof(task) != TYPE_DICTIONARY:
			continue
		match str(task.get("name", "")):
			"if":
				var branch = "then" if check_condition(state, task.get("condition", {}), context) else "else"
				var nested = task.get(branch, [])
				if typeof(nested) == TYPE_ARRAY:
					result += expand_setup_tasks(state, nested, hero_id, context)
			"for_each_player":
				var nested = task.get("tasks", [])
				if !state or typeof(nested) != TYPE_ARRAY:
					continue
				for i in state.get_player_count():
					var condition = task.get("condition", {})
					if condition:
						condition = condition.duplicate(true)
						condition["player"] = i
						if !check_condition(state, condition, context):
							continue
					var player_tasks = expand_setup_tasks(state, nested, i + 1, context)
					if task.get("as_player", false):
						for player_task in player_tasks:
							player_task["_campaign_player"] = i + 1
					result += player_tasks
			_:
				result.append(_resolve_setup_values(state, task.duplicate(true), hero_id, context))
	return result

#also:
#  {"campaign_cards": key, "player"}: the card ids of a card list of the log
#      (the Osborn Tech recorded)
#  {"campaign_card": key, "player"}: its first card id ("" when empty: the
#      player's Planning Ahead card)
#  "{scenario_set}": the scenario's set code (the node's "set_code", context)
static func _resolve_setup_values(state, value, hero_id: int, context := {}):
	match typeof(value):
		TYPE_DICTIONARY:
			if value.has("campaign_cards") or value.has("campaign_card"):
				var key = str(value.get("campaign_cards", value.get("campaign_card", "")))
				var player = int(value.get("player", hero_id - 1 if hero_id else -1))
				var cards = state.get_value(key, player) if state else []
				if typeof(cards) != TYPE_ARRAY:
					cards = []
				var ids = []
				for card in cards:
					ids.append(str(card))
				if value.has("campaign_cards"):
					return ids
				return ids[0] if ids else ""
			#{"campaign_choice": key, "player"}: a player's choice of the log
			#(Mutant Genesis: their role), as text
			if value.has("campaign_choice"):
				var player = int(value.get("player", hero_id - 1 if hero_id else -1))
				var choice = state.get_value(str(value["campaign_choice"]), player) if state else ""
				return str(choice) if choice != null else ""
			#{"campaign_choice_map": key, "map": {choice: [cards]},
			#"exclude_key": group card list, "owner_hero_id": true}: the cards
			#of a player's choice (the role upgrades of their role), without
			#those in the list (removed from the campaign), owned by the player
			if value.has("campaign_choice_map"):
				var player = int(value.get("player", hero_id - 1 if hero_id else -1))
				var choice = state.get_value(str(value["campaign_choice_map"]), player) if state else ""
				var cards = value.get("map", {}).get(str(choice), [])
				var excluded = state.get_value(str(value.get("exclude_key", ""))) if state and value.get("exclude_key") else []
				if typeof(excluded) != TYPE_ARRAY:
					excluded = []
				var result = []
				for card in cards:
					var card_id = cfc.get_corrected_card_id(str(card))
					if !card_id or card_id in excluded:
						continue
					if value.get("owner_hero_id", false) and hero_id:
						result.append({"card": card_id, "owner_hero_id": hero_id})
					else:
						result.append(card_id)
				return result
			if value.has("campaign_value"):
				var player = int(value.get("player", hero_id - 1 if hero_id else -1))
				var number = state.get_int_value(str(value["campaign_value"]), player) if state else 0
				number = number * int(value.get("multiplier", 1)) + int(value.get("add", 0))
				if value.has("min"):
					number = max(number, int(value["min"]))
				return number
			for key in value.keys():
				value[key] = _resolve_setup_values(state, value[key], hero_id, context)
		TYPE_ARRAY:
			for i in value.size():
				value[i] = _resolve_setup_values(state, value[i], hero_id, context)
		TYPE_STRING:
			if value == "{hero_id}":
				return hero_id
			value = value.replace("{hero_id}", str(hero_id))
			value = value.replace("{scenario_set}", str(context.get("scenario_set", "")))
			#summaries: the player's hero, a value of the log
			if "{hero}" in value and state and hero_id > 0 and hero_id <= state.get_player_count():
				value = value.replace("{hero}", cfc.get_card_name_by_id(str(state.players[hero_id - 1].get("hero_id", ""))))
			while "{value:" in value:
				var start = value.find("{value:")
				var end = value.find("}", start)
				if end < 0:
					break
				var key = value.substr(start + 7, end - start - 7)
				var number = state.get_int_value(key, hero_id - 1 if hero_id else -1) if state else 0
				value = value.substr(0, start) + str(number) + value.substr(end + 1)
	return value

#
# What the campaign does at setup, told to the players (Board, after the
# scenario's description)
#

#the "summary" lines of the Setup tasks that run (expanded: their conditions
#checked), in order. A task's "summary" may name "{hero}" (for_each_player)
#and "{value:key}" (a number of the log)
static func setup_summaries(tasks: Array) -> Array:
	var result = []
	for task in tasks:
		if typeof(task) == TYPE_DICTIONARY and str(task.get("summary", "")):
			result.append(str(task["summary"]))
	return result

#the whole setup message (bbcode): the summaries, then what the campaign
#does to the decks (campaign cards added, cards removed for this scenario,
#banned cards). "" when there is nothing to tell
static func setup_message(state, node_id: String, summaries: Array) -> String:
	if !state:
		return ""
	var lines = []
	for summary in summaries:
		lines.append("- " + str(summary))
	for i in state.get_player_count():
		var cards = state.players[i].get("campaign_cards", [])
		if cards:
			lines.append("- " + cfc.get_card_name_by_id(str(state.players[i].get("hero_id", ""))) + "'s deck: + " + _card_names(cards))
	var removed = get_removed_cards(state, node_id)
	if removed:
		lines.append("- Removed from the decks for this scenario: " + _card_names(removed))
	var banned = get_banned_cards(state)
	if banned:
		lines.append("- Out of the decks for the rest of the campaign: " + _card_names(banned))
	return PoolStringArray(lines).join("\n")

#
# The end of a game
#

#result: "victory" or "defeat". Runs the node's Victory or Defeat steps,
#records the result, saves the campaign. pending: the log changes made
#during the game (campaign_log task), kept if the game is won
static func game_ended(state, node_id: String, result: String, log_file := "", pending := []):
	if !state:
		return
	if result == "victory":
		for change in pending:
			if typeof(change) == TYPE_DICTIONARY:
				state.apply(change)
		#expert campaign: hit points left, defeated heroes (they skip the
		#Victory steps)
		if state.expert_campaign:
			_record_hit_points(state)
			#the acceleration tokens paid for healing were placed at setup
			state.clear_heal_acceleration()
	var script_name = "victory" if result == "victory" else "defeat"
	var tasks = CampaignData.get_node_script(state.campaign_id, node_id, script_name, state.expert_campaign)
	var tracks_before = _track_values(state)
	run_tasks(state, tasks, node_id)
	#the boxes of the track nodes just marked ("victory" tasks: a step, an
	#Osborn Tech recorded...). Not after the last scenario: nothing follows
	if result == "victory" and !CampaignData.is_final_node(state.campaign_id, node_id):
		run_tasks(state, track_victory_tasks(state, tracks_before), node_id)
	state.record_result(node_id, result, log_file)
	#Fear No Evil: scenarios progress before the next choice
	state.run_progression()
	#the picks are for this scenario: kept after a defeat, the scenario is
	#played again ("try again" reloads the same team, without TeamSelection;
	#launching from TeamSelection asks for them again)
	if result == "victory":
		clear_launch_picks(state)
	#expert campaign: losing its final scenario loses the campaign
	if result != "victory" and state.expert_campaign and CampaignData.is_final_node(state.campaign_id, node_id):
		if CampaignData.get_expert(state.campaign_id).get("lose_on_final_defeat", true):
			state.lose_campaign()
	state.save()

#
# What a game changed (the end of game screen: GameOver)
#

#the campaign's changes since before (an earlier to_dict, deep copy), as
#lines (bbcode): each player's new campaign cards, hit points and log
#values, then the group's log values, then the steps waiting on the
#campaign screen. Hidden log entries are left out
static func describe_changes(before: Dictionary, state) -> Array:
	var lines = []
	if !state or !before:
		return lines
	var schema = CampaignData.get_log_schema(state.campaign_id)
	var players_before = before.get("players", [])
	for i in state.get_player_count():
		var player = state.players[i]
		var old_player = players_before[i] if i < players_before.size() else {}
		var player_lines = []
		var added = _cards_added(old_player.get("campaign_cards", []), player.get("campaign_cards", []))
		if added:
			player_lines.append("Campaign cards: + " + _card_names(added))
		var removed = _cards_added(player.get("campaign_cards", []), old_player.get("campaign_cards", []))
		if removed:
			player_lines.append("Campaign cards: - " + _card_names(removed))
		if !_same_value(old_player.get("hit_points", -1), player.get("hit_points", -1)) and int(player.get("hit_points", -1)) >= 0:
			player_lines.append("Hit points: " + str(player["hit_points"]))
		for key in schema:
			var definition = schema[key]
			if definition.get("scope", "group") != "player" or definition.get("hidden", false):
				continue
			var line = _change_line(definition, key, old_player.get("values", {}).get(key), player.get("values", {}).get(key))
			if line:
				player_lines.append(line)
		if player_lines:
			lines.append("[b]" + cfc.get_card_name_by_id(str(player.get("hero_id", ""))) + "[/b]")
			for line in player_lines:
				lines.append("  " + line)
	for key in schema:
		var definition = schema[key]
		if definition.get("scope", "group") != "group" or definition.get("hidden", false):
			continue
		var line = _change_line(definition, key, before.get("group", {}).get(key), state.group.get(key))
		if line:
			lines.append(line)
	#steps on the campaign screen (rewards, the Market...)
	var old_steps = before.get("pending_steps", []).size()
	var step_names = []
	for i in range(old_steps, state.pending_steps.size()):
		var step_id = str(state.pending_steps[i].get("step", ""))
		var step = CampaignData.get_step(state.campaign_id, step_id)
		step_names.append(str(step.get("name", step_id.capitalize())))
	if step_names:
		lines.append("[i]Next, on the campaign screen: " + PoolStringArray(step_names).join(", ") + "[/i]")
	return lines

#a log value that changed: "label: old -> new" (counters: with the
#difference), cards: the cards added; "" if it didn't change
static func _change_line(definition: Dictionary, key: String, old_value, new_value) -> String:
	if _same_value(old_value, new_value):
		return ""
	var label = str(definition.get("label", key))
	match definition.get("type", ""):
		"cards":
			var added = _cards_added(old_value if typeof(old_value) == TYPE_ARRAY else [], new_value if typeof(new_value) == TYPE_ARRAY else [])
			return label + ": + " + _card_names(added) if added else ""
		"flag":
			return label + ": " + ("yes" if new_value else "no")
		"counter", "track":
			var old_number = int(old_value) if old_value != null else 0
			var new_number = int(new_value) if new_value != null else 0
			if old_number == new_number:
				return ""
			var difference = new_number - old_number
			var line = label + ": " + str(old_number) + " -> " + str(new_number) + " (" + ("+" if difference > 0 else "") + str(difference) + ")"
			#a track: the boxes of the nodes just marked
			for milestone in track_milestones_between(definition, old_number, new_number):
				line += "\n    " + str(milestone.get("node", "")) + ": " + str(milestone.get("text", ""))
			return line
	if new_value == null:
		return ""
	return label + ": " + choice_text(definition, new_value)

#a "choice" value as its label ("options": {value: label}), else as is
static func choice_text(definition: Dictionary, value) -> String:
	var options = definition.get("options", {})
	if typeof(options) == TYPE_DICTIONARY and options.has(str(value)):
		return str(options[str(value)])
	return str(value)

#a "track" of the log (Sinister Motives' reputation track): its nodes are
#marked from the top, the boxes ("milestones": {"node", "side": "left"|
#"right", "text", "id"}) apply once their node is marked. The milestones of
#the nodes after from, up to to, in the order of the track (left first)
static func track_milestones_between(definition: Dictionary, from: int, to: int) -> Array:
	var result = []
	var milestones = definition.get("milestones", [])
	if typeof(milestones) != TYPE_ARRAY:
		return result
	for milestone in milestones:
		if typeof(milestone) != TYPE_DICTIONARY:
			continue
		var node = int(milestone.get("node", 0))
		if node > from and node <= to:
			result.append(milestone)
	result.sort_custom(TrackMilestoneSorter, "sort")
	return result

#{key: value} of the group's tracks
static func _track_values(state) -> Dictionary:
	var result = {}
	var schema = CampaignData.get_log_schema(state.campaign_id)
	for key in schema:
		if str(schema[key].get("type", "")) == "track" and schema[key].get("scope", "group") == "group":
			result[key] = state.get_int_value(key)
	return result

#A box ("milestone") of a track does things:
#  "victory": tasks run when its node is marked (end of a scenario won)
#  "setup": Setup tasks of every scenario once its node is marked
#  "game_rules": rules of every game once its node is marked
#      ({"extra_mulligans": 1})
#The "victory" tasks of the boxes whose node was marked since before ({key:
#value}, _track_values)
static func track_victory_tasks(state, before: Dictionary) -> Array:
	var result = []
	var schema = CampaignData.get_log_schema(state.campaign_id)
	for key in before:
		for milestone in track_milestones_between(schema.get(key, {}), int(before[key]), state.get_int_value(key)):
			var tasks = milestone.get("victory", [])
			if typeof(tasks) == TYPE_ARRAY:
				result += tasks.duplicate(true)
	return result

#the boxes reached on the group's tracks
static func reached_milestones(state) -> Array:
	var result = []
	if !state:
		return result
	var schema = CampaignData.get_log_schema(state.campaign_id)
	for key in _track_values(state):
		result += track_milestones_between(schema[key], 0, state.get_int_value(key))
	return result

#the "setup" tasks of the boxes reached, added to each scenario's Setup
#(ScenarioDeckData._add_campaign_setup)
static func track_setup_tasks(state) -> Array:
	var result = []
	for milestone in reached_milestones(state):
		var tasks = milestone.get("setup", [])
		if typeof(tasks) == TYPE_ARRAY:
			result += tasks.duplicate(true)
	return result

#a rule of the game from the boxes reached: numbers add up, dictionaries
#merge (0 / {} when none)
static func get_game_rule(state, rule: String):
	var result = null
	for milestone in reached_milestones(state):
		var rules = milestone.get("game_rules", {})
		if typeof(rules) != TYPE_DICTIONARY or !rules.has(rule):
			continue
		var value = rules[rule]
		if typeof(value) == TYPE_DICTIONARY:
			if result == null:
				result = {}
			for key in value:
				result[key] = value[key]
		else:
			result = (0 if result == null else int(result)) + int(value)
	return result

#the game rule of the running campaign game
static func campaign_game_rule(rule: String, default):
	if !gameData.is_campaign_game():
		return default
	var value = get_game_rule(gameData.campaign, rule)
	return default if value == null else value

class TrackMilestoneSorter:
	static func sort(a, b) -> bool:
		if int(a.get("node", 0)) != int(b.get("node", 0)):
			return int(a.get("node", 0)) < int(b.get("node", 0))
		return str(a.get("side", "left")) == "left" and str(b.get("side", "left")) != "left"

#a value of the log before and after: the same? Values of different types
#(a flag set to true where it was 0 or not there, a counter read back from
#a save as a real) are compared as numbers, never with == (an error in
#GDScript)
static func _same_value(a, b) -> bool:
	if typeof(a) == typeof(b):
		return a == b
	var numbers = [TYPE_NIL, TYPE_BOOL, TYPE_INT, TYPE_REAL]
	if typeof(a) in numbers and typeof(b) in numbers:
		return _as_number(a) == _as_number(b)
	return false

static func _as_number(value) -> float:
	match typeof(value):
		TYPE_NIL:
			return 0.0
		TYPE_BOOL:
			return 1.0 if value else 0.0
	return float(value)

#the cards of after that are not in before (one copy each)
static func _cards_added(before: Array, after: Array) -> Array:
	var left = before.duplicate()
	var result = []
	for card_id in after:
		if card_id in left:
			left.erase(card_id)
		else:
			result.append(card_id)
	return result

static func _card_names(card_ids: Array) -> String:
	var names = []
	for card_id in card_ids:
		names.append(cfc.get_card_name_by_id(str(card_id)))
	return PoolStringArray(names).join(", ")

static func _record_hit_points(state):
	var hit_points = collect({"from": "hit_points", "per_player": true})
	for i in state.get_player_count():
		var defeated = (i + 1) in gameData.dead_heroes
		var left = int(hit_points.get(i, -1))
		if left < 0 and !defeated:
			continue
		state.record_hit_points(i, left, defeated)

#expert campaign: a player defeated in the won scenario skips its Victory
#steps
static func _skips_victory(state, player_index) -> bool:
	return state.expert_campaign and state.is_defeated(int(player_index))

static func run_tasks(state, tasks: Array, node_id := ""):
	for task in tasks:
		if typeof(task) != TYPE_DICTIONARY:
			continue
		match str(task.get("name", "")):
			"campaign_log":
				_campaign_log(state, task)
			"add_campaign_cards":
				_add_campaign_cards(state, task)
			"step":
				var step_id = str(task.get("step", ""))
				state.queue_step(step_id, node_id, deal_step_offers(state, CampaignData.get_step(state.campaign_id, step_id)))
			"if":
				var branch = "then" if check_condition(state, task.get("condition", {})) else "else"
				var nested = task.get(branch, [])
				if typeof(nested) == TYPE_ARRAY:
					run_tasks(state, nested, node_id)
			"lose_campaign":
				state.lose_campaign()
			#the modular sets of this game checked off ("modular_log")
			"check_off_modulars":
				var modular_log = CampaignData.get_modular_log(state.campaign_id)
				var used = gameData.scenario.modular_sets if gameData.scenario else []
				for modular_id in used:
					if modular_log.has(modular_id):
						state.apply({"op": "set", "key": str(modular_log[modular_id]), "value": true, "player": -1})
			"progress_node":
				state.progress_node(str(task.get("node", node_id)), int(task.get("amount", 1)))
			"fail_node":
				var candidates = []
				for one in CampaignData.get_ordered_nodes(state.campaign_id):
					if state.get_node_status(one) == str(task.get("from", "completed")):
						candidates.append(one)
				if candidates:
					randomize()
					state.fail_node(candidates[randi() % candidates.size()])
			var unknown:
				cfc.LOG("campaign: unknown end of game task " + str(unknown))

#"all_players": true: the same value for each player (a player entry, e.g.
#the units each player gains)
#"random_from": [cards]: the value is one of them at random, not in the
#list yet (the host draws it: its campaign is the one shared)
static func _campaign_log(state, task: Dictionary):
	var key = str(task.get("key", ""))
	var op = str(task.get("op", "set"))
	var collect_def = task.get("collect", {})
	var value = task.get("value", null)
	#a value of the log ({"campaign_value": key}: Sinister Motives' Final
	#Reputation Score, the reputation marked)
	if typeof(value) == TYPE_DICTIONARY and value.has("campaign_value"):
		value = state.get_int_value(str(value["campaign_value"]), int(value.get("player", -1)))
	#the cards of a card list of the log ({"campaign_cards": key}: Agents of
	#S.H.I.E.L.D., the S.H.I.E.L.D. envelope is the evidence minus the A.I.M.
	#envelope)
	elif typeof(value) == TYPE_DICTIONARY and value.has("campaign_cards"):
		value = state.get_value(str(value["campaign_cards"]), int(value.get("player", -1)))
		value = value.duplicate() if typeof(value) == TYPE_ARRAY else []
	#"random_from": [cards]: one of these cards at random, not in the list
	#yet (an Osborn Tech recorded). None left: nothing happens
	if task.has("random_from"):
		var already = state.get_value(key, int(task.get("player", -1)))
		if typeof(already) != TYPE_ARRAY:
			already = []
		var left = []
		#{"campaign_cards": key}: the cards of a card list of the log (Agents
		#of S.H.I.E.L.D.: the S.H.I.E.L.D. envelope)
		var pool = task["random_from"]
		if typeof(pool) == TYPE_DICTIONARY:
			pool = state.get_value(str(pool.get("campaign_cards", "")))
			if typeof(pool) != TYPE_ARRAY:
				pool = []
		for card in pool:
			var card_id = cfc.get_corrected_card_id(str(card))
			if card_id and !(card_id in already):
				left.append(card_id)
		if !left:
			return
		value = left[randi() % left.size()]
	if collect_def:
		value = collect(collect_def)
		if collect_def.get("per_player", false):
			for player_index in value:
				if _skips_victory(state, player_index):
					continue
				state.apply({"op": op, "key": key, "value": value[player_index], "player": player_index})
			return
	if task.get("all_players", false):
		for player_index in state.get_player_count():
			if _skips_victory(state, player_index):
				continue
			state.apply({"op": op, "key": key, "value": value, "player": player_index})
		return
	state.apply({"op": op, "key": key, "value": value, "player": int(task.get("player", -1))})

static func _add_campaign_cards(state, task: Dictionary):
	var collect_def = task.get("collect", {}).duplicate()
	collect_def["per_player"] = true
	var collected = collect(collect_def)
	for player_index in collected:
		if _skips_victory(state, player_index):
			continue
		var cards = collected[player_index]
		if typeof(cards) != TYPE_ARRAY:
			cards = [cards]
		for card_id in cards:
			state.add_campaign_card(player_index, str(card_id))

#conditions of "if" tasks, read when the game ends (the board) or before it
#(the log only, Setup steps):
#  {"card_in_play": card name or id}: a card of that name on the board
#  {"main_scheme_stage": "1B"}: the main scheme's stage
#  {"collect": collect definition, "comparison", "value",
#      "value_per_player": false}: the number collected (a list: its size)
#  {"campaign_value": key, "comparison": "eq"|"ne"|"gt"|"ge"|"lt"|"le", "value"}
#  {"campaign_has_card": card id or name, "key"}: a card list of the log has
#      that card
#  {"expert_campaign": true|false}
#  {"campaign_node": node id, "status": "open"|"completed"|"failed"}
#  {"expert_mode": true|false}: the scenario played in expert mode (context,
#      or the game's)
#  {"not": condition}
static func check_condition(state, condition, context := {}) -> bool:
	if typeof(condition) != TYPE_DICTIONARY or !condition:
		return true
	if condition.has("not"):
		return !check_condition(state, condition["not"], context)
	if condition.has("expert_mode"):
		var expert_mode = context.get("expert_mode", false)
		if !context.has("expert_mode") and gameData.scenario:
			expert_mode = gameData.scenario.get_scenario_option("expert_mode")
		if bool(condition["expert_mode"]) != bool(expert_mode):
			return false
	if condition.has("expert_campaign"):
		if !state or bool(condition["expert_campaign"]) != bool(state.expert_campaign):
			return false
	if condition.has("campaign_node"):
		if !state or state.get_node_status(str(condition["campaign_node"])) != str(condition.get("status", "completed")):
			return false
	if condition.has("card_in_play"):
		if !_find_card_in_play(str(condition["card_in_play"])):
			return false
	if condition.has("main_scheme_stage"):
		var scheme = gameData.get_main_scheme()
		if !scheme or str(scheme.get_property("stage", "")).to_upper() != str(condition["main_scheme_stage"]).to_upper():
			return false
	if condition.has("collect"):
		var collected = collect(condition["collect"])
		var number = collected.size() if typeof(collected) == TYPE_ARRAY else int(collected)
		var other = int(condition.get("value", 1))
		#"value_per_player": the value is per player (Sinister Motives:
		#"fewer than 1 per player acceleration tokens in play")
		if condition.get("value_per_player", false):
			other *= int(max(1, gameData.get_team_size()))
		if !compare(number, str(condition.get("comparison", "ge")), other):
			return false
	if condition.has("campaign_value"):
		var value = state.get_int_value(str(condition["campaign_value"]), int(condition.get("player", -1))) if state else 0
		if !compare(value, str(condition.get("comparison", "ge")), int(condition.get("value", 1))):
			return false
	if condition.has("campaign_has_card"):
		var cards = state.get_value(str(condition.get("key", ""))) if state else []
		var card_id = cfc.get_corrected_card_id(str(condition["campaign_has_card"]))
		if typeof(cards) != TYPE_ARRAY or !(card_id in cards):
			return false
	return true

static func compare(value: int, comparison: String, other: int) -> bool:
	match comparison:
		"eq":
			return value == other
		"ne":
			return value != other
		"gt":
			return value > other
		"lt":
			return value < other
		"le":
			return value <= other
	return value >= other

static func _board():
	if !cfc.NMAP.has("board") or !is_instance_valid(cfc.NMAP.board):
		return null
	return cfc.NMAP.board

static func _find_card_in_play(card_name_or_id: String):
	var board = _board()
	if !board:
		return null
	var card_id = cfc.get_corrected_card_id(card_name_or_id)
	for card in board.get_all_cards(false):
		if !is_instance_valid(card):
			continue
		if card.canonical_id == card_id or card.canonical_name == card_name_or_id:
			return card
	return null

static func _container_name(card) -> String:
	var parent = card.get_parent()
	if parent and parent.is_in_group("piles"):
		return parent.name
	if parent and parent.is_in_group("hands"):
		return "hand"
	return "board"

#reads the board when a game ends. "per_player": true returns
#{player index: value}, else one value.
#  {"from": "cards", "filter_properties": {...}, ("filter_properties2"...),
#      "exclude_containers": [pile names], "containers": [only these:
#      "board" for the cards in play, pile names], "hosted_by": card name,
#      "hosted_by_identity": true (attached to a hero/alter-ego),
#      "player_cards": true (owned by a player)}:
#      the ids of the matching cards (hosted cards only with "hosted_by",
#      per player: the cards each player controls). Then, for one value:
#      "count": true (how many), "sum": property (e.g. "victory"),
#      "divide": n (rounded down), "max": n
#      "tokens": {name: n}: only the cards with exactly n of these tokens
#  {"from": "tokens", "subject": "main_scheme"|card name|"all" (every card in
#      play)|[card names] (the first in play: a double-sided card's two
#      names), "token_name"}
#  {"from": "defeated_heroes"}: how many heroes were defeated
#  {"from": "engaged"}: per player, engaged with an enemy (not the villain)
#  {"from": "hero_form"}: per player, in hero form
#  {"from": "hit_points"}: per player, hit points left
static func collect(definition: Dictionary):
	var per_player = definition.get("per_player", false)
	var source = str(definition.get("from", "cards"))
	var team_size = gameData.get_team_size()
	match source:
		"tokens":
			var subject = null
			var subject_name = str(definition.get("subject", "main_scheme"))
			#"all": the tokens on every card in play (acceleration tokens on
			#several main schemes)
			if subject_name == "all":
				var total = 0
				var board = _board()
				if board:
					for card in board.get_all_cards(false):
						if is_instance_valid(card) and _container_name(card) == "board":
							total += int(card.tokens.get_token_count(str(definition.get("token_name", ""))))
				return total
			if typeof(definition.get("subject")) == TYPE_ARRAY:
				for one_name in definition["subject"]:
					subject = _find_card_in_play(str(one_name))
					if subject:
						break
			elif subject_name == "main_scheme":
				subject = gameData.get_main_scheme()
			else:
				subject = _find_card_in_play(subject_name)
			if !subject or !is_instance_valid(subject):
				return 0
			return int(subject.tokens.get_token_count(str(definition.get("token_name", ""))))
		"defeated_heroes":
			return gameData.dead_heroes.size()
		"engaged", "hero_form", "hit_points":
			var result = {}
			for i in team_size:
				var hero_id = i + 1
				var value = null
				match source:
					"engaged":
						var engaged = false
						var board = _board()
						if board:
							for enemy in board.get_enemies_engaged_with(hero_id, false):
								if is_instance_valid(enemy):
									engaged = true
									break
						value = engaged
					"hero_form":
						var identity = gameData.get_identity_card(hero_id)
						value = bool(identity and identity.is_hero_form())
					"hit_points":
						#-1: no hero on the board
						var identity = gameData.get_identity_card(hero_id)
						value = -1
						if identity:
							value = max(0, int(identity.get_property("health", 0, true)) - identity.tokens.get_token_count("damage"))
				result[i] = value
			return result if per_player else result.get(0)
		_:
			var cards = _collect_cards(definition, per_player, team_size)
			if per_player:
				for player_index in cards:
					cards[player_index] = _cards_to_value(cards[player_index], definition)
				return cards
			return _cards_to_value(cards, definition)

#the cards collected (objects) as the definition asks: their ids, or a number
static func _cards_to_value(cards: Array, definition: Dictionary):
	var number = null
	if definition.has("sum"):
		number = 0
		for card in cards:
			number += int(card.get_property(str(definition["sum"]), 0))
	elif definition.get("count", false) or definition.has("divide") or definition.has("max"):
		number = cards.size()
	if number == null:
		var ids = []
		for card in cards:
			ids.append(card.canonical_id)
		return ids
	if definition.has("divide") and int(definition["divide"]) > 0:
		number = int(floor(number / float(definition["divide"])))
	if definition.has("max"):
		number = min(number, int(definition["max"]))
	return number

static func _collect_cards(definition: Dictionary, per_player: bool, team_size: int):
	var board = _board()
	var result = {}
	for i in team_size:
		result[i] = []
	var group_result = []
	if !board:
		return result if per_player else group_result
	var excluded = definition.get("exclude_containers", [])
	var only_in = definition.get("containers", [])
	var hosted_by = str(definition.get("hosted_by", ""))
	var host = null
	if hosted_by:
		host = _find_card_in_play(hosted_by)
		if !host:
			return result if per_player else group_result
	for card in board.get_all_cards(true):
		if !is_instance_valid(card):
			continue
		if host:
			if card.current_host_card != host:
				continue
		elif card.current_host_card and !card.is_faceup:
			#facedown under a card: not in the game (a Captive ally still captured)
			continue
		var container = _container_name(card)
		if container in excluded:
			continue
		if only_in and !(container in only_in):
			continue
		if definition.get("hosted_by_identity", false):
			var card_host = card.current_host_card
			if !card_host or !is_instance_valid(card_host) or !(card_host.get_property("type_code", "") in ["hero", "alter_ego"]):
				continue
		if definition.get("player_cards", false) and card.get_owner_hero_id() < 1:
			continue
		if !_matches_filters(card, definition):
			continue
		if !_matches_tokens(card, definition.get("tokens", {})):
			continue
		if per_player:
			var hero_id = card.get_controller_hero_id()
			if definition.get("hosted_by_identity", false):
				hero_id = card.current_host_card.get_controller_hero_id()
			if hero_id < 1 or hero_id > team_size:
				continue
			result[hero_id - 1].append(card)
		else:
			group_result.append(card)
	return result if per_player else group_result

#"tokens": {name: n}: the card has exactly n of each
static func _matches_tokens(card, tokens) -> bool:
	if typeof(tokens) != TYPE_DICTIONARY:
		return true
	for token_name in tokens:
		var count = int(card.tokens.get_token_count(str(token_name)))
		#{"min": n}: at least n (Fear No Evil: Disturbed Psyche with 2 threat)
		if typeof(tokens[token_name]) == TYPE_DICTIONARY:
			if count < int(tokens[token_name].get("min", 0)):
				return false
		elif count != int(tokens[token_name]):
			return false
	return true

#every "filter_properties*" entry must match (SP.check_properties). A card
#facedown on the board has no properties while facedown (a Captive ally
#under Rescue Captives): its printed ones are checked
static func _matches_filters(card, definition: Dictionary) -> bool:
	var hidden = card.get("_hidden_properties")
	var visible_properties = null
	if hidden and typeof(hidden) == TYPE_DICTIONARY:
		visible_properties = card.properties
		card.properties = hidden
	var result = true
	for key in definition:
		if !str(key).begins_with("filter_properties"):
			continue
		var filters = definition[key]
		if typeof(filters) != TYPE_DICTIONARY:
			continue
		if visible_properties != null:
			filters = filters.duplicate()
			filters["use_printed_property"] = true
		if !SP.check_properties(card, filters):
			result = false
			break
	if visible_properties != null:
		card.properties = visible_properties
	return result

#
# The steps between two scenarios (reward screens)
#

#the players a step is for: all, or those for whom "players_condition"
#holds ({"campaign_value": key, ...} with each player's value)
static func get_step_players(state, step: Dictionary) -> Array:
	var result = []
	for i in state.get_player_count():
		if _skips_victory(state, i):
			continue
		var condition = step.get("players_condition", {})
		if condition:
			condition = condition.duplicate()
			condition["player"] = i
			if !check_condition(state, condition):
				continue
		result.append(i)
	return result

#"choose_card" is a shop: each card has a price ("prices": {card: price},
#1 when not given) and each player a budget:
# - "currency": a player counter of the log ("units"), paid on confirm. The
#   step is optional unless it says otherwise (buying nothing is fine)
# - no currency: "keep" (1), nothing paid. Each player picks as many cards
#   as they can, unless the step is "optional"
#A pick that goes over the budget drops the oldest picks (keep 1: the new
#pick replaces the old one)
static func has_currency(step: Dictionary) -> bool:
	return step.has("currency")

static func get_price(step: Dictionary, card_id: String) -> int:
	var prices = step.get("prices", {})
	if prices.has(card_id):
		return int(prices[card_id])
	#the prices may name a card the way the file does (name, "name #id")
	for key in prices:
		if cfc.get_corrected_card_id(str(key)) == card_id:
			return int(prices[key])
	return 1

static func get_budget(state, step: Dictionary, player_index: int) -> int:
	if has_currency(step):
		return int(state.get_value(str(step["currency"]), player_index))
	return int(step.get("keep", 1))

static func is_optional(step: Dictionary) -> bool:
	return bool(step.get("optional", has_currency(step)))

#"choose_card": the cards a player can pick: the step's cards, minus the
#ones the group already has when they are unique (one copy in the box)
#"choose_card" options:
#  "pool": where the cards come from: "cards" (the step's "cards", default),
#      "aspect_cards" (every aspect card, one per title: Aspect Advantage),
#      "player_deck" (the cards of the player's deck: Planning Ahead),
#      "log_cards" (a card list of the log, "log_pool_key": the group's, or
#      the player's own)
#  "random": N: each player is dealt N cards of the pool at random (drawn
#      when the step is queued: deal_step_offers) and picks among them
#  "searchable": true: a search field, the cards matching it shown (a pool
#      too big to show)
#  "add_to_deck": true: the picks join the player's deck (campaign cards),
#      "copies": a number or "deck_limit" (as many as a deck may have)
#  "log_key": a player card list of the log where the picks are recorded
static func get_step_choices(state, step: Dictionary, player_index: int) -> Array:
	var result = []
	match str(step.get("type", "")):
		"choose_card":
			var taken = state.get_all_campaign_cards() if step.get("unique", true) else []
			var pool = get_step_pool(state, step, player_index)
			if step.get("random", 0):
				var offers = state.get_current_step().get("offers", {})
				pool = offers.get(str(player_index), [])
			for card_id in pool:
				if card_id and !(card_id in taken) and !(card_id in result):
					result.append(card_id)
		"upgrade_card":
			#the player's cards that have an upgraded version
			var upgrades = step.get("upgrades", {})
			for card_id in state.get_campaign_cards(player_index):
				if upgrades.has(card_id):
					result.append(card_id)
	return result

#the cards a "choose_card" step picks from, before any random deal
static func get_step_pool(state, step: Dictionary, player_index: int) -> Array:
	var result = []
	match str(step.get("pool", "cards")):
		"aspect_cards":
			#"card_type": only that type (Age of Apocalypse: an upgrade, a
			#support from any aspect)
			var card_type = str(step.get("card_type", ""))
			var names = {}
			var ids = cfc.card_definitions.keys()
			ids.sort()
			for card_id in ids:
				var card = cfc.card_definitions[card_id]
				if !(str(card.get("faction_code", "")) in ASPECTS):
					continue
				if !(str(card.get("type_code", "")) in PLAYER_CARD_TYPES):
					continue
				if card_type and str(card.get("type_code", "")) != card_type:
					continue
				var name = str(card.get("Name", card.get("name", "")))
				if !name or names.has(name):
					continue
				names[name] = true
				result.append(card_id)
		"log_cards":
			#a card list of the log (Mutant Genesis: the captive allies
			#rescued), the player's own for a player list (Shadowland: the
			#supports and upgrades they controlled)
			var cards = state.get_value(str(step.get("log_pool_key", "")), player_index)
			if typeof(cards) == TYPE_ARRAY:
				for card in cards:
					var card_id = cfc.get_corrected_card_id(str(card))
					if card_id and !(card_id in result):
						result.append(card_id)
		"player_deck":
			if player_index < 0 or player_index >= state.get_player_count():
				return result
			var slots = state.players[player_index].get("deck_data", {}).get("slots", {})
			for card in slots:
				var card_id = cfc.get_corrected_card_id(str(card))
				if card_id and !(card_id in result):
					result.append(card_id)
			for card_id in state.get_campaign_cards(player_index):
				if !(card_id in result):
					result.append(card_id)
		_:
			for card in step.get("cards", []):
				var card_id = cfc.get_corrected_card_id(str(card))
				if card_id:
					result.append(card_id)
	return result

const ASPECTS := ["aggression", "justice", "leadership", "protection", "pool"]
const PLAYER_CARD_TYPES := ["ally", "event", "upgrade", "support", "resource", "player_side_scheme"]

#"random" steps: {player index (string): [card ids]}, each player dealt
#"random" cards of the pool not in the group's campaign cards. Players are
#dealt one after the other, the cards they were dealt going back (the
#S.H.I.E.L.D. Tech: "return the others to the collection")
static func deal_step_offers(state, step: Dictionary) -> Dictionary:
	var result = {}
	var count = int(step.get("random", 0))
	if count <= 0:
		return result
	var taken = state.get_all_campaign_cards() if step.get("unique", true) else []
	for player_index in get_step_players(state, step):
		var pool = []
		for card_id in get_step_pool(state, step, player_index):
			if !(card_id in taken):
				pool.append(card_id)
		var dealt = []
		while pool and dealt.size() < count:
			var card_id = pool[randi() % pool.size()]
			pool.erase(card_id)
			dealt.append(card_id)
		result[str(player_index)] = dealt
	return result

#how many copies a pick adds to the deck
static func _step_copies(step: Dictionary, card_id: String) -> int:
	var copies = step.get("copies", 1)
	if str(copies) == "deck_limit":
		var card = cfc.get_card_by_id(card_id)
		return int(max(1, int(card.get("deck_limit", 1)))) if card else 1
	return int(max(1, int(copies)))

#choices: {player index: [card ids]} ("choose_card": the cards picked,
#"upgrade_card": the cards to upgrade). Applies the step and moves on
static func apply_step(state, step: Dictionary, choices: Dictionary):
	match str(step.get("type", "")):
		"choose_card":
			for player_index in choices:
				for card_id in choices[player_index]:
					if step.get("add_to_deck", true):
						for _i in _step_copies(step, str(card_id)):
							state.add_campaign_card(int(player_index), str(card_id))
					if step.get("log_key"):
						state.apply({"op": "add", "key": str(step["log_key"]),
								"value": str(card_id), "player": int(player_index)})
					#bought with the currency
					if has_currency(step):
						state.apply({"op": "remove", "key": str(step["currency"]),
								"value": get_price(step, str(card_id)), "player": int(player_index)})
		"upgrade_card":
			var upgrades = step.get("upgrades", {})
			for player_index in choices:
				for card_id in choices[player_index]:
					var to_id = str(upgrades.get(card_id, ""))
					if to_id:
						state.replace_campaign_card(int(player_index), str(card_id), to_id)
	state.finish_current_step()
	state.save()
