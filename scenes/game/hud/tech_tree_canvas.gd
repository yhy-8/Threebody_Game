extends Control
## 缺氧（Oxygen Not Included）风格真树状节点连线科技树画布：
## - 按前置依赖 DAG 自动拓扑分列（左 → 右），同列按领域分支垂直排布零交叉；
## - 使用 _draw() 绘制正交折线依赖连线、方向箭头与端口圆点（已解锁翠绿 / 可解锁亮青 / 未满足前置暗灰）；
## - 每个节点卡片内置多维科技资源彩色需求胶囊、解锁建筑清单与一键解锁按钮。

const UIStyleKitScript = preload("res://scripts/ui/ui_style_kit.gd")

const CARD_W := 230.0
const CARD_H := 184.0
const COL_GAP := 64.0
const ROW_GAP := 36.0
const PAD_X := 28.0
const PAD_TOP := 44.0

var _node_rects: Dictionary = {}   # tech_id -> Rect2
var _edges: Array = []             # [{from_id, to_id, col, width}]
var _col_count: int = 1


func build_tree(p_on_unlock: Callable) -> void:
	for c in get_children():
		remove_child(c)
		c.queue_free()
	_node_rects.clear()
	_edges.clear()
	if GameState.sim == null or GameState.data == null:
		return

	# 1. 自动计算每个科技节点的 DAG 拓扑深度（列号），保证任意前置必在左侧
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

	# 2. 按列内前置重心排序减少连线交叉，并计算各节点精确坐标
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

	var total_w := PAD_X * 2.0 + float(_col_count) * CARD_W + float(maxi(0, _col_count - 1)) * COL_GAP
	var total_h := PAD_TOP + 24.0 + float(max_rows) * CARD_H + float(maxi(0, max_rows - 1)) * ROW_GAP
	custom_minimum_size = Vector2(total_w, total_h)

	for cidx in _col_count:
		var arr: Array = cols.get(cidx, [])
		var col_h := float(arr.size()) * CARD_H + float(maxi(0, arr.size() - 1)) * ROW_GAP
		var start_y := PAD_TOP + maxf(0.0, (total_h - PAD_TOP - 24.0 - col_h) * 0.5)
		var x := PAD_X + float(cidx) * (CARD_W + COL_GAP)
		for ridx in arr.size():
			var tid := str(arr[ridx])
			var y := start_y + float(ridx) * (CARD_H + ROW_GAP)
			var rect := Rect2(x, y, CARD_W, CARD_H)
			_node_rects[tid] = rect
			_add_tech_node_card(tid, rect, p_on_unlock)

	# 3. 收集所有前置依赖边及其语义配色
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

	# 标题栏
	var status_prefix := "✓ " if done else ("◎ " if bool(chk["ok"]) else ("◇ " if prereq_ok else "× "))
	var nm := Label.new()
	nm.text = status_prefix + str(td.get("name", p_tid))
	nm.add_theme_font_size_override("font_size", 14)
	nm.add_theme_color_override("font_color", accent if (done or bool(chk["ok"])) else UIStyleKitScript.COLOR_TEXT)
	nm.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	vb.add_child(nm)

	# 多维科技资源彩色需求胶囊（缺氧风格研究瓶消耗）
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
		cost_row.add_child(UIStyleKitScript.make_badge("%s %.0f" % [short_nm, need], rc))
	vb.add_child(cost_row)

	# 效果简介
	var eff := Label.new()
	eff.text = str(td.get("effect", ""))
	eff.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	eff.add_theme_font_size_override("font_size", 11)
	eff.add_theme_color_override("font_color", Color(0.80, 0.86, 0.94))
	eff.size_flags_vertical = Control.SIZE_EXPAND_FILL
	eff.clip_text = true
	vb.add_child(eff)

	# 底部状态或解锁按钮
	if done:
		var tag := Label.new()
		tag.text = "✓ 已完成研发"
		tag.add_theme_font_size_override("font_size", 12)
		tag.add_theme_color_override("font_color", UIStyleKitScript.COLOR_EMERALD)
		vb.add_child(tag)
	else:
		var btn := Button.new()
		btn.text = "投入科技资源解锁" if bool(chk["ok"]) else ("需前置科技" if not prereq_ok else "科技资源不足")
		btn.disabled = not bool(chk["ok"])
		btn.tooltip_text = str(chk.get("reason", ""))
		if bool(chk["ok"]):
			UIStyleKitScript.apply_button_accent(btn, UIStyleKitScript.COLOR_CYAN, 0.30, 6.0, 3.0)
		else:
			UIStyleKitScript.apply_compact_button(btn, 11, 6.0, 3.0)
		btn.pressed.connect(func(): p_on_unlock.call(p_tid))
		vb.add_child(btn)

	add_child(card)


func _draw() -> void:
	var font := get_theme_font("font", "Label")
	if font == null:
		font = ThemeDB.fallback_font

	# 1. 绘制竖向科技层级背景车道与阶段标题
	var col_titles := ["I · 观测与土木", "II · 电气与管网", "III · 冶金与调温", "IV · 聚变与超算", "V · 行星工程", "VI · 星际远征"]
	for cidx in _col_count:
		var x := PAD_X + float(cidx) * (CARD_W + COL_GAP) - 10.0
		var lane_rect := Rect2(x, 6.0, CARD_W + 20.0, size.y - 12.0)
		var lane_bg := Color(0.08, 0.13, 0.21, 0.28) if cidx % 2 == 0 else Color(0.05, 0.09, 0.16, 0.16)
		draw_rect(lane_rect, lane_bg, true)
		var title: String = str(col_titles[cidx]) if cidx < col_titles.size() else ("层级 %d" % (cidx + 1))
		draw_string(font, Vector2(x + 12.0, 26.0), title, HORIZONTAL_ALIGNMENT_LEFT, CARD_W, 13, Color(0.54, 0.74, 0.94, 0.85))

	# 2. 绘制正交折线依赖连线 + 节点端口圆点 + 方向箭头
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
		# 端口圆点与箭头
		draw_circle(p_start, 3.5, col)
		var arrow := PackedVector2Array([
			p_end,
			p_end + Vector2(-8.0, -4.5),
			p_end + Vector2(-8.0, 4.5),
		])
		draw_colored_polygon(arrow, col)
