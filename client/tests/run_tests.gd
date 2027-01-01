extends SceneTree
## ヘッドレスで実行するテスト。
## godot --headless --path client --script res://tests/run_tests.gd
## すべて成功したときだけ最後に GC_TESTS_PASSED を出力する（CI はこの文字列を確認する）。

var _failures := 0
var _count := 0


func _initialize() -> void:
	_run()


func _run() -> void:
	_test_content_db()
	_test_project_store()
	_test_describe_error()
	_test_runner_client()
	await _test_main_scene()
	await _test_editor_screen()
	_test_course_content()
	await _test_course_screen()
	await _test_lesson_grading()
	await _test_error_help()
	await _test_error_panel()
	_test_snake_game()
	_test_snake_golden()
	_test_genre_content()
	_test_describe_case_extended()
	await _test_game_runner_session()
	await _test_game_editor_screen()
	await _test_game_practice_lesson()
	var progress_core_script: GDScript = load("res://tests/test_progress_core.gd")
	progress_core_script.run_all(_check)
	var progress_ui_script: GDScript = load("res://tests/test_progress_ui.gd")
	await progress_ui_script.run_all(self, _check)
	var freedev_script: GDScript = load("res://tests/test_freedev.gd")
	await freedev_script.run_all(self, _check)
	var scout_script: GDScript = load("res://tests/test_scout.gd")
	scout_script.run_all(_check)
	var web_script: GDScript = load("res://tests/test_web.gd")
	await web_script.run_all(self, _check)
	var polish_script: GDScript = load("res://tests/test_polish.gd")
	await polish_script.run_all(self, _check)
	var multilang_script: GDScript = load("res://tests/test_multilang.gd")
	await multilang_script.run_all(self, _check)
	print("%d 件中 %d 件失敗" % [_count, _failures])
	if _failures == 0:
		print("GC_TESTS_PASSED")
	quit(1 if _failures > 0 else 0)


## 条件が満たされるまで、上限時間（ミリ秒）付きで待つ。CI が止まったままにならないようにする。
func _await_condition(predicate: Callable, timeout_msec: int) -> bool:
	var deadline: int = Time.get_ticks_msec() + timeout_msec
	while not bool(predicate.call()) and Time.get_ticks_msec() < deadline:
		await process_frame
	return bool(predicate.call())


func _check(condition: bool, description: String) -> void:
	_count += 1
	if condition:
		print("  OK   ", description)
	else:
		_failures += 1
		printerr("  FAIL ", description)


func _test_content_db() -> void:
	print("[ContentDB]")
	var db := ContentDB.new()
	_check(ContentDB.find_content_dir() != "", "content フォルダが見つかる")
	_check(db.load_catalog(), "catalog.json を読み込める: " + db.last_error)
	_check(db.get_languages().size() >= 1, "言語が1つ以上ある")
	_check(db.get_genres_for("python").size() >= 1, "Python のジャンルが1つ以上ある")
	_check(db.get_genres_for("no-such-language").is_empty(), "存在しない言語のジャンルは空")
	_check(not ContentDB.is_selectable({"status": "planned"}), "準備中は選べない")
	_check(ContentDB.is_selectable({"status": "in_development"}), "開発中は選べる")

	var editor_config := db.get_editor_config("python")
	_check(editor_config.get("file_name") == "main.py", "Python のエディタ設定を読み込める")
	_check("def" in editor_config.get("keywords", []), "キーワードに def がある")
	_check(db.get_editor_config("../python").is_empty(), "フォルダをまたぐ id は読まない")

	var bad := ContentDB.new()
	_check(not bad.load_catalog("res://no_such_dir"), "存在しないフォルダでは失敗する")
	_check(bad.last_error != "", "失敗したときはエラー文が入る")


func _test_main_scene() -> void:
	print("[Main scene]")
	_remove_dir(TEST_PROJECTS)
	_remove_dir(TEST_PROGRESS_DIR)
	var scene: PackedScene = load("res://scenes/main.tscn")
	_check(scene != null, "main.tscn を読み込める")
	if scene == null:
		return
	var main: Node = scene.instantiate()
	main.progress_path = TEST_PROGRESS_FILE
	root.add_child(main)
	await process_frame
	_check(main.current_screen == "title", "起動するとタイトル画面になる")

	main.show_language_select()
	_check(main.current_screen == "language_select", "言語選択画面に移れる")

	var python: Dictionary = main.content.get_languages()[0]
	main.show_genre_select(python)
	_check(main.current_screen == "genre_select", "ジャンル選択画面に移れる")
	_check(main.selected_language.get("id") == "python", "選んだ言語が記録される")

	main.project_root = TEST_PROJECTS
	main.show_editor(main.content.get_genres_for("python")[0])
	await process_frame
	_check(main.current_screen == "editor", "学習画面（エディタ）に移れる")
	_check(main.selected_genre.get("id") == "snake", "選んだジャンルが記録される")
	var screen: EditorScreen = main._screen_root.get_child(0) if main._screen_root.get_child_count() > 0 else null
	_check(screen != null, "エディタ画面が表示される")
	if screen != null:
		_check(not screen.has_lesson(), "「自由に書く」はレッスンなしで開く")
		screen.back_requested.emit()
		_check(main.current_screen == "course", "エディタの「戻る」でコース画面に戻る")

	main.queue_free()
	await process_frame
	_remove_dir(TEST_PROJECTS)
	_remove_dir(TEST_PROGRESS_DIR)


const TEST_PROJECTS := "user://test_projects"
const TEST_PROGRESS_DIR := "user://test_progress_main"
const TEST_PROGRESS_FILE := "user://test_progress_main/progress.json"


func _remove_dir(path: String) -> void:
	var dir := DirAccess.open(path)
	if dir == null:
		return
	for sub in dir.get_directories():
		_remove_dir(path.path_join(sub))
	for file in dir.get_files():
		dir.remove(file)
	DirAccess.remove_absolute(path)


func _test_project_store() -> void:
	print("[ProjectStore]")
	_remove_dir(TEST_PROJECTS)
	var store := ProjectStore.new(TEST_PROJECTS, "python", "snake", "main.py")
	_check(not store.exists(), "保存前はファイルがない")
	_check(store.load_code() == "", "保存前は空文字")
	_check(store.save_code("print('保存')\n"), "保存できる: " + store.last_error)
	_check(store.exists(), "保存後はファイルがある")
	_check(store.load_code() == "print('保存')\n", "保存した内容を読み戻せる（日本語も）")
	_check(store.save_code("x = 2\n") and store.load_code() == "x = 2\n", "上書き保存できる")
	_check(not ProjectStore.new(TEST_PROJECTS, "..", "snake", "main.py").save_code("x"), "フォルダをまたぐ名前は保存しない")
	_check(not ProjectStore.is_safe_name("a/b") and ProjectStore.is_safe_name("snake"), "名前の検査")
	var lesson_store := ProjectStore.new(TEST_PROJECTS, "python", "snake", "main.py")
	lesson_store.slot = "l01-print"
	_check(lesson_store.save_code("print(1)\n") and lesson_store.load_code() == "print(1)\n", "レッスンごとに保存できる")
	_check(store.load_code() == "x = 2\n", "レッスンの保存は自由に書くコードと別の場所")
	lesson_store.slot = "../x"
	_check(not lesson_store.save_code("x"), "フォルダをまたぐレッスン名は保存しない")
	_remove_dir(TEST_PROJECTS)


func _test_describe_error() -> void:
	print("[RunnerClient.describe_error]")
	var lines := RunnerClient.describe_error({
		"kind": "runtime", "name": "ZeroDivisionError", "message": "division by zero",
		"file": "main.py", "line": 2.0, "column": null,
		"traceback": [{"line": 4.0, "function": "<module>"}, {"line": 2.0, "function": "f"}],
	})
	_check(lines[0] == "実行時エラー：ZeroDivisionError", "見出しに種類とエラー名が出る")
	_check("main.py の 2 行目" in lines[1], "場所が出る（JSON の小数も整数で表示）")
	_check("division by zero" in lines[2], "メッセージが出る")
	_check(lines[3] == "呼び出しの流れ：4 行目（プログラム本体） → 2 行目（f）", "呼び出しの流れが出る: " + str(lines))
	var limit := RunnerClient.describe_error({"kind": "limit", "name": "Timeout", "message": "…", "line": null})
	_check(limit.size() == 2 and limit[0] == "制限を超えました：Timeout", "場所のないエラーは場所の行を出さない")
	var grading := RunnerClient.describe_error({"kind": "grading", "name": "MissingFunction", "message": "関数 f が見つかりません。", "line": null})
	_check(grading[0] == "採点のエラー：MissingFunction", "採点エラーの見出しも日本語で表示する")
	var game_err := RunnerClient.describe_error({"kind": "game", "name": "InvalidAction", "message": "不正な戻り値", "line": null})
	_check(game_err[0] == "ゲームのルール違反：InvalidAction", "ゲームエラーの見出しも日本語で表示する")


func _test_runner_client() -> void:
	print("[RunnerClient]")
	var client := RunnerClient.new()
	_check(client.runner_dir != "", "runners フォルダが見つかる")
	var ok := client.run({"code": "print('通信', 1 + 2)", "timeout": 10})
	_check(ok.get("ok") == true, "コードを実行できる: " + str(ok.get("error")))
	_check(ok.get("stdout") == "通信 3\n", "日本語の出力を受け取れる")

	var with_input := client.run({"code": "a = input('名前: ')\nprint('やあ', a)", "stdin": "ミク\n"})
	_check(with_input.get("stdout") == "名前: ミク\nやあ ミク\n", "input() に入力を渡せる")

	var failed := client.run({"code": "x = 1\nprint(y)\n"})
	var error: Dictionary = failed.get("error", {})
	_check(error.get("name") == "NameError" and int(error.get("line", 0)) == 2, "エラー名と行番号を受け取れる")

	var missing := RunnerClient.new()
	missing.python_path = "gc-no-such-python-xyz"
	var not_found := missing.run({"code": "print(1)"})
	_check(not_found.get("ok") == false and not_found.error.kind == "crash", "Python がないときはエラーの結果を返す")


func _test_editor_screen() -> void:
	print("[EditorScreen]")
	_remove_dir(TEST_PROJECTS)
	var content := ContentDB.new()
	content.load_catalog()
	var python: Dictionary = content.get_languages()[0]
	var snake: Dictionary = content.get_genres_for("python")[0]

	var screen := EditorScreen.new()
	screen.setup(content, python, snake, TEST_PROJECTS)
	root.add_child(screen)
	await process_frame
	var starter: String = content.get_editor_config("python").get("starter_code", "")
	_check(screen.editor.text == starter, "初めて開くと最初のコードが入っている")
	_check(not screen.is_dirty, "開いた直後は変更なし")

	var highlighter := screen.editor.syntax_highlighter as CodeHighlighter
	_check(highlighter != null and highlighter.has_keyword_color("def"), "キーワードに色が付く")
	_check(highlighter.get_keyword_color("print") == SFTheme.CODE_BUILTIN, "組み込み関数に色が付く")
	_check(highlighter.has_color_region("#"), "コメントに色が付く")
	_check(screen.editor.indent_size == 4 and screen.editor.indent_use_spaces, "インデントは空白4つ")
	_check(":" in screen.editor.indent_automatic_prefixes, "「:」の後の行は自動で字下げ")
	_check(screen.editor.code_completion_enabled, "補完が有効")

	screen.editor.text = "score = 1\nsc"
	screen.editor.set_caret_line(1)
	screen.editor.set_caret_column(2)
	_check(screen.current_word_prefix() == "sc", "カーソル前の単語を取れる")
	var words := screen.completion_candidates("sc").map(func(c: Dictionary) -> String: return c.text)
	_check("score" in words, "コードの中の名前を補完できる")
	words = screen.completion_candidates("pr").map(func(c: Dictionary) -> String: return c.text)
	_check("print" in words and "property" in words, "組み込み関数を補完できる")
	words = screen.completion_candidates("wh").map(func(c: Dictionary) -> String: return c.text)
	_check("while" in words, "キーワードを補完できる")
	words = screen.completion_candidates("ran").map(func(c: Dictionary) -> String: return c.text)
	_check("random" in words and "range" in words, "モジュール名も補完できる")
	screen.editor.text = "# sc"
	screen.editor.set_caret_line(0)
	screen.editor.set_caret_column(4)
	_check(screen.current_word_prefix() == "", "コメントの中では補完しない")

	screen.editor.text = "name = input('名前: ')\nprint('こんにちは', name)\n"
	screen.input_box.text = "ミク"
	screen.run_code()
	_check(screen.is_running and screen.run_button.disabled, "実行中は実行ボタンを押せない")
	var result: Dictionary = await screen.run_finished
	_check(result.get("ok") == true, "エディタから実行できる: " + str(result.get("error")))
	_check(screen.output_box.text == "名前: ミク\nこんにちは ミク\n", "実行結果が表示される")
	_check("エラーはありません" in screen.error_view.get_parsed_text(), "エラーがないことが表示される")
	_check(not screen.is_dirty, "実行すると保存される")
	_check(screen.store.load_code() == screen.editor.text, "保存した内容がエディタと同じ")

	screen.editor.text = "print('前')\nx = 1\nprint(y)\n"
	screen.input_box.text = ""
	screen.run_code()
	result = await screen.run_finished
	var shown := screen.error_view.get_parsed_text()
	_check("NameError" in shown and "main.py の 3 行目" in shown, "エラー名と行番号が表示される")
	_check(screen.output_box.text == "前\n", "エラーの前の出力は残る")
	_check(screen.error_line == 2 and screen.editor.get_line_background_color(2) == EditorScreen.ERROR_LINE_COLOR,
		"エラーの行に色が付く")
	_check(screen.editor.get_caret_line() == 2, "カーソルがエラーの行に移る")
	screen.clear_error_line()
	_check(screen.error_line == -1 and screen.editor.get_line_background_color(2).a == 0.0, "エラーの行の色を消せる")

	screen.editor.text = "def f(:\n"
	screen.run_code()
	result = await screen.run_finished
	_check("構文エラー" in screen.error_view.get_parsed_text(), "構文エラーは「実行前」のエラーとして表示される")

	screen.editor.text = "while True:\n    pass\n"
	screen.config["timeout"] = 1
	screen.run_code()
	result = await screen.run_finished
	_check(result.error.name == "Timeout" and "制限を超えました" in screen.error_view.get_parsed_text(),
		"終わらないループは時間切れとして表示される")

	screen.editor.text = "print('reopen')\n"
	_check(screen.save_code(), "保存ボタンの処理で保存できる")
	screen.queue_free()
	await process_frame
	var reopened := EditorScreen.new()
	reopened.setup(content, python, snake, TEST_PROJECTS)
	root.add_child(reopened)
	await process_frame
	_check(reopened.editor.text == "print('reopen')\n", "開き直すと保存したコードが出る")
	reopened.queue_free()
	await process_frame
	_remove_dir(TEST_PROJECTS)


func _read_lesson_file(lesson_id: String, file_name: String) -> String:
	var path := ContentDB.find_content_dir().path_join("curriculum/python/snake/lessons").path_join(lesson_id).path_join(file_name)
	return FileAccess.get_file_as_string(path)


func _test_course_content() -> void:
	print("[ContentDB course]")
	var db := ContentDB.new()
	db.load_catalog()
	var course := db.get_course("python", "snake")
	_check(course.get("title", "") != "", "コースを読み込める: " + db.last_error)
	var units: Array = course.get("units", [])
	var lesson_ids: Array = units[0].get("lessons", []) if units.size() >= 1 else []
	_check(lesson_ids.size() >= 5, "入門レッスンが5本以上ある")
	_check(units.size() >= 2 and str(units[1].get("id", "")) == "u02-data-loops", "単元2（u02-data-loops）が登録されている")
	var u02_lessons: Array = units[1].get("lessons", []) if units.size() >= 2 else []
	_check(u02_lessons == ["l06-lists", "l07-for-loop", "l08-while-loop", "l09-dicts"],
		"単元2に l06〜l09 の4レッスンが並んでいる")
	var lesson := db.get_lesson("python", "snake", "l01-print")
	_check(lesson.get("id") == "l01-print", "レッスンを読み込める")
	_check(lesson.get("starter_code") == _read_lesson_file("l01-print", "starter.py"), "最初のコードがファイルから入る")
	_check(lesson.get("task", {}).get("tests", []).size() >= 1, "課題のテストがある")
	var l06: Dictionary = db.get_lesson("python", "snake", "l06-lists")
	_check(str(l06.get("id", "")) == "l06-lists"
		and str(l06.get("starter_code", "")) == _read_lesson_file("l06-lists", "starter.py")
		and (l06.get("quiz", []) as Array).size() == 4,
		"単元2のレッスン（l06-lists）を読み込める")
	_check(db.get_lesson("python", "snake", "no-such-lesson").is_empty(), "ないレッスンは空")
	_check(db.get_lesson("python", "snake", "../l01-print").is_empty(), "フォルダをまたぐ id は読まない")
	_check(db.get_course("python", "website").is_empty(), "コースのないジャンルは空")


func _test_course_screen() -> void:
	print("[Course screen]")
	_remove_dir(TEST_PROJECTS)
	_remove_dir(TEST_PROGRESS_DIR)
	var scene: PackedScene = load("res://scenes/main.tscn")
	var main: Node = scene.instantiate()
	main.project_root = TEST_PROJECTS
	main.progress_path = TEST_PROGRESS_FILE
	root.add_child(main)
	await process_frame
	main.show_genre_select(main.content.get_languages()[0])
	main.show_course(main.content.get_genres_for("python")[0])
	_check(main.current_screen == "course", "コース画面に移れる")
	var buttons: Array = main._screen_root.find_children("*", "Button", true, false)
	var texts: Array = buttons.map(func(b: Button) -> String: return b.text)
	_check("1. 画面に文字を出す" in texts, "レッスンが番号つきで並ぶ: " + str(texts))
	_check("6. リストで体のマスを管理する" in texts, "単元2のレッスンも通し番号で並ぶ: " + str(texts))
	_check("自由に書く" in texts, "「自由に書く」がある")
	main.show_lesson("l02-variables")
	await process_frame
	_check(main.current_screen == "editor", "レッスンを開ける")
	var screen: EditorScreen = main._screen_root.get_child(0)
	_check(screen.has_lesson() and screen.grade_button != null, "レッスンでは「採点」ボタンが出る")
	_check("変数と計算" in screen.lesson_view.get_parsed_text(), "解説が表示される")
	_check("■ 課題" in screen.lesson_view.get_parsed_text(), "課題が表示される")
	_check("まだ人の確認を受けていません" in screen.lesson_view.get_parsed_text(), "レビュー前の解説には注意書きが出る")
	_check(screen.editor.text == _read_lesson_file("l02-variables", "starter.py"), "レッスンの最初のコードが入る")
	screen.back_requested.emit()
	_check(main.current_screen == "course", "レッスンから戻るとコース画面")
	main.queue_free()
	await process_frame
	_remove_dir(TEST_PROJECTS)
	_remove_dir(TEST_PROGRESS_DIR)


func _test_lesson_grading() -> void:
	print("[Lesson grading]")
	_remove_dir(TEST_PROJECTS)
	var content := ContentDB.new()
	content.load_catalog()
	var lesson := content.get_lesson("python", "snake", "l05-functions")
	var screen := EditorScreen.new()
	screen.setup(content, content.get_languages()[0], content.get_genres_for("python")[0], TEST_PROJECTS, lesson)
	root.add_child(screen)
	await process_frame

	var task: Dictionary = lesson.get("task", {})
	var tests: Array = task.get("tests", [])
	var first_test: Dictionary = tests[0] if not tests.is_empty() and tests[0] is Dictionary else {}
	var first_expect := str(first_test.get("expect", ""))
	var swapped_fails: Array = []
	for wrong_variant in task.get("wrong_solutions", []):
		var wrong: Dictionary = wrong_variant
		if str(wrong.get("file", "")) == "wrong_swapped.py":
			swapped_fails = wrong.get("fails", [])
			break
	var first_swapped_fail: String = str(swapped_fails[0]) if not swapped_fails.is_empty() else ""

	screen.grade_code()
	var result: Dictionary = await screen.run_finished
	_check(result.get("mode") == "grade" and result.get("passed") == false, "最初のコードは合格しない")
	_check(tests.size() > 0 and ("採点：0 / %d 件合格" % tests.size()) in screen.test_view.get_parsed_text(), "合格数が表示される")
	_check(first_expect != "" and ("期待した値：" + first_expect) in screen.test_view.get_parsed_text(), "期待した値が表示される")
	_check("返した値：None" in screen.test_view.get_parsed_text(), "返した値が表示される")

	screen.editor.text = _read_lesson_file("l05-functions", "wrong_swapped.py")
	screen.grade_code()
	result = await screen.run_finished
	_check(not swapped_fails.is_empty() and int(result.get("passed_count", 0)) == tests.size() - swapped_fails.size(),
		"間違えたところだけ不合格になる")
	_check(first_swapped_fail != "" and ("✗ " + first_swapped_fail) in screen.test_view.get_parsed_text(),
		"不合格のテスト名が表示される")

	screen.editor.text = "def next_position(x, y, direction):\n    return (x, y) + direction\n"
	screen.grade_code()
	result = await screen.run_finished
	_check("TypeError" in screen.error_view.get_parsed_text() and screen.error_line == 1, "関数の中のエラーの行に色が付く")

	screen.editor.text = _read_lesson_file("l05-functions", "solution.py")
	screen.grade_code()
	result = await screen.run_finished
	_check(result.get("passed") == true, "正解コードは合格する: " + str(result.get("cases")))
	_check("課題クリア" in screen.test_view.get_parsed_text(), "合格が表示される")
	_check(screen.store.load_code() == screen.editor.text, "採点の前に保存される")
	_check("lessons" in screen.store.get_path(), "レッスンのコードはレッスンの場所に保存される")

	var lines := EditorScreen.describe_case({"kind": "stdout", "passed": false, "expected": "IN\n", "actual": "OUT\n"})
	_check(lines[0] == "期待した出力：IN" and lines[1] == "実際の出力：OUT", "出力のテストの説明")
	lines = EditorScreen.describe_case({"kind": "stdout", "passed": false, "hidden": true, "expected": null, "actual": "x"})
	_check("非公開" in lines[0], "非公開のテストは答えを見せない")
	screen.queue_free()
	await process_frame
	_remove_dir(TEST_PROJECTS)


func _test_error_help() -> void:
	print("[ErrorHelp]")
	var db := ContentDB.new()
	db.load_catalog()
	var catalog := db.get_error_catalog("python")
	var help := ErrorHelp.new(catalog)
	_check(help.has_entry("NameError") and help.has_entry("Timeout"), "エラー解説を読み込める")
	_check(db.get_error_catalog("../python").is_empty(), "フォルダをまたぐ id は読まない")

	var name_error := help.resolve({"name": "NameError", "message": "name 'heigth' is not defined"})
	_check(name_error.pattern_id == "not-defined", "メッセージに当たるパターンを選ぶ")
	_check("heigth" in name_error.hints[0] and "heigth" in name_error.cause, "メッセージの名前がヒントと原因に入る")
	var concat := help.resolve({"name": "TypeError", "message": "can only concatenate str (not \"int\") to str"})
	_check(concat.pattern_id == "concat-str" and "int" in concat.cause, "TypeError の種類を見分ける")
	var key_error := help.resolve({"name": "KeyError", "message": "'down'"})
	_check("'down'" in key_error.cause, "KeyError のキーが説明に入る")
	var no_pattern := help.resolve({"name": "TypeError", "message": "something new"})
	_check(no_pattern.found and no_pattern.pattern_id == "" and no_pattern.hints.size() >= 2, "パターンに当たらなければ一般の説明")
	var unknown := help.resolve({"name": "BrandNewError", "message": "?"})
	_check(not unknown.found and unknown.hints.size() >= 1, "解説のないエラーにも最低限の案内を出す")
	_check(not help.resolve({"name": "Timeout", "message": ""}).python_error, "ゲームの制限は Python のエラーと区別する")
	_check(ErrorHelp.fill("{a} と {b}", {"a": "1"}) == "1 と {b}", "値のない {…} はそのまま")
	_check(ErrorHelp.fill("{a} と {b}", {"a": "{b}", "b": "X"}) == "{b} と X", "置換結果の {…} を二重に置換しない")
	_check(ErrorHelp.fill("{x} の {y} と {x}", {"x": "1", "y": "2"}) == "1 の 2 と 1", "複数・重複プレースホルダを正しく置換する")

	var empty_hints_help := ErrorHelp.new({"errors": [{
		"name": "DummyError", "kind": "runtime", "python_error": true,
		"title": "仮エラー", "meaning": "仮の意味",
		"hints": ["親ヒント1", "親ヒント2"], "cause": "親原因", "fix": "親直し方",
		"patterns": [{"id": "empty-hints", "match": "^boom$", "cause": "子原因", "fix": "子直し方", "hints": []}],
	}]})
	var fallback_hints: Dictionary = empty_hints_help.resolve({"name": "DummyError", "kind": "runtime", "message": "boom"})
	var resolved_hints: PackedStringArray = fallback_hints.get("hints", PackedStringArray())
	_check(str(fallback_hints.get("pattern_id", "")) == "empty-hints" and resolved_hints.size() == 2 and resolved_hints[0] == "親ヒント1",
		"パターンの hints が空なら親の hints にフォールバックする")

	var non_py_kinds: Array[String] = ["limit", "sandbox", "crash", "grading", "game"]
	for non_py_kind in non_py_kinds:
		var unreg: Dictionary = help.resolve({"kind": non_py_kind, "name": "UnknownForTest", "message": "?"})
		_check(not bool(unreg.get("found", true)) and not bool(unreg.get("python_error", true)),
			"未登録の %s エラーは Python エラー扱いにしない" % non_py_kind)
	var py_kinds: Array[String] = ["syntax", "runtime"]
	for py_kind in py_kinds:
		var unreg_py: Dictionary = help.resolve({"kind": py_kind, "name": "UnknownForTest", "message": "?"})
		_check(not bool(unreg_py.get("found", true)) and bool(unreg_py.get("python_error", false)),
			"未登録の %s エラーは Python エラーとして扱う" % py_kind)

	# Godot の正規表現（PCRE2）でも、検証ツール（Python の re）と同じエラー・パターンに当たるか、実際に動かして確かめる
	var runner := RunnerClient.new()
	var total_examples := 0
	var total_pattern_examples := 0
	var checked := 0
	var pattern_checked := 0
	var mismatches := PackedStringArray()
	for entry_variant in catalog.get("errors", []):
		var entry: Dictionary = entry_variant
		var entry_name := str(entry.get("name", ""))
		var entry_kind := str(entry.get("kind", ""))
		for example_variant in entry.get("examples", []):
			var example: Dictionary = example_variant
			total_examples += 1
			var expected_pattern := str(example.get("pattern", ""))
			if expected_pattern != "":
				total_pattern_examples += 1
			var label: String = "%s(%s)" % [entry_name, expected_pattern] if expected_pattern != "" else entry_name
			var mode: String = str(example.get("mode", "run"))
			if mode == "":
				mode = "run"
			var result: Dictionary = {}
			if mode == "session":
				result = await _run_session_error_example(example)
			elif mode == "run":
				var req: Dictionary = {
					"code": str(example.get("code", "")),
					"stdin": str(example.get("stdin", "")),
					"timeout": example.get("timeout", 5),
				}
				result = runner.run(req)
			else:
				mismatches.append("%s: 未知の mode (%s)" % [label, mode])
				continue
			var error_variant: Variant = result.get("error")
			if not error_variant is Dictionary:
				mismatches.append("%s: エラーにならず" % label)
				continue
			var error: Dictionary = error_variant
			var resolved := help.resolve(error)
			checked += 1
			if expected_pattern != "":
				pattern_checked += 1
			var expected_kind := str(example.get("kind", entry_kind))
			if str(error.get("name", "")) != entry_name:
				mismatches.append("%s: 実際のエラー名が違う → %s" % [label, str(error.get("name", ""))])
			elif str(error.get("kind", "")) != expected_kind:
				mismatches.append("%s: kind が違う → %s" % [label, str(error.get("kind", ""))])
			elif str(resolved.get("pattern_id", "")) != expected_pattern:
				mismatches.append("%s: %s → %s" % [label, str(error.get("message", "")), str(resolved.get("pattern_id", ""))])
	_check(total_examples > 0 and checked == total_examples
		and pattern_checked == total_pattern_examples
		and pattern_checked >= 20 and mismatches.is_empty(),
		"全例（%d / %d 件、うちパターン %d / %d 件）が Godot でも実際のエラー・パターンに当たる %s" % [
			checked, total_examples, pattern_checked, total_pattern_examples, str(mismatches)
		])


const SESSION_SAMPLE_STATE := {
	"width": 20,
	"height": 15,
	"tick": 0,
	"score": 0,
	"direction": "right",
	"head": [10, 7],
	"body": [[10, 7], [9, 7], [8, 7]],
	"target": [14, 7],
	"obstacles": [],
	"input": null,
}


## tools/validate/validate_content.py（runner.run_session_sample）と同じ条件で、
## mode: "session" のエラー例を init → 必要なら 1 ティック（seq=0）実行する。
func _run_session_error_example(example: Dictionary) -> Dictionary:
	var session := GameRunnerSession.new()
	var box: Dictionary = {
		"started": false,
		"start_resp": {},
		"tick_done": false,
		"tick_resp": {},
		"closed": false,
		"close_reason": "",
	}
	session.session_started.connect(func(resp: Dictionary) -> void:
		box["started"] = true
		box["start_resp"] = resp
	)
	session.tick_received.connect(func(resp: Dictionary) -> void:
		box["tick_done"] = true
		box["tick_resp"] = resp
	)
	session.session_closed.connect(func(reason: String) -> void:
		box["closed"] = true
		box["close_reason"] = reason
	)
	var init_timeout: float = float(example.get("init_timeout", 2.0))
	var tick_timeout: float = float(example.get("tick_timeout", 0.2))
	var session_timeout: float = float(example.get("session_timeout", 300.0))
	var opts: Dictionary = {
		"entry": str(example.get("entry", "update")),
		"init_timeout": init_timeout,
		"tick_timeout": tick_timeout,
		"session_timeout": session_timeout,
	}
	var init_wait_msec: int = GameRunnerSession.compute_init_watchdog_msec(init_timeout, session_timeout) + 2000
	session.start(str(example.get("code", "")), opts)
	var started_ok: bool = await _await_condition(
		func() -> bool: return bool(box["started"]) or bool(box["closed"]),
		init_wait_msec
	)
	if not started_ok or not bool(box["started"]):
		session.stop(true)
		return RunnerClient.error_result("crash", "TestTimeout", "session init timed out (%s)" % str(box["close_reason"]))
	var start_resp: Dictionary = box["start_resp"]
	if not bool(start_resp.get("ok", false)):
		session.stop(true)
		return start_resp
	if not session.send_tick(0, SESSION_SAMPLE_STATE.duplicate(true)):
		session.stop(true)
		return RunnerClient.error_result("crash", "TestError", "failed to send tick 0")
	var tick_wait_msec: int = maxi(4000, int(ceilf((tick_timeout + GameRunnerSession.TICK_WATCHDOG_EXTRA_SEC) * 1000.0)) + 2000)
	var got_tick: bool = await _await_condition(
		func() -> bool: return bool(box["tick_done"]) or bool(box["closed"]),
		tick_wait_msec
	)
	session.stop(true)
	if not got_tick or not bool(box["tick_done"]):
		return RunnerClient.error_result("crash", "TestTimeout", "session tick timed out (%s)" % str(box["close_reason"]))
	var tick_resp: Dictionary = box["tick_resp"]
	return tick_resp


func _test_error_panel() -> void:
	print("[Error panel]")
	_remove_dir(TEST_PROJECTS)
	var content := ContentDB.new()
	content.load_catalog()
	var screen := EditorScreen.new()
	screen.setup(content, content.get_languages()[0], content.get_genres_for("python")[0], TEST_PROJECTS)
	root.add_child(screen)
	await process_frame
	_check(not screen.hint_button.visible and not screen.practice_button.visible, "最初はヒントのボタンを出さない")

	var received_results: Array[Dictionary] = []
	screen.practice_finished.connect(func(r: Dictionary) -> void: received_results.append(r))

	screen.editor.text = "height = 15\nprint(heigth)\n"
	screen.run_code()
	_check(screen.hint_button.disabled and screen.answer_button.disabled and screen.practice_button.disabled,
		"実行中はヒント・答え・類似問題のボタンを押せない")
	await screen.run_finished
	var shown := screen.error_view.get_parsed_text()
	_check("名前が見つからない" in shown, "エラーの意味が表示される")
	_check(not ("ヒント 1" in shown) and not ("原因：" in shown), "最初はヒントも原因も見せない")
	_check(screen.hint_button.visible and not screen.hint_button.disabled, "「ヒントを見る」を押せる")
	_check(screen.answer_button.disabled, "ヒントを見る前は原因と直し方を見られない")
	screen.show_answer()
	_check(not screen.answer_shown, "ヒントを飛ばして原因は見られない")

	screen.show_next_hint()
	_check("ヒント 1" in screen.error_view.get_parsed_text() and not ("ヒント 2" in screen.error_view.get_parsed_text()),
		"ヒントは1つずつ出る")
	screen.show_next_hint()
	screen.show_next_hint()
	_check(screen.hints_shown == 3 and screen.hint_button.disabled, "ヒントは3つまで")
	_check(screen.can_show_answer() and not screen.answer_button.disabled, "ヒントをすべて見たら原因と直し方を見られる")
	screen.show_answer()
	shown = screen.error_view.get_parsed_text()
	_check("原因：" in shown and "heigth" in shown and "関連する知識" in shown, "原因・直し方・関連する知識が出る")

	screen.run_code()
	_check(screen.hint_button.disabled and screen.answer_button.disabled, "再実行中もヒント・答えボタンを押せない")
	await screen.run_finished
	_check(screen.hints_shown == 3, "同じエラーが続くときは、見たヒントを残す")

	screen.editor.text = "height = 15\nprint(height)\n"
	screen.run_code()
	await screen.run_finished
	_check(screen.practice_button.visible and not screen.practice_button.disabled and "類似問題" in screen.error_view.get_parsed_text(),
		"直したら類似問題に挑戦できる")
	_check(not screen.hint_button.visible, "エラーがなければヒントのボタンは消える")

	var name_error_practices: Array = screen.practice_offer.get("practice", [])
	var name_error_practice_count: int = name_error_practices.size()
	screen.open_practice()
	var panel := screen.practice_panel
	_check(panel != null and not screen.practice_button.visible, "類似問題が開く")
	var first_practice_code := str(panel.item.get("code", ""))

	var f5 := InputEventKey.new()
	f5.pressed = true
	f5.keycode = KEY_F5
	screen._shortcut_input(f5)
	_check(not screen.is_running, "類似問題を開いている間は F5 で裏実行されない")

	var fix_line := panel.fix_line()
	_check(not panel.choose_line(fix_line % panel.code_view.get_line_count() + 1) or panel.code_view.get_line_count() == 1,
		"違う行を選ぶと進まない")
	_check(panel.choose_line(fix_line) and panel.step == 2, "正しい行を選ぶと直し方に進む")
	var answer: int = int(panel.item.get("answer", -1))
	_check(not panel.choose_fix((answer + 1) % panel.choice_buttons.size()), "違う直し方は不正解")
	_check(panel.choose_fix(answer) and panel.step == 3, "正しい直し方で正解")
	_check(not panel.solved_first_try, "間違えたら「1回で正解」にはならない")
	panel.close()
	await process_frame
	_check(screen.practice_panel == null, "閉じられる")
	_check(received_results.size() == 1 and bool(received_results[0].get("cleared", false))
		and not bool(received_results[0].get("solved_first_try", true))
		and int(received_results[0].get("mistakes", 0)) >= 1
		and str(received_results[0].get("error_name", "")) == "NameError"
		and screen.last_practice_result == received_results[0],
		"類似問題の結果がシグナルと last_practice_result に渡る")

	# 同じエラー2回目のローテーションと、1回で正解
	screen.editor.text = "height = 15\nprint(heigth)\n"
	screen.run_code()
	await screen.run_finished
	screen.editor.text = "height = 15\nprint(height)\n"
	screen.run_code()
	await screen.run_finished
	screen.open_practice()
	panel = screen.practice_panel
	var second_practice_code := str(panel.item.get("code", ""))
	if name_error_practice_count >= 2:
		_check(second_practice_code != first_practice_code, "同じエラー2回目は別の類似問題が出る")
	var second_fix_line := panel.fix_line()
	var second_answer: int = int(panel.item.get("answer", -1))
	_check(panel.choose_line(second_fix_line) and panel.choose_fix(second_answer) and panel.solved_first_try,
		"1回も間違えずに解くと solved_first_try が true になる")
	panel.close()
	await process_frame
	_check(received_results.size() == 2 and bool(screen.last_practice_result.get("solved_first_try", false))
		and int(screen.last_practice_result.get("mistakes", -1)) == 0,
		"1回で正解した結果が受け取れる")

	# 類似問題を開かずに再実行したら practice_offer が消える
	screen.editor.text = "height = 15\nprint(heigth)\n"
	screen.run_code()
	await screen.run_finished
	screen.editor.text = "height = 15\nprint(height)\n"
	screen.run_code()
	await screen.run_finished
	_check(screen.practice_button.visible, "修正直後は類似問題ボタンが出る")
	screen.run_code()
	await screen.run_finished
	_check(not screen.practice_button.visible and screen.practice_offer.is_empty(),
		"直前にエラーがない再実行では古い類似問題の案内が消える")

	# 同じエラー名・別メッセージでヒントがリセットされる
	screen.editor.text = "print(alpha_missing)\n"
	screen.run_code()
	await screen.run_finished
	screen.show_next_hint()
	_check(screen.hints_shown == 1, "同じエラー名テストの準備（ヒント1）")
	screen.editor.text = "print(beta_missing)\n"
	screen.run_code()
	await screen.run_finished
	_check(screen.hints_shown == 0 and not screen.answer_shown, "同じエラー名でも別メッセージならヒントは最初から")

	# 同じエラー名・同じメッセージ・別行でヒントがリセットされる
	screen.editor.text = "if True\n    pass\n"
	screen.run_code()
	await screen.run_finished
	screen.show_next_hint()
	_check(screen.hints_shown == 1, "別行テストの準備（1行目の構文エラー）")
	screen.editor.text = "x = 1\ny = 2\nif True\n    pass\n"
	screen.run_code()
	await screen.run_finished
	_check(screen.hints_shown == 0 and not screen.answer_shown, "同じメッセージでも別の行のエラーならヒントは最初から")

	screen.editor.text = "print(1 / 0)\n"
	screen.run_code()
	await screen.run_finished
	_check(screen.hints_shown == 0 and not screen.answer_shown, "別のエラーになったらヒントは最初から")
	_check("0 で割った" in screen.error_view.get_parsed_text(), "別のエラーの解説が出る")

	screen.editor.text = "while True:\n    pass\n"
	screen.config["timeout"] = 1
	screen.run_code()
	await screen.run_finished
	_check("このゲームの制限です" in screen.error_view.get_parsed_text(), "ゲームの制限であることを示す")

	# MemoryLimit では矛盾する注記を出さない
	screen.show_error({"kind": "limit", "name": "MemoryLimit", "message": "上限超過",
		"file": "main.py", "line": 1, "column": null, "traceback": []})
	_check(not ("Python のエラーではなく" in screen.error_view.get_parsed_text()),
		"MemoryLimit では Python のエラーではないという矛盾文言を出さない")

	# 未登録の制限エラー時のボタン状態と制限注記
	screen.show_error({"kind": "limit", "name": "UnknownLimitForTest", "message": "limit",
		"file": null, "line": null, "column": null, "traceback": []})
	_check(screen.hint_button.visible and not screen.answer_button.visible,
		"未登録エラーではヒントボタンのみ表示し答えボタンは隠す")
	_check("このゲームの制限です" in screen.error_view.get_parsed_text(),
		"未登録の limit エラーでもゲームの制限であることを示す")

	# PracticePanel 単体（error_line 表示・タブ可視化・スクロール・範囲外ガード・途中終了）
	var tab_panel := PracticePanel.new()
	tab_panel.setup(
		{"name": "TabError", "title": "タブと空白が混ざっている"},
		{
			"code": "if True:\n\tx = 1\n    print(x)\n",
			"fix_line": 2,
			"error_line": 3,
			"choices": ["    x = 1", "\tx = 1", "x = 1"],
			"answer": 0,
			"explanation": "空白4つにそろえます。",
		}
	)
	root.add_child(tab_panel)
	await process_frame
	_check(tab_panel.scroll_container != null, "PracticePanel にスクロールコンテナがある")
	_check("3 行目でエラーが表示されます" in tab_panel.intro_label.text, "PracticePanel に error_line が表示される")
	_check(tab_panel.code_view.draw_tabs and tab_panel.code_view.draw_spaces, "タブを含む問題ではタブと空白が可視化される")
	_check(PracticePanel.format_choice_text("\tx = 1") == "[Tab]x = 1", "選択肢のタブ文字が [Tab] として可視化される")
	_check("[Tab]" in tab_panel.choice_buttons[1].text and tab_panel.choice_buttons[0].text != tab_panel.choice_buttons[1].text,
		"選択肢ボタンでもタブと空白を見分けられる")
	_check(not tab_panel.choose_line(0) and not tab_panel.choose_line(99) and tab_panel.mistakes == 0,
		"範囲外の行番号は拒否され mistakes を増やさない")
	_check(tab_panel.choose_line(2) and tab_panel.step == 2, "正しい行を選ぶとステップ2へ進む")
	_check(not tab_panel.choose_fix(-1) and not tab_panel.choose_fix(99) and tab_panel.mistakes == 0,
		"範囲外の選択肢番号でもエラーにならず mistakes を増やさない")
	var partial_result: Dictionary = tab_panel.get_result()
	_check(not bool(partial_result.get("cleared", true)) and int(partial_result.get("step", 0)) == 2,
		"途中終了時の結果では cleared が false になる")
	tab_panel.queue_free()
	await process_frame

	# 採点（grade_code）経由の MissingFunction 表示
	var lesson := content.get_lesson("python", "snake", "l05-functions")
	var grade_screen := EditorScreen.new()
	grade_screen.setup(content, content.get_languages()[0], content.get_genres_for("python")[0], TEST_PROJECTS, lesson)
	root.add_child(grade_screen)
	await process_frame
	grade_screen.editor.text = "pass\n"
	grade_screen.grade_code()
	await grade_screen.run_finished
	var missing_text := grade_screen.error_view.get_parsed_text()
	_check("採点のエラー：MissingFunction" in missing_text and not ("grading：" in missing_text),
		"採点時の MissingFunction の見出しが日本語で表示される")
	_check(not ("このゲームの制限です" in missing_text),
		"採点時の MissingFunction にゲームの制限という誤表示が出ない")
	grade_screen.queue_free()

	screen.queue_free()
	await process_frame
	_remove_dir(TEST_PROJECTS)


func _test_snake_game() -> void:
	print("[SnakeGame]")
	var g := SnakeGame.new()
	g.reset(42)
	_check(g.body.size() == 3 and g.direction == "right", "初期配置は長さ3・右向き")
	_check(g.get_head() == Vector2i(10, 7) and g.body[1] == Vector2i(9, 7) and g.body[2] == Vector2i(8, 7),
		"初期の体マスが進行方向の後ろに並ぶ")
	_check(g.has_target and not g.body.has(g.target)
		and g.target.x >= 0 and g.target.x < g.width and g.target.y >= 0 and g.target.y < g.height,
		"初期ターゲットが盤面内かつ体と重ならない")

	# 上下左右の移動と逆走無視
	g.target = Vector2i(0, 0)
	g.step("left")  # 右向き中に左は無視されて右へ進む
	_check(g.direction == "right" and g.get_head() == Vector2i(11, 7), "逆走（right 中に left）は無視される")
	g.step("up")
	_check(g.direction == "up" and g.get_head() == Vector2i(11, 6), "上へ移動できる")
	g.step("left")
	_check(g.direction == "left" and g.get_head() == Vector2i(10, 6), "左へ移動できる")
	g.step("down")
	_check(g.direction == "down" and g.get_head() == Vector2i(10, 7), "下へ移動できる")

	# ターゲット獲得で成長・スコア加算・新ターゲット出現
	g.target = Vector2i(10, 8)
	var grow_res: Dictionary = g.step("down")
	_check(bool(grow_res.get("grew", false)) and g.score == 10 and g.body.size() == 4,
		"ターゲット到達でスコア加算と体長+1")
	_check(g.has_target and not g.body.has(g.target), "新しいターゲットが体と重ならず出現する")

	# 壁衝突（4辺すべて）
	var wall_cases: Array = [
		[Vector2i(19, 7), "right", "right"],
		[Vector2i(0, 7), "left", "left"],
		[Vector2i(10, 0), "up", "up"],
		[Vector2i(10, 14), "down", "down"],
	]
	for wcase_var: Variant in wall_cases:
		var wcase: Array = wcase_var
		var wg := SnakeGame.new()
		wg.reset(1)
		wg.body = [wcase[0]]
		wg.direction = str(wcase[1])
		wg.target = Vector2i(5, 5)
		wg.step(str(wcase[2]))
		_check(wg.status == "gameover" and wg.end_reason == "wall",
			"壁衝突（%s）で gameover になる" % str(wcase[2]))

	# 障害物衝突
	var og := SnakeGame.new()
	og.reset(1)
	og.obstacles = [Vector2i(11, 7)]
	og.target = Vector2i(0, 0)
	og.step("right")
	_check(og.status == "gameover" and og.end_reason == "obstacle", "障害物衝突で gameover になる")

	# 自己衝突
	var sg := SnakeGame.new()
	sg.reset(1)
	sg.target = Vector2i(0, 0)
	sg.body = [Vector2i(5, 5), Vector2i(5, 6), Vector2i(6, 6), Vector2i(6, 5), Vector2i(6, 4)]
	sg.direction = "up"
	sg.step("right")  # (6, 5) は尻尾ではない体のマス
	_check(sg.status == "gameover" and sg.end_reason == "self", "自己衝突で gameover になる")

	# 非成長時の尻尾の元マスへの移動は衝突にならない
	var tg := SnakeGame.new()
	tg.reset(1)
	tg.body = [Vector2i(1, 0), Vector2i(1, 1), Vector2i(0, 1), Vector2i(0, 0)]
	tg.direction = "up"
	tg.target = Vector2i(10, 10)
	tg.step("left")
	_check(tg.status == "running" and tg.get_head() == Vector2i(0, 0),
		"非成長時に尻尾の直前マスへ入っても自己衝突にならない")

	# 同じシードで完全再現、別シードで変化
	var r1 := SnakeGame.new()
	var r2 := SnakeGame.new()
	r1.reset(777)
	r2.reset(777)
	var same_runs: bool = r1.target == r2.target
	for _k: int in range(10):
		r1.target = r1.get_head() + Vector2i(1, 0)
		r2.target = r2.get_head() + Vector2i(1, 0)
		r1.step("right")
		r2.step("right")
		if r1.target != r2.target or r1.body != r2.body or r1.score != r2.score:
			same_runs = false
			break
		if r1.is_finished():
			break
	_check(same_runs, "同じシード＋同じ操作列で target・body・score が完全一致する")

	var diff_found: bool = false
	var base_g := SnakeGame.new()
	base_g.reset(100)
	for alt_seed: int in [101, 102, 200, 999]:
		var alt_g := SnakeGame.new()
		alt_g.reset(alt_seed)
		if alt_g.target != base_g.target:
			diff_found = true
			break
	_check(diff_found, "シードを変えるとターゲット配置が変わる")

	# 盤面満杯で clear
	var cg := SnakeGame.new({
		"board": {"width": 2, "height": 2, "initial_head": [1, 0], "initial_direction": "right", "initial_length": 2},
		"rules": {"allow_reverse": false, "points_per_target": 10, "max_ticks": 100},
		"default_seed": 1,
	})
	cg.body = [Vector2i(1, 0), Vector2i(0, 0), Vector2i(0, 1)]
	cg.direction = "right"
	cg.target = Vector2i(1, 1)
	cg.has_target = true
	cg.step("down")
	_check(cg.status == "clear" and cg.end_reason == "clear" and cg.body.size() == 4,
		"盤面が体で満杯になると clear になる")

	# max_ticks 到達で終了
	var mg := SnakeGame.new({"rules": {"max_ticks": 3}})
	mg.reset(42)
	mg.target = Vector2i(0, 0)
	mg.step("right")
	mg.step("right")
	mg.step("right")
	_check(mg.status == "gameover" and mg.end_reason == "max_ticks" and mg.tick == 3,
		"max_ticks 到達で終了する")

	# 入力キュー（最大 2 件）
	var qg := SnakeGame.new()
	qg.queue_input("up")
	qg.queue_input("left")
	qg.queue_input("down")
	_check(qg.input_queue.size() == 2 and qg.consume_input() == "up" and qg.consume_input() == "left" and qg.consume_input() == null,
		"入力キューは最大2件で FIFO 消費される")

	# scripted_targets（順番に消費、使い切ったら目標なし=false、resetで先頭に戻る、解除で乱数復帰）
	var stg := SnakeGame.new({
		"board": {"width": 8, "height": 6, "obstacles": []},
		"initial": {"body": [[2, 2], [1, 2]], "direction": "right"},
		"rules": {"allow_reverse": false, "points_per_target": 10, "max_ticks": 20},
		"targets": [[3, 2], [4, 2]],
	})
	_check(stg.has_target and stg.target == Vector2i(3, 2), "scripted_targets の1つ目が初期目標になる")
	stg.step("right")
	_check(stg.score == 10 and stg.has_target and stg.target == Vector2i(4, 2),
		"1つ目の目標を取ると2つ目の目標へ移る")
	stg.step("right")
	_check(stg.score == 20 and not stg.has_target and stg.status == "running" and stg.end_reason == "",
		"scripted_targets を使い切っても空きマスがあれば目標なし（running）で続く")
	stg.step("right")
	_check(stg.tick == 3 and not stg.has_target and stg.status == "running",
		"目標なしのまま通常移動できる")
	stg.reset()
	_check(stg.has_target and stg.target == Vector2i(3, 2) and stg.tick == 0 and stg.score == 0,
		"reset() で scripted_targets が先頭からやり直される")
	stg.set_scripted_targets([])
	stg.reset()
	_check(not stg.has_target and stg.status == "ready",
		"空の scripted_targets では目標なし・ready 状態で始まる")
	stg.clear_scripted_targets()
	stg.reset(42)
	_check(stg.has_target and stg.status == "ready",
		"clear_scripted_targets() 後は乱数ターゲット生成に戻る")


func _test_snake_golden() -> void:
	print("[SnakeGame golden]")
	var golden_path: String = ProjectSettings.globalize_path("res://").path_join(
		"../tests/fixtures/snake_rules_golden.json"
	).simplify_path()
	var exists: bool = FileAccess.file_exists(golden_path)
	_check(exists, "ゴールデンデータファイルが存在する: " + golden_path)
	if not exists:
		return
	var raw_text: String = FileAccess.get_file_as_string(golden_path)
	_check(raw_text.strip_edges() != "", "ゴールデンデータファイルが空ではない")
	if raw_text.strip_edges() == "":
		return
	var json := JSON.new()
	var parse_err: Error = json.parse(raw_text)
	var parsed_var: Variant = json.data
	_check(parse_err == OK and parsed_var is Dictionary,
		"ゴールデンデータの JSON を読み込める: " + json.get_error_message())
	if parse_err != OK or not (parsed_var is Dictionary):
		return
	var root_dict: Dictionary = parsed_var
	_check(int(root_dict.get("version", 0)) == 1, "ゴールデンデータの version が 1 である")
	var scenarios_var: Variant = root_dict.get("scenarios")
	var scenarios: Array = scenarios_var if scenarios_var is Array else []
	_check(not scenarios.is_empty(), "ゴールデンデータにシナリオが1件以上ある")
	if scenarios.is_empty():
		return

	for s_idx: int in range(scenarios.size()):
		var scenario_var: Variant = scenarios[s_idx]
		if not (scenario_var is Dictionary):
			_check(false, "ゴールデンシナリオ %d が辞書である" % s_idx)
			continue
		var scenario: Dictionary = scenario_var
		var scenario_name: String = str(scenario.get("name", "#%d" % s_idx))
		var cfg: Dictionary = {
			"board": scenario.get("board", {}),
			"initial": scenario.get("initial", {}),
			"rules": scenario.get("rules", {}),
			"targets": scenario.get("targets", []),
		}
		var g := SnakeGame.new(cfg)
		var steps_var: Variant = scenario.get("steps", [])
		var steps: Array = steps_var if steps_var is Array else []
		var ok: bool = not steps.is_empty()
		var detail: String = "" if ok else "steps が空"
		for step_idx: int in range(steps.size()):
			var step_var: Variant = steps[step_idx]
			if not (step_var is Dictionary):
				ok = false
				detail = "step %d が辞書ではない" % step_idx
				break
			var step_dict: Dictionary = step_var
			var action_str: String = str(step_dict.get("action", ""))
			g.step(action_str)
			var expect_var: Variant = step_dict.get("expect")
			if not (expect_var is Dictionary):
				ok = false
				detail = "step %d の expect が辞書ではない" % step_idx
				break
			var expect_dict: Dictionary = expect_var
			var diff: String = _compare_snake_expect(g, expect_dict)
			if diff != "":
				ok = false
				detail = "step %d (%s): %s" % [step_idx, action_str, diff]
				break
		_check(ok, "ゴールデンシナリオ「%s」が全ステップ一致%s" % [
			scenario_name, (": " + detail) if detail != "" else ""
		])


func _compare_snake_expect(g: SnakeGame, expect: Dictionary) -> String:
	var head_var: Variant = expect.get("head")
	if not (head_var is Array) or (head_var as Array).size() < 2:
		return "expect.head が不正"
	var head_arr: Array = head_var
	var exp_head := Vector2i(int(head_arr[0]), int(head_arr[1]))
	if g.get_head() != exp_head:
		return "head 不一致 (期待=%s, 実際=%s)" % [str(exp_head), str(g.get_head())]

	var body_var: Variant = expect.get("body")
	if not (body_var is Array):
		return "expect.body が不正"
	var body_arr: Array = body_var
	var exp_body: Array[Vector2i] = []
	for cell_var: Variant in body_arr:
		if not (cell_var is Array) or (cell_var as Array).size() < 2:
			return "expect.body の要素が不正"
		var cell_arr: Array = cell_var
		exp_body.append(Vector2i(int(cell_arr[0]), int(cell_arr[1])))
	var body_match: bool = g.body.size() == exp_body.size()
	if body_match:
		for bi: int in range(exp_body.size()):
			if g.body[bi] != exp_body[bi]:
				body_match = false
				break
	if not body_match:
		return "body 不一致 (期待=%s, 実際=%s)" % [str(exp_body), str(g.body)]

	var exp_dir: String = str(expect.get("direction", ""))
	if g.direction != exp_dir:
		return "direction 不一致 (期待=%s, 実際=%s)" % [exp_dir, g.direction]

	var exp_score: int = int(expect.get("score", -1))
	if g.score != exp_score:
		return "score 不一致 (期待=%d, 実際=%d)" % [exp_score, g.score]

	var exp_tick: int = int(expect.get("tick", -1))
	if g.tick != exp_tick:
		return "tick 不一致 (期待=%d, 実際=%d)" % [exp_tick, g.tick]

	var target_var: Variant = expect.get("target")
	if target_var == null:
		if g.has_target:
			return "target 不一致 (期待=null, 実際=%s)" % str(g.target)
	elif target_var is Array and (target_var as Array).size() >= 2:
		var t_arr: Array = target_var
		var exp_target := Vector2i(int(t_arr[0]), int(t_arr[1]))
		if not g.has_target or g.target != exp_target:
			return "target 不一致 (期待=%s, 実際=%s)" % [
				str(exp_target), str(g.target) if g.has_target else "null"
			]
	else:
		return "expect.target が不正"

	var exp_status: String = str(expect.get("status", ""))
	if g.status != exp_status:
		return "status 不一致 (期待=%s, 実際=%s)" % [exp_status, g.status]

	var exp_reason: String = str(expect.get("end_reason", ""))
	if g.end_reason != exp_reason:
		return "end_reason 不一致 (期待=%s, 実際=%s)" % [exp_reason, g.end_reason]

	return ""


func _test_describe_case_extended() -> void:
	print("[盤面を使う採点を、画面と同じ道で依頼する]")
	var sim_db := ContentDB.new()
	sim_db.load_catalog()
	for one: Array in [["snake", "l11-game-chase"], ["snake", "l20-game-final"]]:
		var sim_lesson: Dictionary = sim_db.get_lesson("python", str(one[0]), str(one[1]))
		var sim_task: Dictionary = sim_lesson.get("task", {})
		var solution_path: String = sim_db.root_dir.path_join(
			"curriculum/python/%s/lessons/%s/%s" % [one[0], one[1], sim_task.get("solution", "")])
		var graded: Dictionary = RunnerClient.new().run({
			"code": FileAccess.get_file_as_string(solution_path), "cases": sim_task.get("tests", []), "timeout": 5})
		_check(bool(graded.get("passed", false)), "%s の正解が、画面からの採点でも合格する：%s" % [one[1], graded.get("error")])

	print("[EditorScreen.describe_case sim & expect_in]")
	var sim_fail: PackedStringArray = EditorScreen.describe_case({
		"name": "障害物回避",
		"hidden": false,
		"kind": "sim",
		"passed": false,
		"error": null,
		"require": {
			"no_collision": true,
			"min_ticks_survived": 20,
			"min_targets": 4,
			"min_score": 40,
		},
		"actual": {
			"ticks": 5,
			"score": 10,
			"targets": 1,
			"end_reason": "wall",
		},
	})
	var sim_fail_text: String = "\n".join(sim_fail)
	_check("期待した条件：" in sim_fail_text and "衝突しないこと" in sim_fail_text
		and "20 ティック以上生存" in sim_fail_text and "目標 4 個以上" in sim_fail_text
		and "スコア 40 以上" in sim_fail_text,
		"sim 不合格の説明に期待条件がすべて出る: " + sim_fail_text)
	_check("実際の結果：" in sim_fail_text and "5 ティック" in sim_fail_text
		and "目標 1 個" in sim_fail_text and "スコア 10" in sim_fail_text
		and "壁に衝突" in sim_fail_text,
		"sim 不合格の説明に実際のティック・目標・スコア・終了理由が出る: " + sim_fail_text)

	var sim_finish: PackedStringArray = EditorScreen.describe_case({
		"name": "目標不足",
		"hidden": false,
		"kind": "sim",
		"passed": false,
		"error": null,
		"require": {"min_targets": 3},
		"actual": {"ticks": 60, "score": 10, "targets": 1, "end_reason": ""},
	})
	_check("完走" in "\n".join(sim_finish), "sim で衝突せず終了理由が空なら「完走」と出る")

	var sim_hidden: PackedStringArray = EditorScreen.describe_case({
		"name": "非公開通し",
		"hidden": true,
		"kind": "sim",
		"passed": false,
		"error": null,
		"require": {"min_targets": 99},
		"actual": {"ticks": 10, "score": 0, "targets": 0, "end_reason": "self"},
	})
	var sim_hidden_text: String = "\n".join(sim_hidden)
	_check("非公開" in sim_hidden_text and not ("99" in sim_hidden_text),
		"非公開の sim テストは条件や答えを見せない")

	var sim_err: PackedStringArray = EditorScreen.describe_case({
		"name": "エラー通し",
		"hidden": false,
		"kind": "sim",
		"passed": false,
		"error": {"name": "InvalidAction", "message": "None は使えません"},
		"require": {"no_collision": true},
		"actual": {"ticks": 0, "score": 0, "targets": 0, "end_reason": "error"},
	})
	_check("エラー：InvalidAction" in "\n".join(sim_err), "sim でエラーが出たときはエラー名と内容が出る")

	var exp_in_lines: PackedStringArray = EditorScreen.describe_case({
		"name": "斜め追尾",
		"hidden": false,
		"kind": "call",
		"call": "update(state)",
		"expect_in": "('up', 'left')",
		"expected": "('up', 'left')",
		"actual": "'down'",
		"passed": false,
		"error": null,
	})
	var exp_in_text: String = "\n".join(exp_in_lines)
	_check("呼び出し：update(state)" in exp_in_text
		and "期待した値（いずれか）：('up', 'left')" in exp_in_text
		and "返した値：'down'" in exp_in_text,
		"expect_in の call 不合格の説明に許容候補と返した値が出る: " + exp_in_text)

	var exp_in_hidden: PackedStringArray = EditorScreen.describe_case({
		"name": "非公開候補",
		"hidden": true,
		"kind": "call",
		"call": "update(state)",
		"expect_in": null,
		"expected": null,
		"actual": "'down'",
		"passed": false,
		"error": null,
	})
	var exp_in_hidden_text: String = "\n".join(exp_in_hidden)
	_check("非公開" in exp_in_hidden_text and not ("'down'" in exp_in_hidden_text),
		"非公開の expect_in テストは候補を見せない")


func _test_genre_content() -> void:
	print("[ContentDB genre]")
	var db := ContentDB.new()
	db.load_catalog()
	_check(db.has_genre_config("snake"), "snake のジャンル設定が存在する")
	var cfg: Dictionary = db.get_genre_config("snake")
	_check(str(cfg.get("id", "")) == "snake" and str(cfg.get("entry_function", "")) == "update",
		"snake の config.json を読み込める")
	var starter: String = db.get_genre_template("snake", "python", "starter")
	var sample: String = db.get_genre_template("snake", "python", "sample")
	_check("def update(" in starter, "snake の starter テンプレートを読み込める")
	_check("def update(" in sample, "snake の sample テンプレートを読み込める")
	_check(db.get_genre_config("../snake").is_empty(), "フォルダをまたぐジャンル id は読まない")
	_check(db.get_genre_template("../snake", "python", "starter") == "", "フォルダをまたぐテンプレートは読まない")
	_check(not ContentDB.is_safe_relative_path("../secret.py")
		and not ContentDB.is_safe_relative_path("/etc/passwd")
		and not ContentDB.is_safe_relative_path("C:/a.py")
		and ContentDB.is_safe_relative_path("templates/python/starter.py"),
		"相対パス検査でパストラバーサルと絶対パスを拒否する")


func _test_game_runner_session() -> void:
	print("[GameRunnerSession]")
	var session := GameRunnerSession.new()
	var box: Dictionary = {
		"started": false, "start_resp": {},
		"ticks": [], "closed": false, "close_reason": "",
	}
	session.session_started.connect(func(resp: Dictionary) -> void:
		box["started"] = true
		box["start_resp"] = resp
	)
	session.tick_received.connect(func(resp: Dictionary) -> void:
		var arr: Array = box["ticks"]
		arr.append(resp)
	)
	session.session_closed.connect(func(reason: String) -> void:
		box["closed"] = true
		box["close_reason"] = reason
	)

	var stateful_code := "count = 0\ndef update(state):\n    global count\n    count += 1\n    assert isinstance(state['head'], tuple)\n    print(f'ティック:{count}')\n    return 'right'\n"
	session.start(stateful_code, {"init_timeout": 3.0, "tick_timeout": 0.5})
	var init_ok: bool = await _await_condition(func() -> bool: return bool(box["started"]), 20000)
	var start_resp: Dictionary = box["start_resp"]
	_check(init_ok and bool(start_resp.get("ok", false)),
		"常駐セッションを開始できる: " + str(start_resp.get("error")))
	var pid: int = session.get_pid()
	_check(pid > 0 and session.is_process_alive(), "常駐ランナーのプロセスが起動している")

	var sample_game := SnakeGame.new()
	for i: int in range(3):
		var before_size: int = (box["ticks"] as Array).size()
		_check(session.send_tick(i, sample_game.build_state(null)), "tick %d を送信できる" % i)
		var got: bool = await _await_condition(
			func() -> bool: return (box["ticks"] as Array).size() > before_size,
			5000
		)
		_check(got, "tick %d の応答を受信できる" % i)
		if got:
			var tick_resp: Dictionary = (box["ticks"] as Array)[before_size]
			_check(bool(tick_resp.get("ok", false))
				and str(tick_resp.get("action", "")) == "right"
				and ("ティック:%d" % (i + 1)) in str(tick_resp.get("stdout", "")),
				"tick %d で状態維持・日本語出力・action が返る" % i)

	session.stop()
	_check(not session.is_active() and pid > 0 and session.has_process_exited() and not session.is_process_alive(),
		"stop() 後にプロセスが終了している")
	# 終了確認後に再度 stop() や is_process_alive() を呼んでも安全（終了済み PID へ再アクセスしない）
	session.stop(true)
	_check(session.has_process_exited() and not session.is_process_alive(),
		"終了確認後の再 stop() / is_process_alive() でも安全に終了済みを返す")

	# 初期化の見張り上限が runner.py の起動待ち（15秒）と矛盾せず、かつ上限で頭打ちになる
	var default_watchdog: int = GameRunnerSession.compute_init_watchdog_msec(2.0, 300.0)
	_check(default_watchdog >= 17000 and default_watchdog <= 25000,
		"初期化見張り上限が runner.py の起動待ち（15秒）＋init_timeout と矛盾しない: %d ms" % default_watchdog)
	var clamped_watchdog: int = GameRunnerSession.compute_init_watchdog_msec(999.0, 300.0)
	_check(clamped_watchdog == GameRunnerSession.compute_init_watchdog_msec(5.0, 300.0),
		"過大な init_timeout でも初期化見張り上限は上限値で頭打ちになる: %d ms" % clamped_watchdog)

	# 起動が遅い場合でも起動待ちの範囲内なら止まらず、起動が本当に固まった場合は必ず止まる
	_remove_dir(TEST_PROJECTS)
	var slow_runner_dir: String = ProjectSettings.globalize_path(TEST_PROJECTS.path_join("fake_slow_runner"))
	DirAccess.make_dir_recursive_absolute(slow_runner_dir.path_join("python"))
	var slow_script: FileAccess = FileAccess.open(slow_runner_dir.path_join("python/runner.py"), FileAccess.WRITE)
	if slow_script != null:
		slow_script.store_string(
			"import sys, time\n"
			+ "time.sleep(0.35)\n"
			+ "if sys.stdin.readline():\n"
			+ "    sys.stdout.write('{\"protocol\":1,\"op\":\"init\",\"ok\":true,\"stdout\":\"\",\"stderr\":\"\",\"truncated\":false,\"elapsed_ms\":1,\"error\":null}\\n')\n"
			+ "    sys.stdout.flush()\n"
			+ "    if sys.stdin.readline():\n"
			+ "        sys.stdout.write('{\"protocol\":1,\"op\":\"quit\",\"ok\":true}\\n')\n"
			+ "        sys.stdout.flush()\n"
		)
		slow_script.close()
	var slow_session := GameRunnerSession.new()
	slow_session.runner_dir = slow_runner_dir
	slow_session.startup_watchdog_sec = 5.0
	slow_session.init_watchdog_extra_sec = 0.5
	var slow_box: Dictionary = {"started": false, "resp": {}}
	slow_session.session_started.connect(func(resp: Dictionary) -> void:
		slow_box["started"] = true
		slow_box["resp"] = resp
	)
	slow_session.start("def update(state):\n    return 'right'\n", {"init_timeout": 0.1})
	var slow_ok: bool = await _await_condition(func() -> bool: return bool(slow_box["started"]), 8000)
	var slow_resp: Dictionary = slow_box["resp"]
	slow_session.stop()
	_check(slow_ok and bool(slow_resp.get("ok", false)) and slow_session.has_process_exited(),
		"起動に init_timeout より時間がかかっても起動待ちの範囲内なら失敗しない")

	var hung_runner_dir: String = ProjectSettings.globalize_path(TEST_PROJECTS.path_join("fake_hung_runner"))
	DirAccess.make_dir_recursive_absolute(hung_runner_dir.path_join("python"))
	var hung_script: FileAccess = FileAccess.open(hung_runner_dir.path_join("python/runner.py"), FileAccess.WRITE)
	if hung_script != null:
		hung_script.store_string("import time\ntime.sleep(30)\n")
		hung_script.close()
	var hung_session := GameRunnerSession.new()
	hung_session.runner_dir = hung_runner_dir
	hung_session.startup_watchdog_sec = 0.2
	hung_session.init_watchdog_extra_sec = 0.2
	var hung_box: Dictionary = {"started": false, "resp": {}, "closed": false}
	hung_session.session_started.connect(func(resp: Dictionary) -> void:
		hung_box["started"] = true
		hung_box["resp"] = resp
	)
	hung_session.session_closed.connect(func(_r: String) -> void:
		hung_box["closed"] = true
	)
	hung_session.start("def update(state):\n    return 'right'\n", {"init_timeout": 0.1})
	var hung_done: bool = await _await_condition(
		func() -> bool: return bool(hung_box["started"]) and bool(hung_box["closed"]),
		5000
	)
	var hung_resp: Dictionary = hung_box["resp"]
	var hung_err_var: Variant = hung_resp.get("error")
	var hung_err: Dictionary = hung_err_var if hung_err_var is Dictionary else {}
	hung_session.stop(true)
	_check(hung_done and not bool(hung_resp.get("ok", true))
		and str(hung_err.get("kind", "")) == "crash"
		and str(hung_err.get("name", "")) == "RunnerCrash"
		and hung_session.has_process_exited() and not hung_session.is_process_alive(),
		"起動が本当に固まった場合は見張りタイマーで必ず止まりプロセスが残らない: " + str(hung_err))
	_remove_dir(TEST_PROJECTS)

	# ティック中の無限ループで Timeout が返り、プロセスが止まる
	var loop_session := GameRunnerSession.new()
	var loop_box: Dictionary = {"started": false, "start_resp": {}, "tick_done": false, "tick_resp": {}}
	loop_session.session_started.connect(func(resp: Dictionary) -> void:
		loop_box["started"] = true
		loop_box["start_resp"] = resp
	)
	loop_session.tick_received.connect(func(resp: Dictionary) -> void:
		loop_box["tick_done"] = true
		loop_box["tick_resp"] = resp
	)
	loop_session.start("def update(state):\n    while True:\n        pass\n",
		{"init_timeout": 3.0, "tick_timeout": 0.2})
	await _await_condition(func() -> bool: return bool(loop_box["started"]), 20000)
	var loop_pid: int = loop_session.get_pid()
	loop_session.send_tick(0, sample_game.build_state(null))
	var got_timeout: bool = await _await_condition(func() -> bool: return bool(loop_box["tick_done"]), 6000)
	var timeout_resp: Dictionary = loop_box["tick_resp"]
	var timeout_err_var: Variant = timeout_resp.get("error")
	var timeout_err: Dictionary = timeout_err_var if timeout_err_var is Dictionary else {}
	loop_session.stop(true)
	_check(got_timeout and not bool(timeout_resp.get("ok", true))
		and str(timeout_err.get("name", "")) == "Timeout"
		and str(timeout_err.get("kind", "")) == "limit",
		"ティック中の無限ループで Timeout が返る: " + str(timeout_err))
	_check(loop_pid > 0 and loop_session.has_process_exited() and not loop_session.is_process_alive(),
		"タイムアウト後にプロセスが残らない")

	# 構文エラー・MissingFunction・InvalidAction・実行時エラー
	var syntax_resp: Dictionary = await _run_session_error_example({
		"code": "def update(state:\n    return 'right'\n",
		"init_timeout": 3.0,
	})
	var syntax_err: Dictionary = syntax_resp.get("error", {}) if syntax_resp.get("error") is Dictionary else {}
	_check(str(syntax_err.get("name", "")) == "SyntaxError" and int(syntax_err.get("line", 0)) == 1,
		"常駐セッションで構文エラーと行番号が返る: " + str(syntax_err))

	var missing_resp: Dictionary = await _run_session_error_example({
		"code": "x = 1\n",
		"init_timeout": 3.0,
	})
	var missing_err: Dictionary = missing_resp.get("error", {}) if missing_resp.get("error") is Dictionary else {}
	_check(str(missing_err.get("name", "")) == "MissingFunction" and str(missing_err.get("kind", "")) == "game",
		"update 未定義で MissingFunction（game）が返る: " + str(missing_err))

	var invalid_resp: Dictionary = await _run_session_error_example({
		"code": "def update(state):\n    return None\n",
		"init_timeout": 3.0,
		"tick_timeout": 0.5,
	})
	var invalid_err: Dictionary = invalid_resp.get("error", {}) if invalid_resp.get("error") is Dictionary else {}
	_check(str(invalid_err.get("name", "")) == "InvalidAction" and str(invalid_err.get("kind", "")) == "game",
		"不正な戻り値で InvalidAction（game）が返る: " + str(invalid_err))

	var runtime_resp: Dictionary = await _run_session_error_example({
		"code": "def update(state):\n    return state['no_such_key']\n",
		"init_timeout": 3.0,
		"tick_timeout": 0.5,
	})
	var runtime_err: Dictionary = runtime_resp.get("error", {}) if runtime_resp.get("error") is Dictionary else {}
	_check(str(runtime_err.get("name", "")) == "KeyError" and int(runtime_err.get("line", 0)) == 2,
		"ティック中の実行時エラーで行番号が返る: " + str(runtime_err))

	# 実行途中の即時 stop() でプロセスが確実に終わる
	var stop_session := GameRunnerSession.new()
	var stop_box: Dictionary = {"started": false}
	stop_session.session_started.connect(func(_r: Dictionary) -> void: stop_box["started"] = true)
	stop_session.start("def update(state):\n    return 'right'\n", {"init_timeout": 3.0})
	await _await_condition(func() -> bool: return bool(stop_box["started"]), 20000)
	var stop_pid: int = stop_session.get_pid()
	stop_session.stop()
	_check(stop_pid > 0 and stop_session.has_process_exited() and not stop_session.is_process_alive(),
		"実行途中の stop() でプロセスが終了する")

	# 処理中（無限ループのティック中）の stop(false) が猶予時間（300ms）を待たずすぐ終わる
	var busy_session := GameRunnerSession.new()
	var busy_box: Dictionary = {"started": false}
	busy_session.session_started.connect(func(_r: Dictionary) -> void: busy_box["started"] = true)
	busy_session.start("def update(state):\n    while True:\n        pass\n",
		{"init_timeout": 3.0, "tick_timeout": 1.0})
	var busy_started: bool = await _await_condition(func() -> bool: return bool(busy_box["started"]), 20000)
	_check(busy_started, "処理中停止テスト用のセッションを起動できる")
	if busy_started:
		_check(busy_session.send_tick(0, sample_game.build_state(null)), "無限ループのティックを送信できる")
		await process_frame
		await process_frame
		var stop_begin_msec: int = Time.get_ticks_msec()
		busy_session.stop(false)
		var stop_elapsed_msec: int = Time.get_ticks_msec() - stop_begin_msec
		_check(stop_elapsed_msec < GameRunnerSession.QUIT_GRACE_MSEC
			and busy_session.has_process_exited() and not busy_session.is_process_alive(),
			"処理中の stop(false) が猶予待ちせずすぐ終わる（%d ms）" % stop_elapsed_msec)
	else:
		busy_session.stop(true)

	# 64 KB を超える応答を書いて即終了するプロセスからも欠けずに受信できる
	_remove_dir(TEST_PROJECTS)
	var large_runner_dir: String = ProjectSettings.globalize_path(TEST_PROJECTS.path_join("fake_large_runner"))
	DirAccess.make_dir_recursive_absolute(large_runner_dir.path_join("python"))
	var large_script: FileAccess = FileAccess.open(large_runner_dir.path_join("python/runner.py"), FileAccess.WRITE)
	if large_script != null:
		large_script.store_string(
			"import json, sys\n"
			+ "sys.stdin.readline()\n"
			+ "resp = {\n"
			+ "    'protocol': 1, 'op': 'init', 'ok': False,\n"
			+ "    'stdout': '\\u3042' * 15000, 'stderr': '', 'truncated': False, 'elapsed_ms': 1,\n"
			+ "    'error': {'kind': 'runtime', 'name': 'ValueError', 'message': 'large_ok', 'file': 'main.py', 'line': 1, 'column': None, 'traceback': []},\n"
			+ "}\n"
			+ "sys.stdout.write(json.dumps(resp, ensure_ascii=True) + '\\n')\n"
			+ "sys.stdout.flush()\n"
		)
		large_script.close()
	var large_session := GameRunnerSession.new()
	large_session.runner_dir = large_runner_dir
	var large_box: Dictionary = {"started": false, "resp": {}}
	large_session.session_started.connect(func(resp: Dictionary) -> void:
		large_box["started"] = true
		large_box["resp"] = resp
	)
	large_session.start("def update(state):\n    return 'right'\n", {"init_timeout": 3.0})
	var large_done: bool = await _await_condition(func() -> bool: return bool(large_box["started"]), 8000)
	var large_resp: Dictionary = large_box["resp"]
	var large_err_var: Variant = large_resp.get("error")
	var large_err: Dictionary = large_err_var if large_err_var is Dictionary else {}
	var large_stdout: String = str(large_resp.get("stdout", ""))
	large_session.stop(true)
	_check(large_done and large_stdout.length() == 15000
		and str(large_err.get("name", "")) == "ValueError"
		and str(large_err.get("message", "")) == "large_ok",
		"64 KB を超える応答を書いて即終了しても欠けずに受信できる（len=%d, err=%s）" % [large_stdout.length(), str(large_err)])
	_remove_dir(TEST_PROJECTS)

	# 強制終了の後に自分が作った一時フォルダだけ消え、他のフォルダは残る
	var runner_tmp_root: String = OS.get_user_data_dir().path_join("runner")
	DirAccess.make_dir_recursive_absolute(runner_tmp_root)
	var other_dir: String = runner_tmp_root.path_join("gc_session_other_keep_%d" % Time.get_ticks_usec())
	DirAccess.make_dir_recursive_absolute(other_dir)
	var kill_dir_session := GameRunnerSession.new()
	var kill_dir_box: Dictionary = {"started": false}
	kill_dir_session.session_started.connect(func(_r: Dictionary) -> void: kill_dir_box["started"] = true)
	kill_dir_session.start("def update(state):\n    while True:\n        pass\n",
		{"init_timeout": 3.0, "tick_timeout": 1.0})
	var kill_dir_started: bool = await _await_condition(func() -> bool: return bool(kill_dir_box["started"]), 20000)
	var own_work_dir: String = kill_dir_session.get_last_work_dir_path()
	_check(kill_dir_started and own_work_dir != "" and DirAccess.dir_exists_absolute(own_work_dir),
		"セッション実行中は自分用の一時フォルダが存在する")
	if kill_dir_started:
		kill_dir_session.send_tick(0, sample_game.build_state(null))
		await process_frame
	kill_dir_session.stop(true)
	_check(own_work_dir != "" and not DirAccess.dir_exists_absolute(own_work_dir),
		"強制終了後に自分が作った gc_session_* フォルダが残らない")
	_check(DirAccess.dir_exists_absolute(other_dir),
		"他セッション用のフォルダは誤って消さない")
	DirAccess.remove_absolute(other_dir)

	# actions オプションがランナーへ転送される
	var custom_act_session := GameRunnerSession.new()
	var custom_act_box: Dictionary = {"started": false, "tick_done": false, "tick_resp": {}}
	custom_act_session.session_started.connect(func(_r: Dictionary) -> void: custom_act_box["started"] = true)
	custom_act_session.tick_received.connect(func(r: Dictionary) -> void:
		custom_act_box["tick_done"] = true
		custom_act_box["tick_resp"] = r
	)
	custom_act_session.start("def update(state):\n    return 'jump'\n",
		{"init_timeout": 3.0, "tick_timeout": 0.5, "actions": ["jump", "stay"]})
	var custom_started: bool = await _await_condition(func() -> bool: return bool(custom_act_box["started"]), 20000)
	if custom_started:
		custom_act_session.send_tick(0, sample_game.build_state(null))
	var custom_ticked: bool = await _await_condition(func() -> bool: return bool(custom_act_box["tick_done"]), 5000)
	var custom_resp: Dictionary = custom_act_box["tick_resp"]
	custom_act_session.stop()
	_check(custom_ticked and bool(custom_resp.get("ok", false)) and str(custom_resp.get("action", "")) == "jump",
		"actions オプションがランナーへ転送される: " + str(custom_resp.get("error")))


func _test_game_editor_screen() -> void:
	print("[Game EditorScreen]")
	_remove_dir(TEST_PROJECTS)
	_remove_dir(TEST_PROGRESS_DIR)
	var scene: PackedScene = load("res://scenes/main.tscn")
	var main: Node = scene.instantiate()
	main.project_root = TEST_PROJECTS
	main.progress_path = TEST_PROGRESS_FILE
	root.add_child(main)
	await process_frame

	var python: Dictionary = main.content.get_languages()[0]
	var snake: Dictionary = main.content.get_genres_for("python")[0]
	main.show_genre_select(python)
	main.show_course(snake)
	var course_buttons: Array = main._screen_root.find_children("*", "Button", true, false)
	var course_texts: Array = course_buttons.map(func(b: Button) -> String: return b.text)
	_check("ゲームを動かす" in course_texts, "コース画面に「ゲームを動かす」ボタンがある")

	main.show_game(snake)
	await process_frame
	_check(main.current_screen == "editor", "ゲームモードでエディタ画面を開ける")
	var screen: EditorScreen = main._screen_root.get_child(0) as EditorScreen
	_check(screen != null and screen.game_mode and screen.game_panel != null and screen.game_panel.canvas != null,
		"ゲームモードの盤面パネルとキャンバスが表示される")
	if screen == null:
		main.queue_free()
		await process_frame
		_remove_dir(TEST_PROJECTS)
		_remove_dir(TEST_PROGRESS_DIR)
		return

	_check("def update(" in screen.editor.text, "ゲームモードの初期コード（starter.py）が入る")
	screen.load_sample_code()
	_check("def update(" in screen.editor.text, "見本コード（sample_ai.py）を読み込める")

	# 見本コードで 1 ステップずつ 2 ティック進める
	screen.step_game()
	var step1_ok: bool = await _await_condition(func() -> bool: return screen.game.tick >= 1 or not screen.is_running, 20000)
	_check(step1_ok and screen.game.tick >= 1 and screen.current_error.is_empty(),
		"見本コードで 1 ステップ実行でき、エラーがない（tick=%d）" % screen.game.tick)
	screen.step_game()
	var step2_ok: bool = await _await_condition(func() -> bool: return screen.game.tick >= 2 or not screen.is_running, 5000)
	_check(step2_ok and screen.game.tick >= 2 and screen.current_error.is_empty(),
		"続けて 2 ティック目も進められる（tick=%d）" % screen.game.tick)
	screen.stop_game()
	_check(screen.game_session.has_process_exited() and not screen.game_session.is_process_alive(),
		"ゲーム停止後にランナープロセスが残らない")

	# 自動実行で複数ティック進んで二重送信がなく、入力が失われない
	var seen_seqs: Array[int] = []
	var seq_collector: Callable = func(resp: Dictionary) -> void:
		seen_seqs.append(int(resp.get("seq", -1)))
	screen.game_tick_processed.connect(seq_collector)
	screen.game_panel.speed_slider.value = 60
	screen.editor.text = (
		"expected_tick = 0\n"
		+ "def update(state):\n"
		+ "    global expected_tick\n"
		+ "    if state['tick'] != expected_tick:\n"
		+ "        raise AssertionError(f'expected {expected_tick}, got {state[\"tick\"]}')\n"
		+ "    expected_tick += 1\n"
		+ "    inp = state['input']\n"
		+ "    print(f'T{state[\"tick\"]}:{inp}')\n"
		+ "    return inp or state['direction']\n"
	)
	screen.start_game(false)
	_check(screen.game_panel.canvas.has_focus(), "ゲーム開始時に盤面へフォーカスが移る")
	# 起動直後（init 完了前）に積んだ入力が失われず tick 0 に届くこと
	screen.game.queue_input("up")
	var first_auto_ok: bool = await _await_condition(func() -> bool: return screen.game.tick >= 1 or not screen.is_running, 20000)
	if first_auto_ok and screen.is_running:
		screen.game.queue_input("left")
	var multi_auto_ok: bool = await _await_condition(func() -> bool: return screen.game.tick >= 4 or not screen.is_running, 10000)
	var seq_in_order: bool = seen_seqs.size() >= 4
	if seq_in_order:
		for idx: int in range(4):
			if seen_seqs[idx] != idx:
				seq_in_order = false
				break
	_check(multi_auto_ok and screen.current_error.is_empty() and seq_in_order,
		"自動実行で複数ティック進んで二重送信がない（tick=%d, seqs=%s, err=%s）" % [
			screen.game.tick, str(seen_seqs), str(screen.current_error)
		])
	var auto_out: String = screen.output_box.text
	_check("T0:up" in auto_out and ":left" in auto_out,
		"起動直後および実行中のキュー入力が失われない（out=%s）" % auto_out.replace("\n", " | "))

	# 自動実行中に 1 ステップを押すと一時停止へ遷移しステータスも更新される
	if screen.is_running:
		screen.step_game()
		_check(screen.is_game_paused and "一時停止" in screen.status_label.text,
			"自動実行中の 1 ステップ押下で一時停止表示に切り替わる")
	screen.game_tick_processed.disconnect(seq_collector)
	screen.stop_game()

	# SpinBox の未確定入力が get_seed_value() に反映される
	screen.game_panel.seed_spin.get_line_edit().text = "12345"
	_check(screen.game_panel.get_seed_value() == 12345,
		"シード入力欄の未確定テキストが get_seed_value() で反映される")
	screen.game_panel.seed_spin.value = 42

	# エラーになるコード → 盤面停止・行ハイライト・段階4ヒント→原因と直し方
	screen.editor.text = "def update(state):\n    return bad_var\n"
	screen.start_game(false)
	var err_done: bool = await _await_condition(
		func() -> bool: return not screen.is_running and not screen.current_error.is_empty(),
		20000
	)
	_check(err_done and screen.game.status == "error", "エラー時にゲームが停止する")
	_check(screen.game_session.has_process_exited() and not screen.game_session.is_process_alive(),
		"エラー停止後にランナープロセスが残らない")
	_check(screen.error_line == 1 and screen.editor.get_line_background_color(1) == EditorScreen.ERROR_LINE_COLOR,
		"エラー行に色が付く")
	_check("NameError" in screen.error_view.get_parsed_text() and screen.hint_button.visible,
		"段階4のエラー解説とヒントボタンが出る")
	var guard: int = 0
	while not screen.can_show_answer() and guard < 10:
		screen.show_next_hint()
		guard += 1
	_check(screen.can_show_answer(), "ヒントをすべて見ると原因と直し方を見られる")
	screen.show_answer()
	_check("原因：" in screen.error_view.get_parsed_text() and "直し方：" in screen.error_view.get_parsed_text(),
		"原因と直し方が表示される")

	# エラー後に開始して起動中（1 ティック完了前）に停止しても盤面状態とエラー表示が矛盾しない
	screen.start_game(false)
	screen.stop_game()
	_check(screen.game.status == "stopped", "起動中の停止で盤面状態が stopped になる")
	_check("NameError" in screen.error_view.get_parsed_text(),
		"1 ティック完了前に停止しても直前のエラー表示が復元される")

	# 直して再実行 → 類似問題に挑戦ボタンが出る
	screen.editor.text = "def update(state):\n    return state['direction']\n"
	screen.step_game()
	var fixed_ok: bool = await _await_condition(func() -> bool: return screen.game.tick >= 1, 20000)
	_check(fixed_ok and screen.practice_button.visible and "類似問題" in screen.error_view.get_parsed_text(),
		"エラーを直して動かすと「類似問題に挑戦」が出る")

	# 実行中に画面を離れてもプロセスが残らない
	var live_session: GameRunnerSession = screen.game_session
	var live_pid: int = live_session.get_pid()
	_check(live_pid > 0 and live_session.is_process_alive(), "画面を離れる前はランナープロセスが起動している")
	screen.back_requested.emit()
	await process_frame
	_check(main.current_screen == "course", "戻るボタンでコース画面へ戻れる")
	_check(live_pid > 0 and live_session.has_process_exited() and not live_session.is_process_alive(),
		"画面を離れたときに Python プロセスが残らない")

	main.queue_free()
	await process_frame
	_remove_dir(TEST_PROJECTS)
	_remove_dir(TEST_PROGRESS_DIR)


func _test_game_practice_lesson() -> void:
	print("[Game practice lesson]")
	_remove_dir(TEST_PROJECTS)
	_remove_dir(TEST_PROGRESS_DIR)
	var fake_now: Array[int] = [1790000000]
	var clock_fn: Callable = func() -> int: return fake_now[0]
	var rng := RandomNumberGenerator.new()
	rng.seed = 2027

	var scene: PackedScene = load("res://scenes/main.tscn")
	var main: Node = scene.instantiate()
	main.project_root = TEST_PROJECTS
	main.progress_path = TEST_PROGRESS_FILE
	main.progress_clock = clock_fn
	root.add_child(main)
	await process_frame

	var python: Dictionary = main.content.get_languages()[0]
	var snake: Dictionary = main.content.get_genres_for("python")[0]
	main.show_genre_select(python)
	main.show_course(snake)
	await process_frame
	var course_scrolls: Array = main._screen_root.find_children("*", "ScrollContainer", true, false)
	_check(not course_scrolls.is_empty(), "コース画面は ScrollContainer でスクロールできる")

	var test_lesson: Dictionary = {
		"id": "test-game-practice",
		"title": "テスト用ゲーム実践レッスン",
		"game_mode": true,
		"concepts": ["update(state)", "dict"],
		"review": {"status": "reviewed", "reviewer": "test", "date": "2026-12-25"},
		"sections": [
			{"type": "text", "body": "update(state) で進行方向を返す練習です。"},
		],
		"starter_code": "def update(state):\n    return state['direction']\n",
		"task": {
			"prompt": "今の進行方向をそのまま返す update(state) を作ろう。",
			"tests": [
				{
					"name": "右へ進む",
					"call": "update",
					"args": "{'direction': 'right'}",
					"expect": "'right'",
				},
				{
					"name": "候補一致確認",
					"call": "update",
					"args": "{'direction': 'up'}",
					"expect_in": "('up', 'left')",
				},
				{
					"name": "直進通し確認",
					"sim": {
						"seed": 1,
						"ticks": 3,
						"targets": [[19, 14]],
						"require": {"no_collision": true, "min_ticks_survived": 3},
					},
				},
			],
		},
		"quiz": [
			{
				"id": "q-game-1",
				"type": "predict_output",
				"question": "次のコードの出力を予想しよう。",
				"code": "print('right')\n",
				"answer": "right\n",
				"explanation": "right と出力されます。",
			},
			{
				"id": "q-game-2",
				"type": "choice",
				"question": "update(state) が返す値はどれ？",
				"choices": ["向きの文字列", "画面全体", "座標のリスト", "None"],
				"answer": 0,
				"explanation": "up/down/left/right の文字列を返します。",
			},
		],
	}

	main.show_lesson_data(test_lesson)
	await process_frame
	await process_frame
	_check(main.current_screen == "editor", "main.gd から game_mode のレッスンを開ける")
	var screen: EditorScreen = main._screen_root.get_child(0) as EditorScreen
	_check(screen != null and screen.game_mode and screen.has_lesson()
		and screen.game_panel != null and screen.lesson_view != null
		and screen.grade_button != null and screen.quiz_button != null,
		"ゲーム実践レッスンでは解説・採点・クイズ・盤面がすべて揃う")
	if screen == null:
		main.queue_free()
		await process_frame
		_remove_dir(TEST_PROJECTS)
		_remove_dir(TEST_PROGRESS_DIR)
		return

	# 見本を読むボタンが隠れ、load_sample_code() も効かない
	_check(screen.sample_button != null and not screen.sample_button.visible and screen.sample_button.disabled,
		"ゲーム実践レッスンでは「見本を読む」ボタンを隠して無効化する")
	var before_sample_code: String = screen.editor.text
	screen.load_sample_code()
	_check(screen.editor.text == before_sample_code,
		"ゲーム実践レッスンでは load_sample_code() でもコードが上書きされない")

	# 画面の幅（1280px）にレッスンの解説・コード・盤面・ツールバーが収まる
	var screen_rect: Rect2 = screen.get_global_rect()
	var lesson_rect: Rect2 = screen._lesson_panel.get_global_rect()
	var editor_rect: Rect2 = screen.editor.get_global_rect()
	var game_rect: Rect2 = screen.game_panel.get_global_rect()
	var canvas_rect: Rect2 = screen.game_panel.canvas.get_global_rect()
	var toolbar_min_w: float = screen._toolbar.get_combined_minimum_size().x
	_check(toolbar_min_w <= screen_rect.size.x + 1.0,
		"ツールバーの最小幅が画面幅に収まる（min=%.1f <= %.1f）" % [toolbar_min_w, screen_rect.size.x])
	_check(lesson_rect.size.x >= 200.0 and editor_rect.size.x >= 200.0 and game_rect.size.x >= 200.0
		and canvas_rect.size.x >= 200.0,
		"解説・コード・盤面がすべて十分な幅を持つ（lesson=%.1f, editor=%.1f, game=%.1f, canvas=%.1f）" % [
			lesson_rect.size.x, editor_rect.size.x, game_rect.size.x, canvas_rect.size.x
		])
	_check(lesson_rect.position.x >= screen_rect.position.x - 1.0
		and lesson_rect.end.x <= editor_rect.position.x + 1.0
		and editor_rect.end.x <= game_rect.position.x + 1.0
		and game_rect.end.x <= screen_rect.end.x + 1.0,
		"解説・コード・盤面が重ならず画面幅内に収まる（end=%.1f <= %.1f）" % [
			game_rect.end.x, screen_rect.end.x
		])

	# 実行中に「採点」を押したらゲームを止めてから採点が走り、課題合格と進捗記録が動く
	var stopped_box: Dictionary = {"count": 0}
	screen.game_stopped.connect(func(_reason: String) -> void: stopped_box["count"] = int(stopped_box["count"]) + 1)
	screen.step_game()
	var stepped: bool = await _await_condition(func() -> bool: return screen.game.tick >= 1 or not screen.is_running, 20000)
	_check(stepped and screen.is_running and screen.game_session.is_process_alive(),
		"ゲーム実践レッスンでゲームを動かせる")

	screen.grade_code()
	_check(int(stopped_box["count"]) >= 1
		and screen.game_session.has_process_exited() and not screen.game_session.is_process_alive(),
		"ゲーム実行中に「採点」を押すと常駐ゲームプロセスを止めてから採点を始める")
	var grade_res: Dictionary = await screen.run_finished
	_check(str(grade_res.get("mode", "")) == "grade" and bool(grade_res.get("passed", false)),
		"ゲーム実践レッスンの採点（call＋sim）が完了して合格する: " + str(grade_res))
	_check(not screen.sample_button.visible and screen.sample_button.disabled,
		"採点終了後もゲーム実践レッスンでは「見本を読む」が隠れたまま")
	var st_after_grade: Dictionary = main.progress_store.get_lesson_status("python", "snake", "test-game-practice")
	_check(screen.task_status_label.text == "課題：合格"
		and screen.quiz_status_label.text == "理解度：未"
		and bool(st_after_grade.get("task_passed", false))
		and not bool(st_after_grade.get("cleared", true)),
		"ゲーム実践レッスンで採点合格が課題状態と ProgressStore に記録される")

	# sim と expect_in の不合格結果が test_view に表示される
	screen.show_grade_result({
		"mode": "grade",
		"passed": false,
		"passed_count": 0,
		"total": 2,
		"cases": [
			{
				"name": "斜め移動",
				"hidden": false,
				"kind": "call",
				"call": "update(state)",
				"expect_in": "('up', 'left')",
				"expected": "('up', 'left')",
				"actual": "'down'",
				"passed": false,
				"error": null,
			},
			{
				"name": "障害物通し",
				"hidden": false,
				"kind": "sim",
				"passed": false,
				"error": null,
				"require": {"no_collision": true, "min_targets": 3},
				"actual": {"ticks": 4, "score": 0, "targets": 0, "end_reason": "obstacle"},
			},
		],
	})
	var fail_view_text: String = screen.test_view.get_parsed_text()
	_check("期待した値（いずれか）：('up', 'left')" in fail_view_text
		and "期待した条件：衝突しないこと / 目標 3 個以上" in fail_view_text
		and "障害物に衝突" in fail_view_text,
		"test_view に expect_in と sim の不合格詳細が表示される")

	# ゲーム実行中に理解度クイズを開くとゲームを止めてクイズが開き、合格でレッスンクリアと進捗保存される
	screen.step_game()
	var stepped2: bool = await _await_condition(func() -> bool: return screen.game.tick >= 1 or not screen.is_running, 20000)
	_check(stepped2 and screen.is_running, "クイズ前のゲーム再起動ができる")
	screen.open_quiz(rng)
	await process_frame
	_check(screen.quiz_panel != null and screen.game_session.has_process_exited()
		and not screen.game_session.is_process_alive(),
		"ゲーム実行中に理解度クイズを開くとゲームを止めてクイズパネルが開く")
	if screen.quiz_panel != null:
		var guard: int = 0
		while not screen.quiz_panel.is_summary and guard < 10:
			guard += 1
			var q: Dictionary = screen.quiz_panel.current_question()
			var qtype: String = str(q.get("type", ""))
			if qtype == "predict_output":
				screen.quiz_panel.answer_edit.text = str(q.get("answer", ""))
				screen.quiz_panel.submit_text_answer()
			elif qtype == "choice":
				var ans_disp: int = screen.quiz_panel.find_display_index_for_original(int(q.get("answer", -1)))
				screen.quiz_panel.choose_option(ans_disp)
			screen.quiz_panel.next_question()
		screen.quiz_panel.close()
		await process_frame

	var st_after_quiz: Dictionary = main.progress_store.get_lesson_status("python", "snake", "test-game-practice")
	_check(screen.task_status_label.text == "課題：合格"
		and screen.quiz_status_label.text == "理解度：合格"
		and "レッスンクリア！" in screen.clear_status_label.text
		and bool(st_after_quiz.get("task_passed", false))
		and bool(st_after_quiz.get("quiz_passed", false))
		and bool(st_after_quiz.get("cleared", false)),
		"ゲーム実践レッスンでも課題＋理解度クイズの両方合格でレッスンクリアになる")

	var reloaded := ProgressStore.new(TEST_PROGRESS_FILE, clock_fn)
	reloaded.load_data()
	var st_reloaded: Dictionary = reloaded.get_lesson_status("python", "snake", "test-game-practice")
	_check(bool(st_reloaded.get("cleared", false)),
		"ゲーム実践レッスンのクリア記録がファイルに保存され読み戻せる")

	main.queue_free()
	await process_frame
	_remove_dir(TEST_PROJECTS)
	_remove_dir(TEST_PROGRESS_DIR)
