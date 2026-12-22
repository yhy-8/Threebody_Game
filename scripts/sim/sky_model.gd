class_name SkyModel
extends RefCounted
## 天空物理模型（v2.0）：
## - 路线 A 纯物理保护期：从第 0 天起 100% 纯四体牛顿 RK4 积分（层级三星初值筛选，彻底废除人工解析轨道切换）；
## - 真实断续轨道观测：无望远镜无星图，地表望远镜受自转遮挡、朝向、白天眩光与算力制约断续刷新，跨区多站联测拉长视差基线；
## - 5 轨集合预报概率发散扇面、真实天文比例（R☉/R⊕≈109）、恒星碰撞融合与单恒星长期稳定态判定。

const STATE_VERSION := 4
const PHASE_STABLE := "STABLE"
const PHASE_CHAOTIC := "CHAOTIC"
const G := 1.0
const PHYS_DT := 0.05
const STEPS_PER_DAY := 20
const YEAR_DAYS := 400.0
const PLANET_SIM_RADIUS := 3.0
const STAR_MIN_D2 := 16.0
const LUM_MASS_EXPONENT := 2.2
const STAR_MERGER_FACTOR := 1.05
const STAR_FLARE_FACTOR := 2.25
const STAR_FLARE_COOLDOWN_DAYS := 75.0
const PLANET_ROCHE_FACTOR := 1.15
const ESCAPE_JUMP_DISTANCE := 1800.0
const ESCAPE_VICTORY_DISTANCE := ESCAPE_JUMP_DISTANCE
const DEEP_SPACE_DISTANCE := 2200.0
const PREVIEW_SCREEN_DAYS := 2200
const MAX_CANDIDATES := 14
const MAX_CONSECUTIVE_HARSH := 320
const FORECAST_MAX_DAYS := 320
const ENSEMBLE_COUNT := 8
const FORECAST_FOCUS_MODES: Array[String] = ["balanced", "short_precise", "long_coarse"]
const SINGLE_STAR_STABLE_REQUIRED_DAYS := 30.0
const STAR_EJECTED_DISTANCE := 1450.0
const THERMAL_TAU := 4.0
const SPIN_DEG_PER_DAY := 360.0        # 1 游戏天（30h）= 星球完整自转一圈，驱动真实望远镜扫描周期
const COMFORT_MIN := 5.0
const COMFORT_MAX := 35.0
const RADIATION_SAFE := 2.5
const PLANET_INDEX := 3
const ENGINE_ACCEL_PER_UNIT := 0.0085
const ENGINE_MODES: Array[String] = ["off", "evade_star", "prograde", "retrograde", "radial_evade", "stabilize", "escape"]
const MIRROR_MODES: Array[String] = ["off", "shade", "focus"]
const PLANET_RADIUS_KM := 6371.0
const SOLAR_RADIUS_KM := 696340.0
const AU_KM := 149597870.7
const SOLAR_CONSTANT_WM2 := 1361.0
const CATASTROPHE_COLLISION := "collision"
const CATASTROPHE_EJECTION := "ejection"


class SkyState:
	var step: int = 0
	var phase: String = "STABLE"
	var pos := PackedVector3Array()
	var vel := PackedVector3Array()
	var masses := PackedFloat64Array()
	var radii := PackedFloat64Array()
	var colors: Array[Color] = []
	var names: Array[String] = []
	var alive: Array[bool] = [true, true, true, true]
	var temperature: float = 18.0
	var catastrophe: String = ""
	var catastrophe_star: String = ""
	var nova_waves: Array = []
	var star_clash_cooldown: float = 0.0
	var merger_count: int = 0
	var flare_count: int = 0

	func _init() -> void:
		pos.resize(4)
		vel.resize(4)
		masses.resize(4)
		radii.resize(4)
		colors = [Color.WHITE, Color.WHITE, Color.WHITE, Color(0.36, 0.58, 1.0)]
		names = ["羲和", "望舒", "烛龙", "母星"]
		alive = [true, true, true, true]

	func copy() -> SkyState:
		var other := SkyState.new()
		other.step = step
		other.phase = phase
		other.pos = pos.duplicate()
		other.vel = vel.duplicate()
		other.masses = masses.duplicate()
		other.radii = radii.duplicate()
		other.colors = colors.duplicate()
		other.names = names.duplicate()
		other.alive = alive.duplicate()
		other.temperature = temperature
		other.catastrophe = catastrophe
		other.catastrophe_star = catastrophe_star
		other.nova_waves = []
		for w in nova_waves:
			other.nova_waves.append((w as Dictionary).duplicate(true))
		other.star_clash_cooldown = star_clash_cooldown
		other.merger_count = merger_count
		other.flare_count = flare_count
		return other


var universe_seed: int = 0
var star_system_seed: int = 0
var star_system_index: int = 1
var candidate: int = 0
var chaos_start_day: float = 0.0
var system_start_step: int = 0
var semi_major: float = 160.0
var flux_reference: float = 1.0
var radiation_reference: float = 1.0
var live: SkyState

# 路线 A 纯四体初值缓存
var _init_masses := PackedFloat64Array()
var _init_radii := PackedFloat64Array()
var _init_colors: Array[Color] = []
var _init_pos := PackedVector3Array()
var _init_vel := PackedVector3Array()

# 真实断续轨道观测状态（无望远镜无星图；地表望远镜断续更新；空间望远镜+超算实时更新）
var obs_stage: int = 0                    # 0=无星图, 1=地表望远镜断续锁定, 2=空间望远镜+超算实时
var discovered_stars: Array[bool] = [true, false, false]
var last_obs_day: float = -1.0
var active_telescopes: int = 0
var parallax_baseline_km: float = 0.0
var obs_visible_stars_now: int = 0
var obs_compute_acc: float = 0.0
var obs_locked_bodies: Array = []
var obs_locked_forecast: Dictionary = {}
var obs_locked_trajectories: Dictionary = {}

# 推力与行星防卫调制状态（由 EconomySystem 同步）
var engine_mode: String = "off"
var engine_accel: float = 0.0
var mirror_mode: String = "off"
var mirror_strength: float = 0.0
var shield_strength: float = 0.0

var _transition_step: int = 0
var _thermal_alpha: float = 1.0 - exp(-PHYS_DT / THERMAL_TAU)
var _pending_cosmic_events: Array = []

# 集合预报（8 条带初值噪声的真实 RK4 推演轨道）与单恒星稳定态追踪
var obs_noise_scale: float = 1.0          # 由观星台 / 测温 / 轨道超算共同降低（1.0 -> 0.04）
var archive_obs_bonus: float = 0.0        # 前代遗迹观测档案提供的初值误差削减（0.0 -> 0.45）
var forecast_focus: String = "balanced"   # balanced | short_precise | long_coarse
var single_star_stable_days: float = 0.0
var single_star_victory_ready: bool = false

var _ensemble: Array[SkyState] = []
var _forecast_day := PackedInt32Array()
var _forecast_temp := PackedFloat32Array()
var _forecast_temp_min := PackedFloat32Array()
var _forecast_temp_max := PackedFloat32Array()
var _forecast_temp_p25 := PackedFloat32Array()
var _forecast_temp_p75 := PackedFloat32Array()
var _forecast_spread := PackedFloat32Array()
var _forecast_rad := PackedFloat32Array()
var _forecast_light := PackedFloat32Array()
var _forecast_tide := PackedFloat32Array()
var _forecast_chaotic := PackedByteArray()
var _forecast_planet_tracks: Array = []   # 5 × PackedVector3Array（母星集合概率扇面）
var _forecast_star_tracks: Array = []     # 3 × PackedVector3Array（恒星均值轨）
var _forecast_reliable_min: int = 0
var _forecast_reliable_max: int = 0
var _forecast_catastrophe_day: int = -1
var _forecast_catastrophe: String = ""
var _forecast_catastrophe_star: String = ""
var _forecast_merger_day: int = -1
var _forecast_merger_label: String = ""
var _forecast_flare_day: int = -1
var _forecast_ejection_day: int = -1


# ── 创建与保护期+戏剧混沌种子筛选 ─────────────────────

## 为指定宇宙种子筛选保护期后可长期发展且富有真实三体大戏（耀斑/恒星融合/后期轨道挑战）的初始轨道。
func create(p_seed: int, p_chaos_start_day: float, p_progress: Callable = Callable()) -> Dictionary:
	universe_seed = p_seed
	star_system_seed = p_seed
	star_system_index = 1
	system_start_step = 0
	return _screen_and_configure(p_seed, p_chaos_start_day, 0, p_progress)


## 跨星系流浪跃迁：保留当前全局历法步数与行星防卫，切入一颗全新的随机三体星系。
func enter_new_star_system(p_new_seed: int, p_grace_days: float = 180.0, p_progress: Callable = Callable()) -> Dictionary:
	var cur_step := live.step if live != null else 0
	star_system_index += 1
	star_system_seed = p_new_seed
	var saved_mirror_mode := mirror_mode
	var saved_mirror_str := mirror_strength
	var saved_shield_str := shield_strength
	var rep := _screen_and_configure(p_new_seed, p_grace_days, cur_step, p_progress)
	mirror_mode = saved_mirror_mode
	mirror_strength = saved_mirror_str
	shield_strength = saved_shield_str
	engine_mode = "off"
	engine_accel = 0.0
	invalidate_forecast()
	fill_forecast_now()
	rep["star_system_index"] = star_system_index
	rep["star_system_seed"] = star_system_seed
	return rep


func _screen_and_configure(p_sys_seed: int, p_chaos_start_day: float, p_start_step: int, p_progress: Callable) -> Dictionary:
	var min_pcol_days := 0
	if p_chaos_start_day >= 400.0:
		min_pcol_days = 900
	elif p_chaos_start_day > 0.0:
		min_pcol_days = 450

	var best_candidate := 0
	var best_score := -1e9
	var best_report := {}
	var passed_best_cand := -1
	var passed_best_score := -1e9
	var passed_best_report := {}

	var eval_count := 1 if p_chaos_start_day <= 0.0 else MAX_CANDIDATES
	for index in eval_count:
		configure_system(universe_seed, p_sys_seed, star_system_index, index, p_chaos_start_day, p_start_step)
		if p_chaos_start_day <= 0.0:
			# 极境混沌模式：不做滤除，100% 原始随机四体
			if p_progress.is_valid():
				p_progress.call(1.0)
			return {"ok": true, "candidate": index, "survived_days": 0, "hab_fraction": 0.0, "episodes": 0, "max_harsh": 0, "has_merger": false, "has_flare": false}
		var report := _validate_current(min_pcol_days, func(fraction: float) -> void:
			if p_progress.is_valid():
				p_progress.call((float(index) + fraction) / float(eval_count))
		)
		var score := float(report["score"])
		if bool(report["passed"]) and score > passed_best_score:
			passed_best_score = score
			passed_best_cand = index
			passed_best_report = report
			# 找到既有良好科技跑道、又有真实恒星大戏的高分种子后即可提前收官
			if score >= 780.0 and index >= 5:
				break
		if score > best_score:
			best_score = score
			best_candidate = index
			best_report = report

	var chosen := passed_best_cand if passed_best_cand >= 0 else best_candidate
	var chosen_rep := passed_best_report if passed_best_cand >= 0 else best_report
	configure_system(universe_seed, p_sys_seed, star_system_index, chosen, p_chaos_start_day, p_start_step)
	if p_progress.is_valid():
		p_progress.call(1.0)
	return {
		"ok": true,
		"candidate": chosen,
		"survived_days": int(chosen_rep.get("survived_days", 0)),
		"hab_fraction": float(chosen_rep.get("hab_fraction", 0.0)),
		"episodes": int(chosen_rep.get("episodes", 0)),
		"max_harsh": int(chosen_rep.get("max_harsh", 0)),
		"has_merger": bool(chosen_rep.get("has_merger", false)),
		"has_flare": bool(chosen_rep.get("has_flare", false)),
		"first_merger_day": int(chosen_rep.get("first_merger_day", -1)),
		"first_pcol_day": int(chosen_rep.get("first_pcol_day", -1)),
	}


## 直接按种子与候选号构建（兼容旧调用签名，不做验证）。
func configure(p_seed: int, p_candidate: int, p_chaos_start_day: float) -> void:
	configure_system(p_seed, p_seed, 1, p_candidate, p_chaos_start_day, 0)


func configure_system(p_universe_seed: int, p_sys_seed: int, p_sys_index: int, p_candidate: int,
		p_chaos_start_day: float, p_start_step: int) -> void:
	universe_seed = p_universe_seed
	star_system_seed = p_sys_seed
	star_system_index = maxi(1, p_sys_index)
	candidate = p_candidate
	chaos_start_day = maxf(0.0, roundf(p_chaos_start_day))
	system_start_step = maxi(0, p_start_step)
	_build_hierarchical_4body_initial(star_system_seed, candidate, chaos_start_day)
	engine_mode = "off"
	engine_accel = 0.0
	mirror_mode = "off"
	mirror_strength = 0.0
	shield_strength = 0.0
	_pending_cosmic_events.clear()
	obs_stage = 0
	discovered_stars = [true, false, false]
	last_obs_day = -1.0
	active_telescopes = 0
	parallax_baseline_km = 0.0
	obs_visible_stars_now = 0
	obs_compute_acc = 0.0
	obs_locked_bodies.clear()
	obs_locked_forecast.clear()
	obs_locked_trajectories.clear()
	live = _initial_state()
	invalidate_forecast()


## 路线 A 纯物理保护期：构造层级三星+母星真实四体初值（全程真牛顿力学，绝无解析切换跳变）。
func _build_hierarchical_4body_initial(p_seed: int, p_cand: int, p_protect_days: float) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = hash([p_seed, p_cand, "route_a_4body_v2"])
	var main_mass := rng.randf_range(940.0, 1080.0)
	semi_major = pow(G * main_mass * pow(YEAR_DAYS / TAU, 2.0), 1.0 / 3.0)
	var p_ecc := rng.randf_range(0.06, 0.12)
	var p_ang := rng.randf_range(0.25 * PI, 0.65 * PI)
	var m_b := rng.randf_range(760.0, 1020.0)
	var m_c := rng.randf_range(600.0, 900.0)
	_init_masses = PackedFloat64Array([main_mass, m_b, m_c, 1.0])
	_init_radii = PackedFloat64Array([
		rng.randf_range(19.0, 23.0),
		rng.randf_range(17.0, 21.0),
		rng.randf_range(15.0, 19.0),
		PLANET_SIM_RADIUS,
	])
	_init_colors = [
		Color(1.0, rng.randf_range(0.80, 0.88), 0.48),
		Color(0.52, rng.randf_range(0.76, 0.90), 1.0),
		Color(1.0, rng.randf_range(0.44, 0.56), rng.randf_range(0.34, 0.46)),
		Color(0.36, 0.58, 1.0),
	]

	var l0 := _star_luminosity(main_mass)
	flux_reference = l0 / sqrt(1.0 - p_ecc * p_ecc)
	radiation_reference = l0
	_transition_step = system_start_step + int(roundf(p_protect_days)) * STEPS_PER_DAY

	_init_pos = PackedVector3Array(); _init_pos.resize(4)
	_init_vel = PackedVector3Array(); _init_vel.resize(4)

	# 0 号主星与 3 号母星构成近圆宜居紧双体
	_init_pos[0] = Vector3.ZERO
	_init_vel[0] = Vector3.ZERO
	var r_p := semi_major * (1.0 - p_ecc)
	var v_p := sqrt(G * main_mass * (1.0 + p_ecc) / r_p)
	var p_rad := Vector3(cos(p_ang), 0.0, sin(p_ang))
	var p_tan := Vector3(-sin(p_ang), 0.0, cos(p_ang))
	_init_pos[3] = p_rad * r_p
	_init_vel[3] = p_tan * v_p

	# 1、2 号外星位于远距偏心逼近轨道：保护期越长初始距离越远，经真实牛顿引力在保护期末自然侵入内系打破平衡！
	var protect_years := clampf(p_protect_days / YEAR_DAYS, 0.0, 15.0)
	var scale_b := 3.6 + pow(protect_years + 0.15, 0.72) * 2.15
	var scale_c := scale_b * rng.randf_range(1.26, 1.48)
	var outer_specs := [
		{"idx": 1, "r": semi_major * scale_b, "mass": m_b, "sign": 1.0 if rng.randf() >= 0.4 else -1.0, "inc": rng.randf_range(-0.16, 0.16)},
		{"idx": 2, "r": semi_major * scale_c, "mass": m_c, "sign": -1.0 if rng.randf() >= 0.4 else 1.0, "inc": rng.randf_range(-0.22, 0.22)},
	]
	for spec in outer_specs:
		var bi := int(spec["idx"])
		var r_o := float(spec["r"])
		var th := rng.randf_range(0.0, TAU)
		var sgn := float(spec["sign"])
		var v_circ := sqrt(G * (main_mass + float(spec["mass"])) / r_o)
		var v_tan := v_circ * rng.randf_range(0.56, 0.74)
		var v_in := -v_circ * rng.randf_range(0.08, 0.18)
		var tilt := Basis(Vector3.RIGHT, float(spec["inc"]))
		var rhat := Vector3(cos(th), 0.0, sin(th))
		var that := Vector3(-sin(th), 0.0, cos(th)) * sgn
		_init_pos[bi] = tilt * (rhat * r_o)
		_init_vel[bi] = tilt * (rhat * v_in + that * v_tan)

	# 转换至零总动量质心惯性系
	var m_tot := 0.0
	var p_cm := Vector3.ZERO
	var v_cm := Vector3.ZERO
	for i in 4:
		m_tot += _init_masses[i]
		p_cm += _init_pos[i] * _init_masses[i]
		v_cm += _init_vel[i] * _init_masses[i]
	p_cm /= maxf(1e-6, m_tot)
	v_cm /= maxf(1e-6, m_tot)
	for i in 4:
		_init_pos[i] -= p_cm
		_init_vel[i] -= v_cm


func _initial_state() -> SkyState:
	var state := SkyState.new()
	state.step = system_start_step
	state.masses = _init_masses.duplicate()
	state.radii = _init_radii.duplicate()
	state.colors = _init_colors.duplicate()
	state.names = ["羲和", "望舒", "烛龙", "母星"]
	state.alive = [true, true, true, true]
	state.pos = _init_pos.duplicate()
	state.vel = _init_vel.duplicate()
	state.phase = PHASE_CHAOTIC if chaos_start_day <= 0.0 else PHASE_STABLE
	state.temperature = equilibrium_temperature(_compute_raw_flux(state))
	return state


func _validate_current(p_min_pcol_days: int, p_progress: Callable) -> Dictionary:
	var state := _initial_state()
	var survived := 0
	var hab_days := 0
	var cur_harsh := 0
	var max_harsh := 0
	var episodes := 0
	var in_harsh := false
	var min_t := 999.0
	var max_t := -999.0
	var first_merger_day := -1
	var first_pcol_day := -1
	var protect_days := int(roundf(chaos_start_day))
	var screen_total := maxi(PREVIEW_SCREEN_DAYS, protect_days + 900)
	var protect_hab := 0

	for day in screen_total:
		for _s in STEPS_PER_DAY:
			_advance(state, false, false, false)
			if not state.catastrophe.is_empty():
				break
		if first_merger_day < 0 and state.merger_count > 0:
			first_merger_day = day + 1
		if not state.catastrophe.is_empty():
			if state.catastrophe == CATASTROPHE_COLLISION:
				first_pcol_day = day + 1
			break
		survived = day + 1
		var t := state.temperature
		var rad := _compute_raw_radiation(state)
		min_t = minf(min_t, t)
		max_t = maxf(max_t, t)
		var sev := float(severity_of(t, rad)["severity"])
		if sev <= 0.05:
			hab_days += 1
			if day < protect_days:
				protect_hab += 1
		if sev > 0.34:
			if not in_harsh:
				in_harsh = true
				episodes += 1
			cur_harsh += 1
			max_harsh = maxi(max_harsh, cur_harsh)
			if cur_harsh > MAX_CONSECUTIVE_HARSH and survived < p_min_pcol_days:
				break
		else:
			in_harsh = false
			cur_harsh = 0
		if day % 400 == 0 and p_progress.is_valid():
			p_progress.call(float(day) / float(screen_total))

	var hab_frac := float(hab_days) / float(maxi(1, survived))
	var prot_ok := protect_days <= 0 or (float(protect_hab) / float(maxi(1, protect_days)) >= 0.72)
	var runway_ok := survived >= maxi(p_min_pcol_days, protect_days + 240)
	var passed := runway_ok and prot_ok and hab_frac >= 0.20 and max_harsh <= MAX_CONSECUTIVE_HARSH and episodes >= 1
	var score := float(mini(survived, 2200)) * 0.25 + (140.0 if prot_ok else -200.0) + float(mini(episodes, 12)) * 18.0
	if state.flare_count > 0:
		score += 100.0
	if first_merger_day >= protect_days + 200:
		score += 160.0
	return {
		"passed": passed,
		"score": score,
		"survived_days": survived,
		"hab_fraction": hab_frac,
		"max_harsh": max_harsh,
		"episodes": episodes,
		"has_merger": state.merger_count > 0,
		"has_flare": state.flare_count > 0,
		"first_merger_day": first_merger_day,
		"first_pcol_day": first_pcol_day,
	}


func _enter_chaos(p_state: SkyState) -> void:
	# 纯四体路线 A 下无需重写位置/速度，仅更新纪元阶段标签
	p_state.phase = PHASE_CHAOTIC


# ── 推进与真实恒星碰撞 ──────────────────────────────

## 推进一个物理步（PHYS_DT）。同时维护预报缓冲。
func step() -> void:
	if live.catastrophe.is_empty():
		_advance(live, true, true, true)
	if live.step % STEPS_PER_DAY == 0:
		_drop_past_forecast()
	extend_forecast(STEPS_PER_DAY * 4)


## 高速休眠/轮回快进单步（跳过每步重建预报，结束后由调用方刷新预报）。
func step_fast_no_forecast() -> void:
	if live.catastrophe.is_empty():
		_advance(live, true, true, true)


func pop_cosmic_events() -> Array:
	var out := _pending_cosmic_events.duplicate(true)
	_pending_cosmic_events.clear()
	return out


func _advance(p_state: SkyState, p_use_engine: bool, p_use_defenses: bool, p_record_events: bool) -> void:
	var next_step := p_state.step + 1
	var cur_day := float(next_step) * PHYS_DT
	if p_state.star_clash_cooldown > 0.0:
		p_state.star_clash_cooldown = maxf(0.0, p_state.star_clash_cooldown - PHYS_DT)

	# 路线 A：从第 0 步起全程运行 100% 真实四体牛顿 RK4 动力学，绝无解析切换！
	var thrust := Vector3.ZERO
	if p_use_engine and engine_mode != "off" and engine_accel > 0.0:
		thrust = steering_direction(engine_mode, p_state) * engine_accel
	_rk4(p_state, thrust)
	_resolve_star_interactions(p_state, cur_day, p_record_events)
	_check_planet_catastrophe(p_state)

	if p_state.phase == PHASE_STABLE:
		var intruded := next_step >= _transition_step
		if not intruded:
			var ppos: Vector3 = p_state.pos[PLANET_INDEX]
			for si in [1, 2]:
				if p_state.alive[si] and ppos.distance_to(p_state.pos[si]) < semi_major * 2.8:
					intruded = true
					break
		if intruded:
			p_state.phase = PHASE_CHAOTIC

	p_state.step = next_step
	_prune_nova_waves(p_state, cur_day)
	var eff_flux := _compute_effective_flux(p_state, p_use_defenses)
	var t_eq := equilibrium_temperature(eff_flux)
	p_state.temperature += (t_eq - p_state.temperature) * _thermal_alpha
	if p_record_events and p_state == live:
		_update_single_star_stability()


func _rk4(p_state: SkyState, p_thrust: Vector3) -> void:
	var dt := PHYS_DT
	var pos := p_state.pos
	var vel := p_state.vel
	var p2 := PackedVector3Array(); var v2 := PackedVector3Array()
	var p3 := PackedVector3Array(); var v3 := PackedVector3Array()
	var p4 := PackedVector3Array(); var v4 := PackedVector3Array()
	p2.resize(4); v2.resize(4); p3.resize(4); v3.resize(4); p4.resize(4); v4.resize(4)

	var a1 := _accelerations(pos, p_state.masses, p_state.alive, p_thrust)
	for i in 4:
		p2[i] = pos[i] + vel[i] * (dt * 0.5)
		v2[i] = vel[i] + a1[i] * (dt * 0.5)
	var a2 := _accelerations(p2, p_state.masses, p_state.alive, p_thrust)
	for i in 4:
		p3[i] = pos[i] + v2[i] * (dt * 0.5)
		v3[i] = vel[i] + a2[i] * (dt * 0.5)
	var a3 := _accelerations(p3, p_state.masses, p_state.alive, p_thrust)
	for i in 4:
		p4[i] = pos[i] + v3[i] * dt
		v4[i] = vel[i] + a3[i] * dt
	var a4 := _accelerations(p4, p_state.masses, p_state.alive, p_thrust)
	for i in 4:
		if not p_state.alive[i]:
			continue
		pos[i] += (vel[i] + 2.0 * v2[i] + 2.0 * v3[i] + v4[i]) * (dt / 6.0)
		vel[i] += (a1[i] + 2.0 * a2[i] + 2.0 * a3[i] + a4[i]) * (dt / 6.0)
	p_state.pos = pos
	p_state.vel = vel


func _accelerations(p_pos: PackedVector3Array, p_masses: PackedFloat64Array, p_alive: Array[bool], p_thrust: Vector3) -> PackedVector3Array:
	var acc := PackedVector3Array()
	acc.resize(4)
	for i in 4:
		if not p_alive[i]:
			continue
		for j in range(i + 1, 4):
			if not p_alive[j]:
				continue
			var r: Vector3 = p_pos[j] - p_pos[i]
			var d2 := maxf(r.length_squared(), STAR_MIN_D2)
			var inv := G / (d2 * sqrt(d2))
			acc[i] += r * (p_masses[j] * inv)
			acc[j] -= r * (p_masses[i] * inv)
	acc[PLANET_INDEX] += p_thrust
	return acc


func _resolve_star_interactions(p_state: SkyState, p_day: float, p_record_events: bool) -> void:
	for i in 3:
		if not p_state.alive[i]:
			continue
		for j in range(i + 1, 3):
			if not p_state.alive[j]:
				continue
			var d := p_state.pos[i].distance_to(p_state.pos[j])
			var rsum := p_state.radii[i] + p_state.radii[j]
			if d < rsum * STAR_MERGER_FACTOR:
				# 真实恒星正面碰撞与融合！动量守恒，诞生更炙热的蓝白融合巨星并释放有限速新星能浪
				var mi := p_state.masses[i]
				var mj := p_state.masses[j]
				var m_new := mi + mj
				var mid_pos: Vector3 = (p_state.pos[i] * mi + p_state.pos[j] * mj) / m_new
				var new_vel: Vector3 = (p_state.vel[i] * mi + p_state.vel[j] * mj) / m_new
				var name_i := p_state.names[i]
				var name_j := p_state.names[j]
				p_state.pos[i] = mid_pos
				p_state.vel[i] = new_vel
				p_state.masses[i] = m_new
				p_state.radii[i] = pow(pow(p_state.radii[i], 3.0) + pow(p_state.radii[j], 3.0), 1.0 / 3.0)
				p_state.colors[i] = Color(0.68, 0.88, 1.0)
				p_state.names[i] = "蓝巨合星" if p_state.merger_count == 0 else "超新星巨核"
				p_state.alive[j] = false
				p_state.merger_count += 1
				p_state.star_clash_cooldown = STAR_FLARE_COOLDOWN_DAYS
				var label := "%s与%s正面碰撞融合" % [name_i, name_j]
				var wave := {
					"kind": "merger",
					"origin": mid_pos,
					"birth_day": p_day,
					"speed": 34.0,
					"peak_flux": 14.5,
					"peak_rad": 42.0,
					"duration": 30.0,
					"label": label,
				}
				p_state.nova_waves.append(wave)
				if p_record_events:
					var dist_p := p_state.pos[PLANET_INDEX].distance_to(mid_pos)
					_pending_cosmic_events.append({
						"kind": "merger",
						"day": p_day,
						"label": label,
						"new_star_name": p_state.names[i],
						"remaining_stars": _alive_star_count(p_state),
						"arrive_days": dist_p / 34.0,
					})
				return
			elif d < rsum * STAR_FLARE_FACTOR and p_state.star_clash_cooldown <= 0.0:
				# 真实双星潮汐掠撞：抛出超级耀斑能浪
				p_state.flare_count += 1
				p_state.star_clash_cooldown = STAR_FLARE_COOLDOWN_DAYS
				var mid_pos: Vector3 = (p_state.pos[i] + p_state.pos[j]) * 0.5
				var label := "%s与%s潮汐掠撞耀斑" % [p_state.names[i], p_state.names[j]]
				var wave := {
					"kind": "flare",
					"origin": mid_pos,
					"birth_day": p_day,
					"speed": 46.0,
					"peak_flux": 4.2,
					"peak_rad": 14.5,
					"duration": 18.0,
					"label": label,
				}
				p_state.nova_waves.append(wave)
				if p_record_events:
					var dist_p := p_state.pos[PLANET_INDEX].distance_to(mid_pos)
					_pending_cosmic_events.append({
						"kind": "flare",
						"day": p_day,
						"label": label,
						"arrive_days": dist_p / 46.0,
					})


func _check_planet_catastrophe(p_state: SkyState) -> void:
	var planet: Vector3 = p_state.pos[PLANET_INDEX]
	for index in 3:
		if not p_state.alive[index]:
			continue
		var distance := planet.distance_to(p_state.pos[index])
		if distance < p_state.radii[index] * PLANET_ROCHE_FACTOR + p_state.radii[PLANET_INDEX]:
			p_state.catastrophe = CATASTROPHE_COLLISION
			p_state.catastrophe_star = p_state.names[index]
			return


func _prune_nova_waves(p_state: SkyState, p_day: float) -> void:
	if p_state.nova_waves.is_empty():
		return
	var keep: Array = []
	for w in p_state.nova_waves:
		var age := p_day - float(w["birth_day"])
		if age <= float(w["duration"]) + 90.0:
			keep.append(w)
	p_state.nova_waves = keep


# ── 四维实时气候（光照 / 温度 / 辐射 / 潮汐）与防卫调制 ────

static func _star_luminosity(p_mass: float) -> float:
	return pow(maxf(1.0, p_mass) / 1000.0, LUM_MASS_EXPONENT)


func set_planetary_defenses(p_mirror_mode: String, p_mirror_strength: float, p_shield_strength: float) -> void:
	var mm := p_mirror_mode if p_mirror_mode in MIRROR_MODES else "off"
	var ms := clampf(p_mirror_strength, 0.0, 1.0)
	var ss := clampf(p_shield_strength, 0.0, 1.0)
	var changed := mm != mirror_mode or absf(ms - mirror_strength) > 0.04 or absf(ss - shield_strength) > 0.04
	mirror_mode = mm
	mirror_strength = ms
	shield_strength = ss
	if changed:
		invalidate_forecast()


func _wave_contribution(p_state: SkyState) -> Dictionary:
	var flux_add := 0.0
	var rad_add := 0.0
	var active_kind := ""
	var cur_day := float(p_state.step) * PHYS_DT
	var planet: Vector3 = p_state.pos[PLANET_INDEX]
	for w in p_state.nova_waves:
		var dist_p := maxf(40.0, planet.distance_to(w["origin"] as Vector3))
		var speed := maxf(1.0, float(w["speed"]))
		var dt_hit := (cur_day - float(w["birth_day"])) - dist_p / speed
		var dur := maxf(1.0, float(w["duration"]))
		if dt_hit >= 0.0 and dt_hit <= dur:
			var u := dt_hit / dur
			var env := sin(clampf(u / 0.18, 0.0, 1.0) * PI * 0.5) * exp(-2.3 * maxf(0.0, u - 0.12))
			var dist_att := clampf(pow(220.0 / maxf(95.0, dist_p), 1.15), 0.25, 1.8)
			flux_add += float(w["peak_flux"]) * env * dist_att
			rad_add += float(w["peak_rad"]) * env * dist_att
			if str(w["kind"]) == "merger" or active_kind.is_empty():
				active_kind = str(w["kind"])
	return {"flux": flux_add, "rad": rad_add, "kind": active_kind}


func _compute_raw_flux(p_state: SkyState) -> float:
	var flux := 0.0
	var planet: Vector3 = p_state.pos[PLANET_INDEX]
	for index in 3:
		if not p_state.alive[index]:
			continue
		var distance := maxf(1.0, planet.distance_to(p_state.pos[index]))
		flux += _star_luminosity(p_state.masses[index]) * pow(semi_major / distance, 2.0)
	var wc := _wave_contribution(p_state)
	return (flux / flux_reference) + float(wc["flux"])


func _compute_effective_flux(p_state: SkyState, p_use_defenses: bool) -> float:
	var raw := _compute_raw_flux(p_state)
	if not p_use_defenses or mirror_strength <= 0.001:
		return raw
	match mirror_mode:
		"shade":
			return raw * (1.0 - 0.68 * mirror_strength)
		"focus":
			return raw * (1.0 + 0.85 * mirror_strength)
	return raw


func _compute_raw_radiation(p_state: SkyState) -> float:
	var radiation := 0.0
	var planet: Vector3 = p_state.pos[PLANET_INDEX]
	for index in 3:
		if not p_state.alive[index]:
			continue
		var distance := maxf(1.0, planet.distance_to(p_state.pos[index]))
		radiation += _star_luminosity(p_state.masses[index]) * pow(semi_major / distance, 2.5)
	var wc := _wave_contribution(p_state)
	return (radiation / radiation_reference) + float(wc["rad"])


func _compute_effective_radiation(p_state: SkyState, p_use_defenses: bool) -> float:
	var raw := _compute_raw_radiation(p_state)
	if not p_use_defenses or shield_strength <= 0.001:
		return raw
	return raw * (1.0 - 0.90 * shield_strength)


func _compute_tide(p_state: SkyState) -> float:
	var tide := 0.0
	var planet: Vector3 = p_state.pos[PLANET_INDEX]
	for index in 3:
		if not p_state.alive[index]:
			continue
		var distance := maxf(1.0, planet.distance_to(p_state.pos[index]))
		tide += (p_state.masses[index] / 1000.0) * pow(semi_major / distance, 3.0)
	return tide


func compute_flux(p_pos: PackedVector3Array) -> float:
	var s := live.copy() if live != null else _initial_state()
	s.pos = p_pos
	return _compute_raw_flux(s)


func compute_radiation(p_pos: PackedVector3Array) -> float:
	var s := live.copy() if live != null else _initial_state()
	s.pos = p_pos
	return _compute_raw_radiation(s)


static func equilibrium_temperature(p_flux: float) -> float:
	return 291.15 * pow(maxf(p_flux, 0.0), 0.25) - 273.15


## 统一严酷度（温度 + 屏蔽后有效辐射）。
static func severity_of(p_temperature: float, p_radiation: float) -> Dictionary:
	var s_heat := maxf(0.0, (p_temperature - COMFORT_MAX) / 30.0)
	var s_cold := maxf(0.0, (COMFORT_MIN - p_temperature) / 30.0)
	var s_rad := maxf(0.0, (p_radiation - RADIATION_SAFE) / 3.0)
	var severity := maxf(s_heat, maxf(s_cold, s_rad))
	var level := "habitable"
	if severity > 1.0:
		level = "cataclysm"
	elif severity > 0.34:
		level = "harsh"
	elif severity > 0.0:
		level = "mild"
	var dominant := "none"
	if severity > 0.0:
		if s_heat >= s_cold and s_heat >= s_rad:
			dominant = "heat"
		elif s_cold >= s_rad:
			dominant = "cold"
		else:
			dominant = "radiation"
	return {"s_heat": s_heat, "s_cold": s_cold, "s_rad": s_rad, "severity": severity, "level": level, "dominant": dominant}


func get_climate() -> Dictionary:
	var raw_rad := _compute_raw_radiation(live)
	var eff_rad := _compute_effective_radiation(live, true)
	var raw_flux := _compute_raw_flux(live)
	var eff_flux := _compute_effective_flux(live, true)
	var tide := _compute_tide(live)
	var wc := _wave_contribution(live)
	var result := severity_of(live.temperature, eff_rad)
	result["temperature"] = live.temperature
	result["radiation"] = eff_rad
	result["raw_radiation"] = raw_rad
	result["shield_absorbed"] = maxf(0.0, raw_rad - eff_rad)
	result["flux"] = eff_flux
	result["raw_flux"] = raw_flux
	result["light"] = clampf(eff_flux, 0.0, 4.0)
	result["tide"] = tide
	result["nova_kind"] = str(wc["kind"])
	result["nova_flux"] = float(wc["flux"])
	result["nova_rad"] = float(wc["rad"])
	return result


# ── 天象与状态查询 ──────────────────────────────────

func get_day() -> float:
	return float(live.step) * PHYS_DT


func get_phase() -> String:
	return live.phase


func is_chaotic() -> bool:
	return live.phase == PHASE_CHAOTIC


func get_catastrophe() -> String:
	return live.catastrophe


func get_catastrophe_star() -> String:
	return live.catastrophe_star


func get_rotation_deg() -> float:
	return fposmod(get_day() * SPIN_DEG_PER_DAY, 360.0)


func get_days_until_chaos() -> float:
	return maxf(0.0, float(_transition_step - live.step) * PHYS_DT)


func get_alive_star_count() -> int:
	return _alive_star_count(live)


static func _alive_star_count(p_state: SkyState) -> int:
	var c := 0
	for i in 3:
		if p_state.alive[i]:
			c += 1
	return c


func get_active_nova_waves() -> Array:
	var out: Array = []
	var cur_day := get_day()
	var planet: Vector3 = live.pos[PLANET_INDEX]
	for w in live.nova_waves:
		var age := cur_day - float(w["birth_day"])
		var speed := float(w["speed"])
		var radius := maxf(0.0, age * speed)
		var dist_p := planet.distance_to(w["origin"] as Vector3)
		var arrive_in := maxf(0.0, (dist_p - radius) / maxf(1.0, speed))
		var dt_hit := age - dist_p / maxf(1.0, speed)
		var dur := float(w["duration"])
		var hitting := dt_hit >= 0.0 and dt_hit <= dur
		out.append({
			"kind": str(w["kind"]),
			"origin": w["origin"],
			"radius": radius,
			"arrive_in": arrive_in,
			"hitting": hitting,
			"label": str(w["label"]),
		})
	return out


## 每颗存活恒星对行星的辐照、距离与视直径。
func get_star_views() -> Array:
	var views: Array = []
	var planet: Vector3 = live.pos[PLANET_INDEX]
	for index in 3:
		if not live.alive[index]:
			continue
		var distance := maxf(1.0, planet.distance_to(live.pos[index]))
		var lum := _star_luminosity(live.masses[index])
		views.append({
			"index": index,
			"name": live.names[index],
			"color": live.colors[index],
			"mass": live.masses[index],
			"distance": distance,
			"flux": lum * pow(semi_major / distance, 2.0) / flux_reference,
			"angular_size": 2.0 * atan(live.radii[index] / distance),
			"merged": live.masses[index] > 1350.0,
		})
	return views


func get_phenomenon() -> Dictionary:
	var climate := get_climate()
	var stars := get_star_views()
	var title := ""
	if str(climate["nova_kind"]) == "merger":
		title = "恒星碰撞新星能浪"
	elif str(climate["nova_kind"]) == "flare":
		title = "双星潮汐耀斑冲击"
	elif float(climate["severity"]) > 1.0:
		title = "浩劫"
	elif live.phase == PHASE_STABLE:
		title = "恒纪元"
		if live.temperature < 10.0:
			title += "·寒季"
		elif live.temperature > 30.0:
			title += "·炎季"
	elif float(climate["severity"]) <= 0.0:
		title = "短暂恒纪元"
	else:
		title = {"heat": "乱纪元·酷热", "cold": "乱纪元·严寒", "radiation": "乱纪元·辐射风暴"}.get(climate["dominant"], "乱纪元")

	var marvels: Array[String] = []
	if float(climate["tide"]) >= 2.5:
		marvels.append("巨潮")
	if stars.size() >= 2:
		var main_size := float(stars[0]["angular_size"])
		for s in stars.slice(1):
			if float(s["angular_size"]) >= main_size * 0.72 or float(s["flux"]) >= 0.35:
				marvels.append("飞星")
				break
	if is_chaotic() and stars.size() == 3:
		if _is_tri_solar_day(stars, float(climate["temperature"])):
			marvels.append("三日凌空")
		if _is_syzygy():
			marvels.append("三日连珠")
	if live.merger_count > 0:
		marvels.append("双星合璧" if stars.size() == 2 else "孤星余烬")
	return {"title": title, "marvels": marvels, "climate": climate, "stars": stars}


func _is_tri_solar_day(p_stars: Array, p_temp: float) -> bool:
	if p_temp < 38.0 or p_stars.size() < 3:
		return false
	var planet: Vector3 = live.pos[PLANET_INDEX]
	var dirs: Array[Vector3] = []
	for s in p_stars:
		if float(s["flux"]) < 0.015:
			return false
		var idx := int(s["index"])
		dirs.append((live.pos[idx] - planet).normalized())
	return dirs[0].dot(dirs[1]) > -0.25 and dirs[0].dot(dirs[2]) > -0.25 and dirs[1].dot(dirs[2]) > -0.25


func _is_syzygy() -> bool:
	var planet: Vector3 = live.pos[PLANET_INDEX]
	var alive_idx: Array[int] = []
	for i in 3:
		if live.alive[i]:
			alive_idx.append(i)
	if alive_idx.size() < 3:
		return false
	var base: Vector3 = (live.pos[alive_idx[0]] - planet).normalized()
	for k in [1, 2]:
		var direction: Vector3 = (live.pos[alive_idx[k]] - planet).normalized()
		var angle := base.angle_to(direction)
		if angle > deg_to_rad(8.0) and absf(angle - PI) > deg_to_rad(8.0):
			return false
	return true


func get_bodies_snapshot() -> Array:
	var result: Array = []
	var ppos: Vector3 = live.pos[PLANET_INDEX]
	for index in 4:
		var is_p := index == PLANET_INDEX
		var m_solar := maxf(0.2, float(live.masses[index]) / 1000.0)
		var r_km := PLANET_RADIUS_KM if is_p else SOLAR_RADIUS_KM * pow(m_solar, 0.8)
		var dist_sim := maxf(0.1, ppos.distance_to(live.pos[index]))
		var dist_au := 0.0 if is_p else dist_sim / maxf(1.0, semi_major)
		var temp_k := 290.0 if is_p else clampf(5780.0 * pow(m_solar, 0.55) * (1.35 if live.masses[index] > 1350.0 else 1.0), 2800.0, 22000.0)
		var ang_deg := 0.0 if is_p else rad_to_deg(2.0 * atan(r_km / maxf(1.0, dist_au * AU_KM)))
		# 真实天文比例半径（换算至与 pos 相同的 AU 坐标系：1 AU = semi_major）
		var real_r_sim := (r_km / AU_KM) * semi_major
		result.append({
			"name": live.names[index],
			"position": live.pos[index],
			"velocity": live.vel[index],
			"mass": live.masses[index],
			"radius": live.radii[index],
			"radius_km": r_km,
			"real_radius_sim": real_r_sim,
			"dist_au": dist_au,
			"temp_k": temp_k,
			"angular_deg": ang_deg,
			"color": live.colors[index],
			"is_planet": is_p,
			"alive": live.alive[index],
		})
	return result


## 根据恒星黑体有效温度拆分四波段电磁波频谱权重（IR / VIS / UV / Xγ），并转换至自转后的母星体坐标系。
static func spectrum_bands_for_temp(p_temp_k: float) -> Dictionary:
	var t := clampf(p_temp_k, 2600.0, 25000.0)
	var u := clampf((t - 3000.0) / 11000.0, 0.0, 1.0)
	var ir := clampf(0.74 - 0.52 * u, 0.14, 0.78)
	var uv := clampf(0.015 + 0.36 * u * u, 0.01, 0.44)
	var xray := clampf(0.0002 + 0.014 * pow(u, 3.0), 0.0001, 0.03)
	var vis := maxf(0.10, 1.0 - ir - uv - xray)
	var s := ir + vis + uv + xray
	return {"ir": ir / s, "vis": vis / s, "uv": uv / s, "x": xray / s}


func get_star_em_sources(p_rotation_deg: float) -> Array:
	var out: Array = []
	if live == null:
		return out
	var planet: Vector3 = live.pos[PLANET_INDEX]
	var spin_rad := deg_to_rad(p_rotation_deg)
	var cos_r := cos(spin_rad)
	var sin_r := sin(spin_rad)
	for index in 3:
		if not live.alive[index]:
			continue
		var rel: Vector3 = live.pos[index] - planet
		var dist_sim := maxf(1.0, rel.length())
		var world_dir := rel / dist_sim
		# 旋转至星球表面固连坐标系（实现真实自转昼夜更替）
		var body_dir := Vector3(
			world_dir.x * cos_r - world_dir.z * sin_r,
			world_dir.y,
			world_dir.x * sin_r + world_dir.z * cos_r
		).normalized()
		var m_solar := maxf(0.2, float(live.masses[index]) / 1000.0)
		var temp_k := clampf(5780.0 * pow(m_solar, 0.55) * (1.35 if live.masses[index] > 1350.0 else 1.0), 2800.0, 22000.0)
		var bands := spectrum_bands_for_temp(temp_k)
		var lum := _star_luminosity(live.masses[index])
		var dist_au := dist_sim / maxf(1.0, semi_major)
		var flux_wm2 := SOLAR_CONSTANT_WM2 * (lum / maxf(0.01, flux_reference)) / maxf(0.01, dist_au * dist_au)
		var r_km := SOLAR_RADIUS_KM * pow(m_solar, 0.8)
		out.append({
			"index": index,
			"name": live.names[index],
			"dir": body_dir,
			"dist_au": dist_au,
			"radius_km": r_km,
			"temp_k": temp_k,
			"angular_deg": rad_to_deg(2.0 * atan(r_km / maxf(1.0, dist_au * AU_KM))),
			"flux_wm2": flux_wm2,
			"ir_frac": float(bands["ir"]),
			"vis_frac": float(bands["vis"]),
			"uv_frac": float(bands["uv"]),
			"x_frac": float(bands["x"]),
		})
	return out


## 行星相对存活恒星质心的轨道量。
func get_orbit_metrics() -> Dictionary:
	return _orbit_metrics_of(live)


func _orbit_metrics_of(p_state: SkyState) -> Dictionary:
	var planet: Vector3 = p_state.pos[PLANET_INDEX]
	var planet_vel: Vector3 = p_state.vel[PLANET_INDEX]
	var total := 0.0
	var bary_pos := Vector3.ZERO
	var bary_vel := Vector3.ZERO
	var potential := 0.0
	var nearest := INF
	var nearest_index := 0
	for index in 3:
		if not p_state.alive[index]:
			continue
		total += p_state.masses[index]
		bary_pos += p_state.pos[index] * p_state.masses[index]
		bary_vel += p_state.vel[index] * p_state.masses[index]
		var distance := maxf(1.0, planet.distance_to(p_state.pos[index]))
		potential -= G * p_state.masses[index] / distance
		if distance < nearest:
			nearest = distance
			nearest_index = index
	if total > 0.0:
		bary_pos /= total
		bary_vel /= total
	var speed := (planet_vel - bary_vel).length()
	var bary_dist := planet.distance_to(bary_pos)
	var spec_e := 0.5 * speed * speed + potential
	return {
		"barycenter_distance": bary_dist,
		"specific_energy": spec_e,
		"nearest_star_distance": nearest,
		"nearest_star_index": nearest_index,
		"can_interstellar_jump": spec_e > 0.0 and bary_dist >= ESCAPE_JUMP_DISTANCE,
	}


# ── 行星轨道推进、避撞与双轨对比预演 ─────────────────

func set_engine(p_mode: String, p_engine_units: float, p_force_refresh: bool = false) -> void:
	var mode := p_mode if p_mode in ENGINE_MODES else "off"
	var accel := maxf(0.0, p_engine_units) * ENGINE_ACCEL_PER_UNIT
	var mode_changed := mode != engine_mode
	var accel_changed := absf(accel - engine_accel) > maxf(0.0004, engine_accel * 0.05)
	if not p_force_refresh and not mode_changed and not accel_changed:
		return
	engine_mode = mode
	engine_accel = accel
	invalidate_forecast()


## 推力方向：支持紧急避撞 (evade_star)、顺轨/逆轨、径向斥离、恒温锚定 (stabilize) 与星际逃逸 (escape)。
func steering_direction(p_mode: String, p_state: SkyState) -> Vector3:
	var planet: Vector3 = p_state.pos[PLANET_INDEX]
	var planet_vel: Vector3 = p_state.vel[PLANET_INDEX]
	var total := 0.0
	var bary_pos := Vector3.ZERO
	var bary_vel := Vector3.ZERO
	var nearest := INF
	var nearest_index := 0
	var dominant_index := 0
	var dominant_pull := -1.0
	var evade_sum := Vector3.ZERO
	var safe_clearance := semi_major * 1.55

	for index in 3:
		if not p_state.alive[index]:
			continue
		total += p_state.masses[index]
		bary_pos += p_state.pos[index] * p_state.masses[index]
		bary_vel += p_state.vel[index] * p_state.masses[index]
		var to_planet: Vector3 = planet - p_state.pos[index]
		var distance := maxf(1.0, to_planet.length())
		if distance < nearest:
			nearest = distance
			nearest_index = index
		var pull := p_state.masses[index] / (distance * distance)
		if pull > dominant_pull:
			dominant_pull = pull
			dominant_index = index
		if distance < safe_clearance:
			var star_rel_v: Vector3 = planet_vel - p_state.vel[index]
			var away_dir := to_planet / distance
			var closing := maxf(0.0, -star_rel_v.dot(away_dir))
			var urgency := pow(1.0 - distance / safe_clearance, 2.0) * (1.0 + closing * 1.8)
			# 结合侧向偏转，比纯径向硬顶更省 Δv 地绕过恒星
			var lateral := star_rel_v - away_dir * star_rel_v.dot(away_dir)
			var lat_dir := lateral.normalized() if lateral.length_squared() > 1e-6 else away_dir.cross(Vector3.UP).normalized()
			evade_sum += (away_dir * 0.65 + lat_dir * 0.35).normalized() * urgency

	if total > 0.0:
		bary_pos /= total
		bary_vel /= total
	var away_nearest: Vector3 = (planet - p_state.pos[nearest_index]).normalized()
	var away_bary: Vector3 = (planet - bary_pos).normalized() if planet.distance_squared_to(bary_pos) > 1.0 else away_nearest
	var rel_vel: Vector3 = planet_vel - p_state.vel[dominant_index]
	var prograde := rel_vel.normalized() if rel_vel.length_squared() > 1e-8 else Vector3.RIGHT

	match p_mode:
		"prograde":
			return prograde
		"retrograde":
			return -prograde
		"radial_evade":
			return away_nearest
		"evade_star":
			if evade_sum.length_squared() > 1e-5:
				return evade_sum.normalized()
			# 若尚在安全距外，提前沿垂向偏离最近逼近恒星
			var star_rel_v := planet_vel - p_state.vel[nearest_index]
			var lat := star_rel_v - away_nearest * star_rel_v.dot(away_nearest)
			var lat_dir := lat.normalized() if lat.length_squared() > 1e-6 else away_nearest.cross(Vector3.UP).normalized()
			return (away_nearest * 0.55 + lat_dir * 0.45).normalized()
		"escape":
			var bary_rel := planet_vel - bary_vel
			var base_dir := away_bary
			if bary_rel.length_squared() > 1e-8:
				base_dir = (bary_rel.normalized() * 0.62 + away_bary * 0.38).normalized()
			if evade_sum.length_squared() > 1e-5:
				base_dir = (base_dir + evade_sum * 2.5).normalized()
			return base_dir
		"stabilize":
			if nearest < p_state.radii[nearest_index] * 3.8 + 30.0:
				return (away_nearest * 0.72 + prograde * 0.28).normalized()
			var star_pos: Vector3 = p_state.pos[dominant_index]
			var target := semi_major * sqrt(_star_luminosity(p_state.masses[dominant_index]) / flux_reference)
			var r_vec := planet - star_pos
			var r_len := maxf(1.0, r_vec.length())
			var r_hat := r_vec / r_len
			var normal := r_hat.cross(rel_vel)
			if normal.length_squared() < 1e-8:
				normal = Vector3.UP
			var tangent := normal.normalized().cross(r_hat).normalized()
			var v_circ := sqrt(G * p_state.masses[dominant_index] / r_len)
			var desired := tangent * v_circ - r_hat * clampf((r_len - target) * 0.015, -1.0, 1.0)
			var correction := desired - rel_vel
			if correction.length_squared() < 1e-6:
				return Vector3.ZERO
			return correction.normalized()
	return Vector3.ZERO


## 评估任意推进模式在未来 p_horizon_days 天内的变轨效果与无干预自然宿命的对比。
func evaluate_maneuver_preview(p_mode: String, p_engine_units: float, p_horizon_days: int = 260) -> Dictionary:
	var nat := _simulate_preview("off", 0.0, p_horizon_days)
	var steered := _simulate_preview(p_mode, p_engine_units, p_horizon_days)
	var averted_impact := int(nat["hit_star_day"]) > 0 and int(steered["hit_star_day"]) < 0
	return {
		"mode": p_mode,
		"natural": nat,
		"steered": steered,
		"averted_impact": averted_impact,
		"safe": int(steered["hit_star_day"]) < 0,
		"escape_days": int(steered["escape_day"]),
		"min_star_dist": float(steered["min_star_dist"]),
		"max_temp": float(steered["max_temp"]),
	}


func evaluate_escape_window(p_engine_units: float, p_max_days: int = 420) -> Dictionary:
	var rep := _simulate_preview("escape", maxf(1.0, p_engine_units), p_max_days)
	return {
		"safe": int(rep["hit_star_day"]) < 0,
		"hit_star_day": int(rep["hit_star_day"]),
		"escape_days": int(rep["escape_day"]),
		"min_star_dist": float(rep["min_star_dist"]),
		"max_temp": float(rep["max_temp"]),
	}


func _simulate_preview(p_mode: String, p_engine_units: float, p_max_days: int) -> Dictionary:
	var sim := live.copy()
	if p_mode != "off" and p_engine_units > 0.0 and sim.phase == PHASE_STABLE:
		_enter_chaos(sim)
	var old_mode := engine_mode
	var old_accel := engine_accel
	engine_mode = p_mode if p_mode in ENGINE_MODES else "off"
	engine_accel = maxf(0.0, p_engine_units) * ENGINE_ACCEL_PER_UNIT

	var hit_star_day := -1
	var hit_star_name := ""
	var merger_day := -1
	var escape_day := -1
	var min_star_dist := INF
	var max_temp := sim.temperature
	var base_mergers := sim.merger_count
	for day in range(1, p_max_days + 1):
		for _s in STEPS_PER_DAY:
			_advance(sim, p_mode != "off" and p_engine_units > 0.0, true, false)
			if not sim.catastrophe.is_empty():
				break
		max_temp = maxf(max_temp, sim.temperature)
		for idx in 3:
			if sim.alive[idx]:
				min_star_dist = minf(min_star_dist, sim.pos[PLANET_INDEX].distance_to(sim.pos[idx]))
		if merger_day < 0 and sim.merger_count > base_mergers:
			merger_day = day
		if sim.catastrophe == CATASTROPHE_COLLISION:
			hit_star_day = day
			hit_star_name = sim.catastrophe_star
			break
		if escape_day < 0:
			var m := _orbit_metrics_of(sim)
			if bool(m["can_interstellar_jump"]):
				escape_day = day

	engine_mode = old_mode
	engine_accel = old_accel
	return {
		"hit_star_day": hit_star_day,
		"hit_star_name": hit_star_name,
		"merger_day": merger_day,
		"escape_day": escape_day,
		"min_star_dist": min_star_dist,
		"max_temp": max_temp,
	}


# ── 真实断续轨道观测引擎（自转/朝向/眩光/视差基线/算力门控） ──

func can_open_starmap(p_dev_mode: bool = false) -> bool:
	return obs_stage >= 1 or p_dev_mode


func get_observation_status() -> Dictionary:
	var cur_day := get_day()
	var age_days := maxf(0.0, cur_day - last_obs_day) if last_obs_day >= 0.0 else -1.0
	var disc_count := 0
	for i in 3:
		if live != null and live.alive[i] and discovered_stars[i]:
			disc_count += 1
	return {
		"stage": obs_stage,
		"can_open_starmap": obs_stage >= 1,
		"discovered_count": disc_count,
		"discovered_stars": discovered_stars.duplicate(),
		"last_obs_day": last_obs_day,
		"obs_age_days": age_days,
		"active_telescopes": active_telescopes,
		"parallax_baseline_km": parallax_baseline_km,
		"visible_stars_now": obs_visible_stars_now,
		"realtime": obs_stage >= 2,
		"noise_scale": obs_noise_scale,
	}


## 推进真实望远镜断续观测：检查各联网望远镜的视场、白天眩光与跨区视差基线，产出天体视差观测卷并按算力节奏锁定刷新星图。
func update_real_observation(p_day: float, p_dt_days: float, p_telescopes: Array,
		p_compute_power: float, p_has_space_telescope: bool) -> Dictionary:
	if live == null:
		return {"astro_log_gain": 0.0, "refreshed": false}
	var sources := get_star_em_sources(get_rotation_deg())
	# 近距极其明亮的恒星（<2.2 AU）肉眼亦能察觉
	for src in sources:
		var idx := int(src["index"])
		if float(src["dist_au"]) < 2.2:
			discovered_stars[idx] = true

	active_telescopes = p_telescopes.size()
	if active_telescopes == 0 and not p_has_space_telescope:
		obs_stage = 0
		obs_visible_stars_now = 0
		parallax_baseline_km = 0.0
		return {"astro_log_gain": 0.0, "refreshed": false}

	# 计算已联网多座望远镜之间的最大球面弦距作为三角视差基线（km，50 km 星球最大约 99.5 km）
	var max_ang := 0.0
	for i in p_telescopes.size():
		var di: Vector3 = p_telescopes[i]["dir"]
		for j in range(i + 1, p_telescopes.size()):
			var dj: Vector3 = p_telescopes[j]["dir"]
			max_ang = maxf(max_ang, acos(clampf(di.dot(dj), -1.0, 1.0)))
	parallax_baseline_km = 2.0 * 49.75 * sin(max_ang * 0.5)

	var primary_dir := Vector3.UP
	if not sources.is_empty():
		primary_dir = sources[0]["dir"]

	var vis_stars := 0
	var total_tel_power := 0.0
	var any_new_disc := false
	for src in sources:
		var sidx := int(src["index"])
		var sdir: Vector3 = src["dir"]
		var dist_au := float(src["dist_au"])
		var seen := p_has_space_telescope
		if not seen:
			for tel in p_telescopes:
				var tdir: Vector3 = tel["dir"]
				var elev := tdir.dot(sdir)
				if elev <= 0.06:
					continue
				# 远距暗星（>2.8 AU）在白天强光下易受主星眩光遮蔽，须待夜间或跨半球布站观测
				var glare := dist_au > 2.8 and sidx != 0 and tdir.dot(primary_dir) > 0.42
				if not glare:
					seen = true
					break
		if seen:
			vis_stars += 1
			if not discovered_stars[sidx]:
				discovered_stars[sidx] = true
				any_new_disc = true

	for tel in p_telescopes:
		total_tel_power += float(tel.get("eff", 1.0)) * float(tel.get("tier", 1))

	obs_visible_stars_now = vis_stars
	obs_stage = 2 if p_has_space_telescope else 1
	var refreshed := false

	if p_has_space_telescope:
		set_forecast_config(clampf(0.10 / (1.0 + p_compute_power * 0.45), 0.04, 0.14))
		extend_forecast(STEPS_PER_DAY * 12)
		last_obs_day = p_day
		_capture_observed_snapshot()
		refreshed = true
	else:
		var new_noise := clampf(1.12 / (1.0 + 0.34 * total_tel_power + 0.022 * parallax_baseline_km), 0.14, 1.15)
		obs_compute_acc += p_dt_days * (0.55 + p_compute_power * 0.55) * (1.0 if vis_stars > 0 else 0.15)
		if vis_stars > 0 and (last_obs_day < 0.0 or any_new_disc or obs_compute_acc >= 0.75):
			obs_compute_acc = 0.0
			last_obs_day = p_day
			set_forecast_config(new_noise)
			extend_forecast(STEPS_PER_DAY * 36)
			_capture_observed_snapshot()
			refreshed = true

	var parallax_bonus := 1.0 + minf(2.2, parallax_baseline_km * 0.03)
	var log_gain := float(maxi(1 if p_has_space_telescope else 0, vis_stars)) * maxf(0.4, total_tel_power) * parallax_bonus * 0.95 * p_dt_days
	return {"astro_log_gain": log_gain, "refreshed": refreshed, "new_discovery": any_new_disc}


func _capture_observed_snapshot() -> void:
	obs_locked_bodies = get_bodies_snapshot()
	obs_locked_forecast = get_forecast()
	obs_locked_trajectories = get_ensemble_trajectories(220)


func get_observed_bodies_snapshot() -> Array:
	if obs_stage >= 2 or obs_locked_bodies.is_empty():
		var raw := get_bodies_snapshot()
		if obs_stage == 0:
			return raw
		var filtered: Array = []
		for i in raw.size():
			var item: Dictionary = (raw[i] as Dictionary).duplicate()
			item["discovered"] = true if i == PLANET_INDEX else discovered_stars[i]
			filtered.append(item)
		return filtered
	var out: Array = []
	for i in obs_locked_bodies.size():
		var item: Dictionary = (obs_locked_bodies[i] as Dictionary).duplicate()
		item["discovered"] = true if i == PLANET_INDEX else discovered_stars[i]
		out.append(item)
	return out


func get_observed_forecast(p_horizon_days: int = FORECAST_MAX_DAYS) -> Dictionary:
	if obs_stage == 0:
		return {"locked": true, "obs_stage": 0, "horizon": 0, "available": 0, "reliable_text": "无望远镜观测", "temperatures": [], "days": []}
	var base: Dictionary = get_forecast(p_horizon_days) if (obs_stage >= 2 or obs_locked_forecast.is_empty()) else obs_locked_forecast.duplicate()
	base["locked"] = false
	base["obs_stage"] = obs_stage
	base["age_days"] = maxf(0.0, get_day() - last_obs_day) if last_obs_day >= 0.0 else 0.0
	return base


func get_observed_trajectories(p_max_days: int = 220) -> Dictionary:
	if obs_stage == 0:
		return {"stars": [PackedVector3Array(), PackedVector3Array(), PackedVector3Array()], "planet_fan": []}
	if obs_stage >= 2 or obs_locked_trajectories.is_empty():
		return get_ensemble_trajectories(p_max_days)
	return obs_locked_trajectories


# ── 集合预报（5 条真实噪声轨 + 概率发散扇面 + 算力逼近） ─────────

func set_forecast_config(p_obs_noise_scale: float, p_focus: String = "") -> void:
	var ns := clampf(p_obs_noise_scale, 0.03, 1.5)
	var fc := p_focus if p_focus in FORECAST_FOCUS_MODES else forecast_focus
	if absf(ns - obs_noise_scale) > 0.04 or fc != forecast_focus:
		obs_noise_scale = ns
		forecast_focus = fc
		invalidate_forecast()


func _effective_noise_and_horizon() -> Dictionary:
	var eff_noise := maxf(0.03, obs_noise_scale * (1.0 - clampf(archive_obs_bonus, 0.0, 0.50)))
	match forecast_focus:
		"short_precise":
			return {"noise": eff_noise * 0.45, "horizon": 110}
		"long_coarse":
			return {"noise": eff_noise * 1.45, "horizon": FORECAST_MAX_DAYS}
	return {"noise": eff_noise, "horizon": 220}


## v3 §7.2 阶段 0 肉眼定性天象报告（完全由真实恒星视亮度与逼近速率导出）
func get_naked_eye_sky_report() -> String:
	if live == null:
		return "天象静谧"
	var ppos := live.pos[PLANET_INDEX]
	var pvel := live.vel[PLANET_INDEX]
	var brightest_i := 0
	var brightest_flux := -1.0
	var approaching_name := ""
	var approaching_rate := 0.0
	var visible_count := 0
	for i in 3:
		if not live.alive[i]:
			continue
		var rel := live.pos[i] - ppos
		var dist := maxf(1.0, rel.length())
		var lum := pow(maxf(0.1, live.masses[i]), LUM_MASS_EXPONENT)
		var fl := lum / (dist * dist)
		if fl > 0.00018:
			visible_count += 1
		if fl > brightest_flux:
			brightest_flux = fl
			brightest_i = i
		var rv := (live.vel[i] - pvel).dot(rel / dist)
		if rv < -0.25 and fl > 0.00012 and -rv > approaching_rate:
			approaching_rate = -rv
			approaching_name = live.names[i]
	if not approaching_name.is_empty() and approaching_name != live.names[brightest_i]:
		return "肉眼观测：天际可见 %d 颗太阳，其中「%s」正逐日变亮逼近" % [visible_count, approaching_name]
	if visible_count >= 3:
		return "肉眼观测：三日同天，天穹光芒交错"
	elif visible_count == 2:
		return "肉眼观测：主日「%s」高悬，远天另有一颗暗日闪耀" % live.names[brightest_i]
	return "肉眼观测：唯见主日「%s」巡天，天色平稳" % live.names[brightest_i]


## v3 §8.2 高能电磁频谱爆发导致的电离层无线电中断判定
static func is_radio_blackout(p_rad_msv: float, p_threshold: float = 14.0) -> bool:
	return p_rad_msv >= p_threshold


## v3 §27.3 文明长河跨纪元推进：在真实四体动力学中搜索下一个长恒纪元宜居窗口（上限 5,000 年）
func advance_to_next_habitable_era(p_min_stable_days: float = 45.0, p_max_years: float = 5000.0) -> Dictionary:
	if live == null:
		return {"outcome": "dead_galaxy", "years_elapsed": 0.0, "reason": "星系数据缺失"}
	var start_day := get_day()
	var max_days := p_max_years * YEAR_DAYS
	var checked_days := 0.0
	var consecutive_ok := 0.0
	var window_start_state: SkyState = null
	var step_stride := 2 # 每步 2 天快速扫描（同时仍跑完整四体步进）
	while checked_days < max_days:
		for _s in step_stride * STEPS_PER_DAY:
			step_fast_no_forecast()
		checked_days += float(step_stride)
		if not live.catastrophe.is_empty():
			return {
				"outcome": "dead_galaxy",
				"years_elapsed": (get_day() - start_day) / YEAR_DAYS,
				"reason": "母星已在漫长纪元中遭遇天体毁灭（%s）" % live.catastrophe,
			}
		var om := _orbit_metrics_of(live)
		var t := live.temperature
		if float(om["nearest_star_distance"]) > DEEP_SPACE_DISTANCE and t < -150.0:
			return {
				"outcome": "dead_galaxy",
				"years_elapsed": (get_day() - start_day) / YEAR_DAYS,
				"reason": "母星已被弹射至永久深空冰封（均温低于 -150°C），文明长河终结",
			}
		var rad := _compute_effective_radiation(live, false)
		var ok := t >= -10.0 and t <= 42.0 and rad < 6.0
		if ok:
			if consecutive_ok <= 0.0:
				window_start_state = live.copy()
			consecutive_ok += float(step_stride)
			if consecutive_ok >= p_min_stable_days:
				if window_start_state != null:
					live = window_start_state
				invalidate_forecast()
				var alive_stars := get_alive_star_count()
				var out_kind := "permanent_single_star" if (alive_stars == 1 and float(om["specific_energy"]) < 0.0) else "habitable_window"
				return {
					"outcome": out_kind,
					"years_elapsed": maxf(0.1, (get_day() - start_day) / YEAR_DAYS),
					"window_days": consecutive_ok,
				}
		else:
			consecutive_ok = 0.0
			window_start_state = null
	return {
		"outcome": "dead_galaxy",
		"years_elapsed": p_max_years,
		"reason": "历经 %.0f 年仍未再出现可孕育文明的恒纪元窗口" % p_max_years,
	}


func _update_single_star_stability() -> void:
	if live == null or not live.catastrophe.is_empty():
		single_star_stable_days = 0.0
		return
	if live.phase != PHASE_CHAOTIC:
		single_star_stable_days = 0.0
		return
	# 计算留在星系引力范围内的有效恒星数（剔除已融合或被甩飞至深空的恒星）
	var bound_stars := 0
	var planet_pos: Vector3 = live.pos[PLANET_INDEX]
	for i in 3:
		if not live.alive[i]:
			continue
		if live.pos[i].distance_to(planet_pos) < STAR_EJECTED_DISTANCE:
			bound_stars += 1
	var climate := get_climate()
	var om := _orbit_metrics_of(live)
	if bound_stars == 1 and float(om["specific_energy"]) < 0.0 and float(climate["severity"]) < 0.85:
		single_star_stable_days += PHYS_DT
		if single_star_stable_days >= SINGLE_STAR_STABLE_REQUIRED_DAYS:
			single_star_victory_ready = true
	else:
		single_star_stable_days = maxf(0.0, single_star_stable_days - PHYS_DT * 2.0)


func invalidate_forecast() -> void:
	if live == null:
		return
	_ensemble.clear()
	var cfg := _effective_noise_and_horizon()
	var nscale := float(cfg["noise"])
	var rng := RandomNumberGenerator.new()
	rng.seed = hash([universe_seed, star_system_seed, live.step / STEPS_PER_DAY, forecast_focus])
	for k in ENSEMBLE_COUNT:
		var st := live.copy()
		# 给全部 5 条预报轨施加真实观测初值扰动（绝不偷看零误差真实未来！）
		var pos_sigma := 0.35 * nscale * (0.6 + 0.28 * float(k))
		var vel_sigma := 0.018 * nscale * (0.6 + 0.28 * float(k))
		for bi in 4:
			if not st.alive[bi]:
				continue
			st.pos[bi] += Vector3(
				rng.randf_range(-pos_sigma, pos_sigma),
				rng.randf_range(-pos_sigma, pos_sigma) * 0.5,
				rng.randf_range(-pos_sigma, pos_sigma)
			)
			st.vel[bi] += Vector3(
				rng.randf_range(-vel_sigma, vel_sigma),
				rng.randf_range(-vel_sigma, vel_sigma) * 0.5,
				rng.randf_range(-vel_sigma, vel_sigma)
			)
		_ensemble.append(st)

	_forecast_day = PackedInt32Array()
	_forecast_temp = PackedFloat32Array()
	_forecast_temp_min = PackedFloat32Array()
	_forecast_temp_max = PackedFloat32Array()
	_forecast_temp_p25 = PackedFloat32Array()
	_forecast_temp_p75 = PackedFloat32Array()
	_forecast_spread = PackedFloat32Array()
	_forecast_rad = PackedFloat32Array()
	_forecast_light = PackedFloat32Array()
	_forecast_tide = PackedFloat32Array()
	_forecast_chaotic = PackedByteArray()
	_forecast_planet_tracks = []
	for _k in ENSEMBLE_COUNT:
		_forecast_planet_tracks.append(PackedVector3Array())
	_forecast_star_tracks = [PackedVector3Array(), PackedVector3Array(), PackedVector3Array()]
	_forecast_reliable_min = 0
	_forecast_reliable_max = 0
	_forecast_catastrophe_day = -1
	_forecast_catastrophe = ""
	_forecast_catastrophe_star = ""
	_forecast_merger_day = -1
	_forecast_merger_label = ""
	_forecast_flare_day = -1
	_forecast_ejection_day = -1


## 推进 5 条集合预报轨道，每步真跑四体 RK4 并统计发散半径与模糊可信窗口。
func extend_forecast(p_budget_steps: int) -> void:
	if _ensemble.is_empty():
		invalidate_forecast()
	if _ensemble.is_empty():
		return
	var cfg := _effective_noise_and_horizon()
	var horizon_days := int(cfg["horizon"])
	var target_step := live.step + horizon_days * STEPS_PER_DAY
	var budget := maxi(1, p_budget_steps / ENSEMBLE_COUNT)
	while budget > 0 and _ensemble[0].step < target_step:
		var any_alive := false
		for k in ENSEMBLE_COUNT:
			var st: SkyState = _ensemble[k]
			if st.catastrophe.is_empty():
				var prev_m := st.merger_count
				var prev_f := st.flare_count
				_advance(st, true, true, false)
				any_alive = true
				if _forecast_merger_day < 0 and st.merger_count > prev_m:
					_forecast_merger_day = int(ceil(float(st.step) / STEPS_PER_DAY))
					if not st.nova_waves.is_empty():
						_forecast_merger_label = str(st.nova_waves[-1].get("label", "恒星正面融合"))
				if _forecast_flare_day < 0 and st.flare_count > prev_f:
					_forecast_flare_day = int(ceil(float(st.step) / STEPS_PER_DAY))
				if not st.catastrophe.is_empty() and _forecast_catastrophe_day < 0:
					_forecast_catastrophe = st.catastrophe
					_forecast_catastrophe_star = st.catastrophe_star
					_forecast_catastrophe_day = int(ceil(float(st.step) / STEPS_PER_DAY))
			else:
				st.step += 1
		budget -= 1
		if not any_alive:
			break
		if _ensemble[0].step % STEPS_PER_DAY == 0:
			var fday := _ensemble[0].step / STEPS_PER_DAY
			var t_sum := 0.0
			var t_min := 9999.0
			var t_max := -9999.0
			var r_sum := 0.0
			var l_sum := 0.0
			var td_sum := 0.0
			var ch_flag := 0
			var p_mean := Vector3.ZERO
			var t_samples: Array[float] = []
			for k in ENSEMBLE_COUNT:
				var st: SkyState = _ensemble[k]
				t_samples.append(st.temperature)
				t_sum += st.temperature
				t_min = minf(t_min, st.temperature)
				t_max = maxf(t_max, st.temperature)
				r_sum += _compute_effective_radiation(st, true)
				l_sum += clampf(_compute_effective_flux(st, true), 0.0, 4.0)
				td_sum += _compute_tide(st)
				if st.phase == PHASE_CHAOTIC:
					ch_flag = 1
				var pp := st.pos[PLANET_INDEX]
				p_mean += pp
				var pt_arr: PackedVector3Array = _forecast_planet_tracks[k]
				pt_arr.append(pp)
				_forecast_planet_tracks[k] = pt_arr
				if _forecast_ejection_day < 0 and st.catastrophe.is_empty():
					var om := _orbit_metrics_of(st)
					if bool(om["can_interstellar_jump"]):
						_forecast_ejection_day = fday
			p_mean /= float(ENSEMBLE_COUNT)
			var pos_spread := 0.0
			for k in ENSEMBLE_COUNT:
				pos_spread = maxf(pos_spread, _ensemble[k].pos[PLANET_INDEX].distance_to(p_mean))
			for si in 3:
				var sp := Vector3.ZERO
				for k in ENSEMBLE_COUNT:
					sp += _ensemble[k].pos[si]
				var st_arr: PackedVector3Array = _forecast_star_tracks[si]
				st_arr.append(sp / float(ENSEMBLE_COUNT))
				_forecast_star_tracks[si] = st_arr

			t_samples.sort()
			var p25_v := t_samples[clampi(int(floor(float(ENSEMBLE_COUNT) * 0.25)), 0, ENSEMBLE_COUNT - 1)]
			var p75_v := t_samples[clampi(int(floor(float(ENSEMBLE_COUNT) * 0.75)), 0, ENSEMBLE_COUNT - 1)]
			var temp_spread := t_max - t_min
			var combined_spread := maxf(temp_spread / 12.0, pos_spread / 28.0)
			_forecast_day.append(fday)
			_forecast_temp.append(t_sum / float(ENSEMBLE_COUNT))
			_forecast_temp_min.append(t_min)
			_forecast_temp_max.append(t_max)
			_forecast_temp_p25.append(p25_v)
			_forecast_temp_p75.append(p75_v)
			_forecast_spread.append(combined_spread)
			_forecast_rad.append(r_sum / float(ENSEMBLE_COUNT))
			_forecast_light.append(l_sum / float(ENSEMBLE_COUNT))
			_forecast_tide.append(td_sum / float(ENSEMBLE_COUNT))
			_forecast_chaotic.append(ch_flag)
			_recompute_reliable_window()


func _recompute_reliable_window() -> void:
	var n := _forecast_spread.size()
	if n == 0:
		_forecast_reliable_min = 0
		_forecast_reliable_max = 0
		return
	var div_day := n
	for i in n:
		if _forecast_spread[i] >= 1.0:
			div_day = i
			break
	# 给玩家模糊可信区间，绝不暴露确切失效日
	_forecast_reliable_min = maxi(3, int(roundf(float(div_day) * 0.72)))
	_forecast_reliable_max = maxi(_forecast_reliable_min + 4, int(roundf(float(div_day) * 1.18)))


func fill_forecast_now() -> void:
	extend_forecast(FORECAST_MAX_DAYS * STEPS_PER_DAY * ENSEMBLE_COUNT + STEPS_PER_DAY)


func _drop_past_forecast() -> void:
	var today := live.step / STEPS_PER_DAY
	var drop := 0
	while drop < _forecast_day.size() and _forecast_day[drop] <= today:
		drop += 1
	if drop > 0:
		_forecast_day = _forecast_day.slice(drop)
		_forecast_temp = _forecast_temp.slice(drop)
		_forecast_temp_min = _forecast_temp_min.slice(drop)
		_forecast_temp_max = _forecast_temp_max.slice(drop)
		_forecast_temp_p25 = _forecast_temp_p25.slice(drop)
		_forecast_temp_p75 = _forecast_temp_p75.slice(drop)
		_forecast_spread = _forecast_spread.slice(drop)
		_forecast_rad = _forecast_rad.slice(drop)
		_forecast_light = _forecast_light.slice(drop)
		_forecast_tide = _forecast_tide.slice(drop)
		_forecast_chaotic = _forecast_chaotic.slice(drop)
		for k in ENSEMBLE_COUNT:
			_forecast_planet_tracks[k] = (_forecast_planet_tracks[k] as PackedVector3Array).slice(drop)
		for si in 3:
			_forecast_star_tracks[si] = (_forecast_star_tracks[si] as PackedVector3Array).slice(drop)
		_recompute_reliable_window()
	if _forecast_merger_day >= 0 and _forecast_merger_day <= today:
		_forecast_merger_day = -1
		_forecast_merger_label = ""
	if _forecast_flare_day >= 0 and _forecast_flare_day <= today:
		_forecast_flare_day = -1
	if _forecast_ejection_day >= 0 and _forecast_ejection_day <= today:
		_forecast_ejection_day = -1


## 返回集合预报：包含均值温度、上下包络、发散度与模糊可信区间（绝不截断上帝视角）。
func get_forecast(p_horizon_days: int = FORECAST_MAX_DAYS) -> Dictionary:
	var count := mini(maxi(0, p_horizon_days), _forecast_day.size())
	var days: Array[int] = []
	var temps: Array[float] = []
	var t_mins: Array[float] = []
	var t_maxs: Array[float] = []
	var t_p25: Array[float] = []
	var t_p75: Array[float] = []
	var spreads: Array[float] = []
	var rads: Array[float] = []
	var lights: Array[float] = []
	var tides: Array[float] = []
	var severities: Array[float] = []
	var chaotic: Array[bool] = []
	for index in count:
		days.append(_forecast_day[index])
		temps.append(_forecast_temp[index])
		t_mins.append(_forecast_temp_min[index])
		t_maxs.append(_forecast_temp_max[index])
		t_p25.append(_forecast_temp_p25[index] if index < _forecast_temp_p25.size() else _forecast_temp_min[index])
		t_p75.append(_forecast_temp_p75[index] if index < _forecast_temp_p75.size() else _forecast_temp_max[index])
		spreads.append(_forecast_spread[index])
		rads.append(_forecast_rad[index])
		lights.append(_forecast_light[index])
		tides.append(_forecast_tide[index])
		severities.append(float(severity_of(_forecast_temp[index], _forecast_rad[index])["severity"]))
		chaotic.append(_forecast_chaotic[index] == 1)

	var max_day := int(floor(get_day())) + count
	var cat_day := _forecast_catastrophe_day if (_forecast_catastrophe_day >= 0 and _forecast_catastrophe_day <= max_day) else -1
	var mer_day := _forecast_merger_day if (_forecast_merger_day >= 0 and _forecast_merger_day <= max_day) else -1
	var flr_day := _forecast_flare_day if (_forecast_flare_day >= 0 and _forecast_flare_day <= max_day) else -1
	var ej_day := _forecast_ejection_day if (_forecast_ejection_day >= 0 and _forecast_ejection_day <= max_day) else -1
	var rel_txt := "约 %d~%d 天内较可靠" % [_forecast_reliable_min, _forecast_reliable_max] if count > 0 else "观测不足"

	return {
		"horizon": count,
		"days": days,
		"temperatures": temps,
		"temp_mins": t_mins,
		"temp_maxs": t_maxs,
		"temp_p25": t_p25,
		"temp_p75": t_p75,
		"temp_p05": t_mins,
		"temp_p95": t_maxs,
		"spreads": spreads,
		"radiations": rads,
		"lights": lights,
		"tides": tides,
		"severities": severities,
		"chaotic": chaotic,
		"available": count,
		"reliable_min_days": _forecast_reliable_min,
		"reliable_max_days": _forecast_reliable_max,
		"reliable_text": rel_txt,
		"focus": forecast_focus,
		"obs_noise": obs_noise_scale,
		"catastrophe": _forecast_catastrophe if cat_day >= 0 else "",
		"catastrophe_star": _forecast_catastrophe_star if cat_day >= 0 else "",
		"catastrophe_day": cat_day,
		"merger_day": mer_day,
		"merger_label": _forecast_merger_label if mer_day >= 0 else "",
		"flare_day": flr_day,
		"ejection_day": ej_day,
	}


## 返回 3D 星图所需的集合概率扇面：{stars: [3×PackedVector3Array], planet_fan: [5×PackedVector3Array]}。
func get_ensemble_trajectories(p_max_days: int = 220) -> Dictionary:
	var count := mini(maxi(0, p_max_days), _forecast_day.size())
	var stars_out: Array = []
	for si in 3:
		if live != null and live.alive[si] and si < _forecast_star_tracks.size():
			stars_out.append((_forecast_star_tracks[si] as PackedVector3Array).slice(0, count))
		else:
			stars_out.append(PackedVector3Array())
	var fan_out: Array = []
	for k in _forecast_planet_tracks.size():
		fan_out.append((_forecast_planet_tracks[k] as PackedVector3Array).slice(0, count))
	return {"stars": stars_out, "planet_fan": fan_out}


func get_forecast_trajectories(p_horizon_days: int) -> Array:
	var ens := get_ensemble_trajectories(p_horizon_days)
	var out: Array = []
	for si in 3:
		out.append(ens["stars"][si])
	out.append(ens["planet_fan"][0] if not (ens["planet_fan"] as Array).is_empty() else PackedVector3Array())
	return out


## 返回无发动机干预时的母星自然预测轨迹（用于星图上“红线自然宿命 vs 青线变轨”对比）。
func get_natural_planet_trajectory(p_horizon_days: int) -> PackedVector3Array:
	var track := PackedVector3Array()
	var days := clampi(p_horizon_days, 0, FORECAST_MAX_DAYS)
	if days <= 0 or live == null:
		return track
	var sim := live.copy()
	for _d in days:
		for _s in STEPS_PER_DAY:
			_advance(sim, false, true, false)
			if not sim.catastrophe.is_empty():
				break
		track.append(sim.pos[PLANET_INDEX])
		if not sim.catastrophe.is_empty():
			break
	return track


# ── 存档 ────────────────────────────────────────────

func get_state() -> Dictionary:
	var bodies: Array = []
	for index in 4:
		bodies.append({
			"p": _vec_to_array(live.pos[index]),
			"v": _vec_to_array(live.vel[index]),
			"m": live.masses[index],
			"r": live.radii[index],
			"c": [live.colors[index].r, live.colors[index].g, live.colors[index].b],
			"n": live.names[index],
			"a": live.alive[index],
		})
	var waves_out: Array = []
	for w in live.nova_waves:
		waves_out.append({
			"kind": str(w["kind"]),
			"origin": _vec_to_array(w["origin"] as Vector3),
			"birth_day": float(w["birth_day"]),
			"speed": float(w["speed"]),
			"peak_flux": float(w["peak_flux"]),
			"peak_rad": float(w["peak_rad"]),
			"duration": float(w["duration"]),
			"label": str(w["label"]),
		})
	return {
		"version": STATE_VERSION,
		"seed": str(universe_seed),
		"star_system_seed": str(star_system_seed),
		"star_system_index": star_system_index,
		"system_start_step": system_start_step,
		"candidate": candidate,
		"chaos_start_day": chaos_start_day,
		"step": live.step,
		"phase": live.phase,
		"temperature": live.temperature,
		"catastrophe": live.catastrophe,
		"catastrophe_star": live.catastrophe_star,
		"bodies": bodies,
		"nova_waves": waves_out,
		"star_clash_cooldown": live.star_clash_cooldown,
		"merger_count": live.merger_count,
		"flare_count": live.flare_count,
		"engine_mode": engine_mode,
		"engine_accel": engine_accel,
		"mirror_mode": mirror_mode,
		"mirror_strength": mirror_strength,
		"shield_strength": shield_strength,
		"obs_noise_scale": obs_noise_scale,
		"archive_obs_bonus": archive_obs_bonus,
		"forecast_focus": forecast_focus,
		"single_star_stable_days": single_star_stable_days,
		"single_star_victory_ready": single_star_victory_ready,
		"obs_stage": obs_stage,
		"discovered_stars": discovered_stars.duplicate(),
		"last_obs_day": last_obs_day,
		"active_telescopes": active_telescopes,
		"parallax_baseline_km": parallax_baseline_km,
		"obs_compute_acc": obs_compute_acc,
	}


func load_state(p_state: Dictionary) -> bool:
	if not validate_state(p_state):
		return false
	configure_system(
		int(str(p_state["seed"])),
		int(str(p_state.get("star_system_seed", p_state["seed"]))),
		int(p_state.get("star_system_index", 1)),
		int(p_state["candidate"]),
		float(p_state["chaos_start_day"]),
		int(p_state.get("system_start_step", 0))
	)
	live.step = int(p_state["step"])
	live.phase = str(p_state["phase"])
	live.temperature = float(p_state["temperature"])
	live.catastrophe = str(p_state["catastrophe"])
	live.catastrophe_star = str(p_state.get("catastrophe_star", ""))
	live.star_clash_cooldown = float(p_state.get("star_clash_cooldown", 0.0))
	live.merger_count = int(p_state.get("merger_count", 0))
	live.flare_count = int(p_state.get("flare_count", 0))
	for index in 4:
		var body: Dictionary = p_state["bodies"][index]
		live.pos[index] = _array_to_vec(body["p"])
		live.vel[index] = _array_to_vec(body["v"])
		live.masses[index] = float(body["m"])
		live.radii[index] = float(body["r"])
		var col_arr: Array = body["c"]
		live.colors[index] = Color(float(col_arr[0]), float(col_arr[1]), float(col_arr[2]))
		live.names[index] = str(body["n"])
		live.alive[index] = bool(body["a"])
	live.nova_waves.clear()
	for w in p_state.get("nova_waves", []):
		live.nova_waves.append({
			"kind": str(w["kind"]),
			"origin": _array_to_vec(w["origin"]),
			"birth_day": float(w["birth_day"]),
			"speed": float(w["speed"]),
			"peak_flux": float(w["peak_flux"]),
			"peak_rad": float(w["peak_rad"]),
			"duration": float(w["duration"]),
			"label": str(w["label"]),
		})
	engine_mode = str(p_state["engine_mode"])
	engine_accel = float(p_state["engine_accel"])
	mirror_mode = str(p_state.get("mirror_mode", "off"))
	mirror_strength = float(p_state.get("mirror_strength", 0.0))
	shield_strength = float(p_state.get("shield_strength", 0.0))
	obs_noise_scale = float(p_state.get("obs_noise_scale", 1.0))
	archive_obs_bonus = float(p_state.get("archive_obs_bonus", 0.0))
	forecast_focus = str(p_state.get("forecast_focus", "balanced"))
	single_star_stable_days = float(p_state.get("single_star_stable_days", 0.0))
	single_star_victory_ready = bool(p_state.get("single_star_victory_ready", false))
	obs_stage = int(p_state.get("obs_stage", 0))
	var ds: Array = p_state.get("discovered_stars", [true, false, false])
	discovered_stars = [bool(ds[0]) if ds.size() > 0 else true, bool(ds[1]) if ds.size() > 1 else false, bool(ds[2]) if ds.size() > 2 else false]
	last_obs_day = float(p_state.get("last_obs_day", -1.0))
	active_telescopes = int(p_state.get("active_telescopes", 0))
	parallax_baseline_km = float(p_state.get("parallax_baseline_km", 0.0))
	obs_compute_acc = float(p_state.get("obs_compute_acc", 0.0))
	invalidate_forecast()
	if obs_stage >= 1:
		extend_forecast(STEPS_PER_DAY * 36)
		_capture_observed_snapshot()
	return true


static func validate_state(p_state) -> bool:
	if not p_state is Dictionary:
		return false
	var state: Dictionary = p_state
	if int(state.get("version", 0)) != STATE_VERSION:
		return false
	for key in ["seed", "candidate", "chaos_start_day", "step", "phase", "temperature", "catastrophe", "bodies", "engine_mode", "engine_accel"]:
		if not state.has(key):
			return false
	if state["phase"] not in [PHASE_STABLE, PHASE_CHAOTIC]:
		return false
	if not state["bodies"] is Array or (state["bodies"] as Array).size() != 4:
		return false
	return str(state["engine_mode"]) in ENGINE_MODES


static func _vec_to_array(p_vec: Vector3) -> Array:
	return [p_vec.x, p_vec.y, p_vec.z]


static func _array_to_vec(p_value) -> Vector3:
	var values: Array = p_value
	return Vector3(float(values[0]), float(values[1]), float(values[2]))
