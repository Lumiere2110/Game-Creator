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
	_test_error_help()
	await _test_error_panel()
	print("%d 件中 %d 件失敗" % [_count, _failures])
	if _failures == 0:
		print("GC_TESTS_PASSED")
	quit(1 if _failures > 0 else 0)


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
	var scene: PackedScene = load("res://scenes/main.tscn")
	_check(scene != null, "main.tscn を読み込める")
	if scene == null:
		return
	var main: Node = scene.instantiate()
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


const TEST_PROJECTS := "user://test_projects"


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
	var lesson_ids: Array = course.get("units", [{}])[0].get("lessons", [])
	_check(lesson_ids.size() >= 5, "入門レッスンが5本以上ある")
	var lesson := db.get_lesson("python", "snake", "l01-print")
	_check(lesson.get("id") == "l01-print", "レッスンを読み込める")
	_check(lesson.get("starter_code") == _read_lesson_file("l01-print", "starter.py"), "最初のコードがファイルから入る")
	_check(lesson.get("task", {}).get("tests", []).size() >= 1, "課題のテストがある")
	_check(db.get_lesson("python", "snake", "no-such-lesson").is_empty(), "ないレッスンは空")
	_check(db.get_lesson("python", "snake", "../l01-print").is_empty(), "フォルダをまたぐ id は読まない")
	_check(db.get_course("python", "website").is_empty(), "コースのないジャンルは空")


func _test_course_screen() -> void:
	print("[Course screen]")
	var scene: PackedScene = load("res://scenes/main.tscn")
	var main: Node = scene.instantiate()
	main.project_root = TEST_PROJECTS
	root.add_child(main)
	await process_frame
	main.show_genre_select(main.content.get_languages()[0])
	main.show_course(main.content.get_genres_for("python")[0])
	_check(main.current_screen == "course", "コース画面に移れる")
	var buttons: Array = main._screen_root.find_children("*", "Button", true, false)
	var texts: Array = buttons.map(func(b: Button) -> String: return b.text)
	_check("1. 画面に文字を出す" in texts, "レッスンが番号つきで並ぶ: " + str(texts))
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

	var non_py_kinds: Array[String] = ["limit", "sandbox", "crash", "grading"]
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
	var checked := 0
	var pattern_checked := 0
	var mismatches := PackedStringArray()
	for entry_variant in catalog.get("errors", []):
		var entry: Dictionary = entry_variant
		var entry_name := str(entry.get("name", ""))
		for example_variant in entry.get("examples", []):
			var example: Dictionary = example_variant
			var req: Dictionary = {
				"code": str(example.get("code", "")),
				"stdin": str(example.get("stdin", "")),
				"timeout": example.get("timeout", 5),
			}
			var result := runner.run(req)
			var error_variant: Variant = result.get("error")
			if not error_variant is Dictionary:
				mismatches.append("%s: エラーにならず" % entry_name)
				continue
			var error: Dictionary = error_variant
			var resolved := help.resolve(error)
			checked += 1
			var expected_pattern := str(example.get("pattern", ""))
			if expected_pattern != "":
				pattern_checked += 1
			if str(error.get("name", "")) != entry_name:
				mismatches.append("%s: 実際のエラー名が違う → %s" % [entry_name, str(error.get("name", ""))])
			elif str(resolved.get("pattern_id", "")) != expected_pattern:
				mismatches.append("%s: %s → %s" % [entry_name, str(error.get("message", "")), str(resolved.get("pattern_id", ""))])
	_check(pattern_checked >= 20 and checked >= pattern_checked and mismatches.is_empty(),
		"全例（%d 件、うちパターン %d 件）が Godot でも実際のエラー・パターンに当たる %s" % [checked, pattern_checked, str(mismatches)])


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
