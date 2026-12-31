class_name SetScripts_All
extends Reference


static func has_interrupt(script:Dictionary) -> String:
	var results = []
	for _k in script.keys():
		var k:String = _k
		if (k.begins_with("interrupt")):
			results.append(k)
	return results

static func keyword_to_script(keyword, _value):
	match keyword:
		"setup" :
			return { 
				"setup_keyword": {
					"all": [
						{
							"name": "move_card_to_board",
							"subject": "self",
						},					
					]
				}
			}
	return null		

# This fuction merges text files scripts for a given card 
# with default rules for the game (rules that apply to all cards)
# Specifically, it converts card keywords (cost, threat,...) into actual scripts for the engine
static func get_scripts(scripts: Dictionary, card_id: String, _get_modified = true) -> Dictionary:
	if !_get_modified:
		return scripts.get(card_id,{})

	var card = cfc.card_definitions[card_id]
	
	var type_code:String = card.get("type_code", "") 
	var play_action : Dictionary = {
		"name": "play_card",
		"subject": "self",
#		"is_cost" : true,
	}	
	#once its cost is paid, the card leaves the pile it is played from
	#(a cost: the effects, its own included, run with the card out of the hand
	#or deck: Spiritual Meditation played from the top of Magik's deck
	#doesn't draw itself)
	var start_playing_action : Dictionary = {
		"name": "start_playing_card",
		"subject": "self",
		"is_cost" : true,
	}	


	
	var script:Dictionary = scripts.get(card_id,{})
	if script :
		pass #debug location for breakpoints
	script = script.duplicate()
	
	#Add game specific rules valid for all cards

	var post_play_actions = []
	var hand_constraints = []

	var play_only_if_traits =  card.get("play_only_if_traits", [])
	if play_only_if_traits:
		hand_constraints.append(
				{
					"name": "constraints",
					"is_cost": true,
					"constraints": [
						{
							"func_name": "identity_has_trait",
							"func_params": {
								"trait": play_only_if_traits
							}
						}
					]
				}			
		)
		
	#cards entering play can be kept out of it (CardTemplate.cannot_enter_play)
	if type_code in ["ally", "upgrade", "support", "player_side_scheme"]:
		hand_constraints.append({"name": "constraints", "is_cost": true, "can_enter_play": true})

	#Max 1 per player constraints, when not hardcoded in script already	
	var has_manual_hand = script.get("manual", {}).get("hand", {})		
	var max_1_per_player = card.get("max 1 per player", 0)
	if max_1_per_player:
		var hand_has_max_1_per_player = WCUtils.is_string_in_variant(has_manual_hand, "max_per_hero")		
		if !hand_has_max_1_per_player:
			hand_constraints.append(
				{	
					"name": "constraints",
					"is_cost": true,
					"max_per_hero": 1
				}			
			)			
			
	if (type_code == "event"):
		if card.get("max 1 per phase"):
				hand_constraints.append(
					{	
						"name": "constraints",
						"is_cost": true,
						"max_per_phase": 1
					}			
				)	
		if card.get("max 1 per round"):
				hand_constraints.append(
					{	
						"name": "constraints",
						"is_cost": true,
						"max_per_round": 1
					}			
				)							
		var is_defense = card.get("trait_defense", 0)
		if is_defense:
			post_play_actions.append(
				{
					"name": "set_defender",
					"subject": "my_identity"
				}
			)
		
		if !script.get("_ignore_trait_constraint"):	
			for trait in ["defense", "thwart", "attack"]:
				var has_trait = card.get("trait_" + trait, 0)
				if has_trait:
					hand_constraints.append(
						{	
							"name": "constraints",
							"is_cost": true,
							"tags": [trait + "_ability"]
						}			
					)			
	#interrupt or response replacements
	var interrupt_scripts = has_interrupt(script)

	var process_manual_cost = true
	if (type_code == "event" && interrupt_scripts):
		if !has_manual_hand:
			process_manual_cost = false
			
		var playFromHand_pre: Array = hand_constraints
		var playFromHand_post: Array = []
		if (card.has("Cost")):
			playFromHand_pre +=  [
				{
					"name": "pay_regular_cost",
					"is_cost": true,
					"cost" : "card_cost", #keyword here to retrieve cost realtime
				},
				start_playing_action.duplicate(),
			]	
			playFromHand_post += [play_action]
		
		playFromHand_post += post_play_actions
					
		var playInterrupt: Dictionary = {}
		for interrupt_script in interrupt_scripts:			
			#TODO add trigger filters + interrupt data
			playInterrupt[interrupt_script] =  {
				"hand" : playFromHand_pre + playFromHand_post
			} 
		script = WCUtils.merge_dict(script, playInterrupt, true)
	if process_manual_cost: #Regular cards
		#Play From hand: discard a specific number of cards to play
		var playFromHand_pre: Dictionary = { }
		var playFromHand_post: Dictionary = { }
		if (card.has("Cost")):
			playFromHand_pre = {
				"manual": {
					"hand": hand_constraints + [
						{	
							"name": "constraints",
							"is_cost": true,
							"tags": ["as_action"]
						},	
						{
							"name": "pay_regular_cost",
							"is_cost": true,
							"cost" : "card_cost", #keyword here to retrieve cost realtime
						},
						start_playing_action.duplicate(),
					] 
				}
			}
			playFromHand_post = {				
				"manual": {
					"hand": [play_action] +  post_play_actions
				}
			}			
		#existing scripts are occasionally a dictionary instead of 
		#array. e.g. Flora and Fauna. In this case the merge is a bit more complicated	
		var hand_script = script.get("manual", {}).get("hand", [])
		if typeof(hand_script) == TYPE_DICTIONARY:
			var to_merge_pre = playFromHand_pre["manual"]["hand"]
			var to_merge_post = playFromHand_post["manual"]["hand"]
			var bypass_cost = hand_script.get("_rules", {}).get("bypass_cost", [])
			for key in hand_script.keys():
				if key == "_rules":
					continue
				if !(key in bypass_cost):
					hand_script[key] = to_merge_pre + hand_script[key] + to_merge_post
		else:	
			#note: order matters here in some cases. generally speaking
			# we want cost to be paid first, therefore be at the top of the array			
			script = WCUtils.merge_dict( playFromHand_pre, script, true)
			script = WCUtils.merge_dict( script, playFromHand_post,  true)
		if "scheme" in type_code:
			var scheme_comes_to_play: Dictionary = { 
				"self_moved_to_board": {
					"board": [
						{
							"name": "scheme_base_threat",
						},					
					]
				}
			}
			
			script = WCUtils.merge_dict(script,scheme_comes_to_play, true)
	
	if type_code == "ally" or type_code == "hero":
		var actions = get_basic_power_actions(card["can_thwart"], card["can_attack"])
		if actions:
			var ally_actions: Dictionary = { 
				"manual": {
					"board": actions
				}
			}		
			script = WCUtils.merge_dict(script,ally_actions, true)

	if type_code == "alter_ego": 
		var alter_ego_actions: Dictionary = { 
			"manual": {
				"board": {
					"recover": [
						{	
							"name": "constraints",
							"is_cost": true,
							"tags": ["as_action"]
						},						
						{
							"name": "exhaust_card",
							"subject": "self",
							"is_cost" : true,
						},							
						{
							"name": "recovery",
							"subject": "self",
							"is_cost": true,	
							"needs_subject": true,
							"tags": ["basic power"]
						}				
					]
				}
			}			
		}		
		script = WCUtils.merge_dict(script,alter_ego_actions, true)

	if type_code == "hero"  or type_code == "alter_ego":
		var identity_actions: Dictionary = { 			
			"ally_limit_rule": {
				"board": [
					{
						"is_cost": true,
						"subject_index": "top",
						SP.KEY_SELECTION_OPTIONAL: false,
						"name": "discard",
						"subject":"boardseek",
						"subject_count": "all",
						"selection_count": 1,
						"selection_type": "equal",					
						"needs_selection": true,
						"filter_state_seek": [{
							"filter_group" : "group_allies_my_hero"
						}],
						"display_title": "Ally limit (discard 1)"
					}				
				]
			},
			"restricted_limit_rule": {
				"board": [
					{
						"is_cost": true,
						"subject_index": "top",
						SP.KEY_SELECTION_OPTIONAL: false,
						"name": "discard",
						"subject":"boardseek",
						"subject_count": "all",
						"selection_count": 1,
						"selection_type": "equal",					
						"needs_selection": true,
						"filter_state_seek": [{
							"filter_group" : "play_area_my_hero",
							"filter_properties" : {"restricted" : 1}
						}],
						"display_title": "Restricted limit (discard 1)"
					}				
				]
			},
			"player_side_scheme_limit_rule": {
				"board": [
					{
						"is_cost": true,
						"subject_index": "top",
						SP.KEY_SELECTION_OPTIONAL: false,
						"name": "discard",
						"subject":"boardseek",
						"subject_count": "all",
						"selection_count": 1,
						"selection_type": "equal",					
						"needs_selection": true,
						"filter_state_seek": [{
							"filter_group" : "group_player_side_schemes",
						}],
						"display_title": "Player Side Scheme limit (discard 1)"
					}				
				]
			},							
			"mulligan": {
				"board": [
					{
						"name": "move_card_to_container",
						"is_cost": true,
						"subject": "index",
						"subject_count": "all",
						"subject_index": "top",
						SP.KEY_NEEDS_SELECTION: true,
						SP.KEY_SELECTION_COUNT:0, 
						SP.KEY_SELECTION_TYPE: "min",
						SP.KEY_SELECTION_OPTIONAL: true,
						"hide_ok_on_zero": true,
						"src_container": "hand",
						"dest_container": "discard",						
						"display_title": "__mulligan__"
					},
					{
						"name" : "draw_to_hand_size",
					}				
				]
			},			
			"end_phase_discard": {
				"board": [
					{
						"name": "end_phase_discard",
						"is_cost": true,
						"subject": "index",
						"subject_count": "all",
						"subject_index": "top",
						SP.KEY_NEEDS_SELECTION: true,
						SP.KEY_SELECTION_COUNT:0, 
						SP.KEY_SELECTION_TYPE: "min",
						SP.KEY_SELECTION_OPTIONAL: true,
						"hide_ok_on_zero": true,
						"src_container": "hand",						
						"display_title": "__end_phase_discard__"
					}				
				]
			}						
		}
		
		#adding change form script as needed
		var change_form_script =  {
			"manual": {
				"board": {
					"Change Form": [
						{	
							"name": "constraints",
							"is_cost": true,
							"tags": ["as_action"]
						},						
						{
							"name": "change_form",
							"subject": "self",
							"is_cost" : true,
							"tags": ["player_initiated"]
						}	
					]			
				}
			}
		}		
		#if the card has its own change form scripts (e.g. Ant-Man), we don't use the default one
		var existing_manual_board_scripts = script.get("manual", {}).get("board", [])	
		if typeof(existing_manual_board_scripts) == TYPE_DICTIONARY:
			for key in existing_manual_board_scripts:
				if key.to_lower().begins_with("change form"):
					change_form_script = {}
					break		
		if change_form_script:
			identity_actions = WCUtils.merge_dict(identity_actions, change_form_script)
					
		script = WCUtils.merge_dict(script,identity_actions, true)


	
	if type_code in ["villain", "minion", "leader"]:
		var enemy_scripts = get_enemy_scripts()
		script = WCUtils.merge_dict(script,enemy_scripts, true)
	var keywords:Dictionary = card.get("keywords", {})
	for keyword in keywords.keys():
		if !keywords[keyword]:
			continue
		var k_script = keyword_to_script(keyword, keywords[keyword])
		if (k_script):
			script = WCUtils.merge_dict(script,k_script, true)
	
	if type_code == "attachment":
		var alterants = []
		var mods = {}
		for action in ["attack", "scheme", "thwart"]:
			mods[action] = card.get(action, 0)
		
		#marvelcdb sometimes uses "scheme" instead of "thwart" for some attachments	
		if mods["scheme"] and !mods["thwart"]:
			mods["thwart"] = mods["scheme"]
		if mods["thwart"] and !mods["scheme"]:
			mods["scheme"] = mods["thwart"]	
		
		for key in mods:		
			var value = mods[key]
			if value:
				alterants.append(
					{
						"filter_task": "get_property",
						"filter_property_name": key,
						"trigger": "host",
						"alteration": value
					}
				)
		if alterants:
			var a_script = {
				"alterants": {
					"board": alterants
				}
			}
			script = WCUtils.merge_dict(script,a_script, true)
	
#	if card["Name"] == "Rapid Growth":
#		var string = JSON.print(script, '\t')			
#		var _tmp = 1
	
	return script

#basic thwart / attack actions of allies and heroes ("manual" board scripts)
#also given at runtime to cards that become allies (Black Cat minion)
static func get_basic_power_actions(can_thwart, can_attack) -> Dictionary:
	var actions = {}
	for action in ["thwart", "attack"]:
		var can_do = can_thwart if action == "thwart" else can_attack
		if !can_do:
			continue
		var target = "schemes" if action == "thwart" else "enemies"
		var action_script = [
			{	
				"name": "constraints",
				"is_cost": true,
				"tags": ["as_action"]
			},						
			{
				"name": "exhaust_card",
				"subject": "self",
				"is_cost" : true,
			},						
			{
				"name": action,
				"subject": "target",
				"is_cost": true,
				"needs_subject": true,
				"tags": [action, "basic power"],
				"filter_state_subject": [{
					"filter_group": "group_" + target
				},],						
			},					
		]
		actions[action] = action_script
	return actions

static func get_enemy_scripts():
	var enemy_scripts: Dictionary = { 
		"enemy_attack": {
			"board": [
				{
					"name": "enemy_attack",
					"subject": "boardseek",	
					"subject_count": "all",
					"hide_ok_on_zero": true,
					SP.KEY_NEEDS_SELECTION: true,
					SP.KEY_SELECTION_COUNT: 1,
					SP.KEY_SELECTION_TYPE: "max",
					SP.KEY_SELECTION_OPTIONAL: true,
					"filter_state_seek": [{
						"filter_group": "group_defenders"
					},],
				}					
			]
		},
		"commit_scheme": {
			"board": [
				{
					"name": "commit_scheme",
				}					
			]
		}			
	}
	return enemy_scripts		
