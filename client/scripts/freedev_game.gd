class_name FreeDevGame
extends SnakeGame
## 自由開発モードのルール。標準のゲーム（SnakeGame）に、壁の抜け、複数のターゲット、
## ボーナス、成長量、加速、ドローンを足したもの。標準のゲームとレッスンの採点には影響しない。
##
## 1ティックの順番：自機が動く → ターゲットとボーナスの判定 → ドローンが順に動く。
## 自機の先頭とドローンが同じマスに来たら終了。ドローンは壁・障害物・自機の体・ほかのドローンには入れない。

const BONUS_INTERVAL := 40
const BONUS_LIFETIME := 25
const BONUS_MULTIPLIER := 3
const MIN_TICK_MS := 60

var wall_mode: String = "solid"
var growth_per_target: int = 1
var target_count: int = 1
var targets: Array[Vector2i] = []
var bonus_enabled: bool = false
var has_bonus: bool = false
var bonus: Vector2i = Vector2i(-1, -1)
var bonus_left: int = 0
var speed_step_ms: int = 0
var targets_collected: int = 0
var pending_growth: int = 0
var look_color: String = "cyan"
var look_shape: String = "triangle"
var initial_drones: Array[Dictionary] = []
## {id, name, pos: Vector2i, dir, behavior}
var drones: Array[Dictionary] = []
## 自作コードのドローンが次に動く向き（ランナーの応答の drone_actions）。
var drone_actions: Dictionary = {}


func configure(cfg: Dictionary) -> void:
	super.configure(cfg)
	var rules: Dictionary = as_dict(cfg.get("rules"))
	wall_mode = "wrap" if str(rules.get("wall_mode", "solid")) == "wrap" else "solid"
	growth_per_target = maxi(0, int(rules.get("growth_per_target", 1)))
	target_count = maxi(1, int(rules.get("target_count", 1)))
	bonus_enabled = bool(rules.get("bonus_enabled", false))
	speed_step_ms = maxi(0, int(as_dict(cfg.get("timing")).get("speed_step_ms", 0)))
	var look: Dictionary = as_dict(cfg.get("look"))
	look_color = str(look.get("color", "cyan"))
	look_shape = str(look.get("shape", "triangle"))
	initial_drones = []
	var drones_var: Variant = cfg.get("drones")
	if drones_var is Array:
		var drone_list: Array = drones_var
		for item: Variant in drone_list:
			var source: Dictionary = as_dict(item)
			if source.is_empty():
				continue
			initial_drones.append({
				"id": str(source.get("id", "")),
				"name": str(source.get("name", "")),
				"pos": FreeDevConfig.to_cell(source.get("pos")),
				"dir": str(source.get("dir", "right")),
				"behavior": str(source.get("behavior", "patrol_h")),
			})


static func as_dict(value: Variant) -> Dictionary:
	if value is Dictionary:
		var result: Dictionary = value
		return result
	return {}


func reset(seed_value: Variant = null) -> void:
	targets = []
	has_bonus = false
	bonus = Vector2i(-1, -1)
	bonus_left = 0
	targets_collected = 0
	pending_growth = 0
	drone_actions = {}
	drones = []
	for source: Dictionary in initial_drones:
		drones.append(source.duplicate())
	super.reset(seed_value)


## 足りない分のターゲットを空きマスに置く。1つも置けなければ false（盤面クリア）。
func _spawn_target() -> bool:
	while targets.size() < target_count:
		var cell: Vector2i = _random_empty_cell()
		if cell.x < 0:
			break
		targets.append(cell)
	_sync_first_target()
	return has_target


func _sync_first_target() -> void:
	has_target = not targets.is_empty()
	target = targets[0] if has_target else Vector2i(-1, -1)


func _random_empty_cell() -> Vector2i:
	var occupied: Dictionary = {}
	for cell: Vector2i in body + obstacles + targets:
		occupied[cell] = true
	for drone: Dictionary in drones:
		occupied[drone["pos"]] = true
	if has_bonus:
		occupied[bonus] = true
	var empty_cells: Array[Vector2i] = []
	for y: int in range(height):
		for x: int in range(width):
			if not occupied.has(Vector2i(x, y)):
				empty_cells.append(Vector2i(x, y))
	if empty_cells.is_empty():
		return Vector2i(-1, -1)
	return empty_cells[rng.randi_range(0, empty_cells.size() - 1)]


## 取ったターゲットの数に応じて短くした間隔（ミリ秒）。
func effective_tick_ms(base_ms: int) -> int:
	return maxi(mini(MIN_TICK_MS, base_ms), base_ms - speed_step_ms * targets_collected)


func build_state(input_value: Variant = null) -> Dictionary:
	var state: Dictionary = super.build_state(input_value)
	var target_list: Array = []
	for cell: Vector2i in targets:
		target_list.append([cell.x, cell.y])
	var drone_list: Array = []
	for drone: Dictionary in drones:
		var pos: Vector2i = drone["pos"]
		drone_list.append({"id": drone["id"], "pos": [pos.x, pos.y], "dir": drone["dir"], "behavior": drone["behavior"]})
	state["targets"] = target_list
	state["bonus"] = [bonus.x, bonus.y] if has_bonus else null
	state["drones"] = drone_list
	state["wall_mode"] = wall_mode
	state["growing"] = pending_growth
	return state


func step(action: String) -> Dictionary:
	if is_finished():
		return _step_result(false, false)
	if not (action in DIRECTIONS):
		return {"ok": false, "status": status, "end_reason": "invalid_action", "grew": false}
	status = "running"

	var next_dir: String = action
	if not allow_reverse and body.size() >= 2 and str(OPPOSITE_DIRS.get(direction, "")) == action:
		next_dir = direction
	var next_head: Vector2i = _moved(body[0], next_dir)
	if not _is_inside(next_head):
		return _end("wall", next_head)
	if obstacles.has(next_head):
		return _end("obstacle", next_head)
	if _drone_at(next_head) >= 0:
		return _end("drone", next_head)

	var took_target: bool = targets.has(next_head)
	if took_target:
		pending_growth += growth_per_target
	var grows: bool = pending_growth > 0
	# 伸びないティックでは末尾のマスが同時に空く
	var check_end: int = body.size() if grows else body.size() - 1
	for i: int in range(check_end):
		if body[i] == next_head:
			return _end("self", next_head)

	direction = next_dir
	body.push_front(next_head)
	if grows:
		pending_growth -= 1
	else:
		body.pop_back()

	if has_bonus and next_head == bonus:
		score += points_per_target * BONUS_MULTIPLIER
		has_bonus = false
	if took_target:
		score += points_per_target
		targets_collected += 1
		targets.erase(next_head)
		if not _spawn_target():
			tick += 1
			status = "clear"
			end_reason = "clear"
			return _step_result(true, grows)

	_move_drones()
	tick += 1
	if status == "running":
		_update_bonus()
		if tick >= max_ticks:
			status = "gameover"
			end_reason = "max_ticks"
	return _step_result(true, grows)


func _step_result(ok: bool, grew: bool) -> Dictionary:
	return {"ok": ok, "status": status, "end_reason": end_reason, "grew": grew}


func _end(reason: String, pos: Vector2i) -> Dictionary:
	status = "gameover"
	end_reason = reason
	collision_pos = pos
	has_collision = true
	return _step_result(true, false)


## dir_name へ1マス進んだ位置。壁を抜けられる設定なら反対側に出る。
func _moved(from: Vector2i, dir_name: String) -> Vector2i:
	var delta: Vector2i = DIR_VECTORS.get(dir_name, Vector2i.ZERO)
	var pos: Vector2i = from + delta
	if wall_mode == "wrap":
		pos = Vector2i(posmod(pos.x, width), posmod(pos.y, height))
	return pos


func _is_inside(cell: Vector2i) -> bool:
	return cell.x >= 0 and cell.y >= 0 and cell.x < width and cell.y < height


func _drone_at(cell: Vector2i) -> int:
	for i: int in range(drones.size()):
		if drones[i]["pos"] == cell:
			return i
	return -1


func _update_bonus() -> void:
	if not bonus_enabled:
		return
	if has_bonus:
		bonus_left -= 1
		if bonus_left <= 0:
			has_bonus = false
	elif tick % BONUS_INTERVAL == 0:
		var cell: Vector2i = _random_empty_cell()
		if cell.x >= 0:
			bonus = cell
			has_bonus = true
			bonus_left = BONUS_LIFETIME


func _can_enter(cell: Vector2i) -> bool:
	if not _is_inside(cell) or obstacles.has(cell) or _drone_at(cell) >= 0:
		return false
	return cell == body[0] or not body.has(cell)


func _move_drones() -> void:
	for drone: Dictionary in drones:
		var pos: Vector2i = drone["pos"]
		var dir_name: String = ""
		match str(drone["behavior"]):
			"patrol_h", "patrol_v":
				dir_name = _patrol_direction(drone)
			"chase":
				# 2ティックに1回だけ動くので、同じ速さで追い詰められることはない
				if tick % 2 == 1:
					dir_name = _chase_direction(pos)
			"custom":
				dir_name = str(drone_actions.get(drone["id"], ""))
		if not (dir_name in DIRECTIONS):
			continue
		drone["dir"] = dir_name
		var next_pos: Vector2i = _moved(pos, dir_name)
		if not _can_enter(next_pos):
			continue
		drone["pos"] = next_pos
		if next_pos == body[0]:
			_end("drone", next_pos)
			return


func _patrol_direction(drone: Dictionary) -> String:
	var forward: String = "right" if str(drone["behavior"]) == "patrol_h" else "down"
	var backward: String = str(OPPOSITE_DIRS[forward])
	var dir_name: String = backward if str(drone["dir"]) == backward else forward
	if _can_enter(_moved(drone["pos"], dir_name)):
		return dir_name
	return str(OPPOSITE_DIRS[dir_name])


## 自機の先頭に近づく向き。差の大きい軸を先に試し、どちらも進めなければ空文字。
func _chase_direction(pos: Vector2i) -> String:
	var diff: Vector2i = body[0] - pos
	var horizontal: String = "" if diff.x == 0 else ("right" if diff.x > 0 else "left")
	var vertical: String = "" if diff.y == 0 else ("down" if diff.y > 0 else "up")
	var order: Array[String] = [horizontal, vertical]
	if absi(diff.y) > absi(diff.x):
		order = [vertical, horizontal]
	for dir_name: String in order:
		if dir_name != "" and _can_enter(_moved(pos, dir_name)):
			return dir_name
	return ""
