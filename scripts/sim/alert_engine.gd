class_name AlertEngine
extends RefCounted
## v5 去预设事件 · 三层科技联动告警引擎：
## L0（蒙昧定性）→ L1（测温/仪器定量）→ L2（集合预报趋势与致死红线）。
## 严禁脚本预设事件，所有告警 100% 由真实物理环境、四体集合预报、六大网络与生存阈值自动触发。

const CubeSphereMapScript = preload("res://scripts/sim/cube_sphere_map.gd")

var active_alerts: Array = []   # [{id, level, tier, text, day}]
var history: Array = []         # [{day, level, text}]
var _last_posted_day: Dictionary = {}


func reset() -> void:
	active_alerts.clear()
	history.clear()
	_last_posted_day.clear()


func evaluate(p_day: float, p_alert_tier: int, p_sky_climate: Dictionary, p_forecast: Dictionary,
		p_map: CubeSphereMapScript, p_sim, p_net) -> Array:
	active_alerts.clear()
	var newly_posted: Array = []
	var temp := float(p_sky_climate.get("temperature", 18.0))
	var rad := float(p_sky_climate.get("radiation", 0.5))

	# 1. 极端低温/高温与辐射告警（严格按 L0 / L1 科技层次表述）
	if temp < 2.0:
		var lvl := "critical" if temp < -20.0 else "warn"
		var txt := ""
		if p_alert_tier <= 0:
			txt = "人们反映寒意刺骨、河面开始封冻，露天作业与搬运明显变慢。" if temp > -18.0 else "人们惊恐回报严寒已至绝境，多处简易居所与道路搬运濒临失守！"
		else:
			var eff_drop := int(roundf(clampf((4.0 - temp) * 2.5, 5.0, 90.0)))
			txt = "全球均温 %.1f°C（冻结区块 %d），未伴热建筑效率下降约 %d%%；跌破 -22°C 将致基础居所损毁。" % [
				temp, p_map.global_frozen_blocks, eff_drop
			]
		_push("cold", lvl, p_alert_tier, txt, p_day, newly_posted)
	elif temp > 36.0:
		var lvl := "critical" if temp > 56.0 else "warn"
		var txt := ""
		if p_alert_tier <= 0:
			txt = "工匠反映烈日灼人、河道水面迅速收窄，田地与搬运效率下降。" if temp < 54.0 else "滚烫热浪席卷地表，浅水干涸，未加固建筑随时可能热毁！"
		else:
			var eff_drop := int(roundf(clampf((temp - 34.0) * 2.8, 5.0, 90.0)))
			txt = "全球均温 %.1f°C（干枯区块 %d），蒸发加剧、农田与工业降效约 %d%%；突破 58°C 将致基础居所损毁。" % [
				temp, p_map.global_dry_blocks, eff_drop
			]
		_push("heat", lvl, p_alert_tier, txt, p_day, newly_posted)

	if rad > 2.5:
		var lvl := "critical" if rad > 8.0 else "warn"
		var txt := "人们出现不明眩晕与灼痛，露天作业风险骤增。" if p_alert_tier <= 0 \
			else "辐射读数 %.2f mSv/h（超安全线 2.5），精密设施与户外运输降效。" % rad
		_push("rad", lvl, p_alert_tier, txt, p_day, newly_posted)

	# 2. 指挥中心与生存红线告警
	if p_sim != null:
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
				else "可用液态水仅够维持约 %.1f 天（当前降雨区块 %d / 结冰区块 %d）！" % [
					p_sim.water_days_left, p_map.global_rain_blocks, p_map.global_frozen_blocks
				]
			_push("low_water", "critical", p_alert_tier, txt, p_day, newly_posted)
		if p_sim.damaged_building_count > 0:
			_push("dmg_bldg", "warn", p_alert_tier,
				"当前有 %d 座设施处于环境损坏停运状态（内部物资已毁），请通过网络中心派修。" % p_sim.damaged_building_count,
				p_day, newly_posted)

	# 3. 六大网络阻路 / 维修安全暂缓 / 停电告警
	if p_net != null:
		if p_net.wreck_count > 0:
			_push("wrecks", "warn", p_alert_tier,
				"路网上有 %d 处损坏移动小建筑残骸阻塞通道，%s。" % [
					p_net.wreck_count,
					"部分维修队因环境超限已自动暂缓出动" if p_net.paused_repair_count > 0 else "网络中心正在调度维修小建筑清障"
				], p_day, newly_posted)
		if p_net.power_blackout_hubs > 0:
			_push("blackout", "critical", p_alert_tier,
				"警告：%d 座电网中心停电停摆！请启动应急人力发电机或待日照恢复太阳能，并经通信网远程黑启动。" % p_net.power_blackout_hubs,
				p_day, newly_posted)

	# 4. L2 集合预报趋势与红线预警
	if p_alert_tier >= 2 and not p_forecast.is_empty():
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
				"L2 集合预警：约 +%d 天气温或跌至 %.1f°C（可信窗 %s），建议提前加固居所、蓄水或启动脱水。" % [
					min_d, min_f, str(p_forecast.get("reliable_text", ""))
				], p_day, newly_posted)
		if max_f > 56.0 and max_d > 0:
			_push("l2_heat", "warn", 2,
				"L2 集合预警：约 +%d 天气温或升至 %.1f°C（可信窗 %s），地表水源将大幅蒸发干枯。" % [
					max_d, max_f, str(p_forecast.get("reliable_text", ""))
				], p_day, newly_posted)
		var cat_d := int(p_forecast.get("catastrophe_day", -1))
		if cat_d > 0:
			_push("l2_cat", "critical", 2,
				"L2 轨道红线：集合成员在约 +%d 天附近探测到撞星风险，建议将超算切至「短中期高精度」并准备轨道修正！" % cat_d,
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
