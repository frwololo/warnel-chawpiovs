# warning-ignore-all:RETURN_VALUE_DISCARDED

#The details of a save (a SaveManager save_meta): its name, screenshot, hero
#and villain portraits, villain, scenario, round, players and date.
#Used by the save/load screen (SaveLoadScreen), and later by the main menu's
#and the lobby's CONTINUE.
#The layout is in SaveDetails.tscn; heroes are copies of Portraits/HeroTemplate.
extends VBoxContainer

const CampaignData = preload("res://src/wc/campaign/CampaignData.gd")

#shown when a save has no screenshot (older saves): the villain portrait
func show_save(meta: Dictionary, thumbnail_path := "") -> void:
	get_node("%Content").visible = true
	get_node("%Empty").visible = false

	get_node("%Name").text = str(meta.get("name", ""))

	var villain: Dictionary = _dict(meta.get("villain"))
	var villain_id = str(villain.get("card_id", ""))
	var villain_texture = cfc.get_villain_portrait(villain_id) if villain_id else null

	var thumbnail: Texture = _load_texture(thumbnail_path)
	get_node("%Thumbnail").texture = thumbnail if thumbnail else villain_texture

	_show_heroes(meta)
	get_node("%VillainPortrait").texture = villain_texture

	get_node("%VillainValue").text = _name_or_card(villain.get("name", ""), villain_id)
	var scheme: Dictionary = _dict(meta.get("scheme"))
	get_node("%ScenarioValue").text = _name_or_card(scheme.get("name", ""), str(scheme.get("scheme_id", "")))
	get_node("%TypeValue").text = type_text(meta)
	get_node("%RoundValue").text = str(meta.get("round", ""))
	#a campaign saved between two scenarios: no game, no round
	if !meta.has("round") and meta.get("campaign_state", false):
		get_node("%RoundValue").text = tr("Between scenarios")
	get_node("%PlayersValue").text = players_text(int(meta.get("players", 1)))
	get_node("%CreatedValue").text = format_date(int(meta.get("created", 0)))

	var tags = []
	if meta.get("expert_mode", false):
		tags.append(tr("Expert"))
	var version = str(meta.get("game_version", ""))
	if meta.get("legacy", false) or (version and version != CFConst.GAME_VERSION):
		tags.append(tr("Older version"))
	get_node("%Tags").text = PoolStringArray(tags).join("  ·  ")

#nothing selected
func clear() -> void:
	get_node("%Content").visible = false
	get_node("%Empty").visible = true

func _show_heroes(meta: Dictionary) -> void:
	var container = get_node("%Portraits")
	var template = container.get_node("HeroTemplate")
	for child in container.get_children():
		if child.has_meta("hero_copy"):
			container.remove_child(child)
			child.queue_free()
	var multiplayer = int(meta.get("players", 1)) > 1
	var heroes = meta.get("heroes", [])
	if typeof(heroes) != TYPE_ARRAY:
		return
	for hero in heroes:
		if typeof(hero) != TYPE_DICTIONARY:
			continue
		var copy = template.duplicate()
		copy.set_meta("hero_copy", true)
		copy.visible = true
		var hero_id = str(hero.get("hero_id", ""))
		copy.get_node("Portrait").texture = cfc.get_hero_portrait(hero_id) if hero_id else null
		copy.get_node("Portrait").hint_tooltip = _hero_name(hero)
		#in multiplayer, who plays it
		copy.get_node("Owner").text = tr("P{n}").format({"n": hero.get("owner", 1)}) if multiplayer else ""
		container.add_child(copy)
		#heroes first, then the villain
		container.move_child(copy, template.get_index())

#
# Texts
#

#"04/12/26, 16:35", in local time
static func format_date(unix_time: int) -> String:
	if unix_time <= 0:
		return ""
	var bias = int(OS.get_time_zone_info().get("bias", 0))
	var date = OS.get_datetime_from_unix_time(unix_time + bias * 60)
	return "%02d/%02d/%02d, %02d:%02d" % [date["day"], date["month"], date["year"] % 100,
			date["hour"], date["minute"]]

#"Spider-Man / Rocket Raccoon vs Rhino" (hero names from their hero side,
#not the alter-ego a save may have been made in)
static func summary_text(meta: Dictionary) -> String:
	var names = []
	var heroes = meta.get("heroes", [])
	if typeof(heroes) == TYPE_ARRAY:
		for hero in heroes:
			if typeof(hero) == TYPE_DICTIONARY:
				names.append(_hero_name(hero))
	var villain: Dictionary = _dict(meta.get("villain"))
	var villain_name = _name_or_card(villain.get("name", ""), str(villain.get("card_id", "")))
	var result = PoolStringArray(names).join(" / ")
	if villain_name:
		result += " " + TranslationServer.translate("vs") + " " + villain_name
	return result

static func _hero_name(hero: Dictionary) -> String:
	var hero_id = str(hero.get("hero_id", ""))
	if hero_id:
		var card_name = cfc.get_card_name_by_id(hero_id)
		if card_name:
			return str(card_name)
	return str(hero.get("name", ""))

#"Single scenario", "Campaign: The Rise of Red Skull" (a save with its
#campaign), "Campaign game: ..." (a campaign's game saved without its
#campaign: older saves)
static func type_text(meta: Dictionary) -> String:
	var code = str(meta.get("campaign", ""))
	if !code:
		return TranslationServer.translate("Single scenario")
	var campaign_name = CampaignData.get_campaign_name(code)
	if !campaign_name:
		campaign_name = code
	if meta.get("campaign_state", false):
		return TranslationServer.translate("Campaign") + ": " + campaign_name
	return TranslationServer.translate("Campaign game") + ": " + campaign_name

static func players_text(players: int) -> String:
	if players <= 1:
		return TranslationServer.translate("Single player")
	return TranslationServer.translate("{n} players").format({"n": players})

static func _name_or_card(name, card_id: String) -> String:
	if name:
		return str(name)
	if card_id:
		return str(cfc.get_card_name_by_id(card_id))
	return ""

static func _dict(value) -> Dictionary:
	return value if typeof(value) == TYPE_DICTIONARY else {}

static func _load_texture(path: String) -> Texture:
	if !path or !File.new().file_exists(path):
		return null
	var image = Image.new()
	if image.load(path) != OK:
		return null
	var texture = ImageTexture.new()
	texture.create_from_image(image)
	return texture
