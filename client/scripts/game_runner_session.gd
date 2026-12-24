class_name GameRunnerSession
extends RefCounted
## 常駐 Python ランナー（runner.py --session）と NDJSON で双方向通信するセッション管理。
##
## - パイプ（stdio / stderr）に触るのは専用 I/O スレッドだけにする。
## - パイプの close() は必ず thread.wait_to_finish() の後に行う。
## - OS.execute_with_pipe の送受信は内部クラス _PipeTransport に小さく分離し、
##   プラットフォーム固有の挙動問題があれば差し替えやすくしている。

signal session_started(response: Dictionary)
signal tick_received(response: Dictionary)
signal session_closed(reason: String)

const PROTOCOL := 1
const QUIT_GRACE_MSEC := 300
const KILL_WAIT_MSEC := 100
const INIT_WATCHDOG_EXTRA_SEC := 2.0
const TICK_WATCHDOG_EXTRA_SEC := 1.5
const USE_BLOCKING_PIPE := false

var python_path: String = ""
var runner_dir: String = ""

var _mutex: Mutex = Mutex.new()
var _thread: Thread = null
var _transport: _PipeTransport = null
var _generation: int = 0
var _pid: int = -1
var _code_file_path: String = ""

var _stop_requested: bool = false
var _force_kill_requested: bool = false
var _is_active: bool = false
var _is_ready: bool = false
var _in_flight: bool = false
var _has_pending_request: bool = false
var _pending_request: Dictionary = {}


## 低レベルなパイプ送受信だけを担当するトランスポート。
## open / write_line / poll_read_line / drain_stderr は専用スレッドのみから呼ぶ。
## close_pipes は必ず thread.wait_to_finish() の後にメインスレッドから呼ぶ。
class _PipeTransport extends RefCounted:
	const READ_PENDING := 0
	const READ_LINE := 1
	const READ_OVERFLOW := 2
	const READ_EOF := 3

	const MAX_LINE_BYTES := 512 * 1024
	const MAX_STDERR_BYTES := 4096
	const READ_CHUNK_BYTES := 4096
	const WRITE_CHUNK_BYTES := 1024

	var _stdio: FileAccess = null
	var _stderr: FileAccess = null
	var _pid: int = -1
	var _read_buf: PackedByteArray = PackedByteArray()
	var _stderr_buf: PackedByteArray = PackedByteArray()

	func open(p_python: String, p_args: PackedStringArray, p_blocking: bool) -> bool:
		var pipe_info: Dictionary = OS.execute_with_pipe(p_python, p_args, p_blocking)
		if pipe_info.is_empty():
			return false
		var stdio_var: Variant = pipe_info.get("stdio")
		var stderr_var: Variant = pipe_info.get("stderr")
		if not (stdio_var is FileAccess):
			return false
		_stdio = stdio_var
		_stderr = stderr_var if stderr_var is FileAccess else null
		_pid = int(pipe_info.get("pid", -1))
		if _pid <= 0:
			close_pipes()
			return false
		return true

	func get_pid() -> int:
		return _pid

	func is_alive() -> bool:
		return _pid > 0 and OS.is_process_running(_pid)

	func write_line(json_text: String) -> bool:
		if _stdio == null or not _stdio.is_open():
			return false
		var payload: PackedByteArray = (json_text + "\n").to_utf8_buffer()
		var total: int = payload.size()
		var offset: int = 0
		while offset < total:
			if not is_alive():
				return false
			var end_pos: int = mini(offset + WRITE_CHUNK_BYTES, total)
			var piece: PackedByteArray = payload.slice(offset, end_pos)
			_stdio.store_buffer(piece)
			offset = end_pos
		_stdio.flush()
		return true

	func drain_stderr() -> void:
		if _stderr == null or not _stderr.is_open():
			return
		for _i: int in range(4):
			var chunk: PackedByteArray = _stderr.get_buffer(READ_CHUNK_BYTES)
			if chunk.is_empty():
				break
			_stderr_buf.append_array(chunk)
			if _stderr_buf.size() > MAX_STDERR_BYTES:
				_stderr_buf = _stderr_buf.slice(_stderr_buf.size() - MAX_STDERR_BYTES)

	func get_stderr_tail() -> String:
		if _stderr_buf.is_empty():
			return ""
		return _stderr_buf.get_string_from_utf8()

	func poll_read_line(out_line: Dictionary) -> int:
		var extracted: int = _try_extract_line(out_line)
		if extracted != READ_PENDING:
			return extracted

		drain_stderr()
		if _stdio == null or not _stdio.is_open():
			return READ_EOF

		var chunk: PackedByteArray = _stdio.get_buffer(READ_CHUNK_BYTES)
		if not chunk.is_empty():
			_read_buf.append_array(chunk)
			return _try_extract_line(out_line)

		if not is_alive():
			# プロセス終了直前に書き込まれた残りバイトを吸い上げる
			for _j: int in range(16):
				var tail: PackedByteArray = _stdio.get_buffer(READ_CHUNK_BYTES)
				if tail.is_empty():
					break
				_read_buf.append_array(tail)
				if _read_buf.size() > MAX_LINE_BYTES:
					return READ_OVERFLOW
			drain_stderr()
			var final_check: int = _try_extract_line(out_line)
			if final_check != READ_PENDING:
				return final_check
			return READ_EOF

		return READ_PENDING

	func _try_extract_line(out_line: Dictionary) -> int:
		var nl_idx: int = _read_buf.find(10)  # 0x0A ('\n')
		if nl_idx >= 0:
			if nl_idx > MAX_LINE_BYTES:
				return READ_OVERFLOW
			var line_end: int = nl_idx
			if line_end > 0 and _read_buf[line_end - 1] == 13:  # 0x0D ('\r')
				line_end -= 1
			var line_bytes: PackedByteArray = _read_buf.slice(0, line_end)
			_read_buf = _read_buf.slice(nl_idx + 1)
			out_line["text"] = line_bytes.get_string_from_utf8()
			return READ_LINE
		if _read_buf.size() > MAX_LINE_BYTES:
			return READ_OVERFLOW
		return READ_PENDING

	func kill_process() -> void:
		if _pid > 0 and OS.is_process_running(_pid):
			OS.kill(_pid)

	## 必ず thread.wait_to_finish() の後にメインスレッドから呼ぶこと。
	func close_pipes() -> void:
		if _stdio != null:
			if _stdio.is_open():
				_stdio.close()
			_stdio = null
		if _stderr != null:
			if _stderr.is_open():
				_stderr.close()
			_stderr = null
		_read_buf.clear()
		_stderr_buf.clear()


func _init() -> void:
	python_path = RunnerClient.find_python()
	runner_dir = RunnerClient.find_runner_dir()


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE:
		if _thread != null or _transport != null:
			stop(true)


func is_active() -> bool:
	_mutex.lock()
	var active: bool = _is_active
	_mutex.unlock()
	return active


func is_ready() -> bool:
	_mutex.lock()
	var ready_flag: bool = _is_ready
	_mutex.unlock()
	return ready_flag


func is_in_flight() -> bool:
	_mutex.lock()
	var busy: bool = _in_flight
	_mutex.unlock()
	return busy


func get_pid() -> int:
	_mutex.lock()
	var pid_copy: int = _pid
	_mutex.unlock()
	return pid_copy


func is_process_alive() -> bool:
	var pid_copy: int = get_pid()
	return pid_copy > 0 and OS.is_process_running(pid_copy)


## 常駐セッションを開始し、init リクエストを送る。結果は session_started シグナルで返る。
func start(code: String, options: Dictionary = {}) -> bool:
	if _thread != null or is_active():
		stop(true)

	_generation += 1
	var gen: int = _generation

	if runner_dir == "":
		var not_found: Dictionary = _make_response("init", -1,
			_make_error("crash", "RunnerNotFound", "実行ランナー（runners フォルダ）が見つかりません。"))
		_emit_started.call_deferred(gen, not_found)
		return false

	var work_dir: String = OS.get_user_data_dir().path_join("runner")
	DirAccess.make_dir_recursive_absolute(work_dir)
	var stamp: String = "%d_%d" % [Time.get_ticks_usec(), randi()]
	var code_path: String = work_dir.path_join("session_%s.py" % stamp)
	var file: FileAccess = FileAccess.open(code_path, FileAccess.WRITE)
	if file == null:
		var write_err: Dictionary = _make_response("init", -1,
			_make_error("crash", "RunnerCrash",
				"コードの一時ファイルを書けませんでした：%s" % error_string(FileAccess.get_open_error())))
		_emit_started.call_deferred(gen, write_err)
		return false
	file.store_string(code)
	file.close()

	var init_timeout: float = float(options.get("init_timeout", 2.0))
	var tick_timeout: float = float(options.get("tick_timeout", 0.2))
	var session_timeout: float = float(options.get("session_timeout", 300.0))
	var cpu_limit: float = float(options.get("cpu_limit", 30.0))
	var memory_bytes: int = int(options.get("memory_bytes", 256 * 1024 * 1024))
	var entry_name: String = str(options.get("entry", "update"))

	var init_req: Dictionary = {
		"protocol": PROTOCOL,
		"op": "init",
		"entry": entry_name,
		"code_file": code_path,
		"init_timeout": init_timeout,
		"tick_timeout": tick_timeout,
		"session_timeout": session_timeout,
		"cpu_limit": cpu_limit,
		"memory_bytes": memory_bytes,
	}

	var args := PackedStringArray([
		"-I", "-B", "-u", "-X", "utf8",
		runner_dir.path_join("python/runner.py"),
		"--session",
	])

	var init_watchdog_msec: int = maxi(1000, int((init_timeout + INIT_WATCHDOG_EXTRA_SEC) * 1000.0))
	var tick_watchdog_msec: int = maxi(500, int((tick_timeout + TICK_WATCHDOG_EXTRA_SEC) * 1000.0))

	_mutex.lock()
	_stop_requested = false
	_force_kill_requested = false
	_is_active = true
	_is_ready = false
	_in_flight = true
	_has_pending_request = false
	_pending_request = {}
	_pid = -1
	_mutex.unlock()

	_code_file_path = code_path
	_transport = _PipeTransport.new()
	_thread = Thread.new()
	var start_err: Error = _thread.start(
		_io_thread_main.bind(gen, python_path, args, init_req, init_watchdog_msec, tick_watchdog_msec)
	)
	if start_err != OK:
		_thread = null
		_cleanup_resources()
		var thread_err: Dictionary = _make_response("init", -1,
			_make_error("crash", "RunnerCrash", "通信スレッドを開始できませんでした。"))
		_emit_started.call_deferred(gen, thread_err)
		return false
	return true


## 1 ティックの実行依頼を送る（前ティック完了後のみ受け付ける）。結果は tick_received で返る。
func send_tick(seq: int, state: Dictionary) -> bool:
	_mutex.lock()
	if not _is_active or not _is_ready or _in_flight or _stop_requested:
		_mutex.unlock()
		return false
	_pending_request = {
		"protocol": PROTOCOL,
		"op": "tick",
		"seq": seq,
		"state": state,
	}
	_has_pending_request = true
	_in_flight = true
	_mutex.unlock()
	return true


## セッションを停止し、スレッド回収・プロセス終了確認・パイプ close・一時ファイル削除まで完了させる。
func stop(force_kill: bool = false) -> void:
	_mutex.lock()
	var was_active: bool = _is_active
	_stop_requested = true
	if force_kill:
		_force_kill_requested = true
	var pid_copy: int = _pid
	_mutex.unlock()

	if force_kill and pid_copy > 0 and OS.is_process_running(pid_copy):
		OS.kill(pid_copy)

	_generation += 1
	_reap_thread_and_cleanup()

	if was_active:
		session_closed.emit("stopped")


func _reap_thread_and_cleanup() -> void:
	if _thread != null:
		_thread.wait_to_finish()
		_thread = null

	_mutex.lock()
	var pid_copy: int = _pid
	_is_active = false
	_is_ready = false
	_in_flight = false
	_has_pending_request = false
	_pending_request = {}
	_pid = -1
	_mutex.unlock()

	if pid_copy > 0 and OS.is_process_running(pid_copy):
		OS.kill(pid_copy)
		var kill_deadline: int = Time.get_ticks_msec() + KILL_WAIT_MSEC
		while OS.is_process_running(pid_copy) and Time.get_ticks_msec() < kill_deadline:
			OS.delay_msec(5)

	_cleanup_resources()


func _cleanup_resources() -> void:
	# パイプの close は必ず wait_to_finish() 完了後にここで行う。
	if _transport != null:
		_transport.close_pipes()
		_transport = null
	if _code_file_path != "":
		if FileAccess.file_exists(_code_file_path):
			DirAccess.remove_absolute(_code_file_path)
		_code_file_path = ""


func _is_stop_requested() -> bool:
	_mutex.lock()
	var flag: bool = _stop_requested
	_mutex.unlock()
	return flag


func _is_force_kill_requested() -> bool:
	_mutex.lock()
	var flag: bool = _force_kill_requested
	_mutex.unlock()
	return flag


# --- 専用 I/O スレッド -------------------------------------------------------

func _io_thread_main(gen: int, p_python: String, p_args: PackedStringArray,
		init_req: Dictionary, init_watchdog_msec: int, tick_watchdog_msec: int) -> void:
	var transport: _PipeTransport = _transport
	if transport == null or not transport.open(p_python, p_args, USE_BLOCKING_PIPE):
		_set_inactive()
		var not_found: Dictionary = _make_response("init", -1,
			_make_error("crash", "PythonNotFound",
				"Python を起動できませんでした（%s）。Python が入っているか確認してください。" % p_python))
		_emit_started.call_deferred(gen, not_found)
		_emit_closed.call_deferred(gen, "start_failed")
		return

	_mutex.lock()
	_pid = transport.get_pid()
	var early_stop: bool = _stop_requested
	_mutex.unlock()

	if early_stop:
		transport.kill_process()
		_set_inactive()
		_emit_closed.call_deferred(gen, "stopped")
		return

	# 1. init リクエスト送受信
	var init_json: String = JSON.stringify(init_req)
	if not transport.write_line(init_json):
		transport.kill_process()
		_set_inactive()
		var write_fail: Dictionary = _make_response("init", -1,
			_make_error("crash", "RunnerCrash", "初期化の依頼を送信できませんでした。"),
			transport.get_stderr_tail().strip_edges())
		_emit_started.call_deferred(gen, write_fail)
		_emit_closed.call_deferred(gen, "init_failed")
		return

	var init_resp: Dictionary = _wait_for_response(transport, init_watchdog_msec, "init", -1)
	if _is_stop_requested():
		_shutdown_process(transport)
		_set_inactive()
		_emit_closed.call_deferred(gen, "stopped")
		return

	if not bool(init_resp.get("ok", false)):
		_shutdown_process(transport)
		_set_inactive()
		_emit_started.call_deferred(gen, init_resp)
		_emit_closed.call_deferred(gen, "init_failed")
		return

	_mutex.lock()
	_is_ready = true
	_in_flight = false
	_mutex.unlock()
	_emit_started.call_deferred(gen, init_resp)

	# 2. tick ループ
	while true:
		_mutex.lock()
		var should_stop: bool = _stop_requested
		var has_req: bool = _has_pending_request
		var req: Dictionary = _pending_request if has_req else {}
		if has_req:
			_has_pending_request = false
			_pending_request = {}
		_mutex.unlock()

		if should_stop:
			_shutdown_process(transport)
			_set_inactive()
			_emit_closed.call_deferred(gen, "stopped")
			return

		if not has_req:
			transport.drain_stderr()
			if not transport.is_alive():
				_set_inactive()
				_emit_closed.call_deferred(gen, "exited")
				return
			OS.delay_msec(1)
			continue

		var seq: int = int(req.get("seq", 0))
		var req_json: String = JSON.stringify(req)
		if not transport.write_line(req_json):
			transport.kill_process()
			_set_inactive()
			var tick_write_err: Dictionary = _make_response("tick", seq,
				_make_error("crash", "RunnerCrash", "ティックの依頼を送信できませんでした。"),
				transport.get_stderr_tail().strip_edges())
			_emit_tick.call_deferred(gen, tick_write_err)
			_emit_closed.call_deferred(gen, "error")
			return

		var tick_resp: Dictionary = _wait_for_response(transport, tick_watchdog_msec, "tick", seq)
		if _is_stop_requested():
			_shutdown_process(transport)
			_set_inactive()
			_emit_closed.call_deferred(gen, "stopped")
			return

		if not bool(tick_resp.get("ok", false)):
			_shutdown_process(transport)
			_set_inactive()
			_emit_tick.call_deferred(gen, tick_resp)
			_emit_closed.call_deferred(gen, "error")
			return

		_mutex.lock()
		_in_flight = false
		_mutex.unlock()
		_emit_tick.call_deferred(gen, tick_resp)


func _wait_for_response(transport: _PipeTransport, watchdog_msec: int, op_name: String, seq: int) -> Dictionary:
	var start_msec: int = Time.get_ticks_msec()
	var deadline: int = start_msec + watchdog_msec
	var out_line: Dictionary = {}

	while true:
		if _is_stop_requested():
			return {}

		var read_status: int = transport.poll_read_line(out_line)
		if read_status == _PipeTransport.READ_LINE:
			var raw_text: String = str(out_line.get("text", ""))
			var parser := JSON.new()
			if parser.parse(raw_text) == OK and parser.data is Dictionary:
				var parsed: Dictionary = parser.data
				return parsed
			transport.kill_process()
			return _make_response(op_name, seq,
				_make_error("crash", "RunnerCrash", "ランナーから不正な応答を受け取りました。"),
				transport.get_stderr_tail().strip_edges(), Time.get_ticks_msec() - start_msec)

		if read_status == _PipeTransport.READ_OVERFLOW:
			transport.kill_process()
			return _make_response(op_name, seq,
				_make_error("limit", "OutputLimit", "出力が多すぎるため実行を止めました。"),
				transport.get_stderr_tail().strip_edges(), Time.get_ticks_msec() - start_msec, true)

		if read_status == _PipeTransport.READ_EOF:
			var detail: String = transport.get_stderr_tail().strip_edges()
			var message: String = detail if detail != "" else "実行プロセスが予期せず終了しました。"
			return _make_response(op_name, seq,
				_make_error("crash", "RunnerCrash", message),
				detail, Time.get_ticks_msec() - start_msec)

		if Time.get_ticks_msec() >= deadline:
			transport.kill_process()
			return _make_response(op_name, seq,
				_make_error("crash", "RunnerCrash", "実行プロセスからの応答が途絶えたため停止しました。"),
				transport.get_stderr_tail().strip_edges(), Time.get_ticks_msec() - start_msec)

		OS.delay_msec(1)
	return {}


func _shutdown_process(transport: _PipeTransport) -> void:
	if not transport.is_alive():
		return
	if _is_force_kill_requested():
		transport.kill_process()
		return
	var quit_json: String = JSON.stringify({"protocol": PROTOCOL, "op": "quit"})
	transport.write_line(quit_json)
	var grace_deadline: int = Time.get_ticks_msec() + QUIT_GRACE_MSEC
	var dummy_line: Dictionary = {}
	while transport.is_alive() and Time.get_ticks_msec() < grace_deadline:
		if _is_force_kill_requested():
			break
		var status_code: int = transport.poll_read_line(dummy_line)
		if status_code == _PipeTransport.READ_LINE or status_code == _PipeTransport.READ_EOF:
			break
		OS.delay_msec(1)
	if transport.is_alive():
		transport.kill_process()


func _set_inactive() -> void:
	_mutex.lock()
	_is_active = false
	_is_ready = false
	_in_flight = false
	_mutex.unlock()


# --- メインスレッド側コールバック -------------------------------------------

func _emit_started(gen: int, response: Dictionary) -> void:
	if gen != _generation:
		return
	session_started.emit(response)


func _emit_tick(gen: int, response: Dictionary) -> void:
	if gen != _generation:
		return
	tick_received.emit(response)


func _emit_closed(gen: int, reason: String) -> void:
	if gen != _generation:
		return
	_reap_thread_and_cleanup()
	session_closed.emit(reason)


static func _make_error(kind: String, error_name: String, message: String) -> Dictionary:
	return {
		"kind": kind,
		"name": error_name,
		"message": message,
		"file": null,
		"line": null,
		"column": null,
		"traceback": [],
	}


static func _make_response(op_name: String, seq: int, error: Dictionary,
		stderr_text: String = "", elapsed_ms: int = 0, truncated: bool = false) -> Dictionary:
	var resp: Dictionary = {
		"protocol": PROTOCOL,
		"op": op_name,
		"ok": false,
		"stdout": "",
		"stderr": stderr_text,
		"truncated": truncated,
		"elapsed_ms": elapsed_ms,
		"error": error,
	}
	if op_name == "tick":
		resp["seq"] = seq
		resp["action"] = null
	return resp
