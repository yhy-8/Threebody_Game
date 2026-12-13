extends Control
## 第一版 3D Cube-Sphere 写实星球与区域锁定微操视图：
## - 星球半径 PLANET_RADIUS = 100.0，承载 1,350 块 32×32（150 区域，138 万格）超大壮观尺度；
## - 支持无极缩放：从全球轨道视角（距球心 360）直潜地表街区级微操（离地高度仅 2.5 单位！）；
## - 支持选择并锁定任意 96×96（9 块 32×32）区域：切入局部切平面微操镜头（WASD/右键平移 + 滚轮无极缩放 + Q/E 俯仰），
##   近距离自动浮现 32×32 区块边界与 1×1 精密网格；
## - 1,350 块 32×32 动态气候外观贴图（实时每块覆冰/干旱焦灼/降雨云层/夜面灯光）+ 真实角直径天空恒星。

signal tile_hovered(tile_id: int)
signal tile_clicked(tile_id: int)
signal building_clicked(building_id: int)
signal line_clicked(line_id: int)
signal region_double_clicked(region_id: int)
signal region_lock_changed(region_id: int)
signal empty_clicked()

const CubeSphereMapScript = preload("res://scripts/sim/cube_sphere_map.gd")
const BuildingModelsScript = preload("res://scripts/rendering/building_models.gd")

const PLANET_RADIUS := 100.0
const SKY_RADIUS := 1800.0
const MIN_ALTITUDE := 2.4      # 可贴近地表 2.4 单位，清晰微操 1×1 网格与道路管道！
const DEFAULT_ALTITUDE := 135.0
const MAX_ALTITUDE := 260.0
const DRAG_THRESHOLD_PX := 6.0

const PLANET_SHADER_CODE := """
shader_type spatial;
render_mode diffuse_burley, specular_schlick_ggx;

uniform sampler2D albedo_tex : source_color, filter_linear;
uniform sampler2D climate_tex : filter_linear;
uniform float s_rad = 0.0;
uniform float anim_time = 0.0;
uniform float cam_alt = 135.0;
uniform float region_locked = 0.0;
uniform int hover_valid = 0;
uniform vec3 hover_dir = vec3(0.0, 1.0, 0.0);
uniform float hover_radius_deg = 0.45;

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
	vec2 df = max(fwidth(coord), vec2(0.0005));
	vec2 line = smoothstep(df * (thickness + 0.8), df * max(0.25, thickness - 0.5), f);
	return max(line.x, line.y);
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
	float ice_v = clim.r;
	float heat_v = clim.g;
	float cloud_v = clim.b;
	float city_v = clim.a;
	float is_ocean = smoothstep(0.015, 0.065, base.b - base.r);

	// 0. 3D 球面无接缝微地形细节（全球清晰 + 贴地 2.4 单位微操零马赛克）
	float macro_n = fbm3(d * 24.0);
	float micro_n = fbm3(d * 180.0);
	float detail_k = mix(0.86, 1.15, macro_n * 0.65 + micro_n * 0.35);
	vec3 land_tex = base * detail_k;
	// 海洋微浪纹
	vec3 sea_tex = base * mix(0.92, 1.08, fbm3(d * 65.0 + vec3(anim_time * 0.03, 0.0, -anim_time * 0.02)));
	base = mix(land_tex, sea_tex, is_ocean);

	// 1. 逐 32×32 区块真实覆冰与积雪
	float snow_noise = clamp(ice_v + (macro_n - 0.45) * 0.25, 0.0, 1.0);
	vec3 snow_col = mix(vec3(0.75, 0.83, 0.91), vec3(0.93, 0.96, 1.0), snow_noise);
	base = mix(base, snow_col, smoothstep(0.10, 0.72, snow_noise) * 0.90);

	// 2. 逐 32×32 区块真实酷热干旱焦灼
	vec3 parched = mix(base, vec3(0.54, 0.28, 0.12) * mix(0.85, 1.15, micro_n), heat_v * 0.75);
	vec3 boiled_sea = mix(base, vec3(0.06, 0.11, 0.17), heat_v * 0.55);
	base = mix(parched, boiled_sea, is_ocean);

	// 3. 写实行星大气云带（远景壮观云系，近景微操时自动淡出免遮挡建筑）
	float cloud_fade = smoothstep(14.0, 48.0, cam_alt);
	vec3 wind_p = vec3(d.x * 5.2 + anim_time * 0.008, d.y * 8.4, d.z * 5.2 - anim_time * 0.006);
	float swirl = fbm3(wind_p + vec3(fbm3(wind_p * 1.8) * 0.9));
	float global_cloud = smoothstep(0.52, 0.82, swirl) * (0.28 + 0.55 * cloud_v);
	float c_mask = clamp(global_cloud * cloud_fade, 0.0, 0.74);
	// 淡云投影增强立体纵深感
	base *= (1.0 - c_mask * 0.16);
	base = mix(base, vec3(0.88, 0.91, 0.96), c_mask);

	// 4. Cube-Sphere 硬件抗锯齿矢量网格（近距离微操浮现精密 1×1 地块与 32×32 区块线）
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
	float tile_grid_alpha = smoothstep(22.0, 7.5, cam_alt) * (0.28 + 0.24 * region_locked);
	float g_tile = grid_line(face01 * 480.0, 0.75) * tile_grid_alpha * (1.0 - is_ocean * 0.65);
	float g_block = grid_line(face01 * 15.0, 1.0) * smoothstep(70.0, 20.0, cam_alt) * (0.14 + 0.22 * region_locked);

	// 5. 自发光：极区电离辐射极光 + 文明城镇灯光 + 悬停环 + 微操精密网格
	vec3 emit = base * 0.045;
	emit += vec3(0.32, 0.86, 1.0) * (g_tile * 0.35 + g_block * 0.42);
	if (heat_v > 0.80) {
		emit += vec3(0.95, 0.28, 0.06) * (heat_v - 0.80) * 1.4;
	}
	if (s_rad > 0.08) {
		float band = smoothstep(52.0, 64.0, lat_deg) * (1.0 - smoothstep(76.0, 86.0, lat_deg));
		float wave = 0.5 + 0.5 * sin(lon * 8.0 + anim_time * 1.4 + lat * 10.0);
		emit += mix(vec3(0.18, 0.95, 0.62), vec3(0.64, 0.34, 1.0), wave) * band * wave * clamp(s_rad, 0.0, 1.5) * 0.68;
	}
	// 城镇灯火：仅在宏观轨道视角展现星点城市群灯火，贴地微操自动淡出绝不把地面染黄！
	float city_macro = smoothstep(24.0, 72.0, cam_alt);
	float city_dots = smoothstep(0.68, 0.88, noise3(d * 340.0)) * smoothstep(0.55, 0.82, noise3(d * 140.0));
	emit += vec3(1.0, 0.82, 0.45) * city_v * city_dots * city_macro * 1.15;

	if (hover_valid != 0) {
		float ang = degrees(acos(clamp(dot(d, normalize(hover_dir)), -1.0, 1.0)));
		float ring = smoothstep(hover_radius_deg * 1.25, hover_radius_deg * 0.95, ang) * smoothstep(hover_radius_deg * 0.65, hover_radius_deg * 0.90, ang);
		vec3 hcol = hover_valid > 0 ? vec3(0.35, 1.0, 0.66) : vec3(1.0, 0.38, 0.35);
		emit += hcol * ring * 1.15;
	}

	ALBEDO = base;
	float land_rough = mix(0.90, 0.72, micro_n);
	float sea_rough = mix(0.20, 0.78, clamp(ice_v * 1.5 + c_mask, 0.0, 1.0));
	ROUGHNESS = mix(land_rough, sea_rough, is_ocean);
	METALLIC = mix(0.02, 0.10, is_ocean * (1.0 - c_mask));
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
var _last_climate_ver: int = -1
var _shield_mesh: MeshInstance3D
var _shield_mat: ShaderMaterial

# 双模态无缝镜头：全球球面轨道模式 ↔ 区域锁定切平面微操模式（9 块 32×32 = 96×96 格）
var _locked_region_id: int = -1
var _cam_yaw: float = 0.4
var _cam_pitch: float = 0.32
var _cam_alt: float = DEFAULT_ALTITUDE
var _target_yaw: float = 0.4
var _target_pitch: float = 0.32
var _target_alt: float = DEFAULT_ALTITUDE
var _vel_yaw: float = 0.0
var _vel_pitch: float = 0.0

# 区域锁定微操镜头参数（局部切平面坐标）
var _region_center_dir := Vector3.FORWARD
var _region_right := Vector3.RIGHT
var _region_up := Vector3.UP
var _region_pan := Vector2.ZERO          # 区域内切平面平移（单位：世界长度，覆盖 ±17 覆盖整个 96×96 区域）
var _region_target_pan := Vector2.ZERO
var _region_tilt: float = 0.38           # 0.05(垂直俯视) ~ 1.15(低角仰望)
var _region_target_tilt: float = 0.38
var _region_rot: float = 0.0             # 区域平面旋转角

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

	_conduit_mesh = MeshInstance3D.new()
	_conduit_mesh.name = "ConduitsMesh"
	_conduit_mesh.mesh = ImmediateMesh.new()
	var cmat := StandardMaterial3D.new()
	cmat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	cmat.vertex_color_use_as_albedo = true
	cmat.cull_mode = BaseMaterial3D.CULL_DISABLED
	_conduit_mesh.material_override = cmat
	%PlanetRoot.add_child(_conduit_mesh)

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
		_planet_mat.set_shader_parameter("hover_radius_deg", clampf(_cam_alt * 0.0085, 0.10, 0.85))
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
	var albedo_img: Image = _map.generate_albedo_image(1024, 512)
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
	_last_climate_ver = _map.climate_version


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
			var dir := CubeSphereMapScript.rect_center_dir(int(b["face"]), int(b["u"]), int(b["v"]), bsize)
			node.transform = _surface_transform(dir)
			%BuildingsRoot.add_child(node)
			_building_nodes[bid] = node
		BuildingModelsScript.update(_building_nodes[bid], b, bid == _selected_building_id, _anim_time)

	for bid in _building_nodes.keys():
		if not seen.has(bid):
			(_building_nodes[bid] as Node3D).queue_free()
			_building_nodes.erase(bid)

	if p_net != null:
		_rebuild_conduits(p_net)
		_rebuild_moving_units(p_net.moving_units)


# ── 区域锁定微操视角（9 块 32×32 = 96×96 格） ────────────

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
	var ref_up := CubeSphereMapScript.FACE_UPS[f]
	_region_right = ref_up.cross(_region_center_dir).normalized()
	if _region_right.length_squared() < 0.01:
		_region_right = Vector3.RIGHT
	_region_up = _region_center_dir.cross(_region_right).normalized()
	_region_pan = Vector2.ZERO
	_region_target_pan = Vector2.ZERO
	_region_target_tilt = 0.34
	_target_alt = clampf(p_initial_altitude, MIN_ALTITUDE, 68.0)
	_rebuild_region_grid(p_region_id)
	region_lock_changed.emit(_locked_region_id)


func lock_region_at_tile(p_tid: int, p_initial_altitude: float = 12.0) -> void:
	var c := CubeSphereMapScript.id_to_tile(p_tid)
	var rid := CubeSphereMapScript.region_id_of(c.x, c.y, c.z)
	lock_region(rid, p_initial_altitude)
	# 将区域平移中心精确对准目标地块
	var target_dir := CubeSphereMapScript.tile_to_dir(c.x, c.y, c.z)
	var local_v := (target_dir - _region_center_dir) * PLANET_RADIUS
	_region_target_pan = Vector2(local_v.dot(_region_right), local_v.dot(_region_up))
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
	_target_alt = maxf(_target_alt, 95.0)
	(_grid_mesh.mesh as ImmediateMesh).clear_surfaces()
	region_lock_changed.emit(-1)


func _rebuild_region_grid(p_region_id: int) -> void:
	var mesh := _grid_mesh.mesh as ImmediateMesh
	mesh.clear_surfaces()
	if _map == null or p_region_id < 0 or p_region_id >= _map.regions.size():
		return
	var reg: Dictionary = _map.regions[p_region_id]
	var f := int(reg["face"])
	var u0 := int(reg["u0"])
	var v0 := int(reg["v0"])
	var lift := PLANET_RADIUS + 0.08

	# 绘制 96×96 区域外边框（亮青色）+ 内部 9 块 32×32 分割线（淡青色）+ 8 格细网格
	for step_u in range(0, CubeSphereMapScript.REGION_SIZE + 1, 8):
		var is_outer := step_u == 0 or step_u == CubeSphereMapScript.REGION_SIZE
		var is_blk := step_u % CubeSphereMapScript.BLOCK_SIZE == 0
		var col := Color(0.32, 0.96, 1.0, 0.85) if is_outer else (Color(0.38, 0.78, 1.0, 0.42) if is_blk else Color(0.55, 0.75, 0.92, 0.14))
		mesh.surface_begin(Mesh.PRIMITIVE_LINE_STRIP)
		for lv in range(0, CubeSphereMapScript.REGION_SIZE + 1, 4):
			var su := (float(u0 + step_u) / float(CubeSphereMapScript.FACE_SIZE)) * 2.0 - 1.0
			var sv := (float(v0 + lv) / float(CubeSphereMapScript.FACE_SIZE)) * 2.0 - 1.0
			var p := (CubeSphereMapScript.FACE_NORMALS[f] + CubeSphereMapScript.FACE_RIGHTS[f] * su + CubeSphereMapScript.FACE_UPS[f] * sv).normalized() * lift
			mesh.surface_set_color(col)
			mesh.surface_add_vertex(p)
		mesh.surface_end()

	for step_v in range(0, CubeSphereMapScript.REGION_SIZE + 1, 8):
		var is_outer := step_v == 0 or step_v == CubeSphereMapScript.REGION_SIZE
		var is_blk := step_v % CubeSphereMapScript.BLOCK_SIZE == 0
		var col := Color(0.32, 0.96, 1.0, 0.85) if is_outer else (Color(0.38, 0.78, 1.0, 0.42) if is_blk else Color(0.55, 0.75, 0.92, 0.14))
		mesh.surface_begin(Mesh.PRIMITIVE_LINE_STRIP)
		for lu in range(0, CubeSphereMapScript.REGION_SIZE + 1, 4):
			var su := (float(u0 + lu) / float(CubeSphereMapScript.FACE_SIZE)) * 2.0 - 1.0
			var sv := (float(v0 + step_v) / float(CubeSphereMapScript.FACE_SIZE)) * 2.0 - 1.0
			var p := (CubeSphereMapScript.FACE_NORMALS[f] + CubeSphereMapScript.FACE_RIGHTS[f] * su + CubeSphereMapScript.FACE_UPS[f] * sv).normalized() * lift
			mesh.surface_set_color(col)
			mesh.surface_add_vertex(p)
		mesh.surface_end()


# ── 线网、移动小建筑、天空写实角直径恒星 ────────────────

func _rebuild_conduits(p_net) -> void:
	var mesh := _conduit_mesh.mesh as ImmediateMesh
	mesh.clear_surfaces()
	# 各线网具备独立车道宽度与偏置，保证同格重叠铺设（道路 + 水管 + 电网 + 调温 + 通信）全部同时清晰可见！
	var styles := {
		"road": {"col": Color(0.26, 0.30, 0.36), "w1": 0.46, "w2": 0.46, "off": 0.0, "lift": 0.045},
		"pipe_water": {"col": Color(0.22, 0.78, 1.0), "w1": 0.46, "w2": 0.11, "off": -0.25, "lift": 0.070},
		"pipe_thermal": {"col": Color(1.0, 0.42, 0.24), "w1": 0.46, "w2": 0.11, "off": 0.25, "lift": 0.075},
		"power_line": {"col": Color(1.0, 0.86, 0.24), "w1": 0.46, "w2": 0.08, "off": -0.09, "lift": 0.082},
		"comm_cable": {"col": Color(0.76, 0.50, 1.0), "w1": 0.46, "w2": 0.08, "off": 0.09, "lift": 0.088},
	}
	for cid in p_net.conduit_cells:
		var layer: Dictionary = p_net.conduit_cells[cid]
		if layer.is_empty():
			continue
		var st: Dictionary = styles.get(cid, {"col": Color.WHITE, "w1": 0.40, "w2": 0.40, "off": 0.0, "lift": 0.06})
		var base_col: Color = st["col"]
		var lift := float(st["lift"])
		var w1_base := float(st["w1"])
		var w2_base := float(st["w2"])
		var off_base := float(st["off"])
		mesh.surface_begin(Mesh.PRIMITIVE_TRIANGLES)
		for tid_k in layer:
			var tid := int(tid_k)
			var cell: Dictionary = layer[tid_k]
			var c := CubeSphereMapScript.id_to_tile(tid)
			var d := CubeSphereMapScript.tile_to_dir(c.x, c.y, c.z)
			var col := Color(1.0, 0.20, 0.16) if bool(cell["damaged"]) else base_col
			var w_mult := 1.0 + 0.18 * float(int(cell["width"]) - 1)
			var ts := BuildingModelsScript.TILE_WORLD_SIZE
			var ref := Vector3.UP if absf(d.y) < 0.95 else Vector3.RIGHT
			var ax1 := ref.cross(d).normalized()
			var ax2 := d.cross(ax1).normalized()
			var t1 := ax1 * (ts * w1_base)
			var t2 := ax2 * (ts * w2_base * w_mult)
			var center := d * (PLANET_RADIUS + lift) + ax2 * (ts * off_base)
			mesh.surface_set_color(col); mesh.surface_add_vertex(center - t1 - t2)
			mesh.surface_set_color(col); mesh.surface_add_vertex(center + t1 - t2)
			mesh.surface_set_color(col); mesh.surface_add_vertex(center + t1 + t2)
			mesh.surface_set_color(col); mesh.surface_add_vertex(center - t1 - t2)
			mesh.surface_set_color(col); mesh.surface_add_vertex(center + t1 + t2)
			mesh.surface_set_color(col); mesh.surface_add_vertex(center - t1 + t2)
		mesh.surface_end()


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
		m.transform = _surface_transform(d, 0.14)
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
		torus.inner_radius = 2.8
		torus.outer_radius = 3.5
		torus.rings = 28
		torus.ring_segments = 8
		ring.mesh = torus
		var mat := StandardMaterial3D.new()
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		mat.albedo_color = Color(0.32, 0.96, 1.0, 0.92)
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		ring.material_override = mat
		ring.transform = _surface_transform(CubeSphereMapScript.tile_to_dir(c.x, c.y, c.z), 0.35)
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
		_target_alt = clampf(p_altitude, MIN_ALTITUDE, MAX_ALTITUDE)
	if p_immediate:
		_cam_yaw = _target_yaw
		_cam_pitch = _target_pitch
		_cam_alt = _target_alt
		_update_camera(0.0, true)


func play_intro_zoom() -> void:
	_cam_alt = 240.0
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
		# 按真实天文角直径渲染天空中的恒星（1 AU 处约 0.53°，近掠时剧烈膨胀，远飞时缩成星点！）
		var ang_deg := float(body.get("angular_deg", 0.53))
		var true_visual_radius := SKY_RADIUS * tan(deg_to_rad(clampf(ang_deg, 0.12, 18.0) * 0.5))
		_star_nodes[slot].scale = Vector3.ONE * maxf(3.2, true_visual_radius)
		var lum := pow(float(body.get("mass", 800.0)) / 1000.0, 2.2)
		var dist_au := maxf(0.08, float(body.get("dist_au", 1.0)))
		_star_lights[slot].light_color = col.lerp(Color.WHITE, 0.28)
		_star_lights[slot].light_energy = clampf((lum / (dist_au * dist_au)) * 1.45, 0.06, 3.8)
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


# ── 输入处理（全球轨道 + 区域锁定微操无缝切换） ─────────────

func _gui_input(p_event: InputEvent) -> void:
	if p_event is InputEventMouseButton:
		var mb := p_event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_WHEEL_UP and mb.pressed:
			_target_alt = clampf(_target_alt * 0.80, MIN_ALTITUDE, MAX_ALTITUDE)
			accept_event()
			return
		if mb.button_index == MOUSE_BUTTON_WHEEL_DOWN and mb.pressed:
			_target_alt = clampf(_target_alt * 1.25, MIN_ALTITUDE, MAX_ALTITUDE)
			if _locked_region_id >= 0 and _target_alt > 82.0:
				unlock_region()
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
						_region_target_tilt = clampf(_region_target_tilt + delta.y * 0.005, 0.08, 1.12)
						_region_rot -= delta.x * 0.004
					else:
						var pan_speed := _cam_alt * 0.00145
						var cr := cos(_region_rot)
						var sr := sin(_region_rot)
						var dx := -delta.x * pan_speed
						var dy := delta.y * pan_speed
						_region_target_pan.x = clampf(_region_target_pan.x + dx * cr - dy * sr, -18.0, 18.0)
						_region_target_pan.y = clampf(_region_target_pan.y + dx * sr + dy * cr, -18.0, 18.0)
				else:
					var sens := 0.0038 * clampf(_cam_alt / DEFAULT_ALTITUDE, 0.08, 1.5)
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
		_region_target_pan.x = clampf(_region_target_pan.x + mv.x, -18.0, 18.0)
		_region_target_pan.y = clampf(_region_target_pan.y + mv.y, -18.0, 18.0)
	if Input.is_key_pressed(KEY_Q):
		_region_target_tilt = clampf(_region_target_tilt - p_delta * 0.9, 0.08, 1.12)
	if Input.is_key_pressed(KEY_E):
		_region_target_tilt = clampf(_region_target_tilt + p_delta * 0.9, 0.08, 1.12)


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
	# 双击陆地区域快捷锁定微操！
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
		_ghost_node.transform = _surface_transform(CubeSphereMapScript.rect_center_dir(c.x, c.y, c.z, _placement_size))


# ── 内部渲染与相机更新 ──────────────────────────────────

func _setup_environment() -> void:
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.008, 0.012, 0.024)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.16, 0.21, 0.30)
	env.ambient_light_energy = 0.42
	%WorldEnvironment.environment = env


func _setup_starfield() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 202607
	var mesh := ImmediateMesh.new()
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.vertex_color_use_as_albedo = true
	mesh.surface_begin(Mesh.PRIMITIVE_POINTS, mat)
	for _i in 1400:
		var dir := Vector3(rng.randf_range(-1.0, 1.0), rng.randf_range(-1.0, 1.0), rng.randf_range(-1.0, 1.0)).normalized()
		var bright := rng.randf_range(0.28, 0.96)
		mesh.surface_set_color(Color(bright, bright * 0.96, bright))
		mesh.surface_add_vertex(dir * 2600.0)
	mesh.surface_end()
	var inst := MeshInstance3D.new()
	inst.mesh = mesh
	%Starfield.add_child(inst)


func _setup_planet_meshes() -> void:
	var sphere := SphereMesh.new()
	sphere.radius = PLANET_RADIUS
	sphere.height = PLANET_RADIUS * 2.0
	sphere.radial_segments = 128
	sphere.rings = 64
	%PlanetMesh.mesh = sphere

	var shader := Shader.new()
	shader.code = PLANET_SHADER_CODE
	_planet_mat = ShaderMaterial.new()
	_planet_mat.shader = shader
	%PlanetMesh.material_override = _planet_mat

	var atmo := SphereMesh.new()
	atmo.radius = PLANET_RADIUS * 1.032
	atmo.height = PLANET_RADIUS * 2.064
	atmo.radial_segments = 80
	atmo.rings = 40
	%AtmosphereMesh.mesh = atmo
	var ash := Shader.new()
	ash.code = ATMO_SHADER_CODE
	_atmo_mat = ShaderMaterial.new()
	_atmo_mat.shader = ash
	%AtmosphereMesh.material_override = _atmo_mat

	_shield_mesh = MeshInstance3D.new()
	var ss := SphereMesh.new()
	ss.radius = PLANET_RADIUS * 1.07
	ss.height = PLANET_RADIUS * 2.14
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


func _rebuild_deposits() -> void:
	for child in %DepositsRoot.get_children():
		child.queue_free()
	if _map == null:
		return
	for cl in _map.deposit_clusters:
		var node := BuildingModelsScript.create_deposit_marker(int(cl["kind"]))
		node.transform = _surface_transform(cl["dir"] as Vector3)
		%DepositsRoot.add_child(node)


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

	if _locked_region_id >= 0:
		# 区域锁定局部切平面微操镜头（平滑贴合曲面，无极缩放至离地 2.4 单位！）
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
		pos += Vector3(sin(_anim_time * 41.0), cos(_anim_time * 37.0), sin(_anim_time * 29.0)) * (_shake_amp * 0.8)
	cam.position = pos
	cam.look_at(Vector3.ZERO, Vector3.UP)
