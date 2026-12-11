extends Node
## 全局输入路由：空格暂停/继续，Esc 返回上一界面（局部弹窗与建造模式由主界面优先处理）。

const PAUSE_SCREENS: Array[String] = ["main_screen", "starmap"]

const BACK_TARGETS: Dictionary = {
	"main_screen": "res://scenes/game/game_menu.tscn",
	"game_menu": "res://scenes/game/main_screen.tscn",
	"starmap": "res://scenes/game/main_screen.tscn",
}

const LOCAL_MODAL_NAMES: Array[String] = [
	"TechOverlay", "ChronicleOverlay", "EventOverlay", "VictoryOverlay",
	"GameOverOverlay", "DeveloperOverlay", "RebirthOverlay", "SaveOverlay", "SaveBrowser",
]


func _unhandled_key_input(event: InputEvent) -> void:
	if not event is InputEventKey:
		return
	var ke := event as InputEventKey
	if not ke.pressed or ke.echo:
		return

	if _is_space(ke) and can_toggle_pause(GameState.current_screen):
		if GameState.is_founded():
			GameState.toggle_pause()
			get_viewport().set_input_as_handled()
		return

	if not _is_cancel(ke) or _has_visible_local_modal():
		return
	var target := resolve_back_target(GameState.current_screen)
	if target.is_empty():
		return
	if GameState.current_screen == "main_screen" and not GameState.paused:
		GameState.toggle_pause()
	elif GameState.current_screen == "game_menu" and GameState.paused:
		GameState.toggle_pause()
	get_viewport().set_input_as_handled()
	get_tree().change_scene_to_file(target)


func can_toggle_pause(p_screen_name: String) -> bool:
	return GameState.game_started and p_screen_name in PAUSE_SCREENS


func resolve_back_target(p_screen_name: String) -> String:
	if p_screen_name == "settings":
		return GameState.settings_return_scene
	return str(BACK_TARGETS.get(p_screen_name, ""))


func _has_visible_local_modal() -> bool:
	for modal_name in LOCAL_MODAL_NAMES:
		var modal := get_tree().root.find_child(modal_name, true, false)
		if modal is CanvasItem and (modal as CanvasItem).is_visible_in_tree():
			return true
	return false


func _is_space(p_event: InputEventKey) -> bool:
	return p_event.keycode == KEY_SPACE or p_event.physical_keycode == KEY_SPACE


func _is_cancel(p_event: InputEventKey) -> bool:
	return p_event.is_action_pressed("ui_cancel") or p_event.keycode == KEY_ESCAPE or p_event.physical_keycode == KEY_ESCAPE
