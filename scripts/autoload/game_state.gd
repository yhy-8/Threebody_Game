extends Node
## Core Design v3 全局核心调度器（Autoload: GameState）：
## - 严格 30h 游戏日 = 60 现实秒 @ 1×；速度档：暂停 / 1× / 3× / 10× / 长眠快进；
## - 长眠快进遇危急告警、预案切换或指令回执自动退回 1×；
## - 统一管理 GameData / SkyModel / CubeSphereMap / RegionManager / InfraEngine / WorldSim / AlertEngine；
## - 存档格式 schema_version = 23（SHA-256 校验，固定存 res://saves/）。

signal state_updated()
signal generation_progress(fraction: float)
signal generation_finished(ok: bool)
signal developer_mode_changed(enabled: bool)
signal cycle_review_ready(review: Dictionary)
signal long_river_epitaph_ready(epitaph: Dictionary)

const SETTINGS_PATH := "res://settings.json"
const SAVE_SCHEMA_VERSION := 23
const GAME_HOURS_PER_DAY := 30.0
const REAL_SECONDS_PER_DAY_1X := 60.0       # v3 §4.1：1× 下 1 天 = 60 现实秒
const SPEED_PRESETS: Array[float] = [1.0, 3.0, 10.0]

var data: GameData
var sky: SkyModel
var planet: CubeSphereMap
var reg_mgr: RegionManager
var infra: InfraEngine
var sim: WorldSim
var alerts: AlertEngine

var current_screen: String = ""
var settings_return_scene: String = "res://scenes/main_menu/initial_menu.tscn"
var universe_name: String = ""
var universe_seed: int = 0
var difficulty_id: String = "standard"
var is_running: bool = false
var game_started: bool = false
var is_paused: bool = false
var paused: bool = false
var game_time: float = 0.0
var time_scale: float = 1.0
var sleep_warp_active: bool = false
var developer_mode: bool = false
var show_fps: bool = false
var tutorial_hints: bool = true
var auto_pause_critical: bool = true

var _sim_day_acc: float = 0.0
var _sky_day_acc: float = 0.0
var _ui_emit_acc: float = 0.0
var _generating: bool = false
var _gen_thread: Thread = null
var _gen_result: Dictionary = {}


func _ready() -> void:
	data = GameData.new()
	data.load_all()
	sky = SkyModel.new()
	planet = CubeSphereMap.new()
	reg_mgr = RegionManager.new()
	infra = InfraEngine.new()
	sim = WorldSim.new()
	sim.setup(data, planet, reg_mgr, infra)
	alerts = AlertEngine.new()
	EventBus.screen_changed.connect(func(s: String): current_screen = s)
	reload_runtime_settings()


static func generate_random_seed() -> int:
	var rng := RandomNumberGenerator.new()
	rng.randomize()
	return rng.randi_range(100000, 999999999)


static func parse_seed_input(p_text: String) -> int:
	var s := p_text.strip_edges()
	if s.is_empty():
		return generate_random_seed()
	if s.is_valid_int():
		return absi(s.to_int())
	return absi(hash(s))


func reload_runtime_settings() -> void:
	if not FileAccess.file_exists(SETTINGS_PATH):
		return
	var parsed = JSON.parse_string(FileAccess.get_file_as_string(SETTINGS_PATH))
	if not parsed is Dictionary:
		return
	tutorial_hints = bool(parsed.get("tutorial_hints", true))
	auto_pause_critical = bool(parsed.get("auto_pause_critical", true))
	show_fps = bool(parsed.get("show_fps", false))
	developer_mode = bool(parsed.get("developer_mode", false))


func is_founded() -> bool:
	return sim != null and sim.civ_founded


func is_game_over() -> bool:
	return sim != null and not sim.game_over_reason.is_empty()


func get_game_over_reason() -> String:
	return sim.game_over_reason if sim != null else ""


func _process(delta: float) -> void:
	if _generating and _gen_thread != null and not _gen_thread.is_alive():
		_finish_async_generation()
		return
	if not is_running or is_paused or not sim.civ_founded:
		return
	if not sim.game_over_reason.is_empty() or not sim.pending_long_river_epitaph.is_empty():
		return

	var eff_mult := 65.0 if sleep_warp_active else time_scale
	var add_days := (delta / REAL_SECONDS_PER_DAY_1X) * eff_mult
	advance_days(add_days)
	_ui_emit_acc += delta
	if _ui_emit_acc >= 0.16:
		_ui_emit_acc = 0.0
		state_updated.emit()


# ── 建局与异步创世 ────────────────────────────────────────

func new_game(p_universe_name: String, p_seed: int, p_diff_id: String = "standard", p_long_river: bool = true) -> Dictionary:
	universe_name = p_universe_name if not p_universe_name.is_empty() else "新宇宙"
	universe_seed = p_seed
	difficulty_id = p_diff_id
	var chaos_d := _chaos_window_for_diff(p_diff_id)
	sky.create(p_seed, chaos_d)
	planet.generate(p_seed)
	sim.setup(data, planet, reg_mgr, infra)
	sim.configure_difficulty(p_diff_id, p_long_river)
	alerts.reset()
	is_running = true
	game_started = true
	is_paused = false
	paused = false
	game_time = sky.get_day()
	time_scale = 1.0
	sleep_warp_active = false
	_sim_day_acc = 0.0
	_sky_day_acc = 0.0
	# 初始一步气候热身，让开局 21,600 块温度场立刻处于真实平衡
	planet.step_environment(1.0, sky.get_climate(), {}, sky.get_star_em_sources(sky.get_rotation_deg()), 0.0)
	EventBus.game_started.emit(universe_name)
	state_updated.emit()
	return {"ok": true, "candidates": planet.get_start_candidates(3)}


func begin_universe_generation(p_universe_name: String, p_seed_or_snapshot, p_diff_or_opts = "standard", p_long_river: bool = true) -> void:
	if _generating:
		return
	universe_name = p_universe_name if not p_universe_name.is_empty() else "新宇宙"
	var p_seed := generate_random_seed()
	var p_diff_id := "standard"
	var p_lr := p_long_river
	if p_seed_or_snapshot is Dictionary:
		var snap: Dictionary = p_seed_or_snapshot
		var yrs := float(snap.get("stable_years", 0.125))
		p_diff_id = "mild" if yrs >= 0.2 else ("harsh" if yrs <= 0.08 else "standard")
		if p_diff_or_opts is Dictionary:
			var opts: Dictionary = p_diff_or_opts
			p_seed = int(opts.get("seed", p_seed))
			tutorial_hints = bool(opts.get("tutorial_hints", tutorial_hints))
			p_lr = bool(opts.get("long_river", true))
	else:
		p_seed = int(p_seed_or_snapshot)
		p_diff_id = str(p_diff_or_opts)
	universe_seed = p_seed
	difficulty_id = p_diff_id
	_generating = true
	_gen_result.clear()
	generation_progress.emit(0.12)
	_gen_thread = Thread.new()
	_gen_thread.start(Callable(self, "_thread_generate").bind(p_seed, p_diff_id, p_lr))


func _thread_generate(p_seed: int, p_diff_id: String, p_long_river: bool) -> void:
	var tmp_sky := SkyModel.new()
	var chaos_d := _chaos_window_for_diff(p_diff_id)
	tmp_sky.create(p_seed, chaos_d)
	var tmp_map := CubeSphereMap.new()
	tmp_map.generate(p_seed)
	tmp_map.step_environment(1.0, tmp_sky.get_climate(), {}, tmp_sky.get_star_em_sources(tmp_sky.get_rotation_deg()), 0.0)
	_gen_result = {"sky": tmp_sky, "map": tmp_map, "diff": p_diff_id, "long_river": p_long_river}


func _finish_async_generation() -> void:
	_gen_thread.wait_to_finish()
	_gen_thread = null
	_generating = false
	sky = _gen_result["sky"]
	planet = _gen_result["map"]
	sim.setup(data, planet, reg_mgr, infra)
	sim.configure_difficulty(str(_gen_result["diff"]), bool(_gen_result["long_river"]))
	alerts.reset()
	is_running = true
	game_started = true
	is_paused = false
	paused = false
	game_time = sky.get_day()
	time_scale = 1.0
	sleep_warp_active = false
	_sim_day_acc = 0.0
	_sky_day_acc = 0.0
	generation_progress.emit(1.0)
	EventBus.game_started.emit(universe_name)
	generation_finished.emit(true)
	state_updated.emit()


func reset() -> void:
	is_running = false
	game_started = false
	is_paused = false
	paused = false
	game_time = 0.0
	sleep_warp_active = false
	time_scale = 1.0
	sim.reset()
	alerts.reset()


func found_civilization(p_center_tid: int, p_civ_name: String = "") -> Dictionary:
	var res := sim.found_civilization(p_center_tid, sky.get_day(), p_civ_name)
	if bool(res["ok"]):
		advance_days(0.05)
		state_updated.emit()
	return res


func get_start_candidates(p_count: int = 3) -> Array[int]:
	return planet.get_start_candidates(p_count)


static func _chaos_window_for_diff(p_diff_id: String) -> float:
	match p_diff_id:
		"mild": return 90.0
		"harsh": return 25.0
		_: return 50.0


# ── 时间控制与单步推进 ────────────────────────────────────

func toggle_pause() -> void:
	is_paused = not is_paused
	paused = is_paused
	if is_paused:
		sleep_warp_active = false
	EventBus.game_paused.emit(is_paused)
	state_updated.emit()


func set_paused(p_paused: bool) -> void:
	is_paused = p_paused
	paused = is_paused
	if is_paused:
		sleep_warp_active = false
	EventBus.game_paused.emit(is_paused)
	state_updated.emit()


func set_time_scale(p_scale: float) -> void:
	sleep_warp_active = false
	time_scale = clampf(p_scale, 1.0, 10.0)
	is_paused = false
	paused = false
	EventBus.time_scale_changed.emit(time_scale)
	state_updated.emit()


func set_sleep_warp(p_active: bool) -> void:
	sleep_warp_active = p_active
	if p_active:
		is_paused = false
		paused = false
	state_updated.emit()


func step_speed(p_dir: int) -> void:
	sleep_warp_active = false
	var idx := 0
	for i in SPEED_PRESETS.size():
		if absf(SPEED_PRESETS[i] - time_scale) < 0.1:
			idx = i
			break
	idx = clampi(idx + p_dir, 0, SPEED_PRESETS.size() - 1)
	set_time_scale(SPEED_PRESETS[idx])


func advance_days(p_days: float) -> void:
	if p_days <= 0.0:
		return
	var prev_phase := sky.get_phase()
	var prev_rev_count := sim.cycle_reviews.size()
	var had_epitaph := not sim.pending_long_river_epitaph.is_empty()
	var had_victory := not sim.victory_type.is_empty()
	var had_gameover := not sim.game_over_reason.is_empty()

	_sky_day_acc += p_days
	_sim_day_acc += p_days

	var max_substeps := maxi(300, int(ceil((_sim_day_acc + _sky_day_acc) * 260.0)) + 32)
	while (_sky_day_acc >= SkyModel.PHYS_DT or _sim_day_acc >= WorldSim.STEP_DAYS) and max_substeps > 0:
		max_substeps -= 1
		if _sky_day_acc >= SkyModel.PHYS_DT:
			_sky_day_acc -= SkyModel.PHYS_DT
			sky.step()
		if _sim_day_acc >= WorldSim.STEP_DAYS:
			_sim_day_acc -= WorldSim.STEP_DAYS
			var sres := sim.step(sky.get_day(), sky)
			if bool(sres.get("wake_warp", false)) and sleep_warp_active:
				sleep_warp_active = false
				time_scale = 1.0
			# 每步后评估告警（间隔由内部冷却控制，开销极低）
			var al := alerts.evaluate(sky.get_day(), sim.alert_tier, sky.get_climate(), sky.get_observed_forecast(), planet, reg_mgr, sim, infra)
			if bool(al.get("should_wake_warp", false)) and sleep_warp_active:
				sleep_warp_active = false
				time_scale = 1.0
				break
			if not sim.game_over_reason.is_empty() or not sim.pending_long_river_epitaph.is_empty():
				sleep_warp_active = false
				break

	game_time = sky.get_day()
	if sky.get_phase() != prev_phase:
		EventBus.sky_phase_changed.emit(sky.get_phase())
	if sim.cycle_reviews.size() > prev_rev_count:
		cycle_review_ready.emit(sim.cycle_reviews[-1])
	if not had_epitaph and not sim.pending_long_river_epitaph.is_empty():
		long_river_epitaph_ready.emit(sim.pending_long_river_epitaph)
	if not had_victory and not sim.victory_type.is_empty():
		EventBus.victory_achieved.emit(sim.victory_type)
	if not had_gameover and not sim.game_over_reason.is_empty():
		EventBus.game_over.emit(sim.game_over_reason)


# ── 统一区域指令路由器（自动遵守首都实时 / F2 即时 / F1 信使 / 失联禁操！）──

func _dispatch_region_action(p_rid: int, p_action: String, p_params: Dictionary, p_execute_at_day: float = -1.0) -> Dictionary:
	var q := reg_mgr.queue_command(p_rid, p_action, p_params, sky.get_day(), p_execute_at_day)
	if not bool(q["ok"]):
		return q
	if bool(q.get("immediate", false)):
		var res := sim._execute_delivered_command(p_rid, q["cmd"])
		state_updated.emit()
		return res
	state_updated.emit()
	return q


func place_building_at_tile(p_type_id: String, p_tid: int) -> Dictionary:
	var chk := sim.check_placement(p_type_id, p_tid)
	if not bool(chk["ok"]):
		return chk
	return _dispatch_region_action(int(chk["region_id"]), "place_building", {"type_id": p_type_id, "tid": p_tid})


func lay_infra_path(p_start_tid: int, p_end_tid: int, p_infra_id: String, p_snap_to_roads: bool = false) -> Dictionary:
	var rid := reg_mgr.find_region_for_tile(p_start_tid)
	if rid < 0:
		return {"ok": false, "reason": "起点不在任何已建区域半径内"}
	var reg := reg_mgr.get_region(rid)
	if int(reg["link_fidelity"]) == RegionManager.LINK_LOST and rid != reg_mgr.capital_region_id:
		return {"ok": false, "reason": "区域已失联，禁止铺设道路或管线"}
	var def := data.get_tile_infra(p_infra_id)
	if def.is_empty():
		return {"ok": false, "reason": "未知道路/管线类型"}
	var req_t := str(def.get("unlock_tech", ""))
	if not req_t.is_empty() and not sim.unlocked_techs.has(req_t):
		return {"ok": false, "reason": "尚未解锁「%s」" % str(def["name"])}
	var path := infra.compute_l_path_tiles(p_start_tid, p_end_tid)
	var placed := 0
	for tid in path:
		if not reg_mgr.is_tile_in_region(rid, tid):
			continue
		if sim.find_building_at_tile(tid) >= 0:
			continue
		if p_snap_to_roads and str(def["layer"]) != "road":
			var cell := infra.get_cell(tid)
			if cell.is_empty() or str(cell["road_id"]).is_empty():
				continue
		# 检查材料
		var cost: Dictionary = def.get("cost", {})
		var ok_m := true
		for k in cost:
			if float(reg["resources"].get(k, 0.0)) + 0.001 < float(cost[k]):
				ok_m = false
				break
		if not ok_m:
			break
		var r := _dispatch_region_action(rid, "place_tile_infra", {"tid": tid, "infra_id": p_infra_id})
		if bool(r.get("ok", false)):
			placed += 1
	state_updated.emit()
	return {"ok": placed > 0, "placed": placed, "reason": "" if placed > 0 else "无合法可铺设格或材料不足"}


func dismantle_tile_infra(p_tid: int, p_layer: String = "all") -> Dictionary:
	var c := infra.get_cell(p_tid)
	if c.is_empty():
		return {"ok": false, "reason": "此处无道路或管线"}
	var rid := int(c["region_id"])
	if int(reg_mgr.get_region(rid).get("link_fidelity", 0)) == RegionManager.LINK_LOST and rid != reg_mgr.capital_region_id:
		return {"ok": false, "reason": "失联区域禁止拆除"}
	var res := infra.dismantle_tile_infra(p_tid, p_layer)
	state_updated.emit()
	return res


func upgrade_region_hub(p_rid: int) -> Dictionary:
	var reg := reg_mgr.get_region(p_rid)
	if reg.is_empty():
		return {"ok": false, "reason": "区域不存在"}
	var nxt := int(reg["hub_level"]) + 1
	if nxt == 2 and not sim.unlocked_techs.has("l1b_hydraulics_roads"):
		return {"ok": false, "reason": "需解锁「水利、公路与脱水机械」"}
	if nxt == 3 and not sim.unlocked_techs.has("l2a_power_telegraph"):
		return {"ok": false, "reason": "需解锁「电力与电报通信」"}
	var cost := {"concrete": 30.0 * float(nxt), "steel": 20.0 * float(nxt)}
	for k in cost:
		if float(reg["resources"].get(k, 0.0)) < float(cost[k]):
			return {"ok": false, "reason": "材料不足（需 %s %.0f）" % [str(data.get_resource(k).get("name", k)), float(cost[k])]}
	var res := reg_mgr.upgrade_hub_level(p_rid, nxt)
	if bool(res["ok"]):
		for k in cost:
			reg["resources"][k] = float(reg["resources"][k]) - float(cost[k])
		state_updated.emit()
	return res


func set_region_mode(p_rid: int, p_mode_id: String, p_override_kind: String = "temp", p_override_hours: float = 12.0, p_exec_at_day: float = -1.0) -> Dictionary:
	return _dispatch_region_action(p_rid, "set_mode", {"mode_id": p_mode_id, "override_kind": p_override_kind, "override_hours": p_override_hours}, p_exec_at_day)


func unlock_region_manual_override(p_rid: int) -> void:
	reg_mgr.clear_manual_override(p_rid)
	state_updated.emit()


func set_region_priority_order(p_rid: int, p_order: Array) -> Dictionary:
	return _dispatch_region_action(p_rid, "set_priority_order", {"order": p_order})


func set_region_automation_rules(p_rid: int, p_rules: Array) -> Dictionary:
	return _dispatch_region_action(p_rid, "set_automation_rules", {"rules": p_rules})


func issue_turtle_order(p_rid: int, p_target_awake: int, p_keep_classes: Array, p_overflow_rid: int = -1, p_exec_at_day: float = -1.0) -> Dictionary:
	return _dispatch_region_action(p_rid, "turtle_order", {"target_awake": p_target_awake, "keep_classes": p_keep_classes, "overflow_rid": p_overflow_rid}, p_exec_at_day)


func issue_wake_order(p_rid: int, p_target_awake: int = -1, p_force_over_beds: bool = false, p_exec_at_day: float = -1.0) -> Dictionary:
	return _dispatch_region_action(p_rid, "wake_order", {"target_awake": p_target_awake, "force_over_beds": p_force_over_beds}, p_exec_at_day)


func install_building_module(p_bid: int, p_module_id: String) -> Dictionary:
	if not sim.buildings.has(p_bid):
		return {"ok": false, "reason": "建筑不存在"}
	var rid := int(sim.buildings[p_bid]["region_id"])
	return _dispatch_region_action(rid, "install_module", {"bid": p_bid, "module_id": p_module_id})


func upgrade_dehydrator_electric(p_bid: int) -> Dictionary:
	var res := sim.upgrade_dehydrator_electric(p_bid)
	if bool(res["ok"]):
		state_updated.emit()
	return res


func cancel_blueprint(p_bid: int) -> Dictionary:
	var res := sim.cancel_blueprint(p_bid)
	if bool(res["ok"]):
		state_updated.emit()
	return res


func demolish_building(p_bid: int, p_housing_mode: String = "transfer") -> Dictionary:
	if not sim.buildings.has(p_bid):
		return {"ok": false, "reason": "建筑不存在"}
	var rid := int(sim.buildings[p_bid]["region_id"])
	return _dispatch_region_action(rid, "demolish_building", {"bid": p_bid, "housing_mode": p_housing_mode})


func set_building_force_lock(p_bid: int, p_lock: String) -> void:
	if sim.buildings.has(p_bid):
		sim.buildings[p_bid]["force_lock"] = p_lock
		state_updated.emit()


func set_building_priority_override(p_bid: int, p_ov: String) -> void:
	if sim.buildings.has(p_bid):
		sim.buildings[p_bid]["priority_override"] = p_ov
		state_updated.emit()


func set_building_force_repair(p_bid: int, p_force: bool) -> void:
	if sim.buildings.has(p_bid):
		sim.buildings[p_bid]["force_repair"] = p_force
		state_updated.emit()


func set_lab_recipe(p_bid: int, p_recipe_id: String) -> void:
	if sim.buildings.has(p_bid):
		sim.buildings[p_bid]["selected_recipe"] = p_recipe_id
		state_updated.emit()


func set_trunk_station_rule(p_rid: int, p_res_id: String, p_mode: String, p_min_reserve: float, p_target_stock: float) -> void:
	var reg := reg_mgr.get_region(p_rid)
	if not reg.is_empty():
		reg["trunk_rules"][p_res_id] = {"mode": p_mode, "min_reserve": p_min_reserve, "target_stock": p_target_stock}
		state_updated.emit()


func dispatch_expedition(p_hub_bid: int, p_target_block_id: int, p_auto_retreat: bool = true) -> Dictionary:
	if not sim.buildings.has(p_hub_bid):
		return {"ok": false, "reason": "探险中心不存在"}
	var rid := int(sim.buildings[p_hub_bid]["region_id"])
	var rover := 2 if sim.unlocked_techs.has("l4a_nuclear_fortress") else (1 if sim.unlocked_techs.has("l2d_electronics_rad") else 0)
	var res := infra.dispatch_expedition(p_hub_bid, rid, p_target_block_id, sky.get_day(), rover, p_auto_retreat, sim.buildings, planet)
	if bool(res["ok"]):
		state_updated.emit()
	return res


func plan_new_region(p_from_rid: int, p_target_tid: int, p_name: String, p_hub_level: int = 1, p_trunk_type: String = "trunk_trail") -> Dictionary:
	var res := sim.plan_new_region_with_trunk(p_from_rid, p_target_tid, p_name, p_hub_level, p_trunk_type, sky.get_day())
	if bool(res["ok"]):
		state_updated.emit()
	return res


func connect_regions_with_trunk(p_from_rid: int, p_to_rid: int, p_trunk_type: String) -> Dictionary:
	var ra := reg_mgr.get_region(p_from_rid)
	var rb := reg_mgr.get_region(p_to_rid)
	if ra.is_empty() or rb.is_empty():
		return {"ok": false, "reason": "区域不存在"}
	var tdef := data.get_trunk(p_trunk_type)
	var req_t := str(tdef.get("unlock_tech", ""))
	if not req_t.is_empty() and not sim.unlocked_techs.has(req_t):
		return {"ok": false, "reason": "尚未解锁该干线科技"}
	var path := planet.find_block_path(int(ra["center_block_id"]), int(rb["center_block_id"]), sim.unlocked_techs.has("l3b_rail_autonomy"), 220)
	if path.size() < 2:
		return {"ok": false, "reason": "两区域间无法规划通道"}
	var cpb: Dictionary = tdef.get("cost_per_block", {})
	for k in cpb:
		var need := float(cpb[k]) * float(path.size())
		if float(ra["resources"].get(k, 0.0)) < need:
			return {"ok": false, "reason": "出发区干线材料不足"}
	for k in cpb:
		ra["resources"][k] = maxf(0.0, float(ra["resources"][k]) - float(cpb[k]) * float(path.size()))
	var res := infra.create_trunk(p_from_rid, p_to_rid, p_trunk_type, path, data, sim.instant_build_mode)
	if bool(res["ok"]):
		state_updated.emit()
	return res


func start_relocate_capital(p_target_rid: int) -> Dictionary:
	var res := sim.start_relocate_capital(p_target_rid, sky.get_day())
	if bool(res["ok"]):
		state_updated.emit()
	return res


func set_region_tie_policy(p_rid: int, p_kind: String, p_policy: String) -> void:
	var reg := reg_mgr.get_region(p_rid)
	if reg.is_empty():
		return
	if p_kind == "power":
		reg["tie_power_policy"] = p_policy
	elif p_kind == "water":
		reg["tie_water_policy"] = p_policy
	state_updated.emit()


func run_offline_plan_simulation(p_rid: int) -> Dictionary:
	var reg := reg_mgr.get_region(p_rid)
	if reg.is_empty():
		return {"ok": false, "reason": "区域不存在"}
	var fc := get_region_forecast_fan(p_rid)
	return reg_mgr.simulate_plan_offline(
		p_rid, fc, sim.automation_stage,
		sim._region_has_active_type(p_rid, "temp_station"),
		sim._region_dehydrate_rate_h(p_rid) * 30.0,
		float(reg["stats"]["heat_gen_kw"]),
		110.0 if sim.unlocked_techs.has("l2c_thermal_cooling") else 0.0
	)


func get_region_forecast_fan(p_rid: int) -> Dictionary:
	var reg := reg_mgr.get_region(p_rid)
	if reg.is_empty() or not can_open_starmap():
		return {}
	return planet.compute_block_forecast_fan(int(reg["center_block_id"]), sky.get_observed_forecast())


func set_active_research(p_tid: String) -> Dictionary:
	var r := sim.set_active_research(p_tid)
	if bool(r["ok"]):
		state_updated.emit()
	return r


func launch_satellite(p_pad_bid: int, p_sat_kind: String) -> Dictionary:
	var r := sim.launch_satellite(p_pad_bid, p_sat_kind, sky.get_day())
	if bool(r["ok"]):
		state_updated.emit()
	return r


func launch_ark() -> Dictionary:
	var r := sim.launch_interstellar_ark(sky.get_day())
	if bool(r["ok"]):
		EventBus.victory_achieved.emit(sim.victory_type)
		state_updated.emit()
	return r


func step_into_next_civilization() -> Dictionary:
	var r := sim.step_into_next_civilization(sky)
	state_updated.emit()
	if bool(r.get("ok", false)):
		EventBus.cycle_reborn.emit(sim.civ_number, r)
	elif not sim.game_over_reason.is_empty():
		EventBus.game_over.emit(sim.game_over_reason)
	return r


func enter_endless_mode() -> void:
	sim.endless_mode = true
	sim.victory_type = ""
	state_updated.emit()


# ── 只读视图与星空/时间查询 ────────────────────────────────

func can_open_starmap() -> bool:
	return sky.can_open_starmap()


func get_observation_status() -> Dictionary:
	return sky.get_observation_status()


func get_sky_view() -> Dictionary:
	var cl := sky.get_climate()
	cl["day"] = sky.get_day()
	cl["phase"] = sky.live.phase if sky.live != null else "STABLE"
	cl["naked_eye_report"] = sky.get_naked_eye_sky_report()
	cl["engine_mode"] = sky.engine_mode
	cl["engine_thrust"] = sky.engine_accel
	cl["ark_progress"] = sim.ark_progress
	cl["alive_stars"] = sky.get_alive_star_count()
	return cl


func get_forecast_view() -> Dictionary:
	return sky.get_observed_forecast()


func get_ensemble_trajectories(p_days: int = 180) -> Dictionary:
	return sky.get_observed_trajectories(p_days)


func get_bodies_snapshot() -> Array:
	return sky.get_observed_bodies_snapshot()


func get_true_bodies_snapshot() -> Array:
	return sky.get_bodies_snapshot()


func get_star_em_sources() -> Array:
	return sky.get_star_em_sources(sky.get_rotation_deg())


func get_epitaph_summary() -> Dictionary:
	return {
		"universe_name": universe_name,
		"universe_seed": universe_seed,
		"days_survived": int(floor(sky.get_day())),
		"civilization_number": sim.civ_number,
		"civ_name": sim.civ_name,
		"reboot_count": sim.past_civilizations.size(),
		"total_people_ever": sim.historical_total_pop,
		"current_alive": sim.get_total_alive_pop(),
		"total_deaths": sim.get_total_deaths(),
		"techs_done": sim.unlocked_techs.size(),
		"techs_total": data.tech_order.size(),
		"alive_stars": sky.get_alive_star_count(),
		"victory_type": sim.victory_type,
		"reason": sim.game_over_reason if not sim.game_over_reason.is_empty() else str(sim.pending_long_river_epitaph.get("reason", "")),
	}


func set_forecast_focus(p_focus: String) -> void:
	sky.set_forecast_config(sky.obs_noise_scale, p_focus)
	state_updated.emit()


func set_engine_mode(p_mode: String) -> Dictionary:
	var has_mega := false
	for bid in sim.buildings:
		var b: Dictionary = sim.buildings[bid]
		if str(b["type_id"]) == "mega_orbit_engine" and not bool(b["under_construction"]) and not bool(b["damaged"]):
			has_mega = true
			break
	if not has_mega and p_mode != "off":
		return {"ok": false, "reason": "需先在星球层建成「轨道修正推进巨构」"}
	sky.set_engine(p_mode, 1.0 if p_mode != "off" else 0.0)
	sim.orbit_engine_mode = p_mode
	state_updated.emit()
	return {"ok": true, "mode": p_mode}


func format_game_clock() -> String:
	var d: float = sky.get_day()
	var total_days := int(floorf(d))
	var yr := total_days / 400 + 1
	var day_in_yr := total_days % 400 + 1
	var frac_h: float = (d - floorf(d)) * GAME_HOURS_PER_DAY
	var hh := int(floorf(frac_h))
	var mm := int(floorf((frac_h - float(hh)) * 60.0))
	return "Y%d · D%03d · %02d:%02d" % [yr, day_in_yr, hh, mm]


# ── 开发者模式（仅明确开启时生效） ────────────────────────────

func set_developer_mode(p_enabled: bool) -> void:
	developer_mode = p_enabled
	developer_mode_changed.emit(p_enabled)


func dev_grant_resources(p_rid: int = -1, p_amount: float = 200.0) -> void:
	if not developer_mode:
		return
	var rid := p_rid if p_rid >= 0 else reg_mgr.capital_region_id
	var reg := reg_mgr.get_region(rid)
	if reg.is_empty():
		return
	for k in data.storable_resource_ids:
		if k != "dry_body":
			reg["resources"][k] = float(reg["resources"].get(k, 0.0)) + p_amount
	state_updated.emit()


func dev_unlock_all_techs() -> void:
	if not developer_mode:
		return
	for tid in data.tech_order:
		sim.unlock_tech_direct(tid, sky.get_day())
	state_updated.emit()


# ── 存档序列化（Schema v23，res://saves/，SHA-256 校验） ────────

func get_current_day() -> float:
	return sky.get_day()


func to_dict() -> Dictionary:
	return {
		"schema_version": SAVE_SCHEMA_VERSION,
		"universe_name": universe_name,
		"universe_seed": universe_seed,
		"difficulty_id": difficulty_id,
		"time_scale": time_scale,
		"sky": sky.get_state(),
		"planet": planet.to_dict(),
		"sim": sim.to_dict(),
	}


func from_dict(p_state: Dictionary) -> bool:
	if not validate_serialized_state(p_state):
		return false
	universe_name = str(p_state["universe_name"])
	universe_seed = int(p_state["universe_seed"])
	difficulty_id = str(p_state.get("difficulty_id", "standard"))
	time_scale = clampf(float(p_state.get("time_scale", 1.0)), 1.0, 10.0)
	if not sky.load_state(p_state["sky"]):
		return false
	if not planet.from_dict(p_state["planet"]):
		return false
	sim.setup(data, planet, reg_mgr, infra)
	if not sim.from_dict(p_state["sim"]):
		return false
	alerts.reset()
	is_running = true
	game_started = true
	is_paused = false
	paused = false
	game_time = sky.get_day()
	sleep_warp_active = false
	_sim_day_acc = 0.0
	_sky_day_acc = 0.0
	EventBus.game_loaded.emit(universe_name)
	state_updated.emit()
	return true


static func validate_serialized_state(p_state) -> bool:
	if not p_state is Dictionary:
		return false
	if int(p_state.get("schema_version", 0)) != SAVE_SCHEMA_VERSION:
		return false
	for k in ["universe_name", "universe_seed", "sky", "planet", "sim"]:
		if not p_state.has(k):
			return false
	return SkyModel.validate_state(p_state["sky"])
