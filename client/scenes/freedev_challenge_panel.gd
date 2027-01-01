class_name FreeDevChallengePanel
extends FreeDevOverlay
## お題を選び、盤面に使ったり、今のコードで達成できるかを判定したりする画面。

signal board_requested(challenge: Dictionary)

var challenges: Array[Dictionary] = []
var genre_config: Dictionary = {}
var code: String = ""
var runner_name: String = "python"
var language_id: String = "python"
var current: Dictionary = {}
var runner := FreeDevChallengeRunner.new()
var last_report: Dictionary = {}

var challenge_buttons: Array[Button] = []
var detail: VBoxContainer = null
var judge_button: Button = null
var board_button: Button = null
var hint_button: Button = null
var hint_label: Label = null
var result_label: Label = null
var _hints_shown: int = 0


func setup(p_challenges: Array[Dictionary], p_genre_config: Dictionary, p_code: String,
		challenge_id: String = "", p_runner_name: String = "python", p_language_id: String = "") -> void:
	challenges = p_challenges
	genre_config = p_genre_config
	code = p_code
	runner_name = p_runner_name if p_runner_name != "" else "python"
	language_id = p_language_id if p_language_id != "" else runner_name
	for challenge: Dictionary in challenges:
		if current.is_empty() or str(challenge["id"]) == challenge_id:
			current = challenge


## 言語別のヒント（hints_by_language[言語]）があればそれを使い、なければ既定の hints を返す。
static func hints_for(challenge: Dictionary, lang_id: String = "python") -> Array:
	var by_lang_var: Variant = challenge.get("hints_by_language")
	if by_lang_var is Dictionary:
		var by_lang: Dictionary = by_lang_var
		var lang_hints_var: Variant = by_lang.get(lang_id)
		if lang_hints_var is Array and not (lang_hints_var as Array).is_empty():
			return lang_hints_var
	var fallback_var: Variant = challenge.get("hints", [])
	return fallback_var if fallback_var is Array else []


## 言語別の見本コードの相対パス（samples[言語]）があれば返す。なければ空文字。
static func sample_path_for(challenge: Dictionary, lang_id: String = "python") -> String:
	var samples_var: Variant = challenge.get("samples")
	if samples_var is Dictionary:
		var samples: Dictionary = samples_var
		var path_var: Variant = samples.get(lang_id)
		if path_var is String:
			return str(path_var)
	return ""


func _ready() -> void:
	build_frame("お題")
	body.add_child(make_label("学んだことを組み合わせて挑戦するお題です。判定では、お題の盤面で、決まった3つのシードを続けて動かします。",
		15, SFTheme.MUTED))
	var tabs := HFlowContainer.new()
	tabs.add_theme_constant_override("h_separation", 8)
	body.add_child(tabs)
	for challenge: Dictionary in challenges:
		var button: Button = make_button(str(challenge["title"]), show_challenge.bind(challenge))
		button.toggle_mode = true
		challenge_buttons.append(button)
		tabs.add_child(button)
	detail = VBoxContainer.new()
	detail.add_theme_constant_override("separation", 8)
	body.add_child(detail)
	judge_button = make_button("お題を判定する", judge)
	footer.add_child(judge_button)
	board_button = make_button("この盤面で作る", func() -> void: board_requested.emit(current))
	board_button.tooltip_text = "作品の盤面とルールを、このお題のものに置き換えます"
	footer.add_child(board_button)
	footer.add_child(close_button)
	runner.progress.connect(_on_progress)
	runner.finished.connect(_on_finished)
	if current.is_empty():
		detail.add_child(make_label("お題を読み込めませんでした。", 16, SFTheme.WARN))
		judge_button.disabled = true
		board_button.disabled = true
		close_button.grab_focus()
		return
	show_challenge(current)
	judge_button.grab_focus()


func _exit_tree() -> void:
	runner.cancel()


static func describe_goal(goal: Dictionary) -> String:
	var parts: PackedStringArray = PackedStringArray()
	if int(goal.get("min_score", 0)) > 0:
		parts.append("スコア %d 以上" % int(goal["min_score"]))
	if int(goal.get("min_ticks", 0)) > 0:
		parts.append("%d ティック生き残る" % int(goal["min_ticks"]))
	if int(goal.get("min_drone_directions", 0)) > 0:
		parts.append("ドローンが %d 方向以上に動く" % int(goal["min_drone_directions"]))
	return "%d ティック以内に、%s" % [int(goal.get("max_ticks", 300)), "・".join(parts)]


func show_challenge(challenge: Dictionary) -> void:
	runner.cancel()
	current = challenge
	last_report = {}
	_hints_shown = 0
	for i: int in range(challenges.size()):
		challenge_buttons[i].set_pressed_no_signal(challenges[i] == challenge)
	for child: Node in detail.get_children():
		detail.remove_child(child)
		child.queue_free()
	var goal: Dictionary = challenge["goal"]
	var concepts: Array = challenge["concepts"]
	detail.add_child(make_label(str(challenge["title"]), 20, SFTheme.ACCENT))
	detail.add_child(make_label(str(challenge["summary"])))
	detail.add_child(make_label("達成条件：" + describe_goal(goal)))
	detail.add_child(make_label("使う知識：" + "、".join(PackedStringArray(concepts)), 15, SFTheme.MUTED))
	hint_button = make_button("ヒントを見る", show_next_hint)
	hint_button.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	detail.add_child(hint_button)
	hint_label = make_label("")
	detail.add_child(hint_label)
	result_label = make_label("")
	detail.add_child(result_label)
	judge_button.disabled = false


func show_next_hint() -> void:
	var hints: Array = hints_for(current, language_id)
	_hints_shown = mini(_hints_shown + 1, hints.size())
	var lines: PackedStringArray = PackedStringArray()
	for i: int in range(_hints_shown):
		lines.append("ヒント%d：%s" % [i + 1, hints[i]])
	hint_label.text = "\n".join(lines)
	hint_button.disabled = _hints_shown >= hints.size()


func judge() -> void:
	if current.is_empty() or not runner.verify(code, current, genre_config, runner_name):
		return
	judge_button.disabled = true
	_set_result("判定中…（0 / 3）", SFTheme.MUTED)


func _set_result(text: String, color: Color) -> void:
	result_label.text = text
	result_label.add_theme_color_override("font_color", color)


func _on_progress(done: int, total: int) -> void:
	_set_result("判定中…（%d / %d）" % [done, total], SFTheme.MUTED)


func _on_finished(report: Dictionary) -> void:
	last_report = report
	judge_button.disabled = false
	var passed: bool = bool(report["passed"])
	var lines: PackedStringArray = PackedStringArray()
	lines.append("○ 達成しました！" if passed else "× まだ達成していません。")
	var results: Array = report["results"]
	for result: Dictionary in results:
		lines.append(describe_result(result))
	_set_result("\n".join(lines), SFTheme.SUCCESS if passed else SFTheme.WARN)


static func describe_result(result: Dictionary) -> String:
	var text: String = "%s シード %d：スコア %d、%d ティック" % [
		"○" if bool(result["passed"]) else "×", int(result["seed"]), int(result["score"]), int(result["ticks"])]
	if result["error"] is Dictionary:
		var error: Dictionary = result["error"]
		var line: String = "（%d 行目）" % int(error["line"]) if error.get("line") != null else ""
		return text + "　エラー%s：%s %s" % [line, error.get("name", ""), error.get("message", "")]
	if str(result["end_reason"]) != "":
		text += "　%s" % SnakeGame.END_REASON_LABELS.get(result["end_reason"], result["end_reason"])
	return text
