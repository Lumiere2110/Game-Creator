extends RefCounted
## 段階6 新規UI（QuizPanel・ReviewPanel）のヘッドレステスト。
## 本物の進捗ファイル（user://progress/progress.json）には触れず、専用の一時パスだけを使う。
## ランナーの起動や長い待機は行わず、偽時計とフレーム送りだけで検証する。

const TEST_PROGRESS_DIR := "user://test_progress_ui"
const TEST_PROJECTS_DIR := "user://test_progress_ui_projects"


static func run_all(tree: SceneTree, check_fn: Callable) -> void:
	await _test_quiz_panel_all_five_types(tree, check_fn)
	await _test_quiz_panel_retry_pass_and_task_clear(tree, check_fn)
	await _test_quiz_panel_abort_and_keyboard(tree, check_fn)
	await _test_quiz_panel_reorder_fixed_blocks_and_tabs(tree, check_fn)
	await _test_review_panel_empty_and_self_study(tree, check_fn)
	await _test_review_panel_mixed_and_persistence(tree, check_fn)
	await _test_review_panel_abort_partial(tree, check_fn)
	await _test_review_panel_abort_during_explanation(tree, check_fn)
	await _test_practice_double_close_guards(tree, check_fn)
	_test_review_time_format(check_fn)
	await _test_main_lesson_clear_and_restart(tree, check_fn)
	await _test_main_quiz_retry_persistence_and_status(tree, check_fn)
	await _test_main_review_entry_and_error_recording(tree, check_fn)
	await _test_main_game_mode_error_and_practice_recording(tree, check_fn)
	await _test_main_reset_with_confirmation(tree, check_fn)
	await _test_main_overlay_mutual_exclusion_and_esc(tree, check_fn)
	await _test_main_corrupt_restore_and_save_failure(tree, check_fn)
	_remove_dir(TEST_PROGRESS_DIR)
	_remove_dir(TEST_PROJECTS_DIR)


static func _remove_dir(path: String) -> void:
	var dir: DirAccess = DirAccess.open(path)
	if dir == null:
		return
	for sub: String in dir.get_directories():
		_remove_dir(path.path_join(sub))
	for file_name: String in dir.get_files():
		dir.remove(file_name)
	DirAccess.remove_absolute(path)


## 実教材から5形式すべてのクイズを1問ずつ集めたテスト用レッスンを組み立てる。
static func _build_five_type_lesson(db: ContentDB) -> Dictionary:
	var q_predict: Dictionary = db.find_lesson_quiz("python", "snake", "l01-print", "q1-output")
	var q_choice: Dictionary = db.find_lesson_quiz("python", "snake", "l01-print", "q2-choice")
	var q_fill: Dictionary = db.find_lesson_quiz("python", "snake", "l02-variables", "q3-fill")
	var q_error: Dictionary = db.find_lesson_quiz("python", "snake", "l03-input", "q3-error")
	var q_reorder: Dictionary = db.find_lesson_quiz("python", "snake", "l01-print", "q4-reorder")
	return {
		"id": "test-five-types",
		"title": "5形式まとめテスト",
		"quiz": [q_predict, q_choice, q_fill, q_error, q_reorder],
	}


## 1問の並べ替え問題を move_reorder_line だけで正解順 [0, 1, ..., n-1] に並べ替える。
static func _solve_reorder_by_buttons(panel: QuizPanel) -> void:
	var n: int = panel.current_reorder.size()
	for target_pos: int in range(n):
		var cur_pos: int = panel.current_reorder.find(target_pos)
		while cur_pos > target_pos:
			panel.move_reorder_line(cur_pos, -1)
			cur_pos -= 1


static func _test_quiz_panel_all_five_types(tree: SceneTree, check_fn: Callable) -> void:
	print("[QuizPanel 5 types]")
	var db := ContentDB.new()
	db.load_catalog()
	var lesson: Dictionary = _build_five_type_lesson(db)
	var hl: CodeHighlighter = EditorScreen.build_highlighter(db.get_editor_config("python"))
	var rng := RandomNumberGenerator.new()
	rng.seed = 2026

	var panel := QuizPanel.new()
	panel.setup(lesson, hl, false, false, rng)
	var finished_results: Array[Dictionary] = []
	panel.quiz_finished.connect(func(r: Dictionary) -> void: finished_results.append(r))
	tree.root.add_child(panel)
	await tree.process_frame

	# 1問目: predict_output（答えを見るロック・全角警告はミス非加算・正解）
	check_fn.call(panel.questions.size() == 5 and str(panel.current_question().get("type", "")) == "predict_output",
		"QuizPanel：1問目に predict_output が表示される")
	check_fn.call(panel.reveal_button.disabled and not panel.reveal_answer(),
		"QuizPanel：1回も間違える前は「答えを見る」が無効で実行できない")
	panel.answer_edit.text = "HP　3\nEND\n"
	var fw_res: Dictionary = panel.submit_text_answer()
	check_fn.call(str(fw_res.get("warning_kind", "")) == "fullwidth"
		and panel.current_mistakes == 0 and panel.reveal_button.disabled,
		"QuizPanel：全角警告時はミス加算されず「答えを見る」も無効のまま")
	panel.answer_edit.text = "HP 3\nEND"
	var p_ok: Dictionary = panel.submit_text_answer()
	check_fn.call(bool(p_ok.get("correct", false)) and panel.current_solved and panel.explanation_label.visible,
		"QuizPanel：predict_output に正解すると解説が出て次へ進める")
	panel.next_question()

	# 2問目: choice（シード固定シャッフル＋1回で正解）
	check_fn.call(str(panel.current_question().get("type", "")) == "choice" and panel.choice_buttons.size() == 4,
		"QuizPanel：2問目に choice の選択肢ボタンが並ぶ")
	var choice_ans: int = int(panel.current_question().get("answer", -1))
	var choice_disp: int = panel.find_display_index_for_original(choice_ans)
	check_fn.call(choice_disp >= 0, "QuizPanel：choice の正解位置をシャッフル後も追跡できる")
	var c_ok: Dictionary = panel.choose_option(choice_disp)
	check_fn.call(bool(c_ok.get("correct", false)) and panel.current_mistakes == 0,
		"QuizPanel：choice を1回で正解できる")
	panel.next_question()

	# 3問目: fill_blank（1回誤答で答えを見る解放 → その後正解で retried）
	check_fn.call(str(panel.current_question().get("type", "")) == "fill_blank" and panel.code_view.visible,
		"QuizPanel：3問目に fill_blank のコードと選択肢が表示される")
	var fill_ans: int = int(panel.current_question().get("answer", -1))
	var fill_disp: int = panel.find_display_index_for_original(fill_ans)
	var fill_wrong: int = (fill_disp + 1) % panel.choice_buttons.size()
	check_fn.call(panel.reveal_button.disabled, "QuizPanel：fill_blank も誤答前は「答えを見る」が無効")
	var f_wrong: Dictionary = panel.choose_option(fill_wrong)
	check_fn.call(not bool(f_wrong.get("correct", true))
		and panel.choice_buttons[fill_wrong].disabled
		and panel.current_mistakes == 1
		and not panel.reveal_button.disabled,
		"QuizPanel：1回間違えると「答えを見る」が有効になり、誤答ボタンが無効化される")
	var f_ok: Dictionary = panel.choose_option(fill_disp)
	check_fn.call(bool(f_ok.get("correct", false)) and not ("___" in panel.code_view.text),
		"QuizPanel：fill_blank 正解後にコードの空欄が埋まった形で表示される")
	panel.next_question()

	# 4問目: error_cause（エラー行ハイライト＋1回誤答後に「答えを見る」で revealed）
	check_fn.call(str(panel.current_question().get("type", "")) == "error_cause" and panel.code_view.visible,
		"QuizPanel：4問目に error_cause が表示される")
	var expected_line: int = int(panel.current_question().get("expected_line", 0))
	check_fn.call(expected_line > 0 and panel.code_view.get_line_background_color(expected_line - 1) == QuizPanel.ERROR_LINE_COLOR,
		"QuizPanel：error_cause の expected_line 行がエラー色でハイライトされる")
	var err_ans: int = int(panel.current_question().get("answer", -1))
	var err_disp: int = panel.find_display_index_for_original(err_ans)
	var err_wrong: int = (err_disp + 1) % panel.choice_buttons.size()
	panel.choose_option(err_wrong)
	check_fn.call(panel.reveal_answer() and panel.current_revealed and panel.current_solved,
		"QuizPanel：1回間違えた後に「答えを見る」で答えと解説を表示できる")
	check_fn.call("答え：" in panel.feedback_label.text and panel.explanation_label.visible,
		"QuizPanel：答えを見たときに答え本文と解説が表示される")
	panel.next_question()

	# 5問目: reorder（初期順が正解順と違う → 上下ボタン移動で正解）
	check_fn.call(str(panel.current_question().get("type", "")) == "reorder",
		"QuizPanel：5問目に reorder が表示される")
	var identity_3: Array[int] = [0, 1, 2]
	check_fn.call(panel.current_reorder != identity_3 and panel.reorder_up_buttons.size() == 3,
		"QuizPanel：reorder の初期順は正解順と異なり、行ごとに上下ボタンがある")
	_solve_reorder_by_buttons(panel)
	var r_ok: Dictionary = panel.submit_reorder_answer()
	check_fn.call(bool(r_ok.get("correct", false)) and panel.current_solved,
		"QuizPanel：reorder を上下移動ボタンで並べ替えて正解できる")
	panel.next_question()

	# 結果サマリー確認（3問 first_try / 1問 retried / 1問 revealed → 不合格）
	check_fn.call(panel.is_summary and "もう一度挑戦しよう" in panel.summary_label.text,
		"QuizPanel：間違えた問題・答えを見た問題があるとサマリーで不合格になる")
	var result: Dictionary = panel.get_result()
	var summary: Dictionary = result["summary"]
	check_fn.call(str(result.get("lesson_id", "")) == "test-five-types"
		and bool(result.get("completed", false))
		and not bool(result.get("passed", true))
		and int(summary.get("first_try_count", -1)) == 3
		and int(summary.get("retried_count", -1)) == 1
		and int(summary.get("revealed_count", -1)) == 1,
		"QuizPanel：get_result の集計（first_try=3, retried=1, revealed=1, passed=false）が正確")

	panel.close()
	panel.close()  # 二重発火しないことも確認
	check_fn.call(finished_results.size() == 1 and finished_results[0] == result,
		"QuizPanel：close() で quiz_finished シグナルが1回だけ発火する")

	panel.queue_free()
	await tree.process_frame


static func _test_quiz_panel_retry_pass_and_task_clear(tree: SceneTree, check_fn: Callable) -> void:
	print("[QuizPanel retry & pass]")
	var db := ContentDB.new()
	db.load_catalog()
	var lesson: Dictionary = db.get_lesson("python", "snake", "l01-print")
	var rng := RandomNumberGenerator.new()
	rng.seed = 777

	var panel := QuizPanel.new()
	panel.setup(lesson, null, true, false, rng)
	var received: Array[Dictionary] = []
	panel.quiz_finished.connect(func(r: Dictionary) -> void: received.append(r))
	tree.root.add_child(panel)
	await tree.process_frame

	# 1回目：1問目でわざと間違えてから全問進み、サマリーから retry()
	var first_q: Dictionary = panel.current_question()
	if str(first_q.get("type", "")) == "predict_output":
		panel.answer_edit.text = "WRONG"
		panel.submit_text_answer()
	_finish_all_questions_correctly(panel)
	check_fn.call(panel.is_summary and not bool(panel.get_result().get("passed", true)),
		"QuizPanel：1回目は不合格サマリーになる")

	panel.retry()
	check_fn.call(not panel.is_summary and panel.current_index == 0 and panel.item_results.is_empty(),
		"QuizPanel：retry() で最初から再挑戦できる")
	_finish_all_questions_correctly(panel)
	check_fn.call(panel.is_summary and "レッスンクリア！" in panel.summary_label.text,
		"QuizPanel：task_passed=true かつ全問1回正解で「レッスンクリア！」が表示される")
	panel.close()
	check_fn.call(received.size() == 1 and bool(received[0].get("passed", false))
		and bool(received[0].get("completed", false)),
		"QuizPanel：合格後に quiz_finished が passed=true, completed=true で発火する")

	panel.queue_free()
	await tree.process_frame


static func _finish_all_questions_correctly(panel: QuizPanel) -> void:
	var guard: int = 0
	while not panel.is_summary and guard < 30:
		guard += 1
		var q: Dictionary = panel.current_question()
		var qtype: String = str(q.get("type", ""))
		if qtype == "predict_output":
			panel.answer_edit.text = str(q.get("answer", ""))
			panel.submit_text_answer()
		elif qtype == "choice" or qtype == "fill_blank" or qtype == "error_cause":
			var disp: int = panel.find_display_index_for_original(int(q.get("answer", -1)))
			panel.choose_option(disp)
		elif qtype == "reorder":
			_solve_reorder_by_buttons(panel)
			panel.submit_reorder_answer()
		panel.next_question()


static func _test_quiz_panel_abort_and_keyboard(tree: SceneTree, check_fn: Callable) -> void:
	print("[QuizPanel abort & keyboard]")
	var db := ContentDB.new()
	db.load_catalog()
	var lesson: Dictionary = {
		"id": "kb-test",
		"title": "キーボードテスト",
		"quiz": [
			db.find_lesson_quiz("python", "snake", "l01-print", "q1-output"),
			db.find_lesson_quiz("python", "snake", "l01-print", "q2-choice"),
		],
	}
	var rng := RandomNumberGenerator.new()
	rng.seed = 42
	var panel := QuizPanel.new()
	panel.setup(lesson, null, false, false, rng)
	var received: Array[Dictionary] = []
	panel.quiz_finished.connect(func(r: Dictionary) -> void: received.append(r))
	tree.root.add_child(panel)
	await tree.process_frame

	# 1問目: Ctrl+Enter キーで predict_output を判定、Enter キーで次の問題へ
	panel.answer_edit.text = "HP 3\nEND\n"
	var ctrl_enter := InputEventKey.new()
	ctrl_enter.pressed = true
	ctrl_enter.ctrl_pressed = true
	ctrl_enter.keycode = KEY_ENTER
	panel._shortcut_input(ctrl_enter)
	check_fn.call(panel.current_solved, "QuizPanel：Ctrl+Enter で出力予想を判定できる")

	var enter_ev := InputEventKey.new()
	enter_ev.pressed = true
	enter_ev.keycode = KEY_ENTER
	panel._shortcut_input(enter_ev)
	check_fn.call(panel.current_index == 1, "QuizPanel：正解後に Enter で次の問題へ進める")

	# 2問目: Alt+数字 / Shift+数字 では反応せず、素の数字キーで選択肢を選ぶ
	var choice_ans: int = int(panel.current_question().get("answer", -1))
	var choice_disp: int = panel.find_display_index_for_original(choice_ans)
	var alt_num_ev := InputEventKey.new()
	alt_num_ev.pressed = true
	alt_num_ev.alt_pressed = true
	alt_num_ev.keycode = QuizPanel.CHOICE_NUMBER_KEYS[choice_disp]
	panel._shortcut_input(alt_num_ev)
	var shift_num_ev := InputEventKey.new()
	shift_num_ev.pressed = true
	shift_num_ev.shift_pressed = true
	shift_num_ev.keycode = QuizPanel.CHOICE_NUMBER_KEYS[choice_disp]
	panel._shortcut_input(shift_num_ev)
	check_fn.call(not panel.current_solved and panel.current_mistakes == 0,
		"QuizPanel：Alt+数字・Shift+数字では誤って選択肢が選ばれない")

	var num_ev := InputEventKey.new()
	num_ev.pressed = true
	num_ev.keycode = QuizPanel.CHOICE_NUMBER_KEYS[choice_disp]
	panel._shortcut_input(num_ev)
	check_fn.call(panel.current_solved, "QuizPanel：数字キー（1〜9）で選択肢を選べる")

	# 途中終了（未完了で close）テスト
	var abort_panel := QuizPanel.new()
	abort_panel.setup(lesson, null, false, false, rng)
	var abort_results: Array[Dictionary] = []
	abort_panel.quiz_finished.connect(func(r: Dictionary) -> void: abort_results.append(r))
	tree.root.add_child(abort_panel)
	await tree.process_frame

	var esc_ev := InputEventKey.new()
	esc_ev.pressed = true
	esc_ev.keycode = KEY_ESCAPE
	abort_panel._shortcut_input(esc_ev)
	check_fn.call(abort_results.size() == 1
		and not bool(abort_results[0].get("completed", true))
		and not bool(abort_results[0].get("passed", true)),
		"QuizPanel：途中離脱（Esc）で completed=false, passed=false が quiz_finished に渡る")

	panel.queue_free()
	abort_panel.queue_free()
	await tree.process_frame


static func _test_quiz_panel_reorder_fixed_blocks_and_tabs(tree: SceneTree, check_fn: Callable) -> void:
	print("[QuizPanel reorder prefix/suffix & tabs]")
	var reorder_lesson: Dictionary = {
		"id": "reorder-fixed-test",
		"title": "並べ替え固定行テスト",
		"quiz": [
			{
				"id": "q-re-fixed",
				"type": "reorder",
				"question": "関数の中身を正しい順に並べよう",
				"prefix": "def calc(x):\n",
				"lines": [
					"\ty = x + 1",
					"\tz = y * 2",
					"\treturn z",
				],
				"suffix": "print(calc(3))\n",
				"initial_order": [2, 0, 1],
				"explanation": "上から計算して返します。",
			},
		],
	}
	var rng := RandomNumberGenerator.new()
	rng.seed = 55
	var panel := QuizPanel.new()
	panel.setup(reorder_lesson, null, false, false, rng)
	tree.root.add_child(panel)
	await tree.process_frame

	var labels: Array = panel.find_children("*", "Label", true, false)
	var texts: Array[String] = []
	for lbl_var: Variant in labels:
		var lbl: Label = lbl_var as Label
		if lbl != null:
			texts.append(lbl.text)
	var has_prefix_caption: bool = "前の行（固定）" in texts
	var has_prefix_body: bool = "def calc(x):" in texts
	var has_suffix_caption: bool = "後の行（固定）" in texts
	var has_suffix_body: bool = "print(calc(3))" in texts
	var has_tab_visible: bool = "[Tab]y = x + 1" in texts
	check_fn.call(has_prefix_caption and has_prefix_body and has_suffix_caption and has_suffix_body,
		"QuizPanel：文字列の prefix / suffix を持つ reorder 問題で固定行が表示される")
	check_fn.call(has_tab_visible and panel.meta_label.visible and "[Tab]" in panel.meta_label.text,
		"QuizPanel：タブ文字を含む reorder 問題で [Tab] 表示とタブ注記が出る")

	panel.queue_free()
	await tree.process_frame


static func _test_review_panel_empty_and_self_study(tree: SceneTree, check_fn: Callable) -> void:
	print("[ReviewPanel empty & self study]")
	_remove_dir(TEST_PROGRESS_DIR)
	var db := ContentDB.new()
	db.load_catalog()
	var fake_now: Array[int] = [1760000000]
	var clock_fn: Callable = func() -> int: return fake_now[0]
	var store := ProgressStore.new(TEST_PROGRESS_DIR + "/empty_case.json", clock_fn)
	store.load_data()

	# カード0件のとき
	var empty_panel := ReviewPanel.new()
	empty_panel.setup(store, db, "python", "snake")
	tree.root.add_child(empty_panel)
	await tree.process_frame
	check_fn.call(empty_panel.stage == ReviewPanel.STAGE_EMPTY
		and "期限の来た復習はありません" in empty_panel.empty_label.text
		and not empty_panel.self_study_button.visible,
		"ReviewPanel：カード0件時は空状態になり自主復習ボタンを隠す")
	empty_panel.queue_free()
	await tree.process_frame

	# カード登録直後（期限はまだ先）→ 次の予定表示＋自主復習ボタン有効
	store.record_quiz_session("python", "snake", "l01-print", {
		"passed": true,
		"completed": true,
		"items": [{"quiz_id": "q1-output", "outcome": "first_try", "mistakes": 0}],
	})
	var wait_panel := ReviewPanel.new()
	wait_panel.setup(store, db, "python", "snake")
	tree.root.add_child(wait_panel)
	await tree.process_frame
	check_fn.call(wait_panel.stage == ReviewPanel.STAGE_EMPTY
		and "次の予定：" in wait_panel.empty_label.text
		and wait_panel.self_study_button.visible
		and not wait_panel.self_study_button.disabled,
		"ReviewPanel：期限前のカードがあるときは次の予定と自主復習ボタンを表示する")
	check_fn.call(wait_panel.start_self_study()
		and wait_panel.stage == ReviewPanel.STAGE_ACTIVE
		and wait_panel.mode == "self_study"
		and wait_panel.active_quiz_panel != null,
		"ReviewPanel：自主復習を開始すると QuizPanel で出題が始まる")
	wait_panel.queue_free()
	await tree.process_frame


static func _test_review_panel_mixed_and_persistence(tree: SceneTree, check_fn: Callable) -> void:
	print("[ReviewPanel mixed & persistence]")
	_remove_dir(TEST_PROGRESS_DIR)
	var db := ContentDB.new()
	db.load_catalog()
	var fake_now: Array[int] = [1760000000]
	var clock_fn: Callable = func() -> int: return fake_now[0]
	var store := ProgressStore.new(TEST_PROGRESS_DIR + "/mixed_case.json", clock_fn)
	store.load_data()

	# レッスン理解度クイズ2問（predict_output と reorder）と、エラー類似問題1問（NameError/p1-width）を登録
	store.record_quiz_session("python", "snake", "l01-print", {
		"passed": false,
		"completed": true,
		"items": [
			{"quiz_id": "q1-output", "outcome": "first_try", "mistakes": 0},
			{"quiz_id": "q4-reorder", "outcome": "retried", "mistakes": 1},
		],
	})
	store.record_practice_result("python", "p1-width", {
		"error_name": "NameError",
		"cleared": true,
		"solved_first_try": false,
		"mistakes": 1,
		"step": 3,
	})

	# 偽時計を +2日進めて全3問を期限到来にする
	fake_now[0] += 172800
	check_fn.call(store.get_due_review_count("python", "snake", db) == 3,
		"ReviewPanel 準備：偽時計を +2日進めると期限到来が3件になる")

	var rng := RandomNumberGenerator.new()
	rng.seed = 314
	var panel := ReviewPanel.new()
	panel.setup(store, db, "python", "snake", 5, null, rng)
	var finished_results: Array[Dictionary] = []
	panel.review_finished.connect(func(r: Dictionary) -> void: finished_results.append(r))
	tree.root.add_child(panel)
	await tree.process_frame

	check_fn.call(panel.stage == ReviewPanel.STAGE_ACTIVE and panel.queue.size() == 3,
		"ReviewPanel：期限到来の3問（クイズ＋類似問題）でセッションが始まる")

	var saw_quiz: bool = false
	var saw_practice: bool = false
	var guard: int = 0
	while panel.stage == ReviewPanel.STAGE_ACTIVE and guard < 10:
		guard += 1
		var card: Dictionary = panel.current_card()
		var kind: String = str(card.get("kind", ""))
		if kind == "lesson_quiz":
			saw_quiz = true
			var qp: QuizPanel = panel.active_quiz_panel
			check_fn.call(qp != null and panel.active_practice_panel == null,
				"ReviewPanel：lesson_quiz カードでは QuizPanel が表示される")
			var q: Dictionary = qp.current_question()
			var qtype: String = str(q.get("type", ""))
			if qtype == "predict_output":
				# 1回間違えてから正解（retried）
				qp.answer_edit.text = "BAD"
				qp.submit_text_answer()
				qp.answer_edit.text = str(q.get("answer", ""))
				qp.submit_text_answer()
			elif qtype == "reorder":
				# 1回で正解（first_try）
				_solve_reorder_by_buttons(qp)
				qp.submit_reorder_answer()
			qp.next_question()
		elif kind == "error_practice":
			saw_practice = true
			var pp: PracticePanel = panel.active_practice_panel
			check_fn.call(pp != null and panel.active_quiz_panel == null,
				"ReviewPanel：error_practice カードでは PracticePanel が再利用される")
			var fix_l: int = pp.fix_line()
			var ans: int = int(pp.item.get("answer", -1))
			pp.choose_line(fix_l)
			pp.choose_fix(ans)
			check_fn.call(pp.solved_first_try, "ReviewPanel：PracticePanel を1回で正解できる")
			pp.close()
		await tree.process_frame

	check_fn.call(saw_quiz and saw_practice,
		"ReviewPanel：1セッション内で lesson_quiz と error_practice の両方が出題された")
	check_fn.call(panel.stage == ReviewPanel.STAGE_SUMMARY
		and panel.completed_count == 3
		and panel.first_try_count == 2
		and panel.retried_count == 1,
		"ReviewPanel：全3問完了でサマリーになり集計（completed=3, first_try=2, retried=1）が一致する")

	# ProgressStore への反映確認
	check_fn.call(store.get_due_review_count("python", "snake", db) == 0,
		"ReviewPanel：復習完了後は期限到来件数が 0 に減る")
	var p_key: String = ReviewScheduler.make_error_practice_key("python", "NameError", "p1-width")
	var p_card: Dictionary = store.data["review_items"][p_key]
	check_fn.call(int(p_card.get("box", -1)) == 1 and int(p_card.get("due_at", 0)) == fake_now[0] + 86400,
		"ReviewPanel：PracticePanel の1回正解が ProgressStore の box 昇格と次回期限に反映される")
	var q1_key: String = ReviewScheduler.make_lesson_quiz_key("python", "snake", "l01-print", "q1-output")
	var q1_card: Dictionary = store.data["review_items"][q1_key]
	check_fn.call(int(q1_card.get("box", -1)) == 0,
		"ReviewPanel：復習で間違えたカードは box=0 に降格する")

	panel.close()
	panel.close()  # 二重発火しないことも確認
	check_fn.call(finished_results.size() == 1
		and int(finished_results[0].get("completed_count", -1)) == 3
		and int(finished_results[0].get("first_try_count", -1)) == 2,
		"ReviewPanel：review_finished シグナルが契約形式（completed_count, first_try_count）で1回だけ発火する")

	panel.queue_free()
	await tree.process_frame


static func _test_review_panel_abort_partial(tree: SceneTree, check_fn: Callable) -> void:
	print("[ReviewPanel partial abort]")
	_remove_dir(TEST_PROGRESS_DIR)
	var db := ContentDB.new()
	db.load_catalog()
	var fake_now: Array[int] = [1770000000]
	var clock_fn: Callable = func() -> int: return fake_now[0]
	var store := ProgressStore.new(TEST_PROGRESS_DIR + "/abort_case.json", clock_fn)
	store.load_data()
	store.record_quiz_session("python", "snake", "l01-print", {
		"passed": true,
		"completed": true,
		"items": [
			{"quiz_id": "q1-output", "outcome": "first_try", "mistakes": 0},
			{"quiz_id": "q2-choice", "outcome": "first_try", "mistakes": 0},
		],
	})
	fake_now[0] += 100000

	var panel := ReviewPanel.new()
	panel.setup(store, db, "python", "snake", 5)
	var finished_results: Array[Dictionary] = []
	panel.review_finished.connect(func(r: Dictionary) -> void: finished_results.append(r))
	tree.root.add_child(panel)
	await tree.process_frame

	# 1問目だけ正解して次へ進み、2問目で途中終了する
	var qp1: QuizPanel = panel.active_quiz_panel
	var q1: Dictionary = qp1.current_question()
	if str(q1.get("type", "")) == "predict_output":
		qp1.answer_edit.text = str(q1.get("answer", ""))
		qp1.submit_text_answer()
	else:
		qp1.choose_option(qp1.find_display_index_for_original(int(q1.get("answer", -1))))
	qp1.next_question()
	await tree.process_frame

	# 2問目の途中で「あとでやる」
	panel.active_quiz_panel.close()
	check_fn.call(finished_results.size() == 1
		and int(finished_results[0].get("completed_count", -1)) == 1
		and int(finished_results[0].get("first_try_count", -1)) == 1
		and store.get_due_review_count("python", "snake", db) == 1,
		"ReviewPanel：途中でやめても完了した1問は保存され、残り1問は期限到来のまま残る")

	panel.queue_free()
	await tree.process_frame


static func _test_review_panel_abort_during_explanation(tree: SceneTree, check_fn: Callable) -> void:
	print("[ReviewPanel abort during explanation]")
	_remove_dir(TEST_PROGRESS_DIR)
	var db := ContentDB.new()
	db.load_catalog()
	var fake_now: Array[int] = [1772000000]
	var clock_fn: Callable = func() -> int: return fake_now[0]

	# 1) lesson_quiz の1問目正解直後（解説表示中）に Esc を押すと、1問目を記録して2問目へ進まず閉じる
	var store1 := ProgressStore.new(TEST_PROGRESS_DIR + "/explain_esc.json", clock_fn)
	store1.load_data()
	store1.record_quiz_session("python", "snake", "l01-print", {
		"passed": true,
		"completed": true,
		"items": [
			{"quiz_id": "q1-output", "outcome": "first_try", "mistakes": 0},
			{"quiz_id": "q2-choice", "outcome": "first_try", "mistakes": 0},
		],
	})
	fake_now[0] += 100000

	var p1 := ReviewPanel.new()
	p1.setup(store1, db, "python", "snake", 5)
	var res1: Array[Dictionary] = []
	p1.review_finished.connect(func(r: Dictionary) -> void: res1.append(r))
	tree.root.add_child(p1)
	await tree.process_frame

	var qp1: QuizPanel = p1.active_quiz_panel
	check_fn.call(qp1 != null and not qp1.abort_button.visible,
		"ReviewPanel：埋め込み QuizPanel では重複する「あとでやる」ボタンを隠す")
	var q1_item: Dictionary = qp1.current_question()
	if str(q1_item.get("type", "")) == "predict_output":
		qp1.answer_edit.text = str(q1_item.get("answer", ""))
		qp1.submit_text_answer()
	else:
		qp1.choose_option(qp1.find_display_index_for_original(int(q1_item.get("answer", -1))))
	check_fn.call(qp1.current_solved, "ReviewPanel 解説中Esc準備：1問目に正解して解説表示中")
	var esc_ev := InputEventKey.new()
	esc_ev.pressed = true
	esc_ev.keycode = KEY_ESCAPE
	qp1._shortcut_input(esc_ev)
	check_fn.call(res1.size() == 1
		and int(res1[0].get("completed_count", -1)) == 1
		and int(res1[0].get("first_try_count", -1)) == 1
		and store1.get_due_review_count("python", "snake", db) == 1,
		"ReviewPanel：lesson_quiz 解説表示中の Esc で2問目へ進まず閉じ、1問目の正解は保存される")
	p1.queue_free()
	await tree.process_frame

	# 2) lesson_quiz の解説表示中にヘッダー「復習をやめる」（close）を押しても1問目の正解が失われず二重記録もしない
	var store2 := ProgressStore.new(TEST_PROGRESS_DIR + "/explain_header_quiz.json", clock_fn)
	store2.load_data()
	store2.record_quiz_session("python", "snake", "l01-print", {
		"passed": true,
		"completed": true,
		"items": [
			{"quiz_id": "q1-output", "outcome": "first_try", "mistakes": 0},
			{"quiz_id": "q2-choice", "outcome": "first_try", "mistakes": 0},
		],
	})
	fake_now[0] += 100000
	var p2 := ReviewPanel.new()
	p2.setup(store2, db, "python", "snake", 5)
	var res2: Array[Dictionary] = []
	p2.review_finished.connect(func(r: Dictionary) -> void: res2.append(r))
	tree.root.add_child(p2)
	await tree.process_frame
	var qp2: QuizPanel = p2.active_quiz_panel
	var q2_item: Dictionary = qp2.current_question()
	if str(q2_item.get("type", "")) == "predict_output":
		qp2.answer_edit.text = str(q2_item.get("answer", ""))
		qp2.submit_text_answer()
	else:
		qp2.choose_option(qp2.find_display_index_for_original(int(q2_item.get("answer", -1))))
	p2.close()
	p2.close()
	check_fn.call(res2.size() == 1
		and int(res2[0].get("completed_count", -1)) == 1
		and int(res2[0].get("first_try_count", -1)) == 1
		and store2.get_due_review_count("python", "snake", db) == 1,
		"ReviewPanel：lesson_quiz 解説表示中のヘッダー終了でも1問目の正解が1回だけ保存される")
	p2.queue_free()
	await tree.process_frame

	# 3) error_practice（PracticePanel step==3）の解説表示中にヘッダー終了／Escしても正解が保存される
	var store3 := ProgressStore.new(TEST_PROGRESS_DIR + "/explain_header_practice.json", clock_fn)
	store3.load_data()
	store3.record_practice_result("python", "p1-width", {
		"error_name": "NameError",
		"cleared": true,
		"solved_first_try": false,
		"mistakes": 1,
		"step": 3,
	})
	fake_now[0] += 100000
	var p3 := ReviewPanel.new()
	p3.setup(store3, db, "python", "snake", 5)
	var res3: Array[Dictionary] = []
	p3.review_finished.connect(func(r: Dictionary) -> void: res3.append(r))
	tree.root.add_child(p3)
	await tree.process_frame
	var pp3: PracticePanel = p3.active_practice_panel
	check_fn.call(pp3 != null, "ReviewPanel：error_practice の解説中終了テスト準備")
	if pp3 != null:
		pp3.choose_line(pp3.fix_line())
		pp3.choose_fix(int(pp3.item.get("answer", -1)))
		check_fn.call(pp3.step == 3 and pp3.solved_first_try, "PracticePanel が step==3 の解説表示中になっている")
		p3._shortcut_input(esc_ev)
		var p3_key: String = ReviewScheduler.make_error_practice_key("python", "NameError", "p1-width")
		var p3_card: Dictionary = store3.data["review_items"][p3_key]
		check_fn.call(res3.size() == 1
			and int(res3[0].get("completed_count", -1)) == 1
			and int(res3[0].get("first_try_count", -1)) == 1
			and store3.get_due_review_count("python", "snake", db) == 0
			and int(p3_card.get("box", -1)) == 1,
			"ReviewPanel：PracticePanel の解説表示中（step==3）の Esc 終了でも正解が1回だけ保存される")
	p3.queue_free()
	await tree.process_frame


static func _test_practice_double_close_guards(tree: SceneTree, check_fn: Callable) -> void:
	print("[PracticePanel double close guards]")
	_remove_dir(TEST_PROGRESS_DIR)
	_remove_dir(TEST_PROJECTS_DIR)
	var db := ContentDB.new()
	db.load_catalog()
	var fake_now: Array[int] = [1775000000]
	var clock_fn: Callable = func() -> int: return fake_now[0]

	# 1) EditorScreen + Main で PracticePanel.close() を2回連続で呼んでも二重記録されない
	var prog_path: String = TEST_PROGRESS_DIR + "/double_close_editor.json"
	var main: Node = await _instantiate_test_main(tree, prog_path, clock_fn)
	main.show_lesson("l01-print")
	await tree.process_frame
	var screen: EditorScreen = main._screen_root.get_child(0) as EditorScreen
	var pf_count: Array[int] = [0]
	screen.practice_finished.connect(func(_r: Dictionary) -> void: pf_count[0] += 1)
	screen.show_error({
		"kind": "runtime",
		"name": "NameError",
		"message": "name 'heigth' is not defined",
		"file": "main.py",
		"line": 2,
		"column": null,
		"traceback": [],
	})
	screen.show_no_error()
	screen.open_practice()
	await tree.process_frame
	var pp: PracticePanel = screen.practice_panel
	check_fn.call(pp != null, "二重クローズテスト準備：EditorScreen で PracticePanel を開ける")
	if pp != null:
		pp.choose_line(pp.fix_line())
		pp.choose_fix(int(pp.item.get("answer", -1)))
		pp.close()
		pp.close()
		await tree.process_frame
		var err_stats: Dictionary = main.progress_store.data.get("error_stats", {})
		var py_stats: Dictionary = err_stats.get("python", {})
		var name_stat: Dictionary = py_stats.get("NameError", {})
		check_fn.call(pf_count[0] == 1
			and int(name_stat.get("practice_cleared_count", -1)) == 1
			and int(name_stat.get("practice_first_try_count", -1)) == 1,
			"EditorScreen：PracticePanel.close() を2回呼んでも practice_finished・進捗記録は1回だけ")
	main.queue_free()
	await tree.process_frame

	# 2) ReviewPanel で error_practice の close() を2回呼んでも次のカードへ誤記録されない
	var store := ProgressStore.new(TEST_PROGRESS_DIR + "/double_close_review.json", clock_fn)
	store.load_data()
	store.record_practice_result("python", "p1-width", {
		"error_name": "NameError",
		"cleared": true,
		"solved_first_try": false,
		"mistakes": 1,
		"step": 3,
	})
	store.record_quiz_session("python", "snake", "l01-print", {
		"passed": true,
		"completed": true,
		"items": [{"quiz_id": "q1-output", "outcome": "first_try", "mistakes": 0}],
	})
	fake_now[0] += 200000
	var rpanel := ReviewPanel.new()
	rpanel.setup(store, db, "python", "snake", 5)
	tree.root.add_child(rpanel)
	await tree.process_frame
	# box=0 の error_practice が1問目、box=1 の lesson_quiz が2問目になる
	var rpp: PracticePanel = rpanel.active_practice_panel
	check_fn.call(rpp != null and rpanel.queue.size() == 2,
		"二重クローズテスト準備：ReviewPanel の1問目に error_practice が表示される")
	if rpp != null:
		rpp.choose_line(rpp.fix_line())
		rpp.choose_fix(int(rpp.item.get("answer", -1)))
		rpp.close()
		rpp.close()
		await tree.process_frame
		check_fn.call(rpanel.stage == ReviewPanel.STAGE_ACTIVE
			and rpanel.current_index == 1
			and rpanel.completed_count == 1
			and rpanel.active_quiz_panel != null
			and store.get_due_review_count("python", "snake", db) == 1,
			"ReviewPanel：PracticePanel.close() を2回呼んでも次のカードへ誤記録されない")
	rpanel.queue_free()
	await tree.process_frame


static func _test_review_time_format(check_fn: Callable) -> void:
	print("[ReviewPanel.format_time_until]")
	check_fn.call(ReviewPanel.format_time_until(0) == "まもなく", "0秒以下は「まもなく」")
	check_fn.call(ReviewPanel.format_time_until(600) == "約 10 分後", "600秒は「約 10 分後」")
	check_fn.call(ReviewPanel.format_time_until(14400) == "約 4 時間後", "14400秒は「約 4 時間後」")
	check_fn.call(ReviewPanel.format_time_until(86400) == "約 1 日後", "86400秒は「約 1 日後」")


static func _instantiate_test_main(tree: SceneTree, prog_path: String, clock_fn: Callable) -> Node:
	var scene: PackedScene = load("res://scenes/main.tscn")
	var main: Node = scene.instantiate()
	main.project_root = TEST_PROJECTS_DIR
	main.progress_path = prog_path
	main.progress_clock = clock_fn
	tree.root.add_child(main)
	await tree.process_frame
	var langs: Array = main.content.get_languages()
	var python: Dictionary = langs[0]
	var genres: Array = main.content.get_genres_for("python")
	var snake: Dictionary = genres[0]
	main.show_genre_select(python)
	main.show_course(snake)
	return main


static func _make_passing_grade_result() -> Dictionary:
	return {
		"mode": "grade",
		"passed": true,
		"passed_count": 1,
		"total": 1,
		"cases": [{"name": "基本出力", "passed": true}],
	}


static func _solve_active_review_card(panel: ReviewPanel) -> void:
	var card: Dictionary = panel.current_card()
	var kind: String = str(card.get("kind", ""))
	if kind == "lesson_quiz" and panel.active_quiz_panel != null:
		var qp: QuizPanel = panel.active_quiz_panel
		var q: Dictionary = qp.current_question()
		var qtype: String = str(q.get("type", ""))
		if qtype == "predict_output":
			qp.answer_edit.text = str(q.get("answer", ""))
			qp.submit_text_answer()
		elif qtype == "choice" or qtype == "fill_blank" or qtype == "error_cause":
			var disp: int = qp.find_display_index_for_original(int(q.get("answer", -1)))
			qp.choose_option(disp)
		elif qtype == "reorder":
			_solve_reorder_by_buttons(qp)
			qp.submit_reorder_answer()
		qp.next_question()
	elif kind == "error_practice" and panel.active_practice_panel != null:
		var pp: PracticePanel = panel.active_practice_panel
		pp.choose_line(pp.fix_line())
		pp.choose_fix(int(pp.item.get("answer", -1)))
		pp.close()


static func _count_course_lessons(course: Dictionary) -> int:
	var total: int = 0
	var units_var: Variant = course.get("units", [])
	if units_var is Array:
		var units: Array = units_var
		for unit_var: Variant in units:
			if unit_var is Dictionary:
				var unit: Dictionary = unit_var
				var lessons_var: Variant = unit.get("lessons", [])
				if lessons_var is Array:
					var lessons: Array = lessons_var
					total += lessons.size()
	return total


static func _test_main_lesson_clear_and_restart(tree: SceneTree, check_fn: Callable) -> void:
	print("[Main integration: clear & restart]")
	_remove_dir(TEST_PROGRESS_DIR)
	_remove_dir(TEST_PROJECTS_DIR)
	var prog_path: String = TEST_PROGRESS_DIR + "/integration_clear.json"
	var fake_now: Array[int] = [1780000000]
	var clock_fn: Callable = func() -> int: return fake_now[0]
	var rng := RandomNumberGenerator.new()
	rng.seed = 101

	var main: Node = await _instantiate_test_main(tree, prog_path, clock_fn)
	var total_lessons: int = _count_course_lessons(main.content.get_course("python", "snake"))

	# コース画面の初期表示：ボタン文字は不変・ロックなし・進捗サマリーとバッジ表示
	var buttons: Array = main._screen_root.find_children("*", "Button", true, false)
	var btn_texts: Array[String] = []
	var all_lessons_enabled: bool = true
	for btn_var: Variant in buttons:
		var btn: Button = btn_var as Button
		if btn == null:
			continue
		btn_texts.append(btn.text)
		if (btn.text.begins_with("1. ") or btn.text.begins_with("2. ")
				or btn.text.begins_with("5. ") or btn.text.begins_with("6. ")
				or btn.text.begins_with("9. ")):
			if btn.disabled:
				all_lessons_enabled = false
	check_fn.call("1. 画面に文字を出す" in btn_texts and "6. リストで体のマスを管理する" in btn_texts and all_lessons_enabled,
		"結合：レッスンのボタン文字を変えず、全レッスンをロックなしで開ける")
	check_fn.call(total_lessons >= 9 and main.course_summary_label != null
		and ("クリア：0 / %d レッスン" % total_lessons) in main.course_summary_label.text,
		"結合：コース画面に初期の進捗まとめ（0 / %d）が出る" % total_lessons)
	var badge_l01: Label = main.course_lesson_badges.get("l01-print") as Label
	check_fn.call(badge_l01 != null and badge_l01.text == "[次のおすすめ]",
		"結合：最初の未クリアレッスン横に [次のおすすめ] バッジが出る")

	# 1) 採点合格のみ（l01-print）→ クリアにならない
	main.show_lesson("l01-print")
	await tree.process_frame
	var screen1: EditorScreen = main._screen_root.get_child(0) as EditorScreen
	check_fn.call(screen1 != null and screen1.quiz_button != null and not screen1.quiz_button.disabled,
		"結合：レッスン画面に「理解度クイズ」ボタンが出る")
	check_fn.call(screen1.task_status_label.text == "課題：未" and screen1.quiz_status_label.text == "理解度：未",
		"結合：未着手レッスンの課題・理解度状態が「未」になっている")
	screen1.show_grade_result(_make_passing_grade_result())
	var st_l01_task: Dictionary = main.progress_store.get_lesson_status("python", "snake", "l01-print")
	check_fn.call(bool(st_l01_task.get("task_passed", false))
		and not bool(st_l01_task.get("quiz_passed", true))
		and not bool(st_l01_task.get("cleared", true)),
		"結合：採点合格だけではレッスンクリアにならない")
	check_fn.call(screen1.task_status_label.text == "課題：合格"
		and screen1.quiz_status_label.text == "理解度：未"
		and "理解度クイズ" in screen1.test_view.get_parsed_text(),
		"結合：採点合格後に課題状態が更新され、次は理解度クイズと案内される")
	screen1.back_requested.emit()
	await tree.process_frame
	badge_l01 = main.course_lesson_badges.get("l01-print") as Label
	check_fn.call(badge_l01 != null and badge_l01.text == "[課題◎ / クイズ未]"
		and ("クリア：0 / %d レッスン" % total_lessons) in main.course_summary_label.text,
		"結合：コース画面で採点のみ合格が [課題◎ / クイズ未] になりクリア数は増えない")

	# 2) クイズ合格のみ（l02-variables を順番に関係なく開く）→ クリアにならない
	main.show_lesson("l02-variables")
	await tree.process_frame
	var screen2: EditorScreen = main._screen_root.get_child(0) as EditorScreen
	screen2.open_quiz(rng)
	await tree.process_frame
	_finish_all_questions_correctly(screen2.quiz_panel)
	screen2.quiz_panel.close()
	await tree.process_frame
	var st_l02_quiz: Dictionary = main.progress_store.get_lesson_status("python", "snake", "l02-variables")
	check_fn.call(not bool(st_l02_quiz.get("task_passed", true))
		and bool(st_l02_quiz.get("quiz_passed", false))
		and not bool(st_l02_quiz.get("cleared", true)),
		"結合：理解度クイズ合格だけではレッスンクリアにならない")
	check_fn.call(screen2.task_status_label.text == "課題：未" and screen2.quiz_status_label.text == "理解度：合格",
		"結合：クイズ合格後に理解度状態が「合格」になる")
	screen2.back_requested.emit()
	await tree.process_frame
	var badge_l02: Label = main.course_lesson_badges.get("l02-variables") as Label
	check_fn.call(badge_l02 != null and badge_l02.text == "[課題未 / クイズ◎]"
		and ("クリア：0 / %d レッスン" % total_lessons) in main.course_summary_label.text,
		"結合：コース画面でクイズのみ合格が [課題未 / クイズ◎] になりクリア数は増えない")

	# 3) 採点合格済みの l01-print で理解度クイズにも合格 → レッスンクリア！
	main.show_lesson("l01-print")
	await tree.process_frame
	var screen3: EditorScreen = main._screen_root.get_child(0) as EditorScreen
	screen3.open_quiz(rng)
	await tree.process_frame
	_finish_all_questions_correctly(screen3.quiz_panel)
	check_fn.call("レッスンクリア！" in screen3.quiz_panel.summary_label.text,
		"結合：課題合格済みのレッスンでクイズに合格するとサマリーに「レッスンクリア！」が出る")
	screen3.quiz_panel.close()
	await tree.process_frame
	var st_l01_clear: Dictionary = main.progress_store.get_lesson_status("python", "snake", "l01-print")
	check_fn.call(bool(st_l01_clear.get("cleared", false))
		and "レッスンクリア！" in screen3.clear_status_label.text,
		"結合：採点合格＋クイズ合格でレッスンクリアになり画面に表示される")
	screen3.back_requested.emit()
	await tree.process_frame
	badge_l01 = main.course_lesson_badges.get("l01-print") as Label
	check_fn.call(badge_l01 != null and badge_l01.text == "[クリア]"
		and ("クリア：1 / %d レッスン" % total_lessons) in main.course_summary_label.text,
		"結合：コース画面に [クリア] と「クリア：1 / %d レッスン」が表示される" % total_lessons)

	# 4) 再起動シミュレーション（新しい Main インスタンスで同じ進捗ファイルを読み込む）
	main.queue_free()
	await tree.process_frame
	var restarted: Node = await _instantiate_test_main(tree, prog_path, clock_fn)
	var r_badge_l01: Label = restarted.course_lesson_badges.get("l01-print") as Label
	var r_badge_l02: Label = restarted.course_lesson_badges.get("l02-variables") as Label
	check_fn.call(r_badge_l01 != null and r_badge_l01.text == "[クリア]"
		and r_badge_l02 != null and r_badge_l02.text == "[課題未 / クイズ◎]"
		and ("クリア：1 / %d レッスン" % total_lessons) in restarted.course_summary_label.text,
		"結合：再起動後もクリア状態・片方合格状態・進捗まとめが保持される")
	restarted.show_lesson("l01-print")
	await tree.process_frame
	var reopened_screen: EditorScreen = restarted._screen_root.get_child(0) as EditorScreen
	check_fn.call(reopened_screen.task_status_label.text == "課題：合格"
		and reopened_screen.quiz_status_label.text == "理解度：合格"
		and "レッスンクリア！" in reopened_screen.clear_status_label.text,
		"結合：再起動後にレッスンを開き直してもクリア表示が残る")

	restarted.queue_free()
	await tree.process_frame


static func _test_main_quiz_retry_persistence_and_status(tree: SceneTree, check_fn: Callable) -> void:
	print("[Main integration: quiz retry persistence & status]")
	_remove_dir(TEST_PROGRESS_DIR)
	_remove_dir(TEST_PROJECTS_DIR)
	var prog_path: String = TEST_PROGRESS_DIR + "/integration_quiz_retry.json"
	var fake_now: Array[int] = [1780500000]
	var clock_fn: Callable = func() -> int: return fake_now[0]
	var rng := RandomNumberGenerator.new()
	rng.seed = 404

	var main: Node = await _instantiate_test_main(tree, prog_path, clock_fn)
	main.show_lesson("l01-print")
	await tree.process_frame
	var screen: EditorScreen = main._screen_root.get_child(0) as EditorScreen
	screen.show_grade_result(_make_passing_grade_result())

	# 1回目不合格（1問誤答）→ サマリー到達時点で即時保存 → retry() → 2回目全問正解 → close()
	screen.open_quiz(rng)
	await tree.process_frame
	var first_q: Dictionary = screen.quiz_panel.current_question()
	var wrong_quiz_id: String = str(first_q.get("id", ""))
	if str(first_q.get("type", "")) == "predict_output":
		screen.quiz_panel.answer_edit.text = "WRONG"
		screen.quiz_panel.submit_text_answer()
	else:
		var ans_disp: int = screen.quiz_panel.find_display_index_for_original(int(first_q.get("answer", -1)))
		screen.quiz_panel.choose_option((ans_disp + 1) % screen.quiz_panel.choice_buttons.size())
	_finish_all_questions_correctly(screen.quiz_panel)

	var st_after_first: Dictionary = main.progress_store.get_lesson_status("python", "snake", "l01-print")
	var wrong_card_key: String = ReviewScheduler.make_lesson_quiz_key("python", "snake", "l01-print", wrong_quiz_id)
	var review_items_1: Dictionary = main.progress_store.data.get("review_items", {})
	var wrong_card_1: Dictionary = review_items_1.get(wrong_card_key, {})
	check_fn.call(int(st_after_first.get("quiz_attempts", -1)) == 1
		and not bool(st_after_first.get("quiz_passed", true))
		and int(wrong_card_1.get("box", -1)) == 0,
		"結合：1回目不合格サマリー到達時点で即座に試行1回・誤答カード box=0 が保存される")

	# 2回目：retry() から全問1回正解 → サマリー到達時点で保存され、close() で二重記録されない
	screen.quiz_panel.retry()
	_finish_all_questions_correctly(screen.quiz_panel)
	var reloaded_at_summary := ProgressStore.new(prog_path, clock_fn)
	reloaded_at_summary.load_data()
	var st_at_summary: Dictionary = reloaded_at_summary.get_lesson_status("python", "snake", "l01-print")
	check_fn.call(bool(st_at_summary.get("quiz_passed", false))
		and bool(st_at_summary.get("cleared", false))
		and int(st_at_summary.get("quiz_attempts", -1)) == 2,
		"結合：サマリー画面のまま閉じなくてもディスクに2回目の合格とクリアが保存されている")

	screen.quiz_panel.close()
	await tree.process_frame
	var st_after_close: Dictionary = main.progress_store.get_lesson_status("python", "snake", "l01-print")
	var review_items_2: Dictionary = main.progress_store.data.get("review_items", {})
	var wrong_card_2: Dictionary = review_items_2.get(wrong_card_key, {})
	check_fn.call(int(st_after_close.get("quiz_attempts", -1)) == 2
		and bool(st_after_close.get("cleared", false))
		and int(wrong_card_2.get("box", -1)) == 0,
		"結合：retry() 後の close() で二重記録されず、1回目誤答カードも box=0 のまま維持される")

	# クリア済みレッスンで再挑戦：1回目合格 → retry() → 2回目途中離脱（Esc）でも合格が失われない
	screen.open_quiz(rng)
	await tree.process_frame
	_finish_all_questions_correctly(screen.quiz_panel)
	screen.quiz_panel.retry()
	var esc_ev := InputEventKey.new()
	esc_ev.pressed = true
	esc_ev.keycode = KEY_ESCAPE
	screen.quiz_panel._shortcut_input(esc_ev)
	await tree.process_frame
	var st_after_retry_abort: Dictionary = main.progress_store.get_lesson_status("python", "snake", "l01-print")
	check_fn.call(bool(st_after_retry_abort.get("quiz_passed", false))
		and bool(st_after_retry_abort.get("cleared", false))
		and int(st_after_retry_abort.get("quiz_attempts", -1)) == 3,
		"結合：合格サマリーから retry() して途中離脱しても直前の合格記録が失われない")

	# クリア済みレッスンで再挑戦して不合格で閉じたとき、ステータスが「レッスンクリア！」にならない（指摘 9）
	screen.open_quiz(rng)
	await tree.process_frame
	var retry_q: Dictionary = screen.quiz_panel.current_question()
	var retry_qtype: String = str(retry_q.get("type", ""))
	if retry_qtype == "predict_output":
		screen.quiz_panel.answer_edit.text = "WRONG_AGAIN"
		screen.quiz_panel.submit_text_answer()
	elif retry_qtype == "choice" or retry_qtype == "fill_blank" or retry_qtype == "error_cause":
		var rd: int = screen.quiz_panel.find_display_index_for_original(int(retry_q.get("answer", -1)))
		screen.quiz_panel.choose_option((rd + 1) % screen.quiz_panel.choice_buttons.size())
	elif retry_qtype == "reorder":
		screen.quiz_panel.submit_reorder_answer()
	_finish_all_questions_correctly(screen.quiz_panel)
	screen.quiz_panel.close()
	await tree.process_frame
	check_fn.call(not ("レッスンクリア！" in screen.status_label.text)
		and "理解度クイズが終わりました" in screen.status_label.text,
		"結合：クリア済みレッスンでクイズ再挑戦に失敗したときステータスが「レッスンクリア！」にならない")

	main.queue_free()
	await tree.process_frame


static func _test_main_review_entry_and_error_recording(tree: SceneTree, check_fn: Callable) -> void:
	print("[Main integration: review entry & error/practice]")
	_remove_dir(TEST_PROGRESS_DIR)
	_remove_dir(TEST_PROJECTS_DIR)
	var prog_path: String = TEST_PROGRESS_DIR + "/integration_review.json"
	var fake_now: Array[int] = [1781000000]
	var clock_fn: Callable = func() -> int: return fake_now[0]
	var rng := RandomNumberGenerator.new()
	rng.seed = 202

	var main: Node = await _instantiate_test_main(tree, prog_path, clock_fn)
	check_fn.call(main.review_button != null and main.review_button.text == "復習する（0 問）",
		"結合：初期状態のコース画面に「復習する（0 問）」が出る")

	# レッスン内でクイズ合格＋エラー発生→解決→類似問題クリアを記録する
	main.show_lesson("l01-print")
	await tree.process_frame
	var screen: EditorScreen = main._screen_root.get_child(0) as EditorScreen
	screen.open_quiz(rng)
	await tree.process_frame
	_finish_all_questions_correctly(screen.quiz_panel)
	screen.quiz_panel.close()
	await tree.process_frame

	screen.show_error({
		"kind": "runtime",
		"name": "NameError",
		"message": "name 'heigth' is not defined",
		"file": "main.py",
		"line": 2,
		"column": null,
		"traceback": [],
	})
	screen.show_no_error()
	screen.open_practice()
	await tree.process_frame
	check_fn.call(screen.practice_panel != null, "結合：エラー解決後に類似問題パネルを開ける")
	if screen.practice_panel != null:
		var pp: PracticePanel = screen.practice_panel
		pp.choose_line(pp.fix_line())
		pp.choose_fix(int(pp.item.get("answer", -1)))
		pp.close()
		await tree.process_frame
		check_fn.call(str(screen.last_practice_result.get("practice_id", "")) != "",
			"結合：類似問題の結果に practice_id が付与されて記録される")

	# 偽時計を +2日進めてコース画面へ戻ると、復習待ち件数が表示される
	fake_now[0] += 172800
	screen.back_requested.emit()
	await tree.process_frame
	var due_before: int = main.progress_store.get_due_review_count("python", "snake", main.content)
	check_fn.call(due_before >= 2 and main.review_button.text == "復習する（%d 問）" % due_before,
		"結合：偽時計を進めるとコース画面の「復習する（%d 問）」に復習待ちが出る" % due_before)

	# コース画面の復習入口から ReviewPanel を開き、全問解いて閉じる
	main.open_review(rng)
	await tree.process_frame
	check_fn.call(main.review_panel != null and main.review_panel.stage == ReviewPanel.STAGE_ACTIVE,
		"結合：コース画面の入口から ReviewPanel を開いて復習を始められる")
	var guard: int = 0
	while main.review_panel != null and main.review_panel.stage == ReviewPanel.STAGE_ACTIVE and guard < 10:
		guard += 1
		_solve_active_review_card(main.review_panel)
		await tree.process_frame
	check_fn.call(main.review_panel != null and main.review_panel.stage == ReviewPanel.STAGE_SUMMARY,
		"結合：復習セッションを最後まで完了できる")
	if main.review_panel != null:
		main.review_panel.close()
		await tree.process_frame
	var due_after: int = main.progress_store.get_due_review_count("python", "snake", main.content)
	check_fn.call(main.review_panel == null
		and due_after < due_before
		and main.review_button.text == "復習する（%d 問）" % due_after,
		"結合：復習完了後にコース画面の復習待ち件数が減る（%d -> %d）" % [due_before, due_after])

	main.queue_free()
	await tree.process_frame


static func _test_main_game_mode_error_and_practice_recording(tree: SceneTree, check_fn: Callable) -> void:
	print("[Main integration: game mode error & practice recording]")
	_remove_dir(TEST_PROGRESS_DIR)
	_remove_dir(TEST_PROJECTS_DIR)
	var prog_path: String = TEST_PROGRESS_DIR + "/integration_game_mode.json"
	var fake_now: Array[int] = [1781500000]
	var clock_fn: Callable = func() -> int: return fake_now[0]

	var main: Node = await _instantiate_test_main(tree, prog_path, clock_fn)
	var snake: Dictionary = main.content.get_genres_for("python")[0]
	main.show_game(snake)
	await tree.process_frame
	var screen: EditorScreen = main._screen_root.get_child(0) as EditorScreen
	check_fn.call(screen != null and screen.game_mode and not screen.has_lesson(),
		"結合ゲームモード：show_game でゲームモードの EditorScreen を開ける")

	# ゲームモードでエラー発生 → 解決 → 類似問題クリアが ProgressStore に保存される
	screen.show_error({
		"kind": "runtime",
		"name": "NameError",
		"message": "name 'bad_var' is not defined",
		"file": "main.py",
		"line": 2,
		"column": null,
		"traceback": [],
	})
	screen.show_no_error()
	screen.open_practice()
	await tree.process_frame
	check_fn.call(screen.practice_panel != null, "結合ゲームモード：エラー解決後に類似問題を開ける")
	var recorded_pid: String = ""
	if screen.practice_panel != null:
		var pp: PracticePanel = screen.practice_panel
		recorded_pid = str(pp.item.get("id", ""))
		pp.choose_line(pp.fix_line())
		pp.choose_fix(int(pp.item.get("answer", -1)))
		pp.close()
		await tree.process_frame

	var err_stats: Dictionary = main.progress_store.data.get("error_stats", {})
	var py_stats: Dictionary = err_stats.get("python", {})
	var name_stat: Dictionary = py_stats.get("NameError", {})
	var p_key: String = ReviewScheduler.make_error_practice_key("python", "NameError", recorded_pid)
	var review_items: Dictionary = main.progress_store.data.get("review_items", {})
	check_fn.call(int(name_stat.get("seen_count", 0)) == 1
		and int(name_stat.get("resolved_count", 0)) == 1
		and int(name_stat.get("practice_cleared_count", 0)) == 1
		and int(name_stat.get("practice_first_try_count", 0)) == 1
		and recorded_pid != ""
		and review_items.has(p_key),
		"結合ゲームモード：エラー発生・解決・類似問題クリアが ProgressStore と復習カードへ保存される")

	fake_now[0] += 172800
	screen.back_requested.emit()
	await tree.process_frame
	check_fn.call(main.progress_store.get_due_review_count("python", "snake", main.content) == 1
		and main.review_button.text == "復習する（1 問）",
		"結合ゲームモード：偽時計を進めるとコース画面の復習待ち件数に反映される")

	main.queue_free()
	await tree.process_frame


static func _test_main_reset_with_confirmation(tree: SceneTree, check_fn: Callable) -> void:
	print("[Main integration: reset with confirmation]")
	_remove_dir(TEST_PROGRESS_DIR)
	_remove_dir(TEST_PROJECTS_DIR)
	var prog_path: String = TEST_PROGRESS_DIR + "/integration_reset.json"
	var fake_now: Array[int] = [1782000000]
	var clock_fn: Callable = func() -> int: return fake_now[0]
	var rng := RandomNumberGenerator.new()
	rng.seed = 303

	var main: Node = await _instantiate_test_main(tree, prog_path, clock_fn)
	var total_lessons: int = _count_course_lessons(main.content.get_course("python", "snake"))
	main.show_lesson("l01-print")
	await tree.process_frame
	var screen: EditorScreen = main._screen_root.get_child(0) as EditorScreen
	screen.editor.text = "print('keep my code')\n"
	screen.save_code()
	screen.show_grade_result(_make_passing_grade_result())
	screen.open_quiz(rng)
	await tree.process_frame
	_finish_all_questions_correctly(screen.quiz_panel)
	screen.quiz_panel.close()
	await tree.process_frame
	screen.back_requested.emit()
	await tree.process_frame

	check_fn.call(total_lessons >= 9 and ("クリア：1 / %d レッスン" % total_lessons) in main.course_summary_label.text,
		"結合リセット準備：リセット前はクリア 1 / %d" % total_lessons)

	# 確認ダイアログを開いてキャンセル → 進捗は消えない
	main.request_reset_course()
	await tree.process_frame
	check_fn.call(main.reset_dialog != null and main.reset_confirm_button != null and main.reset_cancel_button != null,
		"結合：進捗リセットで確認ダイアログが開く")
	main.cancel_reset_course()
	await tree.process_frame
	check_fn.call(main.reset_dialog == null
		and bool(main.progress_store.get_lesson_status("python", "snake", "l01-print").get("cleared", false)),
		"結合：確認ダイアログでキャンセルすると進捗は消えない")

	# 確認ダイアログで確定 → 進捗だけリセットされ、書いたコードは残る
	main.request_reset_course()
	await tree.process_frame
	main.confirm_reset_course()
	await tree.process_frame
	var st_after: Dictionary = main.progress_store.get_lesson_status("python", "snake", "l01-print")
	var badge_after: Label = main.course_lesson_badges.get("l01-print") as Label
	check_fn.call(main.reset_dialog == null
		and not bool(st_after.get("cleared", true))
		and not bool(st_after.get("task_passed", true))
		and not bool(st_after.get("quiz_passed", true))
		and ("クリア：0 / %d レッスン" % total_lessons) in main.course_summary_label.text
		and badge_after != null and badge_after.text != "[クリア]",
		"結合：確認つきリセットでコース進捗とコース画面表示が初期化される")

	var code_store := ProjectStore.new(TEST_PROJECTS_DIR, "python", "snake", "main.py")
	code_store.slot = "l01-print"
	check_fn.call(code_store.load_code() == "print('keep my code')\n",
		"結合：進捗リセット後もプレイヤーが書いたコードは残る")

	main.queue_free()
	await tree.process_frame


static func _test_main_overlay_mutual_exclusion_and_esc(tree: SceneTree, check_fn: Callable) -> void:
	print("[Main integration: overlay mutual exclusion & Esc]")
	_remove_dir(TEST_PROGRESS_DIR)
	_remove_dir(TEST_PROJECTS_DIR)
	var prog_path: String = TEST_PROGRESS_DIR + "/integration_overlay.json"
	var fake_now: Array[int] = [1782500000]
	var clock_fn: Callable = func() -> int: return fake_now[0]

	var main: Node = await _instantiate_test_main(tree, prog_path, clock_fn)
	main.progress_store.record_task_pass("python", "snake", "l01-print")
	main.show_course(main.selected_genre)
	await tree.process_frame

	# 1) review_panel 表示中は request_reset_course() が抑止され、裏ボタンもロックされる
	main.open_review()
	await tree.process_frame
	main.request_reset_course()
	check_fn.call(main.review_panel != null
		and main.reset_dialog == null
		and main.review_button.disabled
		and main.review_button.focus_mode == Control.FOCUS_NONE,
		"結合：復習パネル表示中はリセット確認ダイアログが開かず、裏画面ボタンが抑止される")
	main.review_panel.close()
	await tree.process_frame
	check_fn.call(main.review_panel == null and not main.review_button.disabled,
		"結合：復習パネルを閉じると裏画面ボタンが操作可能に戻る")

	# 2) reset_dialog 表示中は open_review() が抑止され、Esc でキャンセルすると進捗維持＆裏画面復帰
	main.request_reset_course()
	await tree.process_frame
	main.open_review()
	check_fn.call(main.reset_dialog != null
		and main.review_panel == null
		and main.reset_course_button.disabled
		and main.reset_course_button.focus_mode == Control.FOCUS_NONE,
		"結合：リセット確認ダイアログ表示中は復習パネルが開かず、裏画面ボタンが抑止される")
	var esc_ev := InputEventKey.new()
	esc_ev.pressed = true
	esc_ev.keycode = KEY_ESCAPE
	main._shortcut_input(esc_ev)
	await tree.process_frame
	check_fn.call(main.reset_dialog == null
		and not main.reset_course_button.disabled
		and main.reset_course_button.focus_mode != Control.FOCUS_NONE
		and bool(main.progress_store.get_lesson_status("python", "snake", "l01-print").get("task_passed", false)),
		"結合：reset_dialog で Esc を押すとキャンセルされ、進捗が残り裏画面操作が復帰する")

	# 3) EditorScreen で quiz_panel 表示中も裏画面ボタンとフォーカスが抑止され、閉じると復帰する
	main.show_lesson("l01-print")
	await tree.process_frame
	var screen: EditorScreen = main._screen_root.get_child(0) as EditorScreen
	screen.open_quiz()
	await tree.process_frame
	check_fn.call(screen.quiz_panel != null
		and screen.run_button.disabled
		and screen.editor.focus_mode == Control.FOCUS_NONE,
		"結合：EditorScreen の quiz_panel 表示中は裏画面ボタンとエディタのフォーカスが抑止される")
	screen.quiz_panel.close(true)
	await tree.process_frame
	check_fn.call(screen.quiz_panel == null
		and not screen.run_button.disabled
		and screen.editor.focus_mode != Control.FOCUS_NONE,
		"結合：quiz_panel を閉じると EditorScreen の裏画面操作が復帰する")

	main.queue_free()
	await tree.process_frame


static func _test_main_corrupt_restore_and_save_failure(tree: SceneTree, check_fn: Callable) -> void:
	print("[Main integration: corrupt restore & save failure]")
	_remove_dir(TEST_PROGRESS_DIR)
	_remove_dir(TEST_PROJECTS_DIR)
	var fake_now: Array[int] = [1783000000]
	var clock_fn: Callable = func() -> int: return fake_now[0]

	# 1) 破損ファイルからの .bak 自動復元通知がコース画面に出る
	var corrupt_path: String = TEST_PROGRESS_DIR + "/corrupt_restore.json"
	var seed_store := ProgressStore.new(corrupt_path, clock_fn)
	seed_store.load_data()
	seed_store.record_task_pass("python", "snake", "l01-print")
	seed_store.record_task_pass("python", "snake", "l02-variables")  # 2回目保存で .bak に l01-print が残る
	var bad_file: FileAccess = FileAccess.open(seed_store.get_global_path(), FileAccess.WRITE)
	if bad_file != null:
		bad_file.store_string("{corrupted_json")
		bad_file.close()

	var main_restored: Node = await _instantiate_test_main(tree, corrupt_path, clock_fn)
	var restored_badge: Label = main_restored.course_lesson_badges.get("l01-print") as Label
	check_fn.call(main_restored.course_notice_label != null
		and "バックアップから復元" in main_restored.course_notice_label.text
		and restored_badge != null and restored_badge.text == "[課題◎ / クイズ未]",
		"結合：進捗破損時に .bak から自動復元されコース画面に通知が出る")
	main_restored.queue_free()
	await tree.process_frame

	# 2) 将来版スキーマ（読み取り専用）通知と保存失敗通知
	var future_path: String = TEST_PROGRESS_DIR + "/future_schema.json"
	var future_global: String = ProjectSettings.globalize_path(future_path)
	DirAccess.make_dir_recursive_absolute(future_global.get_base_dir())
	var f_file: FileAccess = FileAccess.open(future_global, FileAccess.WRITE)
	if f_file != null:
		f_file.store_string("{\"schema_version\": 999, \"courses\": {}, \"review_items\": {}, \"error_stats\": {}}")
		f_file.close()

	var main_future: Node = await _instantiate_test_main(tree, future_path, clock_fn)
	check_fn.call(main_future.course_notice_label != null
		and "読み取り専用" in main_future.course_notice_label.text,
		"結合：将来版スキーマの進捗ファイルはコース画面に読み取り専用通知が出る")
	main_future.request_reset_course()
	await tree.process_frame
	main_future.confirm_reset_course()
	await tree.process_frame
	check_fn.call(main_future.course_notice_label != null
		and "リセットできませんでした" in main_future.course_notice_label.text,
		"結合：読み取り専用状態でリセット失敗すると画面に通知が出る")
	main_future.queue_free()
	await tree.process_frame

	# 3) save_data() 失敗時（不正パス）に EditorScreen と ReviewPanel の画面で知らせる
	var fail_path: String = TEST_PROGRESS_DIR + "/save_fail.json"
	var main_fail: Node = await _instantiate_test_main(tree, fail_path, clock_fn)
	main_fail.progress_store.record_quiz_session("python", "snake", "l01-print", {
		"passed": true,
		"completed": true,
		"items": [{"quiz_id": "q1-output", "outcome": "first_try", "mistakes": 0}],
	})
	fake_now[0] += 172800

	# 不正な保存先に差し替えて save_data() 失敗を発生させる
	main_fail.progress_store.storage_path = "res://forbidden/progress.json"
	main_fail.show_lesson("l01-print")
	await tree.process_frame
	var fail_screen: EditorScreen = main_fail._screen_root.get_child(0) as EditorScreen
	fail_screen.show_grade_result(_make_passing_grade_result())
	check_fn.call(fail_screen.progress_notice_label.visible
		and "保存できませんでした" in fail_screen.progress_notice_label.text,
		"結合：save_data() 失敗時にレッスン画面でエラーを知らせる")

	fail_screen.back_requested.emit()
	await tree.process_frame
	check_fn.call(main_fail.course_notice_label != null
		and "保存できませんでした" in main_fail.course_notice_label.text,
		"結合：コース画面に戻っても保存失敗の通知が表示される")

	main_fail.open_review()
	await tree.process_frame
	check_fn.call(main_fail.review_panel != null and main_fail.review_panel.stage == ReviewPanel.STAGE_ACTIVE,
		"結合：保存失敗テスト用の復習セッションを開始できる")
	if main_fail.review_panel != null and main_fail.review_panel.stage == ReviewPanel.STAGE_ACTIVE:
		_solve_active_review_card(main_fail.review_panel)
		await tree.process_frame
		check_fn.call(main_fail.review_panel.last_save_error != ""
			and "保存できませんでした" in main_fail.review_panel.summary_label.text,
			"結合：復習中の save_data() 失敗も ReviewPanel 上で知らせる")
		main_fail.review_panel.close()
		await tree.process_frame

	main_fail.queue_free()
	await tree.process_frame
