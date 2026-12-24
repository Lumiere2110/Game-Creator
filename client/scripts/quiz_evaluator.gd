class_name QuizEvaluator
extends RefCounted
## 理解度クイズ（全5形式）の採点・正規化・シャッフル・セッション合否判定を行う。
## UI に依存せず、すべての処理は純粋関数としてテストできる。

const OUTCOME_FIRST_TRY := "first_try"
const OUTCOME_RETRIED := "retried"
const OUTCOME_REVEALED := "revealed"
const OUTCOME_ABANDONED := "abandoned"


## 1問の解答を判定する。
## 返却：{"correct": bool, "warning_kind": String, "message": String}
## warning_kind == "fullwidth" のときは未採点（ミス加算なし）で再入力を促す。
static func evaluate_answer(item: Dictionary, user_answer: Variant) -> Dictionary:
	var kind: String = str(item.get("type", ""))
	match kind:
		"predict_output":
			return _evaluate_predict_output(item, user_answer)
		"choice", "fill_blank", "error_cause":
			return _evaluate_choice_like(item, user_answer)
		"reorder":
			return _evaluate_reorder(item, user_answer)
		_:
			return {
				"correct": false,
				"warning_kind": "",
				"message": "未対応の問題形式です。",
			}


## クイズセッション全体を集計して合否を判定する。
## 合格条件：1問以上あり、全問を答えを見ずに1回で正解（first_try）すること。
static func summarize_session(item_results: Array[Dictionary]) -> Dictionary:
	var total: int = item_results.size()
	var first_try_count: int = 0
	var retried_count: int = 0
	var revealed_count: int = 0
	for entry: Dictionary in item_results:
		var outcome: String = str(entry.get("outcome", ""))
		if outcome == OUTCOME_FIRST_TRY:
			first_try_count += 1
		elif outcome == OUTCOME_RETRIED:
			retried_count += 1
		elif outcome == OUTCOME_REVEALED:
			revealed_count += 1
	var passed: bool = total > 0 and first_try_count == total
	return {
		"passed": passed,
		"total": total,
		"first_try_count": first_try_count,
		"retried_count": retried_count,
		"revealed_count": revealed_count,
	}


## 出力予想の比較用に改行と行末の半角空白・タブ・末尾の空行だけを整える。
## 行頭・行中の空白や途中の空行、全角文字は変えない。
static func normalize_output(text: String) -> String:
	var unified: String = text.replace("\r\n", "\n").replace("\r", "\n")
	var raw_lines: PackedStringArray = unified.split("\n")
	var lines: Array[String] = []
	for raw_line: String in raw_lines:
		lines.append(_rstrip_ascii_ws(raw_line))
	while not lines.is_empty() and lines[lines.size() - 1] == "":
		lines.pop_back()
	return "\n".join(PackedStringArray(lines))


## 正解側に含まれない全角空白（U+3000）または全角英数字記号（U+FF01〜U+FF5E）が入力にあるか。
static func has_unexpected_fullwidth(user_text: String, expected_text: String) -> bool:
	for i: int in range(user_text.length()):
		var code: int = user_text.unicode_at(i)
		var is_fullwidth_space: bool = code == 0x3000
		var is_fullwidth_ascii: bool = code >= 0xFF01 and code <= 0xFF5E
		if is_fullwidth_space or is_fullwidth_ascii:
			var ch: String = user_text.substr(i, 1)
			if not (ch in expected_text):
				return true
	return false


## 0..count-1 をシャッフルした配列を返す。rng を渡すとシード固定で再現できる。
static func shuffle_indices(count: int, rng: RandomNumberGenerator = null) -> Array[int]:
	var order: Array[int] = []
	for i: int in range(count):
		order.append(i)
	if count <= 1:
		return order
	var gen: RandomNumberGenerator = rng if rng != null else _make_rng()
	for i: int in range(count - 1, 0, -1):
		var j: int = gen.randi_range(0, i)
		var tmp: int = order[i]
		order[i] = order[j]
		order[j] = tmp
	return order


## 選択肢をシャッフルし、表示用選択肢と新しい正解位置・元の番号対応を返す。
static func build_shuffled_choices(item: Dictionary, rng: RandomNumberGenerator = null) -> Dictionary:
	var choices_var: Variant = item.get("choices", [])
	var raw_choices: Array = choices_var if choices_var is Array else []
	var order: Array[int] = shuffle_indices(raw_choices.size(), rng)
	var orig_answer_var: Variant = item.get("answer", -1)
	var orig_answer: int = int(orig_answer_var) if _is_exact_int(orig_answer_var) else -1
	var shuffled_choices: Array[String] = []
	var new_answer: int = -1
	for display_idx: int in range(order.size()):
		var orig_idx: int = order[display_idx]
		shuffled_choices.append(str(raw_choices[orig_idx]))
		if orig_idx == orig_answer:
			new_answer = display_idx
	return {
		"choices": shuffled_choices,
		"answer": new_answer,
		"order": order,
	}


## 並べ替え問題の初期表示順を返す（必ず正解順 [0, 1, ..., n-1] とは違う順にする）。
static func build_initial_reorder(item: Dictionary, rng: RandomNumberGenerator = null, force_shuffle: bool = false) -> Array[int]:
	var lines_var: Variant = item.get("lines", [])
	var lines: Array = lines_var if lines_var is Array else []
	var count: int = lines.size()
	if count <= 1:
		var single: Array[int] = []
		for i: int in range(count):
			single.append(i)
		return single
	if not force_shuffle:
		var init_var: Variant = item.get("initial_order", null)
		if init_var is Array:
			var parsed: Array[int] = _parse_valid_permutation(init_var, count)
			if not parsed.is_empty() and not _is_identity_order(parsed):
				return parsed
	var gen: RandomNumberGenerator = rng if rng != null else _make_rng()
	var shuffled: Array[int] = shuffle_indices(count, gen)
	if _is_identity_order(shuffled):
		var tmp: int = shuffled[0]
		shuffled[0] = shuffled[1]
		shuffled[1] = tmp
	return shuffled


static func _evaluate_predict_output(item: Dictionary, user_answer: Variant) -> Dictionary:
	var user_text: String = str(user_answer) if user_answer != null else ""
	var expected_raw: String = str(item.get("answer", ""))
	if has_unexpected_fullwidth(user_text, expected_raw):
		return {
			"correct": false,
			"warning_kind": "fullwidth",
			"message": "全角の空白や英数字（例：　 や ３）が入っています。半角で入力し直してください。",
		}
	var norm_user: String = normalize_output(user_text)
	var norm_expected: String = normalize_output(expected_raw)
	if norm_user == norm_expected:
		return {
			"correct": true,
			"warning_kind": "",
			"message": "正解！",
		}
	if _matches_after_stripping_quotes(norm_user, norm_expected):
		return {
			"correct": false,
			"warning_kind": "",
			"message": "print() は文字列を囲む引用符を出力しません。",
		}
	if norm_user.to_lower() == norm_expected.to_lower():
		return {
			"correct": false,
			"warning_kind": "",
			"message": "大文字と小文字を区別します。もう一度確認しよう。",
		}
	if _remove_ascii_spaces(norm_user) == _remove_ascii_spaces(norm_expected):
		return {
			"correct": false,
			"warning_kind": "",
			"message": "文字の間の空白の数や位置が違います。もう一度確認しよう。",
		}
	return {
		"correct": false,
		"warning_kind": "",
		"message": "出力が違います。1行ずつ実行の流れを追ってみよう。",
	}


static func _evaluate_choice_like(item: Dictionary, user_answer: Variant) -> Dictionary:
	var choices_var: Variant = item.get("choices", [])
	var choices: Array = choices_var if choices_var is Array else []
	var expected_var: Variant = item.get("answer", -1)
	var expected_idx: int = int(expected_var) if _is_exact_int(expected_var) else -1
	if not _is_exact_int(user_answer):
		return {
			"correct": false,
			"warning_kind": "",
			"message": "選択肢を選んでください。",
		}
	var user_idx: int = int(user_answer)
	if expected_idx >= 0 and expected_idx < choices.size() and user_idx == expected_idx:
		return {
			"correct": true,
			"warning_kind": "",
			"message": "正解！",
		}
	return {
		"correct": false,
		"warning_kind": "",
		"message": "違います。もう一度考えてみよう。",
	}


static func _evaluate_reorder(item: Dictionary, user_answer: Variant) -> Dictionary:
	var lines_var: Variant = item.get("lines", [])
	var lines: Array = lines_var if lines_var is Array else []
	var count: int = lines.size()
	if count == 0 or not (user_answer is Array):
		return {
			"correct": false,
			"warning_kind": "",
			"message": "並べ順が正しくありません。",
		}
	var answer_arr: Array = user_answer
	if answer_arr.size() != count:
		return {
			"correct": false,
			"warning_kind": "",
			"message": "行の順番が違います。上から実行される流れを確かめよう。",
		}
	var all_strings: bool = true
	for elem: Variant in answer_arr:
		if typeof(elem) != TYPE_STRING:
			all_strings = false
			break
	if all_strings:
		for i: int in range(count):
			if str(answer_arr[i]) != str(lines[i]):
				return {
					"correct": false,
					"warning_kind": "",
					"message": "行の順番が違います。上から実行される流れを確かめよう。",
				}
		return {
			"correct": true,
			"warning_kind": "",
			"message": "正解！",
		}
	var parsed: Array[int] = _parse_valid_permutation(answer_arr, count)
	if not parsed.is_empty() and _is_identity_order(parsed):
		return {
			"correct": true,
			"warning_kind": "",
			"message": "正解！",
		}
	return {
		"correct": false,
		"warning_kind": "",
		"message": "行の順番が違います。上から実行される流れを確かめよう。",
	}


static func _rstrip_ascii_ws(line: String) -> String:
	var end_idx: int = line.length()
	while end_idx > 0:
		var code: int = line.unicode_at(end_idx - 1)
		if code == 0x20 or code == 0x09:
			end_idx -= 1
		else:
			break
	return line.substr(0, end_idx)


static func _remove_ascii_spaces(text: String) -> String:
	return text.replace(" ", "").replace("\t", "")


static func _strip_enclosing_quotes(text: String) -> String:
	if text.length() >= 2:
		var first: String = text.substr(0, 1)
		var last: String = text.substr(text.length() - 1, 1)
		if (first == "\"" and last == "\"") or (first == "'" and last == "'"):
			return text.substr(1, text.length() - 2)
	return text


static func _matches_after_stripping_quotes(user_text: String, expected_text: String) -> bool:
	var raw_lines: PackedStringArray = user_text.split("\n")
	var line_stripped: Array[String] = []
	var line_changed: bool = false
	for line: String in raw_lines:
		var unquoted: String = _strip_enclosing_quotes(line)
		if unquoted != line:
			line_changed = true
		line_stripped.append(unquoted)
	if line_changed and "\n".join(PackedStringArray(line_stripped)) == expected_text:
		return true

	# トークン単位の引用符付き（例："HP" 3）も補助チェックする
	var token_lines: Array[String] = []
	var token_changed: bool = false
	for line: String in raw_lines:
		var tokens: PackedStringArray = line.split(" ")
		var rebuilt: Array[String] = []
		for tok: String in tokens:
			var unquoted_tok: String = _strip_enclosing_quotes(tok)
			if unquoted_tok != tok:
				token_changed = true
			rebuilt.append(unquoted_tok)
		token_lines.append(" ".join(PackedStringArray(rebuilt)))
	if token_changed and "\n".join(PackedStringArray(token_lines)) == expected_text:
		return true
	return false


## 厳密な整数（int、または有限かつ小数部 0 の float）かどうかを返す。
static func _is_exact_int(value: Variant) -> bool:
	var t: int = typeof(value)
	if t == TYPE_INT:
		return true
	if t == TYPE_FLOAT:
		var f: float = float(value)
		return is_finite(f) and floor(f) == f and f >= -2147483648.0 and f <= 2147483647.0
	return false


static func _parse_valid_permutation(arr: Array, count: int) -> Array[int]:
	if arr.size() != count:
		return []
	var result: Array[int] = []
	var seen: Dictionary = {}
	for elem: Variant in arr:
		if not _is_exact_int(elem):
			return []
		var idx: int = int(elem)
		if idx < 0 or idx >= count or seen.has(idx):
			return []
		seen[idx] = true
		result.append(idx)
	return result


static func _is_identity_order(order: Array[int]) -> bool:
	for i: int in range(order.size()):
		if order[i] != i:
			return false
	return true


static func _make_rng() -> RandomNumberGenerator:
	var rng := RandomNumberGenerator.new()
	rng.randomize()
	return rng
