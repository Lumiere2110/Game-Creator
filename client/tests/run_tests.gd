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
	await _test_main_scene()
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

	main.show_learning_placeholder(main.content.get_genres_for("python")[0])
	_check(main.current_screen == "learning_placeholder", "学習画面（仮）に移れる")
	_check(main.selected_genre.get("id") == "snake", "選んだジャンルが記録される")

	main.queue_free()
	await process_frame
