extends Node
## v2.0 零作弊前中期完整游玩体验与数值平衡验证脚本：
## 严禁调用 dev_grant_resources / dev_unlock_all_techs / developer_mode！
## 从冷启动出发，沿真实工业与实证科研顺序走完 L0 → L1 → L2 → L3 → L4：
##   L0 冷启动 → 采石/铁/燃料/农田/集雨冷凝/混凝土/炼钢/探险中心/勘探工坊 → 真实等待施工竣工 →
##   派出探险队获取 geo_core → 合成 sci_survey → 解锁 thermometry_survey & civil_engineering →
##   建硅砂矿/玻璃窑/测温站(激活L1定量测温)、铜矿/铜线/机械构件/人口培育/力学实验室 →
##   解锁 optical_astronomy & hydraulics(1阶自动化) → 建光学工坊与望远镜(解锁真实星图并产出 astro_log) →
##   解锁 electrification → 建电网/热电联产/高纯硅/电路板/辐射站/化工/热泵/热工实验室/光学电磁院 →
##   解锁 thermodynamics & wireless_automation(2阶自动化) → 建调温中心/冷却塔 →
##   验证失联中心阻断远程操控并由 Stage-2 本地自动化自主切入极寒龟缩。

const CubeSphereMapScript = preload("res://scripts/sim/cube_sphere_map.gd")

var _failures: int = 0
var _base_f: int = 0
var _base_u: int = 0
var _base_v: int = 0
var _hub_pwr_id: int = -1


func _ready() -> void:
	_run()
	if _failures == 0:
		print("PLAYTHROUGH_VERIFY_OK")
	GameState.reset()
	get_tree().quit(_failures)


func _run() -> void:
	_expect(GameState.new_game("__playthrough_v2", {}, {"seed": 202612, "skip_validation": true}), "新建零作弊验证宇宙失败")
	_expect(not GameState.developer_mode, "严禁开启开发者模式！")
	var cands := GameState.get_start_candidates()
	_expect(not cands.is_empty(), "无开局候选区")
	_expect(GameState.found_civilization(cands[0])["ok"], "确立发源地失败")

	var bc0 := CubeSphereMapScript.id_to_tile(cands[0])
	_base_f = bc0.x
	_base_u = bc0.y
	_base_v = bc0.z

	# 校验开局前：星图必须锁定、首都尚无定量测温
	_expect(not GameState.can_open_starmap(), "开局无望远镜时必须锁定轨道星图")
	var cap_bid := CubeSphereMapScript.block_id_of(_base_f, _base_u, _base_v)
	_expect(not GameState.planet.has_quantitative_temp(cap_bid), "开局未建测温站时首都不得有定量温度")

	# 铺设网格状工业街区主干道
	_build_industrial_grid(["road"])

	# ── 阶段 1 (L0 → L1)：起手矿场/双农田/集雨冷凝/居所/混凝土/炼钢/探险中心/勘探工坊 ──
	var b_quarry := _build_along_artery("quarry_stone", true)
	var b_farm1 := _build_along_artery("farm_open", true)
	var b_farm1b := _build_along_artery("farm_open", false)
	var b_rain1 := _build_along_artery("rain_collector", false)
	var b_rain2 := _build_along_artery("rain_collector", true)
	var b_sh1 := _build_along_artery("shelter", false)
	var b_iron := _build_on_subcell_ore("mine_iron", CubeSphereMapScript.DEP_IRON)
	var b_fuel := _build_on_subcell_ore("mine_fuel", CubeSphereMapScript.DEP_FUEL)
	_expect(b_quarry > 0 and b_farm1 > 0 and b_farm1b > 0 and b_rain1 > 0 and b_rain2 > 0 and b_sh1 > 0, "起手基础生存设施建造失败")
	_expect(b_iron > 0 and b_fuel > 0, "在首都 3×3 矿藏子格建造铁/燃料矿井失败")

	var b_conc := _build_along_artery("concrete_mixer", true)
	var b_steel := _build_along_artery("steel_smelter", false)
	var b_exp := _build_along_artery("expedition_hub", true)
	var b_lab_s := _build_along_artery("lab_survey", false)
	_expect(b_conc > 0 and b_steel > 0 and b_exp > 0 and b_lab_s > 0, "加工厂/探险中心/勘探工坊建造失败")

	_step_and_log(14.0, "L0起手基建竣工与人口增长")
	_expect(not bool(GameState.sim.buildings[b_farm1].get("under_construction", true)), "农田应已施工竣工")

	# 派出 4 支探险队勘探附近 1,200m 区块，零作弊采集 geo_core！
	var dispatched := _dispatch_nearby_expeditions(b_exp, 4)
	_expect(dispatched >= 3, "未能从探险中心派出足够探险队（仅 %d）" % dispatched)
	_step_and_log(16.0, "首批探险队返航并合成测绘地质卷")

	var u_t1 := GameState.unlock_tech("thermometry_survey")
	_expect(u_t1["ok"], "零作弊解锁 thermometry_survey 失败: %s" % str(u_t1.get("reason", "")))
	_dispatch_nearby_expeditions(b_exp, 4)
	_step_and_log(16.0, "二批探险采集以解锁土木工程")
	var u_t2 := GameState.unlock_tech("civil_engineering")
	_expect(u_t2["ok"], "零作弊解锁 civil_engineering 失败: %s" % str(u_t2.get("reason", "")))

	# ── 阶段 2 (L1 → L2)：硅砂/玻璃/测温站 + 铜/铜线/机械/培育/力学实验室 ──
	var b_farm2 := _build_along_artery("farm_open", true)
	var b_farm2b := _build_along_artery("farm_open", false)
	var b_sh2 := _build_along_artery("shelter", false)
	var b_silica := _build_on_subcell_ore("mine_silica", CubeSphereMapScript.DEP_SILICA)
	var b_copper := _build_on_subcell_ore("mine_copper", CubeSphereMapScript.DEP_COPPER)
	var b_glass := _build_along_artery("glass_kiln", true)
	var b_cop_mill := _build_along_artery("copper_mill", false)
	var b_mech := _build_along_artery("mech_factory", true)
	var b_nursery := _build_along_artery("nursery", false)
	var b_lab_m := _build_along_artery("lab_mech", true)
	_expect(b_farm2 > 0 and b_sh2 > 0 and b_silica > 0 and b_copper > 0 and b_glass > 0 and b_cop_mill > 0 and b_mech > 0 and b_nursery > 0 and b_lab_m > 0, "L1-L2 工业加工链与力学实验室建造失败")

	_dispatch_nearby_expeditions(b_exp, 4)
	_step_and_log(14.0, "玻璃与机械构件起产")

	# 建测温监测站（需光学玻璃 4t）→ 激活 L1 定量温度
	var b_temp := _build_along_artery("temp_station", false)
	_expect(b_temp > 0, "建造测温监测站失败")
	_step_and_log(18.0, "测温站竣工+积累力学卷")
	_expect(GameState.planet.has_quantitative_temp(cap_bid), "测温站竣工后首都区块应激活定量测温")

	var u_hyd := GameState.unlock_tech("hydraulics")
	_expect(u_hyd["ok"], "零作弊解锁 hydraulics 失败: %s" % str(u_hyd.get("reason", "")))
	_expect(GameState.sim.get_automation_stage() >= 1, "解锁水利自动化后应达 Stage 1")

	var u_opt := GameState.unlock_tech("optical_astronomy")
	_expect(u_opt["ok"], "零作弊解锁 optical_astronomy 失败: %s" % str(u_opt.get("reason", "")))

	# ── 阶段 3 (L2 → L3)：光学工坊 → 望远镜解锁星图 + 水网/化工 + 电气化 → 供电 → 热泵/热工/电子/辐射站 ──
	var b_optw := _build_along_artery("optics_workshop", true)
	var b_hw := _build_along_artery("hub_water", false)
	var b_chem := _build_along_artery("chem_plant", true)
	var b_sh3 := _build_along_artery("shelter", true)
	var b_farm3 := _build_along_artery("farm_open", true)
	var b_farm3b := _build_along_artery("farm_open", false)
	var b_rain3 := _build_along_artery("rain_collector", false)
	_expect(b_optw > 0 and b_hw > 0 and b_chem > 0 and b_sh3 > 0 and b_farm3 > 0 and b_farm3b > 0 and b_rain3 > 0, "光学工坊/水网中心/化工厂建造失败")
	_build_industrial_grid(["pipe_water"])
	_dispatch_nearby_expeditions(b_exp, 4)
	_step_and_log(18.0, "精密光学组件与化工起产")

	# 升级首都通信中心以承载不断扩张的工业区与望远镜/辐射监测站接入容量！
	for bid_k in GameState.sim.buildings:
		if str(GameState.sim.buildings[bid_k]["type"]) == "hub_comm":
			GameState.upgrade_building(int(bid_k))
			GameState.upgrade_building(int(bid_k))
			GameState.upgrade_building(int(bid_k))
			break
	# 建造光学望远镜 → 验证星图从锁定变为解锁并采集 astro_log！
	var b_tele := _build_along_artery("telescope_basic", false)
	_expect(b_tele > 0, "光学望远镜建造失败")
	_step_and_log(16.0, "光学望远镜锁定真实星图+采集天象记录")
	_expect(GameState.can_open_starmap(), "望远镜联网后必须解锁轨道星图")
	_expect(float(GameState.sim.resources.get("astro_log", 0.0)) > 0.5, "望远镜应实测产出天象记录 astro_log")

	# 解锁电气化 (electrification)，先立电网与热电联产，再建吃电的热泵厂/热工实验室/高纯硅/电路板
	var u_elec := GameState.unlock_tech("electrification")
	_expect(u_elec["ok"], "零作弊解锁 electrification 失败: %s" % str(u_elec.get("reason", "")))

	# 补建首都第 2 座燃料矿井（首都 3×3 有 2 个燃料子格），保证多座热电联产燃料充沛！
	var b_fuel2 := _build_on_subcell_ore("mine_fuel", CubeSphereMapScript.DEP_FUEL, 1)
	_hub_pwr_id = _build_along_artery("hub_power", false)
	var b_chp1 := _build_along_artery("coal_chp", true)
	var b_chp2 := _build_along_artery("coal_chp", false)
	var b_silfab := _build_along_artery("silicon_fab", false)
	var b_tuf := _build_along_artery("thermal_unit_factory", true)
	var b_sh4 := _build_along_artery("shelter", true)
	var b_farm4 := _build_along_artery("farm_open", true)
	var b_farm5 := _build_along_artery("farm_open", false)
	var b_rain4 := _build_along_artery("rain_collector", false)
	_expect(_hub_pwr_id > 0 and b_chp1 > 0 and b_chp2 > 0 and b_fuel2 > 0 and b_silfab > 0 and b_tuf > 0 and b_sh4 > 0, "电网中心/热电联产/双燃料矿/高纯硅/热泵厂建造失败")
	_build_industrial_grid(["power_line", "comm_cable"])
	_step_and_log(16.0, "热电联产供电与高纯硅片/热泵机组起产")

	var b_sol1 := _build_along_artery("solar_array", true)
	var b_efab := _build_along_artery("electronics_fab", false)
	var b_lab_t := _build_along_artery("lab_thermo", true)
	_expect(b_sol1 > 0 and b_efab > 0 and b_lab_t > 0, "光伏阵列/电路板厂/热工实验室建造失败")
	_step_and_log(18.0, "电路板与热力学卷积累")

	var b_rad := _build_along_artery("rad_station", false)
	var b_lab_e := _build_along_artery("lab_elec", true)
	_expect(b_rad > 0 and b_lab_e > 0, "辐射监测站或光学电磁院建造失败")
	_step_and_log(28.0, "辐射站激活L2监测+热力与电磁卷积累")
	_expect(GameState.planet.has_quantitative_rad(cap_bid), "辐射站竣工后首都应激活定量辐射监测")

	# 解锁热力学 (thermodynamics) 并建调温中心/冷却塔/人工光源温室（抵抗低温低光）
	var u_thm := GameState.unlock_tech("thermodynamics")
	_expect(u_thm["ok"], "零作弊解锁 thermodynamics 失败: %s" % str(u_thm.get("reason", "")))
	var b_shf := _build_along_artery("shield_factory", true)
	var b_hthm := _build_along_artery("hub_thermal", false)
	var b_cool := _build_along_artery("cooling_tower", true)
	_expect(b_shf > 0 and b_hthm > 0 and b_cool > 0, "保温板厂/调温网中心/蒸发冷却塔建造失败")
	_build_industrial_grid(["pipe_thermal"])
	_step_and_log(14.0, "保温屏蔽板起产与调温网投运")
	var b_gled := _build_along_artery("greenhouse_led", true)
	_expect(b_gled > 0, "人工光源温室建造失败")
	_step_and_log(20.0, "人工光源温室稳产与电磁研究卷达标")

	var u_wire := GameState.unlock_tech("wireless_automation")
	_expect(u_wire["ok"], "零作弊解锁 wireless_automation 失败: %s" % str(u_wire.get("reason", "")))
	_expect(GameState.sim.get_automation_stage() >= 2, "解锁无线与自动化后应达 Stage 2")

	# ── 阶段 4：验证断联中心阻断远程操控并由 Stage-2 本地自动化自主切入极寒龟缩 ──
	var r_rule := GameState.set_hub_automation_rules(_hub_pwr_id, [
		{"metric": "comm_lost_hours", "op": ">", "value": 4.0, "hysteresis": 0.5, "action": "mode_cold_turtle"}
	])
	_expect(r_rule["ok"], "配置电网中心 Stage-2 断联自动化规则失败")
	GameState.net.comm_status[_hub_pwr_id] = {"connected": false, "delay_min": -1, "wireless": false, "comm_lost_hours": 12.0}
	var manual_blocked := GameState.set_building_enabled(_hub_pwr_id, false)
	_expect(not manual_blocked["ok"], "失联中心必须阻断远程手动操控")
	GameState.net.evaluate_hub_automation(0.25, GameState.sim.get_automation_stage(), GameState.sim.buildings, GameState.sim.resources)
	_expect(str(GameState.net.hub_states[_hub_pwr_id].get("active_mode", "")) == "cold_turtle", "断联超 4h 后本地自动化应自主切换为极寒龟缩模式")

	_expect(not GameState.is_game_over(), "零作弊完整游玩流程触发了意外 GameOver: %s" % GameState.get_game_over_reason())
	_expect(GameState.sim.get_current_alive() >= 100, "文明中后期存活人口过低: %d" % GameState.sim.get_current_alive())
	print("PLAYTHROUGH_SUMMARY day=%.1f alive=%d buildings=%d techs=%d/%d food=%.0f water=%.0f steel=%.0f" % [
		GameState.game_time, GameState.sim.get_current_alive(), GameState.sim.buildings.size(),
		GameState.sim.unlocked_techs.size(), GameState.data.tech_order.size(),
		float(GameState.sim.resources.get("food", 0.0)),
		float(GameState.sim.resources.get("water", 0.0)),
		float(GameState.sim.resources.get("steel", 0.0)),
	])


func _build_industrial_grid(p_conduits: Array) -> void:
	for dv in range(-80, 90):
		var stid := CubeSphereMapScript.tile_id(_base_f, _base_u + 10, _base_v + dv)
		for cid_v in p_conduits:
			GameState.net.place_conduit_tile(str(cid_v), stid, 1)
	for row_v in [9, 36, -24, 64, -56]:
		for du in range(-90, 120):
			var tid := CubeSphereMapScript.tile_id(_base_f, _base_u + du, _base_v + row_v)
			for cid_v in p_conduits:
				GameState.net.place_conduit_tile(str(cid_v), tid, 1)
	GameState.net.recompute_topology(GameState.sim.buildings)


func _build_along_artery(p_type: String, p_north: bool) -> int:
	var def := GameState.data.get_building(p_type)
	var sz := int(def.get("size", 8))
	var last_reason := ""
	var rows := [9, 36, -24, 64, -56]
	for row_v in rows:
		for du in range(-84, 108, 4):
			var north_off: int = 3 if (row_v == 9 and du + sz > -14 and du < 24) else 1
			var v_off: int = (row_v + north_off) if p_north else (row_v - sz)
			var u := _base_u + du
			var v := _base_v + v_off
			var tid := CubeSphereMapScript.tile_id(_base_f, u, v)
			var r := GameState.place_building_at_tile(p_type, tid)
			if r["ok"]:
				return int(r["building_id"])
			last_reason = str(r.get("reason", ""))
	push_error("无法沿工业街区建造 %s（原因：%s；需 %s）" % [p_type, last_reason, GameState.data.format_cost(def.get("cost", {}))])
	return -1


func _build_on_subcell_ore(p_type: String, p_dep_kind: int, p_skip: int = 0) -> int:
	var cap_bid := CubeSphereMapScript.block_id_of(_base_f, _base_u, _base_v)
	var bc := CubeSphereMapScript.block_coords(cap_bid)
	var grid := GameState.planet.get_block_mineral_grid(cap_bid)
	var seen := 0
	for sc_v in grid:
		var sc: Dictionary = sc_v
		if int(sc["kind"]) != p_dep_kind:
			continue
		if seen < p_skip:
			seen += 1
			continue
		var su := int(sc["su"])
		var sv := int(sc["sv"])
		var u0 := bc.y * CubeSphereMapScript.BLOCK_SIZE + su * CubeSphereMapScript.SUBCELL_SIZE + 80
		var v0 := bc.z * CubeSphereMapScript.BLOCK_SIZE + sv * CubeSphereMapScript.SUBCELL_SIZE + 80
		var goal_u := u0 - 1
		var goal_v := v0
		var cur_u := _base_u + 10
		var cur_v := _base_v + 9
		while cur_u != goal_u:
			var ptid := CubeSphereMapScript.tile_id(_base_f, cur_u, cur_v)
			if GameState.sim.find_building_at_tile(ptid) < 0:
				GameState.net.place_conduit_tile("road", ptid, 1)
			cur_u += 1 if cur_u < goal_u else -1
		while cur_v != goal_v:
			var ptid := CubeSphereMapScript.tile_id(_base_f, cur_u, cur_v)
			if GameState.sim.find_building_at_tile(ptid) < 0:
				GameState.net.place_conduit_tile("road", ptid, 1)
			cur_v += 1 if cur_v < goal_v else -1
		GameState.net.place_conduit_tile("road", CubeSphereMapScript.tile_id(_base_f, goal_u, goal_v), 1)
		GameState.net.recompute_topology(GameState.sim.buildings)
		var r := GameState.place_building_at_tile(p_type, CubeSphereMapScript.tile_id(_base_f, u0, v0))
		if r["ok"]:
			return int(r["building_id"])
	return -1


func _dispatch_nearby_expeditions(p_hub_id: int, p_count: int) -> int:
	var cap_bid := CubeSphereMapScript.block_id_of(_base_f, _base_u, _base_v)
	var bc := CubeSphereMapScript.block_coords(cap_bid)
	var sent := 0
	for dv in range(-4, 5):
		for du in range(-4, 5):
			if sent >= p_count:
				return sent
			var bu := bc.y + du
			var bv := bc.z + dv
			if bu < 0 or bu >= CubeSphereMapScript.BLOCKS_PER_EDGE or bv < 0 or bv >= CubeSphereMapScript.BLOCKS_PER_EDGE:
				continue
			var tbid := (bc.x * CubeSphereMapScript.BLOCKS_PER_EDGE + bv) * CubeSphereMapScript.BLOCKS_PER_EDGE + bu
			if tbid == cap_bid or GameState.planet.blk_explored[tbid] != 0 or GameState.planet.blk_land_frac[tbid] < 0.25:
				continue
			var r := GameState.dispatch_expedition(p_hub_id, tbid)
			if r["ok"]:
				sent += 1
	return sent


func _step_and_log(p_days: float, p_label: String) -> void:
	GameState.advance_days(p_days)
	print("[Day %5.1f] %s | alive=%d food=%.0f wtr=%.0f stn=%.0f stl=%.0f cop=%.0f gls=%.0f | geo=%.0f ast=%.0f | sv=%.0f mc=%.0f th=%.0f el=%.0f" % [
		GameState.game_time, p_label, GameState.sim.get_current_alive(),
		float(GameState.sim.resources.get("food", 0.0)),
		float(GameState.sim.resources.get("water", 0.0)),
		float(GameState.sim.resources.get("stone", 0.0)),
		float(GameState.sim.resources.get("steel", 0.0)),
		float(GameState.sim.resources.get("copper_wire", 0.0)),
		float(GameState.sim.resources.get("glass", 0.0)),
		float(GameState.sim.resources.get("geo_core", 0.0)),
		float(GameState.sim.resources.get("astro_log", 0.0)),
		float(GameState.sim.resources.get("sci_survey", 0.0)),
		float(GameState.sim.resources.get("sci_mech", 0.0)),
		float(GameState.sim.resources.get("sci_thermo", 0.0)),
		float(GameState.sim.resources.get("sci_elec", 0.0)),
	])


func _expect(p_cond: bool, p_msg: String) -> void:
	if not p_cond:
		_failures += 1
		push_error(p_msg)
