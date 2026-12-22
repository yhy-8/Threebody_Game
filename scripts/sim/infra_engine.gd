class_name InfraEngine
extends RefCounted
## Core Design v3 统一基础设施、无向公用网、请求—供给物流、通勤、干线与探险引擎。
## 彻底取代旧 v2 方向性/异向隔离/Menger/交换器复杂网络，全面实现《核心设计v3》第 14~22 节：
## - 原型 A：无向电/水/热公用网（连通分量即成网、电线杆 25m 覆盖、道路内嵌管线、负载瓶颈染色与下游计数）；
## - 统一类别优先级 + 最低启动阈值防全员停摆算法 + 蓄电池 10% 黑启动底电；
## - 水网断流 1 小时自动降级桶装水应急请求；
## - 原型 B：共享无向道路 + 三层级防乒乓物流直达派单 + 拥堵/残骸阻路/并排绕行 + 极端天气核心留守；
## - 星球层干线（气候块 A* 寻路、并行走廊、逐块施工、干线站自动跨区供需与干体迁移、电水联络调剂策略）；
## - 托管探险队（自动往返、自动避险折返、遗迹发掘）与表现层采样车流。

var cells: Dictionary = {}             # tile_id(int) -> cell dict
var region_cells: Dictionary = {}      # region_id(int) -> Dictionary(tile_id -> true)
var trunks: Dictionary = {}            # trunk_id(int) -> trunk dict
var trunk_order: Array[int] = []
var expeditions: Array = []            # active managed expedition dicts
var visual_vehicles: Array = []        # deterministic sampled vehicles for 3D rendering
var building_utility_cache: Dictionary = {} # bid -> {road, water, power, thermal, commute_min, water_outage_h}
var grid_summary: Dictionary = {}      # region_id -> diagnostic counts
var region_power_import_kw: Dictionary = {} # rid -> kW imported from HV power tie trunks
var _next_trunk_id: int = 1
var _next_exp_id: int = 1


func reset() -> void:
	cells.clear()
	region_cells.clear()
	trunks.clear()
	trunk_order.clear()
	expeditions.clear()
	visual_vehicles.clear()
	building_utility_cache.clear()
	grid_summary.clear()
	region_power_import_kw.clear()
	_next_trunk_id = 1
	_next_exp_id = 1


# ── 区域内道路与管线建造（无向 + 复合道路内嵌 + 原地升级） ─────────

func get_cell(p_tid: int) -> Dictionary:
	return cells.get(p_tid, {})


func has_any_infra_at_tile(p_tid: int) -> bool:
	return cells.has(p_tid)


func _ensure_cell(p_tid: int, p_region_id: int) -> Dictionary:
	if not cells.has(p_tid):
		cells[p_tid] = {
			"tid": p_tid,
			"region_id": p_region_id,
			"road_id": "",
			"road_tier": 0,
			"road_disabled": false,
			"road_wreck": false,
			"wreck_salvage": {},
			"water_id": "",
			"water_damaged": false,
			"power_id": "",
			"power_tier": 0,
			"power_damaged": false,
			"thermal_id": "",
			"thermal_tier": 0,
			"thermal_damaged": false,
			"load_road": 0.0,
			"load_water": 0.0,
			"load_power": 0.0,
			"load_thermal": 0.0,
			"bottleneck_downstream": 0,
		}
		if not region_cells.has(p_region_id):
			region_cells[p_region_id] = {}
		(region_cells[p_region_id] as Dictionary)[p_tid] = true
	return cells[p_tid]


func place_tile_infra(p_tid: int, p_region_id: int, p_infra_id: String, p_data: GameData) -> Dictionary:
	var def := p_data.get_tile_infra(p_infra_id)
	if def.is_empty():
		return {"ok": false, "reason": "未知基础设施类型"}
	var layer := str(def.get("layer", "road"))
	var tier := int(def.get("tier", 1))
	var cell := _ensure_cell(p_tid, p_region_id)
	match layer:
		"road":
			if str(cell["road_id"]) == p_infra_id and not bool(cell["road_wreck"]):
				return {"ok": false, "reason": "该格已铺设同级道路", "noop": true}
			if int(cell["road_tier"]) > tier:
				return {"ok": false, "reason": "不可用低级道路覆盖高级道路"}
			cell["road_id"] = p_infra_id
			cell["road_tier"] = tier
			cell["road_wreck"] = false
		"water":
			if str(cell["water_id"]) == p_infra_id and not bool(cell["water_damaged"]):
				return {"ok": false, "reason": "该格已铺设输水管", "noop": true}
			cell["water_id"] = p_infra_id
			cell["water_damaged"] = false
		"power":
			if str(cell["power_id"]) == p_infra_id and not bool(cell["power_damaged"]):
				return {"ok": false, "reason": "该格已铺设同级电缆", "noop": true}
			if int(cell["power_tier"]) > tier:
				return {"ok": false, "reason": "不可用低压线覆盖高压线"}
			cell["power_id"] = p_infra_id
			cell["power_tier"] = tier
			cell["power_damaged"] = false
		"thermal":
			if str(cell["thermal_id"]) == p_infra_id and not bool(cell["thermal_damaged"]):
				return {"ok": false, "reason": "该格已铺设同级热管", "noop": true}
			if int(cell["thermal_tier"]) > tier:
				return {"ok": false, "reason": "不可用低级热管覆盖真空绝热管"}
			cell["thermal_id"] = p_infra_id
			cell["thermal_tier"] = tier
			cell["thermal_damaged"] = false
	return {"ok": true, "cost": (def.get("cost", {}) as Dictionary).duplicate(true)}


## 拖拽 L 形铺路/铺管（支持沿已有道路自动吸附内嵌）
func compute_l_path_tiles(p_start_tid: int, p_end_tid: int, p_max_len: int = 220) -> Array[int]:
	var ca := CubeSphereMap.id_to_tile(p_start_tid)
	var cb := CubeSphereMap.id_to_tile(p_end_tid)
	var out: Array[int] = [p_start_tid]
	if p_start_tid == p_end_tid:
		return out
	if ca.x == cb.x:
		var u := ca.y
		var v := ca.z
		var du := 1 if cb.y >= u else -1
		while u != cb.y and out.size() < p_max_len:
			u += du
			out.append(CubeSphereMap.tile_id(ca.x, u, v))
		var dv := 1 if cb.z >= v else -1
		while v != cb.z and out.size() < p_max_len:
			v += dv
			out.append(CubeSphereMap.tile_id(ca.x, u, v))
		return out
	# 跨面近似直线步进
	var cur := p_start_tid
	var end_dir := CubeSphereMap.tile_to_dir(cb.x, cb.y, cb.z)
	for _i in p_max_len:
		if cur == p_end_tid:
			break
		var best_nb := -1
		var best_dot := -2.0
		for nb in CubeSphereMap.neighbors_4(cur):
			var nc := CubeSphereMap.id_to_tile(nb)
			var d := CubeSphereMap.tile_to_dir(nc.x, nc.y, nc.z).dot(end_dir)
			if d > best_dot:
				best_dot = d
				best_nb = nb
		if best_nb < 0 or out.has(best_nb):
			break
		out.append(best_nb)
		cur = best_nb
	return out


func dismantle_tile_infra(p_tid: int, p_layer: String = "all") -> Dictionary:
	if not cells.has(p_tid):
		return {"ok": false}
	var c: Dictionary = cells[p_tid]
	if p_layer == "all" or p_layer == "road":
		c["road_id"] = ""
		c["road_tier"] = 0
		c["road_wreck"] = false
		c["road_disabled"] = false
	if p_layer == "all" or p_layer == "water":
		c["water_id"] = ""
		c["water_damaged"] = false
	if p_layer == "all" or p_layer == "power":
		c["power_id"] = ""
		c["power_tier"] = 0
		c["power_damaged"] = false
	if p_layer == "all" or p_layer == "thermal":
		c["thermal_id"] = ""
		c["thermal_tier"] = 0
		c["thermal_damaged"] = false
	if str(c["road_id"]).is_empty() and str(c["water_id"]).is_empty() and str(c["power_id"]).is_empty() and str(c["thermal_id"]).is_empty():
		var rid := int(c["region_id"])
		cells.erase(p_tid)
		if region_cells.has(rid):
			(region_cells[rid] as Dictionary).erase(p_tid)
	return {"ok": true}


func set_tile_road_disabled(p_tid: int, p_disabled: bool) -> bool:
	if not cells.has(p_tid):
		return false
	cells[p_tid]["road_disabled"] = p_disabled
	return true


## 判定建筑四面是否接触指定层基础设施（无向接触即连接）
func get_building_contact_tiles(p_b: Dictionary) -> Array[int]:
	var f := int(p_b["face"])
	var u0 := int(p_b["u"])
	var v0 := int(p_b["v"])
	var sz := maxi(1, int(p_b.get("size", 4)))
	var out: Array[int] = []
	for d in sz:
		var top := CubeSphereMap.step_neighbor(f, u0 + d, v0, 0, -1)
		var bot := CubeSphereMap.step_neighbor(f, u0 + d, v0 + sz - 1, 0, 1)
		var lft := CubeSphereMap.step_neighbor(f, u0, v0 + d, -1, 0)
		var rgt := CubeSphereMap.step_neighbor(f, u0 + sz - 1, v0 + d, 1, 0)
		out.append(CubeSphereMap.tile_id(top.x, top.y, top.z))
		out.append(CubeSphereMap.tile_id(bot.x, bot.y, bot.z))
		out.append(CubeSphereMap.tile_id(lft.x, lft.y, lft.z))
		out.append(CubeSphereMap.tile_id(rgt.x, rgt.y, rgt.z))
	return out


func building_has_road_contact(p_b: Dictionary) -> bool:
	if str(p_b.get("type_id", "")) in ["command_center", "region_hub"]:
		return true
	for tid in get_building_contact_tiles(p_b):
		var c: Dictionary = cells.get(tid, {})
		if not c.is_empty() and not str(c["road_id"]).is_empty() and not bool(c["road_disabled"]):
			return true
	return false


# ── 核心求解：区域无向公用网 + 统一类别分配 + 物流 + 通勤 ─────────

func step_all_regions(p_day: float, p_dt_hours: float, p_reg_mgr: RegionManager,
		p_buildings: Dictionary, p_map: CubeSphereMap, p_data: GameData,
		p_suit_tier: int, p_unlocked_techs: Dictionary) -> Dictionary:
	var dt_days := p_dt_hours / 30.0
	var events: Array = []
	visual_vehicles.clear()

	# 1. 环境对一体型管线的损坏与工程站自动抢修
	_step_tile_infra_environment(dt_days, p_reg_mgr, p_buildings, p_map, p_data, p_suit_tier, events)

	# 2. 按区域求解无向公用网（电/水/热）、路网连通与通勤
	var region_power_surplus: Dictionary = {} # rid -> kW 可跨区外输
	var region_water_surplus: Dictionary = {} # rid -> m³/d 可跨区外输
	for rid in p_reg_mgr.region_order:
		var reg: Dictionary = p_reg_mgr.regions[rid]
		if str(reg.get("status", "")) == "abandoned":
			continue
		var rb_ids: Array[int] = []
		for bid in p_buildings:
			if int(p_buildings[bid].get("region_id", -1)) == rid:
				rb_ids.append(int(bid))
		var util_res := _solve_region_utilities(rid, reg, rb_ids, p_buildings, p_map, p_data, p_dt_hours, p_suit_tier)
		region_power_surplus[rid] = util_res["power_surplus_kw"]
		region_water_surplus[rid] = util_res["water_surplus_m3"]

	# 3. 星球层干线施工、气候损毁、跨区电水调剂与干线站物流/移民
	_step_trunks_and_interregion(p_day, p_dt_hours, p_reg_mgr, p_buildings, p_map, p_data,
		region_power_surplus, region_water_surplus, p_suit_tier, p_unlocked_techs, events)

	# 4. 托管探险队推进
	_step_expeditions(p_day, p_dt_hours, p_reg_mgr, p_buildings, p_map, p_suit_tier, events)

	return {"events": events}


func _step_tile_infra_environment(p_dt_days: float, p_reg_mgr: RegionManager,
		p_buildings: Dictionary, p_map: CubeSphereMap, p_data: GameData,
		p_suit_tier: int, p_events: Array) -> void:
	# 计算每个区域的维修队数量与维修安全锁
	var repair_budget: Dictionary = {}
	for rid in p_reg_mgr.region_order:
		var reg: Dictionary = p_reg_mgr.regions[rid]
		repair_budget[rid] = int(RegionManager.HUB_BUILD_CREWS.get(int(reg.get("hub_level", 1)), 1))
	for bid in p_buildings:
		var b: Dictionary = p_buildings[bid]
		if bool(b.get("damaged", false)) or bool(b.get("under_construction", false)) or not bool(b.get("enabled", true)):
			continue
		var def := p_data.get_building(str(b["type_id"]))
		var rc := int(def.get("repair_crews", 0))
		if rc > 0:
			var rid := int(b.get("region_id", -1))
			repair_budget[rid] = int(repair_budget.get(rid, 0)) + int(ceil(float(rc) * float(b.get("efficiency", 1.0))))

	var suit_range := _suit_temp_range(p_suit_tier)
	for tid in cells:
		var c: Dictionary = cells[tid]
		var rid := int(c["region_id"])
		var reg: Dictionary = p_reg_mgr.get_region(rid)
		if reg.is_empty():
			continue
		var blk_id := CubeSphereMap.block_id_of_tid(int(tid))
		var t_env := p_map.blk_temp_c[blk_id]
		var r_env := p_map.blk_rad_msv[blk_id]
		# 一体型管线环境损坏
		for layer_key in [["water_id", "water_damaged"], ["power_id", "power_damaged"], ["thermal_id", "thermal_damaged"]]:
			var id_k: String = layer_key[0]
			var dmg_k: String = layer_key[1]
			var infra_id := str(c[id_k])
			if infra_id.is_empty():
				continue
			var def := p_data.get_tile_infra(infra_id)
			if not bool(c[dmg_k]):
				if t_env < float(def.get("dmg_min", -80.0)) or t_env > float(def.get("dmg_max", 160.0)) or r_env > float(def.get("rad_dmg", 50.0)):
					if _det_prob(int(tid), int(p_dt_days * 10000.0), 0.08 * p_dt_days):
						c[dmg_k] = true
						p_events.append({"kind": "pipe_damaged", "region_id": rid, "infra_id": infra_id, "tid": int(tid)})
			else:
				# 自动抢修（受安全派修开关约束）
				var safe_lock := bool(reg.get("repair_safety_lock", true))
				var env_ok := (t_env >= suit_range.x and t_env <= suit_range.y and r_env <= suit_range.z)
				if (not safe_lock or env_ok) and int(repair_budget.get(rid, 0)) > 0:
					if float(reg["resources"].get("steel", 0.0)) >= 0.1 or float(reg["resources"].get("stone", 0.0)) >= 0.2:
						if float(reg["resources"].get("steel", 0.0)) >= 0.1:
							reg["resources"]["steel"] = float(reg["resources"]["steel"]) - 0.1
						else:
							reg["resources"]["stone"] = float(reg["resources"]["stone"]) - 0.2
						c[dmg_k] = false
						repair_budget[rid] = int(repair_budget[rid]) - 1
		# 道路残骸清理与耐久回收
		if bool(c["road_wreck"]):
			var safe_lock := bool(reg.get("repair_safety_lock", true))
			var env_ok := (t_env >= suit_range.x and t_env <= suit_range.y and r_env <= suit_range.z)
			if (not safe_lock or env_ok) and int(repair_budget.get(rid, 0)) > 0:
				c["road_wreck"] = false
				var salv: Dictionary = c.get("wreck_salvage", {})
				for sk in salv:
					reg["resources"][sk] = float(reg["resources"].get(sk, 0.0)) + float(salv[sk])
				c["wreck_salvage"] = {}
				repair_budget[rid] = int(repair_budget[rid]) - 1


func _solve_region_utilities(p_rid: int, p_reg: Dictionary, p_rb_ids: Array[int],
		p_buildings: Dictionary, p_map: CubeSphereMap, p_data: GameData,
		p_dt_hours: float, p_suit_tier: int) -> Dictionary:
	var dt_days := p_dt_hours / 30.0
	var rcells: Dictionary = region_cells.get(p_rid, {})
	# 1. 收集电线杆（25m 覆盖半径）与各层连通分量
	var poles: Array = []
	for bid in p_rb_ids:
		var b: Dictionary = p_buildings[bid]
		if str(b.get("type_id", "")) == "power_pole" and not bool(b.get("damaged", false)) and not bool(b.get("under_construction", false)):
			poles.append(b)

	var power_comps := _build_layer_components(rcells, "power")
	var water_comps := _build_layer_components(rcells, "water")
	var thermal_comps := _build_layer_components(rcells, "thermal")
	var road_comps := _build_layer_components(rcells, "road")

	# 1b. 电线杆 25m 杆-杆链式互联（Factorio 式电网：任一电线杆触碰电缆即把整条杆链并入该电网！）
	var pole_comp: Dictionary = {} # pole_bid -> comp_id
	if not poles.is_empty():
		var pole_tids: Dictionary = {}
		var pole_direct_comp: Dictionary = {}
		for pole in poles:
			var pbid := int(pole["id"])
			pole_tids[pbid] = CubeSphereMap.tile_id(int(pole["face"]), int(pole["u"]), int(pole["v"]))
			var dc := -1
			for ptid in get_building_contact_tiles(pole):
				if power_comps["tile_to_comp"].has(ptid):
					dc = int(power_comps["tile_to_comp"][ptid])
					break
			pole_direct_comp[pbid] = dc
		var visited_poles: Dictionary = {}
		for pole in poles:
			var start_id := int(pole["id"])
			if visited_poles.has(start_id):
				continue
			var chain: Array[int] = []
			var q: Array[int] = [start_id]
			visited_poles[start_id] = true
			var merged_cid := -1
			while not q.is_empty():
				var cur_id: int = int(q.pop_front())
				chain.append(cur_id)
				var dc := int(pole_direct_comp.get(cur_id, -1))
				if dc >= 0 and (merged_cid < 0 or dc < merged_cid):
					merged_cid = dc
				var cur_tid := int(pole_tids[cur_id])
				for other in poles:
					var oid := int(other["id"])
					if visited_poles.has(oid):
						continue
					if CubeSphereMap.tile_distance_meters(cur_tid, int(pole_tids[oid])) <= 25.0:
						visited_poles[oid] = true
						q.append(oid)
			if merged_cid < 0:
				merged_cid = 1000000 + start_id
			for pid in chain:
				pole_comp[pid] = merged_cid

	# 2. 为每座建筑映射所属连通分量、路网与物流/通勤特征
	var b_power_comp: Dictionary = {}
	var b_water_comp: Dictionary = {}
	var b_thermal_comp: Dictionary = {}
	var b_road_comp: Dictionary = {}

	var logistics_cap := 18.0 # 枢纽内置挑夫自举兜底
	var best_transit_speed := 5.0
	var has_enclosed_transit := false
	var housing_positions: Array[int] = []

	for bid in p_rb_ids:
		var b: Dictionary = p_buildings[bid]
		var def := p_data.get_building(str(b["type_id"]))
		var contacts := get_building_contact_tiles(b)
		var rc := -1
		var wc := -1
		var pc := -1
		var tc := -1
		for tid in contacts:
			if rc < 0 and road_comps["tile_to_comp"].has(tid):
				rc = int(road_comps["tile_to_comp"][tid])
			if wc < 0 and water_comps["tile_to_comp"].has(tid):
				wc = int(water_comps["tile_to_comp"][tid])
			if pc < 0 and power_comps["tile_to_comp"].has(tid):
				pc = int(power_comps["tile_to_comp"][tid])
			if tc < 0 and thermal_comps["tile_to_comp"].has(tid):
				tc = int(thermal_comps["tile_to_comp"][tid])
		# 电线杆 25m 覆盖接入电网（支持杆-杆 25m 链式互联！）
		if pc < 0 and not poles.is_empty():
			var b_tid := CubeSphereMap.tile_id(int(b["face"]), int(b["u"]) + int(b.get("size", 4)) / 2, int(b["v"]) + int(b.get("size", 4)) / 2)
			for pole in poles:
				var p_tid := CubeSphereMap.tile_id(int(pole["face"]), int(pole["u"]), int(pole["v"]))
				if CubeSphereMap.tile_distance_meters(b_tid, p_tid) <= 25.0:
					pc = int(pole_comp.get(int(pole["id"]), 1000000 + int(pole["id"])))
					break
		# 首都指挥中心/区域枢纽始终视为在路网主干上
		if str(b["type_id"]) in ["command_center", "region_hub"] and rc < 0:
			rc = 0
		b_road_comp[bid] = rc
		b_water_comp[bid] = wc
		b_power_comp[bid] = pc
		b_thermal_comp[bid] = tc
		b["has_road"] = rc >= 0
		b["has_water_net"] = wc >= 0
		b["has_power_net"] = pc >= 0
		b["has_thermal_net"] = tc >= 0

		if not bool(b.get("damaged", false)) and not bool(b.get("under_construction", false)) and bool(b.get("enabled", true)):
			if int(def.get("housing", 0)) > 0 or str(b["type_id"]) in ["command_center", "region_hub"]:
				housing_positions.append(CubeSphereMap.tile_id(int(b["face"]), int(b["u"]), int(b["v"])))
			var lcap := float(def.get("logistics_cap", 0.0))
			if lcap > 0.0:
				var vt := int(def.get("vehicle_tier", 1))
				var env_ok := _vehicle_tier_safe(vt, p_map.blk_temp_c[int(p_reg["center_block_id"])], p_map.blk_rad_msv[int(p_reg["center_block_id"])], p_suit_tier)
				var lock_block := vt == 1 and bool(p_reg.get("outdoor_safety_lock", true)) and not env_ok
				if not lock_block:
					logistics_cap += lcap * maxf(0.15, float(b.get("efficiency", 1.0)))
			if bool(def.get("enclosed_commute", false)):
				has_enclosed_transit = true
				best_transit_speed = maxf(best_transit_speed, float(def.get("commute_transit_speed_kmh", 40.0)))

	# 检查区域是否存在轻轨提升班车速度
	var has_rail := false
	for tid in rcells:
		if int(cells[tid]["road_tier"]) >= 3:
			has_rail = true
			break
	if has_rail and has_enclosed_transit:
		best_transit_speed = 80.0

	# 3. 统一按类别优先级 + 最低启动阈值保护分配电力（每个连通分量独立结算！）
	var p_stats := _allocate_power_components(p_rid, p_reg, p_rb_ids, b_power_comp, power_comps, p_buildings, p_map, p_data, p_dt_hours)

	# 4. 统一分配无向水网（含河道流量上限、储水冻结检查与 1h 断水降级桶装水）
	var w_stats := _allocate_water_components(p_rid, p_reg, p_rb_ids, b_water_comp, water_comps, p_buildings, p_map, p_data, dt_days, p_dt_hours)

	# 5. 统一分配无向热网
	var t_stats := _allocate_thermal_components(p_rid, p_reg, p_rb_ids, b_thermal_comp, thermal_comps, p_buildings, p_data)

	# 6. 通勤最短耗时、极端天气核心留守判定 & 路网负载染色
	var blk_t := p_map.blk_temp_c[int(p_reg["center_block_id"])]
	var blk_r := p_map.blk_rad_msv[int(p_reg["center_block_id"])]
	var suit_rng := _suit_temp_range(p_suit_tier)
	var outdoor_unsafe := blk_t < suit_rng.x or blk_t > suit_rng.y or blk_r > suit_rng.z
	var shelter_any := false
	var commute_sum := 0.0
	var commute_cnt := 0
	var logistics_used := 0.0

	for bid in p_rb_ids:
		var b: Dictionary = p_buildings[bid]
		if bool(b.get("damaged", false)) or bool(b.get("under_construction", false)) or not bool(b.get("enabled", true)):
			b["commute_min"] = 0.0
			b["shelter_in_place"] = false
			continue
		var def := p_data.get_building(str(b["type_id"]))
		var b_tid := CubeSphereMap.tile_id(int(b["face"]), int(b["u"]), int(b["v"]))
		var min_d := 60.0
		if not housing_positions.is_empty():
			min_d = 1e9
			for htid in housing_positions:
				min_d = minf(min_d, CubeSphereMap.tile_distance_meters(b_tid, htid))
		var spd_kmh := best_transit_speed if (has_enclosed_transit and int(b_road_comp.get(bid, -1)) >= 0) else (5.0 if int(b_road_comp.get(bid, -1)) >= 0 else 2.0)
		var c_min := (min_d / 1000.0) / maxf(1.0, spd_kmh) * 60.0
		b["commute_min"] = snappedf(c_min, 0.2)
		if int(def.get("workers", 0)) > 0:
			commute_sum += c_min
			commute_cnt += 1
		# 极端天气步行通勤闭环（v3 §15.4）：无封闭班车时，核心 0~2 类就地留守(×0.85)，非核心暂停换班！
		var pcls := str(def.get("priority_class", "production"))
		var is_core := pcls in ["command", "infra", "survival"]
		if outdoor_unsafe and not has_enclosed_transit and int(def.get("workers", 0)) > 0:
			if bool(p_reg.get("outdoor_safety_lock", true)):
				if is_core:
					b["shelter_in_place"] = true
					b["outdoor_paused"] = false
					shelter_any = true
				else:
					b["shelter_in_place"] = false
					b["outdoor_paused"] = true
			else:
				b["shelter_in_place"] = false
				b["outdoor_paused"] = false
		else:
			b["shelter_in_place"] = false
			b["outdoor_paused"] = false
		# 估算区域物流负载（输入/输出吞吐）
		for k in def.get("inputs", {}):
			logistics_used += float(def["inputs"][k]) * float(b.get("efficiency", 1.0))
		for k in def.get("outputs", {}):
			logistics_used += float(def["outputs"][k]) * float(b.get("efficiency", 1.0))

	# 道路负载比例与残骸事件
	var road_load_ratio := logistics_used / maxf(1.0, logistics_cap)
	var road_tiles: Array[int] = []
	for tid in rcells:
		var c: Dictionary = cells[tid]
		if not str(c["road_id"]).is_empty():
			var cap := float(p_data.get_tile_infra(str(c["road_id"])).get("capacity", 12.0))
			c["load_road"] = clampf(logistics_used / maxf(1.0, cap * 2.5), 0.0, 1.5)
			road_tiles.append(int(tid))

	# 生成表现层采样车流（最多每区 10 辆可见车辆）
	if not road_tiles.is_empty() and logistics_used > 0.5:
		var v_count := mini(10, maxi(1, int(ceil(logistics_used / 18.0))))
		for vi in v_count:
			var t_a := road_tiles[(vi * 7) % road_tiles.size()]
			var t_b := road_tiles[(vi * 7 + 3) % road_tiles.size()]
			visual_vehicles.append({
				"region_id": p_rid,
				"kind": "bus" if (has_enclosed_transit and vi % 3 == 0) else ("rail" if has_rail else "truck"),
				"from_tid": t_a,
				"to_tid": t_b,
				"phase": fmod(float(vi) * 0.23 + p_dt_hours * 0.15, 1.0),
			})

	# 写入区域统计
	var st: Dictionary = p_reg["stats"]
	st["power_gen_kw"] = snappedf(float(p_stats["gen"]), 0.1)
	st["power_req_kw"] = snappedf(float(p_stats["req"]), 0.1)
	st["battery_kwh"] = snappedf(float(p_stats["bat"]), 0.1)
	st["battery_cap_kwh"] = snappedf(float(p_stats["bat_cap"]), 0.1)
	st["water_gen_m3"] = snappedf(float(w_stats["gen"]), 0.1)
	st["water_req_m3"] = snappedf(float(w_stats["req"]), 0.1)
	st["water_stored_m3"] = snappedf(float(w_stats["stored"]), 0.1)
	st["water_cap_m3"] = snappedf(float(w_stats["cap"]), 0.1)
	st["water_frozen"] = bool(w_stats["any_frozen"])
	st["heat_gen_kw"] = snappedf(float(t_stats["gen"]), 0.1)
	st["heat_req_kw"] = snappedf(float(t_stats["req"]), 0.1)
	st["logistics_cap"] = snappedf(logistics_cap, 0.1)
	st["logistics_used"] = snappedf(logistics_used, 0.1)
	p_reg["pop"]["avg_commute_min"] = snappedf(commute_sum / float(maxi(1, commute_cnt)), 0.1)
	p_reg["pop"]["shelter_in_place_active"] = shelter_any
	grid_summary[p_rid] = {
		"road_load": road_load_ratio,
		"power_grids": int(power_comps["count"]),
		"water_grids": int(water_comps["count"]),
		"thermal_grids": int(thermal_comps["count"]),
	}
	return {
		"power_surplus_kw": maxf(0.0, float(p_stats["gen"]) - float(p_stats["req"])),
		"water_surplus_m3": maxf(0.0, float(w_stats["gen"]) - float(w_stats["req"])),
	}


func _build_layer_components(p_rcells: Dictionary, p_layer: String) -> Dictionary:
	var tile_to_comp: Dictionary = {}
	var comp_tiles: Dictionary = {}
	var comp_id := 0
	for tid_var in p_rcells:
		var tid := int(tid_var)
		if tile_to_comp.has(tid):
			continue
		if not _cell_active_on_layer(cells[tid], p_layer):
			continue
		var queue: Array[int] = [tid]
		tile_to_comp[tid] = comp_id
		var members: Array[int] = []
		while not queue.is_empty():
			var cur: int = int(queue.pop_front())
			members.append(cur)
			for nb in CubeSphereMap.neighbors_4(cur):
				if p_rcells.has(nb) and not tile_to_comp.has(nb) and _cell_active_on_layer(cells[nb], p_layer):
					tile_to_comp[nb] = comp_id
					queue.append(nb)
		comp_tiles[comp_id] = members
		comp_id += 1
	return {"tile_to_comp": tile_to_comp, "comp_tiles": comp_tiles, "count": comp_id}


func _cell_active_on_layer(p_c: Dictionary, p_layer: String) -> bool:
	match p_layer:
		"road":
			return not str(p_c["road_id"]).is_empty() and not bool(p_c["road_disabled"]) and not bool(p_c["road_wreck"])
		"water":
			return not str(p_c["water_id"]).is_empty() and not bool(p_c["water_damaged"])
		"power":
			return not str(p_c["power_id"]).is_empty() and not bool(p_c["power_damaged"])
		"thermal":
			return not str(p_c["thermal_id"]).is_empty() and not bool(p_c["thermal_damaged"])
	return false


func _allocate_power_components(p_rid: int, p_reg: Dictionary, p_rb_ids: Array[int],
		p_b_comp: Dictionary, p_comps: Dictionary, p_buildings: Dictionary,
		p_map: CubeSphereMap, p_data: GameData, p_dt_hours: float) -> Dictionary:
	var comp_gen: Dictionary = {}
	var comp_bat: Dictionary = {}
	var comp_bat_cap: Dictionary = {}
	var comp_consumers: Dictionary = {}
	var block_hydro_used: Dictionary = {} # block_id -> kW

	var total_gen := 0.0
	var total_req := 0.0
	var total_bat := 0.0
	var total_bat_cap := 0.0

	# 第一遍：汇总每个电网分量的发电与蓄电
	for bid in p_rb_ids:
		var b: Dictionary = p_buildings[bid]
		var def := p_data.get_building(str(b["type_id"]))
		var cid := int(p_b_comp.get(bid, -1))
		if bool(b.get("damaged", false)) or bool(b.get("under_construction", false)) or not bool(b.get("enabled", true)):
			b["eff_power"] = 0.0 if float(def.get("power_kw", 0.0)) > 0.0 else 1.0
			continue
		var prod := float(def.get("power_produce_kw", 0.0))
		if bool(def.get("is_command_center", false)):
			prod += float(def.get("black_start_kw", 15.0))
		if prod > 0.0:
			var scale := maxf(0.15, float(b.get("eff_workers", 1.0))) * float(b.get("eff_temp", 1.0)) * float(b.get("eff_rad", 1.0))
			if bool(def.get("uses_vis_spectrum", false)):
				var vis := p_map.blk_em_vis[CubeSphereMap.block_id_of(int(b["face"]), int(b["u"]), int(b["v"]))]
				scale *= clampf(vis / 260.0, 0.0, 1.45)
			elif bool(def.get("uses_river_hydro", false)):
				var blkid := CubeSphereMap.block_id_of(int(b["face"]), int(b["u"]), int(b["v"]))
				var cap_h := p_map.get_block_river_hydro_cap_kw(blkid)
				var used_h := float(block_hydro_used.get(blkid, 0.0))
				var avail_h := maxf(0.0, cap_h - used_h)
				var actual := minf(prod * scale, avail_h)
				block_hydro_used[blkid] = used_h + actual
				prod = actual
				scale = 1.0
			elif not (def.get("inputs", {}) as Dictionary).is_empty():
				if float(b.get("eff_input", 1.0)) <= 0.01:
					scale = 0.0
			if float(def.get("min_water_ratio", 0.0)) > 0.0 and float(b.get("eff_water", 1.0)) < float(def.get("min_water_ratio", 0.0)):
				scale = 0.0
			var out_kw := prod * scale
			b["power_output_kw"] = out_kw
			total_gen += out_kw
			if cid >= 0:
				comp_gen[cid] = float(comp_gen.get(cid, 0.0)) + out_kw
		# 蓄电池
		var bcap := float(def.get("battery_kwh", 0.0))
		if (b.get("modules", []) as Array).has("battery"):
			bcap += 60.0
		if bcap > 0.0:
			var bst := clampf(float(b.get("battery_kwh", bcap * 0.5)), 0.0, bcap)
			b["battery_kwh"] = bst
			total_bat += bst
			total_bat_cap += bcap
			if cid >= 0:
				comp_bat[cid] = float(comp_bat.get(cid, 0.0)) + bst
				comp_bat_cap[cid] = float(comp_bat_cap.get(cid, 0.0)) + bcap

		# 耗电（基础 + 模块热泵/冷却塔）
		var req := float(def.get("power_kw", 0.0))
		if bool(b.get("electric_upgraded", false)):
			req += float(def.get("electric_upgrade_kw", 0.0))
		for m_id in b.get("modules", []):
			var md := p_data.get_module(str(m_id))
			if float(md.get("power_kw", 0.0)) > 0.0 and float(b.get("internal_temp_c", 20.0)) > float(def.get("target_temp_c", 20.0)) + 2.0:
				req += float(md["power_kw"])
		if req <= 0.0:
			b["eff_power"] = 1.0
		else:
			total_req += req
			if cid < 0 and not bool(def.get("is_command_center", false)):
				# 未接电网，看自身蓄电池模块缓冲
				if bcap > 0.0 and float(b.get("battery_kwh", 0.0)) >= req * p_dt_hours * 0.2:
					b["battery_kwh"] = maxf(0.0, float(b["battery_kwh"]) - req * p_dt_hours)
					b["eff_power"] = 1.0
				else:
					b["eff_power"] = 0.0
			else:
				if not comp_consumers.has(cid):
					comp_consumers[cid] = []
				(comp_consumers[cid] as Array).append({
					"bid": bid,
					"req": req,
					"min_ratio": float(def.get("min_power_ratio", 0.0)),
					"rank": _rank_for_building(p_reg, def, b),
					"order": bid,
				})

	# 跨区高压干线外购电力汇入本区主电网分量（v3 §19.5）
	var tie_in_kw := float(region_power_import_kw.get(p_rid, 0.0))
	if tie_in_kw > 0.1 and not comp_consumers.is_empty():
		var primary_cid := -1
		var max_req_c := -1.0
		for cid_k in comp_consumers:
			var sreq := 0.0
			for item in comp_consumers[cid_k]:
				sreq += float(item["req"])
			if sreq > max_req_c:
				max_req_c = sreq
				primary_cid = int(cid_k)
		if primary_cid >= 0:
			comp_gen[primary_cid] = float(comp_gen.get(primary_cid, 0.0)) + tie_in_kw
			total_gen += tie_in_kw
	p_reg["stats"]["tie_power_in_kw"] = snappedf(tie_in_kw, 0.1)

	# 第二遍：逐分量执行统一类别优先级 + 最低启动阈值保护分配 + 蓄电池 10% 黑启动保留线
	for cid in comp_consumers:
		var gen := float(comp_gen.get(cid, 0.0))
		var bat := float(comp_bat.get(cid, 0.0))
		var bat_cap := float(comp_bat_cap.get(cid, 0.0))
		var reserve := bat_cap * 0.10 # 10% 黑启动底电！
		var avail_normal := gen + maxf(0.0, bat - reserve) / maxf(0.05, p_dt_hours)
		var avail_blackstart := gen + bat / maxf(0.05, p_dt_hours)
		var list: Array = comp_consumers[cid]
		var total_c_req := 0.0
		for item in list:
			total_c_req += float(item["req"])

		# 确定排序：类别 rank → 先建先保
		list.sort_custom(func(a, b):
			if int(a["rank"]) != int(b["rank"]):
				return int(a["rank"]) < int(b["rank"])
			return int(a["order"]) < int(b["order"])
		)

		var rem_normal := avail_normal
		var rem_reserve := maxf(0.0, avail_blackstart - avail_normal)
		var used_kw := 0.0
		var stalled_count := 0

		# 按 rank 分组分配，组内先保最低启动阈值防止全员停摆！
		var idx := 0
		while idx < list.size():
			var cur_rank := int(list[idx]["rank"])
			var grp: Array = []
			var grp_req := 0.0
			while idx < list.size() and int(list[idx]["rank"]) == cur_rank:
				grp.append(list[idx])
				grp_req += float(list[idx]["req"])
				idx += 1
			var pool := rem_normal
			var can_use_reserve := cur_rank <= 2 # 仅 0 指挥与 1 基础设施可动用 10% 黑启动底电
			if can_use_reserve:
				pool += rem_reserve
			if pool >= grp_req:
				for item in grp:
					p_buildings[int(item["bid"])]["eff_power"] = 1.0
				var from_norm := minf(rem_normal, grp_req)
				rem_normal -= from_norm
				rem_reserve = maxf(0.0, rem_reserve - (grp_req - from_norm))
				used_kw += grp_req
			else:
				# 组内缺电：先逐座保底满足 min_power_ratio，余量按比例分摊
				var active_items: Array = []
				var active_min_sum := 0.0
				for item in grp:
					var min_need := float(item["req"]) * float(item["min_ratio"])
					if active_min_sum + min_need <= pool:
						active_items.append(item)
						active_min_sum += min_need
					else:
						p_buildings[int(item["bid"])]["eff_power"] = 0.0
						stalled_count += 1
				var extra_pool := maxf(0.0, pool - active_min_sum)
				var extra_need := 0.0
				for item in active_items:
					extra_need += float(item["req"]) * (1.0 - float(item["min_ratio"]))
				for item in active_items:
					var mn := float(item["min_ratio"])
					var ratio := mn + (1.0 - mn) * clampf(extra_pool / maxf(0.001, extra_need), 0.0, 1.0)
					p_buildings[int(item["bid"])]["eff_power"] = clampf(ratio, 0.0, 1.0)
				used_kw += pool
				rem_normal = 0.0
				if can_use_reserve:
					rem_reserve = 0.0

		# 更新蓄电池充放电 & 电缆负载瓶颈染色
		var net_bat_kwh := (gen - used_kw) * p_dt_hours
		if bat_cap > 0.0:
			var new_bat := clampf(bat + net_bat_kwh, 0.0, bat_cap)
			var bat_ratio := new_bat / bat_cap
			for bid in p_rb_ids:
				if int(p_b_comp.get(bid, -1)) == int(cid):
					var b: Dictionary = p_buildings[bid]
					var def := p_data.get_building(str(b["type_id"]))
					var bc := float(def.get("battery_kwh", 0.0)) + (60.0 if (b.get("modules", []) as Array).has("battery") else 0.0)
					if bc > 0.0:
						b["battery_kwh"] = bc * bat_ratio
		var tiles: Array = p_comps["comp_tiles"].get(cid, [])
		for tid in tiles:
			var c: Dictionary = cells[tid]
			var seg_cap := float(p_data.get_tile_infra(str(c["power_id"])).get("capacity", 450.0))
			c["load_power"] = clampf(total_c_req / maxf(1.0, seg_cap), 0.0, 1.5)
			if c["load_power"] >= 0.95 or stalled_count > 0:
				c["bottleneck_downstream"] = maxi(int(c["bottleneck_downstream"]), stalled_count)

	return {"gen": total_gen, "req": total_req, "bat": total_bat, "bat_cap": total_bat_cap}


func _allocate_water_components(_p_rid: int, p_reg: Dictionary, p_rb_ids: Array[int],
		p_b_comp: Dictionary, p_comps: Dictionary, p_buildings: Dictionary,
		p_map: CubeSphereMap, p_data: GameData, p_dt_days: float, p_dt_hours: float) -> Dictionary:
	var comp_gen: Dictionary = {}
	var comp_stored: Dictionary = {}
	var comp_cap: Dictionary = {}
	var comp_consumers: Dictionary = {}
	var block_river_used: Dictionary = {}
	var total_gen := 0.0
	var total_req := 0.0
	var total_stored := 0.0
	var total_cap := 0.0
	var any_frozen := false

	for bid in p_rb_ids:
		var b: Dictionary = p_buildings[bid]
		var def := p_data.get_building(str(b["type_id"]))
		var cid := int(p_b_comp.get(bid, -1))
		if bool(b.get("damaged", false)) or bool(b.get("under_construction", false)) or not bool(b.get("enabled", true)):
			b["eff_water"] = 0.0 if float(def.get("water_m3", 0.0)) > 0.0 else 1.0
			continue
		var blkid := CubeSphereMap.block_id_of(int(b["face"]), int(b["u"]), int(b["v"]))
		var tin := float(b.get("internal_temp_c", 18.0))
		var frozen := tin < 0.0
		if frozen:
			any_frozen = true
		b["water_frozen"] = frozen

		# 储水池/水塔
		var wcap := float(def.get("tank_m3", 0.0)) + (12.0 if (b.get("modules", []) as Array).has("tank") else 0.0)
		if wcap > 0.0:
			var wst := clampf(float(b.get("water_stored_m3", wcap * 0.4)), 0.0, wcap)
			b["water_stored_m3"] = wst
			total_cap += wcap
			if not frozen:
				total_stored += wst
				if cid >= 0:
					comp_stored[cid] = float(comp_stored.get(cid, 0.0)) + wst
					comp_cap[cid] = float(comp_cap.get(cid, 0.0)) + wcap

		# 供水设施注入水网（无水网时转为本地桶装水库存！）
		var wprod := float(def.get("water_produce_m3", 0.0))
		if wprod > 0.0 and not frozen:
			var sc := float(b.get("eff_workers", 1.0)) * float(b.get("eff_power", 1.0)) * float(b.get("eff_temp", 1.0))
			if bool(def.get("require_river", false)):
				var cap_r := p_map.get_block_river_water_cap_m3(blkid)
				var used_r := float(block_river_used.get(blkid, 0.0))
				var act := minf(wprod * sc, maxf(0.0, cap_r - used_r))
				block_river_used[blkid] = used_r + act
				wprod = act
				sc = 1.0
			elif bool(def.get("uses_ice_or_snow", false)):
				var has_ice := p_map.blk_ice_m3[blkid] > 5.0 or p_map.blk_water_state[blkid] == CubeSphereMap.WATER_FROZEN or p_map.blk_weather[blkid] == CubeSphereMap.WEATHER_SNOW
				if not has_ice or float(b.get("eff_input", 1.0)) <= 0.01:
					sc = 0.0
			elif bool(def.get("uses_precipitation", false)):
				var wx := p_map.blk_weather[blkid]
				sc *= 1.0 if (wx == CubeSphereMap.WEATHER_RAIN or wx == CubeSphereMap.WEATHER_SNOW) else 0.05
			elif bool(def.get("uses_atmo_vapor", false)):
				sc *= clampf(p_map.atmo_vapor_m3 / maxf(1.0, p_map.atmo_vapor_cap_m3 * 0.4), 0.15, 1.0)
			var out_w := wprod * sc
			total_gen += out_w
			if cid >= 0 and bool(def.get("water_injector", false)):
				comp_gen[cid] = float(comp_gen.get(cid, 0.0)) + out_w
			else:
				# 未接水网则作为桶装水进入区域库存（v3 §17.1 无缝双轨）
				p_reg["resources"]["water"] = float(p_reg["resources"].get("water", 0.0)) + out_w * p_dt_days

		# 耗水（基础 + 蒸发冷却塔模块）
		var wreq := float(def.get("water_m3", 0.0))
		if (b.get("modules", []) as Array).has("cooling_tower") and tin > float(def.get("target_temp_c", 20.0)) + 2.0:
			wreq += 3.2
		if wreq <= 0.0:
			b["eff_water"] = 1.0
			b["water_outage_h"] = 0.0
			b["barrel_fallback"] = false
			continue
		total_req += wreq
		# 河边建筑可直取液态河水（v3 §6.2）
		if bool(def.get("river_direct_water", false)) and p_map.is_rect_adjacent_to_river(int(b["face"]), int(b["u"]), int(b["v"]), int(b.get("size", 8))):
			if p_map.blk_water_state[blkid] == CubeSphereMap.WATER_LIQUID:
				b["eff_water"] = 1.0
				b["water_outage_h"] = 0.0
				b["barrel_fallback"] = false
				continue
		if cid >= 0:
			if not comp_consumers.has(cid):
				comp_consumers[cid] = []
			(comp_consumers[cid] as Array).append({
				"bid": bid,
				"req": wreq,
				"min_ratio": float(def.get("min_water_ratio", 0.0)),
				"rank": _rank_for_building(p_reg, def, b),
				"order": bid,
			})
		else:
			# 离网直接消耗桶装水库存
			var need := wreq * p_dt_days
			var inv_w := float(p_reg["resources"].get("water", 0.0))
			if inv_w >= need:
				p_reg["resources"]["water"] = inv_w - need
				b["eff_water"] = 1.0
				b["barrel_fallback"] = true
			else:
				b["eff_water"] = clampf(inv_w / maxf(0.001, need), 0.0, 1.0)
				p_reg["resources"]["water"] = 0.0
				b["barrel_fallback"] = true

	# 按连通分量结算水网并处理 1 小时断水降级桶装水
	for cid in comp_consumers:
		var gen := float(comp_gen.get(cid, 0.0))
		var stored := float(comp_stored.get(cid, 0.0))
		var avail := gen + stored / maxf(0.01, p_dt_days)
		var list: Array = comp_consumers[cid]
		var total_c_req := 0.0
		for item in list:
			total_c_req += float(item["req"])
		list.sort_custom(func(a, b):
			if int(a["rank"]) != int(b["rank"]):
				return int(a["rank"]) < int(b["rank"])
			return int(a["order"]) < int(b["order"])
		)
		var rem := avail
		var used := 0.0
		var idx := 0
		while idx < list.size():
			var cr := int(list[idx]["rank"])
			var grp: Array = []
			var greq := 0.0
			while idx < list.size() and int(list[idx]["rank"]) == cr:
				grp.append(list[idx])
				greq += float(list[idx]["req"])
				idx += 1
			if rem >= greq:
				for item in grp:
					var b: Dictionary = p_buildings[int(item["bid"])]
					b["eff_water"] = 1.0
					b["water_outage_h"] = 0.0
					b["barrel_fallback"] = false
				rem -= greq
				used += greq
			else:
				for item in grp:
					var b: Dictionary = p_buildings[int(item["bid"])]
					var ratio := clampf(rem / maxf(0.001, greq), 0.0, 1.0)
					if ratio < float(item["min_ratio"]):
						ratio = 0.0
					# 断水超 1h 自动降级桶装水救命（v3 §17.1）
					if ratio < 0.2:
						b["water_outage_h"] = float(b.get("water_outage_h", 0.0)) + p_dt_hours
						if float(b["water_outage_h"]) >= 1.0:
							var need := float(item["req"]) * p_dt_days
							var inv_w := float(p_reg["resources"].get("water", 0.0))
							if inv_w >= need * 0.2:
								var take := minf(inv_w, need)
								p_reg["resources"]["water"] = inv_w - take
								ratio = clampf(take / maxf(0.001, need), 0.0, 1.0)
								b["barrel_fallback"] = true
					else:
						b["water_outage_h"] = 0.0
						b["barrel_fallback"] = false
					b["eff_water"] = ratio
				used += rem
				rem = 0.0

		# 更新水塔余量（富余注水，不足消耗水塔；超过水塔容量的多余水转为桶装水入库供应急灌装）
		var net_m3 := (gen - used) * p_dt_days
		var cap_c := float(comp_cap.get(cid, 0.0))
		if cap_c > 0.0:
			var new_s := clampf(stored + net_m3, 0.0, cap_c)
			var sr := new_s / cap_c
			for bid in p_rb_ids:
				if int(p_b_comp.get(bid, -1)) == int(cid):
					var b: Dictionary = p_buildings[bid]
					var def := p_data.get_building(str(b["type_id"]))
					var wc := float(def.get("tank_m3", 0.0)) + (12.0 if (b.get("modules", []) as Array).has("tank") else 0.0)
					if wc > 0.0 and not bool(b.get("water_frozen", false)):
						b["water_stored_m3"] = wc * sr
		if net_m3 > 0.0:
			p_reg["resources"]["water"] = minf(2000.0, float(p_reg["resources"].get("water", 0.0)) + net_m3 * 0.35)

		for tid in p_comps["comp_tiles"].get(cid, []):
			var c: Dictionary = cells[tid]
			var seg_cap := float(p_data.get_tile_infra(str(c["water_id"])).get("capacity", 80.0))
			c["load_water"] = clampf(total_c_req / maxf(1.0, seg_cap), 0.0, 1.5)

	return {"gen": total_gen, "req": total_req, "stored": total_stored, "cap": total_cap, "any_frozen": any_frozen}


func _allocate_thermal_components(_p_rid: int, p_reg: Dictionary, p_rb_ids: Array[int],
		p_b_comp: Dictionary, p_comps: Dictionary, p_buildings: Dictionary, p_data: GameData) -> Dictionary:
	var comp_gen: Dictionary = {}
	var comp_consumers: Dictionary = {}
	var total_gen := 0.0
	var total_req := 0.0

	for bid in p_rb_ids:
		var b: Dictionary = p_buildings[bid]
		b["net_heat_kw"] = 0.0
		if bool(b.get("damaged", false)) or bool(b.get("under_construction", false)) or not bool(b.get("enabled", true)):
			continue
		var def := p_data.get_building(str(b["type_id"]))
		var cid := int(p_b_comp.get(bid, -1))
		var tprod := float(def.get("thermal_produce_kw", 0.0))
		if tprod > 0.0 and cid >= 0:
			var sc := float(b.get("eff_workers", 1.0)) * float(b.get("eff_power", 1.0)) * float(b.get("eff_input", 1.0))
			var out_th := tprod * sc
			total_gen += out_th
			comp_gen[cid] = float(comp_gen.get(cid, 0.0)) + out_th
		# 若建筑接入热网且室内低于设定目标温度则索取供热
		var tin := float(b.get("internal_temp_c", 20.0))
		var target := float(def.get("target_temp_c", 20.0))
		if cid >= 0 and tin < target:
			var u_eff := float(b.get("effective_u", float(def.get("insulation_u", 0.45))))
			var need_kw := clampf((target - tin) * u_eff * 6.5, 4.0, 180.0)
			total_req += need_kw
			if not comp_consumers.has(cid):
				comp_consumers[cid] = []
			(comp_consumers[cid] as Array).append({"bid": bid, "req": need_kw, "rank": _rank_for_building(p_reg, def, b)})

	for cid in comp_consumers:
		var rem := float(comp_gen.get(cid, 0.0))
		var list: Array = comp_consumers[cid]
		var total_c_req := 0.0
		for item in list:
			total_c_req += float(item["req"])
		list.sort_custom(func(a, b): return int(a["rank"]) < int(b["rank"]))
		var idx := 0
		while idx < list.size():
			var cr := int(list[idx]["rank"])
			var grp: Array = []
			var greq := 0.0
			while idx < list.size() and int(list[idx]["rank"]) == cr:
				grp.append(list[idx])
				greq += float(list[idx]["req"])
				idx += 1
			var ratio := clampf(rem / maxf(0.001, greq), 0.0, 1.0)
			for item in grp:
				p_buildings[int(item["bid"])]["net_heat_kw"] = float(item["req"]) * ratio
			rem = maxf(0.0, rem - greq)
		for tid in p_comps["comp_tiles"].get(cid, []):
			var c: Dictionary = cells[tid]
			var seg_cap := float(p_data.get_tile_infra(str(c["thermal_id"])).get("capacity", 400.0))
			c["load_thermal"] = clampf(total_c_req / maxf(1.0, seg_cap), 0.0, 1.5)

	return {"gen": total_gen, "req": total_req}


func _rank_for_building(p_reg: Dictionary, p_def: Dictionary, p_b: Dictionary) -> int:
	var pcls := str(p_def.get("priority_class", "production"))
	if pcls == "command":
		return 0
	var ov := str(p_b.get("priority_override", ""))
	if ov == "pin":
		return 1
	var order: Array = p_reg.get("priority_order", ["command", "infra", "survival", "production", "research", "other"])
	var idx := order.find(pcls)
	if idx < 0:
		idx = 5
	var r := (idx + 1) * 2
	if ov == "boost":
		r = maxi(2, r - 2)
	elif ov == "demote":
		r = mini(14, r + 2)
	return r


# ── 星球层干线（v3 §19） ────────────────────────────────────

func create_trunk(p_from_rid: int, p_to_rid: int, p_trunk_type: String,
		p_block_path: Array[int], p_data: GameData, p_instant: bool = false,
		p_found_region_plan: Dictionary = {}) -> Dictionary:
	var def := p_data.get_trunk(p_trunk_type)
	if def.is_empty():
		return {"ok": false, "reason": "未知干线类型"}
	if p_block_path.size() < 2:
		return {"ok": false, "reason": "干线路径过短"}
	var tid := _next_trunk_id
	_next_trunk_id += 1
	var tr := {
		"id": tid,
		"from_region_id": p_from_rid,
		"to_region_id": p_to_rid,
		"trunk_type": p_trunk_type,
		"kind": str(def.get("kind", "road")),
		"separated": bool(def.get("separated", true)),
		"speed_kmh": float(def.get("speed_kmh", 5.0)),
		"capacity": float(def.get("capacity", 16.0)),
		"fidelity": int(def.get("fidelity", 1)),
		"block_ids": p_block_path.duplicate(),
		"built_blocks": p_block_path.size() if p_instant else 1,
		"build_progress": 0.0,
		"completed": p_instant,
		"enabled": true,
		"damaged_blocks": [],
		"wreck_blocks": [],
		"risk_level": 0, # 0=绿安全, 1=黄预警, 2=红高危, 3=灰中断
		"found_region_plan": p_found_region_plan.duplicate(true),
		"active_shipments": [], # {res_id, amount, from_rid, to_rid, eta_day}
	}
	trunks[tid] = tr
	trunk_order.append(tid)
	return {"ok": true, "trunk_id": tid, "blocks": p_block_path.size()}


func _step_trunks_and_interregion(p_day: float, p_dt_hours: float, p_reg_mgr: RegionManager,
		p_buildings: Dictionary, p_map: CubeSphereMap, p_data: GameData,
		p_power_surplus: Dictionary, p_water_surplus: Dictionary,
		p_suit_tier: int, _p_unlocked_techs: Dictionary, p_events: Array) -> void:
	var dt_days := p_dt_hours / 30.0
	var suit_rng := _suit_temp_range(p_suit_tier)
	region_power_import_kw.clear()
	for tid in trunk_order:
		var tr: Dictionary = trunks[tid]
		if not bool(tr.get("enabled", true)):
			tr["risk_level"] = 3
			continue
		var def := p_data.get_trunk(str(tr["trunk_type"]))
		var blocks: Array = tr["block_ids"]
		var from_reg := p_reg_mgr.get_region(int(tr["from_region_id"]))
		# 1. 逐块施工推进
		if not bool(tr["completed"]):
			var cur_idx := clampi(int(tr["built_blocks"]), 0, blocks.size() - 1)
			var cur_blk := int(blocks[cur_idx])
			var t_env := p_map.blk_temp_c[cur_blk]
			var r_env := p_map.blk_rad_msv[cur_blk]
			var safe_ok := (t_env >= suit_rng.x and t_env <= suit_rng.y and r_env <= suit_rng.z)
			if not from_reg.is_empty() and (not bool(from_reg.get("outdoor_safety_lock", true)) or safe_ok):
				tr["build_progress"] = float(tr["build_progress"]) + p_dt_hours * 0.45
				if float(tr["build_progress"]) >= 1.0:
					tr["build_progress"] = 0.0
					tr["built_blocks"] = int(tr["built_blocks"]) + 1
					if int(tr["built_blocks"]) >= blocks.size():
						tr["completed"] = true
						p_events.append({"kind": "trunk_completed", "trunk_id": tid, "found_region_plan": tr["found_region_plan"]})
			continue

		# 2. 沿途每个气候块的环境风险与损坏/抢修检测
		var max_risk := 0
		var dmg_blocks: Array = tr["damaged_blocks"]
		var wrk_blocks: Array = tr["wreck_blocks"]
		for b_var in blocks:
			var blkid := int(b_var)
			var t_env := p_map.blk_temp_c[blkid]
			var r_env := p_map.blk_rad_msv[blkid]
			var d_min := float(def.get("dmg_min", -90.0))
			var d_max := float(def.get("dmg_max", 160.0))
			var r_dmg := float(def.get("rad_dmg", 50.0))
			if t_env < d_min + 15.0 or t_env > d_max - 15.0 or r_env > r_dmg * 0.7:
				max_risk = maxi(max_risk, 1)
			if t_env < d_min or t_env > d_max or r_env > r_dmg:
				max_risk = 2
				if not bool(tr["separated"]) and not dmg_blocks.has(blkid):
					if _det_prob(tid * 1000 + blkid, int(p_day * 100.0), 0.12 * dt_days):
						dmg_blocks.append(blkid)
						p_events.append({"kind": "trunk_damaged", "trunk_id": tid, "block_id": blkid})
		# 抢修受损块
		if not dmg_blocks.is_empty():
			var repair_blk := int(dmg_blocks[0])
			var t_env := p_map.blk_temp_c[repair_blk]
			var r_env := p_map.blk_rad_msv[repair_blk]
			var safe_ok := (t_env >= suit_rng.x and t_env <= suit_rng.y and r_env <= suit_rng.z)
			if not from_reg.is_empty() and (not bool(from_reg.get("repair_safety_lock", true)) or safe_ok):
				if _det_prob(tid, int(p_day * 50.0), 0.55 * dt_days):
					dmg_blocks.remove_at(0)
		if not wrk_blocks.is_empty():
			if _det_prob(tid + 77, int(p_day * 50.0), 0.65 * dt_days):
				wrk_blocks.remove_at(0)

		tr["risk_level"] = 3 if (not dmg_blocks.is_empty() or not wrk_blocks.is_empty()) else max_risk
		if int(tr["risk_level"]) == 3:
			continue

		# 3. 跨区干线站自动供需派车（含干体跨区运输！）
		var ra := p_reg_mgr.get_region(int(tr["from_region_id"]))
		var rb := p_reg_mgr.get_region(int(tr["to_region_id"]))
		if ra.is_empty() or rb.is_empty():
			continue
		if str(tr["kind"]) == "road":
			_step_trunk_logistics_pair(tr, ra, rb, p_day, dt_days)
		elif str(tr["kind"]) == "power":
			_step_trunk_tie_transfer(ra, rb, "power", p_power_surplus, float(tr["capacity"]))
		elif str(tr["kind"]) == "water":
			_step_trunk_tie_transfer(ra, rb, "water", p_water_surplus, float(tr["capacity"]) * dt_days)


func _step_trunk_logistics_pair(p_tr: Dictionary, p_ra: Dictionary, p_rb: Dictionary, p_day: float, p_dt_days: float) -> void:
	# 结算到达货单
	var ships: Array = p_tr["active_shipments"]
	var remain: Array = []
	for sh in ships:
		if p_day >= float(sh["eta_day"]):
			var dst := p_ra if int(sh["to_rid"]) == int(p_ra["id"]) else p_rb
			var res_id := str(sh["res_id"])
			var amt := float(sh["amount"])
			if res_id == "dry_body":
				dst["pop"]["dry_bodies"] = int(dst["pop"]["dry_bodies"]) + int(roundf(amt))
			else:
				dst["resources"][res_id] = float(dst["resources"].get(res_id, 0.0)) + amt
		else:
			remain.append(sh)
	p_tr["active_shipments"] = remain

	# 自动双向供需撮合（干线站规则；干体采用离散运力累积器避免短步长下 floor 归零）
	var cap_per_step := float(p_tr["capacity"]) * p_dt_days
	p_tr["dry_body_acc"] = minf(24.0, float(p_tr.get("dry_body_acc", 0.0)) + cap_per_step)
	var dist_km := float((p_tr["block_ids"] as Array).size()) * 1.2
	var travel_days := (dist_km / maxf(4.0, float(p_tr["speed_kmh"]))) / 30.0
	for pair in [[p_ra, p_rb], [p_rb, p_ra]]:
		var src: Dictionary = pair[0]
		var dst: Dictionary = pair[1]
		if str(src.get("trunk_policy", "normal")) != "normal" or str(dst.get("trunk_policy", "normal")) == "paused":
			continue
		var s_rules: Dictionary = src.get("trunk_rules", {})
		var d_rules: Dictionary = dst.get("trunk_rules", {})
		for res_id in d_rules:
			var dr: Dictionary = d_rules[res_id]
			if str(dr.get("mode", "none")) != "demand":
				continue
			var sr: Dictionary = s_rules.get(res_id, {})
			if str(sr.get("mode", "none")) != "supply":
				continue
			var dst_have := float(dst["pop"]["dry_bodies"]) if res_id == "dry_body" else float(dst["resources"].get(res_id, 0.0))
			var src_have := float(src["pop"]["dry_bodies"]) if res_id == "dry_body" else float(src["resources"].get(res_id, 0.0))
			var need := float(dr.get("target_stock", 50.0)) - dst_have
			var surplus := src_have - float(sr.get("min_reserve", 20.0))
			if need >= 1.0 and surplus >= 1.0:
				var send_amt := 0.0
				if res_id == "dry_body":
					var db_cap := floorf(float(p_tr.get("dry_body_acc", 0.0)))
					send_amt = floorf(minf(db_cap, minf(need, surplus)))
					if send_amt < 1.0:
						continue
					p_tr["dry_body_acc"] = maxf(0.0, float(p_tr["dry_body_acc"]) - send_amt)
					src["pop"]["dry_bodies"] = int(src["pop"]["dry_bodies"]) - int(send_amt)
				else:
					send_amt = minf(cap_per_step, minf(need, surplus))
					if send_amt <= 0.01:
						continue
					src["resources"][res_id] = src_have - send_amt
					cap_per_step -= send_amt
				(p_tr["active_shipments"] as Array).append({
					"res_id": res_id,
					"amount": send_amt,
					"from_rid": int(src["id"]),
					"to_rid": int(dst["id"]),
					"eta_day": p_day + travel_days,
				})
				if cap_per_step <= 0.01 and float(p_tr.get("dry_body_acc", 0.0)) < 1.0:
					break


func _step_trunk_tie_transfer(p_ra: Dictionary, p_rb: Dictionary, p_kind: String, p_surplus: Dictionary, p_cap: float) -> void:
	var ra_id := int(p_ra["id"])
	var rb_id := int(p_rb["id"])
	if p_kind == "power":
		var sa := float(p_surplus.get(ra_id, 0.0))
		var sb := float(p_surplus.get(rb_id, 0.0))
		if sa > 1.0 and str(p_ra.get("tie_power_policy", "surplus_share")) != "local_only":
			var tx := minf(p_cap, sa * 0.75)
			region_power_import_kw[rb_id] = float(region_power_import_kw.get(rb_id, 0.0)) + tx
		elif sb > 1.0 and str(p_rb.get("tie_power_policy", "surplus_share")) != "local_only":
			var tx := minf(p_cap, sb * 0.75)
			region_power_import_kw[ra_id] = float(region_power_import_kw.get(ra_id, 0.0)) + tx
	elif p_kind == "water":
		var sa := float(p_surplus.get(ra_id, 0.0))
		var sb := float(p_surplus.get(rb_id, 0.0))
		if sa > 1.0 and str(p_ra.get("tie_water_policy", "surplus_share")) != "local_only":
			var tx := minf(p_cap, sa * 0.5)
			p_rb["resources"]["water"] = float(p_rb["resources"].get("water", 0.0)) + tx
		elif sb > 1.0 and str(p_rb.get("tie_water_policy", "surplus_share")) != "local_only":
			var tx := minf(p_cap, sb * 0.5)
			p_ra["resources"]["water"] = float(p_ra["resources"].get("water", 0.0)) + tx


# ── 托管探险队（v3 §21） ────────────────────────────────────

func dispatch_expedition(p_hub_bid: int, p_region_id: int, p_target_block_id: int,
		p_day: float, p_rover_tier: int, p_auto_retreat: bool,
		p_buildings: Dictionary, p_map: CubeSphereMap) -> Dictionary:
	if not p_buildings.has(p_hub_bid):
		return {"ok": false, "reason": "探险中心不存在"}
	var hub: Dictionary = p_buildings[p_hub_bid]
	var start_blk := CubeSphereMap.block_id_of(int(hub["face"]), int(hub["u"]), int(hub["v"]))
	var path := p_map.find_block_path(start_blk, p_target_block_id, false, 180)
	if path.is_empty():
		return {"ok": false, "reason": "目标区块不可陆路直达"}
	var dist_km := float(maxi(1, path.size() - 1)) * 1.2
	var max_range := 20.0 if p_rover_tier <= 0 else (80.0 if p_rover_tier == 1 else 200.0)
	if dist_km > max_range:
		return {"ok": false, "reason": "超出当前探险载具航程上限（%.0f km / 上限 %.0f km）" % [dist_km, max_range]}
	var spd := 5.0 if p_rover_tier <= 0 else (25.0 if p_rover_tier == 1 else 45.0)
	var eid := _next_exp_id
	_next_exp_id += 1
	expeditions.append({
		"id": eid,
		"hub_bid": p_hub_bid,
		"region_id": p_region_id,
		"start_block_id": start_blk,
		"target_block_id": p_target_block_id,
		"path": path,
		"rover_tier": p_rover_tier,
		"speed_kmh": spd,
		"auto_retreat": p_auto_retreat,
		"state": "outbound", # outbound | surveying | returning
		"progress_idx": 0.0,
		"survey_hours": 0.0,
		"launched_day": p_day,
		"samples_geo": 0.0,
		"samples_deep": 0.0,
		"ruin_loot": {},
		"explored_snapshot": {},
	})
	return {"ok": true, "expedition_id": eid, "eta_hours": (dist_km / spd) * 2.0 + 4.0}


func _step_expeditions(p_day: float, p_dt_hours: float, p_reg_mgr: RegionManager,
		_p_buildings: Dictionary, p_map: CubeSphereMap, p_suit_tier: int, p_events: Array) -> void:
	var keep: Array = []
	for exp in expeditions:
		var path: Array = exp["path"]
		if path.is_empty():
			continue
		var cur_i := clampi(int(floor(float(exp["progress_idx"]))), 0, path.size() - 1)
		var cur_blk := int(path[cur_i])
		var t_env := p_map.blk_temp_c[cur_blk]
		var r_env := p_map.blk_rad_msv[cur_blk]
		var vt := int(exp["rover_tier"]) + 1
		var safe := _vehicle_tier_safe(vt, t_env, r_env, p_suit_tier)
		var fatal := not _vehicle_tier_survivable(vt, t_env, r_env, p_suit_tier)
		if fatal:
			p_events.append({"kind": "expedition_lost", "region_id": int(exp["region_id"]), "block_id": cur_blk})
			continue
		if not safe and bool(exp.get("auto_retreat", true)) and str(exp["state"]) != "returning":
			exp["state"] = "returning"
			p_events.append({"kind": "expedition_retreat", "region_id": int(exp["region_id"]), "block_id": cur_blk})

		var step_blocks := (float(exp["speed_kmh"]) * p_dt_hours) / 1.2
		match str(exp["state"]):
			"outbound":
				exp["progress_idx"] = minf(float(path.size() - 1), float(exp["progress_idx"]) + step_blocks)
				if float(exp["progress_idx"]) >= float(path.size() - 1) - 0.01:
					exp["state"] = "surveying"
					exp["survey_hours"] = 0.0
			"surveying":
				exp["survey_hours"] = float(exp["survey_hours"]) + p_dt_hours
				if float(exp["survey_hours"]) >= 4.0:
					var tblk := int(exp["target_block_id"])
					exp["explored_snapshot"] = {"block_id": tblk, "day": p_day}
					exp["samples_geo"] = 3.0
					if int(exp["rover_tier"]) >= 1:
						exp["samples_deep"] = 1.5
					# 前代遗迹发掘！
					if not p_map.get_ruin_at_block(tblk).is_empty():
						exp["ruin_loot"] = p_map.excavate_ruin(tblk)
					# 配备无线电（rover_tier>=2）实时回传地图情报
					if int(exp["rover_tier"]) >= 2:
						p_map.mark_block_explored(tblk, p_day)
					exp["state"] = "returning"
			"returning":
				exp["progress_idx"] = maxf(0.0, float(exp["progress_idx"]) - step_blocks)
				if float(exp["progress_idx"]) <= 0.01:
					var reg := p_reg_mgr.get_region(int(exp["region_id"]))
					var tblk := int(exp["target_block_id"])
					if float(exp["samples_geo"]) > 0.0:
						p_map.mark_block_explored(tblk, p_day)
						if not reg.is_empty():
							reg["resources"]["geo_core"] = float(reg["resources"].get("geo_core", 0.0)) + float(exp["samples_geo"])
							if float(exp["samples_deep"]) > 0.0:
								reg["resources"]["deep_sample"] = float(reg["resources"].get("deep_sample", 0.0)) + float(exp["samples_deep"])
						p_events.append({
							"kind": "expedition_returned",
							"region_id": int(exp["region_id"]),
							"block_id": tblk,
							"geo_core": float(exp["samples_geo"]),
							"deep_sample": float(exp["samples_deep"]),
							"ruin_loot": exp["ruin_loot"],
						})
					continue
		keep.append(exp)
	expeditions = keep


static func _suit_temp_range(p_suit_tier: int) -> Vector3:
	match p_suit_tier:
		0: return Vector3(-18.0, 44.0, 6.0)
		1: return Vector3(-38.0, 56.0, 12.0)
		2: return Vector3(-65.0, 78.0, 24.0)
		_: return Vector3(-110.0, 115.0, 55.0)


static func _vehicle_tier_safe(p_vtier: int, p_temp: float, p_rad: float, p_suit_tier: int) -> bool:
	if p_vtier <= 1:
		var sr := _suit_temp_range(p_suit_tier)
		return p_temp >= sr.x and p_temp <= sr.y and p_rad <= sr.z
	elif p_vtier == 2:
		return p_temp >= -65.0 and p_temp <= 85.0 and p_rad <= 28.0
	return p_temp >= -125.0 and p_temp <= 145.0 and p_rad <= 65.0


static func _vehicle_tier_survivable(p_vtier: int, p_temp: float, p_rad: float, p_suit_tier: int) -> bool:
	if p_vtier <= 1:
		var sr := _suit_temp_range(p_suit_tier)
		return p_temp >= sr.x - 18.0 and p_temp <= sr.y + 18.0 and p_rad <= sr.z * 2.2
	elif p_vtier == 2:
		return p_temp >= -95.0 and p_temp <= 115.0 and p_rad <= 48.0
	return p_temp >= -165.0 and p_temp <= 185.0 and p_rad <= 110.0


static func _det_prob(p_a: int, p_b: int, p_prob: float) -> bool:
	if p_prob <= 0.0:
		return false
	if p_prob >= 1.0:
		return true
	var h := float(absi(hash([p_a, p_b, "v3_infra"])) % 10000) / 10000.0
	return h < p_prob


func to_dict() -> Dictionary:
	var cells_out: Dictionary = {}
	for tid in cells:
		cells_out[str(tid)] = (cells[tid] as Dictionary).duplicate(true)
	var trunks_out: Dictionary = {}
	for tid in trunk_order:
		trunks_out[str(tid)] = (trunks[tid] as Dictionary).duplicate(true)
	return {
		"next_trunk_id": _next_trunk_id,
		"next_exp_id": _next_exp_id,
		"cells": cells_out,
		"trunk_order": trunk_order.duplicate(),
		"trunks": trunks_out,
		"expeditions": expeditions.duplicate(true),
		"region_power_import_kw": region_power_import_kw.duplicate(true),
	}


func from_dict(p_data: Dictionary) -> void:
	reset()
	_next_trunk_id = int(p_data.get("next_trunk_id", 1))
	_next_exp_id = int(p_data.get("next_exp_id", 1))
	var cin: Dictionary = p_data.get("cells", {})
	for k in cin:
		var tid := int(str(k))
		var c: Dictionary = (cin[k] as Dictionary).duplicate(true)
		cells[tid] = c
		var rid := int(c.get("region_id", -1))
		if not region_cells.has(rid):
			region_cells[rid] = {}
		(region_cells[rid] as Dictionary)[tid] = true
	var tin: Dictionary = p_data.get("trunks", {})
	for tid_var in p_data.get("trunk_order", []):
		var tid := int(tid_var)
		var sk := str(tid)
		if tin.has(sk):
			trunks[tid] = (tin[sk] as Dictionary).duplicate(true)
			trunk_order.append(tid)
	expeditions = (p_data.get("expeditions", []) as Array).duplicate(true)
	var rpi: Dictionary = p_data.get("region_power_import_kw", {})
	for k in rpi:
		region_power_import_kw[int(str(k))] = float(rpi[k])
