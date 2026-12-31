# The campaign definitions: one file per campaign box,
# Sets/Campaign_<box>.json (Sets_fanmade too, when fanmade sets are enabled).
# The scenarios themselves stay in _scenarios.json: a campaign file only
# references them (scheme_id) and adds what the campaign changes: its log,
# its map, the Setup and Victory steps of each scenario, its reward steps.
# See "Campaign mode: design" for the format.
extends Reference

const FILE_PREFIX := "Campaign_"

#campaign code -> definition (the file's content, with its "code")
const _campaigns := {}
#campaign codes, in the order of the boxes
const _ordered := []

static func _load():
	if _campaigns:
		return
	var folders = ["Sets"]
	if cfc.get_setting("enable_fanmade_sets"):
		folders.append("Sets_fanmade")
	for box_name in cfc.box_contents_by_name:
		for folder in folders:
			var filename = folder + "/" + FILE_PREFIX + box_name + ".json"
			if !WCUtils.file_exists(filename):
				continue
			var data = WCUtils.read_json_file_with_user_override(filename)
			if typeof(data) != TYPE_DICTIONARY or !data:
				continue
			#the file's "_macros": {"name": value}, used as {"name": {}} (an
			#array macro in a list of tasks is inserted in it). In the file's
			#order: a macro can use the ones defined after it
			var macros = data.get("_macros", {})
			data.erase("_macros")
			#"name": "set_scripts": the macro of the box's SetScripts file (its
			#"_macros"), shared with its card scripts (Agents of S.H.I.E.L.D.:
			#the A.I.M. envelope of Baron Zemo's setup)
			var set_macros = null
			for macro_key in macros:
				if typeof(macros[macro_key]) == TYPE_STRING and macros[macro_key] == "set_scripts":
					if set_macros == null:
						var set_file = WCUtils.read_json_file_with_user_override(folder + "/SetScripts_" + box_name + ".json")
						set_macros = set_file.get("_macros", {}) if typeof(set_file) == TYPE_DICTIONARY else {}
					macros[macro_key] = set_macros.get(macro_key, [])
			for macro_key in macros:
				data = WCUtils.replace_one_macro(data, macro_key, macros[macro_key])
			#JSON numbers are floats: the filters compare integers (a float
			#is compared as a string: "trait_experimental": 0 with "gt"
			#matched no card), as for the SetScripts
			data = WCUtils.replace_real_to_int(data)
			var code = str(data.get("code", box_name))
			data["code"] = code
			if !data.has("box"):
				data["box"] = box_name
			if !_campaigns.has(code):
				_ordered.append(code)
			_campaigns[code] = data

#for tests and after a change of the fanmade setting
static func reload():
	_campaigns.clear()
	_ordered.clear()
	_load()

static func get_campaign_codes() -> Array:
	_load()
	return _ordered.duplicate()

static func get_campaign(code) -> Dictionary:
	_load()
	return _campaigns.get(code, {})

#the campaigns a scenario is part of (scheme_id as the scenarios know it)
static func get_campaigns_for_scheme(scheme_id) -> Array:
	_load()
	var result = []
	for code in _ordered:
		var scenarios = _campaigns[code].get("scenarios", {})
		if typeof(scenarios) != TYPE_DICTIONARY:
			continue
		for node_id in scenarios:
			if get_node_scheme_id(code, node_id) == str(scheme_id):
				result.append(code)
				break
	return result

static func get_campaign_name(code) -> String:
	return str(get_campaign(code).get("name", code))

#the log schema: key -> {"scope": "player"|"group", "type": "flag"|"counter"
#|"cards"|"choice"|"status", "label", "default", "hidden", "banned"}
static func get_log_schema(code) -> Dictionary:
	var result = get_campaign(code).get("log", {})
	return result if typeof(result) == TYPE_DICTIONARY else {}

static func get_map(code) -> Dictionary:
	var result = get_campaign(code).get("map", {})
	return result if typeof(result) == TYPE_DICTIONARY else {}

static func get_start_node(code) -> String:
	return str(get_map(code).get("start", ""))

static func get_map_node(code, node_id) -> Dictionary:
	var nodes = get_map(code).get("nodes", {})
	if typeof(nodes) != TYPE_DICTIONARY:
		return {}
	var result = nodes.get(node_id, {})
	return result if typeof(result) == TYPE_DICTIONARY else {}

#the map nodes in the order a linear campaign plays them (start, then each
#"next"), then any node not reached that way
static func get_ordered_nodes(code) -> Array:
	var nodes = get_map(code).get("nodes", {})
	if typeof(nodes) != TYPE_DICTIONARY:
		return []
	var result = []
	var node_id = get_start_node(code)
	while node_id and nodes.has(node_id) and !(node_id in result):
		result.append(node_id)
		node_id = str(nodes[node_id].get("next", ""))
	for key in nodes:
		if !(key in result):
			result.append(key)
	return result

static func get_next_node(code, node_id) -> String:
	return str(get_map_node(code, node_id).get("next", ""))

static func is_final_node(code, node_id) -> bool:
	return bool(get_map_node(code, node_id).get("final", false))

#"layout": "free": the group chooses the next scenario on the campaign screen
#(Fear No Evil: any scenario not completed or failed, the final one once all
#the others are). "linear" (default): each node's "next"
static func is_free_layout(code) -> bool:
	return str(get_map(code).get("layout", "linear")) == "free"

#the map's "progression" (Fear No Evil): before each choice of scenario,
#"draw" scenarios not resolved (not completed, failed or final) at random
#progress once (twice when only one is left), failed after "fail_at"
static func get_progression(code) -> Dictionary:
	var result = get_map(code).get("progression", {})
	return result if typeof(result) == TYPE_DICTIONARY else {}

#the map's "unique_villains" (Fear No Evil): a scenario offering a choice of
#villains (_scenarios.json "villains") gets one at random when it is first
#launched, not one an other scenario of the campaign got, and keeps it
static func has_unique_villains(code) -> bool:
	return bool(get_map(code).get("unique_villains", false))

#the map's "exclude_hero_villains" (Shadowland), with "unique_villains": no
#villain named as a player's hero (Daredevil, Elektra)
static func excludes_hero_villains(code) -> bool:
	return bool(get_map(code).get("exclude_hero_villains", false))

#the scenario of a map node: {"scheme_id", "setup", "victory", "defeat", ...}
static func get_node_scenario(code, node_id) -> Dictionary:
	var scenarios = get_campaign(code).get("scenarios", {})
	if typeof(scenarios) != TYPE_DICTIONARY:
		return {}
	var result = scenarios.get(node_id, {})
	return result if typeof(result) == TYPE_DICTIONARY else {}

#keys of the scenario's _scenarios.json entry replaced in a campaign game:
#the campaign's "scenario_overrides" (all its scenarios), then the node's
#(Agents of S.H.I.E.L.D.: "grid_setup_overrides", 2 columns for
#villain_misc and its Board Members)
static func get_scenario_overrides(code, node_id) -> Dictionary:
	var result = {}
	for source in [get_campaign(code), get_node_scenario(code, node_id)]:
		var overrides = source.get("scenario_overrides", {})
		if typeof(overrides) == TYPE_DICTIONARY:
			for key in overrides:
				result[key] = overrides[key]
	return result

#the scheme id of a node's scenario, as the scenarios know it ("04061a")
static func get_node_scheme_id(code, node_id) -> String:
	var scheme_id = str(get_node_scenario(code, node_id).get("scheme_id", ""))
	if !scheme_id:
		return ""
	return ScenarioDeckData._get_corrected_scheme_card_id(scheme_id)

static func get_node_name(code, node_id) -> String:
	var scenario = get_node_scenario(code, node_id)
	if scenario.has("name"):
		return str(scenario["name"])
	var scheme_id = get_node_scheme_id(code, node_id)
	if scheme_id:
		#loads the scenarios (the villain lookup does not)
		var _display_name = ScenarioDeckData.get_scenario_display_name(scheme_id)
		var villain = ScenarioDeckData.get_first_villain_from_scheme(scheme_id)
		if typeof(villain) == TYPE_DICTIONARY and villain.get("shortname"):
			return str(villain["shortname"])
		return cfc.get_card_name_by_id(scheme_id)
	return node_id

#the task list of one of a node's script ("setup", "victory", "defeat"),
#then the "expert_<name>" tasks in an expert campaign, or the
#"standard_<name>" ones in a standard campaign
static func get_node_script(code, node_id, script_name, expert_campaign := false) -> Array:
	var scenario = get_node_scenario(code, node_id)
	var result = []
	var tasks = scenario.get(script_name, [])
	if typeof(tasks) == TYPE_ARRAY:
		result += tasks
	tasks = scenario.get(("expert_" if expert_campaign else "standard_") + script_name, [])
	if typeof(tasks) == TYPE_ARRAY:
		result += tasks
	return result.duplicate(true)

#the expert campaign rules: {"heal": {"cards": [...], "text"},
#"lose_on_final_defeat": true}
#what each player chooses when the campaign starts, with their hero (Mutant
#Genesis: a role): {log key: {"label", "unique": true (a different one each),
#"text"}}, the options are the log entry's ("options": {value: label})
#what each player may pick when a scenario is launched (Mutant Genesis:
#role-building), see CampaignSteps.get_launch_pick_pool. A node with a
#"launch_picks": {"condition"} entry asks for them
static func get_launch_picks(code) -> Dictionary:
	var result = get_campaign(code).get("launch_picks", {})
	return result if typeof(result) == TYPE_DICTIONARY else {}

#the choice the group makes when a scenario is launched (NeXt Evolution: the
#campaign player side scheme), see CampaignSteps.launch_choice_needed
static func get_launch_choice(code) -> Dictionary:
	var result = get_campaign(code).get("launch_choice", {})
	return result if typeof(result) == TYPE_DICTIONARY else {}

static func get_team_choices(code) -> Dictionary:
	var choices = get_campaign(code).get("team_choices", {})
	return choices if typeof(choices) == TYPE_DICTIONARY else {}

static func get_expert(code) -> Dictionary:
	var result = get_campaign(code).get("expert", {})
	return result if typeof(result) == TYPE_DICTIONARY else {}

#a between-scenario step (reward screen): {"type": "choose_card"|..., ...}
static func get_step(code, step_id) -> Dictionary:
	var steps = get_campaign(code).get("steps", {})
	if typeof(steps) != TYPE_DICTIONARY:
		return {}
	var result = steps.get(step_id, {})
	return result if typeof(result) == TYPE_DICTIONARY else {}

#card ids, as the cards know them
static func get_prohibited_cards(code) -> Array:
	var result = []
	for card in get_campaign(code).get("prohibited_cards", []):
		var card_id = cfc.get_corrected_card_id(str(card))
		if card_id:
			result.append(card_id)
	return result

static func get_prohibited_modular_sets(code) -> Array:
	var result = get_campaign(code).get("prohibited_modular_sets", [])
	return result if typeof(result) == TYPE_ARRAY else []

#"modular_log": {modular set code: group flag of the log} (MojoMania: the
#modular sets used are checked off, "check_off_modulars")
static func get_modular_log(code) -> Dictionary:
	var result = get_campaign(code).get("modular_log", {})
	return result if typeof(result) == TYPE_DICTIONARY else {}

#the modular sets a scenario of the campaign can't use: the prohibited ones,
#and those checked off in the log (TeamSelection: unless there aren't enough
#others)
static func get_excluded_modular_sets(state) -> Array:
	if !state:
		return []
	var result = get_prohibited_modular_sets(state.campaign_id).duplicate()
	var modular_log = get_modular_log(state.campaign_id)
	for modular_id in modular_log:
		if state.get_int_value(str(modular_log[modular_id])) and !(modular_id in result):
			result.append(modular_id)
	return result
