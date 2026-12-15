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


func _init(catalog: Dictionary = {}) -> void:
	for entry in catalog.get("errors", []):
		if entry is Dictionary and entry.has("name"):
			entries[str(entry.name)] = entry


func has_entry(error_name: String) -> bool:
	return entries.has(error_name)


## 画面に出す解説。{found, name, title, meaning, hints, cause, fix, concepts, python_error, practice, pattern_id}
func resolve(error: Dictionary) -> Dictionary:
	var error_name := str(error.get("name", ""))
	var message := str(error.get("message", ""))
	if not entries.has(error_name):
		return {
			"found": false, "name": error_name, "title": "このエラーの解説はまだありません",
			"meaning": "メッセージと表示された行を手がかりに、原因を探してみよう。",
			"hints": PackedStringArray(["表示された行で何をしているか、1つずつ確かめよう。",
				"メッセージを、知っている言葉に分けて読んでみよう。"]),
			"cause": "", "fix": "", "concepts": [], "python_error": true, "practice": [], "pattern_id": "",
		}
	var entry: Dictionary = entries[error_name]
	var pattern := {}
	var values := {}
	for candidate in entry.get("patterns", []):
		var regex := RegEx.create_from_string(str(candidate.get("match", "")))
		if not regex.is_valid():
			continue
		var found := regex.search(message)
		if found != null:
			pattern = candidate
			for group_name in found.names:
				values[group_name] = found.get_string(group_name)
			break
	var hints: Array = pattern.get("hints", entry.get("hints", []))
	var filled_hints := PackedStringArray()
	for hint in hints:
		filled_hints.append(fill(str(hint), values))
	return {
		"found": true,
		"name": error_name,
		"title": str(entry.get("title", "")),
		"meaning": str(entry.get("meaning", "")),
		"hints": filled_hints,
		"cause": fill(str(pattern.get("cause", entry.get("cause", ""))), values),
		"fix": fill(str(pattern.get("fix", entry.get("fix", ""))), values),
		"concepts": entry.get("concepts", []),
		"python_error": bool(entry.get("python_error", true)),
		"practice": entry.get("practice", []),
		"pattern_id": str(pattern.get("id", "")),
	}


## {名前} を値で置き換える。値のない {…} はそのまま残す。
static func fill(text: String, values: Dictionary) -> String:
	var result := text
	for key in values:
		result = result.replace("{%s}" % key, str(values[key]))
	return result
