class_name FreeDevRulePanel
extends FreeDevOverlay
## 作品の盤面・ルール・速さ・見た目・ドローンを変える画面。

## add_drone_code は、update_drone のひな形をコードに足すかどうか。
signal applied(config: Dictionary, add_drone_code: bool)

const NUMBER_FIELDS: Array = [
	["board", "width", "盤面の幅", FreeDevConfig.MIN_WIDTH, FreeDevConfig.MAX_WIDTH],
	["board", "height", "盤面の高さ", FreeDevConfig.MIN_HEIGHT, FreeDevConfig.MAX_HEIGHT],
	["board", "initial_length", "最初の長さ", 1, 8],
	["rules", "points_per_target", "ターゲット1つの点", 1, 100],
	["rules", "growth_per_target", "1つ取ったときに伸びる長さ", 0, 3],
	["rules", "target_count", "同時に出るターゲットの数", 1, 5],
	["rules", "max_ticks", "終わりまでのティック数", 100, 5000],
	["timing", "default_tick_ms", "1ティックの間隔（ミリ秒）", 60, 600],
	["timing", "speed_step_ms", "1つ取るごとに速くなる量（ミリ秒）", 0, 20],
]

var genre_config: Dictionary = {}
var config: Dictionary = {}
var code_has_drone_function: bool = false
var fields: Dictionary = {}
var wall_option: OptionButton = null
var reverse_check: CheckBox = null
var bonus_check: CheckBox = null
var color_option: OptionButton = null
var shape_option: OptionButton = null
var preset_option: OptionButton = null
var map_editor: FreeDevMapEditor = null
var drone_list: VBoxContainer = null
var add_drone_button: Button = null
var drone_code_check: CheckBox = null
var apply_button: Button = null
## 1件は {name, x, y, dir, behavior}（それぞれの入力部品）
var drone_rows: Array[Dictionary] = []
var _is_showing: bool = false


func setup(p_config: Dictionary, p_genre_config: Dictionary, p_code_has_drone_function: bool) -> void:
	genre_config = p_genre_config
	config = FreeDevConfig.sanitize(p_config, genre_config)
	code_has_drone_function = p_code_has_drone_function


func _ready() -> void:
	build_frame("ルールを変える")
	_build_rules()
	_build_map()
	_build_drones()
	apply_button = make_button("この設定にする", apply)
	footer.add_child(apply_button)
	footer.add_child(make_button("標準に戻す", reset_to_default))
	footer.add_child(close_button)
	_show_config()
	var width_field: SpinBox = fields["width"]
	width_field.get_line_edit().grab_focus()


func _build_rules() -> void:
	var grid := GridContainer.new()
	grid.columns = 4
	grid.add_theme_constant_override("h_separation", 14)
	grid.add_theme_constant_override("v_separation", 6)
	body.add_child(grid)
	for field: Array in NUMBER_FIELDS:
		var spin: SpinBox = make_spin(0, int(field[3]), int(field[4]))
		fields[str(field[1])] = spin
		_add_field(grid, str(field[2]), spin)
		if str(field[0]) == "board":
			spin.value_changed.connect(func(_value: float) -> void: _refresh_map())
	wall_option = make_option(FreeDevConfig.WALL_MODES, "solid")
	_add_field(grid, "壁", wall_option)
	color_option = make_option(FreeDevConfig.COLORS, "cyan")
	_add_field(grid, "自機の色", color_option)
	shape_option = make_option(FreeDevConfig.SHAPES, "triangle")
	_add_field(grid, "先頭の形", shape_option)
	reverse_check = CheckBox.new()
	reverse_check.text = "真後ろへ進める"
	body.add_child(reverse_check)
	bonus_check = CheckBox.new()
	bonus_check.text = "ボーナスを出す（%d ティックごとに現れ、%d ティックで消える。点は %d 倍）" % [
		FreeDevGame.BONUS_INTERVAL, FreeDevGame.BONUS_LIFETIME, FreeDevGame.BONUS_MULTIPLIER]
	body.add_child(bonus_check)


func _add_field(grid: GridContainer, text: String, control: Control) -> void:
	grid.add_child(make_label(text, 15))
	control.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	grid.add_child(control)


func _build_map() -> void:
	body.add_child(make_label("障害物", 19, SFTheme.ACCENT))
	body.add_child(make_label(
		"マスをクリックすると置いたり消したりできます。キーボードでは、矢印キーで動かして Space で置きます。自機のいる場所とその少し前には置けません。",
		14, SFTheme.MUTED))
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	body.add_child(row)
	preset_option = make_option(FreeDevConfig.PRESETS, "none")
	row.add_child(preset_option)
	row.add_child(make_button("この配置にする", apply_preset))
	map_editor = FreeDevMapEditor.new()
	map_editor.changed.connect(func() -> void: config = map_editor.config)
	body.add_child(map_editor)


func _build_drones() -> void:
	body.add_child(make_label("ドローン（%d体まで。先頭が触れると終了）" % FreeDevConfig.MAX_DRONES, 19, SFTheme.ACCENT))
	drone_list = VBoxContainer.new()
	body.add_child(drone_list)
	add_drone_button = make_button("ドローンを足す", add_drone)
	add_drone_button.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	body.add_child(add_drone_button)
	drone_code_check = CheckBox.new()
	drone_code_check.text = "コードの最後に update_drone(state, drone) のひな形を足す"
	drone_code_check.button_pressed = true
	body.add_child(drone_code_check)


## config の内容を入力部品に映す。
func _show_config() -> void:
	var shown: Dictionary = config
	_is_showing = true
	for field: Array in NUMBER_FIELDS:
		var section: Dictionary = shown[field[0]]
		var spin: SpinBox = fields[str(field[1])]
		# set_value_no_signal() では欄の文字が古いまま残るので、value に入れて知らせだけ無視する
		spin.value = int(section[field[1]])
	_is_showing = false
	var rules: Dictionary = shown["rules"]
	var look: Dictionary = shown["look"]
	_select(wall_option, str(rules["wall_mode"]))
	_select(color_option, str(look["color"]))
	_select(shape_option, str(look["shape"]))
	reverse_check.button_pressed = bool(rules["allow_reverse"])
	bonus_check.button_pressed = bool(rules["bonus_enabled"])
	_show_drones()
	map_editor.show_config(config, genre_config)


static func _select(option: OptionButton, value: String) -> void:
	for i: int in range(option.item_count):
		if str(option.get_item_metadata(i)) == value:
			option.select(i)


func _show_drones() -> void:
	for child: Node in drone_list.get_children():
		drone_list.remove_child(child)
		child.queue_free()
	drone_rows = []
	var drones: Array = config["drones"]
	for i: int in range(drones.size()):
		var drone: Dictionary = drones[i]
		var pos: Vector2i = FreeDevConfig.to_cell(drone["pos"])
		var row := HFlowContainer.new()
		row.add_theme_constant_override("h_separation", 8)
		var name_edit := LineEdit.new()
		name_edit.text = str(drone["name"])
		name_edit.max_length = FreeDevConfig.MAX_DRONE_NAME
		name_edit.custom_minimum_size = Vector2(150, 0)
		var parts: Dictionary = {
			"name": name_edit,
			"x": make_spin(pos.x, 0, FreeDevConfig.MAX_WIDTH - 1),
			"y": make_spin(pos.y, 0, FreeDevConfig.MAX_HEIGHT - 1),
			"dir": make_option({"up": "上向き", "down": "下向き", "left": "左向き", "right": "右向き"}, str(drone["dir"])),
			"behavior": make_option(FreeDevConfig.BEHAVIORS, str(drone["behavior"])),
		}
		var behavior: OptionButton = parts["behavior"]
		behavior.item_selected.connect(func(_index: int) -> void: _refresh_drone_controls())
		row.add_child(name_edit)
		row.add_child(_small_label("x"))
		row.add_child(parts["x"])
		row.add_child(_small_label("y"))
		row.add_child(parts["y"])
		row.add_child(parts["dir"])
		row.add_child(behavior)
		row.add_child(make_button("外す", remove_drone.bind(i)))
		drone_list.add_child(row)
		drone_rows.append(parts)
	_refresh_drone_controls()


static func _small_label(text: String) -> Label:
	var label: Label = make_label(text, 15, SFTheme.MUTED)
	label.autowrap_mode = TextServer.AUTOWRAP_OFF
	label.size_flags_horizontal = Control.SIZE_FILL
	return label


func _refresh_drone_controls() -> void:
	add_drone_button.disabled = drone_rows.size() >= FreeDevConfig.MAX_DRONES
	drone_code_check.visible = needs_drone_code()


## 自作コードのドローンがいるのに、コードに update_drone がない。
func needs_drone_code() -> bool:
	if code_has_drone_function:
		return false
	for parts: Dictionary in drone_rows:
		if selected_value(parts["behavior"]) == "custom":
			return true
	return false


## 入力部品の内容を読み取り、範囲を直した設定を返す。
func read_config() -> Dictionary:
	var raw: Dictionary = config.duplicate(true)
	for field: Array in NUMBER_FIELDS:
		var spin: SpinBox = fields[str(field[1])]
		raw[field[0]][field[1]] = int(spin.value)
	raw["rules"]["wall_mode"] = selected_value(wall_option)
	raw["rules"]["allow_reverse"] = reverse_check.button_pressed
	raw["rules"]["bonus_enabled"] = bonus_check.button_pressed
	raw["look"] = {"color": selected_value(color_option), "shape": selected_value(shape_option)}
	var drones: Array = []
	for parts: Dictionary in drone_rows:
		var name_edit: LineEdit = parts["name"]
		var x_spin: SpinBox = parts["x"]
		var y_spin: SpinBox = parts["y"]
		drones.append({
			"name": name_edit.text,
			"pos": [int(x_spin.value), int(y_spin.value)],
			"dir": selected_value(parts["dir"]),
			"behavior": selected_value(parts["behavior"]),
		})
	raw["drones"] = drones
	return FreeDevConfig.sanitize(raw, genre_config)


func _refresh_map() -> void:
	if _is_showing:
		return
	config = read_config()
	map_editor.show_config(config, genre_config)


func apply_preset() -> void:
	config = read_config()
	var board: Dictionary = config["board"]
	board["obstacles"] = FreeDevConfig.preset_obstacles(
		selected_value(preset_option), int(board["width"]), int(board["height"]))
	config = FreeDevConfig.sanitize(config, genre_config)
	_show_config()


func add_drone() -> void:
	config = read_config()
	var drones: Array = config["drones"]
	if drones.size() >= FreeDevConfig.MAX_DRONES:
		return
	drones.append({"pos": [2, 2], "dir": "right", "behavior": "patrol_h"})
	config = FreeDevConfig.sanitize(config, genre_config)
	_show_config()
	if is_inside_tree() and not drone_rows.is_empty():
		var last_name: LineEdit = drone_rows[drone_rows.size() - 1]["name"] as LineEdit
		if last_name != null:
			last_name.grab_focus()


func remove_drone(index: int) -> void:
	config = read_config()
	var drones: Array = config["drones"]
	drones.remove_at(index)
	config = FreeDevConfig.sanitize(config, genre_config)
	_show_config()
	if is_inside_tree():
		if add_drone_button != null and not add_drone_button.disabled:
			add_drone_button.grab_focus()
		elif apply_button != null:
			apply_button.grab_focus()


func reset_to_default() -> void:
	config = FreeDevConfig.default_config(genre_config)
	_show_config()


func apply() -> void:
	# 数字を打った直後に押しても、その数字が入るようにする
	for key: String in fields:
		var spin: SpinBox = fields[key]
		commit_spin(spin)
	for parts: Dictionary in drone_rows:
		var x_spin: SpinBox = parts["x"]
		var y_spin: SpinBox = parts["y"]
		commit_spin(x_spin)
		commit_spin(y_spin)
	applied.emit(read_config(), needs_drone_code() and drone_code_check.button_pressed)
