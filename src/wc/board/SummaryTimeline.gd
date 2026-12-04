# warning-ignore-all:RETURN_VALUE_DISCARDED

#The timeline of the end of game summary (GameOver): the villain's health
#and the main scheme's threat, two points per round (GameSummary timeline:
#start of the player phase, start of the villain phase), each as a part of
#its maximum. Villain phases are shaded. Dashed lines mark where the villain changed
#(next stage, next villain; its name at the top) and where the main scheme
#changed (next stage; its name at the bottom, in the threat's colour).
#When the biggest hit of the game was on the villain, a burst with its
#amount marks it on the villain's health line, where it happened.
extends Control

const VILLAIN_COLOR := Color("#e05a5a")
const THREAT_COLOR := Color("#f0b030")
const VILLAIN_PHASE_COLOR := Color(1, 1, 1, 0.06)
const GRID_COLOR := Color(1, 1, 1, 0.12)
const TEXT_COLOR := Color(1, 1, 1, 0.7)
const MARGIN_LEFT := 44.0
const MARGIN_RIGHT := 16.0
const MARGIN_TOP := 34.0
const MARGIN_BOTTOM := 30.0
const HIT_ICON := preload("res://assets/icons/attack.png")
const HIT_ICON_SIZE := Vector2(42, 28)

var points := []
#GameSummary's biggest_hit
var biggest_hit := {}

func set_points(value: Array, hit := {}):
	points = value
	biggest_hit = hit
	update()

func _draw():
	var font = get_font("font")
	var area = Rect2(MARGIN_LEFT, MARGIN_TOP,
			rect_size.x - MARGIN_LEFT - MARGIN_RIGHT, rect_size.y - MARGIN_TOP - MARGIN_BOTTOM)
	if area.size.x <= 0 or area.size.y <= 0:
		return

	#grid: 0, 25, 50, 75, 100%
	for i in 5:
		var y = area.end.y - area.size.y * i / 4.0
		draw_line(Vector2(area.position.x, y), Vector2(area.end.x, y), GRID_COLOR)
		draw_string(font, Vector2(4, y + font.get_ascent() / 2), str(i * 25) + "%", TEXT_COLOR)

	#legend
	var legend_x = area.position.x
	for item in [[VILLAIN_COLOR, tr("Villain health")], [THREAT_COLOR, tr("Main scheme threat")],
			[Color(1, 1, 1, 0.18), tr("Villain phase")]]:
		draw_rect(Rect2(legend_x, 8, 14, 14), item[0])
		draw_string(font, Vector2(legend_x + 20, 8 + font.get_ascent() - 2), item[1], TEXT_COLOR)
		legend_x += 40 + font.get_string_size(item[1]).x

	if points.empty():
		return

	var max_health = 1.0
	var max_threshold = 1.0
	for point in points:
		max_health = max(max_health, point.get("villain_max_health", 0))
		max_threshold = max(max_threshold, max(point.get("threshold", 0), point.get("threat", 0)))

	var health_line = PoolVector2Array()
	var threat_line = PoolVector2Array()
	var step = area.size.x / max(1, points.size() - 1)
	#villain phases: from their point to the next one
	for i in points.size():
		if points[i].get("phase", "") != "villain":
			continue
		var from_x = area.position.x + step * i
		var to_x = area.position.x + step * (i + 1) if i < points.size() - 1 else area.end.x
		draw_rect(Rect2(from_x, area.position.y, max(to_x - from_x, 2.0), area.size.y), VILLAIN_PHASE_COLOR)
	var last_round = -1
	var last_villain = null
	var last_scheme = null
	for i in points.size():
		var point = points[i]
		var x = area.position.x + step * i if points.size() > 1 else area.position.x + area.size.x / 2
		health_line.append(Vector2(x, area.end.y - area.size.y * point.get("villain_health", 0) / max_health))
		threat_line.append(Vector2(x, area.end.y - area.size.y * point.get("threat", 0) / max_threshold))
		#round labels, once per round
		var round_number = point.get("round", 0)
		if round_number != last_round:
			var label = tr("R{round}").format({"round": round_number})
			draw_string(font, Vector2(x - font.get_string_size(label).x / 2, area.end.y + font.get_ascent() + 6), label, TEXT_COLOR)
			last_round = round_number
		#the villain changed: dashed line and its name, at the top
		var villain = point.get("villain_name", "")
		if last_villain != null and villain and villain != last_villain:
			_draw_dashed_line(Vector2(x, area.position.y), Vector2(x, area.end.y), Color(1, 1, 1, 0.35))
			draw_string(font, Vector2(x + 4, area.position.y + font.get_ascent()), villain, TEXT_COLOR)
		if villain:
			last_villain = villain
		#the main scheme changed: dashed line in the threat's colour and its
		#name, at the bottom
		var scheme = point.get("scheme_name", "")
		if last_scheme != null and scheme and scheme != last_scheme:
			_draw_dashed_line(Vector2(x, area.position.y), Vector2(x, area.end.y), Color(THREAT_COLOR.r, THREAT_COLOR.g, THREAT_COLOR.b, 0.45))
			draw_string(font, Vector2(x + 4, area.end.y - 6), scheme, THREAT_COLOR)
		if scheme:
			last_scheme = scheme

	for line in [[health_line, VILLAIN_COLOR], [threat_line, THREAT_COLOR]]:
		if line[0].size() > 1:
			draw_polyline(line[0], line[1], 3.0, true)
		for position in line[0]:
			draw_circle(position, 4.0, line[1])

	_draw_biggest_hit(font, health_line)

#the biggest hit, if it was on the villain: on the health line, between the
#points it happened between (by log sequence; at the start of its round for
#summaries without sequences)
func _draw_biggest_hit(font: Font, health_line: PoolVector2Array):
	if biggest_hit.get("target_type", "") != "villain" or health_line.empty():
		return
	var position = _hit_position(health_line)
	if position == null:
		return
	draw_texture_rect(HIT_ICON, Rect2(position - HIT_ICON_SIZE / 2, HIT_ICON_SIZE), false)
	var text = str(biggest_hit.get("amount", 0))
	var text_size = font.get_string_size(text)
	draw_string(font, position + Vector2(-text_size.x / 2, font.get_ascent() / 2 - 1), text, Color.white)

func _hit_position(health_line: PoolVector2Array):
	var seq = int(biggest_hit.get("seq", 0))
	if seq > 0 and int(points[0].get("seq", 0)) > 0:
		for i in points.size():
			var point_seq = int(points[i].get("seq", 0))
			if point_seq <= seq:
				continue
			if i == 0:
				return health_line[0]
			var previous_seq = int(points[i - 1].get("seq", 0))
			var weight = float(seq - previous_seq) / max(1, point_seq - previous_seq)
			return health_line[i - 1].linear_interpolate(health_line[i], weight)
		return health_line[health_line.size() - 1]
	var hit_round = int(biggest_hit.get("round", 0))
	for i in points.size():
		if int(points[i].get("round", 0)) == hit_round:
			return health_line[i]
	return null

func _draw_dashed_line(from: Vector2, to: Vector2, color: Color, dash := 6.0):
	var length = from.distance_to(to)
	var direction = (to - from).normalized()
	var distance = 0.0
	while distance < length:
		draw_line(from + direction * distance, from + direction * min(distance + dash, length), color)
		distance += dash * 2
