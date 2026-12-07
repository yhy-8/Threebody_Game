class_name EconomySystem
extends RefCounted
## v2 经济、人口、脱水、电力、建筑施工/损毁与资源流向统计。
## 全球统一仓库、电网与人口池；建筑位只通过地形、资源点与疆域产生差异。

const GameDataScript = preload("res://scripts/sim/game_data.gd")
const PlanetMapScript = preload("res://scripts/sim/planet_map.gd")
const ResearchSystemScript = preload("res://scripts/sim/research.gd")

const STATE_VERSION := 1
const DEFAULT_PRIORITY: Array[String] = ["food", "living", "energy", "resource", "industry", "science", "space"]
const SATELLITE_COST: Dictionary = {"alloy": 60.0, "rare": 20.0, "fuel": 50.0}
const SATELLITE_BUILD_DAYS := 10.0
const MAX_SATELLITES := 12

var data: GameDataScript
var map: PlanetMapScript

var resources: Dictionary = {}
var unlocked_resources: Dictionary = {}
var awake: float = 30.0
var dried: float = 0.0
var awake_target: float = 1.0
var category_priority: Array[String] = DEFAULT_PRIORITY.duplicate()

var buildings: Array = []          # Array[Dictionary]
var next_building_id: int = 1
var founded_site: int = -1

var satellites: int = 0
var satellite_building: bool = false
var satellite_progress: float = 0.0

var active_buffs: Dictionary = {}  # buff_id -> remaining_days

# 最近一步的统计（每日速率）
var power_gen: float = 0.0
var power_demand: float = 0.0
var power_ratio: float = 1.0
var knowledge_rate: float = 0.0
var active_engine_units: float = 0.0
var active_computer_centers: int = 0
var net_rates: Dictionary = {}     # res_id -> float/day
var breakdowns: Dictionary = {}    # res_id -> {"sources": {}, "sinks": {}}
var housing_cap: float = 0.0
var shelter_cap: float = 0.0
var shelter_quality: float = 0.0
var vault_cap: float = 0.0
var exposed_dried: float = 0.0
var employed_workers: int = 0
var total_worker_demand: int = 0
var last_casualties_exposure: float = 0.0
var last_casualties_starve: float = 0.0
var last_casualties_dried: float = 0.0
var total_deaths: float = 0.0


func setup(p_data: GameDataScript, p_map: PlanetMapScript) -> void:
	data = p_data
	map = p_map
	reset()


func reset() -> void:
	resources = {
		"food": 120.0,
		"stone": 20.0,
		"metal": 0.0,
		"fuel": 0.0,
		"alloy": 0.0,
		"rare": 0.0,
		"astro_data": 0.0,
	}
	unlocked_resources = {"food": true, "stone": true}
	awake = 30.0
	dried = 0.0
	awake_target = 1.0
	category_priority = DEFAULT_PRIORITY.duplicate()
	buildings.clear()
	next_building_id = 1
	founded_site = -1
	satellites = 0
	satellite_building = false
	satellite_progress = 0.0
	active_buffs.clear()
	power_gen = 0.0
	power_demand = 0.0
	power_ratio = 1.0
	knowledge_rate = 0.0
	active_engine_units = 0.0
	active_computer_centers = 0
	housing_cap = 0.0
	shelter_cap = 0.0
	shelter_quality = 0.0
	vault_cap = 0.0
	exposed_dried = 0.0
	employed_workers = 0
	total_worker_demand = 0
	last_casualties_exposure = 0.0
	last_casualties_starve = 0.0
	last_casualties_dried = 0.0
	total_deaths = 0.0
	_reset_rates()


func _reset_rates() -> void:
	net_rates.clear()
	breakdowns.clear()
	for rid in GameDataScript.RESOURCE_ORDER:
		net_rates[rid] = 0.0
		breakdowns[rid] = {"sources": {}, "sinks": {}}


# ── 发源地与疆域 ────────────────────────────────────

func found_civilization(p_site_id: int, p_visible_margin: float) -> Dictionary:
	if founded_site >= 0:
		return {"ok": false, "reason": "文明已经确立发源地"}
	if map == null or p_site_id < 0 or p_site_id >= map.get_site_count():
		return {"ok": false, "reason": "无效的建筑位"}
	if not map.is_land(p_site_id):
		return {"ok": false, "reason": "必须在陆地上建立发源地"}
	founded_site = p_site_id
	var camp := _make_building_record("tribal_camp", p_site_id, true)
	buildings.append(camp)
	refresh_map_territory(p_visible_margin)
	_recompute_static_caps()
	return {"ok": true, "site": p_site_id, "building_id": camp["id"]}


func get_settlements_info() -> Array:
	var result: Array = []
	for b in buildings:
		if b["state"] == "building" or b["state"] == "ruin":
			continue
		var def := data.get_building(str(b["type"]))
		var rad := float(def.get("territory_radius", 0.0))
		if rad > 0.0:
			result.append({"site": int(b["site"]), "radius_deg": rad})
	return result


func refresh_map_territory(p_visible_margin: float) -> void:
	if map == null:
		return
	map.update_territory(get_settlements_info(), p_visible_margin, mini(satellites, 3))


# ── 建造与建筑操作 ──────────────────────────────────

func get_effective_cost(p_type_id: String) -> Dictionary:
	var def := data.get_building(p_type_id)
	var base: Dictionary = def.get("cost", {})
	var mult := 1.0
	if bool(def.get("scaling_settlement", false)):
		var extra_settlements := 0
		for b in buildings:
			if str(b["type"]) in ["village", "town", "city"]:
				extra_settlements += 1
		mult = pow(1.5, float(extra_settlements))
	var cost: Dictionary = {}
	for rid in base:
		cost[str(rid)] = roundf(float(base[rid]) * mult)
	return cost


func can_afford(p_cost: Dictionary) -> bool:
	for rid in p_cost:
		if float(resources.get(str(rid), 0.0)) + 1e-6 < float(p_cost[rid]):
			return false
	return true


func spend(p_cost: Dictionary) -> bool:
	if not can_afford(p_cost):
		return false
	for rid in p_cost:
		var k := str(rid)
		resources[k] = maxf(0.0, float(resources.get(k, 0.0)) - float(p_cost[rid]))
	return true


func grant(p_grant: Dictionary) -> void:
	for rid in p_grant:
		var k := str(rid)
		if resources.has(k):
			resources[k] = float(resources[k]) + float(p_grant[rid])
			unlocked_resources[k] = true


func get_building_at_site(p_site_id: int) -> Dictionary:
	for b in buildings:
		if int(b["site"]) == p_site_id:
			return b
	return {}


func get_building_by_id(p_id: int) -> Dictionary:
	for b in buildings:
		if int(b["id"]) == p_id:
			return b
	return {}


func check_placement(p_type_id: String, p_site_id: int, p_research: ResearchSystemScript, p_climate: Dictionary) -> Dictionary:
	var def := data.get_building(p_type_id)
	if def.is_empty():
		return {"ok": false, "reason": "未知建筑类型"}
	if not bool(def.get("buildable", true)):
		return {"ok": false, "reason": "该建筑不可直接建造"}
	if p_research != null and not p_research.is_building_unlocked(p_type_id):
		return {"ok": false, "reason": "尚未研究前置科技"}
	if founded_site < 0:
		return {"ok": false, "reason": "请先选择文明发源地"}
	if map == null or p_site_id < 0 or p_site_id >= map.get_site_count():
		return {"ok": false, "reason": "无效建筑位"}
	if not map.is_in_territory(p_site_id):
		return {"ok": false, "reason": "不在疆域内"}
	if not get_building_at_site(p_site_id).is_empty():
		return {"ok": false, "reason": "该位置已有建筑"}

	var terrain := map.get_terrain(p_site_id)
	var allowed: Array = def.get("terrains", [])
	if not allowed.is_empty() and not (terrain in allowed):
		if "shallow_sea" in allowed and allowed.size() == 1:
			return {"ok": false, "reason": "需要浅海"}
		return {"ok": false, "reason": "地形不适宜（当前：%s）" % PlanetMapScript.TERRAIN_NAMES.get(terrain, terrain)}

	var req_dep := str(def.get("require_deposit", ""))
	var site_dep := map.get_deposit(p_site_id)
	if not req_dep.is_empty() and site_dep != req_dep:
		return {"ok": false, "reason": "需要%s" % PlanetMapScript.DEPOSIT_NAMES.get(req_dep, req_dep)}

	var cost := get_effective_cost(p_type_id)
	if not can_afford(cost):
		return {"ok": false, "reason": "材料不足", "cost": cost}

	var preview := _preview_building_output(def, p_site_id, p_research, p_climate)
	return {"ok": true, "reason": "", "cost": cost, "preview": preview}


func get_valid_sites(p_type_id: String, p_research: ResearchSystemScript) -> Dictionary:
	var valid: Dictionary = {}
	if map == null or founded_site < 0:
		return valid
	var def := data.get_building(p_type_id)
	if def.is_empty() or not bool(def.get("buildable", true)):
		return valid
	if p_research != null and not p_research.is_building_unlocked(p_type_id):
		return valid
	var occupied: Dictionary = {}
	for b in buildings:
		occupied[int(b["site"])] = true
	var allowed: Array = def.get("terrains", [])
	var req_dep := str(def.get("require_deposit", ""))
	for sid in map.get_site_count():
		if not map.is_in_territory(sid) or occupied.has(sid):
			continue
		if not allowed.is_empty() and not (map.get_terrain(sid) in allowed):
			continue
		if not req_dep.is_empty() and map.get_deposit(sid) != req_dep:
			continue
		valid[sid] = true
	return valid


func place_building(p_type_id: String, p_site_id: int, p_research: ResearchSystemScript, p_climate: Dictionary) -> Dictionary:
	var check := check_placement(p_type_id, p_site_id, p_research, p_climate)
	if not check["ok"]:
		return check
	var cost: Dictionary = check["cost"]
	spend(cost)
	var def := data.get_building(p_type_id)
	var instant := float(def.get("build_days", 0.0)) <= 0.0
	var record := _make_building_record(p_type_id, p_site_id, instant)
	buildings.append(record)
	if instant:
		var margin := float(p_research.get_modifiers().get("visible_margin_deg", 10.0)) if p_research != null else 10.0
		refresh_map_territory(margin)
	_recompute_static_caps()
	return {"ok": true, "building_id": record["id"], "cost": cost}


func set_building_enabled(p_id: int, p_enabled: bool) -> Dictionary:
	var b := get_building_by_id(p_id)
	if b.is_empty():
		return {"ok": false, "reason": "建筑不存在"}
	if b["state"] in ["building", "ruin"]:
		return {"ok": false, "reason": "当前状态无法切换启停"}
	b["state"] = "active" if p_enabled else "disabled"
	return {"ok": true, "state": b["state"]}


func repair_building(p_id: int) -> Dictionary:
	var b := get_building_by_id(p_id)
	if b.is_empty():
		return {"ok": false, "reason": "建筑不存在"}
	var dur := float(b["durability"])
	if dur >= 0.999 and b["state"] != "ruin":
		return {"ok": false, "reason": "建筑完好无损"}
	var def := data.get_building(str(b["type"]))
	var base: Dictionary = def.get("cost", {})
	var factor := 0.5 if b["state"] == "ruin" else clampf(1.0 - dur, 0.1, 1.0)
	var cost: Dictionary = {}
	for rid in base:
		var amt := ceilf(float(base[rid]) * factor)
		if amt > 0.0:
			cost[str(rid)] = amt
	if not spend(cost):
		return {"ok": false, "reason": "修复材料不足", "cost": cost}
	b["durability"] = 1.0
	if b["state"] == "ruin":
		b["state"] = "active"
	_recompute_static_caps()
	return {"ok": true, "cost": cost}


func repair_all_fraction(p_amount: float) -> void:
	for b in buildings:
		if b["state"] == "building":
			continue
		b["durability"] = minf(1.0, float(b["durability"]) + p_amount)
		if b["state"] == "ruin" and float(b["durability"]) >= 0.3:
			b["state"] = "active"


func upgrade_building(p_id: int, p_research: ResearchSystemScript) -> Dictionary:
	var b := get_building_by_id(p_id)
	if b.is_empty():
		return {"ok": false, "reason": "建筑不存在"}
	if b["state"] != "active":
		return {"ok": false, "reason": "仅运行中的建筑可升级"}
	var def := data.get_building(str(b["type"]))
	var next_type := str(def.get("upgrade_to", ""))
	if next_type.is_empty():
		return {"ok": false, "reason": "该建筑无法继续升级"}
	var up_tech := str(def.get("upgrade_tech", ""))
	if p_research != null and not up_tech.is_empty() and not p_research.is_done(up_tech):
		return {"ok": false, "reason": "需先研究前置科技"}
	var next_def := data.get_building(next_type)
	var cost: Dictionary = next_def.get("cost", {})
	if not spend(cost):
		return {"ok": false, "reason": "升级材料不足", "cost": cost}
	b["type"] = next_type
	b["state"] = "building"
	b["progress"] = 0.0
	b["durability"] = 1.0
	return {"ok": true, "new_type": next_type, "cost": cost}


func demolish_building(p_id: int, p_visible_margin: float) -> Dictionary:
	for i in buildings.size():
		var b: Dictionary = buildings[i]
		if int(b["id"]) != p_id:
			continue
		if str(b["type"]) == "tribal_camp":
			return {"ok": false, "reason": "部落营地不可拆除"}
		var def := data.get_building(str(b["type"]))
		var refund: Dictionary = {}
		for rid in def.get("cost", {}):
			var amt := floorf(float(def["cost"][rid]) * 0.5)
			if amt > 0.0:
				refund[str(rid)] = amt
		grant(refund)
		buildings.remove_at(i)
		refresh_map_territory(p_visible_margin)
		_recompute_static_caps()
		return {"ok": true, "refund": refund}
	return {"ok": false, "reason": "建筑不存在"}


func launch_satellite(p_research: ResearchSystemScript) -> Dictionary:
	if p_research != null and not p_research.is_done("rocketry"):
		return {"ok": false, "reason": "需先研究「火箭」"}
	if satellites >= MAX_SATELLITES:
		return {"ok": false, "reason": "已达卫星星座上限（%d 颗）" % MAX_SATELLITES}
	if satellite_building:
		return {"ok": false, "reason": "已有卫星正在发射准备中"}
	var has_pad := false
	for b in buildings:
		if b["state"] == "active" and str(b["type"]) == "launch_pad":
			has_pad = true
			break
	if not has_pad:
		return {"ok": false, "reason": "需要至少 1 座运行中的发射场"}
	if not spend(SATELLITE_COST):
		return {"ok": false, "reason": "发射材料不足（需 60 合金、20 稀有、50 燃料）"}
	satellite_building = true
	satellite_progress = 0.0
	return {"ok": true}


func add_buff(p_id: String, p_days: float) -> void:
	active_buffs[p_id] = maxf(float(active_buffs.get(p_id, 0.0)), p_days)


func has_buff(p_id: String) -> bool:
	return float(active_buffs.get(p_id, 0.0)) > 0.0


# ── 核心模拟步进 ────────────────────────────────────

## 推进 p_dt 天；返回本步事件摘要（新完工建筑、新卫星、本步知识产出等）。
func step(p_dt: float, p_climate: Dictionary, p_research: ResearchSystemScript) -> Dictionary:
	var summary := {
		"completed_buildings": [],
		"ruined_buildings": [],
		"satellite_launched": false,
		"knowledge_gained": 0.0,
		"territory_dirty": false,
	}
	if p_dt <= 0.0 or founded_site < 0:
		return summary

	# 更新 buff 剩余时间
	for bid in active_buffs.keys():
		active_buffs[bid] = float(active_buffs[bid]) - p_dt
		if float(active_buffs[bid]) <= 0.0:
			active_buffs.erase(bid)

	var mods: Dictionary = p_research.get_modifiers() if p_research != null else {}
	var hardness := float(mods.get("building_hardness", 1.0))
	var auto_mult := float(mods.get("worker_automation_mult", 1.0))
	var stone_tools_mult := float(mods.get("stone_tools_mult", 1.0))
	var elder_mult := float(mods.get("elder_mult", 1.0))
	var cold_mult := float(mods.get("cold_casualty_mult", 1.0)) * (0.5 if has_buff("warm_fires") else 1.0)
	var global_out_mult := 1.15 if has_buff("festival") else 1.0
	var knowledge_buff := (1.20 if has_buff("old_calendar_morale") else 1.0) * (1.20 if has_buff("craft_focus") else 1.0)
	var astro_buff := 1.35 if has_buff("astro_focus") else 1.0
	var grid_buff := 1.25 if has_buff("grid_boost") else 1.0

	var temp := float(p_climate.get("temperature", 18.0))
	var rad := float(p_climate.get("radiation", 1.0))
	var light := float(p_climate.get("light", 1.0))
	var severity := float(p_climate.get("severity", 0.0))
	var s_rad := float(p_climate.get("s_rad", 0.0))
	var dominant := str(p_climate.get("dominant", "none"))

	# 1. 建筑施工推进
	for b in buildings:
		if b["state"] != "building":
			continue
		var def := data.get_building(str(b["type"]))
		var days := maxf(0.1, float(def.get("build_days", 3.0)))
		b["progress"] = minf(1.0, float(b["progress"]) + p_dt / days)
		if float(b["progress"]) >= 1.0 - 1e-6:
			b["progress"] = 1.0
			b["state"] = "active"
			(summary["completed_buildings"] as Array).append(b["id"])
			if float(def.get("territory_radius", 0.0)) > 0.0:
				summary["territory_dirty"] = true

	if summary["territory_dirty"]:
		refresh_map_territory(float(mods.get("visible_margin_deg", 10.0)))

	# 2. 卫星制造推进
	if satellite_building:
		var has_pad := false
		for b in buildings:
			if b["state"] == "active" and str(b["type"]) == "launch_pad":
				has_pad = true
				break
		if has_pad:
			satellite_progress += p_dt / SATELLITE_BUILD_DAYS
			if satellite_progress >= 1.0:
				satellite_building = false
				satellite_progress = 0.0
				satellites = mini(MAX_SATELLITES, satellites + 1)
				refresh_map_territory(float(mods.get("visible_margin_deg", 10.0)))
				summary["satellite_launched"] = true
				summary["territory_dirty"] = true

	# 3. 岗位按行业优先级自动分配
	var avail_workers := int(floor(awake))
	employed_workers = 0
	total_worker_demand = 0
	var by_cat: Dictionary = {}
	for cat in category_priority:
		by_cat[cat] = []
	for b in buildings:
		b["assigned"] = 0
		b["required"] = 0
		if b["state"] != "active":
			continue
		var def := data.get_building(str(b["type"]))
		var cat := str(def.get("category", "food"))
		var base_w := int(def.get("workers", 0))
		var req := base_w
		if base_w > 0 and cat in ["food", "resource"]:
			req = maxi(1, int(ceil(float(base_w) * auto_mult)))
		b["required"] = req
		total_worker_demand += req
		if not by_cat.has(cat):
			by_cat[cat] = []
		(by_cat[cat] as Array).append(b)

	var remaining_w := avail_workers
	for cat in category_priority:
		for b in by_cat.get(cat, []):
			var req := int(b["required"])
			if req <= 0:
				continue
			var take := mini(req, remaining_w)
			b["assigned"] = take
			remaining_w -= take
			employed_workers += take

	# 4. 电力供需计算
	power_gen = 0.0
	power_demand = 0.0
	for b in buildings:
		if b["state"] != "active":
			continue
		var def := data.get_building(str(b["type"]))
		var pwr := float(def.get("power", 0.0))
		var req := int(b["required"])
		var wratio := 1.0 if req <= 0 else float(b["assigned"]) / float(req)
		if pwr > 0.0:
			var out_eff := _outdoor_efficiency(def, temp, s_rad)
			var solar_f := light if bool(def.get("solar_scale", false)) else 1.0
			var in_ratio := _input_availability(def, wratio * out_eff, p_dt)
			power_gen += pwr * wratio * out_eff * solar_f * in_ratio * grid_buff
		elif pwr < 0.0:
			if req <= 0 or int(b["assigned"]) > 0:
				power_demand += -pwr
	power_ratio = 1.0 if power_demand <= 1e-6 else clampf(power_gen / power_demand, 0.0, 1.0)

	# 5. 生产、消费与容量汇总
	_reset_rates()
	knowledge_rate = 0.0
	active_engine_units = 0.0
	active_computer_centers = 0
	housing_cap = 0.0
	shelter_cap = 0.0
	var shelter_q_sum := 0.0
	var vaults: Array = []

	for b in buildings:
		if b["state"] != "active":
			b["eff"] = 0.0
			b["breakdown"] = {"state": b["state"]}
			continue
		var btype := str(b["type"])
		var def := data.get_building(btype)
		var bname := str(def.get("name", btype))
		var req := int(b["required"])
		var wratio := 1.0 if req <= 0 else float(b["assigned"]) / float(req)
		var p_eff := power_ratio if float(def.get("power", 0.0)) < 0.0 else 1.0
		var out_eff := _outdoor_efficiency(def, temp, s_rad)
		var site_mult := _site_multiplier(def, int(b["site"]))
		var tech_mult := _tech_multiplier(btype, stone_tools_mult, elder_mult)
		var base_eff := wratio * p_eff * out_eff

		var in_ratio := _input_availability(def, base_eff, p_dt)
		var inputs: Dictionary = def.get("inputs", {})
		for rid in inputs:
			var k := str(rid)
			var rate := float(inputs[rid]) * base_eff * in_ratio
			if rate > 0.0:
				resources[k] = maxf(0.0, float(resources.get(k, 0.0)) - rate * p_dt)
				_record_flow(k, bname, -rate)

		var eff := base_eff * in_ratio * site_mult * tech_mult * global_out_mult
		b["eff"] = eff
		b["breakdown"] = {
			"worker": wratio,
			"power": p_eff,
			"outdoor": out_eff,
			"site": site_mult,
			"tech": tech_mult,
			"input": in_ratio,
		}

		var outputs: Dictionary = def.get("outputs", {})
		for rid in outputs:
			var k := str(rid)
			var rate := float(outputs[rid]) * eff
			if k == "knowledge":
				rate *= knowledge_buff
				knowledge_rate += rate
			elif k == "astro_data":
				rate *= astro_buff
				resources["astro_data"] = float(resources.get("astro_data", 0.0)) + rate * p_dt
				unlocked_resources["astro_data"] = true
				_record_flow("astro_data", bname, rate)
			else:
				resources[k] = float(resources.get(k, 0.0)) + rate * p_dt
				unlocked_resources[k] = true
				_record_flow(k, bname, rate)

		if bool(def.get("is_engine", false)):
			active_engine_units += base_eff * in_ratio
		if int(def.get("forecast_bonus", 0)) > 0 and base_eff >= 0.5:
			active_computer_centers += 1

		var cap_scale := p_eff if float(def.get("power", 0.0)) < 0.0 else 1.0
		housing_cap += float(def.get("housing", 0.0)) * (1.0 if float(def.get("power", 0.0)) >= 0.0 else maxf(0.5, p_eff))
		var sh := float(def.get("shelter", 0.0)) * cap_scale * (1.0 if req <= 0 else wratio)
		if sh > 0.0:
			shelter_cap += sh
			shelter_q_sum += sh * float(def.get("shelter_quality", 0.5))
		var vcap := float(def.get("vault", 0.0))
		if vcap > 0.0:
			var terrain := map.get_terrain(int(b["site"]))
			if terrain in def.get("vault_terrain_bonus", []):
				vcap *= 1.5
			vaults.append({
				"cap": vcap * (cap_scale if float(def.get("power", 0.0)) < 0.0 else 1.0),
				"max_temp": float(def.get("vault_max_temp", 60.0)),
				"rad_proof": bool(def.get("vault_rad_proof", false)),
			})

	if has_buff("temp_vault"):
		vaults.append({"cap": 60.0, "max_temp": 70.0, "rad_proof": false})
	shelter_quality = shelter_q_sum / shelter_cap if shelter_cap > 0.0 else 0.0
	vault_cap = 0.0
	for v in vaults:
		vault_cap += float(v["cap"])
	exposed_dried = maxf(0.0, dried - vault_cap)

	summary["knowledge_gained"] = knowledge_rate * p_dt

	# 6. 脱水 / 复苏过渡
	var total_pop := awake + dried
	if total_pop > 0.0:
		var target_a := total_pop * clampf(awake_target, 0.0, 1.0)
		if awake > target_a:
			var move := minf(awake - target_a, total_pop * 0.30 * p_dt)
			awake -= move
			dried += move
		elif awake < target_a:
			var want := minf(target_a - awake, total_pop * 0.20 * p_dt)
			var affordable := float(resources.get("food", 0.0)) / 0.5
			var move := minf(want, affordable)
			if move > 0.0:
				awake += move
				dried = maxf(0.0, dried - move)
				var fcost := move * 0.5
				resources["food"] = maxf(0.0, float(resources["food"]) - fcost)
				_record_flow("food", "浸泡复苏", -(fcost / p_dt))

	# 7. 口粮消耗、饥荒与自然增长
	last_casualties_starve = 0.0
	var food_need_rate := awake * 0.1
	var food_need := food_need_rate * p_dt
	_record_flow("food", "清醒人口消耗", -food_need_rate)
	if float(resources["food"]) >= food_need:
		resources["food"] = float(resources["food"]) - food_need
	else:
		var deficit := food_need - float(resources["food"])
		resources["food"] = 0.0
		var unfed := deficit / maxf(1e-6, 0.1 * p_dt)
		last_casualties_starve = minf(awake, unfed * 0.05 * p_dt)
		awake = maxf(0.0, awake - last_casualties_starve)
		total_deaths += last_casualties_starve

	var food_factor := 0.0
	if float(resources["food"]) > 0.01:
		food_factor = 1.0 if float(net_rates.get("food", 0.0)) >= 0.0 else 0.5
	var housing_factor := clampf(1.0 - awake / maxf(1.0, housing_cap), 0.0, 1.0)
	if awake >= 2.0 and food_factor > 0.0 and housing_factor > 0.0:
		awake += awake * 0.004 * food_factor * housing_factor * p_dt

	# 8. 清醒人口环境暴露伤亡（§6.2）
	last_casualties_exposure = 0.0
	if severity > 0.0 and awake > 0.0:
		var base_death := 0.03 * severity * severity
		if dominant == "cold":
			base_death *= cold_mult
		var f_prot := minf(1.0, shelter_cap / maxf(0.01, awake))
		last_casualties_exposure = minf(awake, awake * base_death * (1.0 - f_prot * shelter_quality) * p_dt)
		awake = maxf(0.0, awake - last_casualties_exposure)
		total_deaths += last_casualties_exposure

	# 9. 脱水人口（库内与露天）损耗（§7.3）
	last_casualties_dried = 0.0
	if dried > 0.0:
		vaults.sort_custom(func(a, b): return float(a["max_temp"]) > float(b["max_temp"]))
		var rem_dried := dried
		for v in vaults:
			if rem_dried <= 0.0:
				break
			var stored := minf(rem_dried, float(v["cap"]))
			rem_dried -= stored
			var over_t := maxf(0.0, temp - float(v["max_temp"])) / 30.0
			var over_r := 0.0 if bool(v["rad_proof"]) else s_rad
			if over_t > 0.0 or over_r > 0.0:
				last_casualties_dried += stored * 0.01 * (over_t + over_r) * p_dt
		exposed_dried = rem_dried
		if rem_dried > 0.0:
			var exp_rate := 0.0005 + 0.02 * maxf(0.0, temp - 45.0) / 30.0 + 0.02 * s_rad
			last_casualties_dried += rem_dried * exp_rate * p_dt
		last_casualties_dried = minf(dried, last_casualties_dried)
		dried = maxf(0.0, dried - last_casualties_dried)
		total_deaths += last_casualties_dried

	# 10. 建筑耐久磨损（§6.3）
	if severity > hardness:
		var dmg := 0.08 * (severity - hardness) * p_dt
		for b in buildings:
			if b["state"] in ["building", "ruin"]:
				continue
			var min_d := 0.15 if str(b["type"]) == "tribal_camp" else 0.0
			b["durability"] = maxf(min_d, float(b["durability"]) - dmg)
			if float(b["durability"]) <= 0.0:
				b["state"] = "ruin"
				(summary["ruined_buildings"] as Array).append(b["id"])
				var def := data.get_building(str(b["type"]))
				if float(def.get("territory_radius", 0.0)) > 0.0:
					summary["territory_dirty"] = true
	if summary["territory_dirty"]:
		refresh_map_territory(float(mods.get("visible_margin_deg", 10.0)))

	if awake + dried < 0.5:
		awake = 0.0
		dried = 0.0

	return summary


# ── 内部公式 ────────────────────────────────────────

func _make_building_record(p_type: String, p_site: int, p_done: bool) -> Dictionary:
	var bid := next_building_id
	next_building_id += 1
	return {
		"id": bid,
		"type": p_type,
		"site": p_site,
		"state": "active" if p_done else "building",
		"progress": 1.0 if p_done else 0.0,
		"durability": 1.0,
		"assigned": 0,
		"required": 0,
		"eff": 0.0,
		"breakdown": {},
	}


func _outdoor_efficiency(p_def: Dictionary, p_temp: float, p_s_rad: float) -> float:
	if not bool(p_def.get("outdoor", false)):
		return 1.0
	var pad := 8.0 if bool(p_def.get("water_buffer", false)) else 0.0
	var low_ok := 12.0 - pad
	var high_ok := 30.0 + pad
	var low_zero := -5.0 - pad
	var high_zero := 47.0 + pad
	var tf := 1.0
	if p_temp < low_ok:
		tf = clampf((p_temp - low_zero) / (low_ok - low_zero), 0.0, 1.0)
	elif p_temp > high_ok:
		tf = clampf((high_zero - p_temp) / (high_zero - high_ok), 0.0, 1.0)
	return tf * (1.0 - clampf(p_s_rad, 0.0, 1.0))


func _site_multiplier(p_def: Dictionary, p_site: int) -> float:
	if map == null or p_site < 0 or p_site >= map.get_site_count():
		return 1.0
	var mult := 1.0
	var bdep := str(p_def.get("bonus_deposit", ""))
	if not bdep.is_empty() and map.get_deposit(p_site) == bdep:
		mult *= float(p_def.get("bonus_mult", 1.5))
	var bterr: Array = p_def.get("bonus_terrains", [])
	if not bterr.is_empty() and map.get_terrain(p_site) in bterr:
		mult *= float(p_def.get("bonus_terrain_mult", 1.5))
	return mult


func _tech_multiplier(p_type: String, p_stone_tools: float, p_elder: float) -> float:
	if p_type in ["quarry", "forager"]:
		return p_stone_tools
	if p_type == "elder_circle":
		return p_elder
	return 1.0


func _input_availability(p_def: Dictionary, p_scale: float, p_dt: float) -> float:
	var inputs: Dictionary = p_def.get("inputs", {})
	if inputs.is_empty() or p_scale <= 0.0:
		return 1.0
	var ratio := 1.0
	for rid in inputs:
		var need := float(inputs[rid]) * p_scale * p_dt
		if need > 1e-8:
			var have := float(resources.get(str(rid), 0.0))
			ratio = minf(ratio, clampf(have / need, 0.0, 1.0))
	return ratio


func _record_flow(p_res: String, p_label: String, p_rate: float) -> void:
	if not net_rates.has(p_res):
		net_rates[p_res] = 0.0
		breakdowns[p_res] = {"sources": {}, "sinks": {}}
	net_rates[p_res] = float(net_rates[p_res]) + p_rate
	var bucket := "sources" if p_rate >= 0.0 else "sinks"
	var map_b: Dictionary = breakdowns[p_res][bucket]
	map_b[p_label] = float(map_b.get(p_label, 0.0)) + absf(p_rate)


func _recompute_static_caps() -> void:
	housing_cap = 0.0
	shelter_cap = 0.0
	vault_cap = 0.0
	for b in buildings:
		if b["state"] != "active":
			continue
		var def := data.get_building(str(b["type"]))
		housing_cap += float(def.get("housing", 0.0))
		shelter_cap += float(def.get("shelter", 0.0))
		var v := float(def.get("vault", 0.0))
		if v > 0.0 and map != null and map.get_terrain(int(b["site"])) in def.get("vault_terrain_bonus", []):
			v *= 1.5
		vault_cap += v


func _preview_building_output(p_def: Dictionary, p_site: int, p_research: ResearchSystemScript, p_climate: Dictionary) -> String:
	var site_m := _site_multiplier(p_def, p_site)
	var out_eff := _outdoor_efficiency(p_def, float(p_climate.get("temperature", 18.0)), float(p_climate.get("s_rad", 0.0)))
	var mods: Dictionary = p_research.get_modifiers() if p_research != null else {}
	var tm := _tech_multiplier(str(p_def["id"]), float(mods.get("stone_tools_mult", 1.0)), float(mods.get("elder_mult", 1.0)))
	var parts: Array[String] = []
	for rid in p_def.get("outputs", {}):
		var val := float(p_def["outputs"][rid]) * site_m * out_eff * tm
		parts.append("+%.1f %s/天" % [val, GameDataScript.RESOURCE_NAMES.get(str(rid), str(rid))])
	if float(p_def.get("power", 0.0)) > 0.0:
		var pwr := float(p_def["power"]) * out_eff * (float(p_climate.get("light", 1.0)) if bool(p_def.get("solar_scale", false)) else 1.0)
		parts.append("+%.0f kW" % pwr)
	if float(p_def.get("housing", 0.0)) > 0.0:
		parts.append("住房 +%.0f" % float(p_def["housing"]))
	if float(p_def.get("shelter", 0.0)) > 0.0:
		parts.append("庇护 +%.0f" % float(p_def["shelter"]))
	if float(p_def.get("vault", 0.0)) > 0.0:
		var v := float(p_def["vault"])
		if map != null and map.get_terrain(p_site) in p_def.get("vault_terrain_bonus", []):
			v *= 1.5
		parts.append("干体库容 +%.0f" % v)
	if site_m > 1.01:
		parts.append("地利 ×%.1f" % site_m)
	if bool(p_def.get("outdoor", false)) and out_eff < 0.99:
		parts.append("当前户外效率 %.0f%%" % (out_eff * 100.0))
	return " · ".join(parts)


# ── 视图查询 ────────────────────────────────────────

func get_total_population() -> float:
	return awake + dried


func get_food_days_left() -> float:
	var net := float(net_rates.get("food", 0.0))
	if net >= -1e-4:
		return INF
	return float(resources.get("food", 0.0)) / (-net)


func count_active(p_type_id: String) -> int:
	var c := 0
	for b in buildings:
		if b["state"] == "active" and str(b["type"]) == p_type_id:
			c += 1
	return c


func count_active_category(p_cat: String) -> int:
	var c := 0
	for b in buildings:
		if b["state"] != "active":
			continue
		if str(data.get_building(str(b["type"])).get("category", "")) == p_cat:
			c += 1
	return c


func has_damaged_buildings() -> bool:
	for b in buildings:
		if b["state"] != "building" and float(b["durability"]) < 0.85:
			return true
	return false


func get_population_view() -> Dictionary:
	return {
		"awake": awake,
		"dried": dried,
		"total": awake + dried,
		"awake_target": awake_target,
		"employed": employed_workers,
		"idle": maxi(0, int(floor(awake)) - employed_workers),
		"worker_demand": total_worker_demand,
		"housing": housing_cap,
		"shelter": shelter_cap,
		"shelter_quality": shelter_quality,
		"vault": vault_cap,
		"exposed_dried": exposed_dried,
		"priority": category_priority.duplicate(),
		"food_days": get_food_days_left(),
		"food_need_day": awake * 0.1,
		"total_deaths": total_deaths,
	}


func get_building_view(p_id: int, p_research: ResearchSystemScript) -> Dictionary:
	var b := get_building_by_id(p_id)
	if b.is_empty():
		return {}
	var def := data.get_building(str(b["type"]))
	var up_to := str(def.get("upgrade_to", ""))
	var up_tech := str(def.get("upgrade_tech", ""))
	var can_up: bool = not up_to.is_empty() and str(b["state"]) == "active" and (p_research == null or up_tech.is_empty() or p_research.is_done(up_tech))
	return {
		"id": b["id"],
		"type": b["type"],
		"name": str(def.get("name", b["type"])),
		"description": str(def.get("description", "")),
		"site": b["site"],
		"state": b["state"],
		"progress": b["progress"],
		"durability": b["durability"],
		"assigned": b["assigned"],
		"required": b["required"],
		"eff": b["eff"],
		"breakdown": b["breakdown"],
		"outdoor": bool(def.get("outdoor", false)),
		"power": float(def.get("power", 0.0)),
		"can_demolish": str(b["type"]) != "tribal_camp",
		"can_repair": float(b["durability"]) < 0.999 or b["state"] == "ruin",
		"upgrade_to": up_to,
		"upgrade_name": str(data.get_building(up_to).get("name", "")) if not up_to.is_empty() else "",
		"can_upgrade": can_up,
		"is_launch_pad": bool(def.get("is_launch_pad", false)),
		"is_engine": bool(def.get("is_engine", false)),
	}


# ── 存档 ────────────────────────────────────────────

func get_state() -> Dictionary:
	var b_out: Array = []
	for b in buildings:
		b_out.append({
			"id": b["id"],
			"type": b["type"],
			"site": b["site"],
			"state": b["state"],
			"progress": b["progress"],
			"durability": b["durability"],
		})
	return {
		"version": STATE_VERSION,
		"resources": resources.duplicate(),
		"unlocked_resources": unlocked_resources.keys(),
		"awake": awake,
		"dried": dried,
		"awake_target": awake_target,
		"priority": category_priority.duplicate(),
		"buildings": b_out,
		"next_building_id": next_building_id,
		"founded_site": founded_site,
		"satellites": satellites,
		"satellite_building": satellite_building,
		"satellite_progress": satellite_progress,
		"active_buffs": active_buffs.duplicate(),
		"total_deaths": total_deaths,
	}


func load_state(p_state: Dictionary, p_visible_margin: float) -> bool:
	if not validate_state(p_state):
		return false
	reset()
	for rid in p_state["resources"]:
		resources[str(rid)] = float(p_state["resources"][rid])
	unlocked_resources.clear()
	for rid in p_state["unlocked_resources"]:
		unlocked_resources[str(rid)] = true
	awake = float(p_state["awake"])
	dried = float(p_state["dried"])
	awake_target = float(p_state["awake_target"])
	category_priority.clear()
	for cat in p_state["priority"]:
		category_priority.append(str(cat))
	buildings.clear()
	for raw in p_state["buildings"]:
		var b: Dictionary = raw
		buildings.append({
			"id": int(b["id"]),
			"type": str(b["type"]),
			"site": int(b["site"]),
			"state": str(b["state"]),
			"progress": float(b["progress"]),
			"durability": float(b["durability"]),
			"assigned": 0,
			"required": 0,
			"eff": 0.0,
			"breakdown": {},
		})
	next_building_id = int(p_state["next_building_id"])
	founded_site = int(p_state["founded_site"])
	satellites = int(p_state["satellites"])
	satellite_building = bool(p_state["satellite_building"])
	satellite_progress = float(p_state["satellite_progress"])
	active_buffs = (p_state["active_buffs"] as Dictionary).duplicate()
	total_deaths = float(p_state["total_deaths"])
	refresh_map_territory(p_visible_margin)
	_recompute_static_caps()
	return true


static func validate_state(p_state) -> bool:
	if not p_state is Dictionary:
		return false
	var s: Dictionary = p_state
	if int(s.get("version", 0)) != STATE_VERSION:
		return false
	for k in ["resources", "unlocked_resources", "awake", "dried", "awake_target", "priority", "buildings", "next_building_id", "founded_site", "satellites", "satellite_building", "satellite_progress", "active_buffs", "total_deaths"]:
		if not s.has(k):
			return false
	return s["resources"] is Dictionary and s["buildings"] is Array
