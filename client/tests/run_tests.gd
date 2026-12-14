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
		screen.back_requested.emit()
		_check(main.current_screen == "genre_select", "エディタの「戻る」でジャンル選択に戻る")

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
