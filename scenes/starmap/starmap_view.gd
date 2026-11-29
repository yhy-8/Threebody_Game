extends Control
## 3D starmap & Astrodynamics Command Deck: named celestial inspection,
## dual ballistic-vs-powered trajectory prediction, satellite launch, spin torque,
## and live RK4 Planetary Engine orbital steering.

const UIStyleKitScript = preload("res://scripts/ui/ui_style_kit.gd")
const AstrodynamicsSystemScript = preload("res://scripts/simulation/astrodynamics_system.gd")
const CelestialPhenomenonSystemScript = preload("res://scripts/simulation/celestial_phenomenon_system.gd")

var _cam_angle_h: float = 0.0
var _cam_angle_v: float = 25.0
var _cam_distance: float = 500.0
var _free_target := Vector3.ZERO
var _dragging: bool = false
var _pointer_down: bool = false
var _pointer_down_pos := Vector2.ZERO
var _last_mouse_pos := Vector2.ZERO
var _locked_on_planet: bool = false
var _saved_free_distance: float = 500.0
var _star_meshes: Array[MeshInstance3D] = []
var _trail_meshes: Array[MeshInstance3D] = []
var _prediction_meshes: Array[MeshInstance3D] = []
var _steered_planet_mesh: MeshInstance3D
var _thrust_vector_mesh: MeshInstance3D
var _planet_grid: MeshInstance3D
var _render_elapsed: float = 0.0
var _selected_body_index: int = 3
var _hovered_preview_mode: String = ""
var _last_deck_signature: String = ""
var _deck_feedback: String = ""
var _deck_feedback_ok: bool = true
var _projected_labels: Array[Dictionary] = []


func _ready() -> void:
	EventBus.screen_changed.emit("starmap")
	EventBus.game_paused.connect(_on_global_pause_changed)
	%BackButton.pressed.connect(_on_back_pressed)
	%PauseButton.pressed.connect(_on_pause_pressed)
	%LockButton.pressed.connect(_on_lock_toggled)
	%HelpButton.pressed.connect(_on_help_toggled)
	%CloseHelpButton.pressed.connect(_on_help_toggled)
	%RestartButton.pressed.connect(_on_restart_pressed)
	%Overlay2D.draw.connect(_draw_overlay_2d)
	%BodyInspectorPanel.add_theme_stylebox_override(
		"panel",
		UIStyleKitScript.make_card_style(UIStyleKitScript.COLOR_CYAN, Color(0.04, 0.075, 0.145, 0.90), 3)
	)
	%FlightDeckPanel.add_theme_stylebox_override(
		"panel",
		UIStyleKitScript.make_card_style(UIStyleKitScript.COLOR_AMBER, Color(0.04, 0.075, 0.145, 0.92), 3)
	)
	%CelestialBodies.configure({"planet_grid": true, "stellar_lights": true})
	_setup_space_environment()
	_setup_star_field()
	if GameState.game_started:
		_update_star_meshes()
		_refresh_info()
		_refresh_flight_deck()
		_refresh_body_inspector()
	_update_pause_button()
	%GameOverOverlay.visible = GameState.game_over
	%GameOverReason.text = GameState.game_over_reason


func _setup_space_environment() -> void:
	var environment := Environment.new()
	environment.background_mode = Environment.BG_COLOR
	environment.background_color = Color(0.0015, 0.0025, 0.009, 1.0)
	environment.background_energy_multiplier = 0.35
	environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	environment.ambient_light_color = Color(0.025, 0.04, 0.09, 1.0)
	environment.ambient_light_energy = 0.22
	environment.reflected_light_source = Environment.REFLECTION_SOURCE_DISABLED
	environment.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	environment.glow_enabled = true
	environment.glow_intensity = 1.15
	environment.glow_strength = 1.35
	environment.glow_bloom = 0.18
	%WorldEnvironment.environment = environment
	%SubViewport.msaa_3d = Viewport.MSAA_4X


func _process(p_delta: float) -> void:
	%GameOverOverlay.visible = GameState.game_over
	if GameState.game_over:
		%GameOverReason.text = GameState.game_over_reason
		return
	_handle_continuous_input(p_delta)
	_update_camera(p_delta)
	if not GameState.game_started:
		%InfoLabel.text = "尚未开始游戏，无法读取星图模拟数据"
		return
	_render_elapsed += p_delta
	if _render_elapsed >= 0.05:
		_render_elapsed = 0.0
		_update_star_positions()
		_update_trails()
		_refresh_info()
		_refresh_body_inspector()
		_refresh_flight_deck()
		_update_projected_labels()
		%Overlay2D.queue_redraw()


func _setup_star_field() -> void:
	var particles := GPUParticles3D.new()
	particles.name = "StarField"
	particles.amount = 1100
	particles.lifetime = 60.0
	particles.preprocess = 60.0
	particles.randomness = 1.0
	particles.visibility_aabb = AABB(Vector3(-2200, -2200, -2200), Vector3(4400, 4400, 4400))
	var process_material := ParticleProcessMaterial.new()
	process_material.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	process_material.emission_box_extents = Vector3(1800, 1800, 1800)
	process_material.gravity = Vector3.ZERO
	process_material.initial_velocity_min = 0.0
	process_material.initial_velocity_max = 0.0
	process_material.scale_min = 0.3
	process_material.scale_max = 2.1
	var star_gradient := Gradient.new()
	star_gradient.colors = PackedColorArray([
		Color(0.52, 0.68, 1.0, 0.7),
		Color(0.92, 0.96, 1.0, 1.0),
		Color(1.0, 0.72, 0.42, 0.82),
	])
	star_gradient.offsets = PackedFloat32Array([0.0, 0.58, 1.0])
	var star_ramp := GradientTexture1D.new()
	star_ramp.gradient = star_gradient
	process_material.color_initial_ramp = star_ramp
	particles.process_material = process_material
	var quad := QuadMesh.new()
	quad.size = Vector2(1.4, 1.4)
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	material.albedo_color = Color.WHITE
	material.vertex_color_use_as_albedo = true
	material.vertex_color_is_srgb = true
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	quad.material = material
	particles.draw_pass_1 = quad
	%StarMap3D.add_child(particles)


func _update_star_meshes() -> void:
	for mesh in _trail_meshes:
		mesh.queue_free()
	for mesh in _prediction_meshes:
		mesh.queue_free()
	if _steered_planet_mesh != null:
		_steered_planet_mesh.queue_free()
		_steered_planet_mesh = null
	if _thrust_vector_mesh != null:
		_thrust_vector_mesh.queue_free()
		_thrust_vector_mesh = null
	_star_meshes.clear()
	_trail_meshes.clear()
	_prediction_meshes.clear()
	_planet_grid = null

	var stars_data: Array = GameState.get_state().get("environment", {}).get("stars", [])
	%CelestialBodies.rebuild_bodies(stars_data)
	_star_meshes.assign(%CelestialBodies.get_body_nodes())
	for index in range(stars_data.size()):
		var star: Dictionary = stars_data[index]

		var trail_mesh := MeshInstance3D.new()
		trail_mesh.name = "Trail%d" % index
		%Trails.add_child(trail_mesh)
		_trail_meshes.append(trail_mesh)
		var prediction_mesh := MeshInstance3D.new()
		prediction_mesh.name = "Prediction%d" % index
		%Trails.add_child(prediction_mesh)
		_prediction_meshes.append(prediction_mesh)

		if star.get("is_planet", false) and index < _star_meshes.size():
			_selected_body_index = index
			_planet_grid = _star_meshes[index].get_node_or_null("PlanetGrid")

	_steered_planet_mesh = MeshInstance3D.new()
	_steered_planet_mesh.name = "SteeredPlanetPrediction"
	%Trails.add_child(_steered_planet_mesh)

	_thrust_vector_mesh = MeshInstance3D.new()
	_thrust_vector_mesh.name = "PlanetThrustVector"
	%Trails.add_child(_thrust_vector_mesh)

	_update_trails()


func _update_star_positions() -> void:
	if not GameState.game_started:
		return
	var stars_data: Array = GameState.get_state().get("environment", {}).get("stars", [])
	%CelestialBodies.update_bodies(stars_data)
	if _planet_grid != null:
		_planet_grid.rotation_degrees.y = -GameState.planet_zones.rotation_angle


func _update_trails() -> void:
	if not GameState.game_started:
		return
	var state: Dictionary = GameState.get_state()
	var stars_data: Array = state.get("environment", {}).get("stars", [])
	var predicted: Array = GameState.get_public_orbit_prediction(160, 0.25)
	var prediction_steps: int = predicted[0].size() if not predicted.is_empty() else 0
	var planet_idx := -1
	var planet_pos := Vector3.ZERO
	for index in range(min(stars_data.size(), _trail_meshes.size())):
		var star: Dictionary = stars_data[index]
		var color: Color = star.get("color", Color.WHITE)
		_trail_meshes[index].mesh = _line_mesh(star.get("trail", []), color, false)
		_prediction_meshes[index].mesh = null
		if bool(star.get("is_planet", false)):
			planet_idx = index
			planet_pos = _dict_to_vector(star.get("position", {}))

		if prediction_steps > 0 and index < predicted.size():
			_prediction_meshes[index].mesh = _line_mesh(predicted[index], Color(color, 0.35), true)

	if _steered_planet_mesh != null:
		_steered_planet_mesh.mesh = null
		var astro: Dictionary = state.get("astrodynamics", {})
		var preview_mode := _hovered_preview_mode if not _hovered_preview_mode.is_empty() else str(astro.get("orbital_mode", "off"))
		if preview_mode != "off" and planet_idx >= 0:
			var steered: Array = GameState.get_public_steered_orbit_prediction(160, 0.25, preview_mode)
			if planet_idx < steered.size() and (steered[planet_idx] as Array).size() >= 2:
				var steer_col := Color(0.28, 0.96, 1.0, 0.95) if _hovered_preview_mode.is_empty() else Color(1.0, 0.86, 0.32, 0.92)
				_steered_planet_mesh.mesh = _line_mesh(steered[planet_idx], steer_col, false)

	if _thrust_vector_mesh != null:
		_thrust_vector_mesh.mesh = null
		var astro2: Dictionary = state.get("astrodynamics", {})
		var tv := _dict_to_vector(astro2.get("thrust_vector", {}))
		if tv.length() > 0.00001 and planet_idx >= 0:
			_thrust_vector_mesh.mesh = _build_thrust_arrow_mesh(planet_pos, tv.normalized())


func _build_thrust_arrow_mesh(p_planet_pos: Vector3, p_dir: Vector3) -> ImmediateMesh:
	var imm := ImmediateMesh.new()
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.vertex_color_use_as_albedo = true
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	imm.surface_begin(Mesh.PRIMITIVE_LINES, mat)
	# Exhaust plume opposite thrust + forward navigation vector
	var plume_tip := p_planet_pos - p_dir * 24.0
	var nav_tip := p_planet_pos + p_dir * 32.0
	imm.surface_set_color(Color(0.55, 0.95, 1.0, 0.95))
	imm.surface_add_vertex(p_planet_pos)
	imm.surface_set_color(Color(0.20, 0.72, 1.0, 0.18))
	imm.surface_add_vertex(plume_tip)

	imm.surface_set_color(Color(1.0, 0.88, 0.34, 0.95))
	imm.surface_add_vertex(p_planet_pos)
	imm.surface_set_color(Color(1.0, 0.88, 0.34, 0.95))
	imm.surface_add_vertex(nav_tip)
	imm.surface_end()
	return imm


func _line_mesh(points: Array, color: Color, prediction: bool) -> ImmediateMesh:
	var immediate := ImmediateMesh.new()
	if points.size() < 2:
		return immediate
	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.vertex_color_use_as_albedo = true
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	var primitive := Mesh.PRIMITIVE_LINES if prediction else Mesh.PRIMITIVE_LINE_STRIP
	immediate.surface_begin(primitive, material)
	for index in range(points.size()):
		if prediction and index > 0 and index % 2 == 0:
			continue
		var fade := 0.15 + 0.85 * float(index) / float(maxi(1, points.size() - 1))
		immediate.surface_set_color(Color(color.r, color.g, color.b, color.a * fade))
		immediate.surface_add_vertex(_dict_to_vector(points[index]))
		if prediction and index + 1 < points.size():
			immediate.surface_set_color(Color(color.r, color.g, color.b, color.a * fade))
			immediate.surface_add_vertex(_dict_to_vector(points[index + 1]))
	immediate.surface_end()
	return immediate


func _update_camera(p_delta: float) -> void:
	var target := _free_target
	if _locked_on_planet:
		for mesh in _star_meshes:
			if mesh.get_meta("is_planet", false):
				target = mesh.position
				break
	var offset := Vector3(
		cos(deg_to_rad(_cam_angle_v)) * cos(deg_to_rad(_cam_angle_h)),
		sin(deg_to_rad(_cam_angle_v)),
		cos(deg_to_rad(_cam_angle_v)) * sin(deg_to_rad(_cam_angle_h))
	) * _cam_distance
	var desired := target + offset
	var smoothing := 1.0 - exp(-8.0 * p_delta)
	%Camera3D.position = %Camera3D.position.lerp(desired, smoothing)
	%Camera3D.look_at(target)


func _handle_continuous_input(p_delta: float) -> void:
	var rotation_speed := 55.0 * p_delta
	if Input.is_key_pressed(KEY_A) or Input.is_key_pressed(KEY_LEFT):
		_cam_angle_h -= rotation_speed
	if Input.is_key_pressed(KEY_D) or Input.is_key_pressed(KEY_RIGHT):
		_cam_angle_h += rotation_speed
	if Input.is_key_pressed(KEY_Q):
		_cam_angle_v = clamp(_cam_angle_v - rotation_speed, -89.0, 89.0)
	if Input.is_key_pressed(KEY_E):
		_cam_angle_v = clamp(_cam_angle_v + rotation_speed, -89.0, 89.0)
	if Input.is_key_pressed(KEY_W) or Input.is_key_pressed(KEY_UP):
		_cam_distance = max(12.0 if _locked_on_planet else 40.0, _cam_distance - 140.0 * p_delta)
	if Input.is_key_pressed(KEY_S) or Input.is_key_pressed(KEY_DOWN):
		_cam_distance = min(2000.0, _cam_distance + 140.0 * p_delta)


func _input(event: InputEvent) -> void:
	if GameState.game_over:
		return
	if event.is_action_pressed("ui_cancel") and %HelpPanel.visible:
		get_viewport().set_input_as_handled()
		%HelpPanel.visible = false
		return
	if %HelpPanel.visible:
		return
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if _is_point_over_ui(mb.position):
			return
		if mb.button_index == MOUSE_BUTTON_LEFT:
			if mb.pressed:
				_pointer_down = true
				_dragging = false
				_pointer_down_pos = mb.position
				_last_mouse_pos = mb.position
			else:
				var was_click := _pointer_down and not _dragging
				_pointer_down = false
				_dragging = false
				if was_click:
					_pick_celestial_body(mb.position)
		elif mb.button_index == MOUSE_BUTTON_WHEEL_UP and mb.pressed:
			_cam_distance = max(12.0 if _locked_on_planet else 40.0, _cam_distance * 0.9)
		elif mb.button_index == MOUSE_BUTTON_WHEEL_DOWN and mb.pressed:
			_cam_distance = min(2000.0, _cam_distance * 1.1)
	elif event is InputEventMouseMotion and _pointer_down:
		var mm := event as InputEventMouseMotion
		if mm.position.distance_to(_pointer_down_pos) > 5.0:
			_dragging = true
		if _dragging:
			var delta: Vector2 = mm.position - _last_mouse_pos
			_cam_angle_h -= delta.x * 0.3
			_cam_angle_v = clamp(_cam_angle_v - delta.y * 0.3, -89.0, 89.0)
		_last_mouse_pos = mm.position


func _is_point_over_ui(p_pos: Vector2) -> bool:
	for panel in [%FlightDeckPanel, %BodyInspectorPanel, $Toolbar]:
		if panel != null and panel.visible and panel.get_global_rect().has_point(p_pos):
			return true
	return false


func _pick_celestial_body(p_screen_pos: Vector2) -> void:
	var vp_size := Vector2(%SubViewport.size)
	if vp_size.x <= 1.0 or vp_size.y <= 1.0 or size.x <= 1.0 or size.y <= 1.0:
		return
	var mapped := Vector2(p_screen_pos.x * vp_size.x / size.x, p_screen_pos.y * vp_size.y / size.y)
	var origin: Vector3 = %Camera3D.project_ray_origin(mapped)
	var dir: Vector3 = %Camera3D.project_ray_normal(mapped)
	var best_idx := -1
	var best_dist := INF
	for idx in range(_star_meshes.size()):
		var node := _star_meshes[idx]
		if not is_instance_valid(node):
			continue
		var center := node.global_position
		var pick_r := maxf(16.0, _cam_distance * 0.038)
		var oc := origin - center
		var b := oc.dot(dir)
		var c := oc.dot(oc) - pick_r * pick_r
		var disc := b * b - c
		if disc >= 0.0:
			var t := -b - sqrt(disc)
			if t < 0.0:
				t = -b + sqrt(disc)
			if t > 0.0 and t < best_dist:
				best_dist = t
				best_idx = idx
	if best_idx >= 0:
		_selected_body_index = best_idx
		_refresh_body_inspector()


func _refresh_body_inspector() -> void:
	if not GameState.game_started:
		return
	var state: Dictionary = GameState.get_state()
	var stars: Array = state.get("environment", {}).get("stars", [])
	if _selected_body_index < 0 or _selected_body_index >= stars.size():
		return
	var body: Dictionary = stars[_selected_body_index]
	var planet_pos := Vector3.ZERO
	var planet_vel := Vector3.ZERO
	for s in stars:
		if bool((s as Dictionary).get("is_planet", false)):
			planet_pos = _dict_to_vector((s as Dictionary).get("position", {}))
			planet_vel = _dict_to_vector((s as Dictionary).get("velocity", {}))
			break

	var has_obs: bool = GameState.developer_mode or (GameState.tech_tree != null and bool(GameState.tech_tree.is_unlocked("observatory"))) or (GameState.knowledge_system != null and bool(GameState.knowledge_system.has_capability("observatory")))
	if bool(body.get("is_planet", false)):
		var astro: Dictionary = state.get("astrodynamics", {})
		var phen: Dictionary = state.get("celestial_phenomena", {})
		var spec_e := float(astro.get("specific_energy", -1.0))
		var bound_str := "星际逃逸态 (E > 0!)" if spec_e > 0.0 else "三体束缚态 (E < 0)"
		%BodyTitleLabel.text = "🌍 三体母星 · 第 189 号文明摇篮"
		%BodyDetailLabel.text = "当前天象：%s\n轨道速率：%.2f 单位/天  |  质心距：%.0f\n比机械能：%+.3f（%s）\n自转角速度：%.1f°/天  |  累积变轨 Δv：%.2f\n在轨卫星：%d 颗  |  运行发动机：%.1f 组" % [
			str(phen.get("name", "单日巡天")),
			planet_vel.length(),
			float(astro.get("barycenter_distance", 0.0)),
			spec_e,
			bound_str,
			float(astro.get("rotation_speed_deg", 15.0)),
			float(astro.get("accumulated_delta_v", 0.0)),
			int(astro.get("online_satellites", 0)),
			float(astro.get("active_engine_units", 0.0)),
		]
	else:
		var profile: Dictionary = GameState.celestial_phenomena.get_star_profile(_selected_body_index) if GameState.celestial_phenomena != null else {"name": "恒星 #%d" % (_selected_body_index + 1), "title": "引力恒星", "lore": ""}
		var s_pos := _dict_to_vector(body.get("position", {}))
		var s_vel := _dict_to_vector(body.get("velocity", {}))
		var dist := s_pos.distance_to(planet_pos)
		var mass_text := ("%.0f 标准质量" % float(body.get("mass", 0.0))) if has_obs else "需「系统天文观测」测定"
		%BodyTitleLabel.text = "✦ %s · %s" % [str(profile.get("name", "恒星")), str(profile.get("title", ""))]
		%BodyDetailLabel.text = "距母星距离：%.1f 空间单位\n相对母星速率：%.2f 单位/天\n恒星质量：%s\n\n%s" % [
			dist,
			(s_vel - planet_vel).length(),
			mass_text,
			str(profile.get("lore", "")),
		]


func _refresh_flight_deck() -> void:
	if not GameState.game_started or GameState.astrodynamics == null:
		return
	var state: Dictionary = GameState.get_state()
	var astro: Dictionary = state.get("astrodynamics", {})
	var sig := "%s|%s|%s|%s|%d|%d|%.2f|%s" % [
		str(astro.get("unlocked_orbital_flight", false)),
		str(astro.get("unlocked_propulsion", false)),
		str(astro.get("unlocked_navigation", false)),
		str(astro.get("orbital_mode", "off")),
		int(astro.get("online_satellites", 0)),
		int(astro.get("built_engines", 0)),
		snappedf(float(astro.get("habitable_stabilized_days", 0.0)), 0.5),
		"%s:%s" % [str(astro.get("spin_mode", "natural")), _deck_feedback],
	]
	if sig == _last_deck_signature:
		return
	_last_deck_signature = sig

	for child in %FlightDeckVBox.get_children():
		%FlightDeckVBox.remove_child(child)
		child.queue_free()

	%FlightDeckVBox.add_child(UIStyleKitScript.make_section_header("移山驭星 · 星体领航台", UIStyleKitScript.COLOR_AMBER))

	if not _deck_feedback.is_empty():
		var fb := Label.new()
		fb.text = _deck_feedback
		fb.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		fb.add_theme_font_size_override("font_size", 13)
		fb.add_theme_color_override("font_color", UIStyleKitScript.COLOR_EMERALD if _deck_feedback_ok else UIStyleKitScript.COLOR_CORAL)
		%FlightDeckVBox.add_child(fb)

	# 1. Orbital Telemetry Constellation
	%FlightDeckVBox.add_child(UIStyleKitScript.make_section_header("🛰 近地遥测星座", UIStyleKitScript.COLOR_CYAN))
	var sat_lbl := Label.new()
	sat_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	sat_lbl.add_theme_font_size_override("font_size", 13)
	sat_lbl.add_theme_color_override("font_color", Color(0.80, 0.88, 0.98))
	sat_lbl.text = "在轨卫星：%d / %d 颗  ·  全天候空间覆盖：%.0f%%" % [
		int(astro.get("online_satellites", 0)),
		int(astro.get("max_satellites", 12)),
		float(astro.get("spatial_coverage", 0.0)) * 100.0,
	]
	%FlightDeckVBox.add_child(sat_lbl)

	var can_sat: Dictionary = GameState.astrodynamics.can_launch_satellite(
		GameState.entities, GameState.satellite_network, GameState.knowledge_system, GameState.tech_tree, GameState.developer_mode
	)
	var sat_btn := Button.new()
	sat_btn.name = "LaunchSatelliteButton"
	sat_btn.custom_minimum_size = Vector2(0.0, 38.0)
	sat_btn.text = "🛰 发射遥测卫星（铁120 铜60 稀15 藻40）"
	sat_btn.disabled = not bool(can_sat.get("success", false))
	sat_btn.tooltip_text = str(can_sat.get("message", ""))
	if not sat_btn.disabled:
		UIStyleKitScript.apply_button_accent(sat_btn, UIStyleKitScript.COLOR_CYAN, 0.22)
	sat_btn.pressed.connect(_on_launch_satellite_pressed)
	%FlightDeckVBox.add_child(sat_btn)

	# 2. Planetary Spin Control
	%FlightDeckVBox.add_child(UIStyleKitScript.make_section_header("⟳ 行星自转扭矩调控", UIStyleKitScript.COLOR_CYAN))
	var spin_info := Label.new()
	spin_info.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	spin_info.add_theme_font_size_override("font_size", 13)
	spin_info.add_theme_color_override("font_color", Color(0.80, 0.88, 0.98))
	spin_info.text = "当前自转：%.1f°/天  ·  有效扭矩阵列：%.1f 组" % [
		float(astro.get("rotation_speed_deg", 15.0)),
		float(astro.get("active_torque_units", 0.0)),
	]
	%FlightDeckVBox.add_child(spin_info)

	var spin_grid := GridContainer.new()
	spin_grid.columns = 2
	spin_grid.add_theme_constant_override("h_separation", 6)
	spin_grid.add_theme_constant_override("v_separation", 6)
	var cur_spin := str(astro.get("spin_mode", "natural"))
	var unlocked_prop := bool(astro.get("unlocked_propulsion", false))
	for spin_key in ["natural", "spin_up", "spin_down", "restore_standard"]:
		var sdef: Dictionary = AstrodynamicsSystemScript.SPIN_MODES[spin_key]
		var sbtn := Button.new()
		sbtn.name = "SpinBtn_%s" % spin_key
		sbtn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		sbtn.custom_minimum_size = Vector2(0.0, 34.0)
		sbtn.text = ("◆ " if cur_spin == spin_key else "") + str(sdef.get("short_name", spin_key))
		sbtn.tooltip_text = str(sdef.get("description", ""))
		sbtn.disabled = spin_key != "natural" and not unlocked_prop
		if cur_spin == spin_key:
			UIStyleKitScript.apply_button_accent(sbtn, UIStyleKitScript.COLOR_EMERALD, 0.26)
		sbtn.pressed.connect(_on_spin_mode_pressed.bind(spin_key))
		spin_grid.add_child(sbtn)
	%FlightDeckVBox.add_child(spin_grid)

	# 3. Planetary Engine Orbital Steering
	%FlightDeckVBox.add_child(UIStyleKitScript.make_section_header("🚀 重聚变行星发动机 · 轨道领航", UIStyleKitScript.COLOR_AMBER))
	if not unlocked_prop:
		var roadmap := Label.new()
		roadmap.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		roadmap.add_theme_font_size_override("font_size", 13)
		roadmap.add_theme_color_override("font_color", Color(0.72, 0.80, 0.94))
		roadmap.text = "【终极愿景：移山驭星】\n文明演进至聚变与航天纪元后，可在此直接点燃行星发动机改写母星轨道：\n1. 光学与天文观测 → 多体混沌预测\n2. 火箭与轨道航天 → 天基遥测星座\n3. 受控聚变 + 高强度合金 → 重聚变行星推进\n4. 多体引力领航 → 驯服三体 或 流浪行星！"
		%FlightDeckVBox.add_child(roadmap)
		return

	var prop_lbl := Label.new()
	prop_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	prop_lbl.add_theme_font_size_override("font_size", 13)
	prop_lbl.add_theme_color_override("font_color", Color(0.86, 0.92, 1.0))
	prop_lbl.text = "完工发动机：%d 座（运行出力 %.2f）\n推进加速度：%.5f 单位/天²  ·  恒温锚定：%.1f / %.0f 天" % [
		int(astro.get("built_engines", 0)),
		float(astro.get("active_engine_units", 0.0)),
		float(astro.get("thrust_accel", 0.0)),
		float(astro.get("habitable_stabilized_days", 0.0)),
		float(astro.get("habitable_required_days", 45.0)),
	]
	%FlightDeckVBox.add_child(prop_lbl)

	var cur_mode := str(astro.get("orbital_mode", "off"))
	var unlocked_nav := bool(astro.get("unlocked_navigation", false))
	for mode_key in ["off", "prograde", "retrograde", "radial_evade", "stabilize_habitable", "stellar_escape"]:
		var mdef: Dictionary = AstrodynamicsSystemScript.ORBITAL_MODES[mode_key]
		var req_nav := bool(mdef.get("requires_navigation", false))
		var mbtn := Button.new()
		mbtn.name = "OrbitalBtn_%s" % mode_key
		mbtn.custom_minimum_size = Vector2(0.0, 38.0)
		mbtn.alignment = HORIZONTAL_ALIGNMENT_LEFT
		var lock_prefix := "🔒 " if (req_nav and not unlocked_nav) else ("🔥 " if cur_mode == mode_key and mode_key != "off" else ("◆ " if cur_mode == mode_key else "· "))
		mbtn.text = lock_prefix + str(mdef.get("name", mode_key))
		mbtn.tooltip_text = str(mdef.get("description", "")) + ("\n（需研发「多体引力领航」）" if req_nav and not unlocked_nav else "\n（悬停可预览青金色变轨航线）")
		mbtn.disabled = req_nav and not unlocked_nav
		if cur_mode == mode_key:
			UIStyleKitScript.apply_button_accent(mbtn, UIStyleKitScript.COLOR_AMBER if mode_key != "off" else UIStyleKitScript.COLOR_CYAN, 0.28)
		mbtn.mouse_entered.connect(_on_mode_hover.bind(mode_key))
		mbtn.mouse_exited.connect(_on_mode_hover.bind(""))
		mbtn.pressed.connect(_on_orbital_mode_pressed.bind(mode_key))
		%FlightDeckVBox.add_child(mbtn)


func _on_mode_hover(p_mode: String) -> void:
	_hovered_preview_mode = p_mode
	_update_trails()


func _on_launch_satellite_pressed() -> void:
	var res: Dictionary = GameState.launch_orbital_satellite()
	_deck_feedback = str(res.get("message", ""))
	_deck_feedback_ok = bool(res.get("success", false))
	_last_deck_signature = ""
	_refresh_flight_deck()
	_update_trails()


func _on_spin_mode_pressed(p_mode: String) -> void:
	var res: Dictionary = GameState.set_planetary_spin_mode(p_mode)
	_deck_feedback = str(res.get("message", ""))
	_deck_feedback_ok = bool(res.get("success", false))
	_last_deck_signature = ""
	_refresh_flight_deck()


func _on_orbital_mode_pressed(p_mode: String) -> void:
	var res: Dictionary = GameState.set_planetary_orbital_mode(p_mode)
	_deck_feedback = str(res.get("message", ""))
	_deck_feedback_ok = bool(res.get("success", false))
	_last_deck_signature = ""
	_refresh_flight_deck()
	_update_trails()


func _update_projected_labels() -> void:
	_projected_labels.clear()
	var vp_size := Vector2(%SubViewport.size)
	if vp_size.x <= 1.0 or vp_size.y <= 1.0:
		return
	var cam: Camera3D = %Camera3D
	for idx in range(_star_meshes.size()):
		var node := _star_meshes[idx]
		if not is_instance_valid(node):
			continue
		var wpos := node.global_position + Vector3(0.0, 10.0, 0.0)
		if cam.is_position_behind(wpos):
			continue
		var sp := cam.unproject_position(wpos)
		var ui_pos := Vector2(sp.x * size.x / vp_size.x, sp.y * size.y / vp_size.y)
		var is_planet := bool(node.get_meta("is_planet", false))
		var label_str := "🌍 三体母星"
		var col := Color(0.45, 0.92, 1.0)
		if not is_planet:
			var prof: Dictionary = GameState.celestial_phenomena.get_star_profile(idx) if GameState.celestial_phenomena != null else {}
			label_str = "✦ %s" % str(prof.get("short_name", "恒星 #%d" % (idx + 1)))
			col = Color(1.0, 0.84, 0.42) if idx == 0 else (Color(0.58, 0.84, 1.0) if idx == 1 else Color(1.0, 0.56, 0.44))
		if idx == _selected_body_index:
			label_str = "【" + label_str + "】"
		_projected_labels.append({"pos": ui_pos, "text": label_str, "color": col})


func _draw_overlay_2d() -> void:
	var font := ThemeDB.fallback_font
	for item in _projected_labels:
		var p: Vector2 = item["pos"]
		if p.x < 340.0 or p.x > size.x - 375.0 or p.y < 82.0 or p.y > size.y - 72.0:
			continue
		var txt := str(item["text"])
		var col: Color = item["color"]
		var tw := font.get_string_size(txt, HORIZONTAL_ALIGNMENT_LEFT, -1.0, 13).x
		var rect := Rect2(p.x - tw * 0.5 - 6.0, p.y - 16.0, tw + 12.0, 20.0)
		%Overlay2D.draw_rect(rect, Color(0.02, 0.04, 0.09, 0.78), true)
		%Overlay2D.draw_string(font, rect.position + Vector2(6.0, 14.0), txt, HORIZONTAL_ALIGNMENT_LEFT, -1.0, 13, col)


func _refresh_info() -> void:
	if not GameState.game_started or GameState.tech_tree == null:
		%InfoLabel.text = "尚未开始游戏，无法读取星图模拟数据"
		return
	var state: Dictionary = GameState.get_state()
	var environment: Dictionary = state.get("environment", {}).get("params", {})
	var phen: Dictionary = state.get("celestial_phenomena", {})
	var astro: Dictionary = state.get("astrodynamics", {})
	var forecast: Dictionary = state.get("hazard_forecast", {})
	var forecast_level: int = forecast.get("level", 0)
	var prediction := "仅显示历史轨迹"
	if forecast_level >= 2 and GameState.tech_tree.is_unlocked("chaos_prediction"):
		prediction = "长程混沌数值预测"
	elif forecast_level >= 2:
		prediction = "短程观测约束预测"
	elif GameState.tech_tree.is_unlocked("computer"):
		prediction = "待积累连续观测"
	var prop_tag := ""
	if str(astro.get("orbital_mode", "off")) != "off":
		prop_tag = "  |  🚀 变轨：%s" % str(astro.get("orbital_mode_short", ""))
	%InfoLabel.text = "第 %.1f 天  |  %s  |  均温 %.1f℃  |  %s  |  %s%s" % [
		state.get("game_time", 0.0),
		str(phen.get("badge", "单日巡天")),
		environment.get("temperature", 0.0),
		prediction,
		"行星锁定" if _locked_on_planet else "自由视角",
		prop_tag,
	]


func _dict_to_vector(value) -> Vector3:
	if value is Vector3:
		return value
	if value is Dictionary:
		return Vector3(value.get("x", 0.0), value.get("y", 0.0), value.get("z", 0.0))
	return Vector3.ZERO


func _on_pause_pressed() -> void:
	GameState.toggle_pause()
	_update_pause_button()


func _on_global_pause_changed(_p_paused: bool) -> void:
	_update_pause_button()


func _update_pause_button() -> void:
	%PauseButton.text = "继续" if GameState.paused else "暂停"


func _on_lock_toggled() -> void:
	_locked_on_planet = not _locked_on_planet
	if _locked_on_planet:
		_saved_free_distance = _cam_distance
		_cam_distance = 55.0
		%LockButton.text = "解锁行星"
	else:
		_cam_distance = _saved_free_distance
		%LockButton.text = "锁定行星"


func _on_help_toggled() -> void:
	%HelpPanel.visible = not %HelpPanel.visible


func _on_back_pressed() -> void:
	get_tree().change_scene_to_file("res://scenes/game/main_screen.tscn")


func _on_restart_pressed() -> void:
	GameState.reset()
	get_tree().change_scene_to_file("res://scenes/main_menu/start_game_menu.tscn")
