extends Control
## 天象预报条：横轴为未来天数，按温度与辐射严酷度着色；尾部 30% 渐隐为低置信，尽头之后标为未知「?」。

const SkyModelScript = preload("res://scripts/sim/sky_model.gd")

var _forecast: Dictionary = {}
var _hover_x: float = -1.0


func _ready() -> void:
	custom_minimum_size = Vector2(440, 28)
	mouse_filter = Control.MOUSE_FILTER_STOP
	mouse_exited.connect(func() -> void:
		_hover_x = -1.0
		tooltip_text = ""
		queue_redraw()
	)


func set_forecast(p_forecast: Dictionary) -> void:
	_forecast = p_forecast
	queue_redraw()


func _gui_input(p_event: InputEvent) -> void:
	if p_event is InputEventMouseMotion:
		_hover_x = (p_event as InputEventMouseMotion).position.x
		_update_tooltip()
		queue_redraw()


func _update_tooltip() -> void:
	var avail := int(_forecast.get("available", 0))
	var horizon := int(_forecast.get("nominal_horizon", 0))
	var source := str(_forecast.get("source", "无预报"))
	if bool(_forecast.get("calendar_broken", false)):
		tooltip_text = "历法在乱纪元彻底失效！请研究「望远镜」或「天体力学」建立实测预报。"
		return
	if avail <= 0 or horizon <= 0:
		tooltip_text = "当前预报能力：%s（0 天）。研究「仰望星空」或「望远镜」开启预报。" % source
		return
	var span_days := maxf(float(mini(horizon, 400)), 60.0)
	var frac := clampf(_hover_x / maxf(1.0, size.x), 0.0, 1.0)
	var day_offset := int(roundf(frac * span_days))
	if day_offset >= avail:
		tooltip_text = "+%d 天：超出当前预报尽头（%s：%d 天）" % [day_offset + 1, source, horizon]
		return
	var temps: Array = _forecast.get("temperatures", [])
	var rads: Array = _forecast.get("radiations", [])
	var lights: Array = _forecast.get("lights", [])
	var tides: Array = _forecast.get("tides", [])
	var sevs: Array = _forecast.get("severities", [])
	var chs: Array = _forecast.get("chaotic", [])
	var t := float(temps[day_offset])
	var r := float(rads[day_offset])
	var l := float(lights[day_offset]) * 100.0 if day_offset < lights.size() else 100.0
	var td := float(tides[day_offset]) if day_offset < tides.size() else 1.0
	var s := float(sevs[day_offset])
	var conf := "低置信" if float(day_offset) >= float(avail) * 0.7 else "可信"
	var cha_txt := "（乱纪元）" if bool(chs[day_offset]) else "（恒纪元）"
	var extra := _format_hazard_tooltip()
	tooltip_text = "+%d 天 %s · 预计 %.1f°C · 光照 %.0f%% · 辐射 %.2f · 潮汐 %.1fx · 严酷 %.2f（%s，%s）%s" % [
		day_offset + 1, cha_txt, t, l, r, td, s, conf, source, extra
	]


func _draw() -> void:
	var rect := Rect2(Vector2.ZERO, size)
	draw_rect(rect, Color(0.05, 0.08, 0.14, 0.92), true)

	var font: Font = get_theme_font("font", "Label")
	if font == null:
		font = ThemeDB.fallback_font
	var fsize := 13
	var baseline_y := (size.y + font.get_ascent(fsize) - font.get_descent(fsize)) * 0.5
	if bool(_forecast.get("calendar_broken", false)):
		draw_rect(rect, Color(0.45, 0.14, 0.12, 0.72), true)
		draw_string(font, Vector2(10, baseline_y), "⚠ 历法失效（乱纪元）— 需研究望远镜/天体力学", HORIZONTAL_ALIGNMENT_LEFT, size.x - 16, fsize, Color(1.0, 0.84, 0.58))
		draw_rect(rect, Color(0.95, 0.36, 0.28, 0.85), false, 1.0)
		return

	var avail := int(_forecast.get("available", 0))
	var horizon := int(_forecast.get("nominal_horizon", 0))
	if avail <= 0 or horizon <= 0:
		draw_string(font, Vector2(10, baseline_y), "无预报 · 未知天象  ?  ?  ?", HORIZONTAL_ALIGNMENT_LEFT, size.x - 16, fsize, Color(0.66, 0.75, 0.89))
		draw_rect(rect, Color(0.24, 0.36, 0.54, 0.75), false, 1.0)
		return

	var span_days := maxf(float(mini(horizon, 400)), 60.0)
	var known_w := size.x * clampf(float(avail) / span_days, 0.0, 1.0)
	var temps: Array = _forecast.get("temperatures", [])
	var rads: Array = _forecast.get("radiations", [])
	var step_px := maxf(2.0, known_w / float(avail))

	for i in avail:
		var x0 := (float(i) / span_days) * size.x
		var x1 := minf(known_w, x0 + step_px + 0.5)
		var col := _climate_color(float(temps[i]), float(rads[i]))
		if float(i) >= float(avail) * 0.7:
			var fade := (float(i) - float(avail) * 0.7) / maxf(1.0, float(avail) * 0.3)
			col.a = lerpf(0.95, 0.32, fade)
		draw_rect(Rect2(x0, 2.0, maxf(1.0, x1 - x0), size.y - 4.0), col, true)

	# 天体危机雷达竖标（行星撞星 / 恒星融合 / 双星耀斑 / 引力逃逸）
	var fdays: Array = _forecast.get("days", [])
	if not fdays.is_empty():
		var today_num := int(fdays[0]) - 1
		var cat_day := int(_forecast.get("catastrophe_day", -1))
		if cat_day > today_num:
			var cx := clampf((float(cat_day - today_num) / span_days) * size.x, 4.0, size.x - 4.0)
			draw_line(Vector2(cx, 0.0), Vector2(cx, size.y), Color(1.0, 0.24, 0.22, 0.98), 2.5)
			draw_string(font, Vector2(maxf(4.0, cx - 22.0), baseline_y), "☄撞星", HORIZONTAL_ALIGNMENT_LEFT, 56.0, 12, Color(1.0, 0.92, 0.88))
		var mer_day := int(_forecast.get("merger_day", -1))
		if mer_day > today_num:
			var mx := clampf((float(mer_day - today_num) / span_days) * size.x, 4.0, size.x - 4.0)
			draw_line(Vector2(mx, 0.0), Vector2(mx, size.y), Color(0.95, 0.42, 1.0, 0.96), 2.5)
			draw_string(font, Vector2(maxf(4.0, mx - 22.0), baseline_y), "☢融合", HORIZONTAL_ALIGNMENT_LEFT, 56.0, 12, Color(1.0, 0.86, 1.0))
		var flr_day := int(_forecast.get("flare_day", -1))
		if flr_day > today_num:
			var fx := clampf((float(flr_day - today_num) / span_days) * size.x, 4.0, size.x - 4.0)
			draw_line(Vector2(fx, 1.0), Vector2(fx, size.y - 1.0), Color(1.0, 0.78, 0.24, 0.90), 2.0)

	# 预报尽头分割线与未知区域
	if known_w < size.x - 2.0:
		draw_line(Vector2(known_w, 1.0), Vector2(known_w, size.y - 1.0), Color(0.86, 0.92, 1.0, 0.75), 1.5)
		draw_string(font, Vector2(known_w + 8.0, baseline_y), "?", HORIZONTAL_ALIGNMENT_LEFT, size.x - known_w - 8.0, fsize, Color(0.72, 0.80, 0.92))

	# 悬停竖线
	if _hover_x >= 0.0 and _hover_x <= size.x:
		draw_line(Vector2(_hover_x, 0.0), Vector2(_hover_x, size.y), Color(1.0, 1.0, 1.0, 0.85), 1.5)

	draw_rect(rect, Color(0.28, 0.44, 0.66, 0.85), false, 1.0)


func _format_hazard_tooltip() -> String:
	var fdays: Array = _forecast.get("days", [])
	if fdays.is_empty():
		return ""
	var today_num := int(fdays[0]) - 1
	var bits: Array[String] = []
	var cat_day := int(_forecast.get("catastrophe_day", -1))
	if cat_day > today_num:
		bits.append("☄ 预警：+%d 天母星将撞击「%s」！" % [cat_day - today_num, str(_forecast.get("catastrophe_star", "恒星"))])
	var mer_day := int(_forecast.get("merger_day", -1))
	if mer_day > today_num:
		bits.append("☢ 预警：+%d 天发生恒星正面碰撞（%s）！" % [mer_day - today_num, str(_forecast.get("merger_label", ""))])
	var flr_day := int(_forecast.get("flare_day", -1))
	if flr_day > today_num:
		bits.append("☀ 预警：+%d 天双星潮汐耀斑爆发" % (flr_day - today_num))
	var ej_day := int(_forecast.get("ejection_day", -1))
	if ej_day > today_num:
		bits.append("🌌 +%d 天达到星际跃迁逃逸阈值" % (ej_day - today_num))
	return "" if bits.is_empty() else ("\n" + "\n".join(bits))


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
