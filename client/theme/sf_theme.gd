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
	return t
