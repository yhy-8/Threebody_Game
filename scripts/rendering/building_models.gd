class_name BuildingModels
extends RefCounted
## 第一版写实工业科幻 3D 建筑与载具模型库（匹配 PLANET_RADIUS = 1000.0、6,534 块 128×128 / 4,224×4,224×6 Cube-Sphere）：
## 1 格 ≈ 0.372 世界单位：每座建筑均由多层混凝土基座、金属骨架、功能罐体/玻璃穹顶/冷却塔/桁架天线与暖色/青色窗带组成。

const TILE_WORLD_SIZE := 0.372


static func create(p_type: String, p_size_tiles: int = 2, p_ghost: bool = false) -> Node3D:
	var root := Node3D.new()
	root.name = "B_%s" % p_type
	root.set_meta("building_type", p_type)
	var foot := maxf(0.32, float(p_size_tiles) * TILE_WORLD_SIZE * 0.94)
	var col := _color_for_type(p_type)

	# 写实工业 PBR 材质组
	var pad_mat := _make_mat(Color(0.15, 0.18, 0.22), p_ghost, 0.0, 0.12, 0.88)
	var concrete_mat := _make_mat(Color(0.34, 0.37, 0.41), p_ghost, 0.0, 0.15, 0.78)
	var steel_mat := _make_mat(Color(0.44, 0.49, 0.56), p_ghost, 0.0, 0.72, 0.34)
	var light_hull := _make_mat(Color(0.68, 0.72, 0.78), p_ghost, 0.0, 0.38, 0.42)
	var accent_mat := _make_mat(col, p_ghost, 0.04, 0.42, 0.44)
	var glass_mat := _make_mat(Color(0.10, 0.24, 0.36), p_ghost, 0.08, 0.25, 0.12)
	var win_warm := _make_mat(Color(1.0, 0.84, 0.50), p_ghost, 1.05, 0.05, 0.20)
	var win_cyan := _make_mat(Color(0.32, 0.90, 1.0), p_ghost, 1.25, 0.05, 0.18)
	var glow_mat := _make_mat(col.lightened(0.25), p_ghost, 1.15, 0.10, 0.22)

	# 1. 两级工程防沉降地基（深色混凝土垫层 + 斜切合金平台，紧贴曲面杜绝悬空感）
	var skirt_h := clampf(foot * 0.06, 0.028, 0.36)
	var base_h := clampf(foot * 0.08, 0.036, 0.48)
	_add_box(root, Vector3(foot * 1.02, skirt_h, foot * 1.02), Vector3(0.0, skirt_h * 0.5, 0.0), pad_mat, "Skirt")
	_add_box(root, Vector3(foot * 0.94, base_h, foot * 0.94), Vector3(0.0, skirt_h + base_h * 0.5, 0.0), concrete_mat, "Plinth")
	var y0 := skirt_h + base_h

	# 2. 按建筑类型构建精细多部件工业写实建筑体
	match p_type:
		"command_center":
			_build_command_center(root, foot, y0, steel_mat, light_hull, accent_mat, glass_mat, win_cyan, win_warm)
		"shelter":
			_build_shelter(root, foot, y0, steel_mat, light_hull, accent_mat, win_warm, pad_mat)
		"nursery":
			_build_nursery(root, foot, y0, light_hull, glass_mat, accent_mat, glow_mat, steel_mat)
		"dehydrator", "dehydration_vault":
			_build_dehydrator(root, foot, y0, p_type == "dehydration_vault", steel_mat, light_hull, accent_mat, win_cyan, pad_mat)
		"hub_material":
			_build_hub_material(root, foot, y0, steel_mat, accent_mat, concrete_mat, win_warm)
		"hub_people":
			_build_hub_people(root, foot, y0, light_hull, glass_mat, accent_mat, glow_mat, steel_mat)
		"hub_comm", "wireless_tx", "wireless_rx":
			_build_comm_tower(root, foot, y0, p_type != "hub_comm", steel_mat, light_hull, glow_mat, win_cyan)
		"hub_water", "water_pump", "rain_collector", "ice_melter":
			_build_water_facility(root, foot, y0, p_type, steel_mat, light_hull, accent_mat, win_cyan)
		"hub_power", "hand_generator":
			_build_power_substation(root, foot, y0, steel_mat, accent_mat, glow_mat, pad_mat)
		"solar_array":
			_build_solar_array(root, foot, y0, steel_mat, p_ghost)
		"hub_thermal", "heater_station":
			_build_thermal_station(root, foot, y0, steel_mat, accent_mat, glow_mat, pad_mat)
		"thermal_plant":
			_build_thermal_plant(root, foot, y0, concrete_mat, steel_mat, accent_mat, glow_mat)
		"farm":
			_build_farm(root, foot, y0, steel_mat, light_hull, p_ghost)
		"mine_stone", "mine_fuel":
			_build_mine(root, foot, y0, steel_mat, accent_mat, pad_mat, win_warm)
		"alloy_foundry":
			_build_foundry(root, foot, y0, steel_mat, concrete_mat, glow_mat, pad_mat)
		"observatory":
			_build_observatory(root, foot, y0, light_hull, steel_mat, glass_mat, win_cyan)
		"mech_lab", "thermo_lab", "nuclear_lab":
			_build_science_lab(root, foot, y0, light_hull, steel_mat, accent_mat, win_cyan, glow_mat)
		"exchanger":
			_build_exchanger(root, foot, y0, steel_mat, light_hull, win_cyan, win_warm)
		"fusion_reactor":
			_build_fusion_reactor(root, foot, y0, steel_mat, light_hull, win_cyan)
		"supercomputer":
			_build_supercomputer(root, foot, y0, pad_mat, steel_mat, win_cyan)
		"planetary_shield":
			_build_planetary_shield(root, foot, y0, steel_mat, light_hull, win_cyan)
		"orbital_engine":
			_build_orbital_engine(root, foot, y0, steel_mat, pad_mat, win_cyan)
		"starship_yard":
			_build_starship_yard(root, foot, y0, steel_mat, light_hull, win_warm, win_cyan)
		_:
			_add_box(root, Vector3(foot * 0.72, foot * 0.30, foot * 0.72), Vector3(0.0, y0 + foot * 0.15, 0.0), light_hull, "Body")
			_add_box(root, Vector3(foot * 0.74, foot * 0.04, foot * 0.74), Vector3(0.0, y0 + foot * 0.24, 0.0), accent_mat, "Trim")

	if not p_ghost:
		var ring := MeshInstance3D.new()
		ring.name = "SelectRing"
		var tm := TorusMesh.new()
		tm.inner_radius = foot * 0.56
		tm.outer_radius = foot * 0.62
		tm.rings = 32
		tm.ring_segments = 8
		ring.mesh = tm
		ring.position.y = 0.045
		ring.material_override = _make_mat(Color(0.32, 0.96, 1.0), false, 1.65)
		ring.visible = false
		root.add_child(ring)

		var dmg := MeshInstance3D.new()
		dmg.name = "DamageBeacon"
		var sp := SphereMesh.new()
		sp.radius = clampf(foot * 0.12, 0.065, 0.42)
		sp.height = sp.radius * 2.0
		dmg.mesh = sp
		dmg.position.y = y0 + foot * 0.62
		dmg.material_override = _make_mat(Color(1.0, 0.22, 0.16), false, 2.2)
		dmg.visible = false
		root.add_child(dmg)

		# 缺氧风格专业分析视图状态高亮环（默认隐藏，切换电网/水网/温度/辐射/物流/通信视图时按设施状态点亮）
		var ov := MeshInstance3D.new()
		ov.name = "OverlayHalo"
		var ov_m := TorusMesh.new()
		ov_m.inner_radius = foot * 0.55
		ov_m.outer_radius = foot * 0.60
		ov_m.rings = 28
		ov_m.ring_segments = 6
		ov.mesh = ov_m
		ov.position.y = 0.05
		var ov_mat := StandardMaterial3D.new()
		ov_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		ov_mat.albedo_color = Color(0.32, 0.96, 1.0, 0.92)
		ov_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		ov.material_override = ov_mat
		ov.visible = false
		root.add_child(ov)

	return root


# ── 各建筑精细多部件几何构造 ──────────────────────────────

static func _build_command_center(r: Node3D, f: float, y0: float, steel: Material, hull: Material, accent: Material, glass: Material, cyan: Material, warm: Material) -> void:
	# 下层八角装甲要塞与四角斜撑墩
	_add_cyl(r, f * 0.34, f * 0.42, f * 0.18, Vector3(0.0, y0 + f * 0.09, 0.0), steel, "LowerFort", 8)
	for sx in [-1.0, 1.0]:
		for sz in [-1.0, 1.0]:
			_add_box(r, Vector3(f * 0.15, f * 0.22, f * 0.15), Vector3(sx * f * 0.30, y0 + f * 0.11, sz * f * 0.30), hull, "Pier")
			_add_box(r, Vector3(f * 0.16, f * 0.025, f * 0.16), Vector3(sx * f * 0.30, y0 + f * 0.19, sz * f * 0.30), cyan, "PierLight")
	# 十字翼廊与补给停机坪
	_add_box(r, Vector3(f * 0.78, f * 0.10, f * 0.20), Vector3(0.0, y0 + f * 0.05, 0.0), hull, "WingX")
	_add_box(r, Vector3(f * 0.20, f * 0.10, f * 0.78), Vector3(0.0, y0 + f * 0.05, 0.0), hull, "WingZ")
	_add_box(r, Vector3(f * 0.79, f * 0.022, f * 0.16), Vector3(0.0, y0 + f * 0.075, 0.0), warm, "WingWinX")
	_add_box(r, Vector3(f * 0.16, f * 0.022, f * 0.79), Vector3(0.0, y0 + f * 0.075, 0.0), warm, "WingWinZ")
	# 中层环形指挥大厅 + 环形青色全景窗带
	_add_cyl(r, f * 0.24, f * 0.28, f * 0.16, Vector3(0.0, y0 + f * 0.25, 0.0), hull, "CommandRing", 16)
	_add_cyl(r, f * 0.255, f * 0.265, f * 0.045, Vector3(0.0, y0 + f * 0.27, 0.0), cyan, "PanoramicWindow", 16)
	# 顶层测地线玻璃穹顶 + 十字拱骨 + 文明水晶核心
	_add_sphere(r, f * 0.18, Vector3(0.0, y0 + f * 0.34, 0.0), glass, "GeoDome")
	_add_box(r, Vector3(f * 0.37, f * 0.02, f * 0.025), Vector3(0.0, y0 + f * 0.43, 0.0), steel, "DomeRibX")
	_add_box(r, Vector3(f * 0.025, f * 0.02, f * 0.37), Vector3(0.0, y0 + f * 0.43, 0.0), steel, "DomeRibZ")
	_add_sphere(r, f * 0.085, Vector3(0.0, y0 + f * 0.40, 0.0), cyan, "CrystalCore")
	# 旋转雷达天线塔
	var dish_pivot := Node3D.new()
	dish_pivot.name = "SpinPart"
	dish_pivot.position = Vector3(f * 0.27, y0 + f * 0.22, -f * 0.27)
	_add_cyl(dish_pivot, f * 0.014, f * 0.022, f * 0.22, Vector3(0.0, f * 0.11, 0.0), steel, "Mast", 8)
	_add_cyl(dish_pivot, f * 0.08, f * 0.02, f * 0.035, Vector3(0.03, f * 0.22, 0.0), accent, "Dish", 12, Vector3(0.0, 0.0, -0.55))
	r.add_child(dish_pivot)


static func _build_shelter(r: Node3D, f: float, y0: float, steel: Material, hull: Material, accent: Material, warm: Material, pad: Material) -> void:
	# 双层阶梯抗压住宅塔 + 屋顶装甲护盾 + 两层暖色居住窗带 + HVAC 空气净化机
	_add_box(r, Vector3(f * 0.78, f * 0.24, f * 0.72), Vector3(0.0, y0 + f * 0.12, 0.0), hull, "LowerHab")
	_add_box(r, Vector3(f * 0.80, f * 0.038, f * 0.66), Vector3(0.0, y0 + f * 0.10, 0.0), warm, "WinRow1X")
	_add_box(r, Vector3(f * 0.70, f * 0.038, f * 0.74), Vector3(0.0, y0 + f * 0.10, 0.0), warm, "WinRow1Z")
	_add_box(r, Vector3(f * 0.80, f * 0.038, f * 0.66), Vector3(0.0, y0 + f * 0.19, 0.0), warm, "WinRow2X")
	_add_box(r, Vector3(f * 0.70, f * 0.038, f * 0.74), Vector3(0.0, y0 + f * 0.19, 0.0), warm, "WinRow2Z")
	# 顶部收口装甲顶与通风机组
	_add_box(r, Vector3(f * 0.70, f * 0.09, f * 0.64), Vector3(0.0, y0 + f * 0.285, 0.0), steel, "ArmorRoof")
	_add_box(r, Vector3(f * 0.72, f * 0.024, f * 0.66), Vector3(0.0, y0 + f * 0.25, 0.0), accent, "AccentBand")
	_add_cyl(r, f * 0.08, f * 0.08, f * 0.08, Vector3(-f * 0.16, y0 + f * 0.36, -f * 0.10), pad, "HVAC1", 10)
	_add_cyl(r, f * 0.08, f * 0.08, f * 0.08, Vector3(f * 0.16, y0 + f * 0.36, -f * 0.10), pad, "HVAC2", 10)
	# 侧翼气闸门廊
	_add_box(r, Vector3(f * 0.24, f * 0.12, f * 0.16), Vector3(0.0, y0 + f * 0.06, f * 0.38), steel, "Airlock")


static func _build_nursery(r: Node3D, f: float, y0: float, hull: Material, glass: Material, accent: Material, glow: Material, steel: Material) -> void:
	_add_box(r, Vector3(f * 0.78, f * 0.14, f * 0.78), Vector3(0.0, y0 + f * 0.07, 0.0), hull, "BaseHall")
	_add_sphere(r, f * 0.28, Vector3(0.0, y0 + f * 0.14, 0.0), glass, "BioDome")
	_add_sphere(r, f * 0.16, Vector3(0.0, y0 + f * 0.14, 0.0), glow, "BioGlow")
	_add_cyl(r, f * 0.08, f * 0.08, f * 0.28, Vector3(-f * 0.32, y0 + f * 0.16, -f * 0.28), accent, "TankL", 12)
	_add_cyl(r, f * 0.08, f * 0.08, f * 0.28, Vector3(f * 0.32, y0 + f * 0.16, -f * 0.28), accent, "TankR", 12)
	_add_box(r, Vector3(f * 0.64, f * 0.03, f * 0.04), Vector3(0.0, y0 + f * 0.28, -f * 0.28), steel, "HeaderPipe")


static func _build_dehydrator(r: Node3D, f: float, y0: float, is_vault: bool, steel: Material, hull: Material, accent: Material, cyan: Material, pad: Material) -> void:
	if is_vault:
		# 4×4 分级脱水干体恒温库：四列装甲储藏舱 + 中央巡检桥 + 蓝色冷凝管
		for ix in [-0.26, 0.26]:
			for iz in [-0.24, 0.24]:
				_add_box(r, Vector3(f * 0.34, f * 0.20, f * 0.34), Vector3(ix * f, y0 + f * 0.10, iz * f), hull, "Bay")
				_add_box(r, Vector3(f * 0.36, f * 0.03, f * 0.36), Vector3(ix * f, y0 + f * 0.17, iz * f), accent, "BaySeal")
		_add_box(r, Vector3(f * 0.86, f * 0.08, f * 0.12), Vector3(0.0, y0 + f * 0.18, 0.0), steel, "Bridge")
		_add_cyl(r, f * 0.07, f * 0.07, f * 0.28, Vector3(0.0, y0 + f * 0.14, 0.0), cyan, "CryoCore", 12)
	else:
		# 2×2 脱水浸泡中心：双卧式脱水加压仓 + 透明回收水罐
		_add_box(r, Vector3(f * 0.78, f * 0.12, f * 0.72), Vector3(0.0, y0 + f * 0.06, 0.0), pad, "Deck")
		_add_cyl(r, f * 0.11, f * 0.11, f * 0.56, Vector3(-f * 0.16, y0 + f * 0.21, 0.0), accent, "ChamberL", 12, Vector3(PI * 0.5, 0.0, 0.0))
		_add_cyl(r, f * 0.11, f * 0.11, f * 0.56, Vector3(f * 0.16, y0 + f * 0.21, 0.0), steel, "ChamberR", 12, Vector3(PI * 0.5, 0.0, 0.0))
		_add_cyl(r, f * 0.12, f * 0.12, f * 0.28, Vector3(0.0, y0 + f * 0.18, -f * 0.26), cyan, "WaterRecoveryTank", 14)


static func _build_hub_material(r: Node3D, f: float, y0: float, steel: Material, accent: Material, concrete: Material, warm: Material) -> void:
	# 龙门吊货场 + 双层堆叠集装箱 + 调度控制室
	_add_box(r, Vector3(f * 0.78, f * 0.08, f * 0.30), Vector3(0.0, y0 + f * 0.04, -f * 0.22), concrete, "DispatchOffice")
	_add_box(r, Vector3(f * 0.74, f * 0.03, f * 0.32), Vector3(0.0, y0 + f * 0.07, -f * 0.22), warm, "OfficeWin")
	# 双龙门架
	for sx in [-0.34, 0.34]:
		for sz in [-0.08, 0.30]:
			_add_box(r, Vector3(f * 0.06, f * 0.36, f * 0.06), Vector3(sx * f, y0 + f * 0.18, sz * f), steel, "Leg")
		_add_box(r, Vector3(f * 0.06, f * 0.05, f * 0.44), Vector3(sx * f, y0 + f * 0.35, f * 0.11), steel, "Rail")
	_add_box(r, Vector3(f * 0.74, f * 0.055, f * 0.08), Vector3(0.0, y0 + f * 0.38, f * 0.10), accent, "GantryBeam")
	# 货箱堆栈
	_add_box(r, Vector3(f * 0.24, f * 0.12, f * 0.14), Vector3(-f * 0.14, y0 + f * 0.06, f * 0.12), accent, "Cargo1")
	_add_box(r, Vector3(f * 0.24, f * 0.12, f * 0.14), Vector3(f * 0.14, y0 + f * 0.06, f * 0.16), steel, "Cargo2")
	_add_box(r, Vector3(f * 0.22, f * 0.11, f * 0.13), Vector3(-f * 0.12, y0 + f * 0.175, f * 0.12), accent, "Cargo3")


static func _build_hub_people(r: Node3D, f: float, y0: float, hull: Material, glass: Material, accent: Material, glow: Material, steel: Material) -> void:
	# 拱顶交通枢纽站 + 双侧候车通道 + 绿色信标
	_add_box(r, Vector3(f * 0.80, f * 0.14, f * 0.56), Vector3(0.0, y0 + f * 0.07, 0.0), hull, "TerminalBase")
	_add_cyl(r, f * 0.24, f * 0.24, f * 0.74, Vector3(0.0, y0 + f * 0.16, 0.0), glass, "VaultRoof", 14, Vector3(0.0, 0.0, PI * 0.5))
	for sx in [-0.28, 0.0, 0.28]:
		_add_box(r, Vector3(f * 0.04, f * 0.28, f * 0.52), Vector3(sx * f, y0 + f * 0.16, 0.0), steel, "ArchRib")
	_add_box(r, Vector3(f * 0.82, f * 0.035, f * 0.58), Vector3(0.0, y0 + f * 0.12, 0.0), accent, "TransitTrim")
	_add_sphere(r, f * 0.065, Vector3(0.0, y0 + f * 0.43, 0.0), glow, "TransitBeacon")


static func _build_comm_tower(r: Node3D, f: float, y0: float, is_wireless: bool, steel: Material, hull: Material, glow: Material, cyan: Material) -> void:
	_add_box(r, Vector3(f * 0.72, f * 0.14, f * 0.72), Vector3(0.0, y0 + f * 0.07, 0.0), hull, "RelayHouse")
	_add_box(r, Vector3(f * 0.74, f * 0.028, f * 0.74), Vector3(0.0, y0 + f * 0.11, 0.0), cyan, "StatusStrip")
	var h := f * (1.05 if is_wireless else 0.78)
	_add_cyl(r, f * 0.035, f * 0.11, h, Vector3(0.0, y0 + f * 0.14 + h * 0.5, 0.0), steel, "LatticeMast", 6)
	# 三层相控阵发光环
	for k in 3:
		var ry := y0 + f * 0.28 + float(k) * (h * 0.26)
		var rr := lerpf(f * 0.15, f * 0.08, float(k) / 2.0)
		var ring := MeshInstance3D.new()
		var tm := TorusMesh.new()
		tm.inner_radius = rr * 0.78; tm.outer_radius = rr; tm.rings = 16; tm.ring_segments = 6
		ring.mesh = tm
		ring.position = Vector3(0.0, ry, 0.0)
		ring.material_override = glow
		r.add_child(ring)
	_add_sphere(r, f * 0.07, Vector3(0.0, y0 + f * 0.16 + h, 0.0), glow, "TipEmitter")


static func _build_water_facility(r: Node3D, f: float, y0: float, p_type: String, steel: Material, hull: Material, accent: Material, cyan: Material) -> void:
	_add_box(r, Vector3(f * 0.74, f * 0.12, f * 0.74), Vector3(0.0, y0 + f * 0.06, 0.0), hull, "PumpHouse")
	if p_type == "rain_collector":
		_add_cyl(r, f * 0.42, f * 0.16, f * 0.16, Vector3(0.0, y0 + f * 0.20, 0.0), steel, "Funnel", 16)
		_add_cyl(r, f * 0.36, f * 0.18, f * 0.04, Vector3(0.0, y0 + f * 0.26, 0.0), cyan, "WaterPool", 16)
	else:
		_add_sphere(r, f * 0.19, Vector3(-f * 0.17, y0 + f * 0.24, 0.0), accent, "WaterSphereL")
		_add_sphere(r, f * 0.19, Vector3(f * 0.17, y0 + f * 0.24, 0.0), accent, "WaterSphereR")
		_add_cyl(r, f * 0.045, f * 0.045, f * 0.44, Vector3(0.0, y0 + f * 0.24, 0.0), cyan, "Manifold", 10, Vector3(0.0, 0.0, PI * 0.5))
		_add_cyl(r, f * 0.06, f * 0.08, f * 0.24, Vector3(0.0, y0 + f * 0.18, f * 0.24), steel, "IntakePipe", 10)


static func _build_power_substation(r: Node3D, f: float, y0: float, steel: Material, accent: Material, glow: Material, pad: Material) -> void:
	_add_box(r, Vector3(f * 0.74, f * 0.18, f * 0.36), Vector3(0.0, y0 + f * 0.09, -f * 0.16), steel, "TransformerHall")
	for sx in [-0.24, 0.0, 0.24]:
		_add_cyl(r, f * 0.06, f * 0.07, f * 0.30, Vector3(sx * f, y0 + f * 0.18, f * 0.20), pad, "Insulator", 10)
		_add_cyl(r, f * 0.085, f * 0.085, f * 0.035, Vector3(sx * f, y0 + f * 0.26, f * 0.20), glow, "CoilRing", 10)
	_add_box(r, Vector3(f * 0.62, f * 0.03, f * 0.04), Vector3(0.0, y0 + f * 0.33, f * 0.20), accent, "BusBar")


static func _build_solar_array(r: Node3D, f: float, y0: float, steel: Material, p_ghost: bool) -> void:
	var pv_mat := _make_mat(Color(0.08, 0.22, 0.48), p_ghost, 0.12, 0.82, 0.14)
	_add_box(r, Vector3(f * 0.16, f * 0.12, f * 0.16), Vector3(0.0, y0 + f * 0.06, 0.0), steel, "Inverter")
	# 3×2 倾斜光伏板阵列 + 金属支架
	for ix in [-0.28, 0.0, 0.28]:
		for iz in [-0.24, 0.24]:
			_add_cyl(r, f * 0.025, f * 0.035, f * 0.10, Vector3(ix * f, y0 + f * 0.05, iz * f), steel, "Post", 6)
			_add_box(r, Vector3(f * 0.24, f * 0.02, f * 0.36), Vector3(ix * f, y0 + f * 0.12, iz * f), pv_mat, "PVPanel", Vector3(0.32, 0.0, 0.0))


static func _build_thermal_station(r: Node3D, f: float, y0: float, steel: Material, accent: Material, glow: Material, pad: Material) -> void:
	_add_cyl(r, f * 0.16, f * 0.18, f * 0.32, Vector3(-f * 0.16, y0 + f * 0.16, 0.0), steel, "BoilerDrum", 14)
	_add_box(r, Vector3(f * 0.32, f * 0.24, f * 0.56), Vector3(f * 0.18, y0 + f * 0.12, 0.0), pad, "HeatCore")
	for iz in [-0.20, -0.07, 0.07, 0.20]:
		_add_box(r, Vector3(f * 0.36, f * 0.28, f * 0.035), Vector3(f * 0.18, y0 + f * 0.15, iz * f), glow, "RadiatorFin")
	_add_cyl(r, f * 0.05, f * 0.07, f * 0.42, Vector3(-f * 0.16, y0 + f * 0.26, -f * 0.20), accent, "VentStack", 10)


static func _build_thermal_plant(r: Node3D, f: float, y0: float, concrete: Material, steel: Material, accent: Material, glow: Material) -> void:
	_add_box(r, Vector3(f * 0.78, f * 0.18, f * 0.34), Vector3(0.0, y0 + f * 0.09, f * 0.22), steel, "TurbineHall")
	_add_box(r, Vector3(f * 0.80, f * 0.03, f * 0.36), Vector3(0.0, y0 + f * 0.14, f * 0.22), glow, "HallGlow")
	# 双双曲线冷却塔
	for sx in [-0.21, 0.21]:
		_add_cyl(r, f * 0.13, f * 0.20, f * 0.46, Vector3(sx * f, y0 + f * 0.23, -f * 0.16), concrete, "CoolingTower", 16)
		_add_cyl(r, f * 0.145, f * 0.145, f * 0.035, Vector3(sx * f, y0 + f * 0.42, -f * 0.16), accent, "TowerRim", 16)


static func _build_farm(r: Node3D, f: float, y0: float, steel: Material, hull: Material, p_ghost: bool) -> void:
	var crop_mat := _make_mat(Color(0.18, 0.56, 0.22), p_ghost, 0.12, 0.05, 0.72)
	var dome_glass := _make_mat(Color(0.55, 0.86, 0.74), p_ghost, 0.14, 0.15, 0.15)
	_add_box(r, Vector3(f * 0.82, f * 0.08, f * 0.14), Vector3(0.0, y0 + f * 0.04, -f * 0.32), hull, "IrrigationHeader")
	# 三联拱形水培玻璃大棚
	for sx in [-0.27, 0.0, 0.27]:
		_add_box(r, Vector3(f * 0.21, f * 0.05, f * 0.58), Vector3(sx * f, y0 + f * 0.025, f * 0.08), crop_mat, "CropBed")
		_add_cyl(r, f * 0.11, f * 0.11, f * 0.58, Vector3(sx * f, y0 + f * 0.08, f * 0.08), dome_glass, "GreenhouseBay", 12, Vector3(PI * 0.5, 0.0, 0.0))
		_add_box(r, Vector3(f * 0.025, f * 0.14, f * 0.60), Vector3((sx - 0.11) * f, y0 + f * 0.07, f * 0.08), steel, "FrameRib")


static func _build_mine(r: Node3D, f: float, y0: float, steel: Material, accent: Material, pad: Material, warm: Material) -> void:
	# 矿井井架 + 传送带溜槽 + 储矿料仓
	_add_box(r, Vector3(f * 0.34, f * 0.14, f * 0.34), Vector3(-f * 0.20, y0 + f * 0.07, -f * 0.16), pad, "ShaftCollar")
	_add_cyl(r, f * 0.04, f * 0.15, f * 0.50, Vector3(-f * 0.20, y0 + f * 0.30, -f * 0.16), steel, "Headframe", 4)
	_add_box(r, Vector3(f * 0.44, f * 0.05, f * 0.10), Vector3(0.02 * f, y0 + f * 0.20, 0.02 * f), accent, "Conveyor", Vector3(0.0, -0.45, -0.35))
	_add_cyl(r, f * 0.14, f * 0.14, f * 0.30, Vector3(f * 0.22, y0 + f * 0.15, f * 0.18), accent, "Silo1", 12)
	_add_box(r, Vector3(f * 0.22, f * 0.12, f * 0.20), Vector3(-f * 0.20, y0 + f * 0.06, f * 0.22), steel, "ControlShack")
	_add_box(r, Vector3(f * 0.23, f * 0.03, f * 0.14), Vector3(-f * 0.20, y0 + f * 0.09, f * 0.22), warm, "ShackWin")


static func _build_foundry(r: Node3D, f: float, y0: float, steel: Material, concrete: Material, glow: Material, pad: Material) -> void:
	_add_box(r, Vector3(f * 0.78, f * 0.22, f * 0.62), Vector3(0.0, y0 + f * 0.11, f * 0.06), concrete, "SmelterHall")
	_add_box(r, Vector3(f * 0.80, f * 0.05, f * 0.30), Vector3(0.0, y0 + f * 0.09, f * 0.16), glow, "MoltenVent")
	for sx in [-0.24, 0.0, 0.24]:
		_add_cyl(r, f * 0.05, f * 0.075, f * 0.48, Vector3(sx * f, y0 + f * 0.28, -f * 0.24), pad, "Smokestack", 10)
	_add_box(r, Vector3(f * 0.64, f * 0.06, f * 0.16), Vector3(0.0, y0 + f * 0.25, f * 0.06), steel, "RoofVent")


static func _build_observatory(r: Node3D, f: float, y0: float, hull: Material, steel: Material, glass: Material, cyan: Material) -> void:
	_add_cyl(r, f * 0.34, f * 0.38, f * 0.18, Vector3(0.0, y0 + f * 0.09, 0.0), hull, "DrumBase", 16)
	_add_cyl(r, f * 0.36, f * 0.36, f * 0.03, Vector3(0.0, y0 + f * 0.12, 0.0), cyan, "ObsBand", 16)
	var dome := Node3D.new()
	dome.name = "SpinPart"
	dome.position = Vector3(0.0, y0 + f * 0.18, 0.0)
	_add_sphere(dome, f * 0.30, Vector3.ZERO, hull, "WhiteDome")
	_add_box(dome, Vector3(f * 0.09, f * 0.26, f * 0.32), Vector3(0.0, f * 0.10, f * 0.12), glass, "DomeSlit")
	_add_cyl(dome, f * 0.045, f * 0.055, f * 0.36, Vector3(0.0, f * 0.18, f * 0.24), steel, "TelescopeTube", 12, Vector3(0.95, 0.0, 0.0))
	r.add_child(dome)


static func _build_science_lab(r: Node3D, f: float, y0: float, hull: Material, steel: Material, accent: Material, cyan: Material, glow: Material) -> void:
	_add_box(r, Vector3(f * 0.78, f * 0.20, f * 0.72), Vector3(0.0, y0 + f * 0.10, 0.0), hull, "LabWing")
	_add_box(r, Vector3(f * 0.80, f * 0.04, f * 0.74), Vector3(0.0, y0 + f * 0.15, 0.0), cyan, "LabWindows")
	_add_cyl(r, f * 0.18, f * 0.22, f * 0.18, Vector3(0.0, y0 + f * 0.28, 0.0), steel, "TestChamber", 14)
	_add_sphere(r, f * 0.11, Vector3(0.0, y0 + f * 0.38, 0.0), glow, "LabCore")
	_add_box(r, Vector3(f * 0.54, f * 0.03, f * 0.54), Vector3(0.0, y0 + f * 0.21, 0.0), accent, "RoofTrim")


static func _build_exchanger(r: Node3D, f: float, y0: float, steel: Material, hull: Material, cyan: Material, warm: Material) -> void:
	_add_box(r, Vector3(f * 0.82, f * 0.12, f * 0.26), Vector3(0.0, y0 + f * 0.06, 0.0), steel, "BridgeX")
	_add_box(r, Vector3(f * 0.26, f * 0.12, f * 0.82), Vector3(0.0, y0 + f * 0.06, 0.0), steel, "BridgeZ")
	_add_cyl(r, f * 0.20, f * 0.22, f * 0.24, Vector3(0.0, y0 + f * 0.16, 0.0), hull, "SwitchCore", 12)
	_add_cyl(r, f * 0.23, f * 0.23, f * 0.04, Vector3(0.0, y0 + f * 0.22, 0.0), cyan, "RingTop", 12)
	_add_cyl(r, f * 0.23, f * 0.23, f * 0.04, Vector3(0.0, y0 + f * 0.12, 0.0), warm, "RingBot", 12)


static func _build_fusion_reactor(r: Node3D, f: float, y0: float, steel: Material, hull: Material, cyan: Material) -> void:
	var torus := MeshInstance3D.new()
	var tm := TorusMesh.new()
	tm.inner_radius = f * 0.20; tm.outer_radius = f * 0.34; tm.rings = 28; tm.ring_segments = 14
	torus.mesh = tm
	torus.position = Vector3(0.0, y0 + f * 0.16, 0.0)
	torus.material_override = steel
	r.add_child(torus)
	# 8 组超导 D 形磁体线圈
	for k in 8:
		var ang := float(k) * (TAU / 8.0)
		_add_box(r, Vector3(f * 0.05, f * 0.22, f * 0.20), Vector3(cos(ang) * f * 0.27, y0 + f * 0.16, sin(ang) * f * 0.27), hull, "Coil", Vector3(0.0, -ang + PI * 0.5, 0.0))
	_add_sphere(r, f * 0.14, Vector3(0.0, y0 + f * 0.18, 0.0), cyan, "PlasmaCore")
	for ang in [0.0, PI * 0.5, PI, PI * 1.5]:
		_add_box(r, Vector3(f * 0.12, f * 0.12, f * 0.24), Vector3(cos(ang) * f * 0.38, y0 + f * 0.08, sin(ang) * f * 0.38), hull, "CoolantWing", Vector3(0.0, -ang, 0.0))


static func _build_supercomputer(r: Node3D, f: float, y0: float, pad: Material, steel: Material, cyan: Material) -> void:
	_add_box(r, Vector3(f * 0.84, f * 0.12, f * 0.84), Vector3(0.0, y0 + f * 0.06, 0.0), pad, "CryoFloor")
	for ix in [-0.30, -0.18, -0.06, 0.06, 0.18, 0.30]:
		_add_box(r, Vector3(f * 0.075, f * 0.32, f * 0.68), Vector3(ix * f, y0 + f * 0.22, 0.0), steel, "BladeRack")
		_add_box(r, Vector3(f * 0.082, f * 0.03, f * 0.66), Vector3(ix * f, y0 + f * 0.30, 0.0), cyan, "BladeLED")
	_add_sphere(r, f * 0.11, Vector3(0.0, y0 + f * 0.44, 0.0), cyan, "QuantumCore")


static func _build_planetary_shield(r: Node3D, f: float, y0: float, steel: Material, hull: Material, cyan: Material) -> void:
	_add_cyl(r, f * 0.38, f * 0.44, f * 0.12, Vector3(0.0, y0 + f * 0.06, 0.0), steel, "RingBase", 24)
	_add_sphere(r, f * 0.24, Vector3(0.0, y0 + f * 0.14, 0.0), cyan, "EmitterCore")
	for k in 6:
		var ang := float(k) * (TAU / 6.0)
		_add_cyl(r, f * 0.025, f * 0.05, f * 0.42, Vector3(cos(ang) * f * 0.34, y0 + f * 0.21, sin(ang) * f * 0.34), hull, "Pylon", 8)


static func _build_orbital_engine(r: Node3D, f: float, y0: float, steel: Material, pad: Material, cyan: Material) -> void:
	_add_cyl(r, f * 0.36, f * 0.45, f * 0.22, Vector3(0.0, y0 + f * 0.11, 0.0), pad, "ThrusterCitadel", 12)
	_add_cyl(r, f * 0.26, f * 0.34, f * 0.28, Vector3(0.0, y0 + f * 0.32, 0.0), steel, "NozzleCasing", 16)
	_add_cyl(r, f * 0.20, f * 0.16, f * 0.12, Vector3(0.0, y0 + f * 0.44, 0.0), cyan, "PlasmaPlume", 16)
	for k in 8:
		var ang := float(k) * (TAU / 8.0)
		_add_box(r, Vector3(f * 0.06, f * 0.36, f * 0.14), Vector3(cos(ang) * f * 0.34, y0 + f * 0.22, sin(ang) * f * 0.34), steel, "Buttress", Vector3(0.0, -ang + PI * 0.5, 0.0))


static func _build_starship_yard(r: Node3D, f: float, y0: float, steel: Material, hull: Material, warm: Material, cyan: Material) -> void:
	# 星际方舟船坞：双排高耸龙门支架 + 船体龙骨与引擎尾喷口
	for sx in [-0.28, 0.28]:
		for iz in [-0.30, 0.0, 0.30]:
			_add_box(r, Vector3(f * 0.06, f * 0.44, f * 0.06), Vector3(sx * f, y0 + f * 0.22, iz * f), steel, "DockTower")
		_add_box(r, Vector3(f * 0.06, f * 0.05, f * 0.68), Vector3(sx * f, y0 + f * 0.44, 0.0), steel, "DockRail")
	_add_cyl(r, f * 0.10, f * 0.14, f * 0.68, Vector3(0.0, y0 + f * 0.26, 0.0), hull, "ArkHull", 16, Vector3(PI * 0.5, 0.0, 0.0))
	_add_cyl(r, f * 0.13, f * 0.13, f * 0.05, Vector3(0.0, y0 + f * 0.26, -f * 0.34), cyan, "ArkEngineGlow", 16, Vector3(PI * 0.5, 0.0, 0.0))
	_add_box(r, Vector3(f * 0.58, f * 0.04, f * 0.07), Vector3(0.0, y0 + f * 0.45, 0.0), warm, "OverheadCrane")


# ── 动态更新、矿藏、与精细微型载具 ────────────────────────

static func update(p_node: Node3D, p_building: Dictionary, p_selected: bool, p_time: float) -> void:
	var ring := p_node.get_node_or_null("SelectRing") as MeshInstance3D
	if ring != null:
		ring.visible = p_selected
	var is_dmg := bool(p_building.get("damaged", false))
	var dmg := p_node.get_node_or_null("DamageBeacon") as MeshInstance3D
	if dmg != null:
		dmg.visible = is_dmg
		if is_dmg:
			dmg.scale = Vector3.ONE * (0.85 + 0.3 * absf(sin(p_time * 5.0)))
	var spin := p_node.get_node_or_null("SpinPart") as Node3D
	if spin != null and not is_dmg and bool(p_building.get("enabled", true)):
		spin.rotation.y = p_time * 0.38


static func set_overlay_halo(p_node: Node3D, p_visible: bool, p_color: Color = Color.CYAN) -> void:
	var ov := p_node.get_node_or_null("OverlayHalo") as MeshInstance3D
	if ov == null:
		return
	ov.visible = p_visible
	if p_visible and ov.material_override is StandardMaterial3D:
		(ov.material_override as StandardMaterial3D).albedo_color = Color(p_color.r, p_color.g, p_color.b, 0.92)


static func create_deposit_marker(p_kind: int) -> Node3D:
	var root := Node3D.new()
	var col := Color(0.62, 0.72, 0.86)
	if p_kind == 2:
		col = Color(0.92, 0.54, 0.18)
	elif p_kind == 3:
		col = Color(0.72, 0.42, 0.96)
	var mat := _make_mat(col, false, 0.28, 0.55, 0.38)
	_add_cyl(root, 0.10, 0.28, 0.24, Vector3(0.0, 0.12, 0.0), mat, "OreMain", 6)
	_add_cyl(root, 0.06, 0.16, 0.16, Vector3(0.18, 0.08, 0.12), mat, "OreSub", 6)
	return root


## 精细铰接式微型工程载具（底盘 + 四轮组 + 功能货厢/乘员舱 + 前车灯）与残骸
static func create_moving_unit_marker(p_kind: String, p_is_wreck: bool) -> Node3D:
	var root := Node3D.new()
	var chassis_mat := _make_mat(Color(0.20, 0.23, 0.28), false, 0.0, 0.55, 0.45)
	if p_is_wreck:
		_add_box(root, Vector3(0.15, 0.06, 0.20), Vector3(0.0, 0.03, 0.0), _make_mat(Color(0.26, 0.14, 0.12), false, 0.1, 0.3, 0.8), "WreckHull", Vector3(0.12, 0.4, -0.25))
		_add_sphere(root, 0.045, Vector3(0.0, 0.09, 0.0), _make_mat(Color(1.0, 0.28, 0.14), false, 1.8), "WreckFlare")
		return root

	var sc := 1.25 if p_kind == "cc_supply" else 1.0
	var col := Color(0.94, 0.72, 0.24)
	match p_kind:
		"people": col = Color(0.28, 0.86, 0.54)
		"comm": col = Color(0.74, 0.48, 0.98)
		"repair": col = Color(0.28, 0.84, 1.0)
		"cc_supply": col = Color(0.96, 0.90, 0.58)
	var body_mat := _make_mat(col, false, 0.25, 0.45, 0.35)
	var light_mat := _make_mat(Color(1.0, 0.96, 0.82), false, 1.6)
	# 底盘与车厢
	_add_box(root, Vector3(0.11 * sc, 0.035 * sc, 0.18 * sc), Vector3(0.0, 0.028 * sc, 0.0), chassis_mat, "Chassis")
	_add_box(root, Vector3(0.095 * sc, 0.055 * sc, 0.12 * sc), Vector3(0.0, 0.068 * sc, -0.015 * sc), body_mat, "Cabin")
	# 车头灯
	_add_box(root, Vector3(0.075 * sc, 0.018 * sc, 0.015 * sc), Vector3(0.0, 0.042 * sc, 0.092 * sc), light_mat, "Headlights")
	return root


static func _color_for_type(p_type: String) -> Color:
	match p_type:
		"command_center": return Color(0.26, 0.78, 0.96)
		"shelter", "nursery": return Color(0.34, 0.74, 0.52)
		"dehydrator", "dehydration_vault": return Color(0.84, 0.64, 0.28)
		"hub_material": return Color(0.88, 0.62, 0.20)
		"hub_people": return Color(0.28, 0.80, 0.50)
		"hub_comm", "wireless_tx", "wireless_rx": return Color(0.68, 0.44, 0.94)
		"hub_water", "water_pump", "rain_collector", "ice_melter": return Color(0.22, 0.68, 0.94)
		"hub_power", "hand_generator", "solar_array", "thermal_plant", "fusion_reactor": return Color(0.94, 0.78, 0.24)
		"hub_thermal", "heater_station": return Color(0.92, 0.38, 0.24)
		"exchanger": return Color(0.80, 0.84, 0.90)
		"farm": return Color(0.26, 0.68, 0.30)
		"mine_stone", "mine_fuel", "alloy_foundry": return Color(0.62, 0.54, 0.44)
		"observatory", "mech_lab", "thermo_lab", "nuclear_lab", "supercomputer": return Color(0.38, 0.78, 0.94)
		"planetary_shield": return Color(0.36, 0.68, 0.98)
		"orbital_engine": return Color(0.28, 0.84, 0.98)
		"starship_yard": return Color(0.90, 0.72, 0.34)
	return Color(0.64, 0.72, 0.82)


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


static func _add_box(p_parent: Node3D, p_size: Vector3, p_pos: Vector3, p_mat: Material, p_name: String, p_rot: Vector3 = Vector3.ZERO) -> void:
	var mi := MeshInstance3D.new()
	mi.name = p_name
	var m := BoxMesh.new()
	m.size = p_size
	mi.mesh = m
	mi.position = p_pos
	mi.rotation = p_rot
	mi.material_override = p_mat
	p_parent.add_child(mi)


static func _add_cyl(p_parent: Node3D, p_top: float, p_bot: float, p_h: float, p_pos: Vector3, p_mat: Material, p_name: String, p_seg: int = 16, p_rot: Vector3 = Vector3.ZERO) -> void:
	var mi := MeshInstance3D.new()
	mi.name = p_name
	var m := CylinderMesh.new()
	m.top_radius = p_top
	m.bottom_radius = p_bot
	m.height = p_h
	m.radial_segments = p_seg
	mi.mesh = m
	mi.position = p_pos
	mi.rotation = p_rot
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
