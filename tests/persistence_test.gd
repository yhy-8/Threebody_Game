extends Node
## v2.0 持久化回归：schema 21 保存 → 扫描 → 加载 → 30 天确定性一致（含内温/施工/探险/软黑雾/望远镜观测/中心自动化）→ 拒绝旧版 schema 20 → 删除测试存档。

const CubeSphereMapScript = preload("res://scripts/sim/cube_sphere_map.gd")

var _failures: int = 0


func _ready() -> void:
	_run()
	if _failures == 0:
		print("PERSISTENCE_TEST_OK")
	GameState.reset()
	get_tree().quit(_failures)


func _run() -> void:
	var uni := "__persist_v2_%d" % Time.get_ticks_usec()
	_expect(GameState.new_game(uni, {}, {"seed": 4242, "skip_validation": true}), "新建测试宇宙失败")
	var start_tid: int = GameState.get_start_candidates()[0]
	_expect(GameState.found_civilization(start_tid)["ok"], "确立发源地失败")
	var base_c := CubeSphereMapScript.id_to_tile(start_tid)
	for du in range(21, 44):
		GameState.net.place_conduit_tile("mat_path", CubeSphereMapScript.tile_id(base_c.x, base_c.y + du, base_c.z + 10), "input", GameState.sim.buildings)
		GameState.net.place_conduit_tile("comm_path", CubeSphereMapScript.tile_id(base_c.x, base_c.y + du, base_c.z + 8), "input", GameState.sim.buildings)
	GameState.net.recompute_topology(GameState.sim.buildings)
	var b_farm := GameState.place_building_at_tile("farm_open", CubeSphereMapScript.tile_id(base_c.x, base_c.y + 24, base_c.z + 11))
	_expect(b_farm["ok"], "建露天农田失败")
	# 在物质中心上调整农田的中心优先度，验证 schema 22 存读档持久保留
	var hm_id := -1
	for bid_k in GameState.sim.buildings:
		if str(GameState.sim.buildings[bid_k]["type"]) == "hub_material":
			hm_id = int(bid_k)
			break
	_expect(hm_id >= 0 and GameState.set_hub_building_priority(hm_id, int(b_farm["building_id"]), 1)["ok"], "设置物质中心优先度失败")
	_expect(GameState.set_commander_dehydrated_count(2)["ok"], "指挥员脱水失败")
	GameState.advance_days(12.0)
	_expect(GameState.game_time >= 11.9, "推进 12 天失败")

	# 保存
	_expect(SaveManager.save_game(GameState, "自动测试存档v2", uni), "保存存档失败")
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
	var ref_tin: float = float(GameState.sim.buildings[int(b_farm["building_id"])].get("internal_temp_c", 0.0))

	# 读档并推进同样的 30 天
	GameState.reset()
	_expect(SaveManager.load_game(saved_path), "加载测试存档失败")
	_expect(GameState.sim.cc_dehydrated_commanders == 2, "读档后指挥员脱水数丢失")
	_expect(GameState.net.get_hub_building_priority(hm_id, int(b_farm["building_id"]), 3) == 1, "读档后网络中心优先度配置丢失")
	GameState.advance_days(30.0)
	_expect(absf(GameState.sky.live.temperature - ref_temp) < 1e-2, "读档推进后温度不一致")
	_expect(GameState.sim.get_current_alive() == ref_pop, "读档推进后人口不一致")
	_expect(GameState.sim.cc_dehydrated_commanders == ref_cmd_deh, "读档推进后指挥员状态不一致")
	_expect(GameState.sim.buildings.size() == ref_b_cnt, "读档后建筑数量不一致")
	_expect(absf(float(GameState.sim.buildings[int(b_farm["building_id"])].get("internal_temp_c", 0.0)) - ref_tin) < 0.25, "读档推进后建筑内温不一致")

	# 拒绝旧版 schema 21
	_expect(not GameState.validate_serialized_state({"schema_version": 21}), "旧版 schema 21 未被拒绝")

	# 清理测试存档（不影响用户存档）
	_expect(SaveManager.delete_save(saved_path), "删除测试存档失败")
	_expect(not FileAccess.file_exists(saved_path), "测试存档删除后仍存在")


func _expect(p_cond: bool, p_msg: String) -> void:
	if not p_cond:
		_failures += 1
		push_error(p_msg)
