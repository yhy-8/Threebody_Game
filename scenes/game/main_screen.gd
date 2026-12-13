extends Control
## 第一版主界面：
## - 全屏写实 Cube-Sphere 3D 星球（6,534 块 128×128 / 726 大区 / 1.07 亿格）+ 无缝区域锁定微操视角；
## - 严格 3 层信息分层 HUD（顶栏 46px + 中部留白工作区 + 底部自适应 Dock，数学保证零重叠零裁切）；
## - 第 1 层常驻精简关键指标，第 2 层按需展开态势抽屉与可滚动右侧检视器，第 3 层全屏科技/编年/终局模态层。

const UIStyleKitScript = preload("res://scripts/ui/ui_style_kit.gd")
const CubeSphereMapScript = preload("res://scripts/sim/cube_sphere_map.gd")
const SkyModelScript = preload("res://scripts/sim/sky_model.gd")
const ForecastBarScript = preload("res://scenes/game/hud/forecast_bar.gd")
const HudPanelsScript = preload("res://scenes/game/hud/hud_panels.gd")

var _globe: Control
var _hud: Control

# 第 1 层：统一顶栏（单行永不重叠）
var _top_bar: PanelContainer
var _res_strip: HBoxContainer
var _sky_lbl: Label
var _forecast_bar: Control
var _date_lbl: Label
var _pause_btn: Button
var _warp_btn: Button
var _speed_btns: Dictionary = {}
var _cam_mode_btn: Button
var _dev_btn: Button

# 第 2 层：中部工作区（左侧可折叠态势抽屉 + 右侧可滚动检视器）
var _mid_row: HBoxContainer
var _alert_pill_btn: Button
var _drawer_panel: PanelContainer
var _drawer_net_lbl: Label
var _drawer_water_lbl: Label
var _drawer_em_lbl: Label
var _drawer_alerts_vb: VBoxContainer
var _drawer_msgs_vb: VBoxContainer
var _drawer_open: bool = false

var _inspector_panel: PanelContainer
var _inspector_vbox: VBoxContainer

# 第 1 层：统一底栏（左人口 + 中建造/铺网 + 右快捷入口，使用 HBox 数学防重叠）
var _bottom_dock: HBoxContainer
var _pop_card: PanelContainer
var _pop_line1: Label
var _pop_line2: Label
var _pop_line3: Label

# 缺氧风格专业分析视图切换条（实景/电网/水网/温度/辐射/物流/通信，快捷键 F1~F7）
var _overlay_bar: PanelContainer
var _overlay_btns: Dictionary = {}
var _overlay_legend: PanelContainer
var _overlay_legend_lbl: Label
var _active_overlay: String = "normal"

var _build_card: PanelContainer
var _build_cats: HBoxContainer
var _build_cards: HBoxContainer
var _dock_card: PanelContainer

var _placement_banner: PanelContainer
var _placement_lbl: Label

# 开局选址引导条
var _found_panel: PanelContainer
var _found_info_lbl: Label
var _found_selected_tid: int = -1

# 第 3 层：模态覆盖层
var _tech_modal: Dictionary = {}
var _chronicle_modal: Dictionary = {}
var _victory_modal: Dictionary = {}
var _gameover_modal: Dictionary = {}
var _dev_modal: Dictionary = {}
var _alert_border: ReferenceRect

# 交互状态
var _active_tab: String = "survival"
var _place_mode: String = ""
var _place_id: String = ""
var _line_source_hub_id: int = -1
var _selected_bid: int = -1
var _selected_line_id: int = -1
var _selected_tid: int = -1
var _pulse_time: float = 0.0
var _victory_shown: bool = false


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
		_globe.set_highlight_tiles(cands)
		if not cands.is_empty():
			_found_selected_tid = cands[0]
			_globe.focus_tile(_found_selected_tid, true, 1320.0)
		_globe.play_intro_zoom()
	else:
		if GameState.locked_region_id >= 0:
			_globe.lock_region(GameState.locked_region_id, 24.0)
		else:
			_globe.focus_tile(GameState.sim.founded_tid, true, 980.0)
	_refresh_all()


func _process(p_delta: float) -> void:
	_pulse_time += p_delta
	if not GameState.game_started or GameState.sky == null:
		return
	_globe.set_sky(GameState.get_bodies_snapshot(), SkyModelScript.PLANET_INDEX, GameState.sky.get_rotation_deg())
	var climate: Dictionary = GameState.sky.get_climate()
	var shield := GameState.sim.active_shield_strength if GameState.sim != null else 0.0
	_globe.set_climate_and_shield(climate, shield)
	var sev := float(climate.get("severity", 0.0))
	if _alert_border != null:
		_alert_border.visible = sev > 1.0
		if sev > 1.0:
			_alert_border.border_color = Color(1.0, 0.24, 0.20, 0.35 + 0.35 * absf(sin(_pulse_time * 4.5)))


func _connect_signals() -> void:
	GameState.state_updated.connect(_refresh_all)
	EventBus.sky_phase_changed.connect(func(p: String):
		if p == SkyModelScript.PHASE_CHAOTIC:
			_globe.trigger_shake(0.55)
	)
	EventBus.cosmic_cataclysm.connect(func(k: String, _info: Dictionary):
		_globe.trigger_shake(0.9 if k == "merger" else 0.45)
	)
	EventBus.game_over.connect(func(_r: String): _refresh_endings())
	EventBus.victory_achieved.connect(func(_v: String): _refresh_endings())
	_globe.tile_clicked.connect(_on_tile_clicked)
	_globe.building_clicked.connect(_on_building_clicked)
	_globe.line_clicked.connect(_on_line_clicked)
	_globe.region_double_clicked.connect(func(rid: int): _lock_region(rid))
	_globe.region_lock_changed.connect(_on_region_lock_changed)
	_globe.empty_clicked.connect(_on_empty_clicked)


func _unhandled_key_input(p_event: InputEvent) -> void:
	if not p_event is InputEventKey:
		return
	var ke := p_event as InputEventKey
	if not ke.pressed or ke.echo:
		return
	if ke.keycode == KEY_ESCAPE:
		if not _place_mode.is_empty():
			_cancel_placement()
			get_viewport().set_input_as_handled()
			return
		for m in [_tech_modal, _chronicle_modal, _victory_modal, _dev_modal]:
			if not m.is_empty() and (m["root"] as Control).visible:
				(m["root"] as Control).visible = false
				get_viewport().set_input_as_handled()
				return
		if _active_overlay != "normal":
			_set_overlay_mode("normal")
			get_viewport().set_input_as_handled()
			return
		if _globe.is_region_locked():
			_globe.unlock_region()
			get_viewport().set_input_as_handled()
			return
		return
	if not GameState.is_founded():
		return
	match ke.keycode:
		KEY_F1:
			_set_overlay_mode("normal")
			get_viewport().set_input_as_handled()
		KEY_F2:
			_toggle_overlay_mode("power")
			get_viewport().set_input_as_handled()
		KEY_F3:
			_toggle_overlay_mode("water")
			get_viewport().set_input_as_handled()
		KEY_F4:
			_toggle_overlay_mode("thermal")
			get_viewport().set_input_as_handled()
		KEY_F5:
			_toggle_overlay_mode("radiation")
			get_viewport().set_input_as_handled()
		KEY_F6:
			_toggle_overlay_mode("logistics")
			get_viewport().set_input_as_handled()
		KEY_F7:
			_toggle_overlay_mode("comm")
			get_viewport().set_input_as_handled()
		KEY_N:
			_toggle_drawer()
			get_viewport().set_input_as_handled()
		KEY_R:
			_toggle_region_lock()
			get_viewport().set_input_as_handled()
		KEY_T:
			_toggle_modal(_tech_modal, _refresh_tech_modal)
			get_viewport().set_input_as_handled()
		KEY_L:
			_toggle_modal(_chronicle_modal, _refresh_chronicle_modal)
			get_viewport().set_input_as_handled()
		KEY_M:
			get_tree().change_scene_to_file("res://scenes/starmap/starmap_view.tscn")
			get_viewport().set_input_as_handled()
		KEY_F:
			_globe.focus_tile(GameState.sim.founded_tid, false, 16.0 if _globe.is_region_locked() else 980.0)
			get_viewport().set_input_as_handled()
		KEY_EQUAL, KEY_KP_ADD:
			GameState.step_speed(1)
			get_viewport().set_input_as_handled()
		KEY_MINUS, KEY_KP_SUBTRACT:
			GameState.step_speed(-1)
			get_viewport().set_input_as_handled()


# ── 构建严格 3 层零重叠 HUD ──────────────────────────────

func _build_hud() -> void:
	_alert_border = ReferenceRect.new()
	_alert_border.set_anchors_preset(Control.PRESET_FULL_RECT)
	_alert_border.border_width = 4.0
	_alert_border.editor_only = false
	_alert_border.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_alert_border.visible = false
	_hud.add_child(_alert_border)

	# 根容器：上顶栏 + 中工作区（弹性撑开）+ 下底栏，数学保证任何分辨率永不重叠！
	var root_margin := MarginContainer.new()
	root_margin.name = "HudSafeFrame"
	root_margin.set_anchors_preset(Control.PRESET_FULL_RECT)
	root_margin.add_theme_constant_override("margin_left", 10)
	root_margin.add_theme_constant_override("margin_right", 10)
	root_margin.add_theme_constant_override("margin_top", 8)
	root_margin.add_theme_constant_override("margin_bottom", 8)
	root_margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hud.add_child(root_margin)

	var root_vb := VBoxContainer.new()
	root_vb.add_theme_constant_override("separation", 8)
	root_vb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root_margin.add_child(root_vb)

	# ── 1. 统一精简顶栏（Layer 1，单行 44px） ──────────────
	_top_bar = _make_card(Color(0.24, 0.46, 0.72, 0.85), 0, Color(0.045, 0.075, 0.13, 0.90))
	_top_bar.name = "TopBar"
	var top_hb := HBoxContainer.new()
	top_hb.add_theme_constant_override("separation", 10)
	_top_bar.add_child(top_hb)

	_res_strip = HBoxContainer.new()
	_res_strip.add_theme_constant_override("separation", 4)
	top_hb.add_child(_res_strip)

	var top_spacer_l := Control.new(); top_spacer_l.size_flags_horizontal = Control.SIZE_EXPAND_FILL; top_spacer_l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	top_hb.add_child(top_spacer_l)

	var sky_hb := HBoxContainer.new(); sky_hb.add_theme_constant_override("separation", 8)
	_sky_lbl = Label.new(); _sky_lbl.add_theme_font_size_override("font_size", 13)
	_forecast_bar = ForecastBarScript.new()
	sky_hb.add_child(_sky_lbl); sky_hb.add_child(_forecast_bar)
	top_hb.add_child(sky_hb)

	var top_spacer_r := Control.new(); top_spacer_r.size_flags_horizontal = Control.SIZE_EXPAND_FILL; top_spacer_r.mouse_filter = Control.MOUSE_FILTER_IGNORE
	top_hb.add_child(top_spacer_r)

	var ctrl_hb := HBoxContainer.new(); ctrl_hb.add_theme_constant_override("separation", 4)
	_date_lbl = Label.new(); _date_lbl.add_theme_font_size_override("font_size", 13)
	ctrl_hb.add_child(_date_lbl)
	_pause_btn = Button.new(); _pause_btn.text = "▶"
	UIStyleKitScript.apply_compact_button(_pause_btn, 12, 7.0, 3.0)
	_pause_btn.pressed.connect(func(): GameState.toggle_pause())
	ctrl_hb.add_child(_pause_btn)
	for sp in GameState.SPEED_OPTIONS:
		var sb := Button.new(); sb.text = "%dx" % int(sp)
		UIStyleKitScript.apply_compact_button(sb, 12, 5.0, 3.0)
		sb.pressed.connect(func(): GameState.set_time_scale(sp))
		ctrl_hb.add_child(sb); _speed_btns[sp] = sb
	_warp_btn = Button.new(); _warp_btn.text = "32x"
	UIStyleKitScript.apply_compact_button(_warp_btn, 12, 5.0, 3.0)
	_warp_btn.pressed.connect(func(): GameState.set_standby_warp(not GameState.standby_warp_active))
	ctrl_hb.add_child(_warp_btn)

	_cam_mode_btn = Button.new(); _cam_mode_btn.text = "◎ 区域微操(R)"
	UIStyleKitScript.apply_button_accent(_cam_mode_btn, UIStyleKitScript.COLOR_CYAN, 0.22, 7.0, 3.0)
	_cam_mode_btn.pressed.connect(_toggle_region_lock)
	ctrl_hb.add_child(_cam_mode_btn)

	var orbit_btn := Button.new(); orbit_btn.text = "✦ 轨道(M)"
	UIStyleKitScript.apply_compact_button(orbit_btn, 12, 7.0, 3.0)
	orbit_btn.pressed.connect(func(): get_tree().change_scene_to_file("res://scenes/starmap/starmap_view.tscn"))
	ctrl_hb.add_child(orbit_btn)

	_dev_btn = Button.new(); _dev_btn.text = "DEV"; _dev_btn.visible = false
	UIStyleKitScript.apply_compact_button(_dev_btn, 11, 5.0, 3.0)
	_dev_btn.pressed.connect(func(): _toggle_modal(_dev_modal, _refresh_dev_modal))
	ctrl_hb.add_child(_dev_btn)

	var menu_btn := Button.new(); menu_btn.text = "☰"
	UIStyleKitScript.apply_compact_button(menu_btn, 13, 7.0, 3.0)
	menu_btn.pressed.connect(func():
		if not GameState.paused:
			GameState.toggle_pause()
		get_tree().change_scene_to_file("res://scenes/game/game_menu.tscn")
	)
	ctrl_hb.add_child(menu_btn)
	top_hb.add_child(ctrl_hb)
	root_vb.add_child(_top_bar)

	# ── 2. 中部留白工作区（左可折叠抽屉 + 中透明3D视野 + 右可滚动检视器） ──
	_mid_row = HBoxContainer.new()
	_mid_row.name = "MiddleWorkspace"
	_mid_row.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_mid_row.add_theme_constant_override("separation", 10)
	_mid_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root_vb.add_child(_mid_row)

	# 左侧：极简可折叠态势胶囊 + Layer 2 抽屉
	var left_vb := VBoxContainer.new()
	left_vb.custom_minimum_size = Vector2(290, 0)
	left_vb.add_theme_constant_override("separation", 6)
	left_vb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_mid_row.add_child(left_vb)

	_alert_pill_btn = Button.new()
	_alert_pill_btn.name = "AlertDrawerToggle"
	_alert_pill_btn.text = "✓ 态势平稳 · 展开总览 (N)"
	_alert_pill_btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
	UIStyleKitScript.apply_compact_button(_alert_pill_btn, 12, 10.0, 5.0)
	_alert_pill_btn.pressed.connect(_toggle_drawer)
	left_vb.add_child(_alert_pill_btn)

	_drawer_panel = _make_card(UIStyleKitScript.COLOR_CYAN, 3, Color(0.045, 0.075, 0.135, 0.90))
	_drawer_panel.name = "TelemetryDrawer"
	_drawer_panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_drawer_panel.visible = false
	var d_scroll := ScrollContainer.new()
	d_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	d_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_drawer_panel.add_child(d_scroll)
	var d_vb := VBoxContainer.new()
	d_vb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	d_vb.add_theme_constant_override("separation", 8)
	d_scroll.add_child(d_vb)

	d_vb.add_child(UIStyleKitScript.make_section_header("六大网络态势", UIStyleKitScript.COLOR_CYAN))
	_drawer_net_lbl = Label.new(); _drawer_net_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART; _drawer_net_lbl.add_theme_font_size_override("font_size", 12)
	d_vb.add_child(_drawer_net_lbl)

	d_vb.add_child(UIStyleKitScript.make_section_header("电磁波频谱与水循环", Color(0.45, 0.85, 1.0)))
	_drawer_em_lbl = Label.new(); _drawer_em_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART; _drawer_em_lbl.add_theme_font_size_override("font_size", 12)
	_drawer_water_lbl = Label.new(); _drawer_water_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART; _drawer_water_lbl.add_theme_font_size_override("font_size", 12)
	d_vb.add_child(_drawer_em_lbl); d_vb.add_child(_drawer_water_lbl)

	d_vb.add_child(UIStyleKitScript.make_section_header("实时物理告警（无预设事件）", UIStyleKitScript.COLOR_AMBER))
	_drawer_alerts_vb = VBoxContainer.new(); _drawer_alerts_vb.add_theme_constant_override("separation", 4)
	d_vb.add_child(_drawer_alerts_vb)

	d_vb.add_child(UIStyleKitScript.make_section_header("最近日志", UIStyleKitScript.COLOR_MUTED))
	_drawer_msgs_vb = VBoxContainer.new(); _drawer_msgs_vb.add_theme_constant_override("separation", 3)
	d_vb.add_child(_drawer_msgs_vb)
	left_vb.add_child(_drawer_panel)

	# 中部留白工作区：顶部居中缺氧风格专业分析视图栏 + 100% 透出 3D 星球 + 底部放置提示条
	var mid_center_vb := VBoxContainer.new()
	mid_center_vb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	mid_center_vb.size_flags_vertical = Control.SIZE_EXPAND_FILL
	mid_center_vb.add_theme_constant_override("separation", 5)
	mid_center_vb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_mid_row.add_child(mid_center_vb)

	var ov_center := CenterContainer.new()
	ov_center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_overlay_bar = _make_card(Color(0.24, 0.46, 0.72, 0.80), 0, Color(0.045, 0.075, 0.135, 0.86))
	_overlay_bar.name = "OverlayBar"
	var ov_hb := HBoxContainer.new()
	ov_hb.add_theme_constant_override("separation", 4)
	_overlay_bar.add_child(ov_hb)
	for entry in [
		["normal", "实景 F1", UIStyleKitScript.COLOR_CYAN],
		["power", "电网 F2", Color(1.0, 0.86, 0.24)],
		["water", "水网 F3", Color(0.24, 0.82, 1.0)],
		["thermal", "温度 F4", Color(1.0, 0.46, 0.20)],
		["radiation", "辐射 F5", Color(0.76, 0.96, 0.22)],
		["logistics", "物流 F6", Color(0.96, 0.72, 0.24)],
		["comm", "通信 F7", Color(0.78, 0.50, 1.0)],
	]:
		var oid := str(entry[0])
		var ob := Button.new()
		ob.text = str(entry[1])
		UIStyleKitScript.apply_compact_button(ob, 11, 6.0, 2.0)
		ob.pressed.connect(func(): _toggle_overlay_mode(oid) if oid != "normal" else _set_overlay_mode("normal"))
		ov_hb.add_child(ob)
		_overlay_btns[oid] = {"btn": ob, "col": entry[2]}
	ov_center.add_child(_overlay_bar)
	mid_center_vb.add_child(ov_center)

	var leg_center := CenterContainer.new()
	leg_center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_overlay_legend = _make_card(UIStyleKitScript.COLOR_CYAN, 0, Color(0.045, 0.075, 0.135, 0.88))
	_overlay_legend.name = "OverlayLegend"
	_overlay_legend.visible = false
	_overlay_legend_lbl = Label.new()
	_overlay_legend_lbl.add_theme_font_size_override("font_size", 11)
	_overlay_legend.add_child(_overlay_legend_lbl)
	leg_center.add_child(_overlay_legend)
	mid_center_vb.add_child(leg_center)

	var mid_push := Control.new(); mid_push.size_flags_vertical = Control.SIZE_EXPAND_FILL; mid_push.mouse_filter = Control.MOUSE_FILTER_IGNORE
	mid_center_vb.add_child(mid_push)

	_placement_banner = _make_card(UIStyleKitScript.COLOR_EMERALD, 0, Color(0.05, 0.12, 0.14, 0.92))
	_placement_banner.name = "PlacementBanner"
	_placement_banner.visible = false
	_placement_lbl = Label.new(); _placement_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER; _placement_lbl.add_theme_font_size_override("font_size", 13)
	_placement_banner.add_child(_placement_lbl)
	mid_center_vb.add_child(_placement_banner)

	# 开局选址横幅放在中部底端（选址完成后隐藏，绝不与底栏共存）
	_found_panel = _make_card(UIStyleKitScript.COLOR_CYAN, 0, Color(0.05, 0.09, 0.16, 0.94))
	_found_panel.name = "FoundingPanel"
	var fvb := VBoxContainer.new(); fvb.add_theme_constant_override("separation", 6)
	_found_panel.add_child(fvb)
	var ft := Label.new(); ft.text = "选择 Cube-Sphere 文明发源地（6,534 块 128×128 · 726 大区 · 逾 1 亿格，蓝圈为推荐起点）"
	ft.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER; ft.add_theme_font_size_override("font_size", 15); ft.add_theme_color_override("font_color", UIStyleKitScript.COLOR_CYAN)
	fvb.add_child(ft)
	_found_info_lbl = Label.new(); _found_info_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER; _found_info_lbl.add_theme_font_size_override("font_size", 13)
	fvb.add_child(_found_info_lbl)
	var fbtn := Button.new(); fbtn.name = "ConfirmFoundButton"
	fbtn.text = "在此确立发源地并锁定区域微操（指挥中心 + 居所 + 物质/送人/通信初始中心）"
	fbtn.custom_minimum_size = Vector2(0, 38)
	UIStyleKitScript.apply_button_accent(fbtn, UIStyleKitScript.COLOR_EMERALD, 0.30, 12.0, 6.0)
	fbtn.pressed.connect(_on_confirm_found)
	fvb.add_child(fbtn)
	mid_center_vb.add_child(_found_panel)

	# 右侧：严格限定在中部高度内的可滚动检视器（永不越界重叠！）
	_inspector_panel = _make_card(UIStyleKitScript.COLOR_CYAN, 3, Color(0.045, 0.075, 0.135, 0.92))
	_inspector_panel.name = "RightInspector"
	_inspector_panel.custom_minimum_size = Vector2(328, 0)
	_inspector_panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_inspector_panel.visible = false
	var i_scroll := ScrollContainer.new()
	i_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	i_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_inspector_panel.add_child(i_scroll)
	_inspector_vbox = VBoxContainer.new()
	_inspector_vbox.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_inspector_vbox.add_theme_constant_override("separation", 7)
	i_scroll.add_child(_inspector_vbox)
	_mid_row.add_child(_inspector_panel)

	# ── 3. 统一底部自适应 Dock（左人口 + 中建造 + 右入口，永不撞车） ──
	_bottom_dock = HBoxContainer.new()
	_bottom_dock.name = "BottomDock"
	_bottom_dock.add_theme_constant_override("separation", 8)
	_bottom_dock.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root_vb.add_child(_bottom_dock)

	# 底左：紧凑文明人口卡（脱水/浸泡操作归属「脱水浸泡中心」建筑检视器，不再越界占驻主底栏！）
	_pop_card = _make_card(UIStyleKitScript.COLOR_EMERALD, 3, Color(0.045, 0.075, 0.13, 0.90))
	_pop_card.name = "PopulationCard"
	_pop_card.custom_minimum_size = Vector2(246, 0)
	var pvb := VBoxContainer.new(); pvb.add_theme_constant_override("separation", 4)
	_pop_card.add_child(pvb)
	_pop_line1 = Label.new(); _pop_line1.add_theme_font_size_override("font_size", 13)
	_pop_line2 = Label.new(); _pop_line2.add_theme_font_size_override("font_size", 12); _pop_line2.add_theme_color_override("font_color", UIStyleKitScript.COLOR_TEXT)
	_pop_line3 = Label.new(); _pop_line3.add_theme_font_size_override("font_size", 11); _pop_line3.add_theme_color_override("font_color", UIStyleKitScript.COLOR_MUTED)
	pvb.add_child(_pop_line1); pvb.add_child(_pop_line2); pvb.add_child(_pop_line3)
	_bottom_dock.add_child(_pop_card)

	# 底中：自适应建造/铺网/蓝图工具条（随窗口宽度平滑伸缩）
	_build_card = _make_card(Color(0.24, 0.44, 0.68, 0.85), 0, Color(0.045, 0.075, 0.13, 0.90))
	_build_card.name = "BuildDock"
	_build_card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var bvb := VBoxContainer.new(); bvb.add_theme_constant_override("separation", 4)
	_build_card.add_child(bvb)
	var cat_scroll := ScrollContainer.new(); cat_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED; cat_scroll.custom_minimum_size = Vector2(0, 28)
	_build_cats = HBoxContainer.new(); _build_cats.add_theme_constant_override("separation", 4)
	cat_scroll.add_child(_build_cats); bvb.add_child(cat_scroll)
	var card_scroll := ScrollContainer.new(); card_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED; card_scroll.custom_minimum_size = Vector2(0, 56)
	_build_cards = HBoxContainer.new(); _build_cards.add_theme_constant_override("separation", 5)
	card_scroll.add_child(_build_cards); bvb.add_child(card_scroll)
	_bottom_dock.add_child(_build_card)

	# 底右：紧凑 2×2 面板入口
	_dock_card = _make_card(Color(0.24, 0.44, 0.68, 0.85), 0, Color(0.045, 0.075, 0.13, 0.90))
	_dock_card.name = "QuickDock"
	var dg := GridContainer.new(); dg.columns = 2; dg.add_theme_constant_override("h_separation", 5); dg.add_theme_constant_override("v_separation", 5)
	_dock_card.add_child(dg)
	for entry in [
		["N 态势", func(): _toggle_drawer()],
		["T 科技", func(): _toggle_modal(_tech_modal, _refresh_tech_modal)],
		["L 编年", func(): _toggle_modal(_chronicle_modal, _refresh_chronicle_modal)],
		["F 首都", func(): if GameState.is_founded(): _globe.focus_tile(GameState.sim.founded_tid, false, 16.0 if _globe.is_region_locked() else 980.0)],
	]:
		var btn := Button.new(); btn.text = str(entry[0]); btn.custom_minimum_size = Vector2(78, 34)
		UIStyleKitScript.apply_compact_button(btn, 12, 6.0, 3.0)
		btn.pressed.connect(entry[1])
		dg.add_child(btn)
	_bottom_dock.add_child(_dock_card)

	# Layer 3 覆盖模态层（科技树采用缺氧风格宽幅节点连线画布）
	_tech_modal = HudPanelsScript.make_overlay_shell("TechOverlay", "多维科技树（无时代硬门禁 · 节点依赖连线）", Vector2(1140, 620), func(): _tech_modal["root"].visible = false)
	_hud.add_child(_tech_modal["root"])
	_chronicle_modal = HudPanelsScript.make_overlay_shell("ChronicleOverlay", "三体文明编年史", Vector2(820, 560), func(): _chronicle_modal["root"].visible = false)
	_hud.add_child(_chronicle_modal["root"])
	_victory_modal = HudPanelsScript.make_overlay_shell("VictoryOverlay", "文明史诗终章", Vector2(600, 0), func(): _victory_modal["root"].visible = false)
	_hud.add_child(_victory_modal["root"])
	_gameover_modal = HudPanelsScript.make_overlay_shell("GameOverOverlay", "文明终结 · 墓志铭", Vector2(600, 0), func(): pass)
	(_gameover_modal["close"] as Button).visible = false
	_hud.add_child(_gameover_modal["root"])
	_dev_modal = HudPanelsScript.make_overlay_shell("DeveloperOverlay", "开发者工具", Vector2(420, 0), func(): _dev_modal["root"].visible = false)
	_hud.add_child(_dev_modal["root"])


# ── 全量刷新 ────────────────────────────────────────

func _refresh_all() -> void:
	if not GameState.game_started or GameState.sky == null or GameState.sim == null:
		return
	var founded := GameState.is_founded()
	_found_panel.visible = not founded
	_bottom_dock.visible = founded
	_alert_pill_btn.visible = founded
	_overlay_bar.visible = founded
	if not founded:
		_overlay_legend.visible = false
		_drawer_panel.visible = false
		_inspector_panel.visible = false
	else:
		_globe.set_highlight_tiles([])
	_dev_btn.visible = GameState.developer_mode
	_refresh_overlay_bar()

	_globe.sync_world(GameState.sim.buildings, GameState.net)
	_globe.set_selected_building(_selected_bid)

	# 顶栏天象与时间
	var sv := GameState.get_sky_view()
	var cl: Dictionary = sv.get("climate", {})
	var temp_txt := "蒙昧期" if GameState.sim.alert_tier <= 0 else ("%.1f°C · %.1fmSv" % [float(cl.get("temperature", 18.0)), float(cl.get("radiation", 0.4))])
	_sky_lbl.text = "恒星×%d %s · %s" % [int(sv.get("alive_stars", 3)), str(sv.get("title", "")), temp_txt]
	_forecast_bar.set_forecast(GameState.get_forecast_view())

	_date_lbl.text = "Y%d D%d" % [int(sv.get("year", 1)), int(floor(GameState.game_time))]
	_pause_btn.text = "▶" if GameState.paused else "⏸"
	for sp in _speed_btns:
		var btn: Button = _speed_btns[sp]
		if not GameState.standby_warp_active and absf(float(sp) - GameState.time_scale) < 0.2:
			UIStyleKitScript.apply_button_accent(btn, UIStyleKitScript.COLOR_CYAN, 0.28, 5.0, 3.0)
		else:
			UIStyleKitScript.apply_compact_button(btn, 12, 5.0, 3.0)
	if GameState.standby_warp_active:
		UIStyleKitScript.apply_button_accent(_warp_btn, UIStyleKitScript.COLOR_AMBER, 0.34, 5.0, 3.0)
	else:
		UIStyleKitScript.apply_compact_button(_warp_btn, 12, 5.0, 3.0)

	if _globe.is_region_locked():
		var reg := GameState.planet.get_region(_globe.get_locked_region_id())
		_cam_mode_btn.text = "◎ 退出区域[%s]" % str(reg.get("name", ""))
		UIStyleKitScript.apply_button_accent(_cam_mode_btn, UIStyleKitScript.COLOR_EMERALD, 0.30, 7.0, 3.0)
	else:
		_cam_mode_btn.text = "◎ 区域微操(R)"
		UIStyleKitScript.apply_button_accent(_cam_mode_btn, UIStyleKitScript.COLOR_CYAN, 0.22, 7.0, 3.0)

	if not founded:
		_clear(_res_strip)
		if _found_selected_tid >= 0:
			var info := GameState.describe_tile(_found_selected_tid)
			_found_info_lbl.text = "区域：%s · 地块(%d,%d) · %s · 矿藏：%s · 临河：%s" % [
				str(info["region_name"]), int(info["u"]), int(info["v"]),
				str(info["terrain_name"]), str(info["deposit_name"]), "是" if bool(info["near_river"]) else "否"
			]
		return

	_refresh_resources()
	_refresh_alert_pill_and_drawer()
	_refresh_population()
	_refresh_build_bar()
	_refresh_inspector()
	if (_tech_modal["root"] as Control).visible:
		_refresh_tech_modal()
	if (_chronicle_modal["root"] as Control).visible:
		_refresh_chronicle_modal()
	_refresh_endings()


func _refresh_resources() -> void:
	_clear(_res_strip)
	var short_names := {"food": "粮", "water": "水", "stone": "石", "metal": "金", "fuel": "燃", "alloy": "合"}
	for rid in ["food", "water", "stone", "metal", "fuel", "alloy"]:
		var rdef := GameState.data.get_resource(rid)
		var v := float(GameState.sim.resources.get(rid, 0.0))
		var rt := float(GameState.sim.net_rates.get(rid, 0.0))
		var badge := UIStyleKitScript.make_badge("%s %.0f" % [str(short_names[rid]), v], Color.html(str(rdef.get("color", "#88ccff"))))
		badge.tooltip_text = "%s：%.1f %s（净速率 %+.1f/天）" % [str(rdef["name"]), v, str(rdef["unit"]), rt]
		_res_strip.add_child(badge)


func _refresh_alert_pill_and_drawer() -> void:
	var als: Array = GameState.alerts.active_alerts if GameState.alerts != null else []
	if als.is_empty():
		_alert_pill_btn.text = "✓ 态势平稳 (L%d) · %s" % [GameState.sim.alert_tier, "收起" if _drawer_open else "展开态势(N)"]
		UIStyleKitScript.apply_compact_button(_alert_pill_btn, 12, 10.0, 5.0)
	else:
		var has_crit := false
		for a in als:
			if str(a["level"]) == "critical":
				has_crit = true
		_alert_pill_btn.text = "⚠ %d 项物理告警 (L%d) · %s" % [als.size(), GameState.sim.alert_tier, "收起" if _drawer_open else "展开(N)"]
		UIStyleKitScript.apply_button_accent(_alert_pill_btn, UIStyleKitScript.COLOR_CORAL if has_crit else UIStyleKitScript.COLOR_AMBER, 0.28, 10.0, 5.0)

	_drawer_panel.visible = _drawer_open
	if not _drawer_open:
		return

	var ns: Dictionary = GameState.net.network_summary
	var lines_txt: Array[String] = []
	for nt in ["material", "people", "comm", "water", "power", "thermal"]:
		var nd := GameState.data.get_network(nt)
		var st: Dictionary = ns.get(nt, {})
		lines_txt.append("%s：%d 中心 / %d 接入" % [str(nd["name"]), int(st.get("hubs", 0)), int(st.get("connected", 0))])
	lines_txt.append("移动小建筑：%d 支 · 阻路残骸：%d 处" % [GameState.net.moving_units.size(), GameState.net.wreck_count])
	_drawer_net_lbl.text = "\n".join(lines_txt)

	var ref_tid := GameState.sim.founded_tid
	var tinfo := GameState.describe_tile(ref_tid)
	_drawer_em_lbl.text = "首都区块电磁频谱：IR %.0f · VIS %.0f · UV %.1f · Xγ %.3f W/m²" % [
		float(tinfo["em_ir_wm2"]), float(tinfo["em_vis_wm2"]), float(tinfo["em_uv_wm2"]), float(tinfo["em_xray_wm2"])
	]
	_drawer_water_lbl.text = "全球 6,534 块水循环：水汽 %.0fkm³ · 降雨 %d · 降雪 %d · 结冰 %d · 干枯 %d" % [
		GameState.planet.atmo_vapor_m3 / 1000.0,
		GameState.planet.global_rain_blocks, GameState.planet.global_snow_blocks,
		GameState.planet.global_frozen_blocks, GameState.planet.global_dry_blocks
	]

	_clear(_drawer_alerts_vb)
	if als.is_empty():
		var l := Label.new(); l.text = "当前无异常物理告警"; l.add_theme_font_size_override("font_size", 12); l.add_theme_color_override("font_color", UIStyleKitScript.COLOR_EMERALD)
		_drawer_alerts_vb.add_child(l)
	else:
		for al in als:
			var l := Label.new(); l.text = "• " + str(al["text"]); l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART; l.add_theme_font_size_override("font_size", 12)
			l.add_theme_color_override("font_color", UIStyleKitScript.COLOR_CORAL if str(al["level"]) == "critical" else UIStyleKitScript.COLOR_AMBER)
			_drawer_alerts_vb.add_child(l)

	_clear(_drawer_msgs_vb)
	var msgs := GameState.recent_messages
	for i in range(maxi(0, msgs.size() - 6), msgs.size()):
		var m: Dictionary = msgs[i]
		var ml := Label.new(); ml.text = "[D%d] %s" % [int(m["day"]), str(m["text"])]
		ml.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART; ml.add_theme_font_size_override("font_size", 11); ml.add_theme_color_override("font_color", UIStyleKitScript.COLOR_MUTED)
		_drawer_msgs_vb.add_child(ml)


func _refresh_population() -> void:
	var s := GameState.sim
	_pop_line1.text = "存活 %d（历史累计 %d）" % [s.get_current_alive(), s.total_people_ever]
	_pop_line2.text = "居所 %d/%d · 干体 %d/%d · 指挥 %d醒/%d脱" % [
		s.awake_residents, s.get_housing_capacity(), s.dehydrated_pop, s.get_vault_capacity(),
		s.cc_awake_commanders, s.cc_dehydrated_commanders
	]
	_pop_line3.text = "随身缓存：口粮 %.1f 天 · 饮水 %.1f 天" % [s.person_food_buffer_days, s.person_water_buffer_days]


func _toggle_overlay_mode(p_mode: String) -> void:
	_set_overlay_mode("normal" if _active_overlay == p_mode else p_mode)


func _set_overlay_mode(p_mode: String) -> void:
	_active_overlay = p_mode
	_globe.set_overlay_mode(p_mode)
	_refresh_overlay_bar()


func _refresh_overlay_bar() -> void:
	for oid in _overlay_btns:
		var entry: Dictionary = _overlay_btns[oid]
		var btn: Button = entry["btn"]
		var col: Color = entry["col"]
		if oid == _active_overlay:
			UIStyleKitScript.apply_button_accent(btn, col, 0.34, 6.0, 2.0)
		else:
			UIStyleKitScript.apply_compact_button(btn, 11, 6.0, 2.0)
	if _active_overlay == "normal" or not GameState.is_founded():
		_overlay_legend.visible = false
		return
	_overlay_legend.visible = true
	var legends := {
		"power": "电网视图：金黄=输电线/发电与电网中心 · 绿=供电充足 · 橙=欠压 · 红=断电/损坏",
		"water": "水网视图：天蓝=输水管/取水与液态水区 · 冰白=结冰区 · 褐=干枯区 · 红=缺水/损坏",
		"thermal": "温度热力图：深蓝(-60°C) → 冰青(0°C) → 翠绿(20°C) → 炎黄(42°C) → 灼橙(72°C) → 致命红(>100°C)",
		"radiation": "电离辐射图：暗青(安全) → 翠绿(轻度) → 荧光黄绿(中度) → 紫红(高能致死，需磁层护盾)",
		"logistics": "物流与送人网：道路高对比 · 琥珀=物质网中心 · 翠绿=送人网/居所 · 青=跨网交换器 · 红=残骸",
		"comm": "通信网视图：紫罗兰=通信中心/光缆/无线天线 · 青=实时通信 · 琥珀=信使延迟 · 红=断联",
	}
	_overlay_legend_lbl.text = str(legends.get(_active_overlay, ""))


func _refresh_build_bar() -> void:
	_clear(_build_cats)
	var tabs := []
	for cat in GameState.data.categories:
		tabs.append({"id": str(cat["id"]), "name": str(cat["name"])})
	tabs.append({"id": "conduit", "name": "铺设线网"})
	tabs.append({"id": "blueprint", "name": "蓝图"})
	for tab in tabs:
		var tid := str(tab["id"])
		var btn := Button.new(); btn.text = str(tab["name"])
		if tid == _active_tab:
			UIStyleKitScript.apply_button_accent(btn, UIStyleKitScript.COLOR_CYAN, 0.30, 7.0, 2.0)
		else:
			UIStyleKitScript.apply_compact_button(btn, 12, 7.0, 2.0)
		btn.pressed.connect(func():
			_active_tab = tid
			_refresh_build_bar()
		)
		_build_cats.add_child(btn)

	_clear(_build_cards)
	if _active_tab == "conduit":
		for cid in GameState.data.conduit_order:
			var cdef := GameState.data.get_conduit(cid)
			var btn := Button.new()
			btn.text = "%s\n%s" % [str(cdef["name"]), GameState.data.format_cost(cdef.get("cost", {}))]
			btn.tooltip_text = str(cdef.get("description", ""))
			btn.custom_minimum_size = Vector2(110, 48)
			UIStyleKitScript.apply_compact_button(btn, 11, 5.0, 3.0)
			btn.pressed.connect(func(): _enter_placement("conduit", cid, 1))
			_build_cards.add_child(btn)
		return
	if _active_tab == "blueprint":
		if GameState.sim.blueprints.is_empty():
			var l := Label.new(); l.text = "点选建筑可「存蓝图」，随后在此一键铺设复用。"; l.add_theme_font_size_override("font_size", 12)
			_build_cards.add_child(l)
		else:
			for bp_name in GameState.sim.blueprints:
				var btn := Button.new()
				btn.text = "蓝图：%s (%d座)" % [str(bp_name), (GameState.sim.blueprints[bp_name] as Array).size()]
				btn.custom_minimum_size = Vector2(124, 48)
				UIStyleKitScript.apply_compact_button(btn, 11, 5.0, 3.0)
				btn.pressed.connect(func(): _enter_placement("blueprint", str(bp_name), 4))
				_build_cards.add_child(btn)
		return

	for item in GameState.get_buildable_list():
		if str(item["category"]) != _active_tab:
			continue
		var bid := str(item["id"])
		var sz := int(item["size"])
		var btn := Button.new()
		btn.text = "%s %d×%d\n%s" % [str(item["name"]), sz, sz, GameState.data.format_cost(item["cost"])]
		btn.tooltip_text = str(item["description"])
		btn.custom_minimum_size = Vector2(118, 48)
		btn.disabled = not bool(item["affordable"])
		UIStyleKitScript.apply_compact_button(btn, 11, 5.0, 3.0)
		btn.pressed.connect(func(): _enter_placement("building", bid, sz))
		_build_cards.add_child(btn)


func _refresh_inspector() -> void:
	_clear(_inspector_vbox)
	if _selected_line_id >= 0:
		var info := GameState.inspect_line(_selected_line_id)
		if info.is_empty():
			_selected_line_id = -1; _inspector_panel.visible = false; return
		_inspector_panel.visible = true
		_add_insp_header("线路 #%d · %s" % [int(info["id"]), str(info["net_name"])])
		_add_insp_text("模式：%s\n状态：%s\n最狭隘宽度：%d 格 · 瓶颈容量：%.1f\n连接接口：%d · 在途载体：%d 支\n目标：%s" % [
			str(info["mode_name"]),
			"已停用（禁止发送，等待排空）" if bool(info["disabled"]) else "正常运行",
			int(info["min_width"]), float(info["effective_cap"]),
			int(info["interface_count"]), int(info["in_transit"]),
			", ".join(info["targets"]) if not (info["targets"] as Array).is_empty() else "无"
		])
		var dis_btn := Button.new(); dis_btn.text = "恢复发送" if bool(info["disabled"]) else "停用（禁发排空）"
		UIStyleKitScript.apply_compact_button(dis_btn, 12, 8.0, 4.0)
		dis_btn.pressed.connect(func(): GameState.set_line_disabled(_selected_line_id, not bool(info["disabled"])))
		_inspector_vbox.add_child(dis_btn)
		var safe_btn := Button.new(); safe_btn.text = "安全拆除（待在途清零）"; safe_btn.disabled = not bool(info["can_safe_dismantle"])
		UIStyleKitScript.apply_compact_button(safe_btn, 12, 8.0, 4.0)
		safe_btn.pressed.connect(func():
			if GameState.dismantle_line(_selected_line_id, false)["ok"]:
				_selected_line_id = -1
		)
		_inspector_vbox.add_child(safe_btn)
		var force_btn := Button.new(); force_btn.text = "全部丢弃并立即拆除"
		UIStyleKitScript.apply_button_accent(force_btn, UIStyleKitScript.COLOR_CORAL, 0.25, 8.0, 4.0)
		force_btn.pressed.connect(func():
			if GameState.dismantle_line(_selected_line_id, true)["ok"]:
				_selected_line_id = -1
		)
		_inspector_vbox.add_child(force_btn)
		return

	if _selected_bid >= 0:
		var view := GameState.get_building_inspector_view(_selected_bid)
		if view.is_empty():
			_selected_bid = -1; _inspector_panel.visible = false; return
		_inspector_panel.visible = true
		var b: Dictionary = view["building"]
		var def: Dictionary = view["def"]
		var blk: Dictionary = view["block"]
		var cs: Dictionary = view["comm"]
		var btype := str(b["type"])
		var comm_tag := "实时" if int(cs.get("delay_min", 0)) == 0 else ("（%d 分钟前 · 信使）" % int(cs["delay_min"]))
		if not bool(cs.get("connected", false)):
			comm_tag = "未连通信网"
		elif bool(cs.get("wireless", false)):
			comm_tag = "无线实时"
		_add_insp_header("%s #%d（%d×%d · Lv.%d）" % [str(def["name"]), _selected_bid, int(b["size"]), int(b["size"]), int(b["level"])])
		var fac: Dictionary = b.get("factors", {})
		_add_insp_text("通信：%s · 优先级：%d\n效率：y=%.0f%% (人%.0f%% 温%.0f%% 辐%.0f%% 电%.0f%% 水%.0f%%)\n区块：%.1f°C · %.2f mSv/h · 水:%s · 天气:%s\n损坏阈值：%.1f~%.1f°C · 蓄电%.0fkWh · 蓄水%.1fm³" % [
			comm_tag, int(b["priority"]), float(b["efficiency"]) * 100.0,
			float(fac.get("a", 1.0)) * 100.0, float(fac.get("b", 1.0)) * 100.0, float(fac.get("c", 1.0)) * 100.0,
			float(fac.get("d", 1.0)) * 100.0, float(fac.get("e", 1.0)) * 100.0,
			float(blk.get("temp_c", 18.0)), float(blk.get("rad_msv", 0.4)), str(blk.get("water_state", "")), str(blk.get("weather", "")),
			float(b["dmg_min"]), float(b["dmg_max"]), float(b["battery_kwh"]), float(b["tank_m3"])
		])

		if btype == "command_center":
			var s := GameState.sim
			_add_insp_text("战略储备：粮 %.0f · 水 %.1f m³ · 燃料 %.0f t\n指挥员：%d 醒 / %d 脱水（5 留 1，脱水产水存库）" % [
				s.cc_reserve_food, s.cc_reserve_water, s.cc_reserve_fuel, s.cc_awake_commanders, s.cc_dehydrated_commanders
			])
			var crow := HBoxContainer.new(); crow.add_theme_constant_override("separation", 4)
			var de_btn := Button.new(); de_btn.text = "指挥员脱水+1"; UIStyleKitScript.apply_compact_button(de_btn, 12, 6.0, 3.0)
			de_btn.pressed.connect(func(): GameState.set_commander_dehydrated_count(s.cc_dehydrated_commanders + 1))
			var wk_btn := Button.new(); wk_btn.text = "唤醒指挥员+1"; UIStyleKitScript.apply_compact_button(wk_btn, 12, 6.0, 3.0)
			wk_btn.pressed.connect(func(): GameState.set_commander_dehydrated_count(s.cc_dehydrated_commanders - 1))
			crow.add_child(de_btn); crow.add_child(wk_btn); _inspector_vbox.add_child(crow)

			var srow := HBoxContainer.new(); srow.add_theme_constant_override("separation", 4)
			var sm := Button.new(); sm.text = "供应-1"; UIStyleKitScript.apply_compact_button(sm, 12, 6.0, 3.0)
			sm.pressed.connect(func(): GameState.set_cc_supply_config(s.cc_supply_assigned - 1, s.cc_supply_dispatch))
			var sp := Button.new(); sp.text = "供应+1"; UIStyleKitScript.apply_compact_button(sp, 12, 6.0, 3.0)
			sp.pressed.connect(func(): GameState.set_cc_supply_config(s.cc_supply_assigned + 1, s.cc_supply_dispatch))
			var sd := Button.new(); sd.text = "外出:开" if s.cc_supply_dispatch else "外出:停"; UIStyleKitScript.apply_compact_button(sd, 12, 6.0, 3.0)
			sd.pressed.connect(func(): GameState.set_cc_supply_config(s.cc_supply_assigned, not s.cc_supply_dispatch))
			srow.add_child(sm); srow.add_child(sp); srow.add_child(sd); _inspector_vbox.add_child(srow)

			var rb := Button.new(); rb.text = "绝境重启：割一半储备生 5 人重建"; rb.disabled = s.awake_residents >= 5
			UIStyleKitScript.apply_button_accent(rb, UIStyleKitScript.COLOR_AMBER, 0.25, 8.0, 4.0)
			rb.pressed.connect(func(): GameState.trigger_cc_reboot())
			_inspector_vbox.add_child(rb)
			return

		if btype == "dehydrator":
			var s := GameState.sim
			var mode_names := {"idle": "待机", "dehydrate": "脱水产水中（+0.25 m³/人）", "rehydrate": "浸泡唤醒中（-0.25 m³/人）"}
			_add_insp_text("【脱水浸泡运行调度】\n当前模式：%s\n清醒居民：%d / %d · 干体入库：%d / %d" % [
				str(mode_names.get(s.dehydrate_mode, "待机")),
				s.awake_residents, s.get_housing_capacity(), s.dehydrated_pop, s.get_vault_capacity()
			])
			var dmode_row := HBoxContainer.new(); dmode_row.add_theme_constant_override("separation", 4)
			for pair in [["待机", "idle"], ["脱水产水", "dehydrate"], ["浸泡唤醒", "rehydrate"]]:
				var mb := Button.new(); mb.text = str(pair[0]); mb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
				var mid := str(pair[1])
				if s.dehydrate_mode == mid:
					UIStyleKitScript.apply_button_accent(mb, UIStyleKitScript.COLOR_AMBER, 0.32, 5.0, 4.0)
				else:
					UIStyleKitScript.apply_compact_button(mb, 12, 5.0, 4.0)
				mb.pressed.connect(func(): GameState.set_dehydrate_mode(mid))
				dmode_row.add_child(mb)
			_inspector_vbox.add_child(dmode_row)
		elif btype == "dehydration_vault":
			var s := GameState.sim
			_add_insp_text("【干体存储库存】\n全文明已入库干体：%d / %d 人\n（需通过「脱水浸泡中心」执行脱水入库与浸泡唤醒）" % [s.dehydrated_pop, s.get_vault_capacity()])

		var hub_st: Dictionary = view.get("hub", {})
		if not hub_st.is_empty():
			_add_insp_text("覆盖半径：%d 格 · 单接口容量：%.0f · 接入：%d 建筑" % [
				int(hub_st["radius"]), float(hub_st["interface_cap"]), (hub_st["connected_buildings"] as Array).size()
			])
			var lbtn := Button.new(); lbtn.text = "从此中心拉出逻辑线路"
			UIStyleKitScript.apply_button_accent(lbtn, UIStyleKitScript.COLOR_CYAN, 0.25, 8.0, 4.0)
			lbtn.pressed.connect(func():
				_line_source_hub_id = _selected_bid
				_enter_placement("line", str(hub_st["net_type"]), 1)
			)
			_inspector_vbox.add_child(lbtn)
			var safe_on := bool(hub_st.get("safe_auto_repair", true))
			var sf := Button.new(); sf.text = "安全自动派修：开" if safe_on else "安全自动派修：关"
			UIStyleKitScript.apply_compact_button(sf, 12, 6.0, 3.0)
			sf.pressed.connect(func(): GameState.set_hub_safe_auto_repair(_selected_bid, not safe_on))
			_inspector_vbox.add_child(sf)

		var r1 := HBoxContainer.new(); r1.add_theme_constant_override("separation", 4)
		var en := Button.new(); en.text = "关闭" if bool(b["enabled"]) else "远程启动"; en.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		UIStyleKitScript.apply_compact_button(en, 12, 5.0, 3.0)
		en.pressed.connect(func():
			var r := GameState.set_building_enabled(_selected_bid, not bool(b["enabled"]))
			if not r["ok"]:
				GameState._post_message(str(r["reason"]), "warn")
		)
		var up := Button.new(); up.text = "升级"; up.size_flags_horizontal = Control.SIZE_EXPAND_FILL; UIStyleKitScript.apply_compact_button(up, 12, 5.0, 3.0)
		up.pressed.connect(func(): GameState.upgrade_building(_selected_bid))
		var rf := Button.new(); rf.text = "加固"; rf.size_flags_horizontal = Control.SIZE_EXPAND_FILL; UIStyleKitScript.apply_compact_button(rf, 12, 5.0, 3.0)
		rf.pressed.connect(func(): GameState.reinforce_building(_selected_bid))
		r1.add_child(en); r1.add_child(up); r1.add_child(rf); _inspector_vbox.add_child(r1)

		var r2 := HBoxContainer.new(); r2.add_theme_constant_override("separation", 4)
		var bat := Button.new(); bat.text = "+蓄电池"; bat.size_flags_horizontal = Control.SIZE_EXPAND_FILL; UIStyleKitScript.apply_compact_button(bat, 12, 5.0, 3.0)
		bat.pressed.connect(func(): GameState.install_building_buffer(_selected_bid, "battery"))
		var tnk := Button.new(); tnk.text = "+蓄水池"; tnk.size_flags_horizontal = Control.SIZE_EXPAND_FILL; UIStyleKitScript.apply_compact_button(tnk, 12, 5.0, 3.0)
		tnk.pressed.connect(func(): GameState.install_building_buffer(_selected_bid, "tank"))
		var bp := Button.new(); bp.text = "存蓝图"; bp.size_flags_horizontal = Control.SIZE_EXPAND_FILL; UIStyleKitScript.apply_compact_button(bp, 12, 5.0, 3.0)
		bp.pressed.connect(func(): GameState.save_blueprint("模块_%d" % _selected_bid, _selected_bid))
		r2.add_child(bat); r2.add_child(tnk); r2.add_child(bp); _inspector_vbox.add_child(r2)

		if int(def.get("housing", 0)) > 0:
			var drow := HBoxContainer.new(); drow.add_theme_constant_override("separation", 4)
			for pair in [["转移拆", "transfer"], ["脱水拆", "dehydrate"], ["强驱拆", "evict"]]:
				var db := Button.new(); db.text = str(pair[0]); db.size_flags_horizontal = Control.SIZE_EXPAND_FILL
				UIStyleKitScript.apply_compact_button(db, 11, 4.0, 3.0)
				var ms := str(pair[1])
				db.pressed.connect(func():
					var r := GameState.demolish_building(_selected_bid, ms)
					if r["ok"]:
						_selected_bid = -1
					else:
						GameState._post_message(str(r["reason"]), "warn")
				)
				drow.add_child(db)
			_inspector_vbox.add_child(drow)
		else:
			var dm := Button.new(); dm.text = "拆除回收 (50% 建材)"
			UIStyleKitScript.apply_button_accent(dm, UIStyleKitScript.COLOR_CORAL, 0.22, 6.0, 3.0)
			dm.pressed.connect(func():
				if GameState.demolish_building(_selected_bid, "transfer")["ok"]:
					_selected_bid = -1
			)
			_inspector_vbox.add_child(dm)
		return

	if _selected_tid >= 0:
		var info := GameState.describe_tile(_selected_tid)
		var rid := int(info["region_id"])
		var rview := GameState.get_region_view(rid)
		_inspector_panel.visible = true
		_add_insp_header("区域：%s（9 块 128×128）" % str(info["region_name"]))
		_add_insp_text("当前格 (%d,%d) · %s · 临河：%s\n有限矿藏：%s（余量 %.0f t）\n128×128 区块：%.1f°C · %.2f mSv/h · 水态:%s · 天气:%s\n电磁频谱：IR %.0f · VIS %.0f · UV %.1f · Xγ %.3f W/m²\n本区域设施：%d 座 · 陆地占比：%.0f%%" % [
			int(info["u"]), int(info["v"]), str(info["terrain_name"]), "是" if bool(info["near_river"]) else "否",
			str(info["deposit_name"]), float(info["deposit_tons"]),
			float(info["temp_c"]), float(info["rad_msv"]), str(info["water_state"]), str(info["weather"]),
			float(info["em_ir_wm2"]), float(info["em_vis_wm2"]), float(info["em_uv_wm2"]), float(info["em_xray_wm2"]),
			int(rview.get("building_count", 0)), float(rview.get("land_frac", 0.0)) * 100.0
		])
		var lock_btn := Button.new()
		if _globe.get_locked_region_id() == rid:
			lock_btn.text = "◎ 退出区域锁定（返回全球视角）"
			lock_btn.pressed.connect(func(): _globe.unlock_region())
		else:
			lock_btn.text = "◎ 锁定此区域进入微操视角（384×384）"
			lock_btn.pressed.connect(func(): _lock_region_at_tile(_selected_tid))
		UIStyleKitScript.apply_button_accent(lock_btn, UIStyleKitScript.COLOR_EMERALD, 0.28, 8.0, 5.0)
		_inspector_vbox.add_child(lock_btn)
		return

	_inspector_panel.visible = false


# ── 交互回调 ────────────────────────────────────────

func _toggle_drawer() -> void:
	_drawer_open = not _drawer_open
	_refresh_alert_pill_and_drawer()


func _lock_region(p_rid: int) -> void:
	_globe.lock_region(p_rid, 22.0)
	GameState.set_locked_region(p_rid)


func _lock_region_at_tile(p_tid: int) -> void:
	_globe.lock_region_at_tile(p_tid, 14.0)
	GameState.set_locked_region(_globe.get_locked_region_id())


func _toggle_region_lock() -> void:
	if _globe.is_region_locked():
		_globe.unlock_region()
	else:
		var tid := _selected_tid if _selected_tid >= 0 else (GameState.sim.founded_tid if GameState.is_founded() else _found_selected_tid)
		if tid >= 0:
			_lock_region_at_tile(tid)


func _on_region_lock_changed(p_rid: int) -> void:
	GameState.locked_region_id = p_rid
	_refresh_all()


func _enter_placement(p_mode: String, p_id: String, p_size: int) -> void:
	_place_mode = p_mode; _place_id = p_id
	_globe.set_placement(p_mode, p_id, p_size)
	_placement_banner.visible = true
	match p_mode:
		"building":
			_placement_lbl.text = "建造 %s (%d×%d) · 左键放置，右键/Esc 取消（需接触网络触手）" % [str(GameState.data.get_building(p_id).get("name", p_id)), p_size, p_size]
		"conduit":
			_placement_lbl.text = "铺设 %s · 左键点击陆地铺设/拓宽，右键/Esc 取消" % str(GameState.data.get_conduit(p_id).get("name", p_id))
		"line":
			_placement_lbl.text = "拉取逻辑线路（%s）· 左键点击目标建筑自动连通并判向" % p_id
		"blueprint":
			_placement_lbl.text = "蓝图复制（%s）· 左键选择落点批量施工" % p_id


func _cancel_placement() -> void:
	_place_mode = ""; _place_id = ""; _line_source_hub_id = -1
	_globe.clear_placement()
	_placement_banner.visible = false


func _on_confirm_found() -> void:
	if _found_selected_tid < 0:
		return
	var r := GameState.found_civilization(_found_selected_tid)
	if r["ok"]:
		_globe.set_highlight_tiles([])
		_lock_region_at_tile(_found_selected_tid)
	else:
		_found_info_lbl.text = "无法落脚：%s" % str(r.get("reason", ""))


func _on_tile_clicked(p_tid: int) -> void:
	if not GameState.is_founded():
		_found_selected_tid = p_tid
		_refresh_all()
		return
	match _place_mode:
		"building":
			var r := GameState.place_building_at_tile(_place_id, p_tid)
			if not r["ok"]:
				GameState._post_message(str(r.get("reason", "")), "warn")
		"conduit":
			var r := GameState.place_single_conduit(_place_id, p_tid)
			if not r["ok"]:
				GameState._post_message(str(r.get("reason", "")), "warn")
		"line":
			if _line_source_hub_id >= 0 and GameState.sim.buildings.has(_line_source_hub_id):
				var r := GameState.lay_conduit_line(_place_id, _line_source_hub_id, int(GameState.sim.buildings[_line_source_hub_id]["center_tid"]), p_tid)
				if not r["ok"]:
					GameState._post_message(str(r.get("reason", "")), "warn")
				else:
					_cancel_placement()
		"blueprint":
			var r := GameState.apply_blueprint(_place_id, p_tid)
			if not r["ok"]:
				GameState._post_message(str(r.get("reason", "")), "warn")
			else:
				_cancel_placement()
		_:
			_selected_bid = -1; _selected_line_id = -1; _selected_tid = p_tid
			_refresh_inspector()


func _on_building_clicked(p_bid: int) -> void:
	if _place_mode == "line" and _line_source_hub_id >= 0 and GameState.sim.buildings.has(p_bid):
		var r := GameState.lay_conduit_line(_place_id, _line_source_hub_id, int(GameState.sim.buildings[_line_source_hub_id]["center_tid"]), int(GameState.sim.buildings[p_bid]["center_tid"]))
		if not r["ok"]:
			GameState._post_message(str(r.get("reason", "")), "warn")
		else:
			_cancel_placement()
		return
	_selected_bid = p_bid; _selected_line_id = -1; _selected_tid = -1
	_globe.set_selected_building(p_bid)
	_refresh_inspector()


func _on_line_clicked(p_line_id: int) -> void:
	_selected_bid = -1; _selected_tid = -1; _selected_line_id = p_line_id
	_globe.set_selected_building(-1)
	_refresh_inspector()


func _on_empty_clicked() -> void:
	_selected_bid = -1; _selected_line_id = -1; _selected_tid = -1
	_globe.set_selected_building(-1)
	_refresh_inspector()


func _toggle_modal(p_modal: Dictionary, p_refresh: Callable) -> void:
	var root := p_modal["root"] as Control
	root.visible = not root.visible
	if root.visible:
		p_refresh.call()


func _refresh_tech_modal() -> void:
	HudPanelsScript.rebuild_tech_overlay(_tech_modal["body"], func(tid: String):
		GameState.unlock_tech(tid)
		_refresh_tech_modal()
	)


func _refresh_chronicle_modal() -> void:
	HudPanelsScript.rebuild_chronicle_overlay(_chronicle_modal["body"])


func _refresh_dev_modal() -> void:
	var body: VBoxContainer = _dev_modal["body"]
	_clear(body)
	for entry in [
		["+200 全部资源（含多维科技资源）", func(): GameState.dev_grant_resources()],
		["解锁全部多维科技", func(): GameState.dev_unlock_all_techs()],
		["推进 30 天", func(): GameState.advance_days(30.0)],
	]:
		var btn := Button.new(); btn.text = str(entry[0])
		UIStyleKitScript.apply_compact_button(btn, 14, 10.0, 6.0)
		btn.pressed.connect(entry[1])
		body.add_child(btn)


func _refresh_endings() -> void:
	if GameState.is_game_over():
		(_gameover_modal["root"] as Control).visible = true
		HudPanelsScript.rebuild_ending_overlay(_gameover_modal["body"], false, Callable(), func():
			GameState.reset()
			get_tree().change_scene_to_file("res://scenes/main_menu/initial_menu.tscn")
		)
	elif GameState.sim != null and not GameState.sim.victory_type.is_empty() and not GameState.sim.endless_mode and not _victory_shown:
		_victory_shown = true
		(_victory_modal["root"] as Control).visible = true
		HudPanelsScript.rebuild_ending_overlay(_victory_modal["body"], true, func():
			GameState.enter_endless_mode()
			(_victory_modal["root"] as Control).visible = false
		, func():
			GameState.reset()
			get_tree().change_scene_to_file("res://scenes/main_menu/initial_menu.tscn")
		)


func _make_card(p_accent: Color, p_left: int = 0, p_bg: Color = Color(0.05, 0.08, 0.14, 0.88)) -> PanelContainer:
	var p := PanelContainer.new()
	p.add_theme_stylebox_override("panel", UIStyleKitScript.make_card_style(p_accent, p_bg, p_left))
	return p


func _add_insp_header(p_text: String) -> void:
	var hb := HBoxContainer.new()
	var l := Label.new(); l.text = p_text; l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	l.add_theme_font_size_override("font_size", 14); l.add_theme_color_override("font_color", UIStyleKitScript.COLOR_CYAN)
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	var x := Button.new(); x.text = "×"; UIStyleKitScript.apply_compact_button(x, 12, 6.0, 1.0)
	x.pressed.connect(_on_empty_clicked)
	hb.add_child(l); hb.add_child(x)
	_inspector_vbox.add_child(hb)


func _add_insp_text(p_text: String) -> void:
	var l := Label.new(); l.text = p_text
	l.add_theme_font_size_override("font_size", 12); l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_inspector_vbox.add_child(l)


static func _clear(p_node: Node) -> void:
	for c in p_node.get_children():
		p_node.remove_child(c)
		c.queue_free()
