extends Node
## 游戏状态 — 持有并协调所有模拟子系统

signal state_updated()
signal research_completed(tech_id: String, tech_name: String)
signal developer_mode_changed(enabled: bool)
signal scenario_phase_changed(new_phase: String, transition_day: float)

const SETTINGS_PATH := "res://settings.json"
const SAVE_SCHEMA_VERSION := 12
const REAL_SECONDS_PER_GAME_DAY := 10.0
const FIXED_SIMULATION_STEP_DAYS := 0.02
const MAX_SIMULATION_SUBSTEPS := 512
const DIFFICULTY_CONFIG_PATH := "res://resources/configs/scenario_difficulties.tres"

# Preload all simulation scripts — their return values are GDScript resources used for .new()
const ThreeBodySimScript = preload("res://scripts/simulation/three_body.gd")
const EntityManagerScript = preload("res://scripts/simulation/entity_manager.gd")
const TechTreeScript = preload("res://scripts/simulation/tech_tree.gd")
const DecisionManagerScript = preload("res://scripts/simulation/decision_manager.gd")
const PlanetZoneManagerScript = preload("res://scripts/simulation/planet_zones.gd")
const ScenarioManagerScript = preload("res://scripts/simulation/scenario_manager.gd")
const ObservationNetworkScript = preload("res://scripts/simulation/observation_network.gd")
const SatelliteNetworkScript = preload("res://scripts/simulation/satellite_network.gd")
const HazardForecastServiceScript = preload("res://scripts/simulation/hazard_forecast_service.gd")
const KnowledgeSystemScript = preload("res://scripts/simulation/knowledge_system.gd")
const DiscoverySystemScript = preload("res://scripts/simulation/discovery_system.gd")
const ResearchProjectSystemScript = preload("res://scripts/simulation/research_project_system.gd")
const EngineeringProjectSystemScript = preload("res://scripts/simulation/engineering_project_system.gd")
const KnowledgePolicySystemScript = preload("res://scripts/simulation/knowledge_policy_system.gd")
const EducationSystemScript = preload("res://scripts/simulation/education_system.gd")
const PreservationAllocatorScript = preload("res://scripts/simulation/preservation_allocator.gd")
const KnowledgeInheritanceScript = preload("res://scripts/simulation/knowledge_inheritance.gd")
const EnvironmentalHazardSystemScript = preload("res://scripts/simulation/environmental_hazard_system.gd")
const SettlementSystemScript = preload("res://scripts/simulation/settlement_system.gd")
const RegionalLogisticsSystemScript = preload("res://scripts/simulation/regional_logistics_system.gd")
const RegionMovementSystemScript = preload("res://scripts/simulation/region_movement_system.gd")
const ExplorationSystemScript = preload("res://scripts/simulation/exploration_system.gd")
const OpeningGuidanceControllerScript = preload("res://scripts/guidance/opening_guidance_controller.gd")
const CivilizationObjectivesScript = preload("res://scripts/simulation/civilization_objectives.gd")
const CivilizationEventSystemScript = preload("res://scripts/simulation/civilization_event_system.gd")
const CelestialPhenomenonSystemScript = preload("res://scripts/simulation/celestial_phenomenon_system.gd")
const RuinArchaeologySystemScript = preload("res://scripts/simulation/ruin_archaeology_system.gd")
const AstrodynamicsSystemScript = preload("res://scripts/simulation/astrodynamics_system.gd")

# ── 子系统引用 ──
var environment       ## ThreeBodySimulation
var entities          ## EntityManager
var tech_tree         ## TechTree
var decision_manager  ## DecisionManager
var planet_zones      ## PlanetZoneManager
var scenario_manager  ## ScenarioManager
var observation_network  ## ObservationNetwork
var satellite_network  ## SatelliteNetwork
var hazard_forecast_service  ## HazardForecastService
var knowledge_system  ## KnowledgeSystem
var discovery_system  ## DiscoverySystem
var research_project_system  ## ResearchProjectSystem
var engineering_project_system  ## EngineeringProjectSystem
var knowledge_policy_system  ## KnowledgePolicySystem
var education_system  ## EducationSystem
var preservation_allocator  ## PreservationAllocator
var knowledge_inheritance  ## KnowledgeInheritance
var environmental_hazard_system  ## EnvironmentalHazardSystem
var settlement_system  ## SettlementSystem
var regional_logistics  ## RegionalLogisticsSystem
var region_movement_system  ## RegionMovementSystem
var exploration_system  ## ExplorationSystem
var opening_guidance  ## OpeningGuidanceController
var civilization_objectives  ## CivilizationObjectives
var civilization_events  ## CivilizationEventSystem
var celestial_phenomena  ## CelestialPhenomenonSystem
var ruin_archaeology     ## RuinArchaeologySystem
var astrodynamics        ## AstrodynamicsSystem

# ── 游戏状态 ────────────────────────────────────────
var game_time: float = 0.0
var time_scale: float = 1.0
var paused: bool = false
var game_over: bool = false
var game_over_reason: String = ""
var game_started: bool = false
var universe_name: String = "未命名宇宙"
var observed_zone_id: int = 0
var last_autosave_day: int = -1
var developer_mode: bool = false
var settings_return_scene: String = "res://scenes/main_menu/initial_menu.tscn"
var _simulation_accumulator: float = 0.0
var _runtime_settings: Dictionary = {}
var event_log: Array = []
var _next_event_id: int = 1
var _last_forecast_event_id: String = ""
var _progression_accumulator: float = 0.0

# ── 配置 ────────────────────────────────────────────
var config: Dictionary = {}
var _env_config: Dictionary = {}
var _research_config: Dictionary = {}
var _storage_damage_config: Dictionary = {}
var _time_scale_min: float = 0.1
var _time_scale_max: float = 20.0

# ── UI 显示数据 ─────────────────────────────────────
var research_output_rate: Dictionary = {
	"basic": 0.0,
	"applied": 0.0,
	"theoretical": 0.0,
}
var current_screen: String = ""


func _ready() -> void:
	EventBus.screen_changed.connect(_on_screen_changed)
	_load_runtime_settings()
	_apply_runtime_settings()


func _process(p_delta: float) -> void:
	# GameState is an Autoload, so the simulation keeps advancing while the
	# player browses the technology, policy, zone, and starmap scenes.
	update(min(p_delta, 0.1))


func new_game(p_universe_name: String, p_config: Dictionary = {}, p_scenario_snapshot: Dictionary = {}, p_opening_options: Dictionary = {}) -> bool:
	var resolved_scenario := p_scenario_snapshot.duplicate(true)
	if resolved_scenario.is_empty():
		resolved_scenario = _load_default_scenario_snapshot()
	if resolved_scenario.is_empty():
		return false
	var seed: int
	if resolved_scenario.has("scenario_seed"):
		seed = int(str(resolved_scenario["scenario_seed"]))
	else:
		seed = hash("%s:%d" % [p_universe_name, Time.get_ticks_usec()])

	reset()
	universe_name = p_universe_name
	if p_config.is_empty():
		p_config = _default_config()
	config = p_config
	_env_config = config.get("environment", {})
	_research_config = config.get("research", {})
	_storage_damage_config = config.get("storage_damage", {})
	var sim_config: Dictionary = config.get("simulation", {})
	_time_scale_min = sim_config.get("time_scale_min", 0.1)
	_time_scale_max = sim_config.get("time_scale_max", 20.0)

	environment = ThreeBodySimScript.new()
	scenario_manager = ScenarioManagerScript.new()
	if not scenario_manager.create_scenario(resolved_scenario, seed, environment):
		reset()
		return false
	entities = EntityManagerScript.new(config)
	tech_tree = TechTreeScript.new(config)
	decision_manager = DecisionManagerScript.new(config)
	planet_zones = PlanetZoneManagerScript.new(_env_config)
	observation_network = ObservationNetworkScript.new()
	satellite_network = SatelliteNetworkScript.new()
	hazard_forecast_service = HazardForecastServiceScript.new()
	if not _initialize_knowledge_systems():
		reset()
		return false
	environmental_hazard_system = EnvironmentalHazardSystemScript.new()
	celestial_phenomena = CelestialPhenomenonSystemScript.new()
	ruin_archaeology = RuinArchaeologySystemScript.new()
	astrodynamics = AstrodynamicsSystemScript.new()

	game_started = true
	game_over = false
	game_over_reason = ""
	game_time = 0.0
	time_scale = clampf(float(_runtime_settings.get("time_scale", 1.0)), _time_scale_min, _time_scale_max)
	environment.time_scale = 1.0
	_connect_scenario_signals()
	_connect_tech_tree_signals()
	_init_zone_temperatures()
	if not _initialize_regional_systems_new(p_opening_options):
		reset()
		return false
	celestial_phenomena.calibrate_reference(environment.get_stars_data(), environment.get_planet_position())
	ruin_archaeology.initialize_ruins(seed, planet_zones, settlement_system.candidate_views)
	astrodynamics.update_step(0.0, 0.0, environment, scenario_manager, planet_zones, entities, knowledge_system, tech_tree)
	_update_observation_systems(0.0, 0.0)
	_add_event("system", "宇宙已建立", "文明尚未选择发源地，时间保持在第0天。", "info")
	EventBus.game_started.emit(universe_name)
	return true


func reset() -> void:
	time_scale = 1.0
	paused = false
	game_over = false
	game_over_reason = ""
	game_started = false
	game_time = 0.0
	observed_zone_id = 0
	last_autosave_day = -1
	_simulation_accumulator = 0.0
	environment = null
	entities = null
	tech_tree = null
	decision_manager = null
	planet_zones = null
	scenario_manager = null
	observation_network = null
	satellite_network = null
	hazard_forecast_service = null
	knowledge_system = null
	discovery_system = null
	research_project_system = null
	engineering_project_system = null
	knowledge_policy_system = null
	education_system = null
	preservation_allocator = null
	knowledge_inheritance = null
	environmental_hazard_system = null
	settlement_system = null
	regional_logistics = null
	region_movement_system = null
	exploration_system = null
	opening_guidance = null
	civilization_objectives = null
	civilization_events = null
	celestial_phenomena = null
	ruin_archaeology = null
	astrodynamics = null
	_progression_accumulator = 0.0
	research_output_rate = {"basic": 0.0, "applied": 0.0, "theoretical": 0.0}
	event_log.clear()
	_next_event_id = 1
	_last_forecast_event_id = ""


func toggle_pause() -> void:
	if settlement_system != null and settlement_system.capital_zone_id < 0:
		paused = true
		EventBus.game_paused.emit(paused)
		state_updated.emit()
		return
	paused = not paused
	if opening_guidance != null:
		opening_guidance.handle_domain_event("time_control_used", {"source_id": "time-control:first"})
	EventBus.game_paused.emit(paused)
	state_updated.emit()


func set_time_scale(p_scale: float) -> void:
	time_scale = clamp(p_scale, _time_scale_min, _time_scale_max)
	EventBus.time_scale_changed.emit(time_scale)


func get_recent_events(p_limit: int = 20) -> Array:
	var count := mini(maxi(0, p_limit), event_log.size())
	if count <= 0:
		return []
	var result: Array = []
	for index in range(event_log.size() - 1, event_log.size() - count - 1, -1):
		result.append((event_log[index] as Dictionary).duplicate(true))
	return result


func notifications_enabled() -> bool:
	return bool(_runtime_settings.get("show_notifications", true))


func get_management_snapshot() -> Dictionary:
	if entities == null:
		return {}
	var flow: Dictionary = entities.get_resource_flow_snapshot()
	var power: Dictionary = entities.get_electricity_balance()
	var active_research: Array = (
		research_project_system.get_active_project_ids()
		if research_project_system != null
		else []
	)
	var active_engineering: Array = (
		engineering_project_system.get_active_project_ids()
		if engineering_project_system != null
		else []
	)
	var teaching_count := 0
	if education_system != null:
		for plan_value in education_system.plans.values():
			var plan: Dictionary = plan_value
			if not bool(plan.get("paused", false)):
				teaching_count += 1
	var hazard: Dictionary = {}
	if environmental_hazard_system != null and settlement_system != null:
		hazard = environmental_hazard_system.get_public_state(entities, settlement_system)
	return {
		"resource_flow": flow,
		"power": power,
		"active_research_count": active_research.size(),
		"active_engineering_count": active_engineering.size(),
		"teaching_plan_count": teaching_count,
		"external_reserved_workers": entities.external_reserved_workers,
		"hazard": hazard,
		"latest_event": (event_log[-1] as Dictionary).duplicate(true) if not event_log.is_empty() else {},
	}


func commit_hazard_response(p_priority: String) -> Dictionary:
	if environmental_hazard_system == null or entities == null or settlement_system == null:
		return {"success": false, "message": "环境危机系统尚未初始化"}
	var forecast: Dictionary = hazard_forecast_service.get_public_snapshot() if hazard_forecast_service != null else {}
	var result: Dictionary = environmental_hazard_system.commit_response_plan(
		p_priority, game_time, forecast, entities, settlement_system
	)
	if result.get("success", false):
		var plan: Dictionary = result.get("plan", {})
		_add_event(
			"preparedness",
			"危机预案已确认",
			"%s；实际保护以危机发生时可运行的地方设施为准。" % plan.get("priority_name", p_priority),
			"important"
		)
	state_updated.emit()
	return result


func get_civilization_context() -> Dictionary:
	if entities == null or settlement_system == null or planet_zones == null:
		return {}
	var flow: Dictionary = entities.get_resource_flow_snapshot()
	var food_flow: Dictionary = flow.get("food", {})
	var food_net: float = float(food_flow.get("net", 0.0))
	var food_stock: float = entities.get_resource("food")
	var food_days: float = 0.0
	if food_net < -0.001:
		food_days = food_stock / -food_net
	elif food_stock > 0.01:
		food_days = 999.0
	var power: Dictionary = entities.get_electricity_balance()
	var power_generation: float = float(power.get("generation", 0.0))
	var power_consumption: float = float(power.get("consumption", 0.0))
	var operating_types: Array[String] = []
	var damaged_count := 0
	var has_food_production := false
	for building in entities.buildings:
		if building.destroyed:
			continue
		if float(building.durability) < float(building.max_durability) - 0.5:
			damaged_count += 1
		if building.under_construction:
			continue
		if float(building.last_run_ratio) <= 0.0:
			continue
		if str(building.building_type) not in operating_types:
			operating_types.append(str(building.building_type))
		if float(building.last_output_rate.get("food", 0.0)) > 0.0:
			has_food_production = true
	var shelter_capacity := 0
	var min_temperature := 999.0
	var max_temperature := -999.0
	for zone_key in settlement_system.region_population.keys():
		var zone_id := int(zone_key)
		if zone_id < 0 or settlement_system.get_population(zone_id) <= 0:
			continue
		var zone = planet_zones.get_zone(zone_id)
		if zone == null:
			continue
		min_temperature = minf(min_temperature, float(zone.temperature))
		max_temperature = maxf(max_temperature, float(zone.temperature))
		var shelter: Dictionary = entities.get_zone_shelter_status(zone_id)
		shelter_capacity += maxi(0, int(shelter.get("capacity", 0)))
	var settlement_count := 0
	for settlement_key in settlement_system.settlements:
		if settlement_system.get_population(int(settlement_key)) > 0:
			settlement_count += 1
	if settlement_count <= 0 and settlement_system.capital_zone_id >= 0:
		settlement_count = 1
	var capabilities: Dictionary = knowledge_system.get_capabilities() if knowledge_system != null else {}
	var advanced := 0
	if knowledge_system != null:
		for node_id in knowledge_system.runtime_nodes:
			var state: int = knowledge_system.get_node_state(node_id)
			if state in [KnowledgeSystemScript.KnowledgeState.MASTERED, KnowledgeSystemScript.KnowledgeState.APPLIED]:
				advanced += 1
	var rule: Dictionary = scenario_manager.get_rule_state(game_time)
	var chaos_started: bool = bool(rule.get("chaos_started", false))
	var chaos_start_day: float = float(rule.get("chaos_start_day", 0.0))
	var teaching_count := 0
	if education_system != null:
		for plan_value in education_system.plans.values():
			var plan: Dictionary = plan_value
			if not bool(plan.get("paused", false)):
				teaching_count += 1
	var hazard_assessment: Dictionary = {}
	if environmental_hazard_system != null:
		hazard_assessment = environmental_hazard_system.latest_assessment
	return {
		"game_day": game_time,
		"capital_confirmed": settlement_system.capital_zone_id >= 0,
		"population": entities.population.total,
		"stored_population": entities.population.stored_population,
		"idle_population": entities.get_idle_population(),
		"food_stock": food_stock,
		"food_net": food_net,
		"food_days": food_days,
		"has_food_production": has_food_production,
		"power_generation": power_generation,
		"power_consumption": power_consumption,
		"power_shortage": power_consumption > 0.001 and power_generation + 0.001 < power_consumption,
		"operating_building_types": operating_types,
		"observatory_running": "observatory_station" in operating_types,
		"laboratory_running": "laboratory" in operating_types,
		"fusion_reactor_running": "fusion_reactor" in operating_types,
		"geothermal_plant_running": "geothermal_plant" in operating_types,
		"planetary_engine_running": "planetary_engine" in operating_types,
		"online_satellites": satellite_network.satellites.size() if satellite_network != null else 0,
		"phenomenon_id": celestial_phenomena.current_phenomenon_id if celestial_phenomena != null else "calm_single_sun",
		"ruins_excavated": ruin_archaeology.get_excavated_count() if ruin_archaeology != null else 0,
		"victory_achieved": astrodynamics.victory_achieved if astrodynamics != null else false,
		"habitable_stabilized_days": astrodynamics.habitable_stabilized_days if astrodynamics != null else 0.0,
		"shelter_capacity": shelter_capacity,
		"settlement_count": settlement_count,
		"damaged_building_count": damaged_count,
		"knowledge_advanced": advanced,
		"teaching_plan_count": teaching_count,
		"capabilities": capabilities,
		"chaos_started": chaos_started,
		"days_since_chaos": maxf(0.0, game_time - chaos_start_day) if chaos_started else 0.0,
		"chaos_start_day": chaos_start_day,
		"min_populated_temperature": min_temperature,
		"max_populated_temperature": max_temperature,
		"trigger_score": float(hazard_assessment.get("trigger_score", 0.0)),
		"dominant_cause": str(hazard_assessment.get("dominant_cause", "")),
		"affected_zone_ids": (hazard_assessment.get("affected_zone_ids", []) as Array).duplicate(),
		"exposed_population": int(hazard_assessment.get("exposed_population", 0)),
		"active_hazard": environmental_hazard_system != null and not environmental_hazard_system.active_hazard.is_empty(),
		"hazard_report_count": (
			environmental_hazard_system.completed_reports.size()
			if environmental_hazard_system != null
			else 0
		),
		"stability": entities.social_stability,
		"health": entities.population_health,
	}


func get_objectives_view() -> Dictionary:
	if civilization_objectives == null:
		return {}
	var context: Dictionary = get_civilization_context()
	if context.is_empty():
		return {}
	return {
		"era": civilization_objectives.get_era(context),
		"current": civilization_objectives.get_current_view(context, game_time),
		"all": civilization_objectives.get_all_views(context, game_time),
		"summary": civilization_objectives.get_progress_summary(context, game_time),
		"completed_count": civilization_objectives.completed_ids.size(),
		"total_count": civilization_objectives.OBJECTIVES.size(),
	}


func get_pending_civilization_event() -> Dictionary:
	if civilization_events == null:
		return {}
	return civilization_events.get_pending_view()


func resolve_civilization_event(p_choice_id: String) -> Dictionary:
	if civilization_events == null or civilization_events.pending.is_empty():
		return {"success": false, "message": "当前没有待决事件"}
	var resolved: Dictionary = civilization_events.resolve_choice(p_choice_id)
	if not resolved.get("success", false):
		return resolved
	var choice: Dictionary = resolved.get("choice", {})
	var validation: Dictionary = _validate_event_effects(choice.get("effects", {}))
	if not validation.get("success", false):
		return validation
	var resources_before: Dictionary = {}
	for resource_id in entities.resources:
		resources_before[resource_id] = entities.get_resource(str(resource_id))
	_apply_event_effects(choice.get("effects", {}), str(resolved.get("event_id", "")))
	if regional_logistics != null and settlement_system != null and settlement_system.capital_zone_id >= 0:
		regional_logistics.reconcile_after_simulation(resources_before, entities, entities.buildings)
		settlement_system.reconcile_population_total(
			entities.population.total, region_movement_system.get_reserved_population()
		)
	var event_id := str(resolved.get("event_id", ""))
	civilization_events.commit_resolution(event_id, choice, game_time)
	_add_event(
		"decision",
		"社会抉择已执行",
		str(choice.get("result", choice.get("label", ""))),
		"important",
		"",
		"civilization-event:%s:%s:day%.1f" % [event_id, p_choice_id, game_time]
	)
	state_updated.emit()
	return {"success": true, "message": str(choice.get("result", "抉择已执行"))}


func _validate_event_effects(p_effects: Dictionary) -> Dictionary:
	var resources: Dictionary = p_effects.get("resource", {})
	for resource_id in resources:
		var amount := float(resources[resource_id])
		if amount < 0.0 and entities.get_resource(str(resource_id)) + 1e-6 < -amount:
			return {
				"success": false,
				"message": "资源不足：%s 需要 %.1f，当前 %.1f" % [
					str(resource_id), -amount, entities.get_resource(str(resource_id)),
				],
			}
	var breeders := int(p_effects.get("breeders", 0))
	if breeders > 0 and entities.get_idle_population() < breeders:
		return {"success": false, "message": "闲置人口不足以新增 %d 个生育岗位" % breeders}
	var policy_id := str(p_effects.get("policy", ""))
	if not policy_id.is_empty() and decision_manager != null and policy_id in decision_manager.active_policies:
		return {"success": false, "message": "该政策已经在运行，请选择其他方案"}
	return {"success": true, "message": ""}


func _apply_event_effects(p_effects: Dictionary, p_event_id: String) -> void:
	var resources: Dictionary = p_effects.get("resource", {})
	for resource_id in resources:
		var amount := float(resources[resource_id])
		if amount < 0.0:
			entities.consume_resource(str(resource_id), -amount)
		elif amount > 0.0:
			entities.produce_resource(str(resource_id), amount)
	if p_effects.has("stability"):
		entities.social_stability = clampf(
			entities.social_stability + float(p_effects["stability"]), 0.0, 1.0
		)
	if p_effects.has("health"):
		entities.population_health = clampf(
			entities.population_health + float(p_effects["health"]), 0.0, 1.0
		)
	var breeders := int(p_effects.get("breeders", 0))
	if breeders > 0:
		entities.assign_breeders(breeders)
	var population_change := int(p_effects.get("population", 0))
	if population_change > 0:
		entities.population.total += population_change
	var repair_amount := float(p_effects.get("repair_buildings", 0.0))
	if repair_amount > 0.0:
		for building in entities.buildings:
			if not building.destroyed:
				building.repair(repair_amount)
	var policy_id := str(p_effects.get("policy", ""))
	if not policy_id.is_empty() and decision_manager != null:
		if policy_id not in decision_manager.active_policies:
			decision_manager.active_policies.append(policy_id)
			entities.set_policy_effects(decision_manager.active_policies)
	if p_effects.has("power_priority_days"):
		entities.set_power_priority(
			str(p_effects.get("power_priority_mode", "lifeline")),
			float(p_effects.get("power_priority_days", 0.0))
		)
	var discovery: Dictionary = p_effects.get("discovery", {})
	if not discovery.is_empty() and discovery_system != null:
		var node_id := str(discovery.get("node_id", ""))
		if not node_id.is_empty():
			discovery_system.submit_contribution({
				"source_id": "event:%s:%s:day%.1f" % [p_event_id, node_id, game_time],
				"source_type": "event",
				"target_node_id": node_id,
				"clue_strength": float(discovery.get("clue", 0.1)),
				"evidence": (discovery.get("evidence", {}) as Dictionary).duplicate(true),
				"tags": ["civilization_event"],
			})


func execute_policy_decision(p_decision_id: String) -> Dictionary:
	if decision_manager == null or entities == null:
		return {"success": false, "message": "文明决策系统尚未初始化"}
	var result: Dictionary = decision_manager.execute_decision(
		p_decision_id, entities, tech_tree, planet_zones
	)
	if result.get("success", false):
		entities.set_policy_effects(decision_manager.active_policies)
		_refresh_external_workforce_reservation()
		_add_event(
			"policy",
			"应急命令已执行",
			str(result.get("message", "")),
			"important"
		)
	state_updated.emit()
	return result


func _add_event(p_category: String, p_title: String, p_detail: String,
		p_severity: String = "info", p_pause_setting: String = "",
		p_source_id: String = "") -> Dictionary:
	if not p_source_id.is_empty():
		for existing_value in event_log:
			var existing: Dictionary = existing_value
			if str(existing.get("source_id", "")) == p_source_id:
				return existing.duplicate(true)
	var entry := {
		"event_id": "event:%06d" % _next_event_id,
		"game_day": game_time,
		"category": p_category,
		"title": p_title,
		"detail": p_detail,
		"severity": p_severity,
		"source_id": p_source_id,
	}
	_next_event_id += 1
	event_log.append(entry)
	while event_log.size() > 100:
		event_log.pop_front()
	EventBus.simulation_event_added.emit(entry.duplicate(true))
	var should_pause := false
	if not p_pause_setting.is_empty():
		should_pause = bool(_runtime_settings.get(p_pause_setting, true))
	elif p_severity == "critical":
		should_pause = bool(_runtime_settings.get("auto_pause_critical", true))
	if should_pause and game_started and settlement_system != null and settlement_system.capital_zone_id >= 0:
		paused = true
		EventBus.game_paused.emit(true)
	return entry.duplicate(true)


func set_observed_zone(p_zone_id: int) -> bool:
	if planet_zones == null or planet_zones.get_zone(p_zone_id) == null:
		return false
	if not developer_mode and settlement_system != null:
		if settlement_system.capital_zone_id < 0:
			if settlement_system.get_candidate_view(p_zone_id).is_empty():
				return false
		elif not settlement_system.is_zone_visible(p_zone_id):
			return false
	if observed_zone_id == p_zone_id:
		return true
	observed_zone_id = p_zone_id
	state_updated.emit()
	return true


func set_developer_mode(p_enabled: bool) -> void:
	if developer_mode == p_enabled:
		return
	developer_mode = p_enabled
	developer_mode_changed.emit(developer_mode)
	state_updated.emit()


func can_access_starmap() -> bool:
	return developer_mode or (
		knowledge_system != null and knowledge_system.has_capability("telescope")
	) or (tech_tree != null and tech_tree.is_unlocked("telescope"))


func apply_developer_values(p_values: Dictionary) -> bool:
	if not developer_mode or not game_started or entities == null or tech_tree == null:
		return false

	var resources_before: Dictionary = {}
	for resource_id in entities.resources:
		resources_before[resource_id] = entities.get_resource(str(resource_id))
	var population_values: Dictionary = p_values.get("population", {})
	entities.population.total = maxi(0, int(population_values.get("total", entities.population.total)))
	entities.population.stored_population = maxi(0, int(population_values.get("stored", entities.population.stored_population)))
	entities.population.breeders = clampi(
		int(population_values.get("breeders", entities.population.breeders)),
		0,
		entities.population.total,
	)

	var resource_values: Dictionary = p_values.get("resources", {})
	for resource_id in resource_values:
		if entities.resources.has(resource_id):
			entities.resources[resource_id].amount = maxf(0.0, float(resource_values[resource_id]))

	var research_values: Dictionary = p_values.get("research", {})
	for research_id in research_values:
		if tech_tree.research_points.has(research_id):
			tech_tree.research_points[research_id] = maxf(0.0, float(research_values[research_id]))
	if regional_logistics != null and settlement_system != null and settlement_system.capital_zone_id >= 0:
		regional_logistics.reconcile_after_simulation(resources_before, entities, entities.buildings)
		settlement_system.reconcile_population_total(entities.population.total, region_movement_system.get_reserved_population())

	state_updated.emit()
	return true


func developer_fill_resources(p_amount: float = 100000.0) -> bool:
	if not developer_mode or entities == null:
		return false
	var resources_before: Dictionary = {}
	for resource_id in entities.resources:
		resources_before[resource_id] = entities.get_resource(str(resource_id))
	for resource in entities.resources.values():
		resource.amount = maxf(0.0, p_amount)
	if regional_logistics != null and settlement_system != null and settlement_system.capital_zone_id >= 0:
		regional_logistics.reconcile_after_simulation(resources_before, entities, entities.buildings)
	state_updated.emit()
	return true


func developer_unlock_all_technologies() -> bool:
	if not developer_mode or tech_tree == null:
		return false
	for tech_node in tech_tree.nodes.values():
		tech_node.unlocked = true
		tech_node.researching = false
	tech_tree.researching_tech_id = ""
	tech_tree.research_progress.clear()
	if knowledge_system != null:
		knowledge_system.developer_unlock_all()
		_sync_technology_effects_from_knowledge()
	if hazard_forecast_service != null:
		hazard_forecast_service.invalidate()
		_update_observation_systems(game_time, 0.0)
	state_updated.emit()
	return true


func start_knowledge_research(p_node_id: String) -> Dictionary:
	if research_project_system == null or entities == null:
		return {"success": false, "message": "知识研究系统尚未初始化"}
	var result: Dictionary = research_project_system.start_project(p_node_id, {}, entities)
	_refresh_external_workforce_reservation()
	state_updated.emit()
	return result


func toggle_knowledge_research(p_node_id: String) -> Dictionary:
	if research_project_system == null:
		return {"success": false, "message": "知识研究系统尚未初始化"}
	var result: Dictionary = research_project_system.toggle_pause(p_node_id, entities)
	_refresh_external_workforce_reservation()
	state_updated.emit()
	return result


func set_knowledge_research_workers(p_node_id: String, p_workers: int) -> Dictionary:
	if research_project_system == null or entities == null:
		return {"success": false, "message": "知识研究系统尚未初始化"}
	var result: Dictionary = research_project_system.set_workers(p_node_id, p_workers, entities)
	_refresh_external_workforce_reservation()
	state_updated.emit()
	return result


func start_knowledge_engineering(p_node_id: String, p_project_id: String) -> Dictionary:
	if engineering_project_system == null or entities == null:
		return {"success": false, "message": "知识工程系统尚未初始化"}
	var result: Dictionary = engineering_project_system.start_project(p_node_id, p_project_id, entities)
	_refresh_external_workforce_reservation()
	state_updated.emit()
	return result


func toggle_knowledge_engineering(p_node_id: String, p_project_id: String) -> Dictionary:
	if engineering_project_system == null:
		return {"success": false, "message": "知识工程系统尚未初始化"}
	var result: Dictionary = engineering_project_system.toggle_pause(p_node_id, p_project_id, entities)
	_refresh_external_workforce_reservation()
	state_updated.emit()
	return result


func set_knowledge_engineering_workers(p_node_id: String, p_project_id: String, p_workers: int) -> Dictionary:
	if engineering_project_system == null or entities == null:
		return {"success": false, "message": "知识工程系统尚未初始化"}
	var result: Dictionary = engineering_project_system.set_workers(
		p_node_id, p_project_id, p_workers, entities
	)
	_refresh_external_workforce_reservation()
	state_updated.emit()
	return result


func start_teaching_plan(p_plan: Dictionary) -> Dictionary:
	if education_system == null or entities == null:
		return {"success": false, "message": "教学系统尚未初始化"}
	var result: Dictionary = education_system.start_plan(p_plan, entities)
	_refresh_external_workforce_reservation()
	state_updated.emit()
	return result


func start_teaching_strategy(p_node_id: String, p_method_id: String, p_intensity_id: String) -> Dictionary:
	if education_system == null or entities == null:
		return {"success": false, "message": "教学系统尚未初始化"}
	var result: Dictionary = education_system.start_strategy(p_node_id, p_method_id, p_intensity_id, entities)
	_refresh_external_workforce_reservation()
	state_updated.emit()
	return result


func toggle_teaching_plan(p_plan_id: String) -> Dictionary:
	if education_system == null:
		return {"success": false, "message": "教学系统尚未初始化"}
	var result: Dictionary = education_system.toggle_pause_plan(p_plan_id, entities)
	_refresh_external_workforce_reservation()
	state_updated.emit()
	return result


func cancel_teaching_plan(p_plan_id: String) -> Dictionary:
	if education_system == null:
		return {"success": false, "message": "教学系统尚未初始化"}
	var success: bool = education_system.cancel_plan(p_plan_id)
	_refresh_external_workforce_reservation()
	state_updated.emit()
	return {
		"success": success,
		"message": "教学计划已取消；相关人口回到闲置状态" if success else "教学计划不存在",
	}


func adopt_knowledge_policy(p_policy_id: String) -> Dictionary:
	if knowledge_policy_system == null or entities == null:
		return {"success": false, "message": "知识政策系统尚未初始化"}
	var result: Dictionary = knowledge_policy_system.adopt_policy(p_policy_id, entities)
	_refresh_external_workforce_reservation()
	state_updated.emit()
	return result


func _refresh_external_workforce_reservation() -> void:
	if entities == null:
		return
	var reserved := 0
	if research_project_system != null:
		reserved += research_project_system.get_reserved_workers()
	if engineering_project_system != null:
		reserved += engineering_project_system.get_reserved_workers()
	if education_system != null:
		reserved += education_system.get_reserved_workers()
	if knowledge_policy_system != null:
		reserved += knowledge_policy_system.get_reserved_workers()
	if region_movement_system != null:
		reserved += region_movement_system.get_reserved_population()
	entities.set_external_reserved_workers(reserved)


func _load_runtime_settings() -> void:
	if not FileAccess.file_exists(SETTINGS_PATH):
		return
	var file := FileAccess.open(SETTINGS_PATH, FileAccess.READ)
	if file == null:
		return
	var json := JSON.new()
	var error := json.parse(file.get_as_text())
	file.close()
	if error != OK:
		return
	var data = json.get_data()
	if data is Dictionary:
		_runtime_settings = data.duplicate(true)
		developer_mode = data.get("developer_mode", false)


func reload_runtime_settings() -> void:
	_runtime_settings.clear()
	_load_runtime_settings()
	_apply_runtime_settings()


func _apply_runtime_settings() -> void:
	var fullscreen: bool = _runtime_settings.get("fullscreen", false)
	DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_FULLSCREEN if fullscreen else DisplayServer.WINDOW_MODE_WINDOWED)
	DisplayServer.window_set_vsync_mode(
		DisplayServer.VSYNC_ENABLED if _runtime_settings.get("vsync", true) else DisplayServer.VSYNC_DISABLED
	)
	var master_volume: float = clampf(float(_runtime_settings.get("master_volume", 0.8)), 0.0, 1.0)
	var master_bus: int = AudioServer.get_bus_index("Master")
	if master_bus >= 0:
		AudioServer.set_bus_volume_db(master_bus, linear_to_db(master_volume))
	if game_started:
		set_time_scale(float(_runtime_settings.get("time_scale", time_scale)))


func _on_screen_changed(p_screen_name: String) -> void:
	current_screen = p_screen_name


func _connect_tech_tree_signals() -> void:
	if tech_tree != null and not tech_tree.research_finished.is_connected(_on_research_finished):
		tech_tree.research_finished.connect(_on_research_finished)


func _connect_scenario_signals() -> void:
	if scenario_manager != null and not scenario_manager.phase_changed.is_connected(_on_scenario_phase_changed):
		scenario_manager.phase_changed.connect(_on_scenario_phase_changed)


func _connect_knowledge_signals() -> void:
	if research_project_system != null:
		if not research_project_system.project_completed.is_connected(_on_knowledge_research_project_completed):
			research_project_system.project_completed.connect(_on_knowledge_research_project_completed)
	if engineering_project_system != null:
		if not engineering_project_system.project_completed.is_connected(_on_knowledge_engineering_project_completed):
			engineering_project_system.project_completed.connect(_on_knowledge_engineering_project_completed)
	if knowledge_system != null:
		if not knowledge_system.knowledge_degraded.is_connected(_on_knowledge_degraded):
			knowledge_system.knowledge_degraded.connect(_on_knowledge_degraded)


func _connect_regional_signals() -> void:
	if region_movement_system == null:
		return
	if not region_movement_system.operation_departed.is_connected(_on_region_operation_departed):
		region_movement_system.operation_departed.connect(_on_region_operation_departed)
	if not region_movement_system.operation_arrived.is_connected(_on_region_operation_arrived):
		region_movement_system.operation_arrived.connect(_on_region_operation_arrived)


func _initialize_knowledge_systems() -> bool:
	knowledge_system = KnowledgeSystemScript.new()
	if not knowledge_system.graph.is_valid():
		push_error("知识图配置无效：%s" % "; ".join(knowledge_system.graph.validation_errors))
		return false
	if not knowledge_system.initialize_new_civilization():
		return false
	discovery_system = DiscoverySystemScript.new(knowledge_system)
	research_project_system = ResearchProjectSystemScript.new(knowledge_system)
	engineering_project_system = EngineeringProjectSystemScript.new(knowledge_system)
	knowledge_policy_system = KnowledgePolicySystemScript.new(knowledge_system)
	education_system = EducationSystemScript.new(knowledge_system)
	preservation_allocator = PreservationAllocatorScript.new()
	knowledge_inheritance = KnowledgeInheritanceScript.new(knowledge_system)
	if not knowledge_system.capability_changed.is_connected(_on_knowledge_capability_changed):
		knowledge_system.capability_changed.connect(_on_knowledge_capability_changed)
	_connect_knowledge_signals()
	_sync_technology_effects_from_knowledge()
	return true


func _initialize_regional_systems_new(p_opening_options: Dictionary) -> bool:
	settlement_system = SettlementSystemScript.new()
	if not settlement_system.initialize_new(planet_zones, entities.population.total, scenario_manager.get_rule_state(0.0)):
		return false
	regional_logistics = RegionalLogisticsSystemScript.new()
	region_movement_system = RegionMovementSystemScript.new()
	_connect_regional_signals()
	exploration_system = ExplorationSystemScript.new()
	opening_guidance = OpeningGuidanceControllerScript.new()
	if not opening_guidance.initialize(_resolve_guidance_mode(p_opening_options)):
		return false
	civilization_objectives = CivilizationObjectivesScript.new()
	civilization_events = CivilizationEventSystemScript.new()
	paused = true
	var first_candidate: Dictionary = settlement_system.candidate_views[0]
	observed_zone_id = int(first_candidate.get("zone_id", 0))
	return true


func _resolve_guidance_mode(p_opening_options: Dictionary) -> int:
	var value = p_opening_options.get("guidance_mode", _runtime_settings.get("guidance_mode", "full"))
	if value is int or value is float:
		return clampi(int(value), OpeningGuidanceControllerScript.GuidanceMode.FULL, OpeningGuidanceControllerScript.GuidanceMode.OFF)
	match str(value).to_lower():
		"compact": return OpeningGuidanceControllerScript.GuidanceMode.COMPACT
		"off": return OpeningGuidanceControllerScript.GuidanceMode.OFF
		_: return OpeningGuidanceControllerScript.GuidanceMode.FULL


func confirm_capital(p_zone_id: int) -> Dictionary:
	if settlement_system == null or regional_logistics == null:
		return {"success": false, "message": "区域系统尚未初始化"}
	var result: Dictionary = settlement_system.confirm_capital(p_zone_id, planet_zones, entities.population.total, game_time)
	if not result.get("success", false):
		return result
	regional_logistics.initialize_at_capital(p_zone_id, entities)
	settlement_system.refresh_settlement_status(regional_logistics, entities, knowledge_system, game_time)
	observed_zone_id = p_zone_id
	paused = true
	if opening_guidance != null:
		opening_guidance.handle_domain_event("capital_confirmed", {"source_id": "capital:%d" % p_zone_id})
	_add_event(
		"settlement",
		"文明发源地已确认",
		"区域 #%d 已成为首都。模拟仍保持暂停，请先查看食物可维持时间并主动开始推进。" % p_zone_id,
		"important",
		"",
		"capital:%d" % p_zone_id
	)
	EventBus.game_paused.emit(true)
	state_updated.emit()
	return result


func get_public_zone_summaries() -> Array:
	if settlement_system == null or planet_zones == null or entities == null:
		return []
	return settlement_system.get_public_zone_summaries(planet_zones, entities, regional_logistics)


func get_zone_knowledge(p_zone_id: int) -> Dictionary:
	if settlement_system == null:
		return {}
	return settlement_system.get_zone_knowledge(p_zone_id)


func start_region_expedition(p_origin_zone_id: int, p_target_zone_id: int, p_population_count: int = 5) -> Dictionary:
	if exploration_system == null or region_movement_system == null or regional_logistics == null:
		return {"success": false, "message": "勘探系统尚未初始化"}
	var validation: Dictionary = exploration_system.can_plan_expedition(p_origin_zone_id, p_target_zone_id, planet_zones, settlement_system)
	if not validation.get("success", false):
		return validation
	var result: Dictionary = region_movement_system.start_operation(
		"exploration", p_origin_zone_id, p_target_zone_id, p_population_count, {}, planet_zones,
		settlement_system, regional_logistics, entities, true
	)
	if result.get("success", false) and opening_guidance != null:
		opening_guidance.handle_domain_event("expedition_departed", {"source_id": str(result.get("operation_id", ""))})
	if result.get("success", false):
		settlement_system.refresh_visibility(planet_zones, game_time)
		_ensure_observed_zone_is_visible()
	_refresh_external_workforce_reservation()
	state_updated.emit()
	return result


func start_region_migration(p_origin_zone_id: int, p_target_zone_id: int, p_population_count: int, p_cargo: Dictionary = {}) -> Dictionary:
	if region_movement_system == null or regional_logistics == null:
		return {"success": false, "message": "迁徙系统尚未初始化"}
	if p_origin_zone_id == p_target_zone_id:
		return {"success": false, "message": "出发区域与目标区域不能相同"}
	if settlement_system == null or not settlement_system.is_zone_visible(p_target_zone_id):
		return {"success": false, "message": "迁徙目标必须位于当前有人区域的周边可见范围"}
	var result: Dictionary = region_movement_system.start_operation(
		"migration", p_origin_zone_id, p_target_zone_id, p_population_count, p_cargo, planet_zones,
		settlement_system, regional_logistics, entities, false
	)
	if result.get("success", false):
		settlement_system.refresh_visibility(planet_zones, game_time)
		_ensure_observed_zone_is_visible()
	_refresh_external_workforce_reservation()
	state_updated.emit()
	return result


func plan_region_route(p_origin_zone_id: int, p_target_zone_id: int) -> Dictionary:
	if region_movement_system == null:
		return {"success": false, "message": "区域行动系统尚未初始化"}
	return region_movement_system.plan_route(p_origin_zone_id, p_target_zone_id, planet_zones, settlement_system, false)


func start_region_transport(p_origin_zone_id: int, p_target_zone_id: int, p_crew_count: int, p_cargo: Dictionary) -> Dictionary:
	if region_movement_system == null or regional_logistics == null:
		return {"success": false, "message": "运输系统尚未初始化"}
	if p_cargo.is_empty():
		return {"success": false, "message": "运输行动必须配置实际载荷"}
	var result: Dictionary = region_movement_system.start_operation(
		"transport", p_origin_zone_id, p_target_zone_id, p_crew_count, p_cargo, planet_zones,
		settlement_system, regional_logistics, entities, true
	)
	if result.get("success", false):
		settlement_system.refresh_visibility(planet_zones, game_time)
		_ensure_observed_zone_is_visible()
	_refresh_external_workforce_reservation()
	state_updated.emit()
	return result


func cancel_region_operation(p_operation_id: String) -> Dictionary:
	if region_movement_system == null or settlement_system == null or regional_logistics == null:
		return {"success": false, "message": "区域行动系统尚未初始化"}
	var result: Dictionary = region_movement_system.cancel_operation(p_operation_id, settlement_system, regional_logistics)
	if result.get("success", false):
		settlement_system.refresh_visibility(planet_zones, game_time)
		_ensure_observed_zone_is_visible()
	_refresh_external_workforce_reservation()
	state_updated.emit()
	return result


func pause_region_operation(p_operation_id: String) -> Dictionary:
	if region_movement_system == null:
		return {"success": false, "message": "区域行动系统尚未初始化"}
	var result: Dictionary = region_movement_system.pause_operation(p_operation_id)
	state_updated.emit()
	return result


func resume_region_operation(p_operation_id: String) -> Dictionary:
	if region_movement_system == null:
		return {"success": false, "message": "区域行动系统尚未初始化"}
	var result: Dictionary = region_movement_system.resume_operation(p_operation_id)
	state_updated.emit()
	return result


func get_settlement_view(p_zone_id: int) -> Dictionary:
	if settlement_system == null or regional_logistics == null:
		return {}
	settlement_system.refresh_settlement_status(regional_logistics, entities, knowledge_system, game_time)
	return settlement_system.get_settlement(p_zone_id)


func get_outpost_upgrade_status(p_zone_id: int) -> Dictionary:
	if settlement_system == null or regional_logistics == null or region_movement_system == null:
		return {"success": false, "message": "聚落系统尚未初始化"}
	var route_available := false
	if settlement_system.capital_zone_id >= 0:
		route_available = region_movement_system.plan_route(
			settlement_system.capital_zone_id, p_zone_id, planet_zones, settlement_system, false
		).get("success", false)
	return settlement_system.get_outpost_upgrade_requirements(
		p_zone_id, regional_logistics, entities, knowledge_system, route_available, game_time
	)


func upgrade_outpost(p_zone_id: int) -> Dictionary:
	var status := get_outpost_upgrade_status(p_zone_id)
	if not status.get("success", false):
		return status
	var result: Dictionary = settlement_system.upgrade_outpost(
		p_zone_id, regional_logistics, entities, knowledge_system, true, game_time
	)
	state_updated.emit()
	return result


func start_capital_relocation(p_target_zone_id: int) -> Dictionary:
	if settlement_system == null or region_movement_system == null or regional_logistics == null:
		return {"success": false, "message": "迁都系统尚未初始化"}
	var origin_zone_id: int = settlement_system.capital_zone_id
	if p_target_zone_id == origin_zone_id:
		return {"success": false, "message": "目标区域已是首都"}
	var target: Dictionary = settlement_system.get_settlement(p_target_zone_id)
	if str(target.get("type", "")) != "settlement":
		return {"success": false, "message": "迁都目标必须是已升级的常设聚落"}
	if knowledge_system == null or not knowledge_system.has_capability("symbolic_recording"):
		return {"success": false, "message": "迁都需要符号记录能力来转移档案与命令"}
	for operation in region_movement_system.operations.values():
		if str(operation.get("type", "")) == "capital_relocation" and int(operation.get("status", -1)) not in [
			RegionMovementSystemScript.OperationStatus.ARRIVED,
			RegionMovementSystemScript.OperationStatus.CANCELLED,
		]:
			return {"success": false, "message": "已有一次迁都行动在进行中"}
	var result: Dictionary = region_movement_system.start_operation(
		"capital_relocation", origin_zone_id, p_target_zone_id, 10, {"iron": 25.0}, planet_zones,
		settlement_system, regional_logistics, entities, false
	)
	if result.get("success", false):
		var operation_id := str(result.get("operation_id", ""))
		region_movement_system.operations[operation_id]["carries_civil_records"] = true
		region_movement_system.operations[operation_id]["coordination_efficiency_on_arrival"] = 0.85
		result["message"] = "迁都队已出发：10 名组织人员、25 铁材与文明档案将实际运往目标聚落；到达前首都不变"
	_refresh_external_workforce_reservation()
	state_updated.emit()
	return result


func execute_regional_construction(p_decision_id: String, p_zone_id: int) -> Dictionary:
	if settlement_system == null or regional_logistics == null:
		return {"success": false, "message": "地方建设系统尚未初始化"}
	if not settlement_system.is_zone_visible(p_zone_id) or settlement_system.get_population(p_zone_id) <= 0:
		return {"success": false, "message": "只能在当前有人驻留且保持可见的区域施工"}
	var decision = decision_manager.available_decisions.get(p_decision_id)
	if decision == null or decision.category != "construction":
		return {"success": false, "message": "未知建设项目"}
	var local_check: Dictionary = regional_logistics.can_pay_local_cost(p_zone_id, decision.resource_cost)
	if not local_check.get("success", false):
		return local_check
	var result: Dictionary = decision_manager.execute_decision(p_decision_id, entities, tech_tree, planet_zones, p_zone_id)
	if result.get("success", false):
		regional_logistics.commit_local_cost(p_zone_id, decision.resource_cost)
		if opening_guidance != null:
			opening_guidance.handle_domain_event("construction_started", {"source_id": "building:%d" % int(result.get("building_id", -1))})
	state_updated.emit()
	return result


func assign_regional_building_workers(p_building_id: int, p_count: int) -> Dictionary:
	var building = entities.get_building(p_building_id) if entities != null else null
	if building == null or settlement_system == null:
		return {"success": false, "message": "建筑或区域系统不可用"}
	var local_assigned := 0
	for local_building in entities.get_buildings_in_zone(building.zone_id):
		local_assigned += local_building.assigned_workers
	var local_idle := maxi(0, settlement_system.get_population(building.zone_id) - local_assigned)
	if p_count > local_idle:
		return {"success": false, "message": "当地闲置人口不足（仅剩 %d）" % local_idle}
	var result: Dictionary = entities.assign_worker_to_building(p_building_id, p_count)
	if result.get("success", false) and opening_guidance != null:
		opening_guidance.handle_domain_event("population_assignment_changed", {"source_id": "workers:%d:%d" % [p_building_id, building.assigned_workers]})
	_refresh_external_workforce_reservation()
	state_updated.emit()
	return result


func unassign_regional_building_workers(p_building_id: int, p_count: int) -> Dictionary:
	if entities == null:
		return {"success": false, "message": "人口系统不可用"}
	var result: Dictionary = entities.unassign_worker_from_building(p_building_id, p_count)
	if result.get("success", false) and opening_guidance != null:
		opening_guidance.handle_domain_event("population_assignment_changed", {"source_id": "workers:%d:%d" % [p_building_id, entities.get_building(p_building_id).assigned_workers]})
	state_updated.emit()
	return result


func auto_assign_zone_workers(p_zone_id: int) -> Dictionary:
	if entities == null or settlement_system == null or regional_logistics == null:
		return {"success": false, "message": "区域系统尚未初始化"}
	if not settlement_system.is_zone_visible(p_zone_id) or settlement_system.get_population(p_zone_id) <= 0:
		return {"success": false, "message": "该区域没有可分配的人口"}
	var buildings: Array = entities.get_buildings_in_zone(p_zone_id)
	buildings.sort_custom(func(a, b):
		return _worker_priority(str(a.building_type)) < _worker_priority(str(b.building_type))
	)
	var local_assigned := 0
	for building in buildings:
		local_assigned += int(building.assigned_workers)
	var available: int = mini(
		maxi(0, settlement_system.get_population(p_zone_id) - local_assigned),
		entities.get_idle_population()
	)
	var assigned_total := 0
	for building in buildings:
		if available <= 0:
			break
		if building.destroyed or building.worker_capacity <= 0:
			continue
		var vacancies: int = maxi(0, int(building.worker_capacity) - int(building.assigned_workers))
		var count: int = mini(vacancies, available)
		if count <= 0:
			continue
		var result: Dictionary = entities.assign_worker_to_building(int(building.id), count)
		if result.get("success", false):
			assigned_total += count
			available -= count
	if assigned_total > 0 and opening_guidance != null:
		opening_guidance.handle_domain_event(
			"population_assignment_changed",
			{"source_id": "zone-auto-workers:%d:%d" % [p_zone_id, game_time]}
		)
	_refresh_external_workforce_reservation()
	state_updated.emit()
	return {
		"success": assigned_total > 0,
		"message": (
			"已向区域 #%d 的设施补入 %d 名工人；当地仍有 %d 名闲置人口。" % [p_zone_id, assigned_total, available]
			if assigned_total > 0
			else "区域 #%d 没有空缺岗位或可用闲置人口。" % p_zone_id
		),
		"assigned": assigned_total,
	}


func _worker_priority(p_building_type: String) -> int:
	var order := {
		"algae_foraging": 0, "farm": 1, "algae_collector": 2,
		"algae_power_plant": 3, "geothermal_plant": 3, "solar_array": 4, "wind_turbine": 4, "fossil_power_plant": 5,
		"fusion_reactor": 6, "planetary_engine": 6, "equatorial_torque_ring": 6,
		"iron_mine": 7, "copper_mine": 8, "rare_mine": 9, "fossil_mine": 10,
		"research_institute": 11, "laboratory": 12, "field_laboratory": 12, "observatory_station": 13, "orbital_launch_pad": 13, "academy": 14,
		"shelter": 15, "deep_shelter": 16, "storage_vault": 17, "large_storage_vault": 18,
		"radiation_shield": 19,
	}
	return int(order.get(p_building_type, 50))


func repair_regional_building(p_building_id: int) -> Dictionary:
	if entities == null or regional_logistics == null:
		return {"success": false, "message": "建筑系统尚未初始化"}
	var building = entities.get_building(p_building_id)
	if building == null:
		return {"success": false, "message": "建筑不存在"}
	if building.destroyed:
		return {"success": false, "message": "设施已完全损毁，无法在现场修复"}
	var missing: float = maxf(0.0, float(building.max_durability) - float(building.durability))
	if missing <= 0.5:
		return {"success": false, "message": "该设施不需要修复"}
	var cost := {
		"iron": maxf(1.0, ceil(missing * 0.5)),
		"copper": maxf(1.0, ceil(missing * 0.08)),
	}
	var local_check: Dictionary = regional_logistics.can_pay_local_cost(int(building.zone_id), cost)
	if not local_check.get("success", false):
		return local_check
	for resource_id in cost:
		if entities.get_resource(str(resource_id)) + 1e-6 < float(cost[resource_id]):
			return {"success": false, "message": "文明总库存不足，无法修复"}
	for resource_id in cost:
		entities.consume_resource(str(resource_id), float(cost[resource_id]))
	regional_logistics.commit_local_cost(int(building.zone_id), cost)
	building.repair(missing)
	state_updated.emit()
	return {
		"success": true,
		"message": "%s已修复至满耐久（消耗铁 %.0f、铜 %.0f）" % [
			building.building_name, cost["iron"], cost["copper"],
		],
	}


func assign_regional_breeders(p_count: int) -> Dictionary:
	if entities == null or settlement_system == null or settlement_system.capital_zone_id < 0:
		return {"success": false, "message": "首都人口系统不可用"}
	var capital_id: int = settlement_system.capital_zone_id
	var local_workers: int = 0
	for building in entities.get_buildings_in_zone(capital_id):
		local_workers += building.assigned_workers
	var local_idle: int = maxi(0, settlement_system.get_population(capital_id) - local_workers - entities.population.breeders)
	if p_count > local_idle:
		return {"success": false, "message": "首都闲置人口不足（仅剩 %d）" % local_idle}
	var result: Dictionary = entities.assign_breeders(p_count)
	if result.get("success", false) and opening_guidance != null:
		opening_guidance.handle_domain_event("population_assignment_changed", {"source_id": "breeders:%d" % entities.population.breeders})
	state_updated.emit()
	return result


func unassign_regional_breeders(p_count: int) -> Dictionary:
	if entities == null:
		return {"success": false, "message": "人口系统不可用"}
	var result: Dictionary = entities.unassign_breeders(p_count)
	if result.get("success", false) and opening_guidance != null:
		opening_guidance.handle_domain_event("population_assignment_changed", {"source_id": "breeders:%d" % entities.population.breeders})
	state_updated.emit()
	return result


func record_local_observation(p_zone_id: int, p_phenomenon_id: String = "celestial_motion") -> Dictionary:
	if discovery_system == null or settlement_system == null:
		return {"success": false, "message": "观测系统尚未初始化"}
	var knowledge: Dictionary = settlement_system.get_zone_knowledge(p_zone_id)
	if int(knowledge.get("level", 0)) < SettlementSystemScript.ZoneKnowledgeLevel.FAMILIAR:
		return {"success": false, "message": "当地无人长期活动，无法形成连续观测"}
	var phenomenon := p_phenomenon_id if p_phenomenon_id in ["celestial_motion", "plant_growth", "material_heating"] else "celestial_motion"
	var quality := 0.55
	if phenomenon == "plant_growth":
		quality = 0.52
	elif phenomenon == "material_heating":
		quality = 0.50
	var sky_bonus_tag := ""
	if celestial_phenomena != null:
		var phen_view: Dictionary = celestial_phenomena.get_public_view(false)
		if phenomenon == "celestial_motion":
			var ab := float(phen_view.get("astrometry_bonus", 0.0))
			if ab > 0.01:
				quality = clampf(quality + ab * 0.45, 0.25, 1.0)
				sky_bonus_tag = "（受「%s」加持，观测精度提升）" % str(phen_view.get("name", ""))
		elif phenomenon == "material_heating":
			var hb := float(phen_view.get("heat_trial_bonus", 0.0))
			if absf(hb) > 0.01:
				quality = clampf(quality + hb * 0.45, 0.25, 1.0)
				if hb > 0.0:
					sky_bonus_tag = "（受「%s」高温加持，热试效率提升）" % str(phen_view.get("name", ""))
	var result: Dictionary = discovery_system.record_observation(
		"zone-%d" % p_zone_id, phenomenon, {"duration": 1.0}, quality
	)
	if result.get("success", false):
		var sequence := int(discovery_system.observation_metrics.get(phenomenon, 0))
		if opening_guidance != null:
			opening_guidance.handle_domain_event("observation_recorded", {"source_id": "observation:zone-%d:%s:%d" % [p_zone_id, phenomenon, sequence]})
		var phenomenon_names := {
			"celestial_motion": "天象观测",
			"plant_growth": "地表生态观察",
			"material_heating": "材料受热试验",
		}
		var target_id := str(result.get("target_node_id", ""))
		var target_name := target_id
		if knowledge_system != null and not target_id.is_empty():
			var node_view: Dictionary = knowledge_system.get_node_view(target_id)
			if not node_view.is_empty():
				target_name = "%s（%s）" % [str(node_view.get("display_name", target_id)), str(node_view.get("state_name", ""))]
		result["message"] = "区域 #%02d 完成「%s」%s，线索已汇入：%s" % [
			p_zone_id, phenomenon_names.get(phenomenon, phenomenon), sky_bonus_tag, target_name,
		]
	state_updated.emit()
	return result


func _on_knowledge_capability_changed(_p_capability_id: String, _p_level: int) -> void:
	_sync_technology_effects_from_knowledge()
	if hazard_forecast_service != null:
		hazard_forecast_service.invalidate()


func _sync_technology_effects_from_knowledge() -> void:
	if knowledge_system == null or tech_tree == null:
		return
	for node_id in knowledge_system.graph.nodes:
		if knowledge_system.get_node_state(node_id) != KnowledgeSystemScript.KnowledgeState.APPLIED:
			continue
		for effect_id in knowledge_system.graph.nodes[node_id].get("technology_effect_ids", []):
			var effect_node = tech_tree.get_node(str(effect_id))
			if effect_node != null:
				effect_node.unlocked = true
				effect_node.researching = false
	entities.apply_technology_effects(tech_tree)


func _on_scenario_phase_changed(p_phase: String, p_transition_day: float) -> void:
	scenario_phase_changed.emit(p_phase, p_transition_day)
	EventBus.scenario_phase_changed.emit(p_phase, p_transition_day)
	_add_event(
		"scenario",
		"真实三体混沌开始",
		"第 %.1f 天，规定星历已经连续切换为真实多体积分；未来环境只能通过文明观测继续判断。" % p_transition_day,
		"critical",
		"auto_pause_critical",
		"scenario-phase:%s:%.3f" % [p_phase, p_transition_day]
	)


func _on_research_finished(p_tech_id: String, p_tech_name: String) -> void:
	entities.apply_technology_effects(tech_tree)
	if hazard_forecast_service != null:
		hazard_forecast_service.invalidate()
		_update_observation_systems(game_time, 0.0)
	research_completed.emit(p_tech_id, p_tech_name)
	_add_event(
		"research",
		"技术研究完成",
		"「%s」已经完成。" % p_tech_name,
		"important",
		"auto_pause_project_completion",
		"legacy-research:%s" % p_tech_id
	)


func _on_knowledge_research_project_completed(p_node_id: String) -> void:
	var view: Dictionary = knowledge_system.get_node_view(p_node_id)
	_add_event(
		"research",
		"知识研究完成",
		"「%s」的理论已经掌握；可检查工程化路径和实际能力消费方。" % view.get("display_name", p_node_id),
		"important",
		"auto_pause_project_completion",
		"knowledge-research:%s" % p_node_id
	)


func _on_knowledge_engineering_project_completed(p_node_id: String, p_project_id: String) -> void:
	var view: Dictionary = knowledge_system.get_node_view(p_node_id)
	var project_name := p_project_id
	for project_value in view.get("engineering_projects", []):
		var project: Dictionary = project_value
		if str(project.get("id", "")) == p_project_id:
			project_name = str(project.get("name", p_project_id))
			break
	_add_event(
		"engineering",
		"工程化完成",
		"「%s」完成，知识「%s」已经进入可应用状态。" % [project_name, view.get("display_name", p_node_id)],
		"important",
		"auto_pause_project_completion",
		"knowledge-engineering:%s:%s" % [p_node_id, p_project_id]
	)


func _on_knowledge_degraded(p_node_id: String, p_missing_factors: Array) -> void:
	var view: Dictionary = knowledge_system.get_node_view(p_node_id)
	_add_event(
		"knowledge",
		"知识发生退化",
		"「%s」失去传承条件：%s。" % [view.get("display_name", p_node_id), "、".join(p_missing_factors)],
		"critical",
		"auto_pause_critical",
		"knowledge-degraded:%s:event:%d" % [p_node_id, _next_event_id]
	)


func _on_region_operation_departed(p_operation_id: String, p_operation_type: String) -> void:
	var type_name := {
		"migration": "迁徙队",
		"transport": "运输队",
		"exploration": "勘探队",
		"capital_relocation": "迁都队",
	}.get(p_operation_type, p_operation_type) as String
	_add_event(
		"logistics",
		"%s已出发" % type_name,
		"人员和物资已进入在途状态。",
		"info",
		"",
		"region-departed:%s" % p_operation_id
	)


func _on_region_operation_arrived(p_operation_id: String, p_operation_type: String, p_zone_id: int) -> void:
	var type_name := {
		"migration": "迁徙队",
		"transport": "运输队",
		"exploration": "勘探队",
		"capital_relocation": "迁都队",
	}.get(p_operation_type, p_operation_type) as String
	_add_event(
		"logistics",
		"%s已抵达" % type_name,
		"区域行动已在区域 #%d 完成，人员与剩余物资已经结算。" % p_zone_id,
		"important",
		"auto_pause_arrival",
		"region-arrived:%s" % p_operation_id
	)


func update(p_dt: float) -> void:
	if paused or game_over or not game_started:
		return
	if settlement_system != null and settlement_system.capital_zone_id < 0:
		paused = true
		return
	if environment == null:
		return
	if p_dt <= 0.0:
		return
	if environment.has_collision():
		_end_game("天体发生碰撞，文明毁灭")
		return

	_simulation_accumulator += p_dt * time_scale / REAL_SECONDS_PER_GAME_DAY
	var substeps: int = 0
	while _simulation_accumulator + 1e-9 >= FIXED_SIMULATION_STEP_DAYS and substeps < MAX_SIMULATION_SUBSTEPS:
		_advance_simulation(FIXED_SIMULATION_STEP_DAYS)
		_simulation_accumulator -= FIXED_SIMULATION_STEP_DAYS
		substeps += 1
		if game_over or paused:
			# 自动暂停必须精确停在触发事件的固定步；恢复后不能补跑同一渲染帧的剩余时间。
			_simulation_accumulator = 0.0
			break
	_process_autosave()
	if substeps > 0:
		state_updated.emit()


func _advance_simulation(p_game_days_dt: float) -> void:
	var dehydrated: bool = false
	if decision_manager != null:
		dehydrated = (decision_manager.current_state == decision_manager.CivilizationState.DEHYDRATED)

	environment.time_scale = 1.0
	if astrodynamics != null:
		var astro_step: Dictionary = astrodynamics.update_step(
			p_game_days_dt, game_time, environment, scenario_manager,
			planet_zones, entities, knowledge_system, tech_tree
		)
		var victory_info: Dictionary = astro_step.get("triggered_victory", {})
		if not victory_info.is_empty():
			paused = true
			_add_event(
				"victory",
				str(victory_info.get("title", "文明终极丰碑达成")),
				str(victory_info.get("epilogue", "")),
				"critical",
				"",
				"grand-victory:%s" % str(victory_info.get("type", "victory"))
			)
			EventBus.game_paused.emit(true)
	scenario_manager.update(game_time, p_game_days_dt)
	if environment.has_collision():
		_end_game("天体发生碰撞，文明毁灭")
		return

	var stars_data: Array = environment.get_stars_data()
	var planet_position: Vector3 = environment.get_planet_position()
	if celestial_phenomena != null:
		var sky_step: Dictionary = celestial_phenomena.update(stars_data, planet_position, game_time)
		if bool(sky_step.get("changed", false)):
			var p_def: Dictionary = sky_step.get("definition", {})
			var p_id := str(sky_step.get("phenomenon_id", ""))
			if bool(sky_step.get("first_time", false)) and discovery_system != null and p_def.has("discovery"):
				var p_disc: Dictionary = p_def["discovery"]
				var target_nid := str(p_disc.get("node_id", ""))
				if not target_nid.is_empty():
					discovery_system.submit_contribution({
						"source_id": "phenomenon-first:%s" % p_id,
						"source_type": "phenomenon",
						"target_node_id": target_nid,
						"clue_strength": float(p_disc.get("clue", 0.2)),
						"evidence": (p_disc.get("evidence", {}) as Dictionary).duplicate(true),
						"tags": ["sky_phenomenon"],
					})
			if str(p_def.get("severity", "calm")) in ["warning", "critical"] and settlement_system != null and settlement_system.capital_zone_id >= 0:
				_add_event(
					"sky",
					"天象异动：%s" % str(p_def.get("name", p_id)),
					str(p_def.get("summary", "")),
					"critical" if str(p_def.get("severity", "")) == "critical" else "important",
					"auto_pause_critical" if p_id in ["tri_solar_inferno", "eternal_night", "tri_solar_syzygy"] else "",
					"sky-phenomenon:%s:day%d" % [p_id, int(floor(game_time))]
				)

	planet_zones.update(p_game_days_dt, 1.0, stars_data, planet_position)

	var avg_env: Dictionary = planet_zones.get_average_environment()
	var raw_env: Dictionary = environment.get_environment_params()

	var env_params: Dictionary = {
		"light_intensity": avg_env.get("light_intensity", raw_env.get("light_intensity", 0.0)),
		"heat_level": avg_env.get("light_intensity", 0.0) * 6.0,
		"temperature": avg_env.get("temperature", raw_env.get("temperature", -273.15)),
		"radiation": avg_env.get("radiation", raw_env.get("radiation", 0.0)),
		"stability": raw_env.get("stability", 0.0),
	}

	var hazard_step: Dictionary = {}
	if environmental_hazard_system != null:
		hazard_step = environmental_hazard_system.begin_step(
			game_time, p_game_days_dt, planet_zones, settlement_system, entities
		)
		if hazard_step.get("started", false):
			var started_hazard: Dictionary = hazard_step.get("started_hazard", {})
			var assessment: Dictionary = hazard_step.get("assessment", {})
			_add_event(
				"hazard",
				"区域环境危机开始",
				"%s正在威胁区域 %s；当前预案：%s。" % [
					assessment.get("dominant_cause", "极端环境"),
					", ".join((assessment.get("affected_zone_ids", []) as Array).map(func(zone_id): return "#%d" % int(zone_id))),
					environmental_hazard_system.get_response_plan_view(entities, settlement_system).get("priority_name", "尚未确认"),
				],
				"critical",
				"auto_pause_critical",
				"hazard-started:%s" % started_hazard.get("hazard_id", "")
			)
		entities.hazard_workforce_multiplier = environmental_hazard_system.get_workforce_multiplier(
			entities, settlement_system
		)
	else:
		entities.hazard_workforce_multiplier = 1.0

	var building_state_before: Dictionary = {}
	for building in entities.buildings:
		building_state_before[building.id] = {
			"under_construction": building.under_construction,
			"destroyed": building.destroyed,
		}
	entities.set_policy_effects(decision_manager.active_policies)
	entities.apply_technology_effects(tech_tree)
	_refresh_external_workforce_reservation()
	var resources_before: Dictionary = {}
	for resource_id in entities.resources:
		resources_before[resource_id] = entities.get_resource(str(resource_id))
	entities.update(env_params, planet_zones, p_game_days_dt, dehydrated)
	var destroyed_buildings := 0
	for building in entities.buildings:
		var previous: Dictionary = building_state_before.get(building.id, {})
		if previous.get("under_construction", false) and not building.under_construction:
			_add_event(
				"construction",
				"建筑完工",
				"%s已在区域 #%d 完工；只有配员、供能和投入品齐备时才会运行。" % [building.building_name, building.zone_id],
				"important",
				"auto_pause_project_completion",
				"building-completed:%d" % building.id
			)
		if not previous.get("destroyed", false) and building.destroyed:
			destroyed_buildings += 1
			_add_event(
				"damage",
				"设施损毁",
				"%s在区域 #%d 因环境损伤完全失效。" % [building.building_name, building.zone_id],
				"critical",
				"auto_pause_critical",
				"building-destroyed:%d" % building.id
			)
	_emit_food_production_guidance_event()
	if regional_logistics != null and settlement_system != null and settlement_system.capital_zone_id >= 0:
		regional_logistics.reconcile_after_simulation(resources_before, entities, entities.buildings)
	if region_movement_system != null:
		region_movement_system.update(
			p_game_days_dt, settlement_system, regional_logistics, entities,
			exploration_system, planet_zones, game_time + p_game_days_dt
		)
		_refresh_external_workforce_reservation()
	if settlement_system != null:
		var in_transit: int = region_movement_system.get_reserved_population() if region_movement_system != null else 0
		settlement_system.reconcile_population_total(entities.population.total, in_transit)
		settlement_system.refresh_known_environment(planet_zones, game_time + p_game_days_dt)
		_ensure_observed_zone_is_visible()
		if regional_logistics != null:
			settlement_system.refresh_settlement_status(regional_logistics, entities, knowledge_system, game_time + p_game_days_dt)
	if exploration_system != null:
		exploration_system.update_staleness(game_time + p_game_days_dt, settlement_system)

	_process_research_output(p_game_days_dt)
	_update_knowledge_evolution(game_time + p_game_days_dt, p_game_days_dt)
	_update_civilization_progression(p_game_days_dt)

	var exposure_report: Dictionary = {}
	if environmental_hazard_system != null:
		exposure_report = environmental_hazard_system.process_population_exposure(
			p_game_days_dt, planet_zones, settlement_system, entities
		)
	var stored_losses := _process_storage_damage(p_game_days_dt) if entities.population.stored_population > 0 else 0

	decision_manager.update_cooldowns(p_game_days_dt, 1.0)

	game_time += p_game_days_dt
	if environmental_hazard_system != null:
		var hazard_report: Dictionary = environmental_hazard_system.end_step(
			game_time, p_game_days_dt, exposure_report, stored_losses, destroyed_buildings
		)
		if not hazard_report.is_empty():
			_handle_hazard_report(hazard_report)
	_check_civilization_failure()
	_update_observation_systems(game_time, p_game_days_dt, env_params)


func _update_civilization_progression(p_game_days_dt: float) -> void:
	if civilization_objectives == null or civilization_events == null:
		return
	if settlement_system == null or settlement_system.capital_zone_id < 0:
		return
	_progression_accumulator += p_game_days_dt
	if _progression_accumulator < 0.5:
		return
	_progression_accumulator = 0.0
	var context: Dictionary = get_civilization_context()
	if context.is_empty():
		return
	civilization_objectives.advance(context, 0.5)
	var newly_completed: Array = civilization_objectives.update(context, game_time)
	for objective_id in newly_completed:
		var definition: Dictionary = civilization_objectives.get_definition(str(objective_id))
		entities.social_stability = clampf(entities.social_stability + 0.02, 0.0, 1.0)
		_add_event(
			"milestone",
			"阶段目标达成",
			"%s：%s。社会信心得到小幅提升。" % [
				definition.get("title", objective_id), definition.get("description", ""),
			],
			"important",
			"",
			"objective:%s" % str(objective_id)
		)
	var event_started: bool = civilization_events.evaluate(context, game_time)
	if event_started:
		var pending: Dictionary = civilization_events.get_pending_view()
		_add_event(
			"decision",
			"待决事件：%s" % str(pending.get("title", "社会抉择")),
			"%s 打开主界面「抉择」可查看选项与真实代价。" % str(pending.get("description", "")),
			"important",
			"",
			"civilization-event-pending:%s:day%.1f" % [
				str(pending.get("event_id", "")), game_time,
			]
		)


func _handle_hazard_report(p_report: Dictionary) -> void:
	var knowledge_result: Dictionary = {}
	var loss_vector: Dictionary = p_report.get("knowledge_loss_vector", {})
	if knowledge_inheritance != null and not loss_vector.is_empty():
		knowledge_result = knowledge_inheritance.apply_disaster_result(loss_vector)
		_sync_technology_effects_from_knowledge()
	var degraded_count := (knowledge_result.get("degraded_node_ids", []) as Array).size()
	_add_event(
		"hazard",
		"区域环境危机结束",
		"持续 %.1f 天；实际死亡 %d 人、损毁设施 %d 座、退化知识 %d 项。预案：%s。" % [
			p_report.get("elapsed_days", 0.0),
			p_report.get("casualties", 0),
			p_report.get("destroyed_buildings", 0),
			degraded_count,
			p_report.get("response_priority_name", "未确认预案"),
		],
		"critical" if int(p_report.get("casualties", 0)) > 0 or degraded_count > 0 else "important",
		"auto_pause_critical",
		"hazard-resolved:%s" % p_report.get("hazard_id", "")
	)


func _check_civilization_failure() -> void:
	if game_over or entities == null:
		return
	if entities.get_total_civilization_population() <= 0:
		_end_game("全部活动与脱水人口均已死亡，文明灭亡")


func _end_game(p_reason: String) -> void:
	if game_over:
		return
	if environmental_hazard_system != null:
		var final_report: Dictionary = environmental_hazard_system.force_resolve(game_time, p_reason)
		if not final_report.is_empty():
			_handle_hazard_report(final_report)
	game_over = true
	game_over_reason = p_reason
	paused = true
	_add_event(
		"game_over",
		"文明终结",
		p_reason,
		"critical",
		"",
		"game-over:%d" % _next_event_id
	)
	EventBus.game_paused.emit(true)
	EventBus.game_over.emit(p_reason)
	state_updated.emit()


func _emit_food_production_guidance_event() -> void:
	if opening_guidance == null:
		return
	for building in entities.buildings:
		if building.building_type != "algae_foraging" or building.destroyed or building.under_construction:
			continue
		if float(building.last_output_rate.get("food", 0.0)) > 0.0:
			opening_guidance.handle_domain_event("food_production_started", {"source_id": "food-production:%d" % building.id})
			return


func _ensure_observed_zone_is_visible() -> void:
	if settlement_system == null or settlement_system.capital_zone_id < 0:
		return
	if settlement_system.is_zone_visible(observed_zone_id) or settlement_system.visible_zone_ids.is_empty():
		return
	observed_zone_id = (
		settlement_system.capital_zone_id
		if settlement_system.is_zone_visible(settlement_system.capital_zone_id)
		else settlement_system.visible_zone_ids[0]
	)


func _process_autosave() -> void:
	var interval_days: int = int(_runtime_settings.get("auto_save_interval_days", 100))
	if interval_days <= 0:
		return
	var previous_autosave_day := last_autosave_day
	var autosave_anchor_day := maxi(0, previous_autosave_day)
	var due_day := autosave_anchor_day + interval_days
	if game_time + 1e-9 < float(due_day):
		return
	last_autosave_day = maxi(due_day, int(floor(game_time + 1e-6)))
	if not SaveManager.save_game(self, "自动存档_Day%d" % last_autosave_day, universe_name):
		last_autosave_day = previous_autosave_day


func _process_research_output(p_game_days_dt: float) -> void:
	var dehydrated: bool = false
	if decision_manager != null:
		dehydrated = (decision_manager.current_state == decision_manager.CivilizationState.DEHYDRATED)
	var dehydrate_mult: float = _research_config.get("dehydrate_multiplier", 0.1) if dehydrated else 1.0
	var policy_research_mult: float = 1.0
	if decision_manager != null:
		if "rationing" in decision_manager.active_policies:
			policy_research_mult *= 0.9
	dehydrate_mult *= policy_research_mult
	var pop_divisor: float = _research_config.get("basic_population_divisor", 500.0)
	var institute_output: float = _research_config.get("institute_output_per_day", 1.0)
	var lab_output: float = _research_config.get("laboratory_output_per_day", 2.0)
	var academy_output: float = _research_config.get("academy_output_per_day", 1.0)
	var alpha: float = _research_config.get("ema_alpha", 0.05)
	var auto_mult: float = _research_config.get("automation_multiplier", 1.3)

	var frame_output: Dictionary = {
		"basic": 0.0,
		"applied": 0.0,
		"theoretical": 0.0,
	}

	# 基础科研：人口产出
	var pop: float = entities.get_resource("population")
	var basic_rate: float = pop / pop_divisor
	var basic_output: float = basic_rate * dehydrate_mult * p_game_days_dt
	tech_tree.produce_research("basic", basic_output)
	frame_output["basic"] = basic_rate * dehydrate_mult

	# 研究院产出
	var institutes: Array = entities.get_buildings_by_type("research_institute")
	for inst in institutes:
		var building = inst
		var output_rate: float = entities.get_research_building_rate(building, institute_output)
		frame_output["basic"] = frame_output["basic"] + output_rate
		tech_tree.produce_research("basic", output_rate * p_game_days_dt)

	# 实验室产出（兼产少量理论科研洞察，支撑中期动力学与计算突破）
	var labs: Array = entities.get_buildings_by_type("laboratory")
	for lab_item in labs:
		var building = lab_item
		var output_rate: float = entities.get_research_building_rate(building, lab_output)
		frame_output["applied"] = frame_output["applied"] + output_rate
		tech_tree.produce_research("applied", output_rate * p_game_days_dt)
		var lab_theory_rate: float = entities.get_research_building_rate(building, 0.25)
		frame_output["theoretical"] = frame_output["theoretical"] + lab_theory_rate
		tech_tree.produce_research("theoretical", lab_theory_rate * p_game_days_dt)
	# 无电实验工坊产出较低的应用科研，保证电力科技之前存在可行设施
	var field_lab_output: float = _research_config.get("field_laboratory_output_per_day", 0.8)
	for field_item in entities.get_buildings_by_type("field_laboratory"):
		var field_rate: float = entities.get_research_building_rate(field_item, field_lab_output)
		frame_output["applied"] = frame_output["applied"] + field_rate
		tech_tree.produce_research("applied", field_rate * p_game_days_dt)
	# 天文观测站产出天体物理理论科研，避免知识院解锁前的理论断档
	var obs_theory_output: float = _research_config.get("observatory_theory_output_per_day", 0.65)
	for obs_item in entities.get_buildings_by_type("observatory_station"):
		var obs_rate: float = entities.get_research_building_rate(obs_item, obs_theory_output)
		frame_output["theoretical"] = frame_output["theoretical"] + obs_rate
		tech_tree.produce_research("theoretical", obs_rate * p_game_days_dt)

	# 科学院产出
	var academies: Array = entities.get_buildings_by_type("academy")
	for acad_item in academies:
		var building = acad_item
		var output_rate: float = entities.get_research_building_rate(building, academy_output)
		frame_output["theoretical"] = frame_output["theoretical"] + output_rate
		tech_tree.produce_research("theoretical", output_rate * p_game_days_dt)

	if research_project_system != null:
		research_project_system.update_day(p_game_days_dt, frame_output, entities)
	if engineering_project_system != null:
		engineering_project_system.update_day(p_game_days_dt, frame_output, entities)
	_refresh_external_workforce_reservation()

	# EMA 平滑
	var step_alpha: float = clampf(alpha * p_game_days_dt, 0.0, 1.0)
	for rtype in frame_output:
		research_output_rate[rtype] = (
			step_alpha * frame_output[rtype]
			+ (1.0 - step_alpha) * research_output_rate[rtype]
		)

	# 自动化科技解锁
	if tech_tree.researching_tech_id.is_empty():
		var auto_node = tech_tree.get_node("automation")
		if auto_node != null and auto_node.unlocked and entities.population.automation_multiplier < auto_mult:
			entities.population.automation_multiplier = auto_mult


func _update_knowledge_evolution(p_game_day: float, p_delta_days: float) -> void:
	if knowledge_system == null:
		return
	knowledge_policy_system.update_day(p_delta_days)
	_refresh_external_workforce_reservation()
	var active_building_types: Array[String] = []
	for building in entities.buildings:
		if building.active and not building.destroyed and not building.under_construction and building.building_type not in active_building_types:
			active_building_types.append(building.building_type)
	discovery_system.update_day(p_game_day, p_delta_days, {"active_building_types": active_building_types})
	var teaching_results: Array = education_system.update_day(p_delta_days, {"entities": entities})
	if opening_guidance != null:
		for teaching_result_value in teaching_results:
			var teaching_result: Dictionary = teaching_result_value
			opening_guidance.handle_domain_event("teaching_plan_progressed", {
				"source_id": "teaching-progress:%s" % str(teaching_result.get("plan_id", "")),
			})
	var retention_context: Dictionary = knowledge_policy_system.get_retention_context()
	var teaching_workers: int = education_system.get_running_workers()
	retention_context["education_coverage"] = clampf(
		float(retention_context.get("education_coverage", 0.0))
		+ float(teaching_workers) / maxf(1.0, float(entities.population.total)),
		0.0, 1.0
	)
	knowledge_inheritance.update_day(p_game_day, retention_context)


func _process_storage_damage(p_game_days_dt: float) -> int:
	var pop = entities.population
	var sdc: Dictionary = _storage_damage_config
	var total_losses := 0

	var active_storage_buildings: Array = []
	for b in entities.buildings:
		var building = b
		if (
			building.active
			and not building.destroyed
			and not building.under_construction
			and building.storage_capacity > 0
			and building.last_run_ratio > 0.0
		):
			active_storage_buildings.append(building)

	if active_storage_buildings.is_empty() and pop.stored_population > 0:
		total_losses = pop.stored_population
		pop.stored_population = 0
		pop.stored_loss_accumulator = 0.0
		return total_losses

	var total_stored: int = pop.stored_population
	if total_stored <= 0:
		return 0

	var total_capacity: int = 0
	for b in active_storage_buildings:
		var building = b
		total_capacity += int(floor(float(building.storage_capacity) * building.last_run_ratio))
	if total_capacity <= 0:
		total_losses = pop.stored_population
		pop.stored_population = 0
		pop.stored_loss_accumulator = 0.0
		return total_losses

	var weighted_loss_rate: float = 0.0

	var ext_cold: float = sdc.get("extreme_cold_threshold", -80.0)
	var ext_heat: float = sdc.get("extreme_heat_threshold", 100.0)
	var ext_base: float = sdc.get("extreme_base_loss_rate", 0.005)
	var ext_coeff: float = sdc.get("extreme_excess_coefficient", 0.04)
	var mild_cold: float = sdc.get("mild_cold_threshold", -10.0)
	var mild_heat: float = sdc.get("mild_heat_threshold", 60.0)
	var mild_coeff: float = sdc.get("mild_loss_coefficient", 0.002)
	var rad_high: float = sdc.get("radiation_high_threshold", 5.0)
	var rad_low: float = sdc.get("radiation_low_threshold", 2.0)
	var rad_high_base: float = sdc.get("radiation_high_base_rate", 0.003)
	var rad_high_coeff: float = sdc.get("radiation_high_excess_coefficient", 0.02)
	var rad_low_coeff: float = sdc.get("radiation_low_coefficient", 0.001)

	for b in active_storage_buildings:
		var building = b
		if total_capacity <= 0:
			break
		var effective_capacity := int(floor(float(building.storage_capacity) * building.last_run_ratio))
		var fraction: float = float(effective_capacity) / float(total_capacity)
		if building.zone_id < 0:
			continue

		var zone = planet_zones.get_zone(building.zone_id)
		if zone == null:
			continue

		var loss_rate: float = 0.0
		if zone.temperature < ext_cold:
			var excess: float = (ext_cold - zone.temperature) / 100.0
			loss_rate += ext_base + excess * ext_coeff
		elif zone.temperature > ext_heat:
			var excess: float = (zone.temperature - ext_heat) / 100.0
			loss_rate += ext_base + excess * ext_coeff
		elif zone.temperature < mild_cold:
			var factor: float = (mild_cold - zone.temperature) / 70.0
			loss_rate += factor * mild_coeff
		elif zone.temperature > mild_heat:
			var factor: float = (zone.temperature - mild_heat) / 40.0
			loss_rate += factor * mild_coeff

		if zone.radiation > rad_high:
			var excess: float = (zone.radiation - rad_high) / 10.0
			loss_rate += rad_high_base + excess * rad_high_coeff
		elif zone.radiation > rad_low:
			var factor: float = (zone.radiation - rad_low) / 3.0
			loss_rate += factor * rad_low_coeff
		var protection: Dictionary = entities.get_zone_protection(building.zone_id)
		loss_rate *= 1.0 - maxf(float(protection.get("environment", 0.0)), float(protection.get("radiation", 0.0)))
		weighted_loss_rate += fraction * maxf(0.0, loss_rate)

	if weighted_loss_rate > 0.0:
		var effective_stored: float = maxf(0.0, float(pop.stored_population) - pop.stored_loss_accumulator)
		pop.stored_loss_accumulator += effective_stored * (1.0 - exp(-weighted_loss_rate * p_game_days_dt))
		var stored_loss: int = mini(pop.stored_population, int(pop.stored_loss_accumulator))
		if stored_loss > 0:
			pop.stored_population -= stored_loss
			pop.stored_loss_accumulator -= stored_loss
			total_losses += stored_loss
	return total_losses


func _init_zone_temperatures() -> void:
	var stars_data: Array = environment.get_stars_data()
	var planet_position: Vector3 = environment.get_planet_position()
	planet_zones.initialize_temperatures(stars_data, planet_position)


func get_state() -> Dictionary:
	if environment == null:
		return {"game_started": false}

	var avg_env: Dictionary = planet_zones.get_average_environment()
	var raw_env: Dictionary = environment.get_environment_params()

	var stars_render_data: Array = []
	for star in environment.stars:
		var s = star
		var trail_data: Array = []
		for t in s.trail:
			var tv: Vector3 = t as Vector3
			trail_data.append({"x": tv.x, "y": tv.y, "z": tv.z})
		stars_render_data.append({
			"position": {"x": s.position.x, "y": s.position.y, "z": s.position.z},
			"velocity": {"x": s.velocity.x, "y": s.velocity.y, "z": s.velocity.z},
			"color": s.color,
			"radius": s.radius,
			"mass": s.mass,
			"is_planet": s.is_planet,
			"trail": trail_data,
		})

	var result: Dictionary
	result = {
		"game_time": game_time,
		"paused": paused,
		"game_over": game_over,
		"game_over_reason": game_over_reason,
		"game_started": game_started,
		"universe_name": universe_name,
		"observed_zone_id": observed_zone_id,
		"research_output_rate": research_output_rate.duplicate(),
		"environment": {
			"stars": stars_render_data,
			"params": {
				"light_intensity": avg_env.get("light_intensity", 0.0),
				"heat_level": avg_env.get("light_intensity", 0.0) * 6.0,
				"temperature": avg_env.get("temperature", -273.15),
				"radiation": avg_env.get("radiation", 0.0),
				"stability": raw_env.get("stability", 0.0),
			},
		},
		"entities": entities.get_state(),
		"technology": tech_tree.get_state(),
		"knowledge": knowledge_system.get_state(),
		"research_projects": research_project_system.get_state(),
		"engineering_projects": engineering_project_system.get_state(),
		"discoveries": discovery_system.get_state(),
		"inheritance": knowledge_inheritance.get_state(),
		"knowledge_policy": knowledge_policy_system.get_state(),
		"education": education_system.get_state(),
		"preservation_plan": preservation_allocator.get_state(),
		"settlement": settlement_system.get_state(),
		"regional_logistics": regional_logistics.get_state(),
		"region_operations": region_movement_system.get_state(),
		"exploration": exploration_system.get_state(),
		"opening_guidance": opening_guidance.get_state(),
		"decision": decision_manager.get_state(),
		"planet_zones": {
			"rotation_angle": planet_zones.rotation_angle,
			"rotation_speed": planet_zones.rotation_speed,
			"zones_summary": get_public_zone_summaries(),
		},
		"scenario": scenario_manager.get_rule_state(game_time),
		"hazard_forecast": hazard_forecast_service.get_public_snapshot(),
		"environmental_hazards": environmental_hazard_system.get_public_state(entities, settlement_system),
		"civilization_objectives": get_objectives_view(),
		"civilization_event": get_pending_civilization_event(),
		"celestial_phenomena": celestial_phenomena.get_public_view(can_access_starmap()) if celestial_phenomena != null else {},
		"visible_ruins": get_visible_ruin_markers(),
		"astrodynamics": astrodynamics.get_public_view(entities, planet_zones, satellite_network, knowledge_system, tech_tree, developer_mode) if astrodynamics != null else {},
		"survival_compass": get_survival_compass_view(),
		"recent_events": get_recent_events(20),
	}
	return result


func to_dict() -> Dictionary:
	var stars_data: Array = []
	for star in environment.stars:
		var s = star
		stars_data.append({
			"mass": s.mass,
			"position": {"x": s.position.x, "y": s.position.y, "z": s.position.z},
			"velocity": {"x": s.velocity.x, "y": s.velocity.y, "z": s.velocity.z},
			"color": {"r": s.color.r, "g": s.color.g, "b": s.color.b, "a": s.color.a},
			"radius": s.radius,
			"is_planet": s.is_planet,
			"trail": s.trail.map(func(point: Vector3): return {"x": point.x, "y": point.y, "z": point.z}),
		})

	var result: Dictionary
	result = {
		"schema_version": SAVE_SCHEMA_VERSION,
		"time": game_time,
		"paused": paused,
		"game_over": game_over,
		"game_over_reason": game_over_reason,
		"universe_name": universe_name,
		"observed_zone_id": observed_zone_id,
		"stars": stars_data,
		"entities": entities.get_state(),
		"technology": tech_tree.get_state(),
		"knowledge": knowledge_system.get_state(),
		"research_projects": research_project_system.get_state(),
		"engineering_projects": engineering_project_system.get_state(),
		"discoveries": discovery_system.get_state(),
		"inheritance": knowledge_inheritance.get_state(),
		"knowledge_policy": knowledge_policy_system.get_state(),
		"education": education_system.get_state(),
		"preservation_plan": preservation_allocator.get_state(),
		"settlement": settlement_system.get_state(),
		"regional_logistics": regional_logistics.get_state(),
		"region_operations": region_movement_system.get_state(),
		"exploration": exploration_system.get_state(),
		"opening_guidance": opening_guidance.get_state(),
		"decision": decision_manager.get_state(),
		"planet_zones": planet_zones.get_state(),
		"time_scale": time_scale,
		"simulation_accumulator": _simulation_accumulator,
		"last_autosave_day": last_autosave_day,
		"research_output_rate": research_output_rate.duplicate(),
		"config": config.duplicate(true),
		"rng_state": str(environment.rng.state),
		"scenario": scenario_manager.get_state(),
		"observation_network": observation_network.get_state(),
		"satellite_network": satellite_network.get_state(),
		"hazard_forecasts": hazard_forecast_service.get_state(),
		"environmental_hazards": environmental_hazard_system.get_state(),
		"civilization_objectives": civilization_objectives.get_state(),
		"civilization_events": civilization_events.get_state(),
		"celestial_phenomena": celestial_phenomena.get_state(),
		"ruin_archaeology": ruin_archaeology.get_state(),
		"astrodynamics": astrodynamics.get_state(),
		"event_log": {
			"state_version": 1,
			"next_event_id": _next_event_id,
			"last_forecast_event_id": _last_forecast_event_id,
			"entries": event_log.duplicate(true),
		},
	}
	return result


func validate_serialized_state(data) -> bool:
	if not data is Dictionary or int(data.get("schema_version", -1)) != SAVE_SCHEMA_VERSION:
		return false
	for required_section in [
		"entities", "technology", "knowledge", "research_projects", "engineering_projects",
		"discoveries", "inheritance", "knowledge_policy", "education", "preservation_plan",
		"settlement", "regional_logistics", "region_operations", "exploration", "opening_guidance",
		"decision", "planet_zones", "config", "research_output_rate", "scenario",
		"observation_network", "satellite_network", "hazard_forecasts",
		"environmental_hazards", "civilization_objectives", "civilization_events",
		"celestial_phenomena", "ruin_archaeology", "astrodynamics", "event_log",
	]:
		if not data.get(required_section, null) is Dictionary:
			return false
	for required_value in [
		"time", "paused", "game_over", "game_over_reason", "universe_name", "observed_zone_id", "time_scale",
		"simulation_accumulator", "last_autosave_day", "rng_state",
	]:
		if not data.has(required_value):
			return false
	if not data.get("stars", []) is Array or data.get("stars", []).is_empty():
		return false
	for star_data in data.get("stars", []):
		if not star_data is Dictionary:
			return false
		if not star_data.get("position", null) is Dictionary:
			return false
		if not star_data.get("velocity", null) is Dictionary:
			return false
		if not star_data.get("color", null) is Dictionary:
			return false
		if not star_data.get("trail", null) is Array:
			return false
		for star_value in ["mass", "radius", "is_planet"]:
			if not star_data.has(star_value):
				return false
		for vector_data in [star_data["position"], star_data["velocity"]]:
			for axis in ["x", "y", "z"]:
				if not vector_data.has(axis):
					return false
		for channel in ["r", "g", "b", "a"]:
			if not star_data["color"].has(channel):
				return false
		for point_data in star_data["trail"]:
			if not point_data is Dictionary or not point_data.has("x") or not point_data.has("y") or not point_data.has("z"):
				return false
	var entities_data = data.get("entities", null)
	if not entities_data is Dictionary:
		return false
	if not entities_data.get("resources", null) is Dictionary:
		return false
	if not entities_data.get("population", null) is Dictionary:
		return false
	if not entities_data.get("buildings", null) is Array:
		return false
	if (
		not entities_data.has("power_priority_mode")
		or not entities_data.has("power_priority_days_remaining")
	):
		return false
	for building_data in entities_data.get("buildings", []):
		if not building_data is Dictionary:
			return false
		if not building_data.get("per_worker_output", {}) is Dictionary or not building_data.get("consumption", {}) is Dictionary:
			return false
	var technology_data = data.get("technology", null)
	if not technology_data is Dictionary:
		return false
	if not technology_data.get("unlocked", []) is Array or not technology_data.get("researching", []) is Array:
		return false
	if not technology_data.get("research_points", {}) is Dictionary or not technology_data.get("research_progress", {}) is Dictionary:
		return false
	var zones_data = data.get("planet_zones", null)
	if (
		not zones_data is Dictionary
		or int(zones_data.get("climate_model_version", -1)) != PlanetZoneManagerScript.CLIMATE_MODEL_VERSION
		or not zones_data.get("zones", null) is Array
		or zones_data["zones"].size() != PlanetZoneManagerScript.TOTAL_ZONES
	):
		return false
	for climate_value in [
		"rotation_angle", "rotation_speed", "light_norm_divisor", "dark_side_scatter",
		"reference_mean_insolation", "climate_calibration_offset_c",
	]:
		if not zones_data.has(climate_value):
			return false
	for zone_data in zones_data.get("zones", []):
		if not zone_data is Dictionary:
			return false
		if (
			not zone_data.get("building_ids", null) is Array
			or not zone_data.get("resource_deposits", null) is Dictionary
			or not zone_data.has("air_temperature")
			or not zone_data.has("nitrogen_gas_fraction")
			or not zone_data.has("oxygen_gas_fraction")
		):
			return false
		for zone_value in [
			"zone_id", "terrain_type", "temperature", "radiation", "light_intensity",
			"fertility", "algae_density",
		]:
			if not zone_data.has(zone_value):
				return false
	var decision_data = data.get("decision", null)
	if not decision_data is Dictionary:
		return false
	if (
		not decision_data.get("active_policies", []) is Array
		or not decision_data.get("cooldowns", {}) is Dictionary
		or not decision_data.get("enacted_history", []) is Array
	):
		return false
	for section in ["simulation", "environment", "research", "storage_damage", "damage_rates", "dehydrate", "population"]:
		if not data["config"].get(section, null) is Dictionary:
			return false
	if not ScenarioManagerScript.new().validate_state(data["scenario"]):
		return false
	if (
		int(data["research_projects"].get("state_version", -1)) != ResearchProjectSystemScript.STATE_VERSION
		or int(data["engineering_projects"].get("state_version", -1)) != EngineeringProjectSystemScript.STATE_VERSION
		or int(data["education"].get("state_version", -1)) != EducationSystemScript.STATE_VERSION
	):
		return false
	if int(data["environmental_hazards"].get("state_version", -1)) != EnvironmentalHazardSystemScript.STATE_VERSION:
		return false
	if int(data["civilization_objectives"].get("state_version", -1)) != CivilizationObjectivesScript.STATE_VERSION:
		return false
	if int(data["civilization_events"].get("state_version", -1)) != CivilizationEventSystemScript.STATE_VERSION:
		return false
	if (
		int(data["celestial_phenomena"].get("state_version", -1)) != CelestialPhenomenonSystemScript.STATE_VERSION
		or not data["celestial_phenomena"].get("witnessed_ids", null) is Array
		or not data["celestial_phenomena"].get("phenomenon_history", null) is Array
		or int(data["ruin_archaeology"].get("state_version", -1)) != RuinArchaeologySystemScript.STATE_VERSION
		or not data["ruin_archaeology"].get("ruins_by_zone", null) is Dictionary
		or not data["ruin_archaeology"].get("deciphered_chronicles", null) is Array
		or int(data["astrodynamics"].get("state_version", -1)) != AstrodynamicsSystemScript.STATE_VERSION
		or not data["astrodynamics"].get("current_thrust_vector", null) is Dictionary
		or not data["astrodynamics"].get("launched_satellite_orbits", null) is Array
	):
		return false
	if (
		not data["civilization_objectives"].get("completed_ids", null) is Array
		or not data["civilization_objectives"].get("completion_days", null) is Dictionary
		or not data["civilization_objectives"].has("current_objective_id")
		or not data["civilization_objectives"].has("food_security_streak")
		or not data["civilization_events"].get("pending", null) is Dictionary
		or not data["civilization_events"].get("triggered_ids", null) is Array
		or not data["civilization_events"].get("triggered_days", null) is Dictionary
		or not data["civilization_events"].get("history", null) is Array
		or not data["civilization_events"].has("last_event_day")
	):
		return false
	for hazard_key in [
		"active_hazard", "response_plan", "completed_reports", "regional_loss_accumulators",
		"latest_assessment", "latest_exposure", "next_hazard_number", "next_plan_number",
	]:
		if not data["environmental_hazards"].has(hazard_key):
			return false
	var event_data: Dictionary = data["event_log"]
	if (
		int(event_data.get("state_version", -1)) != 1
		or not event_data.get("entries", null) is Array
		or not event_data.has("next_event_id")
		or not event_data.has("last_forecast_event_id")
	):
		return false
	for event_value in event_data["entries"]:
		if not event_value is Dictionary:
			return false
		for event_key in ["event_id", "game_day", "category", "title", "detail", "severity", "source_id"]:
			if not event_value.has(event_key):
				return false
	if not data["knowledge"].get("nodes", null) is Dictionary:
		return false
	if (
		(not data["observed_zone_id"] is int and not data["observed_zone_id"] is float)
		or not is_equal_approx(float(data["observed_zone_id"]), floor(float(data["observed_zone_id"])))
		or int(data["observed_zone_id"]) < 0
		or int(data["observed_zone_id"]) >= PlanetZoneManagerScript.TOTAL_ZONES
	):
		return false
	if not _validate_regional_serialized_sections(data):
		return false
	return true


func _validate_regional_serialized_sections(p_data: Dictionary) -> bool:
	var settlement_data: Dictionary = p_data["settlement"]
	if not settlement_data.get("zone_knowledge", null) is Dictionary:
		return false
	if not settlement_data.get("region_population", null) is Dictionary or not settlement_data.get("settlements", null) is Dictionary:
		return false
	if not settlement_data.get("candidate_views", []) is Array or not settlement_data.get("visible_zone_ids", []) is Array:
		return false
	if settlement_data["zone_knowledge"].size() != PlanetZoneManagerScript.TOTAL_ZONES:
		return false
	if int(settlement_data.get("state_version", -1)) != SettlementSystemScript.STATE_VERSION:
		return false
	var capital_value = settlement_data.get("capital_zone_id", -1)
	if (not capital_value is int and not capital_value is float) or not is_equal_approx(float(capital_value), floor(float(capital_value))):
		return false
	if int(capital_value) < -1 or int(capital_value) >= PlanetZoneManagerScript.TOTAL_ZONES:
		return false
	var expected_population_entries := PlanetZoneManagerScript.TOTAL_ZONES + (1 if int(capital_value) < 0 else 0)
	if settlement_data["region_population"].size() != expected_population_entries:
		return false
	for record in settlement_data["zone_knowledge"].values():
		if (
			not record is Dictionary
			or not record.get("public_data", null) is Dictionary
			or not record.has("knowledge_level")
			or not record.has("live_visible")
		):
			return false
	var logistics_data: Dictionary = p_data["regional_logistics"]
	for key in ["local_inventories", "operation_reserves", "network_connections"]:
		if not logistics_data.get(key, null) is Dictionary:
			return false
	for inventory in logistics_data["local_inventories"].values():
		if not inventory is Dictionary:
			return false
	var operation_data: Dictionary = p_data["region_operations"]
	if not operation_data.get("operations", null) is Dictionary:
		return false
	for operation in operation_data["operations"].values():
		if not operation is Dictionary or not operation.get("route", null) is Array or not operation.get("cargo", null) is Dictionary:
			return false
	if not p_data["exploration"].get("survey_log", null) is Array:
		return false
	var guidance_data: Dictionary = p_data["opening_guidance"]
	if int(guidance_data.get("guidance_version", -1)) != OpeningGuidanceControllerScript.GUIDANCE_VERSION:
		return false
	for key in ["completed_task_ids", "skipped_task_ids", "dismissed_hint_ids", "handbook_seen_concept_ids", "processed_source_ids"]:
		if not guidance_data.get(key, null) is Array:
			return false
	if not guidance_data.get("deferred_task_reasons", null) is Dictionary:
		return false
	return true


func from_dict(data: Dictionary) -> bool:
	if not validate_serialized_state(data):
		return false
	reset()
	game_time = float(data["time"])
	paused = bool(data["paused"])
	game_over = bool(data["game_over"])
	game_over_reason = str(data["game_over_reason"])
	universe_name = str(data["universe_name"])
	observed_zone_id = int(data["observed_zone_id"])
	game_started = true
	time_scale = clampf(float(data["time_scale"]), 0.1, 20.0)
	_simulation_accumulator = clampf(float(data["simulation_accumulator"]), 0.0, FIXED_SIMULATION_STEP_DAYS)
	last_autosave_day = int(data["last_autosave_day"])
	var saved_rates: Dictionary = data["research_output_rate"]
	for research_type in research_output_rate:
		research_output_rate[research_type] = maxf(0.0, float(saved_rates.get(research_type, 0.0)))

	config = (data["config"] as Dictionary).duplicate(true)
	_env_config = config.get("environment", {})
	_research_config = config.get("research", {})
	_storage_damage_config = config.get("storage_damage", {})
	var sim_config: Dictionary = config.get("simulation", {})
	_time_scale_min = sim_config.get("time_scale_min", 0.1)
	_time_scale_max = sim_config.get("time_scale_max", 20.0)
	time_scale = clampf(time_scale, _time_scale_min, _time_scale_max)

	environment = ThreeBodySimScript.new()
	environment.stars.clear()

	var stars_data: Array = data["stars"]
	for sd in stars_data:
		var s: Dictionary = sd
		var pos: Dictionary = s["position"]
		var vel: Dictionary = s["velocity"]
		var col: Dictionary = s["color"]
		var StarDataClass = ThreeBodySimScript.StarData
		var star = StarDataClass.new(
			float(s["mass"]),
			Vector3(float(pos["x"]), float(pos["y"]), float(pos["z"])),
			Vector3(float(vel["x"]), float(vel["y"]), float(vel["z"])),
			Color(float(col["r"]), float(col["g"]), float(col["b"]), float(col["a"])),
			float(s["radius"]),
			bool(s["is_planet"]),
		)
		for point_data in s["trail"]:
			var point: Dictionary = point_data
			star.trail.append(Vector3(float(point["x"]), float(point["y"]), float(point["z"])))
		environment.stars.append(star)

	environment.time_scale = 1.0
	environment.rng.state = int(str(data["rng_state"]))

	scenario_manager = ScenarioManagerScript.new()
	if not scenario_manager.load_state(data["scenario"], environment, game_time):
		return false
	_connect_scenario_signals()

	entities = EntityManagerScript.new(config)
	entities.load_state(data["entities"])

	tech_tree = TechTreeScript.new(config)
	tech_tree.load_state(data["technology"])
	_connect_tech_tree_signals()
	if not _initialize_knowledge_systems() or not knowledge_system.load_state(data["knowledge"]):
		return false
	if not research_project_system.load_state(data["research_projects"]):
		return false
	if not engineering_project_system.load_state(data["engineering_projects"]):
		return false
	if not discovery_system.load_state(data["discoveries"]):
		return false
	if not knowledge_inheritance.load_state(data["inheritance"]):
		return false
	if not knowledge_policy_system.load_state(data["knowledge_policy"]):
		return false
	if not education_system.load_state(data["education"]):
		return false
	if not preservation_allocator.load_state(data["preservation_plan"]):
		return false
	_sync_technology_effects_from_knowledge()

	decision_manager = DecisionManagerScript.new(config)
	decision_manager.load_state(data["decision"])

	planet_zones = PlanetZoneManagerScript.new(_env_config)
	if not planet_zones.load_state(data["planet_zones"]):
		return false
	settlement_system = SettlementSystemScript.new()
	if not settlement_system.load_state(data["settlement"]):
		return false
	regional_logistics = RegionalLogisticsSystemScript.new()
	if not regional_logistics.load_state(data["regional_logistics"]):
		return false
	region_movement_system = RegionMovementSystemScript.new()
	if not region_movement_system.load_state(data["region_operations"]):
		return false
	_connect_regional_signals()
	exploration_system = ExplorationSystemScript.new()
	if not exploration_system.load_state(data["exploration"]):
		return false
	opening_guidance = OpeningGuidanceControllerScript.new()
	if not opening_guidance.initialize(int(data["opening_guidance"]["mode"]), data["opening_guidance"]):
		return false
	if settlement_system.capital_zone_id < 0:
		paused = true
	observation_network = ObservationNetworkScript.new()
	observation_network.load_state(data["observation_network"])
	satellite_network = SatelliteNetworkScript.new()
	satellite_network.load_state(data["satellite_network"])
	hazard_forecast_service = HazardForecastServiceScript.new()
	hazard_forecast_service.load_state(data["hazard_forecasts"])
	environmental_hazard_system = EnvironmentalHazardSystemScript.new()
	if not environmental_hazard_system.load_state(data["environmental_hazards"]):
		return false
	civilization_objectives = CivilizationObjectivesScript.new()
	if not civilization_objectives.load_state(data["civilization_objectives"]):
		return false
	civilization_events = CivilizationEventSystemScript.new()
	if not civilization_events.load_state(data["civilization_events"]):
		return false
	celestial_phenomena = CelestialPhenomenonSystemScript.new()
	if not celestial_phenomena.load_state(data["celestial_phenomena"]):
		return false
	ruin_archaeology = RuinArchaeologySystemScript.new()
	if not ruin_archaeology.load_state(data["ruin_archaeology"]):
		return false
	astrodynamics = AstrodynamicsSystemScript.new()
	if not astrodynamics.load_state(data["astrodynamics"]):
		return false
	environment.planet_thrust_acceleration = astrodynamics.current_thrust_vector
	_progression_accumulator = 0.0
	var saved_event_log: Dictionary = data["event_log"]
	event_log = (saved_event_log["entries"] as Array).duplicate(true)
	_next_event_id = maxi(1, int(saved_event_log["next_event_id"]))
	_last_forecast_event_id = str(saved_event_log["last_forecast_event_id"])
	_refresh_external_workforce_reservation()
	entities.apply_technology_effects(tech_tree)
	entities.enforce_population_invariants()
	return true


func _default_config() -> Dictionary:
	var result: Dictionary
	result = {
		"simulation": {"time_scale_min": 0.1, "time_scale_max": 20.0},
		"environment": {
			"rotation_speed": 15.0, "dark_side_scatter": 0.05,
			"target_start_temp": 20.0, "target_peak_light": 0.85,
			"surface_response_rate": 0.08, "air_surface_exchange_rate": 0.24,
			"atmosphere_diffusion_rate": 0.38, "surface_diffusion_rate": 0.035,
			"atmosphere_redistribution": 0.82, "greenhouse_warming_c": 33.0,
			"condensation_rate": 0.35, "evaporation_rate": 0.12,
		},
		"research": {
			"basic_population_divisor": 500.0, "institute_output_per_day": 1.0,
			"laboratory_output_per_day": 2.0, "academy_output_per_day": 1.0,
			"dehydrate_multiplier": 0.1, "ema_alpha": 0.05, "automation_multiplier": 1.3,
		},
		"storage_damage": {
			"extreme_cold_threshold": -80, "extreme_heat_threshold": 100,
			"extreme_base_loss_rate": 0.005, "extreme_excess_coefficient": 0.04,
			"mild_cold_threshold": -10, "mild_heat_threshold": 60,
			"mild_loss_coefficient": 0.002,
			"radiation_high_threshold": 5, "radiation_low_threshold": 2,
			"radiation_high_base_rate": 0.003, "radiation_high_excess_coefficient": 0.02,
			"radiation_low_coefficient": 0.001,
			"exposed_extreme_loss_rate": 0.1, "exposed_harsh_loss_rate": 0.02,
			"exposed_radiation_high_rate": 0.05, "exposed_radiation_low_rate": 0.01,
		},
		"damage_rates": {
			"heat_damage_coefficient": 0.02,
			"cold_damage_coefficient": 0.01,
			"radiation_damage_coefficient": 0.03,
		},
		"dehydrate": {
			"output_multiplier": 0.1,
			"exempt_types": ["storage_vault", "large_storage_vault", "shelter", "deep_shelter"],
		},
		"population": {
			"food_per_person_per_day": 0.1,
			"base_growth_per_breeder": 0.05,
			"natural_growth_rate": 0.001,
			"starvation_threshold": 0.5,
			"starvation_rate": 0.01,
			"dehydrate_food_consumption_rate": 0.2,
			"dehydrate_keep_fraction": 0.01,
		},
	}
	return result


func _load_default_scenario_snapshot() -> Dictionary:
	var difficulty_config = load(DIFFICULTY_CONFIG_PATH)
	if difficulty_config == null or not difficulty_config.has_method("validate"):
		push_error("无法加载场景难度配置：%s" % DIFFICULTY_CONFIG_PATH)
		return {}
	var errors: PackedStringArray = difficulty_config.validate()
	if not errors.is_empty():
		push_error("场景难度配置无效：%s" % "; ".join(errors))
		return {}
	var result: Dictionary = difficulty_config.create_snapshot(difficulty_config.default_preset_id)
	if not result.get("success", false):
		return {}
	return result["snapshot"]


func _update_observation_systems(p_game_day: float, p_dt: float, p_env_params: Dictionary = {}) -> void:
	if observation_network == null or satellite_network == null or hazard_forecast_service == null:
		return
	var has_telescope: bool = (
		knowledge_system != null and knowledge_system.has_capability("telescope")
	) or (tech_tree != null and tech_tree.is_unlocked("telescope"))
	var public_measurement := p_env_params.duplicate(true)
	if public_measurement.is_empty() and environment != null:
		public_measurement = environment.get_environment_params()
	public_measurement["possible_zone_ids"] = _get_current_public_risk_zones()
	observation_network.update(p_game_day, p_dt, has_telescope, entities, public_measurement)
	var observation_data: Dictionary = observation_network.get_public_data()
	var satellite_data: Dictionary = satellite_network.get_public_infrastructure()
	if not hazard_forecast_service.is_stale(
		p_game_day,
		observation_data.get("data_version", 0),
		satellite_data.get("network_version", 0),
	):
		return
	var forecast: Dictionary = hazard_forecast_service.build_forecast(
		p_game_day,
		_get_forecast_capabilities(),
		observation_data,
		satellite_data,
		_get_public_census_snapshot(),
	)
	_record_public_forecast_event(forecast)


func _record_public_forecast_event(p_forecast: Dictionary) -> void:
	var level: int = int(p_forecast.get("level", HazardForecastServiceScript.ForecastLevel.NONE))
	if level <= HazardForecastServiceScript.ForecastLevel.NONE:
		return
	var risk_trend := str(p_forecast.get("risk_trend", "unknown"))
	var signature := "%d:%s" % [level, risk_trend]
	if signature == _last_forecast_event_id:
		return
	_last_forecast_event_id = signature
	var level_names: Array[String] = [
		"无文明预警", "定性天象预警", "区域风险预测", "伤亡区间预测", "高精度概率预测",
	]
	var detail := "文明观测能力现可提供「%s」，置信度 %.0f%%。" % [
		level_names[clampi(level, 0, level_names.size() - 1)],
		float(p_forecast.get("confidence", 0.0)) * 100.0,
	]
	if p_forecast.has("time_window"):
		var time_window: Dictionary = p_forecast["time_window"]
		detail += " 风险窗口：第 %.1f—%.1f 天。" % [
			time_window.get("earliest", p_forecast.get("generated_game_day", game_time)),
			time_window.get("latest", p_forecast.get("generated_game_day", game_time)),
		]
	elif risk_trend == "rising":
		detail += " 已记录信号显示风险正在上升，但文明尚不能确定发生时间或区域。"
	else:
		detail += " 当前趋势仍不确定，不能把警告当作未来事实。"
	_add_event(
		"forecast",
		"危机预测能力更新",
		detail,
		"critical" if risk_trend == "rising" else "important",
		"auto_pause_critical" if risk_trend == "rising" else "",
		"forecast-change:%s:%s" % [p_forecast.get("forecast_id", "unknown"), signature]
	)


func _get_forecast_capabilities() -> Dictionary:
	if tech_tree == null and knowledge_system == null:
		return {}
	return {
		"hazard_warning": (
			knowledge_system != null and knowledge_system.has_capability("hazard_warning")
		) or (tech_tree != null and tech_tree.is_unlocked("telescope")),
		"regional_hazard_projection": (
			knowledge_system != null and knowledge_system.has_capability("regional_hazard_projection")
		) or (tech_tree != null and tech_tree.is_unlocked("observatory") and tech_tree.is_unlocked("computer")),
		"casualty_estimation": knowledge_system != null and knowledge_system.has_capability("casualty_estimation"),
		"knowledge_loss_projection": knowledge_system != null and knowledge_system.has_capability("knowledge_loss_projection"),
	}


func _get_current_public_risk_zones() -> Array[int]:
	var result: Array[int] = []
	if planet_zones == null:
		return result
	var average: Dictionary = planet_zones.get_average_environment()
	var average_radiation: float = average.get("radiation", 0.0)
	for zone in planet_zones.zones:
		if zone.radiation >= average_radiation:
			result.append(zone.zone_id)
			if result.size() >= 12:
				break
	return result


func _get_public_census_snapshot() -> Dictionary:
	if entities == null:
		return {"complete": false}
	return {
		"complete": true,
		"population": entities.population.total,
		"exposed_population": maxi(0, entities.population.total - entities.population.storage_capacity),
		"knowledge_carrier_ranges": {},
	}


func get_public_orbit_prediction(p_requested_steps: int, p_dt: float) -> Array:
	if environment == null or hazard_forecast_service == null:
		return []
	var snapshot: Dictionary = hazard_forecast_service.get_public_snapshot()
	var level: int = snapshot.get("level", HazardForecastServiceScript.ForecastLevel.NONE)
	if level < HazardForecastServiceScript.ForecastLevel.REGIONAL_RISK:
		return []
	var allowed_steps := 24
	if (knowledge_system != null and knowledge_system.has_capability("chaos_prediction")) or (tech_tree != null and tech_tree.is_unlocked("chaos_prediction")):
		allowed_steps = 80
	var satellite_data: Dictionary = satellite_network.get_public_infrastructure()
	if satellite_data.get("spatial_coverage", 0.0) >= 0.6:
		allowed_steps = 160
	return environment.predict_trajectories(mini(maxi(0, p_requested_steps), allowed_steps), p_dt)


func get_public_steered_orbit_prediction(p_requested_steps: int, p_dt: float, p_preview_mode: String = "") -> Array:
	if environment == null or astrodynamics == null or entities == null:
		return []
	var mode: String = p_preview_mode if not p_preview_mode.is_empty() else str(astrodynamics.orbital_mode)
	if mode.is_empty() or mode == "off":
		return []
	var allowed_steps := 160
	if not developer_mode:
		if hazard_forecast_service == null:
			return []
		var snapshot: Dictionary = hazard_forecast_service.get_public_snapshot()
		var level: int = int(snapshot.get("level", HazardForecastServiceScript.ForecastLevel.NONE))
		var has_prop_gate: bool = (knowledge_system != null and bool(knowledge_system.has_capability("planetary_propulsion"))) or (tech_tree != null and bool(tech_tree.is_unlocked("planetary_propulsion")))
		if level < HazardForecastServiceScript.ForecastLevel.REGIONAL_RISK and not has_prop_gate:
			return []
		allowed_steps = 48
		if (knowledge_system != null and knowledge_system.has_capability("chaos_prediction")) or (tech_tree != null and tech_tree.is_unlocked("chaos_prediction")):
			allowed_steps = 100
		if satellite_network != null and float(satellite_network.get_public_infrastructure().get("spatial_coverage", 0.0)) >= 0.5:
			allowed_steps = 160
	var nav_mult := 1.25 if (
		(knowledge_system != null and knowledge_system.has_capability("gravitational_navigation"))
		or (tech_tree != null and tech_tree.is_unlocked("gravitational_navigation"))
	) else 1.0
	var thrust_mag: float = float(astrodynamics.current_thrust_accel)
	if thrust_mag <= 0.00001:
		var engines: int = maxi(1, int(astrodynamics._count_built_engines(entities)))
		thrust_mag = float(engines) * AstrodynamicsSystemScript.ACCEL_PER_ENGINE_UNIT * nav_mult
	return environment.predict_steered_trajectories(
		mini(maxi(0, p_requested_steps), allowed_steps),
		p_dt,
		mode,
		thrust_mag,
		AstrodynamicsSystemScript.HABITABLE_TARGET_DISTANCE
	)


func get_zone_ruin_view(p_zone_id: int) -> Dictionary:
	if ruin_archaeology == null:
		return {}
	return ruin_archaeology.get_public_ruin_for_zone(p_zone_id, settlement_system, knowledge_system, developer_mode)


func get_visible_ruin_markers() -> Array:
	if ruin_archaeology == null:
		return []
	return ruin_archaeology.get_visible_ruin_markers(settlement_system, knowledge_system, developer_mode)


func excavate_zone_ruin(p_zone_id: int) -> Dictionary:
	if ruin_archaeology == null or entities == null or settlement_system == null:
		return {"success": false, "message": "遗迹考古系统尚未初始化"}
	var result: Dictionary = ruin_archaeology.excavate_ruin(
		p_zone_id, game_time, settlement_system, knowledge_system,
		entities, regional_logistics, discovery_system, developer_mode
	)
	if result.get("success", false):
		var chron: Dictionary = result.get("chronicle", {})
		_add_event(
			"archaeology",
			"前代遗迹破译：%s" % str(chron.get("ruin_name", "远古遗迹")),
			"%s —— %s" % [str(chron.get("title", "")), str(chron.get("salvage_summary", ""))],
			"important",
			"",
			"ruin-excavated:%d" % p_zone_id
		)
		state_updated.emit()
	return result


func launch_orbital_satellite() -> Dictionary:
	if astrodynamics == null or entities == null or satellite_network == null:
		return {"success": false, "message": "轨道航天系统尚未初始化"}
	var result: Dictionary = astrodynamics.launch_satellite(
		game_time, entities, regional_logistics, settlement_system,
		satellite_network, knowledge_system, tech_tree, developer_mode
	)
	if result.get("success", false):
		if hazard_forecast_service != null:
			hazard_forecast_service.invalidate()
		_update_observation_systems(game_time, 0.0)
		_add_event(
			"orbital",
			"近地遥测卫星入轨",
			str(result.get("message", "")),
			"important",
			"",
			"satellite-launch:%s" % str(result.get("satellite_id", ""))
		)
		state_updated.emit()
	return result


func set_planetary_orbital_mode(p_mode: String) -> Dictionary:
	if astrodynamics == null or entities == null:
		return {"success": false, "message": "天体领航系统尚未初始化"}
	var result: Dictionary = astrodynamics.set_orbital_mode(p_mode, knowledge_system, tech_tree, entities, developer_mode)
	if result.get("success", false):
		astrodynamics.update_step(0.0, game_time, environment, scenario_manager, planet_zones, entities, knowledge_system, tech_tree)
		_add_event(
			"astrodynamics",
			"行星轨道推进指令变更",
			str(result.get("message", "")),
			"important",
			"",
			"orbital-mode:%s:day%.1f" % [p_mode, game_time]
		)
		state_updated.emit()
	return result


func set_planetary_spin_mode(p_mode: String) -> Dictionary:
	if astrodynamics == null or entities == null:
		return {"success": false, "message": "行星自转调控系统尚未初始化"}
	var result: Dictionary = astrodynamics.set_spin_mode(p_mode, knowledge_system, tech_tree, entities, developer_mode)
	if result.get("success", false):
		_add_event(
			"astrodynamics",
			"行星自转扭矩指令变更",
			str(result.get("message", "")),
			"info",
			"",
			"spin-mode:%s:day%.1f" % [p_mode, game_time]
		)
		state_updated.emit()
	return result


func acknowledge_victory_continue() -> void:
	if astrodynamics == null:
		return
	astrodynamics.continue_sandbox = true
	state_updated.emit()


func get_chronicle_archive() -> Dictionary:
	var star_lore: Array = []
	if celestial_phenomena != null:
		for i in range(3):
			star_lore.append(celestial_phenomena.get_star_profile(i))
	return {
		"civilization_cycle": 189,
		"universe_name": universe_name,
		"game_day": game_time,
		"era": civilization_objectives.get_era(get_civilization_context()) if civilization_objectives != null else {},
		"star_profiles": star_lore,
		"current_phenomenon": celestial_phenomena.get_public_view(can_access_starmap()) if celestial_phenomena != null else {},
		"phenomenon_history": celestial_phenomena.phenomenon_history.duplicate(true) if celestial_phenomena != null else [],
		"deciphered_tablets": ruin_archaeology.deciphered_chronicles.duplicate(true) if ruin_archaeology != null else [],
		"excavated_count": ruin_archaeology.get_excavated_count() if ruin_archaeology != null else 0,
		"total_ruins": ruin_archaeology.ruins_by_zone.size() if ruin_archaeology != null else 0,
		"decision_history": civilization_events.history.duplicate(true) if civilization_events != null else [],
		"victory": astrodynamics.get_victory_view() if astrodynamics != null else {},
	}


func is_feature_revealed(p_feature_id: String) -> bool:
	if developer_mode:
		return true
	if entities == null:
		return false
	var has_cap := func(cap_id: String) -> bool:
		return (knowledge_system != null and knowledge_system.has_capability(cap_id)) or (tech_tree != null and tech_tree.is_unlocked(cap_id))
	match p_feature_id:
		"power_grid":
			var pwr: Dictionary = entities.get_electricity_balance()
			return has_cap.call("basic_electrification") or has_cap.call("geothermal_power") or float(pwr.get("generation", 0.0)) > 0.01 or float(pwr.get("consumption", 0.0)) > 0.01
		"copper":
			return has_cap.call("basic_metallurgy")
		"rare_mineral":
			return entities.get_resource("rare_mineral") > 0.01 or has_cap.call("materials_science") or has_cap.call("material_science")
		"fossil_fuel":
			return entities.get_resource("fossil_fuel") > 0.01 or has_cap.call("fossil_fuel_extraction")
		"applied_research":
			return float(research_output_rate.get("applied", 0.0)) > 0.001 or float(tech_tree.research_points.get("applied", 0.0)) > 0.01 or has_cap.call("experimental_science") or has_cap.call("laboratory")
		"theoretical_research":
			return float(research_output_rate.get("theoretical", 0.0)) > 0.001 or float(tech_tree.research_points.get("theoretical", 0.0)) > 0.01 or has_cap.call("observatory") or has_cap.call("academy")
		"dehydration":
			var chaos_now: bool = scenario_manager != null and bool(scenario_manager.get_rule_state(game_time).get("chaos_started", false))
			return entities.population.stored_population > 0 or entities.population.storage_capacity > 0 or has_cap.call("survival_shelter") or chaos_now
		"radiation_layer":
			var hazard_now: bool = environmental_hazard_system != null and not (environmental_hazard_system.active_hazard as Dictionary).is_empty()
			return can_access_starmap() or has_cap.call("radiation_armor") or hazard_now
		"shelter_layer":
			return has_cap.call("survival_shelter") or entities.population.storage_capacity > 0
		"astrodynamics":
			return has_cap.call("orbital_flight") or has_cap.call("planetary_propulsion") or (satellite_network != null and satellite_network.satellites.size() > 0)
		_:
			return true


func get_survival_compass_view() -> Dictionary:
	if settlement_system == null or entities == null:
		return {}
	if settlement_system.capital_zone_id < 0:
		return {
			"phase_tag": "第 189 号轮回 · 复苏",
			"title": "择地定都：在恒纪元窗口点燃文明火种",
			"why": "点击 3D 行星上的青色高亮候选区，对比平原水源与矿物潜力，确认本轮文明的首席聚落。",
			"action_id": "focus_capital",
			"action_label": "定位候选区",
		}

	var cap_id := int(settlement_system.capital_zone_id)
	var flow: Dictionary = entities.get_resource_flow_snapshot()
	var food_net := float(flow.get("food", {}).get("net", 0.0))
	var has_food_bldg := false
	var food_bldg_constructing := false
	var unstaffed_food_bldg := false
	for b in entities.buildings:
		if b.destroyed:
			continue
		if b.building_type in ["algae_foraging", "farm", "algae_collector"]:
			has_food_bldg = true
			if b.under_construction:
				food_bldg_constructing = true
			elif b.assigned_workers < b.worker_capacity and entities.get_idle_population() > 0:
				unstaffed_food_bldg = true

	if not has_food_bldg:
		return {
			"phase_tag": "求生第一步",
			"title": "建造藻类采集营地，稳住百人口粮线",
			"why": "聚落每天消耗 10 份食物！先在首都建造一座「藻类采集营地」，避免早期断粮。",
			"action_id": "open_zone_build",
			"action_label": "🏗 前往区域建造",
		}
	if unstaffed_food_bldg:
		return {
			"phase_tag": "调配劳力",
			"title": "为采集设施分配工人，立即产出食物",
			"why": "设施完工后需要人手运转！点击下方按钮为首都设施自动补齐岗位。",
			"action_id": "auto_assign_capital",
			"action_label": "👷 一键补齐岗位",
		}
	if paused and game_time < 0.25:
		return {
			"phase_tag": "启动时间",
			"title": "解除暂停，让聚落开始施工与劳作",
			"why": "采集营地已就绪或正在施工，开启时间推进即可观察昼夜更替与物资增长。",
			"action_id": "unpause",
			"action_label": "▶ 开启时间流动",
		}
	if food_bldg_constructing and discovery_system != null and int(discovery_system.observation_metrics.get("celestial_motion", 0)) < 1:
		return {
			"phase_tag": "仰望三日",
			"title": "趁营地施工，记录本轮文明第一次观星",
			"why": "三体世界的一切科学始于实证观察！记录天象与生态线索可发现第一批可研究课题。",
			"action_id": "observe_sky",
			"action_label": "🔭 记录天象观测",
		}

	if knowledge_system != null and research_project_system != null and engineering_project_system != null:
		var sky_state: int = knowledge_system.get_node_state("celestial_motion")
		if sky_state < KnowledgeSystemScript.KnowledgeState.RESEARCHABLE:
			return {
				"phase_tag": "积累线索",
				"title": "连续观测天空，验证「天象周期」猜想",
				"why": "再记录几次天象观测即可集齐实证线索，开启天文学与历法的演进之路。",
				"action_id": "observe_sky",
				"action_label": "🔭 继续观测天象",
			}
		var active_res: int = int(research_project_system.get_active_project_ids().size())
		var active_eng: int = int(engineering_project_system.get_active_project_ids().size())
		if active_res == 0 and active_eng == 0 and entities.get_idle_population() >= 4 and food_net >= -0.2:
			for nid in knowledge_system.runtime_nodes:
				var st: int = knowledge_system.get_node_state(str(nid))
				if st == KnowledgeSystemScript.KnowledgeState.MASTERED:
					var nv: Dictionary = knowledge_system.get_node_view(str(nid))
					if not (nv.get("engineering_projects", []) as Array).is_empty():
						return {
							"phase_tag": "工程落地",
							"title": "将「%s」工程化，解锁实体能力" % str(nv.get("display_name", nid)),
							"why": "理论已掌握！前往知识图谱启动工程试制，把纸面定律转化为可建造设施。",
							"action_id": "open_tech_tree",
							"action_label": "⚙ 前往工程化",
						}
			for nid in knowledge_system.runtime_nodes:
				if knowledge_system.get_node_state(str(nid)) == KnowledgeSystemScript.KnowledgeState.RESEARCHABLE:
					var nv2: Dictionary = knowledge_system.get_node_view(str(nid))
					return {
						"phase_tag": "立项研究",
						"title": "线索齐备：立项研究「%s」" % str(nv2.get("display_name", nid)),
						"why": "实证线索已充足！调派闲置人手进入课题攻关，推动文明迈向下一纪元。",
						"action_id": "open_tech_tree",
						"action_label": "📘 打开知识图谱",
					}

	var visible_ruins := get_visible_ruin_markers()
	for r_val in visible_ruins:
		var r: Dictionary = r_val
		if str(r.get("stage", "")) == "located" and bool(r.get("can_excavate", false)) and entities.get_resource("food") >= float(r.get("food_cost", 20.0)):
			var r_zid := int(r.get("zone_id", cap_id))
			return {
				"phase_tag": "前代回响",
				"title": "发掘区域 #%02d 的「%s」" % [r_zid, str(r.get("name", "前代遗迹"))],
				"why": "破译前代轮回残碑可回收珍贵金属燃料，并直接获得跨时代科学线索！",
				"action_id": "excavate_ruin:%d" % r_zid,
				"action_label": "🏛 立即考古发掘",
			}
	var has_active_expedition := false
	if region_movement_system != null:
		for op_val in region_movement_system.operations.values():
			var op: Dictionary = op_val
			if int(op.get("status", -1)) in [
				RegionMovementSystemScript.OperationStatus.TRAVELLING,
				RegionMovementSystemScript.OperationStatus.RETURNING,
			]:
				has_active_expedition = true
				break
	if not has_active_expedition and entities.get_idle_population() >= 8 and food_net >= 0.0:
		for r_val in visible_ruins:
			var r2: Dictionary = r_val
			if str(r2.get("stage", "")) == "rumor":
				var rumor_zid := int(r2.get("zone_id", -1))
				return {
					"phase_tag": "踏勘遗迹",
					"title": "派勘探队查明区域 #%02d 的远古巨构轮廓" % rumor_zid,
					"why": "邻近地平线上隐约可见前代三体文明遗留的石阵轮廓，派 5 人小队踏勘即可揭晓真容。",
					"action_id": "open_zone_expedition:%d" % rumor_zid,
					"action_label": "🧭 前往派遣勘探",
				}

	if astrodynamics != null:
		var astro_view: Dictionary = astrodynamics.get_public_view(entities, planet_zones, satellite_network, knowledge_system, tech_tree, developer_mode)
		if bool(astro_view.get("unlocked_propulsion", false)) and int(astro_view.get("built_engines", 0)) <= 0:
			return {
				"phase_tag": "移山计划",
				"title": "建造首座重聚变行星发动机",
				"why": "文明已掌握撼动星球的物理钥匙！在电力充沛的区域竖起行星发动机，准备接管母星航向。",
				"action_id": "open_zone_build",
				"action_label": "🚀 前往建造巨构",
			}
		if int(astro_view.get("built_engines", 0)) > 0 and str(astro_view.get("orbital_mode", "off")) == "off":
			return {
				"phase_tag": "执掌星辰",
				"title": "进入 3D 星图领航台，点燃行星发动机！",
				"why": "重聚变行星发动机已待命！切换顺轨抬升、恒温带锚定或星际逃逸，亲手操控星球运动。",
				"action_id": "open_starmap",
				"action_label": "🌌 打开星图领航台",
			}
		if bool(astro_view.get("unlocked_orbital_flight", false)) and int(astro_view.get("online_satellites", 0)) < 2:
			var can_sat: Dictionary = astrodynamics.can_launch_satellite(entities, satellite_network, knowledge_system, tech_tree, developer_mode)
			if bool(can_sat.get("success", false)):
				return {
					"phase_tag": "天眼巡天",
					"title": "发射近地遥测卫星，消除地表盲区",
					"why": "发射场与运载物资已就绪！部署在轨卫星可大幅提升三体轨道预警精度。",
					"action_id": "launch_satellite",
					"action_label": "🛰 立即发射卫星",
				}

	var obj_view: Dictionary = get_objectives_view()
	var cur_obj: Dictionary = obj_view.get("current", {})
	return {
		"phase_tag": str(obj_view.get("era", {}).get("name", "文明演进")),
		"title": str(cur_obj.get("title", "稳步壮大文明规模")),
		"why": str(cur_obj.get("hint", cur_obj.get("description", "继续平衡口粮、能源、科研与庇护网络。"))),
		"action_id": "open_objectives",
		"action_label": "🎯 查看纪元目标",
	}
