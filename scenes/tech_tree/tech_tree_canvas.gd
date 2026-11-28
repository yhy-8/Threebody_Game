extends Control
## Visible-only knowledge constellation graph with blueprint grid, domain accents,
## selection highlight, smooth zoom, and left/right drag panning.

signal node_clicked(node_id: String)
signal node_double_clicked(node_id: String)
signal node_hovered(node_id: String, local_position: Vector2)

const KnowledgeSystemScript = preload("res://scripts/simulation/knowledge_system.gd")
const NODE_SIZE := Vector2(198.0, 82.0)
const TIER_GAP := 268.0
const NODE_GAP := 106.0
const ORIGIN := Vector2(64.0, 56.0)

const DOMAIN_COLORS: Dictionary = {
	"memory": Color(0.72, 0.56, 1.0),
	"measurement": Color(0.42, 0.82, 1.0),
	"materials": Color(0.95, 0.64, 0.36),
	"energy": Color(1.0, 0.84, 0.32),
	"astronomy": Color(0.46, 0.72, 1.0),
	"life": Color(0.38, 0.90, 0.60),
	"survival": Color(0.36, 0.86, 0.82),
	"natural_law": Color(0.68, 0.78, 1.0),
	"engineering": Color(1.0, 0.52, 0.44),
}

var zoom: float = 1.0
var view_offset := Vector2.ZERO
var domain_filter: String = "all"
var search_text: String = ""
var risk_view: bool = false
var selected_node_id: String = ""
var _node_rects: Dictionary = {}
var _visible_views: Dictionary = {}
var _dragging: bool = false
var _drag_moved: bool = false
var _drag_start := Vector2.ZERO
var _hovered_id: String = ""


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_STOP
	clip_contents = true
	gui_input.connect(_on_gui_input)
	resized.connect(queue_redraw)


func set_domain_filter(p_domain: String) -> void:
	domain_filter = p_domain
	queue_redraw()


func set_search_text(p_text: String) -> void:
	search_text = p_text.strip_edges().to_lower()
	queue_redraw()


func set_risk_view(p_enabled: bool) -> void:
	risk_view = p_enabled
	queue_redraw()


func set_selected_node(p_node_id: String) -> void:
	selected_node_id = p_node_id
	queue_redraw()


func reset_view() -> void:
	zoom = 1.0
	view_offset = Vector2.ZERO
	queue_redraw()


func _draw() -> void:
	_draw_blueprint_grid()
	_node_rects.clear()
	_visible_views.clear()
	if not GameState.game_started or GameState.knowledge_system == null:
		return
	for view_value in GameState.knowledge_system.get_visible_nodes():
		var view: Dictionary = view_value
		if domain_filter != "all" and str(view.get("domain", "")) != domain_filter:
			continue
		if not search_text.is_empty():
			var searchable := "%s %s" % [view.get("display_name", ""), view.get("description", "")]
			if search_text not in searchable.to_lower():
				continue
		var node_id := str(view["id"])
		_visible_views[node_id] = view
		_node_rects[node_id] = _node_rect(view)

	for node_id in _visible_views:
		var view: Dictionary = _visible_views[node_id]
		var destination: Rect2 = _node_rects[node_id]
		for prerequisite_value in view.get("prerequisite_ids", []):
			var prerequisite_id := str(prerequisite_value)
			if not _node_rects.has(prerequisite_id):
				continue
			var source: Rect2 = _node_rects[prerequisite_id]
			var prerequisite_view: Dictionary = _visible_views[prerequisite_id]
			var same_domain: bool = str(prerequisite_view.get("domain", "")) == str(view.get("domain", ""))
			var highlighted: bool = (
				node_id == selected_node_id or prerequisite_id == selected_node_id
				or node_id == _hovered_id or prerequisite_id == _hovered_id
			)
			var color := Color(0.28, 0.50, 0.84, 0.78) if same_domain else Color(0.36, 0.42, 0.56, 0.42)
			if int(prerequisite_view.get("state", 0)) >= KnowledgeSystemScript.KnowledgeState.MASTERED:
				color = Color(0.32, 0.86, 0.56, 0.86) if same_domain else Color(0.36, 0.68, 0.56, 0.56)
			if highlighted:
				color = color.lightened(0.35)
				color.a = 1.0
			_draw_bezier(
				Vector2(source.end.x, source.get_center().y),
				Vector2(destination.position.x, destination.get_center().y),
				color,
				maxf(1.5, (3.2 if highlighted else 2.0) * zoom)
			)

	for node_id in _visible_views:
		_draw_node(node_id, _visible_views[node_id], _node_rects[node_id])


func _draw_blueprint_grid() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), Color(0.022, 0.032, 0.068, 1.0), true)
	var step := maxf(24.0, 44.0 * zoom)
	var ox := fposmod(view_offset.x, step)
	var oy := fposmod(view_offset.y, step)
	var dot_color := Color(0.18, 0.28, 0.44, 0.30)
	var x := ox
	while x < size.x:
		var y := oy
		while y < size.y:
			draw_circle(Vector2(x, y), 1.2, dot_color)
			y += step
		x += step


func _node_rect(p_view: Dictionary) -> Rect2:
	var content_position := ORIGIN + Vector2(int(p_view.get("tier", 0)) * TIER_GAP, int(p_view.get("column", 0)) * NODE_GAP)
	return Rect2(content_position * zoom + view_offset, NODE_SIZE * zoom)


func _draw_bezier(p_start: Vector2, p_finish: Vector2, p_color: Color, p_width: float) -> void:
	var control_x := (p_start.x + p_finish.x) * 0.5
	var points := PackedVector2Array()
	for step in range(21):
		var t := float(step) / 20.0
		var inverse := 1.0 - t
		points.append(
			inverse * inverse * inverse * p_start
			+ 3.0 * inverse * inverse * t * Vector2(control_x, p_start.y)
			+ 3.0 * inverse * t * t * Vector2(control_x, p_finish.y)
			+ t * t * t * p_finish
		)
	draw_polyline(points, p_color, p_width, true)


func _draw_node(p_node_id: String, p_view: Dictionary, p_rect: Rect2) -> void:
	if not p_rect.intersects(Rect2(Vector2.ZERO, size)):
		return
	var state := int(p_view.get("state", KnowledgeSystemScript.KnowledgeState.HIDDEN))
	var colors := _state_colors(state)
	var is_selected := p_node_id == selected_node_id
	var is_hovered := p_node_id == _hovered_id
	if risk_view and state in [KnowledgeSystemScript.KnowledgeState.MASTERED, KnowledgeSystemScript.KnowledgeState.APPLIED]:
		var risk := 1.0 - maxf(
			float(p_view.get("living_transmission", 0.0)),
			maxf(float(p_view.get("record_integrity", 0.0)), float(p_view.get("practice_level", 0.0)))
		)
		colors["border"] = Color(0.25, 0.88, 0.48).lerp(Color(1.0, 0.24, 0.22), clampf(risk, 0.0, 1.0))
	if is_selected:
		draw_rect(p_rect.grow(3.0 * zoom), Color(1.0, 0.88, 0.36, 0.24), true)
		colors["border"] = Color(1.0, 0.90, 0.40)

	var domain_accent: Color = DOMAIN_COLORS.get(str(p_view.get("domain", "")), Color(0.45, 0.72, 1.0))
	draw_style_box(_node_style(colors["background"], colors["border"], is_hovered or is_selected), p_rect)
	# Domain left accent bar
	draw_rect(Rect2(p_rect.position + Vector2(2.0, 6.0 * zoom), Vector2(4.0 * zoom, p_rect.size.y - 12.0 * zoom)), domain_accent, true)

	var font_size := maxi(10, int(15.5 * zoom))
	var small_size := maxi(9, int(11.0 * zoom))
	draw_string(
		ThemeDB.fallback_font, p_rect.position + Vector2(13.0, 26.0) * zoom,
		str(p_view.get("display_name", p_node_id)), HORIZONTAL_ALIGNMENT_LEFT,
		p_rect.size.x - 32.0 * zoom, font_size, colors["text"]
	)
	draw_string(
		ThemeDB.fallback_font, p_rect.position + Vector2(13.0, 50.0) * zoom,
		"%s · %s" % [_domain_name(str(p_view.get("domain", ""))), p_view.get("state_name", "")],
		HORIZONTAL_ALIGNMENT_LEFT, p_rect.size.x - 22.0 * zoom, small_size, Color(0.72, 0.80, 0.92)
	)
	if state == KnowledgeSystemScript.KnowledgeState.RESEARCHING:
		_draw_progress_bar(p_rect, float(p_view.get("research_progress", 0.0)), Color(1.0, 0.76, 0.24))
	elif state == KnowledgeSystemScript.KnowledgeState.MASTERED:
		var progress_values: Array = p_view.get("engineering_progress", {}).values()
		if not progress_values.is_empty():
			_draw_progress_bar(p_rect, float(progress_values.max()), Color(0.38, 0.84, 1.0))
	elif state == KnowledgeSystemScript.KnowledgeState.APPLIED:
		draw_string(ThemeDB.fallback_font, p_rect.position + Vector2(p_rect.size.x - 24.0 * zoom, 25.0 * zoom), "✓", HORIZONTAL_ALIGNMENT_LEFT, -1.0, font_size, Color(0.45, 0.98, 0.62))
	elif state == KnowledgeSystemScript.KnowledgeState.RESEARCHABLE:
		draw_string(ThemeDB.fallback_font, p_rect.position + Vector2(p_rect.size.x - 22.0 * zoom, 25.0 * zoom), "✦", HORIZONTAL_ALIGNMENT_LEFT, -1.0, small_size, Color(0.48, 0.88, 1.0))


func _draw_progress_bar(p_rect: Rect2, p_progress: float, p_color: Color) -> void:
	var bar := Rect2(p_rect.position + Vector2(12.0 * zoom, p_rect.size.y - 10.0 * zoom), Vector2(p_rect.size.x - 20.0 * zoom, 4.5 * zoom))
	draw_rect(bar, Color(0.03, 0.05, 0.09), true)
	draw_rect(Rect2(bar.position, Vector2(bar.size.x * clampf(p_progress, 0.0, 1.0), bar.size.y)), p_color, true)


func _state_colors(p_state: int) -> Dictionary:
	match p_state:
		KnowledgeSystemScript.KnowledgeState.RUMOR:
			return {"background": Color(0.11, 0.12, 0.20, 0.94), "border": Color(0.40, 0.42, 0.62), "text": Color(0.76, 0.78, 0.90)}
		KnowledgeSystemScript.KnowledgeState.INSIGHT:
			return {"background": Color(0.10, 0.17, 0.29, 0.96), "border": Color(0.38, 0.64, 0.88), "text": Color(0.86, 0.93, 1.0)}
		KnowledgeSystemScript.KnowledgeState.RESEARCHABLE:
			return {"background": Color(0.09, 0.23, 0.40, 0.96), "border": Color(0.38, 0.80, 1.0), "text": Color(0.90, 0.96, 1.0)}
		KnowledgeSystemScript.KnowledgeState.RESEARCHING:
			return {"background": Color(0.32, 0.22, 0.07, 0.96), "border": Color(1.0, 0.78, 0.28), "text": Color(1.0, 0.92, 0.68)}
		KnowledgeSystemScript.KnowledgeState.MASTERED:
			return {"background": Color(0.08, 0.25, 0.32, 0.96), "border": Color(0.32, 0.84, 0.94), "text": Color(0.84, 0.98, 1.0)}
		KnowledgeSystemScript.KnowledgeState.APPLIED:
			return {"background": Color(0.07, 0.26, 0.17, 0.96), "border": Color(0.36, 0.92, 0.58), "text": Color(0.86, 1.0, 0.90)}
		KnowledgeSystemScript.KnowledgeState.DEGRADED:
			return {"background": Color(0.34, 0.08, 0.10, 0.96), "border": Color(1.0, 0.34, 0.32), "text": Color(1.0, 0.80, 0.78)}
		_:
			return {"background": Color(0.08, 0.10, 0.15), "border": Color(0.28, 0.32, 0.42), "text": Color(0.7, 0.75, 0.84)}


func _node_style(p_background: Color, p_border: Color, p_highlight: bool) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = p_background
	style.border_color = p_border
	style.set_border_width_all(2 if p_highlight else 1)
	style.set_corner_radius_all(8)
	return style


func _domain_name(p_domain: String) -> String:
	return {
		"memory": "记忆", "measurement": "测量", "materials": "材料", "energy": "能量",
		"astronomy": "天文", "life": "生命", "survival": "生存", "natural_law": "自然规律", "engineering": "工程",
	}.get(p_domain, p_domain)


func _on_gui_input(p_event: InputEvent) -> void:
	if p_event is InputEventMouseButton:
		if p_event.button_index == MOUSE_BUTTON_WHEEL_UP and p_event.pressed:
			_zoom_at(p_event.position, 0.1)
			accept_event()
		elif p_event.button_index == MOUSE_BUTTON_WHEEL_DOWN and p_event.pressed:
			_zoom_at(p_event.position, -0.1)
			accept_event()
		elif p_event.button_index == MOUSE_BUTTON_RIGHT:
			_dragging = p_event.pressed
			_drag_moved = false
			_drag_start = p_event.position
			accept_event()
		elif p_event.button_index == MOUSE_BUTTON_LEFT:
			if p_event.pressed:
				var node_id := _node_at(p_event.position)
				if not node_id.is_empty():
					set_selected_node(node_id)
					if p_event.double_click:
						node_double_clicked.emit(node_id)
					else:
						node_clicked.emit(node_id)
					accept_event()
				else:
					_dragging = true
					_drag_moved = false
					_drag_start = p_event.position
					accept_event()
			else:
				_dragging = false
	elif p_event is InputEventMouseMotion:
		if _dragging:
			var delta: Vector2 = p_event.position - _drag_start
			if delta.length() > 1.0:
				_drag_moved = true
			view_offset += delta
			_drag_start = p_event.position
			queue_redraw()
			accept_event()
		else:
			var node_id := _node_at(p_event.position)
			if node_id != _hovered_id:
				_hovered_id = node_id
				queue_redraw()
			node_hovered.emit(node_id, p_event.position)


func _zoom_at(p_mouse_position: Vector2, p_delta: float) -> void:
	var old_zoom := zoom
	zoom = clampf(zoom + p_delta, 0.45, 1.9)
	if is_equal_approx(old_zoom, zoom):
		return
	view_offset = p_mouse_position - (p_mouse_position - view_offset) * (zoom / old_zoom)
	queue_redraw()


func _node_at(p_position: Vector2) -> String:
	for node_id in _node_rects:
		if (_node_rects[node_id] as Rect2).has_point(p_position):
			return node_id
	return ""
