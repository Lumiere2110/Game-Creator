class_name GridGame
extends RefCounted
## マス目の盤面で1ティックずつ進むゲームの共通部分（入力の順番待ち、状態、画面への出し方の約束）。
## ルールは SnakeGame と ScoutGame がそれぞれ持つ。

const MAX_INPUT_QUEUE := 2

var width: int = 0
var height: int = 0
var default_seed: int = 42
var current_seed: int = 42
var rng: RandomNumberGenerator = RandomNumberGenerator.new()
var tick: int = 0
var score: int = 0
var status: String = "ready"  # ready / running / gameover / clear / stopped / error
var end_reason: String = ""
var input_queue: Array[String] = []
var last_input: Variant = null


## ジャンルに合うゲームを作る。
static func create(genre_id: String, config: Dictionary) -> GridGame:
	if genre_id == "scout":
		return ScoutGame.new(config)
	return SnakeGame.new(config)


## どのジャンルの終わり方でも、日本語の説明にする。
static func describe_end_reason(reason: String) -> String:
	return str(SnakeGame.END_REASON_LABELS.get(reason, ScoutGame.END_REASON_LABELS.get(reason, reason)))


# --- ジャンルごとに書く部分 ---

func get_actions() -> Array[String]:
	return []


func reset(_seed_value: Variant = null) -> void:
	pass


func build_state(_input_value: Variant = null) -> Dictionary:
	return {}


func step(_action: String) -> Dictionary:
	return {}


## スコアの横に出す、このジャンルだけの値。
func hud_text() -> String:
	return ""


## 盤面の下に出す説明。
func hint_text() -> String:
	return ""


## エラーが起きたときに出力欄へ出す、state の短い要約。
func summarize_state(_state: Dictionary) -> String:
	return ""


## 押されたキーに当たる行動。なければ ""。
func action_for_key(keycode: Key) -> String:
	match keycode:
		KEY_UP, KEY_W:
			return "up"
		KEY_DOWN, KEY_S:
			return "down"
		KEY_LEFT, KEY_A:
			return "left"
		KEY_RIGHT, KEY_D:
			return "right"
	return ""


# --- 共通の処理 ---

## 入力を最大 2 件まで順番待ちに入れる。
func queue_input(action: String) -> void:
	if action in get_actions() and input_queue.size() < MAX_INPUT_QUEUE:
		input_queue.append(action)


## 順番待ちの先頭から入力を 1 件取り出す。空なら null。
func consume_input() -> Variant:
	last_input = null if input_queue.is_empty() else input_queue.pop_front()
	return last_input


## 今の速さでの1ティックの間隔（ミリ秒）。標準のゲームでは変わらない。
func effective_tick_ms(base_ms: int) -> int:
	return base_ms


func is_active() -> bool:
	return status in ["ready", "running"]


func is_finished() -> bool:
	return status in ["gameover", "clear", "stopped", "error"]


func end_reason_label() -> String:
	return describe_end_reason(end_reason)
