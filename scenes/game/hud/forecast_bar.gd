extends Control
## Core Design v3 顶部紧凑集合预报条（8 条真实噪声轨 · 点击打开完整区域温度扇形图与危险日历）

signal clicked()

const SkyModelScript = preload("res://scripts/sim/sky_model.gd")

var _forecast: Dictionary = {}
var _hover_x: float = -1.0


func _ready() -> void:
	custom_minimum_size = Vector2(160, 26)
	mouse_filter = Control.MOUSE_FILTER_STOP
	mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	mouse_exited.connect(func() -> void:
		_hover_x = -1.0
		tooltip_text = ""
		queue_redraw()
	)


func set_forecast(p_forecast: Dictionary) -> void:
	_forecast = p_forecast
	queue_redraw()


func _gui_input(p_event: InputEvent) -> void:
	if p_event is InputEventMouseButton:
		var mb := p_event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_LEFT and mb.pressed:
			clicked.emit()
			accept_event()
	elif p_event is InputEventMouseMotion:
		_hover_x = (p_event as InputEventMouseMotion).position.x
		_update_tooltip()
		queue_redraw()


func _update_tooltip() -> void:
	if bool(_forecast.get("locked", false)):
		tooltip_text = "无轨道观测数据：研发「玻璃与光学天文」并建成联网望远镜后解锁（点击查看预报面板）"
		return
	var avail := int(_forecast.get("available", 0))
	if avail <= 0:
		tooltip_text = "等待望远镜实测恒星位置以建立 8 轨集合预报……"
		return
	var frac := clampf(_hover_x / maxf(1.0, size.x), 0.0, 1.0)
	var idx := clampi(int(roundf(frac * float(avail - 1))), 0, avail - 1)
	var temps: Array = _forecast.get("temperatures", [])
	var t_mins: Array = _forecast.get("temp_mins", [])
	var t_maxs: Array = _forecast.get("temp_maxs", [])
	var spreads: Array = _forecast.get("spreads", [])
	var rads: Array = _forecast.get("radiations", [])
	var sp := float(spreads[idx]) if idx < spreads.size() else 0.0
	var conf := "较可靠" if sp < 0.8 else ("开始发散" if sp < 1.8 else "混沌发散")
	var age_txt := "空间实时追踪" if int(_forecast.get("obs_stage", 0)) >= 2 else ("上次锁定 %.1f 天前" % float(_forecast.get("age_days", 0.0)))
	tooltip_text = "+%d 天 · 均值 %.1f°C（8 轨 %.1f~%.1f°C）· 辐射 %.2f mSv/h · %s\n%s · %s（点击展开区域温度扇形图）" % [
		idx + 1, float(temps[idx]),
		float(t_mins[idx]) if idx < t_mins.size() else float(temps[idx]),
		float(t_maxs[idx]) if idx < t_maxs.size() else float(temps[idx]),
		float(rads[idx]), conf, age_txt, str(_forecast.get("reliable_text", ""))
	]


func _draw() -> void:
	var rect := Rect2(Vector2.ZERO, size)
	draw_rect(rect, Color(0.05, 0.08, 0.14, 0.92), true)
	var font: Font = get_theme_font("font", "Label")
	if font == null:
		font = ThemeDB.fallback_font
	if bool(_forecast.get("locked", false)):
		draw_string(font, Vector2(6, 18), "无望远镜 · 点击查天象", HORIZONTAL_ALIGNMENT_LEFT, size.x - 10, 12, Color(0.62, 0.72, 0.86))
		draw_rect(rect, Color(0.24, 0.34, 0.50, 0.78), false, 1.0)
		return
	var avail := int(_forecast.get("available", 0))
	if avail <= 0:
		draw_string(font, Vector2(6, 18), "等待望远镜锁定…", HORIZONTAL_ALIGNMENT_LEFT, size.x - 10, 12, Color(0.7, 0.8, 0.95))
		draw_rect(rect, Color(0.28, 0.44, 0.66, 0.85), false, 1.0)
		return

	var temps: Array = _forecast.get("temperatures", [])
	var rads: Array = _forecast.get("radiations", [])
	var spreads: Array = _forecast.get("spreads", [])
	var step_px := size.x / float(maxi(1, avail))
	for i in avail:
		var x0 := float(i) * step_px
		var col := _climate_color(float(temps[i]), float(rads[i]))
		var sp := float(spreads[i]) if i < spreads.size() else 0.0
		col.a = clampf(0.92 - sp * 0.24, 0.18, 0.92)
		draw_rect(Rect2(x0, 2.0, maxf(1.2, step_px + 0.4), size.y - 4.0), col, true)
		if sp >= 1.0:
			draw_rect(Rect2(x0, 2.0, maxf(1.2, step_px), size.y - 4.0), Color(0.76, 0.62, 1.0, clampf((sp - 0.8) * 0.14, 0.0, 0.4)), true)

	var rel_txt := str(_forecast.get("reliable_text", ""))
	draw_string(font, Vector2(6, 18), rel_txt, HORIZONTAL_ALIGNMENT_LEFT, size.x - 12, 12, Color(0.96, 0.99, 1.0, 0.94))
	if _hover_x >= 0.0 and _hover_x <= size.x:
		draw_line(Vector2(_hover_x, 0.0), Vector2(_hover_x, size.y), Color(1.0, 1.0, 1.0, 0.85), 1.5)
	draw_rect(rect, Color(0.28, 0.44, 0.66, 0.85), false, 1.0)


static func _climate_color(p_temp: float, p_rad: float) -> Color:
	var sev: Dictionary = SkyModelScript.severity_of(p_temp, p_rad)
	var s := float(sev["severity"])
	if s <= 0.0:
		return Color(0.22, 0.76, 0.52, 0.92)
	match str(sev["dominant"]):
		"cold":
			return Color(0.26, 0.62, 0.96, 0.92).lerp(Color(0.55, 0.84, 1.0, 0.95), clampf(s, 0.0, 1.0))
		"heat":
			return Color(0.96, 0.66, 0.20, 0.92).lerp(Color(0.96, 0.24, 0.18, 0.95), clampf(s, 0.0, 1.0))
		"radiation":
			return Color(0.72, 0.36, 0.96, 0.92)
	return Color(0.22, 0.76, 0.52, 0.92)
