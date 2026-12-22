extends Node
## Core Design v3 存档持久化完整往返验证（Schema 23 · res://saves/ · SHA-256 校验 · 拒绝旧版 schema 22）

const TEST_UNIVERSE := "__v3_persist_test__"
var _failed: int = 0


func _assert(p_cond: bool, p_msg: String) -> void:
	if not p_cond:
		_failed += 1
		push_error("[PERSIST FAIL] " + p_msg)
		print("[PERSIST FAIL] " + p_msg)


func _ready() -> void:
	print("=== v3 Persistence Round-Trip Verification (Schema 23) ===")
	SaveManager.delete_universe(TEST_UNIVERSE)

	GameState.new_game(TEST_UNIVERSE, 20261222, "standard", true)
	var cands := GameState.get_start_candidates(3)
	GameState.found_civilization(cands[0], "持久化测试纪")
	var cap_rid := GameState.reg_mgr.capital_region_id
	var cap := GameState.reg_mgr.get_capital()
	var c := CubeSphereMap.id_to_tile(int(cap["center_tid"]))
	GameState.lay_infra_path(CubeSphereMap.tile_id(c.x, c.y + 10, c.z + 9), CubeSphereMap.tile_id(c.x, c.y + 24, c.z + 9), "road_path", false)
	GameState.place_building_at_tile("quarry", CubeSphereMap.tile_id(c.x, c.y + 24, c.z - 22))
	GameState.advance_days(4.0)

	# 1. 保存
	var saved_ok := SaveManager.save_game(GameState, "snap_v23", TEST_UNIVERSE)
	_assert(saved_ok, "Save schema 23 succeeded")

	# 2. 扫描
	var scanned: Dictionary = SaveManager.scan_saves()
	_assert(scanned.has(TEST_UNIVERSE) and (scanned[TEST_UNIVERSE] as Array).size() == 1, "Save scanner discovered schema 23 save")
	var fp: String = (scanned[TEST_UNIVERSE][0]).filepath

	# 3. 基准推演 10 天记录确定性结果
	var day_at_save := GameState.get_current_day()
	GameState.advance_days(10.0)
	var ref_pop := GameState.sim.get_total_alive_pop()
	var ref_food := snappedf(float(GameState.sim.get_total_resources()["food"]), 0.1)
	var ref_bld_cnt := GameState.sim.buildings.size()

	# 4. 读取并重新推演 10 天验证完全确定性一致
	GameState.reset()
	var loaded_ok := SaveManager.load_game(fp)
	_assert(loaded_ok, "Load schema 23 succeeded")
	_assert(absf(GameState.get_current_day() - day_at_save) < 0.01, "Loaded day matches saved day")
	GameState.advance_days(10.0)
	_assert(GameState.sim.get_total_alive_pop() == ref_pop, "Deterministic alive pop matches after reload (%d vs %d)" % [GameState.sim.get_total_alive_pop(), ref_pop])
	_assert(absf(float(GameState.sim.get_total_resources()["food"]) - ref_food) < 0.2, "Deterministic food matches after reload")
	_assert(GameState.sim.buildings.size() == ref_bld_cnt, "Building count matches after reload")

	# 5. 验证拒绝旧版 schema 22
	var bad_state := GameState.to_dict()
	bad_state["schema_version"] = 22
	_assert(not GameState.validate_serialized_state(bad_state), "Rejected legacy schema_version 22")

	# 6. 清理测试存档（不触碰任何用户存档）
	_assert(SaveManager.delete_save(fp), "Deleted temporary test save cleanly")
	SaveManager.delete_universe(TEST_UNIVERSE)

	print("=== PERSISTENCE RESULT: failed=%d ===" % _failed)
	get_tree().quit(0 if _failed == 0 else 1)
