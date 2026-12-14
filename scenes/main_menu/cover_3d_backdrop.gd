extends Control
## AAA 商业级实时 3D 三体英雄封面背景：
## - 右侧旋转高精度 3D 三体行星（多倍频山脊大陆/深海镜面/极冠雪峰/多层流动云系/夜面城市灯火/瑞利蓝金边缘大气）；
## - 地平线三颗光谱迥异恒星（金黄主星日蚀破晓、炽烈蓝巨星、暗红伴星）配多层柔和日冕与光晕；
## - 深空星云穹顶 + 3D 立体分层星空 + 左侧磨砂暗角与极细天文星盘刻度，确保菜单文字清晰可读。

const COVER_PLANET_SHADER := """
shader_type spatial;
render_mode diffuse_burley, specular_schlick_ggx;

uniform float anim_time = 0.0;
uniform vec3 sun_main_dir = vec3(-0.62, 0.36, -0.69);
uniform vec3 sun_blue_dir = vec3(0.55, 0.62, -0.56);

varying vec3 v_local;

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
	return mix(mix(nx00, nx10, f.y), mix(nx01, nx11, f.y), f.z);
}

float fbm(vec3 p) {
	float v = 0.0;
	float a = 0.5;
	for (int i = 0; i < 5; i++) {
		v += a * noise3(p);
		p = p * 2.08 + vec3(11.3, 5.7, 17.1);
		a *= 0.49;
	}
	return v;
}

void vertex() {
	v_local = normalize(VERTEX);
}

void fragment() {
	vec3 d = normalize(v_local);
	float h = fbm(d * 3.1 + vec3(1.4, -0.7, 2.2));
	float ridge = 1.0 - abs(fbm(d * 7.2 + vec3(3.1, 1.2, -2.5)) * 2.0 - 1.0);
	float elev = h * 0.72 + ridge * 0.34;
	float abs_lat = abs(d.y);

	float ocean_mask = 1.0 - smoothstep(0.515, 0.535, elev);
	vec3 abyss = vec3(0.012, 0.045, 0.125);
	vec3 shelf = vec3(0.055, 0.24, 0.42);
	vec3 sea_col = mix(abyss, shelf, smoothstep(0.32, 0.52, elev));

	float moist = fbm(d * 5.2 + vec3(-4.1, 2.8, 1.6));
	vec3 forest = vec3(0.07, 0.18, 0.11);
	vec3 ochre = vec3(0.36, 0.28, 0.17);
	vec3 rock = vec3(0.34, 0.33, 0.32);
	vec3 snow = vec3(0.88, 0.92, 0.97);
	vec3 land_col = mix(forest, ochre, smoothstep(0.35, 0.72, moist));
	land_col = mix(land_col, rock, smoothstep(0.66, 0.78, elev));
	float polar_snow = smoothstep(0.76, 0.90, abs_lat + (h - 0.5) * 0.16);
	float peak_snow = smoothstep(0.76, 0.86, elev);
	land_col = mix(land_col, snow, clamp(max(polar_snow, peak_snow), 0.0, 1.0));

	vec3 base = mix(land_col, sea_col, ocean_mask);

	// 流动大气云系与云影
	vec3 cp = d * 4.4 + vec3(anim_time * 0.014, 0.0, -anim_time * 0.010);
	float warp = fbm(cp * 1.9);
	float clouds = smoothstep(0.53, 0.77, fbm(cp + vec3(warp * 1.1)));
	base = mix(base * (1.0 - clouds * 0.15), vec3(0.92, 0.95, 1.0), clouds * 0.76);

	// 晨昏线与夜面文明工业灯火网络
	vec3 n_world = normalize((MODEL_MATRIX * vec4(d, 0.0)).xyz);
	float sun_dot = dot(n_world, normalize(sun_main_dir));
	float night = smoothstep(0.08, -0.22, sun_dot);
	float twilight = smoothstep(-0.20, 0.04, sun_dot) * (1.0 - smoothstep(0.04, 0.24, sun_dot));

	float city_cluster = smoothstep(0.60, 0.80, fbm(d * 18.0));
	float city_grid = smoothstep(0.68, 0.90, noise3(d * 115.0)) * smoothstep(0.56, 0.82, noise3(d * 52.0));
	float city = city_cluster * city_grid * (1.0 - ocean_mask) * (1.0 - clouds * 0.65) * night;

	// 瑞利边缘散射辉光
	float fres = pow(1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0), 3.2);
	vec3 rim_day = vec3(0.28, 0.68, 1.0);
	vec3 rim_gold = vec3(1.0, 0.64, 0.28);
	vec3 rim_col = mix(rim_day, rim_gold, twilight * 0.85 + smoothstep(-0.1, 0.45, sun_dot) * 0.35);

	ALBEDO = base;
	ROUGHNESS = mix(0.86, 0.18, ocean_mask * (1.0 - clouds));
	METALLIC = mix(0.02, 0.14, ocean_mask * (1.0 - clouds));
	EMISSION = vec3(1.0, 0.74, 0.34) * city * 2.1 + rim_col * fres * 0.58 + vec3(0.88, 0.42, 0.16) * twilight * clouds * 0.28;
}
"""

const COVER_ATMO_SHADER := """
shader_type spatial;
render_mode unshaded, cull_front, blend_add, depth_draw_never;
uniform vec3 sun_dir = vec3(-0.62, 0.36, -0.69);
void fragment() {
	float fres = pow(1.0 - abs(dot(NORMAL, VIEW)), 3.6);
	vec3 n_world = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
	float sun_bias = smoothstep(-0.45, 0.65, dot(-n_world, normalize(sun_dir)));
	vec3 col = mix(vec3(0.18, 0.54, 1.0), vec3(1.0, 0.72, 0.34), sun_bias * 0.55);
	ALBEDO = col;
	ALPHA = clamp(fres * (0.42 + 0.58 * sun_bias), 0.0, 0.92);
}
"""

const COVER_CORONA_SHADER := """
shader_type spatial;
render_mode unshaded, blend_add, depth_draw_never, cull_disabled;
uniform vec3 corona_color = vec3(1.0, 0.82, 0.45);
uniform float intensity = 1.45;
void vertex() {
	MODELVIEW_MATRIX = VIEW_MATRIX * mat4(
		vec4(normalize(INV_VIEW_MATRIX[0].xyz) * length(MODEL_MATRIX[0].xyz), 0.0),
		vec4(normalize(INV_VIEW_MATRIX[1].xyz) * length(MODEL_MATRIX[1].xyz), 0.0),
		vec4(normalize(INV_VIEW_MATRIX[2].xyz) * length(MODEL_MATRIX[2].xyz), 0.0),
		MODEL_MATRIX[3]
	);
}
void fragment() {
	vec2 p = UV * 2.0 - 1.0;
	float r = length(p);
	float core = exp(-r * r * 14.0);
	float halo = exp(-r * 3.1) * 0.68;
	float spike_x = exp(-abs(p.y) * 26.0) * exp(-abs(p.x) * 2.4) * 0.42;
	float spike_y = exp(-abs(p.x) * 26.0) * exp(-abs(p.y) * 2.4) * 0.22;
	float glow = (core + halo + spike_x + spike_y) * smoothstep(1.0, 0.72, r);
	ALBEDO = mix(corona_color, vec3(1.0, 0.98, 0.94), core * 0.75) * intensity;
	ALPHA = clamp(glow, 0.0, 1.0);
}
"""

var _viewport: SubViewport
var _planet_node: MeshInstance3D
var _planet_mat: ShaderMaterial
var _cam: Camera3D
var _overlay: Control
var _time: float = 0.0
var _stars_2d: Array = []


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_build_3d_cover()
	_build_2d_overlay()


func _build_3d_cover() -> void:
	var svc := SubViewportContainer.new()
	svc.set_anchors_preset(Control.PRESET_FULL_RECT)
	svc.stretch = true
	svc.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(svc)

	_viewport = SubViewport.new()
	_viewport.own_world_3d = true
	_viewport.transparent_bg = false
	_viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	_viewport.msaa_3d = Viewport.MSAA_4X
	svc.add_child(_viewport)

	var root3d := Node3D.new()
	_viewport.add_child(root3d)

	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.012, 0.018, 0.042, 1.0)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.10, 0.16, 0.28)
	env.ambient_light_energy = 0.28
	env.tonemap_mode = Environment.TONE_MAPPER_ACES
	var we := WorldEnvironment.new()
	we.environment = env
	root3d.add_child(we)

	_cam = Camera3D.new()
	_cam.fov = 38.0
	_cam.near = 0.1
	_cam.far = 200.0
	_cam.look_at_from_position(Vector3(0.0, 0.15, 6.2), Vector3(0.35, -0.05, 0.0), Vector3.UP)
	root3d.add_child(_cam)

	# 英雄 3D 三体行星（偏右构图，为左侧标题与按钮留出黄金呼吸空间）
	var sphere := SphereMesh.new()
	sphere.radius = 2.18
	sphere.height = 4.36
	sphere.radial_segments = 96
	sphere.rings = 48
	var psh := Shader.new()
	psh.code = COVER_PLANET_SHADER
	_planet_mat = ShaderMaterial.new()
	_planet_mat.shader = psh

	_planet_node = MeshInstance3D.new()
	_planet_node.mesh = sphere
	_planet_node.material_override = _planet_mat
	_planet_node.position = Vector3(1.55, -0.35, 0.0)
	_planet_node.rotation_degrees = Vector3(14.0, -28.0, -12.0)
	root3d.add_child(_planet_node)

	# 瑞利散射外层大气壳
	var atmo_mesh := SphereMesh.new()
	atmo_mesh.radius = 2.28
	atmo_mesh.height = 4.56
	atmo_mesh.radial_segments = 72
	atmo_mesh.rings = 36
	var ash := Shader.new()
	ash.code = COVER_ATMO_SHADER
	var amat := ShaderMaterial.new()
	amat.shader = ash
	var atmo_node := MeshInstance3D.new()
	atmo_node.mesh = atmo_mesh
	atmo_node.material_override = amat
	atmo_node.position = _planet_node.position
	root3d.add_child(atmo_node)

	# 三颗光谱迥异的恒星（金黄主星日蚀边缘、炽烈蓝巨星、暗红伴星）
	_add_cover_sun(root3d, Vector3(-0.32, 1.38, -4.6), 3.4, Color(1.0, 0.78, 0.40), 1.65)
	_add_cover_sun(root3d, Vector3(3.35, 1.85, -8.5), 2.5, Color(0.52, 0.82, 1.0), 1.45)
	_add_cover_sun(root3d, Vector3(4.15, -1.55, -9.8), 1.8, Color(1.0, 0.42, 0.26), 1.25)

	# 三重方向光真实照亮行星昼夜与边缘
	var key_light := DirectionalLight3D.new()
	key_light.light_color = Color(1.0, 0.88, 0.70)
	key_light.light_energy = 2.4
	key_light.look_at_from_position(Vector3(-4.0, 2.4, -3.6), _planet_node.position, Vector3.UP)
	root3d.add_child(key_light)

	var rim_light := DirectionalLight3D.new()
	rim_light.light_color = Color(0.45, 0.78, 1.0)
	rim_light.light_energy = 0.85
	rim_light.look_at_from_position(Vector3(5.0, 3.0, -4.5), _planet_node.position, Vector3.UP)
	root3d.add_child(rim_light)

	var warm_fill := DirectionalLight3D.new()
	warm_fill.light_color = Color(1.0, 0.46, 0.30)
	warm_fill.light_energy = 0.32
	warm_fill.look_at_from_position(Vector3(4.5, -2.5, 1.5), _planet_node.position, Vector3.UP)
	root3d.add_child(warm_fill)

	# 3D 远景星点（MultiMesh 零开销）
	var rng := RandomNumberGenerator.new()
	rng.seed = 20261214
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	var star_q := SphereMesh.new()
	star_q.radius = 0.045
	star_q.height = 0.09
	star_q.radial_segments = 6
	star_q.rings = 3
	mm.mesh = star_q
	mm.instance_count = 420
	var smat := StandardMaterial3D.new()
	smat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	smat.vertex_color_use_as_albedo = true
	for i in 420:
		var theta := rng.randf_range(0.0, TAU)
		var phi := acos(rng.randf_range(-0.92, 0.92))
		var dist := rng.randf_range(28.0, 62.0)
		var p := Vector3(sin(phi) * cos(theta), cos(phi), sin(phi) * sin(theta)) * dist
		if p.z > 2.0:
			p.z = -absf(p.z) - 8.0
		var sc := rng.randf_range(0.45, 1.9)
		mm.set_instance_transform(i, Transform3D(Basis.IDENTITY.scaled(Vector3.ONE * sc), p))
		var tint_roll := rng.randf()
		var col := Color(0.86, 0.92, 1.0)
		if tint_roll < 0.22:
			col = Color(1.0, 0.84, 0.62)
		elif tint_roll < 0.42:
			col = Color(0.62, 0.84, 1.0)
		mm.set_instance_color(i, col * rng.randf_range(0.45, 1.0))
	var mmi := MultiMeshInstance3D.new()
	mmi.multimesh = mm
	mmi.material_override = smat
	root3d.add_child(mmi)


func _add_cover_sun(p_parent: Node3D, p_pos: Vector3, p_scale: float, p_col: Color, p_intensity: float) -> void:
	var q := QuadMesh.new()
	q.size = Vector2(p_scale, p_scale)
	var sh := Shader.new()
	sh.code = COVER_CORONA_SHADER
	var mat := ShaderMaterial.new()
	mat.shader = sh
	mat.set_shader_parameter("corona_color", Vector3(p_col.r, p_col.g, p_col.b))
	mat.set_shader_parameter("intensity", p_intensity)
	var mi := MeshInstance3D.new()
	mi.mesh = q
	mi.material_override = mat
	mi.position = p_pos
	p_parent.add_child(mi)


func _build_2d_overlay() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 9001
	for _i in 64:
		_stars_2d.append({
			"x": rng.randf(),
			"y": rng.randf(),
			"r": rng.randf_range(0.6, 1.5),
			"ph": rng.randf_range(0.0, TAU),
		})
	_overlay = Control.new()
	_overlay.set_anchors_preset(Control.PRESET_FULL_RECT)
	_overlay.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_overlay.draw.connect(_draw_astrolabe_overlay)
	add_child(_overlay)


func _process(p_delta: float) -> void:
	_time += p_delta
	if _planet_node != null:
		_planet_node.rotate_y(p_delta * 0.032)
	if _planet_mat != null:
		_planet_mat.set_shader_parameter("anim_time", _time)
	if _cam != null:
		_cam.position.x = sin(_time * 0.14) * 0.08
		_cam.position.y = 0.15 + cos(_time * 0.11) * 0.05
		_cam.look_at(Vector3(0.35, -0.05, 0.0), Vector3.UP)
	if _overlay != null:
		_overlay.queue_redraw()


func _draw_astrolabe_overlay() -> void:
	var sz := _overlay.size
	if sz.x < 10.0 or sz.y < 10.0:
		return
	# 左侧无条带丝滑深空渐变暗幕（硬件插值顶点色，零竖纹！）
	var w_scrim := sz.x * 0.56
	_overlay.draw_polygon(
		PackedVector2Array([Vector2(0, 0), Vector2(w_scrim * 0.55, 0), Vector2(w_scrim * 0.55, sz.y), Vector2(0, sz.y)]),
		PackedColorArray([
			Color(0.010, 0.015, 0.036, 0.82),
			Color(0.010, 0.015, 0.036, 0.42),
			Color(0.010, 0.015, 0.036, 0.42),
			Color(0.010, 0.015, 0.036, 0.82),
		])
	)
	_overlay.draw_polygon(
		PackedVector2Array([Vector2(w_scrim * 0.55, 0), Vector2(w_scrim, 0), Vector2(w_scrim, sz.y), Vector2(w_scrim * 0.55, sz.y)]),
		PackedColorArray([
			Color(0.010, 0.015, 0.036, 0.42),
			Color(0.010, 0.015, 0.036, 0.0),
			Color(0.010, 0.015, 0.036, 0.0),
			Color(0.010, 0.015, 0.036, 0.42),
		])
	)

	# 顶部与底部柔和渐变暗角
	_overlay.draw_polygon(
		PackedVector2Array([Vector2(0, 0), Vector2(sz.x, 0), Vector2(sz.x, 48.0), Vector2(0, 48.0)]),
		PackedColorArray([Color(0.008, 0.012, 0.028, 0.55), Color(0.008, 0.012, 0.028, 0.55), Color(0.008, 0.012, 0.028, 0.0), Color(0.008, 0.012, 0.028, 0.0)])
	)
	_overlay.draw_polygon(
		PackedVector2Array([Vector2(0, sz.y - 68.0), Vector2(sz.x, sz.y - 68.0), Vector2(sz.x, sz.y), Vector2(0, sz.y)]),
		PackedColorArray([Color(0.008, 0.012, 0.028, 0.0), Color(0.008, 0.012, 0.028, 0.0), Color(0.008, 0.012, 0.028, 0.72), Color(0.008, 0.012, 0.028, 0.72)])
	)

	# 右侧行星外围精致天文测绘星盘弧线与刻度
	var cx := sz.x * 0.66
	var cy := sz.y * 0.54
	var base_r := minf(sz.x, sz.y) * 0.38
	_overlay.draw_arc(Vector2(cx, cy), base_r, -PI * 0.85, PI * 0.35, 96, Color(0.42, 0.78, 1.0, 0.14), 1.0, true)
	_overlay.draw_arc(Vector2(cx, cy), base_r * 1.14, -PI * 0.62 + _time * 0.015, PI * 0.18 + _time * 0.015, 72, Color(1.0, 0.78, 0.42, 0.16), 1.2, true)
	for tick in 36:
		var ang := float(tick) * (TAU / 36.0) + _time * 0.006
		var p0 := Vector2(cx, cy) + Vector2(cos(ang), sin(ang)) * (base_r * 1.12)
		var p1 := Vector2(cx, cy) + Vector2(cos(ang), sin(ang)) * (base_r * (1.16 if tick % 3 == 0 else 1.14))
		_overlay.draw_line(p0, p1, Color(0.55, 0.82, 1.0, 0.14 if tick % 3 == 0 else 0.07), 1.0, true)
