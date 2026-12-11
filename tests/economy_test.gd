extends Node
## v2 经济与脱水回归：岗位优先级、电力降载、户外效率、脱水/库容/露天损耗、庇护减伤、饥荒、维修升级拆除。

const GameDataScript = preload("res://scripts/sim/game_data.gd")
const PlanetMapScript = preload("res://scripts/sim/planet_map.gd")
const EconomyScript = preload("res://scripts/sim/economy.gd")
const ResearchScript = preload("res://scripts/sim/research.gd")

var _failures: int = 0


func _ready() -> void:
	_test_basic_economy_and_priority()
	_test_dehydration_and_vaults()
	_test_power_and_damage_and_demolish()
	_test_4d_climate_and_planetary_defenses()
	if _failures == 0:
		print("ECONOMY_TEST_OK")
	get_tree().quit(_failures)


func _test_basic_economy_and_priority() -> void:
	var data = GameDataScript.new()
	_expect(data.load_all(), "JSON 数据加载失败：%s" % str(data.errors))
	var map = PlanetMapScript.new()
	map.generate(2026)
	var econ = EconomyScript.new()
	econ.setup(data, map)
	var res = ResearchScript.new()
	res.setup(data)

	var cap: int = map.get_start_candidates(3)[0]
	_expect(econ.found_civilization(cap, 10.0)["ok"], "确立发源地失败")
	_expect(econ.housing_cap == 40.0 and econ.vault_cap == 40.0, "部落营地初始容量错误")

	# 放置 2 座采集营地（免费），运行 4 天完工
	var land_sites := _pick_valid(econ, "forager", res, 2)
	_expect(land_sites.size() == 2, "找不到 2 个陆地建筑位")
	for sid in land_sites:
		_expect(econ.place_building("forager", sid, res, {"temperature": 20.0, "s_rad": 0.0})["ok"], "放置采集营地失败")
	var calm := {"temperature": 20.0, "radiation": 1.0, "light": 1.0, "severity": 0.0, "s_rad": 0.0, "dominant": "none"}
	for _i in 16:
		econ.step(0.25, calm, res)
	_expect(econ.count_active("forager") == 2, "采集营地 4 天后未完工")
	_expect(econ.employed_workers == 10, "自动配员应为 10 人，实际：%d" % econ.employed_workers)
	_expect(float(econ.net_rates["food"]) > 2.0, "2 座采集营地应让食物净流量为正")

	# 严寒户外效率降为 0
	var freezing := {"temperature": -10.0, "radiation": 1.0, "light": 0.5, "severity": 0.5, "s_rad": 0.0, "dominant": "cold"}
	econ.step(0.25, freezing, res)
	_expect(float(econ.net_rates["food"]) < 0.0, "零下 10 度户外采集应停产")


func _test_dehydration_and_vaults() -> void:
	var data = GameDataScript.new()
	data.load_all()
	var map = PlanetMapScript.new()
	map.generate(99)
	var econ = EconomyScript.new()
	econ.setup(data, map)
	var res = ResearchScript.new()
	res.setup(data)
	econ.found_civilization(map.get_start_candidates(3)[0], 10.0)

	# 全民脱水：30 人完全放入部落营地 30 库容中
	econ.awake_target = 0.0
	var cold := {"temperature": -40.0, "radiation": 1.0, "light": 0.3, "severity": 1.5, "s_rad": 0.0, "dominant": "cold"}
	for _i in 40:
		econ.step(0.25, cold, res)
	_expect(econ.awake < 0.01 and econ.dried > 25.0, "全民脱水未完成：awake=%.1f dried=%.1f" % [econ.awake, econ.dried])
	var food_before: float = econ.resources["food"]
	var dried_before: float = econ.dried
	for _i in 20:
		econ.step(0.25, cold, res)
	_expect(absf(float(econ.resources["food"]) - food_before) < 0.01, "全民脱水后不应消耗食物")
	_expect(absf(econ.dried - dried_before) < 0.01, "寒冷不应伤害库内干体")

	# 露天干体在酷热中损耗
	econ.dried = 100.0
	var hot := {"temperature": 80.0, "radiation": 1.0, "light": 1.8, "severity": 1.5, "s_rad": 0.0, "dominant": "heat"}
	econ.step(1.0, hot, res)
	_expect(econ.exposed_dried > 50.0 and econ.last_casualties_dried > 0.5, "酷热下露天干体应受损")

	# 复苏消耗 0.5 食物/人
	econ.resources["food"] = 100.0
	econ.awake_target = 1.0
	var calm := {"temperature": 20.0, "radiation": 1.0, "light": 1.0, "severity": 0.0, "s_rad": 0.0, "dominant": "none"}
	econ.step(1.0, calm, res)
	_expect(econ.awake > 10.0 and float(econ.resources["food"]) < 95.0, "复苏未正确推进或未消耗食物")


func _test_power_and_damage_and_demolish() -> void:
	var data = GameDataScript.new()
	data.load_all()
	var map = PlanetMapScript.new()
	map.generate(321)
	var econ = EconomyScript.new()
	econ.setup(data, map)
	var res = ResearchScript.new()
	res.setup(data)
	res.unlock_all()
	econ.found_civilization(map.get_start_candidates(3)[0], 20.0)
	econ.grant({"stone": 500, "metal": 500, "fuel": 500, "alloy": 500, "rare": 200})

	var sites := _pick_valid(econ, "greenhouse", res, 3)
	var r1: Dictionary = econ.place_building("greenhouse", sites[0], res, {"temperature": 20.0, "s_rad": 0.0})
	var r2: Dictionary = econ.place_building("steam_plant", sites[1], res, {"temperature": 20.0, "s_rad": 0.0})
	_expect(r1["ok"] and r2["ok"], "温室或蒸汽电站放置失败")
	var calm := {"temperature": 20.0, "radiation": 1.0, "light": 1.0, "severity": 0.0, "s_rad": 0.0, "dominant": "none"}
	for _i in 32:
		econ.step(0.25, calm, res)
	_expect(econ.power_gen >= 29.0 and econ.power_demand >= 9.9 and is_equal_approx(econ.power_ratio, 1.0), "发电/用电计算错误")

	# 极端浩劫磨损建筑并测试地下耐候/余热穹顶/修复与拆除返还
	var cataclysm := {"temperature": 160.0, "radiation": 8.0, "light": 2.0, "severity": 4.2, "s_rad": 1.8, "dominant": "heat"}
	for _i in 20:
		econ.step(0.5, cataclysm, res)
	var gh: Dictionary = econ.get_building_by_id(int(r1["building_id"]))
	_expect(float(gh["durability"]) < 0.9, "极端浩劫未磨损地表温室耐久")
	_expect(econ.repair_building(int(r1["building_id"]))["ok"], "建筑修复失败")
	_expect(is_equal_approx(float(econ.get_building_by_id(int(r1["building_id"]))["durability"]), 1.0), "修复后耐久未回满")

	# 地壳余热穹顶在极寒逃逸中保护地下行星发动机、聚变堆与地下城居民
	econ.grant({"alloy": 2000, "rare": 500, "food": 1000})
	var eng_sites := _pick_valid(econ, "planetary_engine", res, 3)
	var pe := econ.place_building("planetary_engine", eng_sites[0], res, calm)
	var fus := econ.place_building("fusion", eng_sites[1], res, calm)
	var dc := econ.place_building("deep_city", eng_sites[2], res, calm)
	_expect(pe["ok"] and fus["ok"] and dc["ok"], "行星发动机、聚变堆或地下城放置失败")
	econ.awake = 120.0
	for _i in 60:
		econ.step(0.25, calm, res)
	var deep_freeze := {"temperature": -185.0, "radiation": 0.1, "light": 0.05, "severity": 6.3, "s_rad": 0.0, "dominant": "cold"}
	for _i in 40:
		econ.step(0.25, deep_freeze, res, true)
	var pe_rec: Dictionary = econ.get_building_by_id(int(pe["building_id"]))
	_expect(is_equal_approx(float(pe_rec["durability"]), 1.0) and pe_rec["state"] == "active", "余热穹顶未在极寒中保护行星发动机")
	_expect(econ.awake >= 90.0, "余热穹顶下地下城居民伤亡异常：%.1f" % econ.awake)

	# 绝境观星倍率与人列计算机验证
	var st_sites := _pick_valid(econ, "stargazer", res, 1)
	if not st_sites.is_empty():
		econ.place_building("stargazer", st_sites[0], res, calm)
		for _i in 16:
			econ.step(0.25, calm, res)
	econ.set_stance("watchers", 0.3)
	econ.set_watcher_focus("science")
	var harsh_heat := {"temperature": 55.0, "radiation": 1.2, "light": 1.4, "severity": 0.67, "s_rad": 0.0, "dominant": "heat"}
	econ.step(0.25, harsh_heat, res)
	_expect(econ.desperate_science_active, "绝境观星状态未激活")
	econ.set_stance("awake")
	econ.awake = 60.0
	econ.resources["food"] = 120.0
	var hc := econ.run_human_computer(res)
	_expect(hc["ok"] and econ.human_computer_days >= 89.0, "人列计算机启动失败：%s" % str(hc))

	var stone_before: float = econ.resources["stone"]
	_expect(econ.demolish_building(int(r1["building_id"]), 20.0)["ok"], "拆除建筑失败")
	_expect(float(econ.resources["stone"]) > stone_before, "拆除建筑未返还材料")


func _test_4d_climate_and_planetary_defenses() -> void:
	var data = GameDataScript.new()
	data.load_all()
	var map = PlanetMapScript.new()
	map.generate(555)
	var econ = EconomyScript.new()
	econ.setup(data, map)
	var res = ResearchScript.new()
	res.setup(data)
	res.unlock_all()
	econ.found_civilization(map.get_start_candidates(3)[0], 25.0)
	econ.awake = 200.0
	econ.grant({"stone": 800, "metal": 800, "fuel": 800, "alloy": 3000, "rare": 1000, "food": 1000})

	var calm := {"temperature": 20.0, "radiation": 1.0, "raw_radiation": 1.0, "light": 1.0, "tide": 1.0, "severity": 0.0, "s_rad": 0.0, "dominant": "none"}
	var f_sites := _pick_valid(econ, "forager", res, 1)
	_expect(econ.place_building("forager", f_sites[0], res, calm)["ok"], "极暗测试放置采集营地失败")
	var d_sites := _pick_valid(econ, "fusion", res, 6)
	_expect(econ.place_building("fusion", d_sites[0], res, calm)["ok"], "放置聚变堆失败")
	_expect(econ.place_building("magnetosphere_shield", d_sites[1], res, calm)["ok"], "放置磁层护盾站失败")
	_expect(econ.place_building("orbital_mirror", d_sites[2], res, calm)["ok"], "放置轨道镜控站失败")
	_expect(econ.place_building("nova_collector", d_sites[3], res, calm)["ok"], "放置高能捕获塔失败")
	_expect(econ.place_building("impulse_thruster", d_sites[4], res, calm)["ok"], "放置应急推力站失败")
	for _i in 60:
		econ.step(0.25, calm, res)

	# 极暗长夜导致户外食物效率下降
	econ.step(0.25, calm, res)
	var bright_food := float(econ.breakdowns.get("food", {}).get("sources", {}).get("采集营地", 0.0))
	var pitch_dark := {"temperature": 18.0, "radiation": 0.5, "raw_radiation": 0.5, "light": 0.02, "tide": 1.0, "severity": 0.0, "s_rad": 0.0, "dominant": "none"}
	econ.step(0.25, pitch_dark, res)
	var dark_food := float(econ.breakdowns.get("food", {}).get("sources", {}).get("采集营地", 0.0))
	_expect(dark_food < bright_food * 0.45, "极暗长夜未削减户外采食效率：%.2f vs %.2f" % [dark_food, bright_food])

	# 护盾、轨道镜与应急推力单位验证
	econ.set_shield_enabled(true)
	econ.set_mirror_mode("shade")
	econ.step(0.25, calm, res)
	_expect(is_equal_approx(econ.shield_strength, 0.5), "1 座磁层护盾强度应为 0.5，实际：%.2f" % econ.shield_strength)
	_expect(is_equal_approx(econ.mirror_strength, 0.5), "1 座轨道镜控站强度应为 0.5，实际：%.2f" % econ.mirror_strength)
	_expect(absf(econ.active_engine_units - 0.45) < 0.02, "1 座应急推力站应提供 0.45 单位推力，实际：%.2f" % econ.active_engine_units)

	# 恒星碰撞新星能浪期间，高能捕获塔激增电力与知识
	var nova_cl := {"temperature": 60.0, "radiation": 2.0, "raw_radiation": 20.0, "light": 2.5, "tide": 1.5, "severity": 0.8, "s_rad": 0.0, "dominant": "heat"}
	var res_sum := econ.step(0.25, nova_cl, res)
	_expect(econ.nova_harvest_active and econ.nova_power_surge > 150.0, "恒星碰撞能浪期间高能捕获塔未激发电力激增")
	_expect(float(res_sum["knowledge_gained"]) > 15.0, "高能捕获塔未在强辐射能浪下产出突破知识")


func _pick_valid(p_econ, p_type: String, p_res, p_count: int) -> Array[int]:
	var valid: Dictionary = p_econ.get_valid_sites(p_type, p_res)
	var out: Array[int] = []
	for sid in valid:
		out.append(int(sid))
		if out.size() >= p_count:
			break
	return out


func _expect(p_condition: bool, p_message: String) -> void:
	if not p_condition:
		_failures += 1
		push_error(p_message)
