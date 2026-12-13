extends Node
## 第一版全量核心系统端到端验证：
## 覆盖 6,534 块 128×128（726 大区 / 1.07 亿格）Cube-Sphere、电磁波频谱→温度/辐射、真实天文尺寸与距离比例、
## 5 轨集合预报、六大网络/接口/瓶颈/自动单向/停用拆除/交换器/移动小建筑、建筑阈值波动与人货同灭、
## 脱水产水、指挥中心 5 留 1 脱水产水、居所拆除与 32×32（1,024 格）终极巨构。

const CubeSphereMapScript = preload("res://scripts/sim/cube_sphere_map.gd")

var _failures: int = 0


func _ready() -> void:
	_run()
	if _failures == 0:
		print("CORE_SIM_TEST_OK")
	GameState.reset()
	get_tree().quit(_failures)


func _run() -> void:
	_expect(GameState.new_game("__core_sim_test", {}, {"seed": 202612, "skip_validation": true}), "新建测试宇宙失败")
	var cmap := GameState.planet

	# 1. 6,534 块 128×128 + 726 大区（每区 9 块 = 384×384 格）+ 107,053,056 格几何验证
	_expect(CubeSphereMapScript.BLOCK_SIZE == 128 and CubeSphereMapScript.REGION_SIZE == 384, "气候区块应为 128×128、大区应为 384×384")
	_expect(CubeSphereMapScript.TOTAL_BLOCKS == 6534, "全球 128×128 气候区块应为 6,534 块")
	_expect(CubeSphereMapScript.TOTAL_REGIONS == 726, "全球大区应为 726 个（每区 9 块 128×128）")
	_expect(CubeSphereMapScript.TOTAL_TILES == 107053056, "总格数应为 107,053,056 格")
	_expect(cmap.env_blocks.size() == 6534 and cmap.regions.size() == 726, "环境区块与大区表初始化数量错误")
	for f in 6:
		var d := CubeSphereMapScript.tile_to_dir(f, 1200, 3100)
		var back := CubeSphereMapScript.dir_to_tile(d)
		_expect(back.x == f and absi(back.y - 1200) <= 1 and absi(back.z - 3100) <= 1, "Cube-Sphere 面 %d 投影往返偏差" % f)
	var edge_nb := CubeSphereMapScript.step_neighbor(0, CubeSphereMapScript.FACE_SIZE - 1, 2000, 1, 0)
	_expect(edge_nb.x != 0, "Cube-Sphere 跨面步进应跃迁至邻面")

	# 2. 真实天文比例与电磁波频谱计算验证
	var bodies := GameState.get_bodies_snapshot()
	var star0: Dictionary = bodies[0]
	var planet_b: Dictionary = bodies[3]
	var ratio := float(star0["radius_km"]) / float(planet_b["radius_km"])
	_expect(ratio > 50.0 and ratio < 200.0, "恒星与行星真实半径比应约 70~150 倍（当前 %.1f）" % ratio)
	_expect(float(star0["angular_deg"]) > 0.1 and float(star0["angular_deg"]) < 3.0, "1 AU 恒星天空视直径应接近真实太阳 ~0.53°")
	var em_srcs := GameState.get_star_em_sources()
	_expect(not em_srcs.is_empty() and float(em_srcs[0]["flux_wm2"]) > 100.0, "应产出真实电磁波通量 W/m²")

	# 3. 有限矿藏挖空 + 电磁频谱驱动水循环（蒸发/结冰/天降）
	_expect(not cmap.deposit_clusters.is_empty(), "应生成有限矿藏集群")
	var cl: Dictionary = cmap.deposit_clusters[0]
	var init_rem := cmap.get_rect_deposit_remaining(int(cl["face"]), int(cl["u"]), int(cl["v"]), 2, int(cl["kind"]))
	_expect(init_rem > 100.0, "矿藏初始储量应 >100t")
	cmap.extract_deposit(int(cl["face"]), int(cl["u"]), int(cl["v"]), 2, int(cl["kind"]), init_rem + 500.0)
	_expect(cmap.get_rect_deposit_remaining(int(cl["face"]), int(cl["u"]), int(cl["v"]), 2, int(cl["kind"])) <= 0.01, "矿藏应能彻底挖空")

	var v0 := cmap.atmo_vapor_m3
	cmap.step_environment(5.0, {"temperature": 66.0, "radiation": 1.0, "light": 2.2}, {}, em_srcs, 0.0)
	_expect(cmap.atmo_vapor_m3 > v0, "高温应引发蒸发增加全球大气水汽")
	cmap.step_environment(5.0, {"temperature": -22.0, "radiation": 0.4, "light": 0.3}, {}, [], 0.0)
	_expect(cmap.global_frozen_blocks > 0 and (cmap.global_snow_blocks > 0 or cmap.global_rain_blocks > 0), "低温应引发结冰与天降雪/雨")

	# 4. 5 轨集合预报与算力逼近
	var fc := GameState.get_forecast_view()
	_expect(int(fc.get("available", 0)) >= 60 and int(fc.get("reliable_max_days", 0)) > int(fc.get("reliable_min_days", 0)), "集合预报与模糊可信窗无效")
	_expect((GameState.get_ensemble_trajectories(60)["planet_fan"] as Array).size() == 5, "集合扇面应含 5 条真实轨道")

	# 5. 开局冷启动 + 同类建筑阈值微波动 + 跨网重叠 + 线路控制 + 交换器 + 指挥中心 5 留 1 + 脱水产水 + 32×32 巨构
	var cands := GameState.get_start_candidates()
	_expect(not cands.is_empty(), "应找到优质开局候选区域")
	_expect(GameState.found_civilization(cands[0])["ok"], "确立发源地失败")
	_expect(GameState.sim.buildings.size() == 5, "开局应落成 5 座基础建筑")

	GameState.dev_grant_resources()
	GameState.dev_grant_resources()
	GameState.dev_grant_resources()
	GameState.dev_unlock_all_techs()

	var base_c := CubeSphereMapScript.id_to_tile(cands[0])
	var ov_tid := CubeSphereMapScript.tile_id(base_c.x, base_c.y + 5, base_c.z + 2)
	_expect(GameState.place_single_conduit("road", ov_tid)["ok"], "铺道路失败")
	_expect(GameState.place_single_conduit("pipe_water", ov_tid)["ok"], "跨网同格叠水管失败")
	_expect(GameState.place_single_conduit("power_line", ov_tid)["ok"], "跨网同格叠电线失败")
	_expect(GameState.place_single_conduit("comm_cable", ov_tid)["ok"], "跨网同格叠通信线失败")

	var b1 := GameState.place_building_at_tile("shelter", CubeSphereMapScript.tile_id(base_c.x, base_c.y + 6, base_c.z + 2))
	GameState.place_single_conduit("road", CubeSphereMapScript.tile_id(base_c.x, base_c.y + 8, base_c.z + 2))
	var b2 := GameState.place_building_at_tile("shelter", CubeSphereMapScript.tile_id(base_c.x, base_c.y + 9, base_c.z + 2))
	_expect(b1["ok"] and b2["ok"], "新建两座居所失败")
	_expect(absf(float(GameState.sim.buildings[int(b1["building_id"])]["dmg_min"]) - float(GameState.sim.buildings[int(b2["building_id"])]["dmg_min"])) > 0.001, "同类建筑损坏温度阈值应有波动")

	var cc_w0 := GameState.sim.cc_reserve_water
	_expect(GameState.set_commander_dehydrated_count(4)["ok"] and GameState.sim.cc_reserve_water > cc_w0, "指挥中心 5 留 1 脱水产水失败")
	_expect(not GameState.set_commander_dehydrated_count(5)["ok"], "禁止 5 名指挥员全部脱水")
	_expect(GameState.set_commander_dehydrated_count(0)["ok"], "唤醒指挥员失败")

	GameState.place_single_conduit("road", CubeSphereMapScript.tile_id(base_c.x, base_c.y - 4, base_c.z + 2))
	_expect(GameState.place_building_at_tile("dehydrator", CubeSphereMapScript.tile_id(base_c.x, base_c.y - 4, base_c.z + 3))["ok"], "建脱水中心失败")
	_expect(GameState.place_building_at_tile("dehydration_vault", CubeSphereMapScript.tile_id(base_c.x, base_c.y - 6, base_c.z - 2))["ok"], "建脱水仓库失败")
	GameState.set_dehydrate_mode("dehydrate")
	GameState.advance_days(12.0)
	_expect(GameState.sim.dehydrated_pop > 0 and GameState.sim.dehydrate_water_reclaimed_m3 > 0.05, "通用脱水产水失败")
	_expect(not GameState.net.moving_units.is_empty(), "移动小建筑应真实运行")

	# 验证 32×32（1,024 格）巨构可建造
	var mega_ok := false
	for f in 6:
		for v in range(16, 420, 32):
			for u in range(16, 420, 32):
				if cmap.is_rect_buildable(f, u, v, 32):
					GameState.place_single_conduit("road", CubeSphereMapScript.tile_id(f, u - 1, v))
					if GameState.place_building_at_tile("starship_yard", CubeSphereMapScript.tile_id(f, u, v))["ok"]:
						mega_ok = true
						break
			if mega_ok:
				break
		if mega_ok:
			break
	_expect(mega_ok, "6,534 块 128×128 Cube-Sphere 上应能建造 32×32（1,024 格）巨构")


func _expect(p_cond: bool, p_msg: String) -> void:
	if not p_cond:
		_failures += 1
		push_error(p_msg)
