class_name GameData
extends RefCounted
## 加载并校验 v2 的 JSON 数据表（建筑、科技、目标、事件与遗迹碑文）。

const BUILDINGS_PATH := "res://resources/data/buildings.json"
const TECHS_PATH := "res://resources/data/techs.json"
const OBJECTIVES_PATH := "res://resources/data/objectives.json"
const EVENTS_PATH := "res://resources/data/events.json"

const RESOURCE_ORDER: Array[String] = ["food", "stone", "metal", "fuel", "alloy", "rare", "astro_data"]
const RESOURCE_NAMES: Dictionary = {
	"food": "食物",
	"stone": "石材",
	"metal": "金属",
	"fuel": "燃料",
	"alloy": "合金",
	"rare": "稀有元素",
	"knowledge": "知识",
	"astro_data": "天象数据",
}

var categories: Array = []
var buildings: Dictionary = {}        # id -> Dictionary
var building_order: Array[String] = []
var eras: Array = []
var techs: Dictionary = {}            # id -> Dictionary
var tech_order: Array[String] = []
var objectives: Array = []
var events: Dictionary = {}           # id -> Dictionary
var event_order: Array[String] = []
var ruin_lore: Array = []
var errors: PackedStringArray = PackedStringArray()


func load_all() -> bool:
	errors.clear()
	categories.clear()
	buildings.clear()
	building_order.clear()
	eras.clear()
	techs.clear()
	tech_order.clear()
	objectives.clear()
	events.clear()
	event_order.clear()
	ruin_lore.clear()

	var bdoc := _read_json(BUILDINGS_PATH)
	var tdoc := _read_json(TECHS_PATH)
	var odoc := _read_json(OBJECTIVES_PATH)
	var edoc := _read_json(EVENTS_PATH)
	if not errors.is_empty():
		return false

	for entry in tdoc.get("eras", []):
		eras.append(entry)
	for entry in tdoc.get("techs", []):
		var tid := str(entry.get("id", ""))
		if tid.is_empty() or techs.has(tid):
			errors.append("techs.json 无效或重复科技 ID: %s" % tid)
			continue
		techs[tid] = entry
		tech_order.append(tid)

	for entry in bdoc.get("categories", []):
		categories.append(entry)
	for entry in bdoc.get("buildings", []):
		var bid := str(entry.get("id", ""))
		if bid.is_empty() or buildings.has(bid):
			errors.append("buildings.json 无效或重复建筑 ID: %s" % bid)
			continue
		buildings[bid] = entry
		building_order.append(bid)

	for entry in odoc.get("objectives", []):
		objectives.append(entry)

	for entry in edoc.get("events", []):
		var eid := str(entry.get("id", ""))
		if eid.is_empty() or events.has(eid):
			errors.append("events.json 无效或重复事件 ID: %s" % eid)
			continue
		events[eid] = entry
		event_order.append(eid)
	for entry in edoc.get("ruin_lore", []):
		ruin_lore.append(entry)

	_validate_references()
	return errors.is_empty()


func _read_json(p_path: String) -> Dictionary:
	if not FileAccess.file_exists(p_path):
		errors.append("缺少数据文件: %s" % p_path)
		return {}
	var text := FileAccess.get_file_as_string(p_path)
	var parsed = JSON.parse_string(text)
	if not parsed is Dictionary:
		errors.append("JSON 解析失败: %s" % p_path)
		return {}
	return parsed


func _validate_references() -> void:
	for era in eras:
		for req_t in era.get("req_techs", []):
			if not techs.has(str(req_t)):
				errors.append("时代门槛引用未知科技: %s" % str(req_t))
	for bid in building_order:
		var def: Dictionary = buildings[bid]
		var tech_id := str(def.get("tech", ""))
		if not tech_id.is_empty() and not techs.has(tech_id):
			errors.append("建筑 %s 引用未知科技: %s" % [bid, tech_id])
		var up_to := str(def.get("upgrade_to", ""))
		if not up_to.is_empty() and not buildings.has(up_to):
			errors.append("建筑 %s 升级目标不存在: %s" % [bid, up_to])
		var up_tech := str(def.get("upgrade_tech", ""))
		if not up_tech.is_empty() and not techs.has(up_tech):
			errors.append("建筑 %s 升级科技不存在: %s" % [bid, up_tech])


func get_building(p_id: String) -> Dictionary:
	return buildings.get(p_id, {})


func get_tech(p_id: String) -> Dictionary:
	return techs.get(p_id, {})


func get_era_name(p_era: int) -> String:
	for era in eras:
		if int(era.get("id", -1)) == p_era:
			return str(era.get("name", "时代 %d" % p_era))
	return "时代 %d" % p_era


func get_buildings_unlocked_by(p_tech_id: String) -> Array[String]:
	var result: Array[String] = []
	for bid in building_order:
		if str(buildings[bid].get("tech", "")) == p_tech_id:
			result.append(bid)
	return result
