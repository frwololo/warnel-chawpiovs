# Card Gaming Framework Control Singleton
#
# Add it to your autoloads with the name 'cfc'
class_name CFControlExtended
extends CFControl

#cache variables
var all_loaded := false
var known_types : Dictionary
var next_scene_params : Dictionary
var lowercase_card_name_to_name : Dictionary
var shortname_to_name : Dictionary
var subname_to_name: Dictionary
var idx_hero_to_deck_ids : Dictionary
var hero_ids: Dictionary
var box_contents_by_name: Dictionary
var all_traits: Dictionary = {}
var duplicates: Dictionary = {}
var reverse_duplicates: Dictionary = {}

var obligations : Dictionary
var schemes: Dictionary 
var modular_encounters: Dictionary = {}
var standard_encounters: Dictionary = {}
var expert_encounters: Dictionary = {}
var cards_by_set: Dictionary
#"Linked" keyword
var cards_linked_to: Dictionary = {}
var nemesis: Dictionary

#Hero deck data identified by integer id (marvelcdb id)
var deck_definitions : Dictionary
var res_deck_ids: Dictionary

var _ongoing_processes:= {}
var _total_cards:int = 0
var _cards_loaded: int = 0

var card_translations = {}

var _card_texture_cache:= {}
var _cropped_texture_cache:= {}
var _full_texture_cache:= {}
var fonts = {}
#var focused_shader = null

#performance check data
var ping_data: = {}
var last_ping_time:= 0
var fps = 0
var low_fps = false
var low_fps_counts = 0

#a variable used to compare the scale of the screen to a 1920*1080 screen
var screen_scale = Vector2(1.0, 1.0)
var hardcoded_positions_modifier = Vector2(1.0, 1.0)
var screen_resolution = Vector2(1920, 1080)

var TEXT_BOX_KEYWORDS

var _debug_yielded:= {}
var _debug_yielded_id:= 0

#parallel test suite runs (command line options), see TestShards.gd
const TestShardsScript = preload("res://src/wc/data/TestShards.gd")
var _test_shards = null
func get_test_shards():
	if !_test_shards:
		_test_shards = TestShardsScript.new()
		_test_shards.name = "TestShards"
		call_deferred("add_child", _test_shards)
	return _test_shards

#a test suite worker instance never writes shared files (caches, settings)
func is_test_worker() -> bool:
	return get_test_shards().is_worker()

# warning-ignore:unused_signal
signal json_parse_error(msg)

signal locale_changed(new_locale)

func _ready():
	TEXT_BOX_KEYWORDS = CFConst.AUTO_KEYWORDS.keys() + CFConst.MORE_KEYWORDS.keys() + CFConst.EXTRA_TEXT_BOX_KEYWORDS
	resize()
	scale_grids()
	
	
#workers of a parallel test run share the settings file: never write it
func save_settings():
	if is_test_worker():
		return
	.save_settings()

func get_internal_setting(value):
	return CFConst.PER_OS_INTERNAL_SETTINGS.get(OS.get_name(), {}).get(value, false)		

var _display_size = null
func get_display_size():
	if !_display_size: 
		var width = ProjectSettings.get("display/window/size/width")
		var height = ProjectSettings.get("display/window/size/height")			
		_display_size = Vector2(width, height)
	return _display_size
	
func resize():
	screen_resolution = get_viewport().size

	screen_scale = screen_resolution / get_display_size()
	
	#some constants are defined with a 1920*1080 screen in mind. This accodmodates for this use case in case 
	#the project is set to a different resolution
	hardcoded_positions_modifier = 	 get_display_size() / Vector2(1920, 1080)	
	var _tmp = 1

func _on_viewport_resized():
	resize()
	._on_viewport_resized()	

func scale_grids():
	var scale = hardcoded_positions_modifier.x
	for config in [CFConst.GRID_SETUP, CFConst.HERO_GRID_SETUP]:
		for grid_name in config:
			var grid_info = config[grid_name]
			for key in ["x", "y", "scale"]:
				if grid_info.has(key):
					grid_info[key] = grid_info[key]* scale
				else:
					match key:
						"scale":
							grid_info[key] = scale 					
	scale_grid_layout_recursive(CFConst.HERO_GRID_LAYOUT)

func scale_grid_layout_recursive(config):
	var scale = hardcoded_positions_modifier.x
	match typeof(config):
		TYPE_DICTIONARY:
			if !config.has("scale"):
				if config.get("type", "") in ["grid", "pile"]:
					config["scale"] = 1.0
			for k in config:
				if k in ["x", "y", "scale", "max_width", "max_height"]:
					config[k] = config[k] * scale
				else:
					scale_grid_layout_recursive(config[k])
		TYPE_ARRAY:
			for v in config:
				scale_grid_layout_recursive(v)
		_:
			pass

	
	#todo reorganizers?

func invalidate_texture_cache(id_or_filename):
	var filename = id_or_filename
	if get_card_by_id(id_or_filename):
		filename = get_img_filename(id_or_filename)
	_card_texture_cache.erase(filename)
	
func get_card_texture(card, force_if_facedown: = true):
	var filename = card.get_art_filename(force_if_facedown)
	return get_external_texture(filename)
	
func get_external_texture(filename):
	if !_card_texture_cache.has(filename):
		_card_texture_cache[filename] = get_external_texture_no_cache(filename)
	return _card_texture_cache[filename]

func get_external_texture_no_cache(filename):	
	var new_img = WCUtils.load_img(filename)
	if not new_img:
		return	null

	var imgtex = ImageTexture.new()	
	imgtex.create_from_image(new_img)	
	return imgtex

func get_cropped_card_texture(card, force_if_facedown: = true, force_cache_reset = false):
	var filename = card.get_art_filename(force_if_facedown)
	if force_cache_reset or !_cropped_texture_cache.has(filename):
		_cropped_texture_cache[filename] = get_cropped_card_texture_no_cache(card, filename)
	return _cropped_texture_cache[filename]

func get_cropped_card_texture_no_cache(card, filename):
	var new_img = WCUtils.load_img(filename)
	if not new_img:
		return	null

	var type_code = card.get_property("type_code", 0)
	
	if card._horizontal:
		new_img = WCUtils.rotate_90(new_img)	
		
	var imgtex = ImageTexture.new()
	
	imgtex.create_from_image(new_img)	
	var width = imgtex.get_width()
	var height = imgtex.get_height()	
	var region := Rect2(0, 0, width, width)
	if card._horizontal:
		match type_code:
			"main_scheme":
				region = Rect2(width/2,0, width/2, height)
			_:
				region = Rect2(0, 0, height, height)
	var texture = _get_cropped_texture(imgtex, region)	
	return texture

#the whole card image, landscape for a horizontal card (its image is stored
#portrait: rotated as in get_cropped_card_texture_no_cache)
func get_full_card_texture(card, force_if_facedown: = true, force_cache_reset = false):
	var filename = card.get_art_filename(force_if_facedown)
	var key = filename + ("|horizontal" if card._horizontal else "")
	if force_cache_reset or !_full_texture_cache.has(key):
		_full_texture_cache[key] = get_full_card_texture_no_cache(card, filename)
	return _full_texture_cache[key]

func get_full_card_texture_no_cache(card, filename):
	var new_img = WCUtils.load_img(filename)
	if not new_img:
		return null
	if card._horizontal:
		new_img = WCUtils.rotate_90(new_img)
	var imgtex = ImageTexture.new()
	imgtex.create_from_image(new_img)
	return imgtex

func _get_cropped_texture(texture : Texture, region : Rect2) -> AtlasTexture:
	var atlas_texture := AtlasTexture.new()
	atlas_texture.set_atlas(texture)
	atlas_texture.set_region(region)
	return atlas_texture

func get_font(path, size) -> DynamicFont:
	if fonts.has(path):
		fonts[path].size = size
		return fonts[path]
		
	var cache_dynamic_font = DynamicFont.new()
	cache_dynamic_font.font_data = load(path)
	cache_dynamic_font.size = size
	cache_dynamic_font.set_use_filter(true)
	fonts[path] = cache_dynamic_font
	return cache_dynamic_font

var _process_period = 0
var _process_counter = 0
func _process(_delta:float):
	_process_counter +=1
	if _process_counter > _process_period:
		_process_counter = 0

	if low_fps:
		_process_period = 10
	else:
		_process_period = 0

func throttle_process_for_performance():
	return (_process_counter < _process_period)

#
# Adventure Mode related functions
#
func is_adventure_mode():
	var adventure_mode = game_settings.get("adventure_mode", false)
	return (!gameData.is_multiplayer_game) and adventure_mode

func get_unlocked_heroes():
	if !is_adventure_mode():
		return idx_hero_to_deck_ids
	
	var unlocked_hero_ids = game_settings.get("unlocked_heroes", [])
	if !unlocked_hero_ids:
		var _hero_id = adventure_unlock_random_hero()
		unlocked_hero_ids = game_settings.get("unlocked_heroes", [])
	
	var result = {}
	for hero_id in unlocked_hero_ids:
		if idx_hero_to_deck_ids.has(hero_id):
			result[hero_id] = idx_hero_to_deck_ids[hero_id]
	return result

func get_locked_heroes():
	var unlocked_heroes = get_unlocked_heroes()

	var result = idx_hero_to_deck_ids.duplicate()
	for hero_id in unlocked_heroes:
			result.erase(hero_id)
	return result
	



func adventure_unlock_random_hero():
	if !game_settings.has("unlocked_heroes"):
		game_settings["unlocked_heroes"] = []
		
	var unlocked_hero_ids = game_settings.get("unlocked_heroes", [])
	var all_hero_ids = 	idx_hero_to_deck_ids.keys().duplicate()
	for hero_id in unlocked_hero_ids:
		all_hero_ids.erase(hero_id)

	#nothing left to unlock
	if !all_hero_ids:
		return ""
		
	var random_hero_id = all_hero_ids[randi() % all_hero_ids.size()]
	game_settings["unlocked_heroes"].append(random_hero_id)
	save_settings()
	return random_hero_id
	


#disable focus_mode for all children of a node,
#return an array of children that had focus mode and lost it
func disable_focus_mode(container) -> Dictionary:
	var result = {}
	if "focus_mode" in container:
		result[container] = container.focus_mode
		container.focus_mode = Control.FOCUS_NONE		
	for child in container.get_children():
		var child_data = disable_focus_mode(child)
		for key in child_data:
			result[key] = child_data[key]
	return result
	
func enable_focus_mode(list:Dictionary):
	for node in list:
		if is_instance_valid(node) and "focus_mode" in node: 
			node.focus_mode = list[node]

#grab focus for the first (visible and enabled) button in a container
func default_button_focus(container) -> bool:
	for maybe_button in container.get_children():
		if maybe_button.has_signal('pressed') and !maybe_button.disabled and maybe_button.visible:
				maybe_button.grab_focus()
				return true
		var found = default_button_focus(maybe_button)
		if found:
			return true
	return false

func _setup() -> void:
	._setup()
	var _shards = get_test_shards()
	if !is_test_worker():
		delete_log_files()
	preload_pck()
	
	if !is_test_worker():
		version_first_run()

func version_first_run():
	#First run of a new version: clear some garbage/cache from previous versions
	var build_number = get_build_number()
	var first_run_check = "first_run_done/" + build_number
	if !get_setting(first_run_check):
		#we force a reload of the card database cache for a new version,
		#to avoid any weird cache bug
		clear_cards_cache()
		
		#delete server settings at each new version,
		#to take into account changes I have brough to the system in the meantime
		set_setting("image_servers", {})
		
		#done
		set_setting(first_run_check, true)		

func get_ping(client_id):
	var ping_info =  ping_data.get(client_id, {})
	if !ping_info:
		return 0
	return ping_info["last_ping"]

func get_avg_ping(client_id):
	var ping_info =  ping_data.get(client_id, {})
	if !ping_info:
		return 0
	return ping_info["avg"]
	
remote func ping_ack(start_time):	
	var client_id = cfc.get_rpc_sender_id() 
	var end_time = Time.get_ticks_msec()
	var last_ping = end_time - start_time
		
	var ping_avg = last_ping
	if ping_data.has(client_id):
		ping_avg = ping_data[client_id]["avg"]

	ping_data[client_id] = {
		"last_ping": last_ping,
		"avg" : ((3 * ping_avg) + last_ping) / 4
	} 

func ping():
	if !get_tree():
		return
	if !get_tree().network_peer:
		return
	# a client cannot send anything before connected_to_server
	if !networkManager.can_send():
		return
		
	var new_ping_time = Time.get_ticks_msec()
	#ping every 2 seconds at most
	if new_ping_time - last_ping_time < 2000:
		return
	last_ping_time = new_ping_time
	rpc_unreliable("receive_ping_request", last_ping_time)


func performance_checks():
	ping()
	fps = Performance.get_monitor(Performance.TIME_FPS)
	if fps < 25:
		low_fps = true
		low_fps_counts += 1
	else:
		low_fps = false
		low_fps_counts = 0		


func get_low_fps_counts():
	return low_fps_counts

remote func receive_ping_request(start_time):
	var client_id = cfc.get_rpc_sender_id() 
	rpc_unreliable_id(client_id, "ping_ack", start_time)

func delete_log_files():
	var dir:Directory = Directory.new()
	var log_dir = "user://"
	var log_files = CFUtils.list_files_in_directory(log_dir, "log_" )
	for file in log_files:
		if file.ends_with(".txt"):
			# warning-ignore:return_value_discarded
			dir.remove(log_dir + file)

func init_settings_from_file() -> void:
	.init_settings_from_file()
	#Settings default values
	game_settings = WCUtils.merge_dict(CFConst.DEFAULT_SETTINGS, game_settings,  true)
	
	#once game setings are loaded (+contents of file merged into default),
	#we expand missing keys from default OS values
	for feature in CFConst.OS_DEFAULT_SETTINGS:
		if os_has_feature(feature):
			var defaults = CFConst.OS_DEFAULT_SETTINGS[feature]
			for key in defaults:
				if !game_settings.has(key):
					game_settings[key] = defaults[key]

	if !game_settings.get("image_servers"):
		game_settings["image_servers"] = CardImageDownloader.get_default_servers()
	save_settings() #will generate settings file on disc if not exist yet

func get_card_name_by_id(id):
	var card_data = get_card_by_id(id)
	if !card_data or !card_data.has("Name"):
		return ""
					
	return card_data["Name"]


func get_card_by_id(id):
	if (not id):
		WCUtils.debug_message("no id passed to get_card_by_id")
		return null		
		
	var card_data = card_definitions.get(id, {})
	
	if not card_data:
		return null	
	
	return card_data





func fix_stage(stage):
	if typeof(stage) == TYPE_INT:
		return str(stage)
	if typeof(stage) == TYPE_STRING:
		match stage.to_upper():
			"I":
				return "1"
			"II":
				return "2"
			"III":
				return "3"	
			"IV":
				return "4"															
			_:
				return stage
			
	#todo error
	var _error = 1
	return "0"

func stage_variant_to_int(stage):
	if typeof(stage) == TYPE_INT:
		return stage
	if typeof(stage) == TYPE_STRING:
		match stage.to_upper():
			"I":
				return 1
			"II":
				return 2
			"III":
				return 3
			"IV":
				return 4				
			"A1":
				return 1
			"B1":
				return 1
			"A2":
				return 2
			"B2":
				return 2												
			_:
				return int (stage.substr(0,1))
			
	#todo error
	var _error = 1
	return 0

func parse_keywords(text:String) -> Dictionary:
	var result:= {}
	
	var lc_text:String = text.to_lower()

	#replace newline with space
	lc_text = lc_text.replace("\n", " ")

	#remove the [star] icon (converted to "*" by cleanup_bb_code), which can
	#precede a keyword: "[star] Hinder 3[per_hero]."
	lc_text = lc_text.replace("[star]", "").replace("*", "")
	
	#replace [i] ...[/i] with blank
	var regex := RegEx.new()
	var pattern = "(?s)\\[i\\].*?\\[/i\\]"
	var error = regex.compile(pattern)
	if error != OK:
		push_error("Invalid regex pattern")
	
	# Replace all matches with an empty string
	lc_text = regex.sub(lc_text, "", true)  # 'true' = replace all occurrences
	#then the bold/underline tags left around a keyword ("[b][/b] Victory 1"
	#after "[b][i]Standard Mode Only.[/i][/b]": Public Outcry)
	var tags_regex := RegEx.new()
	error = tags_regex.compile("\\[/?(b|i|u)\\]")
	if error == OK:
		lc_text = tags_regex.sub(lc_text, "", true)
	var potential_keywords:PoolStringArray = lc_text.split(".")
	for i in potential_keywords.size():
		potential_keywords[i] = potential_keywords[i].strip_edges()
	for _keyword in CFConst.AUTO_KEYWORDS.keys():
		var keyword:String = _keyword.to_lower()
		var type = CFConst.AUTO_KEYWORDS[keyword]
		
		
		
		match type:
			"bool":
				result[keyword] = keyword in potential_keywords
			"int", "int_no_alterant":
				if type == "int":
					result[keyword] = 0
				var found = false
				for potential_keyword in potential_keywords:
					if potential_keyword.begins_with(keyword + " "):
						var value = potential_keyword.replace(keyword+" ", "")
						#hack for now, we just remove the [per_hero]
						value = value.replace("[per_hero]", "")
						var int_value = int(value)
						if !int_value:
							var _error = 1
						result[keyword] = int_value
						found = true
						break
				if !found:
					#some bools are defined as ints for alterants purpose
					if keyword in potential_keywords:	
						result[keyword] = 1
			"string":
				#TODO
				pass
			_:
				#error
				pass

	#keywords not in the game's texts, for alterants (invincible, guard_all...):
	#never read from the text, but set to their default value, as
	#get_property() only checks the alterants of a property the card has
	#(Master Manipulator: Kingpin's "invincible")
	for keyword in CFConst.MORE_KEYWORDS:
		match CFConst.MORE_KEYWORDS[keyword]:
			"int":
				result[keyword] = 0
			"bool":
				result[keyword] = false

	return result

func _split_traits(traits:String) -> Array:
	var result = []
	#some traits end with ! instead of ".". Example: Trap!
	traits = traits.replace("!", ".")
	var a_traits = traits.split(". ")
	for trait in a_traits:
		trait = trait.to_lower().trim_suffix(".")
		trait = trait.replace(" ", "_")		
		result.append(trait)
	
	return result

func setup_traits_as_alterants():
	for trait in self.all_traits:
		CardConfig.PROPERTIES_NUMBERS.append("trait_" + trait)
		CardConfig.PROPERTIES_NUMBERS.append("teamwork_" + trait)		
		
	for keyword in CFConst.AUTO_KEYWORDS:	
		if CFConst.AUTO_KEYWORDS[keyword] in ["int", "bool"]:
			CardConfig.PROPERTIES_NUMBERS.append(keyword)

	for keyword in CFConst.MORE_KEYWORDS:	
		if CFConst.MORE_KEYWORDS[keyword] in ["int", "bool"]:
			CardConfig.PROPERTIES_NUMBERS.append(keyword)

#we skip some cards from the marvelcdb database,
#when they are redundant or not useful for this game
func dont_load_this_card(card_data:Dictionary):
	var type_code = card_data.get("type_code", "")
	var card_id = card_data.get("code", "").to_lower()
	
	#main scheme definition have a "bogus" entry that represents both sides
	#since the db also have sidea and sideb defined in other entries, we keep those
	#and discard the generic one
	if type_code == "main_scheme":
		if card_id.ends_with("a") or card_id.ends_with("b"):
			return false
		return true
	
	var card_set_code =  card_data.get("card_set_code", "")
	if card_set_code in CFConst.EXCLUDED_SETS:
		return true
	
	var faction_code = card_data.get("faction_code", "")
	if faction_code in CFConst.EXCLUDED_FACTIONS:
		return true
	
	return false

func cleanup_bb_code(text):
	var result = text
	var replacements = {
		"[[": "[i]",
		"]]": "[/i]",
		"[star]": "*",	
		"→": "-->",
		"—": "-",	
	}
	for key in replacements:
		result = result.replace(key, replacements[key])
	return result

func remove_bbcode(text):
	var result = text
	var to_remove = ["b", "i"]
	for stuff in to_remove:
		result = result.replace("[" + stuff + "]", "")
		result = result.replace("[/" + stuff + "]", "")
	return result
	
func convert_to_bbcode(text):
	var result = text
	if !result:
		return ""
	result = result.replace("<", "[")
	result = result.replace (">", "]")
	result = cleanup_bb_code(result)	
	return result

var _database_patches = {}
func get_database_patches():
	if _database_patches:
		return _database_patches
	
	_database_patches = WCUtils.read_json_file_with_user_override("Sets/_cdb_patches.json")	
	
	return _database_patches

#Sets/_alternate_art.json: card id -> {art name: {"urls": {lang: [urls]},
#"_side_icons_meta": {...}, "wc_meta": {...}}}, merged into the cards as "alt_art"
var _alternate_art = null
func get_alternate_art_data() -> Dictionary:
	if _alternate_art == null:
		_alternate_art = WCUtils.read_json_file_with_user_override("Sets/_alternate_art.json")
		if !_alternate_art:
			_alternate_art = {}
	return _alternate_art
	

static func text_cleanup(text):
	# Create a RegEx object
	var regex := RegEx.new()
	var error := regex.compile(" +")  # Match one or more spaces
	
	if error != OK:
		push_error("Failed to compile regex")
		return
	
	# Replace all occurrences of multiple spaces with a single space
	var cleaned_text := regex.sub(text, " ", true)
			
	return cleaned_text

var _seen_images:= {}
func _load_one_card_definition(card_data, box_name:= "core", fanmade = false):
	#linked cards might be missing preprocessing data
	if not card_data.has("_code"):
		card_data["_code"] = card_data.get("code", "")
	
	card_data["fanmade"] = fanmade	
	if fanmade:
		if !card_data["_code"].begins_with(box_name):
			card_data["_code"] = box_name + "_" + card_data["_code"]
			card_data["code"] = box_name + "_" + card_data["code"]
		if card_data.get("linked_to_code", ""):
			if !card_data["linked_to_code"].begins_with(box_name):
				card_data["linked_to_code"] = box_name + "_" + card_data["linked_to_code"]
				
	var card_id = card_data["_code"]	
	
	#hardcoded patches
	var patches = get_database_patches().get(card_id, {})
		
	for key in patches:
		card_data[key] = patches[key]	

	#MC4DB has an alt_art entry which is a bool, we erase that to avoid conflict
	if card_data.has("alt_art"):
		if typeof(card_data["alt_art"]) != TYPE_DICTIONARY:
			card_data.erase("alt_art")
	
	var alt_art = get_alternate_art_data().get(card_id, {})
	if alt_art:
		card_data["alt_art"] = alt_art
	
	#converting "real" numbers to "int"
	for key in card_data.keys():
		var value = card_data[key]
		if value == null:
			card_data.erase(key)
			continue
		if typeof(value) == TYPE_REAL:
			var new_value:int = value
			card_data[key] = new_value
		
		#replaces "null" with "0" for resources	
		if key.begins_with("resource") and !value:
			card_data[key] = 0

	#Fixing missing Data
	card_data["box_name"] = box_name
	
		
	if not card_data.has("Tags"):
		card_data["Tags"] = []			

	if not card_data.has("Requirements"):
		card_data["Requirements"] = ""
		
	if not card_data.has("Abilities"):
		card_data["Abilities "] = ""		

	if not card_data.has("back_card_code"):
		card_data["back_card_code"] = ""
	
	if not card_data.has("_set"):
		card_data["_set"] = card_data.get("pack_code", "")	

	if not card_data.has("Name"):
		card_data["Name"] = card_data.get("name", "")

	if card_data.get("stage", ""):
		card_data["original_stage"] = str(card_data["stage"])
		card_data["stage_int"] = stage_variant_to_int(card_data["stage"])
		card_data["stage"] = fix_stage(card_data["stage"])
		
	#Are those still needed?
	if not card_data.has("Power"):
		card_data["Power"] = card_data.get("attack")	#can be a string

	if not card_data.has("Health"):
		card_data["Health"] = card_data.get("health", 0)	

	#TODO more generically have a backup for printed_values?
	card_data["printed_health"] = card_data.get("health", 0)

	if not card_data.has("Cost") and card_data.has("cost"):
		card_data["Cost"] = card_data.get("cost")

	var card_type:String = card_data["type_code"]
	
	for action in ["attack","thwart", "scheme"]:	
		if card_type in CFConst.CHARACTER_CARD_TYPES and card_data.has(action) and (card_data[action] != null):
			card_data["can_" + action] = 1
			if card_data[action] < 0: #e.g. Titania gets "-1" in marvelcdb which is a problem for alterants
				 card_data[action] = 0
		else:
			card_data["can_" + action] = 0	

	card_data["real_text"] = text_cleanup(card_data.get("real_text", ""))
	card_data["text"] = convert_to_bbcode(card_data.get("real_text", ""))
	var text_lc = card_data["text"].to_lower()

	card_data["aspect"] = card_data.get("faction_code", "")

	#"X" in excalation threat is represented by -1, we replace it by a base
	# of 0 and will handle it with card script alterants
	if card_data.get("escalation_threat",0) == -1:
		card_data["escalation_threat"] = 0

	###END Fixing missing data


	
	#enriching data
	var lc_card_type = card_type.to_lower()
	var force_horizontal = CFConst.FORCE_HORIZONTAL_CARDS.get(lc_card_type, false)
	card_data["_horizontal"] = force_horizontal

	for needle in ["play only if your identity has the ", "play only if you have the ",  "play only if your hero has the "]:

		var play_only_if_pos = text_lc.find(needle)
		if play_only_if_pos > -1:
			var trait_pos = text_lc.find(" trait")
			var startpos = play_only_if_pos + needle.length()
			var involved_traits_str = text_lc.substr(startpos, trait_pos - startpos )
			var involved_traits = involved_traits_str.split(" or ")
			card_data["play_only_if_traits"] = []
			for trait in involved_traits:
				trait = remove_bbcode(trait)
				card_data["play_only_if_traits"].append(trait)

	var needle = "linked ("
	var linked_pos = text_lc.find(needle)
	if linked_pos > -1:
		var card_pos = text_lc.find(")", linked_pos)
		var startpos = linked_pos + needle.length()
		var linked_str = text_lc.substr(startpos, card_pos - startpos )
		card_data["linked_to"] = linked_str.to_lower()
		#encounter cards can be linked to several villains,
		#e.g. "Linked (Elektra, Lady Bullseye, or White Tiger)"
		var linked_names = []
		for linked_name in linked_str.to_lower().replace(", or ", ",").replace(" or ", ",").split(","):
			linked_name = remove_bbcode(linked_name).strip_edges()
			if linked_name:
				linked_names.append(linked_name)
		card_data["linked_to_names"] = linked_names

	needle = "teamwork ("
	var teamwork_pos = text_lc.find(needle)
	if teamwork_pos > -1:
		var card_pos = text_lc.find(")", teamwork_pos)
		var startpos = teamwork_pos + needle.length()
		var teamwork_str = text_lc.substr(startpos, card_pos - startpos )
		#the trait as the trait_ properties write it (_split_traits): "nasty
		#boy" is "nasty_boy" (multi-word traits never matched: Nasty Boys,
		#Dark Riders, Imperial Guard)
		teamwork_str = remove_bbcode(teamwork_str).strip_edges().replace(" ", "_")
		card_data["teamwork_" + teamwork_str] = 1
		card_data["teamwork"] = 1

	if CFConst.SECONDARY_TYPES.has(lc_card_type):
		card_data["secondary_type_code"] = CFConst.SECONDARY_TYPES[lc_card_type]

	var default_properties = CFConst.DEFAULT_PROPERTIES_BY_TYPE.get(lc_card_type, {})
	for k in default_properties:
		card_data[k] = default_properties[k] 
	

	#Keywords parsing
	if (!card_data.has("keywords")):
		card_data["keywords"] = parse_keywords(card_data.get("text", ""))
	#flatten it out to allow access through alterants and get_property
	for k in card_data["keywords"].keys():
		card_data[k] = card_data["keywords"][k]
	
#	if card_data.get("villainous", false):
#		print_debug(card_data["Name"] + " is villainous")
	
	if (card_data.has("traits") and typeof(card_data["traits"]) == TYPE_STRING):
		var traits = _split_traits(card_data["traits"])
		for trait in traits:
			card_data["trait_" + trait] = 1
			all_traits[trait] = true
	

	#TODO 2024/10/30 is this error new?
	if not card_data.has("card_set_name"):
		card_data["card_set_name"] = "ERROR"	
	if not card_data.has("card_set_code"):
		card_data["card_set_code"] = "ERROR"	

		
#
#	var set_code = card_data["card_set_code"]
#	var lc_set_code = set_code.to_lower()
#
#	var set_name = card_data["card_set_name"]
#	var lc_set_name = set_name.to_lower()	

	
	#name alone isn't enough as a unique identifier (for the "unique" rule), so we're adding
	#subname
	card_data["shortname"] = card_data["Name"]
	if (card_data.get("subname", "")):
		card_data["Name"] += " - " + card_data["subname"]	
		subname_to_name[card_data["subname"].to_lower()] = card_data["Name"]
	#Villains: multiple cards have the same name.
	#Hack to "fix" this by adding stage number
	#e.g. "Rhino_2"
	if (lc_card_type in ["villain", "leader"]):
		card_data["Name"] = card_data["Name"] + " - " + String(card_data["stage"])
	if (lc_card_type == "main_scheme" and card_data["stage"]):
		card_data["Name"] = card_data["Name"] + " - " + String(card_data["stage"])	
	card_data.erase("name")
	
		
	var card_name:String = card_data["Name"]
	
	#caching and indexing
	shortname_to_name[card_data["shortname"].to_lower()] = card_name
	lowercase_card_name_to_name[card_name.to_lower()] = card_name
	if (lc_card_type == "hero" and card_id.ends_with("a")):
		hero_ids[card_id] = true
	

	known_types[lc_card_type] = true

	card_data[CardConfig.SCENE_PROPERTY] = "CardTemplate"	

	if card_data.get("duplicate_of_code", ""):
		var duplicate_of_id = card_data["duplicate_of_code"]
		if duplicate_of_id != card_id:
			duplicates[card_id] = duplicate_of_id
			if !reverse_duplicates.has(duplicate_of_id):
				reverse_duplicates[duplicate_of_id] = []
			reverse_duplicates[duplicate_of_id].append(card_id)	

#get list of cards "linked" to this card
#Here, linked refers specifically to the "linked "rule in Marvel Champions
#this instructs to set these cards aside at setup
func get_cards_linked_to(card_id):
	#cache is in place
	if !cards_linked_to:
		var tmp_cache_name_to_id = {}
		for card_id in card_definitions:
			var card = card_definitions[card_id]
			var lc_name = card["Name"].to_lower()		
			tmp_cache_name_to_id[lc_name] = card_id	
		
		for card_id in card_definitions:
			var card = card_definitions[card_id]
			var linked_to = card.get("linked_to", "")
			if linked_to:
				var linked_to_id = tmp_cache_name_to_id.get(linked_to, "")
				if linked_to_id:
					if !cards_linked_to.has(linked_to_id):
						cards_linked_to[linked_to_id] = []
					cards_linked_to[linked_to_id].append(card_id)
		
		cards_linked_to["initialized"] = true

	return cards_linked_to.get(card_id, [])

func load_one_card_extra_data(card_data):
	var box_name = card_data["box_name"]

	#content by box
	if !box_contents_by_name.has(box_name):
		box_contents_by_name[box_name] = {}
	#the same card name can happen multiple times in a single box with a different ID, 
	#for example "Wakanda Forever"
	if !box_contents_by_name[box_name].has(card_data["Name"]):
		box_contents_by_name[box_name][card_data["Name"]] = []
	box_contents_by_name[box_name][card_data["Name"]].append(card_data)	

	var card_type:String = card_data["type_code"]
	var lc_card_type = card_type.to_lower()
	
	var set_code = card_data["card_set_code"]
	var lc_set_code = set_code.to_lower()
	
	var set_name = card_data["card_set_name"]
	var lc_set_name = set_name.to_lower()
		
	#schemes cache
	if (lc_card_type == "main_scheme"):
		if (not schemes.has(lc_set_code)):
			schemes[lc_set_code] = []
		schemes[lc_set_code].push_back(card_data)	

	#campaign cards (campaign mode only): in no modular set, no obligation
	var is_campaign_card = (card_data.get("faction_code", "") == "campaign") or lc_set_code in CFConst.CAMPAIGN_ONLY_SETS

	#modular encounters cache
	var card_set_type_name_code = card_data.get("card_set_type_name_code", "")
	if is_campaign_card:
		pass
	elif card_set_type_name_code == "modular":
		if not modular_encounters.has(lc_set_code):
			modular_encounters[lc_set_code] = []
		modular_encounters[lc_set_code].append(card_data)
	elif card_set_type_name_code == "standard":
		if not standard_encounters.has(lc_set_code):
			standard_encounters[lc_set_code] = []
		standard_encounters[lc_set_code].append(card_data)
	elif card_set_type_name_code == "expert":
		if not expert_encounters.has(lc_set_code):
			expert_encounters[lc_set_code] = []
		expert_encounters[lc_set_code].append(card_data)		
	#obligations cache
	if (lc_card_type == "obligation") and !is_campaign_card:
		obligations[lc_set_code] = card_data
		obligations[lc_set_name] = card_data
		
	#encounter and set cache
	if (not cards_by_set.has(lc_set_code)):
		cards_by_set[lc_set_code] = []
	cards_by_set[lc_set_code].push_back(card_data)				
		
	#parents set cache
#	var card_set_parent_code = card_data.get("card_set_parent_code", "").to_lower()
#	if card_set_parent_code:
#		if (not cards_by_set.has(card_set_parent_code)):
#			cards_by_set[card_set_parent_code] = []
#
#		cards_by_set[card_set_parent_code].push_back(card_data)			

func get_nemesis_data(card_id):
	if nemesis.has(card_id):
		return nemesis[card_id]
		
	var card_data = card_definitions[card_id]
	if !card_data["type_code"] in ["hero", "alter_ego"]:		
		nemesis[card_id] = {}
		return nemesis[card_id]
			
	var my_nemesis_set = card_data.get("card_set_code","") + "_nemesis"

	var my_nemesis = []
	var my_nemesis_scheme = []
	var other_nemesis_cards = []	
	
	#finding the nemesis minion in Database
	var nemesis_id = ""
	var potential_nemesis_id = ""
	
	#identify actual nemesis minion(s)
	for nemesis_data in cards_by_set[my_nemesis_set]:
		if nemesis_data["type_code"] != "minion":
			continue
		if "nemesis" in nemesis_data.get("real_text", "").to_lower():
			potential_nemesis_id = nemesis_data["_code"]		
		if !nemesis_data.get("is_unique", false):
			continue
		if "nemesis" in nemesis_data.get("real_text", "").to_lower():
			nemesis_id = nemesis_data["_code"]
			break
		potential_nemesis_id = nemesis_data["_code"]		 
	
	if !nemesis_id and potential_nemesis_id:
		nemesis_id = potential_nemesis_id
	
	if !nemesis_id:
		print_debug("couldn't find nemesis id for " + card_id)
		return null
		
	card_definitions[nemesis_id]["is_nemesis"] = true

	for nemesis_data in cards_by_set[my_nemesis_set]:
		var type_code = nemesis_data["type_code"]
		var id = nemesis_data["_code"]
		if id == nemesis_id:
			nemesis_data["is_nemesis"] = true
			my_nemesis.append(id)
		elif type_code == "side_scheme":
			my_nemesis_scheme.append(id)
		else:
			other_nemesis_cards.append(id)	
	
	nemesis[card_id] = {
			"nemesis_minions": my_nemesis,
			"nemesis_schemes":my_nemesis_scheme,
			"nemesis_others":other_nemesis_cards
		}
	return nemesis[card_id]			
	
func load_card_definitions_extra_data():
	for card_id in card_definitions:
		var card_data = card_definitions[card_id]
		load_one_card_extra_data(card_data)

	#preload nemesis data
	#this is required to set the "is_nemesis" property accurately
	#also needs to be after the previous loop which fills required info
	for card_id in card_definitions:
		get_nemesis_data(card_id)
	
#	var the_debug = ""	
#	for set_code in schemes:
#		the_debug += "*** Scheme code:" + set_code + "\n"
#		for card in schemes[set_code]:
#			the_debug +="-" + card["Name"] + "-" + card["stage"] + "\n"
#	print_debug(the_debug)
		
		
func save_card_definitions_to_cache(the_files):
	var to_save = [
		card_definitions, 
		subname_to_name, 
		all_traits, 
		shortname_to_name, 
		lowercase_card_name_to_name,
		hero_ids,
		duplicates,
		reverse_duplicates,
		known_types
	]
	var to_save_name = [
		"card_definitions", 
		"subname_to_name", 
		"all_traits", 
		"shortname_to_name", 
		"lowercase_card_name_to_name",
		"hero_ids",
		"duplicates",
		"reverse_duplicates",
		"known_types"
	]
	
	for i in to_save.size():
		var data = to_save[i]
		var file_name =	to_save_name[i]
		save_data_to_cache(data, file_name) 
	

	get_cache_toc()
	cache_toc["set_definitions"] = _get_set_definitions_md5_list(the_files)
	save_cache_toc()	
			

func _get_set_definitions_md5_list(the_files):
	var md5_list = {}
	for file in the_files:
		md5_list[file] = WCUtils.get_md5(file)
	return md5_list

func save_data_to_cache (data, file_name):
	if is_test_worker():
		return
	var cached_filename = get_cache_filename(file_name)

	var file: File = File.new()	
	file.open(cached_filename, File.WRITE)
	file.store_var(data)
	file.close()

	file.open(cached_filename + ".human_readable.json", File.WRITE)
	file.store_string(JSON.print(data, '\t'))
	file.close()	

func load_data_from_cache(file_name): 
	var cached_filename = get_cache_filename(file_name)

	var file: File = File.new()	
	file.open(cached_filename, File.READ)
	if !file.is_open():
		return null
	var result = file.get_var()
	file.close()	
	return result

func load_card_definitions_from_cache(the_files) -> Dictionary:
	if CFConst.DEBUG_DISABLE_SCRIPT_DATABASE_CACHE:
		return {
			"_error": "cache is disabled in CFConst"
		}

	#if the patch file has changed, force a reload
	var database_cache_ok = _is_md5_equal_to_cache("Sets/_cdb_patches.json")
	if !database_cache_ok:
		return {
			"_error": "md5 not matching for _cdb_patches"
		}
	if !_is_md5_equal_to_cache("Sets/_alternate_art.json"):
		return {
			"_error": "md5 not matching for _alternate_art"
		}

	var md5_list = _get_set_definitions_md5_list(the_files)
	var comparison_data = get_cache_toc().get("set_definitions", {})
	if WCUtils.ordered_hash(md5_list) != WCUtils.ordered_hash(comparison_data):
		return {
			"_error": "md5 not matching for sets definitions"
		}

	#all caches are up to date, we load from cache

	var result = load_data_from_cache("card_definitions")
	if result:
		card_definitions = result
	else:
		return {
				"_error": "card_definitions failed to load from cache"
			}
			
	result =  load_data_from_cache("subname_to_name")
	if result:
		subname_to_name = result
	else:
		return {
				"_error": "subname_to_name failed to load from cache"
			}	
			
	result =  load_data_from_cache("all_traits") 
	if result:
		all_traits = result
	else:
		return {
				"_error": "all_traits failed to load from cache"
			}	
				
	result =  load_data_from_cache("shortname_to_name")
	if result:
		shortname_to_name = result
	else:
		return {
				"_error": "shortname_to_name failed to load from cache"
			}	
				
	result =  load_data_from_cache("lowercase_card_name_to_name")
	if result:
		lowercase_card_name_to_name = result
	else:
		return {
				"_error": "lowercase_card_name_to_name failed to load from cache"
			}	

	result =  load_data_from_cache("hero_ids")
	if result:
		hero_ids = result
	else:
		return {
				"_error": "hero_ids failed to load from cache"
			}	
				
	result =  load_data_from_cache("duplicates")
	if result:
		duplicates = result
	else:	
		pass
		#no error check for this one

	result =  load_data_from_cache("reverse_duplicates")
	if result:
		reverse_duplicates = result
	else:	
		pass
		#no error check for this one

	result = load_data_from_cache("known_types")
	if result:
		known_types = result
	else:
		return {
				"_error": "known_types failed to load from cache"
			}	
	
	return card_definitions
			

						
# Returns a Dictionary with the combined Card definitions of all set files
# loaded in card_definitions variable by core engine
func load_card_definitions() -> Dictionary:
	var _load_start_time = OS.get_ticks_msec()
	cards_loading = true	
	var combined_sets := {} #.load_card_definitions(); #TODO Remove the call to parent eventually ?
	# Load from external user files
	var the_files = CFUtils.list_files_in_directory(
			"user://Sets/", CFConst.CARD_SET_NAME_PREPEND)
	#load from "res://" as well
	the_files += CFUtils.list_files_in_directory(
			"res://Sets/", CFConst.CARD_SET_NAME_PREPEND)
				
	var set_files = {}
	for file in the_files:	
		set_files["Sets/" + file] = true	

	if cfc.get_setting("enable_fanmade_sets"):
		preload_fanmade_sets()
		var fanmade_files = CFUtils.list_files_in_directory(
			"user://Sets_fanmade/", CFConst.CARD_SET_NAME_PREPEND)		
		the_files += fanmade_files
		for file in fanmade_files:	
			set_files["Sets_fanmade/" + file] = true			
					
	WCUtils.debug_message(set_files.size())	
	var json_card_data : Dictionary = {}
	_total_cards = 0	
	combined_sets = load_card_definitions_from_cache(set_files.keys())
	if !combined_sets or combined_sets.has("_error"):
		print_debug("error loading from cache: " + combined_sets.get("_error", ""))
		combined_sets = {}	
	if combined_sets:
		_total_cards = combined_sets.size()
		_cards_loaded = _total_cards
		card_definitions = combined_sets	
		print_debug("successfully loaded card definitions from cache")	
	else:
		var load_beta_cards = get_setting("enable_beta_sets")				
		for set_file in set_files:
			var fanmade = "fanmade" in set_file
			var prefix_length = set_file.find(CFConst.CARD_SET_NAME_PREPEND) + CFConst.CARD_SET_NAME_PREPEND.length()
			var extension_idx = set_file.find(".")
			var box_name = set_file.substr(prefix_length, extension_idx-prefix_length)
			if !load_beta_cards and (box_name in CFConst.BETA_SETS):
				continue
			
			#2026-12: I used to override hardcoded sets with usermade ones,
			#but this has led to countless issues in multiplayer with
			#sets that do not match
			#I've reverted to: if a set exists in the app (i.e. in "res://"), 
			#it takes precedence over "user://"
			var json_array = WCUtils.read_json_file_with_res_priority(set_file)				
			#var json_array = WCUtils.read_json_file_with_user_override	(set_file)
			_total_cards += json_array.size() 
			json_card_data[box_name] = {
				"fanmade": fanmade,
				"data": json_array
			}
				
			
		var i = 0
		var linked_id_cache = {}

		
		for box_name in json_card_data.keys():
			if !load_beta_cards and (box_name in CFConst.BETA_SETS):
				continue
			var fanmade = json_card_data[box_name]["fanmade"]
			for card_data in (json_card_data[box_name]["data"]):
				i+=1
				if dont_load_this_card(card_data):
					continue			
				_load_one_card_definition(card_data, box_name, fanmade)	
				combined_sets[card_data["_code"]] = card_data
				var linked_card_data = card_data.get("linked_card", {})
				if (linked_card_data):
					_load_one_card_definition(linked_card_data, box_name, fanmade)
					linked_card_data["back_card_code"] = card_data["_code"]
					card_data["back_card_code"] = linked_card_data["_code"]
					combined_sets[linked_card_data["_code"]] = linked_card_data
				else:
					var linked_id = card_data.get("linked_to_code", "")
					if linked_id:
						linked_id_cache[card_data["_code"]] = linked_id
						card_data["back_card_code"] = linked_id
				_cards_loaded = i
		
		for key in linked_id_cache:	
			combined_sets[linked_id_cache[key]]["linked_to_code"] = key	
			combined_sets[linked_id_cache[key]]["back_card_code"] = key
				
		card_definitions = combined_sets		

			
		save_card_definitions_to_cache(set_files.keys())

			
	#post load cleanup and config
	load_card_definitions_extra_data()	
	setup_traits_as_alterants()
	scripting_bus.register_game_signals()
	

		
	#done!
	cards_loading = false
	var load_end_time = OS.get_ticks_msec()	
	print_debug("DEBUG INFO:Load Card Definitions time = %sms" % [str(load_end_time - _load_start_time)])
			
	emit_signal("card_definitions_loaded")
	return(combined_sets)

func is_beta_card(card_data):
	if typeof(card_data) == TYPE_STRING:
		card_data = cfc.get_card_by_id(card_data)
	if !card_data:
		return false
	if card_data["box_name"] in CFConst.BETA_SETS:
		return true
	return false

	
	
func save_one_deck_to_file(json_deck_data, force_filename = ""):
	if !(_is_deck_valid(json_deck_data)):
		return
	json_deck_data.erase("filepath")	
	var filename = force_filename
	if filename:
		if !filename.begins_with("user://"):
			filename = "user://Decks/" + filename
	else:
		var deck_id = json_deck_data["id"]
		var deck_id_int = int(deck_id)
		var path = str(deck_id)
		if deck_id_int > CFConst.LOCAL_DECK_ID_OFFSET:
			path = "local_" + str(deck_id - CFConst.LOCAL_DECK_ID_OFFSET)
		filename = "user://Decks/" + path + ".json"
	var file = File.new()
	file.open(filename, File.WRITE)
	file.store_string(JSON.print(json_deck_data, '\t'))
	file.close()
	json_deck_data["filepath"] = filename
	
	#reload into database
	return load_one_deck(json_deck_data, filename)

func remove_one_deck(deck_id):
	var json_data = deck_definitions.get(deck_id, {})
	if !json_data:
		return
		
	var hero_id = json_data.get("hero_code","")
	if hero_id and idx_hero_to_deck_ids.has(hero_id):
		idx_hero_to_deck_ids[hero_id].erase(deck_id)
		if !idx_hero_to_deck_ids[hero_id]:
			idx_hero_to_deck_ids.erase(hero_id)	
	
	deck_definitions.erase(deck_id)		

#The form a hero starts the game in. Ironheart has 3 hero cards in the same
#set (29001a, 29002a, 29003a, all "Ironheart - Riri Williams"): only the
#first one is a hero to pick or to build a deck for, the others are forms
#it changes into during the game
func get_base_hero_form(hero_id) -> String:
	var hero_data = card_definitions.get(hero_id, {})
	if hero_data.get("type_code", "") != "hero":
		return hero_id
	var set_code = hero_data.get("card_set_code", "").to_lower()
	var result = hero_id
	for card_data in cards_by_set.get(set_code, []):
		if card_data.get("type_code", "") != "hero":
			continue
		var card_id = card_data.get("_code", "")
		if card_id.ends_with("a") and card_id < result:
			result = card_id
	return result

func is_base_hero_form(hero_id) -> bool:
	return get_base_hero_form(hero_id) == hero_id

func get_deck_hero_id(json_deck_data):
	return json_deck_data.get("hero_code",json_deck_data.get("investigator_code", ""))
	
func load_one_deck(json_deck_data, filepath = ""):
	if !(_is_deck_valid(json_deck_data)):
		return {}
	json_deck_data = WCUtils.replace_real_to_int(json_deck_data)
	var deck_id = json_deck_data["id"]
	#var deck_id_int = int(deck_id)
	var hero_id = get_deck_hero_id(json_deck_data)

	#Begin data fixes
	#decks made for a later form of a hero (the deck editor used to create
	#Ironheart decks for 29003a) start with its first form
	var base_hero_id = get_base_hero_form(hero_id)
	if base_hero_id != hero_id:
		var slots = json_deck_data.get("slots", {})
		if slots.has(hero_id):
			slots[base_hero_id] = slots[hero_id]
			slots.erase(hero_id)
		hero_id = base_hero_id
	json_deck_data["hero_code"] = hero_id
	json_deck_data["filepath"] = filepath
	#End data fixes
	
	deck_definitions[deck_id] = json_deck_data
	if (not idx_hero_to_deck_ids.has(hero_id)):
		idx_hero_to_deck_ids[hero_id] = []
	if not deck_id in (idx_hero_to_deck_ids[hero_id]):
		idx_hero_to_deck_ids[hero_id].push_back(deck_id)	
	
	return json_deck_data

# Returns a Dictionary with the Decks
func load_deck_definitions():
	idx_hero_to_deck_ids = {}
	deck_definitions = {}
	#copy default decks from Res: just in case they are missing
	var res_deck_files = CFUtils.list_files_in_directory("res://Decks/")
	# Load from external user files as well	for comparison
	var deck_files = CFUtils.list_files_in_directory("user://Decks/")

	var need_reload = false
	for deck_file in res_deck_files:
		if !deck_file.ends_with(".json"):
			continue
		var deck_id = deck_file.replace (".json", "")
		#var deck_id_int = int(deck_id)
		res_deck_ids[deck_id] = true
		if !deck_file in deck_files:
			var json_deck_data : Dictionary = WCUtils.read_json_file("res://Decks/" + deck_file)
			save_one_deck_to_file(json_deck_data)
			need_reload = true

	if need_reload:
		deck_files = CFUtils.list_files_in_directory("user://Decks/")
	
	WCUtils.debug_message(deck_files.size())		
	for deck_file in deck_files:
		var full_path = "user://Decks/" + deck_file
		var json_deck_data : Dictionary = WCUtils.read_json_file(full_path)
		#Fixing missing Data
		#nothing for now
		load_one_deck(json_deck_data, full_path)
	return

func get_deck_data_for_hero(hero_id):
	var result = []
	var deck_ids = idx_hero_to_deck_ids.get(hero_id, [])
	for deck_id in deck_ids:
		result.append(deck_definitions[deck_id])	
	return result
	
# copies Res fanmade sets into user folder
func preload_fanmade_sets():
	if ! self.get_setting("enable_fanmade_sets"):
		return
	#copy fanmade sets from Res: just in case they are missing
	var res_files = CFUtils.list_files_in_directory("res://Sets_fanmade/")
	# Load from external user files as well	for comparison
	var user_files = CFUtils.list_files_in_directory("user://Sets_fanmade/")

	var dir = Directory.new()
	for my_file in res_files:
		if !my_file.ends_with(".json"):
			continue
		if !my_file in user_files:
			dir.copy("res://Sets_fanmade/" + my_file, "user://Sets_fanmade/"+ my_file)


#card database related functions
func get_hero_obligation(hero_id:String):
	#todo error handling
	var hero_data = get_card_by_id(hero_id)
	var hero_set_code = hero_data["card_set_code"]
	var obligation = obligations.get(hero_set_code, null)
	return obligation

func get_alter_ego_data(card_id):
	var my_data = get_card_by_id(card_id)
	var type_code = my_data.get("type_code", "")
	if  type_code == "alter_ego":
		return my_data
	if type_code == "hero":
		var back_code =  my_data.get("back_card_code", "")
		if back_code:
			var alter_ego_data = get_card_by_id(back_code)
			if alter_ego_data.get("type_code", "") == "alter_ego":
				return alter_ego_data
						
		var hero_set = my_data["card_set_code"]
		var card_set_data = cards_by_set.get(hero_set, [])
		for card_data in card_set_data:
			if card_data.get("type_code", "") == "alter_ego":
				return card_data
	return {}

func get_encounter_cards(set_name:String):
	var encounters = cards_by_set.get(set_name.to_lower(), [])
	if !encounters:
		cfc.LOG("encounters missing for set name " + set_name.to_lower() )
	return encounters

#check if a given deck is valid (we must own all cards)
var _last_deck_error_msg := ""
func _is_deck_valid(deck) -> bool:
	_last_deck_error_msg = ""
	var hero_code = deck.get("hero_code", "")
	if !hero_code:
		hero_code = deck.get("investigator_code", "")
	if (not card_definitions.has(hero_code)):
		var hero_name = deck.get("hero_name", hero_code )
		_last_deck_error_msg= tr("MSG_HERO_NOT_IN_DATABASE").format({"hero": hero_name})
		#Note: this error is not a real one when the hero exists in a part
		#of the database that hasn't been loaded. e.g. beta sets or fanmade sets
		#so I deactivated the print_debug here		
		#print_debug(_last_deck_error_msg)
		return false
	var slots: Dictionary = deck["slots"]
	if (not slots or slots.empty()):
		_last_deck_error_msg = tr("MSG_INVALID_DECK")	
		print_debug(_last_deck_error_msg)		
		return false
	for slot in slots:
		if (not card_definitions.has(slot)):
			_last_deck_error_msg = tr("MSG_UNSUPPORTED_CARD_IN_DECK").format({"id": slot}) 
			print_debug(_last_deck_error_msg)
			return false		
	return true




var cache_toc := {}
func get_cache_toc():
	if !cache_toc:
		var result = WCUtils.read_json_file("user://cache/cache_index.json")
		cache_toc = result if result else {}
	return cache_toc

func _is_md5_equal_to_cache(filepath, do_refresh_cache = true, do_save_cache = true) -> bool:
	get_cache_toc()
	var md5 = WCUtils.get_md5(filepath)
	var result:bool = (md5 == cache_toc.get(filepath, ""))

	if do_refresh_cache:
		refresh_md5_cache(filepath, md5, do_save_cache)
	
	return result
	
func refresh_md5_cache(filepath, md5 = "", do_save_cache = true):
	get_cache_toc()	
	if !md5:
		var file: File = File.new()
		md5 = WCUtils.get_md5(filepath)
		file.close()
	cache_toc[filepath] = md5
	if do_save_cache:
		save_cache_toc()
			
func save_cache_toc():
	if is_test_worker():
		return
	get_cache_toc()	
	var file: File = File.new()	
	file.open("user://cache/cache_index.json", File.WRITE)
	file.store_string(JSON.print(cache_toc, '\t'))
	file.close()

func get_cache_filename(filename):
	var cached_filename = {
		"filename": filename
	}.hash()
	cached_filename = "user://cache/" + str(cached_filename) + ".dat"
	return cached_filename	

#deletes cards cache files.
#optional display_container displays a warning message in popu
func clear_cards_cache(display_container= null):
	var cache_folder = "user://cache/"
	var files = CFUtils.list_files_in_directory( cache_folder)
	var dir = Directory.new()
	for file in files:
		dir.remove(cache_folder + file)
	
	must_restart_msg(display_container)

func must_restart_msg(display_container):
	if !display_container:
		return
		
	var message = tr("MSG_RESTART_FOR_CHANGES")
	var msg_dialog:AcceptDialog = AcceptDialog.new()
	msg_dialog.window_title = message
	display_container.add_child(msg_dialog)
	msg_dialog.popup_centered()		

func delete_all_images():
	WCUtils.delete_dir_recursive("user://Sets/images")

func delete_all_user():
	WCUtils.delete_dir_recursive("user://")

func load_script_definition_from_cache(script_file) -> Dictionary:
	if CFConst.DEBUG_DISABLE_SCRIPT_DATABASE_CACHE:
		return {}
	if ! _is_md5_equal_to_cache(script_file):
		return {}	
	var cached_filename = get_cache_filename(script_file)
	var file: File = File.new()	
	var error = file.open(cached_filename, File.READ)
	if error != OK:
		return {}
	var result = file.get_var()
	file.close()
	return result

func save_script_definition_to_cache(script_file, data):
	var cached_filename = get_cache_filename(script_file)

	var file: File = File.new()	
	file.open(cached_filename, File.WRITE)
	file.store_var(data)
	file.close()
	
	file.open(cached_filename + ".human_readable.json", File.WRITE)
	file.store_string(JSON.print(data, '\t'))
	file.close()	
	
# Returns a Dictionary with the combined Script definitions of all set files
func load_script_definitions() -> void:
	var _load_start_time = OS.get_ticks_msec()		
	scripts_loading = true	
	var script_overrides = load(CFConst.PATH_SETS + "SetScripts_All.gd").new()
	var json_macro_data : Dictionary = WCUtils.read_json_file_with_user_override("Sets/_macros.json")
	
	
	var combined_scripts := {}
	
	#load from user first
	var script_definition_files := CFUtils.list_files_in_directory(
				"user://Sets/", CFConst.SCRIPT_SET_NAME_PREPEND, true)
	
	#then we load from resources (their entries will overwrite user ones only if the user entries don't exist)
	script_definition_files += CFUtils.list_files_in_directory(
				"res://Sets/", CFConst.SCRIPT_SET_NAME_PREPEND, true)


	if cfc.get_setting("enable_fanmade_sets"):
		script_definition_files += CFUtils.list_files_in_directory(
				"user://Sets_fanmade/", CFConst.SCRIPT_SET_NAME_PREPEND, true)	

	WCUtils.debug_message("Found " + str(script_definition_files.size()) + " script files")
	var all_script_files_data = []
	var all_cache_valid = true	
	
		
	#preload all scripts from cache		
	for script_file in script_definition_files:
		var prefix_end = script_file.find(CFConst.SCRIPT_SET_NAME_PREPEND) + CFConst.SCRIPT_SET_NAME_PREPEND.length()
		var extension_idx = script_file.find(".")
		var box_name = script_file.substr(prefix_end, extension_idx-prefix_end)	
		if !box_contents_by_name.has(box_name):
			continue
		var json_card_data: Dictionary = load_script_definition_from_cache(script_file)
		var index = {"file": script_file, "box_name": box_name, "data": json_card_data, "cache_valid": true}	
		if !json_card_data:
			index["cache_valid"] = false
			all_cache_valid = false
		all_script_files_data.append(index)	
	
	#if no change, we load scripts from the global cache
	if all_cache_valid:
		var tmp1 = load_data_from_cache("set_scripts")
		var tmp2 = load_data_from_cache("unmodified_set_scripts")
		if tmp1 and tmp2 and (typeof(tmp1) == TYPE_DICTIONARY) and (typeof(tmp2) == TYPE_DICTIONARY):
			set_scripts = tmp1
			signal_registration_cache = {}
			unmodified_set_scripts = tmp2
		else:
			all_cache_valid = false
			print_debug("WARNING: caches were valid but there's been an issue loading set_scripts and unmodified_set_scripts")
	
	if !all_cache_valid:			
		for script_index_data in all_script_files_data:
			var script_file = script_index_data["file"]
			var json_card_data = script_index_data["data"]
			var box_name = script_index_data["box_name"]
			
			if !script_index_data["cache_valid"]:
				json_card_data = WCUtils.read_json_file(script_file)
				#delete comments from dictionary
				WCUtils.erase_key_recursive(json_card_data, "_comments")
				var local_macros = json_card_data.get("_macros", {})
				json_card_data.erase("_macros")
				json_card_data = WCUtils.replace_macros(json_card_data, local_macros, json_macro_data)
				
				#we don't support "response" yet but want to in the future. For now they're just interrupts
				json_card_data = WCUtils.search_and_replace (json_card_data, "response", "interrupt", true)
				json_card_data = WCUtils.search_and_replace (json_card_data, "response_", "interrupt_")
				#other replacements
				#bugfix: replace "floats" to "ints"
				json_card_data = WCUtils.replace_real_to_int(json_card_data)
				
				#discard as a cost when the next step is to count boost icons
				
				save_script_definition_to_cache(script_file, json_card_data)
				
	#			var _text = to_json(json_card_data)
	#			var file = File.new()
	#			var fname = "user://log_" + box_name + ".json"
	#			file.open(fname, File.WRITE)
	#			file.store_string(_text)
	#			file.close() 

			for fuzzy_card_name in json_card_data.keys():
				var card_info = retrieve_card_info_from_fuzzy_name(fuzzy_card_name)
				var card_name = card_info["name"]
				var card_code = card_info["code"]	
				if card_code:
					if not combined_scripts.get(card_code): #this ensures the first data that was read gets precedence
						var script_data = json_card_data[fuzzy_card_name]
						combined_scripts[card_code]	= script_data
				else:
					var card_datas = box_contents_by_name[box_name].get(card_name, [])
					if !card_datas:
						var error_msg = "scripting for non existing card: " + card_name + ". Check case, character subname, etc..."
						print_debug(error_msg)
						#cfc.emit_signal("json_parse_error", error_msg)				
					for card_data in card_datas:
						var card_id = card_data["_code"]
						if not combined_scripts.get(card_id):  #this ensures the first data that was read gets precedence
							var script_data = json_card_data[card_name]
							combined_scripts[card_id]= script_data.duplicate(true)	
				
		#once everything is loaded, fill the script of cards that are duplicates
		#we only fill with duplicate data if we don't already have info on this card
		for card_id in duplicates:
			var duplicate_of = duplicates[card_id]
			if not combined_scripts.get(card_id):
				var duplicate_data = combined_scripts.get(duplicate_of, {})	
				combined_scripts[card_id] = duplicate_data.duplicate(true)	

		for card_id in card_definitions.keys():
			var card_script = script_overrides.get_scripts(combined_scripts, card_id)
			var unmodified_card_script = script_overrides.get_scripts(combined_scripts, card_id, false)
	#		print(unmodified_card_script)
			if not card_script.empty():
				combined_scripts[card_id] = card_script
				signal_registration_cache.erase(card_id)
				set_scripts[card_id] = card_script
				unmodified_set_scripts[card_id] = unmodified_card_script
	
		save_data_to_cache(set_scripts, "set_scripts")
		save_data_to_cache(unmodified_set_scripts, "unmodified_set_scripts")
	else:
		#cache was valid
		print_debug("INFO: set_scripts and unmodified_set_scripts loaded from cache")
			
	#load additional stuff
	load_deck_definitions()
	_sanity_check_scripts()
	
	scripts_loading = false	
	var load_end_time = OS.get_ticks_msec()	
	print_debug("DEBUG INFO:Load Script Definitions time = %sms" % [str(load_end_time - _load_start_time)])
		
	emit_signal("scripts_loaded")

func _sanity_check_scripts():
	if !OS.has_feature("debug"):
		return
		
	var file = File.new()
	file.open("user://scripts_sanity_check.txt", File.WRITE)
	for card_id in set_scripts:
		var card_data = get_card_by_id(card_id)
		if !card_data:
			continue
		var card_name = card_data["Name"]
		var scripts = set_scripts[card_id]
		for trigger in scripts:
			var script = scripts[trigger]
			match typeof(script):
				TYPE_DICTIONARY:
					for state in ["all", "pile", "hand", "board"]:
						var result = ""
						var scripts_list = script.get(state, [])
						if !scripts_list:
							continue
						match typeof(scripts_list):
							TYPE_DICTIONARY:
								for key in scripts_list:
									result += _sanity_check_script(scripts_list[key], trigger)
							TYPE_ARRAY:
								result += _sanity_check_script(scripts_list, trigger)
							_:
								continue
						if result:
							result = card_name + " - " + card_id + " " + result			
							file.store_string(result + "\n")
				TYPE_ARRAY:
					pass
					#todo
				_:
					pass
	file.close()	

func _sanity_check_script(scripts_array, trigger):
	var result = ""
	match typeof(scripts_array):
		TYPE_ARRAY:
			for script in scripts_array:
				var script_name = script.get("name", "")
				#all scripts except alterants should have a name
				if !script_name and !trigger in ["alterants", "boost_alterants", "script_alterants"]:
					result += "script_name missing\n"
					return result
				var subject = script.get("subject", "")
				var is_cost = script.get("is_cost", false)
				match subject:
					"discard_until":
						if is_cost:
							result += "Warning: discard_until should probably not be a cost. check Return the Favor in SetScripts_sm.json to see how to express discard_until as a cost\n"
			return result
		TYPE_DICTIONARY:
			pass
			#TODO
		_:
			pass
			#TODO
	return result

func retrieve_card_info_from_fuzzy_name(fuzzy_card_name):
	var card_name = fuzzy_card_name.strip_edges()
	var card_code = ""
	if "#" in card_name:
		var values = card_name.split("#")
		card_code = values[values.size()-1].strip_edges()
		values.resize(values.size()-1)
		card_name = values.join("#").strip_edges()
	return {
		"name" : card_name,
		"code" : card_code	
	}

func enrich_window_title(selectionWindow, script, title:String) -> String:
	var result:String = title
	var script_definitions = script.script_definition
	var script_name = script_definitions.name
	var forced_title = script_definitions.get("display_title", "")
	var owner = script.owner
		
	if (forced_title):
		result = forced_title + " - " + result
	else:	
		result = owner.get_display_name() + " - " + result
	
	var additional_constraints_str = selectionWindow.additional_constraints_to_text()
	if additional_constraints_str:
		additional_constraints_str = " (" + additional_constraints_str + ")"
	
	match script_name:
		"enemy_attack":
			var target_str = ""
			if script.trigger_details.has(SP.TRIGGER_TARGET_HERO):
				target_str = " " +  script.trigger_details.get(SP.TRIGGER_TARGET_HERO)
			var suffix = tr("LBL_CHOOSE_DEFENDER")
			var activity_script = gameData.get_latest_activity_script()
			if activity_script.script_definition.has("chosen_defender"):
				var defender = activity_script.get_property("chosen_defender")
				var defender_name = defender.canonical_name
				suffix = tr("LBL_CHOOSE_ADDITIONAL_DEFENDER")
				suffix = suffix.replace("{defender_name}", defender_name)
			result = tr("LBL_ENEMY_ATTACKS").format({"enemy": owner.get_display_name(), "target": target_str, "prompt": suffix})
		"pay_as_resource":
			result = tr("LBL_PAY_RESOURCES").format({"card": owner.get_display_name(), "n": selectionWindow.selection_count, "constraints": additional_constraints_str}) 
	match forced_title:
		"__end_phase_discard__":
			var cancel_str = "."
			if selectionWindow.cancel_button.visible:
				cancel_str = tr("LBL_OR_CANCEL_KEEP_HAND")
			result = tr("LBL_END_PHASE_DISCARD").format({"name": owner.get_display_name()}) + cancel_str			
		"__mulligan__":
			var cancel_str = "."
			if selectionWindow.cancel_button.visible:
				cancel_str = tr("LBL_OR_CANCEL_KEEP_HAND")
			result = tr("LBL_MULLIGAN") + cancel_str	
			result = result.replace("{name}", owner.get_display_name())		
	return result;

#A poor man's mechanism to pass parameters betwen scenes
func set_next_scene_params(params : Dictionary):
	next_scene_params = params.duplicate()
	
func get_next_scene_params() -> Dictionary:
	return next_scene_params

var _img_filename_cache:= {}
# These functions live here for lack of a better place. Todo create classes?
func get_img_filename(card_id) -> String:
	if (not card_id):
		print_debug("CFCExtended: no id passed to get_img_filename")
		return ""
	var card = get_card_by_id(card_id)
	if (not card):
		print_debug("CFCExtended: couldn't find card matching id" + card_id)
		return ""	
		
	var card_code = card["_code"]
	var card_set = card["_set"]
	if !(card_code and card_set):
		return ""
		
	var key = card_set + "_" + card_code
	#the alternate art the player chose, if its image is on disk
	var alt_art = get_selected_alt_art(card_code)
	if alt_art:
		var alt_key = key + "|" + alt_art
		if !_img_filename_cache.has(alt_key):
			_img_filename_cache[alt_key] = find_alt_img_file(card_code, alt_art)
		if _img_filename_cache[alt_key]:
			return _img_filename_cache[alt_key]

	if _img_filename_cache.has(key):
		return _img_filename_cache[key]
	
	#load from language specific folder
	var dl_language = gameData.cardImageDownloader.get_dl_lang()
	var basepath = "Sets/images/"
	if dl_language and dl_language != "en":
		basepath = "Sets/images_" + dl_language + "/"
		
	var filename = basepath + card_set + "/" + card_code + ".png"
	var file = File.new()
	for prefix in["user://", "res://"]: #user has priority
		if file.file_exists(prefix + filename):	
			_img_filename_cache[key] = prefix + filename
			return _img_filename_cache[key]
	
	for prefix in["user://", "res://"]: #user has priority
		if ResourceLoader.exists(prefix + filename):	
			_img_filename_cache[key] = prefix + filename
			return _img_filename_cache[key]
	
	#if we didn't find it, we still set it to its final destination of user folder, 
	#which will direct the system to download it there
	_img_filename_cache[key] = "user://" + filename
	return _img_filename_cache[key] #todo return graceful fallback

#where the alternate art "art_name" of a card is stored for a language:
#user://Sets/images[_lang]/<box>/<card id>_<art key>.png
func get_alt_img_filename(card_id, art_name, lang = "en") -> String:
	var card = get_card_by_id(card_id)
	if !card or !card.get("_set", ""):
		return ""
	var folder = "Sets/images/" if (!lang or lang == "en") else "Sets/images_" + lang + "/"
	return "user://" + folder + card["_set"] + "/" + card["_code"] + "_" + WCUtils.alt_art_key(art_name) + ".png"

#the file of an alternate art on disk, in the download language only (an
#art missing in that language isn't offered, the normal art is shown).
#"" if not downloaded
func find_alt_img_file(card_id, art_name) -> String:
	var filename = get_alt_img_filename(card_id, art_name, gameData.cardImageDownloader.get_dl_lang())
	return filename if (filename and WCUtils.file_exists(filename)) else ""

#the alternate arts of a card (names, in the json's order)
func get_alt_arts(card_id) -> Array:
	var card = get_card_by_id(card_id)
	return card.get("alt_art", {}).keys() if card else []

#the alternate arts of a card whose image is on disk
func get_available_alt_arts(card_id) -> Array:
	var result = []
	for art_name in get_alt_arts(card_id):
		if find_alt_img_file(card_id, art_name):
			result.append(art_name)
	return result

#the alternate art chosen for a card (settings "alt_art"), "" for the normal one
func get_selected_alt_art(card_id) -> String:
	var selection = game_settings.get("alt_art", {})
	if typeof(selection) != TYPE_DICTIONARY:
		return ""
	return str(selection.get(card_id, ""))

func set_selected_alt_art(card_id, art_name) -> void:
	var selection = game_settings.get("alt_art", {})
	if typeof(selection) != TYPE_DICTIONARY:
		selection = {}
	if art_name:
		selection[card_id] = art_name
	else:
		selection.erase(card_id)
	set_setting("alt_art", selection)
	invalidate_card_images(card_id)

#the _side_icons_meta of the alternate art shown for a card (it replaces the
#card's), null if its normal art is shown
func get_alt_art_side_icons_meta(card_id):
	var alt_art = get_selected_alt_art(card_id)
	if !alt_art or !find_alt_img_file(card_id, alt_art):
		return null
	var card = get_card_by_id(card_id)
	return card.get("alt_art", {}).get(alt_art, {}).get("_side_icons_meta", {})

#the card's wc_meta (_cdb_patches: portrait area...), with the keys of the
#alternate art shown replacing the card's: its "wc_meta" in
#_alternate_art.json, e.g. {"portrait": {"x", "y", "w", "h"}} when the face
#is elsewhere on that art
func get_wc_meta(card_id) -> Dictionary:
	var card = get_card_by_id(card_id)
	if !card:
		return {}
	var result: Dictionary = card.get("wc_meta", {})
	var alt_art = get_selected_alt_art(card_id)
	if alt_art:
		var alt_meta = card.get("alt_art", {}).get(alt_art, {}).get("wc_meta", {})
		if alt_meta and find_alt_img_file(card_id, alt_art):
			result = result.duplicate()
			for key in alt_meta:
				result[key] = alt_meta[key]
	return result

#forgets the image file and textures of a card (its art changed, or was
#downloaded)
func invalidate_card_images(card_id) -> void:
	var card = get_card_by_id(card_id)
	if !card:
		return
	var prefix = card.get("_set", "") + "_" + card.get("_code", "")
	for key in _img_filename_cache.keys():
		if key == prefix or key.begins_with(prefix + "|"):
			_img_filename_cache.erase(key)
	var in_name = "/" + card.get("_code", "")
	for cache in [_card_texture_cache, _cropped_texture_cache, _full_texture_cache]:
		for key in cache.keys():
			if in_name in str(key):
				cache.erase(key)

func change_locale(new_locale):
	var old_locale = TranslationServer.get_locale()
	if old_locale == new_locale:
		return
	cfc.set_setting("lang", new_locale)
	TranslationServer.set_locale(new_locale)
	load_card_translations()
	#clear image caches
	_card_texture_cache = {}
	_cropped_texture_cache = {}
	_full_texture_cache = {}
	_img_filename_cache = {}		
	
	emit_signal("locale_changed", new_locale)

func load_card_translations():
	var locale = TranslationServer.get_locale()
	if card_translations.has(locale):
		return
	var translation_filename = "card_data_" + locale + ".json"	
	var tr_json = WCUtils.read_json_file_with_user_override("Lang/" + translation_filename)
	for card_id in tr_json:
		var card_data = tr_json[card_id]
		if card_data.has("text"):
			card_data["text"] =  text_cleanup(card_data["text"])
			card_data["text"] = convert_to_bbcode(card_data["text"])
	card_translations[locale] = tr_json
	


func get_villain_portrait(card_id, callback_owner = null) -> Texture:
	var default_area = 	Rect2 ( 65, 45, 155, 155 )
	var area = default_area
	
	var card_data = get_card_by_id(card_id)
	var meta_info = get_wc_meta(card_id).get("portrait", {}) if card_data else {}
	if meta_info:
		area = Rect2(
			meta_info.get("x", default_area.position.x),
			meta_info.get("y", default_area.position.y),
			meta_info.get("w", default_area.size.x),
			meta_info.get("h", default_area.size.x)
		)	
	
	var result = get_sub_texture(card_id, area)
	if result:
		return result
	if callback_owner:
		gameData.urgent_image_download(card_id, callback_owner)		
	return fallback_villain_portrait(card_id, default_area)
	
func fallback_villain_portrait(_card_id, area) -> Texture:
	var filename = "res://assets/other/villain_card.png"
	var texture = get_external_texture(filename)
	var sub_tex= _get_cropped_texture(texture , area)
	return sub_tex	

func get_scheme_portrait(card_id) -> Texture:
	var real_id = card_id			
	var area = 	Rect2 ( 55, 15, 200, 155 )
	return get_sub_texture(real_id, area)

#card id -> its scheme portrait the right way up
var _upright_scheme_portraits := {}

#a scheme's portrait the right way up. A horizontal card's image is stored
#portrait (turned counterclockwise when downloaded, CardImageDownloader), and
#get_scheme_portrait crops it as stored: ScenarioSelect turns its picture by
#90 degrees. Here the crop itself is turned clockwise
func get_upright_scheme_portrait(card_id) -> Texture:
	if _upright_scheme_portraits.has(card_id):
		return _upright_scheme_portraits[card_id]
	var texture = get_scheme_portrait(card_id)
	if !texture:
		return null
	var card_data = get_card_by_id(card_id)
	if !card_data or !card_data.get("_horizontal", false) or !(texture is AtlasTexture):
		return texture
	var atlas = texture.get_atlas()
	var image = atlas.get_data() if atlas else null
	if !image:
		return texture
	image = WCUtils.rotate_90(image.get_rect(texture.get_region()))
	var result = ImageTexture.new()
	result.create_from_image(image)
	_upright_scheme_portraits[card_id] = result
	return result
	
func get_hero_portrait(card_id, callback_owner = null) -> Texture:
	
	var default_area:Rect2 = 	Rect2 ( 60, 40, 170, 180 )
	var area = default_area
	var card_data = get_card_by_id(card_id)

	var meta_info = get_wc_meta(card_id).get("portrait", {}) if card_data else {}
	if meta_info:
		area = Rect2(
			meta_info.get("x", default_area.position.x),
			meta_info.get("y", default_area.position.y),
			meta_info.get("w", default_area.size.x),
			meta_info.get("h", default_area.size.x)
		)
	var result = get_sub_texture(card_id, area)
	if result:
		return result
	#if we failed, assume we need to download the picture
	#then callback the caller
	if callback_owner:
		gameData.urgent_image_download(card_id, callback_owner)
	return fallback_hero_portrait(card_id, default_area)


func fallback_hero_card_texture(_card_id) -> Texture:
	var filename = "res://assets/other/hero_card.png"
	var texture = get_external_texture(filename)
	return texture
		
func fallback_hero_portrait(card_id, area) -> Texture:
	var texture = fallback_hero_card_texture(card_id)
	var sub_tex= _get_cropped_texture(texture , area)
	return sub_tex		
	
func get_sub_texture(card_id, area):
	if cfc.get_setting("disable_card_images"):
		return null
			
	var filename = get_img_filename(card_id)
	var texture = get_external_texture(filename)
	if !texture:
		return null
	var sub_tex= _get_cropped_texture(texture , area)
	return sub_tex		

func instance_ghost_card(original_card, controller_id) -> Card:
	var card_id = original_card.canonical_id
	#var owner_id = original_card.get_owner_hero_id()
	var card = ._instance_card(card_id)
	card.set_script(load("res://src/wc/GhostCard.gd"))

	#ghost cards are created when the real card's alterants are refreshed
	#(frame timing): their guid comes from the real card, not from the shared
	#counter (see GUID.set_local_guid)
	var _guid = guidMaster.set_local_guid(card, "guid_ghost_" \
			+ str(guidMaster.get_guid(original_card)).trim_prefix("guid_") + "_" + str(controller_id))
	card.init_owner_hero_id(controller_id)
	card.set_controller_hero_id(controller_id)	

	card.canonical_name = card_definitions[card_id]["Name"]
	card.canonical_id = card_id	
	card.set_real_card(original_card)	
	
	return card

func instance_card(card_id: String, owner_id:int) -> Card:
	if (!card_definitions.has(card_id)):
		#TODO error handling
		var _error = 1
		return null
		
	var card = ._instance_card(card_id)
	#TODO We set GUID here in the hope that all clients create their cards in the exact 
	#same order. This might be a very flawed assertion could need a significant overhaul
	#we also don't assign a GUID to cards created without an owner, those are usually
	#used for local targeting, etc...
	if (owner_id >=0):	
		var _guid = guidMaster.set_guid(card)
	card.init_owner_hero_id(owner_id)
	card.set_controller_hero_id(owner_id)
	#a card created once the game has started (the other side of a double
	#sided card, flip_doublesided_card: Enemy of My Enemy's Magneto) joins
	#the list of the cards that can alter properties, made at the start of
	#the game (Board START_GAME). Otherwise its alterants are never read:
	#Magneto counted against the ally limit
	if owner_id >= 0 and CFScriptUtils.is_alterants_super_cache_initialized():
		CFScriptUtils.add_update_alterant_super_cache_object(card)
		flush_cache()
	
	return card

var _unique_cards_count = 0
func count_unique_cards():
	if _unique_cards_count:
		return _unique_cards_count
	var count = card_definitions.size() 
	count = count - duplicates.size()
	for card_id in unmodified_set_scripts:
		if unmodified_set_scripts[card_id].has("TODO"):
			count -=1
	_unique_cards_count = count
	return _unique_cards_count
	
	
#card here is either a card id or a card name, we try to accomodate for both
func get_corrected_card_id (card, constraints = {}, fuzzy_fallback = true) -> String:
	return WCUtils.get_corrected_card_id(card,constraints, fuzzy_fallback)


var _cached_printed_text = {}
func get_printed_text_data(card_id, locale = ""):
	if !locale:
		locale = TranslationServer.get_locale().to_lower()
	
	if !_cached_printed_text.has(locale):
		_cached_printed_text[locale] = {}
			
	if !_cached_printed_text[locale].has(card_id):
		var final_data = {}
		var full_text:String = WCUtils.get_translated_property(card_id, "text", locale)
		
		#remove boost text delimiter
		full_text = full_text.replace("\n[hr /]\n*", "\n")
		full_text = full_text.trim_prefix(" ")
		full_text = full_text.trim_suffix(" ")	
		
		var cr_paragraphs = full_text.split("\n")
			
		var pre_paragraphs = full_text.split("[b]")
		var paragraphs:Array = []


		for j in pre_paragraphs.size():
			pre_paragraphs[j] = pre_paragraphs[j].trim_prefix(" ")
			pre_paragraphs[j]  = pre_paragraphs[j].trim_suffix(" ")
			pre_paragraphs[j]  = pre_paragraphs[j].replace("\"","")

		#address the case where triggers start with [i]something[/i] -
		var i = 1
		var processed_paragraphs = []
		var prefixes = [""]
		for paragraph in pre_paragraphs:
			if paragraph.ends_with("-"):
				var pos = paragraph.find_last("[i]")
				if pos < 0: 
					pos = 0
				if i < pre_paragraphs.size():
					prefixes.append(paragraph.substr(pos))
					paragraph = paragraph.replace(prefixes[i], "")
			elif paragraph.begins_with("[i]"):
				var end_pos = paragraph.find("-")
				if end_pos >= 0:
					prefixes[i-1] = paragraph.substr(0, end_pos + 1)
					paragraph = paragraph.replace(prefixes[i-1], "")				
			else:
				prefixes.append("")
			processed_paragraphs.append({"paragraph": paragraph})				
			i+= 1	
		for j in processed_paragraphs.size():
			processed_paragraphs[j]["prefix"] = prefixes[j]
			
		pre_paragraphs = processed_paragraphs
		#some lines contain "[b]" which are not actually section names
		#so we need to make sure that sections actually also are delimited by a 
		# carriage return somewhere (or beginning/end of card text)
		#this is what this piece of code attempts to do
		#example:
		#"Permanent. Setup\n* [b]Forced Response[/b]: After attached villain activates against you, resolve the [b]Special[/b] ability of each [i]infinity stone[/i] in play. Otherwise, put the top card of the [i]infinity stone[/i] deck into play."
		var previous = {}
		for paragraph_data in pre_paragraphs:
			var paragraph = paragraph_data["paragraph"]
			paragraph = paragraph.trim_prefix(" ")
			paragraph = paragraph.trim_suffix(" ")
			var previous_str = previous.get("paragraph", "")			
			if previous_str:
				if !"\n" in previous_str:					
					previous["paragraph"] = previous_str + "[b]" +  paragraph
					previous["prefix"]= previous["prefix"] + paragraph_data["prefix"]
				else:
					previous_str = previous_str.strip_edges()
					previous_str = previous_str.trim_prefix("*")
					previous_str = previous_str.trim_suffix("*")	
					paragraphs.append({"prefix": previous["prefix"], "paragraph": previous_str.strip_edges()})
					previous = paragraph_data
			else:
				previous = paragraph_data
		if previous.get("paragraph", ""):
			var previous_str = previous["paragraph"]
			previous_str = previous_str.strip_edges()
			previous_str = previous_str.trim_prefix("*")
			previous_str = previous_str.trim_suffix("*")				
			paragraphs.append({"prefix": previous["prefix"], "paragraph": previous_str.strip_edges()})


		i = 0
		for paragraph_data in paragraphs:
			var paragraph = paragraph_data["paragraph"]
			var prefix = paragraph_data["prefix"]
			if !paragraph:
				continue
			var paragraph_l:String = paragraph.to_lower()
			if prefix:
				var _tmp = 1
			var pref_and_paragraph = prefix + paragraph
			var position = paragraph.findn("[/b]")
			if position == -1:
				var found_keyword = false
				if i == 0: #first line might be the traits and keywords line
					for keyword in CFConst.AUTO_KEYWORDS.keys():
						if paragraph_l.begins_with(keyword):
							final_data["keywords"] = pref_and_paragraph
							found_keyword = true
							break
				if !found_keyword:
					if !final_data.has("generic"):
						 final_data["generic"] = ""
					else:
						final_data["multiple_generic"] = true
					final_data["generic"] += pref_and_paragraph
			else:
				var paragraph_name = paragraph_l.substr(0, position)
				#due to some typos, some sections have the ":" inside the bold, others don't
				#e.g. <b>When Revealed:</b> and <b>When Revealed</b>: are both possible occurrences
				paragraph_name = paragraph_name.replace(":", "")
				paragraph_name = cfc.remove_bbcode(paragraph_name)				
				paragraph_name = paragraph_name.strip_edges() 
				if !final_data.has(paragraph_name):
						final_data[paragraph_name] = ""
				else:
					final_data["multiple_" + paragraph_name] = true
					paragraph_name = paragraph_name + "2"
					final_data[paragraph_name] = ""
				var bold = "" if paragraph.begins_with("[b]") else "[b]"	
				final_data[paragraph_name] += prefix + bold + paragraph
			i+= 1		

		final_data["all"] = full_text
		final_data["all_excluding_keywords"] = full_text
		if final_data.has("keywords"):
			final_data["all_excluding_keywords"] = full_text.replace(final_data["keywords"], "")

		var count = 0
		for paragraph in cr_paragraphs:
			var words = paragraph.split(" ")
			if words:
				count+=1
				var first_word = words[0]
				first_word = first_word.to_lower()+ "..."
				first_word = cfc.remove_bbcode(first_word)
				final_data[first_word] = paragraph
				final_data["paragraph_" + str(count)] = paragraph
	
		_cached_printed_text[locale][card_id] = final_data
	
	return _cached_printed_text[locale][card_id]



#this precaches files on the system due to a bug in Godot
#see https://github.com/godotengine/godot/issues/87274	
var _cached_filesystem: Dictionary = {}

func _cache_filesystem():
	for folder in ["res://Test", "res://Sets", "res://Sets_fanmade", "res://Decks"]:
		var list = CFUtils.list_files_in_directory(folder)
		_cached_filesystem[folder] = list
		_cached_filesystem[folder+ "/"] = list

#Loads PCK files for additional resources
func preload_pck():
	_cache_filesystem()
	

	
	var file = File.new()
	

	#checks if usr pck are marked for deletion and deletes them appropriately
	WCUtils.check_delete_all_pck()


	#CFUtils.list_files_in_directory seems to not work when in "executable" mode for the res:// folder
	#instead we have to force to the OS listing
	var res_folder = "res://"
	if OS.has_feature("standalone"):
		res_folder = OS.get_executable_path().get_base_dir()

	#for each set, try to load package files for it
	#loading data from a file overrides the previous one, so a package file
	#has higher priority (its content will override previously loaded ones if they exist)
	#lower priority <<< higher priority
	#res pck <<< res zip <<< user pck <<< user zip
	#user files have priority to let users put mods in their user folder
	#zip files have priority because I have found they have better compatibility
	# (pck files will refuse to load if wrong godot version number for example)
	# see https://www.reddit.com/r/godot/comments/11pfoon/comment/jbxyp2x/		
	for folder in [res_folder, "user://", "user://Mods/"]:			
		var delete_on_error = (folder.begins_with("user://"))		
		for format in [".pck", ".zip"]:
			var files = CFUtils.list_files_in_directory(folder, "", true, format)
			for filename in files:
				#skip actual pck for the game, to avoid loading it twice
				if filename.to_lower().begins_with("res://wc"):
					continue			
				if file.file_exists(filename):
					if delete_on_error:
						var _success_res = WCUtils.load_resource_pack_erase_on_failure(filename)
					else:
						var _success_res = ProjectSettings.load_resource_pack(filename)

	#HTML5 has a problem loading files so we go another route
	if OS.get_name() == "HTML5":
		ProjectSettings.load_resource_pack("res://mods/images.zip")	

	return

func play_sfx(string):
	gameData.play_sfx(string)

#
# Network related functions
#

var _network_id = 0
func get_network_unique_id():
	if _network_id:
		 return _network_id
	if gameData.is_multiplayer_game:
		if !get_tree():
			return 1
		_network_id = get_tree().get_network_unique_id()
		return _network_id
	return 1
	
func is_game_master() -> bool:	
	if !gameData.is_multiplayer_game:
		return true
	return get_tree().is_network_server() 

var _log_buffer := ""
func INIT_LOG():
	var file = File.new()
	var network_id = cfc.get_network_unique_id() if get_tree().has_network_peer() else 0
	var player = gameData.get_player_by_network_id(network_id) if network_id else null
	var player_id = player.get_id()	if player else 0
	var filename = "user://log_" + str(player_id) + get_test_shards().file_suffix() + ".txt"
	if (file.file_exists(filename)):
		return
	file.open(filename, File.WRITE)
	file.close() 	
	
func LOG(to_print:String, forced = false):
	if !cfc._debug and !forced and !CFConst.FORCE_LOGS:
		return
	_log_buffer+= Time.get_datetime_string_from_system() + " - " + to_print + "\n"	
	if _log_buffer.length() < 2000 and !forced:
		return
	FLUSH_LOG()
	
func FLUSH_LOG():
	INIT_LOG()
	var file = File.new()
	var network_id = cfc.get_network_unique_id() if get_tree().has_network_peer() else 0
	var player = gameData.get_player_by_network_id(network_id)  if network_id else null
	var player_id = player.get_id()	if player else 0
	file.open("user://log_" + str(player_id) + get_test_shards().file_suffix() + ".txt", File.READ_WRITE)
	file.seek_end()
	file.store_string(_log_buffer + "\n")
	file.close() 
	_log_buffer = ""

func LOG_VARIANT(to_print, forced = false):
	var my_json_string = JSON.print(to_print, '\t')
	LOG(my_json_string, forced)
	
func LOG_DICT(to_print:Dictionary, forced = false):
	var my_json_string = JSON.print(to_print, '\t')
	LOG(my_json_string, forced)
	
func add_ongoing_process(object, description:String = ""):
	if (!description):
		if typeof(object) == TYPE_DICTIONARY:
			description = "dictionary"
		else:
			description = object.get_class()
		
	if (!_ongoing_processes.has(object)):
		_ongoing_processes[object] = {}
	if (!_ongoing_processes[object].has(description)):
		_ongoing_processes[object][description] = 0	

	_ongoing_processes[object][description] +=1
	return _ongoing_processes[object][description]
	
func remove_ongoing_process(object, description:String = ""):
	if (!description):
		if typeof(object) == TYPE_DICTIONARY:
			description = "dictionary"
		else:
			description = object.get_class()
		
	if (!_ongoing_processes.has(object)):
		return 0
		
	if (!_ongoing_processes[object].has(description)):
		return 0
				
	_ongoing_processes[object][description] -=1
	if (!_ongoing_processes[object][description]):
		_ongoing_processes[object].erase(description)
		if !_ongoing_processes[object]:
			var _found = _ongoing_processes.erase(object)
		return 0
	return _ongoing_processes[object][description]
	
func is_process_ongoing() -> int:
	return _ongoing_processes.size()	

func reset_ongoing_process_stack():
	_ongoing_processes = {}

func add_debug_yielded(function, details):
	_debug_yielded_id += 1
	_debug_yielded[_debug_yielded_id] ={
			"function": function,
			"details": details
		}
	return _debug_yielded_id

func remove_debug_yielded(id):
	_debug_yielded.erase(id)
	return


func count_players():
	return gameData.get_team_size()

func buttons_grab_focus_on_mouse_entered(node):
	if node as Button:
		if !node.is_connected("mouse_entered", node, "grab_focus"):
			node.connect("mouse_entered", node, "grab_focus")
	if node.has_method("get_children"):
		for child in node.get_children():
			buttons_grab_focus_on_mouse_entered(child)

var stretch_mode = -1
func get_screen_stretch_mode():
	if stretch_mode >=0:
		return stretch_mode
	var stretch_mode_str = ProjectSettings.get_setting("display/window/stretch/mode")
	match stretch_mode_str:
		"viewport":
			stretch_mode = SceneTree.STRETCH_MODE_VIEWPORT
		"2d":
			stretch_mode = SceneTree.STRETCH_MODE_2D
		_:	
			stretch_mode = SceneTree.STRETCH_MODE_DISABLED
	return stretch_mode

func v1_newer_than_v2(v1, v2):
	var v1_array = v1.split(".")
	var v2_array = v2.split(".")
	
	for i in v1_array.size():
		if v2_array.size() <= i:
			return true
		var v1_int = int(v1_array[i])
		var v2_int = int(v2_array[i])
		if v1_int < v2_int:
			return false
		if v1_int > v2_int:
			return true
	return false

func is_modal_event_ongoing():
	if get_modal_menu():
		return true
	if gameData.is_ongoing_blocking_announce():
		return true
	return false

func _rpc(object, func_name, arg0=null,
	arg1 =null,
	arg2 =null,
	arg3 =null,
	arg4 =null,
	arg5 =null,
	arg6 = null,
	arg7 = null,
	arg8 = null,
	arg9 = null):

	var params = []
	for i in [arg0, arg1, arg2, arg3, arg4, arg5, arg6, arg7, arg8, arg9]:
		if i== null:
			break
		params.append(i)

	if gameData.is_multiplayer_game:
		networkManager.send_rpc(object, 0, func_name, params)
	else:
		#object.callv(func_name, params)
		call_deferred("_deliver_local_rpc", _local_rpc_generation, object, func_name, params)
func _rpc_id(object, client_id, func_name, arg0=null,
	arg1 =null,
	arg2 =null,
	arg3 =null,
	arg4 =null,
	arg5 =null,
	arg6 = null,
	arg7 = null,
	arg8 = null,
	arg9 = null):

	var params = []
	for i in [arg0, arg1, arg2, arg3, arg4, arg5, arg6, arg7, arg8, arg9]:
		if i== null:
			break
		params.append(i)

	if gameData.is_multiplayer_game:
		networkManager.send_rpc(object, client_id, func_name, params)
	else:
		call_deferred("_deliver_local_rpc", _local_rpc_generation, object, func_name, params)

#Single player: _rpc and _rpc_id are deferred calls. A stack message sent
#just before a game is cleaned up (e.g. the reply to a script request made
#by the last action of a test) would otherwise be delivered to the next game
#and corrupt it (test_1p_base_next_phase -> test_1p_bishop_bishops_uniform
#stuck in VILLAIN_ACTIVATES). cleanup_post_game() calls
#cancel_pending_stack_rpcs(), and stack messages queued before that are dropped.
#Only the stack's: other deferred calls queued around a game load (e.g. the
#test suite's initialize_clients_test) must still run.
#Not covered: multiplayer, where the messages are network packets in flight.
var _local_rpc_generation := 0
func cancel_pending_stack_rpcs():
	_local_rpc_generation += 1

func _deliver_local_rpc(generation, object, func_name, params):
	if !is_instance_valid(object):
		return
	if generation != _local_rpc_generation and object == gameData.theStack:
		LOG("{flow} dropping stack message from a previous game: " + func_name, true)
		return
	object.callv(func_name, params)

func get_rpc_sender_id():
	if gameData.is_multiplayer_game:
		return get_tree().get_rpc_sender_id()
	return 1

# Ensures proper cleanup when a card is queue_free() for any reason
func _on_tree_exiting():	
	FLUSH_LOG()

func _notification(what):
	if what == MainLoop.NOTIFICATION_WM_QUIT_REQUEST:
		FLUSH_LOG()
	
func quit_game() -> void:	
	.quit_game()
	gameData.cleanup_post_game()

	# Main was only queue_free()'d: its cards (and their detached nodes) are
	# still alive at this point, so printing now lists every card in a pile.
	# Wait until the deletion queue has been flushed.
	_print_stray_nodes_after_cleanup()

func _print_stray_nodes_after_cleanup():
	# queued deletions are processed at the end of the frame
	yield(get_tree(), "idle_frame")
	yield(get_tree(), "idle_frame")
	print_debug("printing Stray nodes:")
	cfc.print_stray_nodes()
	print_debug("End of Stray nodes")

func get_all_cards_from_containers(container_names) -> Array:
	if !container_names:
		var _error = 1
		print_debug("missing parameter in get_all_cards_from_containers")
		return []
			
	if (typeof(container_names) != TYPE_ARRAY):
		container_names = [container_names]
			
	#handle the "any_" use case
	var to_replace = []
	for container_name in container_names:
		if container_name.begins_with("any_"):
			to_replace.append(container_name)
	for container_name in to_replace:
		var prefix = container_name.replace("any_", "")
		container_names.erase(container_name)
		for i in gameData.get_team_size():
			var hero_id = i+1
			container_names.append(prefix + str(hero_id))

	#"all_my_hero" ("all" + hero id): every zone of a hero but the board, its
	#hand and piles (deck, discard, extra decks such as Daredevil's Sense
	#deck), e.g. to look for its cards that can be played (can_be_played)
	for container_name in container_names.duplicate():
		if !container_name.begins_with("all") or !container_name.substr(3).is_valid_integer():
			continue
		var hero_id = container_name.substr(3)
		container_names.erase(container_name)
		var zones = ["hand", "deck", "discard"]
		if NMAP.has("board"):
			zones += NMAP.board.heroes_extra_deck_names()
		for zone in zones:
			container_names.append(zone + hero_id)
		
	return .get_all_cards_from_containers(container_names)
	
func get_container(container_name):
	var result = NMAP.get(container_name, null)
	if result:
		return result
	
	#fallback to player deck e.g. invocation deck
	if cfc.NMAP.has("board"):
		var hero_deck_names = cfc.NMAP.board.heroes_extra_deck_names()
		if container_name in hero_deck_names:
			for i in gameData.get_team_size():
				var hero_id = i+1
				result = NMAP.get(container_name + str(hero_id), null)
				if result:
					return result
	return null
