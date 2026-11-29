class_name CelestialPhenomenonSystem
extends RefCounted
## Real-time 3D astronomical phenomenon classifier and named Trisolaran star lore provider.
## Derives all sky states strictly from actual 3D star/planet positions and velocities.

const STATE_VERSION := 1
const HISTORY_LIMIT := 36

const STAR_PROFILES: Array[Dictionary] = [
	{
		"index": 0,
		"id": "xihe",
		"name": "羲和·主星",
		"short_name": "羲和 Alpha",
		"title": "金乌巨日",
		"lore": "质量最巨的金色主恒星。当它独自悬于适生距离时便是温暖的恒纪元；一旦近掠，海洋沸腾、岩层赤裂。",
	},
	{
		"index": 1,
		"id": "wangshu",
		"name": "望舒·伴星",
		"short_name": "望舒 Beta",
		"title": "苍蓝炽伴",
		"lore": "色泽冷冽偏蓝的高温伴星，紫外与高能辐射尤为强烈，常与主星交错升起，酿成双日同辉的酷暑。",
	},
	{
		"index": 2,
		"id": "zhulong",
		"name": "烛龙·游星",
		"short_name": "烛龙 Gamma",
		"title": "赤焰孤星",
		"lore": "游弋在外层椭圆轨道上的暗红恒星。远去时如寒夜飞星，切入内轨时便撕裂二体平衡、掀起乱纪元浩劫。",
	},
]

const PHENOMENON_DEFS: Dictionary = {
	"calm_single_sun": {
		"id": "calm_single_sun",
		"name": "恒纪元 · 单日巡天",
		"badge": "☀ 恒纪元·单日巡天",
		"severity": "calm",
		"summary": "主日与行星保持温和距离，昼夜交替有序，正是耕作、营造与传承学问的黄金窗口。",
		"astrometry_bonus": 0.0,
		"heat_trial_bonus": 0.0,
		"solar_bonus": 0.0,
	},
	"twin_suns": {
		"id": "twin_suns",
		"name": "乱纪元 · 双日凌空",
		"badge": "🔆 乱纪元·双日凌空",
		"severity": "warning",
		"summary": "两轮烈日同时逼近天空，白昼漫长而灼热；太阳能出力高涨，高温窑试更容易突破，但需警惕热浪伤损。",
		"astrometry_bonus": 0.08,
		"heat_trial_bonus": 0.28,
		"solar_bonus": 0.15,
		"discovery": {"node_id": "fired_clay", "clue": 0.16, "evidence": {"heat_trials": 0.8}},
	},
	"tri_solar_inferno": {
		"id": "tri_solar_inferno",
		"name": "浩劫天象 · 三日凌空",
		"badge": "🔥 浩劫·三日凌空",
		"severity": "critical",
		"summary": "三颗太阳同时向行星倾泻辐射！地表如同熔炉，前代无数轮回皆亡于此景——唯有深地庇护或移山变轨方能求存。",
		"astrometry_bonus": 0.18,
		"heat_trial_bonus": 0.45,
		"solar_bonus": 0.25,
		"discovery": {"node_id": "structural_shelter", "clue": 0.24, "evidence": {}},
	},
	"flying_star": {
		"id": "flying_star",
		"name": "乱纪元 · 飞星掠境",
		"badge": "☄ 异象·飞星掠境",
		"severity": "warning",
		"summary": "恒星退入寒凉远方，天幕低垂、微光如霜。夜空星轨格外清晰，正是校正历法与测角记录的良机。",
		"astrometry_bonus": 0.24,
		"heat_trial_bonus": 0.0,
		"solar_bonus": -0.10,
		"discovery": {"node_id": "celestial_motion", "clue": 0.18, "evidence": {"sky_cycles": 1.0}},
	},
	"eternal_night": {
		"id": "eternal_night",
		"name": "浩劫天象 · 永夜寒冬",
		"badge": "❄ 浩劫·永夜寒冬",
		"severity": "critical",
		"summary": "三颗太阳尽数隐作深空寒星，大地坠入漫长黑夜，氮氧大气面临液化落雪风险！深空星芒纤毫毕现，地热与聚变成为生命孤灯。",
		"astrometry_bonus": 0.40,
		"heat_trial_bonus": -0.10,
		"solar_bonus": -0.25,
		"discovery": {"node_id": "crustal_geophysics", "clue": 0.25, "evidence": {}},
	},
	"tri_solar_syzygy": {
		"id": "tri_solar_syzygy",
		"name": "旷世奇观 · 三日连珠",
		"badge": "✦ 奇观·三日连珠",
		"severity": "critical",
		"summary": "三颗恒星与行星几乎连成一线，引力潮汐层层叠加！这是千载难逢的天体力学实证窗口，观测将大幅推进动力学认知。",
		"astrometry_bonus": 0.55,
		"heat_trial_bonus": 0.15,
		"solar_bonus": 0.05,
		"discovery": {"node_id": "dynamics", "clue": 0.28, "evidence": {}},
	},
}

var reference_insolation: float = 0.0
var current_phenomenon_id: String = "calm_single_sun"
var last_flux_ratio: float = 1.0
var last_syzygy_alignment: float = 0.0
var witnessed_ids: Array[String] = []
var phenomenon_history: Array[Dictionary] = []
var _last_transition_day: float = -100.0


func reset() -> void:
	reference_insolation = 0.0
	current_phenomenon_id = "calm_single_sun"
	last_flux_ratio = 1.0
	last_syzygy_alignment = 0.0
	witnessed_ids.clear()
	phenomenon_history.clear()
	_last_transition_day = -100.0


func get_star_profile(p_index: int) -> Dictionary:
	if p_index >= 0 and p_index < STAR_PROFILES.size():
		return STAR_PROFILES[p_index].duplicate(true)
	return {
		"index": p_index,
		"id": "star_%d" % p_index,
		"name": "恒星 #%d" % (p_index + 1),
		"short_name": "恒星 %d" % (p_index + 1),
		"title": "伴生恒星",
		"lore": "三体系统中的引力天体。",
	}


func calibrate_reference(p_stars_data: Array, p_planet_pos: Vector3) -> void:
	var metrics := _compute_sky_metrics(p_stars_data, p_planet_pos, 1.0)
	reference_insolation = maxf(0.05, float(metrics.get("total_flux", 1.0)))
	current_phenomenon_id = "calm_single_sun"
	last_flux_ratio = 1.0
	last_syzygy_alignment = float(metrics.get("syzygy_score", 0.0))
	if "calm_single_sun" not in witnessed_ids:
		witnessed_ids.append("calm_single_sun")


func update(p_stars_data: Array, p_planet_pos: Vector3, p_game_day: float) -> Dictionary:
	if reference_insolation <= 0.0001:
		calibrate_reference(p_stars_data, p_planet_pos)
	var metrics := _compute_sky_metrics(p_stars_data, p_planet_pos, reference_insolation)
	var flux_ratio := float(metrics.get("flux_ratio", 1.0))
	var bright_count := int(metrics.get("bright_count", 1))
	var syzygy_score := float(metrics.get("syzygy_score", 0.0))
	last_flux_ratio = flux_ratio
	last_syzygy_alignment = syzygy_score

	var next_id := "calm_single_sun"
	if syzygy_score >= 0.968:
		next_id = "tri_solar_syzygy"
	elif bright_count >= 3 or flux_ratio >= 2.15:
		next_id = "tri_solar_inferno"
	elif flux_ratio <= 0.42:
		next_id = "eternal_night"
	elif bright_count == 2 or flux_ratio >= 1.42:
		next_id = "twin_suns"
	elif flux_ratio <= 0.68:
		next_id = "flying_star"

	var changed := false
	var first_time := false
	if next_id != current_phenomenon_id and (p_game_day - _last_transition_day >= 1.5 or next_id in ["tri_solar_syzygy", "tri_solar_inferno", "eternal_night"]):
		current_phenomenon_id = next_id
		_last_transition_day = p_game_day
		changed = true
		if next_id not in witnessed_ids:
			witnessed_ids.append(next_id)
			first_time = true
		var def: Dictionary = PHENOMENON_DEFS.get(next_id, PHENOMENON_DEFS["calm_single_sun"])
		phenomenon_history.append({
			"phenomenon_id": next_id,
			"name": def.get("name", next_id),
			"summary": def.get("summary", ""),
			"game_day": p_game_day,
			"flux_ratio": snappedf(flux_ratio, 0.01),
		})
		while phenomenon_history.size() > HISTORY_LIMIT:
			phenomenon_history.pop_front()

	var current_def: Dictionary = PHENOMENON_DEFS.get(current_phenomenon_id, PHENOMENON_DEFS["calm_single_sun"])
	return {
		"changed": changed,
		"first_time": first_time,
		"phenomenon_id": current_phenomenon_id,
		"definition": current_def.duplicate(true),
		"flux_ratio": flux_ratio,
		"syzygy_score": syzygy_score,
	}


func get_public_view(p_has_precise_telemetry: bool = false) -> Dictionary:
	var def: Dictionary = PHENOMENON_DEFS.get(current_phenomenon_id, PHENOMENON_DEFS["calm_single_sun"])
	var view := {
		"id": current_phenomenon_id,
		"name": str(def.get("name", "")),
		"badge": str(def.get("badge", "")),
		"severity": str(def.get("severity", "calm")),
		"summary": str(def.get("summary", "")),
		"astrometry_bonus": float(def.get("astrometry_bonus", 0.0)),
		"heat_trial_bonus": float(def.get("heat_trial_bonus", 0.0)),
		"solar_bonus": float(def.get("solar_bonus", 0.0)),
		"witnessed_count": witnessed_ids.size(),
		"history": phenomenon_history.duplicate(true),
	}
	if p_has_precise_telemetry:
		view["flux_ratio"] = last_flux_ratio
		view["syzygy_alignment"] = last_syzygy_alignment
	return view


func get_state() -> Dictionary:
	return {
		"state_version": STATE_VERSION,
		"reference_insolation": reference_insolation,
		"current_phenomenon_id": current_phenomenon_id,
		"last_flux_ratio": last_flux_ratio,
		"last_syzygy_alignment": last_syzygy_alignment,
		"witnessed_ids": witnessed_ids.duplicate(),
		"phenomenon_history": phenomenon_history.duplicate(true),
		"last_transition_day": _last_transition_day,
	}


func load_state(p_data: Dictionary) -> bool:
	if (
		int(p_data.get("state_version", -1)) != STATE_VERSION
		or not p_data.get("witnessed_ids", null) is Array
		or not p_data.get("phenomenon_history", null) is Array
	):
		return false
	reference_insolation = maxf(0.0, float(p_data.get("reference_insolation", 0.0)))
	current_phenomenon_id = str(p_data.get("current_phenomenon_id", "calm_single_sun"))
	if not PHENOMENON_DEFS.has(current_phenomenon_id):
		current_phenomenon_id = "calm_single_sun"
	last_flux_ratio = maxf(0.0, float(p_data.get("last_flux_ratio", 1.0)))
	last_syzygy_alignment = clampf(float(p_data.get("last_syzygy_alignment", 0.0)), 0.0, 1.0)
	witnessed_ids.assign(p_data["witnessed_ids"])
	phenomenon_history.assign(p_data["phenomenon_history"])
	_last_transition_day = float(p_data.get("last_transition_day", -100.0))
	return true


func _compute_sky_metrics(p_stars_data: Array, p_planet_pos: Vector3, p_ref: float) -> Dictionary:
	var dirs: Array[Vector3] = []
	var fluxes: Array[float] = []
	var total_flux := 0.0
	for s_val in p_stars_data:
		var sd: Dictionary = s_val
		if bool(sd.get("is_planet", false)):
			continue
		var pos_val = sd.get("position", Vector3.ZERO)
		var star_pos: Vector3 = pos_val if pos_val is Vector3 else Vector3(
			float((pos_val as Dictionary).get("x", 0.0)),
			float((pos_val as Dictionary).get("y", 0.0)),
			float((pos_val as Dictionary).get("z", 0.0))
		)
		var rel := star_pos - p_planet_pos
		var dist := maxf(1.0, rel.length())
		var mass := float(sd.get("mass", 800.0))
		var flux := mass * 10.0 / (dist * dist + 100.0)
		dirs.append(rel / dist)
		fluxes.append(flux)
		total_flux += flux

	var safe_ref := maxf(0.05, p_ref)
	var bright_count := 0
	for flux in fluxes:
		if flux >= safe_ref * 0.28:
			bright_count += 1

	var syzygy_score := 0.0
	if dirs.size() >= 3:
		var d01 := absf(dirs[0].dot(dirs[1]))
		var d02 := absf(dirs[0].dot(dirs[2]))
		var d12 := absf(dirs[1].dot(dirs[2]))
		syzygy_score = minf(d01, minf(d02, d12))

	return {
		"total_flux": total_flux,
		"flux_ratio": total_flux / safe_ref,
		"bright_count": bright_count,
		"syzygy_score": syzygy_score,
	}
