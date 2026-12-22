class_name WorldSim
extends RefCounted
## Core Design v3 统一模拟内核：
## 严格落实《核心设计v3》第 4~27 节全部核心闭环：
## - 单一固定步长（Δt = 10 游戏分钟 = 1/180 天；1 天 = 30 小时 = 60 现实秒 @ 1×）与确定性 12 步结算顺序；
## - 指数弛豫建筑热模型（T_in、热网、本地炉灶、物理 COP 热泵、耗水蒸发冷却塔、河湖散热、覆土加固）；
## - 三段承压（降效 → 人体分布伤亡 → 结构损坏：耐久品留存废墟、易损品损毁、液态水流失、干体仅超 70°C/强辐损毁）；
## - 人口守恒与脱水呼吸核心循环（0.04 m³ 产水 / 0.05 m³ 浸泡耗时 3h + 失败率 + 一键龟缩/唤醒令 + 仓满/溢流兜底）；
## - 指挥中心 5 留 1、10 名高防护供应员（4 任务模式）、火种重启、迁都、卫星星座、行星工程巨构；
## - 乱纪元周期复盘自动生成 & 默认「文明长河」跨纪元传承（前代遗迹 + 观测档案 + 5,000 年星系死寂兜底）。

const STEP_HOURS := 1.0 / 6.0              # 10 游戏分钟
const STEP_DAYS := STEP_HOURS / 30.0     # 1/180 天

var data: GameData
var map: CubeSphereMap
var reg_mgr: RegionManager
var infra: InfraEngine

var civ_founded: bool = false
var civ_name: String = "第一纪文明"
var civ_number: int = 1
var long_river_mode: bool = true          # 默认启用「文明长河」多代传承模式
var difficulty_id: String = "standard"
var base_rehydrate_fail_rate: float = 0.02
var current_rehydrate_fail_rate: float = 0.02
var suit_tier: int = 0
var alert_tier: int = 0
var automation_stage: int = 0
var instant_build_mode: bool = false

# 全局科技进度
var unlocked_techs: Dictionary = {}       # tech_id -> true
var active_research_id: String = ""
var research_queue: Array[String] = []
var research_progress: Dictionary = {}    # tech_id -> paid pack counts {res_id: float}

# 全建筑稀疏字典（支持 1m ~ 1000m 巨构）
var buildings: Dictionary = {}            # bid(int) -> dict
var _next_bid: int = 1
var _tile_to_bid: Dictionary = {}         # tile_id -> bid（快速精确占格冲突查询）
var _megastructure_blocks: Dictionary = {} # block_id -> bid

# 指挥中心核心状态（第 12 节）
var cc_bid: int = -1
var cc_awake_commanders: int = 5
var cc_dehydrated_commanders: int = 0
var cc_suppliers_assigned: int = 10
var cc_supplier_mode: String = "cc_supply" # cc_supply | emergency_haul | emergency_repair | standby
var cc_reserves: Dictionary = {"food": 120.0, "water": 40.0, "fuel": 30.0}
var cc_reboot_cooldown_until: float = 0.0
var cc_reboot_in_progress_until: float = -1.0

# 迁都车队状态（第 9.4 节）
var relocate_convoy: Dictionary = {}      # {active, from_rid, to_rid, target_cc_bid, progress, eta_hours, sheltering}

# 全球轨道卫星星座 & 终局巨构状态（第 26 节）
var satellites: Dictionary = {"weather": 0, "survey": 0, "comm": 0, "telescope": 0}
var ark_stage: int = 0                    # 0..4 阶段总装
var ark_progress: float = 0.0             # 0..100
var ark_loaded_dry_bodies: int = 0
var orbit_engine_active: bool = false
var orbit_engine_mode: String = "off"

# 全局人口守恒统计（历史累计 = 清醒 + 干体 + 累计死亡）
var historical_total_pop: int = 0
var deaths_by_cause: Dictionary = {
	"starvation": 0, "thirst": 0, "cold": 0, "heat": 0, "radiation": 0,
	"building_damage": 0, "vehicle_loss": 0, "rehydrate_fail": 0, "evicted": 0,
}

# 呼吸周期复盘追踪（§31.2）
var _cycle_in_chaos: bool = false
var _cycle_calm_days: float = 0.0
var _cycle_start_day: float = 0.0
var _cycle_min_temp: float = 20.0
var _cycle_max_temp: float = 20.0
var _cycle_max_rad: float = 0.0
var _cycle_deaths_start: Dictionary = {}
var _cycle_damaged_count: int = 0
var _cycle_peak_dry: int = 0
var _cycle_disconnect_h: float = 0.0
var cycle_reviews: Array = []
var latest_unseen_review: Dictionary = {}

# 编年史与胜负/跨代总结
var chronicle: Array = []
var past_civilizations: Array = []        # 文明长河历史墓志铭列表
var victory_type: String = ""
var endless_mode: bool = false
var game_over_reason: String = ""
var pending_long_river_epitaph: Dictionary = {}
var _hourly_climate_acc: float = 0.0
var _last_sim_day: float = 0.0


func setup(p_data: GameData, p_map: CubeSphereMap, p_reg_mgr: RegionManager, p_infra: InfraEngine) -> void:
	data = p_data
	map = p_map
	reg_mgr = p_reg_mgr
	infra = p_infra
	reset()


func reset() -> void:
	civ_founded = false
	civ_name = "第一纪文明"
	civ_number = 1
	current_rehydrate_fail_rate = base_rehydrate_fail_rate
	suit_tier = 0
	alert_tier = 0
	automation_stage = 0
	unlocked_techs.clear()
	active_research_id = ""
	research_queue.clear()
	research_progress.clear()
	buildings.clear()
	_next_bid = 1
	_tile_to_bid.clear()
	_megastructure_blocks.clear()
	cc_bid = -1
	cc_awake_commanders = 5
	cc_dehydrated_commanders = 0
	cc_suppliers_assigned = 10
	cc_supplier_mode = "cc_supply"
	cc_reserves = {"food": 120.0, "water": 40.0, "fuel": 30.0}
	cc_reboot_cooldown_until = 0.0
	cc_reboot_in_progress_until = -1.0
	relocate_convoy.clear()
	satellites = {"weather": 0, "survey": 0, "comm": 0, "telescope": 0}
	ark_stage = 0
	ark_progress = 0.0
	ark_loaded_dry_bodies = 0
	orbit_engine_active = false
	orbit_engine_mode = "off"
	historical_total_pop = 0
	for k in deaths_by_cause:
		deaths_by_cause[k] = 0
	_cycle_in_chaos = false
	_cycle_calm_days = 0.0
	cycle_reviews.clear()
	latest_unseen_review.clear()
	chronicle.clear()
	victory_type = ""
	endless_mode = false
	game_over_reason = ""
	pending_long_river_epitaph.clear()
	_hourly_climate_acc = 0.0
	_last_sim_day = 0.0
	if reg_mgr != null:
		reg_mgr.reset()
	if infra != null:
		infra.reset()


func configure_difficulty(p_diff_id: String, p_long_river: bool = true) -> void:
	difficulty_id = p_diff_id
	long_river_mode = p_long_river
	match p_diff_id:
		"mild":
			base_rehydrate_fail_rate = 0.01
		"harsh":
			base_rehydrate_fail_rate = 0.04
		_:
			base_rehydrate_fail_rate = 0.02
	current_rehydrate_fail_rate = base_rehydrate_fail_rate


# ── 开局建城（冷启动闭环 §2.3 & §31.3） ────────────────────────

func found_civilization(p_center_tid: int, p_day: float = 0.0, p_civ_name: String = "") -> Dictionary:
	if civ_founded:
		return {"ok": false, "reason": "文明已建立"}
	var c := CubeSphereMap.id_to_tile(p_center_tid)
	if not map.is_rect_buildable(c.x, c.y - 40, c.z - 40, 80):
		return {"ok": false, "reason": "此处地形不适宜建都（请选择陆地平原或高地）"}
	civ_name = p_civ_name if not p_civ_name.is_empty() else ("第 %d 号文明" % civ_number)
	var cap_blk := CubeSphereMap.block_id_of(c.x, c.y, c.z)
	map.mark_capital_block(cap_blk)
	# 顺带揭示首都近邻 1 圈 4 块用于初期铜/硅砂选址
	for k in 4:
		var nb := map.blk_neighbors[cap_blk * 4 + k]
		map.mark_block_explored(nb, p_day)

	# 1. 创建首都区域（1 级枢纽，400m 半径）
	var r_res := reg_mgr.create_region("首都·火种城", p_center_tid, -1, 1, true, p_day, -1, data)
	if not bool(r_res["ok"]):
		return r_res
	var cap_rid := int(r_res["region_id"])
	var cap_reg := reg_mgr.get_region(cap_rid)

	# 2. 放置开局冷启动建筑群（全部免材瞬间落成并铺通共享道路骨架）
	var stock_mult := 1.5 if difficulty_id == "mild" else (0.7 if difficulty_id == "harsh" else 1.0)
	cap_reg["resources"]["food"] = 280.0 * stock_mult
	cap_reg["resources"]["water"] = 70.0 * stock_mult
	cap_reg["resources"]["stone"] = 160.0 * stock_mult
	cap_reg["resources"]["fuel"] = 90.0 * stock_mult
	cap_reg["resources"]["iron_ore"] = 45.0 * stock_mult
	cap_reg["resources"]["copper_ore"] = 25.0 * stock_mult

	var cc_res := _create_building_internal("command_center", cap_rid, c.x, c.y - 8, c.z - 8, true)
	cc_bid = int(cc_res["bid"])
	cap_reg["hub_bid"] = cc_bid
	# 为指挥中心与两座初始居所自带本地炉灶模块以保寒夜安全起步
	(buildings[cc_bid]["modules"] as Array).append("stove")

	# 铺设环形共享步道围绕指挥广场（无向、零方向规则，且与建筑零重叠！）
	for du in range(-22, 23):
		infra.place_tile_infra(CubeSphereMap.tile_id(c.x, c.y + du, c.z - 9), cap_rid, "road_path", data)
		infra.place_tile_infra(CubeSphereMap.tile_id(c.x, c.y + du, c.z + 8), cap_rid, "road_path", data)
	for dv in range(-9, 9):
		infra.place_tile_infra(CubeSphereMap.tile_id(c.x, c.y - 9, c.z + dv), cap_rid, "road_path", data)
		infra.place_tile_infra(CubeSphereMap.tile_id(c.x, c.y + 8, c.z + dv), cap_rid, "road_path", data)

	# 沿环路外侧整齐布置初始生存/物流/仓储/工程区（全数贴路、零重叠）
	var h1 := _create_building_internal("housing_basic", cap_rid, c.x, c.y + 10, c.z - 19, true)
	var h2 := _create_building_internal("housing_basic", cap_rid, c.x, c.y + 10, c.z + 9, true)
	(buildings[int(h1["bid"])]["modules"] as Array).append("stove")
	(buildings[int(h2["bid"])]["modules"] as Array).append("stove")
	_create_building_internal("logistics_depot_manual", cap_rid, c.x, c.y - 18, c.z - 17, true)
	_create_building_internal("warehouse", cap_rid, c.x, c.y - 20, c.z + 9, true)
	_create_building_internal("engineering_station", cap_rid, c.x, c.y - 8, c.z + 9, true)

	# 3. 初始人口守恒写入（36 名居民 + 5 指挥员 + 10 供应员 = 51 人）
	cap_reg["pop"]["awake_housed"] = 36
	cap_reg["pop"]["housing_cap"] = 50
	cc_awake_commanders = 5
	cc_dehydrated_commanders = 0
	cc_suppliers_assigned = 10
	historical_total_pop = 36 + cc_awake_commanders + cc_suppliers_assigned

	# 4. 预设 1 条开局 0 阶人工值守示范规则（让玩家直观看到自动化怎么工作）
	reg_mgr.set_automation_rules(cap_rid, [
		{"name": "极冷自动龟缩", "stage_req": 0, "cond_type": "temp_band", "op": "<=", "value": 0.0, "target_mode": "cold_turtle", "min_dwell_hours": 3.0},
		{"name": "回暖恢复常态", "stage_req": 0, "cond_type": "temp_band", "op": ">=", "value": 3.0, "target_mode": "normal", "min_dwell_hours": 3.0},
	], 0)

	civ_founded = true
	_log_chronicle(p_day, "「%s」在温带河畔点亮文明火种（初始人口 %d 人）。" % [civ_name, historical_total_pop])
	return {"ok": true, "region_id": cap_rid, "cc_bid": cc_bid}


# ── 建筑占格、建造、模块、拆除与查询 ───────────────────────────

func find_building_at_tile(p_tid: int) -> int:
	return int(_tile_to_bid.get(p_tid, -1))


func check_placement(p_type_id: String, p_tid: int, p_region_id: int = -1) -> Dictionary:
	var def := data.get_building(p_type_id)
	if def.is_empty():
		return {"ok": false, "reason": "未知建筑类型"}
	if not bool(def.get("buildable", true)):
		return {"ok": false, "reason": "该建筑不可直接建造"}
	var req_tech := str(def.get("unlock_tech", ""))
	if not req_tech.is_empty() and not unlocked_techs.has(req_tech):
		var tname := str(data.get_tech(req_tech).get("name", req_tech))
		return {"ok": false, "reason": "需先研发科技「%s」" % tname}

	var c := CubeSphereMap.id_to_tile(p_tid)
	# 星球层 1,000m 巨构选址校验（§26.3：整气候块，须紧邻 ≥1 座 3 级区域）
	if bool(def.get("planet_megastructure", false)):
		var blk_id := CubeSphereMap.block_id_of(c.x, c.y, c.z)
		if _megastructure_blocks.has(blk_id):
			return {"ok": false, "reason": "该气候块已有行星工程巨构"}
		if map.blk_land_frac[blk_id] < 0.45:
			return {"ok": false, "reason": "巨构需建在陆地为主的气候块"}
		var near_l3_rid := -1
		for rid in reg_mgr.region_order:
			var r: Dictionary = reg_mgr.regions[rid]
			if int(r["hub_level"]) >= 3 and str(r["status"]) == "active":
				var d_km := CubeSphereMap.tile_distance_meters(CubeSphereMap.block_center_tid(blk_id), int(r["center_tid"])) / 1000.0
				if d_km <= 4.5:
					near_l3_rid = rid
					break
		if near_l3_rid < 0:
			return {"ok": false, "reason": "行星巨构必须紧邻至少一座 3 级区域作为母港工地"}
		return {"ok": true, "region_id": near_l3_rid, "reason": "", "has_road": true, "near_river": false}

	var rid := p_region_id if p_region_id >= 0 else reg_mgr.find_region_for_tile(p_tid)
	if rid < 0:
		return {"ok": false, "reason": "选址不在任何已建区域半径内（请先在星球层新建区域）"}
	var reg := reg_mgr.get_region(rid)
	if str(reg.get("status", "")) != "active":
		return {"ok": false, "reason": "区域枢纽受损或已废弃，禁止新建建筑"}

	var sz := int(def.get("size", 8))
	if not map.is_rect_buildable(c.x, c.y, c.z, sz):
		return {"ok": false, "reason": "地形不可建造（水域或陡峭山脉）"}
	if bool(def.get("require_river", false)) and not map.is_rect_adjacent_to_river(c.x, c.y, c.z, sz + 24):
		return {"ok": false, "reason": "此设施必须紧邻河道/湖泊修建"}
	var req_dep := int(def.get("require_deposit", 0))
	if req_dep > 0:
		var blk_id := CubeSphereMap.block_id_of(c.x, c.y, c.z)
		if not map.is_block_explored(blk_id):
			return {"ok": false, "reason": "该区域矿藏尚未勘探（请派出探险队）"}
		var dep_k := map.get_rect_deposit_kind(c.x, c.y, c.z, sz)
		if dep_k != req_dep:
			return {"ok": false, "reason": "此处地下不含对应矿脉（请查看勘探矿藏子格）"}

	# 占格互斥检查（建筑间不可重叠，且不可压在道路/管线上）
	for dv in sz:
		for du in sz:
			var t := CubeSphereMap.tile_id(c.x, c.y + du, c.z + dv)
			if _tile_to_bid.has(t) or infra.has_any_infra_at_tile(t):
				return {"ok": false, "reason": "占地与已有建筑或道路/管线冲突"}

	# 建材校验
	var cost: Dictionary = def.get("cost", {})
	var inv: Dictionary = reg["resources"]
	for k in cost:
		if float(inv.get(k, 0.0)) + 0.001 < float(cost[k]):
			var rname := str(data.get_resource(str(k)).get("name", k))
			return {"ok": false, "reason": "区域建材不足：缺少 %s（需 %.0f，现有 %.0f）" % [rname, float(cost[k]), float(inv.get(k, 0.0))]}

	# 预检虚影提示信息（是否接触道路/电网/水网/热网）
	var probe := {"face": c.x, "u": c.y, "v": c.z, "size": sz, "type_id": p_type_id}
	var has_rd := infra.building_has_road_contact(probe)
	var has_w := false
	var has_p := false
	var has_th := false
	for ct in infra.get_building_contact_tiles(probe):
		var cell := infra.get_cell(ct)
		if not cell.is_empty():
			if not str(cell["water_id"]).is_empty(): has_w = true
			if not str(cell["power_id"]).is_empty(): has_p = true
			if not str(cell["thermal_id"]).is_empty(): has_th = true
	return {
		"ok": true, "reason": "", "region_id": rid,
		"has_road": has_rd, "has_water": has_w, "has_power": has_p, "has_thermal": has_th,
		"near_river": map.is_rect_adjacent_to_river(c.x, c.y, c.z, sz + 16),
	}


func place_building(p_type_id: String, p_tid: int, p_region_id: int = -1, p_day: float = 0.0) -> Dictionary:
	var chk := check_placement(p_type_id, p_tid, p_region_id)
	if not bool(chk["ok"]):
		return chk
	var rid := int(chk["region_id"])
	var reg := reg_mgr.get_region(rid)
	var def := data.get_building(p_type_id)
	# 扣除建材（先进入蓝图材料池）
	var cost: Dictionary = def.get("cost", {})
	for k in cost:
		reg["resources"][k] = maxf(0.0, float(reg["resources"].get(k, 0.0)) - float(cost[k]))
	var c := CubeSphereMap.id_to_tile(p_tid)
	var res := _create_building_internal(p_type_id, rid, c.x, c.y, c.z, instant_build_mode)
	var bid := int(res["bid"])
	buildings[bid]["paid_cost"] = cost.duplicate(true)
	if bool(def.get("planet_megastructure", false)):
		_megastructure_blocks[CubeSphereMap.block_id_of(c.x, c.y, c.z)] = bid
	_log_chronicle(p_day, "[%s] 放下「%s」施工蓝图。" % [str(reg["name"]), str(def["name"])])
	return {"ok": true, "bid": bid, "region_id": rid}


func _create_building_internal(p_type_id: String, p_rid: int, p_face: int, p_u: int, p_v: int, p_complete: bool) -> Dictionary:
	var def := data.get_building(p_type_id)
	var bid := _next_bid
	_next_bid += 1
	var sz := int(def.get("size", 8))
	var jitter := float(def.get("threshold_jitter", 0.06))
	var h_j := (float(absi(hash([bid, p_u, p_v, "jitter"])) % 2001) / 1000.0 - 1.0) * jitter
	var dmg_min := float(def.get("dmg_min", -80.0)) * (1.0 + h_j)
	var dmg_max := float(def.get("dmg_max", 130.0)) * (1.0 + h_j)
	var rad_dmg := float(def.get("rad_dmg", 40.0)) * (1.0 + h_j)
	var b := {
		"id": bid,
		"type_id": p_type_id,
		"name": str(def.get("name", p_type_id)),
		"region_id": p_rid,
		"face": p_face,
		"u": p_u,
		"v": p_v,
		"size": sz,
		"enabled": true,
		"force_lock": "",            # "" | "force_on" | "force_off"
		"priority_override": "",     # "" | "boost" | "demote" | "pin"
		"worker_cap_ratio": 1.0,
		"under_construction": not p_complete,
		"build_progress": 1.0 if p_complete else 0.0,
		"build_days": maxf(0.2, float(def.get("build_days", 1.0))),
		"damaged": false,
		"repair_paid": false,
		"repair_progress": 0.0,
		"force_repair": false,
		"abandoned": false,
		"modules": [],
		"electric_upgraded": false,
		"selected_recipe": "sci_survey", # 仅 lab_assembler 使用
		# 物理热力学与承压状态
		"internal_temp_c": 20.0,
		"internal_rad_msv": 0.2,
		"effective_u": float(def.get("insulation_u", 0.45)),
		"effective_cap": float(def.get("heat_cap", 60.0)),
		"dmg_min_inst": snappedf(dmg_min, 0.1),
		"dmg_max_inst": snappedf(dmg_max, 0.1),
		"rad_dmg_inst": snappedf(rad_dmg, 0.1),
		"tolerance_margin_c": 60.0,
		"hours_to_threshold": -1.0,
		"casualties_active": false,
		# 实时效率因子拆解（a × b × c × d × e × m × s）
		"efficiency": 1.0 if p_complete else 0.0,
		"eff_workers": 1.0,
		"eff_temp": 1.0,
		"eff_rad": 1.0,
		"eff_power": 1.0,
		"eff_water": 1.0,
		"eff_input": 1.0,
		"eff_env": 1.0,
		"bottleneck_label": "正常运转",
		"assigned_workers": 0,
		"commute_min": 5.0,
		"shelter_in_place": false,
		"outdoor_paused": false,
		# 公用网与局部缓冲
		"has_road": true,
		"has_water_net": false,
		"has_power_net": false,
		"has_thermal_net": false,
		"net_heat_kw": 0.0,
		"cooling_kw": 0.0,
		"battery_kwh": float(def.get("battery_kwh", 0.0)) * 0.5,
		"water_stored_m3": float(def.get("tank_m3", 0.0)) * 0.5,
		"water_frozen": false,
		"water_outage_h": 0.0,
		"barrel_fallback": false,
		"power_output_kw": 0.0,
		"paid_cost": {},
		"ruin_durable_salvage": {},
		"mined_out": false,
	}
	buildings[bid] = b
	if not bool(def.get("planet_megastructure", false)):
		for dv in sz:
			for du in sz:
				_tile_to_bid[CubeSphereMap.tile_id(p_face, p_u + du, p_v + dv)] = bid
	return {"ok": true, "bid": bid}


func cancel_blueprint(p_bid: int) -> Dictionary:
	if not buildings.has(p_bid):
		return {"ok": false, "reason": "建筑不存在"}
	var b: Dictionary = buildings[p_bid]
	if not bool(b["under_construction"]):
		return {"ok": false, "reason": "已完工建筑请使用拆除功能"}
	var reg := reg_mgr.get_region(int(b["region_id"]))
	var prog := clampf(float(b["build_progress"]), 0.0, 1.0)
	var paid: Dictionary = b.get("paid_cost", {})
	if not reg.is_empty():
		for k in paid:
			var amt := float(paid[k])
			var unspent := amt * (1.0 - prog)
			var spent_back := (amt * prog * 0.7) if data.is_resource_durable(str(k)) else 0.0
			reg["resources"][k] = float(reg["resources"].get(k, 0.0)) + unspent + spent_back
	_remove_building_footprint(p_bid)
	buildings.erase(p_bid)
	return {"ok": true}


func install_module(p_bid: int, p_module_id: String) -> Dictionary:
	if not buildings.has(p_bid):
		return {"ok": false, "reason": "建筑不存在"}
	var b: Dictionary = buildings[p_bid]
	if bool(b["damaged"]) or bool(b["under_construction"]):
		return {"ok": false, "reason": "建筑需完好落成后方可加装模块"}
	var mdef := data.get_module(p_module_id)
	if mdef.is_empty():
		return {"ok": false, "reason": "未知模块"}
	var req_t := str(mdef.get("unlock_tech", ""))
	if not req_t.is_empty() and not unlocked_techs.has(req_t):
		return {"ok": false, "reason": "尚未解锁该模块科技"}
	if bool(mdef.get("hub_only", false)) and not bool(data.get_building(str(b["type_id"])).get("is_hub", false)):
		return {"ok": false, "reason": "电报模块仅可安装于区域枢纽或指挥中心"}
	if bool(mdef.get("require_river", false)) and not map.is_rect_adjacent_to_river(int(b["face"]), int(b["u"]), int(b["v"]), int(b["size"]) + 20):
		return {"ok": false, "reason": "河湖水体散热模块仅适用于贴河湖建筑"}
	var mods: Array = b["modules"]
	if mods.has(p_module_id):
		return {"ok": false, "reason": "已安装该模块"}
	var reg := reg_mgr.get_region(int(b["region_id"]))
	var cost: Dictionary = mdef.get("cost", {})
	for k in cost:
		if float(reg["resources"].get(k, 0.0)) + 0.001 < float(cost[k]):
			return {"ok": false, "reason": "区域材料不足以安装「%s」" % str(mdef["name"])}
	for k in cost:
		reg["resources"][k] = maxf(0.0, float(reg["resources"].get(k, 0.0)) - float(cost[k]))
	mods.append(p_module_id)
	_recompute_building_thermal_params(b)
	return {"ok": true}


func upgrade_dehydrator_electric(p_bid: int) -> Dictionary:
	if not buildings.has(p_bid):
		return {"ok": false, "reason": "建筑不存在"}
	if not unlocked_techs.has("l2a_power_telegraph"):
		return {"ok": false, "reason": "需解锁科技「电力与电报通信」"}
	var b: Dictionary = buildings[p_bid]
	var def := data.get_building(str(b["type_id"]))
	if float(def.get("electric_upgrade_kw", 0.0)) <= 0.0:
		return {"ok": false, "reason": "该建筑不支持电动提速升级"}
	if bool(b.get("electric_upgraded", false)):
		return {"ok": false, "reason": "已完成电动升级"}
	var reg := reg_mgr.get_region(int(b["region_id"]))
	if float(reg["resources"].get("copper_wire", 0.0)) < 6.0 or float(reg["resources"].get("mech_part", 0.0)) < 4.0:
		return {"ok": false, "reason": "需要 6t 铜线与 4t 机械构件"}
	reg["resources"]["copper_wire"] = float(reg["resources"]["copper_wire"]) - 6.0
	reg["resources"]["mech_part"] = float(reg["resources"]["mech_part"]) - 4.0
	b["electric_upgraded"] = true
	return {"ok": true}


func _recompute_building_thermal_params(p_b: Dictionary) -> void:
	var def := data.get_building(str(p_b["type_id"]))
	var u := float(def.get("insulation_u", 0.45))
	var cap := float(def.get("heat_cap", 60.0))
	var pad_c := 0.0
	var pad_rad := 0.0
	var mods: Array = p_b.get("modules", [])
	# 保温取最高档（earth_berm > insul_2 > insul_1）
	if mods.has("earth_berm"):
		u *= 0.18
		cap *= 4.5
		pad_c += 50.0
	elif mods.has("insul_2"):
		u *= 0.40
		cap *= 1.8
		pad_c += 26.0
	elif mods.has("insul_1"):
		u *= 0.65
		cap *= 1.35
		pad_c += 12.0
	if mods.has("rad_shield"):
		pad_rad += 25.0
	p_b["effective_u"] = u
	p_b["effective_cap"] = cap
	p_b["dmg_min_inst"] = float(def.get("dmg_min", -80.0)) - pad_c
	p_b["dmg_max_inst"] = float(def.get("dmg_max", 130.0)) + pad_c
	p_b["rad_dmg_inst"] = float(def.get("rad_dmg", 40.0)) + pad_rad


## 拆除建筑（居所严格三选一：transfer / dehydrate / evict，§20.4）
func demolish_building(p_bid: int, p_housing_mode: String = "transfer") -> Dictionary:
	if not buildings.has(p_bid):
		return {"ok": false, "reason": "建筑不存在"}
	var b: Dictionary = buildings[p_bid]
	var def := data.get_building(str(b["type_id"]))
	if not bool(def.get("demolishable", true)):
		return {"ok": false, "reason": "核心中枢不可直接拆除"}
	var rid := int(b["region_id"])
	var reg := reg_mgr.get_region(rid)
	var hcap := int(def.get("housing", 0))
	if hcap > 0 and not reg.is_empty():
		var total_beds := _region_housing_cap(rid)
		var after_beds := maxi(0, total_beds - hcap)
		var awake := int(reg["pop"]["awake_housed"]) + int(reg["pop"]["growing"])
		var overflow := maxi(0, awake - after_beds)
		if overflow > 0:
			match p_housing_mode:
				"transfer":
					return {"ok": false, "reason": "本区其余居所空位不足（缺 %d 床位），请改选「脱水入库」或「强制驱赶」" % overflow, "need_housing_choice": true, "overflow": overflow}
				"dehydrate":
					var vfree := _region_vault_cap(rid) - int(reg["pop"]["dry_bodies"])
					if vfree < overflow:
						return {"ok": false, "reason": "脱水仓空位不足（需 %d，空 %d）" % [overflow, vfree]}
					reg["pop"]["awake_housed"] = maxi(0, int(reg["pop"]["awake_housed"]) - overflow)
					reg["pop"]["dry_bodies"] = int(reg["pop"]["dry_bodies"]) + overflow
					reg["resources"]["water"] = float(reg["resources"].get("water", 0.0)) + float(overflow) * 0.04
				"evict":
					var take_h := mini(overflow, int(reg["pop"]["awake_housed"]))
					reg["pop"]["awake_housed"] = int(reg["pop"]["awake_housed"]) - take_h
					reg["pop"]["awake_homeless"] = int(reg["pop"]["awake_homeless"]) + take_h
	# 退还 70% 耐久建材 + 废墟留存耐久品
	if not reg.is_empty():
		for k in def.get("cost", {}):
			if data.is_resource_durable(str(k)):
				reg["resources"][k] = float(reg["resources"].get(k, 0.0)) + float(def["cost"][k]) * 0.70
		var salv: Dictionary = b.get("ruin_durable_salvage", {})
		for sk in salv:
			reg["resources"][sk] = float(reg["resources"].get(sk, 0.0)) + float(salv[sk])
	_remove_building_footprint(p_bid)
	buildings.erase(p_bid)
	return {"ok": true}


func _remove_building_footprint(p_bid: int) -> void:
	var b: Dictionary = buildings[p_bid]
	var def := data.get_building(str(b["type_id"]))
	if bool(def.get("planet_megastructure", false)):
		_megastructure_blocks.erase(CubeSphereMap.block_id_of(int(b["face"]), int(b["u"]), int(b["v"])))
		return
	var sz := int(b["size"])
	for dv in sz:
		for du in sz:
			_tile_to_bid.erase(CubeSphereMap.tile_id(int(b["face"]), int(b["u"]) + du, int(b["v"]) + dv))


# ── 单一固定步长主步进（严格按 §4.3 12 步结算顺序） ───────────────

func step(p_day: float, p_sky: SkyModel) -> Dictionary:
	_last_sim_day = p_day
	var step_events: Array = []
	if not civ_founded or not game_over_reason.is_empty() or not pending_long_river_epitaph.is_empty():
		return {"events": step_events, "wake_warp": false}

	# Phase 2: 气候（每 3 游戏小时更新一次 21,600 块纯电磁频谱气候 + 遗迹风化，10 次/天兼顾昼夜梯度与高倍速流畅）
	_hourly_climate_acc += STEP_HOURS
	if _hourly_climate_acc >= 3.0:
		var dt_d := _hourly_climate_acc / 30.0
		_hourly_climate_acc = 0.0
		map.step_environment(dt_d, p_sky.get_climate(), {}, p_sky.get_star_em_sources(p_sky.get_rotation_deg()), 0.0)
		map.weather_ruins(dt_d)

	# 应用当前激活模式对各类别建筑的启停状态（尊重单建筑 force_lock）
	_sync_building_mode_enables()

	# Phase 3: 指数弛豫建筑热模型（使用上一步供热与制冷）
	_step_building_thermals()

	# Phase 4-5-6a: 区域无向公用网、路网物流、通勤与极端留守、干线与探险
	var inf_res := infra.step_all_regions(p_day, STEP_HOURS, reg_mgr, buildings, map, data, suit_tier, unlocked_techs)
	for ev in inf_res.get("events", []):
		_handle_infra_event(ev, p_day, p_sky, step_events)

	# Phase 6b: 统一类别优先级派工（含最低开动门槛保护 + 3 班 2 倒 + 通勤效率）
	_step_region_workers()

	# Phase 7: 施工、生产、科技包合成与实证研发、维修、卫星与巨构总装
	_step_production_construction_research(p_day, step_events)

	# Phase 8: 人口消耗、培育成长、脱水/浸泡呼吸循环、指挥中心 5 留 1 / 供应员 / 火种重启 / 迁都
	_step_population_and_dehydration(p_day, step_events)
	_step_command_center_and_relocate(p_day, step_events)

	# Phase 9: 三段承压（降效 → 伤亡 → 结构损坏 + 易损/耐久物资处理 + F7 耐受余量）
	_step_stress_and_damage(p_day, step_events)

	# Phase 10: 0~3 阶区域自动预案（下一步生效）
	var wake_warp := false
	for rid in reg_mgr.region_order:
		var reg: Dictionary = reg_mgr.regions[rid]
		if str(reg.get("status", "")) != "active":
			continue
		var blk_id := int(reg["center_block_id"])
		var awake_cnt := int(reg["pop"]["awake_housed"]) + int(reg["pop"]["awake_homeless"])
		var vcap := _region_vault_cap(rid)
		var sensors := {
			"temp_band": CubeSphereMap.qualitative_temp_band_id(map.blk_temp_c[blk_id]),
			"temp_c": map.blk_temp_c[blk_id],
			"rad_msv": map.blk_rad_msv[blk_id],
			"has_temp_station": _region_has_active_type(rid, "temp_station"),
			"has_rad_station": _region_has_active_type(rid, "rad_station"),
			"food_days": float(reg["resources"].get("food", 0.0)) / maxf(1.0, float(awake_cnt)),
			"water_days": float(reg["resources"].get("water", 0.0)) / maxf(0.02, float(awake_cnt) * 0.02),
			"power_margin": float(reg["stats"]["power_gen_kw"]) / maxf(1.0, float(reg["stats"]["power_req_kw"])),
			"water_margin": float(reg["stats"]["water_gen_m3"]) / maxf(1.0, float(reg["stats"]["water_req_m3"])),
			"disconnect_hours": float(reg.get("disconnect_hours", 0.0)),
			"battery_pct": float(reg["stats"]["battery_kwh"]) / maxf(1.0, float(reg["stats"]["battery_cap_kwh"])) * 100.0,
			"vault_free_pct": float(maxi(0, vcap - int(reg["pop"]["dry_bodies"]))) / maxf(1.0, float(vcap)) * 100.0 if vcap > 0 else 0.0,
		}
		var has_duty := awake_cnt >= 1 or (rid == reg_mgr.capital_region_id and cc_awake_commanders >= 1)
		var auto_r := reg_mgr.evaluate_automation(rid, p_day, automation_stage, sensors, has_duty)
		if bool(auto_r.get("switched", false)):
			var mname := str(reg["modes"].get(str(auto_r["mode_id"]), {}).get("name", str(auto_r["mode_id"])))
			_log_chronicle(p_day, "[%s] 自动预案触发 → 切换至「%s」模式。" % [str(reg["name"]), mname])
			step_events.append({"kind": "plan_switched", "region_id": rid, "mode_id": auto_r["mode_id"]})
			wake_warp = true

	# Phase 11: 双向通信链路重算、快照同步、信使指令送达与外区科研进度汇入
	var sat_comm := int(satellites["comm"]) >= 4
	reg_mgr.recompute_links(infra.trunks, buildings, map, sat_comm)
	var info_evs := reg_mgr.step_info_and_commands(
		p_day, STEP_HOURS,
		Callable(self, "_build_region_snapshot"),
		Callable(self, "_execute_delivered_command"),
		Callable(self, "_merge_buffered_research")
	)
	for ie in info_evs:
		step_events.append(ie)
		if str(ie.get("kind", "")) in ["cmd_receipt", "courier_overdue"]:
			wake_warp = true

	# 刷新软迷雾观测状态 & 天文望远镜实测轨道更新
	_refresh_planet_intel_and_sky_obs(p_day, p_sky)

	# 呼吸周期复盘追踪 & 胜负/文明覆灭检查
	_step_cycle_review_tracker(p_day)
	_check_victory_and_collapse(p_day, p_sky)

	return {"events": step_events, "wake_warp": wake_warp}


func _sync_building_mode_enables() -> void:
	for bid in buildings:
		var b: Dictionary = buildings[bid]
		if bool(b["damaged"]) or bool(b["under_construction"]) or bool(b["abandoned"]):
			continue
		var lock := str(b.get("force_lock", ""))
		if lock == "force_on":
			b["enabled"] = true
			continue
		elif lock == "force_off":
			b["enabled"] = false
			continue
		var reg := reg_mgr.get_region(int(b["region_id"]))
		if reg.is_empty():
			continue
		var mode: Dictionary = reg["modes"].get(str(reg["active_mode_id"]), {})
		var dis: Array = mode.get("disabled_classes", [])
		var pcls := str(data.get_building(str(b["type_id"])).get("priority_class", "production"))
		b["enabled"] = not dis.has(pcls)


func _step_building_thermals() -> void:
	for bid in buildings:
		var b: Dictionary = buildings[bid]
		if bool(b["under_construction"]):
			continue
		var def := data.get_building(str(b["type_id"]))
		var blk_id := CubeSphereMap.block_id_of(int(b["face"]), int(b["u"]), int(b["v"]))
		var t_env := map.blk_temp_c[blk_id]
		var r_env := map.blk_rad_msv[blk_id]
		var mods: Array = b["modules"]
		var u := float(b["effective_u"])
		var cap := maxf(10.0, float(b["effective_cap"]))
		var t_in := float(b["internal_temp_c"])
		var target := float(def.get("target_temp_c", 20.0))

		# 辐射衰减
		var rad_atten := 0.25 if mods.has("earth_berm") else (0.35 if mods.has("rad_shield") else 1.0)
		b["internal_rad_msv"] = snappedf(r_env * rad_atten, 0.05)

		var q_self := float(def.get("self_heat_kw", 0.0)) * float(b["efficiency"]) if (bool(b["enabled"]) and not bool(b["damaged"])) else 0.0
		var q_heat := float(b.get("net_heat_kw", 0.0))
		var reg := reg_mgr.get_region(int(b["region_id"]))

		# 本地炉灶模块（或指挥中心内置炉灶）按需燃烧燃料取暖
		if (mods.has("stove") or bool(def.get("is_command_center", false))) and not bool(b["damaged"]) and t_in < target:
			var stove_kw := float(def.get("stove_kw", 24.0))
			var fuel_need := 0.45 * STEP_DAYS
			if bool(def.get("is_command_center", false)) and float(cc_reserves.get("fuel", 0.0)) >= fuel_need:
				cc_reserves["fuel"] = float(cc_reserves["fuel"]) - fuel_need
				q_heat += stove_kw
			elif not reg.is_empty() and float(reg["resources"].get("fuel", 0.0)) >= fuel_need:
				reg["resources"]["fuel"] = float(reg["resources"]["fuel"]) - fuel_need
				q_heat += stove_kw

		# 制冷模块（真实热力学：冷只能转移，风冷 COP 随室外高温衰减，75°C 以上停效；蒸发冷却塔耗水扛到 135°C！）
		var q_cool := 0.0
		if not bool(b["damaged"]) and t_in > target + 1.5:
			var ep := float(b.get("eff_power", 1.0))
			if mods.has("heat_pump") and ep > 0.2 and t_env < 75.0:
				var cop_scale := clampf((75.0 - t_env) / 55.0, 0.15, 1.2)
				q_cool += 36.0 * cop_scale * ep
			if mods.has("cooling_tower") and ep > 0.2 and float(b.get("eff_water", 0.0)) > 0.2 and t_env < 135.0:
				q_cool += 110.0 * ep * float(b["eff_water"])
				map.atmo_vapor_m3 = minf(map.atmo_vapor_cap_m3, map.atmo_vapor_m3 + 3.2 * STEP_DAYS)
			if mods.has("water_cooler") and ep > 0.2 and map.blk_water_state[blk_id] == CubeSphereMap.WATER_LIQUID and t_env < 120.0:
				q_cool += 85.0 * ep
		b["cooling_kw"] = snappedf(q_cool, 0.1)

		# 指数弛豫隐式步进（永不数值震荡！）
		var q_net := q_self + q_heat - q_cool
		var t_eq := t_env + q_net / maxf(0.05, u * 5.0)
		var tau_h := maxf(1.2, cap / maxf(0.05, u * 12.0))
		var alpha := 1.0 - exp(-STEP_HOURS / tau_h)
		var new_t := t_in + (t_eq - t_in) * alpha
		var dt_rate_h := (new_t - t_in) / STEP_HOURS
		b["internal_temp_c"] = snappedf(clampf(new_t, -220.0, 350.0), 0.1)
		b["temp_rate_per_h"] = dt_rate_h


func _step_region_workers() -> void:
	for rid in reg_mgr.region_order:
		var reg: Dictionary = reg_mgr.regions[rid]
		if str(reg.get("status", "")) == "abandoned":
			continue
		var pool := int(reg["pop"]["awake_housed"]) + int(reg["pop"]["awake_homeless"])
		var wake_active := bool(reg["wake_order"].get("active", false))
		var turtle_active := bool(reg["turtle_order"].get("active", false))
		var list: Array = []
		for bid in buildings:
			var b: Dictionary = buildings[bid]
			if int(b["region_id"]) != rid:
				continue
			var def := data.get_building(str(b["type_id"]))
			var wreq := int(roundf(float(def.get("workers", 0)) * float(b.get("worker_cap_ratio", 1.0))))
			if wreq <= 0 or bool(b["damaged"]) or bool(b["under_construction"]) or not bool(b["enabled"]) or bool(b.get("outdoor_paused", false)):
				b["assigned_workers"] = 0
				b["eff_workers"] = 0.0 if (wreq > 0 and bool(b.get("outdoor_paused", false))) else 1.0
				continue
			var b_rank := reg_mgr.get_priority_rank(rid, str(def.get("priority_class", "production")), str(b.get("priority_override", "")))
			# 防死锁（§28）：正在执行唤醒令或龟缩令时，对应浸泡/脱水设施临时置顶至紧急 1 级（紧随指挥中心），杜绝残余少数清醒人被基建占满导致无法唤醒干体！
			if wake_active and float(def.get("rehydrate_rate_per_hour", 0.0)) > 0.0:
				b_rank = 1
			elif turtle_active and float(def.get("dehydrate_rate_per_hour", 0.0)) > 0.0:
				b_rank = 1
			list.append({
				"bid": bid,
				"req": wreq,
				"min_w": int(ceil(float(wreq) * float(def.get("min_worker_ratio", 0.0)))),
				"rank": b_rank,
			})
		list.sort_custom(func(a, b):
			if int(a["rank"]) != int(b["rank"]):
				return int(a["rank"]) < int(b["rank"])
			return int(a["bid"]) < int(b["bid"])
		)
		var rem := pool
		var idx := 0
		while idx < list.size():
			var cr := int(list[idx]["rank"])
			var grp: Array = []
			var greq := 0
			while idx < list.size() and int(list[idx]["rank"]) == cr:
				grp.append(list[idx])
				greq += int(list[idx]["req"])
				idx += 1
			if rem >= greq:
				for item in grp:
					_apply_worker_efficiency(buildings[int(item["bid"])], int(item["req"]), int(item["req"]))
				rem -= greq
			else:
				# 组内先逐座满足最低开动人数，防全员停摆（§22.2）
				var active: Array = []
				var min_sum := 0
				for item in grp:
					if min_sum + int(item["min_w"]) <= rem:
						active.append(item)
						min_sum += int(item["min_w"])
					else:
						_apply_worker_efficiency(buildings[int(item["bid"])], 0, int(item["req"]))
				var extra := maxi(0, rem - min_sum)
				var extra_need := 0
				for item in active:
					extra_need += maxi(0, int(item["req"]) - int(item["min_w"]))
				for item in active:
					var add_w := int(floor(float(extra) * float(maxi(0, int(item["req"]) - int(item["min_w"]))) / float(maxi(1, extra_need)))) if extra_need > 0 else 0
					_apply_worker_efficiency(buildings[int(item["bid"])], int(item["min_w"]) + add_w, int(item["req"]))
				rem = 0
		reg["stats"]["duty_staff_alive"] = mini(pool, int(RegionManager.HUB_DUTY_STAFF.get(int(reg["hub_level"]), 2)))


func _apply_worker_efficiency(p_b: Dictionary, p_assigned: int, p_req: int) -> void:
	p_b["assigned_workers"] = p_assigned
	if p_req <= 0:
		p_b["eff_workers"] = 1.0
		return
	var ratio := clampf(float(p_assigned) / float(p_req), 0.0, 1.0)
	var def := data.get_building(str(p_b["type_id"]))
	if ratio < float(def.get("min_worker_ratio", 0.0)):
		p_b["eff_workers"] = 0.0
		return
	# 三班两倒内部 20h 班次扣除双程通勤（§15.3）；极候就地留守免通勤但疲劳 ×0.85（§15.4）
	if bool(p_b.get("shelter_in_place", false)):
		p_b["eff_workers"] = ratio * 0.85
	else:
		var comm_h := float(p_b.get("commute_min", 5.0)) / 60.0
		var a_time := maxf(0.10, 1.0 - (2.0 * comm_h) / 20.0)
		p_b["eff_workers"] = ratio * a_time


func _step_production_construction_research(p_day: float, p_events: Array) -> void:
	# 计算每区可用施工/维修队与维修安全锁
	var region_build_speed: Dictionary = {}
	var region_repair_slots: Dictionary = {}
	for rid in reg_mgr.region_order:
		var reg: Dictionary = reg_mgr.regions[rid]
		var base_c := int(RegionManager.HUB_BUILD_CREWS.get(int(reg["hub_level"]), 1))
		if rid == reg_mgr.capital_region_id and cc_supplier_mode == "emergency_repair" and cc_suppliers_assigned > 0:
			base_c += 1
		region_build_speed[rid] = float(base_c)
		region_repair_slots[rid] = base_c
	for bid in buildings:
		var b: Dictionary = buildings[bid]
		if str(b["type_id"]) == "engineering_station" and not bool(b["damaged"]) and not bool(b["under_construction"]) and bool(b["enabled"]):
			var rid := int(b["region_id"])
			var eff := maxf(0.2, float(b["eff_workers"]) * float(b["eff_temp"]))
			region_build_speed[rid] = float(region_build_speed.get(rid, 1.0)) + 3.0 * eff
			region_repair_slots[rid] = int(region_repair_slots.get(rid, 1)) + int(ceil(3.0 * eff))

	var suit_rng := InfraEngine._suit_temp_range(suit_tier)
	var worst_by_reg: Dictionary = {}

	for bid in buildings:
		var b: Dictionary = buildings[bid]
		var rid := int(b["region_id"])
		var reg := reg_mgr.get_region(rid)
		if reg.is_empty() or bool(b["abandoned"]):
			continue
		var def := data.get_building(str(b["type_id"]))
		var blk_id := CubeSphereMap.block_id_of(int(b["face"]), int(b["u"]), int(b["v"]))
		var t_env := map.blk_temp_c[blk_id]
		var r_env := map.blk_rad_msv[blk_id]
		var env_safe := t_env >= suit_rng.x and t_env <= suit_rng.y and r_env <= suit_rng.z

		# 1. 真实施工推进（需接触道路 + 户外安全允许）
		if bool(b["under_construction"]):
			var road_ok := bool(b.get("has_road", false)) or bool(def.get("planet_megastructure", false)) or str(b["type_id"]) in ["command_center", "region_hub"]
			var out_ok := (not bool(reg.get("outdoor_safety_lock", true))) or env_safe
			if road_ok and out_ok:
				var spd := maxf(0.5, float(region_build_speed.get(rid, 1.0)) * 0.55)
				b["build_progress"] = float(b["build_progress"]) + (STEP_DAYS / float(b["build_days"])) * spd
				if float(b["build_progress"]) >= 1.0:
					b["build_progress"] = 1.0
					b["under_construction"] = false
					_recompute_building_thermal_params(b)
					_log_chronicle(p_day, "[%s] 「%s」竣工投产。" % [str(reg["name"]), str(b["name"])])
					p_events.append({"kind": "building_completed", "region_id": rid, "bid": bid, "type_id": b["type_id"]})
			continue

		# 2. 损坏耗材抢修（先付维修料，再按真实工时推进进度，受安全派修开关或强制抢修约束）
		if bool(b["damaged"]):
			var can_rep := bool(b.get("force_repair", false)) or (not bool(reg.get("repair_safety_lock", true))) or env_safe
			var is_hub := bool(def.get("is_hub", false))
			if (can_rep or is_hub) and int(region_repair_slots.get(rid, 0)) > 0:
				var paid_ok := bool(b.get("repair_paid", false))
				if not paid_ok:
					paid_ok = true
					for k in def.get("cost", {}):
						var need := float(def["cost"][k]) * (0.40 if data.is_resource_durable(str(k)) else 0.70)
						if float(reg["resources"].get(k, 0.0)) + 0.001 < need:
							paid_ok = false
							break
					if paid_ok:
						for k in def.get("cost", {}):
							var need := float(def["cost"][k]) * (0.40 if data.is_resource_durable(str(k)) else 0.70)
							reg["resources"][k] = maxf(0.0, float(reg["resources"].get(k, 0.0)) - need)
						b["repair_paid"] = true
						b["repair_progress"] = 0.0
				if paid_ok:
					region_repair_slots[rid] = int(region_repair_slots[rid]) - 1
					var rep_days := maxf(0.25, float(b["build_days"]) * 0.40)
					b["repair_progress"] = float(b.get("repair_progress", 0.0)) + STEP_DAYS / rep_days
					if float(b["repair_progress"]) >= 1.0:
						b["damaged"] = false
						b["repair_paid"] = false
						b["repair_progress"] = 0.0
						b["force_repair"] = false
						b["internal_temp_c"] = clampf(t_env, 5.0, 25.0)
						# 完好修复后同步回收留在废墟中的耐久物资
						var salv_r: Dictionary = b.get("ruin_durable_salvage", {})
						for sk in salv_r:
							reg["resources"][sk] = float(reg["resources"].get(sk, 0.0)) + float(salv_r[sk])
						b["ruin_durable_salvage"] = {}
						if is_hub and str(reg["status"]) == "hub_damaged":
							reg["status"] = "active"
						_log_chronicle(p_day, "[%s] 「%s」已完成耗材修复恢复运行。" % [str(reg["name"]), str(b["name"])])
			b["efficiency"] = 0.0
			b["bottleneck_label"] = "已损坏（修复中 %.0f%%）" % (float(b.get("repair_progress", 0.0)) * 100.0) if bool(b.get("repair_paid", false)) else "已损坏（等待维修）"
			continue

		if not bool(b["enabled"]):
			b["efficiency"] = 0.0
			b["bottleneck_label"] = "已停用"
			continue

		# 3. 计算 7 维效率因子 y = a × b × c × d × e × m × s
		var tin := float(b["internal_temp_c"])
		var rin := float(b["internal_rad_msv"])
		var opt_min := float(def.get("opt_min", -15.0))
		var opt_max := float(def.get("opt_max", 45.0))
		var eff_t := 1.0
		if tin < opt_min:
			eff_t = clampf(1.0 - (opt_min - tin) / 45.0, 0.05, 1.0)
		elif tin > opt_max:
			eff_t = clampf(1.0 - (tin - opt_max) / 45.0, 0.05, 1.0)
		var rad_safe := float(def.get("rad_safe", 10.0))
		var eff_r := 1.0 if rin <= rad_safe else clampf(1.0 - (rin - rad_safe) / maxf(10.0, rad_safe * 2.5), 0.05, 1.0)
		var eff_env := 1.0
		if bool(def.get("uses_vis_spectrum", false)):
			eff_env = clampf(map.blk_em_vis[blk_id] / 240.0, 0.0, 1.35)

		# 确定配方输入输出（实验装配所按 selected_recipe 动态切换）
		var inputs: Dictionary = (def.get("inputs", {}) as Dictionary).duplicate()
		var outputs: Dictionary = (def.get("outputs", {}) as Dictionary).duplicate()
		if bool(def.get("is_tech_pack_lab", false)):
			var rec := data.get_tech_pack_recipe(str(b.get("selected_recipe", "sci_survey")))
			var rt := str(rec.get("unlock_tech", ""))
			if not rec.is_empty() and (rt.is_empty() or unlocked_techs.has(rt)):
				inputs = (rec.get("inputs", {}) as Dictionary).duplicate()
				outputs = (rec.get("outputs", {}) as Dictionary).duplicate()

		# 检查原料 m 与有限矿藏
		var eff_m := 1.0
		for k in inputs:
			if float(reg["resources"].get(k, 0.0)) < float(inputs[k]) * STEP_DAYS * 0.15:
				eff_m = 0.0
				break
		var req_dep := int(def.get("require_deposit", 0))
		if req_dep > 0:
			var rem_ore := map.get_rect_deposit_remaining(int(b["face"]), int(b["u"]), int(b["v"]), int(b["size"]), req_dep)
			if rem_ore <= 0.01:
				eff_m = 0.0
				b["mined_out"] = true

		b["eff_temp"] = snappedf(eff_t, 0.01)
		b["eff_rad"] = snappedf(eff_r, 0.01)
		b["eff_input"] = eff_m
		b["eff_env"] = snappedf(eff_env, 0.01)

		var y := float(b["eff_workers"]) * eff_t * eff_r * float(b["eff_power"]) * float(b["eff_water"]) * eff_m * eff_env
		b["efficiency"] = snappedf(y, 0.01)
		b["bottleneck_label"] = _describe_lowest_factor(b, def)

		if y < 0.75 and (not outputs.is_empty() or bool(def.get("is_research_institute", false))):
			if not worst_by_reg.has(rid):
				worst_by_reg[rid] = []
			(worst_by_reg[rid] as Array).append({"bid": bid, "name": b["name"], "eff": y, "reason": b["bottleneck_label"]})

		# 4. 执行资源转换产出（含采矿有限扣减）
		if y > 0.001 and (not inputs.is_empty() or not outputs.is_empty()):
			var scale := y * STEP_DAYS
			# 扣减输入
			var can_run := true
			for k in inputs:
				if float(reg["resources"].get(k, 0.0)) < float(inputs[k]) * scale:
					can_run = false
					break
			if can_run:
				for k in inputs:
					reg["resources"][k] = maxf(0.0, float(reg["resources"][k]) - float(inputs[k]) * scale)
				for k in outputs:
					var amt := float(outputs[k]) * scale
					if req_dep > 0:
						amt = map.extract_deposit(int(b["face"]), int(b["u"]), int(b["v"]), int(b["size"]), req_dep, amt)
					reg["resources"][k] = float(reg["resources"].get(k, 0.0)) + amt

		# 5. 科研所消费科技包推进研发（失联/延迟区先缓冲，复联同步汇入 §25.3！）
		if bool(def.get("is_research_institute", false)) and y > 0.01 and not active_research_id.is_empty():
			_step_research_institute(rid, reg, y * float(def.get("research_rate", 4.0)) * STEP_DAYS, p_day, p_events)

		# 6. 方舟船坞 4 阶段自动推进
		if bool(def.get("ark_builder", false)) and y > 0.05 and ark_progress < 100.0:
			ark_progress = minf(100.0, ark_progress + y * 5.5 * STEP_DAYS)
			ark_stage = mini(4, int(floor(ark_progress / 25.0)))

	# 写入每区最低效率 Top 3
	for rid in reg_mgr.region_order:
		var arr: Array = worst_by_reg.get(rid, [])
		arr.sort_custom(func(a, b): return float(a["eff"]) < float(b["eff"]))
		reg_mgr.regions[rid]["stats"]["worst_buildings"] = arr.slice(0, 3)


func _step_research_institute(p_rid: int, p_reg: Dictionary, p_rate: float, p_day: float, p_events: Array) -> void:
	if unlocked_techs.has(active_research_id):
		_advance_research_queue()
		return
	var tdef := data.get_tech(active_research_id)
	if tdef.is_empty():
		return
	var cost: Dictionary = tdef.get("cost", {})
	if not research_progress.has(active_research_id):
		research_progress[active_research_id] = {}
	var paid: Dictionary = research_progress[active_research_id]
	var is_realtime := p_rid == reg_mgr.capital_region_id or int(p_reg.get("link_fidelity", 0)) >= RegionManager.LINK_F2_SUMMARY
	var any_progress := false
	for pk in cost:
		var need_tot := float(cost[pk])
		var already := float(paid.get(pk, 0.0))
		if already >= need_tot - 0.001:
			continue
		var want := minf(p_rate, need_tot - already)
		var have := float(p_reg["resources"].get(pk, 0.0))
		var take := minf(have, want)
		if take > 0.0001:
			p_reg["resources"][pk] = have - take
			if is_realtime:
				paid[pk] = already + take
			else:
				var bkey := "%s|%s" % [active_research_id, str(pk)]
				p_reg["buffered_research"][bkey] = float(p_reg["buffered_research"].get(bkey, 0.0)) + take
			any_progress = true
	if any_progress and is_realtime:
		_check_tech_completed(active_research_id, p_day, p_events)


func _merge_buffered_research(p_bkey: String, p_amount: float) -> void:
	var parts := p_bkey.split("|")
	if parts.size() != 2:
		return
	var tid := parts[0]
	var pk := parts[1]
	if unlocked_techs.has(tid):
		return
	if not research_progress.has(tid):
		research_progress[tid] = {}
	research_progress[tid][pk] = float(research_progress[tid].get(pk, 0.0)) + p_amount
	var dummy: Array = []
	_check_tech_completed(tid, _last_sim_day, dummy)


func _check_tech_completed(p_tid: String, p_day: float, p_events: Array) -> void:
	if unlocked_techs.has(p_tid):
		return
	var tdef := data.get_tech(p_tid)
	var cost: Dictionary = tdef.get("cost", {})
	var paid: Dictionary = research_progress.get(p_tid, {})
	for pk in cost:
		if float(paid.get(pk, 0.0)) + 0.005 < float(cost[pk]):
			return
	unlock_tech_direct(p_tid, p_day)
	p_events.append({"kind": "tech_unlocked", "tech_id": p_tid, "name": str(tdef["name"])})
	_advance_research_queue()


func unlock_tech_direct(p_tid: String, p_day: float = 0.0) -> bool:
	var tdef := data.get_tech(p_tid)
	if tdef.is_empty() or unlocked_techs.has(p_tid):
		return false
	unlocked_techs[p_tid] = true
	if tdef.has("alert_tier"):
		alert_tier = maxi(alert_tier, int(tdef["alert_tier"]))
	if tdef.has("automation_stage"):
		automation_stage = maxi(automation_stage, int(tdef["automation_stage"]))
	if tdef.has("suit_tier"):
		suit_tier = maxi(suit_tier, int(tdef["suit_tier"]))
	if tdef.has("rehydrate_fail_rate"):
		current_rehydrate_fail_rate = minf(current_rehydrate_fail_rate, float(tdef["rehydrate_fail_rate"]))
	_log_chronicle(p_day, "科研突破：「%s」研发完成！" % str(tdef["name"]))
	return true


func set_active_research(p_tid: String) -> Dictionary:
	var tdef := data.get_tech(p_tid)
	if tdef.is_empty():
		return {"ok": false, "reason": "未知科技"}
	if unlocked_techs.has(p_tid):
		return {"ok": false, "reason": "该科技已解锁"}
	for req in tdef.get("prereqs", []):
		if not unlocked_techs.has(str(req)):
			return {"ok": false, "reason": "需先完成前置科技「%s」" % str(data.get_tech(str(req)).get("name", req))}
	active_research_id = p_tid
	return {"ok": true}


func _advance_research_queue() -> void:
	while not research_queue.is_empty():
		var nxt := str(research_queue.pop_front())
		if not unlocked_techs.has(nxt):
			active_research_id = nxt
			return
	active_research_id = ""


# ── 人口守恒、消耗、培育与脱水/唤醒呼吸核心（§10~11） ────────────

func _step_population_and_dehydration(p_day: float, _p_events: Array) -> void:
	for rid in reg_mgr.region_order:
		var reg: Dictionary = reg_mgr.regions[rid]
		if str(reg.get("status", "")) == "abandoned":
			continue
		var pop: Dictionary = reg["pop"]
		var inv: Dictionary = reg["resources"]
		var hcap := _region_housing_cap(rid)
		var vcap := _region_vault_cap(rid)
		pop["housing_cap"] = hcap
		pop["vault_cap"] = vcap

		# 1. 床位平衡（无家者优先入住新建空床位）
		var used_beds := int(pop["awake_housed"]) + int(pop["growing"])
		if int(pop["awake_homeless"]) > 0 and used_beds < hcap:
			var move_in := mini(int(pop["awake_homeless"]), hcap - used_beds)
			pop["awake_homeless"] = int(pop["awake_homeless"]) - move_in
			pop["awake_housed"] = int(pop["awake_housed"]) + move_in
		elif used_beds > hcap:
			var over := mini(int(pop["awake_housed"]), used_beds - hcap)
			pop["awake_housed"] = int(pop["awake_housed"]) - over
			pop["awake_homeless"] = int(pop["awake_homeless"]) + over

		var awake_total := int(pop["awake_housed"]) + int(pop["awake_homeless"]) + int(pop["growing"])

		# 2. 口粮与水消耗 + 个人缓存（水 1d / 口粮 3d）与断水/断粮伤亡
		if awake_total > 0:
			var food_need := float(awake_total) * 1.0 * STEP_DAYS
			var water_need := float(awake_total) * 0.02 * STEP_DAYS
			# 口粮
			if float(inv.get("food", 0.0)) >= food_need:
				inv["food"] = float(inv["food"]) - food_need
				pop["food_cache_days"] = minf(3.0, float(pop["food_cache_days"]) + STEP_DAYS * 2.0)
				pop["starve_days"] = maxf(0.0, float(pop["starve_days"]) - STEP_DAYS * 3.0)
			else:
				inv["food"] = 0.0
				pop["food_cache_days"] = maxf(0.0, float(pop["food_cache_days"]) - STEP_DAYS)
				if float(pop["food_cache_days"]) <= 0.01:
					pop["starve_days"] = float(pop["starve_days"]) + STEP_DAYS
					if float(pop["starve_days"]) >= 15.0:
						_kill_region_awake(reg, maxi(1, int(ceil(float(awake_total) * 0.06 * STEP_DAYS))), "starvation")
			# 饮水（优先由水网补足，不足再取本地桶装水库存）
			var water_from_net := minf(water_need, float(reg["stats"].get("water_gen_m3", 0.0)) * STEP_DAYS)
			var rem_w := maxf(0.0, water_need - water_from_net)
			if rem_w <= 0.0001 or float(inv.get("water", 0.0)) >= rem_w:
				inv["water"] = maxf(0.0, float(inv.get("water", 0.0)) - rem_w)
				pop["water_cache_days"] = minf(1.0, float(pop["water_cache_days"]) + STEP_DAYS * 3.0)
				pop["thirst_days"] = maxf(0.0, float(pop["thirst_days"]) - STEP_DAYS * 4.0)
			else:
				inv["water"] = 0.0
				pop["water_cache_days"] = maxf(0.0, float(pop["water_cache_days"]) - STEP_DAYS)
				if float(pop["water_cache_days"]) <= 0.01:
					pop["thirst_days"] = float(pop["thirst_days"]) + STEP_DAYS
					if float(pop["thirst_days"]) >= 0.5:
						_kill_region_awake(reg, maxi(1, int(ceil(float(awake_total) * 0.45 * STEP_DAYS))), "thirst")

		# 3. 培育所增长（10 天成长为成年劳动力，床位满自动暂停）
		var growth_rate := 0.0
		for bid in buildings:
			var b: Dictionary = buildings[bid]
			if int(b["region_id"]) == rid and not bool(b["damaged"]) and not bool(b["under_construction"]) and bool(b["enabled"]):
				var pg := float(data.get_building(str(b["type_id"])).get("pop_growth_per_day", 0.0))
				if pg > 0.0:
					growth_rate += pg * float(b["efficiency"])
		if growth_rate > 0.0 and (int(pop["awake_housed"]) + int(pop["growing"])) < hcap:
			pop["growing_progress"] = float(pop["growing_progress"]) + growth_rate * STEP_DAYS
			while float(pop["growing_progress"]) >= 1.0 and (int(pop["awake_housed"]) + int(pop["growing"])) < hcap:
				pop["growing_progress"] = float(pop["growing_progress"]) - 1.0
				pop["growing"] = int(pop["growing"]) + 1
				historical_total_pop += 1
		# 成长中人口按平均 10 天转正为成年居民
		if int(pop["growing"]) > 0:
			var grad := float(pop["growing"]) * (STEP_DAYS / 10.0)
			pop["growing_progress"] = float(pop["growing_progress"]) + grad * 0.0
			if _det_roll(rid, int(p_day * 180.0), grad):
				pop["growing"] = int(pop["growing"]) - 1
				pop["awake_housed"] = int(pop["awake_housed"]) + 1

		# 4. 脱水龟缩令 & 浸泡唤醒令（真实吞吐、0.04/0.05 水量守恒、3h 耗时与唤醒失败率！）
		var deh_cap_h := 0.0
		var reh_cap_h := 0.0
		for bid in buildings:
			var b: Dictionary = buildings[bid]
			if int(b["region_id"]) != rid or bool(b["damaged"]) or bool(b["under_construction"]) or not bool(b["enabled"]):
				continue
			var def := data.get_building(str(b["type_id"]))
			var dr := float(def.get("dehydrate_rate_per_hour", 0.0))
			if dr > 0.0:
				if bool(b.get("electric_upgraded", false)):
					dr = float(def.get("electric_dehydrate_rate_per_hour", dr))
				deh_cap_h += dr * float(b["efficiency"])
			var rr := float(def.get("rehydrate_rate_per_hour", 0.0))
			if rr > 0.0 and float(b["internal_temp_c"]) >= float(def.get("rehydrate_min_temp_c", 5.0)):
				if bool(b.get("electric_upgraded", false)):
					rr = float(def.get("electric_rehydrate_rate_per_hour", rr))
				var reff := float(b["eff_power"]) if bool(def.get("unmanned_rehydrate", false)) else float(b["efficiency"])
				reh_cap_h += rr * reff

		# 执行龟缩令
		var t_ord: Dictionary = reg["turtle_order"]
		if bool(t_ord.get("active", false)) and deh_cap_h > 0.01:
			var cur_awake := int(pop["awake_housed"]) + int(pop["awake_homeless"])
			var target_a := maxi(0, int(t_ord.get("target_awake", 10)))
			var want_deh := maxi(0, cur_awake - target_a)
			var vault_free := maxi(0, vcap - int(pop["dry_bodies"]))
			var step_n := mini(want_deh, mini(vault_free, maxi(1, int(floor(deh_cap_h * STEP_HOURS + 0.5)))))
			if step_n > 0 and want_deh > 0 and vault_free > 0:
				var from_homeless := mini(step_n, int(pop["awake_homeless"]))
				var from_housed := mini(step_n - from_homeless, int(pop["awake_housed"]))
				var done_n := from_homeless + from_housed
				pop["awake_homeless"] = int(pop["awake_homeless"]) - from_homeless
				pop["awake_housed"] = int(pop["awake_housed"]) - from_housed
				pop["dry_bodies"] = int(pop["dry_bodies"]) + done_n
				inv["water"] = float(inv.get("water", 0.0)) + float(done_n) * 0.04
			if want_deh <= 0:
				t_ord["active"] = false

		# 执行唤醒令
		var w_ord: Dictionary = reg["wake_order"]
		if bool(w_ord.get("active", false)) and reh_cap_h > 0.01 and int(pop["dry_bodies"]) > 0:
			var cur_awake := int(pop["awake_housed"]) + int(pop["awake_homeless"])
			var tgt := int(w_ord.get("target_awake", -1))
			var want_wake := int(pop["dry_bodies"]) if tgt < 0 else maxi(0, tgt - cur_awake)
			var bed_room := maxi(0, hcap - (int(pop["awake_housed"]) + int(pop["growing"])))
			if not bool(w_ord.get("force_over_beds", false)):
				want_wake = mini(want_wake, bed_room)
			var step_w := mini(want_wake, mini(int(pop["dry_bodies"]), maxi(1, int(floor(reh_cap_h * STEP_HOURS + 0.5)))))
			var water_need_w := float(step_w) * 0.05
			if step_w > 0 and float(inv.get("water", 0.0)) >= water_need_w:
				inv["water"] = float(inv["water"]) - water_need_w
				pop["dry_bodies"] = int(pop["dry_bodies"]) - step_w
				var failed := 0
				for k in step_w:
					if _det_roll(rid * 97 + k, int(p_day * 1000.0), current_rehydrate_fail_rate):
						failed += 1
				var ok_n := step_w - failed
				deaths_by_cause["rehydrate_fail"] = int(deaths_by_cause["rehydrate_fail"]) + failed
				var to_bed := mini(ok_n, bed_room)
				pop["awake_housed"] = int(pop["awake_housed"]) + to_bed
				pop["awake_homeless"] = int(pop["awake_homeless"]) + (ok_n - to_bed)
			if want_wake <= 0 or int(pop["dry_bodies"]) <= 0:
				w_ord["active"] = false

		# 5. 无家者直接暴露于室外环境伤亡（§10.4）
		if int(pop["awake_homeless"]) > 0:
			var blk_id := int(reg["center_block_id"])
			var te := map.blk_temp_c[blk_id]
			var re := map.blk_rad_msv[blk_id]
			if te < -10.0 or te > 45.0 or re > 8.0:
				var cause := "cold" if te < -10.0 else ("heat" if te > 45.0 else "radiation")
				if _det_roll(rid + 555, int(p_day * 180.0), 0.25 * STEP_DAYS * float(pop["awake_homeless"])):
					pop["awake_homeless"] = maxi(0, int(pop["awake_homeless"]) - 1)
					deaths_by_cause[cause] = int(deaths_by_cause[cause]) + 1


func _step_command_center_and_relocate(p_day: float, p_events: Array) -> void:
	var cap := reg_mgr.get_capital()
	if cap.is_empty():
		return
	# 指挥中心最高优先级强制补给（极低消耗：5 指挥员 + 供应员，第 12.4 节）
	var cc_people := cc_awake_commanders + cc_suppliers_assigned
	var f_need := float(cc_people) * 0.25 * STEP_DAYS
	var w_need := float(cc_people) * 0.008 * STEP_DAYS
	# 从首都优先补充储备舱至目标水位
	if cc_supplier_mode != "standby" or cc_suppliers_assigned > 0:
		for pair in [["food", 140.0], ["water", 45.0], ["fuel", 35.0]]:
			var rk: String = pair[0]
			var tgt: float = pair[1]
			var want := maxf(0.0, tgt - float(cc_reserves.get(rk, 0.0)))
			var have := float(cap["resources"].get(rk, 0.0))
			if want > 0.1 and have > 0.1:
				var take := minf(want, minf(have, 8.0 * STEP_DAYS))
				cap["resources"][rk] = have - take
				cc_reserves[rk] = float(cc_reserves.get(rk, 0.0)) + take
	if float(cc_reserves.get("food", 0.0)) >= f_need:
		cc_reserves["food"] = float(cc_reserves["food"]) - f_need
	elif cc_awake_commanders > 0 and _det_roll(901, int(p_day * 180.0), 0.12 * STEP_DAYS):
		cc_awake_commanders -= 1
		deaths_by_cause["starvation"] = int(deaths_by_cause["starvation"]) + 1
	if float(cc_reserves.get("water", 0.0)) >= w_need:
		cc_reserves["water"] = float(cc_reserves["water"]) - w_need
	elif cc_awake_commanders > 0 and _det_roll(902, int(p_day * 180.0), 0.45 * STEP_DAYS):
		cc_awake_commanders -= 1
		deaths_by_cause["thirst"] = int(deaths_by_cause["thirst"]) + 1

	# 火种重启培育完成判定（3 天培育 5 名成年先驱者，§27.2）
	if cc_reboot_in_progress_until > 0.0 and p_day >= cc_reboot_in_progress_until:
		cc_reboot_in_progress_until = -1.0
		cap["pop"]["awake_housed"] = int(cap["pop"]["awake_housed"]) + 5
		historical_total_pop += 5
		_log_chronicle(p_day, "指挥中心火种培育舱完成周期：5 名先驱者走出中枢重建文明！")
		p_events.append({"kind": "cc_reboot_complete"})

	# 迁都指挥车队推进（§9.4）
	if bool(relocate_convoy.get("active", false)):
		if not bool(relocate_convoy.get("sheltering", false)):
			relocate_convoy["progress"] = float(relocate_convoy["progress"]) + STEP_HOURS / maxf(1.0, float(relocate_convoy["eta_hours"]))
			if float(relocate_convoy["progress"]) >= 1.0:
				var old_rid := int(relocate_convoy["from_rid"])
				var new_rid := int(relocate_convoy["to_rid"])
				var new_cc_bid := int(relocate_convoy["target_cc_bid"])
				if buildings.has(cc_bid):
					buildings[cc_bid]["type_id"] = "region_hub"
					buildings[cc_bid]["name"] = "旧都枢纽"
				if buildings.has(new_cc_bid):
					buildings[new_cc_bid]["type_id"] = "command_center"
					buildings[new_cc_bid]["name"] = "文明指挥中心"
					if not (buildings[new_cc_bid]["modules"] as Array).has("stove"):
						(buildings[new_cc_bid]["modules"] as Array).append("stove")
				reg_mgr.regions[old_rid]["is_capital"] = false
				reg_mgr.regions[new_rid]["is_capital"] = true
				reg_mgr.regions[new_rid]["hub_bid"] = new_cc_bid
				reg_mgr.capital_region_id = new_rid
				cc_bid = new_cc_bid
				map.mark_capital_block(int(reg_mgr.regions[new_rid]["center_block_id"]))
				relocate_convoy.clear()
				_log_chronicle(p_day, "迁都圆满完成！新首都设于「%s」。" % str(reg_mgr.regions[new_rid]["name"]))


func start_relocate_capital(p_target_rid: int, p_day: float) -> Dictionary:
	if bool(relocate_convoy.get("active", false)):
		return {"ok": false, "reason": "迁都指挥车队已在途（进度 %.0f%%）" % (float(relocate_convoy.get("progress", 0.0)) * 100.0)}
	if p_target_rid == reg_mgr.capital_region_id:
		return {"ok": false, "reason": "该区域已是当前首都"}
	var dst := reg_mgr.get_region(p_target_rid)
	var src := reg_mgr.get_capital()
	if dst.is_empty() or src.is_empty() or str(dst.get("status", "")) != "active":
		return {"ok": false, "reason": "目标区域未处于正常运转状态"}
	if int(dst.get("link_fidelity", 0)) == RegionManager.LINK_LOST:
		return {"ok": false, "reason": "目标区域与首都已失联，须先修通干线方可迁都"}
	var hub_bid := int(dst.get("hub_bid", -1))
	if not buildings.has(hub_bid) or bool(buildings[hub_bid].get("damaged", false)):
		return {"ok": false, "reason": "目标区域枢纽未就绪"}
	var cost := {"steel": 30.0, "stone": 40.0}
	for k in cost:
		if float(dst["resources"].get(k, 0.0)) + float(src["resources"].get(k, 0.0)) < float(cost[k]):
			return {"ok": false, "reason": "两地合计材料不足（迁都改装指挥中枢需 30t 钢 + 40t 石材）"}
	for k in cost:
		var need := float(cost[k])
		var take_d := minf(need, float(dst["resources"].get(k, 0.0)))
		dst["resources"][k] = float(dst["resources"].get(k, 0.0)) - take_d
		src["resources"][k] = maxf(0.0, float(src["resources"].get(k, 0.0)) - (need - take_d))
	var dist_km := maxf(1.2, CubeSphereMap.tile_distance_meters(int(src["center_tid"]), int(dst["center_tid"])) / 1000.0)
	var eta_h := clampf(dist_km / 8.0, 2.0, 36.0)
	relocate_convoy = {
		"active": true,
		"from_rid": int(src["id"]),
		"to_rid": p_target_rid,
		"target_cc_bid": hub_bid,
		"progress": 0.0,
		"eta_hours": eta_h,
		"sheltering": false,
	}
	_log_chronicle(p_day, "迁都指挥车队从「%s」启程前往「%s」（预计 %.1f 小时抵达）。" % [str(src["name"]), str(dst["name"]), eta_h])
	return {"ok": true, "eta_hours": eta_h}


func _step_stress_and_damage(p_day: float, p_events: Array) -> void:
	for bid in buildings:
		var b: Dictionary = buildings[bid]
		if bool(b["under_construction"]) or bool(b["damaged"]) or bool(b["abandoned"]):
			b["casualties_active"] = false
			continue
		var def := data.get_building(str(b["type_id"]))
		var tin := float(b["internal_temp_c"])
		var rin := float(b["internal_rad_msv"])
		var dmin := float(b["dmg_min_inst"])
		var dmax := float(b["dmg_max_inst"])
		var rdmg := float(b["rad_dmg_inst"])
		var hmin := float(def.get("human_min", -8.0))
		var hmax := float(def.get("human_max", 45.0))
		var rsafe := float(def.get("rad_safe", 10.0))

		# F7 耐受余量 & 越线倒计时
		var m_cold := tin - dmin
		var m_hot := dmax - tin
		var margin := minf(m_cold, m_hot)
		b["tolerance_margin_c"] = snappedf(margin, 0.1)
		var rate_h := float(b.get("temp_rate_per_h", 0.0))
		if rate_h < -0.15:
			b["hours_to_threshold"] = snappedf(maxf(0.0, (tin - dmin) / (-rate_h)), 0.1)
		elif rate_h > 0.15:
			b["hours_to_threshold"] = snappedf(maxf(0.0, (dmax - tin) / rate_h), 0.1)
		else:
			b["hours_to_threshold"] = -1.0

		var rid := int(b["region_id"])
		var reg := reg_mgr.get_region(rid)
		var is_vault := int(def.get("vault_cap", 0)) > 0

		# ② 伤亡段（室内温度或辐射超出人体耐受区间，干体仓库按 70°C / 20× 辐射判定！）
		var cas := false
		if is_vault:
			if not reg.is_empty() and int(reg["pop"]["dry_bodies"]) > 0 and (tin > 70.0 or rin > 60.0):
				cas = true
				var d_cnt := mini(int(reg["pop"]["dry_bodies"]), maxi(1, int(ceil(float(reg["pop"]["dry_bodies"]) * 0.08 * STEP_DAYS))))
				reg["pop"]["dry_bodies"] = int(reg["pop"]["dry_bodies"]) - d_cnt
				var cause := "heat" if tin > 70.0 else "radiation"
				deaths_by_cause[cause] = int(deaths_by_cause[cause]) + d_cnt
		else:
			var ppl_inside := int(b["assigned_workers"]) + (int(def.get("housing", 0)) if int(def.get("housing", 0)) > 0 else 0)
			if ppl_inside > 0 and (tin < hmin or tin > hmax or rin > rsafe * 1.8):
				cas = true
				var cause := "cold" if tin < hmin else ("heat" if tin > hmax else "radiation")
				if not reg.is_empty() and _det_roll(bid, int(p_day * 180.0), 0.35 * STEP_DAYS * float(maxi(1, ppl_inside / 4))):
					_kill_region_awake(reg, 1, cause)
		b["casualties_active"] = cas

		# ③ 结构损坏段（超出该建筑实例带波动的阈值）
		if tin < dmin or tin > dmax or rin > rdmg:
			b["damaged"] = true
			b["repair_paid"] = false
			b["repair_progress"] = 0.0
			b["efficiency"] = 0.0
			_cycle_damaged_count += 1
			if bool(def.get("is_hub", false)) and not reg.is_empty():
				reg["status"] = "hub_damaged"
			# 易损品损毁、耐久品留存废墟；非干体建筑室内清醒人员死亡
			if not is_vault and not reg.is_empty():
				var kill_n := mini(int(b["assigned_workers"]), 4)
				if kill_n > 0:
					_kill_region_awake(reg, kill_n, "building_damage")
				# 仓库损坏时按易损/耐久分类结算区域部分物资损失
				if bool(def.get("is_warehouse", false)):
					var salv: Dictionary = {}
					for k in data.storable_resource_ids:
						if k == "dry_body":
							continue
						var amt := float(reg["resources"].get(k, 0.0)) * 0.25
						if amt <= 0.1:
							continue
						var dur := data.get_resource_durability(k)
						if dur == "fragile" or dur == "liquid":
							reg["resources"][k] = maxf(0.0, float(reg["resources"][k]) - amt)
						elif dur == "durable":
							reg["resources"][k] = maxf(0.0, float(reg["resources"][k]) - amt)
							salv[k] = snappedf(amt, 0.1)
					b["ruin_durable_salvage"] = salv
			_log_chronicle(p_day, "[%s] 「%s」因极端环境（%.1f°C / %.1f mSv/h）结构损坏停运！" % [str(reg.get("name", "")), str(b["name"]), tin, rin])
			p_events.append({"kind": "building_damaged", "region_id": rid, "bid": bid})


func _kill_region_awake(p_reg: Dictionary, p_count: int, p_cause: String) -> void:
	var pop: Dictionary = p_reg["pop"]
	var n := p_count
	var from_hl := mini(n, int(pop["awake_homeless"]))
	pop["awake_homeless"] = int(pop["awake_homeless"]) - from_hl
	n -= from_hl
	var from_h := mini(n, int(pop["awake_housed"]))
	pop["awake_housed"] = int(pop["awake_housed"]) - from_h
	n -= from_h
	var from_g := mini(n, int(pop["growing"]))
	pop["growing"] = int(pop["growing"]) - from_g
	var actual := from_hl + from_h + from_g
	if actual > 0:
		deaths_by_cause[p_cause] = int(deaths_by_cause.get(p_cause, 0)) + actual


# ── 指挥中心操作、龟缩/唤醒、干线、探险、卫星、迁都 API ─────────

func set_commander_dehydrated_count(p_dehydrated: int) -> Dictionary:
	var total := cc_awake_commanders + cc_dehydrated_commanders
	var target_d := clampi(p_dehydrated, 0, maxi(0, total - 1)) # 强制 5 留 1！
	var delta := target_d - cc_dehydrated_commanders
	if delta > 0:
		cc_awake_commanders -= delta
		cc_dehydrated_commanders += delta
		cc_reserves["water"] = float(cc_reserves.get("water", 0.0)) + float(delta) * 0.04
	elif delta < 0:
		var wake := -delta
		var wneed := float(wake) * 0.05
		if float(cc_reserves.get("water", 0.0)) < wneed:
			return {"ok": false, "reason": "指挥中心储备舱水量不足以唤醒指挥员"}
		if buildings.has(cc_bid) and float(buildings[cc_bid]["internal_temp_c"]) < 5.0:
			return {"ok": false, "reason": "指挥中心内温低于 5°C，无法浸泡唤醒"}
		cc_reserves["water"] = float(cc_reserves["water"]) - wneed
		cc_dehydrated_commanders -= wake
		cc_awake_commanders += wake
	return {"ok": true, "awake": cc_awake_commanders, "dehydrated": cc_dehydrated_commanders}


func set_cc_suppliers(p_count: int, p_mode: String) -> Dictionary:
	var cap := reg_mgr.get_capital()
	var target := clampi(p_count, 0, 10)
	var delta := target - cc_suppliers_assigned
	if not cap.is_empty():
		if delta > 0:
			var avail := int(cap["pop"]["awake_housed"]) + int(cap["pop"]["awake_homeless"])
			var take := mini(delta, avail)
			var fh := mini(take, int(cap["pop"]["awake_housed"]))
			cap["pop"]["awake_housed"] = int(cap["pop"]["awake_housed"]) - fh
			cap["pop"]["awake_homeless"] = int(cap["pop"]["awake_homeless"]) - (take - fh)
			cc_suppliers_assigned += take
		elif delta < 0:
			var ret := -delta
			cc_suppliers_assigned -= ret
			cap["pop"]["awake_housed"] = int(cap["pop"]["awake_housed"]) + ret
	if p_mode in ["cc_supply", "emergency_haul", "emergency_repair", "standby"]:
		cc_supplier_mode = p_mode
	return {"ok": true, "assigned": cc_suppliers_assigned, "mode": cc_supplier_mode}


func trigger_cc_reboot(p_day: float) -> Dictionary:
	if cc_awake_commanders <= 0 or (buildings.has(cc_bid) and bool(buildings[cc_bid]["damaged"])):
		return {"ok": false, "reason": "指挥中心已失效"}
	if cc_reboot_in_progress_until > 0.0:
		return {"ok": false, "reason": "火种培育舱已在运行中"}
	if p_day < cc_reboot_cooldown_until:
		return {"ok": false, "reason": "重启冷却中（还剩 %.0f 天）" % (cc_reboot_cooldown_until - p_day)}
	var ext_awake := get_total_external_awake()
	if ext_awake >= 5:
		return {"ok": false, "reason": "仅当外部清醒人口低于 5 人时才可启动火种重启（防刷人）"}
	if float(cc_reserves.get("food", 0.0)) < 20.0 or float(cc_reserves.get("water", 0.0)) < 6.0:
		return {"ok": false, "reason": "指挥中心战略储备不足（需 ≥20 口粮与 ≥6m³ 水）"}
	cc_reserves["food"] = float(cc_reserves["food"]) * 0.5
	cc_reserves["water"] = float(cc_reserves["water"]) * 0.5
	cc_reboot_in_progress_until = p_day + 3.0
	cc_reboot_cooldown_until = p_day + 30.0
	_log_chronicle(p_day, "启动火种重启程序：分割半数战略储备，3 天后培育 5 名先驱者。")
	return {"ok": true}


func issue_turtle_order(p_rid: int, p_target_awake: int, p_keep_classes: Array, p_overflow_rid: int = -1) -> Dictionary:
	var reg := reg_mgr.get_region(p_rid)
	if reg.is_empty():
		return {"ok": false, "reason": "区域不存在"}
	var cur_awake := int(reg["pop"]["awake_housed"]) + int(reg["pop"]["awake_homeless"])
	var want := maxi(0, cur_awake - p_target_awake)
	var vfree := maxi(0, _region_vault_cap(p_rid) - int(reg["pop"]["dry_bodies"]))
	var deh_h := _region_dehydrate_rate_h(p_rid)
	if deh_h <= 0.01:
		return {"ok": false, "reason": "本区尚无可用脱水设施"}
	reg["turtle_order"] = {
		"active": true,
		"target_awake": maxi(0, p_target_awake),
		"keep_classes": p_keep_classes.duplicate(),
		"overflow_region_id": p_overflow_rid,
	}
	reg["wake_order"]["active"] = false
	# 手动下达龟缩令给予 24h 临时人工优先保护，防自动化立刻切回常态撤销玩家指令（§23.4）
	if str(reg.get("manual_override_kind", "")) != "locked":
		reg["manual_override_kind"] = "temp"
		reg["manual_override_until_day"] = _last_sim_day + 1.5
	var eta_h := float(mini(want, vfree)) / maxf(1.0, deh_h)
	var warn := ""
	if p_target_awake == 0 and not _region_has_active_type(p_rid, "auto_rehydrator") and p_rid != reg_mgr.capital_region_id:
		warn = "警告：保留 0 人且无自动浸泡站，后续须由外部派人唤醒！"
	elif vfree < want:
		warn = "提示：脱水仓空位仅余 %d（缺口 %d 人将保持清醒）" % [vfree, want - vfree]
	return {"ok": true, "eta_hours": snappedf(eta_h, 0.2), "warning": warn}


func issue_wake_order(p_rid: int, p_target_awake: int = -1, p_force_over_beds: bool = false) -> Dictionary:
	var reg := reg_mgr.get_region(p_rid)
	if reg.is_empty():
		return {"ok": false, "reason": "区域不存在"}
	if _region_rehydrate_rate_h(p_rid) <= 0.01:
		return {"ok": false, "reason": "本区尚无可用浸泡设施（或内温低于 5°C）"}
	reg["wake_order"] = {"active": true, "target_awake": p_target_awake, "force_over_beds": p_force_over_beds}
	reg["turtle_order"]["active"] = false
	if str(reg.get("manual_override_kind", "")) != "locked":
		reg["manual_override_kind"] = "temp"
		reg["manual_override_until_day"] = _last_sim_day + 1.5
	return {"ok": true}


func launch_satellite(p_pad_bid: int, p_sat_kind: String, p_day: float) -> Dictionary:
	if not buildings.has(p_pad_bid):
		return {"ok": false, "reason": "发射场不存在"}
	var b: Dictionary = buildings[p_pad_bid]
	if bool(b["damaged"]) or bool(b["under_construction"]) or not bool(b["enabled"]):
		return {"ok": false, "reason": "发射场未就绪"}
	if not p_sat_kind in ["weather", "survey", "comm", "telescope"]:
		return {"ok": false, "reason": "未知卫星类型"}
	var blk_id := CubeSphereMap.block_id_of(int(b["face"]), int(b["u"]), int(b["v"]))
	if map.blk_rad_msv[blk_id] > 20.0:
		return {"ok": false, "reason": "当前强辐射窗口不适宜发射火箭"}
	var reg := reg_mgr.get_region(int(b["region_id"]))
	var cost := {"super_alloy": 24.0, "compute_chip": 8.0, "fuel": 35.0, "optics_kit": 6.0}
	for k in cost:
		if float(reg["resources"].get(k, 0.0)) < float(cost[k]):
			return {"ok": false, "reason": "火箭载荷材料不足（缺 %s）" % str(data.get_resource(k).get("name", k))}
	for k in cost:
		reg["resources"][k] = float(reg["resources"][k]) - float(cost[k])
	satellites[p_sat_kind] = int(satellites[p_sat_kind]) + 1
	if int(satellites["weather"]) >= 3:
		map.satellite_weather_active = true
	if int(satellites["survey"]) >= 2:
		map.satellite_survey_active = true
	_log_chronicle(p_day, "火箭发射成功！「%s」卫星入轨（当前该类星座：%d 颗）。" % [p_sat_kind, int(satellites[p_sat_kind])])
	return {"ok": true, "count": int(satellites[p_sat_kind])}


func launch_interstellar_ark(p_day: float) -> Dictionary:
	if ark_progress < 99.9:
		return {"ok": false, "reason": "方舟船坞尚未完成 4 阶段总装（当前 %.0f%%）" % ark_progress}
	var tot_dry := get_total_dry_bodies()
	if tot_dry + get_total_external_awake() < 20:
		return {"ok": false, "reason": "需准备足够火种干体方可启航"}
	victory_type = "interstellar_escape"
	_log_chronicle(p_day, "星际逃离方舟点火升空！文明摆脱三体混沌引力，驶向星海！")
	return {"ok": true}


func plan_new_region_with_trunk(p_from_rid: int, p_target_tid: int, p_name: String,
		p_hub_level: int, p_trunk_type: String, p_day: float) -> Dictionary:
	var from_reg := reg_mgr.get_region(p_from_rid)
	if from_reg.is_empty():
		return {"ok": false, "reason": "出发区域不存在"}
	var tblk := CubeSphereMap.block_id_of_tid(p_target_tid)
	if not map.is_block_explored(tblk):
		return {"ok": false, "reason": "目标气候块尚未勘探（请先派探险队）"}
	var chk := reg_mgr.can_place_region(p_target_tid, p_hub_level)
	if not bool(chk["ok"]):
		return chk
	var path := map.find_block_path(int(from_reg["center_block_id"]), tblk, unlocked_techs.has("l3b_rail_autonomy"), 220)
	if path.size() < 2:
		return {"ok": false, "reason": "无法从出发区规划陆路干线至目标点"}
	var tdef := data.get_trunk(p_trunk_type)
	var cpb: Dictionary = tdef.get("cost_per_block", {})
	var mult := float(path.size())
	for k in cpb:
		var need := float(cpb[k]) * mult + (24.0 if k == "stone" else 0.0)
		if float(from_reg["resources"].get(k, 0.0)) < need:
			return {"ok": false, "reason": "出发区干线与建城材料不足（缺 %s）" % str(data.get_resource(k).get("name", k))}
	for k in cpb:
		from_reg["resources"][k] = maxf(0.0, float(from_reg["resources"][k]) - float(cpb[k]) * mult)
	var plan := {"name": p_name, "target_tid": p_target_tid, "hub_level": p_hub_level, "from_rid": p_from_rid}
	var tr_res := infra.create_trunk(p_from_rid, -1, p_trunk_type, path, data, instant_build_mode, plan)
	if bool(tr_res["ok"]) and instant_build_mode:
		_complete_new_region_from_trunk(int(tr_res["trunk_id"]), plan, p_day)
	return tr_res


func _complete_new_region_from_trunk(p_trunk_id: int, p_plan: Dictionary, p_day: float) -> void:
	if p_plan.is_empty():
		return
	var target_tid := int(p_plan["target_tid"])
	var lvl := int(p_plan.get("hub_level", 1))
	var from_rid := int(p_plan.get("from_rid", reg_mgr.capital_region_id))
	var r_res := reg_mgr.create_region(str(p_plan.get("name", "新拓区")), target_tid, -1, lvl, false, p_day, from_rid, data)
	if not bool(r_res["ok"]):
		return
	var new_rid := int(r_res["region_id"])
	var new_reg := reg_mgr.get_region(new_rid)
	var c := CubeSphereMap.id_to_tile(target_tid)
	var hub_res := _create_building_internal("region_hub", new_rid, c.x, c.y - 6, c.z - 6, true)
	new_reg["hub_bid"] = int(hub_res["bid"])
	(buildings[int(hub_res["bid"])]["modules"] as Array).append("stove")
	# 建设队 6 人成为新区域首批拓荒居民（从母区抽调）
	var from_reg := reg_mgr.get_region(from_rid)
	var pioneers := mini(6, maxi(0, int(from_reg["pop"]["awake_housed"]) - 6)) if not from_reg.is_empty() else 0
	if pioneers > 0:
		from_reg["pop"]["awake_housed"] = int(from_reg["pop"]["awake_housed"]) - pioneers
		new_reg["pop"]["awake_housed"] = pioneers
	new_reg["resources"]["food"] = 60.0
	new_reg["resources"]["water"] = 20.0
	new_reg["resources"]["stone"] = 60.0
	new_reg["resources"]["fuel"] = 25.0
	if infra.trunks.has(p_trunk_id):
		infra.trunks[p_trunk_id]["to_region_id"] = new_rid
		infra.trunks[p_trunk_id]["found_region_plan"] = {}
	_log_chronicle(p_day, "干线贯通！新区域「%s」正式建城并接入文明网络。" % str(new_reg["name"]))


func _handle_infra_event(p_ev: Dictionary, p_day: float, p_sky: SkyModel, p_out: Array) -> void:
	var kind := str(p_ev.get("kind", ""))
	if kind == "trunk_completed":
		var plan: Dictionary = p_ev.get("found_region_plan", {})
		if not plan.is_empty():
			_complete_new_region_from_trunk(int(p_ev["trunk_id"]), plan, p_day)
	elif kind == "expedition_returned":
		var loot: Dictionary = p_ev.get("ruin_loot", {})
		if not loot.is_empty():
			var reg := reg_mgr.get_region(int(p_ev["region_id"]))
			if not reg.is_empty():
				for k in loot.get("durable_salvage", {}):
					reg["resources"][k] = float(reg["resources"].get(k, 0.0)) + float(loot["durable_salvage"][k])
			if bool(loot.get("has_obs_archive", false)):
				p_sky.archive_obs_bonus = minf(0.45, p_sky.archive_obs_bonus + 0.18)
				p_sky.invalidate_forecast()
				_log_chronicle(p_day, "探险队从「%s」发掘出前代观测档案！轨道预报初值误差大幅降低。" % str(loot["name"]))
			if bool(loot.get("has_tech_fragments", false)) and not reg.is_empty():
				reg["resources"]["sci_survey"] = float(reg["resources"].get("sci_survey", 0.0)) + 6.0
				reg["resources"]["sci_mech"] = float(reg["resources"].get("sci_mech", 0.0)) + 4.0
	p_out.append(p_ev)


# ── 指令回执执行器（供信使与定时指令到达后按当时状态校验 §8.3） ─────

func _execute_delivered_command(p_rid: int, p_cmd: Dictionary) -> Dictionary:
	var action := str(p_cmd.get("action", ""))
	var params: Dictionary = p_cmd.get("params", {})
	match action:
		"place_building":
			return place_building(str(params["type_id"]), int(params["tid"]), p_rid, _last_sim_day)
		"set_mode":
			var ok := reg_mgr.apply_mode(p_rid, str(params["mode_id"]), _last_sim_day, true, str(params.get("override_kind", "temp")), float(params.get("override_hours", 12.0)))
			return {"ok": ok, "reason": "模式已切换" if ok else "无效模式"}
		"set_priority_order":
			return {"ok": reg_mgr.set_priority_order(p_rid, params.get("order", [])), "reason": "优先级已更新"}
		"set_automation_rules":
			return {"ok": reg_mgr.set_automation_rules(p_rid, params.get("rules", []), automation_stage), "reason": "自动预案已更新"}
		"turtle_order":
			return issue_turtle_order(p_rid, int(params.get("target_awake", 10)), params.get("keep_classes", []), int(params.get("overflow_rid", -1)))
		"wake_order":
			return issue_wake_order(p_rid, int(params.get("target_awake", -1)), bool(params.get("force_over_beds", false)))
		"install_module":
			return install_module(int(params["bid"]), str(params["module_id"]))
		"demolish_building":
			return demolish_building(int(params["bid"]), str(params.get("housing_mode", "transfer")))
		"place_tile_infra":
			var res := infra.place_tile_infra(int(params["tid"]), p_rid, str(params["infra_id"]), data)
			if bool(res["ok"]):
				var reg := reg_mgr.get_region(p_rid)
				for k in res.get("cost", {}):
					reg["resources"][k] = maxf(0.0, float(reg["resources"].get(k, 0.0)) - float(res["cost"][k]))
			return res
	return {"ok": false, "reason": "未知指令: %s" % action}


func _build_region_snapshot(p_rid: int, p_full: bool) -> Dictionary:
	var reg := reg_mgr.get_region(p_rid)
	if reg.is_empty():
		return {}
	var blk_id := int(reg["center_block_id"])
	var has_t := map.has_quantitative_temp(blk_id) and alert_tier >= 1
	var has_r := map.has_quantitative_rad(blk_id) and alert_tier >= 1
	var snap := {
		"day": _last_sim_day,
		"full": p_full,
		"region_id": p_rid,
		"name": reg["name"],
		"active_mode_id": reg["active_mode_id"],
		"pop": (reg["pop"] as Dictionary).duplicate(true),
		"stats": (reg["stats"] as Dictionary).duplicate(true),
		"temp_c": map.blk_temp_c[blk_id] if has_t else null,
		"temp_qual": CubeSphereMap.qualitative_temp_label(map.blk_temp_c[blk_id]),
		"rad_msv": map.blk_rad_msv[blk_id] if has_r else null,
		"key_resources": {
			"food": snappedf(float(reg["resources"].get("food", 0.0)), 0.1),
			"water": snappedf(float(reg["resources"].get("water", 0.0)), 0.1),
			"fuel": snappedf(float(reg["resources"].get("fuel", 0.0)), 0.1),
			"stone": snappedf(float(reg["resources"].get("stone", 0.0)), 0.1),
			"steel": snappedf(float(reg["resources"].get("steel", 0.0)), 0.1),
		},
	}
	if p_full:
		snap["resources"] = (reg["resources"] as Dictionary).duplicate(true)
	return snap


func _refresh_planet_intel_and_sky_obs(p_day: float, p_sky: SkyModel) -> void:
	var human_blks: Dictionary = {}
	var temp_blks: Dictionary = {}
	var rad_blks: Dictionary = {}
	var telescopes: Array = []
	var has_supercomp := false
	for rid in reg_mgr.region_order:
		var reg: Dictionary = reg_mgr.regions[rid]
		if int(reg.get("link_fidelity", 0)) == RegionManager.LINK_LOST and rid != reg_mgr.capital_region_id:
			continue
		var awake := int(reg["pop"]["awake_housed"]) + int(reg["pop"]["awake_homeless"]) + (cc_awake_commanders if rid == reg_mgr.capital_region_id else 0)
		if awake > 0:
			human_blks[int(reg["center_block_id"])] = true
	for bid in buildings:
		var b: Dictionary = buildings[bid]
		if bool(b["damaged"]) or bool(b["under_construction"]) or not bool(b["enabled"]):
			continue
		var rid := int(b["region_id"])
		var reg := reg_mgr.get_region(rid)
		if reg.is_empty() or (int(reg["link_fidelity"]) == RegionManager.LINK_LOST and rid != reg_mgr.capital_region_id):
			continue
		var def := data.get_building(str(b["type_id"]))
		var blk_id := CubeSphereMap.block_id_of(int(b["face"]), int(b["u"]), int(b["v"]))
		if bool(def.get("monitors_temp", false)):
			temp_blks[blk_id] = true
		if bool(def.get("monitors_rad", false)):
			rad_blks[blk_id] = true
		if bool(def.get("is_telescope", false)) and float(b["efficiency"]) > 0.2:
			telescopes.append({
				"dir": map.blk_dir[blk_id],
				"tier": int(def.get("telescope_tier", 1)),
				"eff": float(b["efficiency"]),
			})
		if bool(def.get("is_supercomputer", false)) and float(b["efficiency"]) > 0.3:
			has_supercomp = true
	map.refresh_intel_states(human_blks, temp_blks, rad_blks)
	var comp_power := 6.0 if has_supercomp else (1.5 if not telescopes.is_empty() else 0.0)
	p_sky.update_real_observation(p_day, STEP_DAYS, telescopes, comp_power, int(satellites["telescope"]) >= 1)


# ── 呼吸周期复盘 & 文明覆灭 / 文明长河跨纪元（§27 & §31.2） ──────

func _step_cycle_review_tracker(p_day: float) -> void:
	var cap := reg_mgr.get_capital()
	if cap.is_empty():
		return
	var t := map.blk_temp_c[int(cap["center_block_id"])]
	var r := map.blk_rad_msv[int(cap["center_block_id"])]
	var harsh := t < -10.0 or t > 48.0 or r > 10.0
	if harsh:
		if not _cycle_in_chaos:
			_cycle_in_chaos = true
			_cycle_start_day = p_day
			_cycle_min_temp = t
			_cycle_max_temp = t
			_cycle_max_rad = r
			_cycle_deaths_start = deaths_by_cause.duplicate(true)
			_cycle_damaged_count = 0
			_cycle_peak_dry = get_total_dry_bodies()
			_cycle_disconnect_h = 0.0
		_cycle_calm_days = 0.0
		_cycle_min_temp = minf(_cycle_min_temp, t)
		_cycle_max_temp = maxf(_cycle_max_temp, t)
		_cycle_max_rad = maxf(_cycle_max_rad, r)
		_cycle_peak_dry = maxi(_cycle_peak_dry, get_total_dry_bodies())
		for rid in reg_mgr.region_order:
			if int(reg_mgr.regions[rid]["link_fidelity"]) == RegionManager.LINK_LOST:
				_cycle_disconnect_h += STEP_HOURS
	elif _cycle_in_chaos:
		_cycle_calm_days += STEP_DAYS
		if _cycle_calm_days >= 3.0 and (p_day - _cycle_start_day) >= 3.0:
			var diff_deaths: Dictionary = {}
			var tot_d := 0
			for k in deaths_by_cause:
				var dd := int(deaths_by_cause[k]) - int(_cycle_deaths_start.get(k, 0))
				if dd > 0:
					diff_deaths[k] = dd
					tot_d += dd
			var tips: Array[String] = []
			if int(diff_deaths.get("cold", 0)) > 0:
				tips.append("存在冻死伤亡：建议扩展无向热网、加装保温层或提前下达龟缩令。")
			if int(diff_deaths.get("heat", 0)) > 0:
				tips.append("存在高温伤亡：建议为居所与脱水仓加装蒸发冷却塔并升级覆土加固。")
			if int(diff_deaths.get("thirst", 0)) > 0:
				tips.append("存在断水伤亡：建议增建采冰融冰站/储水塔并防止水箱结冰。")
			if _cycle_disconnect_h > 4.0:
				tips.append("外区累计失联 %.1f 小时：建议升级电报/无线电并完善 2 阶失联心跳预案。" % _cycle_disconnect_h)
			if tips.is_empty():
				tips.append("应对出色！本次乱纪元实现了低损硬扛，可继续向下一梯队科技迈进。")
			var rev := {
				"cycle_index": cycle_reviews.size() + 1,
				"start_day": snappedf(_cycle_start_day, 0.1),
				"end_day": snappedf(p_day, 0.1),
				"duration_days": snappedf(p_day - _cycle_start_day, 0.1),
				"min_temp_c": snappedf(_cycle_min_temp, 0.1),
				"max_temp_c": snappedf(_cycle_max_temp, 0.1),
				"max_rad_msv": snappedf(_cycle_max_rad, 0.1),
				"total_deaths": tot_d,
				"deaths_by_cause": diff_deaths,
				"damaged_buildings": _cycle_damaged_count,
				"peak_dehydrated": _cycle_peak_dry,
				"disconnect_hours": snappedf(_cycle_disconnect_h, 0.1),
				"tips": tips,
			}
			cycle_reviews.append(rev)
			latest_unseen_review = rev
			_cycle_in_chaos = false
			_cycle_calm_days = 0.0
			_log_chronicle(p_day, "乱纪元复盘 #%d：持续 %.1f 天，伤亡 %d 人，建筑受损 %d 座。" % [rev["cycle_index"], rev["duration_days"], tot_d, _cycle_damaged_count])


func _check_victory_and_collapse(p_day: float, p_sky: SkyModel) -> void:
	if not endless_mode and victory_type.is_empty() and p_sky.single_star_victory_ready:
		victory_type = "single_star_stable"
		_log_chronicle(p_day, "三体星系最终演化为单恒星长期稳定态，文明扛过了最后的洗礼！达成「结局一：永恒恒纪元」！")
		return

	var collapse_reason := ""
	if cc_awake_commanders <= 0:
		collapse_reason = "指挥中心最后一名清醒指挥员已倒下，文明失去最高中枢。"
	elif buildings.has(cc_bid) and bool(buildings[cc_bid]["damaged"]):
		collapse_reason = "指挥中心因超出极端耐受极限结构损毁，文明火种熄灭。"
	elif not p_sky.live.catastrophe.is_empty():
		collapse_reason = "母星遭遇毁灭性天体灾变（%s）。" % p_sky.live.catastrophe

	if not collapse_reason.is_empty():
		var epi := {
			"civ_number": civ_number,
			"civ_name": civ_name,
			"survived_days": snappedf(p_day, 0.1),
			"historical_pop": historical_total_pop,
			"tech_count": unlocked_techs.size(),
			"reason": collapse_reason,
			"long_river_available": long_river_mode and p_sky.live.catastrophe.is_empty(),
		}
		past_civilizations.append(epi)
		if long_river_mode and p_sky.live.catastrophe.is_empty():
			pending_long_river_epitaph = epi
		else:
			game_over_reason = collapse_reason


## 步入文明长河下一纪元（§27.3：旧建筑转前代遗迹 + 四体轨道推进至下一恒纪元窗口 + 诞生第 N+1 号文明）
func step_into_next_civilization(p_sky: SkyModel) -> Dictionary:
	if pending_long_river_epitaph.is_empty():
		return {"ok": false, "reason": "当前文明尚未结束"}
	# 1. 把当前文明的各区域转化为前代遗迹
	var had_telescopes := p_sky.obs_stage >= 1
	var had_techs := unlocked_techs.size() >= 2
	for rid in reg_mgr.region_order:
		var reg: Dictionary = reg_mgr.regions[rid]
		var salv := {
			"stone": 45.0,
			"steel": minf(80.0, float(reg["resources"].get("steel", 0.0)) * 0.5 + 15.0),
			"concrete": minf(60.0, float(reg["resources"].get("concrete", 0.0)) * 0.5 + 10.0),
		}
		map.add_predecessor_ruin(int(reg["center_block_id"]), civ_number,
			"第 %d 号文明·%s遗迹" % [civ_number, str(reg["name"])],
			salv, had_telescopes and rid == reg_mgr.capital_region_id, had_techs)

	# 2. 在真实四体动力学中搜索下一个长恒纪元窗口（上限 5,000 年）
	var search := p_sky.advance_to_next_habitable_era(45.0, 5000.0)
	var outcome := str(search.get("outcome", "dead_galaxy"))
	if outcome == "dead_galaxy":
		pending_long_river_epitaph.clear()
		game_over_reason = "【星系死寂】%s" % str(search.get("reason", "本宇宙文明长河终结"))
		return {"ok": false, "outcome": "dead_galaxy", "reason": game_over_reason}

	# 3. 诞生第 N+1 号文明于新的合格宜居河畔点
	var next_num := civ_number + 1
	var saved_past := past_civilizations.duplicate(true)
	var saved_diff := difficulty_id
	var saved_lr := long_river_mode
	reset()
	civ_number = next_num
	past_civilizations = saved_past
	configure_difficulty(saved_diff, saved_lr)
	# 清空新文明软迷雾（遗迹留在地貌中待勘探发现）
	for i in CubeSphereMap.TOTAL_BLOCKS:
		map.blk_explored[i] = 0
		map.blk_intel_state[i] = CubeSphereMap.INTEL_UNKNOWN
	map.satellite_weather_active = false
	map.satellite_survey_active = false
	p_sky.obs_stage = 0
	p_sky.last_obs_day = -1.0
	p_sky.discovered_stars = [true, false, false]
	var cands := map.get_start_candidates(6)
	var spawn_tid := cands[next_num % cands.size()] if not cands.is_empty() else CubeSphereMap.tile_id(0, 36000, 36000)
	found_civilization(spawn_tid, p_sky.get_day(), "第 %d 号文明" % next_num)
	_log_chronicle(p_sky.get_day(), "历经 %.1f 年漫长等待，第 %d 号文明在新的恒纪元中诞生！" % [float(search.get("years_elapsed", 1.0)), next_num])
	return {"ok": true, "outcome": outcome, "civ_number": next_num, "years_elapsed": float(search.get("years_elapsed", 1.0))}


# ── 聚合查询与辅助工具 ────────────────────────────────────

func get_total_resources() -> Dictionary:
	var tot: Dictionary = {}
	for rid in data.storable_resource_ids:
		tot[rid] = 0.0
	for reg_id in reg_mgr.region_order:
		var reg: Dictionary = reg_mgr.regions[reg_id]
		if str(reg.get("status", "")) == "abandoned":
			continue
		for k in reg["resources"]:
			tot[k] = float(tot.get(k, 0.0)) + float(reg["resources"][k])
	tot["dry_body"] = float(get_total_dry_bodies())
	return tot


func get_total_external_awake() -> int:
	var s := 0
	for rid in reg_mgr.region_order:
		var p: Dictionary = reg_mgr.regions[rid]["pop"]
		s += int(p["awake_housed"]) + int(p["awake_homeless"]) + int(p["growing"])
	return s


func get_total_dry_bodies() -> int:
	var s := cc_dehydrated_commanders
	for rid in reg_mgr.region_order:
		s += int(reg_mgr.regions[rid]["pop"]["dry_bodies"])
	return s


func get_total_alive_pop() -> int:
	return get_total_external_awake() + cc_awake_commanders + cc_suppliers_assigned + get_total_dry_bodies()


func get_total_deaths() -> int:
	var s := 0
	for k in deaths_by_cause:
		s += int(deaths_by_cause[k])
	return s


func _region_housing_cap(p_rid: int) -> int:
	var reg := reg_mgr.get_region(p_rid)
	var cap := int(RegionManager.HUB_CAMP_CAPS.get(int(reg.get("hub_level", 1)), 10))
	for bid in buildings:
		var b: Dictionary = buildings[bid]
		if int(b["region_id"]) == p_rid and not bool(b["damaged"]) and not bool(b["under_construction"]):
			cap += int(data.get_building(str(b["type_id"])).get("housing", 0))
	return cap


func _region_vault_cap(p_rid: int) -> int:
	var cap := 0
	for bid in buildings:
		var b: Dictionary = buildings[bid]
		if int(b["region_id"]) == p_rid and not bool(b["damaged"]) and not bool(b["under_construction"]):
			cap += int(data.get_building(str(b["type_id"])).get("vault_cap", 0))
	return cap


func _region_dehydrate_rate_h(p_rid: int) -> float:
	var s := 0.0
	for bid in buildings:
		var b: Dictionary = buildings[bid]
		if int(b["region_id"]) == p_rid and not bool(b["damaged"]) and not bool(b["under_construction"]) and bool(b["enabled"]):
			var def := data.get_building(str(b["type_id"]))
			var dr := float(def.get("dehydrate_rate_per_hour", 0.0))
			if dr > 0.0:
				s += float(def.get("electric_dehydrate_rate_per_hour", dr)) if bool(b.get("electric_upgraded", false)) else dr
	return s


func _region_rehydrate_rate_h(p_rid: int) -> float:
	var s := 0.0
	for bid in buildings:
		var b: Dictionary = buildings[bid]
		if int(b["region_id"]) == p_rid and not bool(b["damaged"]) and not bool(b["under_construction"]) and bool(b["enabled"]):
			var def := data.get_building(str(b["type_id"]))
			var rr := float(def.get("rehydrate_rate_per_hour", 0.0))
			if rr > 0.0 and float(b["internal_temp_c"]) >= float(def.get("rehydrate_min_temp_c", 5.0)):
				s += float(def.get("electric_rehydrate_rate_per_hour", rr)) if bool(b.get("electric_upgraded", false)) else rr
	return s


func _region_has_active_type(p_rid: int, p_type_id: String) -> bool:
	for bid in buildings:
		var b: Dictionary = buildings[bid]
		if int(b["region_id"]) == p_rid and str(b["type_id"]) == p_type_id and not bool(b["damaged"]) and not bool(b["under_construction"]) and bool(b["enabled"]):
			return true
	return false


func _describe_lowest_factor(p_b: Dictionary, p_def: Dictionary) -> String:
	if bool(p_b.get("mined_out", false)):
		return "矿藏已永久枯竭"
	if bool(p_b.get("outdoor_paused", false)):
		return "室外超限暂停步行换班"
	var pairs := [
		[float(p_b["eff_input"]), "原料不足"],
		[float(p_b["eff_power"]), "供电不足"],
		[float(p_b["eff_water"]), "供水不足"],
		[float(p_b["eff_workers"]), "人力/通勤不足"],
		[float(p_b["eff_temp"]), "室内温度 %.1f°C 偏离舒适区" % float(p_b["internal_temp_c"])],
		[float(p_b["eff_rad"]), "辐射 %.1f mSv/h 超标" % float(p_b["internal_rad_msv"])],
		[float(p_b["eff_env"]), "光照/降水环境不足"],
	]
	var min_v := 0.99
	var min_lbl := "正常运转"
	if bool(p_b.get("shelter_in_place", false)):
		min_lbl = "极候就地留守（×0.85）"
	for p in pairs:
		if float(p[0]) < min_v:
			min_v = float(p[0])
			min_lbl = "%s（×%.2f）" % [str(p[1]), min_v]
	var _unused := p_def
	return min_lbl


func _log_chronicle(p_day: float, p_text: String) -> void:
	chronicle.append({"day": snappedf(p_day, 0.1), "text": p_text})
	if chronicle.size() > 240:
		chronicle.remove_at(0)


static func _det_roll(p_a: int, p_b: int, p_prob: float) -> bool:
	if p_prob <= 0.0:
		return false
	if p_prob >= 1.0:
		return true
	return float(absi(hash([p_a, p_b, "v3_sim"])) % 10000) / 10000.0 < p_prob


func to_dict() -> Dictionary:
	var b_out: Dictionary = {}
	for bid in buildings:
		b_out[str(bid)] = (buildings[bid] as Dictionary).duplicate(true)
	return {
		"civ_founded": civ_founded,
		"civ_name": civ_name,
		"civ_number": civ_number,
		"long_river_mode": long_river_mode,
		"difficulty_id": difficulty_id,
		"base_rehydrate_fail_rate": base_rehydrate_fail_rate,
		"current_rehydrate_fail_rate": current_rehydrate_fail_rate,
		"suit_tier": suit_tier,
		"alert_tier": alert_tier,
		"automation_stage": automation_stage,
		"unlocked_techs": unlocked_techs.duplicate(true),
		"active_research_id": active_research_id,
		"research_queue": research_queue.duplicate(),
		"research_progress": research_progress.duplicate(true),
		"next_bid": _next_bid,
		"buildings": b_out,
		"cc_bid": cc_bid,
		"cc_awake_commanders": cc_awake_commanders,
		"cc_dehydrated_commanders": cc_dehydrated_commanders,
		"cc_suppliers_assigned": cc_suppliers_assigned,
		"cc_supplier_mode": cc_supplier_mode,
		"cc_reserves": cc_reserves.duplicate(true),
		"cc_reboot_cooldown_until": cc_reboot_cooldown_until,
		"cc_reboot_in_progress_until": cc_reboot_in_progress_until,
		"relocate_convoy": relocate_convoy.duplicate(true),
		"satellites": satellites.duplicate(true),
		"ark_stage": ark_stage,
		"ark_progress": ark_progress,
		"ark_loaded_dry_bodies": ark_loaded_dry_bodies,
		"orbit_engine_active": orbit_engine_active,
		"orbit_engine_mode": orbit_engine_mode,
		"historical_total_pop": historical_total_pop,
		"deaths_by_cause": deaths_by_cause.duplicate(true),
		"cycle_reviews": cycle_reviews.duplicate(true),
		"chronicle": chronicle.duplicate(true),
		"past_civilizations": past_civilizations.duplicate(true),
		"victory_type": victory_type,
		"endless_mode": endless_mode,
		"game_over_reason": game_over_reason,
		"pending_long_river_epitaph": pending_long_river_epitaph.duplicate(true),
		"reg_mgr": reg_mgr.to_dict(),
		"infra": infra.to_dict(),
	}


func from_dict(p_data: Dictionary) -> bool:
	reset()
	civ_founded = bool(p_data.get("civ_founded", false))
	civ_name = str(p_data.get("civ_name", "第 1 号文明"))
	civ_number = int(p_data.get("civ_number", 1))
	long_river_mode = bool(p_data.get("long_river_mode", true))
	difficulty_id = str(p_data.get("difficulty_id", "standard"))
	base_rehydrate_fail_rate = float(p_data.get("base_rehydrate_fail_rate", 0.02))
	current_rehydrate_fail_rate = float(p_data.get("current_rehydrate_fail_rate", 0.02))
	suit_tier = int(p_data.get("suit_tier", 0))
	alert_tier = int(p_data.get("alert_tier", 0))
	automation_stage = int(p_data.get("automation_stage", 0))
	unlocked_techs = (p_data.get("unlocked_techs", {}) as Dictionary).duplicate(true)
	active_research_id = str(p_data.get("active_research_id", ""))
	research_queue.clear()
	for q in p_data.get("research_queue", []):
		research_queue.append(str(q))
	research_progress = (p_data.get("research_progress", {}) as Dictionary).duplicate(true)
	_next_bid = int(p_data.get("next_bid", 1))
	cc_bid = int(p_data.get("cc_bid", -1))
	cc_awake_commanders = int(p_data.get("cc_awake_commanders", 5))
	cc_dehydrated_commanders = int(p_data.get("cc_dehydrated_commanders", 0))
	cc_suppliers_assigned = int(p_data.get("cc_suppliers_assigned", 10))
	cc_supplier_mode = str(p_data.get("cc_supplier_mode", "cc_supply"))
	cc_reserves = (p_data.get("cc_reserves", {"food": 120.0, "water": 40.0, "fuel": 30.0}) as Dictionary).duplicate(true)
	cc_reboot_cooldown_until = float(p_data.get("cc_reboot_cooldown_until", 0.0))
	cc_reboot_in_progress_until = float(p_data.get("cc_reboot_in_progress_until", -1.0))
	relocate_convoy = (p_data.get("relocate_convoy", {}) as Dictionary).duplicate(true)
	satellites = (p_data.get("satellites", {"weather": 0, "survey": 0, "comm": 0, "telescope": 0}) as Dictionary).duplicate(true)
	ark_stage = int(p_data.get("ark_stage", 0))
	ark_progress = float(p_data.get("ark_progress", 0.0))
	ark_loaded_dry_bodies = int(p_data.get("ark_loaded_dry_bodies", 0))
	orbit_engine_active = bool(p_data.get("orbit_engine_active", false))
	orbit_engine_mode = str(p_data.get("orbit_engine_mode", "off"))
	historical_total_pop = int(p_data.get("historical_total_pop", 0))
	deaths_by_cause = (p_data.get("deaths_by_cause", deaths_by_cause) as Dictionary).duplicate(true)
	cycle_reviews = (p_data.get("cycle_reviews", []) as Array).duplicate(true)
	chronicle = (p_data.get("chronicle", []) as Array).duplicate(true)
	past_civilizations = (p_data.get("past_civilizations", []) as Array).duplicate(true)
	victory_type = str(p_data.get("victory_type", ""))
	endless_mode = bool(p_data.get("endless_mode", false))
	game_over_reason = str(p_data.get("game_over_reason", ""))
	pending_long_river_epitaph = (p_data.get("pending_long_river_epitaph", {}) as Dictionary).duplicate(true)

	reg_mgr.from_dict(p_data.get("reg_mgr", {}))
	infra.from_dict(p_data.get("infra", {}))
	var bin: Dictionary = p_data.get("buildings", {})
	for sk in bin:
		var bid := int(str(sk))
		var b: Dictionary = (bin[sk] as Dictionary).duplicate(true)
		buildings[bid] = b
		var def := data.get_building(str(b["type_id"]))
		if bool(def.get("planet_megastructure", false)):
			_megastructure_blocks[CubeSphereMap.block_id_of(int(b["face"]), int(b["u"]), int(b["v"]))] = bid
		else:
			var sz := int(b["size"])
			for dv in sz:
				for du in sz:
					_tile_to_bid[CubeSphereMap.tile_id(int(b["face"]), int(b["u"]) + du, int(b["v"]) + dv)] = bid
	return true
