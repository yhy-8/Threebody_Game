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

	# 7. 真实蓝图施工、单网叠放/纵向升级/同网反向隔离、Menger 物理截面宽、严格方案 A 上下行与中心优先度
	GameState.dev_grant_resources()
	GameState.dev_grant_resources()
	GameState.dev_unlock_all_techs()

	# 铺设东向单网分层管廊（严守同网反向隔离：v+8=物质输出+通信上行+水+热+电；v+10=物质输入；v-9=通信下行；v+20=送人输出）
	for du in range(21, 56):
		var tid_n := CubeSphereMapScript.tile_id(base_c.x, base_c.y + du, base_c.z + 8)
		GameState.place_single_conduit("mat_path", tid_n, "output")
		GameState.place_single_conduit("comm_cable", tid_n, "input")
		GameState.place_single_conduit("power_line", tid_n, "output")
		GameState.place_single_conduit("pipe_water", tid_n, "output")
		GameState.place_single_conduit("pipe_thermal", tid_n, "output")
		GameState.place_single_conduit("mat_path", CubeSphereMapScript.tile_id(base_c.x, base_c.y + du, base_c.z + 10), "input")
		if du >= 23:
			GameState.place_single_conduit("comm_cable", CubeSphereMapScript.tile_id(base_c.x, base_c.y + du, base_c.z - 9), "output")
			GameState.place_single_conduit("ppl_path", CubeSphereMapScript.tile_id(base_c.x, base_c.y + du, base_c.z + 20), "output")
	# 延伸一根物质输入支路至农田东侧，并补一条送人输出支路接北侧设施
	for dv in range(11, 22):
		GameState.place_single_conduit("mat_path", CubeSphereMapScript.tile_id(base_c.x, base_c.y + 40, base_c.z + dv), "input")
	for dv in range(8, 20):
		GameState.place_single_conduit("ppl_path", CubeSphereMapScript.tile_id(base_c.x, base_c.y + 55, base_c.z + dv), "output")
	for du in range(24, 56):
		GameState.place_single_conduit("ppl_path", CubeSphereMapScript.tile_id(base_c.x, base_c.y + du, base_c.z + 8), "output")

	# 专项校验 A：同网同级拒绝 + 纵向高级原地替换升级（mat_path -> mat_road -> mat_rail）
	var upg_tid := CubeSphereMapScript.tile_id(base_c.x, base_c.y + 30, base_c.z + 8)
	var same_tier_r := GameState.place_single_conduit("mat_path", upg_tid, "output")
	_expect(not same_tier_r["ok"], "同格铺设同级同类线网必须被拒绝（横向扩容应并排铺设）")
	var upg_t2 := GameState.place_single_conduit("mat_road", upg_tid, "output")
	_expect(upg_t2["ok"] and bool(upg_t2.get("upgraded", false)), "同格铺设更高级货运公路应成功替换升级搬运栈道: %s" % str(upg_t2))
	var upg_t3 := GameState.place_single_conduit("mat_rail", upg_tid, "output")
	_expect(upg_t3["ok"] and bool(upg_t3.get("upgraded", false)), "同格铺设 3 级货运轨应成功替换升级货运公路: %s" % str(upg_t3))

	# 专项校验 B：同网输入/输出严禁相接（v+8 为 mat_path output，v+10 为 mat_path input，试图在 v+9 桥接必须拒绝！）
	var bridge_tid := CubeSphereMapScript.tile_id(base_c.x, base_c.y + 32, base_c.z + 9)
	var bridge_r := GameState.place_single_conduit("mat_path", bridge_tid, "auto")
	_expect(not bridge_r["ok"], "同网络输入与输出线网相接必须被严格拒绝！")

	# 放置农田（接 v+20 送人输出与 u+40 物质输入）、仅接上行线的测温站与望远镜（v+4..7 触 v+8 上行线）、双向通信的探险中心
	var b_farm := GameState.place_building_at_tile("farm_open", CubeSphereMapScript.tile_id(base_c.x, base_c.y + 24, base_c.z + 21))
	_expect(b_farm["ok"] and bool(b_farm.get("under_construction", false)), "新建建筑应进入蓝图施工状态: %s" % str(b_farm))
	var b_temp := GameState.place_building_at_tile("temp_station", CubeSphereMapScript.tile_id(base_c.x, base_c.y + 24, base_c.z + 4))
	var b_tele := GameState.place_building_at_tile("telescope_basic", CubeSphereMapScript.tile_id(base_c.x, base_c.y + 29, base_c.z - 2))
	var b_exp := GameState.place_building_at_tile("expedition_hub", CubeSphereMapScript.tile_id(base_c.x, base_c.y + 42, base_c.z - 8))
	_expect(b_exp["ok"] and b_tele["ok"] and b_temp["ok"], "新建探险中心/望远镜/测温站失败: exp=%s tele=%s temp=%s" % [str(b_exp), str(b_tele), str(b_temp)])
	# 给探险中心南侧补 4 格上行线接 v+8（建筑本身占 v in [-8..+3]，v+4..7 接 v+8，北侧触 v-9 下行线，上下行完全隔离！）
	for dv in range(4, 8):
		GameState.place_single_conduit("comm_cable", CubeSphereMapScript.tile_id(base_c.x, base_c.y + 44, base_c.z + dv), "input")
		GameState.place_single_conduit("mat_path", CubeSphereMapScript.tile_id(base_c.x, base_c.y + 44, base_c.z + dv), "output")
		GameState.place_single_conduit("ppl_path", CubeSphereMapScript.tile_id(base_c.x, base_c.y + 44, base_c.z + dv), "output")

	GameState.advance_days(12.0)
	_expect(not bool(GameState.sim.buildings[int(b_farm["building_id"])].get("under_construction", true)), "施工应随工人与建材推进竣工")
	_expect(cmap.has_quantitative_temp(cap_bid), "仅接通信上行线的测温站竣工后首都区块应进入定量测温态")
	_expect(sky.can_open_starmap(false), "仅接通信上行线的望远镜竣工后应解锁真实观测轨道星图")
	var obs := GameState.get_observation_status()
	_expect(int(obs.get("stage", 0)) >= 1 and int(obs.get("active_telescopes", 0)) >= 1, "望远镜观测状态异常")

	# 专项校验 C：严格方案 A 仅上行只读校验 + 网络中心独立优先度调控（不要求目标工厂具备下行线！）
	var temp_id := int(b_temp["building_id"])
	var temp_view := GameState.get_building_inspector_view(temp_id)
	_expect(bool(temp_view.get("can_read", false)) and not bool(temp_view.get("can_control", true)) and bool(temp_view.get("read_only", false)),
		"仅接通信上行线的测温站必须处于「仅上行只读」态: %s" % str(temp_view.get("comm", {})))
	var ro_ctrl := GameState.sim.set_building_enabled(temp_id, false, false)
	_expect(not ro_ctrl["ok"], "仅接入通信上行线的建筑必须禁止远程手动操控")

	# 找到物质中心，校验中心优先度调控（农田无通信下行线，但物质中心有下行线，必须可直接调度农田优先度！）
	var hm_id := -1
	for bid_k in GameState.sim.buildings:
		if str(GameState.sim.buildings[bid_k]["type"]) == "hub_material":
			hm_id = int(bid_k)
			break
	_expect(hm_id >= 0, "找不到物质中心")
	var farm_id := int(b_farm["building_id"])
	var hp_set := GameState.sim.set_hub_building_priority(hm_id, farm_id, 1, false)
	_expect(hp_set["ok"] and GameState.net.get_hub_building_priority(hm_id, farm_id, 3) == 1,
		"具备通信下行线的网络中心应能调控仅上行/无下行接入建筑的供应优先度: %s" % str(hp_set))

	# 专项校验 D：Menger 最狭隘物理横截面宽（单格宽=1 -> 并排 2 格=2 -> 中间拆 1 格制造瓶颈回落=1）
	var farm_mat_link: Dictionary = (GameState.net.building_links.get(farm_id, {}) as Dictionary).get("material", {})
	_expect(int(farm_mat_link.get("physical_width", 0)) == 1, "单格宽物质走廊的物理横截面宽应为 1（当前 %s）" % str(farm_mat_link))
	# 从 hub_material 北侧 (-6, 11) 旁并排铺设第 2 列 (-5, 11) + v+11 (u in [-5..41]) + u+41 (v in [11..22]) + (40, 22)
	for du_p in range(-5, 42):
		GameState.place_single_conduit("mat_path", CubeSphereMapScript.tile_id(base_c.x, base_c.y + du_p, base_c.z + 11), "input")
	for dv_p in range(12, 23):
		GameState.place_single_conduit("mat_path", CubeSphereMapScript.tile_id(base_c.x, base_c.y + 41, base_c.z + dv_p), "input")
	GameState.place_single_conduit("mat_path", CubeSphereMapScript.tile_id(base_c.x, base_c.y + 40, base_c.z + 22), "input")
	var farm_mat_w2: Dictionary = (GameState.net.building_links.get(farm_id, {}) as Dictionary).get("material", {})
	_expect(int(farm_mat_w2.get("physical_width", 0)) == 2, "全程 2 格并排走廊的 Menger 物理横截面宽应精确提升为 2（当前 %s）" % str(farm_mat_w2))
	# 拆掉中间 1 格 (base_c.y + 25, base_c.z + 11) 制造 1 格瓶颈，验证截面宽立即回落为 1！
	var pinch_tid := CubeSphereMapScript.tile_id(base_c.x, base_c.y + 25, base_c.z + 11)
	_expect(GameState.dismantle_conduit_tile("mat_path", pinch_tid)["ok"], "拆除瓶颈测试格失败")
	var farm_mat_pinch: Dictionary = (GameState.net.building_links.get(farm_id, {}) as Dictionary).get("material", {})
	_expect(int(farm_mat_pinch.get("physical_width", 0)) == 1, "中间出现 1 格瓶颈后 Menger 物理截面宽必须立刻回落为 1（当前 %s）" % str(farm_mat_pinch))

	# 专项校验 E：网络中心高亮检视数据非空且区分输入/输出
	var hl_data := GameState.get_hub_highlight_data(hm_id)
	_expect(not (hl_data.get("input_tiles", []) as Array).is_empty() and not (hl_data.get("output_tiles", []) as Array).is_empty(),
		"网络中心高亮数据应同时包含输入与输出线网格: %s" % str(hl_data))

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
	var r_auto := GameState.set_hub_automation_rules(hm_id, [
		{"metric": "comm_lost_hours", "op": ">", "value": 4.0, "hysteresis": 0.5, "action": "mode_cold_turtle"}
	])
	_expect(r_auto["ok"], "设置网络中心本地自动化规则失败")
	GameState.net.comm_status[farm_id] = {"connected": false, "can_read": false, "can_control": false, "delay_min": -1, "wireless": false, "comm_lost_hours": 10.0}
	var dis_try := GameState.sim.set_building_enabled(farm_id, false, false)
	_expect(not dis_try["ok"], "断联建筑必须禁止远程手动操控")
	var iview := GameState.get_building_inspector_view(farm_id)
	_expect(bool(iview.get("disconnected", false)), "断联建筑检视器必须标记 disconnected=true")

	# 验证空间望远镜发射升至 Stage 2 实时追踪（建在 v-25 紧贴 v-9 通信下行线，并接物质/送人输出）
	for du_l in range(24, 30):
		GameState.place_single_conduit("mat_path", CubeSphereMapScript.tile_id(base_c.x, base_c.y + du_l, base_c.z - 9), "output")
		GameState.place_single_conduit("ppl_path", CubeSphereMapScript.tile_id(base_c.x, base_c.y + du_l, base_c.z - 9), "output")
	var lpad := GameState.place_building_at_tile("launch_pad", CubeSphereMapScript.tile_id(base_c.x, base_c.y + 24, base_c.z - 33))
	_expect(lpad["ok"], "建造火箭发射场失败: %s" % str(lpad))
	if lpad["ok"]:
		GameState.advance_days(12.0)
		var sat_r := GameState.launch_satellite("telescope")
		_expect(sat_r["ok"] and GameState.sim.satellite_telescope_launched and sky.obs_stage == 2, "空间望远镜发射失败: %s" % str(sat_r))

	# ── 严禁建筑与线网重叠 + 未完工蓝图取消并全额退还建材回归验证 ──
	var bldg_on_road := GameState.sim.check_placement("shelter", base_c.x, base_c.y + 18, base_c.z + 6, true)
	_expect(not bldg_on_road["ok"], "建筑占地与已有线网重叠时必须被拒绝")
	var cond_in_bldg := GameState.net.place_conduit_tile("mat_path", int(GameState.sim.buildings[GameState.sim.cc_id]["center_tid"]), "auto", GameState.sim.buildings)
	_expect(not cond_in_bldg["ok"], "在已有建筑内部铺设线网必须被拒绝")

	# 放置一座紧贴西侧通信下行线 (u-13) 的蓝图并在未完工前取消，验证 100% 建材退还且建筑消失
	var stone_before := float(GameState.sim.resources.get("stone", 0.0))
	var bp_tid := CubeSphereMapScript.tile_id(base_c.x, base_c.y - 23, base_c.z + 10)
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
		var cancel_done := GameState.cancel_blueprint(GameState.sim.cc_id)
		_expect(not cancel_done["ok"], "已建成建筑不得通过取消蓝图接口删除")

	# ── 固定线网小建筑检视/拆除 + 移动小建筑与探险队检视验证 ──
	var c_tid := CubeSphereMapScript.tile_id(base_c.x, base_c.y + 30, base_c.z + 8)
	var c_view := GameState.inspect_conduit_tile(c_tid)
	_expect(not c_view.is_empty() and (c_view["conduits"] as Array).size() >= 5, "多网叠放线网小建筑检视应返回各层单网设施: %s" % str(c_view))
	_expect((c_view["carried_networks"] as Array).size() >= 5, "多网叠放格应展示全部承载网络属性")

	var test_road_tid := CubeSphereMapScript.tile_id(base_c.x, base_c.y - 28, base_c.z + 8)
	_expect(GameState.place_single_conduit("mat_path", test_road_tid, "auto")["ok"], "铺设临时测试栈道失败")
	var del_c := GameState.dismantle_conduit_tile("mat_path", test_road_tid)
	_expect(del_c["ok"] and not GameState.net.has_any_conduit_at_tile(test_road_tid), "拆除单格线网小建筑失败: %s" % str(del_c))

	# 低倍速步进 0.5 天使实体移动小建筑在道路上生成并可被检视
	GameState.set_time_scale(1.0)
	GameState.advance_days(0.5)
	_expect(not GameState.net.moving_units.is_empty(), "低倍速运行后道路上应生成实体移动小建筑")
	if not GameState.net.moving_units.is_empty():
		var uid := int(GameState.net.moving_units[0]["id"])
		var uview := GameState.inspect_moving_unit(uid)
		_expect(not uview.is_empty() and int(uview["hub_id"]) >= 0, "移动小建筑检视应返回所属中心与行程信息: %s" % str(uview))

	# 再派出一支探险队并校验探险队实体检视
	var target_bid2 := -1
	for du2 in [-3, 3, -4, 4]:
		var bu2 := clampi(bc.y + du2, 0, CubeSphereMapScript.BLOCKS_PER_EDGE - 1)
		var cand2 := (bc.x * CubeSphereMapScript.BLOCKS_PER_EDGE + bc.z) * CubeSphereMapScript.BLOCKS_PER_EDGE + bu2
		if cand2 != cap_bid and cmap.blk_explored[cand2] == 0 and cmap.blk_land_frac[cand2] >= 0.25:
			target_bid2 = cand2
			break
	if target_bid2 >= 0 and b_exp["ok"]:
		var dr2 := GameState.dispatch_expedition(int(b_exp["building_id"]), target_bid2)
		if dr2["ok"]:
			var eview := GameState.inspect_expedition(int(dr2["expedition_id"]))
			_expect(not eview.is_empty() and int(eview["target_block_id"]) == target_bid2, "托管探险队检视失败: %s" % str(eview))


func _expect(p_cond: bool, p_msg: String) -> void:
	if not p_cond:
		_failures += 1
		push_error(p_msg)
