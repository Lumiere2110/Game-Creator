class_name PracticePanel
extends Control
## エラーの類似問題。エラーを直した後に、分かったかどうかを確かめる（段階4）。
##
## 1. 直すのは何行目か選ぶ（エラーが表示される行と、原因の行が違うこともある）
## 2. その行をどう直すか、選択肢から選ぶ
## 問題と答えは errors.json の practice にあり、検証ツールで「正解の選択肢だけで直る」ことを確かめてある。

signal closed(result: Dictionary)

const ERROR_LINE_COLOR := Color(1.0, 0.36, 0.48, 0.22)

var entry: Dictionary = {}
var item: Dictionary = {}
var step := 1  # 1：行を選ぶ / 2：直し方を選ぶ / 3：終わり
var mistakes := 0
## 1回も間違えずに正解したか。
var solved_first_try := false

var scroll_container: ScrollContainer
var panel_container: PanelContainer
var intro_label: Label
var code_view: CodeEdit
var question_label: Label
var feedback_label: Label
var line_buttons: Array[Button] = []
var choice_buttons: Array[Button] = []
var _choices_box: VBoxContainer
var _lines_box: HFlowContainer
var _close_button: Button
var _title_label: Label
var _emitted_closed: bool = false


func _ready() -> void:
	_update_panel_width()
	var vp: Viewport = get_viewport()
	if vp != null and not vp.size_changed.is_connected(_update_panel_width):
		vp.size_changed.connect(_update_panel_width)
	_focus_current_step()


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


func apply_font_sizes(ui_scale: float, code_font_size: int) -> void:
	if _title_label != null:
		_title_label.add_theme_font_size_override("font_size", SFTheme.scaled_size(22, ui_scale))
	if question_label != null:
		question_label.add_theme_font_size_override("font_size", SFTheme.scaled_size(18, ui_scale))
	if code_view != null:
		code_view.add_theme_font_size_override("font_size", SettingsStore.sanitize_code_font_size(code_font_size))


func setup(p_entry: Dictionary, p_item: Dictionary, highlighter: SyntaxHighlighter = null) -> void:
	entry = p_entry
	item = p_item
	_emitted_closed = false
	_build(highlighter)


func fix_line() -> int:
	return int(item.get("fix_line", 0))


## 現在の結果（理解度の記録へ渡す用）。
func get_result() -> Dictionary:
	return {
		"error_name": str(entry.get("name", "")),
		"cleared": step == 3,
		"solved_first_try": solved_first_try,
		"mistakes": mistakes,
		"step": step,
	}


## 結果を添えてパネルを閉じる（二重発火しない）。
func close() -> void:
	if _emitted_closed:
		return
	_emitted_closed = true
	closed.emit(get_result())


## 選択肢のボタン表示用。タブ文字は空白と見分けにくいため [Tab] で可視化する。
static func format_choice_text(choice: String) -> String:
	return choice.replace("\t", "[Tab]")


## 行を選ぶ（1 から数える）。正しければ直し方の選択に進む。
func choose_line(line_number: int) -> bool:
	if step != 1 or line_number < 1 or line_number > line_buttons.size():
		return false
	if line_number == fix_line():
		step = 2
		feedback_label.text = "✓ そうです。%d 行目を直します。" % line_number
		feedback_label.add_theme_color_override("font_color", SFTheme.SUCCESS)
		code_view.set_line_background_color(line_number - 1, Color(SFTheme.ACCENT, 0.18))
		for button in line_buttons:
			button.disabled = true
		question_label.text = "%d 行目をどう直す？" % line_number
		_choices_box.visible = true
		_focus_current_step()
		return true
	mistakes += 1
	feedback_label.text = "▲ その行ではありません。エラーが表示された行と、原因がある行が違うこともあります。"
	feedback_label.add_theme_color_override("font_color", SFTheme.WARN)
	return false


## 直し方を選ぶ（choices の番号）。
func choose_fix(index: int) -> bool:
	if step != 2 or index < 0 or index >= choice_buttons.size():
		return false
	if choice_buttons[index].disabled:
		return false
	if index == int(item.get("answer", -1)):
		step = 3
		solved_first_try = mistakes == 0
		feedback_label.text = ("✓ 正解！ " if solved_first_try else "✓ 正解。") + str(item.get("explanation", ""))
		feedback_label.add_theme_color_override("font_color", SFTheme.SUCCESS)
		for button in choice_buttons:
			button.disabled = true
		question_label.text = "★ 類似問題をクリアしました。"
		_close_button.text = "閉じる"
		_focus_current_step()
		return true
	mistakes += 1
	choice_buttons[index].disabled = true
	feedback_label.text = "▲ 違います。その直し方では、まだエラーが出るか、結果が変わってしまいます。"
	feedback_label.add_theme_color_override("font_color", SFTheme.WARN)
	_focus_current_step()
	return false


func _build(highlighter: SyntaxHighlighter) -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var shade := ColorRect.new()
	shade.color = Color(0, 0, 0, 0.6)
	shade.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(shade)
	scroll_container = ScrollContainer.new()
	scroll_container.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	scroll_container.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll_container.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	scroll_container.follow_focus = true
	add_child(scroll_container)
	var margin := MarginContainer.new()
	margin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	margin.size_flags_vertical = Control.SIZE_EXPAND_FILL
	for edge in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + edge, 24)
	scroll_container.add_child(margin)
	var center := CenterContainer.new()
	center.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	center.size_flags_vertical = Control.SIZE_EXPAND_FILL
	margin.add_child(center)
	panel_container = PanelContainer.new()
	panel_container.custom_minimum_size = Vector2(760, 0)
	panel_container.add_theme_stylebox_override("panel", SFTheme.box(Color(SFTheme.PANEL, 0.96), SFTheme.ACCENT))
	center.add_child(panel_container)
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 10)
	panel_container.add_child(column)

	_title_label = Label.new()
	_title_label.text = "類似問題：%s（%s）" % [str(entry.get("name", "")), str(entry.get("title", ""))]
	_title_label.add_theme_font_size_override("font_size", 22)
	_title_label.add_theme_color_override("font_color", SFTheme.ACCENT)
	column.add_child(_title_label)
	intro_label = Label.new()
	intro_label.text = "このコードを実行すると %s になります。" % str(entry.get("name", ""))
	var err_line: Variant = item.get("error_line")
	if err_line != null:
		intro_label.text += "（%d 行目でエラーが表示されます）" % int(err_line)
	if item.has("stdin"):
		intro_label.text += "（入力：%s）" % str(item.get("stdin", "")).strip_edges().replace("\n", " ⏎ ")
	intro_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	column.add_child(intro_label)

	var choices: Array = item.get("choices", [])
	var code_text := str(item.get("code", "")).strip_edges(false, true)
	var has_tabs := "\t" in code_text
	if not has_tabs:
		for choice in choices:
			if "\t" in str(choice):
				has_tabs = true
				break
	if has_tabs:
		intro_label.text += "\n※ タブ文字はコードでは記号、選択肢では [Tab] で表示しています。"

	code_view = CodeEdit.new()
	code_view.text = code_text
	code_view.editable = false
	code_view.gutters_draw_line_numbers = true
	code_view.draw_tabs = true
	code_view.draw_spaces = has_tabs
	code_view.custom_minimum_size = Vector2(0, mini(40 + 26 * code_view.get_line_count(), 260))
	code_view.add_theme_font_override("font", SFTheme.code_font())
	code_view.add_theme_font_size_override("font_size", 18)
	if highlighter != null:
		code_view.syntax_highlighter = highlighter
	if err_line != null:
		var err_index := int(err_line) - 1
		if err_index >= 0 and err_index < code_view.get_line_count():
			code_view.set_line_background_color(err_index, ERROR_LINE_COLOR)
	column.add_child(code_view)

	question_label = Label.new()
	question_label.text = "直すのは何行目？"
	question_label.add_theme_font_size_override("font_size", 18)
	column.add_child(question_label)

	_lines_box = HFlowContainer.new()
	_lines_box.add_theme_constant_override("h_separation", 8)
	column.add_child(_lines_box)
	for i in code_view.get_line_count():
		var button := _button("%d 行目" % (i + 1))
		button.pressed.connect(choose_line.bind(i + 1))
		line_buttons.append(button)
		_lines_box.add_child(button)

	_choices_box = VBoxContainer.new()
	_choices_box.visible = false
	column.add_child(_choices_box)
	for i in choices.size():
		var button := _button(format_choice_text(str(choices[i])))
		button.alignment = HORIZONTAL_ALIGNMENT_LEFT
		button.add_theme_font_override("font", SFTheme.code_font())
		button.pressed.connect(choose_fix.bind(i))
		choice_buttons.append(button)
		_choices_box.add_child(button)

	feedback_label = Label.new()
	feedback_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	column.add_child(feedback_label)
	_close_button = _button("あとでやる")
	_close_button.pressed.connect(close)
	column.add_child(_close_button)


func _update_panel_width() -> void:
	if panel_container == null:
		return
	var vp: Viewport = get_viewport()
	if vp == null:
		return
	var vp_w: float = vp.get_visible_rect().size.x
	if vp_w > 0.0:
		panel_container.custom_minimum_size = Vector2(clampf(vp_w - 48.0, 320.0, 760.0), 0.0)


func _focus_current_step() -> void:
	if not is_inside_tree():
		return
	if step == 1:
		for btn: Button in line_buttons:
			if not btn.disabled:
				btn.grab_focus()
				return
	elif step == 2:
		for btn: Button in choice_buttons:
			if not btn.disabled:
				btn.grab_focus()
				return
	if _close_button != null:
		_close_button.grab_focus()


func _mark_input_handled() -> void:
	if not is_inside_tree():
		return
	var vp: Viewport = get_viewport()
	if vp != null:
		vp.set_input_as_handled()


func _button(text: String) -> Button:
	var button := Button.new()
	button.text = text
	button.custom_minimum_size = Vector2(0, 36)
	return button
