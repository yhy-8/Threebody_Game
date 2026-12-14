class_name HudPanels
extends RefCounted
## v2.0 大覆盖层面板：实证多维科技树 (T)、34 种工业与实地资源仓储总览 (I)、编年史 (L)、双结局胜利+无尽模式、墓志铭与开发者工具。

const UIStyleKitScript = preload("res://scripts/ui/ui_style_kit.gd")
const TechTreeCanvasScript = preload("res://scenes/game/hud/tech_tree_canvas.gd")


static func make_overlay_shell(p_name: String, p_title: String, p_size: Vector2, p_on_close: Callable) -> Dictionary:
	var root := ColorRect.new()
	root.name = p_name
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.color = Color(0.02, 0.04, 0.08, 0.74)
	root.visible = false
	root.mouse_filter = Control.MOUSE_FILTER_STOP

	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.add_child(center)

	var panel := PanelContainer.new()
	panel.custom_minimum_size = p_size
	panel.add_theme_stylebox_override("panel", UIStyleKitScript.make_card_style(Color(0.32, 0.62, 0.90, 0.9), Color(0.055, 0.085, 0.15, 0.96), 0))
	center.add_child(panel)

	var margin := MarginContainer.new()
	margin.add_theme_constant_override("margin_left", 22)
	margin.add_theme_constant_override("margin_right", 22)
	margin.add_theme_constant_override("margin_top", 18)
	margin.add_theme_constant_override("margin_bottom", 18)
	panel.add_child(margin)

	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 10)
	margin.add_child(vbox)

	var header := HBoxContainer.new()
	var title := Label.new()
	title.text = p_title
	title.add_theme_font_size_override("font_size", 21)
	title.add_theme_color_override("font_color", UIStyleKitScript.COLOR_CYAN)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_child(title)

	var close_btn := Button.new()
	close_btn.text = "关闭 (Esc)"
	UIStyleKitScript.apply_compact_button(close_btn, 14, 12.0, 6.0)
	close_btn.pressed.connect(p_on_close)
	header.add_child(close_btn)
	vbox.add_child(header)

	var body := VBoxContainer.new()
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.add_theme_constant_override("separation", 8)
	vbox.add_child(body)

	return {"root": root, "panel": panel, "title": title, "body": body, "close": close_btn}


static func _clear(p_node: Node) -> void:
	for c in p_node.get_children():
		p_node.remove_child(c)
		c.queue_free()


static func rebuild_tech_overlay(p_body: VBoxContainer, p_on_unlock: Callable) -> void:
	_clear(p_body)
	if GameState.sim == null:
		return

	# 顶部两行：6 种实证科技包 + 4 种实地探索/观测样本存量
	var res_row := HFlowContainer.new()
	res_row.add_theme_constant_override("h_separation", 6)
	res_row.add_theme_constant_override("v_separation", 5)
	for rid in GameState.data.tech_resource_ids:
		var rdef := GameState.data.get_resource(rid)
		var amt := float(GameState.sim.resources.get(rid, 0.0))
		var rate := float(GameState.sim.net_rates.get(rid, 0.0))
		res_row.add_child(UIStyleKitScript.make_badge(
			"%s: %.0f (%+.1f/天)" % [str(rdef["name"]), amt, rate],
			Color.html(str(rdef.get("color", "#6de8ff")))
		))
	for fid in GameState.data.field_resource_ids:
		var fdef := GameState.data.get_resource(fid)
		var famt := float(GameState.sim.resources.get(fid, 0.0))
		res_row.add_child(UIStyleKitScript.make_badge(
			"样本·%s: %.0f" % [str(fdef["name"]), famt],
			Color.html(str(fdef.get("color", "#f2b84b")))
		))
	p_body.add_child(res_row)

	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	p_body.add_child(scroll)

	var tree_canvas := TechTreeCanvasScript.new()
	tree_canvas.name = "TechTreeCanvas"
	scroll.add_child(tree_canvas)
	tree_canvas.build_tree(p_on_unlock)

	var hint := Label.new()
	hint.text = "实证科研原则：科技包必须消耗「工业实体造物 + 实地探索/天文观测样本」，测温站与辐射站仅服务运行监测不凭空产科技（可横向拖动滚动条）"
	hint.add_theme_font_size_override("font_size", 13)
	hint.add_theme_color_override("font_color", UIStyleKitScript.COLOR_MUTED)
	p_body.add_child(hint)


static func rebuild_inventory_overlay(p_body: VBoxContainer) -> void:
	_clear(p_body)
	if GameState.sim == null:
		return
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	p_body.add_child(scroll)
	var vb := VBoxContainer.new()
	vb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	vb.add_theme_constant_override("separation", 10)
	scroll.add_child(vb)

	var sections := [
		["survival", "生存与公用物资", UIStyleKitScript.COLOR_EMERALD],
		["ore", "原矿资源（3×3 区块实地开采）", Color(0.74, 0.80, 0.90)],
		["processed", "初加工工业材料", Color(0.95, 0.72, 0.36)],
		["intermediate", "深度装配工业中间品", Color(0.45, 0.82, 1.0)],
		["field", "实地探索与天文观测产物", Color(1.0, 0.78, 0.30)],
		["tech", "实证多维科技包", Color(0.76, 0.56, 1.0)],
	]
	for sec in sections:
		var cat := str(sec[0])
		var ids: Array = GameState.data.resources_by_category.get(cat, [])
		if cat == "survival":
			ids = ids + GameState.data.resources_by_category.get("utility", [])
		if ids.is_empty():
			continue
		vb.add_child(UIStyleKitScript.make_section_header(str(sec[1]), sec[2]))
		var grid := GridContainer.new()
		grid.columns = 4
		grid.add_theme_constant_override("h_separation", 8)
		grid.add_theme_constant_override("v_separation", 6)
		for rid_v in ids:
			var rid := str(rid_v)
			var rdef := GameState.data.get_resource(rid)
			var amt := float(GameState.sim.resources.get(rid, 0.0))
			var rate := float(GameState.sim.net_rates.get(rid, 0.0))
			var col := Color.html(str(rdef.get("color", "#88ccff")))
			var card := PanelContainer.new()
			card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			card.add_theme_stylebox_override("panel", UIStyleKitScript.make_card_style(col, Color(0.06, 0.09, 0.15, 0.90), 3))
			var cvb := VBoxContainer.new()
			cvb.add_theme_constant_override("separation", 2)
			card.add_child(cvb)
			var nlbl := Label.new()
			nlbl.text = str(rdef.get("name", rid))
			nlbl.add_theme_font_size_override("font_size", 14)
			nlbl.add_theme_color_override("font_color", col)
			cvb.add_child(nlbl)
			var vlbl := Label.new()
			vlbl.text = "%.1f %s  (%+.1f/天)" % [amt, str(rdef.get("unit", "")), rate]
			vlbl.add_theme_font_size_override("font_size", 13)
			cvb.add_child(vlbl)
			grid.add_child(card)
		vb.add_child(grid)


static func rebuild_chronicle_overlay(p_body: VBoxContainer) -> void:
	_clear(p_body)
	if GameState.sim == null:
		return
	var ep := GameState.get_epitaph_summary()
	var stats := Label.new()
	stats.text = "宇宙：%s（种子 %d） · 第 %d 号文明（重启 %d 次） · 历史累计人口 %d / 当前存活 %d · 已解锁科技 %d/%d" % [
		str(ep["universe_name"]), int(ep["universe_seed"]), int(ep["civilization_number"]),
		int(ep["reboot_count"]), int(ep["total_people_ever"]), int(ep["current_alive"]),
		int(ep["techs_done"]), int(ep["techs_total"])
	]
	stats.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	stats.add_theme_font_size_override("font_size", 14)
	stats.add_theme_color_override("font_color", UIStyleKitScript.COLOR_CYAN)
	p_body.add_child(stats)

	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	p_body.add_child(scroll)
	var list := VBoxContainer.new()
	list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	list.add_theme_constant_override("separation", 8)
	scroll.add_child(list)

	var entries: Array = GameState.sim.chronicle
	for i in range(entries.size() - 1, -1, -1):
		var e: Dictionary = entries[i]
		var card := PanelContainer.new()
		var col := UIStyleKitScript.COLOR_EMERALD if str(e.get("kind", "")) in ["tech", "milestone", "found"] else UIStyleKitScript.COLOR_AMBER
		card.add_theme_stylebox_override("panel", UIStyleKitScript.make_card_style(col, Color(0.06, 0.09, 0.16, 0.88), 3))
		var vb := VBoxContainer.new()
		card.add_child(vb)
		var t := Label.new()
		t.text = "第 %d 天 · %s" % [int(e.get("day", 0)), str(e.get("title", ""))]
		t.add_theme_font_size_override("font_size", 15)
		t.add_theme_color_override("font_color", col)
		vb.add_child(t)
		var b := Label.new()
		b.text = str(e.get("text", ""))
		b.add_theme_font_size_override("font_size", 14)
		b.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		vb.add_child(b)
		list.add_child(card)


static func rebuild_ending_overlay(p_body: VBoxContainer, p_is_victory: bool, p_on_endless: Callable, p_on_menu: Callable) -> void:
	_clear(p_body)
	var ep := GameState.get_epitaph_summary()
	var headline := Label.new()
	if p_is_victory:
		var vtype := str(ep.get("victory_type", ""))
		headline.text = "★ 结局一达成：永恒恒纪元（单恒星稳定态）！" if vtype == "single_star" else "★ 结局二达成：星际方舟启航逃离三体星系！"
		headline.add_theme_color_override("font_color", UIStyleKitScript.COLOR_EMERALD)
	else:
		headline.text = str(ep.get("reason", "指挥中枢失守，文明终结"))
		headline.add_theme_color_override("font_color", UIStyleKitScript.COLOR_CORAL)
	headline.add_theme_font_size_override("font_size", 20)
	headline.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	p_body.add_child(headline)

	var stats := Label.new()
	stats.text = "宇宙：%s（种子 %d）\n历时：%d 天 · 第 %d 号文明（绝境重启 %d 次）\n历史来过总人数：%d · 当前存活人数：%d\n已解锁多维科技：%d / %d · 当前存活恒星：%d 颗" % [
		str(ep["universe_name"]), int(ep["universe_seed"]), int(ep["days_survived"]),
		int(ep["civilization_number"]), int(ep["reboot_count"]),
		int(ep["total_people_ever"]), int(ep["current_alive"]),
		int(ep["techs_done"]), int(ep["techs_total"]), int(ep["alive_stars"])
	]
	stats.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	stats.add_theme_font_size_override("font_size", 15)
	p_body.add_child(stats)

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 12)
	if p_is_victory:
		var cont := Button.new()
		cont.text = "进入无尽模式继续演化"
		cont.custom_minimum_size = Vector2(0, 44)
		cont.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		UIStyleKitScript.apply_button_accent(cont, UIStyleKitScript.COLOR_EMERALD, 0.30, 10.0, 6.0)
		cont.pressed.connect(p_on_endless)
		row.add_child(cont)
	var menu := Button.new()
	menu.text = "返回主菜单"
	menu.custom_minimum_size = Vector2(0, 44)
	menu.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	UIStyleKitScript.apply_compact_button(menu, 15, 10.0, 6.0)
	menu.pressed.connect(p_on_menu)
	row.add_child(menu)
	p_body.add_child(row)
