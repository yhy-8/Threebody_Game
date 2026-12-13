class_name BuildingModels
extends RefCounted
## 第一版写实尺度 3D 建筑模型库（匹配 PLANET_RADIUS = 100.0、480×480×6 Cube-Sphere）：
## 1 格 ≈ 0.327 世界单位：1×1 建筑宽 0.30，2×2 宽 0.62，4×4 宽 1.28，32×32 巨构宽 10.4（真正宏伟而不卡通）。

const TILE_WORLD_SIZE := 0.327


static func create(p_type: String, p_size_tiles: int = 2, p_ghost: bool = false) -> Node3D:
	var root := Node3D.new()
	root.name = "B_%s" % p_type
	root.set_meta("building_type", p_type)
	var foot := maxf(0.28, float(p_size_tiles) * TILE_WORLD_SIZE * 0.92)
	var col := _color_for_type(p_type)
	var steel := _make_mat(Color(0.42, 0.48, 0.56), p_ghost, 0.0, 0.65, 0.38)
	var body_mat := _make_mat(col, p_ghost, 0.08, 0.35, 0.48)
	var glow_mat := _make_mat(col.lightened(0.28), p_ghost, 1.35, 0.1, 0.25)

	# 真实比例混凝土/合金基座
	var base_h := clampf(foot * 0.14, 0.05, 0.72)
	_add_box(root, Vector3(foot, base_h, foot), Vector3(0.0, base_h * 0.5, 0.0), steel, "Base")

	match p_type:
		"command_center":
			_add_cyl(root, foot * 0.26, foot * 0.38, foot * 0.42, Vector3(0.0, base_h + foot * 0.21, 0.0), steel, "Citadel")
			_add_box(root, Vector3(foot * 0.72, foot * 0.12, foot * 0.24), Vector3(0.0, base_h + foot * 0.10, 0.0), body_mat, "WingX")
			_add_box(root, Vector3(foot * 0.24, foot * 0.12, foot * 0.72), Vector3(0.0, base_h + foot * 0.10, 0.0), body_mat, "WingZ")
			_add_sphere(root, foot * 0.14, Vector3(0.0, base_h + foot * 0.50, 0.0), _make_mat(Color(0.36, 0.94, 1.0), p_ghost, 1.8, 0.1, 0.15), "Crystal")
		"orbital_engine":
			_add_cyl(root, foot * 0.32, foot * 0.44, foot * 0.34, Vector3(0.0, base_h + foot * 0.17, 0.0), steel, "Frame")
			_add_cyl(root, foot * 0.18, foot * 0.24, foot * 0.48, Vector3(0.0, base_h + foot * 0.42, 0.0), _make_mat(Color(0.30, 0.88, 1.0), p_ghost, 1.6, 0.4, 0.2), "Nozzle")
		"starship_yard":
			_add_box(root, Vector3(foot * 0.84, foot * 0.10, foot * 0.36), Vector3(0.0, base_h + foot * 0.06, 0.0), steel, "Gantry")
			_add_cyl(root, foot * 0.10, foot * 0.14, foot * 0.58, Vector3(0.0, base_h + foot * 0.34, 0.0), _make_mat(Color(0.95, 0.84, 0.45), p_ghost, 0.9, 0.55, 0.3), "ArkHull")
		"planetary_shield":
			_add_sphere(root, foot * 0.28, Vector3(0.0, base_h + foot * 0.18, 0.0), _make_mat(Color(0.40, 0.78, 1.0), p_ghost, 1.2, 0.2, 0.2), "EmitterDome")
		"fusion_reactor", "supercomputer":
			_add_box(root, Vector3(foot * 0.72, foot * 0.28, foot * 0.72), Vector3(0.0, base_h + foot * 0.14, 0.0), body_mat, "Hall")
			_add_cyl(root, foot * 0.18, foot * 0.22, foot * 0.24, Vector3(0.0, base_h + foot * 0.36, 0.0), glow_mat, "Core")
		"solar_array":
			_add_box(root, Vector3(foot * 0.88, foot * 0.04, foot * 0.88), Vector3(0.0, base_h + 0.06, 0.0), _make_mat(Color(0.14, 0.28, 0.58), p_ghost, 0.15, 0.75, 0.2), "Panels")
		"wireless_tx", "wireless_rx", "hub_comm":
			_add_cyl(root, foot * 0.05, foot * 0.11, foot * 0.76, Vector3(0.0, base_h + foot * 0.38, 0.0), steel, "Mast")
			_add_sphere(root, foot * 0.10, Vector3(0.0, base_h + foot * 0.78, 0.0), glow_mat, "Dish")
		"shelter", "dehydration_vault":
			_add_box(root, Vector3(foot * 0.78, foot * 0.34, foot * 0.78), Vector3(0.0, base_h + foot * 0.17, 0.0), body_mat, "Hull")
			_add_box(root, Vector3(foot * 0.80, foot * 0.04, foot * 0.80), Vector3(0.0, base_h + foot * 0.26, 0.0), glow_mat, "WindowBand")
		_:
			if p_type.begins_with("hub_"):
				_add_cyl(root, foot * 0.30, foot * 0.36, foot * 0.36, Vector3(0.0, base_h + foot * 0.18, 0.0), body_mat, "Hub")
				_add_sphere(root, foot * 0.10, Vector3(0.0, base_h + foot * 0.40, 0.0), glow_mat, "Beacon")
			else:
				_add_box(root, Vector3(foot * 0.68, foot * 0.30, foot * 0.68), Vector3(0.0, base_h + foot * 0.15, 0.0), body_mat, "Body")

	if not p_ghost:
		var ring := MeshInstance3D.new()
		ring.name = "SelectRing"
		var tm := TorusMesh.new()
		tm.inner_radius = foot * 0.56
		tm.outer_radius = foot * 0.64
		tm.rings = 24
		tm.ring_segments = 8
		ring.mesh = tm
		ring.position.y = 0.04
		ring.material_override = _make_mat(Color(0.32, 0.96, 1.0), false, 1.8)
		ring.visible = false
		root.add_child(ring)

		var dmg := MeshInstance3D.new()
		dmg.name = "DamageBeacon"
		var sp := SphereMesh.new()
		sp.radius = clampf(foot * 0.15, 0.08, 0.45)
		sp.height = sp.radius * 2.0
		dmg.mesh = sp
		dmg.position.y = base_h + foot * 0.58
		dmg.material_override = _make_mat(Color(1.0, 0.22, 0.18), false, 2.2)
		dmg.visible = false
		root.add_child(dmg)

	return root


static func update(p_node: Node3D, p_building: Dictionary, p_selected: bool, p_time: float) -> void:
	var ring := p_node.get_node_or_null("SelectRing") as MeshInstance3D
	if ring != null:
		ring.visible = p_selected
	var dmg := p_node.get_node_or_null("DamageBeacon") as MeshInstance3D
	if dmg != null:
		var is_dmg := bool(p_building.get("damaged", false))
		dmg.visible = is_dmg
		if is_dmg:
			dmg.scale = Vector3.ONE * (0.85 + 0.3 * absf(sin(p_time * 5.0)))


static func create_deposit_marker(p_kind: int) -> Node3D:
	var root := Node3D.new()
	var col := Color(0.66, 0.76, 0.90)
	if p_kind == 2:
		col = Color(0.95, 0.58, 0.20)
	elif p_kind == 3:
		col = Color(0.74, 0.44, 0.98)
	_add_cyl(root, 0.10, 0.24, 0.22, Vector3(0.0, 0.11, 0.0), _make_mat(col, false, 0.35, 0.5, 0.4), "Ore")
	return root


static func create_moving_unit_marker(p_kind: String, p_is_wreck: bool) -> MeshInstance3D:
	var m := MeshInstance3D.new()
	if p_is_wreck:
		var bx := BoxMesh.new()
		bx.size = Vector3(0.16, 0.09, 0.16)
		m.mesh = bx
		m.material_override = _make_mat(Color(0.95, 0.24, 0.18), false, 1.1)
		return m
	var bx2 := BoxMesh.new()
	var s := 0.115 if p_kind != "cc_supply" else 0.155
	bx2.size = Vector3(s, s * 0.62, s * 1.45)
	m.mesh = bx2
	var col := Color(0.96, 0.76, 0.26)
	match p_kind:
		"people": col = Color(0.32, 0.92, 0.58)
		"comm": col = Color(0.76, 0.52, 1.0)
		"repair": col = Color(0.32, 0.86, 1.0)
		"cc_supply": col = Color(1.0, 0.94, 0.60)
	m.material_override = _make_mat(col, false, 0.55, 0.35, 0.35)
	return m


static func _color_for_type(p_type: String) -> Color:
	match p_type:
		"command_center": return Color(0.28, 0.80, 0.98)
		"shelter", "nursery": return Color(0.38, 0.78, 0.56)
		"dehydrator", "dehydration_vault": return Color(0.88, 0.68, 0.32)
		"hub_material": return Color(0.92, 0.68, 0.24)
		"hub_people": return Color(0.32, 0.84, 0.54)
		"hub_comm", "wireless_tx", "wireless_rx": return Color(0.72, 0.48, 0.96)
		"hub_water", "water_pump", "rain_collector", "ice_melter": return Color(0.26, 0.70, 0.96)
		"hub_power", "hand_generator", "solar_array", "thermal_plant", "fusion_reactor": return Color(0.96, 0.82, 0.28)
		"hub_thermal", "heater_station": return Color(0.96, 0.42, 0.28)
		"exchanger": return Color(0.86, 0.88, 0.94)
		"farm": return Color(0.30, 0.72, 0.34)
		"mine_stone", "mine_fuel", "alloy_foundry": return Color(0.64, 0.58, 0.50)
		"observatory", "mech_lab", "thermo_lab", "nuclear_lab", "supercomputer": return Color(0.42, 0.82, 0.95)
		"planetary_shield": return Color(0.40, 0.70, 0.98)
		"orbital_engine": return Color(0.32, 0.86, 0.98)
		"starship_yard": return Color(0.94, 0.76, 0.36)
	return Color(0.68, 0.76, 0.86)


static func _make_mat(p_color: Color, p_ghost: bool, p_emit: float = 0.0, p_metal: float = 0.25, p_rough: float = 0.48) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(p_color.r, p_color.g, p_color.b, 0.55 if p_ghost else 1.0)
	if p_ghost:
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	if p_emit > 0.01:
		mat.emission_enabled = true
		mat.emission = p_color
		mat.emission_energy_multiplier = p_emit
	mat.roughness = p_rough
	mat.metallic = p_metal
	return mat


static func _add_box(p_parent: Node3D, p_size: Vector3, p_pos: Vector3, p_mat: Material, p_name: String) -> void:
	var mi := MeshInstance3D.new()
	mi.name = p_name
	var m := BoxMesh.new()
	m.size = p_size
	mi.mesh = m
	mi.position = p_pos
	mi.material_override = p_mat
	p_parent.add_child(mi)


static func _add_cyl(p_parent: Node3D, p_top: float, p_bot: float, p_h: float, p_pos: Vector3, p_mat: Material, p_name: String) -> void:
	var mi := MeshInstance3D.new()
	mi.name = p_name
	var m := CylinderMesh.new()
	m.top_radius = p_top
	m.bottom_radius = p_bot
	m.height = p_h
	m.radial_segments = 16
	mi.mesh = m
	mi.position = p_pos
	mi.material_override = p_mat
	p_parent.add_child(mi)


static func _add_sphere(p_parent: Node3D, p_r: float, p_pos: Vector3, p_mat: Material, p_name: String) -> void:
	var mi := MeshInstance3D.new()
	mi.name = p_name
	var m := SphereMesh.new()
	m.radius = p_r
	m.height = p_r * 2.0
	m.radial_segments = 16
	m.rings = 10
	mi.mesh = m
	mi.position = p_pos
	mi.material_override = p_mat
	p_parent.add_child(mi)
