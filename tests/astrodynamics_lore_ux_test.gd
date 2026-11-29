extends Node
## End-to-end verification for progressive HUD unfolding, Survival Compass,
## Three-Body sky phenomena, previous-cycle ruins archaeology & 3D monuments,
## geothermal heating, orbital satellite constellation, planetary spin torque,
## RK4 Planetary Engine orbital steering, dual grand victories, and Schema v12 persistence.

var _failed: bool = false


func _ready() -> void:
	await get_tree().process_frame
	GameState.set_process(false)
	GameState.set_developer_mode(false)
	await _test_progressive_hud_and_compass()
	_test_celestial_phenomena()
	await _test_ruins_archaeology_and_3d_visuals()
	await _test_geothermal_and_satellites()
	await _test_planetary_propulsion_and_victories()
	_test_save_load_roundtrip()
	GameState.reset()
	if _failed:
		get_tree().quit(1)
		return
	print("ASTRODYNAMICS_LORE_UX_TEST_OK")
	get_tree().quit(0)


func _test_progressive_hud_and_compass() -> void:
	_expect(GameState.new_game("渐进认知罗盘测试宇宙"), "无法创建渐进认知测试宇宙")
	var cap_id := int((GameState.settlement_system.candidate_views[0] as Dictionary).get("zone_id", 0))
	var pre_compass: Dictionary = GameState.get_survival_compass_view()
	_expect(str(pre_compass.get("action_id", "")) == "focus_capital", "定都前生存罗盘应指向候选区定位")

	_expect(bool(GameState.confirm_capital(cap_id).get("success", false)), "确认首都失败")

	var root := get_tree().root
	root.size = Vector2i(1920, 1080)
	var screen: Control = (load("res://scenes/game/main_screen.tscn") as PackedScene).instantiate()
	root.add_child(screen)
	screen.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	await get_tree().process_frame
	await get_tree().process_frame

	var power_label: Label = screen.get_node("PanelContainer/LeftHud/LeftScroll/LeftVBox/VitalBarsBox/PowerBarLabel")
	var power_bar: ProgressBar = screen.get_node("PanelContainer/LeftHud/LeftScroll/LeftVBox/VitalBarsBox/PowerBar")
	var res_summary: Label = screen.get_node("PanelContainer/LeftHud/LeftScroll/LeftVBox/ResourceSummary")
	var civ_summary: Label = screen.get_node("PanelContainer/LeftHud/LeftScroll/LeftVBox/CivilizationSummary")
	var compass_card: Control = screen.get_node("PanelContainer/LeftHud/LeftScroll/LeftVBox/SurvivalCompassCard")
	var compass_btn: Button = screen.get_node("PanelContainer/LeftHud/LeftScroll/LeftVBox/SurvivalCompassCard/CompassVBox/CompassActionButton")
	var chronicle_btn: Button = screen.get_node_or_null("Toolbar/ChronicleButton")

	_expect(not power_label.visible and not power_bar.visible, "石器求生开局不应提前暴露电网 kW 条")
	_expect(not res_summary.text.contains("铜") and not res_summary.text.contains("稀有"), "石器求生开局不应提前堆砌铜矿与稀有矿物")
	_expect(not civ_summary.text.contains("脱水库"), "未解锁庇护/脱水前不应显示空置脱水库")
	_expect(compass_card.visible and str(GameState.get_survival_compass_view().get("action_id", "")) == "open_zone_build", "定都后生存罗盘第一步应引导建造采集营地")
	_expect(chronicle_btn != null and chronicle_btn.visible, "主界面工具栏应包含「纪事」入口")

	# Click compass button to open QuickBuildOverlay directly on MainScreen
	compass_btn.pressed.emit()
	await get_tree().process_frame
	var qb_overlay: Control = screen.get_node("QuickBuildOverlay")
	_expect(qb_overlay.visible, "点击生存罗盘建造按钮应直接弹出本地建造面板")
	qb_overlay.visible = false

	# Construct and complete algae_foraging, verify compass advances step-by-step
	var build_res: Dictionary = GameState.execute_regional_construction("build_algae_foraging", cap_id)
	_expect(bool(build_res.get("success", false)), "建造藻类采集营地失败")
	var b_id := int(build_res.get("building_id", -1))
	var bldg = GameState.entities.get_building(b_id)
	bldg.under_construction = false
	bldg.active = true
	screen._refresh_panels()
	_expect(str(GameState.get_survival_compass_view().get("action_id", "")) == "auto_assign_capital", "采集营地完工未配员时罗盘应引导一键补齐岗位")

	compass_btn.pressed.emit()
	_expect(bldg.assigned_workers > 0, "点击罗盘一键补齐岗位应实际分配工人")

	# Unlock basic_electrification and verify progressive disclosure reveals power grid
	GameState.tech_tree.get_node("basic_electrification").unlocked = true
	screen._refresh_panels()
	_expect(power_label.visible and power_bar.visible, "解锁基础电气化后电网负荷条应自动展开")

	screen.queue_free()
	await get_tree().process_frame


func _test_celestial_phenomena() -> void:
	_expect(GameState.new_game("三体天象测试宇宙"), "无法创建天象测试宇宙")
	var cap_id := int((GameState.settlement_system.candidate_views[0] as Dictionary).get("zone_id", 0))
	GameState.confirm_capital(cap_id)

	var prof0: Dictionary = GameState.celestial_phenomena.get_star_profile(0)
	_expect(str(prof0.get("name", "")).contains("羲和"), "三体主恒星应具有专属命名与设定")

	var planet_pos := Vector3.ZERO
	# Force Tri-Solar Inferno (3 close bright suns)
	var inferno_stars := [
		{"position": Vector3(95, 0, 0), "mass": 900.0, "is_planet": false},
		{"position": Vector3(-90, 30, 0), "mass": 850.0, "is_planet": false},
		{"position": Vector3(0, 95, 20), "mass": 800.0, "is_planet": false},
	]
	var step_inferno: Dictionary = GameState.celestial_phenomena.update(inferno_stars, planet_pos, 5.0)
	_expect(str(step_inferno.get("phenomenon_id", "")) == "tri_solar_inferno", "三颗近距恒星应判定为浩劫天象·三日凌空")

	# Force Eternal Night (all 3 suns very distant)
	var night_stars := [
		{"position": Vector3(1600, 0, 0), "mass": 800.0, "is_planet": false},
		{"position": Vector3(-1500, 400, 0), "mass": 800.0, "is_planet": false},
		{"position": Vector3(0, -1700, 200), "mass": 800.0, "is_planet": false},
	]
	var step_night: Dictionary = GameState.celestial_phenomena.update(night_stars, planet_pos, 10.0)
	_expect(str(step_night.get("phenomenon_id", "")) == "eternal_night", "三颗恒星远遁深空应判定为永夜寒冬")

	# Force Tri-Solar Syzygy (collinear alignment)
	var syzygy_stars := [
		{"position": Vector3(260, 0, 0), "mass": 900.0, "is_planet": false},
		{"position": Vector3(480, 2, 0), "mass": 850.0, "is_planet": false},
		{"position": Vector3(760, -2, 0), "mass": 800.0, "is_planet": false},
	]
	var step_syzygy: Dictionary = GameState.celestial_phenomena.update(syzygy_stars, planet_pos, 15.0)
	_expect(str(step_syzygy.get("phenomenon_id", "")) == "tri_solar_syzygy", "三颗恒星与行星近似共线应判定为三日连珠奇观")
	_expect(GameState.celestial_phenomena.phenomenon_history.size() >= 3, "天象编年史应记录历次天象演变")


func _test_ruins_archaeology_and_3d_visuals() -> void:
	_expect(GameState.new_game("前代遗迹考古测试宇宙"), "无法创建遗迹测试宇宙")
	var cap_id := int((GameState.settlement_system.candidate_views[0] as Dictionary).get("zone_id", 0))
	GameState.confirm_capital(cap_id)
	_expect(GameState.ruin_archaeology.ruins_by_zone.size() == 6, "星球应生成 6 处跨纪元前代三体文明遗迹")

	var neighbor_ruin_zid := -1
	var hidden_ruin_zid := -1
	for z_key in GameState.ruin_archaeology.ruins_by_zone:
		var zid := int(z_key)
		var pub: Dictionary = GameState.get_zone_ruin_view(zid)
		if str(pub.get("stage", "")) == "rumor":
			neighbor_ruin_zid = zid
		elif pub.is_empty():
			hidden_ruin_zid = zid

	_expect(neighbor_ruin_zid >= 0, "首都邻近可见区块应存在一处可远眺的前代遗迹轮廓")
	_expect(hidden_ruin_zid >= 0, "迷雾深处未探索区域的遗迹必须严格对玩家隐藏")

	var globe: Control = (load("res://scenes/game/planet_globe_view.tscn") as PackedScene).instantiate()
	get_tree().root.add_child(globe)
	await get_tree().process_frame
	globe.refresh_from_state(GameState.get_state())
	_expect(neighbor_ruin_zid in globe.get_visible_ruin_visual_zone_ids(), "3D 地球仪应为可见遗迹渲染实体纪念碑模型")
	_expect(hidden_ruin_zid not in globe.get_visible_ruin_visual_zone_ids(), "3D 地球仪不得渲染迷雾未探索区域的遗迹模型")

	# Attempt excavation before scouting -> must be rejected
	_expect(not bool(GameState.excavate_zone_ruin(neighbor_ruin_zid).get("success", false)), "未完成实地踏勘的远古轮廓不应允许隔空发掘")

	# Dispatch real 5-person ground expedition from capital to neighbor_ruin_zid and step until survey arrival!
	var exp_res: Dictionary = GameState.start_region_expedition(cap_id, neighbor_ruin_zid, 5)
	_expect(bool(exp_res.get("success", false)), "向邻近遗迹区域派遣勘探队应成功")
	GameState.paused = false
	for _step in range(30):
		GameState._advance_simulation(0.25)
		if str(GameState.get_zone_ruin_view(neighbor_ruin_zid).get("stage", "")) == "located":
			break
	var located_view: Dictionary = GameState.get_zone_ruin_view(neighbor_ruin_zid)
	_expect(str(located_view.get("stage", "")) == "located" and bool(located_view.get("can_excavate", false)), "勘探队实地踏勘抵达后遗迹应转为可发掘状态")

	var iron_before: float = float(GameState.entities.get_resource("iron"))
	var food_before: float = float(GameState.entities.get_resource("food"))
	var exc_res: Dictionary = GameState.excavate_zone_ruin(neighbor_ruin_zid)
	_expect(bool(exc_res.get("success", false)), "前代遗迹发掘应成功执行：%s" % str(exc_res.get("message", "")))
	_expect(GameState.entities.get_resource("food") < food_before, "发掘遗迹应真实消耗补给口粮")
	_expect(GameState.entities.get_resource("iron") > iron_before, "发掘遗迹应真实回收前代遗留金属")
	var archive: Dictionary = GameState.get_chronicle_archive()
	_expect((archive.get("deciphered_tablets", []) as Array).size() == 1, "破译的残碑应记入文明纪事典藏")

	globe.queue_free()
	await get_tree().process_frame


func _test_geothermal_and_satellites() -> void:
	_expect(GameState.new_game("地热与轨道卫星测试宇宙"), "无法创建轨道测试宇宙")
	var cap_id := int((GameState.settlement_system.candidate_views[0] as Dictionary).get("zone_id", 0))
	GameState.confirm_capital(cap_id)

	# Stock local & global resources cleanly
	for res_key in ["iron", "copper", "rare_mineral", "algae_fuel", "food"]:
		GameState.entities.produce_resource(res_key, 2500.0)
	GameState.regional_logistics.initialize_at_capital(cap_id, GameState.entities)

	GameState.tech_tree.get_node("geothermal_power").unlocked = true
	GameState.tech_tree.get_node("orbital_flight").unlocked = true

	var geo_build: Dictionary = GameState.execute_regional_construction("build_geothermal_plant", cap_id)
	_expect(bool(geo_build.get("success", false)), "解锁地热后应能建造地热深井电站")
	var geo_b = GameState.entities.get_building(int(geo_build.get("building_id", -1)))
	geo_b.under_construction = false
	geo_b.active = true
	GameState.assign_regional_building_workers(geo_b.id, 4)

	var pad_build: Dictionary = GameState.execute_regional_construction("build_orbital_launch_pad", cap_id)
	_expect(bool(pad_build.get("success", false)), "解锁轨道航天后应能建造轨道发射中心")
	var pad_b = GameState.entities.get_building(int(pad_build.get("building_id", -1)))
	pad_b.under_construction = false
	pad_b.active = true
	GameState.assign_regional_building_workers(pad_b.id, 6)

	GameState.paused = false
	GameState._advance_simulation(0.1)
	GameState._advance_simulation(0.1)
	_expect(float(GameState.entities.get_electricity_balance().get("generation", 0.0)) >= 20.0, "地热深井电站应持续输出电力")
	_expect(float(GameState.planet_zones.zone_heat_bonuses.get(cap_id, 0.0)) > 4.0, "运行中的地热深井电站应为所在区域提供地热供暖加成")

	var sat_res: Dictionary = GameState.launch_orbital_satellite()
	_expect(bool(sat_res.get("success", false)), "运行中的轨道发射中心应能成功发射近地遥测卫星：%s" % str(sat_res.get("message", "")))
	_expect(GameState.satellite_network.satellites.size() == 1, "发射后卫星网络应新增 1 颗在轨卫星")

	var globe: Control = (load("res://scenes/game/planet_globe_view.tscn") as PackedScene).instantiate()
	get_tree().root.add_child(globe)
	await get_tree().process_frame
	globe.refresh_from_state(GameState.get_state())
	_expect(globe.get_orbiting_satellite_visual_count() == 1, "3D 地球仪轨道层应生成对应的环绕卫星实体模型")
	globe.queue_free()
	await get_tree().process_frame


func _test_planetary_propulsion_and_victories() -> void:
	_expect(GameState.new_game("移山驭星动力学测试宇宙"), "无法创建行星推进测试宇宙")
	var cap_id := int((GameState.settlement_system.candidate_views[0] as Dictionary).get("zone_id", 0))
	GameState.confirm_capital(cap_id)

	GameState.entities.population.total = 220
	GameState.settlement_system.region_population[cap_id] = 220
	for res_key in ["iron", "copper", "rare_mineral", "algae_fuel", "food"]:
		GameState.entities.produce_resource(res_key, 15000.0)
	GameState.regional_logistics.initialize_at_capital(cap_id, GameState.entities)

	for tid in ["telescope", "observatory", "computer", "chaos_prediction", "nuclear_fusion", "orbital_flight", "planetary_propulsion", "gravitational_navigation"]:
		if GameState.tech_tree.get_node(tid) != null:
			GameState.tech_tree.get_node(tid).unlocked = true

	var reactor_res: Dictionary = GameState.execute_regional_construction("build_fusion_reactor", cap_id)
	var engine_res: Dictionary = GameState.execute_regional_construction("build_planetary_engine", cap_id)
	var torque_res: Dictionary = GameState.execute_regional_construction("build_equatorial_torque_ring", cap_id)
	var obs_res: Dictionary = GameState.execute_regional_construction("build_observatory_station", cap_id)
	_expect(bool(reactor_res.get("success", false)) and bool(engine_res.get("success", false)) and bool(torque_res.get("success", false)) and bool(obs_res.get("success", false)), "聚变堆、重聚变行星发动机与赤道扭矩站建造应全部成功")

	for b in GameState.entities.buildings:
		b.under_construction = false
		b.active = true
	GameState.auto_assign_zone_workers(cap_id)

	GameState.paused = false
	for _i in range(10):
		GameState._advance_simulation(0.2)

	# 1. Verify Planetary Spin Torque Control
	var spin_before: float = float(GameState.planet_zones.rotation_speed)
	_expect(bool(GameState.set_planetary_spin_mode("spin_up").get("success", false)), "启用行星加速自转模式应成功")
	for _i in range(10):
		GameState._advance_simulation(0.2)
	_expect(float(GameState.planet_zones.rotation_speed) > spin_before + 0.1, "赤道自转扭矩站应真实提高行星自转角速度")

	# 2. Verify RK4 Planetary Engine Orbital Steering & Trajectory Divergence
	_expect(bool(GameState.set_planetary_orbital_mode("prograde").get("success", false)), "点燃重聚变行星发动机（顺轨抬升）应成功")
	GameState._advance_simulation(0.2)
	_expect(str(GameState.scenario_manager.simulation_phase) == "CHAOTIC_NBODY", "行星发动机点火应无缝接管进入真实多体 RK4 动力学积分")
	_expect(GameState.astrodynamics.current_thrust_accel > 0.001, "运行中的行星发动机应产生真实轨道推进加速度")

	var unpowered_traj: Array = GameState.environment.predict_trajectories(60, 0.25)
	var steered_traj: Array = GameState.get_public_steered_orbit_prediction(60, 0.25, "prograde")
	_expect(not unpowered_traj.is_empty() and not steered_traj.is_empty(), "弹道轨道与受控推进轨道预测均应生成")
	var end_ballistic: Vector3 = unpowered_traj[3][-1]
	var end_steered: Vector3 = steered_traj[3][-1]
	_expect(end_ballistic.distance_to(end_steered) > 0.5, "行星发动机持续推进应使母星预测轨道与无动力弹道产生显著物理偏转（实测偏转 %.2f）" % end_ballistic.distance_to(end_steered))

	# 3. Verify 3D Thrust Plume on Globe & Flight Deck in StarmapView
	var globe: Control = (load("res://scenes/game/planet_globe_view.tscn") as PackedScene).instantiate()
	get_tree().root.add_child(globe)
	await get_tree().process_frame
	globe.refresh_from_state(GameState.get_state())
	globe._animate_surface_props(0.05)
	var eng_id := int(engine_res.get("building_id", -1))
	var eng_node: Node3D = globe._building_nodes.get(eng_id)
	var plume_node: Node3D = eng_node.get_node_or_null("Body/ThrustPlume") if eng_node != null else null
	_expect(plume_node != null and plume_node.visible, "点火变轨时 3D 地球仪上的行星发动机应喷射可见蓝白等离子光柱")
	globe.queue_free()

	var starmap: Control = (load("res://scenes/starmap/starmap_view.tscn") as PackedScene).instantiate()
	get_tree().root.size = Vector2i(1920, 1080)
	get_tree().root.add_child(starmap)
	await get_tree().process_frame
	starmap._update_trails()
	_expect(starmap._steered_planet_mesh != null and starmap._steered_planet_mesh.mesh != null, "3D 星图领航台应实时渲染受控变轨预测曲线")
	starmap.queue_free()
	await get_tree().process_frame

	# 4. Verify Grand Victory ("恒纪元永铸：驯服三体") & Endless Sandbox Continuation
	_expect(bool(GameState.set_planetary_orbital_mode("stabilize_habitable").get("success", false)), "切换恒温带锚定模式应成功")
	GameState.astrodynamics.habitable_stabilized_days = 44.9
	GameState.paused = false
	GameState._advance_simulation(0.2)
	_expect(GameState.astrodynamics.victory_achieved and GameState.astrodynamics.victory_type == "tamed_trisolaris", "满足恒温锚定天数后应触发《恒纪元永铸：驯服三体》终局丰碑")
	_expect(GameState.paused, "达成终极文明丰碑时应自动暂停以呈现庆典")
	GameState.acknowledge_victory_continue()
	_expect(GameState.astrodynamics.continue_sandbox, "确认继续无尽驭星沙盒后状态应持久化")


func _test_save_load_roundtrip() -> void:
	var expected_spin: float = float(GameState.planet_zones.rotation_speed)
	var expected_dv: float = float(GameState.astrodynamics.accumulated_delta_v)
	var expected_mode: String = str(GameState.astrodynamics.orbital_mode)
	var save_tag := "__autotest_schema12_astrodynamics__"
	_expect(SaveManager.save_game(GameState, save_tag, GameState.universe_name), "Schema v12 存档保存失败")

	var saved_path := ""
	var all_saves: Dictionary = SaveManager.scan_saves()
	for uni_key in all_saves:
		for entry in all_saves[uni_key]:
			if str(entry.save_name) == save_tag:
				saved_path = str(entry.filepath)
				break
	_expect(not saved_path.is_empty(), "扫描存档列表应能识别新建的 Schema v12 存档")

	GameState.reset()
	_expect(SaveManager.load_game(saved_path, GameState), "Schema v12 存档读取恢复失败")
	_expect(is_equal_approx(float(GameState.planet_zones.rotation_speed), expected_spin), "行星自转角速度存档往返不一致")
	_expect(is_equal_approx(float(GameState.astrodynamics.accumulated_delta_v), expected_dv), "行星累积变轨 Δv 存档往返不一致")
	_expect(str(GameState.astrodynamics.orbital_mode) == expected_mode, "行星推进模式存档往返不一致")
	_expect(GameState.astrodynamics.victory_achieved and GameState.astrodynamics.continue_sandbox, "终局丰碑与无尽沙盒标记存档往返不一致")

	_expect(SaveManager.delete_save(saved_path), "清理临时测试存档失败")


func _expect(p_condition: bool, p_message: String) -> void:
	if not p_condition:
		_failed = true
		push_error(p_message)
