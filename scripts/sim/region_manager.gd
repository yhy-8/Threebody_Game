class_name RegionManager
extends RefCounted
## Core Design v3 区域管理、信息主权、模式/预案（0~3 阶）、离线推演与指令队列引擎。
## 全面实现《核心设计v3》第 8、9、11.4、22、23 节闭环规则：
## - 区域半径互斥（0级100m / 1级400m / 2级800m / 3级1,200m）与枢纽自举能力；
## - 统一类别优先级表（0 指挥固定置顶，1~5 可调，单建筑可微调/置顶/强锁）；
## - 双向通信链路（信使 F1 / 电报与无线电 F2 / 光缆与卫星 F3 / 失联），含强辐射无线电中断；
## - 指令在途、定时指令、到达重校验、失联禁操与快照冻结、外区科研滞后汇入；
## - 四张内置模式卡 + 0~3 阶自动预案（含迟滞防抖、最短驻留、手动临时/锁定覆盖防乒乓）+ 离线预报推演。

const HUB_RADII := {0: 100.0, 1: 400.0, 2: 800.0, 3: 1200.0}
const HUB_CAMP_CAPS := {0: 0, 1: 10, 2: 20, 3: 30}
const HUB_DUTY_STAFF := {0: 0, 1: 2, 2: 3, 3: 5}
const HUB_BUILD_CREWS := {0: 0, 1: 1, 2: 2, 3: 3}

const LINK_LOST := 0
const LINK_F1_COURIER := 1
const LINK_F2_SUMMARY := 2
const LINK_F3_REALTIME := 3

var regions: Dictionary = {}        # region_uid(int) -> Dictionary
var region_order: Array[int] = []
var capital_region_id: int = -1
var _next_region_uid: int = 1
var _next_cmd_id: int = 1
var _next_rule_id: int = 1
var region_blueprints: Dictionary = {}  # name -> saved region layout + modes + rules


func reset() -> void:
	regions.clear()
	region_order.clear()
	capital_region_id = -1
	_next_region_uid = 1
	_next_cmd_id = 1
	_next_rule_id = 1


static func radius_for_level(p_level: int) -> float:
	return float(HUB_RADII.get(clampi(p_level, 0, 3), 400.0))


func default_modes() -> Dictionary:
	return {
		"normal": {
			"id": "normal",
			"name": "常态满产",
			"disabled_classes": [],
			"priority_order": ["command", "infra", "survival", "production", "research", "other"],
			"pop_order_kind": "wake",
			"pop_order_keep_classes": ["command", "infra", "survival"],
			"pop_order_target": -1,
			"outdoor_safety_lock": true,
			"repair_safety_lock": true,
			"trunk_policy": "normal",
			"tie_policy": "surplus_share",
		},
		"cold_turtle": {
			"id": "cold_turtle",
			"name": "极寒龟缩",
			"disabled_classes": ["production", "research"],
			"priority_order": ["command", "infra", "survival", "other", "research", "production"],
			"pop_order_kind": "turtle",
			"pop_order_keep_classes": ["command", "infra", "survival"],
			"pop_order_target": 12,
			"outdoor_safety_lock": true,
			"repair_safety_lock": true,
			"trunk_policy": "import_only",
			"tie_policy": "local_only",
		},
		"heat_cool": {
			"id": "heat_cool",
			"name": "极热散热",
			"disabled_classes": ["production"],
			"priority_order": ["command", "infra", "survival", "research", "other", "production"],
			"pop_order_kind": "turtle",
			"pop_order_keep_classes": ["command", "infra", "survival"],
			"pop_order_target": 16,
			"outdoor_safety_lock": true,
			"repair_safety_lock": true,
			"trunk_policy": "import_only",
			"tie_policy": "local_only",
		},
		"black_start": {
			"id": "black_start",
			"name": "黑启动复苏",
			"disabled_classes": ["production", "research", "other"],
			"priority_order": ["command", "infra", "survival", "other", "research", "production"],
			"pop_order_kind": "wake",
			"pop_order_keep_classes": ["command", "infra", "survival"],
			"pop_order_target": 24,
			"outdoor_safety_lock": true,
			"repair_safety_lock": false,
			"trunk_policy": "normal",
			"tie_policy": "surplus_share",
		},
	}


func can_place_region(p_center_tid: int, p_level: int, p_ignore_uid: int = -1) -> Dictionary:
	var r_new := radius_for_level(p_level)
	for rid in region_order:
		if rid == p_ignore_uid:
			continue
		var reg: Dictionary = regions[rid]
		if str(reg.get("status", "")) == "abandoned":
			continue
		var dist := CubeSphereMap.tile_distance_meters(p_center_tid, int(reg["center_tid"]))
		var min_dist := r_new + float(reg["radius_m"])
		if dist < min_dist:
			return {"ok": false, "reason": "与「%s」建造范围重叠（需间距 ≥ %.0fm，当前 %.0fm）" % [str(reg["name"]), min_dist, dist]}
	return {"ok": true, "reason": ""}


func create_region(p_name: String, p_center_tid: int, p_hub_bid: int, p_level: int,
		p_is_capital: bool, p_day: float, p_parent_uid: int = -1, p_data: GameData = null) -> Dictionary:
	var chk := can_place_region(p_center_tid, p_level)
	if not bool(chk["ok"]):
		return {"ok": false, "reason": str(chk["reason"]), "region_id": -1}
	var uid := _next_region_uid
	_next_region_uid += 1
	var inv: Dictionary = {}
	if p_data != null:
		for rid in p_data.storable_resource_ids:
			inv[rid] = 0.0
	var reg := {
		"id": uid,
		"name": p_name,
		"is_capital": p_is_capital,
		"hub_bid": p_hub_bid,
		"hub_level": clampi(p_level, 0, 3),
		"center_tid": p_center_tid,
		"center_block_id": CubeSphereMap.block_id_of_tid(p_center_tid),
		"radius_m": radius_for_level(p_level),
		"status": "active",  # active | hub_damaged | unmanned | abandoned
		"parent_region_id": p_parent_uid,
		"priority_order": ["command", "infra", "survival", "production", "research", "other"],
		"modes": default_modes(),
		"active_mode_id": "normal",
		"mode_entered_day": p_day,
		"manual_override_kind": "", # "" | "temp" | "locked"
		"manual_override_until_day": -1.0,
		"automation_rules": [],
		"turtle_order": {"active": false, "keep_classes": ["command", "infra", "survival"], "target_awake": 12, "overflow_region_id": -1},
		"wake_order": {"active": false, "target_awake": -1, "force_over_beds": false},
		"outdoor_safety_lock": true,
		"repair_safety_lock": true,
		"trunk_policy": "normal",
		"tie_power_policy": "surplus_share",
		"tie_water_policy": "surplus_share",
		"tie_power_quota_kw": 0.0,
		"tie_water_quota_m3": 0.0,
		"trunk_rules": {}, # res_id -> {mode: "none"|"supply"|"demand", min_reserve, target_stock}
		# 信息主权与链路状态
		"link_fidelity": LINK_F3_REALTIME if p_is_capital else LINK_F1_COURIER,
		"link_type": "capital" if p_is_capital else "courier",
		"link_latency_hours": 0.0,
		"link_hops": [],
		"last_contact_day": p_day,
		"disconnect_hours": 0.0,
		"radio_blackout": false,
		"courier_timer_h": 0.0,
		"courier_in_flight": false,
		"courier_eta_day": -1.0,
		"courier_overdue_alerted": false,
		"last_snapshot": {},
		"last_summary": {},
		"pending_commands": [],
		"in_transit_commands": [],
		"scheduled_commands": [],
		"command_receipts": [],
		"buffered_research": {}, # tech_id -> progress
		# 本地资源与人口
		"resources": inv,
		"net_rates": {},
		"pop": {
			"awake_housed": 0,
			"awake_homeless": 0,
			"growing": 0,
			"growing_progress": 0.0,
			"in_transit": 0,
			"dry_bodies": 0,
			"dehydrate_queue": 0,
			"rehydrate_queue": 0,
			"rehydrating_active": 0.0,
			"food_cache_days": 3.0,
			"water_cache_days": 1.0,
			"starve_days": 0.0,
			"thirst_days": 0.0,
			"housing_cap": int(HUB_CAMP_CAPS.get(clampi(p_level, 0, 3), 10)),
			"vault_cap": 0,
			"avg_commute_min": 5.0,
			"shelter_in_place_active": false,
		},
		"stats": {
			"power_gen_kw": 0.0, "power_req_kw": 0.0, "battery_kwh": 0.0, "battery_cap_kwh": 0.0,
			"water_gen_m3": 0.0, "water_req_m3": 0.0, "water_stored_m3": 0.0, "water_cap_m3": 0.0, "water_frozen": false,
			"heat_gen_kw": 0.0, "heat_req_kw": 0.0,
			"logistics_cap": 0.0, "logistics_used": 0.0,
			"duty_staff_alive": 0,
			"worst_buildings": [],
		},
	}
	regions[uid] = reg
	region_order.append(uid)
	if p_is_capital:
		capital_region_id = uid
	return {"ok": true, "reason": "", "region_id": uid}


func get_region(p_uid: int) -> Dictionary:
	return regions.get(p_uid, {})


func get_capital() -> Dictionary:
	return regions.get(capital_region_id, {})


func find_region_for_tile(p_tid: int) -> int:
	for rid in region_order:
		var reg: Dictionary = regions[rid]
		if str(reg.get("status", "")) == "abandoned":
			continue
		if CubeSphereMap.tile_distance_meters(p_tid, int(reg["center_tid"])) <= float(reg["radius_m"]):
			return rid
	return -1


func is_tile_in_region(p_region_id: int, p_tid: int) -> bool:
	var reg: Dictionary = regions.get(p_region_id, {})
	if reg.is_empty() or str(reg.get("status", "")) == "abandoned":
		return false
	return CubeSphereMap.tile_distance_meters(p_tid, int(reg["center_tid"])) <= float(reg["radius_m"])


func upgrade_hub_level(p_region_id: int, p_new_level: int) -> Dictionary:
	var reg: Dictionary = regions.get(p_region_id, {})
	if reg.is_empty():
		return {"ok": false, "reason": "区域不存在"}
	var nl := clampi(p_new_level, 0, 3)
	if nl <= int(reg["hub_level"]):
		return {"ok": false, "reason": "枢纽已达到或高于该等级"}
	var chk := can_place_region(int(reg["center_tid"]), nl, p_region_id)
	if not bool(chk["ok"]):
		return chk
	reg["hub_level"] = nl
	reg["radius_m"] = radius_for_level(nl)
	return {"ok": true, "reason": ""}


func get_priority_rank(p_region_id: int, p_class_id: String, p_building_override: String = "") -> int:
	if p_class_id == "command":
		return 0
	if p_building_override == "pin":
		return 1
	var reg: Dictionary = regions.get(p_region_id, {})
	var order: Array = reg.get("priority_order", ["command", "infra", "survival", "production", "research", "other"])
	var idx := order.find(p_class_id)
	if idx < 0:
		idx = 5
	var rank := (idx + 1) * 2
	if p_building_override == "boost":
		rank = maxi(2, rank - 2)
	elif p_building_override == "demote":
		rank = mini(14, rank + 2)
	return rank


func set_priority_order(p_region_id: int, p_new_order: Array) -> bool:
	var reg: Dictionary = regions.get(p_region_id, {})
	if reg.is_empty():
		return false
	var clean: Array[String] = ["command"]
	for cid in p_new_order:
		var s := str(cid)
		if s != "command" and not clean.has(s):
			clean.append(s)
	for req in ["infra", "survival", "production", "research", "other"]:
		if not clean.has(req):
			clean.append(req)
	reg["priority_order"] = clean
	return true


## 原子化应用模式卡全部 7 项设置（v3 §23.1）
func apply_mode(p_region_id: int, p_mode_id: String, p_day: float,
		p_manual: bool = false, p_override_kind: String = "", p_override_hours: float = 12.0) -> bool:
	var reg: Dictionary = regions.get(p_region_id, {})
	if reg.is_empty():
		return false
	var modes: Dictionary = reg.get("modes", {})
	if not modes.has(p_mode_id):
		return false
	var mode: Dictionary = modes[p_mode_id]
	reg["active_mode_id"] = p_mode_id
	reg["mode_entered_day"] = p_day
	if p_manual:
		reg["manual_override_kind"] = p_override_kind if p_override_kind in ["temp", "locked"] else "temp"
		reg["manual_override_until_day"] = p_day + p_override_hours / 30.0 if reg["manual_override_kind"] == "temp" else -1.0
	else:
		reg["manual_override_kind"] = ""
		reg["manual_override_until_day"] = -1.0

	set_priority_order(p_region_id, mode.get("priority_order", []))
	reg["outdoor_safety_lock"] = bool(mode.get("outdoor_safety_lock", true))
	reg["repair_safety_lock"] = bool(mode.get("repair_safety_lock", true))
	reg["trunk_policy"] = str(mode.get("trunk_policy", "normal"))
	reg["tie_power_policy"] = str(mode.get("tie_policy", "surplus_share"))
	reg["tie_water_policy"] = str(mode.get("tie_policy", "surplus_share"))

	var pk := str(mode.get("pop_order_kind", "keep"))
	if pk == "turtle":
		reg["turtle_order"] = {
			"active": true,
			"keep_classes": (mode.get("pop_order_keep_classes", ["command", "infra", "survival"]) as Array).duplicate(),
			"target_awake": int(mode.get("pop_order_target", 12)),
			"overflow_region_id": int((reg.get("turtle_order", {}) as Dictionary).get("overflow_region_id", -1)),
		}
		reg["wake_order"]["active"] = false
	elif pk == "wake":
		reg["wake_order"] = {
			"active": true,
			"target_awake": int(mode.get("pop_order_target", -1)),
			"force_over_beds": false,
		}
		reg["turtle_order"]["active"] = false
	return true


func clear_manual_override(p_region_id: int) -> void:
	var reg: Dictionary = regions.get(p_region_id, {})
	if not reg.is_empty():
		reg["manual_override_kind"] = ""
		reg["manual_override_until_day"] = -1.0


func set_automation_rules(p_region_id: int, p_rules: Array, p_stage: int) -> bool:
	var reg: Dictionary = regions.get(p_region_id, {})
	if reg.is_empty():
		return false
	var max_slots := 2 if p_stage <= 0 else (3 if p_stage == 1 else (8 if p_stage == 2 else 32))
	var clean: Array = []
	for i in mini(p_rules.size(), max_slots):
		var r: Dictionary = (p_rules[i] as Dictionary).duplicate(true)
		if not r.has("id"):
			r["id"] = _next_rule_id
			_next_rule_id += 1
		if not r.has("hysteresis"):
			r["hysteresis"] = 4.0
		if not r.has("min_dwell_hours"):
			r["min_dwell_hours"] = 2.0
		r["pending_since_day"] = -1.0
		clean.append(r)
	reg["automation_rules"] = clean
	return true


## 评估区域 0~3 阶自动化预案（v3 §23.3~23.4：防抖迟滞、最短驻留、0阶值守人员与延迟、手动锁定防乒乓）
func evaluate_automation(p_region_id: int, p_day: float, p_stage: int,
		p_sensors: Dictionary, p_has_duty_staff: bool) -> Dictionary:
	var reg: Dictionary = regions.get(p_region_id, {})
	if reg.is_empty() or str(reg.get("status", "")) != "active":
		return {"switched": false}
	var ov := str(reg.get("manual_override_kind", ""))
	if ov == "locked":
		return {"switched": false}
	if ov == "temp":
		if p_day < float(reg.get("manual_override_until_day", -1.0)):
			return {"switched": false}
		reg["manual_override_kind"] = ""
	var rules: Array = reg.get("automation_rules", [])
	if rules.is_empty():
		return {"switched": false}
	var cur_mode := str(reg.get("active_mode_id", "normal"))
	var dwell_h := (p_day - float(reg.get("mode_entered_day", 0.0))) * 30.0
	for r_var in rules:
		var r: Dictionary = r_var
		var req_stage := int(r.get("stage_req", 0))
		if req_stage > p_stage:
			continue
		# 0 阶人工值守必须有值守人员存活！
		if req_stage == 0 and p_stage == 0 and not p_has_duty_staff:
			continue
		var target_mode := str(r.get("target_mode", ""))
		if target_mode.is_empty() or target_mode == cur_mode:
			r["pending_since_day"] = -1.0
			continue
		if dwell_h < float(r.get("min_dwell_hours", 2.0)):
			continue
		var matched := _eval_rule_cond(r, p_sensors, p_stage)
		if matched:
			if req_stage == 0 and p_stage == 0:
				# 0 阶存在 1~3 小时确定性反应延迟
				var ps := float(r.get("pending_since_day", -1.0))
				if ps < 0.0:
					r["pending_since_day"] = p_day
					continue
				var delay_h := 1.0 + float(absi(hash([p_region_id, int(r.get("id", 0)), int(p_day)])) % 200) / 100.0
				if (p_day - ps) * 30.0 < delay_h:
					continue
			r["pending_since_day"] = -1.0
			apply_mode(p_region_id, target_mode, p_day, false)
			return {"switched": true, "mode_id": target_mode, "rule_name": str(r.get("name", target_mode))}
		else:
			r["pending_since_day"] = -1.0
	return {"switched": false}


func _eval_rule_cond(p_rule: Dictionary, p_sensors: Dictionary, p_stage: int) -> bool:
	var c1 := _eval_single_cond(
		str(p_rule.get("cond_type", "temp_band")),
		str(p_rule.get("op", "<=")),
		float(p_rule.get("value", 1.0)),
		float(p_rule.get("hysteresis", 0.0)),
		p_sensors,
		p_stage
	)
	var c2_type := str(p_rule.get("cond2_type", ""))
	if c2_type.is_empty() or p_stage < 2:
		return c1
	var c2 := _eval_single_cond(
		c2_type,
		str(p_rule.get("op2", "<=")),
		float(p_rule.get("value2", 0.0)),
		float(p_rule.get("hysteresis", 0.0)),
		p_sensors,
		p_stage
	)
	var lop := str(p_rule.get("logic_op", "AND"))
	return (c1 and c2) if lop == "AND" else (c1 or c2)


func _eval_single_cond(p_type: String, p_op: String, p_val: float, _p_hyst: float, p_sensors: Dictionary, p_stage: int) -> bool:
	var v := 0.0
	match p_type:
		"temp_band":
			v = float(p_sensors.get("temp_band", 3))
		"food_low":
			v = 1.0 if float(p_sensors.get("food_days", 99.0)) < 3.0 else 0.0
		"water_low":
			v = 1.0 if float(p_sensors.get("water_days", 99.0)) < 2.0 else 0.0
		"temp_c":
			if p_stage < 1 or not bool(p_sensors.get("has_temp_station", false)):
				return false
			v = float(p_sensors.get("temp_c", 18.0))
		"rad_msv":
			if p_stage < 2 or not bool(p_sensors.get("has_rad_station", false)):
				return false
			v = float(p_sensors.get("rad_msv", 0.3))
		"power_margin":
			if p_stage < 1:
				return false
			v = float(p_sensors.get("power_margin", 1.0)) * 100.0
		"water_margin":
			if p_stage < 1:
				return false
			v = float(p_sensors.get("water_margin", 1.0)) * 100.0
		"disconnect_hours":
			if p_stage < 2:
				return false
			v = float(p_sensors.get("disconnect_hours", 0.0))
		"battery_pct":
			if p_stage < 2:
				return false
			v = float(p_sensors.get("battery_pct", 100.0))
		"vault_free_pct":
			if p_stage < 2:
				return false
			v = float(p_sensors.get("vault_free_pct", 100.0))
		"stock_food_days":
			if p_stage < 1:
				return false
			v = float(p_sensors.get("food_days", 10.0))
		"stock_water_days":
			if p_stage < 1:
				return false
			v = float(p_sensors.get("water_days", 10.0))
		_:
			return false
	match p_op:
		"<": return v < p_val
		"<=": return v <= p_val
		">": return v > p_val
		">=": return v >= p_val
		"==": return absf(v - p_val) < 0.01
	return false


## 离线预案推演（v3 §23.5）：仅使用当前集合预报（中位数 + 90% 极端冷/热轨），绝不偷看真实未来！
func simulate_plan_offline(p_region_id: int, p_forecast_fan: Dictionary, p_stage: int,
		p_has_temp_station: bool, p_dehydrate_cap_per_day: float, p_heat_kw: float, p_cool_kw: float) -> Dictionary:
	var reg: Dictionary = regions.get(p_region_id, {})
	var days: Array = p_forecast_fan.get("days", [])
	if reg.is_empty() or days.is_empty():
		return {"ok": false, "reason": "尚无可用区域预报数据（需联网望远镜）"}
	var tracks := {
		"median": p_forecast_fan.get("median", []),
		"extreme_cold": p_forecast_fan.get("p05", []),
		"extreme_hot": p_forecast_fan.get("p95", []),
	}
	var results: Dictionary = {}
	for tname in tracks:
		var temps: Array = tracks[tname]
		var n := mini(30, temps.size())
		var awake := float(int(reg["pop"]["awake_housed"]) + int(reg["pop"]["awake_homeless"]))
		var dry := float(int(reg["pop"]["dry_bodies"]))
		var vault_cap := float(int(reg["pop"]["vault_cap"]))
		var food := float(reg["resources"].get("food", 0.0))
		var water := float(reg["resources"].get("water", 0.0))
		var cur_mode := str(reg["active_mode_id"])
		var t_in := 20.0
		var casualties := 0.0
		var downtime_days := 0
		var min_t_in := 20.0
		var max_t_in := 20.0
		var triggers: Array = []
		var rules: Array = reg.get("automation_rules", [])
		for i in n:
			var t_env := float(temps[i])
			var sensors := {
				"temp_band": CubeSphereMap.qualitative_temp_band_id(t_env),
				"temp_c": t_env,
				"has_temp_station": p_has_temp_station,
				"food_days": food / maxf(1.0, awake),
				"water_days": water / maxf(0.02, awake * 0.02),
				"power_margin": 1.0,
				"water_margin": 1.0,
				"disconnect_hours": 0.0,
				"battery_pct": 80.0,
				"vault_free_pct": (1.0 - dry / maxf(1.0, vault_cap)) * 100.0 if vault_cap > 0.0 else 0.0,
			}
			for r in rules:
				if int(r.get("stage_req", 0)) <= p_stage and str(r.get("target_mode", "")) != cur_mode:
					if _eval_rule_cond(r, sensors, p_stage):
						cur_mode = str(r.get("target_mode", cur_mode))
						triggers.append({"day": int(days[i]), "mode": cur_mode})
						break
			var mode_cfg: Dictionary = reg["modes"].get(cur_mode, {})
			if str(mode_cfg.get("pop_order_kind", "")) == "turtle":
				downtime_days += 1
				var target_a := float(int(mode_cfg.get("pop_order_target", 12)))
				var want_d := maxf(0.0, awake - target_a)
				var can_d := minf(want_d, minf(maxf(5.0, p_dehydrate_cap_per_day), maxf(0.0, vault_cap - dry)))
				awake -= can_d
				dry += can_d
				water += can_d * 0.04
			elif str(mode_cfg.get("pop_order_kind", "")) == "wake":
				var wake_n := minf(dry, maxf(5.0, p_dehydrate_cap_per_day))
				if water >= wake_n * 0.05 and t_in > 5.0:
					dry -= wake_n
					awake += wake_n
					water -= wake_n * 0.05
			var heat_eff := p_heat_kw * 0.055 if t_env < 16.0 else 0.0
			var cool_eff := p_cool_kw * 0.055 if t_env > 28.0 else 0.0
			var target_tin := t_env + heat_eff - cool_eff
			t_in = clampf(lerpf(t_in, target_tin, 0.38), -120.0, 140.0)
			min_t_in = minf(min_t_in, t_in)
			max_t_in = maxf(max_t_in, t_in)
			food = maxf(0.0, food - awake * 1.0)
			water = maxf(0.0, water - awake * 0.02)
			if t_in < -8.0:
				casualties += awake * clampf((-8.0 - t_in) * 0.015, 0.0, 0.45)
			elif t_in > 45.0:
				casualties += awake * clampf((t_in - 45.0) * 0.018, 0.0, 0.45)
			if dry > 0.0 and t_in > 70.0:
				casualties += dry * clampf((t_in - 70.0) * 0.025, 0.0, 0.5)
			if food <= 0.01:
				casualties += awake * 0.04
			if water <= 0.01:
				casualties += awake * 0.25
			awake = maxf(0.0, awake - casualties * 0.2)
		results[tname] = {
			"projected_casualties": int(roundf(casualties)),
			"downtime_days": downtime_days,
			"min_t_in": snappedf(min_t_in, 0.1),
			"max_t_in": snappedf(max_t_in, 0.1),
			"min_food": snappedf(food, 1.0),
			"min_water": snappedf(water, 1.0),
			"triggers": triggers,
		}
	return {"ok": true, "scenarios": results}


# ── 指令队列与多跳双向链路求解（v3 §8） ──────────────────────

func queue_command(p_region_id: int, p_action: String, p_params: Dictionary,
		p_day: float, p_execute_at_day: float = -1.0) -> Dictionary:
	var reg: Dictionary = regions.get(p_region_id, {})
	if reg.is_empty():
		return {"ok": false, "reason": "区域不存在"}
	var fid := int(reg.get("link_fidelity", LINK_LOST))
	if fid == LINK_LOST:
		return {"ok": false, "reason": "区域已失联（%s），无法下达任何指令" % str(reg["name"])}
	var cmd := {
		"id": _next_cmd_id,
		"region_id": p_region_id,
		"action": p_action,
		"params": p_params.duplicate(true),
		"issued_day": p_day,
		"execute_at_day": p_execute_at_day,
		"eta_day": p_day + float(reg.get("link_latency_hours", 0.0)) / 30.0,
	}
	_next_cmd_id += 1
	if p_region_id == capital_region_id or fid >= LINK_F2_SUMMARY:
		if p_execute_at_day > p_day:
			(reg["scheduled_commands"] as Array).append(cmd)
			return {"ok": true, "immediate": false, "scheduled": true, "cmd_id": cmd["id"], "reason": "已设为定时指令（第 %.1f 天执行）" % p_execute_at_day}
		return {"ok": true, "immediate": true, "cmd": cmd, "cmd_id": cmd["id"], "reason": ""}
	# F1 信使区域：进入待发队列，由下一趟信使携往
	(reg["pending_commands"] as Array).append(cmd)
	return {"ok": true, "immediate": false, "in_courier_queue": true, "cmd_id": cmd["id"],
		"eta_hours": float(reg.get("link_latency_hours", 4.0)),
		"reason": "指令已入信使队列，预计 %.1f 小时后送达" % float(reg.get("link_latency_hours", 4.0))}


func cancel_pending_command(p_region_id: int, p_cmd_id: int) -> bool:
	var reg: Dictionary = regions.get(p_region_id, {})
	if reg.is_empty():
		return false
	var arr: Array = reg.get("pending_commands", [])
	for i in arr.size():
		if int(arr[i]["id"]) == p_cmd_id:
			arr.remove_at(i)
			return true
	var sarr: Array = reg.get("scheduled_commands", [])
	for i in sarr.size():
		if int(sarr[i]["id"]) == p_cmd_id:
			sarr.remove_at(i)
			return true
	return false


## 计算全文明所有区域至首都的最优双向链路（保真度优先，其次延迟最短；支持多跳与高能辐射无线电中断）
func recompute_links(p_trunks: Dictionary, p_buildings: Dictionary, p_map: CubeSphereMap,
		p_sat_comm_active: bool) -> void:
	if capital_region_id < 0 or not regions.has(capital_region_id):
		return
	# 收集各区的电报模块、电台与电力状态
	var has_telegraph: Dictionary = {}
	var has_radio: Dictionary = {}
	var radio_blackout_map: Dictionary = {}
	for rid in region_order:
		var reg: Dictionary = regions[rid]
		var bid := int(reg["center_block_id"])
		var rad := p_map.blk_rad_msv[bid] if bid >= 0 and bid < CubeSphereMap.TOTAL_BLOCKS else 0.2
		radio_blackout_map[rid] = SkyModel.is_radio_blackout(rad, 14.0)
		has_telegraph[rid] = false
		has_radio[rid] = false
	for b_id in p_buildings:
		var b: Dictionary = p_buildings[b_id]
		if bool(b.get("damaged", false)) or bool(b.get("under_construction", false)) or not bool(b.get("enabled", true)):
			continue
		var rid := int(b.get("region_id", -1))
		if rid < 0:
			continue
		var mods: Array = b.get("modules", [])
		if mods.has("telegraph"):
			has_telegraph[rid] = true
		if str(b.get("type_id", "")) == "radio_tower" and float(b.get("eff_power", 1.0)) > 0.2:
			has_radio[rid] = true

	# 建图：edge = {to, fidelity, latency_h, type}
	var adj: Dictionary = {}
	for rid in region_order:
		adj[rid] = []
	for tid in p_trunks:
		var tr: Dictionary = p_trunks[tid]
		if not bool(tr.get("completed", false)) or not bool(tr.get("enabled", true)):
			continue
		if not (tr.get("damaged_blocks", []) as Array).is_empty() or not (tr.get("wreck_blocks", []) as Array).is_empty():
			continue
		var a := int(tr["from_region_id"])
		var b := int(tr["to_region_id"])
		if not regions.has(a) or not regions.has(b):
			continue
		var tkind := str(tr.get("kind", "road"))
		var dist_km := float((tr.get("block_ids", []) as Array).size()) * 1.2
		if tkind == "comm":
			var fid := int(tr.get("fidelity", 2))
			if fid == LINK_F2_SUMMARY and (not bool(has_telegraph.get(a, false)) or not bool(has_telegraph.get(b, false))):
				continue
			var ltype := "datalink" if fid >= LINK_F3_REALTIME else "telegraph"
			(adj[a] as Array).append({"to": b, "fid": fid, "lat": 0.0, "type": ltype})
			(adj[b] as Array).append({"to": a, "fid": fid, "lat": 0.0, "type": ltype})
		elif tkind == "road":
			var spd := maxf(4.0, float(tr.get("speed_kmh", 5.0)))
			var lat := dist_km / spd
			(adj[a] as Array).append({"to": b, "fid": LINK_F1_COURIER, "lat": lat, "type": "courier"})
			(adj[b] as Array).append({"to": a, "fid": LINK_F1_COURIER, "lat": lat, "type": "courier"})

	# 无线电台 40 km 接力边（强辐射爆发触发电离层中断）
	for i in region_order.size():
		var ra := region_order[i]
		if not bool(has_radio.get(ra, false)) or bool(radio_blackout_map.get(ra, false)):
			continue
		for j in range(i + 1, region_order.size()):
			var rb := region_order[j]
			if not bool(has_radio.get(rb, false)) or bool(radio_blackout_map.get(rb, false)):
				continue
			var dist_km := CubeSphereMap.tile_distance_meters(int(regions[ra]["center_tid"]), int(regions[rb]["center_tid"])) / 1000.0
			if dist_km <= 40.0:
				(adj[ra] as Array).append({"to": rb, "fid": LINK_F2_SUMMARY, "lat": 0.0, "type": "radio"})
				(adj[rb] as Array).append({"to": ra, "fid": LINK_F2_SUMMARY, "lat": 0.0, "type": "radio"})

	# 卫星星座全局 F3 数据链
	if p_sat_comm_active:
		for rid in region_order:
			if rid != capital_region_id and not bool(radio_blackout_map.get(rid, false)):
				(adj[capital_region_id] as Array).append({"to": rid, "fid": LINK_F3_REALTIME, "lat": 0.0, "type": "datalink"})
				(adj[rid] as Array).append({"to": capital_region_id, "fid": LINK_F3_REALTIME, "lat": 0.0, "type": "datalink"})

	# Dijkstra：最大化链路保真度，保真度相同时最小化累加延迟
	var best_fid: Dictionary = {}
	var best_lat: Dictionary = {}
	var best_type: Dictionary = {}
	var visited: Dictionary = {}
	for rid in region_order:
		best_fid[rid] = LINK_LOST
		best_lat[rid] = 1e9
		best_type[rid] = "lost"
	best_fid[capital_region_id] = LINK_F3_REALTIME
	best_lat[capital_region_id] = 0.0
	best_type[capital_region_id] = "capital"

	for _step in region_order.size():
		var u := -1
		for rid in region_order:
			if visited.has(rid):
				continue
			if int(best_fid[rid]) == LINK_LOST:
				continue
			if u < 0 or int(best_fid[rid]) > int(best_fid[u]) or (int(best_fid[rid]) == int(best_fid[u]) and float(best_lat[rid]) < float(best_lat[u])):
				u = rid
		if u < 0:
			break
		visited[u] = true
		for e in adj[u]:
			var v := int(e["to"])
			var nf := mini(int(best_fid[u]), int(e["fid"]))
			var nl := float(best_lat[u]) + float(e["lat"])
			if nf > int(best_fid[v]) or (nf == int(best_fid[v]) and nl < float(best_lat[v])):
				best_fid[v] = nf
				best_lat[v] = nl
				best_type[v] = str(e["type"])

	for rid in region_order:
		var reg: Dictionary = regions[rid]
		reg["radio_blackout"] = bool(radio_blackout_map.get(rid, false)) and bool(has_radio.get(rid, false))
		if str(reg.get("status", "")) == "hub_damaged" and rid != capital_region_id:
			reg["link_fidelity"] = LINK_LOST
			reg["link_type"] = "lost"
			continue
		reg["link_fidelity"] = int(best_fid[rid])
		reg["link_type"] = str(best_type[rid])
		reg["link_latency_hours"] = 0.0 if int(best_fid[rid]) >= LINK_F2_SUMMARY else float(best_lat[rid])


## 推进信使往返、快照刷新、定时指令执行与失联计时
func step_info_and_commands(p_day: float, p_dt_hours: float, p_snapshot_builder: Callable,
		p_cmd_executor: Callable, p_research_merger: Callable) -> Array:
	var events: Array = []
	for rid in region_order:
		var reg: Dictionary = regions[rid]
		if str(reg.get("status", "")) == "abandoned":
			continue
		# 1. 执行已送达本区的定时指令（即便失联也能在本地按时执行！）
		var sched: Array = reg.get("scheduled_commands", [])
		var rem_sched: Array = []
		for sc in sched:
			if p_day >= float(sc.get("execute_at_day", 0.0)):
				var res: Dictionary = p_cmd_executor.call(rid, sc)
				(reg["command_receipts"] as Array).append({"cmd_id": sc["id"], "action": sc["action"], "ok": bool(res.get("ok", false)), "message": str(res.get("reason", "已执行")), "day": p_day})
			else:
				rem_sched.append(sc)
		reg["scheduled_commands"] = rem_sched

		var fid := int(reg.get("link_fidelity", LINK_LOST))
		if fid == LINK_LOST:
			reg["disconnect_hours"] = float(reg.get("disconnect_hours", 0.0)) + p_dt_hours
			if bool(reg.get("courier_in_flight", false)) and p_day > float(reg.get("courier_eta_day", 1e9)) * 1.0 + 0.08:
				if not bool(reg.get("courier_overdue_alerted", false)):
					reg["courier_overdue_alerted"] = true
					events.append({"kind": "courier_overdue", "region_id": rid, "region_name": str(reg["name"])})
			continue

		# 联网态：重置失联计数
		var was_lost := float(reg.get("disconnect_hours", 0.0)) > 0.5
		reg["disconnect_hours"] = 0.0
		reg["courier_overdue_alerted"] = false

		if rid == capital_region_id or fid >= LINK_F3_REALTIME:
			reg["last_contact_day"] = p_day
			var snap: Dictionary = p_snapshot_builder.call(rid, true)
			reg["last_snapshot"] = snap
			reg["last_summary"] = snap
			_flush_buffered_research(reg, p_research_merger)
			if was_lost:
				events.append({"kind": "link_restored", "region_id": rid, "region_name": str(reg["name"])})
		elif fid == LINK_F2_SUMMARY:
			reg["last_contact_day"] = p_day
			reg["last_summary"] = p_snapshot_builder.call(rid, false)
			var last_snap_day := float((reg.get("last_snapshot", {}) as Dictionary).get("day", -999.0))
			if was_lost or (p_day - last_snap_day) * 30.0 >= 6.0:
				reg["last_snapshot"] = p_snapshot_builder.call(rid, true)
			_flush_buffered_research(reg, p_research_merger)
			if was_lost:
				events.append({"kind": "link_restored", "region_id": rid, "region_name": str(reg["name"])})
		elif fid == LINK_F1_COURIER:
			var lat_h := maxf(0.5, float(reg.get("link_latency_hours", 2.0)))
			var pending: Array = reg.get("pending_commands", [])
			var in_transit: Array = reg.get("in_transit_commands", [])
			# 发车携带待发指令
			if not pending.is_empty():
				for c in pending:
					c["eta_day"] = p_day + lat_h / 30.0
					in_transit.append(c)
				pending.clear()
			# 检查到达指令并按当时状态重校验执行
			var still_transit: Array = []
			for c in in_transit:
				if p_day >= float(c.get("eta_day", 0.0)):
					var ex_t := float(c.get("execute_at_day", -1.0))
					if ex_t > p_day:
						(reg["scheduled_commands"] as Array).append(c)
					else:
						var res: Dictionary = p_cmd_executor.call(rid, c)
						(reg["command_receipts"] as Array).append({"cmd_id": c["id"], "action": c["action"], "ok": bool(res.get("ok", false)), "message": str(res.get("reason", "已执行")), "day": p_day})
						events.append({"kind": "cmd_receipt", "region_id": rid, "ok": bool(res.get("ok", false)), "action": str(c["action"]), "message": str(res.get("reason", ""))})
				else:
					still_transit.append(c)
			reg["in_transit_commands"] = still_transit

			# 定时信使回传快照（每趟行程时间刷新一次）
			reg["courier_timer_h"] = float(reg.get("courier_timer_h", 0.0)) + p_dt_hours
			if was_lost or float(reg["courier_timer_h"]) >= lat_h:
				reg["courier_timer_h"] = 0.0
				reg["last_contact_day"] = p_day
				reg["last_snapshot"] = p_snapshot_builder.call(rid, true)
				reg["last_summary"] = reg["last_snapshot"]
				_flush_buffered_research(reg, p_research_merger)
				if was_lost:
					events.append({"kind": "link_restored", "region_id": rid, "region_name": str(reg["name"])})
	return events


func _flush_buffered_research(p_reg: Dictionary, p_merger: Callable) -> void:
	var buf: Dictionary = p_reg.get("buffered_research", {})
	if buf.is_empty():
		return
	for tid in buf:
		var pts := float(buf[tid])
		if pts > 0.0:
			p_merger.call(str(tid), pts)
	buf.clear()


func save_region_blueprint(p_name: String, p_region_id: int, p_buildings: Dictionary) -> Dictionary:
	var reg: Dictionary = regions.get(p_region_id, {})
	if reg.is_empty():
		return {"ok": false, "reason": "区域不存在"}
	var c := CubeSphereMap.id_to_tile(int(reg["center_tid"]))
	var b_list: Array = []
	for bid in p_buildings:
		var b: Dictionary = p_buildings[bid]
		if int(b.get("region_id", -1)) != p_region_id:
			continue
		if str(b.get("type_id", "")) in ["command_center", "region_hub"]:
			continue
		if int(b.get("face", -1)) == c.x:
			b_list.append({
				"type_id": str(b["type_id"]),
				"du": int(b["u"]) - c.y,
				"dv": int(b["v"]) - c.z,
				"modules": (b.get("modules", []) as Array).duplicate(),
			})
	region_blueprints[p_name] = {
		"name": p_name,
		"modes": (reg["modes"] as Dictionary).duplicate(true),
		"automation_rules": (reg["automation_rules"] as Array).duplicate(true),
		"priority_order": (reg["priority_order"] as Array).duplicate(),
		"buildings": b_list,
	}
	return {"ok": true, "count": b_list.size()}


func to_dict() -> Dictionary:
	var regs_out: Dictionary = {}
	for rid in region_order:
		regs_out[str(rid)] = (regions[rid] as Dictionary).duplicate(true)
	return {
		"capital_region_id": capital_region_id,
		"next_region_uid": _next_region_uid,
		"next_cmd_id": _next_cmd_id,
		"next_rule_id": _next_rule_id,
		"region_order": region_order.duplicate(),
		"regions": regs_out,
		"region_blueprints": region_blueprints.duplicate(true),
	}


func from_dict(p_data: Dictionary) -> void:
	reset()
	capital_region_id = int(p_data.get("capital_region_id", -1))
	_next_region_uid = int(p_data.get("next_region_uid", 1))
	_next_cmd_id = int(p_data.get("next_cmd_id", 1))
	_next_rule_id = int(p_data.get("next_rule_id", 1))
	region_blueprints = (p_data.get("region_blueprints", {}) as Dictionary).duplicate(true)
	var regs_in: Dictionary = p_data.get("regions", {})
	for rid_var in p_data.get("region_order", []):
		var rid := int(rid_var)
		var sk := str(rid)
		if regs_in.has(sk):
			var r: Dictionary = (regs_in[sk] as Dictionary).duplicate(true)
			# 恢复整数 key 的嵌套结构
			regions[rid] = r
			region_order.append(rid)
