class_name RuinArchaeologySystem
extends RefCounted
## Previous-cycle Trisolaran civilization ruins, fog-of-war-safe public views,
## physical excavation rewards, and deciphered cycle chronicle tablets.

const STATE_VERSION := 1

const RUIN_ARCHETYPES: Array[Dictionary] = [
	{
		"archetype_id": "monolith_sundial",
		"cycle_number": 37,
		"name": "第 37 号文明 · 巨石日晷阵",
		"visual_kind": "monolith",
		"era_hint": "篝火与巨石纪元",
		"required_capability": "hand_tools",
		"required_capability_name": "石木工具（初始已具备）",
		"food_cost": 18.0,
		"salvage_resources": {"iron": 45.0, "algae_fuel": 25.0},
		"discoveries": [
			{"node_id": "celestial_motion", "clue": 0.35, "evidence": {"sky_cycles": 2.0}},
			{"node_id": "symbolic_record", "clue": 0.25, "evidence": {"oral_repetition": 1.0}},
		],
		"chronicle_title": "《第 37 号轮回残碑 · 双日不落的教训》",
		"chronicle_text": "玄武岩方尖碑上刻着歪斜却执拗的折线：『我们曾以为太阳只会一升一落，直到第二轮白炽巨日从北地平线逆行升起。湖泊在三日内干涸，唯有藏入岩缝的干藻与刻石留给后人——切勿相信昨日的日影。』",
	},
	{
		"archetype_id": "desiccated_vault",
		"cycle_number": 92,
		"name": "第 92 号文明 · 古海床脱水窖",
		"visual_kind": "vault",
		"era_hint": "干涸海床纪元",
		"required_capability": "hand_tools",
		"required_capability_name": "石木工具（初始已具备）",
		"food_cost": 22.0,
		"salvage_resources": {"food": 55.0, "iron": 35.0},
		"discoveries": [
			{"node_id": "structural_shelter", "clue": 0.42, "evidence": {}},
			{"node_id": "fired_clay", "clue": 0.30, "evidence": {"heat_trials": 1.5}},
		],
		"chronicle_title": "《第 92 号轮回陶板 · 干仓与浸泡契约》",
		"chronicle_text": "密封陶瓮中保存着碳化的藻饼与一卷烧制泥板：『乱纪元来临时，体魄不可与天地争锋。唯有深筑隔热地窖、封存干粮与火种，留守夜人看护炉火，文明方能在烈日与酷寒的夹缝中苏醒。』",
	},
	{
		"archetype_id": "bronze_armillary",
		"cycle_number": 134,
		"name": "第 134 号文明 · 青铜浑天残台",
		"visual_kind": "armillary",
		"era_hint": "青铜观星纪元",
		"required_capability": "basic_metallurgy",
		"required_capability_name": "金属工艺",
		"food_cost": 30.0,
		"salvage_resources": {"iron": 85.0, "copper": 45.0},
		"discoveries": [
			{"node_id": "optical_observation", "clue": 0.45, "evidence": {}},
			{"node_id": "geometry", "clue": 0.40, "evidence": {}},
		],
		"chronicle_title": "《第 134 号轮回铜简 · 三辰乖离推步图》",
		"chronicle_text": "半融化的青铜刻度环仍指向天顶：『先师穷尽十代人校准三环浑仪，却在第 412 年发现三颗太阳的黄道倾角毫无周期。没有水晶透镜与几何严证，肉眼看到的永恒不过是混沌前的巧合。』",
	},
	{
		"archetype_id": "geothermal_shaft_ruin",
		"cycle_number": 161,
		"name": "第 161 号文明 · 地脉蒸汽深井",
		"visual_kind": "shaft",
		"era_hint": "蒸汽与深井纪元",
		"required_capability": "experimental_science",
		"required_capability_name": "对照实验与工坊",
		"food_cost": 40.0,
		"salvage_resources": {"iron": 140.0, "copper": 70.0, "fossil_fuel": 65.0},
		"discoveries": [
			{"node_id": "electricity", "clue": 0.45, "evidence": {}},
			{"node_id": "crustal_geophysics", "clue": 0.55, "evidence": {}},
		],
		"chronicle_title": "《第 161 号轮回铁卷 · 永夜第七十日工程日志》",
		"chronicle_text": "裂谷深处的耐压钢管依然温热：『天空连空气都冻成了蓝白色的雪，地面风轮与光板尽数死寂。唯独刺入地壳三千尺的深井仍在喷涌蒸汽——记住，行星自己的心脏从不畏惧飞星远去！』",
	},
	{
		"archetype_id": "tungsten_blackbox",
		"cycle_number": 178,
		"name": "第 178 号文明 · 钨金深地黑匣",
		"visual_kind": "blackbox",
		"era_hint": "计算与轨道纪元",
		"required_capability": "computer",
		"required_capability_name": "可编程计算",
		"food_cost": 55.0,
		"salvage_resources": {"copper": 120.0, "rare_mineral": 45.0},
		"discoveries": [
			{"node_id": "multi_body_dynamics", "clue": 0.55, "evidence": {}},
			{"node_id": "rocketry_orbital_flight", "clue": 0.50, "evidence": {}},
		],
		"chronicle_title": "《第 178 号轮回磁芯 · 多体不可积公报》",
		"chronicle_text": "防辐射钨金匣中的差分磁带被成功读取：『三体问题不存在解析通解，微小的测角误差会在数十年间指数放大。把眼睛送上没有云雾遮蔽的近地轨道吧——只有天基遥测网才能在浩劫降临前争取生机。』",
	},
	{
		"archetype_id": "ancient_thruster_foundation",
		"cycle_number": 184,
		"name": "第 184 号文明 · 折翼的赤道推进基座",
		"visual_kind": "thruster_ruin",
		"era_hint": "准聚变巨构纪元",
		"required_capability": "high_alloy",
		"required_capability_name": "高强度合金",
		"food_cost": 75.0,
		"salvage_resources": {"iron": 420.0, "copper": 180.0, "rare_mineral": 135.0},
		"discoveries": [
			{"node_id": "fusion_physics", "clue": 0.45, "evidence": {}},
			{"node_id": "planetary_propulsion", "clue": 0.65, "evidence": {}},
		],
		"chronicle_title": "《第 184 号轮回绝笔 · 我们差一点就推开了这颗星球》",
		"chronicle_text": "直径数公里的环形喷口残骸耸立在高原上：『既然太阳不肯赐予稳定的轨道，文明便自己成为星球的舵手！我们的第一座实验发动机尚未合拢，三日凌空便提前了九年……后来者啊，点燃重聚变之火，替我们把这颗母星推向生路！』",
	},
]

var ruins_by_zone: Dictionary = {} # int zone_id -> Dictionary
var deciphered_chronicles: Array[Dictionary] = []


func reset() -> void:
	ruins_by_zone.clear()
	deciphered_chronicles.clear()


func initialize_ruins(p_seed: int, p_zone_manager, p_candidate_views: Array) -> void:
	reset()
	if p_zone_manager == null or p_zone_manager.zones.is_empty():
		return
	var rng := RandomNumberGenerator.new()
	rng.seed = int(p_seed) ^ 0x5A3C91E7

	var used_zones: Dictionary = {}
	for cand_val in p_candidate_views:
		var cid := int((cand_val as Dictionary).get("zone_id", -1))
		if cid >= 0:
			used_zones[cid] = true

	# Place Archetype 0 (Monolith Sundial) in a cardinal neighbor of the primary candidate so early scouting finds a real wonder!
	var first_zone_id := -1
	if not p_candidate_views.is_empty():
		var primary_cap := int((p_candidate_views[0] as Dictionary).get("zone_id", -1))
		var neighbors: Array = p_zone_manager.get_zone_neighbors(primary_cap)
		if not neighbors.is_empty():
			var pick_idx := int(absi(rng.randi()) % neighbors.size())
			first_zone_id = int(neighbors[pick_idx])
		for near_id in p_zone_manager.get_zone_neighborhood(primary_cap, true):
			used_zones[int(near_id)] = true

	var eligible_zones: Array[int] = []
	for zone in p_zone_manager.zones:
		if zone.lat_index <= 0 or zone.lat_index >= p_zone_manager.LATITUDE_DIVISIONS - 1:
			continue
		if not used_zones.has(int(zone.zone_id)) and int(zone.zone_id) != first_zone_id:
			eligible_zones.append(int(zone.zone_id))

	for idx in range(RUIN_ARCHETYPES.size()):
		var arch: Dictionary = RUIN_ARCHETYPES[idx]
		var target_zone := -1
		if idx == 0 and first_zone_id >= 0:
			target_zone = first_zone_id
		elif not eligible_zones.is_empty():
			var r_idx := int(absi(rng.randi()) % eligible_zones.size())
			target_zone = eligible_zones[r_idx]
			eligible_zones.remove_at(r_idx)
		if target_zone < 0:
			continue
		used_zones[target_zone] = true
		ruins_by_zone[target_zone] = {
			"zone_id": target_zone,
			"archetype_id": str(arch["archetype_id"]),
			"cycle_number": int(arch["cycle_number"]),
			"excavated": false,
			"excavated_day": -1.0,
		}


func get_archetype(p_archetype_id: String) -> Dictionary:
	for arch in RUIN_ARCHETYPES:
		if str(arch["archetype_id"]) == p_archetype_id:
			return arch.duplicate(true)
	return {}


func get_public_ruin_for_zone(p_zone_id: int, p_settlement_system, p_knowledge_system, p_developer_mode: bool = false) -> Dictionary:
	if not ruins_by_zone.has(p_zone_id):
		return {}
	var ruin: Dictionary = ruins_by_zone[p_zone_id]
	var arch := get_archetype(str(ruin.get("archetype_id", "")))
	if arch.is_empty():
		return {}

	var level := 0
	var historical_level := 0
	var live_visible := false
	if p_settlement_system != null:
		var zk: Dictionary = p_settlement_system.get_zone_knowledge(p_zone_id)
		level = int(zk.get("level", 0))
		historical_level = int(zk.get("historical_level", 0))
		live_visible = bool(zk.get("live_visible", false))

	if not p_developer_mode and not live_visible and historical_level < 3:
		return {}

	var is_excavated := bool(ruin.get("excavated", false))
	if not p_developer_mode and not is_excavated and level < 2 and historical_level < 3:
		# OBSERVED neighbor only: silhouette rumor without spoiling exact loot!
		return {
			"zone_id": p_zone_id,
			"stage": "rumor",
			"visual_kind": str(arch.get("visual_kind", "monolith")),
			"name": "远古轮回遗迹轮廓",
			"hint": "远方地表隐约可见前代三体文明残留的巨构轮廓；派 5 人勘探队前往踏勘或迁徙驻留即可查明真容。",
			"can_excavate": false,
		}

	var req_cap := str(arch.get("required_capability", "hand_tools"))
	var has_cap: bool = p_developer_mode or req_cap.is_empty() or (p_knowledge_system != null and bool(p_knowledge_system.has_capability(req_cap)))
	return {
		"zone_id": p_zone_id,
		"stage": "excavated" if is_excavated else "located",
		"archetype_id": str(arch["archetype_id"]),
		"cycle_number": int(arch["cycle_number"]),
		"visual_kind": str(arch.get("visual_kind", "monolith")),
		"name": str(arch["name"]),
		"era_hint": str(arch.get("era_hint", "")),
		"required_capability": req_cap,
		"required_capability_name": str(arch.get("required_capability_name", req_cap)),
		"has_capability": has_cap,
		"food_cost": float(arch.get("food_cost", 20.0)),
		"salvage_resources": (arch.get("salvage_resources", {}) as Dictionary).duplicate(),
		"chronicle_title": str(arch.get("chronicle_title", "")) if is_excavated else "（发掘后破译前代残卷）",
		"chronicle_text": str(arch.get("chronicle_text", "")) if is_excavated else "",
		"excavated": is_excavated,
		"excavated_day": float(ruin.get("excavated_day", -1.0)),
		"can_excavate": (not is_excavated) and has_cap,
	}


func get_visible_ruin_markers(p_settlement_system, p_knowledge_system, p_developer_mode: bool = false) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	for zone_key in ruins_by_zone:
		var zid := int(zone_key)
		var view := get_public_ruin_for_zone(zid, p_settlement_system, p_knowledge_system, p_developer_mode)
		if not view.is_empty():
			result.append(view)
	return result


func excavate_ruin(p_zone_id: int, p_game_day: float, p_settlement_system, p_knowledge_system,
		p_entities, p_logistics, p_discovery_system, p_developer_mode: bool = false) -> Dictionary:
	if not ruins_by_zone.has(p_zone_id):
		return {"success": false, "message": "该区域没有可发掘的前代遗迹"}
	var ruin: Dictionary = ruins_by_zone[p_zone_id]
	if bool(ruin.get("excavated", false)):
		return {"success": false, "message": "该处前代遗迹已经完成发掘与破译"}

	var view := get_public_ruin_for_zone(p_zone_id, p_settlement_system, p_knowledge_system, p_developer_mode)
	if view.is_empty() or str(view.get("stage", "")) == "rumor":
		return {"success": false, "message": "文明仅远眺到模糊轮廓；请先派勘探队完成实地踏勘或迁入人口"}

	var arch := get_archetype(str(ruin.get("archetype_id", "")))
	var req_cap := str(arch.get("required_capability", "hand_tools"))
	if not p_developer_mode and not req_cap.is_empty() and (p_knowledge_system == null or not p_knowledge_system.has_capability(req_cap)):
		return {"success": false, "message": "解读该遗迹需要先掌握能力：「%s」" % str(arch.get("required_capability_name", req_cap))}

	if p_entities == null:
		return {"success": false, "message": "资源系统不可用"}
	if p_entities.get_idle_population() < 3 and not p_developer_mode:
		return {"success": false, "message": "至少需要 3 名闲置劳动力组织考古发掘队"}

	var food_cost := float(arch.get("food_cost", 20.0))
	var pay_zone := p_zone_id
	if p_settlement_system != null and p_settlement_system.get_population(p_zone_id) <= 0:
		pay_zone = int(p_settlement_system.capital_zone_id)
	if p_entities.get_resource("food") + 1e-6 < food_cost:
		return {"success": false, "message": "发掘补给不足：需要 %.0f 食物（当前 %.0f）" % [food_cost, p_entities.get_resource("food")]}
	if p_logistics != null and pay_zone >= 0:
		var local_ok: Dictionary = p_logistics.can_pay_local_cost(pay_zone, {"food": food_cost})
		if not local_ok.get("success", false):
			# Fall back to reconciling from total stock if distributed across settlements
			pay_zone = -1

	var resources_before: Dictionary = {}
	for res_id in p_entities.resources:
		resources_before[res_id] = p_entities.get_resource(str(res_id))

	p_entities.consume_resource("food", food_cost)
	if p_logistics != null and pay_zone >= 0:
		p_logistics.commit_local_cost(pay_zone, {"food": food_cost})

	var salvage: Dictionary = arch.get("salvage_resources", {})
	var salvage_parts: Array[String] = []
	var display_names := {
		"iron": "铁材", "copper": "铜材", "rare_mineral": "稀有矿物",
		"food": "封存口粮", "algae_fuel": "藻类燃料", "fossil_fuel": "化石燃料",
	}
	for res_key in salvage:
		var amount := float(salvage[res_key])
		if amount > 0.0:
			p_entities.produce_resource(str(res_key), amount)
			salvage_parts.append("%s +%.0f" % [display_names.get(str(res_key), str(res_key)), amount])

	if p_logistics != null and p_settlement_system != null and p_settlement_system.capital_zone_id >= 0:
		p_logistics.reconcile_after_simulation(resources_before, p_entities, p_entities.buildings)

	var clue_names: Array[String] = []
	if p_discovery_system != null:
		var discoveries: Array = arch.get("discoveries", [])
		for idx in range(discoveries.size()):
			var disc: Dictionary = discoveries[idx]
			var nid := str(disc.get("node_id", ""))
			if nid.is_empty():
				continue
			p_discovery_system.submit_contribution({
				"source_id": "ruin:%s:%d:%s" % [str(arch["archetype_id"]), p_zone_id, nid],
				"source_type": "ruin",
				"target_node_id": nid,
				"clue_strength": float(disc.get("clue", 0.3)),
				"evidence": (disc.get("evidence", {}) as Dictionary).duplicate(true),
				"tags": ["ruin", "archaeology"],
			})
			if p_knowledge_system != null:
				var nv: Dictionary = p_knowledge_system.get_node_view(nid)
				if not nv.is_empty():
					clue_names.append(str(nv.get("display_name", nid)))

	ruin["excavated"] = true
	ruin["excavated_day"] = p_game_day
	var chronicle_entry := {
		"zone_id": p_zone_id,
		"archetype_id": str(arch["archetype_id"]),
		"cycle_number": int(arch["cycle_number"]),
		"ruin_name": str(arch["name"]),
		"title": str(arch["chronicle_title"]),
		"text": str(arch["chronicle_text"]),
		"game_day": p_game_day,
		"salvage_summary": "、".join(salvage_parts),
	}
	deciphered_chronicles.append(chronicle_entry)

	p_entities.social_stability = clampf(p_entities.social_stability + 0.04, 0.0, 1.0)
	var clue_str := ("；解锁认知线索：%s" % "、".join(clue_names)) if not clue_names.is_empty() else ""
	return {
		"success": true,
		"message": "成功发掘「%s」！破译%s，回收 %s%s" % [
			str(arch["name"]),
			str(arch["chronicle_title"]),
			"、".join(salvage_parts),
			clue_str,
		],
		"chronicle": chronicle_entry.duplicate(true),
	}


func get_excavated_count() -> int:
	return deciphered_chronicles.size()


func get_state() -> Dictionary:
	var serialized_ruins: Dictionary = {}
	for zone_key in ruins_by_zone:
		serialized_ruins[str(zone_key)] = (ruins_by_zone[zone_key] as Dictionary).duplicate(true)
	return {
		"state_version": STATE_VERSION,
		"ruins_by_zone": serialized_ruins,
		"deciphered_chronicles": deciphered_chronicles.duplicate(true),
	}


func load_state(p_data: Dictionary) -> bool:
	if (
		int(p_data.get("state_version", -1)) != STATE_VERSION
		or not p_data.get("ruins_by_zone", null) is Dictionary
		or not p_data.get("deciphered_chronicles", null) is Array
	):
		return false
	ruins_by_zone.clear()
	var saved_ruins: Dictionary = p_data["ruins_by_zone"]
	for key in saved_ruins:
		if not saved_ruins[key] is Dictionary:
			return false
		ruins_by_zone[int(str(key))] = (saved_ruins[key] as Dictionary).duplicate(true)
	deciphered_chronicles.assign(p_data["deciphered_chronicles"])
	return true
