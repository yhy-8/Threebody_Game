class_name AlertEngine
extends RefCounted
## Core Design v3 三级五要素告警引擎（§31.1）：
## - 100% 物理与系统状态驱动，严禁预设事件弹窗；
## - 每条告警包含：发生地 + 发生了什么 + 量化影响 + 预计何时恶化 + 建议动作/一键跳转；
## - 科技联动精度（L0 人体定性 → L1 定量 °C 与降效 → L2 辐射与集合危险日历）；
## - 危急（critical）告警自动触发长眠快进退回 1×。

var active_alerts: Array = []
var history: Array = []
var _cooldowns: Dictionary = {}
var _next_id: int = 1


func reset() -> void:
	active_alerts.clear()
	history.clear()
	_cooldowns.clear()
	_next_id = 1


func evaluate(p_day: float, p_alert_tier: int, p_sky_climate: Dictionary, p_forecast: Dictionary,
		p_map: CubeSphereMap, p_reg_mgr: RegionManager, p_sim: WorldSim, p_infra: InfraEngine) -> Dictionary:
	active_alerts.clear()
	var newly_posted: Array = []
	var should_wake_warp := false

	for rid in p_reg_mgr.region_order:
		var reg: Dictionary = p_reg_mgr.regions[rid]
		if str(reg.get("status", "")) == "abandoned":
			continue
		var rname := str(reg["name"])
		var c_tid := int(reg["center_tid"])
		var blk_id := int(reg["center_block_id"])
		var fid := int(reg.get("link_fidelity", RegionManager.LINK_LOST))

		# 1. 失联告警（危急）
		if fid == RegionManager.LINK_LOST and rid != p_reg_mgr.capital_region_id:
			var dh := float(reg.get("disconnect_hours", 0.0))
			if dh >= 0.5:
				var a := _make_alert(p_day, "critical", rid, rname,
					"通信链路已中断（失联 %.1f 小时）" % dh,
					"无法获取新快照或下达指令，区域正按本地预案自主运行",
					"若长时间失联且无高阶预案，乱纪元可能造成不可控伤亡",
					"检查干线状态或等待无线电辐射干扰消退", c_tid, true)
				active_alerts.append(a)
				if _post_if_ready("lost_%d" % rid, p_day, 2.0, a, newly_posted):
					should_wake_warp = true
			continue

		var has_t := p_map.has_quantitative_temp(blk_id) and p_alert_tier >= 1
		var has_r := p_map.has_quantitative_rad(blk_id) and p_alert_tier >= 1
		var temp_c := p_map.blk_temp_c[blk_id]
		var rad_msv := p_map.blk_rad_msv[blk_id]
		var band_lbl := CubeSphereMap.qualitative_temp_label(temp_c)

		# 2. 气候与温度承压告警（L0 定性 → L1 定量）
		if temp_c < -15.0 or temp_c > 45.0:
			var extreme := temp_c < -35.0 or temp_c > 65.0
			var lvl := "critical" if extreme else "warning"
			var what := ""
			var impact := ""
			if has_t:
				what = "室外气温已达 %.1f°C（%s）" % [temp_c, band_lbl]
				impact = "未充分供热/制冷的建筑效率将快速衰减"
			else:
				what = "居民反映外界天气「%s」" % band_lbl
				impact = "户外作业风险攀升，生产效率下降（建温度站可获精确读数）"
			var a := _make_alert(p_day, lvl, rid, rname, what, impact,
				"若持续恶化数小时内将出现人员伤亡与结构损坏",
				"切换至极寒龟缩/极热散热模式或下达龟缩令", c_tid, extreme)
			active_alerts.append(a)
			if _post_if_ready("temp_%d_%s" % [rid, lvl], p_day, 2.5, a, newly_posted) and extreme:
				should_wake_warp = true

		# 3. 高能辐射告警（L0 无仪器只能看病例，有辐射站定量播报）
		if rad_msv >= 6.0:
			var rad_crit := rad_msv >= 14.0
			var what_r := "电离辐射高达 %.1f mSv/h" % rad_msv if has_r else "区域出现异常辐射灼伤病例（缺少辐射监测站）"
			var imp_r := "无线电可能中断，无屏蔽建筑人员将受辐射伤亡" if rad_crit else "室外作业与无屏蔽设施承压"
			var a := _make_alert(p_day, "critical" if rad_crit else "warning", rid, rname, what_r, imp_r,
				"持续高辐射将在数小时内危及清醒人口", "开启辐射屏蔽或脱水入覆土仓/堡垒", c_tid, rad_crit)
			active_alerts.append(a)
			if _post_if_ready("rad_%d" % rid, p_day, 2.5, a, newly_posted) and rad_crit:
				should_wake_warp = true

		# 4. 粮水储备告急告警
		var awake := int(reg["pop"]["awake_housed"]) + int(reg["pop"]["awake_homeless"]) + int(reg["pop"]["growing"])
		if awake > 0:
			var food_days := float(reg["resources"].get("food", 0.0)) / maxf(1.0, float(awake))
			var water_days := float(reg["resources"].get("water", 0.0)) / maxf(0.02, float(awake) * 0.02)
			if food_days < 3.0:
				var fc := food_days < 1.2
				var a := _make_alert(p_day, "critical" if fc else "warning", rid, rname,
					"口粮储备仅够 %.1f 天" % food_days,
					"耗尽后居民进入饥饿（效率 ×0.5）并逐步饿死",
					"预计 %.1f 天后断粮" % maxf(0.1, food_days),
					"扩建农田/温室、经干线调粮或脱水降耗", c_tid, fc)
				active_alerts.append(a)
				if _post_if_ready("food_%d" % rid, p_day, 3.0, a, newly_posted) and fc:
					should_wake_warp = true
			if water_days < 2.0 and float(reg["stats"]["water_gen_m3"]) < float(reg["stats"]["water_req_m3"]) * 0.9:
				var wc := water_days < 0.8
				var a := _make_alert(p_day, "critical" if wc else "warning", rid, rname,
					"液态水供应告急（库存 %.1f 天）" % water_days,
					"断水后仅靠 1 天个人缓存，2 天内即大面积渴死",
					"预计 %.1f 天后严重断水" % maxf(0.1, water_days),
					"建取水点/融冰站/蓄水塔或开启脱水产水", c_tid, wc)
				active_alerts.append(a)
				if _post_if_ready("water_%d" % rid, p_day, 2.0, a, newly_posted) and wc:
					should_wake_warp = true

		# 5. 电网停摆 / 储水冻结 / 枢纽受损
		var p_req := float(reg["stats"]["power_req_kw"])
		var p_gen := float(reg["stats"]["power_gen_kw"])
		if p_req > 5.0 and p_gen <= 0.1 and float(reg["stats"]["battery_kwh"]) <= 0.5:
			var a := _make_alert(p_day, "critical", rid, rname,
				"区域电网完全停摆（0 kW）", "所有电力设施已停机", "热泵与水泵停止后室温将在数小时内失控",
				"切换至「黑启动复苏」模式并启动应急人力/光伏电源", c_tid, true)
			active_alerts.append(a)
			if _post_if_ready("blackout_%d" % rid, p_day, 2.0, a, newly_posted):
				should_wake_warp = true
		if bool(reg["stats"].get("water_frozen", false)):
			var a := _make_alert(p_day, "warning", rid, rname,
				"部分建筑/储水设施内部结冰（T_in < 0°C）", "冻结存水暂时无法取用", "需尽快供热至 2°C 以上融化",
				"加装本地炉灶或接入区域热网", c_tid, false)
			active_alerts.append(a)
			_post_if_ready("wfreeze_%d" % rid, p_day, 4.0, a, newly_posted)
		if str(reg.get("status", "")) == "hub_damaged":
			var a := _make_alert(p_day, "critical", rid, rname,
				"区域枢纽受损停运", "本地自动化预案已失效且信使停发", "需立即抢修恢复中枢",
				"确保本区工程站有钢材与人手优先抢修枢纽", c_tid, true)
			active_alerts.append(a)
			if _post_if_ready("hubdmg_%d" % rid, p_day, 2.0, a, newly_posted):
				should_wake_warp = true
		if int(reg["pop"]["awake_homeless"]) > 0:
			var hl := int(reg["pop"]["awake_homeless"])
			var a := _make_alert(p_day, "warning", rid, rname,
				"存在 %d 名无家可归居民" % hl, "直接暴露在室外环境中极易伤亡", "严寒或酷热来袭时将立即出现死亡",
				"建造居所或执行部分人口脱水入库", c_tid, false)
			active_alerts.append(a)
			_post_if_ready("homeless_%d" % rid, p_day, 4.0, a, newly_posted)

	# 6. 建筑伤亡与逼近结构损坏告警（扫描全建筑）
	var casualty_blds := 0
	var critical_blds := 0
	var first_crit_tid := -1
	var first_crit_name := ""
	for bid in p_sim.buildings:
		var b: Dictionary = p_sim.buildings[bid]
		if bool(b.get("under_construction", false)) or bool(b.get("damaged", false)):
			continue
		if bool(b.get("casualties_active", false)):
			casualty_blds += 1
			if first_crit_tid < 0:
				first_crit_tid = CubeSphereMap.tile_id(int(b["face"]), int(b["u"]), int(b["v"]))
				first_crit_name = str(b.get("name", "建筑"))
		elif float(b.get("tolerance_margin_c", 99.0)) < 10.0:
			critical_blds += 1
			if first_crit_tid < 0:
				first_crit_tid = CubeSphereMap.tile_id(int(b["face"]), int(b["u"]), int(b["v"]))
				first_crit_name = str(b.get("name", "建筑"))
	if casualty_blds > 0:
		var a := _make_alert(p_day, "critical", -1, first_crit_name,
			"%d 座建筑内正在发生人员伤亡！" % casualty_blds,
			"室内温度或辐射已越过人体耐受红线", "数小时内可能导致人员全灭与建筑损坏",
			"立刻开启 F7 耐受余量图层、供热/制冷或下达龟缩令", first_crit_tid, true)
		active_alerts.append(a)
		if _post_if_ready("casualty_global", p_day, 1.5, a, newly_posted):
			should_wake_warp = true
	elif critical_blds > 0:
		var a := _make_alert(p_day, "warning", -1, first_crit_name,
			"%d 座建筑逼近耐受极限（余量 < 10°C）" % critical_blds,
			"继续恶化将触发损坏停运与易损物资损毁", "请查看 F7 越线倒计时",
			"升级保温/覆土或加装热泵/蒸发冷却塔", first_crit_tid, false)
		active_alerts.append(a)
		_post_if_ready("margin_global", p_day, 3.0, a, newly_posted)

	# 7. 集合预报红线预警（望远镜解锁后）
	var f_mins: Array = p_forecast.get("temp_mins", [])
	var f_maxs: Array = p_forecast.get("temp_maxs", [])
	if not f_mins.is_empty():
		var soon_cold := 999.0
		var soon_hot := -999.0
		var soon_day := -1
		var check_n := mini(18, f_mins.size())
		for i in check_n:
			if float(f_mins[i]) < soon_cold:
				soon_cold = float(f_mins[i])
				if soon_cold < -25.0 and soon_day < 0:
					soon_day = i + 1
			if float(f_maxs[i]) > soon_hot:
				soon_hot = float(f_maxs[i])
				if soon_hot > 52.0 and soon_day < 0:
					soon_day = i + 1
		if soon_cold < -28.0:
			var a := _make_alert(p_day, "warning", p_reg_mgr.capital_region_id, "天文预报中心",
				"集合预报显示未来 %d 天内可能骤降至 %.0f°C" % [maxi(1, soon_day), soon_cold],
				"露天农业将停摆，水体可能冻结", "请预留脱水站吞吐时间提前龟缩",
				"打开预报扇形图（P）并使用离线预案推演检验防线", -1, false)
			active_alerts.append(a)
			_post_if_ready("fc_cold", p_day, 8.0, a, newly_posted)
		elif soon_hot > 55.0:
			var a := _make_alert(p_day, "warning", p_reg_mgr.capital_region_id, "天文预报中心",
				"集合预报显示未来 %d 天内可能飙升至 %.0f°C" % [maxi(1, soon_day), soon_hot],
				"干体仓库若超 70°C 将受损，风冷热泵能效将大幅衰减", "请提前备足冷却用水",
				"加装蒸发冷却塔/覆土加固并打开预报扇形图（P）", -1, false)
			active_alerts.append(a)
			_post_if_ready("fc_hot", p_day, 8.0, a, newly_posted)

	# 8. 干线中断告警
	for tid in p_infra.trunk_order:
		var tr: Dictionary = p_infra.trunks[tid]
		if bool(tr.get("completed", false)) and int(tr.get("risk_level", 0)) == 3 and bool(tr.get("enabled", true)):
			var a := _make_alert(p_day, "warning", int(tr["from_region_id"]), "干线 #%d" % tid,
				"星球层干线受损中断", "跨区通信/物流或电水调剂已暂停", "待气候缓解由就近工程站抢修",
				"切至星球视图检视干线并在安全期抢修", -1, false)
			active_alerts.append(a)
			_post_if_ready("trunk_%d" % tid, p_day, 4.0, a, newly_posted)

	# 9. 指挥中心绝境告警
	if p_sim.cc_awake_commanders <= 1 and p_sim.civ_founded:
		var a := _make_alert(p_day, "critical", p_reg_mgr.capital_region_id, "指挥中心",
			"仅余最后 1 名清醒指挥员死守文明中枢！",
			"若其倒下当前文明即告覆灭", "请严密监控指挥中心储备与内温",
			"确保储备舱粮水充足，回暖后尽快唤醒其余指挥员", -1, true)
		active_alerts.append(a)
		if _post_if_ready("cc_last_cmd", p_day, 4.0, a, newly_posted):
			should_wake_warp = true

	var _unused_sky := p_sky_climate
	return {"newly_posted": newly_posted, "should_wake_warp": should_wake_warp}


func _make_alert(p_day: float, p_level: String, p_rid: int, p_loc: String, p_what: String,
		p_impact: String, p_eta: String, p_action: String, p_jump_tid: int, p_wake: bool) -> Dictionary:
	return {
		"id": _next_id,
		"day": p_day,
		"level": p_level,
		"region_id": p_rid,
		"location": p_loc,
		"what": p_what,
		"impact": p_impact,
		"eta_text": p_eta,
		"action_hint": p_action,
		"jump_tid": p_jump_tid,
		"trigger_sleep_wake": p_wake,
		"text": "[%s] %s — %s" % [p_loc, p_what, p_action],
	}


func _post_if_ready(p_key: String, p_day: float, p_cd_days: float, p_alert: Dictionary, p_out: Array) -> bool:
	var last := float(_cooldowns.get(p_key, -9999.0))
	if p_day - last < p_cd_days:
		return false
	_cooldowns[p_key] = p_day
	p_alert["id"] = _next_id
	_next_id += 1
	p_out.append(p_alert)
	history.append(p_alert)
	if history.size() > 160:
		history.remove_at(0)
	return true
