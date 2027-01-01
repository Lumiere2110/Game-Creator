class_name FreeDevChallengeRunner
extends RefCounted
## お題の判定。決められたシードごとに、待ち時間なしで最初から動かして条件を確かめる。
## コードの実行は通常のゲームと同じ常駐セッションで行い、制限時間などもそのまま使う。

signal progress(done: int, total: int)
## {ok, passed, results: [{seed, passed, score, ticks, end_reason, drone_directions, error}]}
signal finished(report: Dictionary)

var is_running: bool = false

var _session: GameRunnerSession = null
var _code: String = ""
var _runner_name: String = "python"
var _config: Dictionary = {}
var _goal: Dictionary = {}
var _seeds: Array = []
var _results: Array[Dictionary] = []
var _game: FreeDevGame = null
var _seq: int = 0
var _drone_dirs: Dictionary = {}


## お題の盤面とルールで判定を始める。結果は finished で返る。
func verify(code: String, challenge: Dictionary, genre_cfg: Dictionary, p_runner_name: String = "python") -> bool:
	if is_running:
		return false
	var seeds_var: Variant = challenge.get("seeds")
	var goal_var: Variant = challenge.get("goal")
	var config_var: Variant = challenge.get("config")
	if not (seeds_var is Array and goal_var is Dictionary and config_var is Dictionary):
		return false
	_seeds = seeds_var
	_goal = goal_var
	_config = FreeDevConfig.to_game_config(config_var, genre_cfg)
	if _seeds.is_empty():
		return false
	_code = code
	_runner_name = p_runner_name if p_runner_name != "" else "python"
	_results = []
	is_running = true
	_session = GameRunnerSession.new()
	_session.session_started.connect(_on_started)
	_session.tick_received.connect(_on_tick)
	_start_seed()
	return true


func cancel() -> void:
	is_running = false
	if _session != null:
		_session.stop(true)
		_session = null


func _start_seed() -> void:
	_game = FreeDevGame.new(_config)
	_game.reset(int(_seeds[_results.size()]))
	_seq = 0
	_drone_dirs = {}
	var timing: Dictionary = _config.get("timing", {})
	_session.start(_code, {
		"runner": _runner_name,
		"entry": str(_config.get("entry_function", "update")),
		"init_timeout": float(timing.get("init_timeout_sec", 2.0)),
		"tick_timeout": float(timing.get("tick_timeout_sec", 0.2)),
		"session_timeout": float(timing.get("session_timeout_sec", 300.0)),
		"cpu_limit": float(timing.get("cpu_limit_sec", 30.0)),
		"memory_bytes": int(timing.get("memory_limit_mb", 256)) * 1024 * 1024,
		"actions": SnakeGame.DIRECTIONS,
	})


func _on_started(response: Dictionary) -> void:
	if not is_running:
		return
	if not bool(response.get("ok", false)):
		_finish_seed(response.get("error"))
		return
	_send()


func _send() -> void:
	if not _session.send_tick(_seq, _game.build_state(null)):
		_finish_seed({"name": "RunnerCrash", "message": "ゲームを進められませんでした。"})


func _on_tick(response: Dictionary) -> void:
	if not is_running:
		return
	if not bool(response.get("ok", false)):
		_finish_seed(response.get("error"))
		return
	var before: Array[Vector2i] = _drone_positions()
	_game.drone_actions = FreeDevGame.as_dict(response.get("drone_actions"))
	_game.step(str(response.get("action", "")))
	var after: Array[Vector2i] = _drone_positions()
	for i: int in range(after.size()):
		if before[i] != after[i]:
			_drone_dirs[_game.drones[i]["dir"]] = true
	_seq += 1
	if _game.is_finished() or _goal_met() or _game.tick >= int(_goal.get("max_ticks", 300)):
		_finish_seed(null)
	else:
		_send()


func _drone_positions() -> Array[Vector2i]:
	var result: Array[Vector2i] = []
	for drone: Dictionary in _game.drones:
		result.append(drone["pos"])
	return result


func _goal_met() -> bool:
	return (_game.score >= int(_goal.get("min_score", 0))
		and _game.tick >= int(_goal.get("min_ticks", 0))
		and _drone_dirs.size() >= int(_goal.get("min_drone_directions", 0)))


func _finish_seed(error: Variant) -> void:
	_session.stop(false)
	_results.append({
		"seed": _game.current_seed,
		"passed": error == null and _goal_met(),
		"score": _game.score,
		"ticks": _game.tick,
		"end_reason": _game.end_reason,
		"drone_directions": _drone_dirs.size(),
		"error": error,
	})
	progress.emit(_results.size(), _seeds.size())
	# コードそのものが動かないときは、残りのシードも同じ結果になるので止める
	if error == null and _results.size() < _seeds.size():
		_start_seed()
		return
	is_running = false
	_session = null
	var passed: bool = _results.size() == _seeds.size()
	for result: Dictionary in _results:
		passed = passed and bool(result["passed"])
	finished.emit({"ok": true, "passed": passed, "results": _results})
