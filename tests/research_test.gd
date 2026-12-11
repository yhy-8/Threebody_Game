extends Node
## v2 科技树与进度回归：研究队列、积累知识、时代门槛、历法失效规则、目标、事件与遗迹。

const GameDataScript = preload("res://scripts/sim/game_data.gd")
const SkyModelScript = preload("res://scripts/sim/sky_model.gd")
const PlanetMapScript = preload("res://scripts/sim/planet_map.gd")
const EconomyScript = preload("res://scripts/sim/economy.gd")
const ResearchScript = preload("res://scripts/sim/research.gd")
const ProgressionScript = preload("res://scripts/sim/progression.gd")

var _failures: int = 0


func _ready() -> void:
	_test_research_and_forecast_horizons()
	_test_progression_objectives_events_ruins()
	if _failures == 0:
		print("RESEARCH_PROGRESSION_TEST_OK")
	get_tree().quit(_failures)


func _test_research_and_forecast_horizons() -> void:
	var data = GameDataScript.new()
	_expect(data.load_all(), "数据加载失败")
	var res = ResearchScript.new()
	res.setup(data)

	# 队列为空时存入积累知识
	res.add_knowledge(25.0)
	_expect(is_equal_approx(res.banked, 25.0), "积累知识未保存")
	# 仰望星空需要 15 天象数据
	_expect(not res.queue_tech("stargazing", 5.0)["ok"], "天象数据不足时不应允许排队")
	var q: Dictionary = res.queue_tech("stargazing", 20.0)
	_expect(q["ok"] and is_equal_approx(float(q["astro_cost"]), 15.0), "仰望星空排队失败")
	_expect(is_equal_approx(res.banked, 0.0) and is_equal_approx(float(res.progress["stargazing"]), 25.0), "积累知识未自动注入新队列")
	var done: Array[String] = res.add_knowledge(100.0)
	_expect("stargazing" in done and res.is_done("stargazing"), "仰望星空未完成")
	_expect(int(res.get_forecast_horizon(false, 0, 0)["days"]) == 40, "仰望星空恒纪元预报应为 40 天")

	# 时代 1 门槛（需原始 3 项 + 物理跃迁门槛 era1_ready）
	_expect(not res.is_era_unlocked(1), "原始时代未满 3 项不应解锁农耕时代")
	res.queue_tech("stone_tools", 0.0)
	res.queue_tech("fire_taming", 0.0)
	res.add_knowledge(400.0)
	_expect(not res.is_era_unlocked(1), "未满足现实里程碑 era1_ready 时不应解锁农耕时代")
	res.set_milestone("era1_ready", true)
	_expect(res.is_era_unlocked(1), "满足科技数与 era1_ready 后应解锁农耕时代")

	# 历法：恒纪元 400 天，乱纪元失效为 0 天；人列计算机临时提供 90 天预报
	res.queue_tech("calendar", 100.0)
	res.add_knowledge(600.0)
	_expect(int(res.get_forecast_horizon(false, 0, 0)["days"]) == 400, "历法恒纪元预报应为 400 天")
	var chaos_fc: Dictionary = res.get_forecast_horizon(true, 0, 0, 0.0)
	_expect(int(chaos_fc["days"]) == 0 and bool(chaos_fc["calendar_broken"]), "乱纪元中历法应显示失效")
	var hc_fc: Dictionary = res.get_forecast_horizon(true, 0, 0, 90.0)
	_expect(int(hc_fc["days"]) == 90 and not bool(hc_fc["calendar_broken"]), "人列计算机应提供 90 天临时预报")

	# 计算机 + 2 座计算中心 + 3 颗卫星 + 混沌数值方法
	res.completed["computing"] = true
	res.completed["chaos_numerics"] = true
	var late_fc: Dictionary = res.get_forecast_horizon(true, 2, 3, 0.0)
	_expect(int(late_fc["days"]) == int(roundf((95.0 + 40.0 + 45.0) * 1.5)), "后期乱纪元预报长度错误：%d" % int(late_fc["days"]))


func _test_progression_objectives_events_ruins() -> void:
	var data = GameDataScript.new()
	data.load_all()
	var sky = SkyModelScript.new()
	sky.configure(2026, 0, 6000.0)
	var map = PlanetMapScript.new()
	map.generate(2026)
	var econ = EconomyScript.new()
	econ.setup(data, map)
	var res = ResearchScript.new()
	res.setup(data)
	var prog = ProgressionScript.new()
	prog.setup(data)

	var ruin_site: int = map.get_ruin_sites()[0]
	econ.found_civilization(ruin_site, 10.0)
	var step_out: Dictionary = prog.step(0.25, 1.0, sky, map, econ, res)
	_expect(prog.objectives_done.has("found_civ"), "定都目标未自动完成")

	# 发掘前代遗迹
	var exc: Dictionary = prog.excavate_ruin(ruin_site, 2.0, map, econ, res)
	_expect(exc["ok"], "疆域内遗迹发掘失败：%s" % str(exc))
	_expect(res.banked > 50.0, "发掘遗迹未给予知识奖励")
	_expect(not prog.excavate_ruin(ruin_site, 3.0, map, econ, res)["ok"], "同一遗迹不应重复发掘")

	# 事件结算失败时保持待决且不扣费
	prog.pending_event = data.events["nomad_tribe"].duplicate(true)
	econ.resources["food"] = 10.0
	var fail_res: Dictionary = prog.resolve_event("accept", 10.0, econ, res)
	_expect(not fail_res["ok"] and not prog.pending_event.is_empty(), "资源不足时事件不应被消耗")
	_expect(is_equal_approx(float(econ.resources["food"]), 10.0), "结算失败不应扣费")
	var ok_res: Dictionary = prog.resolve_event("decline", 10.0, econ, res)
	_expect(ok_res["ok"] and prog.pending_event.is_empty(), "免费事件选项应正常结算")

	# 存档往返
	var s_prog := JSON.stringify(prog.get_state())
	var prog2 = ProgressionScript.new()
	prog2.setup(data)
	_expect(prog2.load_state(JSON.parse_string(s_prog)), "进度系统读档失败")
	_expect(prog2.ruins_excavated == prog.ruins_excavated, "读档后遗迹记录不一致")


func _expect(p_condition: bool, p_message: String) -> void:
	if not p_condition:
		_failures += 1
		push_error(p_message)
