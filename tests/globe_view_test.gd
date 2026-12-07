extends Node
## v2 3D 星球视图回归：初始化、天空/气候/疆域同步、建筑 3D 实例化、建造预览与精确射线拾取。

const PlanetMapScript = preload("res://scripts/sim/planet_map.gd")
const SkyModelScript = preload("res://scripts/sim/sky_model.gd")

var _failures: int = 0


func _ready() -> void:
	await _run()
	if _failures == 0:
		print("GLOBE_VIEW_TEST_OK")
	get_tree().quit(_failures)


func _run() -> void:
	var globe: Control = load("res://scenes/game/globe_view.tscn").instantiate()
	globe.set_anchors_preset(Control.PRESET_TOP_LEFT)
	globe.size = Vector2(1280, 720)
	add_child(globe)
	await get_tree().process_frame

	var map = PlanetMapScript.new()
	map.generate(2026)
	var start_candidates: Array[int] = map.get_start_candidates(3)
	var capital: int = start_candidates[0]
	map.update_territory([{"site": capital, "radius_deg": 30.0}], 10.0, 0)

	var sky = SkyModelScript.new()
	sky.configure(2026, 0, 6000.0)

	globe.setup(map)
	globe.refresh_territory([{"site": capital, "radius_deg": 30.0}], 10.0, 0)
	globe.set_sky(sky.get_bodies_snapshot(), SkyModelScript.PLANET_INDEX, 20.0)
	globe.set_climate(sky.get_climate())
	globe.focus_site(capital, true, 24.0)

	var buildings: Array = [
		{"id": 1, "type": "tribal_camp", "site": capital, "state": "active", "progress": 1.0, "durability": 1.0},
		{"id": 2, "type": "planetary_engine", "site": map.neighbors[capital][0], "state": "active", "progress": 1.0, "durability": 1.0},
	]
	globe.set_buildings(buildings)
	globe.set_engine_firing(true)
	globe.set_satellites(3)
	await get_tree().process_frame

	var b_root: Node3D = globe.get_node("%BuildingsRoot")
	_expect(b_root.get_child_count() == 2, "建筑 3D 节点数量错误：%d" % b_root.get_child_count())

	# Test analytic picking of focused capital site (center of viewport)
	var picked: int = globe.pick_site_at_screen(globe.size * 0.5)
	_expect(picked == capital, "中心射线拾取未命中聚焦首都：%d vs %d" % [picked, capital])

	# Placement mode
	var valid: Dictionary = {}
	for sid in map.get_site_count():
		if map.is_in_territory(sid) and map.is_land(sid):
			valid[sid] = true
	globe.set_placement_mode("farm", valid)
	await get_tree().process_frame
	globe.clear_placement_mode()
	await get_tree().process_frame

	# Removing building removes 3D node
	globe.set_buildings([buildings[0]])
	await get_tree().process_frame
	_expect(b_root.get_child_count() == 1, "建筑移除后 3D 节点未同步删除")


func _expect(p_condition: bool, p_message: String) -> void:
	if not p_condition:
		_failures += 1
		push_error(p_message)
