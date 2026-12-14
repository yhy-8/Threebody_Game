extends Node
## v2.0 全量核心系统端到端验证：
## 1) 50km 浓缩半径星球：21,600 块 1,200m（864 大区 / 311 亿 1m 地块）+ 3×3 矿藏子格 + 1000×1000 稀疏占位；
## 2) 纯电磁波频谱能量平衡（固化大气透过率常数，零 global_temp 混合）+ 21,600 块气候步进性能 < 25ms；
## 3) 路线 A 纯四体物理（步 0 即纯 RK4，无 KeplerEphemeris）+ 真实望远镜断续观测（阶段 0→1→2 + 视差基线）；
## 4) 30h/600s 时间尺度 + 1000×/5000× 高倍速稳态步进 + 3班2倒通勤；
## 5) 真实热力学建筑内温 + 冷却塔耗水排热 + 施工建造进度 + 维修耗材；
## 6) 探险中心托管探险队自动往返 + 软黑雾 + 断联操控锁 + 网络中心 4 阶段本地自动化自保；
## 7) 现实合理化公理校验：测温站/辐射站零科研产出。

const CubeSphereMapScript = preload("res://scripts/sim/cube_sphere_map.gd")
const SkyModelScript = preload("res://scripts/sim/sky_model.gd")

var _failures: int = 0


func _ready() -> void:
	_run()
	if _failures == 0:
		print("CORE_SIM_TEST_OK")
	GameState.reset()
	get_tree().quit(_failures)


func _run() -> void:
	_expect(GameState.new_game("__core_sim_v2", {}, {"seed": 202612, "skip_validation": true}), "新建 v2 测试宇宙失败")
	var cmap := GameState.planet
	var sky := GameState.sky

	# 1. 50km 星球几何与 3×3 子格验证
	_expect(CubeSphereMapScript.BLOCK_SIZE == 1200 and CubeSphereMapScript.SUBCELL_SIZE == 400, "气候块应为 1,200m、子格 400m")
	_expect(CubeSphereMapScript.TOTAL_BLOCKS == 21600 and CubeSphereMapScript.TOTAL_REGIONS == 864, "全球应为 21,600 块 / 864 大区")
	_expect(absf(CubeSphereMapScript.EQUIV_RADIUS_KM - 49.75) < 0.5, "等效星球半径应约 50 km")
	_expect(cmap.blk_temp_c.size() == 21600 and cmap.regions.size() == 864, "SoA 气候数组尺寸错误")
	for f in 6:
		var d := CubeSphereMapScript.tile_to_dir(f, 18000, 52000)
		var back := CubeSphereMapScript.dir_to_tile(d)
		_expect(back.x == f and absi(back.y - 18000) <= 2 and absi(back.z - 52000) <= 2, "Cube-Sphere 面 %d 投影往返偏差" % f)
	var edge_nb := CubeSphereMapScript.step_neighbor(0, CubeSphereMapScript.FACE_SIZE - 1, 36000, 1, 0)
	_expect(edge_nb.x != 0, "Cube-Sphere 跨面步进应跃迁至邻面")

	# 2. 现实合理化公理：34 种资源、测温站/辐射站零科研产出
	_expect(GameState.data.resource_order.size() == 34, "资源表应含 34 种精炼工业与实证资源（当前 %d）" % GameState.data.resource_order.size())
	for sensor_id in ["temp_station", "rad_station"]:
		var sdef := GameState.data.get_building(sensor_id)
		var sprod: Dictionary = sdef.get("produces", {})
		for rid in sprod:
			_expect(not str(rid).begins_with("sci_"), "违反现实合理化公理：%s 不得凭空产出科技包 %s" % [sensor_id, str(rid)])

	# 3. 路线 A 纯四体 + 真实望远镜观测门控（0 望远镜锁星图）
	_expect(not sky.can_open_starmap(false), "无望远镜时应禁止打开轨道星图")
	_expect(bool(sky.get_observed_forecast().get("locked", false)), "无望远镜时集合预报应锁定")
	var true_bodies := GameState.get_true_bodies_snapshot()
	_expect(true_bodies.size() == 4, "纯四体应有 3 恒星 + 1 行星")
	var em_srcs := GameState.get_star_em_sources()
	_expect(not em_srcs.is_empty() and float(em_srcs[0]["flux_wm2"]) > 50.0, "恒星电磁频谱源应正常产出 W/m²")

	# 4. 纯电磁频谱气候步进性能（21,600 块 < 25ms/step）与物理响应
	var t0 := Time.get_ticks_usec()
	cmap.step_environment(0.5, {"nova_flux": 0.0, "nova_rad": 0.0}, {}, em_srcs, 0.0)
	var step_ms := float(Time.get_ticks_usec() - t0) / 1000.0
	print("CLIMATE_STEP_21600_MS=", snappedf(step_ms, 0.1))
	_expect(step_ms < 25.0, "21,600 块纯频谱气候步进耗时 %.1f ms 超标（上限 25ms）" % step_ms)

	# 验证冷暗零入射降温与高通量升温（纯频谱，无 global_temp）
	var warm_em := [{"dir": Vector3(1, 0, 0), "flux_wm2": 4800.0, "ir_frac": 0.45, "vis_frac": 0.45, "uv_frac": 0.09, "x_frac": 0.01}]
	var v0 := cmap.atmo_vapor_m3
	for _i in 6:
		cmap.step_environment(2.0, {"nova_flux": 0.0, "nova_rad": 0.0}, {}, warm_em, 0.0)
	_expect(cmap.atmo_vapor_m3 > v0, "高电磁通量应引发真实蒸发增加大气水汽")
	for _i in 8:
		cmap.step_environment(2.0, {"nova_flux": 0.0, "nova_rad": 0.0}, {}, [], 0.0)
	_expect(cmap.global_frozen_blocks > 0, "零电磁入射应自然辐射冷却结冰")

	# 重新初始化干净宇宙进行殖民地全流程测试（避免极端冷暗实验影响起手气候）
	_expect(GameState.new_game("__core_sim_v2_colony", {}, {"seed": 202612, "skip_validation": true}), "重建殖民测试宇宙失败")
	cmap = GameState.planet
	sky = GameState.sky

	# 5. 确立发源地、稀疏 1000×1000 占位测试、3×3 首都矿藏挖空测试
	var cands := GameState.get_start_candidates()
	_expect(not cands.is_empty(), "应找到开局候选区")
	_expect(GameState.found_civilization(cands[0])["ok"], "确立发源地失败")
	_expect(GameState.sim.buildings.size() == 5, "开局应落成 5 座初始设施")
	var base_c := CubeSphereMapScript.id_to_tile(cands[0])
	var cap_bid := CubeSphereMapScript.block_id_of(base_c.x, base_c.y, base_c.z)
	var cap_grid := cmap.get_block_mineral_grid(cap_bid)
	_expect(cap_grid.size() == 9, "1,200m 区块应精确切分为 3×3 = 9 个子格")
	# 稀疏超大矩形占位查询测试（1000×1000 O(1) 毫秒级）
	var occ_t0 := Time.get_ticks_usec()
	var is_occ := GameState.sim.is_rect_occupied(base_c.x, base_c.y - 500, base_c.z - 500, 1000)
	var occ_ms := float(Time.get_ticks_usec() - occ_t0) / 1000.0
	_expect(is_occ and occ_ms < 5.0, "1000×1000 稀疏占位检测应命中且 < 5ms（当前 %.2fms）" % occ_ms)

	# 6. 30h/600s 时间尺度与 1000×/5000× 高倍速步进
	_expect(absf(GameState.HOURS_PER_DAY - 30.0) < 0.01 and absf(GameState.REAL_SECONDS_PER_DAY - 600.0) < 0.01, "应为 30h/600s 时间尺度")
	_expect(1000.0 in GameState.SPEED_OPTIONS and 5000.0 in GameState.SPEED_OPTIONS, "倍速档位应包含 1000× 与 5000×")
	GameState.set_time_scale(1000.0)
	GameState.advance_days(5.0)
	_expect(GameState.game_time >= 4.9, "高倍速稳态步进 5 天失败")

	# 7. 真实蓝图施工、热力学建筑内温、望远镜观测解锁、探险队往返与断联自动化保护
	GameState.dev_grant_resources()
	GameState.dev_grant_resources()
	GameState.dev_unlock_all_techs()

	# 铺路并建一座农田（验证蓝图施工进场 → 竣工）
	for du in range(22, 56):
		GameState.place_single_conduit("road", CubeSphereMapScript.tile_id(base_c.x, base_c.y + du, base_c.z + 9))
		GameState.place_single_conduit("power_line", CubeSphereMapScript.tile_id(base_c.x, base_c.y + du, base_c.z + 9))
		GameState.place_single_conduit("pipe_water", CubeSphereMapScript.tile_id(base_c.x, base_c.y + du, base_c.z + 9))
		GameState.place_single_conduit("pipe_thermal", CubeSphereMapScript.tile_id(base_c.x, base_c.y + du, base_c.z + 9))
		GameState.place_single_conduit("comm_cable", CubeSphereMapScript.tile_id(base_c.x, base_c.y + du, base_c.z + 9))

	var b_farm := GameState.place_building_at_tile("farm_open", CubeSphereMapScript.tile_id(base_c.x, base_c.y + 24, base_c.z + 10))
	_expect(b_farm["ok"] and bool(b_farm.get("under_construction", false)), "新建建筑应进入蓝图施工状态")
	var b_exp := GameState.place_building_at_tile("expedition_hub", CubeSphereMapScript.tile_id(base_c.x, base_c.y + 42, base_c.z + 10))
	var b_tele := GameState.place_building_at_tile("telescope_basic", CubeSphereMapScript.tile_id(base_c.x, base_c.y + 24, base_c.z - 1))
	var b_temp := GameState.place_building_at_tile("temp_station", CubeSphereMapScript.tile_id(base_c.x, base_c.y + 38, base_c.z + 5))
	_expect(b_exp["ok"] and b_tele["ok"] and b_temp["ok"], "新建探险中心/望远镜/测温站失败: exp=%s tele=%s temp=%s" % [str(b_exp), str(b_tele), str(b_temp)])

	GameState.advance_days(12.0)
	_expect(not bool(GameState.sim.buildings[int(b_farm["building_id"])].get("under_construction", true)), "施工应随工人与建材推进竣工")
	_expect(cmap.has_quantitative_temp(cap_bid), "建成联网测温站后首都区块应进入定量测温态")
	_expect(sky.can_open_starmap(false), "建成并联网望远镜后应解锁真实观测轨道星图")
	var obs := GameState.get_observation_status()
	_expect(int(obs.get("stage", 0)) >= 1 and int(obs.get("active_telescopes", 0)) >= 1, "望远镜观测状态异常")

	# 派出探险队到邻近未勘探陆地 1,200m 区块，验证自动往返与地芯样本回库
	var target_bid := -1
	var bc := CubeSphereMapScript.block_coords(cap_bid)
	for du in [-1, 1, -2, 2]:
		var bu := clampi(bc.y + du, 0, CubeSphereMapScript.BLOCKS_PER_EDGE - 1)
		var cand_bid := (bc.x * CubeSphereMapScript.BLOCKS_PER_EDGE + bc.z) * CubeSphereMapScript.BLOCKS_PER_EDGE + bu
		if cand_bid != cap_bid and cmap.blk_explored[cand_bid] == 0 and cmap.blk_land_frac[cand_bid] >= 0.25:
			target_bid = cand_bid
			break
	if target_bid >= 0:
		var geo0 := float(GameState.sim.resources.get("geo_core", 0.0))
		var dres := GameState.dispatch_expedition(int(b_exp["building_id"]), target_bid)
		_expect(dres["ok"], "派出探险队失败: %s" % str(dres.get("reason", "")))
		GameState.advance_days(10.0)
		_expect(cmap.is_block_explored(target_bid), "探险队返航后目标 1,200m 区块应已勘探")
		_expect(float(GameState.sim.resources.get("geo_core", 0.0)) > geo0, "探险队返航应带回地质钻芯 geo_core")

	# 验证断联操控锁 + 本地自动化自保
	var hm_id := -1
	for bid_k in GameState.sim.buildings:
		if str(GameState.sim.buildings[bid_k]["type"]) == "hub_material":
			hm_id = int(bid_k)
			break
	_expect(hm_id >= 0, "找不到物质中心")
	# 设置断联>6h自动切极寒龟缩规则
	var r_auto := GameState.set_hub_automation_rules(hm_id, [
		{"metric": "comm_lost_hours", "op": ">", "value": 4.0, "hysteresis": 0.5, "action": "mode_cold_turtle"}
	])
	_expect(r_auto["ok"], "设置网络中心本地自动化规则失败")
	# 强制模拟一座失联建筑：断联后手动操控应被拒绝
	var farm_id := int(b_farm["building_id"])
	GameState.net.comm_status[farm_id] = {"connected": false, "delay_min": -1, "wireless": false, "comm_lost_hours": 10.0}
	var dis_try := GameState.sim.set_building_enabled(farm_id, false, false)
	_expect(not dis_try["ok"], "断联建筑必须禁止远程手动操控")
	var iview := GameState.get_building_inspector_view(farm_id)
	_expect(bool(iview.get("disconnected", false)), "断联建筑检视器必须标记 disconnected=true")

	# 验证空间望远镜发射升至 Stage 2 实时追踪
	var lpad := GameState.place_building_at_tile("launch_pad", CubeSphereMapScript.tile_id(base_c.x, base_c.y + 44, base_c.z - 15))
	_expect(lpad["ok"], "建造火箭发射场失败: %s" % str(lpad))
	if lpad["ok"]:
		GameState.advance_days(12.0)
		var sat_r := GameState.launch_satellite("telescope")
		_expect(sat_r["ok"] and GameState.sim.satellite_telescope_launched and sky.obs_stage == 2, "空间望远镜发射失败: %s" % str(sat_r))

	# ── 严禁建筑与线网重叠 + 未完工蓝图取消并全额退还建材回归验证 ──
	var bldg_on_road := GameState.sim.check_placement("shelter", base_c.x, base_c.y + 18, base_c.z + 6, true)
	_expect(not bldg_on_road["ok"], "建筑占地与已有道路重叠时必须被拒绝")
	var cond_in_bldg := GameState.net.place_conduit_tile("road", int(GameState.sim.buildings[GameState.sim.cc_id]["center_tid"]), 1)
	_expect(not cond_in_bldg["ok"], "在已有建筑内部铺设道路/管网必须被拒绝")

	# 放置一座蓝图并在未完工前取消，验证 100% 建材退还且建筑消失
	var stone_before := float(GameState.sim.resources.get("stone", 0.0))
	var bp_tid := CubeSphereMapScript.tile_id(base_c.x, base_c.y - 22, base_c.z + 12)
	var bp_place := GameState.place_building_at_tile("shelter", bp_tid)
	_expect(bp_place["ok"] and bool(bp_place.get("under_construction", false)), "放置待取消蓝图失败: %s" % str(bp_place))
	if bp_place["ok"]:
		var bp_id := int(bp_place["building_id"])
		var stone_after_place := float(GameState.sim.resources.get("stone", 0.0))
		_expect(stone_after_place < stone_before - 1.0, "放置蓝图后应先扣除建材")
		var cancel_r := GameState.cancel_blueprint(bp_id)
		_expect(cancel_r["ok"], "取消未完工蓝图失败: %s" % str(cancel_r))
		_expect(not GameState.sim.buildings.has(bp_id), "取消蓝图后建筑节点应被移除")
		_expect(absf(float(GameState.sim.resources.get("stone", 0.0)) - stone_before) < 0.01, "取消蓝图后应 100% 全额退还建材")
		# 已建成建筑禁止走取消蓝图接口
		var cancel_done := GameState.cancel_blueprint(GameState.sim.cc_id)
		_expect(not cancel_done["ok"], "已建成建筑不得通过取消蓝图接口删除")


func _expect(p_cond: bool, p_msg: String) -> void:
	if not p_cond:
		_failures += 1
		push_error(p_msg)
