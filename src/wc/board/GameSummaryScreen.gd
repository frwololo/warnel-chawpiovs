# warning-ignore-all:RETURN_VALUE_DISCARDED

#The end of game summary (GameSummary.build): the result and its cause, the
#villain, scheme, rounds and duration, one column per hero (portrait, name,
#counters), the timeline chart (SummaryTimeline) and the biggest hit.
#Opened from the game over screen ("Show stats"): it covers most of the
#screen, slightly transparent so the board shows through; "Back" closes it.
extends Control

signal closed()

const LogText = preload("res://src/wc/log/LogText.gd")
const SummaryTimeline = preload("res://src/wc/board/SummaryTimeline.gd")
const THEME_PATH := "res://themes/darktheme/darktheme.theme"
const TITLE_FONT := "res://fonts/Bangers-Regular.ttf"

const VICTORY_COLOR := Color("#ffd479")
const DEFEAT_COLOR := Color("#e07070")
const SUBTLE_COLOR := Color(1, 1, 1, 0.65)
#the counters shown for each hero: summary key, label
const HERO_COUNTERS := [
	["damage_dealt", "Damage dealt"],
	["threat_removed", "Threat removed"],
	["minions_defeated", "Minions defeated"],
	["damage_taken", "Damage taken"],
]

var _result := ""
var _summary := {}

var _dim: ColorRect
var _panel: PanelContainer
var _back_button: Button

#summary: GameSummary.build(); result: "victory" or "defeat"
func setup(summary: Dictionary, result := ""):
	_summary = summary
	_result = result if result else summary.get("result", "")

func _ready():
	theme = load(THEME_PATH)
	set_as_toplevel(true)
	_build()
	resize()
	#the button's size is known once it has been laid out
	call_deferred("resize")
	get_viewport().connect("size_changed", self, "resize")
	cfc.buttons_grab_focus_on_mouse_entered(self)
	_back_button.grab_focus()

func resize():
	var screen = get_viewport().size / cfc.screen_scale
	rect_position = Vector2.ZERO
	rect_size = screen
	_dim.rect_size = screen
	var margin = screen * 0.04
	_panel.rect_position = margin
	_panel.rect_size = screen - margin * 2

func _on_back_pressed():
	emit_signal("closed")
	queue_free()

#
# Layout
#

func _build():
	#the board stays visible behind, slightly dimmed; clicks don't reach it
	_dim = ColorRect.new()
	_dim.color = Color(0, 0, 0, 0.35)
	add_child(_dim)

	_panel = PanelContainer.new()
	var style = StyleBoxFlat.new()
	style.bg_color = Color(0.05, 0.06, 0.09, 0.88)
	style.border_color = Color(1, 1, 1, 0.12)
	style.set_border_width_all(1)
	style.set_corner_radius_all(10)
	for side in ["left", "right", "top", "bottom"]:
		style.set("content_margin_" + side, 24)
	_panel.add_stylebox_override("panel", style)
	add_child(_panel)

	var page = VBoxContainer.new()
	page.add_constant_override("separation", 14)
	_panel.add_child(page)

	page.add_child(_build_title())
	var subtitle = _label(_subtitle_text(), SUBTLE_COLOR)
	subtitle.align = Label.ALIGN_CENTER
	page.add_child(subtitle)
	page.add_child(HSeparator.new())

	var middle = HBoxContainer.new()
	middle.size_flags_vertical = SIZE_EXPAND_FILL
	middle.add_constant_override("separation", 32)
	page.add_child(middle)
	middle.add_child(_build_heroes())
	var timeline = SummaryTimeline.new()
	timeline.size_flags_horizontal = SIZE_EXPAND_FILL
	timeline.size_flags_vertical = SIZE_EXPAND_FILL
	timeline.rect_min_size = Vector2(400, 220)
	timeline.set_points(_summary.get("timeline", []),
			_summary.get("highlights", {}).get("biggest_hit", {}))
	middle.add_child(timeline)

	var highlights = _highlights_text()
	if highlights:
		var label = _label(highlights, SUBTLE_COLOR)
		label.align = Label.ALIGN_CENTER
		page.add_child(label)
	page.add_child(HSeparator.new())

	var bottom = HBoxContainer.new()
	bottom.alignment = BoxContainer.ALIGN_END
	_back_button = Button.new()
	_back_button.text = tr("BACK")
	_back_button.rect_min_size = Vector2(220, 56)
	_back_button.connect("pressed", self, "_on_back_pressed")
	bottom.add_child(_back_button)
	page.add_child(bottom)

func _build_title() -> Label:
	var title = Label.new()
	title.text = _title_text()
	title.align = Label.ALIGN_CENTER
	title.add_font_override("font", title_font(64))
	title.add_color_override("font_color", title_color(_result))
	return title

#one column per hero: portrait, name, counters
func _build_heroes() -> Control:
	var heroes: Array = _summary.get("heroes", [])
	var grid = GridContainer.new()
	grid.columns = heroes.size() + 1
	grid.add_constant_override("hseparation", 28)
	grid.add_constant_override("vseparation", 8)
	grid.size_flags_vertical = SIZE_SHRINK_CENTER

	grid.add_child(Control.new())
	for hero in heroes:
		var portrait = TextureRect.new()
		portrait.expand = true
		portrait.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		portrait.rect_min_size = Vector2(96, 96)
		portrait.size_flags_horizontal = SIZE_SHRINK_CENTER
		if hero.get("hero_code", ""):
			portrait.texture = cfc.get_hero_portrait(hero["hero_code"])
		grid.add_child(portrait)

	grid.add_child(Control.new())
	for hero in heroes:
		var hero_label = _label(hero.get("name", ""), LogText.hero_color(int(hero.get("hero_id", 1))))
		hero_label.align = Label.ALIGN_CENTER
		grid.add_child(hero_label)

	var number_font: DynamicFont = cfc.get_font(TITLE_FONT, 32).duplicate()
	number_font.size = 32
	for counter in HERO_COUNTERS:
		var label = _label(tr(counter[1]), SUBTLE_COLOR)
		label.valign = Label.VALIGN_CENTER
		grid.add_child(label)
		for hero in heroes:
			var value = _label(str(hero.get(counter[0], 0)))
			value.align = Label.ALIGN_CENTER
			value.add_font_override("font", number_font)
			grid.add_child(value)
	return grid

func _label(text: String, color = null) -> Label:
	var label = Label.new()
	label.text = text
	if color != null:
		label.add_color_override("font_color", color)
	return label

#
# Texts
#

#"Victory!", "Defeat: the main scheme was completed"...
func _title_text() -> String:
	return title_text(_summary, _result)

#also the game over screen's title (GameOver)
static func title_text(summary: Dictionary, result: String) -> String:
	var cause = summary.get("cause", "")
	var card = summary.get("cause_card", "")
	var reason = ""
	match cause:
		"villain_defeated", "":
			reason = ""
		"heroes_defeated":
			reason = _t("{name} was defeated").format({"name": card}) if card else _t("a hero was defeated")
		"scheme_completed":
			reason = _t("the main scheme was completed")
		"card_effect":
			reason = card if card else _t("a card effect")
		_:
			reason = cause
	if result == "victory":
		return _t("Victory: {reason}").format({"reason": reason}) if reason else _t("Victory!")
	if result == "defeat":
		return _t("Defeat: {reason}").format({"reason": reason}) if reason else _t("Defeat")
	return _t("Game Over")

#the title's colour, for a result
static func title_color(result: String) -> Color:
	return VICTORY_COLOR if result == "victory" else DEFEAT_COLOR

#the title's font, at a size
static func title_font(size: int) -> DynamicFont:
	var font: DynamicFont = cfc.get_font(TITLE_FONT, size).duplicate()
	font.size = size
	return font

#tr() is not available in static functions
static func _t(text: String) -> String:
	return TranslationServer.translate(text)

#"Rhino · The Break-In! · 6 rounds · 32 min"
func _subtitle_text() -> String:
	var parts = []
	var timeline: Array = _summary.get("timeline", [])
	if timeline:
		var first = timeline[0]
		if first.get("villain_name", ""):
			parts.append(first["villain_name"])
		if first.get("scheme_name", ""):
			parts.append(first["scheme_name"])
	var rounds = int(_summary.get("rounds", 0))
	if rounds:
		parts.append(tr("{rounds} rounds").format({"rounds": rounds}) if rounds > 1 else tr("1 round"))
	var minutes = int(_summary.get("duration_msec", 0) / 60000)
	if minutes:
		parts.append(tr("{minutes} min").format({"minutes": minutes}))
	return PoolStringArray(parts).join("  ·  ")

func _highlights_text() -> String:
	var hit: Dictionary = _summary.get("highlights", {}).get("biggest_hit", {})
	if !hit:
		return ""
	var hero_name = ""
	for hero in _summary.get("heroes", []):
		if hero.get("hero_id", 0) == hit.get("hero_id", -1):
			hero_name = hero.get("name", "")
	return tr("Biggest hit: {amount} damage to {target} by {card} ({hero}, round {round})").format({
		"amount": hit.get("amount", 0),
		"target": hit.get("target", ""),
		"card": hit.get("card", ""),
		"hero": hero_name,
		"round": hit.get("round", 0),
	})
