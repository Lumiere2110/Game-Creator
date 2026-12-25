extends RefCounted
## セクター探索のルール（ScoutGame）が、Python の採点側と同じ手順書（ゴールデンテスト）に合うかを確かめる。


static func _read_json(path: String) -> Dictionary:
	var full_path: String = ProjectSettings.globalize_path("res://").path_join(path).simplify_path()
	var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(full_path))
	return data if data is Dictionary else {}


static func run_all(check: Callable) -> void:
	print("[ScoutGame golden]")
	var golden: Dictionary = _read_json("../tests/fixtures/scout_rules_golden.json")
	var config: Dictionary = golden.get("config", {})
	var scenarios: Array = golden.get("scenarios", [])
	check.call(scenarios.size() >= 18, "手順書を読める（%d 件）" % scenarios.size())
	for scenario_var: Variant in scenarios:
		var scenario: Dictionary = scenario_var
		var board: Dictionary = scenario["board"]
		var rules: Dictionary = scenario["rules"]
		var game := ScoutGame.new(config, board, rules)
		var rolls: Array = scenario["rolls"]
		for roll: Variant in rolls:
			game.scripted_rolls.append(float(roll))
		var problem: String = ""
		var steps: Array = scenario["steps"]
		for index: int in steps.size():
			var step: Dictionary = steps[index]
			var result: Dictionary = game.step(str(step["action"]))
			# JSON の数は小数で読まれるので、両方を JSON の値にそろえて比べる
			var now: Dictionary = JSON.parse_string(JSON.stringify(game.snapshot()))
			var expected: Dictionary = step["expect"]
			for key: Variant in expected:
				if not bool(result["ok"]) or now[key] != expected[key]:
					problem += " 手順%d %s: %s（正しくは %s）" % [index + 1, key, now[key], expected[key]]
		check.call(problem == "", "%s%s" % [scenario["name"], problem])

	print("[ScoutGame]")
	var real: Dictionary = _read_json("../content/genres/scout/config.json")
	var game := ScoutGame.new(real)
	var state: Dictionary = game.build_state("up")
	check.call(state["width"] == 16 and state["height"] == 12 and state["phase"] == "collect" and state["input"] == "up",
		"config.json から state を作れる")
	check.call(not JSON.stringify(state).contains("65.0"), "整数は整数のまま渡す")
	check.call(not bool(game.step("jump")["ok"]) and game.tick == 0, "知らない行動では進まない")
	game.step("right")
	game.reset(42)
	check.call(game.build_state("up") == state, "リセットで最初に戻る")
