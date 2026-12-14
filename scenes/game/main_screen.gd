extends Control
## v2.0 主界面：
## - 50km 浓缩半径 Cube-Sphere 3D 星球（21,600 块 1,200m / 864 大区 / 311 亿 1m 地块）+ 原点偏移微操视角；
## - 严格 3 层零重叠 HUD（1280×720 与 1920×1080 数学保证零重叠零越界）；
## - 完整接入软黑雾认知演化、望远镜轨道星图解锁、34 种资源分类仓储、30h 3班2倒时钟与 0.5×~10,000× 倍速；
## - 右侧检视器完整实装断联红幅与禁用操控（冻结历史快照）、建筑真实内温与施工进度、探险队派出、网络中心四阶段本地自动化预案与航天卫星发射台。

const UIStyleKitScript = preload("res://scripts/ui/ui_style_kit.gd")
const CubeSphereMapScript = preload("res://scripts/sim/cube_sphere_map.gd")
const SkyModelScript = preload("res://scripts/sim/sky_model.gd")
const ForecastBarScript = preload("res://scenes/game/hud/forecast_bar.gd")
const HudPanelsScript = preload("res://scenes/game/hud/hud_panels.gd")

var _globe: Control
var _hud: Control

# 第 1 层：统一零重叠顶栏
var _top_bar: PanelContainer
var _res_strip: HBoxContainer
var _inv_btn: Button
var _sky_lbl: Label
var _forecast_bar: Control
var _date_lbl: Label
var _pause_btn: Button
var _speed_cur_btn: Button
var _warp_btn: Button
var _cam_mode_btn: Button
var _orbit_btn: Button
var _fps_lbl: Label
var _fps_timer: float = 1.0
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

# 第 1 层：统一底栏
var _bottom_dock: HBoxContainer
var _pop_card: PanelContainer
var _pop_line1: Label
var _pop_line2: Label
var _pop_line3: Label

# 专业分析视图切换条（实景/电网/水网/温度/辐射/物流/通信 + 自适应网格开关，快捷键 F1~F7 / G）
var _overlay_bar: PanelContainer
var _overlay_btns: Dictionary = {}
var _grid_btn: Button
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
var _inventory_modal: Dictionary = {}
var _chronicle_modal: Dictionary = {}
var _victory_modal: Dictionary = {}
var _gameover_modal: Dictionary = {}
var _dev_modal: Dictionary = {}
var _alert_border: ReferenceRect

# 交互状态
var _active_tab: String = "survival"
var _place_mode: String = ""
var _place_id: String = ""
var _conduit_dir_mode: String = "auto"
var _line_source_hub_id: int = -1
var _selected_bid: int = -1
var _selected_line_id: int = -1
var _selected_conduit_tid: int = -1
var _selected_unit_id: int = -1
var _selected_exp_id: int = -1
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
			_globe.focus_tile(_found_selected_tid, true, 7200.0)
		_globe.play_intro_zoom()
	else:
		if GameState.locked_region_id >= 0:
			_globe.lock_region(GameState.locked_region_id, 18.0)
		else:
			_globe.focus_tile(GameState.sim.founded_tid, true, 4600.0)
	_refresh_all()


func _process(p_delta: float) -> void:
	_pulse_time += p_delta
	_fps_timer += p_delta
	if _fps_lbl != null and (_fps_timer >= 0.25 or _fps_lbl.text.is_empty()):
		_fps_timer = 0.0
		var fps := int(roundf(Engine.get_frames_per_second()))
		_fps_lbl.text = "%d FPS" % fps
		var fcol := UIStyleKitScript.COLOR_EMERALD if fps >= 45 else (UIStyleKitScript.COLOR_AMBER if fps >= 25 else UIStyleKitScript.COLOR_CORAL)
		_fps_lbl.add_theme_color_override("font_color", fcol)
		if _globe != null and _globe.is_grid_enabled() and _overlay_legend != null and _overlay_legend.visible:
			_refresh_overlay_legend_text()
	if not GameState.game_started or GameState.sky == null:
		return
	# 3D 星球实时日光与天象始终采用真实物理恒星方位，不受望远镜星图观测锁定影响
	_globe.set_sky(GameState.get_true_bodies_snapshot(), SkyModelScript.PLANET_INDEX, GameState.sky.get_rotation_deg())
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
	_globe.conduit_tile_clicked.connect(_on_conduit_tile_clicked)
	_globe.unit_clicked.connect(_on_unit_clicked)
	_globe.expedition_clicked.connect(_on_expedition_clicked)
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
		for m in [_tech_modal, _inventory_modal, _chronicle_modal, _victory_modal, _dev_modal]:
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
		KEY_G:
			_toggle_grid()
			get_viewport().set_input_as_handled()
		KEY_N:
			_toggle_drawer()
			get_viewport().set_input_as_handled()
		KEY_I:
			_toggle_modal(_inventory_modal, _refresh_inventory_modal)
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
			_try_open_starmap()
			get_viewport().set_input_as_handled()
		KEY_F:
			_globe.focus_tile(GameState.sim.founded_tid, false, 16.0 if _globe.is_region_locked() else 4600.0)
			get_viewport().set_input_as_handled()
		KEY_EQUAL, KEY_KP_ADD:
			GameState.step_speed(1)
			get_viewport().set_input_as_handled()
		KEY_MINUS, KEY_KP_SUBTRACT:
			GameState.step_speed(-1)
			get_viewport().set_input_as_handled()


func _try_open_starmap() -> void:
	if not GameState.can_open_starmap():
		GameState._post_message("无法打开星系轨道图：尚未建成并联网任何光学望远镜（需先研发「光学天文学」）", "warn")
		return
	get_tree().change_scene_to_file("res://scenes/starmap/starmap_view.tscn")


# ── 构建严格 3 层零重叠 HUD ──────────────────────────────

func _build_hud() -> void:
	_alert_border = ReferenceRect.new()
	_alert_border.set_anchors_preset(Control.PRESET_FULL_RECT)
	_alert_border.border_width = 4.0
	_alert_border.editor_only = false
	_alert_border.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_alert_border.visible = false
	_hud.add_child(_alert_border)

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

	# ── 1. 统一精简顶栏（Layer 1，1280px & 1920px 零溢出） ──────────────
	_top_bar = _make_card(Color(0.24, 0.46, 0.72, 0.85), 0, Color(0.045, 0.075, 0.13, 0.90))
	_top_bar.name = "TopBar"
	var top_hb := HBoxContainer.new()
	top_hb.add_theme_constant_override("separation", 6)
	_top_bar.add_child(top_hb)

	var left_res_hb := HBoxContainer.new()
	left_res_hb.add_theme_constant_override("separation", 4)
	_res_strip = HBoxContainer.new()
	_res_strip.add_theme_constant_override("separation", 3)
	left_res_hb.add_child(_res_strip)
	_inv_btn = Button.new()
	_inv_btn.name = "InventoryButton"
	_inv_btn.text = "仓储"
	_inv_btn.tooltip_text = "查看全部 34 种工业材料、原矿、实地样本与科技包 (I)"
	UIStyleKitScript.apply_compact_button(_inv_btn, 14, 7.0, 3.0)
	_inv_btn.pressed.connect(func(): _toggle_modal(_inventory_modal, _refresh_inventory_modal))
	left_res_hb.add_child(_inv_btn)
	top_hb.add_child(left_res_hb)

	var top_spacer_l := Control.new(); top_spacer_l.size_flags_horizontal = Control.SIZE_EXPAND_FILL; top_spacer_l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	top_hb.add_child(top_spacer_l)

	var sky_hb := HBoxContainer.new(); sky_hb.add_theme_constant_override("separation", 6)
	_sky_lbl = Label.new(); _sky_lbl.add_theme_font_size_override("font_size", 14)
	_forecast_bar = ForecastBarScript.new()
	sky_hb.add_child(_sky_lbl); sky_hb.add_child(_forecast_bar)
	top_hb.add_child(sky_hb)

	var top_spacer_r := Control.new(); top_spacer_r.size_flags_horizontal = Control.SIZE_EXPAND_FILL; top_spacer_r.mouse_filter = Control.MOUSE_FILTER_IGNORE
	top_hb.add_child(top_spacer_r)

	var ctrl_hb := HBoxContainer.new(); ctrl_hb.add_theme_constant_override("separation", 4)
	_date_lbl = Label.new(); _date_lbl.add_theme_font_size_override("font_size", 14)
	ctrl_hb.add_child(_date_lbl)
	_pause_btn = Button.new(); _pause_btn.text = "▶"
	UIStyleKitScript.apply_compact_button(_pause_btn, 14, 7.0, 3.0)
	_pause_btn.pressed.connect(func(): GameState.toggle_pause())
	ctrl_hb.add_child(_pause_btn)

	# 紧凑倍速步进器（支持 0.5× / 1× / 10× / 60× / 300× / 1000× / 5000× + 10k× 跃迁）
	var sp_down := Button.new(); sp_down.text = "«"; sp_down.tooltip_text = "减速 (-)"
	UIStyleKitScript.apply_compact_button(sp_down, 14, 5.0, 3.0)
	sp_down.pressed.connect(func(): GameState.step_speed(-1))
	ctrl_hb.add_child(sp_down)

	_speed_cur_btn = Button.new(); _speed_cur_btn.text = "1×"
	_speed_cur_btn.tooltip_text = "点击循环切换倍速（0.5× ~ 5000×，快捷键 - / +）"
	UIStyleKitScript.apply_button_accent(_speed_cur_btn, UIStyleKitScript.COLOR_CYAN, 0.26, 6.0, 3.0, 14)
	_speed_cur_btn.pressed.connect(func(): GameState.step_speed(1))
	ctrl_hb.add_child(_speed_cur_btn)

	var sp_up := Button.new(); sp_up.text = "»"; sp_up.tooltip_text = "加速 (+)"
	UIStyleKitScript.apply_compact_button(sp_up, 14, 5.0, 3.0)
	sp_up.pressed.connect(func(): GameState.step_speed(1))
	ctrl_hb.add_child(sp_up)

	_warp_btn = Button.new(); _warp_btn.text = "10k×"
	_warp_btn.tooltip_text = "超高速巡航跃迁（遇危急告警自动急停）"
	UIStyleKitScript.apply_compact_button(_warp_btn, 14, 6.0, 3.0)
	_warp_btn.pressed.connect(func(): GameState.set_standby_warp(not GameState.standby_warp_active))
	ctrl_hb.add_child(_warp_btn)

	_cam_mode_btn = Button.new(); _cam_mode_btn.text = "◎ 区域"
	_cam_mode_btn.tooltip_text = "切换全球轨道视角 / 6km×6km 区域微操视角 (R)"
	UIStyleKitScript.apply_button_accent(_cam_mode_btn, UIStyleKitScript.COLOR_CYAN, 0.22, 7.0, 3.0, 14)
	_cam_mode_btn.pressed.connect(_toggle_region_lock)
	ctrl_hb.add_child(_cam_mode_btn)

	_orbit_btn = Button.new(); _orbit_btn.name = "OrbitButton"; _orbit_btn.text = "✦ 轨道"
	UIStyleKitScript.apply_compact_button(_orbit_btn, 14, 7.0, 3.0)
	_orbit_btn.pressed.connect(_try_open_starmap)
	ctrl_hb.add_child(_orbit_btn)

	_fps_lbl = Label.new()
	_fps_lbl.name = "FpsLabel"
	_fps_lbl.text = "-- FPS"
	_fps_lbl.tooltip_text = "当前实时渲染帧率 (FPS)"
	_fps_lbl.add_theme_font_size_override("font_size", 14)
	_fps_lbl.add_theme_color_override("font_color", UIStyleKitScript.COLOR_EMERALD)
	ctrl_hb.add_child(_fps_lbl)

	_dev_btn = Button.new(); _dev_btn.text = "DEV"; _dev_btn.visible = false
	UIStyleKitScript.apply_compact_button(_dev_btn, 14, 6.0, 3.0)
	_dev_btn.pressed.connect(func(): _toggle_modal(_dev_modal, _refresh_dev_modal))
	ctrl_hb.add_child(_dev_btn)

	var menu_btn := Button.new(); menu_btn.text = "☰"
	UIStyleKitScript.apply_compact_button(menu_btn, 14, 7.0, 3.0)
	menu_btn.pressed.connect(func():
		if not GameState.paused:
			GameState.toggle_pause()
		get_tree().change_scene_to_file("res://scenes/game/game_menu.tscn")
	)
	ctrl_hb.add_child(menu_btn)
	top_hb.add_child(ctrl_hb)
	root_vb.add_child(_top_bar)

	# ── 2. 中部留白工作区 ──
	_mid_row = HBoxContainer.new()
	_mid_row.name = "MiddleWorkspace"
	_mid_row.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_mid_row.add_theme_constant_override("separation", 10)
	_mid_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root_vb.add_child(_mid_row)

	var left_vb := VBoxContainer.new()
	left_vb.custom_minimum_size = Vector2(320, 0)
	left_vb.add_theme_constant_override("separation", 6)
	left_vb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_mid_row.add_child(left_vb)

	_alert_pill_btn = Button.new()
	_alert_pill_btn.name = "AlertDrawerToggle"
	_alert_pill_btn.text = "✓ 态势平稳 · 展开总览 (N)"
	_alert_pill_btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
	UIStyleKitScript.apply_compact_button(_alert_pill_btn, 14, 10.0, 6.0)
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

	d_vb.add_child(UIStyleKitScript.make_section_header("六大网络与探险态势", UIStyleKitScript.COLOR_CYAN))
	_drawer_net_lbl = Label.new(); _drawer_net_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART; _drawer_net_lbl.add_theme_font_size_override("font_size", 14)
	d_vb.add_child(_drawer_net_lbl)

	d_vb.add_child(UIStyleKitScript.make_section_header("电磁频谱与 50km 全球水循环", Color(0.45, 0.85, 1.0)))
	_drawer_em_lbl = Label.new(); _drawer_em_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART; _drawer_em_lbl.add_theme_font_size_override("font_size", 14)
	_drawer_water_lbl = Label.new(); _drawer_water_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART; _drawer_water_lbl.add_theme_font_size_override("font_size", 14)
	d_vb.add_child(_drawer_em_lbl); d_vb.add_child(_drawer_water_lbl)

	d_vb.add_child(UIStyleKitScript.make_section_header("实时物理告警（遵循软黑雾）", UIStyleKitScript.COLOR_AMBER))
	_drawer_alerts_vb = VBoxContainer.new(); _drawer_alerts_vb.add_theme_constant_override("separation", 4)
	d_vb.add_child(_drawer_alerts_vb)

	d_vb.add_child(UIStyleKitScript.make_section_header("最近日志", UIStyleKitScript.COLOR_MUTED))
	_drawer_msgs_vb = VBoxContainer.new(); _drawer_msgs_vb.add_theme_constant_override("separation", 3)
	d_vb.add_child(_drawer_msgs_vb)
	left_vb.add_child(_drawer_panel)

	var mid_center_vb := VBoxContainer.new()
	mid_center_vb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	mid_center_vb.size_flags_vertical = Control.SIZE_EXPAND_FILL
	mid_center_vb.add_theme_constant_override("separation", 5)
	mid_center_vb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_mid_row.add_child(mid_center_vb)

	var ov_center := CenterContainer.new()
	ov_center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_overlay_bar = _make_card(Color(0.24, 0.46, 0.72, 0.80), 0, Color(0.045, 0.075, 0.135, 0.88))
	_overlay_bar.name = "OverlayBar"
	var ov_hb := HBoxContainer.new()
	ov_hb.add_theme_constant_override("separation", 5)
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
		UIStyleKitScript.apply_compact_button(ob, 14, 7.0, 3.0)
		ob.pressed.connect(func(): _toggle_overlay_mode(oid) if oid != "normal" else _set_overlay_mode("normal"))
		ov_hb.add_child(ob)
		_overlay_btns[oid] = {"btn": ob, "col": entry[2]}
	ov_hb.add_child(VSeparator.new())
	_grid_btn = Button.new()
	_grid_btn.name = "GridToggleButton"
	_grid_btn.text = "⊞ 网格(G)"
	_grid_btn.tooltip_text = "按缩放自适应显示 1m/10m/100m/400m/1.2km 区块线与 6km 大区边界线 (G)"
	UIStyleKitScript.apply_compact_button(_grid_btn, 14, 8.0, 3.0)
	_grid_btn.pressed.connect(_toggle_grid)
	ov_hb.add_child(_grid_btn)
	ov_center.add_child(_overlay_bar)
	mid_center_vb.add_child(ov_center)

	var leg_center := CenterContainer.new()
	leg_center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_overlay_legend = _make_card(UIStyleKitScript.COLOR_CYAN, 0, Color(0.045, 0.075, 0.135, 0.90))
	_overlay_legend.name = "OverlayLegend"
	_overlay_legend.visible = false
	_overlay_legend_lbl = Label.new()
	_overlay_legend_lbl.add_theme_font_size_override("font_size", 14)
	_overlay_legend.add_child(_overlay_legend_lbl)
	leg_center.add_child(_overlay_legend)
	mid_center_vb.add_child(leg_center)

	var mid_push := Control.new(); mid_push.size_flags_vertical = Control.SIZE_EXPAND_FILL; mid_push.mouse_filter = Control.MOUSE_FILTER_IGNORE
	mid_center_vb.add_child(mid_push)

	_placement_banner = _make_card(UIStyleKitScript.COLOR_EMERALD, 0, Color(0.05, 0.12, 0.14, 0.92))
	_placement_banner.name = "PlacementBanner"
	_placement_banner.visible = false
	_placement_lbl = Label.new(); _placement_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER; _placement_lbl.add_theme_font_size_override("font_size", 15)
	_placement_banner.add_child(_placement_lbl)
	mid_center_vb.add_child(_placement_banner)

	_found_panel = _make_card(UIStyleKitScript.COLOR_CYAN, 0, Color(0.05, 0.09, 0.16, 0.94))
	_found_panel.name = "FoundingPanel"
	var fvb := VBoxContainer.new(); fvb.add_theme_constant_override("separation", 6)
	_found_panel.add_child(fvb)
	var ft := Label.new(); ft.text = "选择 50km 星球文明发源地（21,600 块 1,200m · 864 大区 · 311 亿 1m 地块，蓝圈为推荐起点）"
	ft.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER; ft.add_theme_font_size_override("font_size", 17); ft.add_theme_color_override("font_color", UIStyleKitScript.COLOR_CYAN)
	fvb.add_child(ft)
	_found_info_lbl = Label.new(); _found_info_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER; _found_info_lbl.add_theme_font_size_override("font_size", 15)
	fvb.add_child(_found_info_lbl)
	var fbtn := Button.new(); fbtn.name = "ConfirmFoundButton"
	fbtn.text = "在此确立发源地并进入区域微操（指挥中心 16×16 + 居所 + 物质/送人/通信中心）"
	fbtn.custom_minimum_size = Vector2(0, 42)
	UIStyleKitScript.apply_button_accent(fbtn, UIStyleKitScript.COLOR_EMERALD, 0.30, 12.0, 6.0, 15)
	fbtn.pressed.connect(_on_confirm_found)
	fvb.add_child(fbtn)
	mid_center_vb.add_child(_found_panel)

	# 右侧：可滚动检视器
	_inspector_panel = _make_card(UIStyleKitScript.COLOR_CYAN, 3, Color(0.045, 0.075, 0.135, 0.92))
	_inspector_panel.name = "RightInspector"
	_inspector_panel.custom_minimum_size = Vector2(368, 0)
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

	# ── 3. 统一底部自适应 Dock ──
	_bottom_dock = HBoxContainer.new()
	_bottom_dock.name = "BottomDock"
	_bottom_dock.add_theme_constant_override("separation", 8)
	_bottom_dock.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root_vb.add_child(_bottom_dock)

	_pop_card = _make_card(UIStyleKitScript.COLOR_EMERALD, 3, Color(0.045, 0.075, 0.13, 0.90))
	_pop_card.name = "PopulationCard"
	_pop_card.custom_minimum_size = Vector2(288, 0)
	var pvb := VBoxContainer.new(); pvb.add_theme_constant_override("separation", 4)
	_pop_card.add_child(pvb)
	_pop_line1 = Label.new(); _pop_line1.add_theme_font_size_override("font_size", 15)
	_pop_line2 = Label.new(); _pop_line2.add_theme_font_size_override("font_size", 14); _pop_line2.add_theme_color_override("font_color", UIStyleKitScript.COLOR_TEXT)
	_pop_line3 = Label.new(); _pop_line3.add_theme_font_size_override("font_size", 13); _pop_line3.add_theme_color_override("font_color", UIStyleKitScript.COLOR_MUTED)
	pvb.add_child(_pop_line1); pvb.add_child(_pop_line2); pvb.add_child(_pop_line3)
	_bottom_dock.add_child(_pop_card)

	_build_card = _make_card(Color(0.24, 0.44, 0.68, 0.85), 0, Color(0.045, 0.075, 0.13, 0.90))
	_build_card.name = "BuildDock"
	_build_card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var bvb := VBoxContainer.new(); bvb.add_theme_constant_override("separation", 5)
	_build_card.add_child(bvb)
	var cat_scroll := ScrollContainer.new(); cat_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED; cat_scroll.custom_minimum_size = Vector2(0, 34)
	_build_cats = HBoxContainer.new(); _build_cats.add_theme_constant_override("separation", 5)
	cat_scroll.add_child(_build_cats); bvb.add_child(cat_scroll)
	var card_scroll := ScrollContainer.new(); card_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED; card_scroll.custom_minimum_size = Vector2(0, 68)
	_build_cards = HBoxContainer.new(); _build_cards.add_theme_constant_override("separation", 6)
	card_scroll.add_child(_build_cards); bvb.add_child(card_scroll)
	_bottom_dock.add_child(_build_card)

	_dock_card = _make_card(Color(0.24, 0.44, 0.68, 0.85), 0, Color(0.045, 0.075, 0.13, 0.90))
	_dock_card.name = "QuickDock"
	var dg := GridContainer.new(); dg.columns = 2; dg.add_theme_constant_override("h_separation", 6); dg.add_theme_constant_override("v_separation", 6)
	_dock_card.add_child(dg)
	for entry in [
		["N 态势", func(): _toggle_drawer()],
		["T 科技", func(): _toggle_modal(_tech_modal, _refresh_tech_modal)],
		["L 编年", func(): _toggle_modal(_chronicle_modal, _refresh_chronicle_modal)],
		["F 首都", func(): if GameState.is_founded(): _globe.focus_tile(GameState.sim.founded_tid, false, 16.0 if _globe.is_region_locked() else 4600.0)],
	]:
		var btn := Button.new(); btn.text = str(entry[0]); btn.custom_minimum_size = Vector2(88, 38)
		UIStyleKitScript.apply_compact_button(btn, 14, 7.0, 4.0)
		btn.pressed.connect(entry[1])
		dg.add_child(btn)
	_bottom_dock.add_child(_dock_card)

	# Layer 3 覆盖模态层
	_tech_modal = HudPanelsScript.make_overlay_shell("TechOverlay", "实证多维科技树（工业造物 + 实地探索/观测样本驱动）", Vector2(1200, 668), func(): _tech_modal["root"].visible = false)
	_hud.add_child(_tech_modal["root"])
	_inventory_modal = HudPanelsScript.make_overlay_shell("InventoryOverlay", "全文明 34 种物资仓储与净产率总览", Vector2(960, 580), func(): _inventory_modal["root"].visible = false)
	_hud.add_child(_inventory_modal["root"])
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
	_inv_btn.visible = founded
	if not founded:
		_overlay_legend.visible = false
		_drawer_panel.visible = false
		_inspector_panel.visible = false
	else:
		_globe.set_highlight_tiles([])
	_dev_btn.visible = GameState.developer_mode
	_refresh_overlay_bar()

	_globe.sync_world(GameState.sim.buildings, GameState.net)
	if _selected_bid >= 0:
		_globe.set_selected_building(_selected_bid)
	elif _selected_conduit_tid >= 0:
		_globe.set_selected_conduit_tile(_selected_conduit_tid)
	elif _selected_unit_id >= 0:
		_globe.set_selected_unit(_selected_unit_id)
	elif _selected_exp_id >= 0:
		_globe.set_selected_expedition(_selected_exp_id)
	else:
		_globe.clear_entity_selection()

	# 顶栏天象（遵循软黑雾：未建测温站前仅展示人体定性感温，绝不泄露精确度数）
	var sv := GameState.get_sky_view()
	var can_map := GameState.can_open_starmap()
	var cap_tid := GameState.sim.founded_tid
	var temp_txt := "体感待定"
	if cap_tid >= 0:
		var cinfo := GameState.describe_tile(cap_tid)
		if bool(cinfo.get("has_quant_temp", false)) or GameState.sim.alert_tier >= 1:
			temp_txt = "%.1f°C" % float(cinfo.get("temp_c", 18.0))
			if bool(cinfo.get("has_quant_rad", false)) or GameState.sim.alert_tier >= 2:
				temp_txt += " · %.2fmSv" % float(cinfo.get("rad_msv", 0.2))
		else:
			temp_txt = "体感:%s" % str(cinfo.get("temp_qual", "温和"))
	else:
		temp_txt = "选址期"
	_sky_lbl.text = "%d星 %s · %s" % [int(sv.get("alive_stars", 3)), str(sv.get("title", "")), temp_txt]
	_forecast_bar.visible = founded and can_map
	if _forecast_bar.visible:
		_forecast_bar.set_forecast(GameState.get_forecast_view())

	# 30 小时制时钟 + 紧凑倍速状态
	_date_lbl.text = "Y%d D%d %02d:%02d" % [int(sv.get("year", 1)), int(floor(GameState.game_time)), int(sv.get("hour", 0)), int(sv.get("minute", 0))]
	_pause_btn.text = "▶" if GameState.paused else "⏸"
	_speed_cur_btn.text = _format_speed(GameState.time_scale)
	if GameState.standby_warp_active:
		UIStyleKitScript.apply_compact_button(_speed_cur_btn, 14, 6.0, 3.0)
		UIStyleKitScript.apply_button_accent(_warp_btn, UIStyleKitScript.COLOR_AMBER, 0.34, 6.0, 3.0, 14)
	else:
		UIStyleKitScript.apply_button_accent(_speed_cur_btn, UIStyleKitScript.COLOR_CYAN, 0.28, 6.0, 3.0, 14)
		UIStyleKitScript.apply_compact_button(_warp_btn, 14, 6.0, 3.0)

	# 轨道按钮望远镜观测门控
	_orbit_btn.disabled = founded and not can_map
	if can_map:
		_orbit_btn.text = "✦ 轨道"
		_orbit_btn.tooltip_text = "打开实测三体轨道星图与集合预报 (M)"
		UIStyleKitScript.apply_button_accent(_orbit_btn, UIStyleKitScript.COLOR_CYAN, 0.22, 7.0, 3.0, 14)
	else:
		_orbit_btn.text = "🔒 轨道"
		_orbit_btn.tooltip_text = "需先研发「光学天文学」并建造联网至少 1 座光学望远镜"
		UIStyleKitScript.apply_compact_button(_orbit_btn, 14, 7.0, 3.0)

	if _globe.is_region_locked():
		var reg := GameState.planet.get_region(_globe.get_locked_region_id())
		_cam_mode_btn.text = "◎ 退出[%s]" % str(reg.get("name", ""))
		UIStyleKitScript.apply_button_accent(_cam_mode_btn, UIStyleKitScript.COLOR_EMERALD, 0.30, 7.0, 3.0, 14)
	else:
		_cam_mode_btn.text = "◎ 区域"
		UIStyleKitScript.apply_button_accent(_cam_mode_btn, UIStyleKitScript.COLOR_CYAN, 0.22, 7.0, 3.0, 14)

	if not founded:
		_clear(_res_strip)
		if _found_selected_tid >= 0:
			var info := GameState.describe_tile(_found_selected_tid)
			_found_info_lbl.text = "区域：%s · 地块(%d,%d) · %s · 临河：%s · 软黑雾：落脚后可勘探 3×3 矿藏" % [
				str(info["region_name"]), int(info["u"]), int(info["v"]),
				str(info["terrain_name"]), "是" if bool(info["near_river"]) else "否"
			]
		return

	_refresh_resources()
	_refresh_alert_pill_and_drawer()
	_refresh_population()
	_refresh_build_bar()
	_refresh_inspector()
	if (_tech_modal["root"] as Control).visible:
		_refresh_tech_modal()
	if (_inventory_modal["root"] as Control).visible:
		_refresh_inventory_modal()
	if (_chronicle_modal["root"] as Control).visible:
		_refresh_chronicle_modal()
	_refresh_endings()


static func _format_speed(p_s: float) -> String:
	if p_s < 1.0:
		return "%.1f×" % p_s
	elif p_s >= 1000.0:
		return "%dk×" % int(roundf(p_s / 1000.0))
	return "%d×" % int(roundf(p_s))


func _refresh_resources() -> void:
	_clear(_res_strip)
	var short_names := {"food": "粮", "water": "水", "stone": "石", "steel": "钢", "fuel": "燃"}
	for rid in ["food", "water", "stone", "steel", "fuel"]:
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
		UIStyleKitScript.apply_compact_button(_alert_pill_btn, 14, 10.0, 6.0)
	else:
		var has_crit := false
		for a in als:
			if str(a["level"]) == "critical":
				has_crit = true
		_alert_pill_btn.text = "⚠ %d 项物理告警 (L%d) · %s" % [als.size(), GameState.sim.alert_tier, "收起" if _drawer_open else "展开(N)"]
		UIStyleKitScript.apply_button_accent(_alert_pill_btn, UIStyleKitScript.COLOR_CORAL if has_crit else UIStyleKitScript.COLOR_AMBER, 0.28, 10.0, 6.0, 14)

	_drawer_panel.visible = _drawer_open
	if not _drawer_open:
		return

	var ns: Dictionary = GameState.net.network_summary
	var lines_txt: Array[String] = []
	for nt in ["material", "people", "comm", "water", "power", "thermal"]:
		var nd := GameState.data.get_network(nt)
		var st: Dictionary = ns.get(nt, {})
		lines_txt.append("%s：%d 中心 / %d 接入" % [str(nd["name"]), int(st.get("hubs", 0)), int(st.get("connected", 0))])
	var active_exp := 0
	for ex_v in GameState.net.expeditions:
		var est := str((ex_v as Dictionary).get("state", ""))
		if est != "done" and est != "lost":
			active_exp += 1
	lines_txt.append("移动小建筑：%d 支 · 探险队：%d 支 · 残骸：%d 处" % [GameState.net.moving_units.size(), active_exp, GameState.net.wreck_count])
	_drawer_net_lbl.text = "\n".join(lines_txt)

	var ref_tid := GameState.sim.founded_tid
	var tinfo := GameState.describe_tile(ref_tid)
	if bool(tinfo.get("has_quant_temp", false)) or bool(tinfo.get("has_quant_rad", false)):
		_drawer_em_lbl.text = "首都区块电磁频谱：IR %.0f · VIS %.0f · UV %.1f · Xγ %.3f W/m²" % [
			float(tinfo["em_ir_wm2"]), float(tinfo["em_vis_wm2"]), float(tinfo["em_uv_wm2"]), float(tinfo["em_xray_wm2"])
		]
	else:
		_drawer_em_lbl.text = "首都未建测温/辐射监测站：频谱仪器读数锁定（当前体感：%s）" % str(tinfo.get("temp_qual", "温和"))
	_drawer_water_lbl.text = "全球 21,600 块水循环：水汽 %.0fkm³ · 降雨 %d · 降雪 %d · 结冰 %d · 干枯 %d" % [
		GameState.planet.atmo_vapor_m3 / 1000.0,
		GameState.planet.global_rain_blocks, GameState.planet.global_snow_blocks,
		GameState.planet.global_frozen_blocks, GameState.planet.global_dry_blocks
	]

	_clear(_drawer_alerts_vb)
	if als.is_empty():
		var l := Label.new(); l.text = "当前无异常物理告警"; l.add_theme_font_size_override("font_size", 14); l.add_theme_color_override("font_color", UIStyleKitScript.COLOR_EMERALD)
		_drawer_alerts_vb.add_child(l)
	else:
		for al in als:
			var l := Label.new(); l.text = "• " + str(al["text"]); l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART; l.add_theme_font_size_override("font_size", 14)
			l.add_theme_color_override("font_color", UIStyleKitScript.COLOR_CORAL if str(al["level"]) == "critical" else UIStyleKitScript.COLOR_AMBER)
			_drawer_alerts_vb.add_child(l)

	_clear(_drawer_msgs_vb)
	var msgs := GameState.recent_messages
	for i in range(maxi(0, msgs.size() - 6), msgs.size()):
		var m: Dictionary = msgs[i]
		var ml := Label.new(); ml.text = "[D%d] %s" % [int(m["day"]), str(m["text"])]
		ml.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART; ml.add_theme_font_size_override("font_size", 13); ml.add_theme_color_override("font_color", UIStyleKitScript.COLOR_MUTED)
		_drawer_msgs_vb.add_child(ml)


func _refresh_population() -> void:
	var s := GameState.sim
	_pop_line1.text = "存活 %d · 3班2倒（在岗 2/3）" % s.get_current_alive()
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


func _toggle_grid() -> void:
	if _globe == null:
		return
	_globe.set_grid_enabled(not _globe.is_grid_enabled())
	_refresh_overlay_bar()


func _refresh_overlay_bar() -> void:
	for oid in _overlay_btns:
		var entry: Dictionary = _overlay_btns[oid]
		var btn: Button = entry["btn"]
		var col: Color = entry["col"]
		if oid == _active_overlay:
			UIStyleKitScript.apply_button_accent(btn, col, 0.34, 7.0, 3.0, 14)
		else:
			UIStyleKitScript.apply_compact_button(btn, 14, 7.0, 3.0)
	var grid_on: bool = _globe != null and bool(_globe.is_grid_enabled())
	if _grid_btn != null:
		_grid_btn.text = "⊞ 网格:开(G)" if grid_on else "⊞ 网格(G)"
		if grid_on:
			UIStyleKitScript.apply_button_accent(_grid_btn, UIStyleKitScript.COLOR_AMBER, 0.34, 8.0, 3.0, 14)
		else:
			UIStyleKitScript.apply_compact_button(_grid_btn, 14, 8.0, 3.0)
	if (not grid_on and _active_overlay == "normal") or not GameState.is_founded():
		_overlay_legend.visible = false
		return
	_overlay_legend.visible = true
	_refresh_overlay_legend_text()


func _refresh_overlay_legend_text() -> void:
	var legends := {
		"power": "电网视图：金黄=输电线/发电与电网中心 · 绿=供电充足 · 橙=欠压 · 红=断电/损坏",
		"water": "水网视图：天蓝=输水管/取水与液态水 · 冰白=结冰 · 褐=干枯 · 斜纹=未监测盲区",
		"thermal": "温度软黑雾热力图：斜纹=未监测盲区 · 暗色=探险陈旧快照 · 鲜艳=实时测温站/卫星（-60°C蓝 → 20°C绿 → >100°C红）",
		"radiation": "辐射软黑雾热力图：斜纹=未监测盲区 · 暗青(安全) → 翠绿 → 荧光黄绿 → 紫红(需轨道衰减阵列)",
		"logistics": "物流与送人网：道路/高速高对比 · 琥珀=物质网/探险中心 · 翠绿=送人网/居所 · 青=交换器",
		"comm": "通信网视图：紫罗兰=通信中心/光缆/无线天线 · 青=实时联网 · 琥珀=信使延迟 · 红=断联孤岛",
	}
	var parts: Array[String] = []
	if _active_overlay != "normal":
		parts.append(str(legends.get(_active_overlay, "")))
	if _globe != null and _globe.is_grid_enabled():
		parts.append("自适应网格：%s（金黄=6km大区边界 · 青=区块/建筑格）" % _globe.get_active_grid_scale_label())
	_overlay_legend_lbl.text = "  |  ".join(parts)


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
			UIStyleKitScript.apply_button_accent(btn, UIStyleKitScript.COLOR_CYAN, 0.30, 8.0, 3.0, 14)
		else:
			UIStyleKitScript.apply_compact_button(btn, 14, 8.0, 3.0)
		btn.pressed.connect(func():
			_active_tab = tid
			_refresh_build_bar()
		)
		_build_cats.add_child(btn)

	_clear(_build_cards)
	if _active_tab == "conduit":
		# 单网线网铺设方向选择（自动判向 / 输入·上行 / 输出·下行，同网反向严禁相接）
		var dir_box := VBoxContainer.new()
		dir_box.add_theme_constant_override("separation", 3)
		for dp in [["自动判向", "auto"], ["↑ 输入/上行", "input"], ["↓ 输出/下行", "output"]]:
			var d_id := str(dp[1])
			var dbtn := Button.new()
			dbtn.text = str(dp[0])
			dbtn.custom_minimum_size = Vector2(96, 18)
			if _conduit_dir_mode == d_id:
				var dcol := UIStyleKitScript.COLOR_CYAN if d_id == "output" else (UIStyleKitScript.COLOR_AMBER if d_id == "input" else UIStyleKitScript.COLOR_EMERALD)
				UIStyleKitScript.apply_button_accent(dbtn, dcol, 0.34, 5.0, 1.0, 12)
			else:
				UIStyleKitScript.apply_compact_button(dbtn, 12, 5.0, 1.0)
			dbtn.pressed.connect(func():
				_conduit_dir_mode = d_id
				if _place_mode == "conduit" and not _place_id.is_empty():
					_enter_placement("conduit", _place_id, 1)
				_refresh_build_bar()
			)
			dir_box.add_child(dbtn)
		_build_cards.add_child(dir_box)

		for cid in GameState.data.conduit_order:
			if not GameState.developer_mode and not GameState.sim.is_conduit_unlocked(cid):
				continue
			var cdef := GameState.data.get_conduit(cid)
			var nt := str(cdef.get("network", "material"))
			var ndef := GameState.data.get_network(nt)
			var tier := int(cdef.get("tier", 1))
			var btn := Button.new()
			btn.text = "[%s T%d] %s\n%s" % [str(ndef.get("short", nt)), tier, str(cdef["name"]), GameState.data.format_cost(cdef.get("cost", {}))]
			btn.tooltip_text = str(cdef.get("description", ""))
			btn.custom_minimum_size = Vector2(152, 58)
			var ncol := Color.html(str(ndef.get("color", "#66d4ff")))
			if _place_mode == "conduit" and _place_id == cid:
				UIStyleKitScript.apply_button_accent(btn, ncol, 0.34, 7.0, 4.0, 13)
			else:
				UIStyleKitScript.apply_compact_button(btn, 13, 7.0, 4.0)
			btn.pressed.connect(func():
				_enter_placement("conduit", cid, 1)
				_refresh_build_bar()
			)
			_build_cards.add_child(btn)
		return
	if _active_tab == "blueprint":
		if GameState.sim.blueprints.is_empty():
			var l := Label.new(); l.text = "点选建筑可「存蓝图」（保留网络中心自动化配置），随后在此一键铺设复用。"; l.add_theme_font_size_override("font_size", 14)
			_build_cards.add_child(l)
		else:
			for bp_name in GameState.sim.blueprints:
				var btn := Button.new()
				btn.text = "蓝图：%s (%d座)" % [str(bp_name), (GameState.sim.blueprints[bp_name] as Array).size()]
				btn.custom_minimum_size = Vector2(150, 58)
				UIStyleKitScript.apply_compact_button(btn, 13, 7.0, 4.0)
				btn.pressed.connect(func(): _enter_placement("blueprint", str(bp_name), 8))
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
		btn.custom_minimum_size = Vector2(150, 58)
		btn.disabled = not bool(item["affordable"])
		UIStyleKitScript.apply_compact_button(btn, 13, 7.0, 4.0)
		btn.pressed.connect(func(): _enter_placement("building", bid, sz))
		_build_cards.add_child(btn)


func _refresh_inspector() -> void:
	_clear(_inspector_vbox)
	if _selected_unit_id >= 0:
		_build_moving_unit_inspector()
		return
	if _selected_exp_id >= 0:
		_build_expedition_inspector()
		return
	if _selected_conduit_tid >= 0:
		_build_conduit_tile_inspector()
		return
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
		UIStyleKitScript.apply_compact_button(dis_btn, 14, 8.0, 5.0)
		dis_btn.pressed.connect(func(): GameState.set_line_disabled(_selected_line_id, not bool(info["disabled"])))
		_inspector_vbox.add_child(dis_btn)
		var safe_btn := Button.new(); safe_btn.text = "安全拆除（待在途清零）"; safe_btn.disabled = not bool(info["can_safe_dismantle"])
		UIStyleKitScript.apply_compact_button(safe_btn, 14, 8.0, 5.0)
		safe_btn.pressed.connect(func():
			if GameState.dismantle_line(_selected_line_id, false)["ok"]:
				_selected_line_id = -1
		)
		_inspector_vbox.add_child(safe_btn)
		var force_btn := Button.new(); force_btn.text = "全部丢弃并立即拆除"
		UIStyleKitScript.apply_button_accent(force_btn, UIStyleKitScript.COLOR_CORAL, 0.25, 8.0, 5.0, 14)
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
		var can_control := bool(view.get("can_control", not bool(view.get("disconnected", false))))
		var read_only := bool(view.get("read_only", false))
		var disconnected := bool(view.get("disconnected", false))
		var lock_controls := not can_control
		var btype := str(b["type"])
		var b_bid := int(blk.get("id", -1))

		_add_insp_header("%s #%d（%dm×%dm · Lv.%d）" % [str(def["name"]), _selected_bid, int(b["size"]), int(b["size"]), int(b["level"])])

		# 方案 A 严格上下行状态横幅：断联红幅（无上行，历史快照） vs 仅上行只读琥珀幅（实时可读，不可遥控）
		if disconnected:
			var lost_days := maxf(0.0, GameState.game_time - float(view.get("snapshot_day", GameState.game_time)))
			var ban := _make_card(UIStyleKitScript.COLOR_CORAL, 4, Color(0.24, 0.06, 0.08, 0.94))
			ban.name = "DisconnectedBanner"
			var bl := Label.new()
			bl.text = "⚠ 通信中断（失联 %.1f 天 · 快照 Day %.1f）\n远程控制已锁定，仅靠本地网络中心自动化预案自保！" % [lost_days, float(view.get("snapshot_day", 0.0))]
			bl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			bl.add_theme_font_size_override("font_size", 14)
			bl.add_theme_color_override("font_color", Color(1.0, 0.80, 0.78))
			ban.add_child(bl)
			_inspector_vbox.add_child(ban)
		elif read_only:
			var rban := _make_card(UIStyleKitScript.COLOR_AMBER, 4, Color(0.20, 0.14, 0.05, 0.94))
			rban.name = "ReadOnlyBanner"
			var rl := Label.new()
			rl.text = "◉ 仅接入通信上行线（只读监测态）\n状态实时可读；远程启停/升级需另接通信下行线（供应优先度可在所属网络中心调控）。"
			rl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			rl.add_theme_font_size_override("font_size", 13)
			rl.add_theme_color_override("font_color", Color(1.0, 0.90, 0.62))
			rban.add_child(rl)
			_inspector_vbox.add_child(rban)

		# 真实施工建设进度条 + 取消未完工蓝图按钮（全额退还建材）
		var is_uc := bool(b.get("under_construction", false))
		if is_uc:
			var pct := clampf(float(b.get("build_progress", 0.0)) * 100.0, 0.0, 100.0)
			var ucard := _make_card(UIStyleKitScript.COLOR_AMBER, 3, Color(0.16, 0.12, 0.05, 0.92))
			var ul := Label.new()
			ul.text = "🏗 蓝图施工中：%.0f%%\n需接入物质网+送人网运送建材并派工完成建造" % pct
			ul.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			ul.add_theme_font_size_override("font_size", 14)
			ul.add_theme_color_override("font_color", UIStyleKitScript.COLOR_AMBER)
			ucard.add_child(ul)
			_inspector_vbox.add_child(ucard)

		var comm_tag := "实时双向" if int(cs.get("delay_min", 0)) == 0 else ("双向（%d 分钟前 · 信使）" % int(cs["delay_min"]))
		if disconnected:
			comm_tag = "通信中断（历史快照）"
		elif read_only:
			comm_tag = "仅上行只读" + ("" if int(cs.get("delay_min", 0)) == 0 else "（%d 分钟前）" % int(cs["delay_min"]))
		elif bool(cs.get("wireless", false)):
			comm_tag = "无线实时双向"

		# 室外区块信息严格遵循软黑雾
		var env_txt := ""
		if GameState.planet.has_quantitative_temp(b_bid):
			env_txt = "室外 %.1f°C" % float(blk.get("temp_c", 18.0))
		else:
			env_txt = "室外体感:%s（未建测温站）" % GameState.planet.qualitative_temp_label(float(blk.get("temp_c", 18.0)))
		if GameState.planet.has_quantitative_rad(b_bid):
			env_txt += " · %.2f mSv/h" % float(blk.get("rad_msv", 0.4))
		else:
			env_txt += " · 辐射未知"

		var fac: Dictionary = b.get("factors", {})
		_add_insp_text("通信：%s\n效率：y=%.0f%% (人%.0f%% 温%.0f%% 辐%.0f%% 电%.0f%% 水%.0f%%)\n建筑内温：%.1f°C（保温 U=%.2f · 供热 %.0fkW · 制冷 %.0fkW）\n%s · 水:%s · 天气:%s\n损坏阈值：%.1f~%.1f°C · 蓄电%.0fkWh · 蓄水%.1fm³" % [
			comm_tag, float(b["efficiency"]) * 100.0,
			float(fac.get("a", 1.0)) * 100.0, float(fac.get("b", 1.0)) * 100.0, float(fac.get("c", 1.0)) * 100.0,
			float(fac.get("d", 1.0)) * 100.0, float(fac.get("e", 1.0)) * 100.0,
			float(b.get("internal_temp_c", 18.0)), float(def.get("insulation_u", 0.35)),
			float(b.get("last_heat_applied_kw", 0.0)), float(b.get("last_cool_applied_kw", 0.0)),
			env_txt, str(blk.get("water_state", "")), str(blk.get("weather", "")),
			float(b["dmg_min"]), float(b["dmg_max"]), float(b["battery_kwh"]), float(b["tank_m3"])
		])

		# 建筑已接入的六大网络属性（含实体物理截面宽与所属网络中心设定的优先度）
		var links: Dictionary = view.get("links", {})
		_inspector_vbox.add_child(UIStyleKitScript.make_section_header("网络接入属性（单网接口 · 优先度归属中心）", Color(0.50, 0.86, 1.0)))
		var net_badges := HFlowContainer.new()
		net_badges.add_theme_constant_override("h_separation", 4)
		net_badges.add_theme_constant_override("v_separation", 4)
		var link_lines: Array[String] = []
		for nt in ["material", "people", "comm", "water", "power", "thermal"]:
			var nd := GameState.data.get_network(nt)
			var nname := str(nd.get("name", nt))
			var ncol := Color.html(str(nd.get("color", "#66d4ff")))
			if links.has(nt):
				var lk: Dictionary = links[nt]
				var lhid := int(lk.get("hub_id", -1))
				var pw := int(lk.get("physical_width", 1))
				var hp := GameState.net.get_hub_building_priority(lhid, _selected_bid, int(b.get("priority", 3)))
				var dir_tag := ""
				if bool(lk.get("has_input", false)) and bool(lk.get("has_output", false)):
					dir_tag = "双向"
				elif bool(lk.get("has_input", false)):
					dir_tag = "上行" if nt == "comm" else "输入"
				elif bool(lk.get("has_output", false)):
					dir_tag = "下行" if nt == "comm" else "输出"
				net_badges.add_child(UIStyleKitScript.make_badge("✓ %s" % nname, ncol, 13))
				link_lines.append("• %s：中心 #%d · %s · 截面宽 %d格 · P%d · 运力 %.0f" % [
					nname, lhid, dir_tag if not dir_tag.is_empty() else "未定", pw, hp, float(lk.get("cap", 0.0))
				])
			else:
				net_badges.add_child(UIStyleKitScript.make_badge("○ %s" % nname, Color(0.42, 0.48, 0.58), 13))
		_inspector_vbox.add_child(net_badges)
		if not link_lines.is_empty():
			_add_insp_text("\n".join(link_lines))
		else:
			_add_insp_text("尚未接入任何网络（铺设单网通道/管线接触本建筑四面任意一格即可接入）")

		if btype == "command_center":
			var s := GameState.sim
			_add_insp_text("战略储备：粮 %.0f · 水 %.1f m³ · 燃料 %.0f t\n指挥员：%d 醒 / %d 脱水（5 留 1，脱水产水存库）" % [
				s.cc_reserve_food, s.cc_reserve_water, s.cc_reserve_fuel, s.cc_awake_commanders, s.cc_dehydrated_commanders
			])
			var crow := HBoxContainer.new(); crow.add_theme_constant_override("separation", 5)
			var de_btn := Button.new(); de_btn.text = "指挥员脱水+1"; UIStyleKitScript.apply_compact_button(de_btn, 14, 7.0, 4.0)
			de_btn.pressed.connect(func(): GameState.set_commander_dehydrated_count(s.cc_dehydrated_commanders + 1))
			var wk_btn := Button.new(); wk_btn.text = "唤醒指挥员+1"; UIStyleKitScript.apply_compact_button(wk_btn, 14, 7.0, 4.0)
			wk_btn.pressed.connect(func(): GameState.set_commander_dehydrated_count(s.cc_dehydrated_commanders - 1))
			crow.add_child(de_btn); crow.add_child(wk_btn); _inspector_vbox.add_child(crow)

			var srow := HBoxContainer.new(); srow.add_theme_constant_override("separation", 5)
			var sm := Button.new(); sm.text = "供应-1"; UIStyleKitScript.apply_compact_button(sm, 14, 7.0, 4.0)
			sm.pressed.connect(func(): GameState.set_cc_supply_config(s.cc_supply_assigned - 1, s.cc_supply_dispatch))
			var sp := Button.new(); sp.text = "供应+1"; UIStyleKitScript.apply_compact_button(sp, 14, 7.0, 4.0)
			sp.pressed.connect(func(): GameState.set_cc_supply_config(s.cc_supply_assigned + 1, s.cc_supply_dispatch))
			var sd := Button.new(); sd.text = "外出:开" if s.cc_supply_dispatch else "外出:停"; UIStyleKitScript.apply_compact_button(sd, 14, 7.0, 4.0)
			sd.pressed.connect(func(): GameState.set_cc_supply_config(s.cc_supply_assigned, not s.cc_supply_dispatch))
			srow.add_child(sm); srow.add_child(sp); srow.add_child(sd); _inspector_vbox.add_child(srow)

			var rb := Button.new(); rb.text = "绝境重启：割一半储备生 5 人重建"; rb.disabled = s.awake_residents >= 5
			UIStyleKitScript.apply_button_accent(rb, UIStyleKitScript.COLOR_AMBER, 0.25, 8.0, 5.0, 14)
			rb.pressed.connect(func(): GameState.trigger_cc_reboot())
			_inspector_vbox.add_child(rb)
			return

		if is_uc:
			var cancel_bp := Button.new()
			cancel_bp.name = "CancelBlueprintButton"
			cancel_bp.text = "✕ 取消蓝图施工（退还 100% 建材）"
			cancel_bp.disabled = lock_controls
			cancel_bp.custom_minimum_size = Vector2(0, 40)
			UIStyleKitScript.apply_button_accent(cancel_bp, UIStyleKitScript.COLOR_CORAL, 0.30, 8.0, 6.0, 14)
			cancel_bp.pressed.connect(func():
				var r := GameState.cancel_blueprint(_selected_bid)
				if r["ok"]:
					_selected_bid = -1
					_globe.set_selected_building(-1)
				else:
					GameState._post_message(str(r.get("reason", "")), "warn")
			)
			_inspector_vbox.add_child(cancel_bp)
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
				mb.disabled = lock_controls
				var mid := str(pair[1])
				if s.dehydrate_mode == mid:
					UIStyleKitScript.apply_button_accent(mb, UIStyleKitScript.COLOR_AMBER, 0.32, 6.0, 5.0, 14)
				else:
					UIStyleKitScript.apply_compact_button(mb, 14, 6.0, 5.0)
				mb.pressed.connect(func(): GameState.set_dehydrate_mode(mid))
				dmode_row.add_child(mb)
			_inspector_vbox.add_child(dmode_row)
		elif btype == "dehydration_vault":
			var s := GameState.sim
			_add_insp_text("【干体存储库存】\n全文明已入库干体：%d / %d 人" % [s.dehydrated_pop, s.get_vault_capacity()])
		elif btype == "expedition_hub":
			_build_expedition_hub_ui(b, lock_controls)
		elif btype == "launch_pad":
			_build_launch_pad_ui(lock_controls)

		var hub_st: Dictionary = view.get("hub", {})
		if not hub_st.is_empty():
			_build_hub_automation_ui(hub_st, int(view.get("automation_stage", 0)), lock_controls)

		var r1 := HBoxContainer.new(); r1.add_theme_constant_override("separation", 5)
		var en := Button.new(); en.text = "关闭" if bool(b["enabled"]) else "远程启动"; en.size_flags_horizontal = Control.SIZE_EXPAND_FILL; en.disabled = lock_controls
		UIStyleKitScript.apply_compact_button(en, 14, 6.0, 4.0)
		en.pressed.connect(func():
			var r := GameState.set_building_enabled(_selected_bid, not bool(b["enabled"]))
			if not r["ok"]:
				GameState._post_message(str(r["reason"]), "warn")
		)
		var up := Button.new(); up.text = "升级"; up.size_flags_horizontal = Control.SIZE_EXPAND_FILL; up.disabled = lock_controls; UIStyleKitScript.apply_compact_button(up, 14, 6.0, 4.0)
		up.pressed.connect(func(): GameState.upgrade_building(_selected_bid))
		var rf := Button.new(); rf.text = "加固"; rf.size_flags_horizontal = Control.SIZE_EXPAND_FILL; rf.disabled = lock_controls; UIStyleKitScript.apply_compact_button(rf, 14, 6.0, 4.0)
		rf.pressed.connect(func(): GameState.reinforce_building(_selected_bid))
		r1.add_child(en); r1.add_child(up); r1.add_child(rf); _inspector_vbox.add_child(r1)

		var r2 := HBoxContainer.new(); r2.add_theme_constant_override("separation", 5)
		var bat := Button.new(); bat.text = "+蓄电池"; bat.size_flags_horizontal = Control.SIZE_EXPAND_FILL; bat.disabled = lock_controls; UIStyleKitScript.apply_compact_button(bat, 14, 6.0, 4.0)
		bat.pressed.connect(func(): GameState.install_building_buffer(_selected_bid, "battery"))
		var tnk := Button.new(); tnk.text = "+蓄水池"; tnk.size_flags_horizontal = Control.SIZE_EXPAND_FILL; tnk.disabled = lock_controls; UIStyleKitScript.apply_compact_button(tnk, 14, 6.0, 4.0)
		tnk.pressed.connect(func(): GameState.install_building_buffer(_selected_bid, "tank"))
		var bp := Button.new(); bp.text = "存蓝图"; bp.size_flags_horizontal = Control.SIZE_EXPAND_FILL; UIStyleKitScript.apply_compact_button(bp, 14, 6.0, 4.0)
		bp.pressed.connect(func(): GameState.save_blueprint("模块_%d" % _selected_bid, _selected_bid))
		r2.add_child(bat); r2.add_child(tnk); r2.add_child(bp); _inspector_vbox.add_child(r2)

		if int(def.get("housing", 0)) > 0:
			var drow := HBoxContainer.new(); drow.add_theme_constant_override("separation", 5)
			for pair in [["转移拆", "transfer"], ["脱水拆", "dehydrate"], ["强驱拆", "evict"]]:
				var db := Button.new(); db.text = str(pair[0]); db.size_flags_horizontal = Control.SIZE_EXPAND_FILL; db.disabled = lock_controls
				UIStyleKitScript.apply_compact_button(db, 13, 5.0, 4.0)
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
			var dm := Button.new(); dm.text = "拆除回收 (50% 建材)"; dm.disabled = lock_controls
			UIStyleKitScript.apply_button_accent(dm, UIStyleKitScript.COLOR_CORAL, 0.22, 6.0, 4.0, 14)
			dm.pressed.connect(func():
				if GameState.demolish_building(_selected_bid, "transfer")["ok"]:
					_selected_bid = -1
			)
			_inspector_vbox.add_child(dm)
		return

	if _selected_tid >= 0:
		var info := GameState.describe_tile(_selected_tid)
		var rid := int(info["region_id"])
		var bid := int(info["block_id"])
		var rview := GameState.get_region_view(rid)
		var intel := int(info.get("intel_state", 0))
		_inspector_panel.visible = true
		_add_insp_header("大区：%s（6km×6km · 25 块）" % str(info["region_name"]))

		var climate_txt := ""
		if bool(info.get("has_quant_temp", false)):
			var r_str := ("%.2f mSv/h" % float(info["rad_msv"])) if bool(info.get("has_quant_rad", false)) else "辐射未测"
			climate_txt = "实时监测：%.1f°C · %s · 水:%s · 天气:%s\n电磁频谱：IR %.0f · VIS %.0f · UV %.1f · Xγ %.3f W/m²" % [
				float(info["temp_c"]), r_str, str(info["water_state"]), str(info["weather"]),
				float(info["em_ir_wm2"]), float(info["em_vis_wm2"]), float(info["em_uv_wm2"]), float(info["em_xray_wm2"])
			]
		elif intel == CubeSphereMapScript.INTEL_EXPLORED_STALE:
			var snap: Dictionary = info.get("snapshot", {})
			climate_txt = "探险历史快照（Day %.1f）：体感 %s · 水:%s · 天气:%s\n（未建测温站/辐射站，无实时精确度数）" % [
				float(snap.get("day", 0.0)), GameState.planet.qualitative_temp_label(float(snap.get("temp_c", 18.0))),
				str(snap.get("water_state", "")), str(snap.get("weather", ""))
			]
		elif intel == CubeSphereMapScript.INTEL_HUMAN_QUAL:
			climate_txt = "人类定性感温：%s（未建测温站，无精确 °C 与辐射数据）" % str(info.get("temp_qual", "温和宜人"))
		else:
			climate_txt = "未勘探盲区（可见宏观地貌，温辐与 3×3 矿藏未知；请从「探险中心」派出探险队）"

		var mineral_txt := "未勘探（需探险中心勘探 1,200m 区块）"
		if bool(info.get("explored", false)):
			var grid: Array = GameState.planet.get_block_mineral_grid(bid)
			var dep_map := {1: "铁", 2: "铜", 3: "硅", 4: "燃", 5: "稀"}
			var items: Array[String] = []
			for sc_v in grid:
				var sc: Dictionary = sc_v
				var k := int(sc["kind"])
				if k > 0 and float(sc["tons"]) > 1.0:
					items.append("%s(%.0ft)" % [str(dep_map.get(k, "矿")), float(sc["tons"])])
			mineral_txt = "3×3 子格矿藏：" + (", ".join(items) if not items.is_empty() else "贫矿区")

		_add_insp_text("地块 (%d,%d) · %s · 临河：%s\n当前 400m 子格：%s（%.0f t）\n%s\n%s\n本大区设施：%d 座 · 陆地占比：%.0f%%" % [
			int(info["u"]), int(info["v"]), str(info["terrain_name"]), "是" if bool(info["near_river"]) else "否",
			str(info["deposit_name"]), float(info["deposit_tons"]),
			mineral_txt, climate_txt,
			int(rview.get("building_count", 0)), float(rview.get("land_frac", 0.0)) * 100.0
		])
		var lock_btn := Button.new()
		if _globe.get_locked_region_id() == rid:
			lock_btn.text = "◎ 退出区域锁定（返回全球视角）"
			lock_btn.pressed.connect(func(): _globe.unlock_region())
		else:
			lock_btn.text = "◎ 锁定此区域进入微操视角（6km×6km）"
			lock_btn.pressed.connect(func(): _lock_region_at_tile(_selected_tid))
		UIStyleKitScript.apply_button_accent(lock_btn, UIStyleKitScript.COLOR_EMERALD, 0.28, 8.0, 5.0)
		_inspector_vbox.add_child(lock_btn)
		return

	_inspector_panel.visible = false


func _build_conduit_tile_inspector() -> void:
	var info := GameState.inspect_conduit_tile(_selected_conduit_tid)
	if info.is_empty():
		_selected_conduit_tid = -1
		_globe.clear_entity_selection()
		_inspector_panel.visible = false
		return
	_inspector_panel.visible = true
	var u := int(info["u"])
	var v := int(info["v"])
	_add_insp_header("线网小建筑 · 地块 (%d,%d)（1m×1m）" % [u, v])

	# 承载网络属性（网络即设施属性，支持同格跨网重叠）
	var carried: Array = info.get("carried_networks", [])
	_inspector_vbox.add_child(UIStyleKitScript.make_section_header("承载网络属性（设施属性）", UIStyleKitScript.COLOR_CYAN))
	var nflow := HFlowContainer.new()
	nflow.add_theme_constant_override("h_separation", 5)
	nflow.add_theme_constant_override("v_separation", 4)
	for nw_v in carried:
		var nw: Dictionary = nw_v
		nflow.add_child(UIStyleKitScript.make_badge(str(nw["name"]), Color.html(str(nw.get("color", "#66d4ff"))), 14))
	_inspector_vbox.add_child(nflow)

	# 所在地块环境（遵循软黑雾）
	var tinfo := GameState.describe_tile(_selected_conduit_tid)
	var env_txt := ""
	if bool(tinfo.get("has_quant_temp", false)):
		env_txt = "环境：%.1f°C" % float(tinfo.get("temp_c", 18.0))
	else:
		env_txt = "环境体感：%s（未建测温站）" % str(tinfo.get("temp_qual", "温和"))
	if bool(tinfo.get("has_quant_rad", false)):
		env_txt += " · %.2f mSv/h" % float(tinfo.get("rad_msv", 0.0))
	else:
		env_txt += " · 辐射未知"
	_add_insp_text("%s · 地形：%s · 水:%s" % [env_txt, str(tinfo.get("terrain_name", "")), str(tinfo.get("water_state", ""))])

	# 已铺设的各层单网固定线网小建筑（支持同格最多 6 网叠放，严禁同网反向相接）
	var conduits: Array = info.get("conduits", [])
	_inspector_vbox.add_child(UIStyleKitScript.make_section_header("已铺设单网设施（%d 层叠放）" % conduits.size(), Color(0.95, 0.78, 0.34)))
	for c_v in conduits:
		var cd: Dictionary = c_v
		var cid := str(cd["id"])
		var dmg := bool(cd.get("damaged", false))
		var sep := bool(cd.get("separated", false))
		var tier := int(cd.get("tier", 1))
		var n_col := Color.html(str(cd.get("network_color", "#66d4ff")))
		var accent := UIStyleKitScript.COLOR_CORAL if dmg else n_col
		var card := _make_card(accent, 3, Color(0.06, 0.095, 0.16, 0.92))
		var cvb := VBoxContainer.new()
		cvb.add_theme_constant_override("separation", 4)
		card.add_child(cvb)

		var title := Label.new()
		title.text = "[%s · T%d] %s · %s" % [str(cd.get("network_name", "")), tier, str(cd["name"]), "⚠ 已损坏断流" if dmg else "✓ 完好运行"]
		title.add_theme_font_size_override("font_size", 15)
		title.add_theme_color_override("font_color", accent)
		title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		cvb.add_child(title)

		var meta := Label.new()
		var kind_desc := "分离型（高低温不毁通道本体，仅影响在途载体）" if sep else "一体型（本体承受温辐超限损坏）"
		meta.text = "方向：%s · 运力倍率：%.1f× · 基准速：%.0f km/h\n结构：%s\n损坏阈值：%.0f~%.0f°C / %.0f mSv/h\n扩容提示：横向并排铺设扩宽截面，原地铺设更高级设施纵向升级" % [
			str(cd.get("dir_name", "自动判向")),
			float(cd.get("cap_mult", 1.0)),
			float(cd.get("base_speed_kmh", 6.0)),
			kind_desc,
			float(cd.get("dmg_min", -40.0)), float(cd.get("dmg_max", 90.0)), float(cd.get("rad_dmg", 30.0)),
		]
		meta.add_theme_font_size_override("font_size", 13)
		meta.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		cvb.add_child(meta)

		var cid_copy := cid
		var tid_copy := _selected_conduit_tid
		var del_btn := Button.new()
		del_btn.text = "拆除本层 (返50%建材)"
		UIStyleKitScript.apply_button_accent(del_btn, UIStyleKitScript.COLOR_CORAL, 0.24, 6.0, 4.0, 13)
		del_btn.pressed.connect(func():
			var r := GameState.dismantle_conduit_tile(cid_copy, tid_copy)
			if not r["ok"]:
				GameState._post_message(str(r.get("reason", "")), "warn")
		)
		cvb.add_child(del_btn)
		_inspector_vbox.add_child(card)

	# 途经逻辑线路（支持查看方向、瓶颈容量、停用排空与拆除）
	var pass_lines: Array = info.get("lines", [])
	if not pass_lines.is_empty():
		_inspector_vbox.add_child(UIStyleKitScript.make_section_header("途经逻辑线路（%d 条）" % pass_lines.size(), Color(0.62, 0.84, 1.0)))
		for ln_v in pass_lines:
			var ln: Dictionary = ln_v
			var lid := int(ln["id"])
			_add_insp_text("线路 #%d · %s（%s）\n状态：%s · 最狭隘 %d 格 · 瓶颈 %.1f · 在途 %d 支\n目标：%s" % [
				lid, str(ln["net_name"]), str(ln["mode_name"]),
				"停用排空中" if bool(ln["disabled"]) else "正常发送",
				int(ln["min_width"]), float(ln["effective_cap"]), int(ln["in_transit"]),
				", ".join(ln["targets"]) if not (ln["targets"] as Array).is_empty() else "无"
			])
			var lrow := HBoxContainer.new(); lrow.add_theme_constant_override("separation", 4)
			var dis_b := Button.new(); dis_b.text = "恢复" if bool(ln["disabled"]) else "停用排空"; dis_b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			UIStyleKitScript.apply_compact_button(dis_b, 13, 5.0, 3.0)
			dis_b.pressed.connect(func(): GameState.set_line_disabled(lid, not bool(ln["disabled"])))
			var safe_b := Button.new(); safe_b.text = "安全拆"; safe_b.disabled = not bool(ln["can_safe_dismantle"]); safe_b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			UIStyleKitScript.apply_compact_button(safe_b, 13, 5.0, 3.0)
			safe_b.pressed.connect(func(): GameState.dismantle_line(lid, false))
			var frc_b := Button.new(); frc_b.text = "强拆丢弃"; frc_b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			UIStyleKitScript.apply_button_accent(frc_b, UIStyleKitScript.COLOR_CORAL, 0.24, 5.0, 3.0, 13)
			frc_b.pressed.connect(func(): GameState.dismantle_line(lid, true))
			lrow.add_child(dis_b); lrow.add_child(safe_b); lrow.add_child(frc_b)
			_inspector_vbox.add_child(lrow)

	# 当前途经此格的移动小建筑
	var units_here: Array = info.get("units_here", [])
	if not units_here.is_empty():
		_inspector_vbox.add_child(UIStyleKitScript.make_section_header("途经移动小建筑（%d 支）" % units_here.size(), UIStyleKitScript.COLOR_EMERALD))
		for uh_v in units_here:
			var uh: Dictionary = uh_v
			var ek := str(uh["entity_kind"])
			var eid := int(uh["id"])
			var ubtn := Button.new()
			ubtn.text = "🚚 查看 #%d · %s" % [eid, str(uh["label"])]
			UIStyleKitScript.apply_button_accent(ubtn, UIStyleKitScript.COLOR_CORAL if bool(uh.get("is_wreck", false)) else UIStyleKitScript.COLOR_EMERALD, 0.24, 7.0, 4.0, 14)
			ubtn.pressed.connect(func():
				if ek == "expedition":
					_on_expedition_clicked(eid)
				else:
					_on_unit_clicked(eid)
			)
			_inspector_vbox.add_child(ubtn)


func _build_moving_unit_inspector() -> void:
	var info := GameState.inspect_moving_unit(_selected_unit_id)
	if info.is_empty():
		_selected_unit_id = -1
		_globe.clear_entity_selection()
		_inspector_panel.visible = false
		return
	_inspector_panel.visible = true
	var is_wreck := bool(info.get("is_wreck", false))
	_add_insp_header("移动小建筑 #%d · %s" % [int(info["id"]), str(info["kind_name"])])

	if is_wreck:
		var wcard := _make_card(UIStyleKitScript.COLOR_CORAL, 4, Color(0.24, 0.06, 0.08, 0.94))
		var wl := Label.new()
		wl.text = "⚠ 已损毁化为阻路残骸（人货同灭）\n当前正阻塞该段道路，需由所属网络中心消耗建材派出工程维修车清理！"
		wl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		wl.add_theme_font_size_override("font_size", 14)
		wl.add_theme_color_override("font_color", Color(1.0, 0.80, 0.78))
		wcard.add_child(wl)
		_inspector_vbox.add_child(wcard)

	var tinfo := GameState.describe_tile(int(info["current_tid"]))
	var env_txt := ("%.1f°C" % float(tinfo.get("temp_c", 18.0))) if bool(tinfo.get("has_quant_temp", false)) else ("体感:%s" % str(tinfo.get("temp_qual", "温和")))
	if bool(tinfo.get("has_quant_rad", false)):
		env_txt += " · %.2f mSv/h" % float(tinfo.get("rad_msv", 0.0))
	else:
		env_txt += " · 辐射未知"

	var cargo_dict: Dictionary = info.get("cargo", {})
	var cargo_txt := "无"
	if not cargo_dict.is_empty():
		var cparts: Array[String] = []
		for k in cargo_dict:
			cparts.append("%s %.1f" % [str(k), float(cargo_dict[k])])
		cargo_txt = " · ".join(cparts)

	_add_insp_text("归属网络：%s\n所属固定中心：%s (#%d)\n行驶目标：%s\n当前坐标：(%d, %d) · 进度：%d/%d 格（%.0f%%）\n车载乘员：%d 人 · 载荷：%s\n额定移速：%.1f 格/天\n耐受阈值：%.0f~%.0f°C · 辐射 ≤%.0f mSv/h\n当前路段环境：%s" % [
		str(info["net_name"]),
		str(info["hub_name"]), int(info["hub_id"]),
		str(info["target_name"]),
		int(info["u"]), int(info["v"]),
		int(info["path_idx"]) + 1, int(info["path_len"]), float(info["progress_pct"]),
		int(info["passengers"]), cargo_txt,
		float(info["speed"]),
		float(info["dmg_min"]), float(info["dmg_max"]), float(info["rad_dmg"]),
		env_txt
	])

	var jrow := HBoxContainer.new(); jrow.add_theme_constant_override("separation", 5)
	var hid := int(info["hub_id"])
	if hid >= 0 and GameState.sim.buildings.has(hid):
		var hb_btn := Button.new(); hb_btn.text = "查看所属中心"; hb_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		UIStyleKitScript.apply_button_accent(hb_btn, UIStyleKitScript.COLOR_CYAN, 0.24, 6.0, 4.0, 14)
		hb_btn.pressed.connect(func(): _on_building_clicked(hid))
		jrow.add_child(hb_btn)
	var tbid := int(info["target_building_id"])
	if tbid >= 0 and GameState.sim.buildings.has(tbid):
		var tb_btn := Button.new(); tb_btn.text = "查看目标建筑"; tb_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		UIStyleKitScript.apply_compact_button(tb_btn, 14, 6.0, 4.0)
		tb_btn.pressed.connect(func(): _on_building_clicked(tbid))
		jrow.add_child(tb_btn)
	if jrow.get_child_count() > 0:
		_inspector_vbox.add_child(jrow)

	var cur_tid := int(info["current_tid"])
	if GameState.net.has_any_conduit_at_tile(cur_tid):
		var rd_btn := Button.new(); rd_btn.text = "查看脚下线网设施 (%d,%d)" % [int(info["u"]), int(info["v"])]
		UIStyleKitScript.apply_compact_button(rd_btn, 14, 6.0, 4.0)
		rd_btn.pressed.connect(func(): _on_conduit_tile_clicked(cur_tid))
		_inspector_vbox.add_child(rd_btn)


func _build_expedition_inspector() -> void:
	var info := GameState.inspect_expedition(_selected_exp_id)
	if info.is_empty():
		_selected_exp_id = -1
		_globe.clear_entity_selection()
		_inspector_panel.visible = false
		return
	_inspector_panel.visible = true
	_add_insp_header("托管探险队 #%d · %s" % [int(info["id"]), str(info["name"])])

	var tinfo := GameState.describe_tile(int(info["current_tid"]))
	var env_txt := ("%.1f°C" % float(tinfo.get("temp_c", 18.0))) if bool(tinfo.get("has_quant_temp", false)) else ("体感:%s" % str(tinfo.get("temp_qual", "温和")))
	var smp_txt := GameState.data.format_cost(info.get("samples", {}))
	if smp_txt == "无耗材":
		smp_txt = "尚未采集（到达目标区块后自动钻取）"

	_add_insp_text("所属固定中心：%s (#%d)\n任务状态：%s（%.0f%%）\n目标 1,200m 区块：#%d · 单程 %.1f km（已行 %.1f km）\n当前坐标：(%d, %d) · 环境：%s\n携带样本：%s\n载具防护阈值：%.0f~%.0f°C · 辐射 ≤%.0f mSv/h\n（遇极端环境超限将人货同灭并丢失未传回情报）" % [
		str(info["hub_name"]), int(info["hub_id"]),
		str(info["state_name"]), float(info["progress_pct"]),
		int(info["target_block_id"]), float(info["dist_km"]), float(info["travelled_km"]),
		int(info["u"]), int(info["v"]), env_txt,
		smp_txt,
		float(info["dmg_min"]), float(info["dmg_max"]), float(info["rad_dmg"])
	])

	var hid := int(info["hub_id"])
	if hid >= 0 and GameState.sim.buildings.has(hid):
		var hb_btn := Button.new(); hb_btn.text = "查看所属探险中心 (#%d)" % hid
		UIStyleKitScript.apply_button_accent(hb_btn, UIStyleKitScript.COLOR_AMBER, 0.26, 8.0, 5.0, 14)
		hb_btn.pressed.connect(func(): _on_building_clicked(hid))
		_inspector_vbox.add_child(hb_btn)


func _build_expedition_hub_ui(p_b: Dictionary, p_disconnected: bool) -> void:
	_inspector_vbox.add_child(UIStyleKitScript.make_section_header("探险队调度（自动往返勘探 1,200m 区块）", UIStyleKitScript.COLOR_AMBER))
	var active_lines: Array[String] = []
	for ex_v in GameState.net.expeditions:
		var ex: Dictionary = ex_v
		if int(ex.get("hub_id", -1)) != _selected_bid:
			continue
		var st := str(ex.get("state", ""))
		if st == "done" or st == "lost":
			continue
		var st_cn := "出发中" if st == "outbound" else ("实地勘探中" if st == "surveying" else "携样返航中")
		active_lines.append("• 区块 #%d：%s（%.0f%%）" % [int(ex["target_block_id"]), st_cn, float(ex.get("progress", 0.0)) * 100.0])
	if active_lines.is_empty():
		_add_insp_text("当前无在途探险队。遇极端天气全灭将损失样本与情报。")
	else:
		_add_insp_text("\n".join(active_lines))

	# 查找本中心附近最多 4 块未勘探陆地 1,200m 区块
	var hub_dir := CubeSphereMapScript.tile_to_dir(int(p_b["face"]), int(p_b["u"]), int(p_b["v"]))
	var cands: Array = []
	var hub_bid := CubeSphereMapScript.block_id_of(int(p_b["face"]), int(p_b["u"]), int(p_b["v"]))
	var bc := CubeSphereMapScript.block_coords(hub_bid)
	for dv in range(-5, 6):
		for du in range(-5, 6):
			var bu := bc.y + du
			var bv := bc.z + dv
			if bu < 0 or bu >= CubeSphereMapScript.BLOCKS_PER_EDGE or bv < 0 or bv >= CubeSphereMapScript.BLOCKS_PER_EDGE:
				continue
			var tbid := (bc.x * CubeSphereMapScript.BLOCKS_PER_EDGE + bv) * CubeSphereMapScript.BLOCKS_PER_EDGE + bu
			if GameState.planet.blk_explored[tbid] != 0 or GameState.planet.blk_land_frac[tbid] < 0.25:
				continue
			var ang := acos(clampf(hub_dir.dot(GameState.planet.blk_dir[tbid]), -1.0, 1.0))
			var dist_km := ang * CubeSphereMapScript.EQUIV_RADIUS_KM
			cands.append({"bid": tbid, "dist_km": dist_km})
	cands.sort_custom(func(a, b): return float(a["dist_km"]) < float(b["dist_km"]))
	for i in mini(4, cands.size()):
		var tbid := int(cands[i]["bid"])
		var dkm := float(cands[i]["dist_km"])
		var btn := Button.new()
		btn.text = "派出探险队 → 区块 #%d（距 %.1f km）" % [tbid, dkm]
		btn.disabled = p_disconnected or bool(p_b.get("under_construction", false))
		UIStyleKitScript.apply_button_accent(btn, UIStyleKitScript.COLOR_AMBER, 0.24, 6.0, 3.0)
		btn.pressed.connect(func():
			var r := GameState.dispatch_expedition(_selected_bid, tbid)
			if not r["ok"]:
				GameState._post_message(str(r.get("reason", "")), "warn")
		)
		_inspector_vbox.add_child(btn)


func _build_launch_pad_ui(p_disconnected: bool) -> void:
	_inspector_vbox.add_child(UIStyleKitScript.make_section_header("近地轨道卫星发射台", UIStyleKitScript.COLOR_CYAN))
	var sat_defs := [
		["weather", "发射气象遥感卫星（点亮全球软黑雾）", GameState.planet.satellite_weather_active],
		["comm", "发射同步通信卫星（覆盖全球无线通信）", GameState.planet.satellite_comm_active],
		["telescope", "发射空间望远镜（实时全天轨道追踪）", GameState.sim.satellite_telescope_launched],
	]
	for entry in sat_defs:
		var kind := str(entry[0])
		var deployed := bool(entry[2])
		var btn := Button.new()
		btn.text = ("✓ 已入轨：" if deployed else "🚀 ") + str(entry[1])
		btn.disabled = deployed or p_disconnected
		UIStyleKitScript.apply_button_accent(btn, UIStyleKitScript.COLOR_EMERALD if deployed else UIStyleKitScript.COLOR_CYAN, 0.26, 6.0, 3.0)
		btn.pressed.connect(func():
			var r := GameState.launch_satellite(kind)
			if not r["ok"]:
				GameState._post_message(str(r.get("reason", "")), "warn")
		)
		_inspector_vbox.add_child(btn)


func _build_hub_automation_ui(p_hub_st: Dictionary, p_stage: int, p_disconnected: bool) -> void:
	var mstock_str := GameState.data.format_cost(p_hub_st.get("maint_stock", {}))
	var hub_id := _selected_bid
	var nt := str(p_hub_st.get("net_type", "material"))
	_add_insp_text("覆盖半径：%d m · 单格基准运力：%.0f · 接入：%d 座 · 维保备料：%s" % [
		int(p_hub_st["radius"]), float(p_hub_st["interface_cap"]),
		(p_hub_st["connected_buildings"] as Array).size(), mstock_str if not mstock_str.is_empty() else "无"
	])

	# 网络中心专属高亮开关（高亮本中心全部输入/输出线网与接入建筑，青=输出 / 金=输入）
	var is_hl: bool = int(_globe.get_highlighted_hub()) == hub_id
	var hl_btn := Button.new()
	hl_btn.name = "HubHighlightToggle"
	hl_btn.text = "✕ 取消中心网络高亮（青=输出 / 金=输入）" if is_hl else "◎ 高亮显示本中心管辖网络"
	if is_hl:
		UIStyleKitScript.apply_button_accent(hl_btn, UIStyleKitScript.COLOR_AMBER, 0.34, 8.0, 5.0, 14)
	else:
		UIStyleKitScript.apply_button_accent(hl_btn, UIStyleKitScript.COLOR_CYAN, 0.28, 8.0, 5.0, 14)
	hl_btn.pressed.connect(func():
		_globe.set_highlighted_hub(-1 if int(_globe.get_highlighted_hub()) == hub_id else hub_id)
		_refresh_inspector()
	)
	_inspector_vbox.add_child(hl_btn)

	var lbtn := Button.new(); lbtn.text = "从此中心拉出逻辑线路"; lbtn.disabled = p_disconnected
	UIStyleKitScript.apply_compact_button(lbtn, 14, 8.0, 4.0)
	lbtn.pressed.connect(func():
		_line_source_hub_id = hub_id
		_enter_placement("line", nt, 1)
	)
	_inspector_vbox.add_child(lbtn)

	var safe_on := bool(p_hub_st.get("safe_auto_repair", true))
	var sf := Button.new(); sf.text = "安全自动派修：开" if safe_on else "安全自动派修：关"; sf.disabled = p_disconnected
	UIStyleKitScript.apply_compact_button(sf, 14, 7.0, 4.0)
	sf.pressed.connect(func(): GameState.set_hub_safe_auto_repair(hub_id, not safe_on))
	_inspector_vbox.add_child(sf)

	# 本网接入建筑优先度调度（由本网络中心统一调控，不依赖目标建筑自身通信下行线！）
	var conn_bids: Array = p_hub_st.get("connected_buildings", [])
	_inspector_vbox.add_child(UIStyleKitScript.make_section_header("本网供应优先度调控（%d 座接入）" % conn_bids.size(), UIStyleKitScript.COLOR_AMBER))
	if conn_bids.is_empty():
		_add_insp_text("当前无接入建筑（铺设本网单网通道接触建筑四面即可自动接入）。")
	else:
		var shown := 0
		for bid_v in conn_bids:
			var tbid := int(bid_v)
			if not GameState.sim.buildings.has(tbid) or tbid == GameState.sim.cc_id:
				continue
			var tb: Dictionary = GameState.sim.buildings[tbid]
			var tdef := GameState.data.get_building(str(tb["type"]))
			var lk: Dictionary = (GameState.net.building_links.get(tbid, {}) as Dictionary).get(nt, {})
			var pw := int(lk.get("physical_width", 1))
			var cur_p := GameState.net.get_hub_building_priority(hub_id, tbid, int(tb.get("priority", 3)))
			var prow := HBoxContainer.new()
			prow.add_theme_constant_override("separation", 3)
			var tlbl := Label.new()
			tlbl.text = "%s#%d(宽%d)" % [str(tdef.get("name", tb["type"])), tbid, pw]
			tlbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			tlbl.clip_text = true
			tlbl.add_theme_font_size_override("font_size", 13)
			prow.add_child(tlbl)
			for pv in range(1, 6):
				var pbtn := Button.new()
				pbtn.text = str(pv)
				pbtn.custom_minimum_size = Vector2(26, 24)
				pbtn.disabled = p_disconnected
				if pv == cur_p:
					UIStyleKitScript.apply_button_accent(pbtn, UIStyleKitScript.COLOR_CYAN, 0.34, 3.0, 2.0, 12)
				else:
					UIStyleKitScript.apply_compact_button(pbtn, 12, 3.0, 2.0)
				var target_b := tbid
				var target_p := pv
				pbtn.pressed.connect(func():
					var r := GameState.set_hub_building_priority(hub_id, target_b, target_p)
					if not r["ok"]:
						GameState._post_message(str(r.get("reason", "")), "warn")
				)
				prow.add_child(pbtn)
			_inspector_vbox.add_child(prow)
			shown += 1
			if shown >= 8:
				if conn_bids.size() > 8:
					_add_insp_text("（其余 %d 座接入建筑按默认优先度调度）" % (conn_bids.size() - shown))
				break

	# 四阶段网络中心本地自动化面板
	var stage_names := {
		0: "阶段 0：仅静态优先级（研发「电气化」解锁阈值自动化）",
		1: "阶段 1：本中心阈值 + 回差控制",
		2: "阶段 2：跨中心联动 + 断联心跳转态",
		3: "阶段 3：命名多模式状态机 + 蓝图继承",
	}
	_inspector_vbox.add_child(UIStyleKitScript.make_section_header("本地自动化预案（%s）" % ("S%d" % p_stage), Color(0.56, 0.86, 1.0)))
	var cur_mode := str(p_hub_st.get("active_mode", "normal"))
	var rules: Array = p_hub_st.get("automation_rules", [])
	_add_insp_text("%s\n当前运行模式：%s · 已装载规则：%d 条" % [str(stage_names.get(p_stage, "")), cur_mode, rules.size()])

	if p_stage >= 3:
		var mrow := GridContainer.new(); mrow.columns = 2
		mrow.add_theme_constant_override("h_separation", 4); mrow.add_theme_constant_override("v_separation", 4)
		for pair in [
			["常态满产", "normal"],
			["极寒龟缩", "cold_turtle"],
			["极热散热优先", "heat_cooling"],
			["黑启动复苏", "blackstart_recover"],
		]:
			var mid := str(pair[1])
			var mb := Button.new(); mb.text = ("● " if cur_mode == mid else "") + str(pair[0])
			mb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			mb.disabled = p_disconnected
			if cur_mode == mid:
				UIStyleKitScript.apply_button_accent(mb, UIStyleKitScript.COLOR_EMERALD, 0.30, 6.0, 4.0, 13)
			else:
				UIStyleKitScript.apply_compact_button(mb, 13, 6.0, 4.0)
			mb.pressed.connect(func(): GameState.set_hub_mode(_selected_bid, mid))
			mrow.add_child(mb)
		_inspector_vbox.add_child(mrow)

	if p_stage >= 1:
		for r_v in rules:
			var r: Dictionary = r_v
			var c1: Dictionary = r.get("cond1", r)
			_add_insp_text("  • 若 %s %s %.1f（回差 %.1f）→ %s" % [
				str(c1.get("metric", "")), str(c1.get("op", "<")), float(c1.get("value", 0.0)),
				float(c1.get("hysteresis", 0.0)), str(r.get("action", ""))
			])
		var prow := HFlowContainer.new()
		prow.add_theme_constant_override("h_separation", 4); prow.add_theme_constant_override("v_separation", 4)
		var presets: Array = [
			["+ 低温保核", {"cond1": {"metric": "local_temp", "op": "<", "value": -5.0, "hysteresis": 3.0}, "logic_op": "single", "action": "mode_cold_turtle"}],
			["+ 高温散热", {"cond1": {"metric": "local_temp", "op": ">", "value": 42.0, "hysteresis": 3.0}, "logic_op": "single", "action": "mode_heat_cooling"}],
			["+ 缺水限产", {"cond1": {"metric": "water_stock", "op": "<", "value": 30.0, "hysteresis": 15.0}, "logic_op": "single", "action": "shed_low_priority", "param": 3}],
		]
		if p_stage >= 2:
			presets.append(["+ 断联>6h龟缩", {"cond1": {"metric": "comm_lost_hours", "op": ">", "value": 6.0, "hysteresis": 1.0}, "logic_op": "single", "action": "mode_cold_turtle"}])
		for pr in presets:
			var pbtn := Button.new(); pbtn.text = str(pr[0]); pbtn.disabled = p_disconnected
			UIStyleKitScript.apply_compact_button(pbtn, 13, 6.0, 3.0)
			var rule_copy: Dictionary = (pr[1] as Dictionary).duplicate(true)
			pbtn.pressed.connect(func():
				var next_rules: Array = rules.duplicate(true)
				next_rules.append(rule_copy)
				GameState.set_hub_automation_rules(_selected_bid, next_rules)
			)
			prow.add_child(pbtn)
		if not rules.is_empty():
			var clr := Button.new(); clr.text = "清空规则"; clr.disabled = p_disconnected
			UIStyleKitScript.apply_button_accent(clr, UIStyleKitScript.COLOR_CORAL, 0.22, 6.0, 3.0, 13)
			clr.pressed.connect(func(): GameState.set_hub_automation_rules(_selected_bid, []))
			prow.add_child(clr)
		_inspector_vbox.add_child(prow)


# ── 交互回调 ────────────────────────────────────────

func _toggle_drawer() -> void:
	_drawer_open = not _drawer_open
	_refresh_alert_pill_and_drawer()


func _lock_region(p_rid: int) -> void:
	_globe.lock_region(p_rid, 22.0)
	GameState.set_locked_region(p_rid)


func _lock_region_at_tile(p_tid: int) -> void:
	_globe.lock_region_at_tile(p_tid, 16.0)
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
			_placement_lbl.text = "建造 %s (%dm×%dm) · 左键放置蓝图，右键/Esc 取消（需接触网络触手）" % [str(GameState.data.get_building(p_id).get("name", p_id)), p_size, p_size]
		"conduit":
			var dir_cn := "自动判向" if _conduit_dir_mode == "auto" else ("↑ 输入/上行" if _conduit_dir_mode == "input" else "↓ 输出/下行")
			_placement_lbl.text = "铺设 %s（%s）· 左键点击或拖拽连铺，同网反向严禁相接，右键/Esc 取消" % [str(GameState.data.get_conduit(p_id).get("name", p_id)), dir_cn]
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
			var r := GameState.place_single_conduit(_place_id, p_tid, _conduit_dir_mode)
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
			_clear_selection()
			_selected_tid = p_tid
			_globe.clear_entity_selection()
			_refresh_inspector()


func _clear_selection() -> void:
	_selected_bid = -1
	_selected_line_id = -1
	_selected_conduit_tid = -1
	_selected_unit_id = -1
	_selected_exp_id = -1
	_selected_tid = -1


func _on_building_clicked(p_bid: int) -> void:
	if _place_mode == "line" and _line_source_hub_id >= 0 and GameState.sim.buildings.has(p_bid):
		var r := GameState.lay_conduit_line(_place_id, _line_source_hub_id, int(GameState.sim.buildings[_line_source_hub_id]["center_tid"]), int(GameState.sim.buildings[p_bid]["center_tid"]))
		if not r["ok"]:
			GameState._post_message(str(r.get("reason", "")), "warn")
		else:
			_cancel_placement()
		return
	_clear_selection()
	_selected_bid = p_bid
	_globe.set_selected_building(p_bid)
	_refresh_inspector()


func _on_line_clicked(p_line_id: int) -> void:
	_clear_selection()
	_selected_line_id = p_line_id
	_globe.clear_entity_selection()
	_refresh_inspector()


func _on_conduit_tile_clicked(p_tid: int) -> void:
	_clear_selection()
	_selected_conduit_tid = p_tid
	_globe.set_selected_conduit_tile(p_tid)
	_refresh_inspector()


func _on_unit_clicked(p_uid: int) -> void:
	_clear_selection()
	_selected_unit_id = p_uid
	_globe.set_selected_unit(p_uid)
	_refresh_inspector()


func _on_expedition_clicked(p_eid: int) -> void:
	_clear_selection()
	_selected_exp_id = p_eid
	_globe.set_selected_expedition(p_eid)
	_refresh_inspector()


func _on_empty_clicked() -> void:
	_clear_selection()
	_globe.clear_entity_selection()
	if int(_globe.get_highlighted_hub()) >= 0:
		_globe.set_highlighted_hub(-1)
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


func _refresh_inventory_modal() -> void:
	HudPanelsScript.rebuild_inventory_overlay(_inventory_modal["body"])


func _refresh_chronicle_modal() -> void:
	HudPanelsScript.rebuild_chronicle_overlay(_chronicle_modal["body"])


func _refresh_dev_modal() -> void:
	var body: VBoxContainer = _dev_modal["body"]
	_clear(body)
	for entry in [
		["+200 全部 34 种资源", func(): GameState.dev_grant_resources()],
		["解锁全部 12 项实证科技", func(): GameState.dev_unlock_all_techs()],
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
	l.add_theme_font_size_override("font_size", 17); l.add_theme_color_override("font_color", UIStyleKitScript.COLOR_CYAN)
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	var x := Button.new(); x.text = "×"; UIStyleKitScript.apply_compact_button(x, 14, 7.0, 2.0)
	x.pressed.connect(_on_empty_clicked)
	hb.add_child(l); hb.add_child(x)
	_inspector_vbox.add_child(hb)


func _add_insp_text(p_text: String) -> void:
	var l := Label.new(); l.text = p_text
	l.add_theme_font_size_override("font_size", 14); l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_inspector_vbox.add_child(l)


static func _clear(p_node: Node) -> void:
	for c in p_node.get_children():
		p_node.remove_child(c)
		c.queue_free()
