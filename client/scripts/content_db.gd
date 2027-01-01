class_name ContentDB
extends RefCounted
## 教材データ（content/）を読み込む。教材の中身はここに書かず、すべて JSON から読む。

const CATALOG_FILE := "catalog.json"

## 画面に出す状態名。catalog.json の status と対応する。
const STATUS_LABELS := {
	"available": "",
	"in_development": "開発中",
	"planned": "準備中",
}

var root_dir: String = ""
var catalog: Dictionary = {}
var last_error: String = ""


## content/ フォルダを探す。開発中は client/ の1つ上、書き出し後は実行ファイルの隣。
static func find_content_dir() -> String:
	if OS.has_feature("web"):  # ブラウザー版は、組み立てるときに client/content へ写したものを使う
		return "res://content"
	var candidates: Array[String] = [
		ProjectSettings.globalize_path("res://").path_join("../content").simplify_path(),
		OS.get_executable_path().get_base_dir().path_join("content"),
	]
	for dir in candidates:
		if FileAccess.file_exists(dir.path_join(CATALOG_FILE)):
			return dir
	return ""


func load_catalog(dir: String = "") -> bool:
	root_dir = dir if dir != "" else find_content_dir()
	if root_dir == "":
		last_error = "content フォルダが見つかりません"
		return false
	var data: Variant = read_json(root_dir.path_join(CATALOG_FILE))
	if typeof(data) != TYPE_DICTIONARY:
		if last_error == "":
			last_error = "catalog.json の形式が正しくありません"
		return false
	catalog = data
	return true


func read_json(path: String) -> Variant:
	if not FileAccess.file_exists(path):
		last_error = "ファイルがありません: %s" % path
		return null
	var json := JSON.new()
	var err := json.parse(FileAccess.get_file_as_string(path))
	if err != OK:
		last_error = "%s の %d 行目: %s" % [path, json.get_error_line(), json.get_error_message()]
		return null
	return json.data


func get_languages() -> Array:
	return catalog.get("languages", [])


func get_genres_for(language_id: String) -> Array:
	var result: Array = []
	for genre in catalog.get("genres", []):
		if language_id in genre.get("languages", []):
			result.append(genre)
	return result


## 今の実行環境（"browser" または "windows"）。
static func current_platform() -> String:
	return "browser" if OS.has_feature("web") else "windows"


## この項目が指定の環境（省略時は今の環境）で使えるか。platforms がなければ全部で使える。
static func is_supported_on_platform(entry: Dictionary, platform: String = "") -> bool:
	var platforms_var: Variant = entry.get("platforms")
	if not (platforms_var is Array):
		return true
	var platforms: Array = platforms_var
	var active: String = platform if platform != "" else current_platform()
	for item: Variant in platforms:
		if str(item) == active:
			return true
	return false


static func is_selectable(entry: Dictionary, platform: String = "") -> bool:
	if not is_supported_on_platform(entry, platform):
		return false
	return entry.get("status", "planned") != "planned"


static func status_label(entry: Dictionary, platform: String = "") -> String:
	if not is_supported_on_platform(entry, platform):
		return STATUS_LABELS["planned"]
	return STATUS_LABELS.get(entry.get("status", "planned"), "")


## 言語ごとのエディタ設定（content/languages/<id>/editor.json）。なければ空の辞書。
func get_editor_config(language_id: String) -> Dictionary:
	if not ProjectStore.is_safe_name(language_id):
		return {}
	var data: Variant = read_json(root_dir.path_join("languages").path_join(language_id).path_join("editor.json"))
	return data if data is Dictionary else {}


## コース（content/curriculum/<言語>/<ジャンル>/course.json）。なければ空の辞書。
func get_course(language_id: String, genre_id: String) -> Dictionary:
	if not (ProjectStore.is_safe_name(language_id) and ProjectStore.is_safe_name(genre_id)):
		return {}
	var data: Variant = read_json(_course_dir(language_id, genre_id).path_join("course.json"))
	return data if data is Dictionary else {}


## レッスン（lessons/<id>/lesson.json）。最初のコードを starter_code として足して返す。なければ空の辞書。
func get_lesson(language_id: String, genre_id: String, lesson_id: String) -> Dictionary:
	if not (ProjectStore.is_safe_name(language_id) and ProjectStore.is_safe_name(genre_id)
			and ProjectStore.is_safe_name(lesson_id)):
		return {}
	var dir := _course_dir(language_id, genre_id).path_join("lessons").path_join(lesson_id)
	var data: Variant = read_json(dir.path_join("lesson.json"))
	if not data is Dictionary:
		return {}
	var lesson: Dictionary = data
	var task: Dictionary = lesson.get("task", {})
	var starter := str(task.get("starter", ""))
	lesson["starter_code"] = ""
	if ProjectStore.is_safe_name(starter) and FileAccess.file_exists(dir.path_join(starter)):
		lesson["starter_code"] = FileAccess.get_file_as_string(dir.path_join(starter))
	var basic_var: Variant = lesson.get("basic_task")
	if basic_var is Dictionary:
		var basic_starter: String = str((basic_var as Dictionary).get("starter", ""))
		lesson["basic_starter_code"] = (FileAccess.get_file_as_string(dir.path_join(basic_starter))
			if ProjectStore.is_safe_name(basic_starter) and FileAccess.file_exists(dir.path_join(basic_starter)) else "")
	# 複数ファイルのレッスン（ウェブ）：task.files に並べた名前を starter/ から読む
	var starter_files: Dictionary = {}
	var file_names: Array = task.get("files", [])
	for name_var: Variant in file_names:
		var path: String = dir.path_join("starter").path_join(str(name_var))
		if ProjectStore.is_safe_name(str(name_var)) and FileAccess.file_exists(path):
			starter_files[str(name_var)] = FileAccess.get_file_as_string(path)
	if not starter_files.is_empty():
		lesson["starter_files"] = starter_files
	return lesson


func _course_dir(language_id: String, genre_id: String) -> String:
	return root_dir.path_join("curriculum").path_join(language_id).path_join(genre_id)


## エラー解説（content/languages/<id>/errors.json）。なければ空の辞書。
func get_error_catalog(language_id: String) -> Dictionary:
	if not ProjectStore.is_safe_name(language_id):
		return {}
	var data: Variant = read_json(root_dir.path_join("languages").path_join(language_id).path_join("errors.json"))
	return data if data is Dictionary else {}


## ジャンル設定ファイル（content/genres/<id>/config.json）があるか。
func has_genre_config(genre_id: String) -> bool:
	if root_dir == "" or not ProjectStore.is_safe_name(genre_id):
		return false
	return FileAccess.file_exists(_genre_dir(genre_id).path_join("config.json"))


## ジャンル設定（content/genres/<id>/config.json）。なければ空の辞書。
func get_genre_config(genre_id: String) -> Dictionary:
	if root_dir == "" or not ProjectStore.is_safe_name(genre_id):
		return {}
	var data: Variant = read_json(_genre_dir(genre_id).path_join("config.json"))
	return data if data is Dictionary else {}


## 自由開発モードのお題（content/genres/<id>/challenges.json）。なければ空。
func get_challenges(genre_id: String) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	if not has_genre_config(genre_id):
		return result
	var path: String = _genre_dir(genre_id).path_join("challenges.json")
	if not FileAccess.file_exists(path):
		return result
	var data: Variant = read_json(path)
	if data is Dictionary:
		var root_data: Dictionary = data
		var list_var: Variant = root_data.get("challenges")
		if list_var is Array:
			var list: Array = list_var
			for item: Variant in list:
				if item is Dictionary:
					result.append(item)
	return result


## 指定した言語の見本（samples[言語]）を持つ自由開発のお題だけを返す。
func get_challenges_for(genre_id: String, language_id: String) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	if not ProjectStore.is_safe_name(language_id):
		return result
	for challenge: Dictionary in get_challenges(genre_id):
		var samples_var: Variant = challenge.get("samples")
		if samples_var is Dictionary:
			var samples: Dictionary = samples_var
			var path_var: Variant = samples.get(language_id)
			if path_var is String and str(path_var) != "":
				result.append(challenge)
	return result


## ジャンルのテンプレートコード（content/genres/<id>/<config の相対パス>）。なければ空文字。
func get_genre_template(genre_id: String, language_id: String, kind: String) -> String:
	if not (ProjectStore.is_safe_name(genre_id) and ProjectStore.is_safe_name(language_id)
			and ProjectStore.is_safe_name(kind)):
		return ""
	var genre_cfg: Dictionary = get_genre_config(genre_id)
	if genre_cfg.is_empty():
		return ""
	var templates_var: Variant = genre_cfg.get("templates")
	if not (templates_var is Dictionary):
		return ""
	var templates_dict: Dictionary = templates_var
	var lang_templates_var: Variant = templates_dict.get(language_id)
	if not (lang_templates_var is Dictionary):
		return ""
	var lang_templates: Dictionary = lang_templates_var
	var rel_path_var: Variant = lang_templates.get(kind)
	if not (rel_path_var is String):
		return ""
	var rel_path: String = rel_path_var
	if not is_safe_relative_path(rel_path):
		return ""
	var genre_dir: String = _genre_dir(genre_id).replace("\\", "/").simplify_path()
	var full_path: String = genre_dir.path_join(rel_path.replace("\\", "/")).simplify_path()
	if not full_path.begins_with(genre_dir.rstrip("/") + "/"):
		return ""
	if not FileAccess.file_exists(full_path):
		return ""
	return FileAccess.get_file_as_string(full_path)


## ジャンルフォルダ内の安全な相対パスか（.. や絶対パス、ドライブ指定を拒否する）。
static func is_safe_relative_path(rel_path: String) -> bool:
	if rel_path == "" or rel_path.begins_with("/") or rel_path.begins_with("\\") or ":" in rel_path:
		return false
	var normalized: String = rel_path.replace("\\", "/")
	var parts: PackedStringArray = normalized.split("/")
	if parts.is_empty():
		return false
	for part: String in parts:
		if not ProjectStore.is_safe_name(part):
			return false
	return true


func _genre_dir(genre_id: String) -> String:
	return root_dir.path_join("genres").path_join(genre_id)


## レッスン内のクイズを id で探す。なければ空の辞書。
func find_lesson_quiz(language_id: String, genre_id: String, lesson_id: String, quiz_id: String) -> Dictionary:
	if not ProjectStore.is_safe_name(quiz_id):
		return {}
	var lesson: Dictionary = get_lesson(language_id, genre_id, lesson_id)
	if lesson.is_empty():
		return {}
	var quiz_var: Variant = lesson.get("quiz", [])
	if not (quiz_var is Array):
		return {}
	var quiz_list: Array = quiz_var
	for item_var: Variant in quiz_list:
		if item_var is Dictionary:
			var item: Dictionary = item_var
			if str(item.get("id", "")) == quiz_id:
				return item
	return {}


## エラー解説の項目をエラー名で探す。なければ空の辞書。
func find_error_entry(language_id: String, error_name: String) -> Dictionary:
	if not (ProjectStore.is_safe_name(language_id) and ProjectStore.is_safe_name(error_name)):
		return {}
	var error_catalog: Dictionary = get_error_catalog(language_id)
	var errors_var: Variant = error_catalog.get("errors", [])
	if not (errors_var is Array):
		return {}
	var errors_list: Array = errors_var
	for entry_var: Variant in errors_list:
		if entry_var is Dictionary:
			var entry: Dictionary = entry_var
			if str(entry.get("name", "")) == error_name:
				return entry
	return {}


## エラーの類似問題をエラー名と practice id で探す。なければ空の辞書。
func find_error_practice(language_id: String, error_name: String, practice_id: String) -> Dictionary:
	if not ProjectStore.is_safe_name(practice_id):
		return {}
	var entry: Dictionary = find_error_entry(language_id, error_name)
	if entry.is_empty():
		return {}
	var practice_var: Variant = entry.get("practice", [])
	if not (practice_var is Array):
		return {}
	var practice_list: Array = practice_var
	for item_var: Variant in practice_list:
		if item_var is Dictionary:
			var item: Dictionary = item_var
			if str(item.get("id", "")) == practice_id:
				return item
	return {}
