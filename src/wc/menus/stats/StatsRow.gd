#One item in the list of the stats screen (StatsScreen): its picture, its
#name, its number of games and its victory ratio. A toggle button: the
#screen puts all rows in one ButtonGroup, the pressed one is selected.
#The layout is in StatsRow.tscn.
extends Button

#the deck signature, hero code, villain id or scheme id it shows
var item_id := ""

#stats: StatsManager.get_stats() for this item, {} when it has no games
func setup(id: String, item_name: String, portrait: Texture, stats: Dictionary) -> void:
	item_id = id
	get_node("%Portrait").texture = portrait
	get_node("%Name").text = item_name
	var games = int(stats.get("games", 0))
	get_node("%Games").text = format_games(games)
	get_node("%Ratio").text = format_ratio(stats.get("ratio", 0.0)) if games else "-"

#"1 game", "12 games"
static func format_games(games: int) -> String:
	return TranslationServer.translate("1 game") if games == 1 \
			else TranslationServer.translate("{n} games").format({"n": games})

#0.666 -> "67%"
static func format_ratio(ratio) -> String:
	return str(int(round(float(ratio) * 100))) + "%"
