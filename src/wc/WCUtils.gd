# warning-ignore-all:UNUSED_ARGUMENT
# warning-ignore-all:UNUSED_VARIABLE
# warning-ignore-all:RETURN_VALUE_DISCARDED

class_name WCUtils
extends "res://src/core/CFUtils.gd"

const PREVIEW_CARD_SIZE = Vector2(450, 630)
#WCUtils.show_preview: time for the preview to fade in
const PREVIEW_FADE_IN = 0.5

# Declare member variables here. Examples:
# var a = 2
# var b = "text"

static func read_json_file_with_user_override(file_path) -> Dictionary:
	var result = read_json_file("res://" + file_path)
	if !result:
		result = {}
	var user_data = read_json_file("user://" + file_path)
	if !user_data:
		return result
	#we have a user file and possibly a res file.
	#if they're both dictionaries, we want to overwrite res entries with existing user entries
	#otherwise we just return the user data	
	if typeof (user_data) != TYPE_DICTIONARY or typeof(result) != TYPE_DICTIONARY:
		return user_data
		
	for key in user_data:
		result[key] = user_data[key]
	return result

static func read_json_file_with_res_priority(file_path) -> Dictionary:
	var result = read_json_file("res://" + file_path)
	if result:
		return result
	return read_json_file("user://" + file_path)


#Read json file into dictionary (or array!)
static func read_json_file(file_path):
	var content_as_text
	var file = File.new()
	var err = file.open(file_path, File.READ)
	if err != OK:
		if ResourceLoader.exists(file_path):
			content_as_text = ResourceLoader.load(file_path)
		else:
			return {}
	else:
		content_as_text = file.get_as_text()
	var json_errors = validate_json(content_as_text)
	if (json_errors):
		var error_msg = file_path + " - " + json_errors
		print_debug(error_msg)
		cfc.emit_signal("json_parse_error", error_msg)
		cfc.LOG(error_msg)
		return {}
	var content_as_dictionary = parse_json(content_as_text)
	return content_as_dictionary

#Print debug message
#sets key to value in every task named task_name of a script (array or
#choice dictionary of tasks, nested tasks included). Returns the script
static func set_in_tasks(script, task_name:String, key:String, value):
	match typeof(script):
		TYPE_ARRAY:
			for item in script:
				set_in_tasks(item, task_name, key, value)
		TYPE_DICTIONARY:
			if script.get("name", "") == task_name:
				script[key] = value
			for item in script.values():
				if typeof(item) in [TYPE_ARRAY, TYPE_DICTIONARY]:
					set_in_tasks(item, task_name, key, value)
	return script

#adds tag to the "tags" of every task of a script (array or choice
#dictionary of tasks). Returns the script
static func add_tag_in_tasks(script, tag:String):
	match typeof(script):
		TYPE_ARRAY:
			for item in script:
				add_tag_in_tasks(item, tag)
		TYPE_DICTIONARY:
			if script.has("name"):
				var tags = script.get("tags", [])
				if typeof(tags) != TYPE_ARRAY:
					tags = [tags]
				if !(tag in tags):
					tags.append(tag)
				script["tags"] = tags
			else:
				for item in script.values():
					if typeof(item) in [TYPE_ARRAY, TYPE_DICTIONARY]:
						add_tag_in_tasks(item, tag)
	return script

static func debug_message(msg):
	if OS.has_feature("debug") and not cfc.is_testing:
		print_debug(msg)
		

#checks if a file exists either as a resource or
#on disk
static func file_exists(file:String):
	if !file.begins_with("res://") and !file.begins_with("user://"):
		return file_exists("res://" + file) or file_exists("user://" + file)	
	if ResourceLoader.exists(file):
		return true
	var _file = File.new()
	return _file.file_exists(file)	


#a texture from user://<file_path> if the player put one there (their own
#menu background), else from res://<file_path>. null if neither exists.
#file_path: relative, e.g. "assets/menu/main_menu.png"
static func load_texture_with_user_override(file_path: String) -> Texture:
	var user_file = File.new()
	if user_file.file_exists("user://" + file_path):
		var img = load_img("user://" + file_path)
		if img:
			var texture = ImageTexture.new()
			texture.create_from_image(img)
			return texture
	if ResourceLoader.exists("res://" + file_path):
		return load("res://" + file_path) as Texture
	return null

#the localized version of a UI image, if it exists, else the image itself:
#for res://assets/menu/example.png in French, res://assets/menu/example_fr.png
#(a regional locale such as fr_CA tries example_fr_CA.png, then example_fr.png)
#locale: the current one (TranslationServer) when empty
static func get_localized_path(path: String, locale: String = "") -> String:
	if !locale:
		locale = TranslationServer.get_locale()
	var extension = path.get_extension()
	var base = path.get_basename()
	var candidates = [locale]
	var language = locale.split("_")[0]
	if language != locale:
		candidates.append(language)
	for candidate in candidates:
		if !candidate:
			continue
		var localized = base + "_" + candidate + "." + extension
		if ResourceLoader.exists(localized):
			return localized
	return path

#the localized version of a UI image (get_localized_path), loaded. null if
#neither it nor the image exists
static func load_localized_texture(path: String, locale: String = "") -> Texture:
	var localized = get_localized_path(path, locale)
	if !ResourceLoader.exists(localized):
		return null
	return load(localized) as Texture

#load Image Data from jpeg/png file
#either from resources or from filesystem (filesystem prioritized)
static func load_img(file) -> Image :
	var img = Image.new()
	#attempt from local file first, resource after
	var img_file = File.new()
	if img_file.open(file, File.READ):
		if ResourceLoader.exists(file):
			var tex = ResourceLoader.load(file)
			img = tex.get_data()
		else:
			return null
	else:
		var bytes = img_file.get_buffer(img_file.get_len())
		img_file.close()
		if !bytes:
			return null
			
		var PNG_HEADER = [137,80,78,71,13,10,26,10]
		var WEBP_HEADER = [82,73,70,70]
		var JPEG_HEADER = [255,216,255]
		
		var format = "jpg"
		
		#guessing the format of the image based on header, can't trust the filename
		if bytes[0] == PNG_HEADER[0]:
				format = "png"
		elif bytes[0] == WEBP_HEADER[0]:
				format = "webp"
		elif bytes[0] == JPEG_HEADER[0]:
				format = "jpg"
		else:
			return null


		var loaded_ok = FAILED
		match format:
			"png":
				loaded_ok = img.load_png_from_buffer(bytes)
			"jpg":
				loaded_ok = img.load_jpg_from_buffer(bytes)
			"webp":
				loaded_ok = img.load_webp_from_buffer(bytes)					
		
		if loaded_ok != OK:
			return null	
	return img	

static func load_audio(file) -> AudioStream:
	var img = Image.new()
	#attempt from local file first, resource after
	var audio_file = File.new()
	if audio_file.open(file, File.READ):
		if ResourceLoader.exists(file):
			var audio = ResourceLoader.load(file)
			return audio
		return null
		
	var bytes = audio_file.get_buffer(audio_file.get_len())
	audio_file.close()
	
	var result
	if file.ends_with(".mp3"):
		result = AudioStreamMP3.new()
	else:
		result = AudioStreamSample.new()
		result.set_format(AudioStreamSample.FORMAT_16_BITS)
	result.data = bytes	
	return result	

#attempts to load a resource pack, deletes it on failure. This is to addresses failed downloads e.g. music.zip
static func load_resource_pack_erase_on_failure(filename):
	var file = File.new()
	
	if !file.file_exists(filename):
		return false
		
				
	var success_res = ProjectSettings.load_resource_pack(filename)
	if !success_res:
		var dir = Directory.new()
		var _result = dir.remove(filename)
		
	return success_res	

static func ordered_hash(dict:Dictionary):
	var sorted_dictionary = deep_dict_sort(dict)
	return sorted_dictionary.hash()

#script can either be a script object (in which case its owner will be computed)
#or a dict script definition (in which case the owner object also needs to be passed as parameter)			
static func script_signature(script, owner = null):
	var definition := {}
	if typeof(script) == TYPE_DICTIONARY:
		definition = {
			"owner": owner,
			"definition": script
		}		
	else:			
		definition = {
			"owner": script.owner,
			"definition": script.script_definition
		}
	var signature = ordered_hash(definition)
	return signature


static func deep_dict_sort(value) -> Dictionary:
	var result
	match typeof(value):
		TYPE_DICTIONARY:
			result = {}
			var keys = value.keys()
			keys.sort()
			for key in keys:
				result[key] = deep_dict_sort(value[key])
		TYPE_ARRAY:
			result= []
			for element in value:
				result.append(deep_dict_sort(element))
		_:
			result = value
	return result

static func json_equal (lh, rh)-> bool:
	if (typeof(lh) != typeof(rh)):
		return false
	match typeof(lh):
		TYPE_DICTIONARY:
			for key in lh:
				if not rh.has(key):
					return false
				if ! (json_equal(lh[key], rh[key])):
					return false
			return true	
		TYPE_ARRAY:
			if lh.size() != rh.size():
				return false
			for i in range(lh.size()):
				var left = lh[i]
				var right = rh[i]
				if (!json_equal(left,right)):
					return false
			return true	
		_:
			return(lh==rh)

#replaces in place strings to lowercase in an array
static func array_to_lowercase(words: Array):
	for i in range(words.size()):
		if typeof(words[i]) == TYPE_STRING:
			words[i] = words[i].to_lower() 
	return words

static func merge_array(array_1: Array, array_2: Array, deep_merge: bool = false, duplicate_array_elements: bool = false) -> Array:
	var new_array = array_1.duplicate(true)
	
	if duplicate_array_elements:
		new_array += array_2.duplicate(deep_merge)
		return new_array
		
	
	var compare_array = new_array
	var item_exists

	if deep_merge:
		compare_array = []
		for item in new_array:
			if item is Dictionary or item is Array:
				compare_array.append(JSON.print(item))
			else:
				compare_array.append(item)

	for item in array_2:
		item_exists = item
		if item is Dictionary or item is Array:
			item = item.duplicate(true)
			if deep_merge:
				item_exists = JSON.print(item)

		if not item_exists in compare_array:
			new_array.append(item)
	return new_array

#merges data from dict_2 into dict1 (overwriting if needed)		
static func merge_dict(dict_1: Dictionary, dict_2: Dictionary, deep_merge: bool = false, duplicate_array_elements: bool = false) -> Dictionary:
	var new_dict = dict_1.duplicate(true)
	for key in dict_2:
		if key in new_dict:
			if deep_merge and dict_1[key] is Dictionary and dict_2[key] is Dictionary:
				new_dict[key] = merge_dict(dict_1[key], dict_2[key], deep_merge, duplicate_array_elements)
			elif deep_merge and dict_1[key] is Array and dict_2[key] is Array:
				new_dict[key] = merge_array(dict_1[key], dict_2[key], deep_merge, duplicate_array_elements)
			else:
				new_dict[key] = dict_2[key]
		else:
			new_dict[key] = dict_2[key]
	return new_dict

static func merge_variant(data1, data2, deep_merge: bool = false,duplicate_array_elements: bool = false):
	if typeof(data1)!= typeof(data2):
		var _error = 1
		return null
	match typeof(data1):
		TYPE_DICTIONARY:
			return merge_dict(data1, data2, deep_merge, duplicate_array_elements)
		TYPE_ARRAY:
			return merge_array(data1, data2, deep_merge, duplicate_array_elements)
	
	var _error = 1
	return data1
	

#check if all elements of dict1 can be found in dict2
#This doesn't mean the dictionaries are necessarily equal
static func is_element1_in_element2 (element1, element2, order_doesnt_matter: Array = [])-> bool:
	
	if (typeof(element1) != typeof(element2)):
		return false
	
	match typeof(element1):	
		TYPE_DICTIONARY:
			for key in element1:
				if not element2.has(key):
					return false
				var val1 = element1[key]
				var val2 = element2[key]
				
				if (key in order_doesnt_matter and typeof(val1) == TYPE_ARRAY and typeof(val2) == TYPE_ARRAY ):
					val1.sort()
					val2.sort()
																
				if !is_element1_in_element2(val1, val2, order_doesnt_matter):
					return false
		TYPE_ARRAY:
			#array order generally matters but we can skip elements from element2
			if (element1.size() > element2.size()): #Should we rather check for not equal here?
				return false
			var i:int = 0
			var j:int = 0
			for value in element1:
				var found = false
				while (j < element2.size() and !found ):
					found = is_element1_in_element2(element1[i], element2[j], order_doesnt_matter)
					j+= 1
				if (!found):
					return false
				i+=1
		TYPE_STRING:
			#we don't care for the case
			if (element1.to_lower() != element2.to_lower()):
				return false
		_:	
			if (element1 != element2):
				return false
	return true


static func sort_stage(a, b):
	if a.get("stage", 0) < b.get("stage", 0):
		return true
	return false


static func sort_cards(a, b):
	return (a.get("card") < b.get("card"))

static func sort_by_guid(a, b):
	return guidMaster.guid_to_int(a) < guidMaster.guid_to_int(b)

#same as sort_by_guid, for the objects (cards...) instead of their guids
static func sort_objects_by_guid(a, b):
	return sort_by_guid(guidMaster.get_guid(a), guidMaster.get_guid(b))
	
static func to_grayscale(_texture : Texture) -> Texture:
	var texture = _texture
	if _texture as AtlasTexture:
		texture = _texture.get_atlas()	
	else:
		pass
	if !texture:
		return null
	var cur_image = texture.get_data()
	if cur_image.is_compressed():
		cur_image.decompress()
	var image = Image.new()
	image.copy_from(cur_image)
	image.convert(Image.FORMAT_LA8)
	image.convert(Image.FORMAT_RGBA8) # Not strictly necessary
	
	var image_texture = ImageTexture.new()
	image_texture.create_from_image(image)
	if _texture as AtlasTexture:
		image_texture = cfc._get_cropped_texture(image_texture, _texture.get_region())
	return image_texture

static func search_and_replace_str (orig_str:String, replacements:Dictionary, exact_match:bool = false):
	var new_str = orig_str
	for to_replace in replacements:
		if (orig_str == to_replace):
			return replacements[to_replace]
		if (!exact_match):		
			new_str = new_str.replace(to_replace, replacements[to_replace])
			if new_str != orig_str:
				return new_str
	return new_str

#this is a heavy dictionary string replace so we cache the results
#in my tests, most calls (>90%) result in a cache hit
const _search_and_replace_multi_cache = {}
static func search_and_replace_multi(script_definition, replacements:Dictionary, exact_match: bool = false) -> Dictionary:
#	var fn = "WCUtils.search_and_replace_multi"
#	var fn_uncached = fn + "_no_cache"
#	cfc.start_performance_tick(fn)	
	var _cache_key = {
		"definition": to_json(script_definition),
		"replacements": replacements,
		"exact_match": exact_match,
	}.hash()
	
	if !_search_and_replace_multi_cache.has(_cache_key):
#		cfc.start_performance_tick(fn_uncached)
		_search_and_replace_multi_cache[_cache_key] = search_and_replace_multi_no_cache (script_definition, replacements, exact_match)
	
	var result = _search_and_replace_multi_cache[_cache_key].duplicate(true)
#	cfc.stop_performance_tick(fn)
#	cfc.stop_performance_tick(fn_uncached)
	return result

#hardcoded exceptions
#for the engine to not auto-replace with "discard1", "hand1", etc...
const _never_replace = {
	"display_section": "response",	
	"name": "discard",
	"require_exec_state": "hand",
	"type_code": "villain",
	
}	
static func search_and_replace_multi_no_cache (script_definition, replacements:Dictionary, exact_match: bool = false) -> Dictionary:


	var result = null
	match typeof(script_definition):
		TYPE_DICTIONARY:
			result = {}	
			for key in script_definition.keys():
				var value = script_definition[key]
				if _never_replace.get(key, "") == str(value):
					result[key] = value
					continue
				result[key] = search_and_replace_multi_no_cache(value, replacements, exact_match)

				#do the key too	
				if typeof(key) == TYPE_STRING:
						var new_string = search_and_replace_str(key, replacements, exact_match)
						result[new_string] = result[key]
						#TODO erase???	

		TYPE_ARRAY:
			result = []
			for x in script_definition:
				var computed = search_and_replace_multi_no_cache(x,replacements, exact_match)
				#special case, if replacing with an array, we flatten it
				if typeof(computed) == TYPE_ARRAY and typeof(x) == TYPE_STRING:
					for element in computed:
						result.append(element)
				else:
					result.append(computed)

		TYPE_STRING:
			result = search_and_replace_str(script_definition, replacements, exact_match)
		_:
			result = script_definition
	return result;

static func get_md5(filepath):
	var file: File = File.new()
	var is_absolute = filepath.begins_with("res://") or filepath.begins_with("user://")
	var md5 = ""
	if is_absolute:
		md5 = file.get_md5(filepath)
	else:
		for path in ["user://", "res://"]:
			md5 = file.get_md5(path + filepath)
			if md5:
				break
	file.close()
	return md5

static func search_and_replace (script_definition, from: String, to, exact_match: bool = false) -> Dictionary:
	var result = null
	match typeof(script_definition):
		TYPE_DICTIONARY:
			result = {}	
			for key in script_definition.keys():
				var value = script_definition[key]
				if _never_replace.get(key, "") == str(value):
					result[key] = value
					continue				
				result[key] = search_and_replace(value,from, to, exact_match)

				#do the key too	
				if typeof(key) == TYPE_STRING:
					if ((!exact_match) or (key == from)):
						var new_string = key.replace(from, to)
						if new_string != key:	
							result[new_string] = result[key]
							result.erase(key)

		TYPE_ARRAY:
			result = []
			for x in script_definition:
				var computed = search_and_replace(x,from, to, exact_match)
				#special case, if replacing with an array, we flatten it
				if typeof(computed) == TYPE_ARRAY and typeof(x) == TYPE_STRING:
					for element in computed:
						result.append(element)
				else:
					result.append(computed)

		TYPE_STRING:
			if (!exact_match):
				result = script_definition.replace(from, to)	
			elif (script_definition == from):
				result = to
			else:
				result = script_definition
		_:
			result = script_definition
	return result;

static func has_interrupt_or_response (script_definition, trigger: String) -> bool:
	var match_list = ["interrupt_" + trigger, "response_" + trigger]
	match typeof(script_definition):
		TYPE_DICTIONARY:
			for key in script_definition.keys():
				if key in match_list:
					return true
				var value = script_definition[key]
				if key in ["interrupt", "response"]:
					if value.has("event_name"):
						var event_name = value["event_name"]
						match typeof(event_name):
							TYPE_STRING:
								if event_name == trigger:
									return true
							TYPE_ARRAY:
								if trigger in event_name:
									return true
							_:
								pass
						
				if has_interrupt_or_response(value, trigger):
					return true

		TYPE_ARRAY:
			for x in script_definition:
				if has_interrupt_or_response(x, trigger):
					return true

	return false

#TODO call find_string_in_variant instead
static func is_string_in_variant (script_definition, needle: String) -> bool:
	match typeof(script_definition):
		TYPE_DICTIONARY:
			for key in script_definition.keys():
				var value = script_definition[key]
				if is_string_in_variant(value, needle):
					return true

				#do the key too	
				if ((typeof(key) == TYPE_STRING) and (needle in key)):
					return true

		TYPE_ARRAY:
			for x in script_definition:
				if is_string_in_variant(x, needle):
					return true

		TYPE_STRING:
			return (needle in script_definition)
	return false

static func find_string_in_variant (script_definition, needle: String, result_path:Array = []) -> Array:
	match typeof(script_definition):
		TYPE_DICTIONARY:
			for key in script_definition.keys():
				var value = script_definition[key]
				var result = find_string_in_variant(value, needle, result_path + [key])
				if result:
					return result

				#do the key too	
				if ((typeof(key) == TYPE_STRING) and (needle in key)):
					return result_path

		TYPE_ARRAY:
			var counter = 0
			for x in script_definition:
				var result =  find_string_in_variant(x, needle, result_path + [counter])
				if result:
					return result
				counter += 1

		TYPE_STRING:
			if (needle in script_definition):
				return result_path
	return []

#replace "REAL" (float) numbers into "INT".
#Patch utility for json loading issues
static func replace_real_to_int (script_definition):
	var result
	match typeof(script_definition):
		TYPE_DICTIONARY:
			result = {}	
			for key in script_definition.keys():
				result[key] = replace_real_to_int(script_definition[key])
		TYPE_ARRAY:	
			result = []
			for value in script_definition:
				result.append(replace_real_to_int(value))
		TYPE_REAL:
			result = int(script_definition)
		_:
			result = script_definition
	return result;
				
static func disable_and_hide_node(node:Node) -> void:
	node.set_process(false) # = Mode: Disabled
	node.visible = false

static func enable_and_show_node(node:Node) -> void:
	node.set_process(true)
	node.visible = true

#recursively erases a key from a json object
static func erase_key_recursive(data, key_to_erase: String) -> void:
	match typeof(data):
		TYPE_DICTIONARY:
			for key in data.keys():
				if key == key_to_erase:
					data.erase(key)
				else:
					erase_key_recursive(data[key], key_to_erase)
		TYPE_ARRAY:
			for element in data:
				erase_key_recursive(element, key_to_erase)
		_:
			pass

static func rotate_90(image, clockwise = true):
	var tmp_image = Image.new()
	var size = image.get_size()
	var format = image.get_format()
	tmp_image.create(size.y, size.x,false, format)
	image.lock()
	tmp_image.lock()
	for x in range(size.x):
		for y in range(size.y):
			if clockwise:
				tmp_image.set_pixel(size.y-(y+1),x, image.get_pixel(x,y))				
			else:
				tmp_image.set_pixel(y,size.x-(x+1), image.get_pixel(x,y))
	image.unlock()
	tmp_image.unlock()
	return tmp_image
	
static func replace_text_macro (replacements, macro_value):
	if typeof(replacements) != TYPE_DICTIONARY:
		print_debug("error in macro replacements: " + str(replacements))
		return {}
		
	var text = to_json(macro_value)
	for key in replacements.keys():
		var value = replacements[key]
		var to_replace = key
		if typeof(value) in [TYPE_REAL,TYPE_INT,TYPE_BOOL, TYPE_ARRAY, TYPE_DICTIONARY]:
			to_replace = "\"" + key + "\""
			value = JSON.print(value)
		text = text.replace(to_replace, str(value))
	
	var result = parse_json(text)
	if !result:
		var _error = 1
	return result

static func replace_one_macro(script_definition, macro_key, macro_value):
	var result = null
	match typeof(script_definition):
		TYPE_DICTIONARY:
			result = {}	
			for key in script_definition.keys():
				if (key == macro_key):
					var replacements = script_definition[key]
					var dict_or_array = replace_text_macro(replacements, macro_value)
					match typeof(dict_or_array):
						TYPE_DICTIONARY:
							var dict = dict_or_array
							for replaced_key in dict.keys():
								if result.has(replaced_key):
									result[replaced_key] = merge_variant(result[replaced_key], dict[replaced_key], true)
									print_debug("macro might overwrite other data: " + key + JSON.print(result))
								else:
									result[replaced_key] = dict[replaced_key]
								
								if typeof(result[replaced_key]) == TYPE_DICTIONARY:
									result[replaced_key]["macro_name"] = macro_key
								else:
									result["macro_name"] = macro_key
						_: #array
							result = dict_or_array
				else:
					var replaced = replace_one_macro(script_definition[key], macro_key, macro_value)
					if result.has(key):
						result[key] = merge_variant(result[key], replaced, true)
						print_debug("macro might overwrite other data: " + key + JSON.print(result))
					else:	
						result[key] = replaced
		TYPE_ARRAY:	
			result = []
			for value in script_definition:
				var replaced = replace_one_macro(value, macro_key, macro_value)
				#an array macro as an element of an array ({"macro": {}} in a
				#list of tasks): its elements take its place
				if typeof(value) == TYPE_DICTIONARY and value.size() == 1 and value.has(macro_key) \
						and typeof(replaced) == TYPE_ARRAY:
					result += replaced
				else:
					result.append(replaced)
		_:
			result = script_definition
	return result;	

static func replace_macros(json_card_data, local_macro_data, json_macro_data):
	var result = json_card_data
	var macro_data = merge_dict(json_macro_data, local_macro_data)
	for macro_key in macro_data.keys():
		result = replace_one_macro(result, macro_key, macro_data[macro_key])
	subject_pre_processing(result)
	script_definitions_pre_processing(result)		
	return result	

#the file name part of an alternate art: "Rose of Gondolin" -> "rose_of_gondolin"
static func alt_art_key(art_name) -> String:
	var result = ""
	for c in str(art_name).to_lower():
		result += c if (c >= "a" and c <= "z") or (c >= "0" and c <= "9") else "_"
	return result

#does subject preprocessing in place,
#to replace subject macros
static func subject_pre_processing(script_definition):
	match typeof(script_definition):
		TYPE_DICTIONARY:
			for key in script_definition.keys():
				if key == "subject":
					var modifiers = {}
					match script_definition[key]:			
						"an_enemy":
							modifiers = {
								"subject": "target",
								"needs_subject":true,
								"filter_state_subject": [{"filter_group": "group_enemies"}]
							}

						"a_scheme":
							modifiers = {
								"subject": "target",
								"needs_subject":true,
								"filter_state_subject": [{"filter_group": "group_schemes"}]
							}							
						
						"a_player":
							modifiers = {
								"subject": "boardseek",
								"subject_count": "all",
								"needs_selection": true,
								"selection_count": 1,
								"selection_type": "equal",
								"filter_state_seek": [{
									"filter_group": "group_identities"
								}]
							}
								
						"tutor_and_choose":
							modifiers = {
								"subject": "tutor",
								"subject_count": "all",
								"needs_selection": true,
								"selection_count": 1,
								"selection_type": "equal",							
							}
							
						"boardseek_and_choose":
							modifiers = {
								"subject": "boardseek",
								"subject_count": "all",
								"needs_selection": true,
								"selection_count": 1,
								"selection_type": "equal",							
							}

						"find_hero_in_collection":
							modifiers = {
								"subject": "tutor",
								"preload": "preload_hero_collection",
								"src_container": "removed_from_game",
								"subject_count": "all",
								"needs_selection": true,
								"selection_count": 1,
								"exclude_unique_rule": true,
								"selection_type": "equal",
								"filter_state_tutor": [{
									"filter_properties": {"type_code" : "hero"}
								}]							
							}
															
					for mod_key in modifiers:
						if mod_key == "subject":
							script_definition[mod_key] = modifiers[mod_key]	
						else:
							if not script_definition.has(mod_key):
								script_definition[mod_key] = modifiers[mod_key]						
				else:
					subject_pre_processing(script_definition[key])
		TYPE_ARRAY:	
			for value in script_definition:
				subject_pre_processing(value)	

static func script_definitions_pre_processing(script_definition):
	match typeof(script_definition):
		TYPE_DICTIONARY:
			for key in script_definition.keys():
				if !script_definition.has(key):
					#we might have erased some keys in other parts of the loop
					continue
					
				var value = script_definition[key]
				if key.begins_with("filter_state_"):
					var filter_array = value
					#we're looking for "simpler" filter_state definitions such as "filter_state_seek : ["a", "b", "c"]
					if typeof(filter_array) == TYPE_STRING:
						filter_array = [filter_array]
					if typeof(filter_array[0]) == TYPE_STRING:
						var values = {}
						var properties_count = 1
						var use_printed_properties = false
						if "use_printed_property" in filter_array:
							filter_array.erase("use_printed_property")
							use_printed_properties = true
						for filter in filter_array:
							var inverted = false
							if filter.begins_with("!"):
								filter = filter.substr(1)
								inverted = true
							if filter.begins_with("trait_"):
								var comparison =  {filter: 1, "comparison": "ge"}
								if inverted:
									comparison =  {filter: 0}
								if use_printed_properties:
									comparison["use_printed_property"] = true
									
								values["filter_properties" + str(properties_count)] = comparison
								properties_count += 1
							elif filter.begins_with("group_"):
								values["filter_group"] = filter
							elif (filter in CFConst.PLAYER_CARD_TYPES) or (filter in CFConst.ENCOUNTER_CARD_TYPES):
								var comparison = {"type_code": filter}
								if inverted:
									comparison["comparison"] =  "ne"
								if use_printed_properties:
									comparison["use_printed_property"] = true									
								values["filter_properties" + str(properties_count)] = comparison
								properties_count += 1
							elif filter.begins_with("filter_"):
								values[filter] = !inverted
							else:
								var comparison = {"shortname": filter}
								if use_printed_properties:
									comparison["use_printed_property"] = true									
								values["filter_properties" + str(properties_count)] = comparison
								properties_count += 1
						script_definition[key] = [values]
					else:
						script_definitions_pre_processing(script_definition[key])										
				elif key == "name" and (typeof(value) == TYPE_STRING) and value == "if":
					script_definition[key] = "conditional_script"
					script_definition["options"] = [
						{
							"condition": {
								"func_name": script_definition["func_name"],
								"func_params": script_definition.get("func_params", {})
							},
							"nested_tasks": script_definition["then"]
						}
					]
					script_definition.erase("func_name")
					script_definition.erase("func_params")
					script_definition.erase("then")
					#preprocess the newly added stuff
					script_definitions_pre_processing(script_definition["options"])
				else:
					script_definitions_pre_processing(script_definition[key])
		TYPE_ARRAY:	
			for value in script_definition:
				script_definitions_pre_processing(value)		

# Recursively deletes a directory and all its contents
static func delete_dir_recursive(path: String, delete_folder = true) -> bool:
	var dir := Directory.new()
	
	# Try to open the directory
	if dir.open(path) != OK:
		push_error("Failed to open directory: %s" % path)
		return false
	
	dir.list_dir_begin(true, false)
	var file_name = dir.get_next()
	var result = true
	
	while file_name != "":
		var file_path = path.plus_file(file_name)
		
		if dir.current_is_dir():
			# Recursively delete subdirectory
			if not delete_dir_recursive(file_path):
				result = false
		else:
			# Delete file
			var err = dir.remove(file_path)
			if err != OK:
				push_error("Failed to delete file: %s" % file_path)
				push_error("Error: " + str(err))
				result = false
		
		file_name = dir.get_next()
	
	dir.list_dir_end()
	
	# Remove the now-empty directory itself
	if delete_folder:
		var err = dir.remove(path)
		if err != OK:
			push_error("Failed to remove directory: %s" % path)
	
	return result


#deletes all user additional resources
const delete_pck_mark = "user://.delete_all_pck"
static func mark_all_pck_for_deletion():
	var file = File.new()
	file.open(delete_pck_mark, File.WRITE)
	file.store_string("1")
	file.close()
	
static func check_delete_all_pck():	
	var file = File.new()
	
	if !file.file_exists(delete_pck_mark):
		return
	
	var dir = Directory.new()

	var files_to_delete = []
	for folder in ["user://", "user://Mods/"]:
		for extension in [".pck", ".zip"]:
			files_to_delete += CFUtils.list_files_in_directory(folder, "", true, extension)

	for filename in files_to_delete:
		if file.file_exists(filename):
			var result = dir.remove(filename)
	
	dir.remove(delete_pck_mark)
	return

static func large_card_preview_offset(large_picture, container, preview_card_size = PREVIEW_CARD_SIZE):
	if !large_picture:
		return
		
	var mouse_pos = container.get_tree().current_scene.get_global_mouse_position()
	if gamepadHandler.is_mouse_input():		
		large_picture.rect_global_position = mouse_pos + Vector2(20, 20)
	else:
		var focused = container.get_focus_owner()
		if focused:
			mouse_pos = focused.get_global_position() + focused.rect_size/2
			large_picture.rect_global_position = mouse_pos + Vector2(20, 20)
	large_picture.rect_size = preview_card_size
#	large_picture.rect_scale = cfc.screen_scale
#	large_picture.rect_rotation = _preview_rotation
	
	var correction_offset = preview_card_size
	var top_left = large_picture.rect_global_position
	var bottom_left = large_picture.rect_global_position + Vector2(0, large_picture.rect_size.y)
	var top_right = large_picture.rect_global_position+ Vector2(large_picture.rect_size.x, 0)
	var bottom_right = large_picture.rect_global_position  + large_picture.rect_size
	
	if large_picture.rect_rotation == 90:
		correction_offset = Vector2(0, correction_offset.x)
		large_picture.rect_global_position.x += large_picture.rect_size.y	
		top_right = large_picture.rect_global_position
		top_left = large_picture.rect_global_position + Vector2(-large_picture.rect_size.y, 0)
		bottom_left = top_left + Vector2(0,large_picture.rect_size.x)
		bottom_right = top_right + Vector2(0,large_picture.rect_size.x)
		var _tmp = bottom_right
	
	#check for out of bounds preview and correct accordingly
	var screen_size = container.get_viewport().size/cfc.screen_scale
	var out_of_bounds = bottom_right
	if out_of_bounds.x > screen_size.x:
		large_picture.rect_global_position.x = mouse_pos.x - 50 - correction_offset.x

	if out_of_bounds.y > screen_size.y:
		large_picture.rect_global_position.y = screen_size.y - 50 - correction_offset.y


static func show_preview(card_id, large_picture):
	if cfc.get_setting("disable_card_images"):
		return
		#TODO support for text mode
	if !is_instance_valid(large_picture):
		return
			
	var card_data = cfc.get_card_by_id(card_id)
	var horizontal = card_data["_horizontal"]
	var filename = cfc.get_img_filename(card_id)	
	var new_img = load_img(filename)
	if not new_img:
		return	
	var imgtex = ImageTexture.new()
	imgtex.create_from_image(new_img)	
	large_picture.texture = imgtex
	large_picture.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	# In case the generic art has been modulated, we switch it back to normal colour
	large_picture.self_modulate = Color(1,1,1)

	var _preview_rotation = 0
	if horizontal:
		_preview_rotation = 90
		
	large_picture.rect_rotation = _preview_rotation	
	large_picture.rect_size = PREVIEW_CARD_SIZE	
	
	#fades in rather than popping up after a delay: a quick hover over the
	#cards barely shows it
	large_picture.modulate.a = 0.0
	large_picture.visible = true
	large_picture.create_tween().tween_property(large_picture, "modulate:a", 1.0, PREVIEW_FADE_IN) \
			.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)


static func team_up_data(card):
	var type_code = card.get_property("type_code")
	match type_code:
		"hero":
			var alter_ego_id = card.get_card_back_code()
			var alter_ego_card_data = cfc.get_card_by_id(alter_ego_id)	
			return {
				"subtitle" : alter_ego_card_data["shortname"].to_lower(),
				"title": card.get_property("shortname","").to_lower()
			}
		"alter_ego":
			var hero_id = card.get_card_back_code()
			var hero_card_data = cfc.get_card_by_id(hero_id)	
			return {
				"subtitle" : card.get_property("shortname","").to_lower(),
				"title":  hero_card_data["shortname"].to_lower(),
			}		
		"ally":
			return {
				"subtitle" : card.get_property("subname","").to_lower(),
				"title": card.get_property("shortname","").to_lower()
			}			
		_:
			return {}

#compares titles information for two unique cards, according to MC's rules
static func unique_cards_match(unique_card, card):
	var title = unique_card["title"]
	var subtitle = unique_card["subtitle"]
	var alter_ego_title = unique_card.get("alter_ego_title", "")

	var card_title = card["title"]
	var card_subtitle = card["subtitle"]
	var card_alter_ego_title = card.get("alter_ego_title", "")
			
	if title and (title == card_title):
		if (!subtitle and !card_subtitle and !card_alter_ego_title and !alter_ego_title):
			return card
	# The subtitle or alter-ego title of one matches the title, subtitle, or alter-ego title of the other. 		
	if subtitle and (subtitle in [card_title, card_subtitle, card_alter_ego_title]):
		return card
	if alter_ego_title and (alter_ego_title in [card_title, card_subtitle, card_alter_ego_title]):
		return card	
	if card_subtitle and (card_subtitle in [title, subtitle, alter_ego_title]):
		return card
	if card_alter_ego_title and (card_alter_ego_title in [title, subtitle, alter_ego_title]):
		return card
	return null

#id of the original card that card_id is a reprint of (duplicate_of_code),
#or card_id itself. All reprints of the same card share it, and count as
#the same card for deck limits
static func get_card_family_id(card_id) -> String:
	card_id = str(card_id)
	return str(cfc.duplicates.get(card_id, card_id))

static func can_add_card_to_deck(card_id, currently_in_deck):
	#if we pass an array of cards, count existing occurrences,
	#including reprints of the same card
	if typeof(currently_in_deck) == TYPE_ARRAY:
		var all_cards = currently_in_deck
		currently_in_deck = 0
		var family_id = get_card_family_id(card_id)
		for card in all_cards:
			if get_card_family_id(card.canonical_id) == family_id:
				currently_in_deck += 1

	if currently_in_deck > 2:
		return false
	
	var card_data = cfc.get_card_by_id(card_id)
		
	if currently_in_deck>0 and card_data.get("is_unique", 0):	
		return false	

	#"starting" cards: only one per deck
	if currently_in_deck>0 and card_data.get("starting", 0):	
		return false	

	var text = card_data.get("real_text", "").to_lower()
	
	if ("max 1 per deck" in text) and currently_in_deck > 0:
		return false
		
	if ("max 2 per deck" in text) and currently_in_deck > 1:
		return false			
		
	return true


static func get_translated_property(card_id, property, locale = ""):
	if !locale:
		locale = TranslationServer.get_locale()
	var card_data = cfc.get_card_by_id(card_id)
	var card_translations = cfc.card_translations
	if not card_data:
		return ""
			
	if !card_translations.has(locale):
		return card_data.get(property, "")
	
	var translated_card_data = card_translations[locale].get(card_id, {})
		
	#if original term doesn't exist, it might be because we're facedown, etc..
	#in which case we don't want to return the info	
	var original_value = card_data.get(property, "")
	if !original_value:
		return original_value
	
	#hack to return shortname when needed
	if property == "shortname":
		property = "Name"	
			
	if !translated_card_data or !translated_card_data.has(property):
		return original_value
	
	return translated_card_data[property] 

# Customization functions
static func import_img(path, destination):
	var img = load_img(path)
	if !img:
		return false
	var dir = Directory.new()
	var error = dir.copy(path, destination)
	if error:
		return false
	return true
	
static func import_battle_background(path):
	return import_img(path,"user://Gfx/wallpaper.png")

static func import_card_back(path):
	return import_img(path, "user://Gfx/card_back.png")
	
#card here is either a card id or a card name, we try to accomodate for both
static func get_corrected_card_id (card, constraints = {}, fuzzy_fallback = true) -> String:
	#if it's in the database, it's already an id
	if cfc.card_definitions.has(card):
		var card_data = cfc.card_definitions[card]
		return card_data["_code"]
	
	#otherwise it's a short name or a long name
	var actual_card_name = cfc.lowercase_card_name_to_name.get(card.to_lower(), "")
	if !actual_card_name:
		actual_card_name = cfc.shortname_to_name.get(card.to_lower(), "")
		
	#we got the card's full name, now we reach for its actual id by looking in all sets
	#in some cases this is a non unique situation, beware!
	var boxes = cfc.box_contents_by_name
	for box_name in boxes:
		var box = boxes[box_name]
		if box.has(actual_card_name):
			var found = true
			var card_datas = box[actual_card_name]
			var card_data = card_datas[0]
			for key in constraints:
				if card_data[key] != constraints[key]:
					found = false
					break
			if found:
				return card_data["_code"]
	
	if fuzzy_fallback:
		var card_info = cfc.retrieve_card_info_from_fuzzy_name(card)
		if card_info and card_info.has("code"):
			return card_info["code"]	
			
	return ""

#TODO bring up to speed with ScriptObject's retrieve_integer_property
static func retrieve_integer_property(property, dict, context):
	var value = dict.get(property, null)
	if value == null:
		return 0

	var int_multiplier = 1
			
	var value_str = str(value)	

	if value_str.ends_with("p") and value_str.trim_suffix("p").is_valid_integer():
			value = int(value_str.trim_suffix("p")) * context.get("hero_count", 1)				
	else:
		value = int(value)

	value *= int_multiplier

	var plus_value = retrieve_integer_property("plus_" + property, dict, context )
	if plus_value:
		value += plus_value	
		
	return value	

const _themes_cache = {}
static func theme_flatbox_1():
	var id = "flatbox1"
	if _themes_cache.has(id):
		return _themes_cache[id]
		
	var style_box = StyleBoxFlat.new()
	style_box.border_color = Color(0.9, 0.9, 0.9) # Set border color
	style_box.bg_color = Color(0, 0, 0) # Set border color
	style_box.corner_radius_top_left = 10
	style_box.corner_radius_top_right = 10
	style_box.corner_radius_bottom_left = 10
	style_box.corner_radius_bottom_right = 10
	style_box.set_border_width_all(2)
	
	_themes_cache[id] = style_box
	return style_box

const _all_team_up_cards = {}
static func get_team_up_cards():
	if ! _all_team_up_cards:
		for card_id in cfc.card_definitions:
			var found_scripts = cfc.set_scripts.get(card_id,{})
			if !found_scripts:
				continue
			if card_id == "32021":
				var _tmp = 1	
			var path:Array = find_string_in_variant(found_scripts,"team_up")
			if path:
				
				var root = found_scripts
				if !typeof(root) in [TYPE_DICTIONARY, TYPE_ARRAY]:
					continue
				for i in path.size():
					var subkey = path[i]
					root = root[subkey]

				if typeof(root) != TYPE_DICTIONARY:
					continue					
				var team_members = root["team_up"]			
				_all_team_up_cards[card_id] = [team_members[0].to_lower(), team_members[1].to_lower()]
	return 	_all_team_up_cards

static func find_team_up_card(team_up_data):
	var titles1 = team_up_data[0].values()
	var titles2 = team_up_data[1].values()

	get_team_up_cards()
	
	for i in titles1:
		for j in titles2:
			for card_id in _all_team_up_cards:
				var team_members = _all_team_up_cards[card_id]
				if team_members[0] == i and team_members[1] == j:
					return card_id
				if team_members[0] == j and team_members[1] == i:
					return card_id
	return ""

static func find_team_up_cards_for_hero(card_id):
	#prime the cache
	get_team_up_cards()
	var results = []
	
	var hero_data = cfc.get_card_by_id(card_id)
	var alter_ego_data = cfc.get_alter_ego_data(card_id)
	var hero_name = hero_data["Name"].to_lower()
	var alter_ego_name = alter_ego_data["Name"].to_lower()
	
	for card_id in _all_team_up_cards:
		var team_members = _all_team_up_cards[card_id]
		if team_members[0] == hero_name or team_members[1] == hero_name:	
			results.append(card_id)
		elif team_members[0] == alter_ego_name or team_members[1] == alter_ego_name:		
			results.append(card_id)
	return results

static func get_nemesis_set_name(card_id_or_data):
	var card_data = card_id_or_data
	if typeof(card_id_or_data) == TYPE_STRING:
		card_data = cfc.get_card_by_id(card_id_or_data)
	
	var hero_set = card_data["card_set_code"]
	var nemesis_set = hero_set + "_nemesis"
	return nemesis_set
