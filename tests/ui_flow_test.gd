extends Node
## Core Design v3 全场景与主界面 UI 交互流无头回归测试

var _failed: int = 0


func _assert(p_cond: bool, p_msg: String) -> void:
	if not p_cond:
		_failed += 1
		push_error("[UI FLOW FAIL] " + p_msg)
		print("[UI FLOW FAIL] " + p_msg)


func _ready() -> void:
	await get_tree().process_frame
	print("=== v3 UI Flow Verification ===")
	await _test_scene("res://scenes/main_menu/initial_menu.tscn")
	await _test_scene("res://scenes/main_menu/start_game_menu.tscn")
	await _test_scene("res://scenes/main_menu/settings_screen.tscn")

	GameState.new_game("UIFlowV3", 20260909, "standard", true)
	var cands := GameState.get_start_candidates(3)
	GameState.found_civilization(cands[0], "界面测试纪")
	GameState.set_developer_mode(true)
	GameState.dev_grant_resources(-1, 300.0)
	GameState.sim.unlock_tech_direct("l1c_glass_optics", 1.0)
	var cap := GameState.reg_mgr.get_capital()
	var c := CubeSphereMap.id_to_tile(int(cap["center_tid"]))
	GameState.sim.instant_build_mode = true
	GameState.place_building_at_tile("telescope_basic", CubeSphereMap.tile_id(c.x, c.y + 28, c.z + 18))
	GameState.advance_days(1.2)

	var main_inst: Control = (load("res://scenes/game/main_screen.tscn") as PackedScene).instantiate()
	get_tree().root.add_child(main_inst)
	await get_tree().process_frame
	await get_tree().process_frame
	_assert(main_inst.has_node("HUDRoot/RootLayout/TopBar"), "MainScreen TopBar exists")
	_assert(main_inst.has_node("HUDRoot/RootLayout/BottomDock"), "MainScreen BottomDock exists")
	# 切换 5 个区域标签页、F1–F7 图层、打开预报扇形图、科技树与仓储弹窗
	for tab_i in 5:
		main_inst._region_tab = tab_i
		main_inst._rebuild_right_inspector()
	for ov in ["logistics", "power", "water", "thermal", "radiation", "comm", "margin", "normal"]:
		main_inst._set_overlay(ov)
	main_inst._open_forecast_modal()
	await get_tree().process_frame
	main_inst._toggle_modal(main_inst._tech_modal)
	await get_tree().process_frame
	main_inst._toggle_modal(main_inst._inv_modal)
	await get_tree().process_frame
	main_inst._close_any_open_modal()
	main_inst.queue_free()
	await get_tree().process_frame

	await _test_scene("res://scenes/game/game_menu.tscn")
	await _test_scene("res://scenes/starmap/starmap_view.tscn")

	print("=== UI FLOW RESULT: failed=%d ===" % _failed)
	get_tree().quit(0 if _failed == 0 else 1)


func _test_scene(p_path: String) -> void:
	var ps := load(p_path) as PackedScene
	_assert(ps != null, "Loaded scene: " + p_path)
	if ps == null:
		return
	var inst := ps.instantiate()
	get_tree().root.add_child(inst)
	await get_tree().process_frame
	await get_tree().process_frame
	inst.queue_free()
	await get_tree().process_frame
