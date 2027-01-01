class_name FreeDevHub
extends VBoxContainer
## 自由開発モードの作品一覧。作成・名前の変更・複製・削除と、削除の取り消しができる。

signal open_requested(project_id: String)

var store: FreeDevStore = null
## 作品の出発点。1件は {name, code, config, challenge_id}
var sources: Array[Dictionary] = []

var title_edit: LineEdit = null
var source_option: OptionButton = null
var create_button: Button = null
var notice_label: Label = null
var undo_button: Button = null
var list_box: VBoxContainer = null
## 名前の入力欄か削除の確認を開いている作品。
var editing_id: String = ""
var deleting_id: String = ""
var rename_edit: LineEdit = null
var _delete_cancel_button: Button = null


func setup(p_store: FreeDevStore, p_sources: Array[Dictionary]) -> void:
	store = p_store
	sources = p_sources


func _ready() -> void:
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	add_theme_constant_override("separation", 10)
	add_child(FreeDevOverlay.make_label("新しい作品", 20))
	var form := HFlowContainer.new()
	form.add_theme_constant_override("h_separation", 8)
	form.add_theme_constant_override("v_separation", 8)
	add_child(form)
	title_edit = LineEdit.new()
	title_edit.placeholder_text = "作品名"
	title_edit.max_length = FreeDevStore.MAX_TITLE
	title_edit.custom_minimum_size = Vector2(240, 40)
	title_edit.text_submitted.connect(func(_text: String) -> void: create_project())
	form.add_child(title_edit)
	source_option = OptionButton.new()
	for source: Dictionary in sources:
		source_option.add_item(str(source["name"]))
	form.add_child(source_option)
	create_button = FreeDevOverlay.make_button("作る", create_project)
	form.add_child(create_button)
	notice_label = FreeDevOverlay.make_label("", 15, SFTheme.WARN)
	add_child(notice_label)
	undo_button = FreeDevOverlay.make_button("削除を元に戻す", undo_delete)
	undo_button.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	add_child(undo_button)
	list_box = VBoxContainer.new()
	list_box.add_theme_constant_override("separation", 8)
	add_child(list_box)
	show_notice("")
	refresh()
	if is_inside_tree() and title_edit != null:
		title_edit.grab_focus()


func _shortcut_input(event: InputEvent) -> void:
	if editing_id == "" and deleting_id == "":
		return
	var key: InputEventKey = event as InputEventKey
	if key != null and key.pressed and not key.echo and key.keycode == KEY_ESCAPE:
		cancel_editing()
		if is_inside_tree():
			var vp: Viewport = get_viewport()
			if vp != null:
				vp.set_input_as_handled()


func show_notice(text: String, can_undo: bool = false) -> void:
	notice_label.text = text
	notice_label.visible = text != ""
	undo_button.visible = can_undo


func refresh() -> void:
	for child: Node in list_box.get_children():
		list_box.remove_child(child)
		child.queue_free()
	rename_edit = null
	_delete_cancel_button = null
	var projects: Array[Dictionary] = store.list_projects()
	list_box.add_child(FreeDevOverlay.make_label("作品（%d）" % projects.size(), 20))
	if projects.is_empty():
		list_box.add_child(FreeDevOverlay.make_label("まだ作品がありません。名前を付けて「作る」を押してください。", 16, SFTheme.MUTED))
	for project: Dictionary in projects:
		list_box.add_child(_build_row(project))


func _build_row(project: Dictionary) -> Control:
	var id: String = str(project["id"])
	var panel := PanelContainer.new()
	var column := VBoxContainer.new()
	panel.add_child(column)
	column.add_child(FreeDevOverlay.make_label(str(project["title"]), 18, SFTheme.ACCENT))
	var bias: int = int(Time.get_time_zone_from_system().get("bias", 0)) * 60
	var updated: String = Time.get_datetime_string_from_unix_time(int(project["updated_at"]) + bias, true)
	column.add_child(FreeDevOverlay.make_label("最後の保存：" + updated.left(16), 14, SFTheme.MUTED))
	if str(project["notice"]) != "":
		column.add_child(FreeDevOverlay.make_label(str(project["notice"]), 14, SFTheme.WARN))
	if bool(project["is_newer"]):
		column.add_child(FreeDevOverlay.make_label("新しい版の Game Creator で作られた作品です。この版では開けません。", 14, SFTheme.WARN))
	var row := HFlowContainer.new()
	row.add_theme_constant_override("h_separation", 8)
	column.add_child(row)
	if id == editing_id:
		rename_edit = LineEdit.new()
		rename_edit.text = str(project["title"])
		rename_edit.max_length = FreeDevStore.MAX_TITLE
		rename_edit.custom_minimum_size = Vector2(260, 40)
		rename_edit.text_submitted.connect(func(_text: String) -> void: confirm_rename())
		row.add_child(rename_edit)
		row.add_child(FreeDevOverlay.make_button("名前を決める", confirm_rename))
		row.add_child(FreeDevOverlay.make_button("やめる", cancel_editing))
	elif id == deleting_id:
		row.add_child(FreeDevOverlay.make_label("「%s」を削除しますか？ コードと設定が一覧から消えます。元に戻せるのは、新しく削除した%d件までです。" % [
			project["title"], FreeDevStore.MAX_TRASH], 15, SFTheme.WARN))
		row.add_child(FreeDevOverlay.make_button("削除する", confirm_delete))
		_delete_cancel_button = FreeDevOverlay.make_button("やめる", cancel_editing)
		row.add_child(_delete_cancel_button)
	else:
		var open_button: Button = FreeDevOverlay.make_button("開く", func() -> void: open_requested.emit(id))
		open_button.disabled = bool(project["is_newer"])
		row.add_child(open_button)
		row.add_child(FreeDevOverlay.make_button("名前を変える", start_rename.bind(id)))
		row.add_child(FreeDevOverlay.make_button("複製", duplicate_project.bind(id)))
		row.add_child(FreeDevOverlay.make_button("削除", start_delete.bind(id)))
	return panel


func create_project() -> void:
	if sources.is_empty():
		return
	var source: Dictionary = sources[maxi(source_option.selected, 0)]
	var id: String = store.create_project(title_edit.text, str(source["code"]), source["config"], str(source["challenge_id"]))
	if id == "":
		show_notice(store.last_error)
		return
	open_requested.emit(id)


func start_rename(id: String) -> void:
	editing_id = id
	deleting_id = ""
	refresh()
	if rename_edit != null:
		rename_edit.grab_focus()
		rename_edit.select_all()


func confirm_rename() -> void:
	if rename_edit == null:
		return
	if not store.rename_project(editing_id, rename_edit.text):
		show_notice(store.last_error)
		return
	show_notice("")
	cancel_editing()


func start_delete(id: String) -> void:
	deleting_id = id
	editing_id = ""
	refresh()
	if is_inside_tree() and _delete_cancel_button != null:
		_delete_cancel_button.grab_focus()


func cancel_editing() -> void:
	editing_id = ""
	deleting_id = ""
	refresh()
	if is_inside_tree() and title_edit != null:
		title_edit.grab_focus()


func confirm_delete() -> void:
	var ok: bool = store.delete_project(deleting_id)
	show_notice("作品を削除しました。" if ok else store.last_error, ok)
	cancel_editing()


func undo_delete() -> void:
	var id: String = store.restore_last_deleted()
	show_notice("作品を元に戻しました。" if id != "" else store.last_error)
	refresh()


func duplicate_project(id: String) -> void:
	show_notice("作品を複製しました。" if store.duplicate_project(id) != "" else store.last_error)
	refresh()
