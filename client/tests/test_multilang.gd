extends RefCounted
## 段階 11-B 多言語の土台のテスト。
## 本物の保存先や教材には触れず、専用の一時フォルダだけを使う。

const TEST_ROOT := "user://test_multilang_tmp"
const TEST_FREEDEV := "user://test_multilang_tmp/freedev"
const TEST_PROJECTS := "user://test_multilang_tmp/projects"
const TEST_PROGRESS := "user://test_multilang_tmp/progress/progress.json"
const TEST_SETTINGS := "user://test_multilang_tmp/settings/settings.json"
const TEST_RUNNERS := "user://test_multilang_tmp/runners"
const TEST_CONTENT := "user://test_multilang_tmp/content"


static func run_all(tree: SceneTree, check_fn: Callable) -> void:
	_remove_dir(TEST_ROOT)
	_test_runner_client(check_fn)
	await _test_game_runner_session(tree, check_fn)
	_test_freedev_store_multilang(check_fn)
	await _test_freedev_challenges_multilang(tree, check_fn)
	_test_content_db_platforms(check_fn)
	_test_startup_check_optional(check_fn)
	await _test_error_help_and_warnings(tree, check_fn)
	await _test_c_editor(tree, check_fn)
	await _test_basic_task(tree, check_fn)
	await _test_editor_multilang_config_and_notes(tree, check_fn)
	await _test_main_freedev_multilang(tree, check_fn)
	_remove_dir(TEST_ROOT)


static func _remove_dir(path: String) -> void:
	var dir: DirAccess = DirAccess.open(path)
	if dir == null:
		return
	dir.include_hidden = true
	for sub: String in dir.get_directories():
		_remove_dir(path.path_join(sub))
	for file_name: String in dir.get_files():
		dir.remove(file_name)
	DirAccess.remove_absolute(path)


static func _write_text(path: String, text: String) -> void:
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var file: FileAccess = FileAccess.open(path, FileAccess.WRITE)
	if file != null:
		file.store_string(text)
		file.close()


static func _await_condition(tree: SceneTree, predicate: Callable, timeout_msec: int) -> bool:
	var deadline: int = Time.get_ticks_msec() + timeout_msec
	while not bool(predicate.call()) and Time.get_ticks_msec() < deadline:
		await tree.process_frame
	return bool(predicate.call())


static func _test_runner_client(check_fn: Callable) -> void:
	print("[Multilang RunnerClient]")
	# 1) runner_name の既定・許可・拒否
	check_fn.call(RunnerClient.runner_name({}) == "python", "runner なし・files なしは既定の python")
	check_fn.call(RunnerClient.runner_name({"code": "print(1)"}) == "python", "Python 依頼の既定は python")
	check_fn.call(RunnerClient.runner_name({"files": {"index.html": ""}}) == "web", "runner なし・files ありは web")
	check_fn.call(RunnerClient.runner_name({"runner": "python"}) == "python", "runner=python を許可")
	check_fn.call(RunnerClient.runner_name({"runner": "web"}) == "web", "runner=web を許可")
	check_fn.call(RunnerClient.runner_name({"runner": "c"}) == "c", "runner=c を許可")
	check_fn.call(RunnerClient.runner_name({"runner": "ruby"}) == "", "知らない runner は空文字（拒否）")
	check_fn.call(RunnerClient.runner_name({"runner": "../python"}) == "", "パスを含む runner は拒否")
	check_fn.call(RunnerClient.runner_name({"runner": ""}) == "", "空文字の runner は拒否")
	check_fn.call(RunnerClient.runner_name({"runner": 123}) == "", "文字列でない runner は拒否")

	# 2) KIND_LABELS の新しい kind
	for kind_key: String in ["compile", "link", "undefined", "warning", "environment"]:
		check_fn.call(RunnerClient.KIND_LABELS.has(kind_key), "KIND_LABELS に %s がある" % kind_key)
	var compile_lines: PackedStringArray = RunnerClient.describe_error({
		"kind": "compile", "name": "SyntaxError", "message": "expected ';'", "file": "main.c", "line": 3, "column": 10,
	})
	check_fn.call(compile_lines[0] == "コンパイルエラー：SyntaxError" and "main.c の 3 行目（10 文字目）" in compile_lines[1],
		"新しい kind でも describe_error が見出しと場所を整形する")

	# 3) 知らない runner で BadRequest
	var client := RunnerClient.new()
	var bad_res: Dictionary = client.run({"runner": "ruby", "code": "puts 1"})
	var bad_err_var: Variant = bad_res.get("error")
	var bad_err: Dictionary = bad_err_var if bad_err_var is Dictionary else {}
	check_fn.call(not bool(bad_res.get("ok", true))
		and str(bad_err.get("kind", "")) == "crash"
		and str(bad_err.get("name", "")) == "BadRequest",
		"知らない runner は crash / BadRequest を返す")

	# 4) C の runner.py がないときは environment / LanguageNotReady
	var no_c_dir: String = ProjectSettings.globalize_path(TEST_RUNNERS + "_without_c")
	_write_text(no_c_dir.path_join("python/runner.py"), "# dummy\n")
	var no_c_client := RunnerClient.new()
	no_c_client.runner_dir = no_c_dir
	var c_res: Dictionary = no_c_client.run({"runner": "c", "code": "int main(void) { return 0; }"})
	var c_err_var: Variant = c_res.get("error")
	var c_err: Dictionary = c_err_var if c_err_var is Dictionary else {}
	check_fn.call(not bool(c_res.get("ok", true))
		and str(c_err.get("kind", "")) == "environment"
		and str(c_err.get("name", "")) == "LanguageNotReady"
		and str(c_err.get("message", "")) == RunnerClient.LANGUAGE_NOT_READY_MESSAGE,
		"c の runner.py がないときは environment / LanguageNotReady を返す")

	# 5) Python の既定実行が今と同じように動く
	var py_res: Dictionary = client.run({"code": "print('default-py')", "timeout": 10})
	check_fn.call(bool(py_res.get("ok", false)) and str(py_res.get("stdout", "")) == "default-py\n",
		"runner 省略時は今と同じ Python で実行できる")

	# 6) 子プロセスに渡す依頼 JSON から "runner" を除くことをダミーランナーで検証
	var fake_runner_dir: String = ProjectSettings.globalize_path(TEST_RUNNERS)
	var probe_py: String = fake_runner_dir.path_join("python/runner.py")
	_write_text(probe_py, """import json, sys
req_path = sys.argv[sys.argv.index("--request-file") + 1]
res_path = sys.argv[sys.argv.index("--response-file") + 1]
with open(req_path, "r", encoding="utf-8") as f:
    req = json.load(f)
with open(res_path, "w", encoding="utf-8") as f:
    json.dump({
        "protocol": 1, "ok": True,
        "stdout": "has_runner=" + str("runner" in req),
        "stderr": "", "truncated": False, "exit_code": 0, "error": None,
    }, f)
""")
	var probe_client := RunnerClient.new()
	probe_client.runner_dir = fake_runner_dir
	var probe_res: Dictionary = probe_client.run({"runner": "python", "code": "print(1)"})
	check_fn.call(bool(probe_res.get("ok", false)) and str(probe_res.get("stdout", "")) == "has_runner=False",
		"子プロセスへ渡す依頼 JSON から runner キーを除く: " + str(probe_res))


static func _test_game_runner_session(tree: SceneTree, check_fn: Callable) -> void:
	print("[Multilang GameRunnerSession]")
	check_fn.call(GameRunnerSession.code_extension_for("python") == "py"
		and GameRunnerSession.code_extension_for("c") == "c",
		"一時ファイルの拡張子を runner に合わせる（python=.py, c=.c）")

	# 1) 知らない runner は BadRequest で session_started を返す
	var bad_session := GameRunnerSession.new()
	var bad_box: Dictionary = {"done": false, "resp": {}}
	bad_session.session_started.connect(func(resp: Dictionary) -> void:
		bad_box["done"] = true
		bad_box["resp"] = resp)
	var bad_ok: bool = bad_session.start("x", {"runner": "unknown"})
	await _await_condition(tree, func() -> bool: return bool(bad_box["done"]), 2000)
	var bad_resp: Dictionary = bad_box["resp"]
	var bad_err_var: Variant = bad_resp.get("error")
	var bad_err: Dictionary = bad_err_var if bad_err_var is Dictionary else {}
	check_fn.call(not bad_ok and bool(bad_box["done"])
		and not bool(bad_resp.get("ok", true))
		and str(bad_err.get("kind", "")) == "crash"
		and str(bad_err.get("name", "")) == "BadRequest",
		"GameRunnerSession：知らない runner は crash / BadRequest で session_started を返す")

	# 2) c の runner.py がないときは environment / LanguageNotReady で session_started を返す
	var c_session := GameRunnerSession.new()
	var no_c_dir: String = ProjectSettings.globalize_path(TEST_RUNNERS + "_without_c")
	_write_text(no_c_dir.path_join("python/runner.py"), "# dummy\n")
	c_session.runner_dir = no_c_dir
	var c_box: Dictionary = {"done": false, "resp": {}}
	c_session.session_started.connect(func(resp: Dictionary) -> void:
		c_box["done"] = true
		c_box["resp"] = resp)
	var c_ok: bool = c_session.start("int update(void) { return 0; }", {"runner": "c"})
	await _await_condition(tree, func() -> bool: return bool(c_box["done"]), 2000)
	var c_resp: Dictionary = c_box["resp"]
	var c_err_var: Variant = c_resp.get("error")
	var c_err: Dictionary = c_err_var if c_err_var is Dictionary else {}
	check_fn.call(not c_ok and bool(c_box["done"])
		and not bool(c_resp.get("ok", true))
		and str(c_err.get("kind", "")) == "environment"
		and str(c_err.get("name", "")) == "LanguageNotReady"
		and str(c_err.get("message", "")) == RunnerClient.LANGUAGE_NOT_READY_MESSAGE,
		"GameRunnerSession：c の runner.py がないときは environment / LanguageNotReady で started を返す")

	# 3) ダミーの c/runner.py を使って、一時コードファイルの拡張子が .c になることを確認
	var fake_runner_dir: String = ProjectSettings.globalize_path(TEST_RUNNERS)
	var probe_c: String = fake_runner_dir.path_join("c/runner.py")
	_write_text(probe_c, """import json, sys
line = sys.stdin.readline()
req = json.loads(line)
resp = {
    "protocol": 1, "op": "init", "ok": True,
    "stdout": req.get("code_file", ""),
    "stderr": "", "truncated": False, "elapsed_ms": 0, "error": None,
}
sys.stdout.write(json.dumps(resp) + "\\n")
sys.stdout.flush()
sys.stdin.readline()
""")
	var probe_session := GameRunnerSession.new()
	probe_session.runner_dir = fake_runner_dir
	var probe_box: Dictionary = {"done": false, "resp": {}}
	probe_session.session_started.connect(func(resp: Dictionary) -> void:
		probe_box["done"] = true
		probe_box["resp"] = resp)
	probe_session.start("int main(void) { return 0; }", {"runner": "c"})
	await _await_condition(tree, func() -> bool: return bool(probe_box["done"]), 10000)
	var probe_resp: Dictionary = probe_box["resp"]
	var code_file_sent: String = str(probe_resp.get("stdout", ""))
	probe_session.stop(true)
	check_fn.call(bool(probe_resp.get("ok", false)) and code_file_sent.ends_with(".c"),
		"GameRunnerSession：runner=c では一時ファイルが .c で作られる: " + code_file_sent)


static func _test_freedev_store_multilang(check_fn: Callable) -> void:
	print("[Multilang FreeDevStore]")
	var db := ContentDB.new()
	db.load_catalog()
	var genre_cfg: Dictionary = db.get_genre_config("snake")
	check_fn.call(FreeDevStore.CODE_FILE == "main.py" and FreeDevStore.SCHEMA_VERSION == 1,
		"FreeDevStore の定数 CODE_FILE=main.py と SCHEMA_VERSION=1 が保たれている")

	# 1) 既存の Python 作品（main.py）が4引数コンストラクターのまま読み書きできる
	var py_store := FreeDevStore.new(TEST_FREEDEV, "python", "snake", genre_cfg)
	var py_id: String = py_store.create_project("既存の Python 作品", "print('legacy')\n")
	check_fn.call(py_id != ""
		and FileAccess.file_exists(py_store.project_dir(py_id).path_join("main.py"))
		and str(py_store.load_project(py_id).get("code", "")) == "print('legacy')\n",
		"Python の既存作品が main.py に保存されそのまま読める")
	var py_code_store := FreeDevCodeStore.new(py_store, py_id)
	check_fn.call(py_code_store.file_name == "main.py" and py_code_store.load_code() == "print('legacy')\n",
		"FreeDevCodeStore も既定で main.py を扱う")

	# 2) C の自由開発作品は main.c に保存され、main.py は作られない
	var c_store := FreeDevStore.new(TEST_FREEDEV, "c", "snake", genre_cfg, "main.c")
	var c_id: String = c_store.create_project("C の作品", "int update(void) { return 0; }\n")
	check_fn.call(c_id != ""
		and c_store.get_code_path(c_id).ends_with("main.c")
		and FileAccess.file_exists(c_store.project_dir(c_id).path_join("main.c"))
		and not FileAccess.file_exists(c_store.project_dir(c_id).path_join("main.py")),
		"C の自由開発作品が main.c に保存される")
	var c_code_store := FreeDevCodeStore.new(c_store, c_id)
	check_fn.call(c_code_store.file_name == "main.c"
		and c_code_store.save_code("int update(void) { return 1; }\n")
		and str(c_store.load_project(c_id).get("code", "")) == "int update(void) { return 1; }\n",
		"FreeDevCodeStore もインスタンスの main.c で読み書きできる")


static func _test_freedev_challenges_multilang(tree: SceneTree, check_fn: Callable) -> void:
	print("[Multilang FreeDevChallenge]")
	var db := ContentDB.new()
	db.load_catalog()
	var genre_cfg: Dictionary = db.get_genre_config("snake")
	var challenge: Dictionary = {
		"id": "c-test-multilang",
		"title": "多言語お題テスト",
		"summary": "テスト用お題",
		"concepts": ["分岐"],
		"hints": ["Python 向けの既定ヒント"],
		"hints_by_language": {
			"c": ["C 向けの専用ヒント1", "C 向けの専用ヒント2"],
		},
		"config": {"board": {"width": 20, "height": 15, "initial_length": 3, "obstacles": []},
			"rules": {"wall_mode": "solid", "target_count": 1, "bonus_enabled": false}, "drones": []},
		"goal": {"max_ticks": 100, "min_score": 10},
		"seeds": [101],
		"samples": {"python": "challenge_samples/python/c01_wall_wrap.py", "c": "challenge_samples/c/c01.c"},
	}

	var c_hints: Array = FreeDevChallengePanel.hints_for(challenge, "c")
	var py_hints: Array = FreeDevChallengePanel.hints_for(challenge, "python")
	check_fn.call(c_hints.size() == 2 and str(c_hints[0]) == "C 向けの専用ヒント1",
		"お題に hints_by_language[言語] があればそちらを使う")
	check_fn.call(py_hints.size() == 1 and str(py_hints[0]) == "Python 向けの既定ヒント",
		"hints_by_language にない言語は既定の hints にフォールバックする")
	check_fn.call(FreeDevChallengePanel.sample_path_for(challenge, "c") == "challenge_samples/c/c01.c",
		"お題の言語別見本パスを取れる")

	var panel := FreeDevChallengePanel.new()
	var list: Array[Dictionary] = [challenge]
	panel.setup(list, genre_cfg, "int update(void) { return 0; }", "c-test-multilang", "c", "c")
	tree.root.add_child(panel)
	await tree.process_frame
	panel.show_next_hint()
	check_fn.call("C 向けの専用ヒント1" in panel.hint_label.text,
		"FreeDevChallengePanel が言語別のヒントを表示する")

	# runner="c" が GameRunnerSession に渡り、LanguageNotReady で終わることを検証
	panel.judge()
	await _await_condition(tree, func() -> bool: return not panel.last_report.is_empty(), 5000)
	var results_var: Variant = panel.last_report.get("results", [])
	var results: Array = results_var if results_var is Array else []
	var first_err: Dictionary = {}
	if not results.is_empty() and results[0] is Dictionary:
		var err_var: Variant = (results[0] as Dictionary).get("error")
		if err_var is Dictionary:
			first_err = err_var
	check_fn.call(not bool(panel.last_report.get("passed", true))
		and str(first_err.get("kind", "")) == "environment"
		and str(first_err.get("name", "")) == "LanguageNotReady",
		"お題の判定に runner=c が渡され、未導入なら LanguageNotReady で返る: " + str(panel.last_report))
	panel.queue_free()
	await tree.process_frame


static func _test_content_db_platforms(check_fn: Callable) -> void:
	print("[Multilang ContentDB platforms]")
	var no_platforms: Dictionary = {"id": "python", "status": "in_development"}
	check_fn.call(ContentDB.is_selectable(no_platforms, "windows")
		and ContentDB.is_selectable(no_platforms, "browser")
		and ContentDB.status_label(no_platforms, "browser") == "開発中",
		"platforms がない言語はどの環境でも使える")

	var win_only: Dictionary = {"id": "c", "status": "in_development", "platforms": ["windows"]}
	check_fn.call(ContentDB.is_selectable(win_only, "windows")
		and ContentDB.status_label(win_only, "windows") == "開発中",
		"platforms に含まれる環境（windows）では選べる")
	check_fn.call(not ContentDB.is_selectable(win_only, "browser")
		and ContentDB.status_label(win_only, "browser") == "準備中",
		"platforms に含まれない環境（browser）では選べず「準備中」")

	var browser_only: Dictionary = {"id": "web", "status": "available", "platforms": ["browser"]}
	check_fn.call(ContentDB.is_selectable(browser_only, "browser")
		and ContentDB.status_label(browser_only, "browser") == ""
		and not ContentDB.is_selectable(browser_only, "windows")
		and ContentDB.status_label(browser_only, "windows") == "準備中",
		"platforms=[browser] は browser で選べて windows では「準備中」")

	var planned_both: Dictionary = {"id": "c", "status": "planned", "platforms": ["windows", "browser"]}
	check_fn.call(not ContentDB.is_selectable(planned_both, "windows")
		and not ContentDB.is_selectable(planned_both, "browser")
		and ContentDB.status_label(planned_both, "windows") == "準備中",
		"status が planned の言語は platforms に入っていても選べない")


static func _test_startup_check_optional(check_fn: Callable) -> void:
	print("[Multilang StartupCheck optional]")
	var report_no_c: Dictionary = StartupCheck.run({"c_runner_available": false})
	var opt_no_c_var: Variant = report_no_c.get("optional")
	var opt_no_c: Dictionary = opt_no_c_var if opt_no_c_var is Dictionary else {}
	var c_info_no_var: Variant = opt_no_c.get("c_runner")
	var c_info_no: Dictionary = c_info_no_var if c_info_no_var is Dictionary else {}
	check_fn.call(bool(report_no_c.get("ok", false))
		and (report_no_c.get("issues", []) as Array).is_empty()
		and not bool(c_info_no.get("available", true))
		and "C ランナー (任意): 未導入" in str(report_no_c.get("diagnostics", "")),
		"C の部品がなくても ok と issues に影響せず、optional と診断情報に反映される")

	# 実ファイルで runners/c/runner.py がないフォルダを検査（ok に影響しない）
	var no_c_runner_dir: String = ProjectSettings.globalize_path(TEST_RUNNERS + "_no_c")
	_write_text(no_c_runner_dir.path_join("python/runner.py"), "# dummy\n")
	var report_dir_no_c: Dictionary = StartupCheck.run({"runner_dir": no_c_runner_dir})
	var opt_dir_no_c: Dictionary = report_dir_no_c.get("optional", {})
	var c_info_dir_no: Dictionary = opt_dir_no_c.get("c_runner", {})
	check_fn.call(bool(report_dir_no_c.get("ok", false))
		and not bool(c_info_dir_no.get("available", true)),
		"runners/c/runner.py がないフォルダでも ok=true のまま optional.c_runner.available が false になる")

	# 実ファイルで runners/c/runner.py があるフォルダを検査
	var fake_runner_dir: String = ProjectSettings.globalize_path(TEST_RUNNERS)
	_write_text(fake_runner_dir.path_join("python/runner.py"), "# dummy\n")
	_write_text(fake_runner_dir.path_join("c/runner.py"), "# dummy\n")
	var report_with_c: Dictionary = StartupCheck.run({"runner_dir": fake_runner_dir})
	var opt_with_c: Dictionary = report_with_c.get("optional", {})
	var c_info_yes: Dictionary = opt_with_c.get("c_runner", {})
	check_fn.call(bool(report_with_c.get("ok", false))
		and bool(c_info_yes.get("available", false))
		and "C ランナー (任意): 利用可能" in str(report_with_c.get("diagnostics", "")),
		"runners/c/runner.py があるときは optional.c_runner.available が true で診断情報に利用可能と出る")


static func _test_error_help_and_warnings(tree: SceneTree, check_fn: Callable) -> void:
	print("[Multilang ErrorHelp, warnings & environment stats]")
	var help := ErrorHelp.new({
		"errors": [{
			"name": "UninitializedVariable",
			"kind": "warning",
			"python_error": true,
			"title": "初期化していない変数",
			"meaning": "値を入れる前に変数を使っています。",
			"hints": ["変数の宣言を見よう。", "初期値を入れよう。"],
			"cause": "初期値を入れずに読み取りました。",
			"fix": "int x = 0; のように初期値を入れます。",
		}],
	})

	# 1) compile / link / undefined は syntax / runtime と同じく読み方の案内を出す
	for kind_name: String in ["compile", "link", "undefined"]:
		var resolved: Dictionary = help.resolve({"kind": kind_name, "name": "UnknownForTest", "message": "detail"})
		var hints: PackedStringArray = resolved.get("hints", PackedStringArray())
		check_fn.call(not bool(resolved.get("found", true))
			and bool(resolved.get("python_error", false))
			and bool(resolved.get("is_learner_error", false))
			and hints.size() >= 1,
			"未登録の %s エラーでも読み方の案内を出す" % kind_name)

	# 2) environment は学習者のエラーとして扱わない
	var env_resolved: Dictionary = help.resolve({
		"kind": "environment", "name": "LanguageNotReady", "message": RunnerClient.LANGUAGE_NOT_READY_MESSAGE,
	})
	check_fn.call(not bool(env_resolved.get("python_error", true))
		and not bool(env_resolved.get("is_learner_error", true))
		and (env_resolved.get("hints", PackedStringArray()) as PackedStringArray).is_empty(),
		"environment は学習者のエラーとして扱わずヒントも出さない")

	# 3) EditorScreen での warnings 表示と、warnings なし時の互換性、environment が統計に入らないこと
	var db := ContentDB.new()
	db.load_catalog()
	var python: Dictionary = db.get_languages()[0]
	var snake: Dictionary = db.get_genres_for("python")[0]
	var screen := EditorScreen.new()
	screen.setup(db, python, snake, TEST_PROJECTS)
	screen.error_help = help
	var progress := ProgressStore.new(TEST_PROGRESS)
	progress.load_data()
	screen.error_occurred.connect(func(err_name: String) -> void: progress.record_error_event("c", err_name, false))
	screen.error_resolved.connect(func(err_name: String) -> void: progress.record_error_event("c", err_name, true))
	tree.root.add_child(screen)
	await tree.process_frame

	# warnings なし -> 出力は今と同じ
	screen.show_result({"ok": true, "stdout": "hello\n", "stderr": "", "truncated": false, "exit_code": 0, "error": null})
	check_fn.call(screen.output_box.text == "hello\n", "warnings がないときは出力表示が今と同じ")

	# warnings あり・error なし -> 出力はそのまま、エラー欄に警告を場所つき・解説つきで出す
	screen.show_result({
		"ok": true, "stdout": "42\n", "stderr": "", "truncated": false, "exit_code": 0, "error": null,
		"warnings": [
			{"kind": "warning", "name": "UninitializedVariable", "message": "variable 'x' is uninitialized", "file": "main.c", "line": 4, "column": 12},
			{"kind": "warning", "name": "OtherWarn", "message": "unused variable 'y'", "file": "main.c", "line": 6, "column": null},
		],
	})
	var warn_text: String = screen.error_view.get_parsed_text()
	check_fn.call(screen.output_box.text == "42\n", "警告はプログラムの出力に混ぜない")
	check_fn.call("警告：UninitializedVariable" in warn_text
		and "main.c の 4 行目（12 文字目）" in warn_text
		and "初期化していない変数" in warn_text
		and "警告：OtherWarn（main.c の 6 行目）" in warn_text,
		"warnings があり error がないときは場所・解説つきで警告が全部出る: " + warn_text)
	check_fn.call(screen.hint_button.visible and not screen.can_show_answer(), "警告でもヒントを1つずつ見られる")
	check_fn.call((progress.data.get("error_stats", {}) as Dictionary).is_empty(), "警告はエラーの統計に入らない")

	# environment エラーは発生時も解決時も統計に入らない
	screen.show_result({
		"ok": false, "stdout": "", "stderr": "", "truncated": false, "exit_code": null,
		"error": {"kind": "environment", "name": "LanguageNotReady", "message": RunnerClient.LANGUAGE_NOT_READY_MESSAGE,
			"file": null, "line": null, "column": null, "traceback": []},
	})
	check_fn.call(not screen.hint_button.visible and not screen.answer_button.visible,
		"environment エラーでは学習用ヒントボタンを出さない")
	screen.show_result({"ok": true, "stdout": "ok\n", "stderr": "", "truncated": false, "exit_code": 0, "error": null})
	var stats_after_env: Dictionary = progress.data.get("error_stats", {})
	check_fn.call(stats_after_env.is_empty(),
		"environment エラーは発生も解決もエラー統計に入らない: " + str(stats_after_env))

	# 対照: 通常のエラーは統計に入る
	screen.show_result({
		"ok": false, "stdout": "", "stderr": "", "truncated": false, "exit_code": 1,
		"error": {"kind": "compile", "name": "SyntaxError", "message": "expected ';'",
			"file": "main.c", "line": 1, "column": 5, "traceback": []},
	})
	var stats_after_compile: Dictionary = progress.data.get("error_stats", {})
	var c_stats: Dictionary = stats_after_compile.get("c", {})
	check_fn.call(c_stats.has("SyntaxError"), "通常の compile エラーはエラー統計に入る")

	screen.queue_free()
	await tree.process_frame


static func _test_editor_multilang_config_and_notes(tree: SceneTree, check_fn: Callable) -> void:
	print("[Multilang EditorScreen config & notes]")
	# 1) 補足文が Python とウェブでは今とまったく同じ、C では表示名から組み立てられる
	var limit_err: Dictionary = {"kind": "limit", "name": "UnknownLimit", "message": "x"}
	var limit_help: Dictionary = {"python_error": false, "kind": "limit", "meaning": "上限を超えました。"}
	check_fn.call(EditorScreen._non_python_error_note(limit_err, limit_help, "Python")
		== "（これは Python のエラーではなく、このゲームの制限です）",
		"Python の補足文は今とまったく同じ")
	check_fn.call(EditorScreen._non_python_error_note(limit_err, limit_help, "JavaScript")
		== "（これは JavaScript のエラーではなく、このゲームの制限です）",
		"ウェブの補足文は今とまったく同じ")
	check_fn.call(EditorScreen._non_python_error_note(limit_err, limit_help, "C 言語")
		== "（これは C 言語 のエラーではなく、このゲームの制限です）",
		"C 言語の補足文は表示名から組み立てられる")

	# 2) editor.json の任意項目 stdin_label / drone_template / drone_function_pattern
	var content_dir: String = _setup_fake_content(true)
	var fake_db := ContentDB.new()
	fake_db.load_catalog(content_dir)
	var c_lang: Dictionary = {"id": "c", "name": "C 言語", "runner": "c", "status": "in_development"}
	var snake_genre: Dictionary = {"id": "snake", "name": "スネーク"}

	var c_screen := EditorScreen.new()
	c_screen.setup(fake_db, c_lang, snake_genre, TEST_PROJECTS)
	tree.root.add_child(c_screen)
	await tree.process_frame
	var has_custom_stdin: bool = false
	for cap: Label in c_screen._caption_labels:
		if cap.text == "入力（標準入力から1行ずつ読みます）":
			has_custom_stdin = true
	check_fn.call(has_custom_stdin, "editor.json の stdin_label が入力欄の見出しに使われる")
	check_fn.call(c_screen._runner_name() == "c", "EditorScreen が言語の runner を保持する")
	check_fn.call(not c_screen._has_drone_function(), "C の初期コードには update_drone がない")
	c_screen.editor.text = "int update_drone(const GameState *s, const Drone *d) { return 0; }\n"
	check_fn.call(c_screen._has_drone_function(), "editor.json の drone_function_pattern で C の関数を検出できる")
	check_fn.call("int update_drone(" in c_screen._drone_template(), "editor.json の drone_template を使える")
	c_screen.queue_free()
	await tree.process_frame


static func _test_main_freedev_multilang(tree: SceneTree, check_fn: Callable) -> void:
	print("[Multilang Main freedev entry & file_name]")
	var scene: PackedScene = load("res://scenes/main.tscn")
	var main: Node = scene.instantiate()
	main.project_root = TEST_PROJECTS
	main.progress_path = TEST_PROGRESS
	main.freedev_root = TEST_FREEDEV
	main.settings_path = TEST_SETTINGS
	tree.root.add_child(main)
	await tree.process_frame
	if main.onboarding_panel != null:
		main.onboarding_panel.close(true)
		await tree.process_frame

	# 1) 実教材：Python には自由開発入口が出る
	var py_lang: Dictionary = main.content.get_languages()[0]
	var py_snake: Dictionary = main.content.get_genres_for("python")[0]
	main.selected_language = py_lang
	main.show_course(py_snake)
	check_fn.call(main.freedev_button != null and main.freedev_button.disabled,
		"Python のスネークコースでは今と同じく自由開発ボタンが出て未クリア時は押せない")

	# 2) C に samples["c"] がないときは自由開発入口を出さない
	var content_no_c_sample: String = _setup_fake_content(false)
	main.content.load_catalog(content_no_c_sample)
	var c_lang: Dictionary = main.content.get_languages()[0]
	var c_snake: Dictionary = main.content.get_genres_for("c")[0]
	main.selected_language = c_lang
	main.show_course(c_snake)
	check_fn.call(main.freedev_button == null,
		"samples[言語] を持つお題がない言語では自由開発の入口を出さない")

	# 3) C に samples["c"] があるときは自由開発入口が出て、main.c に保存される
	var content_with_c_sample: String = _setup_fake_content(true)
	main.content.load_catalog(content_with_c_sample)
	main.selected_language = main.content.get_languages()[0]
	main.show_course(main.content.get_genres_for("c")[0])
	check_fn.call(main.freedev_button != null,
		"samples[言語] を持つお題がある言語では自由開発の入口を出す")
	var store: FreeDevStore = main._freedev_store()
	var created_id: String = store.create_project("C の自由開発", "int main(void) { return 0; }\n")
	check_fn.call(store.code_file == "main.c"
		and created_id != ""
		and FileAccess.file_exists(store.project_dir(created_id).path_join("main.c")),
		"main._freedev_store() が editor.json の file_name（main.c）を使って保存する")

	main.queue_free()
	await tree.process_frame


static func _setup_fake_content(with_c_sample: bool) -> String:
	var dir_path: String = ProjectSettings.globalize_path(TEST_CONTENT + ("_with_sample" if with_c_sample else "_no_sample"))
	_write_text(dir_path.path_join("catalog.json"), JSON.stringify({
		"version": 1,
		"languages": [{
			"id": "c", "name": "C 言語", "description": "C", "runner": "c",
			"status": "in_development", "platforms": ["windows"],
		}],
		"genres": [{
			"id": "snake", "name": "スネーク", "description": "テスト",
			"languages": ["c"], "status": "in_development",
		}],
	}))
	_write_text(dir_path.path_join("languages/c/editor.json"), JSON.stringify({
		"version": 1,
		"file_name": "main.c",
		"timeout": 5,
		"stdin_label": "入力（標準入力から1行ずつ読みます）",
		"drone_template": "\nint update_drone(const GameState *s, const Drone *d) {\n    return d->dir;\n}\n",
		"drone_function_pattern": "(?m)\\bint\\s+update_drone\\s*\\(",
		"starter_code": "int main(void) { return 0; }\n",
	}))
	_write_text(dir_path.path_join("languages/c/errors.json"), JSON.stringify({"version": 1, "language": "c", "errors": []}))
	_write_text(dir_path.path_join("curriculum/c/snake/course.json"), JSON.stringify({
		"title": "C スネーク", "description": "テスト",
		"units": [{"id": "u01", "title": "入門", "lessons": ["l01"]}],
	}))
	_write_text(dir_path.path_join("curriculum/c/snake/lessons/l01/lesson.json"), JSON.stringify({
		"id": "l01", "title": "最初の一歩", "concepts": [], "sections": [],
		"task": {"prompt": "", "starter": "starter.c", "tests": []}, "quiz": [],
	}))
	_write_text(dir_path.path_join("curriculum/c/snake/lessons/l01/starter.c"), "int main(void) { return 0; }\n")
	var real_db := ContentDB.new()
	real_db.load_catalog()
	var snake_cfg_path: String = real_db.root_dir.path_join("genres/snake/config.json")
	_write_text(dir_path.path_join("genres/snake/config.json"), FileAccess.get_file_as_string(snake_cfg_path))
	var samples: Dictionary = {"python": "challenge_samples/python/c01_wall_wrap.py"}
	if with_c_sample:
		samples["c"] = "challenge_samples/c/c01_wall_wrap.c"
	_write_text(dir_path.path_join("genres/snake/challenges.json"), JSON.stringify({
		"version": 1,
		"genre": "snake",
		"challenges": [{
			"id": "c01-wall-wrap", "title": "テストお題", "summary": "概要", "concepts": [], "hints": ["ヒント"],
			"config": {"board": {"width": 20, "height": 15, "initial_length": 3, "obstacles": []},
				"rules": {"wall_mode": "solid", "target_count": 1, "bonus_enabled": false}, "drones": []},
			"goal": {"max_ticks": 100, "min_score": 10}, "seeds": [101], "samples": samples,
		}],
	}))
	return dir_path


## その文字に付く色（色が変わる位置だけが記録されているので、手前でいちばん近いものを探す）。
static func _color_at(code_edit: CodeEdit, line: int, needle: String) -> Color:
	var column: int = code_edit.get_line(line).find(needle)
	var found: Color = Color.BLACK
	var nearest: int = -1
	var marks: Dictionary = code_edit.syntax_highlighter.get_line_syntax_highlighting(line)
	for at: int in marks:
		if at <= column and at > nearest:
			nearest = at
			found = marks[at]["color"]
	return found


## C 用の設定（content/languages/c/）で、コンパイルのボタン・補完・エラーと警告の表示を確かめる。C のランナーは動かさない。
## 基本課題と応用課題：コードは別々に保存し、基本課題に合格しても進捗には入れない。
static func _test_basic_task(tree: SceneTree, check_fn: Callable) -> void:
	print("[C Basic task]")
	var content := ContentDB.new()
	content.load_catalog()
	var c_lang: Dictionary = {}
	for one: Dictionary in content.get_languages():
		if one["id"] == "c":
			c_lang = one
	var genre: Dictionary = content.get_genres_for("c")[0]
	var lesson_data: Dictionary = content.get_lesson("c", "snake", "c01-compile-main")
	var passed_ids: Array[String] = []
	var screen := EditorScreen.new()
	screen.setup(content, c_lang, genre, TEST_ROOT + "/basic", lesson_data)
	screen.lesson_task_passed.connect(func(id: String) -> void: passed_ids.append(id))
	tree.root.add_child(screen)
	await tree.process_frame
	var basic_starter: String = str(lesson_data.get("basic_starter_code", ""))
	check_fn.call(screen.basic_mode and basic_starter != "" and screen.editor.text == basic_starter,
		"初めて開いたときは基本課題から始まる")
	check_fn.call("基本課題" in screen.lesson_view.get_parsed_text() and "応用課題" in screen.lesson_view.get_parsed_text(),
		"基本課題と応用課題の両方の課題文が出る")
	check_fn.call(screen.grade_button.text == "基本課題を採点", "採点ボタンにどちらの課題かが出る")
	var ok_result: Dictionary = {"ok": true, "passed": true, "cases": [], "error": null}
	screen.show_grade_result(ok_result)
	check_fn.call(passed_ids.is_empty(), "基本課題に合格しても進捗には入らない")
	screen.editor.text = "// basic\n"
	screen.switch_task()
	check_fn.call(not screen.basic_mode and screen.editor.text == str(lesson_data.get("starter_code", "")),
		"応用課題は応用課題の最初のコードから始まる")
	check_fn.call(screen.store.slot == "c01-compile-main", "応用課題の保存先はこれまでと同じ")
	screen.show_grade_result(ok_result)
	check_fn.call(passed_ids == (["c01-compile-main"] as Array[String]), "応用課題に合格すると進捗に入る")
	screen.editor.text = "// main\n"
	screen.switch_task()
	check_fn.call(screen.basic_mode and screen.editor.text == "// basic\n", "基本課題に戻ると、書いたコードが残っている")
	screen.switch_task()
	check_fn.call(screen.editor.text == "// main\n" and not screen.is_dirty, "応用課題のコードも残っている")
	screen.queue_free()
	await tree.process_frame

	var python_lesson: Dictionary = content.get_lesson("python", "snake", "l01-print")
	check_fn.call(not python_lesson.has("basic_task") and not python_lesson.has("basic_starter_code"),
		"基本課題のない Python のレッスンは今までと同じ")


static func _test_c_editor(tree: SceneTree, check_fn: Callable) -> void:
	print("[C editor]")
	var db := ContentDB.new()
	db.load_catalog()
	var c_lang: Dictionary = {}
	for one: Dictionary in db.get_languages():
		if str(one.get("id", "")) == "c":
			c_lang = one
	var screen := EditorScreen.new()
	screen.setup(db, c_lang, db.get_genres_for("python")[0], TEST_PROJECTS + "_c")
	tree.root.add_child(screen)
	await tree.process_frame
	check_fn.call("int main(void)" in screen.editor.text, "C の最初のコードが入っている")
	check_fn.call(screen.compile_button != null and screen.compile_button.visible, "C ではコンパイルのボタンが出る")
	check_fn.call(screen.completion_candidates("prin").any(func(c: Dictionary) -> bool: return c["text"] == "printf"), "標準関数を補完できる")
	check_fn.call(screen.completion_candidates("stdb").any(func(c: Dictionary) -> bool: return c["text"] == "stdbool.h"), "ヘッダーを補完できる")
	screen.editor.text = "#include <stdio.h>\nint main(void) {\n    int x;\n    printf(\"%d\\n\", x);\n    return 0;\n}\n"

	check_fn.call(_color_at(screen.editor, 3, "%d") == SFTheme.CODE_STRING and _color_at(screen.editor, 3, ", x)") == SFTheme.CODE_SYMBOL
		and _color_at(screen.editor, 0, "stdio") == SFTheme.CODE_KEYWORD, "C：文字列の色は閉じた所で終わり、#include にも色が付く")

	# コンパイルだけの成功
	screen._compile_only = true
	screen.show_result({"ok": true, "stdout": "", "stderr": "", "error": null, "exit_code": null, "warnings": []})
	check_fn.call("コンパイルできました" in screen.status_label.text and "まだ動かしていません" in screen.output_box.text, "コンパイルだけの成功が分かる")

	# 警告：黄色の行、ヒント、カーソルは動かさない
	screen.editor.set_caret_line(0)
	var warning: Dictionary = {"kind": "warning", "name": "UninitializedVariable", "message": "variable 'x' is uninitialized when used here",
		"file": "main.c", "line": 4, "column": 20, "traceback": []}
	screen.show_result({"ok": true, "stdout": "0\n", "stderr": "", "error": null, "exit_code": 0, "warnings": [warning]})
	check_fn.call(screen.editor.get_line_background_color(3) == EditorScreen.WARNING_LINE_COLOR and screen.editor.get_caret_line() == 0, "警告の行は黄色で、カーソルは動かない")
	check_fn.call("「x」に値を入れる前" in str(screen.current_help.get("cause", "")), "警告の原因に変数の名前が入る")
	screen.show_next_hint()
	screen.show_result({"ok": true, "stdout": "0\n", "stderr": "", "error": null, "exit_code": 0, "warnings": [warning.duplicate()]})
	check_fn.call(screen.hints_shown == 1, "同じ警告が続く間は、見たヒントが残る")

	# 警告を直すと、類似問題に進める
	screen.show_result({"ok": true, "stdout": "0\n", "stderr": "", "error": null, "exit_code": 0, "warnings": []})
	check_fn.call(screen.practice_button.visible, "警告を直した後に類似問題に挑戦できる")

	# エラーと警告が一緒に出たとき
	screen.show_result({"ok": false, "stdout": "", "stderr": "", "exit_code": null, "warnings": [warning], "error": {"kind": "compile",
		"name": "UndeclaredIdentifier", "message": "use of undeclared identifier 'score'", "file": "main.c", "line": 5, "column": 3, "traceback": []}})
	var shown: String = screen.error_view.get_parsed_text()
	check_fn.call("コンパイルエラー：UndeclaredIdentifier" in shown and "use of undeclared identifier 'score'" in shown
		and "宣言していない名前" in shown and "警告：UninitializedVariable" in shown, "エラーの英語の文と日本語の説明、ほかの警告が一緒に出る: " + shown)
	check_fn.call(screen.editor.get_line_background_color(4) == EditorScreen.ERROR_LINE_COLOR, "エラーの行は赤い")
	screen.queue_free()
	await tree.process_frame

	var py_screen := EditorScreen.new()
	py_screen.setup(db, db.get_languages()[0], db.get_genres_for("python")[0], TEST_PROJECTS)
	tree.root.add_child(py_screen)
	await tree.process_frame
	py_screen.editor.text = "print('a', len(\"b\"))\n"
	check_fn.call(_color_at(py_screen.editor, 0, "a") == SFTheme.CODE_STRING and _color_at(py_screen.editor, 0, "len") == SFTheme.CODE_BUILTIN,
		"Python：文字列の色は閉じた所で終わる")
	check_fn.call(py_screen.compile_button == null, "Python にはコンパイルのボタンが出ない")
	py_screen.queue_free()
	await tree.process_frame
