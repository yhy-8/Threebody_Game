extends Node
## v4 全局游戏状态 Autoload：编排真实四体天空、恒星碰撞防卫、轨道避撞、无尽宇宙里程碑、跨星系跃迁与 schema 15 存档。

signal state_updated()
signal generation_progress(fraction: float)
signal generation_finished(ok: bool)
signal developer_mode_changed(enabled: bool)

const GameDataScript = preload("res://scripts/sim/game_data.gd")
const KeplerEphemerisScript = preload("res://scripts/sim/kepler_ephemeris.gd")
const SkyModelScript = preload("res://scripts/sim/sky_model.gd")
const PlanetMapScript = preload("res://scripts/sim/planet_map.gd")
const EconomyScript = preload("res://scripts/sim/economy.gd")
const ResearchScript = preload("res://scripts/sim/research.gd")
const ProgressionScript = preload("res://scripts/sim/progression.gd")

const SETTINGS_PATH := "res://settings.json"
const DIFFICULTY_CONFIG_PATH := "res://resources/configs/scenario_difficulties.tres"
const SAVE_SCHEMA_VERSION := 15
const REAL_SECONDS_PER_DAY := 0.5
const ECON_STEP_DAYS := 0.25
const MAX_PHYS_STEPS_PER_FRAME := 64
const HIBERNATION_TIME_SCALE := 32.0
const HIBERNATION_MAX_STEPS_PER_FRAME := 160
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
var hibernation_warp_active: bool = false
var universe_name: String = "未命名宇宙"
var scenario_info: Dictionary = {}
var tutorial_hints: bool = true
var developer_mode: bool = false
var current_screen: String = ""
var settings_return_scene: String = "res://scenes/main_menu/initial_menu.tscn"
var recent_messages: Array = []
var last_rebirth_report: Dictionary = {}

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
		hibernation_warp_active = false
		return
	var warping := economy != null and economy.is_hibernating()
	hibernation_warp_active = warping
	var eff_scale := HIBERNATION_TIME_SCALE if warping else time_scale
	var max_steps := HIBERNATION_MAX_STEPS_PER_FRAME if warping else MAX_PHYS_STEPS_PER_FRAME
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
	hibernation_warp_active = false
	last_rebirth_report.clear()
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
	hibernation_warp_active = false
	game_time = 0.0
	_phys_acc = 0.0
	_econ_acc = 0.0
	sky = null
	planet = null
	economy = null
	research = null
	progression = null
	recent_messages.clear()
	last_rebirth_report.clear()


# ── 推进主循环 ──────────────────────────────────────

func advance_days(p_days: float, p_max_steps: int = 0) -> void:
	if not game_started or not is_founded() or is_game_over():
		return
	var was_paused := paused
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
			if is_game_over() or (not was_paused and paused):
				break
	var cur_day := int(floor(game_time))
	if cur_day != _last_emitted_day:
		_last_emitted_day = cur_day
		_check_autosave(cur_day)
		state_updated.emit()


func _run_econ_step(p_dt: float) -> void:
	var climate := sky.get_climate()
	var engine_firing := sky.engine_mode != "off" and economy.active_engine_units > 0.1
	var esum := economy.step(p_dt, climate, research, engine_firing)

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
	if bool(esum["satellite_lost"]):
		_post_message("警告：强辐射摧毁了 1 颗未受磁层护盾保护的遥测卫星（剩余 %d 颗）！" % economy.satellites, "critical")
		progression.add_chronicle(game_time, "chaos", "遥测卫星失联", "极端辐射风暴摧毁了 1 颗在轨卫星。")
	if int(esum["ark_stage_completed"]) > 0:
		var st := int(esum["ark_stage_completed"])
		_post_message("星海方舟完成第 %d / %d 阶段总装！" % [st, EconomyScript.ARK_STAGES.size()], "good")
		progression.add_chronicle(game_time, "space", "星海方舟第 %d 阶段完工" % st, str(EconomyScript.ARK_STAGES[st - 1]["name"]))

	# 同步行星防卫（磁层护盾 / 轨道镜）到天空物理层
	sky.set_planetary_defenses(economy.mirror_mode, economy.mirror_strength, economy.shield_strength)

	# 处理实时恒星碰撞融合与双星潮汐耀斑事件
	for cev in sky.pop_cosmic_events():
		progression.record_cosmic_cataclysm(cev, game_time)
		var ckind := str(cev.get("kind", ""))
		if ckind == "merger":
			var msg := "☢ 恒星正面碰撞！%s，诞生「%s」（剩余 %d 颗恒星），新星能浪约 %.0f 天后抵达母星！" % [
				str(cev.get("label", "")), str(cev.get("new_star_name", "蓝巨合星")),
				int(cev.get("remaining_stars", 2)), float(cev.get("arrive_days", 10.0))
			]
			_post_message(msg, "critical")
			progression.add_chronicle(game_time, "chaos", "恒星正面碰撞融合", msg)
			EventBus.cosmic_cataclysm.emit(ckind, cev)
			if bool(_runtime_settings.get("auto_pause_critical", true)):
				_force_pause()
		elif ckind == "flare":
			var fmsg := "☀ 双星潮汐掠撞耀斑：%s，高能辐射能浪约 %.0f 天后抵达！" % [
				str(cev.get("label", "")), float(cev.get("arrive_days", 8.0))
			]
			_post_message(fmsg, "warn")
			progression.add_chronicle(game_time, "chaos", "双星潮汐耀斑", fmsg)
			EventBus.cosmic_cataclysm.emit(ckind, cev)

	# 休眠跃进智能自动唤醒
	if economy.is_hibernating():
		var temp := float(climate["temperature"])
		var sev := float(climate["severity"])
		if economy.hibernation_wake_mode == "habitable" and sev <= 0.0 and temp >= 7.0 and temp <= 33.0:
			economy.set_stance("awake")
			hibernation_warp_active = false
			_post_message("恒纪元回归！浸泡池注水，文明自动苏醒！", "good")
			state_updated.emit()
		elif economy.exposed_dried >= 5.0 and temp > 46.0:
			hibernation_warp_active = false
			_post_message("紧急惊醒：露天干体正遭受酷热灼伤！", "critical")
			_force_pause()

	# 文明轮回自动接管（非主动休眠时地表覆灭且火种库幸存 ≥10 干体）
	if bool(esum["needs_rebirth"]):
		_execute_cycle_rebirth(float(esum["rebirth_seed_pop"]), "浩劫击穿地表防线")
		return

	if sky.engine_mode != "off":
		sky.set_engine(sky.engine_mode, economy.active_engine_units)

	var phase := sky.get_phase()
	if phase != _last_phase:
		_last_phase = phase
		if phase == SkyModelScript.PHASE_CHAOTIC:
			_post_message("保护期终结！三颗恒星无缝切入纯四体引力混沌！", "critical")
			progression.add_chronicle(game_time, "chaos", "乱纪元降临", "两颗外星切入引力博弈区，单星稳定保护期终结，宇宙进入真实四体混沌。")
			EventBus.sky_phase_changed.emit(phase)
			if bool(_runtime_settings.get("auto_pause_critical", true)):
				_force_pause()

	var psum := progression.step(p_dt, game_time, sky, planet, economy, research)

	var era := research.get_current_era()
	if era > _last_era:
		_last_era = era
		var ename := data.get_era_name(era)
		_post_message("文明迈入 %s！" % ename, "good")
		progression.add_chronicle(game_time, "era", "迈入%s" % ename, "跨越现实跃迁门槛，科技与文明形态进入新纪元。")
		EventBus.era_changed.emit(era, ename)

	for obj in psum["objectives_completed"]:
		_post_message("目标达成：%s" % str(obj["title"]), "good")
	for ms in psum["milestones_unlocked"]:
		_post_message("★ 宇宙里程碑解锁：《%s》！" % str(ms["title"]), "good")
		EventBus.milestone_unlocked.emit(str(ms["id"]), ms)
	if not (psum["event_triggered"] as Dictionary).is_empty():
		_post_message("待决事件：%s" % str(psum["event_triggered"]["title"]), "warn")
		if bool(_runtime_settings.get("auto_pause_critical", true)):
			_force_pause()
	if not str(psum["game_over"]).is_empty():
		_force_pause()
		EventBus.game_over.emit(str(psum["game_over"]))
		state_updated.emit()


## 执行文明轮回重启：以真实 RK4 物理快进跳过废土灭世期，直至下一次恒纪元苏醒第 N+1 号文明。
func _execute_cycle_rebirth(p_seed_pop: float, p_cause: String) -> Dictionary:
	var old_civ := progression.civilization_number
	var start_day := game_time
	progression.add_chronicle(start_day, "chaos", "第 %d 号文明封存火种" % old_civ,
		"%s，约 %.0f 名干体封存于地下火种库中等待下一次恒纪元。" % [p_cause, p_seed_pop])

	# 用真实物理快进至下一次温和窗口（最多 800 天）
	var slept_days := 0
	var max_sleep := 800
	var found_hab := false
	for d in range(1, max_sleep + 1):
		for _s in SkyModelScript.STEPS_PER_DAY:
			sky.step_fast_no_forecast()
			if not sky.get_catastrophe().is_empty():
				break
		slept_days = d
		if not sky.get_catastrophe().is_empty():
			break
		var cl := sky.get_climate()
		var t := float(cl["temperature"])
		var r := float(cl["radiation"])
		if d >= 18 and t >= 7.0 and t <= 33.0 and r < 2.2:
			found_hab = true
			break

	game_time = sky.get_day()
	_last_phase = sky.get_phase()
	sky.invalidate_forecast()
	sky.fill_forecast_now()

	if not sky.get_catastrophe().is_empty():
		progression.step(0.25, game_time, sky, planet, economy, research)
		_force_pause()
		EventBus.game_over.emit(progression.game_over_reason)
		state_updated.emit()
		return {"ok": false, "reason": progression.game_over_reason}

	progression.civilization_number += 1
	progression.rebirth_count += 1
	var margin := float(research.get_modifiers().get("visible_margin_deg", 10.0))
	var rep := economy.apply_cycle_rebirth(p_seed_pop, margin)
	progression.record_cycle_ruins(rep["cycle_ruins"])
	var rb_ms := progression.unlock_milestone("cycle_reborn", game_time)
	if not rb_ms.is_empty():
		EventBus.milestone_unlocked.emit(str(rb_ms["id"]), rb_ms)
	progression.add_chronicle(game_time, "era", "第 %d 号文明苏醒" % progression.civilization_number,
		"在地下沉睡 %d 天后，%d 名火种同胞重见天日（%s）。前代部分丰碑化为可发掘的文明遗存。" % [
			slept_days, int(rep["survivors"]), "恒纪元降临" if found_hab else "微弱喘息窗口"
		])

	last_rebirth_report = {
		"old_civ": old_civ,
		"new_civ": progression.civilization_number,
		"slept_days": slept_days,
		"survivors": int(rep["survivors"]),
		"ruined_count": int(rep["ruined_count"]),
		"cycle_ruins": rep["cycle_ruins"],
		"cause": p_cause,
	}
	hibernation_warp_active = false
	_post_message("第 %d 号文明在焦土中苏醒（沉睡 %d 天，%d 名火种幸存）！" % [
		progression.civilization_number, slept_days, int(rep["survivors"])
	], "good")
	_force_pause()
	EventBus.cycle_reborn.emit(progression.civilization_number, last_rebirth_report)
	state_updated.emit()
	return {"ok": true, "report": last_rebirth_report}


## 玩家在浩劫中主动封存火种、跨越灭世期重启下一号文明。
func trigger_cycle_seal() -> Dictionary:
	if not game_started or not is_founded() or is_game_over():
		return {"ok": false, "reason": "当前无法执行火种封存"}
	var sev := float(sky.get_climate().get("severity", 0.0))
	if sev <= 0.85 and not developer_mode:
		return {"ok": false, "reason": "仅在严酷浩劫期间（严酷度 > 0.85）可启动文明封存轮回"}
	var seed_cap := minf(economy.get_total_population(), economy.fire_vault_cap)
	if seed_cap < 10.0:
		return {"ok": false, "reason": "需要地下火种库容与人口均不少于 10 人方可保留文明火种"}
	return _execute_cycle_rebirth(seed_cap, "文明在浩劫中主动封存火种")


func _force_pause() -> void:
	hibernation_warp_active = false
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


# ── 公开游戏操作 API ────────────────────────────────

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
		progression.add_chronicle(0.0, "found", "第 %d 号文明火种点燃" % progression.civilization_number,
			"在母星确立发源地。当前气候温和，口粮可供维持 43 天。")
		progression.step(0.0, 0.0, sky, planet, economy, research)
		_post_message("第 %d 号文明发源地已确立！按空格开始推进时间。" % progression.civilization_number, "good")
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
			"underground": bool(def.get("underground", false)),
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
	economy.set_awake_target(p_ratio)
	state_updated.emit()


func set_stance(p_stance: String, p_ratio: float = -1.0) -> void:
	if economy == null:
		return
	economy.set_stance(p_stance, p_ratio)
	state_updated.emit()


func set_watcher_focus(p_focus: String) -> void:
	if economy == null:
		return
	economy.set_watcher_focus(p_focus)
	state_updated.emit()


func set_hibernation_wake_mode(p_mode: String) -> void:
	if economy == null:
		return
	economy.set_hibernation_wake_mode(p_mode)
	state_updated.emit()


func set_category_priority(p_order: Array[String]) -> void:
	if economy == null:
		return
	economy.category_priority = p_order.duplicate()
	state_updated.emit()


func get_population_view() -> Dictionary:
	return economy.get_population_view() if economy != null else {}


func run_human_computer() -> Dictionary:
	if economy == null or research == null:
		return {"ok": false, "reason": "未初始化"}
	var res := economy.run_human_computer(null if developer_mode else research)
	if res["ok"]:
		research.add_knowledge(float(res["knowledge_bonus"]))
		_post_message("人列计算机运转完成！获得 90 天精准混沌预报与大量天象数据！", "good")
		progression.add_chronicle(game_time, "tech", "启动人列计算机",
			"万名算子以血肉逻辑门强行推演三体轨道，临时获得 90 天精准预报。")
		state_updated.emit()
	return res


func advance_ark_stage() -> Dictionary:
	if economy == null or research == null:
		return {"ok": false, "reason": "未初始化"}
	var res := economy.advance_ark_stage(null if developer_mode else research)
	if res["ok"]:
		_post_message("星海方舟启动 %s 总装！" % str(res["stage_name"]), "good")
		state_updated.emit()
	return res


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
	var year_num := int(floor(day / KeplerEphemerisScript.YEAR_DAYS)) + 1
	return {
		"day": day,
		"year": year_num,
		"universe_seed": sky.universe_seed,
		"star_system_seed": sky.star_system_seed,
		"star_system_index": sky.star_system_index,
		"alive_stars": sky.get_alive_star_count(),
		"nova_waves": sky.get_active_nova_waves(),
		"phase": sky.get_phase(),
		"is_chaotic": sky.is_chaotic(),
		"chaos_start_day": sky.chaos_start_day,
		"days_until_chaos": sky.get_days_until_chaos(),
		"title": phen["title"],
		"marvels": phen["marvels"],
		"climate": phen["climate"],
		"stars": phen["stars"],
		"rotation_deg": sky.get_rotation_deg(),
		"engine_mode": sky.engine_mode,
		"engine_units": economy.active_engine_units if economy != null else 0.0,
		"thermal_dome": economy.thermal_dome_active if economy != null else false,
		"defenses": economy.get_defense_view() if economy != null else {},
		"satellites": economy.satellites if economy != null else 0,
		"satellite_building": economy.satellite_building if economy != null else false,
		"satellite_progress": economy.satellite_progress if economy != null else 0.0,
		"ark": economy.get_ark_view() if economy != null else {},
		"metrics": sky.get_orbit_metrics(),
		"civilization_number": progression.civilization_number if progression != null else 184,
		"hibernation_warp": hibernation_warp_active,
	}


func get_forecast_view() -> Dictionary:
	if sky == null or research == null or economy == null:
		return {}
	var info := research.get_forecast_horizon(sky.is_chaotic(), economy.active_computer_centers, economy.satellites, economy.human_computer_days)
	var horizon := int(info["days"])
	var fc := sky.get_forecast(mini(horizon, SkyModelScript.FORECAST_MAX_DAYS))
	fc["source"] = info["source"]
	fc["calendar_broken"] = info["calendar_broken"]
	fc["nominal_horizon"] = horizon
	return fc


func get_bodies_snapshot() -> Array:
	return sky.get_bodies_snapshot() if sky != null else []


func get_public_orbit_prediction(p_max_days: int = 240) -> Array:
	if sky == null or research == null or economy == null:
		return []
	if not developer_mode and not bool(research.get_modifiers().get("orbit_prediction_unlocked", false)):
		return []
	var info := research.get_forecast_horizon(sky.is_chaotic(), economy.active_computer_centers, economy.satellites, economy.human_computer_days)
	var days := mini(p_max_days, int(info["days"]))
	if developer_mode:
		days = mini(p_max_days, SkyModelScript.FORECAST_MAX_DAYS)
	if days <= 0:
		return []
	return sky.get_forecast_trajectories(days)


func get_natural_orbit_prediction(p_max_days: int = 240) -> PackedVector3Array:
	if sky == null or research == null or economy == null:
		return PackedVector3Array()
	if sky.engine_mode == "off":
		return PackedVector3Array()
	if not developer_mode and not bool(research.get_modifiers().get("orbit_prediction_unlocked", false)):
		return PackedVector3Array()
	var info := research.get_forecast_horizon(sky.is_chaotic(), economy.active_computer_centers, economy.satellites, economy.human_computer_days)
	var days := mini(p_max_days, int(info["days"]))
	if developer_mode:
		days = mini(p_max_days, SkyModelScript.FORECAST_MAX_DAYS)
	return sky.get_natural_planet_trajectory(days)


func get_escape_window_report() -> Dictionary:
	if sky == null or economy == null:
		return {}
	return sky.evaluate_escape_window(maxf(economy.active_engine_units, 1.5))


func get_maneuver_preview(p_mode: String = "") -> Dictionary:
	if sky == null or economy == null:
		return {}
	var mode := p_mode if not p_mode.is_empty() else sky.engine_mode
	var units := maxf(economy.active_engine_units, 1.0 if developer_mode else 0.0)
	return sky.evaluate_maneuver_preview(mode, units, 260)


func set_shield_enabled(p_enabled: bool) -> void:
	if economy == null or sky == null:
		return
	economy.set_shield_enabled(p_enabled)
	sky.set_planetary_defenses(economy.mirror_mode, economy.mirror_strength, economy.shield_strength if p_enabled else 0.0)
	_post_message("行星磁层护盾：%s" % ("已激活" if p_enabled else "待机省电"), "info")
	state_updated.emit()


func set_mirror_mode(p_mode: String) -> void:
	if economy == null or sky == null:
		return
	if not (p_mode in SkyModelScript.MIRROR_MODES):
		return
	economy.set_mirror_mode(p_mode)
	var mstr := economy.mirror_strength if p_mode != "off" else 0.0
	if p_mode != "off" and mstr <= 0.01 and economy.count_active("orbital_mirror") > 0:
		mstr = minf(1.0, float(economy.count_active("orbital_mirror")) * 0.5)
	sky.set_planetary_defenses(p_mode, mstr, economy.shield_strength)
	var mnames := {"off": "待机", "shade": "遮阳反射（削减热流）", "focus": "聚光增温（抵御极寒）"}
	_post_message("轨道镜阵列切换为：%s" % str(mnames.get(p_mode, p_mode)), "info")
	state_updated.emit()


func set_engine_mode(p_mode: String) -> Dictionary:
	if sky == null or economy == null or research == null:
		return {"ok": false, "reason": "未初始化"}
	if not (p_mode in SkyModelScript.ENGINE_MODES):
		return {"ok": false, "reason": "无效的推进模式"}
	var has_propulsion := economy.active_engine_units > 0.05 \
		or economy.count_active("impulse_thruster") > 0 \
		or economy.count_active("planetary_engine") > 0
	if p_mode != "off" and not has_propulsion and not developer_mode:
		return {"ok": false, "reason": "需先建成应急推力站或行星发动机"}
	if p_mode in ["stabilize", "escape"] and not developer_mode and not bool(research.get_modifiers().get("advanced_nav_unlocked", false)):
		return {"ok": false, "reason": "需先研究「引力导航」"}
	if p_mode != "off" and not sky.is_chaotic():
		sky._enter_chaos(sky.live)
		_last_phase = SkyModelScript.PHASE_CHAOTIC
		_post_message("行星推力点火！星系提前切入纯四体动力学！", "warn")

	var eff_units := maxf(economy.active_engine_units, 1.0 if developer_mode else 0.45)
	var preview := sky.evaluate_maneuver_preview(p_mode, eff_units, 260) if p_mode != "off" else {}
	sky.set_engine(p_mode, eff_units if p_mode != "off" else 0.0, true)
	sky.fill_forecast_now()
	if bool(preview.get("averted_impact", false)):
		var nat_star := str((preview.get("natural", {}) as Dictionary).get("hit_star_name", "恒星"))
		var ms := progression.record_impact_averted(game_time, nat_star)
		_post_message("★ 移山改命！推力轨道已成功规避撞击「%s」的毁灭宿命！" % nat_star, "good")
		if not ms.is_empty():
			EventBus.milestone_unlocked.emit(str(ms["id"]), ms)
	state_updated.emit()
	return {"ok": true, "mode": p_mode, "preview": preview}


## 流浪母星跨星系跃迁：逃逸原星系后驶入全新的随机三体星系，继承全部文明资产继续演化。
func jump_to_new_star_system(p_custom_seed: int = 0) -> Dictionary:
	if sky == null or economy == null or progression == null:
		return {"ok": false, "reason": "未初始化"}
	var metrics := sky.get_orbit_metrics()
	if not bool(metrics.get("can_interstellar_jump", false)) and not developer_mode:
		return {"ok": false, "reason": "需先驱动母星逃逸（比机械能 > 0 且距质心 ≥ 1800）方可跃迁至新星系"}
	var next_seed := p_custom_seed if p_custom_seed > 0 else (absi(hash([sky.universe_seed, sky.star_system_index + 1, "star_jump"])) % 9000000 + 100000)
	var rep := sky.enter_new_star_system(next_seed, 180.0)
	_last_phase = sky.get_phase()
	var ms := progression.record_star_system_jump(game_time, sky.star_system_index, next_seed)
	_post_message("🌌 流浪母星成功驶入第 %d 号恒星系（种子 %d）！获得 180 天新星系捕获缓冲期。" % [sky.star_system_index, next_seed], "good")
	if not ms.is_empty():
		EventBus.milestone_unlocked.emit(str(ms["id"]), ms)
	EventBus.star_system_jumped.emit(sky.star_system_index, next_seed)
	_force_pause()
	state_updated.emit()
	return {"ok": true, "star_system_index": sky.star_system_index, "star_system_seed": next_seed, "report": rep}


func launch_satellite() -> Dictionary:
	if economy == null:
		return {"ok": false, "reason": "未初始化"}
	var res := economy.launch_satellite(null if developer_mode else research)
	if res["ok"]:
		_post_message("卫星发射任务已启动，8 天后入轨。", "info")
		state_updated.emit()
	return res


func excavate_ruin(p_site_id: int) -> Dictionary:
	if progression == null:
		return {"ok": false, "reason": "未初始化"}
	var res := progression.excavate_ruin(p_site_id, game_time, planet, economy, research)
	if res["ok"]:
		_post_message("发掘遗迹：%s" % str(res["lore"]["title"]), "good")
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


func get_chronicle() -> Dictionary:
	if progression == null:
		return {}
	return {
		"entries": progression.chronicle,
		"milestones": progression.get_milestones_view(),
		"milestones_done": progression.milestones.size(),
		"milestones_total": ProgressionScript.MILESTONE_DEFS.size(),
		"ruins_excavated": progression.ruins_excavated.size(),
		"ruins_total": planet.get_ruin_sites().size() if planet != null else 6,
		"chaos_episodes": progression.chaos_episodes,
		"civilization_number": progression.civilization_number,
		"rebirth_count": progression.rebirth_count,
		"flares_survived": progression.flares_survived,
		"mergers_survived": progression.mergers_survived,
		"impacts_averted": progression.impacts_averted,
		"star_systems_visited": progression.star_systems_visited,
		"ark_fleet_launched": progression.ark_fleet_launched,
		"universe_seed": sky.universe_seed if sky != null else 0,
		"star_system_seed": sky.star_system_seed if sky != null else 0,
		"total_deaths": int(roundf(economy.total_deaths)) if economy != null else 0,
	}


func get_epitaph_summary() -> Dictionary:
	var ch := get_chronicle()
	ch["universe_name"] = universe_name
	ch["days_survived"] = int(floor(game_time))
	ch["era_name"] = data.get_era_name(research.get_current_era()) if research != null else "原始时代"
	ch["techs_done"] = research.completed.size() if research != null else 0
	ch["techs_total"] = data.tech_order.size() if data != null else 41
	ch["population"] = int(roundf(economy.get_total_population())) if economy != null else 0
	ch["alive_stars"] = sky.get_alive_star_count() if sky != null else 3
	ch["reason"] = get_game_over_reason()
	return ch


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


# ── 存档（schema 14） ───────────────────────────────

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
	var new_prog = ProgressionScript.new()
	new_prog.setup(data)
	if not new_prog.load_state(p_data["progression"]):
		return false
	new_map.set_cycle_ruins(new_prog.cycle_ruin_sites)
	var new_econ = EconomyScript.new()
	new_econ.setup(data, new_map)
	var margin := float(new_res.get_modifiers().get("visible_margin_deg", 10.0))
	if not new_econ.load_state(p_data["economy"], margin):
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
	hibernation_warp_active = false
	last_rebirth_report.clear()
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
		"auto_pause_critical": true,
		"tutorial_hints": true,
		"developer_mode": false,
	}
	if not FileAccess.file_exists(SETTINGS_PATH):
		return
	var text := FileAccess.get_file_as_string(SETTINGS_PATH)
	var parsed = JSON.parse_string(text)
	if parsed is Dictionary:
		for k in parsed:
			_runtime_settings[k] = parsed[k]


func _apply_runtime_settings() -> void:
	time_scale = clampf(float(_runtime_settings.get("time_scale", 1.0)), 1.0, 8.0)
	tutorial_hints = bool(_runtime_settings.get("tutorial_hints", true))
	var dev := bool(_runtime_settings.get("developer_mode", false))
	if dev != developer_mode:
		developer_mode = dev
		developer_mode_changed.emit(developer_mode)


func _load_default_scenario_snapshot() -> Dictionary:
	var cfg = load(DIFFICULTY_CONFIG_PATH)
	if cfg == null or not cfg.has_method("create_snapshot"):
		return {"chaos_start_day": 600.0, "stable_years": 1.5, "days_per_year": 400.0, "difficulty_id": "epic"}
	var res: Dictionary = cfg.create_snapshot(cfg.default_preset_id)
	return res.get("snapshot", {}) if bool(res.get("success", false)) else {}
