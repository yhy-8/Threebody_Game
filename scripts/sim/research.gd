class_name ResearchSystem
extends RefCounted
## v3 科技树系统：7 时代、物理跃迁里程碑门槛（杜绝石器时代挂机点出聚变堆）、
## 研究队列、积累知识、天象数据前置、人列计算机临时预报加成与历法失效规则。

const GameDataScript = preload("res://scripts/sim/game_data.gd")
const STATE_VERSION := 2

var data: GameDataScript
var completed: Dictionary = {}       # tech_id -> true
var queue: Array[String] = []        # ordered tech_ids
var progress: Dictionary = {}        # tech_id -> float (accumulated knowledge)
var era_milestones: Dictionary = {}  # gate_id -> true（由现实工业/生存/天象里程碑永久点亮）
var banked: float = 0.0
var unlocked_era: int = 0


func setup(p_data: GameDataScript) -> void:
	data = p_data
	reset()


func reset() -> void:
	completed.clear()
	queue.clear()
	progress.clear()
	era_milestones.clear()
	banked = 0.0
	unlocked_era = 0


func is_done(p_tech_id: String) -> bool:
	return completed.has(p_tech_id)


func set_milestone(p_gate_id: String, p_met: bool = true) -> void:
	if p_met and not p_gate_id.is_empty():
		era_milestones[p_gate_id] = true


func is_milestone_met(p_gate_id: String) -> bool:
	return p_gate_id.is_empty() or era_milestones.has(p_gate_id)


func get_era_def(p_era: int) -> Dictionary:
	for era in data.eras:
		if int(era.get("id", -1)) == p_era:
			return era
	return {}


func is_era_unlocked(p_era: int) -> bool:
	if p_era <= 0:
		return true
	var era := get_era_def(p_era)
	if era.is_empty():
		return false
	var gate_id := str(era.get("gate_id", ""))
	if not gate_id.is_empty() and not era_milestones.has(gate_id):
		return false
	if era.has("req_techs"):
		for tid in era["req_techs"]:
			if not completed.has(str(tid)):
				return false
		return true
	var req_count := int(era.get("req_prev_count", 0))
	return count_completed_in_era(p_era - 1) >= req_count


func get_era_block_reason(p_era: int) -> String:
	if is_era_unlocked(p_era):
		return ""
	var era := get_era_def(p_era)
	if era.is_empty():
		return "未知时代"
	var parts: Array[String] = []
	if era.has("req_techs"):
		var missing: Array[String] = []
		for tid in era["req_techs"]:
			if not completed.has(str(tid)):
				missing.append(str(data.get_tech(str(tid)).get("name", str(tid))))
		if not missing.is_empty():
			parts.append("需研究：" + "、".join(missing))
	else:
		var req_count := int(era.get("req_prev_count", 0))
		var have := count_completed_in_era(p_era - 1)
		if have < req_count:
			parts.append("需前时代科技 %d/%d" % [have, req_count])
	var gate_id := str(era.get("gate_id", ""))
	if not gate_id.is_empty() and not era_milestones.has(gate_id):
		parts.append("跃迁条件：%s" % str(era.get("gate_desc", gate_id)))
	return "；".join(parts)


func count_completed_in_era(p_era: int) -> int:
	var count := 0
	for tid in completed:
		var def := data.get_tech(str(tid))
		if int(def.get("era", -1)) == p_era:
			count += 1
	return count


func get_current_era() -> int:
	var highest := 0
	for era in data.eras:
		var eid := int(era.get("id", 0))
		if is_era_unlocked(eid):
			highest = maxi(highest, eid)
	unlocked_era = highest
	return highest


func is_era_visible(p_era: int) -> bool:
	return p_era <= get_current_era() + 1


func can_queue(p_tech_id: String, p_astro_available: float) -> Dictionary:
	var def := data.get_tech(p_tech_id)
	if def.is_empty():
		return {"ok": false, "reason": "未知科技"}
	if completed.has(p_tech_id):
		return {"ok": false, "reason": "已完成研究"}
	if p_tech_id in queue:
		return {"ok": false, "reason": "已在研究队列中"}
	var era := int(def.get("era", 0))
	if not is_era_unlocked(era):
		var blk := get_era_block_reason(era)
		return {"ok": false, "reason": "未解锁%s（%s）" % [data.get_era_name(era), blk]}
	var astro_cost := float(def.get("astro_data", 0.0))
	if astro_cost > 0.0 and not progress.has(p_tech_id) and p_astro_available + 1e-6 < astro_cost:
		return {"ok": false, "reason": "天象数据不足（需 %.0f）" % astro_cost}
	return {"ok": true, "astro_cost": astro_cost if not progress.has(p_tech_id) else 0.0}


## 将科技加入研究队列；需要天象数据时由调用方按返回的 astro_cost 扣除（只扣一次）。
func queue_tech(p_tech_id: String, p_astro_available: float) -> Dictionary:
	var check := can_queue(p_tech_id, p_astro_available)
	if not check["ok"]:
		return check
	if not progress.has(p_tech_id):
		progress[p_tech_id] = 0.0
	queue.append(p_tech_id)
	var completed_now: Array[String] = []
	if banked > 0.0:
		var extra := banked
		banked = 0.0
		completed_now = add_knowledge(extra)
	return {"ok": true, "astro_cost": float(check["astro_cost"]), "completed": completed_now}


func dequeue_tech(p_tech_id: String) -> void:
	queue.erase(p_tech_id)


func reorder_queue(p_order: Array) -> void:
	var next_q: Array[String] = []
	for tid_val in p_order:
		var tid := str(tid_val)
		if tid in queue and not (tid in next_q):
			next_q.append(tid)
	for tid in queue:
		if not (tid in next_q):
			next_q.append(tid)
	queue = next_q


## 推进研究，返回本步完成的科技 ID 列表。队列为空时存入积累知识。
func add_knowledge(p_amount: float) -> Array[String]:
	var finished: Array[String] = []
	if p_amount <= 0.0:
		return finished
	var remaining := p_amount
	while remaining > 0.0 and not queue.is_empty():
		var tid := queue[0]
		var def := data.get_tech(tid)
		var cost := maxf(1.0, float(def.get("knowledge", 100.0)))
		var cur := float(progress.get(tid, 0.0))
		var need := cost - cur
		if remaining >= need - 1e-6:
			remaining -= maxf(0.0, need)
			progress[tid] = cost
			completed[tid] = true
			queue.pop_front()
			finished.append(tid)
			get_current_era()
		else:
			progress[tid] = cur + remaining
			remaining = 0.0
	if remaining > 0.0:
		banked += remaining
	return finished


func unlock_all() -> void:
	queue.clear()
	for era in data.eras:
		var gid := str(era.get("gate_id", ""))
		if not gid.is_empty():
			era_milestones[gid] = true
	for tid in data.tech_order:
		completed[tid] = true
		progress[tid] = float(data.get_tech(tid).get("knowledge", 100.0))
	get_current_era()


# ── 玩法效果查询 ────────────────────────────────────

func is_building_unlocked(p_building_id: String) -> bool:
	var def := data.get_building(p_building_id)
	if def.is_empty():
		return false
	var req := str(def.get("tech", ""))
	return req.is_empty() or completed.has(req)


## 天象预报长度（天）；支持人列计算机 90 天临时覆盖。
func get_forecast_horizon(p_is_chaotic: bool, p_computer_centers: int, p_satellites: int, p_human_computer_days: float = 0.0) -> Dictionary:
	if not p_is_chaotic:
		if completed.has("calendar"):
			return {"days": 400, "source": "历法", "calendar_broken": false}
		if completed.has("stargazing"):
			return {"days": 40, "source": "仰望星空", "calendar_broken": false}
		return {"days": 0, "source": "无预报", "calendar_broken": false}

	var base := 0
	var source := "无混沌预报"
	if completed.has("computing"):
		base = 95
		source = "计算机"
	elif completed.has("celestial_mechanics"):
		base = 45
		source = "天体力学"
	elif completed.has("telescope"):
		base = 20
		source = "望远镜"

	var comp_bonus := mini(p_computer_centers, 4) * 20
	var sat_bonus := mini(p_satellites, 12) * 15
	var total := base + comp_bonus + sat_bonus
	if completed.has("chaos_numerics"):
		total = int(roundf(float(total) * 1.5))
		source += "+混沌数值"

	var hc_days := int(ceil(p_human_computer_days))
	if hc_days > total:
		total = hc_days
		source = "人列计算机"

	var calendar_broken := total == 0 and completed.has("calendar")
	if calendar_broken:
		source = "历法失效"

	total = mini(total, 400)
	return {"days": total, "source": source, "calendar_broken": calendar_broken}


func get_modifiers() -> Dictionary:
	var hardness := 1.0
	if completed.has("weatherproof"):
		hardness += 0.5
	if completed.has("thermal_materials"):
		hardness += 0.5
	if completed.has("space_materials"):
		hardness += 1.0
	return {
		"stone_tools_mult": 1.25 if completed.has("stone_tools") else 1.0,
		"cold_casualty_mult": 0.7 if completed.has("fire_taming") else 1.0,
		"elder_mult": 1.5 if completed.has("oral_tradition") else 1.0,
		"building_hardness": hardness,
		"worker_automation_mult": 0.7 if completed.has("automation") else 1.0,
		"visible_margin_deg": 20.0 if completed.has("remote_sensing") else 10.0,
		"orbit_prediction_unlocked": completed.has("celestial_mechanics"),
		"advanced_nav_unlocked": completed.has("gravitational_nav"),
	}


func get_view(p_astro_available: float, p_knowledge_rate: float) -> Dictionary:
	var era_now := get_current_era()
	var items: Array = []
	for tid in data.tech_order:
		var def := data.get_tech(tid)
		var era := int(def.get("era", 0))
		if not is_era_visible(era):
			continue
		var cost := float(def.get("knowledge", 100.0))
		var cur := float(progress.get(tid, 0.0))
		var status := "locked"
		if completed.has(tid):
			status = "done"
		elif not queue.is_empty() and queue[0] == tid:
			status = "active"
		elif tid in queue:
			status = "queued"
		elif is_era_unlocked(era):
			status = "available"
		var check := can_queue(tid, p_astro_available) if status == "available" else {"ok": false, "reason": ""}
		items.append({
			"id": tid,
			"name": str(def.get("name", tid)),
			"era": era,
			"knowledge": cost,
			"astro_data": float(def.get("astro_data", 0.0)),
			"progress": cur,
			"effect": str(def.get("effect", "")),
			"status": status,
			"can_queue": bool(check.get("ok", false)),
			"block_reason": str(check.get("reason", "")),
		})
	var era_blocks: Dictionary = {}
	for era in data.eras:
		var eid := int(era.get("id", 0))
		era_blocks[eid] = get_era_block_reason(eid)
	var active_id := queue[0] if not queue.is_empty() else ""
	var active_eta := -1.0
	if not active_id.is_empty() and p_knowledge_rate > 0.001:
		var rem := float(data.get_tech(active_id).get("knowledge", 100.0)) - float(progress.get(active_id, 0.0))
		active_eta = maxf(0.0, rem / p_knowledge_rate)
	return {
		"current_era": era_now,
		"current_era_name": data.get_era_name(era_now),
		"eras": data.eras,
		"era_blocks": era_blocks,
		"items": items,
		"queue": queue.duplicate(),
		"active_id": active_id,
		"active_eta_days": active_eta,
		"banked": banked,
		"completed_count": completed.size(),
		"total_count": data.tech_order.size(),
	}


# ── 存档 ────────────────────────────────────────────

func get_state() -> Dictionary:
	return {
		"version": STATE_VERSION,
		"done": completed.keys(),
		"queue": queue.duplicate(),
		"progress": progress.duplicate(),
		"era_milestones": era_milestones.keys(),
		"banked": banked,
	}


func load_state(p_state: Dictionary) -> bool:
	if not validate_state(p_state):
		return false
	reset()
	for tid in p_state["done"]:
		if data.techs.has(str(tid)):
			completed[str(tid)] = true
	for tid in p_state["queue"]:
		if data.techs.has(str(tid)) and not completed.has(str(tid)):
			queue.append(str(tid))
	for tid in p_state["progress"]:
		if data.techs.has(str(tid)):
			progress[str(tid)] = float(p_state["progress"][tid])
	for gid in p_state["era_milestones"]:
		era_milestones[str(gid)] = true
	banked = float(p_state["banked"])
	get_current_era()
	return true


static func validate_state(p_state) -> bool:
	if not p_state is Dictionary:
		return false
	var s: Dictionary = p_state
	if int(s.get("version", 0)) != STATE_VERSION:
		return false
	return s.get("done", null) is Array and s.get("queue", null) is Array \
		and s.get("progress", null) is Dictionary and s.get("era_milestones", null) is Array and s.has("banked")
