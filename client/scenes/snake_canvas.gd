class_name SnakeCanvas
extends Control
## SF・近未来テーマのグリッド盤面描画（サイバーグリッド上のエネルギープローブとエナジーノード）。
## 外部画像に依存しない _draw() によるプロシージャル描画。

var game: SnakeGame = null
var error_overlay_text: String = ""
## true なら、ターゲットの点滅などの動きを止める。
var reduce_motion: bool = false

var _pulse_time: float = 0.0
var _coord_font: Font = null


func _ready() -> void:
	custom_minimum_size = Vector2(280, 210)
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	focus_mode = Control.FOCUS_CLICK
	clip_contents = true
	_coord_font = SFTheme.code_font()


func set_game(p_game: SnakeGame) -> void:
	game = p_game
	queue_redraw()


func _process(delta: float) -> void:
	if game == null or not is_visible_in_tree():
		return
	if not reduce_motion:
		_pulse_time += delta
	queue_redraw()


func _draw() -> void:
	var full_rect := Rect2(Vector2.ZERO, size)
	draw_rect(full_rect, SFTheme.BG, true)

	if has_focus():
		draw_rect(full_rect.grow(-1.0), Color(SFTheme.ACCENT, 0.45), false, 1.5)

	if game == null or game.width <= 0 or game.height <= 0:
		return

	var left_margin: float = 28.0
	var top_margin: float = 20.0
	var right_margin: float = 10.0
	var bottom_margin: float = 10.0
	var avail_w: float = maxf(size.x - left_margin - right_margin, 20.0)
	var avail_h: float = maxf(size.y - top_margin - bottom_margin, 20.0)

	var cell_size: float = floorf(minf(avail_w / float(game.width), avail_h / float(game.height)))
	if cell_size < 4.0:
		cell_size = 4.0

	var board_size := Vector2(cell_size * float(game.width), cell_size * float(game.height))
	var origin := Vector2(
		left_margin + floorf((avail_w - board_size.x) * 0.5),
		top_margin + floorf((avail_h - board_size.y) * 0.5)
	)
	var board_rect := Rect2(origin, board_size)

	# 盤面ベースとグリッド線
	draw_rect(board_rect, Color(SFTheme.PANEL, 0.55), true)
	var grid_color := Color(SFTheme.ACCENT_DIM, 0.25)
	for x: int in range(1, game.width):
		var gx: float = origin.x + float(x) * cell_size
		draw_line(Vector2(gx, origin.y), Vector2(gx, origin.y + board_size.y), grid_color, 1.0)
	for y: int in range(1, game.height):
		var gy: float = origin.y + float(y) * cell_size
		draw_line(Vector2(origin.x, gy), Vector2(origin.x + board_size.x, gy), grid_color, 1.0)

	# 座標目盛り（上辺と左辺）
	_draw_coordinate_ticks(origin, cell_size)

	# 障害物
	for obs: Vector2i in game.obstacles:
		_draw_obstacle(origin, cell_size, obs)

	# 目標（エナジーノード）
	var freedev: FreeDevGame = game as FreeDevGame
	if freedev != null:
		for cell: Vector2i in freedev.targets:
			_draw_target(origin, cell_size, cell)
		if freedev.has_bonus:
			_draw_bonus(origin, cell_size, freedev.bonus)
	elif game.has_target:
		_draw_target(origin, cell_size, game.target)

	# ユニット本体（エネルギープローブ）
	_draw_probe(origin, cell_size)
	if freedev != null:
		for i: int in range(freedev.drones.size()):
			_draw_drone(origin, cell_size, freedev.drones[i], i + 1)

	# 外周の発光壁枠
	draw_rect(board_rect.grow(2.0), Color(SFTheme.ACCENT, 0.22), false, 3.0)
	draw_rect(board_rect, SFTheme.ACCENT, false, 2.0)

	# 衝突衝撃リング
	if game.has_collision:
		_draw_collision_ring(origin, cell_size, game.collision_pos)

	# 終了・エラー時オーバーレイ
	if error_overlay_text != "" or game.status in ["gameover", "clear", "error"]:
		_draw_overlay(board_rect)


func _draw_coordinate_ticks(origin: Vector2, cell_size: float) -> void:
	var font: Font = _coord_font if _coord_font != null else get_theme_default_font()
	if font == null:
		return
	var font_size: int = 11
	var tick_step: int = 5
	for x: int in range(0, game.width, tick_step):
		var pos := Vector2(origin.x + float(x) * cell_size + 2.0, origin.y - 5.0)
		draw_string(font, pos, str(x), HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, SFTheme.MUTED)
	for y: int in range(0, game.height, tick_step):
		var pos := Vector2(origin.x - 24.0, origin.y + float(y) * cell_size + font_size)
		draw_string(font, pos, str(y), HORIZONTAL_ALIGNMENT_RIGHT, 20.0, font_size, SFTheme.MUTED)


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
	var freedev: FreeDevGame = game as FreeDevGame
	match freedev.look_color if freedev != null else "cyan":
		"lime":
			return Color("#a6f04a")
		"amber":
			return Color("#ffc857")
		"violet":
			return Color("#b79bff")
	return SFTheme.ACCENT


func _draw_probe(origin: Vector2, cell_size: float) -> void:
	var count: int = game.body.size()
	if count == 0:
		return
	var bright: Color = _probe_color()
	var dim: Color = SFTheme.ACCENT_DIM if bright == SFTheme.ACCENT else bright.darkened(0.5)

	# 節同士を繋ぐエネルギーライン（尾 → 頭）
	if count >= 2:
		var conduit_width: float = maxf(2.0, cell_size * 0.38)
		for i: int in range(count - 1, 0, -1):
			var p1: Vector2 = origin + (Vector2(float(game.body[i].x), float(game.body[i].y)) + Vector2(0.5, 0.5)) * cell_size
			var p2: Vector2 = origin + (Vector2(float(game.body[i - 1].x), float(game.body[i - 1].y)) + Vector2(0.5, 0.5)) * cell_size
			var t: float = 1.0 - float(i) / float(maxi(count - 1, 1))
			var line_color: Color = dim.lerp(bright, t)
			draw_line(p1, p2, Color(line_color, 0.65), conduit_width, true)

	# 各節のコア描画（尾 → 頭）
	var denom: float = float(maxi(count - 1, 1))
	for i: int in range(count - 1, -1, -1):
		var cell: Vector2i = game.body[i]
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
			_draw_direction_marker(center, cell_size, game.direction)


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
	var freedev: FreeDevGame = game as FreeDevGame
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
	var clamped_x: float = clampf(float(cell.x) + 0.5, 0.0, float(game.width))
	var clamped_y: float = clampf(float(cell.y) + 0.5, 0.0, float(game.height))
	var center: Vector2 = origin + Vector2(clamped_x, clamped_y) * cell_size
	draw_arc(center, cell_size * 0.55, 0.0, TAU, 24, SFTheme.ERROR, 2.5)
	draw_arc(center, cell_size * 0.85, 0.0, TAU, 24, Color(SFTheme.ERROR, 0.45), 1.5)


## 幅に入る文字の大きさ（wanted 以下、9 以上）。
static func _fit_font_size(font: Font, text: String, wanted: int, width: float) -> int:
	var font_size: int = wanted
	while font_size > 9 and font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x > width:
		font_size -= 1
	return font_size


func _draw_overlay(board_rect: Rect2) -> void:
	var font: Font = _coord_font if _coord_font != null else get_theme_default_font()
	if font == null:
		return

	var title_text: String = ""
	var border_color: Color = SFTheme.ERROR
	if error_overlay_text != "":
		title_text = error_overlay_text
		border_color = SFTheme.ERROR
	elif game.status == "clear":
		title_text = "CLEAR!"
		border_color = SFTheme.SUCCESS
	elif game.status == "error":
		title_text = "エラーで停止（%d ティック目）" % game.tick
		border_color = SFTheme.ERROR
	else:
		title_text = "GAME OVER（%s）" % game.end_reason_label()
		border_color = SFTheme.ERROR

	var detail_text: String = "スコア: %d  /  ティック: %d  /  シード: %d" % [
		game.score, game.tick, game.current_seed
	]

	# 盤面より広くてもよいので、画面の幅に入る大きさにする
	var box_w: float = minf(size.x - 16.0, 380.0)
	var box_h: float = 76.0
	var box_pos := Vector2(
		board_rect.position.x + (board_rect.size.x - box_w) * 0.5,
		board_rect.position.y + (board_rect.size.y - box_h) * 0.5
	)
	var overlay_rect := Rect2(box_pos, Vector2(box_w, box_h))
	draw_rect(overlay_rect, Color(SFTheme.BG, 0.85), true)
	draw_rect(overlay_rect, border_color, false, 2.0)

	draw_string(
		font,
		Vector2(box_pos.x, box_pos.y + 30.0),
		title_text,
		HORIZONTAL_ALIGNMENT_CENTER,
		box_w,
		_fit_font_size(font, title_text, 16, box_w - 12.0),
		border_color
	)
	draw_string(
		font,
		Vector2(box_pos.x, box_pos.y + 56.0),
		detail_text,
		HORIZONTAL_ALIGNMENT_CENTER,
		box_w,
		_fit_font_size(font, detail_text, 13, box_w - 12.0),
		SFTheme.TEXT
	)
