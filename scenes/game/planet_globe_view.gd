class_name PlanetGlobeView
extends Control
## Unified 3D interactive planetary management globe (Dyson Sphere Program style).
## Supports orbital-to-surface camera navigation, direct 3D zone & building picking,
## real-time 3-star illumination & sky rendering, GPU-mapped spherical surface overlays
## (natural/temperature/radiation/light/population/shelter_gap/food) with strict
## fog-of-war boundaries, and animated 3D geodesic migration/expedition caravans.

signal zone_selected(zone_id: int)
signal building_clicked(building_id: int)
signal overlay_mode_changed(mode: String)

const CelestialRendererScript = preload("res://scripts/rendering/celestial_view_renderer.gd")
const PlanetZoneManagerScript = preload("res://scripts/simulation/planet_zones.gd")
const PlanetSurfaceMeshesScript = preload("res://scripts/rendering/planet_surface_meshes.gd")

const PLANET_RADIUS := 10.0
const STAR_SKY_RADIUS := 180.0
const MIN_CAM_DISTANCE := 13.8
const DEFAULT_CAM_DISTANCE := 24.5
const MAX_CAM_DISTANCE := 46.0
const DRAG_THRESHOLD_PX := 6.0

const OVERLAY_MODES: Array[String] = [
	"natural", "temperature", "radiation", "light", "population", "shelter_gap", "food",
]

const OVERLAY_NAMES: Dictionary = {
	"natural": "自然地貌",
	"temperature": "表面温度",
	"radiation": "恒星辐射",
	"light": "实时光照",
	"population": "人口分布",
	"shelter_gap": "庇护缺口",
	"food": "食物平衡",
}

const TERRAIN_TINTS: Dictionary = {
	"平原": Color(0.24, 0.46, 0.30),
	"高原": Color(0.56, 0.45, 0.30),
	"山地": Color(0.42, 0.45, 0.52),
	"峡谷": Color(0.62, 0.36, 0.24),
	"盆地": Color(0.18, 0.48, 0.42),
	"丘陵": Color(0.36, 0.52, 0.28),
}

const PLANET_GLOBE_SHADER_CODE := """
shader_type spatial;
render_mode diffuse_burley, specular_schlick_ggx;

uniform sampler2D zone_color_tex : filter_nearest, repeat_disable;
uniform sampler2D zone_meta_tex : filter_nearest, repeat_disable;
uniform float overlay_blend = 0.0;
uniform ivec2 selected_cell = ivec2(-1, -1);
uniform ivec2 hovered_cell = ivec2(-1, -1);
uniform float grid_alpha = 0.30;

varying vec3 local_pos;

float hash3(vec3 p) {
	return fract(sin(dot(p, vec3(127.1, 311.7, 74.7))) * 43758.5453);
}

float noise3(vec3 p) {
	vec3 cell = floor(p);
	vec3 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(
		mix(mix(hash3(cell), hash3(cell + vec3(1.0, 0.0, 0.0)), f.x),
			mix(hash3(cell + vec3(0.0, 1.0, 0.0)), hash3(cell + vec3(1.0, 1.0, 0.0)), f.x), f.y),
		mix(mix(hash3(cell + vec3(0.0, 0.0, 1.0)), hash3(cell + vec3(1.0, 0.0, 1.0)), f.x),
			mix(hash3(cell + vec3(0.0, 1.0, 1.0)), hash3(cell + vec3(1.0, 1.0, 1.0)), f.x), f.y), f.z);
}

float fbm(vec3 p) {
	float value = 0.0;
	float amplitude = 0.5;
	for (int i = 0; i < 5; i++) {
		value += noise3(p) * amplitude;
		p = p * 2.07 + vec3(5.2, 1.3, 7.7);
		amplitude *= 0.5;
	}
	return value;
}

void vertex() {
	local_pos = VERTEX;
}

void fragment() {
	vec3 n = normalize(local_pos);
	float lat = asin(clamp(n.y, -1.0, 1.0));
	float lon = mod(atan(n.z, n.x), TAU);
	vec2 zone_uv = vec2(lon / TAU, (lat + PI * 0.5) / PI);
	vec2 cell_f = zone_uv * 12.0;
	ivec2 cell_i = clamp(ivec2(floor(cell_f)), ivec2(0), ivec2(11));
	vec2 cell_frac = fract(cell_f);
	vec2 sample_uv = (vec2(cell_i) + vec2(0.5)) / 12.0;

	vec4 overlay_sample = texture(zone_color_tex, sample_uv);
	vec4 meta = texture(zone_meta_tex, sample_uv);
	float vis_state = meta.r;     // 0.0 = unknown, 0.5 = memory, 1.0 = live visible
	float hazard_pulse = meta.b;  // 0..1 alert intensity
	float marker_type = meta.a;   // 0.25 candidate, 0.5 outpost, 0.75 settlement, 1.0 capital

	// Procedural planetary relief
	float continents = fbm(n * 3.1 + vec3(2.4, 7.1, 1.3));
	float detail = fbm(n * 11.5 + vec3(8.2, 0.7, 4.5));
	float land_mask = smoothstep(0.45, 0.55, continents + (detail - 0.5) * 0.16);
	float ridge = smoothstep(0.58, 0.80, continents + detail * 0.14);
	float polar = smoothstep(0.76, 0.94, abs(n.y) + (detail - 0.5) * 0.08);
	float clouds = smoothstep(0.66, 0.80, fbm(n * 6.4 + vec3(TIME * 0.008, 2.5, -TIME * 0.004)));

	vec3 deep_ocean = vec3(0.025, 0.11, 0.26);
	vec3 shallow_ocean = vec3(0.05, 0.27, 0.42);
	vec3 ocean_col = mix(deep_ocean, shallow_ocean, smoothstep(0.36, 0.48, continents));

	// Natural terrain modulated by known zone biome tint
	vec3 biome_tint = overlay_sample.rgb;
	vec3 natural_land = mix(biome_tint * 0.78, biome_tint * 1.25 + vec3(0.10), ridge);
	vec3 natural_surface = mix(ocean_col, natural_land, max(land_mask, 0.38));
	natural_surface = mix(natural_surface, vec3(0.78, 0.86, 0.94), polar * 0.45);
	natural_surface = mix(natural_surface, vec3(0.84, 0.90, 0.96), clouds * 0.24);

	// Unknown / memory / live appearance
	vec3 fog_shroud = mix(vec3(0.032, 0.048, 0.088), vec3(0.055, 0.082, 0.145), detail);
	fog_shroud = mix(fog_shroud, vec3(0.09, 0.13, 0.22), clouds * 0.35);

	vec3 base_albedo = natural_surface;
	vec3 base_emission = vec3(0.0);
	float roughness = mix(0.28, 0.86, land_mask);
	float specular = mix(0.68, 0.22, land_mask);

	if (vis_state < 0.25) {
		// Unexplored fog of war (strictly hides unknown terrain & live telemetry)
		base_albedo = fog_shroud;
		roughness = 0.92;
		specular = 0.08;
		base_emission = vec3(0.015, 0.026, 0.055);
	} else if (vis_state < 0.75) {
		// Historical terrain memory (desaturated, no live telemetry)
		float luma = dot(natural_surface, vec3(0.299, 0.587, 0.114));
		vec3 muted = mix(vec3(luma), natural_surface, 0.34) * 0.55 + vec3(0.03, 0.045, 0.075);
		base_albedo = muted;
		roughness = 0.88;
		specular = 0.12;
		base_emission = muted * 0.12;
	} else {
		// Live visible zone
		if (overlay_blend > 0.01) {
			vec3 heat_col = overlay_sample.rgb;
			float relief_shade = 0.80 + 0.35 * detail;
			base_albedo = mix(natural_surface, heat_col * relief_shade, overlay_blend * 0.84);
			// Self-emissive so heatmaps remain readable on the night hemisphere too
			base_emission = heat_col * overlay_blend * 0.42;
			roughness = mix(roughness, 0.72, overlay_blend);
		} else {
			base_emission = natural_surface * 0.09;
		}
	}

	// Candidate highlight during Day-0 capital selection
	if (marker_type > 0.15 && marker_type < 0.35) {
		float pulse = 0.55 + 0.45 * sin(TIME * 3.2);
		base_emission += vec3(0.18, 0.62, 0.85) * (0.28 + 0.22 * pulse);
	}

	// Hazard pulse tint on live endangered zones
	if (vis_state > 0.75 && hazard_pulse > 0.05) {
		float hp = 0.5 + 0.5 * sin(TIME * 4.5);
		base_emission += vec3(0.88, 0.16, 0.12) * hazard_pulse * (0.12 + 0.18 * hp);
	}

	// Crisp latitude/longitude tactical cell borders (cosine-compensated near poles)
	float cos_lat = max(0.22, cos(lat));
	float dx = min(cell_frac.x, 1.0 - cell_frac.x) * cos_lat;
	float dy = min(cell_frac.y, 1.0 - cell_frac.y);
	float edge_dist = min(dx, dy);

	float grid_line = 1.0 - smoothstep(0.008, 0.022, edge_dist);
	vec3 grid_col = (vis_state > 0.75) ? vec3(0.32, 0.74, 1.0) : vec3(0.18, 0.32, 0.54);
	base_albedo = mix(base_albedo, grid_col, grid_line * grid_alpha * 0.55);
	base_emission += grid_col * grid_line * grid_alpha * 0.38;

	// Hovered cell border
	if (cell_i == hovered_cell) {
		float h_border = 1.0 - smoothstep(0.024, 0.052, edge_dist);
		base_emission += vec3(0.65, 0.92, 1.0) * (0.14 + h_border * 0.85);
	}

	// Selected cell border (Dyson Sphere golden-cyan tactical frame)
	if (cell_i == selected_cell) {
		float s_pulse = 0.78 + 0.22 * sin(TIME * 4.0);
		float s_border = 1.0 - smoothstep(0.032, 0.068, edge_dist);
		vec3 sel_col = vec3(1.0, 0.88, 0.32);
		base_emission += sel_col * (0.10 + s_border * 1.35 * s_pulse);
	}

	// Subtle atmospheric Fresnel rim
	float rim = pow(1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0), 3.0);
	base_emission += vec3(0.14, 0.52, 0.98) * rim * 0.52;

	ALBEDO = base_albedo;
	ROUGHNESS = roughness;
	SPECULAR = specular;
	EMISSION = base_emission;
}
"""

const ATMOSPHERE_HALO_SHADER_CODE := """
shader_type spatial;
render_mode unshaded, cull_front, depth_draw_never, blend_add;
uniform vec4 atmo_color : source_color = vec4(0.18, 0.56, 1.0, 0.42);
void fragment() {
	float ndotv = abs(dot(NORMAL, VIEW));
	float rim = pow(clamp(1.0 - ndotv, 0.0, 1.0), 3.2);
	ALBEDO = atmo_color.rgb;
	EMISSION = atmo_color.rgb * 1.45;
	ALPHA = atmo_color.a * rim;
}
"""

var observed_zone_id: int = 0
var selected_zone_id: int = 0
var selected_building_id: int = -1
var view_mode: String = "natural"
var follow_planet_rotation: bool = true
var allow_unknown_selection: bool = true
var show_overlay_legend: bool = true

var local_up := Vector3.UP
var local_east := Vector3.RIGHT
var local_north := Vector3.FORWARD

# Camera state (spherical coordinates in planet-local frame when follow_planet_rotation is true)
var _cam_yaw: float = 0.5
var _cam_pitch: float = 0.38
var _cam_distance: float = DEFAULT_CAM_DISTANCE
var _target_yaw: float = 0.5
var _target_pitch: float = 0.38
var _target_distance: float = DEFAULT_CAM_DISTANCE
var _has_initial_focus: bool = false

# Pointer interaction state
var _pointer_down: bool = false
var _pointer_button: int = 0
var _pointer_down_pos := Vector2.ZERO
var _last_pointer_pos := Vector2.ZERO
var _did_drag: bool = false
var _last_click_msec: int = 0
var _last_click_zone_id: int = -1
var _hovered_zone_id: int = -1
var _hovered_building_id: int = -1

# Cached simulation / rendering state
var _zones_summary: Array = []
var _summary_by_id: Dictionary = {}
var _candidate_zone_ids: Array[int] = []
var _body_observations: Dictionary = {}
var _source_snapshot: Array = []
var _star_lights: Array[DirectionalLight3D] = []

var _planet_material: ShaderMaterial
var _zone_color_image: Image
var _zone_color_tex: ImageTexture
var _zone_meta_image: Image
var _zone_meta_tex: ImageTexture

var _building_nodes: Dictionary = {}        # building_id -> Node3D
var _building_local_pos: Dictionary = {}    # building_id -> Vector3 (planet local space)
var _settlement_nodes: Dictionary = {}      # zone_id -> Node3D
var _caravan_nodes: Dictionary = {}         # op_id -> Node3D
var _ruin_nodes: Dictionary = {}            # zone_id -> Node3D
var _satellite_nodes: Array[Node3D] = []
var _orbit_track_mesh: MeshInstance3D
var _route_mesh_instance: MeshInstance3D
var _last_building_signature: String = ""
var _last_settlement_signature: String = ""
var _last_ruin_signature: String = ""
var _last_satellite_count: int = -1
var _cached_phenomenon: Dictionary = {}
var _cached_astrodynamics: Dictionary = {}
var _refresh_elapsed: float = 0.0
var _anim_time: float = 0.0
var _value_range_cache := Vector2(0.0, 1.0)
var _projected_badges: Array[Dictionary] = []


func _ready() -> void:
	clip_contents = true
	mouse_filter = Control.MOUSE_FILTER_STOP
	gui_input.connect(_on_gui_input)
	mouse_exited.connect(_on_mouse_exited)
	%ScreenOverlay.draw.connect(_draw_screen_overlay)

	_setup_environment()
	_setup_starfield()
	_setup_planet_meshes()
	_setup_star_lights()
	%CelestialRenderer.configure({
		"position_scale": STAR_SKY_RADIUS,
		"fixed_radius": 4.2,
		"include_planet": false,
		"planet_grid": false,
		"stellar_lights": false,
	})
	%CelestialRenderer.set_coordinate_frame(CelestialRendererScript.FRAME_WORLD)
	%CelestialRenderer.set_horizon_mask(false)

	if GameState.game_started:
		set_observed_zone(GameState.observed_zone_id)
		focus_on_zone(GameState.observed_zone_id, true)
		refresh_from_state(GameState.get_state())


func _process(p_delta: float) -> void:
	_anim_time += p_delta
	_handle_keyboard_camera(p_delta)
	_update_camera_transform(p_delta)
	_animate_surface_props(p_delta)

	if GameState.game_started:
		_refresh_elapsed += p_delta
		if _refresh_elapsed >= 0.08:
			_refresh_elapsed = 0.0
			refresh_from_state(GameState.get_state())
		else:
			_update_planet_rotation_only()
			_update_operations_visuals()
			_update_projected_badges()
			%ScreenOverlay.queue_redraw()


func set_observed_zone(p_zone_id: int) -> bool:
	if p_zone_id < 0 or GameState.planet_zones == null or p_zone_id >= GameState.planet_zones.zones.size():
		return false
	if GameState.planet_zones.get_zone(p_zone_id) == null:
		return false
	if observed_zone_id != p_zone_id:
		selected_building_id = -1
	observed_zone_id = p_zone_id
	selected_zone_id = p_zone_id
	_update_local_frame()
	_update_shader_selection()
	_last_building_signature = "__zone_changed__"
	if not _has_initial_focus:
		focus_on_zone(p_zone_id, true)
	return true


func set_selected_zone(p_zone_id: int) -> void:
	if p_zone_id < 0:
		selected_zone_id = -1
		_update_shader_selection()
		return
	if selected_zone_id != p_zone_id:
		selected_building_id = -1
	selected_zone_id = p_zone_id
	if GameState.planet_zones != null and GameState.planet_zones.get_zone(p_zone_id) != null:
		observed_zone_id = p_zone_id
		_update_local_frame()
	_update_shader_selection()
	_last_building_signature = "__selection_changed__"


func set_selected_building(p_building_id: int) -> void:
	if selected_building_id == p_building_id:
		return
	selected_building_id = p_building_id
	_last_building_signature = "__bldg_selection_changed__"
	_sync_building_visuals()


func set_view_mode(p_mode: String) -> void:
	if p_mode not in OVERLAY_MODES:
		return
	if view_mode == p_mode:
		return
	view_mode = p_mode
	_update_planet_overlay_textures()
	overlay_mode_changed.emit(view_mode)
	%ScreenOverlay.queue_redraw()


func cycle_view_mode() -> String:
	var next_index := (OVERLAY_MODES.find(view_mode) + 1) % OVERLAY_MODES.size()
	set_view_mode(OVERLAY_MODES[next_index])
	return view_mode


func set_data(p_zones_summary: Array) -> void:
	_zones_summary = p_zones_summary
	_summary_by_id.clear()
	for entry in _zones_summary:
		var z: Dictionary = entry
		_summary_by_id[int(z.get("id", -1))] = z
	_update_planet_overlay_textures()
	%ScreenOverlay.queue_redraw()


func set_candidate_zones(p_zone_ids: Array) -> void:
	_candidate_zone_ids.clear()
	for z_id in p_zone_ids:
		_candidate_zone_ids.append(int(z_id))
	_update_planet_overlay_textures()


func set_follow_planet_rotation(p_follow: bool) -> void:
	if follow_planet_rotation == p_follow:
		return
	var rot_rad := deg_to_rad(GameState.planet_zones.rotation_angle) if GameState.planet_zones != null else 0.0
	if p_follow:
		# Converting from world yaw to planet-local yaw
		_cam_yaw -= rot_rad
		_target_yaw -= rot_rad
	else:
		# Converting from planet-local yaw to world yaw
		_cam_yaw += rot_rad
		_target_yaw += rot_rad
	follow_planet_rotation = p_follow


func reset_camera_zoom() -> void:
	_target_distance = DEFAULT_CAM_DISTANCE
	if selected_zone_id >= 0:
		focus_on_zone(selected_zone_id, false)


func focus_on_zone(p_zone_id: int, p_immediate: bool = false, p_target_distance: float = -1.0) -> void:
	if GameState.planet_zones == null:
		return
	var zone = GameState.planet_zones.get_zone(p_zone_id)
	if zone == null:
		return
	_has_initial_focus = true
	var lon_rad := deg_to_rad(float(zone.lon_center))
	var lat_rad := deg_to_rad(float(zone.lat_center))
	var desired_yaw := lon_rad
	if not follow_planet_rotation:
		desired_yaw += deg_to_rad(GameState.planet_zones.rotation_angle)
	# Shortest angular wrap relative to current _cam_yaw
	var delta_yaw := wrapf(desired_yaw - _cam_yaw, -PI, PI)
	_target_yaw = _cam_yaw + delta_yaw
	_target_pitch = clampf(lat_rad, -1.25, 1.25)
	if p_target_distance > 0.0:
		_target_distance = clampf(p_target_distance, MIN_CAM_DISTANCE, MAX_CAM_DISTANCE)
	if p_immediate:
		_cam_yaw = _target_yaw
		_cam_pitch = _target_pitch
		_cam_distance = _target_distance
		_update_camera_transform(1.0)


func refresh_from_state(p_state: Dictionary) -> void:
	if GameState.planet_zones == null:
		return
	_cached_phenomenon = p_state.get("celestial_phenomena", {})
	_cached_astrodynamics = p_state.get("astrodynamics", {})
	_update_planet_rotation_only()
	_update_local_frame()
	_update_stars_and_lights(p_state)
	set_data(GameState.get_public_zone_summaries())
	_sync_building_visuals()
	_sync_settlement_beacons()
	_sync_ruin_visuals()
	_sync_satellite_visuals()
	_update_operations_visuals()
	_update_projected_badges()
	%ScreenOverlay.queue_redraw()


func get_body_altitude_azimuth(p_source_index: int) -> Dictionary:
	return (_body_observations.get(p_source_index, {}) as Dictionary).duplicate()


func get_render_source_snapshot() -> Array:
	return _source_snapshot.duplicate(true)


func get_building_visual_ids() -> Array[int]:
	var result: Array[int] = []
	for b_id in _building_nodes:
		var node: Node3D = _building_nodes[b_id]
		if is_instance_valid(node) and not node.is_queued_for_deletion():
			result.append(int(b_id))
	return result


func get_zone_building_visual_ids(p_zone_id: int) -> Array[int]:
	var result: Array[int] = []
	if GameState.entities == null:
		return result
	for building in GameState.entities.get_buildings_in_zone(p_zone_id):
		if _building_nodes.has(int(building.id)):
			result.append(int(building.id))
	return result


func get_active_caravan_ids() -> Array[String]:
	var result: Array[String] = []
	for op_id in _caravan_nodes:
		if is_instance_valid(_caravan_nodes[op_id]):
			result.append(str(op_id))
	return result


func get_visible_ruin_visual_zone_ids() -> Array[int]:
	var result: Array[int] = []
	for z_id in _ruin_nodes:
		if is_instance_valid(_ruin_nodes[z_id]):
			result.append(int(z_id))
	return result


func get_orbiting_satellite_visual_count() -> int:
	var count := 0
	for node in _satellite_nodes:
		if is_instance_valid(node):
			count += 1
	return count


func get_camera_state() -> Dictionary:
	return {
		"yaw": _cam_yaw,
		"pitch": _cam_pitch,
		"distance": _cam_distance,
		"follow_rotation": follow_planet_rotation,
	}


func pick_zone_from_screen_point(p_screen_pos: Vector2) -> int:
	var hit := _raycast_planet_local(p_screen_pos)
	if not hit.get("hit", false):
		return -1
	return _local_point_to_zone_id(hit["local_point"] as Vector3)


func pick_building_from_screen_point(p_screen_pos: Vector2) -> int:
	var ray := _get_viewport_ray(p_screen_pos)
	if ray.is_empty():
		return -1
	var ray_origin: Vector3 = ray["origin"]
	var ray_dir: Vector3 = ray["direction"]
	var planet_xform: Transform3D = %PlanetRoot.global_transform
	var best_id := -1
	var best_t := INF
	var hit_radius := 0.34 if _cam_distance < 22.0 else 0.46

	for b_id in _building_local_pos:
		var local_p: Vector3 = _building_local_pos[b_id]
		var world_p: Vector3 = planet_xform * local_p
		# Only pick buildings on the camera-facing hemisphere
		var normal_world: Vector3 = world_p.normalized()
		if normal_world.dot((ray_origin - world_p).normalized()) < 0.05:
			continue
		var t := _ray_sphere_intersect(ray_origin, ray_dir, world_p, hit_radius)
		if t > 0.0 and t < best_t:
			best_t = t
			best_id = int(b_id)
	return best_id


# ── Setup Helpers ─────────────────────────────────────────────────────────────

func _setup_environment() -> void:
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.002, 0.004, 0.012, 1.0)
	env.background_energy_multiplier = 0.5
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.09, 0.13, 0.22, 1.0)
	env.ambient_light_energy = 0.42
	env.reflected_light_source = Environment.REFLECTION_SOURCE_DISABLED
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	env.glow_enabled = true
	env.glow_intensity = 0.85
	env.glow_strength = 1.15
	env.glow_bloom = 0.14
	%WorldEnvironment.environment = env
	%SubViewport.msaa_3d = Viewport.MSAA_4X


func _setup_starfield() -> void:
	var particles := GPUParticles3D.new()
	particles.name = "DeepStarField"
	particles.amount = 900
	particles.lifetime = 60.0
	particles.preprocess = 60.0
	particles.randomness = 1.0
	particles.visibility_aabb = AABB(Vector3(-420, -420, -420), Vector3(840, 840, 840))
	var proc := ParticleProcessMaterial.new()
	proc.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE_SURFACE
	proc.emission_sphere_radius = 280.0
	proc.gravity = Vector3.ZERO
	proc.scale_min = 0.4
	proc.scale_max = 1.8
	var grad := Gradient.new()
	grad.colors = PackedColorArray([
		Color(0.55, 0.72, 1.0, 0.72),
		Color(0.94, 0.97, 1.0, 0.96),
		Color(1.0, 0.78, 0.48, 0.80),
	])
	grad.offsets = PackedFloat32Array([0.0, 0.58, 1.0])
	var ramp := GradientTexture1D.new()
	ramp.gradient = grad
	proc.color_initial_ramp = ramp
	particles.process_material = proc
	var quad := QuadMesh.new()
	quad.size = Vector2(0.85, 0.85)
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	mat.albedo_color = Color.WHITE
	mat.vertex_color_use_as_albedo = true
	mat.vertex_color_is_srgb = true
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	quad.material = mat
	particles.draw_pass_1 = quad
	%World3D.add_child(particles)


func _setup_planet_meshes() -> void:
	var sphere := SphereMesh.new()
	sphere.radius = PLANET_RADIUS
	sphere.height = PLANET_RADIUS * 2.0
	sphere.radial_segments = 96
	sphere.rings = 48
	%PlanetMesh.mesh = sphere

	_zone_color_image = Image.create(
		PlanetZoneManagerScript.LONGITUDE_DIVISIONS,
		PlanetZoneManagerScript.LATITUDE_DIVISIONS,
		false,
		Image.FORMAT_RGBA8
	)
	_zone_color_image.fill(Color(0.24, 0.46, 0.30, 1.0))
	_zone_color_tex = ImageTexture.create_from_image(_zone_color_image)

	_zone_meta_image = Image.create(
		PlanetZoneManagerScript.LONGITUDE_DIVISIONS,
		PlanetZoneManagerScript.LATITUDE_DIVISIONS,
		false,
		Image.FORMAT_RGBA8
	)
	_zone_meta_image.fill(Color(0.0, 0.0, 0.0, 0.0))
	_zone_meta_tex = ImageTexture.create_from_image(_zone_meta_image)

	var shader := Shader.new()
	shader.code = PLANET_GLOBE_SHADER_CODE
	_planet_material = ShaderMaterial.new()
	_planet_material.shader = shader
	_planet_material.set_shader_parameter("zone_color_tex", _zone_color_tex)
	_planet_material.set_shader_parameter("zone_meta_tex", _zone_meta_tex)
	_planet_material.set_shader_parameter("overlay_blend", 0.0)
	_planet_material.set_shader_parameter("selected_cell", Vector2i(-1, -1))
	_planet_material.set_shader_parameter("hovered_cell", Vector2i(-1, -1))
	%PlanetMesh.material_override = _planet_material

	# Outer atmospheric Fresnel halo
	var atmo_sphere := SphereMesh.new()
	atmo_sphere.radius = PLANET_RADIUS * 1.055
	atmo_sphere.height = PLANET_RADIUS * 2.11
	atmo_sphere.radial_segments = 64
	atmo_sphere.rings = 32
	%AtmosphereMesh.mesh = atmo_sphere
	var atmo_shader := Shader.new()
	atmo_shader.code = ATMOSPHERE_HALO_SHADER_CODE
	var atmo_mat := ShaderMaterial.new()
	atmo_mat.shader = atmo_shader
	%AtmosphereMesh.material_override = atmo_mat

	# Geodesic route line container
	_route_mesh_instance = MeshInstance3D.new()
	_route_mesh_instance.name = "OperationRoutes"
	%OperationsRoot3D.add_child(_route_mesh_instance)

	_orbit_track_mesh = MeshInstance3D.new()
	_orbit_track_mesh.name = "SatelliteOrbitTracks"
	%OrbitalRoot3D.add_child(_orbit_track_mesh)


func _setup_star_lights() -> void:
	_star_lights.clear()
	for i in range(3):
		var light := DirectionalLight3D.new()
		light.name = "StarLight%d" % i
		light.light_energy = 1.2
		light.shadow_enabled = false
		%StarLights.add_child(light)
		_star_lights.append(light)


# ── Planet Rotation, Stars & Lighting ─────────────────────────────────────────

func _update_planet_rotation_only() -> void:
	if GameState.planet_zones == null:
		return
	# Exact match with PlanetZoneManager._get_zone_normal(zone):
	# lon_world = lon_center + rotation_angle  <=>  Y-rotation = -deg_to_rad(rotation_angle)
	%PlanetRoot.rotation.y = -deg_to_rad(float(GameState.planet_zones.rotation_angle))


func _update_local_frame() -> void:
	if GameState.planet_zones == null:
		return
	var zone = GameState.planet_zones.get_zone(observed_zone_id)
	if zone == null:
		return
	local_up = GameState.planet_zones.get_zone_normal(observed_zone_id).normalized()
	if local_up.is_zero_approx():
		local_up = Vector3.UP
	var longitude := deg_to_rad(float(zone.lon_center) + float(GameState.planet_zones.rotation_angle))
	local_east = Vector3(-sin(longitude), 0.0, cos(longitude)).normalized()
	local_north = local_east.cross(local_up).normalized()


func _update_stars_and_lights(p_state: Dictionary) -> void:
	var stars: Array = p_state.get("environment", {}).get("stars", [])
	var planet_position := _find_planet_position(stars)
	var render_bodies: Array = []
	_body_observations.clear()
	_source_snapshot.clear()

	var light_index := 0
	for source_index in range(stars.size()):
		var star: Dictionary = stars[source_index]
		if star.get("is_planet", false):
			continue
		var relative: Vector3 = CelestialRendererScript.to_vector3(star.get("position", {})) - planet_position
		var distance: float = relative.length()
		if distance <= 0.000001:
			continue
		var world_dir: Vector3 = relative / distance
		var altitude := asin(clampf(world_dir.dot(local_up), -1.0, 1.0))
		var azimuth := fposmod(atan2(world_dir.dot(local_east), world_dir.dot(local_north)), TAU)
		var angular_radius := atan(float(star.get("radius", 1.0)) / distance)
		var render_radius := clampf(tan(angular_radius) * STAR_SKY_RADIUS, 2.2, 16.0)

		var body := star.duplicate(true)
		body["source_index"] = source_index
		body["position"] = world_dir
		body["render_radius"] = render_radius
		render_bodies.append(body)

		_source_snapshot.append({
			"source_index": source_index,
			"position": star.get("position", {}),
			"color": star.get("color", Color.WHITE),
			"collision_state": p_state.get("game_over", false),
		})
		_body_observations[source_index] = {
			"altitude": altitude,
			"azimuth": azimuth,
			"altitude_degrees": rad_to_deg(altitude),
			"azimuth_degrees": rad_to_deg(azimuth),
			"above_horizon": altitude > 0.0,
			"distance": distance,
			"angular_radius": angular_radius,
		}

		if light_index < _star_lights.size():
			var light := _star_lights[light_index]
			var star_color := CelestialRendererScript.to_color(star.get("color", Color.WHITE))
			var mass := float(star.get("mass", 1000.0))
			var flux := mass * 10.0 / (distance * distance + 100.0)
			light.light_color = star_color.lerp(Color.WHITE, 0.25)
			light.light_energy = clampf(flux * 1.15, 0.12, 2.4)
			var up_hint := Vector3.UP if absf(world_dir.y) < 0.96 else Vector3.RIGHT
			light.look_at_from_position(world_dir * 30.0, Vector3.ZERO, up_hint)
			light.visible = true
			light_index += 1

	for remaining in range(light_index, _star_lights.size()):
		_star_lights[remaining].visible = false

	if %CelestialRenderer.get_body_nodes().size() != render_bodies.size():
		%CelestialRenderer.rebuild_bodies(render_bodies)
	else:
		%CelestialRenderer.update_bodies(render_bodies)


# ── GPU Surface Overlays & Fog of War ─────────────────────────────────────────

func _update_planet_overlay_textures() -> void:
	if _planet_material == null or _zone_color_image == null or _zone_meta_image == null:
		return
	_value_range_cache = _compute_value_range()
	var vmin := _value_range_cache.x
	var vmax := _value_range_cache.y
	var capital_id := int(GameState.settlement_system.capital_zone_id) if GameState.settlement_system != null else -1

	_zone_color_image.fill(Color(0.24, 0.46, 0.30, 1.0))
	_zone_meta_image.fill(Color(0.0, 0.0, 0.0, 0.0))

	for entry in _zones_summary:
		var z: Dictionary = entry
		var zone_id := int(z.get("id", -1))
		var lat_i := clampi(int(z.get("lat_i", 0)), 0, PlanetZoneManagerScript.LATITUDE_DIVISIONS - 1)
		var lon_i := clampi(int(z.get("lon_i", 0)), 0, PlanetZoneManagerScript.LONGITUDE_DIVISIONS - 1)
		var known := bool(z.get("known", false))
		var terrain_known := bool(z.get("terrain_known", false))
		var terrain := str(z.get("terrain", "平原"))

		var vis_state := 0.0
		if known:
			vis_state = 1.0
		elif terrain_known:
			vis_state = 0.5

		var color: Color = TERRAIN_TINTS.get(terrain, Color(0.24, 0.46, 0.30))
		if known and view_mode != "natural":
			var val := _zone_metric_value(z)
			var ratio := clampf((val - vmin) / maxf(vmax - vmin, 0.0001), 0.0, 1.0)
			if view_mode == "food":
				ratio = clampf(val / 20.0 + 0.5, 0.0, 1.0)
			color = _heat_color(ratio)

		var hazard := 0.0
		if known:
			var temp := float(z.get("temp", 20.0))
			var rad := float(z.get("rad", 0.0))
			var gap := float(z.get("shelter_gap", 0.0))
			if temp > 65.0 or temp < -50.0 or rad > 3.5 or gap > 0.0:
				hazard = clampf(maxf(
					maxf((temp - 65.0) / 45.0, (-50.0 - temp) / 50.0),
					maxf((rad - 3.5) / 5.0, gap / 40.0)
				), 0.2, 1.0)

		var marker := 0.0
		if zone_id in _candidate_zone_ids:
			marker = 0.25
		elif zone_id == capital_id:
			marker = 1.0
		elif GameState.settlement_system != null and GameState.settlement_system.get_population(zone_id) > 0:
			var st := str(GameState.settlement_system.get_settlement(zone_id).get("type", "outpost"))
			marker = 0.75 if st == "settlement" else 0.50

		_zone_color_image.set_pixel(lon_i, lat_i, Color(color.r, color.g, color.b, 1.0))
		_zone_meta_image.set_pixel(lon_i, lat_i, Color(vis_state, 0.0, hazard, marker))

	_zone_color_tex.update(_zone_color_image)
	_zone_meta_tex.update(_zone_meta_image)
	_planet_material.set_shader_parameter("overlay_blend", 0.0 if view_mode == "natural" else 0.92)
	_update_shader_selection()


func _update_shader_selection() -> void:
	if _planet_material == null:
		return
	_planet_material.set_shader_parameter("selected_cell", _zone_id_to_cell(selected_zone_id))
	_planet_material.set_shader_parameter("hovered_cell", _zone_id_to_cell(_hovered_zone_id))


# ── 3D Buildings, Settlements & Geodesic Migration Caravans ───────────────────

func _sync_building_visuals() -> void:
	if GameState.entities == null or GameState.planet_zones == null:
		return
	var visible_buildings: Array = []
	var signature_parts: Array[String] = []
	for zone_id in range(GameState.planet_zones.zones.size()):
		var live_visible := _is_zone_live_visible(zone_id)
		if not live_visible:
			continue
		var zone_buildings: Array = GameState.entities.get_buildings_in_zone(zone_id)
		for idx in range(zone_buildings.size()):
			var b = zone_buildings[idx]
			visible_buildings.append({"building": b, "zone_id": zone_id, "slot": idx, "total": zone_buildings.size()})
			var prog_bucket := int(floor(float(b.build_progress) / maxf(float(b.build_time), 0.001) * 16.0)) if b.under_construction else 16
			signature_parts.append("%d:%d:%s:%s:%d:%d:%d:%d" % [
				b.id, zone_id, b.under_construction, b.destroyed, b.assigned_workers,
				prog_bucket, int(float(b.last_run_ratio) * 10.0), 1 if b.id == selected_building_id else 0,
			])
	var signature := "sel:%d|%s" % [selected_building_id, ",".join(signature_parts)]
	if signature == _last_building_signature:
		return
	_last_building_signature = signature

	var active_ids: Dictionary = {}
	_building_local_pos.clear()
	for entry in visible_buildings:
		var b = entry["building"]
		var b_id := int(b.id)
		active_ids[b_id] = true
		var node: Node3D = _building_nodes.get(b_id)
		if node == null or not is_instance_valid(node):
			node = PlanetSurfaceMeshesScript.create_building_node(b)
			%BuildingRoot3D.add_child(node)
			_building_nodes[b_id] = node
		PlanetSurfaceMeshesScript.update_building_node(node, b, b_id == selected_building_id)
		var xform := _building_slot_transform(int(entry["zone_id"]), int(entry["slot"]), int(entry["total"]))
		node.transform = xform
		_building_local_pos[b_id] = xform.origin

	for stale_id in _building_nodes.keys():
		if not active_ids.has(stale_id):
			var stale_node: Node3D = _building_nodes[stale_id]
			if is_instance_valid(stale_node):
				stale_node.queue_free()
			_building_nodes.erase(stale_id)


func _sync_settlement_beacons() -> void:
	if GameState.settlement_system == null or GameState.planet_zones == null:
		return
	var desired: Dictionary = {}
	var capital_id := int(GameState.settlement_system.capital_zone_id)
	if capital_id >= 0:
		desired[capital_id] = "capital"
	for zone_key in GameState.settlement_system.settlements:
		var z_id := int(zone_key)
		if z_id == capital_id:
			continue
		if GameState.settlement_system.get_population(z_id) > 0:
			var st := str(GameState.settlement_system.get_settlement(z_id).get("type", "outpost"))
			desired[z_id] = "settlement" if st == "settlement" else "outpost"

	var sig_parts: Array[String] = []
	for z_id in desired:
		sig_parts.append("%d:%s" % [z_id, desired[z_id]])
	sig_parts.sort()
	var sig := ",".join(sig_parts)
	if sig == _last_settlement_signature:
		return
	_last_settlement_signature = sig

	for stale_id in _settlement_nodes.keys():
		if is_instance_valid(_settlement_nodes[stale_id]):
			_settlement_nodes[stale_id].queue_free()
	_settlement_nodes.clear()

	for z_id in desired:
		var beacon := PlanetSurfaceMeshesScript.create_settlement_beacon(str(desired[z_id]))
		var dir := _zone_center_local_dir(int(z_id))
		beacon.transform = _surface_transform_from_dir(dir, PLANET_RADIUS + 0.01)
		%SettlementRoot3D.add_child(beacon)
		_settlement_nodes[int(z_id)] = beacon


func _update_operations_visuals() -> void:
	if GameState.region_movement_system == null or GameState.planet_zones == null:
		return
	var active_ops: Dictionary = {}
	var immediate := ImmediateMesh.new()
	var route_mat := StandardMaterial3D.new()
	route_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	route_mat.vertex_color_use_as_albedo = true
	route_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	var has_lines := false

	for op_id_value in GameState.region_movement_system.operations:
		var op_id := str(op_id_value)
		var op: Dictionary = GameState.region_movement_system.operations[op_id]
		var status := int(op.get("status", -1))
		if status not in [
			GameState.region_movement_system.OperationStatus.TRAVELLING,
			GameState.region_movement_system.OperationStatus.RETURNING,
			GameState.region_movement_system.OperationStatus.PAUSED,
			GameState.region_movement_system.OperationStatus.STRANDED,
		]:
			continue
		var route: Array = op.get("route", [])
		if route.is_empty():
			continue
		active_ops[op_id] = op
		var op_type := str(op.get("type", "migration"))
		var base_color := PlanetSurfaceMeshesScript.get_operation_color(op_type)
		if status == GameState.region_movement_system.OperationStatus.STRANDED:
			base_color = Color(1.0, 0.28, 0.28)
		elif status == GameState.region_movement_system.OperationStatus.PAUSED:
			base_color = base_color.darkened(0.35)

		# Draw elevated geodesic arcs along every segment of the route
		if route.size() >= 2:
			if not has_lines:
				immediate.surface_begin(Mesh.PRIMITIVE_LINES, route_mat)
				has_lines = true
			var route_index := int(op.get("route_index", 0))
			var returning: bool = status == GameState.region_movement_system.OperationStatus.RETURNING
			for seg in range(route.size() - 1):
				var d0 := _zone_center_local_dir(int(route[seg]))
				var d1 := _zone_center_local_dir(int(route[seg + 1]))
				var is_past := (seg < route_index) if not returning else (seg >= route_index)
				var alpha := 0.28 if is_past else 0.92
				var col := Color(base_color.r, base_color.g, base_color.b, alpha)
				var steps := 10
				for s in range(steps):
					var t0 := float(s) / float(steps)
					var t1 := float(s + 1) / float(steps)
					var p0 := _geodesic_point(d0, d1, t0, 0.16, 0.22)
					var p1 := _geodesic_point(d0, d1, t1, 0.16, 0.22)
					immediate.surface_set_color(col)
					immediate.surface_add_vertex(p0)
					immediate.surface_set_color(col)
					immediate.surface_add_vertex(p1)

		# Smoothly interpolated 3D caravan position along current segment
		var caravan: Node3D = _caravan_nodes.get(op_id)
		if caravan == null or not is_instance_valid(caravan):
			caravan = PlanetSurfaceMeshesScript.create_caravan_node(op_type, int(op.get("population_count", 5)))
			caravan.name = "Caravan_%s" % op_id.replace(":", "_")
			%OperationsRoot3D.add_child(caravan)
			_caravan_nodes[op_id] = caravan

		var interp := _compute_operation_local_pose(op)
		var pos_dir: Vector3 = interp["dir"]
		var forward_dir: Vector3 = interp["forward"]
		var bob := 0.03 * sin(_anim_time * 4.2 + float(op_id.hash() % 17))
		caravan.transform = _surface_transform_from_dir(pos_dir, PLANET_RADIUS + 0.14 + bob, forward_dir)

	if has_lines:
		immediate.surface_end()
		_route_mesh_instance.mesh = immediate
	else:
		_route_mesh_instance.mesh = null

	for stale_op in _caravan_nodes.keys():
		if not active_ops.has(stale_op):
			var node: Node3D = _caravan_nodes[stale_op]
			if is_instance_valid(node):
				node.queue_free()
			_caravan_nodes.erase(stale_op)


func _compute_operation_local_pose(p_op: Dictionary) -> Dictionary:
	var route: Array = p_op.get("route", [])
	if route.is_empty():
		return {"dir": Vector3.UP, "forward": Vector3.FORWARD}
	var route_index := clampi(int(p_op.get("route_index", 0)), 0, route.size() - 1)
	var status := int(p_op.get("status", 0))
	var returning: bool = status == GameState.region_movement_system.OperationStatus.RETURNING
	var next_index := maxi(0, route_index - 1) if returning else mini(route.size() - 1, route_index + 1)
	var from_dir := _zone_center_local_dir(int(route[route_index]))
	var to_dir := _zone_center_local_dir(int(route[next_index]))
	var seg_days := float(p_op.get("segment_progress_days", 0.0))
	var t := clampf(seg_days / maxf(GameState.region_movement_system.WALK_DAYS_PER_SEGMENT, 0.01), 0.0, 1.0)
	if route_index == next_index:
		return {"dir": from_dir, "forward": Vector3.UP.cross(from_dir).normalized()}
	var current_dir := _slerp_dir(from_dir, to_dir, t)
	var ahead_dir := _slerp_dir(from_dir, to_dir, minf(1.0, t + 0.06))
	var forward := (ahead_dir - current_dir).normalized()
	return {"dir": current_dir, "forward": forward}


func _animate_surface_props(p_delta: float) -> void:
	var thrust_firing := float(_cached_astrodynamics.get("thrust_accel", 0.0)) > 0.00001
	for b_id in _building_nodes:
		var node: Node3D = _building_nodes[b_id]
		if not is_instance_valid(node):
			continue
		var rotor: Node3D = node.get_node_or_null("Body/WindRotor")
		if rotor != null:
			rotor.rotation.z += p_delta * 2.8
		var plume: Node3D = node.get_node_or_null("Body/ThrustPlume")
		if plume != null:
			var b = GameState.entities.get_building(int(b_id)) if GameState.entities != null else null
			var active_now: bool = thrust_firing and b != null and not b.destroyed and not b.under_construction and float(b.last_run_ratio) > 0.05
			plume.visible = active_now
			if active_now:
				var pulse := 0.90 + 0.16 * sin(_anim_time * 18.0 + float(int(b_id) * 3))
				plume.scale = Vector3(1.0, pulse, 1.0)

	for ruin_node in _ruin_nodes.values():
		if not is_instance_valid(ruin_node):
			continue
		var crystal: Node3D = ruin_node.get_node_or_null("RuinCrystal")
		if crystal != null:
			crystal.rotation.y += p_delta * 1.6
			crystal.position.y = 0.34 + 0.035 * sin(_anim_time * 2.6)

	var orbits: Array = _cached_astrodynamics.get("satellite_orbits", [])
	for idx in range(_satellite_nodes.size()):
		var sat_node := _satellite_nodes[idx]
		if not is_instance_valid(sat_node):
			continue
		var inc_deg := 32.0 + float((idx * 37) % 52)
		var raan_deg := float((idx * 67) % 360)
		var alt_ratio := 1.25 + 0.05 * float(idx % 4)
		var speed_rad := 1.25 - 0.07 * float(idx % 3)
		var phase0 := float(idx) * 1.15
		if idx < orbits.size() and orbits[idx] is Dictionary:
			var meta: Dictionary = orbits[idx]
			inc_deg = float(meta.get("inclination_deg", inc_deg))
			raan_deg = float(meta.get("raan_deg", raan_deg))
			alt_ratio = float(meta.get("altitude_ratio", alt_ratio))
			speed_rad = float(meta.get("speed_rad", speed_rad))
			phase0 = float(meta.get("phase", phase0))
		var theta := _anim_time * speed_rad + phase0
		var pos := _orbital_point(PLANET_RADIUS * alt_ratio, inc_deg, raan_deg, theta)
		var ahead := _orbital_point(PLANET_RADIUS * alt_ratio, inc_deg, raan_deg, theta + 0.05)
		var vel_dir := (ahead - pos).normalized()
		sat_node.look_at_from_position(pos, pos + vel_dir, pos.normalized())


func _sync_ruin_visuals() -> void:
	var visible_ruins: Array = GameState.get_visible_ruin_markers()
	var sig_parts: Array[String] = []
	for r_val in visible_ruins:
		var r: Dictionary = r_val
		sig_parts.append("%d:%s:%s" % [int(r.get("zone_id", -1)), str(r.get("stage", "")), str(r.get("visual_kind", ""))])
	sig_parts.sort()
	var sig := ",".join(sig_parts)
	if sig == _last_ruin_signature:
		return
	_last_ruin_signature = sig

	for stale_id in _ruin_nodes.keys():
		if is_instance_valid(_ruin_nodes[stale_id]):
			_ruin_nodes[stale_id].queue_free()
	_ruin_nodes.clear()

	for r_val in visible_ruins:
		var r: Dictionary = r_val
		var z_id := int(r.get("zone_id", -1))
		var zone = GameState.planet_zones.get_zone(z_id) if GameState.planet_zones != null else null
		if zone == null:
			continue
		var lat_r := deg_to_rad(clampf(float(zone.lat_center) + 3.8, -85.0, 85.0))
		var lon_r := deg_to_rad(float(zone.lon_center) - 6.2)
		var dir := Vector3(cos(lat_r) * cos(lon_r), sin(lat_r), cos(lat_r) * sin(lon_r)).normalized()
		var node := PlanetSurfaceMeshesScript.create_ruin_node(str(r.get("visual_kind", "monolith")), str(r.get("stage", "rumor")))
		node.transform = _surface_transform_from_dir(dir, PLANET_RADIUS - 0.01)
		%RuinRoot3D.add_child(node)
		_ruin_nodes[z_id] = node


func _sync_satellite_visuals() -> void:
	var online_count := int(_cached_astrodynamics.get("online_satellites", 0))
	if GameState.satellite_network != null:
		online_count = maxi(online_count, int(GameState.satellite_network.satellites.size()))
	online_count = mini(online_count, 12)
	if online_count == _last_satellite_count:
		return
	_last_satellite_count = online_count

	for old_sat in _satellite_nodes:
		if is_instance_valid(old_sat):
			old_sat.queue_free()
	_satellite_nodes.clear()

	if online_count <= 0:
		if _orbit_track_mesh != null:
			_orbit_track_mesh.mesh = null
		return

	var orbits: Array = _cached_astrodynamics.get("satellite_orbits", [])
	var imm := ImmediateMesh.new()
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.vertex_color_use_as_albedo = true
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	imm.surface_begin(Mesh.PRIMITIVE_LINES, mat)

	for idx in range(online_count):
		var sat := PlanetSurfaceMeshesScript.create_satellite_node(idx)
		%OrbitalRoot3D.add_child(sat)
		_satellite_nodes.append(sat)

		var inc_deg := 32.0 + float((idx * 37) % 52)
		var raan_deg := float((idx * 67) % 360)
		var alt_ratio := 1.25 + 0.05 * float(idx % 4)
		if idx < orbits.size() and orbits[idx] is Dictionary:
			var meta: Dictionary = orbits[idx]
			inc_deg = float(meta.get("inclination_deg", inc_deg))
			raan_deg = float(meta.get("raan_deg", raan_deg))
			alt_ratio = float(meta.get("altitude_ratio", alt_ratio))
		var segs := 48
		var ring_col := Color(0.36, 0.84, 1.0, 0.24)
		for s in range(segs):
			if s % 2 == 1:
				continue
			var a0 := float(s) / float(segs) * TAU
			var a1 := float(s + 1) / float(segs) * TAU
			imm.surface_set_color(ring_col)
			imm.surface_add_vertex(_orbital_point(PLANET_RADIUS * alt_ratio, inc_deg, raan_deg, a0))
			imm.surface_set_color(ring_col)
			imm.surface_add_vertex(_orbital_point(PLANET_RADIUS * alt_ratio, inc_deg, raan_deg, a1))

	imm.surface_end()
	if _orbit_track_mesh != null:
		_orbit_track_mesh.mesh = imm


func _orbital_point(p_radius: float, p_inc_deg: float, p_raan_deg: float, p_theta: float) -> Vector3:
	var local := Vector3(cos(p_theta) * p_radius, 0.0, sin(p_theta) * p_radius)
	var basis := Basis.IDENTITY.rotated(Vector3.UP, deg_to_rad(p_raan_deg)).rotated(Vector3.RIGHT, deg_to_rad(p_inc_deg))
	return basis * local


# ── Camera Navigation (Dyson Sphere Style) ────────────────────────────────────

func _handle_keyboard_camera(p_delta: float) -> void:
	if not is_visible_in_tree():
		return
	var focus_owner := get_viewport().gui_get_focus_owner()
	if focus_owner is LineEdit or focus_owner is TextEdit or focus_owner is SpinBox:
		return
	var rot_speed := 1.45 * p_delta
	var zoom_speed := 18.0 * p_delta
	if Input.is_key_pressed(KEY_A) or Input.is_key_pressed(KEY_LEFT):
		_target_yaw -= rot_speed
	if Input.is_key_pressed(KEY_D) or Input.is_key_pressed(KEY_RIGHT):
		_target_yaw += rot_speed
	if Input.is_key_pressed(KEY_W) or Input.is_key_pressed(KEY_UP):
		_target_pitch = clampf(_target_pitch + rot_speed * 0.85, -1.32, 1.32)
	if Input.is_key_pressed(KEY_S) or Input.is_key_pressed(KEY_DOWN):
		_target_pitch = clampf(_target_pitch - rot_speed * 0.85, -1.32, 1.32)
	if Input.is_key_pressed(KEY_Q):
		_target_distance = clampf(_target_distance + zoom_speed, MIN_CAM_DISTANCE, MAX_CAM_DISTANCE)
	if Input.is_key_pressed(KEY_E):
		_target_distance = clampf(_target_distance - zoom_speed, MIN_CAM_DISTANCE, MAX_CAM_DISTANCE)


func _update_camera_transform(p_delta: float) -> void:
	var smooth := 1.0 - exp(-10.0 * clampf(p_delta, 0.001, 0.25))
	_cam_yaw = lerpf(_cam_yaw, _target_yaw, smooth)
	_cam_pitch = lerpf(_cam_pitch, _target_pitch, smooth)
	_cam_distance = lerpf(_cam_distance, _target_distance, smooth)

	var world_yaw := _cam_yaw
	if follow_planet_rotation and GameState.planet_zones != null:
		world_yaw += deg_to_rad(float(GameState.planet_zones.rotation_angle))

	var dir := Vector3(
		cos(_cam_pitch) * cos(world_yaw),
		sin(_cam_pitch),
		cos(_cam_pitch) * sin(world_yaw)
	).normalized()
	var cam_pos := dir * _cam_distance

	# Dyson-Sphere-style smooth horizon tilt as you zoom close to the planet surface:
	# Far away: look straight at planet center; Close-up: gently lift look target toward the curved horizon!
	var close_t := clampf((20.0 - _cam_distance) / (20.0 - MIN_CAM_DISTANCE), 0.0, 1.0)
	var north_tangent := (Vector3.UP - dir * dir.y).normalized()
	if north_tangent.length_squared() < 0.01:
		north_tangent = Vector3.FORWARD
	var look_target := dir * (PLANET_RADIUS * 0.36 * close_t) + north_tangent * (3.2 * close_t * close_t)

	var up_vec := Vector3.UP if absf(dir.y) < 0.96 else Vector3.RIGHT
	%Camera3D.look_at_from_position(cam_pos, look_target, up_vec)


# ── Pointer Input & 3D Picking ────────────────────────────────────────────────

func _on_gui_input(p_event: InputEvent) -> void:
	if p_event is InputEventMouseButton:
		var mb := p_event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_WHEEL_UP and mb.pressed:
			_target_distance = clampf(_target_distance * 0.88, MIN_CAM_DISTANCE, MAX_CAM_DISTANCE)
			accept_event()
		elif mb.button_index == MOUSE_BUTTON_WHEEL_DOWN and mb.pressed:
			_target_distance = clampf(_target_distance * 1.13, MIN_CAM_DISTANCE, MAX_CAM_DISTANCE)
			accept_event()
		elif mb.button_index in [MOUSE_BUTTON_LEFT, MOUSE_BUTTON_RIGHT, MOUSE_BUTTON_MIDDLE]:
			if mb.pressed:
				_pointer_down = true
				_pointer_button = mb.button_index
				_pointer_down_pos = mb.position
				_last_pointer_pos = mb.position
				_did_drag = false
			else:
				var was_click := _pointer_down and not _did_drag and _pointer_button == MOUSE_BUTTON_LEFT
				_pointer_down = false
				if was_click:
					_handle_left_click(mb.position)
			accept_event()
	elif p_event is InputEventMouseMotion:
		var mm := p_event as InputEventMouseMotion
		if _pointer_down:
			var total_move := mm.position.distance_to(_pointer_down_pos)
			if total_move >= DRAG_THRESHOLD_PX or _pointer_button == MOUSE_BUTTON_RIGHT:
				_did_drag = true
				var delta := mm.position - _last_pointer_pos
				var sens := 0.0052 * clampf(_cam_distance / DEFAULT_CAM_DISTANCE, 0.45, 1.4)
				_target_yaw += delta.x * sens
				_target_pitch = clampf(_target_pitch + delta.y * sens, -1.32, 1.32)
			_last_pointer_pos = mm.position
			accept_event()
		else:
			var new_bldg := pick_building_from_screen_point(mm.position)
			var new_zone := pick_zone_from_screen_point(mm.position)
			if new_bldg != _hovered_building_id or new_zone != _hovered_zone_id:
				_hovered_building_id = new_bldg
				_hovered_zone_id = new_zone
				_update_shader_selection()
				mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND if (new_bldg >= 0 or new_zone >= 0) else Control.CURSOR_ARROW
				%ScreenOverlay.queue_redraw()


func _on_mouse_exited() -> void:
	_pointer_down = false
	_hovered_zone_id = -1
	_hovered_building_id = -1
	_update_shader_selection()
	%ScreenOverlay.queue_redraw()


func _handle_left_click(p_pos: Vector2) -> void:
	var b_id := pick_building_from_screen_point(p_pos)
	if b_id >= 0 and GameState.entities != null:
		var b = GameState.entities.get_building(b_id)
		if b != null:
			set_selected_zone(int(b.zone_id))
			set_selected_building(b_id)
			zone_selected.emit(int(b.zone_id))
			building_clicked.emit(b_id)
			return

	var zone_id := pick_zone_from_screen_point(p_pos)
	if zone_id < 0:
		return
	if not allow_unknown_selection and not _is_zone_live_visible(zone_id):
		return
	set_selected_zone(zone_id)
	zone_selected.emit(zone_id)

	var now := Time.get_ticks_msec()
	if zone_id == _last_click_zone_id and now - _last_click_msec < 360:
		focus_on_zone(zone_id, false, minf(_target_distance, 18.5))
		_last_click_zone_id = -1
	else:
		_last_click_zone_id = zone_id
		_last_click_msec = now


# ── Projected Screen-Space Overlay (Caravans, Settlements, Hover Readout, Legend) ─

func _update_projected_badges() -> void:
	_projected_badges.clear()
	if not is_node_ready() or size.x < 10.0 or size.y < 10.0:
		return
	var cam: Camera3D = %Camera3D
	var cam_pos := cam.global_position
	var cam_dir := cam_pos.normalized()
	var planet_xform: Transform3D = %PlanetRoot.global_transform

	# Settlement & Capital badges
	if GameState.settlement_system != null and GameState.planet_zones != null:
		var capital_id := int(GameState.settlement_system.capital_zone_id)
		for zone_id in _settlement_nodes:
			var local_dir := _zone_center_local_dir(int(zone_id))
			var world_pos := planet_xform * (local_dir * (PLANET_RADIUS + 0.95))
			if world_pos.normalized().dot(cam_dir) < 0.22:
				continue
			if cam.is_position_behind(world_pos):
				continue
			var screen_pos := cam.unproject_position(world_pos)
			var is_cap: bool = int(zone_id) == capital_id
			var pop := int(GameState.settlement_system.get_population(int(zone_id)))
			_projected_badges.append({
				"pos": screen_pos,
				"text": ("★ 首都 #%02d · %d人" % [zone_id, pop]) if is_cap else ("◆ #%02d · %d人" % [zone_id, pop]),
				"color": Color(1.0, 0.88, 0.34) if is_cap else Color(0.42, 0.90, 1.0),
			})

	# Moving Caravan badges
	if GameState.region_movement_system != null:
		var type_names := {
			"migration": "迁徙",
			"exploration": "勘探",
			"transport": "运送",
			"capital_relocation": "迁都",
		}
		for op_id in _caravan_nodes:
			if not GameState.region_movement_system.operations.has(op_id):
				continue
			var op: Dictionary = GameState.region_movement_system.operations[op_id]
			var pose := _compute_operation_local_pose(op)
			var world_pos := planet_xform * ((pose["dir"] as Vector3) * (PLANET_RADIUS + 0.72))
			if world_pos.normalized().dot(cam_dir) < 0.16:
				continue
			if cam.is_position_behind(world_pos):
				continue
			var screen_pos := cam.unproject_position(world_pos)
			var op_type := str(op.get("type", "migration"))
			var dest := int(op.get("destination_zone_id", -1))
			var status := int(op.get("status", 0))
			var status_tag := ""
			if status == GameState.region_movement_system.OperationStatus.RETURNING:
				status_tag = " 返程"
			elif status == GameState.region_movement_system.OperationStatus.PAUSED:
				status_tag = " 暂停"
			elif status == GameState.region_movement_system.OperationStatus.STRANDED:
				status_tag = " 断供!"
			_projected_badges.append({
				"pos": screen_pos,
				"text": "▶ %s %d人→#%02d%s" % [
					type_names.get(op_type, op_type),
					int(op.get("population_count", 0)),
					dest,
					status_tag,
				],
				"color": PlanetSurfaceMeshesScript.get_operation_color(op_type),
			})

	# Previous-Cycle Trisolaran Ruin badges
	for r_val in GameState.get_visible_ruin_markers():
		var r: Dictionary = r_val
		var r_zid := int(r.get("zone_id", -1))
		if not _ruin_nodes.has(r_zid) or not is_instance_valid(_ruin_nodes[r_zid]):
			continue
		var world_pos: Vector3 = _ruin_nodes[r_zid].global_position + (_ruin_nodes[r_zid].global_position.normalized() * 0.55)
		if world_pos.normalized().dot(cam_dir) < 0.24 or cam.is_position_behind(world_pos):
			continue
		var stage := str(r.get("stage", "rumor"))
		var r_label := "🏛 远古轮廓 #%02d" % r_zid
		var r_col := Color(0.55, 0.84, 1.0)
		if stage == "located":
			r_label = "🏛 第%d号遗迹（可发掘）" % int(r.get("cycle_number", 0))
			r_col = Color(1.0, 0.82, 0.34)
		elif stage == "excavated":
			r_label = "🏛 第%d号遗迹（已破译）" % int(r.get("cycle_number", 0))
			r_col = Color(0.36, 0.94, 0.72)
		_projected_badges.append({
			"pos": cam.unproject_position(world_pos),
			"text": r_label,
			"color": r_col,
		})


func _draw_screen_overlay() -> void:
	var overlay: Control = %ScreenOverlay
	var font := ThemeDB.fallback_font
	var rect_size := overlay.size

	# 1. Floating 3D-projected badges for Capital, Settlements, Ruins, and active Caravans
	for badge in _projected_badges:
		var p: Vector2 = badge["pos"]
		if p.x < 10.0 or p.x > rect_size.x - 10.0 or p.y < 10.0 or p.y > rect_size.y - 38.0:
			continue
		var text := str(badge["text"])
		var col: Color = badge["color"]
		var text_size := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1.0, 12)
		var pill := Rect2(p.x - text_size.x * 0.5 - 7.0, p.y - 18.0, text_size.x + 14.0, 20.0)
		overlay.draw_rect(pill, Color(0.03, 0.06, 0.12, 0.84), true)
		overlay.draw_rect(pill, Color(col.r, col.g, col.b, 0.85), false, 1.2)
		overlay.draw_string(font, pill.position + Vector2(7.0, 14.0), text, HORIZONTAL_ALIGNMENT_LEFT, -1.0, 12, col.lightened(0.18))

	# 1b. Live Celestial Phenomenon & Planetary Astrodynamics Badge (top-right inside 3D viewport)
	var phen_badge := str(_cached_phenomenon.get("badge", ""))
	if not phen_badge.is_empty() and rect_size.x > 340.0:
		var sev := str(_cached_phenomenon.get("severity", "calm"))
		var p_col := Color(0.42, 0.86, 1.0)
		if sev == "warning":
			p_col = Color(1.0, 0.78, 0.32)
		elif sev == "critical":
			p_col = Color(1.0, 0.42, 0.36)
		var extra_parts: Array[String] = [phen_badge]
		var sats := int(_cached_astrodynamics.get("online_satellites", 0))
		if sats > 0:
			extra_parts.append("🛰 %d星在轨" % sats)
		var mode_id := str(_cached_astrodynamics.get("orbital_mode", "off"))
		if mode_id != "off":
			extra_parts.append("🚀 %s" % str(_cached_astrodynamics.get("orbital_mode_short", mode_id)))
		var rot_spd := float(_cached_astrodynamics.get("rotation_speed_deg", 15.0))
		if absf(rot_spd - 15.0) > 0.25:
			extra_parts.append("⟳ 自转 %.1f°/天" % rot_spd)
		var sky_pill_text := "  |  ".join(extra_parts)
		var sw := minf(rect_size.x * 0.52, font.get_string_size(sky_pill_text, HORIZONTAL_ALIGNMENT_LEFT, -1.0, 12).x + 22.0)
		var sky_rect := Rect2(rect_size.x - sw - 12.0, 10.0, sw, 24.0)
		overlay.draw_rect(sky_rect, Color(0.03, 0.055, 0.12, 0.90), true)
		overlay.draw_rect(sky_rect, Color(p_col.r, p_col.g, p_col.b, 0.88), false, 1.3)
		overlay.draw_string(font, sky_rect.position + Vector2(10.0, 16.0), sky_pill_text, HORIZONTAL_ALIGNMENT_LEFT, sw - 16.0, 12, p_col.lightened(0.22))

	# 2. Hover Telemetry Readout (top-left pill inside 3D viewport)
	var hover_text := _build_hover_text()
	if not hover_text.is_empty():
		var tw := minf(rect_size.x - 24.0, maxf(260.0, font.get_string_size(hover_text, HORIZONTAL_ALIGNMENT_LEFT, -1.0, 12).x + 22.0))
		var hover_rect := Rect2(12.0, 10.0, tw, 24.0)
		overlay.draw_rect(hover_rect, Color(0.03, 0.065, 0.13, 0.90), true)
		overlay.draw_rect(hover_rect, Color(0.36, 0.72, 1.0, 0.82), false, 1.2)
		overlay.draw_string(font, hover_rect.position + Vector2(10.0, 16.0), hover_text, HORIZONTAL_ALIGNMENT_LEFT, tw - 18.0, 12, Color(0.92, 0.96, 1.0))

	# 3. Bottom Color-Scale Legend & Camera Hint Bar
	if show_overlay_legend:
		var bar_h := 28.0
		var y0 := rect_size.y - bar_h - 6.0
		var bg_rect := Rect2(10.0, y0, rect_size.x - 20.0, bar_h)
		overlay.draw_rect(bg_rect, Color(0.025, 0.048, 0.10, 0.82), true)
		overlay.draw_rect(bg_rect, Color(0.22, 0.38, 0.60, 0.55), false, 1.0)

		var x_cursor := 20.0
		if view_mode != "natural":
			var grad_w := 148.0
			var steps := 24
			for s in range(steps):
				var t := float(s) / float(steps - 1)
				overlay.draw_rect(Rect2(x_cursor + grad_w * float(s) / float(steps), y0 + 9.0, grad_w / float(steps) + 1.0, 10.0), _heat_color(t), true)
			overlay.draw_rect(Rect2(x_cursor, y0 + 9.0, grad_w, 10.0), Color(0.32, 0.50, 0.72, 0.75), false, 1.0)
			x_cursor += grad_w + 10.0
			var range_str := "%s：%s — %s" % [
				OVERLAY_NAMES.get(view_mode, view_mode),
				_value_text(_value_range_cache.x),
				_value_text(_value_range_cache.y),
			]
			overlay.draw_string(font, Vector2(x_cursor, y0 + 18.0), range_str, HORIZONTAL_ALIGNMENT_LEFT, 290.0, 12, Color(0.84, 0.92, 1.0))
		else:
			overlay.draw_string(font, Vector2(x_cursor, y0 + 18.0), "自然地貌 · 三恒星实时光照 · 未知区以迷雾遮蔽", HORIZONTAL_ALIGNMENT_LEFT, 360.0, 12, Color(0.78, 0.88, 1.0))

		var controls_hint := "左/右键拖拽旋转  ·  滚轮/QE 缩放  ·  单击选区/设施  ·  双击聚焦  ·  Tab 切图层"
		var hint_w := font.get_string_size(controls_hint, HORIZONTAL_ALIGNMENT_LEFT, -1.0, 11).x
		if rect_size.x - hint_w > x_cursor + 210.0:
			overlay.draw_string(font, Vector2(rect_size.x - hint_w - 18.0, y0 + 18.0), controls_hint, HORIZONTAL_ALIGNMENT_LEFT, hint_w + 8.0, 11, Color(0.62, 0.75, 0.92))


func _build_hover_text() -> String:
	if _hovered_building_id >= 0 and GameState.entities != null:
		var b = GameState.entities.get_building(_hovered_building_id)
		if b != null:
			return "设施：%s（区域 #%02d） · 工人 %d/%d · 耐久 %.0f%% · 点击快控" % [
				b.building_name, int(b.zone_id), b.assigned_workers, b.worker_capacity,
				clampf(float(b.durability) / maxf(float(b.max_durability), 1.0), 0.0, 1.0) * 100.0,
			]
	if _hovered_zone_id >= 0 and _summary_by_id.has(_hovered_zone_id):
		var z: Dictionary = _summary_by_id[_hovered_zone_id]
		var ruin_view: Dictionary = GameState.get_zone_ruin_view(_hovered_zone_id)
		var ruin_suffix := ""
		if not ruin_view.is_empty():
			ruin_suffix = " · 🏛 %s" % str(ruin_view.get("name", "远古遗迹"))
		if bool(z.get("known", false)):
			var metric_part := ""
			if view_mode != "natural":
				metric_part = " · %s %s" % [OVERLAY_NAMES.get(view_mode, view_mode), _value_text(_zone_metric_value(z))]
			return "区域 #%02d · %s · %.1f℃ · 辐射 %.2f%s · 人口 %d · 设施 %d%s" % [
				_hovered_zone_id, str(z.get("terrain", "未知")),
				float(z.get("temp", 0.0)), float(z.get("rad", 0.0)),
				metric_part, int(z.get("population", 0)), int(z.get("buildings", 0)),
				ruin_suffix,
			]
		elif bool(z.get("terrain_known", false)):
			return "区域 #%02d · 记忆地形 %s（当前无人口覆盖，实时环境未知）%s" % [_hovered_zone_id, str(z.get("terrain", "未知")), ruin_suffix]
		else:
			return "区域 #%02d · 未知星域（点击后可从相邻驻点派队勘探）%s" % [_hovered_zone_id, ruin_suffix]
	return ""


# ── Geometry, Math & Color Utilities ──────────────────────────────────────────

func _zone_center_local_dir(p_zone_id: int) -> Vector3:
	var zone = GameState.planet_zones.get_zone(p_zone_id) if GameState.planet_zones != null else null
	if zone == null:
		return Vector3.UP
	var lat := deg_to_rad(float(zone.lat_center))
	var lon := deg_to_rad(float(zone.lon_center))
	return Vector3(cos(lat) * cos(lon), sin(lat), cos(lat) * sin(lon)).normalized()


func _building_slot_transform(p_zone_id: int, p_slot: int, p_total: int) -> Transform3D:
	var zone = GameState.planet_zones.get_zone(p_zone_id)
	if zone == null:
		return Transform3D.IDENTITY
	var lat_deg := float(zone.lat_center)
	var lon_deg := float(zone.lon_center)
	var cols := maxi(1, int(ceil(sqrt(float(maxi(1, p_total))))))
	var rows := maxi(1, int(ceil(float(p_total) / float(cols))))
	var col := p_slot % cols
	var row := p_slot / cols
	var u := (float(col) + 0.5) / float(cols) - 0.5
	var v := (float(row) + 0.5) / float(rows) - 0.5
	# Keep buildings neatly inside the 30°×15° cell with margin
	var slot_lat := clampf(lat_deg + v * 9.5, -86.0, 86.0)
	var slot_lon := lon_deg + u * 18.0
	var lat_r := deg_to_rad(slot_lat)
	var lon_r := deg_to_rad(slot_lon)
	var dir := Vector3(cos(lat_r) * cos(lon_r), sin(lat_r), cos(lat_r) * sin(lon_r)).normalized()
	return _surface_transform_from_dir(dir, PLANET_RADIUS - 0.02)


func _surface_transform_from_dir(p_normal: Vector3, p_radius: float, p_forward_hint: Vector3 = Vector3.ZERO) -> Transform3D:
	var up := p_normal.normalized()
	var forward := p_forward_hint
	if forward.length_squared() < 0.0001:
		var ref := Vector3.UP if absf(up.y) < 0.94 else Vector3.RIGHT
		forward = (ref - up * ref.dot(up)).normalized()
	else:
		forward = (forward - up * forward.dot(up)).normalized()
		if forward.length_squared() < 0.0001:
			forward = Vector3.RIGHT.cross(up).normalized()
	var right := up.cross(forward).normalized()
	var basis := Basis(right, up, forward)
	return Transform3D(basis, up * p_radius)


func _geodesic_point(p_d0: Vector3, p_d1: Vector3, p_t: float, p_base_lift: float, p_arch_lift: float) -> Vector3:
	var dir := _slerp_dir(p_d0, p_d1, p_t)
	var lift := p_base_lift + p_arch_lift * sin(p_t * PI)
	return dir * (PLANET_RADIUS + lift)


func _slerp_dir(p_a: Vector3, p_b: Vector3, p_t: float) -> Vector3:
	var a := p_a.normalized()
	var b := p_b.normalized()
	var dot_val := clampf(a.dot(b), -1.0, 1.0)
	if dot_val > 0.9995:
		return a.lerp(b, p_t).normalized()
	if dot_val < -0.9995:
		var ortho := a.cross(Vector3.UP)
		if ortho.length_squared() < 0.001:
			ortho = a.cross(Vector3.RIGHT)
		return a.rotated(ortho.normalized(), PI * p_t).normalized()
	var omega := acos(dot_val)
	var sin_omega := sin(omega)
	return ((sin((1.0 - p_t) * omega) / sin_omega) * a + (sin(p_t * omega) / sin_omega) * b).normalized()


func _get_viewport_ray(p_screen_pos: Vector2) -> Dictionary:
	var vp_size := Vector2(%SubViewport.size)
	if vp_size.x <= 1.0 or vp_size.y <= 1.0 or size.x <= 1.0 or size.y <= 1.0:
		return {}
	var mapped := Vector2(p_screen_pos.x * vp_size.x / size.x, p_screen_pos.y * vp_size.y / size.y)
	return {
		"origin": %Camera3D.project_ray_origin(mapped),
		"direction": %Camera3D.project_ray_normal(mapped),
	}


func _raycast_planet_local(p_screen_pos: Vector2) -> Dictionary:
	var ray := _get_viewport_ray(p_screen_pos)
	if ray.is_empty():
		return {"hit": false}
	var origin: Vector3 = ray["origin"]
	var dir: Vector3 = ray["direction"]
	var t := _ray_sphere_intersect(origin, dir, %PlanetRoot.global_position, PLANET_RADIUS)
	if t < 0.0:
		return {"hit": false}
	var world_hit := origin + dir * t
	var local_hit: Vector3 = %PlanetRoot.to_local(world_hit)
	return {"hit": true, "local_point": local_hit, "world_point": world_hit}


func _ray_sphere_intersect(p_origin: Vector3, p_dir: Vector3, p_center: Vector3, p_radius: float) -> float:
	var oc := p_origin - p_center
	var b := oc.dot(p_dir)
	var c := oc.dot(oc) - p_radius * p_radius
	var disc := b * b - c
	if disc < 0.0:
		return -1.0
	var sqrt_disc := sqrt(disc)
	var t0 := -b - sqrt_disc
	if t0 > 0.0:
		return t0
	var t1 := -b + sqrt_disc
	return t1 if t1 > 0.0 else -1.0


func _local_point_to_zone_id(p_local_point: Vector3) -> int:
	var n := p_local_point.normalized()
	var lat := rad_to_deg(asin(clampf(n.y, -1.0, 1.0)))
	var lon := fposmod(rad_to_deg(atan2(n.z, n.x)), 360.0)
	var lat_i := clampi(int(floor((lat + 90.0) / (180.0 / float(PlanetZoneManagerScript.LATITUDE_DIVISIONS)))), 0, PlanetZoneManagerScript.LATITUDE_DIVISIONS - 1)
	var lon_i := clampi(int(floor(lon / (360.0 / float(PlanetZoneManagerScript.LONGITUDE_DIVISIONS)))), 0, PlanetZoneManagerScript.LONGITUDE_DIVISIONS - 1)
	return lat_i * PlanetZoneManagerScript.LONGITUDE_DIVISIONS + lon_i


func _zone_id_to_cell(p_zone_id: int) -> Vector2i:
	if p_zone_id < 0 or p_zone_id >= PlanetZoneManagerScript.TOTAL_ZONES:
		return Vector2i(-1, -1)
	var lat_i := p_zone_id / PlanetZoneManagerScript.LONGITUDE_DIVISIONS
	var lon_i := p_zone_id % PlanetZoneManagerScript.LONGITUDE_DIVISIONS
	return Vector2i(lon_i, lat_i)


func _is_zone_live_visible(p_zone_id: int) -> bool:
	if GameState.developer_mode:
		return true
	if GameState.settlement_system == null:
		return true
	if GameState.settlement_system.capital_zone_id < 0:
		return p_zone_id in _candidate_zone_ids or p_zone_id == observed_zone_id
	return GameState.settlement_system.is_zone_visible(p_zone_id)


func _find_planet_position(p_stars: Array) -> Vector3:
	for star_value in p_stars:
		var star: Dictionary = star_value
		if star.get("is_planet", false):
			return CelestialRendererScript.to_vector3(star.get("position", {}))
	return Vector3.ZERO


func _compute_value_range() -> Vector2:
	var vmin := INF
	var vmax := -INF
	for entry in _zones_summary:
		var z: Dictionary = entry
		if not bool(z.get("known", false)):
			continue
		var v := _zone_metric_value(z)
		vmin = minf(vmin, v)
		vmax = maxf(vmax, v)
	if vmin == INF:
		return Vector2(0.0, 1.0)
	return Vector2(vmin, vmax)


func _zone_metric_value(p_zone: Dictionary) -> float:
	match view_mode:
		"radiation":
			return float(p_zone.get("rad", 0.0))
		"light":
			return float(p_zone.get("light", 0.0))
		"population":
			return float(p_zone.get("population", 0.0))
		"shelter_gap":
			return float(p_zone.get("shelter_gap", 0.0))
		"food":
			return float(p_zone.get("food_balance", 0.0))
		_:
			return float(p_zone.get("temp", 0.0))


func _heat_color(p_ratio: float) -> Color:
	var r := clampf(p_ratio, 0.0, 1.0)
	match view_mode:
		"light":
			return Color(0.07 + r * 0.88, 0.09 + r * 0.78, 0.16 + r * 0.34)
		"radiation":
			return Color(0.12 + r * 0.80, 0.10 + r * 0.18, 0.36 + r * 0.50)
		"population":
			return Color(0.06 + r * 0.18, 0.18 + r * 0.70, 0.24 + r * 0.44)
		"shelter_gap":
			return Color(0.14 + r * 0.84, 0.24 - r * 0.16, 0.20 - r * 0.12)
		"food":
			if r < 0.5:
				var d := r * 2.0
				return Color(0.18 + (1.0 - d) * 0.72, 0.10 + d * 0.14, 0.12 + d * 0.08)
			var s := (r - 0.5) * 2.0
			return Color(0.10, 0.24 + s * 0.66, 0.18 + s * 0.28)
		_:
			if r < 0.5:
				return Color(0.08 + r * 0.36, 0.22 + r * 1.35, 0.86 - r * 0.76)
			return Color(0.32 + r * 0.66, 1.28 - r * 1.04, 0.08)


func _value_text(p_value: float) -> String:
	match view_mode:
		"temperature":
			return "%.1f℃" % p_value
		"light":
			return "%.0f%%" % (p_value * 100.0)
		"population", "shelter_gap":
			return "%d 人" % int(p_value)
		"food":
			return "%+.1f/天" % p_value
		_:
			return "%.2f" % p_value
