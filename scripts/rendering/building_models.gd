class_name BuildingModels
extends RefCounted
## v2 程序化 3D 建筑、资源点、遗迹与卫星模型库（适配半径 10 的球面建筑位）。

static var _mat_cache: Dictionary = {}

const MODEL_SCALE := 1.45


static func create(p_type: String, p_ghost: bool = false) -> Node3D:
	var root := Node3D.new()
	root.name = "Model_%s" % p_type
	root.set_meta("building_type", p_type)

	var body := Node3D.new()
	body.name = "Body"
	body.scale = Vector3.ONE * MODEL_SCALE
	root.add_child(body)

	_build_archetype(body, p_type)

	if p_ghost:
		_apply_ghost_material(body)
		return root

	var scaffold := MeshInstance3D.new()
	scaffold.name = "Scaffold"
	var sbox := BoxMesh.new()
	sbox.size = Vector3(0.56, 0.44, 0.56)
	scaffold.mesh = sbox
	scaffold.position = Vector3(0.0, 0.22, 0.0)
	scaffold.material_override = _unshaded("scaffold", Color(1.0, 0.78, 0.28, 0.30), true)
	scaffold.visible = false
	root.add_child(scaffold)

	var beacon := MeshInstance3D.new()
	beacon.name = "StatusBeacon"
	var orb := SphereMesh.new()
	orb.radius = 0.06
	orb.height = 0.12
	orb.radial_segments = 10
	orb.rings = 5
	beacon.mesh = orb
	beacon.position = Vector3(0.0, 0.68, 0.0)
	var bmat := StandardMaterial3D.new()
	bmat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	bmat.albedo_color = Color(0.28, 0.92, 0.62)
	beacon.material_override = bmat
	beacon.visible = false
	root.add_child(beacon)

	var ring := MeshInstance3D.new()
	ring.name = "SelectionRing"
	var torus := TorusMesh.new()
	torus.inner_radius = 0.36
	torus.outer_radius = 0.43
	torus.rings = 22
	torus.ring_segments = 8
	ring.mesh = torus
	ring.position = Vector3(0.0, 0.04, 0.0)
	ring.material_override = _unshaded("selection_ring", Color(1.0, 0.90, 0.35, 0.96), false)
	ring.visible = false
	root.add_child(ring)

	return root


static func update(p_node: Node3D, p_item: Dictionary, p_selected: bool, p_time: float, p_engine_firing: bool = false) -> void:
	if p_node == null:
		return
	var state: String = str(p_item.get("state", "active"))
	var progress: float = clampf(float(p_item.get("progress", 1.0)), 0.0, 1.0)
	var durability: float = clampf(float(p_item.get("durability", 1.0)), 0.0, 1.0)
	var btype: String = str(p_item.get("type", p_node.get_meta("building_type", "")))

	var body := p_node.get_node_or_null("Body") as Node3D
	var scaffold := p_node.get_node_or_null("Scaffold") as Node3D
	var beacon := p_node.get_node_or_null("StatusBeacon") as MeshInstance3D
	var ring := p_node.get_node_or_null("SelectionRing") as Node3D

	if body != null:
		if state == "building":
			var h := lerpf(0.22, 1.0, progress)
			body.scale = Vector3(MODEL_SCALE, MODEL_SCALE * h, MODEL_SCALE)
		elif state == "ruin":
			body.scale = Vector3(MODEL_SCALE, MODEL_SCALE * 0.38, MODEL_SCALE)
		else:
			body.scale = Vector3.ONE * MODEL_SCALE

		var dish := body.get_node_or_null("SpinPart") as Node3D
		if dish != null and state == "active":
			dish.rotation.y = p_time * 0.7

		var plume := body.get_node_or_null("ThrustPlume") as Node3D
		if plume != null:
			var active_plume := btype == "planetary_engine" and state == "active" and p_engine_firing
			plume.visible = active_plume
			if active_plume:
				var pulse := 1.0 + 0.12 * sin(p_time * 11.0)
				plume.scale = Vector3(1.0, pulse, 1.0)

	if scaffold != null:
		scaffold.visible = state == "building"

	if ring != null:
		ring.visible = p_selected

	if beacon != null:
		var show_beacon := state in ["building", "disabled", "ruin"] or durability < 0.6
		beacon.visible = show_beacon
		if show_beacon:
			var bmat := beacon.material_override as StandardMaterial3D
			if bmat != null:
				if state == "ruin" or durability < 0.5:
					var blink := 0.55 + 0.45 * sin(p_time * 6.0)
					bmat.albedo_color = Color(1.0, 0.25, 0.22) * blink
				elif state == "building":
					bmat.albedo_color = Color(1.0, 0.80, 0.28)
				elif state == "disabled":
					bmat.albedo_color = Color(0.58, 0.64, 0.72)
				else:
					bmat.albedo_color = Color(1.0, 0.62, 0.24)


static func create_deposit_marker(p_deposit: String) -> Node3D:
	var root := Node3D.new()
	root.name = "Deposit_%s" % p_deposit
	var color := deposit_color(p_deposit)
	var mesh_inst := MeshInstance3D.new()
	match p_deposit:
		"metal":
			var prism := PrismMesh.new()
			prism.size = Vector3(0.24, 0.20, 0.24)
			mesh_inst.mesh = prism
			mesh_inst.position = Vector3(0.0, 0.10, 0.0)
		"rare":
			var oct := SphereMesh.new()
			oct.radius = 0.13
			oct.height = 0.28
			oct.radial_segments = 6
			oct.rings = 3
			mesh_inst.mesh = oct
			mesh_inst.position = Vector3(0.0, 0.14, 0.0)
		"geothermal":
			var cone := CylinderMesh.new()
			cone.top_radius = 0.06
			cone.bottom_radius = 0.18
			cone.height = 0.16
			cone.radial_segments = 8
			mesh_inst.mesh = cone
			mesh_inst.position = Vector3(0.0, 0.08, 0.0)
		_:
			var disc := CylinderMesh.new()
			disc.top_radius = 0.15
			disc.bottom_radius = 0.18
			disc.height = 0.04
			disc.radial_segments = 10
			mesh_inst.mesh = disc
			mesh_inst.position = Vector3(0.0, 0.025, 0.0)
	mesh_inst.material_override = _pbr("dep_%s" % p_deposit, color, 0.35, 0.45, color * 0.55)
	root.add_child(mesh_inst)
	return root


static func deposit_color(p_deposit: String) -> Color:
	match p_deposit:
		"algae":
			return Color(0.18, 0.82, 0.72)
		"fertile":
			return Color(0.46, 0.88, 0.32)
		"metal":
			return Color(0.76, 0.80, 0.88)
		"fuel":
			return Color(0.95, 0.58, 0.22)
		"rare":
			return Color(0.78, 0.44, 1.0)
		"geothermal":
			return Color(1.0, 0.34, 0.16)
		_:
			return Color(0.7, 0.75, 0.85)


static func create_ruin_marker(p_excavated: bool = false) -> Node3D:
	var root := Node3D.new()
	root.name = "RuinMarker"
	var accent := Color(0.32, 0.94, 0.72) if p_excavated else Color(1.0, 0.80, 0.32)
	var ring := MeshInstance3D.new()
	var torus := TorusMesh.new()
	torus.inner_radius = 0.22
	torus.outer_radius = 0.28
	torus.rings = 18
	torus.ring_segments = 6
	ring.mesh = torus
	ring.position = Vector3(0.0, 0.03, 0.0)
	ring.material_override = _unshaded("ruin_ring_%s" % str(p_excavated), Color(accent, 0.88), true)
	root.add_child(ring)

	for i in 4:
		var ang := float(i) * TAU / 4.0 + 0.35
		var stone := MeshInstance3D.new()
		var box := BoxMesh.new()
		box.size = Vector3(0.06, 0.28 + 0.05 * float(i % 2), 0.08)
		stone.mesh = box
		stone.position = Vector3(cos(ang) * 0.14, 0.14, sin(ang) * 0.14)
		stone.rotation_degrees = Vector3(float(i * 4 - 6), rad_to_deg(-ang), 5.0)
		stone.material_override = _pbr("ruin_stone_%s" % str(p_excavated), Color(0.46, 0.50, 0.58), 0.75, 0.25, accent * 0.24)
		root.add_child(stone)

	var crystal := MeshInstance3D.new()
	var oct := SphereMesh.new()
	oct.radius = 0.07
	oct.height = 0.16
	oct.radial_segments = 6
	oct.rings = 3
	crystal.mesh = oct
	crystal.position = Vector3(0.0, 0.42, 0.0)
	crystal.material_override = _unshaded("ruin_cry_%s" % str(p_excavated), accent, false)
	root.add_child(crystal)
	return root


static func create_satellite(p_index: int = 0) -> Node3D:
	var root := Node3D.new()
	root.name = "Satellite_%d" % p_index
	var bus := MeshInstance3D.new()
	var cyl := CylinderMesh.new()
	cyl.top_radius = 0.08
	cyl.bottom_radius = 0.08
	cyl.height = 0.18
	cyl.radial_segments = 8
	bus.mesh = cyl
	bus.rotation_degrees.z = 90.0
	bus.material_override = _pbr("sat_bus", Color(0.95, 0.80, 0.32), 0.25, 0.85, Color(0.45, 0.35, 0.08))
	root.add_child(bus)
	for side in [-1.0, 1.0]:
		var wing := MeshInstance3D.new()
		var box := BoxMesh.new()
		box.size = Vector3(0.04, 0.015, 0.38)
		wing.mesh = box
		wing.position = Vector3(0.0, 0.0, side * 0.26)
		wing.material_override = _pbr("sat_wing", Color(0.16, 0.52, 0.98), 0.18, 0.75, Color(0.12, 0.38, 0.82))
		root.add_child(wing)
	return root


static func _build_archetype(p_body: Node3D, p_type: String) -> void:
	# Base pad
	var pad := MeshInstance3D.new()
	var pm := CylinderMesh.new()
	var is_settlement := p_type in ["tribal_camp", "village", "town", "city", "outpost"]
	pm.top_radius = 0.27 if is_settlement else 0.19
	pm.bottom_radius = 0.30 if is_settlement else 0.22
	pm.height = 0.05
	pm.radial_segments = 12
	pad.mesh = pm
	pad.position = Vector3(0.0, 0.02, 0.0)
	pad.material_override = _pbr("pad", Color(0.24, 0.29, 0.36), 0.75, 0.25)
	p_body.add_child(pad)

	match p_type:
		"tribal_camp":
			_add_tent(p_body, Vector3(-0.09, 0.04, -0.05), 0.10, Color(0.76, 0.58, 0.36))
			_add_tent(p_body, Vector3(0.10, 0.04, -0.04), 0.09, Color(0.72, 0.52, 0.32))
			_add_tent(p_body, Vector3(0.0, 0.04, 0.10), 0.11, Color(0.82, 0.62, 0.38))
			_add_orb(p_body, Vector3(0.0, 0.10, 0.0), 0.045, Color(1.0, 0.58, 0.18), Color(1.0, 0.48, 0.12) * 1.5)
		"outpost":
			_add_box(p_body, Vector3(0.0, 0.09, 0.0), Vector3(0.16, 0.10, 0.14), "out_base", Color(0.56, 0.66, 0.78), Color.BLACK)
			_add_cyl(p_body, Vector3(0.05, 0.22, 0.0), 0.015, 0.025, 0.24, "out_mast", Color(0.84, 0.88, 0.94), Color.BLACK)
			_add_orb(p_body, Vector3(0.05, 0.35, 0.0), 0.042, Color(0.32, 0.96, 0.82), Color(0.24, 0.92, 0.78) * 1.4)
		"village":
			_add_house(p_body, Vector3(-0.09, 0.04, -0.06), Vector3(0.11, 0.09, 0.10), Color(0.74, 0.66, 0.54))
			_add_house(p_body, Vector3(0.09, 0.04, -0.04), Vector3(0.10, 0.08, 0.11), Color(0.70, 0.62, 0.50))
			_add_house(p_body, Vector3(0.0, 0.04, 0.09), Vector3(0.12, 0.10, 0.10), Color(0.78, 0.70, 0.58))
		"town":
			_add_box(p_body, Vector3(0.0, 0.14, 0.0), Vector3(0.14, 0.22, 0.14), "town_mid", Color(0.72, 0.78, 0.86), Color(0.95, 0.78, 0.35) * 0.25)
			_add_box(p_body, Vector3(-0.13, 0.10, 0.06), Vector3(0.10, 0.14, 0.10), "town_s1", Color(0.64, 0.70, 0.78), Color(0.95, 0.78, 0.35) * 0.18)
			_add_box(p_body, Vector3(0.13, 0.11, -0.05), Vector3(0.10, 0.16, 0.10), "town_s2", Color(0.68, 0.74, 0.82), Color(0.95, 0.78, 0.35) * 0.20)
		"city":
			_add_box(p_body, Vector3(0.0, 0.22, 0.0), Vector3(0.13, 0.38, 0.13), "city_spire", Color(0.78, 0.88, 0.98), Color(0.35, 0.82, 1.0) * 0.45)
			_add_box(p_body, Vector3(-0.14, 0.15, -0.06), Vector3(0.10, 0.24, 0.10), "city_t1", Color(0.68, 0.78, 0.90), Color(1.0, 0.84, 0.42) * 0.32)
			_add_box(p_body, Vector3(0.14, 0.17, 0.05), Vector3(0.11, 0.28, 0.10), "city_t2", Color(0.72, 0.82, 0.94), Color(0.40, 0.86, 1.0) * 0.35)
			_add_box(p_body, Vector3(-0.04, 0.12, 0.14), Vector3(0.12, 0.18, 0.09), "city_t3", Color(0.66, 0.74, 0.86), Color(1.0, 0.82, 0.38) * 0.28)
		"hut":
			_add_tent(p_body, Vector3(-0.06, 0.04, 0.0), 0.09, Color(0.72, 0.58, 0.36))
			_add_tent(p_body, Vector3(0.07, 0.04, 0.03), 0.08, Color(0.68, 0.54, 0.34))
		"stone_house":
			_add_house(p_body, Vector3(0.0, 0.04, 0.0), Vector3(0.20, 0.13, 0.16), Color(0.72, 0.70, 0.66))
		"apartment":
			_add_box(p_body, Vector3(-0.06, 0.15, 0.0), Vector3(0.11, 0.24, 0.14), "apt1", Color(0.76, 0.82, 0.90), Color(1.0, 0.86, 0.45) * 0.22)
			_add_box(p_body, Vector3(0.08, 0.12, 0.02), Vector3(0.10, 0.18, 0.12), "apt2", Color(0.70, 0.76, 0.84), Color(1.0, 0.86, 0.45) * 0.22)
		"algae_gatherer", "algae_farm":
			var col := Color(0.14, 0.74, 0.68) if p_type == "algae_farm" else Color(0.20, 0.62, 0.56)
			_add_cyl(p_body, Vector3(0.0, 0.07, 0.0), 0.16, 0.17, 0.08, "alg_%s" % p_type, col, col * 0.28)
			if p_type == "algae_farm":
				_add_dome(p_body, Vector3(0.0, 0.11, 0.0), 0.11, "alg_dome", Color(0.26, 0.88, 0.78), Color(0.14, 0.55, 0.48))
		"forager", "farm":
			var col := Color(0.34, 0.76, 0.34) if p_type == "farm" else Color(0.46, 0.64, 0.32)
			_add_box(p_body, Vector3(0.0, 0.06, 0.0), Vector3(0.26, 0.05, 0.22), "fld_%s" % p_type, col, col * 0.15)
			_add_house(p_body, Vector3(-0.08, 0.08, -0.06), Vector3(0.09, 0.07, 0.08), Color(0.76, 0.54, 0.30))
		"greenhouse":
			_add_dome(p_body, Vector3(0.0, 0.07, 0.0), 0.16, "gh_dome", Color(0.42, 0.90, 0.66), Color(0.20, 0.65, 0.40))
		"food_synth":
			_add_box(p_body, Vector3(0.0, 0.11, 0.0), Vector3(0.24, 0.14, 0.18), "fs_base", Color(0.78, 0.88, 0.94), Color.BLACK)
			_add_cyl(p_body, Vector3(-0.07, 0.20, 0.0), 0.05, 0.05, 0.14, "fs_vat", Color(0.28, 0.92, 0.58), Color(0.16, 0.72, 0.42))
			_add_cyl(p_body, Vector3(0.07, 0.20, 0.0), 0.05, 0.05, 0.14, "fs_vat", Color(0.28, 0.92, 0.58), Color(0.16, 0.72, 0.42))
		"dry_cave", "cellar", "bunker", "dry_warehouse", "deep_city", "deep_vault":
			var bcol := Color(0.56, 0.52, 0.46)
			match p_type:
				"cellar":
					bcol = Color(0.58, 0.56, 0.50)
				"bunker":
					bcol = Color(0.46, 0.56, 0.72)
				"dry_warehouse":
					bcol = Color(0.32, 0.68, 0.84)
				"deep_city":
					bcol = Color(0.34, 0.78, 0.96)
				"deep_vault":
					bcol = Color(0.58, 0.48, 0.92)
			var h := 0.22 if p_type in ["deep_city", "deep_vault"] else 0.15
			_add_cyl(p_body, Vector3(0.0, 0.04 + h * 0.5, 0.0), 0.13, 0.20, h, "sh_%s" % p_type, bcol, bcol * 0.30, 6)
			if p_type == "deep_city":
				_add_dome(p_body, Vector3(0.0, 0.22, 0.0), 0.13, "dc_dome", Color(0.50, 0.92, 1.0), Color(0.22, 0.68, 0.95))
		"quarry", "mine", "fuel_well", "rare_mine":
			var mcol := Color(0.62, 0.66, 0.72)
			if p_type == "quarry":
				mcol = Color(0.68, 0.64, 0.56)
			elif p_type == "fuel_well":
				mcol = Color(0.36, 0.38, 0.42)
			elif p_type == "rare_mine":
				mcol = Color(0.72, 0.46, 0.96)
			_add_box(p_body, Vector3(-0.05, 0.16, 0.0), Vector3(0.12, 0.24, 0.12), "m_%s" % p_type, mcol, mcol * 0.18 if p_type == "rare_mine" else Color.BLACK)
			_add_cyl(p_body, Vector3(0.09, 0.12, 0.03), 0.055, 0.06, 0.18, "m_silo", Color(0.46, 0.50, 0.58), Color.BLACK)
		"charcoal":
			_add_dome(p_body, Vector3(0.0, 0.06, 0.0), 0.14, "kiln", Color(0.48, 0.38, 0.30), Color(0.45, 0.18, 0.06))
			_add_cyl(p_body, Vector3(0.0, 0.18, 0.0), 0.03, 0.04, 0.12, "kiln_flue", Color(0.32, 0.30, 0.30), Color.BLACK)
		"smelter", "auto_factory":
			var col := Color(0.52, 0.56, 0.64) if p_type == "smelter" else Color(0.68, 0.78, 0.90)
			_add_box(p_body, Vector3(0.0, 0.11, 0.0), Vector3(0.24, 0.14, 0.18), "fac_%s" % p_type, col, Color(0.14, 0.44, 0.76) if p_type == "auto_factory" else Color.BLACK)
			for side in [-0.06, 0.06]:
				_add_cyl(p_body, Vector3(side, 0.21, -0.02), 0.03, 0.04, 0.20, "fac_stack", Color(0.95, 0.56, 0.20), Color(0.55, 0.22, 0.04))
		"steam_plant":
			_add_box(p_body, Vector3(0.0, 0.11, 0.0), Vector3(0.22, 0.14, 0.16), "stm_blk", Color(0.44, 0.48, 0.56), Color.BLACK)
			_add_cyl(p_body, Vector3(0.06, 0.22, 0.0), 0.036, 0.048, 0.24, "stm_stk", Color(0.92, 0.60, 0.24), Color(0.48, 0.24, 0.04))
		"solar":
			for side in [-1.0, 1.0]:
				var panel := MeshInstance3D.new()
				var box := BoxMesh.new()
				box.size = Vector3(0.13, 0.024, 0.24)
				panel.mesh = box
				panel.position = Vector3(side * 0.09, 0.12, 0.0)
				panel.rotation_degrees = Vector3(22.0, 0.0, side * -12.0)
				panel.material_override = _pbr("solar", Color(0.14, 0.42, 0.90), 0.18, 0.75, Color(0.08, 0.26, 0.58))
				p_body.add_child(panel)
		"geothermal":
			_add_cyl(p_body, Vector3(0.0, 0.11, 0.0), 0.13, 0.17, 0.16, "geo_case", Color(0.36, 0.40, 0.48), Color.BLACK)
			_add_cyl(p_body, Vector3(0.0, 0.18, 0.0), 0.055, 0.075, 0.28, "geo_core", Color(1.0, 0.46, 0.16), Color(1.0, 0.34, 0.08) * 1.35)
		"fission":
			_add_cyl(p_body, Vector3(-0.07, 0.16, 0.0), 0.065, 0.095, 0.24, "fis_cool", Color(0.84, 0.88, 0.92), Color.BLACK)
			_add_dome(p_body, Vector3(0.08, 0.10, 0.0), 0.10, "fis_dome", Color(0.72, 0.80, 0.90), Color(0.24, 0.72, 0.46))
		"fusion":
			var torus_inst := MeshInstance3D.new()
			var torus := TorusMesh.new()
			torus.inner_radius = 0.09
			torus.outer_radius = 0.16
			torus.rings = 20
			torus.ring_segments = 10
			torus_inst.mesh = torus
			torus_inst.position = Vector3(0.0, 0.18, 0.0)
			torus_inst.material_override = _pbr("fusion", Color(0.28, 0.92, 1.0), 0.15, 0.4, Color(0.22, 0.84, 1.0) * 1.4)
			p_body.add_child(torus_inst)
			_add_cyl(p_body, Vector3(0.0, 0.19, 0.0), 0.045, 0.06, 0.30, "fus_pylon", Color(0.76, 0.84, 0.94), Color.BLACK)
		"elder_circle":
			for i in 5:
				var a := float(i) * TAU / 5.0
				_add_box(p_body, Vector3(cos(a) * 0.12, 0.09, sin(a) * 0.12), Vector3(0.04, 0.11, 0.05), "elder_st", Color(0.74, 0.70, 0.62), Color.BLACK)
			_add_orb(p_body, Vector3(0.0, 0.08, 0.0), 0.035, Color(1.0, 0.66, 0.24), Color(0.9, 0.48, 0.12))
		"stargazer", "calendar_tower":
			var h := 0.28 if p_type == "calendar_tower" else 0.18
			_add_cyl(p_body, Vector3(0.0, 0.04 + h * 0.5, 0.0), 0.06, 0.10, h, "obs_%s" % p_type, Color(0.80, 0.76, 0.66), Color(0.25, 0.52, 0.82) * 0.25)
			_add_orb(p_body, Vector3(0.0, 0.06 + h, 0.0), 0.05, Color(0.50, 0.88, 1.0), Color(0.28, 0.72, 1.0))
		"academy", "university", "lab", "computer_center":
			var scol := Color(0.78, 0.72, 0.56)
			if p_type == "university":
				scol = Color(0.74, 0.82, 0.94)
			elif p_type == "lab":
				scol = Color(0.46, 0.84, 1.0)
			elif p_type == "computer_center":
				scol = Color(0.32, 0.92, 0.84)
			_add_cyl(p_body, Vector3(0.0, 0.12, 0.0), 0.13, 0.15, 0.15, "sci_b_%s" % p_type, Color(0.74, 0.82, 0.92), Color.BLACK)
			_add_dome(p_body, Vector3(0.0, 0.20, 0.0), 0.12, "sci_d_%s" % p_type, scol, scol * 0.45)
		"observatory":
			_add_cyl(p_body, Vector3(0.0, 0.11, 0.0), 0.12, 0.14, 0.14, "ob_base", Color(0.82, 0.88, 0.95), Color.BLACK)
			_add_dome(p_body, Vector3(0.0, 0.19, 0.0), 0.12, "ob_dome", Color(0.90, 0.95, 1.0), Color(0.26, 0.64, 0.96) * 0.35)
		"radio_telescope":
			_add_cyl(p_body, Vector3(0.0, 0.10, 0.0), 0.05, 0.09, 0.14, "rt_base", Color(0.76, 0.82, 0.90), Color.BLACK)
			var spin := Node3D.new()
			spin.name = "SpinPart"
			spin.position = Vector3(0.0, 0.19, 0.0)
			var dish := MeshInstance3D.new()
			var dcyl := CylinderMesh.new()
			dcyl.top_radius = 0.18
			dcyl.bottom_radius = 0.04
			dcyl.height = 0.08
			dcyl.radial_segments = 14
			dish.mesh = dcyl
			dish.rotation_degrees.z = 26.0
			dish.material_override = _pbr("rt_dish", Color(0.90, 0.95, 1.0), 0.25, 0.65, Color(0.22, 0.62, 0.95) * 0.35)
			spin.add_child(dish)
			p_body.add_child(spin)
		"magnetosphere_shield":
			_add_cyl(p_body, Vector3(0.0, 0.12, 0.0), 0.14, 0.21, 0.16, "ms_base", Color(0.32, 0.36, 0.54), Color.BLACK, 8)
			_add_cyl(p_body, Vector3(-0.08, 0.24, 0.0), 0.025, 0.04, 0.26, "ms_s1", Color(0.58, 0.72, 1.0), Color(0.36, 0.56, 1.0) * 0.8)
			_add_cyl(p_body, Vector3(0.08, 0.24, 0.0), 0.025, 0.04, 0.26, "ms_s2", Color(0.58, 0.72, 1.0), Color(0.36, 0.56, 1.0) * 0.8)
			var sh_ring := MeshInstance3D.new()
			var sht := TorusMesh.new()
			sht.inner_radius = 0.10
			sht.outer_radius = 0.14
			sht.rings = 18
			sht.ring_segments = 8
			sh_ring.mesh = sht
			sh_ring.position = Vector3(0.0, 0.34, 0.0)
			sh_ring.material_override = _pbr("ms_ring", Color(0.62, 0.45, 1.0), 0.15, 0.6, Color(0.58, 0.38, 1.0) * 1.6)
			p_body.add_child(sh_ring)
		"orbital_mirror":
			_add_cyl(p_body, Vector3(0.0, 0.10, 0.0), 0.12, 0.18, 0.14, "om_base", Color(0.56, 0.62, 0.72), Color.BLACK, 8)
			_add_cyl(p_body, Vector3(0.0, 0.22, 0.0), 0.03, 0.05, 0.22, "om_mast", Color(0.84, 0.88, 0.94), Color.BLACK)
			var m_ring := MeshInstance3D.new()
			var mt := TorusMesh.new()
			mt.inner_radius = 0.11
			mt.outer_radius = 0.16
			mt.rings = 18
			mt.ring_segments = 8
			m_ring.mesh = mt
			m_ring.position = Vector3(0.0, 0.34, 0.0)
			m_ring.rotation_degrees = Vector3(24.0, 0.0, 0.0)
			m_ring.material_override = _pbr("om_halo", Color(0.95, 0.92, 0.72), 0.12, 0.85, Color(0.95, 0.86, 0.45) * 1.1)
			p_body.add_child(m_ring)
		"nova_collector":
			_add_cyl(p_body, Vector3(0.0, 0.12, 0.0), 0.13, 0.20, 0.16, "nc_base", Color(0.38, 0.34, 0.46), Color.BLACK, 6)
			_add_cyl(p_body, Vector3(0.0, 0.28, 0.0), 0.018, 0.075, 0.34, "nc_spire", Color(1.0, 0.72, 0.28), Color(1.0, 0.55, 0.16) * 1.4, 6)
			_add_orb(p_body, Vector3(0.0, 0.46, 0.0), 0.055, Color(1.0, 0.85, 0.42), Color(1.0, 0.65, 0.22) * 1.6)
		"impulse_thruster":
			_add_cyl(p_body, Vector3(0.0, 0.12, 0.0), 0.11, 0.19, 0.20, "it_base", Color(0.42, 0.48, 0.60), Color.BLACK, 8)
			_add_cyl(p_body, Vector3(0.0, 0.24, 0.0), 0.06, 0.10, 0.12, "it_noz", Color(0.42, 0.90, 1.0), Color(0.28, 0.82, 1.0) * 1.4, 8)
			var iplume := Node3D.new()
			iplume.name = "ThrustPlume"
			iplume.position = Vector3(0.0, 0.28, 0.0)
			iplume.visible = false
			var ibeam := MeshInstance3D.new()
			var ibc := CylinderMesh.new()
			ibc.top_radius = 0.015
			ibc.bottom_radius = 0.06
			ibc.height = 1.1
			ibc.radial_segments = 10
			ibeam.mesh = ibc
			ibeam.position = Vector3(0.0, 0.55, 0.0)
			ibeam.material_override = _unshaded("it_plume", Color(0.42, 0.90, 1.0, 0.72), true)
			iplume.add_child(ibeam)
			p_body.add_child(iplume)
		"launch_pad":
			_add_box(p_body, Vector3(-0.09, 0.22, 0.0), Vector3(0.06, 0.38, 0.06), "lp_gantry", Color(0.78, 0.52, 0.24), Color.BLACK)
			_add_cyl(p_body, Vector3(0.04, 0.24, 0.0), 0.012, 0.046, 0.42, "lp_rocket", Color(0.95, 0.97, 1.0), Color(0.20, 0.52, 0.90) * 0.35)
		"orbital_shipyard":
			_add_cyl(p_body, Vector3(0.0, 0.12, 0.0), 0.15, 0.22, 0.16, "os_pad", Color(0.42, 0.50, 0.64), Color.BLACK, 8)
			_add_box(p_body, Vector3(-0.12, 0.24, 0.0), Vector3(0.05, 0.30, 0.06), "os_arm1", Color(0.72, 0.82, 0.94), Color(0.20, 0.52, 0.90) * 0.25)
			_add_box(p_body, Vector3(0.12, 0.24, 0.0), Vector3(0.05, 0.30, 0.06), "os_arm2", Color(0.72, 0.82, 0.94), Color(0.20, 0.52, 0.90) * 0.25)
			var ark_ring := MeshInstance3D.new()
			var atorus := TorusMesh.new()
			atorus.inner_radius = 0.11
			atorus.outer_radius = 0.15
			atorus.rings = 18
			atorus.ring_segments = 8
			ark_ring.mesh = atorus
			ark_ring.position = Vector3(0.0, 0.36, 0.0)
			ark_ring.material_override = _pbr("os_ring", Color(0.98, 0.80, 0.32), 0.2, 0.7, Color(0.95, 0.74, 0.22) * 1.3)
			p_body.add_child(ark_ring)
		"planetary_engine":
			_add_cyl(p_body, Vector3(0.0, 0.16, 0.0), 0.14, 0.26, 0.28, "pe_mtn", Color(0.36, 0.44, 0.56), Color.BLACK, 8)
			var collar := MeshInstance3D.new()
			var ct := TorusMesh.new()
			ct.inner_radius = 0.09
			ct.outer_radius = 0.15
			ct.rings = 18
			ct.ring_segments = 8
			collar.mesh = ct
			collar.position = Vector3(0.0, 0.30, 0.0)
			collar.material_override = _pbr("pe_collar", Color(0.38, 0.92, 1.0), 0.15, 0.5, Color(0.28, 0.88, 1.0) * 1.8)
			p_body.add_child(collar)

			var plume := Node3D.new()
			plume.name = "ThrustPlume"
			plume.position = Vector3(0.0, 0.30, 0.0)
			plume.visible = false
			var beam := MeshInstance3D.new()
			var bcyl := CylinderMesh.new()
			bcyl.top_radius = 0.025
			bcyl.bottom_radius = 0.10
			bcyl.height = 1.9
			bcyl.radial_segments = 12
			beam.mesh = bcyl
			beam.position = Vector3(0.0, 0.95, 0.0)
			beam.material_override = _unshaded("pe_plume", Color(0.45, 0.92, 1.0, 0.78), true)
			plume.add_child(beam)
			var core := MeshInstance3D.new()
			var ccyl := CylinderMesh.new()
			ccyl.top_radius = 0.01
			ccyl.bottom_radius = 0.05
			ccyl.height = 1.5
			ccyl.radial_segments = 10
			core.mesh = ccyl
			core.position = Vector3(0.0, 0.75, 0.0)
			core.material_override = _unshaded("pe_core", Color(0.92, 0.99, 1.0, 0.95), true)
			plume.add_child(core)
			p_body.add_child(plume)
		_:
			_add_box(p_body, Vector3(0.0, 0.13, 0.0), Vector3(0.18, 0.18, 0.18), "def_bldg", Color(0.62, 0.74, 0.88), Color.BLACK)


static func _add_tent(p_parent: Node3D, p_pos: Vector3, p_radius: float, p_col: Color) -> void:
	var m := MeshInstance3D.new()
	var c := CylinderMesh.new()
	c.top_radius = 0.006
	c.bottom_radius = p_radius
	c.height = p_radius * 1.4
	c.radial_segments = 6
	m.mesh = c
	m.position = p_pos + Vector3(0.0, c.height * 0.5, 0.0)
	m.material_override = _pbr("tent_%s" % p_col.to_html(false), p_col, 0.85, 0.05)
	p_parent.add_child(m)


static func _add_house(p_parent: Node3D, p_pos: Vector3, p_size: Vector3, p_col: Color) -> void:
	_add_box(p_parent, p_pos + Vector3(0.0, p_size.y * 0.5, 0.0), p_size, "hs_%s" % p_col.to_html(false), p_col, Color.BLACK)
	var roof := MeshInstance3D.new()
	var prism := PrismMesh.new()
	prism.size = Vector3(p_size.x * 1.12, p_size.y * 0.65, p_size.z * 1.12)
	roof.mesh = prism
	roof.position = p_pos + Vector3(0.0, p_size.y + prism.size.y * 0.5, 0.0)
	roof.material_override = _pbr("roof", Color(0.56, 0.34, 0.24), 0.75, 0.1)
	p_parent.add_child(roof)


static func _add_box(p_parent: Node3D, p_pos: Vector3, p_size: Vector3, p_key: String, p_col: Color, p_emit: Color) -> void:
	var m := MeshInstance3D.new()
	var b := BoxMesh.new()
	b.size = p_size
	m.mesh = b
	m.position = p_pos
	m.material_override = _pbr(p_key, p_col, 0.45, 0.35, p_emit)
	p_parent.add_child(m)


static func _add_cyl(p_parent: Node3D, p_pos: Vector3, p_top: float, p_bot: float, p_h: float, p_key: String, p_col: Color, p_emit: Color, p_seg: int = 10) -> void:
	var m := MeshInstance3D.new()
	var c := CylinderMesh.new()
	c.top_radius = p_top
	c.bottom_radius = p_bot
	c.height = p_h
	c.radial_segments = p_seg
	m.mesh = c
	m.position = p_pos
	m.material_override = _pbr(p_key, p_col, 0.42, 0.45, p_emit)
	p_parent.add_child(m)


static func _add_dome(p_parent: Node3D, p_pos: Vector3, p_r: float, p_key: String, p_col: Color, p_emit: Color) -> void:
	var m := MeshInstance3D.new()
	var s := SphereMesh.new()
	s.radius = p_r
	s.height = p_r * 1.7
	s.radial_segments = 14
	s.rings = 8
	m.mesh = s
	m.position = p_pos
	m.material_override = _pbr(p_key, p_col, 0.25, 0.25, p_emit)
	p_parent.add_child(m)


static func _add_orb(p_parent: Node3D, p_pos: Vector3, p_r: float, p_col: Color, p_emit: Color) -> void:
	var m := MeshInstance3D.new()
	var s := SphereMesh.new()
	s.radius = p_r
	s.height = p_r * 2.0
	s.radial_segments = 10
	s.rings = 6
	m.mesh = s
	m.position = p_pos
	m.material_override = _pbr("orb_%s" % p_col.to_html(false), p_col, 0.2, 0.1, p_emit)
	p_parent.add_child(m)


static func _apply_ghost_material(p_node: Node) -> void:
	var ghost_mat := _unshaded("ghost_preview", Color(0.32, 0.96, 0.68, 0.52), true)
	for child in p_node.get_children():
		if child is MeshInstance3D:
			(child as MeshInstance3D).material_override = ghost_mat
		_apply_ghost_material(child)


static func _pbr(p_key: String, p_albedo: Color, p_rough: float, p_metal: float, p_emit: Color = Color.BLACK) -> StandardMaterial3D:
	if _mat_cache.has(p_key):
		return _mat_cache[p_key]
	var mat := StandardMaterial3D.new()
	mat.albedo_color = p_albedo
	mat.roughness = p_rough
	mat.metallic = p_metal
	if p_emit != Color.BLACK:
		mat.emission_enabled = true
		mat.emission = p_emit
	_mat_cache[p_key] = mat
	return mat


static func _unshaded(p_key: String, p_col: Color, p_alpha: bool) -> StandardMaterial3D:
	if _mat_cache.has(p_key):
		return _mat_cache[p_key]
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = p_col
	if p_alpha:
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_mat_cache[p_key] = mat
	return mat
