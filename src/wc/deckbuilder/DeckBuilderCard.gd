class_name DeckBuilderCard
extends WCCard

const _QUANTITY_SCENE_FILE = CFConst.PATH_CUSTOM + "deckbuilder/CardQuantity.tscn"
const _QUANTITY_SCENE = preload(_QUANTITY_SCENE_FILE)

signal quantity_changed(card, before, after)

var main_scene
var quantity_scene = null
var quantity = 0
var deck_edit_hero_id = ""
var enforce_rules = true
var compress_height = false


const QTY_DISPLAY_POS = Vector2(130, 30)
const QTY_DISPLAY_POS_SMALL = Vector2(130, 5)	
const QTY_EDIT_POS = Vector2(10, 30)
const ALT_ART_SIZE = Vector2(16, 16)
const ALT_ART_MARGIN = 3.0
const ALT_ART_BACKGROUND = Color(0, 0, 0, 0.6)

#alternate art button (deck cards only, DeckEdit.add_card_to_deck_container),
#in the card's top-right corner on a dark background: cycles through the
#card's arts, see get_art_options
var alt_art_button: TextureButton = null
var alt_art_box: ColorRect = null

func enforce_deckbuilding_rules(value):
	enforce_rules = value
	if quantity_scene:
		quantity_scene.refresh()

func set_deck_hero_id(hero_id):
	deck_edit_hero_id = hero_id

func set_main_scene(object):
	main_scene = object

func get_quantity():
	return quantity

func activate_quantity_editor():
	init_quantity_scene()
	quantity_scene.edit_mode()
	quantity_scene.rect_position = QTY_EDIT_POS 

func deactivate_quantity_editor():
	if !quantity_scene:
		return
	
	if quantity < 2:
		quantity_scene.queue_free()
		quantity_scene = null
		return
		
	quantity_scene.display_mode()
	quantity_scene.rect_position = QTY_DISPLAY_POS
	if compress_height:
		quantity_scene.rect_position = QTY_DISPLAY_POS_SMALL
	
func set_target_position(next_position):
	_set_target_position(next_position)
	if !position:
		position = _target_position
	_add_tween_position(position, _target_position,
						to_container_tween_duration, Tween.TRANS_SINE, Tween.EASE_IN_OUT)
	$Tween.start()

func can_add_card_to_deck():
	return main_scene.can_add_card(self)	
	
func set_quantity(new_quantity):
	var before = quantity
	quantity = new_quantity
	if quantity > 1:
		init_quantity_scene()
	if before != quantity:
		emit_signal("quantity_changed", self , before, quantity)

func init_quantity_scene():
	if not quantity_scene:
		quantity_scene = _QUANTITY_SCENE.instance()
		add_child(quantity_scene)
		quantity_scene.rect_position = QTY_DISPLAY_POS
		if compress_height:
			quantity_scene.rect_position = QTY_DISPLAY_POS_SMALL			
		quantity_scene.rect_scale = Vector2(0.7, 0.7)
	quantity_scene.set_quantity(quantity)		

func set_compress_height(value:bool):
	compress_height = value	
	if quantity_scene:
		quantity_scene.rect_position = QTY_DISPLAY_POS
		if compress_height:
			quantity_scene.rect_position = QTY_DISPLAY_POS_SMALL	

func gain_focus():
	main_scene.show_preview(self)
	
func lose_focus():
	main_scene.hide_preview(self)

func get_property(property: String, default = null, _force_alterant_check = false):
	return properties.get(property, default)

func _class_specific_ready():
	._class_specific_ready()
	for container in [self, self._control]:
		for child in container.get_children():
			if child as TargetingArrow:
				child.queue_free()
				targeting_arrow = null
			elif child as TokenDrawer:
				child.queue_free()
				tokens = null
			elif child as SideIcons:
				child.queue_free()
				side_icons = null				

func _on_Card_gui_input(event) -> void:
	if event is InputEventMouseButton:	
		# because of https://github.com/godotengine/godot/issues/44138
		# we need to double check that the card which is receiving the
		# gui input, is actually the one with the highest index.
		# We use our mouse pointer which is tracking this info.
#		if main_scene.mouse_pointer.current_focused_card \
#				and self != main_scene.mouse_pointer.current_focused_card:
#			main_scene.mouse_pointer.current_focused_card._on_Card_gui_input(event)
#			return
		
		# If the player left clicks, we need to see if it's a double-click
		# or a long click
		if event.is_pressed() and event.get_button_index() == 1 :
			main_scene.card_clicked(self)	
			

#the arts a deck card can cycle through, as [card id, alternate art name]
#("" for the card's normal art):
# - the card's ids: its normal one, and the duplicates with "alternate_art"
#   (cfc.reverse_duplicates of the card it duplicates, or of itself). For a
#   card that is itself an alternate art, its normal one is the first card
#   of that family without "alternate_art"
# - for each id, its alternate arts (Sets/_alternate_art.json) on disk
func get_art_options() -> Array:
	var card_id = str(canonical_id)
	var root = str(cfc.duplicates.get(card_id, card_id))
	var family = [root] + cfc.reverse_duplicates.get(root, [])
	var normal_id = card_id
	if _is_alternate_art_id(card_id):
		for id in family:
			if !_is_alternate_art_id(id):
				normal_id = str(id)
				break
	var ids = [normal_id]
	for id in family:
		if _is_alternate_art_id(id) and !(str(id) in ids):
			ids.append(str(id))
	if !(card_id in ids):
		ids.append(card_id)
	var options = []
	for id in ids:
		options.append([id, ""])
		for art_name in cfc.get_available_alt_arts(id):
			options.append([id, art_name])
	return options

func _is_alternate_art_id(id) -> bool:
	var card = cfc.get_card_by_id(id)
	return card != null and card.get("alternate_art", false)

func enable_alt_art() -> void:
	gameData.cardImageDownloader.add_alt_arts(canonical_id, true)
	if !alt_art_button:
		alt_art_box = ColorRect.new()
		alt_art_box.name = "AltArtBox"
		alt_art_box.color = ALT_ART_BACKGROUND
		alt_art_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var box_size = ALT_ART_SIZE + Vector2(ALT_ART_MARGIN, ALT_ART_MARGIN) * 2
		alt_art_box.rect_size = box_size
		alt_art_button = TextureButton.new()
		alt_art_button.name = "AltArt"
		alt_art_button.texture_normal = load("res://assets/icons/alt_art.png")
		alt_art_button.texture_hover = load("res://assets/icons/alt_art_hover.png")
		alt_art_button.expand = true
		alt_art_button.stretch_mode = TextureButton.STRETCH_KEEP_ASPECT_CENTERED
		alt_art_button.rect_min_size = ALT_ART_SIZE
		alt_art_button.rect_size = ALT_ART_SIZE
		alt_art_button.rect_position = Vector2(ALT_ART_MARGIN, ALT_ART_MARGIN)
		alt_art_button.connect("pressed", self, "_on_alt_art_pressed")
		alt_art_box.add_child(alt_art_button)
		add_child(alt_art_box)
		_control.connect("resized", self, "_place_alt_art_box")
		gameData.cardImageDownloader.connect("download_complete", self, "_on_alt_art_downloaded")
	refresh_alt_art_button()

func refresh_alt_art_button() -> void:
	if !alt_art_button:
		return
	var options = get_art_options()
	_place_alt_art_box()
	alt_art_box.visible = options.size() > 1
	if alt_art_box.visible:
		var current = options[_current_art_index(options)]
		alt_art_button.hint_tooltip = current[1] if current[1] else tr("TIP_NORMAL_ART")

#an art chosen in another language isn't shown: the card's normal art
func _current_art_index(options: Array) -> int:
	var card_id = str(canonical_id)
	var idx = options.find([card_id, cfc.get_selected_alt_art(card_id)])
	if idx < 0:
		idx = options.find([card_id, ""])
	return int(max(0, idx))

#next art: an alternate art of the same id is saved in the settings (as for
#heroes), another id replaces the card in the deck (DeckEdit)
func _on_alt_art_pressed() -> void:
	var options = get_art_options()
	if options.size() < 2:
		return
	var next = options[(_current_art_index(options) + 1) % options.size()]
	cfc.set_selected_alt_art(next[0], next[1])
	if next[0] != str(canonical_id):
		main_scene.change_deck_card_id(self, next[0])
		return
	set_card_art(true)
	refresh_alt_art_button()
	main_scene.show_preview(self)

func _on_alt_art_downloaded(_card_id) -> void:
	refresh_alt_art_button()

#top-right corner of the card as drawn: card_size, not CARD_SIZE (a deck
#card can be drawn smaller than its canonical size)
func _place_alt_art_box() -> void:
	if alt_art_box:
		alt_art_box.rect_position = Vector2(card_size.x - alt_art_box.rect_size.x - 4, 4)

#shows the texture of the card it replaces (DeckEdit.change_deck_card_id),
#then its own art: CardFront plays the art transition between the two
func transition_art_from(texture: Texture) -> void:
	if !card_front or !texture:
		return
	card_front.art.texture = texture
	set_card_art(true)
