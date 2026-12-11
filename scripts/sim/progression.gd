class_name ProgressionSystem
extends RefCounted
## v4 无尽宇宙史诗进度系统：时代物理跃迁门槛、去刷屏条件事件、前代与我方轮回遗迹发掘、
## 文明轮回计数、8 项无尽宇宙里程碑（废除强制通关弹窗）、跨星系跃迁记录与文明墓志铭。

const GameDataScript = preload("res://scripts/sim/game_data.gd")
const SkyModelScript = preload("res://scripts/sim/sky_model.gd")
const PlanetMapScript = preload("res://scripts/sim/planet_map.gd")
const EconomySystemScript = preload("res://scripts/sim/economy.gd")
const ResearchSystemScript = preload("res://scripts/sim/research.gd")

const STATE_VERSION := 3
const TAMED_DAYS_REQUIRED := 180.0
const RUIN_EXCAVATION_FOOD := 15.0

const MILESTONE_DEFS: Array = [
	{"id": "first_chaos", "title": "直面混沌", "desc": "穿越保护期，在首轮真实四体乱纪元危机中幸存。"},
	{"id": "first_flare", "title": "沐火而生", "desc": "抵御并存活于真实双星潮汐掠撞耀斑的能浪冲击。"},
	{"id": "star_merger_survived", "title": "见证恒星融合", "desc": "在真实恒星正面碰撞与新星能浪中幸存，目睹三体改写为双星。"},
	{"id": "impact_averted", "title": "移山改命", "desc": "预报探测到行星撞星危机后，启动推力亲手改写轨道化解毁灭。"},
	{"id": "cycle_reborn", "title": "火种不灭", "desc": "经历文明火种轮回重启，在焦土中苏醒新一号文明。"},
	{"id": "ark_launched", "title": "星海播火", "desc": "星海方舟四阶段完工启航，为文明在四光年外留下永续银河备份。"},
	{"id": "orbit_tamed", "title": "驯服恒星", "desc": "在混沌引力场中以行星发动机连续锚定宜居轨道满 180 天。"},
	{"id": "interstellar_jump", "title": "流浪跃迁", "desc": "驱动母星逃逸原星系引力井，穿越深空驶入全新的三体星系。"},
]

var data: GameDataScript
var objectives_done: Dictionary = {}       # obj_id -> true
var events_triggered: Dictionary = {}      # event_id -> true (for once)
var event_cooldowns: Dictionary = {}       # event_id -> ready_day
var pending_event: Dictionary = {}
var ruins_excavated: Array[int] = []       # site_ids
var cycle_ruin_sites: Array[int] = []      # 本局轮回产生的我方前代遗迹
var chronicle: Array = []                  # Array[Dictionary]

var civilization_number: int = 184
var rebirth_count: int = 0
var saw_cold_season: bool = false
var saw_chaos: bool = false
var saw_calendar_broken: bool = false
var saw_chaos_harsh: bool = false
var tamed_streak_days: float = 0.0
var chaos_episodes: int = 0
var _in_harsh_episode: bool = false
var _episode_start_day: float = 0.0
var _episode_start_deaths: float = 0.0

# v4 无尽宇宙里程碑与天灾战绩
var milestones: Dictionary = {}            # id -> {"day": int, "star_system": int, "cycle": int}
var flares_survived: int = 0
var mergers_survived: int = 0
var impacts_averted: int = 0
var star_systems_visited: int = 1
var ark_fleet_launched: bool = false
var _pending_flare_until: float = -1.0
var _pending_merger_until: float = -1.0
var _last_avert_day: float = -999.0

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
	cycle_ruin_sites.clear()
	chronicle.clear()
	civilization_number = 184
	rebirth_count = 0
	saw_cold_season = false
	saw_chaos = false
	saw_calendar_broken = false
	saw_chaos_harsh = false
	tamed_streak_days = 0.0
	chaos_episodes = 0
	_in_harsh_episode = false
	_episode_start_day = 0.0
	_episode_start_deaths = 0.0
	milestones.clear()
	flares_survived = 0
	mergers_survived = 0
	impacts_averted = 0
	star_systems_visited = 1
	ark_fleet_launched = false
	_pending_flare_until = -1.0
	_pending_merger_until = -1.0
	_last_avert_day = -999.0
	game_over_reason = ""


func add_chronicle(p_day: float, p_kind: String, p_title: String, p_text: String) -> void:
	chronicle.append({
		"day": int(floor(p_day)),
		"cycle": civilization_number,
		"star_system": star_systems_visited,
		"kind": p_kind,
		"title": p_title,
		"text": p_text,
	})
	if chronicle.size() > 300:
		chronicle.pop_front()


func has_milestone(p_id: String) -> bool:
	return milestones.has(p_id)


func unlock_milestone(p_id: String, p_day: float, p_detail: String = "") -> Dictionary:
	if milestones.has(p_id):
		return {}
	var mdef := _find_milestone_def(p_id)
	if mdef.is_empty():
		return {}
	var rec := {
		"id": p_id,
		"title": str(mdef["title"]),
		"desc": str(mdef["desc"]),
		"day": int(floor(p_day)),
		"star_system": star_systems_visited,
		"cycle": civilization_number,
	}
	milestones[p_id] = rec
	add_chronicle(p_day, "milestone", "宇宙里程碑：《%s》" % str(mdef["title"]), p_detail if not p_detail.is_empty() else str(mdef["desc"]))
	return rec


func _find_milestone_def(p_id: String) -> Dictionary:
	for d in MILESTONE_DEFS:
		if str(d["id"]) == p_id:
			return d
	return {}


func record_cosmic_cataclysm(p_event: Dictionary, p_day: float) -> void:
	var kind := str(p_event.get("kind", ""))
	var arrive := float(p_event.get("arrive_days", 10.0))
	if kind == "merger":
		_pending_merger_until = maxf(_pending_merger_until, p_day + arrive + 24.0)
	elif kind == "flare":
		_pending_flare_until = maxf(_pending_flare_until, p_day + arrive + 14.0)


func record_impact_averted(p_day: float, p_star_name: String) -> Dictionary:
	if p_day - _last_avert_day < 45.0:
		return {}
	_last_avert_day = p_day
	impacts_averted += 1
	add_chronicle(p_day, "space", "移山改命：成功规避撞星",
		"第 %d 号文明点燃轨道推力，将奔向「%s」的毁灭航线改写为安全掠过。" % [civilization_number, p_star_name])
	return unlock_milestone("impact_averted", p_day, "成功将直扑「%s」的撞星宿命改写为安全轨道！" % p_star_name)


func record_star_system_jump(p_day: float, p_new_system_index: int, p_new_seed: int) -> Dictionary:
	star_systems_visited = maxi(star_systems_visited, p_new_system_index)
	tamed_streak_days = 0.0
	add_chronicle(p_day, "space", "驶入第 %d 号恒星系" % p_new_system_index,
		"流浪母星穿越深空抵达新星系（星系种子 %d），开启全新三体纪元。" % p_new_seed)
	return unlock_milestone("interstellar_jump", p_day, "率领整颗母星逃离旧星系并成功进入第 %d 号恒星系！" % p_new_system_index)


func record_cycle_ruins(p_sites: Array) -> void:
	for sid in p_sites:
		var idx := int(sid)
		if not (idx in cycle_ruin_sites):
			cycle_ruin_sites.append(idx)
		ruins_excavated.erase(idx)


func update_era_milestones(p_day: float, p_sky: SkyModelScript, p_econ: EconomySystemScript, p_research: ResearchSystemScript) -> void:
	var pop := p_econ.get_total_population()
	if pop >= 42.0 or saw_cold_season:
		p_research.set_milestone("era1_ready", true)
	if (p_econ.count_active("mine") >= 1 or float(p_econ.resources.get("metal", 0.0)) >= 15.0) \
			and (not ruins_excavated.is_empty() or saw_chaos):
		p_research.set_milestone("era2_ready", true)
	if p_econ.power_gen >= 28.0 \
			and (p_econ.count_active("smelter") >= 1 or float(p_econ.resources.get("alloy", 0.0)) >= 15.0) \
			and (saw_chaos or p_day >= 900.0):
		p_research.set_milestone("era3_ready", true)
	if (p_econ.count_active("rare_mine") >= 1 or float(p_econ.resources.get("rare", 0.0)) >= 5.0) \
			and (p_econ.shelter_cap + p_econ.vault_cap >= 120.0):
		p_research.set_milestone("era4_ready", true)
	if (p_econ.count_active("computer_center") >= 1 or p_econ.count_active("radio_telescope") >= 1) \
			and pop >= 160.0:
		p_research.set_milestone("era5_ready", true)
	if p_econ.satellites >= 3 and p_econ.count_active("fusion") >= 1:
		p_research.set_milestone("era6_ready", true)


func step(p_dt: float, p_day: float, p_sky: SkyModelScript, p_map: PlanetMapScript,
		p_econ: EconomySystemScript, p_research: ResearchSystemScript) -> Dictionary:
	var out := {
		"objectives_completed": [],
		"event_triggered": {},
		"milestones_unlocked": [],
		"game_over": "",
	}
	if not game_over_reason.is_empty():
		return out

	var climate: Dictionary = p_sky.get_climate()
	var temp := float(climate["temperature"])
	var rad := float(climate["radiation"])
	var severity := float(climate["severity"])
	if temp < 5.0:
		saw_cold_season = true
	if p_sky.is_chaotic():
		saw_chaos = true
		var fc_h := p_research.get_forecast_horizon(true, p_econ.active_computer_centers, p_econ.satellites, p_econ.human_computer_days)
		if bool(fc_h["calendar_broken"]):
			saw_calendar_broken = true
	if p_sky.is_chaotic() and severity > 0.34 and p_econ.dried >= 5.0:
		saw_chaos_harsh = true

	if p_econ.founded_site >= 0:
		update_era_milestones(p_day, p_sky, p_econ, p_research)

	# 乱纪元严酷片段统计 + 首次乱纪元幸存里程碑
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
			var m_ch := unlock_milestone("first_chaos", p_day)
			if not m_ch.is_empty():
				(out["milestones_unlocked"] as Array).append(m_ch)

	# 恒星潮汐耀斑 / 恒星碰撞融合幸存里程碑结算
	if p_econ.get_total_population() > 0.0:
		if _pending_flare_until > 0.0 and p_day >= _pending_flare_until:
			_pending_flare_until = -1.0
			flares_survived += 1
			var mf := unlock_milestone("first_flare", p_day)
			if not mf.is_empty():
				(out["milestones_unlocked"] as Array).append(mf)
		if _pending_merger_until > 0.0 and p_day >= _pending_merger_until:
			_pending_merger_until = -1.0
			mergers_survived += 1
			var mm := unlock_milestone("star_merger_survived", p_day, "第 %d 号文明在恒星正面融合新星能浪中幸存，天空永久改写为 %d 颗恒星！" % [civilization_number, p_sky.get_alive_star_count()])
			if not mm.is_empty():
				(out["milestones_unlocked"] as Array).append(mm)

	# 无尽宇宙里程碑：星海播火 & 驯服恒星（不暂停、不强制结束游戏！）
	if p_econ.founded_site >= 0:
		if p_econ.ark_stage >= EconomySystemScript.ARK_STAGES.size() and not ark_fleet_launched:
			ark_fleet_launched = true
			var ma := unlock_milestone("ark_launched", p_day, "千艘星海方舟舰队启航驶向四光年外播撒火种，母星文明继续书写无尽天轨史诗！")
			if not ma.is_empty():
				(out["milestones_unlocked"] as Array).append(ma)

		var metrics: Dictionary = p_sky.get_orbit_metrics()
		if p_sky.is_chaotic() and p_sky.engine_mode == "stabilize" \
				and p_econ.active_engine_units >= 1.8 \
				and temp >= 5.0 and temp <= 35.0 and rad < 2.5 \
				and float(metrics["nearest_star_distance"]) > 85.0:
			tamed_streak_days += p_dt
			if tamed_streak_days >= TAMED_DAYS_REQUIRED and not has_milestone("orbit_tamed"):
				var mt := unlock_milestone("orbit_tamed", p_day, "以重聚变行星发动机在混沌引力场中连续锚定宜居轨道满 180 天！")
				if not mt.is_empty():
					(out["milestones_unlocked"] as Array).append(mt)
		else:
			tamed_streak_days = maxf(0.0, tamed_streak_days - p_dt * 1.5)

	# 1. 阶段目标判定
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

	# 2. 状态触发事件（同一时刻最多一个待决，严格遵守时代范围）
	if pending_event.is_empty() and p_econ.founded_site >= 0:
		var ev := _pick_triggered_event(p_day, current_era, p_sky, p_map, p_econ, p_research)
		if not ev.is_empty():
			pending_event = ev.duplicate(true)
			pending_event["day"] = int(floor(p_day))
			out["event_triggered"] = pending_event

	# 3. 真正终结判定：仅当全文明灭绝或母星真实撞星/洛希撕裂时结束（无人工抛射死墙，深空严寒由物理自然结算）
	if p_econ.founded_site >= 0:
		var cat := p_sky.get_catastrophe()
		if p_econ.get_total_population() <= 0.0:
			game_over_reason = "文明覆灭：第 %d 号文明的所有居民与火种干体均已消逝。" % civilization_number
		elif cat == SkyModelScript.CATASTROPHE_COLLISION:
			var star_n := p_sky.get_catastrophe_star()
			game_over_reason = "母星陨落：行星坠入「%s」烈焰与洛希极限，第 %d 号文明化作星尘。" % [star_n if not star_n.is_empty() else "恒星", civilization_number]
		if not game_over_reason.is_empty():
			if ark_fleet_launched:
				game_over_reason += "\n但已启航的「星海方舟」正携火种飞向四光年外，文明的血脉未曾断绝。"
			add_chronicle(p_day, "gameover", "母星纪元落幕", game_over_reason)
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
			return p_econ.fire_vault_cap >= 50.0
		"survive_cold":
			return saw_cold_season and float(p_sky.get_climate()["temperature"]) >= 8.0 and pop > 0.0
		"excavate_ruin":
			return not ruins_excavated.is_empty()
		"first_outpost":
			return p_econ.count_active("outpost") + p_econ.count_active("village") + p_econ.count_active("town") + p_econ.count_active("city") >= 1
		"learn_calendar":
			return p_research.is_done("calendar")
		"first_mine":
			return p_econ.count_active("mine") >= 1
		"power_30":
			return p_econ.power_gen >= 30.0
		"first_alloy":
			return float(p_econ.resources.get("alloy", 0.0)) >= 20.0
		"human_computer":
			return p_econ.human_computer_runs >= 1
		"first_rare":
			return p_econ.count_active("rare_mine") >= 1
		"chaos_ready":
			return pop > 0.0 and (p_econ.vault_cap + p_econ.shelter_cap) >= pop
		"survive_chaos_heat":
			return saw_chaos_harsh and pop > 0.0
		"forecast_95":
			var fc := p_research.get_forecast_horizon(true, p_econ.active_computer_centers, p_econ.satellites, p_econ.human_computer_days)
			return int(fc["days"]) >= 95
		"build_shield":
			return p_econ.count_active("magnetosphere_shield") >= 1
		"pop_300":
			return pop >= 300.0
		"satellites_3":
			return p_econ.satellites >= 3
		"build_mirror_or_thruster":
			return p_econ.count_active("orbital_mirror") >= 1 or p_econ.count_active("impulse_thruster") >= 1
		"fusion_online":
			return p_econ.count_active("fusion") >= 1
		"megaproject_start":
			return (p_econ.active_engine_units > 0.1 and p_sky.engine_mode != "off") or p_econ.ark_stage >= 2
		"cosmic_odyssey":
			return has_milestone("star_merger_survived") or has_milestone("impact_averted") or has_milestone("ark_launched") or has_milestone("orbit_tamed") or has_milestone("interstellar_jump")
	return false


func _pick_triggered_event(p_day: float, p_era: int, p_sky: SkyModelScript, p_map: PlanetMapScript,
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
		if p_era < int(def.get("min_era", 0)) or p_era > int(def.get("max_era", 6)):
			continue
		var hit := false
		match eid:
			"first_cold_warning":
				hit = temp < 7.0 and p_day > 45.0
			"exposed_dried_heat":
				hit = p_econ.exposed_dried >= 20.0 and temp > 36.0
			"calendar_broken":
				hit = p_sky.is_chaotic() and p_research.is_done("calendar")
			"human_computer_verdict":
				hit = p_econ.human_computer_runs >= 1
			"flying_star_marvel":
				hit = "飞星" in marvels
			"tri_solar_day":
				hit = "三日凌空" in marvels
			"tri_solar_syzygy":
				hit = p_sky.is_chaotic() and ("三日连珠" in marvels)
			"nomad_tribe":
				hit = p_day > 180.0 and p_econ.get_total_population() > 45.0 and float(p_econ.resources.get("food", 0.0)) > 200.0 and temp >= 5.0 and temp <= 35.0
			"bumper_harvest":
				hit = p_day > 220.0 and float(p_econ.resources.get("food", 0.0)) > 450.0 and temp >= 10.0 and temp <= 32.0
			"miner_discovery":
				hit = p_econ.count_active("mine") >= 1 and float(p_econ.resources.get("metal", 0.0)) >= 30.0
			"power_overload":
				hit = p_econ.power_demand > 5.0 and p_econ.power_ratio < 0.85
			"damaged_facilities":
				hit = p_econ.has_damaged_buildings()
			"scholars_debate":
				hit = p_day > 160.0 and p_research.completed.size() >= 2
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
	if chosen.has("era_scaled_grant"):
		var scale := 1.0 + float(p_research.get_current_era()) * 0.75
		var sg: Dictionary = chosen["era_scaled_grant"]
		if sg.has("knowledge"):
			p_research.add_knowledge(float(sg["knowledge"]) * scale)
		var scaled_res: Dictionary = {}
		for k in sg:
			if str(k) != "knowledge":
				scaled_res[str(k)] = float(sg[k]) * scale
		if not scaled_res.is_empty():
			p_econ.grant(scaled_res)
	if chosen.has("pop_delta"):
		p_econ.awake = maxf(0.0, p_econ.awake + float(chosen["pop_delta"]))
	if chosen.has("set_stance"):
		p_econ.set_stance(str(chosen["set_stance"]))
	if chosen.has("set_awake_target"):
		p_econ.set_awake_target(float(chosen["set_awake_target"]))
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

	ruins_excavated.append(p_site_id)
	var lore: Dictionary
	if p_map.is_cycle_ruin(p_site_id):
		var prev_civ := maxi(184, civilization_number - 1)
		lore = {
			"cycle": prev_civ,
			"title": "第 %d 号轮回·我方前代遗存" % prev_civ,
			"text": "『这是我们上一个轮回倒塌的丰碑。封存箱里的设计图与合金残骸仍在发光。』",
			"knowledge": 240.0,
			"astro_data": 90.0,
		}
		p_econ.grant({"alloy": 90.0, "metal": 60.0})
	else:
		var ancient_done := 0
		for sid in ruins_excavated:
			if not p_map.is_cycle_ruin(sid):
				ancient_done += 1
		var lore_idx := mini(maxi(0, ancient_done - 1), maxi(0, data.ruin_lore.size() - 1))
		lore = data.ruin_lore[lore_idx] if not data.ruin_lore.is_empty() else {"title": "远古残碑", "text": "", "knowledge": 100, "astro_data": 50}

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


func get_milestones_view() -> Array:
	var out: Array = []
	for d in MILESTONE_DEFS:
		var mid := str(d["id"])
		var achieved := milestones.has(mid)
		var rec: Dictionary = milestones.get(mid, {})
		out.append({
			"id": mid,
			"title": str(d["title"]),
			"desc": str(d["desc"]),
			"achieved": achieved,
			"day": int(rec.get("day", -1)),
			"star_system": int(rec.get("star_system", 0)),
			"cycle": int(rec.get("cycle", 0)),
		})
	return out


func get_objectives_view(p_current_era: int) -> Dictionary:
	return {
		"active": get_active_objectives(p_current_era, 3),
		"done_count": objectives_done.size(),
		"total_count": data.objectives.size(),
		"tamed_streak_days": tamed_streak_days,
		"tamed_required_days": TAMED_DAYS_REQUIRED,
		"civilization_number": civilization_number,
		"rebirth_count": rebirth_count,
		"milestones_done": milestones.size(),
		"milestones_total": MILESTONE_DEFS.size(),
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
		"cycle_ruin_sites": cycle_ruin_sites.duplicate(),
		"chronicle": chronicle.duplicate(true),
		"civilization_number": civilization_number,
		"rebirth_count": rebirth_count,
		"saw_cold_season": saw_cold_season,
		"saw_chaos": saw_chaos,
		"saw_calendar_broken": saw_calendar_broken,
		"saw_chaos_harsh": saw_chaos_harsh,
		"tamed_streak_days": tamed_streak_days,
		"chaos_episodes": chaos_episodes,
		"milestones": milestones.duplicate(true),
		"flares_survived": flares_survived,
		"mergers_survived": mergers_survived,
		"impacts_averted": impacts_averted,
		"star_systems_visited": star_systems_visited,
		"ark_fleet_launched": ark_fleet_launched,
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
	for sid in p_state["cycle_ruin_sites"]:
		cycle_ruin_sites.append(int(sid))
	chronicle = (p_state["chronicle"] as Array).duplicate(true)
	civilization_number = int(p_state["civilization_number"])
	rebirth_count = int(p_state["rebirth_count"])
	saw_cold_season = bool(p_state["saw_cold_season"])
	saw_chaos = bool(p_state["saw_chaos"])
	saw_calendar_broken = bool(p_state["saw_calendar_broken"])
	saw_chaos_harsh = bool(p_state["saw_chaos_harsh"])
	tamed_streak_days = float(p_state["tamed_streak_days"])
	chaos_episodes = int(p_state["chaos_episodes"])
	milestones = (p_state["milestones"] as Dictionary).duplicate(true)
	flares_survived = int(p_state.get("flares_survived", 0))
	mergers_survived = int(p_state.get("mergers_survived", 0))
	impacts_averted = int(p_state.get("impacts_averted", 0))
	star_systems_visited = maxi(1, int(p_state.get("star_systems_visited", 1)))
	ark_fleet_launched = bool(p_state.get("ark_fleet_launched", false))
	game_over_reason = str(p_state["game_over_reason"])
	return true


static func validate_state(p_state) -> bool:
	if not p_state is Dictionary:
		return false
	var s: Dictionary = p_state
	if int(s.get("version", 0)) != STATE_VERSION:
		return false
	for k in ["objectives_done", "events_triggered", "event_cooldowns", "pending_event", "ruins_excavated", "cycle_ruin_sites", "chronicle", "civilization_number", "rebirth_count", "milestones", "game_over_reason"]:
		if not s.has(k):
			return false
	return s["objectives_done"] is Array and s["chronicle"] is Array and s["milestones"] is Dictionary
