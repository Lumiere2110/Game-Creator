class_name QuizPanel
extends Control
## 理解度クイズの画面（段階6）。
## 5形式（predict_output / choice / fill_blank / error_cause / reorder）をデータ駆動で出題する。
##
## ・「答えを見る」は1回以上間違えた後だけ有効にする
## ・predict_output の全角警告（warning_kind == "fullwidth"）はミスに加算せず再入力を促す
## ・全問を答えを見ずに1回で正解（first_try）したときだけ合格
## ・キーボード操作：Tab/矢印キーで移動、選択系は 1〜9 キー、出力予想・並べ替えは Ctrl+Enter で判定

signal quiz_finished(result: Dictionary)
signal session_completed(result: Dictionary)

const ERROR_LINE_COLOR := Color(1.0, 0.36, 0.48, 0.22)
const CHOICE_NUMBER_KEYS: Array[Key] = [
	KEY_1, KEY_2, KEY_3, KEY_4, KEY_5, KEY_6, KEY_7, KEY_8, KEY_9,
]
const CHOICE_KEYPAD_KEYS: Array[Key] = [
	KEY_KP_1, KEY_KP_2, KEY_KP_3, KEY_KP_4, KEY_KP_5, KEY_KP_6, KEY_KP_7, KEY_KP_8, KEY_KP_9,
]

var lesson: Dictionary = {}
var task_passed: bool = false
var single_question_mode: bool = false
var questions: Array[Dictionary] = []
var current_index: int = 0
var current_mistakes: int = 0
var current_revealed: bool = false
var current_solved: bool = false
var is_summary: bool = false
var item_results: Array[Dictionary] = []

## 現在の問題での選択肢シャッフル対応（表示順インデックス -> 元の choices インデックス）
var choice_order: Array[int] = []
var choice_answer_display_index: int = -1
## 現在の並べ替え問題の並び（表示位置 -> 元の lines インデックス）
var current_reorder: Array[int] = []

var scroll_container: ScrollContainer
var panel_container: PanelContainer
var title_label: Label
var progress_label: Label
var question_label: Label
var meta_label: Label
var code_view: CodeEdit
var answer_edit: TextEdit
var choice_buttons: Array[Button] = []
var reorder_up_buttons: Array[Button] = []
var reorder_down_buttons: Array[Button] = []
var submit_button: Button
var reveal_button: Button
var next_button: Button
var abort_button: Button
var feedback_label: Label
var explanation_label: Label
var summary_label: Label
var retry_button: Button
var finish_button: Button

var _highlighter: SyntaxHighlighter = null
## 言語の設定（editor.json）。ファイルの種類がある言語では、問題の code_lang に合わせて色を付ける。
var editor_config: Dictionary = {}
var _rng: RandomNumberGenerator = null
var _shuffle_questions: bool = false
var _force_shuffle_reorder: bool = false
var _embedded: bool = false
var _custom_title: String = ""
var _emitted_finished: bool = false
var _session_recorded: bool = false
var _aborted: bool = false
var _built: bool = false

var _shade: ColorRect
var _question_section: VBoxContainer
var _answer_container: VBoxContainer
var _action_bar: HFlowContainer
var _summary_section: VBoxContainer
var _answer_hint_label: Label = null
var _reorder_code_labels: Array[Label] = []
var _fixed_reorder_captions: Array[Label] = []
var _fixed_reorder_code_labels: Array[Label] = []
var _ui_scale: float = 1.0
var _code_font_size: int = SettingsStore.DEFAULT_CODE_FONT_SIZE


## レッスンの理解度クイズとして初期化する。add_child の前に呼ぶ。
func setup(
	p_lesson: Dictionary,
	highlighter: SyntaxHighlighter = null,
	p_task_passed: bool = false,
	p_shuffle_questions: bool = false,
	p_rng: RandomNumberGenerator = null
) -> void:
	lesson = p_lesson.duplicate(true)
	task_passed = p_task_passed
	single_question_mode = false
	_embedded = false
	_custom_title = ""
	_highlighter = highlighter
	_shuffle_questions = p_shuffle_questions
	_force_shuffle_reorder = p_shuffle_questions
	_rng = p_rng if p_rng != null else _make_rng()
	_emitted_finished = false
	_session_recorded = false
	_aborted = false
	_prepare_questions_from_lesson()
	_ensure_built()
	_start_session()


## 復習画面（ReviewPanel）から1問だけ出題するモード。1問完了で結果サマリーを出さずに quiz_finished を発火する。
func setup_single_question(
	p_item: Dictionary,
	p_title: String = "復習クイズ",
	highlighter: SyntaxHighlighter = null,
	p_rng: RandomNumberGenerator = null,
	p_embedded: bool = true
) -> void:
	lesson = {"id": "", "title": p_title, "quiz": [p_item]}
	task_passed = false
	single_question_mode = true
	_embedded = p_embedded
	_custom_title = p_title
	_highlighter = highlighter
	_shuffle_questions = false
	_force_shuffle_reorder = true
	_rng = p_rng if p_rng != null else _make_rng()
	_emitted_finished = false
	_session_recorded = false
	_aborted = false
	questions = [p_item.duplicate(true)]
	_ensure_built()
	_start_session()


func _ready() -> void:
	if _built:
		_update_panel_width()
		var vp: Viewport = get_viewport()
		if vp != null and not vp.size_changed.is_connected(_update_panel_width):
			vp.size_changed.connect(_update_panel_width)
		_focus_active_control()


func apply_font_sizes(ui_scale: float, code_font_size: int) -> void:
	_ui_scale = clampf(ui_scale, 0.9, 1.4)
	_code_font_size = SettingsStore.sanitize_code_font_size(code_font_size)
	if title_label != null:
		title_label.add_theme_font_size_override("font_size", SFTheme.scaled_size(22, _ui_scale))
	if progress_label != null:
		progress_label.add_theme_font_size_override("font_size", SFTheme.scaled_size(16, _ui_scale))
	if question_label != null:
		question_label.add_theme_font_size_override("font_size", SFTheme.scaled_size(18, _ui_scale))
	if meta_label != null:
		meta_label.add_theme_font_size_override("font_size", SFTheme.scaled_size(15, _ui_scale))
	if feedback_label != null:
		feedback_label.add_theme_font_size_override("font_size", SFTheme.scaled_size(17, _ui_scale))
	if explanation_label != null:
		explanation_label.add_theme_font_size_override("font_size", SFTheme.scaled_size(16, _ui_scale))
	if summary_label != null:
		summary_label.add_theme_font_size_override("font_size", SFTheme.scaled_size(18, _ui_scale))
	if code_view != null:
		code_view.add_theme_font_size_override("font_size", _code_font_size)
	if answer_edit != null:
		answer_edit.add_theme_font_size_override("font_size", _code_font_size)
	if _answer_hint_label != null and is_instance_valid(_answer_hint_label):
		_answer_hint_label.add_theme_font_size_override("font_size", SFTheme.scaled_size(14, _ui_scale))
	for lbl: Label in _reorder_code_labels:
		if is_instance_valid(lbl):
			lbl.add_theme_font_size_override("font_size", _code_font_size)
	var cap_sz: int = SFTheme.scaled_size(13, _ui_scale)
	for cap: Label in _fixed_reorder_captions:
		if is_instance_valid(cap):
			cap.add_theme_font_size_override("font_size", cap_sz)
	var fixed_code_sz: int = maxi(12, _code_font_size - 2)
	for flbl: Label in _fixed_reorder_code_labels:
		if is_instance_valid(flbl):
			flbl.add_theme_font_size_override("font_size", fixed_code_sz)


func _shortcut_input(event: InputEvent) -> void:
	if not visible:
		return
	var key: InputEventKey = event as InputEventKey
	if key == null or not key.pressed or key.echo:
		return
	var ctrl: bool = key.is_command_or_control_pressed()

	# パネル表示中に裏の画面（EditorScreen の F5 や Ctrl+S など）へショートカットを漏らさない
	if key.keycode == KEY_F5 or (ctrl and key.keycode == KEY_S):
		_mark_input_handled()
		return

	if key.keycode == KEY_ESCAPE:
		close(not is_summary and not questions.is_empty())
		_mark_input_handled()
		return

	if is_summary:
		if key.keycode == KEY_ENTER or key.keycode == KEY_KP_ENTER:
			if retry_button != null and retry_button.has_focus():
				retry()
			else:
				close(false)
			_mark_input_handled()
		return

	if questions.is_empty():
		return

	var item: Dictionary = current_question()
	var qtype: String = str(item.get("type", ""))

	if current_solved:
		if key.keycode == KEY_ENTER or key.keycode == KEY_KP_ENTER:
			next_question()
			_mark_input_handled()
		return

	if ctrl and (key.keycode == KEY_ENTER or key.keycode == KEY_KP_ENTER):
		if qtype == "predict_output":
			submit_text_answer()
			_mark_input_handled()
			return
		if qtype == "reorder":
			submit_reorder_answer()
			_mark_input_handled()
			return

	if (not ctrl and not key.alt_pressed and not key.shift_pressed
			and (qtype == "choice" or qtype == "fill_blank" or qtype == "error_cause")):
		var num_idx: int = _keycode_to_choice_index(key.keycode)
		if num_idx >= 0 and num_idx < choice_buttons.size():
			choose_option(num_idx)
			_mark_input_handled()


## 現在表示中の問題辞書を返す。
func current_question() -> Dictionary:
	if current_index < 0 or current_index >= questions.size():
		return {}
	return questions[current_index]


## 選択肢のタブ文字を [Tab] として可視化する（PracticePanel と統一）。
static func format_choice_text(choice: String) -> String:
	return choice.replace("\t", "[Tab]")


## 元の choices 配列のインデックスが、現在の表示順の何番目にあるか返す。見つからなければ -1。
func find_display_index_for_original(original_index: int) -> int:
	for i: int in range(choice_order.size()):
		if choice_order[i] == original_index:
			return i
	return -1


## 出力予想（predict_output）の入力欄の内容を判定する。
func submit_text_answer() -> Dictionary:
	if is_summary or current_solved or questions.is_empty():
		return {"correct": false, "warning_kind": "", "message": ""}
	var item: Dictionary = current_question()
	if str(item.get("type", "")) != "predict_output":
		return {"correct": false, "warning_kind": "", "message": ""}
	var user_text: String = answer_edit.text if answer_edit != null else ""
	var res: Dictionary = QuizEvaluator.evaluate_answer(item, user_text)
	_apply_evaluation_result(item, res)
	return res


## 選択系（choice / fill_blank / error_cause）の表示番号（0始まり）を選ぶ。
func choose_option(display_index: int) -> Dictionary:
	if is_summary or current_solved or questions.is_empty():
		return {"correct": false, "warning_kind": "", "message": ""}
	if display_index < 0 or display_index >= choice_buttons.size() or display_index >= choice_order.size():
		return {"correct": false, "warning_kind": "", "message": ""}
	if choice_buttons[display_index].disabled:
		return {"correct": false, "warning_kind": "", "message": ""}
	var item: Dictionary = current_question()
	var qtype: String = str(item.get("type", ""))
	if qtype != "choice" and qtype != "fill_blank" and qtype != "error_cause":
		return {"correct": false, "warning_kind": "", "message": ""}
	var orig_idx: int = choice_order[display_index]
	var res: Dictionary = QuizEvaluator.evaluate_answer(item, orig_idx)
	if not bool(res.get("correct", false)):
		choice_buttons[display_index].disabled = true
	_apply_evaluation_result(item, res)
	return res


## 並べ替え（reorder）の position 番目の行を delta（-1: 上 / +1: 下）だけ動かす。
func move_reorder_line(position: int, delta: int) -> bool:
	if is_summary or current_solved or questions.is_empty():
		return false
	if str(current_question().get("type", "")) != "reorder":
		return false
	var target: int = position + delta
	if position < 0 or position >= current_reorder.size():
		return false
	if target < 0 or target >= current_reorder.size():
		return false
	var tmp: int = current_reorder[position]
	current_reorder[position] = current_reorder[target]
	current_reorder[target] = tmp
	_rebuild_reorder_rows(target, delta < 0)
	return true


## 並べ替え（reorder）の現在の並びを判定する。
func submit_reorder_answer() -> Dictionary:
	if is_summary or current_solved or questions.is_empty():
		return {"correct": false, "warning_kind": "", "message": ""}
	var item: Dictionary = current_question()
	if str(item.get("type", "")) != "reorder":
		return {"correct": false, "warning_kind": "", "message": ""}
	var res: Dictionary = QuizEvaluator.evaluate_answer(item, current_reorder)
	_apply_evaluation_result(item, res)
	return res


## 「答えを見る」。1回以上間違えた後だけ実行できる。
func reveal_answer() -> bool:
	if is_summary or current_solved or current_revealed or questions.is_empty():
		return false
	if current_mistakes < 1:
		return false
	var item: Dictionary = current_question()
	current_revealed = true
	current_solved = true
	_record_current_item(QuizEvaluator.OUTCOME_REVEALED)
	_lock_answer_controls()
	_show_filled_code_if_blank(item)

	var answer_text: String = _describe_correct_answer(item)
	feedback_label.text = "▲ 答え：%s" % answer_text
	feedback_label.add_theme_color_override("font_color", SFTheme.WARN)
	var exp_text: String = str(item.get("explanation", ""))
	explanation_label.text = exp_text
	explanation_label.visible = exp_text != ""
	_enable_next_step()
	return true


## 次の問題へ進む。最終問題なら結果サマリー（単問モードは即終了）へ移る。
func next_question() -> void:
	if is_summary or not current_solved:
		return
	if current_index + 1 < questions.size():
		current_index += 1
		_render_current_question()
		_focus_active_control()
		return
	if single_question_mode:
		close(false)
		return
	_show_summary()


## 最初からもう一度挑戦する（再挑戦時は問題順・並べ替え初期順もシャッフル）。
func retry() -> void:
	if single_question_mode:
		return
	_shuffle_questions = true
	_force_shuffle_reorder = true
	_emitted_finished = false
	_session_recorded = false
	_aborted = false
	_prepare_questions_from_lesson()
	_start_session()


## 現在のセッションがすでに session_completed 経由で記録通知済みか返す。
func is_session_recorded() -> bool:
	return _session_recorded


## 現在のセッション結果を返す（quiz_finished シグナルの契約形式）。
func get_result() -> Dictionary:
	var completed: bool = not questions.is_empty() and item_results.size() == questions.size()
	var results_copy: Array[Dictionary] = []
	for entry: Dictionary in item_results:
		results_copy.append(entry.duplicate(true))
	if not completed:
		for i: int in range(item_results.size(), questions.size()):
			var q: Dictionary = questions[i]
			results_copy.append({
				"quiz_id": str(q.get("id", "")),
				"outcome": QuizEvaluator.OUTCOME_ABANDONED,
				"mistakes": current_mistakes if i == current_index else 0,
			})
	var summary: Dictionary = QuizEvaluator.summarize_session(results_copy)
	var passed: bool = completed and bool(summary.get("passed", false))
	return {
		"lesson_id": str(lesson.get("id", "")),
		"passed": passed,
		"completed": completed,
		"aborted": _aborted,
		"items": results_copy,
		"summary": summary,
	}


## パネルの終了を通知する（二重発火しない）。
func close(p_aborted: bool = false) -> void:
	if _emitted_finished:
		return
	_aborted = p_aborted
	_emitted_finished = true
	quiz_finished.emit(get_result())


# --- 内部ロジック -----------------------------------------------------------

func _prepare_questions_from_lesson() -> void:
	questions = []
	var quiz_var: Variant = lesson.get("quiz", [])
	if not (quiz_var is Array):
		return
	var raw_list: Array = quiz_var
	var valid_list: Array[Dictionary] = []
	for elem: Variant in raw_list:
		if elem is Dictionary:
			var d: Dictionary = elem
			valid_list.append(d.duplicate(true))
	if _shuffle_questions and valid_list.size() > 1:
		var order: Array[int] = QuizEvaluator.shuffle_indices(valid_list.size(), _rng)
		for idx: int in order:
			questions.append(valid_list[idx])
	else:
		questions = valid_list


func _start_session() -> void:
	current_index = 0
	current_mistakes = 0
	current_revealed = false
	current_solved = false
	is_summary = false
	_session_recorded = false
	_aborted = false
	item_results = []
	_update_header_title()
	_summary_section.visible = false
	_question_section.visible = true

	if questions.is_empty():
		_show_empty_quiz()
		return
	_render_current_question()
	_focus_active_control()


func _apply_evaluation_result(item: Dictionary, res: Dictionary) -> void:
	var warning_kind: String = str(res.get("warning_kind", ""))
	var message: String = str(res.get("message", ""))
	if warning_kind == "fullwidth":
		# 全角混入警告は未採点（ミス加算しない・答えを見るも有効化しない）
		feedback_label.text = "▲ " + message
		feedback_label.add_theme_color_override("font_color", SFTheme.WARN)
		if answer_edit != null and is_inside_tree():
			answer_edit.grab_focus()
		return

	if bool(res.get("correct", false)):
		current_solved = true
		var outcome: String = QuizEvaluator.OUTCOME_FIRST_TRY if current_mistakes == 0 else QuizEvaluator.OUTCOME_RETRIED
		_record_current_item(outcome)
		_lock_answer_controls()
		_show_filled_code_if_blank(item)
		if outcome == QuizEvaluator.OUTCOME_FIRST_TRY:
			feedback_label.text = "✓ 正解！（1回で正解）"
		else:
			feedback_label.text = "✓ 正解！（間違えた後で正解）"
		feedback_label.add_theme_color_override("font_color", SFTheme.SUCCESS)
		var exp_text: String = str(item.get("explanation", ""))
		explanation_label.text = exp_text
		explanation_label.visible = exp_text != ""
		_enable_next_step()
		return

	current_mistakes += 1
	reveal_button.disabled = false
	feedback_label.text = "▲ " + message
	feedback_label.add_theme_color_override("font_color", SFTheme.WARN)
	_focus_after_mistake(str(item.get("type", "")))


func _record_current_item(outcome: String) -> void:
	var item: Dictionary = current_question()
	item_results.append({
		"quiz_id": str(item.get("id", "")),
		"outcome": outcome,
		"mistakes": current_mistakes,
	})
	_update_progress_label()


func _lock_answer_controls() -> void:
	if answer_edit != null:
		answer_edit.editable = false
	for button: Button in choice_buttons:
		button.disabled = true
	for button: Button in reorder_up_buttons:
		button.disabled = true
	for button: Button in reorder_down_buttons:
		button.disabled = true
	if submit_button != null:
		submit_button.disabled = true
	reveal_button.disabled = true


func _enable_next_step() -> void:
	next_button.visible = true
	next_button.disabled = false
	if single_question_mode:
		next_button.text = "次へ"
	elif current_index + 1 < questions.size():
		next_button.text = "次の問題へ"
	else:
		next_button.text = "結果を見る"
	if is_inside_tree():
		next_button.grab_focus()


func _show_filled_code_if_blank(item: Dictionary) -> void:
	if str(item.get("type", "")) != "fill_blank" or code_view == null:
		return
	var code_text: String = str(item.get("code", "")).strip_edges(false, true)
	var blank: String = str(item.get("blank", "___"))
	var choices_var: Variant = item.get("choices", [])
	var choices: Array = choices_var if choices_var is Array else []
	var ans_idx: int = int(item.get("answer", -1))
	if blank != "" and ans_idx >= 0 and ans_idx < choices.size():
		var filled: String = code_text.replace(blank, str(choices[ans_idx]))
		code_view.text = filled


func _describe_correct_answer(item: Dictionary) -> String:
	var qtype: String = str(item.get("type", ""))
	if qtype == "predict_output":
		return str(item.get("answer", "")).strip_edges(false, true).replace("\n", " ⏎ ")
	if qtype == "choice" or qtype == "fill_blank" or qtype == "error_cause":
		var choices_var: Variant = item.get("choices", [])
		var choices: Array = choices_var if choices_var is Array else []
		var ans_idx: int = int(item.get("answer", -1))
		if ans_idx >= 0 and ans_idx < choices.size():
			return format_choice_text(str(choices[ans_idx]))
		return ""
	if qtype == "reorder":
		var lines_var: Variant = item.get("lines", [])
		var lines: Array = lines_var if lines_var is Array else []
		var parts: PackedStringArray = PackedStringArray()
		for line_var: Variant in lines:
			parts.append(format_choice_text(str(line_var)))
		return "\n" + "\n".join(parts)
	return ""


# --- UI 構築・描画 ----------------------------------------------------------

func _ensure_built() -> void:
	if _built:
		_shade.visible = not _embedded
		abort_button.visible = not _embedded
		return
	_built = true
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

	_shade = ColorRect.new()
	_shade.color = Color(0.0, 0.0, 0.0, 0.6)
	_shade.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_shade.visible = not _embedded
	add_child(_shade)

	scroll_container = ScrollContainer.new()
	scroll_container.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	scroll_container.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll_container.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	scroll_container.follow_focus = true
	add_child(scroll_container)

	var margin := MarginContainer.new()
	margin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	margin.size_flags_vertical = Control.SIZE_EXPAND_FILL
	for edge: String in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + edge, 24)
	scroll_container.add_child(margin)

	var center := CenterContainer.new()
	center.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	center.size_flags_vertical = Control.SIZE_EXPAND_FILL
	margin.add_child(center)

	panel_container = PanelContainer.new()
	panel_container.custom_minimum_size = Vector2(800, 0)
	panel_container.add_theme_stylebox_override("panel", SFTheme.box(Color(SFTheme.PANEL, 0.96), SFTheme.ACCENT))
	center.add_child(panel_container)

	var root_col := VBoxContainer.new()
	root_col.add_theme_constant_override("separation", 12)
	panel_container.add_child(root_col)

	var header := HBoxContainer.new()
	header.add_theme_constant_override("separation", 12)
	root_col.add_child(header)

	title_label = Label.new()
	title_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	title_label.add_theme_font_size_override("font_size", 22)
	title_label.add_theme_color_override("font_color", SFTheme.ACCENT)
	header.add_child(title_label)

	progress_label = Label.new()
	progress_label.add_theme_font_size_override("font_size", 16)
	progress_label.add_theme_color_override("font_color", SFTheme.MUTED)
	header.add_child(progress_label)

	_question_section = VBoxContainer.new()
	_question_section.add_theme_constant_override("separation", 10)
	root_col.add_child(_question_section)

	question_label = Label.new()
	question_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	question_label.add_theme_font_size_override("font_size", 18)
	_question_section.add_child(question_label)

	meta_label = Label.new()
	meta_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	meta_label.add_theme_font_size_override("font_size", 15)
	meta_label.add_theme_color_override("font_color", SFTheme.MUTED)
	meta_label.visible = false
	_question_section.add_child(meta_label)

	code_view = CodeEdit.new()
	code_view.editable = false
	code_view.gutters_draw_line_numbers = true
	code_view.draw_tabs = true
	code_view.add_theme_font_override("font", SFTheme.code_font())
	code_view.add_theme_font_size_override("font_size", 18)
	code_view.visible = false
	_question_section.add_child(code_view)

	_answer_container = VBoxContainer.new()
	_answer_container.add_theme_constant_override("separation", 8)
	_question_section.add_child(_answer_container)

	feedback_label = Label.new()
	feedback_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	feedback_label.add_theme_font_size_override("font_size", 17)
	_question_section.add_child(feedback_label)

	explanation_label = Label.new()
	explanation_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	explanation_label.add_theme_font_size_override("font_size", 16)
	explanation_label.add_theme_color_override("font_color", SFTheme.TEXT)
	explanation_label.visible = false
	_question_section.add_child(explanation_label)

	_action_bar = HFlowContainer.new()
	_action_bar.add_theme_constant_override("h_separation", 10)
	_action_bar.add_theme_constant_override("v_separation", 8)
	_question_section.add_child(_action_bar)

	submit_button = _make_button("判定する")
	submit_button.pressed.connect(_on_submit_pressed)
	_action_bar.add_child(submit_button)

	reveal_button = _make_button("答えを見る")
	reveal_button.pressed.connect(func() -> void: reveal_answer())
	_action_bar.add_child(reveal_button)

	next_button = _make_button("次の問題へ")
	next_button.pressed.connect(next_question)
	_action_bar.add_child(next_button)

	abort_button = _make_button("あとでやる")
	abort_button.visible = not _embedded
	abort_button.pressed.connect(_on_abort_pressed)
	_action_bar.add_child(abort_button)

	_summary_section = VBoxContainer.new()
	_summary_section.add_theme_constant_override("separation", 14)
	_summary_section.visible = false
	root_col.add_child(_summary_section)

	summary_label = Label.new()
	summary_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	summary_label.add_theme_font_size_override("font_size", 18)
	_summary_section.add_child(summary_label)

	var summary_buttons := HBoxContainer.new()
	summary_buttons.add_theme_constant_override("separation", 10)
	_summary_section.add_child(summary_buttons)

	retry_button = _make_button("もう一度挑戦する")
	retry_button.pressed.connect(retry)
	summary_buttons.add_child(retry_button)

	finish_button = _make_button("閉じる")
	finish_button.pressed.connect(func() -> void: close(false))
	summary_buttons.add_child(finish_button)


func _update_header_title() -> void:
	if _custom_title != "":
		title_label.text = _custom_title
	else:
		var lesson_title: String = str(lesson.get("title", lesson.get("id", "")))
		title_label.text = "理解度クイズ：%s" % lesson_title if lesson_title != "" else "理解度クイズ"


func _update_progress_label() -> void:
	if single_question_mode:
		progress_label.text = ""
		return
	var first_try_so_far: int = 0
	for entry: Dictionary in item_results:
		if str(entry.get("outcome", "")) == QuizEvaluator.OUTCOME_FIRST_TRY:
			first_try_so_far += 1
	if is_summary:
		progress_label.text = "結果（%d / %d 問）" % [first_try_so_far, questions.size()]
	else:
		progress_label.text = "問題 %d / %d　｜　1回で正解：%d" % [
			current_index + 1,
			questions.size(),
			first_try_so_far,
		]


func _show_empty_quiz() -> void:
	_clear_answer_container()
	progress_label.text = ""
	question_label.text = "このレッスンにはまだ理解度クイズがありません。"
	meta_label.visible = false
	code_view.visible = false
	feedback_label.text = ""
	explanation_label.visible = false
	submit_button.visible = false
	reveal_button.visible = false
	next_button.visible = false
	abort_button.visible = not _embedded
	abort_button.text = "閉じる"
	if is_inside_tree() and abort_button.visible:
		abort_button.grab_focus()


func _render_current_question() -> void:
	current_mistakes = 0
	current_revealed = false
	current_solved = false
	choice_order = []
	choice_answer_display_index = -1
	current_reorder = []
	_clear_answer_container()
	_update_progress_label()

	var item: Dictionary = current_question()
	var qtype: String = str(item.get("type", ""))
	question_label.text = str(item.get("question", ""))
	feedback_label.text = ""
	explanation_label.text = ""
	explanation_label.visible = false

	_configure_meta_and_code(item, qtype)

	reveal_button.visible = true
	reveal_button.disabled = true
	next_button.visible = false
	next_button.disabled = true
	abort_button.visible = not _embedded
	abort_button.text = "あとでやる"

	match qtype:
		"predict_output":
			_build_predict_output_ui()
			submit_button.visible = true
			submit_button.disabled = false
		"choice", "fill_blank", "error_cause":
			_build_choice_ui(item, qtype)
			submit_button.visible = false
			submit_button.disabled = true
		"reorder":
			_build_reorder_ui(item)
			submit_button.visible = true
			submit_button.disabled = false
		_:
			var unsupported := Label.new()
			unsupported.text = "未対応の問題形式です：%s" % qtype
			unsupported.add_theme_color_override("font_color", SFTheme.ERROR)
			_answer_container.add_child(unsupported)
			submit_button.visible = false
			submit_button.disabled = true


func _configure_meta_and_code(item: Dictionary, qtype: String) -> void:
	var meta_parts: PackedStringArray = PackedStringArray()
	if qtype == "error_cause" and bool(item.get("show_error_name", true)):
		var err_name: String = str(item.get("expected_error", ""))
		if err_name != "":
			var err_line_var: Variant = item.get("expected_line", null)
			if err_line_var != null:
				meta_parts.append("発生するエラー：%s（%d 行目）" % [err_name, int(err_line_var)])
			else:
				meta_parts.append("発生するエラー：%s" % err_name)
	var stdin_str: String = str(item.get("stdin", ""))
	if stdin_str != "":
		meta_parts.append("入力：%s" % stdin_str.strip_edges(false, true).replace("\n", " ⏎ "))

	var code_text: String = str(item.get("code", "")).strip_edges(false, true)
	var has_tabs: bool = "\t" in code_text
	if not has_tabs and item.has("choices"):
		var choices_var: Variant = item.get("choices", [])
		if choices_var is Array:
			var raw_choices: Array = choices_var
			for c: Variant in raw_choices:
				if "\t" in str(c):
					has_tabs = true
					break
	if not has_tabs and qtype == "reorder":
		var lines_var: Variant = item.get("lines", [])
		if lines_var is Array:
			var raw_lines: Array = lines_var
			for line_var: Variant in raw_lines:
				if "\t" in str(line_var):
					has_tabs = true
					break
		if not has_tabs:
			for fixed_key: String in ["prefix", "suffix"]:
				for fixed_line: String in _extract_fixed_reorder_lines(item.get(fixed_key, "")):
					if "\t" in fixed_line:
						has_tabs = true
						break
				if has_tabs:
					break
	if has_tabs:
		meta_parts.append("※ タブ文字は [Tab] で表示しています。")

	if meta_parts.is_empty():
		meta_label.visible = false
		meta_label.text = ""
	else:
		meta_label.visible = true
		meta_label.text = "\n".join(meta_parts)

	if code_text != "" and qtype != "reorder":
		code_view.visible = true
		code_view.text = code_text
		code_view.draw_tabs = true
		code_view.draw_spaces = has_tabs
		code_view.syntax_highlighter = (EditorScreen.build_highlighter(EditorScreen.item_config(editor_config, item))
			if editor_config.has("file_types") else _highlighter)
		var line_count: int = code_view.get_line_count()
		code_view.custom_minimum_size = Vector2(0, mini(44 + 26 * line_count, 260))
		for i: int in range(line_count):
			code_view.set_line_background_color(i, Color(0.0, 0.0, 0.0, 0.0))
		if qtype == "error_cause":
			var err_line_var: Variant = item.get("expected_line", null)
			if err_line_var != null:
				var err_idx: int = int(err_line_var) - 1
				if err_idx >= 0 and err_idx < line_count:
					code_view.set_line_background_color(err_idx, ERROR_LINE_COLOR)
	else:
		code_view.visible = false
		code_view.text = ""


func _build_predict_output_ui() -> void:
	var hint := Label.new()
	_answer_hint_label = hint
	hint.text = "実行結果を入力してください（Enter で改行、Ctrl+Enter または「判定する」で回答）"
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	hint.add_theme_font_size_override("font_size", SFTheme.scaled_size(14, _ui_scale))
	hint.add_theme_color_override("font_color", SFTheme.MUTED)
	_answer_container.add_child(hint)

	answer_edit = TextEdit.new()
	answer_edit.placeholder_text = "出力結果をここに入力…"
	answer_edit.custom_minimum_size = Vector2(0, 108)
	answer_edit.add_theme_font_override("font", SFTheme.code_font())
	answer_edit.add_theme_font_size_override("font_size", _code_font_size)
	answer_edit.gui_input.connect(_on_answer_edit_gui_input)
	_answer_container.add_child(answer_edit)


func _on_answer_edit_gui_input(event: InputEvent) -> void:
	var key: InputEventKey = event as InputEventKey
	if key == null or not key.pressed or key.echo:
		return
	if key.is_command_or_control_pressed() and (key.keycode == KEY_ENTER or key.keycode == KEY_KP_ENTER):
		if not current_solved:
			submit_text_answer()
			answer_edit.accept_event()


func _build_choice_ui(item: Dictionary, qtype: String) -> void:
	var shuffled: Dictionary = QuizEvaluator.build_shuffled_choices(item, _rng)
	var raw_choices_var: Variant = shuffled.get("choices", [])
	var raw_choices: Array = raw_choices_var if raw_choices_var is Array else []
	var raw_order_var: Variant = shuffled.get("order", [])
	var raw_order: Array = raw_order_var if raw_order_var is Array else []
	choice_order = []
	for idx_var: Variant in raw_order:
		choice_order.append(int(idx_var))
	choice_answer_display_index = int(shuffled.get("answer", -1))

	var hint := Label.new()
	_answer_hint_label = hint
	hint.text = "選択肢を選んでください（数字キー 1〜%d でも選べます）" % raw_choices.size()
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	hint.add_theme_font_size_override("font_size", SFTheme.scaled_size(14, _ui_scale))
	hint.add_theme_color_override("font_color", SFTheme.MUTED)
	_answer_container.add_child(hint)

	var use_code_font: bool = qtype == "fill_blank"
	for i: int in range(raw_choices.size()):
		var display_text: String = format_choice_text(str(raw_choices[i]))
		var button := _make_button("%d. %s" % [i + 1, display_text])
		button.alignment = HORIZONTAL_ALIGNMENT_LEFT
		button.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		if use_code_font:
			button.add_theme_font_override("font", SFTheme.code_font())
		button.pressed.connect(choose_option.bind(i))
		choice_buttons.append(button)
		_answer_container.add_child(button)


func _build_reorder_ui(item: Dictionary) -> void:
	current_reorder = QuizEvaluator.build_initial_reorder(item, _rng, _force_shuffle_reorder)
	_rebuild_reorder_rows(-1, true)


func _rebuild_reorder_rows(focus_pos: int, prefer_up: bool) -> void:
	_clear_answer_container()
	var item: Dictionary = current_question()
	var lines_var: Variant = item.get("lines", [])
	var lines: Array = lines_var if lines_var is Array else []

	var hint := Label.new()
	_answer_hint_label = hint
	hint.text = "↑ / ↓ ボタンで行を正しい順に並べ替え、「判定する」（Ctrl+Enter）を押してください。"
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	hint.add_theme_font_size_override("font_size", SFTheme.scaled_size(14, _ui_scale))
	hint.add_theme_color_override("font_color", SFTheme.MUTED)
	_answer_container.add_child(hint)

	_add_fixed_reorder_block(item.get("prefix", ""), "前の行（固定）")

	var count: int = current_reorder.size()
	for pos: int in range(count):
		var orig_idx: int = current_reorder[pos]
		var line_text: String = format_choice_text(str(lines[orig_idx])) if orig_idx >= 0 and orig_idx < lines.size() else ""

		var row_panel := PanelContainer.new()
		row_panel.add_theme_stylebox_override("panel", SFTheme.box(Color(SFTheme.BG, 0.92), SFTheme.ACCENT_DIM))
		_answer_container.add_child(row_panel)

		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 8)
		row_panel.add_child(row)

		var num := Label.new()
		num.text = "%d." % (pos + 1)
		num.custom_minimum_size = Vector2(28, 0)
		num.add_theme_color_override("font_color", SFTheme.MUTED)
		row.add_child(num)

		var code_lbl := Label.new()
		code_lbl.text = line_text
		code_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		code_lbl.add_theme_font_override("font", SFTheme.code_font())
		code_lbl.add_theme_font_size_override("font_size", _code_font_size)
		code_lbl.add_theme_color_override("font_color", SFTheme.TEXT)
		_reorder_code_labels.append(code_lbl)
		row.add_child(code_lbl)

		var up_btn := _make_button("↑")
		up_btn.tooltip_text = "1つ上へ動かす"
		up_btn.custom_minimum_size = Vector2(44, 34)
		up_btn.disabled = current_solved or pos == 0
		up_btn.pressed.connect(move_reorder_line.bind(pos, -1))
		reorder_up_buttons.append(up_btn)
		row.add_child(up_btn)

		var down_btn := _make_button("↓")
		down_btn.tooltip_text = "1つ下へ動かす"
		down_btn.custom_minimum_size = Vector2(44, 34)
		down_btn.disabled = current_solved or pos == count - 1
		down_btn.pressed.connect(move_reorder_line.bind(pos, 1))
		reorder_down_buttons.append(down_btn)
		row.add_child(down_btn)

	_add_fixed_reorder_block(item.get("suffix", ""), "後の行（固定）")

	if focus_pos >= 0 and focus_pos < count and is_inside_tree():
		var target_btn: Button = reorder_up_buttons[focus_pos] if prefer_up else reorder_down_buttons[focus_pos]
		if target_btn.disabled:
			target_btn = reorder_down_buttons[focus_pos] if prefer_up else reorder_up_buttons[focus_pos]
		if not target_btn.disabled:
			target_btn.grab_focus()


static func _extract_fixed_reorder_lines(raw_lines_var: Variant) -> PackedStringArray:
	var out: PackedStringArray = PackedStringArray()
	if raw_lines_var is String:
		var text_val: String = String(raw_lines_var).replace("\r\n", "\n").replace("\r", "\n")
		while text_val.ends_with("\n"):
			text_val = text_val.substr(0, text_val.length() - 1)
		if text_val == "":
			return out
		for line: String in text_val.split("\n"):
			out.append(line)
		return out
	if raw_lines_var is Array:
		var raw_lines: Array = raw_lines_var
		for line_var: Variant in raw_lines:
			out.append(str(line_var))
	return out


func _add_fixed_reorder_block(raw_lines_var: Variant, caption_text: String) -> void:
	var raw_lines: PackedStringArray = _extract_fixed_reorder_lines(raw_lines_var)
	if raw_lines.is_empty():
		return
	var caption := Label.new()
	caption.text = caption_text
	caption.add_theme_font_size_override("font_size", SFTheme.scaled_size(13, _ui_scale))
	caption.add_theme_color_override("font_color", SFTheme.MUTED)
	_fixed_reorder_captions.append(caption)
	_answer_container.add_child(caption)

	var lines_packed: PackedStringArray = PackedStringArray()
	for line_text: String in raw_lines:
		lines_packed.append(format_choice_text(line_text))
	var block := PanelContainer.new()
	block.add_theme_stylebox_override("panel", SFTheme.box(Color(SFTheme.PANEL, 0.7), Color(SFTheme.MUTED, 0.5)))
	_answer_container.add_child(block)
	var lbl := Label.new()
	lbl.text = "\n".join(lines_packed)
	lbl.add_theme_font_override("font", SFTheme.code_font())
	lbl.add_theme_font_size_override("font_size", maxi(12, _code_font_size - 2))
	lbl.add_theme_color_override("font_color", SFTheme.MUTED)
	_fixed_reorder_code_labels.append(lbl)
	block.add_child(lbl)


func _show_summary() -> void:
	is_summary = true
	_question_section.visible = false
	_summary_section.visible = true
	_update_progress_label()

	var summary: Dictionary = QuizEvaluator.summarize_session(item_results)
	var passed: bool = bool(summary.get("passed", false))
	var total: int = int(summary.get("total", 0))
	var first_try_cnt: int = int(summary.get("first_try_count", 0))
	var retried_cnt: int = int(summary.get("retried_count", 0))
	var revealed_cnt: int = int(summary.get("revealed_count", 0))

	var headline: String = ""
	var sub_msg: String = ""
	if passed and task_passed:
		headline = "★ レッスンクリア！"
		sub_msg = "課題の採点と理解度クイズの両方に合格しました。"
		summary_label.add_theme_color_override("font_color", SFTheme.SUCCESS)
	elif passed:
		headline = "✓ 理解度チェック合格！"
		sub_msg = "全問を答えを見ずに1回で正解しました。あとは課題の「採点」に合格するとレッスンクリアです。"
		summary_label.add_theme_color_override("font_color", SFTheme.SUCCESS)
	else:
		headline = "▲ もう一度挑戦しよう"
		sub_msg = "全問を答えを見ずに1回で正解すると合格になります。"
		summary_label.add_theme_color_override("font_color", SFTheme.WARN)

	summary_label.text = "%s\n\n%s\n\n・1回で正解：%d / %d 問\n・間違えてから正解：%d 問\n・答えを見た：%d 問" % [
		headline,
		sub_msg,
		first_try_cnt,
		total,
		retried_cnt,
		revealed_cnt,
	]
	if is_inside_tree():
		if passed:
			finish_button.grab_focus()
		else:
			retry_button.grab_focus()
	if not _session_recorded:
		_session_recorded = true
		session_completed.emit(get_result())


func _clear_answer_container() -> void:
	answer_edit = null
	_answer_hint_label = null
	_reorder_code_labels = []
	_fixed_reorder_captions = []
	_fixed_reorder_code_labels = []
	choice_buttons = []
	reorder_up_buttons = []
	reorder_down_buttons = []
	if _answer_container == null:
		return
	for child: Node in _answer_container.get_children():
		_answer_container.remove_child(child)
		child.queue_free()


func _on_abort_pressed() -> void:
	close(not is_summary and not questions.is_empty())


func _on_submit_pressed() -> void:
	if questions.is_empty():
		return
	var qtype: String = str(current_question().get("type", ""))
	if qtype == "predict_output":
		submit_text_answer()
	elif qtype == "reorder":
		submit_reorder_answer()


func _focus_active_control() -> void:
	if not is_inside_tree():
		return
	if is_summary:
		var summary: Dictionary = QuizEvaluator.summarize_session(item_results)
		if bool(summary.get("passed", false)):
			finish_button.grab_focus()
		else:
			retry_button.grab_focus()
		return
	if questions.is_empty():
		abort_button.grab_focus()
		return
	if current_solved:
		next_button.grab_focus()
		return
	var qtype: String = str(current_question().get("type", ""))
	if qtype == "predict_output" and answer_edit != null:
		answer_edit.grab_focus()
	elif not choice_buttons.is_empty():
		for btn: Button in choice_buttons:
			if not btn.disabled:
				btn.grab_focus()
				return
	elif qtype == "reorder":
		for btn: Button in reorder_down_buttons:
			if not btn.disabled:
				btn.grab_focus()
				return
		submit_button.grab_focus()


func _focus_after_mistake(qtype: String) -> void:
	if not is_inside_tree():
		return
	if qtype == "predict_output" and answer_edit != null:
		answer_edit.grab_focus()
	elif qtype == "choice" or qtype == "fill_blank" or qtype == "error_cause":
		for btn: Button in choice_buttons:
			if not btn.disabled:
				btn.grab_focus()
				return


func _update_panel_width() -> void:
	if panel_container == null:
		return
	var vp: Viewport = get_viewport()
	if vp == null:
		return
	var vp_w: float = vp.get_visible_rect().size.x
	if vp_w > 0.0:
		panel_container.custom_minimum_size = Vector2(clampf(vp_w - 48.0, 320.0, 800.0), 0.0)


func _mark_input_handled() -> void:
	if not is_inside_tree():
		return
	var vp: Viewport = get_viewport()
	if vp != null:
		vp.set_input_as_handled()


static func _keycode_to_choice_index(keycode: Key) -> int:
	var idx: int = CHOICE_NUMBER_KEYS.find(keycode)
	if idx >= 0:
		return idx
	return CHOICE_KEYPAD_KEYS.find(keycode)


static func _make_button(text: String) -> Button:
	var button := Button.new()
	button.text = text
	button.custom_minimum_size = Vector2(0, 38)
	return button


static func _make_rng() -> RandomNumberGenerator:
	var rng := RandomNumberGenerator.new()
	rng.randomize()
	return rng
