class_name AstrodynamicsSystem
extends RefCounted
## Planetary astrodynamics, orbital satellite deployment, planetary spin torque control,
## RK4-coupled planetary engine thrust steering, and dual grand civilization victories.

const STATE_VERSION := 1

const ACCEL_PER_ENGINE_UNIT := 0.0048      # Spatial units / day^2 per full-power Planetary Engine
const SPIN_ACCEL_PER_TORQUE_UNIT := 0.55   # Degrees / day^2 per effective torque unit
const STANDARD_SPIN_DEG_PER_DAY := 15.0
const MIN_SPIN_DEG_PER_DAY := 1.5
const MAX_SPIN_DEG_PER_DAY := 36.0
const HABITABLE_TARGET_DISTANCE := 320.0
const ESCAPE_DISTANCE_THRESHOLD := 1120.0
const TAMED_HABITABLE_DAYS_REQUIRED := 45.0
const MAX_SATELLITES := 12

const SATELLITE_COST: Dictionary = {
	"iron": 120.0,
	"copper": 60.0,
	"rare_mineral": 15.0,
	"algae_fuel": 40.0,
}

const SATELLITE_NAMES: Array[String] = [
	"守望一号", "天眼二号", "洛希三号", "羲和四号", "望舒五号", "烛龙六号",
	"拉格朗日七号", "岁差八号", "凌日九号", "深空十号", "引潮十一号", "领航十二号",
]

const ORBITAL_MODES: Dictionary = {
	"off": {
		"id": "off",
		"name": "推进待机",
		"short_name": "待机",
		"description": "行星发动机保持热备待机，不施加轨道变轨推力。",
		"requires_navigation": false,
	},
	"prograde": {
		"id": "prograde",
		"name": "顺轨抬升 · 远离烈日",
		"short_name": "顺轨抬升",
		"description": "沿行星相对主引力源运动方向持续加速，抬升轨道高度与远日点，规避恒星近掠高温或吞噬风险。",
		"requires_navigation": false,
	},
	"retrograde": {
		"id": "retrograde",
		"name": "逆轨收缩 · 挽回严寒",
		"short_name": "逆轨收缩",
		"description": "逆向制动降低轨道机械能，防止行星被抛入永夜深空导致氮氧大气冻结。",
		"requires_navigation": false,
	},
	"radial_evade": {
		"id": "radial_evade",
		"name": "径向斥离 · 紧急避撞",
		"short_name": "紧急避撞",
		"description": "直接背离最近威胁恒星喷射等离子束，在近距离交汇窗口强行推开碰撞航线。",
		"requires_navigation": false,
	},
	"stabilize_habitable": {
		"id": "stabilize_habitable",
		"name": "恒温带锚定 · 驯服三体",
		"short_name": "恒温锚定",
		"description": "闭环解算多体扰动，自动消减径向偏心速度并将行星锚定在适生辐射带（达成『恒纪元永铸』终局的路径）。",
		"requires_navigation": true,
	},
	"stellar_escape": {
		"id": "stellar_escape",
		"name": "星际远航 · 流浪行星",
		"short_name": "星际逃逸",
		"description": "全功率顺轨加速借力引力弹弓，使行星机械能突破三体引力阱上限（E > 0），携整颗母星驶向新恒星系！",
		"requires_navigation": true,
	},
}

const SPIN_MODES: Dictionary = {
	"natural": {
		"id": "natural",
		"name": "惯性自转保持",
		"short_name": "保持当前",
		"description": "维持行星当前自转角速度，不消耗赤道扭矩功。",
	},
	"spin_up": {
		"id": "spin_up",
		"name": "加速自转 · 均摊昼夜",
		"short_name": "加速均温",
		"description": "缩短昼夜周期（最高 36°/天），让全球快速轮转受热，削峰填谷缓解背光面极寒。",
	},
	"spin_down": {
		"id": "spin_down",
		"name": "减速制动 · 半球锁日",
		"short_name": "减速锁日",
		"description": "压低自转速度（最低 1.5°/天），将漫长白昼或护盾面锚定在特定方向。",
	},
	"restore_standard": {
		"id": "restore_standard",
		"name": "校准标准自转（15°/天）",
		"short_name": "恢复标准",
		"description": "平滑将行星自转恢复至 15°/游戏天的原始节律。",
	},
}

var orbital_mode: String = "off"
var spin_mode: String = "natural"
var current_thrust_vector: Vector3 = Vector3.ZERO
var current_thrust_accel: float = 0.0
var active_engine_units: float = 0.0
var active_torque_units: float = 0.0
var accumulated_delta_v: float = 0.0
var habitable_stabilized_days: float = 0.0
var last_specific_energy: float = -1.0
var last_barycenter_distance: float = 0.0
var last_nearest_star_distance: float = 0.0
var launched_satellite_orbits: Array[Dictionary] = []

var victory_achieved: bool = false
var victory_type: String = ""
var victory_title: String = ""
var victory_epilogue: String = ""
var victory_day: float = -1.0
var continue_sandbox: bool = false


func reset() -> void:
	orbital_mode = "off"
	spin_mode = "natural"
	current_thrust_vector = Vector3.ZERO
	current_thrust_accel = 0.0
	active_engine_units = 0.0
	active_torque_units = 0.0
	accumulated_delta_v = 0.0
	habitable_stabilized_days = 0.0
	last_specific_energy = -1.0
	last_barycenter_distance = 0.0
	last_nearest_star_distance = 0.0
	launched_satellite_orbits.clear()
	victory_achieved = false
	victory_type = ""
	victory_title = ""
	victory_epilogue = ""
	victory_day = -1.0
	continue_sandbox = false


func set_orbital_mode(p_mode: String, p_knowledge_system, p_tech_tree, p_entities, p_developer_mode: bool = false) -> Dictionary:
	if not ORBITAL_MODES.has(p_mode):
		return {"success": false, "message": "未知的轨道操控模式"}
	if p_mode != "off":
		var has_propulsion: bool = p_developer_mode or (
			p_knowledge_system != null and bool(p_knowledge_system.has_capability("planetary_propulsion"))
		) or (p_tech_tree != null and bool(p_tech_tree.is_unlocked("planetary_propulsion")))
		if not has_propulsion:
			return {"success": false, "message": "尚未完成「重聚变行星推进」工程化，无法点火变轨"}
		var mode_def: Dictionary = ORBITAL_MODES[p_mode]
		if bool(mode_def.get("requires_navigation", false)):
			var has_nav: bool = p_developer_mode or (
				p_knowledge_system != null and bool(p_knowledge_system.has_capability("gravitational_navigation"))
			) or (p_tech_tree != null and bool(p_tech_tree.is_unlocked("gravitational_navigation")))
			if not has_nav:
				return {"success": false, "message": "该高级领航模式需要先完成「多体引力领航」工程化"}
		if p_entities != null and _count_built_engines(p_entities) <= 0 and not p_developer_mode:
			return {"success": false, "message": "地表尚无已完工的重聚变行星发动机，请先在行星区块建造并配员供电"}
	orbital_mode = p_mode
	if orbital_mode == "off":
		current_thrust_vector = Vector3.ZERO
		current_thrust_accel = 0.0
	return {
		"success": true,
		"message": "行星轨道指令已切换为：「%s」" % str(ORBITAL_MODES[p_mode]["name"]),
	}


func set_spin_mode(p_mode: String, p_knowledge_system, p_tech_tree, p_entities, p_developer_mode: bool = false) -> Dictionary:
	if not SPIN_MODES.has(p_mode):
		return {"success": false, "message": "未知的自转控制模式"}
	if p_mode != "natural":
		var has_propulsion: bool = p_developer_mode or (
			p_knowledge_system != null and bool(p_knowledge_system.has_capability("planetary_propulsion"))
		) or (p_tech_tree != null and bool(p_tech_tree.is_unlocked("planetary_propulsion")))
		if not has_propulsion:
			return {"success": false, "message": "调控行星自转需要先掌握「重聚变行星推进」"}
		if p_entities != null and _count_torque_facilities(p_entities) <= 0 and not p_developer_mode:
			return {"success": false, "message": "需要已完工的「赤道自转扭矩站」或「重聚变行星发动机」提供自转力矩"}
	spin_mode = p_mode
	return {
		"success": true,
		"message": "行星自转调控已设为：「%s」" % str(SPIN_MODES[p_mode]["name"]),
	}


func can_launch_satellite(p_entities, p_satellite_network, p_knowledge_system, p_tech_tree, p_developer_mode: bool = false) -> Dictionary:
	if p_satellite_network == null or p_entities == null:
		return {"success": false, "message": "轨道系统未就绪"}
	if p_satellite_network.satellites.size() >= MAX_SATELLITES:
		return {"success": false, "message": "近地遥测星座已达满编（%d 颗）" % MAX_SATELLITES}
	var has_flight: bool = p_developer_mode or (
		p_knowledge_system != null and bool(p_knowledge_system.has_capability("orbital_flight"))
	) or (p_tech_tree != null and bool(p_tech_tree.is_unlocked("orbital_flight")))
	if not has_flight:
		return {"success": false, "message": "需要先完成「火箭与轨道航天」工程化"}
	var active_pad := false
	for b in p_entities.get_buildings_by_type("orbital_launch_pad"):
		if not b.under_construction and float(b.last_run_ratio) > 0.25:
			active_pad = true
			break
	if not active_pad and not p_developer_mode:
		return {"success": false, "message": "需要至少一座运行中的「轨道发射中心」（已完工、配员且供电充足）"}
	var res_names := {"iron": "铁矿", "copper": "铜矿", "rare_mineral": "稀有矿物", "algae_fuel": "藻类燃料"}
	for res_key in SATELLITE_COST:
		var need := float(SATELLITE_COST[res_key])
		if p_entities.get_resource(str(res_key)) + 1e-6 < need:
			return {
				"success": false,
				"message": "发射物资不足：%s 需 %.0f（当前 %.0f）" % [
					res_names.get(str(res_key), str(res_key)), need, p_entities.get_resource(str(res_key)),
				],
			}
	return {"success": true, "message": "具备发射条件"}


func launch_satellite(p_game_day: float, p_entities, p_logistics, p_settlement_system,
		p_satellite_network, p_knowledge_system, p_tech_tree, p_developer_mode: bool = false) -> Dictionary:
	var check := can_launch_satellite(p_entities, p_satellite_network, p_knowledge_system, p_tech_tree, p_developer_mode)
	if not check.get("success", false):
		return check

	var resources_before: Dictionary = {}
	for res_id in p_entities.resources:
		resources_before[res_id] = p_entities.get_resource(str(res_id))
	for res_key in SATELLITE_COST:
		p_entities.consume_resource(str(res_key), float(SATELLITE_COST[res_key]))
	if p_logistics != null and p_settlement_system != null and p_settlement_system.capital_zone_id >= 0:
		p_logistics.reconcile_after_simulation(resources_before, p_entities, p_entities.buildings)

	var index: int = int(p_satellite_network.satellites.size())
	var sat_id := "sat:%02d" % (index + 1)
	var sat_name: String = SATELLITE_NAMES[index] if index < SATELLITE_NAMES.size() else ("遥测星 #%d" % (index + 1))
	var has_nav: bool = (p_knowledge_system != null and bool(p_knowledge_system.has_capability("gravitational_navigation"))) or (p_tech_tree != null and bool(p_tech_tree.is_unlocked("gravitational_navigation")))
	var quality := 0.88 if has_nav else 0.76
	var coverage := 0.28
	p_satellite_network.deploy_satellite(sat_id, quality, coverage)

	var orbit_meta := {
		"id": sat_id,
		"name": sat_name,
		"launched_day": p_game_day,
		"inclination_deg": 24.0 + float((index * 37) % 58),
		"raan_deg": float((index * 67) % 360),
		"altitude_ratio": 1.24 + 0.05 * float(index % 4),
		"speed_rad": 1.35 - 0.08 * float(index % 3),
		"phase": float(index) * 1.15,
	}
	launched_satellite_orbits.append(orbit_meta)
	return {
		"success": true,
		"satellite_id": sat_id,
		"satellite_name": sat_name,
		"message": "「%s」成功入轨！全球卫星空间覆盖率提升至 %.0f%%。" % [
			sat_name,
			float(p_satellite_network.get_public_infrastructure().get("spatial_coverage", 0.0)) * 100.0,
		],
	}


func update_step(p_dt_days: float, p_game_day: float, p_environment, p_scenario_manager,
		p_planet_zones, p_entities, p_knowledge_system, p_tech_tree) -> Dictionary:
	if p_environment == null or p_planet_zones == null or p_entities == null:
		return {}

	# 1. Measure real operating output from Planetary Engines & Torque Rings
	active_engine_units = 0.0
	active_torque_units = 0.0
	var zone_heat_bonuses: Dictionary = {}
	for b in p_entities.buildings:
		if b.destroyed or b.under_construction or not b.active:
			continue
		var ratio := clampf(float(b.last_run_ratio), 0.0, 1.0)
		if ratio <= 0.0001:
			continue
		if b.building_type == "planetary_engine":
			active_engine_units += ratio
			active_torque_units += ratio * 0.35
			if b.zone_id >= 0:
				zone_heat_bonuses[b.zone_id] = float(zone_heat_bonuses.get(b.zone_id, 0.0)) + 14.0 * ratio
		elif b.building_type == "equatorial_torque_ring":
			var z = p_planet_zones.get_zone(int(b.zone_id))
			var eq_factor := maxf(0.35, cos(deg_to_rad(float(z.lat_center)))) if z != null else 0.75
			active_torque_units += ratio * eq_factor * 1.25
		elif b.building_type == "geothermal_plant":
			if b.zone_id >= 0:
				zone_heat_bonuses[b.zone_id] = float(zone_heat_bonuses.get(b.zone_id, 0.0)) + 9.0 * ratio
	p_planet_zones.zone_heat_bonuses = zone_heat_bonuses

	var nav_mult := 1.25 if (
		(p_knowledge_system != null and p_knowledge_system.has_capability("gravitational_navigation"))
		or (p_tech_tree != null and p_tech_tree.is_unlocked("gravitational_navigation"))
	) else 1.0

	# 2. Apply Planetary Spin Torque
	if spin_mode != "natural" and active_torque_units > 0.001 and p_dt_days > 0.0:
		var delta_spin := active_torque_units * SPIN_ACCEL_PER_TORQUE_UNIT * nav_mult * p_dt_days
		match spin_mode:
			"spin_up":
				p_planet_zones.rotation_speed = move_toward(p_planet_zones.rotation_speed, MAX_SPIN_DEG_PER_DAY, delta_spin)
			"spin_down":
				p_planet_zones.rotation_speed = move_toward(p_planet_zones.rotation_speed, MIN_SPIN_DEG_PER_DAY, delta_spin)
			"restore_standard":
				p_planet_zones.rotation_speed = move_toward(p_planet_zones.rotation_speed, STANDARD_SPIN_DEG_PER_DAY, delta_spin)
				if is_equal_approx(p_planet_zones.rotation_speed, STANDARD_SPIN_DEG_PER_DAY):
					spin_mode = "natural"

	# 3. Compute Orbital Mechanics & Real RK4 Thrust Vector
	var metrics := compute_orbital_mechanics(p_environment)
	last_specific_energy = float(metrics.get("specific_energy", -1.0))
	last_barycenter_distance = float(metrics.get("barycenter_distance", 0.0))
	last_nearest_star_distance = float(metrics.get("nearest_star_distance", 0.0))

	if orbital_mode != "off" and active_engine_units > 0.001:
		var accel_mag := active_engine_units * ACCEL_PER_ENGINE_UNIT * nav_mult
		# If civilization fires planetary engines during prescribed stable ephemeris,
		# seamlessly hand over to real RK4 N-body physics so their thrust genuinely alters the orbit!
		if p_scenario_manager != null and p_scenario_manager.simulation_phase == p_scenario_manager.STABLE_EPHEMERIS:
			p_scenario_manager.engage_live_nbody_at(p_game_day)
		var dir := compute_steering_direction(
			orbital_mode,
			metrics["planet_pos"] as Vector3,
			metrics["planet_vel"] as Vector3,
			metrics["stars"] as Array,
			HABITABLE_TARGET_DISTANCE
		)
		current_thrust_vector = dir * accel_mag
		current_thrust_accel = current_thrust_vector.length()
		p_environment.planet_thrust_acceleration = current_thrust_vector
		if p_dt_days > 0.0:
			accumulated_delta_v += current_thrust_accel * p_dt_days
	else:
		current_thrust_vector = Vector3.ZERO
		current_thrust_accel = 0.0
		p_environment.planet_thrust_acceleration = Vector3.ZERO

	# 4. Track Grand Astrodynamic Victories
	var triggered_victory: Dictionary = {}
	var avg_temp := float(p_planet_zones.get_average_environment().get("temperature", 20.0))
	var chaos_active: bool = p_scenario_manager != null and str(p_scenario_manager.simulation_phase) == str(p_scenario_manager.CHAOTIC_NBODY)
	var pop_total := int(p_entities.get_total_civilization_population())

	if chaos_active and orbital_mode == "stabilize_habitable" and active_engine_units >= 0.5 and avg_temp >= -5.0 and avg_temp <= 42.0 and pop_total >= 150:
		habitable_stabilized_days += maxf(0.0, p_dt_days)
	elif avg_temp < -18.0 or avg_temp > 55.0:
		habitable_stabilized_days = maxf(0.0, habitable_stabilized_days - p_dt_days * 0.5)

	if not victory_achieved and pop_total >= 150:
		if habitable_stabilized_days >= TAMED_HABITABLE_DAYS_REQUIRED:
			victory_achieved = true
			victory_type = "tamed_trisolaris"
			victory_day = p_game_day
			victory_title = "文明丰碑达成 · 《恒纪元永铸：驯服三体》"
			victory_epilogue = "第 %.1f 天，重聚变行星发动机阵列与全域引力领航网闭环协同，在狂暴的三体混沌引力场中强行锁住了母星的恒温航道！前代百余轮回求而不得的恒纪元，终由你们亲手铸就。" % p_game_day
			triggered_victory = get_victory_view()
		elif chaos_active and active_engine_units >= 0.5 and last_specific_energy > 0.0 and last_barycenter_distance >= ESCAPE_DISTANCE_THRESHOLD:
			victory_achieved = true
			victory_type = "wandering_planet"
			victory_day = p_game_day
			victory_title = "文明丰碑达成 · 《新家园远航：流浪行星》"
			victory_epilogue = "第 %.1f 天，母星总比机械能正式跨越逃逸阈值（E > 0），挣脱了三颗恒星纠缠亿万年的死亡引力阱！蔚蓝的推进尾焰照亮深空，整颗行星化作一艘诺亚方舟，驶向永恒的新恒星系。" % p_game_day
			triggered_victory = get_victory_view()

	return {
		"active_engine_units": active_engine_units,
		"thrust_accel": current_thrust_accel,
		"triggered_victory": triggered_victory,
	}


static func compute_steering_direction(p_mode: String, p_planet_pos: Vector3, p_planet_vel: Vector3,
		p_stars: Array, p_target_dist: float = 320.0) -> Vector3:
	if p_stars.is_empty():
		return Vector3.ZERO
	var total_mass := 0.0
	var bary_pos := Vector3.ZERO
	var bary_vel := Vector3.ZERO
	var nearest_pos := Vector3.ZERO
	var nearest_vel := Vector3.ZERO
	var nearest_mass := 800.0
	var nearest_dist := INF
	var dom_pos := Vector3.ZERO
	var dom_vel := Vector3.ZERO
	var dom_pull := -1.0

	for s in p_stars:
		var m := float(s["mass"])
		var pos: Vector3 = s["position"]
		var vel: Vector3 = s["velocity"]
		total_mass += m
		bary_pos += pos * m
		bary_vel += vel * m
		var d := p_planet_pos.distance_to(pos)
		if d < nearest_dist:
			nearest_dist = d
			nearest_pos = pos
			nearest_vel = vel
			nearest_mass = m
		var pull := m / maxf(25.0, d * d)
		if pull > dom_pull:
			dom_pull = pull
			dom_pos = pos
			dom_vel = vel

	if total_mass > 0.0:
		bary_pos /= total_mass
		bary_vel /= total_mass

	var rel_vel := p_planet_vel - dom_vel
	if rel_vel.length_squared() < 1e-6:
		rel_vel = p_planet_vel - bary_vel
	var prograde_dir := rel_vel.normalized() if rel_vel.length_squared() > 1e-6 else Vector3.RIGHT
	var radial_out_nearest := (p_planet_pos - nearest_pos).normalized() if nearest_dist > 1e-5 else Vector3.UP

	match p_mode:
		"prograde":
			return prograde_dir
		"retrograde":
			return -prograde_dir
		"radial_evade":
			return radial_out_nearest
		"stellar_escape":
			var bary_rel_vel := p_planet_vel - bary_vel
			if bary_rel_vel.length_squared() > 1e-6:
				return (bary_rel_vel.normalized() * 0.82 + radial_out_nearest * 0.18).normalized()
			return radial_out_nearest
		"stabilize_habitable":
			# PD orbital guidance controller around dominant/barycentric frame:
			# 1) Emergency repel if any star is dangerously close (< 135)
			if nearest_dist < 135.0:
				return (radial_out_nearest * 0.75 + prograde_dir * 0.25).normalized()
			var r_vec := p_planet_pos - bary_pos
			var r_len := maxf(1.0, r_vec.length())
			var r_hat := r_vec / r_len
			var v_rel := p_planet_vel - bary_vel
			var v_circ := sqrt(total_mass * 0.72 / maxf(120.0, p_target_dist))
			var tangent := Vector3(-r_hat.z, 0.0, r_hat.x).normalized()
			if tangent.dot(v_rel) < 0.0:
				tangent = -tangent
			var desired_v := tangent * v_circ - r_hat * clampf((r_len - p_target_dist) * 0.012, -0.85, 0.85)
			var dv := desired_v - v_rel
			if dv.length_squared() < 1e-5:
				return Vector3.ZERO
			return dv.normalized()
		_:
			return Vector3.ZERO


func compute_orbital_mechanics(p_environment) -> Dictionary:
	var planet_pos := Vector3.ZERO
	var planet_vel := Vector3.ZERO
	var stars_list: Array = []
	var total_mass := 0.0
	var bary_pos := Vector3.ZERO
	var bary_vel := Vector3.ZERO
	var potential := 0.0
	var nearest_dist := INF
	var nearest_index := 0

	if p_environment != null:
		for s in p_environment.stars:
			if s.is_planet:
				planet_pos = s.position
				planet_vel = s.velocity
				break
		var s_idx := 0
		for s in p_environment.stars:
			if s.is_planet:
				continue
			stars_list.append({
				"index": s_idx,
				"mass": float(s.mass),
				"position": s.position,
				"velocity": s.velocity,
			})
			total_mass += float(s.mass)
			bary_pos += s.position * float(s.mass)
			bary_vel += s.velocity * float(s.mass)
			var dist := maxf(1.0, planet_pos.distance_to(s.position))
			potential -= float(p_environment.G) * float(s.mass) / dist
			if dist < nearest_dist:
				nearest_dist = dist
				nearest_index = s_idx
			s_idx += 1

	if total_mass > 0.0:
		bary_pos /= total_mass
		bary_vel /= total_mass
	var rel_speed := (planet_vel - bary_vel).length()
	var kinetic := 0.5 * rel_speed * rel_speed
	return {
		"planet_pos": planet_pos,
		"planet_vel": planet_vel,
		"stars": stars_list,
		"barycenter_pos": bary_pos,
		"barycenter_vel": bary_vel,
		"barycenter_distance": planet_pos.distance_to(bary_pos),
		"relative_speed": rel_speed,
		"specific_energy": kinetic + potential,
		"nearest_star_distance": nearest_dist if is_finite(nearest_dist) else 0.0,
		"nearest_star_index": nearest_index,
	}


func get_victory_view() -> Dictionary:
	return {
		"achieved": victory_achieved,
		"type": victory_type,
		"title": victory_title,
		"epilogue": victory_epilogue,
		"day": victory_day,
		"continue_sandbox": continue_sandbox,
	}


func get_public_view(p_entities, p_planet_zones, p_satellite_network, p_knowledge_system, p_tech_tree, p_developer_mode: bool = false) -> Dictionary:
	var has_flight: bool = p_developer_mode or (
		p_knowledge_system != null and bool(p_knowledge_system.has_capability("orbital_flight"))
	) or (p_tech_tree != null and bool(p_tech_tree.is_unlocked("orbital_flight")))
	var has_propulsion: bool = p_developer_mode or (
		p_knowledge_system != null and bool(p_knowledge_system.has_capability("planetary_propulsion"))
	) or (p_tech_tree != null and bool(p_tech_tree.is_unlocked("planetary_propulsion")))
	var has_navigation: bool = p_developer_mode or (
		p_knowledge_system != null and bool(p_knowledge_system.has_capability("gravitational_navigation"))
	) or (p_tech_tree != null and bool(p_tech_tree.is_unlocked("gravitational_navigation")))

	var built_engines := _count_built_engines(p_entities) if p_entities != null else 0
	var built_torque := _count_torque_facilities(p_entities) if p_entities != null else 0
	var sat_info: Dictionary = p_satellite_network.get_public_infrastructure() if p_satellite_network != null else {}
	var mode_def: Dictionary = ORBITAL_MODES.get(orbital_mode, ORBITAL_MODES["off"])
	var spin_def: Dictionary = SPIN_MODES.get(spin_mode, SPIN_MODES["natural"])

	return {
		"unlocked_orbital_flight": has_flight,
		"unlocked_propulsion": has_propulsion,
		"unlocked_navigation": has_navigation,
		"orbital_mode": orbital_mode,
		"orbital_mode_name": str(mode_def.get("name", "")),
		"orbital_mode_short": str(mode_def.get("short_name", "")),
		"spin_mode": spin_mode,
		"spin_mode_name": str(spin_def.get("name", "")),
		"spin_mode_short": str(spin_def.get("short_name", "")),
		"rotation_speed_deg": float(p_planet_zones.rotation_speed) if p_planet_zones != null else STANDARD_SPIN_DEG_PER_DAY,
		"built_engines": built_engines,
		"built_torque_facilities": built_torque,
		"active_engine_units": active_engine_units,
		"active_torque_units": active_torque_units,
		"thrust_accel": current_thrust_accel,
		"thrust_vector": {"x": current_thrust_vector.x, "y": current_thrust_vector.y, "z": current_thrust_vector.z},
		"accumulated_delta_v": accumulated_delta_v,
		"specific_energy": last_specific_energy,
		"barycenter_distance": last_barycenter_distance,
		"nearest_star_distance": last_nearest_star_distance,
		"habitable_stabilized_days": habitable_stabilized_days,
		"habitable_required_days": TAMED_HABITABLE_DAYS_REQUIRED,
		"online_satellites": int(sat_info.get("online_satellites", 0)),
		"max_satellites": MAX_SATELLITES,
		"spatial_coverage": float(sat_info.get("spatial_coverage", 0.0)),
		"satellite_orbits": launched_satellite_orbits.duplicate(true),
		"victory": get_victory_view(),
	}


func _count_built_engines(p_entities) -> int:
	var count := 0
	for b in p_entities.buildings:
		if not b.destroyed and not b.under_construction and b.building_type == "planetary_engine":
			count += 1
	return count


func _count_torque_facilities(p_entities) -> int:
	var count := 0
	for b in p_entities.buildings:
		if not b.destroyed and not b.under_construction and b.building_type in ["equatorial_torque_ring", "planetary_engine"]:
			count += 1
	return count


func get_state() -> Dictionary:
	return {
		"state_version": STATE_VERSION,
		"orbital_mode": orbital_mode,
		"spin_mode": spin_mode,
		"current_thrust_vector": {
			"x": current_thrust_vector.x,
			"y": current_thrust_vector.y,
			"z": current_thrust_vector.z,
		},
		"current_thrust_accel": current_thrust_accel,
		"active_engine_units": active_engine_units,
		"active_torque_units": active_torque_units,
		"accumulated_delta_v": accumulated_delta_v,
		"habitable_stabilized_days": habitable_stabilized_days,
		"last_specific_energy": last_specific_energy,
		"last_barycenter_distance": last_barycenter_distance,
		"last_nearest_star_distance": last_nearest_star_distance,
		"launched_satellite_orbits": launched_satellite_orbits.duplicate(true),
		"victory_achieved": victory_achieved,
		"victory_type": victory_type,
		"victory_title": victory_title,
		"victory_epilogue": victory_epilogue,
		"victory_day": victory_day,
		"continue_sandbox": continue_sandbox,
	}


func load_state(p_data: Dictionary) -> bool:
	if (
		int(p_data.get("state_version", -1)) != STATE_VERSION
		or not p_data.get("current_thrust_vector", null) is Dictionary
		or not p_data.get("launched_satellite_orbits", null) is Array
	):
		return false
	orbital_mode = str(p_data.get("orbital_mode", "off"))
	if not ORBITAL_MODES.has(orbital_mode):
		orbital_mode = "off"
	spin_mode = str(p_data.get("spin_mode", "natural"))
	if not SPIN_MODES.has(spin_mode):
		spin_mode = "natural"
	var tv: Dictionary = p_data["current_thrust_vector"]
	current_thrust_vector = Vector3(float(tv.get("x", 0.0)), float(tv.get("y", 0.0)), float(tv.get("z", 0.0)))
	current_thrust_accel = maxf(0.0, float(p_data.get("current_thrust_accel", 0.0)))
	active_engine_units = maxf(0.0, float(p_data.get("active_engine_units", 0.0)))
	active_torque_units = maxf(0.0, float(p_data.get("active_torque_units", 0.0)))
	accumulated_delta_v = maxf(0.0, float(p_data.get("accumulated_delta_v", 0.0)))
	habitable_stabilized_days = maxf(0.0, float(p_data.get("habitable_stabilized_days", 0.0)))
	last_specific_energy = float(p_data.get("last_specific_energy", -1.0))
	last_barycenter_distance = maxf(0.0, float(p_data.get("last_barycenter_distance", 0.0)))
	last_nearest_star_distance = maxf(0.0, float(p_data.get("last_nearest_star_distance", 0.0)))
	launched_satellite_orbits.assign(p_data["launched_satellite_orbits"])
	victory_achieved = bool(p_data.get("victory_achieved", false))
	victory_type = str(p_data.get("victory_type", ""))
	victory_title = str(p_data.get("victory_title", ""))
	victory_epilogue = str(p_data.get("victory_epilogue", ""))
	victory_day = float(p_data.get("victory_day", -1.0))
	continue_sandbox = bool(p_data.get("continue_sandbox", false))
	return true
