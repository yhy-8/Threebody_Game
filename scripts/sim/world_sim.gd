class_name WorldSim
extends RefCounted
## v2.0 核心世界模拟引擎：
## - 稀疏矩形占格索引（O(1) 内存承载 1m×1m ~ 1,000m×1,000m 建筑）；
## - 30h 制自动三班两倒（每组 20h 连续工作含通勤 / 10h 休息，恒定 2/3 在岗）；
## - 真实热力学建筑内部控温（Q_loss = U*(T_in - T_env)，热可电造/废热回收，冷只能由热泵+耗水冷却塔转移）；
## - 蓝图接网真实施工修建 + 34 种精炼硬核装配线 + 实证科研；
## - 断网失联铁律（禁止手动下达任何指令、冻结历史快照）+ 局域通信自治与四阶网络自动化联动；
## - 指挥中心文明水晶（5 留 1 脱水产水、10 名高防护供应员、绝境火种重启）与双结局。

const GameDataScript = preload("res://scripts/sim/game_data.gd")
const CubeSphereMapScript = preload("res://scripts/sim/cube_sphere_map.gd")
const NetworkEngineScript = preload("res://scripts/sim/network_engine.gd")

const FOOD_PER_PERSON_DAY := 1.0
const WATER_PER_PERSON_DAY := 0.06
const PERSON_BUFFER_MAX_DAYS := 3.0
const COMMANDER_DEHYDRATE_WATER_M3 := 0.08
const ARK_TOTAL_PROGRESS := 100.0

var data: GameDataScript
var map: CubeSphereMapScript
var net: NetworkEngineScript

# 资源库存与日净速率（含 34 种六大类资源）
var resources: Dictionary = {}
var net_rates: Dictionary = {}

# 建筑表与稀疏气候块空间索引（彻底告别百万格占格卡顿！）
var buildings: Dictionary = {}
var _block_buildings: Dictionary = {}  # block_id -> Array[int]
var _next_building_id: int = 1
var founded_tid: int = -1
var cc_id: int = -1
var instant_build_mode: bool = false   # 仅开发者模式可用

# 人口统计（无血条、无个体编号；30h 制三班两倒）
var total_people_ever: int = 0
var awake_residents: int = 0
var dehydrated_pop: int = 0
var person_food_buffer_days: float = 3.0
var person_water_buffer_days: float = 3.0
var _pop_growth_acc: float = 0.0
var _dehydrate_acc: float = 0.0
var _rehydrate_acc: float = 0.0
var dehydrate_mode: String = "idle"
var dehydrate_water_reclaimed_m3: float = 0.0

# 指挥中心文明水晶
var cc_awake_commanders: int = 5
var cc_dehydrated_commanders: int = 0
var cc_supply_assigned: int = 4
var cc_supply_dispatch: bool = true
var cc_reserve_food: float = 220.0
var cc_reserve_water: float = 40.0
var cc_reserve_fuel: float = 60.0
var cc_reserve_power_kwh: float = 320.0

# 科技、自动化阶数与卫星网状态
var unlocked_techs: Array[String] = []
var alert_tier: int = 0
var satellite_weather_launched: bool = false
var satellite_comm_launched: bool = false
var satellite_telescope_launched: bool = false

# 终局与统计
var active_engine_thrust: float = 0.0
var active_shield_strength: float = 0.0
var ark_progress: float = 0.0
var civilization_number: int = 184
var reboot_count: int = 0
var victory_type: String = ""
var endless_mode: bool = false
var game_over_reason: String = ""

var food_days_left: float = 30.0
var water_days_left: float = 30.0
var damaged_building_count: int = 0
var under_construction_count: int = 0
var blueprints: Dictionary = {}
var chronicle: Array = []


func setup(p_data: GameDataScript, p_map: CubeSphereMapScript, p_net: NetworkEngineScript) -> void:
	data = p_data
	map = p_map
	net = p_net
	if net != null:
		net.tile_occupied_checker = Callable(self, "find_building_at_tile")
	resources.clear()
	net_rates.clear()
	for rid in data.resource_order:
		resources[rid] = 0.0
		net_rates[rid] = 0.0
	buildings.clear()
	_block_buildings.clear()
	_next_building_id = 1
	founded_tid = -1
	cc_id = -1
	instant_build_mode = false
	total_people_ever = 0
	awake_residents = 0
	dehydrated_pop = 0
	person_food_buffer_days = PERSON_BUFFER_MAX_DAYS
	person_water_buffer_days = PERSON_BUFFER_MAX_DAYS
	_pop_growth_acc = 0.0
	_dehydrate_acc = 0.0
	_rehydrate_acc = 0.0
	dehydrate_mode = "idle"
	dehydrate_water_reclaimed_m3 = 0.0
	cc_awake_commanders = 5
	cc_dehydrated_commanders = 0
	cc_supply_assigned = 4
	cc_supply_dispatch = true
	cc_reserve_food = 220.0
	cc_reserve_water = 40.0
	cc_reserve_fuel = 60.0
	cc_reserve_power_kwh = 320.0
	unlocked_techs.clear()
	alert_tier = 0
	satellite_weather_launched = false
	satellite_comm_launched = false
	satellite_telescope_launched = false
	active_engine_thrust = 0.0
	active_shield_strength = 0.0
	ark_progress = 0.0
	civilization_number = 184
	reboot_count = 0
	victory_type = ""
	endless_mode = false
	game_over_reason = ""
	damaged_building_count = 0
	under_construction_count = 0
	blueprints.clear()
	chronicle.clear()


# ── 基础统计与科技查询 ──────────────────────────────────

func get_current_alive() -> int:
	return awake_residents + dehydrated_pop + cc_awake_commanders + cc_dehydrated_commanders + cc_supply_assigned


func get_housing_capacity() -> int:
	var cap := 0
	for bid in buildings:
		var b: Dictionary = buildings[bid]
		if bool(b["damaged"]) or bool(b.get("under_construction", false)):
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
		if bool(b["damaged"]) or bool(b.get("under_construction", false)):
			continue
		var def := data.get_building(str(b["type"]))
		var v := int(def.get("vault_cap", 0))
		if v > 0:
			cap += int(roundf(float(v) * (1.0 + 0.75 * float(int(b["level"]) - 1))))
	return cap


func get_automation_stage() -> int:
	var st := 0
	for tid in unlocked_techs:
		var td := data.get_tech(tid)
		st = maxi(st, int(td.get("automation_stage", 0)))
	return st


func get_rover_tier() -> int:
	if "nuclear_materials" in unlocked_techs:
		return 3
	if "electrification" in unlocked_techs:
		return 2
	return 1


func is_building_unlocked(p_type_id: String) -> bool:
	var def := data.get_building(p_type_id)
	var req := str(def.get("unlock_tech", ""))
	return req.is_empty() or (req in unlocked_techs)


func is_conduit_unlocked(p_conduit_id: String) -> bool:
	var def := data.get_conduit(p_conduit_id)
	var req := str(def.get("unlock_tech", ""))
	return req.is_empty() or (req in unlocked_techs)


func can_afford(p_cost: Dictionary) -> bool:
	for rid in p_cost:
		if float(resources.get(rid, 0.0)) + 1e-4 < float(p_cost[rid]):
			return false
	return true


func spend(p_cost: Dictionary) -> void:
	for rid in p_cost:
		resources[rid] = maxf(0.0, float(resources.get(rid, 0.0)) - float(p_cost[rid]))


# ── 稀疏矩形空间索引（O(1) 支持 1m×1m ~ 1,000m×1,000m） ──────

func _index_building(p_b: Dictionary) -> void:
	var bid := int(p_b["id"])
	var f := int(p_b["face"])
	var u0 := int(p_b["u"])
	var v0 := int(p_b["v"])
	var sz := int(p_b["size"])
	var bu0 := clampi(u0 / CubeSphereMapScript.BLOCK_SIZE, 0, CubeSphereMapScript.BLOCKS_PER_EDGE - 1)
	var bu1 := clampi((u0 + sz - 1) / CubeSphereMapScript.BLOCK_SIZE, 0, CubeSphereMapScript.BLOCKS_PER_EDGE - 1)
	var bv0 := clampi(v0 / CubeSphereMapScript.BLOCK_SIZE, 0, CubeSphereMapScript.BLOCKS_PER_EDGE - 1)
	var bv1 := clampi((v0 + sz - 1) / CubeSphereMapScript.BLOCK_SIZE, 0, CubeSphereMapScript.BLOCKS_PER_EDGE - 1)
	for bv in range(bv0, bv1 + 1):
		for bu in range(bu0, bu1 + 1):
			var blk := (f * CubeSphereMapScript.BLOCKS_PER_EDGE + bv) * CubeSphereMapScript.BLOCKS_PER_EDGE + bu
			if not _block_buildings.has(blk):
				_block_buildings[blk] = []
			if not (bid in (_block_buildings[blk] as Array)):
				(_block_buildings[blk] as Array).append(bid)


func _unindex_building(p_b: Dictionary) -> void:
	var bid := int(p_b["id"])
	var f := int(p_b["face"])
	var u0 := int(p_b["u"])
	var v0 := int(p_b["v"])
	var sz := int(p_b["size"])
	var bu0 := clampi(u0 / CubeSphereMapScript.BLOCK_SIZE, 0, CubeSphereMapScript.BLOCKS_PER_EDGE - 1)
	var bu1 := clampi((u0 + sz - 1) / CubeSphereMapScript.BLOCK_SIZE, 0, CubeSphereMapScript.BLOCKS_PER_EDGE - 1)
	var bv0 := clampi(v0 / CubeSphereMapScript.BLOCK_SIZE, 0, CubeSphereMapScript.BLOCKS_PER_EDGE - 1)
	var bv1 := clampi((v0 + sz - 1) / CubeSphereMapScript.BLOCK_SIZE, 0, CubeSphereMapScript.BLOCKS_PER_EDGE - 1)
	for bv in range(bv0, bv1 + 1):
		for bu in range(bu0, bu1 + 1):
			var blk := (f * CubeSphereMapScript.BLOCKS_PER_EDGE + bv) * CubeSphereMapScript.BLOCKS_PER_EDGE + bu
			if _block_buildings.has(blk):
				(_block_buildings[blk] as Array).erase(bid)


func is_rect_occupied(p_face: int, p_u: int, p_v: int, p_size: int) -> bool:
	var bu0 := clampi(p_u / CubeSphereMapScript.BLOCK_SIZE, 0, CubeSphereMapScript.BLOCKS_PER_EDGE - 1)
	var bu1 := clampi((p_u + p_size - 1) / CubeSphereMapScript.BLOCK_SIZE, 0, CubeSphereMapScript.BLOCKS_PER_EDGE - 1)
	var bv0 := clampi(p_v / CubeSphereMapScript.BLOCK_SIZE, 0, CubeSphereMapScript.BLOCKS_PER_EDGE - 1)
	var bv1 := clampi((p_v + p_size - 1) / CubeSphereMapScript.BLOCK_SIZE, 0, CubeSphereMapScript.BLOCKS_PER_EDGE - 1)
	for bv in range(bv0, bv1 + 1):
		for bu in range(bu0, bu1 + 1):
			var blk := (p_face * CubeSphereMapScript.BLOCKS_PER_EDGE + bv) * CubeSphereMapScript.BLOCKS_PER_EDGE + bu
			for bid in _block_buildings.get(blk, []):
				var b: Dictionary = buildings[bid]
				if int(b["face"]) != p_face:
					continue
				var bx := int(b["u"])
				var by := int(b["v"])
				var bsz := int(b["size"])
				if p_u < bx + bsz and p_u + p_size > bx and p_v < by + bsz and p_v + p_size > by:
					return true
	return false


func find_building_at_tile(p_tid: int) -> int:
	var c := CubeSphereMapScript.id_to_tile(p_tid)
	var blk := CubeSphereMapScript.block_id_of(c.x, c.y, c.z)
	for bid in _block_buildings.get(blk, []):
		var b: Dictionary = buildings[bid]
		if int(b["face"]) != c.x:
			continue
		var bx := int(b["u"])
		var by := int(b["v"])
		var bsz := int(b["size"])
		if c.y >= bx and c.y < bx + bsz and c.z >= by and c.z < by + bsz:
			return int(bid)
	return -1


# ── 开局冷启动：指挥中心 + 居所 + 物质/送人/通信初始中心 + 共享道路 ──

func found_civilization(p_tid: int) -> Dictionary:
	if founded_tid >= 0:
		return {"ok": false, "reason": "发源地已确立"}
	var c := CubeSphereMapScript.id_to_tile(p_tid)
	if not map.is_rect_buildable(c.x, c.y - 36, c.z - 36, 72):
		return {"ok": false, "reason": "发源地周边需要平坦可建陆地（72m×72m）"}

	founded_tid = p_tid
	map.mark_capital_block(CubeSphereMapScript.block_id_of(c.x, c.y, c.z))

	# 初始物质中心预存开局物资（保障零作弊冷启动畅通）
	resources["food"] = 450.0
	resources["water"] = 240.0
	resources["stone"] = 320.0
	resources["iron_ore"] = 90.0
	resources["copper_ore"] = 45.0
	resources["fuel"] = 95.0
	resources["steel"] = 70.0
	resources["concrete"] = 60.0

	var cc := _create_building("command_center", c.x, c.y - 8, c.z - 8, false)
	cc_id = int(cc["id"])
	var sh := _create_building("shelter", c.x, c.y + 12, c.z - 8, false)
	var hm := _create_building("hub_material", c.x, c.y - 12, c.z + 12, false)
	var hp := _create_building("hub_people", c.x, c.y + 0, c.z + 12, false)
	var hc := _create_building("hub_comm", c.x, c.y + 12, c.z + 12, false)

	# 铺设开局 1 级单网专属通道（不同网络同格叠放，同网输入/输出保持物理间隔零接触！）
	# 1) 物质网 mat_path：输出线 (中心→CC/居所) 沿 v+8，输入线 (原料→中心) 沿 v+10（隔 v+9 零接触）
	for du in range(-10, 21):
		net.place_conduit_tile("mat_path", CubeSphereMapScript.tile_id(c.x, c.y + du, c.z + 8), "output", buildings)
	for dv in range(9, 12):
		net.place_conduit_tile("mat_path", CubeSphereMapScript.tile_id(c.x, c.y - 10, c.z + dv), "output", buildings)
	for dv in range(2, 8):
		net.place_conduit_tile("mat_path", CubeSphereMapScript.tile_id(c.x, c.y + 12, c.z + dv), "output", buildings)
	for du in range(-6, 21):
		net.place_conduit_tile("mat_path", CubeSphereMapScript.tile_id(c.x, c.y + du, c.z + 10), "input", buildings)
	net.place_conduit_tile("mat_path", CubeSphereMapScript.tile_id(c.x, c.y - 6, c.z + 11), "input", buildings)

	# 2) 送人网 ppl_path：输入线 (居所→送人中心) 沿 u+10，输出线 (送人中心→枢纽/东区) 沿南侧 v+20
	for du in range(7, 11):
		net.place_conduit_tile("ppl_path", CubeSphereMapScript.tile_id(c.x, c.y + du, c.z + 11), "input", buildings)
	for dv in range(1, 11):
		net.place_conduit_tile("ppl_path", CubeSphereMapScript.tile_id(c.x, c.y + 10, c.z + dv), "input", buildings)
	net.place_conduit_tile("ppl_path", CubeSphereMapScript.tile_id(c.x, c.y + 11, c.z + 1), "input", buildings)
	for du in range(-12, 23):
		net.place_conduit_tile("ppl_path", CubeSphereMapScript.tile_id(c.x, c.y + du, c.z + 20), "output", buildings)
	for dv in range(9, 20):
		net.place_conduit_tile("ppl_path", CubeSphereMapScript.tile_id(c.x, c.y + 22, c.z + dv), "output", buildings)

	# 3) 通信网 comm_path（严格方案 A 上下行隔离）：
	#    上行线 input (建筑→通信中心→CC) 沿中轴 v+8 (u in [-8..+22])；
	#    下行线 output (CC→通信中心→建筑) 沿南侧 v+20 + 西臂 u-13 + 北侧 v-9（上下行相距 ≥5 格，永不交叉且双双畅通向东延伸！）
	for du in range(-8, 23):
		net.place_conduit_tile("comm_path", CubeSphereMapScript.tile_id(c.x, c.y + du, c.z + 8), "input", buildings)
	for dv in range(9, 12):
		net.place_conduit_tile("comm_path", CubeSphereMapScript.tile_id(c.x, c.y - 6, c.z + dv), "input", buildings)
		net.place_conduit_tile("comm_path", CubeSphereMapScript.tile_id(c.x, c.y + 2, c.z + dv), "input", buildings)
	for dv in range(2, 12):
		if dv != 8:
			net.place_conduit_tile("comm_path", CubeSphereMapScript.tile_id(c.x, c.y + 14, c.z + dv), "input", buildings)

	for du in range(-13, 23):
		net.place_conduit_tile("comm_path", CubeSphereMapScript.tile_id(c.x, c.y + du, c.z + 20), "output", buildings)
		net.place_conduit_tile("comm_path", CubeSphereMapScript.tile_id(c.x, c.y + du, c.z - 9), "output", buildings)
	for dv in range(-8, 20):
		net.place_conduit_tile("comm_path", CubeSphereMapScript.tile_id(c.x, c.y - 13, c.z + dv), "output", buildings)

	awake_residents = 48
	total_people_ever = awake_residents + cc_awake_commanders + cc_supply_assigned
	net.recompute_topology(buildings)
	for bid in buildings:
		_refresh_building_snapshot(buildings[bid], 0.0)
	add_chronicle(0.0, "found", "第 %d 号文明点燃火种" % civilization_number,
		"指挥中心、初始居所与物质/送人/通信三大基础网络中心已直连落成，%d 名先驱者按 30h 三班两倒开启三体求生。" % total_people_ever)
	return {"ok": true, "cc_id": cc_id}


static func _default_priority_for(p_type_id: String, p_def: Dictionary) -> int:
	if p_type_id == "command_center":
		return 0
	if bool(p_def.get("is_hub", false)):
		return 1
	var outs: Dictionary = p_def.get("outputs", {})
	if bool(p_def.get("water_injector", false)) or outs.has("food") \
			or float(p_def.get("power_produce_kw", 0.0)) > 0.0 \
			or float(p_def.get("heat_produce_kw", 0.0)) > 0.0 \
			or float(p_def.get("cooling_reject_kw", 0.0)) > 0.0 \
			or bool(p_def.get("monitors_temp", false)) \
			or bool(p_def.get("monitors_rad", false)) \
			or bool(p_def.get("is_telescope", false)):
		return 2
	var is_sci := false
	for k in outs:
		if str(k).begins_with("sci_"):
			is_sci = true
			break
	if is_sci or bool(p_def.get("is_expedition_hub", false)):
		return 4
	return 3


func _create_building(p_type_id: String, p_face: int, p_u: int, p_v: int, p_under_construction: bool = true) -> Dictionary:
	var def := data.get_building(p_type_id)
	var sz := int(def.get("size", 8))
	var bid := _next_building_id
	_next_building_id += 1
	var center_tid := CubeSphereMapScript.tile_id(p_face, clampi(p_u + sz / 2, 0, CubeSphereMapScript.FACE_SIZE - 1),
		clampi(p_v + sz / 2, 0, CubeSphereMapScript.FACE_SIZE - 1))
	var jitter_amp := float(def.get("threshold_jitter", 2.5))
	var jitter := _building_jitter(bid, jitter_amp)
	var env_t := map.get_tile_temp_c(center_tid)
	var b_days := float(def.get("build_days", 0.5))
	var is_uc := p_under_construction and not instant_build_mode and b_days > 0.001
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
		"priority": _default_priority_for(p_type_id, def),
		"enabled": true,
		"damaged": false,
		"under_construction": is_uc,
		"build_progress": 0.0 if is_uc else 1.0,
		"build_days": b_days,
		"internal_temp_c": clampf(env_t, 8.0, 28.0) if not is_uc else env_t,
		"insulation_u": float(def.get("insulation_u", 3.5)),
		"heat_cap": float(def.get("heat_cap", 65.0)),
		"self_heat_kw": float(def.get("self_heat_kw", 4.0)),
		"target_temp_c": float(def.get("target_temp_c", 20.0)),
		"last_thermal_need_kw": 0.0,
		"last_heat_applied_kw": 0.0,
		"last_cool_applied_kw": 0.0,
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
		"efficiency": 0.0 if is_uc else 1.0,
		"factors": {"a": 1.0, "b": 1.0, "c": 1.0, "d": 1.0, "e": 1.0},
		"assigned_workers": 0,
		"residents": 0,
		"vault_stored": 0,
		"river_adjacent": map.is_rect_adjacent_to_river(p_face, p_u, p_v, sz),
		"deposit_kind": map.get_rect_deposit_kind(p_face, p_u, p_v, sz),
		"internal_stock": {},
		"last_comm_snapshot": {},
	}
	buildings[bid] = b
	_index_building(b)
	if bool(def.get("is_hub", false)):
		net.register_hub(b)
	return b


# ── 断网禁操检查与快照存储 ──────────────────────────────

func _check_comm_control(p_bid: int, p_bypass_comm: bool = false) -> Dictionary:
	if p_bypass_comm or p_bid == cc_id:
		return {"ok": true}
	var cs: Dictionary = net.comm_status.get(p_bid, {"connected": false, "can_read": false, "can_control": false})
	if not bool(cs.get("can_control", false)):
		if bool(cs.get("can_read", false)):
			return {"ok": false, "reason": "仅接入通信上行线（只读）：可实时查看状态，远程操控需另接通信下行线"}
		return {"ok": false, "reason": "通信中断：无法向失联区域下达指令（仅能依靠当地网络中心自动化预案运行）"}
	return {"ok": true}


func _refresh_building_snapshot(p_b: Dictionary, p_day: float) -> void:
	var blk_id := CubeSphereMapScript.block_id_of_tid(int(p_b["center_tid"]))
	p_b["last_comm_snapshot"] = {
		"day": p_day,
		"internal_temp_c": float(p_b.get("internal_temp_c", 18.0)),
		"env_temp_c": map.blk_temp_c[blk_id],
		"rad_msv": map.blk_rad_msv[blk_id],
		"efficiency": float(p_b.get("efficiency", 0.0)),
		"factors": (p_b.get("factors", {}) as Dictionary).duplicate(),
		"enabled": bool(p_b.get("enabled", true)),
		"damaged": bool(p_b.get("damaged", false)),
		"under_construction": bool(p_b.get("under_construction", false)),
		"build_progress": float(p_b.get("build_progress", 1.0)),
		"assigned_workers": int(p_b.get("assigned_workers", 0)),
		"last_heat_applied_kw": float(p_b.get("last_heat_applied_kw", 0.0)),
		"last_cool_applied_kw": float(p_b.get("last_cool_applied_kw", 0.0)),
	}


# ── 建筑放置（蓝图施工）、升级、保温加固、拆除与卫星发射 ─────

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
	var sz := int(def.get("size", 8))
	if not map.is_rect_buildable(p_face, p_u, p_v, sz):
		return {"ok": false, "reason": "占地 %dm×%dm 包含不可建地形（海洋/河道/山脉）" % [sz, sz]}
	if is_rect_occupied(p_face, p_u, p_v, sz):
		return {"ok": false, "reason": "目标区域与已有建筑重叠"}
	if net != null and net.has_any_conduit_in_rect(p_face, p_u, p_v, sz):
		return {"ok": false, "reason": "目标占地与已有道路/管网重叠，建筑与线网不可重叠"}
	if bool(def.get("require_river", false)) and not map.is_rect_adjacent_to_river(p_face, p_u, p_v, sz):
		return {"ok": false, "reason": "必须紧贴河道建造以抽取河水"}
	var req_dep := str(def.get("require_deposit", ""))
	if not req_dep.is_empty():
		var blk_id := CubeSphereMapScript.block_id_of(p_face, p_u + sz / 2, p_v + sz / 2)
		if not map.is_block_explored(blk_id):
			return {"ok": false, "reason": "该 1,200m 区块尚未勘探，请先由探险中心派探险队勘探 3×3 矿藏"}
		var want_k := int(CubeSphereMapScript.DEP_ID_TO_KIND.get(req_dep, CubeSphereMapScript.DEP_NONE))
		if map.get_rect_deposit_kind(p_face, p_u, p_v, sz) != want_k:
			return {"ok": false, "reason": "必须建造在对应矿藏子格上（需 %s）" % str(data.get_resource(req_dep).get("name", req_dep))}
	if not bool(def.get("is_hub", false)) and not bool(def.get("is_exchanger", false)) and not net.has_any_network_contact(p_face, p_u, p_v, sz):
		if not _is_adjacent_to_any_building(p_face, p_u, p_v, sz):
			return {"ok": false, "reason": "蓝图施工开工要求先将道路/管网触手接入施工区"}
	return {"ok": true}


func place_building(p_type_id: String, p_face: int, p_u: int, p_v: int, p_ignore_unlock: bool = false) -> Dictionary:
	var chk := check_placement(p_type_id, p_face, p_u, p_v, p_ignore_unlock)
	if not chk["ok"]:
		return chk
	var def := data.get_building(p_type_id)
	spend(def.get("cost", {}))
	var b := _create_building(p_type_id, p_face, p_u, p_v, true)
	if bool(def.get("is_exchanger", false)):
		_auto_bind_exchanger(b)
	if bool(def.get("reveals_deep_ores", false)):
		map.deep_radar_active = true
	net.recompute_topology(buildings)
	_refresh_building_snapshot(b, 0.0)
	return {"ok": true, "building_id": int(b["id"]), "under_construction": bool(b["under_construction"])}


func _auto_bind_exchanger(p_ex_b: Dictionary) -> void:
	for nt in NetworkEngineScript.NET_TYPES:
		var candidates: Array = []
		for hid in net.hub_states:
			if str(net.hub_states[hid]["net_type"]) == nt and buildings.has(hid):
				var d := CubeSphereMapScript.tile_distance_meters(int(p_ex_b["center_tid"]), int(buildings[hid]["center_tid"]))
				candidates.append({"hid": int(hid), "d": d})
		if candidates.size() >= 2:
			candidates.sort_custom(func(a, b): return float(a["d"]) < float(b["d"]))
			var res := net.register_exchanger(p_ex_b, nt, int(candidates[0]["hid"]), int(candidates[1]["hid"]))
			if res["ok"]:
				return


func upgrade_building(p_bid: int, p_bypass_comm: bool = false) -> Dictionary:
	if not buildings.has(p_bid):
		return {"ok": false, "reason": "建筑不存在"}
	var cchk := _check_comm_control(p_bid, p_bypass_comm)
	if not cchk["ok"]:
		return cchk
	var b: Dictionary = buildings[p_bid]
	if bool(b.get("under_construction", false)):
		return {"ok": false, "reason": "蓝图尚未施工完成"}
	var lvl := int(b["level"])
	if lvl >= 3:
		return {"ok": false, "reason": "已升至最高 3 级"}
	var cost := {"concrete": 18.0 * float(lvl), "steel": 14.0 * float(lvl)}
	if lvl >= 2:
		cost["mech_part"] = 10.0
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
	b["insulation_u"] = maxf(0.45, float(b["insulation_u"]) * 0.78)
	var def := data.get_building(str(b["type"]))
	if bool(def.get("is_hub", false)):
		var elec := "electrification" in unlocked_techs
		net.upgrade_hub(p_bid, lvl + 1, elec)
		net.recompute_topology(buildings)
	return {"ok": true, "level": lvl + 1}


func reinforce_building(p_bid: int, p_bypass_comm: bool = false) -> Dictionary:
	if not buildings.has(p_bid):
		return {"ok": false, "reason": "建筑不存在"}
	var cchk := _check_comm_control(p_bid, p_bypass_comm)
	if not cchk["ok"]:
		return cchk
	var b: Dictionary = buildings[p_bid]
	var r := int(b["reinforced"])
	if r >= 3:
		return {"ok": false, "reason": "保温屏蔽加固已达上限"}
	var cost: Dictionary = {"shield_panel": 6.0 * float(r + 1)} if ("thermodynamics" in unlocked_techs and float(resources.get("shield_panel", 0.0)) >= 6.0 * float(r + 1)) else {"concrete": 14.0 * float(r + 1), "steel": 8.0 * float(r + 1)}
	if not can_afford(cost):
		return {"ok": false, "reason": "加固建材不足（需 %s）" % data.format_cost(cost)}
	spend(cost)
	b["reinforced"] = r + 1
	b["dmg_min"] = float(b["dmg_min"]) - 14.0
	b["dmg_max"] = float(b["dmg_max"]) + 16.0
	b["rad_dmg"] = float(b["rad_dmg"]) + 6.0
	# 保温加固直接降低建筑与室外环境之间的漏热系数 U！
	b["insulation_u"] = maxf(0.35, float(b["insulation_u"]) * 0.72)
	return {"ok": true, "reinforced": r + 1, "insulation_u": float(b["insulation_u"])}


func install_building_buffer(p_bid: int, p_kind: String, p_bypass_comm: bool = false) -> Dictionary:
	if not buildings.has(p_bid):
		return {"ok": false, "reason": "建筑不存在"}
	var cchk := _check_comm_control(p_bid, p_bypass_comm)
	if not cchk["ok"]:
		return cchk
	var b: Dictionary = buildings[p_bid]
	var cost := {"steel": 10.0}
	if not can_afford(cost):
		return {"ok": false, "reason": "加装缓冲舱需要钢材 10t"}
	spend(cost)
	if p_kind == "battery":
		b["battery_level"] = int(b["battery_level"]) + 1
		b["battery_kwh"] = float(b["battery_kwh"]) + 90.0
	else:
		b["tank_level"] = int(b["tank_level"]) + 1
		b["tank_m3"] = float(b["tank_m3"]) + 20.0
	return {"ok": true}


func set_hub_building_priority(p_hub_id: int, p_bid: int, p_priority: int, p_bypass_comm: bool = false) -> Dictionary:
	if not buildings.has(p_hub_id) or not buildings.has(p_bid):
		return {"ok": false, "reason": "网络中心或目标建筑不存在"}
	if int(p_bid) == cc_id:
		return {"ok": false, "reason": "指挥中心锁定全局最高优先级 0"}
	# 优先度由网络中心决定：只需该网络中心连有通信下行线，无需目标工厂具备下行线！
	var cchk := _check_comm_control(p_hub_id, p_bypass_comm)
	if not cchk["ok"]:
		return cchk
	var res := net.set_hub_building_priority(p_hub_id, p_bid, p_priority)
	if res["ok"]:
		net.recompute_topology(buildings)
	return res


func set_building_priority(p_bid: int, p_priority: int, p_bypass_comm: bool = false) -> Dictionary:
	if not buildings.has(p_bid):
		return {"ok": false, "reason": "建筑不存在"}
	if int(p_bid) == cc_id:
		return {"ok": false, "reason": "指挥中心锁定全局最高优先级 0"}
	var cchk := _check_comm_control(p_bid, p_bypass_comm)
	if not cchk["ok"]:
		return cchk
	buildings[p_bid]["priority"] = clampi(p_priority, 1, 5)
	return {"ok": true}


func set_building_enabled(p_bid: int, p_enabled: bool, p_bypass_comm: bool = false) -> Dictionary:
	if not buildings.has(p_bid):
		return {"ok": false, "reason": "建筑不存在"}
	if int(p_bid) == cc_id:
		return {"ok": false, "reason": "指挥中心不可关闭"}
	var cchk := _check_comm_control(p_bid, p_bypass_comm)
	if not cchk["ok"]:
		return cchk
	buildings[p_bid]["enabled"] = p_enabled
	return {"ok": true}


func cancel_blueprint(p_bid: int, p_bypass_comm: bool = false) -> Dictionary:
	if not buildings.has(p_bid):
		return {"ok": false, "reason": "蓝图不存在"}
	var cchk := _check_comm_control(p_bid, p_bypass_comm)
	if not cchk["ok"]:
		return cchk
	var b: Dictionary = buildings[p_bid]
	if not bool(b.get("under_construction", false)):
		return {"ok": false, "reason": "该建筑已施工完成，无法取消蓝图（请使用拆除功能）"}
	var def := data.get_building(str(b["type"]))
	var cost: Dictionary = def.get("cost", {})
	for rid in cost:
		resources[rid] = float(resources.get(rid, 0.0)) + float(cost[rid])
	_unindex_building(b)
	if bool(def.get("is_hub", false)):
		net.unregister_hub(p_bid)
	buildings.erase(p_bid)
	under_construction_count = maxi(0, under_construction_count - 1)
	net.recompute_topology(buildings)
	return {"ok": true, "refunded": cost.duplicate(true)}


func demolish_building(p_bid: int, p_resident_action: String = "transfer", p_bypass_comm: bool = false) -> Dictionary:
	if not buildings.has(p_bid):
		return {"ok": false, "reason": "建筑不存在"}
	var cchk := _check_comm_control(p_bid, p_bypass_comm)
	if not cchk["ok"]:
		return cchk
	var b: Dictionary = buildings[p_bid]
	var def := data.get_building(str(b["type"]))
	if not bool(def.get("demolishable", true)):
		return {"ok": false, "reason": "核心指挥中心不可拆除"}
	var is_housing := int(def.get("housing", 0)) > 0 and not bool(b.get("under_construction", false))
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
					awake_residents -= overflow
					lost_pop = overflow
					add_chronicle(0.0, "chaos", "拆除居所强制驱赶", "因无处安置，强制驱赶导致 %d 名居民流失。" % overflow)
				_:
					return {"ok": false, "reason": "请指定居住建筑拆除处置方式"}

	var cost: Dictionary = def.get("cost", {})
	for rid in cost:
		resources[rid] = float(resources.get(rid, 0.0)) + float(cost[rid]) * 0.5
	_unindex_building(b)
	if bool(def.get("is_hub", false)):
		net.unregister_hub(p_bid)
	buildings.erase(p_bid)
	net.recompute_topology(buildings)
	return {"ok": true, "lost_pop": lost_pop}


## 发射轨道卫星（需已建成并运行的火箭发射场）
func launch_satellite(p_kind: String, p_day: float) -> Dictionary:
	var has_pad := false
	for bid in buildings:
		var b: Dictionary = buildings[bid]
		if str(b["type"]) == "launch_pad" and not bool(b["damaged"]) and bool(b["enabled"]) and not bool(b.get("under_construction", false)):
			has_pad = true
			break
	if not has_pad:
		return {"ok": false, "reason": "需要一座已建成并运行中的「轨道火箭发射场」"}
	var cost := {"super_alloy": 30.0, "compute_chip": 16.0, "fuel": 40.0}
	if not can_afford(cost):
		return {"ok": false, "reason": "发射卫星载荷与燃料不足（需 %s）" % data.format_cost(cost)}
	spend(cost)
	match p_kind:
		"weather":
			satellite_weather_launched = true
			map.satellite_weather_active = true
			add_chronicle(p_day, "milestone", "发射全球遥感气象卫星", "全球 21,600 块 1,200m 气候区块与热力图已全面点亮！")
		"comm":
			satellite_comm_launched = true
			add_chronicle(p_day, "milestone", "发射同步通信中继卫星", "全球轨道通信中继上线，显著提升跨洲抗断网能力。")
		"telescope":
			satellite_telescope_launched = true
			add_chronicle(p_day, "milestone", "发射空间天文望远镜卫星", "摆脱行星自转与昼夜眩光，三体星图与集合预报进入 24h 实时高精度追踪！")
		_:
			return {"ok": false, "reason": "未知卫星类型"}
	return {"ok": true, "kind": p_kind}


# ── 指挥中心 5 留 1 脱水产水、10 人供应队与文明重启 ─────────

func set_commander_dehydrated_count(p_target_dehydrated: int) -> Dictionary:
	var total_cmd := cc_awake_commanders + cc_dehydrated_commanders
	if p_target_dehydrated < 0:
		return {"ok": false, "reason": "脱水人数不可为负"}
	if p_target_dehydrated >= total_cmd or p_target_dehydrated > 4:
		return {"ok": false, "reason": "必须至少保留 1 名清醒指挥员坐镇中枢"}
	var delta := p_target_dehydrated - cc_dehydrated_commanders
	if delta > 0:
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
	var half_food := cc_reserve_food * 0.5
	var half_water := cc_reserve_water * 0.5
	var half_fuel := cc_reserve_fuel * 0.5
	cc_reserve_food -= half_food
	cc_reserve_water -= half_water
	cc_reserve_fuel -= half_fuel
	resources["food"] = float(resources.get("food", 0.0)) + half_food
	resources["water"] = float(resources.get("water", 0.0)) + half_water
	resources["fuel"] = float(resources.get("fuel", 0.0)) + half_fuel
	resources["stone"] = maxf(float(resources.get("stone", 0.0)), 40.0)
	awake_residents += 5
	total_people_ever += 5
	civilization_number += 1
	reboot_count += 1
	add_chronicle(p_day, "era", "第 %d 号文明绝境重启" % civilization_number,
		"指挥中心分割一半储备（口粮 %.0f / 水 %.1f m³），派出 5 名先驱者重建地表文明。" % [half_food, half_water])
	return {"ok": true, "civ_number": civilization_number}


# ── 多维实证科技资源解锁（无时代硬门禁） ─────────────────────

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
		if bool(b["damaged"]) or not bool(b["enabled"]) or bool(b.get("under_construction", false)):
			continue
		var def := data.get_building(str(b["type"]))
		power += float(def.get("forecast_power", 0.0)) * float(b["efficiency"])
	var base := 1.0
	if "optical_astronomy" in unlocked_techs:
		base *= 0.80
	if "wireless_automation" in unlocked_techs:
		base *= 0.65
	return clampf(base / (1.0 + power * 0.50), 0.05, 1.2)


# ── 蓝图保存与复制（3 阶自动化支持连同网络中心模式状态机一并复制） ──

func save_blueprint(p_name: String, p_center_bid: int, p_radius: int = 80) -> Dictionary:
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
			var item := {"type": str(b["type"]), "du": du, "dv": dv}
			if get_automation_stage() >= 3 and net.hub_states.has(int(bid)):
				var hs: Dictionary = net.hub_states[int(bid)]
				item["automation_rules"] = (hs.get("automation_rules", []) as Array).duplicate(true)
				item["active_mode"] = str(hs.get("active_mode", "normal"))
			entries.append(item)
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
			var new_bid := int(res["building_id"])
			if get_automation_stage() >= 3 and e.has("automation_rules") and net.hub_states.has(new_bid):
				net.hub_states[new_bid]["automation_rules"] = (e["automation_rules"] as Array).duplicate(true)
				net.hub_states[new_bid]["active_mode"] = str(e.get("active_mode", "normal"))
	return {"ok": built > 0, "built": built, "reason": "" if built > 0 else "目标区空间或建材不足"}


func _effective_people_priority(p_bid: int) -> int:
	if p_bid == cc_id:
		return 0
	var b: Dictionary = buildings.get(p_bid, {})
	var def_p := int(b.get("priority", 3))
	var bl: Dictionary = net.building_links.get(p_bid, {})
	if bl.has("people"):
		return net.get_hub_building_priority(int(bl["people"]["hub_id"]), p_bid, def_p)
	return def_p


# ── 主模拟步进（三班两倒 + 热力学内控温 + 真实施工 + 真实望远镜 + 自动化） ──

func step(p_dt_days: float, p_day: float, p_sky_climate: Dictionary, p_sky, p_high_speed: bool = false) -> Dictionary:
	var summary := {
		"damaged_now": [],
		"pop_died": 0,
		"game_over": "",
		"victory": "",
		"net_events": {},
		"built_now": [],
	}
	if not game_over_reason.is_empty():
		return summary

	for rid in data.resource_order:
		net_rates[rid] = 0.0

	# 1. 更新网络层、探险队、维修耗材与纯电磁频谱 21,600 块环境
	var net_ev := net.step(p_dt_days, buildings, {
		"cc_id": cc_id,
		"assigned": cc_supply_assigned,
		"dispatch": cc_supply_dispatch,
	}, p_day, p_high_speed, resources)
	summary["net_events"] = net_ev

	# 探险队安全返航：交付岩芯/深层矿样并记录编年史
	var exp_ev: Dictionary = net_ev.get("expeditions", {})
	var deliv: Dictionary = exp_ev.get("samples_delivered", {})
	for rid in deliv:
		resources[rid] = float(resources.get(rid, 0.0)) + float(deliv[rid])
		net_rates[rid] = float(net_rates.get(rid, 0.0)) + float(deliv[rid]) / maxf(0.05, p_dt_days)
	for comp in exp_ev.get("completed", []):
		add_chronicle(p_day, "explore", "探险队安全返航",
			"已完成 1,200m 区块 #%d 勘探并揭示 3×3 矿藏子格，带回样本：%s。" % [int(comp["block_id"]), data.format_cost(comp["samples"])])
	for lost_ex in exp_ev.get("lost", []):
		add_chronicle(p_day, "chaos", "探险队遇险失联",
			"前往区块 #%d 的探险队遭遇极端环境（%.1f°C）人货同灭，未传回情报与岩芯全部丢失。" % [int(lost_ex["block_id"]), float(lost_ex["temp_c"])])

	var em_sources: Array = p_sky.get_star_em_sources(p_sky.get_rotation_deg()) if p_sky != null else []
	map.step_environment(p_dt_days, p_sky_climate, {}, em_sources, active_shield_strength)

	# 2. 评估挂载在各网络中心的四阶本地自动化预案（断网区域照常自主执行！）
	var auto_dir := net.evaluate_hub_automation(p_dt_days, get_automation_stage(), buildings, resources)
	# 若本地自动化触发紧急发电，强制唤醒所属电网内的应急发电机
	for em_hid in auto_dir.get("emergency_gen_hubs", {}):
		var hs_e: Dictionary = net.hub_states.get(int(em_hid), {})
		for b_i in hs_e.get("connected_buildings", []):
			if buildings.has(b_i) and bool(data.get_building(str(buildings[b_i]["type"])).get("black_start", false)):
				buildings[b_i]["enabled"] = true

	# 3. 按送人网络中心调控的优先级分层（0..5）分配三班两倒工人：同优先级人数紧张时按比例分配
	var sorted_bids: Array = buildings.keys()
	sorted_bids.sort_custom(func(a, b): return _effective_people_priority(int(a)) < _effective_people_priority(int(b)))
	var tiers: Dictionary = {}
	for bid in sorted_bids:
		var b: Dictionary = buildings[bid]
		var def := data.get_building(str(b["type"]))
		var req_w := int(def.get("workers", 0))
		if bool(b.get("under_construction", false)):
			req_w = maxi(3, req_w / 2)
		if bool(b["damaged"]) or not bool(b["enabled"]) or req_w <= 0:
			b["assigned_workers"] = 0
			continue
		var pr := _effective_people_priority(int(bid))
		if not tiers.has(pr):
			tiers[pr] = []
		(tiers[pr] as Array).append({"bid": bid, "req": req_w})
	var available_workers := awake_residents
	for pr in 6:
		if not tiers.has(pr):
			continue
		var t_list: Array = tiers[pr]
		var t_need := 0
		for item in t_list:
			t_need += int(item["req"])
		if available_workers >= t_need:
			for item in t_list:
				buildings[item["bid"]]["assigned_workers"] = int(item["req"])
			available_workers -= t_need
		elif available_workers > 0 and t_need > 0:
			var ratio := float(available_workers) / float(t_need)
			var used := 0
			for item in t_list:
				var give := mini(available_workers - used, maxi(1, int(floor(float(int(item["req"])) * ratio))))
				buildings[item["bid"]]["assigned_workers"] = give
				used += give
			available_workers = maxi(0, available_workers - used)
		else:
			for item in t_list:
				buildings[item["bid"]]["assigned_workers"] = 0

	# 4. 逐建筑：蓝图施工推进、真实热力学内部温度 T_in 求解、损坏判定、统一效率公式
	active_engine_thrust = 0.0
	active_shield_strength = 0.0
	damaged_building_count = 0
	under_construction_count = 0
	var total_water_prod_day := 0.0
	var total_water_cons_day := 0.0
	var total_food_prod_day := 0.0
	var total_pop_growth_day := 0.0
	var total_dehyd_cap := 0.0
	var total_rehyd_cap := 0.0
	var topology_dirty := false

	var human_blocks: Dictionary = {}
	var temp_blocks: Dictionary = {}
	var rad_blocks: Dictionary = {}
	var active_telescopes: Array = []
	var compute_power := 0.0

	for bid in sorted_bids:
		var b: Dictionary = buildings[bid]
		var def := data.get_building(str(b["type"]))
		var blk_id := CubeSphereMapScript.block_id_of_tid(int(b["center_tid"]))
		var env_temp := map.blk_temp_c[blk_id]
		var env_rad := map.blk_rad_msv[blk_id]
		var env_vis := map.blk_em_vis[blk_id]
		var ws_str := CubeSphereMapScript.water_state_name(map.blk_water_state[blk_id])
		var wx_str := CubeSphereMapScript.weather_name(map.blk_weather[blk_id])
		var cs: Dictionary = net.comm_status.get(int(bid), {"connected": false, "can_read": false, "can_control": false})
		var is_comm_ok := bool(cs.get("can_read", false)) or int(bid) == cc_id

		# 4a. 蓝图真实施工推进（需物质网 + 送人网触手接触或临近冷启动道路）
		if bool(b.get("under_construction", false)):
			under_construction_count += 1
			var has_mat := net.is_building_connected(int(bid), "material") or net.has_any_network_contact(int(b["face"]), int(b["u"]), int(b["v"]), int(b["size"]))
			var has_ppl := int(b["assigned_workers"]) > 0 or awake_residents > 0
			if has_mat and has_ppl:
				var build_rate := 1.0 / maxf(0.1, float(b.get("build_days", 0.5)))
				b["build_progress"] = minf(1.0, float(b["build_progress"]) + build_rate * p_dt_days)
				if float(b["build_progress"]) >= 1.0:
					b["under_construction"] = false
					b["internal_temp_c"] = clampf(env_temp, 10.0, 28.0)
					summary["built_now"].append(int(bid))
					topology_dirty = true
			b["efficiency"] = 0.0
			if is_comm_ok:
				_refresh_building_snapshot(b, p_day)
			continue

		if bool(b["damaged"]):
			damaged_building_count += 1
			b["efficiency"] = 0.0
			# 损坏建筑内部温度快速滑向室外环境温度
			b["internal_temp_c"] = lerpf(float(b["internal_temp_c"]), env_temp, clampf(p_dt_days * 0.8, 0.05, 0.9))
			if is_comm_ok:
				_refresh_building_snapshot(b, p_day)
			continue

		# 4b. 真实热力学建筑内部温度 T_in 求解：Q_loss = U*(T_in - T_env)，热可制造、冷只能由冷却塔转移！
		var t_in := float(b.get("internal_temp_c", env_temp))
		var u_val := float(b.get("insulation_u", 3.5))
		var h_cap := maxf(15.0, float(b.get("heat_cap", 65.0)))
		var target_t := float(b.get("target_temp_c", 20.0))
		var self_q := float(b.get("self_heat_kw", 4.0)) * (float(b.get("efficiency", 0.5)) if bool(b["enabled"]) else 0.05)
		var q_loss := u_val * (t_in - env_temp)
		var q_thermal_apply := 0.0
		b["last_heat_applied_kw"] = 0.0
		b["last_cool_applied_kw"] = 0.0
		b["last_thermal_need_kw"] = maxf(0.0, absf(q_loss - self_q))

		var bl: Dictionary = net.building_links.get(int(bid), {})
		if bl.has("thermal"):
			var th_hid := int(bl["thermal"]["hub_id"])
			var th_hs: Dictionary = net.hub_states.get(th_hid, {})
			if not th_hs.is_empty() and bool(th_hs.get("powered", true)):
				var conn_n := maxf(1.0, float((th_hs.get("connected_buildings", []) as Array).size()))
				if t_in < target_t - 1.0:
					# 制热供暖（电热锅炉 + 工厂热电联产废热）
					var need_heat := maxf(0.0, (target_t - t_in) * h_cap * 0.35 + q_loss - self_q)
					var share_heat := float(th_hs.get("heat_supply_kw", 0.0)) / maxf(1.0, conn_n * 0.45)
					var got_heat := minf(need_heat, share_heat)
					q_thermal_apply += got_heat
					b["last_heat_applied_kw"] = got_heat
				elif t_in > target_t + 1.0:
					# 制冷排热（热力学不对称：冷只能转移，须由热泵+冷却塔排热，且室外越热 COP 越低！）
					var need_cool := maxf(0.0, (t_in - target_t) * h_cap * 0.35 + self_q - q_loss)
					var cop_eff := clampf(1.15 - maxf(0.0, env_temp - 25.0) * 0.011, 0.22, 1.0)
					var share_cool := (float(th_hs.get("cool_reject_kw", 0.0)) * cop_eff) / maxf(1.0, conn_n * 0.45)
					var got_cool := minf(need_cool, share_cool)
					q_thermal_apply -= got_cool
					b["last_cool_applied_kw"] = got_cool
		elif int(bid) == cc_id:
			# 指挥中心自带微量独立核电/储备保温能力
			var cc_delta := clampf((target_t - t_in) * 0.65, -24.0, 24.0)
			q_thermal_apply += cc_delta * u_val

		var q_net := self_q - q_loss + q_thermal_apply
		t_in = clampf(t_in + (q_net / h_cap) * minf(p_dt_days, 2.5) * 8.5, -180.0, 320.0)
		b["internal_temp_c"] = t_in

		# 4c. 建筑损坏判定（基于建筑内部温度 T_in 与辐射；无血条、同类阈值波动、损坏即人货同灭！）
		if t_in < float(b["dmg_min"]) or t_in > float(b["dmg_max"]) or env_rad > float(b["rad_dmg"]):
			b["damaged"] = true
			b["efficiency"] = 0.0
			b["internal_stock"] = {}
			damaged_building_count += 1
			summary["damaged_now"].append(int(bid))
			if int(bid) == cc_id:
				cc_awake_commanders = 0
				cc_dehydrated_commanders = 0
				cc_supply_assigned = 0
				game_over_reason = "极端天象击穿指挥中心防御极限（内温 %.1f°C / %.1f mSv/h），中枢覆灭，文明终结。" % [t_in, env_rad]
				summary["game_over"] = game_over_reason
				return summary
			var killed := int(b["assigned_workers"])
			if int(def.get("housing", 0)) > 0:
				killed = maxi(killed, mini(awake_residents, int(def["housing"])))
			var actual_kill := mini(awake_residents, killed)
			awake_residents -= actual_kill
			summary["pop_died"] += actual_kill
			if int(def.get("vault_cap", 0)) > 0 and dehydrated_pop > 0:
				var v_loss := mini(dehydrated_pop, int(def["vault_cap"]))
				dehydrated_pop -= v_loss
				summary["pop_died"] += v_loss
			if is_comm_ok:
				_refresh_building_snapshot(b, p_day)
			continue

		# 检查网络中心自动化切负荷指令（优先度由所属网络中心独立调控，断网区域内依然有效！）
		var auto_shed := false
		for nt_k in ["power", "water", "material"]:
			if bl.has(nt_k):
				var h_i := int(bl[nt_k]["hub_id"])
				var hs_i: Dictionary = net.hub_states.get(h_i, {})
				var eff_p := net.get_hub_building_priority(h_i, int(bid), int(b["priority"]))
				if eff_p >= int(hs_i.get("shed_priority_gte", 99)):
					auto_shed = true
					break

		if not bool(b["enabled"]) or auto_shed:
			b["efficiency"] = 0.0
			if is_comm_ok:
				_refresh_building_snapshot(b, p_day)
			continue

		# 4d. 统一效率公式 y = f(a, b, c, d, e)
		var req_w := int(def.get("workers", 0))
		var fa := 1.0
		if req_w > 0:
			var commute := net.compute_commute_efficiency(b, buildings)
			fa = (float(b["assigned_workers"]) / float(req_w)) * commute

		var fb := 1.0
		if t_in < float(b["opt_min"]):
			fb = clampf(1.0 - (float(b["opt_min"]) - t_in) / maxf(8.0, float(b["opt_min"]) - float(b["dmg_min"])), 0.1, 1.0)
		elif t_in > float(b["opt_max"]):
			fb = clampf(1.0 - (t_in - float(b["opt_max"])) / maxf(8.0, float(b["dmg_max"]) - float(b["opt_max"])), 0.1, 1.0)

		var fc := 1.0
		if env_rad > float(b["rad_safe"]):
			fc = clampf(1.0 - (env_rad - float(b["rad_safe"])) / maxf(4.0, float(b["rad_dmg"]) - float(b["rad_safe"])), 0.1, 1.0)

		var req_kw := float(def.get("power_kw", 0.0))
		var fd := 1.0
		if req_kw > 0.0:
			var p_ratio := net.get_supply_ratio(int(bid), "power")
			if p_ratio < 0.99 and float(b["battery_kwh"]) > 0.5:
				var draw := minf(float(b["battery_kwh"]), req_kw * (1.0 - p_ratio) * p_dt_days * 4.0)
				b["battery_kwh"] = maxf(0.0, float(b["battery_kwh"]) - draw)
				p_ratio = minf(1.0, p_ratio + 0.5)
			elif p_ratio >= 0.99 and int(b["battery_level"]) > 0:
				b["battery_kwh"] = minf(float(b["battery_level"]) * 90.0, float(b["battery_kwh"]) + 24.0 * p_dt_days)
			var min_start := float(def.get("min_power_ratio", 0.0))
			if min_start <= 0.001:
				fd = maxf(0.65, p_ratio)  # 机械/非强制电气前中期建筑在电网前保留基础人力/蒸汽出力
			else:
				fd = 0.0 if p_ratio < min_start else p_ratio

		var req_water := float(def.get("water_m3", 0.0))
		var eff_dehyd_mode := dehydrate_mode
		var grp_id := int(cs.get("local_comm_group_id", -1))
		if auto_dir.get("dehydrate_zones", {}).has(grp_id):
			eff_dehyd_mode = str(auto_dir["dehydrate_zones"][grp_id])
		if str(b["type"]) == "dehydrator" and eff_dehyd_mode != "rehydrate":
			req_water = 0.0
		var fe := 1.0
		if req_water > 0.0:
			var river_ok := bool(def.get("river_direct_water", false)) and bool(b["river_adjacent"]) and ws_str == "liquid"
			if river_ok:
				fe = 1.0
			else:
				var w_need := req_water * p_dt_days
				total_water_cons_day += req_water
				# 始终为居民预留基本饮水配额，工业与农业不可抢光最后一口救命水
				var drinking_reserve := float(awake_residents) * WATER_PER_PERSON_DAY * p_dt_days * 1.5
				var avail_w := maxf(0.0, float(resources.get("water", 0.0)) - drinking_reserve)
				if avail_w >= w_need:
					resources["water"] = float(resources["water"]) - w_need
					fe = 1.0
				elif float(b["tank_m3"]) >= w_need:
					b["tank_m3"] = float(b["tank_m3"]) - w_need
					fe = 1.0
				else:
					fe = clampf(avail_w / maxf(0.01, w_need), 0.0, 1.0)
					resources["water"] = maxf(0.0, float(resources.get("water", 0.0)) - avail_w)

		var y := fa * fb * fc * fd * fe
		# 可见光谱 VIS 直接驱动露天农田与光伏阵列！
		if bool(def.get("uses_vis_spectrum", false)):
			y *= clampf(env_vis / 220.0, 0.0, 1.4)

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
			var want_k := int(CubeSphereMapScript.DEP_ID_TO_KIND.get(req_dep, CubeSphereMapScript.DEP_NONE))
			var rem := map.get_rect_deposit_remaining(int(b["face"]), int(b["u"]), int(b["v"]), int(b["size"]), want_k)
			if rem <= 0.01:
				y = 0.0
			else:
				var ext := map.extract_deposit(int(b["face"]), int(b["u"]), int(b["v"]), int(b["size"]), want_k, 22.0 * y * p_dt_days)
				y *= clampf(ext / maxf(0.01, 22.0 * y * p_dt_days), 0.0, 1.0)

		b["efficiency"] = y
		b["factors"] = {"a": fa, "b": fb, "c": fc, "d": fd, "e": fe}

		# 4e. 软迷雾情报收集（仅联网至首都或首都同块建筑向首都回传！）与望远镜观测集合
		if is_comm_ok:
			if int(b["assigned_workers"]) > 0 or int(def.get("housing", 0)) > 0 or int(bid) == cc_id:
				human_blocks[blk_id] = true
			if bool(def.get("monitors_temp", false)) and y > 0.15:
				temp_blocks[blk_id] = true
			if bool(def.get("monitors_rad", false)) and y > 0.15:
				rad_blocks[blk_id] = true
			if bool(def.get("is_telescope", false)) and y > 0.15:
				active_telescopes.append({
					"dir": map.blk_dir[blk_id],
					"tier": int(def.get("telescope_tier", 1)),
					"eff": y,
				})
			if bool(def.get("is_supercomputer", false)) and y > 0.15:
				compute_power += 3.5 * y
			elif bool(def.get("is_telescope", false)) and y > 0.15:
				compute_power += 0.4 * y
			_refresh_building_snapshot(b, p_day)

		# 4f. 产出结算
		var lvl_mult := 1.0 + 0.45 * float(int(b["level"]) - 1)
		var outputs: Dictionary = def.get("outputs", {})
		for rid in outputs:
			var gain := float(outputs[rid]) * y * lvl_mult * p_dt_days
			resources[rid] = float(resources.get(rid, 0.0)) + gain
			net_rates[rid] = float(net_rates.get(rid, 0.0)) + float(outputs[rid]) * y * lvl_mult
			if rid == "food":
				total_food_prod_day += float(outputs[rid]) * y * lvl_mult

		if bool(def.get("water_injector", false)) and y > 0.001:
			var w_eff := y
			if bool(def.get("require_river", false)):
				w_eff *= 1.0 if ws_str == "liquid" else 0.0
			elif bool(def.get("weather_collector", false)):
				w_eff *= 1.35 if (wx_str == "rain" or wx_str == "snow") else 0.55
			elif bool(def.get("ice_melter", false)):
				w_eff *= 1.0 if map.blk_ice_m3[blk_id] > 10.0 else 0.14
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

	if topology_dirty:
		net.recompute_topology(buildings)

	# 刷新软迷雾五级信息状态 + 推进真实望远镜断续观测并交付「天体视差观测卷」
	map.refresh_intel_states(human_blocks, temp_blocks, rad_blocks)
	if p_sky != null:
		var obs_res: Dictionary = p_sky.update_real_observation(p_day, p_dt_days, active_telescopes, compute_power, satellite_telescope_launched)
		var alog := float(obs_res.get("astro_log_gain", 0.0))
		if alog > 0.0:
			resources["astro_log"] = float(resources.get("astro_log", 0.0)) + alog
			net_rates["astro_log"] = float(net_rates.get("astro_log", 0.0)) + alog / maxf(0.05, p_dt_days)
		if bool(obs_res.get("new_discovery", false)):
			add_chronicle(p_day, "milestone", "天文望远镜发现新的恒星", "跨夜观测在深空中捕获了此前肉眼不可见的暗淡恒星光点，已录入三体星图并开始推演轨迹。")

	# 5. 指挥中心双轨最高优先级补给与消耗
	var cc_people := cc_awake_commanders + cc_supply_assigned
	var cc_food_need := float(cc_people) * 0.25 * p_dt_days
	var cc_water_need := float(cc_people) * 0.02 * p_dt_days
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

	# 6. 普通居住人口双重消耗与个体随身缓存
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

	# 7. 人口培育与自然增长 + 脱水/浸泡（含局域自动化自动触发脱水/唤醒！）
	var eff_pop_growth := total_pop_growth_day
	if awake_residents >= 5 and awake_residents < get_housing_capacity() and person_food_buffer_days >= 2.2 and person_water_buffer_days >= 2.2:
		eff_pop_growth += 1.5
	if eff_pop_growth > 0.0 and awake_residents < get_housing_capacity():
		_pop_growth_acc += eff_pop_growth * p_dt_days
		var born := mini(int(floor(_pop_growth_acc)), get_housing_capacity() - awake_residents)
		if born > 0:
			_pop_growth_acc -= float(born)
			awake_residents += born
			total_people_ever += born

	var active_dehyd_mode := dehydrate_mode
	for _zk in auto_dir.get("dehydrate_zones", {}):
		var zcmd := str(auto_dir["dehydrate_zones"][_zk])
		if not zcmd.is_empty():
			active_dehyd_mode = zcmd
			break

	if active_dehyd_mode == "dehydrate" and total_dehyd_cap > 0.0 and awake_residents > 0:
		var free_v := maxi(0, get_vault_capacity() - dehydrated_pop)
		_dehydrate_acc += total_dehyd_cap * p_dt_days
		var n := mini(int(floor(_dehydrate_acc)), mini(awake_residents, free_v))
		if n > 0:
			_dehydrate_acc -= float(n)
			awake_residents -= n
			dehydrated_pop += n
			var reclaimed := float(n) * 0.08
			resources["water"] = float(resources.get("water", 0.0)) + reclaimed
			dehydrate_water_reclaimed_m3 += reclaimed
	elif active_dehyd_mode == "rehydrate" and total_rehyd_cap > 0.0 and dehydrated_pop > 0:
		var free_h := maxi(0, get_housing_capacity() - awake_residents)
		_rehydrate_acc += total_rehyd_cap * p_dt_days
		var max_by_water := int(floor(float(resources.get("water", 0.0)) / 0.08))
		var n := mini(int(floor(_rehydrate_acc)), mini(dehydrated_pop, mini(free_h, max_by_water)))
		if n > 0:
			_rehydrate_acc -= float(n)
			dehydrated_pop -= n
			awake_residents += n
			resources["water"] = maxf(0.0, float(resources.get("water", 0.0)) - float(n) * 0.08)

	# 8. 双结局与天体碰撞失败判定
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
					"星际方舟船坞竣工启航，三体文明告别混沌母星系，驶向深空新家园！")

	return summary


func add_chronicle(p_day: float, p_kind: String, p_title: String, p_text: String) -> void:
	chronicle.append({"day": int(floor(p_day)), "kind": p_kind, "title": p_title, "text": p_text})
	while chronicle.size() > 120:
		chronicle.pop_front()


func _is_adjacent_to_any_building(p_face: int, p_u: int, p_v: int, p_size: int) -> bool:
	return is_rect_occupied(p_face, maxi(0, p_u - 6), maxi(0, p_v - 6), p_size + 12)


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
		"satellite_weather_launched": satellite_weather_launched,
		"satellite_comm_launched": satellite_comm_launched,
		"satellite_telescope_launched": satellite_telescope_launched,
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
	_block_buildings.clear()
	var raw_b: Dictionary = p_data.get("buildings", {})
	for k in raw_b:
		var bid := int(str(k))
		var b: Dictionary = (raw_b[k] as Dictionary).duplicate(true)
		b["id"] = bid
		buildings[bid] = b
		_index_building(b)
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
	cc_reserve_food = float(p_data.get("cc_reserve_food", 220.0))
	cc_reserve_water = float(p_data.get("cc_reserve_water", 40.0))
	cc_reserve_fuel = float(p_data.get("cc_reserve_fuel", 60.0))
	cc_reserve_power_kwh = float(p_data.get("cc_reserve_power_kwh", 320.0))
	unlocked_techs.clear()
	for t in p_data.get("unlocked_techs", []):
		unlocked_techs.append(str(t))
	alert_tier = int(p_data.get("alert_tier", 0))
	satellite_weather_launched = bool(p_data.get("satellite_weather_launched", false))
	satellite_comm_launched = bool(p_data.get("satellite_comm_launched", false))
	satellite_telescope_launched = bool(p_data.get("satellite_telescope_launched", false))
	map.satellite_weather_active = satellite_weather_launched
	ark_progress = float(p_data.get("ark_progress", 0.0))
	civilization_number = int(p_data.get("civilization_number", 184))
	reboot_count = int(p_data.get("reboot_count", 0))
	victory_type = str(p_data.get("victory_type", ""))
	endless_mode = bool(p_data.get("endless_mode", false))
	game_over_reason = str(p_data.get("game_over_reason", ""))
	blueprints = (p_data.get("blueprints", {}) as Dictionary).duplicate(true)
	chronicle = (p_data.get("chronicle", []) as Array).duplicate(true)
	return true
