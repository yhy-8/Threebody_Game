extends Node
## 第一版持久化回归：schema 20 保存 → 扫描 → 加载 → 推演一致性验证 → 拒绝旧版 schema → 删除测试存档（不触碰用户存档）。

const CubeSphereMapScript = preload("res://scripts/sim/cube_sphere_map.gd")

var _failures: int = 0


func _ready() -> void:
	_run()
	if _failures == 0:
		print("PERSISTENCE_TEST_OK")
	GameState.reset()
	get_tree().quit(_failures)


func _run() -> void:
	var uni := "__persist_test_%d" % Time.get_ticks_usec()
	_expect(GameState.new_game(uni, {}, {"seed": 4242, "skip_validation": true}), "新建测试宇宙失败")
	var start_tid: int = GameState.get_start_candidates()[0]
	_expect(GameState.found_civilization(start_tid)["ok"], "确立发源地失败")
	var base_c := CubeSphereMapScript.id_to_tile(start_tid)
	GameState.place_single_conduit("road", CubeSphereMapScript.tile_id(base_c.x, base_c.y + 5, base_c.z + 2))
	_expect(GameState.place_building_at_tile("farm", CubeSphereMapScript.tile_id(base_c.x, base_c.y + 6, base_c.z + 2))["ok"], "建农田失败")
	_expect(GameState.set_commander_dehydrated_count(2)["ok"], "指挥员脱水失败")
	GameState.advance_days(15.0)
	_expect(GameState.game_time >= 14.9, "推进 15 天失败")

	# 保存
	_expect(SaveManager.save_game(GameState, "自动测试存档", uni), "保存存档失败")
	var saved_path := SaveManager.get_current_save_path()
	_expect(not saved_path.is_empty() and FileAccess.file_exists(saved_path), "存档文件不存在")

	# 扫描
	var scanned := SaveManager.scan_saves()
	_expect(scanned.has(uni) and (scanned[uni] as Array).size() >= 1, "扫描未发现测试存档")

	# 记录继续推进 30 天的参照结果
	GameState.advance_days(30.0)
	var ref_temp: float = GameState.sky.live.temperature
	var ref_pop: int = GameState.sim.get_current_alive()
	var ref_cmd_deh: int = GameState.sim.cc_dehydrated_commanders
	var ref_b_cnt: int = GameState.sim.buildings.size()

	# 读档并推进同样的 30 天
	GameState.reset()
	_expect(SaveManager.load_game(saved_path), "加载测试存档失败")
	_expect(GameState.sim.cc_dehydrated_commanders == 2, "读档后指挥员脱水数丢失")
	GameState.advance_days(30.0)
	_expect(absf(GameState.sky.live.temperature - ref_temp) < 1e-2, "读档推进后温度不一致")
	_expect(GameState.sim.get_current_alive() == ref_pop, "读档推进后人口不一致")
	_expect(GameState.sim.cc_dehydrated_commanders == ref_cmd_deh, "读档推进后指挥员状态不一致")
	_expect(GameState.sim.buildings.size() == ref_b_cnt, "读档后建筑数量不一致")

	# 拒绝旧版 schema 15
	_expect(not GameState.validate_serialized_state({"schema_version": 15}), "旧版 schema 15 未被拒绝")

	# 清理测试存档（不影响用户存档）
	_expect(SaveManager.delete_save(saved_path), "删除测试存档失败")
	_expect(not FileAccess.file_exists(saved_path), "测试存档删除后仍存在")


func _expect(p_cond: bool, p_msg: String) -> void:
	if not p_cond:
		_failures += 1
		push_error(p_msg)
