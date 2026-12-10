#The selected item's stats in the stats screen (StatsScreen): its picture
#and name, its games, victories and defeats (all, and expert mode only), its
#damage and threat counts, and its easy prey, nemesis and best wingman.
#Also the names and pictures of the items, for the list (item_name,
#portrait). The layout is in StatsDetails.tscn.
extends PanelContainer

const StatsRowScript = preload("res://src/wc/menus/stats/StatsRow.gd")

#kind: "deck", "hero", "villain" or "scenario". stats: that item's
#StatsManager.get_stats(), {} when it has no games
func show_item(kind: String, id: String, stats: Dictionary) -> void:
	get_node("%Portrait").texture = portrait(kind, id)
	get_node("%Name").text = item_name(kind, id)
	get_node("%Subtitle").text = _subtitle(kind, id)
	var games = int(stats.get("games", 0))
	get_node("%NoGames").visible = games == 0
	get_node("%Grid").visible = games > 0
	get_node("%Highlights").visible = games > 0
	if !games:
		return
	get_node("%GamesValue").text = str(games)
	get_node("%RecordValue").text = _record(stats.get("victories", 0), stats.get("defeats", 0))
	get_node("%RatioValue").text = StatsRowScript.format_ratio(stats.get("ratio", 0.0))
	var expert_games = int(stats.get("expert_games", 0))
	get_node("%ExpertValue").text = tr("{games}, {record} ({ratio})").format({
		"games": StatsRowScript.format_games(expert_games),
		"record": _record(stats.get("expert_victories", 0), stats.get("expert_defeats", 0)),
		"ratio": StatsRowScript.format_ratio(stats.get("expert_ratio", 0.0)),
	}) if expert_games else "-"
	var hero_side = kind in ["deck", "hero"]
	#a deck or hero: what its cards did. A villain or scenario: damage to
	#the villain, and damage to the heroes and allies
	get_node("%FirstCountLabel").text = tr("Damage dealt") if hero_side else tr("Damage taken")
	get_node("%FirstCountValue").text = str(stats.get("damage_dealt" if hero_side else "damage_taken", 0))
	get_node("%SecondCountLabel").text = tr("Threat removed") if hero_side else tr("Damage dealt")
	get_node("%SecondCountValue").text = str(stats.get("threat_removed" if hero_side else "damage_dealt", 0))
	#a deck's or hero's easy prey and nemesis are villains, its wingman a
	#hero; a villain's or scenario's easy prey and nemesis are heroes
	var opponent_kind = "villain" if hero_side else "hero"
	_show_highlight("EasyPrey", opponent_kind, stats.get("easy_prey", {}))
	_show_highlight("Nemesis", opponent_kind, stats.get("nemesis", {}))
	_show_highlight("BestWingman", "hero", stats.get("best_wingman", {}) if hero_side else {})

func _show_highlight(node_name: String, kind: String, most: Dictionary) -> void:
	var line = get_node("%" + node_name)
	line.visible = !most.empty()
	if most.empty():
		return
	var id = str(most.get("id", ""))
	get_node("%" + node_name + "Portrait").texture = portrait(kind, id)
	get_node("%" + node_name + "Text").text = tr("{name}: {games}, {ratio}").format({
		"name": item_name(kind, id),
		"games": StatsRowScript.format_games(int(most.get("games", 0))),
		"ratio": StatsRowScript.format_ratio(most.get("ratio", 0.0)),
	})

func _record(victories, defeats) -> String:
	return tr("{v} W / {d} L").format({"v": int(victories), "d": int(defeats)})

func _subtitle(kind: String, id: String) -> String:
	match kind:
		"deck":
			#the deck's hero
			return _card_name(str(_deck_info(id).get("hero_code", "")))
		"hero":
			var count = 0
			var decks = gameData.stats.data.get("decks", {})
			for signature in decks:
				if str(decks[signature].get("hero_code", "")) == id:
					count += 1
			return tr("{n} decks").format({"n": count}) if count != 1 else tr("1 deck")
	return ""

#
# Names and pictures (also used by the list)
#

#kind: "deck" (id: its signature), "hero" (its hero code), "villain" (its
#stage 1 id) or "scenario" (its scheme id)
static func item_name(kind: String, id: String) -> String:
	match kind:
		"deck":
			var deck = _deck_info(id)
			var deck_name = str(deck.get("name", ""))
			return deck_name if deck_name else _card_name(str(deck.get("hero_code", "")))
		"scenario":
			#its name in the scenario data (scenario_display_name, then
			#name), else its scheme's short name
			var scenario_name = ScenarioDeckData.get_scenario_name(id) if id else ""
			if scenario_name:
				return TranslationServer.translate(scenario_name)
		"villain":
			#"Crossbones", not "Crossbones - 1"
			var card_data = cfc.card_definitions.get(id, {})
			if card_data and card_data.get("shortname"):
				return str(card_data["shortname"])
	return _card_name(id)

static func portrait(kind: String, id: String) -> Texture:
	if !id:
		return null
	match kind:
		"deck":
			var hero_code = str(_deck_info(id).get("hero_code", ""))
			return cfc.get_hero_portrait(hero_code) if hero_code else null
		"hero":
			return cfc.get_hero_portrait(id)
		"villain":
			return cfc.get_villain_portrait(id)
		"scenario":
			#a scheme is a horizontal card: its portrait turned upright
			var texture = cfc.get_upright_scheme_portrait(id)
			return texture if texture else cfc.get_villain_portrait(id)
	return null

static func _deck_info(signature: String) -> Dictionary:
	return gameData.stats.data.get("decks", {}).get(signature, {})

static func _card_name(card_id: String) -> String:
	if !card_id:
		return ""
	var card_data = cfc.card_definitions.get(card_id, {})
	return str(card_data.get("Name", card_id)) if card_data else card_id
