class_name SnakeCanvas
extends GridCanvas
## スネーク系の盤面（エネルギープローブとエナジーノード）。

var snake: SnakeGame:
	get:
		return game as SnakeGame


func _draw_board(origin: Vector2, cell_size: float) -> void:
	# 障害物
	for obs: Vector2i in snake.obstacles:
		_draw_obstacle(origin, cell_size, obs)

	# 目標（エナジーノード）
	var freedev: FreeDevGame = snake as FreeDevGame
	if freedev != null:
		for cell: Vector2i in freedev.targets:
			_draw_target(origin, cell_size, cell)
		if freedev.has_bonus:
			_draw_bonus(origin, cell_size, freedev.bonus)
	elif snake.has_target:
		_draw_target(origin, cell_size, snake.target)

	# ユニット本体（エネルギープローブ）
	_draw_probe(origin, cell_size)
	if freedev != null:
		for i: int in range(freedev.drones.size()):
			_draw_drone(origin, cell_size, freedev.drones[i], i + 1)


func _draw_over_frame(origin: Vector2, cell_size: float) -> void:
	if snake.has_collision:
		_draw_collision_ring(origin, cell_size, snake.collision_pos)


func _draw_obstacle(origin: Vector2, cell_size: float, cell: Vector2i) -> void:
	var pad: float = maxf(1.0, cell_size * 0.08)
	var rect := Rect2(
		origin + Vector2(float(cell.x), float(cell.y)) * cell_size + Vector2(pad, pad),
		Vector2(cell_size - pad * 2.0, cell_size - pad * 2.0)
	)
	draw_rect(rect, Color("#1a2433"), true)
	draw_line(rect.position, rect.position + rect.size, Color(SFTheme.ERROR, 0.4), 1.5)
	draw_line(
		Vector2(rect.position.x + rect.size.x, rect.position.y),
		Vector2(rect.position.x, rect.position.y + rect.size.y),
		Color(SFTheme.ERROR, 0.4),
		1.5
	)
	draw_rect(rect, Color(SFTheme.ERROR, 0.6), false, 1.0)


func _draw_target(origin: Vector2, cell_size: float, cell: Vector2i) -> void:
	var center: Vector2 = origin + (Vector2(float(cell.x), float(cell.y)) + Vector2(0.5, 0.5)) * cell_size
	var pulse: float = 0.5 + 0.5 * sin(_pulse_time * 4.2)
	var ring_radius: float = cell_size * (0.36 + 0.14 * pulse)
	draw_arc(center, ring_radius, 0.0, TAU, 24, Color(SFTheme.WARN, 0.3 + 0.35 * (1.0 - pulse)), 1.5)

	var r: float = cell_size * 0.34
	var diamond := PackedVector2Array([
		center + Vector2(0.0, -r),
		center + Vector2(r, 0.0),
		center + Vector2(0.0, r),
		center + Vector2(-r, 0.0),
	])
	draw_colored_polygon(diamond, SFTheme.WARN)
	draw_circle(center, maxf(1.5, cell_size * 0.12), Color("#fff3d6"))


## ボーナス：二重の四角。ターゲットのひし形とは形で見分ける。
func _draw_bonus(origin: Vector2, cell_size: float, cell: Vector2i) -> void:
	var rect := Rect2(origin + Vector2(cell) * cell_size, Vector2(cell_size, cell_size))
	draw_rect(rect.grow(-cell_size * 0.12), SFTheme.SUCCESS, false, 2.0)
	draw_rect(rect.grow(-cell_size * 0.3), SFTheme.SUCCESS)


## ドローン：番号の付いた丸と、向きを示す線。
func _draw_drone(origin: Vector2, cell_size: float, drone: Dictionary, number: int) -> void:
	var pos: Vector2i = drone["pos"]
	var center: Vector2 = origin + (Vector2(pos) + Vector2(0.5, 0.5)) * cell_size
	var facing: Vector2i = SnakeGame.DIR_VECTORS.get(drone["dir"], Vector2i.RIGHT)
	draw_circle(center, cell_size * 0.42, SFTheme.ERROR)
	draw_circle(center, cell_size * 0.32, SFTheme.BG)
	draw_line(center + Vector2(facing) * cell_size * 0.3, center + Vector2(facing) * cell_size * 0.5, SFTheme.TEXT, 3.0)
	if _coord_font != null and cell_size >= 12.0:
		var font_size: int = int(cell_size * 0.5)
		draw_string(_coord_font, center + Vector2(-cell_size * 0.5, font_size * 0.36), str(number),
			HORIZONTAL_ALIGNMENT_CENTER, cell_size, font_size, SFTheme.TEXT)


## 自機の色。標準のゲームではシアン。
func _probe_color() -> Color:
	var freedev: FreeDevGame = snake as FreeDevGame
	match freedev.look_color if freedev != null else "cyan":
		"lime":
			return Color("#a6f04a")
		"amber":
			return Color("#ffc857")
		"violet":
			return Color("#b79bff")
	return SFTheme.ACCENT


func _draw_probe(origin: Vector2, cell_size: float) -> void:
	var count: int = snake.body.size()
	if count == 0:
		return
	var bright: Color = _probe_color()
	var dim: Color = SFTheme.ACCENT_DIM if bright == SFTheme.ACCENT else bright.darkened(0.5)

	# 節同士を繋ぐエネルギーライン（尾 → 頭）
	if count >= 2:
		var conduit_width: float = maxf(2.0, cell_size * 0.38)
		for i: int in range(count - 1, 0, -1):
			var p1: Vector2 = origin + (Vector2(float(snake.body[i].x), float(snake.body[i].y)) + Vector2(0.5, 0.5)) * cell_size
			var p2: Vector2 = origin + (Vector2(float(snake.body[i - 1].x), float(snake.body[i - 1].y)) + Vector2(0.5, 0.5)) * cell_size
			var t: float = 1.0 - float(i) / float(maxi(count - 1, 1))
			var line_color: Color = dim.lerp(bright, t)
			draw_line(p1, p2, Color(line_color, 0.65), conduit_width, true)

	# 各節のコア描画（尾 → 頭）
	var denom: float = float(maxi(count - 1, 1))
	for i: int in range(count - 1, -1, -1):
		var cell: Vector2i = snake.body[i]
		var t: float = 1.0 - float(i) / denom
		var seg_color: Color = dim.lerp(bright, t)
		var inset: float = cell_size * (0.14 if i == 0 else 0.22)
		var rect := Rect2(
			origin + Vector2(float(cell.x), float(cell.y)) * cell_size + Vector2(inset, inset),
			Vector2(cell_size - inset * 2.0, cell_size - inset * 2.0)
		)
		draw_rect(rect, seg_color, true)
		if i == 0:
			# 先頭コアのハイライトと進行方向インジケータ
			var center: Vector2 = origin + (Vector2(float(cell.x), float(cell.y)) + Vector2(0.5, 0.5)) * cell_size
			draw_rect(rect.grow(1.0), Color(bright, 0.5), false, 1.5)
			draw_circle(center, maxf(1.5, cell_size * 0.15), Color("#eaffff"))
			_draw_direction_marker(center, cell_size, snake.direction)


func _draw_direction_marker(center: Vector2, cell_size: float, dir_name: String) -> void:
	var fwd := Vector2(1.0, 0.0)
	match dir_name:
		"up":
			fwd = Vector2(0.0, -1.0)
		"down":
			fwd = Vector2(0.0, 1.0)
		"left":
			fwd = Vector2(-1.0, 0.0)
		"right":
			fwd = Vector2(1.0, 0.0)
	var freedev: FreeDevGame = snake as FreeDevGame
	if freedev != null and freedev.look_shape in ["diamond", "hexagon"]:
		var corners: int = 4 if freedev.look_shape == "diamond" else 6
		var points := PackedVector2Array()
		for i: int in range(corners):
			points.append(center + fwd.rotated(TAU * float(i) / float(corners)) * cell_size * 0.26)
		draw_colored_polygon(points, Color("#ffffff"))
		draw_line(center, center + fwd * cell_size * 0.46, Color("#ffffff"), 2.0)
		return
	var side := Vector2(-fwd.y, fwd.x)
	var tip: Vector2 = center + fwd * (cell_size * 0.36)
	var base_center: Vector2 = center + fwd * (cell_size * 0.14)
	var half_w: float = cell_size * 0.16
	var tri := PackedVector2Array([
		tip,
		base_center + side * half_w,
		base_center - side * half_w,
	])
	draw_colored_polygon(tri, Color("#ffffff"))


func _draw_collision_ring(origin: Vector2, cell_size: float, cell: Vector2i) -> void:
	var clamped_x: float = clampf(float(cell.x) + 0.5, 0.0, float(snake.width))
	var clamped_y: float = clampf(float(cell.y) + 0.5, 0.0, float(snake.height))
	var center: Vector2 = origin + Vector2(clamped_x, clamped_y) * cell_size
	draw_arc(center, cell_size * 0.55, 0.0, TAU, 24, SFTheme.ERROR, 2.5)
	draw_arc(center, cell_size * 0.85, 0.0, TAU, 24, Color(SFTheme.ERROR, 0.45), 1.5)
