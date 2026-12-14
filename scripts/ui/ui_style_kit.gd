class_name UIStyleKit
extends RefCounted
## Shared visual style helpers for the Three-Body observatory UI.

const COLOR_CYAN := Color(0.42, 0.82, 1.0, 1.0)
const COLOR_EMERALD := Color(0.36, 0.90, 0.62, 1.0)
const COLOR_AMBER := Color(1.0, 0.78, 0.34, 1.0)
const COLOR_CORAL := Color(1.0, 0.44, 0.42, 1.0)
const COLOR_MUTED := Color(0.60, 0.69, 0.84, 1.0)
const COLOR_TEXT := Color(0.88, 0.93, 1.0, 1.0)


static func make_card_style(p_accent: Color = Color(0.24, 0.39, 0.58, 0.80), p_bg: Color = Color(0.065, 0.10, 0.175, 0.92), p_left_bar: int = 3) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = p_bg
	style.border_color = p_accent
	style.border_width_left = maxi(1, p_left_bar)
	style.border_width_top = 1
	style.border_width_right = 1
	style.border_width_bottom = 1
	style.set_corner_radius_all(8)
	style.content_margin_left = 12.0
	style.content_margin_top = 8.0
	style.content_margin_right = 12.0
	style.content_margin_bottom = 8.0
	return style


static func make_pill_style(p_accent: Color, p_bg_alpha: float = 0.24) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = Color(p_accent.r, p_accent.g, p_accent.b, p_bg_alpha)
	style.border_color = Color(p_accent.r, p_accent.g, p_accent.b, 0.72)
	style.set_border_width_all(1)
	style.set_corner_radius_all(6)
	style.content_margin_left = 8.0
	style.content_margin_top = 3.0
	style.content_margin_right = 8.0
	style.content_margin_bottom = 3.0
	return style


static func make_bar_fill(p_color: Color) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = p_color
	style.set_corner_radius_all(4)
	return style


static func apply_button_accent(p_button: Button, p_accent: Color, p_fill_alpha: float = 0.20, p_pad_x: float = 12.0, p_pad_y: float = 6.0, p_font_size: int = 14) -> void:
	if p_font_size > 0:
		p_button.add_theme_font_size_override("font_size", p_font_size)
	var normal := StyleBoxFlat.new()
	normal.bg_color = Color(p_accent.r, p_accent.g, p_accent.b, p_fill_alpha)
	normal.border_color = Color(p_accent.r, p_accent.g, p_accent.b, 0.85)
	normal.set_border_width_all(1)
	normal.set_corner_radius_all(7)
	normal.content_margin_left = p_pad_x
	normal.content_margin_top = p_pad_y
	normal.content_margin_right = p_pad_x
	normal.content_margin_bottom = p_pad_y

	var hover := normal.duplicate() as StyleBoxFlat
	hover.bg_color = Color(p_accent.r, p_accent.g, p_accent.b, minf(0.42, p_fill_alpha + 0.14))
	hover.border_color = p_accent.lightened(0.2)

	p_button.add_theme_stylebox_override("normal", normal)
	p_button.add_theme_stylebox_override("hover", hover)
	p_button.add_theme_stylebox_override("pressed", hover)
	p_button.add_theme_stylebox_override("focus", hover)
	p_button.add_theme_color_override("font_color", Color(0.95, 0.98, 1.0))


static func clear_button_accent(p_button: Button) -> void:
	for style_name in ["normal", "hover", "pressed", "focus"]:
		if p_button.has_theme_stylebox_override(style_name):
			p_button.remove_theme_stylebox_override(style_name)
	if p_button.has_theme_color_override("font_color"):
		p_button.remove_theme_color_override("font_color")


static func apply_compact_button(p_button: Button, p_font_size: int = 14, p_pad_x: float = 9.0, p_pad_y: float = 4.0) -> void:
	p_button.add_theme_font_size_override("font_size", p_font_size)
	var normal := StyleBoxFlat.new()
	normal.bg_color = Color(0.085, 0.135, 0.235, 0.95)
	normal.border_color = Color(0.24, 0.41, 0.62, 0.85)
	normal.set_border_width_all(1)
	normal.set_corner_radius_all(6)
	normal.content_margin_left = p_pad_x
	normal.content_margin_top = p_pad_y
	normal.content_margin_right = p_pad_x
	normal.content_margin_bottom = p_pad_y

	var hover := normal.duplicate() as StyleBoxFlat
	hover.bg_color = Color(0.13, 0.22, 0.37, 0.98)
	hover.border_color = Color(0.42, 0.72, 0.96, 0.95)

	var pressed := normal.duplicate() as StyleBoxFlat
	pressed.bg_color = Color(0.16, 0.31, 0.50, 1.0)
	pressed.border_color = Color(0.55, 0.84, 1.0, 1.0)

	var disabled := normal.duplicate() as StyleBoxFlat
	disabled.bg_color = Color(0.06, 0.08, 0.13, 0.72)
	disabled.border_color = Color(0.16, 0.21, 0.31, 0.55)

	p_button.add_theme_stylebox_override("normal", normal)
	p_button.add_theme_stylebox_override("hover", hover)
	p_button.add_theme_stylebox_override("focus", hover)
	p_button.add_theme_stylebox_override("pressed", pressed)
	p_button.add_theme_stylebox_override("disabled", disabled)


static func make_badge(p_text: String, p_accent: Color, p_font_size: int = 14) -> PanelContainer:
	var panel := PanelContainer.new()
	panel.add_theme_stylebox_override("panel", make_pill_style(p_accent, 0.22))
	var label := Label.new()
	label.text = p_text
	label.add_theme_font_size_override("font_size", p_font_size)
	label.add_theme_color_override("font_color", p_accent.lightened(0.25))
	panel.add_child(label)
	return panel


static func make_section_header(p_text: String, p_color: Color = COLOR_CYAN) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	var accent := ColorRect.new()
	accent.custom_minimum_size = Vector2(4.0, 20.0)
	accent.color = p_color
	accent.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(accent)
	var label := Label.new()
	label.text = p_text
	label.add_theme_font_size_override("font_size", 17)
	label.add_theme_color_override("font_color", p_color.lightened(0.2))
	row.add_child(label)
	return row


static func set_progress_color(p_bar: ProgressBar, p_color: Color) -> void:
	p_bar.add_theme_stylebox_override("fill", make_bar_fill(p_color))
