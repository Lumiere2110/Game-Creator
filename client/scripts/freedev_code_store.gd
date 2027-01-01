class_name FreeDevCodeStore
extends ProjectStore
## エディタ画面が使う保存の窓口を、自由開発モードの作品につなぐ。

var projects: FreeDevStore
var project_id: String
var code_file: String = FreeDevStore.CODE_FILE


func _init(p_projects: FreeDevStore, p_project_id: String, p_code_file: String = "") -> void:
	var resolved_file: String = p_code_file if p_code_file != "" else p_projects.code_file
	super(p_projects.root, p_projects.language_id, p_projects.genre_id, resolved_file)
	projects = p_projects
	project_id = p_project_id
	code_file = resolved_file


func is_valid() -> bool:
	return FreeDevStore.is_valid_id(project_id) and ProjectStore.is_safe_name(code_file)


func get_path() -> String:
	return projects.get_code_path(project_id)


func save_code(text: String) -> bool:
	var ok: bool = projects.save_code(project_id, text)
	last_error = projects.last_error
	return ok
