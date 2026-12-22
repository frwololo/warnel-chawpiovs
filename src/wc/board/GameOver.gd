class_name GameOver
extends Control

#"Show stats" opens the end of game summary (GameSummaryScreen)
const GameSummaryScreen = preload("res://src/wc/board/GameSummaryScreen.gd")
const CampaignData = preload("res://src/wc/campaign/CampaignData.gd")

#"victory" or "defeat"
var _result := ""
#the end of game summary (GameSummary.build), from the game log
var _summary := {}
#a game of the running campaign (the scenario is reset before this screen
#shows: GameData.end_game tells)
var _campaign_game := false


# Declare member variables here. Examples:
# var a = 2
# var b = "text"

static func get_heroes_who_can_unlock():
	var result = []
	var hero_unlocks = cfc.game_settings.get("heroes_used_for_unlocks", {})
	var unlocked_heroes = cfc.get_unlocked_heroes()
	for unlocked_hero_id in unlocked_heroes:
		var unlock = hero_unlocks.get(unlocked_hero_id, false)
		if !unlock:
			result.append(unlocked_hero_id)
	return result	
#returns true if all unlocked heroes already have at least a victory
#this could indicate a gridlock where we are not able to unlock more
#due to a bug 
func hero_unlock_gridlock():
	if !get_heroes_who_can_unlock():
		return true
	return false

#returns true if all unlocked villains already have at least a defeat
#this could indicate a gridlock where we are not able to unlock more
#due to a bug 
func scenario_unlock_gridlock():
	var villain_unlocks = ScenarioDeckData._get_corrected_scenario_ids("villains_used_for_unlocks")
	var unlocked_scenarios = ScenarioDeckData.get_unlocked_scenarios()
	for unlocked_scenario_id in unlocked_scenarios:
		if !unlocked_scenario_id in villain_unlocks:
			return false
	return true	

func init_game_settings(keys):
	for key in keys:
		if !cfc.game_settings.has(key):
			cfc.game_settings[key] = {}

func defeat():
	_result = "defeat"
	_set_title()

func victory():
	_result = "victory"
	_set_title()
	
	if !cfc.is_adventure_mode():
		return
	var unlocked_hero_ids = []
	var unlocked_scenario_id = ""
	
	init_game_settings([
		"hero_victories", 
		"heroes_used_for_unlocks", 
		"villain_defeats", 
		"villains_used_for_unlocks"
	])
		
		
	var my_hero = gameData.get_team_member(1)
	var hero_deck_data:HeroDeckData = my_hero["hero_data"]
	var hero_id = hero_deck_data.get_hero_id()

	#add 1 victory to my hero
	var hero_victories = cfc.game_settings["hero_victories"]
	if (!hero_victories.has(hero_id)):
		hero_victories[hero_id] = 0
	hero_victories[hero_id] +=1
	
	#has this hero already been used for an other hero unlock
	var hero_used_for_unlocks = cfc.game_settings["heroes_used_for_unlocks"].get(hero_id, false)
	if (!hero_used_for_unlocks) or hero_unlock_gridlock() :
		var heroes_who_can_unlock = get_heroes_who_can_unlock()
		var unlocked_hero_id = cfc.adventure_unlock_random_hero()
		if unlocked_hero_id:
			unlocked_hero_ids.append(unlocked_hero_id)
			#add another hero for variety
			if heroes_who_can_unlock.size() <= 1:
				unlocked_hero_id = cfc.adventure_unlock_random_hero()
				if unlocked_hero_id:
					unlocked_hero_ids.append(unlocked_hero_id)
		if unlocked_hero_ids:
			cfc.game_settings["heroes_used_for_unlocks"][hero_id] = true

	
	var scenario = gameData.scenario
	var scenario_id = scenario.scheme_card_id
	var villain_defeats = cfc.game_settings["villain_defeats"]
	if (!villain_defeats.has(scenario_id)):
		villain_defeats[scenario_id] = 0
	villain_defeats[scenario_id] +=1
	
	if !unlocked_hero_ids:	
		var villains_already_used_for_unlocks = ScenarioDeckData._get_corrected_scenario_ids("villains_used_for_unlocks")
		var scenario_used_for_unlocks = (scenario_id in villains_already_used_for_unlocks)

		if (!scenario_used_for_unlocks) or scenario_unlock_gridlock():
			unlocked_scenario_id = ScenarioDeckData.adventure_unlock_next_scenario()
			if unlocked_scenario_id:
				cfc.game_settings["villains_used_for_unlocks"][scenario_id] = true

		
	
	var texture1 = null
	var texture2 = null
	var unlockedmsg = ""
	if unlocked_hero_ids:
		texture1 = cfc.get_hero_portrait(unlocked_hero_ids[0])
		unlockedmsg = tr("LBL_NEW_HERO_UNLOCKED")
		if unlocked_hero_ids.size()> 1:
			texture2 = cfc.get_hero_portrait(unlocked_hero_ids[1])
			unlockedmsg = tr("LBL_NEW_HEROES_UNLOCKED")			
	elif unlocked_scenario_id:
		var villain = ScenarioDeckData.get_first_villain_from_scheme(unlocked_scenario_id)
		if (villain):
			var display_name = villain["shortname"]
			texture1 = cfc.get_villain_portrait(villain["_code"])			
			unlockedmsg = tr("LBL_NEW_VILLAIN_UNLOCKED").format({"villain": display_name})

	if texture1:
		var texture_rect = get_node("%TextureRect")
		var msg = get_node("%UnlockMsg")
		texture_rect.texture = texture1
		texture_rect.visible = true
		msg.text = unlockedmsg
		msg.visible = true
	if texture2:
		var texture_rect = get_node("%TextureRect2")
		texture_rect.texture = texture2
		texture_rect.visible = true
	
	cfc.save_settings()

#the same title as the stats (GameSummaryScreen): the result and its cause,
#in the title font and the result's colour, a bit smaller
const TITLE_FONT_SIZE := 44

func _set_title():
	var title: Label = get_node("%Title")
	title.text = GameSummaryScreen.title_text(_summary, _result)
	title.add_font_override("font", GameSummaryScreen.title_font(TITLE_FONT_SIZE))
	title.add_color_override("font_color", GameSummaryScreen.title_color(_result))
	#long causes wrap within the screen's width
	title.autowrap = true
	title.rect_min_size.x = 500

#a campaign game: what its end changed in the campaign log (units, cards,
#records... GameData.last_campaign_changes)
func _show_campaign_changes():
	var changes = gameData.last_campaign_changes
	get_node("%CampaignSummary").visible = !changes.empty()
	if changes:
		get_node("%CampaignChanges").bbcode_text = PoolStringArray(changes).join("\n")

#called before the screen is added to the board
func set_campaign_game(value: bool):
	_campaign_game = value

#called before the screen is added to the board
func set_summary(summary: Dictionary):
	_summary = summary

# Called when the node enters the scene tree for the first time.
func _ready():
	#no summary (no game log): no stats to show
	get_node("%StatsButton").visible = !_summary.empty()
	if OS.get_name() == "HTML5":
		get_node("%PromoLabel").visible = true
	else:
		get_node("%PromoLabel").visible = false
	$CenterContainer/MarginContainer.connect("resized", self, "_fit_background")
	resize()
	#a wrapped title only knows its height once laid out
	call_deferred("resize")
	set_as_toplevel(true)
	if cfc.NMAP.has("board"):
		cfc.NMAP.board.disable_focus_mode()
	
	#Todo add support for multiplayer as well
	if gameData.is_multiplayer_game:
		get_node("%RetryButton").visible = false
		get_node("%NewGameButton").visible = false

	#a campaign game: one way on. A won scenario is not played again (the
	#campaign has moved on, rewards may wait): CONTINUE CAMPAIGN. A lost one
	#is played again: TRY AGAIN (the campaign screen is still reachable from
	#the main menu). A campaign over (an expert campaign's final scenario
	#lost) has nothing to retry: CONTINUE CAMPAIGN
	if _campaign_game:
		_show_campaign_changes()
		get_node("%NewGameButton").visible = false
		var campaign_over = gameData.campaign != null and gameData.campaign.is_over()
		#"retry": false (Fear No Evil: playing again makes scenarios progress,
		#the next one is chosen on the campaign screen)
		var allows_retry = gameData.campaign == null or bool(CampaignData.get_campaign(gameData.campaign.campaign_id).get("retry", true))
		var retry = _result != "victory" and !campaign_over and allows_retry and get_node("%RetryButton").visible
		get_node("%RetryButton").visible = retry
		get_node("%CampaignButton").visible = !retry
		#multiplayer: the host takes everyone on to the campaign screen
		if gameData.is_multiplayer_game and !cfc.is_game_master():
			get_node("%CampaignButton").text = "BTN_WAITING_FOR_HOST"
			get_node("%CampaignButton").disabled = true
	
	cfc.buttons_grab_focus_on_mouse_entered(self)		
	if get_node("%CampaignButton").visible:
		get_node("%CampaignButton").grab_focus()
	elif _campaign_game and get_node("%RetryButton").visible:
		get_node("%RetryButton").grab_focus()
	else:
		get_node("%OKButton").grab_focus()
	pass



func resize():
	var target_size = get_viewport().size/cfc.screen_scale
	$CenterContainer.rect_size = target_size
	_fit_background()

#the dark background covers the whole content (title, campaign log,
#buttons), its margins included, whenever the content changes size (a
#wrapped title or the campaign log are laid out after _ready)
func _fit_background():
	$CenterContainer/ColorRect.rect_min_size = $CenterContainer/MarginContainer.rect_size

func _on_Button_pressed():
	cfc.NMAP.board._close_game()


func _on_Link_pressed():
	OS.shell_open(get_node("%Link").text)


func _on_RetryButton_pressed():
	gameData.restart_game(self)


func _on_CampaignButton_pressed():
	if gameData.is_multiplayer_game:
		gameData.campaign_change_scene(CFConst.PATH_CUSTOM + 'campaign/CampaignMenu.tscn')
		return
	cfc.NMAP.board._close_game(CFConst.PATH_CUSTOM + 'campaign/CampaignMenu.tscn')


func _on_NewGameButton_pressed():
	cfc.NMAP.board._close_game(CFConst.PATH_CUSTOM + 'lobby/TeamSelection.tscn')


func _on_StatsButton_pressed():
	var screen = GameSummaryScreen.new()
	screen.setup(_summary, _result)
	screen.connect("closed", self, "_on_stats_closed")
	get_parent().add_child(screen)
	#the summary covers the screen: this one comes back when it closes
	visible = false

func _on_stats_closed():
	visible = true
	get_node("%StatsButton").grab_focus()
