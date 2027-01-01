class_name OnboardingPanel
extends Control
## 初回起動時の 3 枚の案内カードと、いつでも F1 で開ける操作一覧パネル。

signal closed(completed: bool)

const MODE_ONBOARDING := "onboarding"
const MODE_SHORTCUTS := "shortcuts"
const PAGE_COUNT := 3

const PAGES: Array = [
	{
		"title": "ようこそ Game Creator へ",
		"body": "プログラミングを学びながら、自分のコードでゲームやウェブサイトを作れる学習ゲームです。\n\n"
			+ "■ 学習の進め方\n"
			+ "1. コース画面からレッスンを開き、左の解説と課題を読みます。\n"
			+ "2. 真ん中のエディタにコードを書いて「実行」や「採点」で動かします。\n"
			+ "3. 課題に通ったら「理解度クイズ」で本当に分かったか確かめましょう。\n"
			+ "4. 課題と理解度クイズの両方に合格すると、レッスンクリアです。",
	},
	{
		"title": "エラーは学びのチャンス",
		"body": "エラーが出ても心配いりません。原因の読み方と直し方も大切な学びです。\n\n"
			+ "■ エラーが出たとき\n"
			+ "・エラーの種類・場所・意味が右下に表示され、該当行に印が付きます。\n"
			+ "・「ヒントを見る」で 1 つずつヒントを確認し、自分で直してみましょう。\n"
			+ "・ヒントをすべて見ると、詳しい原因と直し方を見られます。\n"
			+ "・直せたら「類似問題に挑戦」で理解を定着させましょう。\n\n"
			+ "※ 書いたコードや学習記録は、お使いの PC の中にだけ自動保存されます。",
	},
	{
		"title": "便利なキーボード操作",
		"body": "マウスだけでなく、キーボードだけでも快適に操作できます。\n\n"
			+ "・F5 / Ctrl+Enter ：コードを実行 ／ ゲームを開始\n"
			+ "・F6 ：ゲームの一時停止・再開 ／ ブラウザーで見る（ウェブ）\n"
			+ "・Shift+F5 ：ゲームを停止\n"
			+ "・Ctrl+S ：コードを保存\n"
			+ "・Ctrl+Space ：コード補完の候補を出す\n"
			+ "・Alt+T / Alt+E ：ツールバーとエディタを行き来する\n"
			+ "・Esc ：前の画面に戻る ／ パネルを閉じる\n"
			+ "・F1 ：いつでもこの操作一覧を開く\n"
			+ "・Alt+Enter ：全画面表示を切り替え\n\n"
			+ "文字の大きさや「動きを減らす」は、タイトル画面の「設定」から変えられます。",
	},
]

const SHORTCUTS_TEXT := (
	"■ 全体・画面移動\n"
	+ "  Tab / Shift+Tab   ：ボタンや入力欄を移動\n"
	+ "  Enter / Space     ：選んだボタンを押す\n"
	+ "  Esc               ：前の画面に戻る ／ パネルを閉じる\n"
	+ "  F1                ：この操作一覧を開く ／ 閉じる\n"
	+ "  Alt+Enter         ：全画面表示の切り替え\n\n"
	+ "■ コードエディタ\n"
	+ "  F5 / Ctrl+Enter   ：コードを実行 ／ ゲーム開始\n"
	+ "  F6                ：ブラウザーで見る（ウェブ）\n"
	+ "  Ctrl+S            ：コードを保存\n"
	+ "  Ctrl+Space        ：入力補完の候補を表示\n"
	+ "  Alt+T / Alt+E     ：ツールバーへ移動 ／ エディタへ戻る\n"
	+ "  Ctrl++ / Ctrl+-   ：コードの文字サイズを拡大・縮小\n"
	+ "  Ctrl+0            ：コードの文字サイズを 18 px に戻す\n\n"
	+ "■ ゲーム実行中\n"
	+ "  F6                ：一時停止 ／ 再開\n"
	+ "  Shift+F5          ：ゲームを停止\n"
	+ "  Alt+G             ：ゲーム盤面にフォーカスを移す\n"
	+ "  矢印キー / WASD   ：盤面フォーカス中に方向入力\n\n"
	+ "■ 理解度クイズ\n"
	+ "  1〜9 キー         ：選択肢を選ぶ\n"
	+ "  Ctrl+Enter        ：出力予想・並べ替えを判定する\n"
	+ "  Enter             ：正解後に次の問題へ進む"
)

var mode: String = MODE_ONBOARDING
var page_index: int = 0

var panel_container: PanelContainer = null
var title_label: Label = null
var page_indicator_label: Label = null
var body_label: RichTextLabel = null
var prev_button: Button = null
var next_button: Button = null
var skip_button: Button = null
var close_button: Button = null

var _built: bool = false
var _emitted_closed: bool = false


func setup(p_mode: String = MODE_ONBOARDING) -> void:
	mode = p_mode if p_mode in [MODE_ONBOARDING, MODE_SHORTCUTS] else MODE_ONBOARDING
	page_index = 0
	_emitted_closed = false
	_ensure_built()
	_render()


func apply_ui_scale(ui_scale: float) -> void:
	if title_label != null:
		title_label.add_theme_font_size_override("font_size", SFTheme.scaled_size(24, ui_scale))


func _ready() -> void:
	if _built:
		_update_panel_width()
		var vp: Viewport = get_viewport()
		if vp != null and not vp.size_changed.is_connected(_update_panel_width):
			vp.size_changed.connect(_update_panel_width)
		_focus_primary()


func _shortcut_input(event: InputEvent) -> void:
	if not visible:
		return
	var key: InputEventKey = event as InputEventKey
	if key == null or not key.pressed or key.echo:
		return
	var ctrl: bool = key.is_command_or_control_pressed()
	if key.keycode == KEY_F5 or (ctrl and key.keycode == KEY_S):
		_mark_input_handled()
		return
	if key.keycode == KEY_ESCAPE:
		close(false)
		_mark_input_handled()
		return
	if key.keycode == KEY_F1 and mode == MODE_SHORTCUTS:
		close(false)
		_mark_input_handled()


func next_page() -> void:
	if mode != MODE_ONBOARDING:
		close(true)
		return
	if page_index + 1 < PAGE_COUNT:
		page_index += 1
		_render()
		_focus_primary()
	else:
		close(true)


func prev_page() -> void:
	if mode != MODE_ONBOARDING or page_index <= 0:
		return
	page_index -= 1
	_render()
	_focus_primary()


func close(completed: bool = false) -> void:
	if _emitted_closed:
		return
	_emitted_closed = true
	closed.emit(completed)


func _ensure_built() -> void:
	if _built:
		return
	_built = true
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

	var shade := ColorRect.new()
	shade.color = Color(0.0, 0.0, 0.0, 0.65)
	shade.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(shade)

	var scroll := ScrollContainer.new()
	scroll.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	scroll.follow_focus = true
	add_child(scroll)

	var margin := MarginContainer.new()
	margin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	margin.size_flags_vertical = Control.SIZE_EXPAND_FILL
	for edge: String in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + edge, 24)
	scroll.add_child(margin)

	var center := CenterContainer.new()
	center.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	center.size_flags_vertical = Control.SIZE_EXPAND_FILL
	margin.add_child(center)

	panel_container = PanelContainer.new()
	panel_container.custom_minimum_size = Vector2(720, 0)
	panel_container.add_theme_stylebox_override("panel", SFTheme.box(Color(SFTheme.PANEL, 0.96), SFTheme.ACCENT))
	center.add_child(panel_container)

	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 14)
	panel_container.add_child(col)

	var header := HBoxContainer.new()
	header.add_theme_constant_override("separation", 12)
	col.add_child(header)

	title_label = Label.new()
	title_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	title_label.add_theme_font_size_override("font_size", 24)
	title_label.add_theme_color_override("font_color", SFTheme.ACCENT)
	header.add_child(title_label)

	page_indicator_label = Label.new()
	page_indicator_label.add_theme_color_override("font_color", SFTheme.MUTED)
	header.add_child(page_indicator_label)

	body_label = RichTextLabel.new()
	body_label.fit_content = true
	body_label.scroll_active = false
	body_label.selection_enabled = true
	body_label.custom_minimum_size = Vector2(0, 220)
	body_label.add_theme_stylebox_override("normal", SFTheme.box(Color(SFTheme.BG, 0.85), SFTheme.ACCENT_DIM))
	col.add_child(body_label)

	var footer := HFlowContainer.new()
	footer.add_theme_constant_override("h_separation", 10)
	footer.add_theme_constant_override("v_separation", 8)
	col.add_child(footer)

	skip_button = _make_button("スキップ（Esc）")
	skip_button.pressed.connect(func() -> void: close(false))
	footer.add_child(skip_button)

	prev_button = _make_button("前へ")
	prev_button.pressed.connect(prev_page)
	footer.add_child(prev_button)

	next_button = _make_button("次へ")
	next_button.pressed.connect(next_page)
	footer.add_child(next_button)

	close_button = _make_button("閉じる（Esc）")
	close_button.pressed.connect(func() -> void: close(false))
	footer.add_child(close_button)


func _render() -> void:
	if not _built:
		return
	body_label.clear()
	if mode == MODE_SHORTCUTS:
		title_label.text = "操作一覧（キーボードショートカット）"
		page_indicator_label.text = "F1 で表示 / 非表示"
		body_label.push_font(SFTheme.code_font())
		body_label.add_text(SHORTCUTS_TEXT)
		body_label.pop()
		skip_button.visible = false
		prev_button.visible = false
		next_button.visible = false
		close_button.visible = true
		return

	var idx: int = clampi(page_index, 0, PAGE_COUNT - 1)
	var page: Dictionary = PAGES[idx]
	title_label.text = str(page.get("title", ""))
	page_indicator_label.text = "%d / %d" % [idx + 1, PAGE_COUNT]
	var page_body: String = str(page.get("body", ""))
	if OS.has_feature("web"):
		page_body = page_body.replace("お使いの PC の中にだけ", "このブラウザーの中にだけ")
	body_label.add_text(page_body)

	skip_button.visible = true
	prev_button.visible = true
	prev_button.disabled = idx == 0
	next_button.visible = true
	next_button.text = "はじめる" if idx == PAGE_COUNT - 1 else "次へ"
	close_button.visible = false


func _focus_primary() -> void:
	if not is_inside_tree():
		return
	if mode == MODE_SHORTCUTS:
		close_button.grab_focus()
	else:
		next_button.grab_focus()


func _update_panel_width() -> void:
	if panel_container == null:
		return
	var vp: Viewport = get_viewport()
	if vp == null:
		return
	var vp_w: float = vp.get_visible_rect().size.x
	if vp_w > 0.0:
		panel_container.custom_minimum_size = Vector2(clampf(vp_w - 48.0, 320.0, 720.0), 0.0)


func _mark_input_handled() -> void:
	if not is_inside_tree():
		return
	var vp: Viewport = get_viewport()
	if vp != null:
		vp.set_input_as_handled()


static func _make_button(text: String) -> Button:
	var btn := Button.new()
	btn.text = text
	btn.custom_minimum_size = Vector2(120, 42)
	return btn
