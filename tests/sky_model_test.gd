extends Node
## v2 天空模型回归：星历周期、转换连续性、确定性、预报一致性、生存窗口、季节与存档往返。

const SkyModelScript = preload("res://scripts/sim/sky_model.gd")

var _failures: int = 0


func _ready() -> void:
	_test_ephemeris_period_and_transition()
	_test_seasons_and_mean()
	_test_determinism_and_forecast()
	_test_guarantee_and_save_roundtrip()
	_test_severity()
	if _failures == 0:
		print("SKY_MODEL_TEST_OK")
	get_tree().quit(_failures)


func _test_ephemeris_period_and_transition() -> void:
	var sky = SkyModelScript.new()
	sky.configure(5, 0, 3000.0)
	var eph = sky.ephemeris
	var start: Array = eph.planet_state_at(100.0)
	var after_year: Array = eph.planet_state_at(1100.0)
	_expect((start[0] as Vector3).distance_to(after_year[0]) < 0.3, "行星公转周期不等于 1000 天")
	# 远星在转换时刻为圆轨道速度
	var snapshot: Array = eph.snapshot_at(3000.0)
	for index in [1, 2]:
		var body: Dictionary = snapshot[index]
		var r: Vector3 = body["position"]
		var v: Vector3 = body["velocity"]
		var expected := sqrt((float(snapshot[0]["mass"]) + float(body["mass"])) / r.length())
		_expect(absf(v.length() - expected) / expected < 0.01, "远星 %d 转换时刻不是圆轨道速度" % index)
		_expect(absf(r.normalized().dot(v.normalized())) < 0.01, "远星 %d 转换时刻有径向速度" % index)
	# 数值导数与解析速度一致（星历速度自洽）
	var a: Array = eph.snapshot_at(1500.0)
	var b: Array = eph.snapshot_at(1500.01)
	for index in 4:
		var numeric: Vector3 = ((b[index]["position"] as Vector3) - (a[index]["position"] as Vector3)) / 0.01
		var analytic: Vector3 = a[index]["velocity"]
		_expect(numeric.distance_to(analytic) < 0.02 + analytic.length() * 0.01, "天体 %d 星历速度与位置不一致" % index)
	# 推进跨越转换点：位置连续
	sky.live.step = 3000 * 20 - 2
	sky.live.phase = "STABLE"
	eph.fill_state(float(sky.live.step) * 0.05, sky.live.pos, sky.live.vel)
	var before: Vector3 = sky.live.pos[3]
	sky.step()
	sky.step()
	sky.step()
	_expect(sky.is_chaotic(), "到达转换日后没有进入乱纪元")
	_expect((sky.live.pos[3] as Vector3).distance_to(before) < 1.0, "转换时行星位置跳变")


func _test_seasons_and_mean() -> void:
	var sky = SkyModelScript.new()
	sky.configure(11, 0, 6000.0)
	var lowest := 999.0
	var highest := -999.0
	var total := 0.0
	for _day in 1000:
		for _s in 20:
			sky.step()
		lowest = minf(lowest, sky.live.temperature)
		highest = maxf(highest, sky.live.temperature)
		total += sky.live.temperature
	var mean := total / 1000.0
	_expect(mean > 16.0 and mean < 19.5, "恒纪元年均温偏离 17.5°C：%.2f" % mean)
	_expect(lowest > -8.0 and lowest < 5.0, "寒季最低温不在预期范围：%.1f" % lowest)
	_expect(highest > 35.0 and highest < 48.0, "炎季最高温不在预期范围：%.1f" % highest)
	_expect(sky.get_phenomenon()["title"].begins_with("恒纪元"), "恒纪元阶段天象名称错误")


func _test_determinism_and_forecast() -> void:
	var first = SkyModelScript.new()
	var second = SkyModelScript.new()
	first.configure(42, 1, 30.0)
	second.configure(42, 1, 30.0)
	first.fill_forecast_now()
	var forecast: Dictionary = first.get_forecast(400)
	_expect(int(forecast["available"]) == 400, "预报缓冲未填满")
	var target_day := 300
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
		_expect(absf(predicted - first.live.temperature) < 1e-4, "预报温度与实际推进结果不一致：%f vs %f" % [predicted, first.live.temperature])
	# 改变推力会使预报失效并重建
	first.set_engine("prograde", 2.0)
	_expect(int(first.get_forecast(400)["available"]) == 0, "推力改变后预报未失效")


func _test_guarantee_and_save_roundtrip() -> void:
	var sky = SkyModelScript.new()
	var report: Dictionary = sky.create(77, 20.0)
	_expect(bool(report["ok"]), "未找到满足生存窗口的候选：%s" % report)
	for _day in 60:
		for _s in 20:
			sky.step()
	_expect(sky.is_chaotic(), "存档测试未进入乱纪元")
	var encoded := JSON.stringify(sky.get_state(), "", true, true)
	var restored = SkyModelScript.new()
	_expect(restored.load_state(JSON.parse_string(encoded)), "天空状态读档失败")
	for _day in 50:
		for _s in 20:
			sky.step()
			restored.step()
	_expect(sky.live.pos == restored.live.pos, "读档后轨迹与原轨迹不一致")
	_expect(not SkyModelScript.validate_state({"version": 1}), "残缺天空状态未被拒绝")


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
