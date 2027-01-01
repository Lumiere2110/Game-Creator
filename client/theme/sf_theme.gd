class_name SFTheme
extends RefCounted
## SF・近未来の UI テーマ。色はここだけで定義する。

## ブラウザーでは OS のフォントを使えないので、組み立てるときに入れる（.github/workflows/web.yml）。
const WEB_FONT_DIR := "res://web_fonts/"

const BG := Color("#05080f")
const PANEL := Color("#0b1220")
const ACCENT := Color("#2de2e6")
const ACCENT_DIM := Color("#1a6f7a")
const TEXT := Color("#d7f9ff")
const MUTED := Color("#6b8a99")
const WARN := Color("#ff9f43")

const ERROR := Color("#ff5c7a")
const SUCCESS := Color("#50fa7b")

# コードの色（シンタックスハイライト）
const CODE_KEYWORD := Color("#ff79c6")
const CODE_BUILTIN := Color("#8be9fd")
const CODE_FUNCTION := Color("#82aaff")
const CODE_STRING := Color("#f1fa8c")
const CODE_NUMBER := Color("#ffb86c")
const CODE_COMMENT := Color("#5f7d8c")
const CODE_SYMBOL := Color("#9ab8c4")


static func _web_font(file_name: String, weight: int) -> Font:
	var wght_tag: int = TextServerManager.get_primary_interface().name_to_tag("wght")
	var font := FontVariation.new()
	font.base_font = load(WEB_FONT_DIR + file_name)
	font.variation_opentype = {wght_tag: weight}  # 太さを変えられるフォントは、指定しないと一番細い字になる
	var fallbacks: Array[Font] = []
	if file_name != "ui.ttf":
		var ui_fb := FontVariation.new()
		ui_fb.base_font = load(WEB_FONT_DIR + "ui.ttf")
		ui_fb.variation_opentype = {wght_tag: 500}
		fallbacks.append(ui_fb)
	var symbols_font: Font = load(WEB_FONT_DIR + "symbols.ttf") as Font
	if symbols_font != null:
		fallbacks.append(symbols_font)  # コード用のフォントにない「：」や、日本語のフォントにない ✗ を補う
	font.fallbacks = fallbacks
	return font


## コード用の等幅フォント。OS にあるものを順に探す（日本語は OS のフォントで補う）。
static func code_font() -> Font:
	if OS.has_feature("web"):
		return _web_font("code.ttf", 400)
	var font := SystemFont.new()
	font.font_names = PackedStringArray(["Consolas", "Cascadia Mono", "DejaVu Sans Mono", "Menlo", "monospace"])
	return font


## 画面の文字用のフォント。日本語の字形で出るものを順に探す。
## 指定しないと、OS によっては「、」「。」や漢字が中国語の字形になる。
static func ui_font() -> Font:
	if OS.has_feature("web"):
		return _web_font("ui.ttf", 500)
	var font := SystemFont.new()
	font.font_names = PackedStringArray([
		"Yu Gothic UI", "Meiryo UI", "Meiryo", "Hiragino Sans", "Noto Sans CJK JP", "Noto Sans JP", "IPAexGothic"])
	font.font_weight = 500
	return font


## チェック欄の印。標準の絵は暗い背景で見えないので、枠を描いて作る。
static func check_icon(checked: bool, size: int, color: Color) -> Texture2D:
	var image: Image = Image.create_empty(size, size, false, Image.FORMAT_RGBA8)
	for y: int in range(size):
		for x: int in range(size):
			var edge: int = mini(mini(x, y), mini(size - 1 - x, size - 1 - y))
			if edge < 2 or (checked and edge >= 5):
				image.set_pixel(x, y, color)
	return ImageTexture.create_from_image(image)


## UI 文字倍率（0.9〜1.4）を適用したフォントサイズを返す。
static func scaled_size(base_size: int, ui_scale: float = 1.0) -> int:
	return maxi(11, int(round(float(base_size) * clampf(ui_scale, 0.9, 1.4))))


static func box(bg: Color, border: Color, width: int = 1, margin: int = 12) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.border_color = border
	sb.set_border_width_all(width)
	sb.set_corner_radius_all(2)
	sb.set_content_margin_all(margin)
	return sb


static func focus_box() -> StyleBoxFlat:
	return box(Color(0.0, 0.0, 0.0, 0.0), ACCENT, 2, 10)


static func _bar_box(bg: Color, border: Color, thickness: int = 6) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.border_color = border
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(3)
	sb.content_margin_left = float(thickness)
	sb.content_margin_right = float(thickness)
	sb.content_margin_top = float(thickness)
	sb.content_margin_bottom = float(thickness)
	return sb


static func build(ui_scale: float = 1.0) -> Theme:
	var t := Theme.new()
	var scale: float = clampf(ui_scale, 0.9, 1.4)
	t.default_font = ui_font()
	t.default_font_size = scaled_size(18, scale)

	t.set_color("font_color", "Label", TEXT)

	# Button / OptionButton / CheckButton / CheckBox 共通スタイル
	var btn_normal: StyleBoxFlat = box(PANEL, ACCENT_DIM, 1, 10)
	var btn_hover: StyleBoxFlat = box(Color(ACCENT, 0.12), ACCENT, 1, 10)
	var btn_pressed: StyleBoxFlat = box(Color(ACCENT, 0.25), ACCENT, 2, 10)
	var btn_disabled: StyleBoxFlat = box(PANEL, Color(MUTED, 0.4), 1, 10)
	var btn_focus: StyleBoxFlat = focus_box()

	for btn_type: String in ["Button", "OptionButton", "CheckButton", "CheckBox"]:
		t.set_stylebox("normal", btn_type, btn_normal)
		t.set_stylebox("hover", btn_type, btn_hover)
		t.set_stylebox("pressed", btn_type, btn_pressed)
		t.set_stylebox("hover_pressed", btn_type, btn_pressed)
		t.set_stylebox("disabled", btn_type, btn_disabled)
		t.set_stylebox("focus", btn_type, btn_focus)
		t.set_color("font_color", btn_type, TEXT)
		t.set_color("font_hover_color", btn_type, ACCENT)
		t.set_color("font_pressed_color", btn_type, ACCENT)
		t.set_color("font_hover_pressed_color", btn_type, ACCENT)
		t.set_color("font_focus_color", btn_type, TEXT)
		t.set_color("font_disabled_color", btn_type, MUTED)

	var check_size: int = scaled_size(18, scale)
	t.set_icon("checked", "CheckBox", check_icon(true, check_size, ACCENT))
	t.set_icon("unchecked", "CheckBox", check_icon(false, check_size, MUTED))

	t.set_stylebox("panel", "PanelContainer", box(Color(PANEL, 0.85), ACCENT_DIM))

	# LineEdit（SpinBox の入力欄にも使われる）
	t.set_stylebox("normal", "LineEdit", box(Color(BG, 0.94), ACCENT_DIM, 1, 8))
	t.set_stylebox("focus", "LineEdit", box(Color(BG, 0.96), ACCENT, 2, 8))
	t.set_stylebox("read_only", "LineEdit", box(Color(BG, 0.90), Color(ACCENT_DIM, 0.6), 1, 8))
	t.set_color("font_color", "LineEdit", TEXT)
	t.set_color("font_uneditable_color", "LineEdit", MUTED)
	t.set_color("font_placeholder_color", "LineEdit", MUTED)
	t.set_color("caret_color", "LineEdit", ACCENT)
	t.set_color("selection_color", "LineEdit", Color(ACCENT, 0.25))

	# TextEdit / CodeEdit
	for type_name: String in ["TextEdit", "CodeEdit"]:
		t.set_stylebox("normal", type_name, box(Color(BG, 0.92), ACCENT_DIM))
		t.set_stylebox("focus", type_name, box(Color(0.0, 0.0, 0.0, 0.0), ACCENT, 2))
		t.set_stylebox("read_only", type_name, box(Color(BG, 0.92), Color(ACCENT_DIM, 0.6)))
		t.set_color("font_color", type_name, TEXT)
		t.set_color("font_readonly_color", type_name, TEXT)
		t.set_color("font_placeholder_color", type_name, MUTED)
		t.set_color("caret_color", type_name, ACCENT)
		t.set_color("selection_color", type_name, Color(ACCENT, 0.25))
		t.set_color("current_line_color", type_name, Color(ACCENT, 0.06))
		t.set_color("word_highlighted_color", type_name, Color(ACCENT, 0.12))
	t.set_color("line_number_color", "CodeEdit", MUTED)
	t.set_color("completion_background_color", "CodeEdit", PANEL)
	t.set_color("completion_selected_color", "CodeEdit", Color(ACCENT, 0.2))
	t.set_color("completion_existing_color", "CodeEdit", Color(ACCENT, 0.12))

	# RichTextLabel
	t.set_color("default_color", "RichTextLabel", TEXT)
	t.set_stylebox("focus", "RichTextLabel", focus_box())

	# HSlider
	var slider_track: StyleBoxFlat = _bar_box(Color(BG, 0.95), ACCENT_DIM, 4)
	var slider_fill: StyleBoxFlat = _bar_box(Color(ACCENT_DIM, 0.85), ACCENT, 4)
	var slider_fill_hi: StyleBoxFlat = _bar_box(Color(ACCENT, 0.85), ACCENT, 4)
	t.set_stylebox("slider", "HSlider", slider_track)
	t.set_stylebox("grabber_area", "HSlider", slider_fill)
	t.set_stylebox("grabber_area_highlight", "HSlider", slider_fill_hi)

	# PopupMenu（OptionButton の一覧）
	t.set_stylebox("panel", "PopupMenu", box(Color(PANEL, 0.97), ACCENT, 1, 6))
	t.set_stylebox("hover", "PopupMenu", box(Color(ACCENT, 0.2), ACCENT, 1, 6))
	t.set_color("font_color", "PopupMenu", TEXT)
	t.set_color("font_hover_color", "PopupMenu", ACCENT)
	t.set_color("font_disabled_color", "PopupMenu", MUTED)

	# VScrollBar / HScrollBar
	var scroll_bg: StyleBoxFlat = _bar_box(Color(BG, 0.8), Color(ACCENT_DIM, 0.4), 4)
	var grabber_normal: StyleBoxFlat = _bar_box(Color(ACCENT_DIM, 0.8), ACCENT_DIM, 4)
	var grabber_hi: StyleBoxFlat = _bar_box(Color(ACCENT, 0.85), ACCENT, 4)
	var grabber_pressed: StyleBoxFlat = _bar_box(ACCENT, ACCENT, 4)
	for bar_type: String in ["VScrollBar", "HScrollBar"]:
		t.set_stylebox("scroll", bar_type, scroll_bg)
		t.set_stylebox("scroll_focus", bar_type, scroll_bg)
		t.set_stylebox("grabber", bar_type, grabber_normal)
		t.set_stylebox("grabber_highlight", bar_type, grabber_hi)
		t.set_stylebox("grabber_pressed", bar_type, grabber_pressed)

	# Separator
	var hsep := StyleBoxLine.new()
	hsep.color = Color(ACCENT_DIM, 0.6)
	hsep.thickness = 1
	t.set_stylebox("separator", "HSeparator", hsep)
	var vsep := StyleBoxLine.new()
	vsep.color = Color(ACCENT_DIM, 0.6)
	vsep.thickness = 1
	vsep.vertical = true
	t.set_stylebox("separator", "VSeparator", vsep)

	# Tooltip
	t.set_stylebox("panel", "TooltipPanel", box(Color(PANEL, 0.96), ACCENT, 1, 8))
	t.set_color("font_color", "TooltipLabel", TEXT)
	t.set_font_size("font_size", "TooltipLabel", scaled_size(14, scale))

	return t
