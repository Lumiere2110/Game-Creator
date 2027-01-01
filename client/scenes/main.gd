extends Control
## 起動画面。タイトル → 言語選択 → ジャンル選択 → コース（レッスン一覧）→ 学習画面（コードエディタ）の流れを持つ。

const GRID_SHADER := preload("res://theme/grid_bg.gdshader")
const MIN_WINDOW_SIZE := Vector2i(960, 600)

var content := ContentDB.new()
var current_screen: String = ""
var selected_language: Dictionary = {}
var selected_genre: Dictionary = {}
## プレイヤーのコードの保存先（テストでは別の場所にする）。
var project_root: String = ProjectStore.DEFAULT_ROOT
## 学習進捗の保存先（テストでは別の場所にする）。
var progress_path: String = ProgressStore.DEFAULT_PATH
var progress_clock: Callable = Callable()
## 自由開発モードの作品の保存先（テストでは別の場所にする）。
var freedev_root: String = FreeDevStore.DEFAULT_ROOT
var freedev_button: Button = null
var freedev_hub: FreeDevHub = null
var freedev_unlock_label: Label = null
var progress_store: ProgressStore = null
## アプリ設定の保存先（テストでは別の場所にする）。
var settings_path: String = SettingsStore.DEFAULT_PATH
var settings_clock: Callable = Callable()
var settings_store: SettingsStore = null
## 起動チェックの差し替え（テスト用）。通常は空。
var startup_overrides: Dictionary = {}
var last_startup_report: Dictionary = {}
var last_copied_diagnostics: String = ""

var review_panel: ReviewPanel = null
var reset_dialog: Control = null
var reset_confirm_button: Button = null
var reset_cancel_button: Button = null
var settings_panel: SettingsPanel = null
var about_panel: AboutPanel = null
var onboarding_panel: OnboardingPanel = null
var copy_diagnostics_button: Button = null
var course_notice_label: Label = null
var course_summary_label: Label = null
var course_lesson_badges: Dictionary = {}
var review_button: Button = null
var reset_course_button: Button = null

var _screen_root: Control
var _bg_material: ShaderMaterial = null
var _ui_scale: float = 1.0
var _save_error_notice: String = ""
var _bg_locked: bool = false
var _course_initial_focus_button: Button = null
var _saved_focus_controls: Array[Control] = []
var _saved_focus_modes: Array[Control.FocusMode] = []
var _saved_buttons: Array[BaseButton] = []
var _saved_button_disabled: Array[bool] = []


func _ready() -> void:
	var win: Window = get_window()
	if win != null:
		win.min_size = MIN_WINDOW_SIZE
	if settings_store == null:
		settings_store = SettingsStore.new(settings_path, settings_clock)
	settings_store.load_data()
	_ui_scale = settings_store.get_ui_scale()
	theme = SFTheme.build(_ui_scale)
	_build_background()
	_screen_root = Control.new()
	_screen_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(_screen_root)
	apply_settings()

	if progress_store == null:
		progress_store = ProgressStore.new(progress_path, progress_clock)
	_load_progress_store()

	if OS.has_feature("web"):  # Python はページ側（gc_runner.js）が用意する
		startup_overrides.merge({"runner_dir": "web", "assume_runner_exists": true, "python_available": true})
	last_startup_report = StartupCheck.run(startup_overrides)
	if not bool(last_startup_report.get("ok", false)):
		if bool(last_startup_report.get("can_continue", false)):
			content.load_catalog()
		show_startup_error(last_startup_report)
		return

	if not content.load_catalog():
		show_message("教材データを読み込めませんでした", content.last_error)
		return
	show_title()
	if not settings_store.get_onboarding_seen():
		open_onboarding(OnboardingPanel.MODE_ONBOARDING)


## テストや差し替え用に SettingsStore を指定パス・時刻関数で再初期化する。
func configure_settings_store(p_path: String, p_clock: Callable = Callable()) -> void:
	settings_path = p_path
	settings_clock = p_clock
	settings_store = SettingsStore.new(settings_path, settings_clock)
	settings_store.load_data()
	apply_settings()


## SettingsStore の内容をテーマ・背景シェーダー・全画面・表示中のエディタへ反映する。
func apply_settings() -> void:
	if settings_store == null:
		return
	_ui_scale = settings_store.get_ui_scale()
	var code_size: int = settings_store.get_code_font_size()
	var reduce_motion: bool = settings_store.get_reduce_motion()
	var want_fullscreen: bool = settings_store.get_fullscreen()
	FreeDevOverlay.ui_scale = _ui_scale
	theme = SFTheme.build(_ui_scale)
	if _bg_material != null:
		_bg_material.set_shader_parameter("motion_enabled", 0.0 if reduce_motion else 1.0)
	if DisplayServer.get_name() != "headless":
		# 全画面かどうかが変わるときだけ切り替える（最大化した窓を、ほかの設定の変更で小さくしない）
		var is_fullscreen: bool = DisplayServer.window_get_mode() in [
			DisplayServer.WINDOW_MODE_FULLSCREEN, DisplayServer.WINDOW_MODE_EXCLUSIVE_FULLSCREEN]
		if want_fullscreen != is_fullscreen:
			DisplayServer.window_set_mode(
				DisplayServer.WINDOW_MODE_FULLSCREEN if want_fullscreen else DisplayServer.WINDOW_MODE_WINDOWED)
	if settings_panel != null and is_instance_valid(settings_panel):
		settings_panel.apply_ui_scale(_ui_scale)
	if _screen_root != null and _screen_root.get_child_count() > 0:
		var active_editor: EditorScreen = _screen_root.get_child(0) as EditorScreen
		if active_editor != null:
			active_editor.apply_settings(_ui_scale, code_size, reduce_motion)


## テストや差し替え用に ProgressStore を指定パス・時刻関数で再初期化する。
func configure_progress_store(p_path: String, p_clock: Callable = Callable()) -> void:
	progress_path = p_path
	progress_clock = p_clock
	progress_store = ProgressStore.new(progress_path, progress_clock)
	_load_progress_store()
	if current_screen == "course" and not selected_genre.is_empty():
		show_course(selected_genre)


func show_title() -> void:
	var column: VBoxContainer = _begin_screen("title")
	column.add_child(_label("GAME CREATOR", 64, SFTheme.ACCENT))
	column.add_child(_label("コードを書いて、自分の世界を動かせ。", 20, SFTheme.MUTED))
	column.add_child(_spacer(32))
	var start_btn: Button = _button("はじめる", show_language_select)
	column.add_child(start_btn)
	column.add_child(_button("設定", open_settings))
	column.add_child(_button("操作一覧（F1）", func() -> void: open_onboarding(OnboardingPanel.MODE_SHORTCUTS)))
	column.add_child(_button("このアプリについて", func() -> void: open_about()))
	if not OS.has_feature("web"):  # ブラウザーでは、タブを閉じて終わる
		column.add_child(_button("終了", func() -> void: get_tree().quit()))
	_focus_control(start_btn)


func show_language_select() -> void:
	var column: VBoxContainer = _begin_screen("language_select")
	column.add_child(_label("言語を選ぶ", 32, SFTheme.ACCENT))
	column.add_child(_spacer(16))
	for language_var: Variant in content.get_languages():
		if not (language_var is Dictionary):
			continue
		var language: Dictionary = language_var
		var button: Button = _entry_button(language)
		button.pressed.connect(func() -> void: show_genre_select(language))
		column.add_child(button)
	column.add_child(_spacer(16))
	column.add_child(_button("戻る", show_title))
	_focus_first_enabled_button(column)


func show_genre_select(language: Dictionary) -> void:
	selected_language = language
	var column: VBoxContainer = _begin_screen("genre_select")
	column.add_child(_label("%s で作るものを選ぶ" % str(language.get("name", "")), 32, SFTheme.ACCENT))
	column.add_child(_spacer(16))
	for genre_var: Variant in content.get_genres_for(str(language.get("id", ""))):
		if not (genre_var is Dictionary):
			continue
		var genre: Dictionary = genre_var
		var button: Button = _entry_button(genre)
		button.pressed.connect(func() -> void: show_course(genre))
		column.add_child(button)
	column.add_child(_spacer(16))
	column.add_child(_button("戻る", show_language_select))
	_focus_first_enabled_button(column)


## レッスンの一覧。教材は content/curriculum/<言語>/<ジャンル>/course.json から読む。
func show_course(genre: Dictionary) -> void:
	selected_genre = genre
	var language_id: String = str(selected_language.get("id", ""))
	var genre_id: String = str(genre.get("id", ""))
	var course: Dictionary = content.get_course(language_id, genre_id)
	var column: VBoxContainer = _begin_screen("course", 620)
	course_notice_label = null
	course_summary_label = null
	course_lesson_badges = {}
	review_button = null
	reset_course_button = null
	freedev_button = null
	freedev_unlock_label = null
	_course_initial_focus_button = null

	column.add_child(_label(str(course.get("title", genre.get("name", ""))), 30, SFTheme.ACCENT))

	var notice_text: String = _combined_progress_notice()
	if notice_text != "":
		var notice_box := PanelContainer.new()
		notice_box.add_theme_stylebox_override("panel", SFTheme.box(Color(SFTheme.PANEL, 0.94), SFTheme.WARN))
		course_notice_label = _label(notice_text, 15, SFTheme.WARN)
		course_notice_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
		notice_box.add_child(course_notice_label)
		column.add_child(notice_box)

	var summary: Dictionary = {}
	var due_count: int = 0
	if progress_store != null:
		due_count = progress_store.get_due_review_count(language_id, genre_id, content)
		if not course.is_empty():
			summary = progress_store.get_course_summary(language_id, genre_id, course)

	if course.is_empty():
		column.add_child(_label("このジャンルのレッスンはまだありません。", 18, SFTheme.MUTED))
	else:
		column.add_child(_label(str(course.get("description", "")), 16, SFTheme.MUTED))
		if not summary.is_empty():
			var cleared_cnt: int = int(summary.get("cleared_lessons", 0))
			var total_cnt: int = int(summary.get("total_lessons", 0))
			var is_completed: bool = bool(summary.get("is_completed", false))
			var summary_text: String = "クリア：%d / %d レッスン　｜　復習待ち：%d 問" % [cleared_cnt, total_cnt, due_count]
			if is_completed:
				summary_text += "　★ コース完了！"
			course_summary_label = _label(summary_text, 17, SFTheme.SUCCESS if is_completed else SFTheme.TEXT)
			column.add_child(course_summary_label)

	var actions_row := HFlowContainer.new()
	actions_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	actions_row.alignment = FlowContainer.ALIGNMENT_CENTER
	actions_row.add_theme_constant_override("h_separation", 8)
	actions_row.add_theme_constant_override("v_separation", 8)
	actions_row.add_child(_button("戻る", func() -> void: show_genre_select(selected_language)))
	review_button = _button("復習する（%d 問）" % due_count, func() -> void: open_review())
	if due_count > 0:
		review_button.add_theme_stylebox_override("normal", SFTheme.box(Color(SFTheme.ACCENT, 0.14), SFTheme.ACCENT, 2))
	actions_row.add_child(review_button)
	if content.has_genre_config(genre_id):
		actions_row.add_child(_button("ゲームを動かす", show_game.bind(genre)))
	actions_row.add_child(_button("自由に書く", show_editor.bind(genre)))
	column.add_child(actions_row)

	var next_lesson_id: String = str(summary.get("next_lesson_id", ""))
	var next_lesson_button: Button = null
	var first_lesson_button: Button = null
	var number: int = 0
	var units_var: Variant = course.get("units", [])
	var units: Array = units_var if units_var is Array else []
	for unit_var: Variant in units:
		if not (unit_var is Dictionary):
			continue
		var unit: Dictionary = unit_var
		column.add_child(_spacer(8))
		column.add_child(_label(str(unit.get("title", "")), 20, SFTheme.TEXT))
		var lessons_var: Variant = unit.get("lessons", [])
		var lesson_ids: Array = lessons_var if lessons_var is Array else []
		for lesson_id_var: Variant in lesson_ids:
			var lesson_id: String = str(lesson_id_var)
			number += 1
			var lesson: Dictionary = content.get_lesson(language_id, genre_id, lesson_id)
			var row := HBoxContainer.new()
			row.add_theme_constant_override("separation", 10)
			var button: Button = _button("%d. %s" % [number, str(lesson.get("title", lesson_id))],
				show_lesson.bind(lesson_id))
			button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			button.disabled = lesson.is_empty()
			row.add_child(button)
			if not button.disabled:
				if first_lesson_button == null:
					first_lesson_button = button
				if lesson_id == next_lesson_id and next_lesson_button == null:
					next_lesson_button = button

			var lesson_status: Dictionary = (
				progress_store.get_lesson_status(language_id, genre_id, lesson_id)
				if progress_store != null
				else {}
			)
			var badge_info: Dictionary = _lesson_badge_info(lesson_status, lesson_id == next_lesson_id)
			var badge := Label.new()
			badge.text = str(badge_info.get("text", ""))
			badge.custom_minimum_size = Vector2(int(round(156.0 * _ui_scale)), 0)
			badge.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
			badge.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
			badge.add_theme_font_size_override("font_size", SFTheme.scaled_size(15, _ui_scale))
			var badge_color_var: Variant = badge_info.get("color", SFTheme.MUTED)
			var badge_color: Color = badge_color_var if badge_color_var is Color else SFTheme.MUTED
			badge.add_theme_color_override("font_color", badge_color)
			row.add_child(badge)
			course_lesson_badges[lesson_id] = badge
			column.add_child(row)

	if not course.is_empty():
		column.add_child(_spacer(16))
		if not content.get_challenges_for(genre_id, language_id).is_empty():
			_add_freedev_entry(column, summary)
		reset_course_button = _button("このコースの進捗をリセット", request_reset_course)
		column.add_child(reset_course_button)

	_course_initial_focus_button = next_lesson_button if next_lesson_button != null else first_lesson_button
	if _course_initial_focus_button != null:
		_focus_control(_course_initial_focus_button)
	else:
		_focus_first_enabled_button(column)


func show_lesson(lesson_id: String) -> void:
	var lesson: Dictionary = content.get_lesson(str(selected_language.get("id", "")), str(selected_genre.get("id", "")), lesson_id)
	if lesson.is_empty():
		show_message("レッスンを読み込めませんでした", content.last_error)
		return
	show_lesson_data(lesson)


## 読み込み済みのレッスン辞書を開く。lesson に "game_mode": true があればゲーム実践レッスンとして開く。
func show_lesson_data(lesson: Dictionary) -> void:
	if lesson.is_empty():
		show_message("レッスンを読み込めませんでした", content.last_error)
		return
	_open_editor(selected_genre, lesson, bool(lesson.get("game_mode", false)))


## 自由に書く（レッスンなし）。
func show_editor(genre: Dictionary) -> void:
	_open_editor(genre, {}, false)


## ゲームを動かす（ゲームモードのエディタ）。
func show_game(genre: Dictionary) -> void:
	_open_editor(genre, {}, true)


## 自由開発モードの入口。全レッスンをクリアするまでは押せず、条件を並べて表示する。
func _add_freedev_entry(column: VBoxContainer, summary: Dictionary) -> void:
	freedev_unlock_label = null
	freedev_button = _button("自由開発モード", show_freedev_hub)
	freedev_button.disabled = not bool(summary.get("is_completed", false))
	column.add_child(freedev_button)
	if freedev_button.disabled:
		column.add_child(_label("自由開発モードは、全レッスンをクリアすると使えます（現在 %d / %d）" % [
			int(summary.get("cleared_lessons", 0)), int(summary.get("total_lessons", 0))], 15, SFTheme.MUTED))
	else:
		_show_unlock_notice_once(column)
		freedev_button.add_theme_stylebox_override("normal", SFTheme.box(Color(SFTheme.ACCENT, 0.14), SFTheme.ACCENT, 2))


## 全レッスンをクリアして最初にコース画面を開いたときだけ、使えるようになったことを知らせる。
func _show_unlock_notice_once(column: VBoxContainer) -> void:
	if settings_store == null or settings_store.is_read_only():
		return
	var course_key: String = "%s/%s" % [selected_language.get("id", ""), selected_genre.get("id", "")]
	var seen_var: Variant = settings_store.data.get("freedev_unlock_seen")
	var seen: Dictionary = {}
	if seen_var is Dictionary:
		seen = (seen_var as Dictionary).duplicate()
	if bool(seen.get(course_key, false)):
		return
	seen[course_key] = true
	settings_store.data["freedev_unlock_seen"] = seen
	settings_store.save_data()
	freedev_unlock_label = _label("★ 全レッスンをクリアしました！ 自由開発モードを使えます。", 18, SFTheme.SUCCESS)
	column.add_child(freedev_unlock_label)


func _freedev_store() -> FreeDevStore:
	var language_id: String = str(selected_language.get("id", ""))
	var genre_id: String = str(selected_genre.get("id", ""))
	var file_name: String = str(content.get_editor_config(language_id).get("file_name", FreeDevStore.CODE_FILE))
	return FreeDevStore.new(freedev_root, language_id, genre_id, content.get_genre_config(genre_id), file_name)


## 自由開発モードの作品一覧。
func show_freedev_hub() -> void:
	var column: VBoxContainer = _begin_screen("freedev_hub", 760)
	column.add_child(_label("自由開発モード", 30, SFTheme.ACCENT))
	var save_where: String = "このブラウザーの中だけに保存されます。" if OS.has_feature("web") else "この PC の中だけに保存されます。"
	column.add_child(_label("盤面やルールを変えて、自分のゲームを作れます。作品は" + save_where, 16, SFTheme.MUTED))
	freedev_hub = FreeDevHub.new()
	freedev_hub.setup(_freedev_store(), _freedev_sources())
	freedev_hub.open_requested.connect(open_freedev_project)
	column.add_child(freedev_hub)
	column.add_child(_button("戻る", func() -> void: show_course(selected_genre)))


## 新しい作品の出発点。「ゲームを動かす」で書いたコードがあれば先頭に置く。
func _freedev_sources() -> Array[Dictionary]:
	var language_id: String = str(selected_language.get("id", ""))
	var genre_id: String = str(selected_genre.get("id", ""))
	var own := ProjectStore.new(project_root, language_id, genre_id,
		str(content.get_editor_config(language_id).get("file_name", "main.txt")))
	own.slot = "game"
	var starter: String = content.get_genre_template(genre_id, language_id, "starter")
	var own_code: String = own.load_code()
	var sources: Array[Dictionary] = []
	if own_code != "":
		sources.append({"name": "「ゲームを動かす」で書いたコードから", "code": own_code, "config": {}, "challenge_id": ""})
	sources.append({"name": "最小のコードから", "code": starter, "config": {}, "challenge_id": ""})
	sources.append({"name": "見本の AI から", "code": content.get_genre_template(genre_id, language_id, "sample"),
		"config": {}, "challenge_id": ""})
	for challenge: Dictionary in content.get_challenges_for(genre_id, language_id):
		sources.append({"name": "お題：" + str(challenge["title"]), "code": own_code if own_code != "" else starter,
			"config": challenge["config"], "challenge_id": str(challenge["id"])})
	return sources


func open_freedev_project(project_id: String) -> void:
	var store: FreeDevStore = _freedev_store()
	var loaded: Dictionary = store.load_project(project_id)
	if not bool(loaded["ok"]):
		freedev_hub.show_notice(store.last_error)
		return
	_clear_screen("editor")
	var project: Dictionary = loaded["project"]
	var screen := EditorScreen.new()
	screen.setup_freedev(content, selected_language, selected_genre, store, project)
	if str(project["notice"]) != "":
		screen.show_progress_notice(str(project["notice"]))
	var lang_id: String = str(selected_language.get("id", ""))
	screen.error_occurred.connect(_on_editor_error_occurred.bind(screen, lang_id))
	screen.error_resolved.connect(_on_editor_error_resolved.bind(screen, lang_id))
	screen.practice_finished.connect(_on_editor_practice_finished.bind(screen, lang_id))
	screen.back_requested.connect(show_freedev_hub)
	if settings_store != null:
		screen.apply_settings(settings_store.get_ui_scale(), settings_store.get_code_font_size(), settings_store.get_reduce_motion())
	screen.code_font_size_changed.connect(_on_editor_code_font_size_changed)
	_screen_root.add_child(screen)


## コース画面から復習セッションを開く。
func open_review(rng: RandomNumberGenerator = null) -> void:
	if _has_active_overlay() or progress_store == null:
		return
	var lang_id: String = str(selected_language.get("id", ""))
	var genre_id: String = str(selected_genre.get("id", ""))
	_set_background_locked(true)
	review_panel = ReviewPanel.new()
	review_panel.setup(progress_store, content, lang_id, genre_id, ReviewScheduler.DEFAULT_LIMIT, null, rng)
	if settings_store != null:
		review_panel.apply_font_sizes(settings_store.get_ui_scale(), settings_store.get_code_font_size())
	review_panel.review_finished.connect(_on_review_finished)
	add_child(review_panel)


## 設定パネルを開く。
func open_settings() -> void:
	if _has_active_overlay() or settings_store == null:
		return
	_set_background_locked(true)
	settings_panel = SettingsPanel.new()
	settings_panel.setup(settings_store)
	settings_panel.apply_ui_scale(_ui_scale)
	settings_panel.settings_changed.connect(apply_settings)
	settings_panel.replay_onboarding_requested.connect(_on_settings_replay_onboarding)
	settings_panel.about_requested.connect(_on_settings_about)
	settings_panel.closed.connect(_on_settings_closed)
	add_child(settings_panel)


func _on_settings_replay_onboarding() -> void:
	_close_settings_panel()
	open_onboarding(OnboardingPanel.MODE_ONBOARDING)


func _on_settings_about() -> void:
	_close_settings_panel()
	open_about()


func _on_settings_closed() -> void:
	_close_settings_panel()
	_restore_screen_focus()


func _close_settings_panel() -> void:
	if settings_panel != null:
		settings_panel.queue_free()
		settings_panel = null
	if not _has_active_overlay():
		_set_background_locked(false)


## 「このアプリについて・ライセンス」パネルを開く。
func open_about(p_third_party_path: String = "") -> void:
	if _has_active_overlay():
		return
	_set_background_locked(true)
	about_panel = AboutPanel.new()
	about_panel.setup(p_third_party_path)
	about_panel.apply_ui_scale(_ui_scale)
	about_panel.closed.connect(_on_about_closed)
	add_child(about_panel)


func _on_about_closed() -> void:
	if about_panel != null:
		about_panel.queue_free()
		about_panel = null
	if not _has_active_overlay():
		_set_background_locked(false)
	_restore_screen_focus()


## 初回案内または操作一覧（F1）を開く。
func open_onboarding(p_mode: String = OnboardingPanel.MODE_ONBOARDING) -> void:
	if _has_active_overlay():
		return
	_set_background_locked(true)
	onboarding_panel = OnboardingPanel.new()
	onboarding_panel.setup(p_mode)
	onboarding_panel.apply_ui_scale(_ui_scale)
	onboarding_panel.closed.connect(_on_onboarding_closed)
	add_child(onboarding_panel)


func _on_onboarding_closed(_completed: bool) -> void:
	var was_onboarding: bool = onboarding_panel != null and onboarding_panel.mode == OnboardingPanel.MODE_ONBOARDING
	if onboarding_panel != null:
		onboarding_panel.queue_free()
		onboarding_panel = null
	if not _has_active_overlay():
		_set_background_locked(false)
	if was_onboarding and settings_store != null and not settings_store.is_read_only() and not settings_store.get_onboarding_seen():
		settings_store.set_value("onboarding_seen", true)
	_restore_screen_focus()


func _on_review_finished(result: Dictionary) -> void:
	if review_panel != null:
		review_panel.queue_free()
		review_panel = null
	if not _has_active_overlay():
		_set_background_locked(false)
	var save_err: String = str(result.get("save_error", ""))
	if save_err != "":
		_save_error_notice = "進捗を保存できませんでした：%s" % save_err
	elif progress_store != null and progress_store.last_error != "":
		_save_error_notice = "進捗を保存できませんでした：%s" % progress_store.last_error
	elif int(result.get("completed_count", 0)) > 0:
		_save_error_notice = ""
	if current_screen == "course" and not selected_genre.is_empty():
		show_course(selected_genre)


func _shortcut_input(event: InputEvent) -> void:
	var key: InputEventKey = event as InputEventKey
	if key == null or not key.pressed or key.echo:
		return
	if key.alt_pressed and not key.is_command_or_control_pressed() and key.keycode in [KEY_ENTER, KEY_KP_ENTER]:
		if settings_store != null and not settings_store.is_read_only():
			settings_store.set_value("fullscreen", not settings_store.get_fullscreen())
			apply_settings()
		_mark_input_handled()
		return
	if key.keycode == KEY_F1 and not key.is_command_or_control_pressed() and not key.alt_pressed:
		if not _has_active_overlay():
			open_onboarding(OnboardingPanel.MODE_SHORTCUTS)
			_mark_input_handled()
		return
	if key.keycode == KEY_ESCAPE:
		if reset_dialog != null:
			cancel_reset_course()
			_mark_input_handled()
			return
		if _has_active_overlay():
			return
		if current_screen == "language_select":
			show_title()
			_mark_input_handled()
		elif current_screen == "genre_select":
			show_language_select()
			_mark_input_handled()
		elif current_screen == "course":
			show_genre_select(selected_language)
			_mark_input_handled()
		elif current_screen == "freedev_hub":
			show_course(selected_genre)
			_mark_input_handled()
		elif current_screen == "message":
			show_title()
			_mark_input_handled()


## コース単位の進捗リセット確認ダイアログを開く（書いたコードは残る）。
func request_reset_course() -> void:
	if _has_active_overlay():
		return
	_set_background_locked(true)
	var overlay := Control.new()
	overlay.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

	var shade := ColorRect.new()
	shade.color = Color(0.0, 0.0, 0.0, 0.65)
	shade.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	overlay.add_child(shade)

	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	overlay.add_child(center)

	var panel := PanelContainer.new()
	panel.custom_minimum_size = Vector2(520, 0)
	panel.add_theme_stylebox_override("panel", SFTheme.box(Color(SFTheme.PANEL, 0.96), SFTheme.WARN))
	center.add_child(panel)

	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 14)
	panel.add_child(col)

	col.add_child(_label("このコースの進捗をリセットしますか？", 22, SFTheme.WARN))
	var body: Label = _label(
		"このコースのクリア記録と、このコースの理解度クイズの復習記録を消去します。\n書いたコードは残ります。",
		16,
		SFTheme.TEXT
	)
	col.add_child(body)

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 12)
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	col.add_child(row)

	reset_confirm_button = _button("リセットする", confirm_reset_course)
	reset_confirm_button.custom_minimum_size = Vector2(180, 44)
	row.add_child(reset_confirm_button)

	reset_cancel_button = _button("キャンセル", cancel_reset_course)
	reset_cancel_button.custom_minimum_size = Vector2(180, 44)
	row.add_child(reset_cancel_button)

	reset_dialog = overlay
	add_child(overlay)
	if is_inside_tree():
		reset_cancel_button.grab_focus()


func cancel_reset_course() -> void:
	_close_reset_dialog()
	if (is_inside_tree() and reset_course_button != null
			and is_instance_valid(reset_course_button) and not reset_course_button.disabled):
		reset_course_button.grab_focus()


func confirm_reset_course() -> void:
	_close_reset_dialog()
	if progress_store == null:
		return
	var lang_id: String = str(selected_language.get("id", ""))
	var genre_id: String = str(selected_genre.get("id", ""))
	var ok: bool = progress_store.reset_course(lang_id, genre_id)
	if not ok:
		var err: String = progress_store.last_error
		if err == "" and progress_store.is_read_only():
			err = "新しいバージョンの進捗ファイルのため、リセットしません"
		_save_error_notice = "進捗をリセットできませんでした：%s" % (err if err != "" else "保存に失敗しました")
	else:
		_save_error_notice = ""
	if current_screen == "course" and not selected_genre.is_empty():
		show_course(selected_genre)


func _open_editor(genre: Dictionary, lesson: Dictionary, is_game: bool = false) -> void:
	selected_genre = genre
	_clear_screen("editor")
	var screen := EditorScreen.new()
	var use_game_mode: bool = is_game or bool(lesson.get("game_mode", false))
	screen.setup(content, selected_language, genre, project_root, lesson, use_game_mode)
	if settings_store != null:
		screen.apply_settings(
			settings_store.get_ui_scale(),
			settings_store.get_code_font_size(),
			settings_store.get_reduce_motion()
		)
	screen.code_font_size_changed.connect(_on_editor_code_font_size_changed)
	var lang_id: String = str(selected_language.get("id", ""))
	var genre_id: String = str(genre.get("id", ""))
	if progress_store != null and not lesson.is_empty():
		var lesson_id: String = str(lesson.get("id", ""))
		screen.set_lesson_progress(progress_store.get_lesson_status(lang_id, genre_id, lesson_id))
		if progress_store.is_read_only():
			var ro_notice: String = progress_store.get_load_notice()
			if ro_notice != "":
				screen.show_progress_notice(ro_notice)
	screen.lesson_task_passed.connect(_on_editor_lesson_task_passed.bind(screen, lang_id, genre_id))
	screen.quiz_session_completed.connect(_on_editor_quiz_session_completed.bind(screen, lang_id, genre_id))
	screen.quiz_finished.connect(_on_editor_quiz_finished.bind(screen, lang_id, genre_id))
	screen.error_occurred.connect(_on_editor_error_occurred.bind(screen, lang_id))
	screen.error_resolved.connect(_on_editor_error_resolved.bind(screen, lang_id))
	screen.practice_finished.connect(_on_editor_practice_finished.bind(screen, lang_id))
	screen.back_requested.connect(func() -> void: show_course(selected_genre))
	_screen_root.add_child(screen)


func _on_editor_code_font_size_changed(new_size: int) -> void:
	if settings_store != null and not settings_store.is_read_only():
		settings_store.set_value("code_font_size", new_size)


func _on_editor_lesson_task_passed(lesson_id: String, screen: EditorScreen, lang_id: String, genre_id: String) -> void:
	if progress_store == null or lesson_id == "":
		return
	var updated: Dictionary = progress_store.record_task_pass(lang_id, genre_id, lesson_id)
	if screen != null and is_instance_valid(screen):
		screen.set_lesson_progress(updated)
	_handle_save_result(screen)


func _on_editor_quiz_session_completed(result: Dictionary, screen: EditorScreen, lang_id: String, genre_id: String) -> void:
	_record_editor_quiz_result(result, screen, lang_id, genre_id)


func _on_editor_quiz_finished(result: Dictionary, screen: EditorScreen, lang_id: String, genre_id: String) -> void:
	if screen != null and is_instance_valid(screen) and screen.was_last_quiz_recorded():
		return
	_record_editor_quiz_result(result, screen, lang_id, genre_id)


func _record_editor_quiz_result(result: Dictionary, screen: EditorScreen, lang_id: String, genre_id: String) -> void:
	if progress_store == null:
		return
	var lesson_id: String = str(result.get("lesson_id", ""))
	if lesson_id == "":
		return
	var updated: Dictionary = progress_store.record_quiz_session(lang_id, genre_id, lesson_id, result)
	if screen != null and is_instance_valid(screen):
		screen.set_lesson_progress(updated)
	if bool(result.get("completed", false)):
		_handle_save_result(screen)


func _on_editor_error_occurred(error_name: String, screen: EditorScreen, lang_id: String) -> void:
	if progress_store == null or lang_id == "" or error_name == "":
		return
	progress_store.record_error_event(lang_id, error_name, false)
	_handle_save_result(screen)


func _on_editor_error_resolved(error_name: String, screen: EditorScreen, lang_id: String) -> void:
	if progress_store == null or lang_id == "" or error_name == "":
		return
	progress_store.record_error_event(lang_id, error_name, true)
	_handle_save_result(screen)


func _on_editor_practice_finished(result: Dictionary, screen: EditorScreen, lang_id: String) -> void:
	if progress_store == null or lang_id == "":
		return
	var error_name: String = str(result.get("error_name", ""))
	if error_name == "":
		return
	var practice_id: String = str(result.get("practice_id", ""))
	progress_store.record_practice_result(lang_id, practice_id, result)
	_handle_save_result(screen)


func _handle_save_result(screen: EditorScreen) -> void:
	if progress_store == null:
		return
	var err: String = progress_store.last_error
	if err == "" and progress_store.is_read_only():
		err = "新しいバージョンの進捗ファイルのため、上書き保存しません"
	if err != "":
		var notice: String = "進捗を保存できませんでした：%s" % err
		_save_error_notice = notice
		if screen != null and is_instance_valid(screen):
			screen.show_progress_notice(notice)
	else:
		_save_error_notice = ""
		if screen != null and is_instance_valid(screen):
			screen.show_progress_notice("")


func _load_progress_store() -> void:
	_save_error_notice = ""
	if progress_store == null:
		return
	var loaded: bool = progress_store.load_data()
	if not loaded and progress_store.last_error != "":
		_save_error_notice = "進捗を読み込めませんでした：%s" % progress_store.last_error


func _combined_progress_notice() -> String:
	var parts: PackedStringArray = PackedStringArray()
	if progress_store != null:
		var load_notice: String = progress_store.get_load_notice()
		if load_notice != "":
			parts.append(load_notice)
	if _save_error_notice != "":
		parts.append(_save_error_notice)
	return "\n".join(parts)


static func _lesson_badge_info(status: Dictionary, is_next: bool) -> Dictionary:
	var task_ok: bool = bool(status.get("task_passed", false))
	var quiz_ok: bool = bool(status.get("quiz_passed", false))
	var cleared: bool = bool(status.get("cleared", task_ok and quiz_ok))
	if cleared:
		return {"text": "[クリア]", "color": SFTheme.SUCCESS}
	if task_ok and not quiz_ok:
		return {"text": "[課題◎ / クイズ未]", "color": SFTheme.WARN}
	if not task_ok and quiz_ok:
		return {"text": "[課題未 / クイズ◎]", "color": SFTheme.WARN}
	if is_next:
		return {"text": "[次のおすすめ]", "color": SFTheme.ACCENT}
	return {"text": "", "color": SFTheme.MUTED}


func show_message(title: String, detail: String) -> void:
	var column: VBoxContainer = _begin_screen("message")
	column.add_child(_label(title, 28, SFTheme.WARN))
	column.add_child(_label(detail, 16, SFTheme.MUTED))
	column.add_child(_spacer(16))
	var back_btn: Button = _button("タイトルへ戻る", show_title)
	column.add_child(back_btn)
	_focus_control(back_btn)


## 起動時チェックで問題があったときの原因別トラブル案内画面。
func show_startup_error(report: Dictionary) -> void:
	var column: VBoxContainer = _begin_screen("startup_error", 640)
	print("起動の準備ができませんでした\n", str(report.get("diagnostics", "")))  # 配布前の自動確認がログから探す
	copy_diagnostics_button = null
	column.add_child(_label("▲ 起動の準備ができませんでした", 28, SFTheme.WARN))
	column.add_child(_label("下の確認ポイントを見直してから、もう一度起動してください。", 16, SFTheme.MUTED))

	var issues_var: Variant = report.get("issues", [])
	var issues: Array = issues_var if issues_var is Array else []
	for issue_var: Variant in issues:
		if not (issue_var is Dictionary):
			continue
		var issue: Dictionary = issue_var
		var card := PanelContainer.new()
		card.add_theme_stylebox_override("panel", SFTheme.box(Color(SFTheme.PANEL, 0.94), SFTheme.WARN))
		var card_col := VBoxContainer.new()
		card_col.add_theme_constant_override("separation", 6)
		card.add_child(card_col)

		var issue_title: Label = _label("▲ " + str(issue.get("title", "")), 19, SFTheme.WARN)
		issue_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
		card_col.add_child(issue_title)

		var issue_detail: Label = _label(str(issue.get("detail", "")), 15, SFTheme.TEXT)
		issue_detail.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
		card_col.add_child(issue_detail)

		var actions_var: Variant = issue.get("actions", PackedStringArray())
		var actions_lines: PackedStringArray = PackedStringArray()
		if actions_var is PackedStringArray:
			var arr: PackedStringArray = actions_var
			for idx: int in range(arr.size()):
				actions_lines.append("%d. %s" % [idx + 1, arr[idx]])
		elif actions_var is Array:
			var arr_any: Array = actions_var
			for idx: int in range(arr_any.size()):
				actions_lines.append("%d. %s" % [idx + 1, str(arr_any[idx])])
		if not actions_lines.is_empty():
			var act_lbl: Label = _label("\n".join(actions_lines), 15, SFTheme.TEXT)
			act_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
			card_col.add_child(act_lbl)
		column.add_child(card)

	var diag_text: String = str(report.get("diagnostics", ""))
	var diag_caption: Label = _label("診断情報", 15, SFTheme.MUTED)
	diag_caption.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	column.add_child(diag_caption)

	var diag_view := TextEdit.new()
	diag_view.text = diag_text
	diag_view.editable = false
	diag_view.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	diag_view.custom_minimum_size = Vector2(0, 150)
	diag_view.add_theme_font_override("font", SFTheme.code_font())
	diag_view.add_theme_font_size_override("font_size", 14)
	column.add_child(diag_view)

	var copied_notice: Label = _label("", 15, SFTheme.SUCCESS)
	copied_notice.visible = false
	column.add_child(copied_notice)

	var actions_row := HFlowContainer.new()
	actions_row.add_theme_constant_override("h_separation", 10)
	actions_row.add_theme_constant_override("v_separation", 8)
	column.add_child(actions_row)

	copy_diagnostics_button = _button("診断情報をコピー", func() -> void:
		last_copied_diagnostics = diag_text
		if DisplayServer.get_name() != "headless":
			DisplayServer.clipboard_set(diag_text)
		copied_notice.text = "✓ 診断情報をクリップボードにコピーしました。"
		copied_notice.visible = true
	)
	actions_row.add_child(copy_diagnostics_button)

	if bool(report.get("can_continue", false)) and not content.catalog.is_empty():
		actions_row.add_child(_button("このままタイトルへ進む", show_title))

	if not OS.has_feature("web"):
		actions_row.add_child(_button("終了", func() -> void: get_tree().quit()))
	_focus_control(copy_diagnostics_button)


# --- 画面部品 ---------------------------------------------------------------

func _build_background() -> void:
	var bg := ColorRect.new()
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_bg_material = ShaderMaterial.new()
	_bg_material.shader = GRID_SHADER
	bg.material = _bg_material
	add_child(bg)


## 今の画面を消して、スクロール可能な中央寄せの縦並びを返す。
func _begin_screen(screen_name: String, min_width: int = 480) -> VBoxContainer:
	_clear_screen(screen_name)
	var scroll := ScrollContainer.new()
	scroll.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	scroll.follow_focus = true
	_screen_root.add_child(scroll)
	var margin := MarginContainer.new()
	margin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	margin.size_flags_vertical = Control.SIZE_EXPAND_FILL
	for edge: String in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + edge, 24)
	scroll.add_child(margin)
	var center := CenterContainer.new()
	center.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	center.size_flags_vertical = Control.SIZE_EXPAND_FILL
	margin.add_child(center)
	var column := VBoxContainer.new()
	column.custom_minimum_size = Vector2(min_width, 0)
	column.add_theme_constant_override("separation", 12)
	center.add_child(column)
	return column


func _clear_screen(screen_name: String) -> void:
	_close_overlays()
	_course_initial_focus_button = null
	for child: Node in _screen_root.get_children():
		_screen_root.remove_child(child)
		child.queue_free()
	current_screen = screen_name


func _has_active_overlay() -> bool:
	if (review_panel != null
			or reset_dialog != null
			or settings_panel != null
			or about_panel != null
			or onboarding_panel != null):
		return true
	if _screen_root != null and _screen_root.get_child_count() > 0:
		var active_editor: EditorScreen = _screen_root.get_child(0) as EditorScreen
		if active_editor != null and active_editor.has_active_overlay():
			return true
	return false


func _close_overlays() -> void:
	_close_reset_dialog()
	if review_panel != null:
		review_panel.queue_free()
		review_panel = null
	if settings_panel != null:
		settings_panel.queue_free()
		settings_panel = null
	if about_panel != null:
		about_panel.queue_free()
		about_panel = null
	if onboarding_panel != null:
		onboarding_panel.queue_free()
		onboarding_panel = null
	_set_background_locked(false)


func _close_reset_dialog() -> void:
	if reset_dialog != null:
		reset_dialog.queue_free()
		reset_dialog = null
	reset_confirm_button = null
	reset_cancel_button = null
	if not _has_active_overlay():
		_set_background_locked(false)


func _set_background_locked(locked: bool) -> void:
	if _screen_root == null:
		return
	if locked:
		if _bg_locked:
			return
		_bg_locked = true
		_saved_focus_controls.clear()
		_saved_focus_modes.clear()
		_saved_buttons.clear()
		_saved_button_disabled.clear()
		for node_var: Variant in _screen_root.find_children("*", "Control", true, false):
			var ctrl: Control = node_var as Control
			if ctrl == null:
				continue
			if ctrl.focus_mode != Control.FOCUS_NONE:
				_saved_focus_controls.append(ctrl)
				_saved_focus_modes.append(ctrl.focus_mode)
				ctrl.focus_mode = Control.FOCUS_NONE
			if ctrl is BaseButton:
				var btn: BaseButton = ctrl as BaseButton
				_saved_buttons.append(btn)
				_saved_button_disabled.append(btn.disabled)
				btn.disabled = true
	else:
		if not _bg_locked:
			return
		_bg_locked = false
		for i: int in range(_saved_focus_controls.size()):
			var ctrl: Control = _saved_focus_controls[i]
			if is_instance_valid(ctrl):
				ctrl.focus_mode = _saved_focus_modes[i]
		for i: int in range(_saved_buttons.size()):
			var btn: BaseButton = _saved_buttons[i]
			if is_instance_valid(btn):
				btn.disabled = _saved_button_disabled[i]
		_saved_focus_controls.clear()
		_saved_focus_modes.clear()
		_saved_buttons.clear()
		_saved_button_disabled.clear()


func _label(text: String, size: int, color: Color) -> Label:
	var label := Label.new()
	label.text = text
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.add_theme_font_size_override("font_size", SFTheme.scaled_size(size, _ui_scale))
	label.add_theme_color_override("font_color", color)
	return label


func _focus_control(ctrl: Control) -> void:
	if is_inside_tree() and ctrl != null and is_instance_valid(ctrl) and ctrl.focus_mode != Control.FOCUS_NONE:
		ctrl.grab_focus()


func _focus_first_enabled_button(container: Node) -> void:
	if not is_inside_tree() or container == null:
		return
	for node_var: Variant in container.find_children("*", "Button", true, false):
		var btn: Button = node_var as Button
		if btn != null and not btn.disabled and btn.visible and btn.focus_mode != Control.FOCUS_NONE:
			btn.grab_focus()
			return


func _restore_screen_focus() -> void:
	if not is_inside_tree() or _screen_root == null:
		return
	if current_screen == "editor" and _screen_root.get_child_count() > 0:
		var ed: EditorScreen = _screen_root.get_child(0) as EditorScreen
		if ed != null and ed.editor != null:
			ed.editor.grab_focus()
			return
	if (current_screen == "course" and _course_initial_focus_button != null
			and is_instance_valid(_course_initial_focus_button)
			and not _course_initial_focus_button.disabled):
		_focus_control(_course_initial_focus_button)
		return
	_focus_first_enabled_button(_screen_root)


func _mark_input_handled() -> void:
	if not is_inside_tree():
		return
	var vp: Viewport = get_viewport()
	if vp != null:
		vp.set_input_as_handled()


func _button(text: String, action: Callable) -> Button:
	var button := Button.new()
	button.text = text
	button.custom_minimum_size = Vector2(0, 48)
	button.pressed.connect(action)
	return button


## 言語やジャンルの選択ボタン。準備中のものは押せない。
func _entry_button(entry: Dictionary) -> Button:
	var button := Button.new()
	var status: String = ContentDB.status_label(entry)
	button.text = str(entry.get("name", "")) + ("　[%s]" % status if status != "" else "")
	button.tooltip_text = str(entry.get("description", ""))
	button.custom_minimum_size = Vector2(0, 56)
	button.disabled = not ContentDB.is_selectable(entry)
	return button


func _spacer(height: int) -> Control:
	var spacer := Control.new()
	spacer.custom_minimum_size = Vector2(0, height)
	return spacer
