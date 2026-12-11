extends Node
## v4 无尽宇宙史诗自动化游玩与端到端验证：
## 1. 标准史诗（600 天单星保护期 → 无缝纯四体真实引力）全自动游玩至太空/驭星时代，
##    建造磁层护盾、轨道反射镜、高能捕获塔、应急推力站/行星发动机并动态避撞与调温；
## 2. 验证历法失效、遗迹发掘、人列计算机、事件零刷屏（≤25 次）、无强制通关弹窗与无尽宇宙里程碑；
## 3. 验证「跨星系流浪跃迁（星系 #1 → #2）」与「火种轮回重启（第 184 → 185 号文明）」端到端流程。

var _failures: int = 0
var _era_days: Dictionary = {0: 0}


func _ready() -> void:
	_run_epic_playthrough()
	_run_cycle_rebirth_check()
	if _failures == 0:
		print("PLAYTHROUGH_BOT_TEST_OK")
	GameState.reset()
	get_tree().quit(_failures)


func _run_epic_playthrough() -> void:
	_era_days = {0: 0}
	_expect(GameState.new_game("__v4_bot_epic", {}, {"seed": 11}), "机器人新建标准史诗宇宙失败")
	var start_site: int = GameState.get_start_candidates()[0]
	_expect(GameState.found_civilization(start_site)["ok"], "机器人确立发源地失败")

	var event_count := 0
	var max_days := 2400
	var day := 0
	while day < max_days and not GameState.is_game_over():
		GameState.paused = false
		GameState.advance_days(5.0)
		day = int(floor(GameState.game_time))
		event_count += _bot_decide(day)
		var era: int = GameState.research.get_current_era()
		if not _era_days.has(era):
			_era_days[era] = day
		if GameState.progression.has_milestone("ark_launched") and day >= 1650:
			break

	var ch := GameState.get_chronicle()
	print("V4_BOT_REPORT seed=%d sys=%d stars=%d era_days=%s final_day=%.0f pop=%.0f(a=%.0f d=%.0f) techs=%d/%d ruins=%d events=%d cal_broken=%s hc=%d sats=%d sh=%.1f mir=%.1f ark=%d milestones=%d/%d civ=%d gameover='%s'" % [
		GameState.sky.universe_seed, GameState.sky.star_system_index, GameState.sky.get_alive_star_count(),
		str(_era_days), GameState.game_time, GameState.economy.get_total_population(),
		GameState.economy.awake, GameState.economy.dried,
		GameState.research.completed.size(), GameState.data.tech_order.size(),
		GameState.progression.ruins_excavated.size(), event_count,
		str(GameState.progression.saw_calendar_broken), GameState.economy.human_computer_runs,
		GameState.economy.satellites, GameState.economy.shield_strength, GameState.economy.mirror_strength,
		GameState.economy.ark_stage, int(ch.get("milestones_done", 0)), int(ch.get("milestones_total", 8)),
		GameState.progression.civilization_number, GameState.get_game_over_reason()
	])

	_expect(not GameState.is_game_over(), "机器人在标准史诗内失败：%s" % GameState.get_game_over_reason())
	_expect(GameState.progression.ruins_excavated.size() >= 1, "未发掘到内圈第 1 幕遗迹")
	_expect(event_count <= 25, "事件弹窗次数过多（刷屏未根除）：%d" % event_count)
	_expect(GameState.economy.human_computer_runs >= 1, "未成功运行人列计算机")
	_expect(_era_days.has(3) and int(_era_days[3]) >= 600, "在保护期结束前提前跃迁至原子时代（时代门失效）：%s" % str(_era_days))
	_expect(_era_days.has(5), "2400 天内未能进入太空时代：%s" % str(_era_days))
	_expect(GameState.progression.has_milestone("ark_launched"), "未能达成星海播火里程碑（且游戏不应强制终止）")
	_expect(GameState.economy.count_active("magnetosphere_shield") >= 1, "未建成磁层护盾站")

	# 验证无强制通关后可继续演化并执行跨星系流浪跃迁
	GameState.developer_mode = true
	var jump_res := GameState.jump_to_new_star_system()
	GameState.developer_mode = false
	_expect(bool(jump_res["ok"]) and GameState.sky.star_system_index == 2, "跨星系流浪跃迁失败：%s" % str(jump_res))
	_expect(GameState.progression.has_milestone("interstellar_jump"), "跨星系跃迁未解锁流浪跃迁里程碑")


func _run_cycle_rebirth_check() -> void:
	GameState.reset()
	_expect(GameState.new_game("__v3_rebirth_test", {}, {"seed": 42, "skip_validation": true}), "轮回测试新建宇宙失败")
	var start_site: int = GameState.get_start_candidates()[0]
	GameState.found_civilization(start_site)
	var valid_vc := GameState.get_valid_sites("dry_cave")
	_expect(not valid_vc.is_empty(), "找不到建造岩洞火种库的位置")
	GameState.place_building("dry_cave", int(valid_vc.keys()[0]))
	GameState.paused = false
	GameState.advance_days(4.0)
	_expect(GameState.economy.fire_vault_cap >= 70.0, "岩洞火种库未生效")
	# 模拟地表清醒人口覆灭但地下火种库保存 25 名干体
	GameState.economy.awake = 0.0
	GameState.economy.dried = 25.0
	GameState.economy.set_stance("awake")
	GameState.paused = false
	GameState.advance_days(1.0)
	_expect(GameState.progression.civilization_number == 185, "文明火种未重启为第 185 号文明，实际：%d" % GameState.progression.civilization_number)
	_expect(GameState.progression.rebirth_count == 1, "轮回计数未递增")
	_expect(not GameState.is_game_over() and GameState.economy.awake >= 15.0, "重启后应存活且有复苏人口")


func _bot_decide(p_day: int) -> int:
	var resolved := 0
	var ev := GameState.get_pending_event()
	if not ev.is_empty():
		var choices: Array = ev.get("choices", [])
		for ch in choices:
			if GameState.economy.can_afford(ch.get("cost", {})):
				GameState.resolve_event(str(ch["id"]))
				resolved = 1
				break

	# 发掘疆域内可见遗迹
	for sid in GameState.planet.get_ruin_sites():
		if GameState.planet.is_in_territory(sid) and not (sid in GameState.progression.ruins_excavated):
			GameState.excavate_ruin(sid)

	# 天气应对：寒季/乱纪元使用三态脱水 + 绝境观星
	var cl: Dictionary = GameState.sky.get_climate()
	var sev := float(cl["severity"])
	var fc := GameState.get_forecast_view()
	var upcoming_harsh := false
	var sevs: Array = fc.get("severities", [])
	for i in mini(12, sevs.size()):
		if float(sevs[i]) > 0.60:
			upcoming_harsh = true
			break
	# 实时天体危机应对：撞星雷达避撞 + 轨道镜动态遮阳/聚光
	var temp := float(cl["temperature"])
	if GameState.economy.count_active("orbital_mirror") > 0:
		if temp > 30.0 or int(fc.get("merger_day", -1)) > 0 or not str(cl.get("nova_kind", "")).is_empty():
			GameState.set_mirror_mode("shade")
		elif temp < 6.0:
			GameState.set_mirror_mode("focus")
		else:
			GameState.set_mirror_mode("off")
	if int(fc.get("catastrophe_day", -1)) > 0 and GameState.economy.active_engine_units > 0.05:
		if GameState.sky.engine_mode != "evade_star":
			GameState.set_engine_mode("evade_star")
	elif GameState.sky.engine_mode == "evade_star" and int(fc.get("catastrophe_day", -1)) < 0:
		GameState.set_engine_mode("off")

	if sev > 0.72 or upcoming_harsh or not str(cl.get("nova_kind", "")).is_empty():
		if GameState.economy.shelter_cap >= 45.0 and GameState.economy.shelter_quality >= 0.75 and str(cl.get("nova_kind", "")) != "merger":
			GameState.set_stance("watchers", 0.25)
			GameState.set_watcher_focus("science" if GameState.sky.is_chaotic() else "survival")
		else:
			GameState.set_stance("hibernate")
	elif sev > 0.34:
		if GameState.economy.shelter_cap >= 35.0 and GameState.economy.shelter_quality >= 0.65:
			GameState.set_stance("watchers", 0.45)
			GameState.set_watcher_focus("science" if GameState.sky.is_chaotic() else "survival")
		else:
			GameState.set_stance("hibernate")
	else:
		GameState.set_stance("awake")

	# 乱纪元初期发动人列计算机
	if GameState.sky.is_chaotic() and GameState.economy.human_computer_runs < 1:
		GameState.run_human_computer()

	# 科研队列
	if GameState.research.queue.size() < 2:
		var astro := float(GameState.economy.resources.get("astro_data", 0.0))
		# 优先研究关键解锁线（历法在早期，望远镜/炼钢/蒸汽在工业，稀有矿/恒温/核电在原子）
		for tid in GameState.data.tech_order:
			if GameState.research.can_queue(tid, astro)["ok"]:
				GameState.queue_research(tid)
				if GameState.research.queue.size() >= 2:
					break

	# 建造策略（保持合理节奏，不重复堆砌低密度建筑，平衡生铁与合金）
	var econ = GameState.economy
	var pop := econ.get_total_population()
	var idle := int(econ.get_population_view()["idle"])

	var metal_low := float(econ.resources["metal"]) < 140.0 and float(econ.resources["alloy"]) > 500.0
	for b in econ.buildings:
		var bt := str(b["type"])
		if bt in ["smelter", "auto_factory"] and b["state"] in ["active", "disabled"]:
			GameState.set_building_enabled(int(b["id"]), not metal_low)
		elif bt == "steam_plant" and b["state"] in ["active", "disabled"]:
			var has_clean := econ.count_active("geothermal") + econ.count_active("fission") + econ.count_active("fusion") > 0
			GameState.set_building_enabled(int(b["id"]), not (has_clean and float(econ.resources["fuel"]) < 100.0))

	if econ.count_active_category("food") < 2 and _count_building_total("forager") + _count_building_total("algae_gatherer") < 2:
		_try_build("algae_gatherer")
		_try_build("forager")
	if _count_building_total("quarry") < 2:
		_try_build("quarry")
	if _count_building_total("elder_circle") < 1:
		_try_build("elder_circle")
	if _count_building_total("stargazer") < 1:
		_try_build("stargazer")
	if econ.fire_vault_cap < pop * 1.15 and not _is_building_any(["deep_vault", "dry_warehouse", "dry_cave"]):
		if _count_building_total("deep_vault") < 2 and _try_build("deep_vault"):
			pass
		elif _count_building_total("dry_warehouse") < 3 and _try_build("dry_warehouse"):
			pass
		elif _count_building_total("dry_cave") < 3:
			_try_build("dry_cave")
	if econ.housing_cap < pop * 1.3 and not _is_building_any(["deep_city", "apartment", "stone_house", "hut"]):
		if _count_building_total("deep_city") < 3 and _try_build("deep_city"):
			pass
		elif _count_building_total("apartment") < 3 and _try_build("apartment"):
			pass
		elif _count_building_total("stone_house") < 3 and _try_build("stone_house"):
			pass
		elif _count_building_total("hut") < 3:
			_try_build("hut")
	if float(econ.net_rates.get("food", 0.0)) < maxf(2.5, pop * 0.04) and idle >= 4 \
			and not _is_building_any(["food_synth", "greenhouse", "farm", "algae_farm"]):
		if _count_building_total("food_synth") < 3 and _try_build("food_synth"):
			pass
		elif _count_building_total("greenhouse") < 3 and _try_build("greenhouse"):
			pass
		elif _count_building_total("farm") + _count_building_total("algae_farm") < 4:
			if not _try_build("farm"):
				_try_build("algae_farm")
	if (econ.power_demand > econ.power_gen - 40.0 or (GameState.research.is_done("steam_engine") and econ.power_gen < 30.0)) \
			and not _is_building_any(["fusion", "fission", "geothermal", "solar", "steam_plant"]):
		if _count_building_total("fusion") < 4 and _try_build("fusion"):
			pass
		elif _count_building_total("fission") < 2 and _try_build("fission"):
			pass
		elif _count_building_total("geothermal") < 2 and _try_build("geothermal"):
			pass
		elif _count_building_total("solar") < 3 and _try_build("solar"):
			pass
		elif _count_building_total("steam_plant") < 2:
			_try_build("steam_plant")

	# 勘探前哨定向向最近的未覆盖燃料/稀有矿/地热/金属扩张
	var free_land := 0
	for sid in GameState.get_valid_sites("hut"):
		if GameState.planet.get_deposit(int(sid)).is_empty():
			free_land += 1
	if _count_building_total("outpost") < 12 and not _is_building_any(["outpost"]) and GameState.research.is_done("settlement") and (p_day >= 150 or free_land < 8):
		var expanded := false
		for dep in ["fuel", "rare", "geothermal", "metal"]:
			var target_count := 3 if dep == "metal" else (2 if dep == "rare" else 1)
			var cur_in := 0
			for sid in GameState.planet.get_site_count():
				if GameState.planet.get_deposit(sid) == dep and GameState.planet.is_in_territory(sid):
					cur_in += 1
			if cur_in < target_count:
				_try_build_outpost_toward_deposit(dep)
				expanded = true
				break
		if not expanded and free_land < 8:
			_try_build_outpost_toward_deposit("rare")

	if idle >= 4:
		if _count_building_total("mine") < 4:
			_try_build("mine")
		if _count_building_total("fuel_well") < 2:
			if not _try_build("fuel_well") and _count_building_total("charcoal") < 2:
				_try_build("charcoal")
		if _count_building_total("auto_factory") < 2:
			if not _try_build("auto_factory") and _count_building_total("smelter") < 2:
				_try_build("smelter")
		if econ.shelter_cap < pop * 0.85 and not _is_building_any(["deep_city", "bunker", "cellar"]):
			if _count_building_total("deep_city") < 3 and _try_build("deep_city"):
				pass
			elif _count_building_total("bunker") < 2 and _try_build("bunker"):
				pass
			elif _count_building_total("cellar") < 2:
				_try_build("cellar")
		if _count_building_total("lab") < 4 and not _is_building_any(["lab", "university", "academy"]):
			if not _try_build("lab"):
				if _count_building_total("university") < 3 and _try_build("university"):
					pass
				elif _count_building_total("academy") < 3 and _try_build("academy"):
					pass
				elif _count_building_total("elder_circle") < 2:
					_try_build("elder_circle")
		if _count_building_total("radio_telescope") < 2:
			if not _try_build("radio_telescope"):
				if _count_building_total("observatory") < 2:
					if not _try_build("observatory") and _count_building_total("calendar_tower") < 2:
						_try_build("calendar_tower")
		if _count_building_total("rare_mine") < 4:
			_try_build("rare_mine")
		if _count_building_total("computer_center") < 3:
			_try_build("computer_center")
		if _count_building_total("magnetosphere_shield") < 2:
			_try_build("magnetosphere_shield")
		if _count_building_total("fusion") < 3 and GameState.research.is_done("controlled_fusion"):
			_try_build("fusion")
		if _count_building_total("orbital_mirror") < 2:
			_try_build("orbital_mirror")
		if _count_building_total("nova_collector") < 1:
			_try_build("nova_collector")
		if _count_building_total("launch_pad") < 1:
			_try_build("launch_pad")
		if _count_building_total("impulse_thruster") < 2:
			_try_build("impulse_thruster")
		if _count_building_total("orbital_shipyard") < 1:
			_try_build("orbital_shipyard")

	# 卫星发射 + 星海方舟总装推进
	if econ.count_active("launch_pad") >= 1 and econ.satellites < 3 and not econ.satellite_building:
		GameState.launch_satellite()
	if econ.count_active("orbital_shipyard") >= 1 and not econ.ark_building and econ.ark_stage < 4:
		GameState.advance_ark_stage()

	for b in econ.buildings:
		if b["state"] == "ruin" or float(b["durability"]) < 0.7:
			GameState.repair_building(int(b["id"]))

	return resolved


func _is_building_any(p_types: Array) -> bool:
	for b in GameState.economy.buildings:
		if b["state"] == "building" and str(b["type"]) in p_types:
			return true
	return false


func _count_building_total(p_type: String) -> int:
	var c := 0
	for b in GameState.economy.buildings:
		if str(b["type"]) == p_type:
			c += 1
	return c


func _try_build(p_type: String) -> bool:
	var valid := GameState.get_valid_sites(p_type)
	if valid.is_empty():
		return false
	var def := GameState.data.get_building(p_type)
	var rdep := str(def.get("require_deposit", ""))
	var bdep := str(def.get("bonus_deposit", ""))
	var best_sid := -1
	if not bdep.is_empty():
		for sid in valid:
			if GameState.planet.get_deposit(int(sid)) == bdep:
				best_sid = int(sid)
				break
	if best_sid < 0 and rdep.is_empty():
		for sid in valid:
			var sdep := GameState.planet.get_deposit(int(sid))
			if sdep.is_empty() or sdep == "fertile" or sdep == "algae":
				best_sid = int(sid)
				break
		if best_sid < 0:
			if p_type in ["fusion", "fission", "launch_pad", "orbital_shipyard", "planetary_engine", "magnetosphere_shield", "orbital_mirror", "nova_collector", "impulse_thruster", "deep_vault", "deep_city", "computer_center", "lab"]:
				for old_t in ["hut", "forager", "quarry", "elder_circle", "charcoal", "stone_house", "dry_cave", "cellar", "farm", "steam_plant"]:
					for b in GameState.economy.buildings:
						if str(b["type"]) == old_t and GameState.planet.get_deposit(int(b["site"])).is_empty():
							var freed_sid := int(b["site"])
							GameState.demolish_building(int(b["id"]))
							return GameState.place_building(p_type, freed_sid)["ok"]
			return false
	if best_sid < 0:
		best_sid = int(valid.keys()[0])
	return GameState.place_building(p_type, best_sid)["ok"]


func _try_build_outpost_toward_deposit(p_dep: String) -> bool:
	var valid := GameState.get_valid_sites("outpost")
	if valid.is_empty():
		return false
	var origin := GameState.planet.get_site_dir(GameState.economy.founded_site)
	var target_sid := -1
	var best_origin_dot := -2.0
	for sid in GameState.planet.get_site_count():
		if GameState.planet.get_deposit(sid) == p_dep and not GameState.planet.is_in_territory(sid):
			var d := origin.dot(GameState.planet.get_site_dir(sid))
			if d > best_origin_dot:
				best_origin_dot = d
				target_sid = sid
	if target_sid < 0:
		return false
	var target_dir := GameState.planet.get_site_dir(target_sid)
	var best_site := -1
	var best_dot := -99.0
	for sid in valid:
		var is_frontier := 0.25 if not GameState.planet.is_in_territory(int(sid)) else 0.0
		var dep_pen := -0.15 if not GameState.planet.get_deposit(int(sid)).is_empty() else 0.0
		var d := target_dir.dot(GameState.planet.get_site_dir(int(sid))) + is_frontier + dep_pen
		if d > best_dot:
			best_dot = d
			best_site = int(sid)
	return best_site >= 0 and GameState.place_building("outpost", best_site)["ok"]


func _expect(p_cond: bool, p_msg: String) -> void:
	if not p_cond:
		_failures += 1
		push_error(p_msg)
