extends Control
## v2.0 3D Cube-Sphere 50km 真实尺度星球与原点偏移微操视图：
## - 星球半径 PLANET_RADIUS = 5000.0（1 世界单位 ≈ 10m），承载 21,600 块 1,200m 区块（864 大区，311 亿 1m×1m 地块）；
## - 区域锁定启用浮心原点偏移（Origin Shift），1m 街区微操零 float32 抖动，1000×1000 巨型奇观与 4×4 设施同屏精准对齐；
## - 严格 RGBA8 海洋遮罩（彻底根除河流镜面金属条纹）+ 程序化微地形法线起伏 + 1m/10m/100m/400m/1200m 十进制平滑分级网格；
## - 软黑雾信息覆盖层（未监测区域呈现航天斜纹盲区，已勘探呈陈旧快照，已建站/卫星呈实时缺氧风热力图）。

signal tile_hovered(tile_id: int)
signal hover_precheck_changed(info: Dictionary)
signal tile_clicked(tile_id: int)
signal infra_drag_completed(start_tid: int, end_tid: int)
signal building_clicked(building_id: int)
signal infra_tile_clicked(tile_id: int)
signal expedition_clicked(expedition_id: int)
signal region_beacon_clicked(region_uid: int)
signal region_double_clicked(region_id: int)
signal region_lock_changed(region_id: int)
signal empty_clicked()

const CubeSphereMapScript = preload("res://scripts/sim/cube_sphere_map.gd")
const BuildingModelsScript = preload("res://scripts/rendering/building_models.gd")

const PLANET_RADIUS := 5000.0
const SKY_RADIUS := 95000.0
const MIN_REGION_ALT := 2.2
const MAX_REGION_ALT := 620.0    # 锁定区域内最高可俯瞰整个 6km×6km（5×5区块）大区
const MIN_GLOBAL_ALT := 1800.0   # 全球宏观轨道最低安全高度
const DEFAULT_ALTITUDE := 7200.0
const MAX_GLOBAL_ALT := 15000.0
const REGION_PAN_LIMIT := 420.0  # 覆盖 6km×6km 大区
const DRAG_THRESHOLD_PX := 6.0

const OVERLAY_MODE_IDS := {
	"normal": 0,
	"power": 1,
	"water": 2,
	"thermal": 3,
	"radiation": 4,
	"logistics": 5,
	"comm": 6,
	"margin": 0,
}

const PLANET_SHADER_CODE := """
shader_type spatial;
render_mode diffuse_burley, specular_schlick_ggx;

uniform sampler2D albedo_tex : source_color, filter_linear;
uniform sampler2D climate_tex : filter_linear;
uniform sampler2D overlay_tex : filter_linear;
uniform int overlay_mode = 0;
uniform float show_build_grid = 0.0;
uniform float s_rad = 0.0;
uniform float anim_time = 0.0;
uniform float cam_alt = 7200.0;
uniform float region_locked = 0.0;
uniform int hover_valid = 0;
uniform vec3 hover_dir = vec3(0.0, 1.0, 0.0);
uniform float hover_radius_deg = 0.04;

varying vec3 v_dir;

float hash3(vec3 p) {
	p = fract(p * 0.3183099 + vec3(0.11, 0.17, 0.23));
	p *= 17.0;
	return fract(p.x * p.y * p.z * (p.x + p.y + p.z));
}

float noise3(vec3 x) {
	vec3 i = floor(x);
	vec3 f = fract(x);
	f = f * f * (3.0 - 2.0 * f);
	float n000 = hash3(i + vec3(0.0, 0.0, 0.0));
	float n100 = hash3(i + vec3(1.0, 0.0, 0.0));
	float n010 = hash3(i + vec3(0.0, 1.0, 0.0));
	float n110 = hash3(i + vec3(1.0, 1.0, 0.0));
	float n001 = hash3(i + vec3(0.0, 0.0, 1.0));
	float n101 = hash3(i + vec3(1.0, 0.0, 1.0));
	float n011 = hash3(i + vec3(0.0, 1.0, 1.0));
	float n111 = hash3(i + vec3(1.0, 1.0, 1.0));
	float nx00 = mix(n000, n100, f.x);
	float nx10 = mix(n010, n110, f.x);
	float nx01 = mix(n001, n101, f.x);
	float nx11 = mix(n011, n111, f.x);
	float nxy0 = mix(nx00, nx10, f.y);
	float nxy1 = mix(nx01, nx11, f.y);
	return mix(nxy0, nxy1, f.z);
}

float fbm3(vec3 p) {
	float v = 0.0;
	float a = 0.52;
	for (int i = 0; i < 3; i++) {
		v += a * noise3(p);
		p = p * 2.07 + vec3(13.1, 7.7, 19.3);
		a *= 0.48;
	}
	return v;
}

float grid_line(vec2 coord, float thickness) {
	vec2 f = abs(fract(coord - 0.5) - 0.5);
	vec2 df = max(fwidth(coord), vec2(0.00015));
	vec2 line = smoothstep(df * (thickness + 0.85), df * max(0.22, thickness - 0.45), f);
	return max(line.x, line.y);
}

vec3 thermal_ramp(float t) {
	vec3 c0 = vec3(0.08, 0.16, 0.72);
	vec3 c1 = vec3(0.14, 0.68, 0.96);
	vec3 c2 = vec3(0.20, 0.82, 0.42);
	vec3 c3 = vec3(0.96, 0.86, 0.22);
	vec3 c4 = vec3(0.98, 0.42, 0.14);
	vec3 c5 = vec3(0.94, 0.12, 0.18);
	if (t < 0.33) return mix(c0, c1, t / 0.33);
	if (t < 0.46) return mix(c1, c2, (t - 0.33) / 0.13);
	if (t < 0.58) return mix(c2, c3, (t - 0.46) / 0.12);
	if (t < 0.76) return mix(c3, c4, (t - 0.58) / 0.18);
	return mix(c4, c5, clamp((t - 0.76) / 0.24, 0.0, 1.0));
}

vec3 radiation_ramp(float r) {
	vec3 r0 = vec3(0.05, 0.14, 0.16);
	vec3 r1 = vec3(0.16, 0.66, 0.28);
	vec3 r2 = vec3(0.76, 0.96, 0.18);
	vec3 r3 = vec3(0.88, 0.22, 0.96);
	if (r < 0.30) return mix(r0, r1, r / 0.30);
	if (r < 0.65) return mix(r1, r2, (r - 0.30) / 0.35);
	return mix(r2, r3, clamp((r - 0.65) / 0.35, 0.0, 1.0));
}

void vertex() {
	v_dir = normalize(VERTEX);
}

void fragment() {
	vec3 d = normalize(v_dir);
	float lat = asin(clamp(d.y, -1.0, 1.0));
	float lat_deg = abs(degrees(lat));
	float lon = atan(-d.z, d.x);
	vec2 uv = vec2(fract(lon / 6.28318530718 + 0.5), clamp(0.5 - lat / 3.14159265359, 0.001, 0.999));

	vec4 albedo_sample = texture(albedo_tex, uv);
	vec3 base = albedo_sample.rgb;
	// 显式海洋遮罩（来自 albedo_tex.a），根除内陆河流金属反光条纹
	float is_ocean = smoothstep(0.35, 0.75, albedo_sample.a);

	vec4 clim = texture(climate_tex, uv);
	vec4 ov_data = texture(overlay_tex, uv);
	float ice_v = clim.r;
	float heat_v = clim.g;
	float cloud_v = clim.b;
	float city_v = clim.a;

	// 多尺度微地形纹理 + 地表土壤/岩层微观细节（微距不糊成一片）
	float macro_n = fbm3(d * 34.0);
	float mid_n = fbm3(d * 280.0);
	float micro_n = fbm3(d * 2600.0);
	float grit_n = noise3(d * 18000.0);
	float close_k = smoothstep(140.0, 14.0, cam_alt);

	// 地形起伏伪立体阴影（坡度微调）
	float h_field = macro_n * 0.55 + mid_n * 0.30 + micro_n * 0.15;
	float relief_shade = clamp(1.0 + (dFdx(h_field) - dFdy(h_field)) * mix(16.0, 6.0, close_k), 0.78, 1.24);
	float detail_k = mix(0.84, 1.16, macro_n * 0.40 + mid_n * 0.32 + micro_n * 0.28);
	detail_k *= mix(1.0, mix(0.88, 1.14, grit_n), close_k);

	vec3 soil_tint = mix(base * 0.92, base * vec3(1.08, 1.03, 0.94), smoothstep(0.35, 0.75, micro_n));
	vec3 land_tex = mix(base, soil_tint, close_k * 0.65) * detail_k * relief_shade;
	vec3 sea_tex = base * mix(0.90, 1.10, fbm3(d * 110.0 + vec3(anim_time * 0.025, 0.0, -anim_time * 0.018)));
	base = mix(land_tex, sea_tex, is_ocean);

	// 动态雪盖/焦土演化
	float snow_noise = clamp(ice_v + (macro_n - 0.45) * 0.22, 0.0, 1.0);
	vec3 snow_col = mix(vec3(0.76, 0.84, 0.92), vec3(0.94, 0.97, 1.0), snow_noise);
	base = mix(base, snow_col, smoothstep(0.12, 0.72, snow_noise) * 0.88);

	vec3 parched = mix(base, vec3(0.56, 0.29, 0.13) * mix(0.85, 1.15, micro_n), heat_v * 0.74);
	vec3 boiled_sea = mix(base, vec3(0.06, 0.11, 0.17), heat_v * 0.52);
	base = mix(parched, boiled_sea, is_ocean);

	// 高空旋涡云层（仅轨道视角浮现，微操视角自动淡出零遮挡）
	float cloud_fade = smoothstep(320.0, 1450.0, cam_alt) * (overlay_mode == 0 ? 1.0 : 0.0);
	vec3 wind_p = vec3(d.x * 5.2 + anim_time * 0.007, d.y * 8.4, d.z * 5.2 - anim_time * 0.005);
	float swirl = fbm3(wind_p + vec3(fbm3(wind_p * 1.8) * 0.9));
	float global_cloud = smoothstep(0.53, 0.82, swirl) * (0.28 + 0.52 * cloud_v);
	float c_mask = clamp(global_cloud * cloud_fade, 0.0, 0.72);
	base *= (1.0 - c_mask * 0.16);
	base = mix(base, vec3(0.89, 0.92, 0.97), c_mask);

	// Cube-Sphere 面内坐标与十进制分级 LOD 施工网格（1m / 10m / 100m / 400m / 1200m，绝不密密麻麻！）
	vec3 ad = abs(d);
	vec2 f_uv;
	if (ad.x >= ad.y && ad.x >= ad.z) {
		f_uv = vec2(d.z, d.y) / ad.x;
	} else if (ad.y >= ad.x && ad.y >= ad.z) {
		f_uv = vec2(d.x, d.z) / ad.y;
	} else {
		f_uv = vec2(d.x, d.y) / ad.z;
	}
	vec2 face01 = f_uv * 0.5 + 0.5;

	// 6 级按缩放平滑自适应网格：1m 施工格 / 10m 建筑线 / 100m 街区线 / 400m 矿藏子格 / 1,200m 区块线 / 6,000m 大区边界线
	float a_1m = show_build_grid * smoothstep(28.0, 7.0, cam_alt) * 0.44;
	float a_10m = show_build_grid * smoothstep(105.0, 22.0, cam_alt) * smoothstep(1.8, 5.0, cam_alt) * 0.50;
	float a_100m = show_build_grid * smoothstep(340.0, 85.0, cam_alt) * smoothstep(10.0, 28.0, cam_alt) * 0.36;
	float a_400m = (show_build_grid * 0.34 + (region_locked * (overlay_mode >= 3 ? 0.18 : 0.0))) * smoothstep(680.0, 180.0, cam_alt) * smoothstep(18.0, 52.0, cam_alt);
	float a_1200m = (show_build_grid * 0.48 + (overlay_mode == 3 || overlay_mode == 4 ? 0.22 : 0.0)) * smoothstep(5200.0, 1400.0, cam_alt) * smoothstep(38.0, 110.0, cam_alt);
	float a_6000m = show_build_grid * smoothstep(140.0, 320.0, cam_alt) * 0.72;

	float g_1m = a_1m > 0.01 ? grid_line(face01 * 72000.0, 0.65) * a_1m : 0.0;
	float g_10m = a_10m > 0.01 ? grid_line(face01 * 7200.0, 0.80) * a_10m : 0.0;
	float g_100m = a_100m > 0.01 ? grid_line(face01 * 720.0, 0.92) * a_100m : 0.0;
	float g_400m = a_400m > 0.01 ? grid_line(face01 * 180.0, 0.96) * a_400m : 0.0;
	float g_1200m = a_1200m > 0.01 ? grid_line(face01 * 60.0, 1.15) * a_1200m : 0.0;
	float g_6000m = a_6000m > 0.01 ? grid_line(face01 * 12.0, 1.45) * a_6000m : 0.0;
	float grid_mix = (g_1m + g_10m + g_100m) * (1.0 - is_ocean * 0.65) + g_400m * 0.78 + g_1200m * 0.95;

	vec3 emit = base * 0.045;

	// 专业分析视图着色 + 软黑雾覆盖层（ov_data.a: 0=盲区, 0.55=陈旧快照, 1.0=实时监测）
	float luma = dot(base, vec3(0.299, 0.587, 0.114));
	float cov = ov_data.a;
	// 柔和航天斜纹盲区（保留清晰的陆地/海洋地貌轮廓，体现“地貌可见、数据未知”的软黑雾！）
	float hatch = smoothstep(0.46, 0.54, abs(fract((face01.x + face01.y) * 44.0) - 0.5) * 2.0);
	vec3 land_blind = mix(vec3(0.085, 0.120, 0.175), vec3(0.115, 0.160, 0.230), hatch) * (0.72 + 0.36 * luma);
	vec3 sea_blind = mix(vec3(0.032, 0.058, 0.105), vec3(0.048, 0.082, 0.140), hatch);
	vec3 blind_col = mix(land_blind, sea_blind, is_ocean);

	if (overlay_mode == 1 || overlay_mode == 5 || overlay_mode == 6) {
		vec3 bp = vec3(0.055, 0.085, 0.13) + vec3(0.11, 0.15, 0.21) * luma;
		base = mix(bp, vec3(0.03, 0.06, 0.11), is_ocean);
		emit = base * 0.35;
	} else if (overlay_mode == 2) {
		vec3 w_dry = vec3(0.24, 0.17, 0.11);
		vec3 w_ice = vec3(0.76, 0.90, 0.98);
		vec3 w_liq = vec3(0.10, 0.58, 0.88);
		float ws = ov_data.b;
		vec3 w_col = ws < 0.3 ? w_dry : (ws < 0.75 ? w_ice : w_liq);
		vec3 bp_w = mix(w_col * (0.55 + 0.45 * luma), vec3(0.08, 0.62, 0.95), is_ocean);
		base = mix(blind_col, bp_w, smoothstep(0.15, 0.45, cov));
		emit = base * 0.42;
	} else if (overlay_mode == 3) {
		vec3 tcol = thermal_ramp(ov_data.r) * (0.72 + 0.28 * detail_k);
		tcol = mix(tcol, tcol * 0.65, is_ocean * 0.5);
		// 未监测呈航天盲区斜纹，陈旧快照偏暗脱饱和，实时监测全高亮
		vec3 stale = mix(vec3(dot(tcol, vec3(0.3, 0.5, 0.2))), tcol, 0.48) * 0.72;
		vec3 vis_col = cov < 0.25 ? blind_col : (cov < 0.80 ? mix(blind_col, stale, smoothstep(0.25, 0.55, cov)) : tcol);
		base = vis_col;
		emit = base * (cov >= 0.80 ? 0.56 : 0.28);
	} else if (overlay_mode == 4) {
		vec3 rcol = radiation_ramp(ov_data.g) * (0.74 + 0.26 * detail_k);
		vec3 stale = mix(vec3(dot(rcol, vec3(0.3, 0.5, 0.2))), rcol, 0.45) * 0.70;
		vec3 vis_col = cov < 0.25 ? blind_col : (cov < 0.80 ? mix(blind_col, stale, smoothstep(0.25, 0.55, cov)) : rcol);
		base = vis_col;
		emit = base * (cov >= 0.80 ? 0.54 : 0.26);
	} else {
		if (heat_v > 0.80) {
			emit += vec3(0.95, 0.28, 0.06) * (heat_v - 0.80) * 1.4;
		}
		if (s_rad > 0.08) {
			float band = smoothstep(52.0, 64.0, lat_deg) * (1.0 - smoothstep(76.0, 86.0, lat_deg));
			float wave = 0.5 + 0.5 * sin(lon * 8.0 + anim_time * 1.4 + lat * 10.0);
			emit += mix(vec3(0.18, 0.95, 0.62), vec3(0.64, 0.34, 1.0), wave) * band * wave * clamp(s_rad, 0.0, 1.5) * 0.68;
		}
		float city_macro = smoothstep(500.0, 2400.0, cam_alt);
		float city_dots = smoothstep(0.68, 0.88, noise3(d * 680.0)) * smoothstep(0.55, 0.82, noise3(d * 240.0));
		emit += vec3(1.0, 0.82, 0.45) * city_v * city_dots * city_macro * 1.3;
	}

	emit += vec3(0.32, 0.88, 1.0) * grid_mix * 0.64;
	emit += vec3(0.98, 0.84, 0.36) * g_6000m * 0.82;

	if (hover_valid != 0) {
		float ang = degrees(acos(clamp(dot(d, normalize(hover_dir)), -1.0, 1.0)));
		float ring = smoothstep(hover_radius_deg * 1.25, hover_radius_deg * 0.95, ang) * smoothstep(hover_radius_deg * 0.65, hover_radius_deg * 0.90, ang);
		vec3 hcol = hover_valid > 0 ? vec3(0.35, 1.0, 0.66) : vec3(1.0, 0.38, 0.35);
		emit += hcol * ring * 1.15;
	}

	ALBEDO = base;
	float land_rough = mix(0.92, 0.74, micro_n);
	float sea_rough = mix(0.24, 0.78, clamp(ice_v * 1.5 + c_mask, 0.0, 1.0));
	ROUGHNESS = overlay_mode == 0 ? mix(land_rough, sea_rough, is_ocean) : 0.88;
	METALLIC = overlay_mode == 0 ? mix(0.02, 0.08, is_ocean * (1.0 - c_mask)) : 0.02;
	EMISSION = emit;
}
"""

const ATMO_SHADER_CODE := """
shader_type spatial;
render_mode blend_add, depth_draw_never, cull_front, unshaded;
uniform vec4 rim_color : source_color = vec4(0.26, 0.62, 1.0, 0.48);
void fragment() {
	float fresnel = pow(1.0 - clamp(abs(dot(NORMAL, VIEW)), 0.0, 1.0), 3.4);
	ALBEDO = rim_color.rgb * fresnel * 1.3;
	ALPHA = fresnel * rim_color.a;
}
"""

const STAR_CORONA_SHADER := """
shader_type spatial;
render_mode blend_add, depth_draw_never, unshaded;
uniform vec4 corona_color : source_color = vec4(1.0, 0.86, 0.56, 0.52);
void fragment() {
	float f = pow(clamp(abs(dot(NORMAL, VIEW)), 0.0, 1.0), 3.2);
	ALBEDO = corona_color.rgb * f * 1.6;
	ALPHA = f * corona_color.a;
}
"""

const SHIELD_SHADER_CODE := """
shader_type spatial;
render_mode blend_add, depth_draw_never, cull_front, unshaded;
uniform vec4 shield_color : source_color = vec4(0.42, 0.72, 1.0, 0.32);
uniform float anim_time = 0.0;
void fragment() {
	float fresnel = pow(1.0 - clamp(abs(dot(NORMAL, VIEW)), 0.0, 1.0), 2.4);
	float ripple = 0.85 + 0.15 * sin(UV.y * 48.0 - anim_time * 3.0);
	ALBEDO = shield_color.rgb * 1.2 * fresnel * ripple;
	ALPHA = clamp(fresnel * shield_color.a * ripple, 0.0, 0.78);
}
"""

var _map: CubeSphereMapScript
var _planet_mat: ShaderMaterial
var _atmo_mat: ShaderMaterial
var _climate_tex: ImageTexture
var _overlay_tex: ImageTexture
var _overlay_mode: String = "normal"
var _last_climate_ver: int = -1
var _shield_mesh: MeshInstance3D
var _shield_mat: ShaderMaterial
var _region_patch_mesh: MeshInstance3D

# 原点偏移量：区域锁定时将 %PlanetRoot 平移至 -_region_center_dir * PLANET_RADIUS，确保 1m 级微操零浮点抖动
var _planet_origin_offset := Vector3.ZERO

# 双模态无缝镜头：全球球面轨道 ↔ 区域锁定微操（6km×6km = 25 块 1,200m 区块）
var _locked_region_id: int = -1
var _cam_yaw: float = 0.4
var _cam_pitch: float = 0.32
var _cam_alt: float = DEFAULT_ALTITUDE
var _target_yaw: float = 0.4
var _target_pitch: float = 0.32
var _target_alt: float = DEFAULT_ALTITUDE
var _vel_yaw: float = 0.0
var _vel_pitch: float = 0.0

var _region_center_dir := Vector3.FORWARD
var _region_right := Vector3.RIGHT
var _region_up := Vector3.UP
var _region_pan := Vector2.ZERO
var _region_target_pan := Vector2.ZERO
var _region_tilt: float = 0.44
var _region_target_tilt: float = 0.44
var _region_rot: float = 0.0

var _dragging: bool = false
var _pointer_down: bool = false
var _pointer_button: int = 0
var _down_pos := Vector2.ZERO
var _last_pos := Vector2.ZERO
var _last_click_time: float = 0.0
var _last_click_region: int = -1

var _hovered_tid: int = -1
var _selected_building_id: int = -1
var _selected_conduit_tid: int = -1
var _selected_unit_id: int = -1
var _selected_exp_id: int = -1
var _highlighted_hub_id: int = -1
var _last_painted_tid: int = -1
var _anim_time: float = 0.0
var _shake_amp: float = 0.0

var _building_nodes: Dictionary = {}
var _building_items: Dictionary = {}
var _conduit_mesh: MeshInstance3D
var _conduit_glow_mesh: MeshInstance3D
var _overlay_rings_mesh: MeshInstance3D
var _grid_mesh: MeshInstance3D
var _tile_select_node: Node3D
var _unit_nodes: Array[Node3D] = []
var _star_nodes: Array[Node3D] = []
var _star_lights: Array[DirectionalLight3D] = []
var _highlight_nodes: Array[Node3D] = []
var _ghost_node: Node3D
var _placement_mode: String = ""
var _placement_id: String = ""
var _placement_size: int = 8
var _grid_enabled: bool = false
var _initialized: bool = false


func _ready() -> void:
	_ensure_initialized()


func _ensure_initialized() -> void:
	if _initialized:
		return
	_initialized = true
	_setup_environment()
	_setup_starfield()
	_setup_planet_meshes()
	_setup_stars_and_lights()

	_conduit_mesh = MeshInstance3D.new()
	_conduit_mesh.name = "ConduitsPBRMesh"
	_conduit_mesh.mesh = ImmediateMesh.new()
	var cmat := StandardMaterial3D.new()
	cmat.vertex_color_use_as_albedo = true
	cmat.roughness = 0.56
	cmat.metallic = 0.28
	_conduit_mesh.material_override = cmat
	%PlanetRoot.add_child(_conduit_mesh)

	_conduit_glow_mesh = MeshInstance3D.new()
	_conduit_glow_mesh.name = "ConduitsGlowMesh"
	_conduit_glow_mesh.mesh = ImmediateMesh.new()
	var cgmat := StandardMaterial3D.new()
	cgmat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	cgmat.vertex_color_use_as_albedo = true
	_conduit_glow_mesh.material_override = cgmat
	%PlanetRoot.add_child(_conduit_glow_mesh)

	_grid_mesh = MeshInstance3D.new()
	_grid_mesh.name = "RegionGridMesh"
	_grid_mesh.mesh = ImmediateMesh.new()
	var gmat := StandardMaterial3D.new()
	gmat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	gmat.vertex_color_use_as_albedo = true
	gmat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_grid_mesh.material_override = gmat
	%PlanetRoot.add_child(_grid_mesh)

	_overlay_rings_mesh = MeshInstance3D.new()
	_overlay_rings_mesh.name = "OverlayRingsMesh"
	_overlay_rings_mesh.mesh = ImmediateMesh.new()
	var rmat := StandardMaterial3D.new()
	rmat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	rmat.vertex_color_use_as_albedo = true
	rmat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_overlay_rings_mesh.material_override = rmat
	%PlanetRoot.add_child(_overlay_rings_mesh)

	_tile_select_node = BuildingModelsScript.create_tile_selection_frame()
	_tile_select_node.visible = false
	%MarkersRoot.add_child(_tile_select_node)

	_update_camera(0.0, true)


func _process(p_delta: float) -> void:
	_anim_time += p_delta
	var grid_on := _grid_enabled or not _placement_mode.is_empty()
	if _planet_mat != null:
		_planet_mat.set_shader_parameter("anim_time", _anim_time)
		_planet_mat.set_shader_parameter("cam_alt", _cam_alt)
		_planet_mat.set_shader_parameter("region_locked", 1.0 if _locked_region_id >= 0 else 0.0)
		_planet_mat.set_shader_parameter("show_build_grid", 1.0 if grid_on else 0.0)
		_planet_mat.set_shader_parameter("hover_radius_deg", clampf(_cam_alt * 0.00018, 0.005, 0.45))
	if _grid_mesh != null:
		_grid_mesh.visible = (_locked_region_id >= 0) and (grid_on or _overlay_mode != "normal")
	if _shield_mat != null:
		_shield_mat.set_shader_parameter("anim_time", _anim_time)
	_handle_keyboard_pan(p_delta)
	_update_camera(p_delta, false)
	for bid in _building_nodes:
		BuildingModelsScript.update(_building_nodes[bid], _building_items.get(bid, {}), bid == _selected_building_id, _anim_time)
	for i in _highlight_nodes.size():
		var s := 1.0 + 0.14 * sin(_anim_time * 3.0 + float(i))
		_highlight_nodes[i].scale = Vector3(s, 1.0, s)
	if _shake_amp > 0.001:
		_shake_amp = maxf(0.0, _shake_amp - p_delta * 1.4)


func setup(p_map: CubeSphereMapScript) -> void:
	_ensure_initialized()
	_map = p_map
	if _map == null:
		return
	var albedo_img: Image = _map.generate_albedo_image(1536, 768)
	_planet_mat.set_shader_parameter("albedo_tex", ImageTexture.create_from_image(albedo_img))
	_refresh_climate_texture({})
	_rebuild_deposits()


func _refresh_climate_texture(p_buildings: Dictionary) -> void:
	if _map == null:
		return
	var cimg: Image = _map.generate_climate_mask_image(p_buildings, 384, 192)
	if _climate_tex == null:
		_climate_tex = ImageTexture.create_from_image(cimg)
		_planet_mat.set_shader_parameter("climate_tex", _climate_tex)
	else:
		_climate_tex.update(cimg)
	var oimg: Image = _map.generate_overlay_data_image(384, 192)
	if _overlay_tex == null:
		_overlay_tex = ImageTexture.create_from_image(oimg)
		_planet_mat.set_shader_parameter("overlay_tex", _overlay_tex)
	else:
		_overlay_tex.update(oimg)
	_last_climate_ver = _map.climate_version


func set_overlay_mode(p_mode: String) -> void:
	if not OVERLAY_MODE_IDS.has(p_mode):
		p_mode = "normal"
	_overlay_mode = p_mode
	if _planet_mat != null:
		_planet_mat.set_shader_parameter("overlay_mode", int(OVERLAY_MODE_IDS[p_mode]))
	if GameState.sim != null and GameState.infra != null:
		sync_world(GameState.sim.buildings, GameState.infra)


func get_overlay_mode() -> String:
	return _overlay_mode


func set_grid_enabled(p_enabled: bool) -> void:
	_grid_enabled = p_enabled
	var grid_on := _grid_enabled or not _placement_mode.is_empty()
	if _planet_mat != null:
		_planet_mat.set_shader_parameter("show_build_grid", 1.0 if grid_on else 0.0)
	if _grid_mesh != null:
		_grid_mesh.visible = (_locked_region_id >= 0) and (grid_on or _overlay_mode != "normal")


func is_grid_enabled() -> bool:
	return _grid_enabled


func get_active_grid_scale_label() -> String:
	if _cam_alt < 22.0:
		return "1m 施工格 / 10m 建筑线"
	if _cam_alt < 70.0:
		return "10m 建筑线 / 100m 街区线"
	if _cam_alt < 260.0:
		return "100m 街区线 / 400m 矿藏子格"
	if _cam_alt < 700.0:
		return "400m 矿藏子格 / 1.2km 区块线 / 6km 大区边界"
	if _cam_alt < 3600.0:
		return "1.2km 区块线 / 6km 大区边界"
	return "6km 大区边界线"


func set_highlighted_hub(p_hub_id: int) -> void:
	_highlighted_hub_id = p_hub_id
	if GameState.sim != null and GameState.infra != null:
		sync_world(GameState.sim.buildings, GameState.infra)


func get_highlighted_hub() -> int:
	return _highlighted_hub_id


func sync_world(p_buildings: Dictionary, p_infra = null) -> void:
	if _map != null and _map.climate_version != _last_climate_ver:
		_refresh_climate_texture(p_buildings)
		_rebuild_deposits()
	var seen: Dictionary = {}
	_building_items.clear()
	for bid_k in p_buildings:
		var bid := int(bid_k)
		var b: Dictionary = p_buildings[bid_k]
		seen[bid] = true
		_building_items[bid] = b
		var btype := str(b.get("type_id", b.get("type", "")))
		var bsize := int(b.get("size", 8))
		var is_uc := bool(b.get("under_construction", false))
		var existing: Node3D = _building_nodes.get(bid, null)
		if existing != null and (str(existing.get_meta("building_type", "")) != btype or bool(existing.get_meta("under_construction", false)) != is_uc):
			existing.queue_free()
			_building_nodes.erase(bid)
			existing = null
		if existing == null:
			var node := BuildingModelsScript.create(btype, bsize, false, is_uc)
			node.set_meta("building_id", bid)
			node.set_meta("under_construction", is_uc)
			var f := int(b["face"])
			var bu := int(b["u"])
			var bv := int(b["v"])
			var draw_sz := mini(bsize, 180)
			var xform := _rect_grid_transform(f, bu, bv, draw_sz, -0.002)
			node.transform = xform
			_normalize_footprint_children(node, xform.basis.y.length())
			%BuildingsRoot.add_child(node)
			_building_nodes[bid] = node
		BuildingModelsScript.update(_building_nodes[bid], b, bid == _selected_building_id, _anim_time)
		_apply_building_overlay_halo(_building_nodes[bid], b)

	for bid in _building_nodes.keys():
		if not seen.has(bid):
			(_building_nodes[bid] as Node3D).queue_free()
			_building_nodes.erase(bid)

	if p_infra != null:
		_rebuild_v3_infra_and_trunks(p_infra, GameState.sim, GameState.reg_mgr)
		_rebuild_v3_vehicles_and_beacons(p_infra, GameState.reg_mgr)
		_rebuild_region_and_pole_rings(p_buildings, GameState.reg_mgr)


# ── 区域锁定微操视角（6km×6km = 25 块 1,200m 区块 + 原点偏移防抖） ──────────

func is_region_locked() -> bool:
	return _locked_region_id >= 0


func get_locked_region_id() -> int:
	return _locked_region_id


func lock_region(p_region_id: int, p_initial_altitude: float = 16.0) -> void:
	if _map == null or p_region_id < 0 or p_region_id >= _map.regions.size():
		return
	_locked_region_id = p_region_id
	var reg: Dictionary = _map.regions[p_region_id]
	var f := int(reg["face"])
	_region_center_dir = (reg["dir"] as Vector3).normalized()
	_region_right = (CubeSphereMapScript.FACE_RIGHTS[f] - _region_center_dir * CubeSphereMapScript.FACE_RIGHTS[f].dot(_region_center_dir)).normalized()
	_region_up = (CubeSphereMapScript.FACE_UPS[f] - _region_center_dir * CubeSphereMapScript.FACE_UPS[f].dot(_region_center_dir)).normalized()
	_planet_origin_offset = -_region_center_dir * PLANET_RADIUS
	%PlanetRoot.position = _planet_origin_offset
	_region_pan = Vector2.ZERO
	_region_target_pan = Vector2.ZERO
	_region_target_tilt = 0.46
	_target_alt = clampf(p_initial_altitude, MIN_REGION_ALT, MAX_REGION_ALT)
	_rebuild_region_surface_patch(p_region_id)
	_rebuild_region_grid(p_region_id)
	region_lock_changed.emit(_locked_region_id)


func lock_region_at_tile(p_tid: int, p_initial_altitude: float = 14.0) -> void:
	var c := CubeSphereMapScript.id_to_tile(p_tid)
	var rid := CubeSphereMapScript.region_id_of(c.x, c.y, c.z)
	lock_region(rid, p_initial_altitude)
	var target_dir := CubeSphereMapScript.tile_to_dir(c.x, c.y, c.z)
	var local_v := (target_dir - _region_center_dir) * PLANET_RADIUS
	_region_target_pan = Vector2(
		clampf(local_v.dot(_region_right), -REGION_PAN_LIMIT, REGION_PAN_LIMIT),
		clampf(local_v.dot(_region_up), -REGION_PAN_LIMIT, REGION_PAN_LIMIT)
	)
	_region_pan = _region_target_pan
	_cam_alt = _target_alt
	_region_tilt = _region_target_tilt
	_update_camera(0.0, true)


func unlock_region() -> void:
	if _locked_region_id < 0:
		return
	var d := _region_center_dir
	_locked_region_id = -1
	_planet_origin_offset = Vector3.ZERO
	%PlanetRoot.position = Vector3.ZERO
	_target_yaw = atan2(d.x, d.z)
	_target_pitch = clampf(asin(clampf(d.y, -0.96, 0.96)), -1.38, 1.38)
	_target_alt = maxf(MIN_GLOBAL_ALT, 4600.0)
	if _grid_mesh != null:
		(_grid_mesh.mesh as ImmediateMesh).clear_surfaces()
	if _overlay_rings_mesh != null:
		(_overlay_rings_mesh.mesh as ImmediateMesh).clear_surfaces()
	if _region_patch_mesh != null:
		_region_patch_mesh.visible = false
	region_lock_changed.emit(-1)


func _rebuild_region_and_pole_rings(p_buildings: Dictionary, p_reg_mgr: RegionManager) -> void:
	if _overlay_rings_mesh == null:
		return
	var rmesh := _overlay_rings_mesh.mesh as ImmediateMesh
	rmesh.clear_surfaces()
	if _locked_region_id < 0 or p_reg_mgr == null:
		return
	var lift := PLANET_RADIUS + 0.06
	# 1. 绘制区域可建造半径环（400m / 800m / 1,200m），清晰标示当前枢纽覆盖疆界
	for rid in p_reg_mgr.region_order:
		var reg: Dictionary = p_reg_mgr.regions[rid]
		if str(reg.get("status", "")) == "abandoned":
			continue
		var c := CubeSphereMapScript.id_to_tile(int(reg["center_tid"]))
		var cdir := CubeSphereMapScript.tile_to_dir(c.x, c.y, c.z)
		var uv := _face_tangent_axes(cdir, c.x)
		var rad_m := float(reg.get("radius_m", 400.0))
		var world_r := rad_m * BuildingModelsScript.TILE_WORLD_SIZE
		var col := Color(0.28, 0.90, 1.0, 0.62) if bool(reg.get("is_capital", false)) else Color(0.32, 0.94, 0.62, 0.56)
		_emit_surface_ring(rmesh, cdir, uv[0], uv[1], world_r, lift, 72, col)

	# 2. 在 F2 电网图层或铺设电线杆/建筑时绘制电线杆 25m 供电覆盖环与杆-杆互联金线
	var show_poles := _overlay_mode == "power" or _placement_id == "power_pole" or _placement_mode == "building"
	if show_poles:
		var poles: Array = []
		for bid_k in p_buildings:
			var b: Dictionary = p_buildings[bid_k]
			if str(b.get("type_id", "")) == "power_pole" and not bool(b.get("damaged", false)) and not bool(b.get("under_construction", false)):
				poles.append(b)
		var pole_r := 25.0 * BuildingModelsScript.TILE_WORLD_SIZE
		var pcol := Color(1.0, 0.86, 0.28, 0.68 if _overlay_mode == "power" else 0.36)
		for pole in poles:
			var f := int(pole["face"])
			var pd := CubeSphereMapScript.tile_to_dir(f, int(pole["u"]), int(pole["v"]))
			var uv := _face_tangent_axes(pd, f)
			_emit_surface_ring(rmesh, pd, uv[0], uv[1], pole_r, lift + 0.03, 36, pcol)
		# 杆-杆 25m 联线
		if poles.size() >= 2:
			rmesh.surface_begin(Mesh.PRIMITIVE_LINES)
			var any_l := false
			for i in poles.size():
				var pa: Dictionary = poles[i]
				var ta := CubeSphereMapScript.tile_id(int(pa["face"]), int(pa["u"]), int(pa["v"]))
				var da := CubeSphereMapScript.tile_to_dir(int(pa["face"]), int(pa["u"]), int(pa["v"]))
				for j in range(i + 1, poles.size()):
					var pb: Dictionary = poles[j]
					var tb := CubeSphereMapScript.tile_id(int(pb["face"]), int(pb["u"]), int(pb["v"]))
					if CubeSphereMapScript.tile_distance_meters(ta, tb) <= 25.0:
						var db := CubeSphereMapScript.tile_to_dir(int(pb["face"]), int(pb["u"]), int(pb["v"]))
						rmesh.surface_set_color(Color(1.0, 0.94, 0.44, 0.90))
						rmesh.surface_add_vertex(da * (PLANET_RADIUS + 0.20))
						rmesh.surface_set_color(Color(1.0, 0.94, 0.44, 0.90))
						rmesh.surface_add_vertex(db * (PLANET_RADIUS + 0.20))
						any_l = true
			if not any_l:
				rmesh.surface_set_color(Color(0, 0, 0, 0))
				rmesh.surface_add_vertex(Vector3.ZERO)
				rmesh.surface_set_color(Color(0, 0, 0, 0))
				rmesh.surface_add_vertex(Vector3(0.001, 0, 0))
			rmesh.surface_end()


static func _emit_surface_ring(p_mesh: ImmediateMesh, p_center_dir: Vector3, p_u: Vector3, p_v: Vector3, p_world_radius: float, p_lift: float, p_segs: int, p_col: Color) -> void:
	p_mesh.surface_begin(Mesh.PRIMITIVE_LINE_STRIP)
	for i in p_segs + 1:
		var ang := TAU * float(i) / float(p_segs)
		var pt := (p_center_dir * PLANET_RADIUS + (p_u * cos(ang) + p_v * sin(ang)) * p_world_radius).normalized() * p_lift
		p_mesh.surface_set_color(p_col)
		p_mesh.surface_add_vertex(pt)
	p_mesh.surface_end()


func _rebuild_region_surface_patch(p_region_id: int) -> void:
	if _map == null or p_region_id < 0 or p_region_id >= _map.regions.size():
		return
	var reg: Dictionary = _map.regions[p_region_id]
	var f := int(reg["face"])
	var u0 := float(int(reg["u0"])) - 400.0
	var v0 := float(int(reg["v0"])) - 400.0
	var span := float(CubeSphereMapScript.REGION_SIZE) + 800.0
	var segs := 64
	var fn := CubeSphereMapScript.FACE_NORMALS[f]
	var fr := CubeSphereMapScript.FACE_RIGHTS[f]
	var fu := CubeSphereMapScript.FACE_UPS[f]
	var inv_fs := 2.0 / float(CubeSphereMapScript.FACE_SIZE)

	var verts := PackedVector3Array()
	var norms := PackedVector3Array()
	var indices := PackedInt32Array()
	var stride := segs + 1
	verts.resize(stride * stride)
	norms.resize(stride * stride)
	for j in stride:
		var sv := (v0 + span * (float(j) / float(segs))) * inv_fs - 1.0
		var row_v := fn + fu * sv
		for i in stride:
			var su := (u0 + span * (float(i) / float(segs))) * inv_fs - 1.0
			var d := (row_v + fr * su).normalized()
			var idx := j * stride + i
			norms[idx] = d
			verts[idx] = d * PLANET_RADIUS

	indices.resize(segs * segs * 6)
	var k := 0
	for j in segs:
		for i in segs:
			var a := j * stride + i
			var b := a + 1
			var c := a + stride
			var d_i := c + 1
			indices[k] = a; indices[k + 1] = c; indices[k + 2] = b
			indices[k + 3] = b; indices[k + 4] = c; indices[k + 5] = d_i
			k += 6

	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = norms
	arrays[Mesh.ARRAY_INDEX] = indices
	var am := ArrayMesh.new()
	am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	_region_patch_mesh.mesh = am
	_region_patch_mesh.material_override = _planet_mat
	_region_patch_mesh.visible = true


func _rebuild_region_grid(p_region_id: int) -> void:
	var mesh := _grid_mesh.mesh as ImmediateMesh
	mesh.clear_surfaces()
	if _map == null or p_region_id < 0 or p_region_id >= _map.regions.size():
		return
	var reg: Dictionary = _map.regions[p_region_id]
	var f := int(reg["face"])
	var u0 := int(reg["u0"])
	var v0 := int(reg["v0"])
	var lift := PLANET_RADIUS + 0.04

	# 绘制 6km×6km 大区外框（亮青）+ 25 块 1,200m 气候区块分割线（淡青）
	for step_u in range(0, CubeSphereMapScript.REGION_SIZE + 1, CubeSphereMapScript.BLOCK_SIZE):
		var is_outer := step_u == 0 or step_u == CubeSphereMapScript.REGION_SIZE
		var col := Color(0.30, 0.94, 1.0, 0.80) if is_outer else Color(0.36, 0.76, 0.98, 0.36)
		mesh.surface_begin(Mesh.PRIMITIVE_LINE_STRIP)
		for lv in range(0, CubeSphereMapScript.REGION_SIZE + 1, 200):
			var su := (float(u0 + step_u) / float(CubeSphereMapScript.FACE_SIZE)) * 2.0 - 1.0
			var sv := (float(v0 + lv) / float(CubeSphereMapScript.FACE_SIZE)) * 2.0 - 1.0
			var p := (CubeSphereMapScript.FACE_NORMALS[f] + CubeSphereMapScript.FACE_RIGHTS[f] * su + CubeSphereMapScript.FACE_UPS[f] * sv).normalized() * lift
			mesh.surface_set_color(col)
			mesh.surface_add_vertex(p)
		mesh.surface_end()

	for step_v in range(0, CubeSphereMapScript.REGION_SIZE + 1, CubeSphereMapScript.BLOCK_SIZE):
		var is_outer := step_v == 0 or step_v == CubeSphereMapScript.REGION_SIZE
		var col := Color(0.30, 0.94, 1.0, 0.80) if is_outer else Color(0.36, 0.76, 0.98, 0.36)
		mesh.surface_begin(Mesh.PRIMITIVE_LINE_STRIP)
		for lu in range(0, CubeSphereMapScript.REGION_SIZE + 1, 200):
			var su := (float(u0 + lu) / float(CubeSphereMapScript.FACE_SIZE)) * 2.0 - 1.0
			var sv := (float(v0 + step_v) / float(CubeSphereMapScript.FACE_SIZE)) * 2.0 - 1.0
			var p := (CubeSphereMapScript.FACE_NORMALS[f] + CubeSphereMapScript.FACE_RIGHTS[f] * su + CubeSphereMapScript.FACE_UPS[f] * sv).normalized() * lift
			mesh.surface_set_color(col)
			mesh.surface_add_vertex(p)
		mesh.surface_end()


# ── v3 无向共享复合道路、公用管线瓶颈染色与星球层干线走廊 3D 渲染 ──────

static func _load_ramp_color(p_load: float, p_default: Color) -> Color:
	if p_load < 0.01:
		return p_default
	if p_load < 0.65:
		return Color(0.24, 0.90, 0.56)
	elif p_load < 0.92:
		return Color(0.98, 0.78, 0.24)
	return Color(1.0, 0.24, 0.20)


func _rebuild_v3_infra_and_trunks(p_infra: InfraEngine, p_sim, p_reg_mgr: RegionManager) -> void:
	var pbr := _conduit_mesh.mesh as ImmediateMesh
	var glow := _conduit_glow_mesh.mesh as ImmediateMesh
	pbr.clear_surfaces()
	glow.clear_surfaces()

	var any_pbr := false
	var any_glow := false

	pbr.surface_begin(Mesh.PRIMITIVE_TRIANGLES)
	glow.surface_begin(Mesh.PRIMITIVE_TRIANGLES)

	# 预处理每层格子集合用于邻格连接检测
	var road_set: Dictionary = {}
	var water_set: Dictionary = {}
	var power_set: Dictionary = {}
	var thermal_set: Dictionary = {}
	for tid_k in p_infra.cells:
		var tid := int(tid_k)
		var cell: Dictionary = p_infra.cells[tid_k]
		if not str(cell["road_id"]).is_empty(): road_set[tid] = true
		if not str(cell["water_id"]).is_empty(): water_set[tid] = true
		if not str(cell["power_id"]).is_empty(): power_set[tid] = true
		if not str(cell["thermal_id"]).is_empty(): thermal_set[tid] = true

	# 1. 区域微观层：共享无向道路（步道/公路/轻轨）+ 复合内嵌管线 + 瓶颈染色
	for tid_k in p_infra.cells:
		var tid := int(tid_k)
		var cell: Dictionary = p_infra.cells[tid_k]
		var c := CubeSphereMapScript.id_to_tile(tid)
		var tv := _local_tile_tangent_vectors(c.x, c.y, c.z)
		var base_p: Vector3 = tv[0]; var up: Vector3 = tv[1]
		var ud: Vector3 = tv[2]; var vd: Vector3 = tv[3]
		var hu: float = tv[4]; var hv: float = tv[5]
		var ts := minf(hu, hv) * 2.0

		# 道路层
		var rtier := int(cell["road_tier"])
		if rtier > 0 and (_overlay_mode == "normal" or _overlay_mode == "logistics"):
			var wreck := bool(cell["road_wreck"])
			var dis := bool(cell["road_disabled"])
			var r_emph := _overlay_mode == "logistics"
			var r_mesh: ImmediateMesh = glow if (r_emph or wreck) else pbr
			var base_col := Color(0.98, 0.20, 0.18) if wreck else (Color(0.32, 0.32, 0.38) if dis else (Color(0.28, 0.25, 0.22) if rtier == 1 else (Color(0.20, 0.23, 0.29) if rtier == 2 else Color(0.16, 0.22, 0.30))))
			if r_emph and not wreck:
				base_col = _load_ramp_color(float(cell["load_road"]), Color(0.36, 0.84, 0.62))
			var trim_col := Color(0.95, 0.76, 0.34) if rtier < 3 else Color(0.42, 0.90, 1.0)
			var rw_u := hu * (0.64 + 0.08 * float(rtier - 1))
			var rw_v := hv * (0.64 + 0.08 * float(rtier - 1))
			var rh := ts * (0.055 + 0.014 * float(rtier - 1))
			_emit_box(r_mesh, base_p, ud, vd, up, 0.0, 0.0, 0.0, rw_u * 2.0, rh, rw_v * 2.0, base_col)
			if r_mesh == glow: any_glow = true
			else: any_pbr = true
			if _conduit_connects(road_set, p_sim, c.x, c.y, c.z, 1, 0, true):
				_emit_box(r_mesh, base_p, ud, vd, up, (rw_u + hu) * 0.5, 0.0, 0.0, hu - rw_u, rh, rw_v * 2.0, base_col)
				_emit_box(pbr, base_p, ud, vd, up, hu * 0.5, 0.0, rh, hu, ts * 0.016, ts * 0.07, trim_col)
				any_pbr = true
			if _conduit_connects(road_set, p_sim, c.x, c.y, c.z, -1, 0, true):
				_emit_box(r_mesh, base_p, ud, vd, up, -(rw_u + hu) * 0.5, 0.0, 0.0, hu - rw_u, rh, rw_v * 2.0, base_col)
				_emit_box(pbr, base_p, ud, vd, up, -hu * 0.5, 0.0, rh, hu, ts * 0.016, ts * 0.07, trim_col)
				any_pbr = true
			if _conduit_connects(road_set, p_sim, c.x, c.y, c.z, 0, 1, true):
				_emit_box(r_mesh, base_p, ud, vd, up, 0.0, (rw_v + hv) * 0.5, 0.0, rw_u * 2.0, rh, hv - rw_v, base_col)
				_emit_box(pbr, base_p, ud, vd, up, 0.0, hv * 0.5, rh, ts * 0.07, ts * 0.016, hv, trim_col)
				any_pbr = true
			if _conduit_connects(road_set, p_sim, c.x, c.y, c.z, 0, -1, true):
				_emit_box(r_mesh, base_p, ud, vd, up, 0.0, -(rw_v + hv) * 0.5, 0.0, rw_u * 2.0, rh, hv - rw_v, base_col)
				_emit_box(pbr, base_p, ud, vd, up, 0.0, -hv * 0.5, rh, ts * 0.07, ts * 0.016, hv, trim_col)
				any_pbr = true
			if wreck:
				_emit_box(glow, base_p, ud, vd, up, 0.0, 0.0, rh + ts * 0.14, ts * 0.44, ts * 0.24, ts * 0.44, Color(1.0, 0.20, 0.16))
				any_glow = true

		# 无向输水管层（可内嵌道路侧缘或独立铺设）
		if water_set.has(tid) and (_overlay_mode == "normal" or _overlay_mode == "water"):
			var w_emph := _overlay_mode == "water"
			var w_mesh: ImmediateMesh = glow if w_emph else pbr
			var wcol := Color(1.0, 0.20, 0.16) if bool(cell["water_damaged"]) else (_load_ramp_color(float(cell["load_water"]), Color(0.22, 0.78, 1.0)) if w_emph else Color(0.20, 0.74, 0.98))
			var off := -0.62 * hv
			var py := ts * 0.14
			var pr := ts * (0.18 if w_emph else 0.11)
			_emit_box(w_mesh, base_p, ud, vd, up, 0.0, off, py, pr * 1.2, pr * 1.2, pr * 1.2, wcol)
			if w_emph: any_glow = true
			else: any_pbr = true
			if _conduit_connects(water_set, p_sim, c.x, c.y, c.z, 1, 0, true):
				_emit_box(w_mesh, base_p, ud, vd, up, hu * 0.5, off, py, hu, pr, pr, wcol)
			if _conduit_connects(water_set, p_sim, c.x, c.y, c.z, -1, 0, true):
				_emit_box(w_mesh, base_p, ud, vd, up, -hu * 0.5, off, py, hu, pr, pr, wcol)
			if _conduit_connects(water_set, p_sim, c.x, c.y, c.z, 0, 1, true):
				_emit_box(w_mesh, base_p, ud, vd, up, 0.0, off + (hv - off) * 0.5, py, pr, pr, hv - off, wcol)
			if _conduit_connects(water_set, p_sim, c.x, c.y, c.z, 0, -1, true):
				_emit_box(w_mesh, base_p, ud, vd, up, 0.0, off - (hv + off) * 0.5, py, pr, pr, hv + off, wcol)

		# 无向热管层
		if thermal_set.has(tid) and (_overlay_mode == "normal" or _overlay_mode == "thermal"):
			var t_emph := _overlay_mode == "thermal"
			var t_mesh: ImmediateMesh = glow if t_emph else pbr
			var tcol := Color(1.0, 0.20, 0.16) if bool(cell["thermal_damaged"]) else (_load_ramp_color(float(cell["load_thermal"]), Color(1.0, 0.48, 0.22)) if t_emph else Color(0.96, 0.42, 0.20))
			var off := 0.62 * hv
			var py := ts * (0.19 if int(cell["thermal_tier"]) >= 2 else 0.14)
			var pr := ts * (0.18 if t_emph else 0.11)
			_emit_box(t_mesh, base_p, ud, vd, up, 0.0, off, py, pr * 1.2, pr * 1.2, pr * 1.2, tcol)
			if t_emph: any_glow = true
			else: any_pbr = true
			if _conduit_connects(thermal_set, p_sim, c.x, c.y, c.z, 1, 0, true):
				_emit_box(t_mesh, base_p, ud, vd, up, hu * 0.5, off, py, hu, pr, pr, tcol)
			if _conduit_connects(thermal_set, p_sim, c.x, c.y, c.z, -1, 0, true):
				_emit_box(t_mesh, base_p, ud, vd, up, -hu * 0.5, off, py, hu, pr, pr, tcol)
			if _conduit_connects(thermal_set, p_sim, c.x, c.y, c.z, 0, 1, true):
				_emit_box(t_mesh, base_p, ud, vd, up, 0.0, off + (hv - off) * 0.5, py, pr, pr, hv - off, tcol)
			if _conduit_connects(thermal_set, p_sim, c.x, c.y, c.z, 0, -1, true):
				_emit_box(t_mesh, base_p, ud, vd, up, 0.0, off - (hv + off) * 0.5, py, pr, pr, hv + off, tcol)

		# 无向电缆层
		if power_set.has(tid) and (_overlay_mode == "normal" or _overlay_mode == "power"):
			var p_emph := _overlay_mode == "power"
			var is_hv := int(cell["power_tier"]) >= 2
			var wcol := Color(1.0, 0.22, 0.16) if bool(cell["power_damaged"]) else (_load_ramp_color(float(cell["load_power"]), Color(1.0, 0.88, 0.24)) if p_emph else (Color(1.0, 0.94, 0.42) if is_hv else Color(0.96, 0.82, 0.24)))
			var ph := ts * (0.64 if is_hv else 0.48)
			var po_u := 0.66 * hu; var po_v := 0.66 * hv
			var wt := ts * (0.10 if p_emph else 0.05)
			_emit_box(pbr, base_p, ud, vd, up, po_u, po_v, 0.0, ts * 0.07, ph, ts * 0.07, Color(0.50, 0.54, 0.60))
			any_pbr = true
			any_glow = true
			if _conduit_connects(power_set, p_sim, c.x, c.y, c.z, 1, 0, true):
				_emit_box(glow, base_p, ud, vd, up, po_u + (hu - po_u) * 0.5, po_v, ph, hu - po_u, wt, wt, wcol)
			if _conduit_connects(power_set, p_sim, c.x, c.y, c.z, -1, 0, true):
				_emit_box(glow, base_p, ud, vd, up, po_u - (hu + po_u) * 0.5, po_v, ph, hu + po_u, wt, wt, wcol)
			if _conduit_connects(power_set, p_sim, c.x, c.y, c.z, 0, 1, true):
				_emit_box(glow, base_p, ud, vd, up, po_u, po_v + (hv - po_v) * 0.5, ph, wt, wt, hv - po_v, wcol)
			if _conduit_connects(power_set, p_sim, c.x, c.y, c.z, 0, -1, true):
				_emit_box(glow, base_p, ud, vd, up, po_u, po_v - (hv + po_v) * 0.5, ph, wt, wt, hv + po_v, wcol)

	# 2. 星球层干线走廊渲染（仅在星球宏观视图绘制，区域微观视图下绝不遮挡基地！）
	if _map != null and _locked_region_id < 0:
		for tr_id in p_infra.trunk_order:
			var tr: Dictionary = p_infra.trunks[tr_id]
			var blks: Array = tr.get("block_ids", [])
			if blks.size() < 2:
				continue
			var rlvl := int(tr.get("risk_level", 0))
			var tcol := Color(0.26, 0.92, 0.60) if rlvl == 0 else (Color(0.98, 0.78, 0.24) if rlvl == 1 else (Color(1.0, 0.28, 0.22) if rlvl == 2 else Color(0.50, 0.54, 0.62)))
			if not bool(tr.get("completed", false)):
				tcol = Color(0.42, 0.84, 1.0)
			elif _overlay_mode == "comm" and str(tr.get("kind", "")) == "comm":
				tcol = Color(0.84, 0.54, 1.0)
			var built_n := mini(blks.size(), maxi(2, int(tr.get("built_blocks", blks.size()))))
			for i in range(built_n - 1):
				var da := _map.blk_dir[int(blks[i])]
				var db := _map.blk_dir[int(blks[i + 1])]
				var mid := (da + db).normalized()
				var p0 := da * (PLANET_RADIUS + 4.0)
				var p1 := db * (PLANET_RADIUS + 4.0)
				var seg := p1 - p0
				var seg_len := seg.length()
				if seg_len < 0.01:
					continue
				var seg_u := seg / seg_len
				var seg_v := mid.cross(seg_u).normalized()
				_emit_box(glow, mid * (PLANET_RADIUS + 4.0), seg_u, seg_v, mid, 0.0, 0.0, 0.0, seg_len, 2.2, 6.5, tcol)
				any_glow = true

	var _unused_rm := p_reg_mgr
	if not any_pbr:
		_emit_box(pbr, Vector3.ZERO, Vector3.RIGHT, Vector3.FORWARD, Vector3.UP, 0.0, 0.0, 0.0, 0.001, 0.001, 0.001, Color.BLACK)
	if not any_glow:
		_emit_box(glow, Vector3.ZERO, Vector3.RIGHT, Vector3.FORWARD, Vector3.UP, 0.0, 0.0, 0.0, 0.001, 0.001, 0.001, Color.BLACK)
	pbr.surface_end()
	glow.surface_end()


## 精确计算单个 1m 地块在球面上的真实斜交切向量（消除 Cube-Sphere 剪切偏角，与 1m 网格线 0.00m 严密贴合）。
static func _local_tile_tangent_vectors(p_f: int, p_u: int, p_v: int) -> Array:
	var inv_fs := 2.0 / float(CubeSphereMapScript.FACE_SIZE)
	var fn := CubeSphereMapScript.FACE_NORMALS[p_f]
	var fr := CubeSphereMapScript.FACE_RIGHTS[p_f]
	var fu := CubeSphereMapScript.FACE_UPS[p_f]
	var su0 := float(p_u) * inv_fs - 1.0
	var su1 := float(p_u + 1) * inv_fs - 1.0
	var sum := (su0 + su1) * 0.5
	var sv0 := float(p_v) * inv_fs - 1.0
	var sv1 := float(p_v + 1) * inv_fs - 1.0
	var svm := (sv0 + sv1) * 0.5
	var up := (fn + fr * sum + fu * svm).normalized()
	var base_p := up * PLANET_RADIUS
	var p_left := (fn + fr * su0 + fu * svm).normalized() * PLANET_RADIUS
	var p_right := (fn + fr * su1 + fu * svm).normalized() * PLANET_RADIUS
	var p_bot := (fn + fr * sum + fu * sv0).normalized() * PLANET_RADIUS
	var p_top := (fn + fr * sum + fu * sv1).normalized() * PLANET_RADIUS
	var u_tan := (p_right - p_left)
	u_tan = u_tan - up * u_tan.dot(up)
	var v_tan := (p_top - p_bot)
	v_tan = v_tan - up * v_tan.dot(up)
	var hu := maxf(0.01, u_tan.length() * 0.506)
	var hv := maxf(0.01, v_tan.length() * 0.506)
	return [base_p, up, u_tan.normalized(), v_tan.normalized(), hu, hv]


## 精确构造与 Cube-Sphere 球面网格完全对齐的 3D 变换（含真实斜交切基底，彻底消除边角处建筑歪斜与漂移）。
static func _rect_grid_transform(p_f: int, p_u: int, p_v: int, p_size: int, p_lift: float = -0.002) -> Transform3D:
	var inv_fs := 2.0 / float(CubeSphereMapScript.FACE_SIZE)
	var fn := CubeSphereMapScript.FACE_NORMALS[p_f]
	var fr := CubeSphereMapScript.FACE_RIGHTS[p_f]
	var fu := CubeSphereMapScript.FACE_UPS[p_f]
	var su0 := float(p_u) * inv_fs - 1.0
	var su1 := float(p_u + p_size) * inv_fs - 1.0
	var sum := (su0 + su1) * 0.5
	var sv0 := float(p_v) * inv_fs - 1.0
	var sv1 := float(p_v + p_size) * inv_fs - 1.0
	var svm := (sv0 + sv1) * 0.5
	var up := (fn + fr * sum + fu * svm).normalized()
	var p_left := (fn + fr * su0 + fu * svm).normalized() * PLANET_RADIUS
	var p_right := (fn + fr * su1 + fu * svm).normalized() * PLANET_RADIUS
	var p_bot := (fn + fr * sum + fu * sv0).normalized() * PLANET_RADIUS
	var p_top := (fn + fr * sum + fu * sv1).normalized() * PLANET_RADIUS
	var u_tan := p_right - p_left
	u_tan = u_tan - up * u_tan.dot(up)
	var v_tan := p_top - p_bot
	v_tan = v_tan - up * v_tan.dot(up)
	# 保持右手坐标系正行列式（永不翻转面法线）
	var z_tan := v_tan if u_tan.cross(up).dot(v_tan) >= 0.0 else -v_tan
	var sy := maxf(0.05, minf(u_tan.length(), z_tan.length()))
	return Transform3D(Basis(u_tan, up * sy, z_tan), up * (PLANET_RADIUS + p_lift))


## 归一化占地框线的垂直高度，使其在任意建筑尺寸下都紧贴地面约 0.006 世界单位，零悬空视差。
static func _normalize_footprint_children(p_node: Node3D, p_sy: float) -> void:
	var inv_y := clampf(0.42 / maxf(0.08, p_sy), 0.12, 1.8)
	var pos_y := 0.004 / maxf(0.08, p_sy)
	for child_name in ["SelectFootprint", "GhostFootprint", "BlueprintFrame", "OverlayHalo"]:
		var ch := p_node.get_node_or_null(child_name) as Node3D
		if ch != null:
			ch.scale.y = inv_y
			ch.position.y = pos_y


static func _conduit_connects(p_layer: Dictionary, p_sim, p_f: int, p_u: int, p_v: int, p_du: int, p_dv: int, p_match_bldg: bool) -> bool:
	var nb := CubeSphereMapScript.step_neighbor(p_f, p_u, p_v, p_du, p_dv)
	var ntid := CubeSphereMapScript.tile_id(nb.x, nb.y, nb.z)
	if p_layer.has(ntid):
		return true
	return p_match_bldg and p_sim != null and p_sim.find_building_at_tile(ntid) >= 0


static func _emit_box(p_mesh: ImmediateMesh, p_base: Vector3, p_u: Vector3, p_v: Vector3, p_n: Vector3, p_ou: float, p_ov: float, p_oy: float, p_su: float, p_sy: float, p_sv: float, p_col: Color) -> void:
	var hu := p_u * (p_su * 0.5)
	var hv := p_v * (p_sv * 0.5)
	var c0 := p_base + p_u * p_ou + p_v * p_ov + p_n * p_oy
	var c1 := c0 + p_n * p_sy
	var b00 := c0 - hu - hv; var b10 := c0 + hu - hv; var b11 := c0 + hu + hv; var b01 := c0 - hu + hv
	var t00 := c1 - hu - hv; var t10 := c1 + hu - hv; var t11 := c1 + hu + hv; var t01 := c1 - hu + hv
	_emit_quad(p_mesh, t00, t10, t11, t01, p_n, p_col)
	var side_c := p_col * 0.78
	_emit_quad(p_mesh, b00, b10, t10, t00, -p_v, side_c)
	_emit_quad(p_mesh, b11, b01, t01, t11, p_v, side_c)
	_emit_quad(p_mesh, b10, b11, t11, t10, p_u, side_c)
	_emit_quad(p_mesh, b01, b00, t00, t01, -p_u, side_c)


static func _emit_quad(p_mesh: ImmediateMesh, a: Vector3, b: Vector3, c: Vector3, d: Vector3, n: Vector3, col: Color) -> void:
	var p1 := b
	var p3 := d
	if (c - a).cross(b - a).dot(n) < 0.0:
		p1 = d
		p3 = b
	p_mesh.surface_set_normal(n); p_mesh.surface_set_color(col); p_mesh.surface_add_vertex(a)
	p_mesh.surface_set_normal(n); p_mesh.surface_set_color(col); p_mesh.surface_add_vertex(p1)
	p_mesh.surface_set_normal(n); p_mesh.surface_set_color(col); p_mesh.surface_add_vertex(c)
	p_mesh.surface_set_normal(n); p_mesh.surface_set_color(col); p_mesh.surface_add_vertex(a)
	p_mesh.surface_set_normal(n); p_mesh.surface_set_color(col); p_mesh.surface_add_vertex(c)
	p_mesh.surface_set_normal(n); p_mesh.surface_set_color(col); p_mesh.surface_add_vertex(p3)


func _apply_building_overlay_halo(p_node: Node3D, p_b: Dictionary) -> void:
	if _overlay_mode == "normal":
		BuildingModelsScript.set_overlay_halo(p_node, false)
		return
	var dmg := bool(p_b.get("damaged", false))
	match _overlay_mode:
		"margin":
			# F7 耐受余量图层：绿充足 / 黄降效 / 橙逼近伤亡 / 红伤亡或损坏
			var m_c := float(p_b.get("tolerance_margin_c", 60.0))
			var cas := bool(p_b.get("casualties_active", false))
			if dmg or cas or m_c < 8.0:
				BuildingModelsScript.set_overlay_halo(p_node, true, Color(1.0, 0.20, 0.16))
			elif m_c < 20.0:
				BuildingModelsScript.set_overlay_halo(p_node, true, Color(1.0, 0.58, 0.18))
			elif float(p_b.get("eff_temp", 1.0)) < 0.98 or float(p_b.get("eff_rad", 1.0)) < 0.98:
				BuildingModelsScript.set_overlay_halo(p_node, true, Color(0.98, 0.84, 0.24))
			else:
				BuildingModelsScript.set_overlay_halo(p_node, true, Color(0.24, 0.90, 0.56))
		"power":
			var ep := float(p_b.get("eff_power", 1.0))
			BuildingModelsScript.set_overlay_halo(p_node, true, Color(1.0, 0.24, 0.20) if (dmg or ep < 0.25) else (Color(0.98, 0.72, 0.20) if ep < 0.9 else Color(0.32, 0.94, 0.58)))
		"water":
			var ew := float(p_b.get("eff_water", 1.0))
			if bool(p_b.get("water_frozen", false)):
				BuildingModelsScript.set_overlay_halo(p_node, true, Color(0.68, 0.92, 1.0))
			elif bool(p_b.get("barrel_fallback", false)):
				BuildingModelsScript.set_overlay_halo(p_node, true, Color(0.98, 0.76, 0.24))
			else:
				BuildingModelsScript.set_overlay_halo(p_node, true, Color(1.0, 0.24, 0.20) if (dmg or ew < 0.25) else Color(0.24, 0.84, 1.0))
		"thermal":
			var et := float(p_b.get("eff_temp", 1.0))
			BuildingModelsScript.set_overlay_halo(p_node, true, Color(1.0, 0.22, 0.18) if (dmg or et < 0.5) else (Color(0.98, 0.74, 0.22) if et < 0.95 else Color(0.26, 0.88, 0.50)))
		"radiation":
			var er := float(p_b.get("eff_rad", 1.0))
			BuildingModelsScript.set_overlay_halo(p_node, er < 0.99 or dmg, Color(0.94, 0.24, 0.96) if (dmg or er < 0.6) else Color(0.76, 0.96, 0.22))
		"logistics":
			var has_rd := bool(p_b.get("has_road", true))
			BuildingModelsScript.set_overlay_halo(p_node, true, Color(0.28, 0.92, 0.56) if has_rd else Color(1.0, 0.30, 0.24))
		"comm":
			var reg := GameState.reg_mgr.get_region(int(p_b.get("region_id", -1))) if GameState.reg_mgr != null else {}
			var fid := int(reg.get("link_fidelity", 3))
			var col := Color(0.26, 0.94, 0.62) if fid >= 3 else (Color(0.36, 0.78, 1.0) if fid == 2 else (Color(0.98, 0.76, 0.26) if fid == 1 else Color(1.0, 0.24, 0.20)))
			BuildingModelsScript.set_overlay_halo(p_node, true, col)
		_:
			BuildingModelsScript.set_overlay_halo(p_node, false)


func _rebuild_v3_vehicles_and_beacons(p_infra: InfraEngine, p_reg_mgr: RegionManager) -> void:
	for n in _unit_nodes:
		n.queue_free()
	_unit_nodes.clear()
	# 1. 区域内表现层采样车辆
	var vcap := mini(p_infra.visual_vehicles.size(), 64)
	for i in vcap:
		var v: Dictionary = p_infra.visual_vehicles[i]
		var ca := CubeSphereMapScript.id_to_tile(int(v["from_tid"]))
		var cb := CubeSphereMapScript.id_to_tile(int(v["to_tid"]))
		var da := CubeSphereMapScript.tile_to_dir(ca.x, ca.y, ca.z)
		var db := CubeSphereMapScript.tile_to_dir(cb.x, cb.y, cb.z)
		var d := da.lerp(db, float(v.get("phase", 0.5))).normalized()
		var m := BuildingModelsScript.create_moving_unit_marker("people" if str(v["kind"]) == "bus" else "material", false)
		m.set_meta("entity_kind", "vehicle")
		m.set_meta("entity_id", i)
		m.transform = _surface_transform_face(d, ca.x, 0.025)
		%MarkersRoot.add_child(m)
		_unit_nodes.append(m)

	# 2. 托管探险队标尺
	for ex_v in p_infra.expeditions:
		var ex: Dictionary = ex_v
		var path: Array = ex.get("path", [])
		if path.is_empty() or _map == null:
			continue
		var idx := clampi(int(floor(float(ex.get("progress_idx", 0.0)))), 0, path.size() - 1)
		var blk_id := int(path[idx])
		var d := _map.blk_dir[blk_id]
		var m := BuildingModelsScript.create_moving_unit_marker("explorer", false)
		m.set_meta("entity_kind", "expedition")
		m.set_meta("entity_id", int(ex.get("id", -1)))
		m.transform = _surface_transform(d, 0.12 if _locked_region_id >= 0 else 14.0)
		if _locked_region_id < 0:
			m.scale = Vector3.ONE * 35.0
		%MarkersRoot.add_child(m)
		_unit_nodes.append(m)

	# 3. 星球层区域信标（外圈按链路状态着色：绿F3 / 蓝F2 / 黄F1 / 红失联）与前代遗迹信标
	if _locked_region_id < 0 and p_reg_mgr != null and _map != null:
		for rid in p_reg_mgr.region_order:
			var reg: Dictionary = p_reg_mgr.regions[rid]
			if str(reg.get("status", "")) == "abandoned":
				continue
			var fid := int(reg.get("link_fidelity", 3))
			var col := Color(0.26, 0.96, 0.62) if fid >= 3 else (Color(0.36, 0.78, 1.0) if fid == 2 else (Color(0.98, 0.78, 0.24) if fid == 1 else Color(1.0, 0.24, 0.20)))
			var ring := MeshInstance3D.new()
			var tor := TorusMesh.new()
			tor.inner_radius = 48.0 if bool(reg["is_capital"]) else 34.0
			tor.outer_radius = 66.0 if bool(reg["is_capital"]) else 48.0
			ring.mesh = tor
			var mat := StandardMaterial3D.new()
			mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
			mat.albedo_color = col
			ring.material_override = mat
			var c := CubeSphereMapScript.id_to_tile(int(reg["center_tid"]))
			ring.transform = _surface_transform(CubeSphereMapScript.tile_to_dir(c.x, c.y, c.z), 16.0)
			ring.set_meta("entity_kind", "region_beacon")
			ring.set_meta("entity_id", rid)
			%MarkersRoot.add_child(ring)
			_unit_nodes.append(ring)
		# 前代遗迹（文明长河）
		for rblk in _map.ruins:
			var ruin: Dictionary = _map.ruins[rblk]
			if bool(ruin.get("excavated", false)):
				continue
			var mark := MeshInstance3D.new()
			var bm := BoxMesh.new()
			bm.size = Vector3(34.0, 34.0, 34.0)
			mark.mesh = bm
			var mat := StandardMaterial3D.new()
			mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
			mat.albedo_color = Color(0.98, 0.66, 0.94)
			mark.material_override = mat
			mark.transform = _surface_transform(_map.blk_dir[int(rblk)], 20.0)
			%MarkersRoot.add_child(mark)
			_unit_nodes.append(mark)

	_update_entity_selection_marker()


func set_selected_building(p_bid: int) -> void:
	_selected_building_id = p_bid
	if p_bid >= 0:
		_selected_conduit_tid = -1
		_selected_unit_id = -1
		_selected_exp_id = -1
	_update_entity_selection_marker()


func set_selected_conduit_tile(p_tid: int) -> void:
	_selected_conduit_tid = p_tid
	if p_tid >= 0:
		_selected_building_id = -1
		_selected_unit_id = -1
		_selected_exp_id = -1
	_update_entity_selection_marker()


func set_selected_unit(p_uid: int) -> void:
	_selected_unit_id = p_uid
	if p_uid >= 0:
		_selected_building_id = -1
		_selected_conduit_tid = -1
		_selected_exp_id = -1
	_update_entity_selection_marker()


func set_selected_expedition(p_eid: int) -> void:
	_selected_exp_id = p_eid
	if p_eid >= 0:
		_selected_building_id = -1
		_selected_conduit_tid = -1
		_selected_unit_id = -1
	_update_entity_selection_marker()


func clear_entity_selection() -> void:
	_selected_building_id = -1
	_selected_conduit_tid = -1
	_selected_unit_id = -1
	_selected_exp_id = -1
	_update_entity_selection_marker()


func _update_entity_selection_marker() -> void:
	if _tile_select_node == null:
		return
	var target_tid := -1
	if _selected_conduit_tid >= 0:
		target_tid = _selected_conduit_tid
	if target_tid < 0:
		_tile_select_node.visible = false
		return
	var c := CubeSphereMapScript.id_to_tile(target_tid)
	var xform := _rect_grid_transform(c.x, c.y, c.z, 1, 0.006)
	_tile_select_node.transform = xform
	_tile_select_node.visible = true


func set_placement(p_mode: String, p_id: String, p_size: int = 8) -> void:
	_placement_mode = p_mode
	_placement_id = p_id
	_placement_size = p_size
	if _ghost_node != null:
		_ghost_node.queue_free()
		_ghost_node = null
	if p_mode == "building" and not p_id.is_empty():
		_ghost_node = BuildingModelsScript.create(p_id, p_size, true)
		_ghost_node.visible = false
		%MarkersRoot.add_child(_ghost_node)


func clear_placement() -> void:
	set_placement("", "", 8)


func set_highlight_tiles(p_tids: Array) -> void:
	if p_tids.is_empty() and _highlight_nodes.is_empty():
		return
	for n in _highlight_nodes:
		n.queue_free()
	_highlight_nodes.clear()
	for tid_v in p_tids:
		var c := CubeSphereMapScript.id_to_tile(int(tid_v))
		var ring := MeshInstance3D.new()
		var torus := TorusMesh.new()
		torus.inner_radius = 110.0
		torus.outer_radius = 140.0
		torus.rings = 32
		torus.ring_segments = 8
		ring.mesh = torus
		var mat := StandardMaterial3D.new()
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		mat.albedo_color = Color(0.32, 0.96, 1.0, 0.92)
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		ring.material_override = mat
		ring.transform = _surface_transform(CubeSphereMapScript.tile_to_dir(c.x, c.y, c.z), 12.0)
		%MarkersRoot.add_child(ring)
		_highlight_nodes.append(ring)


func focus_tile(p_tid: int, p_immediate: bool = false, p_altitude: float = -1.0) -> void:
	if p_tid < 0:
		return
	if _locked_region_id >= 0:
		lock_region_at_tile(p_tid, p_altitude if p_altitude > 0.0 else _target_alt)
		return
	var c := CubeSphereMapScript.id_to_tile(p_tid)
	var dir := CubeSphereMapScript.tile_to_dir(c.x, c.y, c.z)
	_target_yaw = atan2(dir.x, dir.z)
	_target_pitch = clampf(asin(clampf(dir.y, -0.96, 0.96)), -1.38, 1.38)
	if p_altitude > 0.0:
		_target_alt = clampf(p_altitude, MIN_GLOBAL_ALT, MAX_GLOBAL_ALT)
	if p_immediate:
		_cam_yaw = _target_yaw
		_cam_pitch = _target_pitch
		_cam_alt = _target_alt
		_update_camera(0.0, true)


func play_intro_zoom() -> void:
	_cam_alt = 12800.0
	_target_alt = DEFAULT_ALTITUDE
	_update_camera(0.0, true)


func trigger_shake(p_strength: float = 0.45) -> void:
	_shake_amp = maxf(_shake_amp, p_strength)


func set_sky(p_bodies: Array, p_planet_index: int, p_rotation_deg: float) -> void:
	%SkyRoot.rotation.y = -deg_to_rad(p_rotation_deg)
	if p_bodies.size() < 4:
		return
	var planet_pos: Vector3 = p_bodies[p_planet_index]["position"]
	var slot := 0
	for i in p_bodies.size():
		if i == p_planet_index or slot >= _star_nodes.size():
			continue
		var body: Dictionary = p_bodies[i]
		var alive := bool(body.get("alive", true))
		_star_nodes[slot].visible = alive
		if not alive:
			_star_lights[slot].light_energy = 0.0
			slot += 1
			continue
		var rel: Vector3 = (body["position"] as Vector3) - planet_pos
		var dist := maxf(1.0, rel.length())
		var dir := rel / dist
		var col: Color = body.get("color", Color(1.0, 0.90, 0.65))
		_star_nodes[slot].position = dir * SKY_RADIUS
		var ang_deg := float(body.get("angular_deg", 0.53))
		var true_visual_radius := SKY_RADIUS * tan(deg_to_rad(clampf(ang_deg, 0.12, 18.0) * 0.5))
		_star_nodes[slot].scale = Vector3.ONE * maxf(140.0, true_visual_radius)
		var lum := pow(float(body.get("mass", 800.0)) / 1000.0, 2.2)
		var dist_au := maxf(0.08, float(body.get("dist_au", 1.0)))
		_star_lights[slot].light_color = col.lerp(Color.WHITE, 0.28)
		_star_lights[slot].light_energy = clampf((lum / (dist_au * dist_au)) * 1.55, 0.08, 3.8)
		var up := Vector3.UP if absf(dir.y) < 0.95 else Vector3.FORWARD
		_star_lights[slot].basis = Basis.looking_at(-dir, up)
		slot += 1


func set_climate_and_shield(p_climate: Dictionary, p_shield_strength: float) -> void:
	var s_cold := float(p_climate.get("s_cold", 0.0))
	var s_heat := float(p_climate.get("s_heat", 0.0))
	var s_rad := float(p_climate.get("s_rad", 0.0))
	_planet_mat.set_shader_parameter("s_rad", s_rad)
	var rim := Color(0.24, 0.60, 1.0, 0.46)
	if s_heat > 0.05:
		rim = rim.lerp(Color(1.0, 0.36, 0.14, 0.68), clampf(s_heat, 0.0, 1.0))
	elif s_cold > 0.05:
		rim = rim.lerp(Color(0.55, 0.85, 1.0, 0.62), clampf(s_cold, 0.0, 1.0))
	elif s_rad > 0.05:
		rim = rim.lerp(Color(0.75, 0.42, 1.0, 0.68), clampf(s_rad, 0.0, 1.0))
	_atmo_mat.set_shader_parameter("rim_color", rim)
	if _shield_mesh != null:
		_shield_mesh.visible = p_shield_strength > 0.02


func pick_tile_at_screen(p_screen_pos: Vector2) -> int:
	if _map == null or size.x <= 1.0 or size.y <= 1.0:
		return -1
	var cam := %Camera3D as Camera3D
	var sub_vp := %SubViewport as SubViewport
	var mapped := p_screen_pos * Vector2(sub_vp.size) / size
	# 减去浮心原点偏移，还原至星球地心坐标系求交！
	var origin := cam.project_ray_origin(mapped) - _planet_origin_offset
	var dir := cam.project_ray_normal(mapped)
	var b := origin.dot(dir)
	var c := origin.dot(origin) - PLANET_RADIUS * PLANET_RADIUS
	var disc := b * b - c
	if disc < 0.0:
		return -1
	var t := -b - sqrt(disc)
	if t < 0.0:
		return -1
	var hit := (origin + dir * t).normalized()
	var tc := CubeSphereMapScript.dir_to_tile(hit)
	return CubeSphereMapScript.tile_id(tc.x, tc.y, tc.z)


# ── 输入处理 ────────────────────────────────────────────

func _gui_input(p_event: InputEvent) -> void:
	if p_event is InputEventMouseButton:
		var mb := p_event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_WHEEL_UP and mb.pressed:
			if _locked_region_id >= 0:
				_target_alt = clampf(_target_alt * 0.78, MIN_REGION_ALT, MAX_REGION_ALT)
			else:
				_target_alt = clampf(_target_alt * 0.78, MIN_GLOBAL_ALT, MAX_GLOBAL_ALT)
			accept_event()
			return
		if mb.button_index == MOUSE_BUTTON_WHEEL_DOWN and mb.pressed:
			if _locked_region_id >= 0:
				_target_alt = clampf(_target_alt * 1.26, MIN_REGION_ALT, MAX_REGION_ALT)
			else:
				_target_alt = clampf(_target_alt * 1.26, MIN_GLOBAL_ALT, MAX_GLOBAL_ALT)
			accept_event()
			return
		if mb.button_index in [MOUSE_BUTTON_LEFT, MOUSE_BUTTON_RIGHT, MOUSE_BUTTON_MIDDLE]:
			if mb.pressed:
				_pointer_down = true
				_pointer_button = mb.button_index
				_down_pos = mb.position
				_last_pos = mb.position
				_dragging = false
				_last_painted_tid = -1
				# 铺设道路/管线模式在区域锁定下支持左键按住拖拽 L 形连铺
				if mb.button_index == MOUSE_BUTTON_LEFT and _placement_mode == "infra" and _locked_region_id >= 0:
					var ptid := pick_tile_at_screen(mb.position)
					if ptid >= 0:
						_last_painted_tid = ptid
			else:
				var was_drag := _dragging
				var paint_start := _last_painted_tid
				var btn := _pointer_button
				_pointer_down = false
				_dragging = false
				_last_painted_tid = -1
				if paint_start >= 0 and btn == MOUSE_BUTTON_LEFT and _placement_mode == "infra":
					var end_tid := pick_tile_at_screen(mb.position)
					if end_tid < 0:
						end_tid = paint_start
					infra_drag_completed.emit(paint_start, end_tid)
				elif not was_drag and btn == MOUSE_BUTTON_LEFT:
					_handle_click(mb.position)
				elif not was_drag and btn == MOUSE_BUTTON_RIGHT and not _placement_mode.is_empty():
					clear_placement()
			accept_event()
	elif p_event is InputEventMouseMotion:
		var mm := p_event as InputEventMouseMotion
		if _pointer_down:
			if _pointer_button == MOUSE_BUTTON_LEFT and _placement_mode == "infra" and _locked_region_id >= 0:
				var new_ptid := pick_tile_at_screen(mm.position)
				if new_ptid >= 0 and new_ptid != _hovered_tid:
					_hovered_tid = new_ptid
					_update_hover_visuals()
				accept_event()
				return
			if not _dragging and mm.position.distance_to(_down_pos) >= DRAG_THRESHOLD_PX:
				_dragging = true
			if _dragging:
				var delta := mm.position - _last_pos
				_last_pos = mm.position
				if _locked_region_id >= 0:
					if _pointer_button == MOUSE_BUTTON_MIDDLE:
						_region_target_tilt = clampf(_region_target_tilt + delta.y * 0.005, 0.08, 1.15)
						_region_rot -= delta.x * 0.004
					else:
						var pan_speed := _cam_alt * 0.00145
						var cr := cos(_region_rot)
						var sr := sin(_region_rot)
						var dx := -delta.x * pan_speed
						var dy := delta.y * pan_speed
						_region_target_pan.x = clampf(_region_target_pan.x + dx * cr - dy * sr, -REGION_PAN_LIMIT, REGION_PAN_LIMIT)
						_region_target_pan.y = clampf(_region_target_pan.y + dx * sr + dy * cr, -REGION_PAN_LIMIT, REGION_PAN_LIMIT)
				else:
					var sens := 0.0038 * clampf(_cam_alt / DEFAULT_ALTITUDE, 0.04, 1.5)
					_target_yaw -= delta.x * sens
					_target_pitch = clampf(_target_pitch + delta.y * sens, -1.42, 1.42)
					_vel_yaw = -delta.x * sens * 0.18
					_vel_pitch = delta.y * sens * 0.18
				accept_event()
				return
		var new_hover := pick_tile_at_screen(mm.position)
		if new_hover != _hovered_tid:
			_hovered_tid = new_hover
			_update_hover_visuals()
			tile_hovered.emit(_hovered_tid)


func _handle_keyboard_pan(p_delta: float) -> void:
	if _locked_region_id < 0:
		return
	var spd := _cam_alt * 0.85 * p_delta
	var mv := Vector2.ZERO
	if Input.is_key_pressed(KEY_W) or Input.is_key_pressed(KEY_UP):
		mv.y += spd
	if Input.is_key_pressed(KEY_S) or Input.is_key_pressed(KEY_DOWN):
		mv.y -= spd
	if Input.is_key_pressed(KEY_A) or Input.is_key_pressed(KEY_LEFT):
		mv.x -= spd
	if Input.is_key_pressed(KEY_D) or Input.is_key_pressed(KEY_RIGHT):
		mv.x += spd
	if mv.length_squared() > 0.0:
		_region_target_pan.x = clampf(_region_target_pan.x + mv.x, -REGION_PAN_LIMIT, REGION_PAN_LIMIT)
		_region_target_pan.y = clampf(_region_target_pan.y + mv.y, -REGION_PAN_LIMIT, REGION_PAN_LIMIT)
	if Input.is_key_pressed(KEY_Q):
		_region_target_tilt = clampf(_region_target_tilt - p_delta * 0.9, 0.08, 1.15)
	if Input.is_key_pressed(KEY_E):
		_region_target_tilt = clampf(_region_target_tilt + p_delta * 0.9, 0.08, 1.15)


func _pick_moving_entity_at_screen(p_screen_pos: Vector2) -> Dictionary:
	if _unit_nodes.is_empty() or size.x <= 1.0 or size.y <= 1.0:
		return {}
	var cam := %Camera3D as Camera3D
	var sub_vp := %SubViewport as SubViewport
	var mapped := p_screen_pos * Vector2(sub_vp.size) / size
	var best_dist := 26.0
	var best := {}
	for n in _unit_nodes:
		if not is_instance_valid(n) or not n.is_inside_tree():
			continue
		var wp := n.global_position
		if cam.is_position_behind(wp):
			continue
		var sp := cam.unproject_position(wp)
		var d := sp.distance_to(mapped)
		if d < best_dist:
			best_dist = d
			best = {
				"kind": str(n.get_meta("entity_kind", "")),
				"id": int(n.get_meta("entity_id", -1)),
			}
	return best


func _handle_click(p_pos: Vector2) -> void:
	var tid := pick_tile_at_screen(p_pos)
	if tid < 0:
		empty_clicked.emit()
		return
	if not _placement_mode.is_empty():
		tile_clicked.emit(tid)
		return
	# 1. 优先命中星球层区域信标或探险队
	var hit_unit := _pick_moving_entity_at_screen(p_pos)
	if not hit_unit.is_empty() and int(hit_unit.get("id", -1)) >= 0:
		var ek := str(hit_unit["kind"])
		if ek == "region_beacon":
			region_beacon_clicked.emit(int(hit_unit["id"]))
			return
		elif ek == "expedition":
			expedition_clicked.emit(int(hit_unit["id"]))
			return
	# 2. 命中固定建筑
	if GameState.sim != null:
		var hit_bid: int = GameState.sim.find_building_at_tile(tid)
		if hit_bid >= 0:
			building_clicked.emit(hit_bid)
			return
	# 3. 命中无向道路或管线格
	if GameState.infra != null and GameState.infra.has_any_infra_at_tile(tid):
		infra_tile_clicked.emit(tid)
		return
	var c := CubeSphereMapScript.id_to_tile(tid)
	var rid := CubeSphereMapScript.region_id_of(c.x, c.y, c.z)
	if _locked_region_id < 0 and _anim_time - _last_click_time < 0.36 and rid == _last_click_region:
		region_double_clicked.emit(rid)
		_last_click_time = 0.0
		return
	_last_click_time = _anim_time
	_last_click_region = rid
	tile_clicked.emit(tid)


func _update_hover_visuals() -> void:
	if _hovered_tid < 0:
		_planet_mat.set_shader_parameter("hover_valid", 0)
		if _ghost_node != null:
			_ghost_node.visible = false
		hover_precheck_changed.emit({})
		return
	var c := CubeSphereMapScript.id_to_tile(_hovered_tid)
	var d := CubeSphereMapScript.tile_to_dir(c.x, c.y, c.z)
	_planet_mat.set_shader_parameter("hover_dir", d)
	if _ghost_node != null and _placement_mode == "building":
		var chk := {"ok": false, "reason": ""}
		if GameState.sim != null and not _placement_id.is_empty():
			chk = GameState.sim.check_placement(_placement_id, _hovered_tid)
		var b_ok := bool(chk.get("ok", false))
		_planet_mat.set_shader_parameter("hover_valid", 0)
		_ghost_node.visible = true
		var draw_sz := mini(_placement_size, 180)
		var gxform := _rect_grid_transform(c.x, c.y, c.z, draw_sz, -0.002)
		_ghost_node.transform = gxform
		_normalize_footprint_children(_ghost_node, gxform.basis.y.length())
		BuildingModelsScript.set_ghost_valid(_ghost_node, b_ok)
		hover_precheck_changed.emit(chk)
		return
	var ok := _map != null and _map.is_buildable_tile(c.x, c.y, c.z)
	if ok and _placement_mode == "infra" and GameState.sim != null:
		ok = GameState.sim.find_building_at_tile(_hovered_tid) < 0
	_planet_mat.set_shader_parameter("hover_valid", 1 if ok else -1)
	hover_precheck_changed.emit({})


# ── 内部渲染与相机更新 ──────────────────────────────────

func _setup_environment() -> void:
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.006, 0.010, 0.020)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.20, 0.25, 0.36)
	env.ambient_light_energy = 0.48
	%WorldEnvironment.environment = env


func _setup_starfield() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 202607
	var mesh := ImmediateMesh.new()
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.vertex_color_use_as_albedo = true
	mesh.surface_begin(Mesh.PRIMITIVE_POINTS, mat)
	for _i in 1800:
		var dir := Vector3(rng.randf_range(-1.0, 1.0), rng.randf_range(-1.0, 1.0), rng.randf_range(-1.0, 1.0)).normalized()
		var bright := rng.randf_range(0.28, 0.96)
		mesh.surface_set_color(Color(bright, bright * 0.96, bright))
		mesh.surface_add_vertex(dir * 130000.0)
	mesh.surface_end()
	var inst := MeshInstance3D.new()
	inst.mesh = mesh
	%Starfield.add_child(inst)


func _setup_planet_meshes() -> void:
	var sphere := SphereMesh.new()
	sphere.radius = PLANET_RADIUS - 0.85
	sphere.height = (PLANET_RADIUS - 0.85) * 2.0
	sphere.radial_segments = 192
	sphere.rings = 96
	%PlanetMesh.mesh = sphere

	var shader := Shader.new()
	shader.code = PLANET_SHADER_CODE
	_planet_mat = ShaderMaterial.new()
	_planet_mat.shader = shader
	%PlanetMesh.material_override = _planet_mat

	_region_patch_mesh = MeshInstance3D.new()
	_region_patch_mesh.name = "LockedRegionPatch"
	_region_patch_mesh.visible = false
	%PlanetRoot.add_child(_region_patch_mesh)

	var atmo := SphereMesh.new()
	atmo.radius = PLANET_RADIUS * 1.032
	atmo.height = PLANET_RADIUS * 2.064
	atmo.radial_segments = 96
	atmo.rings = 48
	%AtmosphereMesh.mesh = atmo
	var ash := Shader.new()
	ash.code = ATMO_SHADER_CODE
	_atmo_mat = ShaderMaterial.new()
	_atmo_mat.shader = ash
	%AtmosphereMesh.material_override = _atmo_mat

	_shield_mesh = MeshInstance3D.new()
	var ss := SphereMesh.new()
	ss.radius = PLANET_RADIUS * 1.068
	ss.height = PLANET_RADIUS * 2.136
	ss.radial_segments = 64
	ss.rings = 32
	_shield_mesh.mesh = ss
	var shs := Shader.new()
	shs.code = SHIELD_SHADER_CODE
	_shield_mat = ShaderMaterial.new()
	_shield_mat.shader = shs
	_shield_mesh.material_override = _shield_mat
	_shield_mesh.visible = false
	%AtmosphereMesh.get_parent().add_child(_shield_mesh)


func _setup_stars_and_lights() -> void:
	var corona_shader := Shader.new()
	corona_shader.code = STAR_CORONA_SHADER
	for i in 3:
		var holder := Node3D.new()
		holder.name = "Star_%d" % i
		var core := MeshInstance3D.new()
		var s := SphereMesh.new()
		s.radius = 1.0; s.height = 2.0; s.radial_segments = 24; s.rings = 12
		core.mesh = s
		var cmat := StandardMaterial3D.new()
		cmat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		cmat.albedo_color = Color(1.0, 0.94, 0.80)
		core.material_override = cmat
		holder.add_child(core)

		var corona := MeshInstance3D.new()
		var cs := SphereMesh.new()
		cs.radius = 2.6; cs.height = 5.2; cs.radial_segments = 24; cs.rings = 12
		corona.mesh = cs
		var comat := ShaderMaterial.new()
		comat.shader = corona_shader
		corona.material_override = comat
		holder.add_child(corona)

		%StarsRoot.add_child(holder)
		_star_nodes.append(holder)

		var light := DirectionalLight3D.new()
		light.shadow_enabled = false
		%LightsRoot.add_child(light)
		_star_lights.append(light)


## 严格遵守软黑雾：仅绘制已勘探 1,200m 区块内显露的 3×3 矿藏点位
func _rebuild_deposits() -> void:
	for child in %DepositsRoot.get_children():
		child.queue_free()
	if _map == null:
		return
	var entries: Array = []
	var sat_on: bool = _map.satellite_weather_active
	for bid in CubeSphereMapScript.TOTAL_BLOCKS:
		if not sat_on and _map.blk_explored[bid] == 0:
			continue
		if _map.blk_land_frac[bid] < 0.15:
			continue
		var bc := CubeSphereMapScript.block_coords(bid)
		var grid: Array = _map.get_block_mineral_grid(bid)
		for sc_v in grid:
			var sc: Dictionary = sc_v
			var k := int(sc["kind"])
			if k <= 0 or float(sc["tons"]) < 10.0:
				continue
			var cu := bc.y * CubeSphereMapScript.BLOCK_SIZE + int(sc["su"]) * CubeSphereMapScript.SUBCELL_SIZE + CubeSphereMapScript.SUBCELL_SIZE / 2
			var cv := bc.z * CubeSphereMapScript.BLOCK_SIZE + int(sc["sv"]) * CubeSphereMapScript.SUBCELL_SIZE + CubeSphereMapScript.SUBCELL_SIZE / 2
			var dir := CubeSphereMapScript.tile_to_dir(bc.x, cu, cv)
			entries.append({"dir": dir, "kind": k})
			if entries.size() >= 1200:
				break
		if entries.size() >= 1200:
			break
	if entries.is_empty():
		return
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	var cyl := CylinderMesh.new()
	cyl.top_radius = 0.45; cyl.bottom_radius = 1.15; cyl.height = 0.95; cyl.radial_segments = 6
	mm.mesh = cyl
	mm.instance_count = entries.size()
	for i in entries.size():
		var e: Dictionary = entries[i]
		mm.set_instance_transform(i, _surface_transform(e["dir"] as Vector3, 0.42))
		var k := int(e["kind"])
		var col := Color(0.64, 0.78, 0.94)
		match k:
			CubeSphereMapScript.DEP_IRON: col = Color(0.66, 0.76, 0.90)
			CubeSphereMapScript.DEP_COPPER: col = Color(0.96, 0.52, 0.24)
			CubeSphereMapScript.DEP_SILICA: col = Color(0.88, 0.93, 0.99)
			CubeSphereMapScript.DEP_FUEL: col = Color(0.92, 0.68, 0.24)
			CubeSphereMapScript.DEP_RARE: col = Color(0.78, 0.36, 0.98)
		mm.set_instance_color(i, col)
	var mmi := MultiMeshInstance3D.new()
	mmi.name = "DepositsMultiMesh"
	mmi.multimesh = mm
	var mat := StandardMaterial3D.new()
	mat.vertex_color_use_as_albedo = true
	mat.metallic = 0.48
	mat.roughness = 0.32
	mmi.material_override = mat
	%DepositsRoot.add_child(mmi)


static func _face_tangent_axes(p_dir: Vector3, p_face: int) -> Array[Vector3]:
	var u := (CubeSphereMapScript.FACE_RIGHTS[p_face] - p_dir * CubeSphereMapScript.FACE_RIGHTS[p_face].dot(p_dir)).normalized()
	var v := p_dir.cross(u).normalized()
	if v.dot(CubeSphereMapScript.FACE_UPS[p_face]) < 0.0:
		v = -v
	return [u, v]


func _surface_transform_face(p_dir: Vector3, p_face: int, p_lift: float = 0.0) -> Transform3D:
	var up := p_dir.normalized()
	var uv := _face_tangent_axes(up, p_face)
	var right: Vector3 = uv[0]
	var fwd := right.cross(up).normalized()
	var b := Basis(right, up, fwd).orthonormalized()
	return Transform3D(b, up * (PLANET_RADIUS + p_lift))


func _surface_transform(p_dir: Vector3, p_lift: float = 0.0) -> Transform3D:
	var up := p_dir.normalized()
	var ref := Vector3.UP if absf(up.y) < 0.96 else Vector3.RIGHT
	var right := ref.cross(up).normalized()
	var forward := up.cross(right).normalized()
	var b := Basis(right, up, forward).orthonormalized()
	return Transform3D(b, up * (PLANET_RADIUS + p_lift))


func _update_camera(p_delta: float, p_immediate: bool) -> void:
	var cam := %Camera3D as Camera3D
	var k := 1.0 if p_immediate else (1.0 - exp(-p_delta * 10.0))
	_cam_alt = lerpf(_cam_alt, _target_alt, k)

	cam.near = clampf(_cam_alt * 0.035, 0.08, 45.0)
	cam.far = maxf(180000.0, _cam_alt * 32.0)

	if _locked_region_id >= 0:
		_region_pan = _region_pan.lerp(_region_target_pan, k)
		_region_tilt = lerpf(_region_tilt, _region_target_tilt, k)
		var ground_dir := (_region_center_dir * PLANET_RADIUS + _region_right * _region_pan.x + _region_up * _region_pan.y).normalized()
		# 原点偏移后的局部世界坐标（贴近原点，零 float32 精度损失）
		var ground_pos_world := (ground_dir - _region_center_dir) * PLANET_RADIUS
		var local_up := (_region_up - ground_dir * _region_up.dot(ground_dir)).normalized()
		var local_right := local_up.cross(ground_dir).normalized()
		var cr := cos(_region_rot)
		var sr := sin(_region_rot)
		var back_dir := (-local_up * cr + local_right * sr).normalized()
		var cam_offset := (ground_dir * cos(_region_tilt) + back_dir * sin(_region_tilt)) * _cam_alt
		cam.position = ground_pos_world + cam_offset
		cam.look_at(ground_pos_world, local_up if absf(ground_dir.dot(local_up)) < 0.95 else Vector3.UP)
		return

	if not _pointer_down:
		_target_yaw += _vel_yaw
		_target_pitch = clampf(_target_pitch + _vel_pitch, -1.42, 1.42)
		var damp := exp(-p_delta * 7.0)
		_vel_yaw *= damp
		_vel_pitch *= damp
	_cam_yaw = lerpf(_cam_yaw, _target_yaw, k)
	_cam_pitch = lerpf(_cam_pitch, _target_pitch, k)
	var dist := PLANET_RADIUS + _cam_alt
	var pos := Vector3(
		cos(_cam_pitch) * sin(_cam_yaw),
		sin(_cam_pitch),
		cos(_cam_pitch) * cos(_cam_yaw)
	) * dist
	if _shake_amp > 0.001:
		pos += Vector3(sin(_anim_time * 41.0), cos(_anim_time * 37.0), sin(_anim_time * 29.0)) * (_shake_amp * 14.0)
	cam.position = pos
	cam.look_at(Vector3.ZERO, Vector3.UP)
