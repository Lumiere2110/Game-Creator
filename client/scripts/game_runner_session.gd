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
const KILL_WAIT_MSEC := 1000
const RUNNER_STARTUP_ALLOWANCE_SEC := 15.0  # runner.py の SESSION_WORKER_STARTUP_TIMEOUT に合わせる
const INIT_WATCHDOG_EXTRA_SEC := 3.0  # runner.py 本体の起動・終了処理と通信の余裕
const TICK_WATCHDOG_EXTRA_SEC := 1.5
const MIN_INIT_TIMEOUT_SEC := 0.1
const MAX_INIT_TIMEOUT_SEC := 5.0  # runner.py の SESSION_MAX_INIT_TIMEOUT に合わせる
const MIN_TICK_TIMEOUT_SEC := 0.05
const MAX_TICK_TIMEOUT_SEC := 1.0  # runner.py の SESSION_MAX_TICK_TIMEOUT に合わせる
const MIN_SESSION_TIMEOUT_SEC := 0.1
const MAX_SESSION_TIMEOUT_SEC := 300.0  # runner.py の SESSION_DEFAULT_TIMEOUT に合わせる
const USE_BLOCKING_PIPE := false
const CODE_EXTENSIONS := {
	"python": "py",
	"c": "c",
	"web": "js",
}

var python_path: String = ""
var runner_dir: String = ""
var startup_watchdog_sec: float = RUNNER_STARTUP_ALLOWANCE_SEC
var init_watchdog_extra_sec: float = INIT_WATCHDOG_EXTRA_SEC

var _mutex: Mutex = Mutex.new()
var _thread: Thread = null
var _transport: _PipeTransport = null
var _generation: int = 0
var _pid: int = -1
var _process_exited: bool = false
var _code_file_path: String = ""
var _work_dir_path: String = ""
var _last_work_dir_path: String = ""

var _stop_requested: bool = false
var _force_kill_requested: bool = false
var _is_active: bool = false
var _is_ready: bool = false
var _in_flight: bool = false
var _has_pending_request: bool = false
var _pending_request: Dictionary = {}

var _web_bridge: JavaScriptObject = null
var _web_callback: JavaScriptObject = null  # 参照を持っておかないと、返事が届く前に消える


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
	var _proc_mutex: Mutex = Mutex.new()
	var _pid: int = -1
	var _process_exited: bool = false
	var _kill_sent: bool = false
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
		var new_pid: int = int(pipe_info.get("pid", -1))
		_stdio = stdio_var
		_stderr = stderr_var if stderr_var is FileAccess else null
		_proc_mutex.lock()
		_pid = new_pid
		_process_exited = (new_pid <= 0)
		_kill_sent = false
		_proc_mutex.unlock()
		if new_pid <= 0:
			close_pipes()
			return false
		return true

	func get_pid() -> int:
		_proc_mutex.lock()
		var pid_copy: int = _pid
		_proc_mutex.unlock()
		return pid_copy

	func has_exited() -> bool:
		_proc_mutex.lock()
		var exited: bool = _pid > 0 and _process_exited
		_proc_mutex.unlock()
		return exited

	func is_alive() -> bool:
		_proc_mutex.lock()
		if _pid <= 0 or _process_exited:
			_proc_mutex.unlock()
			return false
		var running: bool = OS.is_process_running(_pid)
		if not running:
			_process_exited = true
		_proc_mutex.unlock()
		return running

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
			if not _stdio.store_buffer(piece):
				return false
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

		while _read_buf.size() <= MAX_LINE_BYTES:
			var chunk: PackedByteArray = _stdio.get_buffer(READ_CHUNK_BYTES)
			if chunk.is_empty():
				break
			_read_buf.append_array(chunk)
			var mid_check: int = _try_extract_line(out_line)
			if mid_check != READ_PENDING:
				return mid_check

		if not is_alive():
			# プロセス終了直前に書き込まれた残りバイトを上限まで吸い上げる
			while _read_buf.size() <= MAX_LINE_BYTES:
				var tail: PackedByteArray = _stdio.get_buffer(READ_CHUNK_BYTES)
				if tail.is_empty():
					break
				_read_buf.append_array(tail)
				var tail_check: int = _try_extract_line(out_line)
				if tail_check != READ_PENDING:
					drain_stderr()
					return tail_check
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

	func kill_process(wait_msec: int = 0) -> bool:
		_proc_mutex.lock()
		if _pid <= 0 or _process_exited:
			_proc_mutex.unlock()
			return true
		if not OS.is_process_running(_pid):
			_process_exited = true
			_proc_mutex.unlock()
			return true
		if not _kill_sent:
			_kill_sent = true
			var kill_err: Error = OS.kill(_pid)
			if kill_err == OK and OS.get_name() != "Windows":
				# Unix の OS.kill は SIGKILL 後に waitpid で回収するため、
				# 以後 OS.is_process_running / OS.kill を呼ぶと ECHILD エラーや PID 使い回しの原因になる。
				_process_exited = true
				_proc_mutex.unlock()
				return true
		if not OS.is_process_running(_pid):
			_process_exited = true
			_proc_mutex.unlock()
			return true
		_proc_mutex.unlock()

		if wait_msec <= 0:
			return false

		var deadline: int = Time.get_ticks_msec() + wait_msec
		while Time.get_ticks_msec() < deadline:
			OS.delay_msec(5)
			_proc_mutex.lock()
			if _pid <= 0 or _process_exited:
				_proc_mutex.unlock()
				return true
			if not OS.is_process_running(_pid):
				_process_exited = true
				_proc_mutex.unlock()
				return true
			_proc_mutex.unlock()

		_proc_mutex.lock()
		if _pid <= 0 or _process_exited:
			_proc_mutex.unlock()
			return true
		if not OS.is_process_running(_pid):
			_process_exited = true
		var exited_now: bool = _process_exited
		_proc_mutex.unlock()
		return exited_now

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
		if _thread != null or _transport != null or _code_file_path != "" or _work_dir_path != "":
			_stop_internal(true, false)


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


func get_last_work_dir_path() -> String:
	return _last_work_dir_path


func is_process_alive() -> bool:
	_mutex.lock()
	var transport: _PipeTransport = _transport
	var exited: bool = _process_exited
	_mutex.unlock()
	if exited or transport == null:
		return false
	return transport.is_alive()


func has_process_exited() -> bool:
	_mutex.lock()
	var transport: _PipeTransport = _transport
	var exited: bool = _process_exited
	_mutex.unlock()
	if exited:
		return true
	if transport != null:
		return transport.has_exited()
	return false


## 初期化の見張り上限（ミリ秒）を計算する。
## runner.py は worker.py の起動待ち（SESSION_WORKER_STARTUP_TIMEOUT=15 秒）を init_timeout から
## 除いているため、クライアント側の見張りにもその起動待ち上限と通信・起動の余裕を含める。
static func compute_init_watchdog_msec(
		init_timeout: float,
		session_timeout: float = MAX_SESSION_TIMEOUT_SEC,
		startup_allowance_sec: float = RUNNER_STARTUP_ALLOWANCE_SEC,
		extra_sec: float = INIT_WATCHDOG_EXTRA_SEC) -> int:
	var eff_init: float = clampf(init_timeout, MIN_INIT_TIMEOUT_SEC, MAX_INIT_TIMEOUT_SEC)
	var eff_session: float = clampf(session_timeout, MIN_SESSION_TIMEOUT_SEC, MAX_SESSION_TIMEOUT_SEC)
	var wait_sec: float = minf(eff_init, eff_session)
	var allowance: float = maxf(0.0, startup_allowance_sec)
	var extra: float = maxf(0.1, extra_sec)
	return maxi(200, int(ceilf((allowance + wait_sec + extra) * 1000.0)))


## ランナー名に対応する一時コードファイルの拡張子を返す。
static func code_extension_for(runner_id: String) -> String:
	return str(CODE_EXTENSIONS.get(runner_id, "txt"))


## 常駐セッションを開始し、init リクエストを送る。結果は session_started シグナルで返る。
func start(code: String, options: Dictionary = {}) -> bool:
	if _thread != null or is_active():
		stop(true)

	_generation += 1
	var gen: int = _generation

	var runner_id: String = "python"
	if options.has("runner") and options["runner"] != null:
		var runner_var: Variant = options["runner"]
		runner_id = str(runner_var) if runner_var is String else ""
	if not RunnerClient.is_allowed_runner(runner_id):
		var bad_req: Dictionary = _make_response("init", -1,
			_make_error("crash", "BadRequest", "対応していない実行環境（runner）が指定されました。"))
		_emit_started.call_deferred(gen, bad_req)
		return false

	if OS.has_feature("web"):
		return _start_web(gen, code, options, runner_id)

	if runner_dir == "":
		var not_found: Dictionary = _make_response("init", -1,
			_make_error("crash", "RunnerNotFound", "実行ランナー（runners フォルダ）が見つかりません。"))
		_emit_started.call_deferred(gen, not_found)
		return false

	var runner_script: String = runner_dir.path_join("%s/runner.py" % runner_id)
	if not FileAccess.file_exists(runner_script):
		var not_ready: Dictionary = _make_response("init", -1,
			_make_error("environment", "LanguageNotReady", RunnerClient.LANGUAGE_NOT_READY_MESSAGE))
		_emit_started.call_deferred(gen, not_ready)
		return false

	var work_dir: String = OS.get_user_data_dir().path_join("runner")
	DirAccess.make_dir_recursive_absolute(work_dir)
	var stamp: String = "%d_%d" % [Time.get_ticks_usec(), randi()]
	var code_path: String = work_dir.path_join("session_%s.%s" % [stamp, code_extension_for(runner_id)])
	var file: FileAccess = FileAccess.open(code_path, FileAccess.WRITE)
	if file == null:
		var write_err: Dictionary = _make_response("init", -1,
			_make_error("crash", "RunnerCrash",
				"コードの一時ファイルを書けませんでした：%s" % error_string(FileAccess.get_open_error())))
		_emit_started.call_deferred(gen, write_err)
		return false
	file.store_string(code)
	file.close()

	var session_work_dir: String = work_dir.path_join("gc_session_%s" % stamp)
	var mk_err: Error = DirAccess.make_dir_recursive_absolute(session_work_dir)
	if mk_err != OK:
		if FileAccess.file_exists(code_path):
			DirAccess.remove_absolute(code_path)
		var dir_err: Dictionary = _make_response("init", -1,
			_make_error("crash", "RunnerCrash",
				"作業フォルダを作れませんでした：%s" % error_string(mk_err)))
		_emit_started.call_deferred(gen, dir_err)
		return false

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
		"work_dir": session_work_dir,
		"init_timeout": init_timeout,
		"tick_timeout": tick_timeout,
		"session_timeout": session_timeout,
		"cpu_limit": cpu_limit,
		"memory_bytes": memory_bytes,
	}
	var actions_var: Variant = options.get("actions")
	if actions_var is Array:
		var actions_arr: Array = actions_var
		var actions_list: Array[String] = []
		for a_var: Variant in actions_arr:
			var a_str: String = str(a_var)
			if a_str != "":
				actions_list.append(a_str)
		if not actions_list.is_empty():
			init_req["actions"] = actions_list

	var args := PackedStringArray([
		"-I", "-B", "-u", "-X", "utf8",
		runner_script,
		"--session",
	])

	var init_watchdog_msec: int = compute_init_watchdog_msec(
		init_timeout, session_timeout, startup_watchdog_sec, init_watchdog_extra_sec
	)
	var eff_tick_timeout: float = clampf(tick_timeout, MIN_TICK_TIMEOUT_SEC, MAX_TICK_TIMEOUT_SEC)
	var tick_watchdog_msec: int = maxi(500, int(ceilf((eff_tick_timeout + TICK_WATCHDOG_EXTRA_SEC) * 1000.0)))

	var new_transport := _PipeTransport.new()
	_mutex.lock()
	_stop_requested = false
	_force_kill_requested = false
	_is_active = true
	_is_ready = false
	_in_flight = true
	_has_pending_request = false
	_pending_request = {}
	_pid = -1
	_process_exited = false
	_transport = new_transport
	_mutex.unlock()

	_code_file_path = code_path
	_work_dir_path = session_work_dir
	_last_work_dir_path = session_work_dir
	_thread = Thread.new()
	var start_err: Error = _thread.start(
		_io_thread_main.bind(gen, python_path, args, init_req, init_watchdog_msec, tick_watchdog_msec)
	)
	if start_err != OK:
		_thread = null
		_mutex.lock()
		_is_active = false
		_is_ready = false
		_in_flight = false
		_has_pending_request = false
		_pending_request = {}
		_pid = -1
		_process_exited = false
		_transport = null
		_mutex.unlock()
		new_transport.close_pipes()
		if _code_file_path != "":
			if FileAccess.file_exists(_code_file_path):
				DirAccess.remove_absolute(_code_file_path)
			_code_file_path = ""
		if _work_dir_path != "":
			_remove_owned_dir(_work_dir_path)
			_work_dir_path = ""
		var thread_err: Dictionary = _make_response("init", -1,
			_make_error("crash", "RunnerCrash", "通信スレッドを開始できませんでした。"))
		_emit_started.call_deferred(gen, thread_err)
		return false
	return true


## ブラウザー版（試作）。スレッドもパイプも使えないので、ページ側の gc_runner.js に頼み、返事を関数で受け取る。
func _start_web(gen: int, code: String, options: Dictionary, runner_id: String = "python") -> bool:
	_web_bridge = JavaScriptBridge.get_interface("gcRunner")
	if _web_bridge == null:
		_emit_started.call_deferred(gen, _make_response("init", -1,
			_make_error("crash", "RunnerNotFound", "ブラウザー用の実行のしくみを読み込めませんでした。")))
		return false
	_stop_requested = false
	_is_active = true
	_is_ready = false
	_in_flight = true
	var request: Dictionary = options.duplicate()
	request["code"] = code
	request["runner"] = runner_id
	_web_callback = JavaScriptBridge.create_callback(func(args: Array) -> void:
		var parsed: Variant = JSON.parse_string(str(args[0]))
		var response: Dictionary = parsed if parsed is Dictionary else _make_response("tick", -1,
			_make_error("crash", "RunnerCrash", "ランナーから不正な応答を受け取りました。"))
		_receive_web.call_deferred(gen, response))
	_web_bridge.sessionStart(JSON.stringify(request), _web_callback)
	return true


func _receive_web(gen: int, response: Dictionary) -> void:
	if gen != _generation:
		return
	var is_init: bool = str(response.get("op", "")) == "init"
	var ok: bool = bool(response.get("ok", false))
	if not ok:
		_set_not_ready()
	if is_init:
		_emit_started(gen, response)
	else:
		_emit_tick(gen, response)
	if not ok:
		_emit_closed(gen, "init_failed" if is_init else "error")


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
	if _web_bridge != null:
		_web_bridge.sessionTick(seq, JSON.stringify(state))
	return true


## セッションを停止し、スレッド回収・プロセス終了確認・パイプ close・一時ファイル削除まで完了させる。
func stop(force_kill: bool = false) -> void:
	_stop_internal(force_kill, true)


func _stop_internal(force_kill: bool, emit_signal: bool) -> void:
	_mutex.lock()
	var was_active: bool = _is_active
	# init / tick 処理中は runner.py が stdin の quit を読めないため、猶予待ちせず即座に終了する。
	var effective_force_kill: bool = force_kill or _in_flight
	_stop_requested = true
	if effective_force_kill:
		_force_kill_requested = true
	var transport: _PipeTransport = _transport
	_mutex.unlock()

	if effective_force_kill and transport != null:
		transport.kill_process(0)

	_generation += 1
	_reap_thread_and_cleanup()

	if emit_signal and was_active:
		session_closed.emit("stopped")


func _reap_thread_and_cleanup() -> void:
	if _web_bridge != null:
		_web_bridge.sessionStop()
		_web_bridge = null
		_web_callback = null
	if _thread != null:
		_thread.wait_to_finish()
		_thread = null

	_mutex.lock()
	var transport_to_close: _PipeTransport = _transport
	_mutex.unlock()

	var exited_confirmed: bool = false
	if transport_to_close != null and transport_to_close.get_pid() > 0:
		if transport_to_close.has_exited():
			exited_confirmed = true
		else:
			exited_confirmed = transport_to_close.kill_process(KILL_WAIT_MSEC)

	_mutex.lock()
	_is_active = false
	_is_ready = false
	_in_flight = false
	_has_pending_request = false
	_pending_request = {}
	_pid = -1
	if exited_confirmed:
		_process_exited = true
	_transport = null
	_mutex.unlock()

	# パイプの close は必ず wait_to_finish() 完了後にここで行う。
	if transport_to_close != null:
		transport_to_close.close_pipes()
	if _code_file_path != "":
		if FileAccess.file_exists(_code_file_path):
			DirAccess.remove_absolute(_code_file_path)
		_code_file_path = ""
	if _work_dir_path != "":
		_remove_owned_dir(_work_dir_path)
		_work_dir_path = ""


## このセッション自身が作った作業フォルダだけを削除する（Windows で子プロセス終了直後の解放待ちを少し許容）。
static func _remove_owned_dir(path: String) -> void:
	if path == "" or not DirAccess.dir_exists_absolute(path):
		return
	for _attempt: int in range(20):
		_clear_dir_contents(path)
		if DirAccess.remove_absolute(path) == OK or not DirAccess.dir_exists_absolute(path):
			return
		OS.delay_msec(10)


static func _clear_dir_contents(path: String) -> void:
	var dir: DirAccess = DirAccess.open(path)
	if dir == null:
		return
	for sub_name: String in dir.get_directories():
		var sub_path: String = path.path_join(sub_name)
		_clear_dir_contents(sub_path)
		DirAccess.remove_absolute(sub_path)
	for file_name: String in dir.get_files():
		dir.remove(file_name)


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
	_mutex.lock()
	var transport: _PipeTransport = _transport
	_mutex.unlock()
	if transport == null or not transport.open(p_python, p_args, USE_BLOCKING_PIPE):
		_set_not_ready()
		var not_found: Dictionary = _make_response("init", -1,
			_make_error("crash", "PythonNotFound",
				"Python を起動できませんでした（%s）。Python が入っているか確認してください。" % p_python))
		_emit_started.call_deferred(gen, not_found)
		_emit_closed.call_deferred(gen, "start_failed")
		return

	var opened_pid: int = transport.get_pid()
	_mutex.lock()
	_pid = opened_pid
	_process_exited = false
	var early_stop: bool = _stop_requested
	_mutex.unlock()

	if early_stop:
		transport.kill_process(KILL_WAIT_MSEC)
		_set_not_ready()
		_emit_closed.call_deferred(gen, "stopped")
		return

	# 1. init リクエスト送受信
	var init_json: String = JSON.stringify(init_req)
	if not transport.write_line(init_json):
		transport.kill_process(KILL_WAIT_MSEC)
		_set_not_ready()
		var write_fail: Dictionary = _make_response("init", -1,
			_make_error("crash", "RunnerCrash", "初期化の依頼を送信できませんでした。"),
			transport.get_stderr_tail().strip_edges())
		_emit_started.call_deferred(gen, write_fail)
		_emit_closed.call_deferred(gen, "init_failed")
		return

	var init_resp: Dictionary = _wait_for_response(transport, init_watchdog_msec, "init", -1)
	if _is_stop_requested():
		_shutdown_process(transport)
		_set_not_ready()
		_emit_closed.call_deferred(gen, "stopped")
		return

	if not bool(init_resp.get("ok", false)):
		_shutdown_process(transport)
		_set_not_ready()
		_emit_started.call_deferred(gen, init_resp)
		_emit_closed.call_deferred(gen, "init_failed")
		return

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
			_set_not_ready()
			_emit_closed.call_deferred(gen, "stopped")
			return

		if not has_req:
			transport.drain_stderr()
			if not transport.is_alive():
				_set_not_ready()
				_emit_closed.call_deferred(gen, "exited")
				return
			OS.delay_msec(1)
			continue

		var seq: int = int(req.get("seq", 0))
		var req_json: String = JSON.stringify(req)
		if not transport.write_line(req_json):
			transport.kill_process(KILL_WAIT_MSEC)
			_set_not_ready()
			var tick_write_err: Dictionary = _make_response("tick", seq,
				_make_error("crash", "RunnerCrash", "ティックの依頼を送信できませんでした。"),
				transport.get_stderr_tail().strip_edges())
			_emit_tick.call_deferred(gen, tick_write_err)
			_emit_closed.call_deferred(gen, "error")
			return

		var tick_resp: Dictionary = _wait_for_response(transport, tick_watchdog_msec, "tick", seq)
		if _is_stop_requested():
			_shutdown_process(transport)
			_set_not_ready()
			_emit_closed.call_deferred(gen, "stopped")
			return

		if not bool(tick_resp.get("ok", false)):
			_shutdown_process(transport)
			_set_not_ready()
			_emit_tick.call_deferred(gen, tick_resp)
			_emit_closed.call_deferred(gen, "error")
			return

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
				if _matches_expected_response(parsed, op_name, seq):
					return parsed
				var err_payload_var: Variant = parsed.get("error")
				if str(parsed.get("op", "")) == "error" and not bool(parsed.get("ok", true)) and err_payload_var is Dictionary:
					var err_payload: Dictionary = err_payload_var
					transport.kill_process(KILL_WAIT_MSEC)
					return _make_response(op_name, seq, err_payload,
						transport.get_stderr_tail().strip_edges(), Time.get_ticks_msec() - start_msec)
				transport.kill_process(KILL_WAIT_MSEC)
				return _make_response(op_name, seq,
					_make_error("crash", "RunnerCrash", "ランナーから想定外の応答を受け取りました。"),
					transport.get_stderr_tail().strip_edges(), Time.get_ticks_msec() - start_msec)
			transport.kill_process(KILL_WAIT_MSEC)
			return _make_response(op_name, seq,
				_make_error("crash", "RunnerCrash", "ランナーから不正な応答を受け取りました。"),
				transport.get_stderr_tail().strip_edges(), Time.get_ticks_msec() - start_msec)

		if read_status == _PipeTransport.READ_OVERFLOW:
			transport.kill_process(KILL_WAIT_MSEC)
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
			transport.kill_process(KILL_WAIT_MSEC)
			return _make_response(op_name, seq,
				_make_error("crash", "RunnerCrash", "実行プロセスからの応答が途絶えたため停止しました。"),
				transport.get_stderr_tail().strip_edges(), Time.get_ticks_msec() - start_msec)

		OS.delay_msec(1)
	return {}


func _shutdown_process(transport: _PipeTransport) -> void:
	if not transport.is_alive():
		return
	if _is_force_kill_requested():
		transport.kill_process(KILL_WAIT_MSEC)
		return
	var quit_json: String = JSON.stringify({"protocol": PROTOCOL, "op": "quit"})
	transport.write_line(quit_json)
	var grace_deadline: int = Time.get_ticks_msec() + QUIT_GRACE_MSEC
	var dummy_line: Dictionary = {}
	while transport.is_alive() and Time.get_ticks_msec() < grace_deadline:
		if _is_force_kill_requested():
			break
		var status_code: int = transport.poll_read_line(dummy_line)
		if status_code == _PipeTransport.READ_EOF:
			break
		if status_code == _PipeTransport.READ_LINE:
			# quit 応答の後もプロセス終了（EOF）まで少し待つ
			continue
		OS.delay_msec(1)
	if not transport.has_exited():
		transport.kill_process(KILL_WAIT_MSEC)


func _set_not_ready() -> void:
	_mutex.lock()
	_is_ready = false
	_in_flight = false
	_mutex.unlock()


# --- メインスレッド側コールバック -------------------------------------------

static func _matches_expected_response(parsed: Dictionary, op_name: String, seq: int) -> bool:
	if str(parsed.get("op", "")) != op_name:
		return false
	if op_name == "tick":
		if not parsed.has("seq"):
			return false
		var seq_val: Variant = parsed.get("seq")
		if not (seq_val is int or seq_val is float):
			return false
		if float(seq_val) != float(seq):
			return false
	return true


func _emit_started(gen: int, response: Dictionary) -> void:
	if gen != _generation:
		return
	if bool(response.get("ok", false)):
		_mutex.lock()
		if _is_active and not _stop_requested:
			_is_ready = true
			_in_flight = false
		_mutex.unlock()
	session_started.emit(response)


func _emit_tick(gen: int, response: Dictionary) -> void:
	if gen != _generation:
		return
	if bool(response.get("ok", false)):
		_mutex.lock()
		if _is_active and not _stop_requested:
			_in_flight = false
		_mutex.unlock()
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
