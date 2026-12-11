extends Control
## 设置界面 — 游戏 / 显示 / 音频 / 控制

const UIStyleKitScript = preload("res://scripts/ui/ui_style_kit.gd")

enum Tab { GAME, DISPLAY, AUDIO, CONTROLS }

var current_tab: Tab = Tab.GAME

var time_scale_val: float = 1.0
var auto_save_interval_days: int = 100
var tutorial_hints: bool = true
var show_notifications: bool = true
var auto_pause_critical: bool = true
var developer_mode: bool = false
var fullscreen: bool = false
var vsync: bool = true
var quality_level: int = 2
var show_fps: bool = false
var master_volume: float = 0.8
var music_volume: float = 0.7
var sfx_volume: float = 0.9
var mouse_sensitivity: float = 1.0

@onready var tab_game_btn: Button = %TabGameBtn
@onready var tab_display_btn: Button = %TabDisplayBtn
@onready var tab_audio_btn: Button = %TabAudioBtn
@onready var tab_controls_btn: Button = %TabControlsBtn
@onready var tab_content: Control = %TabContent
@onready var apply_btn: Button = %ApplyBtn


func _ready() -> void:
	EventBus.screen_changed.emit("settings")
	tab_game_btn.pressed.connect(func(): _switch_tab(Tab.GAME))
	tab_display_btn.pressed.connect(func(): _switch_tab(Tab.DISPLAY))
	tab_audio_btn.pressed.connect(func(): _switch_tab(Tab.AUDIO))
	tab_controls_btn.pressed.connect(func(): _switch_tab(Tab.CONTROLS))
	apply_btn.pressed.connect(_on_apply)
	%BackBtn.pressed.connect(_on_back)
	_load_settings()
	_switch_tab(Tab.GAME)


func _switch_tab(tab: Tab) -> void:
	current_tab = tab
	for child in tab_content.get_children():
		child.queue_free()
	match tab:
		Tab.GAME: _build_game_tab()
		Tab.DISPLAY: _build_display_tab()
		Tab.AUDIO: _build_audio_tab()
		Tab.CONTROLS: _build_controls_tab()
	for btn in [tab_game_btn, tab_display_btn, tab_audio_btn, tab_controls_btn]:
		btn.flat = true
		UIStyleKitScript.clear_button_accent(btn)
	match current_tab:
		Tab.GAME:
			tab_game_btn.flat = false
			UIStyleKitScript.apply_button_accent(tab_game_btn, UIStyleKitScript.COLOR_CYAN, 0.28, 14.0, 8.0)
		Tab.DISPLAY:
			tab_display_btn.flat = false
			UIStyleKitScript.apply_button_accent(tab_display_btn, UIStyleKitScript.COLOR_CYAN, 0.28, 14.0, 8.0)
		Tab.AUDIO:
			tab_audio_btn.flat = false
			UIStyleKitScript.apply_button_accent(tab_audio_btn, UIStyleKitScript.COLOR_CYAN, 0.28, 14.0, 8.0)
		Tab.CONTROLS:
			tab_controls_btn.flat = false
			UIStyleKitScript.apply_button_accent(tab_controls_btn, UIStyleKitScript.COLOR_CYAN, 0.28, 14.0, 8.0)


func _make_slider(label: String, min_v: float, max_v: float, value: float, decimals: int, suffix: String, callback: Callable) -> HBoxContainer:
	var hbox := HBoxContainer.new()
	hbox.custom_minimum_size = Vector2(0, 52)
	hbox.add_theme_constant_override("separation", 16)
	var lbl := Label.new()
	lbl.text = label
	lbl.custom_minimum_size = Vector2(220, 0)
	lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	lbl.add_theme_font_size_override("font_size", 17)
	hbox.add_child(lbl)
	var slider := HSlider.new()
	slider.min_value = min_v
	slider.max_value = max_v
	slider.value = value
	slider.step = pow(0.1, decimals)
	slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	slider.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	slider.value_changed.connect(func(v: float): callback.call(v))
	hbox.add_child(slider)
	var val_lbl := Label.new()
	val_lbl.custom_minimum_size = Vector2(90, 0)
	val_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	val_lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	val_lbl.add_theme_font_size_override("font_size", 17)
	var fmt := "%." + str(decimals) + "f%s"
	val_lbl.text = fmt % [value, suffix]
	slider.value_changed.connect(func(v: float): val_lbl.text = fmt % [v, suffix])
	hbox.add_child(val_lbl)
	return hbox


func _make_checkbox(label: String, checked: bool, callback: Callable) -> CheckBox:
	var cb := CheckBox.new()
	cb.text = label
	cb.button_pressed = checked
	cb.custom_minimum_size = Vector2(0, 48)
	cb.add_theme_font_size_override("font_size", 17)
	cb.toggled.connect(func(v: bool): callback.call(v))
	return cb


func _build_game_tab() -> void:
	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 12)
	vbox.add_child(_make_slider("默认时间倍率", 1.0, 8.0, time_scale_val, 0, "x", func(v): time_scale_val = v))
	var autosave_row := HBoxContainer.new()
	autosave_row.custom_minimum_size = Vector2(0, 52)
	autosave_row.add_theme_constant_override("separation", 16)
	var lbl := Label.new()
	lbl.text = "自动存档间隔（天）"
	lbl.custom_minimum_size = Vector2(220, 0)
	lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	lbl.add_theme_font_size_override("font_size", 17)
	autosave_row.add_child(lbl)
	var spin := SpinBox.new()
	spin.min_value = 0
	spin.max_value = 2000
	spin.step = 20
	spin.value = auto_save_interval_days
	spin.custom_minimum_size = Vector2(150, 42)
	spin.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	spin.value_changed.connect(func(v: float): auto_save_interval_days = int(v))
	autosave_row.add_child(spin)
	vbox.add_child(autosave_row)
	vbox.add_child(_make_checkbox("显示教学与阶段目标提示", tutorial_hints, func(v): tutorial_hints = v))
	vbox.add_child(_make_checkbox("显示通知消息", show_notifications, func(v): show_notifications = v))
	vbox.add_child(_make_checkbox("重大事件与乱纪元降临时自动暂停", auto_pause_critical, func(v): auto_pause_critical = v))
	vbox.add_child(_make_checkbox("开发者模式（解锁全部调试入口）", developer_mode, func(v): developer_mode = v))
	tab_content.add_child(vbox)


func _build_display_tab() -> void:
	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 10)
	vbox.add_child(_make_checkbox("全屏显示", fullscreen, func(v): fullscreen = v))
	vbox.add_child(_make_checkbox("垂直同步 (VSync)", vsync, func(v): vsync = v))
	vbox.add_child(_make_checkbox("显示帧率", show_fps, func(v): show_fps = v))
	tab_content.add_child(vbox)


func _build_audio_tab() -> void:
	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 10)
	vbox.add_child(_make_slider("主音量", 0.0, 1.0, master_volume, 2, "", func(v): master_volume = v))
	vbox.add_child(_make_slider("音乐音量", 0.0, 1.0, music_volume, 2, "", func(v): music_volume = v))
	vbox.add_child(_make_slider("音效音量", 0.0, 1.0, sfx_volume, 2, "", func(v): sfx_volume = v))
	tab_content.add_child(vbox)


func _build_controls_tab() -> void:
	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 10)
	vbox.add_child(_make_slider("鼠标拖拽灵敏度", 0.3, 2.5, mouse_sensitivity, 1, "x", func(v): mouse_sensitivity = v))
	var hint := Label.new()
	hint.text = "快捷键：空格 暂停 · +/- 倍率 · 1~7 建造类别 · Z 脱水 · T 科技 · M 星图 · L 编年史 · V 疆域 · F 首都 · Esc 取消/菜单"
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	hint.add_theme_font_size_override("font_size", 16)
	hint.add_theme_color_override("font_color", UIStyleKitScript.COLOR_MUTED)
	vbox.add_child(hint)
	tab_content.add_child(vbox)


func _load_settings() -> void:
	if not FileAccess.file_exists(GameState.SETTINGS_PATH):
		return
	var parsed = JSON.parse_string(FileAccess.get_file_as_string(GameState.SETTINGS_PATH))
	if not parsed is Dictionary:
		return
	time_scale_val = clampf(float(parsed.get("time_scale", 1.0)), 1.0, 8.0)
	auto_save_interval_days = int(parsed.get("auto_save_interval_days", 100))
	tutorial_hints = bool(parsed.get("tutorial_hints", true))
	show_notifications = bool(parsed.get("show_notifications", true))
	auto_pause_critical = bool(parsed.get("auto_pause_critical", true))
	developer_mode = bool(parsed.get("developer_mode", false))
	fullscreen = bool(parsed.get("fullscreen", false))
	vsync = bool(parsed.get("vsync", true))
	quality_level = int(parsed.get("quality_level", 2))
	show_fps = bool(parsed.get("show_fps", false))
	master_volume = float(parsed.get("master_volume", 0.8))
	music_volume = float(parsed.get("music_volume", 0.7))
	sfx_volume = float(parsed.get("sfx_volume", 0.9))
	mouse_sensitivity = float(parsed.get("mouse_sensitivity", 1.0))


func _save_settings() -> bool:
	var data := {
		"time_scale": time_scale_val,
		"auto_save_interval_days": auto_save_interval_days,
		"tutorial_hints": tutorial_hints,
		"show_notifications": show_notifications,
		"auto_pause_critical": auto_pause_critical,
		"developer_mode": developer_mode,
		"fullscreen": fullscreen,
		"vsync": vsync,
		"quality_level": quality_level,
		"show_fps": show_fps,
		"master_volume": master_volume,
		"music_volume": music_volume,
		"sfx_volume": sfx_volume,
		"mouse_sensitivity": mouse_sensitivity,
	}
	var file := FileAccess.open(GameState.SETTINGS_PATH, FileAccess.WRITE)
	if file == null:
		return false
	file.store_string(JSON.stringify(data, "\t"))
	file.flush()
	var ok := file.get_error() == OK
	file.close()
	return ok


func _on_apply() -> void:
	var saved := _save_settings()
	GameState.set_developer_mode(developer_mode)
	get_window().mode = Window.MODE_FULLSCREEN if fullscreen else Window.MODE_WINDOWED
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_ENABLED if vsync else DisplayServer.VSYNC_DISABLED)
	if saved:
		GameState.reload_runtime_settings()
		apply_btn.text = "已应用并保存"
	else:
		apply_btn.text = "保存失败"


func _on_back() -> void:
	get_tree().change_scene_to_file(GameState.settings_return_scene)
