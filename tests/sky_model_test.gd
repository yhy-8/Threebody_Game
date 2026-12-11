extends Node
## v4 天空模型回归：400 天单星保护期、无缝接入纯四体、真实恒星融合与新星能浪、
## 磁层护盾与轨道镜调制、撞星预报与引擎避撞、跨星系跃迁与存档往返。

const SkyModelScript = preload("res://scripts/sim/sky_model.gd")

var _failures: int = 0


func _ready() -> void:
	_test_ephemeris_period_and_transition()
	_test_seasons_and_4d_climate()
	_test_determinism_and_forecast()
	_test_star_merger_nova_and_defenses()
	_test_planet_impact_evasion_and_system_jump()
	_test_screening_and_save_roundtrip()
	_test_severity()
	if _failures == 0:
		print("SKY_MODEL_TEST_OK")
	get_tree().quit(_failures)


func _test_ephemeris_period_and_transition() -> void:
	var sky = SkyModelScript.new()
	sky.configure(5, 0, 1200.0)
	var eph = sky.ephemeris
	var start: Array = eph.planet_state_at(100.0)
	var after_year: Array = eph.planet_state_at(500.0)
	_expect((start[0] as Vector3).distance_to(after_year[0]) < 0.3, "行星公转周期不等于 400 天")
	# 远星在转换时刻无径向速度且解析速度与数值导数自洽
	var snapshot: Array = eph.snapshot_at(1200.0)
	for index in [1, 2]:
		var body: Dictionary = snapshot[index]
		var r: Vector3 = body["position"]
		var v: Vector3 = body["velocity"]
		_expect(absf(r.normalized().dot(v.normalized())) < 0.01, "远星 %d 转换时刻有径向速度" % index)
	var a: Array = eph.snapshot_at(600.0)
	var b: Array = eph.snapshot_at(600.01)
	for index in 4:
		var numeric: Vector3 = ((b[index]["position"] as Vector3) - (a[index]["position"] as Vector3)) / 0.01
		var analytic: Vector3 = a[index]["velocity"]
		_expect(numeric.distance_to(analytic) < 0.02 + analytic.length() * 0.01, "天体 %d 星历速度与位置不一致" % index)
	# 推进跨越转换点：位置连续并无缝进入纯四体
	sky.live.step = 1200 * 20 - 2
	sky.live.phase = "STABLE"
	eph.fill_state(float(sky.live.step) * 0.05, sky.live.pos, sky.live.vel)
	var before: Vector3 = sky.live.pos[3]
	sky.step()
	sky.step()
	sky.step()
	_expect(sky.is_chaotic(), "到达转换日后没有进入纯四体乱纪元")
	_expect((sky.live.pos[3] as Vector3).distance_to(before) < 1.0, "转换时行星位置跳变")


func _test_seasons_and_4d_climate() -> void:
	var sky = SkyModelScript.new()
	sky.configure(11, 0, 1200.0)
	var lowest := 999.0
	var highest := -999.0
	var total := 0.0
	var max_tide := 0.0
	for _day in 400:
		for _s in 20:
			sky.step()
		lowest = minf(lowest, sky.live.temperature)
		highest = maxf(highest, sky.live.temperature)
		total += sky.live.temperature
		max_tide = maxf(max_tide, float(sky.get_climate()["tide"]))
	var mean := total / 400.0
	_expect(mean > 14.0 and mean < 22.0, "恒纪元年均温偏离预期：%.2f" % mean)
	_expect(lowest > -25.0 and lowest < -3.0, "寒季最低温不在有痛感区间：%.1f" % lowest)
	_expect(highest > 42.0 and highest < 65.0, "炎季最高温不在预期区间：%.1f" % highest)
	_expect(max_tide > 1.4, "四维气候潮汐力未随轨道近日点波动：%.2f" % max_tide)
	_expect(sky.get_phenomenon()["title"].begins_with("恒纪元"), "恒纪元阶段天象名称错误")


func _test_determinism_and_forecast() -> void:
	var first = SkyModelScript.new()
	var second = SkyModelScript.new()
	first.configure(42, 1, 30.0)
	second.configure(42, 1, 30.0)
	first.fill_forecast_now()
	var forecast: Dictionary = first.get_forecast(400)
	_expect(int(forecast["available"]) >= 100, "预报缓冲未填充")
	var target_day := mini(180, int(forecast["available"]))
	var predicted := -1.0
	for index in (forecast["days"] as Array).size():
		if int(forecast["days"][index]) == target_day:
			predicted = float(forecast["temperatures"][index])
	for _day in target_day:
		for _s in 20:
			first.step()
			second.step()
	_expect(first.is_chaotic(), "确定性测试未进入乱纪元")
	_expect(first.live.pos == second.live.pos, "同一种子两次推进结果不一致")
	if first.get_catastrophe().is_empty():
		_expect(absf(predicted - first.live.temperature) < 1e-3, "预报温度与实际推进结果不一致：%f vs %f" % [predicted, first.live.temperature])
	first.set_engine("prograde", 2.0)
	_expect(int(first.get_forecast(400)["available"]) == 0, "推力改变后预报未失效")


func _test_star_merger_nova_and_defenses() -> void:
	var sky = SkyModelScript.new()
	sky.configure(99, 0, 0.0)
	# 构造两颗恒星即将正面碰撞、行星位于安全观测距的物理场景
	sky.live.pos[0] = Vector3(-22.0, 0.0, 0.0)
	sky.live.vel[0] = Vector3(4.0, 0.0, 0.0)
	sky.live.pos[1] = Vector3(22.0, 0.0, 0.0)
	sky.live.vel[1] = Vector3(-4.0, 0.0, 0.0)
	sky.live.pos[2] = Vector3(0.0, 0.0, 720.0)
	sky.live.vel[2] = Vector3(1.2, 0.0, 0.0)
	sky.live.pos[3] = Vector3(0.0, 0.0, -240.0)
	sky.live.vel[3] = Vector3(3.0, 0.0, 0.0)
	var sum_mass := float(sky.live.masses[0] + sky.live.masses[1])
	var sum_mom: Vector3 = sky.live.vel[0] * sky.live.masses[0] + sky.live.vel[1] * sky.live.masses[1]

	for _d in 14:
		for _s in 20:
			sky.step()

	_expect(sky.get_alive_star_count() == 2, "恒星正面碰撞后存活恒星数应变为 2，实际：%d" % sky.get_alive_star_count())
	_expect(sky.live.merger_count == 1, "恒星融合计数未递增")
	_expect(absf(float(sky.live.masses[0]) - sum_mass) < 0.01, "融合恒星质量未守恒")
	_expect((sky.live.vel[0] * sky.live.masses[0]).distance_to(sum_mom) < 120.0, "融合恒星动量严重偏离")
	var events := sky.pop_cosmic_events()
	var saw_merger_evt := false
	for ev in events:
		if str(ev["kind"]) == "merger":
			saw_merger_evt = true
	_expect(saw_merger_evt, "恒星碰撞融合未产生实时宇宙事件")
	var raw_cl := sky.get_climate()
	_expect(float(raw_cl["raw_radiation"]) > 8.0 and float(raw_cl["nova_rad"]) > 5.0, "恒星碰撞新星能浪未抵达行星：%s" % str(raw_cl))

	# 启用满级磁层护盾与轨道遮阳镜后，有效辐射与入射热流显著衰减
	sky.set_planetary_defenses("shade", 1.0, 1.0)
	var def_cl := sky.get_climate()
	_expect(float(def_cl["radiation"]) < float(def_cl["raw_radiation"]) * 0.15, "磁层护盾未有效衰减新星辐射")
	_expect(float(def_cl["flux"]) < float(def_cl["raw_flux"]) * 0.40, "轨道遮阳镜未有效削减新星热流")


func _test_planet_impact_evasion_and_system_jump() -> void:
	var sky = SkyModelScript.new()
	sky.configure(123, 0, 0.0)
	# 构造行星直扑主星的撞星危机
	sky.live.pos[0] = Vector3.ZERO
	sky.live.vel[0] = Vector3.ZERO
	sky.live.pos[1] = Vector3(900.0, 0.0, 0.0)
	sky.live.vel[1] = Vector3(0.0, 0.0, 1.0)
	sky.live.pos[2] = Vector3(-950.0, 0.0, 0.0)
	sky.live.vel[2] = Vector3(0.0, 0.0, -1.0)
	sky.live.pos[3] = Vector3(240.0, 0.0, 0.0)
	sky.live.vel[3] = Vector3(-1.2, 0.0, 0.12)
	sky.invalidate_forecast()
	sky.fill_forecast_now()
	var fc := sky.get_forecast(200)
	_expect(str(fc["catastrophe"]) == SkyModelScript.CATASTROPHE_COLLISION and int(fc["catastrophe_day"]) > 0, "雷达未探测到即将发生的行星撞星：%s" % str(fc))

	var preview := sky.evaluate_maneuver_preview("evade_star", 3.0, 180)
	_expect(bool(preview["averted_impact"]), "行星发动机紧急避撞预演未能规避撞星：%s" % str(preview))

	# 跨星系跃迁：保持全局历法推进且切换为第 2 恒星系
	sky.live.step = 2000 * 20
	var jump_rep := sky.enter_new_star_system(88888, 180.0)
	_expect(bool(jump_rep["ok"]), "跨星系跃迁失败")
	_expect(sky.star_system_index == 2, "跨星系跃迁后星系序号应为 2")
	_expect(absf(sky.get_day() - 2000.0) < 0.1, "跨星系跃迁不应重置全局历法天数")
	_expect(sky.get_alive_star_count() == 3, "新恒星系应恢复 3 颗活跃恒星")


func _test_screening_and_save_roundtrip() -> void:
	var sky = SkyModelScript.new()
	var report: Dictionary = sky.create(77, 600.0)
	_expect(bool(report["ok"]), "标准保护期种子筛选失败：%s" % str(report))
	sky.configure(77, int(report["candidate"]), 20.0)
	sky.set_planetary_defenses("focus", 0.5, 0.75)
	for _day in 60:
		for _s in 20:
			sky.step()
	_expect(sky.is_chaotic(), "存档测试未进入乱纪元")
	var encoded := JSON.stringify(sky.get_state(), "", true, true)
	var restored = SkyModelScript.new()
	_expect(restored.load_state(JSON.parse_string(encoded)), "v4 天空状态读档失败")
	_expect(restored.mirror_mode == "focus" and is_equal_approx(restored.shield_strength, 0.75), "防卫状态读档丢失")
	for _day in 50:
		for _s in 20:
			sky.step()
			restored.step()
	_expect(sky.live.pos == restored.live.pos, "读档后轨迹与原轨迹不一致")
	_expect(not SkyModelScript.validate_state({"version": 2}), "旧版 v2 天空状态未被拒绝")


func _test_severity() -> void:
	var calm: Dictionary = SkyModelScript.severity_of(20.0, 1.0)
	_expect(calm["level"] == "habitable" and float(calm["severity"]) == 0.0, "宜居温度被判为严酷")
	var cold: Dictionary = SkyModelScript.severity_of(-25.0, 1.0)
	_expect(cold["dominant"] == "cold" and is_equal_approx(float(cold["severity"]), 1.0), "严寒严酷度错误")
	var heat: Dictionary = SkyModelScript.severity_of(100.0, 1.0)
	_expect(heat["level"] == "cataclysm", "酷热浩劫等级错误")


func _expect(p_condition: bool, p_message: String) -> void:
	if not p_condition:
		_failures += 1
		push_error(p_message)
