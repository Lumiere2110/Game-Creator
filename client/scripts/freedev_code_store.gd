class_name FreeDevCodeStore
extends ProjectStore
## エディタ画面が使う保存の窓口を、自由開発モードの作品につなぐ。

var projects: FreeDevStore
var project_id: String


func _init(p_projects: FreeDevStore, p_project_id: String) -> void:
	super(p_projects.root, p_projects.language_id, p_projects.genre_id, FreeDevStore.CODE_FILE)
	projects = p_projects
	project_id = p_project_id


func is_valid() -> bool:
	return FreeDevStore.is_valid_id(project_id)


func get_path() -> String:
	return projects.get_code_path(project_id)


func save_code(text: String) -> bool:
	var ok: bool = projects.save_code(project_id, text)
	last_error = projects.last_error
	return ok
