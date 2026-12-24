extends RefCounted
## 段階6 コアロジック（ContentDB 復習ヘルパー・QuizEvaluator・ReviewScheduler・ProgressStore）の単体テスト。
## 本物の進捗ファイル（user://progress/progress.json）には一切触れず、専用の一時パスだけを使う。

const TEST_PROGRESS_DIR := "user://test_progress_core"
const TEST_PROJECTS_DIR := "user://test_progress_core_projects"


static func run_all(check_fn: Callable) -> void:
	_test_content_db_review_helpers(check_fn)
	_test_quiz_evaluator(check_fn)
	_test_review_scheduler(check_fn)
	_test_progress_store(check_fn)


static func _remove_dir(path: String) -> void:
	var dir: DirAccess = DirAccess.open(path)
	if dir == null:
		return
	for sub: String in dir.get_directories():
		_remove_dir(path.path_join(sub))
	for file_name: String in dir.get_files():
		dir.remove(file_name)
	DirAccess.remove_absolute(path)


static func _test_content_db_review_helpers(check_fn: Callable) -> void:
	print("[ContentDB review helpers]")
	var db := ContentDB.new()
	db.load_catalog()

	var q1: Dictionary = db.find_lesson_quiz("python", "snake", "l01-print", "q1-output")
	check_fn.call(str(q1.get("id", "")) == "q1-output" and str(q1.get("type", "")) == "predict_output",
		"find_lesson_quiz で既存クイズを取得できる")
	var q4: Dictionary = db.find_lesson_quiz("python", "snake", "l01-print", "q4-reorder")
	check_fn.call(str(q4.get("id", "")) == "q4-reorder" and str(q4.get("type", "")) == "reorder",
		"find_lesson_quiz で新形式クイズを取得できる")
	check_fn.call(db.find_lesson_quiz("python", "snake", "l01-print", "no-such-quiz").is_empty(),
		"存在しない quiz_id は空辞書")
	check_fn.call(db.find_lesson_quiz("python", "snake", "l01-print", "../q1").is_empty(),
		"安全でない quiz_id は空辞書")

	var err_entry: Dictionary = db.find_error_entry("python", "NameError")
	check_fn.call(str(err_entry.get("name", "")) == "NameError", "find_error_entry でエラー解説を取得できる")
	var practice: Dictionary = db.find_error_practice("python", "NameError", "p1-width")
	check_fn.call(str(practice.get("id", "")) == "p1-width" and int(practice.get("fix_line", 0)) == 2,
		"find_error_practice で類似問題を id 指定で取得できる")
	check_fn.call(db.find_error_practice("python", "NameError", "no-such-practice").is_empty(),
		"存在しない practice_id は空辞書")
	check_fn.call(db.find_error_practice("python", "../NameError", "p1-width").is_empty(),
		"安全でないエラー名は空辞書")


static func _test_quiz_evaluator(check_fn: Callable) -> void:
	print("[QuizEvaluator]")
	var predict_item: Dictionary = {
		"id": "q1",
		"type": "predict_output",
		"answer": "HP 3\nEND\n",
	}
	var res: Dictionary = QuizEvaluator.evaluate_answer(predict_item, "HP 3\nEND\n")
	check_fn.call(bool(res.get("correct", false)) and str(res.get("warning_kind", "")) == "",
		"出力予想：完全一致で正解")
	res = QuizEvaluator.evaluate_answer(predict_item, "HP 3  \r\nEND\t\r\n\r\n")
	check_fn.call(bool(res.get("correct", false)),
		"出力予想：CRLF・行末半角空白/タブ・末尾空行を許容する")
	res = QuizEvaluator.evaluate_answer(predict_item, "HP 3\nEND")
	check_fn.call(bool(res.get("correct", false)),
		"出力予想：最後の改行省略を許容する")
	res = QuizEvaluator.evaluate_answer(predict_item, "HP 3\n\nEND\n")
	check_fn.call(not bool(res.get("correct", true)),
		"出力予想：途中の空行違いは不正解")
	res = QuizEvaluator.evaluate_answer(predict_item, "HP3\nEND\n")
	check_fn.call(not bool(res.get("correct", true)) and "空白" in str(res.get("message", "")),
		"出力予想：行中の空白欠落は不正解で空白案内が出る")
	res = QuizEvaluator.evaluate_answer(predict_item, "HP　3\nEND\n")
	check_fn.call(not bool(res.get("correct", true)) and str(res.get("warning_kind", "")) == "fullwidth",
		"出力予想：全角空白は正解にせず fullwidth 警告を返す")
	res = QuizEvaluator.evaluate_answer(predict_item, "ＨＰ ３\nEND\n")
	check_fn.call(not bool(res.get("correct", true)) and str(res.get("warning_kind", "")) == "fullwidth",
		"出力予想：全角英数字は正解にせず fullwidth 警告を返す")
	res = QuizEvaluator.evaluate_answer(predict_item, "hp 3\nend\n")
	check_fn.call(not bool(res.get("correct", true)) and "大文字と小文字" in str(res.get("message", "")),
		"出力予想：大文字・小文字違いは不正解で専用案内が出る")
	res = QuizEvaluator.evaluate_answer(predict_item, "\"HP 3\"\n\"END\"\n")
	check_fn.call(not bool(res.get("correct", true)) and "引用符" in str(res.get("message", "")),
		"出力予想：余計な引用符は不正解で専用案内が出る")

	# 日本語を含む正解文は正常に通り、全角数字混入だけ警告になる
	var jp_predict: Dictionary = {
		"id": "q-jp",
		"type": "predict_output",
		"answer": "マスの数: 300\n",
	}
	res = QuizEvaluator.evaluate_answer(jp_predict, "マスの数: 300")
	check_fn.call(bool(res.get("correct", false)), "出力予想：日本語を含む正解を正しく判定できる")
	res = QuizEvaluator.evaluate_answer(jp_predict, "マスの数: ３００")
	check_fn.call(not bool(res.get("correct", true)) and str(res.get("warning_kind", "")) == "fullwidth",
		"出力予想：日本語正解でも全角数字が混ざれば fullwidth 警告になる")

	# choice / fill_blank / error_cause
	for qtype: String in ["choice", "fill_blank", "error_cause"]:
		var item: Dictionary = {"id": "q-" + qtype, "type": qtype, "choices": ["A", "B", "C"], "answer": 1}
		check_fn.call(bool(QuizEvaluator.evaluate_answer(item, 1).get("correct", false)),
			"%s：正解番号で正解" % qtype)
		check_fn.call(not bool(QuizEvaluator.evaluate_answer(item, 0).get("correct", true)),
			"%s：不正解番号で不正解" % qtype)
		check_fn.call(not bool(QuizEvaluator.evaluate_answer(item, 9).get("correct", true)),
			"%s：範囲外番号で不正解" % qtype)
		check_fn.call(not bool(QuizEvaluator.evaluate_answer(item, true).get("correct", true)),
			"%s：bool は正解にしない" % qtype)

	# reorder
	var reorder_item: Dictionary = {
		"id": "q-re",
		"type": "reorder",
		"lines": ["a = 1", "a = a + 1", "print(a)"],
		"initial_order": [2, 0, 1],
	}
	check_fn.call(bool(QuizEvaluator.evaluate_answer(reorder_item, [0, 1, 2]).get("correct", false)),
		"reorder：正解順インデックスで正解")
	check_fn.call(not bool(QuizEvaluator.evaluate_answer(reorder_item, [0, 2, 1]).get("correct", true)),
		"reorder：不正解順インデックスで不正解")
	check_fn.call(bool(QuizEvaluator.evaluate_answer(reorder_item, ["a = 1", "a = a + 1", "print(a)"]).get("correct", false)),
		"reorder：正解順の文字列配列でも正解")
	check_fn.call(not bool(QuizEvaluator.evaluate_answer(reorder_item, ["print(a)", "a = 1", "a = a + 1"]).get("correct", true)),
		"reorder：不正解順の文字列配列で不正解")

	# シャッフル（シード固定再現と正解追従）
	var rng1 := RandomNumberGenerator.new()
	rng1.seed = 12345
	var rng2 := RandomNumberGenerator.new()
	rng2.seed = 12345
	var choice_item: Dictionary = {"choices": ["X", "Y", "Z", "W"], "answer": 2}
	var shuf1: Dictionary = QuizEvaluator.build_shuffled_choices(choice_item, rng1)
	var shuf2: Dictionary = QuizEvaluator.build_shuffled_choices(choice_item, rng2)
	var shuf_choices: Array = shuf1["choices"]
	var shuf_answer: int = int(shuf1["answer"])
	check_fn.call(shuf1["order"] == shuf2["order"] and str(shuf_choices[shuf_answer]) == "Z",
		"シード固定シャッフルが再現し、正解インデックスが追従する")

	var expected_init: Array[int] = [2, 0, 1]
	var identity_order: Array[int] = [0, 1, 2]
	var init_default: Array[int] = QuizEvaluator.build_initial_reorder(reorder_item, null, false)
	check_fn.call(init_default == expected_init, "reorder 初期順は initial_order を採用する")
	var rng_re := RandomNumberGenerator.new()
	rng_re.seed = 99
	var init_shuf: Array[int] = QuizEvaluator.build_initial_reorder(reorder_item, rng_re, true)
	check_fn.call(init_shuf != identity_order and init_shuf.size() == 3,
		"reorder 再挑戦シャッフルは正解順と異なる順を返す")

	# セッション合否判定
	var all_first: Array[Dictionary] = [
		{"quiz_id": "q1", "outcome": "first_try", "mistakes": 0},
		{"quiz_id": "q2", "outcome": "first_try", "mistakes": 0},
	]
	var sum_ok: Dictionary = QuizEvaluator.summarize_session(all_first)
	check_fn.call(bool(sum_ok["passed"]) and int(sum_ok["total"]) == 2 and int(sum_ok["first_try_count"]) == 2,
		"全問 first_try でセッション合格")

	var with_retry: Array[Dictionary] = [
		{"quiz_id": "q1", "outcome": "first_try", "mistakes": 0},
		{"quiz_id": "q2", "outcome": "retried", "mistakes": 1},
	]
	var sum_retry: Dictionary = QuizEvaluator.summarize_session(with_retry)
	check_fn.call(not bool(sum_retry["passed"]) and int(sum_retry["retried_count"]) == 1,
		"1問でも retried があればセッション不合格")

	var with_reveal: Array[Dictionary] = [
		{"quiz_id": "q1", "outcome": "first_try", "mistakes": 0},
		{"quiz_id": "q2", "outcome": "revealed", "mistakes": 1},
	]
	var sum_reveal: Dictionary = QuizEvaluator.summarize_session(with_reveal)
	check_fn.call(not bool(sum_reveal["passed"]) and int(sum_reveal["revealed_count"]) == 1,
		"1問でも revealed があればセッション不合格")

	var empty_res: Array[Dictionary] = []
	check_fn.call(not bool(QuizEvaluator.summarize_session(empty_res)["passed"]),
		"空の結果はセッション不合格")


static func _test_review_scheduler(check_fn: Callable) -> void:
	print("[ReviewScheduler]")
	var fake_now: Array[int] = [1700000000]
	var clock_fn: Callable = func() -> int: return fake_now[0]
	var scheduler := ReviewScheduler.new(clock_fn)
	check_fn.call(scheduler.now() == 1700000000, "偽時計を ReviewScheduler に差し替えられる")

	# 初回登録
	var c_first: Dictionary = ReviewScheduler.apply_answer({}, "first_try", fake_now[0])
	check_fn.call(int(c_first["box"]) == 1 and int(c_first["due_at"]) == fake_now[0] + 86400 and int(c_first["streak"]) == 1,
		"初回 first_try は box=1、+1日")
	var c_retry: Dictionary = ReviewScheduler.apply_answer({}, "retried", fake_now[0])
	check_fn.call(int(c_retry["box"]) == 0 and int(c_retry["due_at"]) == fake_now[0] + 14400 and int(c_retry["lapses"]) == 1,
		"初回 retried は box=0、+4時間")
	var c_rev: Dictionary = ReviewScheduler.apply_answer({}, "revealed", fake_now[0])
	check_fn.call(int(c_rev["box"]) == 0 and int(c_rev["due_at"]) == fake_now[0] + 14400 and int(c_rev["revealed_count"]) == 1,
		"初回 revealed は box=0、+4時間、revealed_count=1")

	# 境界時刻
	check_fn.call(not ReviewScheduler.is_due(c_first, fake_now[0] + 86399), "23時間59分59秒後は未到来")
	check_fn.call(ReviewScheduler.is_due(c_first, fake_now[0] + 86400), "24時間ちょうどで到来")

	# 段階昇格 1 -> 2 -> 3 -> 4 -> 5 -> 5（上限30日）
	var card: Dictionary = c_first
	var expected_intervals: Array[int] = [259200, 604800, 1209600, 2592000, 2592000]
	var expected_boxes: Array[int] = [2, 3, 4, 5, 5]
	var promo_ok: bool = true
	for i: int in range(expected_boxes.size()):
		fake_now[0] += 3000000
		card = ReviewScheduler.apply_answer(card, "first_try", fake_now[0])
		if int(card["box"]) != expected_boxes[i] or int(card["due_at"]) != fake_now[0] + expected_intervals[i]:
			promo_ok = false
			break
	check_fn.call(promo_ok, "連続 first_try で box が 1→2→3→4→5→5（上限30日）に昇格する")

	# 誤答降格と答え閲覧リセット
	var card3: Dictionary = {"box": 3, "attempts": 3, "streak": 3, "lapses": 0}
	var after_retry: Dictionary = ReviewScheduler.apply_answer(card3, "retried", fake_now[0])
	check_fn.call(int(after_retry["box"]) == 2 and int(after_retry["streak"]) == 0 and int(after_retry["lapses"]) == 1,
		"box=3 で retried は box=2 へ1段降格")
	var card1: Dictionary = {"box": 1, "attempts": 1, "streak": 1, "lapses": 0}
	var after_retry1: Dictionary = ReviewScheduler.apply_answer(card1, "retried", fake_now[0])
	check_fn.call(int(after_retry1["box"]) == 0, "box=1 で retried は box=0 へ降格")
	var card4: Dictionary = {"box": 4, "attempts": 4, "streak": 4, "lapses": 0}
	var after_rev: Dictionary = ReviewScheduler.apply_answer(card4, "revealed", fake_now[0])
	check_fn.call(int(after_rev["box"]) == 0 and int(after_rev["revealed_count"]) == 1,
		"box=4 で revealed は box=0 にリセット")

	# エラー再発前倒し
	var rec_base: int = 1700000000
	var err_card: Dictionary = {"box": 3, "due_at": rec_base + 604800}
	var after_rec: Dictionary = ReviewScheduler.apply_error_recurrence(err_card, rec_base)
	check_fn.call(int(after_rec["box"]) == 2 and int(after_rec["due_at"]) == rec_base + 86400,
		"エラー再発で box >= 2 のカードが1段下がり +1日に前倒しされる")
	var err_card1: Dictionary = {"box": 1, "due_at": rec_base + 50000}
	var after_rec1: Dictionary = ReviewScheduler.apply_error_recurrence(err_card1, rec_base)
	check_fn.call(int(after_rec1["box"]) == 1 and int(after_rec1["due_at"]) == rec_base + 50000,
		"box < 2 のカードはエラー再発で余計に下げない")

	# 優先順位ソート・上限5問・同レッスン連続回避（インターリービング）
	var now_sort: int = 2000000000
	var items: Dictionary = {
		"a1": {"kind": "lesson_quiz", "lesson_id": "l01", "box": 0, "due_at": now_sort - 500, "lapses": 1},
		"a2": {"kind": "lesson_quiz", "lesson_id": "l01", "box": 0, "due_at": now_sort - 400, "lapses": 5},
		"b1": {"kind": "lesson_quiz", "lesson_id": "l02", "box": 0, "due_at": now_sort - 300, "lapses": 1},
		"c1": {"kind": "lesson_quiz", "lesson_id": "l03", "box": 1, "due_at": now_sort - 900, "lapses": 2},
		"c2": {"kind": "lesson_quiz", "lesson_id": "l03", "box": 1, "due_at": now_sort - 900, "lapses": 4},
		"d1": {"kind": "error_practice", "error_name": "NameError", "box": 1, "due_at": now_sort - 100, "lapses": 1},
		"future": {"kind": "lesson_quiz", "lesson_id": "l04", "box": 0, "due_at": now_sort + 100, "lapses": 9},
	}
	var picked: Array[Dictionary] = ReviewScheduler.select_due_items(items, now_sort, 5)
	check_fn.call(picked.size() == 5, "期限到来が6件あっても上限5件に収まる")
	check_fn.call(str(picked[0]["item_key"]) == "a1" and str(picked[1]["item_key"]) == "b1" and str(picked[2]["item_key"]) == "a2",
		"優先順かつ同レッスン連続回避（a1 → b1 → a2）で選ばれる: %s" % str(picked.map(func(x: Dictionary) -> String: return str(x["item_key"]))))
	check_fn.call(str(picked[3]["item_key"]) == "c2" and str(picked[4]["item_key"]) == "d1",
		"同 box・同超過では lapses 降順（c2）が先になり、次も連続回避（d1）される")


static func _test_progress_store(check_fn: Callable) -> void:
	print("[ProgressStore]")
	_remove_dir(TEST_PROGRESS_DIR)
	_remove_dir(TEST_PROJECTS_DIR)

	var db := ContentDB.new()
	db.load_catalog()
	var course: Dictionary = db.get_course("python", "snake")

	# user:// 外のパス拒否
	var bad_store := ProgressStore.new("res://evil_progress.json")
	check_fn.call(not bad_store.is_valid_path() and not bad_store.save_data(),
		"user:// 外への保存は拒否される")
	var traversal_store := ProgressStore.new("user://../escape.json")
	check_fn.call(not traversal_store.is_valid_path() and not traversal_store.save_data(),
		"パストラバーサルを含むパスは拒否される")

	# 偽時計で基本の記録と保存・再読み込み
	var fake_now: Array[int] = [1750000000]
	var clock_fn: Callable = func() -> int: return fake_now[0]
	var path: String = TEST_PROGRESS_DIR + "/progress.json"
	var store := ProgressStore.new(path, clock_fn)
	check_fn.call(store.load_data() and store.get_load_notice() == "", "初回読み込みは通知なしで成功する")

	# 課題合格のみ → cleared == false
	var st1: Dictionary = store.record_task_pass("python", "snake", "l01-print")
	check_fn.call(bool(st1["task_passed"]) and not bool(st1["quiz_passed"]) and not bool(st1["cleared"]),
		"課題合格だけではレッスンクリアにならない")
	check_fn.call(not FileAccess.file_exists(store.get_tmp_path()), "保存後に .tmp ファイルが残らない")

	# クイズ不合格（1問 retried）→ quiz_passed == false、ただし復習カードは登録される
	var fail_quiz: Dictionary = {
		"lesson_id": "l01-print",
		"passed": false,
		"completed": true,
		"items": [
			{"quiz_id": "q1-output", "outcome": "first_try", "mistakes": 0},
			{"quiz_id": "q2-choice", "outcome": "retried", "mistakes": 1},
		],
	}
	var st2: Dictionary = store.record_quiz_session("python", "snake", "l01-print", fail_quiz)
	check_fn.call(not bool(st2["quiz_passed"]) and not bool(st2["cleared"]),
		"クイズ不合格では quiz_passed も cleared も false のまま")
	check_fn.call(FileAccess.file_exists(store.get_backup_path()), "2回目保存で .bak バックアップが作られる")

	# クイズ途中終了（completed == false）では合格しない
	var abandoned_quiz: Dictionary = {
		"lesson_id": "l02-variables",
		"passed": true,
		"completed": false,
		"items": [{"quiz_id": "q1-output", "outcome": "abandoned", "mistakes": 0}],
	}
	var st_ab: Dictionary = store.record_quiz_session("python", "snake", "l02-variables", abandoned_quiz)
	check_fn.call(not bool(st_ab["quiz_passed"]), "途中終了のクイズ結果では quiz_passed にならない")

	# クイズのみ合格 → cleared == false
	var pass_l02: Dictionary = {
		"lesson_id": "l02-variables",
		"passed": true,
		"completed": true,
		"items": [
			{"quiz_id": "q1-output", "outcome": "first_try", "mistakes": 0},
			{"quiz_id": "q2-choice", "outcome": "first_try", "mistakes": 0},
		],
	}
	var st_l02: Dictionary = store.record_quiz_session("python", "snake", "l02-variables", pass_l02)
	check_fn.call(bool(st_l02["quiz_passed"]) and not bool(st_l02["task_passed"]) and not bool(st_l02["cleared"]),
		"クイズ合格だけではレッスンクリアにならない")

	# l01-print でクイズ合格 → 課題と両方そろって cleared == true
	var pass_l01: Dictionary = {
		"lesson_id": "l01-print",
		"passed": true,
		"completed": true,
		"items": [
			{"quiz_id": "q1-output", "outcome": "first_try", "mistakes": 0},
			{"quiz_id": "q2-choice", "outcome": "first_try", "mistakes": 0},
		],
	}
	var st3: Dictionary = store.record_quiz_session("python", "snake", "l01-print", pass_l01)
	check_fn.call(bool(st3["task_passed"]) and bool(st3["quiz_passed"]) and bool(st3["cleared"]),
		"課題合格＋クイズ合格がそろってレッスンクリアになる")

	# 再読み込みで一致
	var reloaded := ProgressStore.new(path, clock_fn)
	check_fn.call(reloaded.load_data(), "保存した進捗を再読み込みできる")
	var rl_l01: Dictionary = reloaded.get_lesson_status("python", "snake", "l01-print")
	check_fn.call(bool(rl_l01["cleared"]) and int(rl_l01["quiz_attempts"]) == 2 and int(rl_l01["task_attempts"]) == 1,
		"再読み込み後もレッスン進捗と試行回数が一致する")

	# エラー類似問題とエラー再発前倒し
	reloaded.record_practice_result("python", "p1-width", {
		"error_name": "NameError", "cleared": true, "solved_first_try": true, "mistakes": 0, "step": 3,
	})
	var p_key: String = ReviewScheduler.make_error_practice_key("python", "NameError", "p1-width")
	fake_now[0] += 86400
	reloaded.record_review_answer(p_key, "first_try")  # box 1 -> 2 (+3日)
	var card_after_box2: Dictionary = reloaded.data["review_items"][p_key]
	check_fn.call(int(card_after_box2["box"]) == 2, "復習解答でエラー類似問題が box=2 に昇格する")
	reloaded.record_error_event("python", "NameError", true)   # 解決済み記録
	reloaded.record_error_event("python", "NameError", false)  # 再発
	var card_after_rec: Dictionary = reloaded.data["review_items"][p_key]
	check_fn.call(int(card_after_rec["box"]) == 1 and int(card_after_rec["due_at"]) <= fake_now[0] + 86400,
		"解決済みエラーの再発で box=2 の復習カードが1段下がり前倒しされる")

	# 時間を進めると get_due_reviews に出て、解答後に減る
	fake_now[0] += 300000
	var due_before: Array[Dictionary] = reloaded.get_due_reviews("python", "snake", db, 5)
	check_fn.call(due_before.size() >= 2, "時間が進むと期限到来の復習問題が取得できる")
	var first_due_key: String = str(due_before[0]["item_key"])
	var count_before: int = reloaded.get_due_review_count("python", "snake", db)
	reloaded.record_review_answer(first_due_key, "first_try")
	var count_after: int = reloaded.get_due_review_count("python", "snake", db)
	check_fn.call(count_after == count_before - 1, "復習に答えると期限到来件数が1件減る")

	# 教材変更耐性（存在しない lesson_id / quiz_id / practice_id が混ざっていても安全）
	reloaded.data["courses"]["python/snake"]["lessons"]["deleted-lesson"] = {
		"task_passed": true, "quiz_passed": true, "cleared": true,
	}
	reloaded.data["review_items"]["python/snake/deleted-lesson/q99"] = {
		"kind": "lesson_quiz", "language": "python", "genre": "snake",
		"lesson_id": "deleted-lesson", "quiz_id": "q99", "box": 0, "due_at": 1,
	}
	reloaded.data["review_items"]["python/error/NameError/deleted-p"] = {
		"kind": "error_practice", "language": "python",
		"error_name": "NameError", "practice_id": "deleted-p", "box": 0, "due_at": 1,
	}
	reloaded.save_data()
	var compat := ProgressStore.new(path, clock_fn)
	check_fn.call(compat.load_data(), "未知の教材 id を含む進捗も安全に読み込める")
	var summary: Dictionary = compat.get_course_summary("python", "snake", course)
	check_fn.call(int(summary["total_lessons"]) == 5 and int(summary["cleared_lessons"]) == 1
		and str(summary["next_lesson_id"]) == "l02-variables",
		"コース集計は現在の course.json 基準で未知レッスンを数えない")
	var compat_due: Array[Dictionary] = compat.get_due_reviews("python", "snake", db, 10)
	var has_deleted: bool = false
	for due_entry: Dictionary in compat_due:
		var k: String = str(due_entry.get("item_key", ""))
		if "deleted-" in k:
			has_deleted = true
	check_fn.call(not has_deleted, "get_due_reviews は実在しない問題をスキップする")
	check_fn.call(compat.data["review_items"].has("python/snake/deleted-lesson/q99"),
		"未知の復習カードはデータから勝手に削除せず保持する")

	# 破損復旧（壊れた本体で正常な .bak を上書きしないことも検証）
	var bak_test_path: String = TEST_PROGRESS_DIR + "/bak_guard.json"
	var bs := ProgressStore.new(bak_test_path, clock_fn)
	bs.load_data()
	bs.record_task_pass("python", "snake", "l01-print")
	bs.record_task_pass("python", "snake", "l02-variables")  # これで .bak に l01 のみの正常データが入る
	var saved_bak_before: String = FileAccess.get_file_as_string(bs.get_backup_path())
	# 本体を壊す
	var broken_file: FileAccess = FileAccess.open(bs.get_global_path(), FileAccess.WRITE)
	broken_file.store_string("{broken json!!!")
	broken_file.close()
	# 壊れた本体がある状態で別インスタンスが save_data() しても、正常な .bak を壊れた本体で上書きしない
	var bs_writer := ProgressStore.new(bak_test_path, clock_fn)
	bs_writer.record_task_pass("python", "snake", "l03-input")
	var saved_bak_after: String = FileAccess.get_file_as_string(bs.get_backup_path())
	check_fn.call(saved_bak_after == saved_bak_before,
		"壊れた本体がある状態で保存しても、正常な .bak を壊れた本体で上書きしない")
	var bs_check := ProgressStore.new(bak_test_path, clock_fn)
	bs_check.load_data()
	check_fn.call(bool(bs_check.get_lesson_status("python", "snake", "l03-input")["task_passed"]),
		"壊れた本体を退避した後に新しい正常データが本体に保存されている")

	# 本体が壊れた状態で load_data() → .corrupt.* 退避 & .bak から自動復元
	var rec_path: String = TEST_PROGRESS_DIR + "/recover.json"
	var rs := ProgressStore.new(rec_path, clock_fn)
	rs.load_data()
	rs.record_task_pass("python", "snake", "l01-print")
	rs.record_task_pass("python", "snake", "l02-variables")  # .bak には l01-print が入っている
	var bf2: FileAccess = FileAccess.open(rs.get_global_path(), FileAccess.WRITE)
	bf2.store_string("NOT JSON AT ALL")
	bf2.close()
	var rs_load := ProgressStore.new(rec_path, clock_fn)
	check_fn.call(rs_load.load_data() and "バックアップから復元" in rs_load.get_load_notice(),
		"壊れた progress.json 読み込み時に .bak から自動復元し通知が入る")
	check_fn.call(bool(rs_load.get_lesson_status("python", "snake", "l01-print")["task_passed"]),
		"復元したバックアップの進捗が保持されている")
	var dir_rec: DirAccess = DirAccess.open(TEST_PROGRESS_DIR)
	var found_corrupt: bool = false
	if dir_rec != null:
		for fname: String in dir_rec.get_files():
			if fname.begins_with("progress.corrupt."):
				found_corrupt = true
				break
	check_fn.call(found_corrupt, "壊れたファイルが progress.corrupt.* として退避されている")

	# 本体が消えて .bak だけ残っている（保存途中クラッシュ後）状態から復元
	if FileAccess.file_exists(rs.get_global_path()):
		DirAccess.remove_absolute(rs.get_global_path())
	var rs_missing_main := ProgressStore.new(rec_path, clock_fn)
	check_fn.call(rs_missing_main.load_data()
		and bool(rs_missing_main.get_lesson_status("python", "snake", "l01-print")["task_passed"])
		and "バックアップから復元" in rs_missing_main.get_load_notice(),
		"本体がなくても正常な .bak があれば自動復元する")

	# .bak も壊れているときは空の初期状態で安全起動
	var both_path: String = TEST_PROGRESS_DIR + "/both_broken.json"
	var bs_both := ProgressStore.new(both_path, clock_fn)
	var f_m: FileAccess = FileAccess.open(bs_both.get_global_path(), FileAccess.WRITE)
	f_m.store_string("{bad")
	f_m.close()
	var f_b: FileAccess = FileAccess.open(bs_both.get_backup_path(), FileAccess.WRITE)
	f_b.store_string("{bad bak")
	f_b.close()
	check_fn.call(bs_both.load_data() and "初期状態" in bs_both.get_load_notice(),
		"本体も .bak も壊れている場合は初期状態で安全に起動する")

	# 未知の将来版スキーマ保護（上書きしない）
	var future_path: String = TEST_PROGRESS_DIR + "/future.json"
	var f_store := ProgressStore.new(future_path, clock_fn)
	var future_raw: String = "{\"schema_version\": 999, \"courses\": {}, \"future_field\": \"keep\"}"
	var f_out: FileAccess = FileAccess.open(f_store.get_global_path(), FileAccess.WRITE)
	f_out.store_string(future_raw)
	f_out.close()
	check_fn.call(f_store.load_data() and f_store.is_read_only() and "新しいバージョン" in f_store.get_load_notice(),
		"将来版 schema_version=999 を読み取り専用で開く")
	check_fn.call(not f_store.save_data() and FileAccess.get_file_as_string(f_store.get_global_path()) == future_raw,
		"将来版進捗ファイルは save_data() で上書き破壊されない")

	# 時計の大幅逆行（+5年 → 現在時刻へ戻す）と小幅逆行（-10分）
	var skew_path: String = TEST_PROGRESS_DIR + "/skew.json"
	var skew_time: Array[int] = [1750000000 + 5 * 365 * 86400]
	var skew_clock: Callable = func() -> int: return skew_time[0]
	var skew_store := ProgressStore.new(skew_path, skew_clock)
	skew_store.load_data()
	skew_store.record_quiz_session("python", "snake", "l01-print", {
		"passed": true, "completed": true,
		"items": [{"quiz_id": "q1-output", "outcome": "first_try", "mistakes": 0}],
	})
	var q1_key: String = ReviewScheduler.make_lesson_quiz_key("python", "snake", "l01-print", "q1-output")
	# 5年過去へ戻して読み込む
	skew_time[0] = 1750000000
	var skew_reloaded := ProgressStore.new(skew_path, skew_clock)
	skew_reloaded.load_data()
	var fixed_due: int = int(skew_reloaded.data["review_items"][q1_key]["due_at"])
	check_fn.call(fixed_due == skew_time[0] + 86400,
		"5年の時計逆行時に30日超先の due_at が now + interval へ補正される")
	# 10分の小幅逆行では due_at を書き換えない
	skew_reloaded.save_data()
	skew_time[0] -= 600
	var minor_reloaded := ProgressStore.new(skew_path, skew_clock)
	minor_reloaded.load_data()
	check_fn.call(int(minor_reloaded.data["review_items"][q1_key]["due_at"]) == fixed_due,
		"10分の小幅な時計逆行では due_at を書き換えない")

	# コース単位リセット（他コースと ProjectStore のコードファイルは消えない）
	var proj := ProjectStore.new(TEST_PROJECTS_DIR, "python", "snake", "main.py")
	proj.save_code("print('keep me')\n")
	var reset_path: String = TEST_PROGRESS_DIR + "/reset.json"
	var rstore := ProgressStore.new(reset_path, clock_fn)
	rstore.load_data()
	rstore.record_task_pass("python", "snake", "l01-print")
	rstore.record_quiz_session("python", "snake", "l01-print", {
		"passed": true, "completed": true,
		"items": [{"quiz_id": "q1-output", "outcome": "first_try", "mistakes": 0}],
	})
	rstore.record_task_pass("python", "other_genre", "l01-other")
	rstore.record_practice_result("python", "p1-width", {
		"error_name": "NameError", "cleared": true, "solved_first_try": true, "mistakes": 0, "step": 3,
	})
	check_fn.call(rstore.reset_course("python", "snake"), "コース単位リセットが成功する")
	check_fn.call(not bool(rstore.get_lesson_status("python", "snake", "l01-print")["task_passed"]),
		"リセット対象コースのレッスン進捗が消える")
	check_fn.call(not rstore.data["review_items"].has(q1_key),
		"リセット対象コースの lesson_quiz 復習カードが消える")
	check_fn.call(bool(rstore.get_lesson_status("python", "other_genre", "l01-other")["task_passed"]),
		"別コースの進捗は残る")
	check_fn.call(rstore.data["review_items"].has(p_key),
		"error_practice の復習カードは残る")
	check_fn.call(proj.load_code() == "print('keep me')\n",
		"コースリセット後も ProjectStore のコードファイルは残る")

	check_fn.call(rstore.reset_all(), "全体リセットが成功する")
	check_fn.call(not bool(rstore.get_lesson_status("python", "other_genre", "l01-other")["task_passed"])
		and rstore.data["review_items"].is_empty(),
		"全体リセットですべての進捗と復習カードが初期化される")
	check_fn.call(proj.load_code() == "print('keep me')\n",
		"全体リセット後も ProjectStore のコードファイルは残る")

	_remove_dir(TEST_PROGRESS_DIR)
	_remove_dir(TEST_PROJECTS_DIR)
