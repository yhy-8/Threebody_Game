extends Control
## 初始菜单 — AAA 实时 3D 三体英雄封面标题画面

const UIStyleKitScript = preload("res://scripts/ui/ui_style_kit.gd")

@onready var start_button: Button = %StartGameBtn
@onready var settings_button: Button = %SettingsBtn
@onready var quit_button: Button = %QuitBtn


func _ready() -> void:
	EventBus.screen_changed.emit("initial_menu")
	_apply_cover_button_styles()
	start_button.pressed.connect(_on_start_pressed)
	settings_button.pressed.connect(_on_settings_pressed)
	quit_button.pressed.connect(_on_quit_pressed)


func _apply_cover_button_styles() -> void:
	_style_menu_button(start_button, Color(0.36, 0.80, 1.0), 0.24, 4)
	_style_menu_button(settings_button, Color(0.76, 0.82, 0.94), 0.12, 2)
	_style_menu_button(quit_button, Color(0.92, 0.46, 0.42), 0.10, 2)


func _style_menu_button(p_btn: Button, p_accent: Color, p_alpha: float, p_left_bar: int) -> void:
	var n := StyleBoxFlat.new()
	n.bg_color = Color(0.035, 0.062, 0.115, 0.82).lerp(Color(p_accent.r, p_accent.g, p_accent.b, 0.88), p_alpha)
	n.border_color = Color(p_accent.r, p_accent.g, p_accent.b, 0.65)
	n.border_width_left = p_left_bar
	n.border_width_top = 1
	n.border_width_right = 1
	n.border_width_bottom = 1
	n.set_corner_radius_all(8)
	n.content_margin_left = 20.0
	n.content_margin_right = 20.0
	n.content_margin_top = 12.0
	n.content_margin_bottom = 12.0

	var h := n.duplicate() as StyleBoxFlat
	h.bg_color = Color(0.06, 0.11, 0.20, 0.92).lerp(Color(p_accent.r, p_accent.g, p_accent.b, 0.94), minf(0.45, p_alpha + 0.16))
	h.border_color = p_accent.lightened(0.22)
	h.border_width_left = p_left_bar + 2

	p_btn.add_theme_stylebox_override("normal", n)
	p_btn.add_theme_stylebox_override("hover", h)
	p_btn.add_theme_stylebox_override("focus", h)
	p_btn.add_theme_stylebox_override("pressed", h)
	p_btn.add_theme_color_override("font_color", Color(0.95, 0.98, 1.0))


func _on_start_pressed() -> void:
	get_tree().change_scene_to_file("res://scenes/main_menu/start_game_menu.tscn")


func _on_settings_pressed() -> void:
	GameState.settings_return_scene = "res://scenes/main_menu/initial_menu.tscn"
	get_tree().change_scene_to_file("res://scenes/main_menu/settings_screen.tscn")


func _on_quit_pressed() -> void:
	get_tree().quit()
