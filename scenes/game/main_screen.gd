extends Control
## v2 主界面：全屏 3D 星球 + 戴森球计划式四角与底栏 HUD，平时总占屏面积 < 20%。

const UIStyleKitScript = preload("res://scripts/ui/ui_style_kit.gd")
const GameDataScript = preload("res://scripts/sim/game_data.gd")
const PlanetMapScript = preload("res://scripts/sim/planet_map.gd")
const SkyModelScript = preload("res://scripts/sim/sky_model.gd")
const ForecastBarScript = preload("res://scenes/game/hud/forecast_bar.gd")
const HudPanelsScript = preload("res://scenes/game/hud/hud_panels.gd")

var _globe: Control
var _hud: Control

# 顶栏控件
var _resource_bar: PanelContainer
var _resource_rows: VBoxContainer
var _sky_panel: PanelContainer
var _sky_stars_lbl: Label
var _sky_title_lbl: Label
var _sky_temp_lbl: Label
var _forecast_bar: Control
var _time_panel: PanelContainer
var _date_lbl: Label
var _rule_lbl: Label
var _pause_btn: Button
var _speed_btns: Dictionary = {}
var _dev_btn: Button

# 左侧：目标、消息、待决事件提醒
var _left_col: VBoxContainer
var _obj_panel: PanelContainer
var _obj_list: VBoxContainer
var _event_alert_btn: Button
var _msg_panel: PanelContainer
var _msg_list: VBoxContainer

# 右侧：上下文检视（仅选中建筑/遗迹/地貌或选址时显示）
var _inspector_panel: PanelContainer
var _inspector_vbox: VBoxContainer

# 底部左：人口与脱水
var _pop_panel: PanelContainer
var _pop_line1: Label
var _pop_line2: Label
var _dehydrate_btn: Button
var _dehydrate_popover: PanelContainer
var _dehydrate_slider: HSlider
var _dehydrate_info: Label
var _watcher_focus_btns: Dictionary = {}
var _wake_mode_btn: Button
var _human_comp_btn: Button
var _cycle_seal_btn: Button
var _priority_vbox: VBoxContainer

# 底部中：建造栏 + 放置提示
var _build_panel: PanelContainer
var _build_cats: HBoxContainer
var _build_cards: HBoxContainer
var _placement_banner: PanelContainer
var _placement_lbl: Label

# 底部右：快捷入口
var _dock_panel: PanelContainer
var _territory_btn: Button

# 开局选址横幅
var _found_panel: PanelContainer
var _found_info_lbl: Label
var _found_confirm_btn: Button
var _found_selected_site: int = -1

# 大覆盖层
var _tech_modal: Dictionary = {}
var _chronicle_modal: Dictionary = {}
var _event_modal: Dictionary = {}
var _victory_modal: Dictionary = {}
var _gameover_modal: Dictionary = {}
var _rebirth_modal: Dictionary = {}
var _dev_modal: Dictionary = {}
var _alert_border: ReferenceRect

# 交互状态
var _active_build_cat: String = "food"
var _placement_type: String = ""
var _selected_building_id: int = -1
var _selected_site_id: int = -1
var _territory_view_on: bool = false
var _last_territory_ver: int = -1
var _last_temp: float = 18.0
var _pulse_time: float = 0.0
var _build_signature: String = ""
var _event_popup_shown_id: String = ""


func _ready() -> void:
	EventBus.screen_changed.emit("main_screen")
	_globe = %GlobeView
	_hud = %HUDRoot

	if not GameState.game_started:
		GameState.new_game("演示宇宙", {}, {"skip_validation": true, "seed": 2026})

	_build_hud()
	_connect_signals()
	_globe.setup(GameState.planet)
	if not GameState.is_founded():
		var cands: Array[int] = GameState.get_start_candidates()
		_globe.set_highlight_sites(cands)
		if not cands.is_empty():
			_found_selected_site = cands[0]
			_globe.focus_site(_found_selected_site, true, 30.0)
		_globe.play_intro_zoom()
	else:
		_globe.focus_site(GameState.economy.founded_site, true, 24.0)
	_refresh_all()


func _process(p_delta: float) -> void:
	_pulse_time += p_delta
	if not GameState.game_started or GameState.sky == null:
		return
	_globe.set_sky(GameState.get_bodies_snapshot(), SkyModelScript.PLANET_INDEX, GameState.sky.get_rotation_deg())
	var climate: Dictionary = GameState.sky.get_climate()
	_globe.set_climate(climate)
	if GameState.economy != null:
		_globe.set_defenses(GameState.economy.get_defense_view(), climate)
	var sev := float(climate.get("severity", 0.0))
	if _alert_border != null:
		_alert_border.visible = sev > 1.0
		if sev > 1.0:
			_alert_border.border_color = Color(1.0, 0.24, 0.20, 0.35 + 0.35 * absf(sin(_pulse_time * 4.5)))
	# 脱水过渡期按钮琥珀色脉动
	if GameState.economy != null and _dehydrate_btn != null:
		var pop_tot := GameState.economy.get_total_population()
		var cur_r := GameState.economy.awake / maxf(1.0, pop_tot)
		var transitioning := absf(cur_r - GameState.economy.awake_target) > 0.02
		if transitioning:
			var glow := 0.25 + 0.25 * absf(sin(_pulse_time * 5.0))
			UIStyleKitScript.apply_button_accent(_dehydrate_btn, UIStyleKitScript.COLOR_AMBER, glow, 10.0, 5.0)
		elif GameState.economy.awake_target < 0.99:
			UIStyleKitScript.apply_button_accent(_dehydrate_btn, UIStyleKitScript.COLOR_AMBER, 0.24, 10.0, 5.0)
		else:
			UIStyleKitScript.apply_button_accent(_dehydrate_btn, UIStyleKitScript.COLOR_CYAN, 0.18, 10.0, 5.0)


func _connect_signals() -> void:
	GameState.state_updated.connect(_refresh_all)
	EventBus.sky_phase_changed.connect(func(p: String):
		if p == SkyModelScript.PHASE_CHAOTIC:
			_globe.trigger_shake(0.55)
	)
	EventBus.game_over.connect(func(_r: String): _refresh_endings())
	EventBus.cycle_reborn.connect(_on_cycle_reborn)
	EventBus.cosmic_cataclysm.connect(func(kind: String, _info: Dictionary):
		_globe.trigger_shake(0.95 if kind == "merger" else 0.50)
	)
	EventBus.star_system_jumped.connect(func(_idx: int, _seed: int):
		_globe.trigger_shake(0.65)
	)
	_globe.site_hovered.connect(_on_site_hovered)
	_globe.site_clicked.connect(_on_site_clicked)
	_globe.building_clicked.connect(_on_building_clicked)
	_globe.empty_clicked.connect(_on_empty_clicked)


func _unhandled_key_input(p_event: InputEvent) -> void:
	if not p_event is InputEventKey:
		return
	var ke := p_event as InputEventKey
	if not ke.pressed or ke.echo:
		return

	if ke.keycode == KEY_ESCAPE:
		if not _placement_type.is_empty():
			_cancel_placement()
			get_viewport().set_input_as_handled()
			return
		if _close_any_modal():
			get_viewport().set_input_as_handled()
			return
		if _dehydrate_popover.visible:
			_dehydrate_popover.visible = false
			get_viewport().set_input_as_handled()
			return
		return

	if not GameState.is_founded():
		return

	match ke.keycode:
		KEY_T:
			_toggle_modal(_tech_modal, _refresh_tech_modal)
			get_viewport().set_input_as_handled()
		KEY_L:
			_toggle_modal(_chronicle_modal, _refresh_chronicle_modal)
			get_viewport().set_input_as_handled()
		KEY_M:
			_open_starmap()
			get_viewport().set_input_as_handled()
		KEY_Z:
			_dehydrate_popover.visible = not _dehydrate_popover.visible
			_refresh_dehydrate_popover()
			call_deferred("_sync_hud_positions")
			get_viewport().set_input_as_handled()
		KEY_F:
			_globe.focus_site(GameState.economy.founded_site, false, 22.0)
			get_viewport().set_input_as_handled()
		KEY_V:
			_toggle_territory_view()
			get_viewport().set_input_as_handled()
		KEY_EQUAL, KEY_KP_ADD:
			GameState.step_speed(1)
			get_viewport().set_input_as_handled()
		KEY_MINUS, KEY_KP_SUBTRACT:
			GameState.step_speed(-1)
			get_viewport().set_input_as_handled()
		KEY_1, KEY_2, KEY_3, KEY_4, KEY_5, KEY_6, KEY_7:
			var idx := ke.keycode - KEY_1
			if idx >= 0 and idx < GameState.data.categories.size():
				_active_build_cat = str(GameState.data.categories[idx]["id"])
				_build_signature = ""
				_refresh_build_bar()
				get_viewport().set_input_as_handled()


# ── 构建 HUD（严格控制在四角和底栏） ───────────────

func _build_hud() -> void:
	# 浩劫红色脉冲告警边框
	_alert_border = ReferenceRect.new()
	_alert_border.set_anchors_preset(Control.PRESET_FULL_RECT)
	_alert_border.border_width = 5.0
	_alert_border.editor_only = false
	_alert_border.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_alert_border.visible = false
	_hud.add_child(_alert_border)

	# 1. 左上：资源条（自动分行，永不撞击居中天象仪）
	_resource_bar = _make_hud_card(Color(0.24, 0.44, 0.68, 0.85))
	_resource_bar.anchor_left = 0.0
	_resource_bar.anchor_top = 0.0
	_resource_bar.offset_left = 14
	_resource_bar.offset_top = 12
	_resource_rows = VBoxContainer.new()
	_resource_rows.add_theme_constant_override("separation", 4)
	_resource_bar.add_child(_resource_rows)
	_resource_bar.resized.connect(_sync_hud_positions)
	_hud.add_child(_resource_bar)

	# 2. 顶部居中：天象仪 + 预报条
	_sky_panel = _make_hud_card(Color(0.32, 0.62, 0.92, 0.9))
	_sky_panel.anchor_left = 0.5
	_sky_panel.anchor_right = 0.5
	_sky_panel.anchor_top = 0.0
	_sky_panel.offset_left = -250
	_sky_panel.offset_right = 250
	_sky_panel.offset_top = 10
	var sky_vb := VBoxContainer.new()
	sky_vb.add_theme_constant_override("separation", 5)
	_sky_panel.add_child(sky_vb)

	var sky_row := HBoxContainer.new()
	sky_row.add_theme_constant_override("separation", 10)
	_sky_stars_lbl = Label.new()
	_sky_stars_lbl.add_theme_font_size_override("font_size", 14)
	sky_row.add_child(_sky_stars_lbl)
	_sky_title_lbl = Label.new()
	_sky_title_lbl.add_theme_font_size_override("font_size", 15)
	_sky_title_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_sky_title_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	sky_row.add_child(_sky_title_lbl)
	_sky_temp_lbl = Label.new()
	_sky_temp_lbl.add_theme_font_size_override("font_size", 14)
	sky_row.add_child(_sky_temp_lbl)
	sky_vb.add_child(sky_row)

	_forecast_bar = ForecastBarScript.new()
	sky_vb.add_child(_forecast_bar)
	_hud.add_child(_sky_panel)

	# 3. 右上：日期、时间倍率与菜单
	_time_panel = _make_hud_card(Color(0.24, 0.44, 0.68, 0.85))
	_time_panel.anchor_left = 1.0
	_time_panel.anchor_right = 1.0
	_time_panel.anchor_top = 0.0
	_time_panel.offset_left = -364
	_time_panel.offset_right = -14
	_time_panel.offset_top = 12
	_time_panel.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	_time_panel.resized.connect(_sync_hud_positions)
	var tvb := VBoxContainer.new()
	tvb.add_theme_constant_override("separation", 5)
	_time_panel.add_child(tvb)

	var trow1 := HBoxContainer.new()
	trow1.add_theme_constant_override("separation", 8)
	_date_lbl = Label.new()
	_date_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_date_lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_date_lbl.add_theme_font_size_override("font_size", 15)
	trow1.add_child(_date_lbl)
	var menu_btn := Button.new()
	menu_btn.text = "☰ 菜单"
	UIStyleKitScript.apply_compact_button(menu_btn, 14, 10.0, 4.0)
	menu_btn.pressed.connect(_open_game_menu)
	trow1.add_child(menu_btn)
	_dev_btn = Button.new()
	_dev_btn.text = "DEV"
	_dev_btn.visible = false
	UIStyleKitScript.apply_compact_button(_dev_btn, 13, 8.0, 4.0)
	_dev_btn.pressed.connect(func(): _toggle_modal(_dev_modal, _refresh_dev_modal))
	trow1.add_child(_dev_btn)
	tvb.add_child(trow1)

	var trow2 := HBoxContainer.new()
	trow2.add_theme_constant_override("separation", 5)
	_pause_btn = Button.new()
	_pause_btn.text = "▶ 开始"
	_pause_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	UIStyleKitScript.apply_compact_button(_pause_btn, 14, 10.0, 4.0)
	_pause_btn.pressed.connect(func(): GameState.toggle_pause())
	trow2.add_child(_pause_btn)
	for sp in GameState.SPEED_OPTIONS:
		var sbtn := Button.new()
		sbtn.text = "%dx" % int(sp)
		UIStyleKitScript.apply_compact_button(sbtn, 14, 10.0, 4.0)
		sbtn.pressed.connect(func(): GameState.set_time_scale(sp))
		trow2.add_child(sbtn)
		_speed_btns[sp] = sbtn
	tvb.add_child(trow2)

	_rule_lbl = Label.new()
	_rule_lbl.add_theme_font_size_override("font_size", 13)
	_rule_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_rule_lbl.add_theme_color_override("font_color", UIStyleKitScript.COLOR_MUTED)
	tvb.add_child(_rule_lbl)
	_hud.add_child(_time_panel)

	# 4. 左侧：目标卡 + 待决事件按钮 + 简短消息
	_left_col = VBoxContainer.new()
	_left_col.anchor_left = 0.0
	_left_col.anchor_top = 0.0
	_left_col.offset_left = 14
	_left_col.offset_right = 294
	_left_col.offset_top = 74
	_left_col.custom_minimum_size = Vector2(280, 0)
	_left_col.add_theme_constant_override("separation", 8)
	_left_col.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hud.add_child(_left_col)

	_event_alert_btn = Button.new()
	_event_alert_btn.text = "⚠ 待决事件"
	_event_alert_btn.visible = false
	_event_alert_btn.add_theme_font_size_override("font_size", 14)
	UIStyleKitScript.apply_button_accent(_event_alert_btn, UIStyleKitScript.COLOR_AMBER, 0.30, 10.0, 6.0)
	_event_alert_btn.pressed.connect(_open_event_modal)
	_left_col.add_child(_event_alert_btn)

	_obj_panel = _make_hud_card(UIStyleKitScript.COLOR_EMERALD, 3)
	var ovb := VBoxContainer.new()
	ovb.add_theme_constant_override("separation", 5)
	var ohdr := Label.new()
	ohdr.text = "阶段目标"
	ohdr.add_theme_font_size_override("font_size", 15)
	ohdr.add_theme_color_override("font_color", UIStyleKitScript.COLOR_EMERALD)
	ovb.add_child(ohdr)
	_obj_list = VBoxContainer.new()
	_obj_list.add_theme_constant_override("separation", 5)
	ovb.add_child(_obj_list)
	_obj_panel.add_child(ovb)
	_left_col.add_child(_obj_panel)

	_msg_panel = _make_hud_card(Color(0.24, 0.38, 0.58, 0.72), 2)
	_msg_list = VBoxContainer.new()
	_msg_list.add_theme_constant_override("separation", 3)
	_msg_panel.add_child(_msg_list)
	_msg_panel.visible = false
	_left_col.add_child(_msg_panel)

	# 5. 右侧：上下文检视面板（默认隐藏，选中建筑/遗迹或选址时出现）
	_inspector_panel = _make_hud_card(UIStyleKitScript.COLOR_CYAN, 3)
	_inspector_panel.anchor_left = 1.0
	_inspector_panel.anchor_right = 1.0
	_inspector_panel.anchor_top = 0.0
	_inspector_panel.offset_left = -334
	_inspector_panel.offset_right = -14
	_inspector_panel.offset_top = 138
	_inspector_panel.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	_inspector_panel.custom_minimum_size = Vector2(320, 0)
	_inspector_panel.visible = false
	_inspector_vbox = VBoxContainer.new()
	_inspector_vbox.add_theme_constant_override("separation", 8)
	_inspector_panel.add_child(_inspector_vbox)
	_hud.add_child(_inspector_panel)

	# 6. 左下：人口卡 + 脱水按钮 + 脱水弹层
	_pop_panel = _make_hud_card(UIStyleKitScript.COLOR_CYAN, 3)
	_pop_panel.anchor_left = 0.0
	_pop_panel.anchor_top = 1.0
	_pop_panel.anchor_bottom = 1.0
	_pop_panel.offset_left = 14
	_pop_panel.offset_top = -12
	_pop_panel.offset_bottom = -12
	_pop_panel.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_pop_panel.custom_minimum_size = Vector2(332, 0)
	_pop_panel.resized.connect(_sync_hud_positions)
	var pvb := VBoxContainer.new()
	pvb.add_theme_constant_override("separation", 5)
	_pop_line1 = Label.new()
	_pop_line1.add_theme_font_size_override("font_size", 14)
	pvb.add_child(_pop_line1)
	_pop_line2 = Label.new()
	_pop_line2.add_theme_font_size_override("font_size", 13)
	_pop_line2.add_theme_color_override("font_color", UIStyleKitScript.COLOR_MUTED)
	pvb.add_child(_pop_line2)
	_dehydrate_btn = Button.new()
	_dehydrate_btn.text = "Z 脱水调控 · 清醒 100%"
	_dehydrate_btn.add_theme_font_size_override("font_size", 14)
	_dehydrate_btn.pressed.connect(func():
		_dehydrate_popover.visible = not _dehydrate_popover.visible
		_refresh_dehydrate_popover()
		call_deferred("_sync_hud_positions")
	)
	pvb.add_child(_dehydrate_btn)
	_pop_panel.add_child(pvb)
	_hud.add_child(_pop_panel)

	_build_dehydrate_popover()

	# 7. 底部居中：建造栏 + 建造模式横幅
	_placement_banner = _make_hud_card(UIStyleKitScript.COLOR_EMERALD, 0)
	_placement_banner.anchor_left = 0.5
	_placement_banner.anchor_right = 0.5
	_placement_banner.anchor_top = 1.0
	_placement_banner.anchor_bottom = 1.0
	_placement_banner.offset_left = -310
	_placement_banner.offset_right = 310
	_placement_banner.offset_top = -168
	_placement_banner.offset_bottom = -168
	_placement_banner.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_placement_banner.visible = false
	_placement_lbl = Label.new()
	_placement_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_placement_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_placement_lbl.add_theme_font_size_override("font_size", 14)
	_placement_banner.add_child(_placement_lbl)
	_hud.add_child(_placement_banner)

	_build_panel = _make_hud_card(Color(0.24, 0.44, 0.68, 0.85))
	_build_panel.anchor_left = 0.5
	_build_panel.anchor_right = 0.5
	_build_panel.anchor_top = 1.0
	_build_panel.anchor_bottom = 1.0
	_build_panel.offset_left = -380
	_build_panel.offset_right = 380
	_build_panel.offset_top = -12
	_build_panel.offset_bottom = -12
	_build_panel.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_build_panel.resized.connect(_sync_hud_positions)
	var bvb := VBoxContainer.new()
	bvb.add_theme_constant_override("separation", 6)
	_build_cats = HBoxContainer.new()
	_build_cats.add_theme_constant_override("separation", 5)
	bvb.add_child(_build_cats)
	var bscroll := ScrollContainer.new()
	bscroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	bscroll.custom_minimum_size = Vector2(0, 74)
	var bpad := MarginContainer.new()
	bpad.add_theme_constant_override("margin_bottom", 4)
	_build_cards = HBoxContainer.new()
	_build_cards.add_theme_constant_override("separation", 6)
	bpad.add_child(_build_cards)
	bscroll.add_child(bpad)
	bvb.add_child(bscroll)
	_build_panel.add_child(bvb)
	_hud.add_child(_build_panel)

	# 8. 右下：大面板入口
	_dock_panel = _make_hud_card(Color(0.24, 0.44, 0.68, 0.85))
	_dock_panel.anchor_left = 1.0
	_dock_panel.anchor_right = 1.0
	_dock_panel.anchor_top = 1.0
	_dock_panel.anchor_bottom = 1.0
	_dock_panel.offset_left = -14
	_dock_panel.offset_right = -14
	_dock_panel.offset_top = -12
	_dock_panel.offset_bottom = -12
	_dock_panel.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	_dock_panel.grow_vertical = Control.GROW_DIRECTION_BEGIN
	var dgrid := GridContainer.new()
	dgrid.columns = 3
	dgrid.add_theme_constant_override("h_separation", 6)
	dgrid.add_theme_constant_override("v_separation", 6)
	var tech_btn := Button.new()
	tech_btn.text = "T 科技"
	tech_btn.custom_minimum_size = Vector2(88, 36)
	UIStyleKitScript.apply_compact_button(tech_btn, 14, 10.0, 5.0)
	tech_btn.pressed.connect(func(): _toggle_modal(_tech_modal, _refresh_tech_modal))
	dgrid.add_child(tech_btn)
	var star_btn := Button.new()
	star_btn.text = "M 星图"
	star_btn.custom_minimum_size = Vector2(88, 36)
	UIStyleKitScript.apply_compact_button(star_btn, 14, 10.0, 5.0)
	star_btn.pressed.connect(_open_starmap)
	dgrid.add_child(star_btn)
	var ch_btn := Button.new()
	ch_btn.text = "L 编年史"
	ch_btn.custom_minimum_size = Vector2(88, 36)
	UIStyleKitScript.apply_compact_button(ch_btn, 14, 10.0, 5.0)
	ch_btn.pressed.connect(func(): _toggle_modal(_chronicle_modal, _refresh_chronicle_modal))
	dgrid.add_child(ch_btn)
	_territory_btn = Button.new()
	_territory_btn.text = "V 疆域"
	_territory_btn.custom_minimum_size = Vector2(88, 36)
	UIStyleKitScript.apply_compact_button(_territory_btn, 14, 10.0, 5.0)
	_territory_btn.pressed.connect(_toggle_territory_view)
	dgrid.add_child(_territory_btn)
	var home_btn := Button.new()
	home_btn.text = "F 首都"
	home_btn.custom_minimum_size = Vector2(88, 36)
	UIStyleKitScript.apply_compact_button(home_btn, 14, 10.0, 5.0)
	home_btn.pressed.connect(func():
		if GameState.is_founded():
			_globe.focus_site(GameState.economy.founded_site, false, 22.0)
	)
	dgrid.add_child(home_btn)
	_dock_panel.add_child(dgrid)
	_hud.add_child(_dock_panel)

	# 9. 开局选址引导横幅（未确立发源地时显示）
	_found_panel = _make_hud_card(UIStyleKitScript.COLOR_CYAN, 0)
	_found_panel.anchor_left = 0.5
	_found_panel.anchor_right = 0.5
	_found_panel.anchor_top = 1.0
	_found_panel.anchor_bottom = 1.0
	_found_panel.offset_left = -340
	_found_panel.offset_right = 340
	_found_panel.offset_top = -20
	_found_panel.offset_bottom = -20
	_found_panel.grow_vertical = Control.GROW_DIRECTION_BEGIN
	var fvb := VBoxContainer.new()
	fvb.add_theme_constant_override("separation", 8)
	var ft := Label.new()
	ft.text = "选择你的文明发源地：点击星球上的任意陆地（蓝圈为推荐起点）"
	ft.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	ft.add_theme_font_size_override("font_size", 16)
	ft.add_theme_color_override("font_color", UIStyleKitScript.COLOR_CYAN)
	fvb.add_child(ft)
	_found_info_lbl = Label.new()
	_found_info_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_found_info_lbl.add_theme_font_size_override("font_size", 14)
	fvb.add_child(_found_info_lbl)
	_found_confirm_btn = Button.new()
	_found_confirm_btn.name = "ConfirmFoundButton"
	_found_confirm_btn.text = "在此点燃篝火，确立发源地"
	_found_confirm_btn.custom_minimum_size = Vector2(0, 42)
	_found_confirm_btn.add_theme_font_size_override("font_size", 16)
	UIStyleKitScript.apply_button_accent(_found_confirm_btn, UIStyleKitScript.COLOR_EMERALD, 0.28, 14.0, 8.0)
	_found_confirm_btn.pressed.connect(_on_confirm_found)
	fvb.add_child(_found_confirm_btn)
	_found_panel.add_child(fvb)
	_hud.add_child(_found_panel)

	# 10. 覆盖层大面板
	_tech_modal = HudPanelsScript.make_overlay_shell("TechOverlay", "文明科技树", Vector2(1460, 780), func(): _tech_modal["root"].visible = false)
	_hud.add_child(_tech_modal["root"])
	_chronicle_modal = HudPanelsScript.make_overlay_shell("ChronicleOverlay", "三体文明编年史", Vector2(920, 660), func(): _chronicle_modal["root"].visible = false)
	_hud.add_child(_chronicle_modal["root"])
	_event_modal = HudPanelsScript.make_overlay_shell("EventOverlay", "文明抉择", Vector2(660, 0), func(): _event_modal["root"].visible = false)
	_hud.add_child(_event_modal["root"])
	_victory_modal = HudPanelsScript.make_overlay_shell("VictoryOverlay", "文明史诗碑铭", Vector2(620, 0), func():
		_victory_modal["root"].visible = false
	)
	_hud.add_child(_victory_modal["root"])
	_gameover_modal = HudPanelsScript.make_overlay_shell("GameOverOverlay", "文明墓志铭", Vector2(620, 0), func(): pass)
	(_gameover_modal["close"] as Button).visible = false
	_hud.add_child(_gameover_modal["root"])
	_rebirth_modal = HudPanelsScript.make_overlay_shell("RebirthOverlay", "文明轮回 · 火种苏醒", Vector2(600, 0), func(): _rebirth_modal["root"].visible = false)
	_hud.add_child(_rebirth_modal["root"])
	_dev_modal = HudPanelsScript.make_overlay_shell("DeveloperOverlay", "开发者工具", Vector2(440, 0), func(): _dev_modal["root"].visible = false)
	_hud.add_child(_dev_modal["root"])


func _build_dehydrate_popover() -> void:
	_dehydrate_popover = _make_hud_card(UIStyleKitScript.COLOR_AMBER, 3)
	_dehydrate_popover.anchor_left = 0.0
	_dehydrate_popover.anchor_top = 1.0
	_dehydrate_popover.anchor_bottom = 1.0
	_dehydrate_popover.offset_left = 14
	_dehydrate_popover.offset_top = -134
	_dehydrate_popover.offset_bottom = -134
	_dehydrate_popover.grow_vertical = Control.GROW_DIRECTION_BEGIN
	_dehydrate_popover.custom_minimum_size = Vector2(344, 0)
	_dehydrate_popover.visible = false
	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 4)
	_dehydrate_popover.add_child(vb)

	var hdr := Label.new()
	hdr.text = "三态脱水 · 休眠跃进与留守策略"
	hdr.add_theme_font_size_override("font_size", 14)
	hdr.add_theme_color_override("font_color", UIStyleKitScript.COLOR_AMBER)
	vb.add_child(hdr)

	var presets := HBoxContainer.new()
	presets.add_theme_constant_override("separation", 5)
	for entry in [["全民复苏", "awake", 1.0], ["精准留守", "watchers", 0.25], ["全民封存 32x", "hibernate", 0.0]]:
		var btn := Button.new()
		btn.text = str(entry[0])
		btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		UIStyleKitScript.apply_compact_button(btn, 12, 6.0, 4.0)
		var st_id: String = str(entry[1])
		var ratio: float = float(entry[2])
		btn.pressed.connect(func():
			GameState.set_stance(st_id, ratio)
			_refresh_dehydrate_popover()
		)
		presets.add_child(btn)
	vb.add_child(presets)

	_dehydrate_slider = HSlider.new()
	_dehydrate_slider.min_value = 0.0
	_dehydrate_slider.max_value = 100.0
	_dehydrate_slider.step = 5.0
	_dehydrate_slider.value_changed.connect(func(v: float):
		GameState.set_awake_target(v / 100.0)
	)
	vb.add_child(_dehydrate_slider)

	var focus_row := HBoxContainer.new()
	focus_row.add_theme_constant_override("separation", 5)
	_watcher_focus_btns.clear()
	for entry in [["留守:生存", "survival"], ["绝境观星×2.8", "science"], ["留守:工业", "industry"]]:
		var fbtn := Button.new()
		fbtn.text = str(entry[0])
		fbtn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		UIStyleKitScript.apply_compact_button(fbtn, 12, 5.0, 3.0)
		var fid := str(entry[1])
		fbtn.pressed.connect(func():
			GameState.set_watcher_focus(fid)
			_refresh_dehydrate_popover()
		)
		focus_row.add_child(fbtn)
		_watcher_focus_btns[fid] = fbtn
	vb.add_child(focus_row)

	var ctrl_row := HBoxContainer.new()
	ctrl_row.add_theme_constant_override("separation", 5)
	_wake_mode_btn = Button.new()
	_wake_mode_btn.text = "休眠唤醒：回暖自醒"
	_wake_mode_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	UIStyleKitScript.apply_compact_button(_wake_mode_btn, 12, 6.0, 3.0)
	_wake_mode_btn.pressed.connect(func():
		var next_m := "manual" if GameState.economy.hibernation_wake_mode == "habitable" else "habitable"
		GameState.set_hibernation_wake_mode(next_m)
		_refresh_dehydrate_popover()
	)
	ctrl_row.add_child(_wake_mode_btn)
	_human_comp_btn = Button.new()
	_human_comp_btn.text = "人列计算机"
	_human_comp_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	UIStyleKitScript.apply_compact_button(_human_comp_btn, 12, 6.0, 3.0)
	_human_comp_btn.tooltip_text = "消耗 80 食物（需 ≥45 清醒人口），以人列算子强行推演未来 90 天混沌预报并获得大量天象与知识。"
	_human_comp_btn.pressed.connect(func():
		GameState.run_human_computer()
		_refresh_dehydrate_popover()
	)
	ctrl_row.add_child(_human_comp_btn)
	vb.add_child(ctrl_row)

	_cycle_seal_btn = Button.new()
	_cycle_seal_btn.text = "⚠ 封存火种 · 跨越浩劫重启下一轮回"
	_cycle_seal_btn.visible = false
	UIStyleKitScript.apply_button_accent(_cycle_seal_btn, UIStyleKitScript.COLOR_CORAL, 0.28, 8.0, 4.0)
	_cycle_seal_btn.pressed.connect(func():
		GameState.trigger_cycle_seal()
		_dehydrate_popover.visible = false
	)
	vb.add_child(_cycle_seal_btn)

	_dehydrate_info = Label.new()
	_dehydrate_info.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_dehydrate_info.add_theme_font_size_override("font_size", 12)
	vb.add_child(_dehydrate_info)

	var sep := HSeparator.new()
	vb.add_child(sep)
	var phdr := Label.new()
	phdr.text = "行业用工优先级（由高到低）"
	phdr.add_theme_font_size_override("font_size", 12)
	phdr.add_theme_color_override("font_color", UIStyleKitScript.COLOR_CYAN)
	vb.add_child(phdr)

	var pscroll := ScrollContainer.new()
	pscroll.custom_minimum_size = Vector2(0, 118)
	pscroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_priority_vbox = VBoxContainer.new()
	_priority_vbox.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_priority_vbox.add_theme_constant_override("separation", 2)
	pscroll.add_child(_priority_vbox)
	vb.add_child(pscroll)
	_hud.add_child(_dehydrate_popover)


func _sync_hud_positions() -> void:
	if _resource_bar != null and _left_col != null:
		var res_h := _resource_bar.get_combined_minimum_size().y
		if absf(_resource_bar.size.y - res_h) > 1.0:
			_resource_bar.reset_size()
		var res_bottom := _resource_bar.offset_top + _resource_bar.size.y if _resource_bar.visible else 12.0
		_left_col.offset_top = res_bottom + 10.0
	if _time_panel != null and _inspector_panel != null:
		_inspector_panel.offset_top = _time_panel.offset_top + _time_panel.size.y + 10.0
		if _inspector_panel.visible:
			_fit_panel_height(_inspector_panel)
	if _pop_panel != null and _dehydrate_popover != null:
		var pop_h := maxf(_pop_panel.size.y, _pop_panel.get_combined_minimum_size().y)
		var btm := -pop_h - 22.0
		_dehydrate_popover.offset_bottom = btm
		_dehydrate_popover.offset_top = btm
		_fit_panel_height(_dehydrate_popover)
	if _build_panel != null and _placement_banner != null:
		var build_h := maxf(_build_panel.size.y, _build_panel.get_combined_minimum_size().y)
		var btm := -build_h - 22.0
		_placement_banner.offset_bottom = btm
		_placement_banner.offset_top = btm
		_fit_panel_height(_placement_banner)


func _fit_panel_height(p_panel: PanelContainer) -> void:
	var w := maxf(p_panel.custom_minimum_size.x, p_panel.size.x)
	if w > 1.0:
		p_panel.size = Vector2(w, 1.0)


static func _clear_children(p_node: Node) -> void:
	for c in p_node.get_children():
		p_node.remove_child(c)
		c.queue_free()


func _make_hud_card(p_accent: Color, p_left_bar: int = 0) -> PanelContainer:
	var panel := PanelContainer.new()
	panel.add_theme_stylebox_override("panel", UIStyleKitScript.make_card_style(p_accent, Color(0.05, 0.08, 0.14, 0.86), p_left_bar))
	return panel


# ── 全量刷新 ────────────────────────────────────────

func _refresh_all() -> void:
	if not GameState.game_started or GameState.sky == null or GameState.economy == null:
		return
	var founded := GameState.is_founded()
	_found_panel.visible = not founded
	_resource_bar.visible = founded
	_left_col.visible = founded
	_pop_panel.visible = founded
	_build_panel.visible = founded
	_dock_panel.visible = founded
	_dev_btn.visible = GameState.developer_mode

	# 同步 3D 星球建筑、遗迹、卫星与疆域
	_globe.set_buildings(GameState.economy.buildings)
	_globe.set_ruin_excavated_sites(GameState.progression.ruins_excavated)
	_globe.set_satellites(GameState.economy.satellites)
	_globe.set_engine_firing(GameState.sky.engine_mode != "off" and GameState.economy.active_engine_units > 0.05)
	if GameState.planet.get_territory_version() != _last_territory_ver:
		_last_territory_ver = GameState.planet.get_territory_version()
		var margin := float(GameState.research.get_modifiers().get("visible_margin_deg", 10.0))
		_globe.refresh_territory(GameState.economy.get_settlements_info(), margin, mini(GameState.economy.satellites, 3))

	_refresh_sky_hud()
	_refresh_time_hud()
	if not founded:
		_refresh_founding_hud()
		call_deferred("_sync_hud_positions")
		return

	_refresh_resource_bar()
	_refresh_objectives_and_messages()
	_refresh_population_hud()
	_refresh_build_bar()
	_refresh_inspector()
	if _dehydrate_popover.visible:
		_refresh_dehydrate_popover()
	if _tech_modal["root"].visible:
		_refresh_tech_modal()
	if _chronicle_modal["root"].visible:
		_refresh_chronicle_modal()
	_refresh_pending_event()
	_refresh_endings()
	call_deferred("_sync_hud_positions")


func _refresh_sky_hud() -> void:
	var sv: Dictionary = GameState.get_sky_view()
	var stars: Array = sv.get("stars", [])
	var star_bits: Array[String] = []
	for s in stars:
		var f := float(s["flux"])
		var icon := "★" if bool(s.get("merged", false)) else ("☀" if f > 0.35 else ("●" if f > 0.08 else "·"))
		star_bits.append("%s%s%.0f" % [icon, str(s["name"]).left(2), float(s.get("distance", 0.0))])
	_sky_stars_lbl.text = " ".join(star_bits)

	var title := str(sv.get("title", "恒纪元"))
	var marvels: Array = sv.get("marvels", [])
	if not marvels.is_empty():
		title += " · " + "/".join(marvels)
	_sky_title_lbl.text = title

	var climate: Dictionary = sv.get("climate", {})
	var defs: Dictionary = sv.get("defenses", {})
	var temp := float(climate.get("temperature", 18.0))
	var rad := float(climate.get("radiation", 1.0))
	var light := float(climate.get("light", 1.0))
	var tide := float(climate.get("tide", 1.0))
	var arrow := "▲" if temp > _last_temp + 0.05 else ("▼" if temp < _last_temp - 0.05 else "·")
	_last_temp = temp
	var extra_bits: Array[String] = []
	if light < 0.25:
		extra_bits.append("暗%.0f%%" % (light * 100.0))
	if tide >= 2.2:
		extra_bits.append("潮%.1fx" % tide)
	if float(defs.get("shield_strength", 0.0)) > 0.05:
		extra_bits.append("盾%.0f%%" % (float(defs["shield_strength"]) * 100.0))
	var mm := str(defs.get("mirror_mode", "off"))
	if mm == "shade" and float(defs.get("mirror_strength", 0.0)) > 0.05:
		extra_bits.append("遮阳")
	elif mm == "focus" and float(defs.get("mirror_strength", 0.0)) > 0.05:
		extra_bits.append("聚光")
	var extra_str := (" " + " ".join(extra_bits)) if not extra_bits.is_empty() else ""
	_sky_temp_lbl.text = "%.0f°C%s 辐%.1f%s" % [temp, arrow, rad, extra_str]

	var sev := float(climate.get("severity", 0.0))
	var tcol := UIStyleKitScript.COLOR_EMERALD
	if sev > 1.0 or not str(climate.get("nova_kind", "")).is_empty():
		tcol = UIStyleKitScript.COLOR_CORAL
	elif sev > 0.34:
		tcol = UIStyleKitScript.COLOR_AMBER
	elif sev > 0.0:
		tcol = Color(0.95, 0.88, 0.42)
	_sky_temp_lbl.add_theme_color_override("font_color", tcol)
	_sky_title_lbl.add_theme_color_override("font_color", tcol if sev > 0.34 else UIStyleKitScript.COLOR_TEXT)
	_forecast_bar.set_forecast(GameState.get_forecast_view())


func _refresh_time_hud() -> void:
	var sv: Dictionary = GameState.get_sky_view()
	_date_lbl.text = "第 %d 天 · 第 %d 年" % [int(floor(float(sv.get("day", 0.0)))), int(sv.get("year", 1))]
	if not GameState.is_founded():
		_pause_btn.text = "等待选址"
		_pause_btn.disabled = true
	else:
		_pause_btn.disabled = false
		_pause_btn.text = "▶ 继续" if GameState.paused else "⏸ 暂停"
	for sp in _speed_btns:
		var btn: Button = _speed_btns[sp]
		if absf(float(sp) - GameState.time_scale) < 0.2:
			UIStyleKitScript.apply_button_accent(btn, UIStyleKitScript.COLOR_CYAN, 0.30, 10.0, 4.0)
		else:
			UIStyleKitScript.clear_button_accent(btn)
			UIStyleKitScript.apply_compact_button(btn, 14, 10.0, 4.0)
	var civ_num := int(sv.get("civilization_number", 184))
	var sys_num := int(sv.get("star_system_index", 1))
	var alive_s := int(sv.get("alive_stars", 3))
	var era_name := GameState.data.get_era_name(GameState.research.get_current_era())
	var sys_prefix := ("星系#%d · " % sys_num) if sys_num > 1 else ""
	var star_tag := ("(%d星)" % alive_s) if alive_s < 3 else ""
	if bool(sv.get("hibernation_warp", false)):
		_rule_lbl.text = "⚡ 32x 休眠跃进中 · %s第 %d 号文明（%s）" % [sys_prefix, civ_num, era_name]
		_rule_lbl.add_theme_color_override("font_color", UIStyleKitScript.COLOR_AMBER)
	elif bool(sv.get("is_chaotic", false)):
		_rule_lbl.text = "%s第 %d 号文明 · 纯四体乱纪元%s · %s" % [sys_prefix, civ_num, star_tag, era_name]
		_rule_lbl.add_theme_color_override("font_color", UIStyleKitScript.COLOR_AMBER)
	else:
		_rule_lbl.text = "%s第 %d 号文明 · %s" % [sys_prefix, civ_num, era_name]
		_rule_lbl.add_theme_color_override("font_color", UIStyleKitScript.COLOR_CYAN)


func _refresh_resource_bar() -> void:
	_clear_children(_resource_rows)
	var items: Array[Label] = []
	var econ = GameState.economy
	for rid in ["food", "stone", "metal", "fuel", "alloy", "rare", "astro_data"]:
		if not econ.unlocked_resources.has(rid) and float(econ.resources.get(rid, 0.0)) <= 0.01:
			continue
		var stock := float(econ.resources.get(rid, 0.0))
		var net := float(econ.net_rates.get(rid, 0.0))
		var lbl := Label.new()
		lbl.mouse_filter = Control.MOUSE_FILTER_STOP
		var sign_txt := "+%.1f" % net if net >= 0.0 else "%.1f" % net
		lbl.text = "%s %.0f (%s)" % [GameDataScript.RESOURCE_NAMES.get(rid, rid), stock, sign_txt]
		lbl.add_theme_font_size_override("font_size", 14)
		var col := UIStyleKitScript.COLOR_TEXT
		if rid == "food" and net < -0.05 and econ.get_food_days_left() < 20.0:
			col = UIStyleKitScript.COLOR_CORAL
		elif net < -0.05:
			col = UIStyleKitScript.COLOR_AMBER
		lbl.add_theme_color_override("font_color", col)
		lbl.tooltip_text = _format_resource_tooltip(rid)
		items.append(lbl)

	if econ.power_gen > 0.01 or econ.power_demand > 0.01:
		var plbl := Label.new()
		plbl.mouse_filter = Control.MOUSE_FILTER_STOP
		plbl.text = "⚡ %.0f/%.0f kW" % [econ.power_gen, econ.power_demand]
		plbl.add_theme_font_size_override("font_size", 14)
		plbl.add_theme_color_override("font_color", UIStyleKitScript.COLOR_AMBER if econ.power_ratio < 0.99 else UIStyleKitScript.COLOR_CYAN)
		plbl.tooltip_text = "全球电网：发电 %.1f kW / 需求 %.1f kW（满足率 %.0f%%）" % [econ.power_gen, econ.power_demand, econ.power_ratio * 100.0]
		items.append(plbl)

	if econ.knowledge_rate > 0.01 or GameState.research.banked > 0.01 or not GameState.research.queue.is_empty():
		var klbl := Label.new()
		klbl.mouse_filter = Control.MOUSE_FILTER_STOP
		var rv := GameState.get_research_view()
		var active_id := str(rv.get("active_id", ""))
		if not active_id.is_empty():
			var tname := str(GameState.data.get_tech(active_id).get("name", active_id))
			klbl.text = "研究：%s (+%.1f/天)" % [tname, econ.knowledge_rate]
		else:
			klbl.text = "知识 +%.1f/天（积累 %.0f）" % [econ.knowledge_rate, GameState.research.banked]
		klbl.add_theme_font_size_override("font_size", 14)
		klbl.add_theme_color_override("font_color", UIStyleKitScript.COLOR_CYAN)
		items.append(klbl)

	# 按最大宽度 645px 自动分行，保证永远不与居中天象仪重叠
	var font: Font = _resource_bar.get_theme_font("font", "Label")
	if font == null:
		font = ThemeDB.fallback_font
	const MAX_ROW_W := 645.0
	const SEP_W := 14.0
	var cur_row: HBoxContainer = null
	var cur_w := 0.0
	for lbl in items:
		var lw := font.get_string_size(lbl.text, HORIZONTAL_ALIGNMENT_LEFT, -1, 14).x
		if cur_row == null or (cur_w > 0.0 and cur_w + SEP_W + lw > MAX_ROW_W):
			cur_row = HBoxContainer.new()
			cur_row.add_theme_constant_override("separation", int(SEP_W))
			_resource_rows.add_child(cur_row)
			cur_w = lw
		else:
			cur_w += SEP_W + lw
		cur_row.add_child(lbl)
	_resource_bar.reset_size()


func _format_resource_tooltip(p_rid: String) -> String:
	var bd: Dictionary = GameState.get_resource_breakdown(p_rid)
	var lines: Array[String] = ["%s：库存 %.1f · 净变化 %+.2f/天" % [
		GameDataScript.RESOURCE_NAMES.get(p_rid, p_rid), float(bd["stock"]), float(bd["net"])
	]]
	if p_rid == "food" and is_finite(float(bd["food_days"])):
		lines.append("按当前净消耗可维持：%.1f 天" % float(bd["food_days"]))
	var srcs: Dictionary = bd.get("sources", {})
	if not srcs.is_empty():
		lines.append("— 产出 —")
		for k in srcs:
			lines.append("  +%.2f/天  %s" % [float(srcs[k]), str(k)])
	var sinks: Dictionary = bd.get("sinks", {})
	if not sinks.is_empty():
		lines.append("— 消耗 —")
		for k in sinks:
			lines.append("  -%.2f/天  %s" % [float(sinks[k]), str(k)])
	return "\n".join(lines)


func _refresh_objectives_and_messages() -> void:
	var ov: Dictionary = GameState.get_objectives_view()
	var active: Array = ov.get("active", [])
	_obj_panel.visible = GameState.tutorial_hints and not active.is_empty()
	_clear_children(_obj_list)
	for obj in active:
		var lbl := Label.new()
		lbl.text = "◆ %s\n   %s" % [str(obj["title"]), str(obj["desc"])]
		lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		lbl.add_theme_font_size_override("font_size", 13)
		lbl.add_theme_color_override("font_color", UIStyleKitScript.COLOR_TEXT)
		_obj_list.add_child(lbl)

	var msgs: Array = GameState.recent_messages
	_msg_panel.visible = not msgs.is_empty()
	_clear_children(_msg_list)
	var start_i := maxi(0, msgs.size() - 3)
	for i in range(start_i, msgs.size()):
		var m: Dictionary = msgs[i]
		var ml := Label.new()
		ml.text = "D%d %s" % [int(m["day"]), str(m["text"])]
		ml.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		ml.add_theme_font_size_override("font_size", 13)
		var col := UIStyleKitScript.COLOR_MUTED
		match str(m.get("level", "info")):
			"good": col = UIStyleKitScript.COLOR_EMERALD
			"warn": col = UIStyleKitScript.COLOR_AMBER
			"critical": col = UIStyleKitScript.COLOR_CORAL
		ml.add_theme_color_override("font_color", col)
		_msg_list.add_child(ml)


func _refresh_population_hud() -> void:
	var pv: Dictionary = GameState.get_population_view()
	_pop_line1.text = "清醒 %.0f（用工 %d/%d · 空闲 %d）· 住房 %.0f" % [
		float(pv["awake"]), int(pv["employed"]), int(pv["worker_demand"]), int(pv["idle"]), float(pv["housing"])
	]
	var exp_txt := " ⚠露天 %.0f" % float(pv["exposed_dried"]) if float(pv["exposed_dried"]) >= 1.0 else ""
	_pop_line2.text = "庇护 %.0f（质 %.0f%%）· 脱水 %.0f / 库容 %.0f%s" % [
		float(pv["shelter"]), float(pv["shelter_quality"]) * 100.0, float(pv["dried"]), float(pv["vault"]), exp_txt
	]
	_pop_line2.add_theme_color_override("font_color", UIStyleKitScript.COLOR_CORAL if float(pv["exposed_dried"]) >= 1.0 else UIStyleKitScript.COLOR_MUTED)
	var stance_names := {"awake": "全民复苏", "watchers": "精准留守", "hibernate": "全民封存 32x"}
	var st_lbl := str(stance_names.get(str(pv.get("stance", "awake")), "清醒"))
	var desp_tag := " ★绝境观星" if bool(pv.get("desperate_science", false)) else ""
	_dehydrate_btn.text = "Z %s（目标 %.0f%%）%s" % [st_lbl, float(pv["awake_target"]) * 100.0, desp_tag]


func _refresh_dehydrate_popover() -> void:
	var pv: Dictionary = GameState.get_population_view()
	_dehydrate_slider.set_value_no_signal(roundf(float(pv["awake_target"]) * 100.0))
	var cur_focus := str(pv.get("watcher_focus", "survival"))
	for fid in _watcher_focus_btns:
		var fbtn: Button = _watcher_focus_btns[fid]
		if fid == cur_focus:
			UIStyleKitScript.apply_button_accent(fbtn, UIStyleKitScript.COLOR_CYAN, 0.30, 5.0, 3.0)
		else:
			UIStyleKitScript.clear_button_accent(fbtn)
			UIStyleKitScript.apply_compact_button(fbtn, 12, 5.0, 3.0)
	_wake_mode_btn.text = "唤醒：回暖自醒" if str(pv.get("hibernation_wake_mode", "habitable")) == "habitable" else "唤醒：手动控制"
	var hc_cd := GameState.economy.human_computer_cooldown
	if hc_cd > 0.5:
		_human_comp_btn.text = "人列冷却(%.0f天)" % hc_cd
		_human_comp_btn.disabled = true
	else:
		_human_comp_btn.text = "人列计算机(80粮)"
		_human_comp_btn.disabled = (GameState.research.get_current_era() < 1 and not GameState.developer_mode) or float(pv["awake"]) < 45.0
	var sev := float(GameState.sky.get_climate().get("severity", 0.0))
	_cycle_seal_btn.visible = (sev > 0.85 or GameState.developer_mode) and float(pv.get("fire_vault", 0.0)) >= 10.0

	var fd := float(pv["food_days"])
	var fd_txt := "盈余" if not is_finite(fd) else "%.0f 天" % fd
	_dehydrate_info.text = "口粮 %.1f/天（储备 %s）· 地下火种库容 %.0f（受保干体 %.0f）\n全民封存自动开启 32x 休眠跃进；露天干体 %.0f 人。" % [
		float(pv["food_need_day"]), fd_txt, float(pv.get("fire_vault", 0.0)), float(pv.get("protected_fire_seed", 0.0)), float(pv["exposed_dried"])
	]

	_clear_children(_priority_vbox)
	var prio: Array = pv.get("priority", [])
	var cat_names := {}
	for entry in GameState.data.categories:
		cat_names[str(entry["id"])] = str(entry["name"])
	for i in prio.size():
		var cid := str(prio[i])
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 4)
		var lbl := Label.new()
		lbl.text = "%d. %s" % [i + 1, str(cat_names.get(cid, cid))]
		lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		lbl.add_theme_font_size_override("font_size", 13)
		row.add_child(lbl)
		var up := Button.new()
		up.text = "↑"
		up.custom_minimum_size = Vector2(30, 24)
		UIStyleKitScript.apply_compact_button(up, 13, 4.0, 1.0)
		up.disabled = i == 0
		up.pressed.connect(func(): _move_priority(i, -1))
		row.add_child(up)
		var dn := Button.new()
		dn.text = "↓"
		dn.custom_minimum_size = Vector2(30, 24)
		UIStyleKitScript.apply_compact_button(dn, 13, 4.0, 1.0)
		dn.disabled = i == prio.size() - 1
		dn.pressed.connect(func(): _move_priority(i, 1))
		row.add_child(dn)
		_priority_vbox.add_child(row)
	call_deferred("_sync_hud_positions")


func _move_priority(p_idx: int, p_dir: int) -> void:
	var prio: Array[String] = GameState.economy.category_priority.duplicate()
	var target := p_idx + p_dir
	if target < 0 or target >= prio.size():
		return
	var tmp := prio[p_idx]
	prio[p_idx] = prio[target]
	prio[target] = tmp
	GameState.set_category_priority(prio)
	_refresh_dehydrate_popover()


func _refresh_build_bar() -> void:
	var list := GameState.get_buildable_list()
	var sig := _active_build_cat + "|" + _placement_type + "|" + str(list.size()) + "|"
	for item in list:
		if str(item["category"]) == _active_build_cat:
			sig += "%s:%s," % [str(item["id"]), str(item["affordable"])]
	if sig == _build_signature:
		return
	_build_signature = sig

	_clear_children(_build_cats)
	var cats_with_items: Dictionary = {}
	for item in list:
		cats_with_items[str(item["category"])] = true
	for i in GameState.data.categories.size():
		var cat: Dictionary = GameState.data.categories[i]
		var cid := str(cat["id"])
		if not cats_with_items.has(cid):
			continue
		var btn := Button.new()
		btn.text = "%d %s" % [i + 1, str(cat["name"])]
		UIStyleKitScript.apply_compact_button(btn, 14, 10.0, 4.0)
		if cid == _active_build_cat:
			UIStyleKitScript.apply_button_accent(btn, UIStyleKitScript.COLOR_CYAN, 0.30, 10.0, 4.0)
		btn.pressed.connect(func():
			_active_build_cat = cid
			_build_signature = ""
			_refresh_build_bar()
		)
		_build_cats.add_child(btn)

	_clear_children(_build_cards)
	for item in list:
		if str(item["category"]) != _active_build_cat:
			continue
		var bid := str(item["id"])
		var btn := Button.new()
		btn.custom_minimum_size = Vector2(126, 56)
		var cost_str := _format_cost_short(item["cost"])
		btn.text = "%s\n%s" % [str(item["name"]), cost_str]
		UIStyleKitScript.apply_compact_button(btn, 13, 8.0, 4.0)
		var tip := "%s\n%s\n工人：%d · 电力：%+.0f kW · %s" % [
			str(item["name"]),
			str(item["description"]),
			int(item["workers"]),
			float(item["power"]),
			"户外（受天象影响）" if bool(item["outdoor"]) else "室内",
		]
		btn.tooltip_text = tip
		if bid == _placement_type:
			UIStyleKitScript.apply_button_accent(btn, UIStyleKitScript.COLOR_EMERALD, 0.32, 8.0, 4.0)
		elif not bool(item["affordable"]):
			btn.add_theme_color_override("font_color", UIStyleKitScript.COLOR_CORAL)
		btn.pressed.connect(func(): _enter_placement(bid))
		_build_cards.add_child(btn)


func _format_cost_short(p_cost: Dictionary) -> String:
	if p_cost.is_empty():
		return "免材料"
	var parts: Array[String] = []
	for k in p_cost:
		var short_n := str(GameDataScript.RESOURCE_NAMES.get(str(k), str(k))).left(1)
		parts.append("%s%.0f" % [short_n, float(p_cost[k])])
	return " ".join(parts)


# ── 建造模式与 3D 交互 ──────────────────────────────

func _enter_placement(p_type_id: String) -> void:
	if _placement_type == p_type_id:
		_cancel_placement()
		return
	_placement_type = p_type_id
	_selected_building_id = -1
	_selected_site_id = -1
	_globe.set_selected_building(-1)
	_globe.set_placement_mode(p_type_id, GameState.get_valid_sites(p_type_id))
	_placement_banner.visible = true
	_placement_lbl.text = "建造：%s · 左键放置（Shift 连续）· 右键/Esc 取消" % str(GameState.data.get_building(p_type_id).get("name", p_type_id))
	_placement_lbl.add_theme_color_override("font_color", UIStyleKitScript.COLOR_TEXT)
	_build_signature = ""
	_refresh_build_bar()
	_refresh_inspector()
	call_deferred("_sync_hud_positions")


func _cancel_placement() -> void:
	_placement_type = ""
	_globe.clear_placement_mode()
	_placement_banner.visible = false
	_build_signature = ""
	_refresh_build_bar()


func _on_site_hovered(p_site_id: int) -> void:
	if not GameState.game_started or p_site_id < 0:
		return
	if not GameState.is_founded():
		_show_site_preview_in_inspector(p_site_id)
		return
	if not _placement_type.is_empty():
		var check := GameState.check_placement(_placement_type, p_site_id)
		var bname := str(GameState.data.get_building(_placement_type).get("name", _placement_type))
		if check["ok"]:
			var prev := str(check.get("preview", ""))
			_placement_lbl.text = "放置 %s：%s" % [bname, prev if not prev.is_empty() else "可建造"]
			_placement_lbl.add_theme_color_override("font_color", UIStyleKitScript.COLOR_EMERALD)
		else:
			_placement_lbl.text = "%s 无法放置：%s" % [bname, str(check.get("reason", ""))]
			_placement_lbl.add_theme_color_override("font_color", UIStyleKitScript.COLOR_CORAL)


func _on_site_clicked(p_site_id: int) -> void:
	if not GameState.game_started or p_site_id < 0:
		return
	if not GameState.is_founded():
		if GameState.planet.is_land(p_site_id):
			_found_selected_site = p_site_id
			_globe.focus_site(p_site_id, false, 24.0)
			_refresh_founding_hud()
		return
	if not _placement_type.is_empty():
		var res := GameState.place_building(_placement_type, p_site_id)
		if res["ok"]:
			if Input.is_key_pressed(KEY_SHIFT):
				_globe.set_placement_mode(_placement_type, GameState.get_valid_sites(_placement_type))
			else:
				_cancel_placement()
		else:
			_placement_lbl.text = "建造失败：%s" % str(res.get("reason", ""))
			_placement_lbl.add_theme_color_override("font_color", UIStyleKitScript.COLOR_CORAL)
		return
	_selected_building_id = -1
	_selected_site_id = p_site_id
	_globe.set_selected_building(-1)
	_refresh_inspector()


func _on_building_clicked(p_building_id: int) -> void:
	if not GameState.is_founded():
		return
	if not _placement_type.is_empty():
		return
	_selected_building_id = p_building_id
	_selected_site_id = -1
	_globe.set_selected_building(p_building_id)
	_refresh_inspector()


func _on_empty_clicked() -> void:
	if not _placement_type.is_empty():
		return
	_selected_building_id = -1
	_selected_site_id = -1
	_globe.set_selected_building(-1)
	_refresh_inspector()


# ── 开局选址 ────────────────────────────────────────

func _refresh_founding_hud() -> void:
	if _found_selected_site < 0:
		_found_info_lbl.text = "请在 3D 星球上点击一块陆地"
		_found_confirm_btn.disabled = true
		return
	var info := GameState.describe_site(_found_selected_site)
	var counts: Dictionary = info["nearby_counts"]
	_found_info_lbl.text = "%s（%.0f°, %.0f°）· 附近 30°：沃土 %d · 藻海 %d · 金属 %d · 燃料 %d" % [
		str(info["terrain_name"]), float(info["lat"]), float(info["lon"]),
		int(counts["fertile"]), int(counts["algae"]), int(counts["metal"]), int(counts["fuel"])
	]
	_found_confirm_btn.disabled = false
	_show_site_preview_in_inspector(_found_selected_site)


func _show_site_preview_in_inspector(p_site_id: int) -> void:
	var info := GameState.describe_site(p_site_id)
	_inspector_panel.visible = true
	_clear_children(_inspector_vbox)
	var t := Label.new()
	t.text = "着陆勘察 · %s" % str(info["terrain_name"])
	t.add_theme_font_size_override("font_size", 17)
	t.add_theme_color_override("font_color", UIStyleKitScript.COLOR_CYAN)
	_inspector_vbox.add_child(t)
	var counts: Dictionary = info["nearby_counts"]
	var b := Label.new()
	b.text = "经纬：%.0f° / %.0f°\n当前位置资源：%s\n周边 30° 资源点：\n• 沃土 %d · 藻海 %d\n• 金属 %d · 燃料 %d\n• 稀有 %d · 地热 %d" % [
		float(info["lat"]), float(info["lon"]), str(info["deposit_name"]),
		int(counts["fertile"]), int(counts["algae"]), int(counts["metal"]),
		int(counts["fuel"]), int(counts["rare"]), int(counts["geothermal"])
	]
	b.add_theme_font_size_override("font_size", 14)
	_inspector_vbox.add_child(b)
	_fit_panel_height(_inspector_panel)
	call_deferred("_sync_hud_positions")


func _on_confirm_found() -> void:
	if _found_selected_site < 0:
		return
	var res := GameState.found_civilization(_found_selected_site)
	if res["ok"]:
		_globe.set_highlight_sites([])
		_globe.focus_site(_found_selected_site, false, 23.0)
		_inspector_panel.visible = false
		_refresh_all()


# ── 右侧上下文检视 ──────────────────────────────────

func _refresh_inspector() -> void:
	_clear_children(_inspector_vbox)

	if _selected_building_id >= 0:
		var bv := GameState.get_building_view(_selected_building_id)
		if bv.is_empty():
			_selected_building_id = -1
			_inspector_panel.visible = false
			return
		_inspector_panel.visible = true
		var hdr := Label.new()
		hdr.text = "%s" % str(bv["name"])
		hdr.add_theme_font_size_override("font_size", 17)
		hdr.add_theme_color_override("font_color", UIStyleKitScript.COLOR_CYAN)
		_inspector_vbox.add_child(hdr)

		var state := str(bv["state"])
		var state_txt := str({"active": "运行中", "building": "施工中 %.0f%%" % (float(bv["progress"]) * 100.0), "disabled": "已停用", "ruin": "废墟（需修复）"}.get(state, state))
		var info := Label.new()
		var lines: Array[String] = [
			"状态：%s · 耐久 %.0f%%" % [state_txt, float(bv["durability"]) * 100.0],
			"工人：%d / %d" % [int(bv["assigned"]), int(bv["required"])],
		]
		if state == "active":
			var bd: Dictionary = bv.get("breakdown", {})
			lines.append("综合效率：%.0f%%" % (float(bv["eff"]) * 100.0))
			var factors: Array[String] = []
			if float(bd.get("worker", 1.0)) < 0.99:
				factors.append("人手 %.0f%%" % (float(bd["worker"]) * 100.0))
			if float(bd.get("power", 1.0)) < 0.99:
				factors.append("电力 %.0f%%" % (float(bd["power"]) * 100.0))
			if bool(bv["outdoor"]) and float(bd.get("outdoor", 1.0)) < 0.99:
				factors.append("户外 %.0f%%" % (float(bd["outdoor"]) * 100.0))
			if float(bd.get("site", 1.0)) > 1.01:
				factors.append("地利 ×%.1f" % float(bd["site"]))
			if float(bd.get("input", 1.0)) < 0.99:
				factors.append("原料不足 %.0f%%" % (float(bd["input"]) * 100.0))
			if not factors.is_empty():
				lines.append("分解：" + " · ".join(factors))
		info.text = "\n".join(lines)
		info.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		info.add_theme_font_size_override("font_size", 14)
		_inspector_vbox.add_child(info)

		var row := HFlowContainer.new()
		row.add_theme_constant_override("h_separation", 6)
		row.add_theme_constant_override("v_separation", 6)
		row.custom_minimum_size = Vector2(292, 0)
		if state in ["active", "disabled"]:
			var tog := Button.new()
			tog.text = "停用" if state == "active" else "启用"
			UIStyleKitScript.apply_compact_button(tog, 14, 12.0, 5.0)
			tog.pressed.connect(func(): GameState.set_building_enabled(_selected_building_id, state != "active"))
			row.add_child(tog)
		if bool(bv["can_repair"]):
			var rep := Button.new()
			rep.text = "修复"
			UIStyleKitScript.apply_compact_button(rep, 14, 12.0, 5.0)
			rep.pressed.connect(func(): GameState.repair_building(_selected_building_id))
			row.add_child(rep)
		if bool(bv["can_upgrade"]):
			var up := Button.new()
			up.text = "升为%s" % str(bv["upgrade_name"])
			UIStyleKitScript.apply_compact_button(up, 14, 12.0, 5.0)
			up.pressed.connect(func(): GameState.upgrade_building(_selected_building_id))
			row.add_child(up)
		if bool(bv["can_demolish"]):
			var del := Button.new()
			del.text = "拆除"
			UIStyleKitScript.apply_compact_button(del, 14, 12.0, 5.0)
			del.pressed.connect(func():
				GameState.demolish_building(_selected_building_id)
				_selected_building_id = -1
			)
			row.add_child(del)
		_inspector_vbox.add_child(row)

		if bool(bv["is_launch_pad"]) and state == "active":
			var sat_btn := Button.new()
			UIStyleKitScript.apply_compact_button(sat_btn, 14, 12.0, 6.0)
			if GameState.economy.satellite_building:
				sat_btn.text = "卫星制造中 %.0f%%" % (GameState.economy.satellite_progress * 100.0)
				sat_btn.disabled = true
			else:
				sat_btn.text = "发射遥测卫星（%d/12）" % GameState.economy.satellites
				sat_btn.pressed.connect(func(): GameState.launch_satellite())
			_inspector_vbox.add_child(sat_btn)

		if bool(bv.get("is_shipyard", false)) and state == "active":
			var ark: Dictionary = GameState.economy.get_ark_view()
			var ark_btn := Button.new()
			UIStyleKitScript.apply_compact_button(ark_btn, 14, 12.0, 6.0)
			if bool(ark["building"]):
				ark_btn.text = "方舟总装中：%s (%.0f%%)" % [str(ark["next_name"]), float(ark["progress"]) * 100.0]
				ark_btn.disabled = true
			elif int(ark["stage"]) >= int(ark["total_stages"]):
				ark_btn.text = "✓ 星海方舟已启航"
				ark_btn.disabled = true
			else:
				ark_btn.text = "推进星海方舟（%d/%d：%s）" % [int(ark["stage"]) + 1, int(ark["total_stages"]), str(ark["next_name"])]
				ark_btn.pressed.connect(func(): GameState.advance_ark_stage())
			_inspector_vbox.add_child(ark_btn)

		if bool(bv.get("is_shield", false)) and state == "active":
			var sh_btn := Button.new()
			sh_btn.text = "磁层护盾：%s（点击切换）" % ("已激活" if GameState.economy.shield_enabled else "待机省电")
			UIStyleKitScript.apply_button_accent(sh_btn, UIStyleKitScript.COLOR_CYAN if GameState.economy.shield_enabled else UIStyleKitScript.COLOR_AMBER, 0.25, 10.0, 6.0)
			sh_btn.pressed.connect(func(): GameState.set_shield_enabled(not GameState.economy.shield_enabled))
			_inspector_vbox.add_child(sh_btn)

		if bool(bv.get("is_mirror", false)) and state == "active":
			var mrow := HBoxContainer.new()
			mrow.add_theme_constant_override("separation", 6)
			for item in [["遮阳", "shade"], ["待机", "off"], ["聚光", "focus"]]:
				var mb := Button.new()
				mb.text = str(item[0])
				mb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
				var mid := str(item[1])
				if GameState.economy.mirror_mode == mid:
					UIStyleKitScript.apply_button_accent(mb, UIStyleKitScript.COLOR_CYAN, 0.30, 8.0, 5.0)
				else:
					UIStyleKitScript.apply_compact_button(mb, 13, 8.0, 5.0)
				mb.pressed.connect(func(): GameState.set_mirror_mode(mid))
				mrow.add_child(mb)
			_inspector_vbox.add_child(mrow)

		if bool(bv["is_engine"]) and state == "active":
			var mode_names := {"off": "待机", "evade_star": "紧急避撞", "prograde": "顺轨", "retrograde": "逆轨", "radial_evade": "径向斥离", "stabilize": "恒温锚定", "escape": "星际逃逸"}
			var elbl := Label.new()
			elbl.text = "推进模式（当前：%s）" % str(mode_names.get(GameState.sky.engine_mode, GameState.sky.engine_mode))
			elbl.add_theme_font_size_override("font_size", 14)
			_inspector_vbox.add_child(elbl)
			var erow := GridContainer.new()
			erow.columns = 2
			erow.add_theme_constant_override("h_separation", 6)
			erow.add_theme_constant_override("v_separation", 6)
			for m in [["待机", "off"], ["紧急避撞", "evade_star"], ["恒温锚定", "stabilize"], ["星际逃逸", "escape"]]:
				var mb := Button.new()
				mb.text = str(m[0])
				mb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
				var mode_id := str(m[1])
				if GameState.sky.engine_mode == mode_id:
					UIStyleKitScript.apply_button_accent(mb, UIStyleKitScript.COLOR_CYAN, 0.30, 10.0, 5.0)
				else:
					UIStyleKitScript.apply_compact_button(mb, 14, 10.0, 5.0)
				mb.pressed.connect(func(): GameState.set_engine_mode(mode_id))
				erow.add_child(mb)
			_inspector_vbox.add_child(erow)
		_fit_panel_height(_inspector_panel)
		call_deferred("_sync_hud_positions")
		return

	if _selected_site_id >= 0:
		var info := GameState.describe_site(_selected_site_id)
		_inspector_panel.visible = true
		var hdr := Label.new()
		hdr.text = "%s（%.0f°, %.0f°）" % [str(info["terrain_name"]), float(info["lat"]), float(info["lon"])]
		hdr.add_theme_font_size_override("font_size", 17)
		hdr.add_theme_color_override("font_color", UIStyleKitScript.COLOR_CYAN)
		_inspector_vbox.add_child(hdr)
		var detail := Label.new()
		var terr_s := "疆域内（可建造）" if bool(info["in_territory"]) else ("远望可见（建村落扩张至此）" if bool(info["visible"]) else "未知迷雾")
		var dep_s := str(info["deposit_name"]) if bool(info["visible"]) else "未知"
		detail.text = "状态：%s\n资源点：%s" % [terr_s, dep_s]
		detail.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		detail.add_theme_font_size_override("font_size", 14)
		_inspector_vbox.add_child(detail)
		if bool(info["ruin"]) and bool(info["visible"]):
			var exc := _selected_site_id in GameState.progression.ruins_excavated
			var rbtn := Button.new()
			UIStyleKitScript.apply_compact_button(rbtn, 14, 10.0, 6.0)
			if exc:
				rbtn.text = "✓ 前代遗迹已发掘"
				rbtn.disabled = true
			elif bool(info["in_territory"]):
				rbtn.text = "发掘前代遗迹（消耗 15 食物）"
				rbtn.pressed.connect(func(): GameState.excavate_ruin(_selected_site_id))
			else:
				rbtn.text = "前代遗迹（扩张疆域后可发掘）"
				rbtn.disabled = true
			_inspector_vbox.add_child(rbtn)
		_fit_panel_height(_inspector_panel)
		call_deferred("_sync_hud_positions")
		return

	_inspector_panel.visible = false


# ── 大覆盖层控制 ────────────────────────────────────

func _toggle_modal(p_modal: Dictionary, p_refresh: Callable) -> void:
	var will_show := not bool(p_modal["root"].visible)
	_close_any_modal()
	if will_show:
		p_modal["root"].visible = true
		p_refresh.call()


func _close_any_modal() -> bool:
	var closed := false
	for m in [_tech_modal, _chronicle_modal, _event_modal, _rebirth_modal, _dev_modal]:
		if not m.is_empty() and m["root"].visible:
			m["root"].visible = false
			closed = true
	return closed


func _on_cycle_reborn(p_civ_num: int, p_report: Dictionary) -> void:
	_close_any_modal()
	(_rebirth_modal["title"] as Label).text = "第 %d 号文明在焦土中苏醒" % p_civ_num
	var body: VBoxContainer = _rebirth_modal["body"]
	_clear_children(body)
	var msg := Label.new()
	msg.text = "第 %d 号文明因「%s」封存火种。\n\n在地下火种库沉睡 %d 天后，下一段恒纪元降临，%d 名火种同胞重新浸泡苏醒。\n\n• 全部已掌握的科技认知得以延续\n• 地下掩体与深层设施幸存，地表 %d 处建筑风化或化作我方前代遗存\n• 点击地图上新出现的文明遗迹，可回收前代合金与知识！" % [
		int(p_report.get("old_civ", p_civ_num - 1)),
		str(p_report.get("cause", "大浩劫")),
		int(p_report.get("slept_days", 0)),
		int(p_report.get("survivors", 15)),
		int(p_report.get("ruined_count", 0)),
	]
	msg.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	msg.add_theme_font_size_override("font_size", 16)
	body.add_child(msg)
	var ok_btn := Button.new()
	ok_btn.text = "点燃第 %d 号文明的新火种" % p_civ_num
	ok_btn.custom_minimum_size = Vector2(0, 46)
	ok_btn.add_theme_font_size_override("font_size", 16)
	UIStyleKitScript.apply_button_accent(ok_btn, UIStyleKitScript.COLOR_EMERALD, 0.28, 12.0, 6.0)
	ok_btn.pressed.connect(func(): _rebirth_modal["root"].visible = false)
	body.add_child(ok_btn)
	_rebirth_modal["root"].visible = true
	_refresh_all()


func _refresh_tech_modal() -> void:
	HudPanelsScript.rebuild_tech_overlay(
		_tech_modal["body"],
		func(tid: String):
			GameState.queue_research(tid)
			_refresh_tech_modal(),
		func(tid: String):
			GameState.dequeue_research(tid)
			_refresh_tech_modal()
	)


func _refresh_chronicle_modal() -> void:
	HudPanelsScript.rebuild_chronicle_overlay(_chronicle_modal["body"], func():
		_chronicle_modal["root"].visible = false
		HudPanelsScript.rebuild_ending_overlay(_victory_modal["body"], true, func():
			_victory_modal["root"].visible = false
		, _return_to_menu)
		_victory_modal["root"].visible = true
	)


func _refresh_pending_event() -> void:
	var ev := GameState.get_pending_event()
	_event_alert_btn.visible = not ev.is_empty()
	if not ev.is_empty():
		_event_alert_btn.text = "⚠ 待决事件：%s" % str(ev.get("title", ""))
		var key := "%s_%d" % [str(ev.get("id", "")), int(ev.get("day", 0))]
		if key != _event_popup_shown_id:
			_event_popup_shown_id = key
			_open_event_modal()
	elif _event_modal["root"].visible:
		_event_modal["root"].visible = false


func _open_event_modal() -> void:
	var ev := GameState.get_pending_event()
	if ev.is_empty():
		return
	_close_any_modal()
	(_event_modal["title"] as Label).text = str(ev.get("title", "文明抉择"))
	HudPanelsScript.rebuild_event_overlay(_event_modal["body"], ev, func(cid: String):
		var res := GameState.resolve_event(cid)
		if res["ok"]:
			_event_modal["root"].visible = false
	)
	_event_modal["root"].visible = true


func _refresh_endings() -> void:
	if GameState.is_game_over():
		if not _gameover_modal["root"].visible:
			_close_any_modal()
			HudPanelsScript.rebuild_ending_overlay(_gameover_modal["body"], false, func(): pass, _return_to_menu)
			_gameover_modal["root"].visible = true


func _refresh_dev_modal() -> void:
	var body: VBoxContainer = _dev_modal["body"]
	_clear_children(body)
	for entry in [
		["+5000 全资源与天象数据", func(): GameState.developer_grant_resources(5000.0)],
		["解锁全部科技（含驭星）", func(): GameState.developer_unlock_all_techs()],
		["+100 清醒人口", func(): GameState.developer_add_population(100.0)],
		["推进 100 游戏天", func(): GameState.advance_days(100.0)],
	]:
		var b := Button.new()
		b.text = str(entry[0])
		b.pressed.connect(entry[1])
		body.add_child(b)


func _toggle_territory_view() -> void:
	_territory_view_on = not _territory_view_on
	_globe.set_territory_view(_territory_view_on)
	if _territory_view_on:
		UIStyleKitScript.apply_button_accent(_territory_btn, UIStyleKitScript.COLOR_EMERALD, 0.30, 10.0, 5.0)
	else:
		UIStyleKitScript.clear_button_accent(_territory_btn)
		UIStyleKitScript.apply_compact_button(_territory_btn, 14, 10.0, 5.0)


func _open_starmap() -> void:
	get_tree().change_scene_to_file("res://scenes/starmap/starmap_view.tscn")


func _open_game_menu() -> void:
	if not GameState.paused:
		GameState.toggle_pause()
	get_tree().change_scene_to_file("res://scenes/game/game_menu.tscn")


func _return_to_menu() -> void:
	GameState.reset()
	get_tree().change_scene_to_file("res://scenes/main_menu/initial_menu.tscn")
