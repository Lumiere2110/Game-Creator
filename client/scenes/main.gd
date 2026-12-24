extends Control
## 起動画面。タイトル → 言語選択 → ジャンル選択 → コース（レッスン一覧）→ 学習画面（コードエディタ）の流れを持つ。

const GRID_SHADER := preload("res://theme/grid_bg.gdshader")

var content := ContentDB.new()
var current_screen: String = ""
var selected_language: Dictionary = {}
var selected_genre: Dictionary = {}
## プレイヤーのコードの保存先（テストでは別の場所にする）。
var project_root: String = ProjectStore.DEFAULT_ROOT

var _screen_root: Control


func _ready() -> void:
	theme = SFTheme.build()
	_build_background()
	_screen_root = Control.new()
	_screen_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(_screen_root)

	if not content.load_catalog():
		show_message("教材データを読み込めませんでした", content.last_error)
		return
	show_title()


func show_title() -> void:
	var column := _begin_screen("title")
	column.add_child(_label("GAME CREATOR", 64, SFTheme.ACCENT))
	column.add_child(_label("コードを書いて、自分の世界を動かせ。", 20, SFTheme.MUTED))
	column.add_child(_spacer(32))
	column.add_child(_button("はじめる", show_language_select))
	column.add_child(_button("終了", func() -> void: get_tree().quit()))


func show_language_select() -> void:
	var column := _begin_screen("language_select")
	column.add_child(_label("言語を選ぶ", 32, SFTheme.ACCENT))
	column.add_child(_spacer(16))
	for language in content.get_languages():
		var button := _entry_button(language)
		button.pressed.connect(func() -> void: show_genre_select(language))
		column.add_child(button)
	column.add_child(_spacer(16))
	column.add_child(_button("戻る", show_title))


func show_genre_select(language: Dictionary) -> void:
	selected_language = language
	var column := _begin_screen("genre_select")
	column.add_child(_label("%s で作るものを選ぶ" % language.get("name", ""), 32, SFTheme.ACCENT))
	column.add_child(_spacer(16))
	for genre in content.get_genres_for(language.get("id", "")):
		var button := _entry_button(genre)
		button.pressed.connect(func() -> void: show_course(genre))
		column.add_child(button)
	column.add_child(_spacer(16))
	column.add_child(_button("戻る", show_language_select))


## レッスンの一覧。教材は content/curriculum/<言語>/<ジャンル>/course.json から読む。
func show_course(genre: Dictionary) -> void:
	selected_genre = genre
	var language_id := str(selected_language.get("id", ""))
	var course := content.get_course(language_id, str(genre.get("id", "")))
	var column := _begin_screen("course")
	column.add_child(_label(str(course.get("title", genre.get("name", ""))), 30, SFTheme.ACCENT))
	if course.is_empty():
		column.add_child(_label("このジャンルのレッスンはまだありません。", 18, SFTheme.MUTED))
	else:
		column.add_child(_label(str(course.get("description", "")), 16, SFTheme.MUTED))
	var number := 0
	for unit in course.get("units", []):
		column.add_child(_spacer(8))
		column.add_child(_label(str(unit.get("title", "")), 20, SFTheme.TEXT))
		for lesson_id in unit.get("lessons", []):
			number += 1
			var lesson := content.get_lesson(language_id, str(genre.get("id", "")), str(lesson_id))
			var button := _button("%d. %s" % [number, lesson.get("title", lesson_id)],
				show_lesson.bind(str(lesson_id)))
			button.disabled = lesson.is_empty()
			column.add_child(button)
	column.add_child(_spacer(16))
	if content.has_genre_config(str(genre.get("id", ""))):
		column.add_child(_button("ゲームを動かす", show_game.bind(genre)))
	column.add_child(_button("自由に書く", show_editor.bind(genre)))
	column.add_child(_button("戻る", func() -> void: show_genre_select(selected_language)))


func show_lesson(lesson_id: String) -> void:
	var lesson := content.get_lesson(str(selected_language.get("id", "")), str(selected_genre.get("id", "")), lesson_id)
	if lesson.is_empty():
		show_message("レッスンを読み込めませんでした", content.last_error)
		return
	_open_editor(selected_genre, lesson)


## 自由に書く（レッスンなし）。
func show_editor(genre: Dictionary) -> void:
	_open_editor(genre, {}, false)


## ゲームを動かす（ゲームモードのエディタ）。
func show_game(genre: Dictionary) -> void:
	_open_editor(genre, {}, true)


func _open_editor(genre: Dictionary, lesson: Dictionary, is_game: bool = false) -> void:
	selected_genre = genre
	_clear_screen("editor")
	var screen := EditorScreen.new()
	screen.setup(content, selected_language, genre, project_root, lesson, is_game)
	screen.back_requested.connect(func() -> void: show_course(selected_genre))
	_screen_root.add_child(screen)


func show_message(title: String, detail: String) -> void:
	var column := _begin_screen("message")
	column.add_child(_label(title, 28, SFTheme.WARN))
	column.add_child(_label(detail, 16, SFTheme.MUTED))


# --- 画面部品 ---------------------------------------------------------------

func _build_background() -> void:
	var bg := ColorRect.new()
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var mat := ShaderMaterial.new()
	mat.shader = GRID_SHADER
	bg.material = mat
	add_child(bg)


## 今の画面を消して、中央寄せの縦並びを返す。
func _begin_screen(screen_name: String) -> VBoxContainer:
	_clear_screen(screen_name)
	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_screen_root.add_child(center)
	var column := VBoxContainer.new()
	column.custom_minimum_size = Vector2(480, 0)
	column.add_theme_constant_override("separation", 12)
	center.add_child(column)
	return column


func _clear_screen(screen_name: String) -> void:
	for child in _screen_root.get_children():
		_screen_root.remove_child(child)
		child.queue_free()
	current_screen = screen_name


func _label(text: String, size: int, color: Color) -> Label:
	var label := Label.new()
	label.text = text
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.add_theme_font_size_override("font_size", size)
	label.add_theme_color_override("font_color", color)
	return label


func _button(text: String, action: Callable) -> Button:
	var button := Button.new()
	button.text = text
	button.custom_minimum_size = Vector2(0, 48)
	button.pressed.connect(action)
	return button


## 言語やジャンルの選択ボタン。準備中のものは押せない。
func _entry_button(entry: Dictionary) -> Button:
	var button := Button.new()
	var status := ContentDB.status_label(entry)
	button.text = entry.get("name", "") + ("　[%s]" % status if status != "" else "")
	button.tooltip_text = entry.get("description", "")
	button.custom_minimum_size = Vector2(0, 56)
	button.disabled = not ContentDB.is_selectable(entry)
	return button


func _spacer(height: int) -> Control:
	var spacer := Control.new()
	spacer.custom_minimum_size = Vector2(0, height)
	return spacer
