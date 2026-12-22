extends Control
## Core Design v3 区域温度预报扇形图画布（§6.3 & §7.3）：
## 基于 8 轨集合预报绘制单区域的 90% 概率扇面（p05~p95）、50% 概率扇面（p25~p75）、中位温度曲线，
## 以及舒适带（5~35°C）、人体伤亡红线（-15°C / +45°C）与干体高温红线（+70°C）。

var _fan: Dictionary = {}
var _region_name: String = ""
var _hover_idx: int = -1


func _ready() -> void:
	custom_minimum_size = Vector2(760, 260)
	mouse_filter = Control.MOUSE_FILTER_STOP
	mouse_exited.connect(func():
		_hover_idx = -1
		tooltip_text = ""
		queue_redraw()
	)


func set_fan_data(p_region_name: String, p_fan: Dictionary) -> void:
	_region_name = p_region_name
	_fan = p_fan
	queue_redraw()


func _gui_input(p_event: InputEvent) -> void:
	if p_event is InputEventMouseMotion:
		var days: Array = _fan.get("days", [])
		if days.is_empty():
			return
		var pad_l := 52.0
		var w := maxf(10.0, size.x - pad_l - 20.0)
		var mx := (p_event as InputEventMouseMotion).position.x - pad_l
		var frac := clampf(mx / w, 0.0, 1.0)
		var n := mini(60, days.size())
		_hover_idx = clampi(int(roundf(frac * float(maxi(1, n - 1)))), 0, n - 1)
		var med: Array = _fan.get("median", [])
		var p25: Array = _fan.get("p25", [])
		var p75: Array = _fan.get("p75", [])
		var p05: Array = _fan.get("p05", [])
		var p95: Array = _fan.get("p95", [])
		if _hover_idx < med.size():
			tooltip_text = "%s · 第 %d 天（+%d 天）\n中位 %.1f°C · 50%% 区间 %.1f~%.1f°C · 90%% 区间 %.1f~%.1f°C" % [
				_region_name, int(days[_hover_idx]), _hover_idx + 1,
				float(med[_hover_idx]), float(p25[_hover_idx]), float(p75[_hover_idx]),
				float(p05[_hover_idx]), float(p95[_hover_idx])
			]
		queue_redraw()


func _draw() -> void:
	var rect := Rect2(Vector2.ZERO, size)
	draw_rect(rect, Color(0.04, 0.065, 0.115, 0.96), true)
	draw_rect(rect, Color(0.24, 0.42, 0.64, 0.72), false, 1.2)
	var font := get_theme_font("font", "Label")
	if font == null:
		font = ThemeDB.fallback_font

	var med: Array = _fan.get("median", [])
	var n := mini(60, med.size())
	if n < 2:
		draw_string(font, Vector2(24, size.y * 0.5), "暂无可用区域温度预报（需研发「玻璃与光学天文」并建成联网望远镜）", HORIZONTAL_ALIGNMENT_LEFT, size.x - 48, 16, Color(0.68, 0.78, 0.92))
		return

	var p25: Array = _fan.get("p25", med)
	var p75: Array = _fan.get("p75", med)
	var p05: Array = _fan.get("p05", med)
	var p95: Array = _fan.get("p95", med)

	var pad_l := 52.0
	var pad_r := 20.0
	var pad_t := 22.0
	var pad_b := 28.0
	var plot_w := maxf(20.0, size.x - pad_l - pad_r)
	var plot_h := maxf(20.0, size.y - pad_t - pad_b)

	var min_t := -60.0
	var max_t := 90.0
	for i in n:
		min_t = minf(min_t, float(p05[i]) - 8.0)
		max_t = maxf(max_t, float(p95[i]) + 8.0)
	min_t = clampf(min_t, -160.0, -25.0)
	max_t = clampf(max_t, 55.0, 220.0)

	var map_y := func(t: float) -> float:
		var frac := clampf((t - min_t) / maxf(1.0, max_t - min_t), 0.0, 1.0)
		return pad_t + (1.0 - frac) * plot_h

	# 舒适带 5..35°C 背景
	var y_35: float = map_y.call(35.0)
	var y_05: float = map_y.call(5.0)
	draw_rect(Rect2(pad_l, y_35, plot_w, maxf(2.0, y_05 - y_35)), Color(0.18, 0.68, 0.44, 0.14), true)

	# 参考温度横线
	for ref_item in [[-40.0, Color(0.32, 0.72, 1.0, 0.55), "-40°C"], [-15.0, Color(0.45, 0.78, 0.98, 0.36), "-15°C"], [0.0, Color(0.75, 0.85, 0.96, 0.32), "0°C"], [45.0, Color(1.0, 0.62, 0.24, 0.42), "+45°C"], [70.0, Color(1.0, 0.28, 0.24, 0.58), "+70°C 干体红线"]]:
		var rt: float = ref_item[0]
		if rt < min_t or rt > max_t:
			continue
		var ry: float = map_y.call(rt)
		draw_line(Vector2(pad_l, ry), Vector2(pad_l + plot_w, ry), ref_item[1], 1.0)
		draw_string(font, Vector2(6, ry + 4), str(ref_item[2]), HORIZONTAL_ALIGNMENT_LEFT, 120, 11, ref_item[1])

	# 绘制 90% 概率扇面（淡青蓝）与 50% 概率扇面（亮青）
	var poly90 := PackedVector2Array()
	var poly50 := PackedVector2Array()
	var med_pts := PackedVector2Array()
	for i in n:
		var x := pad_l + (float(i) / float(n - 1)) * plot_w
		poly90.append(Vector2(x, map_y.call(float(p95[i]))))
		poly50.append(Vector2(x, map_y.call(float(p75[i]))))
		med_pts.append(Vector2(x, map_y.call(float(med[i]))))
	for i in range(n - 1, -1, -1):
		var x := pad_l + (float(i) / float(n - 1)) * plot_w
		poly90.append(Vector2(x, map_y.call(float(p05[i]))))
		poly50.append(Vector2(x, map_y.call(float(p25[i]))))

	draw_colored_polygon(poly90, Color(0.32, 0.68, 1.0, 0.20))
	draw_colored_polygon(poly50, Color(0.30, 0.86, 1.0, 0.34))
	draw_polyline(med_pts, Color(0.96, 0.99, 1.0, 0.95), 2.2, true)

	# X 轴天刻度
	for step_d in [0, 10, 20, 30, 45, 59]:
		if step_d >= n:
			continue
		var x := pad_l + (float(step_d) / float(n - 1)) * plot_w
		draw_line(Vector2(x, pad_t), Vector2(x, pad_t + plot_h), Color(0.30, 0.42, 0.58, 0.22), 1.0)
		draw_string(font, Vector2(x - 14, size.y - 8), "+%dd" % (step_d + 1), HORIZONTAL_ALIGNMENT_LEFT, 48, 12, Color(0.72, 0.82, 0.94))

	if _hover_idx >= 0 and _hover_idx < n:
		var hx := pad_l + (float(_hover_idx) / float(n - 1)) * plot_w
		draw_line(Vector2(hx, pad_t), Vector2(hx, pad_t + plot_h), Color(1.0, 1.0, 1.0, 0.75), 1.5)
		draw_circle(med_pts[_hover_idx], 4.0, Color(1.0, 0.92, 0.42))
