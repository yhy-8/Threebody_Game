extends Control
## 第一版 3D Cube-Sphere 超巨写实星球与区域锁定微操视图：
## - 星球半径 PLANET_RADIUS = 1000.0，承载 6,534 块 128×128 气候区块（726 大区，1.07 亿格！）超大壮观尺度；
## - 支持无极缩放：从全球轨道视角（距地表 2,800）直潜地表街区级微操（离地高度仅 2.0 单位！），动态调节近远裁面零 Z-fighting；
## - 区域锁定局部高精度曲面补丁（毫米级曲率贴合），杜绝高半径球面建筑悬空；
## - 真实四邻域自动连通 3D 工业路网与管廊（带混凝土路缘石/车道线/交叉口的沥青道路 + 立体架空输水/调温管道 + 铁塔架空电网 + 光纤通信廊道）。

signal tile_hovered(tile_id: int)
signal tile_clicked(tile_id: int)
signal building_clicked(building_id: int)
signal line_clicked(line_id: int)
signal region_double_clicked(region_id: int)
signal region_lock_changed(region_id: int)
signal empty_clicked()

const CubeSphereMapScript = preload("res://scripts/sim/cube_sphere_map.gd")
const BuildingModelsScript = preload("res://scripts/rendering/building_models.gd")

const PLANET_RADIUS := 1000.0
const SKY_RADIUS := 18000.0
const MIN_REGION_ALT := 2.0
const MAX_REGION_ALT := 110.0    # 锁定区域内最高可俯瞰整个 384×384 大区，绝不因缩小误退出锁定！
const MIN_GLOBAL_ALT := 340.0    # 全球宏观轨道最低安全高度，与区域锁定微操彻底解耦无逻辑冲突
const DEFAULT_ALTITUDE := 1320.0
const MAX_GLOBAL_ALT := 2800.0
const REGION_PAN_LIMIT := 72.0   # 覆盖 384×384 巨型大区（宽约 143 世界单位）
const DRAG_THRESHOLD_PX := 6.0

const OVERLAY_MODE_IDS := {
	"normal": 0,
	"power": 1,
	"water": 2,
	"thermal": 3,
	"radiation": 4,
	"logistics": 5,
	"comm": 6,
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
uniform float cam_alt = 1320.0;
uniform float region_locked = 0.0;
uniform int hover_valid = 0;
uniform vec3 hover_dir = vec3(0.0, 1.0, 0.0);
uniform float hover_radius_deg = 0.08;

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
	vec2 df = max(fwidth(coord), vec2(0.0002));
	vec2 line = smoothstep(df * (thickness + 0.8), df * max(0.25, thickness - 0.5), f);
	return max(line.x, line.y);
}

// 缺氧风格温度热力色谱（t ∈ [0,1] 对应 -60°C ~ +120°C）
vec3 thermal_ramp(float t) {
	vec3 c0 = vec3(0.08, 0.16, 0.72); // -60°C 深极寒蓝
	vec3 c1 = vec3(0.14, 0.68, 0.96); //   0°C 冰青
	vec3 c2 = vec3(0.20, 0.82, 0.42); //  20°C 宜居绿
	vec3 c3 = vec3(0.96, 0.86, 0.22); //  42°C 炎黄
	vec3 c4 = vec3(0.98, 0.42, 0.14); //  72°C 灼橙
	vec3 c5 = vec3(0.94, 0.12, 0.18); // 110°C 致命红
	if (t < 0.33) return mix(c0, c1, t / 0.33);
	if (t < 0.46) return mix(c1, c2, (t - 0.33) / 0.13);
	if (t < 0.58) return mix(c2, c3, (t - 0.46) / 0.12);
	if (t < 0.76) return mix(c3, c4, (t - 0.58) / 0.18);
	return mix(c4, c5, clamp((t - 0.76) / 0.24, 0.0, 1.0));
}

// 缺氧风格辐射热力色谱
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

	vec3 base = texture(albedo_tex, uv).rgb;
	vec4 clim = texture(climate_tex, uv);
	vec4 ov_data = texture(overlay_tex, uv);
	float ice_v = clim.r;
	float heat_v = clim.g;
	float cloud_v = clim.b;
	float city_v = clim.a;
	float is_ocean = smoothstep(0.015, 0.065, base.b - base.r);

	float macro_n = fbm3(d * 28.0);
	float mid_n = fbm3(d * 220.0);
	float micro_n = fbm3(d * 1800.0);
	float detail_k = mix(0.84, 1.16, macro_n * 0.45 + mid_n * 0.35 + micro_n * 0.20);
	vec3 land_tex = base * detail_k;
	vec3 sea_tex = base * mix(0.92, 1.08, fbm3(d * 90.0 + vec3(anim_time * 0.03, 0.0, -anim_time * 0.02)));
	base = mix(land_tex, sea_tex, is_ocean);

	float snow_noise = clamp(ice_v + (macro_n - 0.45) * 0.24, 0.0, 1.0);
	vec3 snow_col = mix(vec3(0.75, 0.83, 0.91), vec3(0.93, 0.96, 1.0), snow_noise);
	base = mix(base, snow_col, smoothstep(0.10, 0.72, snow_noise) * 0.90);

	vec3 parched = mix(base, vec3(0.54, 0.28, 0.12) * mix(0.85, 1.15, micro_n), heat_v * 0.75);
	vec3 boiled_sea = mix(base, vec3(0.06, 0.11, 0.17), heat_v * 0.55);
	base = mix(parched, boiled_sea, is_ocean);

	float cloud_fade = smoothstep(90.0, 420.0, cam_alt) * (overlay_mode == 0 ? 1.0 : 0.0);
	vec3 wind_p = vec3(d.x * 5.2 + anim_time * 0.008, d.y * 8.4, d.z * 5.2 - anim_time * 0.006);
	float swirl = fbm3(wind_p + vec3(fbm3(wind_p * 1.8) * 0.9));
	float global_cloud = smoothstep(0.52, 0.82, swirl) * (0.28 + 0.55 * cloud_v);
	float c_mask = clamp(global_cloud * cloud_fade, 0.0, 0.74);
	base *= (1.0 - c_mask * 0.16);
	base = mix(base, vec3(0.88, 0.91, 0.96), c_mask);

	// 4. 仅在建造/铺网模式下显示精密 1×1 与 128×128 施工网格（平时 100% 清爽无杂乱！）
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
	float tile_grid_alpha = show_build_grid * smoothstep(32.0, 8.0, cam_alt) * 0.42;
	float g_tile = grid_line(face01 * 4224.0, 0.75) * tile_grid_alpha * (1.0 - is_ocean * 0.65);
	float g_block = grid_line(face01 * 33.0, 1.0) * (show_build_grid * 0.32 + (overlay_mode == 3 || overlay_mode == 4 ? 0.18 : 0.0));

	vec3 emit = base * 0.045;

	// 5. 缺氧风格专业分析视图着色覆盖（电网/水网/温度/辐射/物流/通信）
	float luma = dot(base, vec3(0.299, 0.587, 0.114));
	if (overlay_mode == 1 || overlay_mode == 5 || overlay_mode == 6) {
		// 蓝图暗底衬托高亮管网
		vec3 bp = vec3(0.055, 0.085, 0.13) + vec3(0.11, 0.15, 0.21) * luma;
		base = mix(bp, vec3(0.03, 0.06, 0.11), is_ocean);
		emit = base * 0.35;
	} else if (overlay_mode == 2) {
		// 水网与水态视图：液态水亮青、结冰雪白、干旱褐暗
		vec3 w_dry = vec3(0.24, 0.17, 0.11);
		vec3 w_ice = vec3(0.76, 0.90, 0.98);
		vec3 w_liq = vec3(0.10, 0.58, 0.88);
		float ws = ov_data.b;
		vec3 w_col = ws < 0.3 ? w_dry : (ws < 0.75 ? w_ice : w_liq);
		vec3 bp_w = mix(w_col * (0.55 + 0.45 * luma), vec3(0.08, 0.62, 0.95), is_ocean);
		base = bp_w;
		emit = bp_w * 0.42;
	} else if (overlay_mode == 3) {
		// 温度热力视图
		vec3 tcol = thermal_ramp(ov_data.r) * (0.72 + 0.28 * detail_k);
		base = mix(tcol, tcol * 0.65, is_ocean * 0.5);
		emit = base * 0.58;
	} else if (overlay_mode == 4) {
		// 电离辐射热力视图
		vec3 rcol = radiation_ramp(ov_data.g) * (0.74 + 0.26 * detail_k);
		base = rcol;
		emit = base * 0.56;
	} else {
		if (heat_v > 0.80) {
			emit += vec3(0.95, 0.28, 0.06) * (heat_v - 0.80) * 1.4;
		}
		if (s_rad > 0.08) {
			float band = smoothstep(52.0, 64.0, lat_deg) * (1.0 - smoothstep(76.0, 86.0, lat_deg));
			float wave = 0.5 + 0.5 * sin(lon * 8.0 + anim_time * 1.4 + lat * 10.0);
			emit += mix(vec3(0.18, 0.95, 0.62), vec3(0.64, 0.34, 1.0), wave) * band * wave * clamp(s_rad, 0.0, 1.5) * 0.68;
		}
		float city_macro = smoothstep(140.0, 520.0, cam_alt);
		float city_dots = smoothstep(0.68, 0.88, noise3(d * 680.0)) * smoothstep(0.55, 0.82, noise3(d * 240.0));
		emit += vec3(1.0, 0.82, 0.45) * city_v * city_dots * city_macro * 1.2;
	}

	emit += vec3(0.32, 0.88, 1.0) * (g_tile * 0.55 + g_block * 0.35);

	if (hover_valid != 0) {
		float ang = degrees(acos(clamp(dot(d, normalize(hover_dir)), -1.0, 1.0)));
		float ring = smoothstep(hover_radius_deg * 1.25, hover_radius_deg * 0.95, ang) * smoothstep(hover_radius_deg * 0.65, hover_radius_deg * 0.90, ang);
		vec3 hcol = hover_valid > 0 ? vec3(0.35, 1.0, 0.66) : vec3(1.0, 0.38, 0.35);
		emit += hcol * ring * 1.15;
	}

	ALBEDO = base;
	float land_rough = mix(0.90, 0.72, micro_n);
	float sea_rough = mix(0.20, 0.78, clamp(ice_v * 1.5 + c_mask, 0.0, 1.0));
	ROUGHNESS = overlay_mode == 0 ? mix(land_rough, sea_rough, is_ocean) : 0.88;
	METALLIC = overlay_mode == 0 ? mix(0.02, 0.10, is_ocean * (1.0 - c_mask)) : 0.02;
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

# 双模态无缝镜头：全球球面轨道 ↔ 区域锁定微操（9 块 128×128 = 384×384 格）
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
var _region_tilt: float = 0.42
var _region_target_tilt: float = 0.42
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
var _anim_time: float = 0.0
var _shake_amp: float = 0.0

var _building_nodes: Dictionary = {}
var _building_items: Dictionary = {}
var _conduit_mesh: MeshInstance3D
var _conduit_glow_mesh: MeshInstance3D
var _grid_mesh: MeshInstance3D
var _unit_nodes: Array[Node3D] = []
var _star_nodes: Array[Node3D] = []
var _star_lights: Array[DirectionalLight3D] = []
var _highlight_nodes: Array[Node3D] = []
var _ghost_node: Node3D
var _placement_mode: String = ""
var _placement_id: String = ""
var _placement_size: int = 2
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

	# 立体受光 PBR 道路/路缘/管廊/铁塔网格
	_conduit_mesh = MeshInstance3D.new()
	_conduit_mesh.name = "ConduitsPBRMesh"
	_conduit_mesh.mesh = ImmediateMesh.new()
	var cmat := StandardMaterial3D.new()
	cmat.vertex_color_use_as_albedo = true
	cmat.roughness = 0.56
	cmat.metallic = 0.28
	_conduit_mesh.material_override = cmat
	%PlanetRoot.add_child(_conduit_mesh)

	# 发光架空电缆/光缆节点网格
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

	_update_camera(0.0, true)


func _process(p_delta: float) -> void:
	_anim_time += p_delta
	if _planet_mat != null:
		_planet_mat.set_shader_parameter("anim_time", _anim_time)
		_planet_mat.set_shader_parameter("cam_alt", _cam_alt)
		_planet_mat.set_shader_parameter("region_locked", 1.0 if _locked_region_id >= 0 else 0.0)
		_planet_mat.set_shader_parameter("show_build_grid", 1.0 if not _placement_mode.is_empty() else 0.0)
		_planet_mat.set_shader_parameter("hover_radius_deg", clampf(_cam_alt * 0.00085, 0.012, 0.55))
	if _grid_mesh != null:
		_grid_mesh.visible = (_locked_region_id >= 0) and (not _placement_mode.is_empty() or _overlay_mode != "normal")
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
	var cimg: Image = _map.generate_climate_mask_image(p_buildings, 256, 128)
	if _climate_tex == null:
		_climate_tex = ImageTexture.create_from_image(cimg)
		_planet_mat.set_shader_parameter("climate_tex", _climate_tex)
	else:
		_climate_tex.update(cimg)
	var oimg: Image = _map.generate_overlay_data_image(256, 128)
	if _overlay_tex == null:
		_overlay_tex = ImageTexture.create_from_image(oimg)
		_planet_mat.set_shader_parameter("overlay_tex", _overlay_tex)
	else:
		_overlay_tex.update(oimg)
	_last_climate_ver = _map.climate_version


## 切换缺氧风格专业分析视图（normal / power / water / thermal / radiation / logistics / comm）
func set_overlay_mode(p_mode: String) -> void:
	if not OVERLAY_MODE_IDS.has(p_mode):
		p_mode = "normal"
	_overlay_mode = p_mode
	if _planet_mat != null:
		_planet_mat.set_shader_parameter("overlay_mode", int(OVERLAY_MODE_IDS[p_mode]))
	if GameState.sim != null and GameState.net != null:
		sync_world(GameState.sim.buildings, GameState.net)


func get_overlay_mode() -> String:
	return _overlay_mode


func sync_world(p_buildings: Dictionary, p_net) -> void:
	if _map != null and _map.climate_version != _last_climate_ver:
		_refresh_climate_texture(p_buildings)
	var seen: Dictionary = {}
	_building_items.clear()
	for bid_k in p_buildings:
		var bid := int(bid_k)
		var b: Dictionary = p_buildings[bid_k]
		seen[bid] = true
		_building_items[bid] = b
		var btype := str(b["type"])
		var bsize := int(b["size"])
		var existing: Node3D = _building_nodes.get(bid, null)
		if existing != null and str(existing.get_meta("building_type", "")) != btype:
			existing.queue_free()
			_building_nodes.erase(bid)
			existing = null
		if existing == null:
			var node := BuildingModelsScript.create(btype, bsize, false)
			node.set_meta("building_id", bid)
			var f := int(b["face"])
			var dir := CubeSphereMapScript.rect_center_dir(f, int(b["u"]), int(b["v"]), bsize)
			node.transform = _surface_transform_face(dir, f, -0.015)
			%BuildingsRoot.add_child(node)
			_building_nodes[bid] = node
		BuildingModelsScript.update(_building_nodes[bid], b, bid == _selected_building_id, _anim_time)
		_apply_building_overlay_halo(_building_nodes[bid], b, p_net)

	for bid in _building_nodes.keys():
		if not seen.has(bid):
			(_building_nodes[bid] as Node3D).queue_free()
			_building_nodes.erase(bid)

	if p_net != null:
		_rebuild_conduits(p_net, GameState.sim.occupied_tiles if GameState.sim != null else {})
		_rebuild_moving_units(p_net.moving_units)


# ── 区域锁定微操视角（9 块 128×128 = 384×384 格） ──────────

func is_region_locked() -> bool:
	return _locked_region_id >= 0


func get_locked_region_id() -> int:
	return _locked_region_id


func lock_region(p_region_id: int, p_initial_altitude: float = 18.0) -> void:
	if _map == null or p_region_id < 0 or p_region_id >= _map.regions.size():
		return
	_locked_region_id = p_region_id
	var reg: Dictionary = _map.regions[p_region_id]
	var f := int(reg["face"])
	_region_center_dir = (reg["dir"] as Vector3).normalized()
	_region_right = (CubeSphereMapScript.FACE_RIGHTS[f] - _region_center_dir * CubeSphereMapScript.FACE_RIGHTS[f].dot(_region_center_dir)).normalized()
	_region_up = (CubeSphereMapScript.FACE_UPS[f] - _region_center_dir * CubeSphereMapScript.FACE_UPS[f].dot(_region_center_dir)).normalized()
	_region_pan = Vector2.ZERO
	_region_target_pan = Vector2.ZERO
	_region_target_tilt = 0.44
	_target_alt = clampf(p_initial_altitude, MIN_REGION_ALT, MAX_REGION_ALT)
	_rebuild_region_surface_patch(p_region_id)
	_rebuild_region_grid(p_region_id)
	region_lock_changed.emit(_locked_region_id)


func lock_region_at_tile(p_tid: int, p_initial_altitude: float = 11.0) -> void:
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
	_target_yaw = atan2(d.x, d.z)
	_target_pitch = clampf(asin(clampf(d.y, -0.96, 0.96)), -1.38, 1.38)
	_target_alt = maxf(MIN_GLOBAL_ALT, 920.0)
	(_grid_mesh.mesh as ImmediateMesh).clear_surfaces()
	if _region_patch_mesh != null:
		_region_patch_mesh.visible = false
	region_lock_changed.emit(-1)


## 构建毫米级曲率贴合的局部高精度地形曲面（48×48 格，曲率矢高误差仅 0.001 单位），杜绝大半径球面微操建筑悬空！
func _rebuild_region_surface_patch(p_region_id: int) -> void:
	if _map == null or p_region_id < 0 or p_region_id >= _map.regions.size():
		return
	var reg: Dictionary = _map.regions[p_region_id]
	var f := int(reg["face"])
	var u0 := float(int(reg["u0"])) - 48.0
	var v0 := float(int(reg["v0"])) - 48.0
	var span := float(CubeSphereMapScript.REGION_SIZE) + 96.0
	var segs := 48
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

	# 绘制 384×384 巨型大区外框（亮青）+ 9 块 128×128 气候区块分割线（淡青）
	for step_u in range(0, CubeSphereMapScript.REGION_SIZE + 1, CubeSphereMapScript.BLOCK_SIZE):
		var is_outer := step_u == 0 or step_u == CubeSphereMapScript.REGION_SIZE
		var col := Color(0.30, 0.94, 1.0, 0.80) if is_outer else Color(0.36, 0.76, 0.98, 0.42)
		mesh.surface_begin(Mesh.PRIMITIVE_LINE_STRIP)
		for lv in range(0, CubeSphereMapScript.REGION_SIZE + 1, 16):
			var su := (float(u0 + step_u) / float(CubeSphereMapScript.FACE_SIZE)) * 2.0 - 1.0
			var sv := (float(v0 + lv) / float(CubeSphereMapScript.FACE_SIZE)) * 2.0 - 1.0
			var p := (CubeSphereMapScript.FACE_NORMALS[f] + CubeSphereMapScript.FACE_RIGHTS[f] * su + CubeSphereMapScript.FACE_UPS[f] * sv).normalized() * lift
			mesh.surface_set_color(col)
			mesh.surface_add_vertex(p)
		mesh.surface_end()

	for step_v in range(0, CubeSphereMapScript.REGION_SIZE + 1, CubeSphereMapScript.BLOCK_SIZE):
		var is_outer := step_v == 0 or step_v == CubeSphereMapScript.REGION_SIZE
		var col := Color(0.30, 0.94, 1.0, 0.80) if is_outer else Color(0.36, 0.76, 0.98, 0.42)
		mesh.surface_begin(Mesh.PRIMITIVE_LINE_STRIP)
		for lu in range(0, CubeSphereMapScript.REGION_SIZE + 1, 16):
			var su := (float(u0 + lu) / float(CubeSphereMapScript.FACE_SIZE)) * 2.0 - 1.0
			var sv := (float(v0 + step_v) / float(CubeSphereMapScript.FACE_SIZE)) * 2.0 - 1.0
			var p := (CubeSphereMapScript.FACE_NORMALS[f] + CubeSphereMapScript.FACE_RIGHTS[f] * su + CubeSphereMapScript.FACE_UPS[f] * sv).normalized() * lift
			mesh.surface_set_color(col)
			mesh.surface_add_vertex(p)
		mesh.surface_end()


# ── 四邻域自动连通 3D 工业路网与管廊系统 ────────────────────

func _rebuild_conduits(p_net, p_occupied_tiles: Dictionary) -> void:
	var pbr := _conduit_mesh.mesh as ImmediateMesh
	var glow := _conduit_glow_mesh.mesh as ImmediateMesh
	pbr.clear_surfaces()
	glow.clear_surfaces()

	var any_pbr := false
	var any_glow := false

	pbr.surface_begin(Mesh.PRIMITIVE_TRIANGLES)
	glow.surface_begin(Mesh.PRIMITIVE_TRIANGLES)

	# 1. 工业道路：在实景与物流视图高亮显示，其余专业管网视图隐藏以突出目标网络（缺氧风格）
	var show_roads := _overlay_mode == "normal" or _overlay_mode == "logistics"
	var roads: Dictionary = p_net.conduit_cells.get("road", {}) if show_roads else {}
	for tid_k in roads:
		var tid := int(tid_k)
		var cell: Dictionary = roads[tid_k]
		var c := CubeSphereMapScript.id_to_tile(tid)
		var d := CubeSphereMapScript.tile_to_dir(c.x, c.y, c.z)
		var basis_uv := _face_tangent_axes(d, c.x)
		var ud: Vector3 = basis_uv[0]
		var vd: Vector3 = basis_uv[1]
		var base_p := d * PLANET_RADIUS
		var hv_pair := _local_tile_half_extents(c.x, c.y, c.z, base_p)
		var hu := hv_pair.x  # 真实半格宽（+u/-u 方向无缝抵接邻格中心边）
		var hv := hv_pair.y  # 真实半格高（+v/-v 方向无缝抵接邻格中心边）
		var ts := minf(hu, hv) * 2.0
		var dmg := bool(cell["damaged"])
		var w_lv := clampi(int(cell.get("width", 1)), 1, 3)

		var n_r := _conduit_connects(roads, p_occupied_tiles, c.x, c.y, c.z, 1, 0, true)
		var n_l := _conduit_connects(roads, p_occupied_tiles, c.x, c.y, c.z, -1, 0, true)
		var n_u := _conduit_connects(roads, p_occupied_tiles, c.x, c.y, c.z, 0, 1, true)
		var n_d := _conduit_connects(roads, p_occupied_tiles, c.x, c.y, c.z, 0, -1, true)

		var road_col := Color(0.36, 0.14, 0.12) if dmg else Color(0.19, 0.22, 0.26)
		var curb_col := Color(0.56, 0.22, 0.18) if dmg else Color(0.48, 0.52, 0.58)
		var mark_col := Color(1.0, 0.34, 0.20) if dmg else Color(0.88, 0.78, 0.42)
		var rw_u := hu * (0.72 + 0.12 * float(w_lv - 1))
		var rw_v := hv * (0.72 + 0.12 * float(w_lv - 1))
		var rh := 0.026
		var ch := 0.042
		var cw := ts * 0.065

		# 中心沥青路面块
		_emit_box(pbr, base_p, ud, vd, d, 0.0, 0.0, 0.0, rw_u * 2.0, rh, rw_v * 2.0, road_col)
		any_pbr = true

		# 四向延伸路面臂（精确到达 hu / hv 零缝隙）或未连通侧混凝土路缘石
		if n_r:
			_emit_box(pbr, base_p, ud, vd, d, (rw_u + hu) * 0.5, 0.0, 0.0, hu - rw_u, rh, rw_v * 2.0, road_col)
		else:
			_emit_box(pbr, base_p, ud, vd, d, rw_u + cw * 0.5, 0.0, 0.0, cw, ch, rw_v * 2.0 + cw * 2.0, curb_col)
		if n_l:
			_emit_box(pbr, base_p, ud, vd, d, -(rw_u + hu) * 0.5, 0.0, 0.0, hu - rw_u, rh, rw_v * 2.0, road_col)
		else:
			_emit_box(pbr, base_p, ud, vd, d, -(rw_u + cw * 0.5), 0.0, 0.0, cw, ch, rw_v * 2.0 + cw * 2.0, curb_col)
		if n_u:
			_emit_box(pbr, base_p, ud, vd, d, 0.0, (rw_v + hv) * 0.5, 0.0, rw_u * 2.0, rh, hv - rw_v, road_col)
		else:
			_emit_box(pbr, base_p, ud, vd, d, 0.0, rw_v + cw * 0.5, 0.0, rw_u * 2.0 + cw * 2.0, ch, cw, curb_col)
		if n_d:
			_emit_box(pbr, base_p, ud, vd, d, 0.0, -(rw_v + hv) * 0.5, 0.0, rw_u * 2.0, rh, hv - rw_v, road_col)
		else:
			_emit_box(pbr, base_p, ud, vd, d, 0.0, -(rw_v + cw * 0.5), 0.0, rw_u * 2.0 + cw * 2.0, ch, cw, curb_col)

		# 相邻两臂同时连通时自动填充角隅，形成完整无缝沥青广场/转弯倒角！
		if n_r and n_u:
			_emit_box(pbr, base_p, ud, vd, d, (rw_u + hu) * 0.5, (rw_v + hv) * 0.5, 0.0, hu - rw_u, rh, hv - rw_v, road_col)
		if n_l and n_u:
			_emit_box(pbr, base_p, ud, vd, d, -(rw_u + hu) * 0.5, (rw_v + hv) * 0.5, 0.0, hu - rw_u, rh, hv - rw_v, road_col)
		if n_r and n_d:
			_emit_box(pbr, base_p, ud, vd, d, (rw_u + hu) * 0.5, -(rw_v + hv) * 0.5, 0.0, hu - rw_u, rh, hv - rw_v, road_col)
		if n_l and n_d:
			_emit_box(pbr, base_p, ud, vd, d, -(rw_u + hu) * 0.5, -(rw_v + hv) * 0.5, 0.0, hu - rw_u, rh, hv - rw_v, road_col)

		# 仅在双端直道上绘制简洁虚线车道标线（广场/路口保持清爽整洁深灰沥青！）
		var pure_horiz := (n_l and n_r) and (not n_u and not n_d)
		var pure_vert := (n_u and n_d) and (not n_l and not n_r)
		if pure_horiz:
			_emit_box(pbr, base_p, ud, vd, d, 0.0, 0.0, rh + 0.002, hu * 1.10, 0.004, ts * 0.045, mark_col)
		elif pure_vert:
			_emit_box(pbr, base_p, ud, vd, d, 0.0, 0.0, rh + 0.002, ts * 0.045, 0.004, hv * 1.10, mark_col)

	# 2. 立体架空输水管道 & 调温管道（专业视图下仅突出对应管网并转为高对比发光材质）
	var pipe_specs: Array = []
	if _overlay_mode == "normal" or _overlay_mode == "water":
		pipe_specs.append({"cid": "pipe_water", "off_ratio": -0.64, "col": Color(0.18, 0.74, 0.98), "flange": Color(0.58, 0.66, 0.74), "y": 0.056, "emph": _overlay_mode == "water"})
	if _overlay_mode == "normal" or _overlay_mode == "thermal":
		pipe_specs.append({"cid": "pipe_thermal", "off_ratio": 0.64, "col": Color(0.94, 0.40, 0.20), "flange": Color(0.46, 0.43, 0.41), "y": 0.056, "emph": _overlay_mode == "thermal"})
	for pipe_cfg in pipe_specs:
		var cid := str(pipe_cfg["cid"])
		var layer: Dictionary = p_net.conduit_cells.get(cid, {})
		var off_ratio := float(pipe_cfg["off_ratio"])
		var py := float(pipe_cfg["y"])
		var emph := bool(pipe_cfg["emph"])
		var pipe_target: ImmediateMesh = glow if emph else pbr
		for tid_k in layer:
			var tid := int(tid_k)
			var cell: Dictionary = layer[tid_k]
			var c := CubeSphereMapScript.id_to_tile(tid)
			var d := CubeSphereMapScript.tile_to_dir(c.x, c.y, c.z)
			var basis_uv := _face_tangent_axes(d, c.x)
			var ud: Vector3 = basis_uv[0]
			var vd: Vector3 = basis_uv[1]
			var base_p := d * PLANET_RADIUS
			var hv_pair := _local_tile_half_extents(c.x, c.y, c.z, base_p)
			var hu := hv_pair.x
			var hv := hv_pair.y
			var off := off_ratio * hv
			var dmg := bool(cell["damaged"])
			var pcol := Color(1.0, 0.20, 0.16) if dmg else ((pipe_cfg["col"] as Color).lightened(0.25) if emph else (pipe_cfg["col"] as Color))
			var fcol: Color = pipe_cfg["flange"]
			var pr := (0.068 if emph else 0.048) + 0.010 * float(int(cell.get("width", 1)) - 1)
			# 支墩与法兰接头
			_emit_box(pipe_target, base_p, ud, vd, d, 0.0, off, 0.0, pr * 0.85, py, pr * 0.85, fcol)
			_emit_box(pipe_target, base_p, ud, vd, d, 0.0, off, py - pr * 0.10, pr * 1.32, pr * 1.24, pr * 1.32, fcol)
			if emph:
				any_glow = true
			else:
				any_pbr = true
			if _conduit_connects(layer, p_occupied_tiles, c.x, c.y, c.z, 1, 0, false):
				_emit_box(pipe_target, base_p, ud, vd, d, hu * 0.5, off, py, hu, pr, pr, pcol)
			if _conduit_connects(layer, p_occupied_tiles, c.x, c.y, c.z, -1, 0, false):
				_emit_box(pipe_target, base_p, ud, vd, d, -hu * 0.5, off, py, hu, pr, pr, pcol)
			if _conduit_connects(layer, p_occupied_tiles, c.x, c.y, c.z, 0, 1, false):
				var len_u := hv - off
				_emit_box(pipe_target, base_p, ud, vd, d, 0.0, off + len_u * 0.5, py, pr, pr, len_u, pcol)
			if _conduit_connects(layer, p_occupied_tiles, c.x, c.y, c.z, 0, -1, false):
				var len_d := hv + off
				_emit_box(pipe_target, base_p, ud, vd, d, 0.0, off - len_d * 0.5, py, pr, pr, len_d, pcol)

	# 3. 输电线路：路侧微型钢电杆 + 横担 + 连续架空金黄色高压导线（电网视图下加粗强发光！）
	var show_pwr := _overlay_mode == "normal" or _overlay_mode == "power"
	var pwr: Dictionary = p_net.conduit_cells.get("power_line", {}) if show_pwr else {}
	var pwr_emph := _overlay_mode == "power"
	for tid_k in pwr:
		var tid := int(tid_k)
		var cell: Dictionary = pwr[tid_k]
		var c := CubeSphereMapScript.id_to_tile(tid)
		var d := CubeSphereMapScript.tile_to_dir(c.x, c.y, c.z)
		var basis_uv := _face_tangent_axes(d, c.x)
		var ud: Vector3 = basis_uv[0]
		var vd: Vector3 = basis_uv[1]
		var base_p := d * PLANET_RADIUS
		var hv_pair := _local_tile_half_extents(c.x, c.y, c.z, base_p)
		var hu := hv_pair.x
		var hv := hv_pair.y
		var dmg := bool(cell["damaged"])
		var pole_col := Color(1.0, 0.88, 0.34) if pwr_emph else Color(0.50, 0.54, 0.60)
		var wire_col := Color(1.0, 0.24, 0.16) if dmg else Color(1.0, 0.90, 0.26)
		var ph := 0.22
		var po_u := 0.68 * hu
		var po_v := 0.68 * hv
		var wt := 0.026 if pwr_emph else 0.012
		_emit_box(glow if pwr_emph else pbr, base_p, ud, vd, d, po_u, po_v, 0.0, 0.026, ph, 0.026, pole_col)
		_emit_box(glow if pwr_emph else pbr, base_p, ud, vd, d, po_u, po_v, ph - 0.02, 0.088, 0.015, 0.018, pole_col)
		if pwr_emph:
			any_glow = true
		else:
			any_pbr = true
		var wy := ph - 0.008
		if _conduit_connects(pwr, p_occupied_tiles, c.x, c.y, c.z, 1, 0, false):
			var span_r := hu - po_u
			_emit_box(glow, base_p, ud, vd, d, po_u + span_r * 0.5, po_v, wy, span_r, wt, wt, wire_col)
			any_glow = true
		if _conduit_connects(pwr, p_occupied_tiles, c.x, c.y, c.z, -1, 0, false):
			var span_l := hu + po_u
			_emit_box(glow, base_p, ud, vd, d, po_u - span_l * 0.5, po_v, wy, span_l, wt, wt, wire_col)
			any_glow = true
		if _conduit_connects(pwr, p_occupied_tiles, c.x, c.y, c.z, 0, 1, false):
			var span_u := hv - po_v
			_emit_box(glow, base_p, ud, vd, d, po_u, po_v + span_u * 0.5, wy, wt, wt, span_u, wire_col)
			any_glow = true
		if _conduit_connects(pwr, p_occupied_tiles, c.x, c.y, c.z, 0, -1, false):
			var span_d := hv + po_v
			_emit_box(glow, base_p, ud, vd, d, po_u, po_v - span_d * 0.5, wy, wt, wt, span_d, wire_col)
			any_glow = true

	# 4. 电子通信光缆：紫罗兰光纤管道与中继节点（通信视图下加粗强发光！）
	var show_comm := _overlay_mode == "normal" or _overlay_mode == "comm"
	var comms: Dictionary = p_net.conduit_cells.get("comm_cable", {}) if show_comm else {}
	var comm_emph := _overlay_mode == "comm"
	for tid_k in comms:
		var tid := int(tid_k)
		var cell: Dictionary = comms[tid_k]
		var c := CubeSphereMapScript.id_to_tile(tid)
		var d := CubeSphereMapScript.tile_to_dir(c.x, c.y, c.z)
		var basis_uv := _face_tangent_axes(d, c.x)
		var ud: Vector3 = basis_uv[0]
		var vd: Vector3 = basis_uv[1]
		var base_p := d * PLANET_RADIUS
		var hv_pair := _local_tile_half_extents(c.x, c.y, c.z, base_p)
		var hu := hv_pair.x
		var hv := hv_pair.y
		var ccol := Color(1.0, 0.24, 0.16) if bool(cell["damaged"]) else Color(0.84, 0.54, 1.0)
		var cy := 0.036
		var coff := -0.44 * hv
		var ct := 0.030 if comm_emph else 0.015
		_emit_box(glow, base_p, ud, vd, d, 0.0, coff, cy, 0.044 if comm_emph else 0.036, 0.032 if comm_emph else 0.024, 0.044 if comm_emph else 0.036, ccol)
		any_glow = true
		if _conduit_connects(comms, p_occupied_tiles, c.x, c.y, c.z, 1, 0, false):
			_emit_box(glow, base_p, ud, vd, d, hu * 0.5, coff, cy, hu, ct, ct, ccol)
		if _conduit_connects(comms, p_occupied_tiles, c.x, c.y, c.z, -1, 0, false):
			_emit_box(glow, base_p, ud, vd, d, -hu * 0.5, coff, cy, hu, ct, ct, ccol)
		if _conduit_connects(comms, p_occupied_tiles, c.x, c.y, c.z, 0, 1, false):
			var lu := hv - coff
			_emit_box(glow, base_p, ud, vd, d, 0.0, coff + lu * 0.5, cy, ct, ct, lu, ccol)
		if _conduit_connects(comms, p_occupied_tiles, c.x, c.y, c.z, 0, -1, false):
			var ld := hv + coff
			_emit_box(glow, base_p, ud, vd, d, 0.0, coff - ld * 0.5, cy, ct, ct, ld, ccol)

	if not any_pbr:
		_emit_box(pbr, Vector3.ZERO, Vector3.RIGHT, Vector3.FORWARD, Vector3.UP, 0.0, 0.0, 0.0, 0.001, 0.001, 0.001, Color.BLACK)
	if not any_glow:
		_emit_box(glow, Vector3.ZERO, Vector3.RIGHT, Vector3.FORWARD, Vector3.UP, 0.0, 0.0, 0.0, 0.001, 0.001, 0.001, Color.BLACK)
	pbr.surface_end()
	glow.surface_end()


## 计算任意 Cube-Sphere 地块在球面上的真实物理半宽高（消除面心与面角投影畸变导致的道路/管道接缝！）
static func _local_tile_half_extents(p_f: int, p_u: int, p_v: int, p_base_p: Vector3) -> Vector2:
	var nu := p_u + 1 if p_u + 1 < CubeSphereMapScript.FACE_SIZE else p_u - 1
	var nv := p_v + 1 if p_v + 1 < CubeSphereMapScript.FACE_SIZE else p_v - 1
	var pr := CubeSphereMapScript.tile_to_dir(p_f, nu, p_v) * PLANET_RADIUS
	var pu := CubeSphereMapScript.tile_to_dir(p_f, p_u, nv) * PLANET_RADIUS
	return Vector2(p_base_p.distance_to(pr) * 0.506, p_base_p.distance_to(pu) * 0.506)


static func _conduit_connects(p_layer: Dictionary, p_occ: Dictionary, p_f: int, p_u: int, p_v: int, p_du: int, p_dv: int, p_match_bldg: bool) -> bool:
	var nb := CubeSphereMapScript.step_neighbor(p_f, p_u, p_v, p_du, p_dv)
	var ntid := CubeSphereMapScript.tile_id(nb.x, nb.y, nb.z)
	if p_layer.has(ntid):
		return true
	return p_match_bldg and p_occ.has(ntid)


## 在球面切平面上发射 5 面（顶面+四侧面）带真实法线的立体长方体，自动接光产生立体工业质感
static func _emit_box(p_mesh: ImmediateMesh, p_base: Vector3, p_u: Vector3, p_v: Vector3, p_n: Vector3, p_ou: float, p_ov: float, p_oy: float, p_su: float, p_sy: float, p_sv: float, p_col: Color) -> void:
	var hu := p_u * (p_su * 0.5)
	var hv := p_v * (p_sv * 0.5)
	var c0 := p_base + p_u * p_ou + p_v * p_ov + p_n * p_oy
	var c1 := c0 + p_n * p_sy
	var b00 := c0 - hu - hv; var b10 := c0 + hu - hv; var b11 := c0 + hu + hv; var b01 := c0 - hu + hv
	var t00 := c1 - hu - hv; var t10 := c1 + hu - hv; var t11 := c1 + hu + hv; var t01 := c1 - hu + hv
	# 顶面 (+n)
	_emit_quad(p_mesh, t00, t10, t11, t01, p_n, p_col)
	# 四侧面
	var side_c := p_col * 0.78
	_emit_quad(p_mesh, b00, b10, t10, t00, -p_v, side_c)
	_emit_quad(p_mesh, b11, b01, t01, t11, p_v, side_c)
	_emit_quad(p_mesh, b10, b11, t11, t10, p_u, side_c)
	_emit_quad(p_mesh, b01, b00, t00, t01, -p_u, side_c)


static func _emit_quad(p_mesh: ImmediateMesh, a: Vector3, b: Vector3, c: Vector3, d: Vector3, n: Vector3, col: Color) -> void:
	# Godot 4 默认顺时针为正面：保证 (c - a) × (b - a) 与外法线 n 同向，绝不因面手性被背面剔除！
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


func _apply_building_overlay_halo(p_node: Node3D, p_b: Dictionary, p_net) -> void:
	if _overlay_mode == "normal":
		BuildingModelsScript.set_overlay_halo(p_node, false)
		return
	var btype := str(p_b.get("type", ""))
	var bid := int(p_b.get("id", -1))
	var fac: Dictionary = p_b.get("factors", {})
	var dmg := bool(p_b.get("damaged", false))
	match _overlay_mode:
		"power":
			if btype in ["hub_power", "hand_generator", "solar_array", "thermal_plant", "fusion_reactor"]:
				BuildingModelsScript.set_overlay_halo(p_node, true, Color(1.0, 0.88, 0.22))
			else:
				var pf := float(fac.get("d", 1.0))
				BuildingModelsScript.set_overlay_halo(p_node, true, Color(1.0, 0.24, 0.20) if (dmg or pf < 0.25) else (Color(0.98, 0.68, 0.20) if pf < 0.85 else Color(0.32, 0.92, 0.56)))
		"water":
			if btype in ["hub_water", "water_pump", "rain_collector", "ice_melter", "dehydrator"]:
				BuildingModelsScript.set_overlay_halo(p_node, true, Color(0.24, 0.88, 1.0))
			else:
				var wf := float(fac.get("e", 1.0))
				BuildingModelsScript.set_overlay_halo(p_node, true, Color(1.0, 0.24, 0.20) if (dmg or wf < 0.25) else (Color(0.30, 0.72, 0.96) if wf >= 0.85 else Color(0.98, 0.64, 0.22)))
		"thermal":
			if btype in ["hub_thermal", "heater_station"]:
				BuildingModelsScript.set_overlay_halo(p_node, true, Color(1.0, 0.46, 0.18))
			else:
				var tf := float(fac.get("b", 1.0))
				BuildingModelsScript.set_overlay_halo(p_node, true, Color(1.0, 0.22, 0.18) if (dmg or tf < 0.5) else (Color(0.96, 0.76, 0.22) if tf < 0.95 else Color(0.26, 0.88, 0.46)))
		"radiation":
			if btype == "planetary_shield":
				BuildingModelsScript.set_overlay_halo(p_node, true, Color(0.34, 0.88, 1.0))
			else:
				var rf := float(fac.get("c", 1.0))
				BuildingModelsScript.set_overlay_halo(p_node, rf < 0.99 or dmg, Color(0.94, 0.24, 0.96) if (dmg or rf < 0.6) else Color(0.76, 0.96, 0.22))
		"logistics":
			if btype == "hub_material":
				BuildingModelsScript.set_overlay_halo(p_node, true, Color(1.0, 0.76, 0.22))
			elif btype in ["hub_people", "shelter", "nursery"]:
				BuildingModelsScript.set_overlay_halo(p_node, true, Color(0.28, 0.92, 0.56))
			elif btype == "exchanger":
				BuildingModelsScript.set_overlay_halo(p_node, true, Color(0.38, 0.94, 1.0))
			else:
				BuildingModelsScript.set_overlay_halo(p_node, false)
		"comm":
			if btype in ["hub_comm", "wireless_tx", "wireless_rx", "command_center"]:
				BuildingModelsScript.set_overlay_halo(p_node, true, Color(0.84, 0.52, 1.0))
			else:
				var cs: Dictionary = p_net.comm_status.get(bid, {}) if p_net != null else {}
				if not bool(cs.get("connected", false)):
					BuildingModelsScript.set_overlay_halo(p_node, true, Color(1.0, 0.26, 0.22))
				elif int(cs.get("delay_min", 0)) == 0:
					BuildingModelsScript.set_overlay_halo(p_node, true, Color(0.42, 0.94, 1.0))
				else:
					BuildingModelsScript.set_overlay_halo(p_node, true, Color(0.98, 0.74, 0.26))
		_:
			BuildingModelsScript.set_overlay_halo(p_node, false)


func _rebuild_moving_units(p_units: Array) -> void:
	for n in _unit_nodes:
		n.queue_free()
	_unit_nodes.clear()
	var cap := mini(p_units.size(), 96)
	for i in cap:
		var u: Dictionary = p_units[i]
		var c := CubeSphereMapScript.id_to_tile(int(u.get("current_tid", 0)))
		var d := CubeSphereMapScript.tile_to_dir(c.x, c.y, c.z)
		var m := BuildingModelsScript.create_moving_unit_marker(str(u.get("kind", "material")), bool(u.get("is_wreck", false)))
		m.transform = _surface_transform_face(d, c.x, 0.028)
		%MarkersRoot.add_child(m)
		_unit_nodes.append(m)


func set_selected_building(p_bid: int) -> void:
	_selected_building_id = p_bid


func set_placement(p_mode: String, p_id: String, p_size: int = 2) -> void:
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
	set_placement("", "", 2)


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
		torus.inner_radius = 22.0
		torus.outer_radius = 28.0
		torus.rings = 32
		torus.ring_segments = 8
		ring.mesh = torus
		var mat := StandardMaterial3D.new()
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		mat.albedo_color = Color(0.32, 0.96, 1.0, 0.92)
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		ring.material_override = mat
		ring.transform = _surface_transform(CubeSphereMapScript.tile_to_dir(c.x, c.y, c.z), 2.5)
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
	_cam_alt = 2400.0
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
		_star_nodes[slot].scale = Vector3.ONE * maxf(28.0, true_visual_radius)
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
	var origin := cam.project_ray_origin(mapped)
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
				# 区域锁定下严守大区俯瞰上限（MAX_REGION_ALT），绝不因缩小误退出变成全球视角！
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
			else:
				var was_drag := _dragging
				var btn := _pointer_button
				_pointer_down = false
				_dragging = false
				if not was_drag and btn == MOUSE_BUTTON_LEFT:
					_handle_click(mb.position)
				elif not was_drag and btn == MOUSE_BUTTON_RIGHT and not _placement_mode.is_empty():
					clear_placement()
			accept_event()
	elif p_event is InputEventMouseMotion:
		var mm := p_event as InputEventMouseMotion
		if _pointer_down:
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


func _handle_click(p_pos: Vector2) -> void:
	var tid := pick_tile_at_screen(p_pos)
	if tid < 0:
		empty_clicked.emit()
		return
	if not _placement_mode.is_empty():
		tile_clicked.emit(tid)
		return
	if GameState.sim != null and GameState.sim.occupied_tiles.has(tid):
		building_clicked.emit(int(GameState.sim.occupied_tiles[tid]))
		return
	if GameState.net != null:
		var lid: int = GameState.net.find_line_at_tile(tid)
		if lid >= 0:
			line_clicked.emit(lid)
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
		return
	var c := CubeSphereMapScript.id_to_tile(_hovered_tid)
	var d := CubeSphereMapScript.tile_to_dir(c.x, c.y, c.z)
	_planet_mat.set_shader_parameter("hover_dir", d)
	var ok := _map != null and _map.is_buildable_tile(c.x, c.y, c.z)
	_planet_mat.set_shader_parameter("hover_valid", 1 if ok else -1)
	if _ghost_node != null and _placement_mode == "building":
		_ghost_node.visible = true
		_ghost_node.transform = _surface_transform_face(CubeSphereMapScript.rect_center_dir(c.x, c.y, c.z, _placement_size), c.x)


# ── 内部渲染与相机更新 ──────────────────────────────────

func _setup_environment() -> void:
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.008, 0.012, 0.024)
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
	for _i in 1600:
		var dir := Vector3(rng.randf_range(-1.0, 1.0), rng.randf_range(-1.0, 1.0), rng.randf_range(-1.0, 1.0)).normalized()
		var bright := rng.randf_range(0.28, 0.96)
		mesh.surface_set_color(Color(bright, bright * 0.96, bright))
		mesh.surface_add_vertex(dir * 26000.0)
	mesh.surface_end()
	var inst := MeshInstance3D.new()
	inst.mesh = mesh
	%Starfield.add_child(inst)


func _setup_planet_meshes() -> void:
	# 全球主体球略微内缩 0.14 单位，区域锁定时由毫米级高精度局部曲面补丁无缝接管！
	var sphere := SphereMesh.new()
	sphere.radius = PLANET_RADIUS - 0.14
	sphere.height = (PLANET_RADIUS - 0.14) * 2.0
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


## 使用单次 MultiMesh 绘制全球近千处有限矿脉，性能开销近乎为零
func _rebuild_deposits() -> void:
	for child in %DepositsRoot.get_children():
		child.queue_free()
	if _map == null or _map.deposit_clusters.is_empty():
		return
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	var cyl := CylinderMesh.new()
	cyl.top_radius = 0.22; cyl.bottom_radius = 0.52; cyl.height = 0.45; cyl.radial_segments = 6
	mm.mesh = cyl
	mm.instance_count = _map.deposit_clusters.size()
	for i in _map.deposit_clusters.size():
		var cl: Dictionary = _map.deposit_clusters[i]
		mm.set_instance_transform(i, _surface_transform(cl["dir"] as Vector3, 0.20))
		var k := int(cl["kind"])
		var col := Color(0.64, 0.76, 0.92) if k == 1 else (Color(0.95, 0.56, 0.18) if k == 2 else Color(0.76, 0.42, 0.98))
		mm.set_instance_color(i, col)
	var mmi := MultiMeshInstance3D.new()
	mmi.name = "DepositsMultiMesh"
	mmi.multimesh = mm
	var mat := StandardMaterial3D.new()
	mat.vertex_color_use_as_albedo = true
	mat.metallic = 0.45
	mat.roughness = 0.35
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
	var forward: Vector3 = uv[1]
	# 保证右手系（right × up = forward 或反转确保无镜像翻转）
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

	# 随视距动态调节近远裁面，彻底消除 1000 半径尺度下的任何深度冲突！
	cam.near = clampf(_cam_alt * 0.035, 0.08, 28.0)
	cam.far = maxf(36000.0, _cam_alt * 32.0)

	if _locked_region_id >= 0:
		_region_pan = _region_pan.lerp(_region_target_pan, k)
		_region_tilt = lerpf(_region_tilt, _region_target_tilt, k)
		var ground_dir := (_region_center_dir * PLANET_RADIUS + _region_right * _region_pan.x + _region_up * _region_pan.y).normalized()
		var ground_pos := ground_dir * PLANET_RADIUS
		var local_up := (_region_up - ground_dir * _region_up.dot(ground_dir)).normalized()
		var local_right := local_up.cross(ground_dir).normalized()
		var cr := cos(_region_rot)
		var sr := sin(_region_rot)
		var back_dir := (-local_up * cr + local_right * sr).normalized()
		var cam_offset := (ground_dir * cos(_region_tilt) + back_dir * sin(_region_tilt)) * _cam_alt
		cam.position = ground_pos + cam_offset
		cam.look_at(ground_pos, local_up if absf(ground_dir.dot(local_up)) < 0.95 else Vector3.UP)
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
		pos += Vector3(sin(_anim_time * 41.0), cos(_anim_time * 37.0), sin(_anim_time * 29.0)) * (_shake_amp * 4.0)
	cam.position = pos
	cam.look_at(Vector3.ZERO, Vector3.UP)
