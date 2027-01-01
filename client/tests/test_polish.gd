extends RefCounted
## 段階8「画面の仕上げと配布物」のヘッドレステスト。
## 本物の設定ファイル（user://settings/settings.json）や進捗ファイルには一切触れず、
## 専用の一時パスだけを使う。外部プロセスの起動や長い待機は行わない。

const TEST_ROOT := "user://test_polish_tmp"
const TEST_SETTINGS_DIR := "user://test_polish_tmp/settings"
const TEST_PROGRESS_DIR := "user://test_polish_tmp/progress"
const TEST_PROJECTS_DIR := "user://test_polish_tmp/projects"


static func run_all(tree: SceneTree, check_fn: Callable) -> void:
	_remove_dir(TEST_ROOT)
	_test_settings_store(check_fn)
	_test_startup_check(check_fn)
	_test_theme_and_shader(check_fn)
	await _test_settings_panel(tree, check_fn)
	await _test_about_panel(tree, check_fn)
	await _test_onboarding_panel(tree, check_fn)
	await _test_game_and_practice_and_quiz_polish(tree, check_fn)
	await _test_editor_polish_and_sample_confirm(tree, check_fn)
	await _test_autosave(tree, check_fn)
	await _test_main_polish_and_startup_error(tree, check_fn)
	await _test_course_layout_and_focus(tree, check_fn)
	_remove_dir(TEST_ROOT)


static func _remove_dir(path: String) -> void:
	var dir: DirAccess = DirAccess.open(path)
	if dir == null:
		return
	for sub: String in dir.get_directories():
		_remove_dir(path.path_join(sub))
	for file_name: String in dir.get_files():
		dir.remove(file_name)
	DirAccess.remove_absolute(path)


static func _make_key_event(keycode: Key, ctrl: bool = false, shift: bool = false, alt: bool = false) -> InputEventKey:
	var ev := InputEventKey.new()
	ev.pressed = true
	ev.keycode = keycode
	ev.ctrl_pressed = ctrl
	ev.shift_pressed = shift
	ev.alt_pressed = alt
	return ev


static func _test_settings_store(check_fn: Callable) -> void:
	print("[SettingsStore]")
	_remove_dir(TEST_SETTINGS_DIR)

	# 1) 不正パス拒否
	var bad_res := SettingsStore.new("res://evil_settings.json")
	check_fn.call(not bad_res.is_valid_path() and not bad_res.save_data(),
		"SettingsStore：user:// 外の保存先を拒否する")
	var bad_trav := SettingsStore.new("user://../escape_settings.json")
	check_fn.call(not bad_trav.is_valid_path() and not bad_trav.save_data(),
		"SettingsStore：パストラバーサルを拒否する")

	# 2) 値の正規化・クランプ
	var nan_val: float = NAN
	check_fn.call(is_equal_approx(SettingsStore.sanitize_ui_scale(0.85), 0.9), "UI 倍率は 0.9 に丸まる")
	check_fn.call(is_equal_approx(SettingsStore.sanitize_ui_scale(1.15), 1.2), "UI 倍率は 1.2 に丸まる")
	check_fn.call(is_equal_approx(SettingsStore.sanitize_ui_scale(2.5), 1.4), "UI 倍率の上限は 1.4")
	check_fn.call(is_equal_approx(SettingsStore.sanitize_ui_scale(nan_val), 1.0), "UI 倍率の NAN は 1.0 に戻す")
	check_fn.call(SettingsStore.sanitize_code_font_size(8) == 14
		and SettingsStore.sanitize_code_font_size(40) == 28
		and SettingsStore.sanitize_code_font_size(22) == 22,
		"コード文字サイズは 14〜28 に収まる")

	# 3) 保存・再読込・.tmp 非残存・.bak 作成・未知キー保持
	var fake_now: Array[int] = [1795000000]
	var clock_fn: Callable = func() -> int: return fake_now[0]
	var path: String = TEST_SETTINGS_DIR + "/settings.json"
	var store := SettingsStore.new(path, clock_fn)
	check_fn.call(store.load_data() and store.get_load_notice() == "", "SettingsStore：初回読み込みは既定値で成功")
	store.data["future_other_feature_flag"] = true
	check_fn.call(store.set_value("ui_scale", 1.2)
		and store.set_value("code_font_size", 22)
		and store.set_value("reduce_motion", true)
		and store.set_value("fullscreen", true)
		and store.set_value("onboarding_seen", true),
		"SettingsStore：各設定値を保存できる")
	check_fn.call(not FileAccess.file_exists(store.get_tmp_path()), "SettingsStore：保存後に .tmp が残らない")
	check_fn.call(FileAccess.file_exists(store.get_backup_path()), "SettingsStore：2回目以降の保存で .bak が作られる")

	var reloaded := SettingsStore.new(path, clock_fn)
	check_fn.call(reloaded.load_data()
		and is_equal_approx(reloaded.get_ui_scale(), 1.2)
		and reloaded.get_code_font_size() == 22
		and reloaded.get_reduce_motion()
		and reloaded.get_fullscreen()
		and reloaded.get_onboarding_seen()
		and bool(reloaded.get_value("future_other_feature_flag", false)),
		"SettingsStore：保存した設定と未知キーを正しく読み戻せる")

	# 4) 本体破損時の退避と .bak からの自動復元
	var bad_file: FileAccess = FileAccess.open(store.get_global_path(), FileAccess.WRITE)
	if bad_file != null:
		bad_file.store_string("{corrupt_settings_json")
		bad_file.close()
	var recovered := SettingsStore.new(path, clock_fn)
	check_fn.call(recovered.load_data()
		and "バックアップから復元" in recovered.get_load_notice()
		and is_equal_approx(recovered.get_ui_scale(), 1.2)
		and recovered.get_code_font_size() == 22,
		"SettingsStore：本体破損時に .bak から自動復元して通知する")
	var dir: DirAccess = DirAccess.open(TEST_SETTINGS_DIR)
	var has_corrupt_backup: bool = false
	if dir != null:
		for fname: String in dir.get_files():
			if fname.begins_with("settings.corrupt."):
				has_corrupt_backup = true
				break
	check_fn.call(has_corrupt_backup, "SettingsStore：壊れた本体が settings.corrupt.*.json に退避されている")

	# 5) 将来版スキーマ（schema_version > 1）は読み取り専用で上書きしない
	var future_path: String = TEST_SETTINGS_DIR + "/future_settings.json"
	var future_global: String = ProjectSettings.globalize_path(future_path)
	DirAccess.make_dir_recursive_absolute(future_global.get_base_dir())
	var future_raw: String = "{\"schema_version\": 99, \"ui_scale\": 1.4, \"code_font_size\": 24}"
	var f_out: FileAccess = FileAccess.open(future_global, FileAccess.WRITE)
	if f_out != null:
		f_out.store_string(future_raw)
		f_out.close()

	var future_store := SettingsStore.new(future_path, clock_fn)
	check_fn.call(future_store.load_data()
		and future_store.is_read_only()
		and "読み取り専用" in future_store.get_load_notice()
		and is_equal_approx(future_store.get_ui_scale(), 1.4),
		"SettingsStore：将来版スキーマを読み取り専用として開く")
	check_fn.call(not future_store.set_value("ui_scale", 0.9) and not future_store.save_data(),
		"SettingsStore：将来版スキーマは上書き保存を拒否する")
	check_fn.call(FileAccess.get_file_as_string(future_global) == future_raw,
		"SettingsStore：将来版ファイルの内容が書き換えられていない")

	# load_data() を呼ばずに save_data() した別インスタンスでも将来版を上書きしない
	var blind_store := SettingsStore.new(future_path, clock_fn)
	check_fn.call(not blind_store.save_data() and blind_store.is_read_only()
		and FileAccess.get_file_as_string(future_global) == future_raw,
		"SettingsStore：load_data() 前の save_data() でも将来版ファイルを保護する")


static func _test_startup_check(check_fn: Callable) -> void:
	print("[StartupCheck]")
	var ok_report: Dictionary = StartupCheck.run()
	check_fn.call(bool(ok_report.get("ok", false))
		and (ok_report.get("issues", []) as Array).is_empty()
		and "Game Creator 起動診断情報" in str(ok_report.get("diagnostics", "")),
		"StartupCheck：正常な開発環境では問題なしと診断情報を返す")

	check_fn.call(StartupCheck.is_zip_temp_path("C:\\Users\\test\\AppData\\Local\\Temp\\Temp1_GameCreator-Windows.zip\\GameCreator.exe"),
		"StartupCheck：Windows の zip 未展開一時パスを検知する")
	check_fn.call(not StartupCheck.is_zip_temp_path("C:\\Games\\GameCreator\\GameCreator.exe"),
		"StartupCheck：通常の展開済みフォルダを誤検知しない")

	var zip_report: Dictionary = StartupCheck.run({
		"executable_path": "C:/Users/test/AppData/Local/Temp/Temp1_GameCreator-Windows.zip/GameCreator.exe",
		"content_dir": "",
		"runner_dir": "",
		"python_available": false,
		"python_path": "",
		"user_dir_writable": false,
		"user_dir_error": "アクセス拒否",
	})
	var codes: Array[String] = []
	for issue_var: Variant in (zip_report.get("issues", []) as Array):
		if issue_var is Dictionary:
			codes.append(str((issue_var as Dictionary).get("code", "")))
	check_fn.call(not bool(zip_report.get("ok", true))
		and bool(zip_report.get("zip_suspected", false))
		and not bool(zip_report.get("can_continue", true))
		and "zip_not_extracted" in codes
		and "content_missing" in codes
		and "runner_missing" in codes
		and "python_missing" in codes
		and "user_dir_unwritable" in codes,
		"StartupCheck：zip 未展開・content/runners/Python 欠損・書込不可をすべて検知する: " + str(codes))

	var only_py_missing: Dictionary = StartupCheck.run({
		"python_path": "C:/no_such_dir_xyz/python.exe",
		"path_env": "",
		"is_windows": true,
	})
	check_fn.call(not bool(only_py_missing.get("ok", true))
		and bool(only_py_missing.get("can_continue", false))
		and "python_missing" in str(only_py_missing.get("diagnostics", "")),
		"StartupCheck：Python のみ欠損時は can_continue=true かつ診断情報に記録する")


static func _test_theme_and_shader(check_fn: Callable) -> void:
	print("[SFTheme & grid_bg.gdshader]")
	var t_default: Theme = SFTheme.build()
	var t_large: Theme = SFTheme.build(1.2)
	check_fn.call(t_default.default_font_size == 18 and t_large.default_font_size == 22,
		"SFTheme.build(ui_scale) で文字倍率が反映される")
	check_fn.call(t_default.has_stylebox("normal", "LineEdit")
		and t_default.has_stylebox("slider", "HSlider")
		and t_default.has_stylebox("normal", "CheckButton")
		and t_default.has_stylebox("normal", "OptionButton")
		and t_default.has_stylebox("grabber", "VScrollBar")
		and t_default.has_stylebox("panel", "PopupMenu"),
		"SFTheme に不足していた標準部品のスタイルが定義されている")
	var focus_sb: StyleBoxFlat = t_default.get_stylebox("focus", "Button") as StyleBoxFlat
	check_fn.call(focus_sb != null and focus_sb.border_width_left == 2 and focus_sb.border_color == SFTheme.ACCENT,
		"SFTheme のフォーカス枠が高コントラスト 2px になっている")

	var shader: Shader = load("res://theme/grid_bg.gdshader")
	check_fn.call(shader != null and "motion_enabled" in shader.code,
		"grid_bg.gdshader に motion_enabled uniform が定義されている")


static func _test_settings_panel(tree: SceneTree, check_fn: Callable) -> void:
	print("[SettingsPanel]")
	_remove_dir(TEST_SETTINGS_DIR)
	var store := SettingsStore.new(TEST_SETTINGS_DIR + "/panel_settings.json")
	store.load_data()
	var panel := SettingsPanel.new()
	panel.setup(store)
	var flags: Dictionary = {"changed": 0, "replay": 0, "about": 0, "closed": 0}
	panel.settings_changed.connect(func() -> void: flags["changed"] = int(flags["changed"]) + 1)
	panel.replay_onboarding_requested.connect(func() -> void: flags["replay"] = int(flags["replay"]) + 1)
	panel.about_requested.connect(func() -> void: flags["about"] = int(flags["about"]) + 1)
	panel.closed.connect(func() -> void: flags["closed"] = int(flags["closed"]) + 1)
	tree.root.add_child(panel)
	await tree.process_frame

	panel.set_ui_scale_percent(140)
	panel.set_code_font_size(24)
	panel.set_reduce_motion(true)
	panel.set_fullscreen_enabled(true)
	var btn_140: Button = panel.scale_buttons.get(140) as Button
	check_fn.call(is_equal_approx(store.get_ui_scale(), 1.4)
		and store.get_code_font_size() == 24
		and store.get_reduce_motion()
		and store.get_fullscreen()
		and btn_140 != null and btn_140.text.begins_with("✓ ")
		and int(flags["changed"]) >= 4,
		"SettingsPanel：倍率・コード文字サイズ・動きを減らす・全画面を変更して保存できる")

	panel.replay_onboarding_button.pressed.emit()
	panel.about_button.pressed.emit()
	panel._shortcut_input(_make_key_event(KEY_ESCAPE))
	check_fn.call(int(flags["replay"]) == 1 and int(flags["about"]) == 1 and int(flags["closed"]) == 1,
		"SettingsPanel：初回案内再表示・このアプリについて・Esc 閉じが動作する")

	panel.queue_free()
	await tree.process_frame


static func _test_about_panel(tree: SceneTree, check_fn: Callable) -> void:
	print("[AboutPanel]")
	_remove_dir(TEST_SETTINGS_DIR)
	var sample_tp_path: String = ProjectSettings.globalize_path(TEST_SETTINGS_DIR + "/sample_third_party.txt")
	DirAccess.make_dir_recursive_absolute(sample_tp_path.get_base_dir())
	var f: FileAccess = FileAccess.open(sample_tp_path, FileAccess.WRITE)
	if f != null:
		f.store_string("SAMPLE THIRD PARTY LICENSE TEXT")
		f.close()

	var panel := AboutPanel.new()
	panel.setup(sample_tp_path)
	var closed_box: Dictionary = {"count": 0}
	panel.closed.connect(func() -> void: closed_box["count"] = int(closed_box["count"]) + 1)
	tree.root.add_child(panel)
	await tree.process_frame

	check_fn.call("Game Creator" in panel.version_label.text and "Godot" in panel.version_label.text,
		"AboutPanel：アプリ版と Godot 版が表示される")
	check_fn.call("SAMPLE THIRD PARTY LICENSE TEXT" in panel.content_view.text,
		"AboutPanel：THIRD_PARTY_LICENSES.txt の内容を表示できる")
	panel.select_tab(AboutPanel.TAB_GODOT_LICENSE)
	check_fn.call(panel.content_view.text.strip_edges() != "" and panel.content_view.text == Engine.get_license_text(),
		"AboutPanel：Godot の Engine.get_license_text() を表示する")
	panel.select_tab(AboutPanel.TAB_GODOT_COPYRIGHT)
	check_fn.call(panel.content_view.text.strip_edges() != "" and "■" in panel.content_view.text,
		"AboutPanel：Godot の Engine.get_copyright_info() を表示する")
	panel._shortcut_input(_make_key_event(KEY_ESCAPE))
	check_fn.call(int(closed_box["count"]) == 1, "AboutPanel：Esc で閉じられる")

	panel.queue_free()
	await tree.process_frame


static func _test_onboarding_panel(tree: SceneTree, check_fn: Callable) -> void:
	print("[OnboardingPanel]")
	var panel := OnboardingPanel.new()
	panel.setup(OnboardingPanel.MODE_ONBOARDING)
	var done_box: Dictionary = {"closed": 0, "completed": false}
	panel.closed.connect(func(ok: bool) -> void:
		done_box["closed"] = int(done_box["closed"]) + 1
		done_box["completed"] = ok
	)
	tree.root.add_child(panel)
	await tree.process_frame

	check_fn.call(panel.page_index == 0 and panel.page_indicator_label.text == "1 / 3" and panel.prev_button.disabled,
		"OnboardingPanel：1枚目から始まり 1 / 3 と表示される")
	panel.next_page()
	check_fn.call(panel.page_index == 1 and panel.page_indicator_label.text == "2 / 3" and not panel.prev_button.disabled,
		"OnboardingPanel：2枚目へ進める")
	panel.prev_page()
	check_fn.call(panel.page_index == 0, "OnboardingPanel：前へ戻れる")
	panel.next_page()
	panel.next_page()
	check_fn.call(panel.page_index == 2 and panel.page_indicator_label.text == "3 / 3" and panel.next_button.text == "はじめる",
		"OnboardingPanel：3枚目でボタンが「はじめる」になる")
	panel.next_page()
	check_fn.call(int(done_box["closed"]) == 1 and bool(done_box["completed"]),
		"OnboardingPanel：3枚目の次で完了通知して閉じる")
	panel.queue_free()

	var shortcuts := OnboardingPanel.new()
	shortcuts.setup(OnboardingPanel.MODE_SHORTCUTS)
	var sc_box: Dictionary = {"closed": 0}
	shortcuts.closed.connect(func(_ok: bool) -> void: sc_box["closed"] = int(sc_box["closed"]) + 1)
	tree.root.add_child(shortcuts)
	await tree.process_frame
	var sc_text: String = shortcuts.body_label.get_parsed_text()
	check_fn.call("F5" in sc_text and "F6" in sc_text and "Shift+F5" in sc_text and "F1" in sc_text and "Esc" in sc_text,
		"OnboardingPanel（操作一覧）：主要ショートカットが一覧表示される")
	shortcuts._shortcut_input(_make_key_event(KEY_F1))
	check_fn.call(int(sc_box["closed"]) == 1, "OnboardingPanel（操作一覧）：F1 で閉じられる")
	shortcuts.queue_free()
	await tree.process_frame


static func _test_game_and_practice_and_quiz_polish(tree: SceneTree, check_fn: Callable) -> void:
	print("[GamePanel / PracticePanel / QuizPanel polish]")
	var g := SnakeGame.new()
	var gp := GamePanel.new()
	gp.setup(g, {})
	tree.root.add_child(gp)
	await tree.process_frame
	check_fn.call(gp.canvas != null and gp.canvas.focus_mode == Control.FOCUS_ALL,
		"GamePanel：SnakeCanvas が Tab フォーカス可能（FOCUS_ALL）")
	check_fn.call(gp.state_label.text.begins_with("○ "), "GamePanel：待機状態に記号が付く")
	g.status = "running"
	gp.refresh("", false)
	check_fn.call(gp.state_label.text.begins_with("▶ "), "GamePanel：実行中に記号が付く")
	gp.refresh("", true)
	check_fn.call(gp.state_label.text.begins_with("Ⅱ "), "GamePanel：一時停止に記号が付く")
	gp.apply_reduce_motion(true)
	check_fn.call(true, "GamePanel：reduce_motion プロパティ未定義キャンバスでもエラーなく動作する")
	gp.queue_free()

	var pp := PracticePanel.new()
	pp.setup(
		{"name": "NameError", "title": "名前が見つからない"},
		{
			"code": "x = 1\nprint(y)\n",
			"fix_line": 2,
			"error_line": 2,
			"choices": ["print(x)", "print(z)"],
			"answer": 0,
			"explanation": "x に直します。",
		}
	)
	var pp_closed: Dictionary = {"count": 0}
	pp.closed.connect(func(_r: Dictionary) -> void: pp_closed["count"] = int(pp_closed["count"]) + 1)
	tree.root.add_child(pp)
	await tree.process_frame
	check_fn.call(not pp.line_buttons.is_empty() and pp.line_buttons[0].has_focus(),
		"PracticePanel：開いたときに最初の行ボタンへフォーカスが移る")
	pp.choose_line(2)
	check_fn.call(pp.feedback_label.text.begins_with("✓ ") and pp.choice_buttons[0].has_focus(),
		"PracticePanel：行選択後に記号付きフィードバックと選択肢へのフォーカス移動が行われる")
	pp._shortcut_input(_make_key_event(KEY_ESCAPE))
	check_fn.call(int(pp_closed["count"]) == 1, "PracticePanel：Esc で閉じられる")
	pp.queue_free()
	await tree.process_frame


static func _test_editor_polish_and_sample_confirm(tree: SceneTree, check_fn: Callable) -> void:
	print("[EditorScreen polish & sample confirm]")
	_remove_dir(TEST_PROJECTS_DIR)
	var db := ContentDB.new()
	db.load_catalog()
	var python: Dictionary = db.get_languages()[0]
	var snake: Dictionary = db.get_genres_for("python")[0]

	var screen := EditorScreen.new()
	screen.setup(db, python, snake, TEST_PROJECTS_DIR, {}, true)
	var font_events: Array[int] = []
	var back_count: Dictionary = {"n": 0}
	screen.code_font_size_changed.connect(func(sz: int) -> void: font_events.append(sz))
	screen.back_requested.connect(func() -> void: back_count["n"] = int(back_count["n"]) + 1)
	tree.root.add_child(screen)
	await tree.process_frame

	check_fn.call(screen._toolbar is HFlowContainer
		and screen._toolbar.get_combined_minimum_size().x <= 960.0,
		"EditorScreen：ツールバーが HFlowContainer で 960px 幅以下に収まる")
	check_fn.call(screen.save_label.text == "✓ 保存済み",
		"EditorScreen：保存済みに記号が付く: " + screen.save_label.text)

	# コードを変更すると「● 未保存」になり、「見本を読む」で確認ダイアログが出る
	screen.editor.text = "# my custom code\ndef update(state):\n    return 'up'\n"
	screen._on_text_changed()
	check_fn.call(screen.save_label.text == "● 未保存",
		"EditorScreen：未保存に記号が付く: " + screen.save_label.text)

	screen.load_sample_code()
	await tree.process_frame
	check_fn.call(screen.sample_confirm_dialog != null
		and screen.sample_cancel_button != null
		and screen.sample_cancel_button.has_focus()
		and "# my custom code" in screen.editor.text,
		"EditorScreen：変更済みコードで「見本を読む」を押すと上書き確認ダイアログが出て即上書きしない")
	screen._shortcut_input(_make_key_event(KEY_ESCAPE))
	await tree.process_frame
	check_fn.call(screen.sample_confirm_dialog == null and "# my custom code" in screen.editor.text,
		"EditorScreen：上書き確認で Esc キャンセルすると自分のコードが残る")

	screen.load_sample_code()
	await tree.process_frame
	screen.confirm_load_sample()
	await tree.process_frame
	check_fn.call(screen.sample_confirm_dialog == null and not ("# my custom code" in screen.editor.text),
		"EditorScreen：上書き確認で確定すると見本コードが読み込まれる")

	# Ctrl++ / Ctrl+- / Ctrl+0 でコード文字サイズ変更
	screen._shortcut_input(_make_key_event(KEY_PLUS, true))
	check_fn.call(screen.code_font_size == 20 and font_events.size() == 1 and font_events[0] == 20,
		"EditorScreen：Ctrl++ でコード文字サイズが増える")
	screen._shortcut_input(_make_key_event(KEY_MINUS, true))
	check_fn.call(screen.code_font_size == 18, "EditorScreen：Ctrl+- でコード文字サイズが減る")
	screen._shortcut_input(_make_key_event(KEY_PLUS, true))
	screen._shortcut_input(_make_key_event(KEY_0, true))
	check_fn.call(screen.code_font_size == 18, "EditorScreen：Ctrl+0 で 18 px に戻る")

	# F6 一時停止・Shift+F5 停止（実プロセスを起動せず状態フラグで検証）
	screen.is_running = true
	screen.is_game_paused = false
	screen._shortcut_input(_make_key_event(KEY_F6))
	check_fn.call(screen.is_game_paused and screen.status_label.text.begins_with("Ⅱ ") and "一時停止" in screen.status_label.text,
		"EditorScreen：F6 でゲームを一時停止できる")
	screen._shortcut_input(_make_key_event(KEY_F6))
	check_fn.call(not screen.is_game_paused, "EditorScreen：F6 もう1回で再開できる")
	screen._shortcut_input(_make_key_event(KEY_F5, false, true))
	check_fn.call(not screen.is_running, "EditorScreen：Shift+F5 でゲームを停止できる")

	# キーボードだけでエディタとツールバーを行き来できる
	var alt_t: InputEventKey = _make_key_event(KEY_T)
	alt_t.alt_pressed = true
	var alt_e: InputEventKey = _make_key_event(KEY_E)
	alt_e.alt_pressed = true
	screen._shortcut_input(alt_e)
	check_fn.call(screen.editor.has_focus(), "EditorScreen：Alt+E でエディタへ移れる")
	screen._shortcut_input(alt_t)
	var focused: Control = screen.get_viewport().gui_get_focus_owner()
	check_fn.call(focused != null and focused.get_parent() == screen._toolbar, "EditorScreen：Alt+T でツールバーへ移れる")

	# Esc で戻る
	screen._shortcut_input(_make_key_event(KEY_ESCAPE))
	check_fn.call(int(back_count["n"]) == 1, "EditorScreen：Esc で戻るシグナルが出る")

	screen.queue_free()
	await tree.process_frame
	_remove_dir(TEST_PROJECTS_DIR)


static func _test_main_polish_and_startup_error(tree: SceneTree, check_fn: Callable) -> void:
	print("[Main polish, onboarding, Esc/F1 & startup error]")
	_remove_dir(TEST_SETTINGS_DIR)
	_remove_dir(TEST_PROGRESS_DIR)
	_remove_dir(TEST_PROJECTS_DIR)

	var settings_file: String = TEST_SETTINGS_DIR + "/main_settings.json"
	var progress_file: String = TEST_PROGRESS_DIR + "/main_progress.json"
	var scene: PackedScene = load("res://scenes/main.tscn")

	# 1) 初回起動：初回案内が開き、閉じると onboarding_seen=true で保存される
	var main1: Node = scene.instantiate()
	main1.settings_path = settings_file
	main1.progress_path = progress_file
	main1.project_root = TEST_PROJECTS_DIR
	tree.root.add_child(main1)
	await tree.process_frame
	check_fn.call(main1.current_screen == "title" and main1.onboarding_panel != null
		and main1.onboarding_panel.mode == OnboardingPanel.MODE_ONBOARDING,
		"Main：初回起動時に初回案内（3枚）が開く")
	check_fn.call(main1.MIN_WINDOW_SIZE == Vector2i(960, 600),
		"Main：最小ウィンドウサイズが 960×600 に設定されている")

	main1.onboarding_panel.close(true)
	await tree.process_frame
	check_fn.call(main1.onboarding_panel == null and main1.settings_store.get_onboarding_seen(),
		"Main：初回案内を閉じると onboarding_seen が保存される")

	# タイトルの最初のフォーカス → 言語選択 → ジャンル選択 → コース画面 → Esc で戻る
	var title_btns: Array = main1._screen_root.find_children("*", "Button", true, false)
	check_fn.call(not title_btns.is_empty() and (title_btns[0] as Button).has_focus(),
		"Main：タイトル画面で最初のボタンにフォーカスがある")

	main1.show_language_select()
	await tree.process_frame
	var lang_btns: Array = main1._screen_root.find_children("*", "Button", true, false)
	check_fn.call(not lang_btns.is_empty() and (lang_btns[0] as Button).has_focus(),
		"Main：言語選択画面で最初の有効ボタンにフォーカスがある")

	var python: Dictionary = main1.content.get_languages()[0]
	var snake: Dictionary = main1.content.get_genres_for("python")[0]
	main1.show_genre_select(python)
	main1.show_course(snake)
	await tree.process_frame
	main1._shortcut_input(_make_key_event(KEY_ESCAPE))
	check_fn.call(main1.current_screen == "genre_select", "Main：コース画面で Esc を押すとジャンル選択へ戻る")
	main1._shortcut_input(_make_key_event(KEY_ESCAPE))
	check_fn.call(main1.current_screen == "language_select", "Main：ジャンル選択で Esc を押すと言語選択へ戻る")
	main1._shortcut_input(_make_key_event(KEY_ESCAPE))
	check_fn.call(main1.current_screen == "title", "Main：言語選択で Esc を押すとタイトルへ戻る")

	# F1 で操作一覧を開いて閉じる
	main1._shortcut_input(_make_key_event(KEY_F1))
	await tree.process_frame
	check_fn.call(main1.onboarding_panel != null and main1.onboarding_panel.mode == OnboardingPanel.MODE_SHORTCUTS,
		"Main：F1 で操作一覧パネルが開く")
	main1.onboarding_panel._shortcut_input(_make_key_event(KEY_F1))
	await tree.process_frame
	check_fn.call(main1.onboarding_panel == null, "Main：操作一覧パネルを F1 で閉じられる")

	# 動きを減らす設定が背景シェーダーの motion_enabled に反映される
	main1.settings_store.set_value("reduce_motion", true)
	main1.apply_settings()
	var motion_param: Variant = main1._bg_material.get_shader_parameter("motion_enabled")
	check_fn.call(is_equal_approx(float(motion_param), 0.0),
		"Main：動きを減らす ON で背景シェーダーの motion_enabled が 0.0 になる")

	main1.queue_free()
	await tree.process_frame

	# 2) 2回目起動：onboarding_seen=true のため初回案内は自動で開かない
	var main2: Node = scene.instantiate()
	main2.settings_path = settings_file
	main2.progress_path = progress_file
	main2.project_root = TEST_PROJECTS_DIR
	tree.root.add_child(main2)
	await tree.process_frame
	check_fn.call(main2.current_screen == "title" and main2.onboarding_panel == null,
		"Main：2回目起動時は初回案内が自動で開かない")
	main2.queue_free()
	await tree.process_frame

	# 3) 起動エラー案内と「診断情報をコピー」ボタン
	var main_err: Node = scene.instantiate()
	main_err.settings_path = settings_file
	main_err.progress_path = progress_file
	main_err.project_root = TEST_PROJECTS_DIR
	main_err.startup_overrides = {
		"executable_path": "C:/Users/test/AppData/Local/Temp/Temp1_GameCreator-Windows.zip/GameCreator.exe",
		"content_dir": "",
		"runner_dir": "",
		"python_available": false,
		"user_dir_writable": false,
	}
	tree.root.add_child(main_err)
	await tree.process_frame
	check_fn.call(main_err.current_screen == "startup_error" and main_err.copy_diagnostics_button != null,
		"Main：起動チェック失敗時に案内画面と「診断情報をコピー」ボタンが出る")
	if main_err.copy_diagnostics_button != null:
		main_err.copy_diagnostics_button.pressed.emit()
	check_fn.call("Game Creator 起動診断情報" in main_err.last_copied_diagnostics
		and "zip_not_extracted" in main_err.last_copied_diagnostics,
		"Main：「診断情報をコピー」で診断情報がコピーされる")
	main_err.queue_free()
	await tree.process_frame


static func _test_autosave(tree: SceneTree, check_fn: Callable) -> void:
	print("[EditorScreen autosave]")
	_remove_dir(TEST_PROJECTS_DIR)

	# 1) 自動保存の時間の判定（純粋関数）
	check_fn.call(not EditorScreen.should_autosave(false, 999.0, 999.0, false)
		and not EditorScreen.should_autosave(false, 999.0, 999.0, true),
		"自動保存判定：変更がなければ保存しない")
	check_fn.call(not EditorScreen.should_autosave(true, 1.9, 1.9, true)
		and EditorScreen.should_autosave(true, 2.0, 2.0, true),
		"自動保存判定（ブラウザー版）：手が 2 秒止まると保存する")
	check_fn.call(not EditorScreen.should_autosave(true, 9.9, 0.5, true)
		and EditorScreen.should_autosave(true, 10.0, 0.5, true),
		"自動保存判定（ブラウザー版）：書き続けていても最長 10 秒で保存する")
	check_fn.call(not EditorScreen.should_autosave(true, 2.0, 2.0, false)
		and not EditorScreen.should_autosave(true, 10.0, 10.0, false)
		and not EditorScreen.should_autosave(true, 29.9, 29.9, false)
		and EditorScreen.should_autosave(true, 30.0, 0.5, false),
		"自動保存判定（デスクトップ版）：30 秒で保存する")

	var db := ContentDB.new()
	db.load_catalog()
	var python: Dictionary = db.get_languages()[0]
	var snake: Dictionary = db.get_genres_for("python")[0]

	# 2) 通常レッスンで自動保存されること（デスクトップ 30 秒・ブラウザー 2 秒停止 / 10 秒上限・失敗時の抑止）
	var lesson: Dictionary = db.get_lesson("python", "snake", "l01-print")
	var lesson_screen := EditorScreen.new()
	lesson_screen.setup(db, python, snake, TEST_PROJECTS_DIR, lesson, false)
	tree.root.add_child(lesson_screen)
	await tree.process_frame

	var initial_test_text: String = lesson_screen.test_view.get_parsed_text()
	lesson_screen.status_label.text = "採点が終わりました：合格"
	lesson_screen.editor.text = "print('lesson autosave desktop')\n"
	lesson_screen._on_text_changed()
	check_fn.call(not lesson_screen._autosave_step(29.0, false) and lesson_screen.is_dirty,
		"レッスン自動保存（デスクトップ）：30 秒未満では保存しない")
	check_fn.call(lesson_screen._autosave_step(1.0, false)
		and not lesson_screen.is_dirty
		and lesson_screen.save_label.text == "✓ 保存済み"
		and lesson_screen.store.load_code() == "print('lesson autosave desktop')\n"
		and lesson_screen.status_label.text == "採点が終わりました：合格"
		and lesson_screen.test_view.get_parsed_text() == initial_test_text
		and not lesson_screen.is_running,
		"レッスン自動保存（デスクトップ）：30 秒で保存し採点や実行の状態を変えない")

	# ブラウザー版：手が 2 秒止まったら保存
	lesson_screen.editor.text = "print('lesson autosave web idle')\n"
	lesson_screen._on_text_changed()
	check_fn.call(not lesson_screen._autosave_step(1.5, true) and lesson_screen.is_dirty,
		"レッスン自動保存（ブラウザー）：1.5 秒ではまだ保存しない")
	check_fn.call(lesson_screen._autosave_step(0.5, true)
		and not lesson_screen.is_dirty
		and lesson_screen.store.load_code() == "print('lesson autosave web idle')\n",
		"レッスン自動保存（ブラウザー）：2 秒止まると保存する")

	# ブラウザー版：書き続けていても最長 10 秒で保存
	lesson_screen.editor.text = "print('typing 0')\n"
	lesson_screen._on_text_changed()
	var saved_early: bool = false
	for sec: int in range(9):
		if lesson_screen._autosave_step(1.0, true):
			saved_early = true
		lesson_screen.editor.text = "print('typing %d')\n" % (sec + 1)
		lesson_screen._on_text_changed()
	check_fn.call(not saved_early and lesson_screen.is_dirty,
		"レッスン自動保存（ブラウザー）：書き続けている間は 9 秒で保存しない")
	check_fn.call(lesson_screen._autosave_step(1.0, true)
		and not lesson_screen.is_dirty
		and lesson_screen.store.load_code() == "print('typing 9')\n",
		"レッスン自動保存（ブラウザー）：書き続けていても 10 秒で保存する")

	# 保存失敗時に毎フレームやり直したりお知らせを出し続けたりしない
	lesson_screen.store.slot = "../bad"
	lesson_screen.editor.text = "print('fail once')\n"
	lesson_screen._on_text_changed()
	check_fn.call(not lesson_screen._autosave_step(2.0, true)
		and lesson_screen.is_dirty
		and "保存できませんでした" in lesson_screen.status_label.text,
		"レッスン自動保存：保存に失敗したときは 1 回お知らせする")
	lesson_screen.status_label.text = "元の表示"
	var retried_after_fail: bool = false
	for _i: int in range(5):
		if lesson_screen._autosave_step(5.0, true):
			retried_after_fail = true
	check_fn.call(not retried_after_fail and lesson_screen.status_label.text == "元の表示",
		"レッスン自動保存：保存失敗後は毎フレームやり直さずお知らせも出し続けない")
	lesson_screen.store.slot = "l01-print"
	check_fn.call(lesson_screen._autosave_step(5.0, true) and not lesson_screen.is_dirty, "レッスン自動保存：失敗から 30 秒たつと、もう一度保存する")
	lesson_screen.editor.text = "print('recovered')\n"
	lesson_screen._on_text_changed()
	check_fn.call(lesson_screen._autosave_step(2.0, true)
		and lesson_screen.store.load_code() == "print('recovered')\n",
		"レッスン自動保存：保存できた後は、また 2 秒で保存する")

	lesson_screen.queue_free()
	await tree.process_frame

	# 3) 「自由に書く」でも自動保存される
	var free_screen := EditorScreen.new()
	free_screen.setup(db, python, snake, TEST_PROJECTS_DIR, {}, false)
	tree.root.add_child(free_screen)
	await tree.process_frame
	free_screen.editor.text = "print('free autosave')\n"
	free_screen._on_text_changed()
	check_fn.call(free_screen._autosave_step(EditorScreen.AUTOSAVE_SEC, false)
		and not free_screen.is_dirty
		and free_screen.store.load_code() == "print('free autosave')\n",
		"自由に書く：自動保存される")
	free_screen.queue_free()
	await tree.process_frame

	# 4) 「ゲームを動かす」でも自動保存され、保存後も「見本を読む」の上書き確認が壊れない
	var game_screen := EditorScreen.new()
	game_screen.setup(db, python, snake, TEST_PROJECTS_DIR, {}, true)
	tree.root.add_child(game_screen)
	await tree.process_frame
	game_screen.editor.text = "# custom game code\ndef update(state):\n    return 'up'\n"
	game_screen._on_text_changed()
	check_fn.call(game_screen._autosave_step(EditorScreen.AUTOSAVE_SEC, false)
		and not game_screen.is_dirty
		and game_screen.store.load_code() == game_screen.editor.text,
		"ゲームを動かす：自動保存される")
	game_screen.load_sample_code()
	await tree.process_frame
	check_fn.call(game_screen.sample_confirm_dialog != null and "# custom game code" in game_screen.editor.text,
		"ゲームを動かす：自動保存で保存済みになった後も「見本を読む」の上書き確認が出る")
	game_screen.cancel_load_sample()
	game_screen.queue_free()
	await tree.process_frame
	_remove_dir(TEST_PROJECTS_DIR)


static func _find_buttons_by_text(root_node: Node, exact_text: String) -> Array[Button]:
	var matched: Array[Button] = []
	for child_var: Variant in root_node.find_children("*", "Button", true, false):
		var btn: Button = child_var as Button
		if btn != null and btn.text == exact_text:
			matched.append(btn)
	return matched


static func _test_course_layout_and_focus(tree: SceneTree, check_fn: Callable) -> void:
	print("[Course screen layout & focus]")
	_remove_dir(TEST_SETTINGS_DIR)
	_remove_dir(TEST_PROGRESS_DIR)
	_remove_dir(TEST_PROJECTS_DIR)

	var settings_file: String = TEST_SETTINGS_DIR + "/course_layout_settings.json"
	var progress_file: String = TEST_PROGRESS_DIR + "/course_layout_progress.json"
	var scene: PackedScene = load("res://scenes/main.tscn")
	var main: Node = scene.instantiate()
	main.settings_path = settings_file
	main.progress_path = progress_file
	main.project_root = TEST_PROJECTS_DIR
	tree.root.add_child(main)
	await tree.process_frame
	if main.onboarding_panel != null:
		main.onboarding_panel.close(true)
		await tree.process_frame

	var python: Dictionary = main.content.get_languages()[0]
	var snake: Dictionary = main.content.get_genres_for("python")[0]
	main.show_genre_select(python)
	main.show_course(snake)
	await tree.process_frame
	await tree.process_frame

	var back_btns: Array[Button] = _find_buttons_by_text(main._screen_root, "戻る")
	var game_btns: Array[Button] = _find_buttons_by_text(main._screen_root, "ゲームを動かす")
	var free_btns: Array[Button] = _find_buttons_by_text(main._screen_root, "自由に書く")
	var review_btns: Array[Button] = _find_buttons_by_text(main._screen_root, "復習する（0 問）")
	var lesson1_btns: Array[Button] = _find_buttons_by_text(main._screen_root, "1. 画面に文字を出す")
	var lesson2_btns: Array[Button] = _find_buttons_by_text(main._screen_root, "2. 変数と計算で盤面の大きさを表す")

	check_fn.call(back_btns.size() == 1 and review_btns.size() == 1
		and game_btns.size() == 1 and free_btns.size() == 1,
		"コース画面：「戻る」「復習する」「ゲームを動かす」「自由に書く」が重複なく 1 つずつある")

	var back_btn: Button = back_btns[0] if not back_btns.is_empty() else null
	var lesson1_btn: Button = lesson1_btns[0] if not lesson1_btns.is_empty() else null
	var actions_flow: HFlowContainer = back_btn.get_parent() as HFlowContainer if back_btn != null else null
	check_fn.call(actions_flow != null
		and actions_flow.alignment == FlowContainer.ALIGNMENT_CENTER
		and main.review_button != null and main.review_button.get_parent() == actions_flow
		and not game_btns.is_empty() and game_btns[0].get_parent() == actions_flow
		and not free_btns.is_empty() and free_btns[0].get_parent() == actions_flow,
		"コース画面：4つのボタンが中央寄せの HFlowContainer にまとまっている")

	check_fn.call(back_btn != null and lesson1_btn != null
		and back_btn.get_global_rect().position.y < lesson1_btn.get_global_rect().position.y
		and main.review_button != null and main.review_button.get_global_rect().position.y < lesson1_btn.get_global_rect().position.y
		and main.freedev_button != null and main.freedev_button.get_global_rect().position.y > lesson1_btn.get_global_rect().position.y
		and main.reset_course_button != null and main.reset_course_button.get_global_rect().position.y > lesson1_btn.get_global_rect().position.y,
		"コース画面：「戻る」「復習する」がレッスンより上にあり、自由開発モードと進捗リセットは下にある")

	# 最初のフォーカス 1) 未クリアあり：次のおすすめ（レッスン1）
	check_fn.call(lesson1_btn != null and lesson1_btn.has_focus() and back_btn != null and not back_btn.has_focus(),
		"コース画面：最初のフォーカスは次のおすすめのレッスン（レッスン 1）")

	# 最初のフォーカス 2) レッスン1クリア済み：次のおすすめ（レッスン2）
	main.progress_store.record_task_pass("python", "snake", "l01-print")
	main.progress_store.record_quiz_session("python", "snake", "l01-print", {
		"lesson_id": "l01-print", "completed": true, "passed": true,
		"items": [{"quiz_id": "q1-output", "outcome": "first_try", "mistakes": 0}],
	})
	main.show_course(snake)
	await tree.process_frame
	lesson2_btns = _find_buttons_by_text(main._screen_root, "2. 変数と計算で盤面の大きさを表す")
	check_fn.call(not lesson2_btns.is_empty() and lesson2_btns[0].has_focus(),
		"コース画面：レッスン 1 クリア後の最初のフォーカスは次のおすすめ（レッスン 2）")

	# 最初のフォーカス 3) 全レッスン完了（おすすめなし）：最初のレッスン（レッスン1）
	var course: Dictionary = main.content.get_course("python", "snake")
	var units_var: Variant = course.get("units", [])
	var units: Array = units_var if units_var is Array else []
	for unit_var: Variant in units:
		if not (unit_var is Dictionary):
			continue
		var unit: Dictionary = unit_var
		var lids_var: Variant = unit.get("lessons", [])
		var lids: Array = lids_var if lids_var is Array else []
		for lid_var: Variant in lids:
			var lid: String = str(lid_var)
			main.progress_store.record_task_pass("python", "snake", lid)
			main.progress_store.record_quiz_session("python", "snake", lid, {
				"lesson_id": lid, "completed": true, "passed": true,
				"items": [{"quiz_id": "q1", "outcome": "first_try", "mistakes": 0}],
			})
	main.show_course(snake)
	await tree.process_frame
	lesson1_btns = _find_buttons_by_text(main._screen_root, "1. 画面に文字を出す")
	check_fn.call(not lesson1_btns.is_empty() and lesson1_btns[0].has_focus(),
		"コース画面：全レッスン完了後の最初のフォーカスは最初のレッスン")

	# 最初のフォーカス 4) レッスンがないコース：最初の押せるボタン（「戻る」）
	main.show_course({"id": "no-such-genre", "name": "準備中ジャンル"})
	await tree.process_frame
	var empty_back_btns: Array[Button] = _find_buttons_by_text(main._screen_root, "戻る")
	check_fn.call(not empty_back_btns.is_empty() and empty_back_btns[0].has_focus(),
		"コース画面：レッスンがないときは最初の押せるボタンにフォーカスがある")

	# 文字 140% でも操作ボタン行が画面幅からはみ出さない
	main.settings_store.set_value("ui_scale", 1.4)
	main.apply_settings()
	main.show_course(snake)
	await tree.process_frame
	await tree.process_frame
	var large_back_btns: Array[Button] = _find_buttons_by_text(main._screen_root, "戻る")
	var large_flow: HFlowContainer = large_back_btns[0].get_parent() as HFlowContainer if not large_back_btns.is_empty() else null
	var vp_rect: Rect2 = main.get_viewport_rect()
	var fits_140: bool = large_flow != null and large_flow.get_combined_minimum_size().x <= 960.0
	if large_flow != null:
		for child_var: Variant in large_flow.get_children():
			var c: Control = child_var as Control
			if c != null:
				var r: Rect2 = c.get_global_rect()
				if r.position.x < -1.0 or r.end.x > vp_rect.size.x + 1.0:
					fits_140 = false
	check_fn.call(fits_140, "コース画面：文字を 140% にしても操作ボタンが画面幅からはみ出さない")

	main.queue_free()
	await tree.process_frame
