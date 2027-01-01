class_name EditorScreen
extends Control
## 学習画面のコードエディタ。コードを書く・実行する・結果とエラーを見る・保存する。
## 言語ごとの違い（キーワード・インデント・初期コードなど）は content/languages/<id>/editor.json から読む。
## レッスンを渡すと、左に解説と課題を並べ、「採点」で課題のテストを実行する（段階3）。
## エラーが出たら、content/languages/<id>/errors.json の解説を引き、ヒントを1つずつ出す（段階4）。
## 原因と直し方は、ヒントをすべて見た後で見られる。エラーを直して実行が通ったら、類似問題に挑戦できる。
##
## 操作：F5 または Ctrl+Enter で実行、F7 でコンパイルだけ（C言語）、Ctrl+S で保存、Ctrl+Space で補完。

signal back_requested
signal run_finished(result: Dictionary)
signal practice_finished(result: Dictionary)
signal lesson_task_passed(lesson_id: String)
signal quiz_session_completed(result: Dictionary)
signal quiz_finished(result: Dictionary)
signal error_occurred(error_name: String)
signal error_resolved(error_name: String)
signal game_started(response: Dictionary)
signal game_tick_processed(response: Dictionary)
signal game_stopped(reason: String)
signal code_font_size_changed(new_size: int)

const ERROR_LINE_COLOR := Color(1.0, 0.36, 0.48, 0.22)
const WARNING_LINE_COLOR := Color(1.0, 0.8, 0.3, 0.18)
## この文字数以上の単語を打つと補完の候補を出す。
const MIN_COMPLETION_CHARS := 2
const MAX_GAME_OUTPUT_CHARS := 20000
const AUTOSAVE_SEC := 30.0
const WEB_AUTOSAVE_IDLE_SEC := 2.0
const WEB_AUTOSAVE_MAX_SEC := 10.0
const DEFAULT_STDIN_LABEL := "入力（input() が上から1行ずつ読みます）"
const DEFAULT_DRONE_FUNCTION_PATTERN := "(?m)^def\\s+update_drone\\s*\\("
const DRONE_TEMPLATE := """

def update_drone(state, drone):
    # 自作コードのドローンが次に進む向きを返します。今の位置は drone["pos"] です。
    return drone["dir"]
"""

var language: Dictionary = {}
var genre: Dictionary = {}
## 開いているレッスン（ContentDB.get_lesson の結果）。空なら自由に書く。
var lesson: Dictionary = {}
var config: Dictionary = {}
var store: ProjectStore
var runner := RunnerClient.new()

## ゲームモード（段階5）の関連状態。
var game_mode: bool = false
var genre_config: Dictionary = {}
var game: GridGame = null
var game_panel: GamePanel = null
var game_session: GameRunnerSession = null
var pause_button: Button = null
var step_button: Button = null
var stop_button: Button = null
var sample_button: Button = null
var is_game_paused: bool = false

## 複数ファイルの言語（ウェブ）で編集中のファイル（名前 → 中身）。1ファイルの言語では空。
var files: Dictionary = {}
var current_file: String = ""
var file_tabs: TabBar = null
var preview_button: Button = null
var preview := WebPreview.new()

var editor: CodeEdit
var input_box: TextEdit
var output_box: TextEdit
var error_view: RichTextLabel
var hint_button: Button
var answer_button: Button
var practice_button: Button
var practice_panel: PracticePanel
var status_label: Label
var save_label: Label
var caret_label: Label
var run_button: Button
var compile_button: Button = null  # コンパイルだけを行うボタン（editor.json の compile_button が true の言語だけ）
var grade_button: Button
var task_switch_button: Button = null
## 基本課題（lesson.json の basic_task）に取り組んでいるか。コードは応用課題と別に保存し、合格は記録しない。
var basic_mode := false
var quiz_button: Button = null
var quiz_panel: QuizPanel = null
var lesson_view: RichTextLabel
var test_view: RichTextLabel
var lesson_progress_box: PanelContainer = null
var task_status_label: Label = null
var quiz_status_label: Label = null
var clear_status_label: Label = null
var progress_notice_label: Label = null
var sample_confirm_dialog: Control = null
var sample_confirm_button: Button = null
var sample_cancel_button: Button = null

var ui_scale: float = 1.0
var code_font_size: int = SettingsStore.DEFAULT_CODE_FONT_SIZE
var reduce_motion: bool = false

var is_running := false
var is_dirty := false
var last_result: Dictionary = {}
var error_line := -1  # 色を付けている行（0 から数える）。なければ -1
var lesson_progress: Dictionary = {}
var last_quiz_result: Dictionary = {}
var _last_quiz_already_recorded: bool = false
var _pending_progress_notice: String = ""

var error_help := ErrorHelp.new()
## 今表示しているエラー（RunnerClient の error）と、その解説（ErrorHelp.resolve の結果）。
var current_error: Dictionary = {}
var current_help: Dictionary = {}
## 今表示しているもののほかに出ている警告。エラー欄の下に並べる。
var other_warnings: Array = []
var _compile_only := false
var hints_shown := 0
var answer_shown := false
## 直した後に類似問題を出すエラー（解説の項目）。なければ空。
var practice_offer: Dictionary = {}
## 直近に閉じた類似問題の結果（段階6の進捗保存へ渡す用）。
var last_practice_result: Dictionary = {}
## エラー名ごとに、何問目の類似問題を出したか。
var _practice_counts: Dictionary = {}

var _content_db: ContentDB = null
var _content_root: Control = null
var _toolbar: Control = null
var _lesson_panel: Control = null
var _title_label: Label = null
var _caption_labels: Array[Label] = []
var _initial_starter_code: String = ""
var _pending_sample_code: String = ""
var _bg_locked: bool = false
var _saved_focus_controls: Array[Control] = []
var _saved_focus_modes: Array[Control.FocusMode] = []
var _saved_buttons: Array[BaseButton] = []
var _saved_button_disabled: Array[bool] = []
var _saved_text := ""
var _saved_files: Dictionary = {}
var _switching_file: bool = false
var _caret_by_file: Dictionary = {}
var _thread: Thread
var _is_one_shot_running: bool = false
## 自由開発モードで開いている作品（それ以外では null / 空）。
var freedev_projects: FreeDevStore = null
var freedev_project: Dictionary = {}
var freedev_panel: FreeDevOverlay = null
var _base_genre_config: Dictionary = {}
var _autosave_sec: float = 0.0
var _autosave_idle_sec: float = 0.0
var _autosave_failed: bool = false
var _word_before_caret := RegEx.create_from_string("[A-Za-z_][A-Za-z0-9_]*$")
var _identifier := RegEx.create_from_string("[A-Za-z_][A-Za-z0-9_]*")

var _game_step_pending: bool = false
var _tick_accum_msec: float = 0.0
var _tick_seq: int = 0
var _last_tick_state: Dictionary = {}
var _game_succeeded_ticks: int = 0


## add_child の前に呼ぶ。
func setup(content: ContentDB, p_language: Dictionary, p_genre: Dictionary,
		project_root: String = ProjectStore.DEFAULT_ROOT, p_lesson: Dictionary = {},
		p_game_mode: bool = false) -> void:
	_content_db = content
	language = p_language
	genre = p_genre
	lesson = p_lesson
	game_mode = p_game_mode or bool(lesson.get("game_mode", false))
	config = content.get_editor_config(str(language.get("id", "")))
	error_help = ErrorHelp.new(content.get_error_catalog(str(language.get("id", ""))))
	store = ProjectStore.new(project_root, str(language.get("id", "")), str(genre.get("id", "")),
		str(config.get("file_name", "main.txt")))
	if not lesson.is_empty():
		store.slot = str(lesson.get("id", ""))
	elif game_mode:
		store.slot = "game"
	if game_mode:
		genre_config = content.get_genre_config(str(genre.get("id", "")))
		game = GridGame.create(str(genre.get("id", "")), genre_config)
		game_session = GameRunnerSession.new()
		game_session.session_started.connect(_on_game_session_started)
		game_session.tick_received.connect(_on_game_tick_received)
		game_session.session_closed.connect(_on_game_session_closed)


func has_lesson() -> bool:
	return not lesson.is_empty()


## 基本課題のあるレッスンか（1ファイルの、ゲームを動かさないレッスンだけ）。
func has_basic_task() -> bool:
	return lesson.get("basic_task") is Dictionary and not game_mode and not is_multi_file()


func _current_task() -> Dictionary:
	var task: Variant = lesson.get("basic_task" if basic_mode else "task", {})
	return task if task is Dictionary else {}


func _set_basic_mode(value: bool) -> void:
	basic_mode = value
	store.slot = str(lesson.get("id", "")) + ("_basic" if value else "")


## 基本課題と応用課題を切り替える。今のコードは保存してから切り替える。
func switch_task() -> void:
	if not has_basic_task() or is_running or has_active_overlay() or not save_code():
		return
	clear_error_line()
	_set_basic_mode(not basic_mode)
	_initial_starter_code = str(lesson.get("basic_starter_code" if basic_mode else "starter_code", ""))
	_saved_text = store.load_code() if store.exists() else _initial_starter_code
	editor.text = _saved_text
	editor.clear_undo_history()
	_refresh_dirty()
	current_error = {}
	show_no_error("")
	output_box.text = ""
	test_view.clear()
	test_view.add_text("「採点」を押すと、%sのテストを実行します。" % ("基本課題" if basic_mode else "応用課題"))
	_refresh_task_switch()
	render_lesson(lesson_view, lesson, ui_scale)
	status_label.text = "%sに切り替えました" % ("基本課題" if basic_mode else "応用課題")
	editor.grab_focus()


func _refresh_task_switch() -> void:
	if task_switch_button != null:
		task_switch_button.text = "応用課題へ" if basic_mode else "基本課題へ"
		grade_button.text = "基本課題を採点" if basic_mode else "応用課題を採点"


func has_active_overlay() -> bool:
	return practice_panel != null or quiz_panel != null or freedev_panel != null or sample_confirm_dialog != null


## レッスンの進捗状態（ProgressStore.get_lesson_status の結果）を画面に反映する。
func set_lesson_progress(status: Dictionary) -> void:
	lesson_progress = status.duplicate(true)
	_refresh_lesson_progress_ui()


## 進捗の保存失敗や読み取り専用の注意を画面に表示する（空文字で消す）。
func show_progress_notice(message: String) -> void:
	_pending_progress_notice = message
	if progress_notice_label == null:
		return
	progress_notice_label.text = message
	progress_notice_label.visible = message != ""


func _has_quiz_items() -> bool:
	var quiz_var: Variant = lesson.get("quiz", [])
	if quiz_var is Array:
		var quiz_arr: Array = quiz_var
		return not quiz_arr.is_empty()
	return false


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	if has_basic_task():
		_set_basic_mode(not store.exists())  # 応用課題にまだ手を付けていなければ、基本課題から始める
	_build_ui()
	var starter: String = ""
	if has_lesson():
		starter = str(lesson.get("basic_starter_code" if basic_mode else "starter_code", ""))
	elif game_mode and _content_db != null:
		starter = _content_db.get_genre_template(str(genre.get("id", "")), str(language.get("id", "")), "starter")
		if starter == "":
			starter = str(config.get("starter_code", ""))
	else:
		starter = str(config.get("starter_code", ""))
	var code := store.load_code() if store.exists() else starter
	_initial_starter_code = starter
	if is_multi_file():
		_load_files()
		code = str(files[current_file])
	editor.text = code
	editor.clear_undo_history()
	_saved_text = code  # 最初のコードも「変更なし」から始める
	_refresh_dirty()
	_update_caret_label()
	apply_settings(ui_scale, code_font_size, reduce_motion)
	if game_mode:
		_update_game_buttons()
	editor.grab_focus()


## 表示設定（文字倍率・コード文字サイズ・動きを減らす）を画面へ反映する。
func apply_settings(p_ui_scale: float, p_code_font_size: int, p_reduce_motion: bool) -> void:
	ui_scale = clampf(p_ui_scale, 0.9, 1.4)
	code_font_size = SettingsStore.sanitize_code_font_size(p_code_font_size)
	reduce_motion = p_reduce_motion
	if editor != null:
		editor.add_theme_font_size_override("font_size", code_font_size)
	if input_box != null:
		input_box.add_theme_font_size_override("font_size", code_font_size)
	if output_box != null:
		output_box.add_theme_font_size_override("font_size", code_font_size)
	if _title_label != null:
		_title_label.add_theme_font_size_override("font_size", SFTheme.scaled_size(22, ui_scale))
	var caption_sz: int = SFTheme.scaled_size(14, ui_scale)
	for cap: Label in _caption_labels:
		if is_instance_valid(cap):
			cap.add_theme_font_size_override("font_size", caption_sz)
	var status_sz: int = SFTheme.scaled_size(15, ui_scale)
	if progress_notice_label != null:
		progress_notice_label.add_theme_font_size_override("font_size", status_sz)
	if task_status_label != null:
		task_status_label.add_theme_font_size_override("font_size", status_sz)
	if quiz_status_label != null:
		quiz_status_label.add_theme_font_size_override("font_size", status_sz)
	if clear_status_label != null:
		clear_status_label.add_theme_font_size_override("font_size", caption_sz)
	if has_lesson() and lesson_view != null:
		render_lesson(lesson_view, lesson, ui_scale)
	if game_panel != null:
		game_panel.apply_reduce_motion(reduce_motion)
		game_panel.apply_ui_scale(ui_scale)
	if practice_panel != null:
		practice_panel.apply_font_sizes(ui_scale, code_font_size)
	if quiz_panel != null:
		quiz_panel.apply_font_sizes(ui_scale, code_font_size)


func _exit_tree() -> void:
	_close_sample_confirm_dialog()
	if game_session != null:
		stop_game(false, true)
	preview.stop()
	if _thread != null:
		_thread.wait_to_finish()
		_thread = null


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST:
		if game_session != null:
			stop_game(false, true)
		if is_dirty:
			save_code()


func _process(delta: float) -> void:
	_autosave_step(delta, OS.has_feature("web"))
	if not game_mode or not is_running or _is_one_shot_running or game_session == null or game == null:
		return
	if not game_session.is_ready() or game_session.is_in_flight():
		return
	if game.is_finished():
		_finish_game_normal()
		return
	if is_game_paused:
		if _game_step_pending:
			_game_step_pending = false
			_send_next_tick()
		return
	_tick_accum_msec += delta * 1000.0
	var interval_ms: float = float(game.effective_tick_ms(game_panel.get_tick_ms())) if game_panel != null else 180.0
	if _tick_accum_msec >= interval_ms:
		_tick_accum_msec = 0.0
		_send_next_tick()


func _shortcut_input(event: InputEvent) -> void:
	var key := event as InputEventKey
	if key == null or not key.pressed or key.echo:
		return
	var ctrl := key.is_command_or_control_pressed()
	if sample_confirm_dialog != null:
		if key.keycode == KEY_ESCAPE:
			cancel_load_sample()
			_mark_input_handled()
		elif key.keycode == KEY_F5 or (ctrl and key.keycode == KEY_S):
			_mark_input_handled()
		return
	if practice_panel != null or quiz_panel != null or freedev_panel != null:
		return
	if key.keycode == KEY_F5 and key.shift_pressed:
		if game_mode and is_running and not _is_one_shot_running:
			stop_game(true, false)
			_mark_input_handled()
	elif key.keycode == KEY_F5 or (ctrl and key.keycode in [KEY_ENTER, KEY_KP_ENTER]):
		if game_mode:
			start_game()
		else:
			run_code()
		_mark_input_handled()
	elif key.keycode == KEY_F7 and compile_button != null:
		compile_code()
		_mark_input_handled()
	elif key.keycode == KEY_F6 and is_multi_file():
		open_preview()
		_mark_input_handled()
	elif key.keycode == KEY_F6:
		if game_mode and is_running and not _is_one_shot_running:
			toggle_pause_game()
			_mark_input_handled()
	elif key.alt_pressed and not ctrl and key.keycode == KEY_G:
		if game_mode and game_panel != null and game_panel.canvas != null and game_panel.canvas.is_inside_tree():
			game_panel.canvas.grab_focus()
			_mark_input_handled()
	elif key.alt_pressed and not ctrl and key.keycode == KEY_T:
		_focus_toolbar()
		_mark_input_handled()
	elif key.alt_pressed and not ctrl and key.keycode == KEY_E:
		if editor != null and editor.is_inside_tree():
			editor.grab_focus()
			_mark_input_handled()
	elif ctrl and key.keycode == KEY_S:
		save_code()
		_mark_input_handled()
	elif ctrl and key.keycode in [KEY_PLUS, KEY_EQUAL, KEY_KP_ADD]:
		_adjust_code_font_size(code_font_size + 2)
		_mark_input_handled()
	elif ctrl and key.keycode in [KEY_MINUS, KEY_KP_SUBTRACT]:
		_adjust_code_font_size(code_font_size - 2)
		_mark_input_handled()
	elif ctrl and key.keycode in [KEY_0, KEY_KP_0]:
		_adjust_code_font_size(SettingsStore.DEFAULT_CODE_FONT_SIZE)
		_mark_input_handled()
	elif key.keycode == KEY_ESCAPE and not ctrl and not key.alt_pressed and not key.shift_pressed:
		if editor != null and editor.has_focus() and not editor.get_code_completion_options().is_empty():
			editor.cancel_code_completion()
			_mark_input_handled()
			return
		_on_back_pressed()
		_mark_input_handled()


func _focus_toolbar() -> void:
	if _toolbar == null or not is_inside_tree():
		return
	for child: Node in _toolbar.get_children():
		var btn: Button = child as Button
		if btn != null and btn.visible and not btn.disabled and btn.focus_mode != Control.FOCUS_NONE:
			btn.grab_focus()
			return


func _adjust_code_font_size(target_size: int) -> void:
	var clamped: int = SettingsStore.sanitize_code_font_size(target_size)
	if clamped == code_font_size:
		return
	apply_settings(ui_scale, clamped, reduce_motion)
	code_font_size_changed.emit(clamped)


func _mark_input_handled() -> void:
	if not is_inside_tree():
		return
	var vp: Viewport = get_viewport()
	if vp != null:
		vp.set_input_as_handled()


func _unhandled_input(event: InputEvent) -> void:
	if not game_mode or not is_running or _is_one_shot_running or practice_panel != null or quiz_panel != null or game == null:
		return
	if editor != null and editor.has_focus():
		return
	var key := event as InputEventKey
	if key == null or not key.pressed or key.echo or key.is_command_or_control_pressed():
		return
	var dir_name: String = game.action_for_key(key.keycode)
	if dir_name != "":
		game.queue_input(dir_name)
		get_viewport().set_input_as_handled()


# --- 自由開発モード ---------------------------------------------------------

## 自由開発モードの作品を開く。setup() の代わりに、add_child の前に呼ぶ。
func setup_freedev(content: ContentDB, p_language: Dictionary, p_genre: Dictionary,
		projects: FreeDevStore, project: Dictionary) -> void:
	setup(content, p_language, p_genre, projects.root, {}, true)
	freedev_projects = projects
	freedev_project = project
	_base_genre_config = genre_config
	store = FreeDevCodeStore.new(projects, str(project["id"]))
	genre_config = FreeDevConfig.to_game_config(project["config"], _base_genre_config)
	game = FreeDevGame.new(genre_config)
	projects.remember_opened_code(str(project["id"]))


func is_freedev() -> bool:
	return freedev_projects != null


func _add_freedev_buttons(bar: Control) -> void:
	bar.add_child(_button("ルール", open_rules))
	bar.add_child(_button("お題", open_challenges))
	var revert_button: Button = _button("開いた時に戻す", revert_to_opened)
	revert_button.tooltip_text = "コードを、この作品を開いたときの内容に戻します（Ctrl+Z で取り消せます）"
	bar.add_child(revert_button)


func _open_freedev_panel(panel: FreeDevOverlay) -> void:
	if is_running:
		stop_game(true, false)
	freedev_panel = panel
	_set_background_locked(true)
	panel.closed.connect(close_freedev_panel)
	add_child(panel)


func close_freedev_panel() -> void:
	if freedev_panel == null:
		return
	freedev_panel.queue_free()
	freedev_panel = null
	_set_background_locked(false)
	editor.grab_focus()


func _can_open_freedev_panel() -> bool:
	return is_freedev() and freedev_panel == null and practice_panel == null and sample_confirm_dialog == null and not _is_one_shot_running


func open_rules() -> void:
	if not _can_open_freedev_panel():
		return
	var panel := FreeDevRulePanel.new()
	panel.setup(freedev_project["config"], _base_genre_config, _has_drone_function())
	panel.applied.connect(_on_rules_applied)
	_open_freedev_panel(panel)


func _runner_name() -> String:
	if language.has("runner") and language["runner"] != null:
		return str(language["runner"])
	return "web" if is_multi_file() else "python"


func _error_language_label() -> String:
	if is_multi_file() or str(language.get("id", "")) == "web":
		return "JavaScript"
	var lang_name: String = str(language.get("name", "")).strip_edges()
	return lang_name if lang_name != "" else "Python"


func _drone_template() -> String:
	var tmpl: String = str(config.get("drone_template", ""))
	return tmpl if tmpl != "" else DRONE_TEMPLATE


func _drone_function_pattern() -> String:
	var pattern: String = str(config.get("drone_function_pattern", ""))
	return pattern if pattern != "" else DEFAULT_DRONE_FUNCTION_PATTERN


func _has_drone_function() -> bool:
	var regex: RegEx = RegEx.create_from_string(_drone_function_pattern())
	if regex == null or not regex.is_valid():
		regex = RegEx.create_from_string(DEFAULT_DRONE_FUNCTION_PATTERN)
	return regex.search(editor.text) != null


func open_challenges() -> void:
	if not _can_open_freedev_panel():
		return
	save_code()
	var lang_id: String = str(language.get("id", "python"))
	var panel := FreeDevChallengePanel.new()
	panel.setup(_content_db.get_challenges_for(str(genre.get("id", "")), lang_id), _base_genre_config, editor.text,
		str(freedev_project["challenge_id"]), _runner_name(), lang_id)
	panel.board_requested.connect(func(challenge: Dictionary) -> void:
		var challenge_config: Dictionary = challenge["config"]
		if apply_freedev_config(challenge_config, str(challenge["id"])):
			close_freedev_panel()
			status_label.text = "お題「%s」の盤面にしました" % challenge["title"])
	_open_freedev_panel(panel)


func _on_rules_applied(new_config: Dictionary, add_drone_code: bool) -> void:
	if not apply_freedev_config(new_config, str(freedev_project["challenge_id"])):
		return
	close_freedev_panel()
	if add_drone_code:
		editor.set_caret_line(editor.get_line_count() - 1)
		editor.set_caret_column(editor.get_line(editor.get_line_count() - 1).length())
		editor.insert_text_at_caret(_drone_template())
		_autosave_idle_sec = 0.0
		_refresh_dirty()


## 設定を保存し、ゲームに反映する。保存できなければ何も変えない。
func apply_freedev_config(new_config: Dictionary, challenge_id: String) -> bool:
	var clean: Dictionary = FreeDevConfig.sanitize(new_config, _base_genre_config)
	if not freedev_projects.save_config(str(freedev_project["id"]), clean, challenge_id):
		status_label.text = "設定を保存できませんでした：" + freedev_projects.last_error
		return false
	freedev_project["config"] = clean
	freedev_project["challenge_id"] = challenge_id
	genre_config = FreeDevConfig.to_game_config(clean, _base_genre_config)
	(game as FreeDevGame).configure(genre_config)
	game.reset(game_panel.get_seed_value())
	game_panel.set_tick_ms(int(genre_config["timing"]["default_tick_ms"]))
	game_panel.refresh("")
	status_label.text = "設定を保存しました"
	return true


func revert_to_opened() -> void:
	if not is_freedev() or is_running:
		status_label.text = "ゲームを停止してから戻してください"
		return
	editor.begin_complex_operation()
	editor.select_all()
	editor.insert_text_at_caret(freedev_projects.get_opened_code(str(freedev_project["id"])))
	editor.end_complex_operation()
	_autosave_idle_sec = 0.0
	_refresh_dirty()
	status_label.text = "開いたときのコードに戻しました（Ctrl+Z で取り消せます）"


## 自動保存するタイミングか判定する。
## ブラウザー版は手が止まって 2 秒、書き続けていても最長 10 秒。デスクトップ版は 30 秒。
static func should_autosave(is_dirty_now: bool, dirty_sec: float, idle_sec: float, is_web: bool) -> bool:
	if not is_dirty_now:
		return false
	if is_web:
		return idle_sec >= WEB_AUTOSAVE_IDLE_SEC or dirty_sec >= WEB_AUTOSAVE_MAX_SEC
	return dirty_sec >= AUTOSAVE_SEC


## 最後の保存から時間がたった変更を自動で保存する。
func _autosave_step(delta: float, is_web: bool) -> bool:
	if store == null or _is_one_shot_running:
		return false
	if not is_dirty:
		_autosave_sec = 0.0
		_autosave_idle_sec = 0.0
		return false
	_autosave_sec += delta
	_autosave_idle_sec += delta
	# 保存に失敗した後は、お知らせを出し続けないように 30 秒あけてやり直す
	if not should_autosave(is_dirty, _autosave_sec, _autosave_idle_sec, is_web and not _autosave_failed):
		return false
	_autosave_sec = 0.0
	_autosave_idle_sec = 0.0
	if not save_code():
		_autosave_failed = true
		return false
	return true


## 最後の保存から時間がたった変更を保存する（既存のテストとの互換のために残す）。
func _autosave_freedev(delta: float) -> void:
	_autosave_step(delta, OS.has_feature("web"))


# --- 実行 -------------------------------------------------------------------

func run_code() -> void:
	if game_mode:
		start_game()
		return
	_start({
		"code": editor.text,
		"stdin": input_box.text if input_box != null else "",
		"timeout": config.get("timeout", 5),
	}, "コンパイルして実行中…" if compile_button != null else "実行中…")


## コンパイルだけを行い、動かさない。
func compile_code() -> void:
	if compile_button == null or is_running:
		return
	_start({"code": editor.text, "mode": "compile"}, "コンパイル中…")


## レッスンの課題のテストを実行する。結果は run_finished で受け取れる（mode が "grade"）。
## ゲームモード実行中に押されたときは、先に常駐セッションを止めてから採点を始める。
func grade_code() -> void:
	if not has_lesson() or _is_one_shot_running or practice_panel != null or quiz_panel != null:
		return
	if game_mode and (is_running or (game_session != null and game_session.is_active())):
		stop_game(true, false)
	var request: Dictionary = {
		"code": editor.text,
		"cases": _current_task().get("tests", []),
		"timeout": config.get("timeout", 5),
	}
	_start(request, "採点中…")


func _start(request: Dictionary, message: String) -> void:
	if is_running or _is_one_shot_running or practice_panel != null or quiz_panel != null:
		return
	if not request.has("runner"):
		request["runner"] = _runner_name()
	if is_multi_file():
		request.erase("code")
		request.erase("stdin")
		request["files"] = files.duplicate()
	else:
		request["code"] = editor.text
	save_code()
	clear_error_line()
	_compile_only = request.get("mode") == "compile"
	_is_one_shot_running = true
	is_running = true
	run_button.disabled = true
	if compile_button != null:
		compile_button.disabled = true
	if pause_button != null:
		pause_button.disabled = true
	if step_button != null:
		step_button.disabled = true
	if stop_button != null:
		stop_button.disabled = true
	if sample_button != null:
		sample_button.disabled = true
	if grade_button != null:
		grade_button.disabled = true
	if task_switch_button != null:
		task_switch_button.disabled = true
	if quiz_button != null:
		quiz_button.disabled = true
	hint_button.disabled = true
	answer_button.disabled = true
	practice_button.disabled = true
	status_label.text = message
	output_box.text = ""
	error_view.clear()
	if OS.has_feature("web"):
		runner.run_web(request, _finish_run)
		return
	_thread = Thread.new()
	_thread.start(_run_in_thread.bind(request))


func _run_in_thread(request: Dictionary) -> void:
	var result := runner.run(request)
	_finish_run.call_deferred(result)


func _finish_run(result: Dictionary) -> void:
	if _thread != null:
		_thread.wait_to_finish()
		_thread = null
	if is_queued_for_deletion() or not is_inside_tree():
		return
	_is_one_shot_running = false
	is_running = false
	run_button.disabled = false
	if compile_button != null:
		compile_button.disabled = false
	if grade_button != null:
		grade_button.disabled = false
	if task_switch_button != null:
		task_switch_button.disabled = false
	if quiz_button != null:
		quiz_button.disabled = not _has_quiz_items()
	if game_mode:
		_update_game_buttons()
	if result.get("mode") == "grade":
		show_grade_result(result)
	else:
		show_result(result)
	run_finished.emit(result)


## 結果に入っている警告。なければ空。
static func result_warnings(result: Dictionary) -> Array:
	var warnings: Variant = result.get("warnings")
	return (warnings as Array).filter(func(one: Variant) -> bool: return one is Dictionary) if warnings is Array else []


func show_result(result: Dictionary) -> void:
	last_result = result
	var text := str(result.get("stdout", "")) + str(result.get("stderr", ""))
	if result.get("truncated", false):
		text += "\n…（出力が長いため、ここから先は省略しました）"
	var warnings: Array = result_warnings(result)
	var compiled_only: bool = _compile_only
	_compile_only = false

	var error: Variant = result.get("error")
	if error is Dictionary:
		output_box.text = text
		show_error(error, warnings)
		var err_dict: Dictionary = error
		if err_dict.get("line") != null:
			status_label.text = "▲ %d 行目でエラーが起きました" % int(err_dict.get("line"))
		else:
			status_label.text = "▲ エラーで止まりました"
	else:
		output_box.text = text
		if warnings.is_empty():
			show_no_error()
		else:
			show_warnings(warnings)
		var exit_code: Variant = result.get("exit_code")
		if compiled_only:
			output_box.text = "コンパイルできました。プログラムは、まだ動かしていません。\n「実行」を押すと動きます。"
			status_label.text = "✓ コンパイルできました" + ("（警告 %d 件）" % warnings.size() if not warnings.is_empty() else "")
		elif exit_code != null and str(exit_code) != "0":
			status_label.text = "▲ 実行が終わりました（終了コード %s）" % str(exit_code)
		else:
			status_label.text = "✓ 実行が終わりました"


func show_grade_result(result: Dictionary) -> void:
	last_result = result
	test_view.clear()
	var error: Variant = result.get("error")
	if error is Dictionary:  # 教材のテストの書き方の誤りなど
		show_result(result)
		return
	var cases: Array = result.get("cases", [])
	var passed := bool(result.get("passed", false))
	test_view.push_font_size(SFTheme.scaled_size(18, ui_scale))
	test_view.push_color(SFTheme.SUCCESS if passed else SFTheme.WARN)
	test_view.add_text("採点：%d / %d 件合格" % [int(result.get("passed_count", 0)), int(result.get("total", 0))])
	test_view.pop()
	test_view.pop()
	if passed:
		test_view.add_text("\n課題クリア：コードがすべてのテストに通りました。")
	var first_failure: Dictionary = {}
	for case in cases:
		test_view.add_text("\n\n")
		test_view.push_color(SFTheme.SUCCESS if case.get("passed") else SFTheme.ERROR)
		test_view.add_text(("✓ " if case.get("passed") else "✗ ") + str(case.get("name", "")))
		test_view.pop()
		if case.get("passed"):
			continue
		if first_failure.is_empty():
			first_failure = case
		for line in describe_case(case):
			test_view.add_text("\n    " + line)
	if first_failure.is_empty():
		if result_warnings(result).is_empty():
			show_no_error()
		else:
			show_warnings(result_warnings(result))
		status_label.text = "採点が終わりました：合格"
		if passed and basic_mode:
			test_view.add_text("\n次は「応用課題へ」で、応用課題に挑戦しよう。")
		elif passed and has_lesson():
			if lesson_task_passed.get_connections().is_empty():
				var local_status: Dictionary = lesson_progress.duplicate(true)
				local_status["task_passed"] = true
				local_status["cleared"] = bool(local_status.get("task_passed", false)) and bool(local_status.get("quiz_passed", false))
				set_lesson_progress(local_status)
			lesson_task_passed.emit(str(lesson.get("id", "")))
			if bool(lesson_progress.get("cleared", false)):
				test_view.add_text("\n★ レッスンクリア！課題と理解度クイズの両方に合格しました。")
			elif not bool(lesson_progress.get("quiz_passed", false)):
				test_view.add_text("\n次は「理解度クイズ」で分かったか確かめよう。")
		return
	output_box.text = str(first_failure.get("stdout", ""))
	var case_error: Variant = first_failure.get("error")
	if case_error is Dictionary:
		show_error(case_error, result_warnings(result))
	elif result_warnings(result).is_empty():
		show_no_error("エラーは出ていませんが、結果がテストと違います。")
	else:
		show_warnings(result_warnings(result))
	status_label.text = "採点が終わりました：まだ合格していないテストがあります"


# --- エラーの解説とヒント ---------------------------------------------------

## エラーを表示する。ヒントは0個から始め、「ヒントを見る」で1つずつ増やす。
func show_error(error: Dictionary, warnings: Array = []) -> void:
	var is_learner: bool = ErrorHelp.is_learner_error(error)
	var same := _same_error(current_error, error)
	current_error = error
	current_help = error_help.resolve(error)
	other_warnings = warnings
	if not same:  # 同じエラーが続くときは、見たヒントをそのまま残す
		hints_shown = 0
		answer_shown = false
	practice_offer = {}
	if is_learner:
		if files.has(str(error.get("file", ""))):
			open_file(str(error["file"]))
		if error.get("line") != null:
			mark_error_line(int(error.get("line")))
	_render_error()
	var err_name: String = str(error.get("name", ""))
	if is_learner and err_name != "" and not _is_warning(error):
		error_occurred.emit(err_name)


## エラーがなく、警告だけが出たとき。解説のある警告を1つ選んで、ヒントも使えるようにする。
## 警告はコードが動くので、進捗の「エラー」には数えない。
func show_warnings(warnings: Array) -> void:
	var chosen: Dictionary = warnings[0]
	for one: Dictionary in warnings:
		if error_help.has_entry(str(one.get("name", ""))):
			chosen = one
			break
	if not _same_error(current_error, chosen):
		show_no_error()  # 直前のエラーは直っているので、先にその片づけをする
		current_error = chosen
		current_help = error_help.resolve(chosen)
	other_warnings = warnings.filter(func(one: Dictionary) -> bool: return not is_same(one, chosen))
	if chosen.get("line") != null:
		mark_error_line(int(chosen.get("line")), true)
	_render_error()


static func _is_warning(error: Dictionary) -> bool:
	return str(error.get("kind", "")) == "warning"


static func _same_error(a: Dictionary, b: Dictionary) -> bool:
	if a.is_empty() or b.is_empty():
		return false
	if str(a.get("name", "")) != str(b.get("name", "")):
		return false
	if str(a.get("message", "")) != str(b.get("message", "")):
		return false
	var line_a: Variant = a.get("line")
	var line_b: Variant = b.get("line")
	if line_a == null or line_b == null:
		return line_a == null and line_b == null
	return int(line_a) == int(line_b)


## エラーがないことを表示する。直前にエラーが出ていて類似問題があるなら、挑戦できるようにする。
func show_no_error(message: String = "エラーはありません。") -> void:
	var was_learner_error: bool = not current_error.is_empty() and ErrorHelp.is_learner_error(current_error)
	var resolved_error_name: String = str(current_error.get("name", "")) if was_learner_error and not _is_warning(current_error) else ""
	if was_learner_error and not current_help.is_empty() and not current_help.get("practice", []).is_empty():
		practice_offer = current_help
	else:
		practice_offer = {}
	current_error = {}
	current_help = {}
	other_warnings = []
	hints_shown = 0
	answer_shown = false
	error_view.clear()
	error_view.push_color(SFTheme.MUTED)
	error_view.add_text(message)
	error_view.pop()
	if not practice_offer.is_empty():
		error_view.add_text("\n\n")
		error_view.push_color(SFTheme.SUCCESS)
		error_view.add_text("さっきの %s（%s）を直せました。類似問題で、分かったかどうか確かめてみよう。"
			% [str(practice_offer.name), str(practice_offer.title)])
		error_view.pop()
	_update_help_buttons()
	if resolved_error_name != "":
		error_resolved.emit(resolved_error_name)


func show_next_hint() -> void:
	if is_running:
		return
	var hints: PackedStringArray = current_help.get("hints", PackedStringArray())
	if hints_shown < hints.size():
		hints_shown += 1
		_render_error()


func show_answer() -> void:
	if is_running:
		return
	if can_show_answer():
		answer_shown = true
		_render_error()


## 原因と直し方は、ヒントをすべて見てから（最初から答えを見せない）。
func can_show_answer() -> bool:
	if current_help.is_empty() or str(current_help.get("cause", "")) == "":
		return false
	return hints_shown >= current_help.get("hints", PackedStringArray()).size()


func _render_error() -> void:
	error_view.clear()
	var lines := RunnerClient.describe_error(current_error)
	error_view.push_color(SFTheme.WARN if _is_warning(current_error) else SFTheme.ERROR)
	error_view.add_text("▲ " + lines[0])
	error_view.pop()
	for i in range(1, lines.size()):
		error_view.add_text("\n" + lines[i])
	var help := current_help
	error_view.add_text("\n\n")
	error_view.push_color(SFTheme.ACCENT)
	error_view.add_text("■ %s" % str(help.get("title", "")))
	error_view.pop()
	error_view.add_text("\n" + str(help.get("meaning", "")))
	var note := _non_python_error_note(current_error, help, _error_language_label())
	if note != "":
		error_view.push_color(SFTheme.WARN)
		error_view.add_text("\n" + note)
		error_view.pop()
	var hints: PackedStringArray = help.get("hints", PackedStringArray())
	for i in hints_shown:
		error_view.add_text("\n\n")
		error_view.push_color(SFTheme.CODE_STRING)
		error_view.add_text("ヒント %d：" % (i + 1))
		error_view.pop()
		error_view.add_text(hints[i])
	if answer_shown:
		error_view.add_text("\n\n")
		error_view.push_color(SFTheme.SUCCESS)
		error_view.add_text("原因：")
		error_view.pop()
		error_view.add_text(str(help.get("cause", "")))
		error_view.push_color(SFTheme.SUCCESS)
		error_view.add_text("\n直し方：")
		error_view.pop()
		error_view.add_text(str(help.get("fix", "")))
		var concepts: Array = help.get("concepts", [])
		if not concepts.is_empty():
			error_view.push_color(SFTheme.MUTED)
			error_view.add_text("\n関連する知識：" + "、".join(PackedStringArray(concepts)))
			error_view.pop()
	if not other_warnings.is_empty():
		error_view.push_color(SFTheme.WARN)
		error_view.add_text("\n\n" + error_help.format_warnings(other_warnings))
		error_view.pop()
	_update_help_buttons()


## 言語自体のエラーではないときの補足文。meaning に同趣旨の記述がある場合は重複・矛盾を避けて省略する。
static func _non_python_error_note(error: Dictionary, help: Dictionary, language_label: String = "Python") -> String:
	if bool(help.get("python_error", true)):
		return ""
	var lang: String = language_label if language_label != "" else "Python"
	var meaning := str(help.get("meaning", ""))
	var kind := str(error.get("kind", ""))
	if kind == "":
		kind = str(help.get("kind", ""))
	var lang_error_phrase: String = "%s のエラー" % lang
	match kind:
		"grading":
			if lang_error_phrase in meaning or "Python のエラー" in meaning or "採点" in meaning:
				return ""
			return "（これは %s のエラーではなく、課題の採点チェックです）" % lang
		"game":
			if lang_error_phrase in meaning or "Python のエラー" in meaning or "ゲームのルール" in meaning:
				return ""
			return "（これは %s のエラーではなく、ゲームのルール違反です）" % lang
		"limit", "sandbox":
			if lang_error_phrase in meaning or "Python のエラー" in meaning or "このゲームの制限" in meaning:
				return ""
			return "（これは %s のエラーではなく、このゲームの制限です）" % lang
		"environment":
			if "環境" in meaning:
				return ""
			return "（これはプレイヤーのコードではなく、動かす環境側の問題です）"
		"crash":
			if "実行のしくみ" in meaning:
				return ""
			return "（これはプレイヤーのコードではなく、実行のしくみ側の問題です）"
		_:
			return ""


func _update_help_buttons() -> void:
	var hints: PackedStringArray = current_help.get("hints", PackedStringArray())
	hint_button.visible = not current_help.is_empty() and not hints.is_empty()
	hint_button.disabled = is_running or hints_shown >= hints.size()
	hint_button.text = "ヒントを見る（%d / %d）" % [mini(hints_shown + 1, hints.size()), hints.size()] \
		if hints_shown < hints.size() else "ヒントはここまで"
	answer_button.visible = not current_help.is_empty() and str(current_help.get("cause", "")) != ""
	answer_button.disabled = is_running or not can_show_answer() or answer_shown
	answer_button.tooltip_text = "" if can_show_answer() else "ヒントをすべて見ると、原因と直し方を見られます"
	practice_button.visible = not practice_offer.is_empty()
	practice_button.disabled = _is_one_shot_running or (is_running and not game_mode)


## 類似問題を開く。同じエラーの問題を順番に出す。
func open_practice() -> void:
	if practice_offer.is_empty() or _is_one_shot_running or quiz_panel != null:
		return
	if is_running:
		if game_mode:
			stop_game(true, false)
		else:
			return
	var items: Array = practice_offer.get("practice", [])
	if items.is_empty():
		return
	var error_name := str(practice_offer.get("name", ""))
	var count: int = _practice_counts.get(error_name, 0)
	_practice_counts[error_name] = count + 1
	if practice_panel != null:
		practice_panel.queue_free()
	practice_panel = PracticePanel.new()
	var selected_item: Dictionary = items[count % items.size()]
	practice_panel.setup(practice_offer, selected_item, build_highlighter(item_config(config, selected_item)))
	practice_panel.apply_font_sizes(ui_scale, code_font_size)
	practice_panel.closed.connect(_on_practice_closed)
	add_child(practice_panel)
	practice_offer = {}
	_update_help_buttons()
	_set_background_locked(true)


func _on_practice_closed(result: Dictionary = {}) -> void:
	if practice_panel == null:
		return
	var final_result: Dictionary = result.duplicate(true)
	if final_result.is_empty() and practice_panel != null:
		final_result = practice_panel.get_result()
	if str(final_result.get("practice_id", "")) == "" and practice_panel != null:
		var pid: String = str(practice_panel.item.get("id", ""))
		if pid != "":
			final_result["practice_id"] = pid
	last_practice_result = final_result
	if practice_panel != null:
		practice_panel.queue_free()
		practice_panel = null
	if quiz_panel == null:
		_set_background_locked(false)
	practice_finished.emit(final_result)
	editor.grab_focus()


## レッスンの理解度クイズを開く。
func open_quiz(rng: RandomNumberGenerator = null) -> void:
	if not has_lesson() or _is_one_shot_running or practice_panel != null or quiz_panel != null:
		return
	if is_running:
		if game_mode:
			stop_game(true, false)
		else:
			return
	var task_ok: bool = bool(lesson_progress.get("task_passed", false))
	var shuffle_q: bool = int(lesson_progress.get("quiz_attempts", 0)) > 0
	quiz_panel = QuizPanel.new()
	quiz_panel.editor_config = config
	quiz_panel.setup(lesson, build_highlighter(item_config(config, {})), task_ok, shuffle_q, rng)
	quiz_panel.apply_font_sizes(ui_scale, code_font_size)
	quiz_panel.session_completed.connect(_on_quiz_session_completed)
	quiz_panel.quiz_finished.connect(_on_quiz_closed)
	add_child(quiz_panel)
	_set_background_locked(true)


## 直近の quiz_finished 発火対象が、すでに quiz_session_completed で記録通知済みか返す。
func was_last_quiz_recorded() -> bool:
	return _last_quiz_already_recorded


func _on_quiz_session_completed(result: Dictionary) -> void:
	var final_result: Dictionary = result.duplicate(true)
	last_quiz_result = final_result
	if (quiz_session_completed.get_connections().is_empty()
			and quiz_finished.get_connections().is_empty()
			and bool(final_result.get("completed", false))):
		_apply_local_quiz_progress(final_result)
	quiz_session_completed.emit(final_result)


func _on_quiz_closed(result: Dictionary) -> void:
	var final_result: Dictionary = result.duplicate(true)
	var already_recorded: bool = quiz_panel != null and quiz_panel.is_session_recorded()
	last_quiz_result = final_result
	if quiz_panel != null:
		quiz_panel.queue_free()
		quiz_panel = null
	if practice_panel == null:
		_set_background_locked(false)
	if (not already_recorded
			and quiz_finished.get_connections().is_empty()
			and bool(final_result.get("completed", false))):
		_apply_local_quiz_progress(final_result)
	_last_quiz_already_recorded = already_recorded
	quiz_finished.emit(final_result)
	_last_quiz_already_recorded = false
	if bool(final_result.get("completed", false)):
		if bool(final_result.get("passed", false)) and bool(lesson_progress.get("cleared", false)):
			status_label.text = "レッスンクリア！課題と理解度クイズの両方に合格しました"
		elif bool(final_result.get("passed", false)):
			status_label.text = "理解度クイズに合格しました（あとは「採点」に合格するとレッスンクリアです）"
		else:
			status_label.text = "理解度クイズが終わりました（全問1回で正解すると合格です）"
	editor.grab_focus()


func _apply_local_quiz_progress(final_result: Dictionary) -> void:
	var local_status: Dictionary = lesson_progress.duplicate(true)
	local_status["quiz_attempts"] = int(local_status.get("quiz_attempts", 0)) + 1
	if bool(final_result.get("passed", false)):
		local_status["quiz_passed"] = true
	local_status["cleared"] = bool(local_status.get("task_passed", false)) and bool(local_status.get("quiz_passed", false))
	set_lesson_progress(local_status)


## 合格しなかったテストの説明（期待した結果と実際の結果）。
static func describe_case(case: Dictionary) -> PackedStringArray:
	var lines := PackedStringArray()
	var kind: String = str(case.get("kind", ""))
	if kind == "call":
		lines.append("呼び出し：" + str(case.get("call", "")))
	var error: Variant = case.get("error")
	if error is Dictionary:
		lines.append("エラー：%s %s" % [str(error.get("name", "")), str(error.get("message", ""))])
		return lines
	if bool(case.get("hidden", false)):
		lines.append("（このテストの答えは非公開です）")
		return lines
	if kind == "page":
		for problem: String in str(case.get("actual", "")).split("\n", false):
			lines.append("・" + problem)
		return lines
	if kind == "sim":
		var req_var: Variant = case.get("require")
		if req_var is Dictionary:
			var req: Dictionary = req_var
			var req_parts: PackedStringArray = PackedStringArray()
			if bool(req.get("no_collision", false)):
				req_parts.append("衝突しないこと")
			if bool(req.get("no_capture", false)):
				req_parts.append("ドローンに捕まらないこと")
			if bool(req.get("escaped", false)):
				req_parts.append("コアを全部集めて脱出すること")
			if req.has("min_cores"):
				req_parts.append("コア %d 個以上" % int(req["min_cores"]))
			if req.has("min_energy_left"):
				req_parts.append("エネルギーを %d 以上残すこと" % int(req["min_energy_left"]))
			if req.has("min_ticks_survived") and req.get("min_ticks_survived") != null:
				req_parts.append("%d ティック以上生存" % int(req.get("min_ticks_survived", 0)))
			if req.has("min_targets") and req.get("min_targets") != null:
				req_parts.append("目標 %d 個以上" % int(req.get("min_targets", 0)))
			if req.has("min_score") and req.get("min_score") != null:
				req_parts.append("スコア %d 以上" % int(req.get("min_score", 0)))
			if not req_parts.is_empty():
				lines.append("期待した条件：" + " / ".join(req_parts))
		var act_var: Variant = case.get("actual")
		if act_var is Dictionary:
			var act: Dictionary = act_var
			var act_parts: PackedStringArray = PackedStringArray()
			if act.has("ticks") and act.get("ticks") != null:
				act_parts.append("%d ティック" % int(act.get("ticks", 0)))
			if act.has("targets") and act.get("targets") != null:
				act_parts.append("目標 %d 個" % int(act.get("targets", 0)))
			if act.has("cores"):
				act_parts.append("コア %d 個" % int(act["cores"]))
			if act.has("energy"):
				act_parts.append("残りエネルギー %d" % int(act["energy"]))
			if act.has("score") and act.get("score") != null:
				act_parts.append("スコア %d" % int(act.get("score", 0)))
			var reason_var: Variant = act.get("end_reason")
			var reason_str: String = str(reason_var) if reason_var != null else ""
			var reason_label: String = (
				GridGame.describe_end_reason(reason_str)
				if reason_str != ""
				else "完走"
			)
			act_parts.append("終了：" + reason_label)
			lines.append("実際の結果：" + " / ".join(act_parts))
		return lines
	var expected: String = str(case.get("expected", ""))
	var actual: String = str(case.get("actual", ""))
	if kind == "call":
		var expect_in_var: Variant = case.get("expect_in")
		var expect_in_text: String = str(expect_in_var) if expect_in_var != null else ""
		if expect_in_text != "":
			lines.append("期待した値（いずれか）：" + expect_in_text)
		else:
			lines.append("期待した値：" + expected)
		lines.append("返した値：" + actual)
	else:
		lines.append("期待した出力：" + (expected.strip_edges(false, true).replace("\n", " ⏎ ") if expected != "" else "（なし）"))
		lines.append("実際の出力：" + (actual.strip_edges(false, true).replace("\n", " ⏎ ") if actual != "" else "（なし）"))
	return lines


## 1 から数えた行番号の行に色を付けて、カーソルを移す。
func mark_error_line(line_number: int, is_warning: bool = false) -> void:
	clear_error_line()
	var index := line_number - 1
	if index < 0 or index >= editor.get_line_count():
		return
	editor.set_line_background_color(index, WARNING_LINE_COLOR if is_warning else ERROR_LINE_COLOR)
	if not is_warning:  # 警告は毎回出ることがあるので、書いている場所を動かさない
		editor.set_caret_line(index)
	error_line = index


func clear_error_line() -> void:
	if error_line >= 0 and error_line < editor.get_line_count():
		editor.set_line_background_color(error_line, Color(0, 0, 0, 0))
	error_line = -1


# --- ゲーム実行（段階5）-----------------------------------------------------

## ゲームモードで常駐セッションを起動し、ゲームループを開始する。
func start_game(start_paused: bool = false) -> void:
	if not game_mode or _is_one_shot_running or practice_panel != null or quiz_panel != null or game == null or game_session == null:
		return
	if is_running or game_session.is_active():
		stop_game(false, false)

	save_code()
	clear_error_line()

	var seed_value: int = game_panel.get_seed_value() if game_panel != null else game.default_seed
	game.reset(seed_value)
	is_running = true
	is_game_paused = start_paused
	_game_step_pending = start_paused
	_tick_seq = 0
	_tick_accum_msec = 0.0
	_last_tick_state = {}
	_game_succeeded_ticks = 0

	hint_button.disabled = true
	answer_button.disabled = true
	practice_button.disabled = true
	output_box.text = ""
	error_view.clear()
	status_label.text = "▶ ゲームを起動中…"
	if game_panel != null:
		game_panel.set_controls_locked(true)
		game_panel.refresh("", is_game_paused)
		if game_panel.canvas != null and game_panel.canvas.is_inside_tree():
			game_panel.canvas.grab_focus()
	_update_game_buttons()

	var timing_var: Variant = genre_config.get("timing", {})
	var timing: Dictionary = timing_var if timing_var is Dictionary else {}
	var opts: Dictionary = {
		"runner": _runner_name(),
		"entry": str(genre_config.get("entry_function", "update")),
		"init_timeout": float(timing.get("init_timeout_sec", 2.0)),
		"tick_timeout": float(timing.get("tick_timeout_sec", 0.2)),
		"session_timeout": float(timing.get("session_timeout_sec", 300.0)),
		"cpu_limit": float(timing.get("cpu_limit_sec", 30.0)),
		"memory_bytes": int(timing.get("memory_limit_mb", 256)) * 1024 * 1024,
	}
	var actions_var: Variant = genre_config.get("actions")
	if actions_var is Array:
		var actions_arr: Array = actions_var
		if not actions_arr.is_empty():
			opts["actions"] = actions_arr
	game_session.start(editor.text, opts)


func toggle_pause_game() -> void:
	if not game_mode or not is_running or _is_one_shot_running:
		return
	is_game_paused = not is_game_paused
	_game_step_pending = false
	status_label.text = "Ⅱ 一時停止中（1ステップで進めます）" if is_game_paused else "▶ ゲーム実行中…"
	if game_panel != null:
		game_panel.refresh("", is_game_paused)
	if not is_game_paused and game_panel != null and game_panel.canvas != null and game_panel.canvas.is_inside_tree():
		game_panel.canvas.grab_focus()
	_update_game_buttons()


## 一時停止中に 1 ティックだけ進める。未起動なら一時停止状態で起動して 1 ティック進める。
func step_game() -> void:
	if not game_mode or _is_one_shot_running or practice_panel != null or quiz_panel != null or game == null or game_session == null:
		return
	if not is_running:
		start_game(true)
		return
	is_game_paused = true
	_game_step_pending = true
	if game_session.is_ready():
		status_label.text = "Ⅱ 一時停止中（1ステップで進めます）"
		if game_panel != null:
			game_panel.refresh("", true)
	_update_game_buttons()
	if game_session.is_ready() and not game_session.is_in_flight() and not game.is_finished():
		_game_step_pending = false
		_send_next_tick()


func stop_game(update_ui: bool = true, force_kill: bool = false) -> void:
	var was_running: bool = is_running
	is_running = false
	is_game_paused = false
	_game_step_pending = false
	if game_session != null:
		game_session.stop(force_kill)
	if update_ui and game_mode:
		if was_running and game != null and game.status in ["ready", "running"]:
			game.status = "stopped"
			game.end_reason = "stopped"
		if game_panel != null:
			game_panel.set_controls_locked(false)
			game_panel.refresh("")
		if was_running:
			status_label.text = "■ ゲームを停止しました"
		_update_game_buttons()
		if not current_error.is_empty():
			_render_error()
		else:
			_update_help_buttons()
	if was_running:
		game_stopped.emit("stopped")


## 見本コード（sample）をエディタへ読み込む。レッスン中はカンニング防止のため無効。
## 現在のコードが初期コードから変更されている場合は、上書き確認ダイアログを出す。
func load_sample_code(force: bool = false) -> void:
	if not game_mode or has_lesson() or _is_one_shot_running or _content_db == null or practice_panel != null or quiz_panel != null or sample_confirm_dialog != null:
		return
	var sample_code: String = _content_db.get_genre_template(
		str(genre.get("id", "")), str(language.get("id", "")), "sample"
	)
	if sample_code == "":
		status_label.text = "▲ 見本コードが見つかりませんでした"
		return
	var current_text: String = editor.text
	var needs_confirm: bool = (
		not force
		and current_text.strip_edges() != ""
		and current_text != _initial_starter_code
		and current_text != sample_code
	)
	if needs_confirm:
		_open_sample_confirm_dialog(sample_code)
		return
	_apply_sample_code(sample_code)


func confirm_load_sample() -> void:
	var sample_code: String = _pending_sample_code
	_close_sample_confirm_dialog()
	if sample_code != "":
		_apply_sample_code(sample_code)
	if is_inside_tree() and editor != null:
		editor.grab_focus()


func cancel_load_sample() -> void:
	_close_sample_confirm_dialog()
	if is_inside_tree() and editor != null:
		editor.grab_focus()


func _apply_sample_code(sample_code: String) -> void:
	if is_running:
		stop_game(true, false)
	editor.text = sample_code
	_autosave_idle_sec = 0.0
	_refresh_dirty()
	clear_error_line()
	status_label.text = "✓ 見本コードを読み込みました（「ゲーム開始」で動かせます）"


func _open_sample_confirm_dialog(sample_code: String) -> void:
	_pending_sample_code = sample_code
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
	var vp: Viewport = get_viewport()
	var panel_w: float = clampf(vp.get_visible_rect().size.x - 48.0, 320.0, 520.0) if vp != null and vp.get_visible_rect().size.x > 0.0 else 520.0
	panel.custom_minimum_size = Vector2(panel_w, 0.0)
	panel.add_theme_stylebox_override("panel", SFTheme.box(Color(SFTheme.PANEL, 0.96), SFTheme.WARN, 2))
	center.add_child(panel)

	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 14)
	panel.add_child(col)

	var heading := Label.new()
	heading.text = "▲ 見本コードで上書きしますか？"
	heading.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	heading.add_theme_font_size_override("font_size", SFTheme.scaled_size(20, ui_scale))
	heading.add_theme_color_override("font_color", SFTheme.WARN)
	col.add_child(heading)

	var body := Label.new()
	body.text = "いま書いているコードが、見本コードに置き換わります。\n元に戻せないため、必要なら先にコピーしておいてください。"
	body.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	body.add_theme_color_override("font_color", SFTheme.TEXT)
	col.add_child(body)

	var btn_row := HFlowContainer.new()
	btn_row.add_theme_constant_override("h_separation", 12)
	btn_row.add_theme_constant_override("v_separation", 8)
	col.add_child(btn_row)

	sample_confirm_button = _button("上書きして読み込む", confirm_load_sample)
	sample_confirm_button.custom_minimum_size = Vector2(180, 42)
	btn_row.add_child(sample_confirm_button)

	sample_cancel_button = _button("キャンセル", cancel_load_sample)
	sample_cancel_button.custom_minimum_size = Vector2(160, 42)
	btn_row.add_child(sample_cancel_button)

	sample_confirm_dialog = overlay
	add_child(overlay)
	if is_inside_tree():
		sample_cancel_button.grab_focus()


func _close_sample_confirm_dialog() -> void:
	_pending_sample_code = ""
	if sample_confirm_dialog != null:
		sample_confirm_dialog.queue_free()
		sample_confirm_dialog = null
	sample_confirm_button = null
	sample_cancel_button = null
	if practice_panel == null and quiz_panel == null and freedev_panel == null:
		_set_background_locked(false)


func _send_next_tick() -> bool:
	if not is_running or game == null or game_session == null or game.is_finished():
		return false
	if not game_session.is_ready() or game_session.is_in_flight():
		return false
	var input_val: Variant = game.consume_input()
	var state_dict: Dictionary = game.build_state(input_val)
	if not game_session.send_tick(_tick_seq, state_dict):
		if input_val is String and str(input_val) != "":
			game.input_queue.push_front(str(input_val))
			if game.input_queue.size() > GridGame.MAX_INPUT_QUEUE:
				game.input_queue.resize(GridGame.MAX_INPUT_QUEUE)
		return false
	_last_tick_state = state_dict
	return true


func _on_game_session_started(response: Dictionary) -> void:
	if not game_mode or not is_running or _is_one_shot_running:
		return
	last_result = response
	_append_game_io(response)
	if not bool(response.get("ok", false)):
		is_running = false
		is_game_paused = false
		_game_step_pending = false
		if game != null:
			game.status = "error"
			game.end_reason = "error"
		if game_session != null:
			game_session.stop(false)
		var err_var: Variant = response.get("error")
		var err_dict: Dictionary = err_var if err_var is Dictionary else RunnerClient.error_result(
			"crash", "RunnerCrash", "ゲームの起動に失敗しました。").error
		if game_panel != null:
			game_panel.set_controls_locked(false)
			game_panel.refresh("エラーで停止（起動時）")
		show_error(err_dict)
		status_label.text = "▲ ゲームの起動でエラーが起きました"
		_update_game_buttons()
		game_started.emit(response)
		run_finished.emit(response)
		return

	if game != null:
		game.status = "running"
	status_label.text = "Ⅱ 一時停止中（1ステップで進めます）" if is_game_paused else "▶ ゲーム実行中…"
	if game_panel != null:
		game_panel.refresh("", is_game_paused)
	_update_game_buttons()
	game_started.emit(response)
	if not is_game_paused:
		_tick_accum_msec = 0.0
		_send_next_tick()
	elif _game_step_pending:
		_game_step_pending = false
		_send_next_tick()


func _on_game_tick_received(response: Dictionary) -> void:
	if not game_mode or not is_running or _is_one_shot_running:
		return
	if str(response.get("op", "")) != "tick":
		return
	var resp_seq_var: Variant = response.get("seq")
	if not (resp_seq_var is int or resp_seq_var is float) or float(resp_seq_var) != float(_tick_seq):
		return
	last_result = response
	_append_game_io(response)
	if not bool(response.get("ok", false)):
		var failed_tick: int = int(response.get("seq", _tick_seq))
		is_running = false
		is_game_paused = false
		_game_step_pending = false
		if game != null:
			game.status = "error"
			game.end_reason = "error"
		if game_session != null:
			game_session.stop(false)
		var summary: String = game.summarize_state(_last_tick_state) if game != null else ""
		if summary != "":
			_append_game_output(summary + "\n")
		var err_var: Variant = response.get("error")
		var err_dict: Dictionary = err_var if err_var is Dictionary else RunnerClient.error_result(
			"crash", "RunnerCrash", "ティック実行でエラーが起きました。").error
		if game_panel != null:
			game_panel.set_controls_locked(false)
			game_panel.refresh("エラーで停止（%d ティック目）" % failed_tick)
		show_error(err_dict)
		status_label.text = "▲ エラーで止まりました（%d ティック目）" % failed_tick
		_update_game_buttons()
		game_tick_processed.emit(response)
		run_finished.emit(response)
		return

	_game_succeeded_ticks += 1
	if _game_succeeded_ticks == 1:
		show_no_error()

	var action_str: String = str(response.get("action", ""))
	if game is FreeDevGame:
		var freedev_game: FreeDevGame = game
		freedev_game.drone_actions = FreeDevGame.as_dict(response.get("drone_actions"))
	if game != null:
		game.step(action_str)
	_tick_seq += 1
	_tick_accum_msec = 0.0
	if game_panel != null:
		game_panel.refresh("", is_game_paused)
	game_tick_processed.emit(response)

	if game != null and game.is_finished():
		_finish_game_normal()


func _on_game_session_closed(reason: String) -> void:
	if not game_mode or not is_running or _is_one_shot_running:
		return
	is_running = false
	is_game_paused = false
	_game_step_pending = false
	if game != null and game.status in ["ready", "running"]:
		game.status = "stopped"
		game.end_reason = "stopped"
	if game_panel != null:
		game_panel.set_controls_locked(false)
		game_panel.refresh("")
	status_label.text = "ゲームプロセスが終了しました（%s）" % reason
	_update_game_buttons()
	if not current_error.is_empty():
		_render_error()
	else:
		_update_help_buttons()
	game_stopped.emit(reason)


func _finish_game_normal() -> void:
	is_running = false
	is_game_paused = false
	_game_step_pending = false
	if game_session != null:
		game_session.stop(false)
	if game_panel != null:
		game_panel.set_controls_locked(false)
		game_panel.refresh("")
	if game != null:
		if game.status == "clear":
			status_label.text = "★ クリア！ スコア %d（%d ティック）" % [game.score, game.tick]
		else:
			status_label.text = "■ ゲーム終了（%s）スコア %d（%d ティック）" % [
				game.end_reason_label(), game.score, game.tick
			]
	_update_game_buttons()
	_update_help_buttons()
	game_stopped.emit(game.end_reason if game != null else "")
	run_finished.emit(last_result)


func _append_game_io(response: Dictionary) -> void:
	var piece: String = str(response.get("stdout", "")) + str(response.get("stderr", ""))
	if bool(response.get("truncated", false)):
		piece += "\n…（出力が長いため省略しました）\n"
	if piece != "":
		_append_game_output(piece)


func _append_game_output(piece: String) -> void:
	if output_box == null:
		return
	var combined: String = output_box.text + piece
	if combined.length() > MAX_GAME_OUTPUT_CHARS:
		combined = combined.right(MAX_GAME_OUTPUT_CHARS)
	output_box.text = combined
	output_box.scroll_vertical = output_box.get_line_count()


func _update_game_buttons() -> void:
	if not game_mode:
		return
	var game_running: bool = is_running and not _is_one_shot_running
	if run_button != null:
		run_button.text = "最初から（F5）" if game_running else "ゲーム開始（F5）"
		run_button.disabled = _is_one_shot_running
	if pause_button != null:
		pause_button.disabled = not game_running
		pause_button.text = "再開" if is_game_paused else "一時停止"
	if step_button != null:
		step_button.disabled = _is_one_shot_running
	if stop_button != null:
		stop_button.disabled = not game_running
	if sample_button != null:
		sample_button.visible = not has_lesson()
		sample_button.disabled = has_lesson() or _is_one_shot_running


func _on_game_seed_changed(new_seed: int) -> void:
	if game != null and not is_running:
		game.reset(new_seed)
		if game_panel != null:
			game_panel.refresh("")


func _on_game_direction_input(dir_name: String) -> void:
	if game != null and is_running:
		game.queue_input(dir_name)


# --- 複数ファイル（ウェブ） ---------------------------------------------------

func is_multi_file() -> bool:
	return config.has("file_types")


## 今のファイルの種類の設定。1ファイルの言語では言語の設定そのもの。
func editor_config() -> Dictionary:
	if not is_multi_file():
		return config
	return config["file_types"].get(current_file.get_extension(), {})


## クイズや類似問題のコードの色分けに使う設定。code_lang（html / css / js）がなければ js。
static func item_config(cfg: Dictionary, item: Dictionary) -> Dictionary:
	if not cfg.has("file_types"):
		return cfg
	return cfg["file_types"].get(str(item.get("code_lang", "js")), {})


func _load_files() -> void:
	var starters: Dictionary = lesson.get("starter_files", config.get("starter_files", {}))
	files = starters.duplicate()
	files.merge(store.load_files(files.keys()), true)
	_saved_files = files.duplicate()
	_switching_file = true
	for file_name: Variant in files:
		file_tabs.add_tab(str(file_name))
	_switching_file = false
	current_file = str(files.keys()[0])
	_apply_code_config(editor)


## ファイルを切り替える。カーソルの位置はファイルごとに覚える。
func open_file(file_name: String) -> void:
	if _switching_file or not files.has(file_name) or file_name == current_file:
		return
	_switching_file = true
	clear_error_line()
	_caret_by_file[current_file] = Vector2i(editor.get_caret_column(), editor.get_caret_line())
	current_file = file_name
	_apply_code_config(editor)
	editor.text = str(files[file_name])
	editor.clear_undo_history()
	var caret: Vector2i = _caret_by_file.get(file_name, Vector2i.ZERO)
	editor.set_caret_line(caret.y)
	editor.set_caret_column(caret.x)
	file_tabs.current_tab = files.keys().find(file_name)
	_switching_file = false
	_update_caret_label()


func _refresh_tab_titles() -> void:
	if file_tabs == null:
		return
	for i: int in range(file_tabs.tab_count):
		var file_name: String = str(files.keys()[i])
		file_tabs.set_tab_title(i, ("● " if files[file_name] != _saved_files.get(file_name) else "") + file_name)


## 保存して、既定のブラウザーで開く。2回目からは、開いたページを読み込み直すと新しくなる。
func open_preview() -> void:
	if not is_multi_file() or not files.has("index.html") or not save_code():
		return
	if OS.has_feature("web"):  # ブラウザー版では、ゲームの上に重ねて出す（runners/browser/gc_runner.js）
		var bridge: JavaScriptObject = JavaScriptBridge.get_interface("gcRunner")
		if bridge != null:
			bridge.preview(JSON.stringify(files))
			status_label.text = "あなたのページを開きました"
		else:
			status_label.text = "▲ プレビューを表示できませんでした"
		return
	var first: bool = not preview.is_running()
	var folder: String = ProjectSettings.globalize_path("user://preview").path_join(
		str(lesson.get("id", "free")).validate_filename())
	if not preview.update(files, folder):
		status_label.text = "▲ " + preview.last_error
		return
	status_label.text = "ブラウザーで開きました。直した後は、もう一度押すと新しいページを開きます" if first else "新しい内容で開きました"
	if DisplayServer.get_name() != "headless":
		OS.shell_open(preview.url)


# --- 保存 -------------------------------------------------------------------

func save_code() -> bool:
	if is_multi_file():
		if not store.save_files(files):
			status_label.text = "保存できませんでした：" + store.last_error
			return false
		_saved_files = files.duplicate()
		_autosave_failed = false
		_refresh_dirty()
		return true
	if store.save_code(editor.text):
		_saved_text = editor.text
		_autosave_failed = false
		_refresh_dirty()
		return true
	status_label.text = "保存できませんでした：" + store.last_error
	return false


func _refresh_dirty() -> void:
	is_dirty = files != _saved_files if is_multi_file() else editor.text != _saved_text
	if not is_dirty:
		_autosave_sec = 0.0
		_autosave_idle_sec = 0.0
	_refresh_tab_titles()
	save_label.text = "● 未保存" if is_dirty else "✓ 保存済み"
	save_label.add_theme_color_override("font_color", SFTheme.WARN if is_dirty else SFTheme.MUTED)


# --- 補完 -------------------------------------------------------------------

## カーソルの直前にある単語（文字列やコメントの中なら空）。
func current_word_prefix() -> String:
	var line := editor.get_caret_line()
	var column := editor.get_caret_column()
	if editor.is_in_string(line, column) != -1 or editor.is_in_comment(line, column) != -1:
		return ""
	var found := _word_before_caret.search(editor.get_line(line).substr(0, column))
	return found.get_string() if found != null else ""


## prefix で始まる補完候補。[{text, kind}] をキーワード → 組み込み → モジュール → コード中の名前の順で返す。
func completion_candidates(prefix: String) -> Array[Dictionary]:
	var cfg: Dictionary = editor_config()
	var groups := [
		[cfg.get("keywords", []) + cfg.get("soft_keywords", []), CodeEdit.KIND_PLAIN_TEXT],
		[cfg.get("builtins", []), CodeEdit.KIND_FUNCTION],
		[cfg.get("modules", []), CodeEdit.KIND_CLASS],
		[_identifiers_in_code(), CodeEdit.KIND_VARIABLE],
	]
	var seen := {}
	var result: Array[Dictionary] = []
	for group in groups:
		for word in group[0]:
			var text := str(word)
			if text == prefix or text.length() < 2 or seen.has(text) or not text.begins_with(prefix):
				continue
			seen[text] = true
			result.append({"text": text, "kind": group[1]})
	return result


func _identifiers_in_code() -> Array:
	var names := {}
	for found in _identifier.search_all(editor.text):
		names[found.get_string()] = true
	return names.keys()


func _on_completion_requested() -> void:
	var colors := {
		CodeEdit.KIND_PLAIN_TEXT: SFTheme.CODE_KEYWORD,
		CodeEdit.KIND_FUNCTION: SFTheme.CODE_BUILTIN,
		CodeEdit.KIND_CLASS: SFTheme.CODE_FUNCTION,
		CodeEdit.KIND_VARIABLE: SFTheme.TEXT,
	}
	for candidate in completion_candidates(current_word_prefix()):
		editor.add_code_completion_option(candidate.kind, candidate.text, candidate.text, colors[candidate.kind])
	editor.update_code_completion_options(false)


func _on_text_changed() -> void:
	if _switching_file:
		return
	if is_multi_file():
		files[current_file] = editor.text
	_autosave_idle_sec = 0.0
	_refresh_dirty()
	clear_error_line()
	if current_word_prefix().length() >= MIN_COMPLETION_CHARS:
		editor.request_code_completion()


func _update_caret_label() -> void:
	caret_label.text = "%d 行・%d 文字目" % [editor.get_caret_line() + 1, editor.get_caret_column() + 1]


# --- 画面づくり -------------------------------------------------------------

func _build_ui() -> void:
	var margin := MarginContainer.new()
	_content_root = margin
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	for edge in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + edge, 16)
	add_child(margin)
	var root := VBoxContainer.new()
	root.add_theme_constant_override("separation", 10)
	margin.add_child(root)

	var bar := HFlowContainer.new()
	_toolbar = bar
	bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bar.add_theme_constant_override("h_separation", 6 if (game_mode and has_lesson()) else 8)
	bar.add_theme_constant_override("v_separation", 6)
	root.add_child(bar)
	var title := Label.new()
	_title_label = title
	if game_mode:
		# ボタンが多いので短くする（長いと2段に折り返し、下の欄が狭くなる）
		title.text = "%s（ゲーム）" % language.get("name", "")
	else:
		title.text = "%s × %s" % [language.get("name", ""), genre.get("name", "")]
	if is_freedev():
		title.text = str(freedev_project["title"])
	title.add_theme_font_size_override("font_size", SFTheme.scaled_size(22, ui_scale))
	title.add_theme_color_override("font_color", SFTheme.ACCENT)
	title.custom_minimum_size = Vector2(0, 40)
	title.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	bar.add_child(title)
	if game_mode:
		run_button = _button("ゲーム開始（F5）", func() -> void: start_game(false))
		bar.add_child(run_button)
		pause_button = _button("一時停止", toggle_pause_game)
		pause_button.disabled = true
		bar.add_child(pause_button)
		step_button = _button("1ステップ", step_game)
		bar.add_child(step_button)
		stop_button = _button("停止", func() -> void: stop_game(true, false))
		stop_button.disabled = true
		bar.add_child(stop_button)
		sample_button = _button("見本を読む", load_sample_code)
		sample_button.visible = not has_lesson()
		sample_button.disabled = has_lesson()
		bar.add_child(sample_button)
		if is_freedev():
			_add_freedev_buttons(bar)
	else:
		if bool(config.get("compile_button", false)):
			compile_button = _button("コンパイル（F7）", compile_code)
			compile_button.tooltip_text = "動かさずに、間違いがないかだけを調べます"
			bar.add_child(compile_button)
		run_button = _button("実行（F5）", run_code)
		bar.add_child(run_button)
		if is_multi_file():
			run_button.tooltip_text = "ファイルの誤りを調べ、console.log の結果を出します"
			preview_button = _button("ブラウザーで見る（F6）", open_preview)
			bar.add_child(preview_button)
	if has_lesson():
		grade_button = _button("採点", grade_code)
		bar.add_child(grade_button)
		if has_basic_task():
			task_switch_button = _button("", switch_task)
			bar.add_child(task_switch_button)
			_refresh_task_switch()
		quiz_button = _button("理解度クイズ", func() -> void: open_quiz())
		quiz_button.disabled = not _has_quiz_items()
		if quiz_button.disabled:
			quiz_button.tooltip_text = "このレッスンにはまだ理解度クイズがありません"
		bar.add_child(quiz_button)
	bar.add_child(_button("保存（Ctrl+S）", func() -> void: save_code()))
	bar.add_child(_button("戻る", _on_back_pressed))

	progress_notice_label = Label.new()
	progress_notice_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	progress_notice_label.add_theme_font_size_override("font_size", 15)
	progress_notice_label.add_theme_color_override("font_color", SFTheme.WARN)
	progress_notice_label.text = _pending_progress_notice
	progress_notice_label.visible = _pending_progress_notice != ""
	root.add_child(progress_notice_label)

	var split := HSplitContainer.new()
	split.size_flags_vertical = Control.SIZE_EXPAND_FILL
	if has_lesson():
		var outer := HSplitContainer.new()
		outer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		outer.size_flags_vertical = Control.SIZE_EXPAND_FILL
		root.add_child(outer)
		_lesson_panel = _build_lesson_panel()
		outer.add_child(_lesson_panel)
		split.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		split.size_flags_stretch_ratio = 2.6 if game_mode else 2.2
		outer.add_child(split)
	else:
		root.add_child(split)

	editor = _build_editor()
	editor.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	editor.size_flags_stretch_ratio = 1.4 if (game_mode and has_lesson()) else (1.3 if game_mode else 1.6)
	if is_multi_file():
		var editor_box := VBoxContainer.new()
		editor_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		editor_box.size_flags_stretch_ratio = editor.size_flags_stretch_ratio
		file_tabs = TabBar.new()
		file_tabs.focus_mode = Control.FOCUS_ALL
		file_tabs.tab_changed.connect(func(index: int) -> void: open_file(str(files.keys()[index])))
		editor_box.add_child(file_tabs)
		editor.size_flags_vertical = Control.SIZE_EXPAND_FILL
		editor_box.add_child(editor)
		split.add_child(editor_box)
	else:
		split.add_child(editor)

	# 文字を大きくしたり窓を小さくしたりしても、画面の下が切れずにスクロールで見られるようにする
	var side_scroll := ScrollContainer.new()
	side_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	side_scroll.follow_focus = true
	side_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	side_scroll.size_flags_stretch_ratio = 1.15 if (game_mode and has_lesson()) else (1.2 if game_mode else 1.0)
	split.add_child(side_scroll)
	var side_margin := MarginContainer.new()
	side_margin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	side_margin.size_flags_vertical = Control.SIZE_EXPAND_FILL
	side_margin.add_theme_constant_override("margin_right", 8)
	side_scroll.add_child(side_margin)
	var side := VBoxContainer.new()
	side.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	side.size_flags_vertical = Control.SIZE_EXPAND_FILL
	side.add_theme_constant_override("separation", 6)
	side_margin.add_child(side)

	if game_mode:
		game_panel = GamePanel.new()
		game_panel.size_flags_stretch_ratio = 2.0
		game_panel.setup(game, genre_config)
		game_panel.seed_changed.connect(_on_game_seed_changed)
		game_panel.direction_input.connect(_on_game_direction_input)
		side.add_child(game_panel)
	elif not is_multi_file():
		var stdin_label: String = str(config.get("stdin_label", ""))
		side.add_child(_caption(stdin_label if stdin_label != "" else DEFAULT_STDIN_LABEL))
		input_box = TextEdit.new()
		input_box.custom_minimum_size = Vector2(0, 72)
		input_box.add_theme_font_override("font", SFTheme.code_font())
		side.add_child(input_box)

	side.add_child(_caption("出力・ログ" if game_mode else ("console.log の結果" if is_multi_file() else "実行結果")))
	output_box = TextEdit.new()
	output_box.editable = false
	output_box.custom_minimum_size = Vector2(0, 56 if (game_mode and has_lesson()) else (72 if game_mode else 0))
	output_box.size_flags_vertical = Control.SIZE_EXPAND_FILL
	output_box.size_flags_stretch_ratio = 0.7 if game_mode else 1.0
	output_box.add_theme_font_override("font", SFTheme.code_font())
	side.add_child(output_box)

	side.add_child(_caption("エラー"))
	error_view = RichTextLabel.new()
	error_view.custom_minimum_size = Vector2(0, 96 if (game_mode and has_lesson()) else (120 if game_mode else 160))
	error_view.size_flags_vertical = Control.SIZE_EXPAND_FILL
	error_view.selection_enabled = true
	error_view.add_theme_stylebox_override("normal", SFTheme.box(Color(SFTheme.BG, 0.92), SFTheme.ACCENT_DIM))
	side.add_child(error_view)
	var help_bar := HFlowContainer.new()
	help_bar.add_theme_constant_override("h_separation", 8)
	side.add_child(help_bar)
	hint_button = _button("ヒントを見る", show_next_hint)
	help_bar.add_child(hint_button)
	answer_button = _button("原因と直し方を見る", show_answer)
	help_bar.add_child(answer_button)
	practice_button = _button("類似問題に挑戦", open_practice)
	help_bar.add_child(practice_button)
	hint_button.visible = false
	answer_button.visible = false
	practice_button.visible = false

	var status_bar := HBoxContainer.new()
	status_bar.add_theme_constant_override("separation", 16)
	root.add_child(status_bar)
	var status_hint: String = (
		"F5: 開始・F6: 一時停止・Shift+F5: 停止・Ctrl+S: 保存・F1: 操作一覧"
		if game_mode
		else ("F5: 実行・F6: ブラウザーで見る・Ctrl+S: 保存・Ctrl+Space: 補完・F1: 操作一覧" if is_multi_file()
		else ("F7: コンパイル・F5: 実行・Ctrl+S: 保存・Ctrl+Space: 補完・F1: 操作一覧" if compile_button != null
		else "F5: 実行・Ctrl+S: 保存・Ctrl+Space: 補完・F1: 操作一覧"))
	)
	status_label = _caption(status_hint)
	status_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	status_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	status_bar.add_child(status_label)
	save_label = _caption("")
	status_bar.add_child(save_label)
	caret_label = _caption("")
	status_bar.add_child(caret_label)


func _build_lesson_panel() -> Control:
	var panel := VBoxContainer.new()
	panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	panel.add_theme_constant_override("separation", 6)

	lesson_progress_box = PanelContainer.new()
	lesson_progress_box.add_theme_stylebox_override("panel", SFTheme.box(Color(SFTheme.PANEL, 0.92), SFTheme.ACCENT_DIM))
	panel.add_child(lesson_progress_box)
	var prog_col := VBoxContainer.new()
	prog_col.add_theme_constant_override("separation", 4)
	lesson_progress_box.add_child(prog_col)
	var prog_row := HBoxContainer.new()
	prog_row.add_theme_constant_override("separation", 16)
	prog_col.add_child(prog_row)
	task_status_label = Label.new()
	task_status_label.add_theme_font_size_override("font_size", 15)
	prog_row.add_child(task_status_label)
	quiz_status_label = Label.new()
	quiz_status_label.add_theme_font_size_override("font_size", 15)
	prog_row.add_child(quiz_status_label)
	clear_status_label = Label.new()
	clear_status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	clear_status_label.add_theme_font_size_override("font_size", 14)
	prog_col.add_child(clear_status_label)
	_refresh_lesson_progress_ui()

	lesson_view = RichTextLabel.new()
	lesson_view.size_flags_vertical = Control.SIZE_EXPAND_FILL
	lesson_view.size_flags_stretch_ratio = 2.0
	lesson_view.selection_enabled = true
	lesson_view.add_theme_stylebox_override("normal", SFTheme.box(Color(SFTheme.BG, 0.92), SFTheme.ACCENT_DIM))
	panel.add_child(lesson_view)
	panel.add_child(_caption("採点結果"))
	test_view = RichTextLabel.new()
	test_view.size_flags_vertical = Control.SIZE_EXPAND_FILL
	test_view.selection_enabled = true
	test_view.add_theme_stylebox_override("normal", SFTheme.box(Color(SFTheme.BG, 0.92), SFTheme.ACCENT_DIM))
	test_view.add_text("「採点」を押すと、課題のテストを実行します。")
	panel.add_child(test_view)
	render_lesson(lesson_view, lesson, ui_scale)
	return panel


func _refresh_lesson_progress_ui() -> void:
	if task_status_label == null or quiz_status_label == null or clear_status_label == null:
		return
	var task_ok: bool = bool(lesson_progress.get("task_passed", false))
	var quiz_ok: bool = bool(lesson_progress.get("quiz_passed", false))
	var cleared: bool = bool(lesson_progress.get("cleared", task_ok and quiz_ok))
	task_status_label.text = "課題：合格" if task_ok else "課題：未"
	task_status_label.add_theme_color_override("font_color", SFTheme.SUCCESS if task_ok else SFTheme.MUTED)
	quiz_status_label.text = "理解度：合格" if quiz_ok else "理解度：未"
	quiz_status_label.add_theme_color_override("font_color", SFTheme.SUCCESS if quiz_ok else SFTheme.MUTED)
	if cleared:
		clear_status_label.text = "★ レッスンクリア！（課題と理解度の両方に合格）"
		clear_status_label.add_theme_color_override("font_color", SFTheme.SUCCESS)
		if lesson_progress_box != null:
			lesson_progress_box.add_theme_stylebox_override("panel", SFTheme.box(Color(SFTheme.PANEL, 0.92), SFTheme.SUCCESS))
	elif task_ok:
		clear_status_label.text = "課題クリア！次は「理解度クイズ」で分かったか確かめよう。"
		clear_status_label.add_theme_color_override("font_color", SFTheme.WARN)
		if lesson_progress_box != null:
			lesson_progress_box.add_theme_stylebox_override("panel", SFTheme.box(Color(SFTheme.PANEL, 0.92), SFTheme.ACCENT_DIM))
	elif quiz_ok:
		clear_status_label.text = "理解度クリア！あとは「採点」に合格するとレッスンクリアです。"
		clear_status_label.add_theme_color_override("font_color", SFTheme.WARN)
		if lesson_progress_box != null:
			lesson_progress_box.add_theme_stylebox_override("panel", SFTheme.box(Color(SFTheme.PANEL, 0.92), SFTheme.ACCENT_DIM))
	else:
		clear_status_label.text = "「採点」と「理解度クイズ」の両方に合格するとレッスンクリアです。"
		clear_status_label.add_theme_color_override("font_color", SFTheme.MUTED)
		if lesson_progress_box != null:
			lesson_progress_box.add_theme_stylebox_override("panel", SFTheme.box(Color(SFTheme.PANEL, 0.92), SFTheme.ACCENT_DIM))


## レッスンの解説と課題を表示する。教材の文字は BBCode として解釈しない（push_* で組み立てる）。
static func render_lesson(view: RichTextLabel, data: Dictionary, p_ui_scale: float = 1.0) -> void:
	view.clear()
	var code_font := SFTheme.code_font()
	view.push_font_size(SFTheme.scaled_size(22, p_ui_scale))
	view.push_color(SFTheme.ACCENT)
	view.add_text(str(data.get("title", "")))
	view.pop()
	view.pop()
	var concepts: Array = data.get("concepts", [])
	if not concepts.is_empty():
		view.push_color(SFTheme.MUTED)
		view.add_text("\n学ぶこと：" + "、".join(PackedStringArray(concepts)))
		view.pop()
	if data.get("review", {}).get("status") != "reviewed":
		view.push_color(SFTheme.WARN)
		view.add_text("\n※ この解説はまだ人の確認を受けていません。コード例の結果は実際に動かして確かめてあります。")
		view.pop()
	for section in data.get("sections", []):
		view.add_text("\n\n")
		if section.get("type") == "text":
			view.add_text(str(section.get("body", "")))
			continue
		_add_code_block(view, code_font, str(section.get("code", "")).strip_edges(false, true), SFTheme.TEXT)
		if section.has("stdin"):
			view.push_color(SFTheme.MUTED)
			view.add_text("\n▶ 入力")
			view.pop()
			_add_code_block(view, code_font, str(section.stdin).strip_edges(false, true), SFTheme.MUTED)
		if section.has("output"):
			view.push_color(SFTheme.MUTED)
			view.add_text("\n▶ 実行結果")
			view.pop()
			_add_code_block(view, code_font, str(section.output).strip_edges(false, true), SFTheme.CODE_STRING)
		elif section.has("warning"):
			view.push_color(SFTheme.WARN)
			view.add_text("\n▶ 警告：%s（%d 行目）" % [str(section.warning), int(section.get("warning_line", 0))])
			view.pop()
		elif section.has("error"):
			view.push_color(SFTheme.ERROR)
			var where := "（%d 行目）" % int(section.error_line) if section.has("error_line") else ""
			view.add_text("\n▶ エラー：%s%s" % [str(section.error), where])
			view.pop()
	var has_basic: bool = data.get("basic_task") is Dictionary
	for key: String in ["basic_task", "task"]:
		var task: Dictionary = data[key] if data.get(key) is Dictionary else {}
		if task.is_empty():
			continue
		view.add_text("\n\n")
		view.push_font_size(SFTheme.scaled_size(20, p_ui_scale))
		view.push_color(SFTheme.ACCENT)
		view.add_text("■ 課題" if not has_basic else ("■ 基本課題（練習）" if key == "basic_task" else "■ 応用課題（合格が記録されます）"))
		view.pop()
		view.pop()
		view.add_text("\n" + str(task.get("prompt", "")))


static func _add_code_block(view: RichTextLabel, font: Font, text: String, color: Color) -> void:
	view.add_text("\n")
	view.push_font(font)
	view.push_bgcolor(Color(SFTheme.PANEL, 0.95))
	view.push_color(color)
	view.add_text(text)
	view.pop()
	view.pop()
	view.pop()


func _build_editor() -> CodeEdit:
	var code_edit := CodeEdit.new()
	code_edit.add_theme_font_override("font", SFTheme.code_font())
	code_edit.add_theme_font_size_override("font_size", 18)
	code_edit.gutters_draw_line_numbers = true
	code_edit.highlight_current_line = true
	code_edit.highlight_all_occurrences = true
	code_edit.indent_automatic = true
	_apply_code_config(code_edit)
	code_edit.code_completion_requested.connect(_on_completion_requested)
	code_edit.text_changed.connect(_on_text_changed)
	code_edit.caret_changed.connect(_update_caret_label)
	return code_edit


## 色分け・字下げ・補完の単位を、今のファイルの種類に合わせる。
func _apply_code_config(code_edit: CodeEdit) -> void:
	var cfg: Dictionary = editor_config()
	var word_chars: String = str(cfg.get("word_chars", "A-Za-z0-9_"))
	_word_before_caret = RegEx.create_from_string("[A-Za-z_][%s]*$" % word_chars)
	_identifier = RegEx.create_from_string("[A-Za-z_][%s]*" % word_chars)
	code_edit.indent_use_spaces = bool(cfg.get("indent_use_spaces", true))
	code_edit.indent_size = int(cfg.get("indent_size", 4))
	code_edit.indent_automatic_prefixes = PackedStringArray(cfg.get("indent_prefixes", []))
	code_edit.auto_brace_completion_enabled = true
	code_edit.auto_brace_completion_highlight_matching = true
	code_edit.code_completion_enabled = true

	code_edit.clear_comment_delimiters()
	for comment: Variant in cfg.get("comments", []):
		if comment is Dictionary:
			code_edit.add_comment_delimiter(str(comment["start"]), str(comment["end"]), false)
		else:
			code_edit.add_comment_delimiter(str(comment), "", true)
	code_edit.clear_string_delimiters()
	for region in cfg.get("strings", []):
		code_edit.add_string_delimiter(str(region.start), str(region.end), bool(region.get("line_only", false)))
	code_edit.syntax_highlighter = build_highlighter(cfg)


static func build_highlighter(cfg: Dictionary) -> CodeHighlighter:
	var highlighter := CodeHighlighter.new()
	highlighter.number_color = SFTheme.CODE_NUMBER
	highlighter.symbol_color = SFTheme.CODE_SYMBOL
	highlighter.function_color = SFTheme.CODE_FUNCTION
	highlighter.member_variable_color = SFTheme.TEXT
	for word in cfg.get("keywords", []):
		highlighter.add_keyword_color(str(word), SFTheme.CODE_KEYWORD)
	for word in cfg.get("builtins", []):
		if not highlighter.has_keyword_color(str(word)):
			highlighter.add_keyword_color(str(word), SFTheme.CODE_BUILTIN)
	for comment: Variant in cfg.get("comments", []):
		if comment is Dictionary:
			highlighter.add_color_region(str(comment["start"]), str(comment["end"]), SFTheme.CODE_COMMENT, false)
		else:
			highlighter.add_color_region(str(comment), "", SFTheme.CODE_COMMENT, true)
	for mark: Variant in cfg.get("directives", []):  # #include など、行の終わりまで
		highlighter.add_color_region(str(mark), "", SFTheme.CODE_KEYWORD, true)
	# CodeHighlighter の「行の中だけ」は、閉じた後も行の終わりまで色を付けてしまうので、ここでは使わない
	for region in cfg.get("strings", []):
		highlighter.add_color_region(str(region.start), str(region.end), SFTheme.CODE_STRING, false)
	return highlighter


func _set_background_locked(locked: bool) -> void:
	if _content_root == null:
		return
	if locked:
		if _bg_locked:
			return
		_bg_locked = true
		_saved_focus_controls.clear()
		_saved_focus_modes.clear()
		_saved_buttons.clear()
		_saved_button_disabled.clear()
		for node_var: Variant in _content_root.find_children("*", "Control", true, false):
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


func _on_back_pressed() -> void:
	_close_sample_confirm_dialog()
	if game_session != null:
		stop_game(false, true)
	if is_dirty:
		save_code()
	back_requested.emit()


func _caption(text: String) -> Label:
	var label := Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", SFTheme.scaled_size(14, ui_scale))
	label.add_theme_color_override("font_color", SFTheme.MUTED)
	_caption_labels.append(label)
	return label


func _button(text: String, action: Callable) -> Button:
	var button := Button.new()
	button.text = text
	button.custom_minimum_size = Vector2(0, 40)
	button.pressed.connect(action)
	return button
