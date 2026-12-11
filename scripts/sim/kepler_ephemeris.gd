class_name KeplerEphemeris
extends RefCounted
## v4 恒纪元保护期星历（解析解）：公转周期 400 天，偏心率 0.19~0.23 形成有痛感的四季，
## 初始相位落在温和春季；两颗外星沿近圆/微偏心轨道平滑逼近，到达保护期末无缝切入纯四体牛顿运动。

const VERSION := 3
const G := 1.0
const YEAR_DAYS := 400.0
const BODY_NAMES: Array[String] = ["羲和", "望舒", "烛龙", "母星"]
const PLANET_RADIUS := 3.0

var params: Dictionary = {}


func create(p_seed: int, p_candidate: int, p_transition_day: float) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = hash([p_seed, p_candidate, "kepler_v4"])
	var main_mass := rng.randf_range(900.0, 1100.0)
	var semi_major := pow(G * main_mass * pow(YEAR_DAYS / TAU, 2.0), 1.0 / 3.0)
	var b_sign := 1.0 if rng.randf() >= 0.35 else -1.0
	var c_sign := -1.0 if rng.randf() >= 0.35 else 1.0
	params = {
		"version": VERSION,
		"transition_day": maxf(0.0, p_transition_day),
		"main_mass": main_mass,
		"main_radius": rng.randf_range(19.0, 24.0),
		"main_color": Color(1.0, rng.randf_range(0.78, 0.88), 0.46),
		"planet_a": semi_major,
		"planet_e": rng.randf_range(0.18, 0.22),
		# 初始平近点角固定在温和期（向远日点寒季过渡），保证开局宜居并在 Day 130~210 迎来首次寒季
		"planet_m0": rng.randf_range(0.32 * PI, 0.56 * PI),
		"planet_omega": rng.randf_range(0.0, TAU),
		"outer": [
			{
				"mass": rng.randf_range(720.0, 1020.0),
				"radius": rng.randf_range(17.0, 22.0),
				"color": Color(0.52, rng.randf_range(0.74, 0.88), 1.0),
				"r0": semi_major * rng.randf_range(8.5, 10.5),
				"r1": semi_major * rng.randf_range(2.65, 3.65),
				"theta0": rng.randf_range(0.0, TAU),
				"sign": b_sign,
				"v_scale": rng.randf_range(0.68, 0.94),
				"inclination": rng.randf_range(-0.18, 0.18),
			},
			{
				"mass": rng.randf_range(580.0, 920.0),
				"radius": rng.randf_range(15.0, 20.0),
				"color": Color(1.0, rng.randf_range(0.42, 0.54), rng.randf_range(0.34, 0.46)),
				"r0": semi_major * rng.randf_range(11.5, 13.8),
				"r1": semi_major * rng.randf_range(4.15, 5.45),
				"theta0": rng.randf_range(0.0, TAU),
				"sign": c_sign,
				"v_scale": rng.randf_range(0.62, 0.92),
				"inclination": rng.randf_range(-0.24, 0.24),
			},
		],
	}


func get_state() -> Dictionary:
	var state := params.duplicate(true)
	state["main_color"] = _color_to_array(params["main_color"])
	for body in state["outer"]:
		body["color"] = _color_to_array(body["color"])
	return state


func load_state(p_state: Dictionary) -> bool:
	if not validate_state(p_state):
		return false
	params = p_state.duplicate(true)
	params["main_color"] = _array_to_color(p_state["main_color"])
	for body in params["outer"]:
		body["color"] = _array_to_color(body["color"])
	return true


static func validate_state(p_state: Dictionary) -> bool:
	if int(p_state.get("version", 0)) != VERSION:
		return false
	for key in ["transition_day", "main_mass", "main_radius", "main_color", "planet_a", "planet_e", "planet_m0", "planet_omega", "outer"]:
		if not p_state.has(key):
			return false
	if not p_state["outer"] is Array or (p_state["outer"] as Array).size() != 2:
		return false
	for body in p_state["outer"]:
		if not body is Dictionary:
			return false
		for key in ["mass", "radius", "color", "r0", "r1", "theta0", "sign", "v_scale", "inclination"]:
			if not (body as Dictionary).has(key):
				return false
	return float(p_state["main_mass"]) > 0.0 and float(p_state["planet_a"]) > 0.0


func get_transition_day() -> float:
	return float(params["transition_day"])


func get_semi_major_axis() -> float:
	return float(params["planet_a"])


func get_eccentricity() -> float:
	return float(params["planet_e"])


## 返回 4 个天体（0 主星、1 伴星、2 游星、3 行星）在指定日的位置、速度和外观。
func snapshot_at(p_day: float) -> Array:
	var result: Array = []
	result.append({
		"name": BODY_NAMES[0],
		"mass": float(params["main_mass"]),
		"radius": float(params["main_radius"]),
		"color": params["main_color"],
		"position": Vector3.ZERO,
		"velocity": Vector3.ZERO,
		"is_planet": false,
		"alive": true,
	})
	for index in 2:
		result.append(_outer_at(index, p_day))
	var planet := planet_state_at(p_day)
	result.append({
		"name": BODY_NAMES[3],
		"mass": 1.0,
		"radius": PLANET_RADIUS,
		"color": Color(0.36, 0.58, 1.0),
		"position": planet[0],
		"velocity": planet[1],
		"is_planet": true,
		"alive": true,
	})
	return result


## 不分配字典的快速求值：写入 4 个天体的位置与速度（顺序同 snapshot_at）。
func fill_state(p_day: float, r_pos: PackedVector3Array, r_vel: PackedVector3Array) -> void:
	r_pos[0] = Vector3.ZERO
	r_vel[0] = Vector3.ZERO
	for index in 2:
		var body := _outer_at(index, p_day)
		r_pos[index + 1] = body["position"]
		r_vel[index + 1] = body["velocity"]
	var planet := planet_state_at(p_day)
	r_pos[3] = planet[0]
	r_vel[3] = planet[1]


func get_body_masses() -> PackedFloat64Array:
	return PackedFloat64Array([float(params["main_mass"]), float(params["outer"][0]["mass"]), float(params["outer"][1]["mass"]), 1.0])


func get_body_radii() -> PackedFloat64Array:
	return PackedFloat64Array([float(params["main_radius"]), float(params["outer"][0]["radius"]), float(params["outer"][1]["radius"]), PLANET_RADIUS])


func get_body_colors() -> Array[Color]:
	return [params["main_color"], params["outer"][0]["color"], params["outer"][1]["color"], Color(0.36, 0.58, 1.0)]


func planet_state_at(p_day: float) -> Array:
	var mu := G * float(params["main_mass"])
	var a := float(params["planet_a"])
	var e := float(params["planet_e"])
	var n := sqrt(mu / (a * a * a))
	var mean_anomaly := fposmod(float(params["planet_m0"]) + n * p_day, TAU)
	var ecc_anomaly := mean_anomaly if e < 0.8 else PI
	for _i in 12:
		var delta := (ecc_anomaly - e * sin(ecc_anomaly) - mean_anomaly) / (1.0 - e * cos(ecc_anomaly))
		ecc_anomaly -= delta
		if absf(delta) < 1e-12:
			break
	var cos_e := cos(ecc_anomaly)
	var sin_e := sin(ecc_anomaly)
	var root := sqrt(1.0 - e * e)
	var e_dot := n / (1.0 - e * cos_e)
	var local_pos := Vector3(a * (cos_e - e), 0.0, a * root * sin_e)
	var local_vel := Vector3(-a * sin_e * e_dot, 0.0, a * root * cos_e * e_dot)
	var basis := Basis(Vector3.UP, float(params["planet_omega"]))
	return [basis * local_pos, basis * local_vel]


func _outer_at(p_index: int, p_day: float) -> Dictionary:
	var body: Dictionary = params["outer"][p_index]
	var main_mass := float(params["main_mass"])
	var mass := float(body["mass"])
	var r0 := float(body["r0"])
	var r1 := float(body["r1"])
	var sign := float(body["sign"])
	var v_scale := float(body.get("v_scale", 0.82))
	var mu := G * (main_mass + mass)
	var w0 := sqrt(mu / (r0 * r0 * r0))
	var w1 := sqrt(mu / (r1 * r1 * r1)) * v_scale
	var total := float(params["transition_day"])
	var radius := r1
	var radial_speed := 0.0
	var theta := float(body["theta0"])
	var theta_dot := sign * w1
	if total > 0.0 and p_day < total:
		var u := clampf(p_day / total, 0.0, 1.0)
		radius = r0 + (r1 - r0) * (3.0 * u * u - 2.0 * u * u * u)
		radial_speed = (r1 - r0) * (6.0 * u - 6.0 * u * u) / total
		theta += sign * (w1 * p_day + (w0 - w1) * total * (1.0 - pow(1.0 - u, 2.0)) * 0.5)
		theta_dot = sign * (w1 + (w0 - w1) * (1.0 - u))
	else:
		theta += sign * (w1 * p_day + (w0 - w1) * total * 0.5)
	var radial := Vector3(cos(theta), 0.0, sin(theta))
	var tangential := Vector3(-sin(theta), 0.0, cos(theta))
	var tilt := Basis(Vector3.RIGHT, float(body["inclination"]))
	return {
		"name": BODY_NAMES[p_index + 1],
		"mass": mass,
		"radius": float(body["radius"]),
		"color": body["color"],
		"position": tilt * (radial * radius),
		"velocity": tilt * (radial * radial_speed + tangential * radius * theta_dot),
		"is_planet": false,
		"alive": true,
	}


static func _color_to_array(p_color: Color) -> Array:
	return [p_color.r, p_color.g, p_color.b]


static func _array_to_color(p_value) -> Color:
	if p_value is Color:
		return p_value
	var values: Array = p_value
	return Color(float(values[0]), float(values[1]), float(values[2]))
