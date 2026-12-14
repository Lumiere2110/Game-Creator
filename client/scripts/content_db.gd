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


static func is_selectable(entry: Dictionary) -> bool:
	return entry.get("status", "planned") != "planned"


static func status_label(entry: Dictionary) -> String:
	return STATUS_LABELS.get(entry.get("status", "planned"), "")


## 言語ごとのエディタ設定（content/languages/<id>/editor.json）。なければ空の辞書。
func get_editor_config(language_id: String) -> Dictionary:
	if not ProjectStore.is_safe_name(language_id):
		return {}
	var data: Variant = read_json(root_dir.path_join("languages").path_join(language_id).path_join("editor.json"))
	return data if data is Dictionary else {}
