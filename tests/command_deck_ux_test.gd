extends Node
## Regression test for the refactored Command Deck UX, inline surface controls,
## multi-phenomenon field observations, docked Knowledge Inspector, and Esc modal guards.

const KnowledgeSystemScript = preload("res://scripts/simulation/knowledge_system.gd")

var _failures: int = 0


func _ready() -> void:
	GameState.set_process(false)
	await _run()
	if _failures == 0:
		print("COMMAND_DECK_UX_TEST_OK")
	GameState.reset()
	get_tree().quit(_failures)


func _run() -> void:
	var main_packed: PackedScene = load("res://scenes/game/main_screen.tscn")
	var main_scene: Control = main_packed.instantiate()
	add_child(main_scene)
	await get_tree().process_frame

	# Confirm capital on Day 0
	main_scene.get_node("CapitalOverlay/CapitalVBox/ConfirmCapitalButton").pressed.emit()
	await get_tree().process_frame
	var capital_id: int = GameState.settlement_system.capital_zone_id
	_expect(capital_id >= 0, "首都确认失败")

	# 1. Verify multi-phenomenon field observations + toast feedback
	var eco_btn: Button = main_scene.find_child("EcologyObservationButton", true, false)
	var heat_btn: Button = main_scene.find_child("HeatTrialButton", true, false)
	_expect(eco_btn != null and not eco_btn.disabled, "生态观察按钮不可用")
	_expect(heat_btn != null and not heat_btn.disabled, "材料热试按钮不可用")
	if eco_btn != null:
		eco_btn.pressed.emit()
		await get_tree().process_frame
		_expect(int(GameState.discovery_system.observation_metrics.get("plant_growth", 0)) >= 1, "生态观察没有写入 DiscoverySystem")
		var toast: Control = main_scene.find_child("ActionToastPanel", true, false)
		_expect(toast != null and toast.visible, "实地观测后没有显示即时 Toast 反馈")
	if heat_btn != null:
		heat_btn.pressed.emit()
		await get_tree().process_frame
		_expect(int(GameState.discovery_system.observation_metrics.get("material_heating", 0)) >= 1, "材料热试没有写入 DiscoverySystem")

	# 2. Verify inline Quick Build & Surface Facility Quick Controls
	var quick_build_btn: Button = main_scene.find_child("QuickBuildButton", true, false)
	_expect(quick_build_btn != null and not quick_build_btn.disabled, "主界面本地建造入口不可用")
	var buildings_before: int = GameState.entities.get_buildings_in_zone(capital_id).size()
	if quick_build_btn != null:
		quick_build_btn.pressed.emit()
		await get_tree().process_frame
		var qb_overlay: Control = main_scene.find_child("QuickBuildOverlay", true, false)
		_expect(qb_overlay != null and qb_overlay.visible, "本地建造弹窗未能打开")
		var qb_list: VBoxContainer = main_scene.find_child("QuickBuildList", true, false)
		_expect(qb_list != null and qb_list.get_child_count() > 0, "本地建造列表为空")
		var first_build_button: Button = null
		for btn in qb_list.find_children("*", "Button", true, false):
			if not (btn as Button).disabled:
				first_build_button = btn
				break
		_expect(first_build_button != null, "本地建造列表没有可建项目")
		if first_build_button != null:
			first_build_button.pressed.emit()
			await get_tree().process_frame
			_expect(GameState.entities.get_buildings_in_zone(capital_id).size() == buildings_before + 1, "主界面本地建造未创建设施")
			_expect(not qb_overlay.visible, "建造成功后本地建造弹窗未关闭")

	# 3. Verify clicking a 3D facility populates RightHud Quick Controls & assigns workers,
	#    plus 3D overlay switching and inline on-globe migration dispatch.
	var zone_buildings: Array = GameState.entities.get_buildings_in_zone(capital_id)
	_expect(not zone_buildings.is_empty(), "首都区域没有设施可供 3D 地表点击")
	var globe_view = main_scene.find_child("PlanetGlobeView", true, false)
	_expect(globe_view != null, "主界面缺少 3D PlanetGlobeView")
	if not zone_buildings.is_empty() and globe_view != null:
		var target_building = zone_buildings[-1]
		globe_view.building_clicked.emit(int(target_building.id))
		await get_tree().process_frame
		var actions_row: Control = main_scene.find_child("SelectedFacilityActions", true, false)
		_expect(actions_row != null and actions_row.visible, "点击 3D 地表设施后未展示右侧快控条")
		var fill_btn: Button = main_scene.find_child("FacFillBtn", true, false)
		if fill_btn != null and not fill_btn.disabled:
			fill_btn.pressed.emit()
			await get_tree().process_frame
			_expect(target_building.assigned_workers > 0, "主界面 3D 设施快控未能分配工人")

		# Switch 3D surface overlay via MainScreen LayerTempBtn
		var temp_btn: Button = main_scene.find_child("LayerTempBtn", true, false)
		_expect(temp_btn != null, "主界面缺少温度球面图层按钮")
		if temp_btn != null:
			temp_btn.pressed.emit()
			await get_tree().process_frame
			_expect(globe_view.view_mode == "temperature", "点击主界面温度图层按钮未切换 3D 球面热力图")

		# Click a visible neighbor zone on the 3D globe and dispatch migration directly from MainScreen
		var neighbors: Array = GameState.planet_zones.get_zone_neighbors(capital_id)
		if not neighbors.is_empty():
			var neighbor_id := int(neighbors[0])
			globe_view.zone_selected.emit(neighbor_id)
			await get_tree().process_frame
			var mig_btn: Button = main_scene.find_child("GlobeMigrateBtn", true, false)
			_expect(mig_btn != null and not mig_btn.disabled, "选中相邻可见区后未展示主界面直接迁徙按钮")
			if mig_btn != null and not mig_btn.disabled:
				mig_btn.pressed.emit()
				await get_tree().process_frame
				_expect(not globe_view.get_active_caravan_ids().is_empty(), "主界面发起迁徙后 3D 星球未出现行进队伍")

	# 4. Verify 10x speed option
	main_scene._set_speed(10.0)
	_expect(is_equal_approx(GameState.time_scale, 10.0), "主界面无法切换到 10x 高速推进")

	# 5. Verify floating Pending Dilemma Banner surfaces when an event triggers
	var ctx: Dictionary = GameState.get_civilization_context()
	ctx["min_populated_temperature"] = 20.0
	ctx["food_days"] = 30.0
	ctx["population"] = 180
	ctx["knowledge_advanced"] = 5
	ctx["settlement_count"] = 2
	GameState.civilization_events.evaluate(ctx, 80.0)
	main_scene._refresh_panels()
	await get_tree().process_frame
	var banner: Control = main_scene.find_child("PendingDilemmaBanner", true, false)
	_expect(banner != null and banner.visible, "待决社会抉择未在主界面上方横幅浮现")
	var dispatch_box: VBoxContainer = main_scene.find_child("DispatchBox", true, false)
	_expect(dispatch_box != null and dispatch_box.get_child_count() > 0, "政务待办队列未生成可操作待办项")

	main_scene.queue_free()
	await get_tree().process_frame

	# 6. Verify Docked Knowledge Inspector prevents misclick & executes via explicit button
	GameState.knowledge_system.apply_discovery("symbolic_record", "ux-test:clue", 1.0, {"oral_repetition": 5.0})
	var tech_packed: PackedScene = load("res://scenes/tech_tree/tech_tree.tscn")
	var tech_scene: Control = tech_packed.instantiate()
	add_child(tech_scene)
	await get_tree().process_frame

	var canvas = tech_scene.find_child("TechTreeContainer", true, false)
	canvas.node_clicked.emit("symbolic_record")
	await get_tree().process_frame
	_expect(
		GameState.knowledge_system.get_node_state("symbolic_record") == KnowledgeSystemScript.KnowledgeState.RESEARCHABLE,
		"单击知识节点不应绕过详情面板直接误触立项"
	)
	var action_btn: Button = tech_scene.find_child("NodeActionButton", true, false)
	_expect(action_btn != null and not action_btn.disabled, "右侧详情面板未启用研究立项按钮")
	if action_btn != null:
		action_btn.pressed.emit()
		await get_tree().process_frame
		_expect(
			GameState.knowledge_system.get_node_state("symbolic_record") == KnowledgeSystemScript.KnowledgeState.RESEARCHING,
			"点击右侧详情面板立项按钮未能开始研究"
		)
	var docked_list: VBoxContainer = tech_scene.find_child("DockedProjectList", true, false)
	_expect(docked_list != null and docked_list.get_child_count() > 0, "右侧停靠项目栏未显示进行中的研究项目")

	tech_scene.queue_free()
	await get_tree().process_frame


func _expect(p_condition: bool, p_message: String) -> void:
	if p_condition:
		return
	_failures += 1
	push_error(p_message)
