class_name SFTheme
extends RefCounted
## SF・近未来の UI テーマ。色はここだけで定義する。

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


## コード用の等幅フォント。OS にあるものを順に探す（日本語は OS のフォントで補う）。
static func code_font() -> Font:
	var font := SystemFont.new()
	font.font_names = PackedStringArray(["Consolas", "Cascadia Mono", "DejaVu Sans Mono", "Menlo", "monospace"])
	return font


static func box(bg: Color, border: Color, width: int = 1) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.border_color = border
	sb.set_border_width_all(width)
	sb.set_corner_radius_all(2)
	sb.set_content_margin_all(12)
	return sb


static func build() -> Theme:
	var t := Theme.new()
	t.default_font_size = 18

	t.set_color("font_color", "Label", TEXT)

	t.set_stylebox("normal", "Button", box(PANEL, ACCENT_DIM))
	t.set_stylebox("hover", "Button", box(Color(ACCENT, 0.12), ACCENT))
	t.set_stylebox("pressed", "Button", box(Color(ACCENT, 0.25), ACCENT, 2))
	t.set_stylebox("disabled", "Button", box(PANEL, Color(MUTED, 0.4)))
	t.set_stylebox("focus", "Button", box(Color(0, 0, 0, 0), ACCENT, 2))
	t.set_color("font_color", "Button", TEXT)
	t.set_color("font_hover_color", "Button", ACCENT)
	t.set_color("font_pressed_color", "Button", ACCENT)
	t.set_color("font_focus_color", "Button", TEXT)
	t.set_color("font_disabled_color", "Button", MUTED)

	t.set_stylebox("panel", "PanelContainer", box(Color(PANEL, 0.85), ACCENT_DIM))

	for type_name in ["TextEdit", "CodeEdit"]:
		t.set_stylebox("normal", type_name, box(Color(BG, 0.92), ACCENT_DIM))
		t.set_stylebox("focus", type_name, box(Color(0, 0, 0, 0), ACCENT, 1))
		t.set_stylebox("read_only", type_name, box(Color(BG, 0.92), Color(ACCENT_DIM, 0.6)))
		t.set_color("font_color", type_name, TEXT)
		t.set_color("font_readonly_color", type_name, TEXT)
		t.set_color("caret_color", type_name, ACCENT)
		t.set_color("selection_color", type_name, Color(ACCENT, 0.25))
		t.set_color("current_line_color", type_name, Color(ACCENT, 0.06))
		t.set_color("word_highlighted_color", type_name, Color(ACCENT, 0.12))
	t.set_color("line_number_color", "CodeEdit", MUTED)
	t.set_color("completion_background_color", "CodeEdit", PANEL)
	t.set_color("completion_selected_color", "CodeEdit", Color(ACCENT, 0.2))
	t.set_color("completion_existing_color", "CodeEdit", Color(ACCENT, 0.12))
	t.set_color("default_color", "RichTextLabel", TEXT)
	return t
