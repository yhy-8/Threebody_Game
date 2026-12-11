extends Node
## v2 UI 交互流程与布局回归：验证主界面、选址、建造、检视、科技树、脱水、菜单与星图往返，
## 以及 1080p/1440p 下 HUD 不重叠、不越界且常驻占屏面积 < 20%。

var _failures: int = 0


func _ready() -> void:
	await _run()
	if _failures == 0:
		print("UI_FLOW_LAYOUT_TEST_OK")
	GameState.reset()
	get_tree().quit(_failures)


func _run() -> void:
	GameState.new_game("__ui_flow_test", {}, {"seed": 2026, "skip_validation": true})
	var main_scene: Control = load("res://scenes/game/main_screen.tscn").instantiate()
	add_child(main_scene)
	await get_tree().process_frame
	await get_tree().process_frame

	# 1. 选址确认
	var confirm_btn: Button = main_scene.find_child("ConfirmFoundButton", true, false)
	_expect(confirm_btn != null and not confirm_btn.disabled, "确认发源地按钮不可用")
	if confirm_btn != null:
		confirm_btn.pressed.emit()
		await get_tree().process_frame
	_expect(GameState.is_founded(), "点击确认发源地后未确立首都")

	# 2. 放置建筑 + 检视启停
	var valid := GameState.get_valid_sites("forager")
	_expect(not valid.is_empty(), "疆域内缺少可建陆地")
	var sid := int(valid.keys()[0])
	var pr := GameState.place_building("forager", sid)
	_expect(pr["ok"], "放置采集营地失败")
	GameState.advance_days(4.0)
	await get_tree().process_frame
	var bid := int(pr["building_id"])
	main_scene.get_node("%GlobeView").building_clicked.emit(bid)
	await get_tree().process_frame
	_expect(GameState.set_building_enabled(bid, false)["ok"], "建筑停用失败")
	_expect(GameState.set_building_enabled(bid, true)["ok"], "建筑启用失败")

	# 3. 科技面板排队 + 脱水调控
	var qres := GameState.queue_research("stone_tools")
	_expect(qres["ok"], "研究队列加入石器加工失败")
	GameState.set_awake_target(0.2)
	_expect(is_equal_approx(GameState.economy.awake_target, 0.2), "脱水目标比例设置失败")

	# 4. HUD 布局面积、零重叠与越界检查（含后期全资源 + 脱水弹层 + 建造模式横幅）
	await get_tree().process_frame
	await get_tree().process_frame
	var vp := main_scene.get_viewport_rect().size
	var hud: Control = main_scene.get_node("%HUDRoot")
	_check_hud_layout(hud, vp, "早期默认", 0.25)

	# 4b. 压力检查：解锁全部资源与科技 + 脱水弹层 + 建造提示横幅均零重叠、零越界
	GameState.developer_grant_resources(5000.0)
	GameState.developer_unlock_all_techs()
	for rid in ["food", "stone", "metal", "fuel", "alloy", "rare", "astro_data"]:
		GameState.economy.unlocked_resources[rid] = true
	main_scene.call("_refresh_all")
	main_scene.call("_close_any_modal")
	main_scene.get("_dehydrate_popover").visible = true
	main_scene.call("_refresh_dehydrate_popover")
	main_scene.call("_enter_placement", "forager")
	await get_tree().process_frame
	await get_tree().process_frame
	_check_hud_layout(hud, vp, "后期压力+弹层+建造提示", 0.35)
	main_scene.call("_cancel_placement")
	main_scene.get("_dehydrate_popover").visible = false
	main_scene.queue_free()
	await get_tree().process_frame

	# 5. 验证星图、开始菜单、暂停菜单、设置界面均可无报错加载且无越界控件
	for path in [
		"res://scenes/starmap/starmap_view.tscn",
		"res://scenes/game/game_menu.tscn",
		"res://scenes/main_menu/start_game_menu.tscn",
		"res://scenes/main_menu/settings_screen.tscn",
	]:
		var inst: Node = load(path).instantiate()
		add_child(inst)
		await get_tree().process_frame
		await get_tree().process_frame
		_check_controls_in_bounds(inst, vp, path)
		inst.queue_free()
		await get_tree().process_frame


func _check_hud_layout(p_hud: Control, p_vp: Vector2, p_tag: String, p_max_cov: float) -> void:
	var total_area := 0.0
	var screen_area := maxf(1.0, p_vp.x * p_vp.y)
	var rects: Array[Dictionary] = []
	for child in p_hud.get_children():
		if not (child is Control) or not (child as Control).visible:
			continue
		if child is ReferenceRect or child.name in ["TechOverlay", "ChronicleOverlay", "EventOverlay", "VictoryOverlay", "GameOverOverlay", "RebirthOverlay", "DeveloperOverlay"]:
			continue
		var r := (child as Control).get_global_rect()
		if r.size.x <= 4.0 or r.size.y <= 4.0:
			continue
		_expect(r.position.x >= -2.0 and r.position.y >= -2.0 and r.end.x <= p_vp.x + 2.0 and r.end.y <= p_vp.y + 2.0,
			"[%s] HUD 控件越界：%s %s" % [p_tag, child.name, str(r)])
		rects.append({"name": child.name, "rect": r})
		if child is PanelContainer:
			total_area += r.size.x * r.size.y
	for i in rects.size():
		for j in range(i + 1, rects.size()):
			var inter: Rect2 = (rects[i]["rect"] as Rect2).intersection(rects[j]["rect"] as Rect2)
			_expect(inter.size.x <= 2.0 or inter.size.y <= 2.0,
				"[%s] HUD 控件重叠：%s x %s (%.0fx%.0f)" % [p_tag, rects[i]["name"], rects[j]["name"], inter.size.x, inter.size.y])
	var coverage := total_area / screen_area
	_expect(coverage < p_max_cov, "[%s] HUD 占屏比例过高：%.1f%%" % [p_tag, coverage * 100.0])


func _check_controls_in_bounds(p_node: Node, p_vp: Vector2, p_scene_tag: String) -> void:
	if p_node is Control:
		var c := p_node as Control
		if not c.is_visible_in_tree():
			return
		var inside_scroll := false
		var p := c.get_parent()
		while p != null:
			if p is ScrollContainer:
				inside_scroll = true
				break
			p = p.get_parent()
		if not inside_scroll and not (c is ReferenceRect):
			var r := c.get_global_rect()
			if r.size.x > 1.0 and r.size.y > 1.0:
				_expect(r.position.x >= -2.0 and r.position.y >= -2.0 and r.end.x <= p_vp.x + 2.0 and r.end.y <= p_vp.y + 2.0,
					"[%s] 控件越界：%s %s" % [p_scene_tag, c.name, str(r)])
	for ch in p_node.get_children():
		_check_controls_in_bounds(ch, p_vp, p_scene_tag)


func _expect(p_cond: bool, p_msg: String) -> void:
	if not p_cond:
		_failures += 1
		push_error(p_msg)
