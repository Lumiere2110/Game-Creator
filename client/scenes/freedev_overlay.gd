class_name FreeDevOverlay
extends Control
## 自由開発モードの設定画面とお題画面の共通部分。エディタの上に重ねて表示し、Esc で閉じる。

signal closed

## 設定画面で選んだ文字の倍率。main.gd が設定を反映するときに入れる。
static var ui_scale: float = 1.0

var body: VBoxContainer = null
var footer: HBoxContainer = null
var close_button: Button = null


func build_frame(title: String) -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var shade := ColorRect.new()
	shade.color = Color(0.0, 0.0, 0.0, 0.65)
	shade.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(shade)
	var margin := MarginContainer.new()
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	for edge: String in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + edge, 28)
	add_child(margin)
	var panel := PanelContainer.new()
	panel.add_theme_stylebox_override("panel", SFTheme.box(Color(SFTheme.PANEL, 0.98), SFTheme.ACCENT))
	margin.add_child(panel)
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 10)
	panel.add_child(column)
	column.add_child(make_label(title, 24, SFTheme.ACCENT))
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.follow_focus = true
	column.add_child(scroll)
	body = VBoxContainer.new()
	body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body.add_theme_constant_override("separation", 8)
	scroll.add_child(body)
	footer = HBoxContainer.new()
	footer.add_theme_constant_override("separation", 10)
	column.add_child(footer)
	close_button = make_button("閉じる", close)


func close() -> void:
	closed.emit()


func _shortcut_input(event: InputEvent) -> void:
	var key: InputEventKey = event as InputEventKey
	if key != null and key.pressed and not key.echo and key.keycode == KEY_ESCAPE:
		get_viewport().set_input_as_handled()
		close()


static func make_label(text: String, size: int = 16, color: Color = SFTheme.TEXT) -> Label:
	var label := Label.new()
	label.text = text
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	label.add_theme_font_size_override("font_size", SFTheme.scaled_size(size, ui_scale))
	label.add_theme_color_override("font_color", color)
	return label


static func make_button(text: String, action: Callable) -> Button:
	var button := Button.new()
	button.text = text
	button.custom_minimum_size = Vector2(0, 40)
	button.pressed.connect(action)
	return button


## choices は {値: 表示名}。選んだ値は selected_value() で読む。
static func make_option(choices: Dictionary, selected: String) -> OptionButton:
	var option := OptionButton.new()
	for key: Variant in choices:
		option.add_item(str(choices[key]))
		option.set_item_metadata(option.item_count - 1, str(key))
		if str(key) == selected:
			option.select(option.item_count - 1)
	return option


static func selected_value(option: OptionButton) -> String:
	return str(option.get_selected_metadata())


static func make_spin(value: int, low: int, high: int) -> SpinBox:
	var spin := SpinBox.new()
	spin.min_value = low
	spin.max_value = high
	spin.step = 1
	spin.value = value
	spin.custom_minimum_size = Vector2(90, 0)
	# 人が打っている途中かどうかを覚える（text_changed は、コードから値を変えたときには出ない）
	spin.get_line_edit().text_changed.connect(func(_text: String) -> void: spin.set_meta("typing", true))
	spin.value_changed.connect(func(_value: float) -> void: spin.set_meta("typing", false))
	return spin


## 数字を打ってすぐボタンを押したときに、その数字を値に入れる。
## 打っていないときに apply() を呼ぶと、欄に残った古い文字で値が戻ることがあるので呼ばない。
static func commit_spin(spin: SpinBox) -> void:
	if bool(spin.get_meta("typing", false)):
		spin.apply()
		spin.set_meta("typing", false)
