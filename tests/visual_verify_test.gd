extends Node
## v2.0 真实游玩闭环 + 双分辨率(1920×1080 & 1280×720)零重叠数学检测 + 9 张实机渲染截图验收脚本：
## 1) 01_cover_title.png                - 全新实时 3D 三体英雄封面主菜单
## 2) 02_start_menu.png                 - 3D 英雄背景下的新建宇宙开始菜单
## 3) 03_global_soft_fog.png            - 50km 全球视角（6km 自适应大区网格 + FPS + 零重叠分层 HUD）
## 4) 04_micro_colony_construction.png  - 原点偏移微操近景（球面精准占地 + 外圈留白 + 3D 矩形选中框 + 1m/10m 网格）
## 5) 05_overlay_thermal_softfog.png    - F4 软黑雾温度热力图（已监测首都亮彩 + 陈旧快照 + 未监测盲区航天斜纹）
## 6) 06_hub_automation_disconnected.png- 右侧检视器：网络中心本地自动化面板 + 断联冻结快照红幅与禁操锁定
## 7) 07_tech_tree_empirical.png        - 12 项实证科技 DAG 树（绿/青/锁三态连线，右侧零裁切）
## 8) 08_starmap_intermittent_obs.png   - 望远镜实测锁定后的 3D 星系轨道星图（观测锁定时间戳 + 视差基线 + 5 轨扇面）
## 9) 09_blueprint_cancel.png           - 在建蓝图选中态（施工脚手架 + 矩形占地框 + 取消蓝图 100% 退材按钮）
## 10) 10_conduit_inspector.png         - 点选六网叠放单网固定线网小建筑（承载网络属性徽章 + 单网分级卡片 + 1m×1m 贴地选中框）
## 11) 11_hub_network_highlight.png     - 点选网络中心开启「高亮显示本中心网络」（青=输出/金=输入 3D 高亮 + 本网优先度调控面板）

const CubeSphereMapScript = preload("res://scripts/sim/cube_sphere_map.gd")
const DEFAULT_SHOT_DIR := "/tmp/threebody_verify_shots/"

var _shot_dir: String = DEFAULT_SHOT_DIR
var _failures: int = 0


func _ready() -> void:
	call_deferred("_run")


func _run() -> void:
	var env_dir := OS.get_environment("THREEBODY_SHOT_DIR").strip_edges()
	if not env_dir.is_empty():
		_shot_dir = env_dir if env_dir.ends_with("/") else (env_dir + "/")
	else:
		_shot_dir = DEFAULT_SHOT_DIR
	DirAccess.make_dir_recursive_absolute(_shot_dir)
	print("SHOT_DIR=", _shot_dir)

	# ── 截图 1：全新 3D 英雄封面主菜单 ──
	var im_packed: PackedScene = load("res://scenes/main_menu/initial_menu.tscn")
	var im := im_packed.instantiate()
	add_child(im)
	await _wait_frames(8)
	_save_shot("01_cover_title.png")
	im.queue_free()
	await _wait_frames(2)

	# ── 截图 2：开始菜单 ──
	var smenu_packed: PackedScene = load("res://scenes/main_menu/start_game_menu.tscn")
	var smenu := smenu_packed.instantiate()
	add_child(smenu)
	await _wait_frames(6)
	_save_shot("02_start_menu.png")
	smenu.queue_free()
	await _wait_frames(2)

	# ── 初始化 50km 星球与丰富前中期工业聚落 ──
	_expect(GameState.new_game("视觉验收宇宙", {}, {"seed": 202612, "skip_validation": true}), "新建视觉验收宇宙失败")
	var ms_packed: PackedScene = load("res://scenes/game/main_screen.tscn")
	var ms := ms_packed.instantiate()
	add_child(ms)
	await _wait_frames(4)

	var cands := GameState.get_start_candidates()
	_expect(GameState.found_civilization(cands[0])["ok"], "确立发源地失败")
	GameState.dev_grant_resources()
	GameState.dev_grant_resources()
	GameState.dev_grant_resources()
	# 部分解锁至 T4（使科技树呈现绿已完成 / 青可解锁 / 暗待前置三态清晰对比）
	for tid in ["thermometry_survey", "civil_engineering", "optical_astronomy", "hydraulics", "electrification", "thermodynamics", "wireless_automation"]:
		GameState.unlock_tech(tid)

	var c := CubeSphereMapScript.id_to_tile(cands[0])
	var bs := GameState.sim.buildings
	# 铺设六网同格叠放的高规格工业管廊（严守同网反向隔离：v+8=物质输出+送人输出+通信上行+水+热+电；v+10=物质输入；v-9=通信下行）
	for du in range(21, 56):
		var tid_n := CubeSphereMapScript.tile_id(c.x, c.y + du, c.z + 8)
		GameState.net.place_conduit_tile("mat_road", tid_n, "output", bs)
		GameState.net.place_conduit_tile("ppl_busway", tid_n, "output", bs)
		GameState.net.place_conduit_tile("comm_cable", tid_n, "input", bs)
		GameState.net.place_conduit_tile("pipe_water", tid_n, "output", bs)
		GameState.net.place_conduit_tile("pipe_thermal", tid_n, "output", bs)
		GameState.net.place_conduit_tile("power_line", tid_n, "output", bs)
		GameState.net.place_conduit_tile("mat_road", CubeSphereMapScript.tile_id(c.x, c.y + du, c.z + 10), "input", bs)
		if du >= 23:
			if du <= 42:
				GameState.net.place_conduit_tile("comm_cable", CubeSphereMapScript.tile_id(c.x, c.y + du, c.z - 9), "output", bs)
			GameState.net.place_conduit_tile("ppl_busway", CubeSphereMapScript.tile_id(c.x, c.y + du, c.z + 20), "output", bs)
	# 延伸物质输入与通信上行支路至农田东缘 (u+40, 紧贴农田 u+39!) 使农田呈现「仅上行只读」实时态；并从 u+44 向上给电网中心接上行线
	for dv in range(11, 23):
		GameState.net.place_conduit_tile("mat_road", CubeSphereMapScript.tile_id(c.x, c.y + 40, c.z + dv), "input", bs)
	for dv in range(9, 22):
		GameState.net.place_conduit_tile("comm_cable", CubeSphereMapScript.tile_id(c.x, c.y + 40, c.z + dv), "input", bs)
	for dv in range(-12, 8):
		GameState.net.place_conduit_tile("comm_cable", CubeSphereMapScript.tile_id(c.x, c.y + 44, c.z + dv), "input", bs)
	for du in range(-32, -10):
		GameState.net.place_conduit_tile("mat_road", CubeSphereMapScript.tile_id(c.x, c.y + du, c.z + 8), "output", bs)
		GameState.net.place_conduit_tile("ppl_busway", CubeSphereMapScript.tile_id(c.x, c.y + du, c.z + 20), "output", bs)
	# 绕西 u-14 将物质输出与送人输出接通至北侧 v-9（确保电网中心与探险中心真实施工竣工！）
	for dv in range(-9, 21):
		GameState.net.place_conduit_tile("ppl_busway", CubeSphereMapScript.tile_id(c.x, c.y - 14, c.z + dv), "output", bs)
		if dv <= 8:
			GameState.net.place_conduit_tile("mat_road", CubeSphereMapScript.tile_id(c.x, c.y - 14, c.z + dv), "output", bs)
	for du in range(-14, 46):
		GameState.net.place_conduit_tile("mat_road", CubeSphereMapScript.tile_id(c.x, c.y + du, c.z - 9), "output", bs)
		GameState.net.place_conduit_tile("ppl_busway", CubeSphereMapScript.tile_id(c.x, c.y + du, c.z - 9), "output", bs)
	GameState.net.recompute_topology(bs)

	# 建造代表性前中期设施组合（严格与线网/建筑零重叠，且严密对齐 1m Cube-Sphere 网格！）
	var r_farm := GameState.place_building_at_tile("farm_open", CubeSphereMapScript.tile_id(c.x, c.y + 24, c.z + 21))
	var r_tele := GameState.place_building_at_tile("telescope_basic", CubeSphereMapScript.tile_id(c.x, c.y + 24, c.z - 2))
	var r_temp := GameState.place_building_at_tile("temp_station", CubeSphereMapScript.tile_id(c.x, c.y + 36, c.z + 4))
	var r_rad := GameState.place_building_at_tile("rad_station", CubeSphereMapScript.tile_id(c.x, c.y + 46, c.z + 4))
	var r_hpwr := GameState.place_building_at_tile("hub_power", CubeSphereMapScript.tile_id(c.x, c.y + 36, c.z - 17))
	var r_chp := GameState.place_building_at_tile("coal_chp", CubeSphereMapScript.tile_id(c.x, c.y - 30, c.z + 21))
	var r_cool := GameState.place_building_at_tile("cooling_tower", CubeSphereMapScript.tile_id(c.x, c.y + 46, c.z + 21))
	var r_exp := GameState.place_building_at_tile("expedition_hub", CubeSphereMapScript.tile_id(c.x, c.y + 22, c.z - 22))
	_expect(r_farm["ok"] and r_tele["ok"] and r_temp["ok"] and r_rad["ok"] and r_hpwr["ok"] and r_chp["ok"] and r_cool["ok"] and r_exp["ok"],
		"视觉验收聚落建置失败: farm=%s tele=%s hpwr=%s chp=%s cool=%s exp=%s" % [str(r_farm), str(r_tele), str(r_hpwr), str(r_chp), str(r_cool), str(r_exp)])
	# 给电网中心与探险中心接入电网输出线（v-9 物质/送人输出已预先连好）
	for du in range(22, 46):
		GameState.net.place_conduit_tile("power_line", CubeSphereMapScript.tile_id(c.x, c.y + du, c.z - 9), "output", bs)
	GameState.net.recompute_topology(bs)
	GameState.advance_days(12.0)

	# 留一座正在施工中的全息脚手架蓝图在街区旁（紧贴 v-9 下行线），验证施工视觉区分 + 矩形占地框 + 取消蓝图按钮！
	var r_bp := GameState.place_building_at_tile("solar_array", CubeSphereMapScript.tile_id(c.x, c.y + 46, c.z - 25))
	_expect(r_bp["ok"], "放置验收蓝图 solar_array 失败: %s" % str(r_bp))
	# 低倍速轻推 0.35 天，使道路上出现正在行驶的实体移动小建筑（运输车/通勤班车/信使）
	GameState.set_time_scale(1.0)
	GameState.advance_days(0.35)
	# 再为相邻 3 个区块标记已勘探陈旧快照，使 F4 热力图同时展现 实时监测 + 陈旧快照 + 盲区斜纹 三层软黑雾！
	var cap_bid := CubeSphereMapScript.block_id_of(c.x, c.y, c.z)
	var bc := CubeSphereMapScript.block_coords(cap_bid)
	for off in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(1, 1)]:
		var nbu := clampi(bc.y + off.x, 0, CubeSphereMapScript.BLOCKS_PER_EDGE - 1)
		var nbv := clampi(bc.z + off.y, 0, CubeSphereMapScript.BLOCKS_PER_EDGE - 1)
		var nbid := (bc.x * CubeSphereMapScript.BLOCKS_PER_EDGE + nbv) * CubeSphereMapScript.BLOCKS_PER_EDGE + nbu
		GameState.planet.mark_block_explored(nbid, GameState.game_time - 4.0)

	# ── 截图 3：50km 全球宏观视角（开启自适应 6km 大区/1.2km 区块网格 + FPS + 放大字体） ──
	ms._globe.unlock_region()
	ms._globe.focus_tile(cands[0], true, 6800.0)
	ms._globe.set_grid_enabled(true)
	ms._refresh_all()
	await _wait_frames(8)
	_check_hud_no_overlap(ms, "Shot3_Global_1920x1080")
	_save_shot("03_global_soft_fog.png")

	# ── 1280×720 最小标准窗口数学零重叠校验（含抽屉+检视器+网格全展开压力测试） ──
	get_window().size = Vector2i(1280, 720)
	ms._toggle_drawer()
	ms._on_building_clicked(GameState.sim.cc_id)
	await _wait_frames(5)
	_check_hud_no_overlap(ms, "Stress_1280x720")
	ms._toggle_drawer()
	ms._on_empty_clicked()
	get_window().size = Vector2i(1920, 1080)
	await _wait_frames(4)

	# ── 截图 4：原点偏移微操近景（开启 1m/10m 自适应网格 + 选中建筑显示严密贴地矩形占地框） ──
	ms._globe.lock_region_at_tile(CubeSphereMapScript.tile_id(c.x, c.y + 20, c.z + 10), 14.0)
	ms._globe.set_grid_enabled(true)
	ms._on_building_clicked(int(r_farm["building_id"]) if r_farm["ok"] else GameState.sim.cc_id)
	ms._refresh_all()
	await _wait_frames(8)
	_check_hud_no_overlap(ms, "Shot4_MicroColony")
	_save_shot("04_micro_colony_construction.png")

	# ── 截图 4b (09)：选中在建蓝图，展示矩形占地框 + 施工脚手架 + 取消蓝图施工（退还 100% 建材）按钮 ──
	if r_bp["ok"]:
		ms._globe.lock_region_at_tile(CubeSphereMapScript.tile_id(c.x, c.y + 46, c.z - 14), 14.0)
		ms._on_building_clicked(int(r_bp["building_id"]))
		ms._refresh_all()
		await _wait_frames(6)
		_check_hud_no_overlap(ms, "Shot9_BlueprintCancel")
		_save_shot("09_blueprint_cancel.png")

	# ── 截图 10：点选六网叠放单网固定线网小建筑（物质+送人+通信+水+调温+电），展示单网分层详情 ──
	var conduit_pick_tid := CubeSphereMapScript.tile_id(c.x, c.y + 28, c.z + 8)
	ms._globe.lock_region_at_tile(conduit_pick_tid, 13.5)
	ms._on_conduit_tile_clicked(conduit_pick_tid)
	ms._refresh_all()
	await _wait_frames(6)
	_check_hud_no_overlap(ms, "Shot10_ConduitInspector")
	_save_shot("10_conduit_inspector.png")

	# ── 截图 11：点选物质网络中心并开启「高亮显示本中心管辖网络」，展示青=输出/金=输入 3D 高亮与优先度调度面板 ──
	var hm_id := -1
	for bid_k in GameState.sim.buildings:
		if str(GameState.sim.buildings[bid_k]["type"]) == "hub_material":
			hm_id = int(bid_k)
			break
	if hm_id >= 0:
		ms._globe.lock_region_at_tile(CubeSphereMapScript.tile_id(c.x, c.y + 6, c.z + 12), 16.5)
		ms._on_building_clicked(hm_id)
		ms._globe.set_highlighted_hub(hm_id)
		ms._refresh_all()
		await _wait_frames(6)
		_check_hud_no_overlap(ms, "Shot11_HubHighlight")
		_save_shot("11_hub_network_highlight.png")
		ms._globe.set_highlighted_hub(-1)
	ms._on_empty_clicked()
	ms._globe.set_grid_enabled(false)

	# ── 截图 5：F4 软黑雾温度热力图 ──
	ms._globe.unlock_region()
	ms._globe.focus_tile(cands[0], true, 5200.0)
	ms._set_overlay_mode("thermal")
	await _wait_frames(6)
	_check_hud_no_overlap(ms, "Shot5_ThermalSoftFog")
	_save_shot("05_overlay_thermal_softfog.png")
	ms._set_overlay_mode("normal")

	# ── 截图 6：右侧检视器（电网中心本地自动化面板 + 断联冻结快照红幅与禁操锁定） ──
	ms._globe.lock_region_at_tile(CubeSphereMapScript.tile_id(c.x, c.y + 30, c.z + 10), 18.0)
	if r_hpwr["ok"]:
		var hp_id := int(r_hpwr["building_id"])
		GameState.set_hub_automation_rules(hp_id, [
			{"metric": "comm_lost_hours", "op": ">", "value": 6.0, "hysteresis": 1.0, "action": "mode_cold_turtle"},
			{"metric": "temp_c", "op": "<", "value": -5.0, "hysteresis": 3.0, "action": "mode_cold_turtle"},
		])
		GameState.net.comm_status[hp_id] = {"connected": false, "can_read": false, "can_control": false, "delay_min": -1, "wireless": false, "comm_lost_hours": 14.0}
		ms._on_building_clicked(hp_id)
	else:
		ms._on_building_clicked(GameState.sim.cc_id)
	await _wait_frames(5)
	_check_hud_no_overlap(ms, "Shot6_HubAutoDisconnected")
	_save_shot("06_hub_automation_disconnected.png")
	ms._on_empty_clicked()

	# ── 截图 7：12 项实证科技树 DAG（零右侧裁切） ──
	ms._toggle_modal(ms._tech_modal, ms._refresh_tech_modal)
	await _wait_frames(5)
	_save_shot("07_tech_tree_empirical.png")

	ms.queue_free()
	await _wait_frames(2)

	# ── 截图 8：望远镜实测锁定后的 3D 星系轨道视图 ──
	var sm_packed: PackedScene = load("res://scenes/starmap/starmap_view.tscn")
	var sm := sm_packed.instantiate()
	add_child(sm)
	await _wait_frames(6)
	_save_shot("08_starmap_intermittent_obs.png")
	sm.queue_free()
	await _wait_frames(2)

	if _failures == 0:
		print("VISUAL_VERIFY_OK")
	GameState.reset()
	get_tree().quit(_failures)


func _check_hud_no_overlap(p_ms: Control, p_tag: String) -> void:
	var vp_rect := Rect2(Vector2.ZERO, get_viewport().get_visible_rect().size)
	var names := ["TopBar", "OverlayBar", "OverlayLegend", "AlertDrawerToggle", "TelemetryDrawer", "RightInspector", "PopulationCard", "BuildDock", "QuickDock"]
	var rects: Array = []
	for nm in names:
		var node := p_ms.find_child(nm, true, false)
		if node is Control and (node as Control).is_visible_in_tree():
			var r := (node as Control).get_global_rect()
			if r.size.x > 1.0 and r.size.y > 1.0:
				rects.append({"name": nm, "rect": r})
				var inside := r.position.x >= -1.0 and r.position.y >= -1.0 \
					and r.end.x <= vp_rect.end.x + 1.0 and r.end.y <= vp_rect.end.y + 1.0
				_expect(inside, "[%s] UI %s 超出视口边界: %s vs %s" % [p_tag, nm, str(r), str(vp_rect)])
	for i in rects.size():
		for j in range(i + 1, rects.size()):
			var a: Dictionary = rects[i]
			var b: Dictionary = rects[j]
			var inter: Rect2 = (a["rect"] as Rect2).intersection(b["rect"] as Rect2)
			var area := inter.size.x * inter.size.y
			_expect(area < 4.0, "[%s] UI 重叠检测失败: %s 与 %s 重叠面积 %.1f (%s vs %s)" % [
				p_tag, str(a["name"]), str(b["name"]), area, str(a["rect"]), str(b["rect"])
			])


func _save_shot(p_filename: String) -> void:
	var img := get_viewport().get_texture().get_image()
	if img == null:
		_expect(false, "无法抓取视口截图: %s" % p_filename)
		return
	var err := img.save_png(_shot_dir + p_filename)
	_expect(err == OK, "保存 PNG 失败: %s" % p_filename)
	print("SAVED_SHOT ", p_filename, " ", img.get_width(), "x", img.get_height())


func _wait_frames(p_n: int) -> void:
	for _i in p_n:
		await get_tree().process_frame


func _expect(p_cond: bool, p_msg: String) -> void:
	if not p_cond:
		_failures += 1
		push_error(p_msg)
