extends Control
## 游戏主界面 — 行星地表观测指挥舱 + 实时政务待办 + 本地快控

const EntityManagerScript = preload("res://scripts/simulation/entity_manager.gd")
const TechTreeScript = preload("res://scripts/simulation/tech_tree.gd")
const KnowledgeSystemScript = preload("res://scripts/simulation/knowledge_system.gd")
const UIStyleKitScript = preload("res://scripts/ui/ui_style_kit.gd")

const SPEED_OPTIONS: Array[float] = [1.0, 2.0, 5.0, 10.0, 20.0]
const DEVELOPER_RESOURCE_IDS: Array[String] = [
	"iron", "copper", "rare_mineral", "algae_fuel", "fossil_fuel", "electricity", "food",
]
const DEVELOPER_RESEARCH_IDS: Array[String] = ["basic", "applied", "theoretical"]

var _developer_inputs: Dictionary = {}
var _alert_active: bool = false
var _capital_selected_zone_id: int = -1
var _selectable_zone_ids: Array[int] = []
var _active_guidance_task_id: String = ""
var _last_guidance_phase: int = -1
var _compact_hint_deadline_msec: int = 0
var _objectives_button: Button
var _event_button: Button
var _hazard_button: Button
var _chronicle_button: Button
var _objectives_modal: Dictionary = {}
var _event_modal: Dictionary = {}
var _hazard_modal: Dictionary = {}
var _chronicle_modal: Dictionary = {}
var _victory_modal: Dictionary = {}
var _selected_hazard_priority: String = "balanced"
var _hazard_ui_elapsed: float = 0.0
var _selected_facility_id: int = -1
var _inspected_zone_id: int = -1
var _toast_deadline_msec: int = 0
var _last_dispatch_signature: String = ""
var _last_globe_ops_signature: String = ""
var _last_ruin_card_signature: String = ""
var _last_astro_card_signature: String = ""
var _current_compass_action: String = ""
var _overlay_buttons: Dictionary = {}


func _ready() -> void:
	EventBus.screen_changed.emit("main_screen")
	_apply_chrome_styles()
	_setup_buttons()
	_setup_developer_tools()
	_setup_progression_ui()

	if not GameState.game_started:
		GameState.new_game("新宇宙")

	_setup_zone_selector()
	GameState.state_updated.connect(_on_state_updated)
	_refresh_panels()


func _apply_chrome_styles() -> void:
	%SurvivalCompassCard.add_theme_stylebox_override(
		"panel",
		UIStyleKitScript.make_card_style(UIStyleKitScript.COLOR_EMERALD, Color(0.05, 0.125, 0.14, 0.95), 4)
	)
	UIStyleKitScript.apply_button_accent(%CompassActionButton, UIStyleKitScript.COLOR_EMERALD, 0.26)
	%EraObjectiveCard.add_theme_stylebox_override(
		"panel",
		UIStyleKitScript.make_card_style(UIStyleKitScript.COLOR_CYAN, Color(0.06, 0.11, 0.20, 0.94), 3)
	)
	%PendingDilemmaBanner.add_theme_stylebox_override(
		"panel",
		UIStyleKitScript.make_card_style(UIStyleKitScript.COLOR_AMBER, Color(0.18, 0.12, 0.04, 0.94), 4)
	)
	UIStyleKitScript.apply_button_accent(%OpenDilemmaBannerButton, UIStyleKitScript.COLOR_AMBER, 0.28)
	UIStyleKitScript.apply_button_accent(%QuickBuildButton, UIStyleKitScript.COLOR_CYAN, 0.20)
	UIStyleKitScript.apply_button_accent(%ConfirmCapitalButton, UIStyleKitScript.COLOR_EMERALD, 0.24)
	%RuinStudyCard.add_theme_stylebox_override(
		"panel",
		UIStyleKitScript.make_card_style(UIStyleKitScript.COLOR_AMBER, Color(0.09, 0.085, 0.14, 0.94), 3)
	)
	%AstrodynamicsQuickCard.add_theme_stylebox_override(
		"panel",
		UIStyleKitScript.make_card_style(UIStyleKitScript.COLOR_CYAN, Color(0.05, 0.11, 0.19, 0.94), 3)
	)
	%SelectedFacilityCard.add_theme_stylebox_override(
		"panel",
		UIStyleKitScript.make_card_style(Color(0.24, 0.42, 0.64, 0.85), Color(0.055, 0.095, 0.17, 0.92), 3)
	)
	%GlobeOpsCard.add_theme_stylebox_override(
		"panel",
		UIStyleKitScript.make_card_style(UIStyleKitScript.COLOR_AMBER, Color(0.06, 0.095, 0.17, 0.92), 3)
	)


func _on_state_updated() -> void:
	_refresh_panels()


func _process(p_delta: float) -> void:
	var now := Time.get_ticks_msec()
	if _alert_active:
		var pulse := 0.07 + 0.06 * (0.5 + 0.5 * sin(now * 0.008))
		%AlertOverlay.color = Color(0.55, 0.0, 0.02, pulse)
	if GameState.opening_guidance != null and GameState.opening_guidance.mode == GameState.opening_guidance.GuidanceMode.COMPACT:
		if now >= _compact_hint_deadline_msec:
			%GuidancePanel.visible = false
	if %ActionToastPanel.visible and now >= _toast_deadline_msec:
		%ActionToastPanel.visible = false
	if _hazard_modal.get("backdrop", null) != null and _hazard_modal["backdrop"].visible:
		_hazard_ui_elapsed += p_delta
		if _hazard_ui_elapsed >= 1.0:
			_hazard_ui_elapsed = 0.0
			_rebuild_hazard_content()


func _setup_buttons() -> void:
	%MenuButton.pressed.connect(_on_menu_pressed)
	%PauseButton.pressed.connect(_on_pause_pressed)
	%SpeedSlider.value_changed.connect(_on_speed_slider_changed)
	%TechTreeButton.pressed.connect(_on_tech_tree_pressed)
	%EventsButton.pressed.connect(_open_event_log)
	%GuidanceControlButton.pressed.connect(_open_guidance_controls)
	%DecisionButton.pressed.connect(_on_decision_pressed)
	%ZoneViewButton.pressed.connect(_on_zone_view_pressed)
	%StarmapButton.pressed.connect(_on_starmap_pressed)
	%DeveloperToolsButton.pressed.connect(_open_developer_tools)
	%CloseButton.pressed.connect(_close_developer_tools)
	%ApplyDeveloperButton.pressed.connect(_apply_developer_values)
	%FillResourcesButton.pressed.connect(_fill_developer_resources)
	%UnlockTechButton.pressed.connect(_unlock_all_technologies)
	%PreviousZoneButton.pressed.connect(_change_observed_zone.bind(-1))
	%NextZoneButton.pressed.connect(_change_observed_zone.bind(1))
	%ObservedZoneOption.item_selected.connect(_on_observed_zone_selected)
	%FocusZoneButton.pressed.connect(_on_focus_zone_pressed)
	%QuickAutoStaffButton.pressed.connect(_on_quick_auto_staff)
	%QuickBuildButton.pressed.connect(_open_quick_build)
	%CloseQuickBuildButton.pressed.connect(_close_quick_build)
	%ConfirmCapitalButton.pressed.connect(_on_confirm_capital)
	%RecordObservationButton.pressed.connect(_on_record_observation.bind("celestial_motion"))
	%EcologyObservationButton.pressed.connect(_on_record_observation.bind("plant_growth"))
	%HeatTrialButton.pressed.connect(_on_record_observation.bind("material_heating"))
	%CompassActionButton.pressed.connect(_on_compass_action_pressed)
	%ObjectiveQuickBtn.pressed.connect(_open_objectives)
	%OpenDilemmaBannerButton.pressed.connect(_open_event)
	%PlanetGlobeView.zone_selected.connect(_on_globe_zone_selected)
	%PlanetGlobeView.building_clicked.connect(_on_surface_building_clicked)
	%PlanetGlobeView.overlay_mode_changed.connect(_sync_overlay_buttons)
	_overlay_buttons = {
		"natural": %LayerNaturalBtn,
		"temperature": %LayerTempBtn,
		"radiation": %LayerRadBtn,
		"light": %LayerLightBtn,
		"population": %LayerPopBtn,
		"shelter_gap": %LayerShelterBtn,
		"food": %LayerFoodBtn,
	}
	for mode_id in _overlay_buttons:
		var btn: Button = _overlay_buttons[mode_id]
		btn.pressed.connect(_on_overlay_mode_selected.bind(mode_id))
	%FollowRotationButton.toggled.connect(_on_follow_rotation_toggled)
	%ResetCameraButton.pressed.connect(_on_reset_camera_pressed)
	_sync_overlay_buttons(%PlanetGlobeView.view_mode)
	%FacClearBtn.pressed.connect(_on_facility_workers.bind("clear", 0))
	%FacMinusBtn.pressed.connect(_on_facility_workers.bind("remove", 1))
	%FacPlusBtn.pressed.connect(_on_facility_workers.bind("add", 1))
	%FacFillBtn.pressed.connect(_on_facility_workers.bind("fill", 0))
	%FacRepairBtn.pressed.connect(_on_facility_repair)
	%SkipGuidanceButton.pressed.connect(_on_skip_guidance)
	%CloseGuidanceControlButton.pressed.connect(_close_guidance_controls)
	%CloseEventsButton.pressed.connect(_close_event_log)
	%GameOverEventsButton.pressed.connect(_open_event_log)
	%GameOverMenuButton.pressed.connect(_return_to_main_menu)
	%DeferGuidanceGroupButton.pressed.connect(_toggle_guidance_group_deferred)
	%GuidanceModeOption.item_selected.connect(_on_guidance_mode_selected)
	%GuidanceModeOption.add_item("完整引导", 0)
	%GuidanceModeOption.add_item("精简提示", 1)
	%GuidanceModeOption.add_item("关闭引导", 2)
	_sync_speed_slider()


func _setup_zone_selector() -> void:
	%ObservedZoneOption.clear()
	_selectable_zone_ids.clear()
	if GameState.planet_zones == null:
		return
	for summary_value in GameState.get_public_zone_summaries():
		var summary: Dictionary = summary_value
		if not bool(summary.get("known", false)):
			continue
		var zone_id := int(summary.get("id", -1))
		var capital_mark := "★ " if GameState.settlement_system != null and zone_id == GameState.settlement_system.capital_zone_id else ""
		%ObservedZoneOption.add_item("%s区域 #%02d · %s · %s" % [
			capital_mark, zone_id, summary.get("terrain", "未知"), summary.get("knowledge_name", "未知"),
		], zone_id)
		_selectable_zone_ids.append(zone_id)
	_select_zone_option(GameState.observed_zone_id)
	%ObservedZoneOption.tooltip_text = "只切换地表观察点；不会迁都、移动人口或改变建造目标。"


func _input(event: InputEvent) -> void:
	if not event is InputEventKey or not event.pressed or event.echo:
		return
	if event.is_action_pressed("ui_cancel"):
		if %QuickBuildOverlay.visible:
			get_viewport().set_input_as_handled()
			_close_quick_build()
		elif _hazard_modal.get("backdrop", null) != null and _hazard_modal["backdrop"].visible:
			get_viewport().set_input_as_handled()
			_hazard_modal["backdrop"].visible = false
		elif _event_modal.get("backdrop", null) != null and _event_modal["backdrop"].visible:
			get_viewport().set_input_as_handled()
			_event_modal["backdrop"].visible = false
		elif _objectives_modal.get("backdrop", null) != null and _objectives_modal["backdrop"].visible:
			get_viewport().set_input_as_handled()
			_objectives_modal["backdrop"].visible = false
		elif _chronicle_modal.get("backdrop", null) != null and _chronicle_modal["backdrop"].visible:
			get_viewport().set_input_as_handled()
			_chronicle_modal["backdrop"].visible = false
		elif _victory_modal.get("backdrop", null) != null and _victory_modal["backdrop"].visible:
			get_viewport().set_input_as_handled()
			GameState.acknowledge_victory_continue()
			_victory_modal["backdrop"].visible = false
		elif %DeveloperOverlay.visible:
			get_viewport().set_input_as_handled()
			_close_developer_tools()
		elif %GuidanceControlOverlay.visible:
			get_viewport().set_input_as_handled()
			_close_guidance_controls()
		elif %EventLogOverlay.visible:
			get_viewport().set_input_as_handled()
			_close_event_log()
	elif event.keycode in [KEY_PLUS, KEY_EQUAL, KEY_KP_ADD]:
		_change_speed(1)
		get_viewport().set_input_as_handled()
	elif event.keycode in [KEY_MINUS, KEY_KP_SUBTRACT]:
		_change_speed(-1)
		get_viewport().set_input_as_handled()
	elif event.keycode in [KEY_1, KEY_2, KEY_3, KEY_4, KEY_5, KEY_0]:
		var shortcut_scale := {
			KEY_1: 1.0, KEY_2: 2.0, KEY_3: 5.0, KEY_4: 20.0, KEY_5: 5.0, KEY_0: 10.0,
		}[event.keycode] as float
		_set_speed(shortcut_scale)
		get_viewport().set_input_as_handled()
	elif event.keycode == KEY_TAB:
		var next_mode: String = %PlanetGlobeView.cycle_view_mode()
		_sync_overlay_buttons(next_mode)
		get_viewport().set_input_as_handled()
	elif event.keycode == KEY_R:
		_on_focus_zone_pressed()
		get_viewport().set_input_as_handled()


func _show_toast(p_text: String, p_success: bool = true) -> void:
	if p_text.is_empty():
		return
	var accent := UIStyleKitScript.COLOR_EMERALD if p_success else UIStyleKitScript.COLOR_CORAL
	%ActionToastPanel.add_theme_stylebox_override(
		"panel",
		UIStyleKitScript.make_card_style(accent, Color(0.05, 0.085, 0.15, 0.96), 4)
	)
	%ActionToastLabel.text = ("%s %s" % ["✓" if p_success else "!", p_text])
	%ActionToastLabel.add_theme_color_override("font_color", accent.lightened(0.32))
	%ActionToastPanel.visible = true
	_toast_deadline_msec = Time.get_ticks_msec() + 3600


func _refresh_panels() -> void:
	if not GameState.game_started:
		return

	var state: Dictionary = GameState.get_state()
	var entities_data: Dictionary = state["entities"]
	var resources_data: Dictionary = entities_data["resources"]
	var pop_data: Dictionary = entities_data["population"]
	var management: Dictionary = GameState.get_management_snapshot()
	var resource_flow: Dictionary = management.get("resource_flow", {})
	var power: Dictionary = management.get("power", {})
	var telescope_unlocked: bool = GameState.tech_tree.is_unlocked("telescope")
	var awaiting_capital: bool = GameState.settlement_system != null and GameState.settlement_system.capital_zone_id < 0
	%CapitalOverlay.visible = awaiting_capital
	%PauseButton.disabled = awaiting_capital
	%SpeedSlider.editable = not awaiting_capital
	for navigation_button in [%TechTreeButton, %DecisionButton, %ZoneViewButton, %StarmapButton]:
		navigation_button.disabled = awaiting_capital
	if awaiting_capital:
		_refresh_capital_selection()
	else:
		_refresh_zone_selector_if_needed()
	%StarmapButton.disabled = not GameState.can_access_starmap()
	if awaiting_capital:
		%StarmapButton.disabled = true
	if GameState.developer_mode and not telescope_unlocked:
		%StarmapButton.text = "[调试] 星图"
		%StarmapButton.tooltip_text = "开发者模式已绕过望远镜解锁条件"
	else:
		%StarmapButton.text = "星图" if not %StarmapButton.disabled else "🔒 星图"
		%StarmapButton.tooltip_text = "研发「望远镜」后解锁" if %StarmapButton.disabled else "进入3D星图"
	%DeveloperModeLabel.visible = GameState.developer_mode
	%DeveloperToolsButton.visible = GameState.developer_mode
	%PauseButton.text = "等待首都" if awaiting_capital else ("▶ 继续" if GameState.paused else "⏸ 暂停")
	if not awaiting_capital:
		if GameState.paused:
			UIStyleKitScript.apply_button_accent(%PauseButton, UIStyleKitScript.COLOR_AMBER, 0.24)
		else:
			UIStyleKitScript.clear_button_accent(%PauseButton)
	_sync_speed_slider()

	# ── Progressive Survival Compass ──
	var compass: Dictionary = state.get("survival_compass", {})
	if not compass.is_empty():
		%CompassPhaseLabel.text = "🧭 文明行动罗盘 · %s" % str(compass.get("phase_tag", "当前指引"))
		%CompassTitleLabel.text = str(compass.get("title", ""))
		%CompassWhyLabel.text = str(compass.get("why", ""))
		_current_compass_action = str(compass.get("action_id", ""))
		%CompassActionButton.text = str(compass.get("action_label", "立即前往"))
		%CompassActionButton.visible = not _current_compass_action.is_empty()

	# ── Vital Bars & Progressive Cognitive Disclosure ──
	var power_revealed: bool = GameState.is_feature_revealed("power_grid")
	%VitalHeader.text = "▍生存与能源态势" if power_revealed else "▍部族生计与民心"
	%PowerBarLabel.visible = power_revealed
	%PowerBar.visible = power_revealed

	var rad_layer_ok: bool = GameState.is_feature_revealed("radiation_layer")
	var shelter_layer_ok: bool = GameState.is_feature_revealed("shelter_layer")
	%LayerRadBtn.visible = rad_layer_ok
	%LayerShelterBtn.visible = shelter_layer_ok
	if (%PlanetGlobeView.view_mode == "radiation" and not rad_layer_ok) or (%PlanetGlobeView.view_mode == "shelter_gap" and not shelter_layer_ok):
		%PlanetGlobeView.set_view_mode("natural")
		_sync_overlay_buttons("natural")

	var food_stock := float(resources_data.get("food", 0.0))
	var food_net := float((resource_flow.get("food", {}) as Dictionary).get("net", 0.0))
	var food_days := (food_stock / -food_net) if food_net < -0.001 else (99.0 if food_stock > 0.01 else 0.0)
	if food_net < -0.001:
		%FoodBarLabel.text = "口粮  %.0f（%+.1f/天 · 剩余 %.1f 天）" % [food_stock, food_net, food_days]
		%FoodBar.value = clampf(food_days / 30.0 * 100.0, 0.0, 100.0)
		UIStyleKitScript.set_progress_color(
			%FoodBar,
			UIStyleKitScript.COLOR_CORAL if food_days < 7.0 else (UIStyleKitScript.COLOR_AMBER if food_days < 15.0 else UIStyleKitScript.COLOR_CYAN)
		)
	else:
		%FoodBarLabel.text = "口粮  %.0f（%+.1f/天 · 稳定）" % [food_stock, food_net]
		%FoodBar.value = clampf(food_stock / maxf(100.0, float(pop_data.get("total", 100)) * 3.0) * 100.0, 8.0, 100.0)
		UIStyleKitScript.set_progress_color(%FoodBar, UIStyleKitScript.COLOR_EMERALD)

	var gen := float(power.get("generation", 0.0))
	var load_kw := float(power.get("consumption", 0.0))
	if power_revealed:
		var priority_tag := " · 维生优先" if GameState.entities.is_power_priority_active() else ""
		%PowerBarLabel.text = "电力  %.1f / %.1f kW%s" % [gen, load_kw, priority_tag]
		if load_kw <= 0.001:
			%PowerBar.value = 100.0 if gen > 0.0 else 0.0
			UIStyleKitScript.set_progress_color(%PowerBar, UIStyleKitScript.COLOR_CYAN)
		else:
			var ratio := clampf(gen / load_kw, 0.0, 1.0)
			%PowerBar.value = ratio * 100.0
			UIStyleKitScript.set_progress_color(
				%PowerBar,
				UIStyleKitScript.COLOR_EMERALD if ratio >= 0.99 else (UIStyleKitScript.COLOR_AMBER if ratio >= 0.7 else UIStyleKitScript.COLOR_CORAL)
			)

	var stab_pct: float = float(GameState.entities.social_stability) * 100.0
	var health_pct: float = float(GameState.entities.population_health) * 100.0
	%StabilityBarLabel.text = "安定 %.0f%%  ·  健康 %.0f%%" % [stab_pct, health_pct]
	%StabilityBar.value = minf(stab_pct, health_pct)
	UIStyleKitScript.set_progress_color(
		%StabilityBar,
		UIStyleKitScript.COLOR_EMERALD if minf(stab_pct, health_pct) >= 75.0 else (UIStyleKitScript.COLOR_AMBER if minf(stab_pct, health_pct) >= 55.0 else UIStyleKitScript.COLOR_CORAL)
	)

	var objectives_view: Dictionary = GameState.get_objectives_view()
	if not objectives_view.is_empty():
		var current_objective: Dictionary = objectives_view.get("current", {})
		%EraBadgeLabel.text = "◆ %s  ·  里程碑 %d / %d" % [
			objectives_view.get("era", {}).get("name", "求生纪元"),
			int(objectives_view.get("completed_count", 0)),
			int(objectives_view.get("total_count", 0)),
		]
		%ObjectiveTitleLabel.text = str(current_objective.get("title", "阶段目标"))
		%ObjectiveProgressBar.value = float(current_objective.get("progress", 0.0))
		%ObjectiveDetailLabel.text = str(current_objective.get("detail", ""))
		UIStyleKitScript.set_progress_color(
			%ObjectiveProgressBar,
			UIStyleKitScript.COLOR_EMERALD if bool(current_objective.get("complete", false)) else UIStyleKitScript.COLOR_CYAN
		)

	# ── Resource & Workforce Summaries (Progressively Revealed) ──
	var visible_res_keys: Array[String] = ["iron"]
	if GameState.is_feature_revealed("copper"):
		visible_res_keys.append("copper")
	if GameState.is_feature_revealed("rare_mineral"):
		visible_res_keys.append("rare_mineral")
	visible_res_keys.append("algae_fuel")
	if GameState.is_feature_revealed("fossil_fuel"):
		visible_res_keys.append("fossil_fuel")

	var resource_lines: Array[String] = []
	for key in visible_res_keys:
		var flow: Dictionary = resource_flow.get(key, {})
		resource_lines.append("%s  %.1f（%+.1f/天）" % [
			EntityManagerScript.RESOURCE_DISPLAY_NAMES.get(key, key),
			float(resources_data.get(key, 0.0)),
			float(flow.get("net", 0.0)),
		])
	%ResourceSummary.text = "\n".join(resource_lines)
	%ResourceSummary.tooltip_text = "随着冶金、深矿与化石开采知识突破，高阶工业矿物将自动在此展开。"

	var rates: Dictionary = GameState.research_output_rate
	var research_lines: Array[String] = ["基础科研 %.2f/天" % float(rates.get("basic", 0.0))]
	if GameState.is_feature_revealed("applied_research"):
		research_lines.append("应用 %.2f/天" % float(rates.get("applied", 0.0)))
	if GameState.is_feature_revealed("theoretical_research"):
		research_lines.append("理论 %.2f/天" % float(rates.get("theoretical", 0.0)))
	var building_workers: int = GameState.entities.get_total_building_workers()
	var external_workers := int(management.get("external_reserved_workers", 0))
	var dehydrate_line := ""
	if GameState.is_feature_revealed("dehydration"):
		dehydrate_line = "  ·  脱水库 %d/%d" % [pop_data.get("stored_population", 0), pop_data.get("storage_capacity", 0)]
	%CivilizationSummary.text = "总人口 %d  ·  闲置 %d\n生产/施工 %d  ·  求知/在途 %d\n生育岗位 %d%s\n%s" % [
		pop_data.get("total", 0), GameState.entities.get_idle_population(),
		building_workers, external_workers,
		pop_data.get("breeders", 0),
		dehydrate_line,
		" · ".join(research_lines),
	]
	%CivilizationSummary.tooltip_text = "人口会被生育、生产、教学与研究岗位占用；安定度与健康低于 100% 时会降低实际生产效率。"

	# ── Inspected / Observed Zone & 3D Planet Globe ──
	if _inspected_zone_id < 0 or GameState.planet_zones.get_zone(_inspected_zone_id) == null:
		_inspected_zone_id = GameState.observed_zone_id
	var active_zone_id := _inspected_zone_id
	var zone = GameState.planet_zones.get_zone(active_zone_id)
	if zone == null:
		return
	_select_zone_option(GameState.observed_zone_id)
	%PlanetGlobeView.set_selected_zone(active_zone_id)
	%PlanetGlobeView.refresh_from_state(state)
	var zone_knowledge: Dictionary = GameState.get_zone_knowledge(active_zone_id)
	var public_data: Dictionary = zone_knowledge.get("public_data", {})
	var live_visible: bool = bool(zone_knowledge.get("live_visible", false))
	var local_pop: int = int(GameState.settlement_system.get_population(zone.zone_id))
	var buildings: Array = GameState.entities.get_buildings_in_zone(active_zone_id) if live_visible else []
	if live_visible:
		%RegionInfoLabel.text = "区域 #%02d · %s\n地形 %s · %.0f° / %.0f°\n地表 %.1f℃ · 气温 %.1f℃\n辐射 %.2f · 光照 %.0f%%\n大气 %s\n人口 %d · 设施 %d 座" % [
			zone.zone_id, zone_knowledge.get("level_name", "未知"), public_data.get("terrain", "未知"),
			public_data.get("latitude", zone.lat_center), public_data.get("longitude", zone.lon_center),
			public_data.get("temperature", 0.0), public_data.get("air_temperature", public_data.get("temperature", 0.0)),
			public_data.get("radiation", 0.0), float(public_data.get("light_intensity", 0.0)) * 100.0,
			public_data.get("atmosphere_state", "未知"), local_pop, buildings.size(),
		]
	elif zone_knowledge.get("terrain_known", false):
		%RegionInfoLabel.text = "区域 #%02d · 实时未知\n地形记录 %s · %.0f° / %.0f°\n\n当前无人覆盖。\n温度、辐射、光照与大气状态未知。" % [
			zone.zone_id, public_data.get("terrain", "未知"), public_data.get("latitude", zone.lat_center),
			public_data.get("longitude", zone.lon_center),
		]
	else:
		%RegionInfoLabel.text = "区域 #%02d · 未知星域\n\n文明尚未观察或踏足此地。\n若与有人驻点相邻，可直接在下方派队勘探。" % zone.zone_id
	%RegionInfoLabel.tooltip_text = "这里只展示文明在当前认知等级下已知的区域信息。"

	var can_operate_local: bool = not awaiting_capital and live_visible and local_pop > 0
	%RecordObservationButton.disabled = not can_operate_local
	%EcologyObservationButton.disabled = not can_operate_local
	%HeatTrialButton.disabled = not can_operate_local
	%QuickAutoStaffButton.disabled = not can_operate_local
	%QuickBuildButton.disabled = not can_operate_local
	_refresh_observation_button_labels()
	_refresh_ruin_study_card(active_zone_id)
	_refresh_astrodynamics_quick_card(state)
	_refresh_selected_facility_panel(live_visible)
	_refresh_globe_ops_panel(active_zone_id, awaiting_capital)

	var phen_view: Dictionary = state.get("celestial_phenomena", {})
	var sky_lines: Array[String] = []
	if not phen_view.is_empty():
		sky_lines.append("%s\n%s" % [str(phen_view.get("badge", "")), str(phen_view.get("summary", ""))])
	var precise_sky: bool = GameState.developer_mode or GameState.can_access_starmap() or (
		GameState.knowledge_system != null and GameState.knowledge_system.get_node_state("celestial_motion") >= KnowledgeSystemScript.KnowledgeState.MASTERED
	)
	for source_index in range(3):
		var observation: Dictionary = %PlanetGlobeView.get_body_altitude_azimuth(source_index)
		if observation.is_empty():
			continue
		var s_prof: Dictionary = GameState.celestial_phenomena.get_star_profile(source_index) if GameState.celestial_phenomena != null else {}
		var s_name := str(s_prof.get("short_name", "恒星 %d" % (source_index + 1)))
		var alt_deg := float(observation.get("altitude_degrees", 0.0))
		if precise_sky:
			sky_lines.append("%s：仰角 %+.1f° · 方位 %.0f°%s" % [
				s_name,
				alt_deg,
				float(observation.get("azimuth_degrees", 0.0)),
				"" if observation.get("above_horizon", false) else "（地平线下）",
			])
		else:
			var desc := "已沉入地平线下"
			if alt_deg >= 52.0:
				desc = "高悬天顶，日影极短"
			elif alt_deg >= 15.0:
				desc = "斜挂半空，照耀大地"
			elif alt_deg > 0.0:
				desc = "低悬地平线，晨昏微光"
			sky_lines.append("%s：%s" % [s_name, desc])
	%SkyInfoLabel.text = "\n".join(sky_lines)
	%SkyInfoLabel.tooltip_text = "掌握「天象周期」或研发「望远镜」后将解锁精确天球仰角与方位角读数。"

	var scenario: Dictionary = state.get("scenario", {})
	var rule_text: String
	if scenario.get("simulation_phase", "") == "STABLE_EPHEMERIS":
		var days_left: float = scenario.get("days_until_chaos", 0.0)
		var days_per_year: float = maxf(1.0, float(scenario.get("days_per_year", 1.0)))
		rule_text = "稳定纪元 %.1f 年" % (days_left / days_per_year)
	else:
		rule_text = "真实三体混沌"
	var forecast: Dictionary = state.get("hazard_forecast", {})
	var forecast_names := ["无文明预警", "定性天象预警", "区域风险预测", "伤亡区间预测", "高精度概率预测"]
	var forecast_level := clampi(int(forecast.get("level", 0)), 0, forecast_names.size() - 1)
	if power_revealed:
		%GlobalResourceLabel.text = "食物 %.0f（%+.1f/天） · 电力 %.0f/%.0f kW · 铁 %.0f" % [
			food_stock, food_net, gen, load_kw, resources_data.get("iron", 0.0),
		]
	else:
		%GlobalResourceLabel.text = "食物 %.0f（%+.1f/天） · 铁矿 %.0f · 藻燃料 %.0f" % [
			food_stock, food_net, resources_data.get("iron", 0.0), resources_data.get("algae_fuel", 0.0),
		]
	%GlobalCivilizationLabel.text = "人口 %d · 空闲 %d · %s" % [
		pop_data.get("total", 0), GameState.entities.get_idle_population(), forecast_names[forecast_level],
	]
	%GlobalTimeLabel.text = "第 %.1f 天 · %dx · %s · %s" % [
		state.get("game_time", 0.0), int(GameState.time_scale), "已暂停" if GameState.paused else "运行中", rule_text,
	]
	var latest_event: Dictionary = management.get("latest_event", {})
	if GameState.notifications_enabled() and not latest_event.is_empty():
		%LatestEventLabel.text = "第 %.1f 天 · %s：%s" % [
			latest_event.get("game_day", 0.0),
			latest_event.get("title", "事件"),
			latest_event.get("detail", ""),
		]
	else:
		%LatestEventLabel.text = "通知显示已关闭；完整事件仍可在「日志」中查看"
	%LatestEventLabel.tooltip_text = str(latest_event.get("detail", ""))
	%GameOverOverlay.visible = GameState.game_over and not %EventLogOverlay.visible
	%GameOverReason.text = GameState.game_over_reason
	_update_alert(public_data)
	_refresh_progression_buttons(management, objectives_view)
	_refresh_command_dispatch(management, awaiting_capital)
	_refresh_guidance()
	_check_victory_overlay(state.get("astrodynamics", {}))


func _refresh_command_dispatch(p_management: Dictionary, p_awaiting_capital: bool) -> void:
	var items: Array[Dictionary] = []
	if not p_awaiting_capital and GameState.entities != null:
		var pending_event: Dictionary = GameState.get_pending_civilization_event()
		if not pending_event.is_empty():
			items.append({
				"id": "dilemma:%s" % str(pending_event.get("event_id", "")),
				"text": "📜 待决政务：%s" % str(pending_event.get("title", "")),
				"accent": UIStyleKitScript.COLOR_AMBER,
				"action": "open_event",
			})

		var hazard: Dictionary = p_management.get("hazard", {})
		var active_hazard: Dictionary = hazard.get("active_hazard", {})
		var assessment: Dictionary = hazard.get("latest_assessment", {})
		if not active_hazard.is_empty():
			items.append({
				"id": "hazard:active",
				"text": "⚠ 环境危机进行中（点击查看响应）",
				"accent": UIStyleKitScript.COLOR_CORAL,
				"action": "open_hazard",
			})
		elif float(assessment.get("trigger_score", 0.0)) > 0.0:
			items.append({
				"id": "hazard:warning",
				"text": "⚠ 区域环境压力升高 · 确认预案",
				"accent": UIStyleKitScript.COLOR_AMBER,
				"action": "open_hazard",
			})

		var unstaffed := 0
		var damaged_id := -1
		for building in GameState.entities.get_buildings_in_zone(GameState.observed_zone_id):
			if building.destroyed:
				continue
			if building.worker_capacity > 0 and building.assigned_workers < building.worker_capacity:
				unstaffed += 1
			if damaged_id < 0 and float(building.durability) < float(building.max_durability) - 1.0:
				damaged_id = int(building.id)
		if unstaffed > 0 and GameState.entities.get_idle_population() > 0:
			items.append({
				"id": "staff:%d:%d" % [GameState.observed_zone_id, unstaffed],
				"text": "⚙ 当前区 %d 座设施有空岗 · 一键补员" % unstaffed,
				"accent": UIStyleKitScript.COLOR_CYAN,
				"action": "auto_staff",
			})
		if damaged_id >= 0:
			items.append({
				"id": "repair:%d" % damaged_id,
				"text": "🔧 当前区有受损设施 · 点击快修",
				"accent": UIStyleKitScript.COLOR_AMBER,
				"action": "select_building:%d" % damaged_id,
			})

		if GameState.knowledge_system != null and GameState.research_project_system != null and GameState.engineering_project_system != null:
			var research_slots: int = int(GameState.research_project_system.get_unfinished_project_ids().size())
			var eng_slots: int = int(GameState.engineering_project_system.get_unfinished_project_ids().size())
			var researchable_count := 0
			var engineerable_count := 0
			for node_value in GameState.knowledge_system.get_visible_nodes():
				var node_view: Dictionary = node_value
				var st := int(node_view.get("state", 0))
				if st == KnowledgeSystemScript.KnowledgeState.RESEARCHABLE:
					researchable_count += 1
				elif st == KnowledgeSystemScript.KnowledgeState.MASTERED and not (node_view.get("engineering_projects", []) as Array).is_empty():
					engineerable_count += 1
			if research_slots < GameState.research_project_system.MAX_ACTIVE_SLOTS and researchable_count > 0:
				items.append({
					"id": "research:ready:%d" % researchable_count,
					"text": "✦ %d 项知识已具备研究条件 → 前往" % researchable_count,
					"accent": UIStyleKitScript.COLOR_EMERALD,
					"action": "open_tech",
				})
			elif eng_slots < GameState.engineering_project_system.MAX_ACTIVE_SLOTS and engineerable_count > 0:
				items.append({
					"id": "eng:ready:%d" % engineerable_count,
					"text": "✦ %d 项理论可启动工程化 → 前往" % engineerable_count,
					"accent": UIStyleKitScript.COLOR_CYAN,
					"action": "open_tech",
				})
			elif research_slots > 0 or eng_slots > 0:
				items.append({
					"id": "projects:running:%d:%d" % [research_slots, eng_slots],
					"text": "🔬 进行中：研究 %d · 工程 %d（查看）" % [research_slots, eng_slots],
					"accent": UIStyleKitScript.COLOR_CYAN,
					"action": "open_tech",
				})

	var signature_parts: Array[String] = []
	for item in items:
		signature_parts.append("%s|%s" % [item["id"], item["text"]])
	var signature := ";".join(signature_parts)
	if signature == _last_dispatch_signature:
		return
	_last_dispatch_signature = signature
	_clear_children(%DispatchBox)
	if items.is_empty():
		var calm := Label.new()
		calm.text = "✓ 当前暂无紧迫待办，可探索周边或推进知识。"
		calm.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		calm.add_theme_font_size_override("font_size", 13)
		calm.add_theme_color_override("font_color", UIStyleKitScript.COLOR_MUTED)
		%DispatchBox.add_child(calm)
		return
	var shown := mini(items.size(), 4)
	for index in range(shown):
		var item: Dictionary = items[index]
		var button := Button.new()
		button.name = "DispatchBtn%d" % index
		button.text = str(item["text"])
		button.alignment = HORIZONTAL_ALIGNMENT_LEFT
		button.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		button.custom_minimum_size = Vector2(0.0, 34.0)
		button.add_theme_font_size_override("font_size", 13)
		UIStyleKitScript.apply_button_accent(button, item["accent"], 0.16)
		button.pressed.connect(_execute_dispatch_action.bind(str(item["action"])))
		%DispatchBox.add_child(button)


func _execute_dispatch_action(p_action: String) -> void:
	if p_action == "open_event":
		_open_event()
	elif p_action == "open_hazard":
		_open_hazard()
	elif p_action == "auto_staff":
		_on_quick_auto_staff()
	elif p_action == "open_tech":
		_on_tech_tree_pressed()
	elif p_action.begins_with("select_building:"):
		var b_id := int(p_action.split(":")[1])
		_on_surface_building_clicked(b_id)


func _on_surface_building_clicked(p_building_id: int) -> void:
	_selected_facility_id = p_building_id
	if GameState.entities != null:
		var b = GameState.entities.get_building(p_building_id)
		if b != null:
			_inspected_zone_id = int(b.zone_id)
			GameState.set_observed_zone(int(b.zone_id))
	%PlanetGlobeView.set_selected_building(p_building_id)
	_refresh_selected_facility_panel(true)


func _on_globe_zone_selected(p_zone_id: int) -> void:
	if GameState.planet_zones == null or GameState.planet_zones.get_zone(p_zone_id) == null:
		return
	if GameState.settlement_system != null and GameState.settlement_system.capital_zone_id < 0:
		if not GameState.settlement_system.get_candidate_view(p_zone_id).is_empty():
			_select_capital_candidate(p_zone_id)
		return
	_inspected_zone_id = p_zone_id
	_selected_facility_id = -1
	%PlanetGlobeView.set_selected_building(-1)
	if GameState.developer_mode or (GameState.settlement_system != null and GameState.settlement_system.is_zone_visible(p_zone_id)):
		GameState.set_observed_zone(p_zone_id)
	_refresh_panels()


func _on_overlay_mode_selected(p_mode: String) -> void:
	%PlanetGlobeView.set_view_mode(p_mode)
	_sync_overlay_buttons(p_mode)


func _sync_overlay_buttons(p_mode: String) -> void:
	for mode_id in _overlay_buttons:
		var btn: Button = _overlay_buttons[mode_id]
		var active: bool = mode_id == p_mode
		btn.set_pressed_no_signal(active)
		if active:
			UIStyleKitScript.apply_button_accent(btn, UIStyleKitScript.COLOR_CYAN, 0.24)
		else:
			UIStyleKitScript.clear_button_accent(btn)


func _on_follow_rotation_toggled(p_pressed: bool) -> void:
	%PlanetGlobeView.set_follow_planet_rotation(p_pressed)
	%FollowRotationButton.text = "随星自转" if p_pressed else "惯性视角"


func _on_reset_camera_pressed() -> void:
	%PlanetGlobeView.reset_camera_zoom()


func _on_focus_zone_pressed() -> void:
	var target_id := _inspected_zone_id if _inspected_zone_id >= 0 else GameState.observed_zone_id
	%PlanetGlobeView.focus_on_zone(target_id, false)


func _refresh_selected_facility_panel(p_live_visible: bool) -> void:
	if not p_live_visible or _selected_facility_id < 0 or GameState.entities == null:
		%SelectedFacilityInfo.text = "点击 3D 星球表面的任意建筑模型，即可直接调整工人或修复。"
		%SelectedFacilityActions.visible = false
		%FacRepairBtn.visible = false
		return
	var building = GameState.entities.get_building(_selected_facility_id)
	var active_zone := _inspected_zone_id if _inspected_zone_id >= 0 else GameState.observed_zone_id
	if building == null or int(building.zone_id) != active_zone:
		_selected_facility_id = -1
		%PlanetGlobeView.set_selected_building(-1)
		%SelectedFacilityInfo.text = "点击 3D 星球表面的任意建筑模型，即可直接调整工人或修复。"
		%SelectedFacilityActions.visible = false
		%FacRepairBtn.visible = false
		return
	var status := "运行中"
	if building.destroyed:
		status = "已损毁"
	elif building.under_construction:
		status = "施工中 %.0f%%" % (building.build_progress / maxf(building.build_time, 0.001) * 100.0)
	elif building.assigned_workers <= 0:
		status = "停工：无人员"
	elif float(building.last_run_ratio) <= 0.001:
		status = "停工：缺供能/原料"
	elif float(building.last_run_ratio) < 0.999:
		status = "部分运行 %.0f%%" % (float(building.last_run_ratio) * 100.0)

	var out_parts: Array[String] = []
	for res_key in building.last_output_rate:
		out_parts.append("%s +%.1f/天" % [
			EntityManagerScript.RESOURCE_DISPLAY_NAMES.get(res_key, res_key),
			float(building.last_output_rate[res_key]),
		])
	var out_line := "产出：%s" % " · ".join(out_parts) if not out_parts.is_empty() else "产出：0"
	%SelectedFacilityInfo.text = "%s [%s]\n工人 %d / %d · 耐久 %.0f / %.0f\n%s" % [
		building.building_name, status,
		building.assigned_workers, building.worker_capacity,
		building.durability, building.max_durability,
		out_line,
	]
	var has_slots: bool = not building.destroyed and building.worker_capacity > 0
	%SelectedFacilityActions.visible = has_slots
	if has_slots:
		var idle: int = GameState.entities.get_idle_population()
		%FacClearBtn.disabled = building.assigned_workers <= 0
		%FacMinusBtn.disabled = building.assigned_workers <= 0
		%FacPlusBtn.disabled = idle <= 0 or building.assigned_workers >= building.worker_capacity
		%FacFillBtn.disabled = idle <= 0 or building.assigned_workers >= building.worker_capacity
	var missing := maxf(0.0, float(building.max_durability) - float(building.durability))
	%FacRepairBtn.visible = not building.destroyed and missing > 0.5
	if %FacRepairBtn.visible:
		var cost_iron := int(maxf(1.0, ceil(missing * 0.5)))
		var cost_copper := int(maxf(1.0, ceil(missing * 0.08)))
		%FacRepairBtn.text = "修复设施（铁 %d · 铜 %d）" % [cost_iron, cost_copper]


func _on_facility_workers(p_action: String, p_amount: int) -> void:
	if _selected_facility_id < 0 or GameState.entities == null:
		return
	var building = GameState.entities.get_building(_selected_facility_id)
	if building == null:
		return
	var idle: int = GameState.entities.get_idle_population()
	var result: Dictionary = {"success": false, "message": "无法调整岗位"}
	match p_action:
		"add":
			var count := mini(p_amount, mini(building.worker_capacity - building.assigned_workers, idle))
			result = GameState.assign_regional_building_workers(_selected_facility_id, count) if count > 0 else {"success": false, "message": "没有空余岗位或闲置人口"}
		"remove":
			var count := mini(p_amount, building.assigned_workers)
			result = GameState.unassign_regional_building_workers(_selected_facility_id, count) if count > 0 else {"success": false, "message": "该设施当前没有工人"}
		"fill":
			var count := mini(building.worker_capacity - building.assigned_workers, idle)
			result = GameState.assign_regional_building_workers(_selected_facility_id, count) if count > 0 else {"success": false, "message": "没有空余岗位或闲置人口"}
		"clear":
			result = GameState.unassign_regional_building_workers(_selected_facility_id, building.assigned_workers) if building.assigned_workers > 0 else {"success": false, "message": "该设施当前没有工人"}
	var msg := str(result.get("message", ""))
	if result.get("success", false) and msg.is_empty():
		msg = "%s 工人已更新为 %d / %d" % [building.building_name, building.assigned_workers, building.worker_capacity]
	_show_toast(msg, bool(result.get("success", false)))
	_refresh_panels()


func _on_facility_repair() -> void:
	if _selected_facility_id < 0:
		return
	var result: Dictionary = GameState.repair_regional_building(_selected_facility_id)
	_show_toast(str(result.get("message", "")), bool(result.get("success", false)))
	_refresh_panels()


func _on_quick_auto_staff() -> void:
	var target_id := _inspected_zone_id if _inspected_zone_id >= 0 else GameState.observed_zone_id
	var result: Dictionary = GameState.auto_assign_zone_workers(target_id)
	_show_toast(str(result.get("message", "")), bool(result.get("success", false)))
	_refresh_panels()


func _refresh_globe_ops_panel(p_zone_id: int, p_awaiting_capital: bool) -> void:
	if p_awaiting_capital or GameState.settlement_system == null or GameState.region_movement_system == null:
		if _last_globe_ops_signature != "awaiting":
			_last_globe_ops_signature = "awaiting"
			_clear_children(%GlobeOpsVBox)
			var waiting := Label.new()
			waiting.text = "确立文明发源地后，可直接点击星球任意区块派出勘探队、迁徙队伍或补给运输队。"
			waiting.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			waiting.add_theme_font_size_override("font_size", 13)
			waiting.add_theme_color_override("font_color", UIStyleKitScript.COLOR_MUTED)
			%GlobeOpsVBox.add_child(waiting)
		return

	var exp_origin := _find_populated_neighbor(p_zone_id)
	var mig_origin := _find_migration_source(p_zone_id)
	var is_visible: bool = GameState.settlement_system.is_zone_visible(p_zone_id)
	var active_ops: Array = []
	var op_sig_parts: Array[String] = []
	for op_id_val in GameState.region_movement_system.operations:
		var op: Dictionary = GameState.region_movement_system.operations[op_id_val]
		var st := int(op.get("status", -1))
		if st in [
			GameState.region_movement_system.OperationStatus.TRAVELLING,
			GameState.region_movement_system.OperationStatus.RETURNING,
			GameState.region_movement_system.OperationStatus.PAUSED,
			GameState.region_movement_system.OperationStatus.STRANDED,
		]:
			active_ops.append(op)
			op_sig_parts.append("%s:%d:%d" % [op_id_val, st, int(op.get("current_zone_id", -1))])
	var sig := "z:%d|v:%s|eo:%d|mo:%d|ops:%s" % [p_zone_id, is_visible, exp_origin, mig_origin, ",".join(op_sig_parts)]
	if sig == _last_globe_ops_signature:
		return
	_last_globe_ops_signature = sig
	_clear_children(%GlobeOpsVBox)

	var added_action := false
	if exp_origin >= 0:
		var route_plan: Dictionary = GameState.region_movement_system.plan_route(
			exp_origin, p_zone_id, GameState.planet_zones, GameState.settlement_system, true
		)
		var exp_btn := Button.new()
		exp_btn.name = "GlobeExploreBtn"
		exp_btn.text = "🧭 派出 5 人勘探 #%02d（自 #%02d）" % [p_zone_id, exp_origin]
		exp_btn.custom_minimum_size = Vector2(0.0, 36.0)
		exp_btn.disabled = not route_plan.get("success", false)
		exp_btn.tooltip_text = str(route_plan.get("cost_explanation", route_plan.get("message", "")))
		if not exp_btn.disabled:
			UIStyleKitScript.apply_button_accent(exp_btn, UIStyleKitScript.COLOR_CYAN, 0.20)
		exp_btn.pressed.connect(_dispatch_globe_expedition.bind(exp_origin, p_zone_id))
		%GlobeOpsVBox.add_child(exp_btn)
		added_action = true

	if is_visible and mig_origin >= 0:
		var route_plan: Dictionary = GameState.plan_region_route(mig_origin, p_zone_id)
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 6)
		var mig_btn := Button.new()
		mig_btn.name = "GlobeMigrateBtn"
		mig_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		mig_btn.custom_minimum_size = Vector2(0.0, 36.0)
		mig_btn.text = "🚶 迁徙 5 人至此"
		mig_btn.disabled = not route_plan.get("success", false)
		mig_btn.tooltip_text = "从 #%02d 迁徙 5 人并随行携带 3 日口粮（%s）" % [mig_origin, route_plan.get("cost_explanation", "")]
		if not mig_btn.disabled:
			UIStyleKitScript.apply_button_accent(mig_btn, UIStyleKitScript.COLOR_AMBER, 0.20)
		mig_btn.pressed.connect(_dispatch_globe_migration.bind(mig_origin, p_zone_id))
		row.add_child(mig_btn)

		var tr_btn := Button.new()
		tr_btn.name = "GlobeTransportBtn"
		tr_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		tr_btn.custom_minimum_size = Vector2(0.0, 36.0)
		tr_btn.text = "📦 运送 10 食物"
		tr_btn.disabled = not route_plan.get("success", false)
		tr_btn.tooltip_text = "从 #%02d 派 2 人往返运送 10 食物至 #%02d" % [mig_origin, p_zone_id]
		if not tr_btn.disabled:
			UIStyleKitScript.apply_button_accent(tr_btn, UIStyleKitScript.COLOR_EMERALD, 0.18)
		tr_btn.pressed.connect(_dispatch_globe_transport.bind(mig_origin, p_zone_id))
		row.add_child(tr_btn)
		%GlobeOpsVBox.add_child(row)
		added_action = true

	if not active_ops.is_empty():
		var type_names := {"migration": "迁徙", "exploration": "勘探", "transport": "运送", "capital_relocation": "迁都"}
		var status_names := ["行进中", "返程中", "断供!", "已抵达", "已终止", "已暂停"]
		for op_val in active_ops:
			var op: Dictionary = op_val
			var op_id := str(op.get("operation_id", ""))
			var st := int(op.get("status", 0))
			var op_row := HBoxContainer.new()
			op_row.add_theme_constant_override("separation", 4)
			var lbl := Label.new()
			lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			lbl.text = "%s %d人→#%02d（%s）" % [
				type_names.get(str(op.get("type", "")), "队伍"),
				int(op.get("population_count", 0)),
				int(op.get("destination_zone_id", -1)),
				status_names[clampi(st, 0, status_names.size() - 1)],
			]
			lbl.add_theme_font_size_override("font_size", 12)
			lbl.add_theme_color_override("font_color", Color(0.86, 0.90, 0.98))
			lbl.clip_text = true
			op_row.add_child(lbl)

			var pause_btn := Button.new()
			var is_paused: bool = st == GameState.region_movement_system.OperationStatus.PAUSED
			pause_btn.text = "继续" if is_paused else "暂停"
			pause_btn.custom_minimum_size = Vector2(46.0, 28.0)
			pause_btn.add_theme_font_size_override("font_size", 12)
			pause_btn.disabled = st == GameState.region_movement_system.OperationStatus.STRANDED
			pause_btn.pressed.connect(_toggle_globe_operation_pause.bind(op_id, is_paused))
			op_row.add_child(pause_btn)

			var stop_btn := Button.new()
			stop_btn.text = "停"
			stop_btn.custom_minimum_size = Vector2(32.0, 28.0)
			stop_btn.add_theme_font_size_override("font_size", 12)
			stop_btn.tooltip_text = "就地终止该行动"
			stop_btn.pressed.connect(_cancel_globe_operation.bind(op_id))
			op_row.add_child(stop_btn)
			%GlobeOpsVBox.add_child(op_row)
		added_action = true

	if not added_action:
		var tip := Label.new()
		tip.text = "点击星球上其他可见区域可直接派遣迁徙或运输；点击相邻未知区域可派队勘探。"
		tip.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		tip.add_theme_font_size_override("font_size", 13)
		tip.add_theme_color_override("font_color", UIStyleKitScript.COLOR_MUTED)
		%GlobeOpsVBox.add_child(tip)


func _find_populated_neighbor(p_target_zone_id: int) -> int:
	if GameState.planet_zones == null or GameState.settlement_system == null:
		return -1
	for neighbor_val in GameState.planet_zones.get_zone_neighbors(p_target_zone_id):
		var nid := int(neighbor_val)
		var knowledge: Dictionary = GameState.get_zone_knowledge(nid)
		if GameState.settlement_system.get_population(nid) > 0 and int(knowledge.get("level", 0)) >= GameState.settlement_system.ZoneKnowledgeLevel.FAMILIAR:
			return nid
	return -1


func _find_migration_source(p_target_zone_id: int) -> int:
	if GameState.settlement_system == null or GameState.planet_zones == null:
		return -1
	var cap_id := int(GameState.settlement_system.capital_zone_id)
	if cap_id >= 0 and cap_id != p_target_zone_id and GameState.settlement_system.get_population(cap_id) > 0:
		return cap_id
	for zone_id in range(GameState.planet_zones.zones.size()):
		if zone_id != p_target_zone_id and GameState.settlement_system.get_population(zone_id) > 0:
			return zone_id
	return -1


func _dispatch_globe_expedition(p_origin_id: int, p_target_id: int) -> void:
	var result: Dictionary = GameState.start_region_expedition(p_origin_id, p_target_id, 5)
	_show_toast(str(result.get("message", "")), bool(result.get("success", false)))
	_refresh_panels()


func _dispatch_globe_migration(p_origin_id: int, p_target_id: int) -> void:
	var arrival_food: float = 5.0 * GameState.region_movement_system.FOOD_PER_PERSON_PER_DAY * 3.0
	var result: Dictionary = GameState.start_region_migration(p_origin_id, p_target_id, 5, {"food": arrival_food})
	_show_toast(str(result.get("message", "")), bool(result.get("success", false)))
	_refresh_panels()


func _dispatch_globe_transport(p_origin_id: int, p_target_id: int) -> void:
	var result: Dictionary = GameState.start_region_transport(p_origin_id, p_target_id, 2, {"food": 10.0})
	_show_toast(str(result.get("message", "")), bool(result.get("success", false)))
	_refresh_panels()


func _toggle_globe_operation_pause(p_op_id: String, p_is_paused: bool) -> void:
	var result: Dictionary = GameState.resume_region_operation(p_op_id) if p_is_paused else GameState.pause_region_operation(p_op_id)
	_show_toast(str(result.get("message", "")), bool(result.get("success", false)))
	_refresh_panels()


func _cancel_globe_operation(p_op_id: String) -> void:
	var result: Dictionary = GameState.cancel_region_operation(p_op_id)
	_show_toast(str(result.get("message", "")), bool(result.get("success", false)))
	_refresh_panels()


func _open_quick_build() -> void:
	if GameState.decision_manager == null or GameState.entities == null:
		return
	var zone_id := _inspected_zone_id if _inspected_zone_id >= 0 else GameState.observed_zone_id
	%QuickBuildTitle.text = "在区域 #%02d 建造新设施" % zone_id
	var local_inv: Dictionary = GameState.regional_logistics.get_local_inventory(zone_id)
	%QuickBuildHint.text = "区域地方库存：铁 %.0f · 铜 %.0f · 稀有 %.0f · 食物 %.0f（新建后需分配施工人员）" % [
		float(local_inv.get("iron", 0.0)),
		float(local_inv.get("copper", 0.0)),
		float(local_inv.get("rare_mineral", 0.0)),
		float(local_inv.get("food", 0.0)),
	]
	_clear_children(%QuickBuildList)
	for decision in GameState.decision_manager.get_visible_construction_decisions(GameState.tech_tree):
		var availability: Dictionary = GameState.decision_manager.can_execute(
			decision.id, GameState.entities, GameState.tech_tree,
			GameState.planet_zones, zone_id
		)
		if availability.get("success", false):
			availability = GameState.regional_logistics.can_pay_local_cost(zone_id, decision.resource_cost)
		var card := PanelContainer.new()
		var ok := bool(availability.get("success", false))
		card.add_theme_stylebox_override(
			"panel",
			UIStyleKitScript.make_card_style(
				UIStyleKitScript.COLOR_CYAN if ok else Color(0.24, 0.28, 0.36, 0.65),
				Color(0.07, 0.11, 0.19, 0.94),
				3
			)
		)
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 12)
		card.add_child(row)
		var info := VBoxContainer.new()
		info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		info.add_theme_constant_override("separation", 3)
		row.add_child(info)
		var title := Label.new()
		title.text = "%s  （岗位上限 %d）" % [decision.name, decision.worker_capacity]
		title.add_theme_font_size_override("font_size", 17)
		title.add_theme_color_override("font_color", Color(0.92, 0.96, 1.0) if ok else UIStyleKitScript.COLOR_MUTED)
		info.add_child(title)
		var desc := Label.new()
		desc.text = decision.description
		desc.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		desc.add_theme_font_size_override("font_size", 14)
		desc.add_theme_color_override("font_color", Color(0.70, 0.78, 0.92))
		info.add_child(desc)
		var cost_parts: Array[String] = []
		for resource_name in decision.resource_cost:
			cost_parts.append("%s %.0f" % [
				EntityManagerScript.RESOURCE_DISPLAY_NAMES.get(resource_name, resource_name),
				decision.resource_cost[resource_name],
			])
		var cost_label := Label.new()
		cost_label.text = "消耗：%s" % (" · ".join(cost_parts) if not cost_parts.is_empty() else "仅需施工劳动")
		cost_label.add_theme_font_size_override("font_size", 13)
		cost_label.add_theme_color_override("font_color", UIStyleKitScript.COLOR_AMBER if ok else UIStyleKitScript.COLOR_CORAL)
		info.add_child(cost_label)
		var build_btn := Button.new()
		build_btn.custom_minimum_size = Vector2(108.0, 48.0)
		build_btn.text = "建造" if ok else "材料不足"
		build_btn.disabled = not ok
		build_btn.tooltip_text = str(availability.get("message", "")) if not ok else "开始在当前区域建造"
		if ok:
			UIStyleKitScript.apply_button_accent(build_btn, UIStyleKitScript.COLOR_EMERALD, 0.22)
		build_btn.pressed.connect(_construct_quick_building.bind(decision.id))
		row.add_child(build_btn)
		%QuickBuildList.add_child(card)
	%QuickBuildOverlay.visible = true


func _close_quick_build() -> void:
	%QuickBuildOverlay.visible = false


func _construct_quick_building(p_decision_id: String) -> void:
	var target_id := _inspected_zone_id if _inspected_zone_id >= 0 else GameState.observed_zone_id
	var result: Dictionary = GameState.execute_regional_construction(p_decision_id, target_id)
	_show_toast(str(result.get("message", "")), bool(result.get("success", false)))
	if result.get("success", false):
		var new_id := int(result.get("building_id", -1))
		if new_id >= 0:
			_selected_facility_id = new_id
			%PlanetGlobeView.set_selected_building(new_id)
		_close_quick_build()
	_refresh_panels()


func _refresh_zone_selector_if_needed() -> void:
	var visible_ids: Array[int] = []
	for summary_value in GameState.get_public_zone_summaries():
		var summary: Dictionary = summary_value
		if bool(summary.get("known", false)):
			visible_ids.append(int(summary.get("id", -1)))
	if visible_ids != _selectable_zone_ids:
		_setup_zone_selector()


func _update_alert(p_public_zone: Dictionary) -> void:
	var causes: Array[String] = []
	var temperature := float(p_public_zone.get("temperature", 20.0))
	var radiation := float(p_public_zone.get("radiation", 0.0))
	if temperature < -80.0:
		causes.append("极端低温 %.1f℃" % temperature)
	elif temperature > 60.0:
		causes.append("极端高温 %.1f℃" % temperature)
	if radiation > 5.0:
		causes.append("高辐射 %.2f" % radiation)
	var food_stock: float = GameState.entities.get_resource("food")
	var food_flow: Dictionary = GameState.entities.get_resource_flow_snapshot().get("food", {})
	var food_net: float = float(food_flow.get("net", 0.0))
	if food_stock <= 0.01:
		causes.append("食物耗尽")
	elif food_net < -0.001 and food_stock / -food_net < 5.0:
		causes.append("口粮仅可维持 %.1f 天" % (food_stock / -food_net))
	var power: Dictionary = GameState.entities.get_electricity_balance()
	if (
		float(power.get("consumption", 0.0)) > 0.01
		and float(power.get("generation", 0.0)) + 0.01 < float(power.get("consumption", 0.0))
	):
		causes.append("电力缺口 %.1f kW" % (
			float(power.get("consumption", 0.0)) - float(power.get("generation", 0.0))
		))
	if GameState.entities.social_stability < 0.55:
		causes.append("社会安定度 %.0f%%" % (GameState.entities.social_stability * 100.0))
	_alert_active = not causes.is_empty()
	%AlertOverlay.visible = _alert_active
	%AlertBanner.visible = _alert_active
	%AlertBanner.text = "⚠ " + " · ".join(causes)
	%AlertBanner.tooltip_text = "警报来源：" + "；".join(causes)
	var alert_color := Color(1.0, 0.42, 0.42) if _alert_active else Color(0.82, 0.88, 0.98)
	%RegionInfoLabel.add_theme_color_override("font_color", alert_color)


func _change_observed_zone(p_direction: int) -> void:
	if _selectable_zone_ids.is_empty():
		return
	var current_index := _selectable_zone_ids.find(GameState.observed_zone_id)
	var next_id := _selectable_zone_ids[wrapi(current_index + p_direction, 0, _selectable_zone_ids.size())]
	_selected_facility_id = -1
	_inspected_zone_id = next_id
	GameState.set_observed_zone(next_id)
	%PlanetGlobeView.focus_on_zone(next_id, false)


func _on_observed_zone_selected(p_index: int) -> void:
	var target_id: int = %ObservedZoneOption.get_item_id(p_index)
	_selected_facility_id = -1
	_inspected_zone_id = target_id
	GameState.set_observed_zone(target_id)
	%PlanetGlobeView.focus_on_zone(target_id, false)


func _select_zone_option(p_zone_id: int) -> void:
	for index in range(%ObservedZoneOption.item_count):
		if %ObservedZoneOption.get_item_id(index) == p_zone_id:
			%ObservedZoneOption.select(index)
			return


func _refresh_capital_selection() -> void:
	if not %CapitalOverlay.visible or GameState.settlement_system == null:
		return
	var candidate_ids: Array[int] = []
	for candidate_value in GameState.settlement_system.candidate_views:
		candidate_ids.append(int((candidate_value as Dictionary).get("zone_id", -1)))
	%PlanetGlobeView.set_candidate_zones(candidate_ids)
	if %CapitalCandidateList.get_child_count() == 0:
		for candidate_value in GameState.settlement_system.candidate_views:
			var candidate: Dictionary = candidate_value
			var known: Dictionary = candidate.get("known", {})
			var zone_id := int(candidate.get("zone_id", -1))
			var button := Button.new()
			button.text = "区域 #%02d · %s · %.1f℃ · 光照 %.0f%%" % [
				zone_id, known.get("terrain", "未知"), known.get("temperature", 0.0), float(known.get("light_intensity", 0.0)) * 100.0,
			]
			button.custom_minimum_size = Vector2(0.0, 52.0)
			button.pressed.connect(_select_capital_candidate.bind(zone_id))
			%CapitalCandidateList.add_child(button)
	if _capital_selected_zone_id < 0 and not GameState.settlement_system.candidate_views.is_empty():
		_select_capital_candidate(int(GameState.settlement_system.candidate_views[0].get("zone_id", -1)))


func _select_capital_candidate(p_zone_id: int) -> void:
	var candidate: Dictionary = GameState.settlement_system.get_candidate_view(p_zone_id)
	if candidate.is_empty():
		return
	_capital_selected_zone_id = p_zone_id
	_inspected_zone_id = p_zone_id
	GameState.set_observed_zone(p_zone_id)
	%PlanetGlobeView.set_selected_zone(p_zone_id)
	%PlanetGlobeView.focus_on_zone(p_zone_id, false, 21.0)
	var known: Dictionary = candidate.get("known", {})
	%CapitalDetailLabel.text = "区域 #%02d · %s\n温度 %.1f℃ · 辐射 %.2f · 光照 %.0f%%\n\n有利：%s\n困难：%s\n\n仍未知：%s\n可信度：%.0f%%\n%s" % [
		p_zone_id, known.get("terrain", "未知"), known.get("temperature", 0.0), known.get("radiation", 0.0), float(known.get("light_intensity", 0.0)) * 100.0,
		"；".join(candidate.get("reasons", [])), "；".join(candidate.get("known_difficulties", [])), "、".join(candidate.get("unknown_fields", [])),
		float(candidate.get("confidence", 0.0)) * 100.0, candidate.get("rule_note", ""),
	]


func _on_confirm_capital() -> void:
	var result: Dictionary = GameState.confirm_capital(_capital_selected_zone_id)
	%CapitalMessageLabel.text = result.get("message", "")
	if result.get("success", false):
		%CapitalOverlay.visible = false
		var empty_candidates: Array[int] = []
		%PlanetGlobeView.set_candidate_zones(empty_candidates)
		_inspected_zone_id = _capital_selected_zone_id
		%PlanetGlobeView.focus_on_zone(_capital_selected_zone_id, false, 19.5)
		_setup_zone_selector()
		_show_toast("文明发源地已确立于区域 #%02d；拖拽星球可自由观察，按空格开始时间。" % _capital_selected_zone_id, true)


func _on_record_observation(p_phenomenon_id: String = "celestial_motion") -> void:
	var target_id := _inspected_zone_id if _inspected_zone_id >= 0 else GameState.observed_zone_id
	var result: Dictionary = GameState.record_local_observation(target_id, p_phenomenon_id)
	var message := str(result.get("message", ""))
	if p_phenomenon_id == "celestial_motion":
		%RecordObservationButton.tooltip_text = message
	_show_toast(message, bool(result.get("success", false)))


func _refresh_guidance() -> void:
	_clear_guidance_highlight()
	%GuidancePanel.visible = false
	_active_guidance_task_id = ""
	if GameState.opening_guidance == null or GameState.settlement_system.capital_zone_id < 0:
		return
	var tasks: Array = GameState.opening_guidance.get_active_task_views()
	if tasks.is_empty():
		return
	var task: Dictionary = tasks[0]
	var current_phase: int = GameState.opening_guidance.phase
	if GameState.opening_guidance.mode == GameState.opening_guidance.GuidanceMode.COMPACT:
		if current_phase != _last_guidance_phase:
			_last_guidance_phase = current_phase
			_compact_hint_deadline_msec = Time.get_ticks_msec() + 7000
		if Time.get_ticks_msec() >= _compact_hint_deadline_msec:
			return
	else:
		_last_guidance_phase = current_phase
	_active_guidance_task_id = str(task.get("id", ""))
	%GuidanceLabel.text = ("提示：" if task.get("compact", false) else "开局任务：") + str(task.get("text", ""))
	%SkipGuidanceButton.visible = bool(task.get("skippable", false))
	%SkipGuidanceButton.text = "进入自主发展" if _active_guidance_task_id == "opening:autonomy" else "跳过此步"
	%GuidancePanel.visible = true
	_apply_guidance_highlight(str(task.get("target", "")))


func _on_skip_guidance() -> void:
	if not _active_guidance_task_id.is_empty():
		if _active_guidance_task_id == "opening:autonomy":
			GameState.opening_guidance.handle_domain_event("guidance_closed", {"source_id": "guidance:autonomy"})
		else:
			GameState.opening_guidance.skip_task(_active_guidance_task_id)
		_refresh_guidance()


func _open_guidance_controls() -> void:
	if GameState.opening_guidance == null:
		return
	for index in range(%GuidanceModeOption.item_count):
		if %GuidanceModeOption.get_item_id(index) == GameState.opening_guidance.mode:
			%GuidanceModeOption.select(index)
			break
	var completed_count: int = GameState.opening_guidance.completed_task_ids.size()
	var skipped_count: int = GameState.opening_guidance.skipped_task_ids.size()
	var total_count: int = GameState.opening_guidance.TASKS.size()
	var active_tasks: Array = GameState.opening_guidance.get_active_task_views()
	var current_text := "当前无教学任务"
	if GameState.opening_guidance.group_deferred:
		current_text = "开局任务已暂缓：%s" % GameState.opening_guidance.group_deferred_reason
	elif not active_tasks.is_empty():
		current_text = str(active_tasks[0].get("text", ""))
	%GuidanceControlSummary.text = "已完成 %d / %d · 已跳过 %d\n\n%s\n\n切换模式只改变提示呈现，不执行命令，也不改变世界。" % [completed_count, total_count, skipped_count, current_text]
	%DeferGuidanceGroupButton.text = "恢复开局任务" if GameState.opening_guidance.group_deferred else "暂缓整组引导"
	%DeferGuidanceGroupButton.disabled = (
		GameState.opening_guidance.phase == GameState.opening_guidance.OpeningPhase.COMPLETE
		or (GameState.opening_guidance.mode == GameState.opening_guidance.GuidanceMode.OFF and not GameState.opening_guidance.group_deferred)
	)
	%GuidanceControlOverlay.visible = true


func _close_guidance_controls() -> void:
	%GuidanceControlOverlay.visible = false


func _on_guidance_mode_selected(p_index: int) -> void:
	if GameState.opening_guidance == null:
		return
	var mode: int = %GuidanceModeOption.get_item_id(p_index)
	GameState.opening_guidance.set_mode(mode)
	_last_guidance_phase = -1
	_refresh_guidance()
	_open_guidance_controls()


func _toggle_guidance_group_deferred() -> void:
	if GameState.opening_guidance == null:
		return
	if GameState.opening_guidance.group_deferred:
		GameState.opening_guidance.resume_guidance()
	else:
		GameState.opening_guidance.defer_group("玩家选择稍后继续")
	_last_guidance_phase = -1
	_refresh_guidance()
	_open_guidance_controls()


func _clear_guidance_highlight() -> void:
	for control in [%PauseButton, %TechTreeButton, %ZoneViewButton, %RecordObservationButton, %GuidanceControlButton]:
		control.self_modulate = Color.WHITE


func _apply_guidance_highlight(p_semantic_target: String) -> void:
	var target: Control = null
	if p_semantic_target == "time.controls":
		target = %PauseButton
	elif p_semantic_target in ["population.assignment", "region.construction", "region.food_security", "exploration.plan"]:
		target = %ZoneViewButton
	elif p_semantic_target == "knowledge.teaching_plans":
		target = %TechTreeButton
	elif p_semantic_target == "observation.record":
		target = %RecordObservationButton
	elif p_semantic_target == "guidance.handbook":
		target = %GuidanceControlButton
	if target != null:
		target.self_modulate = Color(1.0, 0.86, 0.42)


func _on_menu_pressed() -> void:
	if not GameState.paused:
		GameState.toggle_pause()
	get_tree().change_scene_to_file("res://scenes/game/game_menu.tscn")


func _open_event_log() -> void:
	var lines: Array[String] = []
	var severity_colors := {
		"critical": "#ff6868",
		"important": "#ffd078",
		"info": "#a8c8ff",
	}
	for event_value in GameState.get_recent_events(100):
		var event: Dictionary = event_value
		var color: String = severity_colors.get(str(event.get("severity", "info")), "#d0d8ef")
		lines.append("[color=%s][b]第 %.1f 天 · %s[/b][/color]\n%s" % [
			color,
			event.get("game_day", 0.0),
			event.get("title", "事件"),
			event.get("detail", ""),
		])
	%EventLogText.text = "\n\n".join(lines) if not lines.is_empty() else "尚无文明事件。"
	%EventLogOverlay.visible = true
	%GameOverOverlay.visible = false


func _close_event_log() -> void:
	%EventLogOverlay.visible = false
	%GameOverOverlay.visible = GameState.game_over


func _return_to_main_menu() -> void:
	get_tree().change_scene_to_file("res://scenes/main_menu/initial_menu.tscn")


func _on_pause_pressed() -> void:
	GameState.toggle_pause()
	%PauseButton.text = "▶ 继续" if GameState.paused else "⏸ 暂停"


func _on_speed_slider_changed(p_index: float) -> void:
	var index := clampi(roundi(p_index), 0, SPEED_OPTIONS.size() - 1)
	_set_speed(SPEED_OPTIONS[index])


func _change_speed(p_direction: int) -> void:
	var current_index := _nearest_speed_index(GameState.time_scale)
	_set_speed(SPEED_OPTIONS[clampi(current_index + p_direction, 0, SPEED_OPTIONS.size() - 1)])


func _set_speed(p_scale: float) -> void:
	GameState.set_time_scale(p_scale)
	_sync_speed_slider()


func _sync_speed_slider() -> void:
	var index := _nearest_speed_index(GameState.time_scale)
	%SpeedSlider.set_value_no_signal(index)
	%SpeedValueLabel.text = "%dx" % int(SPEED_OPTIONS[index])
	%SpeedSlider.tooltip_text = "当前模拟速度：%dx（支持 1x / 2x / 5x / 10x / 20x）" % int(SPEED_OPTIONS[index])


func _nearest_speed_index(p_scale: float) -> int:
	var nearest_index := 0
	var nearest_distance := INF
	for index in range(SPEED_OPTIONS.size()):
		var distance := absf(SPEED_OPTIONS[index] - p_scale)
		if distance < nearest_distance:
			nearest_distance = distance
			nearest_index = index
	return nearest_index


func _on_tech_tree_pressed() -> void:
	get_tree().change_scene_to_file("res://scenes/tech_tree/tech_tree.tscn")


func _on_decision_pressed() -> void:
	get_tree().change_scene_to_file("res://scenes/decision/decision.tscn")


func _on_zone_view_pressed() -> void:
	get_tree().change_scene_to_file("res://scenes/zone_view/zone_view.tscn")


func _on_starmap_pressed() -> void:
	if not GameState.can_access_starmap():
		return
	get_tree().change_scene_to_file("res://scenes/starmap/starmap_view.tscn")


func _setup_developer_tools() -> void:
	_add_developer_section("人口")
	_add_developer_input("population_total", "当前人口", 1.0)
	_add_developer_input("population_stored", "库存人口", 1.0)
	_add_developer_input("population_breeders", "生育人口", 1.0)
	_add_developer_section("资源")
	for resource_id in DEVELOPER_RESOURCE_IDS:
		_add_developer_input("resource_%s" % resource_id, EntityManagerScript.RESOURCE_DISPLAY_NAMES[resource_id], 10.0)
	_add_developer_section("科研点")
	for research_id in DEVELOPER_RESEARCH_IDS:
		_add_developer_input("research_%s" % research_id, TechTreeScript.RESEARCH_NAMES[research_id], 10.0)


func _add_developer_section(p_title: String) -> void:
	var label := Label.new()
	label.text = "— %s —" % p_title
	label.add_theme_color_override("font_color", Color(0.55, 0.72, 1.0))
	label.add_theme_font_size_override("font_size", 20)
	%DeveloperFields.add_child(label)
	var spacer := Control.new()
	spacer.custom_minimum_size = Vector2(0, 32)
	%DeveloperFields.add_child(spacer)


func _add_developer_input(p_id: String, p_label: String, p_step: float) -> void:
	var label := Label.new()
	label.text = p_label
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	%DeveloperFields.add_child(label)
	var input := SpinBox.new()
	input.custom_minimum_size = Vector2(300, 48)
	input.max_value = 1000000000.0
	input.step = p_step
	input.allow_greater = true
	input.update_on_text_changed = true
	%DeveloperFields.add_child(input)
	_developer_inputs[p_id] = input


func _open_developer_tools() -> void:
	if not GameState.developer_mode:
		return
	_sync_developer_inputs()
	%DeveloperOverlay.visible = true


func _close_developer_tools() -> void:
	%DeveloperOverlay.visible = false


func _sync_developer_inputs() -> void:
	if GameState.entities == null or GameState.tech_tree == null:
		return
	_developer_inputs["population_total"].value = GameState.entities.population.total
	_developer_inputs["population_stored"].value = GameState.entities.population.stored_population
	_developer_inputs["population_breeders"].value = GameState.entities.population.breeders
	for resource_id in DEVELOPER_RESOURCE_IDS:
		_developer_inputs["resource_%s" % resource_id].value = GameState.entities.get_resource(resource_id)
	for research_id in DEVELOPER_RESEARCH_IDS:
		_developer_inputs["research_%s" % research_id].value = GameState.tech_tree.research_points[research_id]


func _apply_developer_values() -> void:
	var values := {
		"population": {
			"total": int(_developer_inputs["population_total"].value),
			"stored": int(_developer_inputs["population_stored"].value),
			"breeders": int(_developer_inputs["population_breeders"].value),
		},
		"resources": {},
		"research": {},
	}
	for resource_id in DEVELOPER_RESOURCE_IDS:
		values["resources"][resource_id] = _developer_inputs["resource_%s" % resource_id].value
	for research_id in DEVELOPER_RESEARCH_IDS:
		values["research"][research_id] = _developer_inputs["research_%s" % research_id].value
	GameState.apply_developer_values(values)
	_sync_developer_inputs()


func _fill_developer_resources() -> void:
	GameState.developer_fill_resources()
	_sync_developer_inputs()


func _unlock_all_technologies() -> void:
	GameState.developer_unlock_all_technologies()


# ── 文明进程、事件抉择与危机响应 ─────────────────────────

func _setup_progression_ui() -> void:
	var toolbar: HBoxContainer = $Toolbar
	_objectives_button = Button.new()
	_objectives_button.name = "ObjectivesButton"
	_objectives_button.text = "目标"
	_objectives_button.custom_minimum_size = Vector2(78.0, 48.0)
	_objectives_button.tooltip_text = "查看文明阶段、当前目标与全部里程碑"
	_objectives_button.pressed.connect(_open_objectives)
	toolbar.add_child(_objectives_button)

	_event_button = Button.new()
	_event_button.name = "CivilizationEventButton"
	_event_button.text = "抉择"
	_event_button.custom_minimum_size = Vector2(72.0, 48.0)
	_event_button.tooltip_text = "处理由真实文明状态触发的社会抉择"
	_event_button.pressed.connect(_open_event)
	toolbar.add_child(_event_button)

	_hazard_button = Button.new()
	_hazard_button.name = "HazardResponseButton"
	_hazard_button.text = "危机"
	_hazard_button.custom_minimum_size = Vector2(76.0, 48.0)
	_hazard_button.tooltip_text = "查看区域环境压力、庇护容量并确认响应预案"
	_hazard_button.pressed.connect(_open_hazard)
	toolbar.add_child(_hazard_button)

	_chronicle_button = Button.new()
	_chronicle_button.name = "ChronicleButton"
	_chronicle_button.text = "纪事"
	_chronicle_button.custom_minimum_size = Vector2(72.0, 48.0)
	_chronicle_button.tooltip_text = "查阅三体恒星图志、已破译前代轮回残碑与本轮天象编年"
	_chronicle_button.pressed.connect(_open_chronicle)
	toolbar.add_child(_chronicle_button)

	_objectives_modal = _create_modal("ObjectivesOverlay", Vector2(980.0, 720.0))
	_event_modal = _create_modal("CivilizationEventOverlay", Vector2(900.0, 640.0))
	_hazard_modal = _create_modal("HazardResponseOverlay", Vector2(1000.0, 740.0))
	_chronicle_modal = _create_modal("ChronicleOverlay", Vector2(1020.0, 750.0))
	_victory_modal = _create_modal("GrandVictoryOverlay", Vector2(920.0, 620.0))


func _create_modal(p_name: String, p_size: Vector2) -> Dictionary:
	var backdrop := ColorRect.new()
	backdrop.name = p_name
	backdrop.color = Color(0.0, 0.01, 0.03, 0.72)
	backdrop.mouse_filter = Control.MOUSE_FILTER_STOP
	backdrop.visible = false
	backdrop.z_index = 28
	add_child(backdrop)
	backdrop.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

	var center := CenterContainer.new()
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	backdrop.add_child(center)
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

	var panel := PanelContainer.new()
	panel.name = "Panel"
	panel.custom_minimum_size = p_size
	center.add_child(panel)

	var margin := MarginContainer.new()
	margin.add_theme_constant_override("margin_left", 20)
	margin.add_theme_constant_override("margin_right", 20)
	margin.add_theme_constant_override("margin_top", 16)
	margin.add_theme_constant_override("margin_bottom", 16)
	panel.add_child(margin)

	var root := VBoxContainer.new()
	root.add_theme_constant_override("separation", 12)
	margin.add_child(root)

	var header := HBoxContainer.new()
	root.add_child(header)
	var title := Label.new()
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title.add_theme_font_size_override("font_size", 24)
	title.add_theme_color_override("font_color", UIStyleKitScript.COLOR_CYAN.lightened(0.25))
	header.add_child(title)
	var close_button := Button.new()
	close_button.text = "关闭"
	close_button.custom_minimum_size = Vector2(96.0, 42.0)
	close_button.pressed.connect(func(): backdrop.visible = false)
	header.add_child(close_button)

	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.custom_minimum_size = Vector2(0.0, p_size.y - 136.0)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	root.add_child(scroll)
	var body := VBoxContainer.new()
	body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body.add_theme_constant_override("separation", 10)
	scroll.add_child(body)

	var message := Label.new()
	message.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	message.custom_minimum_size = Vector2(0.0, 36.0)
	message.add_theme_font_size_override("font_size", 16)
	root.add_child(message)

	return {
		"backdrop": backdrop,
		"title": title,
		"body": body,
		"message": message,
	}


func _refresh_progression_buttons(p_management: Dictionary, p_objectives_view: Dictionary) -> void:
	if _objectives_button == null:
		return
	_objectives_button.text = "目标 %d/%d" % [
		int(p_objectives_view.get("completed_count", 0)),
		int(p_objectives_view.get("total_count", 0)),
	]
	var pending: Dictionary = GameState.get_pending_civilization_event()
	var has_pending := not pending.is_empty()
	_event_button.text = "抉择!" if has_pending else "抉择"
	if has_pending:
		UIStyleKitScript.apply_button_accent(_event_button, UIStyleKitScript.COLOR_AMBER, 0.28)
		%DilemmaBannerLabel.text = "📜 待决社会抉择：%s — %s" % [
			str(pending.get("title", "")),
			str(pending.get("description", "")).left(56),
		]
	else:
		UIStyleKitScript.clear_button_accent(_event_button)
	%PendingDilemmaBanner.visible = has_pending and not %CapitalOverlay.visible
	_event_button.tooltip_text = (
		"待决事件：%s" % str(pending.get("title", ""))
		if has_pending
		else "当前没有待决事件；真实社会压力出现时这里会亮起"
	)

	if _chronicle_button != null and GameState.ruin_archaeology != null:
		var exc_cnt: int = int(GameState.ruin_archaeology.get_excavated_count())
		_chronicle_button.text = ("纪事 %d" % exc_cnt) if exc_cnt > 0 else "纪事"
		if exc_cnt > 0:
			UIStyleKitScript.apply_button_accent(_chronicle_button, UIStyleKitScript.COLOR_EMERALD, 0.18)

	var hazard: Dictionary = p_management.get("hazard", {})
	var active: Dictionary = hazard.get("active_hazard", {})
	var assessment: Dictionary = hazard.get("latest_assessment", {})
	var stressed := (
		not active.is_empty()
		or float(assessment.get("trigger_score", 0.0)) > 0.0
	)
	_hazard_button.text = "危机中" if not active.is_empty() else ("预警!" if stressed else "危机")
	if not active.is_empty():
		UIStyleKitScript.apply_button_accent(_hazard_button, UIStyleKitScript.COLOR_CORAL, 0.30)
	elif stressed:
		UIStyleKitScript.apply_button_accent(_hazard_button, UIStyleKitScript.COLOR_AMBER, 0.24)
	else:
		UIStyleKitScript.clear_button_accent(_hazard_button)


func _open_objectives() -> void:
	if _objectives_modal.is_empty():
		return
	var view: Dictionary = GameState.get_objectives_view()
	var body: VBoxContainer = _objectives_modal["body"]
	_clear_children(body)
	_objectives_modal["title"].text = "文明进程 · %s" % str(view.get("era", {}).get("name", "求生纪元"))
	_objectives_modal["message"].text = str(view.get("era", {}).get("note", ""))
	if view.is_empty():
		body.add_child(_body_label("文明尚未建立，暂无阶段目标。", Color(0.8, 0.84, 0.95)))
		_objectives_modal["backdrop"].visible = true
		return
	var current: Dictionary = view.get("current", {})
	body.add_child(UIStyleKitScript.make_section_header("当前阶段目标", UIStyleKitScript.COLOR_AMBER))
	body.add_child(_objective_card(current, true))
	var completed_ids: Array = []
	for value in view.get("all", []):
		var objective: Dictionary = value
		if bool(objective.get("complete", false)):
			completed_ids.append(str(objective.get("id", "")))
	body.add_child(UIStyleKitScript.make_section_header("全部里程碑（已完成 %d / %d）" % [
		completed_ids.size(), int(view.get("total_count", 0)),
	], UIStyleKitScript.COLOR_CYAN))
	for value in view.get("all", []):
		var objective: Dictionary = value
		if bool(objective.get("complete", false)) and str(objective.get("id", "")) == str(current.get("id", "")):
			continue
		body.add_child(_objective_card(objective, false))
	_objectives_modal["backdrop"].visible = true


func _objective_card(p_objective: Dictionary, p_is_current: bool) -> PanelContainer:
	var complete := bool(p_objective.get("complete", false))
	var accent := UIStyleKitScript.COLOR_EMERALD if complete else (UIStyleKitScript.COLOR_AMBER if p_is_current else Color(0.24, 0.36, 0.54, 0.78))
	var card := PanelContainer.new()
	card.custom_minimum_size = Vector2(0.0, 110.0 if p_is_current else 94.0)
	card.add_theme_stylebox_override("panel", UIStyleKitScript.make_card_style(accent, Color(0.065, 0.10, 0.18, 0.92), 4))
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 5)
	card.add_child(box)

	var header := Label.new()
	header.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	header.text = "%s %s%s" % [
		"✓" if complete else ("◆" if p_is_current else "·"),
		str(p_objective.get("title", "")),
		"（当前）" if p_is_current and not complete else "",
	]
	header.add_theme_font_size_override("font_size", 19)
	header.add_theme_color_override(
		"font_color",
		UIStyleKitScript.COLOR_EMERALD if complete else (UIStyleKitScript.COLOR_AMBER if p_is_current else Color(0.84, 0.90, 0.98))
	)
	box.add_child(header)

	var description := Label.new()
	description.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	description.text = str(p_objective.get("description", ""))
	description.add_theme_font_size_override("font_size", 15)
	description.add_theme_color_override("font_color", Color(0.74, 0.81, 0.94))
	box.add_child(description)

	var progress := ProgressBar.new()
	progress.min_value = 0.0
	progress.max_value = 1.0
	progress.value = float(p_objective.get("progress", 0.0))
	progress.show_percentage = true
	progress.custom_minimum_size = Vector2(0.0, 20.0)
	UIStyleKitScript.set_progress_color(progress, accent)
	box.add_child(progress)

	var footer := Label.new()
	footer.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	var completed_day := float(p_objective.get("completed_day", -1.0))
	if complete and completed_day >= 0.0:
		footer.text = "已于第 %.1f 天完成 · %s" % [
			completed_day, str(p_objective.get("target_text", "")),
		]
	else:
		footer.text = "%s · %s\n提示：%s" % [
			str(p_objective.get("target_text", "")),
			str(p_objective.get("detail", "")),
			str(p_objective.get("hint", "")),
		]
	footer.add_theme_font_size_override("font_size", 14)
	footer.add_theme_color_override("font_color", Color(0.66, 0.75, 0.90))
	box.add_child(footer)
	var target_scene := str(p_objective.get("target_scene", ""))
	if p_is_current and not complete and not target_scene.is_empty():
		var go_button := Button.new()
		go_button.name = "ObjectiveGoButton"
		go_button.custom_minimum_size = Vector2(156.0, 40.0)
		go_button.text = (
			"前往知识图 →"
			if target_scene.contains("tech_tree")
			else ("前往 3D 星图领航台 →" if target_scene.contains("starmap") else "前往区域/建筑 →")
		)
		go_button.tooltip_text = "打开与该目标直接相关的操作界面；不会自动执行任何命令。"
		UIStyleKitScript.apply_button_accent(go_button, UIStyleKitScript.COLOR_CYAN, 0.22)
		go_button.pressed.connect(func(): get_tree().change_scene_to_file(target_scene))
		box.add_child(go_button)
	return card


func _open_event() -> void:
	if _event_modal.is_empty():
		return
	_event_modal["message"].text = ""
	_rebuild_event_content()
	_event_modal["backdrop"].visible = true


func _rebuild_event_content() -> void:
	var body: VBoxContainer = _event_modal["body"]
	_clear_children(body)
	var pending: Dictionary = GameState.get_pending_civilization_event()
	if pending.is_empty():
		_event_modal["title"].text = "社会抉择"
		body.add_child(_body_label(
			"当前没有待决事件。\n\n当食物、寒冷、设备磨损、知识传承、科研分歧或电力等真实状态出现压力时，文明会提出需要玩家决定的事项。",
			Color(0.74, 0.80, 0.94)
		))
		return
	_event_modal["title"].text = "社会抉择 · %s" % str(pending.get("title", ""))
	var desc_card := PanelContainer.new()
	desc_card.add_theme_stylebox_override("panel", UIStyleKitScript.make_card_style(UIStyleKitScript.COLOR_AMBER, Color(0.10, 0.09, 0.06, 0.92), 4))
	desc_card.add_child(_body_label(str(pending.get("description", "")), Color(0.92, 0.94, 0.99)))
	body.add_child(desc_card)
	body.add_child(UIStyleKitScript.make_section_header("可选方案（真实成本与后果）", UIStyleKitScript.COLOR_CYAN))
	for value in pending.get("choices", []):
		var choice: Dictionary = value
		var button := Button.new()
		button.custom_minimum_size = Vector2(0.0, 72.0)
		button.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		var unavailable_reason := _event_choice_unavailable_reason(choice)
		button.text = "%s\n效果：%s%s" % [
			str(choice.get("label", "")),
			GameState.civilization_events.describe_effects(choice),
			"（%s）" % unavailable_reason if not unavailable_reason.is_empty() else "",
		]
		button.tooltip_text = (
			unavailable_reason
			if not unavailable_reason.is_empty()
			else str(choice.get("result", ""))
		)
		button.disabled = not unavailable_reason.is_empty()
		if not button.disabled:
			UIStyleKitScript.apply_button_accent(button, UIStyleKitScript.COLOR_CYAN, 0.14)
		button.pressed.connect(_resolve_civilization_event.bind(str(choice.get("id", ""))))
		body.add_child(button)


func _event_choice_unavailable_reason(p_choice: Dictionary) -> String:
	var effects: Dictionary = p_choice.get("effects", {})
	var resources: Dictionary = effects.get("resource", {})
	for resource_id in resources:
		var amount := float(resources[resource_id])
		if amount < 0.0 and GameState.entities.get_resource(str(resource_id)) + 1e-6 < -amount:
			return "资源不足：%s 需要 %.1f，当前 %.1f" % [
				str(resource_id), -amount, GameState.entities.get_resource(str(resource_id)),
			]
	var breeders := int(effects.get("breeders", 0))
	if breeders > 0 and GameState.entities.get_idle_population() < breeders:
		return "闲置人口不足，需要 %d 人" % breeders
	var policy_id := str(effects.get("policy", ""))
	if (
		not policy_id.is_empty()
		and GameState.decision_manager != null
		and policy_id in GameState.decision_manager.active_policies
	):
		return "该政策已在运行"
	return ""


func _resolve_civilization_event(p_choice_id: String) -> void:
	var result: Dictionary = GameState.resolve_civilization_event(p_choice_id)
	if _event_modal.is_empty():
		return
	var ok := bool(result.get("success", false))
	_event_modal["message"].text = str(result.get("message", ""))
	_event_modal["message"].add_theme_color_override(
		"font_color",
		UIStyleKitScript.COLOR_EMERALD if ok else UIStyleKitScript.COLOR_CORAL
	)
	_show_toast(str(result.get("message", "")), ok)
	_rebuild_event_content()
	_refresh_panels()


func _open_hazard() -> void:
	if _hazard_modal.is_empty():
		return
	var plan: Dictionary = {}
	if GameState.environmental_hazard_system != null:
		plan = GameState.environmental_hazard_system.get_response_plan_view(
			GameState.entities, GameState.settlement_system
		)
	_selected_hazard_priority = str(plan.get("priority", "balanced"))
	if _selected_hazard_priority.is_empty():
		_selected_hazard_priority = "balanced"
	_hazard_ui_elapsed = 0.0
	_hazard_modal["message"].text = ""
	_rebuild_hazard_content()
	_hazard_modal["backdrop"].visible = true


func _rebuild_hazard_content() -> void:
	if _hazard_modal.is_empty() or GameState.environmental_hazard_system == null:
		return
	var body: VBoxContainer = _hazard_modal["body"]
	_clear_children(body)
	_hazard_modal["title"].text = "环境危机与响应预案"
	var management: Dictionary = GameState.get_management_snapshot()
	var hazard: Dictionary = management.get("hazard", {})
	var active: Dictionary = hazard.get("active_hazard", {})
	var assessment: Dictionary = hazard.get("latest_assessment", {})
	var exposure: Dictionary = hazard.get("latest_exposure", {})

	body.add_child(UIStyleKitScript.make_section_header("当前态势", UIStyleKitScript.COLOR_CORAL if not active.is_empty() else UIStyleKitScript.COLOR_CYAN))
	if not active.is_empty():
		body.add_child(_body_label(
			"危机进行中：%s\n开始于第 %.1f 天 · 已持续 %.1f 天 · 累计死亡 %d 人 · 损毁设施 %d 座" % [
				str(active.get("hazard_id", "")),
				float(active.get("started_game_day", 0.0)),
				float(active.get("elapsed_days", 0.0)),
				int(active.get("casualties", 0)),
				int(active.get("destroyed_buildings", 0)),
			],
			Color(1.0, 0.62, 0.52)
		))
	elif float(assessment.get("trigger_score", 0.0)) > 0.0:
		body.add_child(_body_label(
			"区域环境压力正在升高：%s。受影响区域 %s，暴露人口 %d 人。\n危机何时开始、持续多久仍取决于真实恒星与区域环境；文明只能根据当前观测做准备。" % [
				str(assessment.get("dominant_cause", "极端环境")),
				", ".join((assessment.get("affected_zone_ids", []) as Array).map(func(zone_id): return "#%d" % int(zone_id))),
				int(assessment.get("exposed_population", 0)),
			],
			Color(1.0, 0.84, 0.45)
		))
	else:
		body.add_child(_body_label(
			"当前没有被人口覆盖的区域越过危机阈值。\n温度低于 -45℃、高于 75℃，或辐射高于 3.0 时，环境压力会开始累积；真实三体混沌可能同时改变多个区域。",
			Color(0.74, 0.80, 0.94)
		))
	if not exposure.is_empty():
		body.add_child(_body_label(
			"最近一次暴露结算：风险人口 %d，死亡 %d。" % [
				int(exposure.get("population_at_risk", 0)), int(exposure.get("total_loss", 0)),
			],
			Color(0.76, 0.82, 0.94)
		))

	body.add_child(UIStyleKitScript.make_section_header("文明预警能力", UIStyleKitScript.COLOR_CYAN))
	var forecast: Dictionary = GameState.hazard_forecast_service.get_public_snapshot()
	var level_names := ["无文明预警", "定性天象预警", "区域风险预测", "伤亡区间预测", "高精度概率预测"]
	var forecast_level := clampi(int(forecast.get("level", 0)), 0, level_names.size() - 1)
	var forecast_lines: Array[String] = [
		"%s · 置信度 %.0f%%" % [level_names[forecast_level], float(forecast.get("confidence", 0.0)) * 100.0],
	]
	if forecast.is_empty():
		forecast_lines.append("文明尚未积累足够的连续观测；规则层倒计时不会转化为灾害真值。")
	elif bool(forecast.get("stale", false)):
		forecast_lines.append("该预测已过期，需要新的观测与校准。")
	elif forecast.has("risk_trend"):
		forecast_lines.append("风险趋势：%s" % ("上升" if str(forecast.get("risk_trend", "")) == "rising" else "不确定"))
	body.add_child(_body_label("\n".join(forecast_lines), Color(0.76, 0.86, 1.0)))

	body.add_child(UIStyleKitScript.make_section_header("响应预案", UIStyleKitScript.COLOR_AMBER))
	body.add_child(_body_label(
		"庇护容量只统计已完工、未损毁、已配员且获得供能的当地设施。预案会在危机开始时锁定；没有足够设施的承诺不会凭空保护人口。",
		Color(0.72, 0.78, 0.92)
	))
	var profiles: Array = GameState.environmental_hazard_system.get_response_profiles()
	for value in profiles:
		var profile: Dictionary = value
		var profile_id := str(profile.get("id", ""))
		var selected := profile_id == _selected_hazard_priority
		var button := Button.new()
		button.custom_minimum_size = Vector2(0.0, 68.0)
		button.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		button.text = "%s%s\n%s" % [
			"◆ " if selected else "· ",
			str(profile.get("name", profile_id)),
			str(profile.get("description", "")),
		]
		if selected:
			UIStyleKitScript.apply_button_accent(button, UIStyleKitScript.COLOR_AMBER, 0.24)
		button.pressed.connect(_select_hazard_priority.bind(profile_id))
		body.add_child(button)

	var preview: Dictionary = GameState.environmental_hazard_system.preview_response_priority(
		_selected_hazard_priority, GameState.entities, GameState.settlement_system
	)
	var allocations: Dictionary = preview.get("allocations", {})
	var total_capacity := 0
	var total_protected := 0
	var allocation_lines: Array[String] = []
	for zone_key in allocations:
		var allocation: Dictionary = allocations[zone_key]
		total_capacity += int(allocation.get("operating_shelter_capacity", 0))
		total_protected += int(allocation.get("planned_protected_people", 0))
		allocation_lines.append("区域 #%d：人口 %d · 运行庇护 %d · 计划保护 %d" % [
			int(allocation.get("zone_id", -1)),
			int(allocation.get("population", 0)),
			int(allocation.get("operating_shelter_capacity", 0)),
			int(allocation.get("planned_protected_people", 0)),
		])
	body.add_child(_body_label(
		"可用运行庇护容量 %d · 当前方案计划保护 %d 人%s" % [
			total_capacity,
			total_protected,
			"\n" + "\n".join(allocation_lines) if not allocation_lines.is_empty() else "\n当前没有有人区域。",
		],
		Color(0.8, 0.86, 0.98)
	))

	var commit_button := Button.new()
	commit_button.custom_minimum_size = Vector2(0.0, 52.0)
	commit_button.text = "危机进行中，预案已锁定" if not active.is_empty() else "确认并承诺该响应预案"
	commit_button.disabled = not active.is_empty() or total_capacity <= 0
	commit_button.tooltip_text = (
		"没有已完工、配员且供能的庇护设施" if total_capacity <= 0 else "确认后，危机开始前都可以重新选择"
	)
	if not commit_button.disabled:
		UIStyleKitScript.apply_button_accent(commit_button, UIStyleKitScript.COLOR_EMERALD, 0.24)
	commit_button.pressed.connect(_commit_hazard_priority)
	body.add_child(commit_button)

	var report: Dictionary = hazard.get("latest_completed_report", {})
	body.add_child(UIStyleKitScript.make_section_header("最近一次危机报告", UIStyleKitScript.COLOR_MUTED))
	if report.is_empty():
		body.add_child(_body_label("尚未经历环境危机。", Color(0.72, 0.78, 0.92)))
	else:
		var loss_vector: Dictionary = report.get("knowledge_loss_vector", {})
		body.add_child(_body_label(
			"第 %.1f 天结束 · 死亡 %d 人 · 损毁设施 %d 座 · 知识冲击：活态 %.0f%% / 记录 %.0f%% / 实践 %.0f%%\n预案：%s" % [
				float(report.get("resolved_game_day", 0.0)),
				int(report.get("casualties", 0)),
				int(report.get("destroyed_buildings", 0)),
				float(loss_vector.get("living_loss", 0.0)) * 100.0,
				float(loss_vector.get("record_loss", 0.0)) * 100.0,
				float(loss_vector.get("practice_loss", 0.0)) * 100.0,
				str(report.get("response_priority_name", "未确认预案")),
			],
			Color(0.86, 0.8, 0.72)
		))


func _select_hazard_priority(p_priority: String) -> void:
	_selected_hazard_priority = p_priority
	_rebuild_hazard_content()


func _commit_hazard_priority() -> void:
	var result: Dictionary = GameState.commit_hazard_response(_selected_hazard_priority)
	var ok := bool(result.get("success", false))
	_hazard_modal["message"].text = str(result.get("message", ""))
	_hazard_modal["message"].add_theme_color_override(
		"font_color",
		UIStyleKitScript.COLOR_EMERALD if ok else UIStyleKitScript.COLOR_CORAL
	)
	_show_toast(str(result.get("message", "")), ok)
	_rebuild_hazard_content()
	_refresh_panels()


func _body_label(p_text: String, p_color: Color = Color(0.82, 0.87, 0.97)) -> Label:
	var label := Label.new()
	label.text = p_text
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.add_theme_font_size_override("font_size", 16)
	label.add_theme_color_override("font_color", p_color)
	return label


func _clear_children(p_node: Node) -> void:
	for child in p_node.get_children():
		p_node.remove_child(child)
		child.queue_free()


func _refresh_observation_button_labels() -> void:
	if GameState.knowledge_system == null or GameState.discovery_system == null:
		return
	var sky_cnt := int(GameState.discovery_system.observation_metrics.get("celestial_motion", 0))
	var eco_cnt := int(GameState.discovery_system.observation_metrics.get("plant_growth", 0))
	var heat_cnt := int(GameState.discovery_system.observation_metrics.get("material_heating", 0))
	var sky_st: int = GameState.knowledge_system.get_node_state("celestial_motion")
	if sky_st < KnowledgeSystemScript.KnowledgeState.RESEARCHABLE:
		%RecordObservationButton.text = "🔭 记录当地观星（天象线索 %d/3）" % mini(3, sky_cnt)
	else:
		%RecordObservationButton.text = "🔭 记录当地天空观察"
	%EcologyObservationButton.text = ("🌿 生态观察 (%d)" % eco_cnt) if eco_cnt > 0 else "🌿 生态观察"
	%HeatTrialButton.text = ("🔥 材料热试 (%d)" % heat_cnt) if heat_cnt > 0 else "🔥 材料热试"


func _on_compass_action_pressed() -> void:
	if _current_compass_action.is_empty():
		return
	if _current_compass_action == "focus_capital":
		if _capital_selected_zone_id >= 0:
			%PlanetGlobeView.focus_on_zone(_capital_selected_zone_id, false, 20.5)
	elif _current_compass_action == "open_zone_build":
		if GameState.settlement_system != null and GameState.settlement_system.capital_zone_id >= 0:
			_inspected_zone_id = int(GameState.settlement_system.capital_zone_id)
			GameState.set_observed_zone(_inspected_zone_id)
		_open_quick_build()
	elif _current_compass_action == "auto_assign_capital":
		var cap_id: int = int(GameState.settlement_system.capital_zone_id) if GameState.settlement_system != null else GameState.observed_zone_id
		var res: Dictionary = GameState.auto_assign_zone_workers(cap_id)
		_show_toast(str(res.get("message", "")), bool(res.get("success", false)))
		_refresh_panels()
	elif _current_compass_action == "unpause":
		if GameState.paused:
			GameState.toggle_pause()
			_refresh_panels()
	elif _current_compass_action == "observe_sky":
		var obs_zone: int = int(GameState.settlement_system.capital_zone_id) if (GameState.settlement_system != null and GameState.settlement_system.capital_zone_id >= 0) else GameState.observed_zone_id
		var res2: Dictionary = GameState.record_local_observation(obs_zone, "celestial_motion")
		_show_toast(str(res2.get("message", "")), bool(res2.get("success", false)))
		_refresh_panels()
	elif _current_compass_action == "open_tech_tree":
		_on_tech_tree_pressed()
	elif _current_compass_action.begins_with("excavate_ruin:"):
		var zid := int(_current_compass_action.split(":")[1])
		_inspected_zone_id = zid
		%PlanetGlobeView.focus_on_zone(zid, false, 18.5)
		var res3: Dictionary = GameState.excavate_zone_ruin(zid)
		_show_toast(str(res3.get("message", "")), bool(res3.get("success", false)))
		_refresh_panels()
	elif _current_compass_action.begins_with("open_zone_expedition:"):
		var target_zid := int(_current_compass_action.split(":")[1])
		_inspected_zone_id = target_zid
		%PlanetGlobeView.set_selected_zone(target_zid)
		%PlanetGlobeView.focus_on_zone(target_zid, false, 19.5)
		_show_toast("已聚焦远古遗迹所在区块 #%02d，可在右侧「球面行动」直接派出 5 人勘探队！" % target_zid, true)
		_refresh_panels()
	elif _current_compass_action == "launch_satellite":
		var res4: Dictionary = GameState.launch_orbital_satellite()
		_show_toast(str(res4.get("message", "")), bool(res4.get("success", false)))
		_refresh_panels()
	elif _current_compass_action == "open_starmap":
		_on_starmap_pressed()
	elif _current_compass_action == "open_objectives":
		_open_objectives()


func _refresh_ruin_study_card(p_zone_id: int) -> void:
	var ruin: Dictionary = GameState.get_zone_ruin_view(p_zone_id)
	if ruin.is_empty():
		%RuinStudyCard.visible = false
		_last_ruin_card_signature = ""
		return
	%RuinStudyCard.visible = true
	var stage := str(ruin.get("stage", "rumor"))
	var sig := "%d|%s|%s" % [p_zone_id, stage, str(ruin.get("can_excavate", false))]
	if sig == _last_ruin_card_signature:
		return
	_last_ruin_card_signature = sig
	_clear_children(%RuinStudyVBox)

	var accent := UIStyleKitScript.COLOR_CYAN
	if stage == "located":
		accent = UIStyleKitScript.COLOR_AMBER
	elif stage == "excavated":
		accent = UIStyleKitScript.COLOR_EMERALD
	%RuinStudyCard.add_theme_stylebox_override("panel", UIStyleKitScript.make_card_style(accent, Color(0.08, 0.085, 0.14, 0.94), 3))

	var header := Label.new()
	header.text = "🏛 %s" % str(ruin.get("name", "前代轮回遗迹"))
	header.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	header.add_theme_font_size_override("font_size", 15)
	header.add_theme_color_override("font_color", accent.lightened(0.25))
	%RuinStudyVBox.add_child(header)

	var desc := Label.new()
	desc.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	desc.add_theme_font_size_override("font_size", 13)
	desc.add_theme_color_override("font_color", Color(0.78, 0.85, 0.96))
	if stage == "rumor":
		desc.text = str(ruin.get("hint", ""))
		%RuinStudyVBox.add_child(desc)
	elif stage == "located":
		desc.text = "断代：%s\n需求能力：%s  ·  消耗：%.0f 食物" % [
			str(ruin.get("era_hint", "")),
			str(ruin.get("required_capability_name", "")),
			float(ruin.get("food_cost", 20.0)),
		]
		%RuinStudyVBox.add_child(desc)
		var btn := Button.new()
		btn.name = "ExcavateRuinHudBtn"
		btn.custom_minimum_size = Vector2(0.0, 36.0)
		var can_exc := bool(ruin.get("can_excavate", false))
		btn.text = "🏛 组织考古发掘与破译" if can_exc else ("🔒 需掌握：%s" % str(ruin.get("required_capability_name", "")))
		btn.disabled = not can_exc
		if can_exc:
			UIStyleKitScript.apply_button_accent(btn, UIStyleKitScript.COLOR_AMBER, 0.24)
		btn.pressed.connect(_on_excavate_hud_ruin.bind(p_zone_id))
		%RuinStudyVBox.add_child(btn)
	else:
		desc.text = "%s\n%s" % [str(ruin.get("chronicle_title", "")), str(ruin.get("chronicle_text", "")).left(86) + "……"]
		%RuinStudyVBox.add_child(desc)
		var read_btn := Button.new()
		read_btn.custom_minimum_size = Vector2(0.0, 32.0)
		read_btn.text = "📖 在「纪事」中阅读完整碑文"
		read_btn.pressed.connect(_open_chronicle)
		%RuinStudyVBox.add_child(read_btn)


func _on_excavate_hud_ruin(p_zone_id: int) -> void:
	var res: Dictionary = GameState.excavate_zone_ruin(p_zone_id)
	_show_toast(str(res.get("message", "")), bool(res.get("success", false)))
	_last_ruin_card_signature = ""
	_refresh_panels()


func _refresh_astrodynamics_quick_card(p_state: Dictionary) -> void:
	if not GameState.is_feature_revealed("astrodynamics"):
		%AstrodynamicsQuickCard.visible = false
		_last_astro_card_signature = ""
		return
	%AstrodynamicsQuickCard.visible = true
	var astro: Dictionary = p_state.get("astrodynamics", {})
	var sig := "%d|%d|%s|%s|%.1f" % [
		int(astro.get("online_satellites", 0)),
		int(astro.get("built_engines", 0)),
		str(astro.get("orbital_mode", "off")),
		str(astro.get("spin_mode", "natural")),
		snappedf(float(astro.get("rotation_speed_deg", 15.0)), 0.2),
	]
	if sig == _last_astro_card_signature:
		return
	_last_astro_card_signature = sig
	_clear_children(%AstrodynamicsQuickVBox)

	var hdr := Label.new()
	hdr.text = "🚀 移山驭星快控"
	hdr.add_theme_font_size_override("font_size", 15)
	hdr.add_theme_color_override("font_color", UIStyleKitScript.COLOR_CYAN.lightened(0.22))
	%AstrodynamicsQuickVBox.add_child(hdr)

	var info := Label.new()
	info.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	info.add_theme_font_size_override("font_size", 13)
	info.add_theme_color_override("font_color", Color(0.80, 0.88, 0.98))
	info.text = "在轨卫星：%d/%d 颗（覆盖 %.0f%%）\n行星发动机：%d 座 · 推进：%s\n行星自转：%.1f°/天（%s）" % [
		int(astro.get("online_satellites", 0)),
		int(astro.get("max_satellites", 12)),
		float(astro.get("spatial_coverage", 0.0)) * 100.0,
		int(astro.get("built_engines", 0)),
		str(astro.get("orbital_mode_short", "待机")),
		float(astro.get("rotation_speed_deg", 15.0)),
		str(astro.get("spin_mode_short", "保持当前")),
	]
	%AstrodynamicsQuickVBox.add_child(info)

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 6)
	var sat_btn := Button.new()
	sat_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sat_btn.custom_minimum_size = Vector2(0.0, 34.0)
	sat_btn.text = "🛰 发射卫星"
	var can_sat: Dictionary = GameState.astrodynamics.can_launch_satellite(
		GameState.entities, GameState.satellite_network, GameState.knowledge_system, GameState.tech_tree, GameState.developer_mode
	) if GameState.astrodynamics != null else {"success": false}
	sat_btn.disabled = not bool(can_sat.get("success", false))
	sat_btn.tooltip_text = str(can_sat.get("message", ""))
	if not sat_btn.disabled:
		UIStyleKitScript.apply_button_accent(sat_btn, UIStyleKitScript.COLOR_CYAN, 0.20)
	sat_btn.pressed.connect(func():
		var r: Dictionary = GameState.launch_orbital_satellite()
		_show_toast(str(r.get("message", "")), bool(r.get("success", false)))
		_refresh_panels()
	)
	row.add_child(sat_btn)

	var deck_btn := Button.new()
	deck_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	deck_btn.custom_minimum_size = Vector2(0.0, 34.0)
	deck_btn.text = "🌌 星图领航台"
	deck_btn.disabled = not GameState.can_access_starmap()
	if not deck_btn.disabled:
		UIStyleKitScript.apply_button_accent(deck_btn, UIStyleKitScript.COLOR_AMBER, 0.22)
	deck_btn.pressed.connect(_on_starmap_pressed)
	row.add_child(deck_btn)
	%AstrodynamicsQuickVBox.add_child(row)


func _open_chronicle() -> void:
	if _chronicle_modal.is_empty():
		return
	var archive: Dictionary = GameState.get_chronicle_archive()
	var body: VBoxContainer = _chronicle_modal["body"]
	_clear_children(body)
	_chronicle_modal["title"].text = "三体文明纪事典藏 · 第 %d 号轮回（%s）" % [
		int(archive.get("civilization_cycle", 189)),
		str(archive.get("universe_name", "")),
	]
	var cur_phen: Dictionary = archive.get("current_phenomenon", {})
	_chronicle_modal["message"].text = "当前纪元：%s  |  当前天象：%s" % [
		str(archive.get("era", {}).get("name", "求生纪元")),
		str(cur_phen.get("name", "恒纪元 · 单日巡天")),
	]

	var victory: Dictionary = archive.get("victory", {})
	if bool(victory.get("achieved", false)):
		var vcard := PanelContainer.new()
		vcard.add_theme_stylebox_override("panel", UIStyleKitScript.make_card_style(UIStyleKitScript.COLOR_AMBER, Color(0.14, 0.11, 0.04, 0.95), 4))
		vcard.add_child(_body_label("🏆 %s\n%s" % [str(victory.get("title", "")), str(victory.get("epilogue", ""))], Color(1.0, 0.92, 0.56)))
		body.add_child(vcard)

	body.add_child(UIStyleKitScript.make_section_header("✦ 三体恒星图志", UIStyleKitScript.COLOR_CYAN))
	for s_val in archive.get("star_profiles", []):
		var sp: Dictionary = s_val
		var scard := PanelContainer.new()
		scard.add_theme_stylebox_override("panel", UIStyleKitScript.make_card_style(Color(0.30, 0.55, 0.85, 0.8), Color(0.06, 0.095, 0.17, 0.92), 3))
		scard.add_child(_body_label("【%s · %s】\n%s" % [
			str(sp.get("name", "")), str(sp.get("title", "")), str(sp.get("lore", "")),
		], Color(0.86, 0.92, 1.0)))
		body.add_child(scard)

	var tablets: Array = archive.get("deciphered_tablets", [])
	body.add_child(UIStyleKitScript.make_section_header("🏛 前代轮回残碑录（已破译 %d / %d 处）" % [
		int(archive.get("excavated_count", 0)),
		int(archive.get("total_ruins", 6)),
	], UIStyleKitScript.COLOR_AMBER))
	if tablets.is_empty():
		body.add_child(_body_label("尚未破译前代三体文明遗迹。向首都周边区块派出勘探队，即可在 3D 星球表面发现并考古发掘前代残碑！", Color(0.74, 0.82, 0.94)))
	else:
		for t_val in tablets:
			var tab: Dictionary = t_val
			var tcard := PanelContainer.new()
			tcard.add_theme_stylebox_override("panel", UIStyleKitScript.make_card_style(UIStyleKitScript.COLOR_AMBER, Color(0.09, 0.085, 0.14, 0.94), 3))
			tcard.add_child(_body_label("%s（区域 #%02d · 第 %.1f 天破译）\n%s\n回收物资：%s" % [
				str(tab.get("title", "")),
				int(tab.get("zone_id", 0)),
				float(tab.get("game_day", 0.0)),
				str(tab.get("text", "")),
				str(tab.get("salvage_summary", "")),
			], Color(0.95, 0.92, 0.84)))
			body.add_child(tcard)

	var phen_hist: Array = archive.get("phenomenon_history", [])
	body.add_child(UIStyleKitScript.make_section_header("☀ 本轮文明天象编年", UIStyleKitScript.COLOR_CYAN))
	if phen_hist.is_empty():
		body.add_child(_body_label("第 0.0 天至今保持温和的「恒纪元 · 单日巡天」。", Color(0.76, 0.84, 0.96)))
	else:
		var lines: Array[String] = []
		for idx in range(phen_hist.size() - 1, -1, -1):
			var ph: Dictionary = phen_hist[idx]
			lines.append("· 第 %.1f 天：%s（辐射通量比 %.2fx）" % [
				float(ph.get("game_day", 0.0)),
				str(ph.get("name", "")),
				float(ph.get("flux_ratio", 1.0)),
			])
		body.add_child(_body_label("\n".join(lines), Color(0.80, 0.88, 0.98)))

	_chronicle_modal["backdrop"].visible = true


func _check_victory_overlay(p_astro: Dictionary) -> void:
	if _victory_modal.is_empty():
		return
	var victory: Dictionary = p_astro.get("victory", {})
	if not bool(victory.get("achieved", false)) or bool(victory.get("continue_sandbox", false)):
		_victory_modal["backdrop"].visible = false
		return
	if _victory_modal["backdrop"].visible:
		return
	var body: VBoxContainer = _victory_modal["body"]
	_clear_children(body)
	_victory_modal["title"].text = "🏆 " + str(victory.get("title", "文明终极丰碑达成"))
	_victory_modal["message"].text = "你们成功跨越了三体乱纪元的宿命！可继续留在无尽驭星沙盒中自由经营与航行。"

	var card := PanelContainer.new()
	card.add_theme_stylebox_override("panel", UIStyleKitScript.make_card_style(UIStyleKitScript.COLOR_AMBER, Color(0.12, 0.10, 0.04, 0.95), 4))
	card.add_child(_body_label(str(victory.get("epilogue", "")), Color(1.0, 0.94, 0.72)))
	body.add_child(card)

	var ctx: Dictionary = GameState.get_civilization_context()
	body.add_child(_body_label(
		"文明纪元统计：\n· 达成时间：第 %.1f 天\n· 存续总人口：%d 人\n· 已掌握/工程化知识：%d 项\n· 已破译前代轮回残碑：%d 处\n· 累积行星变轨 Δv：%.2f" % [
			float(victory.get("day", GameState.game_time)),
			int(ctx.get("population", 0)),
			int(ctx.get("knowledge_advanced", 0)),
			int(ctx.get("ruins_excavated", 0)),
			float(p_astro.get("accumulated_delta_v", 0.0)),
		],
		Color(0.84, 0.92, 1.0)
	))

	var btn_row := HBoxContainer.new()
	btn_row.add_theme_constant_override("separation", 12)
	var cont_btn := Button.new()
	cont_btn.name = "ContinueEndlessSandboxBtn"
	cont_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	cont_btn.custom_minimum_size = Vector2(0.0, 52.0)
	cont_btn.text = "🌌 继续无尽驭星沙盒"
	UIStyleKitScript.apply_button_accent(cont_btn, UIStyleKitScript.COLOR_EMERALD, 0.28)
	cont_btn.pressed.connect(func():
		GameState.acknowledge_victory_continue()
		_victory_modal["backdrop"].visible = false
	)
	btn_row.add_child(cont_btn)

	var arch_btn := Button.new()
	arch_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	arch_btn.custom_minimum_size = Vector2(0.0, 52.0)
	arch_btn.text = "📖 打开文明纪事典藏"
	UIStyleKitScript.apply_button_accent(arch_btn, UIStyleKitScript.COLOR_CYAN, 0.22)
	arch_btn.pressed.connect(func():
		GameState.acknowledge_victory_continue()
		_victory_modal["backdrop"].visible = false
		_open_chronicle()
	)
	btn_row.add_child(arch_btn)
	body.add_child(btn_row)
	_victory_modal["backdrop"].visible = true
