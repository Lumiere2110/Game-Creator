class_name GamePanel
extends VBoxContainer
## ゲーム盤面とスコア・ティック・シード・速度の操作パネル。

signal seed_changed(new_seed: int)
signal tick_ms_changed(new_tick_ms: int)
signal direction_input(dir_name: String)

var game: GridGame = null
var canvas: GridCanvas = null
var score_label: Label = null
var tick_label: Label = null
var state_label: Label = null
var seed_spin: SpinBox = null
var speed_slider: HSlider = null
var speed_label: Label = null
var hint_label: Label = null
var hud_label: Label = null

var _default_seed: int = 42
var _default_tick_ms: int = 180
var _min_tick_ms: int = 60
var _max_tick_ms: int = 600
var _reduce_motion: bool = false
var _ui_scale: float = 1.0
var _seed_caption: Label = null
var _speed_caption: Label = null


func _ready() -> void:
	if canvas != null:
		canvas.focus_mode = Control.FOCUS_ALL
		_apply_canvas_reduce_motion()


func setup(p_game: GridGame, genre_config: Dictionary) -> void:
	game = p_game
	_default_seed = int(genre_config.get("default_seed", 42))
	var timing_var: Variant = genre_config.get("timing", {})
	if timing_var is Dictionary:
		var timing: Dictionary = timing_var
		_default_tick_ms = int(timing.get("default_tick_ms", 180))
		_min_tick_ms = maxi(20, int(timing.get("min_tick_ms", 60)))
		_max_tick_ms = maxi(_min_tick_ms, int(timing.get("max_tick_ms", 600)))
	_build_ui()
	refresh("")


func _build_ui() -> void:
	add_theme_constant_override("separation", 6)
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL

	# ステータス行（スコア・ティック・状態）
	var info_bar := HBoxContainer.new()
	info_bar.add_theme_constant_override("separation", 10)
	add_child(info_bar)

	score_label = _make_label("スコア: 0", SFTheme.ACCENT)
	info_bar.add_child(score_label)

	tick_label = _make_label("ティック: 0", SFTheme.TEXT)
	info_bar.add_child(tick_label)

	state_label = _make_label("待機中", SFTheme.MUTED)
	state_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	state_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	state_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	info_bar.add_child(state_label)

	hud_label = _make_label("", SFTheme.TEXT)
	hud_label.visible = game.hud_text() != ""
	hud_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	add_child(hud_label)

	# 盤面キャンバス
	var canvas_frame := PanelContainer.new()
	canvas_frame.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	canvas_frame.size_flags_vertical = Control.SIZE_EXPAND_FILL
	canvas_frame.add_theme_stylebox_override("panel", SFTheme.box(SFTheme.BG, SFTheme.ACCENT_DIM, 1, 4))
	add_child(canvas_frame)

	canvas = ScoutCanvas.new() if game is ScoutGame else SnakeCanvas.new()
	canvas.set_game(game)
	canvas.gui_input.connect(_on_canvas_gui_input)
	canvas_frame.add_child(canvas)
	canvas.focus_mode = Control.FOCUS_ALL
	_apply_canvas_reduce_motion()

	# シード・速度バー
	var ctrl_bar := HBoxContainer.new()
	ctrl_bar.add_theme_constant_override("separation", 6)
	add_child(ctrl_bar)

	_seed_caption = _make_label("シード:", SFTheme.MUTED)
	ctrl_bar.add_child(_seed_caption)
	seed_spin = SpinBox.new()
	seed_spin.min_value = 0
	seed_spin.max_value = 999999
	seed_spin.step = 1
	seed_spin.value = _default_seed
	seed_spin.custom_minimum_size = Vector2(76, 0)
	seed_spin.value_changed.connect(_on_seed_value_changed)
	ctrl_bar.add_child(seed_spin)

	_speed_caption = _make_label("間隔:", SFTheme.MUTED)
	ctrl_bar.add_child(_speed_caption)
	speed_slider = HSlider.new()
	speed_slider.min_value = _min_tick_ms
	speed_slider.max_value = _max_tick_ms
	speed_slider.step = 10
	speed_slider.value = _default_tick_ms
	speed_slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	speed_slider.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	speed_slider.value_changed.connect(_on_speed_value_changed)
	ctrl_bar.add_child(speed_slider)

	speed_label = _make_label("%d ms" % _default_tick_ms, SFTheme.TEXT)
	speed_label.custom_minimum_size = Vector2(54, 0)
	ctrl_bar.add_child(speed_label)

	hint_label = _make_label(game.hint_text(), SFTheme.MUTED)
	hint_label.add_theme_font_size_override("font_size", SFTheme.scaled_size(13, _ui_scale))
	hint_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	add_child(hint_label)
	apply_ui_scale(_ui_scale)


func get_seed_value() -> int:
	if seed_spin != null:
		seed_spin.apply()
		return int(seed_spin.value)
	return _default_seed


func get_tick_ms() -> int:
	return int(speed_slider.value) if speed_slider != null else _default_tick_ms


## 作品の設定に合わせて間隔を変える。
func set_tick_ms(value: int) -> void:
	if speed_slider != null:
		speed_slider.value = value


func set_controls_locked(locked: bool) -> void:
	if seed_spin != null:
		seed_spin.editable = not locked


func apply_reduce_motion(enabled: bool) -> void:
	_reduce_motion = enabled
	_apply_canvas_reduce_motion()


func _apply_canvas_reduce_motion() -> void:
	if canvas == null:
		return
	for prop: Dictionary in canvas.get_property_list():
		if str(prop.get("name", "")) == "reduce_motion":
			canvas.set("reduce_motion", _reduce_motion)
			break


func apply_ui_scale(ui_scale: float) -> void:
	_ui_scale = clampf(ui_scale, 0.9, 1.4)
	var body_sz: int = SFTheme.scaled_size(14, _ui_scale)
	for lbl: Label in [score_label, tick_label, state_label, hud_label, speed_label, _seed_caption, _speed_caption]:
		if lbl != null:
			lbl.add_theme_font_size_override("font_size", body_sz)
	if hint_label != null:
		hint_label.add_theme_font_size_override("font_size", SFTheme.scaled_size(13, _ui_scale))


func refresh(error_overlay: String = "", is_paused: bool = false) -> void:
	if game == null:
		return
	if score_label != null:
		score_label.text = "スコア: %d" % game.score
	if tick_label != null:
		tick_label.text = "ティック: %d" % game.tick
	if hud_label != null:
		hud_label.text = game.hud_text()
	if state_label != null:
		var status_text: String = "○ 待機中"
		var status_color: Color = SFTheme.MUTED
		match game.status:
			"running":
				if is_paused:
					status_text = "Ⅱ 一時停止"
					status_color = SFTheme.WARN
				else:
					status_text = "▶ 実行中"
					status_color = SFTheme.SUCCESS
			"clear":
				status_text = "★ クリア！"
				status_color = SFTheme.SUCCESS
			"gameover":
				status_text = "■ 終了（%s）" % game.end_reason_label()
				status_color = SFTheme.WARN
			"stopped":
				status_text = "■ 停止"
				status_color = SFTheme.MUTED
			"error":
				status_text = "▲ エラーで停止"
				status_color = SFTheme.ERROR
		state_label.text = status_text
		state_label.add_theme_color_override("font_color", status_color)
	if canvas != null:
		canvas.error_overlay_text = error_overlay
		canvas.queue_redraw()


func _on_seed_value_changed(new_value: float) -> void:
	seed_changed.emit(int(new_value))


func _on_speed_value_changed(new_value: float) -> void:
	var ms: int = int(new_value)
	if speed_label != null:
		speed_label.text = "%d ms" % ms
	tick_ms_changed.emit(ms)


func _on_canvas_gui_input(event: InputEvent) -> void:
	var key := event as InputEventKey
	if key == null or not key.pressed or key.echo:
		return
	if key.is_command_or_control_pressed():
		return
	var dir_name: String = game.action_for_key(key.keycode)
	if dir_name != "":
		direction_input.emit(dir_name)
		canvas.accept_event()


func _make_label(text: String, color: Color) -> Label:
	var label := Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", 14)
	label.add_theme_color_override("font_color", color)
	return label
