extends RefCounted
## ウェブ（HTML・CSS・JavaScript）の、複数ファイルの編集・実行・採点・プレビュー。

const ROOT := "user://test_web_projects"
const LESSON := {
	"id": "w-test", "title": "試し", "sections": [], "quiz": [],
	"starter_files": {"index.html": "<!DOCTYPE html>\n<html lang=\"ja\">\n<head>\n<meta charset=\"UTF-8\">\n<title>t</title>\n<link rel=\"stylesheet\" href=\"style.css\">\n<script src=\"script.js\" defer></script>\n</head>\n<body>\n<h1>a</h1>\n</body>\n</html>\n",
		"style.css": "h1 { color: red; }\n", "script.js": "console.log(1);\n"},
	"task": {"prompt": "", "tests": [
		{"name": "見出し", "checks": [{"select": "h1", "text": "こんにちは"}]},
		{"name": "出力", "console": "1\n"},
	]},
}


static func run_all(tree: SceneTree, check: Callable) -> void:
	print("[WebEditor]")
	var content := ContentDB.new()
	content.load_catalog()
	var language: Dictionary = {}
	for one: Dictionary in content.get_languages():
		if one["id"] == "web":
			language = one
	var genre: Dictionary = content.get_genres_for("web")[0]
	var screen: EditorScreen = _open(tree, content, language, genre)
	await tree.process_frame
	check.call(screen.is_multi_file() and screen.file_tabs.tab_count == 3 and screen.current_file == "index.html", "3つのファイルのタブが出る")
	check.call(not screen.is_dirty and screen.input_box == null, "最初は変更なし。入力欄はない")
	screen.editor.set_caret_line(2)
	screen.open_file("style.css")
	check.call(screen.editor.text == "h1 { color: red; }\n" and screen.editor_config()["keywords"].has("color"), "CSS に切り替わる")
	screen.editor.set_caret_line(0)
	screen.editor.set_caret_column(0)
	screen.editor.insert_text_at_caret("backg")
	screen._on_text_changed()
	check.call(screen.files["style.css"].begins_with("backg") and screen.is_dirty and screen.file_tabs.get_tab_title(1) == "● style.css",
		"変えたファイルに印が付く")
	var words: Array = screen.completion_candidates("background-").map(func(one: Dictionary) -> String: return one["text"])
	check.call(words.has("background-color"), "ハイフンの入った名前も補完できる")
	screen.files["style.css"] = "h1 { color: red; }\n"
	screen.open_file("index.html")
	check.call(screen.editor.get_caret_line() == 2, "カーソルの位置をファイルごとに覚える")

	screen.run_code()
	var result: Dictionary = await screen.run_finished
	check.call(result.get("error") == null and str(result.get("stdout", "")) == "1\n", "実行すると console.log が出る：%s" % result)
	screen.grade_code()
	result = await screen.run_finished
	check.call(int(result.get("passed_count", -1)) == 1 and "正しくは" in screen.test_view.get_parsed_text(), "違うところを日本語で説明する")
	screen.files["script.js"] = "let a = 1;\nconsole.log(b);\n"
	screen.run_code()
	result = await screen.run_finished
	check.call(screen.current_file == "script.js" and screen.error_line == 1, "エラーのあるファイルと行に移る：%s" % result.get("error"))
	screen.files["index.html"] = str(screen.files["index.html"]).replace(">a</h1>", ">こんにちは</h1>")
	screen.files["script.js"] = "console.log(1);\n"
	screen.grade_code()
	result = await screen.run_finished
	check.call(bool(result.get("passed", false)), "直すと合格する：%s" % result)

	screen.open_preview()
	check.call(screen.preview.is_running() and screen.preview.url.begins_with("http://127.0.0.1:"), "プレビューが起動する：" + screen.preview.last_error)
	var pid: int = int(screen.preview._process.get("pid", -1))
	screen.queue_free()
	await tree.process_frame
	await tree.process_frame
	check.call(pid > 0 and not OS.is_process_running(pid), "画面を閉じるとプレビューのサーバーも止まる")

	screen = _open(tree, content, language, genre)
	await tree.process_frame
	check.call("こんにちは" in str(screen.files["index.html"]), "保存した内容を読み直せる")
	screen.queue_free()
	await tree.process_frame


static func _open(tree: SceneTree, content: ContentDB, language: Dictionary, genre: Dictionary) -> EditorScreen:
	var screen := EditorScreen.new()
	if not _cleaned:
		_cleaned = true
		var dir: String = ProjectSettings.globalize_path(ROOT).path_join("web/website/lessons/w-test")
		for file_name: String in DirAccess.get_files_at(dir) if DirAccess.dir_exists_absolute(dir) else PackedStringArray():
			DirAccess.remove_absolute(dir.path_join(file_name))
	screen.setup(content, language, genre, ROOT, LESSON.duplicate(true))
	tree.root.add_child(screen)
	return screen


static var _cleaned: bool = false
