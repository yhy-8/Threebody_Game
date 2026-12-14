extends Node
## v2.0 全场景加载与交互回归测试：验证 3D 英雄封面主菜单、开始菜单、设置、50km 主界面、34 资源仓储、科技树、探险与自动化 UI、望远镜星图门控与星图场景零报错运转。

const CubeSphereMapScript = preload("res://scripts/sim/cube_sphere_map.gd")

var _failures: int = 0


func _ready() -> void:
	call_deferred("_run")


func _run() -> void:
	var scene_paths := [
		"res://scenes/main_menu/initial_menu.tscn",
		"res://scenes/main_menu/start_game_menu.tscn",
		"res://scenes/main_menu/settings_screen.tscn",
		"res://scenes/game/game_menu.tscn",
	]
	for sp in scene_paths:
		var packed: PackedScene = load(sp)
		_expect(packed != null, "无法加载场景: %s" % sp)
		if packed != null:
			var inst := packed.instantiate()
			add_child(inst)
			await get_tree().process_frame
			inst.queue_free()
			await get_tree().process_frame

	_expect(GameState.new_game("__ui_test_v2", {}, {"seed": 7777, "skip_validation": true}), "新建 UI 测试宇宙失败")
	var ms_packed: PackedScene = load("res://scenes/game/main_screen.tscn")
	_expect(ms_packed != null, "无法加载 main_screen.tscn")
	var ms := ms_packed.instantiate()
	add_child(ms)
	await get_tree().process_frame
	var cands := GameState.get_start_candidates()
	_expect(GameState.found_civilization(cands[0])["ok"], "UI 测试中确立发源地失败")
	_expect(not GameState.can_open_starmap(), "无望远镜时轨道星图按钮应处于锁定态")
	GameState.advance_days(5.0)
	ms._on_building_clicked(GameState.sim.cc_id)
	ms._refresh_tech_modal()
	ms._refresh_inventory_modal()
	ms._refresh_chronicle_modal()
	# 点选网络中心验证本地自动化面板零报错
	for bid_k in GameState.sim.buildings:
		if str(GameState.sim.buildings[bid_k]["type"]) == "hub_material":
			ms._on_building_clicked(int(bid_k))
			break
	if not GameState.net.lines.is_empty():
		ms._on_line_clicked(int(GameState.net.lines.keys()[0]))
	await get_tree().process_frame
	ms.queue_free()
	await get_tree().process_frame

	var sm_packed: PackedScene = load("res://scenes/starmap/starmap_view.tscn")
	_expect(sm_packed != null, "无法加载 starmap_view.tscn")
	var sm := sm_packed.instantiate()
	add_child(sm)
	await get_tree().process_frame
	sm.queue_free()
	await get_tree().process_frame

	if _failures == 0:
		print("UI_FLOW_TEST_OK")
	GameState.reset()
	get_tree().quit(_failures)


func _expect(p_cond: bool, p_msg: String) -> void:
	if not p_cond:
		_failures += 1
		push_error(p_msg)
