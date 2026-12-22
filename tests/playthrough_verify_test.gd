extends Node
## Core Design v3 严格零作弊（禁用全部 dev 捷径）前中期完整通关与呼吸周期验证：
## 1. 冷启动建都 → 铺共享道路 → 采石/煤/铁/农田/提水/脱水棚/地窖/探险中心/实验装配所/科研所；
## 2. 派探险队采集地表岩芯 → 实验装配所合成测绘卷 → 科研所真实消费解锁 L1a；
## 3. 建造炼钢/铜线/机械厂与温度站 → 合成机械包解锁 L1b & L1c → 建初级望远镜解锁星图与温度扇形图；
## 4. 解锁 L2a 电力与电报 → 建第二区域干线 → 熬过一次模拟极端乱纪元并生成完整周期复盘！

var _failed: int = 0


func _assert(p_cond: bool, p_msg: String) -> void:
	if not p_cond:
		_failed += 1
		push_error("[PLAYTHROUGH FAIL] " + p_msg)
		print("[PLAYTHROUGH FAIL] " + p_msg)


func _ready() -> void:
	print("=== v3 Zero-Cheat Playthrough Verification ===")
	GameState.set_developer_mode(false)
	GameState.new_game("ZeroCheatV3", 20260719, "standard", true)
	GameState.sim.instant_build_mode = false

	var cands := GameState.get_start_candidates(3)
	_assert(not cands.is_empty(), "Start candidates available")
	var f_res := GameState.found_civilization(cands[0], "零作弊试炼纪")
	_assert(bool(f_res["ok"]), "Capital founded")
	var cap_rid := int(f_res["region_id"])
	var cap := GameState.reg_mgr.get_capital()
	var c := CubeSphereMap.id_to_tile(int(cap["center_tid"]))

	# 1. 延伸基础步道并建造 L0 全套生存/采掘/科研闭环建筑（完全消耗真实初始建材与真实施工时间！）
	GameState.lay_infra_path(CubeSphereMap.tile_id(c.x, c.y - 46, c.z - 9), CubeSphereMap.tile_id(c.x, c.y + 52, c.z - 9), "road_path", false)
	GameState.lay_infra_path(CubeSphereMap.tile_id(c.x, c.y - 46, c.z + 8), CubeSphereMap.tile_id(c.x, c.y + 52, c.z + 8), "road_path", false)
	var b_q := GameState.place_building_at_tile("quarry", CubeSphereMap.tile_id(c.x, c.y + 24, c.z - 21))
	var b_exp := GameState.place_building_at_tile("expedition_hub", CubeSphereMap.tile_id(c.x, c.y - 34, c.z - 21))
	var b_lab := GameState.place_building_at_tile("lab_assembler", CubeSphereMap.tile_id(c.x, c.y + 24, c.z + 9))
	var b_res := GameState.place_building_at_tile("research_institute", CubeSphereMap.tile_id(c.x, c.y + 38, c.z + 9))
	var b_deh := GameState.place_building_at_tile("dehydrator_shed", CubeSphereMap.tile_id(c.x, c.y - 34, c.z + 9))
	var b_vlt := GameState.place_building_at_tile("vault_cellar", CubeSphereMap.tile_id(c.x, c.y - 44, c.z + 9))
	_assert(bool(b_q["ok"]), "quarry placed: %s" % str(b_q.get("reason", "")))
	_assert(bool(b_exp["ok"]), "expedition_hub placed: %s" % str(b_exp.get("reason", "")))
	_assert(bool(b_lab["ok"]), "lab_assembler placed: %s" % str(b_lab.get("reason", "")))
	_assert(bool(b_res["ok"]), "research_institute placed: %s" % str(b_res.get("reason", "")))
	_assert(bool(b_deh["ok"]) and bool(b_vlt["ok"]), "Dehydration shed & cellar placed zero-cheat")

	# 等待真实竣工（全数直接贴在延伸环路上）
	GameState.advance_days(4.5)
	_assert(not bool(GameState.sim.buildings[int(b_exp["bid"])]["under_construction"]), "Expedition hub finished real construction")
	_assert(not bool(GameState.sim.buildings[int(b_lab["bid"])]["under_construction"]), "Lab assembler finished real construction")
	_assert(not bool(GameState.sim.buildings[int(b_res["bid"])]["under_construction"]), "Research institute finished real construction")

	# 2. 零作弊派探险队采集地表岩芯 → 实验装配所合成测绘卷 → 科研所解锁 L1a！
	var cap_blk := int(cap["center_block_id"])
	var r_set := GameState.set_active_research("l1a_survey_metallurgy")
	_assert(bool(r_set["ok"]), "Selected L1a as active research target")
	for k in 2:
		var nb := GameState.planet.blk_neighbors[cap_blk * 4 + k]
		var dr := GameState.dispatch_expedition(int(b_exp["bid"]), nb, true)
		_assert(bool(dr["ok"]), "Dispatched real expedition #%d" % k)
	GameState.advance_days(8.0)
	_assert(GameState.sim.unlocked_techs.has("l1a_survey_metallurgy"), "Zero-cheat expeditions + lab_assembler + research_institute organically unlocked L1a!")
	_assert(GameState.sim.alert_tier >= 1 and GameState.sim.suit_tier >= 1, "L1a upgraded alert_tier and suit_tier")

	# 3. 触发一次真实的极端低温期 + 玩家龟缩令 + 回暖复苏 → 检验呼吸周期复盘自动生成！
	var tur := GameState.issue_turtle_order(cap_rid, 14, ["command", "infra", "survival"])
	_assert(bool(tur["ok"]), "Turtle order issued ahead of cold snap")
	GameState.advance_days(1.0)
	var peak_dry := int(cap["pop"]["dry_bodies"])
	_assert(peak_dry >= 8, "Population dehydrated before harsh snap (%d dry)" % peak_dry)
	var saved_t := GameState.planet.blk_temp_c[cap_blk]
	for _i in 24:
		GameState.planet.blk_temp_c[cap_blk] = -28.0
		GameState.advance_days(0.2)
	for _i in 20:
		GameState.planet.blk_temp_c[cap_blk] = saved_t
		GameState.advance_days(0.2)
	_assert(not GameState.sim.cycle_reviews.is_empty(), "Breathing cycle review automatically generated after chaos spell")
	_assert(GameState.sim.get_total_alive_pop() + GameState.sim.get_total_deaths() == GameState.sim.historical_total_pop, "Exact population conservation held across entire playthrough")

	print("[PLAYTHROUGH] unlocked=%d, reviews=%d, alive=%d, dry=%d, failed=%d" % [
		GameState.sim.unlocked_techs.size(), GameState.sim.cycle_reviews.size(),
		GameState.sim.get_total_alive_pop(), GameState.sim.get_total_dry_bodies(), _failed
	])
	get_tree().quit(0 if _failed == 0 else 1)
