class_name NetworkEngine
extends RefCounted
## v5 六大基础网络与移动小建筑引擎：
## 调温(thermal) / 电(power) / 水(water) / 物质(material) / 送人(people) / 通信(comm)。
## 支持设施属性共用道路、跨网重叠、接触接口、最狭隘瓶颈、自动单向模式、停用排空/强拆、
## 跨网唯一无环交换器（水位压力传导）、无线天线中继、真实移动小建筑、阻路绕行与安全阈值自动派修。

const GameDataScript = preload("res://scripts/sim/game_data.gd")
const CubeSphereMapScript = preload("res://scripts/sim/cube_sphere_map.gd")

const NET_TYPES: Array[String] = ["material", "people", "comm", "water", "power", "thermal"]

var data: GameDataScript
var map: CubeSphereMapScript

# 固定线网小建筑层（允许不同类型线网重叠在同一格）
# conduit_cells[conduit_id][tile_id] = {width, damaged, dmg_min, dmg_max, rad_dmg}
var conduit_cells: Dictionary = {}

# 逻辑线路表（用于接口检视、自动单向确认、瓶颈计算与停用排空/拆除）
# lines[line_id] = {id, net_type, hub_id, conduit_id, tiles, mode, disabled, interfaces, min_width, effective_cap}
var lines: Dictionary = {}
var _next_line_id: int = 1

# 网络中心运行时状态 hub_states[hub_bid] = {net_type, level, radius, interface_cap, safe_auto_repair, electric, powered, load, supply, pressure, connected_buildings}
var hub_states: Dictionary = {}

# 跨网交换器 exchangers[ex_bid] = {id, net_type, hub_a, hub_b, cap, last_flow}
var exchangers: Dictionary = {}

# 移动小建筑列表（含运输、通勤、信使、维修与指挥中心 10 人特殊供应队）
var moving_units: Array = []
var _next_unit_id: int = 1

# 实时统计（供 HUD 与 AlertEngine 使用）
var wreck_count: int = 0
var paused_repair_count: int = 0
var power_blackout_hubs: int = 0
var network_summary: Dictionary = {}

# 建筑级通信延迟缓存 comm_status[bid] = {connected, delay_min, wireless, hub_id}
var comm_status: Dictionary = {}
# 建筑级网络服务汇总 building_links[bid] = {net_type: {hub_id, interfaces, cap, line_ids}}
var building_links: Dictionary = {}
# 区块级调温网补偿 block_thermal_c[block_id] = float (°C)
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
	comm_status.clear()
	building_links.clear()
	block_thermal_c.clear()
	_next_line_id = 1
	_next_unit_id = 1
	wreck_count = 0
	paused_repair_count = 0
	power_blackout_hubs = 0


# ── 网络中心与线网铺设（设施属性共用 + 接触连接） ─────────

func register_hub(p_building: Dictionary) -> void:
	var bid := int(p_building["id"])
	var def := data.get_building(str(p_building["type"]))
	var nt := str(def.get("network_type", "material"))
	hub_states[bid] = {
		"hub_id": bid,
		"net_type": nt,
		"level": int(p_building.get("level", 1)),
		"radius": int(def.get("hub_radius", 24)),
		"interface_cap": float(def.get("interface_cap", 30.0)),
		"max_units": int(def.get("max_units", 6)),
		"max_repair_units": int(def.get("max_repair_units", 2)),
		"safe_auto_repair": true,
		"electric": false,
		"powered": true,
		"efficiency": 1.0,
		"supply": 0.0,
		"demand": 0.0,
		"pressure": 0.0,
		"connected_buildings": [],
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


## 在给定格铺设一段线网设施（支持不同网络重叠，同一格重复铺设同线网可拓宽宽度 1→2→3）。
func place_conduit_tile(p_conduit_id: String, p_tid: int, p_max_width: int = 1) -> Dictionary:
	if not conduit_cells.has(p_conduit_id):
		return {"ok": false, "reason": "未知线网类型"}
	var c := CubeSphereMapScript.id_to_tile(p_tid)
	if not map.is_buildable_tile(c.x, c.y, c.z):
		return {"ok": false, "reason": "只能在陆地平原或高地铺设线网"}
	var layer: Dictionary = conduit_cells[p_conduit_id]
	if layer.has(p_tid):
		var cell: Dictionary = layer[p_tid]
		var w := int(cell["width"])
		if w >= p_max_width:
			return {"ok": false, "reason": "当前科技最高线宽为 %d 格" % p_max_width}
		cell["width"] = w + 1
		return {"ok": true, "widened": true, "width": w + 1}
	var cdef := data.get_conduit(p_conduit_id)
	var jitter := _tile_jitter(p_tid, 2.0)
	layer[p_tid] = {
		"tile_id": p_tid,
		"width": 1,
		"damaged": false,
		"dmg_min": float(cdef.get("dmg_min", -40.0)) + jitter,
		"dmg_max": float(cdef.get("dmg_max", 90.0)) + jitter,
		"rad_dmg": float(cdef.get("rad_dmg", 30.0)),
	}
	return {"ok": true, "widened": false, "width": 1}


## 沿两点最短可建路径自动铺设整条线网并生成逻辑线路（单向模式初始未定，连通即自动确认）。
func lay_line_between(p_net_type: String, p_hub_id: int, p_start_tid: int, p_goal_tid: int,
		p_conduit_id: String, p_buildings: Dictionary, p_max_width: int = 1) -> Dictionary:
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

	var path := _build_tile_path(p_start_tid, p_goal_tid, int(hs["radius"]) + 10)
	if path.is_empty():
		return {"ok": false, "reason": "起终点之间无法铺设连通陆路"}

	var placed_tiles: Array[int] = []
	for tid in path:
		var layer: Dictionary = conduit_cells[p_conduit_id]
		if not layer.has(tid):
			var r := place_conduit_tile(p_conduit_id, tid, p_max_width)
			if r["ok"]:
				placed_tiles.append(tid)
		else:
			placed_tiles.append(tid)

	# 检测该新线路是否试图把“输入线”和“输出线”混连（不同模式禁止相连！）
	var detected_mode := _infer_line_mode(p_net_type, p_hub_id, path, p_buildings)
	if detected_mode == "conflict":
		return {"ok": false, "reason": "禁止连接不同模式（输入/输出）的线路！请为输出与输入分别拉线"}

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


## 除网络中心外，建筑针对具体网络资源的单向接口判定（input = 送回中心，output = 由中心送出）。
func _building_interface_direction(p_building: Dictionary, p_net_type: String) -> String:
	var def := data.get_building(str(p_building["type"]))
	match p_net_type:
		"power":
			return "input" if float(def.get("power_produce_kw", 0.0)) > 0.0 else "output"
		"water":
			if bool(def.get("water_injector", false)):
				return "input"
			return "output"
		"thermal":
			return "input" if float(def.get("thermal_produce_kw", 0.0)) > 0.0 else "output"
		"material":
			var outs: Dictionary = def.get("outputs", {})
			var ins: Dictionary = def.get("inputs", {})
			if not outs.is_empty() and ins.is_empty():
				return "input"
			if not ins.is_empty() and outs.is_empty():
				return "output"
			if str(p_building["type"]) == "command_center" or str(p_building["type"]) == "shelter":
				return "output"
			return "input" if not outs.is_empty() else "output"
		"people":
			if int(def.get("housing", 0)) > 0 or str(p_building["type"]) == "nursery":
				return "input"
			return "output"
		"comm":
			if str(p_building["type"]) == "command_center" or str(def.get("wireless_role", "")) == "tx":
				return "output"  # 下行控制信号源
			return "input"       # 上行状态回传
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


# ── 拓扑重算（接触接口、最狭隘瓶颈、共享道路属性、无线中继） ───

func recompute_topology(p_buildings: Dictionary) -> void:
	building_links.clear()
	comm_status.clear()
	for hid in hub_states:
		(hub_states[hid]["connected_buildings"] as Array).clear()

	# 1. 重算每条逻辑线路的接触接口、自动单向模式与最狭隘瓶颈容量
	for lid in lines:
		var ln: Dictionary = lines[lid]
		var hid := int(ln["hub_id"])
		if not hub_states.has(hid):
			continue
		var hs: Dictionary = hub_states[hid]
		var cid := str(ln["conduit_id"])
		var layer: Dictionary = conduit_cells.get(cid, {})
		var min_w := 99
		var intact := true
		var tile_set: Dictionary = {}
		for tid in ln["tiles"]:
			tile_set[tid] = true
			if layer.has(tid):
				var cell: Dictionary = layer[tid]
				min_w = mini(min_w, int(cell["width"]))
				if bool(cell["damaged"]):
					intact = false
			else:
				min_w = mini(min_w, 1)
		if min_w == 99:
			min_w = 1
		ln["min_width"] = min_w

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
			var dir := _building_interface_direction(b, str(ln["net_type"]))
			if dir == "input":
				saw_in = true
			elif dir == "output":
				saw_out = true
			for tt in touch_tiles:
				ifaces.append({"building_id": int(bid), "tile_id": tt, "direction": dir})

		ln["interfaces"] = ifaces
		if ifaces.is_empty():
			ln["mode"] = "undecided"
		elif saw_in and not saw_out:
			ln["mode"] = "input"
		elif saw_out and not saw_in:
			ln["mode"] = "output"

		var base_cap := float(hs["interface_cap"])
		var trunk_cap := base_cap * float(min_w)
		var iface_cap_sum := base_cap * float(maxi(1, ifaces.size()))
		# 最狭隘瓶颈限制：不拓宽主干线路，末端多接接口也不超过主干容量
		ln["effective_cap"] = minf(trunk_cap, iface_cap_sum) if (intact and not bool(ln["disabled"])) else 0.0

		var nt := str(ln["net_type"])
		for iface in ifaces:
			var bid := int(iface["building_id"])
			_add_building_link(bid, nt, hid, int(lid), float(ln["effective_cap"]))

	# 2. 基于“网络是设施属性”的共享道路直连发现（覆盖半径内沿道路接触建筑即联通）
	var road_layer: Dictionary = conduit_cells.get("road", {})
	for hid in hub_states:
		if not p_buildings.has(hid):
			continue
		var hub_b: Dictionary = p_buildings[hid]
		if bool(hub_b.get("damaged", false)):
			continue
		var hs: Dictionary = hub_states[hid]
		var nt := str(hs["net_type"])
		var cids := _conduits_supporting_network(nt)
		var reachable := _bfs_conduit_tiles(hub_b, cids, int(hs["radius"]))
		for bid in p_buildings:
			if int(bid) == hid:
				continue
			var b: Dictionary = p_buildings[bid]
			var touches := _get_touching_tiles(reachable, b)
			if touches.is_empty():
				continue
			var min_w := _min_width_in_touches(touches, cids)
			var cap := float(hs["interface_cap"]) * float(mini(touches.size(), maxi(1, min_w)))
			_add_building_link(int(bid), nt, hid, -1, cap)
			if not (int(bid) in (hs["connected_buildings"] as Array)):
				(hs["connected_buildings"] as Array).append(int(bid))

	# 3. 通信网延迟与无线发射/接收链路判定
	_recompute_comm_status(p_buildings, road_layer)


func _add_building_link(p_bid: int, p_net_type: String, p_hub_id: int, p_line_id: int, p_cap: float) -> void:
	if not building_links.has(p_bid):
		building_links[p_bid] = {}
	var bl: Dictionary = building_links[p_bid]
	if not bl.has(p_net_type):
		bl[p_net_type] = {"hub_id": p_hub_id, "interfaces": 0, "cap": 0.0, "line_ids": []}
	var entry: Dictionary = bl[p_net_type]
	entry["interfaces"] = int(entry["interfaces"]) + 1
	entry["cap"] = maxf(float(entry["cap"]), p_cap)
	if p_line_id >= 0 and not (p_line_id in (entry["line_ids"] as Array)):
		(entry["line_ids"] as Array).append(p_line_id)


func _recompute_comm_status(p_buildings: Dictionary, _road_layer: Dictionary) -> void:
	var cc_id := -1
	var has_active_tx := false
	for bid in p_buildings:
		var b: Dictionary = p_buildings[bid]
		if str(b["type"]) == "command_center":
			cc_id = int(bid)
		if str(b["type"]) == "wireless_tx" and not bool(b.get("damaged", false)) and bool(b.get("enabled", true)):
			if float(b.get("efficiency", 0.0)) > 0.25:
				has_active_tx = true

	var cc_tid := int(p_buildings[cc_id]["center_tid"]) if cc_id >= 0 else 0
	var rx_hubs: Dictionary = {}
	if has_active_tx:
		for bid in p_buildings:
			var b: Dictionary = p_buildings[bid]
			if str(b["type"]) == "wireless_rx" and not bool(b.get("damaged", false)) and float(b.get("efficiency", 0.0)) > 0.25:
				var bl: Dictionary = building_links.get(int(bid), {})
				if bl.has("comm"):
					rx_hubs[int(bl["comm"]["hub_id"])] = true

	var cable_layer: Dictionary = conduit_cells.get("comm_cable", {})
	for bid in p_buildings:
		var b: Dictionary = p_buildings[bid]
		if int(bid) == cc_id:
			comm_status[int(bid)] = {"connected": true, "delay_min": 0, "wireless": false, "hub_id": -1}
			continue
		var bl: Dictionary = building_links.get(int(bid), {})
		if not bl.has("comm"):
			comm_status[int(bid)] = {"connected": false, "delay_min": -1, "wireless": false, "hub_id": -1}
			continue
		var hid := int(bl["comm"]["hub_id"])
		var hs: Dictionary = hub_states.get(hid, {})
		var cap_buildings := int(roundf(float(hs.get("interface_cap", 16.0))))
		var conn_list: Array = hs.get("connected_buildings", [])
		var idx := conn_list.find(int(bid))
		if idx >= cap_buildings:
			# 超过通信中心“可连接建筑上限”
			comm_status[int(bid)] = {"connected": false, "delay_min": -1, "wireless": false, "hub_id": hid, "over_cap": true}
			continue
		var via_wireless := rx_hubs.has(hid)
		var via_cable := bool(hs.get("electric", false)) or _building_touches_layer(b, cable_layer)
		var delay_min := 0
		if not via_wireless and not via_cable:
			# 前期人工传文件：按真实距离呈现“xxx 分钟前”延迟
			var dist := CubeSphereMapScript.tile_distance_approx(cc_tid, int(b["center_tid"]))
			delay_min = maxi(2, int(roundf(dist * 3.5)))
		comm_status[int(bid)] = {
			"connected": true,
			"delay_min": delay_min,
			"wireless": via_wireless,
			"hub_id": hid,
		}


func is_building_connected(p_bid: int, p_net_type: String) -> bool:
	return building_links.has(p_bid) and (building_links[p_bid] as Dictionary).has(p_net_type)


func has_any_network_contact(p_face: int, p_u: int, p_v: int, p_size: int) -> bool:
	var fake_b := {"face": p_face, "u": p_u, "v": p_v, "size": p_size}
	for cid in conduit_cells:
		if _building_touches_layer(fake_b, conduit_cells[cid]):
			return true
	return false


# ── 每步运行：线网环境损坏、移动小建筑行进、阻路与安全派修、水位均衡 ──

func step(p_dt_days: float, p_buildings: Dictionary, p_cc_supply_cfg: Dictionary) -> Dictionary:
	var events := {"conduits_damaged": 0, "units_destroyed": 0, "units_repaired": 0, "cc_hauled": 0.0}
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

	# 2. 更新所有网络中心供需、调温区块补偿与水位压力传导
	_step_hubs_and_exchangers(p_buildings)

	# 3. 推进移动小建筑（真实在途移动、局部环境损坏、留骸阻路、自动绕行）
	var wrecked_tiles: Dictionary = {}
	for u in moving_units:
		if bool(u["is_wreck"]):
			wreck_count += 1
			wrecked_tiles[int(u["current_tid"])] = true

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
			# 环境超限 → 移动小建筑损坏，人货同灭，残骸留在原地阻路！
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
				# 遇到前车残骸阻路：尝试自动绕路（并行道路/环路）
				var detour := _find_road_path(cur_tid, int(path[-1]), wrecked_tiles, 48)
				if detour.size() >= 2:
					u["path"] = detour
					u["path_idx"] = 1
					u["current_tid"] = int(detour[1])
				else:
					# 单线被堵死，原地等待清障
					u["progress"] = 0.0
					break
			else:
				u["path_idx"] = next_idx
				u["current_tid"] = next_tid
				cur_tid = next_tid
				# 维修小建筑沿路径由近及远优先修复遇到的第一个残骸
				if str(u["kind"]) == "repair" and wrecked_tiles.has(cur_tid):
					_clear_wreck_at(cur_tid)
					wrecked_tiles.erase(cur_tid)
					events["units_repaired"] += 1
					arrived = true
					break
		if arrived:
			if str(u["kind"]) == "repair":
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

	# 4. 网络中心周期派出正常运输/通勤/信使小建筑 + 安全阈值自动派修
	_dispatch_hub_units(p_buildings, wrecked_tiles)
	_dispatch_cc_supply(p_buildings, p_cc_supply_cfg)

	return events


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
		for bid in hs["connected_buildings"]:
			if not p_buildings.has(bid):
				continue
			var b: Dictionary = p_buildings[bid]
			if bool(b.get("damaged", false)) or not bool(b.get("enabled", true)):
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
					supply += float(def.get("thermal_produce_kw", 0.0)) * eff
					demand += 25.0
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
		hs["pressure"] = (demand - supply) / maxf(10.0, supply + demand)
		if nt == "power" and supply < 1.0 and demand > 5.0:
			hs["powered"] = false
			power_blackout_hubs += 1
		else:
			hs["powered"] = true

		# 调温网中心为覆盖区块提供温度调节（保护建筑与管道）
		if nt == "thermal" and supply > 5.0:
			var center_blk := map.get_block_at(int(hb["face"]), int(hb["u"]), int(hb["v"]))
			var b_id := int(center_blk.get("id", 0))
			var cur_t := float(center_blk.get("temp_c", 18.0))
			var delta := clampf((18.0 - cur_t) * clampf(supply / maxf(80.0, demand * 2.0), 0.0, 0.78), -32.0, 32.0)
			block_thermal_c[b_id] = float(block_thermal_c.get(b_id, 0.0)) + delta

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
					var rpath := _build_tile_path(start_tid, target_tid, int(hs["radius"]) + 8)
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
							"current_tid": start_tid,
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
					var path := _find_road_path_buildings(hb, p_buildings[pick_bid], p_wrecked_tiles, int(hs["radius"]) + 10)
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
	var road_layer: Dictionary = conduit_cells.get("road", {})
	var path := _build_tile_path(cc_tid, dest_tid, 40)
	if path.size() < 2:
		return
	var on_road := road_layer.has(path[1])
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
		"current_tid": cc_tid,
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
	var start_tid := int(p_buildings[p_hub_id]["center_tid"])
	var dest_tid := int(p_buildings[p_target_bid]["center_tid"])
	var path := _build_tile_path(start_tid, dest_tid, int(hs["radius"]) + 14)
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
		"current_tid": start_tid,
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
		return 0.65  # 尚未接入送人网时只能依靠临近步勤，效率受限
	var hid := int(bl["people"]["hub_id"])
	var hs: Dictionary = hub_states.get(hid, {})
	var hb: Dictionary = p_buildings.get(hid, {})
	if hb.is_empty():
		return 0.65
	var dist := CubeSphereMapScript.tile_distance_approx(int(hb["center_tid"]), int(p_building["center_tid"]))
	var speed := 8.0 + float(int(hs.get("level", 1)) - 1) * 8.0 + (10.0 if bool(hs.get("electric", false)) else 0.0)
	# 两班倒每班 12 小时，往返通勤耗时直接扣减有效在岗时间
	var commute_hours := (dist * 2.0) / maxf(2.0, speed)
	return clampf((12.0 - commute_hours) / 12.0, 0.15, 1.0)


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
	var cid := data.get_conduit_for_network(str(p_hs["net_type"]))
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
	var out: Array[String] = []
	for cid in data.conduit_order:
		var shared: Array = data.get_conduit(cid).get("shared_networks", [])
		if p_net_type in shared:
			out.append(cid)
	return out


func _bfs_conduit_tiles(p_hub_b: Dictionary, p_cids: Array[String], p_max_steps: int) -> Dictionary:
	var visited: Dictionary = {}
	var q: Array = []
	for tid in _building_perimeter_tiles(p_hub_b):
		if _tile_has_intact_conduit(tid, p_cids):
			visited[tid] = 0
			q.append(tid)
	while not q.is_empty():
		var cur: int = q.pop_front()
		var dist: int = int(visited[cur])
		if dist >= p_max_steps:
			continue
		for nb in CubeSphereMapScript.neighbors_4(cur):
			if not visited.has(nb) and _tile_has_intact_conduit(nb, p_cids):
				visited[nb] = dist + 1
				q.append(nb)
	return visited


func _tile_has_intact_conduit(p_tid: int, p_cids: Array[String]) -> bool:
	for cid in p_cids:
		var layer: Dictionary = conduit_cells.get(cid, {})
		if layer.has(p_tid) and not bool(layer[p_tid]["damaged"]):
			return true
	return false


func _min_width_in_touches(p_touches: Array[int], p_cids: Array[String]) -> int:
	var mw := 99
	for tid in p_touches:
		var best_w := 1
		for cid in p_cids:
			var layer: Dictionary = conduit_cells.get(cid, {})
			if layer.has(tid):
				best_w = maxi(best_w, int(layer[tid]["width"]))
		mw = mini(mw, best_w)
	return 1 if mw == 99 else mw


func _building_perimeter_tiles(p_b: Dictionary) -> Array[int]:
	var f := int(p_b["face"])
	var u0 := int(p_b["u"])
	var v0 := int(p_b["v"])
	var sz := int(p_b["size"])
	var out: Array[int] = []
	for du in sz:
		var top := CubeSphereMapScript.step_neighbor(f, u0 + du, v0, 0, -1)
		out.append(CubeSphereMapScript.tile_id(top.x, top.y, top.z))
		var bot := CubeSphereMapScript.step_neighbor(f, u0 + du, v0 + sz - 1, 0, 1)
		out.append(CubeSphereMapScript.tile_id(bot.x, bot.y, bot.z))
	for dv in sz:
		var left := CubeSphereMapScript.step_neighbor(f, u0, v0 + dv, -1, 0)
		out.append(CubeSphereMapScript.tile_id(left.x, left.y, left.z))
		var right := CubeSphereMapScript.step_neighbor(f, u0 + sz - 1, v0 + dv, 1, 0)
		out.append(CubeSphereMapScript.tile_id(right.x, right.y, right.z))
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


func _build_tile_path(p_start_tid: int, p_goal_tid: int, p_max_steps: int) -> Array[int]:
	# 确定性贪心+防卡顿网格路径（支持跨面，极快）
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
			if nb != p_goal_tid and not map.is_buildable_tile(c.x, c.y, c.z):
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
	return path


func _find_road_path_buildings(p_src_b: Dictionary, p_dst_b: Dictionary, p_blocked: Dictionary, p_max_steps: int) -> Array[int]:
	# 从源建筑外圈已铺设道路出发，沿道路 BFS 寻路至目标建筑外圈接口（自动绕过阻路残骸）
	var road_layer: Dictionary = conduit_cells.get("road", {})
	var goal_set: Dictionary = {}
	for gt in _building_perimeter_tiles(p_dst_b):
		if road_layer.has(gt) and not p_blocked.has(gt):
			goal_set[gt] = true
	if goal_set.is_empty():
		return []
	var parent: Dictionary = {}
	var q: Array[int] = []
	for st in _building_perimeter_tiles(p_src_b):
		if road_layer.has(st) and not p_blocked.has(st) and not parent.has(st):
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
			if parent.has(nb) or p_blocked.has(nb) or not road_layer.has(nb):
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


func _find_road_path(p_start_tid: int, p_goal_tid: int, p_blocked: Dictionary, p_max_steps: int) -> Array[int]:
	# BFS 寻路：仅沿已铺设道路通行，遇到阻路残骸自动绕过！
	var road_layer: Dictionary = conduit_cells.get("road", {})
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
				if not road_layer.has(nb):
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
		"conduit_cells": conduit_cells.duplicate(true),
		"lines": lines.duplicate(true),
		"hub_states": hub_states.duplicate(true),
		"exchangers": exchangers.duplicate(true),
		"moving_units": moving_units.duplicate(true),
	}


func from_dict(p_data: Dictionary, p_buildings: Dictionary) -> void:
	_next_line_id = int(p_data.get("next_line_id", 1))
	_next_unit_id = int(p_data.get("next_unit_id", 1))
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
		hub_states[int(str(k))] = (raw_h[k] as Dictionary).duplicate(true)
	exchangers.clear()
	var raw_e: Dictionary = p_data.get("exchangers", {})
	for k in raw_e:
		exchangers[int(str(k))] = (raw_e[k] as Dictionary).duplicate(true)
	moving_units = (p_data.get("moving_units", []) as Array).duplicate(true)
	recompute_topology(p_buildings)
