class_name SettingsPanel
extends Control
## 設定パネル。画面の文字倍率（90/100/120/140%）・コード文字サイズ（14〜28）・
## 動きを減らす・全画面表示・初回案内の再表示・このアプリについてへの入口を持つ。

signal settings_changed
signal replay_onboarding_requested
signal about_requested
signal closed

const SCALE_OPTIONS: Array = [
	{"percent": 90, "value": 0.9},
	{"percent": 100, "value": 1.0},
	{"percent": 120, "value": 1.2},
	{"percent": 140, "value": 1.4},
]

var settings_store: SettingsStore = null

var scroll_container: ScrollContainer = null
var panel_container: PanelContainer = null
var scale_buttons: Dictionary = {}  # int percent -> Button
var code_font_slider: HSlider = null
var code_font_spin: SpinBox = null
var code_preview_label: Label = null
var reduce_motion_check: CheckButton = null
var fullscreen_check: CheckButton = null
var replay_onboarding_button: Button = null
var about_button: Button = null
var reset_button: Button = null
var close_button: Button = null
var notice_label: Label = null

var _title_label: Label = null
var _built: bool = false
var _updating_controls: bool = false
var _emitted_closed: bool = false


func setup(p_store: SettingsStore) -> void:
	settings_store = p_store
	_emitted_closed = false
	_ensure_built()
	_sync_from_store()


func apply_ui_scale(ui_scale: float) -> void:
	if _title_label != null:
		_title_label.add_theme_font_size_override("font_size", SFTheme.scaled_size(24, ui_scale))


func _ready() -> void:
	if _built:
		_update_panel_width()
		var vp: Viewport = get_viewport()
		if vp != null and not vp.size_changed.is_connected(_update_panel_width):
			vp.size_changed.connect(_update_panel_width)
		_focus_initial()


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


func close() -> void:
	if _emitted_closed:
		return
	_emitted_closed = true
	closed.emit()


func set_ui_scale_percent(percent: int) -> void:
	if settings_store == null or settings_store.is_read_only():
		return
	var scale_val: float = float(percent) / 100.0
	var ok: bool = settings_store.set_value("ui_scale", scale_val)
	_sync_from_store()
	if not ok:
		_show_notice("▲ 設定を保存できませんでした：%s" % settings_store.last_error)
	settings_changed.emit()


func set_code_font_size(size_px: int) -> void:
	if settings_store == null or settings_store.is_read_only():
		return
	var ok: bool = settings_store.set_value("code_font_size", size_px)
	_sync_from_store()
	if not ok:
		_show_notice("▲ 設定を保存できませんでした：%s" % settings_store.last_error)
	settings_changed.emit()


func set_reduce_motion(enabled: bool) -> void:
	if settings_store == null or settings_store.is_read_only():
		return
	var ok: bool = settings_store.set_value("reduce_motion", enabled)
	_sync_from_store()
	if not ok:
		_show_notice("▲ 設定を保存できませんでした：%s" % settings_store.last_error)
	settings_changed.emit()


func set_fullscreen_enabled(enabled: bool) -> void:
	if settings_store == null or settings_store.is_read_only():
		return
	var ok: bool = settings_store.set_value("fullscreen", enabled)
	_sync_from_store()
	if not ok:
		_show_notice("▲ 設定を保存できませんでした：%s" % settings_store.last_error)
	settings_changed.emit()


func _ensure_built() -> void:
	if _built:
		return
	_built = true
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

	var shade := ColorRect.new()
	shade.color = Color(0.0, 0.0, 0.0, 0.65)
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
	for edge: String in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + edge, 24)
	scroll_container.add_child(margin)

	var center := CenterContainer.new()
	center.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	center.size_flags_vertical = Control.SIZE_EXPAND_FILL
	margin.add_child(center)

	panel_container = PanelContainer.new()
	panel_container.custom_minimum_size = Vector2(680, 0)
	panel_container.add_theme_stylebox_override("panel", SFTheme.box(Color(SFTheme.PANEL, 0.96), SFTheme.ACCENT))
	center.add_child(panel_container)

	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 14)
	panel_container.add_child(col)

	var title := Label.new()
	_title_label = title
	title.text = "設定"
	title.add_theme_font_size_override("font_size", 24)
	title.add_theme_color_override("font_color", SFTheme.ACCENT)
	col.add_child(title)

	notice_label = Label.new()
	notice_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	notice_label.add_theme_color_override("font_color", SFTheme.WARN)
	notice_label.visible = false
	col.add_child(notice_label)

	# 1. 画面の文字倍率（90/100/120/140%）
	col.add_child(_section_label("画面の文字の大きさ（倍率）"))
	var scale_flow := HFlowContainer.new()
	scale_flow.add_theme_constant_override("h_separation", 8)
	scale_flow.add_theme_constant_override("v_separation", 8)
	col.add_child(scale_flow)
	for opt_var: Variant in SCALE_OPTIONS:
		var opt: Dictionary = opt_var
		var pct: int = int(opt["percent"])
		var btn := Button.new()
		btn.text = "%d%%" % pct
		btn.custom_minimum_size = Vector2(104, 40)
		btn.pressed.connect(set_ui_scale_percent.bind(pct))
		scale_buttons[pct] = btn
		scale_flow.add_child(btn)

	# 2. コードの文字サイズ（14〜28）
	col.add_child(_section_label("コードの文字サイズ（14〜28 px・エディタで Ctrl+ / Ctrl- / Ctrl+0 も可）"))
	var font_row := HBoxContainer.new()
	font_row.add_theme_constant_override("separation", 10)
	col.add_child(font_row)

	code_font_slider = HSlider.new()
	code_font_slider.min_value = SettingsStore.MIN_CODE_FONT_SIZE
	code_font_slider.max_value = SettingsStore.MAX_CODE_FONT_SIZE
	code_font_slider.step = 1
	code_font_slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	code_font_slider.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	code_font_slider.value_changed.connect(_on_font_slider_changed)
	font_row.add_child(code_font_slider)

	code_font_spin = SpinBox.new()
	code_font_spin.min_value = SettingsStore.MIN_CODE_FONT_SIZE
	code_font_spin.max_value = SettingsStore.MAX_CODE_FONT_SIZE
	code_font_spin.step = 1
	code_font_spin.suffix = " px"
	code_font_spin.custom_minimum_size = Vector2(104, 0)
	code_font_spin.value_changed.connect(_on_font_spin_changed)
	font_row.add_child(code_font_spin)

	var preview_box := PanelContainer.new()
	preview_box.add_theme_stylebox_override("panel", SFTheme.box(Color(SFTheme.BG, 0.92), SFTheme.ACCENT_DIM, 1, 8))
	col.add_child(preview_box)
	code_preview_label = Label.new()
	code_preview_label.text = "print('こんにちは、Game Creator!')"
	code_preview_label.add_theme_font_override("font", SFTheme.code_font())
	code_preview_label.add_theme_color_override("font_color", SFTheme.TEXT)
	preview_box.add_child(code_preview_label)

	col.add_child(HSeparator.new())

	# 3. 動きを減らす / 全画面表示
	reduce_motion_check = CheckButton.new()
	reduce_motion_check.text = "動きを減らす（背景スクロール・走査線・点滅を止める）"
	reduce_motion_check.toggled.connect(_on_reduce_motion_toggled)
	col.add_child(reduce_motion_check)

	fullscreen_check = CheckButton.new()
	fullscreen_check.text = "全画面表示（Alt+Enter でも切り替えられます）"
	fullscreen_check.toggled.connect(_on_fullscreen_toggled)
	col.add_child(fullscreen_check)

	col.add_child(HSeparator.new())

	# 4. 案内・ライセンス・リセット・閉じる
	var extra_flow := HFlowContainer.new()
	extra_flow.add_theme_constant_override("h_separation", 8)
	extra_flow.add_theme_constant_override("v_separation", 8)
	col.add_child(extra_flow)

	replay_onboarding_button = _make_button("初回の案内をもう一度見る")
	replay_onboarding_button.pressed.connect(func() -> void: replay_onboarding_requested.emit())
	extra_flow.add_child(replay_onboarding_button)

	about_button = _make_button("このアプリについて・ライセンス")
	about_button.pressed.connect(func() -> void: about_requested.emit())
	extra_flow.add_child(about_button)

	reset_button = _make_button("表示設定を初期値に戻す")
	reset_button.pressed.connect(_on_reset_defaults_pressed)
	extra_flow.add_child(reset_button)

	var footer := HBoxContainer.new()
	footer.alignment = BoxContainer.ALIGNMENT_END
	col.add_child(footer)
	close_button = _make_button("閉じる（Esc）")
	close_button.custom_minimum_size = Vector2(150, 42)
	close_button.pressed.connect(close)
	footer.add_child(close_button)


func _sync_from_store() -> void:
	if settings_store == null or not _built:
		return
	_updating_controls = true
	var read_only: bool = settings_store.is_read_only()
	var current_scale: float = settings_store.get_ui_scale()
	apply_ui_scale(current_scale)
	var current_pct: int = int(round(current_scale * 100.0))
	for opt_var: Variant in SCALE_OPTIONS:
		var opt: Dictionary = opt_var
		var pct: int = int(opt["percent"])
		var btn: Button = scale_buttons.get(pct) as Button
		if btn == null:
			continue
		var selected: bool = pct == current_pct
		btn.text = ("✓ %d%%" % pct) if selected else ("%d%%" % pct)
		btn.disabled = read_only
		if selected:
			btn.add_theme_stylebox_override("normal", SFTheme.box(Color(SFTheme.ACCENT, 0.2), SFTheme.ACCENT, 2, 10))
		else:
			btn.remove_theme_stylebox_override("normal")

	var code_size: int = settings_store.get_code_font_size()
	code_font_slider.value = code_size
	code_font_slider.editable = not read_only
	code_font_spin.value = code_size
	code_font_spin.editable = not read_only
	code_preview_label.add_theme_font_size_override("font_size", code_size)

	reduce_motion_check.button_pressed = settings_store.get_reduce_motion()
	reduce_motion_check.disabled = read_only
	fullscreen_check.button_pressed = settings_store.get_fullscreen()
	fullscreen_check.disabled = read_only
	reset_button.disabled = read_only

	var load_notice: String = settings_store.get_load_notice()
	if load_notice != "":
		_show_notice("▲ " + load_notice)
	else:
		_show_notice("")
	_updating_controls = false


func _on_font_slider_changed(new_value: float) -> void:
	if _updating_controls:
		return
	set_code_font_size(int(round(new_value)))


func _on_font_spin_changed(new_value: float) -> void:
	if _updating_controls:
		return
	set_code_font_size(int(round(new_value)))


func _on_reduce_motion_toggled(toggled_on: bool) -> void:
	if _updating_controls:
		return
	set_reduce_motion(toggled_on)


func _on_fullscreen_toggled(toggled_on: bool) -> void:
	if _updating_controls:
		return
	set_fullscreen_enabled(toggled_on)


func _on_reset_defaults_pressed() -> void:
	if settings_store == null or settings_store.is_read_only():
		return
	var ok: bool = settings_store.reset_defaults()
	_sync_from_store()
	if not ok:
		_show_notice("▲ 設定を保存できませんでした：%s" % settings_store.last_error)
	settings_changed.emit()


func _show_notice(text: String) -> void:
	if notice_label == null:
		return
	notice_label.text = text
	notice_label.visible = text != ""


func _update_panel_width() -> void:
	if panel_container == null:
		return
	var vp: Viewport = get_viewport()
	if vp == null:
		return
	var vp_w: float = vp.get_visible_rect().size.x
	if vp_w > 0.0:
		panel_container.custom_minimum_size = Vector2(clampf(vp_w - 48.0, 320.0, 680.0), 0.0)


func _focus_initial() -> void:
	if not is_inside_tree():
		return
	if settings_store != null:
		var current_pct: int = int(round(settings_store.get_ui_scale() * 100.0))
		var current_btn: Button = scale_buttons.get(current_pct) as Button
		if current_btn != null and not current_btn.disabled:
			current_btn.grab_focus()
			return
	for opt_var: Variant in SCALE_OPTIONS:
		var opt: Dictionary = opt_var
		var btn: Button = scale_buttons.get(int(opt["percent"])) as Button
		if btn != null and not btn.disabled:
			btn.grab_focus()
			return
	if close_button != null:
		close_button.grab_focus()


func _mark_input_handled() -> void:
	if not is_inside_tree():
		return
	var vp: Viewport = get_viewport()
	if vp != null:
		vp.set_input_as_handled()


static func _section_label(text: String) -> Label:
	var lbl := Label.new()
	lbl.text = text
	lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	lbl.add_theme_color_override("font_color", SFTheme.MUTED)
	return lbl


static func _make_button(text: String) -> Button:
	var btn := Button.new()
	btn.text = text
	btn.custom_minimum_size = Vector2(0, 40)
	return btn
