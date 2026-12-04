# warning-ignore-all:RETURN_VALUE_DISCARDED

#The whole game log: round headers, one line per action, interrupts and
#responses indented under their line. Hovering a card name shows the card.
#It doesn't pause the game.
#Slid in and out from the right edge by LogDisplay.gd.
extends PanelContainer

const LogText = preload("res://src/wc/log/LogText.gd")

const SIZE := Vector2(660, 760)
const REBUILD_DELAY := 0.3

#a TextureRect, given by LogDisplay (outside this scaled window)
var preview: TextureRect = null

var _label: RichTextLabel
var _live_checkbox: CheckBox
var _dirty := false
var _rebuild_in := 0.0

#the card name under the mouse. The RichTextLabel's meta_hover_ended is
#not reliable (it comes while the mouse is still on the name, and misses
#some exits), so it is not used: the preview shows while the mouse stays
#within a name's width and a line's height of where the hover started,
#and inside the log
var _hover_meta := ""
var _hover_origin := Vector2.ZERO
var _hover_reach := Vector2.ZERO
#seconds the mouse has been on the name: like elsewhere, the preview only
#shows after WAIT_BEFORE_PREVIEW
var _hover_time := 0.0
var WAIT_BEFORE_PREVIEW = 0.0 
func _ready():
	rect_min_size = SIZE
	rect_size = SIZE
	var style = StyleBoxFlat.new()
	style.bg_color = Color(0.04, 0.05, 0.08, 0.9)
	style.corner_radius_top_left = 8
	style.corner_radius_bottom_left = 8
	style.border_color = Color(1, 1, 1, 0.15)
	style.set_border_width_all(1)
	for side in ["left", "right", "top", "bottom"]:
		style.set("content_margin_" + side, 12)
	add_stylebox_override("panel", style)

	var vbox = VBoxContainer.new()
	add_child(vbox)

	var header = HBoxContainer.new()
	vbox.add_child(header)

	var title = Label.new()
	title.text = tr("Game log")
	title.size_flags_horizontal = SIZE_EXPAND_FILL
	header.add_child(title)

	#the "log_ticker" setting
	_live_checkbox = CheckBox.new()
	_live_checkbox.text = tr("Show live logs")
	_live_checkbox.focus_mode = FOCUS_NONE
	_live_checkbox.connect("toggled", self, "_on_live_toggled")
	header.add_child(_live_checkbox)
	_sync_live_checkbox()

	_label = RichTextLabel.new()
	_label.bbcode_enabled = true
	_label.scroll_following = true
	_label.selection_enabled = false
	_label.size_flags_vertical = SIZE_EXPAND_FILL
	_label.connect("meta_hover_started", self, "_on_meta_hover_started")
	_label.connect("mouse_exited", self, "_on_mouse_exited_log")
	vbox.add_child(_label)

	var game_log = gameData.game_log
	game_log.connect("entry_added", self, "_on_log_changed")
	game_log.connect("entry_updated", self, "_on_log_changed")
	game_log.connect("log_reset", self, "_on_log_changed", [null])
	rebuild()

func _on_log_changed(_entry):
	_dirty = true

func _process(delta: float):
	_update_preview(delta)
	if !_dirty or !is_visible_in_tree():
		return
	_rebuild_in -= delta
	if _rebuild_in <= 0:
		rebuild()

#the setting can also change in the options menu
func _sync_live_checkbox():
	var value = cfc.get_setting("log_ticker")
	_live_checkbox.set_pressed_no_signal(!(typeof(value) == TYPE_BOOL and !value))

func _on_live_toggled(pressed: bool):
	cfc.set_setting("log_ticker", pressed)

func rebuild():
	_sync_live_checkbox()
	_dirty = false
	_rebuild_in = REBUILD_DELAY
	var scrollbar = _label.get_v_scroll()
	var at_bottom = scrollbar.value >= scrollbar.max_value - scrollbar.page - 4
	var previous_value = scrollbar.value

	var lines = []
	var last_header = ""
	var game_log = gameData.game_log
	for entry in game_log.entries:
		var level = entry["level"]
		if level > 1:
			continue
		#nested lines are written under their parent
		if level == 1 and entry["parent"]:
			continue
		if entry["kind"] in game_log.QUIET_MILESTONES:
			continue
		if entry["values"].get("cancelled", false):
			continue
		var header = _section_header(entry)
		if header != last_header:
			lines.append("\n[color=#9fd3ff]" + header + "[/color]")
			last_header = header
		_append_line(lines, entry, 0)

	_label.scroll_following = at_bottom
	_label.bbcode_text = PoolStringArray(lines).join("\n")
	if !at_bottom:
		call_deferred("_restore_scroll", previous_value)

func _restore_scroll(value):
	_label.get_v_scroll().value = value

func _append_line(lines: Array, entry: Dictionary, depth: int):
	var game_log = gameData.game_log
	lines.append(_indent(LogText.line_text(game_log, entry, {"links": true, "icon": true}), depth))
	for child in game_log.get_children_of(entry["seq"]):
		if child["level"] == 1 and !child["values"].get("cancelled", false):
			_append_line(lines, child, depth + 1)

func _indent(text: String, depth: int) -> String:
	for _i in depth:
		text = "[indent]" + text + "[/indent]"
	return text

func _section_header(entry: Dictionary) -> String:
	var step: String = entry.get("step", "")
	var round_text = tr("Round {round}").format({"round": entry.get("round", "")})
	if step.begins_with("PLAYER"):
		return round_text + ": " + tr("player phase")
	if step.begins_with("VILLAIN"):
		return round_text + ": " + tr("villain phase")
	return round_text

#
# Card preview
#

func _on_meta_hover_started(meta):
	var text = str(meta)
	if !text.begins_with("card:"):
		_hover_meta = ""
		return
	#"card:<id>|<name>"
	var parts = text.substr(5).split("|", true, 1)
	var card_id = parts[0]
	var name = parts[1] if parts.size() > 1 else card_id
	if !cfc.get_card_by_id(card_id) or cfc.get_setting("disable_card_images"):
		_hover_meta = ""
		return
	_hover_meta = card_id
	_hover_time = 0.0
	_hover_origin = _label.get_local_mouse_position()
	#the start point is somewhere on the name: the name is within its
	#width left or right, and a line up or down
	var font = _label.get_font("normal_font")
	_hover_reach = Vector2(font.get_string_size(name).x,
			max(font.get_height(), LogText.ICON_SIZE))
	_load_preview(card_id)
	WCUtils.large_card_preview_offset(preview, self)

#WCUtils.show_preview without its delayed "visible = true": that one would
#show the preview again after the mouse left the name. Visibility is
#_update_preview's job
func _load_preview(card_id: String):
	var image = WCUtils.load_img(cfc.get_img_filename(card_id))
	if !image:
		preview.texture = null
		return
	var texture = ImageTexture.new()
	texture.create_from_image(image)
	preview.texture = texture
	preview.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	preview.self_modulate = Color(1, 1, 1)
	preview.rect_rotation = 90 if cfc.get_card_by_id(card_id).get("_horizontal", false) else 0
	preview.rect_size = WCUtils.PREVIEW_CARD_SIZE

func _on_mouse_exited_log():
	_hover_meta = ""

func _update_preview(delta: float):
	if !is_instance_valid(preview):
		return
	var show = _hover_meta != "" and is_visible_in_tree()
	if show:
		var mouse = _label.get_local_mouse_position()
		show = Rect2(Vector2.ZERO, _label.rect_size).has_point(mouse) \
				and abs(mouse.x - _hover_origin.x) <= _hover_reach.x \
				and abs(mouse.y - _hover_origin.y) <= _hover_reach.y
		if !show:
			#off the name: a new hover is needed
			_hover_meta = ""
	if show:
		_hover_time += delta
		show = _hover_time >= WAIT_BEFORE_PREVIEW and preview.texture != null
	preview.visible = show
