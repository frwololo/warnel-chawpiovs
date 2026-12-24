# warning-ignore-all:UNUSED_ARGUMENT
# warning-ignore-all:RETURN_VALUE_DISCARDED
class_name HeroDeckSelect
extends MarginContainer

const StatsScreen = preload("res://src/wc/menus/stats/StatsScreen.gd")
const DeckSignature = preload("res://src/wc/log/DeckSignature.gd")
const DeckBuilder = preload("res://src/wc/deckbuilder/DeckBuilder.gd")
const CampaignRules = preload("res://src/wc/campaign/CampaignRules.gd")

var my_owner = 0
var my_index = 0
var hero_id = ""
var deck_id = 0
var decks_data := []
var decks_index := {}

var players_mode = 1

var _needs_refresh = 0
var item_id_to_deck_id = {}
var deck_id_to_item_id = {}
var enable_deck_container = true
#
#shortcuts
# 
onready var playerName := get_node("%PlayerName")
onready var deckSelect := get_node("%DeckSelect")
onready var hero_picture := get_node("%HeroPicture")
onready var hero_picture_12 := get_node("%HeroPictureMode12")
#players_mode 1 and 2: the big hero card; in players_mode 1 its alter-ego
#side to its right, and a stats icon (the hero's stats)
onready var mode12_pictures := get_node("%Mode12Pictures")
onready var alter_ego_picture_12 := get_node("%AlterEgoPictureMode12")
onready var hero_stats_button := get_node("%HeroStats")
#players_mode 1: switches the hero's art between its alternate arts
#(Sets/_alternate_art.json) and back to the normal one
var alt_art_button: TextureButton = null
var _layout_editors := []
onready var lobby = find_parent("TeamSelection")
onready var h_highlights =  get_node("%HorizontalHighlights")
onready var v_highlights =  get_node("%VerticalHighlights")
onready var deck_container:DeckContainer = get_node("%DeckContainer")
onready var deck_select: OptionButton = get_node("%DeckSelect")
onready var campaign_note:Label = get_node("%CampaignNote")
onready var trash_button = get_node("%Trash")
onready var stats_button = get_node("%Stats")

func _ready():
	# Create a Panel and apply a StyleBoxFlat with rounded corners
	var style_box = WCUtils.theme_flatbox_1()
	$PanelContainer.add_stylebox_override("panel", style_box)
	
	var screen_size = get_viewport().size/cfc.screen_scale
	if screen_size.x <= 1800:
		enable_deck_container = false
		deck_container.visible = false
		_on_deck_container_resized(Vector2(0,0))
		
	playerName.connect("item_selected", self, "_on_owner_changed")
	deckSelect.connect("item_selected", self, "_on_deck_changed")
	deck_container.connect("resize_done", self, "_on_deck_container_resized")
	_create_alt_art_button()
	#TEMPORARY: alternate art layout tool, from the Godot editor only
	if OS.has_feature("editor"):
		for picture in [hero_picture_12, alter_ego_picture_12]:
			var layout_editor = load("res://src/wc/lobby/AltArtLayoutEditor.gd").new()
			picture.add_child(layout_editor)
			layout_editor.setup(picture)
			_layout_editors.append(layout_editor)
	gameData.cardImageDownloader.connect("download_complete", self, "_on_alt_art_downloaded")
	_load_players()
	set_players_mode()

func get_hero_id():
	return hero_id	

func set_players_mode(value = 0):
	var previous_value = players_mode
	if value == previous_value:
		return
		
	if value:
		players_mode = value


	display_additional_icons()
		
	if players_mode == 1:
		var source_container = $PanelContainer/Mode234/Row
		var dest_container = $PanelContainer/Mode1	
			
		for c in source_container.get_node("HeroContainer").get_children():
			source_container.get_node("HeroContainer").remove_child(c)
			dest_container.get_node("HeroContainer").add_child(c)		

		if source_container.has_node("DeckContainer"):
			var c = source_container.get_node("DeckContainer") 
			source_container.remove_child(c)
			dest_container.get_node("DeckContainer").add_child(c)
			dest_container.get_node("DeckContainer").rect_min_size = c.rect_min_size			
		
		select_tab("Mode1")
	elif (players_mode > 1):
		var source_container = $PanelContainer/Mode1
		var dest_container = 	$PanelContainer/Mode234/Row
			
		for c in source_container.get_node("HeroContainer").get_children():
			source_container.get_node("HeroContainer").remove_child(c)
			dest_container.get_node("HeroContainer").add_child(c)		

		if source_container.has_node("DeckContainer"):
			var c = source_container.get_node("DeckContainer")
			if c.has_node("DeckContainer"):
				var gc = c.get_node("DeckContainer")
				c.remove_child(gc)
				dest_container.add_child(gc)			
		

		select_tab("Mode234")	


	
	if players_mode in [1, 2]:
		mode12_pictures.visible = true
		hero_picture.visible = false
	else:
		mode12_pictures.visible = false
		hero_picture.visible = true	
		resize_hero_picture()	
	_update_mode1_extras()
	_place_campaign_note()

	if deck_id:
		#Refresh everything
		#aggressive but ensures proper size
		load_deck_contents(decks_index.get(deck_id, {}))
	resize()

func select_tab(tab_name):
	for tab in $PanelContainer.get_children():
		tab.visible = false

	get_node("%" + tab_name).visible = true
	#cfc.default_button_focus(get_node("%" + tab_name))


func _on_deck_container_resized(new_size):
	if !enable_deck_container:
		new_size = Vector2(0, 0)
	rect_min_size = Vector2(0,0)
	rect_size = Vector2(0,0)
	var target_size_x = 0
	var target_size_y = 0
	match players_mode:
		1:
			target_size_x = new_size.x
			target_size_y = hero_picture_12.rect_size.y  + new_size.y
			var _tmp =1
		2:
			target_size_x = hero_picture_12.rect_size.x + 20 + new_size.x
			target_size_y = hero_picture_12.rect_size.y 		
		_:
			target_size_x = hero_picture.rect_size.x + 20 + new_size.x
			target_size_y = hero_picture.rect_size.y
	
	if target_size_x:
		$PanelContainer.rect_min_size.x = target_size_x 
		$PanelContainer.rect_size.x = $PanelContainer.rect_min_size.x
		$PanelContainer/Mode1/DeckContainer.rect_min_size.x =new_size.x 
		$PanelContainer/Mode1/DeckContainer.rect_size.x = new_size.x
	if target_size_y:
		$PanelContainer.rect_min_size.y = target_size_y 
		$PanelContainer.rect_size.y = $PanelContainer.rect_min_size.y
		$PanelContainer/Mode1/DeckContainer.rect_min_size.y = new_size.y
		$PanelContainer/Mode1/DeckContainer.rect_size.y = new_size.y 
	var _tmp = $PanelContainer.rect_size
	var _tmp1 = 1		

func resize_hero_picture():
	var screen_size = get_viewport().size/cfc.screen_scale
	if screen_size.x > 1800:
		hero_picture.rect_min_size = Vector2(140, 200)
		if players_mode == 4:
			hero_picture.rect_min_size = Vector2(100, 150)
	else:		
		hero_picture.rect_min_size = Vector2(100, 100)
		if players_mode == 4:
			hero_picture.rect_min_size = Vector2(70, 70)				
	hero_picture.rect_size = hero_picture.rect_min_size	
	
func resize():
	var screen_size = get_viewport().size/cfc.screen_scale
	if screen_size.x > 1800:
		hero_picture_12.rect_min_size = Vector2(300, 300)
	else:		
		hero_picture_12.rect_min_size = Vector2(200, 200)
		playerName.clip_text = true
	
	resize_hero_picture()
	hero_picture_12.rect_size = hero_picture_12.rect_min_size	
	alter_ego_picture_12.rect_min_size = hero_picture_12.rect_min_size
	alter_ego_picture_12.rect_size = hero_picture_12.rect_min_size
	h_highlights.rect_min_size = hero_picture.rect_min_size
	v_highlights.rect_min_size = hero_picture.rect_min_size
	h_highlights.rect_size = hero_picture.rect_size
	v_highlights.rect_size = hero_picture.rect_size	
	
func set_idx(idx):
	my_index = idx
	
func _load_players():
	var players:Dictionary = gameData.network_players
	for player in players:
		playerName.add_item(players[player].name, players[player].id)
	set_owner(1)
	if (not cfc.is_game_master()):
		playerName.set_disabled(true)
	if (players.size() < 2):
		playerName.hide()

func _toggle_gui():
	var my_owner_network_id = gameData.get_player_by_index(my_owner).network_id
	if (cfc.get_network_unique_id() == my_owner_network_id) :
		deckSelect.set_disabled(false)
	else:
		deckSelect.set_disabled(true)	
	
func set_owner (id):
	var playerSelector:OptionButton = get_node("%PlayerName")
	playerSelector.select(playerSelector.get_item_index(id))
	my_owner = id
	_toggle_gui()
		
func _on_deck_changed(index):
	var my_owner_network_id = gameData.get_player_by_index(my_owner).network_id
	var new_deck_id = item_id_to_deck_id.get(deckSelect.get_item_id(index))	
	
	trash_button.visible = false
	stats_button.visible = false
	
	#the menu's commands (a deck id can be a string too: "base_<hero>")
	if typeof(new_deck_id) == TYPE_STRING and !decks_index.has(new_deck_id):
		match new_deck_id:
			"__dl__":
				lobby.display_download_menu()
				deck_select.select(0)
				return
			"__edit__":
				get_tree().current_scene.queue_free()	
				gameData.disconnect_from_network()
				gameData.editor_deck_data = deck_container.original_deck_data
				get_tree().change_scene(CFConst.PATH_CUSTOM + 'deckbuilder/DeckEdit.tscn')
				return	
			"__create__":
				get_tree().current_scene.queue_free()	
				gameData.disconnect_from_network()
				gameData.menu_command = {
					"page": "create_deck",
					"hero_id": self.hero_id
				}
				get_tree().change_scene(CFConst.PATH_CUSTOM + 'deckbuilder/DeckManagement.tscn')
				return
			"__draft__":
				#TODO will need to return to this page somehow
				get_tree().current_scene.queue_free()	
				gameData.disconnect_from_network()
				gameData.menu_command = {
					"hero_id": self.hero_id,
					"callback":lobby.get_menu_command_callback_data()
				}
				get_tree().change_scene(CFConst.PATH_CUSTOM + 'deckbuilder/Drafter.tscn')
				return				
		return

	var deck_data = decks_index[new_deck_id]		
	#the owner asks the host for this deck. Not while a list is being
	#rebuilt (state received from the host, or decks refreshed): the
	#selection there isn't a choice of the player
	if (cfc.get_network_unique_id() == my_owner_network_id) and can_send_requests():
		lobby.deck_changed(deck_data, my_index )
	deck_id = new_deck_id
	load_deck_contents(deck_data)

	display_additional_icons()

func display_additional_icons():
	#show additional managemet/stats icons when only one hero displayed
	if is_mine() and (players_mode == 1) and deck_id:
		trash_button.visible = true
		stats_button.visible = true
	else:
		trash_button.visible = false
		stats_button.visible = false		

var _requests_disabled := 0
func can_send_requests() -> bool:
	if _requests_disabled:
		return false
	if lobby and lobby.is_applying_state():
		return false
	return true

func is_mine() -> bool:
	var owner_player = gameData.get_player_by_index(my_owner) if gameData.id_to_network_id.has(my_owner) else null
	return owner_player != null and owner_player.network_id == cfc.get_network_unique_id()


#deletes the selected deck, once confirmed (DeckBuilder)
func delete_current_deck():
	if !deck_id or !decks_index.has(deck_id):
		return
	var dialog = DeckBuilder.ask_delete_deck(self, deck_id)
	if dialog:
		dialog.connect("deck_deleted", self, "_on_deck_deleted")

#the deck is gone: the hero's decks listed again, without it (the first one
#is selected, and sent to the host as the player's choice)
func _on_deck_deleted(_deleted_deck_id):
	decks_data = []
	load_hero(hero_id)

func show_current_deck_stats():
	var deck_data = decks_index[deck_id]	
	var signature = DeckSignature.compute(deck_data.slots, hero_id, cfc.duplicates)
	StatsScreen.open_over(self, "deck", signature)   # or "hero", "villain", "scenario"
	pass

#displays a slot of the team state (TeamSelection.apply_team_state): its
#hero, the decks listed (decks_list) and the chosen deck. Sends nothing
func show_hero_deck(_hero_id, deck_data, decks_list):
	_requests_disabled += 1
	load_hero(_hero_id, decks_list)
	if _hero_id and deck_data:
		select_deck(deck_data.get("id"))
	elif !_hero_id:
		deck_id = 0
	_requests_disabled -= 1

func select_deck(_deck_id):
	if !deck_id_to_item_id.has(_deck_id):
		return
	deckSelect.select(deckSelect.get_item_index(deck_id_to_item_id[_deck_id]))
	deck_id = _deck_id
	load_deck_contents(decks_index[_deck_id])

func reset_deck_contents():
	decks_data = []
	deck_container.reset()
	campaign_note.visible = false


func load_deck_contents(deck_info):
	reset_deck_contents()
	var settings = 	{
			"show_hero": false,
			"show_headers": false,
			"show_deck_info": false,
			"scrollable" :false,
			"can_add_cards": false,
			"columns": 6,
			"max_size_x": 1200 * cfc.hardcoded_positions_modifier.x,
			"max_size_y": 600	* cfc.hardcoded_positions_modifier.y		
	}
	match players_mode:
		1:
			pass
		2:
			settings["columns"] = 7
			settings["margin_top"] = 10
			settings["margin_left"] = -25
			settings["max_size_x"] = 850 * cfc.hardcoded_positions_modifier.x
			settings["max_size_y"] = (hero_picture_12.rect_min_size.y + 300) * cfc.hardcoded_positions_modifier.y			
		_:
			settings["columns"] = 9
			settings["max_size_x"] = 800 * cfc.hardcoded_positions_modifier.x
			settings["max_size_y"] = (hero_picture.rect_min_size.y + 50) * cfc.hardcoded_positions_modifier.y

			
	deck_container.setup(settings)
	#campaign: the deck with the cards the campaign added (rewards), without
	#those it took away (allies in Hydra Prison). The deck itself is
	#unchanged (edit, save)
	var shown = _campaign_deck(deck_info)
	if enable_deck_container:
		deck_container.load_cards(shown)
		deck_container.original_deck_data = deck_info

#the campaign note: under the hero in the 1 hero layout (room to spare
#there), across the whole component (hero and deck) in the others
func _place_campaign_note():
	var note_parent = $PanelContainer/Mode1/HeroContainer if players_mode == 1 else $PanelContainer/Mode234
	if campaign_note.get_parent() != note_parent:
		campaign_note.get_parent().remove_child(campaign_note)
		note_parent.add_child(campaign_note)
	campaign_note.rect_min_size.x = 140 if players_mode == 1 else 0

#the campaign's copy of the deck, and a note saying how it differs
func _campaign_deck(deck_info):
	campaign_note.visible = false
	if typeof(deck_info) != TYPE_DICTIONARY or !lobby or !lobby.has_method("campaign_state_for_decks"):
		return deck_info
	var copy = CampaignRules.campaign_deck(lobby.campaign_state_for_decks(), my_index, deck_info)
	var lines = []
	if copy["added"]:
		lines.append(tr("LBL_ADDED_BY_CAMPAIGN").format({"cards": _card_names(copy["added"])}))
	if copy["removed"]:
		lines.append(tr("LBL_REMOVED_BY_CAMPAIGN").format({"cards": _card_names(copy["removed"])}))
	if !lines:
		return deck_info
	campaign_note.text = PoolStringArray(lines).join("\n")
	campaign_note.visible = true
	return copy["deck_data"]

static func _card_names(card_ids: Array) -> String:
	var names = []
	for card_id in card_ids:
		names.append(cfc.get_card_name_by_id(card_id))
	return PoolStringArray(names).join(", ")

#deck change notification from a remote caller
func set_deck (deck_data, caller_id):
	var _deck_id = deck_data.id
	var index = deck_id_to_item_id.get(_deck_id, -1)
	if index <0: #deck doesn't exist on my side, I need to download it
		_needs_refresh = _deck_id
		print_debug("requesting deck download for " + str(_deck_id))		
		lobby.request_deck_data(caller_id, _deck_id)

	else:
		deckSelect.select(index)
		deck_id = _deck_id

func refresh_decks(new_decks_data = {}):
	#keep the currently selected index in tmp variable,
	#unless it was previsouly set during a download request
	if !_needs_refresh:
		var item_id = deckSelect.get_item_id(deckSelect.get_selected())
		_needs_refresh = item_id_to_deck_id.get(item_id, 0)

	#reload our hero to refresh the deck list (load_hero selects the last
	#used deck: not a choice to send)
	_requests_disabled += 1
	load_hero(hero_id, new_decks_data)

	#set the correct selected item again
	if deck_id_to_item_id.has(_needs_refresh):
		var index = deckSelect.get_item_index(deck_id_to_item_id.get(_needs_refresh))
		deckSelect.select(index)
	print_debug("received download for " + str(_needs_refresh))	
	_needs_refresh = 0
	_requests_disabled -= 1
	#the deck actually selected
	if deckSelect.selected >= 0:
		_on_deck_changed(deckSelect.selected)
	
func _on_owner_changed(index):
	if cfc.is_game_master():
		#item_selected passes the position of the item in the list. Items were
		#added with the player's index (1 indexed) as their id (_load_players),
		#in the order of gameData.network_players, which isn't necessarily the
		#order of player indexes: the id is the player
		var player_index = playerName.get_item_id(index)
		my_owner = player_index
		_toggle_gui()
		#owner_changed takes the 0 indexed player
		lobby.owner_changed(player_index - 1, my_index)

func card_image_download_complete(card_id):
	if card_id != hero_id:
		return
	reload_texture()

func reload_texture(callback_owner = null):
	if !hero_id:
		return
	var imgtex = cfc.get_hero_portrait(hero_id, callback_owner)
	if (imgtex and cfc.idx_hero_to_deck_ids[hero_id]):	
		hero_picture.texture = imgtex

		var filename = cfc.get_img_filename(hero_id)	
		var new_img = WCUtils.load_img(filename)
		if new_img:
			var imgtex2 = ImageTexture.new()
			imgtex2.create_from_image(new_img)	
			hero_picture_12.texture = imgtex2
			#hero_picture_12.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
			# In case the generic art has been modulated, we switch it back to normal colour
			hero_picture_12.self_modulate = Color(1,1,1)
		else:
			var fallback_texture = cfc.fallback_hero_card_texture(hero_id)
			hero_picture_12.texture = fallback_texture
		alter_ego_picture_12.texture = _alter_ego_texture()
		
		resize()
	else:
		hero_picture.texture = null	
		hero_picture_12.texture = null	
		alter_ego_picture_12.texture = null
	_update_mode1_extras()
	if _layout_editors:
		_layout_editors[0].refresh(hero_id)
		_layout_editors[1].refresh(_alter_ego_id())

#the hero card's other side (its alter-ego), the whole card as for the hero
func _alter_ego_texture() -> Texture:
	var card_data = cfc.get_card_by_id(hero_id) if hero_id else null
	var alter_ego_id = str(card_data.get("linked_to_code", "")) if card_data else ""
	if !alter_ego_id:
		return null
	var new_img = WCUtils.load_img(cfc.get_img_filename(alter_ego_id))
	if !new_img:
		return cfc.fallback_hero_card_texture(alter_ego_id)
	var texture = ImageTexture.new()
	texture.create_from_image(new_img)
	return texture

#players_mode 1 only: the alter-ego side and the hero's stats icon
func _update_mode1_extras() -> void:
	var mode1 = players_mode == 1 and hero_id
	alter_ego_picture_12.visible = mode1 and alter_ego_picture_12.texture != null
	hero_stats_button.visible = mode1
	_update_alt_art_button()
		
func load_hero(_hero_id, _decks_data = []):
	hero_id = _hero_id
	
	reset_deck_contents()
	deck_select.clear()
	decks_index = {}
	
	var last_deck_id = 0 	
	if _decks_data:
		decks_data = _decks_data.duplicate(true)
	if (hero_id):
		if !decks_data:
			decks_data = cfc.get_deck_data_for_hero(hero_id)
		reload_texture(self)
		#its alternate arts first in the download queue
		gameData.cardImageDownloader.add_alt_arts(hero_id, true)
		for card_id in _identity_ids():
			if card_id != hero_id:
				gameData.cardImageDownloader.add_alt_arts(card_id, true)
		last_deck_id = load_last_used_deck(hero_id)
	if (decks_data):	
		var current_idx = 0
		item_id_to_deck_id = {}
		deck_id_to_item_id = {}
		var hero_name = cfc.get_card_name_by_id(hero_id)		
		for deck_data in decks_data:
			var deck_name: String = deck_data.get("name", "NO NAME")
			deck_name = deck_name.replacen(hero_name, "").trim_prefix(" ")
			deck_name = deck_name.trim_prefix("- ")
			decks_index[deck_data.id] = deck_data
			item_id_to_deck_id[current_idx] = deck_data.id
			deck_id_to_item_id[deck_data.id] = current_idx
			deck_select.add_item(deck_name, current_idx)
			if str(deck_data.id) == str(last_deck_id):
				deck_select.select(deck_select.get_item_count() -1)
			current_idx += 1
		
		var additional_entries = {
			"__dl__" : "...MarvelCDB Download",
			"__edit__": "...Edit this Deck",
			"__create__": "...Create a new deck for " + hero_name,
			"__draft__": "...Draft a deck for " + hero_name
			}
		for key in additional_entries:
			deck_select.add_item(additional_entries[key], current_idx)
			item_id_to_deck_id[current_idx] = key 
			deck_id_to_item_id[key] = current_idx
			current_idx += 1				
		#force refresh of selected data	
		_on_deck_changed(deckSelect.selected)		
	else:
		hero_picture.texture = null	
		hero_picture_12.texture = null
		alter_ego_picture_12.texture = null
	_update_mode1_extras()


func load_last_used_deck(my_hero_id):
	var last_deck_used = cfc.game_settings.get("last_deck", {})	
	return last_deck_used.get(my_hero_id, 0)

func gain_focus():
	if gamepadHandler.is_mouse_input():
		return
		
	var v = $Panel/VerticalHighlights
	v.visible = true
	var h = $Panel/HorizontalHighlights
	h.visible = true
	match players_mode:
		1, 2:
			h.rect_size = hero_picture_12.rect_size
			#$HorizontalHighlights.rect_position = rect_position
			v.rect_size = hero_picture_12.rect_size				
		_:
			h.rect_size = hero_picture.rect_size
			#$HorizontalHighlights.rect_position = rect_position
			v.rect_size = hero_picture.rect_size	
	
func lose_focus():
	var v = v_highlights
	var h = h_highlights	
	v.visible = false
	h.visible = false
	


func _on_HeroPicture_focus_entered():
	gain_focus()


func _on_HeroPicture_focus_exited():
	lose_focus()


func _on_HeroPicture_gui_input(event):
	if event is InputEventMouseButton: 
		if event.button_index == BUTTON_LEFT and event.pressed:
			#Tell the server I don't want this hero
			lobby.request_release_hero_slot(hero_id)
	elif event is InputEvent:
		if event.is_action_pressed("ui_accept"):	
			#Tell the server I don't want this hero
			lobby.request_release_hero_slot(hero_id)


func _on_HeroPictureMode12_focus_entered():
	gain_focus()


func _on_HeroPictureMode12_focus_exited():
	lose_focus()


func _on_HeroPictureMode12_gui_input(event):
	_on_HeroPicture_gui_input(event)

func _on_Trash_pressed():
	delete_current_deck()

func _on_Stats_pressed():
	show_current_deck_stats()

#the hero's stats (all its decks; a reprint's stats are its original's)
func _create_alt_art_button() -> void:
	alt_art_button = TextureButton.new()
	alt_art_button.name = "AltArt"
	for property in ["texture_normal", "texture_hover"]:
		var icon = "res://assets/icons/alt_art%s.png" % ("" if property == "texture_normal" else "_hover")
		if !ResourceLoader.exists(icon):
			icon = "res://assets/icons/stats%s.png" % ("" if property == "texture_normal" else "_hover")
		alt_art_button.set(property, load(icon))
	alt_art_button.expand = true
	alt_art_button.stretch_mode = TextureButton.STRETCH_KEEP_ASPECT_CENTERED
	alt_art_button.rect_min_size = hero_stats_button.rect_min_size
	alt_art_button.rect_position = hero_stats_button.rect_position + Vector2(0, hero_stats_button.rect_size.y + 4)
	alt_art_button.rect_size = hero_stats_button.rect_size
	alt_art_button.visible = false
	alt_art_button.connect("pressed", self, "_on_AltArt_pressed")
	mode12_pictures.add_child(alt_art_button)

func _alter_ego_id() -> String:
	var card_data = cfc.get_card_by_id(hero_id) if hero_id else null
	return str(card_data.get("linked_to_code", "")) if card_data else ""

func _update_alt_art_button() -> void:
	if !alt_art_button:
		return
	var arts = cfc.get_available_alt_arts(hero_id) if hero_id else []
	var shown = players_mode == 1 and !arts.empty()
	alt_art_button.visible = shown
	if shown:
		var current = cfc.get_selected_alt_art(hero_id)
		if !(current in arts):
			current = "" #chosen in another language: the normal art is shown
		alt_art_button.hint_tooltip = current if current else tr("TIP_NORMAL_ART")

#all the hero and alter-ego cards of the hero's set (card_set_code): its
#alter-ego, and the other levels of a hero with several (Ironheart)
func _identity_ids() -> Array:
	var card_data = cfc.get_card_by_id(hero_id) if hero_id else null
	var set_code = card_data.get("card_set_code", "") if card_data else ""
	if !set_code:
		return [str(hero_id)] if card_data else []
	var result = []
	for card_id in cfc.card_definitions:
		var card = cfc.card_definitions[card_id]
		if card.get("card_set_code", "") == set_code and card.get("type_code", "") in ["hero", "alter_ego"]:
			result.append(str(card_id))
	return result

#next alternate art of the hero (normal art after the last one); its other
#hero and alter-ego cards (_identity_ids) get the art of the same name if
#they have it, else their normal art
func _on_AltArt_pressed():
	if !hero_id:
		return
	var arts = [""] + cfc.get_available_alt_arts(hero_id)
	#an art chosen in another language isn't shown (normal art): next is the first art
	var idx = max(0, arts.find(cfc.get_selected_alt_art(hero_id)))
	var next_art = arts[(idx + 1) % arts.size()]
	for card_id in _identity_ids():
		var same = next_art if (next_art and next_art in cfc.get_available_alt_arts(card_id)) else ""
		cfc.set_selected_alt_art(card_id, same)
	reload_texture()

func _on_alt_art_downloaded(card_id) -> void:
	if hero_id and (card_id == hero_id or card_id == _alter_ego_id()):
		_update_alt_art_button()

func _on_HeroStats_pressed():
	if !hero_id:
		return
	StatsScreen.open_over(self, "hero", DeckSignature.original_id(str(hero_id), cfc.duplicates))

