class_name ReviewPanel
extends Control
## 復習セッションの画面（段階6）。
## レッスンの理解度クイズ（QuizPanel 再利用）と、エラーの類似問題（PracticePanel 再利用）を
## 1つのセッションに混ぜて出題し、結果を ProgressStore へ反映する。

signal review_finished(result: Dictionary)

const STAGE_EMPTY := "empty"
const STAGE_ACTIVE := "active"
const STAGE_SUMMARY := "summary"

var progress_store: ProgressStore = null
var content: ContentDB = null
var language_id: String = ""
var genre_id: String = ""
var session_limit: int = ReviewScheduler.DEFAULT_LIMIT

var stage: String = STAGE_EMPTY
var mode: String = "due"  # "due"（期限到来）または "self_study"（自主復習）
var queue: Array[Dictionary] = []
var current_index: int = 0
var completed_count: int = 0
var first_try_count: int = 0
var retried_count: int = 0
var revealed_count: int = 0
var last_save_error: String = ""

var active_quiz_panel: QuizPanel = null
var active_practice_panel: PracticePanel = null

var header_bar: PanelContainer
var header_progress_label: Label
var header_source_label: Label
var header_score_label: Label
var save_notice_label: Label
var abort_button: Button
var empty_label: Label
var self_study_button: Button
var close_button: Button
var summary_label: Label
var continue_button: Button
var finish_button: Button

var _highlighter: SyntaxHighlighter = null
var _rng: RandomNumberGenerator = null
var _built: bool = false
var _emitted_finished: bool = false
var _current_card_recorded: bool = false

var _backdrop: ColorRect
var _active_layout: VBoxContainer
var _host_container: Control
var _empty_view: Control
var _summary_view: Control
var _ui_scale: float = 1.0
var _code_font_size: int = SettingsStore.DEFAULT_CODE_FONT_SIZE


## 復習セッションを初期化する。add_child の前に呼ぶ。
func setup(
	p_progress_store: ProgressStore,
	p_content: ContentDB,
	p_language_id: String,
	p_genre_id: String,
	p_limit: int = ReviewScheduler.DEFAULT_LIMIT,
	highlighter: SyntaxHighlighter = null,
	p_rng: RandomNumberGenerator = null
) -> void:
	progress_store = p_progress_store
	content = p_content
	language_id = p_language_id
	genre_id = p_genre_id
	session_limit = maxi(1, p_limit)
	_rng = p_rng if p_rng != null else _make_rng()
	if highlighter != null:
		_highlighter = highlighter
	elif content != null:
		_highlighter = EditorScreen.build_highlighter(content.get_editor_config(language_id))
	else:
		_highlighter = null
	completed_count = 0
	first_try_count = 0
	retried_count = 0
	revealed_count = 0
	last_save_error = ""
	_emitted_finished = false
	_current_card_recorded = false
	_ensure_built()
	_update_save_notice()
	_begin_due_session()


func _ready() -> void:
	if _built:
		_focus_current_stage()


func apply_font_sizes(ui_scale: float, code_font_size: int) -> void:
	_ui_scale = clampf(ui_scale, 0.9, 1.4)
	_code_font_size = SettingsStore.sanitize_code_font_size(code_font_size)
	if header_progress_label != null:
		header_progress_label.add_theme_font_size_override("font_size", SFTheme.scaled_size(18, _ui_scale))
	if header_source_label != null:
		header_source_label.add_theme_font_size_override("font_size", SFTheme.scaled_size(16, _ui_scale))
	if header_score_label != null:
		header_score_label.add_theme_font_size_override("font_size", SFTheme.scaled_size(16, _ui_scale))
	if save_notice_label != null:
		save_notice_label.add_theme_font_size_override("font_size", SFTheme.scaled_size(15, _ui_scale))
	if empty_label != null:
		empty_label.add_theme_font_size_override("font_size", SFTheme.scaled_size(18, _ui_scale))
	if summary_label != null:
		summary_label.add_theme_font_size_override("font_size", SFTheme.scaled_size(18, _ui_scale))
	for view: Control in [_empty_view, _summary_view]:
		if view != null and view.has_meta("title_label"):
			var title_lbl: Label = view.get_meta("title_label") as Label
			if title_lbl != null:
				title_lbl.add_theme_font_size_override("font_size", SFTheme.scaled_size(24, _ui_scale))
	if active_quiz_panel != null:
		active_quiz_panel.apply_font_sizes(_ui_scale, _code_font_size)
	if active_practice_panel != null:
		active_practice_panel.apply_font_sizes(_ui_scale, _code_font_size)


func _shortcut_input(event: InputEvent) -> void:
	if not visible:
		return
	var key: InputEventKey = event as InputEventKey
	if key == null or not key.pressed or key.echo:
		return
	var ctrl: bool = key.is_command_or_control_pressed()
	if key.keycode == KEY_F5 or (ctrl and key.keycode == KEY_S):
		_mark_input_handled()
		return
	if key.keycode == KEY_ESCAPE:
		close()
		_mark_input_handled()
		return
	if stage == STAGE_ACTIVE and active_practice_panel != null and active_practice_panel.step == 3:
		if key.keycode == KEY_ENTER or key.keycode == KEY_KP_ENTER:
			active_practice_panel.close()
			_mark_input_handled()


## 現在出題中の復習カードを返す。
func current_card() -> Dictionary:
	if current_index < 0 or current_index >= queue.size():
		return {}
	return queue[current_index]


## 期限到来 0 件のときに、定着度が低い問題から自主復習（最大 session_limit 問）を開始する。
func start_self_study() -> bool:
	var items: Array[Dictionary] = _select_self_study_cards()
	if items.is_empty():
		return false
	mode = "self_study"
	queue = items
	current_index = 0
	_enter_active_stage()
	return true


## サマリー画面から残りの期限到来復習を続ける。
func continue_due_reviews() -> bool:
	if progress_store == null or content == null:
		return false
	var due: Array[Dictionary] = progress_store.get_due_reviews(language_id, genre_id, content, session_limit)
	if due.is_empty():
		return false
	mode = "due"
	queue = due
	current_index = 0
	_enter_active_stage()
	return true


## 復習セッションの結果（review_finished シグナルの契約形式）。
func get_result() -> Dictionary:
	var remaining: int = 0
	if progress_store != null and content != null:
		remaining = progress_store.get_due_review_count(language_id, genre_id, content)
	return {
		"completed_count": completed_count,
		"first_try_count": first_try_count,
		"retried_count": retried_count,
		"revealed_count": revealed_count,
		"remaining_due_count": remaining,
		"mode": mode,
		"save_error": last_save_error,
	}


## パネルの終了を通知する（二重発火しない）。
func close() -> void:
	if _emitted_finished:
		return
	_flush_solved_active_card()
	_emitted_finished = true
	_clear_active_child()
	review_finished.emit(get_result())


## 次の復習予定までの残り秒数を日本語で分かりやすく表す。
static func format_time_until(seconds: int) -> String:
	if seconds <= 0:
		return "まもなく"
	if seconds < 3600:
		var mins: int = maxi(1, int(ceil(float(seconds) / 60.0)))
		return "約 %d 分後" % mins
	if seconds < 86400:
		var hours: int = maxi(1, int(ceil(float(seconds) / 3600.0)))
		return "約 %d 時間後" % hours
	var days: int = maxi(1, int(ceil(float(seconds) / 86400.0)))
	return "約 %d 日後" % days


# --- セッション遷移 ---------------------------------------------------------

func _begin_due_session() -> void:
	var due: Array[Dictionary] = []
	if progress_store != null and content != null:
		due = progress_store.get_due_reviews(language_id, genre_id, content, session_limit)
	if due.is_empty():
		_show_empty_stage()
		return
	mode = "due"
	queue = due
	current_index = 0
	_enter_active_stage()


func _show_empty_stage() -> void:
	stage = STAGE_EMPTY
	_clear_active_child()
	_backdrop.visible = true
	_active_layout.visible = false
	_summary_view.visible = false
	_empty_view.visible = true

	var lines: PackedStringArray = PackedStringArray(["期限の来た復習はありません。"])
	var self_study_cards: Array[Dictionary] = _select_self_study_cards()
	if progress_store != null and content != null:
		var next_due: int = progress_store.get_next_review_due_at(language_id, genre_id, content)
		if next_due > 0:
			var wait_sec: int = next_due - progress_store.now()
			lines.append("次の予定：%s" % format_time_until(wait_sec))
		else:
			lines.append("レッスンの理解度クイズやエラーの類似問題に挑戦すると、復習問題が登録されます。")
	empty_label.text = "\n\n".join(lines)
	self_study_button.visible = not self_study_cards.is_empty()
	self_study_button.disabled = self_study_cards.is_empty()
	_focus_current_stage()


func _enter_active_stage() -> void:
	stage = STAGE_ACTIVE
	_empty_view.visible = false
	_summary_view.visible = false
	_active_layout.visible = true
	_show_current_card()


func _show_current_card() -> void:
	_clear_active_child()
	_current_card_recorded = false
	while current_index < queue.size():
		var card: Dictionary = queue[current_index]
		var kind: String = str(card.get("kind", ""))
		if kind == "lesson_quiz":
			if _mount_lesson_quiz(card):
				_update_header(card)
				return
		elif kind == "error_practice":
			if _mount_error_practice(card):
				_update_header(card)
				return
		# 教材から見つからないカードはスキップして次へ
		current_index += 1
	_show_summary_stage()


func _mount_lesson_quiz(card: Dictionary) -> bool:
	var quiz_item: Dictionary = _resolve_quiz_item(card)
	if quiz_item.is_empty():
		return false
	var lesson_id: String = str(card.get("lesson_id", ""))
	var lesson_title: String = lesson_id
	if content != null and lesson_id != "":
		var lesson_data: Dictionary = content.get_lesson(language_id, genre_id, lesson_id)
		if not lesson_data.is_empty():
			lesson_title = str(lesson_data.get("title", lesson_id))
	var quiz_panel := QuizPanel.new()
	if content != null:
		quiz_panel.editor_config = content.get_editor_config(language_id)
	quiz_panel.setup_single_question(
		quiz_item,
		"復習クイズ：%s" % lesson_title,
		_highlighter,
		_rng,
		true
	)
	quiz_panel.apply_font_sizes(_ui_scale, _code_font_size)
	quiz_panel.quiz_finished.connect(_on_quiz_item_finished.bind(quiz_panel))
	active_quiz_panel = quiz_panel
	_backdrop.visible = true
	_host_container.add_child(quiz_panel)
	return true


func _mount_error_practice(card: Dictionary) -> bool:
	var practice_item: Dictionary = _resolve_practice_item(card)
	var error_entry: Dictionary = _resolve_error_entry(card)
	if practice_item.is_empty() or error_entry.is_empty():
		return false
	var panel := PracticePanel.new()
	var editor_config: Dictionary = content.get_editor_config(language_id) if content != null else {}
	panel.setup(error_entry, practice_item, EditorScreen.build_highlighter(EditorScreen.item_config(editor_config, practice_item))
		if editor_config.has("file_types") else _highlighter)
	panel.apply_font_sizes(_ui_scale, _code_font_size)
	panel.closed.connect(_on_practice_item_closed.bind(panel))
	# キーボードだけでステップ1→ステップ2を操作できるよう、行選択後にフォーカスを次へ送る
	for line_btn: Button in panel.line_buttons:
		line_btn.pressed.connect(_on_practice_line_pressed.bind(panel))
	active_practice_panel = panel
	# PracticePanel 自身が暗幕を持つため、親の暗幕と二重にならないようにする
	_backdrop.visible = false
	_host_container.add_child(panel)
	if is_inside_tree() and not panel.line_buttons.is_empty():
		panel.line_buttons[0].grab_focus()
	return true


func _on_practice_line_pressed(panel: PracticePanel) -> void:
	if panel != active_practice_panel or not is_inside_tree():
		return
	if panel.step == 2:
		for btn: Button in panel.choice_buttons:
			if not btn.disabled:
				btn.grab_focus()
				return


func _on_quiz_item_finished(result: Dictionary, source_panel: QuizPanel = null) -> void:
	if stage != STAGE_ACTIVE:
		return
	if source_panel != null and source_panel != active_quiz_panel:
		return
	var completed: bool = bool(result.get("completed", false))
	var aborted: bool = bool(result.get("aborted", false))
	if not completed:
		close()
		return
	var outcome: String = _extract_quiz_outcome(result)
	_record_card_outcome(outcome)
	if aborted:
		close()
		return
	current_index += 1
	_show_current_card()


func _flush_solved_active_card() -> void:
	if stage != STAGE_ACTIVE or _current_card_recorded:
		return
	if active_quiz_panel != null and active_quiz_panel.current_solved:
		_record_card_outcome(_extract_quiz_outcome(active_quiz_panel.get_result()))
		return
	if active_practice_panel != null and active_practice_panel.step == 3:
		var p_res: Dictionary = active_practice_panel.get_result()
		var p_outcome: String = (
			QuizEvaluator.OUTCOME_FIRST_TRY
			if bool(p_res.get("solved_first_try", false))
			else QuizEvaluator.OUTCOME_RETRIED
		)
		_record_card_outcome(p_outcome)


static func _extract_quiz_outcome(result: Dictionary) -> String:
	var items_var: Variant = result.get("items", [])
	if items_var is Array:
		var raw_items: Array = items_var
		if not raw_items.is_empty() and raw_items[0] is Dictionary:
			var first_item: Dictionary = raw_items[0]
			return str(first_item.get("outcome", QuizEvaluator.OUTCOME_RETRIED))
	return QuizEvaluator.OUTCOME_RETRIED


func _on_practice_item_closed(result: Dictionary, source_panel: PracticePanel = null) -> void:
	if stage != STAGE_ACTIVE:
		return
	if source_panel != null and source_panel != active_practice_panel:
		return
	if not bool(result.get("cleared", false)):
		close()
		return
	var outcome: String = QuizEvaluator.OUTCOME_FIRST_TRY if bool(result.get("solved_first_try", false)) else QuizEvaluator.OUTCOME_RETRIED
	_record_card_outcome(outcome)
	current_index += 1
	_show_current_card()


func _record_card_outcome(outcome: String) -> void:
	if _current_card_recorded:
		return
	_current_card_recorded = true
	var card: Dictionary = current_card()
	var item_key: String = str(card.get("item_key", ""))
	if progress_store != null and item_key != "":
		progress_store.record_review_answer(item_key, outcome)
		var save_err: String = _detect_save_error()
		if save_err != "":
			last_save_error = save_err
		else:
			last_save_error = ""
		_update_save_notice()
	completed_count += 1
	if outcome == QuizEvaluator.OUTCOME_FIRST_TRY:
		first_try_count += 1
	elif outcome == QuizEvaluator.OUTCOME_RETRIED:
		retried_count += 1
	elif outcome == QuizEvaluator.OUTCOME_REVEALED:
		revealed_count += 1


func _detect_save_error() -> String:
	if progress_store == null:
		return ""
	if progress_store.last_error != "":
		return progress_store.last_error
	if progress_store.is_read_only():
		return "新しいバージョンの進捗ファイルのため、上書き保存しません"
	return ""


func _update_save_notice() -> void:
	if save_notice_label == null:
		return
	if last_save_error == "":
		save_notice_label.text = ""
		save_notice_label.visible = false
	else:
		save_notice_label.text = "※ 進捗を保存できませんでした：%s" % last_save_error
		save_notice_label.visible = true


func _show_summary_stage() -> void:
	stage = STAGE_SUMMARY
	_clear_active_child()
	_backdrop.visible = true
	_active_layout.visible = false
	_empty_view.visible = false
	_summary_view.visible = true

	var remaining: int = 0
	if progress_store != null and content != null:
		remaining = progress_store.get_due_review_count(language_id, genre_id, content)

	var header_text: String = "復習おつかれさま！" if completed_count > 0 else "復習を終了しました。"
	var remain_line: String = (
		"残りの復習待ち：%d 問" % remaining
		if remaining > 0
		else "期限の来た復習はすべて完了しました。"
	)
	summary_label.text = "%s\n\n・完了した問題：%d 問\n・1回で正解：%d 問\n・間違えてから正解：%d 問\n・答えを見た：%d 問\n\n%s" % [
		header_text,
		completed_count,
		first_try_count,
		retried_count,
		revealed_count,
		remain_line,
	]
	if last_save_error != "":
		summary_label.text += "\n\n※ 進捗を保存できませんでした：%s" % last_save_error
	if completed_count > 0 and first_try_count == completed_count:
		summary_label.add_theme_color_override("font_color", SFTheme.SUCCESS)
	else:
		summary_label.add_theme_color_override("font_color", SFTheme.TEXT)

	continue_button.visible = remaining > 0
	continue_button.disabled = remaining <= 0
	if remaining > 0:
		continue_button.text = "続けて復習する（あと %d 問）" % remaining
	_focus_current_stage()


# --- データ解決 -------------------------------------------------------------

func _resolve_quiz_item(card: Dictionary) -> Dictionary:
	var cached: Variant = card.get("quiz_item", null)
	if cached is Dictionary:
		var d: Dictionary = cached
		if not d.is_empty():
			return d
	if content == null:
		return {}
	return content.find_lesson_quiz(
		language_id,
		genre_id,
		str(card.get("lesson_id", "")),
		str(card.get("quiz_id", ""))
	)


func _resolve_practice_item(card: Dictionary) -> Dictionary:
	var cached: Variant = card.get("practice_item", null)
	if cached is Dictionary:
		var d: Dictionary = cached
		if not d.is_empty():
			return d
	if content == null:
		return {}
	return content.find_error_practice(
		language_id,
		str(card.get("error_name", "")),
		str(card.get("practice_id", ""))
	)


func _resolve_error_entry(card: Dictionary) -> Dictionary:
	var cached: Variant = card.get("error_entry", null)
	if cached is Dictionary:
		var d: Dictionary = cached
		if not d.is_empty():
			return d
	if content == null:
		return {}
	return content.find_error_entry(language_id, str(card.get("error_name", "")))


func _select_self_study_cards() -> Array[Dictionary]:
	if progress_store == null or content == null:
		return []
	var review_items_var: Variant = progress_store.data.get("review_items", {})
	if not (review_items_var is Dictionary):
		return []
	var review_items: Dictionary = review_items_var
	var resolved_cache: Dictionary = {}
	var filter: Callable = func(item_key: String, item: Dictionary) -> bool:
		var kind: String = str(item.get("kind", ""))
		if kind == "lesson_quiz":
			if str(item.get("language", "")) != language_id or str(item.get("genre", "")) != genre_id:
				return false
			var q: Dictionary = content.find_lesson_quiz(
				language_id, genre_id, str(item.get("lesson_id", "")), str(item.get("quiz_id", ""))
			)
			if q.is_empty():
				return false
			resolved_cache[item_key] = {"quiz_item": q}
			return true
		if kind == "error_practice":
			if str(item.get("language", "")) != language_id:
				return false
			var ename: String = str(item.get("error_name", ""))
			var pid: String = str(item.get("practice_id", ""))
			var p: Dictionary = content.find_error_practice(language_id, ename, pid)
			if p.is_empty():
				return false
			var e: Dictionary = content.find_error_entry(language_id, ename)
			if e.is_empty():
				return false
			resolved_cache[item_key] = {"practice_item": p, "error_entry": e}
			return true
		return false

	var picked: Array[Dictionary] = ReviewScheduler.select_practice_items(review_items, session_limit, filter)
	var attached: Array[Dictionary] = []
	for card: Dictionary in picked:
		var item_key: String = str(card.get("item_key", ""))
		if resolved_cache.has(item_key):
			var extra: Dictionary = resolved_cache[item_key]
			for k_var: Variant in extra.keys():
				card[k_var] = extra[k_var]
		attached.append(card)
	return attached


# --- UI 構築 ----------------------------------------------------------------

func _ensure_built() -> void:
	if _built:
		return
	_built = true
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

	_backdrop = ColorRect.new()
	_backdrop.color = Color(0.0, 0.0, 0.0, 0.65)
	_backdrop.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(_backdrop)

	# 出題中レイアウト（上：復習バー、下：QuizPanel または PracticePanel のホスト）
	_active_layout = VBoxContainer.new()
	_active_layout.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_active_layout.add_theme_constant_override("separation", 0)
	_active_layout.visible = false
	add_child(_active_layout)

	header_bar = PanelContainer.new()
	header_bar.add_theme_stylebox_override("panel", SFTheme.box(Color(SFTheme.PANEL, 0.96), SFTheme.ACCENT_DIM))
	_active_layout.add_child(header_bar)

	var hbox := HBoxContainer.new()
	hbox.add_theme_constant_override("separation", 16)
	header_bar.add_child(hbox)

	header_progress_label = Label.new()
	header_progress_label.add_theme_font_size_override("font_size", 18)
	header_progress_label.add_theme_color_override("font_color", SFTheme.ACCENT)
	hbox.add_child(header_progress_label)

	header_source_label = Label.new()
	header_source_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header_source_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	header_source_label.add_theme_font_size_override("font_size", 16)
	header_source_label.add_theme_color_override("font_color", SFTheme.TEXT)
	hbox.add_child(header_source_label)

	header_score_label = Label.new()
	header_score_label.add_theme_font_size_override("font_size", 16)
	header_score_label.add_theme_color_override("font_color", SFTheme.MUTED)
	hbox.add_child(header_score_label)

	abort_button = _make_button("復習をやめる")
	abort_button.pressed.connect(close)
	hbox.add_child(abort_button)

	save_notice_label = Label.new()
	save_notice_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	save_notice_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	save_notice_label.add_theme_font_size_override("font_size", 15)
	save_notice_label.add_theme_color_override("font_color", SFTheme.WARN)
	save_notice_label.visible = false
	_active_layout.add_child(save_notice_label)

	_host_container = Control.new()
	_host_container.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_host_container.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_host_container.clip_contents = true
	_active_layout.add_child(_host_container)

	# 期限到来 0 件画面
	_empty_view = _build_centered_dialog("復習")
	var empty_col: VBoxContainer = _empty_view.get_meta("column") as VBoxContainer
	empty_label = Label.new()
	empty_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	empty_label.add_theme_font_size_override("font_size", 18)
	empty_col.add_child(empty_label)

	var empty_buttons := HBoxContainer.new()
	empty_buttons.add_theme_constant_override("separation", 10)
	empty_col.add_child(empty_buttons)

	self_study_button = _make_button("定着度が低い問題から自主復習する")
	self_study_button.pressed.connect(func() -> void: start_self_study())
	empty_buttons.add_child(self_study_button)

	close_button = _make_button("閉じる")
	close_button.pressed.connect(close)
	empty_buttons.add_child(close_button)
	_empty_view.visible = false
	add_child(_empty_view)

	# 復習サマリー画面
	_summary_view = _build_centered_dialog("復習の結果")
	var summary_col: VBoxContainer = _summary_view.get_meta("column") as VBoxContainer
	summary_label = Label.new()
	summary_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	summary_label.add_theme_font_size_override("font_size", 18)
	summary_col.add_child(summary_label)

	var summary_buttons := HBoxContainer.new()
	summary_buttons.add_theme_constant_override("separation", 10)
	summary_col.add_child(summary_buttons)

	continue_button = _make_button("続けて復習する")
	continue_button.pressed.connect(func() -> void: continue_due_reviews())
	summary_buttons.add_child(continue_button)

	finish_button = _make_button("閉じる")
	finish_button.pressed.connect(close)
	summary_buttons.add_child(finish_button)
	_summary_view.visible = false
	add_child(_summary_view)


func _build_centered_dialog(title_text: String) -> Control:
	var scroll := ScrollContainer.new()
	scroll.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	scroll.follow_focus = true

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

	var panel := PanelContainer.new()
	panel.custom_minimum_size = Vector2(720, 0)
	panel.add_theme_stylebox_override("panel", SFTheme.box(Color(SFTheme.PANEL, 0.96), SFTheme.ACCENT))
	center.add_child(panel)

	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 14)
	panel.add_child(col)

	var title := Label.new()
	title.text = title_text
	title.add_theme_font_size_override("font_size", 24)
	title.add_theme_color_override("font_color", SFTheme.ACCENT)
	col.add_child(title)

	scroll.set_meta("column", col)
	scroll.set_meta("title_label", title)
	return scroll


func _update_header(card: Dictionary) -> void:
	var mode_label: String = "自主復習" if mode == "self_study" else "復習"
	header_progress_label.text = "%s：問題 %d / %d" % [mode_label, current_index + 1, queue.size()]
	var kind: String = str(card.get("kind", ""))
	if kind == "lesson_quiz":
		var lid: String = str(card.get("lesson_id", ""))
		var title: String = lid
		if content != null and lid != "":
			var lesson_data: Dictionary = content.get_lesson(language_id, genre_id, lid)
			if not lesson_data.is_empty():
				title = str(lesson_data.get("title", lid))
		header_source_label.text = "レッスン理解度（%s）" % title
	elif kind == "error_practice":
		header_source_label.text = "エラー類似問題（%s）" % str(card.get("error_name", ""))
	else:
		header_source_label.text = ""
	header_score_label.text = "1回で正解：%d" % first_try_count


func _clear_active_child() -> void:
	active_quiz_panel = null
	active_practice_panel = null
	if _host_container == null:
		return
	for child: Node in _host_container.get_children():
		_host_container.remove_child(child)
		child.queue_free()


func _focus_current_stage() -> void:
	if not is_inside_tree():
		return
	if stage == STAGE_EMPTY:
		if self_study_button.visible and not self_study_button.disabled:
			self_study_button.grab_focus()
		else:
			close_button.grab_focus()
	elif stage == STAGE_SUMMARY:
		if continue_button.visible and not continue_button.disabled:
			continue_button.grab_focus()
		else:
			finish_button.grab_focus()
	elif stage == STAGE_ACTIVE:
		if active_practice_panel != null and not active_practice_panel.line_buttons.is_empty():
			active_practice_panel.line_buttons[0].grab_focus()


func _mark_input_handled() -> void:
	if not is_inside_tree():
		return
	var vp: Viewport = get_viewport()
	if vp != null:
		vp.set_input_as_handled()


static func _make_button(text: String) -> Button:
	var button := Button.new()
	button.text = text
	button.custom_minimum_size = Vector2(0, 38)
	return button


static func _make_rng() -> RandomNumberGenerator:
	var rng := RandomNumberGenerator.new()
	rng.randomize()
	return rng
