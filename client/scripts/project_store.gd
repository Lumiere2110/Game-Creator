class_name ProjectStore
extends RefCounted
## プレイヤーのコードを保存・読み込みする。
## 保存先：<root>/<言語 id>/<ジャンル id>/<ファイル名>（root の既定は user://projects）

const DEFAULT_ROOT := "user://projects"

var root: String
var language_id: String
var genre_id: String
var file_name: String
## レッスンごとに分ける保存先（レッスンの id）。空なら自由に書くコード。
var slot: String = ""
var last_error: String = ""


func _init(p_root: String, p_language_id: String, p_genre_id: String, p_file_name: String) -> void:
	root = p_root
	language_id = p_language_id
	genre_id = p_genre_id
	file_name = p_file_name


## id やファイル名にフォルダをまたぐ文字が入っていないか。
static func is_safe_name(value: String) -> bool:
	if value == "" or value == "." or value == "..":
		return false
	for c in ["/", "\\", ":"]:
		if c in value:
			return false
	return true


func is_valid() -> bool:
	return (is_safe_name(language_id) and is_safe_name(genre_id) and is_safe_name(file_name)
		and (slot == "" or is_safe_name(slot)))


func get_path() -> String:
	var dir := ProjectSettings.globalize_path(root).path_join(language_id).path_join(genre_id)
	if slot != "":
		dir = dir.path_join("lessons").path_join(slot)
	return dir.path_join(file_name)


func exists() -> bool:
	return is_valid() and FileAccess.file_exists(get_path())


## 保存したコード。まだ保存していなければ空文字。
func load_code() -> String:
	if not exists():
		return ""
	return FileAccess.get_file_as_string(get_path())


## 複数のファイルをまとめて読む。保存していないファイルは結果に入らない。
func load_files(names: Array) -> Dictionary:
	var result: Dictionary = {}
	for name_var: Variant in names:
		var path: String = get_path().get_base_dir().path_join(str(name_var))
		if is_valid() and is_safe_name(str(name_var)) and FileAccess.file_exists(path):
			result[str(name_var)] = FileAccess.get_file_as_string(path)
	return result


## 複数のファイルをまとめて保存する。
func save_files(files: Dictionary) -> bool:
	var main_name: String = file_name
	var ok: bool = true
	for name_var: Variant in files:
		file_name = str(name_var)
		ok = save_code(str(files[name_var]))
		if not ok:
			break
	file_name = main_name
	return ok


func save_code(text: String) -> bool:
	last_error = ""
	if not is_valid():
		last_error = "保存先の名前が正しくありません"
		return false
	var dir := get_path().get_base_dir()
	var err := DirAccess.make_dir_recursive_absolute(dir)
	if err != OK and err != ERR_ALREADY_EXISTS:
		last_error = "フォルダを作れません：%s" % error_string(err)
		return false
	var file := FileAccess.open(get_path(), FileAccess.WRITE)
	if file == null:
		last_error = "ファイルを開けません：%s" % error_string(FileAccess.get_open_error())
		return false
	file.store_string(text)
	file.close()
	return true
