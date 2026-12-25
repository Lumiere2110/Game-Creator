class_name FreeDevConfig
extends RefCounted
## 自由開発モードの作品設定（盤面・ルール・見た目・ドローン）の既定値と検査。
## 保存ファイルや画面から来た値は、必ず sanitize() を通してから使う。

const MIN_WIDTH := 8
const MAX_WIDTH := 30
const MIN_HEIGHT := 8
const MAX_HEIGHT := 24
const MAX_DRONES := 3
const MAX_DRONE_NAME := 12
const MAX_OBSTACLE_RATIO := 0.4
## 開始直後にぶつからないよう、先頭の前に空けておくマスの数。
const CLEAR_AHEAD := 3

const WALL_MODES: Dictionary = {"solid": "ぶつかると終了", "wrap": "反対側へ抜ける"}
const PRESETS: Dictionary = {"none": "なし", "gate": "ゲート", "cross": "中央十字", "blocks": "ブロック群"}
const COLORS: Dictionary = {"cyan": "シアン", "lime": "ライム", "amber": "アンバー", "violet": "バイオレット"}
const SHAPES: Dictionary = {"triangle": "三角", "diamond": "ひし形", "hexagon": "六角形"}
const BEHAVIORS: Dictionary = {
	"patrol_h": "左右に往復", "patrol_v": "上下に往復", "chase": "追いかける", "custom": "自分のコードで動かす",
}


static func default_config(genre_cfg: Dictionary) -> Dictionary:
	return sanitize({}, genre_cfg)


static func _dict(value: Variant) -> Dictionary:
	if value is Dictionary:
		var result: Dictionary = value
		return result
	return {}


static func _int_in(source: Dictionary, key: String, fallback: int, low: int, high: int) -> int:
	var value: Variant = source.get(key)
	if value is int:
		return clampi(int(value), low, high)
	if value is float:
		var number: float = value
		if is_finite(number):
			return int(clampf(number, float(low), float(high)))
	return clampi(fallback, low, high)


static func _bool_in(source: Dictionary, key: String, fallback: bool) -> bool:
	var value: Variant = source.get(key)
	return bool(value) if value is bool else fallback


static func _choice(source: Dictionary, key: String, choices: Dictionary, fallback: String) -> String:
	var value: Variant = source.get(key)
	return str(value) if value is String and choices.has(value) else fallback


## [x, y] を Vector2i にする。形が違えば (-1, -1)。
static func to_cell(value: Variant) -> Vector2i:
	if value is Array:
		var arr: Array = value
		if arr.size() == 2 and (arr[0] is int or arr[0] is float) and (arr[1] is int or arr[1] is float):
			return Vector2i(int(arr[0]), int(arr[1]))
	return Vector2i(-1, -1)


## 知らない項目を捨て、範囲を外れた値を直した完全な設定を返す。元の辞書は変えない。
static func sanitize(raw: Dictionary, genre_cfg: Dictionary) -> Dictionary:
	var base_board: Dictionary = _dict(genre_cfg.get("board"))
	var base_rules: Dictionary = _dict(genre_cfg.get("rules"))
	var base_timing: Dictionary = _dict(genre_cfg.get("timing"))
	var board: Dictionary = _dict(raw.get("board"))
	var rules: Dictionary = _dict(raw.get("rules"))
	var timing: Dictionary = _dict(raw.get("timing"))
	var look: Dictionary = _dict(raw.get("look"))

	var width: int = _int_in(board, "width", int(base_board.get("width", 20)), MIN_WIDTH, MAX_WIDTH)
	var height: int = _int_in(board, "height", int(base_board.get("height", 15)), MIN_HEIGHT, MAX_HEIGHT)
	# 自機は盤面の中央から右向きに始める。長さは左の壁までに収める。
	@warning_ignore("integer_division")
	var head := Vector2i(width / 2, height / 2)
	var length: int = _int_in(board, "initial_length", int(base_board.get("initial_length", 3)), 1, mini(8, head.x + 1))

	var reserved: Dictionary = {}
	for i: int in range(length):
		reserved[head - Vector2i(i, 0)] = true
	for i: int in range(1, CLEAR_AHEAD + 1):
		reserved[head + Vector2i(i, 0)] = true

	var obstacles: Array = []
	var used: Dictionary = {}
	var obstacles_var: Variant = board.get("obstacles")
	if obstacles_var is Array:
		var raw_obstacles: Array = obstacles_var
		var limit: int = int(float(width * height) * MAX_OBSTACLE_RATIO)
		for item: Variant in raw_obstacles:
			var cell: Vector2i = to_cell(item)
			if obstacles.size() >= limit:
				break
			if not _inside(cell, width, height) or reserved.has(cell) or used.has(cell):
				continue
			used[cell] = true
			obstacles.append([cell.x, cell.y])

	var drones: Array = []
	var drones_var: Variant = raw.get("drones")
	if drones_var is Array:
		var raw_drones: Array = drones_var
		for item: Variant in raw_drones:
			if drones.size() >= MAX_DRONES:
				break
			if not (item is Dictionary):
				continue
			var source: Dictionary = item
			var pos: Vector2i = to_cell(source.get("pos"))
			if not _inside(pos, width, height) or reserved.has(pos) or used.has(pos):
				pos = _first_free_cell(width, height, reserved, used)
			if pos.x < 0:
				continue
			used[pos] = true
			var number: int = drones.size() + 1
			var drone_name: String = str(source.get("name", "")).strip_edges().left(MAX_DRONE_NAME)
			drones.append({
				"id": "drone_%d" % number,
				"name": drone_name if drone_name != "" else "ドローン%d" % number,
				"pos": [pos.x, pos.y],
				"dir": _choice(source, "dir", SnakeGame.DIR_VECTORS, "right"),
				"behavior": _choice(source, "behavior", BEHAVIORS, "patrol_h"),
			})

	return {
		"board": {
			"width": width,
			"height": height,
			"initial_head": [head.x, head.y],
			"initial_direction": "right",
			"initial_length": length,
			"obstacles": obstacles,
		},
		"rules": {
			"wall_mode": _choice(rules, "wall_mode", WALL_MODES, "solid"),
			"allow_reverse": _bool_in(rules, "allow_reverse", bool(base_rules.get("allow_reverse", false))),
			"points_per_target": _int_in(rules, "points_per_target", int(base_rules.get("points_per_target", 10)), 1, 100),
			"growth_per_target": _int_in(rules, "growth_per_target", 1, 0, 3),
			"target_count": _int_in(rules, "target_count", 1, 1, 5),
			"bonus_enabled": _bool_in(rules, "bonus_enabled", false),
			"max_ticks": _int_in(rules, "max_ticks", int(base_rules.get("max_ticks", 2000)), 100, 5000),
		},
		"timing": {
			"default_tick_ms": _int_in(timing, "default_tick_ms", int(base_timing.get("default_tick_ms", 180)), 60, 600),
			"speed_step_ms": _int_in(timing, "speed_step_ms", 0, 0, 20),
		},
		"look": {
			"color": _choice(look, "color", COLORS, "cyan"),
			"shape": _choice(look, "shape", SHAPES, "triangle"),
		},
		"drones": drones,
	}


## ジャンルの設定に作品の設定を重ねて、FreeDevGame とエディタへ渡す形にする。
## 制限時間やメモリなどの安全のための値は、作品の設定では変えられない。
static func to_game_config(raw: Dictionary, genre_cfg: Dictionary) -> Dictionary:
	var clean: Dictionary = sanitize(raw, genre_cfg)
	var result: Dictionary = genre_cfg.duplicate(true)
	result["board"] = clean["board"]
	result["rules"] = clean["rules"]
	result["look"] = clean["look"]
	result["drones"] = clean["drones"]
	var timing: Dictionary = _dict(result.get("timing")).duplicate(true)
	timing.merge(_dict(clean["timing"]), true)
	result["timing"] = timing
	return result


static func preset_obstacles(preset: String, width: int, height: int) -> Array:
	var cells: Array = []
	@warning_ignore("integer_division")
	var cx: int = width / 2
	@warning_ignore("integer_division")
	var cy: int = height / 2
	match preset:
		"gate":
			var offset: int = mini(5, cx - 2)
			for x: int in [cx - offset, cx + offset]:
				for y: int in range(1, height - 1):
					if absi(y - cy) > 1:
						cells.append([x, y])
		"cross":
			# 自機の通る中央の行は空ける
			for y: int in range(2, height - 2):
				if absi(y - cy) > 1:
					cells.append([cx, y])
			for x: int in range(2, width - 2):
				if absi(x - cx) > 1 and absi(x - cx) < cx - 3:
					cells.append([x, cy - 3])
		"blocks":
			for y: int in range(2, height - 3, 4):
				for x: int in range(2, width - 3, 5):
					for offset: Vector2i in [Vector2i(0, 0), Vector2i(1, 0), Vector2i(0, 1), Vector2i(1, 1)]:
						if y + offset.y != cy:
							cells.append([x + offset.x, y + offset.y])
	return cells


static func _inside(cell: Vector2i, width: int, height: int) -> bool:
	return cell.x >= 0 and cell.y >= 0 and cell.x < width and cell.y < height


static func _first_free_cell(width: int, height: int, reserved: Dictionary, used: Dictionary) -> Vector2i:
	for y: int in range(1, height):
		for x: int in range(1, width):
			var cell := Vector2i(x, y)
			if not reserved.has(cell) and not used.has(cell):
				return cell
	return Vector2i(-1, -1)
