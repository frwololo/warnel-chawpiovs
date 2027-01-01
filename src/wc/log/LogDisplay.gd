# warning-ignore-all:RETURN_VALUE_DISCARDED

#The live game log on the board (created by Board.gd):
# - LogTicker: the last lines, right side of the screen. It stays behind
#   the stack announces (StackEventDisplay) and the cards that pop up.
#   Keep this node an early child of the board (see _ready).
# - LogWindow: the whole log. A "LOG" tab on the right edge of the screen
#   (or the L key) slides it in and out, like the PhaseBar's button.
#Both only read gameData.game_log. Settings: "log_ticker" (on/off),
#"log_ticker_lines", "log_ticker_seconds".
extends Node2D

const LogTicker = preload("res://src/wc/log/LogTicker.gd")
const LogWindow = preload("res://src/wc/log/LogWindow.gd")
const THEME_PATH := "res://themes/comic/comic.tres"
const ARROW_TEXTURE := "res://assets/icons/up_metal.png"

#all sizes below are for a 1920x1080 screen, scaled by
#cfc.hardcoded_positions_modifier
const MARGIN := 12.0
const TAB_SIZE := Vector2(30, 134)
#where the bottom of the ticker sits, as a part of the screen height:
#low by default, high when cards (typically the upgrade/support grid) cover
#it there and would not cover it up there
const TICKER_BOTTOM_LOW := 0.66
const TICKER_BOTTOM_HIGH := 0.33
#Once up, it only comes back down when cards cover it up there.
#The ticker's height for those checks: as many lines as it can show, about
#this high each (design pixels). Not its actual height: that changes with
#every line (a long line takes 2 rows), the ticker moved when it grew into
#a card and back when it shrank
const TICKER_LINE_HEIGHT := 36.0
#how often the cards are checked, how many checks in a row must agree
#before the ticker moves (cards moving across it for a moment, being
#animated, don't move it), and how fast it moves (screen heights per second)
const TICKER_CHECK_SECONDS := 0.25
const TICKER_SETTLE_CHECKS := 6
const TICKER_MOVE_SPEED := 1.5
const SLIDE_SECONDS := 0.2
#the tab when hovered: the theme's accent (AccentLabel)
var _hover_color := Color(1, 1, 1)

var ticker
var window
var preview: TextureRect

#the window and its tab, moved together
var _slider: Node2D
var _tab: Panel
var _tab_arrow: TextureRect
var _tab_label: Label
var _tween: Tween
#0: closed (only the tab shows), 1: open. Tweened
var open_amount := 0.0
var is_open := false
#the ticker's bottom (part of the screen height), moving towards
#_ticker_target_bottom
var ticker_bottom := TICKER_BOTTOM_LOW
var _ticker_target_bottom := TICKER_BOTTOM_LOW
var _ticker_check_left := 0.0
#checks in a row that wanted the ticker at the other position
var _ticker_move_votes := 0

func _ready():
	var theme = load(THEME_PATH)
	_hover_color = theme.get_color("font_color_hover", "AccentLabel")

	#the ticker is below the stack announces: a StackEventDisplay can go
	#down to z 0 (when it waits for the OK button). At the same z, what
	#is added to the board later is drawn on top, and the announces are
	#added long after this node
	var ticker_layer = Node2D.new()
	ticker_layer.z_index = 0
	add_child(ticker_layer)
	ticker = LogTicker.new()
	ticker.theme = theme
	ticker_layer.add_child(ticker)

	#the window is above everything but the board's top menu
	var window_layer = Node2D.new()
	window_layer.z_index = CFConst.Z_INDEX_TOP_MENU - 1
	add_child(window_layer)

	_slider = Node2D.new()
	window_layer.add_child(_slider)

	window = LogWindow.new()
	window.theme = theme
	window.visible = false
	_slider.add_child(window)

	_build_tab(theme)
	_slider.add_child(_tab)

	preview = TextureRect.new()
	preview.mouse_filter = Control.MOUSE_FILTER_IGNORE
	preview.expand = true
	preview.visible = false
	window_layer.add_child(preview)
	window.preview = preview

	_tween = Tween.new()
	add_child(_tween)
	_tween.connect("tween_all_completed", self, "_on_slide_done")

func _build_tab(theme):
	_tab = Panel.new()
	_tab.theme = theme
	_tab.rect_size = TAB_SIZE
	_tab.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	_tab.hint_tooltip = tr("Game log (L)")
	var style = StyleBoxFlat.new()
	style.bg_color = Color(0.04, 0.05, 0.08, 0.85)
	style.corner_radius_top_left = 6
	style.corner_radius_bottom_left = 6
	style.border_color = Color(1, 1, 1, 0.15)
	style.set_border_width_all(1)
	_tab.add_stylebox_override("panel", style)
	_tab.connect("mouse_entered", self, "_on_tab_hover", [true])
	_tab.connect("mouse_exited", self, "_on_tab_hover", [false])

	_tab_arrow = TextureRect.new()
	_tab_arrow.texture = load(ARROW_TEXTURE)
	_tab_arrow.expand = true
	_tab_arrow.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_tab_arrow.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_tab_arrow.rect_size = Vector2(18, 18)
	_tab_arrow.rect_pivot_offset = Vector2(9, 9)
	_tab_arrow.rect_position = Vector2((TAB_SIZE.x - 18) / 2, 8)
	_tab.add_child(_tab_arrow)

	#one letter per line: a vertical label
	_tab_label = Label.new()
	var letters = []
	var text = tr("LOG")
	for i in text.length():
		letters.append(text[i])
	_tab_label.text = PoolStringArray(letters).join("\n")
	_tab_label.align = Label.ALIGN_CENTER
	_tab_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_tab_label.rect_position = Vector2(0, 30)
	_tab_label.rect_size = Vector2(TAB_SIZE.x, TAB_SIZE.y - 34)
	_tab.add_child(_tab_label)
	_update_arrow()

func is_enabled() -> bool:
	return !gameData.testSuite

func ticker_enabled() -> bool:
	var value = cfc.get_setting("log_ticker")
	return !(typeof(value) == TYPE_BOOL and !value)

func toggle_window():
	set_open(!is_open)

func set_open(value: bool):
	if value and !is_enabled():
		return
	is_open = value
	if is_open:
		window.visible = true
		window.rebuild()
	_update_arrow()
	_tween.stop_all()
	_tween.interpolate_property(self, "open_amount", open_amount, 1.0 if is_open else 0.0,
			SLIDE_SECONDS, Tween.TRANS_CUBIC, Tween.EASE_OUT)
	_tween.start()

func _on_slide_done():
	#closed: out of the screen, no need to keep it up to date
	if !is_open:
		window.visible = false

func _update_arrow():
	#up_metal points up: left to open, right to close
	_tab_arrow.rect_rotation = 90 if is_open else -90

#a click on the tab, before any other control can take it: the GUI picks
#controls by tree order, not z_index, and this node is an early child of
#the board, so a card under the tab (the window slides over the cards on
#the right) got the clicks and the window could not be closed. _input comes
#before the GUI. The tab is small: whatever it covers can still be clicked
#around it
func _input(event):
	if !(event is InputEventMouseButton) or !event.pressed or event.button_index != BUTTON_LEFT:
		return
	if !_tab.is_visible_in_tree() or !is_enabled():
		return
	#in the tab's coordinates (it is in a scaled node)
	if !Rect2(Vector2.ZERO, _tab.rect_size).has_point(_tab.make_input_local(event).position):
		return
	toggle_window()
	get_tree().set_input_as_handled()

func _on_tab_hover(hovered: bool):
	if hovered:
		_tab_label.add_color_override("font_color", _hover_color)
		_tab_arrow.modulate = _hover_color
	else:
		_tab_label.add_color_override("font_color", Color(1, 1, 1))
		_tab_arrow.modulate = Color(1, 1, 1)

func _unhandled_input(event):
	if !(event is InputEventKey) or !event.pressed or event.echo:
		return
	if event.scancode != KEY_L or event.control or event.shift or event.alt or event.meta:
		return
	if !is_enabled():
		return
	toggle_window()
	get_tree().set_input_as_handled()

func _process(delta):
	var enabled = is_enabled()
	_slider.visible = enabled
	if !enabled:
		ticker.visible = false
		if is_open:
			is_open = false
			open_amount = 0.0
			window.visible = false
			_update_arrow()
		return

	var ui_scale = cfc.hardcoded_positions_modifier
	var screen = get_viewport().size / cfc.screen_scale
	var design_height = screen.y / ui_scale.y

	#window and tab, sliding in from the right edge
	_slider.scale = ui_scale
	_slider.position = Vector2(screen.x - open_amount * LogWindow.SIZE.x * ui_scale.x, 0)
	_tab.rect_position = Vector2(-TAB_SIZE.x, (design_height - TAB_SIZE.y) / 2)
	window.rect_position = Vector2(0, max(MARGIN, (design_height - LogWindow.SIZE.y) / 2))

	#ticker: fixed width, its right side near the tab, growing upwards
	ticker.visible = ticker_enabled() and !is_open
	ticker.rect_scale = ui_scale
	#outside a container, a Control never shrinks back on its own
	ticker.rect_size = Vector2(LogTicker.WIDTH, 0)
	var ticker_x = screen.x - (LogTicker.WIDTH + TAB_SIZE.x + MARGIN) * ui_scale.x
	if ticker.visible:
		_ticker_check_left -= delta
		if _ticker_check_left <= 0:
			_ticker_check_left = TICKER_CHECK_SECONDS
			var wanted = _best_ticker_bottom(ticker_x, screen, ui_scale)
			if wanted == _ticker_target_bottom:
				_ticker_move_votes = 0
			else:
				_ticker_move_votes += 1
				if _ticker_move_votes >= TICKER_SETTLE_CHECKS:
					_ticker_move_votes = 0
					_ticker_target_bottom = wanted
		ticker_bottom = move_toward(ticker_bottom, _ticker_target_bottom, TICKER_MOVE_SPEED * delta)
	ticker.rect_position = Vector2(
			ticker_x,
			screen.y * ticker_bottom - ticker.rect_size.y * ui_scale.y)
	#lines don't age while covered or being read
	ticker.paused = gameData.theAnnouncer.is_right_side_announce_ongoing() or _mouse_over(ticker)

#where the ticker should be, from where it is going:
#- low: up if cards cover it there and none would up there
#- high: stays up until cards cover it up there
func _best_ticker_bottom(ticker_x: float, screen: Vector2, ui_scale: Vector2) -> float:
	var height = ticker.max_lines() * TICKER_LINE_HEIGHT * ui_scale.y
	var size = Vector2(LogTicker.WIDTH * ui_scale.x, height)
	var cards = _visible_board_cards()
	var covered_high = _covered_by_cards(Rect2(Vector2(ticker_x, screen.y * TICKER_BOTTOM_HIGH - height), size), cards)
	if _ticker_target_bottom == TICKER_BOTTOM_HIGH:
		return TICKER_BOTTOM_LOW if covered_high else TICKER_BOTTOM_HIGH
	if covered_high:
		return TICKER_BOTTOM_LOW
	var covered_low = _covered_by_cards(Rect2(Vector2(ticker_x, screen.y * TICKER_BOTTOM_LOW - height), size), cards)
	return TICKER_BOTTOM_HIGH if covered_low else TICKER_BOTTOM_LOW

func _visible_board_cards() -> Array:
	var result = []
	var board = cfc.NMAP.get("board", null)
	if !board:
		return result
	for card in board.get_all_cards():
		if is_instance_valid(card) and card.is_visible_in_tree():
			result.append(card)
	return result

#rect: in the ticker's parent coordinates (the screen)
func _covered_by_cards(rect: Rect2, cards: Array) -> bool:
	var global_rect = ticker.get_parent().get_global_transform().xform(rect)
	for card in cards:
		if global_rect.intersects(StackEventDisplay._card_rect(card)):
			return true
	return false

func _mouse_over(control: Control) -> bool:
	if !control.visible:
		return false
	var xform = control.get_global_transform()
	var rect = Rect2(xform.origin, control.rect_size * xform.get_scale())
	return rect.has_point(control.get_global_mouse_position())
