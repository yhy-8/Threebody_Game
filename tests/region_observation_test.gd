extends Node
## 3D PlanetGlobeView celestial coordinates, shared 3-star snapshot, GPU surface overlays,
## fog-of-war boundaries, 3D ray picking, 3D building meshes, 3D geodesic migration caravans,
## and observed_zone_id strict persistence tests.

const EntityScript = preload("res://scripts/simulation/entity_manager.gd")

var _failures: int = 0


func _ready() -> void:
	GameState.set_process(false)
	GameState.reset()
	GameState.set_developer_mode(true)
	_expect(GameState.new_game("3D星球观测测试"), "测试宇宙创建失败")
	var capital_id := int(GameState.settlement_system.candidate_views[0].get("zone_id", -1))
	_expect(GameState.confirm_capital(capital_id).get("success", false), "测试首都确认失败")
	GameState.paused = true

	var packed: PackedScene = load("res://scenes/game/planet_globe_view.tscn")
	var view = packed.instantiate()
	view.set_anchors_preset(Control.PRESET_TOP_LEFT)
	view.custom_minimum_size = Vector2(1280.0, 720.0)
	view.size = Vector2(1280.0, 720.0)
	add_child(view)
	await get_tree().process_frame
	await get_tree().process_frame

	# 1. Celestial altitude/azimuth varies across zones & backlit zone is below horizon
	var snapshot := GameState.get_state()
	view.set_observed_zone(0)
	view.refresh_from_state(snapshot)
	var first: Dictionary = view.get_body_altitude_azimuth(0)
	view.set_observed_zone(1)
	view.refresh_from_state(snapshot)
	var second: Dictionary = view.get_body_altitude_azimuth(0)
	_expect(not first.is_empty() and not second.is_empty(), "3D星球视图未生成恒星地平坐标")
	_expect(
		absf(float(first.get("altitude", 0.0)) - float(second.get("altitude", 0.0))) > 0.0001
		or absf(float(first.get("azimuth", 0.0)) - float(second.get("azimuth", 0.0))) > 0.0001,
		"不同经纬度区域得到相同的恒星高度与方位",
	)

	var back_zone := _find_backlit_zone(snapshot, 0)
	_expect(back_zone >= 0, "未找到背光区域")
	if back_zone >= 0:
		view.set_observed_zone(back_zone)
		view.refresh_from_state(snapshot)
		var back_observation: Dictionary = view.get_body_altitude_azimuth(0)
		_expect(not back_observation.get("above_horizon", true), "背光区域恒星未落到地平线以下")

	# 2. Shared 3-star render snapshot consistency & planet rotation alignment
	var source_snapshot: Array = view.get_render_source_snapshot()
	var stars: Array = snapshot.get("environment", {}).get("stars", [])
	_expect(source_snapshot.size() == 3, "3D星球视图没有使用完整的三颗恒星快照")
	if not source_snapshot.is_empty() and not stars.is_empty():
		_expect(source_snapshot[0]["position"] == stars[0]["position"], "3D星球视图与星图的天体位置来源不一致")
		_expect(source_snapshot[0]["color"] == stars[0]["color"], "3D星球视图与星图的恒星颜色来源不一致")
		_expect(source_snapshot[0]["collision_state"] == snapshot.get("game_over", false), "3D星球视图碰撞状态未取自全局快照")

	GameState.planet_zones.rotation_angle = 45.0
	view.refresh_from_state(GameState.get_state())
	var planet_root: Node3D = view.get_node("ViewportContainer/SubViewport/World3D/PlanetRoot")
	_expect(
		is_equal_approx(planet_root.rotation.y, -deg_to_rad(45.0)),
		"3D行星自转方向与 PlanetZoneManager 经度定义不一致",
	)

	# 3. 3D spherical camera focus & analytical ray-sphere zone picking
	view.focus_on_zone(capital_id, true, 26.0)
	await get_tree().process_frame
	var picked_center: int = view.pick_zone_from_screen_point(view.size * 0.5)
	_expect(picked_center == capital_id, "聚焦首都后屏幕中心 3D 射线拾取未命中首都区块（期望 %d，实际 %d）" % [capital_id, picked_center])

	# 4. 3D spherical surface overlays & fog-of-war masking
	GameState.set_developer_mode(false)
	view.refresh_from_state(GameState.get_state())
	for mode_id in ["natural", "temperature", "radiation", "light", "population", "shelter_gap", "food"]:
		view.set_view_mode(mode_id)
		_expect(view.view_mode == mode_id, "球面图层无法切换到 %s" % mode_id)
	var unknown_zone := _find_unknown_zone()
	_expect(unknown_zone >= 0, "未找到未知迷雾测试区域")
	if unknown_zone >= 0:
		var z = GameState.planet_zones.get_zone(unknown_zone)
		var meta_pixel: Color = view._zone_meta_image.get_pixel(z.lon_index, z.lat_index)
		_expect(meta_pixel.r < 0.05, "未知区域在 3D 球面数据纹理中未保持迷雾状态")
	var cap_zone = GameState.planet_zones.get_zone(capital_id)
	var cap_meta: Color = view._zone_meta_image.get_pixel(cap_zone.lon_index, cap_zone.lat_index)
	_expect(cap_meta.r > 0.95, "首都区域在 3D 球面数据纹理中未标记为实时可见")

	# 5. 3D building meshes sync incrementally on the planet surface
	var building = EntityScript.GameBuilding.new(9001, "测试观测站", "observatory_station", capital_id)
	GameState.entities.add_building(building)
	GameState.planet_zones.add_building_to_zone(capital_id, building.id)
	view.refresh_from_state(GameState.get_state())
	_expect(9001 in view.get_building_visual_ids(), "3D行星表面未按实体增量创建建筑模型")
	_expect(9001 in view.get_zone_building_visual_ids(capital_id), "区域3D建筑索引未包含新建观测站")
	view.set_selected_building(9001)
	var bnode: Node3D = view.get_node("ViewportContainer/SubViewport/World3D/PlanetRoot/BuildingRoot3D/Building_9001")
	_expect(bnode != null and bnode.get_node("SelectionRing").visible, "选中 3D 建筑后未亮起高亮选框环")

	# 6. 3D geodesic migration / expedition caravan visualization
	var neighbor_ids: Array = GameState.planet_zones.get_zone_neighbors(capital_id)
	_expect(not neighbor_ids.is_empty(), "首都缺少相邻区域用于迁徙可视化测试")
	if not neighbor_ids.is_empty():
		var target_zone := int(neighbor_ids[0])
		var mig_res: Dictionary = GameState.start_region_migration(capital_id, target_zone, 5, {"food": 2.0})
		_expect(mig_res.get("success", false), "无法发起 3D 迁徙测试行动：%s" % str(mig_res.get("message", "")))
		if mig_res.get("success", false):
			var op_id := str(mig_res.get("operation_id", ""))
			view.refresh_from_state(GameState.get_state())
			_expect(op_id in view.get_active_caravan_ids(), "发起迁徙后 3D 星球表面未生成行进队伍模型")
			var op_node: Node3D = view._caravan_nodes[op_id]
			var pos_start := op_node.position
			GameState.region_movement_system.operations[op_id]["segment_progress_days"] = 1.0
			view.refresh_from_state(GameState.get_state())
			_expect(op_node.position.distance_to(pos_start) > 0.25, "迁徙推进后 3D 队伍未沿球面大圆插值移动")
			GameState.cancel_region_operation(op_id)
			view.refresh_from_state(GameState.get_state())
			_expect(op_id not in view.get_active_caravan_ids(), "行动结束后 3D 队伍模型未清理")

	# 7. Strict observed_zone_id save/load round-trip
	GameState.set_developer_mode(true)
	_expect(GameState.set_observed_zone(17), "无法设置合法观察区域")
	var saved := GameState.to_dict()
	_expect(saved.get("observed_zone_id", -1) == 17, "观察区域未写入存档")
	_expect(GameState.from_dict(saved) and GameState.observed_zone_id == 17, "观察区域存档往返失败")
	var obsolete := saved.duplicate(true)
	obsolete["schema_version"] = GameState.SAVE_SCHEMA_VERSION - 1
	_expect(not GameState.from_dict(obsolete), "旧 schema 存档没有被拒绝")
	_expect(GameState.observed_zone_id == 17, "拒绝旧 schema 时覆盖了当前观察区域")
	var incomplete := saved.duplicate(true)
	incomplete.erase("regional_logistics")
	_expect(not GameState.from_dict(incomplete), "缺少当前区域字段的存档没有被拒绝")
	_expect(GameState.observed_zone_id == 17, "拒绝不完整存档时覆盖了当前状态")

	view.queue_free()
	GameState.reset()
	GameState.set_developer_mode(false)
	if _failures == 0:
		print("REGION_OBSERVATION_TEST_OK")
	get_tree().quit(_failures)


func _find_backlit_zone(p_snapshot: Dictionary, p_star_index: int) -> int:
	var stars: Array = p_snapshot.get("environment", {}).get("stars", [])
	if p_star_index < 0 or p_star_index >= stars.size():
		return -1
	var planet_position := Vector3.ZERO
	for star: Dictionary in stars:
		if star.get("is_planet", false):
			planet_position = _to_vector(star.get("position", {}))
			break
	var star_direction := (_to_vector(stars[p_star_index].get("position", {})) - planet_position).normalized()
	var best_zone := -1
	var best_dot := 1.0
	for zone_id in range(GameState.planet_zones.zones.size()):
		var dot_value: float = GameState.planet_zones.get_zone_normal(zone_id).dot(star_direction)
		if dot_value < best_dot:
			best_dot = dot_value
			best_zone = zone_id
	return best_zone if best_dot < 0.0 else -1


func _find_unknown_zone() -> int:
	for summary in GameState.get_public_zone_summaries():
		var z: Dictionary = summary
		if not bool(z.get("known", false)) and not bool(z.get("terrain_known", false)):
			return int(z.get("id", -1))
	return -1


func _to_vector(p_value: Dictionary) -> Vector3:
	return Vector3(p_value.get("x", 0.0), p_value.get("y", 0.0), p_value.get("z", 0.0))


func _expect(p_condition: bool, p_message: String) -> void:
	if p_condition:
		return
	_failures += 1
	push_error(p_message)
