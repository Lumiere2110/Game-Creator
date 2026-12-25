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
	res = QuizEvaluator.evaluate_answer(predict_item, "\"HP\" 3\nEND\n")
	check_fn.call(not bool(res.get("correct", true)) and "引用符" in str(res.get("message", "")),
		"出力予想：トークン単位の余計な引用符でも引用符案内が出る")
	res = QuizEvaluator.evaluate_answer(predict_item, " HP 3\nEND\n")
	check_fn.call(not bool(res.get("correct", true)) and "空白" in str(res.get("message", "")),
		"出力予想：先頭空白の混入は不正解で空白案内が出る")
	res = QuizEvaluator.evaluate_answer(predict_item, "")
	check_fn.call(not bool(res.get("correct", true)) and str(res.get("warning_kind", "")) == "",
		"出力予想：空入力は不正解になる")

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
	var expected_fw_predict: Dictionary = {
		"id": "q-fw-expected",
		"type": "predict_output",
		"answer": "スコア　３\n",
	}
	res = QuizEvaluator.evaluate_answer(expected_fw_predict, "スコア　３")
	check_fn.call(bool(res.get("correct", false)) and str(res.get("warning_kind", "")) == "",
		"出力予想：正解側に含まれる全角空白・全角数字は警告にせず正解にする")

	# choice / fill_blank / error_cause
	var nan_val: float = NAN
	var inf_val: float = INF
	for qtype: String in ["choice", "fill_blank", "error_cause"]:
		var item: Dictionary = {"id": "q-" + qtype, "type": qtype, "choices": ["A", "B", "C"], "answer": 1}
		check_fn.call(bool(QuizEvaluator.evaluate_answer(item, 1).get("correct", false)),
			"%s：正解番号で正解" % qtype)
		check_fn.call(bool(QuizEvaluator.evaluate_answer(item, 1.0).get("correct", false)),
			"%s：整数値の float（1.0）は正解" % qtype)
		check_fn.call(not bool(QuizEvaluator.evaluate_answer(item, 0).get("correct", true)),
			"%s：不正解番号で不正解" % qtype)
		check_fn.call(not bool(QuizEvaluator.evaluate_answer(item, 9).get("correct", true)),
			"%s：範囲外番号で不正解" % qtype)
		check_fn.call(not bool(QuizEvaluator.evaluate_answer(item, true).get("correct", true)),
			"%s：bool は正解にしない" % qtype)
		check_fn.call(not bool(QuizEvaluator.evaluate_answer(item, 1.5).get("correct", true)),
			"%s：非整数 float（1.5）は不正解" % qtype)
		check_fn.call(not bool(QuizEvaluator.evaluate_answer(item, 1.9).get("correct", true)),
			"%s：非整数 float（1.9）は不正解" % qtype)
		check_fn.call(not bool(QuizEvaluator.evaluate_answer(item, nan_val).get("correct", true)),
			"%s：NAN は不正解" % qtype)
		check_fn.call(not bool(QuizEvaluator.evaluate_answer(item, inf_val).get("correct", true)),
			"%s：INF は不正解" % qtype)

	# reorder
	var reorder_item: Dictionary = {
		"id": "q-re",
		"type": "reorder",
		"lines": ["a = 1", "a = a + 1", "print(a)"],
		"initial_order": [2, 0, 1],
	}
	check_fn.call(bool(QuizEvaluator.evaluate_answer(reorder_item, [0, 1, 2]).get("correct", false)),
		"reorder：正解順インデックスで正解")
	check_fn.call(bool(QuizEvaluator.evaluate_answer(reorder_item, [0.0, 1.0, 2.0]).get("correct", false)),
		"reorder：整数値の float 配列（JSON 由来）で正解")
	check_fn.call(not bool(QuizEvaluator.evaluate_answer(reorder_item, [0, 2, 1]).get("correct", true)),
		"reorder：不正解順インデックスで不正解")
	check_fn.call(not bool(QuizEvaluator.evaluate_answer(reorder_item, [0.9, 1.8, 2.7]).get("correct", true)),
		"reorder：非整数 float を含む配列は不正解")
	check_fn.call(not bool(QuizEvaluator.evaluate_answer(reorder_item, [0.0, nan_val, 2.0]).get("correct", true)),
		"reorder：NAN を含む配列は不正解")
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
	var reorder_no_init: Dictionary = {
		"id": "q-re-no-init",
		"type": "reorder",
		"lines": ["x = 1", "x = x + 2", "print(x)"],
	}
	var rng_no_init := RandomNumberGenerator.new()
	rng_no_init.seed = 7
	var init_omitted: Array[int] = QuizEvaluator.build_initial_reorder(reorder_no_init, rng_no_init, false)
	var init_omitted_sorted: Array[int] = []
	init_omitted_sorted.assign(init_omitted)
	init_omitted_sorted.sort()
	check_fn.call(init_omitted != identity_order and init_omitted_sorted == identity_order,
		"reorder：initial_order 省略時も正解順と異なる有効な順列を返す")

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

	# 期限到来前の first_try は box を上げず既存の due_at を維持する（指摘 2-1）
	var early_now: int = fake_now[0] + 60
	var early_from_box1: Dictionary = ReviewScheduler.apply_answer(c_first, "first_try", early_now)
	check_fn.call(int(early_from_box1["box"]) == 1
		and int(early_from_box1["due_at"]) == int(c_first["due_at"])
		and int(early_from_box1["attempts"]) == 2
		and int(early_from_box1["first_try_count"]) == 2
		and int(early_from_box1["last_reviewed_at"]) == early_now,
		"期限前の first_try では box=1 が昇格せず既存の due_at を維持する")
	var early_from_box0: Dictionary = ReviewScheduler.apply_answer(c_retry, "first_try", early_now)
	check_fn.call(int(early_from_box0["box"]) == 0
		and int(early_from_box0["due_at"]) == int(c_retry["due_at"]),
		"box=0 の期限前 first_try でも box=0・4時間後の due_at を維持する")
	var early_demote: Dictionary = ReviewScheduler.apply_answer(c_first, "retried", early_now)
	check_fn.call(int(early_demote["box"]) == 0 and int(early_demote["due_at"]) == early_now + 14400,
		"期限前でも retried なら降格と due_at 短縮を適用する")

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

	# 誤答降格・答え閲覧リセット・box=0 の retried・不正 outcome
	var card3: Dictionary = {"box": 3, "attempts": 3, "streak": 3, "lapses": 0}
	var after_retry: Dictionary = ReviewScheduler.apply_answer(card3, "retried", fake_now[0])
	check_fn.call(int(after_retry["box"]) == 2 and int(after_retry["streak"]) == 0 and int(after_retry["lapses"]) == 1,
		"box=3 で retried は box=2 へ1段降格")
	var card1: Dictionary = {"box": 1, "attempts": 1, "streak": 1, "lapses": 0}
	var after_retry1: Dictionary = ReviewScheduler.apply_answer(card1, "retried", fake_now[0])
	check_fn.call(int(after_retry1["box"]) == 0, "box=1 で retried は box=0 へ降格")
	var card0: Dictionary = {"box": 0, "attempts": 1, "streak": 0, "lapses": 1, "due_at": fake_now[0] - 10}
	var after_retry0: Dictionary = ReviewScheduler.apply_answer(card0, "retried", fake_now[0])
	check_fn.call(int(after_retry0["box"]) == 0 and int(after_retry0["lapses"]) == 2
		and int(after_retry0["due_at"]) == fake_now[0] + 14400,
		"box=0 で retried は box=0 のまま lapses+1・+4時間になる")
	var card4: Dictionary = {"box": 4, "attempts": 4, "streak": 4, "lapses": 0}
	var after_rev: Dictionary = ReviewScheduler.apply_answer(card4, "revealed", fake_now[0])
	check_fn.call(int(after_rev["box"]) == 0 and int(after_rev["revealed_count"]) == 1,
		"box=4 で revealed は box=0 にリセット")
	var after_invalid: Dictionary = ReviewScheduler.apply_answer(card3, "unknown_outcome", fake_now[0], {"lesson_id": "x"})
	check_fn.call(after_invalid == card3, "不正な outcome ではカード内容を変更しない")
	var after_abandoned: Dictionary = ReviewScheduler.apply_answer(card3, QuizEvaluator.OUTCOME_ABANDONED, fake_now[0])
	check_fn.call(after_abandoned == card3, "abandoned ではカード内容を変更しない")

	# エラー再発前倒しとクールダウン（多重降格防止）
	var rec_base: int = 1700000000
	var err_card: Dictionary = {"box": 4, "due_at": rec_base + 1209600}
	var after_rec: Dictionary = ReviewScheduler.apply_error_recurrence(err_card, rec_base)
	check_fn.call(int(after_rec["box"]) == 3 and int(after_rec["due_at"]) == rec_base + 86400,
		"エラー再発で box >= 2 のカードが1段下がり +1日に前倒しされる")
	var after_rec_soon: Dictionary = ReviewScheduler.apply_error_recurrence(after_rec, rec_base + 60)
	check_fn.call(int(after_rec_soon["box"]) == 3,
		"クールダウン時間内の連続エラー再発では多重降格しない")
	var after_rec_later: Dictionary = ReviewScheduler.apply_error_recurrence(
		after_rec_soon, rec_base + ReviewScheduler.ERROR_RECURRENCE_COOLDOWN_SEC
	)
	check_fn.call(int(after_rec_later["box"]) == 2,
		"クールダウン経過後のエラー再発では再び1段下がる")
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

	# 自主復習用 select_practice_items（期限前カードも含め box 昇順 → due_at 昇順 → lapses 降順 → 連続回避）
	var practice_items: Dictionary = {
		"p_b0_l1_late": {"kind": "lesson_quiz", "lesson_id": "l01", "box": 0, "due_at": now_sort + 500, "lapses": 2},
		"p_b0_l1_early": {"kind": "lesson_quiz", "lesson_id": "l01", "box": 0, "due_at": now_sort + 100, "lapses": 1},
		"p_b0_l2": {"kind": "lesson_quiz", "lesson_id": "l02", "box": 0, "due_at": now_sort + 200, "lapses": 1},
		"p_b2_high": {"kind": "lesson_quiz", "lesson_id": "l03", "box": 2, "due_at": now_sort + 300, "lapses": 5},
		"p_b2_low": {"kind": "lesson_quiz", "lesson_id": "l04", "box": 2, "due_at": now_sort + 300, "lapses": 1},
	}
	var prac_picked: Array[Dictionary] = ReviewScheduler.select_practice_items(practice_items, 5)
	check_fn.call(prac_picked.size() == 5
		and str(prac_picked[0]["item_key"]) == "p_b0_l1_early"
		and str(prac_picked[1]["item_key"]) == "p_b0_l2"
		and str(prac_picked[2]["item_key"]) == "p_b0_l1_late"
		and str(prac_picked[3]["item_key"]) == "p_b2_high"
		and str(prac_picked[4]["item_key"]) == "p_b2_low",
		"select_practice_items が期限前も含め box→due_at→lapses 優先かつ同レッスン連続回避で選ぶ")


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

	# クイズ途中終了（completed == false）や completed 省略・passed 食い違いの扱い（指摘 1-6）
	var abandoned_quiz: Dictionary = {
		"lesson_id": "l02-variables",
		"passed": true,
		"completed": false,
		"items": [{"quiz_id": "q1-output", "outcome": "abandoned", "mistakes": 0}],
	}
	var st_ab: Dictionary = store.record_quiz_session("python", "snake", "l02-variables", abandoned_quiz)
	check_fn.call(not bool(st_ab["quiz_passed"]), "途中終了のクイズ結果では quiz_passed にならない")
	var missing_completed_quiz: Dictionary = {
		"lesson_id": "l02-variables",
		"passed": true,
		"items": [{"quiz_id": "q1-output", "outcome": "first_try", "mistakes": 0}],
	}
	var st_missing_comp: Dictionary = store.record_quiz_session("python", "snake", "l02-variables", missing_completed_quiz)
	check_fn.call(not bool(st_missing_comp["quiz_passed"]) and int(st_missing_comp["quiz_attempts"]) == 0,
		"completed 省略時は未完了扱いとなり試行回数も加算されない")
	var mismatch_passed_quiz: Dictionary = {
		"lesson_id": "l03-input",
		"passed": true,
		"completed": true,
		"items": [
			{"quiz_id": "q1-output", "outcome": "first_try", "mistakes": 0},
			{"quiz_id": "q2-choice", "outcome": "retried", "mistakes": 1},
		],
	}
	var st_mismatch: Dictionary = store.record_quiz_session("python", "snake", "l03-input", mismatch_passed_quiz)
	check_fn.call(not bool(st_mismatch["quiz_passed"]) and int(st_mismatch["quiz_attempts"]) == 1,
		"passed と items が食い違うときは items 集計を正本として不合格にする")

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
	# 直後の再挑戦（期限前）でも既存復習カードの box は不当昇格しない（指摘 2-1）
	var q1_l01_key: String = ReviewScheduler.make_lesson_quiz_key("python", "snake", "l01-print", "q1-output")
	var q2_l01_key: String = ReviewScheduler.make_lesson_quiz_key("python", "snake", "l01-print", "q2-choice")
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
	check_fn.call(int(store.data["review_items"][q1_l01_key]["box"]) == 1
		and int(store.data["review_items"][q2_l01_key]["box"]) == 0,
		"クイズ再挑戦（期限前）では q1(box=1) も前回誤答の q2(box=0) も不当昇格しない")

	# 再読み込みで一致
	var reloaded := ProgressStore.new(path, clock_fn)
	check_fn.call(reloaded.load_data(), "保存した進捗を再読み込みできる")
	var rl_l01: Dictionary = reloaded.get_lesson_status("python", "snake", "l01-print")
	check_fn.call(bool(rl_l01["cleared"]) and int(rl_l01["quiz_attempts"]) == 2 and int(rl_l01["task_attempts"]) == 1,
		"再読み込み後もレッスン進捗と試行回数が一致する")

	# エラー類似問題とエラー再発前倒し（連続再発で多重降格しないことも確認：指摘 2-2）
	reloaded.record_practice_result("python", "p1-width", {
		"error_name": "NameError", "cleared": true, "solved_first_try": true, "mistakes": 0, "step": 3,
	})
	var p_key: String = ReviewScheduler.make_error_practice_key("python", "NameError", "p1-width")
	fake_now[0] += 86400
	reloaded.record_review_answer(p_key, "first_try")  # box 1 -> 2 (+3日)
	fake_now[0] += 259200
	reloaded.record_review_answer(p_key, "first_try")  # box 2 -> 3 (+7日)
	var card_after_box3: Dictionary = reloaded.data["review_items"][p_key]
	check_fn.call(int(card_after_box3["box"]) == 3, "復習解答でエラー類似問題が box=3 に昇格する")
	reloaded.record_error_event("python", "NameError", true)   # 解決済み記録
	reloaded.record_error_event("python", "NameError", false)  # 再発 1回目 → box 3 -> 2
	reloaded.record_error_event("python", "NameError", false)  # 連続再発 2回目 → 降格しない
	reloaded.record_error_event("python", "NameError", false)  # 連続再発 3回目 → 降格しない
	var card_after_rec: Dictionary = reloaded.data["review_items"][p_key]
	check_fn.call(int(card_after_rec["box"]) == 2 and int(card_after_rec["due_at"]) <= fake_now[0] + 86400,
		"解決済みエラーの連続再発でも1回だけ1段下がり多重降格しない")
	# 再解決してもクールダウン以内は降格せず、クールダウン経過後の再発で再び1段下がる
	reloaded.record_error_event("python", "NameError", true)
	fake_now[0] += 60
	reloaded.record_error_event("python", "NameError", false)
	check_fn.call(int(reloaded.data["review_items"][p_key]["box"]) == 2,
		"再解決直後（クールダウン内）の再発では多重降格しない")
	reloaded.record_error_event("python", "NameError", true)
	fake_now[0] += ReviewScheduler.ERROR_RECURRENCE_COOLDOWN_SEC
	reloaded.record_error_event("python", "NameError", false)
	check_fn.call(int(reloaded.data["review_items"][p_key]["box"]) == 1,
		"再解決＋クールダウン経過後の再発では再び1段下がる")

	# get_next_review_due_at（カードなし時は -1、カードあり時は最も早い due_at を返す）
	var empty_next_store := ProgressStore.new(TEST_PROGRESS_DIR + "/next_due_empty.json", clock_fn)
	empty_next_store.load_data()
	check_fn.call(empty_next_store.get_next_review_due_at("python", "snake", db) == -1,
		"get_next_review_due_at：カードがないときは -1 を返す")
	empty_next_store.record_quiz_session("python", "snake", "l01-print", {
		"completed": true,
		"items": [
			{"quiz_id": "q1-output", "outcome": "first_try", "mistakes": 0},  # +86400
			{"quiz_id": "q2-choice", "outcome": "retried", "mistakes": 1},    # +14400
		],
	})
	# 実在しないカードの超早期 due_at が混ざっていても無視される
	empty_next_store.data["review_items"]["python/snake/deleted-l/q99"] = {
		"kind": "lesson_quiz", "language": "python", "genre": "snake",
		"lesson_id": "deleted-l", "quiz_id": "q99", "box": 0, "due_at": 1,
	}
	check_fn.call(empty_next_store.get_next_review_due_at("python", "snake", db) == fake_now[0] + 14400,
		"get_next_review_due_at：実在カードのうち最も早い due_at（+4時間）を返す")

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
	var expected_total: int = 0
	var course_units_var: Variant = course.get("units", [])
	if course_units_var is Array:
		var course_units: Array = course_units_var
		for unit_var: Variant in course_units:
			if unit_var is Dictionary:
				var unit_dict: Dictionary = unit_var
				var unit_lessons_var: Variant = unit_dict.get("lessons", [])
				if unit_lessons_var is Array:
					var unit_lessons: Array = unit_lessons_var
					expected_total += unit_lessons.size()
	var summary: Dictionary = compat.get_course_summary("python", "snake", course)
	check_fn.call(expected_total >= 9 and int(summary["total_lessons"]) == expected_total
		and int(summary["cleared_lessons"]) == 1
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
	check_fn.call(FileAccess.file_exists(rs.get_global_path()),
		"バックアップ復元後に本体 progress.json が書き戻される")
	var rs_reopen := ProgressStore.new(rec_path, clock_fn)
	check_fn.call(rs_reopen.load_data() and rs_reopen.get_load_notice() == ""
		and bool(rs_reopen.get_lesson_status("python", "snake", "l01-print")["task_passed"]),
		"書き戻された本体を次回読み込むと復元通知は繰り返されない")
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
	var rs_missing_reopen := ProgressStore.new(rec_path, clock_fn)
	check_fn.call(rs_missing_reopen.load_data() and rs_missing_reopen.get_load_notice() == "",
		"本体欠損からの復元後も本体が書き戻され次回は通知なしで開く")

	# 本体欠損＋.bak 破損時の通知と退避（指摘 1-3）
	var bak_only_dir: String = TEST_PROGRESS_DIR + "/bak_only_broken"
	var bak_only_path: String = bak_only_dir + "/progress.json"
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(bak_only_dir))
	var bs_bak_only := ProgressStore.new(bak_only_path, clock_fn)
	var f_only_bak: FileAccess = FileAccess.open(bs_bak_only.get_backup_path(), FileAccess.WRITE)
	f_only_bak.store_string("{broken bak only")
	f_only_bak.close()
	check_fn.call(bs_bak_only.load_data()
		and "バックアップ" in bs_bak_only.get_load_notice()
		and "初期状態" in bs_bak_only.get_load_notice()
		and not FileAccess.file_exists(bs_bak_only.get_backup_path()),
		"本体欠損＋.bak 破損時は .bak を退避し初期状態起動の通知が出る")
	var dir_bak_only: DirAccess = DirAccess.open(bak_only_dir)
	var found_bak_corrupt: bool = false
	if dir_bak_only != null:
		for fname: String in dir_bak_only.get_files():
			if fname.begins_with("progress.corrupt."):
				found_bak_corrupt = true
				break
	check_fn.call(found_bak_corrupt, "本体欠損＋.bak 破損時に壊れた .bak が progress.corrupt.* へ退避される")

	# .bak も壊れているときは両方を退避して空の初期状態で安全起動し、再起動で通知を繰り返さない（指摘 6）
	var both_dir: String = TEST_PROGRESS_DIR + "/both_broken_dir"
	var both_path: String = both_dir + "/progress.json"
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(both_dir))
	var bs_both := ProgressStore.new(both_path, clock_fn)
	var f_m: FileAccess = FileAccess.open(bs_both.get_global_path(), FileAccess.WRITE)
	f_m.store_string("{bad")
	f_m.close()
	var f_b: FileAccess = FileAccess.open(bs_both.get_backup_path(), FileAccess.WRITE)
	f_b.store_string("{bad bak")
	f_b.close()
	check_fn.call(bs_both.load_data() and "初期状態" in bs_both.get_load_notice()
		and not FileAccess.file_exists(bs_both.get_global_path())
		and not FileAccess.file_exists(bs_both.get_backup_path()),
		"本体も .bak も壊れている場合は両方を退避して初期状態で安全に起動する")
	var dir_both: DirAccess = DirAccess.open(both_dir)
	var both_corrupt_count: int = 0
	if dir_both != null:
		for fname: String in dir_both.get_files():
			if fname.begins_with("progress.corrupt."):
				both_corrupt_count += 1
	check_fn.call(both_corrupt_count == 2,
		"本体と .bak の両方が破損したときに2ファイルとも progress.corrupt.* へ退避される")
	var bs_both_reopen := ProgressStore.new(both_path, clock_fn)
	check_fn.call(bs_both_reopen.load_data() and bs_both_reopen.get_load_notice() == "",
		"両方破損の直後に保存せず再起動しても2回目の破損通知が出ない")

	# JSON 構文は正しいが型が壊れているデータの安全な読み込み・拒否（指摘 1-4）
	var bad_schemas: Array[String] = [
		"{\"schema_version\": 0}",
		"{\"schema_version\": 1.5}",
		"{\"schema_version\": true}",
		"{\"schema_version\": 1e30}",
		"{\"schema_version\": 1, \"courses\": []}",
	]
	for idx_bad: int in range(bad_schemas.size()):
		var bad_type_path: String = "%s/bad_schema_%d/progress.json" % [TEST_PROGRESS_DIR, idx_bad]
		DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(bad_type_path.get_base_dir()))
		var st_bad := ProgressStore.new(bad_type_path, clock_fn)
		var f_bad: FileAccess = FileAccess.open(st_bad.get_global_path(), FileAccess.WRITE)
		f_bad.store_string(bad_schemas[idx_bad])
		f_bad.close()
		check_fn.call(st_bad.load_data() and "初期状態" in st_bad.get_load_notice(),
			"不正な型スキーマ（ケース %d）は破損扱いで安全に初期化される" % idx_bad)

	var malformed_values_path: String = TEST_PROGRESS_DIR + "/malformed_values/progress.json"
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(malformed_values_path.get_base_dir()))
	var mv_store := ProgressStore.new(malformed_values_path, clock_fn)
	var f_mv: FileAccess = FileAccess.open(mv_store.get_global_path(), FileAccess.WRITE)
	f_mv.store_string(JSON.stringify({
		"schema_version": 1,
		"saved_at": null,
		"last_seen_at": null,
		"courses": {
			"python/snake": {
				"lessons": {
					"l01-print": {
						"task_passed": "false",
						"quiz_passed": true,
						"cleared": true,
						"task_attempts": null,
					},
					"l02-variables": {
						"task_passed": false,
						"quiz_passed": true,
						"cleared": true,
					},
				},
			},
		},
		"review_items": {
			"python/snake/l01-print/q1-output": {
				"kind": "lesson_quiz",
				"language": "python",
				"genre": "snake",
				"lesson_id": "l01-print",
				"quiz_id": "q1-output",
				"box": null,
				"due_at": "invalid",
			},
		},
	}))
	f_mv.close()
	check_fn.call(mv_store.load_data() and mv_store.get_load_notice() == "",
		"内部の型が壊れた JSON でもクラッシュせず既定値で正規化して読み込める")
	var mv_l01: Dictionary = mv_store.get_lesson_status("python", "snake", "l01-print")
	var mv_l02: Dictionary = mv_store.get_lesson_status("python", "snake", "l02-variables")
	check_fn.call(not bool(mv_l01["task_passed"]) and bool(mv_l01["quiz_passed"]) and not bool(mv_l01["cleared"])
		and int(mv_l01["task_attempts"]) == 0,
		"文字列 \"false\" は true にならず、null も 0 に正規化され cleared が再計算される")
	check_fn.call(not bool(mv_l02["cleared"]),
		"task_passed=false なのに cleared=true の不整合データは cleared=false に補正される")
	var mv_card: Dictionary = mv_store.data["review_items"]["python/snake/l01-print/q1-output"]
	check_fn.call(int(mv_card["box"]) == 0 and int(mv_card["due_at"]) == 0,
		"復習カードの box=null や due_at=文字列 も 0 に安全正規化される")

	# 未知の将来版スキーマ保護（上書きしない・record_* / reset_* / load_data なし save_data も保護：指摘 1-2）
	var future_path: String = TEST_PROGRESS_DIR + "/future.json"
	var f_store := ProgressStore.new(future_path, clock_fn)
	var future_raw: String = "{\"schema_version\": 999, \"courses\": {}, \"review_items\": {}, \"future_field\": \"keep\"}"
	var f_out: FileAccess = FileAccess.open(f_store.get_global_path(), FileAccess.WRITE)
	f_out.store_string(future_raw)
	f_out.close()
	check_fn.call(f_store.load_data() and f_store.is_read_only() and "新しいバージョン" in f_store.get_load_notice(),
		"将来版 schema_version=999 を読み取り専用で開く")
	check_fn.call(not f_store.save_data() and FileAccess.get_file_as_string(f_store.get_global_path()) == future_raw,
		"将来版進捗ファイルは save_data() で上書き破壊されない")
	var f_data_before: Dictionary = f_store.data.duplicate(true)
	var f_task_st: Dictionary = f_store.record_task_pass("python", "snake", "l01-print")
	var f_quiz_st: Dictionary = f_store.record_quiz_session("python", "snake", "l01-print", {
		"completed": true,
		"items": [{"quiz_id": "q1-output", "outcome": "first_try", "mistakes": 0}],
	})
	f_store.record_practice_result("python", "p1-width", {
		"error_name": "NameError", "cleared": true, "solved_first_try": true,
	})
	f_store.record_error_event("python", "NameError", false)
	f_store.record_review_answer("python/snake/l01-print/q1-output", "first_try")
	check_fn.call(not bool(f_task_st["task_passed"]) and not bool(f_quiz_st["quiz_passed"])
		and f_store.data == f_data_before
		and FileAccess.get_file_as_string(f_store.get_global_path()) == future_raw,
		"将来版読み込み後の全 record_* はメモリもファイルも書き換えない")
	check_fn.call(not f_store.reset_course("python", "snake") and not f_store.reset_all()
		and FileAccess.get_file_as_string(f_store.get_global_path()) == future_raw,
		"将来版読み込み後の reset_course / reset_all も拒否される")
	var f_blind_writer := ProgressStore.new(future_path, clock_fn)
	check_fn.call(not f_blind_writer.save_data() and f_blind_writer.is_read_only()
		and FileAccess.get_file_as_string(f_store.get_global_path()) == future_raw,
		"load_data() なしで別インスタンスから save_data() しても将来版ファイルを上書き破壊しない")

	# 本体破損＋.bak が将来版のときも load_data() なし save_data() で将来版 .bak をすり抜けない（指摘 8）
	var future_bak_dir: String = TEST_PROGRESS_DIR + "/future_bak_broken_main"
	var future_bak_path: String = future_bak_dir + "/progress.json"
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(future_bak_dir))
	var f_bak_helper := ProgressStore.new(future_bak_path, clock_fn)
	var f_broken_main: FileAccess = FileAccess.open(f_bak_helper.get_global_path(), FileAccess.WRITE)
	f_broken_main.store_string("{corrupt main")
	f_broken_main.close()
	var f_future_bak: FileAccess = FileAccess.open(f_bak_helper.get_backup_path(), FileAccess.WRITE)
	f_future_bak.store_string(future_raw)
	f_future_bak.close()
	var f_bak_blind := ProgressStore.new(future_bak_path, clock_fn)
	check_fn.call(not f_bak_blind.save_data() and f_bak_blind.is_read_only()
		and FileAccess.get_file_as_string(f_bak_helper.get_backup_path()) == future_raw
		and FileAccess.get_file_as_string(f_bak_helper.get_global_path()) == "{corrupt main",
		"本体破損＋将来版 .bak の状態で load_data() なし save_data() しても将来版チェックをすり抜けない")

	# 時計の大幅逆行（+5年・+10日 → 現在時刻へ戻す）、last_seen_at 欠損未来期限、小幅逆行（-10分）（指摘 1-1）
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

	# 1時間超〜30日未満（10日）の時計逆行で box=0（4時間）と box=1（1日）がともに補正される
	var skew10_path: String = TEST_PROGRESS_DIR + "/skew_10days.json"
	var skew10_time: Array[int] = [1750000000 + 10 * 86400]
	var skew10_clock: Callable = func() -> int: return skew10_time[0]
	var skew10_store := ProgressStore.new(skew10_path, skew10_clock)
	skew10_store.load_data()
	skew10_store.record_quiz_session("python", "snake", "l01-print", {
		"completed": true,
		"items": [
			{"quiz_id": "q1-output", "outcome": "first_try", "mistakes": 0},  # box=1 (+1日)
			{"quiz_id": "q2-choice", "outcome": "retried", "mistakes": 1},    # box=0 (+4時間)
		],
	})
	skew10_time[0] = 1750000000
	var skew10_reloaded := ProgressStore.new(skew10_path, skew10_clock)
	skew10_reloaded.load_data()
	var q2_key: String = ReviewScheduler.make_lesson_quiz_key("python", "snake", "l01-print", "q2-choice")
	check_fn.call(int(skew10_reloaded.data["review_items"][q1_key]["due_at"]) == skew10_time[0] + 86400
		and int(skew10_reloaded.data["review_items"][q2_key]["due_at"]) == skew10_time[0] + 14400,
		"10日の時計逆行でも box=0（+4時間）と box=1（+1日）の due_at が正しく補正される")

	# last_seen_at が欠損（0）でも 30日超先の異常な due_at は無条件で補正される
	var no_seen_path: String = TEST_PROGRESS_DIR + "/skew_no_last_seen.json"
	var no_seen_store := ProgressStore.new(no_seen_path, skew10_clock)
	var f_ns: FileAccess = FileAccess.open(no_seen_store.get_global_path(), FileAccess.WRITE)
	f_ns.store_string(JSON.stringify({
		"schema_version": 1,
		"saved_at": 0,
		"last_seen_at": 0,
		"courses": {},
		"review_items": {
			q2_key: {
				"kind": "lesson_quiz",
				"language": "python",
				"genre": "snake",
				"lesson_id": "l01-print",
				"quiz_id": "q2-choice",
				"box": 0,
				"due_at": skew10_time[0] + ReviewScheduler.MAX_INTERVAL_SEC + 9999,
			},
		},
		"error_stats": {},
	}))
	f_ns.close()
	no_seen_store.load_data()
	check_fn.call(int(no_seen_store.data["review_items"][q2_key]["due_at"]) == skew10_time[0] + 14400,
		"last_seen_at 欠損時でも 30日超先の異常な due_at は無条件で補正される")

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
