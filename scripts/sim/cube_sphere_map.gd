class_name CubeSphereMap
extends RefCounted
## v2.0 50km 浓缩半径 Cube-Sphere 无缝球面网格：
## - 基础建造格：1m × 1m（稀疏坐标 + 程序化地形，6 × 72,000 × 72,000 = 311 亿格）；
## - 气候与矿区勘探块：1,200m × 1,200m，恰好切分为 3×3 = 9 个 400m × 400m 矿藏子格；
## - 每面 60×60 气候块（72km × 72km），全球共 21,600 块（表面积 31,104 km²，等效半径 R = 49.75 km ≈ 50 km）；
## - 每 5×5 气候块（6km × 6km）构成 1 个操作大区，全球共 864 个大区；
## - 21,600 气候块采用 SoA 扁平数组存储，纯电磁频谱（固化大气透过率常数）+ 地形/积雪吸收与热辐射 + 4 邻块大气水平换热；
## - 内置五级软迷雾信息状态（地貌可见、数据未知 → 人体感知 → 探险快照 → 温度/辐射站定量 → 卫星全球点亮）。

const FACE_COUNT := 6
const SUBCELL_SIZE := 400
const SUBCELLS_PER_BLOCK_EDGE := 3
const BLOCK_SIZE := 1200                              # 1,200m × 1,200m 气候与矿区勘探块
const BLOCKS_PER_REGION_EDGE := 5                     # 5×5 气候块 = 6,000m × 6,000m 操作大区
const REGION_SIZE := BLOCK_SIZE * BLOCKS_PER_REGION_EDGE  # 6,000m
const REGIONS_PER_FACE_EDGE := 12                     # 每面 12×12 大区
const BLOCKS_PER_EDGE := REGIONS_PER_FACE_EDGE * BLOCKS_PER_REGION_EDGE  # 60
const FACE_SIZE := BLOCKS_PER_EDGE * BLOCK_SIZE       # 72,000m (72 km)
const TOTAL_TILES := 31104000000                      # 6 × 72,000 × 72,000
const TOTAL_BLOCKS := FACE_COUNT * BLOCKS_PER_EDGE * BLOCKS_PER_EDGE     # 21,600
const TOTAL_REGIONS := FACE_COUNT * REGIONS_PER_FACE_EDGE * REGIONS_PER_FACE_EDGE  # 864
const EQUIV_RADIUS_KM := 49.75

const TERRAIN_OCEAN := 0
const TERRAIN_RIVER := 1
const TERRAIN_PLAIN := 2
const TERRAIN_HIGHLAND := 3
const TERRAIN_MOUNTAIN := 4

const DEP_NONE := 0
const DEP_IRON := 1
const DEP_COPPER := 2
const DEP_SILICA := 3
const DEP_FUEL := 4
const DEP_RARE := 5

const DEP_ID_TO_KIND := {
	"iron_ore": DEP_IRON,
	"copper_ore": DEP_COPPER,
	"silica_ore": DEP_SILICA,
	"fuel": DEP_FUEL,
	"rare_nuclear_ore": DEP_RARE,
}
const DEP_KIND_TO_ID := {
	DEP_IRON: "iron_ore",
	DEP_COPPER: "copper_ore",
	DEP_SILICA: "silica_ore",
	DEP_FUEL: "fuel",
	DEP_RARE: "rare_nuclear_ore",
}

# 五级软迷雾信息状态
const INTEL_UNKNOWN := 0
const INTEL_HUMAN_QUAL := 1
const INTEL_EXPLORED_STALE := 2
const INTEL_MONITORED_TEMP := 3
const INTEL_MONITORED_FULL := 4
const INTEL_SATELLITE := 5

# 固化的大气波段透过率常数（当前不做动态大气衰减演化）
const ATMO_TRANS_IR := 0.78
const ATMO_TRANS_VIS := 0.84
const ATMO_TRANS_UV := 0.08
const ATMO_TRANS_X := 0.004
const STEFAN_BOLTZMANN := 5.670374419e-8

const WATER_DRY := 0
const WATER_FROZEN := 1
const WATER_LIQUID := 2

const WEATHER_CLEAR := 0
const WEATHER_RAIN := 1
const WEATHER_SNOW := 2
const WEATHER_DROUGHT := 3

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

# SoA 21,600 块 1,200m×1,200m 气候与情报数据（高性能扁平数组）
var blk_dir := PackedVector3Array()
var blk_lat_deg := PackedFloat32Array()
var blk_cos_lat := PackedFloat32Array()
var blk_land_frac := PackedFloat32Array()
var blk_river_hits := PackedByteArray()
var blk_albedo := PackedFloat32Array()
var blk_emissivity := PackedFloat32Array()
var blk_heat_cap := PackedFloat32Array()
var blk_temp_c := PackedFloat32Array()
var blk_temp_scratch := PackedFloat32Array()
var blk_rad_msv := PackedFloat32Array()
var blk_em_ir := PackedFloat32Array()
var blk_em_vis := PackedFloat32Array()
var blk_em_uv := PackedFloat32Array()
var blk_em_x := PackedFloat32Array()
var blk_max_water_m3 := PackedFloat32Array()
var blk_water_m3 := PackedFloat32Array()
var blk_ice_m3 := PackedFloat32Array()
var blk_water_state := PackedByteArray()
var blk_weather := PackedByteArray()
var blk_intel_state := PackedByteArray()
var blk_explored := PackedByteArray()
var blk_neighbors := PackedInt32Array()  # TOTAL_BLOCKS * 4

# 探险快照与历史记录：block_id -> {day, temp_c, rad_msv, water_state, weather}
var block_snapshots: Dictionary = {}
# 稀疏 3×3 矿藏子格开采剩余量：subcell_key -> tons（未修改的子格按确定性哈希动态计算）
var subcell_remaining: Dictionary = {}
# 首都与全球遥感状态
var capital_block_id: int = -1
var satellite_weather_active: bool = false
var satellite_survey_active: bool = false
var deep_radar_active: bool = false

# 文明长河前代遗迹：block_id -> {block_id, civ_number, name, durable_salvage, has_obs_archive, has_tech_fragments, durability, excavated}
var ruins: Dictionary = {}

# 864 个 6km×6km 操作大区元数据
var regions: Array = []

# 全球大气水汽池与宏观统计
var atmo_vapor_m3: float = 14000000.0
var atmo_vapor_cap_m3: float = 60000000.0
var global_rain_blocks: int = 0
var global_snow_blocks: int = 0
var global_frozen_blocks: int = 0
var global_dry_blocks: int = 0
var global_mean_temp_c: float = 15.0
var global_mean_rad_msv: float = 0.5
var climate_version: int = 0
var _climate_step_acc: float = 0.0
var _last_env_step_ms: float = 0.0


# ── Cube-Sphere 解析坐标（O(1) 双向投影与跨面步进，64 位整型安全） ──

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


static func block_id_of_tid(p_tid: int) -> int:
	var c := id_to_tile(p_tid)
	return block_id_of(c.x, c.y, c.z)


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


static func block_center_tid(p_block_id: int) -> int:
	var bc := block_coords(p_block_id)
	return tile_id(bc.x, bc.y * BLOCK_SIZE + BLOCK_SIZE / 2, bc.z * BLOCK_SIZE + BLOCK_SIZE / 2)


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


## 球面两点近似物理距离（单位：m，1 格 = 1m）。
static func tile_distance_meters(p_tid_a: int, p_tid_b: int) -> float:
	var ca := id_to_tile(p_tid_a)
	var cb := id_to_tile(p_tid_b)
	if ca.x == cb.x:
		return Vector2(float(ca.y - cb.y), float(ca.z - cb.z)).length()
	var da := tile_to_dir(ca.x, ca.y, ca.z)
	var db := tile_to_dir(cb.x, cb.y, cb.z)
	var ang := acos(clampf(da.dot(db), -1.0, 1.0))
	return ang * (EQUIV_RADIUS_KM * 1000.0)


static func tile_distance_approx(p_tid_a: int, p_tid_b: int) -> float:
	return tile_distance_meters(p_tid_a, p_tid_b)


# ── 确定性星球生成（21,600 气候块 + 864 大区） ────────────────

func generate(p_seed: int) -> void:
	map_seed = p_seed
	block_snapshots.clear()
	subcell_remaining.clear()
	regions.clear()
	capital_block_id = -1
	satellite_weather_active = false
	satellite_survey_active = false
	deep_radar_active = false
	ruins.clear()
	_climate_step_acc = 0.0

	var rng := RandomNumberGenerator.new()
	rng.seed = hash([p_seed, "cubesphere_50km_v2"])
	_off1 = Vector3(rng.randf_range(-10.0, 10.0), rng.randf_range(-10.0, 10.0), rng.randf_range(-10.0, 10.0))
	_off2 = Vector3(rng.randf_range(-10.0, 10.0), rng.randf_range(-10.0, 10.0), rng.randf_range(-10.0, 10.0))
	_off3 = Vector3(rng.randf_range(-10.0, 10.0), rng.randf_range(-10.0, 10.0), rng.randf_range(-10.0, 10.0))

	_init_soa_blocks_and_regions()
	climate_version += 1


func _sample_height_river(p_d: Vector3) -> Vector2:
	# 多倍频大陆架 + 山脊分形 + 自然蜿蜒河谷
	var a := sin(p_d.x * 2.4 + _off1.x) * cos(p_d.y * 2.1 + _off1.y) + sin(p_d.z * 2.7 + _off1.z) * 0.74
	var b := sin(p_d.x * 5.4 - p_d.z * 4.1 + _off2.x) * cos(p_d.y * 4.9 + _off2.y) * 0.42
	var ridge := 1.0 - absf(sin((p_d.x * 3.8 + p_d.y * 2.6) + _off3.x) * cos((p_d.z * 3.5 - p_d.x * 2.1) + _off3.y))
	var c := cos((p_d.x + p_d.y) * 11.4 + _off2.z) * sin((p_d.z - p_d.x) * 10.2) * 0.14
	var d_fine := sin(p_d.x * 23.0 + p_d.z * 19.0 + _off1.z) * cos(p_d.y * 21.0 - _off2.x) * 0.055
	var h := (a + b + c + d_fine) * 0.42 + (ridge - 0.55) * 0.24 + 0.08
	var warp := sin(p_d.x * 6.2 + p_d.y * 5.4 + _off3.z) * 0.16
	var rv := sin(p_d.x * 3.2 + p_d.z * 2.9 + _off3.x + warp) * 0.56 + cos(p_d.y * 3.6 - p_d.x * 2.6 + _off3.y - warp) * 0.44
	return Vector2(h, rv)


func _sample_terrain_at_dir(p_d: Vector3) -> int:
	var hr := _sample_height_river(p_d)
	var h := hr.x
	if h < -0.11:
		return TERRAIN_OCEAN
	if h > 0.54:
		return TERRAIN_MOUNTAIN
	if absf(hr.y) < 0.018 and h < 0.40:
		return TERRAIN_RIVER
	if h > 0.27:
		return TERRAIN_HIGHLAND
	return TERRAIN_PLAIN


func _init_soa_blocks_and_regions() -> void:
	atmo_vapor_m3 = 14000000.0
	blk_dir.resize(TOTAL_BLOCKS)
	blk_lat_deg.resize(TOTAL_BLOCKS)
	blk_cos_lat.resize(TOTAL_BLOCKS)
	blk_land_frac.resize(TOTAL_BLOCKS)
	blk_river_hits.resize(TOTAL_BLOCKS)
	blk_albedo.resize(TOTAL_BLOCKS)
	blk_emissivity.resize(TOTAL_BLOCKS)
	blk_heat_cap.resize(TOTAL_BLOCKS)
	blk_temp_c.resize(TOTAL_BLOCKS)
	blk_temp_scratch.resize(TOTAL_BLOCKS)
	blk_rad_msv.resize(TOTAL_BLOCKS)
	blk_em_ir.resize(TOTAL_BLOCKS)
	blk_em_vis.resize(TOTAL_BLOCKS)
	blk_em_uv.resize(TOTAL_BLOCKS)
	blk_em_x.resize(TOTAL_BLOCKS)
	blk_max_water_m3.resize(TOTAL_BLOCKS)
	blk_water_m3.resize(TOTAL_BLOCKS)
	blk_ice_m3.resize(TOTAL_BLOCKS)
	blk_water_state.resize(TOTAL_BLOCKS)
	blk_weather.resize(TOTAL_BLOCKS)
	blk_intel_state.resize(TOTAL_BLOCKS)
	blk_explored.resize(TOTAL_BLOCKS)
	blk_neighbors.resize(TOTAL_BLOCKS * 4)

	var inv_bpe := 2.0 / float(BLOCKS_PER_EDGE)
	var idx := 0
	for f in FACE_COUNT:
		var fn := FACE_NORMALS[f]
		var fr := FACE_RIGHTS[f]
		var fu := FACE_UPS[f]
		for bv in BLOCKS_PER_EDGE:
			var sv := (float(bv) + 0.5) * inv_bpe - 1.0
			var row_v := fn + fu * sv
			for bu in BLOCKS_PER_EDGE:
				var su := (float(bu) + 0.5) * inv_bpe - 1.0
				var d := (row_v + fr * su).normalized()
				var lat_rad := asin(clampf(d.y, -1.0, 1.0))
				var lat_deg := absf(rad_to_deg(lat_rad))
				var c_lat := cos(lat_rad)

				# 采样该 1,200m 气候块的地貌、河道与基础反照率/发射率/热容
				var river_hits := 0
				var ocean_hits := 0
				var mountain_hits := 0
				for sy in 2:
					for sx in 2:
						var sub_su := (float(bu) + 0.25 + 0.5 * float(sx)) * inv_bpe - 1.0
						var sub_sv := (float(bv) + 0.25 + 0.5 * float(sy)) * inv_bpe - 1.0
						var sd := (fn + fr * sub_su + fu * sub_sv).normalized()
						var t := _sample_terrain_at_dir(sd)
						if t == TERRAIN_RIVER:
							river_hits += 1
						elif t == TERRAIN_OCEAN:
							ocean_hits += 1
						elif t == TERRAIN_MOUNTAIN:
							mountain_hits += 1
				var land_frac := 1.0 - float(ocean_hits) * 0.25
				var base_albedo := lerpf(0.08, 0.24 + float(mountain_hits) * 0.03, land_frac)
				var base_emiss := lerpf(0.96, 0.91, land_frac)
				var h_cap := lerpf(320.0, 95.0, land_frac)  # 海洋热容远大于陆地
				var init_t := 26.0 * c_lat - 14.0 * (1.0 - c_lat)
				var max_w := float(maxi(10, river_hits * 28 + ocean_hits * 8)) * 320.0

				blk_dir[idx] = d
				blk_lat_deg[idx] = lat_deg
				blk_cos_lat[idx] = c_lat
				blk_land_frac[idx] = land_frac
				blk_river_hits[idx] = river_hits
				blk_albedo[idx] = base_albedo
				blk_emissivity[idx] = base_emiss
				blk_heat_cap[idx] = h_cap
				blk_temp_c[idx] = init_t
				blk_temp_scratch[idx] = init_t
				blk_rad_msv[idx] = 0.45
				blk_em_ir[idx] = 320.0 * maxf(0.15, c_lat)
				blk_em_vis[idx] = 360.0 * maxf(0.15, c_lat)
				blk_em_uv[idx] = 2.0 * maxf(0.15, c_lat)
				blk_em_x[idx] = 0.001
				blk_max_water_m3[idx] = max_w
				if init_t < -1.0:
					blk_water_m3[idx] = 0.0
					blk_ice_m3[idx] = max_w * 0.65
					blk_water_state[idx] = WATER_FROZEN
				else:
					blk_water_m3[idx] = max_w * 0.72
					blk_ice_m3[idx] = 0.0
					blk_water_state[idx] = WATER_LIQUID if (river_hits > 0 or land_frac < 0.95) else WATER_DRY
				blk_weather[idx] = WEATHER_CLEAR
				blk_intel_state[idx] = INTEL_UNKNOWN
				blk_explored[idx] = 0

				# 预计算 4 邻气候块索引（支持无缝跨面大气水平换热）
				var nb_base := idx * 4
				var b_u_center := bu * BLOCK_SIZE + BLOCK_SIZE / 2
				var b_v_center := bv * BLOCK_SIZE + BLOCK_SIZE / 2
				if bu + 1 < BLOCKS_PER_EDGE:
					blk_neighbors[nb_base] = idx + 1
				else:
					var tc := step_neighbor(f, b_u_center, b_v_center, BLOCK_SIZE, 0)
					blk_neighbors[nb_base] = block_id_of(tc.x, tc.y, tc.z)
				if bu - 1 >= 0:
					blk_neighbors[nb_base + 1] = idx - 1
				else:
					var tc := step_neighbor(f, b_u_center, b_v_center, -BLOCK_SIZE, 0)
					blk_neighbors[nb_base + 1] = block_id_of(tc.x, tc.y, tc.z)
				if bv + 1 < BLOCKS_PER_EDGE:
					blk_neighbors[nb_base + 2] = idx + BLOCKS_PER_EDGE
				else:
					var tc := step_neighbor(f, b_u_center, b_v_center, 0, BLOCK_SIZE)
					blk_neighbors[nb_base + 2] = block_id_of(tc.x, tc.y, tc.z)
				if bv - 1 >= 0:
					blk_neighbors[nb_base + 3] = idx - BLOCKS_PER_EDGE
				else:
					var tc := step_neighbor(f, b_u_center, b_v_center, 0, -BLOCK_SIZE)
					blk_neighbors[nb_base + 3] = block_id_of(tc.x, tc.y, tc.z)
				idx += 1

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
						land_sum += blk_land_frac[bid]
						river_sum += int(blk_river_hits[bid])
				regions.append({
					"id": rid,
					"name": "%s-%d%d大区" % [face_names[f], ru + 1, rv + 1],
					"face": f,
					"ru": ru,
					"rv": rv,
					"u0": u0,
					"v0": v0,
					"dir": cd,
					"land_frac": land_sum / float(BLOCKS_PER_REGION_EDGE * BLOCKS_PER_REGION_EDGE),
					"river_hits": river_sum,
				})


# ── 3×3 矿藏子格（400m×400m）确定性生成与有限开采 ────────────

static func subcell_key(p_block_id: int, p_su: int, p_sv: int) -> int:
	return (p_block_id * 3 + clampi(p_sv, 0, 2)) * 3 + clampi(p_su, 0, 2)


func get_subcell_at_tile(p_face: int, p_u: int, p_v: int) -> Dictionary:
	var bid := block_id_of(p_face, p_u, p_v)
	var su := clampi((p_u % BLOCK_SIZE) / SUBCELL_SIZE, 0, 2)
	var sv := clampi((p_v % BLOCK_SIZE) / SUBCELL_SIZE, 0, 2)
	return get_block_subcell(bid, su, sv)


func get_block_subcell(p_block_id: int, p_su: int, p_sv: int) -> Dictionary:
	var sk := subcell_key(p_block_id, p_su, p_sv)
	var kind := _deterministic_subcell_kind(p_block_id, p_su, p_sv)
	var init_tons := _deterministic_subcell_tons(p_block_id, p_su, p_sv, kind)
	var rem := float(subcell_remaining.get(sk, init_tons))
	var hidden := (kind == DEP_RARE and not deep_radar_active)
	return {
		"key": sk,
		"block_id": p_block_id,
		"su": p_su,
		"sv": p_sv,
		"kind": DEP_NONE if hidden else kind,
		"raw_kind": kind,
		"resource_id": "" if (hidden or kind == DEP_NONE) else str(DEP_KIND_TO_ID.get(kind, "")),
		"tons": 0.0 if hidden else rem,
		"initial_tons": init_tons,
		"hidden_deep": hidden,
	}


func get_block_mineral_grid(p_block_id: int) -> Array:
	var out: Array = []
	for sv in 3:
		for su in 3:
			out.append(get_block_subcell(p_block_id, su, sv))
	return out


func _deterministic_subcell_kind(p_block_id: int, p_su: int, p_sv: int) -> int:
	# 首都所在 1,200m 块保证具备铁、燃料、铜、硅砂四大基础前中期矿藏子格（确保无作弊冷启动绝不卡死）
	if p_block_id == capital_block_id:
		var idx := p_sv * 3 + p_su
		match idx:
			0: return DEP_IRON
			1: return DEP_FUEL
			2: return DEP_COPPER
			3: return DEP_SILICA
			4: return DEP_IRON
			5: return DEP_FUEL
			6: return DEP_COPPER
			7: return DEP_SILICA
			8: return DEP_RARE
	if p_block_id < 0 or p_block_id >= TOTAL_BLOCKS or blk_land_frac[p_block_id] < 0.25:
		return DEP_NONE
	var h := absi(hash([map_seed, p_block_id, p_su, p_sv, "ore3x3"])) % 100
	if h < 26:
		return DEP_NONE
	elif h < 48:
		return DEP_IRON
	elif h < 65:
		return DEP_FUEL
	elif h < 80:
		return DEP_COPPER
	elif h < 92:
		return DEP_SILICA
	else:
		return DEP_RARE


func _deterministic_subcell_tons(p_block_id: int, p_su: int, p_sv: int, p_kind: int) -> float:
	if p_kind == DEP_NONE:
		return 0.0
	var h := absi(hash([map_seed, p_block_id, p_su, p_sv, "tons"])) % 1000
	var f := float(h) / 1000.0
	match p_kind:
		DEP_IRON: return lerpf(5500.0, 14000.0, f)
		DEP_FUEL: return lerpf(4500.0, 12000.0, f)
		DEP_COPPER: return lerpf(4200.0, 11000.0, f)
		DEP_SILICA: return lerpf(4800.0, 12500.0, f)
		DEP_RARE: return lerpf(2800.0, 8200.0, f)
	return 0.0


func get_rect_deposit_kind(p_face: int, p_u: int, p_v: int, p_size: int) -> int:
	var cu := clampi(p_u + p_size / 2, 0, FACE_SIZE - 1)
	var cv := clampi(p_v + p_size / 2, 0, FACE_SIZE - 1)
	var sc := get_subcell_at_tile(p_face, cu, cv)
	if float(sc["tons"]) <= 0.01:
		return DEP_NONE
	return int(sc["kind"])


func get_rect_deposit_remaining(p_face: int, p_u: int, p_v: int, p_size: int, p_kind: int) -> float:
	var cu := clampi(p_u + p_size / 2, 0, FACE_SIZE - 1)
	var cv := clampi(p_v + p_size / 2, 0, FACE_SIZE - 1)
	var sc := get_subcell_at_tile(p_face, cu, cv)
	if int(sc["kind"]) != p_kind:
		return 0.0
	return float(sc["tons"])


func extract_deposit(p_face: int, p_u: int, p_v: int, p_size: int, p_kind: int, p_amount: float) -> float:
	var cu := clampi(p_u + p_size / 2, 0, FACE_SIZE - 1)
	var cv := clampi(p_v + p_size / 2, 0, FACE_SIZE - 1)
	var sc := get_subcell_at_tile(p_face, cu, cv)
	if int(sc["kind"]) != p_kind:
		return 0.0
	var rem := float(sc["tons"])
	if rem <= 0.0:
		return 0.0
	var take := minf(rem, p_amount)
	subcell_remaining[int(sc["key"])] = rem - take
	return take


# ── 五级软迷雾信息状态管理 ────────────────────────────────

func mark_capital_block(p_block_id: int) -> void:
	capital_block_id = p_block_id
	if p_block_id >= 0 and p_block_id < TOTAL_BLOCKS:
		blk_explored[p_block_id] = 1
		if blk_intel_state[p_block_id] < INTEL_HUMAN_QUAL:
			blk_intel_state[p_block_id] = INTEL_HUMAN_QUAL


func mark_block_explored(p_block_id: int, p_day: float) -> Dictionary:
	if p_block_id < 0 or p_block_id >= TOTAL_BLOCKS:
		return {}
	blk_explored[p_block_id] = 1
	if blk_intel_state[p_block_id] < INTEL_EXPLORED_STALE:
		blk_intel_state[p_block_id] = INTEL_EXPLORED_STALE
	var snap := {
		"day": p_day,
		"temp_c": blk_temp_c[p_block_id],
		"rad_msv": blk_rad_msv[p_block_id],
		"water_state": water_state_name(blk_water_state[p_block_id]),
		"weather": weather_name(blk_weather[p_block_id]),
	}
	block_snapshots[p_block_id] = snap
	climate_version += 1
	return snap


func refresh_intel_states(p_human_blocks: Dictionary, p_temp_blocks: Dictionary, p_rad_blocks: Dictionary) -> void:
	for i in TOTAL_BLOCKS:
		if satellite_weather_active:
			blk_intel_state[i] = INTEL_SATELLITE
			continue
		var has_t := p_temp_blocks.has(i)
		var has_r := p_rad_blocks.has(i)
		if has_t and has_r:
			blk_intel_state[i] = INTEL_MONITORED_FULL
		elif has_t:
			blk_intel_state[i] = INTEL_MONITORED_TEMP
		elif has_r:
			blk_intel_state[i] = INTEL_MONITORED_FULL
		elif blk_explored[i] != 0:
			blk_intel_state[i] = INTEL_EXPLORED_STALE
		elif i == capital_block_id or p_human_blocks.has(i):
			blk_intel_state[i] = INTEL_HUMAN_QUAL
		else:
			blk_intel_state[i] = INTEL_UNKNOWN


func is_block_explored(p_block_id: int) -> bool:
	if satellite_weather_active:
		return true
	return p_block_id >= 0 and p_block_id < TOTAL_BLOCKS and blk_explored[p_block_id] != 0


func has_quantitative_temp(p_block_id: int) -> bool:
	if p_block_id < 0 or p_block_id >= TOTAL_BLOCKS:
		return false
	var st := blk_intel_state[p_block_id]
	return st == INTEL_MONITORED_TEMP or st == INTEL_MONITORED_FULL or st == INTEL_SATELLITE


func has_quantitative_rad(p_block_id: int) -> bool:
	if p_block_id < 0 or p_block_id >= TOTAL_BLOCKS:
		return false
	var st := blk_intel_state[p_block_id]
	return st == INTEL_MONITORED_FULL or st == INTEL_SATELLITE


## v3 §23.4 人体定性温感 7 档编号：0极冷 / 1很冷 / 2冷 / 3适宜 / 4热 / 5很热 / 6极热
static func qualitative_temp_band_id(p_temp_c: float) -> int:
	if p_temp_c < -35.0:
		return 0
	elif p_temp_c < -15.0:
		return 1
	elif p_temp_c < 5.0:
		return 2
	elif p_temp_c <= 30.0:
		return 3
	elif p_temp_c <= 45.0:
		return 4
	elif p_temp_c <= 65.0:
		return 5
	return 6


static func qualitative_temp_band_name(p_band: int) -> String:
	const NAMES := ["极冷", "很冷", "冷", "适宜", "热", "很热", "极热"]
	return NAMES[clampi(p_band, 0, NAMES.size() - 1)]


static func qualitative_temp_label(p_temp_c: float) -> String:
	return qualitative_temp_band_name(qualitative_temp_band_id(p_temp_c))


## 河道气候块最大可取水流量（m³/天）与最大水力发电容量（kW）（v3 §16.2 / §17.2）
func get_block_river_water_cap_m3(p_block_id: int) -> float:
	if p_block_id < 0 or p_block_id >= TOTAL_BLOCKS:
		return 0.0
	var hits := int(blk_river_hits[p_block_id])
	if hits <= 0:
		return 0.0
	if blk_water_state[p_block_id] != WATER_LIQUID:
		return 0.0
	return 140.0 + float(hits) * 90.0


func get_block_river_hydro_cap_kw(p_block_id: int) -> float:
	if p_block_id < 0 or p_block_id >= TOTAL_BLOCKS:
		return 0.0
	var hits := int(blk_river_hits[p_block_id])
	if hits <= 0 or blk_water_state[p_block_id] != WATER_LIQUID:
		return 0.0
	return 260.0 + float(hits) * 160.0


## 前代遗迹（文明长河 v3 §21.4）
func add_predecessor_ruin(p_block_id: int, p_civ_number: int, p_name: String,
		p_durable_salvage: Dictionary, p_has_obs_archive: bool, p_has_tech_fragments: bool) -> void:
	if p_block_id < 0 or p_block_id >= TOTAL_BLOCKS:
		return
	ruins[p_block_id] = {
		"block_id": p_block_id,
		"civ_number": p_civ_number,
		"name": p_name,
		"durable_salvage": p_durable_salvage.duplicate(true),
		"has_obs_archive": p_has_obs_archive,
		"has_tech_fragments": p_has_tech_fragments,
		"durability": 1.0,
		"excavated": false,
	}


func get_ruin_at_block(p_block_id: int) -> Dictionary:
	return ruins.get(p_block_id, {})


func excavate_ruin(p_block_id: int) -> Dictionary:
	if not ruins.has(p_block_id):
		return {}
	var r: Dictionary = ruins[p_block_id]
	if bool(r.get("excavated", false)):
		return {}
	r["excavated"] = true
	var dur := clampf(float(r.get("durability", 1.0)), 0.15, 1.0)
	var out_salvage: Dictionary = {}
	for k in r.get("durable_salvage", {}):
		out_salvage[k] = snappedf(float(r["durable_salvage"][k]) * dur, 0.5)
	return {
		"name": str(r.get("name", "前代遗迹")),
		"civ_number": int(r.get("civ_number", 1)),
		"durable_salvage": out_salvage,
		"has_obs_archive": bool(r.get("has_obs_archive", false)),
		"has_tech_fragments": bool(r.get("has_tech_fragments", false)),
	}


func weather_ruins(p_dt_days: float) -> void:
	if ruins.is_empty():
		return
	var to_erase: Array[int] = []
	for bid in ruins:
		var r: Dictionary = ruins[bid]
		if bool(r.get("excavated", false)):
			continue
		var t := blk_temp_c[int(bid)]
		var wear := 0.0002 * p_dt_days
		if t > 85.0:
			wear += (t - 85.0) * 0.00004 * p_dt_days
		r["durability"] = float(r.get("durability", 1.0)) - wear
		if float(r["durability"]) <= 0.05:
			to_erase.append(int(bid))
	for bid in to_erase:
		ruins.erase(bid)


## 球面气候块 A* 寻路（供星球层干线规划与探险队路径评估使用）
func find_block_path(p_start_bid: int, p_end_bid: int, p_allow_ocean: bool = false, p_max_steps: int = 360) -> Array[int]:
	var out: Array[int] = []
	if p_start_bid < 0 or p_start_bid >= TOTAL_BLOCKS or p_end_bid < 0 or p_end_bid >= TOTAL_BLOCKS:
		return out
	if p_start_bid == p_end_bid:
		out.append(p_start_bid)
		return out
	var end_dir := blk_dir[p_end_bid]
	var open_list: Array[int] = [p_start_bid]
	var came_from: Dictionary = {p_start_bid: -1}
	var g_score: Dictionary = {p_start_bid: 0.0}
	var f_score: Dictionary = {p_start_bid: _block_heuristic(p_start_bid, end_dir)}
	var expanded := 0
	while not open_list.is_empty() and expanded < p_max_steps * 6:
		expanded += 1
		var best_idx := 0
		var best_f := float(f_score.get(open_list[0], 1e18))
		for i in range(1, open_list.size()):
			var fi := float(f_score.get(open_list[i], 1e18))
			if fi < best_f:
				best_f = fi
				best_idx = i
		var cur := open_list[best_idx]
		open_list.remove_at(best_idx)
		if cur == p_end_bid:
			var trace: Array[int] = []
			var node := cur
			while node >= 0:
				trace.append(node)
				node = int(came_from.get(node, -1))
			trace.reverse()
			return trace
		var cur_g := float(g_score.get(cur, 1e18))
		if cur_g > float(p_max_steps) * 3.0:
			continue
		var nb_base := cur * 4
		for k in 4:
			var nb := blk_neighbors[nb_base + k]
			var lf := blk_land_frac[nb]
			if not p_allow_ocean and lf < 0.08 and nb != p_end_bid:
				continue
			var step_cost := 1.0 if lf >= 0.45 else (1.8 if lf >= 0.08 else 3.2)
			var tentative_g := cur_g + step_cost
			if tentative_g < float(g_score.get(nb, 1e18)):
				came_from[nb] = cur
				g_score[nb] = tentative_g
				f_score[nb] = tentative_g + _block_heuristic(nb, end_dir)
				if not open_list.has(nb):
					open_list.append(nb)
	return out


func _block_heuristic(p_bid: int, p_end_dir: Vector3) -> float:
	var ang := acos(clampf(blk_dir[p_bid].dot(p_end_dir), -1.0, 1.0))
	return ang * (EQUIV_RADIUS_KM / 1.2)


## 区域温度预报扇形图（v3 §6.3）：按气候块纬度与海洋热惯性把集合预报映射为局部温度区间与危险日历
func compute_block_forecast_fan(p_block_id: int, p_forecast: Dictionary) -> Dictionary:
	var days: Array = p_forecast.get("days", [])
	var n := days.size()
	if p_block_id < 0 or p_block_id >= TOTAL_BLOCKS or n == 0:
		return {"days": [], "median": [], "p25": [], "p75": [], "p05": [], "p95": [], "danger_cold_20": 0.0, "danger_cold_40": 0.0, "danger_hot_45": 0.0, "danger_hot_70": 0.0}
	var lat_offset := (blk_cos_lat[p_block_id] - 0.72) * 26.0
	var inertia := clampf(1.0 - blk_land_frac[p_block_id], 0.0, 1.0) * 0.25
	var cur_t := blk_temp_c[p_block_id]
	var temps: Array = p_forecast.get("temperatures", [])
	var t_p25: Array = p_forecast.get("temp_p25", p_forecast.get("temp_mins", []))
	var t_p75: Array = p_forecast.get("temp_p75", p_forecast.get("temp_maxs", []))
	var t_p05: Array = p_forecast.get("temp_p05", p_forecast.get("temp_mins", []))
	var t_p95: Array = p_forecast.get("temp_p95", p_forecast.get("temp_maxs", []))
	var med_out: Array[float] = []
	var p25_out: Array[float] = []
	var p75_out: Array[float] = []
	var p05_out: Array[float] = []
	var p95_out: Array[float] = []
	var c20 := 0.0
	var c40 := 0.0
	var h45 := 0.0
	var h70 := 0.0
	var cur_m := cur_t
	for i in n:
		var raw_m := float(temps[i]) + lat_offset
		var raw_25 := float(t_p25[i]) + lat_offset if i < t_p25.size() else raw_m - 4.0
		var raw_75 := float(t_p75[i]) + lat_offset if i < t_p75.size() else raw_m + 4.0
		var raw_05 := float(t_p05[i]) + lat_offset if i < t_p05.size() else raw_m - 9.0
		var raw_95 := float(t_p95[i]) + lat_offset if i < t_p95.size() else raw_m + 9.0
		cur_m = lerpf(cur_m, raw_m, 0.45 - inertia)
		var shift := cur_m - raw_m
		var v25 := minf(cur_m, raw_25 + shift)
		var v75 := maxf(cur_m, raw_75 + shift)
		var v05 := minf(v25, raw_05 + shift)
		var v95 := maxf(v75, raw_95 + shift)
		med_out.append(snappedf(cur_m, 0.1))
		p25_out.append(snappedf(v25, 0.1))
		p75_out.append(snappedf(v75, 0.1))
		p05_out.append(snappedf(v05, 0.1))
		p95_out.append(snappedf(v95, 0.1))
		if i < 30:
			c20 = maxf(c20, _prob_below(v05, v25, cur_m, v75, v95, -20.0))
			c40 = maxf(c40, _prob_below(v05, v25, cur_m, v75, v95, -40.0))
			h45 = maxf(h45, _prob_above(v05, v25, cur_m, v75, v95, 45.0))
			h70 = maxf(h70, _prob_above(v05, v25, cur_m, v75, v95, 70.0))
	return {
		"block_id": p_block_id,
		"days": days.duplicate(),
		"median": med_out,
		"p25": p25_out,
		"p75": p75_out,
		"p05": p05_out,
		"p95": p95_out,
		"danger_cold_20": snappedf(c20, 0.01),
		"danger_cold_40": snappedf(c40, 0.01),
		"danger_hot_45": snappedf(h45, 0.01),
		"danger_hot_70": snappedf(h70, 0.01),
	}


static func _prob_below(p05: float, p25: float, p50: float, p75: float, p95: float, thresh: float) -> float:
	if thresh <= p05:
		return 0.0
	if thresh <= p25:
		return lerpf(0.05, 0.25, (thresh - p05) / maxf(0.1, p25 - p05))
	if thresh <= p50:
		return lerpf(0.25, 0.50, (thresh - p25) / maxf(0.1, p50 - p25))
	if thresh <= p75:
		return lerpf(0.50, 0.75, (thresh - p50) / maxf(0.1, p75 - p50))
	if thresh <= p95:
		return lerpf(0.75, 0.95, (thresh - p75) / maxf(0.1, p95 - p75))
	return 1.0


static func _prob_above(p05: float, p25: float, p50: float, p75: float, p95: float, thresh: float) -> float:
	return clampf(1.0 - _prob_below(p05, p25, p50, p75, p95, thresh), 0.0, 1.0)


# ── 21,600 块纯电磁波频谱气候求解（零 global_temp 混合！） ─────────

func step_environment(p_dt_days: float, p_sky_climate: Dictionary, _p_unused_thermal: Dictionary = {},
		p_em_sources: Array = [], p_attenuator_strength: float = 0.0) -> void:
	_climate_step_acc += p_dt_days
	if _climate_step_acc < 0.12 and climate_version > 1:
		return
	var dt := _climate_step_acc
	_climate_step_acc = 0.0

	var t0_usec := Time.get_ticks_usec()
	var nova_flux := float(p_sky_climate.get("nova_flux", 0.0))
	var nova_rad := float(p_sky_climate.get("nova_rad", 0.0))
	var atten := 1.0 - 0.80 * clampf(p_attenuator_strength, 0.0, 1.0)
	var vapor_ratio := clampf(atmo_vapor_m3 / maxf(1.0, atmo_vapor_cap_m3), 0.0, 1.0)
	var greenhouse := 1.56 + vapor_ratio * 0.28
	var inv_gh := 1.0 / greenhouse

	# 预提取恒星频谱源为局部变量，消除内层字典查找开销
	var src_count := p_em_sources.size()
	var src_dirs := PackedVector3Array()
	var src_ir := PackedFloat32Array()
	var src_vis := PackedFloat32Array()
	var src_uv := PackedFloat32Array()
	var src_x := PackedFloat32Array()
	src_dirs.resize(src_count)
	src_ir.resize(src_count)
	src_vis.resize(src_count)
	src_uv.resize(src_count)
	src_x.resize(src_count)
	for s in src_count:
		var src: Dictionary = p_em_sources[s]
		var fl := float(src["flux_wm2"])
		src_dirs[s] = src["dir"]
		src_ir[s] = fl * float(src["ir_frac"]) * ATMO_TRANS_IR
		src_vis[s] = fl * float(src["vis_frac"]) * ATMO_TRANS_VIS
		src_uv[s] = fl * float(src["uv_frac"]) * ATMO_TRANS_UV
		src_x[s] = fl * float(src["x_frac"]) * ATMO_TRANS_X

	# 拷贝当前温度以做对称 4 邻块水平大气热输运
	for i in TOTAL_BLOCKS:
		blk_temp_scratch[i] = blk_temp_c[i]

	global_rain_blocks = 0
	global_snow_blocks = 0
	global_frozen_blocks = 0
	global_dry_blocks = 0
	var temp_sum := 0.0
	var rad_sum := 0.0
	var dt_eff := minf(dt, 4.0)
	var adv_k := 3.6  # W/(m²·K) 邻块大气环流水平换热系数

	for i in TOTAL_BLOCKS:
		var n_dir := blk_dir[i]
		var c_lat := blk_cos_lat[i]
		var sw := blk_water_m3[i]
		var ice := blk_ice_m3[i]
		var max_w := blk_max_water_m3[i]
		var ice_frac := clampf(ice / maxf(1.0, max_w), 0.0, 1.0)

		# 1. 地形/冰雪差异化吸收（反照率）与自身热发射率
		var eff_albedo := lerpf(blk_albedo[i], 0.72, ice_frac * 0.78)
		var eff_emiss := lerpf(blk_emissivity[i], 0.97, ice_frac * 0.6)

		# 2. 纯电磁频谱接收（固化大气常数透过率，零全局单点温度混合）
		var e_ir := 0.0
		var e_vis := 0.0
		var e_uv := 0.0
		var e_x := 0.0
		for s in src_count:
			var cos_z := maxf(0.0, n_dir.dot(src_dirs[s]))
			# 30h 自转日均平滑 + 瞬时昼夜入射混合，保证极高倍速不抖动且保持真实纬向/昼夜梯度
			var insol := 0.24 * c_lat + 0.14 * cos_z
			e_ir += src_ir[s] * insol
			e_vis += src_vis[s] * insol
			e_uv += src_uv[s] * insol
			e_x += src_x[s] * insol
		if nova_flux > 0.001:
			e_ir += nova_flux * 220.0 * ATMO_TRANS_IR
			e_vis += nova_flux * 300.0 * ATMO_TRANS_VIS
			e_uv += nova_flux * 380.0 * ATMO_TRANS_UV
			e_x += nova_rad * 18.0 * ATMO_TRANS_X

		blk_em_ir[i] = e_ir
		blk_em_vis[i] = e_vis
		blk_em_uv[i] = e_uv
		blk_em_x[i] = e_x

		# 3. 真实能量平衡：吸收电磁频谱 - 自身热辐射(εσT⁴/温室) + 4 邻块水平大气换热
		var prev_t := blk_temp_scratch[i]
		var tk := maxf(45.0, prev_t + 273.15)
		var t2 := tk * tk
		var q_abs := (1.0 - eff_albedo) * (e_ir + e_vis + e_uv)
		var q_emit := eff_emiss * STEFAN_BOLTZMANN * t2 * t2 * inv_gh
		var nb_base := i * 4
		var nb_avg := 0.25 * (
			blk_temp_scratch[blk_neighbors[nb_base]]
			+ blk_temp_scratch[blk_neighbors[nb_base + 1]]
			+ blk_temp_scratch[blk_neighbors[nb_base + 2]]
			+ blk_temp_scratch[blk_neighbors[nb_base + 3]]
		)
		var q_adv := adv_k * (nb_avg - prev_t)
		var d_temp := clampf(((q_abs - q_emit + q_adv) / blk_heat_cap[i]) * dt_eff * 12.0, -28.0, 28.0)
		var local_temp := clampf(prev_t + d_temp, -210.0, 380.0)
		blk_temp_c[i] = local_temp
		temp_sum += local_temp

		# 4. 纯高能电磁频谱电离辐射（UV + Xγ，仅受轨道光学衰减阵列削减）
		var local_rad := maxf(0.05, (e_x * 280.0 + e_uv * 0.22) * atten)
		blk_rad_msv[i] = local_rad
		rad_sum += local_rad

		# 5. 自然水循环相变（蒸发入大气池 / 结冰 / 降雨降雪回补）
		var wx := WEATHER_CLEAR
		if local_temp > 34.0 and sw > 0.0:
			var evap := minf(sw, (local_temp - 32.0) * 12.0 * maxf(0.4, (e_vis + e_ir) / 360.0) * dt_eff)
			sw -= evap
			atmo_vapor_m3 = minf(atmo_vapor_cap_m3, atmo_vapor_m3 + evap)
			if local_temp > 46.0:
				wx = WEATHER_DROUGHT

		if local_temp < 0.0 and sw > 0.0:
			var freeze := minf(sw, (0.5 - local_temp) * 26.0 * dt_eff)
			sw -= freeze
			ice += freeze
		elif local_temp > 1.5 and ice > 0.0:
			var melt := minf(ice, (local_temp - 1.0) * 24.0 * dt_eff)
			ice -= melt
			sw = minf(max_w * 1.4, sw + melt)

		if vapor_ratio > 0.16 and local_temp < 30.0:
			var p_str := (vapor_ratio - 0.14) * clampf((32.0 - local_temp) / 36.0, 0.12, 1.2)
			var precip := minf(atmo_vapor_m3 * 0.00018, p_str * 180.0 * dt_eff)
			if precip > 0.8:
				atmo_vapor_m3 = maxf(0.0, atmo_vapor_m3 - precip)
				if local_temp >= 0.0:
					sw = minf(max_w * 1.35, sw + precip)
					wx = WEATHER_RAIN
					global_rain_blocks += 1
				else:
					ice = minf(max_w * 1.5, ice + precip)
					wx = WEATHER_SNOW
					global_snow_blocks += 1

		blk_water_m3[i] = sw
		blk_ice_m3[i] = ice
		blk_weather[i] = wx
		if sw > 20.0 and local_temp >= -0.5:
			blk_water_state[i] = WATER_LIQUID
		elif ice > 20.0:
			blk_water_state[i] = WATER_FROZEN
			global_frozen_blocks += 1
		else:
			blk_water_state[i] = WATER_DRY
			global_dry_blocks += 1

	global_mean_temp_c = temp_sum / float(TOTAL_BLOCKS)
	global_mean_rad_msv = rad_sum / float(TOTAL_BLOCKS)
	_last_env_step_ms = float(Time.get_ticks_usec() - t0_usec) * 0.001
	climate_version += 1


# ── 查询 API（程序化稀疏地块，O(1) 零内存占用） ──────────────

func get_terrain(p_face: int, p_u: int, p_v: int) -> int:
	if p_face < 0 or p_face >= FACE_COUNT or p_u < 0 or p_u >= FACE_SIZE or p_v < 0 or p_v >= FACE_SIZE:
		return TERRAIN_OCEAN
	return _sample_terrain_at_dir(tile_to_dir(p_face, p_u, p_v))


func is_buildable_tile(p_face: int, p_u: int, p_v: int) -> bool:
	var t := get_terrain(p_face, p_u, p_v)
	return t == TERRAIN_PLAIN or t == TERRAIN_HIGHLAND


## 高效矩形可建检查：支持从 1×1 到 1,000×1,000（按步长采样避免百万次循环）。
func is_rect_buildable(p_face: int, p_u: int, p_v: int, p_size: int) -> bool:
	if p_face < 0 or p_face >= FACE_COUNT or p_u < 0 or p_v < 0:
		return false
	if p_u + p_size > FACE_SIZE or p_v + p_size > FACE_SIZE:
		return false
	var step := maxi(1, p_size / 8)
	var v := 0
	while v < p_size:
		var u := 0
		while u < p_size:
			if not is_buildable_tile(p_face, p_u + u, p_v + v):
				return false
			u += step
		if not is_buildable_tile(p_face, p_u + p_size - 1, p_v + v):
			return false
		v += step
	for du in range(0, p_size, step):
		if not is_buildable_tile(p_face, p_u + du, p_v + p_size - 1):
			return false
	return is_buildable_tile(p_face, p_u + p_size - 1, p_v + p_size - 1)


func is_rect_adjacent_to_river(p_face: int, p_u: int, p_v: int, p_size: int) -> bool:
	# 检查建筑四边及 8m 河岸缓冲带内是否存在液态河道
	var step := maxi(1, p_size / 6)
	var pad := 6
	for du in range(-pad, p_size + pad, step):
		var top_nb := step_neighbor(p_face, p_u + du, p_v, 0, -pad)
		if get_terrain(top_nb.x, top_nb.y, top_nb.z) == TERRAIN_RIVER:
			return true
		var bot_nb := step_neighbor(p_face, p_u + du, p_v + p_size - 1, 0, pad)
		if get_terrain(bot_nb.x, bot_nb.y, bot_nb.z) == TERRAIN_RIVER:
			return true
	for dv in range(-pad, p_size + pad, step):
		var left_nb := step_neighbor(p_face, p_u, p_v + dv, -pad, 0)
		if get_terrain(left_nb.x, left_nb.y, left_nb.z) == TERRAIN_RIVER:
			return true
		var right_nb := step_neighbor(p_face, p_u + p_size - 1, p_v + dv, pad, 0)
		if get_terrain(right_nb.x, right_nb.y, right_nb.z) == TERRAIN_RIVER:
			return true
	return false


static func water_state_name(p_code: int) -> String:
	if p_code == WATER_LIQUID:
		return "liquid"
	elif p_code == WATER_FROZEN:
		return "frozen"
	return "dry"


static func weather_name(p_code: int) -> String:
	match p_code:
		WEATHER_RAIN: return "rain"
		WEATHER_SNOW: return "snow"
		WEATHER_DROUGHT: return "drought"
	return "clear"


func get_block_dict(p_block_id: int) -> Dictionary:
	if p_block_id < 0 or p_block_id >= TOTAL_BLOCKS:
		return {}
	var bc := block_coords(p_block_id)
	return {
		"id": p_block_id,
		"face": bc.x,
		"bu": bc.y,
		"bv": bc.z,
		"dir": blk_dir[p_block_id],
		"lat_deg": blk_lat_deg[p_block_id],
		"land_frac": blk_land_frac[p_block_id],
		"river_hits": int(blk_river_hits[p_block_id]),
		"albedo": blk_albedo[p_block_id],
		"temp_c": blk_temp_c[p_block_id],
		"rad_msv": blk_rad_msv[p_block_id],
		"em_ir_wm2": blk_em_ir[p_block_id],
		"em_vis_wm2": blk_em_vis[p_block_id],
		"em_uv_wm2": blk_em_uv[p_block_id],
		"em_xray_wm2": blk_em_x[p_block_id],
		"surface_water_m3": blk_water_m3[p_block_id],
		"ice_m3": blk_ice_m3[p_block_id],
		"max_water_m3": blk_max_water_m3[p_block_id],
		"water_state": water_state_name(blk_water_state[p_block_id]),
		"weather": weather_name(blk_weather[p_block_id]),
		"intel_state": int(blk_intel_state[p_block_id]),
		"explored": blk_explored[p_block_id] != 0 or satellite_weather_active,
		"snapshot": block_snapshots.get(p_block_id, {}),
	}


func get_block_at(p_face: int, p_u: int, p_v: int) -> Dictionary:
	return get_block_dict(block_id_of(p_face, p_u, p_v))


func get_region(p_region_id: int) -> Dictionary:
	return regions[p_region_id] if p_region_id >= 0 and p_region_id < regions.size() else {}


func get_region_at_tile(p_tid: int) -> Dictionary:
	var c := id_to_tile(p_tid)
	return get_region(region_id_of(c.x, c.y, c.z))


func get_tile_temp_c(p_tid: int) -> float:
	var bid := block_id_of_tid(p_tid)
	return blk_temp_c[bid] if bid >= 0 and bid < TOTAL_BLOCKS else 18.0


func get_tile_rad_msv(p_tid: int) -> float:
	var bid := block_id_of_tid(p_tid)
	return blk_rad_msv[bid] if bid >= 0 and bid < TOTAL_BLOCKS else 0.4


func get_tile_vis_wm2(p_tid: int) -> float:
	var bid := block_id_of_tid(p_tid)
	return blk_em_vis[bid] if bid >= 0 and bid < TOTAL_BLOCKS else 320.0


func describe_tile(p_tid: int) -> Dictionary:
	var c := id_to_tile(p_tid)
	var t := get_terrain(c.x, c.y, c.z)
	var bid := block_id_of(c.x, c.y, c.z)
	var rid := region_id_of(c.x, c.y, c.z)
	var t_names := ["海洋", "河道", "平原", "高地", "山脉"]
	var intel := int(blk_intel_state[bid])
	var explored := is_block_explored(bid)
	var sc := get_subcell_at_tile(c.x, c.y, c.z)
	var dep_names := {DEP_NONE: "无", DEP_IRON: "铁矿脉", DEP_COPPER: "铜矿脉", DEP_SILICA: "硅砂石英脉", DEP_FUEL: "燃料矿脉", DEP_RARE: "稀土重核矿"}
	var has_t := has_quantitative_temp(bid)
	var has_r := has_quantitative_rad(bid)
	var snap: Dictionary = block_snapshots.get(bid, {})
	return {
		"tile_id": p_tid,
		"face": c.x, "u": c.y, "v": c.z,
		"block_id": bid,
		"region_id": rid,
		"region_name": str(get_region(rid).get("name", "")),
		"terrain": t,
		"terrain_name": t_names[clampi(t, 0, t_names.size() - 1)],
		"buildable": t == TERRAIN_PLAIN or t == TERRAIN_HIGHLAND,
		"intel_state": intel,
		"explored": explored,
		"has_quant_temp": has_t,
		"has_quant_rad": has_r,
		"deposit_kind": int(sc["kind"]) if explored else DEP_NONE,
		"deposit_name": str(dep_names.get(int(sc["kind"]), "无")) if explored else "未勘探（需探险中心）",
		"deposit_tons": float(sc["tons"]) if explored else 0.0,
		"temp_c": blk_temp_c[bid],
		"temp_qual": qualitative_temp_label(blk_temp_c[bid]),
		"rad_msv": blk_rad_msv[bid],
		"em_ir_wm2": blk_em_ir[bid],
		"em_vis_wm2": blk_em_vis[bid],
		"em_uv_wm2": blk_em_uv[bid],
		"em_xray_wm2": blk_em_x[bid],
		"water_state": water_state_name(blk_water_state[bid]),
		"weather": weather_name(blk_weather[bid]),
		"surface_water_m3": blk_water_m3[bid],
		"ice_m3": blk_ice_m3[bid],
		"near_river": is_rect_adjacent_to_river(c.x, c.y, c.z, 12),
		"snapshot": snap,
	}


func get_start_candidates(p_count: int = 3) -> Array[int]:
	var scored: Array = []
	for reg in regions:
		if float(reg["land_frac"]) < 0.60:
			continue
		var f := int(reg["face"])
		var u := int(reg["u0"]) + REGION_SIZE / 2
		var v := int(reg["v0"]) + REGION_SIZE / 2
		if not is_rect_buildable(f, u - 60, v - 60, 120):
			continue
		var d: Vector3 = reg["dir"]
		var lat_deg := absf(rad_to_deg(asin(clampf(d.y, -1.0, 1.0))))
		var sc := (55.0 - lat_deg) + float(reg["land_frac"]) * 35.0 + float(mini(10, int(reg["river_hits"]))) * 8.0
		scored.append({"tid": tile_id(f, u, v), "score": sc, "dir": d})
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
		if far_ok:
			out.append(int(item["tid"]))
			dirs.append(d)
			if out.size() >= p_count:
				break
	if out.is_empty():
		for f in FACE_COUNT:
			for v in range(3600, FACE_SIZE - 3600, 6000):
				for u in range(3600, FACE_SIZE - 3600, 6000):
					if is_rect_buildable(f, u - 40, v - 40, 80):
						out.append(tile_id(f, u, v))
						if out.size() >= p_count:
							return out
	return out


## 生成写实卫星级星球地表贴图（RGBA8：RGB=自然生态反照率，A=纯海洋掩码，彻底修复河道反光镜面 Bug！）。
func generate_albedo_image(p_width: int = 1536, p_height: int = 768) -> Image:
	var img := Image.create(p_width, p_height, false, Image.FORMAT_RGBA8)
	for py in p_height:
		var lat := (0.5 - (float(py) + 0.5) / float(p_height)) * PI
		var abs_lat := absf(lat) / (PI * 0.5)
		var cos_lat := cos(lat)
		var sin_lat := sin(lat)
		for px in p_width:
			var lon := ((float(px) + 0.5) / float(p_width) - 0.5) * TAU
			var dir := Vector3(cos_lat * cos(lon), sin_lat, -cos_lat * sin(lon))
			var hr := _sample_height_river(dir)
			var h := hr.x
			var rv := absf(hr.y)
			var moist := 0.5 + 0.5 * sin(dir.x * 4.3 - dir.z * 3.9 + _off3.z) * cos(dir.y * 4.8 + _off1.x)
			var col: Color
			var ocean_a := 0.0
			if h < -0.11:
				ocean_a = 1.0
				var depth := clampf((-0.11 - h) / 0.52, 0.0, 1.0)
				var shelf := Color(0.065, 0.25, 0.40)
				var mid_sea := Color(0.024, 0.11, 0.24)
				var abyss := Color(0.012, 0.048, 0.13)
				col = shelf.lerp(mid_sea, smoothstep(0.0, 0.24, depth)).lerp(abyss, smoothstep(0.24, 1.0, depth))
			elif h > 0.54:
				var m_t := clampf((h - 0.54) / 0.34, 0.0, 1.0)
				var rock := Color(0.32, 0.30, 0.29).lerp(Color(0.46, 0.43, 0.40), m_t)
				var snow_line := clampf(0.56 - abs_lat * 0.40, 0.14, 0.60)
				var snow_k := smoothstep(snow_line, snow_line + 0.26, m_t)
				col = rock.lerp(Color(0.86, 0.90, 0.94), snow_k)
			else:
				var forest := Color(0.09, 0.21, 0.12)
				var meadow := Color(0.18, 0.29, 0.15)
				var savanna := Color(0.34, 0.32, 0.19)
				var desert := Color(0.50, 0.41, 0.27)
				var tundra := Color(0.24, 0.27, 0.24)
				var biome_low := forest.lerp(meadow, smoothstep(0.25, 0.65, 1.0 - moist))
				var arid_k := smoothstep(0.14, 0.38, abs_lat) * (1.0 - smoothstep(0.45, 0.72, abs_lat)) * smoothstep(0.42, 0.78, 1.0 - moist)
				biome_low = biome_low.lerp(savanna.lerp(desert, arid_k), arid_k * 0.85)
				biome_low = biome_low.lerp(tundra, smoothstep(0.62, 0.86, abs_lat))
				var coast_k := 1.0 - smoothstep(-0.11, -0.075, h)
				biome_low = biome_low.lerp(Color(0.44, 0.40, 0.30), coast_k * 0.50)
				var high_col := Color(0.34, 0.30, 0.23).lerp(Color(0.43, 0.39, 0.31), clampf((h - 0.27) / 0.27, 0.0, 1.0))
				col = biome_low.lerp(high_col, smoothstep(0.20, 0.36, h))
				# 纤细自然河谷（ocean_a 保持 0.0，绝不出现镜面金属条！）
				if h < 0.40 and rv < 0.026:
					var bank_k := 1.0 - smoothstep(0.011, 0.026, rv)
					col = col.lerp(Color(0.10, 0.24, 0.13), bank_k * 0.45)
					if rv < 0.011:
						var river_k := 1.0 - smoothstep(0.003, 0.011, rv)
						col = col.lerp(Color(0.07, 0.21, 0.28), 0.48 + 0.42 * river_k)
			if abs_lat > 0.84 and h >= -0.11:
				col = col.lerp(Color(0.78, 0.84, 0.90), smoothstep(0.84, 0.96, abs_lat) * 0.78)
			col.a = ocean_a
			img.set_pixel(px, py, col)
	return img


## 生成实时气候外观贴图（软迷雾感知：仅已监测/卫星区域呈现动态覆冰与干旱，未监测区域仅保持基础云带）。
func generate_climate_mask_image(p_buildings: Dictionary = {}, p_width: int = 320, p_height: int = 160) -> Image:
	var img := Image.create(p_width, p_height, false, Image.FORMAT_RGBA8)
	var lit_blocks: Dictionary = {}
	for bid in p_buildings:
		var b: Dictionary = p_buildings[bid]
		if not bool(b.get("damaged", false)) and bool(b.get("enabled", true)) and not bool(b.get("under_construction", false)):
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
			var intel := blk_intel_state[b_id]
			var show_dyn := intel >= INTEL_MONITORED_TEMP or b_id == capital_block_id
			var ice_r := 0.0
			var heat_g := 0.0
			var cloud_b := 0.16 if atmo_vapor_m3 > 12000000.0 else 0.08
			if show_dyn:
				var temp := blk_temp_c[b_id]
				ice_r = clampf(blk_ice_m3[b_id] / maxf(1.0, blk_max_water_m3[b_id] * 0.7), 0.0, 1.0)
				if temp < -2.0:
					ice_r = maxf(ice_r, clampf((-temp - 2.0) / 36.0, 0.0, 0.95))
				heat_g = clampf((temp - 36.0) / 55.0, 0.0, 1.0)
				var wx := blk_weather[b_id]
				cloud_b = 0.85 if (wx == WEATHER_RAIN or wx == WEATHER_SNOW) else cloud_b
			var light_a := float(lit_blocks.get(b_id, 0.0))
			img.set_pixel(px, py, Color(ice_r, heat_g, cloud_b, light_a))
	return img


## 生成软迷雾专业热力图纹理（R=归一化温度，G=辐射，B=水态，A=有效观测覆盖掩码[0未监测/0.5仅勘探快照/1实时监测]）。
func generate_overlay_data_image(p_width: int = 320, p_height: int = 160) -> Image:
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
			var intel := blk_intel_state[b_id]
			var temp_v := blk_temp_c[b_id]
			var rad_v := blk_rad_msv[b_id]
			var ws := blk_water_state[b_id]
			var cov_a := 0.0
			if intel >= INTEL_MONITORED_TEMP:
				cov_a = 1.0
			elif intel == INTEL_EXPLORED_STALE and block_snapshots.has(b_id):
				var snap: Dictionary = block_snapshots[b_id]
				temp_v = float(snap.get("temp_c", temp_v))
				rad_v = float(snap.get("rad_msv", rad_v))
				cov_a = 0.55
			var temp_n := clampf((temp_v + 60.0) / 180.0, 0.0, 1.0)
			var rad_n := clampf(log(1.0 + maxf(0.0, rad_v) * 3.5) / 3.6, 0.0, 1.0)
			var water_n := 1.0 if ws == WATER_LIQUID else (0.52 if ws == WATER_FROZEN else 0.08)
			img.set_pixel(px, py, Color(temp_n, rad_n, water_n, cov_a))
	return img


# ── 序列化（紧凑存储：仅存关键气候变化块与已勘探/开采增量） ──────

func to_dict() -> Dictionary:
	var explored_ids: Array = []
	var snaps_out: Dictionary = {}
	for i in TOTAL_BLOCKS:
		if blk_explored[i] != 0:
			explored_ids.append(i)
	for k in block_snapshots:
		snaps_out[str(k)] = block_snapshots[k]
	var sub_out: Dictionary = {}
	for sk in subcell_remaining:
		sub_out[str(sk)] = snappedf(float(subcell_remaining[sk]), 0.1)
	# 稀疏量化温度与水冰采样（每 4 块或已探索块记录，兼顾精度与毫秒级存读档速度）
	var temp_q := PackedInt32Array()
	temp_q.resize(TOTAL_BLOCKS)
	for i in TOTAL_BLOCKS:
		temp_q[i] = int(roundf(blk_temp_c[i] * 10.0))
	var ruins_out: Dictionary = {}
	for rk in ruins:
		ruins_out[str(rk)] = ruins[rk]
	return {
		"seed": map_seed,
		"atmo_vapor_m3": atmo_vapor_m3,
		"capital_block_id": capital_block_id,
		"satellite_weather_active": satellite_weather_active,
		"satellite_survey_active": satellite_survey_active,
		"deep_radar_active": deep_radar_active,
		"explored_ids": explored_ids,
		"block_snapshots": snaps_out,
		"subcell_remaining": sub_out,
		"ruins": ruins_out,
		"temp_q": Array(temp_q),
	}


func from_dict(p_data: Dictionary) -> bool:
	if not p_data.has("seed"):
		return false
	generate(int(p_data["seed"]))
	atmo_vapor_m3 = float(p_data.get("atmo_vapor_m3", 14000000.0))
	capital_block_id = int(p_data.get("capital_block_id", -1))
	satellite_weather_active = bool(p_data.get("satellite_weather_active", false))
	satellite_survey_active = bool(p_data.get("satellite_survey_active", false))
	deep_radar_active = bool(p_data.get("deep_radar_active", false))
	for bid in p_data.get("explored_ids", []):
		var i := int(bid)
		if i >= 0 and i < TOTAL_BLOCKS:
			blk_explored[i] = 1
			blk_intel_state[i] = INTEL_EXPLORED_STALE
	block_snapshots.clear()
	for k in p_data.get("block_snapshots", {}):
		block_snapshots[int(str(k))] = p_data["block_snapshots"][k]
	subcell_remaining.clear()
	for k in p_data.get("subcell_remaining", {}):
		subcell_remaining[int(str(k))] = float(p_data["subcell_remaining"][k])
	ruins.clear()
	for k in p_data.get("ruins", {}):
		ruins[int(str(k))] = p_data["ruins"][k]
	var tq: Array = p_data.get("temp_q", [])
	for i in mini(tq.size(), TOTAL_BLOCKS):
		blk_temp_c[i] = float(int(tq[i])) * 0.1
	climate_version += 1
	return true
