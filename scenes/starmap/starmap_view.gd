extends Control
## v2 3D 星图与移山驭星领航台：实时三恒星/母星轨道、按预报能力截断的预测航线、卫星发射与行星推进控制。

const UIStyleKitScript = preload("res://scripts/ui/ui_style_kit.gd")
const SkyModelScript = preload("res://scripts/sim/sky_model.gd")

const POSITION_SCALE := 0.5
const ENGINE_MODE_META: Array = [
	{"id": "off", "name": "推进待机", "nav": false},
	{"id": "evade_star", "name": "紧急避撞（偏转远离恒星）", "nav": false},
	{"id": "prograde", "name": "顺轨抬升（远离烈日）", "nav": false},
	{"id": "retrograde", "name": "逆轨收缩（捕获入轨/回暖）", "nav": false},
	{"id": "stabilize", "name": "恒温锚定（驯服恒星）", "nav": true},
	{"id": "escape", "name": "星际逃逸（流浪母星远航）", "nav": true},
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
var _nova_wave_nodes: Array[MeshInstance3D] = []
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
		if not bool(bodies[i].get("alive", true)):
			_trails[i].clear()
			continue
		var pt: Vector3 = (bodies[i]["position"] as Vector3) * POSITION_SCALE
		var tr: Array = _trails[i]
		if tr.is_empty() or (tr[-1] as Vector3).distance_to(pt) > 1.5:
			tr.append(pt)
			if tr.size() > 160:
				tr.pop_front()
	_redraw_lines(bodies)
	_sync_nova_waves()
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
	# 当行星发动机点火时，同时绘制无干预自然轨迹（暖红线）进行双轨对比
	var nat_pts: PackedVector3Array = GameState.get_natural_orbit_prediction(220)
	if nat_pts.size() >= 2:
		pmesh.surface_begin(Mesh.PRIMITIVE_LINE_STRIP)
		for idx in nat_pts.size():
			pmesh.surface_set_color(Color(1.0, 0.34, 0.28, 0.85))
			pmesh.surface_add_vertex(nat_pts[idx] * POSITION_SCALE)
		pmesh.surface_end()


func _sync_nova_waves() -> void:
	var waves: Array = GameState.sky.get_active_nova_waves() if GameState.sky != null else []
	while _nova_wave_nodes.size() < waves.size():
		var m := MeshInstance3D.new()
		var sp := SphereMesh.new()
		sp.radius = 1.0
		sp.height = 2.0
		sp.radial_segments = 28
		sp.rings = 14
		m.mesh = sp
		var mat := StandardMaterial3D.new()
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		mat.cull_mode = BaseMaterial3D.CULL_DISABLED
		mat.albedo_color = Color(1.0, 0.58, 0.85, 0.16)
		m.material_override = mat
		%Trails.add_child(m)
		_nova_wave_nodes.append(m)
	for i in _nova_wave_nodes.size():
		var node := _nova_wave_nodes[i]
		if i >= waves.size():
			node.visible = false
			continue
		var w: Dictionary = waves[i]
		var r := maxf(2.0, float(w["radius"]) * POSITION_SCALE)
		node.visible = true
		node.position = (w["origin"] as Vector3) * POSITION_SCALE
		node.scale = Vector3.ONE * r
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
	%InfoLabel.text = "星系#%d · 第 %d 天 · %s · 全球 %.1f°C · 潮汐 %.1fx · %s · 空格暂停 · Esc 返回" % [
		int(sv.get("star_system_index", 1)),
		int(floor(float(sv["day"]))), str(sv["title"]), float(sv["climate"]["temperature"]),
		float(sv["climate"].get("tide", 1.0)), pred_txt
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
	var ark: Dictionary = p_sv.get("ark", {})
	var defs: Dictionary = p_sv.get("defenses", {})
	var metrics: Dictionary = p_sv.get("metrics", {})
	var can_jump := bool(metrics.get("can_interstellar_jump", false)) or GameState.developer_mode
	var sig := "%s|%d|%s|%.2f|%d|%d|%s|%s|%s|%.1f|%s" % [
		str(p_sv["engine_mode"]), int(p_sv["satellites"]), str(p_sv["satellite_building"]),
		float(p_sv["engine_units"]), GameState.research.completed.size(),
		int(ark.get("stage", 0)), str(ark.get("building", false)),
		str(defs.get("shield_enabled", true)), str(defs.get("mirror_mode", "off")),
		float(defs.get("shield_strength", 0.0)) + float(defs.get("mirror_strength", 0.0)),
		str(can_jump),
	]
	if sig == _deck_signature:
		return
	_deck_signature = sig
	var vbox: VBoxContainer = %FlightDeckVBox
	for c in vbox.get_children():
		vbox.remove_child(c)
		c.queue_free()

	var hdr := Label.new()
	hdr.text = "行星防卫与移山领航台"
	hdr.add_theme_font_size_override("font_size", 18)
	hdr.add_theme_color_override("font_color", UIStyleKitScript.COLOR_CYAN)
	vbox.add_child(hdr)

	# 1. 行星级能量防卫（应对恒星耀斑与正面融合新星）
	var def_hdr := Label.new()
	def_hdr.text = "磁层护盾 %.0f%%（%d座） · 轨道镜 %.0f%%（%d座）" % [
		float(defs.get("shield_strength", 0.0)) * 100.0, int(defs.get("shield_count", 0)),
		float(defs.get("mirror_strength", 0.0)) * 100.0, int(defs.get("mirror_count", 0)),
	]
	def_hdr.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	def_hdr.add_theme_font_size_override("font_size", 13)
	def_hdr.add_theme_color_override("font_color", Color(0.76, 0.86, 1.0))
	vbox.add_child(def_hdr)

	var sh_row := HBoxContainer.new()
	sh_row.add_theme_constant_override("separation", 6)
	var sh_btn := Button.new()
	var sh_on := bool(defs.get("shield_enabled", true))
	sh_btn.text = "护盾：开" if sh_on else "护盾：待机"
	sh_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	UIStyleKitScript.apply_button_accent(sh_btn, UIStyleKitScript.COLOR_CYAN if sh_on else UIStyleKitScript.COLOR_AMBER, 0.22, 8.0, 4.0)
	sh_btn.pressed.connect(func():
		GameState.set_shield_enabled(not sh_on)
		_deck_signature = ""
		_refresh_ui()
	)
	sh_row.add_child(sh_btn)
	for mpair in [["遮阳", "shade"], ["关镜", "off"], ["聚光", "focus"]]:
		var mb := Button.new()
		mb.text = str(mpair[0])
		var mm := str(mpair[1])
		if str(defs.get("mirror_mode", "off")) == mm:
			UIStyleKitScript.apply_button_accent(mb, UIStyleKitScript.COLOR_EMERALD, 0.28, 7.0, 4.0)
		else:
			UIStyleKitScript.apply_compact_button(mb, 13, 7.0, 4.0)
		mb.pressed.connect(func():
			GameState.set_mirror_mode(mm)
			_deck_signature = ""
			_refresh_ui()
		)
		sh_row.add_child(mb)
	vbox.add_child(sh_row)

	# 2. 遥测卫星与星海方舟播火
	vbox.add_child(HSeparator.new())
	var sat_btn := Button.new()
	UIStyleKitScript.apply_compact_button(sat_btn, 13, 10.0, 5.0)
	if bool(p_sv["satellite_building"]):
		sat_btn.text = "卫星制造中 %.0f%%（在轨 %d/12）" % [float(p_sv["satellite_progress"]) * 100.0, int(p_sv["satellites"])]
		sat_btn.disabled = true
	else:
		sat_btn.text = "发射遥测卫星（在轨 %d/12）" % int(p_sv["satellites"])
		sat_btn.pressed.connect(func():
			GameState.launch_satellite()
			_deck_signature = ""
			_refresh_ui()
		)
	vbox.add_child(sat_btn)

	var ark_btn := Button.new()
	UIStyleKitScript.apply_compact_button(ark_btn, 13, 10.0, 5.0)
	if bool(ark.get("building", false)):
		ark_btn.text = "方舟总装：%s (%.0f%%)" % [str(ark.get("next_name", "")), float(ark.get("progress", 0.0)) * 100.0]
		ark_btn.disabled = true
	elif int(ark.get("stage", 0)) >= int(ark.get("total_stages", 4)):
		ark_btn.text = "★ 星海方舟已启航播火"
		ark_btn.disabled = true
	else:
		ark_btn.text = "方舟(%d/%d)：%s" % [int(ark.get("stage", 0)), int(ark.get("total_stages", 4)), str(ark.get("next_name", ""))]
		ark_btn.pressed.connect(func():
			var res := GameState.advance_ark_stage()
			if not res["ok"]:
				%InfoLabel.text = "无法推进方舟：%s" % str(res.get("reason", ""))
			_deck_signature = ""
			_refresh_ui()
		)
	vbox.add_child(ark_btn)

	# 3. 轨道推力与双轨变轨预演
	vbox.add_child(HSeparator.new())
	var dome_txt := " · 余热穹顶开启" if bool(p_sv.get("thermal_dome", false)) else ""
	var ehdr := Label.new()
	ehdr.text = "轨道推力：%.2f 单位%s" % [float(p_sv["engine_units"]), dome_txt]
	ehdr.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	ehdr.add_theme_font_size_override("font_size", 14)
	ehdr.add_theme_color_override("font_color", UIStyleKitScript.COLOR_AMBER)
	vbox.add_child(ehdr)

	var cur_mode := str(p_sv["engine_mode"])
	if float(p_sv["engine_units"]) > 0.05 or GameState.developer_mode:
		var preview := GameState.get_maneuver_preview(cur_mode)
		if not preview.is_empty():
			var nat: Dictionary = preview.get("natural", {})
			var st: Dictionary = preview.get("steered", {})
			var p_lbl := Label.new()
			if bool(preview.get("averted_impact", false)):
				p_lbl.text = "✓ 移山改命！红线 +%d 天撞星 → 青线已安全避撞（最近距 %.0f）" % [int(nat["hit_star_day"]), float(st["min_star_dist"])]
				p_lbl.add_theme_color_override("font_color", UIStyleKitScript.COLOR_EMERALD)
			elif int(st.get("hit_star_day", -1)) > 0:
				p_lbl.text = "☄ 危险：当前轨迹 +%d 天将撞击「%s」！请切紧急避撞或加建推力！" % [int(st["hit_star_day"]), str(st.get("hit_star_name", "恒星"))]
				p_lbl.add_theme_color_override("font_color", UIStyleKitScript.COLOR_CORAL)
			elif int(st.get("merger_day", -1)) > 0:
				p_lbl.text = "☢ 预警：+%d 天将发生恒星正面碰撞！请开启磁层护盾与遮阳镜！" % int(st["merger_day"])
				p_lbl.add_theme_color_override("font_color", UIStyleKitScript.COLOR_AMBER)
			else:
				var ed := int(st.get("escape_day", -1))
				p_lbl.text = "双轨预检：未来 260 天无撞星（最近距 %.0f%s）" % [
					float(st.get("min_star_dist", 0.0)),
					"，+%d 天可达跃迁逃逸" % ed if ed > 0 else ""
				]
				p_lbl.add_theme_color_override("font_color", UIStyleKitScript.COLOR_EMERALD)
			p_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			p_lbl.add_theme_font_size_override("font_size", 12)
			vbox.add_child(p_lbl)

	for item in ENGINE_MODE_META:
		var mid := str(item["id"])
		var btn := Button.new()
		btn.text = ("● " if mid == cur_mode else "") + str(item["name"])
		if mid == cur_mode:
			btn.add_theme_font_size_override("font_size", 13)
			UIStyleKitScript.apply_button_accent(btn, UIStyleKitScript.COLOR_CYAN, 0.30, 10.0, 5.0)
		else:
			UIStyleKitScript.apply_compact_button(btn, 13, 10.0, 5.0)
		btn.pressed.connect(func():
			var res := GameState.set_engine_mode(mid)
			if not res["ok"]:
				%InfoLabel.text = "无法切换推进模式：%s" % str(res.get("reason", ""))
			_deck_signature = ""
			_refresh_ui()
		)
		vbox.add_child(btn)

	# 4. 跨星系流浪跃迁按钮（逃逸出原星系后激活）
	if can_jump:
		vbox.add_child(HSeparator.new())
		var jump_btn := Button.new()
		jump_btn.text = "🌌 驶入第 %d 号全新三体星系" % (int(p_sv.get("star_system_index", 1)) + 1)
		UIStyleKitScript.apply_button_accent(jump_btn, UIStyleKitScript.COLOR_EMERALD, 0.35, 10.0, 7.0)
		jump_btn.pressed.connect(func():
			var res := GameState.jump_to_new_star_system()
			if res["ok"]:
				for tr in _trails:
					(tr as Array).clear()
				%CelestialBodies.rebuild_bodies(GameState.get_bodies_snapshot())
				_deck_signature = ""
				_refresh_ui()
		)
		vbox.add_child(jump_btn)
	call_deferred("_fit_panel_height", %FlightDeckPanel)
