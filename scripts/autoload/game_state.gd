extends Node
## v2 全局游戏状态 Autoload：编排天空、星球、经济、科技、进度、存档（schema 13）与设置。

signal state_updated()
signal generation_progress(fraction: float)
signal generation_finished(ok: bool)
signal developer_mode_changed(enabled: bool)

const GameDataScript = preload("res://scripts/sim/game_data.gd")
const SkyModelScript = preload("res://scripts/sim/sky_model.gd")
const PlanetMapScript = preload("res://scripts/sim/planet_map.gd")
const EconomyScript = preload("res://scripts/sim/economy.gd")
const ResearchScript = preload("res://scripts/sim/research.gd")
const ProgressionScript = preload("res://scripts/sim/progression.gd")

const SETTINGS_PATH := "res://settings.json"
const DIFFICULTY_CONFIG_PATH := "res://resources/configs/scenario_difficulties.tres"
const SAVE_SCHEMA_VERSION := 13
const REAL_SECONDS_PER_DAY := 0.5
const ECON_STEP_DAYS := 0.25
const MAX_PHYS_STEPS_PER_FRAME := 64
const SPEED_OPTIONS: Array[float] = [1.0, 2.0, 4.0, 8.0]

var data: GameDataScript
var sky: SkyModelScript
var planet: PlanetMapScript
var economy: EconomyScript
var research: ResearchScript
var progression: ProgressionScript

var game_started: bool = false
var paused: bool = true
var game_time: float = 0.0
var time_scale: float = 1.0
var universe_name: String = "未命名宇宙"
var scenario_info: Dictionary = {}
var tutorial_hints: bool = true
var developer_mode: bool = false
var current_screen: String = ""
var settings_return_scene: String = "res://scenes/main_menu/initial_menu.tscn"
var recent_messages: Array = []

var _runtime_settings: Dictionary = {}
var _phys_acc: float = 0.0
var _econ_acc: float = 0.0
var _last_autosave_day: int = 0
var _last_emitted_day: int = -1
var _last_phase: String = ""
var _last_era: int = 0

var _gen_thread: Thread
var _gen_mutex := Mutex.new()
var _gen_progress: float = 0.0
var _gen_done: bool = false
var _gen_ok: bool = false
var _gen_pending: Dictionary = {}


func _ready() -> void:
	EventBus.screen_changed.connect(func(s: String): current_screen = s)
	data = GameDataScript.new()
	if not data.load_all():
		push_error("GameData 加载失败：%s" % "; ".join(data.errors))
	_load_runtime_settings()
	_apply_runtime_settings()


func _exit_tree() -> void:
	if _gen_thread != null and _gen_thread.is_started():
		_gen_thread.wait_to_finish()


func _process(p_delta: float) -> void:
	_poll_generation()
	if not game_started or paused or not is_founded() or is_game_over():
		return
	var days_delta := (p_delta / REAL_SECONDS_PER_DAY) * time_scale
	advance_days(days_delta, MAX_PHYS_STEPS_PER_FRAME)


# ── 新游戏与后台宇宙推演 ────────────────────────────

func new_game(p_universe_name: String, p_scenario_snapshot: Dictionary = {}, p_options: Dictionary = {}) -> bool:
	var scenario := p_scenario_snapshot.duplicate(true)
	if scenario.is_empty():
		scenario = _load_default_scenario_snapshot()
	if scenario.is_empty():
		return false
	var seed_val := int(p_options.get("seed", hash([p_universe_name, Time.get_unix_time_from_system(), randi()])))
	var chaos_day := float(scenario.get("chaos_start_day", 6000.0))
	var new_sky = SkyModelScript.new()
	var report: Dictionary
	if bool(p_options.get("skip_validation", false)):
		new_sky.configure(seed_val, int(p_options.get("candidate", 0)), chaos_day)
		report = {"ok": true, "candidate": int(p_options.get("candidate", 0))}
	else:
		report = new_sky.create(seed_val, chaos_day)
	var new_map = PlanetMapScript.new()
	new_map.generate(seed_val)
	_finalize_new_game(p_universe_name, scenario, p_options, seed_val, int(report["candidate"]), new_sky, new_map)
	return true


func begin_universe_generation(p_universe_name: String, p_scenario_snapshot: Dictionary, p_options: Dictionary = {}) -> void:
	if _gen_thread != null and _gen_thread.is_started():
		_gen_thread.wait_to_finish()
	var scenario := p_scenario_snapshot.duplicate(true)
	if scenario.is_empty():
		scenario = _load_default_scenario_snapshot()
	var seed_val := int(p_options.get("seed", hash([p_universe_name, Time.get_unix_time_from_system(), randi()])))
	var chaos_day := float(scenario.get("chaos_start_day", 6000.0))
	_gen_pending = {
		"name": p_universe_name,
		"scenario": scenario,
		"options": p_options.duplicate(true),
		"seed": seed_val,
		"chaos_day": chaos_day,
		"sky": null,
		"map": null,
		"candidate": 0,
	}
	_gen_mutex.lock()
	_gen_progress = 0.0
	_gen_done = false
	_gen_ok = false
	_gen_mutex.unlock()
	_gen_thread = Thread.new()
	_gen_thread.start(_worker_generate_universe)


func _worker_generate_universe() -> void:
	var seed_val: int = _gen_pending["seed"]
	var chaos_day: float = _gen_pending["chaos_day"]
	var s = SkyModelScript.new()
	var rep: Dictionary = s.create(seed_val, chaos_day, func(f: float) -> void:
		_gen_mutex.lock()
		_gen_progress = f * 0.92
		_gen_mutex.unlock()
	)
	var m = PlanetMapScript.new()
	m.generate(seed_val)
	_gen_pending["sky"] = s
	_gen_pending["map"] = m
	_gen_pending["candidate"] = int(rep["candidate"])
	_gen_mutex.lock()
	_gen_progress = 1.0
	_gen_ok = true
	_gen_done = true
	_gen_mutex.unlock()


func _poll_generation() -> void:
	if _gen_thread == null or not _gen_thread.is_started():
		return
	_gen_mutex.lock()
	var prog := _gen_progress
	var done := _gen_done
	var ok := _gen_ok
	_gen_mutex.unlock()
	generation_progress.emit(prog)
	if done:
		_gen_thread.wait_to_finish()
		_gen_thread = null
		if ok:
			_finalize_new_game(
				_gen_pending["name"],
				_gen_pending["scenario"],
				_gen_pending["options"],
				_gen_pending["seed"],
				_gen_pending["candidate"],
				_gen_pending["sky"],
				_gen_pending["map"]
			)
		_gen_pending.clear()
		generation_finished.emit(ok)


func _finalize_new_game(p_name: String, p_scenario: Dictionary, p_options: Dictionary, p_seed: int,
		p_candidate: int, p_sky: SkyModelScript, p_map: PlanetMapScript) -> void:
	universe_name = p_name
	scenario_info = p_scenario.duplicate(true)
	scenario_info["seed"] = p_seed
	scenario_info["candidate"] = p_candidate
	tutorial_hints = bool(p_options.get("tutorial_hints", _runtime_settings.get("tutorial_hints", true)))
	sky = p_sky
	sky.fill_forecast_now()
	planet = p_map
	economy = EconomyScript.new()
	economy.setup(data, planet)
	research = ResearchScript.new()
	research.setup(data)
	progression = ProgressionScript.new()
	progression.setup(data)
	game_time = 0.0
	_phys_acc = 0.0
	_econ_acc = 0.0
	_last_autosave_day = 0
	_last_emitted_day = 0
	_last_phase = sky.get_phase()
	_last_era = 0
	recent_messages.clear()
	paused = true
	game_started = true
	time_scale = clampf(float(_runtime_settings.get("time_scale", 1.0)), 1.0, 8.0)
	EventBus.game_started.emit(universe_name)
	EventBus.game_paused.emit(paused)
	state_updated.emit()


func reset() -> void:
	game_started = false
	paused = true
	game_time = 0.0
	_phys_acc = 0.0
	_econ_acc = 0.0
	sky = null
	planet = null
	economy = null
	research = null
	progression = null
	recent_messages.clear()


# ── 推进主循环 ──────────────────────────────────────

func advance_days(p_days: float, p_max_steps: int = 0) -> void:
	if not game_started or not is_founded() or is_game_over():
		return
	_phys_acc += maxf(0.0, p_days)
	var steps := 0
	while _phys_acc >= SkyModelScript.PHYS_DT - 1e-9 and (p_max_steps <= 0 or steps < p_max_steps):
		sky.step()
		_phys_acc -= SkyModelScript.PHYS_DT
		_econ_acc += SkyModelScript.PHYS_DT
		game_time = sky.get_day()
		steps += 1
		if _econ_acc >= ECON_STEP_DAYS - 1e-9:
			_run_econ_step(ECON_STEP_DAYS)
			_econ_acc -= ECON_STEP_DAYS
			if is_game_over():
				break
	var cur_day := int(floor(game_time))
	if cur_day != _last_emitted_day:
		_last_emitted_day = cur_day
		_check_autosave(cur_day)
		state_updated.emit()


func _run_econ_step(p_dt: float) -> void:
	var climate := sky.get_climate()
	var esum := economy.step(p_dt, climate, research)
	if float(esum["knowledge_gained"]) > 0.0:
		var finished := research.add_knowledge(float(esum["knowledge_gained"]))
		for tid in finished:
			var tname := str(data.get_tech(tid).get("name", tid))
			_post_message("研究完成：%s" % tname, "good")
			progression.add_chronicle(game_time, "tech", "掌握科技：%s" % tname, str(data.get_tech(tid).get("effect", "")))
			if tid == "remote_sensing":
				economy.refresh_map_territory(float(research.get_modifiers().get("visible_margin_deg", 20.0)))
	for bid in esum["completed_buildings"]:
		var b := economy.get_building_by_id(int(bid))
		if not b.is_empty():
			var bname := str(data.get_building(str(b["type"])).get("name", ""))
			_post_message("建成：%s" % bname, "info")
	for bid in esum["ruined_buildings"]:
		var b := economy.get_building_by_id(int(bid))
		if not b.is_empty():
			var bname := str(data.get_building(str(b["type"])).get("name", ""))
			_post_message("%s 在严酷天象中损毁为废墟" % bname, "warn")
	if bool(esum["satellite_launched"]):
		_post_message("第 %d 颗近地遥测卫星入轨！" % economy.satellites, "good")
		progression.add_chronicle(game_time, "space", "遥测卫星入轨", "在轨卫星已达 %d 颗。" % economy.satellites)

	if sky.engine_mode != "off":
		sky.set_engine(sky.engine_mode, economy.active_engine_units)

	var phase := sky.get_phase()
	if phase != _last_phase:
		_last_phase = phase
		if phase == SkyModelScript.PHASE_CHAOTIC:
			_post_message("乱纪元降临！三体引力开始主导天空！", "critical")
			progression.add_chronicle(game_time, "chaos", "乱纪元降临", "两颗远星进入引力博弈区，恒纪元结束。")
			EventBus.sky_phase_changed.emit(phase)
			if bool(_runtime_settings.get("auto_pause_critical", true)):
				_force_pause()

	var era := research.get_current_era()
	if era > _last_era:
		_last_era = era
		var ename := data.get_era_name(era)
		_post_message("文明迈入 %s！" % ename, "good")
		progression.add_chronicle(game_time, "era", "迈入%s" % ename, "科技与社会组织跃升至新阶段。")
		EventBus.era_changed.emit(era, ename)

	var psum := progression.step(p_dt, game_time, sky, planet, economy, research)
	for obj in psum["objectives_completed"]:
		_post_message("目标达成：%s" % str(obj["title"]), "good")
	if not (psum["event_triggered"] as Dictionary).is_empty():
		_post_message("待决事件：%s" % str(psum["event_triggered"]["title"]), "warn")
		if bool(_runtime_settings.get("auto_pause_critical", true)):
			_force_pause()
	if not str(psum["victory"]).is_empty():
		_force_pause()
		EventBus.victory_achieved.emit(str(psum["victory"]))
		state_updated.emit()
	if not str(psum["game_over"]).is_empty():
		_force_pause()
		EventBus.game_over.emit(str(psum["game_over"]))
		state_updated.emit()


func _force_pause() -> void:
	if not paused:
		paused = true
		EventBus.game_paused.emit(true)


func _post_message(p_text: String, p_level: String = "info") -> void:
	recent_messages.append({"day": int(floor(game_time)), "text": p_text, "level": p_level})
	while recent_messages.size() > 12:
		recent_messages.pop_front()
	EventBus.message_posted.emit(p_text, p_level)


func _check_autosave(p_day: int) -> void:
	var interval := int(_runtime_settings.get("auto_save_interval_days", 100))
	if interval <= 0 or p_day <= 0:
		return
	if p_day - _last_autosave_day >= interval:
		_last_autosave_day = p_day
		SaveManager.save_game(self, "自动存档_Day%d" % p_day, universe_name)


# ── 时间控制 ────────────────────────────────────────

func toggle_pause() -> void:
	if not game_started or is_game_over():
		return
	paused = not paused
	EventBus.game_paused.emit(paused)
	state_updated.emit()


func set_time_scale(p_scale: float) -> void:
	time_scale = clampf(p_scale, 1.0, 8.0)
	EventBus.time_scale_changed.emit(time_scale)
	state_updated.emit()


func step_speed(p_dir: int) -> void:
	var idx := 0
	for i in SPEED_OPTIONS.size():
		if absf(SPEED_OPTIONS[i] - time_scale) < 0.2:
			idx = i
	idx = clampi(idx + p_dir, 0, SPEED_OPTIONS.size() - 1)
	set_time_scale(SPEED_OPTIONS[idx])


# ── 公开游戏操作 API（§13.5） ───────────────────────

func is_founded() -> bool:
	return economy != null and economy.founded_site >= 0


func is_game_over() -> bool:
	return progression != null and not progression.game_over_reason.is_empty()


func get_game_over_reason() -> String:
	return progression.game_over_reason if progression != null else ""


func get_start_candidates() -> Array[int]:
	return planet.get_start_candidates(3) if planet != null else []


func describe_site(p_site_id: int) -> Dictionary:
	return planet.describe_site(p_site_id) if planet != null else {}


func found_civilization(p_site_id: int) -> Dictionary:
	if economy == null:
		return {"ok": false, "reason": "游戏未初始化"}
	var margin := float(research.get_modifiers().get("visible_margin_deg", 10.0))
	var res := economy.found_civilization(p_site_id, margin)
	if res["ok"]:
		progression.add_chronicle(0.0, "found", "文明火种点燃", "在母星确立发源地。食物储备可供当前人口维持 40 天。")
		progression.step(0.0, 0.0, sky, planet, economy, research)
		_post_message("发源地已确立！按空格开始推进时间。", "good")
		state_updated.emit()
	return res


func get_buildable_list() -> Array:
	var result: Array = []
	if data == null or research == null or economy == null:
		return result
	for bid in data.building_order:
		var def := data.get_building(bid)
		if not bool(def.get("buildable", true)):
			continue
		if not developer_mode and not research.is_building_unlocked(bid):
			continue
		var cost := economy.get_effective_cost(bid)
		result.append({
			"id": bid,
			"name": str(def.get("name", bid)),
			"category": str(def.get("category", "food")),
			"era": int(def.get("era", 0)),
			"cost": cost,
			"affordable": economy.can_afford(cost),
			"workers": int(def.get("workers", 0)),
			"power": float(def.get("power", 0.0)),
			"outdoor": bool(def.get("outdoor", false)),
			"description": str(def.get("description", "")),
			"require_deposit": str(def.get("require_deposit", "")),
		})
	return result


func get_valid_sites(p_type_id: String) -> Dictionary:
	if economy == null:
		return {}
	return economy.get_valid_sites(p_type_id, null if developer_mode else research)


func check_placement(p_type_id: String, p_site_id: int) -> Dictionary:
	if economy == null or sky == null:
		return {"ok": false, "reason": "未初始化"}
	return economy.check_placement(p_type_id, p_site_id, null if developer_mode else research, sky.get_climate())


func place_building(p_type_id: String, p_site_id: int) -> Dictionary:
	if economy == null or sky == null:
		return {"ok": false, "reason": "未初始化"}
	var res := economy.place_building(p_type_id, p_site_id, null if developer_mode else research, sky.get_climate())
	if res["ok"]:
		state_updated.emit()
	return res


func set_building_enabled(p_building_id: int, p_enabled: bool) -> Dictionary:
	var res := economy.set_building_enabled(p_building_id, p_enabled)
	if res["ok"]:
		state_updated.emit()
	return res


func repair_building(p_building_id: int) -> Dictionary:
	var res := economy.repair_building(p_building_id)
	if res["ok"]:
		state_updated.emit()
	return res


func upgrade_building(p_building_id: int) -> Dictionary:
	var res := economy.upgrade_building(p_building_id, null if developer_mode else research)
	if res["ok"]:
		state_updated.emit()
	return res


func demolish_building(p_building_id: int) -> Dictionary:
	var margin := float(research.get_modifiers().get("visible_margin_deg", 10.0))
	var res := economy.demolish_building(p_building_id, margin)
	if res["ok"]:
		state_updated.emit()
	return res


func get_building_view(p_building_id: int) -> Dictionary:
	return economy.get_building_view(p_building_id, research) if economy != null else {}


func set_awake_target(p_ratio: float) -> void:
	if economy == null:
		return
	economy.awake_target = clampf(p_ratio, 0.0, 1.0)
	state_updated.emit()


func set_category_priority(p_order: Array[String]) -> void:
	if economy == null:
		return
	economy.category_priority = p_order.duplicate()
	state_updated.emit()


func get_population_view() -> Dictionary:
	return economy.get_population_view() if economy != null else {}


func queue_research(p_tech_id: String) -> Dictionary:
	if research == null or economy == null:
		return {"ok": false, "reason": "未初始化"}
	var astro := float(economy.resources.get("astro_data", 0.0))
	var res := research.queue_tech(p_tech_id, astro)
	if res["ok"]:
		var cost := float(res.get("astro_cost", 0.0))
		if cost > 0.0:
			economy.spend({"astro_data": cost})
		for tid in res.get("completed", []):
			var tname := str(data.get_tech(str(tid)).get("name", str(tid)))
			_post_message("研究完成：%s" % tname, "good")
		state_updated.emit()
	return res


func dequeue_research(p_tech_id: String) -> void:
	if research != null:
		research.dequeue_tech(p_tech_id)
		state_updated.emit()


func reorder_research(p_order: Array) -> void:
	if research != null:
		research.reorder_queue(p_order)
		state_updated.emit()


func get_research_view() -> Dictionary:
	if research == null or economy == null:
		return {}
	return research.get_view(float(economy.resources.get("astro_data", 0.0)), economy.knowledge_rate)


func get_sky_view() -> Dictionary:
	if sky == null:
		return {}
	var phen := sky.get_phenomenon()
	var day := sky.get_day()
	var year_num := int(floor(day / 1000.0)) + 1
	var chaos_year := int(roundf(sky.chaos_start_day / 1000.0))
	return {
		"day": day,
		"year": year_num,
		"phase": sky.get_phase(),
		"is_chaotic": sky.is_chaotic(),
		"chaos_start_day": sky.chaos_start_day,
		"chaos_year": chaos_year,
		"days_until_chaos": sky.get_days_until_chaos(),
		"title": phen["title"],
		"marvels": phen["marvels"],
		"climate": phen["climate"],
		"stars": phen["stars"],
		"rotation_deg": sky.get_rotation_deg(),
		"engine_mode": sky.engine_mode,
		"engine_units": economy.active_engine_units if economy != null else 0.0,
		"satellites": economy.satellites if economy != null else 0,
		"satellite_building": economy.satellite_building if economy != null else false,
		"satellite_progress": economy.satellite_progress if economy != null else 0.0,
		"metrics": sky.get_orbit_metrics(),
	}


func get_forecast_view() -> Dictionary:
	if sky == null or research == null or economy == null:
		return {}
	var info := research.get_forecast_horizon(sky.is_chaotic(), economy.active_computer_centers, economy.satellites)
	var horizon := int(info["days"])
	var fc := sky.get_forecast(mini(horizon, SkyModelScript.FORECAST_MAX_DAYS))
	fc["source"] = info["source"]
	fc["calendar_broken"] = info["calendar_broken"]
	fc["nominal_horizon"] = horizon
	return fc


func get_bodies_snapshot() -> Array:
	return sky.get_bodies_snapshot() if sky != null else []


func get_public_orbit_prediction(p_max_days: int = 200) -> Array:
	if sky == null or research == null or economy == null:
		return []
	if not developer_mode and not bool(research.get_modifiers().get("orbit_prediction_unlocked", false)):
		return []
	var info := research.get_forecast_horizon(sky.is_chaotic(), economy.active_computer_centers, economy.satellites)
	var days := mini(p_max_days, int(info["days"]))
	if developer_mode:
		days = mini(p_max_days, SkyModelScript.FORECAST_MAX_DAYS)
	if days <= 0:
		return []
	return sky.get_forecast_trajectories(days)


func set_engine_mode(p_mode: String) -> Dictionary:
	if sky == null or economy == null or research == null:
		return {"ok": false, "reason": "未初始化"}
	if not (p_mode in SkyModelScript.ENGINE_MODES):
		return {"ok": false, "reason": "无效的推进模式"}
	if p_mode != "off" and economy.count_active("planetary_engine") <= 0 and not developer_mode:
		return {"ok": false, "reason": "需要先建成并运转行星发动机"}
	if p_mode in ["stabilize", "escape"] and not developer_mode and not bool(research.get_modifiers().get("advanced_nav_unlocked", false)):
		return {"ok": false, "reason": "需先研究「引力导航」"}
	if p_mode != "off" and not sky.is_chaotic():
		sky._enter_chaos(sky.live)
		_last_phase = SkyModelScript.PHASE_CHAOTIC
		_post_message("行星发动机点火！星系切换至实时多体动力学！", "warn")
	sky.set_engine(p_mode, maxf(economy.active_engine_units, 1.0 if developer_mode else 0.0))
	sky.fill_forecast_now()
	state_updated.emit()
	return {"ok": true, "mode": p_mode}


func launch_satellite() -> Dictionary:
	if economy == null:
		return {"ok": false, "reason": "未初始化"}
	var res := economy.launch_satellite(null if developer_mode else research)
	if res["ok"]:
		_post_message("卫星发射任务已启动，10 天后入轨。", "info")
		state_updated.emit()
	return res


func excavate_ruin(p_site_id: int) -> Dictionary:
	if progression == null:
		return {"ok": false, "reason": "未初始化"}
	var res := progression.excavate_ruin(p_site_id, game_time, planet, economy, research)
	if res["ok"]:
		_post_message("发掘前代遗迹：%s" % str(res["lore"]["title"]), "good")
		state_updated.emit()
	return res


func get_objectives_view() -> Dictionary:
	if progression == null or research == null:
		return {}
	return progression.get_objectives_view(research.get_current_era())


func get_pending_event() -> Dictionary:
	return progression.pending_event if progression != null else {}


func resolve_event(p_choice_id: String) -> Dictionary:
	if progression == null:
		return {"ok": false, "reason": "未初始化"}
	var res := progression.resolve_event(p_choice_id, game_time, economy, research)
	if res["ok"]:
		state_updated.emit()
	return res


func acknowledge_victory() -> void:
	if progression != null:
		progression.victory_acknowledged = true
		state_updated.emit()


func get_chronicle() -> Dictionary:
	if progression == null:
		return {}
	return {
		"entries": progression.chronicle,
		"ruins_excavated": progression.ruins_excavated.size(),
		"ruins_total": planet.get_ruin_sites().size() if planet != null else 6,
		"chaos_episodes": progression.chaos_episodes,
		"total_deaths": int(roundf(economy.total_deaths)) if economy != null else 0,
	}


func get_resource_breakdown(p_resource_id: String) -> Dictionary:
	if economy == null:
		return {}
	return {
		"stock": float(economy.resources.get(p_resource_id, 0.0)),
		"net": float(economy.net_rates.get(p_resource_id, 0.0)),
		"sources": economy.breakdowns.get(p_resource_id, {}).get("sources", {}),
		"sinks": economy.breakdowns.get(p_resource_id, {}).get("sinks", {}),
		"food_days": economy.get_food_days_left() if p_resource_id == "food" else INF,
	}


# ── 开发者工具 ──────────────────────────────────────

func set_developer_mode(p_enabled: bool) -> void:
	developer_mode = p_enabled
	developer_mode_changed.emit(developer_mode)
	state_updated.emit()


func developer_grant_resources(p_amount: float = 5000.0) -> void:
	if not developer_mode or economy == null:
		return
	economy.grant({"food": p_amount, "stone": p_amount, "metal": p_amount, "fuel": p_amount, "alloy": p_amount, "rare": p_amount, "astro_data": p_amount})
	state_updated.emit()


func developer_unlock_all_techs() -> void:
	if not developer_mode or research == null:
		return
	research.unlock_all()
	economy.refresh_map_territory(float(research.get_modifiers().get("visible_margin_deg", 20.0)))
	state_updated.emit()


func developer_add_population(p_count: float = 100.0) -> void:
	if not developer_mode or economy == null:
		return
	economy.awake += p_count
	state_updated.emit()


# ── 存档（schema 13） ───────────────────────────────

func to_dict() -> Dictionary:
	if not game_started or sky == null or planet == null or economy == null or research == null or progression == null:
		return {}
	return {
		"schema_version": SAVE_SCHEMA_VERSION,
		"universe_name": universe_name,
		"game_time": game_time,
		"time_scale": time_scale,
		"tutorial_hints": tutorial_hints,
		"scenario": scenario_info.duplicate(true),
		"planet": {"seed": str(planet.map_seed), "map_hash": str(planet.get_map_hash())},
		"sky": sky.get_state(),
		"economy": economy.get_state(),
		"research": research.get_state(),
		"progression": progression.get_state(),
	}


func validate_serialized_state(p_data) -> bool:
	if not p_data is Dictionary:
		return false
	var d: Dictionary = p_data
	if int(d.get("schema_version", 0)) != SAVE_SCHEMA_VERSION:
		return false
	for key in ["universe_name", "game_time", "time_scale", "tutorial_hints", "scenario", "planet", "sky", "economy", "research", "progression"]:
		if not d.has(key):
			return false
	if not SkyModelScript.validate_state(d["sky"]):
		return false
	if not EconomyScript.validate_state(d["economy"]):
		return false
	if not ResearchScript.validate_state(d["research"]):
		return false
	if not ProgressionScript.validate_state(d["progression"]):
		return false
	return true


func from_dict(p_data: Dictionary) -> bool:
	if not validate_serialized_state(p_data):
		return false
	var p_info: Dictionary = p_data["planet"]
	var new_map = PlanetMapScript.new()
	new_map.generate(int(str(p_info["seed"])))
	if str(new_map.get_map_hash()) != str(p_info.get("map_hash", "")):
		return false
	var new_sky = SkyModelScript.new()
	if not new_sky.load_state(p_data["sky"]):
		return false
	var new_res = ResearchScript.new()
	new_res.setup(data)
	if not new_res.load_state(p_data["research"]):
		return false
	var new_econ = EconomyScript.new()
	new_econ.setup(data, new_map)
	var margin := float(new_res.get_modifiers().get("visible_margin_deg", 10.0))
	if not new_econ.load_state(p_data["economy"], margin):
		return false
	var new_prog = ProgressionScript.new()
	new_prog.setup(data)
	if not new_prog.load_state(p_data["progression"]):
		return false

	universe_name = str(p_data["universe_name"])
	game_time = float(p_data["game_time"])
	time_scale = clampf(float(p_data["time_scale"]), 1.0, 8.0)
	tutorial_hints = bool(p_data["tutorial_hints"])
	scenario_info = (p_data["scenario"] as Dictionary).duplicate(true)
	planet = new_map
	sky = new_sky
	sky.fill_forecast_now()
	research = new_res
	economy = new_econ
	progression = new_prog
	_phys_acc = 0.0
	_econ_acc = 0.0
	_last_autosave_day = int(floor(game_time))
	_last_emitted_day = int(floor(game_time))
	_last_phase = sky.get_phase()
	_last_era = research.get_current_era()
	recent_messages.clear()
	paused = true
	game_started = true
	EventBus.game_loaded.emit(universe_name)
	EventBus.game_paused.emit(paused)
	state_updated.emit()
	return true


# ── 设置 ────────────────────────────────────────────

func reload_runtime_settings() -> void:
	_load_runtime_settings()
	_apply_runtime_settings()


func _load_runtime_settings() -> void:
	_runtime_settings = {
		"time_scale": 1.0,
		"auto_save_interval_days": 100,
		"tutorial_hints": true,
		"show_notifications": true,
		"auto_pause_critical": true,
		"developer_mode": false,
	}
	if not FileAccess.file_exists(SETTINGS_PATH):
		return
	var parsed = JSON.parse_string(FileAccess.get_file_as_string(SETTINGS_PATH))
	if parsed is Dictionary:
		for k in parsed:
			_runtime_settings[k] = parsed[k]


func _apply_runtime_settings() -> void:
	developer_mode = bool(_runtime_settings.get("developer_mode", false))
	tutorial_hints = bool(_runtime_settings.get("tutorial_hints", true))


func _load_default_scenario_snapshot() -> Dictionary:
	var cfg = load(DIFFICULTY_CONFIG_PATH)
	if cfg == null or not cfg.has_method("create_snapshot"):
		return {}
	var res: Dictionary = cfg.create_snapshot(cfg.default_preset_id)
	return res.get("snapshot", {}) if res.get("success", false) else {}
