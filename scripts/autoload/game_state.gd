extends Node
## 第一版全局游戏状态 Autoload：编排 6,534 块 128×128 Cube-Sphere 球面大网格（726 大区 / 1.07 亿格）、纯四体集合轨道预报、
## 电磁波频谱环境计算、六大基础网络与移动小建筑引擎、统一建筑/人口/多维科技/指挥中心水晶模拟、去预设事件告警与存档。

signal state_updated()
signal generation_progress(fraction: float)
signal generation_finished(ok: bool)
signal developer_mode_changed(enabled: bool)

const GameDataScript = preload("res://scripts/sim/game_data.gd")
const SkyModelScript = preload("res://scripts/sim/sky_model.gd")
const CubeSphereMapScript = preload("res://scripts/sim/cube_sphere_map.gd")
const NetworkEngineScript = preload("res://scripts/sim/network_engine.gd")
const WorldSimScript = preload("res://scripts/sim/world_sim.gd")
const AlertEngineScript = preload("res://scripts/sim/alert_engine.gd")

const SETTINGS_PATH := "res://settings.json"
const DIFFICULTY_CONFIG_PATH := "res://resources/configs/scenario_difficulties.tres"
const SAVE_SCHEMA_VERSION := 22
const HOURS_PER_DAY := 30.0               # 游戏 1 天 = 30 游戏小时（自动三班两倒 20h 工 / 10h 休）
const REAL_SECONDS_PER_DAY := 600.0       # 1× 基准倍速下 1 天 = 600 现实秒（10 分钟，180× 现实流速）
const SIM_STEP_DAYS := 0.25
const MAX_PHYS_STEPS_PER_FRAME := 80
const STANDBY_WARP_SCALE := 10000.0       # 超高倍速跃进（10,000×，无缝切入稳态流率积分）
const STANDBY_MAX_STEPS_PER_FRAME := 320
const SPEED_OPTIONS: Array[float] = [0.5, 1.0, 10.0, 60.0, 300.0, 1000.0, 5000.0]

var data: GameDataScript
var sky: SkyModelScript
var planet: CubeSphereMapScript
var net: NetworkEngineScript
var sim: WorldSimScript
var alerts: AlertEngineScript

var game_started: bool = false
var paused: bool = true
var game_time: float = 0.0
var time_scale: float = 1.0
var standby_warp_active: bool = false
var universe_name: String = "未命名宇宙"
var scenario_info: Dictionary = {}
var tutorial_hints: bool = true
var developer_mode: bool = false
var current_screen: String = ""
var settings_return_scene: String = "res://scenes/main_menu/initial_menu.tscn"
var recent_messages: Array = []

var _runtime_settings: Dictionary = {}
var _phys_acc: float = 0.0
var _sim_acc: float = 0.0
var _last_autosave_day: int = 0
var _last_emitted_day: int = -1
var _last_phase: String = ""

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
		standby_warp_active = false
		return
	var eff_scale := STANDBY_WARP_SCALE if standby_warp_active else time_scale
	var max_steps := STANDBY_MAX_STEPS_PER_FRAME if standby_warp_active else MAX_PHYS_STEPS_PER_FRAME
	var days_delta := (p_delta / REAL_SECONDS_PER_DAY) * eff_scale
	advance_days(days_delta, max_steps)


# ── 新游戏与后台宇宙推演 ────────────────────────────

static func generate_random_seed() -> int:
	var rng := RandomNumberGenerator.new()
	rng.randomize()
	return rng.randi_range(100000, 999999)


static func parse_seed_input(p_raw: String) -> int:
	var s := p_raw.strip_edges()
	if s.is_empty():
		return generate_random_seed()
	if s.is_valid_int():
		return int(s)
	return absi(hash(s)) % 9000000 + 100000


func new_game(p_universe_name: String, p_scenario_snapshot: Dictionary = {}, p_options: Dictionary = {}) -> bool:
	var scenario := p_scenario_snapshot.duplicate(true)
	if scenario.is_empty():
		scenario = _load_default_scenario_snapshot()
	if scenario.is_empty():
		return false
	var seed_val := int(p_options.get("seed", hash([p_universe_name, Time.get_unix_time_from_system(), randi()])))
	var chaos_day := float(scenario.get("chaos_start_day", 600.0))
	var new_sky := SkyModelScript.new()
	var report: Dictionary
	if bool(p_options.get("skip_validation", false)):
		new_sky.configure(seed_val, int(p_options.get("candidate", 0)), chaos_day)
		report = {"ok": true, "candidate": int(p_options.get("candidate", 0))}
	else:
		report = new_sky.create(seed_val, chaos_day)
	var new_map := CubeSphereMapScript.new()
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
	var chaos_day := float(scenario.get("chaos_start_day", 600.0))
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
	var s := SkyModelScript.new()
	var rep: Dictionary = s.create(seed_val, chaos_day, func(f: float) -> void:
		_gen_mutex.lock()
		_gen_progress = f * 0.90
		_gen_mutex.unlock()
	)
	var m := CubeSphereMapScript.new()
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
		p_candidate: int, p_sky: SkyModelScript, p_map: CubeSphereMapScript) -> void:
	universe_name = p_name
	scenario_info = p_scenario.duplicate(true)
	scenario_info["seed"] = p_seed
	scenario_info["candidate"] = p_candidate
	tutorial_hints = bool(p_options.get("tutorial_hints", _runtime_settings.get("tutorial_hints", true)))
	sky = p_sky
	planet = p_map
	net = NetworkEngineScript.new()
	net.setup(data, planet)
	sim = WorldSimScript.new()
	sim.setup(data, planet, net)
	alerts = AlertEngineScript.new()
	alerts.reset()
	sky.set_forecast_config(sim.compute_obs_noise_scale(), "balanced")
	sky.fill_forecast_now()
	game_time = 0.0
	standby_warp_active = false
	_phys_acc = 0.0
	_sim_acc = 0.0
	_last_autosave_day = 0
	_last_emitted_day = 0
	_last_phase = sky.get_phase()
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
	standby_warp_active = false
	game_time = 0.0
	_phys_acc = 0.0
	_sim_acc = 0.0
	sky = null
	planet = null
	net = null
	sim = null
	alerts = null
	recent_messages.clear()


# ── 主循环推进 ──────────────────────────────────────

func advance_days(p_days: float, p_max_steps: int = 0) -> void:
	if not game_started or not is_founded() or is_game_over():
		return
	var was_paused := paused
	var high_speed := standby_warp_active or time_scale > 60.0 or p_days > 2.0
	_phys_acc += maxf(0.0, p_days)
	var steps := 0
	while _phys_acc >= SkyModelScript.PHYS_DT - 1e-9 and (p_max_steps <= 0 or steps < p_max_steps):
		if high_speed:
			sky.step_fast_no_forecast()
		else:
			sky.step()
		_phys_acc -= SkyModelScript.PHYS_DT
		_sim_acc += SkyModelScript.PHYS_DT
		game_time = sky.get_day()
		steps += 1
		if _sim_acc >= SIM_STEP_DAYS - 1e-9:
			_run_sim_step(SIM_STEP_DAYS, high_speed)
			_sim_acc -= SIM_STEP_DAYS
			if is_game_over() or (not was_paused and paused):
				break
	var cur_day := int(floor(game_time))
	if cur_day != _last_emitted_day:
		_last_emitted_day = cur_day
		_check_autosave(cur_day)
		state_updated.emit()


func _run_sim_step(p_dt: float, p_high_speed: bool = false) -> void:
	var climate := sky.get_climate()
	var sres := sim.step(p_dt, game_time, climate, sky, p_high_speed)

	# 同步轨道衰减阵列与轨道修正推力到天空层
	sky.set_planetary_defenses("off", 0.0, sim.active_shield_strength)
	if sky.engine_mode != "off":
		sky.set_engine(sky.engine_mode, sim.active_engine_thrust)

	# 处理天体碰撞融合与耀斑真实物理事件
	for cev in sky.pop_cosmic_events():
		var ckind := str(cev.get("kind", ""))
		if ckind == "merger":
			var msg := "☢ 恒星正面碰撞！%s，诞生「%s」（剩余 %d 颗恒星），能浪约 %.0f 天后抵达！" % [
				str(cev.get("label", "")), str(cev.get("new_star_name", "蓝巨合星")),
				int(cev.get("remaining_stars", 2)), float(cev.get("arrive_days", 10.0))
			]
			_post_message(msg, "critical")
			sim.add_chronicle(game_time, "chaos", "恒星正面碰撞融合", msg)
			EventBus.cosmic_cataclysm.emit(ckind, cev)
			if bool(_runtime_settings.get("auto_pause_critical", true)):
				_force_pause()
		elif ckind == "flare":
			var fmsg := "☀ 双星潮汐耀斑：%s，高能辐射能浪约 %.0f 天后抵达！" % [
				str(cev.get("label", "")), float(cev.get("arrive_days", 8.0))
			]
			_post_message(fmsg, "warn")
			sim.add_chronicle(game_time, "chaos", "双星潮汐耀斑", fmsg)
			EventBus.cosmic_cataclysm.emit(ckind, cev)

	for bid in sres["damaged_now"]:
		if sim.buildings.has(bid):
			var bn := str(data.get_building(str(sim.buildings[bid]["type"])).get("name", ""))
			_post_message("%s 内部温辐超阈值损坏（人货同灭，需所属网络中心耗材派修）！" % bn, "critical")
	for bid in sres.get("built_now", []):
		if sim.buildings.has(bid):
			var bn := str(data.get_building(str(sim.buildings[bid]["type"])).get("name", ""))
			_post_message("竣工落成：%s" % bn, "good")

	var fc := sky.get_observed_forecast()
	var newly := alerts.evaluate(game_time, sim.alert_tier, climate, fc, planet, sim, net)
	for al in newly:
		_post_message(str(al["text"]), str(al["level"]))
		if str(al["level"]) == "critical" and standby_warp_active:
			standby_warp_active = false
			if bool(_runtime_settings.get("auto_pause_critical", true)):
				_force_pause()

	var phase := sky.get_phase()
	if phase != _last_phase:
		_last_phase = phase
		if phase == SkyModelScript.PHASE_CHAOTIC:
			_post_message("远距恒星侵入内系！恒纪元平衡被自然打破，乱纪元降临！", "critical")
			sim.add_chronicle(game_time, "chaos", "乱纪元降临", "远距外星在真实四体引力下侵入内系，长恒纪元终结。")
			EventBus.sky_phase_changed.emit(phase)
			if bool(_runtime_settings.get("auto_pause_critical", true)):
				_force_pause()

	if not str(sres["victory"]).is_empty():
		_force_pause()
		EventBus.victory_achieved.emit(str(sres["victory"]))
		state_updated.emit()
	if not str(sres["game_over"]).is_empty():
		_force_pause()
		EventBus.game_over.emit(str(sres["game_over"]))
		state_updated.emit()


func _force_pause() -> void:
	standby_warp_active = false
	if not paused:
		paused = true
		EventBus.game_paused.emit(true)


func _post_message(p_text: String, p_level: String = "info") -> void:
	recent_messages.append({"day": int(floor(game_time)), "text": p_text, "level": p_level})
	while recent_messages.size() > 14:
		recent_messages.pop_front()
	EventBus.message_posted.emit(p_text, p_level)


func _check_autosave(p_day: int) -> void:
	var interval := int(_runtime_settings.get("auto_save_interval_days", 100))
	if interval <= 0 or p_day <= 0:
		return
	if p_day - _last_autosave_day >= interval:
		_last_autosave_day = p_day
		SaveManager.save_game(self, "自动存档_Day%d" % p_day, universe_name)


var locked_region_id: int = -1


func set_locked_region(p_region_id: int) -> void:
	locked_region_id = p_region_id
	state_updated.emit()


func get_star_em_sources() -> Array:
	return sky.get_star_em_sources(sky.get_rotation_deg()) if sky != null else []


func get_region_view(p_region_id: int) -> Dictionary:
	if planet == null:
		return {}
	var reg := planet.get_region(p_region_id)
	if reg.is_empty():
		return {}
	var f := int(reg["face"])
	var ru := int(reg["ru"])
	var rv := int(reg["rv"])
	var span := CubeSphereMapScript.BLOCKS_PER_REGION_EDGE
	var t_sum := 0.0
	var r_sum := 0.0
	var ir_sum := 0.0
	var vis_sum := 0.0
	var uv_sum := 0.0
	var x_sum := 0.0
	var frozen := 0
	var dry := 0
	var raining := 0
	var monitored := 0
	var explored := 0
	var total_b := span * span
	for dbv in span:
		for dbu in span:
			var bid := (f * CubeSphereMapScript.BLOCKS_PER_EDGE + rv * span + dbv) * CubeSphereMapScript.BLOCKS_PER_EDGE + ru * span + dbu
			t_sum += planet.blk_temp_c[bid]
			r_sum += planet.blk_rad_msv[bid]
			ir_sum += planet.blk_em_ir[bid]
			vis_sum += planet.blk_em_vis[bid]
			uv_sum += planet.blk_em_uv[bid]
			x_sum += planet.blk_em_x[bid]
			if planet.blk_water_state[bid] == CubeSphereMapScript.WATER_FROZEN:
				frozen += 1
			elif planet.blk_water_state[bid] == CubeSphereMapScript.WATER_DRY:
				dry += 1
			if planet.blk_weather[bid] in [CubeSphereMapScript.WEATHER_RAIN, CubeSphereMapScript.WEATHER_SNOW]:
				raining += 1
			if planet.has_quantitative_temp(bid):
				monitored += 1
			if planet.is_block_explored(bid):
				explored += 1
	var b_count := 0
	if sim != null:
		for bid_k in sim.buildings:
			var b: Dictionary = sim.buildings[bid_k]
			if CubeSphereMapScript.region_id_of(int(b["face"]), int(b["u"]), int(b["v"])) == p_region_id:
				b_count += 1
	var out := reg.duplicate(true)
	out["avg_temp_c"] = t_sum / float(total_b)
	out["avg_rad_msv"] = r_sum / float(total_b)
	out["em_ir_wm2"] = ir_sum / float(total_b)
	out["em_vis_wm2"] = vis_sum / float(total_b)
	out["em_uv_wm2"] = uv_sum / float(total_b)
	out["em_xray_wm2"] = x_sum / float(total_b)
	out["frozen_blocks"] = frozen
	out["dry_blocks"] = dry
	out["precip_blocks"] = raining
	out["monitored_blocks"] = monitored
	out["explored_blocks"] = explored
	out["building_count"] = b_count
	return out


# ── 时间控制 ────────────────────────────────────────

func toggle_pause() -> void:
	if not game_started or is_game_over():
		return
	paused = not paused
	EventBus.game_paused.emit(paused)
	state_updated.emit()


func set_time_scale(p_scale: float) -> void:
	standby_warp_active = false
	time_scale = clampf(p_scale, 0.5, 10000.0)
	EventBus.time_scale_changed.emit(time_scale)
	state_updated.emit()


func set_standby_warp(p_enabled: bool) -> void:
	standby_warp_active = p_enabled
	if p_enabled and paused:
		paused = false
		EventBus.game_paused.emit(false)
	state_updated.emit()


func step_speed(p_dir: int) -> void:
	var idx := 0
	for i in SPEED_OPTIONS.size():
		if absf(SPEED_OPTIONS[i] - time_scale) < 0.2:
			idx = i
	idx = clampi(idx + p_dir, 0, SPEED_OPTIONS.size() - 1)
	set_time_scale(SPEED_OPTIONS[idx])


# ── 玩家公开操作 API ────────────────────────────────

func is_founded() -> bool:
	return sim != null and sim.founded_tid >= 0


func is_game_over() -> bool:
	return sim != null and not sim.game_over_reason.is_empty()


func get_game_over_reason() -> String:
	return sim.game_over_reason if sim != null else ""


func get_start_candidates() -> Array[int]:
	return planet.get_start_candidates(3) if planet != null else []


func describe_tile(p_tid: int) -> Dictionary:
	return planet.describe_tile(p_tid) if planet != null else {}


func found_civilization(p_tid: int) -> Dictionary:
	if sim == null:
		return {"ok": false, "reason": "游戏未初始化"}
	var res := sim.found_civilization(p_tid)
	if res["ok"]:
		_post_message("第 %d 号文明落成！指挥中心、初始居所与三大基础网络已直连，按空格推进时间。" % sim.civilization_number, "good")
		state_updated.emit()
	return res


func get_buildable_list() -> Array:
	var out: Array = []
	if data == null or sim == null:
		return out
	for bid in data.building_order:
		var def := data.get_building(bid)
		if not bool(def.get("buildable", true)):
			continue
		if not developer_mode and not sim.is_building_unlocked(bid):
			continue
		var cost: Dictionary = def.get("cost", {})
		out.append({
			"id": bid,
			"name": str(def.get("name", bid)),
			"category": str(def.get("category", "industry")),
			"size": int(def.get("size", 2)),
			"cost": cost,
			"affordable": sim.can_afford(cost),
			"workers": int(def.get("workers", 0)),
			"power_kw": float(def.get("power_kw", 0.0)),
			"water_m3": float(def.get("water_m3", 0.0)),
			"description": str(def.get("description", "")),
		})
	return out


func place_building_at_tile(p_type_id: String, p_tid: int) -> Dictionary:
	if sim == null:
		return {"ok": false, "reason": "未初始化"}
	var c := CubeSphereMapScript.id_to_tile(p_tid)
	var res := sim.place_building(p_type_id, c.x, c.y, c.z, developer_mode)
	if res["ok"]:
		var bn := str(data.get_building(p_type_id).get("name", p_type_id))
		var sz := int(data.get_building(p_type_id).get("size", 8))
		var tag := "蓝图动工" if bool(res.get("under_construction", false)) else "建成"
		_post_message("%s：%s（%dm×%dm）" % [tag, bn, sz, sz], "info")
		state_updated.emit()
	return res


func dispatch_expedition(p_hub_id: int, p_target_block_id: int) -> Dictionary:
	if sim == null or net == null:
		return {"ok": false, "reason": "未初始化"}
	var cchk := sim._check_comm_control(p_hub_id, developer_mode)
	if not cchk["ok"]:
		return cchk
	var res := net.dispatch_expedition(p_hub_id, p_target_block_id, sim.buildings, sim.get_rover_tier())
	if res["ok"]:
		_post_message("探险队已出发勘探 1,200m 区块 #%d（单程 %.1f km，自动返航）" % [p_target_block_id, float(res["dist_km"])], "info")
		state_updated.emit()
	return res


func set_hub_automation_rules(p_hub_id: int, p_rules: Array) -> Dictionary:
	if sim == null or net == null:
		return {"ok": false, "reason": "未初始化"}
	var cchk := sim._check_comm_control(p_hub_id, developer_mode)
	if not cchk["ok"]:
		return cchk
	var res := net.set_hub_automation_rules(p_hub_id, p_rules, sim.get_automation_stage())
	if res["ok"]:
		_post_message("网络中心 #%d 本地自动化预案已更新（%d 条规则）" % [p_hub_id, int(res["count"])], "good")
		state_updated.emit()
	return res


func set_hub_mode(p_hub_id: int, p_mode: String) -> Dictionary:
	if sim == null or net == null:
		return {"ok": false, "reason": "未初始化"}
	var cchk := sim._check_comm_control(p_hub_id, developer_mode)
	if not cchk["ok"]:
		return cchk
	var res := net.set_hub_mode(p_hub_id, p_mode, sim.get_automation_stage())
	if res["ok"]:
		state_updated.emit()
	return res


func launch_satellite(p_kind: String) -> Dictionary:
	if sim == null:
		return {"ok": false, "reason": "未初始化"}
	var res := sim.launch_satellite(p_kind, game_time)
	if res["ok"]:
		if p_kind == "comm" and planet != null:
			planet.satellite_comm_active = true
		elif p_kind == "telescope" and sky != null:
			sky.obs_stage = 2
		_post_message("轨道火箭发射成功：%s 卫星入轨运行！" % p_kind, "good")
		state_updated.emit()
	return res


func can_open_starmap() -> bool:
	return sky != null and sky.can_open_starmap(developer_mode)


func get_observation_status() -> Dictionary:
	return sky.get_observation_status() if sky != null else {}


func lay_conduit_line(p_net_type: String, p_hub_id: int, p_start_tid: int, p_goal_tid: int, p_conduit_id: String = "", p_dir_mode: String = "auto") -> Dictionary:
	if sim == null or net == null:
		return {"ok": false, "reason": "未初始化"}
	var cid := p_conduit_id if not p_conduit_id.is_empty() else data.get_conduit_for_network(p_net_type)
	var cdef := data.get_conduit(cid)
	var res := net.lay_line_between(p_net_type, p_hub_id, p_start_tid, p_goal_tid, cid, sim.buildings, p_dir_mode)
	if res["ok"]:
		var tiles_built := int(res.get("cost_tiles", 1))
		var base_cost: Dictionary = cdef.get("cost", {})
		var scaled: Dictionary = {}
		for rid in base_cost:
			scaled[rid] = float(base_cost[rid]) * maxf(1.0, float(tiles_built) * 0.25)
		sim.spend(scaled)
		_post_message("铺设 %s 线路 #%d（判定方向：%s）" % [
			str(data.get_network(p_net_type).get("name", p_net_type)),
			int(res["line_id"]), str(res["mode"])
		], "info")
		state_updated.emit()
	return res


func place_single_conduit(p_conduit_id: String, p_tid: int, p_dir_mode: String = "auto") -> Dictionary:
	if sim == null or net == null:
		return {"ok": false, "reason": "未初始化"}
	if not developer_mode and not sim.is_conduit_unlocked(p_conduit_id):
		return {"ok": false, "reason": "尚未解锁该等级线网设施"}
	var cdef := data.get_conduit(p_conduit_id)
	var cost: Dictionary = cdef.get("cost", {})
	if not sim.can_afford(cost):
		return {"ok": false, "reason": "建材不足（需 %s）" % data.format_cost(cost)}
	var res := net.place_conduit_tile(p_conduit_id, p_tid, p_dir_mode, sim.buildings)
	if res["ok"]:
		sim.spend(cost)
		net.recompute_topology(sim.buildings)
		state_updated.emit()
	return res


func inspect_line(p_line_id: int) -> Dictionary:
	return net.inspect_line(p_line_id, sim.buildings) if net != null and sim != null else {}


func inspect_conduit_tile(p_tid: int) -> Dictionary:
	return net.inspect_conduit_tile(p_tid, sim.buildings) if net != null and sim != null else {}


func dismantle_conduit_tile(p_conduit_id: String, p_tid: int) -> Dictionary:
	if net == null or sim == null:
		return {"ok": false, "reason": "未初始化"}
	var res := net.dismantle_conduit_tile(p_conduit_id, p_tid, sim.buildings)
	if res["ok"]:
		var cost: Dictionary = res.get("cost", {})
		for rid in cost:
			sim.resources[rid] = float(sim.resources.get(rid, 0.0)) + float(cost[rid]) * 0.5
		var cname := str(data.get_conduit(p_conduit_id).get("name", p_conduit_id))
		_post_message("已拆除线网小建筑：%s（回收 50%% 建材）" % cname, "info")
		state_updated.emit()
	return res


func inspect_moving_unit(p_unit_id: int) -> Dictionary:
	return net.inspect_moving_unit(p_unit_id, sim.buildings) if net != null and sim != null else {}


func inspect_expedition(p_exp_id: int) -> Dictionary:
	return net.inspect_expedition(p_exp_id, sim.buildings) if net != null and sim != null else {}


func set_line_disabled(p_line_id: int, p_disabled: bool) -> Dictionary:
	var res := net.set_line_disabled(p_line_id, p_disabled)
	if res["ok"]:
		net.recompute_topology(sim.buildings)
		state_updated.emit()
	return res


func dismantle_line(p_line_id: int, p_force_discard: bool) -> Dictionary:
	var res := net.dismantle_line(p_line_id, p_force_discard, sim.buildings)
	if res["ok"]:
		_post_message("已拆除线路 #%d%s" % [p_line_id, "（已强制丢弃在途物资）" if p_force_discard else ""], "info")
		state_updated.emit()
	return res


func upgrade_building(p_bid: int) -> Dictionary:
	var res := sim.upgrade_building(p_bid, developer_mode)
	if res["ok"]:
		state_updated.emit()
	return res


func reinforce_building(p_bid: int) -> Dictionary:
	var res := sim.reinforce_building(p_bid, developer_mode)
	if res["ok"]:
		state_updated.emit()
	return res


func install_building_buffer(p_bid: int, p_kind: String) -> Dictionary:
	var res := sim.install_building_buffer(p_bid, p_kind, developer_mode)
	if res["ok"]:
		state_updated.emit()
	return res


func set_hub_building_priority(p_hub_id: int, p_bid: int, p_prio: int) -> Dictionary:
	if sim == null:
		return {"ok": false, "reason": "未初始化"}
	var res := sim.set_hub_building_priority(p_hub_id, p_bid, p_prio, developer_mode)
	if res["ok"]:
		state_updated.emit()
	return res


func get_hub_highlight_data(p_hub_id: int) -> Dictionary:
	if sim == null or net == null:
		return {}
	return net.get_hub_highlight_data(p_hub_id, sim.buildings)


func set_building_priority(p_bid: int, p_prio: int) -> Dictionary:
	var res := sim.set_building_priority(p_bid, p_prio, developer_mode)
	if res["ok"]:
		state_updated.emit()
	return res


func set_building_enabled(p_bid: int, p_enabled: bool) -> Dictionary:
	var res := sim.set_building_enabled(p_bid, p_enabled, developer_mode)
	if res["ok"]:
		state_updated.emit()
	return res


func cancel_blueprint(p_bid: int) -> Dictionary:
	var res := sim.cancel_blueprint(p_bid, developer_mode)
	if res["ok"]:
		_post_message("已取消蓝图施工并全额退还建材（%s）" % data.format_cost(res.get("refunded", {})), "good")
		state_updated.emit()
	return res


func demolish_building(p_bid: int, p_resident_action: String = "transfer") -> Dictionary:
	var res := sim.demolish_building(p_bid, p_resident_action, developer_mode)
	if res["ok"]:
		state_updated.emit()
	return res


func set_hub_safe_auto_repair(p_hub_id: int, p_safe: bool) -> void:
	if sim != null and not sim._check_comm_control(p_hub_id, developer_mode)["ok"]:
		return
	if net != null and net.set_hub_safe_auto_repair(p_hub_id, p_safe):
		state_updated.emit()


func manual_dispatch_repair(p_hub_id: int, p_target_bid: int) -> Dictionary:
	if sim != null:
		var cchk := sim._check_comm_control(p_hub_id, developer_mode)
		if not cchk["ok"]:
			return cchk
	var res := net.manual_dispatch_repair(p_hub_id, p_target_bid, sim.buildings)
	if res["ok"]:
		_post_message("已手动派出应急维修移动小建筑！", "info")
		state_updated.emit()
	return res


func set_dehydrate_mode(p_mode: String) -> void:
	if sim != null and p_mode in ["idle", "dehydrate", "rehydrate"]:
		sim.dehydrate_mode = p_mode
		state_updated.emit()


func set_commander_dehydrated_count(p_count: int) -> Dictionary:
	var res := sim.set_commander_dehydrated_count(p_count)
	if res["ok"]:
		state_updated.emit()
	return res


func set_cc_supply_config(p_count: int, p_dispatch: bool) -> Dictionary:
	var res := sim.set_cc_supply_config(p_count, p_dispatch)
	if res["ok"]:
		state_updated.emit()
	return res


func trigger_cc_reboot() -> Dictionary:
	var res := sim.trigger_cc_reboot(game_time)
	if res["ok"]:
		_post_message("第 %d 号文明从指挥中心分割储备重启！" % int(res["civ_number"]), "good")
		state_updated.emit()
	return res


func unlock_tech(p_tech_id: String) -> Dictionary:
	var res := sim.unlock_tech(p_tech_id, game_time)
	if res["ok"]:
		sky.set_forecast_config(sim.compute_obs_noise_scale())
		_post_message("解锁科技：%s" % str(res["tech"]["name"]), "good")
		state_updated.emit()
	return res


func set_forecast_focus(p_focus: String) -> void:
	if sky != null and p_focus in SkyModelScript.FORECAST_FOCUS_MODES:
		sky.set_forecast_config(sim.compute_obs_noise_scale(), p_focus)
		sky.fill_forecast_now()
		state_updated.emit()


func set_engine_mode(p_mode: String) -> Dictionary:
	if sky == null or sim == null:
		return {"ok": false, "reason": "未初始化"}
	if p_mode != "off" and sim.active_engine_thrust <= 0.01 and not developer_mode:
		return {"ok": false, "reason": "需建成并运行 32×32「轨道修正推进巨构」方可点火变轨"}
	var thrust := maxf(sim.active_engine_thrust, 1.5 if developer_mode else 0.0)
	sky.set_engine(p_mode, thrust, true)
	sky.fill_forecast_now()
	state_updated.emit()
	return {"ok": true}


func enter_endless_mode() -> void:
	if sim != null:
		sim.endless_mode = true
		state_updated.emit()


func save_blueprint(p_name: String, p_center_bid: int) -> Dictionary:
	var res := sim.save_blueprint(p_name, p_center_bid)
	if res["ok"]:
		_post_message("蓝图「%s」已保存（含 %d 座设施）" % [p_name, int(res["count"])], "good")
		state_updated.emit()
	return res


func apply_blueprint(p_name: String, p_tid: int) -> Dictionary:
	var res := sim.apply_blueprint(p_name, p_tid)
	if res["ok"]:
		_post_message("已按蓝图「%s」批量建造 %d 座设施" % [p_name, int(res["built"])], "good")
		state_updated.emit()
	return res


# ── 视图查询 API（供 HUD、GlobeView、StarmapView 使用） ────

func get_sky_view() -> Dictionary:
	if sky == null:
		return {}
	var phen := sky.get_phenomenon()
	var day := sky.get_day()
	var hour_f := fposmod(day, 1.0) * HOURS_PER_DAY
	var obs := sky.get_observation_status()
	return {
		"day": day,
		"hour": int(floor(hour_f)),
		"minute": int(floor((hour_f - floor(hour_f)) * 60.0)),
		"shift_index": int(floor(hour_f / 10.0)),
		"year": int(floor(day / SkyModelScript.YEAR_DAYS)) + 1,
		"universe_seed": sky.universe_seed,
		"star_system_index": sky.star_system_index,
		"alive_stars": sky.get_alive_star_count(),
		"single_star_stable_days": sky.single_star_stable_days,
		"nova_waves": sky.get_active_nova_waves(),
		"phase": sky.get_phase(),
		"is_chaotic": sky.is_chaotic(),
		"days_until_chaos": sky.get_days_until_chaos(),
		"title": phen["title"],
		"marvels": phen["marvels"],
		"climate": phen["climate"],
		"stars": phen["stars"],
		"rotation_deg": sky.get_rotation_deg(),
		"engine_mode": sky.engine_mode,
		"engine_thrust": sim.active_engine_thrust if sim != null else 0.0,
		"shield_strength": sim.active_shield_strength if sim != null else 0.0,
		"ark_progress": sim.ark_progress if sim != null else 0.0,
		"metrics": sky.get_orbit_metrics(),
		"civilization_number": sim.civilization_number if sim != null else 184,
		"standby_warp": standby_warp_active,
		"observation": obs,
	}


func get_forecast_view() -> Dictionary:
	if sky == null:
		return {}
	return sky.get_forecast() if developer_mode else sky.get_observed_forecast()


func get_ensemble_trajectories(p_max_days: int = 220) -> Dictionary:
	if sky == null:
		return {"stars": [], "planet_fan": []}
	return sky.get_ensemble_trajectories(p_max_days) if developer_mode else sky.get_observed_trajectories(p_max_days)


func get_bodies_snapshot() -> Array:
	if sky == null:
		return []
	return sky.get_bodies_snapshot() if developer_mode else sky.get_observed_bodies_snapshot()


## 始终返回真实物理恒星坐标（供 3D 星球实时日光与天象渲染，不受望远镜星图观测锁定影响）
func get_true_bodies_snapshot() -> Array:
	return sky.get_bodies_snapshot() if sky != null else []


func get_building_inspector_view(p_bid: int) -> Dictionary:
	if sim == null or not sim.buildings.has(p_bid):
		return {}
	var b: Dictionary = sim.buildings[p_bid]
	var def := data.get_building(str(b["type"]))
	var blk := planet.get_block_at(int(b["face"]), int(b["u"]), int(b["v"]))
	var cs: Dictionary = net.comm_status.get(p_bid, {"connected": false, "can_read": false, "can_control": false, "delay_min": -1, "wireless": false})
	var links: Dictionary = net.building_links.get(p_bid, {})
	var hub_st: Dictionary = net.hub_states.get(p_bid, {})
	var can_read := bool(cs.get("can_read", false)) or p_bid == sim.cc_id
	var can_control := bool(cs.get("can_control", false)) or p_bid == sim.cc_id
	var read_only := can_read and not can_control
	var disconnected := (not can_read) and (not can_control)
	var display_b: Dictionary = b
	if disconnected and not (b.get("last_comm_snapshot", {}) as Dictionary).is_empty():
		# 断网失联铁律（无上行）：界面仅定格显示失联前最后回传的历史快照！
		display_b = b.duplicate(true)
		var snap: Dictionary = b["last_comm_snapshot"]
		for k in ["internal_temp_c", "efficiency", "factors", "enabled", "damaged", "under_construction", "build_progress", "assigned_workers", "last_heat_applied_kw", "last_cool_applied_kw"]:
			if snap.has(k):
				display_b[k] = snap[k]
	return {
		"building": display_b,
		"def": def,
		"block": blk,
		"comm": cs,
		"can_read": can_read,
		"can_control": can_control,
		"read_only": read_only,
		"disconnected": disconnected,
		"snapshot_day": float((b.get("last_comm_snapshot", {}) as Dictionary).get("day", game_time)),
		"links": links,
		"hub": hub_st,
		"automation_stage": sim.get_automation_stage(),
	}


func get_epitaph_summary() -> Dictionary:
	return {
		"universe_name": universe_name,
		"universe_seed": sky.universe_seed if sky != null else 0,
		"days_survived": int(floor(game_time)),
		"civilization_number": sim.civilization_number if sim != null else 184,
		"reboot_count": sim.reboot_count if sim != null else 0,
		"total_people_ever": sim.total_people_ever if sim != null else 0,
		"current_alive": sim.get_current_alive() if sim != null else 0,
		"techs_done": sim.unlocked_techs.size() if sim != null else 0,
		"techs_total": data.tech_order.size() if data != null else 0,
		"alive_stars": sky.get_alive_star_count() if sky != null else 3,
		"victory_type": sim.victory_type if sim != null else "",
		"reason": get_game_over_reason(),
	}


# ── 开发者工具 ──────────────────────────────────────

func set_developer_mode(p_enabled: bool) -> void:
	developer_mode = p_enabled
	developer_mode_changed.emit(p_enabled)
	state_updated.emit()


func dev_grant_resources() -> void:
	if sim == null:
		return
	for rid in data.resource_order:
		sim.resources[rid] = float(sim.resources.get(rid, 0.0)) + 200.0
	state_updated.emit()


func dev_unlock_all_techs() -> void:
	if sim == null:
		return
	for tid in data.tech_order:
		if not (tid in sim.unlocked_techs):
			sim.unlocked_techs.append(tid)
	sim.alert_tier = 2
	sky.set_forecast_config(sim.compute_obs_noise_scale())
	state_updated.emit()


# ── 运行时设置（res://settings.json） ──────────────────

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
	time_scale = clampf(float(_runtime_settings.get("time_scale", 1.0)), 0.5, 10000.0)


func _load_default_scenario_snapshot() -> Dictionary:
	var cfg = load(DIFFICULTY_CONFIG_PATH)
	if cfg != null and cfg.has_method("create_snapshot"):
		var res: Dictionary = cfg.create_snapshot(&"epic", NAN)
		if res.get("success", false):
			return (res["snapshot"] as Dictionary).duplicate(true)
	return {"id": "epic", "display_name": "标准史诗", "chaos_start_day": 600.0}


# ── Schema 20 序列化与校验（res://saves/） ─────────────

func to_dict() -> Dictionary:
	return {
		"schema_version": SAVE_SCHEMA_VERSION,
		"universe_name": universe_name,
		"game_time": game_time,
		"time_scale": time_scale,
		"tutorial_hints": tutorial_hints,
		"scenario_info": scenario_info.duplicate(true),
		"sky": sky.get_state() if sky != null else {},
		"planet": planet.to_dict() if planet != null else {},
		"sim": sim.to_dict() if sim != null else {},
		"net": net.to_dict() if net != null else {},
		"recent_messages": recent_messages.duplicate(true),
	}


func from_dict(p_state: Dictionary) -> bool:
	if not validate_serialized_state(p_state):
		return false
	var new_sky := SkyModelScript.new()
	if not new_sky.load_state(p_state["sky"]):
		return false
	var new_map := CubeSphereMapScript.new()
	if not new_map.from_dict(p_state["planet"]):
		return false
	var new_net := NetworkEngineScript.new()
	new_net.setup(data, new_map)
	var new_sim := WorldSimScript.new()
	new_sim.setup(data, new_map, new_net)
	if not new_sim.from_dict(p_state["sim"]):
		return false
	new_net.from_dict(p_state["net"], new_sim.buildings)

	sky = new_sky
	planet = new_map
	net = new_net
	sim = new_sim
	alerts = AlertEngineScript.new()
	alerts.reset()
	sky.set_forecast_config(sim.compute_obs_noise_scale(), sky.forecast_focus)
	sky.fill_forecast_now()

	universe_name = str(p_state.get("universe_name", "未命名宇宙"))
	game_time = float(p_state.get("game_time", sky.get_day()))
	time_scale = clampf(float(p_state.get("time_scale", 1.0)), 0.5, 10000.0)
	tutorial_hints = bool(p_state.get("tutorial_hints", true))
	scenario_info = (p_state.get("scenario_info", {}) as Dictionary).duplicate(true)
	recent_messages = (p_state.get("recent_messages", []) as Array).duplicate(true)
	_phys_acc = 0.0
	_sim_acc = 0.0
	_last_autosave_day = int(floor(game_time))
	_last_emitted_day = int(floor(game_time))
	_last_phase = sky.get_phase()
	paused = true
	standby_warp_active = false
	game_started = true
	state_updated.emit()
	return true


func validate_serialized_state(p_state) -> bool:
	if not p_state is Dictionary:
		return false
	if int(p_state.get("schema_version", 0)) != SAVE_SCHEMA_VERSION:
		return false
	for k in ["sky", "planet", "sim", "net"]:
		if not p_state.get(k, null) is Dictionary:
			return false
	return SkyModelScript.validate_state(p_state["sky"])
