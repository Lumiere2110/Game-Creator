class_name ScoutCanvas
extends GridCanvas
## セクター探索の盤面。色だけに頼らず、形と記号でも見分けられるように描く。

const WALL_COLOR := Color("#2b3a4f")
const HEAVY_COLOR := Color("#3b3470")
const HAZARD_COLOR := Color("#5a2f2a")

var scout: ScoutGame:
	get:
		return game as ScoutGame


func _draw_board(origin: Vector2, cell_size: float) -> void:
	for y: int in range(scout.height):
		for x: int in range(scout.width):
			_draw_tile(Rect2(origin + Vector2(x, y) * cell_size, Vector2(cell_size, cell_size)), scout.terrain[y][x])
	for drone: ScoutGame.Drone in scout.drones:
		if drone.state != "stunned":
			var color: Color = SFTheme.ERROR if drone.state == "alert" else SFTheme.WARN
			for cell: Vector2i in scout.vision_cells(drone):
				draw_rect(Rect2(origin + Vector2(cell) * cell_size, Vector2(cell_size, cell_size)), Color(color, 0.16))
	_draw_exit(origin, cell_size)
	for cache: ScoutGame.Cache in scout.caches:
		_draw_cache(origin, cell_size, cache)
	for core: Vector2i in scout.cores:
		_draw_core(cell_center(origin, cell_size, core), cell_size)
	_draw_player(cell_center(origin, cell_size, scout.pos), cell_size)
	for drone: ScoutGame.Drone in scout.drones:
		_draw_drone(cell_center(origin, cell_size, drone.pos), cell_size, drone)


## 床は無地、壁は塗りつぶし、高重力帯は横線2本（＝）、高負荷帯は縦線と点（！）。
func _draw_tile(rect: Rect2, tile: String) -> void:
	var c: Vector2 = rect.get_center()
	var u: float = rect.size.x
	match tile:
		"#":
			draw_rect(rect, WALL_COLOR)
			draw_rect(rect.grow(-1.0), Color(SFTheme.ACCENT_DIM, 0.6), false, 1.0)
		"=":
			draw_rect(rect.grow(-1.0), HEAVY_COLOR)
			for offset: float in [-0.12, 0.12]:
				draw_line(c + Vector2(-0.22, offset) * u, c + Vector2(0.22, offset) * u, Color("#a99cf0"), 2.0)
		"!":
			draw_rect(rect.grow(-1.0), HAZARD_COLOR)
			draw_line(c + Vector2(0, -0.26) * u, c + Vector2(0, 0.06) * u, Color("#ff9c7a"), 2.5)
			draw_circle(c + Vector2(0, 0.2) * u, maxf(1.5, u * 0.05), Color("#ff9c7a"))


## 出口：コアが残っている間は閉じた枠（×）、全部集めると開いた枠になる。
func _draw_exit(origin: Vector2, cell_size: float) -> void:
	var rect := Rect2(origin + Vector2(scout.exit_pos) * cell_size, Vector2(cell_size, cell_size)).grow(-cell_size * 0.1)
	if scout.get_phase() == "extract":
		draw_rect(rect, Color(SFTheme.SUCCESS, 0.35))
		draw_rect(rect, SFTheme.SUCCESS, false, 3.0)
		return
	draw_rect(rect, SFTheme.MUTED, false, 2.0)
	draw_line(rect.position, rect.end, SFTheme.MUTED, 1.5)
	draw_line(Vector2(rect.end.x, rect.position.y), Vector2(rect.position.x, rect.end.y), SFTheme.MUTED, 1.5)


func _draw_core(center: Vector2, cell_size: float) -> void:
	var r: float = cell_size * (0.32 + 0.04 * sin(_pulse_time * 4.0))
	draw_colored_polygon(PackedVector2Array([
		center + Vector2(0, -r), center + Vector2(r, 0), center + Vector2(0, r), center + Vector2(-r, 0),
	]), SFTheme.WARN)
	draw_circle(center, maxf(1.5, cell_size * 0.1), Color("#fff3d6"))


## 確実な補給は「＋」、不安定な補給は「？」。
func _draw_cache(origin: Vector2, cell_size: float, cache: ScoutGame.Cache) -> void:
	var center: Vector2 = cell_center(origin, cell_size, cache.pos)
	var color: Color = SFTheme.SUCCESS if cache.kind == "stable" else Color("#c9a6ff")
	draw_circle(center, cell_size * 0.36, SFTheme.BG)
	draw_arc(center, cell_size * 0.36, 0.0, TAU, 24, color, 2.0)
	if cache.kind == "stable":
		draw_line(center + Vector2(-0.18, 0) * cell_size, center + Vector2(0.18, 0) * cell_size, color, 3.0)
		draw_line(center + Vector2(0, -0.18) * cell_size, center + Vector2(0, 0.18) * cell_size, color, 3.0)
	else:
		_draw_mark(center, cell_size, "?", color)


func _draw_player(center: Vector2, cell_size: float) -> void:
	draw_rect(Rect2(center, Vector2.ZERO).grow(cell_size * 0.34), SFTheme.ACCENT)
	draw_rect(Rect2(center, Vector2.ZERO).grow(cell_size * 0.4), Color(SFTheme.ACCENT, 0.5), false, 1.5)
	draw_circle(center, maxf(2.0, cell_size * 0.16), Color("#eaffff"))
	# パルスを使った直後は、届く範囲を枠で見せる
	if scout.pulse_cooldown > 0 and scout.pulse_cooldown == int(scout.rules["pulse_cooldown_ticks"]):
		var r: float = (float(scout.rules["pulse_radius"]) + 0.5) * cell_size
		draw_polyline(PackedVector2Array([
			center + Vector2(0, -r), center + Vector2(r, 0), center + Vector2(0, r), center + Vector2(-r, 0), center + Vector2(0, -r),
		]), SFTheme.ACCENT, 2.0)


## 巡回中は向きの線、警戒中は「!」、スタン中は「×」と暗い色。
func _draw_drone(center: Vector2, cell_size: float, drone: ScoutGame.Drone) -> void:
	var color: Color = SFTheme.WARN
	if drone.state == "alert":
		color = SFTheme.ERROR
	elif drone.state == "stunned":
		color = SFTheme.MUTED
	draw_circle(center, cell_size * 0.42, color)
	draw_circle(center, cell_size * 0.32, SFTheme.BG)
	if drone.state == "stunned":
		_draw_mark(center, cell_size, "×", color)
		return
	var facing: Vector2i = ScoutGame.DIR_VECTORS[drone.dir]
	draw_line(center + Vector2(facing) * cell_size * 0.12, center + Vector2(facing) * cell_size * 0.5, SFTheme.TEXT, 3.0)
	if drone.state == "alert":
		_draw_mark(center, cell_size, "!", color)


func _draw_mark(center: Vector2, cell_size: float, mark: String, color: Color) -> void:
	var font: Font = _coord_font if _coord_font != null else get_theme_default_font()
	var font_size: int = maxi(9, int(cell_size * 0.55))
	draw_string(font, center + Vector2(-cell_size * 0.5, font_size * 0.36), mark, HORIZONTAL_ALIGNMENT_CENTER,
		cell_size, font_size, color)
