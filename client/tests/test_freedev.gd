extends RefCounted
## 段階8 自由開発モードのテスト。本物の作品（user://freedev）には触れず、専用の場所だけを使う。

const TEST_ROOT := "user://test_freedev"
const TEST_PROJECTS := "user://test_freedev_projects"
const TEST_PROGRESS_DIR := "user://test_freedev_progress"


static func run_all(tree: SceneTree, check_fn: Callable) -> void:
	_clean()
	_test_config(check_fn)
	_test_game_rules(check_fn)
	_test_drones(check_fn)
	_test_store(check_fn)
	_test_store_recovery(check_fn)
	await _test_challenges(tree, check_fn)
	await _test_screens(tree, check_fn)
	_clean()


static func _clean() -> void:
	for path: String in [TEST_ROOT, TEST_PROJECTS, TEST_PROGRESS_DIR]:
		_remove_dir(path)


static func _remove_dir(path: String) -> void:
	var dir: DirAccess = DirAccess.open(path)
	if dir == null:
		return
	dir.include_hidden = true
	for sub: String in dir.get_directories():
		_remove_dir(path.path_join(sub))
	for file_name: String in dir.get_files():
		dir.remove(file_name)
	DirAccess.remove_absolute(path)


static func _genre_config() -> Dictionary:
	var db := ContentDB.new()
	db.load_catalog()
	return db.get_genre_config("snake")


## 盤面を直接指定したゲームを作る。ターゲットは邪魔にならない場所へ動かす。
static func _game(rules: Dictionary = {}, drones: Array = [], obstacles: Array = []) -> FreeDevGame:
	var game := FreeDevGame.new(FreeDevConfig.to_game_config(
		{"board": {"width": 10, "height": 8, "obstacles": obstacles}, "rules": rules, "drones": drones}, _genre_config()))
	_put_target(game, Vector2i(9, 7))
	return game


static func _put_target(game: FreeDevGame, cell: Vector2i) -> void:
	game.targets = [cell]
	game.target = cell
	game.has_target = true


static func _test_config(check_fn: Callable) -> void:
	print("[FreeDevConfig]")
	var genre: Dictionary = _genre_config()
	var base: Dictionary = FreeDevConfig.default_config(genre)
	check_fn.call(int(base["board"]["width"]) == 20 and int(base["board"]["height"]) == 15, "既定の盤面は標準のゲームと同じ")
	check_fn.call(FreeDevConfig.to_cell(base["board"]["initial_head"]) == Vector2i(10, 7), "既定の開始位置も標準と同じ")
	check_fn.call(FreeDevConfig.sanitize(base, genre) == base, "正しい設定は直しても変わらない")

	var broken: Dictionary = FreeDevConfig.sanitize({
		"board": {"width": 9999, "height": -5, "initial_length": 99.0, "obstacles": [[15, 4], [0, 0], [0, 0], [500, 1], "x", [1]]},
		"rules": {"wall_mode": "none", "growth_per_target": 9, "target_count": 0, "max_ticks": INF, "allow_reverse": "yes"},
		"timing": {"default_tick_ms": 1, "tick_timeout_sec": 999},
		"look": {"color": 3},
		"drones": [{"pos": [15, 4], "behavior": "fly"}, {"pos": [-1, 0]}, 5, {}, {}],
		"unknown": true,
	}, genre)
	var board: Dictionary = broken["board"]
	var rules: Dictionary = broken["rules"]
	check_fn.call(board["width"] == 30 and board["height"] == 8 and board["initial_length"] == 8, "盤面の大きさと長さを範囲に収める")
	check_fn.call(board["obstacles"] == [[0, 0]], "開始位置・重なり・盤面の外・形の違う障害物を除く")
	check_fn.call(rules["wall_mode"] == "solid" and rules["growth_per_target"] == 3 and rules["target_count"] == 1
		and rules["max_ticks"] == 2000 and rules["allow_reverse"] == false, "ルールの不正な値を直す")
	var drones: Array = broken["drones"]
	var positions: Dictionary = {}
	for drone: Dictionary in drones:
		positions[drone["pos"]] = true
	check_fn.call(drones.size() == 3 and positions.size() == 3, "ドローンは3体までで、重ならない")
	check_fn.call(not broken.has("unknown"), "知らない項目は捨てる")
	var merged: Dictionary = FreeDevConfig.to_game_config({"timing": {"tick_timeout_sec": 999}, "entry_function": "x"}, genre)
	check_fn.call(float(merged["timing"]["tick_timeout_sec"]) == float(genre["timing"]["tick_timeout_sec"])
		and merged["entry_function"] == "update", "制限時間などは作品の設定で変えられない")
	for preset: String in FreeDevConfig.PRESETS:
		for board_size: Vector2i in [Vector2i(8, 8), Vector2i(20, 15), Vector2i(30, 24)]:
			var cells: Array = FreeDevConfig.preset_obstacles(preset, board_size.x, board_size.y)
			var clean: Dictionary = FreeDevConfig.sanitize(
				{"board": {"width": board_size.x, "height": board_size.y, "obstacles": cells}}, genre)
			var ok: bool = FreeDevGame.new(FreeDevConfig.to_game_config(clean, genre)).status == "ready"
			check_fn.call(ok and (preset == "none") == cells.is_empty(), "障害物の配置「%s」を %s で使える" % [preset, board_size])


static func _test_game_rules(check_fn: Callable) -> void:
	print("[FreeDevGame]")
	var plain := FreeDevGame.new(FreeDevConfig.to_game_config({}, _genre_config()))
	var standard := SnakeGame.new(_genre_config())
	var same: bool = true
	for i: int in range(60):
		var action: String = SnakeGame.DIRECTIONS[[3, 1, 2, 1, 3, 0][i / 5 % 6]]
		plain.step(action)
		standard.step(action)
		same = same and plain.body == standard.body and plain.score == standard.score and plain.status == standard.status and plain.target == standard.target
	check_fn.call(same, "既定の設定では、標準のゲームと同じように動く")

	for item: Array in [["right", Vector2i(0, 4)], ["left", Vector2i(9, 4)], ["up", Vector2i(5, 7)], ["down", Vector2i(5, 0)]]:
		var dir_name: String = item[0]
		var game: FreeDevGame = _game({"wall_mode": "wrap", "allow_reverse": true})
		var edge: Dictionary = {"right": Vector2i(9, 4), "left": Vector2i(0, 4), "up": Vector2i(5, 0), "down": Vector2i(5, 7)}
		game.body = [edge[dir_name]]
		game.step(dir_name)
		check_fn.call(game.get_head() == item[1] and game.status == "running", "抜けられる壁：%s で反対側に出る" % dir_name)
	var solid: FreeDevGame = _game()
	solid.body = [Vector2i(9, 4)]
	solid.step("right")
	check_fn.call(solid.end_reason == "wall", "標準の壁ではぶつかって終わる")

	for growth: int in range(4):
		var game: FreeDevGame = _game({"growth_per_target": growth})
		_put_target(game, Vector2i(6, 4))
		game.step("right")
		_put_target(game, Vector2i(0, 0))
		for action: String in ["right", "right", "up", "up"]:
			game.step(action)
		check_fn.call(game.body.size() == 3 + growth and game.score == 10, "1つ取ると %d マス伸びる" % growth)

	var many := FreeDevGame.new(FreeDevConfig.to_game_config({"rules": {"target_count": 5}}, _genre_config()))
	var unique: Dictionary = {}
	for cell: Vector2i in many.targets:
		unique[cell] = true
	check_fn.call(unique.size() == 5 and many.target == many.targets[0], "ターゲットが重ならずに5つ出る")
	var state: Dictionary = many.build_state(null)
	check_fn.call(state["targets"].size() == 5 and state["bonus"] == null and state["drones"] == [] and state["wall_mode"] == "solid"
		and state["target"] == state["targets"][0], "state に追加の情報が入る")

	var bonus: FreeDevGame = _game({"bonus_enabled": true, "wall_mode": "wrap"})
	bonus.body = [Vector2i(0, 0)]
	for i: int in range(FreeDevGame.BONUS_INTERVAL):
		bonus.step("right")
	check_fn.call(bonus.has_bonus, "決まったティックでボーナスが出る")
	bonus.bonus = Vector2i(5, 3)
	for i: int in range(FreeDevGame.BONUS_LIFETIME):
		bonus.step("right")
	check_fn.call(not bonus.has_bonus and bonus.score == 0, "ボーナスは時間がたつと消える")
	bonus.has_bonus = true
	bonus.bonus = bonus.get_head() + Vector2i(0, 1)
	bonus.step("down")
	check_fn.call(bonus.score == 30 and not bonus.has_bonus and bonus.body.size() == 1, "ボーナスは3倍の点で、体は伸びない")

	var fast := FreeDevGame.new(FreeDevConfig.to_game_config({"timing": {"speed_step_ms": 20}}, _genre_config()))
	fast.targets_collected = 2
	check_fn.call(fast.effective_tick_ms(180) == 140, "取った数だけ速くなる")
	fast.targets_collected = 50
	check_fn.call(fast.effective_tick_ms(180) == 60, "60 ミリ秒より速くはならない")


static func _test_drones(check_fn: Callable) -> void:
	print("[ドローン]")
	var patrol: FreeDevGame = _game({"wall_mode": "wrap"}, [{"pos": [1, 1], "dir": "right", "behavior": "patrol_h"}], [[3, 1]])
	var xs: Array[int] = []
	for i: int in range(4):
		patrol.step("right")
		xs.append(int(patrol.drones[0]["pos"].x))
	check_fn.call(xs == [2, 1, 0, 9], "往復するドローンは障害物で折り返し、抜けられる壁は抜ける")
	patrol.reset(1)
	check_fn.call(patrol.drones[0]["pos"] == Vector2i(1, 1), "やり直すとドローンも最初の位置に戻る")

	var chase: FreeDevGame = _game({"wall_mode": "wrap"}, [{"pos": [5, 0], "behavior": "chase"}])
	for action: String in ["right", "up", "left", "left"]:
		chase.step(action)
	check_fn.call(chase.drones[0]["pos"] != Vector2i(5, 0), "追いかけるドローンが動く")
	var steps: int = 0
	while chase.status == "running" and steps < 60:
		chase.step(["left", "down", "right", "up"][steps % 4])
		steps += 1
	check_fn.call(chase.end_reason == "drone", "同じ場所を回っていると追いつかれる")

	var custom: FreeDevGame = _game({}, [{"pos": [1, 1], "behavior": "custom"}])
	custom.drone_actions = {"drone_1": "down"}
	custom.step("right")
	check_fn.call(custom.drones[0]["pos"] == Vector2i(1, 2) and custom.drones[0]["dir"] == "down", "自作コードの向きに動く")
	custom.drone_actions = {"drone_1": "left"}
	custom.step("up")
	custom.step("left")
	check_fn.call(custom.drones[0]["pos"] == Vector2i(0, 2), "ドローンは壁の外へ出ない")

	var hit: FreeDevGame = _game({}, [{"pos": [5, 3], "behavior": "custom"}])
	hit.step("up")
	check_fn.call(hit.end_reason == "drone" and hit.has_collision, "先頭がドローンのマスに入ると終わる")
	var blocked: FreeDevGame = _game({}, [{"pos": [4, 3], "behavior": "custom"}])
	blocked.drone_actions = {"drone_1": "down"}
	blocked.step("right")
	check_fn.call(blocked.drones[0]["pos"] == Vector2i(4, 3) and blocked.status == "running", "ドローンは体のマスに入れない")


static func _store() -> FreeDevStore:
	return FreeDevStore.new(TEST_ROOT, "python", "snake", _genre_config())


static func _test_store(check_fn: Callable) -> void:
	print("[FreeDevStore]")
	var store: FreeDevStore = _store()
	var time: Array[int] = [1000]
	store.clock = func() -> int:
		time[0] += 1
		return time[0]
	check_fn.call(store.list_projects().is_empty(), "最初は作品がない")
	check_fn.call(store.create_project("   ", "x") == "" and store.last_error != "", "空白だけの名前では作れない")
	check_fn.call(store.create_project("あ".repeat(41), "x") == "", "長すぎる名前では作れない")
	var id: String = store.create_project("  はじめての/作品  ", "print('日本語')\n", {"board": {"width": 12}}, "c01-wall-wrap")
	check_fn.call(FreeDevStore.is_valid_id(id), "日本語の名前でも、フォルダ名は安全な文字になる")
	var loaded: Dictionary = store.load_project(id)
	check_fn.call(loaded["ok"] and loaded["project"]["title"] == "はじめての/作品" and loaded["code"] == "print('日本語')\n"
		and int(loaded["project"]["config"]["board"]["width"]) == 12 and loaded["project"]["challenge_id"] == "c01-wall-wrap",
		"保存した内容を読み直せる")

	check_fn.call(store.rename_project(id, "新しい名前") and store.load_project(id)["project"]["title"] == "新しい名前", "名前を変えられる")
	var copy_id: String = store.duplicate_project(id)
	check_fn.call(copy_id != "" and copy_id != id, "複製できる")
	store.save_code(copy_id, "changed\n")
	check_fn.call(store.load_project(id)["code"] == "print('日本語')\n" and store.load_project(copy_id)["code"] == "changed\n", "複製したコードは元と別になる")
	check_fn.call(store.load_project(copy_id)["project"]["title"] == "新しい名前 のコピー", "複製の名前がわかる")
	check_fn.call(str(store.list_projects()[0]["id"]) == copy_id, "新しく保存した作品が先に並ぶ")

	store.remember_opened_code(copy_id)
	store.save_code(copy_id, "again\n")
	check_fn.call(store.get_opened_code(copy_id) == "changed\n", "開いたときのコードが残る")
	check_fn.call(not FileAccess.file_exists(store.get_code_path(copy_id) + ".tmp"), "書きかけのファイルが残らない")

	check_fn.call(store.delete_project(copy_id) and not store.has_project(copy_id), "削除すると一覧から消える")
	check_fn.call(store.restore_last_deleted() == copy_id and store.load_project(copy_id)["code"] == "again\n", "削除した作品を元に戻せる")
	check_fn.call(store.restore_last_deleted() == "", "戻す作品がなければ何もしない")
	for i: int in range(7):
		store.delete_project(store.create_project("作品%d" % i, str(i)))
	check_fn.call(store._trashed().size() == FreeDevStore.MAX_TRASH, "削除した作品は5件まで残る")
	check_fn.call(store.load_project(store.restore_last_deleted())["code"] == "6", "最後に削除した作品から戻る")
	for bad_id: String in ["", "..", "../x", "p_1_ab/c", "p_1_ABCD"]:
		check_fn.call(not store.has_project(bad_id) and not store.delete_project(bad_id), "不正な id「%s」を受け付けない" % bad_id)


static func _write(path: String, text: String) -> void:
	var file: FileAccess = FileAccess.open(path, FileAccess.WRITE)
	file.store_string(text)
	file.close()


static func _test_store_recovery(check_fn: Callable) -> void:
	print("[FreeDevStore の復旧]")
	var store: FreeDevStore = _store()
	var id: String = store.create_project("こわれる作品", "code\n", {"board": {"width": 12}})
	store.save_code(id, "code2\n")
	var path: String = store.project_dir(id).path_join("project.json")
	_write(path, "{ こわれた")
	var loaded: Dictionary = store.load_project(id)
	check_fn.call(loaded["ok"] and loaded["project"]["title"] == "こわれる作品" and loaded["project"]["notice"] != "", "設定が壊れたら控えから戻る")
	_write(path + ".bak", "")
	loaded = store.load_project(id)
	check_fn.call(loaded["ok"] and loaded["code"] == "code2\n", "控えも壊れていても、コードは開ける")
	check_fn.call(store.save_code(id, "code3\n"), "壊れた設定の作品も保存できる")
	var kept: bool = false
	for file_name: String in DirAccess.get_files_at(store.project_dir(id)):
		kept = kept or file_name.begins_with("project.corrupt.")
	check_fn.call(kept, "壊れた設定ファイルは別の名前で残る")
	DirAccess.remove_absolute(store.get_code_path(id))
	check_fn.call(store.load_project(id)["code"] == "code2\n", "コードが消えていたら控えから戻る")

	_write(path, JSON.stringify({"schema_version": 99, "title": "未来の作品"}))
	var before: String = FileAccess.get_file_as_string(path)
	check_fn.call(not bool(store.load_project(id)["ok"]), "新しい版の作品は開かない")
	check_fn.call(not store.save_code(id, "x") and not store.rename_project(id, "x") and FileAccess.get_file_as_string(path) == before,
		"新しい版の作品を上書きしない")


## 見本コードは全シードで達成し、最小のコードでは達成しないことを、ゲームと同じ乱数で確かめる。
## 時間を短くするため、全部を同時に始める。
static func _test_challenges(tree: SceneTree, check_fn: Callable) -> void:
	print("[お題]")
	var db := ContentDB.new()
	db.load_catalog()
	var genre: Dictionary = db.get_genre_config("snake")
	var challenges: Array[Dictionary] = db.get_challenges("snake")
	check_fn.call(challenges.size() == 5, "お題が5つある")
	check_fn.call(db.get_challenges("../snake").is_empty(), "フォルダをまたぐ id のお題は読まない")
	var starter: String = db.get_genre_template("snake", "python", "starter")
	var runners: Array[FreeDevChallengeRunner] = []
	var reports: Dictionary = {}
	for challenge: Dictionary in challenges:
		var id: String = str(challenge["id"])
		var clean: Dictionary = FreeDevConfig.sanitize(challenge["config"], genre)
		var raw_board: Dictionary = challenge["config"]["board"]
		check_fn.call(clean["board"]["obstacles"].size() == raw_board["obstacles"].size()
			and clean["drones"].size() == challenge["config"]["drones"].size(), "%s：盤面が直されずにそのまま使える" % id)
		var sample: String = FileAccess.get_file_as_string(db.root_dir.path_join("genres/snake").path_join(str(challenge["samples"]["python"])))
		for kind: String in ["sample", "starter"]:
			var runner := FreeDevChallengeRunner.new()
			runners.append(runner)
			var key: String = id + "/" + kind
			runner.finished.connect(func(report: Dictionary) -> void: reports[key] = report)
			check_fn.call(runner.verify(sample if kind == "sample" else starter, challenge, genre), key + "：判定を始められる")
	var deadline: int = Time.get_ticks_msec() + 90000
	while reports.size() < runners.size() and Time.get_ticks_msec() < deadline:
		await tree.process_frame
	for challenge: Dictionary in challenges:
		var id: String = str(challenge["id"])
		var sample_report: Dictionary = reports.get(id + "/sample", {})
		var starter_report: Dictionary = reports.get(id + "/starter", {})
		check_fn.call(bool(sample_report.get("passed", false)), "%s：見本コードで達成する %s" % [id, sample_report])
		check_fn.call(not starter_report.is_empty() and not bool(starter_report["passed"]), "%s：最小のコードでは達成しない %s" % [id, starter_report])
	for runner: FreeDevChallengeRunner in runners:
		check_fn.call(not runner.is_running and runner._session == null, "判定が終わるとランナーも終わる")
		runner.cancel()
	var bad_text: String = FreeDevChallengePanel.describe_result(reports["c05-custom-drone/starter"]["results"][0])
	check_fn.call("MissingFunction" in bad_text and "update_drone" in bad_text, "足りない関数の名前が結果に出る")


static func _find_button(node: Node, text: String) -> Button:
	for child: Node in node.find_children("*", "Button", true, false):
		var button: Button = child as Button
		if button.text == text:
			return button
	return null


static func _test_screens(tree: SceneTree, check_fn: Callable) -> void:
	print("[自由開発モードの画面]")
	_remove_dir(TEST_ROOT)
	var scene: PackedScene = load("res://scenes/main.tscn")
	var main: Node = scene.instantiate()
	main.progress_path = TEST_PROGRESS_DIR + "/progress.json"
	main.project_root = TEST_PROJECTS
	main.freedev_root = TEST_ROOT
	main.settings_path = TEST_PROGRESS_DIR + "/settings.json"
	tree.root.add_child(main)
	await tree.process_frame
	main.selected_language = main.content.get_languages()[0]
	var genre: Dictionary = main.content.get_genres_for("python")[0]
	main.show_course(genre)
	check_fn.call(main.freedev_button.disabled, "全レッスンをクリアするまでは使えない")
	check_fn.call(not _find_button(main, "自由に書く").disabled and not _find_button(main, "ゲームを動かす").disabled, "ほかの入口はそのまま使える")

	var course: Dictionary = main.content.get_course("python", "snake")
	for unit: Dictionary in course["units"]:
		for lesson_id: Variant in unit["lessons"]:
			main.progress_store.record_task_pass("python", "snake", str(lesson_id))
			main.progress_store.record_quiz_session("python", "snake", str(lesson_id), {
				"lesson_id": lesson_id, "completed": true, "passed": true,
				"items": [{"quiz_id": "q1", "outcome": "first_try", "mistakes": 0}]})
	var summary: Dictionary = main.progress_store.get_course_summary("python", "snake", course)
	check_fn.call(bool(summary["is_completed"]), "全レッスンをクリアした状態を作れる %s" % summary)
	main.show_course(genre)
	check_fn.call(not main.freedev_button.disabled, "全レッスンをクリアすると使える")
	check_fn.call(main.freedev_unlock_label != null, "使えるようになったことを知らせる")
	main.show_course(genre)
	check_fn.call(main.freedev_unlock_label == null, "知らせるのは1回だけ")

	var own := ProjectStore.new(TEST_PROJECTS, "python", "snake", "main.py")
	own.slot = "game"
	own.save_code("def update(state):\n    return \"up\"\n")
	main.show_freedev_hub()
	await tree.process_frame
	var hub: FreeDevHub = main.freedev_hub
	hub.title_edit.text = " "
	hub.create_project()
	check_fn.call(hub.notice_label.visible and main.current_screen == "freedev_hub", "名前がないと作れず、理由が出る")
	hub.title_edit.text = "テスト作品"
	hub.create_project()
	await tree.process_frame
	check_fn.call(main.current_screen == "editor", "作るとエディタが開く")
	var screen: EditorScreen = main._screen_root.get_child(0)
	check_fn.call(screen.is_freedev() and screen.game is FreeDevGame, "自由開発モードで開く")
	check_fn.call("return \"up\"" in screen.editor.text, "「ゲームを動かす」のコードを引き継ぐ")

	screen.open_rules()
	await tree.process_frame
	var panel: FreeDevRulePanel = screen.freedev_panel
	check_fn.call(panel != null, "ルールの画面が開く")
	panel.fields["width"].value = 12
	var height_edit: LineEdit = panel.fields["height"].get_line_edit()
	height_edit.text = "14"
	height_edit.text_changed.emit("14")
	check_fn.call(panel.map_editor.custom_minimum_size.x == 12.0 * FreeDevMapEditor.CELL, "幅を変えると編集用の盤面も変わる")
	check_fn.call(panel.map_editor.toggle(Vector2i(0, 0)) and not panel.map_editor.toggle(Vector2i(6, 7)), "障害物を置ける。自機の上には置けない")
	panel.add_drone()
	FreeDevRulePanel._select(panel.drone_rows[0]["behavior"], "custom")
	panel._refresh_drone_controls()
	check_fn.call(panel.drone_code_check.visible, "自作のドローンを選ぶと、ひな形を足すか聞く")
	panel.apply()
	await tree.process_frame
	check_fn.call(screen.freedev_panel == null and screen.game.width == 12 and screen.game.height == 14 and screen.game.obstacles == [Vector2i(0, 0)], "設定がゲームに反映される（打っただけの数字も入る）")
	check_fn.call("def update_drone(state, drone):" in screen.editor.text and screen._has_drone_function(), "ひな形がコードに足される")
	var project_id: String = str(screen.freedev_project["id"])
	check_fn.call(int(main._freedev_store().load_project(project_id)["project"]["config"]["board"]["width"]) == 12, "設定が保存される")

	screen.start_game()
	var game: FreeDevGame = screen.game
	var deadline: int = Time.get_ticks_msec() + 20000
	while game.tick < 2 and screen.is_running and Time.get_ticks_msec() < deadline:
		await tree.process_frame
	check_fn.call(game.tick >= 2 and game.drones[0]["pos"] != FreeDevConfig.to_cell(screen.freedev_project["config"]["drones"][0]["pos"]),
		"ゲームを動かすと、自作のドローンも動く")
	screen.stop_game()
	screen.revert_to_opened()
	check_fn.call(not ("update_drone" in screen.editor.text), "開いたときのコードに戻せる")

	screen.open_challenges()
	await tree.process_frame
	var challenge_panel: FreeDevChallengePanel = screen.freedev_panel
	check_fn.call(challenge_panel.challenge_buttons.size() == 5 and not challenge_panel.judge_button.disabled, "お題の画面が開く")
	challenge_panel.show_challenge(challenge_panel.challenges[2])
	challenge_panel.board_requested.emit(challenge_panel.current)
	await tree.process_frame
	check_fn.call(screen.freedev_panel == null and game.target_count == 3 and game.width == 20, "お題の盤面にできる")
	screen.editor.text = "# 変更\n"
	screen._refresh_dirty()
	screen._autosave_freedev(EditorScreen.AUTOSAVE_SEC + 1.0)
	check_fn.call(not screen.is_dirty and main._freedev_store().load_project(project_id)["code"] == "# 変更\n", "時間がたつと自動で保存する")
	screen._on_back_pressed()
	await tree.process_frame
	check_fn.call(main.current_screen == "freedev_hub", "戻ると作品の一覧になる")

	hub = main.freedev_hub
	hub.start_rename(project_id)
	hub.rename_edit.text = "別の名前"
	hub.confirm_rename()
	check_fn.call(str(hub.store.list_projects()[0]["title"]) == "別の名前", "一覧で名前を変えられる")
	hub.start_delete(project_id)
	check_fn.call(hub.store.has_project(project_id), "確認するまでは削除しない")
	var esc := InputEventKey.new()
	esc.keycode = KEY_ESCAPE
	esc.pressed = true
	hub._shortcut_input(esc)
	check_fn.call(hub.deleting_id == "" and hub.store.has_project(project_id), "削除の確認は Esc でやめられる")
	hub.start_delete(project_id)
	hub.confirm_delete()
	check_fn.call(not hub.store.has_project(project_id) and hub.undo_button.visible, "削除すると、元に戻すボタンが出る")
	hub.undo_delete()
	check_fn.call(hub.store.has_project(project_id), "削除を元に戻せる")
	main.queue_free()
	await tree.process_frame
