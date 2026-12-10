# warning-ignore-all:RETURN_VALUE_DISCARDED

#The end of game summary, worked out from the game log (GameLog.gd): one
#small dictionary of plain values, for the game over screen and saved with
#the log (later: the local history and the online stats).
#  result, cause, cause_card: how the game ended
#  rounds, duration_msec
#  villain_damage_taken: damage dealt to the villain's cards (any stage)
#  villain_damage_dealt: damage taken by the heroes, alter-egos and allies
#                        (the heroes' damage_taken added up)
#  heroes: [{hero_id, name, hero_code, damage_dealt, threat_removed,
#            minions_defeated, damage_taken}]
#  timeline: [{seq, round, phase, villain_health, villain_max_health, villain_name,
#              threat, threshold, scheme_name, heroes_health}]
#  highlights: {biggest_hit: {amount, hero_id, card, target, target_type,
#                round, seq}}
extends Reference

#the phase each timeline point starts
const PHASES := {
	"game_started": "player",
	"round_started": "player",
	"phase_started": "villain",
	"game_over": "end",
}

#cards whose damage counts as damage dealt by the heroes
const ENEMY_TYPES := ["villain", "minion", "leader"]
#cards whose damage counts as damage taken by their hero
const FRIENDLY_TYPES := ["hero", "alter_ego", "ally"]

#hero_info: {"<hero id>": {"name", "hero_code"}}, from GameLog
static func build(game_log, hero_info := {}) -> Dictionary:
	var heroes := {}
	for key in hero_info:
		_hero(heroes, int(key))
	var timeline := []
	var biggest_hit := {}
	var result := ""
	var cause := ""
	var cause_card := ""
	var villain_damage_taken := 0

	for entry in game_log.entries:
		var values: Dictionary = entry["values"]
		var hero_id = int(entry.get("hero", 0))
		match entry["kind"]:
			"damage":
				var amount = int(values.get("amount", 0))
				var target_type = _first(entry, "target_types", "")
				var target_hero = int(_first(entry, "target_heroes", 0))
				if target_type == "villain":
					villain_damage_taken += amount
				if hero_id > 0 and target_type in ENEMY_TYPES:
					var counters = _hero(heroes, hero_id)
					counters["damage_dealt"] += amount
					if amount > biggest_hit.get("amount", 0):
						biggest_hit = {
							"amount": amount,
							"hero_id": hero_id,
							"card": entry.get("source_name", ""),
							"target": _first(entry, "target_names", ""),
							"target_type": target_type,
							"round": entry.get("round", 0),
							#when it happened, between two timeline points
							"seq": entry.get("seq", 0),
						}
				if target_hero > 0 and target_type in FRIENDLY_TYPES:
					var counters = _hero(heroes, target_hero)
					counters["damage_taken"] += amount
			"threat":
				var amount = int(values.get("amount", 0))
				if amount < 0 and hero_id > 0:
					var counters = _hero(heroes, hero_id)
					counters["threat_removed"] -= amount
			"defeated":
				if hero_id > 0 and _first(entry, "target_types", "") == "minion":
					var counters = _hero(heroes, hero_id)
					counters["minions_defeated"] += 1
			"game_started", "round_started", "phase_started", "game_over":
				if values.has("snapshot"):
					timeline.append(_timeline_point(entry))
				if entry["kind"] == "game_over":
					result = values.get("result", "")
					cause = values.get("cause", "")
					cause_card = entry.get("source_name", "")

	var hero_list = []
	var villain_damage_dealt := 0
	var ids = heroes.keys()
	ids.sort()
	for id in ids:
		var hero = heroes[id]
		villain_damage_dealt += int(hero["damage_taken"])
		var info = hero_info.get(str(id), {})
		hero["name"] = info.get("name", "")
		hero["hero_code"] = info.get("hero_code", "")
		hero_list.append(hero)

	var meta = game_log.meta
	return {
		"result": result if result else meta.get("result", ""),
		"cause": cause,
		"cause_card": cause_card,
		"rounds": meta.get("rounds", timeline.back()["round"] if timeline else 0),
		"duration_msec": meta.get("duration_msec", 0),
		"villain_damage_taken": villain_damage_taken,
		"villain_damage_dealt": villain_damage_dealt,
		"heroes": hero_list,
		"timeline": timeline,
		"highlights": {"biggest_hit": biggest_hit} if biggest_hit else {},
	}

static func _hero(heroes: Dictionary, hero_id: int) -> Dictionary:
	if !heroes.has(hero_id):
		heroes[hero_id] = {
			"hero_id": hero_id,
			"damage_dealt": 0,
			"threat_removed": 0,
			"minions_defeated": 0,
			"damage_taken": 0,
		}
	return heroes[hero_id]

static func _first(entry: Dictionary, key: String, default):
	var list = entry.get(key, [])
	if typeof(list) == TYPE_ARRAY and list:
		return list[0]
	return default

static func _timeline_point(entry: Dictionary) -> Dictionary:
	var snapshot: Dictionary = entry["values"]["snapshot"]
	var villain: Dictionary = snapshot.get("villain", {})
	var scheme: Dictionary = snapshot.get("scheme", {})
	var heroes_health = {}
	var heroes: Dictionary = snapshot.get("heroes", {})
	for key in heroes:
		heroes_health[key] = heroes[key].get("health", 0)
	return {
		"seq": entry.get("seq", 0),
		"round": entry.get("round", 0),
		"kind": entry["kind"],
		#player: start of the round (and of its player phase); villain: start
		#of the villain phase; end: the end of the game
		"phase": PHASES.get(entry["kind"], ""),
		"villain_health": villain.get("health", 0),
		"villain_max_health": villain.get("max_health", 0),
		"villain_name": villain.get("name", ""),
		"threat": scheme.get("threat", 0),
		"threshold": scheme.get("threshold", 0),
		"scheme_name": scheme.get("name", ""),
		"heroes_health": heroes_health,
	}
