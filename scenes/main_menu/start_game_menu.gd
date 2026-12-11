extends Control
## 开始游戏菜单 — 新建宇宙（含异步轨道生存窗口推演进度）/ 继续游戏 / 加载存档

enum State { MAIN, NAMING, DIFFICULTY, OPTIONS, GENERATING }

const DIFFICULTY_CONFIG_PATH := "res://resources/configs/scenario_difficulties.tres"

var state: State = State.MAIN
var message_timer: float = 0.0
var _pending_universe_name: String = ""
var _pending_seed: int = 0
var _difficulty_config
var _difficulty_ids: Array[StringName] = []
var _pending_scenario_snapshot: Dictionary = {}
var _gen_panel: PanelContainer
var _gen_bar: ProgressBar
var _gen_label: Label

@onready var main_vbox: VBoxContainer = %MainVBox
@onready var naming_container: Control = %NamingContainer
@onready var difficulty_container: Control = %DifficultyContainer
@onready var guidance_container: Control = %GuidanceContainer
@onready var name_input: LineEdit = %NameInput
@onready var message_label: Label = %MessageLabel
@onready var save_browser: Control = %SaveBrowser


func _ready() -> void:
	EventBus.screen_changed.emit("start_game_menu")
	_setup_main_buttons()
	%ConfirmNameBtn.pressed.connect(_on_confirm_name)
	%CancelNameBtn.pressed.connect(_on_cancel_name)
	%RandomSeedBtn.pressed.connect(func(): %SeedInput.text = str(GameState.generate_random_seed()))
	%DifficultyOption.item_selected.connect(_on_difficulty_selected)
	%ConfirmDifficultyBtn.pressed.connect(_on_confirm_difficulty)
	%BackToNameBtn.pressed.connect(_on_back_to_naming)
	%ConfirmGuidanceBtn.pressed.connect(_on_confirm_options)
	%BackToDifficultyBtn.pressed.connect(_on_back_to_difficulty)

	# 简化为“显示教学提示”二态开关
	%GuidanceOption.clear()
	%GuidanceOption.add_item("开启教学提示（推荐）", 1)
	%GuidanceOption.add_item("关闭教学提示", 0)
	%GuidanceOption.select(0 if _default_tutorial_hints() else 1)

	save_browser.close_requested.connect(_on_browser_closed)
	save_browser.save_selected.connect(_do_load_game)
	GameState.generation_progress.connect(_on_generation_progress)
	GameState.generation_finished.connect(_on_generation_finished)
	_build_generating_panel()
	_load_difficulty_config()
	_refresh_ui()


func _build_generating_panel() -> void:
	_gen_panel = PanelContainer.new()
	_gen_panel.set_anchors_preset(Control.PRESET_CENTER)
	_gen_panel.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_gen_panel.grow_vertical = Control.GROW_DIRECTION_BOTH
	_gen_panel.custom_minimum_size = Vector2(560, 0)
	_gen_panel.visible = false
	var pad := MarginContainer.new()
	pad.add_theme_constant_override("margin_left", 24)
	pad.add_theme_constant_override("margin_right", 24)
	pad.add_theme_constant_override("margin_top", 20)
	pad.add_theme_constant_override("margin_bottom", 20)
	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 16)
	_gen_label = Label.new()
	_gen_label.text = "正在按宇宙种子推演三体轨道初始态（保护期衔接纯四体）……"
	_gen_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_gen_label.add_theme_font_size_override("font_size", 18)
	vb.add_child(_gen_label)
	_gen_bar = ProgressBar.new()
	_gen_bar.max_value = 100.0
	_gen_bar.custom_minimum_size = Vector2(0, 30)
	_gen_bar.add_theme_font_size_override("font_size", 15)
	vb.add_child(_gen_bar)
	pad.add_child(vb)
	_gen_panel.add_child(pad)
	add_child(_gen_panel)


func _input(event: InputEvent) -> void:
	if not visible or not is_inside_tree() or save_browser.visible or state == State.GENERATING:
		return
	if event is InputEventKey and event.pressed:
		match state:
			State.NAMING:
				if event.keycode == KEY_ENTER or event.keycode == KEY_KP_ENTER:
					_on_confirm_name()
				elif event.keycode == KEY_ESCAPE:
					_on_cancel_name()
			State.DIFFICULTY:
				if event.keycode == KEY_ENTER or event.keycode == KEY_KP_ENTER:
					_on_confirm_difficulty()
				elif event.keycode == KEY_ESCAPE:
					_on_back_to_naming()
			State.OPTIONS:
				if event.keycode == KEY_ENTER or event.keycode == KEY_KP_ENTER:
					_on_confirm_options()
				elif event.keycode == KEY_ESCAPE:
					_on_back_to_difficulty()
			State.MAIN:
				if event.keycode == KEY_ESCAPE:
					_on_back_to_initial()


func _process(dt: float) -> void:
	if message_timer > 0.0:
		message_timer -= dt
		if message_timer <= 0.0:
			message_label.visible = false


func _setup_main_buttons() -> void:
	for child in main_vbox.get_children():
		if child is Button:
			match child.name:
				"NewGameBtn": child.pressed.connect(_on_new_game)
				"ContinueBtn": child.pressed.connect(_on_continue_game)
				"LoadBtn": child.pressed.connect(_on_load_game)
				"BackBtn": child.pressed.connect(_on_back_to_initial)


func _on_new_game() -> void:
	if _difficulty_config == null:
		_show_message("场景难度配置不可用", Color(1.0, 0.39, 0.39))
		return
	state = State.NAMING
	name_input.text = ""
	%SeedInput.text = str(GameState.generate_random_seed())
	name_input.grab_focus()
	_refresh_ui()


func _on_continue_game() -> void:
	var latest := SaveManager.find_latest_save()
	if latest != null:
		_do_load_game(latest.filepath)
	else:
		_show_message("没有可用的当前版本存档", Color(1.0, 0.59, 0.39))


func _on_load_game() -> void:
	main_vbox.visible = false
	naming_container.visible = false
	difficulty_container.visible = false
	guidance_container.visible = false
	save_browser.open_browser()


func _on_browser_closed() -> void:
	state = State.MAIN
	_refresh_ui()


func _on_back_to_initial() -> void:
	if state != State.MAIN:
		state = State.MAIN
		_refresh_ui()
	else:
		get_tree().change_scene_to_file("res://scenes/main_menu/initial_menu.tscn")


func _on_confirm_name() -> void:
	var uname := name_input.text.strip_edges()
	if uname.is_empty():
		_show_message("请输入宇宙名称", Color(1.0, 0.59, 0.39))
		return
	if SaveManager.universe_exists(uname):
		_show_message("宇宙名称已存在，请重新命名", Color(1.0, 0.39, 0.39))
		return
	_pending_universe_name = uname
	_pending_seed = GameState.parse_seed_input(%SeedInput.text)
	state = State.DIFFICULTY
	_refresh_ui()


func _on_cancel_name() -> void:
	state = State.MAIN
	_refresh_ui()


func _on_back_to_naming() -> void:
	state = State.NAMING
	_refresh_ui()
	name_input.grab_focus()


func _on_confirm_difficulty() -> void:
	if _difficulty_config == null or _difficulty_ids.is_empty():
		_show_message("场景难度配置不可用", Color(1.0, 0.39, 0.39))
		return
	var selected_index: int = %DifficultyOption.selected
	if selected_index < 0 or selected_index >= _difficulty_ids.size():
		_show_message("请选择难度", Color(1.0, 0.59, 0.39))
		return
	var difficulty_id := _difficulty_ids[selected_index]
	var custom_years := NAN
	if difficulty_id == &"custom":
		var text: String = %CustomYearsInput.text.strip_edges()
		if not text.is_valid_float():
			_show_message("请输入有效的自定义恒纪元年数", Color(1.0, 0.59, 0.39))
			return
		custom_years = text.to_float()
	var result: Dictionary = _difficulty_config.create_snapshot(difficulty_id, custom_years)
	if not result.get("success", false):
		_show_message("；".join(result.get("errors", PackedStringArray(["难度配置无效"]))), Color(1.0, 0.39, 0.39))
		return
	_pending_scenario_snapshot = result["snapshot"].duplicate(true)
	state = State.OPTIONS
	_refresh_ui()


func _on_back_to_difficulty() -> void:
	state = State.DIFFICULTY
	_refresh_ui()


func _on_confirm_options() -> void:
	if _pending_scenario_snapshot.is_empty():
		_show_message("场景快照不可用", Color(1.0, 0.39, 0.39))
		return
	var hints: bool = %GuidanceOption.get_item_id(%GuidanceOption.selected) == 1
	state = State.GENERATING
	_gen_bar.value = 5.0
	_refresh_ui()
	GameState.begin_universe_generation(_pending_universe_name, _pending_scenario_snapshot, {
		"tutorial_hints": hints,
		"seed": _pending_seed,
	})


func _on_generation_progress(p_fraction: float) -> void:
	if _gen_bar != null:
		_gen_bar.value = clampf(p_fraction * 100.0, 2.0, 100.0)


func _on_generation_finished(p_ok: bool) -> void:
	if state != State.GENERATING:
		return
	if not p_ok:
		state = State.MAIN
		_refresh_ui()
		_show_message("宇宙初始化失败", Color(1.0, 0.39, 0.39))
		return
	SaveManager.save_game(GameState, "初始存档", _pending_universe_name)
	get_tree().change_scene_to_file("res://scenes/game/main_screen.tscn")


func _do_load_game(filepath: String) -> void:
	if SaveManager.load_game(filepath):
		get_tree().change_scene_to_file("res://scenes/game/main_screen.tscn")
	else:
		_show_message("加载存档失败（可能为旧版格式）", Color(1.0, 0.39, 0.39))


func _show_message(text: String, color: Color) -> void:
	message_timer = 2.5
	message_label.text = text
	message_label.add_theme_color_override("font_color", color)
	message_label.visible = true


func _refresh_ui() -> void:
	main_vbox.visible = state == State.MAIN
	naming_container.visible = state == State.NAMING
	difficulty_container.visible = state == State.DIFFICULTY
	guidance_container.visible = state == State.OPTIONS
	_gen_panel.visible = state == State.GENERATING
	save_browser.visible = false


func _default_tutorial_hints() -> bool:
	if not FileAccess.file_exists(GameState.SETTINGS_PATH):
		return true
	var parsed = JSON.parse_string(FileAccess.get_file_as_string(GameState.SETTINGS_PATH))
	return bool(parsed.get("tutorial_hints", true)) if parsed is Dictionary else true


func _load_difficulty_config() -> void:
	_difficulty_config = load(DIFFICULTY_CONFIG_PATH)
	if _difficulty_config == null or not _difficulty_config.has_method("validate"):
		_difficulty_config = null
		return
	var errors: PackedStringArray = _difficulty_config.validate()
	if not errors.is_empty():
		push_error("场景难度配置无效：%s" % "; ".join(errors))
		_difficulty_config = null
		return
	%DifficultyOption.clear()
	_difficulty_ids.clear()
	var selected_index := 0
	for preset in _difficulty_config.get_selectable_presets():
		_difficulty_ids.append(preset.id)
		%DifficultyOption.add_item(preset.display_name)
		if preset.id == _difficulty_config.default_preset_id:
			selected_index = _difficulty_ids.size() - 1
	if _difficulty_config.custom_enabled:
		_difficulty_ids.append(&"custom")
		%DifficultyOption.add_item("%s（%.0f~%.0f 年）" % [
			_difficulty_config.custom_display_name,
			_difficulty_config.custom_min_years,
			_difficulty_config.custom_max_years,
		])
	%DifficultyOption.select(selected_index)
	_on_difficulty_selected(selected_index)


func _on_difficulty_selected(p_index: int) -> void:
	if _difficulty_config == null or p_index < 0 or p_index >= _difficulty_ids.size():
		return
	var did := _difficulty_ids[p_index]
	var is_custom := did == &"custom"
	%CustomYearsRow.visible = is_custom
	if is_custom:
		%DifficultyDescription.text = _difficulty_config.custom_description
	else:
		var preset = _difficulty_config.get_preset(did)
		%DifficultyDescription.text = preset.description if preset != null else ""
