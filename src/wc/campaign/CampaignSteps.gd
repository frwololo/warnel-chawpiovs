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
# "collect" reads the board, see collect()
extends Reference

const CampaignData = preload("res://src/wc/campaign/CampaignData.gd")

#
# Loading the decks
#

#the cards the campaign adds to a hero's deck (hero_id: the board's, from 1)
static func get_extra_deck_cards(state, hero_id: int) -> Array:
	if !state:
		return []
	return state.get_campaign_cards(hero_id - 1)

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
#      values), "tasks": [...]}: "{hero_id}" in the tasks is that player's
#      hero id (from 1)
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
					result += expand_setup_tasks(state, nested, i + 1, context)
			_:
				result.append(_resolve_setup_values(state, task.duplicate(true), hero_id))
	return result

static func _resolve_setup_values(state, value, hero_id: int):
	match typeof(value):
		TYPE_DICTIONARY:
			if value.has("campaign_value"):
				var player = int(value.get("player", hero_id - 1 if hero_id else -1))
				var number = state.get_int_value(str(value["campaign_value"]), player) if state else 0
				number = number * int(value.get("multiplier", 1)) + int(value.get("add", 0))
				if value.has("min"):
					number = max(number, int(value["min"]))
				return number
			for key in value.keys():
				value[key] = _resolve_setup_values(state, value[key], hero_id)
		TYPE_ARRAY:
			for i in value.size():
				value[i] = _resolve_setup_values(state, value[i], hero_id)
		TYPE_STRING:
			if value == "{hero_id}":
				return hero_id
			return value.replace("{hero_id}", str(hero_id))
	return value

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
	var script_name = "victory" if result == "victory" else "defeat"
	var tasks = CampaignData.get_node_script(state.campaign_id, node_id, script_name, state.expert_campaign)
	run_tasks(state, tasks, node_id)
	state.record_result(node_id, result, log_file)
	#expert campaign: losing its final scenario loses the campaign
	if result != "victory" and state.expert_campaign and CampaignData.is_final_node(state.campaign_id, node_id):
		if CampaignData.get_expert(state.campaign_id).get("lose_on_final_defeat", true):
			state.lose_campaign()
	state.save()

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
				state.queue_step(str(task.get("step", "")), node_id)
			"if":
				var branch = "then" if check_condition(state, task.get("condition", {})) else "else"
				var nested = task.get(branch, [])
				if typeof(nested) == TYPE_ARRAY:
					run_tasks(state, nested, node_id)
			"lose_campaign":
				state.lose_campaign()
			var unknown:
				cfc.LOG("campaign: unknown end of game task " + str(unknown))

#"all_players": true: the same value for each player (a player entry, e.g.
#the units each player gains)
static func _campaign_log(state, task: Dictionary):
	var key = str(task.get("key", ""))
	var op = str(task.get("op", "set"))
	var collect_def = task.get("collect", {})
	var value = task.get("value", null)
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
#  {"collect": collect definition, "comparison", "value"}: the number
#      collected (a list: its size)
#  {"campaign_value": key, "comparison": "eq"|"ne"|"gt"|"ge"|"lt"|"le", "value"}
#  {"campaign_has_card": card id or name, "key"}: a card list of the log has
#      that card
#  {"expert_campaign": true|false}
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
		if !compare(number, str(condition.get("comparison", "ge")), int(condition.get("value", 1))):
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
#  {"from": "tokens", "subject": "main_scheme"|card name, "token_name"}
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
			if subject_name == "main_scheme":
				subject = gameData.get_main_scheme()
			else:
				subject = _find_card_in_play(subject_name)
			if !subject or !is_instance_valid(subject):
				return 0
			return int(subject.tokens.get_token_count(str(definition.get("token_name", ""))))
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

#every "filter_properties*" entry must match (SP.check_properties)
static func _matches_filters(card, definition: Dictionary) -> bool:
	for key in definition:
		if !str(key).begins_with("filter_properties"):
			continue
		var filters = definition[key]
		if typeof(filters) != TYPE_DICTIONARY:
			continue
		if !SP.check_properties(card, filters):
			return false
	return true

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
static func get_step_choices(state, step: Dictionary, player_index: int) -> Array:
	var result = []
	match str(step.get("type", "")):
		"choose_card":
			var taken = state.get_all_campaign_cards() if step.get("unique", true) else []
			for card in step.get("cards", []):
				var card_id = cfc.get_corrected_card_id(str(card))
				if card_id and !(card_id in taken):
					result.append(card_id)
		"upgrade_card":
			#the player's cards that have an upgraded version
			var upgrades = step.get("upgrades", {})
			for card_id in state.get_campaign_cards(player_index):
				if upgrades.has(card_id):
					result.append(card_id)
	return result

#choices: {player index: [card ids]} ("choose_card": the cards picked,
#"upgrade_card": the cards to upgrade). Applies the step and moves on
static func apply_step(state, step: Dictionary, choices: Dictionary):
	match str(step.get("type", "")):
		"choose_card":
			for player_index in choices:
				for card_id in choices[player_index]:
					state.add_campaign_card(int(player_index), str(card_id))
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
