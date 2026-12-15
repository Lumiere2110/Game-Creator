class_name PracticePanel
extends Control
## エラーの類似問題。エラーを直した後に、分かったかどうかを確かめる（段階4）。
##
## 1. 直すのは何行目か選ぶ（エラーが表示される行と、原因の行が違うこともある）
## 2. その行をどう直すか、選択肢から選ぶ
## 問題と答えは errors.json の practice にあり、検証ツールで「正解の選択肢だけで直る」ことを確かめてある。

signal closed

var entry: Dictionary = {}
var item: Dictionary = {}
var step := 1  # 1：行を選ぶ / 2：直し方を選ぶ / 3：終わり
var mistakes := 0
## 1回も間違えずに正解したか。
var solved_first_try := false

var code_view: CodeEdit
var question_label: Label
var feedback_label: Label
var line_buttons: Array[Button] = []
var choice_buttons: Array[Button] = []
var _choices_box: VBoxContainer
var _lines_box: HFlowContainer
var _close_button: Button


func setup(p_entry: Dictionary, p_item: Dictionary, highlighter: SyntaxHighlighter = null) -> void:
	entry = p_entry
	item = p_item
	_build(highlighter)


func fix_line() -> int:
	return int(item.get("fix_line", 0))


## 行を選ぶ（1 から数える）。正しければ直し方の選択に進む。
func choose_line(line_number: int) -> bool:
	if step != 1:
		return false
	if line_number == fix_line():
		step = 2
		feedback_label.text = "そうです。%d 行目を直します。" % line_number
		feedback_label.add_theme_color_override("font_color", SFTheme.SUCCESS)
		code_view.set_line_background_color(line_number - 1, Color(SFTheme.ACCENT, 0.18))
		for button in line_buttons:
			button.disabled = true
		question_label.text = "%d 行目をどう直す？" % line_number
		_choices_box.visible = true
		return true
	mistakes += 1
	feedback_label.text = "その行ではありません。エラーが表示された行と、原因がある行が違うこともあります。"
	feedback_label.add_theme_color_override("font_color", SFTheme.WARN)
	return false


## 直し方を選ぶ（choices の番号）。
func choose_fix(index: int) -> bool:
	if step != 2:
		return false
	if index == int(item.get("answer", -1)):
		step = 3
		solved_first_try = mistakes == 0
		feedback_label.text = ("正解！ " if solved_first_try else "正解。") + str(item.get("explanation", ""))
		feedback_label.add_theme_color_override("font_color", SFTheme.SUCCESS)
		for button in choice_buttons:
			button.disabled = true
		question_label.text = "類似問題をクリアしました。"
		_close_button.text = "閉じる"
		return true
	mistakes += 1
	choice_buttons[index].disabled = true
	feedback_label.text = "違います。その直し方では、まだエラーが出るか、結果が変わってしまいます。"
	feedback_label.add_theme_color_override("font_color", SFTheme.WARN)
	return false


func _build(highlighter: SyntaxHighlighter) -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var shade := ColorRect.new()
	shade.color = Color(0, 0, 0, 0.6)
	shade.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(shade)
	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(center)
	var panel := PanelContainer.new()
	panel.custom_minimum_size = Vector2(760, 0)
	center.add_child(panel)
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 10)
	panel.add_child(column)

	var title := Label.new()
	title.text = "類似問題：%s（%s）" % [str(entry.get("name", "")), str(entry.get("title", ""))]
	title.add_theme_font_size_override("font_size", 22)
	title.add_theme_color_override("font_color", SFTheme.ACCENT)
	column.add_child(title)
	var intro := Label.new()
	intro.text = "このコードを実行すると %s になります。" % str(entry.get("name", ""))
	if item.has("stdin"):
		intro.text += "（入力：%s）" % str(item.stdin).strip_edges().replace("\n", " ⏎ ")
	intro.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	column.add_child(intro)

	code_view = CodeEdit.new()
	code_view.text = str(item.get("code", "")).strip_edges(false, true)
	code_view.editable = false
	code_view.gutters_draw_line_numbers = true
	code_view.custom_minimum_size = Vector2(0, 40 + 26 * code_view.get_line_count())
	code_view.add_theme_font_override("font", SFTheme.code_font())
	code_view.add_theme_font_size_override("font_size", 18)
	if highlighter != null:
		code_view.syntax_highlighter = highlighter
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
	var choices: Array = item.get("choices", [])
	for i in choices.size():
		var button := _button(str(choices[i]))
		button.alignment = HORIZONTAL_ALIGNMENT_LEFT
		button.add_theme_font_override("font", SFTheme.code_font())
		button.pressed.connect(choose_fix.bind(i))
		choice_buttons.append(button)
		_choices_box.add_child(button)

	feedback_label = Label.new()
	feedback_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	column.add_child(feedback_label)
	_close_button = _button("あとでやる")
	_close_button.pressed.connect(func() -> void: closed.emit())
	column.add_child(_close_button)


func _button(text: String) -> Button:
	var button := Button.new()
	button.text = text
	button.custom_minimum_size = Vector2(0, 36)
	return button
