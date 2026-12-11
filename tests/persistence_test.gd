extends Node
## v4 持久化回归：schema 15 保存 → 扫描 → 加载 → 删除往返（不触碰用户存档），且读档后推进 100 天与原局一致。

var _failures: int = 0


func _ready() -> void:
	_run()
	if _failures == 0:
		print("PERSISTENCE_TEST_OK")
	GameState.reset()
	get_tree().quit(_failures)


func _run() -> void:
	var uni := "__v2_persist_test_%d" % Time.get_ticks_usec()
	_expect(GameState.new_game(uni, {}, {"seed": 4242, "skip_validation": true}), "新建测试宇宙失败")
	var start_site: int = GameState.get_start_candidates()[0]
	_expect(GameState.found_civilization(start_site)["ok"], "确立发源地失败")
	var valid := GameState.get_valid_sites("forager")
	_expect(not valid.is_empty(), "没有可放置采集营地的位置")
	GameState.place_building("forager", int(valid.keys()[0]))
	GameState.set_mirror_mode("shade")
	GameState.advance_days(25.0)
	_expect(GameState.game_time >= 24.9, "推进 25 天失败")

	# 保存
	_expect(SaveManager.save_game(GameState, "自动测试存档", uni), "保存存档失败")
	var saved_path := SaveManager.get_current_save_path()
	_expect(not saved_path.is_empty() and FileAccess.file_exists(saved_path), "存档文件不存在")

	# 扫描能找到该宇宙
	var scanned := SaveManager.scan_saves()
	_expect(scanned.has(uni) and (scanned[uni] as Array).size() >= 1, "扫描未发现测试存档")

	# 记录继续推进 100 天的参照结果
	GameState.advance_days(100.0)
	var ref_temp: float = GameState.sky.live.temperature
	var ref_food: float = float(GameState.economy.resources["food"])
	var ref_pop: float = GameState.economy.get_total_population()

	# 读档并推进同样的 100 天
	GameState.reset()
	_expect(SaveManager.load_game(saved_path), "加载测试存档失败")
	GameState.advance_days(100.0)
	_expect(absf(GameState.sky.live.temperature - ref_temp) < 1e-3, "读档推进后温度不一致：%.4f vs %.4f" % [GameState.sky.live.temperature, ref_temp])
	_expect(absf(float(GameState.economy.resources["food"]) - ref_food) < 0.05, "读档推进后食物不一致")
	_expect(absf(GameState.economy.get_total_population() - ref_pop) < 0.05, "读档推进后人口不一致")
	_expect(GameState.economy.mirror_mode == "shade", "读档后轨道镜模式丢失")

	# 拒绝旧版 schema
	_expect(not GameState.validate_serialized_state({"schema_version": 14}), "旧版 schema 14 未被拒绝")

	# 清理测试存档（不影响用户存档）
	_expect(SaveManager.delete_save(saved_path), "删除测试存档失败")
	_expect(not FileAccess.file_exists(saved_path), "测试存档删除后仍存在")


func _expect(p_cond: bool, p_msg: String) -> void:
	if not p_cond:
		_failures += 1
		push_error(p_msg)
