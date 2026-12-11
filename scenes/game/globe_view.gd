extends Control
## v2 全屏 3D 星球交互视图：自由轨道镜头、天空自转、三恒星光照、球面气候着色器、
## 疆域与迷雾边界、3D 建筑/资源点/遗迹/卫星、建造预览与精确射线拾取。

signal site_hovered(site_id: int)
signal site_clicked(site_id: int)
signal building_clicked(building_id: int)
signal empty_clicked()

const PlanetMapScript = preload("res://scripts/sim/planet_map.gd")
const BuildingModelsScript = preload("res://scripts/rendering/building_models.gd")

const PLANET_RADIUS := 10.0
const SKY_RADIUS := 190.0
const MIN_CAM_DIST := 13.0
const DEFAULT_CAM_DIST := 25.0
const MAX_CAM_DIST := 48.0
const DRAG_THRESHOLD_PX := 6.0

const PLANET_SHADER_CODE := """
shader_type spatial;
render_mode diffuse_burley, specular_schlick_ggx;

uniform sampler2D albedo_tex : source_color, filter_linear;
uniform sampler2D mask_tex : filter_linear;
uniform float s_cold = 0.0;
uniform float s_heat = 0.0;
uniform float s_rad = 0.0;
uniform float territory_view = 0.0;
uniform float anim_time = 0.0;
uniform int hover_valid = 0;
uniform vec3 hover_dir = vec3(0.0, 1.0, 0.0);

varying vec3 v_dir;

void vertex() {
	v_dir = normalize(VERTEX);
}

void fragment() {
	vec3 d = normalize(v_dir);
	float lat = asin(clamp(d.y, -1.0, 1.0));
	float lat_deg = abs(degrees(lat));
	float lon = atan(-d.z, d.x);
	vec2 uv = vec2(fract(lon / 6.28318530718 + 0.5), clamp(0.5 - lat / 3.14159265359, 0.002, 0.998));

	vec3 base = texture(albedo_tex, uv).rgb;
	vec4 mask = texture(mask_tex, uv);
	float in_terr = mask.r;
	float is_vis = mask.g;
	float border = mask.b;
	float city_light = mask.a;

	// Ice cap growth in cold
	float ice_edge = 68.0 - 42.0 * clamp(s_cold, 0.0, 1.5);
	float edge_noise = sin(lon * 7.0 + lat * 11.0) * 2.5 + cos(lon * 13.0 - lat * 5.0) * 1.5;
	float ice_blend = smoothstep(ice_edge - 4.0, ice_edge + 3.0, lat_deg + edge_noise);
	base = mix(base, vec3(0.86, 0.91, 0.97), ice_blend * clamp(0.35 + s_cold * 0.65, 0.0, 0.95));

	// Heat scorching
	float heat_f = clamp(s_heat, 0.0, 1.5) / 1.5;
	float is_ocean = step(base.r + 0.04, base.b);
	vec3 scorched_land = mix(base, vec3(0.58, 0.30, 0.14), heat_f * 0.62);
	vec3 scorched_sea = mix(base, vec3(0.06, 0.08, 0.14), heat_f * 0.45);
	base = mix(scorched_land, scorched_sea, is_ocean);

	// Territory view desaturation
	if (territory_view > 0.5) {
		float luma = dot(base, vec3(0.299, 0.587, 0.114));
		base = mix(base, vec3(luma) * vec3(0.75, 0.85, 0.98), 0.55);
	}

	// Territory & visibility fog darkening
	float shade = mix(0.22, mix(0.56, 1.0, in_terr), is_vis);
	base *= shade;

	// Territory glowing border
	vec3 border_col = mix(vec3(0.28, 0.88, 1.0), vec3(0.45, 1.0, 0.78), territory_view);
	vec3 emit = border_col * border * (0.75 + 0.35 * territory_view);

	// Radiation polar aurora
	if (s_rad > 0.05) {
		float band = smoothstep(50.0, 62.0, lat_deg) * (1.0 - smoothstep(74.0, 84.0, lat_deg));
		float wave = 0.5 + 0.5 * sin(lon * 6.0 + anim_time * 1.8 + lat * 9.0);
		vec3 aurora_col = mix(vec3(0.18, 0.95, 0.62), vec3(0.66, 0.35, 1.0), wave);
		emit += aurora_col * band * wave * clamp(s_rad, 0.0, 1.5) * 0.75;
	}

	// City lights & ambient readability
	emit += vec3(1.0, 0.82, 0.44) * city_light * 0.48;
	emit += base * (0.07 + 0.05 * is_vis);

	// Hovered site ring
	if (hover_valid != 0) {
		float ang = degrees(acos(clamp(dot(d, normalize(hover_dir)), -1.0, 1.0)));
		float ring = smoothstep(3.8, 3.2, ang) * smoothstep(2.3, 2.9, ang);
		vec3 hcol = hover_valid > 0 ? vec3(0.35, 1.0, 0.66) : vec3(1.0, 0.38, 0.35);
		emit += hcol * ring * 0.95;
	}

	ALBEDO = base;
	ROUGHNESS = mix(0.78, 0.28, is_ocean * (1.0 - ice_blend));
	METALLIC = 0.05;
	EMISSION = emit;
}
"""

const ATMO_SHADER_CODE := """
shader_type spatial;
render_mode blend_add, depth_draw_never, cull_front, unshaded;

uniform vec4 rim_color : source_color = vec4(0.28, 0.66, 1.0, 0.55);

void fragment() {
	float fresnel = pow(1.0 - clamp(abs(dot(NORMAL, VIEW)), 0.0, 1.0), 2.8);
	ALBEDO = rim_color.rgb * fresnel * 1.35;
	ALPHA = fresnel * rim_color.a;
}
"""

const STAR_CORONA_SHADER := """
shader_type spatial;
render_mode blend_add, depth_draw_never, unshaded;
uniform vec4 corona_color : source_color = vec4(1.0, 0.82, 0.42, 0.55);
void fragment() {
	float f = pow(clamp(abs(dot(NORMAL, VIEW)), 0.0, 1.0), 2.2);
	ALBEDO = corona_color.rgb * f * 1.5;
	ALPHA = f * corona_color.a;
}
"""

const SHIELD_SHADER_CODE := """
shader_type spatial;
render_mode blend_add, depth_draw_never, cull_front, unshaded;

uniform vec4 shield_color : source_color = vec4(0.42, 0.72, 1.0, 0.36);
uniform float anim_time = 0.0;
uniform float pulse = 0.0;

void fragment() {
	float fresnel = pow(1.0 - clamp(abs(dot(NORMAL, VIEW)), 0.0, 1.0), 2.1);
	float ripple = 0.82 + 0.18 * sin(UV.y * 42.0 - anim_time * 3.2);
	ALBEDO = shield_color.rgb * (1.1 + pulse * 1.4) * fresnel * ripple;
	ALPHA = clamp(fresnel * shield_color.a * (1.0 + pulse * 0.9) * ripple, 0.0, 0.85);
}
"""

var _map: PlanetMapScript
var _planet_mat: ShaderMaterial
var _atmo_mat: ShaderMaterial
var _shield_mesh: MeshInstance3D
var _shield_mat: ShaderMaterial
var _mirror_ring: MeshInstance3D
var _mirror_mat: StandardMaterial3D
var _mask_image: Image
var _mask_tex: ImageTexture
var _settlements_cache: Array = []
var _visible_margin_cache: float = 10.0
var _revealed_bands_cache: int = 0

var _cam_yaw: float = 0.4
var _cam_pitch: float = 0.32
var _cam_dist: float = DEFAULT_CAM_DIST
var _target_yaw: float = 0.4
var _target_pitch: float = 0.32
var _target_dist: float = DEFAULT_CAM_DIST
var _vel_yaw: float = 0.0
var _vel_pitch: float = 0.0

var _dragging: bool = false
var _pointer_down: bool = false
var _pointer_button: int = 0
var _down_pos := Vector2.ZERO
var _last_pos := Vector2.ZERO

var _hovered_site: int = -1
var _selected_building_id: int = -1
var _territory_view: bool = false
var _engine_firing: bool = false
var _anim_time: float = 0.0
var _shake_amp: float = 0.0

var _building_nodes: Dictionary = {}       # id -> Node3D
var _building_sites: Dictionary = {}       # site_id -> building_id
var _building_items: Dictionary = {}       # id -> Dictionary
var _deposit_nodes: Dictionary = {}        # site_id -> Node3D
var _ruin_nodes: Dictionary = {}           # site_id -> Node3D
var _star_nodes: Array[Node3D] = []
var _star_lights: Array[DirectionalLight3D] = []
var _satellite_nodes: Array[Node3D] = []

var _placement_type: String = ""
var _placement_valid: Dictionary = {}      # site_id -> true
var _placement_markers: Node3D
var _ghost_node: Node3D
var _highlight_nodes: Array[Node3D] = []
var _highlight_sites: Array = []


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
	_update_camera(0.0, true)


func _process(p_delta: float) -> void:
	_anim_time += p_delta
	if _planet_mat != null:
		_planet_mat.set_shader_parameter("anim_time", _anim_time)
	if _shield_mat != null:
		_shield_mat.set_shader_parameter("anim_time", _anim_time)
	if _mirror_ring != null and _mirror_ring.visible:
		_mirror_ring.rotation.y += p_delta * 0.25
	_update_camera(p_delta, false)
	_update_building_animations()
	_update_highlights()
	_update_satellites()
	if _shake_amp > 0.001:
		_shake_amp = maxf(0.0, _shake_amp - p_delta * 1.4)


func setup(p_map: PlanetMapScript) -> void:
	_ensure_initialized()
	_map = p_map
	if _map == null:
		return
	var albedo_img: Image = _map.generate_albedo_image(512, 256)
	var albedo_tex := ImageTexture.create_from_image(albedo_img)
	_planet_mat.set_shader_parameter("albedo_tex", albedo_tex)
	_rebuild_deposits_and_ruins()
	refresh_territory([], 10.0, 0)


func refresh_territory(p_settlements: Array = [], p_visible_margin_deg: float = 10.0, p_revealed_bands: int = 0) -> void:
	_settlements_cache = p_settlements.duplicate(true)
	_visible_margin_cache = p_visible_margin_deg
	_revealed_bands_cache = p_revealed_bands
	_rebuild_mask_texture()
	_refresh_deposit_ruin_visibility()
	if not _placement_type.is_empty():
		_rebuild_placement_markers()


func set_buildings(p_list: Array) -> void:
	var seen: Dictionary = {}
	_building_sites.clear()
	_building_items.clear()
	var changed_layout := false

	for entry in p_list:
		var item: Dictionary = entry
		var bid := int(item.get("id", -1))
		var btype := str(item.get("type", ""))
		var site_id := int(item.get("site", -1))
		if bid < 0 or site_id < 0 or _map == null or site_id >= _map.get_site_count():
			continue
		seen[bid] = true
		_building_sites[site_id] = bid
		_building_items[bid] = item
		var existing: Node3D = _building_nodes.get(bid, null)
		if existing != null and str(existing.get_meta("building_type", "")) != btype:
			existing.queue_free()
			_building_nodes.erase(bid)
			existing = null
		if existing == null:
			var node := BuildingModelsScript.create(btype, false)
			node.set_meta("building_id", bid)
			node.set_meta("site_id", site_id)
			node.transform = _surface_transform(_map.get_site_dir(site_id))
			%BuildingsRoot.add_child(node)
			_building_nodes[bid] = node
			changed_layout = true
		BuildingModelsScript.update(_building_nodes[bid], item, bid == _selected_building_id, _anim_time, _engine_firing)

	for bid in _building_nodes.keys():
		if not seen.has(bid):
			(_building_nodes[bid] as Node3D).queue_free()
			_building_nodes.erase(bid)
			changed_layout = true

	if changed_layout:
		_rebuild_mask_texture()
		_refresh_deposit_ruin_visibility()


func set_selected_building(p_building_id: int) -> void:
	_selected_building_id = p_building_id
	for bid in _building_nodes:
		var item: Dictionary = _building_items.get(bid, {})
		BuildingModelsScript.update(_building_nodes[bid], item, bid == _selected_building_id, _anim_time, _engine_firing)


func set_ruin_excavated_sites(p_sites: Array) -> void:
	if _map != null:
		for sid in _map.get_ruin_sites():
			if not _ruin_nodes.has(sid):
				var rnode := BuildingModelsScript.create_ruin_marker(sid in p_sites)
				rnode.transform = _surface_transform(_map.get_site_dir(sid))
				rnode.set_meta("excavated", sid in p_sites)
				rnode.visible = _settlements_cache.is_empty() or _map.is_visible(sid)
				%RuinsRoot.add_child(rnode)
				_ruin_nodes[sid] = rnode
	for site_id in _ruin_nodes:
		var is_exc: bool = site_id in p_sites
		var node: Node3D = _ruin_nodes[site_id]
		if bool(node.get_meta("excavated", false)) != is_exc:
			var tf := node.transform
			var vis := node.visible
			node.queue_free()
			var fresh := BuildingModelsScript.create_ruin_marker(is_exc)
			fresh.transform = tf
			fresh.visible = vis
			fresh.set_meta("excavated", is_exc)
			%RuinsRoot.add_child(fresh)
			_ruin_nodes[site_id] = fresh


func set_satellites(p_count: int) -> void:
	var target := clampi(p_count, 0, 12)
	if target == _satellite_nodes.size():
		return
	for node in _satellite_nodes:
		node.queue_free()
	_satellite_nodes.clear()
	for i in target:
		var sat := BuildingModelsScript.create_satellite(i)
		%SatellitesRoot.add_child(sat)
		_satellite_nodes.append(sat)


func set_engine_firing(p_firing: bool) -> void:
	_engine_firing = p_firing


func trigger_shake(p_strength: float = 0.45) -> void:
	_shake_amp = maxf(_shake_amp, p_strength)


func set_sky(p_bodies: Array, p_planet_index: int, p_rotation_deg: float) -> void:
	%SkyRoot.rotation.y = -deg_to_rad(p_rotation_deg)
	if p_bodies.size() < 4 or p_planet_index < 0 or p_planet_index >= p_bodies.size():
		return
	var planet_pos: Vector3 = p_bodies[p_planet_index]["position"]
	var star_slot := 0
	for index in p_bodies.size():
		if index == p_planet_index:
			continue
		if star_slot >= _star_nodes.size():
			break
		var body: Dictionary = p_bodies[index]
		var is_alive := bool(body.get("alive", true))
		var star_node := _star_nodes[star_slot]
		var light := _star_lights[star_slot]
		star_node.visible = is_alive
		if not is_alive:
			light.light_energy = 0.0
			star_slot += 1
			continue
		var rel: Vector3 = (body["position"] as Vector3) - planet_pos
		var dist := maxf(1.0, rel.length())
		var dir := rel / dist
		var mass := float(body.get("mass", 800.0))
		var radius := float(body.get("radius", 25.0))
		var col: Color = body.get("color", Color(1.0, 0.85, 0.5))

		star_node.position = dir * SKY_RADIUS
		var apparent := clampf((radius / dist) * SKY_RADIUS * 1.18, 2.2, 38.0)
		star_node.scale = Vector3.ONE * apparent
		var core := star_node.get_node_or_null("Core") as MeshInstance3D
		if core != null and core.material_override is StandardMaterial3D:
			(core.material_override as StandardMaterial3D).albedo_color = col.lerp(Color.WHITE, 0.35)
		var corona := star_node.get_node_or_null("Corona") as MeshInstance3D
		if corona != null and corona.material_override is ShaderMaterial:
			(corona.material_override as ShaderMaterial).set_shader_parameter("corona_color", Color(col, 0.68))

		var lum := pow(mass / 1000.0, 2.2)
		var energy := clampf(lum * pow(300.0 / dist, 2.0) * 1.35, 0.05, 3.6)
		light.light_color = col.lerp(Color.WHITE, 0.25)
		light.light_energy = energy
		var up := Vector3.UP if absf(dir.y) < 0.95 else Vector3.FORWARD
		light.basis = Basis.looking_at(-dir, up)
		star_slot += 1


func set_defenses(p_defenses: Dictionary, p_climate: Dictionary) -> void:
	if _shield_mesh != null and _shield_mat != null:
		var sstr := float(p_defenses.get("shield_strength", 0.0))
		_shield_mesh.visible = sstr > 0.02
		if _shield_mesh.visible:
			var absorbed := float(p_climate.get("shield_absorbed", 0.0))
			var pulse := clampf(absorbed / 8.0, 0.0, 1.0)
			var base_col := Color(0.36, 0.72, 1.0, 0.22 + sstr * 0.24).lerp(Color(0.76, 0.44, 1.0, 0.58), pulse)
			_shield_mat.set_shader_parameter("shield_color", base_col)
			_shield_mat.set_shader_parameter("pulse", pulse)
	if _mirror_ring != null and _mirror_mat != null:
		var mstr := float(p_defenses.get("mirror_strength", 0.0))
		var mmode := str(p_defenses.get("mirror_mode", "off"))
		_mirror_ring.visible = mstr > 0.02 and mmode != "off"
		if _mirror_ring.visible:
			var mcol := Color(0.68, 0.94, 1.0, 0.72) if mmode == "shade" else Color(1.0, 0.82, 0.36, 0.78)
			_mirror_mat.albedo_color = mcol
	var tide := float(p_climate.get("tide", 1.0))
	if tide > 3.5:
		_shake_amp = maxf(_shake_amp, clampf((tide - 3.5) * 0.05, 0.04, 0.22))
	var nova_rad := float(p_climate.get("nova_rad", 0.0))
	if nova_rad > 2.0 and _atmo_mat != null:
		_atmo_mat.set_shader_parameter("rim_color", Color(1.0, 0.65, 0.88, 0.88))


func set_climate(p_climate: Dictionary) -> void:
	var s_cold := float(p_climate.get("s_cold", 0.0))
	var s_heat := float(p_climate.get("s_heat", 0.0))
	var s_rad := float(p_climate.get("s_rad", 0.0))
	_planet_mat.set_shader_parameter("s_cold", s_cold)
	_planet_mat.set_shader_parameter("s_heat", s_heat)
	_planet_mat.set_shader_parameter("s_rad", s_rad)
	var rim := Color(0.28, 0.66, 1.0, 0.55)
	if s_heat > 0.05:
		rim = rim.lerp(Color(1.0, 0.36, 0.16, 0.72), clampf(s_heat, 0.0, 1.0))
	elif s_cold > 0.05:
		rim = rim.lerp(Color(0.55, 0.85, 1.0, 0.68), clampf(s_cold, 0.0, 1.0))
	elif s_rad > 0.05:
		rim = rim.lerp(Color(0.75, 0.42, 1.0, 0.72), clampf(s_rad, 0.0, 1.0))
	_atmo_mat.set_shader_parameter("rim_color", rim)


func set_placement_mode(p_type_id: String, p_valid_sites: Dictionary) -> void:
	_placement_type = p_type_id
	_placement_valid = p_valid_sites.duplicate()
	_rebuild_placement_markers()
	if _ghost_node != null:
		_ghost_node.queue_free()
		_ghost_node = null
	if not _placement_type.is_empty():
		_ghost_node = BuildingModelsScript.create(_placement_type, true)
		_ghost_node.visible = false
		%MarkersRoot.add_child(_ghost_node)
		_update_hover_visuals()


func clear_placement_mode() -> void:
	_placement_type = ""
	_placement_valid.clear()
	if _placement_markers != null:
		_placement_markers.queue_free()
		_placement_markers = null
	if _ghost_node != null:
		_ghost_node.queue_free()
		_ghost_node = null
	_update_hover_visuals()


func set_highlight_sites(p_sites: Array) -> void:
	_highlight_sites = p_sites.duplicate()
	for node in _highlight_nodes:
		node.queue_free()
	_highlight_nodes.clear()
	if _map == null:
		return
	for sid_val in _highlight_sites:
		var sid := int(sid_val)
		if sid < 0 or sid >= _map.get_site_count():
			continue
		var ring := MeshInstance3D.new()
		var torus := TorusMesh.new()
		torus.inner_radius = 0.42
		torus.outer_radius = 0.56
		torus.rings = 24
		torus.ring_segments = 8
		ring.mesh = torus
		var mat := StandardMaterial3D.new()
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		mat.albedo_color = Color(0.32, 0.96, 1.0, 0.92)
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		ring.material_override = mat
		ring.transform = _surface_transform(_map.get_site_dir(sid), 0.08)
		%MarkersRoot.add_child(ring)
		_highlight_nodes.append(ring)


func set_territory_view(p_enabled: bool) -> void:
	_territory_view = p_enabled
	_planet_mat.set_shader_parameter("territory_view", 1.0 if p_enabled else 0.0)


func focus_site(p_site_id: int, p_immediate: bool = false, p_distance: float = -1.0) -> void:
	if _map == null or p_site_id < 0 or p_site_id >= _map.get_site_count():
		return
	var dir: Vector3 = _map.get_site_dir(p_site_id)
	_target_yaw = atan2(dir.x, dir.z)
	_target_pitch = clampf(asin(clampf(dir.y, -0.96, 0.96)), -1.38, 1.38)
	if p_distance > 0.0:
		_target_dist = clampf(p_distance, MIN_CAM_DIST, MAX_CAM_DIST)
	_vel_yaw = 0.0
	_vel_pitch = 0.0
	if p_immediate:
		_cam_yaw = _target_yaw
		_cam_pitch = _target_pitch
		_cam_dist = _target_dist
		_update_camera(0.0, true)


func play_intro_zoom() -> void:
	_cam_dist = 78.0
	_target_dist = DEFAULT_CAM_DIST + 4.0
	_update_camera(0.0, true)


func get_hovered_site() -> int:
	return _hovered_site


func get_camera() -> Camera3D:
	return %Camera3D


func pick_site_at_screen(p_screen_pos: Vector2) -> int:
	if _map == null:
		return -1
	var cam := %Camera3D as Camera3D
	var vp_size := size
	if vp_size.x <= 1.0 or vp_size.y <= 1.0:
		return -1
	var sub_vp := %SubViewport as SubViewport
	var mapped := p_screen_pos * Vector2(sub_vp.size) / vp_size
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
	return _map.find_nearest_site(hit)


# ── 输入处理 ────────────────────────────────────────

func _gui_input(p_event: InputEvent) -> void:
	if p_event is InputEventMouseButton:
		var mb := p_event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_WHEEL_UP and mb.pressed:
			_target_dist = clampf(_target_dist * 0.88, MIN_CAM_DIST, MAX_CAM_DIST)
			accept_event()
			return
		if mb.button_index == MOUSE_BUTTON_WHEEL_DOWN and mb.pressed:
			_target_dist = clampf(_target_dist * 1.14, MIN_CAM_DIST, MAX_CAM_DIST)
			accept_event()
			return
		if mb.button_index in [MOUSE_BUTTON_LEFT, MOUSE_BUTTON_RIGHT]:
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
				elif not was_drag and btn == MOUSE_BUTTON_RIGHT and not _placement_type.is_empty():
					clear_placement_mode()
			accept_event()
	elif p_event is InputEventMouseMotion:
		var mm := p_event as InputEventMouseMotion
		if _pointer_down:
			if not _dragging and mm.position.distance_to(_down_pos) >= DRAG_THRESHOLD_PX:
				_dragging = true
			if _dragging:
				var delta := mm.position - _last_pos
				_last_pos = mm.position
				var sens := 0.0045 * clampf(_cam_dist / DEFAULT_CAM_DIST, 0.35, 1.5)
				_target_yaw -= delta.x * sens
				_target_pitch = clampf(_target_pitch + delta.y * sens, -1.42, 1.42)
				_vel_yaw = -delta.x * sens * 0.25
				_vel_pitch = delta.y * sens * 0.25
				accept_event()
				return
		var new_hover := pick_site_at_screen(mm.position)
		if new_hover != _hovered_site:
			_hovered_site = new_hover
			_update_hover_visuals()
			site_hovered.emit(_hovered_site)


func _unhandled_key_input(p_event: InputEvent) -> void:
	if not p_event is InputEventKey:
		return
	var ke := p_event as InputEventKey
	if not ke.pressed:
		return
	if ke.keycode == KEY_Q:
		_target_dist = clampf(_target_dist * 0.88, MIN_CAM_DIST, MAX_CAM_DIST)
	elif ke.keycode == KEY_E:
		_target_dist = clampf(_target_dist * 1.14, MIN_CAM_DIST, MAX_CAM_DIST)


func _handle_click(p_pos: Vector2) -> void:
	var site_id := pick_site_at_screen(p_pos)
	if site_id < 0:
		empty_clicked.emit()
		return
	if not _placement_type.is_empty():
		site_clicked.emit(site_id)
		return
	if _building_sites.has(site_id):
		building_clicked.emit(int(_building_sites[site_id]))
	else:
		site_clicked.emit(site_id)


# ── 内部构建与同步 ──────────────────────────────────

func _setup_environment() -> void:
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.014, 0.022, 0.044)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.18, 0.24, 0.36)
	env.ambient_light_energy = 0.45
	%WorldEnvironment.environment = env


func _setup_starfield() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 202607
	var mesh := ImmediateMesh.new()
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.vertex_color_use_as_albedo = true
	mesh.surface_begin(Mesh.PRIMITIVE_POINTS, mat)
	for _i in 900:
		var dir := Vector3(rng.randf_range(-1.0, 1.0), rng.randf_range(-1.0, 1.0), rng.randf_range(-1.0, 1.0)).normalized()
		var bright := rng.randf_range(0.35, 0.95)
		mesh.surface_set_color(Color(bright * rng.randf_range(0.85, 1.0), bright * rng.randf_range(0.88, 1.0), bright))
		mesh.surface_add_vertex(dir * 260.0)
	mesh.surface_end()
	var inst := MeshInstance3D.new()
	inst.mesh = mesh
	%Starfield.add_child(inst)


func _setup_planet_meshes() -> void:
	var sphere := SphereMesh.new()
	sphere.radius = PLANET_RADIUS
	sphere.height = PLANET_RADIUS * 2.0
	sphere.radial_segments = 96
	sphere.rings = 48
	%PlanetMesh.mesh = sphere

	var shader := Shader.new()
	shader.code = PLANET_SHADER_CODE
	_planet_mat = ShaderMaterial.new()
	_planet_mat.shader = shader
	_mask_image = Image.create(256, 128, false, Image.FORMAT_RGBA8)
	_mask_image.fill(Color(1.0, 1.0, 0.0, 0.0))
	_mask_tex = ImageTexture.create_from_image(_mask_image)
	_planet_mat.set_shader_parameter("mask_tex", _mask_tex)
	%PlanetMesh.material_override = _planet_mat

	var atmo_sphere := SphereMesh.new()
	atmo_sphere.radius = PLANET_RADIUS * 1.055
	atmo_sphere.height = PLANET_RADIUS * 2.11
	atmo_sphere.radial_segments = 64
	atmo_sphere.rings = 32
	%AtmosphereMesh.mesh = atmo_sphere
	var atmo_shader := Shader.new()
	atmo_shader.code = ATMO_SHADER_CODE
	_atmo_mat = ShaderMaterial.new()
	_atmo_mat.shader = atmo_shader
	%AtmosphereMesh.material_override = _atmo_mat

	# 行星磁层护盾穹壳（仅在建成并激活时显示）
	_shield_mesh = MeshInstance3D.new()
	_shield_mesh.name = "MagnetosphereShield"
	var sh_sphere := SphereMesh.new()
	sh_sphere.radius = PLANET_RADIUS * 1.11
	sh_sphere.height = PLANET_RADIUS * 2.22
	sh_sphere.radial_segments = 48
	sh_sphere.rings = 24
	_shield_mesh.mesh = sh_sphere
	var sh_shader := Shader.new()
	sh_shader.code = SHIELD_SHADER_CODE
	_shield_mat = ShaderMaterial.new()
	_shield_mat.shader = sh_shader
	_shield_mesh.material_override = _shield_mat
	_shield_mesh.visible = false
	%AtmosphereMesh.get_parent().add_child(_shield_mesh)

	# 轨道遮阳/聚光镜阵列环（仅在建成并开启遮阳/聚光模式时显示）
	_mirror_ring = MeshInstance3D.new()
	_mirror_ring.name = "OrbitalMirrorRing"
	var mt := TorusMesh.new()
	mt.inner_radius = PLANET_RADIUS * 1.34
	mt.outer_radius = PLANET_RADIUS * 1.40
	mt.rings = 48
	mt.ring_segments = 10
	_mirror_ring.mesh = mt
	_mirror_ring.rotation_degrees = Vector3(18.0, 0.0, 12.0)
	_mirror_mat = StandardMaterial3D.new()
	_mirror_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_mirror_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_mirror_mat.albedo_color = Color(0.68, 0.94, 1.0, 0.72)
	_mirror_ring.material_override = _mirror_mat
	_mirror_ring.visible = false
	%AtmosphereMesh.get_parent().add_child(_mirror_ring)


func _setup_stars_and_lights() -> void:
	var corona_shader := Shader.new()
	corona_shader.code = STAR_CORONA_SHADER
	for i in 3:
		var holder := Node3D.new()
		holder.name = "Star_%d" % i
		var core := MeshInstance3D.new()
		core.name = "Core"
		var s := SphereMesh.new()
		s.radius = 1.0
		s.height = 2.0
		s.radial_segments = 24
		s.rings = 12
		core.mesh = s
		var cmat := StandardMaterial3D.new()
		cmat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		cmat.albedo_color = Color(1.0, 0.88, 0.65)
		core.material_override = cmat
		holder.add_child(core)

		var corona := MeshInstance3D.new()
		corona.name = "Corona"
		var cs := SphereMesh.new()
		cs.radius = 1.9
		cs.height = 3.8
		cs.radial_segments = 24
		cs.rings = 12
		corona.mesh = cs
		var comat := ShaderMaterial.new()
		comat.shader = corona_shader
		corona.material_override = comat
		holder.add_child(corona)

		%StarsRoot.add_child(holder)
		_star_nodes.append(holder)

		var light := DirectionalLight3D.new()
		light.name = "StarLight_%d" % i
		light.shadow_enabled = false
		%LightsRoot.add_child(light)
		_star_lights.append(light)


func _rebuild_deposits_and_ruins() -> void:
	for child in %DepositsRoot.get_children():
		child.queue_free()
	for child in %RuinsRoot.get_children():
		child.queue_free()
	_deposit_nodes.clear()
	_ruin_nodes.clear()
	if _map == null:
		return
	for sid in _map.get_site_count():
		var dep: String = _map.get_deposit(sid)
		if not dep.is_empty():
			var node := BuildingModelsScript.create_deposit_marker(dep)
			node.transform = _surface_transform(_map.get_site_dir(sid))
			%DepositsRoot.add_child(node)
			_deposit_nodes[sid] = node
		if _map.has_ruin(sid):
			var rnode := BuildingModelsScript.create_ruin_marker(false)
			rnode.transform = _surface_transform(_map.get_site_dir(sid))
			rnode.set_meta("excavated", false)
			%RuinsRoot.add_child(rnode)
			_ruin_nodes[sid] = rnode


func _refresh_deposit_ruin_visibility() -> void:
	if _map == null:
		return
	var show_all := _settlements_cache.is_empty()
	for sid in _deposit_nodes:
		var vis: bool = (show_all or _map.is_visible(sid)) and not _building_sites.has(sid)
		(_deposit_nodes[sid] as Node3D).visible = vis
	for sid in _ruin_nodes:
		var vis: bool = show_all or _map.is_visible(sid)
		(_ruin_nodes[sid] as Node3D).visible = vis


func _rebuild_mask_texture() -> void:
	if _map == null:
		return
	var w := 256
	var h := 128
	var show_all := _settlements_cache.is_empty()
	var s_dirs: Array[Vector3] = []
	var s_rads: Array[float] = []
	var s_extra_vis: Array[float] = []
	for s in _settlements_cache:
		var sid := int(s.get("site", -1))
		if sid >= 0 and sid < _map.get_site_count():
			s_dirs.append(_map.get_site_dir(sid))
			s_rads.append(float(s.get("radius_deg", 30.0)))
			s_extra_vis.append(float(s.get("extra_vision_deg", 0.0)))

	var b_dirs: Array[Vector3] = []
	for sid in _building_sites:
		b_dirs.append(_map.get_site_dir(sid))

	for y in h:
		var lat := 90.0 - (float(y) + 0.5) / float(h) * 180.0
		for x in w:
			var lon := -180.0 + (float(x) + 0.5) / float(w) * 360.0
			var dir := PlanetMapScript.lat_lon_to_dir(lat, lon)
			var in_terr := 1.0 if show_all else 0.0
			var is_vis := 1.0 if show_all else 0.0
			var border := 0.0
			if not show_all:
				var min_signed_deg := 999.0
				var min_vis_deg := 999.0
				for i in s_dirs.size():
					var ang := rad_to_deg(acos(clampf(dir.dot(s_dirs[i]), -1.0, 1.0)))
					var diff := ang - s_rads[i]
					if diff < min_signed_deg:
						min_signed_deg = diff
					var vdiff := ang - (s_rads[i] + _visible_margin_cache + s_extra_vis[i])
					if vdiff < min_vis_deg:
						min_vis_deg = vdiff
				if min_signed_deg <= 0.0:
					in_terr = 1.0
				if min_vis_deg <= 0.0:
					is_vis = 1.0
				if absf(min_signed_deg) < 1.1:
					border = 1.0 - absf(min_signed_deg) / 1.1
				if _revealed_bands_cache > 0:
					var band := 0 if absf(lat) <= 30.0 else (1 if lat > 0.0 else 2)
					if band < _revealed_bands_cache:
						is_vis = 1.0
			var light := 0.0
			for bdir in b_dirs:
				var dot_b := dir.dot(bdir)
				if dot_b > 0.997:
					light = maxf(light, clampf((dot_b - 0.997) / 0.003, 0.0, 1.0))
			_mask_image.set_pixel(x, y, Color(in_terr, is_vis, border, light))
	_mask_tex.update(_mask_image)


func _rebuild_placement_markers() -> void:
	if _placement_markers != null:
		_placement_markers.queue_free()
		_placement_markers = null
	if _map == null or _placement_type.is_empty():
		return
	_placement_markers = Node3D.new()
	_placement_markers.name = "PlacementMarkers"
	%MarkersRoot.add_child(_placement_markers)

	var valid_dirs: Array[Vector3] = []
	var invalid_dirs: Array[Vector3] = []
	for sid in _map.get_site_count():
		if _placement_valid.has(sid):
			valid_dirs.append(_map.get_site_dir(sid))
		elif _map.is_in_territory(sid):
			invalid_dirs.append(_map.get_site_dir(sid))
	_add_hex_multimesh(_placement_markers, valid_dirs, Color(0.26, 0.96, 0.56, 0.58), 0.42)
	_add_hex_multimesh(_placement_markers, invalid_dirs, Color(0.95, 0.34, 0.30, 0.16), 0.30)


func _add_hex_multimesh(p_parent: Node3D, p_dirs: Array[Vector3], p_col: Color, p_radius: float) -> void:
	if p_dirs.is_empty():
		return
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	var cyl := CylinderMesh.new()
	cyl.top_radius = p_radius
	cyl.bottom_radius = p_radius
	cyl.height = 0.03
	cyl.radial_segments = 6
	mm.mesh = cyl
	mm.instance_count = p_dirs.size()
	for i in p_dirs.size():
		mm.set_instance_transform(i, _surface_transform(p_dirs[i], 0.04))
	var inst := MultiMeshInstance3D.new()
	inst.multimesh = mm
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = p_col
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	inst.material_override = mat
	p_parent.add_child(inst)


func _update_hover_visuals() -> void:
	if _map == null or _hovered_site < 0 or _hovered_site >= _map.get_site_count():
		_planet_mat.set_shader_parameter("hover_valid", 0)
		if _ghost_node != null:
			_ghost_node.visible = false
		return
	var dir: Vector3 = _map.get_site_dir(_hovered_site)
	_planet_mat.set_shader_parameter("hover_dir", dir)
	if not _placement_type.is_empty():
		var ok := _placement_valid.has(_hovered_site)
		_planet_mat.set_shader_parameter("hover_valid", 1 if ok else -1)
		if _ghost_node != null:
			_ghost_node.visible = ok
			if ok:
				_ghost_node.transform = _surface_transform(dir)
	else:
		_planet_mat.set_shader_parameter("hover_valid", 1)


func _update_building_animations() -> void:
	for bid in _building_nodes:
		var item: Dictionary = _building_items.get(bid, {})
		BuildingModelsScript.update(_building_nodes[bid], item, bid == _selected_building_id, _anim_time, _engine_firing)


func _update_highlights() -> void:
	var pulse := 1.0 + 0.14 * sin(_anim_time * 4.2)
	for node in _highlight_nodes:
		node.scale = Vector3(pulse, 1.0, pulse)


func _update_satellites() -> void:
	for i in _satellite_nodes.size():
		var sat := _satellite_nodes[i]
		var alt := PLANET_RADIUS + 2.2 + 0.25 * float(i % 3)
		var inc := deg_to_rad(25.0 + float(i * 19 % 55))
		var speed := 0.24 + 0.04 * float(i % 4)
		var ang := _anim_time * speed + float(i) * 1.1
		var local := Vector3(cos(ang) * alt, sin(ang) * alt * sin(inc), sin(ang) * alt * cos(inc))
		var rot := Basis(Vector3.UP, float(i) * 0.9)
		sat.position = rot * local
		sat.look_at(Vector3.ZERO, Vector3.UP)


func _update_camera(p_delta: float, p_immediate: bool) -> void:
	if not _dragging and not p_immediate:
		_target_yaw += _vel_yaw
		_target_pitch = clampf(_target_pitch + _vel_pitch, -1.42, 1.42)
		var damp := exp(-p_delta * 7.0)
		_vel_yaw *= damp
		_vel_pitch *= damp
	if p_immediate:
		_cam_yaw = _target_yaw
		_cam_pitch = _target_pitch
		_cam_dist = _target_dist
	else:
		var f := 1.0 - exp(-p_delta * 9.0)
		_cam_yaw = lerpf(_cam_yaw, _target_yaw, f)
		_cam_pitch = lerpf(_cam_pitch, _target_pitch, f)
		_cam_dist = lerpf(_cam_dist, _target_dist, f)

	var dir := Vector3(
		cos(_cam_pitch) * sin(_cam_yaw),
		sin(_cam_pitch),
		cos(_cam_pitch) * cos(_cam_yaw)
	)
	var cam_pos := dir * _cam_dist
	if _shake_amp > 0.001:
		cam_pos += Vector3(sin(_anim_time * 37.0), cos(_anim_time * 43.0), sin(_anim_time * 29.0)) * _shake_amp
	# Near-surface horizon tilt (DSP feel)
	var zoom_t := clampf((_cam_dist - MIN_CAM_DIST) / (DEFAULT_CAM_DIST - MIN_CAM_DIST), 0.0, 1.0)
	var look_target := dir * PLANET_RADIUS * (1.0 - zoom_t) * 0.32
	var cam := %Camera3D as Camera3D
	cam.position = cam_pos
	var up := Vector3.UP if absf(dir.y) < 0.98 else Vector3.FORWARD
	cam.look_at(look_target, up)


static func _surface_transform(p_dir: Vector3, p_lift: float = 0.0) -> Transform3D:
	var n := p_dir.normalized()
	var ref := Vector3.UP if absf(n.y) < 0.95 else Vector3.RIGHT
	var x := ref.cross(n).normalized()
	var z := x.cross(n).normalized()
	return Transform3D(Basis(x, n, z), n * (PLANET_RADIUS + p_lift))
