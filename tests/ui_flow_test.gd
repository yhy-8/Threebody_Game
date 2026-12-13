extends Node
## 第一版全场景加载与交互回归测试：验证主菜单、开始菜单、设置、Cube-Sphere 主界面、区域锁定微操、3D 真实天文比例星图与暂停菜单零报错运转。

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

	# 测试主游戏界面与星图完整流程
	_expect(GameState.new_game("__ui_test", {}, {"seed": 7777, "skip_validation": true}), "新建 UI 测试宇宙失败")
	var ms_packed: PackedScene = load("res://scenes/game/main_screen.tscn")
	_expect(ms_packed != null, "无法加载 main_screen.tscn")
	var ms := ms_packed.instantiate()
	add_child(ms)
	await get_tree().process_frame
	# 确立发源地、推进时间、打开科技与编年史弹窗、选中指挥中心与线路
	var cands := GameState.get_start_candidates()
	_expect(GameState.found_civilization(cands[0])["ok"], "UI 测试中确立发源地失败")
	GameState.advance_days(5.0)
	ms._on_building_clicked(GameState.sim.cc_id)
	ms._refresh_tech_modal()
	ms._refresh_chronicle_modal()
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
