class_name AlertEngine
extends RefCounted
## v2.0 去预设事件 · 信息主权物理告警引擎：
## 严格遵循软迷雾与现实合理化：
## - L0（未建温度站前）：仅基于首都/联网有人的定性人体冷热感知（绝不提前泄露精确 °C 或未监测区秘密）；
## - L1（建成并联网温度站/辐射站后）：升级精确 °C / mSv/h 读数与降效百分比；
## - L2（轨道超算 + 集合预报）：趋势与致死红线提前预警；
## - 新增：断网失联区域告警、在途探险队失联告警。

const CubeSphereMapScript = preload("res://scripts/sim/cube_sphere_map.gd")

var active_alerts: Array = []
var history: Array = []
var _last_posted_day: Dictionary = {}


func reset() -> void:
	active_alerts.clear()
	history.clear()
	_last_posted_day.clear()


func evaluate(p_day: float, p_alert_tier: int, _p_sky_climate: Dictionary, p_forecast: Dictionary,
		p_map: CubeSphereMapScript, p_sim, p_net) -> Array:
	active_alerts.clear()
	var newly_posted: Array = []
	if p_map == null or p_sim == null:
		return newly_posted

	var cap_blk := p_map.capital_block_id
	var has_cap := cap_blk >= 0 and cap_blk < CubeSphereMapScript.TOTAL_BLOCKS
	var cap_temp := p_map.blk_temp_c[cap_blk] if has_cap else 18.0
	var cap_rad := p_map.blk_rad_msv[cap_blk] if has_cap else 0.4
	var quant_temp := has_cap and p_map.has_quantitative_temp(cap_blk)
	var quant_rad := has_cap and p_map.has_quantitative_rad(cap_blk)

	# 1. 首都与已监测区温/辐告警（严格按是否建成联网温度站/辐射站分层表述）
	if cap_temp < 2.0:
		var lvl := "critical" if cap_temp < -20.0 else "warn"
		var txt := ""
		if not quant_temp:
			txt = "首都居民反映寒意刺骨、河面开始结冰，露天作业明显变慢。" if cap_temp > -18.0 else "人们惊恐回报严寒逼近极限，未保温居所随时可能失守！"
		else:
			var eff_drop := int(roundf(clampf((4.0 - cap_temp) * 2.5, 5.0, 90.0)))
			txt = "首都区块室外 %.1f°C，未接调温网建筑将迅速降温并降效约 %d%%。" % [cap_temp, eff_drop]
		_push("cold", lvl, 1 if quant_temp else 0, txt, p_day, newly_posted)
	elif cap_temp > 36.0:
		var lvl := "critical" if cap_temp > 56.0 else "warn"
		var txt := ""
		if not quant_temp:
			txt = "工匠反映烈日灼人、河道水面萎缩，露天劳作效率下降。" if cap_temp < 54.0 else "滚烫热浪席卷首都，浅水迅速蒸发，建筑内温持续飙升！"
		else:
			var eff_drop := int(roundf(clampf((cap_temp - 34.0) * 2.8, 5.0, 90.0)))
			txt = "首都区块室外 %.1f°C，请确保热泵与蒸发冷却塔水电充足，否则建筑内温将突破毁损线（降效约 %d%%）。" % [cap_temp, eff_drop]
		_push("heat", lvl, 1 if quant_temp else 0, txt, p_day, newly_posted)

	if cap_rad > 2.5:
		var lvl := "critical" if cap_rad > 8.0 else "warn"
		var txt := "人们出现不明眩晕与皮肤灼痛，露天作业风险骤增。" if not quant_rad \
			else "首都辐射监测读数 %.2f mSv/h（超安全线 2.5），精密设施与户外搬运降效。" % cap_rad
		_push("rad", lvl, 1 if quant_rad else 0, txt, p_day, newly_posted)

	# 2. 指挥中心与生存红线告警
	if p_sim.cc_awake_commanders <= 2:
		_push("cc_cmd", "critical", p_alert_tier,
			"指挥中心仅余 %d 名清醒指挥员（另有 %d 人内置脱水）！最后 1 人倒下即文明终结。" % [
				p_sim.cc_awake_commanders, p_sim.cc_dehydrated_commanders
			], p_day, newly_posted)
	if p_sim.food_days_left < 3.0:
		var txt := "聚落口粮见底，人们报告即将断炊！" if p_alert_tier <= 0 \
			else "口粮仅够维持约 %.1f 天，个人随身缓存耗尽将直接饿死！" % p_sim.food_days_left
		_push("low_food", "critical", p_alert_tier, txt, p_day, newly_posted)
	if p_sim.water_days_left < 3.0:
		var txt := "蓄水见底，居民饮水与生产供水告急！" if p_alert_tier <= 0 \
			else "可用液态水仅够维持约 %.1f 天！" % p_sim.water_days_left
		_push("low_water", "critical", p_alert_tier, txt, p_day, newly_posted)
	if p_sim.damaged_building_count > 0:
		_push("dmg_bldg", "warn", p_alert_tier,
			"当前有 %d 座设施损坏停运（内部物资已毁），正由所属网络中心消耗建材派修。" % p_sim.damaged_building_count,
			p_day, newly_posted)

	# 3. 通信断网失联、阻路残骸与停电告警
	if p_net != null:
		if p_net.disconnected_building_count > 0:
			_push("comm_lost", "warn", p_alert_tier,
				"有 %d 座远方设施与首都通信中断（失联态禁止手动操控，当前完全依赖当地网络中心本地自动化预案运行）。" % p_net.disconnected_building_count,
				p_day, newly_posted)
		if p_net.wreck_count > 0:
			_push("wrecks", "warn", p_alert_tier,
				"路网上有 %d 处移动小建筑残骸阻塞通道，%s。" % [
					p_net.wreck_count,
					"部分维修队因环境超限已自动暂缓出动" if p_net.paused_repair_count > 0 else "网络中心正消耗材料派修清障"
				], p_day, newly_posted)
		if p_net.power_blackout_hubs > 0:
			_push("blackout", "critical", p_alert_tier,
				"警告：%d 座电网中心停电停摆！请启动应急人力发电机或待日照恢复太阳能完成黑启动。" % p_net.power_blackout_hubs,
				p_day, newly_posted)

	# 4. L2 集合预报趋势与红线预警（仅在已有望远镜观测预报时触发）
	if p_alert_tier >= 2 and not p_forecast.is_empty() and int(p_forecast.get("available", 0)) > 0:
		var rel_max := int(p_forecast.get("reliable_max_days", 0))
		var temps: Array = p_forecast.get("temperatures", [])
		var check_n := mini(maxi(12, rel_max), temps.size())
		var min_f := 999.0
		var max_f := -999.0
		var min_d := -1
		var max_d := -1
		for i in check_n:
			var ft := float(temps[i])
			if ft < min_f:
				min_f = ft
				min_d = i + 1
			if ft > max_f:
				max_f = ft
				max_d = i + 1
		if min_f < -22.0 and min_d > 0:
			_push("l2_cold", "warn", 2,
				"L2 集合预警：约 +%d 天气温或跌至 %.1f°C（可信窗 %s），建议提前启动保温加固或配置极寒龟缩预案。" % [
					min_d, min_f, str(p_forecast.get("reliable_text", ""))
				], p_day, newly_posted)
		if max_f > 56.0 and max_d > 0:
			_push("l2_heat", "warn", 2,
				"L2 集合预警：约 +%d 天气温或升至 %.1f°C（可信窗 %s），请提前保障冷却塔供水！" % [
					max_d, max_f, str(p_forecast.get("reliable_text", ""))
				], p_day, newly_posted)
		var cat_d := int(p_forecast.get("catastrophe_day", -1))
		if cat_d > 0:
			_push("l2_cat", "critical", 2,
				"L2 轨道红线：集合成员在约 +%d 天探测到撞星风险，建议切至「短中期高精度」并准备轨道修正！" % cat_d,
				p_day, newly_posted)

	return newly_posted


func _push(p_id: String, p_level: String, p_tier: int, p_text: String, p_day: float, p_newly: Array) -> void:
	var item := {"id": p_id, "level": p_level, "tier": p_tier, "text": p_text, "day": int(floor(p_day))}
	active_alerts.append(item)
	var prev_day := float(_last_posted_day.get(p_id, -999.0))
	if p_day - prev_day >= 8.0:
		_last_posted_day[p_id] = p_day
		history.append({"day": int(floor(p_day)), "level": p_level, "text": p_text})
		while history.size() > 60:
			history.pop_front()
		p_newly.append(item)
