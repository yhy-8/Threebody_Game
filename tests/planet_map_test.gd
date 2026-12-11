extends Node
## v2 星球地图回归：确定性、海陆比例、资源点最低数量、起点候选、贴图一致性、疆域与最近点查找。

const PlanetMapScript = preload("res://scripts/sim/planet_map.gd")

var _failures: int = 0


func _ready() -> void:
	_test_determinism_and_terrain()
	_test_deposits_across_seeds()
	_test_start_candidates_and_territory()
	_test_nearest_site_and_albedo()
	if _failures == 0:
		print("PLANET_MAP_TEST_OK")
	get_tree().quit(_failures)


func _test_determinism_and_terrain() -> void:
	var a = PlanetMapScript.new()
	var b = PlanetMapScript.new()
	var c = PlanetMapScript.new()
	a.generate(12345)
	b.generate(12345)
	c.generate(54321)
	_expect(a.get_site_count() == PlanetMapScript.SITE_COUNT, "建筑位数量错误")
	_expect(a.get_map_hash() == b.get_map_hash(), "同一种子地图哈希不一致")
	_expect(a.get_map_hash() != c.get_map_hash(), "不同种子地图哈希相同")

	var land_count := 0
	for index in a.get_site_count():
		if a.is_land(index):
			land_count += 1
	var land_ratio := float(land_count) / float(a.get_site_count())
	_expect(land_ratio >= 0.30 and land_ratio <= 0.65, "陆地比例异常：%.2f" % land_ratio)


func _test_deposits_across_seeds() -> void:
	var m = PlanetMapScript.new()
	for s in range(1, 21):
		m.generate(s * 97 + 13)
		_expect(m.count_deposits("metal") >= 12, "种子 %d 金属矿不足" % s)
		_expect(m.count_deposits("fertile") >= 12, "种子 %d 沃土不足" % s)
		_expect(m.count_deposits("fuel") >= 8, "种子 %d 化石燃料不足" % s)
		_expect(m.count_deposits("rare") >= 5, "种子 %d 稀有元素不足" % s)
		_expect(m.count_deposits("geothermal") >= 3, "种子 %d 地热不足" % s)
		_expect(m.count_deposits("algae") >= 10, "种子 %d 藻海不足" % s)
		_expect(m.get_ruin_sites().size() >= 4, "种子 %d 前代遗迹不足" % s)
		var candidates: Array[int] = m.get_start_candidates(3)
		_expect(not candidates.is_empty(), "种子 %d 缺少起点候选" % s)
		for cid in candidates:
			_expect(m.is_land(cid), "种子 %d 候选起点 %d 不在陆地" % [s, cid])
		# v3 梯度分布保底：起点 28° 内必有第 1 幕遗迹，58° 内必有稀有元素
		var origin := m.get_site_dir(candidates[0])
		var min_ruin_deg := 999.0
		for rsid in m.get_ruin_sites():
			min_ruin_deg = minf(min_ruin_deg, rad_to_deg(acos(clampf(origin.dot(m.get_site_dir(rsid)), -1.0, 1.0))))
		_expect(min_ruin_deg <= 30.0, "种子 %d 起点内圈缺少第 1 幕遗迹（最近 %.1f°）" % [s, min_ruin_deg])
		var min_rare_deg := 999.0
		for sid in m.get_site_count():
			if m.get_deposit(sid) == "rare":
				min_rare_deg = minf(min_rare_deg, rad_to_deg(acos(clampf(origin.dot(m.get_site_dir(sid)), -1.0, 1.0))))
		_expect(min_rare_deg <= 60.0, "种子 %d 中圈缺少稀有元素矿（最近 %.1f°）" % [s, min_rare_deg])


func _test_start_candidates_and_territory() -> void:
	var m = PlanetMapScript.new()
	m.generate(2026)
	var candidates: Array[int] = m.get_start_candidates(3)
	_expect(candidates.size() >= 1, "候选起点为空")
	var start_site: int = candidates[0]
	var ver_before: int = m.get_territory_version()
	m.update_territory([{"site": start_site, "radius_deg": 30.0}], 10.0, 0)
	_expect(m.get_territory_version() == ver_before + 1, "疆域版本未递增")
	_expect(m.is_in_territory(start_site), "首都所在位置不在疆域内")
	_expect(m.is_visible(start_site), "首都所在位置不可见")

	var in_count := 0
	var vis_count := 0
	for index in m.get_site_count():
		if m.is_in_territory(index):
			in_count += 1
		if m.is_visible(index):
			vis_count += 1
	_expect(in_count > 10 and vis_count > in_count, "疆域与可见范围关系异常：%d / %d" % [in_count, vis_count])

	m.update_territory([{"site": start_site, "radius_deg": 30.0}], 10.0, 3)
	var all_visible := true
	for index in m.get_site_count():
		if not m.is_visible(index):
			all_visible = false
			break
	_expect(all_visible, "3 颗卫星应探明全球资源点")


func _test_nearest_site_and_albedo() -> void:
	var m = PlanetMapScript.new()
	m.generate(777)
	var rng := RandomNumberGenerator.new()
	rng.seed = 42
	for _i in 60:
		var dir := Vector3(rng.randf_range(-1.0, 1.0), rng.randf_range(-1.0, 1.0), rng.randf_range(-1.0, 1.0)).normalized()
		var fast_id: int = m.find_nearest_site(dir)
		var brute_id := 0
		var best_dot := -2.0
		for idx in m.get_site_count():
			var d: float = m.get_site_dir(idx).dot(dir)
			if d > best_dot:
				best_dot = d
				brute_id = idx
		_expect(fast_id == brute_id, "find_nearest_site 与暴力结果不符：%d vs %d" % [fast_id, brute_id])

	var img: Image = m.generate_albedo_image(256, 128)
	_expect(img.get_width() == 256 and img.get_height() == 128, "反照率贴图尺寸错误")
	var matched := 0
	for idx in m.get_site_count():
		var ll: Vector2 = m.lat_lon_deg(idx)
		var px := clampi(int(((ll.y + 180.0) / 360.0) * 256.0), 0, 255)
		var py := clampi(int(((90.0 - ll.x) / 180.0) * 128.0), 0, 127)
		var col: Color = img.get_pixel(px, py)
		var terrain: String = m.get_terrain(idx)
		var is_blue := col.b > col.r + 0.05 and col.b > col.g * 0.9
		if terrain in ["deep_sea", "shallow_sea"]:
			if is_blue:
				matched += 1
		else:
			if not is_blue or terrain == "ice":
				matched += 1
	var ratio := float(matched) / float(m.get_site_count())
	_expect(ratio >= 0.94, "反照率贴图海陆与建筑位地形一致率偏低：%.2f" % ratio)


func _expect(p_condition: bool, p_message: String) -> void:
	if not p_condition:
		_failures += 1
		push_error(p_message)
