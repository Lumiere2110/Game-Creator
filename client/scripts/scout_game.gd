class_name ScoutGame
extends GridGame
## セクター探索（scout）のルールと状態管理。UI に依存しない。
## runners/python/scout_sim.py と同じルールで、tests/fixtures/scout_rules_golden.json で一致を確かめる。
## ルールの数値は content/genres/scout/config.json だけに置き、ここには書かない。

const DIRECTIONS: Array[String] = ["up", "down", "left", "right"]
const ACTIONS: Array[String] = ["up", "down", "left", "right", "wait", "pulse"]
const DIR_VECTORS: Dictionary = {
	"up": Vector2i(0, -1),
	"down": Vector2i(0, 1),
	"left": Vector2i(-1, 0),
	"right": Vector2i(1, 0),
}
const END_REASON_LABELS: Dictionary = {
	"captured": "ドローンに捕まった",
	"energy_empty": "エネルギー切れ",
	"max_ticks": "最大ティック到達",
	"escaped": "脱出成功",
	"stopped": "停止",
	"error": "エラーで停止",
}
const STATE_RULES: Array[String] = [
	"pulse_cost", "pulse_radius", "pulse_cooldown_ticks", "pulse_stun_ticks", "wait_recover", "bump_cost", "hazard_wait_cost",
]


class Drone:
	extends RefCounted
	var id: String = ""
	var pos: Vector2i = Vector2i.ZERO
	var dir: String = "right"
	var state: String = "patrol"  # patrol / alert / stunned
	var stun_ticks: int = 0
	var alert_ticks: int = 0
	var vision_range: int = 0
	var route: Array[Vector2i] = []
	var route_index: int = 0


class Cache:
	extends RefCounted
	var pos: Vector2i = Vector2i.ZERO
	var kind: String = "stable"  # stable / unstable
	var energy: int = 0
	var penalty: int = 0
	var success_prob: float = 1.0


var board: Dictionary = {}
var rules: Dictionary = {}
var terrain: Array[String] = []
var exit_pos: Vector2i = Vector2i.ZERO
var scripted_rolls: Array[float] = []

var pos: Vector2i = Vector2i.ZERO
var energy: int = 0
var max_energy: int = 0
var pulse_cooldown: int = 0
var cores: Array[Vector2i] = []
var caches: Array[Cache] = []
var drones: Array[Drone] = []
var _roll_index: int = 0


## cfg は config.json の内容。board_override と rules_override は項目ごとに上書きする。
func _init(cfg: Dictionary, board_override: Dictionary = {}, rules_override: Dictionary = {}) -> void:
	var base_board: Dictionary = cfg["board"]
	var base_rules: Dictionary = cfg["rules"]
	board = base_board.merged(board_override, true)
	rules = base_rules.merged(rules_override, true)
	var rows: Array = board["terrain"]
	for row: Variant in rows:
		terrain.append(str(row))
	height = terrain.size()
	width = terrain[0].length()
	exit_pos = _cell(board["exit"])
	default_seed = int(cfg.get("default_seed", 42))
	reset()


func reset(seed_value: Variant = null) -> void:
	current_seed = default_seed if seed_value == null else int(seed_value)
	rng.seed = current_seed
	input_queue.clear()
	last_input = null
	_roll_index = 0
	tick = 0
	score = 0
	status = "ready"
	end_reason = ""
	pos = _cell(board["initial_pos"])
	max_energy = _rule("max_energy")
	energy = mini(max_energy, _rule("initial_energy"))
	pulse_cooldown = 0
	cores.clear()
	var core_list: Array = board.get("cores", [])
	for core_var: Variant in core_list:
		cores.append(_cell(core_var))
	caches.clear()
	var cache_list: Array = board.get("caches", [])
	for cache_var: Variant in cache_list:
		var cache_dict: Dictionary = cache_var
		var cache := Cache.new()
		cache.pos = _cell(cache_dict["pos"])
		cache.kind = str(cache_dict["kind"])
		cache.energy = int(cache_dict["energy"])
		cache.penalty = int(cache_dict.get("penalty", 0))
		cache.success_prob = float(cache_dict.get("success_prob", 1.0))
		caches.append(cache)
	drones.clear()
	var drone_list: Array = board.get("drones", [])
	for drone_var: Variant in drone_list:
		var drone_dict: Dictionary = drone_var
		var drone := Drone.new()
		drone.id = str(drone_dict["id"])
		drone.dir = str(drone_dict["dir"])
		drone.vision_range = int(drone_dict["vision_range"])
		var route: Array = drone_dict["route"]
		for cell_var: Variant in route:
			drone.route.append(_cell(cell_var))
		drone.pos = drone.route[0]
		drones.append(drone)


static func _cell(raw: Variant) -> Vector2i:
	var pair: Array = raw
	return Vector2i(int(pair[0]), int(pair[1]))


static func _distance(a: Vector2i, b: Vector2i) -> int:
	return absi(a.x - b.x) + absi(a.y - b.y)


static func _next(cell: Vector2i, direction: String) -> Vector2i:
	var offset: Vector2i = DIR_VECTORS[direction]
	return cell + offset


func _rule(key: String) -> int:
	return int(rules[key])


func get_phase() -> String:
	return "extract" if cores.is_empty() else "collect"


func tile_at(cell: Vector2i) -> String:
	if cell.x < 0 or cell.x >= width or cell.y < 0 or cell.y >= height:
		return "#"
	return terrain[cell.y][cell.x]


func is_open(cell: Vector2i) -> bool:
	return tile_at(cell) != "#"


## ドローンが見つけられるマス（隣の4マスと、正面の壁までのマス）。スタン中は使わない。
func vision_cells(drone: Drone) -> Array[Vector2i]:
	var cells: Array[Vector2i] = []
	for direction: String in DIRECTIONS:
		var near: Vector2i = _next(drone.pos, direction)
		if is_open(near):
			cells.append(near)
	var offset: Vector2i = DIR_VECTORS[drone.dir]
	for distance: int in range(1, drone.vision_range + 1):
		var cell: Vector2i = drone.pos + offset * distance
		if not is_open(cell):
			break
		if cell not in cells:
			cells.append(cell)
	return cells


## ランナーへ渡す state 辞書を作る。
func build_state(input_value: Variant = null) -> Dictionary:
	var core_list: Array = []
	for core: Vector2i in cores:
		core_list.append([core.x, core.y])
	var cache_list: Array = []
	for cache: Cache in caches:
		cache_list.append({
			"pos": [cache.pos.x, cache.pos.y], "kind": cache.kind, "energy": cache.energy,
			"penalty": cache.penalty, "success_prob": cache.success_prob,
		})
	var drone_list: Array = []
	for drone: Drone in drones:
		drone_list.append({
			"id": drone.id, "pos": [drone.pos.x, drone.pos.y], "dir": drone.dir, "state": drone.state,
			"stun_ticks": drone.stun_ticks, "alert_ticks": drone.alert_ticks, "vision_range": drone.vision_range,
		})
	# JSON から読んだ数は小数になっているので、整数に直して渡す
	var costs: Dictionary = {}
	var raw_costs: Dictionary = rules["terrain_costs"]
	for tile: Variant in raw_costs:
		costs[str(tile)] = int(raw_costs[tile])
	var state_rules: Dictionary = {}
	for key: String in STATE_RULES:
		state_rules[key] = _rule(key)
	return {
		"width": width, "height": height, "tick": tick, "score": score, "phase": get_phase(),
		"player": {"pos": [pos.x, pos.y], "energy": energy, "max_energy": max_energy, "pulse_cooldown": pulse_cooldown},
		"terrain": terrain.duplicate(), "terrain_costs": costs, "cores": core_list,
		"exit": [exit_pos.x, exit_pos.y], "caches": cache_list, "drones": drone_list,
		"rules": state_rules, "input": input_value,
	}


## ゴールデンテストで比べる現在の状態。
func snapshot() -> Dictionary:
	var drone_list: Array = []
	for drone: Drone in drones:
		drone_list.append([drone.pos.x, drone.pos.y, drone.dir, drone.state, drone.stun_ticks, drone.alert_ticks])
	return {
		"pos": [pos.x, pos.y], "energy": energy, "cooldown": pulse_cooldown, "score": score, "tick": tick,
		"phase": get_phase(), "status": status, "end_reason": end_reason,
		"cores": cores.size(), "caches": caches.size(), "drones": drone_list,
	}


## 1ティック進める。処理の順番は scout_sim.py の先頭に書いたものと同じ。
func step(action: String) -> Dictionary:
	if is_finished():
		return {"ok": false, "status": status, "end_reason": end_reason}
	if action not in ACTIONS:
		return {"ok": false, "status": status, "end_reason": "invalid_action"}
	status = "running"
	var pulsed: bool = _act(action)
	for drone: Drone in drones:
		if drone.state != "stunned" and drone.pos == pos:
			return _finish("gameover", "captured")
	_collect()
	if cores.is_empty() and pos == exit_pos:
		energy = maxi(0, energy)
		score += energy * _rule("energy_bonus_per_point")
		return _finish("clear", "escaped")
	for drone: Drone in drones:
		if drone.state == "stunned":
			continue
		_move_drone(drone)
		if drone.pos == pos:
			return _finish("gameover", "captured")
		_look(drone)
	if not pulsed:
		pulse_cooldown = maxi(0, pulse_cooldown - 1)
	for drone: Drone in drones:
		if drone.state == "stunned" and not (pulsed and drone.stun_ticks == _rule("pulse_stun_ticks")):
			drone.stun_ticks -= 1
			if drone.stun_ticks <= 0:
				drone.stun_ticks = 0
				drone.state = "patrol"
	if energy <= 0:
		return _finish("gameover", "energy_empty")
	if tick + 1 >= _rule("max_ticks"):
		return _finish("gameover", "max_ticks")
	tick += 1
	return {"ok": true, "status": status, "end_reason": end_reason}


func _finish(new_status: String, reason: String) -> Dictionary:
	tick += 1
	energy = maxi(0, energy)
	status = new_status
	end_reason = reason
	return {"ok": true, "status": status, "end_reason": end_reason}


## スカウトを動かす。パルスを発動したら true。
func _act(action: String) -> bool:
	if action == "wait":
		var tile: String = tile_at(pos)
		if tile == ".":
			energy = mini(max_energy, energy + _rule("wait_recover"))
		elif tile == "!":
			energy -= _rule("hazard_wait_cost")
		return false
	if action == "pulse":
		if pulse_cooldown > 0 or energy < _rule("pulse_cost"):
			energy -= _rule("failed_pulse_cost")
			return false
		energy -= _rule("pulse_cost")
		pulse_cooldown = _rule("pulse_cooldown_ticks")
		for drone: Drone in drones:
			if _distance(drone.pos, pos) <= _rule("pulse_radius"):
				drone.state = "stunned"
				drone.stun_ticks = _rule("pulse_stun_ticks")
				drone.alert_ticks = 0
		return true
	var cell: Vector2i = _next(pos, action)
	if is_open(cell):
		pos = cell
		var costs: Dictionary = rules["terrain_costs"]
		energy -= int(costs[tile_at(cell)])
	else:
		energy -= _rule("bump_cost")
	return false


func _collect() -> void:
	if pos in cores:
		cores.erase(pos)
		score += _rule("points_per_core")
	for cache: Cache in caches:
		if cache.pos != pos:
			continue
		caches.erase(cache)
		if cache.kind == "unstable" and _roll() >= cache.success_prob:
			energy -= cache.penalty
		else:
			energy = mini(max_energy, energy + cache.energy)
		break


func _roll() -> float:
	if _roll_index < scripted_rolls.size():
		_roll_index += 1
		return scripted_rolls[_roll_index - 1]
	return rng.randf()


func _move_drone(drone: Drone) -> void:
	if drone.state == "alert":
		for direction: String in DIRECTIONS:
			var cell: Vector2i = _next(drone.pos, direction)
			if is_open(cell) and _distance(cell, pos) < _distance(drone.pos, pos) and not _occupied(cell, drone):
				drone.pos = cell
				drone.dir = direction
				return
		return
	var goal_index: int = (drone.route_index + 1) % drone.route.size()
	# 巡回路から離れていても（追跡のあとなど）、次の地点へ1マスずつ歩いて戻る
	var step_dir: String = first_step(drone.pos, drone.route[goal_index])
	if step_dir != "" and not _occupied(_next(drone.pos, step_dir), drone):
		drone.pos = _next(drone.pos, step_dir)
		drone.dir = step_dir
	if drone.pos == drone.route[goal_index]:
		drone.route_index = goal_index


func _occupied(cell: Vector2i, except: Drone) -> bool:
	for drone: Drone in drones:
		if drone != except and drone.pos == cell:
			return true
	return false


## start から goal への最短路の最初の向き。同じ長さなら上・下・左・右の順。同じマスか、行けなければ ""。
func first_step(start: Vector2i, goal: Vector2i) -> String:
	if start == goal:
		return ""
	var distance: Dictionary = {goal: 0}
	var queue: Array[Vector2i] = [goal]
	var head: int = 0
	while head < queue.size() and not distance.has(start):
		var cell: Vector2i = queue[head]
		head += 1
		for direction: String in DIRECTIONS:
			var near: Vector2i = _next(cell, direction)
			if is_open(near) and not distance.has(near):
				distance[near] = int(distance[cell]) + 1
				queue.append(near)
	if not distance.has(start):
		return ""
	for direction: String in DIRECTIONS:
		if int(distance.get(_next(start, direction), -1)) == int(distance[start]) - 1:
			return direction
	return ""


func _look(drone: Drone) -> void:
	if pos in vision_cells(drone):
		drone.state = "alert"
		drone.alert_ticks = _rule("alert_duration")
	elif drone.state == "alert":
		drone.alert_ticks -= 1
		if drone.alert_ticks <= 0:
			drone.alert_ticks = 0
			drone.state = "patrol"


func get_actions() -> Array[String]:
	return ACTIONS


func action_for_key(keycode: Key) -> String:
	match keycode:
		KEY_SPACE:
			return "wait"
		KEY_E:
			return "pulse"
	return super.action_for_key(keycode)


func hud_text() -> String:
	return "エネルギー %d/%d　残りコア %d　パルス %s" % [
		energy, max_energy, cores.size(), "使える" if pulse_cooldown == 0 else "あと%d" % pulse_cooldown,
	]


func hint_text() -> String:
	return "盤面クリック（または Alt+G）後、矢印キー／WASD で移動、Space で待機、E でパルス。◆ コア　＋ 補給　？ 不安定な補給　＝ 高重力　！ 高負荷"


func summarize_state(state: Dictionary) -> String:
	if state.is_empty():
		return ""
	var player: Dictionary = state["player"]
	var spot: Array = player["pos"]
	return "%d ティック目：pos=(%d, %d), energy=%d, phase='%s', input=%s" % [
		state["tick"], spot[0], spot[1], player["energy"], state["phase"],
		"None" if state["input"] == null else "'%s'" % state["input"],
	]
