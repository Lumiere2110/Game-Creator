class_name ErrorHelp
extends RefCounted
## エラーの解説を引く。解説の中身は content/languages/<言語>/errors.json にあり、ここには書かない。
##
## 規則（検証ツール tools/validate の resolve_pattern と同じ）：
## 1. エラー名が同じ項目を探す
## 2. その項目のパターンを上から順に試し、最初にメッセージに当たったものを使う
## 3. パターンの名前付きグループ（例：(?P<name>...)）の中身で、文中の {name} を置き換える
## パターンが当たらなければ、項目の一般的な説明とヒントを使う。

## エラー名 → 項目
var entries: Dictionary = {}
static var _placeholder_regex: RegEx = null
const LANGUAGE_ERROR_KINDS: Array[String] = ["syntax", "runtime", "compile", "link", "undefined"]


func _init(catalog: Dictionary = {}) -> void:
	for entry in catalog.get("errors", []):
		if entry is Dictionary and entry.has("name"):
			entries[str(entry.name)] = entry


func has_entry(error_name: String) -> bool:
	return entries.has(error_name)


## 言語自体のエラー種別（未登録でも読み方の案内を出す対象）か。
static func is_language_error_kind(kind: String) -> bool:
	return kind in LANGUAGE_ERROR_KINDS


## 学習者のエラーとして扱うか（environment は環境の問題なので除外する）。
static func is_learner_error(error: Dictionary) -> bool:
	return str(error.get("kind", "")) != "environment"


## 画面に出す解説。{found, name, kind, title, meaning, hints, cause, fix, concepts, python_error, is_learner_error, practice, pattern_id}
func resolve(error: Dictionary) -> Dictionary:
	var error_name := str(error.get("name", ""))
	var error_kind := str(error.get("kind", ""))
	var message := str(error.get("message", ""))
	if not entries.has(error_name):
		if error_kind == "environment":
			return {
				"found": false, "name": error_name, "kind": error_kind,
				"title": "動かす環境の問題",
				"meaning": "これはコードの間違いではなく、動かす環境側の問題です。",
				"hints": PackedStringArray(),
				"cause": "", "fix": "", "concepts": [],
				"python_error": false,
				"is_learner_error": false,
				"practice": [], "pattern_id": "",
			}
		return {
			"found": false, "name": error_name, "kind": error_kind,
			"title": "このエラーの解説はまだありません",
			"meaning": "メッセージと表示された行を手がかりに、原因を探してみよう。",
			"hints": PackedStringArray(["表示された行で何をしているか、1つずつ確かめよう。",
				"メッセージを、知っている言葉に分けて読んでみよう。"]),
			"cause": "", "fix": "", "concepts": [],
			"python_error": is_language_error_kind(error_kind),
			"is_learner_error": true,
			"practice": [], "pattern_id": "",
		}
	var entry: Dictionary = entries[error_name]
	var pattern: Dictionary = {}
	var values: Dictionary = {}
	for candidate in entry.get("patterns", []):
		if not candidate is Dictionary:
			continue
		var regex := RegEx.create_from_string(str(candidate.get("match", "")))
		if not regex.is_valid():
			continue
		var found := regex.search(message)
		if found != null:
			pattern = candidate
			for group_name in found.names:
				values[group_name] = found.get_string(group_name)
			break
	var pattern_hints: Variant = pattern.get("hints", [])
	var raw_hints: Array = []
	if pattern_hints is Array and not pattern_hints.is_empty():
		raw_hints = pattern_hints
	else:
		var entry_hints: Variant = entry.get("hints", [])
		if entry_hints is Array:
			raw_hints = entry_hints
	var filled_hints := PackedStringArray()
	for hint in raw_hints:
		filled_hints.append(fill(str(hint), values))
	var raw_cause := str(pattern.get("cause", ""))
	if raw_cause == "":
		raw_cause = str(entry.get("cause", ""))
	var raw_fix := str(pattern.get("fix", ""))
	if raw_fix == "":
		raw_fix = str(entry.get("fix", ""))
	var resolved_kind: String = str(entry.get("kind", error_kind))
	var learner: bool = error_kind != "environment" and resolved_kind != "environment"
	return {
		"found": true,
		"name": error_name,
		"kind": resolved_kind,
		"title": str(entry.get("title", "")),
		"meaning": str(entry.get("meaning", "")),
		"hints": filled_hints,
		"cause": fill(raw_cause, values),
		"fix": fill(raw_fix, values),
		"concepts": entry.get("concepts", []),
		"python_error": bool(entry.get("python_error", true)) if learner else false,
		"is_learner_error": learner,
		"practice": entry.get("practice", []),
		"pattern_id": str(pattern.get("id", "")),
	}


## エラー・警告の場所を文字列にする（行番号がなければ空文字）。
static func format_location(entry: Dictionary) -> String:
	var line_var: Variant = entry.get("line")
	if line_var == null:
		return ""
	var file_name: String = str(entry.get("file", ""))
	var place: String = "%s の %d 行目" % [file_name, int(line_var)] if file_name != "" else "%d 行目" % int(line_var)
	var col_var: Variant = entry.get("column")
	if col_var != null:
		place += "・%d 文字目" % int(col_var)
	return place


## 警告1件を「警告：…」の文字列にする。カタログに解説があれば続けて出す。
func format_warning(warning: Dictionary) -> String:
	var lines := PackedStringArray()
	var w_name: String = str(warning.get("name", ""))
	var place: String = format_location(warning)
	var message: String = str(warning.get("message", ""))
	var header: String = "警告："
	if w_name != "":
		header += w_name
	if place != "":
		header += ("（%s）" % place) if w_name != "" else place
	if message != "":
		header += ("：" if header != "警告：" else "") + message
	lines.append(header)
	var help: Dictionary = resolve(warning)
	if bool(help.get("found", false)):
		var title: String = str(help.get("title", ""))
		var meaning: String = str(help.get("meaning", ""))
		var detail: String = ""
		if title != "" and meaning != "":
			detail = "%s — %s" % [title, meaning]
		elif title != "":
			detail = title
		elif meaning != "":
			detail = meaning
		if detail != "":
			lines.append("  " + detail)
		var cause: String = str(help.get("cause", ""))
		if cause != "" and not (cause in detail):
			lines.append("  原因：" + cause)
	return "\n".join(lines)


## 警告の配列を表示用の文字列にまとめる。警告がなければ空文字。
func format_warnings(warnings: Array) -> String:
	var blocks := PackedStringArray()
	for item: Variant in warnings:
		if item is Dictionary:
			blocks.append(format_warning(item))
	return "\n".join(blocks)


## {名前} を値で置き換える。値のない {…} はそのまま残す。1パスで置換して二重置換を防ぐ。
static func fill(text: String, values: Dictionary) -> String:
	if values.is_empty():
		return text
	if _placeholder_regex == null:
		_placeholder_regex = RegEx.create_from_string("\\{(\\w+)\\}")
	var parts := PackedStringArray()
	var cursor := 0
	var matches: Array[RegExMatch] = _placeholder_regex.search_all(text)
	for matched in matches:
		var start: int = matched.get_start()
		if start > cursor:
			parts.append(text.substr(cursor, start - cursor))
		var key: String = matched.get_string(1)
		if values.has(key):
			parts.append(str(values[key]))
		else:
			parts.append(matched.get_string(0))
		cursor = matched.get_end()
	if cursor < text.length():
		parts.append(text.substr(cursor))
	return "".join(parts)
