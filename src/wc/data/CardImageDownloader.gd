class_name CardImageDownloader
extends Node

#default list of servers
#this can be overriden by a remote config on the main game server 
#(to urgently switch image servers)
#or by a local setting on the user's computer (in which case they must set
#"modified_by_user" to true to avoid overrwriting by the server) 
const default_servers := {
	"_data": {
		"modified_by_user": false
	},
	"en": {
		"marvelcdb": 
			{
				"url": "https://marvelcdb.com",
				"path": "/bundles/cards/[card_id].png",
				"prioritize_relative_image_src": true,
				"credits": {
					"MarvelCDB":"https://marvelcdb.com"
				}
						
			},					
		"cerebro":
			{
				"url": "https://pub-d27e6715f4ba4529bc9d8fd13938a5a1.r2.dev",
				"health_check_url": "/cerebro-cards/official/45031.jpg",
				"path": "/cerebro-cards/official/[card_id].jpg",
				"uppercase_card_id": true,
				"card_id_override": "printed_card_id",	
				"credits":{
					"Cerebro":"https://github.com/UnicornSnuggler/Cerebro"
				} 					
			},
		"mcdg": {
				"url": "https://marvel.champions-digital-game.com/card-art",
				"health_check_url": "/bundles/cards/65001b.png",
				"path": "/bundles/cards/[card_id].png",
				"prioritize_relative_image_src": true,
				"force_extension": ".png"				
		},	
		"mc4db":	
			{
				"url": "https://mc4db.merlindumesnil.net",
				"fanmade_support": true,		
				"path": "/bundles/cards/EN/[box_name]/[card_id].webp",
				"credits": {
					"MC4DB":"https://mc4db.merlindumesnil.net/",
					"cgbuilder": "https://mc.cgbuilder.fr/" 
				}				
			},
		"marvelsimulator": 
			{
				"url": "https://play.marvelsimulator.com",
				"path": "/images/cards/[card_id].webp",
				"card_id_override": "printed_card_id",										
			},
		"narwhal": 
			{
				"url": "https://play.narwhalchampions.com",
				"path": "/[card_id]",									
			},									
		"wololo": 
			{
				"url": "https://wololo.net",
				"path": "/wc/images/EN/[box_name]/[card_id].jpg",	
			},				
	},
	"fr": {
		"mc4db_fr":	
			{
				"url": "https://mc4db.merlindumesnil.net",
				"fanmade_support": true,		
				"path": "/bundles/cards/FR/[box_name]/[card_id].webp",
				"credits": {
					"MC4DB":"https://mc4db.merlindumesnil.net/",
					"cgbuilder": "https://mc.cgbuilder.fr/" 
				}					
			},
		"narwhal_fr": 
			{
				"url": "https://play.narwhalchampions.com",
				"path": "/scan/fr_[card_id]",									
			},						
		"mcgbuilder_fr":	
			{
				"url": "https://mc-src.cgbuilder.fr",
				"health_check_url": "/images/favicon.png",		
				"path": "/images/carte/[pack_code]/[reduced_card_id].jpg",
				"credits": {
					"MC4DB":"https://mc4db.merlindumesnil.net/",
					"cgbuilder": "https://mc.cgbuilder.fr/" 
				},
				#mcgbuilder has slight different pack code ordering than MarvelCDB
				"exceptions": {
					"pack_code": {
						"2": "3", #Captain America/Green Goblin swapped
						"3": "2",
						"4": "10", #trors
						"8": "7", #Black Widow/Hulk/Doctor Strange swap
						"7": "4", #Wrecking Crew
						"9": "8",
						"10": "9",
						"13": "14", #Quicksilver/The Wasp
						"14": "13",
						"18": "19", #Gamora -> Drax
						"19": "20", #Drax/MTS
						"20": "21", #Venom
						"21": "18", #MTS
						"28" : "29", #Nova/Ironheart
						"29" : "28",
						"33": "34",#Cyclops and Phoenix inverted
						"34": "33",	
						"35": "36", #Storm/Wolverine	
						"36": "35",								
						"37": "39",						
						"39": "37",	
						"41": "42", #Psylocke/Angel
						"42": "41",						
						"43": "44",
						"44": "43",											
						"51": "52", #Black Panther and Silk
						"52": "51",
						"53": "54",
						"54": "53",
					}
				}					
			},				
		"wololo_fr": 
			{
				"url": "https://wololo.net",
				"path": "/wc/images/FR/[box_name]/[card_id].jpg",	
			},							
	},
	"es": {
		"mcdg_es": {
				"url": "https://marvel.champions-digital-game.com/card-art-es",
				"health_check_url": "/bundles/cards/01083.png",
				"path": "/bundles/cards/[card_id].png",	
				"prioritize_relative_image_src": true,	
				"force_extension": ".png"		
		},
		"wololo_es": 
			{
				"url": "https://wololo.net",
				"path": "/wc/images/ES/[box_name]/[card_id].jpg",	
			},				
	}
}

const FAILED_IMG_CACHE := "user://failed_image_downloads.json"

#[
#{
#	"url": ,
#	"destination":,
#   "card_id"
#}
#]
var cards_to_download = []
var priority_cards_to_download = []
var current_file = {}

var already_tried_servers_per_card = {}

var dl_ok = 0
var dl_errors = 0
var last_error_msg := ""
var global_error_msg := ""
var servers:= {}
var tracked_urls = {}
var health_check_results:= {}

var	_load_pending_images := false
var	_pending_images_idx := 0
var	_pending_image_keys := []
var _local_files_to_process:= {}

signal one_server_check_completed()
signal download_complete(card_id)

func get_server_credits():
	var results = {}
	for lang in servers:
		for server_name in servers[lang]:
			var server = servers[lang][server_name]
			var credits = server.get("credits", [])
			for credit in credits:
				results[credit] = credits[credit]
	return results

static func get_default_servers():
	return default_servers

func get_health_status_result(server_health_url):
	return health_check_results.get(server_health_url, {})

func server_cfc_sanity_check(server_list):
	if !server_list:
		return false
	if typeof(server_list) != TYPE_DICTIONARY:
		return false
	if !server_list.get("en", {}):
		return false
		
	return true

func init_servers():
	if servers:
		return servers
	
	if !serverConfig.is_loaded():
		return {}
		
	
	var remote_override = serverConfig.get_setting("image_servers")
	
	var result = remote_override if remote_override else default_servers
	
	
	#always overwrite user settings unless "modified_by_user" is set to true

	if OS.get_name() != "HTML5":
		var local_settings = cfc.get_setting("image_servers")
		var has_local_override = local_settings.get("_data", {}).get("modified_by_user", false)
		if has_local_override:
			if server_cfc_sanity_check(result):
				result = local_settings
			else:
				local_settings = {}
				result = default_servers
		cfc.set_setting("image_servers", result)
	
	servers = result.duplicate(true)
	#cleanup comments and meta entries
	for lang in servers.keys():
		if lang.begins_with("#") or lang.begins_with("_"):
			servers.erase(lang)			
	for lang in servers:
		var all_servers = servers[lang]
		for key in all_servers.keys():
			if key.begins_with("#"):
				all_servers.erase(key)
				
	for lang in servers:
		#for non english languages, we add all the EN servers as backups
		if lang != "en":
			for server_name in servers["en"]:
				servers[lang][server_name] = servers["en"][server_name].duplicate(true)
		for server_name in servers[lang]:		
			var server = servers[lang][server_name]
			if typeof(server) != TYPE_DICTIONARY:
				continue
			server["is_up"] = true #assume server is up so we can start downloading
			server["health_check"] = "not_started"
			if !server.has("health_check_url"):
				server["health_check_url"] = ""
	return servers

func _ready():
	#remove failed downloads cache for a new session
	reset_failed_files()
	
	var dir:Directory = Directory.new()
	dir.make_dir_recursive("user://Sets/tmp_images")
	fileDownloader.connect("file_downloaded", self, "_file_downloaded")
	fileDownloader.connect("download_error", self, "_download_error")
	cfc.connect("locale_changed", self, "_game_locale_changed")


func get_stats():
	var stats = {
		"downloaded_ok" : dl_ok,
		"download_errors" : dl_errors,
		"remaining": cards_to_download.size(),
		"current_url": current_file.get("url", ""),
		"last_error_msg": last_error_msg,
		"high_priority_error_msg": global_error_msg,
		"local_convert_remaining": _local_files_to_process.get("remaining", 0),
		"local_converted_ok": _local_files_to_process.get("processed_ok", 0),
		"current_local_path": _local_files_to_process.get("current_path", ""),
		"local_converted_error": _local_files_to_process.get("processed_error", 0),
	}
	return stats

func _process(_delta:float):
	if cfc.is_test_worker():
		return
	#we can't start until the servers list is ready
	#the servers list cannot be ready until the serverConfig Node
	#has downloaded (or failed to download) the remote config
	if !init_servers():
		return
	
	#used for debug only!
#	_preprocess_all_downloads()	
		
	#progressively download images in background, one per process cycle
	if _load_pending_images:
		if _pending_images_idx >= _pending_image_keys.size():
			_load_pending_images = false
		else:
			var card_key =_pending_image_keys[_pending_images_idx]
			add_card(card_key)
			add_alt_arts(card_key)
			_pending_images_idx += 1
	process_next_file()
	process_local_converter()


func process_local_converter():
	#game isn't loaded yet
	if !cfc.card_definitions:
		return
		
	var initialized = _local_files_to_process.get("initialized", false)
	if !initialized:
		var dir = Directory.new()
		_local_files_to_process["initialized"] = true
		_local_files_to_process["result"] = {}
		_local_files_to_process["remaining"] = 0
		_local_files_to_process["processed_ok"] = 0
		_local_files_to_process["processed_error"] = 0
		_local_files_to_process["current_path"] = ""		
		
		for lang in ["", "en", "fr", "es"]:
			var suffix = "_" + lang if lang else ""
			var folder = "user://Sets/convert" + suffix + "/"
			if dir.dir_exists(folder):
				var files = CFUtils.list_files_in_directory_recursive(folder)
				if files:
					_local_files_to_process["result"][lang] = {}
					_local_files_to_process["result"][lang]["files"] = files
					_local_files_to_process["remaining"] += files.size() 
					if dir.file_exists(folder + "use_printed_id.txt"):
						_local_files_to_process["result"][lang]["use_printed_id"] = true
			
	
	var to_process = _local_files_to_process.get("result", {})	
	if !to_process:
		return
	
	for lang in to_process:
		var data = to_process[lang]
		var files = data.get("files")
		var use_printed_id = data.get("use_printed_id", false)
		if !files:
			to_process.erase(lang)
			return
		var file_path = files.pop_back()
		_local_files_to_process["remaining"] -= 1
		_local_files_to_process["current_path"] = file_path
		
		if !file_path.get_extension().to_lower() in["jpeg", "jpg", "png", "webp"]:
			_local_files_to_process["processed_ok"] += 1
			return 

		var card_code = file_path.get_file().get_basename().to_lower()
		if !card_code:
			_local_files_to_process["processed_error"] += 1
			return
		var card_data = cfc.get_card_by_id(card_code)
		if !card_data:
			_local_files_to_process["processed_error"] += 1
			return
		if use_printed_id:
			card_code = card_data.get("printed_card_id", card_code)
			
		var suffix = "_" + lang if lang!="en" else ""
		
		var box_name = card_data["box_name"]	
		var destination = "user://Sets/images" + suffix + "/" + box_name + "/" + card_code + ".png"
		var result = convert_image_for_game(file_path, destination, card_code, "local://", true)			

		if result:
			_local_files_to_process["processed_ok"] += 1
		else:
			_local_files_to_process["processed_error"] += 1
			
func process_next_file():
	if current_file: #already processing
		return	
		
	if !cards_to_download and !priority_cards_to_download:
		return

	if !at_least_one_server_up():
		return
	
	#if the game is running, w pause download background
	#for low priority cards. To reduce strain and sound glitches, especially in HTML5
	if gameData._game_started and !priority_cards_to_download:
		return
		
	if priority_cards_to_download:
		current_file = priority_cards_to_download.pop_back()
	else:
		current_file = cards_to_download.pop_back()
		
	var dest_file = current_file.get("destination", "")
	if WCUtils.file_exists(dest_file):
		current_file = {}
		return
	
	process_current_file()


func process_current_file():
	var card_id = current_file.get("card_id","") 
	
	if current_file.has("urls"):
		#alternate art: its own urls, tried in order
		current_file["url"] = current_file["urls"][current_file.get("url_idx", 0)]
	elif !current_file.has("url"):
		current_file["url"] = get_next_image_dl_url(card_id)
	
	var url = current_file["url"]
	if !url:
		#error happened without even tring a download (couldn't find dl link), we flag it
		dl_errors += 1
		FileDownloader.LOG("could not compute a download url for card_id:" + card_id)	
		current_file = {}
		return
	
	tracked_urls[url] = true	
	fileDownloader.start_download([url])


func generate_dl_path(card_id, server_info):
	var box_name = "core"
	
	var exceptions = server_info.get("exceptions", {})
	
	var pack_code = card_id.substr(0, 2).lstrip("0")
	var pack_code_exceptions = exceptions.get("pack_code", {})
	if pack_code_exceptions.has(pack_code):
		pack_code = pack_code_exceptions[pack_code]
			
	var reduced_card_id = card_id.substr(2).lstrip("0")
	
	var card_data = cfc.card_definitions.get(card_id, {})
	if card_data:
		if card_data.get("_set", ""): 
			box_name = card_data["_set"]
	
	var processed_card_id = card_id
	
	if card_data.get("fanmade", false):
		#because we modify fanmade ids to avoid conflicts with official content,
		# we need to un-modify them here for the original server to find them
		processed_card_id = processed_card_id.replace(box_name + "_", "")

	# ffg have reversed A/B between Hero and Alter-ego on some cards. 
	# Some Databases choose to follow FFG, others such as marvel cdb swapped it
	# Since we based our initial work on MarvelCDB, we have to "force" use the printed id
	# in some cases. This is done when the image server defines a specific field (e.g. printed_card_id)
	# to use in lieu of he card_id	
	var card_id_override = server_info.get("card_id_override", "")
	if card_id_override and card_data.get(card_id_override, ""):	
		processed_card_id = card_data[card_id_override]

	if server_info.get("uppercase_card_id", false):
		processed_card_id = processed_card_id.to_upper()
		
	var replacements = {
		"box_name": box_name,
		"card_id": processed_card_id,
		"pack_code": pack_code,
		"reduced_card_id": reduced_card_id
	}
	
	var to = server_info["path"]
	for key in replacements:
		var to_seek = "[" + key + "]"
		var replacement = replacements[key]
		to = to.replace(to_seek, replacement)
	
	return to
	
func retry_or_cancel_current_file():
	if current_file.has("urls"):
		var next_idx = current_file.get("url_idx", 0) + 1
		if next_idx >= current_file["urls"].size():
			FileDownloader.LOG("retry_or_cancel_current_file: final failure for " + current_file["failed_key"])
			fail_img_download(current_file["failed_key"])
			return
		var retry = current_file.duplicate()
		retry["url_idx"] = next_idx
		retry.erase("url")
		cards_to_download.append(retry)
		return

	var card_id = current_file.get("card_id", "")	
	var url = get_next_image_dl_url(card_id)
	if !url:
		FileDownloader.LOG("retry_or_cancel_current_file: final failure for " + card_id + " " + current_file.get("url"))					
		return

	var to_add = {		
		"url": url,
		"destination": current_file["destination"],
		"card_id": card_id				
	}
	
	cards_to_download.append(to_add)

func _download_error(url, filename):
	if _current_tracked_server_url	== url:
		return _health_check_complete(url, false)
			
	if !tracked_urls.get(url, false):
		#this failure doesn't concern us
		return
		
	if url != current_file.get("url", ""):
		FileDownloader.LOG("_download_error triggered but url unexpected:" + url + "(filename:" + filename + ") - expected: " + current_file.get("url", ""))	
		var _error = 1
		return

	dl_errors += 1
	FileDownloader.LOG("_download_error triggered for url:" + url + "(filename:" + filename + ") - doing retry or cancel")	
	retry_or_cancel_current_file()
	
	#cancel failed download
	current_file = {}		

func _file_downloaded(url, filename):
	if _current_tracked_server_url	== url:
		return _health_check_complete(url, true)
		
	if !tracked_urls.get(url, false):
		#this download doesn't concern us
		return
			
	var result = true
	if url != current_file.get("url", ""):
		FileDownloader.LOG("_file_downloaded triggered but url unexpected:" + url + "(filename:" + filename + ") - expected: " + current_file.get("url", ""))			
		var _error = 1
		dl_errors += 1
		return
	
	var destination = current_file.get("destination")
	if destination:
		result = _img_download_completed(url, filename)
		if result:
			dl_ok += 1
	else:
		destination = filename
		#TODO error here?

	if result:
		tracked_urls.erase(url)
		if current_file.has("alt_art"):
			cfc.invalidate_card_images(current_file.get("card_id"))
		emit_signal("download_complete",  current_file.get("card_id"))

	current_file = {}
	process_next_file()

func mark_server_as_tried(card_id, server_name):
	if !already_tried_servers_per_card.has(card_id):
		already_tried_servers_per_card[card_id] = {}
		
	already_tried_servers_per_card[card_id][server_name] = true	
	

func get_next_image_dl_url(card_id):	
	var url = ""

	if !already_tried_servers_per_card.has(card_id):
		already_tried_servers_per_card[card_id] = {}

	var lang = get_dl_lang()
	for server_name in servers[lang]:
		var server = servers[lang][server_name]
		if already_tried_servers_per_card[card_id].get(server_name, false):
			continue
		if !server.get("is_up"):
			continue			
		url = _get_image_dl_url_for_server(card_id, lang, server_name)
		mark_server_as_tried(card_id, server_name)	
		if url:
			break

	#if all download urls failed while we know we are online,
	#we mark this image as failed 
	if !url and at_least_one_server_up():
		fail_img_download(card_id)
	return url
		
func _get_image_dl_url_for_server(card_id, lang, server_name):	
	var server_info = servers[lang].get(server_name, {})
	if !server_info:
		return ""	
		
	var card_data = cfc.get_card_by_id(card_id)
	if !card_data:
		#card data missing can happen when referencing a "duplicate_of_code"
		#card which we don't support yet
		#in that case we try to craft the url using normal rules
		return server_info["url"] + generate_dl_path(card_id, server_info)
	

	
	#if this is a fanmade card, need a server that supports those
	if card_data.get("fanmade", false):
		if !server_info.get("fanmade_support", false):
			return ""

	var image_src = card_data.get("imagesrc", "")
	
	#hardcoded absolute url, we invalidate all servers and return this url
	if image_src.begins_with("http"): 
		for s in servers:
			mark_server_as_tried(card_id, s)		
		return image_src
		
	if !image_src:
		var duplicate_of = card_data.get("duplicate_of_code", "")
		if duplicate_of:
			return _get_image_dl_url_for_server(duplicate_of, lang, server_name)
	

	if image_src and server_info.get("prioritize_relative_image_src", false):
		# marvelcdb's image_src often overrides card_id, etc...
		# so we use it for that server	
		var modified_image_src = image_src
		var forced_extension = server_info.get("force_extension", "")
		if forced_extension:
			modified_image_src = image_src.replace(".jpg", forced_extension)
			modified_image_src = image_src.replace(".webp", forced_extension)
		return server_info["url"] + modified_image_src	


	#other servers will generally craft the url based on the card id,
	# this is the most "normal" use case
	return server_info["url"] + generate_dl_path(card_id, server_info)
			

#mark a download as failed to avoid constantly attempting it
var failed_files:= {}

func reset_failed_files():
	failed_files = {}
	var dir = Directory.new()
	dir.remove(FAILED_IMG_CACHE)

func get_failed_files():
	if failed_files:
		return failed_files
	var _failed_files = WCUtils.read_json_file(FAILED_IMG_CACHE)
	failed_files =  _failed_files if _failed_files else {}

	var last_check = failed_files.get("_last_check", 0)
	var current_time = Time.get_unix_time_from_system()
	var older_time = current_time - (3600 * 24 * 5)
	if !last_check or last_check < 	older_time:
		failed_files = {}
		failed_files["_last_check"] = current_time
	#return failed_files

func fail_img_download(card_id):
	var file = File.new()
	get_failed_files()
	failed_files[card_id] = true
	failed_files["_last_check"] = Time.get_unix_time_from_system()
	var to_print = to_json(failed_files)	
	file.open(FAILED_IMG_CACHE, File.WRITE)
	file.store_string(to_print)
	file.close()  		

func is_image_download_failed(card_id):
	get_failed_files()
	return failed_files.get(card_id, false)

func _game_locale_changed(_new_locale):
	refresh_card_destinations()

#when locale changes, we update all target destinations for our ongoing cards
func refresh_card_destinations():
	for arr in [cards_to_download, priority_cards_to_download]:
		var to_erase = []
		for data in arr:
			var card_id = data["card_id"]
			if data.has("alt_art"):
				#queued again below for the new language
				to_erase.append(data)
				continue
			var img_filename = cfc.get_img_filename(card_id)
			if WCUtils.file_exists(img_filename):
				to_erase.append(data)
				continue
			if is_image_download_failed(card_id):
				to_erase.append(data)
				continue
			data["destination"] = img_filename
		for data in to_erase:
			arr.erase(data)
	for card_id in _alt_art_cards():
		add_alt_arts(card_id)

func add_card(card_id, priority = false):
	#parallel test workers don't download (shared image folder)
	if cfc.is_test_worker():
		return
	var img_filename = cfc.get_img_filename(card_id)
	if is_image_download_failed(card_id):
		return	
	if WCUtils.file_exists(img_filename):
		return

	#we're good to go. create folders as needed
	create_img_folders(card_id)	

	#add the card to the download list
	var to_add = {
		"destination": img_filename,
		"card_id": card_id,
	}
	if priority:
		priority_cards_to_download.append(to_add)
	else:
		cards_to_download.append(to_add)
	
	check_servers_health()

#the cards that have alternate arts
func _alt_art_cards() -> Array:
	return cfc.get_alternate_art_data().keys()

#queues the alternate arts of a card that aren't on disk yet
func add_alt_arts(card_id, priority = false):
	var card = cfc.get_card_by_id(card_id)
	if !card:
		return
	for art_name in card.get("alt_art", {}):
		add_alt_art(card_id, art_name, priority)

#an alternate art comes from its own urls (Sets/_alternate_art.json), in the
#download language, else in English (then stored in the English folder)
func add_alt_art(card_id, art_name, priority = false):
	if cfc.is_test_worker():
		return
	var failed_key = card_id + "|" + WCUtils.alt_art_key(art_name)
	if is_image_download_failed(failed_key):
		return
	if cfc.find_alt_img_file(card_id, art_name):
		return
	var all_urls = cfc.get_card_by_id(card_id).get("alt_art", {}).get(art_name, {}).get("urls", {})
	var lang = get_dl_lang()
	var urls = all_urls.get(lang, [])
	if !urls:
		lang = "en"
		urls = all_urls.get("en", [])
	if !urls:
		return
	var destination = cfc.get_alt_img_filename(card_id, art_name, lang)
	for arr in [cards_to_download, priority_cards_to_download]:
		for data in arr:
			if data.get("destination", "") == destination:
				return
	if current_file.get("destination", "") == destination:
		return

	create_img_folders(card_id)
	var to_add = {
		"destination": destination,
		"card_id": card_id,
		"alt_art": art_name,
		"urls": urls,
		"url_idx": 0,
		"failed_key": failed_key,
	}
	if priority:
		priority_cards_to_download.append(to_add)
	else:
		cards_to_download.append(to_add)
	check_servers_health()

#returns expected current download locale
func get_dl_lang():
	var locale = TranslationServer.get_locale()
	if !servers.has(locale):
		return "en"
	return locale

func is_all_servers_checked():
	var lang = get_dl_lang()
	for server_name in servers[lang]:
		var s = servers[lang][server_name]
		if s.get("health_check") != "complete":
			return false
	return true	

func at_least_one_server_up():
	var lang = get_dl_lang()
	for server_name in servers[lang]:
		var s = servers[lang][server_name]
		if s.get("is_up") and (s.get("health_check") == "complete"):
			return s
			
	if !is_all_servers_checked():
		return		
	global_error_msg = "Image Servers down? Check your internet connection"		
	return {}
	
	
	
#ping servers to see if they're ok for download
var _health_check_started = false
var _current_tracked_server_url: = ""
func check_servers_health():
	if _health_check_started:
		return
	_health_check_started = true

	for lang in servers:
		for server_name in servers[lang]:
			var s = servers[lang][server_name]
			var url = s["url"] + s["health_check_url"]
			var known_status = get_health_status_result(url)
			if known_status:
				s["health_check"] = "complete"
				s["is_up"] = known_status["is_up"]
			if s.get("health_check") == "not_started":
				s["health_check"] = "in_progress"
				_current_tracked_server_url = url
				fileDownloader.start_download([_current_tracked_server_url])
				yield(self, "one_server_check_completed")		

func _health_check_complete(url, health_ok = true):
	var current_server = {}
	for lang in servers:
		for server_name in servers[lang]:
			var s = servers[lang][server_name]
			if s.get("health_check") == "in_progress" and url.begins_with(s["url"]):
				current_server = s
				break
	if !current_server:
		var _error = 1
		FileDownloader.LOG("Called Server Health Check complete current_server is empty")
		return
	current_server["health_check"] = "complete"
	if health_ok:
		current_server["is_up"] = true
	else:
		current_server["is_up"] = false
		FileDownloader.LOG("Server is down " + current_server.get("url", ""))

	#record result in cache
	var health_url = current_server["url"] + current_server["health_check_url"]
	health_check_results[health_url]= {"is_up": current_server["is_up"]}

	#clear temp filename
	_current_tracked_server_url = ""
	
	emit_signal("one_server_check_completed")			
			
				
func create_img_folders(card_id):
	var card_data = cfc.card_definitions[card_id]
	if card_data and card_data.get("_set", ""):
		var dir = Directory.new()	
		dir.make_dir_recursive("user://Sets/images/" + card_data["_set"])	

		#create additional folders for other languages
		for lang in servers:
			#english is the default and we don't add its lang at the end of the folder			
			if lang == "en":
				continue
			dir.make_dir_recursive("user://Sets/images_" + lang + "/" + card_data["_set"])	
	
	
func _img_download_completed(url, filename):
	var destination = current_file.get("destination", "")
	var card_key = current_file.get("card_id", "")
	
	if !destination or !card_key:
		var _error = 1
		FileDownloader.LOG("destination or card_id missing in current_file:" + JSON.print(current_file, '\t'))
		_download_error(url, filename)
		return false

	return convert_image_for_game(filename, destination, card_key, url)

func convert_image_for_game(filename, destination, card_key, url, overwrite = false):
	if !overwrite:
		var file = File.new()
		if file.file_exists(destination):	
			var _error = 1
			FileDownloader.LOG("destination file already exsits and I'm asked to not overwrite" + destination)		
			_download_error(url, filename)
			return false
			
	var dir:Directory = Directory.new()	
	var image = WCUtils.load_img(filename)
	if !image:
		var _error = 1
		FileDownloader.LOG("unable to load img file:" + filename + " - current_file: " + JSON.print(current_file, '\t'))		
		_download_error(url, filename)
		return false

	var result_img = mask_image(image, destination, card_key)
	if !result_img:
		FileDownloader.LOG("unable to post_process img file:" + filename + " - current_file: " + JSON.print(current_file, '\t'))		
		dl_errors += 1
		return false
		
	var error = dir.remove(filename)
	if error != OK:
		FileDownloader.LOG("warning: could not remove tmp file:" + filename)		
		var _error = 1
	
	return true

var cache_transparent_image = null
var cache_transparent_image_horizontal = null
var cache_mask_image = null
func mask_image(image:Image, destination, card_key):
	if not destination:
		var _error = 1
		return null
	
	if !cache_mask_image:	
		var mask_filename = "res://assets/utils/wc_card_mask.png"	
		var mask_tex = load(mask_filename)
		cache_mask_image = mask_tex.get_data()	
	var mask_image = cache_mask_image
	
	if !cache_transparent_image:
		var transparent_filename = "res://assets/utils/wc_transparent.png"	
		var transparent_tex = load(transparent_filename)
		cache_transparent_image = transparent_tex.get_data()		
	var transparent_image = cache_transparent_image
	
	var card_data = cfc.card_definitions[card_key]
	if card_data and card_data.get("_horizontal", false):
		#needs rotation
		var size = image.get_size()
		if size.x < size.y:
			#image is already horizontal
			#EXIF rotation?
			var _no_need_to_rotate = 1
		else:	
			image = WCUtils.rotate_90(image, false)
	
	if card_data and (card_data.get("wc_meta", {}).get("art_render", "") == "wide"):
		if !cache_transparent_image_horizontal:
			var transparent_filename = "res://assets/utils/wc_transparent.png"	
			var transparent_tex = load(transparent_filename)
			cache_transparent_image_horizontal = transparent_tex.get_data()			
			cache_transparent_image_horizontal = WCUtils.rotate_90(cache_transparent_image_horizontal, false)
		transparent_image = cache_transparent_image_horizontal
			
	image.convert(transparent_image.get_format())
	if image.get_size() != transparent_image.get_size():
		var size = transparent_image.get_size()
		image.resize(size.x, size.y, Image.INTERPOLATE_LANCZOS)
	var rect = image.get_used_rect()
	
	image.blit_rect_mask(transparent_image,mask_image, rect,Vector2(0,0))	
	image.fix_alpha_edges()
	image.save_png(destination)
	return image	
	
#load all images that are still missing from local folder	
func load_pending_images():
	_load_pending_images = true
	_pending_images_idx = 0
	_pending_image_keys = cfc.card_definitions.keys()	


#Stores all download links for debug purposes
#var _preprocessed = false
#func _preprocess_all_downloads():
#	#game isn't loaded yet
#	if !cfc.card_definitions:
#		return
#
#	if _preprocessed:
#		return
#	for card_key in cfc.card_definitions.keys():	
#		add_card(card_key)
#
#	var result = {}
#	for lang in servers:	
#		for server_name in servers[lang]:
#			result[server_name] = []		
#			for data in cards_to_download:
#				var card_id = data["card_id"]
#				var card_data = cfc.get_card_by_id(card_id)
#				var url = _get_image_dl_url_for_server(card_id, lang, server_name)
#				if !url:
#					continue
#				var url_data = {
#					"card_id": card_id,
#					"set_name": card_data.get("_set", "_unk"), 
#					"url": url
#				}
#				result[server_name].append(url_data)
#
#	var file = File.new()
#	file.open("user://all_images.json", File.WRITE)
#	file.store_string(JSON.print(result, '\t'))
#	file.close()
#	cards_to_download = []	
#	_preprocessed = true
#	return 
