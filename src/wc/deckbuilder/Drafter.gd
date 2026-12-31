class_name Drafter
extends Panel


var draft_aspect = ""
var cards_per_pack = 6
var current_draft_step = 0
var hero_id = ""
var deck_id = 0

var callback_menu_command = null


onready var deck:CompactDeckContainer = get_node("%Deck")
onready var aspects_container:HFlowContainer = get_node("%AspectsContainer")
onready var hero_picture :SimpleCardDisplay= get_node("%HeroCardDisplay")
onready var draft_cards: SimpleCardList = get_node("%SimpleCardList")
onready var card_count: Label = get_node("%CardCount")

# Called when the node enters the scene tree for the first time.
func _ready():
	get_node("%OptionButton").select(1)
	cards_per_pack_selected(1)
	setup_setup()
	if gameData.menu_command:
		process_command(gameData.menu_command)
		gameData.menu_command = {}
	else:
		#from the main menu (Single player > DRAFT): the hero first
		_show_hero_selection()
	resize()

#
# The hero to draft for (HeroSelection), when no hero was given: once
# chosen, the draft goes on as from the team selection, and its deck goes
# to the team selection with that hero
#

#the size of the hero grid, at 1920x1080
const HERO_GRID_SIZE := Vector2(1700, 880)

func _show_hero_selection():
	#a single player draft: the adventure mode's unlocked heroes only
	#(gameData starts as a multiplayer game until told, and adventure mode
	#is for single player)
	if not get_tree().get_network_peer():
		gameData.init_1player()
	var hero_selection = get_node("%HeroSelection")
	var title = tr("TITLE_CHOOSE_DRAFT_HERO")
	if cfc.is_adventure_mode():
		var heroes_left_to_unlock = cfc.get_locked_heroes().size()
		title = tr("TITLE_CHOOSE_DRAFT_HERO_LEFT_TO_UNLOCK").format({"n": heroes_left_to_unlock}) if heroes_left_to_unlock \
				else tr("TITLE_CHOOSE_DRAFT_HERO_ALL_UNLOCKED")
	hero_selection.set_title(title)
	hero_selection.grid_size = HERO_GRID_SIZE * cfc.hardcoded_positions_modifier
	hero_selection.connect("hero_requested", self, "_on_hero_chosen")
	select_tab("HeroTab")
	hero_selection.load_heroes()

func _on_hero_chosen(chosen_hero_id):
	process_command({
		"hero_id": chosen_hero_id,
		"callback": {"heroes": [{"hero_id": chosen_hero_id, "deck_data": {}}]},
	})


func process_command(command):
	if typeof(command) != TYPE_DICTIONARY:
		return
	callback_menu_command  = command.get("callback", {})	
	hero_id = command.get("hero_id", "")
	if !hero_id:
		#unsupported for now
		return

	hero_picture.set_card_size(Vector2(300, 419))
	hero_picture.load_card(hero_id)
	
	var init_deck = HeroDeckData.get_hero_base_deck(hero_id)
	deck_id = CFConst.DRAFT_DECK_ID + hero_id.to_int()
	init_deck["id"] = deck_id
	init_deck["name"] = "DRAFT Deck"		
	if !init_deck:
		return
	deck.load_deck_data(init_deck)
	select_tab("SetupTab")

#prepare the setup panel
func setup_setup():
	for aspect in CFConst.ASPECTS:
		var button:Button = Button.new()
		button.name = "aspect_" + aspect
		button.text = aspect.capitalize()
		button.set_toggle_mode(true)
		button.connect('pressed', self, 'on_button_pressed', [button.name])
		aspects_container.add_child(button)
	
	set_draft_aspect("aggression")
		
func select_tab(tab_name):
	for _tab_name in ["HeroTab", "DraftTab", "SetupTab", "FinishedTab"]:
		var tab = get_node("%" + _tab_name)
		tab.visible = false

	get_node("%" + tab_name).visible = true
	#no deck before the hero is chosen
	deck.visible = tab_name != "HeroTab"
	#cfc.default_button_focus(get_node("%" + tab_name))

func on_button_pressed(button_name:String):
	var action = button_name
	if action.begins_with("aspect_"):
		action = action.replace("aspect_", "")
		set_draft_aspect(action)

func set_draft_aspect(aspect):
	draft_aspect = aspect.to_lower()
	var to_match = "aspect_" + draft_aspect
	for child in aspects_container.get_children():
		if child.name.to_lower() == to_match:
			child.set_pressed_no_signal(true)
		else:
			child.set_pressed_no_signal(false)
	

func resize():
	resize_hero_picture()

func resize_hero_picture():
	var screen_size = get_viewport().size/cfc.screen_scale
	if screen_size.x > 1800:
		hero_picture.rect_min_size = Vector2(300, 419)
	else:		
		hero_picture.rect_min_size = Vector2(150, 200)			
	hero_picture.rect_size = hero_picture.rect_min_size	

var _my_collection = []
func generate_draft_pack():
	if !_my_collection:
		#restrict "teamup" cards to the heroes who can play them
		var all_team_cards = WCUtils.get_team_up_cards().keys()
		var my_team_up_cards = WCUtils.find_team_up_cards_for_hero(hero_id)
		
		#restrict cards with trait restrictions only if my hero or alter_ego has them
		var my_hero_data = cfc.get_card_by_id(hero_id)
		var my_alter_ego_data = cfc.get_alter_ego_data(hero_id)
		
		var collection = DeckEdit.get_card_collection()
		for card_id in collection:
			var card_data = collection[card_id]
			if !card_data.get("faction_code", "") in ["basic", draft_aspect]:
				continue
			#the collection lists alternate art reprints separately (e.g. Energy).
			#Keep only the original, so a card doesn't come up more often
			#because it has several arts
			var family_id = WCUtils.get_card_family_id(card_id)
			if family_id != card_id and collection.has(family_id):
				continue
			if (card_id in all_team_cards) and !(card_id in my_team_up_cards):
				continue
			var trait_constraints = card_data.get("play_only_if_traits", [])
			if trait_constraints:
				var found = false
				for trait in trait_constraints:
					var property = "trait_" + trait
					if my_hero_data.get(property) or my_alter_ego_data.get(property):
						found = true
						break
				if !found:
					continue		
			_my_collection.append(card_id)
	randomize()			
	_my_collection.shuffle()
	
	var result = []
	var i = 0
	var currently_in_deck = deck.get_deck_data()
	#one card per family in a pack: reprints of the same card
	#(e.g. alternate art Energy) are the same card
	var families_in_pack = {}
	while result.size() < cards_per_pack and i < _my_collection.size():
		var card_id = _my_collection[i]
		i += 1
		var family_id = WCUtils.get_card_family_id(card_id)
		if families_in_pack.has(family_id):
			continue
		var card_data = cfc.get_card_by_id(card_id)
		if DeckEdit.can_add_card_to_deck(card_data, currently_in_deck):
			result.append(card_id)
			families_in_pack[family_id] = true
	return result
	

func start_draft():
	select_tab("DraftTab")
	next_draft_step()
	
func add_card_to_deck(card_code):
	var card_data = cfc.get_card_by_id(card_code)
	if card_data.get("is_unique", false):
		_my_collection.erase(card_code)
	deck.add_card(card_code)
	
func next_draft_step():
	var deck_count = deck.count_cards(true)
	card_count.text = tr("LBL_DRAFT_CARDS").format({"n": deck_count})
	if deck_count >= 40:
		select_tab("FinishedTab")
	current_draft_step += 1
	var current_draft_pack = generate_draft_pack()
	draft_cards.init_cards(current_draft_pack)	

func _on_BackButton_pressed():
	gameData.editor_deck_data = {}
	self.queue_free()
	gameData.disconnect_from_network()
	get_tree().change_scene(CFConst.PATH_CUSTOM + 'MainMenu.tscn')



func _on_StartButton_pressed():
	start_draft()


func _on_OptionButton_item_selected(index):
	cards_per_pack_selected(index)

func cards_per_pack_selected(index):
	cards_per_pack = index + 5
	if cards_per_pack > 8:
		draft_cards.set_columns(5)
		draft_cards.set_cards_size(Vector2(220, 300))
	else:
		var cols = (cards_per_pack+1)/2
		draft_cards.set_columns(cols)
		draft_cards.set_cards_size(Vector2(300, 419))

func _on_SimpleCardList_card_clicked(card_code):
	add_card_to_deck(card_code)
	next_draft_step()


func _on_BackToGameButton_pressed():
	deck.save_deck()
	if callback_menu_command:
		#overwrite deck value with draft deck id, to force load it
		#on the next screen
		if callback_menu_command.has("heroes"):
			for hero in callback_menu_command.get("heroes", []):
				if hero["hero_id"] == hero_id:
					hero["deck_id"] = deck_id
					hero["deck_data"] = deck.get_deck_data()
		gameData.menu_command = callback_menu_command
		
		self.queue_free()
		get_tree().change_scene(CFConst.PATH_CUSTOM + 'lobby/TeamSelection.tscn')	

