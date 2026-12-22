extends Node
## Core Design v3 核心模拟与 20 条闭环兜底全量无头单元测试

var _failed: int = 0
var _passed: int = 0


func _assert(p_cond: bool, p_msg: String) -> void:
	if p_cond:
		_passed += 1
	else:
		_failed += 1
		push_error("[FAIL] " + p_msg)
		print("[FAIL] " + p_msg)


func _ready() -> void:
	print("=== Core Design v3 Core Simulation & Closed-Loop Verification ===")
	_test_data_layer()
	_test_planet_and_sky()
	_test_cold_start_and_pop_conservation()
	_test_undirected_utilities_and_startup_protection()
	_test_thermal_cooling_and_stress_salvage()
	_test_dehydration_breathing_and_cc()
	_test_multi_region_trunks_links_and_automation()
	_test_expeditions_ruins_and_long_river()

	print("=== RESULT: passed=%d failed=%d ===" % [_passed, _failed])
	get_tree().quit(0 if _failed == 0 else 1)


func _test_data_layer() -> void:
	var d := GameData.new()
	_assert(d.load_all(), "GameData v3 load_all zero errors: %s" % str(d.errors))
	_assert(d.resources.size() == 35, "35 resources (2 flows + 32 items + dry_body)")
	_assert(d.buildings.size() >= 70, "70+ v3 buildings loaded")
	_assert(d.techs.size() == 15, "15 acyclic DAG tech nodes")
	_assert(d.is_resource_durable("steel") and not d.is_resource_durable("food"), "Durability classification correct")


func _test_planet_and_sky() -> void:
	GameState.new_game("V3CoreTest", 20260301, "standard", true)
	var m := GameState.planet
	var s := GameState.sky
	_assert(m.TOTAL_BLOCKS == 21600, "21,600 climate blocks")
	_assert(CubeSphereMap.qualitative_temp_band_id(-40.0) == 0 and CubeSphereMap.qualitative_temp_band_id(20.0) == 3 and CubeSphereMap.qualitative_temp_band_id(72.0) == 6, "7-band qualitative temperature mapping")
	_assert(s.ENSEMBLE_COUNT == 8, "8-track ensemble forecast")
	_assert(not s.can_open_starmap(), "Stage 0 naked-eye locks 3D starmap")
	_assert(not s.get_naked_eye_sky_report().is_empty(), "Stage 0 generates qualitative naked-eye sky report")
	_assert(SkyModel.is_radio_blackout(18.0) and not SkyModel.is_radio_blackout(4.0), "EM-spectrum radio blackout check")
	var cands := GameState.get_start_candidates(3)
	_assert(cands.size() >= 1, "Found valid river+ore capital spawn candidates")
	var b0 := CubeSphereMap.block_id_of_tid(cands[0])
	var nb := m.blk_neighbors[b0 * 4]
	var path := m.find_block_path(b0, nb, true)
	_assert(path.size() == 2, "Spherical climate-block A* pathfinder works")


func _test_cold_start_and_pop_conservation() -> void:
	var cands := GameState.get_start_candidates(3)
	var res := GameState.found_civilization(cands[0], "测试第一纪")
	_assert(bool(res["ok"]), "Capital founded cleanly")
	var sim := GameState.sim
	_assert(sim.get_total_alive_pop() + sim.get_total_deaths() == sim.historical_total_pop, "Exact population conservation at founding")
	GameState.advance_days(3.0)
	_assert(sim.get_total_alive_pop() + sim.get_total_deaths() == sim.historical_total_pop, "Exact population conservation after 3 days")


func _test_undirected_utilities_and_startup_protection() -> void:
	var cap_rid := GameState.reg_mgr.capital_region_id
	var cap := GameState.reg_mgr.get_capital()
	var c := CubeSphereMap.id_to_tile(int(cap["center_tid"]))
	GameState.sim.instant_build_mode = true
	# 给足资源并解锁至 L2a 电力与电报
	GameState.set_developer_mode(true)
	GameState.dev_grant_resources(cap_rid, 500.0)
	GameState.sim.unlock_tech_direct("l1a_survey_metallurgy", 3.0)
	GameState.sim.unlock_tech_direct("l1b_hydraulics_roads", 3.0)
	GameState.sim.unlock_tech_direct("l2a_power_telegraph", 3.0)
	GameState.sim.unlock_tech_direct("l2b_chem_hvac", 3.0)

	# 测试复合道路内嵌水管/电缆/热管（无方向规则！）
	var t_start := CubeSphereMap.tile_id(c.x, c.y + 10, c.z - 22)
	var t_end := CubeSphereMap.tile_id(c.x, c.y + 52, c.z - 22)
	var r_road := GameState.lay_infra_path(t_start, t_end, "road_paved", false)
	var r_pwr := GameState.lay_infra_path(t_start, t_end, "power_line", true)
	var r_wtr := GameState.lay_infra_path(t_start, t_end, "pipe_water", true)
	_assert(bool(r_road["ok"]) and int(r_road["placed"]) >= 15, "L-path paved road laid")
	_assert(bool(r_pwr["ok"]) and bool(r_wtr["ok"]), "Composite road embeds undirected power & water lines")

	# 测试最低启动阈值防全员停摆（§22.2）：放置 1 座人力电站(35kW) + 2 座化工厂(各 45kW, min_power_ratio 0.4 -> 各需 18kW 启动)
	# 并同时检验电线杆 25m 杆-杆链式互联！
	var p_res := GameState.place_building_at_tile("power_manual", CubeSphereMap.tile_id(c.x, c.y + 12, c.z - 32))
	var ch1 := GameState.place_building_at_tile("chem_plant", CubeSphereMap.tile_id(c.x, c.y + 24, c.z - 38))
	var ch2 := GameState.place_building_at_tile("chem_plant", CubeSphereMap.tile_id(c.x, c.y + 42, c.z - 38))
	var pole1 := GameState.place_building_at_tile("power_pole", CubeSphereMap.tile_id(c.x, c.y + 16, c.z - 24))
	var pole2 := GameState.place_building_at_tile("power_pole", CubeSphereMap.tile_id(c.x, c.y + 38, c.z - 24))
	_assert(bool(p_res["ok"]) and bool(ch1["ok"]) and bool(ch2["ok"]) and bool(pole1["ok"]) and bool(pole2["ok"]), "Placed power_manual, chem_plants, and chained power_poles")
	GameState.advance_days(0.25)
	var e1 := float(GameState.sim.buildings[int(ch1["bid"])]["eff_power"])
	var e2 := float(GameState.sim.buildings[int(ch2["bid"])]["eff_power"])
	_assert(e1 > 0.35 or e2 > 0.35, "Minimum startup threshold + chained power poles keep at least one consumer running (e1=%.2f, e2=%.2f)" % [e1, e2])


func _test_thermal_cooling_and_stress_salvage() -> void:
	var cap_rid := GameState.reg_mgr.capital_region_id
	var cap := GameState.reg_mgr.get_capital()
	var c := CubeSphereMap.id_to_tile(int(cap["center_tid"]))
	GameState.sim.unlock_tech_direct("l2c_thermal_cooling", 4.0)
	GameState.sim.unlock_tech_direct("l3b_rail_autonomy", 4.0)
	var wh := GameState.place_building_at_tile("warehouse", CubeSphereMap.tile_id(c.x, c.y - 36, c.z - 34))
	_assert(bool(wh["ok"]), "Placed test warehouse")
	var wbid := int(wh["bid"])
	var orig_u := float(GameState.sim.buildings[wbid]["effective_u"])
	var m_res := GameState.install_building_module(wbid, "earth_berm")
	_assert(bool(m_res["ok"]), "Installed earth_berm module")
	_assert(float(GameState.sim.buildings[wbid]["effective_u"]) < orig_u * 0.25, "Earth berm slashes U-value to 18%")

	# 模拟极端天气测试核心建筑「就地留守」(§15.4) 与 耐久品留存废墟(§13.6)
	var blk_id := int(cap["center_block_id"])
	var saved_temp := GameState.planet.blk_temp_c[blk_id]
	GameState.sim._hourly_climate_acc = 0.0
	GameState.planet.blk_temp_c[blk_id] = -95.0 # 低于 suit_tier=2 的 -65°C 下限
	GameState.advance_days(0.01)
	_assert(bool(cap["pop"]["shelter_in_place_active"]), "Core classes enter shelter-in-place during extreme outdoor cold (blk_t=%.1f suit=%d lock=%s)" % [
		GameState.planet.blk_temp_c[blk_id], GameState.sim.suit_tier, str(cap.get("outdoor_safety_lock"))
	])
	# 强行推超结构极限触发损坏并验证耐久品留存（维修需耗时，不会瞬修）
	var b: Dictionary = GameState.sim.buildings[wbid]
	b["internal_temp_c"] = -300.0
	GameState.advance_days(0.01)
	_assert(bool(b["damaged"]), "Extreme internal temp triggers structural damage")
	_assert(not (b["ruin_durable_salvage"] as Dictionary).is_empty(), "Damaged warehouse retains durable goods in ruins for salvage")
	GameState.planet.blk_temp_c[blk_id] = saved_temp


func _test_dehydration_breathing_and_cc() -> void:
	var cap_rid := GameState.reg_mgr.capital_region_id
	var cap := GameState.reg_mgr.get_capital()
	var c := CubeSphereMap.id_to_tile(int(cap["center_tid"]))
	var ds := GameState.place_building_at_tile("dehydrator_shed", CubeSphereMap.tile_id(c.x, c.y - 36, c.z + 24))
	var rp := GameState.place_building_at_tile("rehydrator_pool", CubeSphereMap.tile_id(c.x, c.y - 24, c.z + 24))
	var vc := GameState.place_building_at_tile("vault_cellar", CubeSphereMap.tile_id(c.x, c.y - 12, c.z + 24))
	_assert(bool(ds["ok"]) and bool(rp["ok"]) and bool(vc["ok"]), "Placed dehydrator, rehydrator, and cellar vault")
	GameState.install_building_module(int(rp["bid"]), "stove") # 加装炉灶保浸泡池内温 > 5°C
	var w_before := float(cap["resources"]["water"])
	var tur := GameState.issue_turtle_order(cap_rid, 10, ["command", "infra", "survival"])
	_assert(bool(tur["ok"]), "Turtle order issued")
	GameState.advance_days(0.6)
	var dry_after := int(cap["pop"]["dry_bodies"])
	_assert(dry_after >= 10, "Dehydration turtle order dehydrated population (%d dry bodies)" % dry_after)
	_assert(float(cap["resources"]["water"]) > w_before - 10.0, "Dehydration conserves water (+0.04 m³/person)")

	# 测试唤醒令
	var wak := GameState.issue_wake_order(cap_rid, -1, false)
	_assert(bool(wak["ok"]), "Wake order issued")
	GameState.advance_days(0.8)
	_assert(int(cap["pop"]["dry_bodies"]) < dry_after, "Rehydration wakes dry bodies back to awake population (%d -> %d)" % [dry_after, int(cap["pop"]["dry_bodies"])])

	# 测试指挥中心 5 留 1 内部脱水产水
	var cc_res := GameState.sim.set_commander_dehydrated_count(5)
	_assert(bool(cc_res["ok"]) and GameState.sim.cc_awake_commanders == 1 and GameState.sim.cc_dehydrated_commanders == 4, "CC strictly enforces 5-keep-1 minimum awake commander")
	GameState.sim.set_commander_dehydrated_count(0)
	_assert(GameState.sim.cc_awake_commanders == 5, "CC wakes commanders cleanly")

	# 测试拆除居所人口三选一（床位不足时拒绝 transfer）
	var h_bid := -1
	for bid in GameState.sim.buildings:
		if str(GameState.sim.buildings[bid]["type_id"]) == "housing_basic":
			h_bid = int(bid)
			break
	if h_bid >= 0:
		cap["pop"]["awake_housed"] = 45
		var dm := GameState.demolish_building(h_bid, "transfer")
		_assert(not bool(dm["ok"]) and bool(dm.get("need_housing_choice", false)), "Demolishing housing with overflow requires explicit 3-way choice")


func _test_multi_region_trunks_links_and_automation() -> void:
	var cap_rid := GameState.reg_mgr.capital_region_id
	var cap := GameState.reg_mgr.get_capital()
	var cap_blk := int(cap["center_block_id"])
	var target_blk := GameState.planet.blk_neighbors[cap_blk * 4]
	GameState.planet.mark_block_explored(target_blk, 5.0)
	var target_tid := CubeSphereMap.block_center_tid(target_blk)
	var nr := GameState.plan_new_region(cap_rid, target_tid, "北岭矿区", 1, "trunk_trail")
	_assert(bool(nr["ok"]), "Founded second region via planet-layer trunk line")
	var reg2_id := GameState.reg_mgr.region_order[-1]
	_assert(reg2_id != cap_rid, "Second region registered cleanly")
	var reg2 := GameState.reg_mgr.get_region(reg2_id)

	# 验证非重叠互斥检查
	var ov_chk := GameState.reg_mgr.can_place_region(target_tid, 1)
	_assert(not bool(ov_chk["ok"]), "Overlapping region placement rejected")

	# 验证信使 F1 延迟链路 & 指令入队与撤回
	GameState.advance_days(0.2)
	_assert(int(reg2["link_fidelity"]) == RegionManager.LINK_F1_COURIER, "Trail trunk establishes F1 courier link")
	var q_cmd := GameState.set_region_mode(reg2_id, "cold_turtle", "locked")
	_assert(bool(q_cmd["ok"]) and bool(q_cmd.get("in_courier_queue", false)), "Command to F1 courier region queues for courier delivery")
	# 推进让信使送达执行
	GameState.advance_days(0.5)
	_assert(str(reg2["active_mode_id"]) == "cold_turtle" and str(reg2["manual_override_kind"]) == "locked", "Courier delivered command and locked region mode (anti-ping-pong)")

	# 模拟干线中断 → 失联禁操
	for tr_id in GameState.infra.trunk_order:
		GameState.infra.trunks[tr_id]["damaged_blocks"] = [target_blk]
	GameState.advance_days(0.1)
	_assert(int(reg2["link_fidelity"]) == RegionManager.LINK_LOST, "Broken trunk transitions remote region to LINK_LOST")
	var blocked := GameState.set_region_mode(reg2_id, "normal", "temp")
	_assert(not bool(blocked["ok"]), "Disconnected region strictly rejects manual commands")
	for tr_id in GameState.infra.trunk_order:
		GameState.infra.trunks[tr_id]["damaged_blocks"] = []

	# 跨区干线站自动运送干体 + 高压跨区送电 + 电报模块与干线升级 F1 → F2！
	cap["pop"]["dry_bodies"] = 20
	reg2["trunk_policy"] = "normal"
	cap["trunk_policy"] = "normal"
	GameState.dev_grant_resources(reg2_id, 100.0)
	GameState.sim.install_module(int(cap["hub_bid"]), "telegraph")
	GameState.sim.install_module(int(reg2["hub_bid"]), "telegraph")
	GameState.set_trunk_station_rule(cap_rid, "dry_body", "supply", 5.0, 0.0)
	GameState.set_trunk_station_rule(reg2_id, "dry_body", "demand", 0.0, 15.0)
	GameState.connect_regions_with_trunk(cap_rid, reg2_id, "trunk_power_hv")
	GameState.connect_regions_with_trunk(cap_rid, reg2_id, "trunk_telegraph")
	GameState.advance_days(1.2)
	_assert(int(reg2["pop"]["dry_bodies"]) > 0, "DSP-style Trunk Station auto-ships dry bodies between regions (%d arrived)" % int(reg2["pop"]["dry_bodies"]))
	_assert(int(reg2["link_fidelity"]) >= RegionManager.LINK_F2_SUMMARY, "Laying telegraph trunk with hub telegraph modules upgrades remote region from F1 to F2 summary link")

	# 验证迁都指挥车队闭环（§9.4）→ 再迁回首都
	var rel := GameState.start_relocate_capital(reg2_id)
	_assert(bool(rel["ok"]), "Started relocate capital convoy to region 2")
	GameState.advance_days(1.0)
	_assert(GameState.reg_mgr.capital_region_id == reg2_id, "Capital relocated cleanly to region 2")
	var rel_back := GameState.start_relocate_capital(cap_rid)
	_assert(bool(rel_back["ok"]), "Relocate capital convoy back to original capital")
	GameState.advance_days(1.0)
	_assert(GameState.reg_mgr.capital_region_id == cap_rid, "Capital relocated back cleanly")

	# 望远镜解锁阶段 1 + 离线预案推演
	GameState.sim.unlock_tech_direct("l1c_glass_optics", 6.0)
	var cc := CubeSphereMap.id_to_tile(int(cap["center_tid"]))
	GameState.place_building_at_tile("telescope_basic", CubeSphereMap.tile_id(cc.x, cc.y + 30, cc.z + 20))
	GameState.advance_days(1.5)
	_assert(GameState.can_open_starmap(), "Active telescope unlocks 3D starmap & ensemble forecast")
	var dry_sim := GameState.run_offline_plan_simulation(cap_rid)
	_assert(bool(dry_sim["ok"]) and (dry_sim["scenarios"] as Dictionary).has("extreme_cold"), "Offline plan simulation runs cleanly on regional forecast fan")


func _test_expeditions_ruins_and_long_river() -> void:
	var cap_rid := GameState.reg_mgr.capital_region_id
	var cap := GameState.reg_mgr.get_capital()
	var cc := CubeSphereMap.id_to_tile(int(cap["center_tid"]))
	var eh := GameState.place_building_at_tile("expedition_hub", CubeSphereMap.tile_id(cc.x, cc.y - 40, c_off(cc.z, 0)))
	_assert(bool(eh["ok"]), "Placed expedition hub")
	var exp_blk := GameState.planet.blk_neighbors[int(cap["center_block_id"]) * 4 + 2]
	GameState.planet.add_predecessor_ruin(exp_blk, 0, "测试古遗迹", {"steel": 40.0}, true, true)
	var d_res := GameState.dispatch_expedition(int(eh["bid"]), exp_blk, true)
	_assert(bool(d_res["ok"]), "Managed expedition dispatched to ruin block")
	var prev_bonus := GameState.sky.archive_obs_bonus
	GameState.advance_days(2.0)
	_assert(GameState.sky.archive_obs_bonus > prev_bonus, "Excavating predecessor ruin observation archive improves sky forecast precision")

	# 文明长河覆灭 → 遗迹化 → 第 2 号文明重生闭环
	GameState.sim.cc_awake_commanders = 0
	GameState.advance_days(0.1)
	_assert(not GameState.sim.pending_long_river_epitaph.is_empty(), "Zero awake commanders triggers Civilization Long River epitaph")
	var next_r := GameState.step_into_next_civilization()
	_assert(bool(next_r["ok"]) and GameState.sim.civ_number == 2, "Civilization Long River advances to Civ #2 cleanly")
	_assert(not GameState.planet.ruins.is_empty(), "Previous civilization converted into explorable Predecessor Ruins")


static func c_off(p_v: int, p_dv: int) -> int:
	return clampi(p_v + p_dv, 40, CubeSphereMap.FACE_SIZE - 40)
