class_name ProgressStore
extends RefCounted
## 学習進捗・復習カード・エラー統計をローカル PC 内（user://）だけに安全に保存・読み込みする。
## 外部への送信機能は持たない。現在時刻は clock で差し替え可能。

const DEFAULT_PATH := "user://progress/progress.json"
const CURRENT_SCHEMA_VERSION := 1
const MAX_SCHEMA_VERSION := 2147483647
const CLOCK_SKEW_BACK_THRESHOLD_SEC := 3600

var storage_path: String
var clock: Callable
var data: Dictionary = {}
var last_error: String = ""
var _load_notice: String = ""
var _read_only_future_schema: bool = false


func _init(p_path: String = DEFAULT_PATH, p_clock: Callable = Callable()) -> void:
	storage_path = p_path
	clock = p_clock if p_clock.is_valid() else Callable(ReviewScheduler, "_system_clock")
	data = _empty_data(now())


func now() -> int:
	if clock.is_valid():
		return int(clock.call())
	return ReviewScheduler._system_clock()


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


## 進捗ファイルを読み込む。壊れていれば退避し、正常な .bak があれば自動復元する。
func load_data() -> bool:
	last_error = ""
	_load_notice = ""
	_read_only_future_schema = false
	var now_ts: int = now()
	if not is_valid_path():
		last_error = "進捗の保存先が user:// の外を指しています"
		data = _empty_data(now_ts)
		return false

	var target: String = get_global_path()
	var bak: String = get_backup_path()

	if not FileAccess.file_exists(target):
		if FileAccess.file_exists(bak):
			var bak_check: Dictionary = _parse_and_validate_json_file(bak)
			if bool(bak_check.get("ok", false)):
				_load_validated_data(bak_check["data"], now_ts, bak)
				if _load_notice == "":
					_load_notice = "保存の途中で中断された進捗をバックアップから復元しました。"
				if not _read_only_future_schema:
					save_data()
					last_error = ""
				return true
			_quarantine_corrupt_file(bak, now_ts)
			data = _empty_data(now_ts)
			_load_notice = "進捗のバックアップファイルが壊れていたため退避し、初期状態から開始しました。"
			return true
		data = _empty_data(now_ts)
		return true

	var main_check: Dictionary = _parse_and_validate_json_file(target)
	if bool(main_check.get("ok", false)):
		_load_validated_data(main_check["data"], now_ts, target)
		return true

	# 本体が壊れている：消さずに退避し、正常な .bak があれば復元する
	_quarantine_corrupt_file(target, now_ts)
	if FileAccess.file_exists(bak):
		var bak_res: Dictionary = _parse_and_validate_json_file(bak)
		if bool(bak_res.get("ok", false)):
			_load_validated_data(bak_res["data"], now_ts, bak)
			if _load_notice == "":
				_load_notice = "進捗ファイルが壊れていたため、直前のバックアップから復元しました。"
			if not _read_only_future_schema:
				save_data()
				last_error = ""
			return true
		_quarantine_corrupt_file(bak, now_ts)

	data = _empty_data(now_ts)
	_load_notice = "進捗ファイルが壊れていたため退避し、初期状態から開始しました。"
	return true


## 途中で落ちても本体か .bak のどちらかに完全なデータが残る手順で保存する。
## 壊れた本体で正常な .bak を上書きしない。
func save_data() -> bool:
	last_error = ""
	if _read_only_future_schema:
		last_error = "新しいバージョンの進捗ファイルのため、上書き保存しません"
		return false
	if not is_valid_path():
		last_error = "進捗の保存先が user:// の外を指しています"
		return false

	var target: String = get_global_path()
	var tmp: String = get_tmp_path()
	var bak: String = get_backup_path()
	var bak_tmp: String = bak + ".tmp"

	# load_data() を呼ばずに save_data() した別インスタンスでも将来版ファイルを上書き破壊しない
	var has_target: bool = FileAccess.file_exists(target)
	var existing_check: Dictionary = {}
	if has_target:
		existing_check = _parse_and_validate_json_file(target)
		if bool(existing_check.get("ok", false)):
			var existing_data: Dictionary = existing_check["data"]
			if _to_int(existing_data.get("schema_version", 0), 0) > CURRENT_SCHEMA_VERSION:
				_read_only_future_schema = true
				last_error = "新しいバージョンの進捗ファイルのため、上書き保存しません"
				return false
	if (not has_target or not bool(existing_check.get("ok", false))) and FileAccess.file_exists(bak):
		var bak_existing: Dictionary = _parse_and_validate_json_file(bak)
		if bool(bak_existing.get("ok", false)):
			var bak_data: Dictionary = bak_existing["data"]
			if _to_int(bak_data.get("schema_version", 0), 0) > CURRENT_SCHEMA_VERSION:
				_read_only_future_schema = true
				last_error = "新しいバージョンの進捗ファイルのため、上書き保存しません"
				return false

	var now_ts: int = now()
	_apply_clock_skew_fix(now_ts)
	data["schema_version"] = CURRENT_SCHEMA_VERSION
	data["saved_at"] = now_ts
	data["last_seen_at"] = maxi(_to_int(data.get("last_seen_at", 0), 0), now_ts)

	var dir_err: Error = DirAccess.make_dir_recursive_absolute(target.get_base_dir())
	if dir_err != OK and dir_err != ERR_ALREADY_EXISTS:
		last_error = "進捗フォルダを作れません：%s" % error_string(dir_err)
		return false

	var json_text: String = JSON.stringify(data, "  ")
	if not _write_and_verify_tmp(tmp, json_text):
		return false

	# 既存の本体がある場合、本体が正常なときだけ .bak を安全に更新する
	if has_target:
		if bool(existing_check.get("ok", false)):
			var existing_text: String = FileAccess.get_file_as_string(target)
			if not _write_and_verify_tmp(bak_tmp, existing_text):
				_safe_remove(tmp)
				return false
			if not _replace_file(bak_tmp, bak, false):
				_safe_remove(bak_tmp)
				_safe_remove(tmp)
				last_error = "バックアップファイルを更新できません"
				return false
		else:
			# 壊れた本体では正常な .bak を絶対に上書きしない。本体だけを退避する
			_quarantine_corrupt_file(target, now_ts)

	# .tmp を本体へ置換する（既存削除が必要な環境では正常な .bak の存在を確認済み）
	if not _replace_file(tmp, target, true):
		_safe_remove(tmp)
		last_error = "進捗ファイルを置き換えられません"
		return false

	return true


## 課題のテスト合格（「動いた」）を記録し、更新後のレッスン状態を返す。
func record_task_pass(lang: String, genre: String, lesson_id: String) -> Dictionary:
	if _read_only_future_schema:
		last_error = "新しいバージョンの進捗ファイルのため、変更を記録しません"
		return get_lesson_status(lang, genre, lesson_id)
	var now_ts: int = now()
	_apply_clock_skew_fix(now_ts)
	var lesson: Dictionary = _ensure_lesson_entry(lang, genre, lesson_id)
	lesson["task_attempts"] = _to_int(lesson.get("task_attempts", 0), 0) + 1
	lesson["task_passed"] = true
	if _to_int(lesson.get("task_passed_at", 0), 0) <= 0:
		lesson["task_passed_at"] = now_ts
	lesson["last_opened_at"] = now_ts
	_recompute_lesson_cleared(lesson, now_ts)
	save_data()
	return lesson.duplicate(true)


## 理解度クイズの結果（「分かった」）と各問の復習カードを記録し、更新後のレッスン状態を返す。
func record_quiz_session(lang: String, genre: String, lesson_id: String, session_result: Dictionary) -> Dictionary:
	if _read_only_future_schema:
		last_error = "新しいバージョンの進捗ファイルのため、変更を記録しません"
		return get_lesson_status(lang, genre, lesson_id)
	var now_ts: int = now()
	_apply_clock_skew_fix(now_ts)

	var completed: bool = _to_bool(session_result.get("completed", false), false)
	if not completed:
		return get_lesson_status(lang, genre, lesson_id)

	var lesson: Dictionary = _ensure_lesson_entry(lang, genre, lesson_id)
	lesson["last_opened_at"] = now_ts

	var items_var: Variant = session_result.get("items", [])
	var items_typed: Array[Dictionary] = []
	if items_var is Array:
		var raw_items: Array = items_var
		for elem: Variant in raw_items:
			if elem is Dictionary:
				items_typed.append(elem)

	# 合否は items から算出した QuizEvaluator.summarize_session を正本とする
	var summary: Dictionary = QuizEvaluator.summarize_session(items_typed)
	var passed: bool = bool(summary.get("passed", false))
	lesson["quiz_attempts"] = _to_int(lesson.get("quiz_attempts", 0), 0) + 1
	lesson["quiz_total"] = _to_int(summary.get("total", items_typed.size()), items_typed.size())
	lesson["quiz_best_first_try"] = maxi(
		_to_int(lesson.get("quiz_best_first_try", 0), 0),
		_to_int(summary.get("first_try_count", 0), 0)
	)
	if passed:
		lesson["quiz_passed"] = true
		if _to_int(lesson.get("quiz_passed_at", 0), 0) <= 0:
			lesson["quiz_passed_at"] = now_ts
	_recompute_lesson_cleared(lesson, now_ts)

	var review_items: Dictionary = _ensure_review_items()
	for item_res: Dictionary in items_typed:
		var quiz_id: String = _to_text(item_res.get("quiz_id", ""))
		var outcome: String = _to_text(item_res.get("outcome", ""))
		if quiz_id == "" or outcome == QuizEvaluator.OUTCOME_ABANDONED:
			continue
		if outcome != QuizEvaluator.OUTCOME_FIRST_TRY and outcome != QuizEvaluator.OUTCOME_RETRIED and outcome != QuizEvaluator.OUTCOME_REVEALED:
			continue
		var key: String = ReviewScheduler.make_lesson_quiz_key(lang, genre, lesson_id, quiz_id)
		var existing_var: Variant = review_items.get(key, {})
		var existing: Dictionary = existing_var if existing_var is Dictionary else {}
		review_items[key] = ReviewScheduler.apply_answer(existing, outcome, now_ts, {
			"kind": "lesson_quiz",
			"language": lang,
			"genre": genre,
			"lesson_id": lesson_id,
			"quiz_id": quiz_id,
		})
	save_data()

	return lesson.duplicate(true)


## エラー類似問題（PracticePanel）の結果をエラー統計と復習カードへ記録する。
func record_practice_result(lang: String, practice_id: String, result: Dictionary) -> void:
	if _read_only_future_schema:
		last_error = "新しいバージョンの進捗ファイルのため、変更を記録しません"
		return
	var now_ts: int = now()
	_apply_clock_skew_fix(now_ts)
	var error_name: String = _to_text(result.get("error_name", ""))
	if error_name == "":
		return
	var pid: String = practice_id if practice_id != "" else _to_text(result.get("practice_id", ""))
	var cleared: bool = _to_bool(result.get("cleared", false), false)
	var solved_first_try: bool = _to_bool(result.get("solved_first_try", false), false)

	var stat: Dictionary = _ensure_error_stat(lang, error_name)
	if cleared:
		stat["practice_cleared_count"] = _to_int(stat.get("practice_cleared_count", 0), 0) + 1
		if solved_first_try:
			stat["practice_first_try_count"] = _to_int(stat.get("practice_first_try_count", 0), 0) + 1
	stat["last_seen_at"] = now_ts

	if cleared and pid != "":
		var outcome: String = QuizEvaluator.OUTCOME_FIRST_TRY if solved_first_try else QuizEvaluator.OUTCOME_RETRIED
		var key: String = ReviewScheduler.make_error_practice_key(lang, error_name, pid)
		var review_items: Dictionary = _ensure_review_items()
		var existing_var: Variant = review_items.get(key, {})
		var existing: Dictionary = existing_var if existing_var is Dictionary else {}
		review_items[key] = ReviewScheduler.apply_answer(existing, outcome, now_ts, {
			"kind": "error_practice",
			"language": lang,
			"error_name": error_name,
			"practice_id": pid,
		})
	save_data()


## 実コード実行でのエラー発生・解決を記録する。
## 既に解決済みのエラーを再発させた場合は、そのエラーの復習カード（box >= 2）を1段下げて前倒しする。
## 同じエラーが未解決のまま連続発生している間は多重降格しない。
func record_error_event(lang: String, error_name: String, resolved: bool) -> void:
	if _read_only_future_schema:
		last_error = "新しいバージョンの進捗ファイルのため、変更を記録しません"
		return
	if lang == "" or error_name == "":
		return
	var now_ts: int = now()
	_apply_clock_skew_fix(now_ts)
	var stat: Dictionary = _ensure_error_stat(lang, error_name)
	if resolved:
		stat["resolved_count"] = _to_int(stat.get("resolved_count", 0), 0) + 1
		stat["recurrence_applied"] = false
	else:
		var had_resolved: bool = _to_int(stat.get("resolved_count", 0), 0) > 0
		var already_applied: bool = _to_bool(stat.get("recurrence_applied", false), false)
		stat["seen_count"] = _to_int(stat.get("seen_count", 0), 0) + 1
		if had_resolved and not already_applied:
			var review_items: Dictionary = _ensure_review_items()
			for key_var: Variant in review_items.keys():
				var card_var: Variant = review_items[key_var]
				if not (card_var is Dictionary):
					continue
				var card: Dictionary = card_var
				if (_to_text(card.get("kind", "")) == "error_practice"
						and _to_text(card.get("language", "")) == lang
						and _to_text(card.get("error_name", "")) == error_name):
					review_items[key_var] = ReviewScheduler.apply_error_recurrence(card, now_ts)
			stat["recurrence_applied"] = true
	stat["last_seen_at"] = now_ts
	save_data()


## 復習画面で1問解答した結果を該当カードへ反映する。
func record_review_answer(item_key: String, outcome: String) -> void:
	if _read_only_future_schema:
		last_error = "新しいバージョンの進捗ファイルのため、変更を記録しません"
		return
	if outcome != QuizEvaluator.OUTCOME_FIRST_TRY and outcome != QuizEvaluator.OUTCOME_RETRIED and outcome != QuizEvaluator.OUTCOME_REVEALED:
		return
	var now_ts: int = now()
	_apply_clock_skew_fix(now_ts)
	var review_items: Dictionary = _ensure_review_items()
	if not review_items.has(item_key):
		return
	var existing_var: Variant = review_items[item_key]
	if not (existing_var is Dictionary):
		return
	review_items[item_key] = ReviewScheduler.apply_answer(existing_var, outcome, now_ts)
	save_data()


## レッスン単位の進捗状態を返す（未着手でも既定値で全項目を補完して返す）。
func get_lesson_status(lang: String, genre: String, lesson_id: String) -> Dictionary:
	var course_key: String = _course_key(lang, genre)
	var courses_var: Variant = data.get("courses", {})
	if courses_var is Dictionary:
		var courses: Dictionary = courses_var
		var course_var: Variant = courses.get(course_key, {})
		if course_var is Dictionary:
			var course_entry: Dictionary = course_var
			var lessons_var: Variant = course_entry.get("lessons", {})
			if lessons_var is Dictionary:
				var lessons: Dictionary = lessons_var
				var raw_var: Variant = lessons.get(lesson_id, null)
				if raw_var is Dictionary:
					return _normalize_lesson_entry(raw_var)
	return _default_lesson_entry()


## 現在の course.json に載っているレッスンだけを対象にコース進捗を集計する。
func get_course_summary(lang: String, genre: String, course: Dictionary) -> Dictionary:
	var total: int = 0
	var cleared_count: int = 0
	var task_passed_count: int = 0
	var quiz_passed_count: int = 0
	var next_lesson_id: String = ""
	var units_var: Variant = course.get("units", [])
	if units_var is Array:
		var units: Array = units_var
		for unit_var: Variant in units:
			if not (unit_var is Dictionary):
				continue
			var unit: Dictionary = unit_var
			var lessons_var: Variant = unit.get("lessons", [])
			if not (lessons_var is Array):
				continue
			var lesson_ids: Array = lessons_var
			for lid_var: Variant in lesson_ids:
				var lesson_id: String = str(lid_var)
				total += 1
				var st: Dictionary = get_lesson_status(lang, genre, lesson_id)
				if bool(st.get("task_passed", false)):
					task_passed_count += 1
				if bool(st.get("quiz_passed", false)):
					quiz_passed_count += 1
				if bool(st.get("cleared", false)):
					cleared_count += 1
				elif next_lesson_id == "":
					next_lesson_id = lesson_id
	return {
		"total_lessons": total,
		"cleared_lessons": cleared_count,
		"task_passed_lessons": task_passed_count,
		"quiz_passed_lessons": quiz_passed_count,
		"is_completed": total > 0 and cleared_count == total,
		"next_lesson_id": next_lesson_id,
	}


## 期限到来の復習問題を最大 limit 件返す。現在の教材に存在しない問題は静かにスキップする。
func get_due_reviews(lang: String, genre: String, content: ContentDB, limit: int = 5) -> Array[Dictionary]:
	var now_ts: int = now()
	if not _read_only_future_schema:
		_apply_clock_skew_fix(now_ts)
	var review_items: Dictionary = _ensure_review_items()
	var resolved_cache: Dictionary = {}
	var filter: Callable = _make_content_filter(lang, genre, content, resolved_cache)
	var selected: Array[Dictionary] = ReviewScheduler.select_due_items(review_items, now_ts, limit, filter)
	return _attach_resolved_content(selected, resolved_cache)


## 期限到来の復習問題が合計何件あるか返す（コース画面の件数表示用）。
func get_due_review_count(lang: String, genre: String, content: ContentDB) -> int:
	var now_ts: int = now()
	if not _read_only_future_schema:
		_apply_clock_skew_fix(now_ts)
	var review_items: Dictionary = _ensure_review_items()
	var resolved_cache: Dictionary = {}
	var filter: Callable = _make_content_filter(lang, genre, content, resolved_cache)
	var count: int = 0
	for key_var: Variant in review_items.keys():
		var item_key: String = str(key_var)
		var val: Variant = review_items[key_var]
		if not (val is Dictionary):
			continue
		var item: Dictionary = val
		if ReviewScheduler.is_due(item, now_ts) and bool(filter.call(item_key, item)):
			count += 1
	return count


## 次に期限が来る復習の時刻を返す。対象がなければ -1。
func get_next_review_due_at(lang: String, genre: String, content: ContentDB) -> int:
	var now_ts: int = now()
	if not _read_only_future_schema:
		_apply_clock_skew_fix(now_ts)
	var review_items: Dictionary = _ensure_review_items()
	var resolved_cache: Dictionary = {}
	var filter: Callable = _make_content_filter(lang, genre, content, resolved_cache)
	return ReviewScheduler.next_due_at(review_items, filter)


## 指定コースの進捗と、そのコースの lesson_quiz 復習カードだけを削除する。
## 他コースの進捗や ProjectStore のコードファイルは消さない。
func reset_course(lang: String, genre: String) -> bool:
	if _read_only_future_schema:
		last_error = "新しいバージョンの進捗ファイルのため、リセットしません"
		return false
	var courses: Dictionary = _ensure_courses()
	courses.erase(_course_key(lang, genre))
	var review_items: Dictionary = _ensure_review_items()
	var keys_to_remove: Array[String] = []
	for key_var: Variant in review_items.keys():
		var val: Variant = review_items[key_var]
		if not (val is Dictionary):
			continue
		var card: Dictionary = val
		if (str(card.get("kind", "")) == "lesson_quiz"
				and str(card.get("language", "")) == lang
				and str(card.get("genre", "")) == genre):
			keys_to_remove.append(str(key_var))
	for remove_key: String in keys_to_remove:
		review_items.erase(remove_key)
	return save_data()


## すべての進捗・復習カード・エラー統計を初期化する（ProjectStore のコードは消さない）。
func reset_all() -> bool:
	if _read_only_future_schema:
		last_error = "新しいバージョンの進捗ファイルのため、リセットしません"
		return false
	data = _empty_data(now())
	return save_data()


func _make_content_filter(lang: String, genre: String, content: ContentDB, resolved_cache: Dictionary) -> Callable:
	return func(item_key: String, item: Dictionary) -> bool:
		var kind: String = str(item.get("kind", ""))
		if kind == "lesson_quiz":
			if str(item.get("language", "")) != lang or str(item.get("genre", "")) != genre:
				return false
			if content == null:
				return false
			var quiz_item: Dictionary = content.find_lesson_quiz(
				lang, genre, str(item.get("lesson_id", "")), str(item.get("quiz_id", ""))
			)
			if quiz_item.is_empty():
				return false
			resolved_cache[item_key] = {"quiz_item": quiz_item}
			return true
		if kind == "error_practice":
			if str(item.get("language", "")) != lang:
				return false
			if content == null:
				return false
			var error_name: String = str(item.get("error_name", ""))
			var practice_id: String = str(item.get("practice_id", ""))
			var practice_item: Dictionary = content.find_error_practice(lang, error_name, practice_id)
			if practice_item.is_empty():
				return false
			var error_entry: Dictionary = content.find_error_entry(lang, error_name)
			resolved_cache[item_key] = {
				"practice_item": practice_item,
				"error_entry": error_entry,
			}
			return true
		return false


func _attach_resolved_content(selected: Array[Dictionary], resolved_cache: Dictionary) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	for card: Dictionary in selected:
		var item_key: String = str(card.get("item_key", ""))
		if resolved_cache.has(item_key):
			var extra: Dictionary = resolved_cache[item_key]
			for k_var: Variant in extra.keys():
				card[k_var] = extra[k_var]
		result.append(card)
	return result


func _load_validated_data(raw: Dictionary, now_ts: int, source_path: String) -> void:
	var version: int = _to_int(raw.get("schema_version", 0), 0)
	if version > CURRENT_SCHEMA_VERSION:
		_read_only_future_schema = true
		_load_notice = "新しいバージョンの進捗ファイルのため、上書きせず読み取り専用で開きました。"
		data = _normalize_data(raw, now_ts)
		return
	var working: Dictionary = raw
	if version < CURRENT_SCHEMA_VERSION:
		var backup_v_path: String = source_path.get_base_dir().path_join("progress.v%d.bak.json" % version)
		if FileAccess.file_exists(source_path):
			_copy_raw_bytes(source_path, backup_v_path)
		working = _migrate_data(raw, version)
	data = _normalize_data(working, now_ts)
	_apply_clock_skew_fix(now_ts)


func _migrate_data(raw: Dictionary, _from_version: int) -> Dictionary:
	var migrated: Dictionary = raw.duplicate(true)
	migrated["schema_version"] = CURRENT_SCHEMA_VERSION
	return migrated


func _apply_clock_skew_fix(now_ts: int) -> void:
	var last_seen: int = _to_int(data.get("last_seen_at", 0), 0)
	var major_backwards: bool = last_seen > 0 and now_ts < last_seen - CLOCK_SKEW_BACK_THRESHOLD_SEC
	var review_items: Dictionary = _ensure_review_items()
	for key_var: Variant in review_items.keys():
		var val: Variant = review_items[key_var]
		if not (val is Dictionary):
			continue
		var card: Dictionary = val
		var box: int = clampi(_to_int(card.get("box", 0), 0), 0, ReviewScheduler.MAX_BOX)
		var box_interval: int = ReviewScheduler.interval_for_box(box)
		var due_at: int = _to_int(card.get("due_at", 0), 0)
		if major_backwards:
			if due_at > now_ts + box_interval:
				card["due_at"] = now_ts + box_interval
			var last_rev: int = _to_int(card.get("last_reviewed_at", 0), 0)
			if last_rev > now_ts:
				card["last_reviewed_at"] = now_ts
			if card.has("last_recurrence_at"):
				var last_rec: int = _to_int(card.get("last_recurrence_at", 0), 0)
				if last_rec > now_ts:
					card["last_recurrence_at"] = 0
		else:
			# last_seen_at が欠損・リセット済みでも 30日超先の異常な未来期限は無条件で補正する
			if due_at > now_ts + ReviewScheduler.MAX_INTERVAL_SEC:
				card["due_at"] = now_ts + box_interval
	if major_backwards:
		data["last_seen_at"] = now_ts
	else:
		data["last_seen_at"] = maxi(last_seen, now_ts)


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
	for dict_key: String in ["courses", "review_items", "error_stats"]:
		if dict.has(dict_key) and not (dict[dict_key] is Dictionary):
			return {"ok": false, "data": {}, "error": "%s が辞書ではありません" % dict_key}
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
	# Windows 等で既存ファイルへのリネームが失敗した場合のフォールバック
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
	var corrupt_path: String = base_dir.path_join("progress.corrupt.%d.json" % now_ts)
	var suffix: int = 1
	while FileAccess.file_exists(corrupt_path):
		corrupt_path = base_dir.path_join("progress.corrupt.%d.%d.json" % [now_ts, suffix])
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


static func _to_int(val: Variant, default_val: int) -> int:
	var t: int = typeof(val)
	if t == TYPE_INT:
		return int(val)
	if t == TYPE_FLOAT:
		var f: float = float(val)
		if is_finite(f) and f >= -9007199254740992.0 and f <= 9007199254740992.0:
			return int(f)
	return default_val


static func _to_bool(val: Variant, default_val: bool) -> bool:
	if typeof(val) == TYPE_BOOL:
		return bool(val)
	return default_val


static func _to_text(val: Variant, default_val: String = "") -> String:
	if typeof(val) == TYPE_STRING:
		return String(val)
	return default_val


static func _safe_remove(path: String) -> void:
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(path)


static func _course_key(lang: String, genre: String) -> String:
	return "%s/%s" % [lang, genre]


static func _empty_data(now_ts: int) -> Dictionary:
	return {
		"schema_version": CURRENT_SCHEMA_VERSION,
		"saved_at": now_ts,
		"last_seen_at": now_ts,
		"courses": {},
		"review_items": {},
		"error_stats": {},
	}


static func _default_lesson_entry() -> Dictionary:
	return {
		"task_passed": false,
		"task_passed_at": 0,
		"task_attempts": 0,
		"quiz_passed": false,
		"quiz_passed_at": 0,
		"quiz_attempts": 0,
		"quiz_best_first_try": 0,
		"quiz_total": 0,
		"cleared": false,
		"cleared_at": 0,
		"last_opened_at": 0,
	}


static func _normalize_lesson_entry(raw: Dictionary) -> Dictionary:
	var task_passed: bool = _to_bool(raw.get("task_passed", false), false)
	var quiz_passed: bool = _to_bool(raw.get("quiz_passed", false), false)
	var cleared: bool = task_passed and quiz_passed
	return {
		"task_passed": task_passed,
		"task_passed_at": maxi(0, _to_int(raw.get("task_passed_at", 0), 0)),
		"task_attempts": maxi(0, _to_int(raw.get("task_attempts", 0), 0)),
		"quiz_passed": quiz_passed,
		"quiz_passed_at": maxi(0, _to_int(raw.get("quiz_passed_at", 0), 0)),
		"quiz_attempts": maxi(0, _to_int(raw.get("quiz_attempts", 0), 0)),
		"quiz_best_first_try": maxi(0, _to_int(raw.get("quiz_best_first_try", 0), 0)),
		"quiz_total": maxi(0, _to_int(raw.get("quiz_total", 0), 0)),
		"cleared": cleared,
		"cleared_at": maxi(0, _to_int(raw.get("cleared_at", 0), 0)) if cleared else 0,
		"last_opened_at": maxi(0, _to_int(raw.get("last_opened_at", 0), 0)),
	}


static func _recompute_lesson_cleared(lesson: Dictionary, now_ts: int) -> void:
	var both: bool = _to_bool(lesson.get("task_passed", false), false) and _to_bool(lesson.get("quiz_passed", false), false)
	lesson["cleared"] = both
	if both:
		if _to_int(lesson.get("cleared_at", 0), 0) <= 0:
			lesson["cleared_at"] = now_ts
	else:
		lesson["cleared_at"] = 0


static func _normalize_data(raw: Dictionary, now_ts: int) -> Dictionary:
	var normalized: Dictionary = {
		"schema_version": _to_int(raw.get("schema_version", CURRENT_SCHEMA_VERSION), CURRENT_SCHEMA_VERSION),
		"saved_at": maxi(0, _to_int(raw.get("saved_at", now_ts), now_ts)),
		"last_seen_at": maxi(0, _to_int(raw.get("last_seen_at", now_ts), now_ts)),
		"courses": {},
		"review_items": {},
		"error_stats": {},
	}
	var raw_courses_var: Variant = raw.get("courses", {})
	if raw_courses_var is Dictionary:
		var raw_courses: Dictionary = raw_courses_var
		var out_courses: Dictionary = normalized["courses"]
		for ckey_var: Variant in raw_courses.keys():
			var cval: Variant = raw_courses[ckey_var]
			if not (cval is Dictionary):
				continue
			var cdict: Dictionary = cval
			var out_lessons: Dictionary = {}
			var raw_lessons_var: Variant = cdict.get("lessons", {})
			if raw_lessons_var is Dictionary:
				var raw_lessons: Dictionary = raw_lessons_var
				for lid_var: Variant in raw_lessons.keys():
					var lval: Variant = raw_lessons[lid_var]
					if lval is Dictionary:
						out_lessons[str(lid_var)] = _normalize_lesson_entry(lval)
			var raw_game_var: Variant = cdict.get("game_stats", {})
			var raw_game: Dictionary = raw_game_var if raw_game_var is Dictionary else {}
			out_courses[str(ckey_var)] = {
				"lessons": out_lessons,
				"game_stats": {
					"played_count": maxi(0, _to_int(raw_game.get("played_count", 0), 0)),
					"best_score": maxi(0, _to_int(raw_game.get("best_score", 0), 0)),
					"cleared": _to_bool(raw_game.get("cleared", false), false),
				},
			}

	var raw_reviews_var: Variant = raw.get("review_items", {})
	if raw_reviews_var is Dictionary:
		var raw_reviews: Dictionary = raw_reviews_var
		var out_reviews: Dictionary = normalized["review_items"]
		for rkey_var: Variant in raw_reviews.keys():
			var rval: Variant = raw_reviews[rkey_var]
			if not (rval is Dictionary):
				continue
			var rdict: Dictionary = rval
			var card: Dictionary = {
				"kind": _to_text(rdict.get("kind", "")),
				"language": _to_text(rdict.get("language", "")),
				"box": clampi(_to_int(rdict.get("box", 0), 0), 0, ReviewScheduler.MAX_BOX),
				"streak": maxi(0, _to_int(rdict.get("streak", 0), 0)),
				"lapses": maxi(0, _to_int(rdict.get("lapses", 0), 0)),
				"attempts": maxi(0, _to_int(rdict.get("attempts", 0), 0)),
				"first_try_count": maxi(0, _to_int(rdict.get("first_try_count", 0), 0)),
				"revealed_count": maxi(0, _to_int(rdict.get("revealed_count", 0), 0)),
				"last_outcome": _to_text(rdict.get("last_outcome", "")),
				"last_reviewed_at": maxi(0, _to_int(rdict.get("last_reviewed_at", 0), 0)),
				"due_at": maxi(0, _to_int(rdict.get("due_at", 0), 0)),
			}
			for opt_key: String in ["genre", "lesson_id", "quiz_id", "error_name", "practice_id"]:
				if rdict.has(opt_key):
					card[opt_key] = _to_text(rdict[opt_key])
			if rdict.has("last_recurrence_at"):
				card["last_recurrence_at"] = maxi(0, _to_int(rdict["last_recurrence_at"], 0))
			out_reviews[str(rkey_var)] = card

	var raw_errors_var: Variant = raw.get("error_stats", {})
	if raw_errors_var is Dictionary:
		var raw_errors: Dictionary = raw_errors_var
		var out_errors: Dictionary = normalized["error_stats"]
		for lang_var: Variant in raw_errors.keys():
			var lang_val: Variant = raw_errors[lang_var]
			if not (lang_val is Dictionary):
				continue
			var lang_dict: Dictionary = lang_val
			var out_lang: Dictionary = {}
			for ename_var: Variant in lang_dict.keys():
				var entry_val: Variant = lang_dict[ename_var]
				if not (entry_val is Dictionary):
					continue
				var edict: Dictionary = entry_val
				out_lang[str(ename_var)] = {
					"seen_count": maxi(0, _to_int(edict.get("seen_count", 0), 0)),
					"resolved_count": maxi(0, _to_int(edict.get("resolved_count", 0), 0)),
					"practice_cleared_count": maxi(0, _to_int(edict.get("practice_cleared_count", 0), 0)),
					"practice_first_try_count": maxi(0, _to_int(edict.get("practice_first_try_count", 0), 0)),
					"last_seen_at": maxi(0, _to_int(edict.get("last_seen_at", 0), 0)),
					"recurrence_applied": _to_bool(edict.get("recurrence_applied", false), false),
				}
			out_errors[str(lang_var)] = out_lang

	return normalized


func _ensure_courses() -> Dictionary:
	if not (data.get("courses") is Dictionary):
		data["courses"] = {}
	return data["courses"]


func _ensure_review_items() -> Dictionary:
	if not (data.get("review_items") is Dictionary):
		data["review_items"] = {}
	return data["review_items"]


func _ensure_lesson_entry(lang: String, genre: String, lesson_id: String) -> Dictionary:
	var courses: Dictionary = _ensure_courses()
	var ckey: String = _course_key(lang, genre)
	if not (courses.get(ckey) is Dictionary):
		courses[ckey] = {
			"lessons": {},
			"game_stats": {"played_count": 0, "best_score": 0, "cleared": false},
		}
	var course_entry: Dictionary = courses[ckey]
	if not (course_entry.get("lessons") is Dictionary):
		course_entry["lessons"] = {}
	var lessons: Dictionary = course_entry["lessons"]
	if not (lessons.get(lesson_id) is Dictionary):
		lessons[lesson_id] = _default_lesson_entry()
	return lessons[lesson_id]


func _ensure_error_stat(lang: String, error_name: String) -> Dictionary:
	if not (data.get("error_stats") is Dictionary):
		data["error_stats"] = {}
	var error_stats: Dictionary = data["error_stats"]
	if not (error_stats.get(lang) is Dictionary):
		error_stats[lang] = {}
	var lang_stats: Dictionary = error_stats[lang]
	if not (lang_stats.get(error_name) is Dictionary):
		lang_stats[error_name] = {
			"seen_count": 0,
			"resolved_count": 0,
			"practice_cleared_count": 0,
			"practice_first_try_count": 0,
			"last_seen_at": 0,
			"recurrence_applied": false,
		}
	return lang_stats[error_name]
