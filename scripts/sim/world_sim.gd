class_name WorldSim
extends RefCounted
## v5 文明核心模拟引擎：
## 统一建筑效率 y=f(a,b,c,d,e)、同类建筑温度阈值波动与人货同灭、两班倒通勤扣工时、
## 个体粮水缓存+固定消耗、脱水通用产水/依河直取水、专门培育建筑、指挥中心 5 留 1 脱水产水与 10 人供应队、
## 多维科技资源解锁、蓝图复制与双结局+无尽模式。

const GameDataScript = preload("res://scripts/sim/game_data.gd")
const CubeSphereMapScript = preload("res://scripts/sim/cube_sphere_map.gd")
const NetworkEngineScript = preload("res://scripts/sim/network_engine.gd")

const FOOD_PER_PERSON_DAY := 1.0
const WATER_PER_PERSON_DAY := 0.06  # m³/人·天
const PERSON_BUFFER_MAX_DAYS := 3.0
const COMMANDER_DEHYDRATE_WATER_M3 := 0.08
const ARK_TOTAL_PROGRESS := 100.0

var data: GameDataScript
var map: CubeSphereMapScript
var net: NetworkEngineScript

# 全局资源（现实物理单位）与多维科技资源
var resources: Dictionary = {}
var net_rates: Dictionary = {}

# 建筑表与格占位 buildings[bid] = Dictionary；occupied_tiles[tid] = bid
var buildings: Dictionary = {}
var occupied_tiles: Dictionary = {}
var _next_building_id: int = 1
var founded_tid: int = -1
var cc_id: int = -1

# 人口双统计（无血条、无个体编号）+ 随身粮水缓存 + 脱水人口
var total_people_ever: int = 0
var awake_residents: int = 0
var dehydrated_pop: int = 0
var person_food_buffer_days: float = 3.0
var person_water_buffer_days: float = 3.0
var _pop_growth_acc: float = 0.0
var _dehydrate_acc: float = 0.0
var _rehydrate_acc: float = 0.0
var dehydrate_mode: String = "idle"  # idle | dehydrate | rehydrate
var dehydrate_water_reclaimed_m3: float = 0.0

# 指挥中心“文明水晶”状态
var cc_awake_commanders: int = 5
var cc_dehydrated_commanders: int = 0
var cc_supply_assigned: int = 4      # 0..10
var cc_supply_dispatch: bool = true
var cc_reserve_food: float = 180.0
var cc_reserve_water: float = 28.0
var cc_reserve_fuel: float = 40.0
var cc_reserve_power_kwh: float = 240.0

# 多维科技解锁与告警认知层级（L0/L1/L2）
var unlocked_techs: Array[String] = []
var alert_tier: int = 0

# 行星防卫、轨道推力与双结局状态
var active_engine_thrust: float = 0.0
var active_shield_strength: float = 0.0
var ark_progress: float = 0.0
var civilization_number: int = 184
var reboot_count: int = 0
var victory_type: String = ""        # "" | "single_star" | "escape"
var endless_mode: bool = false
var game_over_reason: String = ""

# 统计与编年史
var food_days_left: float = 30.0
var water_days_left: float = 30.0
var damaged_building_count: int = 0
var blueprints: Dictionary = {}      # name -> Array[{type, du, dv}]
var chronicle: Array = []


func setup(p_data: GameDataScript, p_map: CubeSphereMapScript, p_net: NetworkEngineScript) -> void:
	data = p_data
	map = p_map
	net = p_net
	resources.clear()
	net_rates.clear()
	for rid in data.resource_order:
		resources[rid] = 0.0
		net_rates[rid] = 0.0
	buildings.clear()
	occupied_tiles.clear()
	_next_building_id = 1
	founded_tid = -1
	cc_id = -1
	total_people_ever = 0
	awake_residents = 0
	dehydrated_pop = 0
	person_food_buffer_days = PERSON_BUFFER_MAX_DAYS
	person_water_buffer_days = PERSON_BUFFER_MAX_DAYS
	dehydrate_mode = "idle"
	dehydrate_water_reclaimed_m3 = 0.0
	cc_awake_commanders = 5
	cc_dehydrated_commanders = 0
	cc_supply_assigned = 4
	cc_supply_dispatch = true
	cc_reserve_food = 180.0
	cc_reserve_water = 28.0
	cc_reserve_fuel = 40.0
	cc_reserve_power_kwh = 240.0
	unlocked_techs.clear()
	alert_tier = 0
	active_engine_thrust = 0.0
	active_shield_strength = 0.0
	ark_progress = 0.0
	civilization_number = 184
	reboot_count = 0
	victory_type = ""
	endless_mode = false
	game_over_reason = ""
	blueprints.clear()
	chronicle.clear()


func get_current_alive() -> int:
	return awake_residents + dehydrated_pop + cc_awake_commanders + cc_dehydrated_commanders + cc_supply_assigned


func get_housing_capacity() -> int:
	var cap := 0
	for bid in buildings:
		var b: Dictionary = buildings[bid]
		if bool(b["damaged"]):
			continue
		var def := data.get_building(str(b["type"]))
		var h := int(def.get("housing", 0))
		if h > 0:
			cap += int(roundf(float(h) * (1.0 + 0.5 * float(int(b["level"]) - 1))))
	return cap


func get_vault_capacity() -> int:
	var cap := 0
	for bid in buildings:
		var b: Dictionary = buildings[bid]
		if bool(b["damaged"]):
			continue
		var def := data.get_building(str(b["type"]))
		var v := int(def.get("vault_cap", 0))
		if v > 0:
			cap += int(roundf(float(v) * (1.0 + 1.0 * float(int(b["level"]) - 1))))
	return cap


func get_max_conduit_width() -> int:
	if "metallurgy" in unlocked_techs:
		return 3
	if "hydraulics" in unlocked_techs:
		return 2
	return 1


func is_building_unlocked(p_type_id: String) -> bool:
	var def := data.get_building(p_type_id)
	var req := str(def.get("unlock_tech", ""))
	return req.is_empty() or (req in unlocked_techs)


func can_afford(p_cost: Dictionary) -> bool:
	for rid in p_cost:
		if float(resources.get(rid, 0.0)) + 1e-6 < float(p_cost[rid]):
			return false
	return true


func spend(p_cost: Dictionary) -> void:
	for rid in p_cost:
		resources[rid] = maxf(0.0, float(resources.get(rid, 0.0)) - float(p_cost[rid]))


# ── 开局冷启动：指挥中心 + 居所 + 物质/送人/通信初始中心 + 共享道路 ──

func found_civilization(p_tid: int) -> Dictionary:
	if founded_tid >= 0:
		return {"ok": false, "reason": "发源地已确立"}
	var c := CubeSphereMapScript.id_to_tile(p_tid)
	if not map.is_rect_buildable(c.x, c.y - 4, c.z - 4, 12):
		return {"ok": false, "reason": "发源地周边需要平坦可建陆地"}

	founded_tid = p_tid
	# 初始物质中心预存的开局资源（含食物、水与基础建材）
	resources["food"] = 320.0
	resources["water"] = 90.0
	resources["stone"] = 140.0
	resources["metal"] = 70.0
	resources["fuel"] = 35.0

	var cc := _create_building("command_center", c.x, c.y - 2, c.z - 2)
	cc_id = int(cc["id"])
	var sh := _create_building("shelter", c.x, c.y + 3, c.z - 2)
	var hm := _create_building("hub_material", c.x, c.y - 2, c.z + 3)
	var hp := _create_building("hub_people", c.x, c.y + 1, c.z + 3)
	var hc := _create_building("hub_comm", c.x, c.y + 4, c.z + 3)

	# 铺设开局共享基础道路（前期一条道路同时承载物质、送人、通信与人力运水！）
	for du in range(-3, 7):
		net.place_conduit_tile("road", CubeSphereMapScript.tile_id(c.x, c.y + du, c.z + 2), 1)
	for dv in range(-2, 4):
		net.place_conduit_tile("road", CubeSphereMapScript.tile_id(c.x, c.y + 2, c.z + dv), 1)
	# 建立初始逻辑线路（物质输出至居所/指挥中心、送人网 1 进 1 出、通信网接入）
	net.lay_line_between("material", int(hm["id"]), int(hm["center_tid"]), int(sh["center_tid"]), "road", buildings, 1)
	net.lay_line_between("people", int(hp["id"]), int(sh["center_tid"]), int(hp["center_tid"]), "road", buildings, 1)
	net.lay_line_between("comm", int(hc["id"]), int(cc["center_tid"]), int(hc["center_tid"]), "road", buildings, 1)

	awake_residents = 24
	total_people_ever = awake_residents + cc_awake_commanders + cc_supply_assigned
	net.recompute_topology(buildings)
	add_chronicle(0.0, "found", "第 %d 号文明点燃火种" % civilization_number,
		"指挥中心、初始居所与物质/送人/通信三大基础网络中心已直连落成，%d 名先驱者开启三体求生。" % total_people_ever)
	return {"ok": true, "cc_id": cc_id}


func _create_building(p_type_id: String, p_face: int, p_u: int, p_v: int) -> Dictionary:
	var def := data.get_building(p_type_id)
	var sz := int(def.get("size", 2))
	var bid := _next_building_id
	_next_building_id += 1
	var center_tid := CubeSphereMapScript.tile_id(p_face, clampi(p_u + sz / 2, 0, CubeSphereMapScript.FACE_SIZE - 1),
		clampi(p_v + sz / 2, 0, CubeSphereMapScript.FACE_SIZE - 1))
	var jitter_amp := float(def.get("threshold_jitter", 2.5))
	var jitter := _building_jitter(bid, jitter_amp)
	var b := {
		"id": bid,
		"type": p_type_id,
		"face": p_face,
		"u": p_u,
		"v": p_v,
		"size": sz,
		"center_tid": center_tid,
		"level": 1,
		"reinforced": 0,
		"priority": 0 if p_type_id == "command_center" else (1 if bool(def.get("is_hub", false)) else 3),
		"enabled": true,
		"damaged": false,
		"opt_min": float(def.get("opt_min", 0.0)),
		"opt_max": float(def.get("opt_max", 40.0)),
		"dmg_min": float(def.get("dmg_min", -25.0)) + jitter,
		"dmg_max": float(def.get("dmg_max", 60.0)) + jitter,
		"rad_safe": float(def.get("rad_safe", 3.0)),
		"rad_dmg": float(def.get("rad_dmg", 14.0)),
		"battery_level": 0,
		"battery_kwh": float(def.get("battery_kwh", 0.0)),
		"tank_level": 0,
		"tank_m3": float(def.get("tank_m3", 0.0)),
		"efficiency": 1.0,
		"factors": {"a": 1.0, "b": 1.0, "c": 1.0, "d": 1.0, "e": 1.0},
		"assigned_workers": 0,
		"residents": 0,
		"vault_stored": 0,
		"river_adjacent": map.is_rect_adjacent_to_river(p_face, p_u, p_v, sz),
		"deposit_kind": map.get_rect_deposit_kind(p_face, p_u, p_v, sz),
		"internal_stock": {},
	}
	buildings[bid] = b
	for dv in sz:
		for du in sz:
			occupied_tiles[CubeSphereMapScript.tile_id(p_face, p_u + du, p_v + dv)] = bid
	if bool(def.get("is_hub", false)):
		net.register_hub(b)
	return b


# ── 建筑放置、升级、加固、拆除与蓝图 ─────────────────────

func check_placement(p_type_id: String, p_face: int, p_u: int, p_v: int, p_ignore_unlock: bool = false) -> Dictionary:
	var def := data.get_building(p_type_id)
	if def.is_empty() or not bool(def.get("buildable", true)):
		return {"ok": false, "reason": "该建筑不可手动建造"}
	if not p_ignore_unlock and not is_building_unlocked(p_type_id):
		var tname := str(data.get_tech(str(def.get("unlock_tech", ""))).get("name", ""))
		return {"ok": false, "reason": "需先解锁科技：%s" % tname}
	var cost: Dictionary = def.get("cost", {})
	if not can_afford(cost):
		return {"ok": false, "reason": "建材不足（需 %s）" % data.format_cost(cost)}
	var sz := int(def.get("size", 2))
	if not map.is_rect_buildable(p_face, p_u, p_v, sz):
		return {"ok": false, "reason": "占地 %d×%d 包含不可建地形（海洋/河道/山脉）" % [sz, sz]}
	for dv in sz:
		for du in sz:
			if occupied_tiles.has(CubeSphereMapScript.tile_id(p_face, p_u + du, p_v + dv)):
				return {"ok": false, "reason": "目标区域与已有建筑重叠"}
	if bool(def.get("require_river", false)) and not map.is_rect_adjacent_to_river(p_face, p_u, p_v, sz):
		return {"ok": false, "reason": "必须紧贴河道建造以抽取河水"}
	var req_dep := str(def.get("require_deposit", ""))
	if not req_dep.is_empty():
		var want_k := CubeSphereMapScript.DEP_MINERAL if req_dep == "mineral" else CubeSphereMapScript.DEP_FUEL
		if map.get_rect_deposit_kind(p_face, p_u, p_v, sz) != want_k:
			return {"ok": false, "reason": "必须建造在对应矿脉上"}
	# 接触即连接规则：普通建造需与已有网络触手接触（新建网络中心允许在任意陆地开拓前哨）
	if not bool(def.get("is_hub", false)) and not net.has_any_network_contact(p_face, p_u, p_v, sz):
		# 也允许紧贴已有建筑以便玩家快速扩张
		if not _is_adjacent_to_any_building(p_face, p_u, p_v, sz):
			return {"ok": false, "reason": "需先将网络触手（道路/管线）铺设接触到施工区"}
	return {"ok": true}


func place_building(p_type_id: String, p_face: int, p_u: int, p_v: int, p_ignore_unlock: bool = false) -> Dictionary:
	var chk := check_placement(p_type_id, p_face, p_u, p_v, p_ignore_unlock)
	if not chk["ok"]:
		return chk
	var def := data.get_building(p_type_id)
	spend(def.get("cost", {}))
	var b := _create_building(p_type_id, p_face, p_u, p_v)
	# 自动将触碰该建筑周围的道路连通，并在新建跨网交换器时尝试桥接最近的两座同类中心
	if bool(def.get("is_exchanger", false)):
		_auto_bind_exchanger(b)
	net.recompute_topology(buildings)
	return {"ok": true, "building_id": int(b["id"])}


func _auto_bind_exchanger(p_ex_b: Dictionary) -> void:
	for nt in NetworkEngineScript.NET_TYPES:
		var candidates: Array = []
		for hid in net.hub_states:
			if str(net.hub_states[hid]["net_type"]) == nt and buildings.has(hid):
				var d := CubeSphereMapScript.tile_distance_approx(int(p_ex_b["center_tid"]), int(buildings[hid]["center_tid"]))
				candidates.append({"hid": int(hid), "d": d})
		if candidates.size() >= 2:
			candidates.sort_custom(func(a, b): return float(a["d"]) < float(b["d"]))
			var res := net.register_exchanger(p_ex_b, nt, int(candidates[0]["hid"]), int(candidates[1]["hid"]))
			if res["ok"]:
				return


func upgrade_building(p_bid: int) -> Dictionary:
	if not buildings.has(p_bid):
		return {"ok": false, "reason": "建筑不存在"}
	var b: Dictionary = buildings[p_bid]
	var lvl := int(b["level"])
	if lvl >= 3:
		return {"ok": false, "reason": "已升至最高 3 级"}
	var cost := {"stone": 16.0 * float(lvl), "metal": 14.0 * float(lvl)}
	if lvl >= 2:
		cost["alloy"] = 10.0
	if not can_afford(cost):
		return {"ok": false, "reason": "升级建材不足（需 %s）" % data.format_cost(cost)}
	spend(cost)
	b["level"] = lvl + 1
	b["opt_min"] = float(b["opt_min"]) - 8.0
	b["opt_max"] = float(b["opt_max"]) + 10.0
	b["dmg_min"] = float(b["dmg_min"]) - 16.0
	b["dmg_max"] = float(b["dmg_max"]) + 20.0
	b["rad_safe"] = float(b["rad_safe"]) + 3.0
	b["rad_dmg"] = float(b["rad_dmg"]) + 8.0
	var def := data.get_building(str(b["type"]))
	if bool(def.get("is_hub", false)):
		var elec := "electrification" in unlocked_techs
		net.upgrade_hub(p_bid, lvl + 1, elec)
		net.recompute_topology(buildings)
	return {"ok": true, "level": lvl + 1}


func reinforce_building(p_bid: int) -> Dictionary:
	if not buildings.has(p_bid):
		return {"ok": false, "reason": "建筑不存在"}
	var b: Dictionary = buildings[p_bid]
	var r := int(b["reinforced"])
	if r >= 3:
		return {"ok": false, "reason": "结构加固已达上限"}
	var cost := {"stone": 12.0 * float(r + 1), "metal": 8.0 * float(r + 1)}
	if not can_afford(cost):
		return {"ok": false, "reason": "加固建材不足"}
	spend(cost)
	b["reinforced"] = r + 1
	b["dmg_min"] = float(b["dmg_min"]) - 12.0
	b["dmg_max"] = float(b["dmg_max"]) + 14.0
	b["rad_dmg"] = float(b["rad_dmg"]) + 5.0
	return {"ok": true, "reinforced": r + 1}


func install_building_buffer(p_bid: int, p_kind: String) -> Dictionary:
	if not buildings.has(p_bid):
		return {"ok": false, "reason": "建筑不存在"}
	var b: Dictionary = buildings[p_bid]
	var cost := {"metal": 10.0}
	if not can_afford(cost):
		return {"ok": false, "reason": "加装缓冲舱需要金属 10t"}
	spend(cost)
	if p_kind == "battery":
		b["battery_level"] = int(b["battery_level"]) + 1
		b["battery_kwh"] = float(b["battery_kwh"]) + 80.0
	else:
		b["tank_level"] = int(b["tank_level"]) + 1
		b["tank_m3"] = float(b["tank_m3"]) + 15.0
	return {"ok": true}


func set_building_priority(p_bid: int, p_priority: int) -> Dictionary:
	if not buildings.has(p_bid):
		return {"ok": false, "reason": "建筑不存在"}
	if int(p_bid) == cc_id:
		return {"ok": false, "reason": "指挥中心锁定全局最高优先级 0"}
	buildings[p_bid]["priority"] = clampi(p_priority, 1, 5)
	return {"ok": true}


func set_building_enabled(p_bid: int, p_enabled: bool, p_bypass_comm: bool = false) -> Dictionary:
	if not buildings.has(p_bid):
		return {"ok": false, "reason": "建筑不存在"}
	if int(p_bid) == cc_id:
		return {"ok": false, "reason": "指挥中心不可关闭"}
	var cs: Dictionary = net.comm_status.get(p_bid, {"connected": false})
	if not p_bypass_comm and not bool(cs.get("connected", false)):
		return {"ok": false, "reason": "该设施未接入通信网，无法远程启停（含黑启动）！"}
	buildings[p_bid]["enabled"] = p_enabled
	return {"ok": true}


## 拆除建筑并回收 50% 建材；居住建筑拆除强制要求三选一处置人口（transfer / dehydrate / evict）。
func demolish_building(p_bid: int, p_resident_action: String = "transfer") -> Dictionary:
	if not buildings.has(p_bid):
		return {"ok": false, "reason": "建筑不存在"}
	var b: Dictionary = buildings[p_bid]
	var def := data.get_building(str(b["type"]))
	if not bool(def.get("demolishable", true)):
		return {"ok": false, "reason": "核心指挥中心不可拆除"}
	var is_housing := int(def.get("housing", 0)) > 0
	var lost_pop := 0
	if is_housing and awake_residents > 0:
		var other_cap := get_housing_capacity() - int(roundf(float(def["housing"]) * (1.0 + 0.5 * float(int(b["level"]) - 1))))
		var overflow := maxi(0, awake_residents - maxi(0, other_cap))
		if overflow > 0:
			match p_resident_action:
				"transfer":
					return {"ok": false, "reason": "其余居所空位不足（超出 %d 人），请先建新居所，或选择「脱水入库」/「强制驱赶」" % overflow}
				"dehydrate":
					var free_vault := maxi(0, get_vault_capacity() - dehydrated_pop)
					if free_vault < overflow:
						return {"ok": false, "reason": "脱水仓库剩余容量仅 %d，不足以收容 %d 人" % [free_vault, overflow]}
					awake_residents -= overflow
					dehydrated_pop += overflow
					resources["water"] = float(resources.get("water", 0.0)) + float(overflow) * 0.08
				"evict":
					# 强制驱赶：极迫不得已的严重损失行为
					awake_residents -= overflow
					lost_pop = overflow
					add_chronicle(0.0, "chaos", "拆除居所强制驱赶", "因无处安置，强制驱赶导致 %d 名居民流失。" % overflow)
				_:
					return {"ok": false, "reason": "请指定居住建筑拆除处置方式"}

	# 回收 50% 建材
	var cost: Dictionary = def.get("cost", {})
	for rid in cost:
		resources[rid] = float(resources.get(rid, 0.0)) + float(cost[rid]) * 0.5
	var sz := int(b["size"])
	for dv in sz:
		for du in sz:
			occupied_tiles.erase(CubeSphereMapScript.tile_id(int(b["face"]), int(b["u"]) + du, int(b["v"]) + dv))
	if bool(def.get("is_hub", false)):
		net.unregister_hub(p_bid)
	buildings.erase(p_bid)
	net.recompute_topology(buildings)
	return {"ok": true, "lost_pop": lost_pop}


# ── 指挥中心 5 留 1 脱水产水、10 人供应队与文明重启 ─────────

func set_commander_dehydrated_count(p_target_dehydrated: int) -> Dictionary:
	var total_cmd := cc_awake_commanders + cc_dehydrated_commanders
	if p_target_dehydrated < 0:
		return {"ok": false, "reason": "脱水人数不可为负"}
	if p_target_dehydrated >= total_cmd or p_target_dehydrated > 4:
		return {"ok": false, "reason": "必须至少保留 1 名清醒指挥员坐镇中枢"}
	var target := p_target_dehydrated
	var delta := target - cc_dehydrated_commanders
	if delta > 0:
		# 原地脱水并回收液态水存入指挥中心库存！
		cc_awake_commanders -= delta
		cc_dehydrated_commanders += delta
		cc_reserve_water += float(delta) * COMMANDER_DEHYDRATE_WATER_M3
	elif delta < 0:
		var wake := -delta
		var water_need := float(wake) * COMMANDER_DEHYDRATE_WATER_M3
		if cc_reserve_water < water_need:
			return {"ok": false, "reason": "指挥中心储备水不足（需 %.2f m³）" % water_need}
		cc_reserve_water -= water_need
		cc_dehydrated_commanders -= wake
		cc_awake_commanders += wake
	return {"ok": true, "awake": cc_awake_commanders, "dehydrated": cc_dehydrated_commanders}


func set_cc_supply_config(p_count: int, p_dispatch: bool) -> Dictionary:
	var target := clampi(p_count, 0, 10)
	var delta := target - cc_supply_assigned
	var lost := 0
	if delta > 0:
		if awake_residents < delta:
			return {"ok": false, "reason": "外部可用居住人口不足 %d 人" % delta}
		awake_residents -= delta
		cc_supply_assigned += delta
	elif delta < 0:
		var leave := -delta
		var free_housing := maxi(0, get_housing_capacity() - awake_residents)
		var saved := mini(leave, free_housing)
		awake_residents += saved
		lost = leave - saved
		cc_supply_assigned -= leave
	cc_supply_dispatch = p_dispatch
	return {"ok": true, "assigned": cc_supply_assigned, "dispatch": cc_supply_dispatch, "lost": lost}


func trigger_cc_reboot(p_day: float) -> Dictionary:
	if cc_awake_commanders <= 0:
		return {"ok": false, "reason": "指挥中心已失守"}
	if awake_residents >= 5:
		return {"ok": false, "reason": "仅当外部清醒人口不足 5 人时可激活绝境火种重启"}
	if cc_reserve_food < 20.0 or cc_reserve_water < 2.0:
		return {"ok": false, "reason": "指挥中心战略储备低于最低重启门槛"}
	# 分割一半剩余储备，生成 5 名先驱者外出重启文明
	var half_food := cc_reserve_food * 0.5
	var half_water := cc_reserve_water * 0.5
	var half_fuel := cc_reserve_fuel * 0.5
	cc_reserve_food -= half_food
	cc_reserve_water -= half_water
	cc_reserve_fuel -= half_fuel
	resources["food"] = float(resources.get("food", 0.0)) + half_food
	resources["water"] = float(resources.get("water", 0.0)) + half_water
	resources["fuel"] = float(resources.get("fuel", 0.0)) + half_fuel
	resources["stone"] = maxf(float(resources.get("stone", 0.0)), 30.0)
	awake_residents += 5
	total_people_ever += 5
	civilization_number += 1
	reboot_count += 1
	add_chronicle(p_day, "era", "第 %d 号文明绝境重启" % civilization_number,
		"指挥中心分割一半储备（口粮 %.0f / 水 %.1f m³），派出 5 名先驱者重建地表文明。" % [half_food, half_water])
	return {"ok": true, "civ_number": civilization_number}


# ── 多维科技资源解锁（无时代硬门禁） ─────────────────────

func can_unlock_tech(p_tech_id: String) -> Dictionary:
	if p_tech_id in unlocked_techs:
		return {"ok": false, "reason": "已解锁"}
	var td := data.get_tech(p_tech_id)
	if td.is_empty():
		return {"ok": false, "reason": "未知科技"}
	for pre in td.get("prereqs", []):
		if not (str(pre) in unlocked_techs):
			var pn := str(data.get_tech(str(pre)).get("name", str(pre)))
			return {"ok": false, "reason": "需前置：%s" % pn}
	var cost: Dictionary = td.get("cost", {})
	if not can_afford(cost):
		return {"ok": false, "reason": "科技资源不足（需 %s）" % data.format_cost(cost)}
	return {"ok": true}


func unlock_tech(p_tech_id: String, p_day: float) -> Dictionary:
	var chk := can_unlock_tech(p_tech_id)
	if not chk["ok"]:
		return chk
	var td := data.get_tech(p_tech_id)
	spend(td.get("cost", {}))
	unlocked_techs.append(p_tech_id)
	var new_tier := int(td.get("alert_tier", 0))
	if new_tier > alert_tier:
		alert_tier = new_tier
	add_chronicle(p_day, "tech", "解锁科技：%s" % str(td.get("name", p_tech_id)), str(td.get("effect", "")))
	return {"ok": true, "tech": td}


func compute_obs_noise_scale() -> float:
	var power := 0.0
	for bid in buildings:
		var b: Dictionary = buildings[bid]
		if bool(b["damaged"]) or not bool(b["enabled"]):
			continue
		var def := data.get_building(str(b["type"]))
		power += float(def.get("forecast_power", 0.0)) * float(b["efficiency"])
	var base := 1.0
	if "thermometry" in unlocked_techs:
		base *= 0.75
	if "radio_comm" in unlocked_techs:
		base *= 0.65
	return clampf(base / (1.0 + power * 0.55), 0.05, 1.2)


# ── 蓝图保存与复制 ─────────────────────────────────────

func save_blueprint(p_name: String, p_center_bid: int, p_radius: int = 12) -> Dictionary:
	if not buildings.has(p_center_bid):
		return {"ok": false, "reason": "请先选中蓝图中心建筑"}
	var cb: Dictionary = buildings[p_center_bid]
	var cf := int(cb["face"])
	var cu := int(cb["u"])
	var cv := int(cb["v"])
	var entries: Array = []
	for bid in buildings:
		var b: Dictionary = buildings[bid]
		if int(b["face"]) != cf or str(b["type"]) == "command_center":
			continue
		var du := int(b["u"]) - cu
		var dv := int(b["v"]) - cv
		if absi(du) <= p_radius and absi(dv) <= p_radius:
			entries.append({"type": str(b["type"]), "du": du, "dv": dv})
	if entries.is_empty():
		return {"ok": false, "reason": "范围内无非指挥中心可复刻建筑"}
	blueprints[p_name] = entries
	return {"ok": true, "count": entries.size()}


func apply_blueprint(p_name: String, p_tid: int) -> Dictionary:
	if not blueprints.has(p_name):
		return {"ok": false, "reason": "蓝图不存在"}
	var c := CubeSphereMapScript.id_to_tile(p_tid)
	var built := 0
	for e in blueprints[p_name]:
		var res := place_building(str(e["type"]), c.x, c.y + int(e["du"]), c.z + int(e["dv"]))
		if res["ok"]:
			built += 1
	return {"ok": built > 0, "built": built, "reason": "" if built > 0 else "目标区空间或建材不足"}


# ── 主模拟步进（统一效率公式 + 阈值波动人货同灭 + 脱水产水 + 结局） ──

func step(p_dt_days: float, p_day: float, p_sky_climate: Dictionary, p_sky) -> Dictionary:
	var summary := {
		"damaged_now": [],
		"pop_died": 0,
		"game_over": "",
		"victory": "",
		"net_events": {},
	}
	if not game_over_reason.is_empty():
		return summary

	for rid in data.resource_order:
		net_rates[rid] = 0.0

	# 1. 更新网络层、区块调温与移动小建筑，并以真实恒星电磁波频谱（IR/VIS/UV/Xγ）驱动 6,534 块 128×128 气候环境计算
	var net_ev := net.step(p_dt_days, buildings, {
		"cc_id": cc_id,
		"assigned": cc_supply_assigned,
		"dispatch": cc_supply_dispatch,
	})
	summary["net_events"] = net_ev
	var em_sources: Array = p_sky.get_star_em_sources(p_sky.get_rotation_deg()) if p_sky != null else []
	map.step_environment(p_dt_days, p_sky_climate, net.block_thermal_c, em_sources, active_shield_strength)

	# 2. 按优先级排序分配两班倒工人（优先级 0 指挥中心 → 1 网络中心 → 2~5 普通建筑）
	var sorted_bids: Array = buildings.keys()
	sorted_bids.sort_custom(func(a, b): return int(buildings[a]["priority"]) < int(buildings[b]["priority"]))
	var available_workers := awake_residents
	for bid in sorted_bids:
		var b: Dictionary = buildings[bid]
		var def := data.get_building(str(b["type"]))
		var req_w := int(def.get("workers", 0))
		if bool(b["damaged"]) or not bool(b["enabled"]) or req_w <= 0:
			b["assigned_workers"] = 0
			continue
		var give := mini(available_workers, req_w)
		b["assigned_workers"] = give
		available_workers -= give

	# 3. 逐建筑执行：极端环境损坏（人货同灭）与统一效率公式 y = f(a,b,c,d,e)
	var light := clampf(float(p_sky_climate.get("light", 1.0)), 0.0, 3.0)
	active_engine_thrust = 0.0
	active_shield_strength = 0.0
	damaged_building_count = 0
	var total_water_prod_day := 0.0
	var total_water_cons_day := 0.0
	var total_food_prod_day := 0.0
	var total_pop_growth_day := 0.0
	var total_dehyd_cap := 0.0
	var total_rehyd_cap := 0.0

	for bid in sorted_bids:
		var b: Dictionary = buildings[bid]
		var def := data.get_building(str(b["type"]))
		var blk := map.get_block_at(int(b["face"]), int(b["u"]), int(b["v"]))
		var local_temp := float(blk.get("temp_c", 18.0))
		var local_rad := float(blk.get("rad_msv", 0.5))

		if bool(b["damaged"]):
			damaged_building_count += 1
			b["efficiency"] = 0.0
			continue

		# 建筑损坏判定（无血条；同类建筑在基础阈值上下有确定性波动；损坏则内部资源直接消失且人员一同死亡！）
		if local_temp < float(b["dmg_min"]) or local_temp > float(b["dmg_max"]) or local_rad > float(b["rad_dmg"]):
			b["damaged"] = true
			b["efficiency"] = 0.0
			b["internal_stock"] = {}
			damaged_building_count += 1
			summary["damaged_now"].append(int(bid))
			if int(bid) == cc_id:
				cc_awake_commanders = 0
				cc_dehydrated_commanders = 0
				cc_supply_assigned = 0
				game_over_reason = "极端天象击穿指挥中心防御极限（%.1f°C / %.1f mSv/h），中枢覆灭，文明终结。" % [local_temp, local_rad]
				summary["game_over"] = game_over_reason
				return summary
			var killed := int(b["assigned_workers"])
			if int(def.get("housing", 0)) > 0:
				var h_share := mini(awake_residents, int(def["housing"]))
				killed = maxi(killed, h_share)
			var actual_kill := mini(awake_residents, killed)
			awake_residents -= actual_kill
			summary["pop_died"] += actual_kill
			if int(def.get("vault_cap", 0)) > 0 and dehydrated_pop > 0:
				var v_loss := mini(dehydrated_pop, int(def["vault_cap"]))
				dehydrated_pop -= v_loss
				summary["pop_died"] += v_loss
			continue

		if not bool(b["enabled"]):
			b["efficiency"] = 0.0
			continue

		# 因子 a：工人到位率 × 送人网通勤有效工时系数
		var req_w := int(def.get("workers", 0))
		var fa := 1.0
		if req_w > 0:
			var commute := net.compute_commute_efficiency(b, buildings)
			fa = (float(b["assigned_workers"]) / float(req_w)) * commute

		# 因子 b：建筑温度（适宜区间 1.0，超出线性衰减）
		var fb := 1.0
		if local_temp < float(b["opt_min"]):
			fb = clampf(1.0 - (float(b["opt_min"]) - local_temp) / maxf(8.0, float(b["opt_min"]) - float(b["dmg_min"])), 0.1, 1.0)
		elif local_temp > float(b["opt_max"]):
			fb = clampf(1.0 - (local_temp - float(b["opt_max"])) / maxf(8.0, float(b["dmg_max"]) - float(b["opt_max"])), 0.1, 1.0)

		# 因子 c：建筑辐射
		var fc := 1.0
		if local_rad > float(b["rad_safe"]):
			fc = clampf(1.0 - (local_rad - float(b["rad_safe"])) / maxf(4.0, float(b["rad_dmg"]) - float(b["rad_safe"])), 0.1, 1.0)

		# 因子 d：电力（kW；低于最低启动阈值直接停产 0，蓄电池缓冲波动）
		var req_kw := float(def.get("power_kw", 0.0))
		var fd := 1.0
		if req_kw > 0.0:
			var p_ratio := net.get_supply_ratio(int(bid), "power")
			if p_ratio < 0.99 and float(b["battery_kwh"]) > 0.5:
				var draw := minf(float(b["battery_kwh"]), req_kw * (1.0 - p_ratio) * p_dt_days * 4.0)
				b["battery_kwh"] = maxf(0.0, float(b["battery_kwh"]) - draw)
				p_ratio = minf(1.0, p_ratio + 0.5)
			elif p_ratio >= 0.99 and int(b["battery_level"]) > 0:
				b["battery_kwh"] = minf(float(b["battery_level"]) * 80.0, float(b["battery_kwh"]) + 20.0 * p_dt_days)
			var min_start := float(def.get("min_power_ratio", 0.0))
			fd = 0.0 if p_ratio < min_start else p_ratio

		# 因子 e：水量（m³/天；依河直取液态河水 或 水网供水 或 蓄水池缓冲；脱水产水模式不额外耗水）
		var req_water := float(def.get("water_m3", 0.0))
		if str(b["type"]) == "dehydrator" and dehydrate_mode != "rehydrate":
			req_water = 0.0
		var fe := 1.0
		if req_water > 0.0:
			var river_ok := bool(def.get("river_direct_water", false)) and bool(b["river_adjacent"]) and str(blk["water_state"]) == "liquid"
			if river_ok:
				fe = 1.0
			else:
				var w_need := req_water * p_dt_days
				total_water_cons_day += req_water
				if float(resources.get("water", 0.0)) >= w_need:
					resources["water"] = float(resources["water"]) - w_need
					fe = 1.0
				elif float(b["tank_m3"]) >= w_need:
					b["tank_m3"] = float(b["tank_m3"]) - w_need
					fe = 1.0
				else:
					fe = clampf(float(resources.get("water", 0.0)) / maxf(0.01, w_need), 0.0, 1.0)
					resources["water"] = 0.0

		var y := fa * fb * fc * fd * fe
		if bool(def.get("needs_light", false)):
			y *= clampf(light, 0.0, 1.4)

		# 消耗原料检查（物质网）
		var inputs: Dictionary = def.get("inputs", {})
		if not inputs.is_empty() and y > 0.001:
			var mat_scale := 1.0
			for rid in inputs:
				var need := float(inputs[rid]) * y * p_dt_days
				if need > 0.0:
					mat_scale = minf(mat_scale, clampf(float(resources.get(rid, 0.0)) / need, 0.0, 1.0))
			y *= mat_scale
			for rid in inputs:
				var used := float(inputs[rid]) * y * p_dt_days
				resources[rid] = maxf(0.0, float(resources.get(rid, 0.0)) - used)
				net_rates[rid] = float(net_rates.get(rid, 0.0)) - float(inputs[rid]) * y

		# 有限矿藏枯竭开采检查（会挖完！）
		var req_dep := str(def.get("require_deposit", ""))
		if not req_dep.is_empty() and y > 0.001:
			var want_k := CubeSphereMapScript.DEP_MINERAL if req_dep == "mineral" else CubeSphereMapScript.DEP_FUEL
			var rem := map.get_rect_deposit_remaining(int(b["face"]), int(b["u"]), int(b["v"]), int(b["size"]), want_k)
			if rem <= 0.01:
				y = 0.0
			else:
				var ext := map.extract_deposit(int(b["face"]), int(b["u"]), int(b["v"]), int(b["size"]), want_k, 20.0 * y * p_dt_days)
				y *= clampf(ext / maxf(0.01, 20.0 * y * p_dt_days), 0.0, 1.0)

		b["efficiency"] = y
		b["factors"] = {"a": fa, "b": fb, "c": fc, "d": fd, "e": fe}

		# 产出计算（资源、多维科技资源、水注入、人口培育、脱水/唤醒、行星巨构）
		var lvl_mult := 1.0 + 0.45 * float(int(b["level"]) - 1)
		var outputs: Dictionary = def.get("outputs", {})
		for rid in outputs:
			var gain := float(outputs[rid]) * y * lvl_mult * p_dt_days
			resources[rid] = float(resources.get(rid, 0.0)) + gain
			net_rates[rid] = float(net_rates.get(rid, 0.0)) + float(outputs[rid]) * y * lvl_mult
			if rid == "food":
				total_food_prod_day += float(outputs[rid]) * y * lvl_mult

		# 专用水网注水设施（普通河边设施不具备向水网送水能力！）
		if bool(def.get("water_injector", false)) and y > 0.001:
			var w_eff := y
			if bool(def.get("require_river", false)):
				w_eff *= 1.0 if str(blk["water_state"]) == "liquid" else 0.0
			elif bool(def.get("weather_collector", false)):
				var wx := str(blk["weather"])
				w_eff *= 1.35 if (wx == "rain" or wx == "snow") else 0.28
			elif bool(def.get("ice_melter", false)):
				w_eff *= 1.0 if float(blk.get("ice_m3", 0.0)) > 10.0 else 0.12
			var w_gain := float(def.get("water_produce_m3", 0.0)) * w_eff * lvl_mult * p_dt_days
			resources["water"] = float(resources.get("water", 0.0)) + w_gain
			total_water_prod_day += float(def.get("water_produce_m3", 0.0)) * w_eff * lvl_mult

		if float(def.get("pop_growth_per_day", 0.0)) > 0.0:
			total_pop_growth_day += float(def["pop_growth_per_day"]) * y * lvl_mult
		if float(def.get("dehydrate_rate", 0.0)) > 0.0:
			total_dehyd_cap += float(def["dehydrate_rate"]) * y * lvl_mult
			total_rehyd_cap += float(def.get("rehydrate_rate", 0.0)) * y * lvl_mult
		if float(def.get("engine_thrust", 0.0)) > 0.0:
			active_engine_thrust += float(def["engine_thrust"]) * y * lvl_mult
		if float(def.get("shield_power", 0.0)) > 0.0:
			active_shield_strength = minf(0.95, active_shield_strength + float(def["shield_power"]) * y)
		if bool(def.get("ark_builder", false)) and y > 0.05:
			ark_progress = minf(ARK_TOTAL_PROGRESS, ark_progress + 2.5 * y * p_dt_days)

	# 4. 指挥中心双轨最高优先级补给与消耗（极低消耗，前中期近乎忽略不计）
	var cc_people := cc_awake_commanders + cc_supply_assigned
	var cc_food_need := float(cc_people) * 0.25 * p_dt_days
	var cc_water_need := float(cc_people) * 0.02 * p_dt_days
	# 有网走网、无网靠 10 人供应队强搬、全图断产征调其他库存
	var pull_food := minf(float(resources.get("food", 0.0)), maxf(0.0, 220.0 - cc_reserve_food))
	if pull_food > 0.0:
		resources["food"] = float(resources["food"]) - pull_food
		cc_reserve_food += pull_food
	var pull_water := minf(float(resources.get("water", 0.0)), maxf(0.0, 40.0 - cc_reserve_water))
	if pull_water > 0.0:
		resources["water"] = float(resources["water"]) - pull_water
		cc_reserve_water += pull_water
	cc_reserve_food = maxf(0.0, cc_reserve_food - cc_food_need)
	cc_reserve_water = maxf(0.0, cc_reserve_water - cc_water_need)
	if cc_reserve_food <= 0.001 or cc_reserve_water <= 0.001:
		cc_awake_commanders = 0
		game_over_reason = "指挥中心战略粮水彻底耗尽，最后值守的指挥员倒下——文明失去苏醒之手，正式终结。"
		summary["game_over"] = game_over_reason
		return summary

	# 5. 普通居住人口双重消耗（食物 + 水）与个体随身几天缓存
	var food_cons_day := float(awake_residents) * FOOD_PER_PERSON_DAY
	var water_cons_day := float(awake_residents) * WATER_PER_PERSON_DAY
	total_water_cons_day += water_cons_day
	var f_need := food_cons_day * p_dt_days
	var w_need := water_cons_day * p_dt_days
	if awake_residents > 0:
		if float(resources.get("food", 0.0)) >= f_need:
			resources["food"] = float(resources["food"]) - f_need
			person_food_buffer_days = minf(PERSON_BUFFER_MAX_DAYS, person_food_buffer_days + p_dt_days * 0.5)
		else:
			resources["food"] = 0.0
			person_food_buffer_days = maxf(0.0, person_food_buffer_days - p_dt_days)
		if float(resources.get("water", 0.0)) >= w_need:
			resources["water"] = float(resources["water"]) - w_need
			person_water_buffer_days = minf(PERSON_BUFFER_MAX_DAYS, person_water_buffer_days + p_dt_days * 0.5)
		else:
			resources["water"] = 0.0
			person_water_buffer_days = maxf(0.0, person_water_buffer_days - p_dt_days)

		if person_food_buffer_days <= 0.001 or person_water_buffer_days <= 0.001:
			var starve := maxi(1, int(ceil(float(awake_residents) * 0.25 * p_dt_days)))
			var died := mini(awake_residents, starve)
			awake_residents -= died
			summary["pop_died"] += died

	net_rates["food"] = total_food_prod_day - food_cons_day
	net_rates["water"] = total_water_prod_day - total_water_cons_day
	food_days_left = float(resources.get("food", 0.0)) / maxf(0.1, food_cons_day) + person_food_buffer_days
	water_days_left = float(resources.get("water", 0.0)) / maxf(0.05, total_water_cons_day) + person_water_buffer_days

	# 6. 人口培育（专门培育建筑）与脱水/浸泡（通用脱水产水、浸泡耗水！）
	if total_pop_growth_day > 0.0 and awake_residents < get_housing_capacity():
		_pop_growth_acc += total_pop_growth_day * p_dt_days
		var born := mini(int(floor(_pop_growth_acc)), get_housing_capacity() - awake_residents)
		if born > 0:
			_pop_growth_acc -= float(born)
			awake_residents += born
			total_people_ever += born

	if dehydrate_mode == "dehydrate" and total_dehyd_cap > 0.0 and awake_residents > 0:
		var free_v := maxi(0, get_vault_capacity() - dehydrated_pop)
		_dehydrate_acc += total_dehyd_cap * p_dt_days
		var n := mini(int(floor(_dehydrate_acc)), mini(awake_residents, free_v))
		if n > 0:
			_dehydrate_acc -= float(n)
			awake_residents -= n
			dehydrated_pop += n
			# 通用脱水产水回流进水库/水网！
			var reclaimed := float(n) * 0.08
			resources["water"] = float(resources.get("water", 0.0)) + reclaimed
			dehydrate_water_reclaimed_m3 += reclaimed
	elif dehydrate_mode == "rehydrate" and total_rehyd_cap > 0.0 and dehydrated_pop > 0:
		var free_h := maxi(0, get_housing_capacity() - awake_residents)
		_rehydrate_acc += total_rehyd_cap * p_dt_days
		var max_by_water := int(floor(float(resources.get("water", 0.0)) / 0.08))
		var n := mini(int(floor(_rehydrate_acc)), mini(dehydrated_pop, mini(free_h, max_by_water)))
		if n > 0:
			_rehydrate_acc -= float(n)
			dehydrated_pop -= n
			awake_residents += n
			resources["water"] = maxf(0.0, float(resources.get("water", 0.0)) - float(n) * 0.08)

	# 7. 检查双结局（单恒星长期稳定态 / 星际逃离方舟竣工）与天体撞星失败
	if p_sky != null:
		if not str(p_sky.get_catastrophe()).is_empty():
			game_over_reason = "母星坠入恒星「%s」洛希极限，行星化为火海，文明终结。" % str(p_sky.get_catastrophe_star())
			summary["game_over"] = game_over_reason
			return summary
		if victory_type.is_empty():
			if bool(p_sky.single_star_victory_ready):
				victory_type = "single_star"
				summary["victory"] = "single_star"
				add_chronicle(p_day, "milestone", "达成结局一：永恒恒纪元",
					"三体星系演进至单恒星长期稳定态，文明扛过了撞星与辐射洗礼，迎来永恒的恒纪元！")
			elif ark_progress >= ARK_TOTAL_PROGRESS:
				victory_type = "escape"
				summary["victory"] = "escape"
				add_chronicle(p_day, "milestone", "达成结局二：星际逃离",
					"32×32 星际方舟船坞竣工启航，三体文明告别混沌母星系，驶向深空新家园！")

	return summary


func add_chronicle(p_day: float, p_kind: String, p_title: String, p_text: String) -> void:
	chronicle.append({"day": int(floor(p_day)), "kind": p_kind, "title": p_title, "text": p_text})
	while chronicle.size() > 120:
		chronicle.pop_front()


func _is_adjacent_to_any_building(p_face: int, p_u: int, p_v: int, p_size: int) -> bool:
	for du in p_size:
		var top := CubeSphereMapScript.step_neighbor(p_face, p_u + du, p_v, 0, -1)
		if occupied_tiles.has(CubeSphereMapScript.tile_id(top.x, top.y, top.z)):
			return true
		var bot := CubeSphereMapScript.step_neighbor(p_face, p_u + du, p_v + p_size - 1, 0, 1)
		if occupied_tiles.has(CubeSphereMapScript.tile_id(bot.x, bot.y, bot.z)):
			return true
	for dv in p_size:
		var left := CubeSphereMapScript.step_neighbor(p_face, p_u, p_v + dv, -1, 0)
		if occupied_tiles.has(CubeSphereMapScript.tile_id(left.x, left.y, left.z)):
			return true
		var right := CubeSphereMapScript.step_neighbor(p_face, p_u + p_size - 1, p_v + dv, 1, 0)
		if occupied_tiles.has(CubeSphereMapScript.tile_id(right.x, right.y, right.z)):
			return true
	return false


static func _building_jitter(p_bid: int, p_amp: float) -> float:
	if p_amp <= 0.001:
		return 0.0
	var h := absi(hash([p_bid, "bldg_threshold_jitter"])) % 1001
	return (float(h) / 500.0 - 1.0) * p_amp


# ── 序列化 ─────────────────────────────────────────────

func to_dict() -> Dictionary:
	return {
		"resources": resources.duplicate(true),
		"buildings": buildings.duplicate(true),
		"next_building_id": _next_building_id,
		"founded_tid": founded_tid,
		"cc_id": cc_id,
		"total_people_ever": total_people_ever,
		"awake_residents": awake_residents,
		"dehydrated_pop": dehydrated_pop,
		"person_food_buffer_days": person_food_buffer_days,
		"person_water_buffer_days": person_water_buffer_days,
		"dehydrate_mode": dehydrate_mode,
		"cc_awake_commanders": cc_awake_commanders,
		"cc_dehydrated_commanders": cc_dehydrated_commanders,
		"cc_supply_assigned": cc_supply_assigned,
		"cc_supply_dispatch": cc_supply_dispatch,
		"cc_reserve_food": cc_reserve_food,
		"cc_reserve_water": cc_reserve_water,
		"cc_reserve_fuel": cc_reserve_fuel,
		"cc_reserve_power_kwh": cc_reserve_power_kwh,
		"unlocked_techs": unlocked_techs.duplicate(),
		"alert_tier": alert_tier,
		"ark_progress": ark_progress,
		"civilization_number": civilization_number,
		"reboot_count": reboot_count,
		"victory_type": victory_type,
		"endless_mode": endless_mode,
		"game_over_reason": game_over_reason,
		"blueprints": blueprints.duplicate(true),
		"chronicle": chronicle.duplicate(true),
	}


func from_dict(p_data: Dictionary) -> bool:
	resources = (p_data.get("resources", {}) as Dictionary).duplicate(true)
	for rid in data.resource_order:
		if not resources.has(rid):
			resources[rid] = 0.0
	buildings.clear()
	occupied_tiles.clear()
	var raw_b: Dictionary = p_data.get("buildings", {})
	for k in raw_b:
		var bid := int(str(k))
		var b: Dictionary = (raw_b[k] as Dictionary).duplicate(true)
		b["id"] = bid
		buildings[bid] = b
		var sz := int(b["size"])
		for dv in sz:
			for du in sz:
				occupied_tiles[CubeSphereMapScript.tile_id(int(b["face"]), int(b["u"]) + du, int(b["v"]) + dv)] = bid
	_next_building_id = int(p_data.get("next_building_id", 1))
	founded_tid = int(p_data.get("founded_tid", -1))
	cc_id = int(p_data.get("cc_id", -1))
	total_people_ever = int(p_data.get("total_people_ever", 0))
	awake_residents = int(p_data.get("awake_residents", 0))
	dehydrated_pop = int(p_data.get("dehydrated_pop", 0))
	person_food_buffer_days = float(p_data.get("person_food_buffer_days", 3.0))
	person_water_buffer_days = float(p_data.get("person_water_buffer_days", 3.0))
	dehydrate_mode = str(p_data.get("dehydrate_mode", "idle"))
	cc_awake_commanders = int(p_data.get("cc_awake_commanders", 5))
	cc_dehydrated_commanders = int(p_data.get("cc_dehydrated_commanders", 0))
	cc_supply_assigned = int(p_data.get("cc_supply_assigned", 4))
	cc_supply_dispatch = bool(p_data.get("cc_supply_dispatch", true))
	cc_reserve_food = float(p_data.get("cc_reserve_food", 180.0))
	cc_reserve_water = float(p_data.get("cc_reserve_water", 28.0))
	cc_reserve_fuel = float(p_data.get("cc_reserve_fuel", 40.0))
	cc_reserve_power_kwh = float(p_data.get("cc_reserve_power_kwh", 240.0))
	unlocked_techs.clear()
	for t in p_data.get("unlocked_techs", []):
		unlocked_techs.append(str(t))
	alert_tier = int(p_data.get("alert_tier", 0))
	ark_progress = float(p_data.get("ark_progress", 0.0))
	civilization_number = int(p_data.get("civilization_number", 184))
	reboot_count = int(p_data.get("reboot_count", 0))
	victory_type = str(p_data.get("victory_type", ""))
	endless_mode = bool(p_data.get("endless_mode", false))
	game_over_reason = str(p_data.get("game_over_reason", ""))
	blueprints = (p_data.get("blueprints", {}) as Dictionary).duplicate(true)
	chronicle = (p_data.get("chronicle", []) as Array).duplicate(true)
	return true
