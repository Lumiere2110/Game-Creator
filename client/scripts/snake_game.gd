class_name SnakeGame
extends RefCounted
## スネーク系（グリッドアクション）ゲームのルールと状態管理。
## UI に依存しない純粋なロジックとして実装し、乱数の種（seed）を固定して 100% 再現可能にする。

const DIRECTIONS: Array[String] = ["up", "down", "left", "right"]
const DIR_VECTORS: Dictionary = {
	"up": Vector2i(0, -1),
	"down": Vector2i(0, 1),
	"left": Vector2i(-1, 0),
	"right": Vector2i(1, 0),
}
const OPPOSITE_DIRS: Dictionary = {
	"up": "down",
	"down": "up",
	"left": "right",
	"right": "left",
}
const END_REASON_LABELS: Dictionary = {
	"wall": "壁に衝突",
	"obstacle": "障害物に衝突",
	"self": "自分の体に衝突",
	"drone": "ドローンに接触",
	"max_ticks": "最大ティック到達",
	"clear": "盤面クリア",
	"stopped": "停止",
	"error": "エラーで停止",
}
const MAX_INPUT_QUEUE := 2

var width: int = 20
var height: int = 15
var initial_head: Vector2i = Vector2i(10, 7)
var initial_direction: String = "right"
var initial_length: int = 3
var allow_reverse: bool = false
var points_per_target: int = 10
var max_ticks: int = 2000
var default_seed: int = 42
var initial_obstacles: Array[Vector2i] = []
var initial_body: Array[Vector2i] = []
var scripted_targets: Array[Vector2i] = []
var use_scripted_targets: bool = false

var rng: RandomNumberGenerator = RandomNumberGenerator.new()
var current_seed: int = 42
var tick: int = 0
var score: int = 0
var direction: String = "right"
var body: Array[Vector2i] = []
var target: Vector2i = Vector2i(-1, -1)
var has_target: bool = false
var obstacles: Array[Vector2i] = []
var status: String = "ready"  # ready / running / gameover / clear / stopped / error
var end_reason: String = ""
var collision_pos: Vector2i = Vector2i(-1, -1)
var has_collision: bool = false
var input_queue: Array[String] = []
var last_input: Variant = null
var _scripted_target_index: int = 0


func _init(cfg: Dictionary = {}) -> void:
	configure(cfg)
	reset(default_seed)


## content/genres/snake/config.json の内容から盤面とルールを設定する。
func configure(cfg: Dictionary) -> void:
	width = 20
	height = 15
	initial_head = Vector2i(10, 7)
	initial_direction = "right"
	initial_length = 3
	allow_reverse = false
	points_per_target = 10
	max_ticks = 2000
	default_seed = 42
	initial_obstacles.clear()
	initial_body.clear()
	scripted_targets.clear()
	use_scripted_targets = false
	_scripted_target_index = 0

	if cfg.is_empty():
		return

	var board_var: Variant = cfg.get("board")
	if board_var is Dictionary:
		var board: Dictionary = board_var
		width = maxi(2, int(board.get("width", width)))
		height = maxi(2, int(board.get("height", height)))
		var head_var: Variant = board.get("initial_head")
		if head_var is Array:
			var head_arr: Array = head_var
			if head_arr.size() >= 2:
				initial_head = Vector2i(int(head_arr[0]), int(head_arr[1]))
		var dir_text: String = str(board.get("initial_direction", initial_direction))
		if dir_text in DIRECTIONS:
			initial_direction = dir_text
		initial_length = maxi(1, int(board.get("initial_length", initial_length)))
		var obs_var: Variant = board.get("obstacles")
		if obs_var is Array:
			var obs_arr: Array = obs_var
			for item_var: Variant in obs_arr:
				if item_var is Array:
					var cell_arr: Array = item_var
					if cell_arr.size() >= 2:
						initial_obstacles.append(Vector2i(int(cell_arr[0]), int(cell_arr[1])))

	var rules_var: Variant = cfg.get("rules")
	if rules_var is Dictionary:
		var rules: Dictionary = rules_var
		allow_reverse = bool(rules.get("allow_reverse", allow_reverse))
		points_per_target = int(rules.get("points_per_target", points_per_target))
		max_ticks = maxi(1, int(rules.get("max_ticks", max_ticks)))

	var initial_var: Variant = cfg.get("initial")
	if initial_var is Dictionary:
		var initial_dict: Dictionary = initial_var
		var init_dir_text: String = str(initial_dict.get("direction", initial_direction))
		if init_dir_text in DIRECTIONS:
			initial_direction = init_dir_text
		var init_body_var: Variant = initial_dict.get("body")
		if init_body_var is Array:
			var init_body_arr: Array = init_body_var
			for cell_var: Variant in init_body_arr:
				if cell_var is Array:
					var cell_arr: Array = cell_var
					if cell_arr.size() >= 2:
						initial_body.append(Vector2i(int(cell_arr[0]), int(cell_arr[1])))

	var targets_var: Variant = cfg.get("targets")
	if targets_var is Array:
		var targets_arr: Array = targets_var
		use_scripted_targets = true
		for target_item_var: Variant in targets_arr:
			if target_item_var is Array:
				var target_cell: Array = target_item_var
				if target_cell.size() >= 2:
					scripted_targets.append(Vector2i(int(target_cell[0]), int(target_cell[1])))

	if cfg.has("default_seed"):
		default_seed = int(cfg.get("default_seed", default_seed))


## 固定ターゲット列を設定する。空配列を渡すと「目標なし（使い切り）」の固定モードになる。
func set_scripted_targets(targets: Array[Vector2i]) -> void:
	scripted_targets = targets.duplicate()
	use_scripted_targets = true
	_scripted_target_index = 0


## 固定ターゲット列を解除して乱数スポーンへ戻す。
func clear_scripted_targets() -> void:
	scripted_targets.clear()
	use_scripted_targets = false
	_scripted_target_index = 0


## 乱数の種を固定して盤面を初期状態に戻す。
func reset(seed_value: Variant = null) -> void:
	current_seed = int(seed_value) if seed_value != null else default_seed
	rng = RandomNumberGenerator.new()
	rng.seed = current_seed

	tick = 0
	score = 0
	direction = initial_direction
	status = "ready"
	end_reason = ""
	collision_pos = Vector2i(-1, -1)
	has_collision = false
	input_queue.clear()
	last_input = null
	obstacles = initial_obstacles.duplicate()
	_scripted_target_index = 0

	body.clear()
	if not initial_body.is_empty():
		body = initial_body.duplicate()
	else:
		var dir_vec_var: Variant = DIR_VECTORS.get(initial_direction, Vector2i(1, 0))
		var dir_vec: Vector2i = dir_vec_var if dir_vec_var is Vector2i else Vector2i(1, 0)
		for i: int in range(initial_length):
			body.append(initial_head - dir_vec * i)

	if not _spawn_target():
		status = "clear"
		end_reason = "clear"


## 空きマスを (y, x) の昇順で集めて目標を配置する。空きマスがなければ false（盤面クリア）。
## 固定ターゲット列（scripted_targets）が有効なときは先頭から順に使い、使い切ったら目標なし（has_target=false）で true。
func _spawn_target() -> bool:
	var occupied: Dictionary = {}
	for cell: Vector2i in body:
		occupied[cell] = true
	for obs: Vector2i in obstacles:
		occupied[obs] = true

	var empty_cells: Array[Vector2i] = []
	for y: int in range(height):
		for x: int in range(width):
			var pos := Vector2i(x, y)
			if not occupied.has(pos):
				empty_cells.append(pos)

	if empty_cells.is_empty():
		has_target = false
		target = Vector2i(-1, -1)
		return false

	if use_scripted_targets or not scripted_targets.is_empty():
		while _scripted_target_index < scripted_targets.size():
			var next_pos: Vector2i = scripted_targets[_scripted_target_index]
			_scripted_target_index += 1
			if (next_pos.x >= 0 and next_pos.x < width
					and next_pos.y >= 0 and next_pos.y < height
					and not occupied.has(next_pos)):
				target = next_pos
				has_target = true
				return true
		has_target = false
		target = Vector2i(-1, -1)
		return true

	var index: int = rng.randi_range(0, empty_cells.size() - 1)
	target = empty_cells[index]
	has_target = true
	return true


## 方向キー入力を最大 2 件までキューに積む。
func queue_input(dir_name: String) -> void:
	if not (dir_name in DIRECTIONS):
		return
	if input_queue.size() < MAX_INPUT_QUEUE:
		input_queue.append(dir_name)


## キューの先頭から入力を 1 件取り出す。空なら null。
func consume_input() -> Variant:
	if input_queue.is_empty():
		last_input = null
		return null
	var next_inp: String = input_queue[0]
	input_queue.remove_at(0)
	last_input = next_inp
	return next_inp


## 今の速さでの1ティックの間隔（ミリ秒）。標準のゲームでは変わらない。
func effective_tick_ms(base_ms: int) -> int:
	return base_ms


func is_active() -> bool:
	return status == "ready" or status == "running"


func is_finished() -> bool:
	return status == "gameover" or status == "clear" or status == "stopped" or status == "error"


func get_head() -> Vector2i:
	return body[0] if not body.is_empty() else Vector2i(0, 0)


func end_reason_label() -> String:
	return str(END_REASON_LABELS.get(end_reason, end_reason))


## ランナーへ渡す state 辞書（JSON 化可能な配列形式）を作る。
func build_state(input_value: Variant = null) -> Dictionary:
	var head_pos: Vector2i = get_head()
	var body_arr: Array = []
	for cell: Vector2i in body:
		body_arr.append([cell.x, cell.y])
	var obs_arr: Array = []
	for obs: Vector2i in obstacles:
		obs_arr.append([obs.x, obs.y])
	var target_arr: Array = [target.x, target.y] if has_target else [0, 0]
	return {
		"width": width,
		"height": height,
		"tick": tick,
		"score": score,
		"direction": direction,
		"head": [head_pos.x, head_pos.y],
		"body": body_arr,
		"target": target_arr,
		"obstacles": obs_arr,
		"input": input_value,
	}


## エラー時のデバッグ出力用に state の要約文字列を作る。
static func format_state_summary(state_dict: Dictionary) -> String:
	if state_dict.is_empty():
		return ""
	var tick_num: int = int(state_dict.get("tick", 0))
	var head_var: Variant = state_dict.get("head", [0, 0])
	var head_x: int = 0
	var head_y: int = 0
	if head_var is Array:
		var head_arr: Array = head_var
		if head_arr.size() >= 2:
			head_x = int(head_arr[0])
			head_y = int(head_arr[1])
	var target_var: Variant = state_dict.get("target", [0, 0])
	var target_x: int = 0
	var target_y: int = 0
	if target_var is Array:
		var target_arr: Array = target_var
		if target_arr.size() >= 2:
			target_x = int(target_arr[0])
			target_y = int(target_arr[1])
	var dir_str: String = str(state_dict.get("direction", ""))
	var inp_var: Variant = state_dict.get("input")
	var inp_text: String = "None" if inp_var == null else "'%s'" % str(inp_var)
	return "%d ティック目：head=(%d, %d), dir='%s', target=(%d, %d), input=%s" % [
		tick_num, head_x, head_y, dir_str, target_x, target_y, inp_text
	]


## 1 ティック進める。戻り値：{ok, status, end_reason, grew}
func step(action: String) -> Dictionary:
	if is_finished():
		return {"ok": false, "status": status, "end_reason": end_reason, "grew": false}
	if not (action in DIRECTIONS):
		return {"ok": false, "status": status, "end_reason": "invalid_action", "grew": false}

	status = "running"

	# 1. 逆走判定
	var next_dir: String = action
	if not allow_reverse and body.size() >= 2 and str(OPPOSITE_DIRS.get(direction, "")) == action:
		next_dir = direction

	# 2. 移動先計算
	var delta_var: Variant = DIR_VECTORS.get(next_dir, Vector2i(0, 0))
	var delta_vec: Vector2i = delta_var if delta_var is Vector2i else Vector2i(0, 0)
	var next_head: Vector2i = body[0] + delta_vec

	# 3. ターゲット獲得判定
	var will_grow: bool = has_target and next_head == target

	# 4. 衝突判定（壁 → 障害物 → 自己衝突）
	if next_head.x < 0 or next_head.x >= width or next_head.y < 0 or next_head.y >= height:
		status = "gameover"
		end_reason = "wall"
		collision_pos = next_head
		has_collision = true
		return {"ok": true, "status": status, "end_reason": end_reason, "grew": false}

	if obstacles.has(next_head):
		status = "gameover"
		end_reason = "obstacle"
		collision_pos = next_head
		has_collision = true
		return {"ok": true, "status": status, "end_reason": end_reason, "grew": false}

	var check_end: int = body.size() if will_grow else maxi(body.size() - 1, 0)
	for i: int in range(check_end):
		if body[i] == next_head:
			status = "gameover"
			end_reason = "self"
			collision_pos = next_head
			has_collision = true
			return {"ok": true, "status": status, "end_reason": end_reason, "grew": false}

	# 5. 状態更新
	direction = next_dir
	body.push_front(next_head)
	if will_grow:
		score += points_per_target
		if not _spawn_target():
			tick += 1
			status = "clear"
			end_reason = "clear"
			return {"ok": true, "status": status, "end_reason": end_reason, "grew": true}
	else:
		body.pop_back()

	tick += 1
	if tick >= max_ticks:
		status = "gameover"
		end_reason = "max_ticks"

	return {"ok": true, "status": status, "end_reason": end_reason, "grew": will_grow}
