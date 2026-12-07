class_name ProgressionSystem
extends RefCounted
## v2 进度系统：阶段目标、状态触发事件、前代遗迹发掘、编年史与胜负判定。

const GameDataScript = preload("res://scripts/sim/game_data.gd")
const SkyModelScript = preload("res://scripts/sim/sky_model.gd")
const PlanetMapScript = preload("res://scripts/sim/planet_map.gd")
const EconomySystemScript = preload("res://scripts/sim/economy.gd")
const ResearchSystemScript = preload("res://scripts/sim/research.gd")

const STATE_VERSION := 1
const TAMED_DAYS_REQUIRED := 120.0
const RUIN_EXCAVATION_FOOD := 15.0

var data: GameDataScript
var objectives_done: Dictionary = {}       # obj_id -> true
var events_triggered: Dictionary = {}      # event_id -> true (for once)
var event_cooldowns: Dictionary = {}       # event_id -> ready_day
var pending_event: Dictionary = {}
var ruins_excavated: Array[int] = []       # site_ids
var chronicle: Array = []                  # Array[Dictionary]

var saw_cold_season: bool = false
var saw_chaos_harsh: bool = false
var tamed_streak_days: float = 0.0
var chaos_episodes: int = 0
var _in_harsh_episode: bool = false
var _episode_start_day: float = 0.0
var _episode_start_deaths: float = 0.0

var victory_type: String = ""              # "" | "tamed" | "escape"
var victory_acknowledged: bool = false
var game_over_reason: String = ""


func setup(p_data: GameDataScript) -> void:
	data = p_data
	reset()


func reset() -> void:
	objectives_done.clear()
	events_triggered.clear()
	event_cooldowns.clear()
	pending_event.clear()
	ruins_excavated.clear()
	chronicle.clear()
	saw_cold_season = false
	saw_chaos_harsh = false
	tamed_streak_days = 0.0
	chaos_episodes = 0
	_in_harsh_episode = false
	_episode_start_day = 0.0
	_episode_start_deaths = 0.0
	victory_type = ""
	victory_acknowledged = false
	game_over_reason = ""


func add_chronicle(p_day: float, p_kind: String, p_title: String, p_text: String) -> void:
	chronicle.append({
		"day": int(floor(p_day)),
		"kind": p_kind,
		"title": p_title,
		"text": p_text,
	})
	if chronicle.size() > 200:
		chronicle.pop_front()


func step(p_dt: float, p_day: float, p_sky: SkyModelScript, p_map: PlanetMapScript,
		p_econ: EconomySystemScript, p_research: ResearchSystemScript) -> Dictionary:
	var out := {
		"objectives_completed": [],
		"event_triggered": {},
		"victory": "",
		"game_over": "",
	}
	if not game_over_reason.is_empty():
		return out

	var climate: Dictionary = p_sky.get_climate()
	var temp := float(climate["temperature"])
	var severity := float(climate["severity"])
	if temp < 5.0:
		saw_cold_season = true
	if p_sky.is_chaotic() and severity > 0.34 and p_econ.dried >= 5.0:
		saw_chaos_harsh = true

	# 乱纪元严酷片段统计
	if p_sky.is_chaotic():
		if severity > 0.34 and not _in_harsh_episode:
			_in_harsh_episode = true
			_episode_start_day = p_day
			_episode_start_deaths = p_econ.total_deaths
			chaos_episodes += 1
		elif severity <= 0.05 and _in_harsh_episode:
			_in_harsh_episode = false
			var lost := int(roundf(p_econ.total_deaths - _episode_start_deaths))
			add_chronicle(p_day, "chaos", "第 %d 次乱纪元危机平息" % chaos_episodes,
				"持续 %.0f 天，期间逝去约 %d 人。" % [p_day - _episode_start_day, lost])

	# 1. 阶段目标判定（只结算当前及之前时代的目标）
	var current_era := p_research.get_current_era()
	for obj in data.objectives:
		var oid := str(obj["id"])
		if objectives_done.has(oid):
			continue
		if int(obj.get("era", 0)) > current_era:
			continue
		if _check_objective(oid, p_sky, p_econ, p_research):
			objectives_done[oid] = true
			var rk := float(obj.get("reward_knowledge", 0.0))
			var ra := float(obj.get("reward_astro", 0.0))
			if rk > 0.0:
				p_research.add_knowledge(rk)
			if ra > 0.0:
				p_econ.grant({"astro_data": ra})
			add_chronicle(p_day, "objective", "达成目标：%s" % str(obj["title"]), str(obj["desc"]))
			(out["objectives_completed"] as Array).append(obj)

	# 2. 状态触发事件（同一时刻最多一个待决）
	if pending_event.is_empty() and p_econ.founded_site >= 0:
		var ev := _pick_triggered_event(p_day, p_sky, p_map, p_econ, p_research)
		if not ev.is_empty():
			pending_event = ev.duplicate(true)
			pending_event["day"] = int(floor(p_day))
			out["event_triggered"] = pending_event

	# 3. 胜利判定
	if victory_type.is_empty() and p_econ.founded_site >= 0:
		var metrics: Dictionary = p_sky.get_orbit_metrics()
		if p_sky.engine_mode == "escape" and p_econ.active_engine_units >= 2.5 \
				and float(metrics["specific_energy"]) > 0.0 \
				and float(metrics["barycenter_distance"]) > 4000.0 \
				and p_econ.get_total_population() >= 200.0 \
				and p_econ.exposed_dried < 1.0:
			victory_type = "escape"
			add_chronicle(p_day, "victory", "《新家园远航：流浪行星》", "母星挣脱三体引力阱，携全文明驶向新星海。")
			out["victory"] = victory_type
		elif p_sky.is_chaotic() and p_sky.engine_mode == "stabilize" \
				and temp >= 5.0 and temp <= 35.0 \
				and float(metrics["nearest_star_distance"]) > 150.0:
			tamed_streak_days += p_dt
			if tamed_streak_days >= TAMED_DAYS_REQUIRED:
				victory_type = "tamed"
				add_chronicle(p_day, "victory", "《恒纪元永铸：驯服三体》", "母星在三体混沌引力场中连续锚定宜居带 120 天。")
				out["victory"] = victory_type
		else:
			tamed_streak_days = maxf(0.0, tamed_streak_days - p_dt * 2.0)

	# 4. 失败判定
	if p_econ.founded_site >= 0:
		var cat := p_sky.get_catastrophe()
		if p_econ.get_total_population() <= 0.0:
			game_over_reason = "文明覆灭：所有居民均已逝去。"
		elif cat == SkyModelScript.CATASTROPHE_COLLISION:
			game_over_reason = "被太阳吞没：母星坠入恒星烈焰。"
		elif cat == SkyModelScript.CATASTROPHE_EJECTION and victory_type != "escape":
			game_over_reason = "冰封长眠：母星被抛出三体星系，在永恒寒夜中沉睡。"
		if not game_over_reason.is_empty():
			add_chronicle(p_day, "gameover", "文明终结", game_over_reason)
			out["game_over"] = game_over_reason

	return out


func _check_objective(p_id: String, p_sky: SkyModelScript, p_econ: EconomySystemScript, p_research: ResearchSystemScript) -> bool:
	var pop := p_econ.get_total_population()
	match p_id:
		"found_civ":
			return p_econ.founded_site >= 0
		"two_food":
			return p_econ.count_active_category("food") >= 2
		"first_hut":
			return p_econ.count_active("hut") >= 1 or p_econ.count_active("stone_house") >= 1
		"first_research":
			return p_research.completed.size() >= 1
		"first_vault":
			return p_econ.vault_cap >= 60.0
		"store_food_200":
			return float(p_econ.resources.get("food", 0.0)) >= 200.0
		"survive_cold":
			return saw_cold_season and float(p_sky.get_climate()["temperature"]) >= 8.0 and pop > 0.0
		"pop_100":
			return pop >= 100.0
		"first_village":
			return p_econ.count_active("village") + p_econ.count_active("town") + p_econ.count_active("city") >= 1
		"learn_calendar":
			return p_research.is_done("calendar")
		"excavate_ruin":
			return not ruins_excavated.is_empty()
		"power_30":
			return p_econ.power_gen >= 30.0
		"first_alloy":
			return float(p_econ.resources.get("alloy", 0.0)) >= 20.0
		"shelter_half":
			return pop > 0.0 and p_econ.shelter_cap >= pop * 0.5
		"chaos_ready":
			return pop > 0.0 and (p_econ.vault_cap + p_econ.shelter_cap) >= pop
		"survive_chaos_heat":
			return saw_chaos_harsh and pop > 0.0
		"forecast_90":
			var fc := p_research.get_forecast_horizon(true, p_econ.active_computer_centers, p_econ.satellites)
			return int(fc["days"]) >= 90
		"pop_1000":
			return pop >= 1000.0
		"satellites_3":
			return p_econ.satellites >= 3
		"fusion_online":
			return p_econ.count_active("fusion") >= 1
		"engine_ignite":
			return p_econ.active_engine_units > 0.1 and p_sky.engine_mode != "off"
		"victory":
			return not victory_type.is_empty()
	return false


func _pick_triggered_event(p_day: float, p_sky: SkyModelScript, p_map: PlanetMapScript,
		p_econ: EconomySystemScript, p_research: ResearchSystemScript) -> Dictionary:
	var climate: Dictionary = p_sky.get_climate()
	var phen: Dictionary = p_sky.get_phenomenon()
	var marvels: Array = phen.get("marvels", [])
	var temp := float(climate["temperature"])

	for eid in data.event_order:
		var def: Dictionary = data.events[eid]
		if bool(def.get("once", false)) and events_triggered.has(eid):
			continue
		if p_day < float(event_cooldowns.get(eid, 0.0)):
			continue
		var hit := false
		match eid:
			"first_cold_warning":
				hit = temp < 8.0 and p_day > 60.0
			"exposed_dried_heat":
				hit = p_econ.exposed_dried >= 25.0 and temp > 34.0
			"calendar_broken":
				hit = p_sky.is_chaotic() and p_research.is_done("calendar")
			"flying_star_marvel":
				hit = "飞星" in marvels
			"tri_solar_day":
				hit = "三日凌空" in marvels
			"tri_solar_syzygy":
				hit = "三日连珠" in marvels
			"nomad_tribe":
				hit = p_day > 220.0 and p_econ.get_total_population() > 50.0 and float(p_econ.resources.get("food", 0.0)) > 240.0
			"bumper_harvest":
				hit = p_day > 260.0 and float(p_econ.resources.get("food", 0.0)) > 550.0
			"miner_discovery":
				hit = p_econ.count_active("mine") >= 1 and float(p_econ.resources.get("metal", 0.0)) >= 35.0
			"power_overload":
				hit = p_econ.power_demand > 5.0 and p_econ.power_ratio < 0.85
			"damaged_facilities":
				hit = p_econ.has_damaged_buildings()
			"scholars_debate":
				hit = p_day > 180.0 and p_research.completed.size() >= 2
			"ruin_signal":
				for sid in p_map.get_ruin_sites():
					if p_map.is_visible(sid) and not (sid in ruins_excavated):
						hit = true
						break
		if hit:
			return def
	return {}


func resolve_event(p_choice_id: String, p_day: float, p_econ: EconomySystemScript, p_research: ResearchSystemScript) -> Dictionary:
	if pending_event.is_empty():
		return {"ok": false, "reason": "当前没有待决事件"}
	var chosen: Dictionary = {}
	for ch in pending_event.get("choices", []):
		if str(ch["id"]) == p_choice_id:
			chosen = ch
			break
	if chosen.is_empty():
		return {"ok": false, "reason": "无效选项"}
	var cost: Dictionary = chosen.get("cost", {})
	if not p_econ.can_afford(cost):
		return {"ok": false, "reason": "资源不足，无法选择该项"}

	p_econ.spend(cost)
	var grant_dict: Dictionary = chosen.get("grant", {})
	if grant_dict.has("knowledge"):
		p_research.add_knowledge(float(grant_dict["knowledge"]))
	var res_grant: Dictionary = {}
	for k in grant_dict:
		if str(k) != "knowledge":
			res_grant[str(k)] = grant_dict[k]
	if not res_grant.is_empty():
		p_econ.grant(res_grant)
	if chosen.has("pop_delta"):
		p_econ.awake = maxf(0.0, p_econ.awake + float(chosen["pop_delta"]))
	if chosen.has("set_awake_target"):
		p_econ.awake_target = clampf(float(chosen["set_awake_target"]), 0.0, 1.0)
	if chosen.has("buff"):
		var bf: Dictionary = chosen["buff"]
		p_econ.add_buff(str(bf["id"]), float(bf["days"]))
	if chosen.has("repair_all"):
		p_econ.repair_all_fraction(float(chosen["repair_all"]))

	var eid := str(pending_event["id"])
	if bool(pending_event.get("once", false)):
		events_triggered[eid] = true
	var cd := float(pending_event.get("cooldown", 0.0))
	if cd > 0.0:
		event_cooldowns[eid] = p_day + cd
	add_chronicle(p_day, "event", str(pending_event["title"]), "抉择：%s" % str(chosen["label"]))
	pending_event.clear()
	return {"ok": true}


func excavate_ruin(p_site_id: int, p_day: float, p_map: PlanetMapScript, p_econ: EconomySystemScript, p_research: ResearchSystemScript) -> Dictionary:
	if not p_map.has_ruin(p_site_id):
		return {"ok": false, "reason": "此处没有前代遗迹"}
	if p_site_id in ruins_excavated:
		return {"ok": false, "reason": "该遗迹已发掘完毕"}
	if not p_map.is_in_territory(p_site_id):
		return {"ok": false, "reason": "需先扩张疆域覆盖此处遗迹"}
	if not p_econ.spend({"food": RUIN_EXCAVATION_FOOD}):
		return {"ok": false, "reason": "需要 %.0f 食物补给发掘队" % RUIN_EXCAVATION_FOOD}
	var lore_idx := mini(ruins_excavated.size(), maxi(0, data.ruin_lore.size() - 1))
	ruins_excavated.append(p_site_id)
	var lore: Dictionary = data.ruin_lore[lore_idx] if not data.ruin_lore.is_empty() else {"title": "远古残碑", "text": "", "knowledge": 100, "astro_data": 50}
	var rk := float(lore.get("knowledge", 100.0))
	var ra := float(lore.get("astro_data", 50.0))
	p_research.add_knowledge(rk)
	p_econ.grant({"astro_data": ra})
	add_chronicle(p_day, "ruin", str(lore["title"]), "%s（知识 +%.0f，天象 +%.0f）" % [str(lore["text"]), rk, ra])
	return {"ok": true, "lore": lore}


func get_active_objectives(p_current_era: int, p_limit: int = 3) -> Array:
	var out: Array = []
	for obj in data.objectives:
		var oid := str(obj["id"])
		if objectives_done.has(oid):
			continue
		if int(obj.get("era", 0)) > p_current_era + 1:
			continue
		out.append(obj)
		if out.size() >= p_limit:
			break
	return out


func get_objectives_view(p_current_era: int) -> Dictionary:
	return {
		"active": get_active_objectives(p_current_era, 3),
		"done_count": objectives_done.size(),
		"total_count": data.objectives.size(),
		"tamed_streak_days": tamed_streak_days,
		"tamed_required_days": TAMED_DAYS_REQUIRED,
	}


# ── 存档 ────────────────────────────────────────────

func get_state() -> Dictionary:
	return {
		"version": STATE_VERSION,
		"objectives_done": objectives_done.keys(),
		"events_triggered": events_triggered.keys(),
		"event_cooldowns": event_cooldowns.duplicate(),
		"pending_event": pending_event.duplicate(true),
		"ruins_excavated": ruins_excavated.duplicate(),
		"chronicle": chronicle.duplicate(true),
		"saw_cold_season": saw_cold_season,
		"saw_chaos_harsh": saw_chaos_harsh,
		"tamed_streak_days": tamed_streak_days,
		"chaos_episodes": chaos_episodes,
		"victory_type": victory_type,
		"victory_acknowledged": victory_acknowledged,
		"game_over_reason": game_over_reason,
	}


func load_state(p_state: Dictionary) -> bool:
	if not validate_state(p_state):
		return false
	reset()
	for k in p_state["objectives_done"]:
		objectives_done[str(k)] = true
	for k in p_state["events_triggered"]:
		events_triggered[str(k)] = true
	event_cooldowns = (p_state["event_cooldowns"] as Dictionary).duplicate()
	pending_event = (p_state["pending_event"] as Dictionary).duplicate(true)
	for sid in p_state["ruins_excavated"]:
		ruins_excavated.append(int(sid))
	chronicle = (p_state["chronicle"] as Array).duplicate(true)
	saw_cold_season = bool(p_state["saw_cold_season"])
	saw_chaos_harsh = bool(p_state["saw_chaos_harsh"])
	tamed_streak_days = float(p_state["tamed_streak_days"])
	chaos_episodes = int(p_state["chaos_episodes"])
	victory_type = str(p_state["victory_type"])
	victory_acknowledged = bool(p_state["victory_acknowledged"])
	game_over_reason = str(p_state["game_over_reason"])
	return true


static func validate_state(p_state) -> bool:
	if not p_state is Dictionary:
		return false
	var s: Dictionary = p_state
	if int(s.get("version", 0)) != STATE_VERSION:
		return false
	for k in ["objectives_done", "events_triggered", "event_cooldowns", "pending_event", "ruins_excavated", "chronicle", "victory_type", "game_over_reason"]:
		if not s.has(k):
			return false
	return s["objectives_done"] is Array and s["chronicle"] is Array
