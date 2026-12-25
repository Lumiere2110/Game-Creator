class_name FreeDevMapEditor
extends Control
## 障害物の配置を編集する小さな盤面。クリックか、矢印キーと Space で置いたり消したりする。

signal changed

const CELL := 18.0

var config: Dictionary = {}
var genre_config: Dictionary = {}
var cursor: Vector2i = Vector2i.ZERO


func _ready() -> void:
	focus_mode = Control.FOCUS_ALL
	focus_entered.connect(queue_redraw)
	focus_exited.connect(queue_redraw)


func show_config(p_config: Dictionary, p_genre_config: Dictionary) -> void:
	config = p_config
	genre_config = p_genre_config
	custom_minimum_size = Vector2(_board_size()) * CELL
	size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	cursor = cursor.clamp(Vector2i.ZERO, _board_size() - Vector2i.ONE)
	queue_redraw()


func _board_size() -> Vector2i:
	var board: Dictionary = config.get("board", {})
	return Vector2i(int(board.get("width", 20)), int(board.get("height", 15)))


func obstacles() -> Array:
	var board: Dictionary = config.get("board", {})
	return board.get("obstacles", [])


## 障害物を置くか消す。自機やドローンの場所には置けない（false を返す）。
func toggle(cell: Vector2i) -> bool:
	var before: Array = obstacles().duplicate(true)
	var after: Array = []
	var removed: bool = false
	for item: Variant in before:
		if FreeDevConfig.to_cell(item) == cell:
			removed = true
		else:
			after.append(item)
	if not removed:
		var drones: Array = config.get("drones", [])
		for drone: Dictionary in drones:
			if FreeDevConfig.to_cell(drone["pos"]) == cell:
				return false
		after.append([cell.x, cell.y])
	var next: Dictionary = config.duplicate(true)
	next["board"]["obstacles"] = after
	next = FreeDevConfig.sanitize(next, genre_config)
	config = next
	queue_redraw()
	if obstacles().size() == before.size():
		return false
	changed.emit()
	return true


func _gui_input(event: InputEvent) -> void:
	var click: InputEventMouseButton = event as InputEventMouseButton
	if click != null and click.pressed and click.button_index == MOUSE_BUTTON_LEFT:
		grab_focus()
		var cell := Vector2i((click.position / CELL).floor())
		if Rect2i(Vector2i.ZERO, _board_size()).has_point(cell):
			cursor = cell
			toggle(cell)
		accept_event()
		return
	var key: InputEventKey = event as InputEventKey
	if key == null or not key.pressed:
		return
	var moves: Dictionary = {
		KEY_UP: Vector2i.UP, KEY_DOWN: Vector2i.DOWN, KEY_LEFT: Vector2i.LEFT, KEY_RIGHT: Vector2i.RIGHT,
	}
	if moves.has(key.keycode):
		var delta: Vector2i = moves[key.keycode]
		cursor = (cursor + delta).clamp(Vector2i.ZERO, _board_size() - Vector2i.ONE)
		queue_redraw()
		accept_event()
	elif key.keycode == KEY_SPACE and not key.echo:
		toggle(cursor)
		accept_event()


func _cell_rect(cell: Vector2i) -> Rect2:
	return Rect2(Vector2(cell) * CELL, Vector2(CELL, CELL)).grow(-1.0)


func _draw() -> void:
	var board_size: Vector2i = _board_size()
	draw_rect(Rect2(Vector2.ZERO, Vector2(board_size) * CELL), SFTheme.BG)
	for y: int in range(board_size.y):
		for x: int in range(board_size.x):
			draw_rect(_cell_rect(Vector2i(x, y)), Color(SFTheme.ACCENT_DIM, 0.2))
	for item: Variant in obstacles():
		var rect: Rect2 = _cell_rect(FreeDevConfig.to_cell(item))
		draw_rect(rect, Color(SFTheme.ERROR, 0.7))
		draw_line(rect.position, rect.end, SFTheme.BG, 1.5)
	var board: Dictionary = config.get("board", {})
	var head: Vector2i = FreeDevConfig.to_cell(board.get("initial_head"))
	for i: int in range(int(board.get("initial_length", 3))):
		draw_rect(_cell_rect(head - Vector2i(i, 0)), SFTheme.ACCENT if i == 0 else SFTheme.ACCENT_DIM)
	var drones: Array = config.get("drones", [])
	for drone: Dictionary in drones:
		draw_circle(_cell_rect(FreeDevConfig.to_cell(drone["pos"])).get_center(), CELL * 0.38, SFTheme.WARN)
	if has_focus():
		draw_rect(_cell_rect(cursor), SFTheme.TEXT, false, 2.0)
