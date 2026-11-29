class_name PlanetSurfaceMeshes
extends RefCounted
## Procedural 3D architectural miniatures and status visuals placed on the 3D planet sphere.

static var _material_cache: Dictionary = {}


static func create_building_node(p_building) -> Node3D:
	var root := Node3D.new()
	root.name = "Building_%d" % int(p_building.id)
	root.set_meta("building_id", int(p_building.id))
	root.set_meta("building_type", str(p_building.building_type))

	var body_root := Node3D.new()
	body_root.name = "Body"
	root.add_child(body_root)

	var btype := str(p_building.building_type)
	_build_archetype(body_root, btype)

	# Construction wireframe scaffold (shown only while under_construction)
	var scaffold := MeshInstance3D.new()
	scaffold.name = "Scaffold"
	var scaffold_box := BoxMesh.new()
	scaffold_box.size = Vector3(0.42, 0.34, 0.42)
	scaffold.mesh = scaffold_box
	scaffold.position = Vector3(0.0, 0.17, 0.0)
	scaffold.material_override = _make_unshaded_mat("scaffold", Color(1.0, 0.74, 0.25, 0.28), true)
	scaffold.visible = false
	root.add_child(scaffold)

	# Status beacon orb floating just above structure
	var beacon := MeshInstance3D.new()
	beacon.name = "StatusBeacon"
	var orb := SphereMesh.new()
	orb.radius = 0.055
	orb.height = 0.11
	orb.radial_segments = 10
	orb.rings = 6
	beacon.mesh = orb
	beacon.position = Vector3(0.0, 0.48, 0.0)
	var beacon_mat := StandardMaterial3D.new()
	beacon_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	beacon_mat.albedo_color = Color(0.28, 0.92, 0.62)
	beacon.material_override = beacon_mat
	root.add_child(beacon)

	# Selection ring around base (shown when building is selected)
	var ring := MeshInstance3D.new()
	ring.name = "SelectionRing"
	var torus := TorusMesh.new()
	torus.inner_radius = 0.24
	torus.outer_radius = 0.30
	torus.rings = 20
	torus.ring_segments = 8
	ring.mesh = torus
	ring.position = Vector3(0.0, 0.03, 0.0)
	ring.material_override = _make_unshaded_mat("selection_ring", Color(1.0, 0.90, 0.35, 0.96), false)
	ring.visible = false
	root.add_child(ring)

	update_building_node(root, p_building, false)
	return root


static func update_building_node(p_node: Node3D, p_building, p_selected: bool) -> void:
	var body: Node3D = p_node.get_node_or_null("Body")
	var scaffold: MeshInstance3D = p_node.get_node_or_null("Scaffold")
	var beacon: MeshInstance3D = p_node.get_node_or_null("StatusBeacon")
	var ring: MeshInstance3D = p_node.get_node_or_null("SelectionRing")

	if ring != null:
		ring.visible = p_selected

	var beacon_color := Color(0.28, 0.92, 0.64)
	var height_scale := 1.0
	if p_building.destroyed:
		beacon_color = Color(0.96, 0.24, 0.24)
		height_scale = 0.32
	elif p_building.under_construction:
		var pct := clampf(float(p_building.build_progress) / maxf(float(p_building.build_time), 0.001), 0.0, 1.0)
		beacon_color = Color(1.0, 0.76, 0.26)
		height_scale = 0.28 + 0.72 * pct
	elif p_building.assigned_workers <= 0 and p_building.worker_capacity > 0:
		beacon_color = Color(0.56, 0.66, 0.80)
	elif float(p_building.last_run_ratio) <= 0.001:
		beacon_color = Color(0.98, 0.38, 0.32)
	elif float(p_building.last_run_ratio) < 0.999:
		beacon_color = Color(1.0, 0.80, 0.34)

	if body != null:
		body.scale = Vector3(1.0, height_scale, 1.0)
	if scaffold != null:
		scaffold.visible = bool(p_building.under_construction) and not bool(p_building.destroyed)
	if beacon != null and beacon.material_override is StandardMaterial3D:
		(beacon.material_override as StandardMaterial3D).albedo_color = beacon_color
		beacon.position.y = 0.16 + 0.34 * height_scale


static func create_settlement_beacon(p_type: String) -> Node3D:
	var root := Node3D.new()
	root.name = "SettlementBeacon"
	var color := Color(0.36, 0.94, 0.64)
	var pillar_h := 0.55
	var ring_r := 0.32
	if p_type == "capital":
		color = Color(1.0, 0.86, 0.30)
		pillar_h = 0.92
		ring_r = 0.44
	elif p_type == "settlement":
		color = Color(0.32, 0.84, 1.0)
		pillar_h = 0.72
		ring_r = 0.38

	var ring := MeshInstance3D.new()
	var torus := TorusMesh.new()
	torus.inner_radius = ring_r * 0.82
	torus.outer_radius = ring_r
	torus.rings = 24
	torus.ring_segments = 8
	ring.mesh = torus
	ring.position = Vector3(0.0, 0.04, 0.0)
	ring.material_override = _make_unshaded_mat("beacon_ring_%s" % p_type, Color(color.r, color.g, color.b, 0.92), false)
	root.add_child(ring)

	var spire := MeshInstance3D.new()
	var cyl := CylinderMesh.new()
	cyl.top_radius = 0.014
	cyl.bottom_radius = 0.042
	cyl.height = pillar_h
	cyl.radial_segments = 10
	spire.mesh = cyl
	spire.position = Vector3(0.0, pillar_h * 0.5, 0.0)
	spire.material_override = _make_unshaded_mat("beacon_spire_%s" % p_type, Color(color.r, color.g, color.b, 0.68), true)
	root.add_child(spire)

	var crown := MeshInstance3D.new()
	var oct := SphereMesh.new()
	oct.radius = 0.085 if p_type == "capital" else 0.065
	oct.height = oct.radius * 2.0
	oct.radial_segments = 8
	oct.rings = 4
	crown.mesh = oct
	crown.position = Vector3(0.0, pillar_h + 0.05, 0.0)
	crown.material_override = _make_unshaded_mat("beacon_crown_%s" % p_type, color, false)
	root.add_child(crown)
	return root


static func create_caravan_node(p_op_type: String, p_pop_count: int) -> Node3D:
	var root := Node3D.new()
	var color := get_operation_color(p_op_type)

	# Ground halo ring
	var ring := MeshInstance3D.new()
	ring.name = "HaloRing"
	var torus := TorusMesh.new()
	torus.inner_radius = 0.16
	torus.outer_radius = 0.22
	torus.rings = 20
	torus.ring_segments = 6
	ring.mesh = torus
	ring.position = Vector3(0.0, 0.04, 0.0)
	ring.material_override = _make_unshaded_mat("caravan_ring_%s" % p_op_type, Color(color.r, color.g, color.b, 0.92), true)
	root.add_child(ring)

	# Lead craft / rover / caravan marker
	var count := clampi(1 + int(p_pop_count / 6), 1, 4)
	var mat := _make_unshaded_mat("caravan_body_%s" % p_op_type, color.lightened(0.22), false)
	for index in range(count):
		var unit := MeshInstance3D.new()
		var capsule := CapsuleMesh.new()
		capsule.radius = 0.055 if index == 0 else 0.04
		capsule.height = 0.18 if index == 0 else 0.13
		capsule.radial_segments = 10
		capsule.rings = 4
		unit.mesh = capsule
		var offset_z := float(index) * 0.12
		var offset_x := (0.06 if index % 2 == 1 else -0.06) if index > 0 else 0.0
		unit.position = Vector3(offset_x, 0.12, offset_z)
		unit.rotation_degrees.x = 90.0
		unit.material_override = mat
		root.add_child(unit)

	# Vertical telemetry beam so caravans stay readable from orbit
	var pin := MeshInstance3D.new()
	var cyl := CylinderMesh.new()
	cyl.top_radius = 0.012
	cyl.bottom_radius = 0.024
	cyl.height = 0.48
	cyl.radial_segments = 8
	pin.mesh = cyl
	pin.position = Vector3(0.0, 0.28, 0.0)
	pin.material_override = _make_unshaded_mat("caravan_pin_%s" % p_op_type, Color(color.r, color.g, color.b, 0.55), true)
	root.add_child(pin)

	return root


static func get_operation_color(p_op_type: String) -> Color:
	match p_op_type:
		"migration":
			return Color(1.0, 0.78, 0.28)
		"exploration":
			return Color(0.32, 0.88, 1.0)
		"transport":
			return Color(0.34, 0.94, 0.62)
		"capital_relocation":
			return Color(1.0, 0.92, 0.48)
		_:
			return Color(0.86, 0.90, 1.0)


static func _build_archetype(p_body: Node3D, p_type: String) -> void:
	# Base pad for every building so it sits flush on curved terrain
	var pad := MeshInstance3D.new()
	var pad_mesh := CylinderMesh.new()
	pad_mesh.top_radius = 0.20
	pad_mesh.bottom_radius = 0.23
	pad_mesh.height = 0.06
	pad_mesh.radial_segments = 12
	pad.mesh = pad_mesh
	pad.position = Vector3(0.0, 0.02, 0.0)
	pad.material_override = _make_pbr_mat("pad", Color(0.24, 0.29, 0.36), 0.75, 0.25)
	p_body.add_child(pad)

	match p_type:
		"algae_foraging", "algae_collector", "farm":
			# Agricultural / Algae dome + collector ring
			var dome := MeshInstance3D.new()
			var sphere := SphereMesh.new()
			sphere.radius = 0.16
			sphere.height = 0.24
			sphere.radial_segments = 14
			sphere.rings = 8
			dome.mesh = sphere
			dome.position = Vector3(0.0, 0.08, 0.0)
			var col := Color(0.22, 0.72, 0.44) if p_type == "farm" else Color(0.16, 0.64, 0.58)
			dome.material_override = _make_pbr_mat("bio_%s" % p_type, col, 0.32, 0.1, col * 0.22)
			p_body.add_child(dome)
		"iron_mine", "copper_mine", "rare_mine", "fossil_fuel_well", "fossil_mine":
			# Industrial derrick + ore silo
			var tower := MeshInstance3D.new()
			var box := BoxMesh.new()
			box.size = Vector3(0.14, 0.28, 0.14)
			tower.mesh = box
			tower.position = Vector3(-0.05, 0.17, 0.0)
			var col := Color(0.62, 0.66, 0.72)
			if p_type == "copper_mine":
				col = Color(0.84, 0.50, 0.28)
			elif p_type == "rare_mine":
				col = Color(0.68, 0.46, 0.92)
			elif p_type in ["fossil_fuel_well", "fossil_mine"]:
				col = Color(0.32, 0.34, 0.38)
			tower.material_override = _make_pbr_mat("mine_%s" % p_type, col, 0.48, 0.6)
			p_body.add_child(tower)

			var silo := MeshInstance3D.new()
			var cyl := CylinderMesh.new()
			cyl.top_radius = 0.06
			cyl.bottom_radius = 0.065
			cyl.height = 0.20
			cyl.radial_segments = 10
			silo.mesh = cyl
			silo.position = Vector3(0.09, 0.13, 0.03)
			silo.material_override = _make_pbr_mat("silo", Color(0.45, 0.50, 0.58), 0.55, 0.5)
			p_body.add_child(silo)
		"solar_array":
			# Angled photovoltaic wing panels
			for side in [-1.0, 1.0]:
				var panel := MeshInstance3D.new()
				var box := BoxMesh.new()
				box.size = Vector3(0.14, 0.025, 0.24)
				panel.mesh = box
				panel.position = Vector3(side * 0.09, 0.12, 0.0)
				panel.rotation_degrees = Vector3(22.0, 0.0, side * -12.0)
				panel.material_override = _make_pbr_mat("solar", Color(0.14, 0.40, 0.88), 0.18, 0.75, Color(0.08, 0.25, 0.55))
				p_body.add_child(panel)
		"wind_farm", "wind_turbine":
			# Tall mast + animated rotor
			var mast := MeshInstance3D.new()
			var cyl := CylinderMesh.new()
			cyl.top_radius = 0.018
			cyl.bottom_radius = 0.03
			cyl.height = 0.34
			cyl.radial_segments = 8
			mast.mesh = cyl
			mast.position = Vector3(0.0, 0.20, 0.0)
			mast.material_override = _make_pbr_mat("wind_mast", Color(0.86, 0.90, 0.96), 0.35, 0.2)
			p_body.add_child(mast)

			var rotor := Node3D.new()
			rotor.name = "WindRotor"
			rotor.position = Vector3(0.0, 0.36, 0.03)
			for blade_i in range(3):
				var blade := MeshInstance3D.new()
				var bmesh := BoxMesh.new()
				bmesh.size = Vector3(0.022, 0.15, 0.008)
				blade.mesh = bmesh
				var angle := float(blade_i) * TAU / 3.0
				blade.position = Vector3(sin(angle) * 0.07, cos(angle) * 0.07, 0.0)
				blade.rotation.z = -angle
				blade.material_override = _make_pbr_mat("wind_blade", Color(0.92, 0.96, 1.0), 0.3, 0.15)
				rotor.add_child(blade)
			p_body.add_child(rotor)
		"fusion_reactor":
			# Glowing cyan magnetic containment torus + pylons
			var core := MeshInstance3D.new()
			var torus := TorusMesh.new()
			torus.inner_radius = 0.09
			torus.outer_radius = 0.16
			torus.rings = 20
			torus.ring_segments = 10
			core.mesh = torus
			core.position = Vector3(0.0, 0.18, 0.0)
			core.material_override = _make_pbr_mat("fusion", Color(0.28, 0.90, 1.0), 0.15, 0.4, Color(0.22, 0.84, 1.0) * 1.4)
			p_body.add_child(core)

			var spire := MeshInstance3D.new()
			var cyl := CylinderMesh.new()
			cyl.top_radius = 0.045
			cyl.bottom_radius = 0.06
			cyl.height = 0.32
			cyl.radial_segments = 10
			spire.mesh = cyl
			spire.position = Vector3(0.0, 0.19, 0.0)
			spire.material_override = _make_pbr_mat("fusion_pylon", Color(0.76, 0.84, 0.94), 0.35, 0.65)
			p_body.add_child(spire)
		"algae_power_plant", "fossil_power_plant":
			# Power turbine block + glowing core chimney
			var block := MeshInstance3D.new()
			var box := BoxMesh.new()
			box.size = Vector3(0.22, 0.14, 0.18)
			block.mesh = box
			block.position = Vector3(0.0, 0.11, 0.0)
			block.material_override = _make_pbr_mat("power_block", Color(0.42, 0.46, 0.54), 0.55, 0.45)
			p_body.add_child(block)
			for idx in [-1.0, 1.0]:
				var stack := MeshInstance3D.new()
				var cyl := CylinderMesh.new()
				cyl.top_radius = 0.032
				cyl.bottom_radius = 0.044
				cyl.height = 0.26
				cyl.radial_segments = 8
				stack.mesh = cyl
				stack.position = Vector3(idx * 0.06, 0.20, -0.02)
				stack.material_override = _make_pbr_mat("power_stack", Color(0.96, 0.62, 0.22), 0.4, 0.3, Color(0.55, 0.28, 0.04))
				p_body.add_child(stack)
		"research_institute", "experiment_workshop", "field_laboratory", "laboratory", "academy", "observatory_station":
			# White-cyan scientific dome / tower
			var base := MeshInstance3D.new()
			var cyl := CylinderMesh.new()
			cyl.top_radius = 0.13
			cyl.bottom_radius = 0.15
			cyl.height = 0.16
			cyl.radial_segments = 12
			base.mesh = cyl
			base.position = Vector3(0.0, 0.12, 0.0)
			base.material_override = _make_pbr_mat("sci_base", Color(0.76, 0.86, 0.96), 0.35, 0.25)
			p_body.add_child(base)

			var dome := MeshInstance3D.new()
			var sphere := SphereMesh.new()
			sphere.radius = 0.13
			sphere.height = 0.24
			sphere.radial_segments = 14
			sphere.rings = 8
			dome.mesh = sphere
			dome.position = Vector3(0.0, 0.21, 0.0)
			dome.material_override = _make_pbr_mat("sci_dome", Color(0.42, 0.84, 1.0), 0.22, 0.3, Color(0.14, 0.45, 0.72))
			p_body.add_child(dome)
		"shelter", "deep_shelter", "radiation_shield", "dehydration_pod", "large_dehydration_pod", "storage_vault", "large_storage_vault":
			# Fortified hexagonal armored dome
			var bunker := MeshInstance3D.new()
			var cyl := CylinderMesh.new()
			cyl.top_radius = 0.12
			cyl.bottom_radius = 0.19
			cyl.height = 0.18
			cyl.radial_segments = 6
			bunker.mesh = cyl
			bunker.position = Vector3(0.0, 0.12, 0.0)
			var bcol := Color(0.48, 0.56, 0.74) if p_type.contains("shelter") else (Color(0.66, 0.46, 0.92) if p_type == "radiation_shield" else Color(0.32, 0.72, 0.86))
			bunker.material_override = _make_pbr_mat("bunker_%s" % p_type, bcol, 0.42, 0.55, bcol * 0.24)
			p_body.add_child(bunker)
		"geothermal_plant":
			# Deep-crust geothermal borehead + glowing magma heat-exchanger core
			var casing := MeshInstance3D.new()
			var cyl := CylinderMesh.new()
			cyl.top_radius = 0.13
			cyl.bottom_radius = 0.17
			cyl.height = 0.18
			cyl.radial_segments = 10
			casing.mesh = cyl
			casing.position = Vector3(0.0, 0.11, 0.0)
			casing.material_override = _make_pbr_mat("geo_casing", Color(0.34, 0.38, 0.46), 0.55, 0.65)
			p_body.add_child(casing)

			var magma_core := MeshInstance3D.new()
			var core_cyl := CylinderMesh.new()
			core_cyl.top_radius = 0.055
			core_cyl.bottom_radius = 0.075
			core_cyl.height = 0.30
			core_cyl.radial_segments = 10
			magma_core.mesh = core_cyl
			magma_core.position = Vector3(0.0, 0.19, 0.0)
			magma_core.material_override = _make_pbr_mat("geo_magma", Color(1.0, 0.46, 0.16), 0.25, 0.2, Color(1.0, 0.36, 0.08) * 1.35)
			p_body.add_child(magma_core)
		"orbital_launch_pad":
			# Steel umbilical gantry + white-gold orbital launch vehicle
			var gantry := MeshInstance3D.new()
			var gbox := BoxMesh.new()
			gbox.size = Vector3(0.07, 0.40, 0.07)
			gantry.mesh = gbox
			gantry.position = Vector3(-0.09, 0.23, 0.0)
			gantry.material_override = _make_pbr_mat("launch_gantry", Color(0.76, 0.52, 0.24), 0.45, 0.7)
			p_body.add_child(gantry)

			var rocket := MeshInstance3D.new()
			var rcyl := CylinderMesh.new()
			rcyl.top_radius = 0.012
			rcyl.bottom_radius = 0.048
			rcyl.height = 0.42
			rcyl.radial_segments = 10
			rocket.mesh = rcyl
			rocket.position = Vector3(0.04, 0.24, 0.0)
			rocket.material_override = _make_pbr_mat("launch_rocket", Color(0.95, 0.97, 1.0), 0.22, 0.35, Color(0.20, 0.52, 0.90) * 0.35)
			p_body.add_child(rocket)
		"equatorial_torque_ring":
			# Tangential plasma thrusters + golden gyroscopic torque ring
			var tring := MeshInstance3D.new()
			var torus := TorusMesh.new()
			torus.inner_radius = 0.13
			torus.outer_radius = 0.19
			torus.rings = 20
			torus.ring_segments = 8
			tring.mesh = torus
			tring.position = Vector3(0.0, 0.14, 0.0)
			tring.material_override = _make_pbr_mat("torque_ring", Color(0.95, 0.76, 0.28), 0.30, 0.75, Color(0.55, 0.40, 0.08))
			p_body.add_child(tring)

			for side in [-1.0, 1.0]:
				var jet := MeshInstance3D.new()
				var jcyl := CylinderMesh.new()
				jcyl.top_radius = 0.026
				jcyl.bottom_radius = 0.042
				jcyl.height = 0.22
				jcyl.radial_segments = 8
				jet.mesh = jcyl
				jet.position = Vector3(side * 0.11, 0.18, 0.0)
				jet.rotation_degrees.x = 72.0 * side
				jet.material_override = _make_pbr_mat("torque_jet", Color(0.35, 0.88, 1.0), 0.2, 0.5, Color(0.22, 0.78, 1.0))
				p_body.add_child(jet)
		"planetary_engine":
			# Colossal octagonal Earth-Mover thruster mountain + sky-piercing plasma plume!
			var mountain := MeshInstance3D.new()
			var mcyl := CylinderMesh.new()
			mcyl.top_radius = 0.13
			mcyl.bottom_radius = 0.25
			mcyl.height = 0.28
			mcyl.radial_segments = 8
			mountain.mesh = mcyl
			mountain.position = Vector3(0.0, 0.16, 0.0)
			mountain.material_override = _make_pbr_mat("pe_mountain", Color(0.34, 0.42, 0.54), 0.42, 0.72)
			p_body.add_child(mountain)

			var collar := MeshInstance3D.new()
			var ctorus := TorusMesh.new()
			ctorus.inner_radius = 0.09
			ctorus.outer_radius = 0.145
			ctorus.rings = 18
			ctorus.ring_segments = 8
			collar.mesh = ctorus
			collar.position = Vector3(0.0, 0.30, 0.0)
			collar.material_override = _make_pbr_mat("pe_collar", Color(0.38, 0.92, 1.0), 0.15, 0.5, Color(0.28, 0.88, 1.0) * 1.8)
			p_body.add_child(collar)

			var plume := Node3D.new()
			plume.name = "ThrustPlume"
			plume.position = Vector3(0.0, 0.30, 0.0)
			plume.visible = false
			var beam := MeshInstance3D.new()
			var bcyl := CylinderMesh.new()
			bcyl.top_radius = 0.022
			bcyl.bottom_radius = 0.095
			bcyl.height = 1.75
			bcyl.radial_segments = 12
			beam.mesh = bcyl
			beam.position = Vector3(0.0, 0.88, 0.0)
			beam.material_override = _make_unshaded_mat("pe_plume_beam", Color(0.45, 0.92, 1.0, 0.78), true)
			plume.add_child(beam)

			var core_beam := MeshInstance3D.new()
			var ccyl := CylinderMesh.new()
			ccyl.top_radius = 0.008
			ccyl.bottom_radius = 0.048
			ccyl.height = 1.45
			ccyl.radial_segments = 10
			core_beam.mesh = ccyl
			core_beam.position = Vector3(0.0, 0.74, 0.0)
			core_beam.material_override = _make_unshaded_mat("pe_plume_core", Color(0.92, 0.99, 1.0, 0.95), true)
			plume.add_child(core_beam)

			for shock_i in range(2):
				var shock := MeshInstance3D.new()
				var storus := TorusMesh.new()
				storus.inner_radius = 0.08 - 0.015 * float(shock_i)
				storus.outer_radius = 0.12 - 0.02 * float(shock_i)
				storus.rings = 16
				storus.ring_segments = 6
				shock.mesh = storus
				shock.position = Vector3(0.0, 0.32 + float(shock_i) * 0.42, 0.0)
				shock.material_override = _make_unshaded_mat("pe_shock_%d" % shock_i, Color(0.55, 0.95, 1.0, 0.65), true)
				plume.add_child(shock)
			p_body.add_child(plume)
		_:
			var fallback := MeshInstance3D.new()
			var box := BoxMesh.new()
			box.size = Vector3(0.20, 0.20, 0.20)
			fallback.mesh = box
			fallback.position = Vector3(0.0, 0.13, 0.0)
			fallback.material_override = _make_pbr_mat("default_bldg", Color(0.62, 0.74, 0.88), 0.45, 0.35)
			p_body.add_child(fallback)


static func _make_pbr_mat(p_key: String, p_albedo: Color, p_roughness: float, p_metallic: float, p_emission: Color = Color.BLACK) -> StandardMaterial3D:
	if _material_cache.has(p_key):
		return _material_cache[p_key]
	var mat := StandardMaterial3D.new()
	mat.albedo_color = p_albedo
	mat.roughness = p_roughness
	mat.metallic = p_metallic
	if p_emission != Color.BLACK:
		mat.emission_enabled = true
		mat.emission = p_emission
		mat.emission_energy_multiplier = 1.0
	_material_cache[p_key] = mat
	return mat


static func _make_unshaded_mat(p_key: String, p_color: Color, p_transparent: bool) -> StandardMaterial3D:
	if _material_cache.has(p_key):
		return _material_cache[p_key]
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = p_color
	if p_transparent:
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_material_cache[p_key] = mat
	return mat


static func create_ruin_node(p_visual_kind: String, p_stage: String) -> Node3D:
	var root := Node3D.new()
	root.name = "RuinMonument"
	var accent := Color(0.45, 0.78, 0.96)
	if p_stage == "located":
		accent = Color(1.0, 0.80, 0.32)
	elif p_stage == "excavated":
		accent = Color(0.32, 0.94, 0.72)

	var ring := MeshInstance3D.new()
	var torus := TorusMesh.new()
	torus.inner_radius = 0.18
	torus.outer_radius = 0.23
	torus.rings = 18
	torus.ring_segments = 6
	ring.mesh = torus
	ring.position = Vector3(0.0, 0.03, 0.0)
	ring.material_override = _make_unshaded_mat("ruin_ring_%s" % p_stage, Color(accent.r, accent.g, accent.b, 0.85), true)
	root.add_child(ring)

	if p_visual_kind == "armillary":
		for tilt in [-28.0, 32.0]:
			var band := MeshInstance3D.new()
			var btorus := TorusMesh.new()
			btorus.inner_radius = 0.11
			btorus.outer_radius = 0.135
			btorus.rings = 16
			btorus.ring_segments = 6
			band.mesh = btorus
			band.position = Vector3(0.0, 0.18, 0.0)
			band.rotation_degrees = Vector3(tilt, 20.0, -tilt * 0.6)
			band.material_override = _make_pbr_mat("ruin_bronze_%s" % p_stage, Color(0.76, 0.58, 0.28), 0.38, 0.75, accent * 0.28)
			root.add_child(band)
	elif p_visual_kind == "thruster_ruin":
		var nozzle := MeshInstance3D.new()
		var cyl := CylinderMesh.new()
		cyl.top_radius = 0.14
		cyl.bottom_radius = 0.20
		cyl.height = 0.20
		cyl.radial_segments = 8
		nozzle.mesh = cyl
		nozzle.position = Vector3(0.0, 0.11, 0.0)
		nozzle.rotation_degrees.z = 11.0
		nozzle.material_override = _make_pbr_mat("ruin_thruster_%s" % p_stage, Color(0.36, 0.42, 0.52), 0.55, 0.65, accent * 0.30)
		root.add_child(nozzle)
	else:
		# Ancient Trisolaran monolith stones
		for i in range(4):
			var angle := float(i) * TAU / 4.0 + 0.35
			var stone := MeshInstance3D.new()
			var sbox := BoxMesh.new()
			sbox.size = Vector3(0.045, 0.22 + 0.04 * float(i % 2), 0.065)
			stone.mesh = sbox
			stone.position = Vector3(cos(angle) * 0.11, 0.12, sin(angle) * 0.11)
			stone.rotation_degrees = Vector3(float(i * 5 - 7), rad_to_deg(-angle), 6.0)
			stone.material_override = _make_pbr_mat("ruin_stone_%s" % p_stage, Color(0.42, 0.46, 0.54), 0.78, 0.20, accent * 0.22)
			root.add_child(stone)

	var crystal := MeshInstance3D.new()
	crystal.name = "RuinCrystal"
	var oct := SphereMesh.new()
	oct.radius = 0.055
	oct.height = 0.13
	oct.radial_segments = 6
	oct.rings = 3
	crystal.mesh = oct
	crystal.position = Vector3(0.0, 0.34, 0.0)
	crystal.material_override = _make_unshaded_mat("ruin_crystal_%s" % p_stage, accent, false)
	root.add_child(crystal)
	return root


static func create_satellite_node(p_index: int = 0) -> Node3D:
	var root := Node3D.new()
	root.name = "OrbitalSatellite_%d" % p_index

	var bus := MeshInstance3D.new()
	var cyl := CylinderMesh.new()
	cyl.top_radius = 0.08
	cyl.bottom_radius = 0.08
	cyl.height = 0.18
	cyl.radial_segments = 8
	bus.mesh = cyl
	bus.rotation_degrees.z = 90.0
	bus.material_override = _make_pbr_mat("sat_bus", Color(0.95, 0.80, 0.32), 0.25, 0.85, Color(0.45, 0.35, 0.08))
	root.add_child(bus)

	for side in [-1.0, 1.0]:
		var wing := MeshInstance3D.new()
		var wbox := BoxMesh.new()
		wbox.size = Vector3(0.04, 0.015, 0.38)
		wing.mesh = wbox
		wing.position = Vector3(0.0, 0.0, side * 0.26)
		wing.material_override = _make_pbr_mat("sat_wing", Color(0.16, 0.52, 0.98), 0.18, 0.75, Color(0.12, 0.38, 0.82))
		root.add_child(wing)

	var beacon := MeshInstance3D.new()
	beacon.name = "SatBeacon"
	var orb := SphereMesh.new()
	orb.radius = 0.042
	orb.height = 0.084
	orb.radial_segments = 8
	orb.rings = 4
	beacon.mesh = orb
	beacon.position = Vector3(0.12, 0.0, 0.0)
	beacon.material_override = _make_unshaded_mat("sat_beacon", Color(0.42, 0.96, 1.0), false)
	root.add_child(beacon)
	return root
