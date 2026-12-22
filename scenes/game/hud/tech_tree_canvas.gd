extends Control
## Core Design v3 15 节点无环实证科技树画布（L0→L5 · 科研所消费科技包推进研发）

const UIStyleKitScript = preload("res://scripts/ui/ui_style_kit.gd")

const CARD_W := 230.0
const CARD_H := 162.0
const COL_GAP := 32.0
const ROW_GAP := 12.0
const PAD_X := 18.0
const PAD_TOP := 36.0

var _node_rects: Dictionary = {}
var _edges: Array = []
var _col_count: int = 1


func build_tree(p_on_select: Callable) -> void:
	for c in get_children():
		remove_child(c)
		c.queue_free()
	_node_rects.clear()
	_edges.clear()
	if GameState.sim == null or GameState.data == null:
		return

	var depth_of: Dictionary = {}
	var order: Array = GameState.data.tech_order
	for _pass in order.size() + 2:
		for tid in order:
			var td := GameState.data.get_tech(tid)
			var d := 0
			for p in td.get("prereqs", []):
				d = maxi(d, int(depth_of.get(str(p), 0)) + 1)
			depth_of[tid] = d

	var cols: Dictionary = {}
	var max_col := 0
	for tid in order:
		var cidx := int(depth_of.get(tid, 0))
		max_col = maxi(max_col, cidx)
		if not cols.has(cidx):
			cols[cidx] = []
		(cols[cidx] as Array).append(tid)
	_col_count = max_col + 1

	var max_rows := 1
	for cidx in _col_count:
		var arr: Array = cols.get(cidx, [])
		max_rows = maxi(max_rows, arr.size())

	var total_w := PAD_X * 2.0 + 24.0 + float(_col_count) * CARD_W + float(maxi(0, _col_count - 1)) * COL_GAP
	var total_h := PAD_TOP + 18.0 + float(max_rows) * CARD_H + float(maxi(0, max_rows - 1)) * ROW_GAP
	custom_minimum_size = Vector2(total_w, total_h)

	for cidx in _col_count:
		var arr: Array = cols.get(cidx, [])
		var col_h := float(arr.size()) * CARD_H + float(maxi(0, arr.size() - 1)) * ROW_GAP
		var start_y := PAD_TOP + (maxf(0.0, (minf(total_h - PAD_TOP - 18.0, 360.0) - col_h) * 0.5) if arr.size() == 1 else 0.0)
		var x := PAD_X + float(cidx) * (CARD_W + COL_GAP)
		for ridx in arr.size():
			var tid := str(arr[ridx])
			var y := start_y + float(ridx) * (CARD_H + ROW_GAP)
			var rect := Rect2(x, y, CARD_W, CARD_H)
			_node_rects[tid] = rect
			_add_tech_node_card(tid, rect, p_on_select)

	for tid_v in order:
		var tid := str(tid_v)
		var td := GameState.data.get_tech(tid)
		var to_done: bool = GameState.sim.unlocked_techs.has(tid)
		for p in td.get("prereqs", []):
			var pid := str(p)
			if not _node_rects.has(pid) or not _node_rects.has(tid):
				continue
			var from_done: bool = GameState.sim.unlocked_techs.has(pid)
			var ecol := Color(0.24, 0.34, 0.48, 0.72)
			var ew := 2.0
			if from_done and to_done:
				ecol = Color(0.24, 0.90, 0.62, 0.95)
				ew = 3.0
			elif from_done:
				ecol = Color(0.32, 0.84, 1.0, 0.92)
				ew = 2.6
			_edges.append({"from": pid, "to": tid, "col": ecol, "w": ew})

	queue_redraw()


func _add_tech_node_card(p_tid: String, p_rect: Rect2, p_on_select: Callable) -> void:
	var td := GameState.data.get_tech(p_tid)
	var done: bool = GameState.sim.unlocked_techs.has(p_tid)
	var is_active: bool = GameState.sim.active_research_id == p_tid
	var prereq_ok := true
	for pr in td.get("prereqs", []):
		if not GameState.sim.unlocked_techs.has(str(pr)):
			prereq_ok = false
			break

	var accent := UIStyleKitScript.COLOR_EMERALD if done else (UIStyleKitScript.COLOR_CYAN if is_active else (UIStyleKitScript.COLOR_AMBER if prereq_ok else Color(0.25, 0.33, 0.45, 0.85)))
	var bg := Color(0.05, 0.13, 0.11, 0.95) if done else (Color(0.07, 0.14, 0.24, 0.96) if is_active else (Color(0.055, 0.095, 0.16, 0.94) if prereq_ok else Color(0.04, 0.06, 0.10, 0.90)))

	var card := PanelContainer.new()
	card.position = p_rect.position
	card.size = p_rect.size
	card.custom_minimum_size = p_rect.size
	card.add_theme_stylebox_override("panel", UIStyleKitScript.make_card_style(accent, bg, 4))

	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 3)
	card.add_child(vb)

	var prefix := "✓ " if done else ("▶ " if is_active else ("◇ " if prereq_ok else "× "))
	var nm := Label.new()
	nm.text = prefix + str(td.get("name", p_tid))
	nm.add_theme_font_size_override("font_size", 14)
	nm.add_theme_color_override("font_color", accent if (done or is_active) else UIStyleKitScript.COLOR_TEXT)
	nm.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	vb.add_child(nm)

	var cost_row := HFlowContainer.new()
	cost_row.add_theme_constant_override("h_separation", 4)
	cost_row.add_theme_constant_override("v_separation", 3)
	var cost_dict: Dictionary = td.get("cost", {})
	var paid: Dictionary = GameState.sim.research_progress.get(p_tid, {})
	var tot_need := 0.0
	var tot_paid := 0.0
	for rid in cost_dict:
		var need := float(cost_dict[rid])
		var have_p := minf(need, float(paid.get(rid, 0.0)))
		tot_need += need
		tot_paid += have_p
		var rdef := GameState.data.get_resource(str(rid))
		var short_nm := str(rdef.get("name", rid)).substr(0, 4)
		var rc := Color.html(str(rdef.get("color", "#6de8ff")))
		cost_row.add_child(UIStyleKitScript.make_badge("%s %.0f/%.0f" % [short_nm, need if done else have_p, need], rc, 12))
	vb.add_child(cost_row)

	if not done and tot_paid > 0.01 and tot_need > 0.01:
		var pb := ProgressBar.new()
		pb.max_value = tot_need
		pb.value = tot_paid
		pb.show_percentage = false
		pb.custom_minimum_size = Vector2(0, 6)
		vb.add_child(pb)

	var eff := Label.new()
	eff.text = str(td.get("effect", ""))
	eff.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	eff.add_theme_font_size_override("font_size", 11)
	eff.add_theme_color_override("font_color", Color(0.82, 0.88, 0.96))
	eff.size_flags_vertical = Control.SIZE_EXPAND_FILL
	eff.clip_text = true
	vb.add_child(eff)

	if done:
		var tag := Label.new()
		tag.text = "✓ 全局已解锁"
		tag.add_theme_font_size_override("font_size", 13)
		tag.add_theme_color_override("font_color", UIStyleKitScript.COLOR_EMERALD)
		vb.add_child(tag)
	else:
		var btn := Button.new()
		btn.text = "正在研发中…" if is_active else ("设为研发目标" if prereq_ok else "需先完成前置科技")
		btn.disabled = is_active or not prereq_ok
		if prereq_ok and not is_active:
			UIStyleKitScript.apply_button_accent(btn, UIStyleKitScript.COLOR_CYAN, 0.30, 8.0, 4.0, 13)
		else:
			UIStyleKitScript.apply_compact_button(btn, 13, 8.0, 4.0)
		btn.pressed.connect(func(): p_on_select.call(p_tid))
		vb.add_child(btn)

	add_child(card)


func _draw() -> void:
	var font := get_theme_font("font", "Label")
	if font == null:
		font = ThemeDB.fallback_font

	var col_titles := [
		"L1a · 测绘冶金",
		"L1b/c · 水利光学",
		"L2a/b · 电气化工",
		"L2c/d · 制冷电子",
		"L3 · 无线铁路核基",
		"L4a/b · 核能芯片",
		"L4c · 轨道航天",
		"L5 · 行星终局",
	]
	for cidx in _col_count:
		var x := PAD_X + float(cidx) * (CARD_W + COL_GAP) - 10.0
		var lane_rect := Rect2(x, 6.0, CARD_W + 20.0, size.y - 12.0)
		var lane_bg := Color(0.08, 0.13, 0.21, 0.28) if cidx % 2 == 0 else Color(0.05, 0.09, 0.16, 0.16)
		draw_rect(lane_rect, lane_bg, true)
		var title: String = str(col_titles[cidx]) if cidx < col_titles.size() else ("层级 %d" % (cidx + 1))
		draw_string(font, Vector2(x + 12.0, 26.0), title, HORIZONTAL_ALIGNMENT_LEFT, CARD_W, 14, Color(0.58, 0.78, 0.96, 0.90))

	for edge in _edges:
		var r_from: Rect2 = _node_rects[edge["from"]]
		var r_to: Rect2 = _node_rects[edge["to"]]
		var col: Color = edge["col"]
		var w: float = float(edge["w"])
		var p_start := Vector2(r_from.end.x, r_from.position.y + r_from.size.y * 0.5)
		var p_end := Vector2(r_to.position.x, r_to.position.y + r_to.size.y * 0.5)
		var mid_x := (p_start.x + p_end.x) * 0.5
		if absf(p_start.y - p_end.y) < 4.0:
			draw_line(p_start, p_end - Vector2(6.0, 0.0), col, w, true)
		else:
			var p1 := Vector2(mid_x, p_start.y)
			var p2 := Vector2(mid_x, p_end.y)
			draw_line(p_start, p1, col, w, true)
			draw_line(p1, p2, col, w, true)
			draw_line(p2, p_end - Vector2(6.0, 0.0), col, w, true)
		draw_circle(p_start, 3.5, col)
		var arrow := PackedVector2Array([
			p_end,
			p_end + Vector2(-8.0, -4.5),
			p_end + Vector2(-8.0, 4.5),
		])
		draw_colored_polygon(arrow, col)
