class_name EconomySystem
extends RefCounted
## v4 经济、人口、三态脱水、四维天体气候联动（光照/温度/辐射/潮汐）、磁层护盾/轨道镜/高能捕获塔、人列计算机、轨道方舟与火种轮回。

const GameDataScript = preload("res://scripts/sim/game_data.gd")
const PlanetMapScript = preload("res://scripts/sim/planet_map.gd")
const ResearchSystemScript = preload("res://scripts/sim/research.gd")

const STATE_VERSION := 3
const DEFAULT_PRIORITY: Array[String] = ["food", "living", "energy", "resource", "industry", "science", "space"]
const SATELLITE_COST: Dictionary = {"alloy": 55.0, "rare": 16.0, "fuel": 45.0}
const SATELLITE_BUILD_DAYS := 8.0
const MAX_SATELLITES := 12

const HUMAN_COMPUTER_FOOD := 80.0
const HUMAN_COMPUTER_MIN_AWAKE := 45.0
const HUMAN_COMPUTER_COOLDOWN := 250.0
const HUMAN_COMPUTER_FORECAST_DAYS := 90.0

const ARK_STAGES: Array = [
	{"name": "一阶·轨道船坞龙骨", "cost": {"alloy": 200.0, "rare": 45.0}, "days": 10.0},
	{"name": "二阶·重聚变推进矩阵", "cost": {"alloy": 280.0, "rare": 80.0, "fuel": 100.0}, "days": 12.0},
	{"name": "三阶·文明火种冷冻舱", "cost": {"alloy": 340.0, "rare": 100.0, "food": 180.0}, "days": 12.0},
	{"name": "四阶·全民脱水登舰起航", "cost": {"alloy": 380.0, "rare": 120.0, "fuel": 140.0}, "days": 10.0},
]

var data: GameDataScript
var map: PlanetMapScript

var resources: Dictionary = {}
var unlocked_resources: Dictionary = {}
var awake: float = 30.0
var dried: float = 0.0
var awake_target: float = 1.0
var stance: String = "awake"                    # "awake" | "watchers" | "hibernate"
var watcher_focus: String = "survival"          # "survival" | "science" | "industry"
var hibernation_wake_mode: String = "habitable" # "habitable" | "manual"
var waking_from_hibernate: bool = false
var category_priority: Array[String] = DEFAULT_PRIORITY.duplicate()

var buildings: Array = []                       # Array[Dictionary]
var next_building_id: int = 1
var founded_site: int = -1

var satellites: int = 0
var satellite_building: bool = false
var satellite_progress: float = 0.0
var sat_rad_stress: float = 0.0

# 轨道方舟巨构（银河播火备份里程碑）
var ark_stage: int = 0                          # 0..4
var ark_building: bool = false
var ark_progress: float = 0.0

# 行星防卫与光学调温控制
var shield_enabled: bool = true
var mirror_mode: String = "off"                 # "off" | "shade" | "focus"
var shield_strength: float = 0.0
var mirror_strength: float = 0.0
var nova_harvest_active: bool = false
var nova_power_surge: float = 0.0

# 人列计算机（第二幕高潮行动）
var human_computer_days: float = 0.0            # 剩余 90 天临时预报覆盖天数
var human_computer_cooldown: float = 0.0
var human_computer_runs: int = 0

var active_buffs: Dictionary = {}               # buff_id -> remaining_days

# 最近一步统计（每日速率）
var power_gen: float = 0.0
var power_demand: float = 0.0
var power_ratio: float = 1.0
var knowledge_rate: float = 0.0
var active_engine_units: float = 0.0
var active_computer_centers: int = 0
var thermal_dome_active: bool = false
var desperate_science_active: bool = false
var net_rates: Dictionary = {}
var breakdowns: Dictionary = {}
var housing_cap: float = 0.0
var shelter_cap: float = 0.0
var shelter_quality: float = 0.0
var vault_cap: float = 0.0
var fire_vault_cap: float = 0.0
var protected_fire_seed: float = 0.0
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
		"food": 130.0,
		"stone": 25.0,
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
	stance = "awake"
	watcher_focus = "survival"
	hibernation_wake_mode = "habitable"
	waking_from_hibernate = false
	category_priority = DEFAULT_PRIORITY.duplicate()
	buildings.clear()
	next_building_id = 1
	founded_site = -1
	satellites = 0
	satellite_building = false
	satellite_progress = 0.0
	sat_rad_stress = 0.0
	ark_stage = 0
	ark_building = false
	ark_progress = 0.0
	shield_enabled = true
	mirror_mode = "off"
	shield_strength = 0.0
	mirror_strength = 0.0
	nova_harvest_active = false
	nova_power_surge = 0.0
	human_computer_days = 0.0
	human_computer_cooldown = 0.0
	human_computer_runs = 0
	active_buffs.clear()
	power_gen = 0.0
	power_demand = 0.0
	power_ratio = 1.0
	knowledge_rate = 0.0
	active_engine_units = 0.0
	active_computer_centers = 0
	thermal_dome_active = false
	desperate_science_active = false
	housing_cap = 0.0
	shelter_cap = 0.0
	shelter_quality = 0.0
	vault_cap = 0.0
	fire_vault_cap = 0.0
	protected_fire_seed = 0.0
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


# ── 脱水姿态与留守策略 ───────────────────────────────

func set_awake_target(p_ratio: float) -> void:
	var prev_stance := stance
	awake_target = clampf(p_ratio, 0.0, 1.0)
	if awake_target <= 0.02:
		stance = "hibernate"
		waking_from_hibernate = false
	elif awake_target >= 0.98:
		stance = "awake"
		if prev_stance == "hibernate" and awake < 5.0 and dried >= 1.0:
			waking_from_hibernate = true
	else:
		stance = "watchers"
		if prev_stance == "hibernate" and awake < 5.0 and dried >= 1.0:
			waking_from_hibernate = true


func set_stance(p_stance: String, p_ratio: float = -1.0) -> void:
	var prev_stance := stance
	match p_stance:
		"awake":
			stance = "awake"
			awake_target = 1.0
			if prev_stance == "hibernate" and awake < 5.0 and dried >= 1.0:
				waking_from_hibernate = true
		"hibernate":
			stance = "hibernate"
			awake_target = 0.0
			waking_from_hibernate = false
		"watchers":
			stance = "watchers"
			awake_target = clampf(p_ratio if p_ratio >= 0.0 else 0.25, 0.05, 0.85)
			if prev_stance == "hibernate" and awake < 5.0 and dried >= 1.0:
				waking_from_hibernate = true


func set_watcher_focus(p_focus: String) -> void:
	if p_focus in ["survival", "science", "industry"]:
		watcher_focus = p_focus


func set_hibernation_wake_mode(p_mode: String) -> void:
	if p_mode in ["habitable", "manual"]:
		hibernation_wake_mode = p_mode


func is_hibernating() -> bool:
	return stance == "hibernate" and awake < 1.0 and dried >= 1.0


func set_shield_enabled(p_enabled: bool) -> void:
	shield_enabled = p_enabled


func set_mirror_mode(p_mode: String) -> void:
	if p_mode in ["off", "shade", "focus"]:
		mirror_mode = p_mode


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
			result.append({
				"site": int(b["site"]),
				"radius_deg": rad,
				"extra_vision_deg": float(def.get("extra_vision_deg", 0.0)),
			})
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
		mult = pow(1.4, float(extra_settlements))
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
	var frontier_ok := bool(def.get("allow_visible_frontier", false))
	if frontier_ok:
		if not map.is_visible(p_site_id):
			return {"ok": false, "reason": "不在远望可见范围内"}
	elif not map.is_in_territory(p_site_id):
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
	var frontier_ok := bool(def.get("allow_visible_frontier", false))
	for sid in map.get_site_count():
		var reach_ok := map.is_visible(sid) if frontier_ok else map.is_in_territory(sid)
		if not reach_ok or occupied.has(sid):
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
	if count_active("launch_pad") <= 0:
		return {"ok": false, "reason": "需要至少 1 座运行中的发射场"}
	if not spend(SATELLITE_COST):
		return {"ok": false, "reason": "发射材料不足（需 55 合金、16 稀有、45 燃料）"}
	satellite_building = true
	satellite_progress = 0.0
	return {"ok": true}


## 启动「人列计算机」史诗阵列推演：消耗食物与清醒人力，换取 90 天精准预报 + 天象数据 + 知识。
func run_human_computer(p_research: ResearchSystemScript) -> Dictionary:
	if founded_site < 0:
		return {"ok": false, "reason": "尚未确立文明发源地"}
	if p_research != null and p_research.get_current_era() < 1:
		return {"ok": false, "reason": "需进入农耕时代并建立规模聚落后方可组织人列计算机"}
	if human_computer_cooldown > 0.5:
		return {"ok": false, "reason": "阵列筹备冷却中（还需 %.0f 天）" % human_computer_cooldown}
	if awake < HUMAN_COMPUTER_MIN_AWAKE:
		return {"ok": false, "reason": "至少需要 %.0f 名清醒人口组成人列算子阵列" % HUMAN_COMPUTER_MIN_AWAKE}
	if not spend({"food": HUMAN_COMPUTER_FOOD}):
		return {"ok": false, "reason": "口粮不足（需要 %.0f 食物供应阵列）" % HUMAN_COMPUTER_FOOD}
	human_computer_days = HUMAN_COMPUTER_FORECAST_DAYS
	human_computer_cooldown = HUMAN_COMPUTER_COOLDOWN
	human_computer_runs += 1
	grant({"astro_data": 140.0})
	return {"ok": true, "knowledge_bonus": 260.0, "astro_bonus": 140.0, "forecast_days": int(HUMAN_COMPUTER_FORECAST_DAYS)}


## 推进轨道方舟巨构下一阶段（0 -> 4）。
func advance_ark_stage(p_research: ResearchSystemScript) -> Dictionary:
	if p_research != null and not p_research.is_done("rocketry"):
		return {"ok": false, "reason": "需先研究「火箭」"}
	if count_active("orbital_shipyard") <= 0:
		return {"ok": false, "reason": "需要先建成并运转 1 座「轨道方舟船坞」"}
	if ark_stage >= ARK_STAGES.size():
		return {"ok": false, "reason": "星海方舟已全部完工"}
	if ark_building:
		return {"ok": false, "reason": "当前方舟阶段正在总装中"}
	var stage_def: Dictionary = ARK_STAGES[ark_stage]
	if ark_stage == ARK_STAGES.size() - 1:
		if get_total_population() < 120.0:
			return {"ok": false, "reason": "登舰起航至少需要 120 名文明人口"}
		if exposed_dried >= 1.0:
			return {"ok": false, "reason": "尚有露天干体未收纳，请先确保全部干体入库"}
	var cost: Dictionary = stage_def["cost"]
	if not spend(cost):
		return {"ok": false, "reason": "方舟总装材料不足", "cost": cost}
	ark_building = true
	ark_progress = 0.0
	return {"ok": true, "stage": ark_stage + 1, "stage_name": str(stage_def["name"])}


## 文明轮回重启：地表非地下建筑风化损毁，挑选最多 2 处重要地表建筑化作我方前代遗迹，火种干体复苏。
func apply_cycle_rebirth(p_survivors: float, p_visible_margin: float) -> Dictionary:
	var survivors := maxf(15.0, p_survivors)
	var ruined_names: Array[String] = []
	var new_cycle_ruins: Array[int] = []
	var keep_buildings: Array = []

	for b in buildings:
		var btype := str(b["type"])
		var def := data.get_building(btype)
		var is_ug := bool(def.get("underground", false))
		if btype == "tribal_camp" or is_ug:
			b["durability"] = maxf(0.55, float(b["durability"]))
			if b["state"] == "ruin":
				b["state"] = "active"
			keep_buildings.append(b)
		else:
			if new_cycle_ruins.size() < 2 and btype in ["calendar_tower", "university", "observatory", "town", "village", "launch_pad", "smelter"]:
				new_cycle_ruins.append(int(b["site"]))
				ruined_names.append(str(def.get("name", btype)))
			else:
				b["durability"] = maxf(0.0, float(b["durability"]) - 0.65)
				if float(b["durability"]) <= 0.15:
					b["durability"] = 0.0
					b["state"] = "ruin"
					ruined_names.append(str(def.get("name", btype)))
				keep_buildings.append(b)

	buildings = keep_buildings
	if map != null:
		for sid in new_cycle_ruins:
			map.add_cycle_ruin(sid)
		refresh_map_territory(p_visible_margin)

	awake = survivors
	dried = 0.0
	stance = "awake"
	awake_target = 1.0
	resources["food"] = maxf(float(resources.get("food", 0.0)), survivors * 6.0)
	resources["stone"] = maxf(float(resources.get("stone", 0.0)), 40.0)
	_recompute_static_caps()
	return {
		"survivors": int(roundf(survivors)),
		"cycle_ruins": new_cycle_ruins,
		"ruined_count": ruined_names.size(),
	}


func add_buff(p_id: String, p_days: float) -> void:
	active_buffs[p_id] = maxf(float(active_buffs.get(p_id, 0.0)), p_days)


func has_buff(p_id: String) -> bool:
	return float(active_buffs.get(p_id, 0.0)) > 0.0


# ── 核心模拟步进 ────────────────────────────────────

## 推进 p_dt 天；返回本步事件摘要。
func step(p_dt: float, p_climate: Dictionary, p_research: ResearchSystemScript, p_engine_firing: bool = false) -> Dictionary:
	var summary := {
		"completed_buildings": [],
		"ruined_buildings": [],
		"satellite_launched": false,
		"satellite_lost": false,
		"ark_stage_completed": 0,
		"knowledge_gained": 0.0,
		"territory_dirty": false,
		"needs_rebirth": false,
		"rebirth_seed_pop": 0.0,
	}
	if p_dt <= 0.0 or founded_site < 0:
		return summary

	for bid in active_buffs.keys():
		active_buffs[bid] = float(active_buffs[bid]) - p_dt
		if float(active_buffs[bid]) <= 0.0:
			active_buffs.erase(bid)
	if human_computer_days > 0.0:
		human_computer_days = maxf(0.0, human_computer_days - p_dt)
	if human_computer_cooldown > 0.0:
		human_computer_cooldown = maxf(0.0, human_computer_cooldown - p_dt)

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
	var raw_rad := float(p_climate.get("raw_radiation", rad))
	var light := float(p_climate.get("light", 1.0))
	var tide := float(p_climate.get("tide", 1.0))
	var severity := float(p_climate.get("severity", 0.0))
	var s_rad := float(p_climate.get("s_rad", 0.0))
	var dominant := str(p_climate.get("dominant", "none"))

	desperate_science_active = (stance == "watchers" and watcher_focus == "science" and severity > 0.34 and awake >= 2.0)

	# 1. 建筑施工推进（全民休眠时施工暂停）
	var build_speed := 0.0 if is_hibernating() else 1.0
	if build_speed > 0.0:
		for b in buildings:
			if b["state"] != "building":
				continue
			var def := data.get_building(str(b["type"]))
			var days := maxf(0.1, float(def.get("build_days", 3.0)))
			b["progress"] = minf(1.0, float(b["progress"]) + (p_dt * build_speed) / days)
			if float(b["progress"]) >= 1.0 - 1e-6:
				b["progress"] = 1.0
				b["state"] = "active"
				(summary["completed_buildings"] as Array).append(b["id"])
				if float(def.get("territory_radius", 0.0)) > 0.0:
					summary["territory_dirty"] = true

	if summary["territory_dirty"]:
		refresh_map_territory(float(mods.get("visible_margin_deg", 10.0)))

	# 2. 卫星与方舟总装推进
	if satellite_building and count_active("launch_pad") > 0 and build_speed > 0.0:
		satellite_progress += p_dt / SATELLITE_BUILD_DAYS
		if satellite_progress >= 1.0:
			satellite_building = false
			satellite_progress = 0.0
			satellites = mini(MAX_SATELLITES, satellites + 1)
			refresh_map_territory(float(mods.get("visible_margin_deg", 10.0)))
			summary["satellite_launched"] = true
			summary["territory_dirty"] = true

	if ark_building and ark_stage < ARK_STAGES.size() and count_active("orbital_shipyard") > 0 and build_speed > 0.0:
		var stage_days := maxf(1.0, float(ARK_STAGES[ark_stage]["days"]))
		var dock_eff := maxf(0.2, power_ratio)
		ark_progress += (p_dt * dock_eff) / stage_days
		if ark_progress >= 1.0:
			ark_building = false
			ark_progress = 0.0
			ark_stage += 1
			summary["ark_stage_completed"] = ark_stage

	# 3. 岗位按行业优先级自动分配（留守模式按聚焦部门动态前置）
	var effective_priority := _effective_priority()
	var avail_workers := int(floor(awake))
	employed_workers = 0
	total_worker_demand = 0
	var by_cat: Dictionary = {}
	for cat in effective_priority:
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
	for cat in effective_priority:
		for b in by_cat.get(cat, []):
			var req := int(b["required"])
			if req <= 0:
				continue
			var take := mini(req, remaining_w)
			b["assigned"] = take
			remaining_w -= take
			employed_workers += take

	# 4. 电力供需计算（含地热潮汐增益、太阳能光照、高能捕获塔能浪激增、AI 休眠自持与防卫待机零功耗）
	var ai_failover := 0.0
	if p_research != null:
		if p_research.is_done("automation"):
			ai_failover = 0.90
		elif p_research.is_done("computing"):
			ai_failover = 0.70
	power_gen = 0.0
	power_demand = 0.0
	nova_power_surge = 0.0
	nova_harvest_active = false
	for b in buildings:
		if b["state"] != "active":
			continue
		var btype := str(b["type"])
		var def := data.get_building(btype)
		var pwr := float(def.get("power", 0.0))
		var req := int(b["required"])
		var wratio := 1.0 if req <= 0 else float(b["assigned"]) / float(req)
		if ai_failover > 0.0 and (btype in ["geothermal", "fission", "fusion"] or bool(def.get("is_shield", false)) or bool(def.get("is_mirror", false)) or bool(def.get("is_engine", false))):
			wratio = maxf(wratio, ai_failover)
		if bool(def.get("is_shield", false)) and not shield_enabled:
			continue
		if bool(def.get("is_mirror", false)) and mirror_mode == "off":
			continue
		if bool(def.get("is_nova_collector", false)) and raw_rad > 3.0 and wratio > 0.0:
			var ns := clampf((raw_rad - 3.0) / 10.0, 0.25, 2.0)
			var surge := 160.0 * wratio * ns * grid_buff
			power_gen += surge
			nova_power_surge += surge
			nova_harvest_active = true
		if pwr > 0.0:
			var out_eff := _outdoor_efficiency(def, temp, s_rad)
			var solar_f := light if bool(def.get("solar_scale", false)) else 1.0
			var tide_geo := clampf(1.0 + maxf(0.0, tide - 1.5) * 0.35, 1.0, 2.0) if btype == "geothermal" else 1.0
			var in_ratio := _input_availability(def, wratio * out_eff, p_dt)
			power_gen += pwr * wratio * out_eff * solar_f * tide_geo * in_ratio * grid_buff
		elif pwr < 0.0:
			if req <= 0 or int(b["assigned"]) > 0 or wratio > 0.01:
				power_demand += -pwr
	power_ratio = 1.0 if power_demand <= 1e-6 else clampf(power_gen / power_demand, 0.0, 1.0)

	# 5. 生产、消费、行星防卫与容量汇总
	_reset_rates()
	knowledge_rate = 0.0
	active_engine_units = 0.0
	active_computer_centers = 0
	shield_strength = 0.0
	mirror_strength = 0.0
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
		if ai_failover > 0.0 and (btype in ["geothermal", "fission", "fusion"] or bool(def.get("is_shield", false)) or bool(def.get("is_mirror", false)) or bool(def.get("is_engine", false))):
			wratio = maxf(wratio, ai_failover)
		if (bool(def.get("is_shield", false)) and not shield_enabled) \
				or (bool(def.get("is_mirror", false)) and mirror_mode == "off"):
			b["eff"] = 0.0
			b["breakdown"] = {"state": "standby"}
			continue
		var p_eff := power_ratio if float(def.get("power", 0.0)) < 0.0 else 1.0
		var out_eff := _outdoor_efficiency(def, temp, s_rad)
		# 光照联动：极暗长夜中户外光合食物设施减产；强潮汐冲刷浅海采藻设施
		if btype in ["algae_gatherer", "forager", "farm", "algae_farm"] and light < 0.25:
			out_eff *= clampf(0.20 + (light / 0.25) * 0.80, 0.20, 1.0)
		if btype in ["algae_gatherer", "algae_farm"] and tide > 2.2:
			out_eff *= clampf(1.0 - (tide - 2.2) * 0.22, 0.25, 1.0)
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
				var desp_k := 1.55 if desperate_science_active else 1.0
				rate *= knowledge_buff * desp_k
				knowledge_rate += rate
			elif k == "astro_data":
				var desp_a := 2.8 if (desperate_science_active and bool(def.get("is_observatory", false))) else 1.0
				rate *= astro_buff * desp_a
				resources["astro_data"] = float(resources.get("astro_data", 0.0)) + rate * p_dt
				unlocked_resources["astro_data"] = true
				_record_flow("astro_data", bname, rate)
			else:
				resources[k] = float(resources.get(k, 0.0)) + rate * p_dt
				unlocked_resources[k] = true
				_record_flow(k, bname, rate)

		# 高能捕获塔在耀斑 / 恒星碰撞能浪中逆向收割天象数据与突破知识
		if bool(def.get("is_nova_collector", false)) and raw_rad > 3.0 and wratio > 0.0:
			var ns := clampf((raw_rad - 3.0) / 10.0, 0.25, 2.0)
			var astro_surge := 45.0 * wratio * ns * astro_buff
			var know_surge := 75.0 * wratio * ns * knowledge_buff
			resources["astro_data"] = float(resources.get("astro_data", 0.0)) + astro_surge * p_dt
			unlocked_resources["astro_data"] = true
			_record_flow("astro_data", "%s·能浪捕获" % bname, astro_surge)
			knowledge_rate += know_surge

		if bool(def.get("is_engine", false)):
			active_engine_units += float(def.get("engine_units", 1.0)) * base_eff * in_ratio
		if bool(def.get("is_shield", false)) and shield_enabled:
			shield_strength = minf(1.0, shield_strength + float(def.get("shield_power", 0.5)) * base_eff * in_ratio)
		if bool(def.get("is_mirror", false)) and mirror_mode != "off":
			mirror_strength = minf(1.0, mirror_strength + float(def.get("mirror_power", 0.5)) * base_eff)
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
				"is_fire_vault": bool(def.get("is_fire_vault", false)),
			})

	if has_buff("temp_vault"):
		vaults.append({"cap": 60.0, "max_temp": 70.0, "rad_proof": false, "is_fire_vault": false})
	shelter_quality = shelter_q_sum / shelter_cap if shelter_cap > 0.0 else 0.0
	vault_cap = 0.0
	fire_vault_cap = 0.0
	for v in vaults:
		vault_cap += float(v["cap"])
		if bool(v["is_fire_vault"]):
			fire_vault_cap += float(v["cap"])
	exposed_dried = maxf(0.0, dried - vault_cap)
	thermal_dome_active = p_engine_firing and active_engine_units >= 0.8 and power_ratio >= 0.65

	summary["knowledge_gained"] = knowledge_rate * p_dt

	# 6. 脱水 / 复苏过渡（主动休眠苏醒正常浸泡；非休眠态地表清醒者死绝时不向外送干体，交由火种轮回接管）
	if awake >= 5.0 or dried < 0.5:
		waking_from_hibernate = false
	var total_pop := awake + dried
	var surface_collapsed := (not waking_from_hibernate) and awake < 1.0 and stance != "hibernate" and fire_vault_cap >= 10.0 and dried >= 10.0
	if total_pop > 0.0 and not surface_collapsed:
		var target_a := total_pop * clampf(awake_target, 0.0, 1.0)
		if awake > target_a:
			var move := minf(awake - target_a, total_pop * 0.35 * p_dt)
			awake -= move
			dried += move
		elif awake < target_a and (waking_from_hibernate or awake >= 1.0 or severity <= 0.34):
			var want := minf(target_a - awake, total_pop * 0.25 * p_dt)
			var affordable := float(resources.get("food", 0.0)) / 0.4
			var emergency := maxf(0.0, 5.0 - awake) if affordable < 0.1 else 0.0
			var move := minf(want, affordable + emergency)
			if move > 0.0:
				var paid := minf(move, affordable)
				awake += move
				dried = maxf(0.0, dried - move)
				var fcost := paid * 0.4
				if fcost > 0.0:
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
		last_casualties_starve = minf(awake, unfed * 0.06 * p_dt)
		awake = maxf(0.0, awake - last_casualties_starve)
		total_deaths += last_casualties_starve

	var food_factor := 0.0
	if float(resources["food"]) > 0.01:
		food_factor = 1.0 if float(net_rates.get("food", 0.0)) >= 0.0 else 0.5
	var housing_factor := clampf((housing_cap - awake) / maxf(25.0, housing_cap * 0.35), 0.0, 1.0)
	var weather_ok_birth := severity <= 0.25 or (shelter_cap >= awake and shelter_quality >= 0.80)
	if awake >= 2.0 and food_factor > 0.0 and housing_factor > 0.0 and weather_ok_birth:
		awake += awake * 0.0065 * food_factor * housing_factor * p_dt

	# 8. 清醒人口环境暴露伤亡（严寒/酷热真正致命，倒逼脱水与庇护决策；余热穹顶下地下庇护几乎免受深空极寒）
	last_casualties_exposure = 0.0
	if severity > 0.0 and awake > 0.0:
		var base_death := minf(0.35, 0.018 * severity + 0.045 * severity * severity)
		if dominant == "cold":
			base_death *= cold_mult
		if desperate_science_active:
			base_death *= 1.25
		var f_prot := minf(1.0, shelter_cap / maxf(0.01, awake))
		var eff_q := shelter_quality
		if thermal_dome_active and dominant == "cold" and shelter_quality >= 0.80:
			eff_q = maxf(eff_q, 0.996)
		last_casualties_exposure = minf(awake, awake * base_death * (1.0 - f_prot * eff_q) * p_dt)
		awake = maxf(0.0, awake - last_casualties_exposure)
		total_deaths += last_casualties_exposure

	# 9. 脱水人口（火种库优先分配、库内与露天损耗）
	last_casualties_dried = 0.0
	protected_fire_seed = 0.0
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
			var lost := 0.0
			if over_t > 0.0 or over_r > 0.0:
				lost = stored * 0.01 * (over_t + over_r) * p_dt
				last_casualties_dried += lost
			if bool(v["is_fire_vault"]):
				protected_fire_seed += maxf(0.0, stored - lost)
		exposed_dried = rem_dried
		if rem_dried > 0.0:
			var exp_rate := 0.0005 + 0.025 * maxf(0.0, temp - 45.0) / 30.0 + 0.025 * s_rad
			last_casualties_dried += rem_dried * exp_rate * p_dt
		last_casualties_dried = minf(dried, last_casualties_dried)
		dried = maxf(0.0, dried - last_casualties_dried)
		total_deaths += last_casualties_dried

	# 10. 建筑耐久磨损与未屏蔽卫星辐射损伤（区分地下设施、强潮汐地震、休眠封存减耗与余热穹顶极寒免疫）
	var tide_dmg_base := maxf(0.0, tide - 3.0) * 0.008
	if severity > 0.5 or tide_dmg_base > 0.0:
		var hib_scale := 0.35 if is_hibernating() else 1.0
		for b in buildings:
			if b["state"] in ["building", "ruin"]:
				continue
			var btype := str(b["type"])
			var def := data.get_building(btype)
			var is_ug := bool(def.get("underground", false))
			if is_ug and thermal_dome_active and dominant == "cold" and tide_dmg_base <= 0.0:
				continue
			var eff_hard := hardness + (2.2 if is_ug else 0.0)
			var daily_dmg := 0.0
			if severity > eff_hard:
				daily_dmg += minf(0.04, 0.045 * (severity - eff_hard) * hib_scale)
				if is_ug:
					daily_dmg = minf(0.012, daily_dmg * 0.4)
			if not is_ug and tide_dmg_base > 0.0:
				daily_dmg += minf(0.025, tide_dmg_base * hib_scale)
			if daily_dmg <= 0.0:
				continue
			var min_d := 0.15 if (btype == "tribal_camp" or bool(def.get("is_fire_vault", false))) else 0.0
			b["durability"] = maxf(min_d, float(b["durability"]) - daily_dmg * p_dt)
			if float(b["durability"]) <= 0.0:
				b["state"] = "ruin"
				(summary["ruined_buildings"] as Array).append(b["id"])
				if float(def.get("territory_radius", 0.0)) > 0.0:
					summary["territory_dirty"] = true
	# 强有效辐射击毁未受磁层护盾保护的近地卫星
	if rad > 6.5 and satellites > 0:
		sat_rad_stress += (rad - 6.5) * 0.012 * p_dt
		if sat_rad_stress >= 1.0:
			sat_rad_stress = 0.0
			satellites = maxi(0, satellites - 1)
			summary["satellite_lost"] = true
			summary["territory_dirty"] = true
	else:
		sat_rad_stress = maxf(0.0, sat_rad_stress - 0.02 * p_dt)
	if summary["territory_dirty"]:
		refresh_map_territory(float(mods.get("visible_margin_deg", 10.0)))

	# 11. 检查是否触发文明火种轮回（非休眠/非苏醒状态下清醒人口覆灭，但火种库仍有 ≥10 名受保护干体）
	if (not waking_from_hibernate) and awake < 1.0 and stance != "hibernate" and protected_fire_seed >= 10.0:
		summary["needs_rebirth"] = true
		summary["rebirth_seed_pop"] = protected_fire_seed
	elif awake + dried < 0.5:
		awake = 0.0
		dried = 0.0

	return summary


func _effective_priority() -> Array[String]:
	if stance != "watchers":
		return category_priority
	var lead: Array[String] = []
	match watcher_focus:
		"science":
			lead = ["energy", "space", "science", "living", "food"]
		"industry":
			lead = ["energy", "space", "resource", "industry", "food"]
		_:
			lead = ["energy", "space", "living", "food"]
	var out: Array[String] = []
	for c in lead:
		if not (c in out):
			out.append(c)
	for c in category_priority:
		if not (c in out):
			out.append(c)
	return out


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
	fire_vault_cap = 0.0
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
		if bool(def.get("is_fire_vault", false)):
			fire_vault_cap += v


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
	if float(p_def.get("extra_vision_deg", 0.0)) > 0.0:
		parts.append("远望 +%.0f°" % float(p_def["extra_vision_deg"]))
	if bool(p_def.get("underground", false)):
		parts.append("地下耐候")
	if site_m > 1.01:
		parts.append("地利 ×%.1f" % site_m)
	if bool(p_def.get("outdoor", false)) and out_eff < 0.99:
		parts.append("当前户外效率 %.0f%%" % (out_eff * 100.0))
	if map != null:
		var site_dep := map.get_deposit(p_site)
		if site_dep in ["metal", "fuel", "rare", "geothermal"] \
				and str(p_def.get("require_deposit", "")) != site_dep \
				and str(p_def.get("bonus_deposit", "")) != site_dep:
			parts.append("⚠ 将占用%s矿位" % PlanetMapScript.DEPOSIT_NAMES.get(site_dep, site_dep))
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


func get_ark_view() -> Dictionary:
	var next_def: Dictionary = ARK_STAGES[ark_stage] if ark_stage < ARK_STAGES.size() else {}
	return {
		"stage": ark_stage,
		"total_stages": ARK_STAGES.size(),
		"building": ark_building,
		"progress": ark_progress,
		"has_shipyard": count_active("orbital_shipyard") > 0,
		"next_name": str(next_def.get("name", "已启航播火")),
		"next_cost": next_def.get("cost", {}),
	}


func get_defense_view() -> Dictionary:
	return {
		"shield_enabled": shield_enabled,
		"shield_strength": shield_strength,
		"shield_count": count_active("magnetosphere_shield"),
		"mirror_mode": mirror_mode,
		"mirror_strength": mirror_strength,
		"mirror_count": count_active("orbital_mirror"),
		"nova_collector_count": count_active("nova_collector"),
		"nova_harvest_active": nova_harvest_active,
		"nova_power_surge": nova_power_surge,
		"thermal_dome_active": thermal_dome_active,
		"active_engine_units": active_engine_units,
		"thruster_count": count_active("impulse_thruster"),
		"engine_count": count_active("planetary_engine"),
	}


func get_population_view() -> Dictionary:
	return {
		"awake": awake,
		"dried": dried,
		"total": awake + dried,
		"awake_target": awake_target,
		"stance": stance,
		"watcher_focus": watcher_focus,
		"hibernation_wake_mode": hibernation_wake_mode,
		"is_hibernating": is_hibernating(),
		"desperate_science": desperate_science_active,
		"employed": employed_workers,
		"idle": maxi(0, int(floor(awake)) - employed_workers),
		"worker_demand": total_worker_demand,
		"housing": housing_cap,
		"shelter": shelter_cap,
		"shelter_quality": shelter_quality,
		"vault": vault_cap,
		"fire_vault": fire_vault_cap,
		"protected_fire_seed": protected_fire_seed,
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
		"underground": bool(def.get("underground", false)),
		"power": float(def.get("power", 0.0)),
		"can_demolish": str(b["type"]) != "tribal_camp",
		"can_repair": float(b["durability"]) < 0.999 or b["state"] == "ruin",
		"upgrade_to": up_to,
		"upgrade_name": str(data.get_building(up_to).get("name", "")) if not up_to.is_empty() else "",
		"can_upgrade": can_up,
		"is_launch_pad": bool(def.get("is_launch_pad", false)),
		"is_shipyard": bool(def.get("is_shipyard", false)),
		"is_engine": bool(def.get("is_engine", false)),
		"is_shield": bool(def.get("is_shield", false)),
		"is_mirror": bool(def.get("is_mirror", false)),
		"is_nova_collector": bool(def.get("is_nova_collector", false)),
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
		"stance": stance,
		"watcher_focus": watcher_focus,
		"hibernation_wake_mode": hibernation_wake_mode,
		"priority": category_priority.duplicate(),
		"buildings": b_out,
		"next_building_id": next_building_id,
		"founded_site": founded_site,
		"satellites": satellites,
		"satellite_building": satellite_building,
		"satellite_progress": satellite_progress,
		"sat_rad_stress": sat_rad_stress,
		"ark_stage": ark_stage,
		"ark_building": ark_building,
		"ark_progress": ark_progress,
		"shield_enabled": shield_enabled,
		"mirror_mode": mirror_mode,
		"human_computer_days": human_computer_days,
		"human_computer_cooldown": human_computer_cooldown,
		"human_computer_runs": human_computer_runs,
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
	stance = str(p_state["stance"])
	watcher_focus = str(p_state["watcher_focus"])
	hibernation_wake_mode = str(p_state["hibernation_wake_mode"])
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
	sat_rad_stress = float(p_state.get("sat_rad_stress", 0.0))
	ark_stage = int(p_state["ark_stage"])
	ark_building = bool(p_state["ark_building"])
	ark_progress = float(p_state["ark_progress"])
	shield_enabled = bool(p_state.get("shield_enabled", true))
	mirror_mode = str(p_state.get("mirror_mode", "off"))
	human_computer_days = float(p_state["human_computer_days"])
	human_computer_cooldown = float(p_state["human_computer_cooldown"])
	human_computer_runs = int(p_state["human_computer_runs"])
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
	for k in ["resources", "unlocked_resources", "awake", "dried", "awake_target", "stance", "watcher_focus", "hibernation_wake_mode", "priority", "buildings", "next_building_id", "founded_site", "satellites", "satellite_building", "satellite_progress", "ark_stage", "ark_building", "ark_progress", "human_computer_days", "human_computer_cooldown", "human_computer_runs", "active_buffs", "total_deaths"]:
		if not s.has(k):
			return false
	return s["resources"] is Dictionary and s["buildings"] is Array
