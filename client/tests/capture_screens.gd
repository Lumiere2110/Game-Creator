extends SceneTree
## 主な画面を PNG に保存する。見た目は自動テストでは確かめられないので、人が見るために CI で撮る。
## godot --path client --script res://tests/capture_screens.gd -- <保存先のフォルダ>
## 本物の進捗や作品には触れず、専用の場所だけを使う。

const TEST_DIR := "user://capture_screens"

var _out: String = ""
var _main: Node = null
var _count: int = 0


func _initialize() -> void:
	_run()


func _run() -> void:
	var args: PackedStringArray = OS.get_cmdline_user_args()
	_out = args[0] if not args.is_empty() else ProjectSettings.globalize_path("user://screens")
	DirAccess.make_dir_recursive_absolute(_out)
	var scene: PackedScene = load("res://scenes/main.tscn")
	_main = scene.instantiate()
	_main.progress_path = TEST_DIR + "/progress.json"
	_main.settings_path = TEST_DIR + "/settings.json"
	_main.project_root = TEST_DIR + "/projects"
	_main.freedev_root = TEST_DIR + "/freedev"
	root.add_child(_main)
	await _shot("onboarding")
	_main.show_title()
	await _shot("title")
	_main.open_settings()
	await _shot("settings")
	_main.show_title()
	_main.open_about()
	await _shot("about")
	_main.show_language_select()
	await _shot("language")
	_main.show_genre_select(_main.content.get_languages()[0])
	await _shot("genre")
	var genre: Dictionary = _main.content.get_genres_for("python")[0]
	_main.show_course(genre)
	await _shot("course")
	_main.show_lesson("l05-functions")
	await _shot("lesson")
	var screen: EditorScreen = _editor()
	screen.open_quiz()
	await _shot("quiz")
	_main.show_lesson("l12-game-avoid")
	await _shot("game_lesson")
	_main.show_game(genre)
	screen = _editor()
	screen.load_sample_code()
	await _play(screen, 40)
	await _shot("game")

	var scout: Dictionary = _main.content.get_genres_for("python")[1]
	_main.show_game(scout)
	screen = _editor()
	screen.load_sample_code(true)
	await _play(screen, 9)
	await _shot("scout_game")
	screen.stop_game()
	await _play(screen, 60)
	await _shot("scout_clear")
	_main.show_course(scout)
	await _shot("scout_course")

	var web: Dictionary = {}
	for one: Dictionary in _main.content.get_languages():
		if one["id"] == "web":
			web = one
	_main.show_genre_select(web)
	_main.show_course(_main.content.get_genres_for("web")[0])
	await _shot("web_course")
	_main.show_lesson("w01-html-basics")
	screen = _editor()
	screen.grade_code()
	await screen.run_finished
	await _shot("web_lesson")
	screen.open_quiz()
	await _shot("web_quiz")
	_main.show_genre_select(_main.content.get_languages()[0])
	_main.show_course(genre)

	var store: FreeDevStore = _main._freedev_store()
	var sample: String = _main.content.get_genre_template("snake", "python", "sample")
	var id: String = store.create_project("ネオンの迷路", sample, {
		"board": {"width": 20, "height": 15, "obstacles": FreeDevConfig.preset_obstacles("blocks", 20, 15)},
		"rules": {"target_count": 3, "bonus_enabled": true},
		"look": {"color": "violet", "shape": "hexagon"},
		"drones": [{"pos": [2, 1], "behavior": "patrol_h"}, {"pos": [18, 13], "behavior": "chase"}],
	})
	store.create_project("ワープ実験", sample, {"rules": {"wall_mode": "wrap"}})
	_main.show_freedev_hub()
	await _shot("freedev_hub")
	_main.open_freedev_project(id)
	screen = _editor()
	await _play(screen, 400)
	await _shot("freedev_game")
	screen.open_rules()
	await _shot("freedev_rules")
	var panel: FreeDevOverlay = screen.freedev_panel
	var scroll: ScrollContainer = panel.body.get_parent()
	scroll.scroll_vertical = 10000
	await _shot("freedev_rules_bottom")
	screen.close_freedev_panel()
	screen.open_challenges()
	await _shot("freedev_challenges")

	await _c_editor_shots(genre)

	# 文字を最大にしたときに、はみ出したり重なったりしないか
	_main.settings_store.set_value("ui_scale", 1.4)
	_main.settings_store.set_value("code_font_size", 24)
	_main.apply_settings()
	_main.show_course(genre)
	await _shot("large_course")
	_main.show_lesson("l12-game-avoid")
	await _shot("large_game_lesson")
	_main.open_freedev_project(id)
	screen = _editor()
	screen.open_rules()
	await _shot("large_freedev_rules")
	print("GC_SCREENS_SAVED %d" % _count)
	_main.queue_free()
	await process_frame
	quit()


## C言語はまだ準備中で、画面からは開けない。エディタの見た目だけを、決まった結果を入れて撮る。
func _c_editor_shots(genre: Dictionary) -> void:
	var c_lang: Dictionary = {}
	for one: Dictionary in _main.content.get_languages():
		if one["id"] == "c":
			c_lang = one
	var screen := EditorScreen.new()
	screen.setup(_main.content, c_lang, genre, TEST_DIR + "/c_projects")
	_main.hide()
	root.add_child(screen)
	screen.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	screen.editor.text = "#include <stdio.h>\n\n/* 合計を求める */\nint main(void) {\n    int sum;\n    for (int i = 1; i <= 3; i++) {\n        sum += i;  // 足す\n    }\n    printf(\"%d\\n\", sum);\n    return 0;\n}\n"
	var warning: Dictionary = {"kind": "warning", "name": "UninitializedVariable", "message": "variable 'sum' is uninitialized when used here",
		"file": "main.c", "line": 7, "column": 9, "traceback": []}
	screen.show_result({"ok": true, "stdout": "6\n", "stderr": "", "error": null, "exit_code": 0, "warnings": [warning]})
	screen.show_next_hint()
	await _shot("c_warning")
	screen.editor.text = screen.editor.text.replace("i++) {", "i++ {")
	screen.show_result({"ok": false, "stdout": "", "stderr": "", "exit_code": null, "warnings": [warning], "error": {"kind": "compile",
		"name": "MissingParenthesis", "message": "expected ')'\n（6 行目：to match this '('）", "file": "main.c", "line": 6, "column": 32, "traceback": []}})
	await _shot("c_error")
	screen.queue_free()
	for id: String in ["c01-compile-main", "c03-variables-types", "c05-safe-input"]:
		screen = EditorScreen.new()
		screen.setup(_main.content, c_lang, genre, TEST_DIR + "/c_projects", _main.content.get_lesson("c", "snake", id))
		root.add_child(screen)
		screen.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		await _shot(id)
		await process_frame
		screen.lesson_view.scroll_to_line(screen.lesson_view.get_line_count() - 1)
		await _shot(id + "_task")
		screen.queue_free()
	_main.show()
	await process_frame


func _editor() -> EditorScreen:
	return _main._screen_root.get_child(0)


func _play(screen: EditorScreen, ticks: int) -> void:
	screen.game_panel.set_tick_ms(60)
	screen.start_game()
	var deadline: int = Time.get_ticks_msec() + 30000
	while screen.is_running and screen.game.tick < ticks and Time.get_ticks_msec() < deadline:
		await process_frame
	if screen.is_running:
		screen.toggle_pause_game()


func _shot(shot_name: String) -> void:
	for i: int in range(6):
		await process_frame
	await RenderingServer.frame_post_draw
	_count += 1
	var err: Error = root.get_texture().get_image().save_png(_out.path_join("%02d_%s.png" % [_count, shot_name]))
	if err != OK:
		printerr("画像を保存できません：", shot_name)
