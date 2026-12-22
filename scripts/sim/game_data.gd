class_name GameData
extends RefCounted
## Core Design v3 统一数据配置加载器：
## 加载 2 种流态 + 33 种物品（含易损/耐久/干体属性）、6 级统一优先级、无向道路与管线、
## 星球层干线、建筑可选模块、6 种实证科技包配方、全量 v3 建筑与 15 节点无环 DAG 科技树。

const DATA_DIR := "res://resources/data/"

var resources: Dictionary = {}
var resource_order: Array[String] = []
var storable_resource_ids: Array[String] = []
var ore_resource_ids: Array[String] = []
var field_resource_ids: Array[String] = []
var tech_resource_ids: Array[String] = []
var resources_by_category: Dictionary = {}

var priority_classes: Array = []
var priority_class_map: Dictionary = {}

var tile_infra: Dictionary = {}
var tile_infra_order: Array[String] = []
var road_ids: Array[String] = []
var utility_line_ids: Array[String] = []

var trunks: Dictionary = {}
var trunk_order: Array[String] = []

var modules: Dictionary = {}
var module_order: Array[String] = []

var tech_pack_recipes: Dictionary = {}
var tech_pack_order: Array[String] = []

var categories: Array = []
var buildings: Dictionary = {}
var building_order: Array[String] = []

var techs: Dictionary = {}
var tech_order: Array[String] = []
var errors: PackedStringArray = PackedStringArray()


func load_all() -> bool:
	errors.clear()
	resources.clear()
	resource_order.clear()
	storable_resource_ids.clear()
	ore_resource_ids.clear()
	field_resource_ids.clear()
	tech_resource_ids.clear()
	resources_by_category.clear()
	priority_classes.clear()
	priority_class_map.clear()
	tile_infra.clear()
	tile_infra_order.clear()
	road_ids.clear()
	utility_line_ids.clear()
	trunks.clear()
	trunk_order.clear()
	modules.clear()
	module_order.clear()
	tech_pack_recipes.clear()
	tech_pack_order.clear()
	categories.clear()
	buildings.clear()
	building_order.clear()
	techs.clear()
	tech_order.clear()

	var bdoc := _load_json("buildings.json")
	if not bdoc.is_empty():
		for item in bdoc.get("resources", []):
			var rid := str(item["id"])
			var cat := str(item.get("category", "survival"))
			resources[rid] = item
			resource_order.append(rid)
			if not bool(item.get("virtual", false)):
				storable_resource_ids.append(rid)
			if not resources_by_category.has(cat):
				resources_by_category[cat] = []
			(resources_by_category[cat] as Array).append(rid)
			if cat == "ore":
				ore_resource_ids.append(rid)
			elif cat == "field":
				field_resource_ids.append(rid)
			elif cat == "tech":
				tech_resource_ids.append(rid)

		for pc in bdoc.get("priority_classes", []):
			priority_classes.append(pc)
			priority_class_map[str(pc["id"])] = pc

		for item in bdoc.get("tile_infra", []):
			var tid := str(item["id"])
			tile_infra[tid] = item
			tile_infra_order.append(tid)
			if str(item.get("layer", "")) == "road":
				road_ids.append(tid)
			else:
				utility_line_ids.append(tid)

		for item in bdoc.get("trunks", []):
			var kid := str(item["id"])
			trunks[kid] = item
			trunk_order.append(kid)

		for item in bdoc.get("modules", []):
			var mid := str(item["id"])
			modules[mid] = item
			module_order.append(mid)

		for item in bdoc.get("tech_pack_recipes", []):
			var pid := str(item["id"])
			tech_pack_recipes[pid] = item
			tech_pack_order.append(pid)

		categories = bdoc.get("categories", []).duplicate(true)
		for item in bdoc.get("buildings", []):
			var bid := str(item["id"])
			buildings[bid] = item
			building_order.append(bid)

	var tdoc := _load_json("techs.json")
	if not tdoc.is_empty():
		for item in tdoc.get("techs", []):
			var tid := str(item["id"])
			techs[tid] = item
			tech_order.append(tid)

	if buildings.is_empty() or techs.is_empty() or tile_infra.is_empty():
		errors.append("核心数据表为空")
	else:
		_validate_tech_dag()
	return errors.is_empty()


func _validate_tech_dag() -> void:
	# 校验科技树无环且前置均存在
	var state: Dictionary = {} # 0=unvisited, 1=visiting, 2=done
	for tid in tech_order:
		for req in techs[tid].get("prereqs", []):
			if not techs.has(str(req)):
				errors.append("科技 %s 引用了不存在的前置 %s" % [tid, str(req)])
	for tid in tech_order:
		if int(state.get(tid, 0)) == 0:
			if _dfs_has_cycle(tid, state):
				errors.append("科技树存在循环依赖: %s" % tid)
				break


func _dfs_has_cycle(p_id: String, p_state: Dictionary) -> bool:
	p_state[p_id] = 1
	for req in techs.get(p_id, {}).get("prereqs", []):
		var r := str(req)
		var st := int(p_state.get(r, 0))
		if st == 1:
			return true
		if st == 0 and techs.has(r) and _dfs_has_cycle(r, p_state):
			return true
	p_state[p_id] = 2
	return false


func _load_json(p_name: String) -> Dictionary:
	var path := DATA_DIR + p_name
	if not FileAccess.file_exists(path):
		errors.append("缺少数据文件: %s" % path)
		return {}
	var parsed = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not parsed is Dictionary:
		errors.append("JSON 解析失败: %s" % path)
		return {}
	return parsed


func get_resource(p_id: String) -> Dictionary:
	return resources.get(p_id, {})


func get_resource_durability(p_id: String) -> String:
	return str(get_resource(p_id).get("durability", "durable"))


func is_resource_durable(p_id: String) -> bool:
	return get_resource_durability(p_id) == "durable"


func get_tile_infra(p_id: String) -> Dictionary:
	return tile_infra.get(p_id, {})


func get_trunk(p_id: String) -> Dictionary:
	return trunks.get(p_id, {})


func get_module(p_id: String) -> Dictionary:
	return modules.get(p_id, {})


func get_tech_pack_recipe(p_id: String) -> Dictionary:
	return tech_pack_recipes.get(p_id, {})


func get_building(p_id: String) -> Dictionary:
	return buildings.get(p_id, {})


func get_tech(p_id: String) -> Dictionary:
	return techs.get(p_id, {})


func get_priority_class_name(p_class_id: String) -> String:
	return str(priority_class_map.get(p_class_id, {}).get("name", p_class_id))


func default_priority_order() -> Array[String]:
	return ["command", "infra", "survival", "production", "research", "other"]


func format_cost(p_cost: Dictionary) -> String:
	var parts: Array[String] = []
	for rid in resource_order:
		var v := float(p_cost.get(rid, 0.0))
		if v > 0.0:
			var r := get_resource(rid)
			if v < 1.0:
				parts.append("%s %.2f%s" % [str(r.get("name", rid)), v, str(r.get("unit", ""))])
			else:
				parts.append("%s %.0f%s" % [str(r.get("name", rid)), v, str(r.get("unit", ""))])
	return " · ".join(parts) if not parts.is_empty() else "无耗材"
