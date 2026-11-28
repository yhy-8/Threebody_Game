extends Control
## Knowledge-evolution screen with docked node inspector, live project manager,
## compact hover hint, and explicit anti-misclick action buttons.

const KnowledgeSystemScript = preload("res://scripts/simulation/knowledge_system.gd")
const UIStyleKitScript = preload("res://scripts/ui/ui_style_kit.gd")

var _refresh_elapsed: float = 0.0
var _selected_node_id: String = ""
var _hovered_node_id: String = ""
var _last_docked_projects_sig: String = ""


func _ready() -> void:
	EventBus.screen_changed.emit("knowledge_tree")
	%BackButton.pressed.connect(_on_back_pressed)
	%ResetViewButton.pressed.connect(_on_reset_view)
	%KnowledgePolicyButton.pressed.connect(_on_knowledge_policy_pressed)
	%ProjectsButton.pressed.connect(_open_project_manager)
	%CloseProjectsButton.pressed.connect(_close_project_manager)
	%NodeActionButton.pressed.connect(_on_inspector_action_pressed)
	%TechTreeContainer.node_clicked.connect(_on_node_clicked)
	%TechTreeContainer.node_double_clicked.connect(_on_node_double_clicked)
	%TechTreeContainer.node_hovered.connect(_on_node_hovered)
	%DomainFilter.item_selected.connect(_on_domain_selected)
	%SearchInput.text_changed.connect(_on_search_changed)
	%RiskViewButton.toggled.connect(_on_risk_toggled)
	EventBus.game_paused.connect(_on_global_pause_changed)
	_setup_filters()
	_select_initial_interesting_node()
	_refresh_display()


func _select_initial_interesting_node() -> void:
	if not GameState.game_started or GameState.knowledge_system == null:
		return
	var visible_nodes: Array = GameState.knowledge_system.get_visible_nodes()
	for preferred_state in [
		KnowledgeSystemScript.KnowledgeState.RESEARCHING,
		KnowledgeSystemScript.KnowledgeState.RESEARCHABLE,
		KnowledgeSystemScript.KnowledgeState.MASTERED,
		KnowledgeSystemScript.KnowledgeState.INSIGHT,
	]:
		for node_value in visible_nodes:
			var view: Dictionary = node_value
			if int(view.get("state", 0)) == preferred_state:
				_selected_node_id = str(view.get("id", ""))
				%TechTreeContainer.set_selected_node(_selected_node_id)
				return
	if not visible_nodes.is_empty():
		_selected_node_id = str(visible_nodes[0].get("id", ""))
		%TechTreeContainer.set_selected_node(_selected_node_id)


func _process(p_delta: float) -> void:
	_refresh_elapsed += p_delta
	if _refresh_elapsed >= 0.25:
		_refresh_elapsed = 0.0
		_refresh_display()


func _input(event: InputEvent) -> void:
	if event.is_action_pressed("ui_cancel") and %ProjectOverlay.visible:
		get_viewport().set_input_as_handled()
		_close_project_manager()


func _on_global_pause_changed(p_paused: bool) -> void:
	_show_message("模拟已暂停" if p_paused else "模拟已继续", true)


func _setup_filters() -> void:
	%DomainFilter.clear()
	%DomainFilter.add_item("全部领域")
	%DomainFilter.set_item_metadata(0, "all")
	if GameState.knowledge_system == null:
		return
	var names := {
		"memory": "社会记忆", "measurement": "数学测量", "materials": "工具材料", "energy": "工程能源",
		"astronomy": "天文航天", "life": "生命环境", "survival": "生存庇护", "natural_law": "自然规律", "engineering": "复杂工程",
	}
	for domain in GameState.knowledge_system.graph.get_domains():
		%DomainFilter.add_item(names.get(domain, domain))
		%DomainFilter.set_item_metadata(%DomainFilter.item_count - 1, domain)


func _refresh_display() -> void:
	if not GameState.game_started or GameState.knowledge_system == null:
		return
	var rates: Dictionary = GameState.research_output_rate
	%PointsLabel.text = "研究吞吐：基础 %.2f/天 · 应用 %.2f/天 · 理论 %.2f/天" % [
		rates.get("basic", 0.0), rates.get("applied", 0.0), rates.get("theoretical", 0.0),
	]
	var research_ids: Array = GameState.research_project_system.get_unfinished_project_ids()
	var engineering_ids: Array = GameState.engineering_project_system.get_unfinished_project_ids()
	%ResearchLabel.text = "研究 %d/%d · 工程 %d/%d · 知识岗位 %d 人%s" % [
		research_ids.size(), GameState.research_project_system.MAX_ACTIVE_SLOTS,
		engineering_ids.size(), GameState.engineering_project_system.MAX_ACTIVE_SLOTS,
		GameState.entities.external_reserved_workers,
		" · 已暂停" if GameState.paused else "",
	]
	%ProjectsButton.text = "项目管理（%d）" % (research_ids.size() + engineering_ids.size())
	_refresh_selected_inspector()
	_refresh_docked_projects()
	if %ProjectOverlay.visible:
		_rebuild_project_manager()
	%TechTreeContainer.queue_redraw()


func _on_node_clicked(p_node_id: String) -> void:
	_selected_node_id = p_node_id
	%TechTreeContainer.set_selected_node(p_node_id)
	_refresh_selected_inspector()


func _on_node_double_clicked(p_node_id: String) -> void:
	_selected_node_id = p_node_id
	%TechTreeContainer.set_selected_node(p_node_id)
	_execute_node_primary_action(p_node_id)


func _on_inspector_action_pressed() -> void:
	if _selected_node_id.is_empty():
		return
	_execute_node_primary_action(_selected_node_id)


func _execute_node_primary_action(p_node_id: String) -> void:
	if GameState.knowledge_system == null:
		return
	var view: Dictionary = GameState.knowledge_system.get_node_view(p_node_id)
	if view.is_empty():
		return
	var state := int(view.get("state", 0))
	var result: Dictionary
	match state:
		KnowledgeSystemScript.KnowledgeState.RUMOR:
			result = {"success": false, "message": "这仍是模糊方向；继续真实观察、生产或实验以积累线索。"}
		KnowledgeSystemScript.KnowledgeState.INSIGHT:
			var missing: Dictionary = view.get("missing_evidence", {})
			result = {"success": false, "message": "已理解问题，但仍缺少证据：%s" % _format_missing(missing)}
		KnowledgeSystemScript.KnowledgeState.RESEARCHABLE:
			result = GameState.start_knowledge_research(p_node_id)
		KnowledgeSystemScript.KnowledgeState.RESEARCHING:
			result = GameState.toggle_knowledge_research(p_node_id)
		KnowledgeSystemScript.KnowledgeState.MASTERED:
			result = _start_or_toggle_engineering(p_node_id, view)
		KnowledgeSystemScript.KnowledgeState.APPLIED:
			result = {"success": false, "message": "该知识已完成理论与工程化。"}
		KnowledgeSystemScript.KnowledgeState.DEGRADED:
			_on_knowledge_policy_pressed()
			return
		_:
			result = {"success": false, "message": "当前状态不能操作"}
	_show_message(result.get("message", ""), result.get("success", false))
	_last_docked_projects_sig = ""
	_refresh_display()


func _refresh_selected_inspector() -> void:
	if _selected_node_id.is_empty() or GameState.knowledge_system == null:
		%NodeTitleLabel.text = "选择左侧任意节点"
		%NodeStateLabel.text = "点击图谱节点查看现象、假说、缺失证据与工程路径"
		%NodeDetailRich.text = ""
		%TransmissionBox.visible = false
		%NodeActionButton.disabled = true
		%NodeActionButton.text = "请先选择一个知识节点"
		UIStyleKitScript.clear_button_accent(%NodeActionButton)
		return
	var view: Dictionary = GameState.knowledge_system.get_node_view(_selected_node_id)
	if view.is_empty():
		return
	var state := int(view.get("state", 0))
	%NodeTitleLabel.text = str(view.get("display_name", _selected_node_id))
	%NodeStateLabel.text = "状态：%s" % str(view.get("state_name", ""))

	var lines: Array[String] = []
	lines.append(str(view.get("description", "")))
	if view.has("hypothesis"):
		lines.append("\n[color=#9ed4ff][b]当前假说[/b]：%s[/color]" % view.get("hypothesis", ""))
	if state == KnowledgeSystemScript.KnowledgeState.RUMOR:
		lines.append("\n线索强度：[b]%.0f%%[/b]\n[color=#9aa8c4]未知效果不会在此阶段泄露；通过地表观测、生产经验或事件继续积累线索。[/color]" % (float(view.get("clue_strength", 0.0)) * 100.0))
		%NodeDetailRich.text = "\n".join(lines)
		%TransmissionBox.visible = false
	else:
		var missing: Dictionary = view.get("missing_evidence", {})
		if not missing.is_empty():
			lines.append("\n[color=#ffd26e][b]尚缺证据[/b]：%s[/color]" % _format_missing(missing))
		if view.has("research_requirements"):
			var req: Dictionary = view.get("research_requirements", {})
			lines.append("\n[b]理论研究需求[/b]：%.1f 工作量 · %d 人 · %s吞吐" % [
				req.get("work_required", 0.0), req.get("workers", 0), req.get("throughput_type", "basic"),
			])
		var engineering: Array = view.get("engineering_projects", [])
		if not engineering.is_empty():
			lines.append("\n[b]工程化路径[/b]")
			for project_value in engineering:
				var project: Dictionary = project_value
				lines.append("• %s：%.1f 工作量，%d 人" % [project.get("name", ""), project.get("work_required", 0.0), project.get("workers", 0)])
		if state == KnowledgeSystemScript.KnowledgeState.DEGRADED:
			lines.append("\n[color=#ff7870][b]衰退原因[/b]：%s[/color]" % ", ".join(view.get("degradation_factors", [])))
		%NodeDetailRich.text = "\n".join(lines)

		%TransmissionBox.visible = true
		var living := float(view.get("living_transmission", 0.0))
		var record := float(view.get("record_integrity", 0.0))
		var practice := float(view.get("practice_level", 0.0))
		%LivingLabel.text = "活态传承  %.0f%%" % (living * 100.0)
		%LivingBar.value = living
		UIStyleKitScript.set_progress_color(%LivingBar, _health_bar_color(living))
		%RecordLabel.text = "记录完整度  %.0f%%" % (record * 100.0)
		%RecordBar.value = record
		UIStyleKitScript.set_progress_color(%RecordBar, _health_bar_color(record))
		%PracticeLabel.text = "实践熟练度  %.0f%%" % (practice * 100.0)
		%PracticeBar.value = practice
		UIStyleKitScript.set_progress_color(%PracticeBar, _health_bar_color(practice))

	# Explicit Action Button State
	UIStyleKitScript.clear_button_accent(%NodeActionButton)
	match state:
		KnowledgeSystemScript.KnowledgeState.RUMOR:
			%NodeActionButton.disabled = true
			%NodeActionButton.text = "线索积累中（继续观测或生产）"
		KnowledgeSystemScript.KnowledgeState.INSIGHT:
			%NodeActionButton.disabled = true
			%NodeActionButton.text = "证据不足，暂不可立项"
		KnowledgeSystemScript.KnowledgeState.RESEARCHABLE:
			%NodeActionButton.disabled = false
			%NodeActionButton.text = "▶ 启动理论研究"
			UIStyleKitScript.apply_button_accent(%NodeActionButton, UIStyleKitScript.COLOR_CYAN, 0.24)
		KnowledgeSystemScript.KnowledgeState.RESEARCHING:
			var proj: Dictionary = GameState.research_project_system.get_project(_selected_node_id)
			var is_paused := bool(proj.get("manual_paused", false))
			%NodeActionButton.disabled = false
			%NodeActionButton.text = "▶ 继续理论研究（%.0f%%）" % (float(view.get("research_progress", 0.0)) * 100.0) if is_paused else "⏸ 暂停理论研究（%.0f%%）" % (float(view.get("research_progress", 0.0)) * 100.0)
			UIStyleKitScript.apply_button_accent(%NodeActionButton, UIStyleKitScript.COLOR_AMBER, 0.24)
		KnowledgeSystemScript.KnowledgeState.MASTERED:
			var projects: Array = view.get("engineering_projects", [])
			if projects.is_empty():
				%NodeActionButton.disabled = true
				%NodeActionButton.text = "理论已掌握（后续分支已显露）"
			else:
				var first_pid := str(projects[0].get("id", ""))
				var existing: Dictionary = GameState.engineering_project_system.get_project(_selected_node_id, first_pid)
				%NodeActionButton.disabled = false
				if not existing.is_empty() and not existing.get("completed", false):
					var is_paused := bool(existing.get("manual_paused", false))
					%NodeActionButton.text = "▶ 继续工程化" if is_paused else "⏸ 暂停工程化"
					UIStyleKitScript.apply_button_accent(%NodeActionButton, UIStyleKitScript.COLOR_AMBER, 0.24)
				else:
					%NodeActionButton.text = "⚙ 启动工程化：%s" % str(projects[0].get("name", ""))
					UIStyleKitScript.apply_button_accent(%NodeActionButton, UIStyleKitScript.COLOR_EMERALD, 0.24)
		KnowledgeSystemScript.KnowledgeState.APPLIED:
			%NodeActionButton.disabled = true
			%NodeActionButton.text = "✓ 已完成理论与工程化应用"
		KnowledgeSystemScript.KnowledgeState.DEGRADED:
			%NodeActionButton.disabled = false
			%NodeActionButton.text = "前往知识政策恢复传承 →"
			UIStyleKitScript.apply_button_accent(%NodeActionButton, UIStyleKitScript.COLOR_CORAL, 0.24)
		_:
			%NodeActionButton.disabled = true
			%NodeActionButton.text = "不可操作"


func _health_bar_color(p_val: float) -> Color:
	if p_val >= 0.65:
		return UIStyleKitScript.COLOR_EMERALD
	if p_val >= 0.35:
		return UIStyleKitScript.COLOR_AMBER
	return UIStyleKitScript.COLOR_CORAL


func _refresh_docked_projects() -> void:
	if GameState.research_project_system == null or GameState.engineering_project_system == null:
		return
	var research_views: Array = GameState.research_project_system.get_project_views(GameState.research_output_rate)
	var engineering_views: Array = GameState.engineering_project_system.get_project_views(GameState.research_output_rate)
	var sig_parts: Array[String] = []
	for v in research_views:
		sig_parts.append("r:%s:%d:%d:%s" % [v.get("node_id", ""), int(v.get("workers", 0)), int(round(float(v.get("progress", 0.0)) * 100.0)), str(v.get("manual_paused", false))])
	for v in engineering_views:
		sig_parts.append("e:%s:%s:%d:%d:%s" % [v.get("node_id", ""), v.get("project_id", ""), int(v.get("workers", 0)), int(round(float(v.get("progress", 0.0)) * 100.0)), str(v.get("manual_paused", false))])
	var sig := "|".join(sig_parts)
	if sig == _last_docked_projects_sig:
		return
	_last_docked_projects_sig = sig

	for child in %DockedProjectList.get_children():
		child.queue_free()
	if research_views.is_empty() and engineering_views.is_empty():
		var empty := Label.new()
		empty.text = "暂无进行中的项目。选择可研究或已掌握节点并点击上方按钮立项。"
		empty.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		empty.add_theme_font_size_override("font_size", 13)
		empty.add_theme_color_override("font_color", UIStyleKitScript.COLOR_MUTED)
		%DockedProjectList.add_child(empty)
		return
	for view_value in research_views:
		%DockedProjectList.add_child(_make_docked_project_card(view_value, "research"))
	for view_value in engineering_views:
		%DockedProjectList.add_child(_make_docked_project_card(view_value, "engineering"))


func _make_docked_project_card(p_view: Dictionary, p_kind: String) -> PanelContainer:
	var paused := bool(p_view.get("manual_paused", false))
	var accent := UIStyleKitScript.COLOR_MUTED if paused else (UIStyleKitScript.COLOR_AMBER if p_kind == "research" else UIStyleKitScript.COLOR_EMERALD)
	var card := PanelContainer.new()
	card.add_theme_stylebox_override("panel", UIStyleKitScript.make_card_style(accent, Color(0.06, 0.10, 0.18, 0.94), 3))
	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 4)
	card.add_child(vbox)

	var title := Label.new()
	var eta_text := "预计 %.1f 天" % p_view.get("eta_days", 0.0) if float(p_view.get("eta_days", -1.0)) >= 0.0 else "暂无法预计"
	title.text = "%s · %s" % ["理论" if p_kind == "research" else "工程", p_view.get("display_name", "")]
	title.add_theme_font_size_override("font_size", 15)
	title.add_theme_color_override("font_color", accent.lightened(0.25))
	vbox.add_child(title)

	var bar := ProgressBar.new()
	bar.min_value = 0.0
	bar.max_value = 1.0
	bar.value = float(p_view.get("progress", 0.0))
	bar.custom_minimum_size = Vector2(0.0, 12.0)
	bar.show_percentage = true
	UIStyleKitScript.set_progress_color(bar, accent)
	vbox.add_child(bar)

	var meta := Label.new()
	meta.text = "%d 人 · %.2f/天 · %s" % [int(p_view.get("workers", 0)), float(p_view.get("daily_rate", 0.0)), "已暂停" if paused else eta_text]
	meta.add_theme_font_size_override("font_size", 13)
	meta.add_theme_color_override("font_color", Color(0.72, 0.80, 0.94))
	vbox.add_child(meta)

	var actions := HBoxContainer.new()
	actions.add_theme_constant_override("separation", 6)
	var minus_btn := Button.new()
	minus_btn.text = "−1"
	minus_btn.custom_minimum_size = Vector2(46.0, 32.0)
	minus_btn.disabled = int(p_view.get("workers", 0)) <= int(p_view.get("minimum_workers", 1))
	var plus_btn := Button.new()
	plus_btn.text = "+1"
	plus_btn.custom_minimum_size = Vector2(46.0, 32.0)
	plus_btn.disabled = int(p_view.get("workers", 0)) >= int(p_view.get("maximum_workers", 1)) or GameState.entities.get_idle_population() <= 0
	var pause_btn := Button.new()
	pause_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	pause_btn.custom_minimum_size = Vector2(72.0, 32.0)
	pause_btn.text = "继续" if paused else "暂停"

	if p_kind == "research":
		var nid := str(p_view.get("node_id", ""))
		minus_btn.pressed.connect(_change_research_workers.bind(nid, -1))
		plus_btn.pressed.connect(_change_research_workers.bind(nid, 1))
		pause_btn.pressed.connect(_toggle_research_project.bind(nid))
	else:
		var nid := str(p_view.get("node_id", ""))
		var pid := str(p_view.get("project_id", ""))
		minus_btn.pressed.connect(_change_engineering_workers.bind(nid, pid, -1))
		plus_btn.pressed.connect(_change_engineering_workers.bind(nid, pid, 1))
		pause_btn.pressed.connect(_toggle_engineering_project.bind(nid, pid))
	actions.add_child(minus_btn)
	actions.add_child(plus_btn)
	actions.add_child(pause_btn)
	vbox.add_child(actions)
	return card


func _start_or_toggle_engineering(p_node_id: String, p_view: Dictionary) -> Dictionary:
	var project_definitions: Array = p_view.get("engineering_projects", [])
	if project_definitions.is_empty():
		return {"success": false, "message": "该节点是理论知识，没有独立工程化项目；其后续分支已经显露。"}
	for project_value in project_definitions:
		var project: Dictionary = project_value
		var project_id := str(project.get("id", ""))
		var existing: Dictionary = GameState.engineering_project_system.get_project(p_node_id, project_id)
		if not existing.is_empty() and not existing.get("completed", false):
			return GameState.toggle_knowledge_engineering(p_node_id, project_id)
	return GameState.start_knowledge_engineering(p_node_id, str(project_definitions[0].get("id", "")))


func _open_project_manager() -> void:
	%ProjectOverlay.visible = true
	_rebuild_project_manager()


func _close_project_manager() -> void:
	%ProjectOverlay.visible = false


func _rebuild_project_manager() -> void:
	if GameState.research_project_system == null or GameState.engineering_project_system == null:
		%ProjectSummary.text = "当前没有进行中的游戏。"
		return
	for child in %ProjectList.get_children():
		child.queue_free()
	var research_views: Array = GameState.research_project_system.get_project_views(
		GameState.research_output_rate
	)
	var engineering_views: Array = GameState.engineering_project_system.get_project_views(
		GameState.research_output_rate
	)
	%ProjectSummary.text = "研究槽 %d/%d · 工程槽 %d/%d · 当前占用知识/教育/在途岗位 %d 人\n暂停会释放项目人员，但仍占用项目槽；进度和已耗材料保留。" % [
		research_views.size(), GameState.research_project_system.MAX_ACTIVE_SLOTS,
		engineering_views.size(), GameState.engineering_project_system.MAX_ACTIVE_SLOTS,
		GameState.entities.external_reserved_workers,
	]
	if research_views.is_empty() and engineering_views.is_empty():
		var empty_label := Label.new()
		empty_label.text = "当前没有未完成项目。点击知识节点并在右侧立项可建立研究或工程项目。"
		empty_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		%ProjectList.add_child(empty_label)
		return
	for view_value in research_views:
		_add_project_card(view_value, "research")
	for view_value in engineering_views:
		_add_project_card(view_value, "engineering")


func _add_project_card(p_view: Dictionary, p_kind: String) -> void:
	var card := PanelContainer.new()
	card.custom_minimum_size = Vector2(0.0, 108.0)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	card.add_child(row)
	var status_label := Label.new()
	status_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	var status := "进行中"
	if bool(p_view.get("manual_paused", false)):
		status = "玩家暂停"
	elif not str(p_view.get("pause_reason", "")).is_empty():
		status = "受阻：%s" % p_view.get("pause_reason", "")
	var eta_text := (
		"预计 %.1f 天" % p_view.get("eta_days", 0.0)
		if float(p_view.get("eta_days", -1.0)) >= 0.0
		else "暂无可计算完成时间"
	)
	status_label.text = "%s · %s\n进度 %.1f%% · %d 人 · %.2f 工作量/天 · %s" % [
		"理论研究" if p_kind == "research" else "工程化",
		p_view.get("display_name", ""),
		float(p_view.get("progress", 0.0)) * 100.0,
		p_view.get("workers", 0),
		p_view.get("daily_rate", 0.0),
		"%s · %s" % [status, eta_text],
	]
	row.add_child(status_label)
	var minus_button := Button.new()
	minus_button.text = "−1"
	minus_button.tooltip_text = "减少一名项目人员并释放劳动力"
	minus_button.disabled = int(p_view.get("workers", 0)) <= int(p_view.get("minimum_workers", 1))
	if p_kind == "research":
		minus_button.pressed.connect(_change_research_workers.bind(str(p_view.get("node_id", "")), -1))
	else:
		minus_button.pressed.connect(_change_engineering_workers.bind(str(p_view.get("node_id", "")), str(p_view.get("project_id", "")), -1))
	row.add_child(minus_button)
	var plus_button := Button.new()
	plus_button.text = "+1"
	plus_button.tooltip_text = "增加一名项目人员；仍受闲置人口与项目上限约束"
	plus_button.disabled = (
		int(p_view.get("workers", 0)) >= int(p_view.get("maximum_workers", 1))
		or GameState.entities.get_idle_population() <= 0
	)
	if p_kind == "research":
		plus_button.pressed.connect(_change_research_workers.bind(str(p_view.get("node_id", "")), 1))
	else:
		plus_button.pressed.connect(_change_engineering_workers.bind(str(p_view.get("node_id", "")), str(p_view.get("project_id", "")), 1))
	row.add_child(plus_button)
	var pause_button := Button.new()
	pause_button.custom_minimum_size = Vector2(96.0, 46.0)
	pause_button.text = "继续" if bool(p_view.get("manual_paused", false)) else "暂停"
	if p_kind == "research":
		pause_button.pressed.connect(_toggle_research_project.bind(str(p_view.get("node_id", ""))))
	else:
		pause_button.pressed.connect(_toggle_engineering_project.bind(str(p_view.get("node_id", "")), str(p_view.get("project_id", ""))))
	row.add_child(pause_button)
	%ProjectList.add_child(card)


func _change_research_workers(p_node_id: String, p_delta: int) -> void:
	var project: Dictionary = GameState.research_project_system.get_project(p_node_id)
	var result: Dictionary = GameState.set_knowledge_research_workers(
		p_node_id, int(project.get("workers", 0)) + p_delta
	)
	_show_project_message(result)


func _change_engineering_workers(p_node_id: String, p_project_id: String, p_delta: int) -> void:
	var project: Dictionary = GameState.engineering_project_system.get_project(p_node_id, p_project_id)
	var result: Dictionary = GameState.set_knowledge_engineering_workers(
		p_node_id, p_project_id, int(project.get("workers", 0)) + p_delta
	)
	_show_project_message(result)


func _toggle_research_project(p_node_id: String) -> void:
	_show_project_message(GameState.toggle_knowledge_research(p_node_id))


func _toggle_engineering_project(p_node_id: String, p_project_id: String) -> void:
	_show_project_message(GameState.toggle_knowledge_engineering(p_node_id, p_project_id))


func _show_project_message(p_result: Dictionary) -> void:
	var ok := bool(p_result.get("success", false))
	var msg := str(p_result.get("message", ""))
	%ProjectMessageLabel.text = msg
	%ProjectMessageLabel.modulate = UIStyleKitScript.COLOR_EMERALD if ok else UIStyleKitScript.COLOR_CORAL
	_show_message(msg, ok)
	_last_docked_projects_sig = ""
	_refresh_display()


func _on_node_hovered(p_node_id: String, p_local_position: Vector2) -> void:
	_hovered_node_id = p_node_id
	if p_node_id.is_empty() or p_node_id == _selected_node_id:
		%TooltipPanel.visible = false
		return
	var view: Dictionary = GameState.knowledge_system.get_node_view(p_node_id) if GameState.knowledge_system != null else {}
	if view.is_empty():
		%TooltipPanel.visible = false
		return
	%TooltipLabel.text = "[b]%s[/b]  [color=#8fd8ff]%s[/color]\n[color=#a8b8d6]%s[/color]" % [
		str(view.get("display_name", "")),
		str(view.get("state_name", "")),
		str(view.get("description", "")).left(52),
	]
	%TooltipPanel.visible = true
	var desired: Vector2 = %TechTreeContainer.global_position + p_local_position + Vector2(18.0, 18.0)
	desired.x = minf(desired.x, %TechTreeContainer.global_position.x + %TechTreeContainer.size.x - %TooltipPanel.size.x - 10.0)
	desired.y = minf(desired.y, size.y - %TooltipPanel.size.y - 12.0)
	%TooltipPanel.global_position = desired


func _format_missing(p_missing: Dictionary) -> String:
	if p_missing.is_empty():
		return "前置知识或条件"
	var parts: Array[String] = []
	for evidence_type in p_missing:
		parts.append("%s %.1f" % [evidence_type, p_missing[evidence_type]])
	return "、".join(parts)


func _show_message(p_text: String, p_success: bool) -> void:
	%MessageLabel.text = p_text
	%MessageLabel.modulate = UIStyleKitScript.COLOR_EMERALD if p_success else UIStyleKitScript.COLOR_CORAL


func _on_reset_view() -> void:
	%TechTreeContainer.reset_view()


func _on_domain_selected(p_index: int) -> void:
	%TechTreeContainer.set_domain_filter(str(%DomainFilter.get_item_metadata(p_index)))


func _on_search_changed(p_text: String) -> void:
	%TechTreeContainer.set_search_text(p_text)


func _on_risk_toggled(p_enabled: bool) -> void:
	%TechTreeContainer.set_risk_view(p_enabled)


func _on_knowledge_policy_pressed() -> void:
	get_tree().change_scene_to_file("res://scenes/knowledge/knowledge_policy.tscn")


func _on_back_pressed() -> void:
	get_tree().change_scene_to_file("res://scenes/game/main_screen.tscn")
