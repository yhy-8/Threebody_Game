extends Control
## Lightweight procedural deep-space starfield and trisolar orbital motif for menu screens.

var _stars: Array[Dictionary] = []
var _time: float = 0.0


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	var rng := RandomNumberGenerator.new()
	rng.seed = 20260727
	for _index in range(150):
		_stars.append({
			"x": rng.randf(),
			"y": rng.randf(),
			"size": rng.randf_range(0.8, 2.3),
			"phase": rng.randf_range(0.0, TAU),
			"speed": rng.randf_range(0.5, 1.8),
			"tint": Color(
				rng.randf_range(0.75, 1.0),
				rng.randf_range(0.82, 0.96),
				rng.randf_range(0.90, 1.0),
				rng.randf_range(0.30, 0.85)
			),
		})
	resized.connect(queue_redraw)


func _process(p_delta: float) -> void:
	_time += p_delta
	queue_redraw()


func _draw() -> void:
	var rect := Rect2(Vector2.ZERO, size)
	draw_rect(rect, Color(0.015, 0.022, 0.052, 1.0))

	# Subtle radial cosmic glow in upper-center
	var center := Vector2(size.x * 0.5, size.y * 0.34)
	for step in range(4):
		var radius := maxf(size.x, size.y) * (0.42 - step * 0.08)
		draw_circle(center, radius, Color(0.08, 0.16, 0.30, 0.045))

	# Subtle trisolar orbital arcs
	var ring_color := Color(0.28, 0.52, 0.82, 0.10)
	draw_arc(center, minf(size.x, size.y) * 0.24, 0.0, TAU, 96, ring_color, 1.2, true)
	draw_arc(center + Vector2(-42.0, 26.0), minf(size.x, size.y) * 0.36, 0.0, TAU, 112, Color(0.45, 0.62, 0.88, 0.07), 1.0, true)
	draw_arc(center + Vector2(54.0, -18.0), minf(size.x, size.y) * 0.48, 0.0, TAU, 128, Color(0.68, 0.52, 0.36, 0.06), 1.0, true)

	# Three slow orbiting symbolic suns on the outer rings
	var sun_specs := [
		{"origin": center, "radius": minf(size.x, size.y) * 0.24, "speed": 0.11, "offset": 0.4, "color": Color(1.0, 0.84, 0.55, 0.72), "r": 5.0},
		{"origin": center + Vector2(-42.0, 26.0), "radius": minf(size.x, size.y) * 0.36, "speed": -0.07, "offset": 2.4, "color": Color(0.55, 0.82, 1.0, 0.68), "r": 4.2},
		{"origin": center + Vector2(54.0, -18.0), "radius": minf(size.x, size.y) * 0.48, "speed": 0.05, "offset": 4.6, "color": Color(1.0, 0.56, 0.38, 0.62), "r": 3.8},
	]
	for spec in sun_specs:
		var angle := float(spec["offset"]) + _time * float(spec["speed"])
		var pos: Vector2 = spec["origin"] + Vector2(cos(angle), sin(angle)) * float(spec["radius"])
		var color: Color = spec["color"]
		draw_circle(pos, float(spec["r"]) * 3.4, Color(color.r, color.g, color.b, 0.10))
		draw_circle(pos, float(spec["r"]), color)

	# Twinkling stars
	for star in _stars:
		var twinkle := 0.55 + 0.45 * sin(_time * float(star["speed"]) + float(star["phase"]))
		var color: Color = star["tint"]
		color.a *= twinkle
		draw_circle(Vector2(float(star["x"]) * size.x, float(star["y"]) * size.y), float(star["size"]), color)
