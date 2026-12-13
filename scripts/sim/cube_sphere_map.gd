class_name CubeSphereMap
extends RefCounted
## 第一版 Cube-Sphere 行星级超巨尺度无缝球面网格：
## 6 面 × 4,224×4,224 格 = 107,053,056 格（逾 1 亿格！）；
## 每面 33×33 = 1,089 块 128×128 气候区块 → 全球共 6,534 块 128×128 气候区块；
## 每 3×3 块（9 块 128×128 = 384×384 格）组成 1 个可锁定微操的「操作大区（Region）」，全球共 726 个大区。
## 每块 128×128 区块基于四波段电磁波频谱（IR / VIS / UV / Xγ，单位 W/m²）独立计算局部温度与电离辐射，
## 并驱动全球水循环（蒸发 / 结冰 / 天降雨雪）与实时球面动态外观。

const FACE_COUNT := 6
const BLOCK_SIZE := 128
const BLOCKS_PER_REGION_EDGE := 3
const REGION_SIZE := BLOCK_SIZE * BLOCKS_PER_REGION_EDGE     # 384 格（1 大区 = 9 块 128×128）
const REGIONS_PER_FACE_EDGE := 11
const BLOCKS_PER_EDGE := REGIONS_PER_FACE_EDGE * BLOCKS_PER_REGION_EDGE  # 33
const FACE_SIZE := BLOCKS_PER_EDGE * BLOCK_SIZE              # 4,224 格
const TOTAL_TILES := FACE_COUNT * FACE_SIZE * FACE_SIZE      # 107,053,056 格
const TOTAL_BLOCKS := FACE_COUNT * BLOCKS_PER_EDGE * BLOCKS_PER_EDGE     # 6,534 块 128×128
const TOTAL_REGIONS := FACE_COUNT * REGIONS_PER_FACE_EDGE * REGIONS_PER_FACE_EDGE  # 726 大区

const TERRAIN_OCEAN := 0
const TERRAIN_RIVER := 1
const TERRAIN_PLAIN := 2
const TERRAIN_HIGHLAND := 3
const TERRAIN_MOUNTAIN := 4

const DEP_NONE := 0
const DEP_MINERAL := 1  # 石材/金属矿脉
const DEP_FUEL := 2     # 燃料矿脉
const DEP_RARE := 3     # 稀土/核矿脉

const STEFAN_BOLTZMANN := 5.670374419e-8

const FACE_NORMALS: Array[Vector3] = [
	Vector3(1.0, 0.0, 0.0),
	Vector3(-1.0, 0.0, 0.0),
	Vector3(0.0, 1.0, 0.0),
	Vector3(0.0, -1.0, 0.0),
	Vector3(0.0, 0.0, 1.0),
	Vector3(0.0, 0.0, -1.0),
]
const FACE_RIGHTS: Array[Vector3] = [
	Vector3(0.0, 0.0, -1.0),
	Vector3(0.0, 0.0, 1.0),
	Vector3(1.0, 0.0, 0.0),
	Vector3(1.0, 0.0, 0.0),
	Vector3(1.0, 0.0, 0.0),
	Vector3(-1.0, 0.0, 0.0),
]
const FACE_UPS: Array[Vector3] = [
	Vector3(0.0, 1.0, 0.0),
	Vector3(0.0, 1.0, 0.0),
	Vector3(0.0, 0.0, -1.0),
	Vector3(0.0, 0.0, 1.0),
	Vector3(0.0, 1.0, 0.0),
	Vector3(0.0, 1.0, 0.0),
]

var map_seed: int = 0
var _off1 := Vector3.ZERO
var _off2 := Vector3.ZERO
var _off3 := Vector3.ZERO

# 按 128×128 气候区块按需惰性缓存地形（每块仅 16 KB，亿级地块内存极轻！）
var _block_terrain_cache: Dictionary = {}  # block_id -> PackedByteArray(128*128)

# 有限矿藏（稀疏字典：tile_id -> {kind, tons}）与全球矿点集群
var deposit_tiles: Dictionary = {}
var deposit_clusters: Array = []

# 6,534 块 128×128 气候区块 + 726 个大区元数据 + 全球大气水汽池
var env_blocks: Array = []
var regions: Array = []
var atmo_vapor_m3: float = 8500000.0
var atmo_vapor_cap_m3: float = 36000000.0
var global_rain_blocks: int = 0
var global_snow_blocks: int = 0
var global_frozen_blocks: int = 0
var global_dry_blocks: int = 0
var climate_version: int = 0


# ── Cube-Sphere 解析坐标（O(1) 双向投影与跨面步进） ──────────

static func tile_id(p_face: int, p_u: int, p_v: int) -> int:
	return (p_face * FACE_SIZE + p_v) * FACE_SIZE + p_u


static func id_to_tile(p_tid: int) -> Vector3i:
	var per_face := FACE_SIZE * FACE_SIZE
	var f := p_tid / per_face
	var rem := p_tid % per_face
	var v := rem / FACE_SIZE
	var u := rem % FACE_SIZE
	return Vector3i(f, u, v)


static func block_id_of(p_face: int, p_u: int, p_v: int) -> int:
	var bu := clampi(p_u / BLOCK_SIZE, 0, BLOCKS_PER_EDGE - 1)
	var bv := clampi(p_v / BLOCK_SIZE, 0, BLOCKS_PER_EDGE - 1)
	return (p_face * BLOCKS_PER_EDGE + bv) * BLOCKS_PER_EDGE + bu


static func region_id_of(p_face: int, p_u: int, p_v: int) -> int:
	var ru := clampi(p_u / REGION_SIZE, 0, REGIONS_PER_FACE_EDGE - 1)
	var rv := clampi(p_v / REGION_SIZE, 0, REGIONS_PER_FACE_EDGE - 1)
	return (p_face * REGIONS_PER_FACE_EDGE + rv) * REGIONS_PER_FACE_EDGE + ru


static func block_coords(p_block_id: int) -> Vector3i:
	var per_face := BLOCKS_PER_EDGE * BLOCKS_PER_EDGE
	var f := p_block_id / per_face
	var rem := p_block_id % per_face
	var bv := rem / BLOCKS_PER_EDGE
	var bu := rem % BLOCKS_PER_EDGE
	return Vector3i(f, bu, bv)


static func region_coords(p_region_id: int) -> Vector3i:
	var per_face := REGIONS_PER_FACE_EDGE * REGIONS_PER_FACE_EDGE
	var f := p_region_id / per_face
	var rem := p_region_id % per_face
	var rv := rem / REGIONS_PER_FACE_EDGE
	var ru := rem % REGIONS_PER_FACE_EDGE
	return Vector3i(f, ru, rv)


static func tile_to_dir(p_face: int, p_u: int, p_v: int) -> Vector3:
	var su := ((float(p_u) + 0.5) / float(FACE_SIZE)) * 2.0 - 1.0
	var sv := ((float(p_v) + 0.5) / float(FACE_SIZE)) * 2.0 - 1.0
	return (FACE_NORMALS[p_face] + FACE_RIGHTS[p_face] * su + FACE_UPS[p_face] * sv).normalized()


static func rect_center_dir(p_face: int, p_u: int, p_v: int, p_size: int) -> Vector3:
	var cu := float(p_u) + float(p_size) * 0.5
	var cv := float(p_v) + float(p_size) * 0.5
	var su := (cu / float(FACE_SIZE)) * 2.0 - 1.0
	var sv := (cv / float(FACE_SIZE)) * 2.0 - 1.0
	return (FACE_NORMALS[p_face] + FACE_RIGHTS[p_face] * su + FACE_UPS[p_face] * sv).normalized()


static func dir_to_tile(p_dir: Vector3) -> Vector3i:
	var d := p_dir.normalized()
	var ax := absf(d.x)
	var ay := absf(d.y)
	var az := absf(d.z)
	var face := 0
	var denom := 1.0
	if ax >= ay and ax >= az:
		face = 0 if d.x >= 0.0 else 1
		denom = maxf(1e-6, ax)
	elif ay >= ax and ay >= az:
		face = 2 if d.y >= 0.0 else 3
		denom = maxf(1e-6, ay)
	else:
		face = 4 if d.z >= 0.0 else 5
		denom = maxf(1e-6, az)
	var proj := d / denom
	var su := proj.dot(FACE_RIGHTS[face])
	var sv := proj.dot(FACE_UPS[face])
	var u := clampi(int(floor((su + 1.0) * 0.5 * float(FACE_SIZE))), 0, FACE_SIZE - 1)
	var v := clampi(int(floor((sv + 1.0) * 0.5 * float(FACE_SIZE))), 0, FACE_SIZE - 1)
	return Vector3i(face, u, v)


static func step_neighbor(p_face: int, p_u: int, p_v: int, p_du: int, p_dv: int) -> Vector3i:
	var nu := p_u + p_du
	var nv := p_v + p_dv
	if nu >= 0 and nu < FACE_SIZE and nv >= 0 and nv < FACE_SIZE:
		return Vector3i(p_face, nu, nv)
	var su := ((float(nu) + 0.5) / float(FACE_SIZE)) * 2.0 - 1.0
	var sv := ((float(nv) + 0.5) / float(FACE_SIZE)) * 2.0 - 1.0
	return dir_to_tile(FACE_NORMALS[p_face] + FACE_RIGHTS[p_face] * su + FACE_UPS[p_face] * sv)


static func neighbors_4(p_tid: int) -> Array[int]:
	var c := id_to_tile(p_tid)
	var out: Array[int] = []
	for d in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
		var nb := step_neighbor(c.x, c.y, c.z, d.x, d.y)
		out.append(tile_id(nb.x, nb.y, nb.z))
	return out


static func tile_distance_approx(p_tid_a: int, p_tid_b: int) -> float:
	var ca := id_to_tile(p_tid_a)
	var cb := id_to_tile(p_tid_b)
	if ca.x == cb.x:
		return Vector2(ca.y - cb.y, ca.z - cb.z).length()
	var da := tile_to_dir(ca.x, ca.y, ca.z)
	var db := tile_to_dir(cb.x, cb.y, cb.z)
	var ang := acos(clampf(da.dot(db), -1.0, 1.0))
	return ang * (float(FACE_SIZE) * 2.0 / PI)


# ── 确定性星球生成（6,534 块 128×128 + 726 大区） ────────────

func generate(p_seed: int) -> void:
	map_seed = p_seed
	_block_terrain_cache.clear()
	deposit_tiles.clear()
	deposit_clusters.clear()
	env_blocks.clear()
	regions.clear()

	var rng := RandomNumberGenerator.new()
	rng.seed = hash([p_seed, "cubesphere_6534"])
	_off1 = Vector3(rng.randf_range(-10.0, 10.0), rng.randf_range(-10.0, 10.0), rng.randf_range(-10.0, 10.0))
	_off2 = Vector3(rng.randf_range(-10.0, 10.0), rng.randf_range(-10.0, 10.0), rng.randf_range(-10.0, 10.0))
	_off3 = Vector3(rng.randf_range(-10.0, 10.0), rng.randf_range(-10.0, 10.0), rng.randf_range(-10.0, 10.0))

	_init_env_blocks_and_regions()
	_generate_deposits(rng)
	climate_version += 1


func _sample_height_river(p_d: Vector3) -> Vector2:
	var a := sin(p_d.x * 2.5 + _off1.x) * cos(p_d.y * 2.2 + _off1.y) + sin(p_d.z * 2.8 + _off1.z) * 0.72
	var b := sin(p_d.x * 5.6 - p_d.z * 4.2 + _off2.x) * cos(p_d.y * 5.0 + _off2.y) * 0.40
	var c := cos((p_d.x + p_d.y) * 11.2 + _off2.z) * sin((p_d.z - p_d.x) * 9.8) * 0.14
	var h := (a + b + c) * 0.46 + 0.10
	var rv := sin(p_d.x * 3.1 + p_d.z * 2.7 + _off3.x) * 0.55 + cos(p_d.y * 3.4 - p_d.x * 2.5 + _off3.y) * 0.45
	return Vector2(h, rv)


func _sample_terrain_at_dir(p_d: Vector3) -> int:
	var hr := _sample_height_river(p_d)
	var h := hr.x
	if h < -0.14:
		return TERRAIN_OCEAN
	if h > 0.56:
		return TERRAIN_MOUNTAIN
	if absf(hr.y) < 0.028 and h < 0.44:
		return TERRAIN_RIVER
	if h > 0.28:
		return TERRAIN_HIGHLAND
	return TERRAIN_PLAIN


func _ensure_block_terrain(p_block_id: int) -> PackedByteArray:
	if _block_terrain_cache.has(p_block_id):
		return _block_terrain_cache[p_block_id]
	var bc := block_coords(p_block_id)
	var f := bc.x
	var u0 := bc.y * BLOCK_SIZE
	var v0 := bc.z * BLOCK_SIZE
	var arr := PackedByteArray()
	arr.resize(BLOCK_SIZE * BLOCK_SIZE)
	var fn := FACE_NORMALS[f]
	var fr := FACE_RIGHTS[f]
	var fu := FACE_UPS[f]
	var inv_fs := 2.0 / float(FACE_SIZE)
	for lv in BLOCK_SIZE:
		var sv := (float(v0 + lv) + 0.5) * inv_fs - 1.0
		var row_base := lv * BLOCK_SIZE
		var base_vec := fn + fu * sv
		for lu in BLOCK_SIZE:
			var su := (float(u0 + lu) + 0.5) * inv_fs - 1.0
			var d := (base_vec + fr * su).normalized()
			arr[row_base + lu] = _sample_terrain_at_dir(d)
	_block_terrain_cache[p_block_id] = arr
	return arr


func _init_env_blocks_and_regions() -> void:
	atmo_vapor_m3 = 8500000.0
	for f in FACE_COUNT:
		for bv in BLOCKS_PER_EDGE:
			for bu in BLOCKS_PER_EDGE:
				var cu := bu * BLOCK_SIZE + BLOCK_SIZE / 2
				var cv := bv * BLOCK_SIZE + BLOCK_SIZE / 2
				var d := tile_to_dir(f, cu, cv)
				var lat_deg := absf(rad_to_deg(asin(clampf(d.y, -1.0, 1.0))))
				# 在每块 128×128 内采样 2×2 网格极速估计河道与陆地占比及反照率
				var river_hits := 0
				var ocean_hits := 0
				for sy in 2:
					for sx in 2:
						var t := _sample_terrain_at_dir(tile_to_dir(f, bu * BLOCK_SIZE + sx * 64 + 32, bv * BLOCK_SIZE + sy * 64 + 32))
						if t == TERRAIN_RIVER:
							river_hits += 1
						elif t == TERRAIN_OCEAN:
							ocean_hits += 1
				var land_frac := 1.0 - float(ocean_hits) * 0.25
				var base_albedo := lerpf(0.08, 0.26, land_frac)
				var max_water := float(maxi(8, river_hits * 24 + ocean_hits * 6)) * 280.0
				env_blocks.append({
					"id": env_blocks.size(),
					"face": f,
					"bu": bu,
					"bv": bv,
					"dir": d,
					"lat_deg": lat_deg,
					"land_frac": land_frac,
					"river_hits": river_hits,
					"albedo": base_albedo,
					"temp_c": 18.0 - (lat_deg / 90.0) * 20.0,
					"rad_msv": 0.35,
					"em_ir_wm2": 450.0,
					"em_vis_wm2": 520.0,
					"em_uv_wm2": 65.0,
					"em_xray_wm2": 0.02,
					"thermal_offset_c": 0.0,
					"max_water_m3": max_water,
					"surface_water_m3": max_water * 0.72,
					"ice_m3": 0.0,
					"water_state": "liquid" if (river_hits > 0 or land_frac < 0.95) else "dry",
					"weather": "clear",
				})

	var face_names := ["东半球(+X)", "西半球(-X)", "北极冠(+Y)", "南极冠(-Y)", "主子午(+Z)", "背子午(-Z)"]
	for f in FACE_COUNT:
		for rv in REGIONS_PER_FACE_EDGE:
			for ru in REGIONS_PER_FACE_EDGE:
				var rid := regions.size()
				var u0 := ru * REGION_SIZE
				var v0 := rv * REGION_SIZE
				var cd := rect_center_dir(f, u0, v0, REGION_SIZE)
				var land_sum := 0.0
				var river_sum := 0
				for dbv in BLOCKS_PER_REGION_EDGE:
					for dbu in BLOCKS_PER_REGION_EDGE:
						var bid := (f * BLOCKS_PER_EDGE + rv * BLOCKS_PER_REGION_EDGE + dbv) * BLOCKS_PER_EDGE + ru * BLOCKS_PER_REGION_EDGE + dbu
						land_sum += float(env_blocks[bid]["land_frac"])
						river_sum += int(env_blocks[bid]["river_hits"])
				regions.append({
					"id": rid,
					"name": "%s-%d%d区" % [face_names[f], ru + 1, rv + 1],
					"face": f,
					"ru": ru,
					"rv": rv,
					"u0": u0,
					"v0": v0,
					"dir": cd,
					"land_frac": land_sum / 9.0,
					"river_hits": river_sum,
				})


func _generate_deposits(p_rng: RandomNumberGenerator) -> void:
	var targets := [
		{"kind": DEP_MINERAL, "count": 460, "min_tons": 4800.0, "max_tons": 12000.0, "radius": 3},
		{"kind": DEP_FUEL, "count": 320, "min_tons": 3400.0, "max_tons": 8800.0, "radius": 3},
		{"kind": DEP_RARE, "count": 180, "min_tons": 2200.0, "max_tons": 6200.0, "radius": 2},
	]
	for cfg in targets:
		var kind := int(cfg["kind"])
		var wanted := int(cfg["count"])
		var placed := 0
		var tries := 0
		while placed < wanted and tries < wanted * 10:
			tries += 1
			var f := p_rng.randi_range(0, FACE_COUNT - 1)
			var u := p_rng.randi_range(6, FACE_SIZE - 7)
			var v := p_rng.randi_range(6, FACE_SIZE - 7)
			var t := _sample_terrain_at_dir(tile_to_dir(f, u, v))
			if t != TERRAIN_PLAIN and t != TERRAIN_HIGHLAND:
				continue
			var tid := tile_id(f, u, v)
			if deposit_tiles.has(tid):
				continue
			var tons := p_rng.randf_range(float(cfg["min_tons"]), float(cfg["max_tons"]))
			var r := int(cfg["radius"])
			for dv in range(-r, r + 1):
				for du in range(-r, r + 1):
					var nu := u + du
					var nv := v + dv
					if nu >= 0 and nu < FACE_SIZE and nv >= 0 and nv < FACE_SIZE:
						var ntid := tile_id(f, nu, nv)
						deposit_tiles[ntid] = {"kind": kind, "tons": tons}
			deposit_clusters.append({
				"tile_id": tid,
				"region_id": region_id_of(f, u, v),
				"face": f,
				"u": u,
				"v": v,
				"kind": kind,
				"initial_tons": tons,
				"dir": tile_to_dir(f, u, v),
			})
			placed += 1


# ── 6,534 块 128×128 电磁波频谱计算（EM 频谱 → 温度 + 辐射）与水循环 ──

func step_environment(p_dt_days: float, p_sky_climate: Dictionary, p_block_thermal_c: Dictionary = {},
		p_em_sources: Array = [], p_shield_strength: float = 0.0) -> void:
	var global_temp := float(p_sky_climate.get("temperature", 18.0))
	var global_rad := float(p_sky_climate.get("radiation", 0.5))
	var global_light := clampf(float(p_sky_climate.get("light", 1.0)), 0.0, 4.0)
	var nova_flux := float(p_sky_climate.get("nova_flux", 0.0))
	var nova_rad := float(p_sky_climate.get("nova_rad", 0.0))

	global_rain_blocks = 0
	global_snow_blocks = 0
	global_frozen_blocks = 0
	global_dry_blocks = 0

	var vapor_ratio := clampf(atmo_vapor_m3 / maxf(1.0, atmo_vapor_cap_m3), 0.0, 1.0)
	var thermal_alpha := clampf(p_dt_days / 2.2, 0.05, 0.45)
	var shield_att := 1.0 - 0.88 * clampf(p_shield_strength, 0.0, 1.0)

	for i in env_blocks.size():
		var blk: Dictionary = env_blocks[i]
		var n_dir: Vector3 = blk["dir"]
		var lat_deg := float(blk["lat_deg"])
		var sw := float(blk["surface_water_m3"])
		var ice := float(blk["ice_m3"])
		var max_w := float(blk["max_water_m3"])
		var ice_frac := clampf(ice / maxf(1.0, max_w), 0.0, 1.0)
		# 冰雪高反照率（冰-反照率真实正反馈！）
		var eff_albedo := lerpf(float(blk["albedo"]), 0.72, ice_frac * 0.75)

		# 1. 计算该 32×32 区块接收到的真实四波段电磁波通量（W/m²）：IR / VIS / UV / Xγ
		var e_ir := 0.0
		var e_vis := 0.0
		var e_uv := 0.0
		var e_x := 0.0
		if not p_em_sources.is_empty():
			for src in p_em_sources:
				var sdir: Vector3 = src["dir"]
				var cos_z := maxf(0.0, n_dir.dot(sdir))
				# 考虑大气散射与自转昼夜平滑（半日均值 + 实时入射混合，避免步长抖动）
				var insol := 0.25 * cos(deg_to_rad(lat_deg)) + 0.55 * cos_z
				var flux_wm2 := float(src["flux_wm2"]) * insol
				e_ir += flux_wm2 * float(src["ir_frac"])
				e_vis += flux_wm2 * float(src["vis_frac"])
				e_uv += flux_wm2 * float(src["uv_frac"])
				e_x += flux_wm2 * float(src["x_frac"])
			if nova_flux > 0.001:
				e_uv += nova_flux * 380.0
				e_x += nova_rad * 18.0
		else:
			var lat_cos := maxf(0.15, cos(deg_to_rad(lat_deg)))
			var tot_wm2 := 1361.0 * maxf(0.05, global_light) * (0.35 + 0.65 * lat_cos)
			e_ir = tot_wm2 * 0.48
			e_vis = tot_wm2 * 0.43
			e_uv = tot_wm2 * 0.089
			e_x = maxf(0.01, global_rad * 0.8)

		blk["em_ir_wm2"] = e_ir
		blk["em_vis_wm2"] = e_vis
		blk["em_uv_wm2"] = e_uv
		blk["em_xray_wm2"] = e_x

		# 2. 由吸收电磁波频谱计算局部平衡温度（大气温室 + 环流热输运 + 调温网补偿）
		var absorbed_wm2 := (1.0 - eff_albedo) * (e_ir * 1.05 + e_vis * 0.96 + e_uv * 0.85)
		var greenhouse := 1.48 + vapor_ratio * 0.24
		var t_rad_k := pow(maxf(1.0, (absorbed_wm2 * greenhouse) / STEFAN_BOLTZMANN), 0.25)
		var t_local_eq := (t_rad_k - 273.15) * 0.42 + (global_temp + (1.0 - lat_deg / 54.0) * 10.0) * 0.58
		var thermal_c := float(p_block_thermal_c.get(i, 0.0))
		blk["thermal_offset_c"] = thermal_c
		var prev_temp := float(blk["temp_c"])
		var local_temp := lerpf(prev_temp, t_local_eq + thermal_c, thermal_alpha)
		blk["temp_c"] = local_temp

		# 3. 由高能波段（UV 泄漏 + X/γ 射线）计算局部电离辐射（mSv/h）
		var polar_factor := 0.85 + 0.35 * (lat_deg / 90.0)
		var local_rad := maxf(0.04, (e_x * 0.32 + e_uv * 0.0022) * polar_factor * shield_att)
		blk["rad_msv"] = lerpf(local_rad, maxf(0.04, global_rad * polar_factor), 0.35)

		# 4. 水循环相变：高温蒸发 → 大气水汽池；低温结冰；降温凝结降雨/降雪
		var weather := "clear"
		if local_temp > 34.0 and sw > 0.0:
			var evap := minf(sw, (local_temp - 32.0) * 14.0 * maxf(0.4, (e_vis + e_ir) / 900.0) * p_dt_days)
			sw -= evap
			atmo_vapor_m3 = minf(atmo_vapor_cap_m3, atmo_vapor_m3 + evap)
			if local_temp > 46.0:
				weather = "drought"

		if local_temp < 0.0 and sw > 0.0:
			var freeze := minf(sw, (0.5 - local_temp) * 28.0 * p_dt_days)
			sw -= freeze
			ice += freeze
		elif local_temp > 1.5 and ice > 0.0:
			var melt := minf(ice, (local_temp - 1.0) * 24.0 * p_dt_days)
			ice -= melt
			sw = minf(max_w * 1.4, sw + melt)

		if vapor_ratio > 0.16 and local_temp < 30.0:
			var p_str := (vapor_ratio - 0.14) * clampf((32.0 - local_temp) / 36.0, 0.12, 1.2)
			var precip := minf(atmo_vapor_m3 * 0.00045, p_str * 260.0 * p_dt_days)
			if precip > 0.8:
				atmo_vapor_m3 = maxf(0.0, atmo_vapor_m3 - precip)
				if local_temp >= 0.0:
					sw = minf(max_w * 1.35, sw + precip)
					weather = "rain"
					global_rain_blocks += 1
				else:
					ice = minf(max_w * 1.5, ice + precip)
					weather = "snow"
					global_snow_blocks += 1

		blk["surface_water_m3"] = sw
		blk["ice_m3"] = ice
		blk["weather"] = weather
		if sw > 20.0 and local_temp >= -0.5:
			blk["water_state"] = "liquid"
		elif ice > 20.0:
			blk["water_state"] = "frozen"
			global_frozen_blocks += 1
		else:
			blk["water_state"] = "dry"
			global_dry_blocks += 1

	climate_version += 1


# ── 查询与矿藏消耗 API ─────────────────────────────────

func get_terrain(p_face: int, p_u: int, p_v: int) -> int:
	if p_face < 0 or p_face >= FACE_COUNT or p_u < 0 or p_u >= FACE_SIZE or p_v < 0 or p_v >= FACE_SIZE:
		return TERRAIN_OCEAN
	var bid := block_id_of(p_face, p_u, p_v)
	var arr := _ensure_block_terrain(bid)
	var lu := p_u % BLOCK_SIZE
	var lv := p_v % BLOCK_SIZE
	return arr[lv * BLOCK_SIZE + lu]


func is_buildable_tile(p_face: int, p_u: int, p_v: int) -> bool:
	var t := get_terrain(p_face, p_u, p_v)
	return t == TERRAIN_PLAIN or t == TERRAIN_HIGHLAND


func is_rect_buildable(p_face: int, p_u: int, p_v: int, p_size: int) -> bool:
	if p_face < 0 or p_face >= FACE_COUNT or p_u < 0 or p_v < 0:
		return false
	if p_u + p_size > FACE_SIZE or p_v + p_size > FACE_SIZE:
		return false
	for dv in p_size:
		for du in p_size:
			if not is_buildable_tile(p_face, p_u + du, p_v + dv):
				return false
	return true


func is_rect_adjacent_to_river(p_face: int, p_u: int, p_v: int, p_size: int) -> bool:
	for du in p_size:
		var top_nb := step_neighbor(p_face, p_u + du, p_v, 0, -1)
		if get_terrain(top_nb.x, top_nb.y, top_nb.z) == TERRAIN_RIVER:
			return true
		var bot_nb := step_neighbor(p_face, p_u + du, p_v + p_size - 1, 0, 1)
		if get_terrain(bot_nb.x, bot_nb.y, bot_nb.z) == TERRAIN_RIVER:
			return true
	for dv in p_size:
		var left_nb := step_neighbor(p_face, p_u, p_v + dv, -1, 0)
		if get_terrain(left_nb.x, left_nb.y, left_nb.z) == TERRAIN_RIVER:
			return true
		var right_nb := step_neighbor(p_face, p_u + p_size - 1, p_v + dv, 1, 0)
		if get_terrain(right_nb.x, right_nb.y, right_nb.z) == TERRAIN_RIVER:
			return true
	return false


func get_rect_deposit_kind(p_face: int, p_u: int, p_v: int, p_size: int) -> int:
	for dv in p_size:
		for du in p_size:
			var tid := tile_id(p_face, p_u + du, p_v + dv)
			if deposit_tiles.has(tid) and float(deposit_tiles[tid]["tons"]) > 0.01:
				return int(deposit_tiles[tid]["kind"])
	return DEP_NONE


func get_rect_deposit_remaining(p_face: int, p_u: int, p_v: int, p_size: int, p_kind: int) -> float:
	var total := 0.0
	for dv in p_size:
		for du in p_size:
			var tid := tile_id(p_face, p_u + du, p_v + dv)
			if deposit_tiles.has(tid) and int(deposit_tiles[tid]["kind"]) == p_kind:
				total += float(deposit_tiles[tid]["tons"])
	return total


func extract_deposit(p_face: int, p_u: int, p_v: int, p_size: int, p_kind: int, p_amount: float) -> float:
	var need := p_amount
	var extracted := 0.0
	for dv in p_size:
		for du in p_size:
			if need <= 0.0001:
				return extracted
			var tid := tile_id(p_face, p_u + du, p_v + dv)
			if not deposit_tiles.has(tid) or int(deposit_tiles[tid]["kind"]) != p_kind:
				continue
			var rem := float(deposit_tiles[tid]["tons"])
			if rem <= 0.0:
				continue
			var take := minf(rem, need)
			deposit_tiles[tid]["tons"] = rem - take
			extracted += take
			need -= take
	return extracted


func get_block_at(p_face: int, p_u: int, p_v: int) -> Dictionary:
	var bid := block_id_of(p_face, p_u, p_v)
	return env_blocks[bid] if bid >= 0 and bid < env_blocks.size() else {}


func get_region(p_region_id: int) -> Dictionary:
	return regions[p_region_id] if p_region_id >= 0 and p_region_id < regions.size() else {}


func get_region_at_tile(p_tid: int) -> Dictionary:
	var c := id_to_tile(p_tid)
	return get_region(region_id_of(c.x, c.y, c.z))


func get_tile_temp_c(p_tid: int) -> float:
	var c := id_to_tile(p_tid)
	return float(get_block_at(c.x, c.y, c.z).get("temp_c", 18.0))


func get_tile_rad_msv(p_tid: int) -> float:
	var c := id_to_tile(p_tid)
	return float(get_block_at(c.x, c.y, c.z).get("rad_msv", 0.4))


func describe_tile(p_tid: int) -> Dictionary:
	var c := id_to_tile(p_tid)
	var t := get_terrain(c.x, c.y, c.z)
	var blk := get_block_at(c.x, c.y, c.z)
	var reg := get_region(region_id_of(c.x, c.y, c.z))
	var t_names := ["深海", "河道", "平原", "高地", "山脉"]
	var d_names := ["无", "石材/金属矿脉", "燃料矿脉", "稀土/核矿脉"]
	var dk := int(deposit_tiles[p_tid]["kind"]) if deposit_tiles.has(p_tid) else DEP_NONE
	var dtons := float(deposit_tiles[p_tid]["tons"]) if deposit_tiles.has(p_tid) else 0.0
	return {
		"tile_id": p_tid,
		"face": c.x,
		"u": c.y,
		"v": c.z,
		"block_id": int(blk.get("id", 0)),
		"region_id": int(reg.get("id", 0)),
		"region_name": str(reg.get("name", "")),
		"terrain": t,
		"terrain_name": t_names[clampi(t, 0, 4)],
		"deposit_kind": dk,
		"deposit_name": d_names[clampi(dk, 0, 3)],
		"deposit_tons": dtons,
		"temp_c": float(blk.get("temp_c", 18.0)),
		"rad_msv": float(blk.get("rad_msv", 0.4)),
		"em_ir_wm2": float(blk.get("em_ir_wm2", 0.0)),
		"em_vis_wm2": float(blk.get("em_vis_wm2", 0.0)),
		"em_uv_wm2": float(blk.get("em_uv_wm2", 0.0)),
		"em_xray_wm2": float(blk.get("em_xray_wm2", 0.0)),
		"water_state": str(blk.get("water_state", "dry")),
		"weather": str(blk.get("weather", "clear")),
		"surface_water_m3": float(blk.get("surface_water_m3", 0.0)),
		"ice_m3": float(blk.get("ice_m3", 0.0)),
		"near_river": is_rect_adjacent_to_river(c.x, c.y, c.z, 2),
	}


func get_start_candidates(p_count: int = 3) -> Array[int]:
	var scored: Array = []
	for reg in regions:
		if float(reg["land_frac"]) < 0.60:
			continue
		var f := int(reg["face"])
		var u := int(reg["u0"]) + REGION_SIZE / 2
		var v := int(reg["v0"]) + REGION_SIZE / 2
		# 快速解析抽检中央 20×20 陆地，避免提前缓存大量不选中的大区！
		var center_ok := true
		for dv in [-8, 0, 8, 12]:
			for du in [-8, 0, 8, 12]:
				var t := _sample_terrain_at_dir(tile_to_dir(f, u + du, v + dv))
				if t != TERRAIN_PLAIN and t != TERRAIN_HIGHLAND:
					center_ok = false
					break
			if not center_ok:
				break
		if not center_ok:
			continue
		var d: Vector3 = reg["dir"]
		var lat_deg := absf(rad_to_deg(asin(clampf(d.y, -1.0, 1.0))))
		var sc := (55.0 - lat_deg) + float(reg["land_frac"]) * 35.0 + float(mini(8, int(reg["river_hits"]))) * 8.0
		scored.append({"tid": tile_id(f, u, v), "score": sc, "dir": d, "f": f, "u": u, "v": v})
	scored.sort_custom(func(a, b): return float(a["score"]) > float(b["score"]))
	var out: Array[int] = []
	var dirs: Array[Vector3] = []
	for item in scored:
		var d: Vector3 = item["dir"]
		var far_ok := true
		for prev in dirs:
			if d.dot(prev) > 0.65:
				far_ok = false
				break
		if far_ok and is_rect_buildable(int(item["f"]), int(item["u"]) - 8, int(item["v"]) - 8, 20):
			out.append(int(item["tid"]))
			dirs.append(d)
			if out.size() >= p_count:
				break
	if out.is_empty():
		for f in FACE_COUNT:
			for v in range(128, FACE_SIZE - 128, 192):
				for u in range(128, FACE_SIZE - 128, 192):
					if is_rect_buildable(f, u - 6, v - 6, 16):
						out.append(tile_id(f, u, v))
						if out.size() >= p_count:
							return out
	return out


## 生成写实卫星级星球地表反照率纹理（连续大陆架/深海梯度、纬向植被带、河谷绿洲、高原岩脉与高山雪线；区域线交由 GPU 矢量网格绘制）。
func generate_albedo_image(p_width: int = 1024, p_height: int = 512) -> Image:
	var img := Image.create(p_width, p_height, false, Image.FORMAT_RGB8)
	for py in p_height:
		var lat := (0.5 - (float(py) + 0.5) / float(p_height)) * PI
		var abs_lat := absf(lat) / (PI * 0.5)  # 0=赤道, 1=极点
		var cos_lat := cos(lat)
		var sin_lat := sin(lat)
		for px in p_width:
			var lon := ((float(px) + 0.5) / float(p_width) - 0.5) * TAU
			var dir := Vector3(cos_lat * cos(lon), sin_lat, -cos_lat * sin(lon))
			var hr := _sample_height_river(dir)
			var h := hr.x
			var rv := absf(hr.y)
			# 细粒度湿度场，用于区分森林、草原与荒漠
			var moist := 0.5 + 0.5 * sin(dir.x * 4.3 - dir.z * 3.9 + _off3.z) * cos(dir.y * 4.8 + _off1.x)
			var col: Color
			if h < -0.14:
				# 海洋：深海靛蓝 → 中层蔚蓝 → 浅海大陆架碧蓝
				var depth := clampf((-0.14 - h) / 0.52, 0.0, 1.0)
				var shelf := Color(0.055, 0.21, 0.36)
				var mid_sea := Color(0.020, 0.095, 0.22)
				var abyss := Color(0.010, 0.042, 0.12)
				col = shelf.lerp(mid_sea, smoothstep(0.0, 0.22, depth)).lerp(abyss, smoothstep(0.22, 1.0, depth))
			elif h > 0.56:
				# 山脉：深灰玄武岩 → 高海拔雪峰
				var m_t := clampf((h - 0.56) / 0.34, 0.0, 1.0)
				var rock := Color(0.34, 0.32, 0.30).lerp(Color(0.46, 0.44, 0.42), m_t)
				var snow_line := clampf(0.58 - abs_lat * 0.42, 0.14, 0.62)
				var snow_k := smoothstep(snow_line, snow_line + 0.26, m_t)
				col = rock.lerp(Color(0.84, 0.87, 0.91), snow_k)
			else:
				# 陆地：按纬度与湿度自然过渡（雨林/温带林/草原/旱漠/苔原）
				var forest := Color(0.095, 0.22, 0.125)
				var meadow := Color(0.175, 0.29, 0.155)
				var savanna := Color(0.32, 0.31, 0.185)
				var desert := Color(0.47, 0.39, 0.26)
				var tundra := Color(0.24, 0.27, 0.23)
				var biome_low := forest.lerp(meadow, smoothstep(0.25, 0.65, 1.0 - moist))
				var arid_k := smoothstep(0.14, 0.38, abs_lat) * (1.0 - smoothstep(0.45, 0.72, abs_lat)) * smoothstep(0.42, 0.78, 1.0 - moist)
				biome_low = biome_low.lerp(savanna.lerp(desert, arid_k), arid_k * 0.85)
				biome_low = biome_low.lerp(tundra, smoothstep(0.64, 0.88, abs_lat))
				# 沿海沙滩微过渡
				var coast_k := 1.0 - smoothstep(-0.14, -0.105, h)
				biome_low = biome_low.lerp(Color(0.42, 0.39, 0.29), coast_k * 0.55)
				# 高地过渡
				var high_col := Color(0.33, 0.30, 0.23).lerp(Color(0.41, 0.37, 0.30), clampf((h - 0.28) / 0.28, 0.0, 1.0))
				col = biome_low.lerp(high_col, smoothstep(0.22, 0.38, h))
				# 河道与河岸绿洲自然纤细过渡
				if h < 0.44 and rv < 0.036:
					var bank_k := 1.0 - smoothstep(0.016, 0.036, rv)
					col = col.lerp(Color(0.11, 0.26, 0.14), bank_k * 0.50)
					if rv < 0.016:
						var river_k := 1.0 - smoothstep(0.005, 0.016, rv)
						col = col.lerp(Color(0.045, 0.22, 0.42), 0.55 + 0.45 * river_k)
			# 极冠自然微冰反照率
			if abs_lat > 0.84 and h >= -0.14:
				col = col.lerp(Color(0.76, 0.82, 0.88), smoothstep(0.84, 0.96, abs_lat) * 0.75)
			img.set_pixel(px, py, col)
	return img


## 生成实时 6,534 块 128×128 气候外观贴图（R=覆冰/积雪，G=干旱/高温焦灼，B=降雨/降雪云层，A=文明灯光）。
func generate_climate_mask_image(p_buildings: Dictionary = {}, p_width: int = 256, p_height: int = 128) -> Image:
	var img := Image.create(p_width, p_height, false, Image.FORMAT_RGBA8)
	var lit_blocks: Dictionary = {}
	for bid in p_buildings:
		var b: Dictionary = p_buildings[bid]
		if not bool(b.get("damaged", false)) and bool(b.get("enabled", true)):
			var b_id := block_id_of(int(b["face"]), int(b["u"]), int(b["v"]))
			lit_blocks[b_id] = minf(1.0, float(lit_blocks.get(b_id, 0.0)) + 0.35)
	for py in p_height:
		var lat := (0.5 - (float(py) + 0.5) / float(p_height)) * PI
		var cos_lat := cos(lat)
		var sin_lat := sin(lat)
		for px in p_width:
			var lon := ((float(px) + 0.5) / float(p_width) - 0.5) * TAU
			var dir := Vector3(cos_lat * cos(lon), sin_lat, -cos_lat * sin(lon))
			var tc := dir_to_tile(dir)
			var b_id := block_id_of(tc.x, tc.y, tc.z)
			var blk: Dictionary = env_blocks[b_id]
			var temp := float(blk["temp_c"])
			var ice_r := clampf(float(blk["ice_m3"]) / maxf(1.0, float(blk["max_water_m3"]) * 0.7), 0.0, 1.0)
			if temp < -2.0:
				ice_r = maxf(ice_r, clampf((-temp - 2.0) / 36.0, 0.0, 0.95))
			var heat_g := clampf((temp - 36.0) / 55.0, 0.0, 1.0)
			var wx := str(blk["weather"])
			var cloud_b := 0.85 if (wx == "rain" or wx == "snow") else (0.15 if atmo_vapor_m3 > 7200000.0 else 0.0)
			var light_a := float(lit_blocks.get(b_id, 0.0))
			img.set_pixel(px, py, Color(ice_r, heat_g, cloud_b, light_a))
	return img


## 生成缺氧风格专业分析热力图纹理（R=归一化温度 -60~+120°C，G=对数归一化电离辐射，B=地表水态 0干/0.5冰/1液，A=区域调温网补偿）。
func generate_overlay_data_image(p_width: int = 256, p_height: int = 128) -> Image:
	var img := Image.create(p_width, p_height, false, Image.FORMAT_RGBA8)
	for py in p_height:
		var lat := (0.5 - (float(py) + 0.5) / float(p_height)) * PI
		var cos_lat := cos(lat)
		var sin_lat := sin(lat)
		for px in p_width:
			var lon := ((float(px) + 0.5) / float(p_width) - 0.5) * TAU
			var dir := Vector3(cos_lat * cos(lon), sin_lat, -cos_lat * sin(lon))
			var tc := dir_to_tile(dir)
			var b_id := block_id_of(tc.x, tc.y, tc.z)
			var blk: Dictionary = env_blocks[b_id]
			var temp_n := clampf((float(blk["temp_c"]) + 60.0) / 180.0, 0.0, 1.0)
			var rad_n := clampf(log(1.0 + maxf(0.0, float(blk["rad_msv"])) * 3.5) / 3.6, 0.0, 1.0)
			var ws := str(blk["water_state"])
			var water_n := 1.0 if ws == "liquid" else (0.52 if ws == "frozen" else 0.08)
			var therm_n := clampf(0.5 + float(blk.get("thermal_offset_c", 0.0)) / 60.0, 0.0, 1.0)
			img.set_pixel(px, py, Color(temp_n, rad_n, water_n, therm_n))
	return img


# ── 序列化 ─────────────────────────────────────────────

func to_dict() -> Dictionary:
	var blk_states: Array = []
	for blk in env_blocks:
		blk_states.append([
			snappedf(float(blk["temp_c"]), 0.1),
			snappedf(float(blk["rad_msv"]), 0.01),
			snappedf(float(blk["surface_water_m3"]), 1.0),
			snappedf(float(blk["ice_m3"]), 1.0),
			str(blk["water_state"]),
			str(blk["weather"]),
		])
	var dep_deltas: Dictionary = {}
	for tid in deposit_tiles:
		dep_deltas[str(tid)] = [int(deposit_tiles[tid]["kind"]), snappedf(float(deposit_tiles[tid]["tons"]), 0.1)]
	return {
		"seed": map_seed,
		"atmo_vapor_m3": atmo_vapor_m3,
		"blocks": blk_states,
		"deposit_tiles": dep_deltas,
	}


func from_dict(p_data: Dictionary) -> bool:
	if not p_data.has("seed"):
		return false
	generate(int(p_data["seed"]))
	atmo_vapor_m3 = float(p_data.get("atmo_vapor_m3", 1800000.0))
	var blk_states: Array = p_data.get("blocks", [])
	for i in mini(blk_states.size(), env_blocks.size()):
		var row: Array = blk_states[i]
		if row.size() >= 6:
			env_blocks[i]["temp_c"] = float(row[0])
			env_blocks[i]["rad_msv"] = float(row[1])
			env_blocks[i]["surface_water_m3"] = float(row[2])
			env_blocks[i]["ice_m3"] = float(row[3])
			env_blocks[i]["water_state"] = str(row[4])
			env_blocks[i]["weather"] = str(row[5])
	var dep_deltas: Dictionary = p_data.get("deposit_tiles", {})
	if not dep_deltas.is_empty():
		deposit_tiles.clear()
		for k in dep_deltas:
			var row: Array = dep_deltas[k]
			deposit_tiles[int(str(k))] = {"kind": int(row[0]), "tons": float(row[1])}
	climate_version += 1
	return true
