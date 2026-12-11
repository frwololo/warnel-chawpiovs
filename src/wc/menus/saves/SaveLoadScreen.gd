# warning-ignore-all:RETURN_VALUE_DISCARDED

#The save/load screen, opened from the in-game options menu (OptionsMenu):
#the saves of the saves folder (SaveManager) on the left, newest first; the
#selected one's details (SaveDetails) on the right.
# - LOAD mode: DELETE / LOAD the selected save
# - SAVE mode: DELETE / OVERWRITE the selected save, or NEW SAVE (asks for a
#   name: SaveNameDialog)
#Deleting and overwriting ask first (%Confirm).
#The layout is in SaveLoadScreen.tscn; rows are SaveRow.tscn.
extends Control

#loaded: a save was loaded (the options menu closes), false: back to the menu
signal closed(loaded)

enum MODE { LOAD, SAVE }

const SaveRowScene = preload("res://src/wc/menus/saves/SaveRow.tscn")
const SaveDetailsText = preload("res://src/wc/menus/saves/SaveDetails.gd")

var mode = MODE.LOAD
#hidden while the screenshot of a save is taken (the options menu)
var capture_root: CanvasItem = null
#opened from the main menu (single player, LOAD): no game to replace, the
#save is continued as CONTINUE does
var from_main_menu := false
#only the saves of this many players (0: all)
var only_players := 0
#the saves listed: "" all, KIND_SCENARIO single scenarios (not a campaign's
#game), KIND_CAMPAIGN saves with their campaign (save meta "campaign_state")
var saves_kind := ""
const KIND_SCENARIO := "scenario"
const KIND_CAMPAIGN := "campaign"
#opened from the campaign screen: SAVE writes the campaign alone
#(GameData.write_campaign_save)
var campaign_screen := false

var _saves := []
var _selected := {}
var _row_group := ButtonGroup.new()
#what the confirmation does when accepted: [method, args]
var _pending_confirm := []

func _ready():
	for button_name in ["ActionButton", "DeleteButton", "NewSaveButton", "BackButton", "ConfirmYes", "ConfirmNo"]:
		var button = get_node("%" + button_name)
		button.connect("pressed", self, "_on_" + button_name + "_pressed")
		button.connect("mouse_entered", button, "grab_focus")
	get_node("%NameDialog").connect("confirmed", self, "_on_name_confirmed")
	get_node("%NameDialog").connect("cancelled", self, "_on_name_cancelled")

func open(new_mode) -> void:
	mode = new_mode
	var saving = mode == MODE.SAVE
	get_node("%Title").text = tr("SAVE GAME") if saving else tr("LOAD GAME")
	if saves_kind == KIND_CAMPAIGN:
		get_node("%Title").text = tr("SAVE CAMPAIGN") if saving else tr("LOAD CAMPAIGN")
	get_node("%Subtitle").text = tr("Save your progress, as a new save or over an existing one.") if saving \
			else tr("Load a save to continue where you left off.")
	get_node("%ActionButton").text = tr("OVERWRITE") if saving else tr("LOAD")
	get_node("%NewSaveButton").visible = saving
	get_node("%NameDialog").visible = false
	get_node("%Confirm").visible = false
	visible = true
	refresh()

#rebuilds the list; selects the save select_base, or the newest one
func refresh(select_base := "") -> void:
	_saves = filter_saves(gameData.saves.list_saves(), only_players, saves_kind)
	var rows = get_node("%Rows")
	for child in rows.get_children():
		rows.remove_child(child)
		child.queue_free()
	var to_select = null
	for meta in _saves:
		var row = SaveRowScene.instance()
		rows.add_child(row)
		row.setup(meta)
		row.group = _row_group
		#selected by a click, or by moving the keyboard / gamepad focus;
		#hovering does nothing (it used to select, too easily)
		row.connect("pressed", self, "_select", [meta])
		row.connect("focus_entered", self, "_on_row_focused", [row])
		row.connect("activated", self, "_on_row_activated", [row])
		if !to_select or meta["base"] == select_base:
			to_select = row
	get_node("%EmptyLabel").visible = _saves.empty()
	if to_select:
		to_select.pressed = true
		_select(to_select.save_meta)
		to_select.call_deferred("grab_focus")
	else:
		_select({})
		_default_focus()

#the saves shown: of players players (0: all), of the kind (saves_kind)
static func filter_saves(saves: Array, players := 0, kind := "") -> Array:
	var result = []
	for meta in saves:
		if players and int(meta.get("players", 1)) != players:
			continue
		#a campaign's game: not a single scenario
		if kind == KIND_SCENARIO and str(meta.get("campaign", "")):
			continue
		if kind == KIND_CAMPAIGN and !meta.get("campaign_state", false):
			continue
		result.append(meta)
	return result

func _on_row_focused(row) -> void:
	#the keyboard / gamepad selects as it moves
	if !row.pressed:
		row.pressed = true
		_select(row.save_meta)

#double click: as LOAD / OVERWRITE on that save
func _on_row_activated(row) -> void:
	if !row.pressed:
		row.pressed = true
	_select(row.save_meta)
	if !get_node("%ActionButton").disabled:
		_on_ActionButton_pressed()

func _select(meta: Dictionary) -> void:
	_selected = meta
	var details = get_node("%Details")
	if meta:
		details.show_save(meta, gameData.saves.thumbnail_path(meta["base"]))
	else:
		details.clear()
	var reason = ""
	if meta and mode == MODE.LOAD:
		reason = _cannot_load_reason(meta)
	_show_reason(reason)
	get_node("%ActionButton").disabled = !meta or reason != ""
	get_node("%DeleteButton").disabled = !meta

#a line under the details (why LOAD is off, an error), hidden when empty
func _show_reason(text: String) -> void:
	get_node("%Reason").text = text
	get_node("%Reason").visible = text != ""

#why the selected save cannot be loaded in this game, "" if it can.
#Single player loads any save (a new board for its heroes); multiplayer
#replaces everyone's game: the host only, same players and heroes
func _cannot_load_reason(meta: Dictionary) -> String:
	#the main menu loads for a single player (it plays every hero)
	if from_main_menu or !gameData.is_multiplayer_game:
		return ""
	if meta.get("campaign_state", false):
		return tr("A campaign save loads from the main menu (Single player)")
	if !cfc.is_game_master():
		return tr("Only the host can load a game")
	var players = int(meta.get("players", 1))
	if players != gameData.get_players_count():
		return tr("This save is for {save}, this game has {game}").format({
			"save": SaveDetailsText.players_text(players),
			"game": SaveDetailsText.players_text(gameData.get_players_count())})
	var heroes = meta.get("heroes", [])
	if typeof(heroes) == TYPE_ARRAY and heroes.size() != gameData.get_team_size():
		return tr("This save has {n} heroes").format({"n": heroes.size()})
	return ""

#
# Buttons
#

func _on_ActionButton_pressed() -> void:
	if !_selected:
		return
	if mode == MODE.LOAD:
		_load_selected()
	else:
		_ask(tr("Overwrite \"{name}\"?").format({"name": _selected.get("name", "")}),
				"_write_save", ["", _selected["base"]])

func _on_DeleteButton_pressed() -> void:
	if !_selected:
		return
	_ask(tr("Delete \"{name}\"?").format({"name": _selected.get("name", "")}),
			"_delete_selected", [])

func _on_NewSaveButton_pressed() -> void:
	get_node("%NameDialog").open(_default_save_name())

func _on_BackButton_pressed() -> void:
	_close(false)

func _on_name_confirmed(display_name: String) -> void:
	_write_save(display_name, "")

func _on_name_cancelled() -> void:
	get_node("%NewSaveButton").grab_focus()

#"Rhino - round 3"
func _default_save_name() -> String:
	if campaign_screen and gameData.campaign:
		return gameData.campaign.get_name()
	var villain = gameData.get_villain()
	var villain_name = villain.canonical_name if villain and is_instance_valid(villain) else tr("Game")
	return tr("{villain} - round {round}").format({"villain": villain_name, "round": gameData.current_round})

#
# Actions
#

func _load_selected() -> void:
	var save = gameData.saves.read_save(_selected["base"])
	if !save:
		_show_reason(tr("This save cannot be read"))
		return
	visible = false
	emit_signal("closed", true)
	#with its campaign: the campaign comes back too
	if save.has("campaign"):
		if !from_main_menu:
			cfc.quit_game()
		if !gameData.load_campaign_save(save):
			visible = true
			_show_reason(tr("This save cannot be loaded"))
		return
	if from_main_menu:
		gameData.init_1player()
		if !gameData.continue_game(save, false):
			visible = true
			_show_reason(tr("This save cannot be loaded"))
		return
	gameData.load_save(save)

func _delete_selected() -> void:
	gameData.saves.delete_save(_selected["base"])
	refresh()

#a new save (base ""), or over the save base (name "": keeps its name).
#The screenshot is of the board: the menus are hidden for a few frames
func _write_save(display_name: String, base: String) -> void:
	var board = cfc.NMAP.get("board")
	var board_was_visible = board.visible if board and is_instance_valid(board) else true
	if capture_root:
		capture_root.visible = false
	if board and is_instance_valid(board):
		board.visible = true
	yield(get_tree(), "idle_frame")
	yield(get_tree(), "idle_frame")
	var new_base = gameData.write_campaign_save(display_name, base) if campaign_screen else gameData.write_save(display_name, base)
	if board and is_instance_valid(board):
		board.visible = board_was_visible
	if capture_root:
		capture_root.visible = true
	if !new_base:
		_show_reason(tr("The game could not be saved"))
		return
	refresh(new_base)

#
# Confirmation
#

func _ask(question: String, method: String, args: Array) -> void:
	_pending_confirm = [method, args]
	get_node("%ConfirmText").text = question
	get_node("%Confirm").visible = true
	get_node("%ConfirmNo").grab_focus()

func _on_ConfirmYes_pressed() -> void:
	get_node("%Confirm").visible = false
	var pending = _pending_confirm
	_pending_confirm = []
	if pending:
		callv(pending[0], pending[1])

func _on_ConfirmNo_pressed() -> void:
	get_node("%Confirm").visible = false
	_pending_confirm = []
	_default_focus()

#
# Closing
#

func _close(loaded: bool) -> void:
	visible = false
	emit_signal("closed", loaded)

func _default_focus() -> void:
	if _selected:
		for row in get_node("%Rows").get_children():
			if row.pressed:
				row.grab_focus()
				return
	cfc.default_button_focus(get_node("%Buttons"))

func _input(event):
	if !is_visible_in_tree() or get_node("%NameDialog").visible:
		return
	if gamepadHandler.is_ui_cancel_pressed(event):
		get_tree().set_input_as_handled()
		if get_node("%Confirm").visible:
			_on_ConfirmNo_pressed()
		else:
			_close(false)
