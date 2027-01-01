class_name AboutPanel
extends Control
## 「このアプリについて・ライセンス」画面。
## アプリの版、Godot の Engine.get_license_text() / Engine.get_copyright_info()、
## 同梱の THIRD_PARTY_LICENSES.txt を表示する。

signal closed

const TAB_THIRD_PARTY := "third_party"
const TAB_GODOT_LICENSE := "godot_license"
const TAB_GODOT_COPYRIGHT := "godot_copyright"

var active_tab: String = TAB_THIRD_PARTY
var third_party_path: String = ""

var panel_container: PanelContainer = null
var version_label: Label = null
var third_party_tab_button: Button = null
var godot_license_tab_button: Button = null
var godot_copyright_tab_button: Button = null
var content_view: TextEdit = null
var close_button: Button = null

var _title_label: Label = null
var _built: bool = false
var _emitted_closed: bool = false
var _cached_copyright_text: String = ""


func setup(p_third_party_path: String = "") -> void:
	third_party_path = p_third_party_path if p_third_party_path != "" else find_third_party_license_path()
	_emitted_closed = false
	_ensure_built()
	_update_version_info()
	select_tab(TAB_THIRD_PARTY)


func apply_ui_scale(ui_scale: float) -> void:
	if _title_label != null:
		_title_label.add_theme_font_size_override("font_size", SFTheme.scaled_size(24, ui_scale))
	if content_view != null:
		content_view.add_theme_font_size_override("font_size", SFTheme.scaled_size(14, ui_scale))


func _ready() -> void:
	if _built:
		_update_panel_width()
		var vp: Viewport = get_viewport()
		if vp != null and not vp.size_changed.is_connected(_update_panel_width):
			vp.size_changed.connect(_update_panel_width)
		if third_party_tab_button != null:
			third_party_tab_button.grab_focus()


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


func select_tab(tab_id: String) -> void:
	active_tab = tab_id
	_update_tab_buttons()
	if content_view == null:
		return
	match tab_id:
		TAB_THIRD_PARTY:
			content_view.text = load_third_party_licenses_text(third_party_path)
		TAB_GODOT_LICENSE:
			content_view.text = Engine.get_license_text()
		TAB_GODOT_COPYRIGHT:
			if _cached_copyright_text == "":
				_cached_copyright_text = format_godot_copyright_info()
			content_view.text = _cached_copyright_text
		_:
			content_view.text = ""
	content_view.scroll_vertical = 0


func close() -> void:
	if _emitted_closed:
		return
	_emitted_closed = true
	closed.emit()


## THIRD_PARTY_LICENSES.txt を探す。書き出し後は実行ファイルの隣、開発中はリポジトリ直下。
static func find_third_party_license_path() -> String:
	var candidates: Array[String] = [
		OS.get_executable_path().get_base_dir().path_join("THIRD_PARTY_LICENSES.txt"),
		ProjectSettings.globalize_path("res://").path_join("../THIRD_PARTY_LICENSES.txt").simplify_path(),
		"res://THIRD_PARTY_LICENSES.txt",  # ブラウザー版
	]
	for path: String in candidates:
		if FileAccess.file_exists(path):
			return path
	return ""


## THIRD_PARTY_LICENSES.txt の本文をそのまま読み込む（記憶でライセンス文面を作らない）。
static func load_third_party_licenses_text(path: String) -> String:
	if path != "" and FileAccess.file_exists(path):
		var text: String = FileAccess.get_file_as_string(path)
		if text.strip_edges() != "":
			return text
	return (
		"同梱の THIRD_PARTY_LICENSES.txt が見つかりませんでした。\n"
		+ "配布版では実行ファイルと同じフォルダに THIRD_PARTY_LICENSES.txt が同梱されます。\n"
		+ "Godot Engine のライセンスと著作権情報は上のタブから確認できます。"
	)


## Engine.get_copyright_info() を読みやすい一覧テキストに整形する。
static func format_godot_copyright_info() -> String:
	var entries: Array[Dictionary] = Engine.get_copyright_info()
	var lines: PackedStringArray = PackedStringArray()
	for entry: Dictionary in entries:
		var comp_name: String = str(entry.get("name", ""))
		if comp_name != "":
			lines.append("■ " + comp_name)
		var parts_var: Variant = entry.get("parts", [])
		if parts_var is Array:
			var parts: Array = parts_var
			for part_var: Variant in parts:
				if not (part_var is Dictionary):
					continue
				var part: Dictionary = part_var
				var lic: String = str(part.get("license", ""))
				if lic != "":
					lines.append("  ライセンス: " + lic)
				var holders_var: Variant = part.get("copyright", [])
				if holders_var is Array:
					var holders: Array = holders_var
					for holder_var: Variant in holders:
						lines.append("  Copyright: " + str(holder_var))
		lines.append("")
	return "\n".join(lines).strip_edges()


func _ensure_built() -> void:
	if _built:
		return
	_built = true
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

	var shade := ColorRect.new()
	shade.color = Color(0.0, 0.0, 0.0, 0.65)
	shade.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(shade)

	var margin := MarginContainer.new()
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	for edge: String in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + edge, 24)
	add_child(margin)

	var center := CenterContainer.new()
	center.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	center.size_flags_vertical = Control.SIZE_EXPAND_FILL
	margin.add_child(center)

	panel_container = PanelContainer.new()
	panel_container.custom_minimum_size = Vector2(820, 520)
	panel_container.add_theme_stylebox_override("panel", SFTheme.box(Color(SFTheme.PANEL, 0.96), SFTheme.ACCENT))
	center.add_child(panel_container)

	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 12)
	panel_container.add_child(col)

	var title := Label.new()
	_title_label = title
	title.text = "このアプリについて・ライセンス"
	title.add_theme_font_size_override("font_size", 24)
	title.add_theme_color_override("font_color", SFTheme.ACCENT)
	col.add_child(title)

	version_label = Label.new()
	version_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	version_label.add_theme_color_override("font_color", SFTheme.TEXT)
	col.add_child(version_label)

	var tab_flow := HFlowContainer.new()
	tab_flow.add_theme_constant_override("h_separation", 8)
	tab_flow.add_theme_constant_override("v_separation", 8)
	col.add_child(tab_flow)

	third_party_tab_button = _make_button("同梱ライセンス（THIRD_PARTY_LICENSES.txt）")
	third_party_tab_button.pressed.connect(select_tab.bind(TAB_THIRD_PARTY))
	tab_flow.add_child(third_party_tab_button)

	godot_license_tab_button = _make_button("Godot Engine ライセンス")
	godot_license_tab_button.pressed.connect(select_tab.bind(TAB_GODOT_LICENSE))
	tab_flow.add_child(godot_license_tab_button)

	godot_copyright_tab_button = _make_button("Godot Engine 著作権情報")
	godot_copyright_tab_button.pressed.connect(select_tab.bind(TAB_GODOT_COPYRIGHT))
	tab_flow.add_child(godot_copyright_tab_button)

	content_view = TextEdit.new()
	content_view.editable = false
	content_view.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	content_view.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	content_view.size_flags_vertical = Control.SIZE_EXPAND_FILL
	content_view.custom_minimum_size = Vector2(0, 300)
	content_view.add_theme_font_override("font", SFTheme.code_font())
	content_view.add_theme_font_size_override("font_size", 14)
	col.add_child(content_view)

	var footer := HBoxContainer.new()
	footer.alignment = BoxContainer.ALIGNMENT_END
	col.add_child(footer)

	close_button = _make_button("閉じる（Esc）")
	close_button.custom_minimum_size = Vector2(150, 42)
	close_button.pressed.connect(close)
	footer.add_child(close_button)


func _update_version_info() -> void:
	if version_label == null:
		return
	var app_name: String = str(ProjectSettings.get_setting("application/config/name", "Game Creator"))
	var app_ver: String = str(ProjectSettings.get_setting("application/config/version", StartupCheck.DEFAULT_APP_VERSION))
	var engine_ver: Dictionary = Engine.get_version_info()
	var godot_ver: String = str(engine_ver.get("string", ""))
	version_label.text = "%s  版: %s　｜　Godot Engine %s" % [app_name, app_ver, godot_ver]


func _update_tab_buttons() -> void:
	var defs: Array[Dictionary] = [
		{"id": TAB_THIRD_PARTY, "btn": third_party_tab_button, "label": "同梱ライセンス（THIRD_PARTY_LICENSES.txt）"},
		{"id": TAB_GODOT_LICENSE, "btn": godot_license_tab_button, "label": "Godot Engine ライセンス"},
		{"id": TAB_GODOT_COPYRIGHT, "btn": godot_copyright_tab_button, "label": "Godot Engine 著作権情報"},
	]
	for item: Dictionary in defs:
		var btn: Button = item["btn"] as Button
		if btn == null:
			continue
		var selected: bool = str(item["id"]) == active_tab
		btn.text = ("✓ " + str(item["label"])) if selected else str(item["label"])
		if selected:
			btn.add_theme_stylebox_override("normal", SFTheme.box(Color(SFTheme.ACCENT, 0.2), SFTheme.ACCENT, 2, 10))
		else:
			btn.remove_theme_stylebox_override("normal")


func _update_panel_width() -> void:
	if panel_container == null:
		return
	var vp: Viewport = get_viewport()
	if vp == null:
		return
	var rect_size: Vector2 = vp.get_visible_rect().size
	if rect_size.x > 0.0 and rect_size.y > 0.0:
		panel_container.custom_minimum_size = Vector2(
			clampf(rect_size.x - 48.0, 320.0, 820.0),
			clampf(rect_size.y - 48.0, 320.0, 560.0)
		)


func _mark_input_handled() -> void:
	if not is_inside_tree():
		return
	var vp: Viewport = get_viewport()
	if vp != null:
		vp.set_input_as_handled()


static func _make_button(text: String) -> Button:
	var btn := Button.new()
	btn.text = text
	btn.custom_minimum_size = Vector2(0, 40)
	return btn
