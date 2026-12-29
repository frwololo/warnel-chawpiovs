class_name WCScriptingBus
extends ScriptingBus

# Emited whenever the card is played manually or via card effect.
# Since a card might be "played" from any source and to many possible targets
# we use a specialized signal to trigger effects which fire after playing cards
# warning-ignore:unused_signal
signal card_played(card,details)

# warning-ignore:unused_signal
signal card_discarded_from_top_of_deck(card,details)

# warning-ignore:unused_signal
signal cards_discarded_from_top_of_deck(card,details)

#a card discarded (CardTemplate.discard). details: "source" (the container
#it came from, "board" when discarded from play), "trigger_identity_id" (the
#player discarding, the subject event_source_hero)
# warning-ignore:unused_signal
signal card_discarded(card,details)

#Age of Apocalypse: a mission attempt was resolved (the MISSION side
#schemes' Forced Response). details: "participants", "attack", "thwart"
# warning-ignore:unused_signal
signal mission_attempt_resolved(card,details)

# warning-ignore:unused_signal
signal card_selected(selection_window, details)
# warning-ignore:unused_signal
signal selection_window_canceled(selection_window, details)
# warning-ignore:unused_signal
signal setup_complete()

# warning-ignore:unused_signal
signal interrupt(card, details)
# warning-ignore:unused_signal
signal card_damaged(card,details)

# warning-ignore:unused_signal
signal card_reloaded(card,details)

#Game Phases
#we have to pass a card to not break the scripting_bus mechanism :(
# warning-ignore:unused_signal
signal step_about_to_start(card, details)
# warning-ignore:unused_signal
signal step_started(card, details)
# warning-ignore:unused_signal
signal step_about_to_end(card, details)
# warning-ignore:unused_signal
signal step_ended(card, details)
# warning-ignore:unused_signal 
signal round_ended()
# warning-ignore:unused_signal
signal phase_ended(card, details)

# warning-ignore:unused_signal
signal stack_idle()

#GUI and game Interface signals
# warning-ignore:unused_signal
signal current_playing_hero_changed(details) #before, after
#a hero badge (HeroPhase) switched between ACTIVE and FINISHED, on every
#client. hero_id, before, after (HeroPhase.State), player_choice (the player
#clicked, as opposed to an interrupt or a new step)
# warning-ignore:unused_signal
signal hero_phase_status_changed(details)

# warning-ignore:unused_signal
signal stack_event_display_finished(details) #before, after
# warning-ignore:unused_signal
signal card_script_added(card, details)
# warning-ignore:unused_signal
signal card_script_removed(card, details)
# warning-ignore:unused_signal
signal would_reveal(encounter, details)
# warning-ignore:unused_signal
signal about_to_reveal(encounter, details)

# warning-ignore:unused_signal
signal all_clients_game_loaded(details) #status Dict for all players

# warning-ignore:unused_signal
signal manapool_modified(details)
# warning-ignore:unused_signal
signal paid_as_resource(card, details)

#enemy attack/scheme related signals
# warning-ignore:unused_signal
signal enemy_would_attack(card,details)
# warning-ignore:unused_signal
signal enemy_would_scheme(card,details)
# warning-ignore:unused_signal
signal enemy_initiates_attack(card,details)
# warning-ignore:unused_signal
signal defender_chosen(card,details)
# warning-ignore:unused_signal
signal undefended_enemy_attack(card,details)

# warning-ignore:unused_signal
signal enemy_initiates_scheme(card,details)
# warning-ignore:unused_signal
signal enemy_attack_happened (card,details)
# warning-ignore:unused_signal
signal enemy_scheme_happened (card,details)

## Boost card related signals
# warning-ignore:unused_signal
signal boost_card_resolved (card,details)
# warning-ignore:unused_signal
signal boost_card_revealed (card,details)

#emitted when an enemy activation is finished, whether it was succesful or not
# warning-ignore:unused_signal
signal enemy_activation_finished(card,details)

# warning-ignore:unused_signal
signal villain_step_one_threat_added(card, details)

# warning-ignore:unused_signal
signal villain_swapped(card,details)

# warning-ignore:unused_signal
signal last_threat_removed(card, details)


# warning-ignore:unused_signal
signal character_dies(card, details)
# warning-ignore:unused_signal
signal stack_event_deleted(event)

# warning-ignore:unused_signal
signal event_played(card,details)
# warning-ignore:unused_signal
signal player_side_scheme_played(card,details)
# warning-ignore:unused_signal
signal ally_played(card,details)
# warning-ignore:unused_signal
signal upgrade_played(card,details)
# warning-ignore:unused_signal
signal support_played(card,details)

# warning-ignore:unused_signal
signal card_defeated(card,details)

#emitted when a stage is completed on a main scheme
# warning-ignore:unused_signal
signal stage_completed(card,details)

# warning-ignore:unused_signal
signal identity_changed_form(card, details)

# warning-ignore:unused_signal
signal card_changed_form(card, details)

# warning-ignore:unused_signal
signal attack_happened(card, details)
# warning-ignore:unused_signal
signal basic_attack_happened(card, details)
# warning-ignore:unused_signal
signal thwart_happened (card,details)
# warning-ignore:unused_signal
signal basic_thwart_happened(card, details)
# warning-ignore:unused_signal
signal defense_happened(card, details)
# warning-ignore:unused_signal
signal basic_defense_happened(card, details)
# warning-ignore:unused_signal
signal recovery_happened(card, details)

# warning-ignore:unused_signal
signal event_prevented(card,details)

# warning-ignore:unused_signal
signal encounter_complete(card,details)

# warning-ignore:unused_signal
signal card_readied(card,details)

# warning-ignore:unused_signal
signal card_exhausted(card,details)

#todo should be dynamic?

# looking for this signal in the code ? Triggered typically by type + "_died"
# warning-ignore:unused_signal
signal minion_died(card,details)
# warning-ignore:unused_signal
signal enemy_died(card,details)
# warning-ignore:unused_signal
signal ally_died(card,details)
# warning-ignore:unused_signal
signal hero_died(card,details)
# warning-ignore:unused_signal
signal alter_ego_died(card,details)
# warning-ignore:unused_signal
signal card_leaves_play (card,details)
# warning-ignore:unused_signal
signal card_left_play (card,details)

# warning-ignore:unused_signal
signal bypass_guard_happened (card,details)
# warning-ignore:unused_signal
signal bypass_crisis_happened (card,details)
# warning-ignore:unused_signal
signal bypass_patrol_happened (card,details)
# warning-ignore:unused_signal
signal villain_unique_card_conflict (card,details)

var registered_signals := {}
var registered_interrupt_signals := {}
enum SignalLevel {
	NONE,
	NORMAL,
	INTERRUPT,
}

func add_card_signal(signal_name):
	if self.has_signal(signal_name):
		return false
	
	var args = [
		{"name": "card", "type": TYPE_OBJECT}, 
		{"name": "trigger_details", "type": TYPE_DICTIONARY }
	]
	add_user_signal(signal_name, args )
	register_signal(signal_name, args)

func register_game_signals():
	for type in cfc.known_types:
		add_card_signal(type + "_moved_to_board")

func register_card_signals(card, signal_names, has_interrupt:= false):
	for signal_name in signal_names:
		register_card_signal(card, signal_name, has_interrupt)

func register_card_signal(card, signal_name, has_interrupt:=false ):
	if !is_instance_valid(card):
		print_debug("invalid card in register_card_signal")
		var _error = 1
		return
	if !signal_name:
		print_debug("missing signal name in register_card_signal")
		var _error = 1
		return		
	
	if has_interrupt:	
		if !registered_interrupt_signals.has(signal_name):
			registered_interrupt_signals[signal_name] = {}
		
		registered_interrupt_signals[signal_name][card] = true	
	else:
		if !registered_signals.has(signal_name):
			registered_signals[signal_name] = {}
		
		registered_signals[signal_name][card] = true		

#true if a card still in the game listens to signal_name. Deleted cards are
#dropped: a stale listener decided, on one client only, that a signal goes
#on the stack (desync)
func _has_valid_listener(registry:Dictionary, signal_name) -> bool:
	var listeners:Dictionary = registry.get(signal_name, {})
	if !listeners:
		return false
	for card in listeners.keys():
		if is_instance_valid(card):
			return true
		listeners.erase(card)
	return false

func unregister_card(card):
	for key in registered_signals:
		registered_signals[key].erase(card)

	for key in registered_interrupt_signals:
		registered_interrupt_signals[key].erase(card)		

func get_signal_registered(signal_name):
	if _has_valid_listener(registered_interrupt_signals, signal_name):
		return SignalLevel.INTERRUPT
		
	if _has_valid_listener(registered_signals, signal_name):
		return SignalLevel.NORMAL
	
	return SignalLevel.NONE
	
func emit_signal_on_stack(signal_name, arg0 = null, arg1 = null):

	#some signals need to have listeners for us to emit them
	#this is to not constantly bloat the stack if/when not needed
	var signal_level = SignalLevel.INTERRUPT
	if signal_name in CFConst.NO_STACK_BY_DEFAULT_SIGNALS:
		signal_level = SignalLevel.NORMAL
		var expected_level = get_signal_registered(signal_name)
		if expected_level == SignalLevel.INTERRUPT:
			signal_level =  SignalLevel.INTERRUPT
	elif signal_name in CFConst.OPTIONAL_SIGNALS:
		signal_level = get_signal_registered(signal_name)
		if signal_level == SignalLevel.NONE:
			#the game log still records it
			gameData.game_log.record_unemitted_event(signal_name, arg0, arg1)
			return null
			
	var stackEvent:SignalStackScript

	if arg1 != null:
		if typeof(arg1) == TYPE_DICTIONARY:
			if !arg1.has("source"):
				if is_instance_valid(arg0) and (arg0 as Card):
					arg1["source"] = arg0.get_controller_hero_card()
		stackEvent = SignalStackScript.new(signal_name, arg0, arg1)
	elif arg0 != null:
		stackEvent = SignalStackScript.new(signal_name, arg0)	
	else:
		stackEvent = SignalStackScript.new(signal_name)

	if signal_level == SignalLevel.INTERRUPT:	
		gameData.theStack.add_script(stackEvent)
	else:
		stackEvent.execute()
	
	return stackEvent
