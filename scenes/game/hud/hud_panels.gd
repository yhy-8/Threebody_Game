class_name HudPanels
extends RefCounted
## 构建并刷新主界面的覆盖层大面板：科技树 (T)、编年史 (L)、待决事件、胜负结局与开发者工具。

const UIStyleKitScript = preload("res://scripts/ui/ui_style_kit.gd")
const GameDataScript = preload("res://scripts/sim/game_data.gd")


static func make_overlay_shell(p_name: String, p_title: String, p_size: Vector2, p_on_close: Callable) -> Dictionary:
	var root := ColorRect.new()
	root.name = p_name
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.color = Color(0.02, 0.04, 0.08, 0.72)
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
	vbox.add_theme_constant_override("separation", 12)
	margin.add_child(vbox)

	var header := HBoxContainer.new()
	header.add_theme_constant_override("separation", 12)
	var title := Label.new()
	title.name = "TitleLabel"
	title.text = p_title
	title.add_theme_font_size_override("font_size", 24)
	title.add_theme_color_override("font_color", UIStyleKitScript.COLOR_CYAN)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	header.add_child(title)

	var close_btn := Button.new()
	close_btn.text = "关闭 (Esc)"
	UIStyleKitScript.apply_compact_button(close_btn, 14, 12.0, 6.0)
	close_btn.pressed.connect(p_on_close)
	header.add_child(close_btn)
	vbox.add_child(header)

	var body := VBoxContainer.new()
	body.name = "Body"
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.add_theme_constant_override("separation", 12)
	vbox.add_child(body)

	return {"root": root, "panel": panel, "title": title, "body": body, "close": close_btn}


static func _clear_children(p_node: Node) -> void:
	for c in p_node.get_children():
		p_node.remove_child(c)
		c.queue_free()


static func rebuild_tech_overlay(p_body: VBoxContainer, p_on_queue: Callable, p_on_dequeue: Callable) -> void:
	_clear_children(p_body)
	var rv: Dictionary = GameState.get_research_view()
	if rv.is_empty():
		return

	var top := HBoxContainer.new()
	top.add_theme_constant_override("separation", 20)
	var era_lbl := Label.new()
	era_lbl.text = "当前时代：%s（已完成 %d / %d）" % [str(rv["current_era_name"]), int(rv["completed_count"]), int(rv["total_count"])]
	era_lbl.add_theme_font_size_override("font_size", 15)
	era_lbl.add_theme_color_override("font_color", UIStyleKitScript.COLOR_TEXT)
	top.add_child(era_lbl)

	var banked_lbl := Label.new()
	banked_lbl.text = "积累知识：%.0f · 产出：%.1f/天 · 天象数据：%.0f" % [
		float(rv["banked"]),
		GameState.economy.knowledge_rate,
		float(GameState.economy.resources.get("astro_data", 0.0)),
	]
	banked_lbl.add_theme_font_size_override("font_size", 15)
	banked_lbl.add_theme_color_override("font_color", UIStyleKitScript.COLOR_CYAN)
	top.add_child(banked_lbl)
	p_body.add_child(top)

	var hbox := HBoxContainer.new()
	hbox.size_flags_vertical = Control.SIZE_EXPAND_FILL
	hbox.add_theme_constant_override("separation", 14)
	p_body.add_child(hbox)

	# 左侧：按时代分列的科技树画布
	var scroll := ScrollContainer.new()
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	hbox.add_child(scroll)

	var scroll_pad := MarginContainer.new()
	scroll_pad.add_theme_constant_override("margin_right", 10)
	scroll_pad.add_theme_constant_override("margin_bottom", 10)
	scroll.add_child(scroll_pad)

	var cols := HBoxContainer.new()
	cols.add_theme_constant_override("separation", 12)
	scroll_pad.add_child(cols)

	var by_era: Dictionary = {}
	for item in rv["items"]:
		var e := int(item["era"])
		if not by_era.has(e):
			by_era[e] = []
		(by_era[e] as Array).append(item)

	var era_keys: Array = by_era.keys()
	era_keys.sort()
	for era_id in era_keys:
		var col := VBoxContainer.new()
		col.custom_minimum_size = Vector2(236, 0)
		col.add_theme_constant_override("separation", 8)
		var hdr := Label.new()
		var unlocked := GameState.research.is_era_unlocked(int(era_id))
		hdr.text = "%s%s" % [GameState.data.get_era_name(int(era_id)), "" if unlocked else "（剪影）"]
		hdr.add_theme_font_size_override("font_size", 16)
		hdr.add_theme_color_override("font_color", UIStyleKitScript.COLOR_CYAN if unlocked else UIStyleKitScript.COLOR_MUTED)
		col.add_child(hdr)
		if not unlocked:
			var blk_txt := str((rv.get("era_blocks", {}) as Dictionary).get(int(era_id), ""))
			if not blk_txt.is_empty():
				var bl := Label.new()
				bl.text = blk_txt
				bl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
				bl.add_theme_font_size_override("font_size", 12)
				bl.add_theme_color_override("font_color", UIStyleKitScript.COLOR_AMBER)
				col.add_child(bl)

		for item in by_era[era_id]:
			col.add_child(_make_tech_card(item, p_on_queue, p_on_dequeue))
		cols.add_child(col)

	# 右侧：研究队列
	var q_panel := PanelContainer.new()
	q_panel.custom_minimum_size = Vector2(276, 0)
	q_panel.add_theme_stylebox_override("panel", UIStyleKitScript.make_card_style(UIStyleKitScript.COLOR_CYAN, Color(0.06, 0.10, 0.18, 0.92), 2))
	hbox.add_child(q_panel)

	var q_box := VBoxContainer.new()
	q_box.add_theme_constant_override("separation", 10)
	q_panel.add_child(q_box)

	var q_title := Label.new()
	q_title.text = "研究队列"
	q_title.add_theme_font_size_override("font_size", 17)
	q_title.add_theme_color_override("font_color", UIStyleKitScript.COLOR_AMBER)
	q_box.add_child(q_title)

	var q_scroll := ScrollContainer.new()
	q_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	q_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	q_box.add_child(q_scroll)

	var q_list := VBoxContainer.new()
	q_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	q_list.add_theme_constant_override("separation", 8)
	q_scroll.add_child(q_list)

	var queue: Array = rv["queue"]
	if queue.is_empty():
		var empty_l := Label.new()
		empty_l.text = "队列为空。\n点击左侧可研究科技加入队列；空闲时产出的知识会自动存入「积累知识」。"
		empty_l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		empty_l.add_theme_font_size_override("font_size", 14)
		empty_l.add_theme_color_override("font_color", UIStyleKitScript.COLOR_MUTED)
		q_list.add_child(empty_l)
	else:
		for idx in queue.size():
			var tid := str(queue[idx])
			var def := GameState.data.get_tech(tid)
			var row := HBoxContainer.new()
			row.add_theme_constant_override("separation", 6)
			var lbl := Label.new()
			var prog := float(GameState.research.progress.get(tid, 0.0))
			var cost := float(def.get("knowledge", 100.0))
			var eta := ""
			if idx == 0 and float(rv["active_eta_days"]) >= 0.0:
				eta = " · 约 %.0f 天" % float(rv["active_eta_days"])
			lbl.text = "%d. %s (%.0f%%)%s" % [idx + 1, str(def.get("name", tid)), (prog / maxf(1.0, cost)) * 100.0, eta]
			lbl.add_theme_font_size_override("font_size", 14)
			lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			row.add_child(lbl)
			var rm := Button.new()
			rm.text = "×"
			rm.custom_minimum_size = Vector2(30, 28)
			rm.size_flags_vertical = Control.SIZE_SHRINK_CENTER
			UIStyleKitScript.apply_compact_button(rm, 14, 6.0, 2.0)
			rm.pressed.connect(func(): p_on_dequeue.call(tid))
			row.add_child(rm)
			q_list.add_child(row)


static func _make_tech_card(p_item: Dictionary, p_on_queue: Callable, p_on_dequeue: Callable) -> PanelContainer:
	var status := str(p_item["status"])
	var accent := Color(0.24, 0.36, 0.54, 0.7)
	var bg := Color(0.06, 0.09, 0.16, 0.90)
	match status:
		"done":
			accent = UIStyleKitScript.COLOR_EMERALD
			bg = Color(0.06, 0.16, 0.14, 0.92)
		"active":
			accent = UIStyleKitScript.COLOR_CYAN
			bg = Color(0.07, 0.16, 0.25, 0.95)
		"queued":
			accent = UIStyleKitScript.COLOR_AMBER
			bg = Color(0.14, 0.13, 0.10, 0.92)
		"locked":
			accent = Color(0.20, 0.25, 0.34, 0.55)
			bg = Color(0.04, 0.06, 0.10, 0.65)

	var card := PanelContainer.new()
	card.add_theme_stylebox_override("panel", UIStyleKitScript.make_card_style(accent, bg, 3))
	var vb := VBoxContainer.new()
	vb.add_theme_constant_override("separation", 5)
	card.add_child(vb)

	var name_l := Label.new()
	name_l.text = str(p_item["name"])
	name_l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	name_l.add_theme_font_size_override("font_size", 16)
	name_l.add_theme_color_override("font_color", UIStyleKitScript.COLOR_MUTED if status == "locked" else UIStyleKitScript.COLOR_TEXT)
	vb.add_child(name_l)

	var cost_txt := "知识 %.0f" % float(p_item["knowledge"])
	if float(p_item["astro_data"]) > 0.0:
		cost_txt += " · 天象 %.0f" % float(p_item["astro_data"])
	var cost_l := Label.new()
	cost_l.text = cost_txt
	cost_l.add_theme_font_size_override("font_size", 13)
	cost_l.add_theme_color_override("font_color", UIStyleKitScript.COLOR_AMBER if float(p_item["astro_data"]) > 0.0 else UIStyleKitScript.COLOR_MUTED)
	vb.add_child(cost_l)

	var eff_l := Label.new()
	eff_l.text = str(p_item["effect"])
	eff_l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	eff_l.add_theme_font_size_override("font_size", 14)
	eff_l.add_theme_color_override("font_color", Color(0.78, 0.87, 0.98) if status != "locked" else Color(0.52, 0.58, 0.68))
	vb.add_child(eff_l)

	var tid := str(p_item["id"])
	if status == "active" or status == "queued":
		var bar := ProgressBar.new()
		bar.max_value = float(p_item["knowledge"])
		bar.value = float(p_item["progress"])
		bar.custom_minimum_size = Vector2(0, 10)
		bar.show_percentage = false
		vb.add_child(bar)
		var btn := Button.new()
		btn.text = "移出队列"
		UIStyleKitScript.apply_compact_button(btn, 14, 10.0, 5.0)
		btn.pressed.connect(func(): p_on_dequeue.call(tid))
		vb.add_child(btn)
	elif status == "available":
		var btn := Button.new()
		btn.text = "加入队列" if bool(p_item["can_queue"]) else str(p_item["block_reason"])
		btn.disabled = not bool(p_item["can_queue"])
		btn.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		UIStyleKitScript.apply_compact_button(btn, 14, 10.0, 5.0)
		btn.pressed.connect(func(): p_on_queue.call(tid))
		vb.add_child(btn)
	elif status == "done":
		var tag := Label.new()
		tag.text = "✓ 已掌握"
		tag.add_theme_font_size_override("font_size", 13)
		tag.add_theme_color_override("font_color", UIStyleKitScript.COLOR_EMERALD)
		vb.add_child(tag)

	return card


static func rebuild_chronicle_overlay(p_body: VBoxContainer, p_on_epitaph: Callable = Callable()) -> void:
	_clear_children(p_body)
	var ch: Dictionary = GameState.get_chronicle()
	if ch.is_empty():
		return
	var top_row := HBoxContainer.new()
	top_row.add_theme_constant_override("separation", 10)
	var stats := Label.new()
	stats.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	stats.text = "宇宙：%s（种子 %d） | 星系 #%d | 第 %d 号文明（轮回 %d 次） | 里程碑 %d/%d | 恒星融合幸存 %d | 改写撞星 %d" % [
		GameState.universe_name,
		int(ch.get("universe_seed", 0)),
		int(ch.get("star_systems_visited", 1)),
		int(ch.get("civilization_number", 184)),
		int(ch.get("rebirth_count", 0)),
		int(ch.get("milestones_done", 0)),
		int(ch.get("milestones_total", 8)),
		int(ch.get("mergers_survived", 0)),
		int(ch.get("impacts_averted", 0)),
	]
	stats.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	stats.add_theme_font_size_override("font_size", 14)
	stats.add_theme_color_override("font_color", UIStyleKitScript.COLOR_CYAN)
	top_row.add_child(stats)
	if p_on_epitaph.is_valid():
		var ep_btn := Button.new()
		ep_btn.text = "刻碑归档"
		UIStyleKitScript.apply_compact_button(ep_btn, 13, 10.0, 5.0)
		ep_btn.pressed.connect(p_on_epitaph)
		top_row.add_child(ep_btn)
	p_body.add_child(top_row)

	# 宇宙里程碑徽章架（无强制通关，以永续壮举记录文明高度）
	var m_grid := HFlowContainer.new()
	m_grid.add_theme_constant_override("h_separation", 6)
	m_grid.add_theme_constant_override("v_separation", 6)
	for m in ch.get("milestones", []):
		var ok := bool(m["achieved"])
		var badge := PanelContainer.new()
		var col := UIStyleKitScript.COLOR_EMERALD if ok else Color(0.24, 0.30, 0.40, 0.6)
		var bg := Color(0.06, 0.16, 0.14, 0.92) if ok else Color(0.05, 0.07, 0.12, 0.72)
		badge.add_theme_stylebox_override("panel", UIStyleKitScript.make_card_style(col, bg, 2))
		var ml := Label.new()
		ml.text = ("★ " if ok else "○ ") + str(m["title"]) + (" (D%d)" % int(m["day"]) if ok else "")
		ml.add_theme_font_size_override("font_size", 12)
		ml.add_theme_color_override("font_color", UIStyleKitScript.COLOR_EMERALD if ok else UIStyleKitScript.COLOR_MUTED)
		ml.tooltip_text = str(m["desc"])
		ml.mouse_filter = Control.MOUSE_FILTER_STOP
		badge.add_child(ml)
		m_grid.add_child(badge)
	p_body.add_child(m_grid)

	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	p_body.add_child(scroll)

	var pad := MarginContainer.new()
	pad.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	pad.add_theme_constant_override("margin_right", 10)
	scroll.add_child(pad)

	var list := VBoxContainer.new()
	list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	list.add_theme_constant_override("separation", 8)
	pad.add_child(list)

	var entries: Array = ch.get("entries", [])
	for i in range(entries.size() - 1, -1, -1):
		var e: Dictionary = entries[i]
		var card := PanelContainer.new()
		var col := UIStyleKitScript.COLOR_MUTED
		match str(e.get("kind", "")):
			"ruin": col = UIStyleKitScript.COLOR_AMBER
			"chaos", "gameover": col = UIStyleKitScript.COLOR_CORAL
			"milestone", "era", "tech", "space": col = UIStyleKitScript.COLOR_EMERALD
		card.add_theme_stylebox_override("panel", UIStyleKitScript.make_card_style(col, Color(0.06, 0.09, 0.16, 0.88), 3))
		var vb := VBoxContainer.new()
		vb.add_theme_constant_override("separation", 4)
		card.add_child(vb)
		var t := Label.new()
		t.text = "星系#%d · 第 %d 天 · %s" % [int(e.get("star_system", 1)), int(e.get("day", 0)), str(e.get("title", ""))]
		t.add_theme_font_size_override("font_size", 15)
		t.add_theme_color_override("font_color", col)
		vb.add_child(t)
		var b := Label.new()
		b.text = str(e.get("text", ""))
		b.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		b.add_theme_font_size_override("font_size", 14)
		vb.add_child(b)
		list.add_child(card)


static func rebuild_event_overlay(p_body: VBoxContainer, p_event: Dictionary, p_on_choose: Callable) -> void:
	_clear_children(p_body)
	if p_event.is_empty():
		return
	var text := Label.new()
	text.text = str(p_event.get("body", ""))
	text.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	text.add_theme_font_size_override("font_size", 16)
	p_body.add_child(text)

	for ch in p_event.get("choices", []):
		var cid := str(ch["id"])
		var cost: Dictionary = ch.get("cost", {})
		var ok := GameState.economy.can_afford(cost)
		var btn := Button.new()
		btn.text = str(ch["label"]) + ("" if ok else "（资源不足）")
		btn.disabled = not ok
		btn.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		btn.custom_minimum_size = Vector2(0, 46)
		btn.add_theme_font_size_override("font_size", 15)
		btn.pressed.connect(func(): p_on_choose.call(cid))
		p_body.add_child(btn)


static func rebuild_ending_overlay(p_body: VBoxContainer, p_can_continue: bool, p_on_continue: Callable, p_on_menu: Callable) -> void:
	_clear_children(p_body)
	var ep: Dictionary = GameState.get_epitaph_summary()
	var headline := Label.new()
	if not p_can_continue:
		headline.text = str(ep.get("reason", "母星纪元落幕"))
		headline.add_theme_color_override("font_color", UIStyleKitScript.COLOR_CORAL)
	else:
		headline.text = "《第 %d 号三体文明史诗碑铭》" % int(ep.get("civilization_number", 184))
		headline.add_theme_color_override("font_color", UIStyleKitScript.COLOR_CYAN)
	headline.add_theme_font_size_override("font_size", 21)
	headline.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	p_body.add_child(headline)

	var ark_line := "星海方舟：✓ 已启航播火四光年外（银河血脉永续）" if bool(ep.get("ark_fleet_launched", false)) else "星海方舟：未启航"
	var stats := Label.new()
	stats.text = "宇宙：%s（种子：%d）\n跨越星系：%d 个 · 当前存活恒星：%d 颗\n文明历时：第 %d 天（第 %d 年） · 历经 %d 次火种轮回\n最高时代：%s（科技 %d / %d） · 存世人口：%d\n宇宙战绩：双星耀斑幸存 %d 次 · 恒星融合幸存 %d 次 · 引擎改写撞星 %d 次\n宇宙里程碑：%d / %d · 遗迹发掘：%d / %d\n%s" % [
		str(ep.get("universe_name", "")),
		int(ep.get("universe_seed", 0)),
		int(ep.get("star_systems_visited", 1)),
		int(ep.get("alive_stars", 3)),
		int(ep.get("days_survived", 0)),
		int(floor(float(ep.get("days_survived", 0)) / 400.0)) + 1,
		int(ep.get("rebirth_count", 0)),
		str(ep.get("era_name", "原始时代")),
		int(ep.get("techs_done", 0)),
		int(ep.get("techs_total", 41)),
		int(ep.get("population", 0)),
		int(ep.get("flares_survived", 0)),
		int(ep.get("mergers_survived", 0)),
		int(ep.get("impacts_averted", 0)),
		int(ep.get("milestones_done", 0)),
		int(ep.get("milestones_total", 8)),
		int(ep.get("ruins_excavated", 0)),
		int(ep.get("ruins_total", 6)),
		ark_line,
	]
	stats.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	stats.add_theme_font_size_override("font_size", 15)
	p_body.add_child(stats)

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 12)
	if p_can_continue:
		var cont := Button.new()
		cont.text = "继续无尽宇宙演化"
		cont.custom_minimum_size = Vector2(0, 46)
		cont.add_theme_font_size_override("font_size", 16)
		cont.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		cont.pressed.connect(p_on_continue)
		row.add_child(cont)
	var menu := Button.new()
	menu.text = "返回主菜单"
	menu.custom_minimum_size = Vector2(0, 46)
	menu.add_theme_font_size_override("font_size", 16)
	menu.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	menu.pressed.connect(p_on_menu)
	row.add_child(menu)
	p_body.add_child(row)
