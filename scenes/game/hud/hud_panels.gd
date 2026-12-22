class_name HudPanels
extends RefCounted
## Core Design v3 全套覆盖层面板：
## 15 节点无环实证科技树 (T)、全文明 33 物品仓储总览 (I)、区域温度扇形图与危险日历 (P)、
## 编年史与历史复盘 (L)、乱纪元周期复盘、文明长河墓志铭与双结局胜利面板。

const UIStyleKitScript = preload("res://scripts/ui/ui_style_kit.gd")
const TechTreeCanvasScript = preload("res://scenes/game/hud/tech_tree_canvas.gd")
const ForecastPanelScript = preload("res://scenes/game/hud/forecast_panel.gd")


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
	margin.add_theme_constant_override("margin_left", 20)
	margin.add_theme_constant_override("margin_right", 20)
	margin.add_theme_constant_override("margin_top", 16)
	margin.add_theme_constant_override("margin_bottom", 16)
	panel.add_child(margin)

	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 10)
	margin.add_child(vbox)

	var header := HBoxContainer.new()
	var title := Label.new()
	title.text = p_title
	title.add_theme_font_size_override("font_size", 20)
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


static func rebuild_tech_overlay(p_body: VBoxContainer, p_on_select: Callable) -> void:
	_clear(p_body)
	if GameState.sim == null:
		return
	var tot := GameState.sim.get_total_resources()
	var res_row := HFlowContainer.new()
	res_row.add_theme_constant_override("h_separation", 6)
	res_row.add_theme_constant_override("v_separation", 5)
	for rid in GameState.data.tech_resource_ids:
		var rdef := GameState.data.get_resource(rid)
		res_row.add_child(UIStyleKitScript.make_badge(
			"%s: %.0f" % [str(rdef["name"]), float(tot.get(rid, 0.0))],
			Color.html(str(rdef.get("color", "#6de8ff")))
		))
	for fid in GameState.data.field_resource_ids:
		if fid == "dry_body":
			continue
		var fdef := GameState.data.get_resource(fid)
		res_row.add_child(UIStyleKitScript.make_badge(
			"样本·%s: %.0f" % [str(fdef["name"]), float(tot.get(fid, 0.0))],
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
	tree_canvas.build_tree(p_on_select)

	var hint := Label.new()
	hint.text = "实证科研法则：实验装配所按配方产出 6 类科技包，科研所自动消费推进当前目标；监测站严格零科研产出（可横向滚动）"
	hint.add_theme_font_size_override("font_size", 13)
	hint.add_theme_color_override("font_color", UIStyleKitScript.COLOR_MUTED)
	p_body.add_child(hint)


static func rebuild_inventory_overlay(p_body: VBoxContainer) -> void:
	_clear(p_body)
	if GameState.sim == null:
		return
	var tot := GameState.sim.get_total_resources()
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	p_body.add_child(scroll)
	var vb := VBoxContainer.new()
	vb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	vb.add_theme_constant_override("separation", 10)
	scroll.add_child(vb)

	var dur_cn := {"durable": "耐久(可回收)", "fragile": "易损", "liquid": "液态(易流失)", "dry_body": "干体(耐寒怕热)", "flow": "流态"}
	var sections := [
		["survival", "基础生存物资", UIStyleKitScript.COLOR_EMERALD],
		["ore", "有限矿藏（3×3 子格开采）", Color(0.74, 0.80, 0.90)],
		["processed", "初级加工品", Color(0.95, 0.72, 0.36)],
		["intermediate", "深度装配中间部件", Color(0.45, 0.82, 1.0)],
		["field", "探索/观测实产与干体", Color(1.0, 0.78, 0.30)],
		["tech", "实证多维科技包", Color(0.76, 0.56, 1.0)],
	]
	for sec in sections:
		var cat := str(sec[0])
		var ids: Array = GameState.data.resources_by_category.get(cat, [])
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
			var amt := float(tot.get(rid, 0.0))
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
			vlbl.text = "%.1f %s · %s" % [amt, str(rdef.get("unit", "")), str(dur_cn.get(str(rdef.get("durability", "durable")), ""))]
			vlbl.add_theme_font_size_override("font_size", 12)
			cvb.add_child(vlbl)
			grid.add_child(card)
		vb.add_child(grid)


static func rebuild_forecast_overlay(p_body: VBoxContainer, p_selected_rid: int, p_on_select_region: Callable) -> void:
	_clear(p_body)
	if GameState.reg_mgr == null:
		return
	var sv := GameState.get_sky_view()
	var obs := GameState.get_observation_status()
	var top_info := Label.new()
	if not GameState.can_open_starmap():
		top_info.text = "%s\n（当前处于阶段 0 肉眼观测期，尚无定量轨道与区域温度扇形图。请研发「玻璃与光学天文」并建造望远镜。）" % str(sv.get("naked_eye_report", ""))
		top_info.add_theme_color_override("font_color", UIStyleKitScript.COLOR_AMBER)
	else:
		var fc := GameState.get_forecast_view()
		top_info.text = "观测阶段：%d · 联网望远镜 %d 座 · 视差基线 %.0f km · %s · 遗迹档案精度加成 %.0f%%" % [
			int(obs.get("stage", 1)), int(obs.get("active_telescopes", 0)),
			float(obs.get("parallax_baseline_km", 0.0)), str(fc.get("reliable_text", "")),
			GameState.sky.archive_obs_bonus * 100.0
		]
		top_info.add_theme_color_override("font_color", UIStyleKitScript.COLOR_CYAN)
	top_info.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	top_info.add_theme_font_size_override("font_size", 14)
	p_body.add_child(top_info)

	# 区域选择条
	var reg_row := HFlowContainer.new()
	reg_row.add_theme_constant_override("h_separation", 6)
	var cur_rid := p_selected_rid if GameState.reg_mgr.regions.has(p_selected_rid) else GameState.reg_mgr.capital_region_id
	for rid in GameState.reg_mgr.region_order:
		var reg: Dictionary = GameState.reg_mgr.regions[rid]
		if str(reg["status"]) == "abandoned":
			continue
		var btn := Button.new()
		btn.text = str(reg["name"])
		if rid == cur_rid:
			UIStyleKitScript.apply_button_accent(btn, UIStyleKitScript.COLOR_CYAN, 0.30, 10.0, 4.0, 13)
		else:
			UIStyleKitScript.apply_compact_button(btn, 13, 10.0, 4.0)
		btn.pressed.connect(func(): p_on_select_region.call(rid))
		reg_row.add_child(btn)
	p_body.add_child(reg_row)

	var fan := GameState.get_region_forecast_fan(cur_rid)
	var rname := str(GameState.reg_mgr.get_region(cur_rid).get("name", "首都"))
	var canvas := ForecastPanelScript.new()
	canvas.size_flags_vertical = Control.SIZE_EXPAND_FILL
	canvas.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	p_body.add_child(canvas)
	canvas.set_fan_data(rname, fan)

	# 30 天危险日历概率卡
	var danger_row := HBoxContainer.new()
	danger_row.add_theme_constant_override("separation", 10)
	if not fan.is_empty():
		danger_row.add_child(UIStyleKitScript.make_badge("30天 < -20°C 概率: %.0f%%" % (float(fan["danger_cold_20"]) * 100.0), Color(0.36, 0.78, 1.0), 13))
		danger_row.add_child(UIStyleKitScript.make_badge("30天 < -40°C 极寒: %.0f%%" % (float(fan["danger_cold_40"]) * 100.0), Color(0.55, 0.88, 1.0), 13))
		danger_row.add_child(UIStyleKitScript.make_badge("30天 > +45°C 酷热: %.0f%%" % (float(fan["danger_hot_45"]) * 100.0), Color(1.0, 0.68, 0.24), 13))
		danger_row.add_child(UIStyleKitScript.make_badge("30天 > +70°C 干体红线: %.0f%%" % (float(fan["danger_hot_70"]) * 100.0), Color(1.0, 0.28, 0.24), 13))
	p_body.add_child(danger_row)


static func rebuild_cycle_review_overlay(p_body: VBoxContainer, p_review: Dictionary) -> void:
	_clear(p_body)
	var head := Label.new()
	head.text = "乱纪元呼吸周期复盘 #%d（第 %.1f ~ %.1f 天 · 持续 %.1f 天）" % [
		int(p_review.get("cycle_index", 1)), float(p_review.get("start_day", 0.0)),
		float(p_review.get("end_day", 0.0)), float(p_review.get("duration_days", 0.0))
	]
	head.add_theme_font_size_override("font_size", 18)
	head.add_theme_color_override("font_color", UIStyleKitScript.COLOR_AMBER)
	p_body.add_child(head)

	var metrics := Label.new()
	metrics.text = "极值温度：%.1f°C ~ %.1f°C · 峰值辐射：%.1f mSv/h\n本次伤亡：%d 人 · 建筑损坏：%d 座 · 脱水峰值：%d 人 · 外区失联：%.1f 小时" % [
		float(p_review.get("min_temp_c", 0.0)), float(p_review.get("max_temp_c", 0.0)),
		float(p_review.get("max_rad_msv", 0.0)), int(p_review.get("total_deaths", 0)),
		int(p_review.get("damaged_buildings", 0)), int(p_review.get("peak_dehydrated", 0)),
		float(p_review.get("disconnect_hours", 0.0))
	]
	metrics.add_theme_font_size_override("font_size", 15)
	metrics.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	p_body.add_child(metrics)

	var dbc: Dictionary = p_review.get("deaths_by_cause", {})
	if not dbc.is_empty():
		var cause_cn := {"cold": "冻死", "heat": "热死", "thirst": "断水", "starvation": "饥饿", "radiation": "辐射", "building_damage": "建筑损毁", "rehydrate_fail": "唤醒失败"}
		var parts: Array[String] = []
		for k in dbc:
			parts.append("%s %d" % [str(cause_cn.get(str(k), k)), int(dbc[k])])
		var clbl := Label.new()
		clbl.text = "死因分布：" + " · ".join(parts)
		clbl.add_theme_color_override("font_color", UIStyleKitScript.COLOR_CORAL)
		clbl.add_theme_font_size_override("font_size", 14)
		p_body.add_child(clbl)

	p_body.add_child(UIStyleKitScript.make_section_header("下一轮改进诊断", UIStyleKitScript.COLOR_CYAN))
	for tip in p_review.get("tips", []):
		var tl := Label.new()
		tl.text = "• " + str(tip)
		tl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		tl.add_theme_font_size_override("font_size", 14)
		p_body.add_child(tl)


static func rebuild_long_river_overlay(p_body: VBoxContainer, p_epitaph: Dictionary, p_on_next_era: Callable, p_on_menu: Callable) -> void:
	_clear(p_body)
	var head := Label.new()
	head.text = "「%s」已落幕于三体乱纪元" % str(p_epitaph.get("civ_name", "文明"))
	head.add_theme_font_size_override("font_size", 21)
	head.add_theme_color_override("font_color", UIStyleKitScript.COLOR_AMBER)
	p_body.add_child(head)

	var info := Label.new()
	info.text = "终结原因：%s\n存续天数：%.1f 天 · 历史累计人口：%d 人 · 已解锁科技：%d 项\n\n在「文明长河」模式下，星系物理演化将继续推进至下一个长恒纪元窗口；本代建筑将风化为可发掘的「前代遗迹」，为第 %d 号文明留下耐久建材与观测档案。" % [
		str(p_epitaph.get("reason", "")), float(p_epitaph.get("survived_days", 0.0)),
		int(p_epitaph.get("historical_pop", 0)), int(p_epitaph.get("tech_count", 0)),
		int(p_epitaph.get("civ_number", 1)) + 1
	]
	info.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	info.add_theme_font_size_override("font_size", 15)
	p_body.add_child(info)

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 12)
	var nxt := Button.new()
	nxt.text = "步入下一纪元（孕育第 %d 号文明）" % (int(p_epitaph.get("civ_number", 1)) + 1)
	nxt.custom_minimum_size = Vector2(0, 46)
	nxt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	UIStyleKitScript.apply_button_accent(nxt, UIStyleKitScript.COLOR_CYAN, 0.34, 12.0, 6.0, 15)
	nxt.pressed.connect(p_on_next_era)
	row.add_child(nxt)
	var menu := Button.new()
	menu.text = "返回主菜单"
	menu.custom_minimum_size = Vector2(150, 46)
	UIStyleKitScript.apply_compact_button(menu, 15, 10.0, 6.0)
	menu.pressed.connect(p_on_menu)
	row.add_child(menu)
	p_body.add_child(row)


static func rebuild_chronicle_overlay(p_body: VBoxContainer) -> void:
	_clear(p_body)
	if GameState.sim == null:
		return
	var ep := GameState.get_epitaph_summary()
	var stats := Label.new()
	stats.text = "宇宙：%s（种子 %d） · 第 %d 号文明 · 历史累计人口 %d / 存活 %d / 死亡 %d · 科技 %d/%d · 复盘 %d 次" % [
		str(ep["universe_name"]), int(ep["universe_seed"]), int(ep["civilization_number"]),
		int(ep["total_people_ever"]), int(ep["current_alive"]), int(ep["total_deaths"]),
		int(ep["techs_done"]), int(ep["techs_total"]), GameState.sim.cycle_reviews.size()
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
	list.add_theme_constant_override("separation", 6)
	scroll.add_child(list)

	var entries: Array = GameState.sim.chronicle
	for i in range(entries.size() - 1, -1, -1):
		var e: Dictionary = entries[i]
		var lbl := Label.new()
		lbl.text = "第 %.1f 天 · %s" % [float(e.get("day", 0.0)), str(e.get("text", ""))]
		lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		lbl.add_theme_font_size_override("font_size", 14)
		list.add_child(lbl)


static func rebuild_ending_overlay(p_body: VBoxContainer, p_is_victory: bool, p_on_endless: Callable, p_on_menu: Callable) -> void:
	_clear(p_body)
	var ep := GameState.get_epitaph_summary()
	var headline := Label.new()
	if p_is_victory:
		var vtype := str(ep.get("victory_type", ""))
		headline.text = "★ 结局一达成：永恒恒纪元（单恒星长期稳定态）！" if vtype == "single_star_stable" else "★ 结局二达成：星际方舟启航逃离三体星系！"
		headline.add_theme_color_override("font_color", UIStyleKitScript.COLOR_EMERALD)
	else:
		headline.text = str(ep.get("reason", "指挥中枢失守，文明终结"))
		headline.add_theme_color_override("font_color", UIStyleKitScript.COLOR_CORAL)
	headline.add_theme_font_size_override("font_size", 20)
	headline.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	p_body.add_child(headline)

	var stats := Label.new()
	stats.text = "宇宙：%s（种子 %d）\n历时：%d 天 · 第 %d 号文明\n历史累计人口：%d · 当前存活：%d · 累计死亡：%d\n已解锁实证科技：%d / %d · 当前存活恒星：%d 颗" % [
		str(ep["universe_name"]), int(ep["universe_seed"]), int(ep["days_survived"]),
		int(ep["civilization_number"]), int(ep["total_people_ever"]), int(ep["current_alive"]),
		int(ep["total_deaths"]), int(ep["techs_done"]), int(ep["techs_total"]), int(ep["alive_stars"])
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
