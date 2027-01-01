class_name FreeDevStore
extends RefCounted
## 自由開発モードの作品を保存する。
## <root>/<言語>/<ジャンル>/projects/<作品 id>/ に project.json（名前と設定）と main.py（コード）を置く。
## 一覧はフォルダを直接調べて作るので、一覧用のファイルが壊れて作品が見えなくなることはない。
## 削除した作品は .trash に移し、新しいものから MAX_TRASH 件まで残す。

const DEFAULT_ROOT := "user://freedev"
const SCHEMA_VERSION := 1
const CONFIG_FILE := "project.json"
const CODE_FILE := "main.py"
const MAX_TRASH := 5
const MAX_TITLE := 40

var root: String
var language_id: String
var genre_id: String
var genre_config: Dictionary = {}
var code_file: String = CODE_FILE
var clock: Callable = Callable()
var last_error: String = ""

static var _id_pattern: RegEx = RegEx.create_from_string("^p_[0-9]{1,12}_[a-z0-9]{4}$")


func _init(p_root: String, p_language_id: String, p_genre_id: String,
		p_genre_config: Dictionary = {}, p_code_file: String = CODE_FILE) -> void:
	root = p_root
	language_id = p_language_id
	genre_id = p_genre_id
	genre_config = p_genre_config
	code_file = p_code_file if p_code_file != "" else CODE_FILE


static func is_valid_id(id: String) -> bool:
	return _id_pattern.search(id) != null


## 前後の空白と改行を除いた作品名。使えない名前なら空文字。
static func clean_title(title: String) -> String:
	var text: String = title.replace("\n", " ").replace("\r", " ").replace("\t", " ").strip_edges()
	return text if text.length() <= MAX_TITLE else ""


func _now() -> int:
	return int(clock.call()) if clock.is_valid() else int(Time.get_unix_time_from_system())


func _base_dir() -> String:
	return ProjectSettings.globalize_path(root).path_join(language_id).path_join(genre_id)


func _projects_dir() -> String:
	return _base_dir().path_join("projects")


func _trash_dir() -> String:
	return _base_dir().path_join(".trash")


func project_dir(id: String) -> String:
	return _projects_dir().path_join(id)


func get_code_path(id: String) -> String:
	return project_dir(id).path_join(code_file)


func _fail(message: String) -> bool:
	last_error = message
	return false


func _is_ready() -> bool:
	return (ProjectStore.is_safe_name(language_id)
		and ProjectStore.is_safe_name(genre_id)
		and ProjectStore.is_safe_name(code_file))


func has_project(id: String) -> bool:
	return _is_ready() and is_valid_id(id) and DirAccess.dir_exists_absolute(project_dir(id))


## 新しく更新したものから並べた一覧。1件は load_project() の project と同じ形（code は含まない）。
func list_projects() -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	if not _is_ready() or not DirAccess.dir_exists_absolute(_projects_dir()):
		return result
	for id: String in DirAccess.get_directories_at(_projects_dir()):
		if is_valid_id(id):
			result.append(_read_meta(id))
	result.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		if int(a["updated_at"]) != int(b["updated_at"]):
			return int(a["updated_at"]) > int(b["updated_at"])
		return str(a["id"]) > str(b["id"]))
	return result


## project.json を読む。壊れていれば控えを使い、控えもなければ既定の設定にする（ファイルはまだ変えない）。
func _read_meta(id: String) -> Dictionary:
	var path: String = project_dir(id).path_join(CONFIG_FILE)
	var notice: String = ""
	var data: Dictionary = _read_json(path)
	if data.is_empty():
		data = _read_json(path + ".bak")
		notice = ("設定ファイルを読めなかったため、控えから戻しました。" if not data.is_empty()
			else "設定ファイルを読めなかったため、標準の設定で開きました。コードは残っています。")
	var created_at: int = int(id.get_slice("_", 1))
	var title: String = clean_title(str(data.get("title", "")))
	var raw_config: Variant = data.get("config")
	var config: Dictionary = raw_config if raw_config is Dictionary else {}
	return {
		"id": id,
		"title": title if title != "" else "名前のない作品",
		"created_at": _to_int(data.get("created_at"), created_at),
		"updated_at": _to_int(data.get("updated_at"), created_at),
		"challenge_id": str(data.get("challenge_id", "")),
		"config": FreeDevConfig.sanitize(config, genre_config),
		"notice": notice,
		"is_newer": _to_int(data.get("schema_version"), SCHEMA_VERSION) > SCHEMA_VERSION,
	}


static func _to_int(value: Variant, fallback: int) -> int:
	return int(value) if value is int or value is float else fallback


static func _read_json(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {}
	var json := JSON.new()
	if json.parse(FileAccess.get_file_as_string(path)) != OK or not (json.data is Dictionary):
		return {}
	var result: Dictionary = json.data
	return result


## 作品を作り、id を返す。失敗したら空文字（理由は last_error）。
func create_project(title: String, code: String, config: Dictionary = {}, challenge_id: String = "") -> String:
	last_error = ""
	var name_text: String = clean_title(title)
	if name_text == "":
		_fail("作品名は1〜%d文字で入力してください" % MAX_TITLE)
		return ""
	if not _is_ready():
		_fail("保存先の名前が正しくありません")
		return ""
	var now: int = _now()
	var id: String = ""
	for attempt: int in range(20):
		var candidate: String = "p_%d_%04x" % [now, randi() % 0x10000]
		if not DirAccess.dir_exists_absolute(project_dir(candidate)):
			id = candidate
			break
	if id == "" or DirAccess.make_dir_recursive_absolute(project_dir(id)) != OK:
		_fail("作品のフォルダを作れませんでした")
		return ""
	var meta: Dictionary = {
		"title": name_text, "created_at": now, "challenge_id": challenge_id, "config": config,
	}
	# コードを先に書く。設定だけ失敗しても、コードから開き直せる。
	if not _write_file(get_code_path(id), code) or not _write_meta(id, meta):
		return ""
	return id


## 戻り値：{ok, project, code}。失敗したときは last_error に理由が入る。
func load_project(id: String) -> Dictionary:
	last_error = ""
	if not has_project(id):
		_fail("作品が見つかりません")
		return {"ok": false}
	var project: Dictionary = _read_meta(id)
	if bool(project["is_newer"]):
		_fail("新しい版の Game Creator で作られた作品のため、この版では開けません")
		return {"ok": false}
	var path: String = get_code_path(id)
	if not FileAccess.file_exists(path) and FileAccess.file_exists(path + ".bak"):
		DirAccess.copy_absolute(path + ".bak", path)
		project["notice"] = "コードのファイルがなかったため、控えから戻しました。"
	var code: String = FileAccess.get_file_as_string(path) if FileAccess.file_exists(path) else ""
	return {"ok": true, "project": project, "code": code}


## 作品を開くときに呼ぶ。今のコードを「開いたときの状態」として残す。
func remember_opened_code(id: String) -> void:
	if has_project(id) and FileAccess.file_exists(get_code_path(id)):
		DirAccess.copy_absolute(get_code_path(id), get_code_path(id) + ".prev")


func get_opened_code(id: String) -> String:
	var path: String = get_code_path(id) + ".prev"
	return FileAccess.get_file_as_string(path) if has_project(id) and FileAccess.file_exists(path) else ""


func save_code(id: String, code: String) -> bool:
	last_error = ""
	if not has_project(id):
		return _fail("作品が見つかりません")
	if bool(_read_meta(id)["is_newer"]):
		return _fail("新しい版の Game Creator で作られた作品のため、上書きしません")
	return _write_file(get_code_path(id), code) and _write_meta(id, {})


func save_config(id: String, config: Dictionary, challenge_id: String = "") -> bool:
	return _change_meta(id, {"config": config, "challenge_id": challenge_id})


func rename_project(id: String, title: String) -> bool:
	var name_text: String = clean_title(title)
	if name_text == "":
		return _fail("作品名は1〜%d文字で入力してください" % MAX_TITLE)
	return _change_meta(id, {"title": name_text})


func _change_meta(id: String, changes: Dictionary) -> bool:
	last_error = ""
	if not has_project(id):
		return _fail("作品が見つかりません")
	return _write_meta(id, changes)


func duplicate_project(id: String) -> String:
	var loaded: Dictionary = load_project(id)
	if not bool(loaded["ok"]):
		return ""
	var project: Dictionary = loaded["project"]
	var suffix: String = " のコピー"
	var title: String = str(project["title"]).left(MAX_TITLE - suffix.length()) + suffix
	return create_project(title, str(loaded["code"]), project["config"], str(project["challenge_id"]))


## 作品を .trash に移す。restore_last_deleted() で戻せる。
func delete_project(id: String) -> bool:
	last_error = ""
	if not has_project(id):
		return _fail("作品が見つかりません")
	DirAccess.make_dir_recursive_absolute(_trash_dir())
	# 名前の順が削除した順になるよう、時刻を先頭に置く
	var stamp: int = _now()
	var trashed: Array[String] = _trashed()
	if not trashed.is_empty():
		stamp = maxi(stamp, int(trashed[-1].get_slice("-", 0)) + 1)
	var err: Error = DirAccess.rename_absolute(project_dir(id), _trash_dir().path_join("%012d-%s" % [stamp, id]))
	if err != OK:
		return _fail("作品を削除できませんでした：%s" % error_string(err))
	trashed = _trashed()
	for i: int in range(trashed.size() - MAX_TRASH):
		_remove_trashed(trashed[i])
	return true


## .trash の中の、このクラスが作った名前のフォルダだけを古い順に返す。
func _trashed() -> Array[String]:
	var result: Array[String] = []
	if not DirAccess.dir_exists_absolute(_trash_dir()):
		return result
	for dir_name: String in DirAccess.get_directories_at(_trash_dir()):
		if dir_name.get_slice_count("-") == 2 and dir_name.get_slice("-", 0).length() == 12 and is_valid_id(dir_name.get_slice("-", 1)):
			result.append(dir_name)
	result.sort()
	return result


func _remove_trashed(dir_name: String) -> void:
	var path: String = _trash_dir().path_join(dir_name)
	for file_name: String in DirAccess.get_files_at(path):
		DirAccess.remove_absolute(path.path_join(file_name))
	DirAccess.remove_absolute(path)


## いちばん新しく削除した作品を戻し、id を返す。なければ空文字。
func restore_last_deleted() -> String:
	last_error = ""
	var trashed: Array[String] = _trashed()
	if trashed.is_empty():
		_fail("元に戻せる作品がありません")
		return ""
	var dir_name: String = trashed[-1]
	var id: String = dir_name.get_slice("-", 1)
	if DirAccess.dir_exists_absolute(project_dir(id)):
		_fail("同じ作品がすでにあります")
		return ""
	DirAccess.make_dir_recursive_absolute(_projects_dir())
	var err: Error = DirAccess.rename_absolute(_trash_dir().path_join(dir_name), project_dir(id))
	if err != OK:
		_fail("作品を戻せませんでした：%s" % error_string(err))
		return ""
	return id


## 今の内容に changes を重ねて project.json を書く。
func _write_meta(id: String, changes: Dictionary) -> bool:
	var current: Dictionary = _read_meta(id)
	if bool(current["is_newer"]):
		return _fail("新しい版の Game Creator で作られた作品のため、上書きしません")
	current.merge(changes, true)
	var raw_config: Dictionary = current["config"]
	var path: String = project_dir(id).path_join(CONFIG_FILE)
	# 読めなくなったファイルは、上書きする前に別の名前で残す
	if FileAccess.file_exists(path) and _read_json(path).is_empty():
		DirAccess.rename_absolute(path, project_dir(id).path_join("project.corrupt.%d.json" % _now()))
	return _write_file(path, JSON.stringify({
		"schema_version": SCHEMA_VERSION,
		"id": id,
		"title": current["title"],
		"created_at": current["created_at"],
		"updated_at": _now(),
		"challenge_id": current["challenge_id"],
		"config": FreeDevConfig.sanitize(raw_config, genre_config),
	}, "  "))


## 別名で書いて読み直し、前の内容を .bak に残してから置き換える。どこで止まっても、どちらかは残る。
func _write_file(path: String, text: String) -> bool:
	var tmp: String = path + ".tmp"
	var file: FileAccess = FileAccess.open(tmp, FileAccess.WRITE)
	if file == null:
		return _fail("ファイルを書けません：%s" % error_string(FileAccess.get_open_error()))
	file.store_string(text)
	file.close()
	if FileAccess.get_file_as_string(tmp) != text:
		DirAccess.remove_absolute(tmp)
		return _fail("書いた内容を確かめられませんでした（空き容量を確認してください）")
	if FileAccess.file_exists(path):
		if DirAccess.copy_absolute(path, path + ".bak") != OK:
			DirAccess.remove_absolute(tmp)
			return _fail("控えを作れなかったため、保存を中止しました")
		DirAccess.remove_absolute(path)
	var err: Error = DirAccess.rename_absolute(tmp, path)
	if err != OK:
		if not FileAccess.file_exists(path) and FileAccess.file_exists(path + ".bak"):
			DirAccess.copy_absolute(path + ".bak", path)
		return _fail("保存できませんでした：%s" % error_string(err))
	return true
