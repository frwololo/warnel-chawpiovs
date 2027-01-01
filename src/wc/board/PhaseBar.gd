extends Node2D


var phase_headers = [
	"Player Turn",
	"Threat",
	"Villain activates",
	"Encounters"
]

var phase_data = []

#width of the threat phase (it has a single icon, see do_preload)
const THREAT_PHASE_MIN_WIDTH := 100
var all_phase_icons = []
var active_icon = null
var all_phase_headers = []
var loaded = false
var is_shown = true

#the icon's scene: PhaseBarIcon.new() would only create its script, without
#the Texture1, Texture2... child nodes the script looks for
const PhaseBarIconScene = preload("res://src/wc/board/PhaseBarIcon.tscn")

onready var phases:HBoxContainer = get_node("%Phases")
# Called when the node enters the scene tree for the first time.

func _ready():
	is_shown = cfc.get_setting("phasebar_visible")

	if is_shown:
		$UpDownButton.rect_rotation = 0
		self.position.y = 0
	else:
		self.position.y = -60
		$UpDownButton.rect_rotation = 180
	
	scripting_bus.connect("would_reveal", self, "_encounter_would_reveal")	
	scripting_bus.connect("step_about_to_start", self, "_game_step_about_to_start")	
	scripting_bus.connect("hero_phase_status_changed", self, "_hero_phase_status_changed")
	scripting_bus.connect("identity_changed_form", self, "_identity_changed_form")
	#identity_changed_form is only emitted when something listens to it
	#(CFConst.OPTIONAL_SIGNALS): registered like a card that has a script for it.
	#NORMAL level, so this does not put anything on the stack
	scripting_bus.register_card_signal(self, "identity_changed_form", false)
	gameData.connect("first_player_changed", self, "_first_player_changed")
	do_preload()
	pass

func _exit_tree():
	scripting_bus.unregister_card(self)
	
func _process(_delta:float):	
	pass

func do_preload():
	if loaded:
		return
	if !phases:
		return
		
	for phase in PhaseBarIcon.Mode.size():
		var header = phase_headers[phase]
		var phase_info = VBoxContainer.new()
		#the Phases HBoxContainer shares its width between the phase_info
		#boxes that have SIZE_EXPAND. The threat phase has a single icon:
		#no SIZE_EXPAND, it only takes its minimum width (its header's or
		#its icon's)
		phase_info.rect_min_size.x = THREAT_PHASE_MIN_WIDTH
		if phase == PhaseBarIcon.Mode.THREAT:
			phase_info.size_flags_horizontal = Control.SIZE_FILL
		else:
			phase_info.size_flags_horizontal = Control.SIZE_FILL | Control.SIZE_EXPAND

		#header		
		var label = Label.new()
		label.theme_type_variation = "SmallHeader"
		label.text = header.to_upper() 
		phase_info.add_child(label)
		all_phase_headers.append(label)
		
		#contents
		var phase_contents = HBoxContainer.new()
		
		match phase:
			PhaseBarIcon.Mode.PLAYER_TURN:
				phase_contents.size_flags_horizontal = Control.SIZE_FILL | Control.SIZE_EXPAND
				
				for hero_id in _hero_order():
					var icon = PhaseBarIconScene.instance()
					icon.setup(PhaseBarIcon.Mode.PLAYER_TURN, hero_id)
					phase_contents.add_child(icon)
					all_phase_icons.append(icon)
					
			PhaseBarIcon.Mode.THREAT:
				#(inside a VBoxContainer, only the vertical flags change the
				#box's height: the horizontal ones only fill or not its width)
				phase_contents.size_flags_horizontal = Control.SIZE_FILL

				var threat_icon = PhaseBarIconScene.instance()
				threat_icon.setup(PhaseBarIcon.Mode.THREAT)
				phase_contents.add_child(threat_icon)
				all_phase_icons.append(threat_icon)
			PhaseBarIcon.Mode.VILLAIN_ACTIVATES:	
				phase_contents.size_flags_horizontal = Control.SIZE_FILL | Control.SIZE_EXPAND

				for hero_id in _hero_order():
					var icon = PhaseBarIconScene.instance()
					icon.setup(PhaseBarIcon.Mode.VILLAIN_ACTIVATES, hero_id)
					phase_contents.add_child(icon)
					all_phase_icons.append(icon)
			PhaseBarIcon.Mode.ENCOUNTER:
				phase_contents.size_flags_horizontal = Control.SIZE_FILL | Control.SIZE_EXPAND

				for hero_id in _hero_order():
					var icon = PhaseBarIconScene.instance()
					icon.setup(PhaseBarIcon.Mode.ENCOUNTER, hero_id)
					phase_contents.add_child(icon)			
					all_phase_icons.append(icon)
		phase_info.add_child(phase_contents)
		
		
		phases.add_child(phase_info)
	loaded = true

var game_step_matches = {
	CFConst.PHASE_STEP.PLAYER_TURN: PhaseBarIcon.Mode.PLAYER_TURN,
	CFConst.PHASE_STEP.VILLAIN_THREAT: PhaseBarIcon.Mode.THREAT,	
	CFConst.PHASE_STEP.VILLAIN_ACTIVATES: PhaseBarIcon.Mode.VILLAIN_ACTIVATES,
	CFConst.PHASE_STEP.VILLAIN_DEAL_ENCOUNTER: PhaseBarIcon.Mode.ENCOUNTER,		
	CFConst.PHASE_STEP.VILLAIN_REVEAL_ENCOUNTER: PhaseBarIcon.Mode.ENCOUNTER,	
}

var one_hero_per_step = [
	PhaseBarIcon.Mode.VILLAIN_ACTIVATES,
	PhaseBarIcon.Mode.ENCOUNTER	
]
	
func _game_step_about_to_start(_trigger_object, details:Dictionary):
	var current_step = details["step"]
	get_node("%LabelRound").text = tr("LBL_ROUND_N").format({"round": gameData.current_round})
	
	if current_step == CFConst.PHASE_STEP.VILLAIN_PASS_PLAYER_TOKEN:
		for icon in all_phase_icons:
			icon.reset()	
	#also catches what changed without a signal (e.g. a loaded game)
	_reorder_icons()
	for icon in all_phase_icons:
		icon.refresh_identity()
	if game_step_matches.has(current_step):
		var header_index = game_step_matches[current_step]
		for i in all_phase_headers.size():
			var header = all_phase_headers[i]
			if i == header_index:
				header.remove_color_override("font_color")
			else:
				header.add_color_override("font_color", header.get_color("font_color_inactive"))
		for icon in all_phase_icons:
			if icon.mode == header_index:
				if header_index in one_hero_per_step:
					var current_target_hero = gameData.get_villain_current_hero_target()
					if current_target_hero == icon.hero_id:
						set_active_icon(icon)
					else:
						icon.set_inactive()
				else:
					set_active_icon(icon,false)
			else:
				icon.set_inactive()
	refresh_desc_text()
	
#hero ids in the order they play this round: first player first
func _hero_order() -> Array:
	var team_size = gameData.get_team_size()
	var first = gameData.first_player_hero_id()
	if first < 1 or first > team_size:
		first = 1
	var result = []
	for i in team_size:
		result.append(((first - 1 + i) % team_size) + 1)
	return result

#puts the hero icons of each phase in the order of _hero_order
func _reorder_icons():
	var order = _hero_order()
	#moving them in increasing positions: each move leaves the icons already
	#placed before it untouched
	for index in order.size():
		for icon in all_phase_icons:
			if icon.hero_id != order[index]:
				continue
			var parent = icon.get_parent()
			if parent:
				parent.move_child(icon, index)

	#all_phase_icons in the new display order too: phase by phase (in their
	#current order), then left to right within each phase
	var parents = []
	for icon in all_phase_icons:
		var parent = icon.get_parent()
		if parent and !(parent in parents):
			parents.append(parent)
	var reordered = []
	for parent in parents:
		for child in parent.get_children():
			if child in all_phase_icons:
				reordered.append(child)
	#an icon not in the tree keeps its place, at the end
	for icon in all_phase_icons:
		if !(icon in reordered):
			reordered.append(icon)
	all_phase_icons = reordered

func _first_player_changed(_details:Dictionary):					
	_reorder_icons()

#the hero or alter-ego portrait, and the villain activation's attack or thwart
func _identity_changed_form(card, _details = {}):
	if !is_instance_valid(card):
		return
	var hero_id = card.get_owner_hero_id()
	for icon in all_phase_icons:
		if icon.hero_id == hero_id:
			icon.refresh_identity()
	refresh_desc_text()		

func set_active_icon(icon, mark_previous_as_completed = true):
	icon.set_active()
	active_icon = icon

	if mark_previous_as_completed:
		for one_icon in all_phase_icons:
			if one_icon == icon:
				return
			one_icon.set_completed()


func refresh_desc_text():
	if gameData.phaseContainer.current_step < CFConst.PHASE_STEP.PLAYER_TURN:
		get_node("%LabelDesc").text = "LBL_CURRENTLY_SETUP"
	else:
		get_node("%LabelDesc").text = "--"
		
	for icon in all_phase_icons:
		if icon.is_active:
			get_node("%LabelDesc").text = tr("LBL_CURRENTLY").format({"desc": icon.get_desc_text()})
			return

func _encounter_would_reveal(_card, _details):
	if gameData.phaseContainer.current_step != CFConst.PHASE_STEP.VILLAIN_REVEAL_ENCOUNTER:
		return	
	for icon in all_phase_icons:
		if icon.mode != PhaseBarIcon.Mode.ENCOUNTER:
			continue
		var current_target_hero = gameData.get_villain_current_hero_target()
		if current_target_hero == icon.hero_id:
			set_active_icon(icon)
		else:
			icon.set_inactive()
	
	refresh_desc_text()		
				
func _hero_phase_status_changed(details: Dictionary):
	if gameData.phaseContainer.current_step != CFConst.PHASE_STEP.PLAYER_TURN:
		return
		
	var hero_id = details["hero_id"]
	var finished = (details["after"] == HeroPhase.State.FINISHED)
	#finished by the player, not deactivated while another hero handles an
	#interrupt (HeroPhase.is_ready_for_villain)
	var heroes_status = gameData.phaseContainer.heroesStatus
	if finished and hero_id >= 1 and hero_id <= heroes_status.size():
		finished = heroes_status[hero_id - 1].is_ready_for_villain()

	for icon in all_phase_icons:
		if icon.mode != PhaseBarIcon.Mode.PLAYER_TURN:
			continue
		if icon.hero_id != hero_id:
			continue
		if finished:
			icon.set_completed()
		else:
			set_active_icon(icon, false)

	refresh_desc_text()

func _on_TextureButton_pressed():
	is_shown = !is_shown
	cfc.set_setting("phasebar_visible", is_shown)
	$Tween.stop_all()
	var x = self.position.x	
	if is_shown:
		$UpDownButton.rect_rotation = 0
		$Tween.interpolate_property(self,'position',
			self.position, Vector2(x,0), 0.2,
			Tween.TRANS_CUBIC, Tween.EASE_OUT)
		$Tween.start()
	else:
		$UpDownButton.rect_rotation = 180
		$Tween.interpolate_property(self,'position',
			self.position, Vector2(x,-60), 0.2,
			Tween.TRANS_CUBIC, Tween.EASE_OUT)
		$Tween.start()			
	pass # Replace with function body.
