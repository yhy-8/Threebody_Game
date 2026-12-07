class_name KeplerEphemeris
extends RefCounted
## 恒纪元规定星历（解析解）：行星绕主星做开普勒偏心轨道，两颗远星沿近圆轨道缓慢靠近。
## 在转换时刻，远星的速度恰好等于圆轨道速度，交给 N 体积分后形成可存活的层级混沌。

const VERSION := 1
const G := 1.0
const YEAR_DAYS := 1000.0
const BODY_NAMES: Array[String] = ["羲和", "望舒", "烛龙", "母星"]
const PLANET_RADIUS := 3.0

var params: Dictionary = {}


func create(p_seed: int, p_candidate: int, p_transition_day: float) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = hash([p_seed, p_candidate, "kepler_v1"])
	var main_mass := rng.randf_range(900.0, 1100.0)
	var semi_major := pow(G * main_mass * pow(YEAR_DAYS / TAU, 2.0), 1.0 / 3.0)
	params = {
		"version": VERSION,
		"transition_day": maxf(0.0, p_transition_day),
		"main_mass": main_mass,
		"main_radius": rng.randf_range(25.0, 32.0),
		"main_color": Color(1.0, rng.randf_range(0.78, 0.88), 0.46),
		"planet_a": semi_major,
		"planet_e": rng.randf_range(0.13, 0.17),
		"planet_m0": rng.randf_range(0.0, TAU),
		"planet_omega": rng.randf_range(0.0, TAU),
		"outer": [
			{
				"mass": rng.randf_range(700.0, 850.0),
				"radius": rng.randf_range(20.0, 27.0),
				"color": Color(0.52, rng.randf_range(0.74, 0.86), 1.0),
				"r0": rng.randf_range(2300.0, 2500.0),
				"r1": semi_major * rng.randf_range(3.4, 3.6),
				"theta0": rng.randf_range(0.0, TAU),
				"sign": 1.0,
				"inclination": rng.randf_range(-0.08, 0.08),
			},
			{
				"mass": rng.randf_range(500.0, 650.0),
				"radius": rng.randf_range(18.0, 24.0),
				"color": Color(1.0, rng.randf_range(0.42, 0.52), rng.randf_range(0.36, 0.46)),
				"r0": rng.randf_range(3100.0, 3300.0),
				"r1": semi_major * rng.randf_range(5.6, 6.0),
				"theta0": rng.randf_range(0.0, TAU),
				"sign": -1.0,
				"inclination": rng.randf_range(-0.3, 0.3),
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
		for key in ["mass", "radius", "color", "r0", "r1", "theta0", "sign", "inclination"]:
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
	var mu := G * (main_mass + mass)
	var w0 := sqrt(mu / (r0 * r0 * r0))
	var w1 := sqrt(mu / (r1 * r1 * r1))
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
	}


static func _color_to_array(p_color: Color) -> Array:
	return [p_color.r, p_color.g, p_color.b]


static func _array_to_color(p_value) -> Color:
	if p_value is Color:
		return p_value
	var values: Array = p_value
	return Color(float(values[0]), float(values[1]), float(values[2]))
