extends Control
## v2.0 真实天文比例 + 真实望远镜断续观测 3D 星系轨道视图：
## - 严格受望远镜观测阶段约束：仅展示已实测发现的恒星与上次观测锁定推演的轨道；
## - 顶部与左侧飞行台清晰标明“上次观测锁定：Day X（Y 天前）· 联网望远镜 N 座 · 视差基线 Z km”，全球分布多座望远镜可显著拓宽视差基线；
## - 发射空间望远镜后升级为全天实时追踪；保留 5 轨集合预报扇面与后期轨道修正推进台。

const UIStyleKitScript = preload("res://scripts/ui/ui_style_kit.gd")
const SkyModelScript = preload("res://scripts/sim/sky_model.gd")

const POSITION_SCALE := 1.0
const ENGINE_MODE_META: Array = [
	{"id": "off", "name": "推进待机"},
	{"id": "evade_star", "name": "紧急避撞"},
	{"id": "prograde", "name": "顺轨抬升"},
	{"id": "retrograde", "name": "逆轨收缩"},
	{"id": "stabilize", "name": "恒温锚定（单星稳定）"},
	{"id": "escape", "name": "星际逃逸"},
]

var _cam_yaw: float = 0.55
var _cam_pitch: float = 0.48
var _cam_dist: float = 540.0
var _lock_target: int = -1
var _dragging: bool = false
var _down_pos := Vector2.ZERO
var _last_pos := Vector2.ZERO
var _selected_body: int = 3
var _trails: Array[Array] = [[], [], [], []]
var _trail_mesh_inst: MeshInstance3D
var _pred_mesh_inst: MeshInstance3D
var _grid_mesh_inst: MeshInstance3D
var _nova_wave_nodes: Array[MeshInstance3D] = []
var _reticle_layer: Control
var _deck_signature: String = ""


func _ready() -> void:
	EventBus.screen_changed.emit("starmap")
	%BackButton.pressed.connect(func(): get_tree().change_scene_to_file("res://scenes/game/main_screen.tscn"))
	%PauseButton.pressed.connect(func(): GameState.toggle_pause())
	%LockButton.pressed.connect(_cycle_lock_target)
	%HelpButton.pressed.connect(func(): %HelpPanel.visible = not %HelpPanel.visible)
	%CloseHelpButton.pressed.connect(func(): %HelpPanel.visible = false)
	%RestartButton.pressed.connect(func():
		GameState.reset()
		get_tree().change_scene_to_file("res://scenes/main_menu/start_game_menu.tscn")
	)

	_setup_environment()
	_setup_starfield()
	_setup_line_meshes()
	_setup_ecliptic_grid()
	_setup_reticle_overlay()
	(%Camera3D as Camera3D).near = 0.02
	(%Camera3D as Camera3D).far = 16000.0
	%CelestialBodies.configure({
		"position_scale": POSITION_SCALE,
		"radius_scale": 1.0,
		"include_planet": true,
		"planet_grid": false,
		"stellar_lights": true,
	})
	if GameState.game_started and GameState.sky != null:
		GameState.sky.extend_forecast(2000)
		%CelestialBodies.rebuild_bodies(_real_scale_bodies())
		_update_camera(0.0, _real_scale_bodies())
	GameState.state_updated.connect(_refresh_ui)
	_refresh_ui()


func _real_scale_bodies() -> Array:
	var raw := GameState.get_bodies_snapshot()
	var out: Array = []
	for b in raw:
		var d: Dictionary = (b as Dictionary).duplicate(true)
		var rr := float(d.get("real_radius_sim", 0.5))
		d["render_radius"] = maxf(0.012, rr)
		# 未被望远镜发现的恒星在星图中不可见
		if not bool(d.get("is_planet", false)) and not bool(d.get("discovered", true)):
			d["alive"] = false
		out.append(d)
	return out


func _setup_reticle_overlay() -> void:
	_reticle_layer = Control.new()
	_reticle_layer.name = "TacticalReticles"
	_reticle_layer.set_anchors_preset(Control.PRESET_FULL_RECT)
	_reticle_layer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_reticle_layer.draw.connect(_draw_tactical_reticles)
	%Overlay2D.add_child(_reticle_layer)


func _draw_tactical_reticles() -> void:
	if not GameState.game_started or GameState.sky == null:
		return
	var bodies := GameState.get_bodies_snapshot()
	var cam := %Camera3D as Camera3D
	var font := get_theme_font("font", "Label")
	if font == null:
		font = ThemeDB.fallback_font
	var vp_size := _reticle_layer.size
	if vp_size.x < 10.0 or vp_size.y < 10.0:
		return

	var au_unit := maxf(1.0, GameState.sky.semi_major) * POSITION_SCALE
	for au_mult in [0.5, 1.0, 2.0, 4.0]:
		var wp_ring := Vector3(au_unit * float(au_mult), 0.0, 0.0)
		if not cam.is_position_behind(wp_ring):
			var sp_r := cam.unproject_position(wp_ring)
			if sp_r.x > 370.0 and sp_r.x < vp_size.x - 400.0 and sp_r.y > 88.0 and sp_r.y < vp_size.y - 76.0:
				_reticle_layer.draw_string(font, sp_r + Vector2(4.0, -4.0), "%.1f AU" % float(au_mult), HORIZONTAL_ALIGNMENT_LEFT, 86.0, 13, Color(0.40, 0.62, 0.84, 0.78))

	if not cam.is_position_behind(Vector3.ZERO):
		var origin_sp := cam.unproject_position(Vector3.ZERO)
		if origin_sp.x > 370.0 and origin_sp.x < vp_size.x - 400.0 and origin_sp.y > 88.0 and origin_sp.y < vp_size.y - 76.0:
			var oc := Color(0.45, 0.65, 0.85, 0.45)
			_reticle_layer.draw_line(origin_sp - Vector2(6, 0), origin_sp + Vector2(6, 0), oc, 1.0)
			_reticle_layer.draw_line(origin_sp - Vector2(0, 6), origin_sp + Vector2(0, 6), oc, 1.0)

	var safe_min := Vector2(382.0, 96.0)
	var safe_max := Vector2(maxf(440.0, vp_size.x - 410.0), maxf(160.0, vp_size.y - 84.0))
	var center := (safe_min + safe_max) * 0.5

	for i in bodies.size():
		var b: Dictionary = bodies[i]
		if not bool(b.get("alive", true)):
			continue
		var is_p := bool(b.get("is_planet", false))
		if not is_p and not bool(b.get("discovered", true)):
			continue
		var wp: Vector3 = (b["position"] as Vector3) * POSITION_SCALE
		var behind := cam.is_position_behind(wp)
		var sp := cam.unproject_position(wp)
		var col: Color = Color(0.35, 0.94, 1.0) if is_p else (b["color"] as Color).lightened(0.22)
		var label := str(b["name"])
		if not is_p:
			label += " (%.2f AU)" % float(b.get("dist_au", 0.0))
		else:
			label += " [R≈50km]"

		var on_screen := (not behind) and sp.x >= 40.0 and sp.x <= vp_size.x - 40.0 and sp.y >= 76.0 and sp.y <= vp_size.y - 64.0
		if on_screen:
			if not is_p:
				_reticle_layer.draw_circle(sp, 11.0, Color(col.r, col.g, col.b, 0.14))
				_reticle_layer.draw_circle(sp, 5.5, Color(col.r, col.g, col.b, 0.34))
				_reticle_layer.draw_circle(sp, 2.4, Color(1.0, 0.98, 0.92, 0.95))
			else:
				_reticle_layer.draw_circle(sp, 3.2, Color(0.38, 0.95, 1.0, 0.92))
			var rad := 11.0 if is_p else 15.0
			if i == _lock_target:
				rad += 4.0
			_reticle_layer.draw_arc(sp, rad, 0.0, TAU, 28, Color(col.r, col.g, col.b, 0.88), 1.6)
			_reticle_layer.draw_string(font, sp + Vector2(rad + 6.0, 4.0), label, HORIZONTAL_ALIGNMENT_LEFT, 240.0, 14, col)
		else:
			var dir2 := (sp - center)
			if behind:
				dir2 = -dir2
			if dir2.length_squared() < 1.0:
				dir2 = Vector2.RIGHT
			dir2 = dir2.normalized()
			var half_ext := (safe_max - safe_min) * 0.5
			var sx := absf(half_ext.x / maxf(0.001, absf(dir2.x)))
			var sy := absf(half_ext.y / maxf(0.001, absf(dir2.y)))
			var edge_pos := center + dir2 * minf(sx, sy)
			var perp := Vector2(-dir2.y, dir2.x)
			var tri := PackedVector2Array([
				edge_pos + dir2 * 8.0,
				edge_pos - dir2 * 5.0 + perp * 5.5,
				edge_pos - dir2 * 5.0 - perp * 5.5,
			])
			_reticle_layer.draw_colored_polygon(tri, Color(col.r, col.g, col.b, 0.88))
			var text_off := Vector2(-130.0, 4.0) if dir2.x > 0.25 else Vector2(12.0, 4.0)
			if dir2.y > 0.7:
				text_off = Vector2(-50.0, -14.0)
			elif dir2.y < -0.7:
				text_off = Vector2(-50.0, 18.0)
			_reticle_layer.draw_string(font, edge_pos + text_off, label, HORIZONTAL_ALIGNMENT_LEFT, 180.0, 13, Color(col.r, col.g, col.b, 0.92))


func _process(p_delta: float) -> void:
	if not GameState.game_started or GameState.sky == null:
		return
	var bodies := _real_scale_bodies()
	%CelestialBodies.update_bodies(bodies)
	for i in mini(4, bodies.size()):
		if not bool(bodies[i].get("alive", true)):
			_trails[i].clear()
			continue
		var pt: Vector3 = (bodies[i]["position"] as Vector3) * POSITION_SCALE
		var tr: Array = _trails[i]
		if tr.is_empty() or (tr[-1] as Vector3).distance_to(pt) > 2.0:
			tr.append(pt)
			if tr.size() > 180:
				tr.pop_front()
	_redraw_lines(bodies)
	_sync_nova_waves()
	_update_camera(p_delta, bodies)
	if _reticle_layer != null:
		_reticle_layer.queue_redraw()
	%GameOverOverlay.visible = GameState.is_game_over()
	if GameState.is_game_over():
		%GameOverReason.text = GameState.get_game_over_reason()


func _input(p_event: InputEvent) -> void:
	if %HelpPanel.visible and p_event.is_action_pressed("ui_cancel"):
		%HelpPanel.visible = false
		get_viewport().set_input_as_handled()
		return
	if p_event is InputEventMouseButton:
		var mb := p_event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_WHEEL_UP and mb.pressed:
			_cam_dist = clampf(_cam_dist * 0.82, 0.25, 4800.0)
		elif mb.button_index == MOUSE_BUTTON_WHEEL_DOWN and mb.pressed:
			_cam_dist = clampf(_cam_dist * 1.22, 0.25, 4800.0)
		elif mb.button_index == MOUSE_BUTTON_LEFT:
			if mb.pressed:
				_dragging = false
				_down_pos = mb.position
				_last_pos = mb.position
			else:
				if not _dragging:
					_try_pick_body(mb.position)
				_dragging = false
	elif p_event is InputEventMouseMotion and Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT):
		var mm := p_event as InputEventMouseMotion
		if not _dragging and mm.position.distance_to(_down_pos) > 6.0:
			_dragging = true
		if _dragging:
			var d := mm.position - _last_pos
			_last_pos = mm.position
			_cam_yaw -= d.x * 0.005
			_cam_pitch = clampf(_cam_pitch + d.y * 0.005, -1.45, 1.45)


func _setup_environment() -> void:
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.007, 0.011, 0.022)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.22, 0.28, 0.42)
	env.ambient_light_energy = 0.55
	%WorldEnvironment.environment = env


func _setup_starfield() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 202699
	var mesh := ImmediateMesh.new()
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.vertex_color_use_as_albedo = true
	mesh.surface_begin(Mesh.PRIMITIVE_POINTS, mat)
	for _i in 1800:
		var dir := Vector3(rng.randf_range(-1.0, 1.0), rng.randf_range(-1.0, 1.0), rng.randf_range(-1.0, 1.0)).normalized()
		var b := rng.randf_range(0.24, 0.96)
		var tint := rng.randf()
		var col := Color(b * 0.88, b * 0.94, b) if tint < 0.5 else Color(b, b * 0.94, b * 0.82)
		mesh.surface_set_color(col)
		mesh.surface_add_vertex(dir * 9500.0)
	mesh.surface_end()
	var inst := MeshInstance3D.new()
	inst.name = "DeepStarfield"
	inst.mesh = mesh
	%StarMap3D.add_child(inst)


func _setup_ecliptic_grid() -> void:
	_grid_mesh_inst = MeshInstance3D.new()
	_grid_mesh_inst.name = "EclipticAUGrid"
	var mesh := ImmediateMesh.new()
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.vertex_color_use_as_albedo = true
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_grid_mesh_inst.material_override = mat
	var au_unit := (GameState.sky.semi_major if GameState.sky != null else 160.0) * POSITION_SCALE
	for au_mult in [0.5, 1.0, 2.0, 4.0, 8.0]:
		var r := au_unit * float(au_mult)
		var alpha := 0.34 if absf(float(au_mult) - 1.0) < 0.05 else 0.18
		var col := Color(0.24, 0.52, 0.80, alpha)
		mesh.surface_begin(Mesh.PRIMITIVE_LINE_STRIP)
		for seg in 97:
			var ang := float(seg) / 96.0 * TAU
			mesh.surface_set_color(col)
			mesh.surface_add_vertex(Vector3(cos(ang) * r, 0.0, sin(ang) * r))
		mesh.surface_end()
	var max_r := au_unit * 8.0
	var spoke_col := Color(0.20, 0.42, 0.66, 0.14)
	mesh.surface_begin(Mesh.PRIMITIVE_LINES)
	for k in 8:
		var ang := float(k) / 8.0 * TAU
		var v := Vector3(cos(ang) * max_r, 0.0, sin(ang) * max_r)
		mesh.surface_set_color(spoke_col); mesh.surface_add_vertex(Vector3.ZERO)
		mesh.surface_set_color(spoke_col); mesh.surface_add_vertex(v)
	mesh.surface_end()
	_grid_mesh_inst.mesh = mesh
	%Trails.add_child(_grid_mesh_inst)


func _setup_line_meshes() -> void:
	_trail_mesh_inst = MeshInstance3D.new()
	_trail_mesh_inst.mesh = ImmediateMesh.new()
	var tmat := StandardMaterial3D.new()
	tmat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	tmat.vertex_color_use_as_albedo = true
	_trail_mesh_inst.material_override = tmat
	%Trails.add_child(_trail_mesh_inst)

	_pred_mesh_inst = MeshInstance3D.new()
	_pred_mesh_inst.mesh = ImmediateMesh.new()
	var pmat := StandardMaterial3D.new()
	pmat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	pmat.vertex_color_use_as_albedo = true
	pmat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_pred_mesh_inst.material_override = pmat
	%Trails.add_child(_pred_mesh_inst)


func _redraw_lines(p_bodies: Array) -> void:
	var tmesh := _trail_mesh_inst.mesh as ImmediateMesh
	tmesh.clear_surfaces()
	for i in mini(4, p_bodies.size()):
		var tr: Array = _trails[i]
		if tr.size() < 2 or not bool(p_bodies[i].get("alive", true)):
			continue
		var col: Color = p_bodies[i]["color"]
		tmesh.surface_begin(Mesh.PRIMITIVE_LINE_STRIP)
		for pt in tr:
			tmesh.surface_set_color(col * 0.55)
			tmesh.surface_add_vertex(pt)
		tmesh.surface_end()

	var pmesh := _pred_mesh_inst.mesh as ImmediateMesh
	pmesh.clear_surfaces()
	var ens: Dictionary = GameState.get_ensemble_trajectories(220)
	var stars_tr: Array = ens.get("stars", [])
	for si in mini(3, stars_tr.size()):
		if not bool(p_bodies[si].get("alive", true)):
			continue
		var pts: PackedVector3Array = stars_tr[si]
		if pts.size() < 2:
			continue
		var scol: Color = (p_bodies[si]["color"] as Color).lerp(Color.WHITE, 0.2)
		scol.a = 0.48
		pmesh.surface_begin(Mesh.PRIMITIVE_LINE_STRIP)
		for pt in pts:
			pmesh.surface_set_color(scol)
			pmesh.surface_add_vertex(pt * POSITION_SCALE)
		pmesh.surface_end()

	var fan: Array = ens.get("planet_fan", [])
	var fan_cols := [
		Color(0.32, 0.96, 1.0, 0.92),
		Color(0.45, 0.85, 1.0, 0.68),
		Color(0.62, 0.72, 1.0, 0.62),
		Color(0.76, 0.58, 1.0, 0.56),
		Color(0.90, 0.48, 0.96, 0.50),
	]
	for k in fan.size():
		var pts: PackedVector3Array = fan[k]
		if pts.size() < 2:
			continue
		var col: Color = fan_cols[k % fan_cols.size()]
		pmesh.surface_begin(Mesh.PRIMITIVE_LINE_STRIP)
		for idx in pts.size():
			var fade := 1.0 - 0.55 * (float(idx) / float(maxi(1, pts.size())))
			pmesh.surface_set_color(Color(col.r, col.g, col.b, col.a * fade))
			pmesh.surface_add_vertex(pts[idx] * POSITION_SCALE)
		pmesh.surface_end()


func _sync_nova_waves() -> void:
	var waves: Array = GameState.sky.get_active_nova_waves() if GameState.sky != null else []
	while _nova_wave_nodes.size() < waves.size():
		var m := MeshInstance3D.new()
		var sp := SphereMesh.new()
		sp.radius = 1.0; sp.height = 2.0; sp.radial_segments = 24; sp.rings = 12
		m.mesh = sp
		var mat := StandardMaterial3D.new()
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		mat.cull_mode = BaseMaterial3D.CULL_DISABLED
		m.material_override = mat
		%Trails.add_child(m)
		_nova_wave_nodes.append(m)
	for i in _nova_wave_nodes.size():
		var node := _nova_wave_nodes[i]
		if i >= waves.size():
			node.visible = false
			continue
		var w: Dictionary = waves[i]
		node.visible = true
		node.position = (w["origin"] as Vector3) * POSITION_SCALE
		node.scale = Vector3.ONE * maxf(2.0, float(w["radius"]) * POSITION_SCALE)
		var mat := node.material_override as StandardMaterial3D
		if mat != null:
			mat.albedo_color = Color(0.95, 0.48, 1.0, 0.16) if str(w["kind"]) == "merger" else Color(1.0, 0.72, 0.28, 0.12)


func _update_camera(p_delta: float, p_bodies: Array) -> void:
	if Input.is_key_pressed(KEY_A) or Input.is_key_pressed(KEY_LEFT):
		_cam_yaw -= p_delta * 1.4
	if Input.is_key_pressed(KEY_D) or Input.is_key_pressed(KEY_RIGHT):
		_cam_yaw += p_delta * 1.4
	if Input.is_key_pressed(KEY_Q):
		_cam_pitch = clampf(_cam_pitch + p_delta * 1.1, -1.45, 1.45)
	if Input.is_key_pressed(KEY_E):
		_cam_pitch = clampf(_cam_pitch - p_delta * 1.1, -1.45, 1.45)
	if Input.is_key_pressed(KEY_W):
		_cam_dist = clampf(_cam_dist * (1.0 - p_delta * 1.4), 0.25, 3600.0)
	if Input.is_key_pressed(KEY_S):
		_cam_dist = clampf(_cam_dist * (1.0 + p_delta * 1.4), 0.25, 3600.0)
	var target := Vector3.ZERO
	if _lock_target >= 0 and _lock_target < p_bodies.size() and bool(p_bodies[_lock_target].get("alive", true)):
		target = (p_bodies[_lock_target]["position"] as Vector3) * POSITION_SCALE
	var offset := Vector3(cos(_cam_pitch) * sin(_cam_yaw), sin(_cam_pitch), cos(_cam_pitch) * cos(_cam_yaw)) * _cam_dist
	var cam := %Camera3D as Camera3D
	cam.position = target + offset
	cam.look_at(target, Vector3.UP)


func _try_pick_body(p_pos: Vector2) -> void:
	var bodies := _real_scale_bodies()
	var cam := %Camera3D as Camera3D
	var best := -1
	var best_d := 48.0
	for i in bodies.size():
		if not bool(bodies[i].get("alive", true)):
			continue
		var wp: Vector3 = (bodies[i]["position"] as Vector3) * POSITION_SCALE
		if cam.is_position_behind(wp):
			continue
		var d := cam.unproject_position(wp).distance_to(p_pos)
		if d < best_d:
			best_d = d
			best = i
	if best >= 0:
		_selected_body = best
		_refresh_inspector()


func _set_lock_target(p_idx: int) -> void:
	_lock_target = p_idx
	if p_idx == SkyModelScript.PLANET_INDEX:
		_cam_dist = minf(_cam_dist, 65.0)
	elif p_idx >= 0:
		_cam_dist = clampf(_cam_dist, 8.0, 220.0)
	else:
		_cam_dist = maxf(_cam_dist, 340.0)
	var labels := {-1: "锁定：星系质心", 3: "锁定：母星", 0: "锁定：恒星1", 1: "锁定：恒星2", 2: "锁定：恒星3"}
	%LockButton.text = str(labels.get(p_idx, "锁定视角"))
	_deck_signature = ""
	_refresh_ui()


func _cycle_lock_target() -> void:
	var order := [-1, 3, 0, 1, 2]
	var pos := order.find(_lock_target)
	_set_lock_target(order[(pos + 1) % order.size()])


func _refresh_ui() -> void:
	if not GameState.game_started or GameState.sky == null:
		return
	%PauseButton.text = "继续" if GameState.paused else "暂停"
	var sv := GameState.get_sky_view()
	var fc := GameState.get_forecast_view()
	var obs := GameState.get_observation_status()
	var au_dist := _cam_dist / maxf(1.0, GameState.sky.semi_major * POSITION_SCALE)
	var obs_tag := ""
	if int(obs.get("stage", 0)) <= 0:
		obs_tag = "无观测锁定（需至少 1 座联网望远镜）"
	elif int(obs.get("stage", 0)) >= 2:
		obs_tag = "空间望远镜实时追踪 · 已发现恒星 %d/3" % int(obs.get("discovered_count", 0))
	else:
		obs_tag = "上次观测锁定：Day %.1f（%.1f 天前）· 望远镜 %d 座 · 视差基线 %.1f km · 发现 %d/3 恒星" % [
			float(obs.get("last_obs_day", 0.0)), float(obs.get("age_days", 0.0)),
			int(obs.get("active_telescopes", 0)), float(obs.get("parallax_baseline_km", 0.0)),
			int(obs.get("discovered_count", 0))
		]
	%InfoLabel.text = "视距 %.2f AU · Day %d · %s" % [au_dist, int(floor(float(sv["day"]))), obs_tag]
	_refresh_inspector()
	_refresh_flight_deck(sv, fc, obs)


func _refresh_inspector() -> void:
	var bodies := GameState.get_bodies_snapshot()
	if _selected_body < 0 or _selected_body >= bodies.size():
		return
	var b: Dictionary = bodies[_selected_body]
	%BodyTitleLabel.text = "✦ %s" % str(b["name"])
	var metrics: Dictionary = GameState.sky.get_orbit_metrics()
	if bool(b["is_planet"]):
		var em_list := GameState.get_star_em_sources()
		var tot_wm2 := 0.0
		for src in em_list:
			tot_wm2 += float(src["flux_wm2"])
		%BodyDetailLabel.text = "半径：≈ 50 km（浓缩真实体）\n距最近恒星：%.3f AU\n接收总电磁通量：%.0f W/m²\n比机械能：%.3f\n单星稳定倒计时：%.0f / 30 天" % [
			float(metrics["nearest_star_distance"]) / maxf(1.0, GameState.sky.semi_major),
			tot_wm2, float(metrics["specific_energy"]), float(GameState.sky.single_star_stable_days)
		]
	elif not bool(b.get("discovered", true)):
		%BodyDetailLabel.text = "尚未被望远镜实测发现\n请等待行星自转或在全球经度增建光学望远镜捕捉天区。"
	else:
		%BodyDetailLabel.text = "半径：%.0f km\n黑体有效温度：%.0f K\n距母星（实测推演）：%.3f AU\n天空视直径：%.2f°" % [
			float(b.get("radius_km", 696340.0)),
			float(b.get("temp_k", 5780.0)),
			float(b.get("dist_au", 1.0)),
			float(b.get("angular_deg", 0.53))
		]


func _refresh_flight_deck(p_sv: Dictionary, p_fc: Dictionary, p_obs: Dictionary) -> void:
	var sig := "%d|%s|%s|%.2f|%.1f|%d|%d|%d|%.1f" % [
		_lock_target, str(p_sv["engine_mode"]), str(p_fc.get("focus", "balanced")),
		float(p_sv["engine_thrust"]), float(p_sv["ark_progress"]), int(p_sv["alive_stars"]),
		int(p_obs.get("stage", 0)), int(p_obs.get("active_telescopes", 0)), float(p_obs.get("last_obs_day", 0.0))
	]
	if sig == _deck_signature:
		return
	_deck_signature = sig
	var vbox: VBoxContainer = %FlightDeckVBox
	for c in vbox.get_children():
		vbox.remove_child(c)
		c.queue_free()

	var hdr := Label.new()
	hdr.text = "实测轨道观测与集合预报台"
	hdr.add_theme_font_size_override("font_size", 17)
	hdr.add_theme_color_override("font_color", UIStyleKitScript.COLOR_CYAN)
	vbox.add_child(hdr)

	var obs_lbl := Label.new()
	if int(p_obs.get("stage", 0)) >= 2:
		obs_lbl.text = "观测体制：空间望远镜实时追踪\n联网望远镜：%d 座 · 视差基线：全轨\n已锁定恒星：%d / 3" % [
			int(p_obs.get("active_telescopes", 0)), int(p_obs.get("discovered_count", 0))
		]
		obs_lbl.add_theme_color_override("font_color", UIStyleKitScript.COLOR_EMERALD)
	elif int(p_obs.get("stage", 0)) == 1:
		obs_lbl.text = "观测体制：地面望远镜断续观测\n上次锁定：Day %.1f（%.1f 天前）\n联网望远镜：%d 座 · 视差基线：%.1f km\n当前视野内恒星：%d 颗（全球布站可缩短盲窗）" % [
			float(p_obs.get("last_obs_day", 0.0)), float(p_obs.get("age_days", 0.0)),
			int(p_obs.get("active_telescopes", 0)), float(p_obs.get("parallax_baseline_km", 0.0)),
			int(p_obs.get("visible_now", 0))
		]
		obs_lbl.add_theme_color_override("font_color", UIStyleKitScript.COLOR_AMBER)
	else:
		obs_lbl.text = "未联网任何望远镜：轨道星图暂无实测快照。"
		obs_lbl.add_theme_color_override("font_color", UIStyleKitScript.COLOR_CORAL)
	obs_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	obs_lbl.add_theme_font_size_override("font_size", 14)
	vbox.add_child(obs_lbl)

	var lrow := HBoxContainer.new()
	lrow.add_theme_constant_override("separation", 4)
	for pair in [["质心", -1], ["母星", 3], ["星1", 0], ["星2", 1], ["星3", 2]]:
		var btn := Button.new()
		btn.text = str(pair[0])
		btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var tidx := int(pair[1])
		if _lock_target == tidx:
			UIStyleKitScript.apply_button_accent(btn, UIStyleKitScript.COLOR_CYAN, 0.30, 5.0, 4.0, 14)
		else:
			UIStyleKitScript.apply_compact_button(btn, 14, 5.0, 4.0)
		btn.pressed.connect(func(): _set_lock_target(tidx))
		lrow.add_child(btn)
	vbox.add_child(lrow)

	var surf_btn := Button.new()
	surf_btn.text = "◎ 切回母星地表 / 锁定区域微操"
	UIStyleKitScript.apply_button_accent(surf_btn, UIStyleKitScript.COLOR_EMERALD, 0.25, 8.0, 5.0, 14)
	surf_btn.pressed.connect(func(): get_tree().change_scene_to_file("res://scenes/game/main_screen.tscn"))
	vbox.add_child(surf_btn)

	vbox.add_child(HSeparator.new())
	var f_lbl := Label.new()
	f_lbl.text = "集合预报（8 轨）：%s" % str(p_fc.get("reliable_text", ""))
	f_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	f_lbl.add_theme_font_size_override("font_size", 14)
	vbox.add_child(f_lbl)

	var frow := HBoxContainer.new()
	frow.add_theme_constant_override("separation", 4)
	for pair in [["短中期精算", "short_precise"], ["均衡", "balanced"], ["远期粗推", "long_coarse"]]:
		var btn := Button.new()
		btn.text = str(pair[0])
		btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var fid := str(pair[1])
		if str(p_fc.get("focus", "balanced")) == fid:
			UIStyleKitScript.apply_button_accent(btn, UIStyleKitScript.COLOR_EMERALD, 0.28, 5.0, 4.0, 14)
		else:
			UIStyleKitScript.apply_compact_button(btn, 14, 5.0, 4.0)
		btn.pressed.connect(func():
			GameState.set_forecast_focus(fid)
			_deck_signature = ""
			_refresh_ui()
		)
		frow.add_child(btn)
	vbox.add_child(frow)

	vbox.add_child(HSeparator.new())
	var ehdr := Label.new()
	ehdr.text = "巨构轨道修正推力：%.2f · 方舟：%.1f%%" % [float(p_sv["engine_thrust"]), float(p_sv["ark_progress"])]
	ehdr.add_theme_font_size_override("font_size", 14)
	ehdr.add_theme_color_override("font_color", UIStyleKitScript.COLOR_AMBER)
	vbox.add_child(ehdr)

	var cur_mode := str(p_sv["engine_mode"])
	for item in ENGINE_MODE_META:
		var mid := str(item["id"])
		var btn := Button.new()
		btn.text = ("● " if mid == cur_mode else "") + str(item["name"])
		if mid == cur_mode:
			UIStyleKitScript.apply_button_accent(btn, UIStyleKitScript.COLOR_CYAN, 0.28, 6.0, 4.0, 14)
		else:
			UIStyleKitScript.apply_compact_button(btn, 14, 6.0, 4.0)
		btn.pressed.connect(func():
			var res := GameState.set_engine_mode(mid)
			if not res["ok"]:
				%InfoLabel.text = "无法点火：%s" % str(res.get("reason", ""))
			_deck_signature = ""
			_refresh_ui()
		)
		vbox.add_child(btn)
