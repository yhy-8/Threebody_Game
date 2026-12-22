extends Control
## Core Design v3 主游玩界面（严格 3 层零重叠 HUD · 双分辨率 1920×1080 & 1280×720 适配）：
## - 顶部栏：5 关键资源 + 仓储(I) · 天象/可点击集合预报条(P) · 30h 时钟与 1×/3×/10×/长眠快进 · 区域/星球切换(R) · 望远镜星图(M) · 菜单；
## - 中央工作区：左可折叠五要素告警/遥测抽屉(N) · 中区域快切条 + ONI F1–F7 图层条 + 建造虚影预检横幅 · 右上下文检视器（5 标签区域面板 / 建筑详情与模块 / 道路管线）；
## - 底部坞：人口守恒卡 · 6 分类建造与星球干线坞（支持 L 形拖拽铺路与沿路吸附铺管） · 快捷入口（P/T/I/L/F）；
## - 第三层弹窗：15 节点实证科技树(T)、33 物品仓储(I)、区域温度扇形图与危险日历(P)、编年史(L)、乱纪元周期复盘、文明长河墓志铭、双结局与开发者工具。

const UIStyleKitScript = preload("res://scripts/ui/ui_style_kit.gd")
const HudPanelsScript = preload("res://scenes/game/hud/hud_panels.gd")
const ForecastBarScript = preload("res://scenes/game/hud/forecast_bar.gd")

const OVERLAY_ITEMS := [
	["normal", "标准", "Esc"],
	["logistics", "F1 物流", "F1"],
	["power", "F2 电网", "F2"],
	["water", "F3 水网", "F3"],
	["thermal", "F4 温热", "F4"],
	["radiation", "F5 辐射", "F5"],
	["comm", "F6 信息", "F6"],
	["margin", "F7 余量", "F7"],
]

@onready var _globe: Control = %GlobeView
@onready var _hud: Control = %HUDRoot

# Layer 1 Widgets
var _top_bar: PanelContainer
var _bottom_dock: PanelContainer
var _res_pills: Dictionary = {}
var _sky_lbl: Label
var _forecast_bar: Control
var _clock_lbl: Label
var _pause_btn: Button
var _speed_btns: Dictionary = {}
var _warp_btn: Button
var _view_toggle_btn: Button
var _starmap_btn: Button
var _dev_btn: Button
var _fps_lbl: Label
var _pop_lbl: Label
var _build_cat_tabs: HBoxContainer
var _build_items_row: HFlowContainer

# Layer 2 Widgets
var _left_drawer: PanelContainer
var _drawer_toggle_btn: Button
var _drawer_vbox: VBoxContainer
var _review_badge_btn: Button
var _region_strip: HBoxContainer
var _overlay_bar: PanelContainer
var _overlay_btns: Dictionary = {}
var _grid_btn: Button
var _placement_banner: PanelContainer
var _placement_lbl: Label
var _snap_road_chk: CheckBox
var _founding_panel: PanelContainer
var _right_panel: PanelContainer
var _right_scroll: ScrollContainer
var _right_vbox: VBoxContainer
var _toast_lbl: Label
var _toast_timer: float = 0.0

# Layer 3 Overlays
var _tech_modal: Dictionary
var _inv_modal: Dictionary
var _forecast_modal: Dictionary
var _chronicle_modal: Dictionary
var _review_modal: Dictionary
var _long_river_modal: Dictionary
var _victory_modal: Dictionary
var _gameover_modal: Dictionary
var _dev_modal: Dictionary

# Runtime UI State
var _active_region_id: int = -1
var _region_tab: int = 0          # 0概览 / 1优先级 / 2模式预案 / 3脱水人口 / 4通信干线
var _active_build_cat: String = "roads"
var _selected_bid: int = -1
var _selected_infra_tid: int = -1
var _place_mode: String = ""      # "" | "building" | "infra" | "expedition_target" | "new_region_target"
var _place_id: String = ""
var _expedition_hub_bid: int = -1
var _new_region_trunk_type: String = "trunk_trail"
var _snap_pipes_to_roads: bool = false
var _last_dry_run_result: Dictionary = {}
var _housing_demolish_bid: int = -1
var _forecast_modal_rid: int = -1
var _inspector_sig: String = ""
var _pending_found_candidates: Array[int] = []


func _ready() -> void:
	EventBus.screen_changed.emit("main_screen")
	_build_hud()
	_connect_signals()
	if not GameState.game_started:
		GameState.new_game("快速预览", 20261222, "standard", true)
	_globe.setup(GameState.planet)
	if GameState.is_founded():
		_active_region_id = GameState.reg_mgr.capital_region_id
		var cap := GameState.reg_mgr.get_capital()
		if not cap.is_empty():
			_globe.lock_region_at_tile(int(cap["center_tid"]), 20.0)
	else:
		_pending_found_candidates = GameState.get_start_candidates(3)
		_globe.set_highlight_tiles(_pending_found_candidates)
		if not _pending_found_candidates.is_empty():
			_globe.focus_tile(_pending_found_candidates[0], true, 6400.0)
	_refresh_build_dock()
	_refresh_all()


func _process(delta: float) -> void:
	if _fps_lbl != null and _fps_lbl.visible:
		_fps_lbl.text = "%d FPS" % Engine.get_frames_per_second()
	if _toast_timer > 0.0:
		_toast_timer -= delta
		if _toast_timer <= 0.0 and _toast_lbl != null:
			_toast_lbl.visible = false
	if GameState.sky != null:
		var sv := GameState.get_sky_view()
		_globe.set_sky(GameState.get_true_bodies_snapshot(), SkyModel.PLANET_INDEX, GameState.sky.get_rotation_deg())
		_globe.set_climate_and_shield(sv, 0.0)


func _connect_signals() -> void:
	GameState.state_updated.connect(_refresh_all)
	GameState.cycle_review_ready.connect(func(_rev: Dictionary): _refresh_all())
	GameState.long_river_epitaph_ready.connect(_on_long_river_epitaph)
	EventBus.victory_achieved.connect(func(_vt: String): _open_ending_modal(true))
	EventBus.game_over.connect(func(_rs: String): _open_ending_modal(false))

	_globe.tile_clicked.connect(_on_globe_tile_clicked)
	_globe.infra_drag_completed.connect(_on_infra_drag_completed)
	_globe.building_clicked.connect(_on_building_clicked)
	_globe.infra_tile_clicked.connect(_on_infra_tile_clicked)
	_globe.region_beacon_clicked.connect(_on_region_beacon_clicked)
	_globe.region_double_clicked.connect(_on_region_double_clicked)
	_globe.empty_clicked.connect(_clear_selection)
	_globe.hover_precheck_changed.connect(_on_hover_precheck)


# ── 构建严格三层零重叠 HUD ────────────────────────────────────

func _build_hud() -> void:
	var root_vb := VBoxContainer.new()
	root_vb.name = "RootLayout"
	root_vb.set_anchors_preset(Control.PRESET_FULL_RECT)
	root_vb.add_theme_constant_override("separation", 4)
	root_vb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hud.add_child(root_vb)

	# 1. TopBar（单行零裁切）
	_top_bar = PanelContainer.new()
	_top_bar.name = "TopBar"
	_top_bar.add_theme_stylebox_override("panel", UIStyleKitScript.make_card_style(Color(0.24, 0.44, 0.68, 0.85), Color(0.035, 0.058, 0.105, 0.94), 0))
	var top_hb := HBoxContainer.new()
	top_hb.add_theme_constant_override("separation", 6)
	_top_bar.add_child(top_hb)

	for item in [["food", "粮", "#5ce09e"], ["water", "水", "#4dc4ff"], ["fuel", "燃", "#ffb347"], ["steel", "钢", "#7f9ec2"], ["dry_body", "干体", "#e8d5a8"]]:
		var lbl := Label.new()
		lbl.text = "%s 0" % str(item[1])
		lbl.add_theme_font_size_override("font_size", 13)
		lbl.add_theme_color_override("font_color", Color.html(str(item[2])))
		_res_pills[str(item[0])] = lbl
		top_hb.add_child(lbl)

	var inv_btn := Button.new()
	inv_btn.text = "仓储(I)"
	UIStyleKitScript.apply_compact_button(inv_btn, 12, 8.0, 3.0)
	inv_btn.pressed.connect(func(): _toggle_modal(_inv_modal))
	top_hb.add_child(inv_btn)

	var sp1 := Control.new()
	sp1.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	top_hb.add_child(sp1)

	_sky_lbl = Label.new()
	_sky_lbl.text = "天象平稳"
	_sky_lbl.add_theme_font_size_override("font_size", 12)
	_sky_lbl.add_theme_color_override("font_color", UIStyleKitScript.COLOR_CYAN)
	top_hb.add_child(_sky_lbl)

	_forecast_bar = ForecastBarScript.new()
	_forecast_bar.clicked.connect(func(): _open_forecast_modal())
	top_hb.add_child(_forecast_bar)

	var sp2 := Control.new()
	sp2.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	top_hb.add_child(sp2)

	_clock_lbl = Label.new()
	_clock_lbl.text = "Y1 · D001 · 00:00"
	_clock_lbl.add_theme_font_size_override("font_size", 13)
	_clock_lbl.add_theme_color_override("font_color", UIStyleKitScript.COLOR_TEXT)
	top_hb.add_child(_clock_lbl)

	_pause_btn = Button.new()
	_pause_btn.text = "⏸"
	UIStyleKitScript.apply_compact_button(_pause_btn, 12, 7.0, 3.0)
	_pause_btn.pressed.connect(func(): GameState.toggle_pause())
	top_hb.add_child(_pause_btn)

	for sp_val in [1.0, 3.0, 10.0]:
		var sb := Button.new()
		sb.text = "%d×" % int(sp_val)
		UIStyleKitScript.apply_compact_button(sb, 12, 6.0, 3.0)
		var v_cap: float = sp_val
		sb.pressed.connect(func(): GameState.set_time_scale(v_cap))
		_speed_btns[sp_val] = sb
		top_hb.add_child(sb)

	_warp_btn = Button.new()
	_warp_btn.text = "⏩长眠"
	UIStyleKitScript.apply_compact_button(_warp_btn, 12, 7.0, 3.0)
	_warp_btn.pressed.connect(func(): GameState.set_sleep_warp(not GameState.sleep_warp_active))
	top_hb.add_child(_warp_btn)

	_view_toggle_btn = Button.new()
	_view_toggle_btn.text = "🌍星球(R)"
	UIStyleKitScript.apply_compact_button(_view_toggle_btn, 12, 8.0, 3.0)
	_view_toggle_btn.pressed.connect(_toggle_planet_region_view)
	top_hb.add_child(_view_toggle_btn)

	_starmap_btn = Button.new()
	_starmap_btn.text = "🔒星空(M)"
	UIStyleKitScript.apply_compact_button(_starmap_btn, 12, 8.0, 3.0)
	_starmap_btn.pressed.connect(_on_open_starmap)
	top_hb.add_child(_starmap_btn)

	_dev_btn = Button.new()
	_dev_btn.text = "DEV"
	_dev_btn.visible = GameState.developer_mode
	UIStyleKitScript.apply_compact_button(_dev_btn, 12, 6.0, 3.0)
	_dev_btn.pressed.connect(func(): _toggle_modal(_dev_modal))
	top_hb.add_child(_dev_btn)

	_fps_lbl = Label.new()
	_fps_lbl.visible = GameState.show_fps
	_fps_lbl.add_theme_font_size_override("font_size", 11)
	top_hb.add_child(_fps_lbl)

	var menu_btn := Button.new()
	menu_btn.text = "☰"
	UIStyleKitScript.apply_compact_button(menu_btn, 13, 8.0, 3.0)
	menu_btn.pressed.connect(func():
		if not GameState.paused:
			GameState.toggle_pause()
		get_tree().change_scene_to_file("res://scenes/game/game_menu.tscn")
	)
	top_hb.add_child(menu_btn)
	root_vb.add_child(_top_bar)

	# 2. MiddleWorkspace（左抽屉 · 中视图控制 · 右上下文检视器）
	var mid_hb := HBoxContainer.new()
	mid_hb.name = "MiddleWorkspace"
	mid_hb.size_flags_vertical = Control.SIZE_EXPAND_FILL
	mid_hb.add_theme_constant_override("separation", 6)
	mid_hb.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root_vb.add_child(mid_hb)

	# 2a. Left Alert & Telemetry Drawer
	var left_col := VBoxContainer.new()
	left_col.name = "LeftCol"
	left_col.mouse_filter = Control.MOUSE_FILTER_IGNORE
	left_col.add_theme_constant_override("separation", 4)
	mid_hb.add_child(left_col)

	var left_btns := HBoxContainer.new()
	left_btns.add_theme_constant_override("separation", 4)
	_drawer_toggle_btn = Button.new()
	_drawer_toggle_btn.name = "AlertDrawerToggle"
	_drawer_toggle_btn.text = "告警与态势(N) [0]"
	UIStyleKitScript.apply_compact_button(_drawer_toggle_btn, 12, 8.0, 4.0)
	_drawer_toggle_btn.pressed.connect(func(): _left_drawer.visible = not _left_drawer.visible)
	left_btns.add_child(_drawer_toggle_btn)

	_review_badge_btn = Button.new()
	_review_badge_btn.text = "★周期复盘"
	_review_badge_btn.visible = false
	UIStyleKitScript.apply_button_accent(_review_badge_btn, UIStyleKitScript.COLOR_AMBER, 0.34, 8.0, 4.0, 12)
	_review_badge_btn.pressed.connect(_open_latest_cycle_review)
	left_btns.add_child(_review_badge_btn)
	left_col.add_child(left_btns)

	_left_drawer = PanelContainer.new()
	_left_drawer.name = "TelemetryDrawer"
	_left_drawer.custom_minimum_size = Vector2(276, 0)
	_left_drawer.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_left_drawer.visible = false
	_left_drawer.add_theme_stylebox_override("panel", UIStyleKitScript.make_card_style(Color(0.28, 0.50, 0.76, 0.85), Color(0.04, 0.065, 0.115, 0.92), 2))
	var d_scroll := ScrollContainer.new()
	d_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	d_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_drawer_vbox = VBoxContainer.new()
	_drawer_vbox.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_drawer_vbox.add_theme_constant_override("separation", 6)
	d_scroll.add_child(_drawer_vbox)
	_left_drawer.add_child(d_scroll)
	left_col.add_child(_left_drawer)

	# 2b. Center Column (Region Strip + Overlay Bar + Placement Precheck + Founding Panel)
	var center_col := VBoxContainer.new()
	center_col.name = "CenterCol"
	center_col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	center_col.mouse_filter = Control.MOUSE_FILTER_IGNORE
	center_col.add_theme_constant_override("separation", 6)
	mid_hb.add_child(center_col)

	_region_strip = HBoxContainer.new()
	_region_strip.name = "RegionStrip"
	_region_strip.add_theme_constant_override("separation", 5)
	_region_strip.mouse_filter = Control.MOUSE_FILTER_IGNORE
	center_col.add_child(_region_strip)

	# Overlay Bar
	_overlay_bar = PanelContainer.new()
	_overlay_bar.name = "OverlayBar"
	_overlay_bar.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	_overlay_bar.add_theme_stylebox_override("panel", UIStyleKitScript.make_card_style(Color(0.24, 0.44, 0.68, 0.75), Color(0.035, 0.06, 0.11, 0.88), 0))
	var ov_hb := HBoxContainer.new()
	ov_hb.add_theme_constant_override("separation", 3)
	_overlay_bar.add_child(ov_hb)
	for ov in OVERLAY_ITEMS:
		var oid: String = ov[0]
		var ob := Button.new()
		ob.text = str(ov[1])
		UIStyleKitScript.apply_compact_button(ob, 11, 6.0, 3.0)
		ob.pressed.connect(func(): _set_overlay(oid))
		_overlay_btns[oid] = ob
		ov_hb.add_child(ob)
	_grid_btn = Button.new()
	_grid_btn.text = "⊞网格(G)"
	UIStyleKitScript.apply_compact_button(_grid_btn, 11, 6.0, 3.0)
	_grid_btn.pressed.connect(func():
		_globe.set_grid_enabled(not _globe.is_grid_enabled())
		_refresh_overlay_buttons()
	)
	ov_hb.add_child(_grid_btn)
	center_col.add_child(_overlay_bar)

	# Placement Banner with Ghost Pre-check + Snap-to-road toggle
	_placement_banner = PanelContainer.new()
	_placement_banner.name = "PlacementBanner"
	_placement_banner.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	_placement_banner.visible = false
	_placement_banner.add_theme_stylebox_override("panel", UIStyleKitScript.make_card_style(UIStyleKitScript.COLOR_CYAN, Color(0.04, 0.08, 0.15, 0.94), 2))
	var pb_hb := HBoxContainer.new()
	pb_hb.add_theme_constant_override("separation", 8)
	_placement_lbl = Label.new()
	_placement_lbl.add_theme_font_size_override("font_size", 12)
	pb_hb.add_child(_placement_lbl)
	_snap_road_chk = CheckBox.new()
	_snap_road_chk.text = "沿道路吸附铺管"
	_snap_road_chk.visible = false
	_snap_road_chk.toggled.connect(func(v: bool): _snap_pipes_to_roads = v)
	pb_hb.add_child(_snap_road_chk)
	var cancel_pl := Button.new()
	cancel_pl.text = "取消 (Esc)"
	UIStyleKitScript.apply_compact_button(cancel_pl, 11, 6.0, 2.0)
	cancel_pl.pressed.connect(_clear_placement)
	pb_hb.add_child(cancel_pl)
	_placement_banner.add_child(pb_hb)
	center_col.add_child(_placement_banner)

	# Toast Notification
	_toast_lbl = Label.new()
	_toast_lbl.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	_toast_lbl.visible = false
	_toast_lbl.add_theme_font_size_override("font_size", 13)
	_toast_lbl.add_theme_color_override("font_color", UIStyleKitScript.COLOR_AMBER)
	center_col.add_child(_toast_lbl)

	# Founding Panel（开局选择建都点）
	_founding_panel = PanelContainer.new()
	_founding_panel.name = "FoundingPanel"
	_founding_panel.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	_founding_panel.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_founding_panel.add_theme_stylebox_override("panel", UIStyleKitScript.make_card_style(UIStyleKitScript.COLOR_CYAN, Color(0.045, 0.075, 0.14, 0.95), 3))
	var f_vb := VBoxContainer.new()
	f_vb.add_theme_constant_override("separation", 8)
	var f_title := Label.new()
	f_title.text = "选择首座文明火种建都地（已保证河道 + 铁/燃料/石材）"
	f_title.add_theme_font_size_override("font_size", 16)
	f_title.add_theme_color_override("font_color", UIStyleKitScript.COLOR_CYAN)
	f_vb.add_child(f_title)
	var f_sub := Label.new()
	f_sub.text = "点击下方推荐河畔点位，或直接在 3D 星球陆地上点击建都。"
	f_sub.add_theme_font_size_override("font_size", 13)
	f_vb.add_child(f_sub)
	var f_btn := Button.new()
	f_btn.name = "QuickFoundBtn"
	f_btn.text = "★ 在最佳温带河畔建都启程"
	f_btn.custom_minimum_size = Vector2(280, 40)
	UIStyleKitScript.apply_button_accent(f_btn, UIStyleKitScript.COLOR_EMERALD, 0.34, 10.0, 6.0, 14)
	f_btn.pressed.connect(func():
		var cands := _pending_found_candidates if not _pending_found_candidates.is_empty() else GameState.get_start_candidates(3)
		if not cands.is_empty():
			_do_found_at(cands[0])
	)
	f_vb.add_child(f_btn)
	_founding_panel.add_child(f_vb)
	center_col.add_child(_founding_panel)

	# 2c. Right Context Inspector（5 标签区域面板 / 建筑详情 / 道路管线）
	_right_panel = PanelContainer.new()
	_right_panel.name = "RightInspector"
	_right_panel.custom_minimum_size = Vector2(318, 0)
	_right_panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_right_panel.add_theme_stylebox_override("panel", UIStyleKitScript.make_card_style(Color(0.28, 0.50, 0.76, 0.85), Color(0.04, 0.065, 0.118, 0.94), 2))
	_right_scroll = ScrollContainer.new()
	_right_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_right_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_right_vbox = VBoxContainer.new()
	_right_vbox.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_right_vbox.add_theme_constant_override("separation", 6)
	_right_scroll.add_child(_right_vbox)
	_right_panel.add_child(_right_scroll)
	mid_hb.add_child(_right_panel)

	# 3. BottomDock（人口守恒卡 · 6 分类建造坞 · 快捷入口）
	_bottom_dock = PanelContainer.new()
	_bottom_dock.name = "BottomDock"
	_bottom_dock.add_theme_stylebox_override("panel", UIStyleKitScript.make_card_style(Color(0.24, 0.44, 0.68, 0.85), Color(0.035, 0.058, 0.105, 0.95), 0))
	var bot_hb := HBoxContainer.new()
	bot_hb.add_theme_constant_override("separation", 10)
	_bottom_dock.add_child(bot_hb)

	var pop_card := PanelContainer.new()
	pop_card.name = "PopulationCard"
	pop_card.custom_minimum_size = Vector2(198, 72)
	pop_card.add_theme_stylebox_override("panel", UIStyleKitScript.make_card_style(UIStyleKitScript.COLOR_EMERALD, Color(0.045, 0.08, 0.12, 0.90), 2))
	_pop_lbl = Label.new()
	_pop_lbl.text = "人口 0"
	_pop_lbl.add_theme_font_size_override("font_size", 12)
	_pop_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	pop_card.add_child(_pop_lbl)
	bot_hb.add_child(pop_card)

	var build_vb := VBoxContainer.new()
	build_vb.name = "BuildDock"
	build_vb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	build_vb.add_theme_constant_override("separation", 4)
	_build_cat_tabs = HBoxContainer.new()
	_build_cat_tabs.add_theme_constant_override("separation", 4)
	build_vb.add_child(_build_cat_tabs)
	var b_scroll := ScrollContainer.new()
	b_scroll.custom_minimum_size = Vector2(0, 44)
	b_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_build_items_row = HFlowContainer.new()
	_build_items_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_build_items_row.add_theme_constant_override("h_separation", 4)
	_build_items_row.add_theme_constant_override("v_separation", 3)
	b_scroll.add_child(_build_items_row)
	build_vb.add_child(b_scroll)
	bot_hb.add_child(build_vb)

	var quick_grid := GridContainer.new()
	quick_grid.name = "QuickDock"
	quick_grid.columns = 2
	quick_grid.add_theme_constant_override("h_separation", 4)
	quick_grid.add_theme_constant_override("v_separation", 4)
	for q in [["预报(P)", Callable(self, "_open_forecast_modal")], ["科技(T)", func(): _toggle_modal(_tech_modal)], ["编年史(L)", func(): _toggle_modal(_chronicle_modal)], ["首都(F)", Callable(self, "_focus_capital")]]:
		var qb := Button.new()
		qb.text = str(q[0])
		UIStyleKitScript.apply_compact_button(qb, 12, 8.0, 4.0)
		qb.pressed.connect(q[1])
		quick_grid.add_child(qb)
	bot_hb.add_child(quick_grid)
	root_vb.add_child(_bottom_dock)

	# 4. Layer 3 Modals
	_tech_modal = HudPanelsScript.make_overlay_shell("TechOverlay", "实证科研与 15 节点无环科技树（T）", Vector2(1140, 650), func(): _tech_modal["root"].visible = false)
	_inv_modal = HudPanelsScript.make_overlay_shell("InventoryOverlay", "全文明 33 物品仓储与损坏属性总览（I）", Vector2(960, 580), func(): _inv_modal["root"].visible = false)
	_forecast_modal = HudPanelsScript.make_overlay_shell("ForecastOverlay", "区域温度预报扇形图与 30 天危险日历（P）", Vector2(920, 540), func(): _forecast_modal["root"].visible = false)
	_chronicle_modal = HudPanelsScript.make_overlay_shell("ChronicleOverlay", "文明编年史（L）", Vector2(820, 540), func(): _chronicle_modal["root"].visible = false)
	_review_modal = HudPanelsScript.make_overlay_shell("CycleReviewOverlay", "乱纪元呼吸周期复盘", Vector2(680, 440), func(): _review_modal["root"].visible = false)
	_long_river_modal = HudPanelsScript.make_overlay_shell("RebirthOverlay", "文明长河 · 时代墓志铭", Vector2(680, 380), func(): pass)
	_long_river_modal["close"].visible = false
	_victory_modal = HudPanelsScript.make_overlay_shell("VictoryOverlay", "文明终局胜利", Vector2(640, 380), func(): _victory_modal["root"].visible = false)
	_gameover_modal = HudPanelsScript.make_overlay_shell("GameOverOverlay", "文明终结", Vector2(640, 380), func(): pass)
	_gameover_modal["close"].visible = false
	_dev_modal = HudPanelsScript.make_overlay_shell("DeveloperOverlay", "开发者工具箱", Vector2(520, 340), func(): _dev_modal["root"].visible = false)
	_build_dev_modal_body()

	for m in [_tech_modal, _inv_modal, _forecast_modal, _chronicle_modal, _review_modal, _long_river_modal, _victory_modal, _gameover_modal, _dev_modal]:
		_hud.add_child(m["root"])


func _build_dev_modal_body() -> void:
	var vb: VBoxContainer = _dev_modal["body"]
	var b1 := Button.new(); b1.text = "向当前区域补给全部物资 +500"
	b1.pressed.connect(func(): GameState.dev_grant_resources(_active_region_id, 500.0); _show_toast("已补给 +500"))
	var b2 := Button.new(); b2.text = "解锁全部 15 项实证科技"
	b2.pressed.connect(func(): GameState.dev_unlock_all_techs(); _refresh_build_dock(); _show_toast("已解锁全科技"))
	var b3 := Button.new(); b3.text = "快进 15 游戏天"
	b3.pressed.connect(func(): GameState.advance_days(15.0); _refresh_all())
	var b4 := CheckBox.new(); b4.text = "瞬间落成模式（跳过蓝图施工）"
	b4.toggled.connect(func(v: bool): GameState.sim.instant_build_mode = v)
	for c in [b1, b2, b3, b4]:
		vb.add_child(c)


# ── 键盘快捷键 ────────────────────────────────────────────

func _unhandled_key_input(event: InputEvent) -> void:
	if not event is InputEventKey:
		return
	var ke := event as InputEventKey
	if not ke.pressed or ke.echo:
		return
	match ke.keycode:
		KEY_F1: _set_overlay("logistics")
		KEY_F2: _set_overlay("power")
		KEY_F3: _set_overlay("water")
		KEY_F4: _set_overlay("thermal")
		KEY_F5: _set_overlay("radiation")
		KEY_F6: _set_overlay("comm")
		KEY_F7: _set_overlay("margin")
		KEY_G:
			_globe.set_grid_enabled(not _globe.is_grid_enabled())
			_refresh_overlay_buttons()
		KEY_N: _left_drawer.visible = not _left_drawer.visible
		KEY_T: _toggle_modal(_tech_modal)
		KEY_I: _toggle_modal(_inv_modal)
		KEY_P: _open_forecast_modal()
		KEY_L: _toggle_modal(_chronicle_modal)
		KEY_R: _toggle_planet_region_view()
		KEY_M: _on_open_starmap()
		KEY_F: _focus_capital()
		KEY_EQUAL, KEY_KP_ADD: GameState.step_speed(1)
		KEY_MINUS, KEY_KP_SUBTRACT: GameState.step_speed(-1)
		KEY_ESCAPE:
			if not _place_mode.is_empty():
				_clear_placement()
				get_viewport().set_input_as_handled()
			elif _close_any_open_modal():
				get_viewport().set_input_as_handled()
			elif _globe.get_overlay_mode() != "normal":
				_set_overlay("normal")
				get_viewport().set_input_as_handled()
			elif _selected_bid >= 0 or _selected_infra_tid >= 0:
				_clear_selection()
				get_viewport().set_input_as_handled()


# ── 主刷新循环 ────────────────────────────────────────────

func _refresh_all() -> void:
	if GameState.sim == null:
		return
	var founded := GameState.is_founded()
	_founding_panel.visible = not founded
	_right_panel.visible = founded
	_bottom_dock.visible = founded
	_overlay_bar.visible = founded
	_dev_btn.visible = GameState.developer_mode
	_fps_lbl.visible = GameState.show_fps

	_globe.sync_world(GameState.sim.buildings, GameState.infra)
	_clock_lbl.text = GameState.format_game_clock()
	_pause_btn.text = "▶" if GameState.paused else "⏸"
	for sp_v in _speed_btns:
		var sb: Button = _speed_btns[sp_v]
		if not GameState.paused and not GameState.sleep_warp_active and absf(GameState.time_scale - float(sp_v)) < 0.1:
			UIStyleKitScript.apply_button_accent(sb, UIStyleKitScript.COLOR_CYAN, 0.30, 6.0, 3.0, 12)
		else:
			UIStyleKitScript.apply_compact_button(sb, 12, 6.0, 3.0)
	if GameState.sleep_warp_active:
		UIStyleKitScript.apply_button_accent(_warp_btn, UIStyleKitScript.COLOR_AMBER, 0.36, 7.0, 3.0, 12)
	else:
		UIStyleKitScript.apply_compact_button(_warp_btn, 12, 7.0, 3.0)

	_view_toggle_btn.text = "🌍星球(R)" if _globe.is_region_locked() else "◎进区(R)"
	var can_star := GameState.can_open_starmap()
	_starmap_btn.text = "✦星空(M)" if can_star else "🔒星空(M)"
	_forecast_bar.set_forecast(GameState.get_forecast_view())

	var sv := GameState.get_sky_view()
	if not can_star:
		_sky_lbl.text = str(sv.get("naked_eye_report", "肉眼天象")).substr(0, 26)
	else:
		var cap := GameState.reg_mgr.get_capital()
		var t_txt := ""
		if not cap.is_empty():
			var cblk := int(cap["center_block_id"])
			t_txt = "首都 %.1f°C" % GameState.planet.blk_temp_c[cblk] if GameState.planet.has_quantitative_temp(cblk) else CubeSphereMap.qualitative_temp_label(GameState.planet.blk_temp_c[cblk])
		_sky_lbl.text = "%s · %s" % ["乱纪元" if str(sv["phase"]) == "CHAOTIC" else "恒纪元", t_txt]

	if not founded:
		return

	if _active_region_id < 0 or not GameState.reg_mgr.regions.has(_active_region_id):
		_active_region_id = GameState.reg_mgr.capital_region_id

	# 顶部资源（显示全文明汇总，悬停或进区域面板看本区明细）
	var tot := GameState.sim.get_total_resources()
	_res_pills["food"].text = "粮 %.0f" % float(tot.get("food", 0.0))
	_res_pills["water"].text = "水 %.0f" % float(tot.get("water", 0.0))
	_res_pills["fuel"].text = "燃 %.0f" % float(tot.get("fuel", 0.0))
	_res_pills["steel"].text = "钢 %.0f" % float(tot.get("steel", 0.0))
	_res_pills["dry_body"].text = "干体 %d" % GameState.sim.get_total_dry_bodies()

	# 人口守恒卡
	_pop_lbl.text = "存活 %d · 历史 %d\n清醒 %d · 干体 %d · 亡 %d\n科技 %d/%d · 第%d纪" % [
		GameState.sim.get_total_alive_pop(), GameState.sim.historical_total_pop,
		GameState.sim.get_total_external_awake() + GameState.sim.cc_awake_commanders + GameState.sim.cc_suppliers_assigned,
		GameState.sim.get_total_dry_bodies(), GameState.sim.get_total_deaths(),
		GameState.sim.unlocked_techs.size(), GameState.data.tech_order.size(), GameState.sim.civ_number
	]

	# 告警计数与周期复盘徽章
	var al_cnt := GameState.alerts.active_alerts.size()
	_drawer_toggle_btn.text = "告警与态势(N) [%d]" % al_cnt
	_review_badge_btn.visible = not GameState.sim.latest_unseen_review.is_empty()

	_refresh_region_strip()
	_refresh_overlay_buttons()
	if _left_drawer.visible:
		_rebuild_alert_drawer()
	_rebuild_right_inspector(false)


func _refresh_region_strip() -> void:
	for c in _region_strip.get_children():
		_region_strip.remove_child(c)
		c.queue_free()
	for rid in GameState.reg_mgr.region_order:
		var reg: Dictionary = GameState.reg_mgr.regions[rid]
		if str(reg["status"]) == "abandoned":
			continue
		var fid := int(reg["link_fidelity"])
		var dot := "●"
		var col := UIStyleKitScript.COLOR_EMERALD if fid >= 3 else (UIStyleKitScript.COLOR_CYAN if fid == 2 else (UIStyleKitScript.COLOR_AMBER if fid == 1 else UIStyleKitScript.COLOR_CORAL))
		var mname := str((reg["modes"] as Dictionary).get(str(reg["active_mode_id"]), {}).get("name", "")).substr(0, 2)
		var btn := Button.new()
		btn.text = "%s %s [%s]" % [dot, str(reg["name"]), mname]
		if rid == _active_region_id:
			var sb := StyleBoxFlat.new()
			sb.bg_color = Color(0.04, 0.08, 0.13, 0.94).lerp(col, 0.18)
			sb.border_color = col
			sb.set_border_width_all(2)
			sb.set_corner_radius_all(5)
			sb.content_margin_left = 8.0; sb.content_margin_right = 8.0
			sb.content_margin_top = 3.0; sb.content_margin_bottom = 3.0
			btn.add_theme_stylebox_override("normal", sb)
			btn.add_theme_stylebox_override("hover", sb)
			btn.add_theme_stylebox_override("pressed", sb)
			btn.add_theme_font_size_override("font_size", 12)
			btn.add_theme_color_override("font_color", Color(0.95, 0.98, 1.0))
		else:
			UIStyleKitScript.apply_compact_button(btn, 12, 8.0, 3.0)
			btn.add_theme_color_override("font_color", col)
		var cap_rid: int = rid
		btn.pressed.connect(func():
			_active_region_id = cap_rid
			_selected_bid = -1
			_selected_infra_tid = -1
			_globe.clear_entity_selection()
			_globe.lock_region_at_tile(int(reg["center_tid"]), 20.0)
			_inspector_sig = ""
			_refresh_all()
		)
		_region_strip.add_child(btn)


func _refresh_overlay_buttons() -> void:
	var cur: String = str(_globe.get_overlay_mode())
	for oid in _overlay_btns:
		var b: Button = _overlay_btns[oid]
		if str(oid) == cur:
			UIStyleKitScript.apply_button_accent(b, UIStyleKitScript.COLOR_CYAN, 0.32, 6.0, 3.0, 11)
		else:
			UIStyleKitScript.apply_compact_button(b, 11, 6.0, 3.0)
	if _globe.is_grid_enabled():
		UIStyleKitScript.apply_button_accent(_grid_btn, UIStyleKitScript.COLOR_AMBER, 0.28, 6.0, 3.0, 11)
	else:
		UIStyleKitScript.apply_compact_button(_grid_btn, 11, 6.0, 3.0)


func _rebuild_alert_drawer() -> void:
	for c in _drawer_vbox.get_children():
		_drawer_vbox.remove_child(c)
		c.queue_free()
	_drawer_vbox.add_child(UIStyleKitScript.make_section_header("实时告警（五要素）", UIStyleKitScript.COLOR_AMBER))
	if GameState.alerts.active_alerts.is_empty():
		var ok_l := Label.new()
		ok_l.text = "当前无异常告警，各系统运转稳定。"
		ok_l.add_theme_font_size_override("font_size", 12)
		ok_l.add_theme_color_override("font_color", UIStyleKitScript.COLOR_EMERALD)
		_drawer_vbox.add_child(ok_l)
	else:
		for al in GameState.alerts.active_alerts:
			var lvl := str(al["level"])
			var col := UIStyleKitScript.COLOR_CORAL if lvl == "critical" else (UIStyleKitScript.COLOR_AMBER if lvl == "warning" else UIStyleKitScript.COLOR_CYAN)
			var card := PanelContainer.new()
			card.add_theme_stylebox_override("panel", UIStyleKitScript.make_card_style(col, Color(0.06, 0.08, 0.14, 0.92), 3))
			var cv := VBoxContainer.new()
			cv.add_theme_constant_override("separation", 2)
			card.add_child(cv)
			var t := Label.new()
			t.text = "[%s] %s" % [str(al["location"]), str(al["what"])]
			t.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			t.add_theme_font_size_override("font_size", 12)
			t.add_theme_color_override("font_color", col)
			cv.add_child(t)
			var body := Label.new()
			body.text = "%s\n%s · 建议：%s" % [str(al["impact"]), str(al["eta_text"]), str(al["action_hint"])]
			body.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			body.add_theme_font_size_override("font_size", 11)
			cv.add_child(body)
			var jtid := int(al.get("jump_tid", -1))
			if jtid >= 0:
				var jb := Button.new()
				jb.text = "定位处理 →"
				UIStyleKitScript.apply_compact_button(jb, 11, 6.0, 2.0)
				jb.pressed.connect(func(): _globe.lock_region_at_tile(jtid, 18.0))
				cv.add_child(jb)
			_drawer_vbox.add_child(card)


# ── 右侧上下文检视器（建筑 / 道路管线 / 5 标签区域面板 · 智能签名防重绘闪烁） ──

func _has_text_focus_in_right_panel() -> bool:
	var fo := get_viewport().gui_get_focus_owner()
	if fo == null or _right_panel == null:
		return false
	if not (fo is LineEdit or fo is SpinBox):
		return false
	return _right_panel.is_ancestor_of(fo)


func _compute_inspector_sig() -> String:
	if _selected_bid >= 0 and GameState.sim.buildings.has(_selected_bid):
		var b: Dictionary = GameState.sim.buildings[_selected_bid]
		return "B|%d|%.0f|%.1f|%.2f|%s|%s|%d|%s|%d|%d" % [
			_selected_bid, float(b["build_progress"]) * 100.0, float(b["internal_temp_c"]),
			float(b["efficiency"]), str(b["damaged"]), str(b.get("force_lock", "")),
			(b["modules"] as Array).size(), str(b.get("selected_recipe", "")),
			int(b["assigned_workers"]), _housing_demolish_bid
		]
	if _selected_infra_tid >= 0 and GameState.infra.has_any_infra_at_tile(_selected_infra_tid):
		var c := GameState.infra.get_cell(_selected_infra_tid)
		return "I|%d|%s|%s|%s|%s|%.1f|%s" % [
			_selected_infra_tid, str(c["road_id"]), str(c["water_id"]), str(c["power_id"]),
			str(c["thermal_id"]), float(c["load_road"]), str(c["road_disabled"])
		]
	var reg := GameState.reg_mgr.get_region(_active_region_id)
	if reg.is_empty():
		return "EMPTY"
	var p: Dictionary = reg["pop"]
	var st: Dictionary = reg["stats"]
	return "R|%d|%d|%d|%s|%s|%d|%d|%d|%d|%.0f|%.0f|%d|%d|%d|%d|%d" % [
		_active_region_id, _region_tab, int(reg["hub_level"]), str(reg["active_mode_id"]),
		str(reg.get("manual_override_kind", "")), int(reg["link_fidelity"]),
		int(p["awake_housed"]), int(p["dry_bodies"]), int(p["housing_cap"]),
		float(st["power_gen_kw"]), float(st["power_req_kw"]),
		(reg["pending_commands"] as Array).size(), (reg["automation_rules"] as Array).size(),
		GameState.infra.trunk_order.size(), GameState.reg_mgr.region_order.size(),
		int(bool(GameState.sim.relocate_convoy.get("active", false)))
	]


func _rebuild_right_inspector(p_force: bool = true) -> void:
	if not p_force and _has_text_focus_in_right_panel():
		return
	var sig := _compute_inspector_sig()
	if not p_force and sig == _inspector_sig:
		return
	_inspector_sig = sig
	var saved_scroll := _right_scroll.scroll_vertical if _right_scroll != null else 0
	for c in _right_vbox.get_children():
		_right_vbox.remove_child(c)
		c.queue_free()

	if _selected_bid >= 0 and GameState.sim.buildings.has(_selected_bid):
		_build_building_inspector(_selected_bid)
	elif _selected_infra_tid >= 0 and GameState.infra.has_any_infra_at_tile(_selected_infra_tid):
		_build_infra_tile_inspector(_selected_infra_tid)
	else:
		_build_region_5tab_panel(_active_region_id)
	if _right_scroll != null:
		_right_scroll.scroll_vertical = saved_scroll


func _build_region_5tab_panel(p_rid: int) -> void:
	var reg := GameState.reg_mgr.get_region(p_rid)
	if reg.is_empty():
		return
	var fid := int(reg["link_fidelity"])
	var is_lost := fid == RegionManager.LINK_LOST and p_rid != GameState.reg_mgr.capital_region_id

	# 顶部标题与链路状态横幅
	var title := Label.new()
	title.text = "%s（%d 级枢纽 · R=%.0fm）" % [str(reg["name"]), int(reg["hub_level"]), float(reg["radius_m"])]
	title.add_theme_font_size_override("font_size", 15)
	title.add_theme_color_override("font_color", UIStyleKitScript.COLOR_CYAN)
	_right_vbox.add_child(title)

	if is_lost:
		var lb := UIStyleKitScript.make_badge("失联快照冻结（已失联 %.1fh · 禁止操控）" % float(reg["disconnect_hours"]), UIStyleKitScript.COLOR_CORAL, 12)
		_right_vbox.add_child(lb)
	elif fid == RegionManager.LINK_F1_COURIER:
		var age_h := maxf(0.0, (GameState.sky.get_day() - float(reg["last_contact_day"])) * 30.0)
		var lb := UIStyleKitScript.make_badge("信使延迟 %.1fh（快照 %.1fh 前 · 指令入队）" % [float(reg["link_latency_hours"]), age_h], UIStyleKitScript.COLOR_AMBER, 12)
		_right_vbox.add_child(lb)

	# 5 标签切换栏
	var tab_hb := HBoxContainer.new()
	tab_hb.add_theme_constant_override("separation", 3)
	var tab_names := ["概览", "优先级", "模式预案", "脱水人口", "通信干线"]
	for i in tab_names.size():
		var tb := Button.new()
		tb.text = tab_names[i]
		tb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		if i == _region_tab:
			UIStyleKitScript.apply_button_accent(tb, UIStyleKitScript.COLOR_CYAN, 0.32, 4.0, 3.0, 11)
		else:
			UIStyleKitScript.apply_compact_button(tb, 11, 4.0, 3.0)
		var cap_i: int = i
		tb.pressed.connect(func():
			_region_tab = cap_i
			_rebuild_right_inspector()
		)
		tab_hb.add_child(tb)
	_right_vbox.add_child(tab_hb)

	# 若失联则使用冻结的最后快照展示概览数据
	var display_pop: Dictionary = reg["last_snapshot"].get("pop", reg["pop"]) if (is_lost and not reg["last_snapshot"].is_empty()) else reg["pop"]
	var display_st: Dictionary = reg["last_snapshot"].get("stats", reg["stats"]) if (is_lost and not reg["last_snapshot"].is_empty()) else reg["stats"]

	match _region_tab:
		0: # 概览
			var blk_id := int(reg["center_block_id"])
			var temp_str := "%.1f°C" % GameState.planet.blk_temp_c[blk_id] if GameState.planet.has_quantitative_temp(blk_id) else CubeSphereMap.qualitative_temp_label(GameState.planet.blk_temp_c[blk_id])
			var rad_str := "%.2f mSv/h" % GameState.planet.blk_rad_msv[blk_id] if GameState.planet.has_quantitative_rad(blk_id) else "无辐射仪"
			var info := Label.new()
			info.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			info.add_theme_font_size_override("font_size", 12)
			info.text = "室外：%s · 辐射：%s · 模式：%s\n居民：在床 %d / 床位 %d · 无家 %d · 成长 %d · 干体 %d/%d\n电力：%.0f/%.0f kW（蓄电 %.0f/%.0f kWh）\n水网：%.1f/%.1f m³/天 · 热网：%.0f/%.0f kW_th\n物流：%.0f/%.0f · 平均通勤：%.1f 分钟%s" % [
				temp_str, rad_str, str(reg["modes"].get(str(reg["active_mode_id"]), {}).get("name", "")),
				int(display_pop["awake_housed"]), int(display_pop["housing_cap"]),
				int(display_pop["awake_homeless"]), int(display_pop["growing"]),
				int(display_pop["dry_bodies"]), int(display_pop["vault_cap"]),
				float(display_st["power_gen_kw"]), float(display_st["power_req_kw"]),
				float(display_st["battery_kwh"]), float(display_st["battery_cap_kwh"]),
				float(display_st["water_gen_m3"]), float(display_st["water_req_m3"]),
				float(display_st["heat_gen_kw"]), float(display_st["heat_req_kw"]),
				float(display_st["logistics_used"]), float(display_st["logistics_cap"]),
				float(display_pop["avg_commute_min"]),
				" [极候留守]" if bool(display_pop.get("shelter_in_place_active", false)) else ""
			]
			_right_vbox.add_child(info)

			var up_btn := Button.new()
			up_btn.text = "升级区域枢纽至 %d 级（扩大半径）" % (int(reg["hub_level"]) + 1)
			up_btn.disabled = is_lost or int(reg["hub_level"]) >= 3
			UIStyleKitScript.apply_compact_button(up_btn, 12, 8.0, 4.0)
			up_btn.pressed.connect(func():
				var r := GameState.upgrade_region_hub(p_rid)
				_show_toast("枢纽已升级！" if bool(r["ok"]) else str(r["reason"]))
				_rebuild_right_inspector(true)
			)
			_right_vbox.add_child(up_btn)

			# 非首都活跃区支持一键迁都（v3 §9.4）
			if p_rid != GameState.reg_mgr.capital_region_id:
				var rc_active := bool(GameState.sim.relocate_convoy.get("active", false))
				var rel_btn := Button.new()
				rel_btn.text = ("迁都车队行进中（%.0f%%）" % (float(GameState.sim.relocate_convoy.get("progress", 0.0)) * 100.0)) if rc_active else "★ 迁都至此区域（指挥中心搬迁）"
				rel_btn.disabled = is_lost or rc_active
				UIStyleKitScript.apply_button_accent(rel_btn, UIStyleKitScript.COLOR_AMBER, 0.26, 8.0, 4.0, 12)
				rel_btn.pressed.connect(func():
					var r := GameState.start_relocate_capital(p_rid)
					_show_toast("迁都指挥车队已启程（预计 %.1fh 抵达）！" % float(r.get("eta_hours", 6.0)) if bool(r["ok"]) else str(r["reason"]))
					_rebuild_right_inspector(true)
				)
				_right_vbox.add_child(rel_btn)

			var worst: Array = display_st.get("worst_buildings", [])
			if not worst.is_empty():
				_right_vbox.add_child(UIStyleKitScript.make_section_header("本区最低效率瓶颈 Top3", UIStyleKitScript.COLOR_AMBER))
				for w in worst:
					var wb := Button.new()
					wb.text = "%s (%.0f%%) · %s" % [str(w["name"]), float(w["eff"]) * 100.0, str(w["reason"])]
					UIStyleKitScript.apply_compact_button(wb, 11, 6.0, 3.0)
					var wbid := int(w["bid"])
					wb.pressed.connect(func(): _on_building_clicked(wbid))
					_right_vbox.add_child(wb)

		1: # 统一类别优先级（§22）
			var tip := Label.new()
			tip.text = "本表统一控制电、水、热、物流派单与派工顺序（第 0 类指挥中心固定置顶）："
			tip.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			tip.add_theme_font_size_override("font_size", 12)
			_right_vbox.add_child(tip)
			var order: Array = reg["priority_order"]
			for idx in order.size():
				var cid := str(order[idx])
				var row := HBoxContainer.new()
				row.add_theme_constant_override("separation", 4)
				var nl := Label.new()
				nl.text = "%d. %s" % [idx, GameState.data.get_priority_class_name(cid)]
				nl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
				nl.add_theme_font_size_override("font_size", 13)
				row.add_child(nl)
				if idx > 0:
					var upb := Button.new(); upb.text = "↑"; upb.disabled = is_lost or idx <= 1
					UIStyleKitScript.apply_compact_button(upb, 11, 6.0, 2.0)
					var cap_idx := idx
					upb.pressed.connect(func():
						var n_ord := order.duplicate()
						var tmp = n_ord[cap_idx - 1]; n_ord[cap_idx - 1] = n_ord[cap_idx]; n_ord[cap_idx] = tmp
						GameState.set_region_priority_order(p_rid, n_ord)
					)
					var dnb := Button.new(); dnb.text = "↓"; dnb.disabled = is_lost or idx >= order.size() - 1
					UIStyleKitScript.apply_compact_button(dnb, 11, 6.0, 2.0)
					dnb.pressed.connect(func():
						var n_ord := order.duplicate()
						var tmp = n_ord[cap_idx + 1]; n_ord[cap_idx + 1] = n_ord[cap_idx]; n_ord[cap_idx] = tmp
						GameState.set_region_priority_order(p_rid, n_ord)
					)
					row.add_child(upb); row.add_child(dnb)
				_right_vbox.add_child(row)

		2: # 模式与自动化预案 + 离线预报推演（§23）
			var ov := str(reg.get("manual_override_kind", ""))
			if not ov.is_empty():
				var ubtn := Button.new()
				ubtn.text = "[%s] 点击解除手动覆盖恢复自动预案" % ("手动锁定" if ov == "locked" else "临时覆盖中")
				UIStyleKitScript.apply_button_accent(ubtn, UIStyleKitScript.COLOR_AMBER, 0.30, 6.0, 3.0, 11)
				ubtn.pressed.connect(func(): GameState.unlock_region_manual_override(p_rid))
				_right_vbox.add_child(ubtn)
			_right_vbox.add_child(UIStyleKitScript.make_section_header("区域模式卡（临时切 / 锁定切）", UIStyleKitScript.COLOR_CYAN))
			for mid in ["normal", "cold_turtle", "heat_cool", "black_start"]:
				var md: Dictionary = reg["modes"][mid]
				var is_cur: bool = str(reg["active_mode_id"]) == str(mid)
				var mrow := HBoxContainer.new()
				mrow.add_theme_constant_override("separation", 4)
				var b_tmp := Button.new()
				b_tmp.text = ("✓ " if is_cur else "") + str(md["name"])
				b_tmp.size_flags_horizontal = Control.SIZE_EXPAND_FILL
				b_tmp.disabled = is_lost
				if is_cur:
					UIStyleKitScript.apply_button_accent(b_tmp, UIStyleKitScript.COLOR_EMERALD, 0.32, 6.0, 3.0, 12)
				else:
					UIStyleKitScript.apply_compact_button(b_tmp, 12, 6.0, 3.0)
				var cap_m: String = mid
				b_tmp.pressed.connect(func(): _show_toast(str(GameState.set_region_mode(p_rid, cap_m, "temp", 12.0).get("reason", "已临时切换模式"))))
				var b_lck := Button.new()
				b_lck.text = "锁"
				b_lck.tooltip_text = "手动锁定该模式（暂停自动预案直至解锁）"
				b_lck.disabled = is_lost
				UIStyleKitScript.apply_compact_button(b_lck, 11, 5.0, 3.0)
				b_lck.pressed.connect(func(): _show_toast(str(GameState.set_region_mode(p_rid, cap_m, "locked").get("reason", "已锁定模式"))))
				mrow.add_child(b_tmp); mrow.add_child(b_lck)
				_right_vbox.add_child(mrow)

			_right_vbox.add_child(UIStyleKitScript.make_section_header("自动预案（当前 %d 阶）" % GameState.sim.automation_stage, UIStyleKitScript.COLOR_AMBER))
			for r in reg["automation_rules"]:
				var rl := Label.new()
				rl.text = "• %s (阶%d) → %s" % [str(r.get("name", "规则")), int(r.get("stage_req", 0)), str(reg["modes"].get(str(r.get("target_mode", "")), {}).get("name", ""))]
				rl.add_theme_font_size_override("font_size", 11)
				_right_vbox.add_child(rl)

			var add_hb := HBoxContainer.new()
			add_hb.add_theme_constant_override("separation", 4)
			var add_hot := Button.new(); add_hot.text = "+极热散热预案"; add_hot.disabled = is_lost
			UIStyleKitScript.apply_compact_button(add_hot, 11, 5.0, 3.0)
			add_hot.pressed.connect(func():
				var rs: Array = (reg["automation_rules"] as Array).duplicate(true)
				rs.append({"name": "极热切散热", "stage_req": 0, "cond_type": "temp_band", "op": ">=", "value": 5.0, "target_mode": "heat_cool", "min_dwell_hours": 3.0})
				GameState.set_region_automation_rules(p_rid, rs)
			)
			var add_hb_rule := Button.new(); add_hb_rule.text = "+失联自保(2阶)"; add_hb_rule.disabled = is_lost or GameState.sim.automation_stage < 2
			UIStyleKitScript.apply_compact_button(add_hb_rule, 11, 5.0, 3.0)
			add_hb_rule.pressed.connect(func():
				var rs: Array = (reg["automation_rules"] as Array).duplicate(true)
				rs.append({"name": "失联>6h龟缩", "stage_req": 2, "cond_type": "disconnect_hours", "op": ">=", "value": 6.0, "target_mode": "cold_turtle", "min_dwell_hours": 4.0})
				GameState.set_region_automation_rules(p_rid, rs)
			)
			add_hb.add_child(add_hot); add_hb.add_child(add_hb_rule)
			_right_vbox.add_child(add_hb)

			# 离线预报推演按钮（§23.5）
			var dry_btn := Button.new()
			dry_btn.text = "▶ 用当前集合预报离线推演此预案"
			UIStyleKitScript.apply_button_accent(dry_btn, UIStyleKitScript.COLOR_CYAN, 0.28, 8.0, 4.0, 12)
			dry_btn.pressed.connect(func():
				_last_dry_run_result = GameState.run_offline_plan_simulation(p_rid)
				_rebuild_right_inspector()
			)
			_right_vbox.add_child(dry_btn)
			if not _last_dry_run_result.is_empty():
				var dr_lbl := Label.new()
				dr_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
				dr_lbl.add_theme_font_size_override("font_size", 11)
				if bool(_last_dry_run_result.get("ok", false)):
					var sc: Dictionary = _last_dry_run_result["scenarios"]
					var m_s: Dictionary = sc["median"]
					var c_s: Dictionary = sc["extreme_cold"]
					var h_s: Dictionary = sc["extreme_hot"]
					dr_lbl.text = "推演结论（未来 30 天）：\n• 中位情景：预计伤亡 %d · 内温 %.0f~%.0f°C · 停产 %d 天\n• 极端冷轨：预计伤亡 %d · 最低内温 %.0f°C\n• 极端热轨：预计伤亡 %d · 最高内温 %.0f°C" % [
						int(m_s["projected_casualties"]), float(m_s["min_t_in"]), float(m_s["max_t_in"]), int(m_s["downtime_days"]),
						int(c_s["projected_casualties"]), float(c_s["min_t_in"]),
						int(h_s["projected_casualties"]), float(h_s["max_t_in"])
					]
				else:
					dr_lbl.text = str(_last_dry_run_result.get("reason", ""))
				_right_vbox.add_child(dr_lbl)

		3: # 人口与脱水 + 指挥中心（§11 & §12）
			_right_vbox.add_child(UIStyleKitScript.make_section_header("一键龟缩令 / 唤醒令", UIStyleKitScript.COLOR_AMBER))
			var sp_hb := HBoxContainer.new()
			var sp_lbl := Label.new(); sp_lbl.text = "保留清醒人数："; sp_lbl.add_theme_font_size_override("font_size", 12)
			var spin := SpinBox.new(); spin.min_value = 0; spin.max_value = 500; spin.value = int(reg["turtle_order"].get("target_awake", 10))
			sp_hb.add_child(sp_lbl); sp_hb.add_child(spin)
			_right_vbox.add_child(sp_hb)
			var ord_hb := HBoxContainer.new()
			ord_hb.add_theme_constant_override("separation", 6)
			var b_tur := Button.new(); b_tur.text = "下达龟缩令"; b_tur.disabled = is_lost; b_tur.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			UIStyleKitScript.apply_button_accent(b_tur, UIStyleKitScript.COLOR_AMBER, 0.32, 6.0, 4.0, 12)
			b_tur.pressed.connect(func():
				var r := GameState.issue_turtle_order(p_rid, int(spin.value), ["command", "infra", "survival"])
				_show_toast(str(r.get("warning", "已下达龟缩令，预计 %.1fh 完成" % float(r.get("eta_hours", 0.0)))) if bool(r["ok"]) else str(r["reason"]))
			)
			var b_wak := Button.new(); b_wak.text = "唤醒全部干体"; b_wak.disabled = is_lost; b_wak.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			UIStyleKitScript.apply_button_accent(b_wak, UIStyleKitScript.COLOR_EMERALD, 0.32, 6.0, 4.0, 12)
			b_wak.pressed.connect(func():
				var r := GameState.issue_wake_order(p_rid, -1, false)
				_show_toast("已下达唤醒令！" if bool(r["ok"]) else str(r["reason"]))
			)
			ord_hb.add_child(b_tur); ord_hb.add_child(b_wak)
			_right_vbox.add_child(ord_hb)

			if p_rid == GameState.reg_mgr.capital_region_id:
				_add_command_center_controls()

		4: # 通信链路、在途指令与干线站供需（§8 & §19）
			var l_lbl := Label.new()
			l_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			l_lbl.add_theme_font_size_override("font_size", 12)
			l_lbl.text = "链路类型：%s · 保真度 F%d · 单程延迟 %.1f 小时\n在途指令：%d · 定时指令：%d · 待发队列：%d\n跨区高压受电：%.0f kW" % [
				str(reg["link_type"]), fid, float(reg["link_latency_hours"]),
				(reg["in_transit_commands"] as Array).size(), (reg["scheduled_commands"] as Array).size(),
				(reg["pending_commands"] as Array).size(),
				float(display_st.get("tie_power_in_kw", 0.0))
			]
			_right_vbox.add_child(l_lbl)
			for pc in reg["pending_commands"]:
				var pr := HBoxContainer.new()
				var pl := Label.new(); pl.text = "待发: %s" % str(pc["action"]); pl.size_flags_horizontal = Control.SIZE_EXPAND_FILL; pl.add_theme_font_size_override("font_size", 11)
				var cb := Button.new(); cb.text = "撤回"; UIStyleKitScript.apply_compact_button(cb, 11, 5.0, 2.0)
				var cid := int(pc["id"])
				cb.pressed.connect(func(): GameState.reg_mgr.cancel_pending_command(p_rid, cid); _rebuild_right_inspector(true))
				pr.add_child(pl); pr.add_child(cb)
				_right_vbox.add_child(pr)

			# 电/水跨区联络调剂策略
			var tie_hb := HBoxContainer.new()
			tie_hb.add_theme_constant_override("separation", 4)
			var tp_cur := str(reg.get("tie_power_policy", "surplus_share"))
			var tp_btn := Button.new()
			tp_btn.text = "高压联络: %s" % ("富余互通" if tp_cur != "local_only" else "仅自保")
			tp_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			tp_btn.disabled = is_lost
			UIStyleKitScript.apply_compact_button(tp_btn, 11, 5.0, 2.0)
			tp_btn.pressed.connect(func(): GameState.set_region_tie_policy(p_rid, "power", "local_only" if tp_cur != "local_only" else "surplus_share"); _rebuild_right_inspector(true))
			var tw_cur := str(reg.get("tie_water_policy", "surplus_share"))
			var tw_btn := Button.new()
			tw_btn.text = "输水联络: %s" % ("富余互通" if tw_cur != "local_only" else "仅自保")
			tw_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			tw_btn.disabled = is_lost
			UIStyleKitScript.apply_compact_button(tw_btn, 11, 5.0, 2.0)
			tw_btn.pressed.connect(func(): GameState.set_region_tie_policy(p_rid, "water", "local_only" if tw_cur != "local_only" else "surplus_share"); _rebuild_right_inspector(true))
			tie_hb.add_child(tp_btn); tie_hb.add_child(tw_btn)
			_right_vbox.add_child(tie_hb)

			# 1-click 向其他区域架设跨区干线（升级链路 F1→F2→F3 / 高压送电 / 跨区输水）
			var other_rids: Array[int] = []
			for orid in GameState.reg_mgr.region_order:
				if orid != p_rid and str(GameState.reg_mgr.regions[orid].get("status", "")) != "abandoned":
					other_rids.append(orid)
			if not other_rids.is_empty():
				_right_vbox.add_child(UIStyleKitScript.make_section_header("向其他区域架设星球干线", UIStyleKitScript.COLOR_EMERALD))
				for orid in other_rids:
					var oreg: Dictionary = GameState.reg_mgr.regions[orid]
					var o_lbl := Label.new()
					o_lbl.text = "→ %s（当前 F%d）" % [str(oreg["name"]), int(oreg["link_fidelity"])]
					o_lbl.add_theme_font_size_override("font_size", 11)
					_right_vbox.add_child(o_lbl)
					var tr_flow := HFlowContainer.new()
					tr_flow.add_theme_constant_override("h_separation", 3)
					tr_flow.add_theme_constant_override("v_separation", 3)
					for tr_pair in [["trunk_telegraph", "电报(F2)"], ["trunk_fiber", "光缆(F3)"], ["trunk_power_hv", "高压电"], ["trunk_water_pipe", "输水"], ["trunk_highway", "公路"], ["trunk_rail", "铁路"]]:
						var tr_id: String = tr_pair[0]
						var tdef := GameState.data.get_trunk(tr_id)
						var req_t := str(tdef.get("unlock_tech", ""))
						if not req_t.is_empty() and not GameState.sim.unlocked_techs.has(req_t):
							continue
						var tb := Button.new()
						tb.text = "+" + str(tr_pair[1])
						tb.disabled = is_lost
						tb.tooltip_text = "%s\n每气候块耗材：%s" % [str(tdef.get("description", "")), GameState.data.format_cost(tdef.get("cost_per_block", {}))]
						UIStyleKitScript.apply_compact_button(tb, 10, 5.0, 2.0)
						var cap_orid: int = orid
						var cap_trid: String = tr_id
						tb.pressed.connect(func():
							var r := GameState.connect_regions_with_trunk(p_rid, cap_orid, cap_trid)
							_show_toast("跨区干线已开始施工！" if bool(r["ok"]) else str(r["reason"]))
							_rebuild_right_inspector(true)
						)
						tr_flow.add_child(tb)
					_right_vbox.add_child(tr_flow)

			_right_vbox.add_child(UIStyleKitScript.make_section_header("干线站跨区自动供需（DSP 式）", UIStyleKitScript.COLOR_CYAN))
			for rk in ["food", "water", "fuel", "steel", "dry_body"]:
				var cur_r: Dictionary = reg["trunk_rules"].get(rk, {"mode": "none"})
				var cm := str(cur_r.get("mode", "none"))
				var rr := HBoxContainer.new()
				rr.add_theme_constant_override("separation", 3)
				var rl := Label.new()
				rl.text = str(GameState.data.get_resource(rk).get("name", rk)).substr(0, 4)
				rl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
				rl.add_theme_font_size_override("font_size", 12)
				rr.add_child(rl)
				for md_pair in [["none", "关"], ["supply", "供给"], ["demand", "需求"]]:
					var mb := Button.new()
					mb.text = str(md_pair[1])
					mb.disabled = is_lost
					if cm == str(md_pair[0]):
						UIStyleKitScript.apply_button_accent(mb, UIStyleKitScript.COLOR_CYAN, 0.30, 5.0, 2.0, 11)
					else:
						UIStyleKitScript.apply_compact_button(mb, 11, 5.0, 2.0)
					var cap_k: String = rk
					var cap_md: String = str(md_pair[0])
					mb.pressed.connect(func(): GameState.set_trunk_station_rule(p_rid, cap_k, cap_md, 30.0, 120.0))
					rr.add_child(mb)
				_right_vbox.add_child(rr)


func _add_command_center_controls() -> void:
	_right_vbox.add_child(UIStyleKitScript.make_section_header("指挥中心（5留1 · 10供应员 · 重启）", UIStyleKitScript.COLOR_CYAN))
	var cc_l := Label.new()
	cc_l.add_theme_font_size_override("font_size", 12)
	cc_l.text = "指挥员：清醒 %d / 内脱水 %d · 供应员：%d 人（%s）\n储备舱：粮 %.0f · 水 %.1f m³ · 燃 %.0f" % [
		GameState.sim.cc_awake_commanders, GameState.sim.cc_dehydrated_commanders,
		GameState.sim.cc_suppliers_assigned, GameState.sim.cc_supplier_mode,
		float(GameState.sim.cc_reserves["food"]), float(GameState.sim.cc_reserves["water"]), float(GameState.sim.cc_reserves["fuel"])
	]
	_right_vbox.add_child(cc_l)
	var cmd_hb := HBoxContainer.new()
	cmd_hb.add_theme_constant_override("separation", 4)
	var d_plus := Button.new(); d_plus.text = "指挥员脱水+1"
	UIStyleKitScript.apply_compact_button(d_plus, 11, 5.0, 3.0)
	d_plus.pressed.connect(func(): _show_toast(str(GameState.sim.set_commander_dehydrated_count(GameState.sim.cc_dehydrated_commanders + 1).get("reason", "已内脱水并产水入舱"))))
	var d_minus := Button.new(); d_minus.text = "唤醒指挥员"
	UIStyleKitScript.apply_compact_button(d_minus, 11, 5.0, 3.0)
	d_minus.pressed.connect(func(): _show_toast(str(GameState.sim.set_commander_dehydrated_count(GameState.sim.cc_dehydrated_commanders - 1).get("reason", "已唤醒指挥员"))))
	cmd_hb.add_child(d_plus); cmd_hb.add_child(d_minus)
	_right_vbox.add_child(cmd_hb)

	var sup_hb := HBoxContainer.new()
	sup_hb.add_theme_constant_override("separation", 3)
	for sm in [["cc_supply", "供中枢"], ["emergency_haul", "应急搬"], ["emergency_repair", "应急修"], ["standby", "待命"]]:
		var sb := Button.new(); sb.text = str(sm[1])
		if GameState.sim.cc_supplier_mode == str(sm[0]):
			UIStyleKitScript.apply_button_accent(sb, UIStyleKitScript.COLOR_CYAN, 0.30, 4.0, 2.0, 11)
		else:
			UIStyleKitScript.apply_compact_button(sb, 11, 4.0, 2.0)
		var m_cap: String = str(sm[0])
		sb.pressed.connect(func(): GameState.sim.set_cc_suppliers(GameState.sim.cc_suppliers_assigned, m_cap); _refresh_all())
		sup_hb.add_child(sb)
	_right_vbox.add_child(sup_hb)

	var rb_btn := Button.new()
	rb_btn.text = "★ 火种重启（外部清醒<5人时分半储备育5先驱）"
	UIStyleKitScript.apply_compact_button(rb_btn, 11, 6.0, 3.0)
	rb_btn.pressed.connect(func():
		var r := GameState.sim.trigger_cc_reboot(GameState.sky.get_day())
		_show_toast("已启动火种培育（3天后出舱）！" if bool(r["ok"]) else str(r["reason"]))
	)
	_right_vbox.add_child(rb_btn)


func _build_building_inspector(p_bid: int) -> void:
	var b: Dictionary = GameState.sim.buildings[p_bid]
	var def := GameState.data.get_building(str(b["type_id"]))
	var rid := int(b["region_id"])
	var reg := GameState.reg_mgr.get_region(rid)
	var is_lost := int(reg.get("link_fidelity", 3)) == RegionManager.LINK_LOST and rid != GameState.reg_mgr.capital_region_id

	var back := Button.new()
	back.text = "← 返回区域「%s」面板" % str(reg.get("name", ""))
	UIStyleKitScript.apply_compact_button(back, 11, 6.0, 3.0)
	back.pressed.connect(_clear_selection)
	_right_vbox.add_child(back)

	var head := Label.new()
	head.text = "%s（%s）" % [str(b["name"]), "施工中 %.0f%%" % (float(b["build_progress"]) * 100.0) if bool(b["under_construction"]) else ("已损坏" if bool(b["damaged"]) else "效率 %.0f%%" % (float(b["efficiency"]) * 100.0))]
	head.add_theme_font_size_override("font_size", 15)
	head.add_theme_color_override("font_color", UIStyleKitScript.COLOR_CORAL if bool(b["damaged"]) else UIStyleKitScript.COLOR_CYAN)
	_right_vbox.add_child(head)

	var eta_txt := "稳定" if float(b["hours_to_threshold"]) < 0.0 else ("预计 %.1fh 越线！" % float(b["hours_to_threshold"]))
	var stat := Label.new()
	stat.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	stat.add_theme_font_size_override("font_size", 12)
	stat.text = "内温：%.1f°C · 内辐：%.2f mSv/h · 耐受余量：%.1f°C（%s）\n瓶颈诊断：%s\n因子拆解：人 %.2f · 温 %.2f · 辐 %.2f · 电 %.2f · 水 %.2f · 料 %.2f · 环 %.2f\n岗位：%d/%d 人 · 通勤 %.1f 分钟 · 接入：[路%s 电%s 水%s 热%s]" % [
		float(b["internal_temp_c"]), float(b["internal_rad_msv"]), float(b["tolerance_margin_c"]), eta_txt,
		str(b["bottleneck_label"]),
		float(b["eff_workers"]), float(b["eff_temp"]), float(b["eff_rad"]),
		float(b["eff_power"]), float(b["eff_water"]), float(b["eff_input"]), float(b["eff_env"]),
		int(b["assigned_workers"]), int(def.get("workers", 0)), float(b["commute_min"]),
		"✓" if bool(b["has_road"]) else "×", "✓" if bool(b["has_power_net"]) else "×",
		"✓" if bool(b["has_water_net"]) else "×", "✓" if bool(b["has_thermal_net"]) else "×"
	]
	_right_vbox.add_child(stat)

	# 特殊建筑专属功能面板
	if str(b["type_id"]) == "command_center":
		_add_command_center_controls()
	elif bool(def.get("is_tech_pack_lab", false)):
		_right_vbox.add_child(UIStyleKitScript.make_section_header("实验装配配方（产出科技包）", UIStyleKitScript.COLOR_CYAN))
		for pid in GameState.data.tech_pack_order:
			var rec := GameState.data.get_tech_pack_recipe(pid)
			var rb := Button.new()
			rb.text = ("▶ " if str(b["selected_recipe"]) == pid else "") + str(rec["name"])
			rb.disabled = is_lost or (not str(rec["unlock_tech"]).is_empty() and not GameState.sim.unlocked_techs.has(str(rec["unlock_tech"])))
			UIStyleKitScript.apply_compact_button(rb, 11, 6.0, 2.0)
			var cap_p: String = pid
			rb.pressed.connect(func(): GameState.set_lab_recipe(p_bid, cap_p))
			_right_vbox.add_child(rb)
	elif bool(def.get("is_expedition_hub", false)):
		var ex_btn := Button.new()
		ex_btn.text = "派出探险队勘探星球区块 / 发掘遗迹"
		ex_btn.disabled = is_lost or bool(b["under_construction"])
		UIStyleKitScript.apply_button_accent(ex_btn, UIStyleKitScript.COLOR_AMBER, 0.32, 8.0, 4.0, 12)
		ex_btn.pressed.connect(func():
			_expedition_hub_bid = p_bid
			_set_placement("expedition_target", "expedition")
			if _globe.is_region_locked():
				_globe.unlock_region()
		)
		_right_vbox.add_child(ex_btn)
	elif bool(def.get("is_launch_pad", false)) and not bool(b["under_construction"]):
		_right_vbox.add_child(UIStyleKitScript.make_section_header("发射全球轨道卫星", UIStyleKitScript.COLOR_CYAN))
		for sat in [["weather", "气象遥感卫星 (%d/3)"], ["survey", "测绘卫星 (%d/2)"], ["comm", "通信卫星 (%d/4)"], ["telescope", "空间望远镜 (%d/1)"]]:
			var sk: String = sat[0]
			var sb := Button.new()
			sb.text = str(sat[1]) % int(GameState.sim.satellites[sk])
			sb.disabled = is_lost
			UIStyleKitScript.apply_compact_button(sb, 11, 6.0, 3.0)
			sb.pressed.connect(func():
				var r := GameState.launch_satellite(p_bid, sk)
				_show_toast("卫星发射入轨成功！" if bool(r["ok"]) else str(r["reason"]))
			)
			_right_vbox.add_child(sb)
	elif bool(def.get("ark_builder", false)) and not bool(b["under_construction"]):
		var ab := Button.new()
		ab.text = "★ 方舟总装进度 %.0f%%（阶段 %d/4）· 点火启航" % [GameState.sim.ark_progress, GameState.sim.ark_stage]
		ab.disabled = is_lost or GameState.sim.ark_progress < 99.9
		UIStyleKitScript.apply_button_accent(ab, UIStyleKitScript.COLOR_EMERALD, 0.36, 8.0, 5.0, 12)
		ab.pressed.connect(func(): _show_toast(str(GameState.launch_ark().get("reason", "星际方舟已启航！"))))
		_right_vbox.add_child(ab)

	# 建筑可选模块加装（§13.3）
	if not bool(b["under_construction"]) and not bool(b["damaged"]):
		_right_vbox.add_child(UIStyleKitScript.make_section_header("加装建筑模块（已装 %d）" % (b["modules"] as Array).size(), UIStyleKitScript.COLOR_EMERALD))
		var mflow := HFlowContainer.new()
		mflow.add_theme_constant_override("h_separation", 4)
		mflow.add_theme_constant_override("v_separation", 4)
		for mid in GameState.data.module_order:
			var md := GameState.data.get_module(mid)
			var req_t := str(md.get("unlock_tech", ""))
			if not req_t.is_empty() and not GameState.sim.unlocked_techs.has(req_t):
				continue
			if bool(md.get("hub_only", false)) and not bool(def.get("is_hub", false)):
				continue
			var has_m := (b["modules"] as Array).has(mid)
			var mb := Button.new()
			mb.text = ("✓" if has_m else "+") + str(md["name"]).replace("模块", "")
			mb.disabled = is_lost or has_m
			mb.tooltip_text = "%s\n耗材：%s" % [str(md["description"]), GameState.data.format_cost(md.get("cost", {}))]
			UIStyleKitScript.apply_compact_button(mb, 11, 5.0, 2.0)
			var cap_mid: String = mid
			mb.pressed.connect(func(): _show_toast(str(GameState.install_building_module(p_bid, cap_mid).get("reason", "模块已加装！"))))
			mflow.add_child(mb)
		_right_vbox.add_child(mflow)

		if float(def.get("electric_upgrade_kw", 0.0)) > 0.0 and not bool(b.get("electric_upgraded", false)) and GameState.sim.unlocked_techs.has("l2a_power_telegraph"):
			var eb := Button.new(); eb.text = "⚡ 电动提速升级（20→35 人/h）"; eb.disabled = is_lost
			UIStyleKitScript.apply_compact_button(eb, 11, 6.0, 3.0)
			eb.pressed.connect(func(): _show_toast(str(GameState.upgrade_dehydrator_electric(p_bid).get("reason", "已电动提速！"))))
			_right_vbox.add_child(eb)

	# 启停锁 / 单建筑微调 / 强修 / 蓝图取消 / 拆除（居所三选一）
	var act_hb := HBoxContainer.new()
	act_hb.add_theme_constant_override("separation", 4)
	if bool(b["under_construction"]):
		var cb := Button.new(); cb.text = "取消蓝图（退材）"; cb.disabled = is_lost
		UIStyleKitScript.apply_button_accent(cb, UIStyleKitScript.COLOR_CORAL, 0.30, 6.0, 3.0, 12)
		cb.pressed.connect(func(): GameState.cancel_blueprint(p_bid); _clear_selection())
		act_hb.add_child(cb)
	else:
		var fl := str(b.get("force_lock", ""))
		var b_on := Button.new(); b_on.text = "强开" if fl != "force_on" else "✓强开"; b_on.disabled = is_lost
		UIStyleKitScript.apply_compact_button(b_on, 11, 5.0, 2.0)
		b_on.pressed.connect(func(): GameState.set_building_force_lock(p_bid, "" if fl == "force_on" else "force_on"))
		var b_off := Button.new(); b_off.text = "强停" if fl != "force_off" else "✓强停"; b_off.disabled = is_lost
		UIStyleKitScript.apply_compact_button(b_off, 11, 5.0, 2.0)
		b_off.pressed.connect(func(): GameState.set_building_force_lock(p_bid, "" if fl == "force_off" else "force_off"))
		var b_pin := Button.new(); b_pin.text = "置顶" if str(b["priority_override"]) != "pin" else "✓置顶"; b_pin.disabled = is_lost
		UIStyleKitScript.apply_compact_button(b_pin, 11, 5.0, 2.0)
		b_pin.pressed.connect(func(): GameState.set_building_priority_override(p_bid, "" if str(b["priority_override"]) == "pin" else "pin"))
		act_hb.add_child(b_on); act_hb.add_child(b_off); act_hb.add_child(b_pin)
		if bool(b["damaged"]):
			var fr := Button.new(); fr.text = "强制抢修"; fr.disabled = is_lost
			UIStyleKitScript.apply_button_accent(fr, UIStyleKitScript.COLOR_AMBER, 0.30, 5.0, 2.0, 11)
			fr.pressed.connect(func(): GameState.set_building_force_repair(p_bid, true); _show_toast("已标记冒风险强制抢修"))
			act_hb.add_child(fr)
		if bool(def.get("demolishable", true)):
			var dm := Button.new(); dm.text = "拆除"; dm.disabled = is_lost
			UIStyleKitScript.apply_button_accent(dm, UIStyleKitScript.COLOR_CORAL, 0.28, 5.0, 2.0, 11)
			dm.pressed.connect(func():
				var r := GameState.demolish_building(p_bid, "transfer")
				if bool(r.get("need_housing_choice", false)):
					_housing_demolish_bid = p_bid
					_rebuild_right_inspector()
				elif bool(r["ok"]):
					_clear_selection()
				else:
					_show_toast(str(r["reason"]))
			)
			act_hb.add_child(dm)
	_right_vbox.add_child(act_hb)

	if _housing_demolish_bid == p_bid:
		_right_vbox.add_child(UIStyleKitScript.make_section_header("拆除居所人口去向三选一", UIStyleKitScript.COLOR_CORAL))
		var hrow := HBoxContainer.new()
		for pair in [["dehydrate", "脱水入库后拆"], ["evict", "强制驱赶(无家)"]]:
			var hb := Button.new(); hb.text = str(pair[1])
			UIStyleKitScript.apply_compact_button(hb, 11, 6.0, 3.0)
			var hm: String = str(pair[0])
			hb.pressed.connect(func():
				var r := GameState.demolish_building(p_bid, hm)
				_housing_demolish_bid = -1
				if bool(r["ok"]): _clear_selection()
				else: _show_toast(str(r["reason"]))
			)
			hrow.add_child(hb)
		_right_vbox.add_child(hrow)


func _build_infra_tile_inspector(p_tid: int) -> void:
	var c := GameState.infra.get_cell(p_tid)
	if c.is_empty():
		return
	var back := Button.new(); back.text = "← 返回区域面板"
	UIStyleKitScript.apply_compact_button(back, 11, 6.0, 3.0)
	back.pressed.connect(_clear_selection)
	_right_vbox.add_child(back)
	var lbl := Label.new()
	lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	lbl.add_theme_font_size_override("font_size", 12)
	lbl.text = "复合道路 / 无向管线格 #%d\n道路：%s（负载 %.0f%% · %s）\n内嵌水管：%s（负载 %.0f%%）\n内嵌电缆：%s（负载 %.0f%%）\n内嵌热管：%s（负载 %.0f%%）\n瓶颈受限下游建筑数：%d" % [
		p_tid,
		str(c["road_id"]) if not str(c["road_id"]).is_empty() else "无", float(c["load_road"]) * 100.0,
		"残骸阻路！" if bool(c["road_wreck"]) else ("停用" if bool(c["road_disabled"]) else "畅通"),
		str(c["water_id"]) if not str(c["water_id"]).is_empty() else "无", float(c["load_water"]) * 100.0,
		str(c["power_id"]) if not str(c["power_id"]).is_empty() else "无", float(c["load_power"]) * 100.0,
		str(c["thermal_id"]) if not str(c["thermal_id"]).is_empty() else "无", float(c["load_thermal"]) * 100.0,
		int(c["bottleneck_downstream"])
	]
	_right_vbox.add_child(lbl)
	var row := HBoxContainer.new()
	var dis := Button.new(); dis.text = "恢复通行" if bool(c["road_disabled"]) else "停用禁行"
	UIStyleKitScript.apply_compact_button(dis, 11, 6.0, 3.0)
	dis.pressed.connect(func(): GameState.infra.set_tile_road_disabled(p_tid, not bool(c["road_disabled"])); _refresh_all())
	var rm := Button.new(); rm.text = "拆除全部层"
	UIStyleKitScript.apply_button_accent(rm, UIStyleKitScript.COLOR_CORAL, 0.28, 6.0, 3.0, 11)
	rm.pressed.connect(func(): GameState.dismantle_tile_infra(p_tid, "all"); _clear_selection())
	row.add_child(dis); row.add_child(rm)
	_right_vbox.add_child(row)


# ── 底部 6 分类建造坞 ────────────────────────────────────

func _refresh_build_dock() -> void:
	for c in _build_cat_tabs.get_children():
		_build_cat_tabs.remove_child(c)
		c.queue_free()
	for cat in GameState.data.categories:
		var cid := str(cat["id"])
		var tb := Button.new()
		tb.text = str(cat["name"])
		if cid == _active_build_cat:
			UIStyleKitScript.apply_button_accent(tb, UIStyleKitScript.COLOR_CYAN, 0.30, 8.0, 3.0, 12)
		else:
			UIStyleKitScript.apply_compact_button(tb, 12, 8.0, 3.0)
		tb.pressed.connect(func():
			_active_build_cat = cid
			_refresh_build_dock()
		)
		_build_cat_tabs.add_child(tb)

	for c in _build_items_row.get_children():
		_build_items_row.remove_child(c)
		c.queue_free()

	if _active_build_cat == "roads":
		for tid in GameState.data.tile_infra_order:
			var tdef := GameState.data.get_tile_infra(tid)
			var req_t := str(tdef.get("unlock_tech", ""))
			if not req_t.is_empty() and not GameState.sim.unlocked_techs.has(req_t):
				continue
			var btn := Button.new()
			btn.text = str(tdef["name"])
			btn.tooltip_text = "%s\n单格耗材：%s" % [str(tdef["description"]), GameState.data.format_cost(tdef.get("cost", {}))]
			UIStyleKitScript.apply_compact_button(btn, 12, 8.0, 3.0)
			var cap_t: String = tid
			btn.pressed.connect(func(): _set_placement("infra", cap_t))
			_build_items_row.add_child(btn)
		# 电线杆也在 roads 分类中
		_add_building_buttons_for_cat("roads")
	elif _active_build_cat == "macro":
		for tr_id in ["trunk_trail", "trunk_highway", "trunk_rail"]:
			var trd := GameState.data.get_trunk(tr_id)
			var req_t := str(trd.get("unlock_tech", ""))
			if not req_t.is_empty() and not GameState.sim.unlocked_techs.has(req_t):
				continue
			var nb := Button.new()
			nb.text = "+新建区域（%s）" % str(trd["name"])
			nb.tooltip_text = "在星球视图点选已勘探区块，从当前区修建干线并建立新区域"
			UIStyleKitScript.apply_button_accent(nb, UIStyleKitScript.COLOR_EMERALD, 0.26, 8.0, 3.0, 12)
			var cap_tr: String = tr_id
			nb.pressed.connect(func():
				_new_region_trunk_type = cap_tr
				_set_placement("new_region_target", cap_tr)
				if _globe.is_region_locked():
					_globe.unlock_region()
			)
			_build_items_row.add_child(nb)
		_add_building_buttons_for_cat("macro")
	else:
		_add_building_buttons_for_cat(_active_build_cat)


func _add_building_buttons_for_cat(p_cat: String) -> void:
	for bid in GameState.data.building_order:
		var def := GameState.data.get_building(bid)
		if str(def.get("category", "")) != p_cat or not bool(def.get("buildable", true)):
			continue
		var req_t := str(def.get("unlock_tech", ""))
		if not req_t.is_empty() and not GameState.sim.unlocked_techs.has(req_t):
			continue
		var btn := Button.new()
		btn.text = str(def["name"])
		btn.tooltip_text = "%s\n占地：%d×%dm · 耗材：%s" % [str(def["description"]), int(def["size"]), int(def["size"]), GameState.data.format_cost(def.get("cost", {}))]
		UIStyleKitScript.apply_compact_button(btn, 12, 8.0, 3.0)
		var cap_b: String = bid
		btn.pressed.connect(func(): _set_placement("building", cap_b))
		_build_items_row.add_child(btn)


# ── 交互回调与覆盖层控制 ──────────────────────────────────

func _set_placement(p_mode: String, p_id: String) -> void:
	_place_mode = p_mode
	_place_id = p_id
	_placement_banner.visible = not p_mode.is_empty()
	_snap_road_chk.visible = false
	if p_mode == "building":
		var def := GameState.data.get_building(p_id)
		_globe.set_placement("building", p_id, int(def.get("size", 8)))
		_globe.sync_world(GameState.sim.buildings, GameState.infra)
		_placement_lbl.text = "建造「%s」· 左键放置，右键/Esc 取消" % str(def["name"])
	elif p_mode == "infra":
		var idef := GameState.data.get_tile_infra(p_id)
		_globe.set_placement("infra", p_id, 1)
		var layer := str(idef.get("layer", "road"))
		_snap_road_chk.visible = layer != "road"
		_set_overlay("logistics" if layer == "road" else layer)
		_placement_lbl.text = "铺设「%s」· 左键拖拽自动生成 L 形走廊，可与道路同格复合内嵌" % str(idef["name"])
	elif p_mode == "expedition_target":
		_globe.set_placement("target", p_id, 1)
		_placement_lbl.text = "探险目标：在星球视图点击任意气候块（或紫红遗迹）自动往返勘探"
	elif p_mode == "new_region_target":
		_globe.set_placement("target", p_id, 1)
		_placement_lbl.text = "新建区域：在星球视图点击已勘探陆地块，沿气候块铺设干线建城"


func _clear_placement() -> void:
	_place_mode = ""
	_place_id = ""
	_placement_banner.visible = false
	_globe.clear_placement()


func _on_hover_precheck(p_chk: Dictionary) -> void:
	if _place_mode != "building" or p_chk.is_empty():
		return
	var def := GameState.data.get_building(_place_id)
	if bool(p_chk.get("ok", false)):
		_placement_lbl.text = "「%s」可建造 · 道路:%s 水网:%s 电网:%s 热网:%s 贴河:%s" % [
			str(def["name"]),
			"✓" if bool(p_chk.get("has_road", false)) else "需接路",
			"✓" if bool(p_chk.get("has_water", false)) else "—",
			"✓" if bool(p_chk.get("has_power", false)) else "—",
			"✓" if bool(p_chk.get("has_thermal", false)) else "—",
			"✓" if bool(p_chk.get("near_river", false)) else "—",
		]
	else:
		_placement_lbl.text = "「%s」不可放置：%s" % [str(def["name"]), str(p_chk.get("reason", ""))]


func _on_globe_tile_clicked(p_tid: int) -> void:
	if not GameState.is_founded():
		_do_found_at(p_tid)
		return
	match _place_mode:
		"building":
			var r := GameState.place_building_at_tile(_place_id, p_tid)
			if bool(r["ok"]):
				_show_toast("蓝图已放置！")
			else:
				_show_toast(str(r.get("reason", "无法建造")))
		"expedition_target":
			var blk := CubeSphereMap.block_id_of_tid(p_tid)
			var r := GameState.dispatch_expedition(_expedition_hub_bid, blk, true)
			_show_toast("探险队已出发（预计 %.1fh 往返）！" % float(r.get("eta_hours", 8.0)) if bool(r["ok"]) else str(r["reason"]))
			_clear_placement()
		"new_region_target":
			var idx := GameState.reg_mgr.region_order.size() + 1
			var r := GameState.plan_new_region(_active_region_id, p_tid, "拓荒区 #%d" % idx, 1, _new_region_trunk_type)
			_show_toast("已规划干线与新区域建设队！" if bool(r["ok"]) else str(r["reason"]))
			_clear_placement()


func _on_infra_drag_completed(p_start_tid: int, p_end_tid: int) -> void:
	if _place_mode != "infra":
		return
	var r := GameState.lay_infra_path(p_start_tid, p_end_tid, _place_id, _snap_pipes_to_roads)
	if bool(r["ok"]):
		_show_toast("已铺设 %d 格「%s」" % [int(r["placed"]), str(GameState.data.get_tile_infra(_place_id)["name"])])
	else:
		_show_toast(str(r.get("reason", "铺设失败")))


func _do_found_at(p_tid: int) -> void:
	var r := GameState.found_civilization(p_tid)
	if bool(r["ok"]):
		_globe.set_highlight_tiles([])
		_active_region_id = int(r["region_id"])
		_globe.lock_region_at_tile(p_tid, 28.0)
		_refresh_build_dock()
		_refresh_all()
	else:
		_show_toast(str(r["reason"]))


func _on_building_clicked(p_bid: int) -> void:
	_selected_bid = p_bid
	_selected_infra_tid = -1
	_housing_demolish_bid = -1
	if GameState.sim.buildings.has(p_bid):
		_active_region_id = int(GameState.sim.buildings[p_bid]["region_id"])
	_globe.set_selected_building(p_bid)
	_rebuild_right_inspector()


func _on_infra_tile_clicked(p_tid: int) -> void:
	_selected_infra_tid = p_tid
	_selected_bid = -1
	_globe.set_selected_conduit_tile(p_tid)
	_rebuild_right_inspector()


func _on_region_beacon_clicked(p_rid: int) -> void:
	var reg := GameState.reg_mgr.get_region(p_rid)
	if reg.is_empty():
		return
	_active_region_id = p_rid
	_clear_selection()
	_globe.lock_region_at_tile(int(reg["center_tid"]), 28.0)
	_refresh_all()


func _on_region_double_clicked(p_map_region_id: int) -> void:
	_globe.lock_region(p_map_region_id, 48.0)
	_refresh_all()


func _clear_selection() -> void:
	_selected_bid = -1
	_selected_infra_tid = -1
	_housing_demolish_bid = -1
	_globe.clear_entity_selection()
	_rebuild_right_inspector()


func _toggle_planet_region_view() -> void:
	if _globe.is_region_locked():
		_globe.unlock_region()
	else:
		var reg := GameState.reg_mgr.get_region(_active_region_id)
		if not reg.is_empty():
			_globe.lock_region_at_tile(int(reg["center_tid"]), 20.0)
	_refresh_all()


func _focus_capital() -> void:
	var cap := GameState.reg_mgr.get_capital()
	if not cap.is_empty():
		_active_region_id = int(cap["id"])
		_globe.lock_region_at_tile(int(cap["center_tid"]), 28.0)
		_refresh_all()


func _set_overlay(p_mode: String) -> void:
	_globe.set_overlay_mode(p_mode)
	_refresh_overlay_buttons()


func _on_open_starmap() -> void:
	if not GameState.can_open_starmap():
		_show_toast("阶段 0 肉眼期无 3D 星图：请先研发「玻璃与光学天文」并建造联网望远镜！")
		return
	get_tree().change_scene_to_file("res://scenes/starmap/starmap_view.tscn")


func _open_forecast_modal(p_rid: int = -1) -> void:
	_forecast_modal_rid = p_rid if p_rid >= 0 else _active_region_id
	_close_any_open_modal()
	HudPanelsScript.rebuild_forecast_overlay(_forecast_modal["body"], _forecast_modal_rid, func(new_rid: int): _open_forecast_modal(new_rid))
	_forecast_modal["root"].visible = true


func _open_latest_cycle_review() -> void:
	if GameState.sim.latest_unseen_review.is_empty() and GameState.sim.cycle_reviews.is_empty():
		return
	var rev: Dictionary = GameState.sim.latest_unseen_review if not GameState.sim.latest_unseen_review.is_empty() else GameState.sim.cycle_reviews[-1]
	GameState.sim.latest_unseen_review = {}
	_close_any_open_modal()
	HudPanelsScript.rebuild_cycle_review_overlay(_review_modal["body"], rev)
	_review_modal["root"].visible = true
	_refresh_all()


func _on_long_river_epitaph(p_epi: Dictionary) -> void:
	_close_any_open_modal()
	HudPanelsScript.rebuild_long_river_overlay(_long_river_modal["body"], p_epi, Callable(self, "_on_step_next_era"), Callable(self, "_on_return_to_main_menu"))
	_long_river_modal["root"].visible = true


func _on_step_next_era() -> void:
	var r := GameState.step_into_next_civilization()
	_long_river_modal["root"].visible = false
	if bool(r.get("ok", false)):
		_active_region_id = GameState.reg_mgr.capital_region_id
		_focus_capital()
		_refresh_build_dock()
		_show_toast("第 %d 号文明已在新恒纪元诞生！" % int(r["civ_number"]))


func _on_return_to_main_menu() -> void:
	GameState.reset()
	get_tree().change_scene_to_file("res://scenes/main_menu/initial_menu.tscn")


func _open_ending_modal(p_victory: bool) -> void:
	_close_any_open_modal()
	var m := _victory_modal if p_victory else _gameover_modal
	HudPanelsScript.rebuild_ending_overlay(m["body"], p_victory, Callable(self, "_on_enter_endless"), Callable(self, "_on_return_to_main_menu"))
	m["root"].visible = true


func _on_enter_endless() -> void:
	GameState.enter_endless_mode()
	_victory_modal["root"].visible = false


func _toggle_modal(p_modal: Dictionary) -> void:
	var was_vis := bool(p_modal["root"].visible)
	_close_any_open_modal()
	if was_vis:
		return
	if p_modal == _tech_modal:
		HudPanelsScript.rebuild_tech_overlay(p_modal["body"], func(tid: String):
			var r := GameState.set_active_research(tid)
			_show_toast("已设为当前研发目标！" if bool(r["ok"]) else str(r["reason"]))
			HudPanelsScript.rebuild_tech_overlay(p_modal["body"], func(t2: String): GameState.set_active_research(t2); _toggle_modal(_tech_modal); _toggle_modal(_tech_modal))
		)
	elif p_modal == _inv_modal:
		HudPanelsScript.rebuild_inventory_overlay(p_modal["body"])
	elif p_modal == _chronicle_modal:
		HudPanelsScript.rebuild_chronicle_overlay(p_modal["body"])
	p_modal["root"].visible = true


func _close_any_open_modal() -> bool:
	var any := false
	for m in [_tech_modal, _inv_modal, _forecast_modal, _chronicle_modal, _review_modal, _dev_modal]:
		if m["root"].visible:
			m["root"].visible = false
			any = true
	return any


func _show_toast(p_msg: String) -> void:
	if p_msg.is_empty():
		return
	_toast_lbl.text = p_msg
	_toast_lbl.visible = true
	_toast_timer = 3.2
