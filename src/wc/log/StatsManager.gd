# warning-ignore-all:RETURN_VALUE_DISCARDED

#The local stats (design doc: "Game log, stats and replay", Local stats).
#
#user://stats.json keeps one record per finished game, the decks seen, and
#the logs already read. The stats per deck, hero, villain and scenario are
#worked out from the game records (get_stats), never stored.
#
#A game is recorded when it ends (GameLog.end_game -> record_game). At
#startup, the logs of user://logs/ not read yet (a crash between the end of a
#game and its record) are read in the background, one per frame. A log that
#cannot be recorded (from an earlier version, a game not finished, or
#unreadable) is stale: user://logs/ only keeps finished games, and an
#unfinished game's log belongs to its save. It is deleted.
#
#  {
#    "version": 1,
#    "processed_logs": ["game_20261209_201500.json"],
#    "games": {"<meta.started>": {log, scheme_id, villain_key, villain_id,
#        expert_mode, result, cause, rounds, villain_damage_taken,
#        villain_damage_dealt, decks: [{signature, hero_code, local,
#        damage_dealt, threat_removed}]}},
#    "decks": {"<signature>": {hero_code, name, deck_id, games: [<game id>]}}
#  }
extends Node

const STATS_FILE := "user://stats.json"
#2: the logs read by version 1 are read again once, so that the stale ones
#among them are deleted
const FILE_VERSION := 2
const LOG_FOLDER := "user://logs/"
#logs older than this have no scenario or decks in their meta
const MIN_LOG_VERSION := 2

var data := {}
#log file names still to read
var _queue := []
var _dirty := false
#get_stats(): {local_only: stats}, emptied when a game is recorded
var _computed := {}
#false in test workers: the player's stats are left alone
var enabled := true

func _init():
	data = empty_data()

func _ready():
	pause_mode = Node.PAUSE_MODE_PROCESS
	set_process(false)
	if cfc.is_test_worker():
		enabled = false
		return
	load_stats()
	_queue_logs()

static func empty_data() -> Dictionary:
	return {"version": FILE_VERSION, "processed_logs": [], "games": {}, "decks": {}}

#
# File
#

func load_stats() -> void:
	data = empty_data()
	_computed = {}
	var file = File.new()
	if !file.file_exists(STATS_FILE) or file.open(STATS_FILE, File.READ) != OK:
		return
	var parsed = JSON.parse(file.get_as_text())
	file.close()
	if parsed.error != OK or typeof(parsed.result) != TYPE_DICTIONARY:
		cfc.LOG("stats: " + STATS_FILE + " cannot be read, the stats start anew")
		return
	var loaded = WCUtils.replace_real_to_int(parsed.result)
	for key in ["processed_logs", "games", "decks"]:
		if typeof(loaded.get(key)) == typeof(data[key]):
			data[key] = loaded[key]
	#version 1 marked the stale logs as read: only the logs of recorded games
	#stay read, the others are read again (and deleted)
	if int(loaded.get("version", 1)) < 2:
		var recorded = []
		for game_id in data["games"]:
			var log_name = str(data["games"][game_id].get("log", ""))
			if log_name and data["processed_logs"].has(log_name):
				recorded.append(log_name)
		data["processed_logs"] = recorded
		_dirty = true

func save_stats() -> void:
	if !enabled:
		return
	var file = File.new()
	if file.open(STATS_FILE, File.WRITE) != OK:
		return
	file.store_string(JSON.print(data, "\t"))
	file.close()
	_dirty = false

#
# Recording
#

#a finished game (GameLog.end_game): its log meta, and the name of its file
#in user://logs/
func record_game(meta: Dictionary, log_name: String) -> void:
	if !enabled:
		return
	if add_game(data, meta, log_name):
		_computed = {}
	_mark_processed(log_name)
	save_stats()

func _mark_processed(log_name: String) -> void:
	if log_name and !data["processed_logs"].has(log_name):
		data["processed_logs"].append(log_name)
	_dirty = true

#adds a game to the stats data from its log meta, replacing the record of
#the same game (meta.started) made from an earlier file: a game continued
#from a save and finished again. false if the meta cannot be recorded (an
#older log, a game not finished) or a later file already recorded it
static func add_game(stats: Dictionary, meta: Dictionary, log_name: String) -> bool:
	var record = game_record(meta, log_name)
	if !record:
		return false
	var game_id = str(meta.get("started", ""))
	var games: Dictionary = stats["games"]
	var existing = games.get(game_id, {})
	#"game_<started>.json" < "game_<started>_<date>.json": names sort by date
	if existing and str(existing.get("log", "")) > log_name:
		return false
	if existing:
		_unlink_game(stats, game_id)
	games[game_id] = record
	var decks: Dictionary = stats["decks"]
	for deck_meta in meta.get("decks", []):
		var signature = str(deck_meta.get("signature", ""))
		if !signature:
			continue
		var deck = decks.get(signature, {"games": []})
		deck["hero_code"] = str(deck_meta.get("hero_code", ""))
		deck["name"] = str(deck_meta.get("name", ""))
		deck["deck_id"] = deck_meta.get("deck_id", 0)
		if !deck["games"].has(game_id):
			deck["games"].append(game_id)
		decks[signature] = deck
	return true

static func _unlink_game(stats: Dictionary, game_id: String) -> void:
	var decks: Dictionary = stats["decks"]
	for signature in decks.keys():
		decks[signature]["games"].erase(game_id)
		if decks[signature]["games"].empty():
			decks.erase(signature)

#a game's record from its log meta, {} if it cannot be recorded
static func game_record(meta: Dictionary, log_name: String) -> Dictionary:
	if int(meta.get("version", 0)) < MIN_LOG_VERSION:
		return {}
	var result = str(meta.get("result", ""))
	if !result or !meta.get("started", "") or typeof(meta.get("decks")) != TYPE_ARRAY:
		return {}
	var summary = meta.get("summary", {})
	if typeof(summary) != TYPE_DICTIONARY:
		summary = {}
	var counters = {}
	for hero in summary.get("heroes", []):
		counters[int(hero.get("hero_id", 0))] = hero
	var decks = []
	for deck_meta in meta["decks"]:
		if typeof(deck_meta) != TYPE_DICTIONARY:
			continue
		var hero = counters.get(int(deck_meta.get("hero_id", 0)), {})
		decks.append({
			"signature": str(deck_meta.get("signature", "")),
			"hero_code": str(deck_meta.get("hero_code", "")),
			"local": bool(deck_meta.get("local", false)),
			"damage_dealt": int(hero.get("damage_dealt", 0)),
			"threat_removed": int(hero.get("threat_removed", 0)),
		})
	return {
		"log": log_name,
		"scheme_id": str(meta.get("scheme_id", "")),
		"villain_key": str(meta.get("villain_key", "")),
		"villain_id": str(meta.get("villain_id", "")),
		"expert_mode": bool(meta.get("expert_mode", false)),
		"result": result,
		"cause": str(meta.get("cause", "")),
		"rounds": int(meta.get("rounds", 0)),
		"villain_damage_taken": int(summary.get("villain_damage_taken", 0)),
		"villain_damage_dealt": int(summary.get("villain_damage_dealt", 0)),
		"decks": decks,
	}

#
# Catching up with the logs, in the background
#

func _queue_logs() -> void:
	_queue = []
	var processed = {}
	for name in data["processed_logs"]:
		processed[name] = true
	for name in _log_files():
		if !processed.has(name):
			_queue.append(name)
	_queue.sort()
	set_process(true)

#the game logs in user://logs/
static func _log_files() -> Array:
	var result = []
	var dir = Directory.new()
	if dir.open(LOG_FOLDER) != OK:
		return result
	dir.list_dir_begin(true, true)
	var file_name = dir.get_next()
	while file_name != "":
		if !dir.current_is_dir() and file_name.begins_with("game_") and file_name.ends_with(".json"):
			result.append(file_name)
		file_name = dir.get_next()
	dir.list_dir_end()
	return result

func _process(_delta):
	if _queue:
		_read_log(_queue.pop_front())
		return
	#done: forget the logs that are gone (the log folder keeps 20)
	var files = {}
	for name in _log_files():
		files[name] = true
	var kept = []
	for name in data["processed_logs"]:
		if files.has(name):
			kept.append(name)
	if kept.size() != data["processed_logs"].size():
		data["processed_logs"] = kept
		_dirty = true
	if _dirty:
		save_stats()
	set_process(false)

#a log not read yet: a finished game of version 2 or more is recorded (or
#kept as it is, when a later file of the same game is), and marked as read.
#Any other log is stale (an earlier version, a game not finished, unreadable):
#deleted
func _read_log(log_name: String) -> void:
	var file = File.new()
	var path = LOG_FOLDER + log_name
	var meta = {}
	if file.open(path, File.READ) == OK:
		var parsed = JSON.parse(file.get_as_text())
		file.close()
		if parsed.error == OK and typeof(parsed.result) == TYPE_DICTIONARY \
				and typeof(parsed.result.get("meta")) == TYPE_DICTIONARY:
			meta = WCUtils.replace_real_to_int(parsed.result["meta"])
	if !game_record(meta, log_name):
		_delete_log(log_name)
		return
	if add_game(data, meta, log_name):
		_computed = {}
	_mark_processed(log_name)

func _delete_log(log_name: String) -> void:
	var dir = Directory.new()
	if dir.file_exists(LOG_FOLDER + log_name):
		dir.remove(LOG_FOLDER + log_name)
		cfc.LOG("stats: stale game log deleted: " + log_name)
	if data["processed_logs"].has(log_name):
		data["processed_logs"].erase(log_name)
		_dirty = true

#
# Previous game
#

#true if this player's previous finished game (the last game recorded, by
#start date) was not a victory: lost, or ended any other way. false when
#no game was recorded (or in test workers, which keep no stats)
func previous_game_lost() -> bool:
	var last_id = ""
	for game_id in data["games"]:
		if str(game_id) > last_id:
			last_id = str(game_id)
	if !last_id:
		return false
	return str(data["games"][last_id].get("result", "")) != "victory"

#
# Stats
#

#local_only: only the decks played on this client ("my decks"); a villain's
#or scenario's games are then the games with one of them
func get_stats(local_only := false) -> Dictionary:
	if !_computed.has(local_only):
		_computed[local_only] = compute(data, local_only)
	return _computed[local_only]

#the stats worked out from the game records:
#  {"decks": {<signature>: stats}, "heroes": {<hero_code>: stats},
#   "villains": {<villain_id>: stats}, "scenarios": {<scheme_id>: stats}}
#a deck's or hero's stats: games, victories, defeats, ratio, expert_games,
#  expert_victories, expert_defeats, expert_ratio, damage_dealt,
#  threat_removed, easy_prey, nemesis (villains), best_wingman (a hero)
#a villain's or scenario's: the same counts (the heroes' victories),
#  damage_taken, damage_dealt, easy_prey (the hero who lost most against
#  it), nemesis (the hero who beat it most)
#easy_prey, nemesis, best_wingman: {id, games, victories, ratio} (the
#heroes' victory ratio), {} when there is none
static func compute(stats: Dictionary, local_only := false) -> Dictionary:
	var decks = {}
	var heroes = {}
	var villains = {}
	var scenarios = {}
	for game_id in stats.get("games", {}):
		var game = stats["games"][game_id]
		var game_decks = []
		for deck in game.get("decks", []):
			if !local_only or deck.get("local", false):
				game_decks.append(deck)
		if !game_decks:
			continue
		var victory = game.get("result", "") == "victory"
		var expert = game.get("expert_mode", false)
		for deck in game_decks:
			for counters in [_counters(decks, deck["signature"]), _counters(heroes, deck["hero_code"])]:
				_count_game(counters, victory, expert)
				counters["damage_dealt"] += int(deck.get("damage_dealt", 0))
				counters["threat_removed"] += int(deck.get("threat_removed", 0))
				_tally(counters["_villains"], game.get("villain_id", ""), victory)
				for other in game.get("decks", []):
					if other["hero_code"] != deck["hero_code"]:
						_tally(counters["_wingmen"], other["hero_code"], victory)
		for counters in [_counters(villains, game.get("villain_id", "")), _counters(scenarios, game.get("scheme_id", ""))]:
			_count_game(counters, victory, expert)
			counters["damage_taken"] += int(game.get("villain_damage_taken", 0))
			counters["damage_dealt"] += int(game.get("villain_damage_dealt", 0))
			for deck in game_decks:
				_tally(counters["_heroes"], deck["hero_code"], victory)
	for group in [decks, heroes]:
		for key in group:
			var counters = group[key]
			_finish(counters)
			counters["easy_prey"] = _most(counters["_villains"], "victories", true)
			counters["nemesis"] = _most(counters["_villains"], "defeats", false)
			counters["best_wingman"] = _most(counters["_wingmen"], "victories", true)
			_clean(counters)
			counters.erase("damage_taken")
	for group in [villains, scenarios]:
		for key in group:
			var counters = group[key]
			_finish(counters)
			counters["easy_prey"] = _most(counters["_heroes"], "defeats", false)
			counters["nemesis"] = _most(counters["_heroes"], "victories", true)
			_clean(counters)
			counters.erase("threat_removed")
	return {"decks": decks, "heroes": heroes, "villains": villains, "scenarios": scenarios}

static func _counters(group: Dictionary, key) -> Dictionary:
	key = str(key)
	if !group.has(key):
		group[key] = {
			"games": 0, "victories": 0, "defeats": 0,
			"expert_games": 0, "expert_victories": 0, "expert_defeats": 0,
			"damage_dealt": 0, "threat_removed": 0, "damage_taken": 0,
			"_villains": {}, "_wingmen": {}, "_heroes": {},
		}
	return group[key]

static func _count_game(counters: Dictionary, victory: bool, expert: bool) -> void:
	counters["games"] += 1
	counters["victories" if victory else "defeats"] += 1
	if expert:
		counters["expert_games"] += 1
		counters["expert_victories" if victory else "expert_defeats"] += 1

#games and victories against or with one id
static func _tally(tally: Dictionary, key, victory: bool) -> void:
	key = str(key)
	if !key:
		return
	var counts = tally.get(key, {"games": 0, "victories": 0})
	counts["games"] += 1
	if victory:
		counts["victories"] += 1
	tally[key] = counts

static func _finish(counters: Dictionary) -> void:
	counters["ratio"] = _ratio(counters["victories"], counters["games"])
	counters["expert_ratio"] = _ratio(counters["expert_victories"], counters["expert_games"])

static func _clean(counters: Dictionary) -> void:
	for key in ["_villains", "_wingmen", "_heroes"]:
		counters.erase(key)

static func _ratio(victories: int, games: int) -> float:
	return float(victories) / games if games > 0 else 0.0

#the id with the most victories (or defeats). Ties: the more telling victory
#ratio (high_ratio: the higher one, else the lower one), then more games.
#{} when no id has any
static func _most(tally: Dictionary, count: String, high_ratio: bool) -> Dictionary:
	var best = {}
	var best_count = 0
	for key in tally:
		var games = int(tally[key]["games"])
		var victories = int(tally[key]["victories"])
		var value = victories if count == "victories" else games - victories
		if value <= 0:
			continue
		var candidate = {"id": key, "games": games, "victories": victories, "ratio": _ratio(victories, games)}
		if !best or value > best_count or (value == best_count and _better_tie(candidate, best, high_ratio)):
			best = candidate
			best_count = value
	return best

static func _better_tie(candidate: Dictionary, best: Dictionary, high_ratio: bool) -> bool:
	if candidate["ratio"] != best["ratio"]:
		return candidate["ratio"] > best["ratio"] if high_ratio else candidate["ratio"] < best["ratio"]
	if candidate["games"] != best["games"]:
		return candidate["games"] > best["games"]
	#the same: by id, so the result does not depend on the order of the records
	return str(candidate["id"]) < str(best["id"])
