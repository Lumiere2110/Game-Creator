class_name ReviewScheduler
extends RefCounted
## ライトナー式の段階ボックス法（0〜5）による復習スケジュール管理。
## 現在時刻は clock（Callable）で差し替えられるため、待機時間なしでテストできる。

const MAX_BOX := 5
const DEFAULT_LIMIT := 5
const INTERLEAVE_WINDOW := 15
const ERROR_RECURRENCE_DELAY_SEC := 86400
const ERROR_RECURRENCE_COOLDOWN_SEC := 3600

## ボックスごとの次回復習までの間隔（秒）：4時間・1日・3日・7日・14日・30日
const BOX_INTERVALS_SEC: Array[int] = [
	14400,
	86400,
	259200,
	604800,
	1209600,
	2592000,
]
const MAX_INTERVAL_SEC := 2592000

var clock: Callable


func _init(p_clock: Callable = Callable()) -> void:
	clock = p_clock if p_clock.is_valid() else Callable(ReviewScheduler, "_system_clock")


func now() -> int:
	if clock.is_valid():
		return int(clock.call())
	return _system_clock()


static func _system_clock() -> int:
	return int(Time.get_unix_time_from_system())


static func interval_for_box(box: int) -> int:
	return BOX_INTERVALS_SEC[clampi(box, 0, MAX_BOX)]


static func make_lesson_quiz_key(lang: String, genre: String, lesson_id: String, quiz_id: String) -> String:
	return "%s/%s/%s/%s" % [lang, genre, lesson_id, quiz_id]


static func make_error_practice_key(lang: String, error_name: String, practice_id: String) -> String:
	return "%s/error/%s/%s" % [lang, error_name, practice_id]


## 解答結果（first_try / retried / revealed）を復習カードへ反映する。
## 期限到来前の first_try では box を上げず既存の due_at を維持し、降格（retried / revealed）だけ適用する。
static func apply_answer(existing: Dictionary, outcome: String, now_ts: int, metadata: Dictionary = {}) -> Dictionary:
	var item: Dictionary = existing.duplicate(true)
	if outcome != QuizEvaluator.OUTCOME_FIRST_TRY and outcome != QuizEvaluator.OUTCOME_RETRIED and outcome != QuizEvaluator.OUTCOME_REVEALED:
		return item
	for key_var: Variant in metadata.keys():
		var key: String = str(key_var)
		if not item.has(key) or str(item.get(key, "")) == "":
			item[key] = metadata[key_var]

	var attempts: int = maxi(0, int(item.get("attempts", 0)))
	var is_new: bool = existing.is_empty() or attempts == 0
	var box: int = clampi(int(item.get("box", 0)), 0, MAX_BOX)
	var streak: int = maxi(0, int(item.get("streak", 0)))
	var lapses: int = maxi(0, int(item.get("lapses", 0)))
	var first_try_count: int = maxi(0, int(item.get("first_try_count", 0)))
	var revealed_count: int = maxi(0, int(item.get("revealed_count", 0)))
	var due_at: int = int(item.get("due_at", 0))

	attempts += 1
	if is_new:
		if outcome == QuizEvaluator.OUTCOME_FIRST_TRY:
			box = 1
			streak = 1
			first_try_count += 1
		elif outcome == QuizEvaluator.OUTCOME_RETRIED:
			box = 0
			streak = 0
			lapses += 1
		else:
			box = 0
			streak = 0
			lapses += 1
			revealed_count += 1
		due_at = now_ts + interval_for_box(box)
	else:
		if outcome == QuizEvaluator.OUTCOME_FIRST_TRY:
			first_try_count += 1
			if is_due(existing, now_ts):
				box = mini(box + 1, MAX_BOX)
				streak += 1
				due_at = now_ts + interval_for_box(box)
		elif outcome == QuizEvaluator.OUTCOME_RETRIED:
			box = maxi(box - 1, 0)
			streak = 0
			lapses += 1
			due_at = now_ts + interval_for_box(box)
		else:
			box = 0
			streak = 0
			lapses += 1
			revealed_count += 1
			due_at = now_ts + interval_for_box(box)

	item["box"] = box
	item["streak"] = streak
	item["lapses"] = lapses
	item["attempts"] = attempts
	item["first_try_count"] = first_try_count
	item["revealed_count"] = revealed_count
	item["last_outcome"] = outcome
	item["last_reviewed_at"] = now_ts
	item["due_at"] = due_at
	return item


## 解決済みエラーが再発したとき、box >= 2 のカードを1段下げて復習を前倒しする。
## クールダウン時間内の連続再発では多重降格しない。
static func apply_error_recurrence(existing: Dictionary, now_ts: int) -> Dictionary:
	var item: Dictionary = existing.duplicate(true)
	var box: int = clampi(int(item.get("box", 0)), 0, MAX_BOX)
	if box < 2:
		return item
	var last_rec: int = int(item.get("last_recurrence_at", 0))
	if last_rec > 0 and now_ts < last_rec + ERROR_RECURRENCE_COOLDOWN_SEC:
		return item
	item["box"] = maxi(box - 1, 1)
	var current_due: int = int(item.get("due_at", now_ts + ERROR_RECURRENCE_DELAY_SEC))
	item["due_at"] = mini(current_due, now_ts + ERROR_RECURRENCE_DELAY_SEC)
	item["last_recurrence_at"] = now_ts
	return item


static func is_due(item: Dictionary, now_ts: int) -> bool:
	return int(item.get("due_at", 0)) <= now_ts


## 混合出題（インターリービング）で連続を避けるための出題元グループ名。
static func source_group(item: Dictionary) -> String:
	var kind: String = str(item.get("kind", ""))
	if kind == "lesson_quiz":
		return "lesson:" + str(item.get("lesson_id", ""))
	if kind == "error_practice":
		return "error:" + str(item.get("error_name", ""))
	return "other:" + str(item.get("item_key", ""))


## 期限到来の復習カードを優先順で選び、同じレッスン・同じエラーが連続しにくい順で返す。
static func select_due_items(
	review_items: Dictionary,
	now_ts: int,
	limit: int = DEFAULT_LIMIT,
	filter: Callable = Callable()
) -> Array[Dictionary]:
	if limit <= 0:
		return []
	var candidates: Array[Dictionary] = []
	for key_var: Variant in review_items.keys():
		var item_key: String = str(key_var)
		var val: Variant = review_items[key_var]
		if not (val is Dictionary):
			continue
		var item: Dictionary = val
		if not is_due(item, now_ts):
			continue
		if filter.is_valid() and not bool(filter.call(item_key, item)):
			continue
		var entry: Dictionary = item.duplicate(true)
		entry["item_key"] = item_key
		candidates.append(entry)

	candidates.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return _compare_due(a, b, now_ts)
	)
	return _interleave_select(candidates, limit)


## 期限到来0件時の自主復習用：定着度の低い順に選ぶ。
static func select_practice_items(
	review_items: Dictionary,
	limit: int = DEFAULT_LIMIT,
	filter: Callable = Callable()
) -> Array[Dictionary]:
	if limit <= 0:
		return []
	var candidates: Array[Dictionary] = []
	for key_var: Variant in review_items.keys():
		var item_key: String = str(key_var)
		var val: Variant = review_items[key_var]
		if not (val is Dictionary):
			continue
		var item: Dictionary = val
		if filter.is_valid() and not bool(filter.call(item_key, item)):
			continue
		var entry: Dictionary = item.duplicate(true)
		entry["item_key"] = item_key
		candidates.append(entry)

	candidates.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		var box_a: int = int(a.get("box", 0))
		var box_b: int = int(b.get("box", 0))
		if box_a != box_b:
			return box_a < box_b
		var due_a: int = int(a.get("due_at", 0))
		var due_b: int = int(b.get("due_at", 0))
		if due_a != due_b:
			return due_a < due_b
		var lapses_a: int = int(a.get("lapses", 0))
		var lapses_b: int = int(b.get("lapses", 0))
		if lapses_a != lapses_b:
			return lapses_a > lapses_b
		return str(a.get("item_key", "")) < str(b.get("item_key", ""))
	)
	return _interleave_select(candidates, limit)


## 対象カードのうち最も早い次回復習時刻を返す。対象がなければ -1。
static func next_due_at(review_items: Dictionary, filter: Callable = Callable()) -> int:
	var earliest: int = -1
	for key_var: Variant in review_items.keys():
		var item_key: String = str(key_var)
		var val: Variant = review_items[key_var]
		if not (val is Dictionary):
			continue
		var item: Dictionary = val
		if filter.is_valid() and not bool(filter.call(item_key, item)):
			continue
		var due: int = int(item.get("due_at", 0))
		if earliest == -1 or due < earliest:
			earliest = due
	return earliest


func get_due_items(
	review_items: Dictionary,
	limit: int = DEFAULT_LIMIT,
	filter: Callable = Callable()
) -> Array[Dictionary]:
	return select_due_items(review_items, now(), limit, filter)


static func _compare_due(a: Dictionary, b: Dictionary, now_ts: int) -> bool:
	var box_a: int = int(a.get("box", 0))
	var box_b: int = int(b.get("box", 0))
	if box_a != box_b:
		return box_a < box_b
	var overdue_a: int = maxi(0, now_ts - int(a.get("due_at", 0)))
	var overdue_b: int = maxi(0, now_ts - int(b.get("due_at", 0)))
	if overdue_a != overdue_b:
		return overdue_a > overdue_b
	var lapses_a: int = int(a.get("lapses", 0))
	var lapses_b: int = int(b.get("lapses", 0))
	if lapses_a != lapses_b:
		return lapses_a > lapses_b
	return str(a.get("item_key", "")) < str(b.get("item_key", ""))


static func _interleave_select(sorted_candidates: Array[Dictionary], limit: int) -> Array[Dictionary]:
	var pool_size: int = mini(sorted_candidates.size(), maxi(INTERLEAVE_WINDOW, limit))
	var pool: Array[Dictionary] = []
	for i: int in range(pool_size):
		pool.append(sorted_candidates[i])

	var selected: Array[Dictionary] = []
	var last_group: String = ""
	while selected.size() < limit and not pool.is_empty():
		var pick_idx: int = 0
		if last_group != "":
			for idx: int in range(pool.size()):
				if source_group(pool[idx]) != last_group:
					pick_idx = idx
					break
		var chosen: Dictionary = pool[pick_idx]
		pool.remove_at(pick_idx)
		selected.append(chosen)
		last_group = source_group(chosen)
	return selected
