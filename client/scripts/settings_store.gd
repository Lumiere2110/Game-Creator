class_name SettingsStore
extends RefCounted
## アプリ設定をローカル PC 内（user://settings/settings.json）だけに安全に保存・読み込みする。
## .tmp への書き込みと再読込検証 → 正常な本体の .bak 退避 → 置き換え の順で破損を防ぐ。
## 将来版スキーマ（schema_version > CURRENT_SCHEMA_VERSION）は上書きせず読み取り専用で保護する。

signal changed(key: String, value: Variant)

const DEFAULT_PATH := "user://settings/settings.json"
const CURRENT_SCHEMA_VERSION := 1
const MAX_SCHEMA_VERSION := 2147483647

const UI_SCALES: Array[float] = [0.9, 1.0, 1.2, 1.4]
const DEFAULT_UI_SCALE := 1.0
const MIN_CODE_FONT_SIZE := 14
const MAX_CODE_FONT_SIZE := 28
const DEFAULT_CODE_FONT_SIZE := 18

var storage_path: String
var clock: Callable
var data: Dictionary = {}
var last_error: String = ""
var _load_notice: String = ""
var _read_only_future_schema: bool = false


func _init(p_path: String = DEFAULT_PATH, p_clock: Callable = Callable()) -> void:
	storage_path = p_path
	clock = p_clock if p_clock.is_valid() else Callable(SettingsStore, "_system_clock")
	data = _default_data()


func now() -> int:
	if clock.is_valid():
		return int(clock.call())
	return _system_clock()


func get_load_notice() -> String:
	return _load_notice


func is_read_only() -> bool:
	return _read_only_future_schema


## 保存先が user:// の中だけに収まる安全なパスか検査する。
func is_valid_path() -> bool:
	if not storage_path.begins_with("user://"):
		return false
	var rest: String = storage_path.substr(7).replace("\\", "/")
	if rest == "" or rest.begins_with("/") or ":" in rest:
		return false
	var parts: PackedStringArray = rest.split("/")
	for part: String in parts:
		if part == "" or part == "." or part == "..":
			return false
	return true


func get_global_path() -> String:
	return ProjectSettings.globalize_path(storage_path)


func get_backup_path() -> String:
	return get_global_path() + ".bak"


func get_tmp_path() -> String:
	return get_global_path() + ".tmp"


## 設定ファイルを読み込む。壊れていれば退避し、正常な .bak があれば自動復元する。
func load_data() -> bool:
	last_error = ""
	_load_notice = ""
	_read_only_future_schema = false
	var now_ts: int = now()
	if not is_valid_path():
		last_error = "設定の保存先が user:// の外を指しています"
		data = _default_data()
		return false

	var target: String = get_global_path()
	var bak: String = get_backup_path()

	if not FileAccess.file_exists(target):
		if FileAccess.file_exists(bak):
			var bak_check: Dictionary = _parse_and_validate_json_file(bak)
			if bool(bak_check.get("ok", false)):
				_load_validated_data(bak_check["data"], bak)
				if _load_notice == "":
					_load_notice = "保存の途中で中断された設定をバックアップから復元しました。"
				if not _read_only_future_schema:
					save_data()
					last_error = ""
				return true
			_quarantine_corrupt_file(bak, now_ts)
			data = _default_data()
			_load_notice = "設定のバックアップファイルが壊れていたため退避し、既定の設定で開始しました。"
			return true
		data = _default_data()
		return true

	var main_check: Dictionary = _parse_and_validate_json_file(target)
	if bool(main_check.get("ok", false)):
		_load_validated_data(main_check["data"], target)
		return true

	# 本体が壊れている：消さずに退避し、正常な .bak があれば復元する
	_quarantine_corrupt_file(target, now_ts)
	if FileAccess.file_exists(bak):
		var bak_res: Dictionary = _parse_and_validate_json_file(bak)
		if bool(bak_res.get("ok", false)):
			_load_validated_data(bak_res["data"], bak)
			if _load_notice == "":
				_load_notice = "設定ファイルが壊れていたため、直前のバックアップから復元しました。"
			if not _read_only_future_schema:
				save_data()
				last_error = ""
			return true
		_quarantine_corrupt_file(bak, now_ts)

	data = _default_data()
	_load_notice = "設定ファイルが壊れていたため退避し、既定の設定で開始しました。"
	return true


## 途中で落ちても本体か .bak のどちらかに完全なデータが残る手順で保存する。
## 壊れた本体で正常な .bak を上書きしない。将来版ファイルも上書きしない。
func save_data() -> bool:
	last_error = ""
	if _read_only_future_schema:
		last_error = "新しいバージョンの設定ファイルのため、上書き保存しません"
		return false
	if not is_valid_path():
		last_error = "設定の保存先が user:// の外を指しています"
		return false

	var target: String = get_global_path()
	var tmp: String = get_tmp_path()
	var bak: String = get_backup_path()
	var bak_tmp: String = bak + ".tmp"

	var has_target: bool = FileAccess.file_exists(target)
	var existing_check: Dictionary = {}
	if has_target:
		existing_check = _parse_and_validate_json_file(target)
		if bool(existing_check.get("ok", false)):
			var existing_data: Dictionary = existing_check["data"]
			if _to_int(existing_data.get("schema_version", 0), 0) > CURRENT_SCHEMA_VERSION:
				_read_only_future_schema = true
				last_error = "新しいバージョンの設定ファイルのため、上書き保存しません"
				return false
	if (not has_target or not bool(existing_check.get("ok", false))) and FileAccess.file_exists(bak):
		var bak_existing: Dictionary = _parse_and_validate_json_file(bak)
		if bool(bak_existing.get("ok", false)):
			var bak_data: Dictionary = bak_existing["data"]
			if _to_int(bak_data.get("schema_version", 0), 0) > CURRENT_SCHEMA_VERSION:
				_read_only_future_schema = true
				last_error = "新しいバージョンの設定ファイルのため、上書き保存しません"
				return false

	data = _normalize_data(data)
	data["schema_version"] = CURRENT_SCHEMA_VERSION

	var dir_err: Error = DirAccess.make_dir_recursive_absolute(target.get_base_dir())
	if dir_err != OK and dir_err != ERR_ALREADY_EXISTS:
		last_error = "設定フォルダを作れません：%s" % error_string(dir_err)
		return false

	var json_text: String = JSON.stringify(data, "  ")
	if not _write_and_verify_tmp(tmp, json_text):
		return false

	var now_ts: int = now()
	if has_target:
		if bool(existing_check.get("ok", false)):
			var existing_text: String = FileAccess.get_file_as_string(target)
			if not _write_and_verify_tmp(bak_tmp, existing_text):
				_safe_remove(tmp)
				return false
			if not _replace_file(bak_tmp, bak, false):
				_safe_remove(bak_tmp)
				_safe_remove(tmp)
				last_error = "設定のバックアップファイルを更新できません"
				return false
		else:
			_quarantine_corrupt_file(target, now_ts)

	if not _replace_file(tmp, target, true):
		_safe_remove(tmp)
		last_error = "設定ファイルを置き換えられません"
		return false

	return true


func get_value(key: String, default_val: Variant = null) -> Variant:
	if data.has(key):
		return data[key]
	return default_val


func set_value(key: String, value: Variant, auto_save: bool = true) -> bool:
	if _read_only_future_schema:
		last_error = "新しいバージョンの設定ファイルのため、変更を保存しません"
		return false
	var sanitized: Variant = _sanitize_key_value(key, value)
	data[key] = sanitized
	changed.emit(key, sanitized)
	if auto_save:
		return save_data()
	return true


func get_ui_scale() -> float:
	return sanitize_ui_scale(data.get("ui_scale", DEFAULT_UI_SCALE))


func get_code_font_size() -> int:
	return sanitize_code_font_size(data.get("code_font_size", DEFAULT_CODE_FONT_SIZE))


func get_reduce_motion() -> bool:
	return _to_bool(data.get("reduce_motion", false), false)


func get_fullscreen() -> bool:
	return _to_bool(data.get("fullscreen", false), false)


func get_onboarding_seen() -> bool:
	return _to_bool(data.get("onboarding_seen", false), false)


## 画面・操作の設定を既定値に戻す（onboarding_seen などの記録は残す）。
func reset_defaults() -> bool:
	if _read_only_future_schema:
		last_error = "新しいバージョンの設定ファイルのため、変更を保存しません"
		return false
	data["ui_scale"] = DEFAULT_UI_SCALE
	data["code_font_size"] = DEFAULT_CODE_FONT_SIZE
	data["reduce_motion"] = false
	data["fullscreen"] = false
	changed.emit("ui_scale", DEFAULT_UI_SCALE)
	changed.emit("code_font_size", DEFAULT_CODE_FONT_SIZE)
	changed.emit("reduce_motion", false)
	changed.emit("fullscreen", false)
	return save_data()


## UI 文字倍率を許可された選択肢（0.9 / 1.0 / 1.2 / 1.4）の最も近い値へ丸める。
static func sanitize_ui_scale(raw: Variant) -> float:
	var t: int = typeof(raw)
	if t != TYPE_INT and t != TYPE_FLOAT:
		return DEFAULT_UI_SCALE
	var v: float = float(raw)
	if not is_finite(v):
		return DEFAULT_UI_SCALE
	var best: float = UI_SCALES[0]
	var best_diff: float = absf(v - best)
	for candidate: float in UI_SCALES:
		var diff: float = absf(v - candidate)
		if diff < best_diff:
			best = candidate
			best_diff = diff
	return best


## コード文字サイズを 14〜28 の整数に収める。
static func sanitize_code_font_size(raw: Variant) -> int:
	var v: int = _to_int(raw, DEFAULT_CODE_FONT_SIZE)
	return clampi(v, MIN_CODE_FONT_SIZE, MAX_CODE_FONT_SIZE)


func _sanitize_key_value(key: String, value: Variant) -> Variant:
	match key:
		"ui_scale":
			return sanitize_ui_scale(value)
		"code_font_size":
			return sanitize_code_font_size(value)
		"reduce_motion", "fullscreen", "onboarding_seen":
			return _to_bool(value, false)
		_:
			return value


func _load_validated_data(raw: Dictionary, source_path: String) -> void:
	var version: int = _to_int(raw.get("schema_version", 0), 0)
	if version > CURRENT_SCHEMA_VERSION:
		_read_only_future_schema = true
		_load_notice = "新しいバージョンの設定ファイルのため、上書きせず読み取り専用で開きました。"
		data = _normalize_data(raw)
		return
	var working: Dictionary = raw
	if version < CURRENT_SCHEMA_VERSION:
		var backup_v_path: String = source_path.get_base_dir().path_join("settings.v%d.bak.json" % version)
		if FileAccess.file_exists(source_path):
			_copy_raw_bytes(source_path, backup_v_path)
		working = _migrate_data(raw, version)
	data = _normalize_data(working)


func _migrate_data(raw: Dictionary, _from_version: int) -> Dictionary:
	var migrated: Dictionary = raw.duplicate(true)
	migrated["schema_version"] = CURRENT_SCHEMA_VERSION
	return migrated


func _parse_and_validate_json_file(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {"ok": false, "data": {}, "error": "ファイルがありません"}
	var text: String = FileAccess.get_file_as_string(path)
	if text.strip_edges() == "":
		return {"ok": false, "data": {}, "error": "空のファイルです"}
	var json := JSON.new()
	var err: Error = json.parse(text)
	if err != OK:
		return {"ok": false, "data": {}, "error": json.get_error_message()}
	var parsed: Variant = json.data
	if not (parsed is Dictionary):
		return {"ok": false, "data": {}, "error": "ルートが辞書ではありません"}
	var dict: Dictionary = parsed
	if not dict.has("schema_version"):
		return {"ok": false, "data": {}, "error": "schema_version がありません"}
	var ver_var: Variant = dict["schema_version"]
	var ver_type: int = typeof(ver_var)
	if ver_type != TYPE_INT and ver_type != TYPE_FLOAT:
		return {"ok": false, "data": {}, "error": "schema_version が数値ではありません"}
	var ver_float: float = float(ver_var)
	if (not is_finite(ver_float) or ver_float < 1.0
			or ver_float > float(MAX_SCHEMA_VERSION) or floor(ver_float) != ver_float):
		return {"ok": false, "data": {}, "error": "schema_version が正の整数ではありません"}
	return {"ok": true, "data": dict, "error": ""}


func _write_and_verify_tmp(tmp_path: String, text: String) -> bool:
	if not _write_text_file(tmp_path, text):
		return false
	var check: Dictionary = _parse_and_validate_json_file(tmp_path)
	if not bool(check.get("ok", false)):
		_safe_remove(tmp_path)
		last_error = "書き込んだ一時ファイルの検証に失敗しました：%s" % str(check.get("error", ""))
		return false
	return true


func _write_text_file(path: String, text: String) -> bool:
	var file: FileAccess = FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		last_error = "ファイルを開けません：%s" % error_string(FileAccess.get_open_error())
		return false
	file.store_string(text)
	file.flush()
	file.close()
	return true


func _replace_file(src_path: String, dst_path: String, require_valid_bak_on_remove: bool) -> bool:
	var rename_err: Error = DirAccess.rename_absolute(src_path, dst_path)
	if rename_err == OK:
		return true
	if FileAccess.file_exists(dst_path):
		if require_valid_bak_on_remove:
			var bak_check: Dictionary = _parse_and_validate_json_file(get_backup_path())
			if not bool(bak_check.get("ok", false)):
				return false
		var remove_err: Error = DirAccess.remove_absolute(dst_path)
		if remove_err != OK:
			return false
		return DirAccess.rename_absolute(src_path, dst_path) == OK
	return false


func _quarantine_corrupt_file(target_path: String, now_ts: int) -> void:
	if not FileAccess.file_exists(target_path):
		return
	var base_dir: String = target_path.get_base_dir()
	var corrupt_path: String = base_dir.path_join("settings.corrupt.%d.json" % now_ts)
	var suffix: int = 1
	while FileAccess.file_exists(corrupt_path):
		corrupt_path = base_dir.path_join("settings.corrupt.%d.%d.json" % [now_ts, suffix])
		suffix += 1
	var err: Error = DirAccess.rename_absolute(target_path, corrupt_path)
	if err != OK:
		if _copy_raw_bytes(target_path, corrupt_path):
			_safe_remove(target_path)


static func _copy_raw_bytes(src_path: String, dst_path: String) -> bool:
	var src_file: FileAccess = FileAccess.open(src_path, FileAccess.READ)
	if src_file == null:
		return false
	var length: int = src_file.get_length()
	var bytes: PackedByteArray = src_file.get_buffer(length)
	src_file.close()
	var dst_file: FileAccess = FileAccess.open(dst_path, FileAccess.WRITE)
	if dst_file == null:
		return false
	dst_file.store_buffer(bytes)
	var write_err: Error = dst_file.get_error()
	dst_file.flush()
	dst_file.close()
	if write_err != OK:
		_safe_remove(dst_path)
		return false
	return FileAccess.file_exists(dst_path) and FileAccess.get_file_as_bytes(dst_path).size() == bytes.size()


static func _default_data() -> Dictionary:
	return {
		"schema_version": CURRENT_SCHEMA_VERSION,
		"ui_scale": DEFAULT_UI_SCALE,
		"code_font_size": DEFAULT_CODE_FONT_SIZE,
		"reduce_motion": false,
		"fullscreen": false,
		"onboarding_seen": false,
	}


static func _normalize_data(raw: Dictionary) -> Dictionary:
	# 他の機能が settings.json に追加した未知のキーは消さずに保つ
	var normalized: Dictionary = raw.duplicate(true)
	normalized["schema_version"] = _to_int(raw.get("schema_version", CURRENT_SCHEMA_VERSION), CURRENT_SCHEMA_VERSION)
	normalized["ui_scale"] = sanitize_ui_scale(raw.get("ui_scale", DEFAULT_UI_SCALE))
	normalized["code_font_size"] = sanitize_code_font_size(raw.get("code_font_size", DEFAULT_CODE_FONT_SIZE))
	normalized["reduce_motion"] = _to_bool(raw.get("reduce_motion", false), false)
	normalized["fullscreen"] = _to_bool(raw.get("fullscreen", false), false)
	normalized["onboarding_seen"] = _to_bool(raw.get("onboarding_seen", false), false)
	return normalized


static func _to_int(val: Variant, default_val: int) -> int:
	var t: int = typeof(val)
	if t == TYPE_INT:
		return int(val)
	if t == TYPE_FLOAT:
		var f: float = float(val)
		if is_finite(f) and f >= -9007199254740992.0 and f <= 9007199254740992.0:
			return int(round(f))
	return default_val


static func _to_bool(val: Variant, default_val: bool) -> bool:
	if typeof(val) == TYPE_BOOL:
		return bool(val)
	return default_val


static func _safe_remove(path: String) -> void:
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(path)


static func _system_clock() -> int:
	return int(Time.get_unix_time_from_system())
