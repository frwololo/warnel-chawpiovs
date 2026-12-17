class_name GameObserverItem
extends WCCard

var parent_script = null
var script_definition:= {}

# Declare member variables here. Examples:
# var a = 2
# var b = "text"

func set_values(_parent_script, _script: Dictionary):
	if _parent_script and typeof (_parent_script) != TYPE_OBJECT:
		var _error = 1
		_parent_script = null
		cfc.LOG("{obj_type} Incorrect object type in GameObserverItem.set_values", true) 
	parent_script = _parent_script
	script_definition = precompute_script_values(_script)

	canonical_name = "Game Observer Item"
	
	#initializing the owner_id to a value >=0 is required to pass security checks in execute_scripts
	#TODO this is fishy, rather than parent_script, might want the targeted card to own this?
	var owner_hero_id = 0
	if parent_script:
		if parent_script.subjects:
			owner_hero_id = parent_script.subjects[0].get_controller_hero_id()
		if !owner_hero_id:
			owner_hero_id = WCScriptingEngine.get_hero_id_from_script(parent_script)
	init_owner_hero_id(owner_hero_id )
	set_controller_hero_id(owner_hero_id)
	
	#more required data to pass script execution
	properties["type_code"] = "game_observer_item"
	register_signals()

#retrieves and hardcodes values as needed from parent script
func precompute_script_values(script_def):
	var result = null
	match typeof(script_def):
		TYPE_DICTIONARY:
			result = {}	
			for key in script_def.keys():
				var value = script_def[key]
				result[key] = precompute_script_values(value)

		TYPE_ARRAY:
			result = []
			for x in script_def:
				var computed = precompute_script_values(x)
				result.append(computed)

		TYPE_STRING:
			if script_def.begins_with("parent_"):
				var value = script_def.replace("parent_", "")
				var property = parent_script.retrieve_integer_property(value)
				result = property
			else:
				result = script_def
		_:
			result = script_def
	return result
		
func get_parent_script():
	return parent_script

# Called when the node enters the scene tree for the first time.
func _class_specific_ready():
	add_to_group("scriptables")
	scripting_bus.connect("scripting_event_triggered", self, "execute_scripts")


func retrieve_scripts(trigger, _filters:={}) -> Dictionary:
	var the_scripts = script_definition.get(trigger, {})
	return the_scripts.duplicate()
	
func retrieve_all_scripts():
	return script_definition

#Functions from Card/WCCard we want to override with empty stuff (related to display, etc...)
func _class_specific_input(_event) -> void:
	pass
	
func _class_specific_process(_delta):
	pass



func _init_card_layout() -> void:
	pass

	
func set_card_size(_value: Vector2, _ignore_area = false) -> void:
	pass

func load_from_json(description):
	.load_from_json(description)
	set_values(description["parent_script"],description["script_definition"] )
	
func export_to_json():
	var result = .export_to_json()
	result["parent_script"] = parent_script
	result["script_definition"] = script_definition	
	return result
