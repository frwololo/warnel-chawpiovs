# warning-ignore-all:RETURN_VALUE_DISCARDED

#The heroes to choose from: a title and a grid of hero tiles (HeroSelect.tscn),
#the unlocked heroes that have scripts, in alphabetical order, added one by
#one (an animation, unless the "animate_menu" setting is off).
#Used by the team selection (TeamSelection) and the Drafter (the hero to draft
#for). It doesn't know what a choice does: its owner connects the signals.
# - hero_requested(hero_id): a tile clicked while available
# - hero_release_requested(hero_id): a tile clicked while taken (disabled)
# - hero_focused / hero_unfocused(hero_id): hovered or focused (a preview)
# - heroes_loaded(): every tile is there
#The layout is in HeroSelection.tscn.
extends VBoxContainer

signal hero_requested(hero_id)
signal hero_release_requested(hero_id)
signal hero_focused(hero_id)
signal hero_unfocused(hero_id)
signal heroes_loaded()

var HeroSelectScene = preload("res://src/wc/lobby/HeroSelect.tscn")

onready var title_label: Label = $HeroesTitle
onready var heroes_grid: GridContainer = $Heroes

#the size of the whole component (title and grid), set before load_heroes
var grid_size := Vector2(720, 920)
#the tiles are added by _process (false: the owner calls step())
var auto_load := true
#the first tile added takes the focus
var grab_first_focus := true
#no hero could be shown (none unlocked with scripts)
var no_hero_loaded := true

#heroes still to add: [hero ids], with the count for the animation
var _pending := []
var _total := 0
var _added := 0
var _loading := false

#for the tiles (HeroSelect finds the component through it)
func is_hero_selection() -> bool:
	return true

func set_title(text: String) -> void:
	title_label.text = text

func get_hero_tiles() -> Array:
	return heroes_grid.get_children()

func is_loading() -> bool:
	return _loading

#the heroes that can be chosen, in alphabetical order (hero - alter-ego
#names): unlocked (adventure mode), with scripts on either side
static func list_heroes() -> Array:
	var names_to_id = {}
	for hero_id in cfc.get_unlocked_heroes():
		var hero_card_data = cfc.get_card_by_id(hero_id)
		var alter_ego_id = hero_card_data.get("back_card_code", "undef")
		if !cfc.unmodified_set_scripts.get(hero_id, {}) and\
			 !cfc.unmodified_set_scripts.get(alter_ego_id, {}):
			continue
		var hero_name = WCUtils.get_translated_property(hero_id, "shortname")
		var alter_ego_name = WCUtils.get_translated_property(alter_ego_id, "shortname")
		names_to_id[hero_name + " - " + alter_ego_name] = hero_id
	var ordered_names = names_to_id.keys()
	ordered_names.sort()
	var result = []
	for hero_name in ordered_names:
		result.append(names_to_id[hero_name])
	return result

#starts adding the tiles: the size and columns first (grid_size)
func load_heroes() -> void:
	for child in heroes_grid.get_children():
		heroes_grid.remove_child(child)
		child.queue_free()
	rect_min_size = grid_size
	_pending = list_heroes()
	_total = _pending.size()
	_added = 0
	no_hero_loaded = true
	var grid_columns = calc_columns(grid_size, Vector2(0, CFConst.TEAM_SELECTION_GUI["HEROES_LARGE_GRID_NAME_HEIGHT"]), _total)
	heroes_grid.columns = max(grid_columns, 3)
	_loading = true
	if auto_load and !cfc.get_setting("animate_menu"):
		while _loading:
			step()

func _process(_delta):
	if auto_load and _loading:
		step()

#adds the next tile; false once they are all there
func step() -> bool:
	if !_loading:
		return false
	if !_pending:
		_loading = false
		emit_signal("heroes_loaded")
		return false
	var hero_id = _pending.pop_front()
	var new_hero = HeroSelectScene.instance()
	new_hero.load_hero(hero_id)
	var columns = heroes_grid.columns
	# warning-ignore:integer_division
	new_hero.start_migration_to(Vector2(_added % columns, _added / columns), _added, _total)
	heroes_grid.add_child(new_hero)
	no_hero_loaded = false
	if grab_first_focus and _added == 0:
		new_hero.grab_focus()
	_added += 1
	if !_pending:
		_loading = false
		emit_signal("heroes_loaded")
		return false
	return true

#the height left for the grid itself: grid_size is the whole component, the
#title above the grid and the separation are taken out
func get_heroes_grid_height() -> float:
	var title_height = max(title_label.get_combined_minimum_size().y, title_label.rect_size.y) if title_label.visible else 0
	var separation = get_constant("separation") if title_label.visible else 0
	return grid_size.y - title_height - separation

func get_heroes_grid_width() -> float:
	return grid_size.x

#the column count that gives the largest square items, fewest columns on a
#tie (all counts are tried: the size isn't monotonic)
static func calc_columns(container_size, containee_offset, total_items):
	var t = total_items
	if t <= 0:
		return 1
	var max_size = -INF
	var best_cols = 1
	for cols in range(1, t + 1):
		var rows = int(ceil(float(t) / float(cols)))
		var h = container_size.y / rows - containee_offset.y
		var w = container_size.x / cols - containee_offset.x
		var size = min(h, w)
		if size > max_size:
			max_size = size
			best_cols = cols
	return best_cols

#
# Called by the tiles (HeroSelect)
#

func request_hero_slot(hero_id):
	emit_signal("hero_requested", hero_id)

func request_release_hero_slot(hero_id):
	emit_signal("hero_release_requested", hero_id)

func show_preview(hero_id):
	emit_signal("hero_focused", hero_id)

func hide_preview(hero_id):
	emit_signal("hero_unfocused", hero_id)
