extends Node
## v2 自动化游玩机器人测试：按普通难度（6000 天恒纪元 + 4000 天乱纪元）自动建设、研究、扩张与脱水，
## 输出各时代到达日供平衡校准，并验证乱纪元存活率。

var _failures: int = 0
var _era_days: Dictionary = {0: 0}


func _ready() -> void:
	_run()
	if _failures == 0:
		print("PLAYTHROUGH_BOT_TEST_OK")
	GameState.reset()
	get_tree().quit(_failures)


func _run() -> void:
	_expect(GameState.new_game("__bot_playthrough", {}, {"seed": 11}), "机器人新建普通难度宇宙失败")
	var start_site: int = GameState.get_start_candidates()[0]
	_expect(GameState.found_civilization(start_site)["ok"], "机器人确立发源地失败")

	var total_days := 10000
	var day := 0
	while day < total_days and not GameState.is_game_over():
		GameState.advance_days(5.0)
		day += 5
		_bot_decide(day)
		var era: int = GameState.research.get_current_era()
		if not _era_days.has(era):
			_era_days[era] = day

	print("BOT_REPORT era_days=%s final_day=%.0f pop=%.0f(awake=%.0f dried=%.0f) techs=%d/%d game_over='%s'" % [
		str(_era_days), GameState.game_time, GameState.economy.get_total_population(),
		GameState.economy.awake, GameState.economy.dried,
		GameState.research.completed.size(), GameState.data.tech_order.size(), GameState.get_game_over_reason()
	])

	_expect(not GameState.is_game_over(), "机器人在 10000 天内失败：%s" % GameState.get_game_over_reason())
	_expect(GameState.economy.get_total_population() >= 40.0, "10000 天后人口过低：%.0f" % GameState.economy.get_total_population())
	_expect(_era_days.has(2) and int(_era_days[2]) <= 6000, "恒纪元结束前未能进入工业时代：%s" % str(_era_days))


func _bot_decide(_p_day: int) -> void:
	# 1. 处理待决事件（优先选消耗得起的第一项，否则选免费项）
	var ev := GameState.get_pending_event()
	if not ev.is_empty():
		var choices: Array = ev.get("choices", [])
		for ch in choices:
			if GameState.economy.can_afford(ch.get("cost", {})):
				GameState.resolve_event(str(ch["id"]))
				break

	# 2. 按当前天气和预报决定清醒比例
	var cl: Dictionary = GameState.sky.get_climate()
	var sev := float(cl["severity"])
	var fc := GameState.get_forecast_view()
	var upcoming_harsh := false
	var sevs: Array = fc.get("severities", [])
	for i in mini(15, sevs.size()):
		if float(sevs[i]) > 0.65:
			upcoming_harsh = true
			break
	if sev > 0.7 or upcoming_harsh:
		GameState.set_awake_target(0.15 if GameState.economy.shelter_cap >= 40.0 else 0.0)
	elif sev > 0.34:
		GameState.set_awake_target(0.4)
	else:
		GameState.set_awake_target(1.0)

	# 3. 排队研究（优先基础、农耕、冶金、历法、电力、地下工程、计算机）
	if GameState.research.queue.size() < 2:
		var astro := float(GameState.economy.resources.get("astro_data", 0.0))
		for tid in GameState.data.tech_order:
			if GameState.research.can_queue(tid, astro)["ok"]:
				GameState.queue_research(tid)
				if GameState.research.queue.size() >= 2:
					break

	# 4. 建造决策（优先食物、石材、住房、库容、科研、矿业、电力）
	var econ = GameState.economy
	var pop := econ.get_total_population()
	var idle := int(econ.get_population_view()["idle"])

	if econ.count_active_category("food") < 2 and _count_building_total("forager") + _count_building_total("algae_gatherer") < 2:
		_try_build("algae_gatherer")
		_try_build("forager")
	if _count_building_total("quarry") < 1:
		_try_build("quarry")
	if _count_building_total("elder_circle") < 1:
		_try_build("elder_circle")
	if _count_building_total("stargazer") < 1:
		_try_build("stargazer")
	if econ.vault_cap < pop * 1.1:
		if not _try_build("deep_vault"):
			if not _try_build("dry_warehouse"):
				_try_build("dry_cave")
	if econ.housing_cap < pop * 1.15:
		if not _try_build("apartment"):
			if not _try_build("stone_house"):
				_try_build("hut")
	if float(econ.net_rates.get("food", 0.0)) < 2.0 and idle >= 4:
		if not _try_build("food_synth"):
			if not _try_build("greenhouse"):
				if not _try_build("farm"):
					_try_build("algae_farm")
	if econ.power_demand > econ.power_gen - 5.0:
		if not _try_build("fusion"):
			if not _try_build("fission"):
				if not _try_build("geothermal"):
					if not _try_build("solar"):
						_try_build("steam_plant")
	if idle >= 6:
		if _count_building_total("mine") < 2:
			_try_build("mine")
		if _count_building_total("fuel_well") < 2:
			if not _try_build("fuel_well") and _count_building_total("charcoal") < 2:
				_try_build("charcoal")
		if _count_building_total("smelter") < 2:
			_try_build("smelter")
		if _count_building_total("bunker") < 2 and econ.shelter_cap < pop * 0.5:
			_try_build("bunker")
		if _count_building_total("lab") < 2:
			if not _try_build("lab"):
				if not _try_build("university"):
					if not _try_build("academy"):
						_try_build("elder_circle")
		if _count_building_total("observatory") < 1:
			if not _try_build("observatory"):
				_try_build("calendar_tower")
		if _count_building_total("village") < 2 and pop > 80.0:
			_try_build("village")
		if _count_building_total("rare_mine") < 2:
			_try_build("rare_mine")
		if _count_building_total("computer_center") < 2:
			_try_build("computer_center")

	# 修复受损建筑
	for b in econ.buildings:
		if b["state"] == "ruin" or float(b["durability"]) < 0.65:
			GameState.repair_building(int(b["id"]))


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
	var bdep := str(def.get("bonus_deposit", ""))
	var best_sid := int(valid.keys()[0])
	if not bdep.is_empty():
		for sid in valid:
			if GameState.planet.get_deposit(int(sid)) == bdep:
				best_sid = int(sid)
				break
	return GameState.place_building(p_type, best_sid)["ok"]


func _expect(p_cond: bool, p_msg: String) -> void:
	if not p_cond:
		_failures += 1
		push_error(p_msg)
