class_name StartupCheck
extends RefCounted
## 起動時の環境チェック。
## content/・runners/・Python・user:// への書き込み可否と、zip 未展開起動の疑いを検査し、
## 原因別の案内とコピー用の診断情報を組み立てる。

const DEFAULT_APP_VERSION := "0.8.0-dev"


## 起動チェックを実行して結果辞書を返す。
## overrides に以下を渡すとテスト用に環境を差し替えられる：
##   executable_path, content_dir, runner_dir, python_path, path_env, is_windows,
##   user_dir, user_dir_writable, user_dir_error, skip_python_file_check
static func run(overrides: Dictionary = {}) -> Dictionary:
	var is_windows: bool = bool(overrides.get("is_windows", OS.get_name() == "Windows"))
	var exe_path: String = str(overrides.get("executable_path", OS.get_executable_path()))
	var content_dir: String = (
		str(overrides["content_dir"])
		if overrides.has("content_dir")
		else ContentDB.find_content_dir()
	)
	var runner_dir: String = (
		str(overrides["runner_dir"])
		if overrides.has("runner_dir")
		else RunnerClient.find_runner_dir()
	)
	var python_path: String = (
		str(overrides["python_path"])
		if overrides.has("python_path")
		else RunnerClient.find_python()
	)
	var path_env: String = (
		str(overrides["path_env"])
		if overrides.has("path_env")
		else OS.get_environment("PATH")
	)
	var user_dir: String = (
		str(overrides["user_dir"])
		if overrides.has("user_dir")
		else OS.get_user_data_dir()
	)

	var content_ok: bool = (
		content_dir != ""
		and ((overrides.has("content_dir") and bool(overrides.get("assume_content_exists", false)))
			or FileAccess.file_exists(content_dir.path_join(ContentDB.CATALOG_FILE)))
	)
	var runner_ok: bool = (
		runner_dir != ""
		and ((overrides.has("runner_dir") and bool(overrides.get("assume_runner_exists", false)))
			or FileAccess.file_exists(runner_dir.path_join("python/runner.py")))
	)
	var python_ok: bool = false
	if overrides.has("python_available"):
		python_ok = bool(overrides["python_available"])
	else:
		python_ok = is_python_available(python_path, path_env, is_windows)

	var c_runner_path: String = runner_dir.path_join("c/runner.py") if runner_dir != "" else ""
	var c_runner_ok: bool = false
	if overrides.has("c_runner_available"):
		c_runner_ok = bool(overrides["c_runner_available"])
	elif runner_dir != "":
		c_runner_ok = FileAccess.file_exists(c_runner_path)
	var optional: Dictionary = {
		"c_runner": {
			"available": c_runner_ok,
			"path": c_runner_path,
		},
	}

	var write_check: Dictionary = {}
	if overrides.has("user_dir_writable"):
		write_check = {
			"ok": bool(overrides["user_dir_writable"]),
			"error": str(overrides.get("user_dir_error", "保存先フォルダに書き込めません")),
		}
	else:
		write_check = check_writable_dir(user_dir)
	var user_dir_ok: bool = bool(write_check.get("ok", false))
	var user_dir_error: String = str(write_check.get("error", ""))

	var zip_suspected: bool = (not content_ok or not runner_ok) and is_zip_temp_path(exe_path)
	var issues: Array[Dictionary] = []

	if zip_suspected:
		issues.append({
			"code": "zip_not_extracted",
			"severity": "error",
			"title": "zip ファイルを展開せずに開いている可能性があります",
			"detail": "zip の中から GameCreator.exe を直接開くと、教材や実行ランナーを見つけられません。",
			"actions": PackedStringArray([
				"Game Creator をいったん閉じてください。",
				"ダウンロードした zip ファイルを右クリックし、「すべて展開」で普通のフォルダに取り出してください。",
				"展開したフォルダの中にある GameCreator.exe を開いてください。",
			]),
		})

	if not content_ok:
		issues.append({
			"code": "content_missing",
			"severity": "error",
			"title": "教材フォルダ（content）が見つかりません",
			"detail": "GameCreator.exe と同じフォルダに content/catalog.json が必要です。",
			"actions": PackedStringArray([
				"配布された zip ファイルをすべて同じフォルダへ展開し直してください。",
				"GameCreator.exe だけをデスクトップ等へ移動せず、フォルダごと置いてください。",
			]),
		})

	if not runner_ok:
		issues.append({
			"code": "runner_missing",
			"severity": "error",
			"title": "実行ランナー（runners）が見つかりません",
			"detail": "コードを実行するための runners/python/runner.py が見つかりません。",
			"actions": PackedStringArray([
				"配布された zip ファイルをすべて展開し直してください。",
				"セキュリティソフトによってファイルが隔離されていないか確認してください。",
			]),
		})

	if not python_ok:
		issues.append({
			"code": "python_missing",
			"severity": "error",
			"title": "Python が見つかりません",
			"detail": "コードを実行する Python（%s）が見つかりません。" % (python_path if python_path != "" else "未検出"),
			"actions": PackedStringArray([
				"配布フォルダに python/python.exe があるか確認し、なければ zip を展開し直してください。",
				"セキュリティソフトの隔離履歴に python.exe が入っていないか確認してください。",
				"別の Python を使う場合は、環境変数 GC_PYTHON に python.exe のパスを設定できます。",
			]),
		})

	if not user_dir_ok:
		issues.append({
			"code": "user_dir_unwritable",
			"severity": "error",
			"title": "保存先フォルダに書き込めません",
			"detail": "学習進捗・コード・設定を保存するフォルダ（%s）へ書き込めませんでした。%s" % [
				user_dir,
				("（%s）" % user_dir_error) if user_dir_error != "" else "",
			],
			"actions": PackedStringArray([
				"ディスクの空き容量とフォルダの書き込み権限を確認してください。",
				"セキュリティソフトの「ランサムウェア保護（コントロールされたフォルダー アクセス）」等でブロックされていないか確認してください。",
			]),
		})

	var paths: Dictionary = {
		"executable": exe_path,
		"content_dir": content_dir,
		"runner_dir": runner_dir,
		"python_path": python_path,
		"user_dir": user_dir,
	}
	var diagnostics: String = format_diagnostics({
		"paths": paths,
		"issues": issues,
		"optional": optional,
		"zip_suspected": zip_suspected,
		"content_ok": content_ok,
		"runner_ok": runner_ok,
		"python_ok": python_ok,
		"user_dir_ok": user_dir_ok,
		"user_dir_error": user_dir_error,
	})

	return {
		"ok": issues.is_empty(),
		"can_continue": content_ok,
		"zip_suspected": zip_suspected,
		"issues": issues,
		"optional": optional,
		"diagnostics": diagnostics,
		"paths": paths,
	}


## 実行ファイルのパスから「zip を展開せず一時フォルダで直接開いた」可能性を判定する。
static func is_zip_temp_path(exe_path: String) -> bool:
	var norm: String = exe_path.replace("\\", "/").to_lower()
	if ".zip/" in norm:
		return true
	var in_temp: bool = "/appdata/local/temp/" in norm or "/temp/" in norm or "/tmp/" in norm
	if not in_temp:
		return false
	for marker: String in [".zip", "temp1_", "temp2_", "temp3_", "rar$", "7zo", "wz", "gamecreator"]:
		if marker in norm:
			return true
	return false


## Python 実行ファイルが存在するか（サブプロセスを起動せずパスと PATH から高速検査）。
static func is_python_available(py_path: String, path_env: String = "", is_windows: bool = false) -> bool:
	var cleaned: String = py_path.strip_edges().trim_prefix("\"").trim_suffix("\"")
	if cleaned == "":
		return false
	if FileAccess.file_exists(cleaned):
		return true
	if "/" in cleaned or "\\" in cleaned:
		return false
	var sep: String = ";" if is_windows else ":"
	var dirs: PackedStringArray = path_env.split(sep, false)
	for raw_dir: String in dirs:
		var dir: String = raw_dir.strip_edges().trim_prefix("\"").trim_suffix("\"")
		if dir == "":
			continue
		if FileAccess.file_exists(dir.path_join(cleaned)):
			return true
		if is_windows and not cleaned.to_lower().ends_with(".exe"):
			if FileAccess.file_exists(dir.path_join(cleaned + ".exe")):
				return true
	return false


## 指定フォルダへ実際に小さな一時ファイルを書いて消せるか確かめる。
static func check_writable_dir(dir_path: String) -> Dictionary:
	if dir_path.strip_edges() == "":
		return {"ok": false, "error": "保存先パスが空です"}
	var mk_err: Error = DirAccess.make_dir_recursive_absolute(dir_path)
	if mk_err != OK and mk_err != ERR_ALREADY_EXISTS:
		return {"ok": false, "error": error_string(mk_err)}
	var probe_path: String = dir_path.path_join(".gc_write_probe_%d.tmp" % Time.get_ticks_usec())
	var file: FileAccess = FileAccess.open(probe_path, FileAccess.WRITE)
	if file == null:
		return {"ok": false, "error": error_string(FileAccess.get_open_error())}
	file.store_string("ok")
	var write_err: Error = file.get_error()
	file.flush()
	file.close()
	DirAccess.remove_absolute(probe_path)
	if write_err != OK:
		return {"ok": false, "error": error_string(write_err)}
	return {"ok": true, "error": ""}


## クリップボードへコピーしやすい日本語の診断情報を組み立てる。
static func format_diagnostics(info: Dictionary) -> String:
	var app_ver: String = str(ProjectSettings.get_setting("application/config/version", DEFAULT_APP_VERSION))
	var engine_ver: Dictionary = Engine.get_version_info()
	var godot_ver: String = str(engine_ver.get("string", ""))
	var paths_var: Variant = info.get("paths", {})
	var paths: Dictionary = paths_var if paths_var is Dictionary else {}
	var issues_var: Variant = info.get("issues", [])
	var issues: Array = issues_var if issues_var is Array else []
	var optional_var: Variant = info.get("optional", {})
	var optional_dict: Dictionary = optional_var if optional_var is Dictionary else {}
	var c_runner_var: Variant = optional_dict.get("c_runner", {})
	var c_runner_info: Dictionary = c_runner_var if c_runner_var is Dictionary else {}
	var c_runner_ok: bool = bool(c_runner_info.get("available", false))

	var lines: PackedStringArray = PackedStringArray([
		"=== Game Creator 起動診断情報 ===",
		"アプリ版: %s" % app_ver,
		"Godot: %s" % godot_ver,
		"OS: %s" % OS.get_name(),
		"実行ファイル: %s" % str(paths.get("executable", "")),
		"教材フォルダ (content): %s" % _fmt_path(str(paths.get("content_dir", "")), bool(info.get("content_ok", false))),
		"ランナー (runners): %s" % _fmt_path(str(paths.get("runner_dir", "")), bool(info.get("runner_ok", false))),
		"Python: %s" % _fmt_path(str(paths.get("python_path", "")), bool(info.get("python_ok", false))),
		"C ランナー (任意): %s" % ("利用可能" if c_runner_ok else "未導入"),
		"保存先 (user://): %s" % _fmt_path(str(paths.get("user_dir", "")), bool(info.get("user_dir_ok", false))),
		"zip 未展開の疑い: %s" % ("はい" if bool(info.get("zip_suspected", false)) else "いいえ"),
	])
	if issues.is_empty():
		lines.append("検出された問題: なし")
	else:
		lines.append("検出された問題:")
		for issue_var: Variant in issues:
			if issue_var is Dictionary:
				var issue: Dictionary = issue_var
				lines.append("  - [%s] %s" % [str(issue.get("code", "")), str(issue.get("title", ""))])
	return "\n".join(lines)


static func _fmt_path(path_text: String, ok: bool) -> String:
	if path_text == "":
		return "（見つかりません）"
	return "%s（%s）" % [path_text, "OK" if ok else "利用不可"]
