extends Control
## v2 3D 星图与移山驭星领航台：实时三恒星/母星轨道、按预报能力截断的预测航线、卫星发射与行星推进控制。

const UIStyleKitScript = preload("res://scripts/ui/ui_style_kit.gd")
const SkyModelScript = preload("res://scripts/sim/sky_model.gd")

const POSITION_SCALE := 0.5
const ENGINE_MODE_META: Array = [
	{"id": "off", "name": "推进待机", "nav": false},
	{"id": "prograde", "name": "顺轨抬升（远离烈日）", "nav": false},
	{"id": "retrograde", "name": "逆轨收缩（挽回严寒）", "nav": false},
	{"id": "radial_evade", "name": "径向斥离（紧急避撞）", "nav": false},
	{"id": "stabilize", "name": "恒温锚定（驯服三体）", "nav": true},
	{"id": "escape", "name": "星际逃逸（流浪行星）", "nav": true},
]

var _cam_yaw: float = 0.4
var _cam_pitch: float = 0.45
var _cam_dist: float = 520.0
var _lock_planet: bool = false
var _dragging: bool = false
var _down_pos := Vector2.ZERO
var _last_pos := Vector2.ZERO
var _selected_body: int = 3
var _trails: Array[Array] = [[], [], [], []]
var _trail_mesh_inst: MeshInstance3D
var _pred_mesh_inst: MeshInstance3D
var _deck_signature: String = ""


func _ready() -> void:
	EventBus.screen_changed.emit("starmap")
	%BackButton.pressed.connect(func(): get_tree().change_scene_to_file("res://scenes/game/main_screen.tscn"))
	%PauseButton.pressed.connect(func(): GameState.toggle_pause())
	%LockButton.pressed.connect(_toggle_lock)
	%HelpButton.pressed.connect(func(): %HelpPanel.visible = not %HelpPanel.visible)
	%CloseHelpButton.pressed.connect(func(): %HelpPanel.visible = false)
	%RestartButton.pressed.connect(func():
		GameState.reset()
		get_tree().change_scene_to_file("res://scenes/main_menu/start_game_menu.tscn")
	)

	_setup_environment()
	_setup_line_meshes()
	%CelestialBodies.configure({
		"position_scale": POSITION_SCALE,
		"radius_scale": 0.5,
		"include_planet": true,
		"planet_grid": true,
		"stellar_lights": true,
	})
	if GameState.game_started:
		%CelestialBodies.rebuild_bodies(GameState.get_bodies_snapshot())
	GameState.state_updated.connect(_refresh_ui)
	_refresh_ui()


func _process(p_delta: float) -> void:
	if not GameState.game_started or GameState.sky == null:
		return
	var bodies := GameState.get_bodies_snapshot()
	%CelestialBodies.update_bodies(bodies)
	for i in mini(4, bodies.size()):
		var pt: Vector3 = (bodies[i]["position"] as Vector3) * POSITION_SCALE
		var tr: Array = _trails[i]
		if tr.is_empty() or (tr[-1] as Vector3).distance_to(pt) > 1.5:
			tr.append(pt)
			if tr.size() > 160:
				tr.pop_front()
	_redraw_lines(bodies)
	_update_camera(p_delta, bodies)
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
			_cam_dist = clampf(_cam_dist * 0.88, 60.0, 2200.0)
		elif mb.button_index == MOUSE_BUTTON_WHEEL_DOWN and mb.pressed:
			_cam_dist = clampf(_cam_dist * 1.14, 60.0, 2200.0)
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
	env.background_color = Color(0.012, 0.018, 0.036)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.22, 0.28, 0.42)
	env.ambient_light_energy = 0.55
	%WorldEnvironment.environment = env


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
	_pred_mesh_inst.material_override = pmat
	%Trails.add_child(_pred_mesh_inst)


func _redraw_lines(p_bodies: Array) -> void:
	var tmesh := _trail_mesh_inst.mesh as ImmediateMesh
	tmesh.clear_surfaces()
	for i in mini(4, p_bodies.size()):
		var tr: Array = _trails[i]
		if tr.size() < 2:
			continue
		var col: Color = p_bodies[i]["color"]
		tmesh.surface_begin(Mesh.PRIMITIVE_LINE_STRIP)
		for pt in tr:
			tmesh.surface_set_color(col * 0.6)
			tmesh.surface_add_vertex(pt)
		tmesh.surface_end()

	var pmesh := _pred_mesh_inst.mesh as ImmediateMesh
	pmesh.clear_surfaces()
	var pred: Array = GameState.get_public_orbit_prediction(220)
	if pred.size() == 4:
		for i in 4:
			var pts: PackedVector3Array = pred[i]
			if pts.size() < 2:
				continue
			var col: Color = Color(0.32, 0.96, 1.0) if i == SkyModelScript.PLANET_INDEX else (p_bodies[i]["color"] as Color).lerp(Color.WHITE, 0.25)
			pmesh.surface_begin(Mesh.PRIMITIVE_LINE_STRIP)
			for idx in pts.size():
				pmesh.surface_set_color(col)
				pmesh.surface_add_vertex(pts[idx] * POSITION_SCALE)
			pmesh.surface_end()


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
		_cam_dist = clampf(_cam_dist * (1.0 - p_delta * 1.2), 60.0, 2200.0)
	if Input.is_key_pressed(KEY_S):
		_cam_dist = clampf(_cam_dist * (1.0 + p_delta * 1.2), 60.0, 2200.0)

	var target := Vector3.ZERO
	if _lock_planet and p_bodies.size() > SkyModelScript.PLANET_INDEX:
		target = (p_bodies[SkyModelScript.PLANET_INDEX]["position"] as Vector3) * POSITION_SCALE
	var offset := Vector3(
		cos(_cam_pitch) * sin(_cam_yaw),
		sin(_cam_pitch),
		cos(_cam_pitch) * cos(_cam_yaw)
	) * _cam_dist
	var cam := %Camera3D as Camera3D
	cam.position = target + offset
	cam.look_at(target, Vector3.UP)


func _try_pick_body(p_pos: Vector2) -> void:
	var bodies := GameState.get_bodies_snapshot()
	var cam := %Camera3D as Camera3D
	var best := -1
	var best_d := 48.0
	for i in bodies.size():
		var world_p: Vector3 = (bodies[i]["position"] as Vector3) * POSITION_SCALE
		if cam.is_position_behind(world_p):
			continue
		var sp := cam.unproject_position(world_p)
		var d := sp.distance_to(p_pos)
		if d < best_d:
			best_d = d
			best = i
	if best >= 0:
		_selected_body = best
		_refresh_inspector()


func _toggle_lock() -> void:
	_lock_planet = not _lock_planet
	%LockButton.text = "解锁视角" if _lock_planet else "锁定行星"


func _refresh_ui() -> void:
	if not GameState.game_started or GameState.sky == null:
		return
	%PauseButton.text = "继续" if GameState.paused else "暂停"
	var sv := GameState.get_sky_view()
	var fc := GameState.get_forecast_view()
	var pred_txt := "轨道预测：%d 天（%s）" % [int(fc.get("available", 0)), str(fc.get("source", ""))]
	if not bool(GameState.research.get_modifiers().get("orbit_prediction_unlocked", false)) and not GameState.developer_mode:
		pred_txt = "研究「天体力学」后在星图显示预测轨道"
	%InfoLabel.text = "第 %d 天 · %s · 全球 %.1f°C · %s · 空格暂停 · Esc 返回" % [
		int(floor(float(sv["day"]))), str(sv["title"]), float(sv["climate"]["temperature"]), pred_txt
	]
	_refresh_inspector()
	_refresh_flight_deck(sv)


func _refresh_inspector() -> void:
	var bodies := GameState.get_bodies_snapshot()
	if _selected_body < 0 or _selected_body >= bodies.size():
		return
	var b: Dictionary = bodies[_selected_body]
	%BodyTitleLabel.text = "✦ %s" % str(b["name"])
	var metrics: Dictionary = GameState.sky.get_orbit_metrics()
	if bool(b["is_planet"]):
		var eng_txt := "未点火"
		for item in ENGINE_MODE_META:
			if str(item["id"]) == GameState.sky.engine_mode and GameState.sky.engine_mode != "off":
				eng_txt = str(item["name"])
				break
		%BodyDetailLabel.text = "质量：%.1f\n距三体质心：%.0f\n距最近恒星：%.0f\n比机械能：%.3f（>0 即逃逸）\n行星发动机：%.1f 单位 · 模式：%s" % [
			float(b["mass"]), float(metrics["barycenter_distance"]), float(metrics["nearest_star_distance"]),
			float(metrics["specific_energy"]), float(GameState.economy.active_engine_units), eng_txt
		]
	else:
		var ppos: Vector3 = bodies[SkyModelScript.PLANET_INDEX]["position"]
		var dist := ppos.distance_to(b["position"])
		%BodyDetailLabel.text = "质量：%.0f\n半径：%.1f\n距母星距离：%.0f\n相对速度：%.2f" % [
			float(b["mass"]), float(b["radius"]), dist, (b["velocity"] as Vector3).length()
		]
	call_deferred("_fit_panel_height", %BodyInspectorPanel)


func _fit_panel_height(p_panel: PanelContainer) -> void:
	var w := maxf(p_panel.custom_minimum_size.x, p_panel.size.x)
	if w > 1.0:
		p_panel.size = Vector2(w, 1.0)


func _refresh_flight_deck(p_sv: Dictionary) -> void:
	var sig := "%s|%d|%s|%.1f|%s" % [
		str(p_sv["engine_mode"]), int(p_sv["satellites"]), str(p_sv["satellite_building"]),
		float(p_sv["engine_units"]), str(GameState.research.completed.size())
	]
	if sig == _deck_signature:
		return
	_deck_signature = sig
	var vbox: VBoxContainer = %FlightDeckVBox
	for c in vbox.get_children():
		vbox.remove_child(c)
		c.queue_free()

	var hdr := Label.new()
	hdr.text = "移山驭星领航台"
	hdr.add_theme_font_size_override("font_size", 19)
	hdr.add_theme_color_override("font_color", UIStyleKitScript.COLOR_CYAN)
	vbox.add_child(hdr)

	var sat_lbl := Label.new()
	sat_lbl.text = "在轨遥测卫星：%d / 12（3 颗探明全球资源，每颗延长乱纪元预报 +10 天）" % int(p_sv["satellites"])
	sat_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	sat_lbl.add_theme_font_size_override("font_size", 14)
	vbox.add_child(sat_lbl)

	var sat_btn := Button.new()
	UIStyleKitScript.apply_compact_button(sat_btn, 15, 12.0, 7.0)
	if bool(p_sv["satellite_building"]):
		sat_btn.text = "卫星制造中 %.0f%%" % (float(p_sv["satellite_progress"]) * 100.0)
		sat_btn.disabled = true
	else:
		sat_btn.text = "发射近地遥测卫星"
		sat_btn.pressed.connect(func():
			GameState.launch_satellite()
			_deck_signature = ""
			_refresh_ui()
		)
	vbox.add_child(sat_btn)

	vbox.add_child(HSeparator.new())
	var ehdr := Label.new()
	ehdr.text = "行星发动机（当前运转 %.1f 单位）" % float(p_sv["engine_units"])
	ehdr.add_theme_font_size_override("font_size", 15)
	ehdr.add_theme_color_override("font_color", UIStyleKitScript.COLOR_AMBER)
	vbox.add_child(ehdr)

	var cur_mode := str(p_sv["engine_mode"])
	for item in ENGINE_MODE_META:
		var mid := str(item["id"])
		var btn := Button.new()
		btn.text = ("● " if mid == cur_mode else "") + str(item["name"])
		if mid == cur_mode:
			btn.add_theme_font_size_override("font_size", 15)
			UIStyleKitScript.apply_button_accent(btn, UIStyleKitScript.COLOR_CYAN, 0.30, 12.0, 7.0)
		else:
			UIStyleKitScript.apply_compact_button(btn, 15, 12.0, 7.0)
		btn.pressed.connect(func():
			var res := GameState.set_engine_mode(mid)
			if not res["ok"]:
				%InfoLabel.text = "无法切换推进模式：%s" % str(res.get("reason", ""))
			_deck_signature = ""
			_refresh_ui()
		)
		vbox.add_child(btn)
	call_deferred("_fit_panel_height", %FlightDeckPanel)
