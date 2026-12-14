extends Control
## v2.0 实证驱动多维科技树画布（无时代硬门禁 · 正交依赖连线）：
## - 按前置依赖 DAG 自动拓扑分列（左 → 右），同列按领域重心排序零交叉；
## - 完整适配 12 个前中期实证科技 + 后期终局巨构预览，右侧留足滚动安全边距杜绝卡片裁切；
## - 每个节点清晰展示 6 种多维实证科技包消耗、解锁建筑与网络自动化阶段升级。

const UIStyleKitScript = preload("res://scripts/ui/ui_style_kit.gd")

const CARD_W := 242.0
const CARD_H := 214.0
const COL_GAP := 48.0
const ROW_GAP := 26.0
const PAD_X := 24.0
const PAD_TOP := 46.0

var _node_rects: Dictionary = {}
var _edges: Array = []
var _col_count: int = 1


func build_tree(p_on_unlock: Callable) -> void:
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
			var prs: Array = td.get("prereqs", [])
			var d := 0
			for p in prs:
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

	var row_of: Dictionary = {}
	var max_rows := 1
	for cidx in _col_count:
		var arr: Array = cols.get(cidx, [])
		if cidx > 0:
			arr.sort_custom(func(a, b):
				var pa: Array = GameState.data.get_tech(str(a)).get("prereqs", [])
				var pb: Array = GameState.data.get_tech(str(b)).get("prereqs", [])
				var ya := 0.0
				for p in pa: ya += float(row_of.get(str(p), 0))
				ya /= float(maxi(1, pa.size()))
				var yb := 0.0
				for p in pb: yb += float(row_of.get(str(p), 0))
				yb /= float(maxi(1, pb.size()))
				return ya < yb
			)
		max_rows = maxi(max_rows, arr.size())
		for ridx in arr.size():
			row_of[str(arr[ridx])] = ridx

	var total_w := PAD_X * 2.0 + 36.0 + float(_col_count) * CARD_W + float(maxi(0, _col_count - 1)) * COL_GAP
	var total_h := PAD_TOP + 28.0 + float(max_rows) * CARD_H + float(maxi(0, max_rows - 1)) * ROW_GAP
	custom_minimum_size = Vector2(total_w, total_h)

	for cidx in _col_count:
		var arr: Array = cols.get(cidx, [])
		var col_h := float(arr.size()) * CARD_H + float(maxi(0, arr.size() - 1)) * ROW_GAP
		var start_y := PAD_TOP + maxf(0.0, (total_h - PAD_TOP - 28.0 - col_h) * 0.5)
		var x := PAD_X + float(cidx) * (CARD_W + COL_GAP)
		for ridx in arr.size():
			var tid := str(arr[ridx])
			var y := start_y + float(ridx) * (CARD_H + ROW_GAP)
			var rect := Rect2(x, y, CARD_W, CARD_H)
			_node_rects[tid] = rect
			_add_tech_node_card(tid, rect, p_on_unlock)

	for tid_v in order:
		var tid := str(tid_v)
		var td := GameState.data.get_tech(tid)
		var to_done: bool = tid in GameState.sim.unlocked_techs
		for p in td.get("prereqs", []):
			var pid := str(p)
			if not _node_rects.has(pid) or not _node_rects.has(tid):
				continue
			var from_done: bool = pid in GameState.sim.unlocked_techs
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


func _add_tech_node_card(p_tid: String, p_rect: Rect2, p_on_unlock: Callable) -> void:
	var td := GameState.data.get_tech(p_tid)
	var done := p_tid in GameState.sim.unlocked_techs
	var chk := GameState.sim.can_unlock_tech(p_tid)
	var prereq_ok := true
	for pr in td.get("prereqs", []):
		if not (str(pr) in GameState.sim.unlocked_techs):
			prereq_ok = false
			break

	var accent := UIStyleKitScript.COLOR_EMERALD if done else (UIStyleKitScript.COLOR_CYAN if chk["ok"] else (UIStyleKitScript.COLOR_AMBER if prereq_ok else Color(0.25, 0.33, 0.45, 0.85)))
	var bg := Color(0.05, 0.13, 0.11, 0.95) if done else (Color(0.06, 0.11, 0.19, 0.96) if prereq_ok else Color(0.045, 0.065, 0.105, 0.92))

	var card := PanelContainer.new()
	card.position = p_rect.position
	card.size = p_rect.size
	card.custom_minimum_size = p_rect.size
	card.add_theme_stylebox_override("panel", UIStyleKitScript.make_card_style(accent, bg, 4))

	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 5)
	card.add_child(vb)

	var status_prefix := "✓ " if done else ("◎ " if bool(chk["ok"]) else ("◇ " if prereq_ok else "× "))
	var nm := Label.new()
	nm.text = status_prefix + str(td.get("name", p_tid))
	nm.add_theme_font_size_override("font_size", 16)
	nm.add_theme_color_override("font_color", accent if (done or bool(chk["ok"])) else UIStyleKitScript.COLOR_TEXT)
	nm.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	vb.add_child(nm)

	var cost_row := HFlowContainer.new()
	cost_row.add_theme_constant_override("h_separation", 4)
	cost_row.add_theme_constant_override("v_separation", 3)
	var cost_dict: Dictionary = td.get("cost", {})
	for rid in cost_dict:
		var need := float(cost_dict[rid])
		var have := float(GameState.sim.resources.get(rid, 0.0))
		var rdef := GameState.data.get_resource(str(rid))
		var short_nm := str(rdef.get("name", rid)).substr(0, 4)
		var rc := Color.html(str(rdef.get("color", "#6de8ff")))
		if not done and have < need:
			rc = rc.lerp(UIStyleKitScript.COLOR_CORAL, 0.45)
		cost_row.add_child(UIStyleKitScript.make_badge("%s %.0f" % [short_nm, need], rc, 13))
	vb.add_child(cost_row)

	var eff := Label.new()
	eff.text = str(td.get("effect", ""))
	eff.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	eff.add_theme_font_size_override("font_size", 13)
	eff.add_theme_color_override("font_color", Color(0.82, 0.88, 0.96))
	eff.size_flags_vertical = Control.SIZE_EXPAND_FILL
	eff.clip_text = true
	vb.add_child(eff)

	if done:
		var tag := Label.new()
		tag.text = "✓ 已完成研发"
		tag.add_theme_font_size_override("font_size", 13)
		tag.add_theme_color_override("font_color", UIStyleKitScript.COLOR_EMERALD)
		vb.add_child(tag)
	else:
		var btn := Button.new()
		btn.text = "投入科技包解锁" if bool(chk["ok"]) else ("需前置科技" if not prereq_ok else "科技包不足")
		btn.disabled = not bool(chk["ok"])
		btn.tooltip_text = str(chk.get("reason", ""))
		if bool(chk["ok"]):
			UIStyleKitScript.apply_button_accent(btn, UIStyleKitScript.COLOR_CYAN, 0.30, 8.0, 4.0, 13)
		else:
			UIStyleKitScript.apply_compact_button(btn, 13, 8.0, 4.0)
		btn.pressed.connect(func(): p_on_unlock.call(p_tid))
		vb.add_child(btn)

	add_child(card)


func _draw() -> void:
	var font := get_theme_font("font", "Label")
	if font == null:
		font = ThemeDB.fallback_font

	var col_titles := [
		"I · 测温与土木",
		"II · 光学与水利",
		"III · 电气化",
		"IV · 热力与无线",
		"V · 核能与材料",
		"VI · 轨道航天",
		"VII · 终局工程",
	]
	for cidx in _col_count:
		var x := PAD_X + float(cidx) * (CARD_W + COL_GAP) - 10.0
		var lane_rect := Rect2(x, 6.0, CARD_W + 20.0, size.y - 12.0)
		var lane_bg := Color(0.08, 0.13, 0.21, 0.28) if cidx % 2 == 0 else Color(0.05, 0.09, 0.16, 0.16)
		draw_rect(lane_rect, lane_bg, true)
		var title: String = str(col_titles[cidx]) if cidx < col_titles.size() else ("层级 %d" % (cidx + 1))
		draw_string(font, Vector2(x + 12.0, 28.0), title, HORIZONTAL_ALIGNMENT_LEFT, CARD_W, 15, Color(0.58, 0.78, 0.96, 0.90))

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
