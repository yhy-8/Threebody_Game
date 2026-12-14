class_name NetworkEngine
extends RefCounted
## v6 六大基础网络与移动小建筑引擎（严格单网分层 + 跨网同格叠放 + Menger 物理截面宽 + 中心优先度）：
## 调温(thermal) / 电(power) / 水(water) / 物质(material) / 送人(people) / 通信(comm)。
## 每种固定线网小建筑严格承载 1 种网络，不同网络可同格叠放，同网反向严禁相接；
## 支持横向并排铺宽（Menger 最狭隘物理横截面宽）、纵向铺设高级设施原地升级、
## 通信网严格上下行物理隔离、网络中心统一调控优先度与一键网络高亮、
## 跨网唯一无环交换器（水位压力传导）、无线天线中继、真实移动小建筑、阻路绕行与安全阈值自动派修。

const GameDataScript = preload("res://scripts/sim/game_data.gd")
const CubeSphereMapScript = preload("res://scripts/sim/cube_sphere_map.gd")

const NET_TYPES: Array[String] = ["material", "people", "comm", "water", "power", "thermal"]

var data: GameDataScript
var map: CubeSphereMapScript
# 由 WorldSim 绑定：传入 tile_id，返回占据该格的建筑 ID（空闲返回 -1）
var tile_occupied_checker: Callable = Callable()

# 固定线网小建筑层（允许不同网络类型同格叠放；同网络每格仅存 1 层，纵向升级原地替换）
# conduit_cells[conduit_id][tile_id] = {tile_id, dir, damaged, dmg_min, dmg_max, rad_dmg}
var conduit_cells: Dictionary = {}

# 逻辑线路表（用于接口检视、自动单向确认、瓶颈计算与停用排空/拆除）
# lines[line_id] = {id, net_type, hub_id, conduit_id, tiles, mode, disabled, interfaces, min_width, effective_cap}
var lines: Dictionary = {}
var _next_line_id: int = 1

# 网络中心运行时状态 hub_states[hub_bid] = {net_type, level, radius, interface_cap, ..., building_priorities, corridors}
var hub_states: Dictionary = {}

# 跨网交换器 exchangers[ex_bid] = {id, net_type, hub_a, hub_b, cap, last_flow}
var exchangers: Dictionary = {}

# 移动小建筑列表（含运输、通勤、信使、维修、指挥中心供应队，均归属固定中心）
var moving_units: Array = []
var _next_unit_id: int = 1

# 探险中心托管探险队（自动出发勘探 1,200m 块 3×3 矿藏并自动返航带回岩芯）
var expeditions: Array = []
var _next_expedition_id: int = 1

# 实时统计（供 HUD 与 AlertEngine 使用）
var wreck_count: int = 0
var paused_repair_count: int = 0
var power_blackout_hubs: int = 0
var disconnected_building_count: int = 0
var network_summary: Dictionary = {}

# 建筑级通信状态 comm_status[bid] = {connected, can_read, can_control, delay_min, wireless, hub_id, local_comm_group_id, comm_lost_hours}
var comm_status: Dictionary = {}
# 建筑级网络服务汇总 building_links[bid] = {net_type: {hub_id, interfaces, physical_width, cap, cap_mult, dirs, has_input, has_output, line_ids}}
var building_links: Dictionary = {}
# 兼容保留（v2.0 改由建筑内部热力学控温，不再直接改大区块室外温度）
var block_thermal_c: Dictionary = {}


func setup(p_data: GameDataScript, p_map: CubeSphereMapScript) -> void:
	data = p_data
	map = p_map
	conduit_cells.clear()
	for cid in data.conduit_order:
		conduit_cells[cid] = {}
	lines.clear()
	hub_states.clear()
	exchangers.clear()
	moving_units.clear()
	expeditions.clear()
	comm_status.clear()
	building_links.clear()
	block_thermal_c.clear()
	_next_line_id = 1
	_next_unit_id = 1
	_next_expedition_id = 1
	wreck_count = 0
	paused_repair_count = 0
	power_blackout_hubs = 0
	disconnected_building_count = 0


# ── 网络中心与线网铺设（设施属性共用 + 接触连接） ─────────

func register_hub(p_building: Dictionary) -> void:
	var bid := int(p_building["id"])
	var def := data.get_building(str(p_building["type"]))
	var nt := str(def.get("network_type", "material"))
	hub_states[bid] = {
		"hub_id": bid,
		"net_type": nt,
		"level": int(p_building.get("level", 1)),
		"radius": int(def.get("hub_radius", 220)),
		"interface_cap": float(def.get("interface_cap", 60.0)),
		"max_units": int(def.get("max_units", 6)),
		"max_repair_units": int(def.get("max_repair_units", 2)),
		"safe_auto_repair": true,
		"electric": false,
		"powered": true,
		"efficiency": 1.0,
		"supply": 0.0,
		"demand": 0.0,
		"pressure": 0.0,
		"heat_supply_kw": 0.0,
		"cool_reject_kw": 0.0,
		"connected_buildings": [],
		"building_priorities": {},
		"corridors": [],
		"maint_stock": {"stone": 12.0, "steel": 6.0},
		"automation_rules": [],
		"active_mode": "normal",
		"shed_priority_gte": 99,
		"comm_lost_hours": 0.0,
		"auto_dehydrate_cmd": "",
		"auto_last_trigger": "",
	}


func get_hub_building_priority(p_hub_id: int, p_bid: int, p_default: int = 3) -> int:
	if not hub_states.has(p_hub_id):
		return p_default
	var bp: Dictionary = hub_states[p_hub_id].get("building_priorities", {})
	if bp.has(p_bid):
		return int(bp[p_bid])
	var ks := str(p_bid)
	if bp.has(ks):
		return int(bp[ks])
	return p_default


func set_hub_building_priority(p_hub_id: int, p_bid: int, p_prio: int) -> Dictionary:
	if not hub_states.has(p_hub_id):
		return {"ok": false, "reason": "无效的网络中心"}
	var hs: Dictionary = hub_states[p_hub_id]
	if not hs.has("building_priorities"):
		hs["building_priorities"] = {}
	(hs["building_priorities"] as Dictionary)[p_bid] = clampi(p_prio, 1, 5)
	return {"ok": true, "priority": clampi(p_prio, 1, 5)}


func get_hub_highlight_data(p_hub_id: int, p_buildings: Dictionary) -> Dictionary:
	if not hub_states.has(p_hub_id):
		return {}
	var hs: Dictionary = hub_states[p_hub_id]
	var nt := str(hs.get("net_type", "material"))
	var in_tiles: Array[int] = []
	var out_tiles: Array[int] = []
	var und_tiles: Array[int] = []
	var conn_b: Dictionary = {}
	for corr_v in hs.get("corridors", []):
		var corr: Dictionary = corr_v
		var cdir := str(corr.get("dir", "undecided"))
		var tiles: Array = corr.get("tiles", [])
		for tid_v in tiles:
			var tid := int(tid_v)
			if cdir == "input":
				in_tiles.append(tid)
			elif cdir == "output":
				out_tiles.append(tid)
			else:
				und_tiles.append(tid)
		for bid_v in corr.get("buildings", []):
			var bid := int(bid_v)
			if not p_buildings.has(bid):
				continue
			if not conn_b.has(bid):
				conn_b[bid] = cdir
			elif str(conn_b[bid]) != cdir:
				conn_b[bid] = "both"
	return {
		"hub_id": p_hub_id,
		"net_type": nt,
		"net_name": str(data.get_network(nt).get("name", nt)),
		"input_tiles": in_tiles,
		"output_tiles": out_tiles,
		"undecided_tiles": und_tiles,
		"connected_buildings": conn_b,
	}


func unregister_hub(p_hub_id: int) -> void:
	hub_states.erase(p_hub_id)
	for lid in lines.keys():
		if int(lines[lid]["hub_id"]) == p_hub_id:
			lines.erase(lid)
	for exid in exchangers.keys():
		var ex: Dictionary = exchangers[exid]
		if int(ex["hub_a"]) == p_hub_id or int(ex["hub_b"]) == p_hub_id:
			exchangers.erase(exid)


func upgrade_hub(p_hub_id: int, p_level: int, p_electric: bool) -> void:
	if not hub_states.has(p_hub_id):
		return
	var hs: Dictionary = hub_states[p_hub_id]
	hs["level"] = p_level
	hs["electric"] = p_electric
	var scale := 1.0 + 0.65 * float(p_level - 1) + (0.5 if p_electric else 0.0)
	hs["radius"] = int(roundf(float(hs["radius"]) * (1.0 + 0.25 * float(p_level - 1))))
	hs["interface_cap"] = float(hs["interface_cap"]) * (1.35 if p_level > 1 else 1.0)
	hs["max_units"] = int(roundf(float(hs["max_units"]) * scale))


func set_hub_safe_auto_repair(p_hub_id: int, p_safe: bool) -> bool:
	if not hub_states.has(p_hub_id):
		return false
	hub_states[p_hub_id]["safe_auto_repair"] = p_safe
	return true


func _is_tile_occupied_by_building(p_tid: int) -> bool:
	return tile_occupied_checker.is_valid() and int(tile_occupied_checker.call(p_tid)) >= 0


## 检查给定矩形占地内是否存在任意已有道路或管网（用于禁止建筑与线网重叠）。
func has_any_conduit_in_rect(p_face: int, p_u: int, p_v: int, p_size: int) -> bool:
	if p_size <= 0:
		return false
	if p_size <= 32:
		for dv in p_size:
			var vv := p_v + dv
			for du in p_size:
				var tid := CubeSphereMapScript.tile_id(p_face, p_u + du, vv)
				for cid in conduit_cells:
					var layer: Dictionary = conduit_cells[cid]
					if layer.has(tid):
						return true
		return false
	var u_end := p_u + p_size
	var v_end := p_v + p_size
	for cid in conduit_cells:
		var layer: Dictionary = conduit_cells[cid]
		for tid in layer:
			var c := CubeSphereMapScript.id_to_tile(int(tid))
			if c.x == p_face and c.y >= p_u and c.y < u_end and c.z >= p_v and c.z < v_end:
				return true
	return false


func _conduit_network(p_conduit_id: String) -> String:
	return str(data.get_conduit(p_conduit_id).get("network", ""))


func _find_network_conduit_at(p_net_type: String, p_tid: int) -> Dictionary:
	for cid in _conduits_supporting_network(p_net_type):
		var layer: Dictionary = conduit_cells.get(cid, {})
		if layer.has(p_tid):
			var cdef := data.get_conduit(cid)
			return {"cid": cid, "cell": layer[p_tid], "tier": int(cdef.get("tier", 1))}
	return {}


func _resolve_component_info(p_net_type: String, p_seed_tid: int, p_buildings: Dictionary, p_shared_visited: Dictionary = {}, p_max_steps: int = 192) -> Dictionary:
	var visited: Dictionary = {p_seed_tid: true}
	p_shared_visited[p_seed_tid] = true
	var q: Array[int] = [p_seed_tid]
	var explicit_in := false
	var explicit_out := false
	var hub_ids: Dictionary = {}
	var bldg_in := false
	var bldg_out := false
	var steps := 0
	while not q.is_empty() and steps < p_max_steps:
		steps += 1
		var cur: int = q.pop_front()
		var hit := _find_network_conduit_at(p_net_type, cur)
		if not hit.is_empty():
			var d_str := str((hit["cell"] as Dictionary).get("dir", "auto"))
			if d_str == "input":
				explicit_in = true
			elif d_str == "output":
				explicit_out = true
		for nb in CubeSphereMapScript.neighbors_4(cur):
			if visited.has(nb):
				continue
			if not _find_network_conduit_at(p_net_type, nb).is_empty():
				visited[nb] = true
				p_shared_visited[nb] = true
				q.append(nb)
			elif tile_occupied_checker.is_valid():
				var occ_bid := int(tile_occupied_checker.call(nb))
				if occ_bid >= 0 and p_buildings.has(occ_bid):
					var ob: Dictionary = p_buildings[occ_bid]
					var odef := data.get_building(str(ob["type"]))
					if bool(odef.get("is_hub", false)) and str(odef.get("network_type", "")) == p_net_type:
						hub_ids[occ_bid] = true
					elif not bool(odef.get("is_exchanger", false)):
						var bdir := _building_interface_direction(ob, p_net_type)
						if bdir == "input":
							bldg_in = true
						elif bdir == "output":
							bldg_out = true
	var resolved_dir := "undecided"
	if explicit_in and explicit_out:
		resolved_dir = "conflict"
	elif explicit_in:
		resolved_dir = "input"
	elif explicit_out:
		resolved_dir = "output"
	elif bldg_in and not bldg_out:
		resolved_dir = "input"
	elif bldg_out and not bldg_in:
		resolved_dir = "output"
	elif bldg_in and bldg_out:
		resolved_dir = "conflict"
	return {
		"dir": resolved_dir,
		"explicit_in": explicit_in,
		"explicit_out": explicit_out,
		"bldg_in": bldg_in,
		"bldg_out": bldg_out,
		"hubs": hub_ids,
	}


func _check_conduit_placement_conflict(p_net_type: String, p_tid: int, p_dir_mode: String, p_buildings: Dictionary) -> Dictionary:
	var has_in := (p_dir_mode == "input")
	var has_out := (p_dir_mode == "output")
	var touched_hubs: Dictionary = {}
	var bldg_in := false
	var bldg_out := false
	var net_nbs: Array = []

	# O(1) 邻格直判：收集同网相邻格与直接相邻建筑/中心，立刻拦截显式反向相接与纯叶子延伸！
	for nb in CubeSphereMapScript.neighbors_4(p_tid):
		var nhit := _find_network_conduit_at(p_net_type, nb)
		if not nhit.is_empty():
			var ndir := str((nhit["cell"] as Dictionary).get("dir", "auto"))
			if (p_dir_mode == "input" and ndir == "output") or (p_dir_mode == "output" and ndir == "input"):
				return {"ok": false, "reason": "同网络输入/输出线路严禁相接！请保持至少 1 格间隔分线铺设"}
			net_nbs.append({"tid": nb, "dir": ndir})
		elif tile_occupied_checker.is_valid() and not p_buildings.is_empty():
			var occ_bid := int(tile_occupied_checker.call(nb))
			if occ_bid >= 0 and p_buildings.has(occ_bid):
				var ob: Dictionary = p_buildings[occ_bid]
				var odef := data.get_building(str(ob["type"]))
				if bool(odef.get("is_hub", false)) and str(odef.get("network_type", "")) == p_net_type:
					touched_hubs[occ_bid] = true
				elif not bool(odef.get("is_exchanger", false)):
					var bdir := _building_interface_direction(ob, p_net_type)
					if bdir == "input":
						bldg_in = true
					elif bdir == "output":
						bldg_out = true

	if touched_hubs.size() > 1:
		return {"ok": false, "reason": "两座同类独立网络中心严禁直连合并，请使用「跨网交换器」桥接"}
	# 叶子延伸 O(1) 快路径：若新格显式指定了方向、不直接触碰中心、且最多只接触 1 个同向同网邻格，则绝不会合并双中心或混接反向线路！
	if p_dir_mode in ["input", "output"] and touched_hubs.is_empty():
		if net_nbs.is_empty():
			return {"ok": true}
		if net_nbs.size() == 1 and str((net_nbs[0] as Dictionary)["dir"]) == p_dir_mode:
			return {"ok": true}

	# 对多邻格汇合、触碰中心或 auto 判向执行共享 visited 去重 BFS
	var shared_visited: Dictionary = {}
	for nb_d in net_nbs:
		var nb_tid := int((nb_d as Dictionary)["tid"])
		if shared_visited.has(nb_tid):
			continue
		var comp := _resolve_component_info(p_net_type, nb_tid, p_buildings, shared_visited, 192)
		var cdir := str(comp["dir"])
		if cdir == "conflict":
			return {"ok": false, "reason": "同网络输入/输出线路严禁相接！请保持至少 1 格间隔分线铺设"}
		if bool(comp["explicit_in"]) or cdir == "input":
			has_in = true
		if bool(comp["explicit_out"]) or cdir == "output":
			has_out = true
		if bool(comp["bldg_in"]):
			bldg_in = true
		if bool(comp["bldg_out"]):
			bldg_out = true
		for hid in (comp["hubs"] as Dictionary):
			touched_hubs[hid] = true

	if touched_hubs.size() > 1:
		return {"ok": false, "reason": "两座同类独立网络中心严禁直连合并，请使用「跨网交换器」桥接"}
	if has_in and has_out:
		return {"ok": false, "reason": "同网络输入/输出线路严禁相接！请保持至少 1 格间隔分线铺设"}
	if p_dir_mode == "auto" and bldg_in and bldg_out:
		return {"ok": false, "reason": "同网络输入/输出线路严禁相接！请保持至少 1 格间隔分线铺设"}
	return {"ok": true}


## 在给定格铺设一段单网线网小建筑（支持不同网络同格叠放；同网高级设施原地升级替换；严禁同网反向相接与建筑重叠）。
func place_conduit_tile(p_conduit_id: String, p_tid: int, p_dir_mode: Variant = "auto", p_buildings: Dictionary = {}) -> Dictionary:
	if not conduit_cells.has(p_conduit_id):
		return {"ok": false, "reason": "未知线网类型"}
	var dir_val := "auto"
	if p_dir_mode is String and str(p_dir_mode) in ["auto", "input", "output"]:
		dir_val = str(p_dir_mode)
	var c := CubeSphereMapScript.id_to_tile(p_tid)
	if not map.is_buildable_tile(c.x, c.y, c.z):
		return {"ok": false, "reason": "只能在陆地平原或高地铺设线网"}
	if _is_tile_occupied_by_building(p_tid):
		return {"ok": false, "reason": "该地块已被建筑占用，道路与管网不可与建筑重叠"}

	var cdef := data.get_conduit(p_conduit_id)
	var nt := str(cdef.get("network", ""))
	var new_tier := int(cdef.get("tier", 1))
	var existing := _find_network_conduit_at(nt, p_tid)
	if not existing.is_empty():
		var old_cid := str(existing["cid"])
		var old_tier := int(existing["tier"])
		var old_cell: Dictionary = existing["cell"]
		if new_tier <= old_tier:
			var nname := str(data.get_network(nt).get("name", nt))
			return {"ok": false, "reason": "该地块已铺设同级或更高级%s设施，横向扩容请并排铺设相邻地块" % nname}
		# 纵向原地升级替换：保留原方向（若新铺设为 auto）
		var keep_dir := dir_val if dir_val != "auto" else str(old_cell.get("dir", "auto"))
		(conduit_cells[old_cid] as Dictionary).erase(p_tid)
		var jitter_u := _tile_jitter(p_tid, 2.0)
		conduit_cells[p_conduit_id][p_tid] = {
			"tile_id": p_tid,
			"dir": keep_dir,
			"damaged": false,
			"dmg_min": float(cdef.get("dmg_min", -40.0)) + jitter_u,
			"dmg_max": float(cdef.get("dmg_max", 90.0)) + jitter_u,
			"rad_dmg": float(cdef.get("rad_dmg", 30.0)),
		}
		return {"ok": true, "upgraded": true, "replaced_id": old_cid, "tier": new_tier}

	# 检查同网反向相接与两同类中心直连冲突
	var conflict := _check_conduit_placement_conflict(nt, p_tid, dir_val, p_buildings)
	if not bool(conflict["ok"]):
		return conflict

	var jitter := _tile_jitter(p_tid, 2.0)
	conduit_cells[p_conduit_id][p_tid] = {
		"tile_id": p_tid,
		"dir": dir_val,
		"damaged": false,
		"dmg_min": float(cdef.get("dmg_min", -40.0)) + jitter,
		"dmg_max": float(cdef.get("dmg_max", 90.0)) + jitter,
		"rad_dmg": float(cdef.get("rad_dmg", 30.0)),
	}
	return {"ok": true, "upgraded": false, "tier": new_tier}


## 沿两点最短可建路径自动铺设整条单网线路并生成逻辑线路（单向模式初始未定，连通即自动确认）。
func lay_line_between(p_net_type: String, p_hub_id: int, p_start_tid: int, p_goal_tid: int,
		p_conduit_id: String, p_buildings: Dictionary, p_dir_mode: String = "auto") -> Dictionary:
	if not hub_states.has(p_hub_id):
		return {"ok": false, "reason": "未找到对应网络中心"}
	var hs: Dictionary = hub_states[p_hub_id]
	if str(hs["net_type"]) != p_net_type:
		return {"ok": false, "reason": "网络中心类型不匹配"}
	var hub_b: Dictionary = p_buildings.get(p_hub_id, {})
	if hub_b.is_empty():
		return {"ok": false, "reason": "网络中心不存在"}
	var dist := CubeSphereMapScript.tile_distance_approx(int(hub_b["center_tid"]), p_goal_tid)
	if dist > float(hs["radius"]) * 1.15:
		return {"ok": false, "reason": "超出该网络中心最大覆盖半径（%d 格），请新建网络中心并用交换器互联" % int(hs["radius"])}

	var start_tid := _snap_tid_outside_building(p_start_tid, p_goal_tid, p_buildings, p_conduit_id)
	var goal_tid := _snap_tid_outside_building(p_goal_tid, start_tid, p_buildings, p_conduit_id)
	if start_tid < 0 or goal_tid < 0:
		return {"ok": false, "reason": "起终点所在建筑周边无空闲可铺设地块"}

	var path := _build_tile_path(start_tid, goal_tid, int(hs["radius"]) + 10)
	if path.is_empty():
		return {"ok": false, "reason": "起终点之间无法绕开建筑与地形铺设连通陆路"}

	# 检测该新线路是否试图把“输入线”和“输出线”混连（不同模式禁止相连！）
	var detected_mode := p_dir_mode if p_dir_mode in ["input", "output"] else _infer_line_mode(p_net_type, p_hub_id, path, p_buildings)
	if detected_mode == "conflict":
		return {"ok": false, "reason": "禁止连接不同模式（输入/输出）的线路！请为输出与输入分别拉线"}

	var placed_tiles: Array[int] = []
	for tid in path:
		var existing := _find_network_conduit_at(p_net_type, tid)
		if existing.is_empty():
			var r := place_conduit_tile(p_conduit_id, tid, detected_mode if detected_mode != "undecided" else "auto", p_buildings)
			if r["ok"]:
				placed_tiles.append(tid)
			else:
				return r
		else:
			placed_tiles.append(tid)

	var lid := _next_line_id
	_next_line_id += 1
	lines[lid] = {
		"id": lid,
		"net_type": p_net_type,
		"hub_id": p_hub_id,
		"conduit_id": p_conduit_id,
		"tiles": path,
		"mode": detected_mode,  # undecided | input | output
		"disabled": false,
		"interfaces": [],
		"min_width": 1,
		"effective_cap": float(hs["interface_cap"]),
	}
	recompute_topology(p_buildings)
	return {"ok": true, "line_id": lid, "tiles": path, "mode": str(lines[lid]["mode"]), "cost_tiles": placed_tiles.size()}


func _infer_line_mode(p_net_type: String, p_hub_id: int, p_tiles: Array[int], p_buildings: Dictionary) -> String:
	var has_in := false
	var has_out := false
	var tile_set: Dictionary = {}
	for tid in p_tiles:
		tile_set[tid] = true
	for bid in p_buildings:
		if int(bid) == p_hub_id:
			continue
		var b: Dictionary = p_buildings[bid]
		if not _tiles_touch_building(tile_set, b):
			continue
		var dir := _building_interface_direction(b, p_net_type)
		if dir == "input":
			has_in = true
		elif dir == "output":
			has_out = true
	# 检验是否与已有不同模式线路直接相接
	for lid in lines:
		var ln: Dictionary = lines[lid]
		if str(ln["net_type"]) != p_net_type or int(ln["hub_id"]) != p_hub_id:
			continue
		var touches := false
		for tid in ln["tiles"]:
			if tile_set.has(tid):
				touches = true
				break
		if touches:
			var lm := str(ln["mode"])
			if lm == "input":
				has_in = true
			elif lm == "output":
				has_out = true
	if has_in and has_out:
		# 送人网允许建筑分别连接输入线与输出线，但单条线本身不能混接
		return "conflict"
	if has_in:
		return "input"
	if has_out:
		return "output"
	return "undecided"


## 除网络中心外，建筑针对具体网络的接口方向（input = 送回中心，output = 由中心送出，both = 双端口允许分面独立接入）。
func _building_interface_direction(p_building: Dictionary, p_net_type: String) -> String:
	var btype := str(p_building["type"])
	var def := data.get_building(btype)
	match p_net_type:
		"power":
			return "input" if float(def.get("power_produce_kw", 0.0)) > 0.0 else "output"
		"water":
			if bool(def.get("water_injector", false)):
				return "input"
			return "output"
		"thermal":
			if float(def.get("thermal_produce_kw", 0.0)) > 0.0 or float(def.get("waste_heat_export", 0.0)) > 0.0 or float(def.get("cooling_reject_kw", 0.0)) > 0.0:
				return "both"
			return "output"
		"material":
			var outs: Dictionary = def.get("outputs", {})
			var ins: Dictionary = def.get("inputs", {})
			if not outs.is_empty() and not ins.is_empty():
				return "both"
			if not outs.is_empty():
				return "input"
			if btype in ["command_center", "shelter", "insulated_shelter", "expedition_hub"]:
				return "output"
			return "output"
		"people":
			if int(def.get("housing", 0)) > 0 or btype == "nursery":
				return "input"
			return "output"
		"comm":
			if bool(def.get("monitors_temp", false)) or bool(def.get("monitors_rad", false)) or bool(def.get("is_telescope", false)):
				return "input"
			if str(def.get("wireless_role", "")) == "tx":
				return "output"
			return "both"
	return "undecided"


# ── 线路检视、停用排空与拆除 ────────────────────────────

func inspect_line(p_line_id: int, p_buildings: Dictionary) -> Dictionary:
	if not lines.has(p_line_id):
		return {}
	var ln: Dictionary = lines[p_line_id]
	var in_transit := count_units_on_line(p_line_id)
	var targets: Array[String] = []
	var seen_b: Dictionary = {}
	for iface in ln["interfaces"]:
		var bid := int(iface["building_id"])
		if not seen_b.has(bid) and p_buildings.has(bid):
			seen_b[bid] = true
			var bdef := data.get_building(str(p_buildings[bid]["type"]))
			targets.append("%s (#%d)" % [str(bdef.get("name", "")), bid])
	var mode_names := {"undecided": "未定（待连通）", "input": "输入（送回中心）", "output": "输出（由中心送出）"}
	return {
		"id": p_line_id,
		"net_type": str(ln["net_type"]),
		"net_name": str(data.get_network(str(ln["net_type"])).get("name", "")),
		"hub_id": int(ln["hub_id"]),
		"conduit_id": str(ln["conduit_id"]),
		"mode": str(ln["mode"]),
		"mode_name": str(mode_names.get(str(ln["mode"]), "未定")),
		"disabled": bool(ln["disabled"]),
		"tile_count": (ln["tiles"] as Array).size(),
		"min_width": int(ln["min_width"]),
		"interface_count": (ln["interfaces"] as Array).size(),
		"effective_cap": float(ln["effective_cap"]),
		"targets": targets,
		"in_transit": in_transit,
		"can_safe_dismantle": in_transit == 0,
	}


func set_line_disabled(p_line_id: int, p_disabled: bool) -> Dictionary:
	if not lines.has(p_line_id):
		return {"ok": false, "reason": "线路不存在"}
	lines[p_line_id]["disabled"] = p_disabled
	return {"ok": true, "disabled": p_disabled}


func dismantle_line(p_line_id: int, p_force_discard: bool, p_buildings: Dictionary) -> Dictionary:
	if not lines.has(p_line_id):
		return {"ok": false, "reason": "线路不存在"}
	var in_transit := count_units_on_line(p_line_id)
	if in_transit > 0 and not p_force_discard:
		return {"ok": false, "reason": "线路内仍有 %d 支在途载体！请先点「停用」待接收口排空，或选择「直接丢弃并拆除」" % in_transit}
	# 清理在途载体（强拆丢弃）
	if in_transit > 0:
		var kept: Array = []
		for u in moving_units:
			if int(u.get("line_id", -1)) != p_line_id:
				kept.append(u)
		moving_units = kept
	var ln: Dictionary = lines[p_line_id]
	var cid := str(ln["conduit_id"])
	var line_tiles: Array = ln["tiles"].duplicate()
	lines.erase(p_line_id)
	# 仅拆除不再被其他线路占用的线网格
	var still_used: Dictionary = {}
	for other_id in lines:
		if str(lines[other_id]["conduit_id"]) == cid:
			for tid in lines[other_id]["tiles"]:
				still_used[tid] = true
	var layer: Dictionary = conduit_cells.get(cid, {})
	for tid in line_tiles:
		if not still_used.has(tid):
			layer.erase(tid)
	recompute_topology(p_buildings)
	return {"ok": true, "discarded_units": in_transit}


func count_units_on_line(p_line_id: int) -> int:
	var c := 0
	for u in moving_units:
		if int(u.get("line_id", -1)) == p_line_id:
			c += 1
	return c


func find_line_at_tile(p_tid: int) -> int:
	for lid in lines:
		if p_tid in (lines[lid]["tiles"] as Array):
			return int(lid)
	return -1


func has_any_conduit_at_tile(p_tid: int) -> bool:
	for cid in conduit_cells:
		if (conduit_cells[cid] as Dictionary).has(p_tid):
			return true
	return false


## 统一检视 1m×1m 固定线网小建筑（严格单网承载 + 支持同格跨网叠放、途经逻辑线路与在途移动小建筑）。
func inspect_conduit_tile(p_tid: int, p_buildings: Dictionary) -> Dictionary:
	var c := CubeSphereMapScript.id_to_tile(p_tid)
	var conduits_list: Array = []
	var carried_map: Dictionary = {}
	var dir_labels := {
		"auto": "自动判向",
		"input": "↑ 输入 / 上行（送回中心）",
		"output": "↓ 输出 / 下行（由中心送出）",
		"undecided": "未定（待连通）",
	}
	for cid in data.conduit_order:
		var layer: Dictionary = conduit_cells.get(cid, {})
		if not layer.has(p_tid):
			continue
		var cell: Dictionary = layer[p_tid]
		var cdef := data.get_conduit(cid)
		var nt := str(cdef.get("network", "material"))
		var ndef := data.get_network(nt)
		var nname := str(ndef.get("name", nt))
		var ncol := str(ndef.get("color", "#66d4ff"))
		var cell_dir := str(cell.get("dir", "auto"))
		if not carried_map.has(nt):
			carried_map[nt] = {"id": nt, "name": nname, "color": ncol}
		conduits_list.append({
			"id": cid,
			"name": str(cdef.get("name", cid)),
			"network": nt,
			"network_name": nname,
			"network_color": ncol,
			"tier": int(cdef.get("tier", 1)),
			"cap_mult": float(cdef.get("cap_mult", 1.0)),
			"dir": cell_dir,
			"dir_name": str(dir_labels.get(cell_dir, "自动判向")),
			"damaged": bool(cell.get("damaged", false)),
			"separated": bool(cdef.get("separated", false)),
			"base_speed_kmh": float(cdef.get("base_speed_kmh", 6.0)),
			"opt_min": float(cdef.get("opt_min", -40.0)),
			"opt_max": float(cdef.get("opt_max", 80.0)),
			"dmg_min": float(cell.get("dmg_min", cdef.get("dmg_min", -40.0))),
			"dmg_max": float(cell.get("dmg_max", cdef.get("dmg_max", 90.0))),
			"rad_dmg": float(cell.get("rad_dmg", cdef.get("rad_dmg", 30.0))),
			"cost": (cdef.get("cost", {}) as Dictionary).duplicate(true),
			"description": str(cdef.get("description", "")),
		})

	var pass_lines: Array = []
	for lid in lines:
		if p_tid in (lines[lid]["tiles"] as Array):
			pass_lines.append(inspect_line(int(lid), p_buildings))

	if conduits_list.is_empty() and pass_lines.is_empty():
		return {}

	var carried_networks: Array = []
	for nt in NET_TYPES:
		if carried_map.has(nt):
			carried_networks.append(carried_map[nt])

	var units_here: Array = []
	var has_wreck := false
	for u in moving_units:
		if int(u.get("current_tid", -1)) == p_tid:
			var is_w := bool(u.get("is_wreck", false))
			if is_w:
				has_wreck = true
			units_here.append({
				"entity_kind": "moving_unit",
				"id": int(u.get("id", -1)),
				"label": _moving_unit_kind_name(str(u.get("kind", "material")), is_w),
				"is_wreck": is_w,
			})
	for ex in expeditions:
		var st := str(ex.get("state", ""))
		if st != "done" and st != "lost" and int(ex.get("current_tid", -1)) == p_tid:
			units_here.append({
				"entity_kind": "expedition",
				"id": int(ex.get("id", -1)),
				"label": _expedition_tier_name(int(ex.get("rover_tier", 1))),
				"is_wreck": false,
			})

	return {
		"tile_id": p_tid,
		"face": c.x,
		"u": c.y,
		"v": c.z,
		"conduits": conduits_list,
		"carried_networks": carried_networks,
		"lines": pass_lines,
		"units_here": units_here,
		"has_wreck": has_wreck,
	}


## 拆除单格固定线网小建筑的指定设施层（带残骸与在途载体安全校验）。
func dismantle_conduit_tile(p_conduit_id: String, p_tid: int, p_buildings: Dictionary) -> Dictionary:
	if not conduit_cells.has(p_conduit_id):
		return {"ok": false, "reason": "未知线网设施类型"}
	var layer: Dictionary = conduit_cells[p_conduit_id]
	if not layer.has(p_tid):
		return {"ok": false, "reason": "该地块不存在指定线网设施"}
	for u in moving_units:
		if bool(u.get("is_wreck", false)) and int(u.get("current_tid", -1)) == p_tid:
			return {"ok": false, "reason": "该地块存在阻路残骸，请先由所属网络中心派维修车清理"}
	for lid in lines:
		var ln: Dictionary = lines[lid]
		if str(ln.get("conduit_id", "")) == p_conduit_id and p_tid in (ln["tiles"] as Array):
			if count_units_on_line(int(lid)) > 0:
				return {"ok": false, "reason": "该段线路仍有在途载体，请先停用线路排空或直接强拆线路"}

	layer.erase(p_tid)
	for lid in lines.keys():
		var ln: Dictionary = lines[lid]
		if str(ln.get("conduit_id", "")) == p_conduit_id:
			var ts: Array = ln["tiles"]
			if p_tid in ts:
				ts.erase(p_tid)
				if ts.is_empty():
					lines.erase(lid)
	recompute_topology(p_buildings)
	var base_cost: Dictionary = data.get_conduit(p_conduit_id).get("cost", {})
	return {"ok": true, "cost": base_cost.duplicate(true)}


static func _moving_unit_kind_name(p_kind: String, p_is_wreck: bool = false) -> String:
	var base := "移动载体"
	match p_kind:
		"material": base = "物质运输车"
		"people": base = "通勤班车"
		"comm": base = "信使小队"
		"repair": base = "工程维修车"
		"cc_supply": base = "指挥中心特种供应队"
	return ("%s（阻路残骸）" % base) if p_is_wreck else base


static func _expedition_tier_name(p_tier: int) -> String:
	if p_tier >= 3:
		return "重装甲极地勘探车"
	if p_tier == 2:
		return "电动勘探车"
	return "徒步探险队"


## 检视移动小建筑（运输车/通勤班车/信使/维修车/指挥中心供应队/残骸）。
func inspect_moving_unit(p_unit_id: int, p_buildings: Dictionary) -> Dictionary:
	for u_v in moving_units:
		var u: Dictionary = u_v
		if int(u.get("id", -1)) != p_unit_id:
			continue
		var kind := str(u.get("kind", "material"))
		var is_wreck := bool(u.get("is_wreck", false))
		var nt := str(u.get("net_type", "material"))
		var hid := int(u.get("hub_id", -1))
		var hub_name := "未知中心"
		if p_buildings.has(hid):
			hub_name = str(data.get_building(str(p_buildings[hid]["type"])).get("name", "中心"))
		var tbid := int(u.get("target_building_id", -1))
		var target_name := "无指定建筑"
		if tbid >= 0 and p_buildings.has(tbid):
			target_name = "%s #%d" % [str(data.get_building(str(p_buildings[tbid]["type"])).get("name", "建筑")), tbid]
		elif not str(u.get("target_conduit_id", "")).is_empty():
			target_name = "受损线网（%s）" % str(data.get_conduit(str(u["target_conduit_id"])).get("name", ""))
		var path: Array = u.get("path", [])
		var plen := maxi(1, path.size())
		var pidx := clampi(int(u.get("path_idx", 0)), 0, plen - 1)
		var cur_tid := int(u.get("current_tid", 0))
		var c := CubeSphereMapScript.id_to_tile(cur_tid)
		return {
			"entity_kind": "moving_unit",
			"id": p_unit_id,
			"kind": kind,
			"kind_name": _moving_unit_kind_name(kind, is_wreck),
			"net_type": nt,
			"net_name": str(data.get_network(nt).get("name", nt)),
			"hub_id": hid,
			"hub_name": hub_name,
			"target_building_id": tbid,
			"target_name": target_name,
			"line_id": int(u.get("line_id", -1)),
			"current_tid": cur_tid,
			"u": c.y,
			"v": c.z,
			"path_idx": pidx,
			"path_len": plen,
			"progress_pct": clampf((float(pidx) + float(u.get("progress", 0.0))) / float(plen) * 100.0, 0.0, 100.0),
			"speed": float(u.get("speed", 8.0)),
			"is_wreck": is_wreck,
			"passengers": int(u.get("passengers", 0)),
			"cargo": (u.get("cargo", {}) as Dictionary).duplicate(true),
			"dmg_min": float(u.get("dmg_min", -26.0)),
			"dmg_max": float(u.get("dmg_max", 56.0)),
			"rad_dmg": float(u.get("rad_dmg", 12.0)),
		}
	return {}


## 检视探险中心派出的托管探险队（移动小建筑）。
func inspect_expedition(p_exp_id: int, p_buildings: Dictionary) -> Dictionary:
	for ex_v in expeditions:
		var ex: Dictionary = ex_v
		if int(ex.get("id", -1)) != p_exp_id:
			continue
		var st := str(ex.get("state", ""))
		if st == "done" or st == "lost":
			return {}
		var hid := int(ex.get("hub_id", -1))
		var hub_name := "探险中心"
		if p_buildings.has(hid):
			hub_name = str(data.get_building(str(p_buildings[hid]["type"])).get("name", "探险中心"))
		var tier := int(ex.get("rover_tier", 1))
		var st_cn := "出发前往目标区块" if st == "outbound" else ("实地勘探 3×3 矿藏中" if st == "surveying" else "携岩芯样本返航中")
		var dist_m := maxf(100.0, float(ex.get("dist_m", 1000.0)))
		var trav_m := float(ex.get("travelled_m", 0.0))
		var pct := clampf(float(ex.get("survey_progress", 0.0)) * 100.0, 0.0, 100.0) if st == "surveying" else clampf(trav_m / dist_m * 100.0, 0.0, 100.0)
		var cur_tid := int(ex.get("current_tid", 0))
		var c := CubeSphereMapScript.id_to_tile(cur_tid)
		return {
			"entity_kind": "expedition",
			"id": p_exp_id,
			"name": _expedition_tier_name(tier),
			"rover_tier": tier,
			"hub_id": hid,
			"hub_name": hub_name,
			"target_block_id": int(ex.get("target_block_id", -1)),
			"state": st,
			"state_name": st_cn,
			"dist_km": dist_m * 0.001,
			"travelled_km": trav_m * 0.001,
			"progress_pct": pct,
			"current_tid": cur_tid,
			"u": c.y,
			"v": c.z,
			"samples": (ex.get("samples", {}) as Dictionary).duplicate(true),
			"dmg_min": float(ex.get("dmg_min", -26.0)),
			"dmg_max": float(ex.get("dmg_max", 52.0)),
			"rad_dmg": float(ex.get("rad_dmg", 10.0)),
		}
	return {}


# ── 跨网交换器（唯一连接 + 严禁成环 + 水位压力传导） ────────

func register_exchanger(p_building: Dictionary, p_net_type: String, p_hub_a: int, p_hub_b: int) -> Dictionary:
	if p_hub_a == p_hub_b or not hub_states.has(p_hub_a) or not hub_states.has(p_hub_b):
		return {"ok": false, "reason": "需要指定两座不同的同类网络中心"}
	if str(hub_states[p_hub_a]["net_type"]) != p_net_type or str(hub_states[p_hub_b]["net_type"]) != p_net_type:
		return {"ok": false, "reason": "交换器两侧必须连接同类型网络"}
	# 唯一性检查：任意两张网络之间最多 1 个交换器
	for exid in exchangers:
		var ex: Dictionary = exchangers[exid]
		if str(ex["net_type"]) != p_net_type:
			continue
		var a := int(ex["hub_a"])
		var b := int(ex["hub_b"])
		if (a == p_hub_a and b == p_hub_b) or (a == p_hub_b and b == p_hub_a):
			return {"ok": false, "reason": "两张网络之间最多只能存在 1 座交换器"}
	# 拓扑无环检查（防环路震荡）
	if _hubs_connected_in_exchanger_graph(p_net_type, p_hub_a, p_hub_b):
		return {"ok": false, "reason": "禁止形成交换器闭环（防环路震荡）"}
	var bid := int(p_building["id"])
	var def := data.get_building(str(p_building["type"]))
	exchangers[bid] = {
		"id": bid,
		"net_type": p_net_type,
		"hub_a": p_hub_a,
		"hub_b": p_hub_b,
		"cap": float(def.get("exchange_cap", 80.0)),
		"last_flow": 0.0,
	}
	return {"ok": true}


func _hubs_connected_in_exchanger_graph(p_net_type: String, p_start: int, p_goal: int) -> bool:
	var visited: Dictionary = {p_start: true}
	var q: Array[int] = [p_start]
	while not q.is_empty():
		var cur: int = q.pop_front()
		if cur == p_goal:
			return true
		for exid in exchangers:
			var ex: Dictionary = exchangers[exid]
			if str(ex["net_type"]) != p_net_type:
				continue
			var a := int(ex["hub_a"])
			var b := int(ex["hub_b"])
			var nxt := -1
			if a == cur:
				nxt = b
			elif b == cur:
				nxt = a
			if nxt >= 0 and not visited.has(nxt):
				visited[nxt] = true
				q.append(nxt)
	return false


# ── 拓扑重算（严格单网走廊、Menger 物理截面宽、严格通信上下行与无线中继） ───

func recompute_topology(p_buildings: Dictionary) -> void:
	building_links.clear()
	comm_status.clear()
	for hid in hub_states:
		(hub_states[hid]["connected_buildings"] as Array).clear()
		hub_states[hid]["corridors"] = []

	var wrecked_tiles: Dictionary = {}
	for u in moving_units:
		if bool(u.get("is_wreck", false)):
			wrecked_tiles[int(u.get("current_tid", -1))] = true

	# 1. 重算显式逻辑线路（兼容线路检视/停用排空/强拆）
	for lid in lines:
		var ln: Dictionary = lines[lid]
		var hid := int(ln["hub_id"])
		if not hub_states.has(hid):
			continue
		var hs: Dictionary = hub_states[hid]
		var nt := str(ln["net_type"])
		var cids := _conduits_supporting_network(nt)
		var intact := true
		var tile_set: Dictionary = {}
		var min_cm := 99.0
		for tid in ln["tiles"]:
			tile_set[tid] = true
			var hit := _find_network_conduit_at(nt, int(tid))
			if hit.is_empty() or bool((hit["cell"] as Dictionary).get("damaged", false)):
				intact = false
			else:
				min_cm = minf(min_cm, float(data.get_conduit(str(hit["cid"])).get("cap_mult", 1.0)))
		if min_cm > 50.0:
			min_cm = 1.0

		var ifaces: Array = []
		var saw_in := false
		var saw_out := false
		for bid in p_buildings:
			if int(bid) == hid:
				continue
			var b: Dictionary = p_buildings[bid]
			var touch_tiles := _get_touching_tiles(tile_set, b)
			if touch_tiles.is_empty():
				continue
			var dir := _building_interface_direction(b, nt)
			if dir == "input":
				saw_in = true
			elif dir == "output":
				saw_out = true
			for tt in touch_tiles:
				ifaces.append({"building_id": int(bid), "tile_id": tt, "direction": dir})

		ln["interfaces"] = ifaces
		if str(ln.get("mode", "undecided")) == "undecided":
			if saw_in and not saw_out:
				ln["mode"] = "input"
			elif saw_out and not saw_in:
				ln["mode"] = "output"
		ln["min_width"] = 1
		ln["effective_cap"] = float(hs["interface_cap"]) * min_cm if (intact and not bool(ln["disabled"])) else 0.0
		var lmode := str(ln["mode"])
		for iface in ifaces:
			var bid := int(iface["building_id"])
			_add_building_link(bid, nt, hid, int(lid), 1, float(ln["effective_cap"]), min_cm, lmode)

	# 2. 逐网络中心按同向连通走廊切分 + Menger 最狭隘物理横截面宽计算
	for hid in hub_states:
		if not p_buildings.has(hid):
			continue
		var hub_b: Dictionary = p_buildings[hid]
		if bool(hub_b.get("damaged", false)):
			continue
		var hs: Dictionary = hub_states[hid]
		var nt := str(hs["net_type"])
		var cids := _conduits_supporting_network(nt)
		var max_steps := int(hs["radius"])
		var hub_perim := _building_perimeter_tiles(hub_b)

		var visited_all: Dictionary = {}
		var corridors: Array = []
		for seed_tid in hub_perim:
			if visited_all.has(seed_tid):
				continue
			var seed_hit := _find_intact_network_conduit_at(nt, seed_tid, cids)
			if seed_hit.is_empty():
				continue
			# 按同向不越界 BFS 切分出一条完整走廊连通分量
			var comp_tiles: Dictionary = {seed_tid: 0}
			visited_all[seed_tid] = true
			var comp_explicit_dir := str((seed_hit["cell"] as Dictionary).get("dir", "auto"))
			var q: Array[int] = [seed_tid]
			var min_cm := float(data.get_conduit(str(seed_hit["cid"])).get("cap_mult", 1.0))
			var seed_sep := bool(data.get_conduit(str(seed_hit["cid"])).get("separated", false))
			while not q.is_empty():
				var cur: int = q.pop_front()
				var dist: int = int(comp_tiles[cur])
				if dist >= max_steps:
					continue
				for nb in CubeSphereMapScript.neighbors_4(cur):
					if comp_tiles.has(nb):
						continue
					var nhit := _find_intact_network_conduit_at(nt, nb, cids)
					if nhit.is_empty():
						continue
					var ndir := str((nhit["cell"] as Dictionary).get("dir", "auto"))
					if comp_explicit_dir in ["input", "output"] and ndir in ["input", "output"] and ndir != comp_explicit_dir:
						continue
					if comp_explicit_dir == "auto" and ndir in ["input", "output"]:
						comp_explicit_dir = ndir
					comp_tiles[nb] = dist + 1
					visited_all[nb] = true
					min_cm = minf(min_cm, float(data.get_conduit(str(nhit["cid"])).get("cap_mult", 1.0)))
					q.append(nb)

			# 计算该走廊实际方向（优先显式 dir，否则由接触的单向建筑推断）
			var touched_bids: Array[int] = []
			var touched_map: Dictionary = {}
			var saw_in := false
			var saw_out := false
			for bid in p_buildings:
				if int(bid) == hid:
					continue
				var b: Dictionary = p_buildings[bid]
				var touches := _get_touching_tiles(comp_tiles, b)
				if touches.is_empty():
					continue
				touched_bids.append(int(bid))
				touched_map[int(bid)] = touches
				var bdir := _building_interface_direction(b, nt)
				if bdir == "input":
					saw_in = true
				elif bdir == "output":
					saw_out = true

			var resolved_dir := comp_explicit_dir
			if resolved_dir == "auto":
				if saw_in and not saw_out:
					resolved_dir = "input"
				elif saw_out and not saw_in:
					resolved_dir = "output"
				else:
					resolved_dir = "undecided"

			# 构建可用格集（分离型网络排除阻路残骸格用于 Menger 物理截面宽计算）
			var live_tiles: Dictionary = comp_tiles
			if seed_sep and not wrecked_tiles.is_empty():
				live_tiles = {}
				for t_k in comp_tiles:
					if not wrecked_tiles.has(int(t_k)):
						live_tiles[int(t_k)] = true

			var hub_perim_in_comp: Array[int] = []
			var seen_hp: Dictionary = {}
			for ht in hub_perim:
				if live_tiles.has(ht) and not seen_hp.has(ht):
					seen_hp[ht] = true
					hub_perim_in_comp.append(ht)

			var tile_arr: Array[int] = []
			for tk in comp_tiles:
				tile_arr.append(int(tk))
			corridors.append({
				"dir": resolved_dir,
				"tiles": tile_arr,
				"buildings": touched_bids,
			})

			for bid in touched_bids:
				var b_touches: Array = touched_map[bid]
				var b_live: Array[int] = []
				var seen_bp: Dictionary = {}
				for bt in b_touches:
					if live_tiles.has(int(bt)) and not seen_bp.has(int(bt)):
						seen_bp[int(bt)] = true
						b_live.append(int(bt))
				var phys_w := _compute_corridor_physical_width(hub_perim_in_comp, b_live, live_tiles, comp_tiles, wrecked_tiles.is_empty(), 6)
				var cap := float(hs["interface_cap"]) * float(phys_w) * min_cm
				_add_building_link(bid, nt, hid, -1, phys_w, cap, min_cm, resolved_dir, b_touches.size())
				if not (bid in (hs["connected_buildings"] as Array)):
					(hs["connected_buildings"] as Array).append(bid)

		hs["corridors"] = corridors

	# 3. 严格方案 A：通信网上下行物理隔离、延迟与无线桥接判定
	_recompute_comm_status(p_buildings)


func _add_building_link(p_bid: int, p_net_type: String, p_hub_id: int, p_line_id: int,
		p_phys_w: int, p_cap: float, p_cap_mult: float = 1.0, p_dir: String = "undecided", p_iface_cnt: int = 1) -> void:
	if not building_links.has(p_bid):
		building_links[p_bid] = {}
	var bl: Dictionary = building_links[p_bid]
	if not bl.has(p_net_type):
		bl[p_net_type] = {
			"hub_id": p_hub_id,
			"interfaces": 0,
			"physical_width": 0,
			"cap": 0.0,
			"cap_mult": p_cap_mult,
			"dirs": [],
			"has_input": false,
			"has_output": false,
			"line_ids": [],
		}
	var entry: Dictionary = bl[p_net_type]
	entry["interfaces"] = maxi(int(entry["interfaces"]), p_iface_cnt)
	entry["physical_width"] = maxi(int(entry["physical_width"]), p_phys_w)
	entry["cap"] = maxf(float(entry["cap"]), p_cap)
	entry["cap_mult"] = maxf(float(entry["cap_mult"]), p_cap_mult)
	if not (p_dir in (entry["dirs"] as Array)):
		(entry["dirs"] as Array).append(p_dir)
	if p_dir == "input":
		entry["has_input"] = true
	elif p_dir == "output":
		entry["has_output"] = true
	if p_line_id >= 0 and not (p_line_id in (entry["line_ids"] as Array)):
		(entry["line_ids"] as Array).append(p_line_id)


## Menger 定理节点分裂单位容量最大流：精确计算枢纽外圈到建筑外圈之间的最狭隘物理横截面宽度（格数，上限 p_cap_flow）。
func _compute_corridor_physical_width(p_src_tiles: Array[int], p_dst_tiles: Array[int],
		p_allowed_tiles: Dictionary, p_dist_map: Dictionary = {}, p_no_wrecks: bool = true, p_cap_flow: int = 6) -> int:
	if p_src_tiles.is_empty() or p_dst_tiles.is_empty():
		return 0
	var max_possible := mini(p_cap_flow, mini(p_src_tiles.size(), p_dst_tiles.size()))
	if max_possible <= 0:
		return 0
	# O(1) 快路径：无残骸阻断且已在同连通分量内，单口接触必然精确为 1
	if max_possible == 1 and p_no_wrecks:
		return 1

	var dst_set: Dictionary = {}
	var min_target_dist := 999999
	for dt in p_dst_tiles:
		dst_set[dt] = true
		if p_dist_map.has(dt):
			min_target_dist = mini(min_target_dist, int(p_dist_map[dt]))
	var dist_cutoff := min_target_dist + 24 if min_target_dist < 999999 else 999999

	if max_possible == 1:
		var q1: Array[int] = [p_src_tiles[0]]
		var vis1: Dictionary = {p_src_tiles[0]: true}
		var steps1 := 0
		while not q1.is_empty() and steps1 < 800:
			steps1 += 1
			var cur1: int = q1.pop_front()
			if dst_set.has(cur1):
				return 1
			for nb1 in CubeSphereMapScript.neighbors_4(cur1):
				if not vis1.has(nb1) and p_allowed_tiles.has(nb1) and int(p_dist_map.get(nb1, 0)) <= dist_cutoff:
					vis1[nb1] = true
					q1.append(nb1)
		return 0

	# 节点分裂图（node_in = t * 2, node_out = t * 2 + 1；SOURCE = -1, SINK = -2）
	const SRC := -1
	const SNK := -2
	var used_tile: Dictionary = {}
	var rev_edges: Dictionary = {}
	var src_used: Dictionary = {}
	var snk_used: Dictionary = {}
	var flow := 0

	for _iter in max_possible:
		var parent: Dictionary = {}
		var q: Array[int] = []
		for st in p_src_tiles:
			if not src_used.has(st):
				var nin := st * 2
				if not parent.has(nin):
					parent[nin] = SRC
					q.append(nin)
		var found := false
		var expanded := 0
		while not q.is_empty() and expanded < 800:
			expanded += 1
			var u: int = q.pop_front()
			if u == SNK:
				found = true
				break
			var is_out := (u & 1) == 1
			var tid := u >> 1
			if not is_out:
				if not used_tile.has(tid):
					var nout := tid * 2 + 1
					if not parent.has(nout):
						parent[nout] = u
						q.append(nout)
				for prev_out in rev_edges.get(u, []):
					if not parent.has(prev_out):
						parent[prev_out] = u
						q.append(prev_out)
			else:
				if dst_set.has(tid) and not snk_used.has(tid):
					parent[SNK] = u
					found = true
					break
				for nb in CubeSphereMapScript.neighbors_4(tid):
					if p_allowed_tiles.has(nb) and int(p_dist_map.get(nb, 0)) <= dist_cutoff:
						var nb_in := nb * 2
						if not parent.has(nb_in):
							parent[nb_in] = u
							q.append(nb_in)
				if used_tile.has(tid):
					var nin_back := tid * 2
					if not parent.has(nin_back):
						parent[nin_back] = u
						q.append(nin_back)
		if not found:
			break
		var cur := SNK
		while cur != SRC:
			var p: int = int(parent[cur])
			if cur == SNK:
				snk_used[p >> 1] = true
			elif p == SRC:
				src_used[cur >> 1] = true
			elif (p >> 1) == (cur >> 1):
				if (p & 1) == 0 and (cur & 1) == 1:
					used_tile[p >> 1] = true
				else:
					used_tile.erase(p >> 1)
			else:
				if (p & 1) == 1 and (cur & 1) == 0:
					if not rev_edges.has(cur):
						rev_edges[cur] = []
					(rev_edges[cur] as Array).append(p)
				else:
					if rev_edges.has(p):
						(rev_edges[p] as Array).erase(cur)
			cur = p
		flow += 1
	return flow


func _recompute_comm_status(p_buildings: Dictionary) -> void:
	var cc_id := -1
	for bid in p_buildings:
		if str(p_buildings[bid]["type"]) == "command_center":
			cc_id = int(bid)
			break

	var cc_b: Dictionary = p_buildings.get(cc_id, {})
	var cc_tid := int(cc_b.get("center_tid", 0)) if cc_id >= 0 else 0

	# 1. 构建通信中心连通图（通信交换器 + 无线发射→接收桥接）
	var comm_hub_ids: Array[int] = []
	for hid in hub_states:
		if str(hub_states[hid]["net_type"]) == "comm" and p_buildings.has(hid):
			var hb: Dictionary = p_buildings[hid]
			if not bool(hb.get("damaged", false)) and bool(hb.get("enabled", true)) and not bool(hb.get("under_construction", false)):
				comm_hub_ids.append(int(hid))

	var adj: Dictionary = {}
	for hid in comm_hub_ids:
		adj[hid] = []
	for exid in exchangers:
		var ex: Dictionary = exchangers[exid]
		if str(ex["net_type"]) != "comm":
			continue
		var eb: Dictionary = p_buildings.get(exid, {})
		if eb.is_empty() or bool(eb.get("damaged", false)) or not bool(eb.get("enabled", true)):
			continue
		var ha := int(ex["hub_a"])
		var hb_i := int(ex["hub_b"])
		if adj.has(ha) and adj.has(hb_i):
			(adj[ha] as Array).append(hb_i)
			(adj[hb_i] as Array).append(ha)

	# 分别追踪直通指挥中心的「上行可达通信中心」与「下行可达通信中心」（方案 A 严格上下行物理隔离！）
	var cc_uplink_hubs: Dictionary = {}
	var cc_downlink_hubs: Dictionary = {}
	var wireless_hubs: Dictionary = {}

	if cc_id >= 0:
		for hid in comm_hub_ids:
			var hs_c: Dictionary = hub_states[hid]
			for corr_v in hs_c.get("corridors", []):
				var corr: Dictionary = corr_v
				if cc_id in (corr.get("buildings", []) as Array):
					var cdir := str(corr.get("dir", "undecided"))
					if cdir == "input":
						cc_uplink_hubs[hid] = true
					elif cdir == "output":
						cc_downlink_hubs[hid] = true

	# 通过交换器 + 无线发射/接收传播上行与下行连通性
	_propagate_comm_hubs(cc_uplink_hubs, wireless_hubs, adj, p_buildings, true)
	_propagate_comm_hubs(cc_downlink_hubs, wireless_hubs, adj, p_buildings, false)

	# 2. 为所有通信中心分配局域通信自治群 ID（即使与首都断网，同群内网络中心与监测站仍可互通自动化信号！）
	var local_group_of_hub: Dictionary = {}
	var next_grp := 1
	for hid in comm_hub_ids:
		if local_group_of_hub.has(hid):
			continue
		var gq: Array[int] = [hid]
		local_group_of_hub[hid] = next_grp
		while not gq.is_empty():
			var cur: int = gq.pop_front()
			for nb in adj.get(cur, []):
				if not local_group_of_hub.has(nb):
					local_group_of_hub[nb] = next_grp
					gq.append(nb)
		next_grp += 1

	# 预先缓存各通信中心按中心优先度排序后的接入建筑清单
	var hub_rank_cache: Dictionary = {}
	for hid in comm_hub_ids:
		var hs_r: Dictionary = hub_states[hid]
		var clist: Array = (hs_r.get("connected_buildings", []) as Array).duplicate()
		clist.sort_custom(func(a, b):
			var def_a := int((p_buildings.get(a, {}) as Dictionary).get("priority", 3))
			var def_b := int((p_buildings.get(b, {}) as Dictionary).get("priority", 3))
			var pa := get_hub_building_priority(hid, int(a), def_a)
			var pb := get_hub_building_priority(hid, int(b), def_b)
			if pa != pb:
				return pa < pb
			return int(a) < int(b)
		)
		hub_rank_cache[hid] = clist

	var cable_layer: Dictionary = conduit_cells.get("comm_cable", {})
	disconnected_building_count = 0
	for bid in p_buildings:
		var b: Dictionary = p_buildings[bid]
		var prev_lost := float((comm_status.get(int(bid), {}) as Dictionary).get("comm_lost_hours", 0.0))
		if int(bid) == cc_id:
			comm_status[int(bid)] = {
				"connected": true, "can_read": true, "can_control": true,
				"delay_min": 0, "wireless": false, "hub_id": -1,
				"local_comm_group_id": 0, "comm_lost_hours": 0.0,
			}
			continue

		# 自身为通信中心时，其读写/控制权限直接取决于是否经上行/下行连回指挥中心
		if int(bid) in comm_hub_ids:
			var can_r := cc_uplink_hubs.has(int(bid))
			var can_c := cc_downlink_hubs.has(int(bid))
			var conn := can_r or can_c
			if not conn:
				disconnected_building_count += 1
			var via_w := wireless_hubs.has(int(bid))
			var via_cb := bool(hub_states[int(bid)].get("electric", false)) or _building_touches_layer(b, cable_layer)
			var dmin := -1
			if conn:
				dmin = 0 if (via_w or via_cb) else maxi(1, int(roundf(CubeSphereMapScript.tile_distance_meters(cc_tid, int(b["center_tid"])) / 83.0)))
			comm_status[int(bid)] = {
				"connected": conn, "can_read": can_r, "can_control": can_c,
				"delay_min": dmin, "wireless": via_w, "hub_id": int(bid),
				"local_comm_group_id": int(local_group_of_hub.get(int(bid), -1)),
				"comm_lost_hours": 0.0 if conn else prev_lost,
			}
			continue

		# 与指挥中心物理紧贴的建筑具备直接近距双向通信
		if not cc_b.is_empty() and _buildings_touch_directly(cc_b, b):
			comm_status[int(bid)] = {
				"connected": true, "can_read": true, "can_control": true,
				"delay_min": 0, "wireless": false, "hub_id": -1,
				"local_comm_group_id": 0, "comm_lost_hours": 0.0,
			}
			continue

		var bl: Dictionary = building_links.get(int(bid), {})
		if not bl.has("comm"):
			disconnected_building_count += 1
			comm_status[int(bid)] = {
				"connected": false, "can_read": false, "can_control": false,
				"delay_min": -1, "wireless": false, "hub_id": -1,
				"local_comm_group_id": -1, "comm_lost_hours": prev_lost,
			}
			continue

		var c_link: Dictionary = bl["comm"]
		var hid := int(c_link["hub_id"])
		var hs: Dictionary = hub_states.get(hid, {})
		var grp_id := int(local_group_of_hub.get(hid, -1))
		var cap_buildings := int(roundf(float(hs.get("interface_cap", 24.0))))
		var ranked: Array = hub_rank_cache.get(hid, [])
		var idx := ranked.find(int(bid))
		if idx >= cap_buildings:
			disconnected_building_count += 1
			comm_status[int(bid)] = {
				"connected": false, "can_read": false, "can_control": false,
				"delay_min": -1, "wireless": false, "hub_id": hid,
				"local_comm_group_id": grp_id, "over_cap": true, "comm_lost_hours": prev_lost,
			}
			continue

		# 方案 A 严格上下行校验：上行线 (input) 决定只读回传 can_read，下行线 (output) 决定远程操控 can_control！
		var has_up := bool(c_link.get("has_input", false))
		var has_dn := bool(c_link.get("has_output", false))
		var can_read := has_up and cc_uplink_hubs.has(hid)
		var can_control := has_dn and cc_downlink_hubs.has(hid)
		var is_conn := can_read or can_control
		if not is_conn:
			disconnected_building_count += 1
			comm_status[int(bid)] = {
				"connected": false, "can_read": false, "can_control": false,
				"delay_min": -1, "wireless": false, "hub_id": hid,
				"local_comm_group_id": grp_id, "comm_lost_hours": prev_lost,
			}
			continue

		var via_wireless := wireless_hubs.has(hid)
		var via_cable := bool(hs.get("electric", false)) or _building_touches_layer(b, cable_layer)
		var delay_min := 0
		if not via_wireless and not via_cable:
			var dist_m := CubeSphereMapScript.tile_distance_meters(cc_tid, int(b["center_tid"]))
			delay_min = maxi(1, int(roundf(dist_m / 83.0)))
		comm_status[int(bid)] = {
			"connected": true,
			"can_read": can_read,
			"can_control": can_control,
			"delay_min": delay_min,
			"wireless": via_wireless,
			"hub_id": hid,
			"local_comm_group_id": grp_id,
			"comm_lost_hours": 0.0,
		}


func _propagate_comm_hubs(p_reach: Dictionary, p_wireless: Dictionary, p_adj: Dictionary, p_buildings: Dictionary, _p_is_uplink: bool) -> void:
	var q: Array[int] = []
	for hid in p_reach:
		q.append(int(hid))
	var changed := true
	while changed:
		changed = false
		while not q.is_empty():
			var cur: int = q.pop_front()
			for nb in p_adj.get(cur, []):
				if not p_reach.has(nb):
					p_reach[nb] = true
					q.append(nb)
					changed = true
		var has_cc_tx := false
		for bid in p_buildings:
			var b: Dictionary = p_buildings[bid]
			if str(b["type"]) == "wireless_tx" and not bool(b.get("damaged", false)) and bool(b.get("enabled", true)) and not bool(b.get("under_construction", false)):
				if float(b.get("efficiency", 0.0)) > 0.2:
					var bl: Dictionary = building_links.get(int(bid), {})
					if bl.has("comm") and p_reach.has(int(bl["comm"]["hub_id"])):
						has_cc_tx = true
						break
		if has_cc_tx:
			for bid in p_buildings:
				var b: Dictionary = p_buildings[bid]
				if str(b["type"]) == "wireless_rx" and not bool(b.get("damaged", false)) and bool(b.get("enabled", true)) and not bool(b.get("under_construction", false)):
					if float(b.get("efficiency", 0.0)) > 0.2:
						var bl: Dictionary = building_links.get(int(bid), {})
						if bl.has("comm"):
							var rhid := int(bl["comm"]["hub_id"])
							if p_adj.has(rhid) and not p_reach.has(rhid):
								p_reach[rhid] = true
								p_wireless[rhid] = true
								q.append(rhid)
								changed = true


static func _buildings_touch_directly(p_a: Dictionary, p_b: Dictionary) -> bool:
	if int(p_a["face"]) != int(p_b["face"]):
		return false
	var au0 := int(p_a["u"]); var au1 := au0 + int(p_a["size"])
	var av0 := int(p_a["v"]); var av1 := av0 + int(p_a["size"])
	var bu0 := int(p_b["u"]); var bu1 := bu0 + int(p_b["size"])
	var bv0 := int(p_b["v"]); var bv1 := bv0 + int(p_b["size"])
	var touch_u := (au1 == bu0 or bu1 == au0) and (av0 < bv1 and bv0 < av1)
	var touch_v := (av1 == bv0 or bv1 == av0) and (au0 < bu1 and bu0 < au1)
	return touch_u or touch_v


func is_building_connected(p_bid: int, p_net_type: String) -> bool:
	return building_links.has(p_bid) and (building_links[p_bid] as Dictionary).has(p_net_type)


func has_any_network_contact(p_face: int, p_u: int, p_v: int, p_size: int) -> bool:
	var fake_b := {"face": p_face, "u": p_u, "v": p_v, "size": p_size}
	for cid in conduit_cells:
		if _building_touches_layer(fake_b, conduit_cells[cid]):
			return true
	return false


# ── 探险中心托管探险队（自动出发勘探 1,200m 区块 3×3 矿藏并自动返航） ──

func dispatch_expedition(p_hub_id: int, p_target_block_id: int, p_buildings: Dictionary, p_rover_tier: int = 1) -> Dictionary:
	if not p_buildings.has(p_hub_id):
		return {"ok": false, "reason": "无效的探险中心"}
	var hb: Dictionary = p_buildings[p_hub_id]
	if str(hb["type"]) != "expedition_hub":
		return {"ok": false, "reason": "只有探险中心才能派出探险队"}
	if bool(hb.get("damaged", false)) or not bool(hb.get("enabled", true)) or bool(hb.get("under_construction", false)):
		return {"ok": false, "reason": "探险中心尚未建成或已停运"}
	if p_target_block_id < 0 or p_target_block_id >= CubeSphereMapScript.TOTAL_BLOCKS:
		return {"ok": false, "reason": "无效的目标勘探区块"}
	if map.blk_land_frac[p_target_block_id] < 0.20:
		return {"ok": false, "reason": "目标区块为深海，无法陆地勘探"}
	var def := data.get_building("expedition_hub")
	var max_exp := int(def.get("max_expeditions", 3)) + (int(hb.get("level", 1)) - 1)
	var cur_active := 0
	for ex in expeditions:
		if int(ex["hub_id"]) == p_hub_id and str(ex["state"]) != "lost":
			cur_active += 1
	if cur_active >= max_exp:
		return {"ok": false, "reason": "该探险中心已达并发探险队上限（%d 支）" % max_exp}
	var start_tid := int(hb["center_tid"])
	var target_tid := CubeSphereMapScript.block_center_tid(p_target_block_id)
	var dist_m := maxf(300.0, CubeSphereMapScript.tile_distance_meters(start_tid, target_tid))
	# 步行探险队约 4.5 km/h（越野），勘探车 28 km/h；1 天 = 30 小时
	var spd_kmh := 4.5 if p_rover_tier <= 1 else (28.0 if p_rover_tier == 2 else 55.0)
	var eid := _next_expedition_id
	_next_expedition_id += 1
	expeditions.append({
		"id": eid,
		"hub_id": p_hub_id,
		"start_tid": start_tid,
		"target_tid": target_tid,
		"target_block_id": p_target_block_id,
		"current_tid": start_tid,
		"dist_m": dist_m,
		"travelled_m": 0.0,
		"speed_m_day": spd_kmh * 1000.0 * 30.0 * 0.45,  # 含越野与宿营系数
		"state": "outbound",     # outbound | surveying | returning | lost
		"survey_progress": 0.0,
		"rover_tier": p_rover_tier,
		"dmg_min": -26.0 if p_rover_tier <= 1 else (-58.0 if p_rover_tier == 2 else -95.0),
		"dmg_max": 52.0 if p_rover_tier <= 1 else (92.0 if p_rover_tier == 2 else 145.0),
		"rad_dmg": 10.0 if p_rover_tier <= 1 else (24.0 if p_rover_tier == 2 else 45.0),
		"samples": {},
	})
	return {"ok": true, "expedition_id": eid, "dist_km": dist_m * 0.001}


func _step_expeditions(p_dt_days: float, p_day: float, p_buildings: Dictionary) -> Dictionary:
	var out := {"completed": [], "lost": [], "samples_delivered": {}}
	var keep: Array = []
	for ex in expeditions:
		if str(ex["state"]) == "lost":
			continue
		var hb: Dictionary = p_buildings.get(int(ex["hub_id"]), {})
		var cur_tid := int(ex["current_tid"])
		var t := map.get_tile_temp_c(cur_tid)
		var r := map.get_tile_rad_msv(cur_tid)
		if t < float(ex["dmg_min"]) or t > float(ex["dmg_max"]) or r > float(ex["rad_dmg"]):
			# 途中遭遇极端环境超阈值：人货同灭，未传回的勘探情报与样本一并丢失！
			ex["state"] = "lost"
			out["lost"].append({"id": int(ex["id"]), "block_id": int(ex["target_block_id"]), "temp_c": t, "rad_msv": r})
			continue

		var dist_m := maxf(100.0, float(ex["dist_m"]))
		var step_m := float(ex["speed_m_day"]) * p_dt_days
		var st := str(ex["state"])
		if st == "outbound":
			ex["travelled_m"] = minf(dist_m, float(ex["travelled_m"]) + step_m)
			var u := clampf(float(ex["travelled_m"]) / dist_m, 0.0, 1.0)
			ex["current_tid"] = _lerp_tid(int(ex["start_tid"]), int(ex["target_tid"]), u)
			if u >= 0.999:
				ex["state"] = "surveying"
				ex["survey_progress"] = 0.0
		elif st == "surveying":
			ex["survey_progress"] = float(ex["survey_progress"]) + p_dt_days * 3.0
			if float(ex["survey_progress"]) >= 1.0:
				var tb := int(ex["target_block_id"])
				var lat := map.blk_lat_deg[tb]
				var samples: Dictionary = {"geo_core": 6.0 if not map.is_block_explored(tb) else 3.0}
				# 极地/高纬或严酷偏远深区可额外采集极地深层矿样
				if lat >= 52.0 or absf(map.blk_temp_c[tb] - 18.0) >= 24.0 or int(ex["rover_tier"]) >= 2:
					samples["deep_sample"] = 4.0
				ex["samples"] = samples
				ex["state"] = "returning"
				ex["travelled_m"] = 0.0
		elif st == "returning":
			ex["travelled_m"] = minf(dist_m, float(ex["travelled_m"]) + step_m)
			var u := clampf(float(ex["travelled_m"]) / dist_m, 0.0, 1.0)
			ex["current_tid"] = _lerp_tid(int(ex["target_tid"]), int(ex["start_tid"]), u)
			if u >= 0.999:
				if not hb.is_empty() and not bool(hb.get("damaged", false)):
					var tb := int(ex["target_block_id"])
					map.mark_block_explored(tb, p_day)
					var smp: Dictionary = ex["samples"]
					for k in smp:
						out["samples_delivered"][k] = float(out["samples_delivered"].get(k, 0.0)) + float(smp[k])
					out["completed"].append({"id": int(ex["id"]), "block_id": tb, "samples": smp.duplicate()})
				continue
		keep.append(ex)
	expeditions = keep
	return out


static func _lerp_tid(p_a: int, p_b: int, p_t: float) -> int:
	var ca := CubeSphereMapScript.id_to_tile(p_a)
	var cb := CubeSphereMapScript.id_to_tile(p_b)
	var da := CubeSphereMapScript.tile_to_dir(ca.x, ca.y, ca.z)
	var db := CubeSphereMapScript.tile_to_dir(cb.x, cb.y, cb.z)
	var d := da.lerp(db, clampf(p_t, 0.0, 1.0)).normalized()
	var c := CubeSphereMapScript.dir_to_tile(d)
	return CubeSphereMapScript.tile_id(c.x, c.y, c.z)


# ── 四阶本地自动化预案 API 与评估引擎（挂载于各网络中心） ────────

func set_hub_automation_rules(p_hub_id: int, p_rules: Array, p_stage_unlocked: int) -> Dictionary:
	if not hub_states.has(p_hub_id):
		return {"ok": false, "reason": "无效的网络中心"}
	if p_stage_unlocked <= 0 and not p_rules.is_empty():
		return {"ok": false, "reason": "当前尚未解锁自动化科技（0 阶仅支持供应优先级）"}
	var max_rules := 3 if p_stage_unlocked == 1 else (8 if p_stage_unlocked == 2 else 12)
	var clean: Array = []
	for i in mini(p_rules.size(), max_rules):
		var r: Dictionary = (p_rules[i] as Dictionary).duplicate(true)
		if not r.has("cond1") and r.has("metric"):
			r["cond1"] = {
				"metric": str(r.get("metric", "")),
				"op": str(r.get("op", "<")),
				"value": float(r.get("value", 0.0)),
				"hysteresis": float(r.get("hysteresis", 3.0)),
			}
		if p_stage_unlocked < 2:
			r["logic_op"] = "single"
		clean.append(r)
	hub_states[p_hub_id]["automation_rules"] = clean
	return {"ok": true, "count": clean.size()}


func set_hub_mode(p_hub_id: int, p_mode: String, p_stage_unlocked: int) -> Dictionary:
	if not hub_states.has(p_hub_id):
		return {"ok": false, "reason": "无效的网络中心"}
	if p_stage_unlocked < 3 and p_mode != "normal":
		return {"ok": false, "reason": "需解锁 3 阶自动化（核物理与状态机）方可使用命名模式状态机"}
	if not (p_mode in ["normal", "cold_turtle", "heat_cooling", "blackstart_recover"]):
		return {"ok": false, "reason": "未知模式"}
	hub_states[p_hub_id]["active_mode"] = p_mode
	return {"ok": true}


func evaluate_hub_automation(p_dt_days: float, p_stage_unlocked: int, p_buildings: Dictionary, p_resources: Dictionary) -> Dictionary:
	var directives := {"dehydrate_zones": {}, "emergency_gen_hubs": {}, "triggered_log": []}
	var dt_hours := p_dt_days * 30.0
	# 汇总各局域通信自治群内已安装的本地传感器读数（不依赖连回首都！）
	var group_sensors: Dictionary = {}
	for bid in p_buildings:
		var b: Dictionary = p_buildings[bid]
		if bool(b.get("damaged", false)) or not bool(b.get("enabled", true)) or bool(b.get("under_construction", false)):
			continue
		var cs: Dictionary = comm_status.get(int(bid), {})
		var grp := int(cs.get("local_comm_group_id", -1))
		if grp < 0:
			continue
		if not group_sensors.has(grp):
			group_sensors[grp] = {"has_temp": false, "temp_c": 18.0, "has_rad": false, "rad_msv": 0.4}
		var def := data.get_building(str(b["type"]))
		var blk_id := CubeSphereMapScript.block_id_of_tid(int(b["center_tid"]))
		if bool(def.get("monitors_temp", false)):
			group_sensors[grp]["has_temp"] = true
			group_sensors[grp]["temp_c"] = map.blk_temp_c[blk_id]
		if bool(def.get("monitors_rad", false)):
			group_sensors[grp]["has_rad"] = true
			group_sensors[grp]["rad_msv"] = map.blk_rad_msv[blk_id]

	for hid in hub_states:
		var hs: Dictionary = hub_states[hid]
		var hb: Dictionary = p_buildings.get(hid, {})
		if hb.is_empty() or bool(hb.get("damaged", false)):
			continue
		var cs: Dictionary = comm_status.get(hid, {})
		if bool(cs.get("connected", true)):
			hs["comm_lost_hours"] = 0.0
		else:
			hs["comm_lost_hours"] = float(hs.get("comm_lost_hours", 0.0)) + dt_hours
		if p_stage_unlocked <= 0:
			hs["shed_priority_gte"] = 99
			hs["auto_dehydrate_cmd"] = ""
			continue

		var grp := int(cs.get("local_comm_group_id", -1))
		var sens: Dictionary = group_sensors.get(grp, {"has_temp": false, "temp_c": 18.0, "has_rad": false, "rad_msv": 0.4})
		var shed_prio := 99
		var deh_cmd := ""

		# 第 3 阶：可编程模式状态机自动状态转移（支持无人值守度过极寒并自动黑启动复苏！）
		if p_stage_unlocked >= 3 and bool(sens.get("has_temp", false)):
			var st_mode := str(hs.get("active_mode", "normal"))
			var loc_t := float(sens["temp_c"])
			if st_mode == "normal" and loc_t < -22.0:
				hs["active_mode"] = "cold_turtle"
				hs["auto_last_trigger"] = "状态机自动切入「极寒龟缩」"
			elif st_mode == "normal" and loc_t > 48.0:
				hs["active_mode"] = "heat_cooling"
				hs["auto_last_trigger"] = "状态机自动切入「极热散热优先」"
			elif st_mode == "cold_turtle" and loc_t > 4.0:
				hs["active_mode"] = "blackstart_recover"
				hs["auto_last_trigger"] = "回暖触发「自动黑启动复苏」"
			elif st_mode == "heat_cooling" and loc_t < 34.0:
				hs["active_mode"] = "normal"
			elif st_mode == "blackstart_recover" and loc_t > 6.0 and bool(hs.get("powered", true)):
				hs["active_mode"] = "normal"

			match str(hs.get("active_mode", "normal")):
				"cold_turtle":
					shed_prio = mini(shed_prio, 3)
					deh_cmd = "dehydrate"
					hs["safe_auto_repair"] = true
				"heat_cooling":
					shed_prio = mini(shed_prio, 4)
				"blackstart_recover":
					directives["emergency_gen_hubs"][hid] = true
					deh_cmd = "rehydrate"

		# 1~2 阶：用户配置规则评估（带迟滞防抖区间 + 失联心跳 + 局域跨中心联动）
		var rules: Array = hs.get("automation_rules", [])
		for r in rules:
			var cond1 := _eval_auto_cond(r.get("cond1", {}), hs, sens, p_resources, p_stage_unlocked)
			var fired := cond1
			var lop := str(r.get("logic_op", "single"))
			if p_stage_unlocked >= 2 and lop in ["and", "or"]:
				var cond2 := _eval_auto_cond(r.get("cond2", {}), hs, sens, p_resources, p_stage_unlocked)
				fired = (cond1 and cond2) if lop == "and" else (cond1 or cond2)
			# 迟滞防抖：已激活时需跨过回差才退出
			var was_active := bool(r.get("active", false))
			if was_active and not fired:
				var hyst_ok := _eval_auto_cond(r.get("cond1", {}), hs, sens, p_resources, p_stage_unlocked, true)
				if hyst_ok:
					fired = true
			r["active"] = fired
			if not fired:
				continue
			var act := str(r.get("action", ""))
			match act:
				"shed_low_priority":
					shed_prio = mini(shed_prio, int(r.get("param", 3)))
					hs["auto_last_trigger"] = "切负荷(优先级≥%d)" % shed_prio
				"local_dehydrate":
					if p_stage_unlocked >= 2:
						deh_cmd = "dehydrate"
						hs["auto_last_trigger"] = "局域联动自动脱水"
				"local_rehydrate":
					if p_stage_unlocked >= 2:
						deh_cmd = "rehydrate"
						hs["auto_last_trigger"] = "局域联动自动唤醒"
				"start_emergency_gen":
					directives["emergency_gen_hubs"][hid] = true
					hs["auto_last_trigger"] = "触发应急黑启动发电"
				"pause_auto_repair":
					hs["safe_auto_repair"] = true
				"mode_cold_turtle":
					hs["active_mode"] = "cold_turtle"
					shed_prio = mini(shed_prio, 3)
					hs["safe_auto_repair"] = true
					hs["auto_last_trigger"] = "规则触发「极寒龟缩保护」"
				"mode_heat_cooling":
					hs["active_mode"] = "heat_cooling"
					shed_prio = mini(shed_prio, 4)
					hs["auto_last_trigger"] = "规则触发「极热散热优先」"

		hs["shed_priority_gte"] = shed_prio
		hs["auto_dehydrate_cmd"] = deh_cmd
		if not deh_cmd.is_empty() and grp >= 0:
			directives["dehydrate_zones"][grp] = deh_cmd
	return directives


func _eval_auto_cond(p_c: Dictionary, p_hs: Dictionary, p_sens: Dictionary, p_res: Dictionary,
		p_stage: int, p_hysteresis: bool = false) -> bool:
	var metric := str(p_c.get("metric", ""))
	var op := str(p_c.get("op", "<"))
	var thr := float(p_c.get("value", 0.0))
	var hyst := float(p_c.get("hysteresis", 4.0)) if p_hysteresis else 0.0
	var val := 0.0
	match metric:
		"local_temp", "temp_c":
			if not bool(p_sens.get("has_temp", false)):
				return false
			val = float(p_sens["temp_c"])
		"local_rad", "rad_msv":
			if not bool(p_sens.get("has_rad", false)):
				return false
			val = float(p_sens["rad_msv"])
		"power_load_pct":
			val = (float(p_hs.get("demand", 0.0)) / maxf(1.0, float(p_hs.get("supply", 1.0)))) * 100.0
		"fuel_stock":
			val = float(p_res.get("fuel", 0.0))
		"water_stock", "water_m3":
			val = float(p_res.get("water", 0.0))
		"comm_lost_hours":
			if p_stage < 2:
				return false
			val = float(p_hs.get("comm_lost_hours", 0.0))
		_:
			return false
	if op == "<":
		return val < (thr + hyst)
	elif op == ">":
		return val > (thr - hyst)
	return false


# ── 每步运行：线网环境损坏、移动小建筑（含高倍速稳态流率积分）、探险队、水位均衡 ──

func step(p_dt_days: float, p_buildings: Dictionary, p_cc_supply_cfg: Dictionary,
		p_day: float = 0.0, p_high_speed: bool = false, p_resources: Dictionary = {}) -> Dictionary:
	var events := {
		"conduits_damaged": 0, "units_destroyed": 0, "units_repaired": 0,
		"cc_hauled": 0.0, "repair_cost": {}, "expeditions": {},
	}
	wreck_count = 0
	paused_repair_count = 0
	power_blackout_hubs = 0
	block_thermal_c.clear()

	# 1. 一体型线网（管道/电路/有线通信）环境损坏检查；分离型道路本身不受高低温损坏
	var topology_dirty := false
	for cid in data.conduit_order:
		var cdef := data.get_conduit(cid)
		if bool(cdef.get("separated", false)):
			continue
		var layer: Dictionary = conduit_cells[cid]
		for tid in layer:
			var cell: Dictionary = layer[tid]
			if bool(cell["damaged"]):
				continue
			var t := map.get_tile_temp_c(int(tid))
			var r := map.get_tile_rad_msv(int(tid))
			if t < float(cell["dmg_min"]) or t > float(cell["dmg_max"]) or r > float(cell["rad_dmg"]):
				cell["damaged"] = true
				events["conduits_damaged"] += 1
				topology_dirty = true

	if topology_dirty:
		recompute_topology(p_buildings)

	# 2. 更新所有网络中心供需、热力学供暖/排热池与水位压力传导
	_step_hubs_and_exchangers(p_buildings)

	# 3. 推进探险中心派出的托管探险队
	events["expeditions"] = _step_expeditions(p_dt_days, p_day, p_buildings)

	# 4. 推进移动小建筑（低中倍速逐辆运行；超高倍速 >60× 无缝切换等效稳态流率积分！）
	var wrecked_tiles: Dictionary = {}
	for u in moving_units:
		if bool(u["is_wreck"]):
			wreck_count += 1
			wrecked_tiles[int(u["current_tid"])] = true

	if p_high_speed:
		# 超高倍速稳态流率积分：防止 1 帧跨数小时导致单车逐格穿模或卡顿
		for hid in hub_states:
			var hs: Dictionary = hub_states[hid]
			var hb: Dictionary = p_buildings.get(hid, {})
			if hb.is_empty() or bool(hb.get("damaged", false)) or not bool(hb.get("enabled", true)):
				continue
			if bool(hs["electric"]) and not bool(hs["powered"]):
				continue
			var target_rep := _find_repair_target_for_hub(int(hid), hs, p_buildings, wrecked_tiles)
			if not target_rep.is_empty():
				var dt_t := map.get_tile_temp_c(int(target_rep["tid"]))
				var dt_r := map.get_tile_rad_msv(int(target_rep["tid"]))
				if bool(hs["safe_auto_repair"]) and (dt_t < -26.0 or dt_t > 56.0 or dt_r > 12.0):
					paused_repair_count += 1
				elif _consume_repair_materials(hs, p_resources, events["repair_cost"]):
					if int(target_rep.get("bid", -1)) >= 0 and p_buildings.has(int(target_rep["bid"])):
						p_buildings[int(target_rep["bid"])]["damaged"] = false
						events["units_repaired"] += 1
					elif not str(target_rep.get("cid", "")).is_empty():
						conduit_cells[str(target_rep["cid"])][int(target_rep["tid"])]["damaged"] = false
						events["units_repaired"] += 1
						recompute_topology(p_buildings)
		return events

	var next_units: Array = []
	for u in moving_units:
		if bool(u["is_wreck"]):
			next_units.append(u)
			continue
		var path: Array = u["path"]
		if path.is_empty():
			continue
		var cur_tid := int(u["current_tid"])
		var t := map.get_tile_temp_c(cur_tid)
		var r := map.get_tile_rad_msv(cur_tid)
		if t < float(u["dmg_min"]) or t > float(u["dmg_max"]) or r > float(u["rad_dmg"]):
			u["is_wreck"] = true
			u["cargo"] = {}
			u["passengers"] = 0
			wreck_count += 1
			wrecked_tiles[cur_tid] = true
			events["units_destroyed"] += 1
			next_units.append(u)
			continue

		var spd := float(u["speed"]) * p_dt_days
		u["progress"] = float(u["progress"]) + spd
		var arrived := false
		while float(u["progress"]) >= 1.0:
			u["progress"] = float(u["progress"]) - 1.0
			var next_idx := int(u["path_idx"]) + 1
			if next_idx >= path.size():
				arrived = true
				break
			var next_tid := int(path[next_idx])
			if wrecked_tiles.has(next_tid) and str(u["kind"]) != "repair":
				var detour_cids := _conduits_supporting_network(str(u.get("net_type", "material")))
				var detour := _find_road_path(cur_tid, int(path[-1]), wrecked_tiles, 48, detour_cids)
				if detour.size() >= 2:
					u["path"] = detour
					u["path_idx"] = 1
					u["current_tid"] = int(detour[1])
				else:
					u["progress"] = 0.0
					break
			else:
				u["path_idx"] = next_idx
				u["current_tid"] = next_tid
				cur_tid = next_tid
				if str(u["kind"]) == "repair" and wrecked_tiles.has(cur_tid):
					var hs_r: Dictionary = hub_states.get(int(u["hub_id"]), {})
					if hs_r.is_empty() or _consume_repair_materials(hs_r, p_resources, events["repair_cost"]):
						_clear_wreck_at(cur_tid)
						wrecked_tiles.erase(cur_tid)
						events["units_repaired"] += 1
					arrived = true
					break
		if arrived:
			if str(u["kind"]) == "repair":
				var hs_r: Dictionary = hub_states.get(int(u["hub_id"]), {})
				if hs_r.is_empty() or _consume_repair_materials(hs_r, p_resources, events["repair_cost"]):
					var target_bid := int(u.get("target_building_id", -1))
					if target_bid >= 0 and p_buildings.has(target_bid):
						p_buildings[target_bid]["damaged"] = false
						events["units_repaired"] += 1
					var target_cid := str(u.get("target_conduit_id", ""))
					var target_tid := int(u.get("target_tile_id", -1))
					if not target_cid.is_empty() and target_tid >= 0 and conduit_cells.has(target_cid):
						if (conduit_cells[target_cid] as Dictionary).has(target_tid):
							conduit_cells[target_cid][target_tid]["damaged"] = false
							events["units_repaired"] += 1
							recompute_topology(p_buildings)
			elif str(u["kind"]) == "cc_supply":
				events["cc_hauled"] += float(u.get("haul_amount", 0.0))
		else:
			next_units.append(u)
	moving_units = next_units

	# 5. 网络中心周期派出正常运输/通勤/信使小建筑 + 安全阈值自动派修
	_dispatch_hub_units(p_buildings, wrecked_tiles)
	_dispatch_cc_supply(p_buildings, p_cc_supply_cfg)

	return events


func _consume_repair_materials(p_hs: Dictionary, p_resources: Dictionary, p_cost_acc: Dictionary) -> bool:
	var need_stone := 2.0
	var need_steel := 1.0
	var maint: Dictionary = p_hs.get("maint_stock", {})
	if float(maint.get("stone", 0.0)) >= need_stone:
		maint["stone"] = float(maint["stone"]) - need_stone
	elif float(p_resources.get("stone", 0.0)) >= need_stone:
		p_resources["stone"] = float(p_resources["stone"]) - need_stone
	else:
		return false
	if float(maint.get("steel", 0.0)) >= need_steel:
		maint["steel"] = float(maint["steel"]) - need_steel
	elif float(p_resources.get("steel", 0.0)) >= need_steel:
		p_resources["steel"] = float(p_resources["steel"]) - need_steel
	p_cost_acc["stone"] = float(p_cost_acc.get("stone", 0.0)) + need_stone
	p_cost_acc["steel"] = float(p_cost_acc.get("steel", 0.0)) + need_steel
	return true


func _step_hubs_and_exchangers(p_buildings: Dictionary) -> void:
	network_summary.clear()
	for nt in NET_TYPES:
		network_summary[nt] = {"hubs": 0, "supply": 0.0, "demand": 0.0, "connected": 0}

	for hid in hub_states:
		var hs: Dictionary = hub_states[hid]
		var nt := str(hs["net_type"])
		var hb: Dictionary = p_buildings.get(hid, {})
		if hb.is_empty() or bool(hb.get("damaged", false)) or not bool(hb.get("enabled", true)):
			hs["efficiency"] = 0.0
			hs["powered"] = false
			if nt == "power":
				power_blackout_hubs += 1
			continue

		var supply := 0.0
		var demand := 0.0
		var heat_sup := 0.0
		var cool_rej := 0.0
		for bid in hs["connected_buildings"]:
			if not p_buildings.has(bid):
				continue
			var b: Dictionary = p_buildings[bid]
			if bool(b.get("damaged", false)) or not bool(b.get("enabled", true)) or bool(b.get("under_construction", false)):
				continue
			if get_hub_building_priority(hid, int(bid), int(b.get("priority", 3))) >= int(hs.get("shed_priority_gte", 99)):
				continue
			var def := data.get_building(str(b["type"]))
			var eff := float(b.get("efficiency", 1.0))
			match nt:
				"power":
					supply += float(def.get("power_produce_kw", 0.0)) * eff
					demand += float(def.get("power_kw", 0.0))
				"water":
					if bool(def.get("water_injector", false)):
						supply += float(def.get("water_produce_m3", 0.0)) * eff
					demand += float(def.get("water_m3", 0.0))
				"thermal":
					# 热力学调温枢纽：汇聚电热锅炉 + 工厂热电联产废热（制热）；汇总冷却塔排热能力（制冷）
					heat_sup += (float(def.get("thermal_produce_kw", 0.0)) + float(def.get("waste_heat_export", 0.0))) * eff
					cool_rej += float(def.get("cooling_reject_kw", 0.0)) * eff
					supply = heat_sup + cool_rej
					demand += absf(float(b.get("last_thermal_need_kw", 15.0)))
				"material":
					supply += float(hs["interface_cap"]) * 0.5
					demand += 8.0
				"people":
					supply += float(def.get("housing", 0))
					demand += float(def.get("workers", 0))
				"comm":
					supply = float(hs["interface_cap"])
					demand = float((hs["connected_buildings"] as Array).size())

		hs["supply"] = supply
		hs["demand"] = demand
		hs["heat_supply_kw"] = heat_sup
		hs["cool_reject_kw"] = cool_rej
		hs["pressure"] = (demand - supply) / maxf(10.0, supply + demand)
		if nt == "power" and supply < 1.0 and demand > 5.0:
			hs["powered"] = false
			power_blackout_hubs += 1
		else:
			hs["powered"] = true

		network_summary[nt]["hubs"] = int(network_summary[nt]["hubs"]) + 1
		network_summary[nt]["supply"] = float(network_summary[nt]["supply"]) + supply
		network_summary[nt]["demand"] = float(network_summary[nt]["demand"]) + demand
		network_summary[nt]["connected"] = int(network_summary[nt]["connected"]) + (hs["connected_buildings"] as Array).size()

	# 跨网交换器：严格按水位压力传导（从低压/富余单调流向高压/紧缺，支持多跳且零震荡）
	for _iter in 2:
		for exid in exchangers:
			var ex: Dictionary = exchangers[exid]
			var eb: Dictionary = p_buildings.get(exid, {})
			if eb.is_empty() or bool(eb.get("damaged", false)) or not bool(eb.get("enabled", true)):
				ex["last_flow"] = 0.0
				continue
			var ha: Dictionary = hub_states.get(int(ex["hub_a"]), {})
			var hb: Dictionary = hub_states.get(int(ex["hub_b"]), {})
			if ha.is_empty() or hb.is_empty():
				continue
			var pa := float(ha["pressure"])
			var pb := float(hb["pressure"])
			var diff := pb - pa
			if absf(diff) < 0.02:
				ex["last_flow"] = 0.0
				continue
			var flow := clampf(absf(diff) * float(ex["cap"]), 0.0, float(ex["cap"]))
			if diff > 0.0:
				ha["supply"] = maxf(0.0, float(ha["supply"]) - flow)
				hb["supply"] = float(hb["supply"]) + flow
				ex["last_flow"] = flow
			else:
				hb["supply"] = maxf(0.0, float(hb["supply"]) - flow)
				ha["supply"] = float(ha["supply"]) + flow
				ex["last_flow"] = -flow
			ha["pressure"] = (float(ha["demand"]) - float(ha["supply"])) / maxf(10.0, float(ha["supply"]) + float(ha["demand"]))
			hb["pressure"] = (float(hb["demand"]) - float(hb["supply"])) / maxf(10.0, float(hb["supply"]) + float(hb["demand"]))


func _dispatch_hub_units(p_buildings: Dictionary, p_wrecked_tiles: Dictionary) -> void:
	for hid in hub_states:
		var hs: Dictionary = hub_states[hid]
		var hb: Dictionary = p_buildings.get(hid, {})
		if hb.is_empty() or bool(hb.get("damaged", false)) or not bool(hb.get("enabled", true)):
			continue
		if bool(hs["electric"]) and not bool(hs["powered"]):
			continue  # 电力化网络断电即停摆，绝不人力降级！
		var nt := str(hs["net_type"])
		var start_tid := int(hb["center_tid"])
		var lvl := int(hs["level"])
		var unit_dmg_min := -26.0 - float(lvl - 1) * 18.0 - (14.0 if bool(hs["electric"]) else 0.0)
		var unit_dmg_max := 56.0 + float(lvl - 1) * 20.0 + (16.0 if bool(hs["electric"]) else 0.0)
		var unit_rad_dmg := 12.0 + float(lvl - 1) * 8.0
		var unit_spd := 8.0 + float(lvl - 1) * 6.0 + (8.0 if bool(hs["electric"]) else 0.0)

		# 1. 自动派修（带安全阈值开关防连环送死堵路！）
		var active_rep := _count_hub_units(hid, "repair")
		if active_rep < int(hs["max_repair_units"]):
			var target := _find_repair_target_for_hub(hid, hs, p_buildings, p_wrecked_tiles)
			if not target.is_empty():
				var target_tid := int(target["tid"])
				var tt := map.get_tile_temp_c(target_tid)
				var tr := map.get_tile_rad_msv(target_tid)
				var unsafe := tt < unit_dmg_min or tt > unit_dmg_max or tr > unit_rad_dmg
				if unsafe and bool(hs["safe_auto_repair"]):
					paused_repair_count += 1
				else:
					var pref_cid := data.get_conduit_for_network(nt)
					var r_start := _snap_tid_outside_building(start_tid, target_tid, p_buildings, pref_cid)
					var r_goal := _snap_tid_outside_building(target_tid, r_start, p_buildings, pref_cid)
					var rpath := _build_tile_path(r_start, r_goal, int(hs["radius"]) + 8) if (r_start >= 0 and r_goal >= 0) else ([] as Array[int])
					if rpath.size() >= 2:
						moving_units.append({
							"id": _next_unit_id,
							"kind": "repair",
							"net_type": nt,
							"hub_id": hid,
							"line_id": -1,
							"path": rpath,
							"path_idx": 0,
							"progress": 0.0,
							"current_tid": int(rpath[0]),
							"speed": unit_spd,
							"dmg_min": unit_dmg_min,
							"dmg_max": unit_dmg_max,
							"rad_dmg": unit_rad_dmg,
							"is_wreck": false,
							"cargo": {},
							"passengers": 2,
							"target_building_id": int(target.get("bid", -1)),
							"target_conduit_id": str(target.get("cid", "")),
							"target_tile_id": target_tid,
						})
						_next_unit_id += 1

		# 2. 派出分离型网络的日常移动小建筑（物质运输 / 通勤送人 / 前期信使）
		if nt in ["material", "people", "comm"]:
			var active_trans := _count_hub_units(hid, nt)
			var conns: Array = hs["connected_buildings"]
			if active_trans < mini(int(hs["max_units"]), maxi(1, conns.size())) and not conns.is_empty():
				var pick_bid := int(conns[(_next_unit_id + hid) % conns.size()])
				if p_buildings.has(pick_bid) and not bool(p_buildings[pick_bid].get("damaged", false)):
					var net_cids := _conduits_supporting_network(nt)
					var path := _find_road_path_buildings(hb, p_buildings[pick_bid], p_wrecked_tiles, int(hs["radius"]) + 10, net_cids)
					if path.size() >= 2:
						var lid := find_line_at_tile(path[0])
						if lid >= 0 and bool(lines[lid]["disabled"]):
							continue  # 线路停用期间发送口禁止发送！
						moving_units.append({
							"id": _next_unit_id,
							"kind": nt,
							"net_type": nt,
							"hub_id": hid,
							"line_id": lid,
							"path": path,
							"path_idx": 0,
							"progress": 0.0,
							"current_tid": int(path[0]),
							"speed": unit_spd,
							"dmg_min": unit_dmg_min,
							"dmg_max": unit_dmg_max,
							"rad_dmg": unit_rad_dmg,
							"is_wreck": false,
							"cargo": {"batch": 1.0},
							"passengers": 4 if nt == "people" else 1,
							"target_building_id": pick_bid,
						})
						_next_unit_id += 1


func _dispatch_cc_supply(p_buildings: Dictionary, p_cfg: Dictionary) -> void:
	var assigned := int(p_cfg.get("assigned", 0))
	if assigned <= 0 or not bool(p_cfg.get("dispatch", true)):
		return
	var cc_id := int(p_cfg.get("cc_id", -1))
	if cc_id < 0 or not p_buildings.has(cc_id):
		return
	for u in moving_units:
		if str(u["kind"]) == "cc_supply" and not bool(u["is_wreck"]):
			return
	var cc: Dictionary = p_buildings[cc_id]
	var cc_tid := int(cc["center_tid"])
	var cc_lvl := int(cc.get("level", 1))
	var best_bid := -1
	var best_dist := 9999.0
	for bid in p_buildings:
		if int(bid) == cc_id:
			continue
		var b: Dictionary = p_buildings[bid]
		if bool(b.get("damaged", false)):
			continue
		var bt := str(b["type"])
		if bt in ["farm", "water_pump", "rain_collector", "ice_melter", "hub_material"]:
			var d := CubeSphereMapScript.tile_distance_approx(cc_tid, int(b["center_tid"]))
			if d < best_dist:
				best_dist = d
				best_bid = int(bid)
	if best_bid < 0:
		return
	var dest_tid := int(p_buildings[best_bid]["center_tid"])
	var cc_start := _snap_tid_outside_building(cc_tid, dest_tid, p_buildings, "mat_path")
	var cc_goal := _snap_tid_outside_building(dest_tid, cc_start, p_buildings, "mat_path")
	var path := _build_tile_path(cc_start, cc_goal, 40) if (cc_start >= 0 and cc_goal >= 0) else ([] as Array[int])
	if path.size() < 2:
		return
	var on_road := has_any_conduit_at_tile(path[1])
	# 有路移速明显快于无路地形；带指挥中心级高防护；人数越多搬运越多
	moving_units.append({
		"id": _next_unit_id,
		"kind": "cc_supply",
		"net_type": "material",
		"hub_id": cc_id,
		"line_id": -1,
		"path": path,
		"path_idx": 0,
		"progress": 0.0,
		"current_tid": int(path[0]),
		"speed": (11.0 if on_road else 5.5) + float(cc_lvl - 1) * 3.0,
		"dmg_min": -65.0 - float(cc_lvl - 1) * 18.0,
		"dmg_max": 110.0 + float(cc_lvl - 1) * 20.0,
		"rad_dmg": 28.0 + float(cc_lvl - 1) * 10.0,
		"is_wreck": false,
		"cargo": {"supply": float(assigned) * 3.5},
		"passengers": assigned,
		"haul_amount": float(assigned) * 3.5,
		"target_building_id": best_bid,
	})
	_next_unit_id += 1


## 玩家手动强制派修（无视安全阈值开关）。
func manual_dispatch_repair(p_hub_id: int, p_target_bid: int, p_buildings: Dictionary) -> Dictionary:
	if not hub_states.has(p_hub_id) or not p_buildings.has(p_hub_id) or not p_buildings.has(p_target_bid):
		return {"ok": false, "reason": "无效的网络中心或目标建筑"}
	var hs: Dictionary = hub_states[p_hub_id]
	var pref_cid := data.get_conduit_for_network(str(hs["net_type"]))
	var start_tid := _snap_tid_outside_building(int(p_buildings[p_hub_id]["center_tid"]), int(p_buildings[p_target_bid]["center_tid"]), p_buildings, pref_cid)
	var dest_tid := _snap_tid_outside_building(int(p_buildings[p_target_bid]["center_tid"]), start_tid, p_buildings, pref_cid)
	var path := _build_tile_path(start_tid, dest_tid, int(hs["radius"]) + 14) if (start_tid >= 0 and dest_tid >= 0) else ([] as Array[int])
	if path.size() < 2:
		return {"ok": false, "reason": "无法规划维修路径"}
	var lvl := int(hs["level"])
	moving_units.append({
		"id": _next_unit_id,
		"kind": "repair",
		"net_type": str(hs["net_type"]),
		"hub_id": p_hub_id,
		"line_id": -1,
		"path": path,
		"path_idx": 0,
		"progress": 0.0,
		"current_tid": int(path[0]),
		"speed": 10.0 + float(lvl - 1) * 6.0,
		"dmg_min": -26.0 - float(lvl - 1) * 18.0,
		"dmg_max": 56.0 + float(lvl - 1) * 20.0,
		"rad_dmg": 12.0 + float(lvl - 1) * 8.0,
		"is_wreck": false,
		"cargo": {},
		"passengers": 2,
		"target_building_id": p_target_bid,
		"target_conduit_id": "",
		"target_tile_id": dest_tid,
	})
	_next_unit_id += 1
	return {"ok": true}


func compute_commute_efficiency(p_building: Dictionary, p_buildings: Dictionary) -> float:
	var bid := int(p_building["id"])
	var bl: Dictionary = building_links.get(bid, {})
	if not bl.has("people"):
		return 0.72  # 尚未接入送人网时仅靠临近步行，效率受限
	var hid := int(bl["people"]["hub_id"])
	var hs: Dictionary = hub_states.get(hid, {})
	var hb: Dictionary = p_buildings.get(hid, {})
	if hb.is_empty():
		return 0.72
	# 1 格 = 1m，严格使用真实物理移速（步行 5 km/h → 升级班车/高速路最高 60 km/h）与 30h 制三班两倒 20h 工时！
	var dist_m := CubeSphereMapScript.tile_distance_meters(int(hb["center_tid"]), int(p_building["center_tid"]))
	var speed_kmh := 5.0 + float(int(hs.get("level", 1)) - 1) * 15.0 + (25.0 if bool(hs.get("electric", false)) else 0.0)
	var commute_hours := (dist_m * 2.0) / maxf(1000.0, speed_kmh * 1000.0)
	return clampf((20.0 - commute_hours) / 20.0, 0.15, 1.0)


func get_supply_ratio(p_bid: int, p_net_type: String) -> float:
	var bl: Dictionary = building_links.get(p_bid, {})
	if not bl.has(p_net_type):
		return 0.0
	var hid := int(bl[p_net_type]["hub_id"])
	var hs: Dictionary = hub_states.get(hid, {})
	if hs.is_empty() or not bool(hs.get("powered", true)):
		return 0.0
	var sup := float(hs.get("supply", 0.0))
	var dem := maxf(1.0, float(hs.get("demand", 1.0)))
	return clampf(sup / dem, 0.0, 1.0)


# ── 内部图搜索与几何辅助 ────────────────────────────────

func _find_repair_target_for_hub(p_hub_id: int, p_hs: Dictionary, p_buildings: Dictionary, p_wrecked_tiles: Dictionary) -> Dictionary:
	var hb: Dictionary = p_buildings[p_hub_id]
	var htid := int(hb["center_tid"])
	var radius := float(p_hs["radius"]) * 1.2
	# 1. 优先清理路网阻路残骸（由近及远）
	var best_tid := -1
	var best_d := radius
	for wtid in p_wrecked_tiles:
		var d := CubeSphereMapScript.tile_distance_approx(htid, int(wtid))
		if d < best_d:
			best_d = d
			best_tid = int(wtid)
	if best_tid >= 0:
		return {"tid": best_tid, "bid": -1, "cid": ""}
	# 2. 修复覆盖区内受损建筑
	for bid in p_hs["connected_buildings"]:
		if p_buildings.has(bid) and bool(p_buildings[bid].get("damaged", false)):
			return {"tid": int(p_buildings[bid]["center_tid"]), "bid": int(bid), "cid": ""}
	# 3. 修复所属一体管网受损格
	for cid in _conduits_supporting_network(str(p_hs["net_type"])):
		var layer: Dictionary = conduit_cells.get(cid, {})
		for tid in layer:
			if bool(layer[tid]["damaged"]):
				if CubeSphereMapScript.tile_distance_approx(htid, int(tid)) <= radius:
					return {"tid": int(tid), "bid": -1, "cid": cid}
	return {}


func _clear_wreck_at(p_tid: int) -> void:
	var kept: Array = []
	var cleared := false
	for u in moving_units:
		if not cleared and bool(u["is_wreck"]) and int(u["current_tid"]) == p_tid:
			cleared = true
			continue
		kept.append(u)
	moving_units = kept


func _count_hub_units(p_hub_id: int, p_kind: String) -> int:
	var c := 0
	for u in moving_units:
		if int(u["hub_id"]) == p_hub_id and str(u["kind"]) == p_kind and not bool(u["is_wreck"]):
			c += 1
	return c


func _conduits_supporting_network(p_net_type: String) -> Array[String]:
	return data.get_conduits_for_network(p_net_type)


func _find_intact_network_conduit_at(p_net_type: String, p_tid: int, p_cids: Array[String]) -> Dictionary:
	for cid in p_cids:
		var layer: Dictionary = conduit_cells.get(cid, {})
		if layer.has(p_tid) and not bool(layer[p_tid]["damaged"]):
			return {"cid": cid, "cell": layer[p_tid]}
	return {}


func _tile_has_any_conduit_in(p_tid: int, p_cids: Array[String]) -> bool:
	for cid in p_cids:
		var layer: Dictionary = conduit_cells.get(cid, {})
		if layer.has(p_tid) and not bool(layer[p_tid]["damaged"]):
			return true
	return false


func _building_perimeter_tiles(p_b: Dictionary) -> Array[int]:
	var f := int(p_b["face"])
	var u0 := int(p_b["u"])
	var v0 := int(p_b["v"])
	var sz := int(p_b["size"])
	var step := maxi(1, sz / 64)
	var out: Array[int] = []
	var du := 0
	while du < sz:
		var top := CubeSphereMapScript.step_neighbor(f, u0 + du, v0, 0, -1)
		out.append(CubeSphereMapScript.tile_id(top.x, top.y, top.z))
		var bot := CubeSphereMapScript.step_neighbor(f, u0 + du, v0 + sz - 1, 0, 1)
		out.append(CubeSphereMapScript.tile_id(bot.x, bot.y, bot.z))
		du += step
	var dv := 0
	while dv < sz:
		var left := CubeSphereMapScript.step_neighbor(f, u0, v0 + dv, -1, 0)
		out.append(CubeSphereMapScript.tile_id(left.x, left.y, left.z))
		var right := CubeSphereMapScript.step_neighbor(f, u0 + sz - 1, v0 + dv, 1, 0)
		out.append(CubeSphereMapScript.tile_id(right.x, right.y, right.z))
		dv += step
	return out


func _get_touching_tiles(p_tile_set: Dictionary, p_b: Dictionary) -> Array[int]:
	var out: Array[int] = []
	for tid in _building_perimeter_tiles(p_b):
		if p_tile_set.has(tid):
			out.append(tid)
	return out


func _tiles_touch_building(p_tile_set: Dictionary, p_b: Dictionary) -> bool:
	for tid in _building_perimeter_tiles(p_b):
		if p_tile_set.has(tid):
			return true
	return false


func _building_touches_layer(p_b: Dictionary, p_layer: Dictionary) -> bool:
	for tid in _building_perimeter_tiles(p_b):
		if p_layer.has(tid):
			return true
	return false


func _snap_tid_outside_building(p_tid: int, p_towards_tid: int, p_buildings: Dictionary, p_conduit_id: String = "") -> int:
	if not tile_occupied_checker.is_valid():
		return p_tid
	var bid := int(tile_occupied_checker.call(p_tid))
	if bid < 0:
		return p_tid
	if not p_buildings.has(bid):
		return -1
	var best_tid := -1
	var best_score := INF
	var pref_layer: Dictionary = conduit_cells.get(p_conduit_id, {})
	for pt in _building_perimeter_tiles(p_buildings[bid]):
		var c := CubeSphereMapScript.id_to_tile(pt)
		if not map.is_buildable_tile(c.x, c.y, c.z):
			continue
		if _is_tile_occupied_by_building(pt):
			continue
		var score := CubeSphereMapScript.tile_distance_approx(pt, p_towards_tid)
		if pref_layer.has(pt):
			score -= 1.5
		if score < best_score:
			best_score = score
			best_tid = pt
	return best_tid


func _build_tile_path(p_start_tid: int, p_goal_tid: int, p_max_steps: int) -> Array[int]:
	if _is_tile_occupied_by_building(p_start_tid) or _is_tile_occupied_by_building(p_goal_tid):
		return []
	if p_start_tid == p_goal_tid:
		return [p_start_tid]
	# 1. 优先尝试无建筑遮挡的极速贪心路径
	var path: Array[int] = [p_start_tid]
	var visited: Dictionary = {p_start_tid: true}
	var cur := p_start_tid
	for _step in p_max_steps:
		if cur == p_goal_tid:
			return path
		var best_nb := -1
		var best_d := INF
		for nb in CubeSphereMapScript.neighbors_4(cur):
			if visited.has(nb):
				continue
			var c := CubeSphereMapScript.id_to_tile(nb)
			if not map.is_buildable_tile(c.x, c.y, c.z):
				continue
			if _is_tile_occupied_by_building(nb):
				continue
			var d := CubeSphereMapScript.tile_distance_approx(nb, p_goal_tid)
			if d < best_d:
				best_d = d
				best_nb = nb
		if best_nb < 0:
			break
		visited[best_nb] = true
		path.append(best_nb)
		cur = best_nb
	if cur == p_goal_tid:
		return path
	# 2. 若贪心被建筑或河山阻挡，改用有界 BFS 自动沿建筑外缘绕行
	var parent: Dictionary = {p_start_tid: -1}
	var depth: Dictionary = {p_start_tid: 0}
	var q: Array[int] = [p_start_tid]
	var max_expansions := mini(maxi(p_max_steps * 24, 600), 6000)
	var expanded := 0
	var reached := false
	while not q.is_empty() and expanded < max_expansions:
		expanded += 1
		var node: int = q.pop_front()
		if node == p_goal_tid:
			reached = true
			break
		var nd := int(depth[node])
		if nd >= p_max_steps:
			continue
		for nb in CubeSphereMapScript.neighbors_4(node):
			if parent.has(nb):
				continue
			var c := CubeSphereMapScript.id_to_tile(nb)
			if not map.is_buildable_tile(c.x, c.y, c.z):
				continue
			if _is_tile_occupied_by_building(nb):
				continue
			parent[nb] = node
			depth[nb] = nd + 1
			q.append(nb)
	if not reached:
		return []
	var rev: Array[int] = []
	var n := p_goal_tid
	while n != -1:
		rev.append(n)
		n = int(parent.get(n, -1))
	rev.reverse()
	return rev


func _find_road_path_buildings(p_src_b: Dictionary, p_dst_b: Dictionary, p_blocked: Dictionary, p_max_steps: int, p_cids: Array[String] = []) -> Array[int]:
	var cids: Array[String] = p_cids if not p_cids.is_empty() else data.get_conduits_for_network("material")
	var goal_set: Dictionary = {}
	for gt in _building_perimeter_tiles(p_dst_b):
		if _tile_has_any_conduit_in(gt, cids) and not p_blocked.has(gt):
			goal_set[gt] = true
	if goal_set.is_empty():
		return []
	var parent: Dictionary = {}
	var q: Array[int] = []
	for st in _building_perimeter_tiles(p_src_b):
		if _tile_has_any_conduit_in(st, cids) and not p_blocked.has(st) and not parent.has(st):
			parent[st] = -1
			q.append(st)
	var steps := 0
	var reached := -1
	while not q.is_empty() and steps < p_max_steps * 10:
		steps += 1
		var cur: int = q.pop_front()
		if goal_set.has(cur):
			reached = cur
			break
		for nb in CubeSphereMapScript.neighbors_4(cur):
			if parent.has(nb) or p_blocked.has(nb) or not _tile_has_any_conduit_in(nb, cids):
				continue
			parent[nb] = cur
			q.append(nb)
	if reached < 0:
		return []
	var rev: Array[int] = []
	var node := reached
	while node != -1:
		rev.append(node)
		node = int(parent.get(node, -1))
	rev.reverse()
	if rev.size() == 1:
		rev.append(int(p_dst_b["center_tid"]))
	return rev


func _find_road_path(p_start_tid: int, p_goal_tid: int, p_blocked: Dictionary, p_max_steps: int, p_cids: Array[String] = []) -> Array[int]:
	var cids: Array[String] = p_cids if not p_cids.is_empty() else data.get_conduits_for_network("material")
	var parent: Dictionary = {p_start_tid: -1}
	var q: Array[int] = [p_start_tid]
	var steps := 0
	var found := false
	while not q.is_empty() and steps < p_max_steps * 8:
		steps += 1
		var cur: int = q.pop_front()
		if cur == p_goal_tid:
			found = true
			break
		for nb in CubeSphereMapScript.neighbors_4(cur):
			if parent.has(nb):
				continue
			if nb != p_goal_tid:
				if p_blocked.has(nb):
					continue
				if not _tile_has_any_conduit_in(nb, cids):
					continue
			parent[nb] = cur
			q.append(nb)
	if not found:
		return []
	var rev: Array[int] = []
	var node := p_goal_tid
	while node != -1:
		rev.append(node)
		node = int(parent.get(node, -1))
	rev.reverse()
	return rev


static func _tile_jitter(p_tid: int, p_amp: float) -> float:
	var h := absi(hash([p_tid, "conduit_jitter"])) % 1001
	return (float(h) / 500.0 - 1.0) * p_amp


# ── 序列化 ─────────────────────────────────────────────

func to_dict() -> Dictionary:
	return {
		"next_line_id": _next_line_id,
		"next_unit_id": _next_unit_id,
		"next_expedition_id": _next_expedition_id,
		"conduit_cells": conduit_cells.duplicate(true),
		"lines": lines.duplicate(true),
		"hub_states": hub_states.duplicate(true),
		"exchangers": exchangers.duplicate(true),
		"moving_units": moving_units.duplicate(true),
		"expeditions": expeditions.duplicate(true),
	}


func from_dict(p_data: Dictionary, p_buildings: Dictionary) -> void:
	_next_line_id = int(p_data.get("next_line_id", 1))
	_next_unit_id = int(p_data.get("next_unit_id", 1))
	_next_expedition_id = int(p_data.get("next_expedition_id", 1))
	conduit_cells.clear()
	for cid in data.conduit_order:
		conduit_cells[cid] = {}
	var raw_c: Dictionary = p_data.get("conduit_cells", {})
	for cid in raw_c:
		if not conduit_cells.has(cid):
			conduit_cells[cid] = {}
		var layer: Dictionary = raw_c[cid]
		for k in layer:
			conduit_cells[cid][int(str(k))] = (layer[k] as Dictionary).duplicate(true)
	lines.clear()
	var raw_l: Dictionary = p_data.get("lines", {})
	for k in raw_l:
		var ln: Dictionary = (raw_l[k] as Dictionary).duplicate(true)
		var tids: Array[int] = []
		for t in ln.get("tiles", []):
			tids.append(int(t))
		ln["tiles"] = tids
		lines[int(str(k))] = ln
	hub_states.clear()
	var raw_h: Dictionary = p_data.get("hub_states", {})
	for k in raw_h:
		var hs_d: Dictionary = (raw_h[k] as Dictionary).duplicate(true)
		var bp_clean: Dictionary = {}
		var raw_bp: Dictionary = hs_d.get("building_priorities", {})
		for bpk in raw_bp:
			bp_clean[int(str(bpk))] = int(raw_bp[bpk])
		hs_d["building_priorities"] = bp_clean
		if not hs_d.has("corridors"):
			hs_d["corridors"] = []
		hub_states[int(str(k))] = hs_d
	exchangers.clear()
	var raw_e: Dictionary = p_data.get("exchangers", {})
	for k in raw_e:
		exchangers[int(str(k))] = (raw_e[k] as Dictionary).duplicate(true)
	moving_units = (p_data.get("moving_units", []) as Array).duplicate(true)
	expeditions = (p_data.get("expeditions", []) as Array).duplicate(true)
	recompute_topology(p_buildings)
