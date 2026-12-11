class_name PlanetMap
extends RefCounted
## 球面建筑位、地形、资源点、遗迹与疆域。地形与反照率贴图同源于同一个噪声函数。
## 坐标约定：单位球，+Y 为北极（自转轴）；经度 0 指向 +X，东经向 -Z（右手系，自北极俯视逆时针）。

const SITE_COUNT := 640
const MAP_VERSION := 2
const TERRAIN_NAMES: Dictionary = {
	"deep_sea": "深海", "shallow_sea": "浅海", "plains": "平原",
	"hills": "丘陵", "mountains": "山地", "ice": "冰原",
}
const DEPOSIT_NAMES: Dictionary = {
	"": "无", "algae": "藻海", "fertile": "沃土", "metal": "金属矿",
	"fuel": "化石燃料", "rare": "稀有元素", "geothermal": "地热",
}
const DEPOSIT_TYPES: Array[String] = ["algae", "fertile", "metal", "fuel", "rare", "geothermal"]
const LEVEL_DEEP := -0.05
const LEVEL_SHALLOW := 0.02
const LEVEL_HILLS := 0.22
const LEVEL_MOUNTAINS := 0.38
const ICE_LATITUDE := 68.0

var map_seed: int = 0
var site_dirs := PackedVector3Array()
var site_terrain := PackedStringArray()
var site_deposit := PackedStringArray()
var site_height := PackedFloat32Array()
var site_in_territory := PackedByteArray()
var site_visible := PackedByteArray()
var ruin_sites: Array[int] = []
var dynamic_ruin_sites: Array[int] = []
var neighbors: Array = []

var _noise := FastNoiseLite.new()
var _detail := FastNoiseLite.new()
var _albedo_cache: Image
var _territory_version: int = 0
var _buckets: Dictionary = {}


func generate(p_seed: int) -> void:
	map_seed = p_seed
	_setup_noise(p_seed)
	_albedo_cache = null
	site_dirs = PackedVector3Array()
	site_terrain = PackedStringArray()
	site_deposit = PackedStringArray()
	site_height = PackedFloat32Array()
	var golden := PI * (3.0 - sqrt(5.0))
	for index in SITE_COUNT:
		var y := 1.0 - (float(index) + 0.5) / float(SITE_COUNT) * 2.0
		var radius := sqrt(maxf(0.0, 1.0 - y * y))
		var theta := golden * float(index)
		var dir := Vector3(cos(theta) * radius, y, -sin(theta) * radius).normalized()
		site_dirs.append(dir)
		var height := height_at(dir)
		site_height.append(height)
		site_terrain.append(terrain_for(dir, height))
		site_deposit.append("")
	_build_buckets()
	_build_neighbors()
	_place_deposits()
	dynamic_ruin_sites = []
	site_in_territory = PackedByteArray()
	site_in_territory.resize(SITE_COUNT)
	site_visible = PackedByteArray()
	site_visible.resize(SITE_COUNT)
	_territory_version += 1


func _setup_noise(p_seed: int) -> void:
	_noise.seed = p_seed
	_noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	_noise.frequency = 1.15
	_noise.fractal_type = FastNoiseLite.FRACTAL_FBM
	_noise.fractal_octaves = 4
	_noise.fractal_gain = 0.5
	_detail.seed = p_seed + 7919
	_detail.noise_type = FastNoiseLite.TYPE_SIMPLEX
	_detail.frequency = 4.0


## 地表高度，范围约 [-0.8, 0.8]。
func height_at(p_dir: Vector3) -> float:
	var d := p_dir * 1.6
	return _noise.get_noise_3d(d.x, d.y, d.z) + 0.04


func terrain_for(p_dir: Vector3, p_height: float) -> String:
	if p_height < LEVEL_DEEP:
		return "deep_sea"
	if p_height < LEVEL_SHALLOW:
		return "shallow_sea"
	if absf(rad_to_deg(asin(clampf(p_dir.y, -1.0, 1.0)))) > ICE_LATITUDE:
		return "ice"
	if p_height >= LEVEL_MOUNTAINS:
		return "mountains"
	if p_height >= LEVEL_HILLS:
		return "hills"
	return "plains"


# ── 查询 ────────────────────────────────────────────

func get_site_count() -> int:
	return site_dirs.size()


func get_site_dir(p_id: int) -> Vector3:
	return site_dirs[p_id]


func get_terrain(p_id: int) -> String:
	return site_terrain[p_id]


func get_deposit(p_id: int) -> String:
	return site_deposit[p_id]


func is_land(p_id: int) -> bool:
	return site_terrain[p_id] in ["plains", "hills", "mountains", "ice"]


func is_shallow(p_id: int) -> bool:
	return site_terrain[p_id] == "shallow_sea"


func has_ruin(p_id: int) -> bool:
	return (p_id in ruin_sites) or (p_id in dynamic_ruin_sites)


func is_cycle_ruin(p_id: int) -> bool:
	return p_id in dynamic_ruin_sites


func add_cycle_ruin(p_id: int) -> void:
	if p_id >= 0 and p_id < site_dirs.size() and not has_ruin(p_id):
		dynamic_ruin_sites.append(p_id)


func set_cycle_ruins(p_sites: Array) -> void:
	dynamic_ruin_sites.clear()
	for sid in p_sites:
		var idx := int(sid)
		if idx >= 0 and idx < site_dirs.size() and not (idx in ruin_sites) and not (idx in dynamic_ruin_sites):
			dynamic_ruin_sites.append(idx)


func get_ruin_sites() -> Array[int]:
	var all := ruin_sites.duplicate()
	for sid in dynamic_ruin_sites:
		if not (sid in all):
			all.append(sid)
	return all


func lat_lon_deg(p_id: int) -> Vector2:
	return dir_to_lat_lon(site_dirs[p_id])


static func dir_to_lat_lon(p_dir: Vector3) -> Vector2:
	var lat := rad_to_deg(asin(clampf(p_dir.y, -1.0, 1.0)))
	var lon := rad_to_deg(atan2(-p_dir.z, p_dir.x))
	return Vector2(lat, lon)


static func lat_lon_to_dir(p_lat_deg: float, p_lon_deg: float) -> Vector3:
	var lat := deg_to_rad(p_lat_deg)
	var lon := deg_to_rad(p_lon_deg)
	return Vector3(cos(lat) * cos(lon), sin(lat), -cos(lat) * sin(lon))


func _build_buckets() -> void:
	_buckets.clear()
	for index in site_dirs.size():
		var key := _bucket_key(site_dirs[index])
		if not _buckets.has(key):
			_buckets[key] = []
		(_buckets[key] as Array).append(index)


func _bucket_key(p_dir: Vector3) -> Vector2i:
	var ll := dir_to_lat_lon(p_dir)
	return Vector2i(int(floor((ll.x + 90.0) / 15.0)), int(floor((ll.y + 180.0) / 15.0)))


func find_nearest_site(p_dir: Vector3) -> int:
	var dir := p_dir.normalized()
	var key := _bucket_key(dir)
	var best := -1
	var best_dot := -2.0
	for dy in range(-1, 2):
		var row := key.x + dy
		if row < 0 or row > 12:
			continue
		var span := 1 if absi(row - 6) < 4 else 24
		for dx in range(-span, span + 1):
			var cell := Vector2i(row, posmod(key.y + dx, 24))
			for index in _buckets.get(cell, []):
				var dot: float = site_dirs[index].dot(dir)
				if dot > best_dot:
					best_dot = dot
					best = index
	if best < 0:
		for index in site_dirs.size():
			var dot := site_dirs[index].dot(dir)
			if dot > best_dot:
				best_dot = dot
				best = index
	return best


func sites_within_deg(p_dir: Vector3, p_angle_deg: float) -> Array[int]:
	var result: Array[int] = []
	var threshold := cos(deg_to_rad(p_angle_deg))
	var dir := p_dir.normalized()
	for index in site_dirs.size():
		if site_dirs[index].dot(dir) >= threshold:
			result.append(index)
	return result


func _build_neighbors() -> void:
	neighbors = []
	var threshold := cos(deg_to_rad(11.5))
	for index in site_dirs.size():
		var list: Array[int] = []
		for other in site_dirs.size():
			if other != index and site_dirs[index].dot(site_dirs[other]) >= threshold:
				list.append(other)
		neighbors.append(list)


# ── 资源点 ──────────────────────────────────────────

func _place_deposits() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = hash([map_seed, "deposits_v1"])
	ruin_sites = []
	var shallow: Array[int] = []
	var coastal_plains: Array[int] = []
	var plains: Array[int] = []
	var highlands: Array[int] = []
	var mountains: Array[int] = []
	var land: Array[int] = []
	for index in site_dirs.size():
		var terrain := site_terrain[index]
		if terrain == "shallow_sea":
			shallow.append(index)
		if terrain == "plains":
			plains.append(index)
			if _touches(index, "shallow_sea") or _touches(index, "deep_sea"):
				coastal_plains.append(index)
		if terrain in ["hills", "mountains"]:
			highlands.append(index)
		if terrain == "mountains":
			mountains.append(index)
		if terrain in ["plains", "hills", "mountains"]:
			land.append(index)
	# 藻海：约 45% 的浅海位
	for index in shallow:
		if rng.randf() < 0.45:
			site_deposit[index] = "algae"
	_place_clusters(rng, "fertile", coastal_plains if coastal_plains.size() >= 6 else plains, 6, 3, 5, ["plains"])
	_place_clusters(rng, "metal", highlands if highlands.size() >= 6 else land, 6, 3, 5, ["hills", "mountains"])
	var fuel_pool: Array[int] = plains.duplicate()
	fuel_pool.append_array(shallow)
	_place_clusters(rng, "fuel", fuel_pool, 5, 2, 4, ["plains", "shallow_sea"])
	_place_clusters(rng, "rare", mountains if mountains.size() >= 3 else highlands, 3, 2, 3, ["mountains", "hills"])
	_place_clusters(rng, "geothermal", mountains if mountains.size() >= 3 else highlands, 3, 1, 1, ["mountains", "hills"])
	_ensure_minimum("metal", 12, highlands, land, rng)
	_ensure_minimum("fertile", 12, coastal_plains, plains, rng)
	_ensure_minimum("fuel", 8, plains, land, rng)
	_ensure_minimum("rare", 5, mountains, highlands, rng)
	_ensure_minimum("geothermal", 3, mountains, highlands, rng)
	_ensure_minimum("algae", 20, shallow, shallow, rng)
	var ruin_pool := land.duplicate()
	_shuffle(ruin_pool, rng)
	for index in ruin_pool:
		if ruin_sites.size() >= 6:
			break
		var far := true
		for other in ruin_sites:
			if site_dirs[index].dot(site_dirs[other]) > cos(deg_to_rad(25.0)):
				far = false
				break
		if far:
			ruin_sites.append(index)
	_ensure_graduated_rings(rng)


## 保障起点周边呈梯度分布：内圈(≤28°)必含金属与第1幕遗迹，中圈(30°~58°)必含燃料、地热、稀有元素与中阶遗迹。
func _ensure_graduated_rings(p_rng: RandomNumberGenerator) -> void:
	var anchors := get_start_candidates(3)
	if anchors.is_empty():
		return
	var origin_id := anchors[0]
	var origin := site_dirs[origin_id]
	var inner_land: Array[int] = []
	var mid_land: Array[int] = []
	var mid_high: Array[int] = []
	for idx in site_dirs.size():
		if idx == origin_id or not is_land(idx):
			continue
		var deg := rad_to_deg(acos(clampf(origin.dot(site_dirs[idx]), -1.0, 1.0)))
		if deg >= 10.0 and deg <= 28.0:
			inner_land.append(idx)
		elif deg > 28.0 and deg <= 58.0:
			mid_land.append(idx)
			if site_terrain[idx] in ["hills", "mountains"]:
				mid_high.append(idx)
	_shuffle(inner_land, p_rng)
	_shuffle(mid_land, p_rng)
	_shuffle(mid_high, p_rng)

	# 1. 内圈金属矿保底
	var has_inner_metal := false
	for idx in inner_land:
		if site_deposit[idx] == "metal":
			has_inner_metal = true
			break
	if not has_inner_metal:
		for idx in inner_land:
			if site_deposit[idx] == "":
				site_deposit[idx] = "metal"
				break

	# 2. 中圈保底：化石燃料 ≥1、地热 ≥1、稀有元素 ≥2
	_ensure_ring_deposit("fuel", 1, origin, 58.0, mid_land, mid_land)
	_ensure_ring_deposit("geothermal", 1, origin, 58.0, mid_high, mid_land)
	_ensure_ring_deposit("rare", 2, origin, 58.0, mid_high, mid_land)

	# 3. 补齐矿脉后重新获取最终主推荐起点，确保其内圈(≤28°)必含第 1 幕遗迹、中圈(≤58°)必含稀有元素与中阶遗迹
	var final_anchors := get_start_candidates(3)
	if not final_anchors.is_empty():
		origin_id = final_anchors[0]
		origin = site_dirs[origin_id]
		inner_land.clear()
		mid_land.clear()
		mid_high.clear()
		for idx in site_dirs.size():
			if idx == origin_id or not is_land(idx):
				continue
			var deg := rad_to_deg(acos(clampf(origin.dot(site_dirs[idx]), -1.0, 1.0)))
			if deg >= 10.0 and deg <= 28.0:
				inner_land.append(idx)
			elif deg > 28.0 and deg <= 58.0:
				mid_land.append(idx)
				if site_terrain[idx] in ["hills", "mountains"]:
					mid_high.append(idx)
		_shuffle(inner_land, p_rng)
		_shuffle(mid_land, p_rng)
		_shuffle(mid_high, p_rng)
		_ensure_ring_deposit("rare", 2, origin, 58.0, mid_high, mid_land)

	var has_inner_ruin := false
	for sid in ruin_sites:
		var deg := rad_to_deg(acos(clampf(origin.dot(site_dirs[sid]), -1.0, 1.0)))
		if deg <= 28.0:
			has_inner_ruin = true
			break
	if not has_inner_ruin and not inner_land.is_empty():
		var pick := inner_land[0]
		for idx in inner_land:
			if site_deposit[idx] == "":
				pick = idx
				break
		if ruin_sites.size() >= 6:
			ruin_sites[ruin_sites.size() - 1] = pick
		else:
			ruin_sites.append(pick)

	# 4. 中圈遗迹保底 ≥1
	var has_mid_ruin := false
	for sid in ruin_sites:
		var deg := rad_to_deg(acos(clampf(origin.dot(site_dirs[sid]), -1.0, 1.0)))
		if deg > 28.0 and deg <= 58.0:
			has_mid_ruin = true
			break
	if not has_mid_ruin and not mid_land.is_empty():
		for idx in mid_land:
			if not (idx in ruin_sites):
				if ruin_sites.size() >= 6:
					# 替换距离最远的那座遗迹
					var far_i := 0
					var far_d := -1.0
					for ri in ruin_sites.size():
						var d := rad_to_deg(acos(clampf(origin.dot(site_dirs[ruin_sites[ri]]), -1.0, 1.0)))
						if d > far_d:
							far_d = d
							far_i = ri
					ruin_sites[far_i] = idx
				else:
					ruin_sites.append(idx)
				break


func _ensure_ring_deposit(p_type: String, p_min_count: int, p_origin: Vector3, p_max_deg: float,
		p_pref: Array[int], p_fallback: Array[int]) -> void:
	var cur := 0
	var cos_lim := cos(deg_to_rad(p_max_deg))
	for idx in site_dirs.size():
		if site_deposit[idx] == p_type and site_dirs[idx].dot(p_origin) >= cos_lim:
			cur += 1
	for pool in [p_pref, p_fallback]:
		for idx in pool:
			if cur >= p_min_count:
				return
			if site_deposit[idx] == "":
				site_deposit[idx] = p_type
				cur += 1


func _touches(p_id: int, p_terrain: String) -> bool:
	for other in neighbors[p_id]:
		if site_terrain[other] == p_terrain:
			return true
	return false


func _place_clusters(p_rng: RandomNumberGenerator, p_type: String, p_pool: Array[int], p_clusters: int,
		p_min_size: int, p_max_size: int, p_terrains: Array) -> void:
	var pool := p_pool.duplicate()
	_shuffle(pool, p_rng)
	var placed_seeds: Array[int] = []
	for seed_site in pool:
		if placed_seeds.size() >= p_clusters:
			break
		if site_deposit[seed_site] != "":
			continue
		var far := true
		for other in placed_seeds:
			if site_dirs[seed_site].dot(site_dirs[other]) > cos(deg_to_rad(30.0)):
				far = false
				break
		if not far:
			continue
		placed_seeds.append(seed_site)
		site_deposit[seed_site] = p_type
		var target := p_rng.randi_range(p_min_size, p_max_size) - 1
		var candidates: Array = (neighbors[seed_site] as Array).duplicate()
		_shuffle(candidates, p_rng)
		for other in candidates:
			if target <= 0:
				break
			if site_deposit[other] == "" and site_terrain[other] in p_terrains:
				site_deposit[other] = p_type
				target -= 1


func _ensure_minimum(p_type: String, p_count: int, p_preferred: Array[int], p_fallback: Array[int], p_rng: RandomNumberGenerator) -> void:
	var current := count_deposits(p_type)
	for pool in [p_preferred, p_fallback]:
		var shuffled: Array = (pool as Array).duplicate()
		_shuffle(shuffled, p_rng)
		for index in shuffled:
			if current >= p_count:
				return
			if site_deposit[index] == "":
				site_deposit[index] = p_type
				current += 1


func count_deposits(p_type: String) -> int:
	var count := 0
	for value in site_deposit:
		if value == p_type:
			count += 1
	return count


static func _shuffle(p_array: Array, p_rng: RandomNumberGenerator) -> void:
	for index in range(p_array.size() - 1, 0, -1):
		var other := p_rng.randi_range(0, index)
		var temp = p_array[index]
		p_array[index] = p_array[other]
		p_array[other] = temp


# ── 起点与描述 ──────────────────────────────────────

func get_start_candidates(p_count: int = 3) -> Array[int]:
	for relax in 4:
		var scored: Array = []
		for index in site_dirs.size():
			if not site_terrain[index] in ["plains", "hills"]:
				continue
			if absf(lat_lon_deg(index).x) > 45.0 + relax * 8.0:
				continue
			var counts := _deposit_counts(site_dirs[index], 20.0, false)
			var wide := _deposit_counts(site_dirs[index], 35.0, false)
			var shallow := 0
			for other in sites_within_deg(site_dirs[index], 20.0):
				if site_terrain[other] == "shallow_sea":
					shallow += 1
			var ok := true
			if relax < 3:
				ok = int(counts["fertile"]) >= (1 if relax < 2 else 0) and shallow >= (2 if relax < 1 else 1) and int(wide["metal"]) >= (1 if relax < 2 else 0)
			if ok:
				var score := float(counts["fertile"]) * 2.0 + float(shallow) * 0.6 + float(wide["metal"]) + float(counts["algae"]) * 0.5
				scored.append([score, index])
		scored.sort_custom(func(a, b): return a[0] > b[0])
		var picked: Array[int] = []
		for entry in scored:
			var index: int = entry[1]
			var far := true
			for other in picked:
				if site_dirs[index].dot(site_dirs[other]) > cos(deg_to_rad(40.0)):
					far = false
					break
			if far:
				picked.append(index)
			if picked.size() >= p_count:
				return picked
		if picked.size() >= mini(p_count, 1) and relax >= 2:
			return picked
	var fallback: Array[int] = []
	for index in site_dirs.size():
		if is_land(index):
			fallback.append(index)
			if fallback.size() >= p_count:
				break
	return fallback


func _deposit_counts(p_dir: Vector3, p_angle: float, p_visible_only: bool) -> Dictionary:
	var counts := {}
	for deposit in DEPOSIT_TYPES:
		counts[deposit] = 0
	counts["ruin"] = 0
	for index in sites_within_deg(p_dir, p_angle):
		if p_visible_only and site_visible[index] == 0:
			continue
		var deposit := site_deposit[index]
		if deposit != "":
			counts[deposit] = int(counts[deposit]) + 1
		if index in ruin_sites:
			counts["ruin"] = int(counts["ruin"]) + 1
	return counts


func describe_site(p_id: int) -> Dictionary:
	var ll := lat_lon_deg(p_id)
	return {
		"site": p_id,
		"terrain": site_terrain[p_id],
		"terrain_name": TERRAIN_NAMES[site_terrain[p_id]],
		"deposit": site_deposit[p_id],
		"deposit_name": DEPOSIT_NAMES[site_deposit[p_id]],
		"ruin": has_ruin(p_id),
		"lat": ll.x,
		"lon": ll.y,
		"in_territory": is_in_territory(p_id),
		"visible": is_visible(p_id),
		"nearby_counts": _deposit_counts(site_dirs[p_id], 30.0, false),
		"visible_counts": _deposit_counts(site_dirs[p_id], 30.0, true),
	}


# ── 疆域 ────────────────────────────────────────────

## p_settlements: [{"site": int, "radius_deg": float}]；p_revealed_bands: 卫星揭示的纬度带数（3 = 全球）。
func update_territory(p_settlements: Array, p_visible_margin_deg: float, p_revealed_bands: int) -> void:
	site_in_territory = PackedByteArray()
	site_in_territory.resize(SITE_COUNT)
	site_visible = PackedByteArray()
	site_visible.resize(SITE_COUNT)
	for settlement in p_settlements:
		var center: Vector3 = site_dirs[int(settlement["site"])]
		var radius := float(settlement["radius_deg"])
		var extra_vis := float(settlement.get("extra_vision_deg", 0.0))
		var inner := cos(deg_to_rad(radius))
		var outer := cos(deg_to_rad(radius + p_visible_margin_deg + extra_vis))
		for index in site_dirs.size():
			var dot := site_dirs[index].dot(center)
			if dot >= inner:
				site_in_territory[index] = 1
			if dot >= outer:
				site_visible[index] = 1
	if p_revealed_bands > 0:
		for index in site_dirs.size():
			var lat := lat_lon_deg(index).x
			var band := 0 if absf(lat) <= 30.0 else (1 if lat > 0.0 else 2)
			if band < p_revealed_bands:
				site_visible[index] = 1
	_territory_version += 1


func is_in_territory(p_id: int) -> bool:
	return site_in_territory.size() > p_id and site_in_territory[p_id] == 1


func is_visible(p_id: int) -> bool:
	return site_visible.size() > p_id and site_visible[p_id] == 1


func get_territory_version() -> int:
	return _territory_version


# ── 贴图与哈希 ──────────────────────────────────────

func generate_albedo_image(p_w: int = 512, p_h: int = 256) -> Image:
	if _albedo_cache != null and _albedo_cache.get_width() == p_w and _albedo_cache.get_height() == p_h:
		return _albedo_cache
	var image := Image.create(p_w, p_h, false, Image.FORMAT_RGB8)
	for y in p_h:
		var lat := 90.0 - (float(y) + 0.5) / float(p_h) * 180.0
		for x in p_w:
			var lon := -180.0 + (float(x) + 0.5) / float(p_w) * 360.0
			var dir := lat_lon_to_dir(lat, lon)
			var height := height_at(dir)
			var terrain := terrain_for(dir, height)
			image.set_pixel(x, y, _terrain_color(terrain, height, dir))
	_albedo_cache = image
	return image


func _terrain_color(p_terrain: String, p_height: float, p_dir: Vector3) -> Color:
	var jitter := _detail.get_noise_3d(p_dir.x * 3.0, p_dir.y * 3.0, p_dir.z * 3.0) * 0.06
	match p_terrain:
		"deep_sea":
			return Color(0.035, 0.09, 0.22).lerp(Color(0.02, 0.05, 0.14), clampf(-p_height * 2.0, 0.0, 1.0))
		"shallow_sea":
			return Color(0.08, 0.30, 0.42).lerp(Color(0.05, 0.18, 0.32), clampf((LEVEL_SHALLOW - p_height) / 0.07, 0.0, 1.0))
		"plains":
			var t := clampf((p_height - LEVEL_SHALLOW) / (LEVEL_HILLS - LEVEL_SHALLOW), 0.0, 1.0)
			return Color(0.30 + jitter, 0.44 + jitter, 0.20).lerp(Color(0.46 + jitter, 0.47, 0.25), t)
		"hills":
			return Color(0.45 + jitter, 0.40 + jitter, 0.26)
		"mountains":
			var t := clampf((p_height - LEVEL_MOUNTAINS) / 0.25, 0.0, 1.0)
			return Color(0.42 + jitter, 0.38 + jitter, 0.35 + jitter).lerp(Color(0.86, 0.87, 0.9), t * 0.6)
		"ice":
			return Color(0.86 + jitter, 0.9 + jitter, 0.95)
	return Color.MAGENTA


func get_map_hash() -> int:
	return hash([MAP_VERSION, map_seed, site_terrain, site_deposit, ruin_sites])
