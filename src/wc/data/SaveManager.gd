# warning-ignore-all:RETURN_VALUE_DISCARDED

#Every save file path. Nothing else builds one.
#
#Manual saves live at the root of the saves folder, with one base name:
#<base>.json (the game data and a "save_meta" block), <base>.png (a
#screenshot) and <base>.log.json (the game log up to the save: GameLog). Their display name is in save_meta, so two saves can have the
#same name; the base name is "<slug>_<date>", unique.
#
#The "current game" of each number of players (1 to 4) lives in
#current/<n>p/: the round checkpoints (round_<r>.json, used by undo, desync
#recovery and "continue"), current.png, and log.json: the game log, shared
#by the checkpoints (each knows its length, save_meta.log_seq). A new game
#with n players empties it, the game over screen too; leaving a game keeps it.
#
#A game loaded to go on (get_current_game, read_save) comes with its log
#under LOG_KEY; GameData.remote_load_gamedata gives it to the GameLog.
#
#A campaign game has its own current game (campaign := true), beside its
#campaign (CampaignState): a single scenario game and a campaign game can
#both be continued.
#
#  Saves/
#    library_20261103-124312.json   .png   .log.json
#    current/1p/round_0.json ... round_<r>.json   current.png   restart.json   log.json
#    current/2p/ ...
#    campaigns/1p/campaign.json   game/round_0.json ... (as current/1p/)
extends Reference

const SAVE_FOLDER := "user://Saves/"
const META_VERSION := 1
const THUMBNAIL_WIDTH := 384
const SLUG_MAX_LENGTH := 32
const CURRENT_NAME := "Current game"
const KIND_MANUAL := "manual"
const KIND_CURRENT := "current"
#the game log of a save, beside it
const LOG_SUFFIX := ".log.json"
#the key of the log in a save read to go on (not in the save file)
const LOG_KEY := "_log"

#the folder of all saves (tests use their own)
var folder := SAVE_FOLDER
#base name -> {"mtime", "meta"}: list_saves() reads each file once
var _list_cache := {}

func _init(save_folder := SAVE_FOLDER):
	folder = save_folder if save_folder.ends_with("/") else save_folder + "/"

#
# Manual saves
#

#the save_meta of every save at the root, newest first. Each has "base" (the
#file's base name, for read_save / delete_save) and "has_thumbnail".
#Saves without save_meta (older versions) get one inferred from their data
#("legacy": true)
func list_saves() -> Array:
	var result = []
	var seen = {}
	var dir = Directory.new()
	if dir.open(folder) != OK:
		return result
	dir.list_dir_begin(true, true)
	var file_name = dir.get_next()
	while file_name != "":
		if !dir.current_is_dir() and file_name.ends_with(".json") and !file_name.ends_with(LOG_SUFFIX) and !file_name.begins_with("_"):
			var base = file_name.get_basename()
			seen[base] = true
			var meta = _cached_meta(base)
			if meta:
				result.append(meta)
		file_name = dir.get_next()
	dir.list_dir_end()
	for base in _list_cache.keys():
		if !seen.has(base):
			_list_cache.erase(base)
	result.sort_custom(self, "_newest_first")
	return result

func _newest_first(a, b) -> bool:
	if a.get("created", 0) != b.get("created", 0):
		return a.get("created", 0) > b.get("created", 0)
	return a.get("base", "") > b.get("base", "")

func _cached_meta(base: String) -> Dictionary:
	var path = save_path(base)
	var mtime = File.new().get_modified_time(path)
	var cached = _list_cache.get(base, {})
	if cached and cached["mtime"] == mtime:
		return cached["meta"]
	var data = read_json(path)
	if typeof(data) != TYPE_DICTIONARY or !data:
		return {}
	var meta = data.get("save_meta", {})
	if typeof(meta) != TYPE_DICTIONARY or !meta:
		meta = infer_meta(data, base, mtime)
	else:
		meta = meta.duplicate(true)
	meta["base"] = base
	meta["has_thumbnail"] = File.new().file_exists(thumbnail_path(base))
	_list_cache[base] = {"mtime": mtime, "meta": meta}
	return meta

#writes a save at the root: a new one, or over overwrite_base (keeping its
#name when name is empty). data: GameData.save_gamedata(); meta:
#GameData.build_save_meta(); thumbnail: optional; game_log: the game log
#(GameLog.to_dict()), optional. Returns the base name, "" on failure
func write_save(data: Dictionary, meta: Dictionary, overwrite_base := "", thumbnail: Image = null, game_log := {}) -> String:
	if !data:
		return ""
	var base = overwrite_base
	meta = meta.duplicate(true)
	if base:
		var old = _cached_meta(base)
		if !meta.get("name", "") and old:
			meta["name"] = old.get("name", base)
	else:
		base = new_base_name(meta.get("name", ""), int(meta.get("created", OS.get_unix_time())))
	if !meta.get("name", ""):
		meta["name"] = base
	meta["kind"] = KIND_MANUAL
	_ensure_folder(folder)
	if !_write_json(save_path(base), data, meta):
		return ""
	var dir = Directory.new()
	if thumbnail:
		thumbnail.save_png(thumbnail_path(base))
	elif dir.file_exists(thumbnail_path(base)):
		#an overwrite without a picture: the old one would be wrong
		dir.remove(thumbnail_path(base))
	if game_log:
		_write_log(log_path(base), game_log)
	elif dir.file_exists(log_path(base)):
		#an overwrite without a log: the old one is of another game
		dir.remove(log_path(base))
	_list_cache.erase(base)
	return base

#a save, with its game log (LOG_KEY) to go on with
func read_save(base: String) -> Dictionary:
	var data = read_json(save_path(base))
	if typeof(data) != TYPE_DICTIONARY or !data:
		return {}
	_add_log(data, log_path(base))
	return data

func delete_save(base: String) -> void:
	var dir = Directory.new()
	for path in [save_path(base), thumbnail_path(base), log_path(base)]:
		if dir.file_exists(path):
			dir.remove(path)
	_list_cache.erase(base)

func save_path(base: String) -> String:
	return folder + base + ".json"

func thumbnail_path(base: String) -> String:
	return folder + base + ".png"

func log_path(base: String) -> String:
	return folder + base + LOG_SUFFIX

#"<slug>_<YYYYMMDD-HHMMSS>", with "-2", "-3"... if that file exists
func new_base_name(display_name: String, unix_time: int) -> String:
	var date = OS.get_datetime_from_unix_time(unix_time)
	var stamp = "%04d%02d%02d-%02d%02d%02d" % [date["year"], date["month"], date["day"],
			date["hour"], date["minute"], date["second"]]
	var base = slug(display_name) + "_" + stamp
	var result = base
	var i = 2
	while File.new().file_exists(save_path(result)):
		result = base + "-" + str(i)
		i += 1
	return result

#the display name, as a file name: lowercase, spaces to "-", only a-z 0-9 -
#and _, at most 32 characters; "save" if nothing is left
static func slug(display_name: String) -> String:
	var result = ""
	for c in display_name.strip_edges().to_lower():
		if c == " ":
			result += "-"
		elif (c >= "a" and c <= "z") or (c >= "0" and c <= "9") or c == "-" or c == "_":
			result += c
		if result.length() >= SLUG_MAX_LENGTH:
			break
	return result if result else "save"

#
# Current game (one per number of players)
#

func current_folder(players: int, campaign := false) -> String:
	var count = str(int(clamp(players, 1, 4))) + "p/"
	if campaign:
		return folder + "campaigns/" + count + "game/"
	return folder + "current/" + count

func round_path(players: int, round_id: int, campaign := false) -> String:
	return current_folder(players, campaign) + "round_" + str(round_id) + ".json"

#"Restart" (GameData.save_restart_point, OptionsMenu.restart_game): the
#state after setup of the current game, so a continued game restarts its
#own game
func restart_path(players: int, campaign := false) -> String:
	return current_folder(players, campaign) + "restart.json"

func current_thumbnail_path(players: int, campaign := false) -> String:
	return current_folder(players, campaign) + "current.png"

func current_log_path(players: int, campaign := false) -> String:
	return current_folder(players, campaign) + "log.json"

#a round checkpoint of the current game of that number of players (its
#picture: save_current_thumbnail, once the board is quiet). game_log: the
#game log (GameLog.to_dict()), shared by the checkpoints, optional
func save_round(players: int, round_id: int, data: Dictionary, meta: Dictionary, thumbnail: Image = null, game_log := {}, campaign := false) -> void:
	if !data:
		return
	meta = meta.duplicate(true)
	meta["kind"] = KIND_CURRENT
	if !meta.get("name", ""):
		meta["name"] = CURRENT_NAME
	_ensure_folder(current_folder(players, campaign))
	_write_json(round_path(players, round_id, campaign), data, meta)
	if game_log:
		_write_log(current_log_path(players, campaign), game_log)
	if thumbnail:
		thumbnail.save_png(current_thumbnail_path(players, campaign))

func save_current_thumbnail(players: int, thumbnail: Image, campaign := false) -> void:
	if !thumbnail:
		return
	_ensure_folder(current_folder(players, campaign))
	thumbnail.save_png(current_thumbnail_path(players, campaign))

#a round checkpoint, {} if there is none. Without its log: a checkpoint read
#in a game (undo) goes back in the log the game has
func read_round(players: int, round_id: int, campaign := false) -> Dictionary:
	var data = read_json(round_path(players, round_id, campaign))
	return data if typeof(data) == TYPE_DICTIONARY else {}

#the latest checkpoint of the current game of that number of players, with
#its game log (LOG_KEY) to go on with, {} if there is none
func get_current_game(players: int, campaign := false) -> Dictionary:
	var latest = _latest_round(players, campaign)
	if latest < 0:
		return {}
	var data = read_round(players, latest, campaign)
	if data:
		_add_log(data, current_log_path(players, campaign))
	return data

#save_meta of the current game, as list_saves() gives them ("has_thumbnail",
#no "base"), {} if there is none
func get_current_meta(players: int, campaign := false) -> Dictionary:
	var latest = _latest_round(players, campaign)
	if latest < 0:
		return {}
	var path = round_path(players, latest, campaign)
	var data = read_json(path)
	if typeof(data) != TYPE_DICTIONARY or !data:
		return {}
	var meta = data.get("save_meta", {})
	if typeof(meta) != TYPE_DICTIONARY or !meta:
		meta = infer_meta(data, CURRENT_NAME, File.new().get_modified_time(path))
		meta["kind"] = KIND_CURRENT
	meta = meta.duplicate(true)
	meta["has_thumbnail"] = File.new().file_exists(current_thumbnail_path(players, campaign))
	return meta

func has_current_game(players: int, campaign := false) -> bool:
	return _latest_round(players, campaign) >= 0

#a new game of that number of players starts: the previous one is gone
func start_current_game(players: int, campaign := false) -> void:
	_empty_folder(current_folder(players, campaign))

#the game reached its end
func clear_current_game(players: int, campaign := false) -> void:
	_empty_folder(current_folder(players, campaign))

#the highest round with a checkpoint, -1 if none (numbers, not names:
#round_10 comes after round_9)
func _latest_round(players: int, campaign := false) -> int:
	var result = -1
	var dir = Directory.new()
	if dir.open(current_folder(players, campaign)) != OK:
		return result
	dir.list_dir_begin(true, true)
	var file_name = dir.get_next()
	while file_name != "":
		if file_name.begins_with("round_") and file_name.ends_with(".json"):
			var number = file_name.trim_prefix("round_").trim_suffix(".json")
			if number.is_valid_integer():
				result = int(max(result, int(number)))
		file_name = dir.get_next()
	dir.list_dir_end()
	return result

#
# Saves without save_meta (older versions, hand-made test saves)
#

#a save_meta for data without one: name = the file's base name, created =
#its modification time, the rest from the game data
static func infer_meta(data: Dictionary, name: String, mtime: int) -> Dictionary:
	var heroes = []
	var owners = {}
	var hero_data = data.get("heroes", [])
	if typeof(hero_data) == TYPE_ARRAY:
		for item in hero_data:
			if typeof(item) != TYPE_DICTIONARY:
				continue
			var deck = item.get("herodeckdata", {})
			if typeof(deck) != TYPE_DICTIONARY:
				continue
			var owner = int(deck.get("owner", 1))
			owners[owner] = true
			heroes.append({"hero_id": str(deck.get("hero", "")), "name": "", "owner": owner})
	var villain = {}
	var board = data.get("board", {})
	if typeof(board) == TYPE_DICTIONARY:
		var villain_cards = board.get("villain", [])
		if typeof(villain_cards) == TYPE_ARRAY and villain_cards and typeof(villain_cards[0]) == TYPE_DICTIONARY:
			villain = {"card_id": str(villain_cards[0].get("card", "")), "name": ""}
	var scheme = {}
	var scenario = data.get("scenario", {})
	if typeof(scenario) == TYPE_DICTIONARY and scenario.get("scheme_id", ""):
		scheme = {"scheme_id": str(scenario["scheme_id"]), "name": ""}
	return {
		"version": 0,
		"legacy": true,
		"name": name,
		"kind": KIND_MANUAL,
		"created": mtime,
		"round": int(data.get("round", 1)),
		"phase": str(data.get("phase", "")),
		"players": int(max(1, owners.size())),
		"heroes": heroes,
		"villain": villain,
		"scheme": scheme,
		"expert_mode": bool(scenario.get("expert_mode", false)) if typeof(scenario) == TYPE_DICTIONARY else false,
		"game_version": "",
		"log_seq": -1,
	}

#
# Game logs
#

#the save's game log under LOG_KEY. Saves of an earlier version have none
#beside them: their save_meta.log_file names it, in the game logs folder
func _add_log(data: Dictionary, path: String) -> void:
	var game_log = read_json(path)
	if typeof(game_log) != TYPE_DICTIONARY or !game_log:
		var meta = data.get("save_meta", {})
		var old_path = str(meta.get("log_file", "")) if typeof(meta) == TYPE_DICTIONARY else ""
		if old_path.begins_with("user://logs/"):
			game_log = read_json(old_path)
	if typeof(game_log) == TYPE_DICTIONARY and game_log:
		data[LOG_KEY] = game_log

#no indentation: a log is large
func _write_log(path: String, game_log: Dictionary) -> bool:
	_ensure_folder(path.get_base_dir())
	var file = File.new()
	if file.open(path, File.WRITE) != OK:
		return false
	file.store_string(JSON.print(game_log))
	file.close()
	return true

#
# Files
#

static func read_json(path: String):
	var file = File.new()
	if !file.file_exists(path) or file.open(path, File.READ) != OK:
		return {}
	var text = file.get_as_text()
	file.close()
	var parsed = JSON.parse(text)
	if parsed.error != OK:
		return {}
	return parsed.result

#data with its save_meta first (readable when opening the file by hand)
func _write_json(path: String, data: Dictionary, meta: Dictionary) -> bool:
	var content = {"save_meta": meta}
	for key in data:
		if key != "save_meta":
			content[key] = data[key]
	var file = File.new()
	if file.open(path, File.WRITE) != OK:
		return false
	file.store_string(JSON.print(content, "\t"))
	file.close()
	return true

func _ensure_folder(path: String) -> void:
	var dir = Directory.new()
	if !dir.dir_exists(path):
		dir.make_dir_recursive(path)

#the files of a folder (not its sub-folders)
func _empty_folder(path: String) -> void:
	var dir = Directory.new()
	if dir.open(path) != OK:
		return
	var files = []
	dir.list_dir_begin(true, true)
	var file_name = dir.get_next()
	while file_name != "":
		if !dir.current_is_dir():
			files.append(file_name)
		file_name = dir.get_next()
	dir.list_dir_end()
	for name in files:
		dir.remove(path + name)
