extends Control
## Planet-zone browser, construction screen, and workforce management with
## structured cards, visual health/occupancy bars, and section filtering.

const EntityManagerScript = preload("res://scripts/simulation/entity_manager.gd")
const UIStyleKitScript = preload("res://scripts/ui/ui_style_kit.gd")

var view_mode: String = "temperature"
var selected_zone_id: int = -1
var _active_tab: String = "all"
var _refresh_elapsed: float = 0.0
var _detail_structure_signature: String = ""
var _detail_labels: Dictionary = {}
var _breeder_controls: Dictionary = {}
var _building_controls: Dictionary = {}
var _migration_controls: Dictionary = {}
var _tab_sections: Dictionary = {}
var _tab_buttons: Dictionary = {}


func _ready() -> void:
	EventBus.screen_changed.emit("zone_view")
	%BackButton.pressed.connect(_on_back_pressed)
	%ModeNatural.pressed.connect(_set_mode.bind("natural"))
	%ModeTemp.pressed.connect(_set_mode.bind("temperature"))
	%ModeRadiation.pressed.connect(_set_mode.bind("radiation"))
	%ModeLight.pressed.connect(_set_mode.bind("light"))
	%ModePopulation.pressed.connect(_set_mode.bind("population"))
	%ModeShelterGap.pressed.connect(_set_mode.bind("shelter_gap"))
	%ModeFood.pressed.connect(_set_mode.bind("food"))
	%FocusButton.pressed.connect(_on_focus_pressed)
	%PlanetGlobeView.zone_selected.connect(_on_zone_selected)
	%CloseBuildButton.pressed.connect(_close_build_menu)
	EventBus.game_paused.connect(_on_global_pause_changed)
	%PlanetGlobeView.set_view_mode(view_mode)
	if GameState.game_started:
		selected_zone_id = GameState.observed_zone_id
		%PlanetGlobeView.set_selected_zone(selected_zone_id)
		%PlanetGlobeView.focus_on_zone(selected_zone_id, true)
	_set_mode(view_mode)
	_refresh_data()


func _process(p_delta: float) -> void:
	_refresh_elapsed += p_delta
	if _refresh_elapsed >= 0.25:
		_refresh_elapsed = 0.0
		_refresh_data()


func _input(event: InputEvent) -> void:
	if event.is_action_pressed("ui_cancel") and %BuildOverlay.visible:
		get_viewport().set_input_as_handled()
		_close_build_menu()
	elif event is InputEventKey and event.pressed and event.keycode == KEY_TAB:
		var modes := ["natural", "temperature", "radiation", "light", "population", "shelter_gap", "food"]
		_set_mode(modes[(modes.find(view_mode) + 1) % modes.size()])
		get_viewport().set_input_as_handled()
	elif event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_R:
		_on_focus_pressed()
		get_viewport().set_input_as_handled()


func _on_focus_pressed() -> void:
	if selected_zone_id >= 0:
		%PlanetGlobeView.focus_on_zone(selected_zone_id, false)


func _on_global_pause_changed(p_paused: bool) -> void:
	_show_message("模拟已暂停" if p_paused else "模拟已继续", true)


func _set_mode(p_mode: String) -> void:
	view_mode = p_mode
	%PlanetGlobeView.set_view_mode(p_mode)
	var mode_buttons := {
		"natural": %ModeNatural,
		"temperature": %ModeTemp,
		"radiation": %ModeRadiation,
		"light": %ModeLight,
		"population": %ModePopulation,
		"shelter_gap": %ModeShelterGap,
		"food": %ModeFood,
	}
	for mode_id in mode_buttons:
		var btn: Button = mode_buttons[mode_id]
		var active: bool = mode_id == p_mode
		btn.button_pressed = active
		if active:
			UIStyleKitScript.apply_button_accent(btn, UIStyleKitScript.COLOR_CYAN, 0.24)
		else:
			UIStyleKitScript.clear_button_accent(btn)


func _refresh_data(p_force_detail_rebuild: bool = false) -> void:
	if not GameState.game_started:
		return
	%PlanetGlobeView.refresh_from_state(GameState.get_state())
	var signature := _get_detail_structure_signature()
	if p_force_detail_rebuild or signature != _detail_structure_signature:
		_rebuild_detail()
	else:
		_update_detail_values()


func _on_zone_selected(p_zone_id: int) -> void:
	selected_zone_id = p_zone_id
	GameState.set_observed_zone(p_zone_id)
	%PlanetGlobeView.set_selected_zone(p_zone_id)
	_rebuild_detail()


func _get_detail_structure_signature() -> String:
	var building_ids: Array[String] = []
	if selected_zone_id >= 0:
		var knowledge: Dictionary = GameState.get_zone_knowledge(selected_zone_id)
		if int(knowledge.get("level", 0)) >= GameState.settlement_system.ZoneKnowledgeLevel.FAMILIAR:
			for building in GameState.entities.get_buildings_in_zone(selected_zone_id):
				building_ids.append(str(building.id))
	var operation_parts: Array[String] = []
	if GameState.region_movement_system != null:
		for operation_id in GameState.region_movement_system.operations:
			var operation: Dictionary = GameState.region_movement_system.operations[operation_id]
			operation_parts.append("%s:%d:%d" % [operation_id, int(operation.get("status", -1)), int(operation.get("current_zone_id", -1))])
	var settlement_type := "none"
	if selected_zone_id >= 0 and GameState.settlement_system != null:
		settlement_type = str(GameState.settlement_system.get_settlement(selected_zone_id).get("type", "none"))
	var ruin_stage := "none"
	if selected_zone_id >= 0:
		var rv: Dictionary = GameState.get_zone_ruin_view(selected_zone_id)
		ruin_stage = "%s:%s" % [str(rv.get("stage", "none")), str(rv.get("can_excavate", false))]
	return "%d:%s:%s:%s:%s" % [selected_zone_id, settlement_type, ruin_stage, ",".join(building_ids), ",".join(operation_parts)]


func _rebuild_detail() -> void:
	if not GameState.game_started:
		return
	var detail: VBoxContainer = %DetailVBox
	_clear_children(detail)
	_detail_labels.clear()
	_breeder_controls.clear()
	_building_controls.clear()
	_migration_controls.clear()
	_tab_sections.clear()
	_tab_buttons.clear()

	# ── Pinned Compact Global Workforce & Breeder Card ──
	var global_card := PanelContainer.new()
	global_card.add_theme_stylebox_override("panel", UIStyleKitScript.make_card_style(UIStyleKitScript.COLOR_CYAN, Color(0.055, 0.095, 0.17, 0.94), 3))
	var global_box := VBoxContainer.new()
	global_box.add_theme_constant_override("separation", 6)
	global_card.add_child(global_box)
	global_box.add_child(UIStyleKitScript.make_section_header("全球态势与生育调度", UIStyleKitScript.COLOR_CYAN))
	_add_detail_label(global_box, "global_env")
	_add_detail_label(global_box, "population")
	global_box.add_child(_make_breeder_row())
	detail.add_child(global_card)

	# ── Section Filter Tabs ──
	var tab_row := HBoxContainer.new()
	tab_row.add_theme_constant_override("separation", 6)
	for tab_spec in [
		["all", "全部视图"],
		["facilities", "设施与人力"],
		["logistics", "拓荒与物流"],
	]:
		var btn := Button.new()
		btn.text = tab_spec[1]
		btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		btn.custom_minimum_size = Vector2(0.0, 36.0)
		btn.pressed.connect(_set_detail_tab.bind(tab_spec[0]))
		tab_row.add_child(btn)
		_tab_buttons[tab_spec[0]] = btn
	detail.add_child(tab_row)

	var ops_section := VBoxContainer.new()
	ops_section.add_theme_constant_override("separation", 8)
	_add_operation_cards(ops_section)
	detail.add_child(ops_section)

	if selected_zone_id < 0:
		detail.add_child(UIStyleKitScript.make_section_header("区域详情", UIStyleKitScript.COLOR_CYAN))
		detail.add_child(_label("← 点击左侧行星地图选择区域"))
		_detail_structure_signature = _get_detail_structure_signature()
		_apply_tab_visibility()
		_update_detail_values()
		return

	var zone = GameState.planet_zones.get_zone(selected_zone_id)
	if zone == null:
		return
	var knowledge: Dictionary = GameState.get_zone_knowledge(selected_zone_id)
	var level := int(knowledge.get("level", 0))

	# ── Region Summary Card ──
	var region_card := PanelContainer.new()
	region_card.add_theme_stylebox_override("panel", UIStyleKitScript.make_card_style(UIStyleKitScript.COLOR_EMERALD if level >= 2 else UIStyleKitScript.COLOR_MUTED, Color(0.06, 0.10, 0.18, 0.92), 3))
	var region_box := VBoxContainer.new()
	region_box.add_theme_constant_override("separation", 5)
	region_card.add_child(region_box)
	region_box.add_child(UIStyleKitScript.make_section_header("区域 #%02d · %s" % [selected_zone_id, knowledge.get("level_name", "未知")], UIStyleKitScript.COLOR_CYAN))

	if level == GameState.settlement_system.ZoneKnowledgeLevel.UNKNOWN:
		if knowledge.get("terrain_known", false):
			_add_detail_label(region_box, "coordinates_terrain")
			region_box.add_child(_label("当前没有人口提供观察覆盖。地形记录仍保留，但温度、辐射、光照、大气状态与地方库存均为未知。"))
		else:
			region_box.add_child(_label("文明尚未观察或踏足此地。地形、环境、资源和路线均保持未知。"))
		_add_ruin_card_if_available(region_box)
		_add_expedition_button_if_available(region_box)
		detail.add_child(region_card)
		_detail_structure_signature = _get_detail_structure_signature()
		_apply_tab_visibility()
		_update_detail_values()
		return

	for key in ["coordinates_terrain", "zone_environment", "work_efficiency", "deposits", "fertility", "local_inventory"]:
		_add_detail_label(region_box, key)
	_add_ruin_card_if_available(region_box)
	detail.add_child(region_card)

	# ── Facilities & Workforce Section ──
	var facilities_section := VBoxContainer.new()
	facilities_section.add_theme_constant_override("separation", 8)
	facilities_section.add_child(UIStyleKitScript.make_section_header("当地设施与岗位分配", UIStyleKitScript.COLOR_EMERALD))
	var building_actions := HBoxContainer.new()
	building_actions.add_theme_constant_override("separation", 8)

	var auto_assign_button := Button.new()
	auto_assign_button.name = "AutoAssignZoneWorkers"
	auto_assign_button.text = "一键补员"
	auto_assign_button.tooltip_text = "把当地闲置人口优先补入食物、电力、采矿与研究设施；不会调动其他区域的人口。"
	auto_assign_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	auto_assign_button.custom_minimum_size = Vector2(130.0, 44.0)
	auto_assign_button.disabled = (
		level < GameState.settlement_system.ZoneKnowledgeLevel.FAMILIAR
		or GameState.settlement_system.get_population(selected_zone_id) <= 0
	)
	if not auto_assign_button.disabled:
		UIStyleKitScript.apply_button_accent(auto_assign_button, UIStyleKitScript.COLOR_CYAN, 0.20)
	auto_assign_button.pressed.connect(_auto_assign_zone_workers)
	building_actions.add_child(auto_assign_button)

	var build_button := Button.new()
	build_button.text = "+ 建造新建筑"
	build_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	build_button.disabled = GameState.settlement_system.get_population(selected_zone_id) <= 0
	build_button.tooltip_text = "建设需要当地有人驻留" if build_button.disabled else "建设会消耗该区域的地方库存"
	build_button.custom_minimum_size = Vector2(140.0, 44.0)
	if not build_button.disabled:
		UIStyleKitScript.apply_button_accent(build_button, UIStyleKitScript.COLOR_EMERALD, 0.22)
	build_button.pressed.connect(_open_build_menu)
	building_actions.add_child(build_button)
	facilities_section.add_child(building_actions)

	var buildings: Array = GameState.entities.get_buildings_in_zone(selected_zone_id) if level >= GameState.settlement_system.ZoneKnowledgeLevel.FAMILIAR else []
	if buildings.is_empty():
		facilities_section.add_child(_label("该区域暂无设施。点击上方「+ 建造新建筑」开始建设。"))
	for building in buildings:
		facilities_section.add_child(_make_building_card(building, zone))
	detail.add_child(facilities_section)

	# ── Logistics, Settlement & Exploration Section ──
	var logistics_section := VBoxContainer.new()
	logistics_section.add_theme_constant_override("separation", 8)
	_add_settlement_controls(logistics_section)
	_add_expedition_button_if_available(logistics_section)
	_add_migration_controls_if_available(logistics_section)
	detail.add_child(logistics_section)

	_tab_sections = {
		"ops": ops_section,
		"facilities": facilities_section,
		"logistics": logistics_section,
	}
	_detail_structure_signature = _get_detail_structure_signature()
	_apply_tab_visibility()
	_update_detail_values()


func _set_detail_tab(p_tab: String) -> void:
	_active_tab = p_tab
	_apply_tab_visibility()


func _apply_tab_visibility() -> void:
	for tab_id in _tab_buttons:
		var btn: Button = _tab_buttons[tab_id]
		if tab_id == _active_tab:
			UIStyleKitScript.apply_button_accent(btn, UIStyleKitScript.COLOR_CYAN, 0.24)
		else:
			UIStyleKitScript.clear_button_accent(btn)
	if _tab_sections.has("facilities"):
		_tab_sections["facilities"].visible = _active_tab in ["all", "facilities"]
	if _tab_sections.has("logistics"):
		_tab_sections["logistics"].visible = _active_tab in ["all", "logistics"]
	if _tab_sections.has("ops"):
		_tab_sections["ops"].visible = _active_tab in ["all", "logistics"]


func _add_ruin_card_if_available(p_parent: VBoxContainer) -> void:
	if selected_zone_id < 0:
		return
	var ruin: Dictionary = GameState.get_zone_ruin_view(selected_zone_id)
	if ruin.is_empty():
		return
	var stage := str(ruin.get("stage", "rumor"))
	var accent := UIStyleKitScript.COLOR_CYAN
	if stage == "located":
		accent = UIStyleKitScript.COLOR_AMBER
	elif stage == "excavated":
		accent = UIStyleKitScript.COLOR_EMERALD
	var card := PanelContainer.new()
	card.add_theme_stylebox_override("panel", UIStyleKitScript.make_card_style(accent, Color(0.08, 0.09, 0.14, 0.94), 3))
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 5)
	card.add_child(box)
	box.add_child(UIStyleKitScript.make_section_header("🏛 %s" % str(ruin.get("name", "前代遗迹")), accent))
	if stage == "rumor":
		box.add_child(_label(str(ruin.get("hint", ""))))
	elif stage == "located":
		box.add_child(_label("断代：%s  ·  需求能力：%s\n发掘补给：%.0f 食物（需至少 3 名闲置劳力）" % [
			str(ruin.get("era_hint", "")),
			str(ruin.get("required_capability_name", "")),
			float(ruin.get("food_cost", 20.0)),
		]))
		var exc_btn := Button.new()
		exc_btn.name = "ExcavateRuinZoneBtn"
		exc_btn.custom_minimum_size = Vector2(0.0, 40.0)
		var can_exc := bool(ruin.get("can_excavate", false))
		exc_btn.text = "🏛 组织考古发掘与破译" if can_exc else ("🔒 需掌握：%s" % str(ruin.get("required_capability_name", "")))
		exc_btn.disabled = not can_exc
		if can_exc:
			UIStyleKitScript.apply_button_accent(exc_btn, UIStyleKitScript.COLOR_AMBER, 0.24)
		exc_btn.pressed.connect(_excavate_selected_zone_ruin)
		box.add_child(exc_btn)
	else:
		box.add_child(_label("%s\n%s" % [str(ruin.get("chronicle_title", "")), str(ruin.get("chronicle_text", ""))]))
	p_parent.add_child(card)


func _excavate_selected_zone_ruin() -> void:
	if selected_zone_id < 0:
		return
	var res: Dictionary = GameState.excavate_zone_ruin(selected_zone_id)
	_show_message(str(res.get("message", "")), bool(res.get("success", false)))
	_refresh_data(true)


func _add_expedition_button_if_available(p_parent: VBoxContainer) -> void:
	if GameState.settlement_system == null or GameState.settlement_system.capital_zone_id < 0:
		return
	var origin_zone_id: int = _find_populated_neighbor(selected_zone_id)
	if origin_zone_id < 0:
		return
	var button := Button.new()
	var route_plan: Dictionary = GameState.region_movement_system.plan_route(origin_zone_id, selected_zone_id, GameState.planet_zones, GameState.settlement_system, true)
	button.text = "派出 5 人地面勘探队（自 #%02d 出发）" % origin_zone_id
	button.custom_minimum_size = Vector2(0.0, 44.0)
	button.tooltip_text = route_plan.get("cost_explanation", route_plan.get("message", "无法规划路线"))
	button.disabled = not route_plan.get("success", false)
	if not button.disabled:
		UIStyleKitScript.apply_button_accent(button, UIStyleKitScript.COLOR_AMBER, 0.20)
	button.pressed.connect(_start_expedition.bind(origin_zone_id, selected_zone_id))
	p_parent.add_child(button)


func _find_populated_neighbor(p_target_zone_id: int) -> int:
	for neighbor_value in GameState.planet_zones.get_zone_neighbors(p_target_zone_id):
		var neighbor_id := int(neighbor_value)
		var knowledge: Dictionary = GameState.get_zone_knowledge(neighbor_id)
		if GameState.settlement_system.get_population(neighbor_id) > 0 and int(knowledge.get("level", 0)) >= GameState.settlement_system.ZoneKnowledgeLevel.FAMILIAR:
			return neighbor_id
	return -1


func _start_expedition(p_origin_zone_id: int, p_target_zone_id: int) -> void:
	var result: Dictionary = GameState.start_region_expedition(p_origin_zone_id, p_target_zone_id, 5)
	_show_message(result.get("message", ""), result.get("success", false))
	_refresh_data(true)


func _add_migration_controls_if_available(p_parent: VBoxContainer) -> void:
	if not GameState.settlement_system.is_zone_visible(selected_zone_id):
		return
	var source_ids: Array[int] = []
	for zone_id in range(GameState.planet_zones.zones.size()):
		if zone_id != selected_zone_id and GameState.settlement_system.get_population(zone_id) > 0:
			source_ids.append(zone_id)
	if source_ids.is_empty():
		return
	var card := PanelContainer.new()
	card.add_theme_stylebox_override("panel", UIStyleKitScript.make_card_style(UIStyleKitScript.COLOR_AMBER, Color(0.065, 0.10, 0.18, 0.92), 3))
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 6)
	card.add_child(box)
	box.add_child(UIStyleKitScript.make_section_header("迁移与补给运输", UIStyleKitScript.COLOR_AMBER))

	var source_row := HBoxContainer.new()
	var source_label := _label("出发区域")
	source_label.custom_minimum_size.x = 84.0
	source_row.add_child(source_label)
	var source_option := OptionButton.new()
	source_option.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for zone_id in source_ids:
		source_option.add_item("区域 #%d · %d 人" % [zone_id, GameState.settlement_system.get_population(zone_id)])
		source_option.set_item_metadata(source_option.item_count - 1, zone_id)
		if zone_id == GameState.settlement_system.capital_zone_id:
			source_option.select(source_option.item_count - 1)
	source_row.add_child(source_option)
	box.add_child(source_row)

	var count_row := HBoxContainer.new()
	var count_label := _label("迁移人数")
	count_label.custom_minimum_size.x = 84.0
	count_row.add_child(count_label)
	var count_input := SpinBox.new()
	count_input.min_value = 1.0
	count_input.step = 1.0
	count_input.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	count_row.add_child(count_input)
	box.add_child(count_row)

	var preview := _label("")
	preview.add_theme_font_size_override("font_size", 14)
	preview.add_theme_color_override("font_color", Color(0.72, 0.80, 0.94))
	box.add_child(preview)

	var btn_row := HBoxContainer.new()
	btn_row.add_theme_constant_override("separation", 8)
	var start_button := Button.new()
	start_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	start_button.custom_minimum_size.y = 44.0
	start_button.text = "派出迁移队"
	start_button.pressed.connect(_start_selected_migration)
	btn_row.add_child(start_button)
	var transport_button := Button.new()
	transport_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	transport_button.custom_minimum_size.y = 44.0
	transport_button.text = "运送 10 食物"
	transport_button.pressed.connect(_start_selected_transport)
	btn_row.add_child(transport_button)
	box.add_child(btn_row)
	p_parent.add_child(card)

	_migration_controls = {
		"source": source_option, "count": count_input, "preview": preview,
		"button": start_button, "transport_button": transport_button,
	}
	source_option.item_selected.connect(_on_migration_source_changed)
	count_input.value_changed.connect(_on_migration_count_changed)
	_refresh_migration_controls(true)


func _add_settlement_controls(p_parent: VBoxContainer) -> void:
	var settlement: Dictionary = GameState.get_settlement_view(selected_zone_id)
	if settlement.is_empty():
		return
	var card := PanelContainer.new()
	card.add_theme_stylebox_override("panel", UIStyleKitScript.make_card_style(UIStyleKitScript.COLOR_CYAN, Color(0.06, 0.10, 0.18, 0.92), 3))
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 6)
	card.add_child(box)
	box.add_child(UIStyleKitScript.make_section_header("驻点与聚落状态", UIStyleKitScript.COLOR_CYAN))
	_add_detail_label(box, "settlement_status")
	var settlement_type := str(settlement.get("type", "outpost"))
	if settlement_type == "outpost":
		var upgrade_status: Dictionary = GameState.get_outpost_upgrade_status(selected_zone_id)
		var upgrade_button := Button.new()
		upgrade_button.text = "升级为常设聚落"
		upgrade_button.custom_minimum_size.y = 42.0
		upgrade_button.disabled = not upgrade_status.get("success", false)
		upgrade_button.tooltip_text = str(upgrade_status.get("message", ""))
		if not upgrade_button.disabled:
			UIStyleKitScript.apply_button_accent(upgrade_button, UIStyleKitScript.COLOR_EMERALD, 0.22)
		upgrade_button.pressed.connect(_upgrade_selected_outpost)
		box.add_child(upgrade_button)
	elif settlement_type == "settlement" and selected_zone_id != GameState.settlement_system.capital_zone_id:
		var relocate_button := Button.new()
		relocate_button.text = "迁都至该聚落"
		relocate_button.custom_minimum_size.y = 42.0
		relocate_button.tooltip_text = "转移 10 名组织人员、25 铁材与文明档案；到达后将有一段协调损失"
		relocate_button.pressed.connect(_relocate_capital_to_selected_zone)
		box.add_child(relocate_button)
	p_parent.add_child(card)


func _upgrade_selected_outpost() -> void:
	var result: Dictionary = GameState.upgrade_outpost(selected_zone_id)
	_show_message(result.get("message", ""), result.get("success", false))
	_refresh_data(true)


func _relocate_capital_to_selected_zone() -> void:
	var result: Dictionary = GameState.start_capital_relocation(selected_zone_id)
	_show_message(result.get("message", ""), result.get("success", false))
	_refresh_data(true)


func _on_migration_source_changed(_p_index: int) -> void:
	_refresh_migration_controls(true)


func _on_migration_count_changed(_p_value: float) -> void:
	_refresh_migration_controls(false)


func _refresh_migration_controls(p_reset_count: bool) -> void:
	if _migration_controls.is_empty():
		return
	var source_option: OptionButton = _migration_controls["source"]
	var count_input: SpinBox = _migration_controls["count"]
	var preview: Label = _migration_controls["preview"]
	var button: Button = _migration_controls["button"]
	var transport_button: Button = _migration_controls["transport_button"]
	if source_option.selected < 0:
		button.disabled = true
		transport_button.disabled = true
		return
	var origin_id := int(source_option.get_item_metadata(source_option.selected))
	var available := _get_local_idle_population(origin_id)
	source_option.set_item_text(source_option.selected, "区域 #%d · %d 人" % [origin_id, GameState.settlement_system.get_population(origin_id)])
	count_input.max_value = maxi(1, available)
	if p_reset_count:
		count_input.value = mini(5, available) if available > 0 else 1
	else:
		count_input.value = mini(count_input.value, count_input.max_value)
	var count := int(count_input.value)
	var route_plan: Dictionary = GameState.plan_region_route(origin_id, selected_zone_id)
	var arrival_food: float = count * GameState.region_movement_system.FOOD_PER_PERSON_PER_DAY * 3.0
	button.disabled = available <= 0 or count > available or not route_plan.get("success", false)
	transport_button.disabled = available < 2 or not route_plan.get("success", false)
	preview.text = "%s\n可派 %d 人；系统另带 %.1f 食物作为落地 3 日储备。" % [
		route_plan.get("cost_explanation", route_plan.get("message", "无法规划路线")), available, arrival_food,
	]
	button.tooltip_text = preview.text
	transport_button.tooltip_text = "%s；2 人往返运送 10 食物，抵达后卸入目标地方库存。" % route_plan.get("cost_explanation", route_plan.get("message", "无法规划路线"))


func _get_local_idle_population(p_zone_id: int) -> int:
	var assigned := 0
	for building in GameState.entities.get_buildings_in_zone(p_zone_id):
		if not building.destroyed and (building.active or building.under_construction):
			assigned += building.assigned_workers
	if p_zone_id == GameState.settlement_system.capital_zone_id:
		assigned += GameState.entities.population.breeders
	return mini(
		maxi(0, GameState.settlement_system.get_population(p_zone_id) - assigned),
		GameState.entities.get_idle_population()
	)


func _start_selected_migration() -> void:
	if _migration_controls.is_empty():
		return
	var source_option: OptionButton = _migration_controls["source"]
	if source_option.selected < 0:
		return
	var origin_id := int(source_option.get_item_metadata(source_option.selected))
	var count := int((_migration_controls["count"] as SpinBox).value)
	var arrival_food: float = count * GameState.region_movement_system.FOOD_PER_PERSON_PER_DAY * 3.0
	var result: Dictionary = GameState.start_region_migration(origin_id, selected_zone_id, count, {"food": arrival_food})
	_show_message(result.get("message", ""), result.get("success", false))
	_refresh_data(true)


func _start_selected_transport() -> void:
	if _migration_controls.is_empty():
		return
	var source_option: OptionButton = _migration_controls["source"]
	if source_option.selected < 0:
		return
	var origin_id := int(source_option.get_item_metadata(source_option.selected))
	var result: Dictionary = GameState.start_region_transport(origin_id, selected_zone_id, 2, {"food": 10.0})
	_show_message(result.get("message", ""), result.get("success", false))
	_refresh_data(true)


func _add_detail_label(parent: Node, key: String) -> Label:
	var label := _label("")
	_detail_labels[key] = label
	parent.add_child(label)
	return label


func _add_operation_cards(p_parent: VBoxContainer) -> void:
	if GameState.region_movement_system == null:
		return
	var active_operations: Array = []
	for operation in GameState.region_movement_system.operations.values():
		if int(operation.get("status", -1)) in [
			GameState.region_movement_system.OperationStatus.TRAVELLING,
			GameState.region_movement_system.OperationStatus.RETURNING,
			GameState.region_movement_system.OperationStatus.STRANDED,
			GameState.region_movement_system.OperationStatus.PAUSED,
		]:
			active_operations.append(operation)
	if active_operations.is_empty():
		return
	p_parent.add_child(UIStyleKitScript.make_section_header("进行中的跨区行动（%d）" % active_operations.size(), UIStyleKitScript.COLOR_AMBER))
	for operation_value in active_operations:
		var operation: Dictionary = operation_value
		var card := PanelContainer.new()
		card.add_theme_stylebox_override("panel", UIStyleKitScript.make_card_style(UIStyleKitScript.COLOR_AMBER, Color(0.08, 0.11, 0.18, 0.92), 3))
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 8)
		card.add_child(row)
		var status_names := ["前往目标", "返程", "补给耗尽", "已到达", "已取消", "已暂停"]
		var label := _label("%s · %d 人 · 当前 #%d · %.1f 天\n%s" % [
			operation.get("type", "行动"), operation.get("population_count", 0), operation.get("current_zone_id", -1),
			operation.get("elapsed_days", 0.0), status_names[clampi(int(operation.get("status", 0)), 0, status_names.size() - 1)],
		])
		label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(label)
		var pause_button := Button.new()
		var is_paused: bool = int(operation.get("status", -1)) == GameState.region_movement_system.OperationStatus.PAUSED
		pause_button.text = "继续" if is_paused else "暂停"
		pause_button.disabled = int(operation.get("status", -1)) == GameState.region_movement_system.OperationStatus.STRANDED
		pause_button.tooltip_text = "补给耗尽的队伍需先就地终止；暂停期间不消耗口粮" if pause_button.disabled else "暂停期间不推进路程，也不消耗口粮"
		if is_paused:
			pause_button.pressed.connect(_resume_operation.bind(str(operation.get("operation_id", ""))))
		else:
			pause_button.pressed.connect(_pause_operation.bind(str(operation.get("operation_id", ""))))
		row.add_child(pause_button)
		var cancel_button := Button.new()
		cancel_button.text = "终止"
		cancel_button.tooltip_text = "人员与未消耗物资留在当前区域；已消耗口粮不会返还"
		cancel_button.pressed.connect(_cancel_operation.bind(str(operation.get("operation_id", ""))))
		row.add_child(cancel_button)
		p_parent.add_child(card)


func _cancel_operation(p_operation_id: String) -> void:
	var result: Dictionary = GameState.cancel_region_operation(p_operation_id)
	_show_message(result.get("message", ""), result.get("success", false))
	_refresh_data(true)


func _pause_operation(p_operation_id: String) -> void:
	var result: Dictionary = GameState.pause_region_operation(p_operation_id)
	_show_message(result.get("message", ""), result.get("success", false))
	_refresh_data(true)


func _resume_operation(p_operation_id: String) -> void:
	var result: Dictionary = GameState.resume_region_operation(p_operation_id)
	_show_message(result.get("message", ""), result.get("success", false))
	_refresh_data(true)


func _make_breeder_row() -> VBoxContainer:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 4)
	var label := _label("")
	_breeder_controls["label"] = label
	box.add_child(label)
	var actions := HBoxContainer.new()
	actions.alignment = BoxContainer.ALIGNMENT_END
	actions.add_theme_constant_override("separation", 5)
	box.add_child(actions)
	_breeder_controls["remove_buttons"] = [
		_add_allocation_button(actions, "BreederClear", "清空", "取消全部生育人口", _change_breeders.bind("clear", 0)),
		_add_allocation_button(actions, "BreederMinus10", "−10", "减少最多 10 人", _change_breeders.bind("remove", 10)),
		_add_allocation_button(actions, "BreederMinus1", "−1", "减少 1 人", _change_breeders.bind("remove", 1)),
	]
	_breeder_controls["add_buttons"] = [
		_add_allocation_button(actions, "BreederPlus1", "+1", "增加 1 人", _change_breeders.bind("add", 1)),
		_add_allocation_button(actions, "BreederPlus10", "+10", "增加最多 10 人", _change_breeders.bind("add", 10)),
		_add_allocation_button(actions, "BreederFill", "最大", "分配全部闲置人口", _change_breeders.bind("fill", 0)),
	]
	return box


func _make_building_card(building, _zone) -> PanelContainer:
	var card := PanelContainer.new()
	card.add_theme_stylebox_override("panel", UIStyleKitScript.make_card_style(_building_accent(building), Color(0.065, 0.10, 0.18, 0.94), 4))
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 5)
	card.add_child(box)

	var title_row := HBoxContainer.new()
	title_row.add_theme_constant_override("separation", 8)
	box.add_child(title_row)
	var status_label := _label("%s  [%s]" % [building.building_name, _building_status(building)])
	status_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	status_label.add_theme_font_size_override("font_size", 16)
	title_row.add_child(status_label)

	var repair_button := Button.new()
	repair_button.name = "Repair%d" % building.id
	repair_button.text = "耐久满"
	repair_button.custom_minimum_size = Vector2(118.0, 32.0)
	repair_button.add_theme_font_size_override("font_size", 13)
	repair_button.tooltip_text = "消耗当地铁与铜，把设施恢复到满耐久；完全损毁的设施不能现场修复。"
	repair_button.pressed.connect(_repair_building.bind(building.id))
	title_row.add_child(repair_button)

	var dur_bar := ProgressBar.new()
	dur_bar.custom_minimum_size = Vector2(0.0, 8.0)
	dur_bar.max_value = maxf(1.0, float(building.max_durability))
	dur_bar.value = float(building.durability)
	dur_bar.show_percentage = false
	box.add_child(dur_bar)

	var dur_label := _label("耐久：%.0f / %.0f" % [building.durability, building.max_durability])
	dur_label.add_theme_font_size_override("font_size", 13)
	dur_label.add_theme_color_override("font_color", UIStyleKitScript.COLOR_MUTED)
	box.add_child(dur_label)

	var controls_dict := {
		"card": card,
		"status": status_label,
		"durability": dur_label,
		"dur_bar": dur_bar,
		"repair": repair_button,
	}

	if building.worker_capacity > 0:
		var worker_label := _label("")
		worker_label.add_theme_font_size_override("font_size", 14)
		box.add_child(worker_label)
		var worker_actions := HBoxContainer.new()
		worker_actions.alignment = BoxContainer.ALIGNMENT_END
		worker_actions.add_theme_constant_override("separation", 5)
		box.add_child(worker_actions)
		controls_dict["workers"] = worker_label
		controls_dict["remove_buttons"] = [
			_add_allocation_button(worker_actions, "Worker%dClear" % building.id, "清空", "撤回全部工人", _change_workers.bind(building.id, "clear", 0)),
			_add_allocation_button(worker_actions, "Worker%dMinus10" % building.id, "−10", "撤回最多 10 人", _change_workers.bind(building.id, "remove", 10)),
			_add_allocation_button(worker_actions, "Worker%dMinus1" % building.id, "−1", "撤回 1 人", _change_workers.bind(building.id, "remove", 1)),
		]
		controls_dict["add_buttons"] = [
			_add_allocation_button(worker_actions, "Worker%dPlus1" % building.id, "+1", "分配 1 人", _change_workers.bind(building.id, "add", 1)),
			_add_allocation_button(worker_actions, "Worker%dPlus10" % building.id, "+10", "分配最多 10 人", _change_workers.bind(building.id, "add", 10)),
			_add_allocation_button(worker_actions, "Worker%dFill" % building.id, "填满", "用闲置人口填满岗位", _change_workers.bind(building.id, "fill", 0)),
		]

	if not building.per_worker_output.is_empty():
		var output_label := _label("")
		output_label.add_theme_font_size_override("font_size", 13)
		output_label.add_theme_color_override("font_color", UIStyleKitScript.COLOR_EMERALD.lightened(0.2))
		box.add_child(output_label)
		controls_dict["output"] = output_label
	if not building.consumption.is_empty():
		var parts: Array[String] = []
		for resource_name in building.consumption:
			parts.append("%s %.1f/天" % [
				EntityManagerScript.RESOURCE_DISPLAY_NAMES.get(resource_name, resource_name), building.consumption[resource_name],
			])
		var consumption_label := _label("消耗：" + " · ".join(parts))
		consumption_label.add_theme_font_size_override("font_size", 13)
		consumption_label.add_theme_color_override("font_color", UIStyleKitScript.COLOR_AMBER)
		box.add_child(consumption_label)
		controls_dict["consumption"] = consumption_label

	_building_controls[building.id] = controls_dict
	return card


func _building_accent(p_building) -> Color:
	if p_building.destroyed:
		return UIStyleKitScript.COLOR_CORAL
	if p_building.under_construction:
		return UIStyleKitScript.COLOR_AMBER
	if p_building.assigned_workers <= 0:
		return UIStyleKitScript.COLOR_MUTED
	if float(p_building.last_run_ratio) <= 0.001:
		return UIStyleKitScript.COLOR_CORAL
	if float(p_building.last_run_ratio) < 0.999:
		return UIStyleKitScript.COLOR_AMBER
	return UIStyleKitScript.COLOR_EMERALD


func _add_allocation_button(parent: HBoxContainer, button_name: String, text: String,
		tooltip: String, callback: Callable) -> Button:
	var button := Button.new()
	button.name = button_name
	button.text = text
	button.tooltip_text = tooltip
	button.custom_minimum_size = Vector2(54.0, 36.0)
	button.add_theme_font_size_override("font_size", 14)
	button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	button.pressed.connect(callback)
	parent.add_child(button)
	return button


func _change_breeders(p_action: String, p_amount: int) -> void:
	if p_action in ["add", "remove"]:
		if Input.is_key_pressed(KEY_CTRL):
			p_action = "fill" if p_action == "add" else "clear"
		elif Input.is_key_pressed(KEY_SHIFT):
			p_amount = maxi(p_amount, 10)
	var breeders: int = GameState.entities.population.breeders
	var idle: int = GameState.entities.get_idle_population()
	var amount := p_amount
	var result: Dictionary
	match p_action:
		"add":
			amount = mini(amount, idle)
			result = GameState.assign_regional_breeders(amount) if amount > 0 else {"success": false, "message": "没有闲置人口可分配"}
		"remove":
			amount = mini(amount, breeders)
			result = GameState.unassign_regional_breeders(amount) if amount > 0 else {"success": false, "message": "当前没有生育人口"}
		"fill":
			result = GameState.assign_regional_breeders(idle) if idle > 0 else {"success": false, "message": "没有闲置人口可分配"}
		"clear":
			result = GameState.unassign_regional_breeders(breeders) if breeders > 0 else {"success": false, "message": "当前没有生育人口"}
	var message: String = result.get("message", "")
	if result.get("success", false) and message.is_empty():
		message = "生育人口已更新：%d 人" % GameState.entities.population.breeders
	_show_message(message, result.get("success", false))
	_update_detail_values()


func _change_workers(p_building_id: int, p_action: String, p_amount: int) -> void:
	var building = GameState.entities.get_building(p_building_id)
	if building == null:
		return
	if p_action in ["add", "remove"]:
		if Input.is_key_pressed(KEY_CTRL):
			p_action = "fill" if p_action == "add" else "clear"
		elif Input.is_key_pressed(KEY_SHIFT):
			p_amount = maxi(p_amount, 10)
	var idle: int = GameState.entities.get_idle_population()
	var amount := p_amount
	var result: Dictionary
	match p_action:
		"add":
			amount = mini(amount, mini(building.worker_capacity - building.assigned_workers, idle))
			result = GameState.assign_regional_building_workers(p_building_id, amount) if amount > 0 else {"success": false, "message": "没有空余岗位或闲置人口"}
		"remove":
			amount = mini(amount, building.assigned_workers)
			result = GameState.unassign_regional_building_workers(p_building_id, amount) if amount > 0 else {"success": false, "message": "当前建筑没有工人"}
		"fill":
			amount = mini(building.worker_capacity - building.assigned_workers, idle)
			result = GameState.assign_regional_building_workers(p_building_id, amount) if amount > 0 else {"success": false, "message": "没有空余岗位或闲置人口"}
		"clear":
			amount = building.assigned_workers
			result = GameState.unassign_regional_building_workers(p_building_id, amount) if amount > 0 else {"success": false, "message": "当前建筑没有工人"}
	var message: String = result.get("message", "")
	if result.get("success", false) and message.is_empty():
		message = "%s工人已更新：%d / %d" % [building.building_name, building.assigned_workers, building.worker_capacity]
	_show_message(message, result.get("success", false))
	_update_detail_values()


func _update_detail_values() -> void:
	if not GameState.game_started or _detail_labels.is_empty():
		return
	var average := _get_known_environment_average()
	_detail_labels["global_env"].text = "自转 %.1f° · 已知均温 %.1f℃ · 均辐射 %.2f" % [
		GameState.planet_zones.rotation_angle,
		average.get("temperature", 0.0),
		average.get("radiation", 0.0),
	]
	_detail_labels["population"].text = "总人口 %d · 闲置 %d · 脱水库存 %d/%d" % [
		GameState.entities.population.total,
		GameState.entities.get_idle_population(),
		GameState.entities.population.stored_population,
		GameState.entities.population.storage_capacity,
	]
	var breeders: int = GameState.entities.population.breeders
	var idle: int = GameState.entities.get_idle_population()
	_breeder_controls["label"].text = "生育岗位：%d 人" % breeders
	_set_buttons_disabled(_breeder_controls["remove_buttons"], breeders <= 0)
	_set_buttons_disabled(_breeder_controls["add_buttons"], idle <= 0)

	if selected_zone_id < 0:
		return
	var zone = GameState.planet_zones.get_zone(selected_zone_id)
	if zone == null:
		return
	var knowledge: Dictionary = GameState.get_zone_knowledge(selected_zone_id)
	if int(knowledge.get("level", 0)) == GameState.settlement_system.ZoneKnowledgeLevel.UNKNOWN:
		if knowledge.get("terrain_known", false):
			var retained_data: Dictionary = knowledge.get("public_data", {})
			_detail_labels["coordinates_terrain"].text = "坐标 %.0f° / %.0f° · 保留地形记录：%s" % [
				retained_data.get("latitude", zone.lat_center),
				retained_data.get("longitude", zone.lon_center),
				retained_data.get("terrain", "未知"),
			]
		return
	var public_data: Dictionary = knowledge.get("public_data", {})
	_detail_labels["coordinates_terrain"].text = "地形：%s%s  |  纬度 %.0f° · 经度 %.0f°" % [
		public_data.get("terrain", "未知"),
		"（资料过时）" if knowledge.get("stale", false) else "",
		public_data.get("latitude", zone.lat_center),
		public_data.get("longitude", zone.lon_center),
	]
	_detail_labels["zone_environment"].text = "地表 %.1f℃ · 气温 %.1f℃ · 大气 %s\n辐射 %.2f · 光照 %.0f%%" % [
		public_data.get("temperature", 0.0), public_data.get("air_temperature", public_data.get("temperature", 0.0)),
		public_data.get("atmosphere_state", "未知"), public_data.get("radiation", 0.0),
		float(public_data.get("light_intensity", 0.0)) * 100.0,
	]
	_detail_labels["work_efficiency"].text = "当地人口 %d · 认知可信度 %.0f%%" % [GameState.settlement_system.get_population(selected_zone_id), float(knowledge.get("confidence", 0.0)) * 100.0]
	var estimates: Dictionary = public_data.get("resource_estimates", {})
	_detail_labels["deposits"].text = "矿藏估计：铁 %s · 铜 %s · 稀有 %s" % [_estimate_label(estimates, "iron"), _estimate_label(estimates, "copper"), _estimate_label(estimates, "rare_mineral")]
	_detail_labels["fertility"].text = "地表估计：肥沃度 %s · 藻类 %s" % [_estimate_label(estimates, "fertility"), _estimate_label(estimates, "algae_density")]
	var local_inventory: Dictionary = GameState.regional_logistics.get_local_inventory(selected_zone_id)
	var food_output := 0.0
	for building in GameState.entities.get_buildings_in_zone(selected_zone_id):
		if not building.destroyed and not building.under_construction:
			food_output += maxf(0.0, float(building.last_output_rate.get("food", 0.0)))
	var local_population: int = GameState.settlement_system.get_population(selected_zone_id)
	var food_need: float = float(local_population) * float(GameState.entities.population.food_per_person_per_day)
	_detail_labels["local_inventory"].text = "地方库存：食物 %.1f · 铁 %.1f · 铜 %.1f\n本地食物：产出 %.1f / 需求 %.1f（净 %+.1f/天）" % [
		local_inventory.get("food", 0.0), local_inventory.get("iron", 0.0), local_inventory.get("copper", 0.0),
		food_output, food_need, food_output - food_need,
	]
	if _detail_labels.has("settlement_status"):
		var settlement: Dictionary = GameState.get_settlement_view(selected_zone_id)
		var type_names := {"capital": "首都", "settlement": "常设聚落", "outpost": "前哨"}
		_detail_labels["settlement_status"].text = "%s · %s\n庇护 %d 人 · 实际食物 %.2f/天 · 储备 %.1f 天 · 通信 %d 级" % [
			type_names.get(str(settlement.get("type", "outpost")), "驻点"), settlement.get("supply_status", "未评估"),
			settlement.get("shelter_capacity", 0), settlement.get("food_output_per_day", 0.0),
			settlement.get("food_reserve_days", 0.0), settlement.get("communication_level", 0),
		]
	_refresh_migration_controls(false)

	for building in GameState.entities.get_buildings_in_zone(selected_zone_id):
		if not _building_controls.has(building.id):
			continue
		var controls: Dictionary = _building_controls[building.id]
		var status := _building_status(building)
		var accent := _building_accent(building)
		controls["status"].text = "%s  [%s]" % [building.building_name, status]
		controls["status"].add_theme_color_override("font_color", accent.lightened(0.28))
		controls["durability"].text = "耐久：%.0f / %.0f" % [building.durability, building.max_durability]
		if controls.has("dur_bar"):
			var bar: ProgressBar = controls["dur_bar"]
			bar.max_value = maxf(1.0, float(building.max_durability))
			bar.value = float(building.durability)
			UIStyleKitScript.set_progress_color(bar, accent)
		if controls.has("workers"):
			controls["workers"].text = "岗位工人：%d / %d" % [building.assigned_workers, building.worker_capacity]
			_set_buttons_disabled(controls["remove_buttons"], building.assigned_workers <= 0)
			_set_buttons_disabled(controls["add_buttons"], idle <= 0 or building.assigned_workers >= building.worker_capacity)
		if controls.has("output"):
			var output: Dictionary = building.last_output_rate
			controls["output"].text = "最近实际产出：%s" % (
				_format_resource_rates(output, true)
				if not output.is_empty()
				else "0（尚未运行或停工）"
			)
		if controls.has("repair"):
			var repair_button: Button = controls["repair"]
			var missing: float = maxf(0.0, float(building.max_durability) - float(building.durability))
			var cost_iron: int = int(maxf(1.0, ceil(missing * 0.5))) if missing > 0.5 else 0
			var cost_copper: int = int(maxf(1.0, ceil(missing * 0.08))) if missing > 0.5 else 0
			repair_button.text = (
				"修复（铁%d 铜%d）" % [cost_iron, cost_copper]
				if missing > 0.5
				else "耐久已满"
			)
			repair_button.disabled = missing <= 0.5 or bool(building.destroyed)


func _building_status(p_building) -> String:
	if p_building.destroyed:
		return "已损毁"
	if p_building.under_construction:
		var status := "建造中 %.0f%%" % (
			p_building.build_progress / max(p_building.build_time, 0.001) * 100.0
		)
		if p_building.assigned_workers <= 0:
			status += "（无施工人员）"
		return status
	if p_building.assigned_workers <= 0:
		return "停工：无运行人员"
	if p_building.last_run_ratio <= 0.0:
		return "停工：供能或投入品不足"
	if p_building.last_run_ratio < 0.999:
		return "部分运行 %.0f%%" % (p_building.last_run_ratio * 100.0)
	return "运行中"


func _get_known_environment_average() -> Dictionary:
	var temperature_total := 0.0
	var radiation_total := 0.0
	var known_count := 0
	for summary_value in GameState.get_public_zone_summaries():
		var summary: Dictionary = summary_value
		if not bool(summary.get("known", false)):
			continue
		temperature_total += float(summary.get("temp", 0.0))
		radiation_total += float(summary.get("rad", 0.0))
		known_count += 1
	if known_count <= 0:
		return {"temperature": 0.0, "radiation": 0.0}
	return {"temperature": temperature_total / known_count, "radiation": radiation_total / known_count}


func _estimate_label(p_estimates: Dictionary, p_resource_id: String) -> String:
	if not p_estimates.has(p_resource_id) or not p_estimates[p_resource_id] is Dictionary:
		return "未知"
	return str(p_estimates[p_resource_id].get("label", "未知"))


func _set_buttons_disabled(buttons: Array, disabled: bool) -> void:
	for button in buttons:
		button.disabled = disabled


func _format_resource_rates(rates: Dictionary, show_plus: bool) -> String:
	var parts: Array[String] = []
	for resource_name in rates:
		parts.append("%s %s%.1f/天" % [EntityManagerScript.RESOURCE_DISPLAY_NAMES.get(resource_name, resource_name), "+" if show_plus else "", rates[resource_name]])
	return " · ".join(parts)


func _open_build_menu() -> void:
	if selected_zone_id < 0:
		return
	%BuildTitle.text = "在区域 #%02d 建造新建筑" % selected_zone_id
	_clear_children(%BuildList)
	for decision in GameState.decision_manager.get_visible_construction_decisions(GameState.tech_tree):
		var availability: Dictionary = GameState.decision_manager.can_execute(
			decision.id, GameState.entities, GameState.tech_tree,
			GameState.planet_zones, selected_zone_id
		)
		if availability.get("success", false):
			availability = GameState.regional_logistics.can_pay_local_cost(selected_zone_id, decision.resource_cost)
		var button := Button.new()
		var cost_parts: Array[String] = []
		for resource_name in decision.resource_cost:
			cost_parts.append("%s %.0f" % [
				EntityManagerScript.RESOURCE_DISPLAY_NAMES.get(resource_name, resource_name),
				decision.resource_cost[resource_name],
			])
		button.text = "%s（岗位 %d）\n%s\n消耗：%s" % [
			decision.name, decision.worker_capacity, decision.description,
			" · ".join(cost_parts) if not cost_parts.is_empty() else "仅需投入施工劳动",
		]
		button.custom_minimum_size.y = 76.0
		button.disabled = not availability.get("success", false)
		button.tooltip_text = availability.get("message", "") if button.disabled else decision.description
		if not button.disabled:
			UIStyleKitScript.apply_button_accent(button, UIStyleKitScript.COLOR_CYAN, 0.14)
		button.pressed.connect(_construct_building.bind(decision.id))
		%BuildList.add_child(button)
	%BuildOverlay.visible = true


func _close_build_menu() -> void:
	%BuildOverlay.visible = false


func _construct_building(p_decision_id: String) -> void:
	var result: Dictionary = GameState.execute_regional_construction(p_decision_id, selected_zone_id)
	_show_message(result.get("message", ""), result.get("success", false))
	if result.get("success", false):
		_close_build_menu()
	_refresh_data(true)


func _show_message(p_text: String, p_success: bool) -> void:
	%MessageLabel.text = p_text
	%MessageLabel.modulate = UIStyleKitScript.COLOR_EMERALD if p_success else UIStyleKitScript.COLOR_CORAL


func _label(p_text: String) -> Label:
	var label := Label.new()
	label.text = p_text
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	return label


func _clear_children(node: Node) -> void:
	for child in node.get_children():
		node.remove_child(child)
		child.queue_free()


func _auto_assign_zone_workers() -> void:
	if selected_zone_id < 0:
		return
	var result: Dictionary = GameState.auto_assign_zone_workers(selected_zone_id)
	_show_message(str(result.get("message", "")), bool(result.get("success", false)))
	_refresh_data(false)


func _repair_building(p_building_id: int) -> void:
	var result: Dictionary = GameState.repair_regional_building(p_building_id)
	_show_message(str(result.get("message", "")), bool(result.get("success", false)))
	_refresh_data(false)


func _on_back_pressed() -> void:
	get_tree().change_scene_to_file("res://scenes/game/main_screen.tscn")
