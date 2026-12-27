# The state of a running campaign: its log ("record in the campaign log"
# writes here), the heroes and the cards the campaign added to their decks,
# where the group is on the map, and the steps still to do between two
# scenarios. One running campaign per number of players, saved in
# user://Saves/campaigns/<n>p/campaign.json after every change of step.
# gameData.campaign holds it while a campaign is played, null otherwise.
#
# Players are indexed from 0, in seat order: hero id (board) = index + 1.
extends Reference

const CampaignData = preload("res://src/wc/campaign/CampaignData.gd")

signal campaign_value_changed(key, player_index, value)

const FILE_VERSION := 1
const SAVE_FOLDER := "user://Saves/campaigns/"
const SAVE_FILE := "campaign.json"

#where the group is: on the map, doing the steps after a scenario,
#or done with the campaign
const PHASE_MAP := "map"
const PHASE_STEPS := "steps"
const PHASE_WON := "won"
const PHASE_LOST := "lost"

const STATUS_OPEN := "open"
const STATUS_COMPLETED := "completed"
#a scenario that progressed too much (Fear No Evil): it can't be played
const STATUS_FAILED := "failed"

var campaign_id := ""
var expert_campaign := false
var started := ""
var current_node := ""
var phase := PHASE_MAP
#[{"hero_id", "deck_data", "hit_points", "defeated_last", "campaign_cards": [], "values": {}}]
var players := []
#group scoped log values
var group := {}
#node id -> {"status", "attempts"}
var nodes := {}
#steps to do before the next scenario: [{"step": step id, "node": node id}]
var pending_steps := []
#[{"node", "result", "log"}]
var history := []


static func new_campaign(code: String, expert := false, human_player_count := 1):
	var script = load("res://src/wc/campaign/CampaignState.gd")
	var state = script.new()
	state.campaign_id = code
	state.expert_campaign = expert
	state.human_players = human_player_count
	var now = OS.get_datetime()
	state.started = "%04d-%02d-%02dT%02d:%02d:%02d" % [now["year"], now["month"], now["day"], now["hour"], now["minute"], now["second"]]
	state.current_node = CampaignData.get_start_node(code)
	state.phase = PHASE_MAP
	state._init_group()
	for node_id in CampaignData.get_ordered_nodes(code):
		state.nodes[node_id] = {"status": STATUS_OPEN, "attempts": 0}
	#Fear No Evil: scenarios progress before the first choice too
	state.run_progression()
	return state

func get_name() -> String:
	return CampaignData.get_campaign_name(campaign_id)

#"CAMPAIGN: THE RISE OF RED SKULL", "EXPERT CAMPAIGN: ..." for the titles
func get_title() -> String:
	return ("EXPERT CAMPAIGN: " if expert_campaign else "CAMPAIGN: ") + get_name().to_upper()

#the details of the campaign for the save lists (SaveDetails, as a
#SaveManager save_meta): its heroes, the next scenario's villain
func get_save_meta() -> Dictionary:
	var heroes = []
	for player in players:
		heroes.append({"hero_id": player["hero_id"], "owner": int(player.get("owner", 1))})
	var meta = {
		"name": get_title(),
		"heroes": heroes,
		"players": human_players,
		"expert_mode": expert_campaign,
	}
	var scheme_id = CampaignData.get_node_scheme_id(campaign_id, current_node)
	if scheme_id and !is_over():
		#loads the scenarios first (the villain lookup does not)
		var scenario_name = ScenarioDeckData.get_scenario_display_name(scheme_id)
		var villain = ScenarioDeckData.get_first_villain_from_scheme(scheme_id)
		if typeof(villain) == TYPE_DICTIONARY:
			meta["villain"] = {"card_id": str(villain.get("code", "")), "name": CampaignData.get_node_name(campaign_id, current_node)}
		if !scenario_name:
			scenario_name = cfc.get_card_name_by_id(scheme_id)
		meta["scheme"] = {"scheme_id": scheme_id, "name": scenario_name}
	var file = File.new()
	if file.file_exists(path_for(get_save_player_count())):
		meta["created"] = file.get_modified_time(path_for(get_save_player_count()))
	return meta

func _schema() -> Dictionary:
	return CampaignData.get_log_schema(campaign_id)

func _default_value(definition: Dictionary):
	if definition.has("default"):
		return definition["default"]
	match definition.get("type", ""):
		"flag":
			return false
		"counter", "track":
			return 0
		"cards":
			return []
		"choice", "status":
			return ""
	return null

func _init_group():
	var schema = _schema()
	for key in schema:
		var definition = schema[key]
		if definition.get("scope", "group") == "group":
			group[key] = _default_value(definition)

func _init_player_values(player: Dictionary):
	var schema = _schema()
	if !player.has("values"):
		player["values"] = {}
	for key in schema:
		var definition = schema[key]
		if definition.get("scope", "group") == "player" and !player["values"].has(key):
			player["values"][key] = _default_value(definition)

#
# Players
#

func has_players() -> bool:
	return !players.empty()

func get_player_count() -> int:
	return players.size()

#the heroes of the first scenario: they stay for the whole campaign.
#heroes: [{"hero_id", "deck_data", "owner"}], in seat order. owner: the
#player (1 indexed, as in the lobby) playing the hero, the same one for the
#whole campaign
func set_players(heroes: Array):
	players = []
	for hero in heroes:
		var player = {
			"hero_id": str(hero.get("hero_id", "")),
			"owner": int(hero.get("owner", 1)),
			"deck_data": hero.get("deck_data", {}),
			"hit_points": -1,
			"defeated_last": false,
			"campaign_cards": [],
			"values": {},
		}
		_init_player_values(player)
		players.append(player)
		_lock_deck(players.size() - 1)

#a player changed deck between two scenarios (the hero stays)
func set_player_deck(player_index: int, deck_data: Dictionary):
	if player_index < 0 or player_index >= players.size():
		return
	players[player_index]["deck_data"] = deck_data
	_lock_deck(player_index)

#
# Expert campaign: the decks the players started with. The older boxes
# (The Rise of Red Skull to The Mad Titan's Shadow) didn't allow aspect and
# basic cards to change, Sinister Motives made it optional, the later boxes
# dropped it: it's the players' call. TeamSelection only warns when a deck
# changed (CampaignRules.deck_warnings)
#

const LOCKED_FACTIONS := ["aggression", "justice", "leadership", "protection", "pool", "basic"]

func has_deck_lock() -> bool:
	return expert_campaign

#the aspect and basic cards of a deck: {card id: count}
static func locked_cards_of(deck_data) -> Dictionary:
	var result = {}
	if typeof(deck_data) != TYPE_DICTIONARY:
		return result
	var slots = deck_data.get("slots", {})
	if typeof(slots) != TYPE_DICTIONARY:
		return result
	for card_id in slots:
		var card = cfc.get_card_by_id(str(card_id))
		if card and str(card.get("faction_code", "")).to_lower() in LOCKED_FACTIONS:
			result[str(card_id)] = int(slots[card_id])
	return result

#the first deck a player plays sets the lock
func _lock_deck(player_index: int):
	if !has_deck_lock() or players[player_index].has("locked_cards"):
		return
	var deck_data = players[player_index].get("deck_data", {})
	if typeof(deck_data) == TYPE_DICTIONARY and deck_data.get("slots", {}):
		players[player_index]["locked_cards"] = locked_cards_of(deck_data)

#the cards that make deck_data break the lock (in one and not the other, or
#a different count), [] if none or no lock
func deck_lock_differences(player_index: int, deck_data) -> Array:
	if !has_deck_lock() or player_index < 0 or player_index >= players.size():
		return []
	var locked = players[player_index].get("locked_cards", null)
	if typeof(locked) != TYPE_DICTIONARY:
		return []
	var current = locked_cards_of(deck_data)
	var result = []
	for card_id in locked:
		if int(current.get(card_id, 0)) != int(locked[card_id]):
			result.append(card_id)
	for card_id in current:
		if !locked.has(card_id):
			result.append(card_id)
	return result

func get_hero_ids() -> Array:
	var result = []
	for player in players:
		result.append(player["hero_id"])
	return result

#[{"hero_id", "deck_data", "owner"}]: the team to set up for the next
#scenario
func get_team() -> Array:
	var result = []
	for player in players:
		result.append({"hero_id": player["hero_id"], "deck_data": player["deck_data"], "owner": player.get("owner", 1)})
	return result

#the player (1 indexed) playing a hero
func get_owner(player_index: int) -> int:
	if player_index < 0 or player_index >= players.size():
		return 0
	return int(players[player_index].get("owner", 1))

func get_campaign_cards(player_index: int) -> Array:
	if player_index < 0 or player_index >= players.size():
		return []
	return players[player_index]["campaign_cards"].duplicate()

func add_campaign_card(player_index: int, card_id: String):
	if player_index < 0 or player_index >= players.size() or !card_id:
		return
	players[player_index]["campaign_cards"].append(card_id)
	emit_signal("campaign_value_changed", "campaign_cards", player_index, players[player_index]["campaign_cards"])

#removes one copy. Returns false if the player did not have it
func remove_campaign_card(player_index: int, card_id: String) -> bool:
	if player_index < 0 or player_index >= players.size():
		return false
	var cards: Array = players[player_index]["campaign_cards"]
	var index = cards.find(card_id)
	if index < 0:
		return false
	cards.remove(index)
	emit_signal("campaign_value_changed", "campaign_cards", player_index, cards)
	return true

#replaces one copy (a Basic Condition becomes Improved)
func replace_campaign_card(player_index: int, from_id: String, to_id: String) -> bool:
	if player_index < 0 or player_index >= players.size():
		return false
	var cards: Array = players[player_index]["campaign_cards"]
	var index = cards.find(from_id)
	if index < 0:
		return false
	cards[index] = to_id
	emit_signal("campaign_value_changed", "campaign_cards", player_index, cards)
	return true

#all the campaign cards of the group, whoever has them (one copy each in a box)
func get_all_campaign_cards() -> Array:
	var result = []
	for player in players:
		result += player["campaign_cards"]
	return result

#cards the decks lose for one scenario only (The Galaxy's Most Wanted, Escape
#the Museum: the cards in The Collection): the values of the "cards" entries
#of the log whose definition has "removed_in": [node ids]. Each player
#removes one copy of each card listed
func get_removed_cards(node_id: String) -> Array:
	var result = []
	if !node_id:
		return result
	var schema = _schema()
	for key in schema:
		var definition = schema[key]
		if definition.get("type", "") != "cards" or !(node_id in definition.get("removed_in", [])):
			continue
		if definition.get("scope", "group") == "group":
			result += group.get(key, [])
		else:
			for player in players:
				result += player["values"].get(key, [])
	return result

#cards no deck may use any more (allies under Hydra Prison): the values of
#the "cards" log entries marked "banned"
func get_banned_cards() -> Array:
	var result = []
	var schema = _schema()
	for key in schema:
		var definition = schema[key]
		if !definition.get("banned", false) or definition.get("type", "") != "cards":
			continue
		if definition.get("scope", "group") == "group":
			result += group.get(key, [])
		else:
			for player in players:
				result += player["values"].get(key, [])
	return result

#
# Expert campaign: hit points carried from one scenario to the next
#

#the hero's printed hit points
func get_base_hit_points(player_index: int) -> int:
	if player_index < 0 or player_index >= players.size():
		return 0
	var card = cfc.get_card_by_id(players[player_index]["hero_id"])
	return int(card.get("health", 0)) if card else 0

#the hit points the hero starts the next scenario with (-1: all of them)
func get_hit_points(player_index: int) -> int:
	if player_index < 0 or player_index >= players.size():
		return -1
	return int(players[player_index]["hit_points"])

#the end of a won scenario: hit points left, at most the hero's printed
#ones. A defeated hero skips the Victory steps and must heal to play again
func record_hit_points(player_index: int, hit_points: int, defeated: bool):
	if player_index < 0 or player_index >= players.size():
		return
	var player = players[player_index]
	player["defeated_last"] = defeated
	if !defeated:
		player["hit_points"] = int(clamp(hit_points, 0, get_base_hit_points(player_index)))

func is_defeated(player_index: int) -> bool:
	if player_index < 0 or player_index >= players.size():
		return false
	return bool(players[player_index]["defeated_last"])

#a defeated player cannot play the next scenario before healing
func can_play() -> bool:
	for i in players.size():
		if is_defeated(i):
			return false
	return true

func is_hurt(player_index: int) -> bool:
	var hit_points = get_hit_points(player_index)
	return hit_points >= 0 and hit_points < get_base_hit_points(player_index)

#the cards a heal costs (the expert "heal" of the campaign file:
#"cards": a random one is added to the player's deck): those the player does
#not have yet (one copy each per player: their own Expert Campaign set)
func get_heal_cards(player_index: int) -> Array:
	var heal = CampaignData.get_expert(campaign_id).get("heal", {})
	var owned = get_campaign_cards(player_index)
	var result = []
	for card in heal.get("cards", []):
		var card_id = cfc.get_corrected_card_id(str(card))
		if card_id and !(card_id in owned):
			result.append(card_id)
	return result

#heals the hero to full for the next scenarios, at the campaign's price.
#Returns the card added to the player's deck, "" if none
#expert heal paid with acceleration tokens at the next setup (The Mad
#Titan's Shadow: "place 1 acceleration token on the main scheme to heal to
#full"): the tokens owed, per player, until the next scenario is won.
#Read as a log value: {"campaign_value": "heal_acceleration"} (group: all
#players)
const HEAL_ACCELERATION := "heal_acceleration"

func get_heal_acceleration(player_index := -1) -> int:
	if player_index >= 0:
		if player_index >= players.size():
			return 0
		return int(players[player_index].get(HEAL_ACCELERATION, 0))
	var total = 0
	for player in players:
		total += int(player.get(HEAL_ACCELERATION, 0))
	return total

#a scenario won: the acceleration tokens owed were placed
func clear_heal_acceleration():
	for player in players:
		player.erase(HEAL_ACCELERATION)
		player.erase(HEAL_OWED)

#expert heal paid at the next setup, the price set by the scenario
#(Sinister Motives: "each player may deal themself 1 facedown encounter
#card to heal their identity to full", 1 to 3 cards): the heals owed, per
#player, until the next scenario is won. The scenario's "expert_setup" reads
#it ({"campaign_value": "heal_owed"} for each player) and charges the price
const HEAL_OWED := "heal_owed"

func get_heal_owed(player_index := -1) -> int:
	if player_index >= 0:
		if player_index >= players.size():
			return 0
		return int(players[player_index].get(HEAL_OWED, 0))
	var total = 0
	for player in players:
		total += int(player.get(HEAL_OWED, 0))
	return total

#what healing costs a player: {"currency": log key, "price": n} (the
#expert "heal" of the campaign file: The Galaxy's Most Wanted, 1 unit), {}
#when it costs no currency (it may cost a card: get_heal_cards) or is free
#("defeated_free": a defeated player heals for free)
func get_heal_price(player_index: int) -> Dictionary:
	var heal = CampaignData.get_expert(campaign_id).get("heal", {})
	if !heal.has("currency"):
		return {}
	if heal.get("defeated_free", false) and is_defeated(player_index):
		return {}
	return {"currency": str(heal["currency"]), "price": int(heal.get("price", 1))}

#the player can pay for healing ("once": one heal per scenario, Fear No
#Evil)
func can_heal(player_index: int) -> bool:
	var heal = CampaignData.get_expert(campaign_id).get("heal", {})
	if heal.get("once", false) and get_heal_owed(player_index) > 0:
		return false
	var price = get_heal_price(player_index)
	if !price:
		return true
	return get_int_value(price["currency"], player_index) >= price["price"]

func heal_player(player_index: int) -> String:
	if player_index < 0 or player_index >= players.size():
		return ""
	if !can_heal(player_index):
		return ""
	var price = get_heal_price(player_index)
	if price:
		apply({"op": "remove", "key": price["currency"], "value": price["price"], "player": player_index})
	var acceleration = int(CampaignData.get_expert(campaign_id).get("heal", {}).get("acceleration", 0))
	if acceleration:
		players[player_index][HEAL_ACCELERATION] = get_heal_acceleration(player_index) + acceleration
	var owed = int(CampaignData.get_expert(campaign_id).get("heal", {}).get("owed", 0))
	if owed:
		players[player_index][HEAL_OWED] = get_heal_owed(player_index) + owed
	var choices = get_heal_cards(player_index)
	var card_id = ""
	if choices:
		card_id = choices[randi() % choices.size()]
		add_campaign_card(player_index, card_id)
	#"recover": heals as much as the hero's REC (Fear No Evil: "deal
	#yourself a facedown encounter card to heal damage equal to your REC"),
	#from 0 for a defeated hero
	if CampaignData.get_expert(campaign_id).get("heal", {}).get("recover", false):
		var base = get_base_hit_points(player_index)
		var left = 0 if is_defeated(player_index) else get_hit_points(player_index)
		if left < 0:
			left = base
		var hero = cfc.get_card_by_id(players[player_index]["hero_id"])
		var recover = int(hero.get("recover", 0)) if hero else 0
		players[player_index]["hit_points"] = -1 if left + recover >= base else left + recover
	else:
		players[player_index]["hit_points"] = -1
	players[player_index]["defeated_last"] = false
	return card_id

#
# The log
#

#player_index < 0: a group value. A player value without player: the first
#player's (the log has no "current player" outside a game)
func get_value(key: String, player_index := -1):
	var definition = _schema().get(key, {})
	if key == "campaign_cards":
		#warning-ignore:narrowing_conversion
		return get_campaign_cards(max(player_index, 0))
	if key == "hit_points":
		if player_index < 0 or player_index >= players.size():
			return -1
		return players[player_index]["hit_points"]
	if key == HEAL_ACCELERATION:
		return get_heal_acceleration(player_index)
	if key == HEAL_OWED:
		return get_heal_owed(player_index)
	#the map's nodes (Fear No Evil): "progress:<node>" its marks,
	#"completed"/"failed": how many nodes are
	if key.begins_with("progress:"):
		return get_node_progress(key.substr(9))
	if key in [STATUS_COMPLETED, STATUS_FAILED]:
		return count_nodes(key)
	if definition.get("scope", "group") == "player":
		if !players:
			return _default_value(definition)
		var index = clamp(player_index, 0, players.size() - 1)
		return players[index]["values"].get(key, _default_value(definition))
	return group.get(key, _default_value(definition))

#a value as a number: counters, flags (1/0), the size of a card list
func get_int_value(key: String, player_index := -1) -> int:
	var value = get_value(key, player_index)
	match typeof(value):
		TYPE_BOOL:
			return 1 if value else 0
		TYPE_INT, TYPE_REAL:
			return int(value)
		TYPE_ARRAY:
			return value.size()
		TYPE_STRING:
			return 1 if value else 0
	return 0

func _set_raw(key: String, value, player_index: int):
	if key == "hit_points":
		if player_index >= 0 and player_index < players.size():
			players[player_index]["hit_points"] = int(value)
		return
	var definition = _schema().get(key, {})
	#a track: from 0 to its last node ("max"), marked from the top
	if definition.get("type", "") == "track":
		value = int(value)
		value = int(max(0, value))
		if definition.has("max"):
			value = int(min(value, int(definition["max"])))
	if definition.get("scope", "group") == "player":
		if player_index < 0 or player_index >= players.size():
			return
		players[player_index]["values"][key] = value
	else:
		group[key] = value
	emit_signal("campaign_value_changed", key, player_index, value)

#one change of the log: {"op": "set"|"add"|"remove"|"increment", "key",
#"value", "player": index (player values)}. "add" appends to a card list
#(several cards with an array value) or adds to a number, "remove" takes one
#copy out of a list or subtracts, "increment" adds 1 (or value).
#Returns false if the change could not be applied (unknown key, wrong type)
func apply(change: Dictionary) -> bool:
	var key = str(change.get("key", ""))
	if !key:
		return false
	if key == "campaign_cards":
		return _apply_campaign_cards(change)
	var schema = _schema()
	if !schema.has(key) and key != "hit_points":
		cfc.LOG("campaign: unknown log key " + key + " for " + campaign_id)
		return false
	var player_index = int(change.get("player", -1))
	var op = str(change.get("op", "set"))
	var value = change.get("value", null)
	var current = get_value(key, player_index)
	match op:
		"set":
			_set_raw(key, value, player_index)
		"add":
			if typeof(current) == TYPE_ARRAY:
				var new_list = current.duplicate()
				if typeof(value) == TYPE_ARRAY:
					new_list += value
				elif value != null:
					new_list.append(value)
				_set_raw(key, new_list, player_index)
			else:
				_set_raw(key, int(current) + int(value), player_index)
		"remove":
			if typeof(current) == TYPE_ARRAY:
				var new_list = current.duplicate()
				var values = value if typeof(value) == TYPE_ARRAY else [value]
				for one in values:
					var index = new_list.find(one)
					if index >= 0:
						new_list.remove(index)
				_set_raw(key, new_list, player_index)
			else:
				_set_raw(key, int(current) - int(value), player_index)
		"increment":
			var amount = 1 if value == null else int(value)
			_set_raw(key, int(current) + amount, player_index)
		_:
			return false
	return true

func _apply_campaign_cards(change: Dictionary) -> bool:
	var player_index = int(change.get("player", -1))
	var value = change.get("value", null)
	var values = value if typeof(value) == TYPE_ARRAY else [value]
	match str(change.get("op", "add")):
		"add":
			for card_id in values:
				add_campaign_card(player_index, str(card_id))
		"remove":
			for card_id in values:
				remove_campaign_card(player_index, str(card_id))
		_:
			return false
	return true

#
# The map
#

func get_node_status(node_id: String) -> String:
	return str(nodes.get(node_id, {}).get("status", STATUS_OPEN))

func get_node_attempts(node_id: String) -> int:
	return int(nodes.get(node_id, {}).get("attempts", 0))

#a node completed or failed
func is_node_resolved(node_id: String) -> bool:
	return get_node_status(node_id) in [STATUS_COMPLETED, STATUS_FAILED]

func count_nodes(status: String) -> int:
	var result = 0
	for node_id in nodes:
		if get_node_status(node_id) == status:
			result += 1
	return result

func _set_node_value(node_id: String, key: String, value):
	if !nodes.has(node_id):
		nodes[node_id] = {"status": STATUS_OPEN, "attempts": 0}
	nodes[node_id][key] = value

#
# Fear No Evil: scenarios progress (marks in the log, failed after
# "fail_at"), the group chooses the next one, each gets its own villain
#

func get_node_progress(node_id: String) -> int:
	return int(nodes.get(node_id, {}).get("progress", 0))

func get_fail_at() -> int:
	return int(CampaignData.get_progression(campaign_id).get("fail_at", 3))

#marks a node's progress, failed once it reaches "fail_at"
func progress_node(node_id: String, amount := 1):
	if !node_id or is_node_resolved(node_id):
		return
	var progress = get_node_progress(node_id) + amount
	_set_node_value(node_id, "progress", progress)
	if progress >= get_fail_at():
		_set_node_value(node_id, "status", STATUS_FAILED)

func fail_node(node_id: String):
	_set_node_value(node_id, "status", STATUS_FAILED)

#the scenarios not resolved yet, but the final one
func get_open_nodes() -> Array:
	var result = []
	for node_id in CampaignData.get_ordered_nodes(campaign_id):
		if !is_node_resolved(node_id) and !CampaignData.is_final_node(campaign_id, node_id):
			result.append(node_id)
	return result

#before each choice of scenario: "draw" open scenarios at random progress
#(the only one left progresses "draw" times)
func run_progression():
	var progression = CampaignData.get_progression(campaign_id)
	if !progression or is_over():
		return
	var open = get_open_nodes()
	var draw = int(progression.get("draw", 2))
	randomize()
	if open.size() == 1:
		progress_node(open[0], draw)
	else:
		for _i in min(draw, open.size()):
			progress_node(open.pop_at(randi() % open.size()))
	pick_current_node()

#can the group choose this scenario as the next one ("free" layout)
func can_choose_node(node_id: String) -> bool:
	if !CampaignData.is_free_layout(campaign_id) or phase != PHASE_MAP:
		return false
	if !nodes.has(node_id) or is_node_resolved(node_id):
		return false
	if CampaignData.is_final_node(campaign_id, node_id):
		return get_open_nodes().empty()
	return true

func choose_node(node_id: String) -> bool:
	if !can_choose_node(node_id):
		return false
	current_node = node_id
	return true

#"free" layout: the current scenario is still one that can be chosen (the
#one lost is kept, to be played again), else the first that can
func pick_current_node():
	if !CampaignData.is_free_layout(campaign_id) or is_over():
		return
	if current_node and !is_node_resolved(current_node) and (current_node in get_open_nodes() or get_open_nodes().empty()):
		return
	var open = get_open_nodes()
	if open:
		current_node = open[0]
		return
	for node_id in CampaignData.get_ordered_nodes(campaign_id):
		if CampaignData.is_final_node(campaign_id, node_id) and !is_node_resolved(node_id):
			current_node = node_id
			return

func get_node_villain(node_id: String) -> String:
	return str(nodes.get(node_id, {}).get("villain", ""))

func set_node_villain(node_id: String, villain_key: String):
	_set_node_value(node_id, "villain", villain_key)

#the villains the other scenarios got
func get_used_villains(except_node := "") -> Array:
	var result = []
	for node_id in nodes:
		if node_id != except_node and get_node_villain(node_id):
			result.append(get_node_villain(node_id))
	return result

func is_over() -> bool:
	return phase in [PHASE_WON, PHASE_LOST]

#a game of the current node ended. log_file: its game log, for the stats
func record_result(node_id: String, result: String, log_file := ""):
	if !nodes.has(node_id):
		nodes[node_id] = {"status": STATUS_OPEN, "attempts": 0}
	nodes[node_id]["attempts"] = get_node_attempts(node_id) + 1
	history.append({"node": node_id, "result": result, "log": log_file})
	if result != "victory":
		return
	nodes[node_id]["status"] = STATUS_COMPLETED
	if CampaignData.is_final_node(campaign_id, node_id):
		phase = PHASE_WON
		return
	var next_node = CampaignData.get_next_node(campaign_id, node_id)
	if next_node:
		current_node = next_node
	pick_current_node()

#a lost final scenario of an expert campaign
func lose_campaign():
	phase = PHASE_LOST

#offers: the cards each player is dealt for the step ({player index (as a
#string): [card ids]}, a "random" step), drawn once when the step is queued
#so that everyone sees the same cards (the host's campaign is shared)
func queue_step(step_id: String, node_id := "", offers := {}):
	var step = {"step": step_id, "node": node_id if node_id else current_node}
	if offers:
		step["offers"] = offers
	pending_steps.append(step)
	if !is_over():
		phase = PHASE_STEPS

func get_current_step() -> Dictionary:
	return pending_steps[0] if pending_steps else {}

func finish_current_step():
	if pending_steps:
		pending_steps.pop_front()
	if !pending_steps and phase == PHASE_STEPS:
		phase = PHASE_MAP

#
# Files
#

func to_dict() -> Dictionary:
	return {
		"version": FILE_VERSION,
		"campaign_id": campaign_id,
		"expert_campaign": expert_campaign,
		"started": started,
		"current_node": current_node,
		"phase": phase,
		"players": players,
		"group": group,
		"nodes": nodes,
		"pending_steps": pending_steps,
		"history": history,
		"human_players": human_players,
	}

static func from_dict(data: Dictionary):
	if typeof(data) != TYPE_DICTIONARY or !data.get("campaign_id"):
		return null
	var script = load("res://src/wc/campaign/CampaignState.gd")
	var state = script.new()
	state.campaign_id = str(data["campaign_id"])
	state.expert_campaign = bool(data.get("expert_campaign", false))
	state.started = str(data.get("started", ""))
	state.current_node = str(data.get("current_node", ""))
	state.phase = str(data.get("phase", PHASE_MAP))
	state.human_players = int(data.get("human_players", 1))
	state._init_group()
	var saved_group = data.get("group", {})
	if typeof(saved_group) == TYPE_DICTIONARY:
		for key in saved_group:
			state.group[key] = _from_json_value(saved_group[key])
	for player in data.get("players", []):
		if typeof(player) != TYPE_DICTIONARY:
			continue
		var values = {}
		for key in player.get("values", {}):
			values[key] = _from_json_value(player["values"][key])
		var cards = []
		for card_id in player.get("campaign_cards", []):
			cards.append(str(card_id))
		var restored = {
			"hero_id": str(player.get("hero_id", "")),
			"owner": int(player.get("owner", 1)),
			"deck_data": player.get("deck_data", {}),
			"hit_points": int(player.get("hit_points", -1)),
			"defeated_last": bool(player.get("defeated_last", false)),
			"campaign_cards": cards,
			"values": values,
		}
		#expert deck lock (aspect and basic cards at the start)
		var locked = player.get("locked_cards", null)
		if typeof(locked) == TYPE_DICTIONARY:
			var locked_cards = {}
			for card_id in locked:
				locked_cards[str(card_id)] = int(locked[card_id])
			restored["locked_cards"] = locked_cards
		for heal_key in [HEAL_ACCELERATION, HEAL_OWED]:
			if player.has(heal_key):
				restored[heal_key] = int(player[heal_key])
		state._init_player_values(restored)
		state.players.append(restored)
	var saved_nodes = data.get("nodes", {})
	if typeof(saved_nodes) == TYPE_DICTIONARY:
		for node_id in saved_nodes:
			var node = saved_nodes[node_id]
			state.nodes[node_id] = {
				"status": str(node.get("status", STATUS_OPEN)),
				"attempts": int(node.get("attempts", 0)),
			}
			if node.has("progress"):
				state.nodes[node_id]["progress"] = int(node["progress"])
			if node.get("villain", ""):
				state.nodes[node_id]["villain"] = str(node["villain"])
	for node_id in CampaignData.get_ordered_nodes(state.campaign_id):
		if !state.nodes.has(node_id):
			state.nodes[node_id] = {"status": STATUS_OPEN, "attempts": 0}
	for step in data.get("pending_steps", []):
		if typeof(step) == TYPE_DICTIONARY:
			var restored = {"step": str(step.get("step", "")), "node": str(step.get("node", ""))}
			var offers = step.get("offers", {})
			if typeof(offers) == TYPE_DICTIONARY and offers:
				restored["offers"] = {}
				for player_key in offers:
					restored["offers"][str(int(player_key))] = []
					for card_id in offers[player_key]:
						restored["offers"][str(int(player_key))].append(str(card_id))
			state.pending_steps.append(restored)
	for line in data.get("history", []):
		if typeof(line) == TYPE_DICTIONARY:
			state.history.append(line)
	return state

#JSON has no integers: whole numbers come back as integers
static func _from_json_value(value):
	match typeof(value):
		TYPE_REAL:
			if value == floor(value):
				return int(value)
		TYPE_ARRAY:
			var result = []
			for one in value:
				result.append(_from_json_value(one))
			return result
	return value

static func folder_for(player_count: int) -> String:
	return SAVE_FOLDER + str(player_count) + "p/"

static func path_for(player_count: int) -> String:
	return folder_for(player_count) + SAVE_FILE

static func exists_for(player_count: int) -> bool:
	return File.new().file_exists(path_for(player_count))

static func load_for(player_count: int):
	var path = path_for(player_count)
	var file = File.new()
	if !file.file_exists(path):
		return null
	if file.open(path, File.READ) != OK:
		return null
	var content = parse_json(file.get_as_text())
	file.close()
	if typeof(content) != TYPE_DICTIONARY:
		return null
	return from_dict(content)

#a picture of the campaign screen, for the save lists (between two scenarios)
static func thumbnail_path_for(player_count: int) -> String:
	return folder_for(player_count) + "campaign.png"

static func delete_for(player_count: int):
	var dir = Directory.new()
	for path in [path_for(player_count), thumbnail_path_for(player_count)]:
		if dir.file_exists(path):
			dir.remove(path)

#the number of human players (network players): its save folder, <n>p.
#One player can play several heroes
var human_players := 1

func get_save_player_count() -> int:
	return int(clamp(human_players, 1, 4))

#never written: a test's campaign (CampaignTests), a multiplayer client's
#copy of the host's campaign (GameData.receive_campaign)
var in_memory := false

func save() -> bool:
	if in_memory:
		return true
	var count = get_save_player_count()
	var dir = Directory.new()
	var folder = folder_for(count)
	if !dir.dir_exists(folder):
		dir.make_dir_recursive(folder)
	var file = File.new()
	if file.open(path_for(count), File.WRITE) != OK:
		return false
	file.store_string(JSON.print(to_dict(), "\t"))
	file.close()
	return true
