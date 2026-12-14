class_name GameData
extends RefCounted
## v2.0 统一数据配置加载器：
## 加载 34 种六分类精炼硬核资源、六大网络、6 类线网小建筑、1m×1m 现实尺度固定建筑与实证科技解锁树。

const DATA_DIR := "res://resources/data/"

var resources: Dictionary = {}
var resource_order: Array[String] = []
var storable_resource_ids: Array[String] = []
var ore_resource_ids: Array[String] = []
var field_resource_ids: Array[String] = []
var tech_resource_ids: Array[String] = []
var resources_by_category: Dictionary = {}
var networks: Dictionary = {}
var network_order: Array[String] = []
var conduits: Dictionary = {}
var conduit_order: Array[String] = []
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
	networks.clear()
	network_order.clear()
	conduits.clear()
	conduit_order.clear()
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
		for item in bdoc.get("networks", []):
			var nid := str(item["id"])
			networks[nid] = item
			network_order.append(nid)
		for item in bdoc.get("conduits", []):
			var cid := str(item["id"])
			conduits[cid] = item
			conduit_order.append(cid)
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

	if buildings.is_empty() or techs.is_empty() or networks.is_empty():
		errors.append("核心数据表为空")
	return errors.is_empty()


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


func get_network(p_id: String) -> Dictionary:
	return networks.get(p_id, {})


func get_conduit(p_id: String) -> Dictionary:
	return conduits.get(p_id, {})


func get_building(p_id: String) -> Dictionary:
	return buildings.get(p_id, {})


func get_tech(p_id: String) -> Dictionary:
	return techs.get(p_id, {})


func get_conduit_for_network(p_net_type: String) -> String:
	var nd := get_network(p_net_type)
	return str(nd.get("conduit", "mat_path"))


func get_conduits_for_network(p_net_type: String) -> Array[String]:
	var out: Array[String] = []
	for cid in conduit_order:
		if str(conduits[cid].get("network", "")) == p_net_type:
			out.append(cid)
	return out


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
