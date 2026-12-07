class_name SkyModel
extends RefCounted
## 天空模型：恒纪元解析星历 → 确定性 N 体乱纪元；全球气候、天象分类、滚动预报与行星推力。
## 没有随机微扰：同一宇宙种子与候选号的轨迹完全可复现，预报缓冲就是真实未来。

const KeplerEphemerisScript = preload("res://scripts/sim/kepler_ephemeris.gd")

const STATE_VERSION := 1
const PHASE_STABLE := "STABLE"
const PHASE_CHAOTIC := "CHAOTIC"
const G := 1.0
const PHYS_DT := 0.05
const STEPS_PER_DAY := 20
const STAR_SOFTENING_SQ := 400.0
const EJECT_DISTANCE := 6000.0
const GUARANTEE_DAYS := 8000
const MAX_CANDIDATES := 24
const ROUGH_CHECK_DAYS := 2000
const MIN_ROUGH_FRACTION := 0.2
const FORECAST_MAX_DAYS := 400
const THERMAL_TAU := 4.0
const SPIN_DEG_PER_DAY := 15.0
const COMFORT_MIN := 5.0
const COMFORT_MAX := 35.0
const RADIATION_SAFE := 2.5
const PLANET_INDEX := 3
const ENGINE_ACCEL_PER_UNIT := 0.0048
const ENGINE_MODES: Array[String] = ["off", "prograde", "retrograde", "radial_evade", "stabilize", "escape"]
const CATASTROPHE_COLLISION := "collision"
const CATASTROPHE_EJECTION := "ejection"


class SkyState:
	var step: int = 0
	var phase: String = "STABLE"
	var pos := PackedVector3Array()
	var vel := PackedVector3Array()
	var temperature: float = 18.0
	var catastrophe: String = ""

	func _init() -> void:
		pos.resize(4)
		vel.resize(4)

	func copy() -> SkyState:
		var other := SkyState.new()
		other.step = step
		other.phase = phase
		other.pos = pos.duplicate()
		other.vel = vel.duplicate()
		other.temperature = temperature
		other.catastrophe = catastrophe
		return other


var ephemeris: KeplerEphemeris
var universe_seed: int = 0
var candidate: int = 0
var chaos_start_day: float = 0.0
var masses := PackedFloat64Array()
var radii := PackedFloat64Array()
var luminosities := PackedFloat64Array()
var colors: Array[Color] = []
var semi_major: float = 300.0
var flux_reference: float = 1.0
var radiation_reference: float = 1.0
var live: SkyState
var engine_mode: String = "off"
var engine_accel: float = 0.0

var _transition_step: int = 0
var _thermal_alpha: float = 1.0 - exp(-PHYS_DT / THERMAL_TAU)
var _shadow: SkyState
var _forecast_day := PackedInt32Array()
var _forecast_temp := PackedFloat32Array()
var _forecast_rad := PackedFloat32Array()
var _forecast_min_dist := PackedFloat32Array()
var _forecast_chaotic := PackedByteArray()
var _forecast_pos := PackedVector3Array()
var _forecast_catastrophe_day: int = -1
var _forecast_catastrophe: String = ""


# ── 创建与验证 ──────────────────────────────────────

## 选择并验证候选星历；p_progress(fraction: float) 可选，用于界面进度条（可在线程中调用）。
func create(p_seed: int, p_chaos_start_day: float, p_progress: Callable = Callable()) -> Dictionary:
	var best_candidate := 0
	var best_survival := -1
	var best_rough := 0.0
	for index in MAX_CANDIDATES:
		configure(p_seed, index, p_chaos_start_day)
		var report := _validate_current(func(fraction: float) -> void:
			if p_progress.is_valid():
				p_progress.call((float(index) + fraction) / float(MAX_CANDIDATES))
		)
		var survived: int = report["survived_days"]
		if survived >= GUARANTEE_DAYS and float(report["rough_fraction"]) >= MIN_ROUGH_FRACTION:
			if p_progress.is_valid():
				p_progress.call(1.0)
			return {"ok": true, "candidate": index, "survived_days": survived, "rough_fraction": report["rough_fraction"]}
		if survived > best_survival:
			best_survival = survived
			best_candidate = index
			best_rough = float(report["rough_fraction"])
	configure(p_seed, best_candidate, p_chaos_start_day)
	push_warning("SkyModel: no candidate met the guarantee; using candidate %d (%d days)" % [best_candidate, best_survival])
	return {"ok": false, "candidate": best_candidate, "survived_days": best_survival, "rough_fraction": best_rough}


## 直接按种子与候选号构建（加载存档或测试时使用），不做验证。
func configure(p_seed: int, p_candidate: int, p_chaos_start_day: float) -> void:
	universe_seed = p_seed
	candidate = p_candidate
	chaos_start_day = maxf(0.0, roundf(p_chaos_start_day))
	ephemeris = KeplerEphemerisScript.new()
	ephemeris.create(p_seed, p_candidate, chaos_start_day)
	_load_static_properties()
	engine_mode = "off"
	engine_accel = 0.0
	live = _initial_state()
	invalidate_forecast()


func _load_static_properties() -> void:
	masses = ephemeris.get_body_masses()
	radii = ephemeris.get_body_radii()
	colors = ephemeris.get_body_colors()
	luminosities = PackedFloat64Array()
	for index in 4:
		luminosities.append(0.0 if index == PLANET_INDEX else pow(masses[index] / 1000.0, 3.0))
	semi_major = ephemeris.get_semi_major_axis()
	var e := ephemeris.get_eccentricity()
	flux_reference = luminosities[0] / sqrt(1.0 - e * e)
	radiation_reference = luminosities[0]
	_transition_step = int(roundf(chaos_start_day)) * STEPS_PER_DAY


func _initial_state() -> SkyState:
	var state := SkyState.new()
	state.step = 0
	if _transition_step <= 0:
		_enter_chaos(state)
	else:
		state.phase = PHASE_STABLE
		ephemeris.fill_state(0.0, state.pos, state.vel)
	state.temperature = equilibrium_temperature(compute_flux(state.pos))
	return state


func _validate_current(p_progress: Callable) -> Dictionary:
	var state := SkyState.new()
	state.step = _transition_step
	_enter_chaos(state)
	state.temperature = equilibrium_temperature(compute_flux(state.pos))
	var rough_days := 0
	var survived := 0
	for day in GUARANTEE_DAYS:
		for _s in STEPS_PER_DAY:
			_advance(state, false)
			if not state.catastrophe.is_empty():
				break
		if not state.catastrophe.is_empty():
			break
		survived = day + 1
		if day < ROUGH_CHECK_DAYS:
			var rad := compute_radiation(state.pos)
			if state.temperature < COMFORT_MIN or state.temperature > COMFORT_MAX or rad > RADIATION_SAFE:
				rough_days += 1
		if day % 500 == 0 and p_progress.is_valid():
			p_progress.call(float(day) / float(GUARANTEE_DAYS))
	return {"survived_days": survived, "rough_fraction": float(rough_days) / float(ROUGH_CHECK_DAYS)}


func _enter_chaos(p_state: SkyState) -> void:
	ephemeris.fill_state(chaos_start_day, p_state.pos, p_state.vel)
	var total := 0.0
	var momentum := Vector3.ZERO
	for index in 4:
		total += masses[index]
		momentum += p_state.vel[index] * masses[index]
	var drift := momentum / total
	for index in 4:
		p_state.vel[index] -= drift
	p_state.phase = PHASE_CHAOTIC


# ── 推进 ────────────────────────────────────────────

## 推进一个物理步（PHYS_DT）。同时维护预报缓冲。
func step() -> void:
	if live.catastrophe.is_empty():
		_advance(live, true)
	if live.step % STEPS_PER_DAY == 0:
		_drop_past_forecast()
	extend_forecast(STEPS_PER_DAY * 4)


func _advance(p_state: SkyState, p_use_engine: bool) -> void:
	var next_step := p_state.step + 1
	if p_state.phase == PHASE_STABLE:
		if next_step >= _transition_step:
			_enter_chaos(p_state)
		else:
			ephemeris.fill_state(float(next_step) * PHYS_DT, p_state.pos, p_state.vel)
	else:
		var thrust := Vector3.ZERO
		if p_use_engine and engine_mode != "off" and engine_accel > 0.0:
			thrust = steering_direction(engine_mode, p_state.pos, p_state.vel) * engine_accel
		_rk4(p_state, thrust)
		_check_catastrophe(p_state)
	p_state.step = next_step
	var t_eq := equilibrium_temperature(compute_flux(p_state.pos))
	p_state.temperature += (t_eq - p_state.temperature) * _thermal_alpha


func _rk4(p_state: SkyState, p_thrust: Vector3) -> void:
	var dt := PHYS_DT
	var pos := p_state.pos
	var vel := p_state.vel
	var p2 := PackedVector3Array()
	var v2 := PackedVector3Array()
	var p3 := PackedVector3Array()
	var v3 := PackedVector3Array()
	var p4 := PackedVector3Array()
	var v4 := PackedVector3Array()
	p2.resize(4)
	v2.resize(4)
	p3.resize(4)
	v3.resize(4)
	p4.resize(4)
	v4.resize(4)
	var a1 := _accelerations(pos, p_thrust)
	for i in 4:
		p2[i] = pos[i] + vel[i] * (dt * 0.5)
		v2[i] = vel[i] + a1[i] * (dt * 0.5)
	var a2 := _accelerations(p2, p_thrust)
	for i in 4:
		p3[i] = pos[i] + v2[i] * (dt * 0.5)
		v3[i] = vel[i] + a2[i] * (dt * 0.5)
	var a3 := _accelerations(p3, p_thrust)
	for i in 4:
		p4[i] = pos[i] + v3[i] * dt
		v4[i] = vel[i] + a3[i] * dt
	var a4 := _accelerations(p4, p_thrust)
	for i in 4:
		pos[i] += (vel[i] + 2.0 * v2[i] + 2.0 * v3[i] + v4[i]) * (dt / 6.0)
		vel[i] += (a1[i] + 2.0 * a2[i] + 2.0 * a3[i] + a4[i]) * (dt / 6.0)
	p_state.pos = pos
	p_state.vel = vel


func _accelerations(p_pos: PackedVector3Array, p_thrust: Vector3) -> PackedVector3Array:
	var acc := PackedVector3Array()
	acc.resize(4)
	for i in 4:
		for j in range(i + 1, 4):
			var r: Vector3 = p_pos[j] - p_pos[i]
			var d2 := r.length_squared()
			if i != PLANET_INDEX and j != PLANET_INDEX:
				d2 += STAR_SOFTENING_SQ
			d2 = maxf(d2, 1e-6)
			var inv := G / (d2 * sqrt(d2))
			acc[i] += r * (masses[j] * inv)
			acc[j] -= r * (masses[i] * inv)
	acc[PLANET_INDEX] += p_thrust
	return acc


func _check_catastrophe(p_state: SkyState) -> void:
	var planet: Vector3 = p_state.pos[PLANET_INDEX]
	var nearest := INF
	for index in 3:
		var distance := planet.distance_to(p_state.pos[index])
		if distance < radii[index] + radii[PLANET_INDEX]:
			p_state.catastrophe = CATASTROPHE_COLLISION
			return
		nearest = minf(nearest, distance)
	if nearest > EJECT_DISTANCE:
		p_state.catastrophe = CATASTROPHE_EJECTION


# ── 气候 ────────────────────────────────────────────

func compute_flux(p_pos: PackedVector3Array) -> float:
	var flux := 0.0
	for index in 3:
		var distance := maxf(1.0, p_pos[PLANET_INDEX].distance_to(p_pos[index]))
		flux += luminosities[index] * pow(semi_major / distance, 2.0)
	return flux / flux_reference


func compute_radiation(p_pos: PackedVector3Array) -> float:
	var radiation := 0.0
	for index in 3:
		var distance := maxf(1.0, p_pos[PLANET_INDEX].distance_to(p_pos[index]))
		radiation += luminosities[index] * pow(semi_major / distance, 2.5)
	return radiation / radiation_reference


static func equilibrium_temperature(p_flux: float) -> float:
	return 291.15 * pow(maxf(p_flux, 0.0), 0.25) - 273.15


## §6 统一严酷度。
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
	var radiation := compute_radiation(live.pos)
	var flux := compute_flux(live.pos)
	var result := severity_of(live.temperature, radiation)
	result["temperature"] = live.temperature
	result["radiation"] = radiation
	result["flux"] = flux
	result["light"] = clampf(flux, 0.0, 2.0)
	return result


# ── 天象 ────────────────────────────────────────────

func get_day() -> float:
	return float(live.step) * PHYS_DT


func get_phase() -> String:
	return live.phase


func is_chaotic() -> bool:
	return live.phase == PHASE_CHAOTIC


func get_catastrophe() -> String:
	return live.catastrophe


func get_rotation_deg() -> float:
	return fposmod(get_day() * SPIN_DEG_PER_DAY, 360.0)


func get_days_until_chaos() -> float:
	return maxf(0.0, chaos_start_day - get_day())


## 每颗恒星对行星的辐照（相对开局参考）与视直径（弧度）。
func get_star_views() -> Array:
	var views: Array = []
	for index in 3:
		var distance := maxf(1.0, live.pos[PLANET_INDEX].distance_to(live.pos[index]))
		views.append({
			"index": index,
			"name": KeplerEphemerisScript.BODY_NAMES[index],
			"color": colors[index],
			"distance": distance,
			"flux": luminosities[index] * pow(semi_major / distance, 2.0) / flux_reference,
			"angular_size": 2.0 * atan(radii[index] / distance),
		})
	return views


## 天象名称：恒纪元（含季节）/ 乱纪元（按主导严酷度）/ 浩劫，以及飞星、三日凌空、三日连珠等奇观。
func get_phenomenon() -> Dictionary:
	var climate := get_climate()
	var stars := get_star_views()
	var title := ""
	if climate["severity"] > 1.0:
		title = "浩劫"
	elif live.phase == PHASE_STABLE:
		title = "恒纪元"
		if live.temperature < 12.0:
			title += "·寒季"
		elif live.temperature > 28.0:
			title += "·炎季"
	elif climate["severity"] <= 0.0:
		title = "短暂恒纪元"
	else:
		title = {"heat": "乱纪元·酷热", "cold": "乱纪元·严寒", "radiation": "乱纪元·辐射风暴"}.get(climate["dominant"], "乱纪元")
	var marvels: Array[String] = []
	var main_size: float = stars[0]["angular_size"]
	for index in [1, 2]:
		if float(stars[index]["angular_size"]) > main_size:
			marvels.append("飞星")
			break
	var bright := 0
	for star in stars:
		if float(star["flux"]) > 0.3:
			bright += 1
	if bright == 3:
		marvels.append("三日凌空")
	if _is_syzygy():
		marvels.append("三日连珠")
	return {"title": title, "marvels": marvels, "climate": climate, "stars": stars}


func _is_syzygy() -> bool:
	var planet: Vector3 = live.pos[PLANET_INDEX]
	var base: Vector3 = (live.pos[0] - planet).normalized()
	for index in [1, 2]:
		var direction: Vector3 = (live.pos[index] - planet).normalized()
		var angle := base.angle_to(direction)
		if angle > deg_to_rad(8.0) and absf(angle - PI) > deg_to_rad(8.0):
			return false
	return true


func get_bodies_snapshot() -> Array:
	var result: Array = []
	for index in 4:
		result.append({
			"name": KeplerEphemerisScript.BODY_NAMES[index],
			"position": live.pos[index],
			"velocity": live.vel[index],
			"mass": masses[index],
			"radius": radii[index],
			"color": colors[index],
			"is_planet": index == PLANET_INDEX,
		})
	return result


## 行星相对恒星质心的轨道量（胜利判定与星图）。
func get_orbit_metrics() -> Dictionary:
	var planet: Vector3 = live.pos[PLANET_INDEX]
	var planet_vel: Vector3 = live.vel[PLANET_INDEX]
	var total := 0.0
	var bary_pos := Vector3.ZERO
	var bary_vel := Vector3.ZERO
	var potential := 0.0
	var nearest := INF
	var nearest_index := 0
	for index in 3:
		total += masses[index]
		bary_pos += live.pos[index] * masses[index]
		bary_vel += live.vel[index] * masses[index]
		var distance := maxf(1.0, planet.distance_to(live.pos[index]))
		potential -= G * masses[index] / distance
		if distance < nearest:
			nearest = distance
			nearest_index = index
	bary_pos /= total
	bary_vel /= total
	var speed := (planet_vel - bary_vel).length()
	return {
		"barycenter_distance": planet.distance_to(bary_pos),
		"specific_energy": 0.5 * speed * speed + potential,
		"nearest_star_distance": nearest,
		"nearest_star_index": nearest_index,
	}


# ── 行星推进 ────────────────────────────────────────

func set_engine(p_mode: String, p_engine_units: float) -> void:
	var mode := p_mode if p_mode in ENGINE_MODES else "off"
	var accel := maxf(0.0, p_engine_units) * ENGINE_ACCEL_PER_UNIT
	if mode == engine_mode and is_equal_approx(accel, engine_accel):
		return
	engine_mode = mode
	engine_accel = accel
	invalidate_forecast()


## 推力方向。"stabilize" 把行星引向主导恒星的宜居距离圆轨道；"escape" 沿质心系运动方向加速。
func steering_direction(p_mode: String, p_pos: PackedVector3Array, p_vel: PackedVector3Array) -> Vector3:
	var planet: Vector3 = p_pos[PLANET_INDEX]
	var planet_vel: Vector3 = p_vel[PLANET_INDEX]
	var total := 0.0
	var bary_vel := Vector3.ZERO
	var nearest := INF
	var nearest_index := 0
	var dominant_index := 0
	var dominant_pull := -1.0
	for index in 3:
		total += masses[index]
		bary_vel += p_vel[index] * masses[index]
		var distance := maxf(1.0, planet.distance_to(p_pos[index]))
		if distance < nearest:
			nearest = distance
			nearest_index = index
		var pull := masses[index] / (distance * distance)
		if pull > dominant_pull:
			dominant_pull = pull
			dominant_index = index
	bary_vel /= total
	var away: Vector3 = (planet - p_pos[nearest_index]).normalized()
	var rel_vel: Vector3 = planet_vel - p_vel[dominant_index]
	var prograde := rel_vel.normalized() if rel_vel.length_squared() > 1e-8 else Vector3.RIGHT
	match p_mode:
		"prograde":
			return prograde
		"retrograde":
			return -prograde
		"radial_evade":
			return away
		"escape":
			var bary_rel := planet_vel - bary_vel
			if bary_rel.length_squared() < 1e-8:
				return away
			return (bary_rel.normalized() * 0.85 + away * 0.15).normalized()
		"stabilize":
			if nearest < radii[nearest_index] * 4.0 + 40.0:
				return (away * 0.75 + prograde * 0.25).normalized()
			var star_pos: Vector3 = p_pos[dominant_index]
			var target := semi_major * sqrt(luminosities[dominant_index] / flux_reference)
			var r_vec := planet - star_pos
			var r_len := maxf(1.0, r_vec.length())
			var r_hat := r_vec / r_len
			var normal := r_hat.cross(rel_vel)
			if normal.length_squared() < 1e-8:
				normal = Vector3.UP
			var tangent := normal.normalized().cross(r_hat).normalized()
			var v_circ := sqrt(G * masses[dominant_index] / r_len)
			var desired := tangent * v_circ - r_hat * clampf((r_len - target) * 0.01, -0.8, 0.8)
			var correction := desired - rel_vel
			if correction.length_squared() < 1e-6:
				return Vector3.ZERO
			return correction.normalized()
	return Vector3.ZERO


# ── 预报缓冲 ────────────────────────────────────────

func invalidate_forecast() -> void:
	if live == null:
		return
	_shadow = live.copy()
	_forecast_day = PackedInt32Array()
	_forecast_temp = PackedFloat32Array()
	_forecast_rad = PackedFloat32Array()
	_forecast_min_dist = PackedFloat32Array()
	_forecast_chaotic = PackedByteArray()
	_forecast_pos = PackedVector3Array()
	_forecast_catastrophe_day = -1
	_forecast_catastrophe = ""


## 让影子状态继续向前推进，最多 p_budget_steps 步。
func extend_forecast(p_budget_steps: int) -> void:
	var target_step := live.step + FORECAST_MAX_DAYS * STEPS_PER_DAY
	var budget := p_budget_steps
	while budget > 0 and _shadow.step < target_step and _shadow.catastrophe.is_empty():
		_advance(_shadow, true)
		budget -= 1
		if _shadow.step % STEPS_PER_DAY == 0:
			_forecast_day.append(_shadow.step / STEPS_PER_DAY)
			_forecast_temp.append(_shadow.temperature)
			_forecast_rad.append(compute_radiation(_shadow.pos))
			var nearest := INF
			for index in 3:
				nearest = minf(nearest, _shadow.pos[PLANET_INDEX].distance_to(_shadow.pos[index]))
			_forecast_min_dist.append(nearest)
			_forecast_chaotic.append(1 if _shadow.phase == PHASE_CHAOTIC else 0)
			for index in 4:
				_forecast_pos.append(_shadow.pos[index])
		if not _shadow.catastrophe.is_empty():
			_forecast_catastrophe = _shadow.catastrophe
			_forecast_catastrophe_day = int(ceil(float(_shadow.step) / STEPS_PER_DAY))


func fill_forecast_now() -> void:
	extend_forecast(FORECAST_MAX_DAYS * STEPS_PER_DAY + STEPS_PER_DAY)


func _drop_past_forecast() -> void:
	var today := live.step / STEPS_PER_DAY
	var drop := 0
	while drop < _forecast_day.size() and _forecast_day[drop] <= today:
		drop += 1
	if drop == 0:
		return
	_forecast_day = _forecast_day.slice(drop)
	_forecast_temp = _forecast_temp.slice(drop)
	_forecast_rad = _forecast_rad.slice(drop)
	_forecast_min_dist = _forecast_min_dist.slice(drop)
	_forecast_chaotic = _forecast_chaotic.slice(drop)
	_forecast_pos = _forecast_pos.slice(drop * 4)


## 返回从明天起至多 p_horizon_days 天的预报（调用方已按科技截断长度）。
func get_forecast(p_horizon_days: int) -> Dictionary:
	var count := mini(maxi(0, p_horizon_days), _forecast_day.size())
	var days: Array[int] = []
	var temps: Array[float] = []
	var rads: Array[float] = []
	var severities: Array[float] = []
	var chaotic: Array[bool] = []
	for index in count:
		days.append(_forecast_day[index])
		temps.append(_forecast_temp[index])
		rads.append(_forecast_rad[index])
		severities.append(float(severity_of(_forecast_temp[index], _forecast_rad[index])["severity"]))
		chaotic.append(_forecast_chaotic[index] == 1)
	var catastrophe_day := -1
	if _forecast_catastrophe_day >= 0 and _forecast_catastrophe_day <= int(get_day()) + p_horizon_days:
		catastrophe_day = _forecast_catastrophe_day
	return {
		"horizon": p_horizon_days,
		"days": days,
		"temperatures": temps,
		"radiations": rads,
		"severities": severities,
		"chaotic": chaotic,
		"available": count,
		"catastrophe": _forecast_catastrophe if catastrophe_day >= 0 else "",
		"catastrophe_day": catastrophe_day,
	}


## 预报范围内的天体轨迹（星图使用）。返回 4 条 PackedVector3Array。
func get_forecast_trajectories(p_horizon_days: int) -> Array:
	var count := mini(maxi(0, p_horizon_days), _forecast_day.size())
	var tracks: Array = []
	for body in 4:
		var track := PackedVector3Array()
		for index in count:
			track.append(_forecast_pos[index * 4 + body])
		tracks.append(track)
	return tracks


# ── 存档 ────────────────────────────────────────────

func get_state() -> Dictionary:
	var bodies: Array = []
	for index in 4:
		bodies.append({"p": _vec_to_array(live.pos[index]), "v": _vec_to_array(live.vel[index])})
	return {
		"version": STATE_VERSION,
		"seed": str(universe_seed),
		"candidate": candidate,
		"chaos_start_day": chaos_start_day,
		"step": live.step,
		"phase": live.phase,
		"temperature": live.temperature,
		"catastrophe": live.catastrophe,
		"bodies": bodies,
		"engine_mode": engine_mode,
		"engine_accel": engine_accel,
	}


func load_state(p_state: Dictionary) -> bool:
	if not validate_state(p_state):
		return false
	configure(int(str(p_state["seed"])), int(p_state["candidate"]), float(p_state["chaos_start_day"]))
	live.step = int(p_state["step"])
	live.phase = str(p_state["phase"])
	live.temperature = float(p_state["temperature"])
	live.catastrophe = str(p_state["catastrophe"])
	for index in 4:
		var body: Dictionary = p_state["bodies"][index]
		live.pos[index] = _array_to_vec(body["p"])
		live.vel[index] = _array_to_vec(body["v"])
	engine_mode = str(p_state["engine_mode"])
	engine_accel = float(p_state["engine_accel"])
	invalidate_forecast()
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
