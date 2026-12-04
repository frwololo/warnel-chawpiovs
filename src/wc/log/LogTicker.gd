# warning-ignore-all:RETURN_VALUE_DISCARDED

#The last few game log lines, bottom right of the board, above the
#HeroPhase badges. One row per level 1 line (a nested interrupt or response
#gets its own, indented row) and per milestone. A row's text is refreshed as
#its effects come in; it stays a few seconds, then fades out.
#It never takes the mouse: clicks go through to the board.
#Placed and shown by LogDisplay.gd.
extends VBoxContainer

const LogText = preload("res://src/wc/log/LogText.gd")

const WIDTH := 460.0
const FADE_SECONDS := 1.5
const DEFAULT_LINES := 4
const DEFAULT_SECONDS := 6.0

#seq -> row {panel, label, time_left}
var _rows := {}
var _order := [] #seqs, oldest first
#while true, rows don't age (mouse over the ticker, announce on the right)
var paused := false

func _ready():
	mouse_filter = MOUSE_FILTER_IGNORE
	alignment = BoxContainer.ALIGN_END
	add_constant_override("separation", 4)
	rect_min_size.x = WIDTH
	var game_log = gameData.game_log
	game_log.connect("entry_added", self, "_on_entry_added")
	game_log.connect("entry_updated", self, "_on_entry_updated")
	game_log.connect("log_reset", self, "clear")

func clear():
	for seq in _order:
		_rows[seq]["panel"].queue_free()
	_rows = {}
	_order = []

func max_lines() -> int:
	var value = cfc.get_setting("log_ticker_lines")
	return int(value) if typeof(value) in [TYPE_INT, TYPE_REAL] and value > 0 else DEFAULT_LINES

func line_seconds() -> float:
	var value = cfc.get_setting("log_ticker_seconds")
	return float(value) if typeof(value) in [TYPE_INT, TYPE_REAL] and value > 0 else DEFAULT_SECONDS

func _on_entry_added(entry: Dictionary):
	match entry["level"]:
		0, 1:
			if !(entry["kind"] in gameData.game_log.QUIET_MILESTONES):
				_add_row(entry)
		2:
			var line = gameData.game_log.get_line_of(entry)
			if typeof(line) == TYPE_DICTIONARY:
				_refresh_row(line)

func _on_entry_updated(entry: Dictionary):
	if entry["values"].get("cancelled", false):
		_remove_row(entry["seq"])
		return
	_refresh_row(entry)

func _add_row(entry: Dictionary):
	var panel = PanelContainer.new()
	panel.mouse_filter = MOUSE_FILTER_IGNORE
	var style = StyleBoxFlat.new()
	style.bg_color = Color(0, 0, 0, 0.6)
	if entry["level"] == 0:
		style.bg_color = Color(0.05, 0.1, 0.2, 0.75)
	style.set_corner_radius_all(6)
	style.content_margin_left = 8
	style.content_margin_right = 8
	style.content_margin_top = 3
	style.content_margin_bottom = 3
	#nested lines (interrupts, responses) are shifted right
	var depth = 0
	if entry["level"] == 1 and entry["parent"]:
		depth = 1
		style.bg_color = Color(0, 0, 0, 0.45)
	panel.add_stylebox_override("panel", style)

	var label = RichTextLabel.new()
	label.mouse_filter = MOUSE_FILTER_IGNORE
	label.bbcode_enabled = true
	label.fit_content_height = true
	label.scroll_active = false
	label.rect_min_size.x = WIDTH - 16 - depth * 30
	panel.add_child(label)

	var holder = MarginContainer.new()
	holder.mouse_filter = MOUSE_FILTER_IGNORE
	holder.add_constant_override("margin_left", depth * 30)
	holder.add_child(panel)
	add_child(holder)

	_rows[entry["seq"]] = {"panel": holder, "label": label, "time_left": line_seconds()}
	_order.append(entry["seq"])
	_set_text(entry)
	while _order.size() > max_lines():
		_remove_row(_order[0])

func _refresh_row(entry: Dictionary):
	if !_rows.has(entry["seq"]):
		return
	_set_text(entry)
	#a line that grows stays a bit longer
	var row = _rows[entry["seq"]]
	row["time_left"] = max(row["time_left"], line_seconds() / 2.0)
	row["panel"].modulate.a = 1.0

func _set_text(entry: Dictionary):
	_rows[entry["seq"]]["label"].bbcode_text = LogText.line_text(gameData.game_log, entry, {"icon": true})

func _remove_row(seq: int):
	if !_rows.has(seq):
		return
	_rows[seq]["panel"].queue_free()
	_rows.erase(seq)
	_order.erase(seq)

func _process(delta: float):
	if paused or !visible:
		return
	for seq in _order.duplicate():
		var row = _rows[seq]
		row["time_left"] -= delta
		if row["time_left"] <= 0:
			var alpha = 1.0 + row["time_left"] / FADE_SECONDS
			if alpha <= 0:
				_remove_row(seq)
			else:
				row["panel"].modulate.a = alpha
