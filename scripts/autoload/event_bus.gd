extends Node
## 全局事件总线

signal screen_changed(screen_name: String)
signal game_started(universe_name: String)
signal game_loaded(universe_name: String)
signal game_paused(paused: bool)
signal time_scale_changed(scale: float)
signal game_over(reason: String)
signal victory_achieved(victory_type: String)
signal sky_phase_changed(new_phase: String)
signal era_changed(new_era: int, era_name: String)
signal message_posted(text: String, level: String)
