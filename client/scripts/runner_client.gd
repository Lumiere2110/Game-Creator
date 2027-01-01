class_name RunnerClient
extends RefCounted
## 実行ランナー（runners/<runner>/runner.py）を別プロセスで起動して、プレイヤーのコードを動かす。
## 依頼に "runner" がなければ、"files" があれば "web"、なければ "python" を使う。
##
## 依頼と結果はファイルで受け渡す（標準入出力の文字コードが OS によって違うため）。
## run() は実行が終わるまで待つので、画面からは Thread の中で呼ぶ。

const PROTOCOL := 1
const ALLOWED_RUNNERS: Array[String] = ["python", "web", "c"]
const LANGUAGE_NOT_READY_MESSAGE := "この言語は、お使いの環境ではまだ動かせません。"

## error.kind を画面に出す名前。
const KIND_LABELS := {
	"syntax": "構文エラー（実行前）",
	"runtime": "実行時エラー",
	"compile": "コンパイルエラー",
	"link": "リンクエラー",
	"undefined": "未定義動作",
	"warning": "警告",
	"limit": "制限を超えました",
	"sandbox": "このゲームでは使えない操作",
	"grading": "採点のエラー",
	"game": "ゲームのルール違反",
	"environment": "環境の問題",
	"crash": "実行のしくみの異常",
}

var python_path: String = ""
var runner_dir: String = ""
var _web_callback: JavaScriptObject = null  # 参照を持っておかないと、結果が届く前に消える


func _init() -> void:
	python_path = find_python()
	runner_dir = find_runner_dir()


## runners/ フォルダを探す。開発中は client/ の1つ上、書き出し後は実行ファイルの隣。
static func find_runner_dir() -> String:
	var candidates: Array[String] = [
		ProjectSettings.globalize_path("res://").path_join("../runners").simplify_path(),
		OS.get_executable_path().get_base_dir().path_join("runners"),
	]
	for dir in candidates:
		if FileAccess.file_exists(dir.path_join("python/runner.py")):
			return dir
	return ""


## 使う Python。環境変数 GC_PYTHON → 同梱の Python（段階8）→ PATH の python の順。
static func find_python() -> String:
	var from_env := OS.get_environment("GC_PYTHON")
	if from_env != "":
		return from_env
	var windows := OS.get_name() == "Windows"
	var bundled := OS.get_executable_path().get_base_dir().path_join(
		"python/python.exe" if windows else "python/bin/python3")
	if FileAccess.file_exists(bundled):
		return bundled
	return "python" if windows else "python3"


## 許可されたランナー名か。
static func is_allowed_runner(name: String) -> bool:
	return name in ALLOWED_RUNNERS


## 依頼の辞書から使うランナー名を決める。許可していない名前なら空文字を返す。
static func runner_name(request: Dictionary) -> String:
	if request.has("runner") and request["runner"] != null:
		var raw: Variant = request["runner"]
		if raw is String:
			var selected: String = raw
			if is_allowed_runner(selected):
				return selected
		return ""
	return "web" if request.has("files") else "python"


## ブラウザー版（試作）。別のプロセスを作れないので、ページ側の gc_runner.js に頼み、終わったら on_done を呼ぶ。
func run_web(request: Dictionary, on_done: Callable) -> void:
	var selected_runner: String = runner_name(request)
	if selected_runner == "":
		on_done.call_deferred(error_result("crash", "BadRequest", "対応していない実行環境（runner）が指定されました。"))
		return
	var payload := request.duplicate()
	payload["protocol"] = PROTOCOL
	payload["runner"] = selected_runner
	var bridge: JavaScriptObject = JavaScriptBridge.get_interface("gcRunner")
	if bridge == null:
		on_done.call_deferred(error_result("crash", "RunnerNotFound", "ブラウザー用の実行のしくみを読み込めませんでした。"))
		return
	_web_callback = JavaScriptBridge.create_callback(func(args: Array) -> void:
		var result: Variant = JSON.parse_string(str(args[0]))
		if result is Dictionary:
			on_done.call_deferred(result)
		else:
			on_done.call_deferred(error_result("crash", "RunnerCrash", "ランナーが結果を返しませんでした。")))
	bridge.run(JSON.stringify(payload), _web_callback)


## 依頼（{"code": ..., "stdin": ..., "timeout": ...}）を実行して、結果の辞書を返す。
func run(request: Dictionary) -> Dictionary:
	var selected_runner: String = runner_name(request)
	if selected_runner == "":
		return error_result("crash", "BadRequest", "対応していない実行環境（runner）が指定されました。")
	if runner_dir == "":
		return error_result("crash", "RunnerNotFound", "実行ランナー（runners フォルダ）が見つかりません。")
	var runner_script: String = runner_dir.path_join("%s/runner.py" % selected_runner)
	if not FileAccess.file_exists(runner_script):
		return error_result("environment", "LanguageNotReady", LANGUAGE_NOT_READY_MESSAGE)

	var work_dir := OS.get_user_data_dir().path_join("runner")
	DirAccess.make_dir_recursive_absolute(work_dir)
	var stamp := "%d_%d" % [Time.get_ticks_usec(), randi()]
	var request_path := work_dir.path_join("request_%s.json" % stamp)
	var response_path := work_dir.path_join("response_%s.json" % stamp)

	var payload := request.duplicate()
	payload.erase("runner")
	payload["protocol"] = PROTOCOL
	var file := FileAccess.open(request_path, FileAccess.WRITE)
	if file == null:
		return error_result("crash", "RunnerCrash",
			"依頼ファイルを書けませんでした：%s" % error_string(FileAccess.get_open_error()))
	file.store_string(JSON.stringify(payload))
	file.close()

	var args := PackedStringArray([
		"-I", "-X", "utf8", runner_script,
		"--request-file", request_path, "--response-file", response_path,
	])
	var output: Array = []
	var exit_code := OS.execute(python_path, args, output, true)

	var result: Variant = null
	if FileAccess.file_exists(response_path):
		var json := JSON.new()
		if json.parse(FileAccess.get_file_as_string(response_path)) == OK:
			result = json.data
		DirAccess.remove_absolute(response_path)
	DirAccess.remove_absolute(request_path)

	if result is Dictionary:
		return result
	if exit_code == -1:
		return error_result("crash", "PythonNotFound",
			"Python を起動できませんでした（%s）。Python が入っているか確認してください。" % python_path)
	var detail := "\n".join(output).strip_edges().right(2000)
	return error_result("crash", "RunnerCrash",
		"ランナーが結果を返しませんでした（終了コード %d）。%s" % [exit_code, ("\n" + detail) if detail != "" else ""])


static func error_result(kind: String, name: String, message: String) -> Dictionary:
	return {
		"protocol": PROTOCOL, "ok": false, "stdout": "", "stderr": "", "truncated": false, "exit_code": null,
		"error": {"kind": kind, "name": name, "message": message,
				"file": null, "line": null, "column": null, "traceback": []},
	}


## エラーを画面に出す行にする。1行目が見出し。詳しい解説とヒントは段階4で足す。
static func describe_error(error: Dictionary) -> PackedStringArray:
	var lines := PackedStringArray()
	var kind: String = str(error.get("kind", ""))
	lines.append("%s：%s" % [KIND_LABELS.get(kind, kind), str(error.get("name", ""))])

	var line: Variant = error.get("line")
	if line != null:
		var place := "%s の %d 行目" % [str(error.get("file", "")), int(line)]
		if error.get("column") != null:
			place += "（%d 文字目）" % int(error.get("column"))
		lines.append("場所：" + place)

	var message := str(error.get("message", ""))
	if message != "":
		lines.append("内容：" + message)

	var frames: Array = error.get("traceback", [])
	if frames.size() > 1:
		var steps := PackedStringArray()
		for frame in frames:
			var function_name := str(frame.get("function", ""))
			if function_name == "<module>":
				function_name = "プログラム本体"
			steps.append("%d 行目（%s）" % [int(frame.get("line", 0)), function_name])
		lines.append("呼び出しの流れ：" + " → ".join(steps))
	return lines
