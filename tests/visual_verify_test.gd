extends Node
## 真实游玩闭环 + UI 零重叠数学检测 + 实机渲染截图抓取脚本：
## 抓取 4 张实机画面供人工/AI 逐帧视觉审查：
## 1) 全球 6,534 块 128×128 写实 Cube-Sphere 星球 + 分层顶栏/底栏（默认收起抽屉）
## 2) 锁定 384×384（9 块 128×128）大区微操近景 + 精细多部件建筑/自动连通 3D 路网管廊/微型载具 + 指挥中心检视 + 展开态势抽屉
## 3) 科技树模态层
## 4) 真实天文比例 3D 星系轨道视图（锁定母星 + 5 轨概率发散扇面）

const CubeSphereMapScript = preload("res://scripts/sim/cube_sphere_map.gd")
const SHOT_DIR := "/home/a/.gemini/antigravity-cli/brain/778d49db-e062-4173-bd65-a136f4e8dd4a/scratch/"

var _failures: int = 0


func _ready() -> void:
	call_deferred("_run")


func _run() -> void:
	DirAccess.make_dir_recursive_absolute(SHOT_DIR)
	_expect(GameState.new_game("视觉验收宇宙", {}, {"seed": 202612, "skip_validation": true}), "新建宇宙失败")

	var ms_packed: PackedScene = load("res://scenes/game/main_screen.tscn")
	var ms := ms_packed.instantiate()
	add_child(ms)
	await _wait_frames(4)

	# 确立发源地，铺设一片真实聚落（农田、观星台、居所、脱水设施、道路与管线）
	var cands := GameState.get_start_candidates()
	_expect(GameState.found_civilization(cands[0])["ok"], "确立发源地失败")
	GameState.dev_grant_resources()
	# 部分解锁至 T2（保留 T3 可解锁、T4~T6 待前置），便于在科技树截图中清晰呈现绿/青/灰三态依赖连线！
	for tid in ["thermometry", "basic_civil", "hydraulics", "electrification"]:
		GameState.unlock_tech(tid)
	# 为铺设热力演示也解锁调温网，其余高阶科技保持未解锁展示树状依赖
	GameState.unlock_tech("thermodynamics")
	var c := CubeSphereMapScript.id_to_tile(cands[0])
	# 铺设丁字路口与十字路口连续沥青道路 + 架空水/热双管 + 输电铁塔线 + 光纤通信廊道
	for du in range(5, 13):
		GameState.place_single_conduit("road", CubeSphereMapScript.tile_id(c.x, c.y + du, c.z + 2))
		GameState.place_single_conduit("pipe_water", CubeSphereMapScript.tile_id(c.x, c.y + du, c.z + 2))
		GameState.place_single_conduit("power_line", CubeSphereMapScript.tile_id(c.x, c.y + du, c.z + 2))
		GameState.place_single_conduit("comm_cable", CubeSphereMapScript.tile_id(c.x, c.y + du, c.z + 2))
	for dv in range(-2, 6):
		GameState.place_single_conduit("road", CubeSphereMapScript.tile_id(c.x, c.y + 8, c.z + dv))
		GameState.place_single_conduit("pipe_thermal", CubeSphereMapScript.tile_id(c.x, c.y + 8, c.z + dv))
		GameState.place_single_conduit("power_line", CubeSphereMapScript.tile_id(c.x, c.y + 8, c.z + dv))
	GameState.place_building_at_tile("farm", CubeSphereMapScript.tile_id(c.x, c.y + 6, c.z + 3))
	GameState.place_building_at_tile("observatory", CubeSphereMapScript.tile_id(c.x, c.y + 9, c.z + 3))
	GameState.place_building_at_tile("solar_array", CubeSphereMapScript.tile_id(c.x, c.y + 6, c.z - 1))
	var dehyd_res := GameState.place_building_at_tile("dehydrator", CubeSphereMapScript.tile_id(c.x, c.y + 11, c.z - 1))
	GameState.place_building_at_tile("thermal_plant", CubeSphereMapScript.tile_id(c.x, c.y + 11, c.z + 3))
	GameState.advance_days(16.0)

	# 截图 1：全球视角 + 极简 Layer 1 HUD（抽屉收起，零重叠检查）
	ms._globe.unlock_region()
	ms._globe.focus_tile(cands[0], true, 1320.0)
	ms._refresh_all()
	await _wait_frames(5)
	_check_hud_no_overlap(ms, "Shot1_Global")
	_save_shot("01_global_planet.png")

	# 截图 2：锁定 384×384 区域实景微操（平时零网格清爽地面 + 点选脱水浸泡中心验证建筑专属脱水 UI！）
	ms._lock_region_at_tile(cands[0])
	ms._globe.lock_region_at_tile(cands[0], 11.5)
	ms._toggle_drawer()
	if dehyd_res["ok"]:
		ms._on_building_clicked(int(dehyd_res["building_id"]))
	else:
		ms._on_building_clicked(GameState.sim.cc_id)
	await _wait_frames(5)
	_check_hud_no_overlap(ms, "Shot2_RegionMicro")
	_save_shot("02_region_locked_micro.png")

	# 截图 5：建造模式街区微操（仅建造时显示 1×1 精密网格！）
	ms._toggle_drawer()
	ms._on_empty_clicked()
	ms._globe.lock_region_at_tile(CubeSphereMapScript.tile_id(c.x, c.y + 6, c.z + 2), 5.4)
	ms._enter_placement("building", "shelter", 2)
	await _wait_frames(5)
	_check_hud_no_overlap(ms, "Shot5_BuildGridMicro")
	_save_shot("05_region_street_micro.png")
	ms._cancel_placement()

	# 截图 6：缺氧风格电网专业视图（F2）
	ms._set_overlay_mode("power")
	await _wait_frames(4)
	_check_hud_no_overlap(ms, "Shot6_PowerOverlay")
	_save_shot("06_overlay_power.png")

	# 截图 7：缺氧风格温度热力图视图（F4，全球视角展示 6,534 块温度光谱）
	ms._globe.unlock_region()
	ms._globe.focus_tile(cands[0], true, 1320.0)
	ms._set_overlay_mode("thermal")
	await _wait_frames(5)
	_check_hud_no_overlap(ms, "Shot7_ThermalOverlay")
	_save_shot("07_overlay_thermal.png")
	ms._set_overlay_mode("normal")

	# 截图 3：缺氧风格节点连线科技树模态层
	ms._toggle_modal(ms._tech_modal, ms._refresh_tech_modal)
	await _wait_frames(4)
	_save_shot("03_tech_overlay.png")

	ms.queue_free()
	await _wait_frames(2)

	# 截图 4：真实天文比例 3D 星系轨道视图（5 轨集合概率发散扇面）
	var sm_packed: PackedScene = load("res://scenes/starmap/starmap_view.tscn")
	var sm := sm_packed.instantiate()
	add_child(sm)
	await _wait_frames(5)
	_save_shot("04_starmap_real_scale.png")

	sm.queue_free()
	await _wait_frames(2)

	if _failures == 0:
		print("VISUAL_VERIFY_OK")
	GameState.reset()
	get_tree().quit(_failures)


func _check_hud_no_overlap(p_ms: Control, p_tag: String) -> void:
	var vp_rect := Rect2(Vector2.ZERO, get_viewport().get_visible_rect().size)
	var names := ["TopBar", "OverlayBar", "OverlayLegend", "AlertDrawerToggle", "TelemetryDrawer", "RightInspector", "PopulationCard", "BuildDock", "QuickDock"]
	var rects: Array = []
	for nm in names:
		var node := p_ms.find_child(nm, true, false)
		if node is Control and (node as Control).is_visible_in_tree():
			var r := (node as Control).get_global_rect()
			if r.size.x > 1.0 and r.size.y > 1.0:
				rects.append({"name": nm, "rect": r})
				var inside := r.position.x >= -1.0 and r.position.y >= -1.0 \
					and r.end.x <= vp_rect.end.x + 1.0 and r.end.y <= vp_rect.end.y + 1.0
				_expect(inside, "[%s] UI %s 超出视口边界: %s vs %s" % [p_tag, nm, str(r), str(vp_rect)])
	for i in rects.size():
		for j in range(i + 1, rects.size()):
			var a: Dictionary = rects[i]
			var b: Dictionary = rects[j]
			var inter: Rect2 = (a["rect"] as Rect2).intersection(b["rect"] as Rect2)
			var area := inter.size.x * inter.size.y
			_expect(area < 4.0, "[%s] UI 重叠检测失败: %s 与 %s 重叠面积 %.1f (%s vs %s)" % [
				p_tag, str(a["name"]), str(b["name"]), area, str(a["rect"]), str(b["rect"])
			])


func _save_shot(p_filename: String) -> void:
	var img := get_viewport().get_texture().get_image()
	if img == null:
		_expect(false, "无法抓取视口截图: %s" % p_filename)
		return
	var err := img.save_png(SHOT_DIR + p_filename)
	_expect(err == OK, "保存 PNG 失败: %s" % p_filename)
	print("SAVED_SHOT ", p_filename, " ", img.get_width(), "x", img.get_height())


func _wait_frames(p_n: int) -> void:
	for _i in p_n:
		await get_tree().process_frame


func _expect(p_cond: bool, p_msg: String) -> void:
	if not p_cond:
		_failures += 1
		push_error(p_msg)
