class_name WebPreview
extends RefCounted
## 書いたページを、この PC の中だけのサーバー（runners/web/preview_server.py）で既定のブラウザーに出す。

var last_error: String = ""
var url: String = ""

var _process: Dictionary = {}


## files を folder に書き出し、サーバーがまだなければ起動する。成功すると url に開くアドレスが入る。
func update(files: Dictionary, folder: String) -> bool:
	last_error = ""
	DirAccess.make_dir_recursive_absolute(folder)
	for old_name: String in DirAccess.get_files_at(folder):
		if not files.has(old_name):
			DirAccess.remove_absolute(folder.path_join(old_name))
	for file_name: Variant in files:
		var file := FileAccess.open(folder.path_join(str(file_name)), FileAccess.WRITE)
		if file == null:
			last_error = "プレビュー用のファイルを書けませんでした：%s" % error_string(FileAccess.get_open_error())
			return false
		file.store_string(str(files[file_name]))
		file.close()
	return is_running() or _start(folder)


func is_running() -> bool:
	return not _process.is_empty() and OS.is_process_running(int(_process["pid"]))


func stop() -> void:
	if _process.is_empty():
		return
	var pid: int = int(_process["pid"])
	var pipe: FileAccess = _process["stdio"]
	pipe.close()  # 標準入力が閉じるとサーバーは自分で終わる
	if OS.is_process_running(pid):
		OS.kill(pid)
	_process = {}
	url = ""


func _start(folder: String) -> bool:
	stop()
	var runner_dir: String = RunnerClient.find_runner_dir()
	_process = OS.execute_with_pipe(RunnerClient.find_python(), PackedStringArray([
		"-I", "-X", "utf8", runner_dir.path_join("web/preview_server.py"), folder,
	]))
	if _process.is_empty():
		last_error = "プレビューのサーバーを起動できませんでした。"
		return false
	var pipe: FileAccess = _process["stdio"]
	url = pipe.get_line().strip_edges()
	if not url.begins_with("http://127.0.0.1:"):
		stop()
		last_error = "プレビューのサーバーが返事をしませんでした。"
		return false
	return true


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE:
		stop()
