extends Node
## Core Design v3 Vulkan 实机视觉回归测试：
## 1. 在 1920×1080 与 1280×720 双分辨率下进行严格 HUD 边界越界与零重叠数学检测；
## 2. 抓取 10 张全周期实机 PNG 截图供人工/AI 逐张目视审验！

var _shot_dir: String = "/tmp/threebody_verify_shots"
var _failed: int = 0


func _assert(p_cond: bool, p_msg: String) -> void:
	if not p_cond:
		_failed += 1
		push_error("[VISUAL FAIL] " + p_msg)
		print("[VISUAL FAIL] " + p_msg)


func _ready() -> void:
	var env_dir := OS.get_environment("THREEBODY_SHOT_DIR")
	if not env_dir.is_empty():
		_shot_dir = env_dir
	DirAccess.make_dir_recursive_absolute(_shot_dir)
	DisplayServer.window_set_size(Vector2i(1920, 1080))
	await _wait_frames(4)

	# 01 主封面 3D 英雄背景
	await _snap_scene("res://scenes/main_menu/initial_menu.tscn", "01_cover_title.png")
	# 02 开始菜单
	await _snap_scene("res://scenes/main_menu/start_game_menu.tscn", "02_start_menu.png")

	# 构建丰富的 v3 多区域 + 复合道路 + 望远镜 + 干线实机场景
	GameState.new_game("VisualV3", 20261222, "standard", true)
	var cands := GameState.get_start_candidates(3)
	GameState.found_civilization(cands[0], "视觉验审纪")
	GameState.set_developer_mode(true)
	GameState.sim.instant_build_mode = true
	var cap_rid := GameState.reg_mgr.capital_region_id
	var cap := GameState.reg_mgr.get_capital()
	var c := CubeSphereMap.id_to_tile(int(cap["center_tid"]))
	GameState.dev_grant_resources(cap_rid, 800.0)
	for tid in ["l1a_survey_metallurgy", "l1b_hydraulics_roads", "l1c_glass_optics", "l2a_power_telegraph", "l2b_chem_hvac", "l2c_thermal_cooling", "l2d_electronics_rad"]:
		GameState.sim.unlock_tech_direct(tid, 1.0)
	# 铺设硬化复合道路（内嵌水+电+热）与标志性建筑群（严格沿南北主干道零重叠排布）
	for z_off in [-9, 8]:
		var ts := CubeSphereMap.tile_id(c.x, c.y - 44, c.z + z_off)
		var te := CubeSphereMap.tile_id(c.x, c.y + 48, c.z + z_off)
		GameState.lay_infra_path(ts, te, "road_paved", false)
		GameState.lay_infra_path(ts, te, "power_line", true)
		GameState.lay_infra_path(ts, te, "pipe_water", true)
		GameState.lay_infra_path(ts, te, "pipe_thermal", true)
	var t_tel := GameState.place_building_at_tile("telescope_basic", CubeSphereMap.tile_id(c.x, c.y + 24, c.z + 9))
	GameState.place_building_at_tile("temp_station", CubeSphereMap.tile_id(c.x, c.y + 1, c.z + 9))
	GameState.place_building_at_tile("power_solar", CubeSphereMap.tile_id(c.x, c.y + 24, c.z - 21))
	GameState.place_building_at_tile("power_pole", CubeSphereMap.tile_id(c.x, c.y + 21, c.z - 12))
	GameState.place_building_at_tile("dehydrator_mech", CubeSphereMap.tile_id(c.x, c.y - 32, c.z + 9))
	GameState.place_building_at_tile("vault_insulated", CubeSphereMap.tile_id(c.x, c.y - 44, c.z + 9))
	GameState.place_building_at_tile("lab_assembler", CubeSphereMap.tile_id(c.x, c.y - 34, c.z - 21))
	# 建立第二区域干线用于星球视图展示
	var nb_blk := GameState.planet.blk_neighbors[int(cap["center_block_id"]) * 4]
	GameState.planet.mark_block_explored(nb_blk, 2.0)
	GameState.plan_new_region(cap_rid, CubeSphereMap.block_center_tid(nb_blk), "北岭矿区", 1, "trunk_highway")
	GameState.advance_days(2.5)

	var main_inst: Control = (load("res://scenes/game/main_screen.tscn") as PackedScene).instantiate()
	get_tree().root.add_child(main_inst)
	await _wait_frames(8)

	# 验证 1920×1080 零重叠
	_check_hud_layout(main_inst, "1920x1080")

	# 03 区域微观基地视图 + 复合道路 + 区域概览面板
	await _save_shot("03_region_micro_view.png")

	# 04 星球宏观双层视图 + 区域信标 + 干线走廊 + 软迷雾
	main_inst._toggle_planet_region_view()
	await _wait_frames(8)
	await _save_shot("04_planet_trunks_view.png")

	# 回到区域视图抓取 F4 温热图 & F7 耐受余量图层
	main_inst._toggle_planet_region_view()
	await _wait_frames(6)
	main_inst._set_overlay("thermal")
	await _wait_frames(4)
	await _save_shot("05_overlay_f4_thermal.png")

	main_inst._set_overlay("margin")
	main_inst._region_tab = 2 # 模式预案 + 离线推演
	main_inst._last_dry_run_result = GameState.run_offline_plan_simulation(cap_rid)
	main_inst._rebuild_right_inspector()
	await _wait_frames(4)
	await _save_shot("06_overlay_f7_margin_and_plan.png")

	# 07 建筑检视器（7因子效率 + 模块升级）
	main_inst._set_overlay("normal")
	if bool(t_tel["ok"]):
		main_inst._on_building_clicked(int(t_tel["bid"]))
	await _wait_frames(4)
	await _save_shot("07_building_inspector_modules.png")

	# 08 区域温度预报扇形图与 30 天危险日历 (P)
	main_inst._open_forecast_modal(cap_rid)
	await _wait_frames(5)
	await _save_shot("08_forecast_fan_chart.png")

	# 09 15 节点无环实证科技树 (T)
	main_inst._toggle_modal(main_inst._tech_modal)
	await _wait_frames(5)
	await _save_shot("09_tech_tree_v3.png")
	main_inst._close_any_open_modal()

	# 切换 1280×720 再次执行 HUD 零重叠数学校验！
	DisplayServer.window_set_size(Vector2i(1280, 720))
	await _wait_frames(6)
	_check_hud_layout(main_inst, "1280x720")

	main_inst.queue_free()
	await _wait_frames(3)

	# 10 实测 8 轨集合预报 3D 星图
	DisplayServer.window_set_size(Vector2i(1920, 1080))
	await _wait_frames(4)
	await _snap_scene("res://scenes/starmap/starmap_view.tscn", "10_starmap_8track.png")

	print("=== VISUAL VERIFY RESULT: failed=%d ===" % _failed)
	get_tree().quit(0 if _failed == 0 else 1)


func _snap_scene(p_path: String, p_name: String) -> void:
	var inst: Node = (load(p_path) as PackedScene).instantiate()
	get_tree().root.add_child(inst)
	await _wait_frames(8)
	await _save_shot(p_name)
	inst.queue_free()
	await _wait_frames(3)


func _save_shot(p_name: String) -> void:
	var img := get_viewport().get_texture().get_image()
	var fp := _shot_dir.path_join(p_name)
	var err := img.save_png(fp)
	_assert(err == OK, "Saved screenshot %s (err=%d)" % [fp, err])


func _check_hud_layout(p_main: Node, p_tag: String) -> void:
	var vp := get_viewport().get_visible_rect()
	var nodes := [
		p_main.get_node_or_null("HUDRoot/RootLayout/TopBar"),
		p_main.get_node_or_null("HUDRoot/RootLayout/MiddleWorkspace/CenterCol/OverlayBar"),
		p_main.get_node_or_null("HUDRoot/RootLayout/MiddleWorkspace/RightInspector"),
		p_main.get_node_or_null("HUDRoot/RootLayout/BottomDock"),
	]
	var rects: Array[Rect2] = []
	var names: Array[String] = []
	for n in nodes:
		if n is Control and (n as Control).is_visible_in_tree():
			var r := (n as Control).get_global_rect()
			_assert(r.position.x >= -1.0 and r.position.y >= -1.0 and r.end.x <= vp.size.x + 2.0 and r.end.y <= vp.size.y + 2.0,
				"[%s] HUD node %s within viewport bounds (rect=%s vp=%s)" % [p_tag, n.name, str(r), str(vp.size)])
			rects.append(r)
			names.append(n.name)
	for i in rects.size():
		for j in range(i + 1, rects.size()):
			var inter := rects[i].intersection(rects[j])
			var area := inter.size.x * inter.size.y if (inter.size.x > 0.0 and inter.size.y > 0.0) else 0.0
			_assert(area < 4.0, "[%s] HUD zero-overlap between %s and %s (overlap=%.1f px²)" % [p_tag, names[i], names[j], area])


func _wait_frames(p_n: int) -> void:
	for _i in p_n:
		await get_tree().process_frame
