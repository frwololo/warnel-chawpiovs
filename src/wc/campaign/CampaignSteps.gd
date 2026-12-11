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

static func _campaign_log(state, task: Dictionary):
	var key = str(task.get("key", ""))
	var op = str(task.get("op", "set"))
	var collect_def = task.get("collect", {})
	if !collect_def:
		state.apply({"op": op, "key": key, "value": task.get("value", null), "player": int(task.get("player", -1))})
		return
	var collected = collect(collect_def)
	if collect_def.get("per_player", false):
		for player_index in collected:
			if _skips_victory(state, player_index):
				continue
			state.apply({"op": op, "key": key, "value": collected[player_index], "player": player_index})
	else:
		state.apply({"op": op, "key": key, "value": collected})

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

#conditions of "if" tasks, read when the game ends:
#  {"card_in_play": card name or id}: a card of that name on the board
#  {"campaign_value": key, "comparison": "eq"|"ne"|"gt"|"ge"|"lt"|"le", "value"}
#  {"expert_campaign": true|false}
#  {"not": condition}
static func check_condition(state, condition) -> bool:
	if typeof(condition) != TYPE_DICTIONARY or !condition:
		return true
	if condition.has("not"):
		return !check_condition(state, condition["not"])
	if condition.has("expert_campaign"):
		if bool(condition["expert_campaign"]) != bool(state.expert_campaign):
			return false
	if condition.has("card_in_play"):
		if !_find_card_in_play(str(condition["card_in_play"])):
			return false
	if condition.has("campaign_value"):
		var value = state.get_int_value(str(condition["campaign_value"]), int(condition.get("player", -1)))
		if !compare(value, str(condition.get("comparison", "ge")), int(condition.get("value", 1))):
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
#      "exclude_containers": [pile names], "hosted_by": card name}:
#      the ids of the matching cards (hosted cards only with "hosted_by",
#      per player: the cards each player controls)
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
			return _collect_cards(definition, per_player, team_size)

static func _collect_cards(definition: Dictionary, per_player: bool, team_size: int):
	var board = _board()
	var result = {}
	for i in team_size:
		result[i] = []
	var group_result = []
	if !board:
		return result if per_player else group_result
	var excluded = definition.get("exclude_containers", [])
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
		if _container_name(card) in excluded:
			continue
		if !_matches_filters(card, definition):
			continue
		if per_player:
			var hero_id = card.get_controller_hero_id()
			if hero_id < 1 or hero_id > team_size:
				continue
			result[hero_id - 1].append(card.canonical_id)
		else:
			group_result.append(card.canonical_id)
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
