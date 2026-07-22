extends Control

const DEFAULT_INTRO_SCENE_PATH := "res://scenes/intro/IntroCinematic.tscn"
const DEFAULT_GAME_SCENE_PATH := "res://scenes/main/Main.tscn"
const BACKGROUND_TEXTURE: Texture2D = preload("res://assets/app/tuman_lake_splash.png")
const DESIGN_SIZE := Vector2(1671.0, 941.0)
const PROGRESS_FILL_RECT := Rect2(Vector2(515.0, 812.0), Vector2(636.0, 24.0))
const MIN_VISIBLE_MSEC := 420

static var requested_scene_path := ""

var _target_scene_path := ""
var _target_progress := 0.0
var _displayed_progress := 0.0
var _load_started_msec := 0
var _finishing := false

var _background: TextureRect
var _progress_root: Control
var _progress_fill: Panel

static func request_scene_load(scene_path: String) -> void:
	requested_scene_path = scene_path

func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	mouse_filter = Control.MOUSE_FILTER_STOP
	_build_nodes()
	_apply_layout()
	_start_loading()

func _process(delta: float) -> void:
	if _finishing:
		return
	_poll_loading_status()
	_update_displayed_progress(delta)

func _notification(what: int) -> void:
	if what == NOTIFICATION_RESIZED:
		_apply_layout()

func _build_nodes() -> void:
	_background = TextureRect.new()
	_background.name = "Background"
	_background.texture = BACKGROUND_TEXTURE
	_background.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_background.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	_background.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_background)

	_progress_root = Control.new()
	_progress_root.name = "ProgressRoot"
	_progress_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_progress_root)

	_progress_fill = Panel.new()
	_progress_fill.name = "ProgressFill"
	_progress_fill.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_progress_root.add_child(_progress_fill)

func _start_loading() -> void:
	_load_started_msec = Time.get_ticks_msec()
	_target_scene_path = _consume_target_scene_path()
	_set_progress(0.0)
	var error := ResourceLoader.load_threaded_request(_target_scene_path)
	if error != OK:
		push_error("LoadingScreen: cannot start loading scene: %s" % _target_scene_path)
		_change_to_target_scene_sync()

func _consume_target_scene_path() -> String:
	var scene_path := requested_scene_path
	requested_scene_path = ""
	if scene_path != "":
		return scene_path
	if _should_play_intro():
		return DEFAULT_INTRO_SCENE_PATH
	return DEFAULT_GAME_SCENE_PATH

func _should_play_intro() -> bool:
	var save_manager := get_node_or_null("/root/SaveManager")
	if save_manager != null and save_manager.has_method("is_intro_enabled"):
		return bool(save_manager.call("is_intro_enabled"))
	return true

func _poll_loading_status() -> void:
	var progress_values: Array = []
	var status := ResourceLoader.load_threaded_get_status(_target_scene_path, progress_values)
	match status:
		ResourceLoader.THREAD_LOAD_IN_PROGRESS:
			if not progress_values.is_empty():
				_target_progress = clampf(float(progress_values[0]), 0.0, 0.98)
		ResourceLoader.THREAD_LOAD_LOADED:
			_target_progress = 1.0
			if _displayed_progress >= 0.995 and Time.get_ticks_msec() - _load_started_msec >= MIN_VISIBLE_MSEC:
				_change_to_loaded_scene()
		ResourceLoader.THREAD_LOAD_FAILED, ResourceLoader.THREAD_LOAD_INVALID_RESOURCE:
			push_error("LoadingScreen: failed loading scene: %s" % _target_scene_path)
			_change_to_target_scene_sync()

func _update_displayed_progress(delta: float) -> void:
	var fill_speed := 2.8
	if _target_progress >= 1.0:
		fill_speed = 5.5
	_displayed_progress = move_toward(_displayed_progress, _target_progress, delta * fill_speed)
	_set_progress(_displayed_progress)

func _set_progress(value: float) -> void:
	_displayed_progress = clampf(value, 0.0, 1.0)
	if _progress_root == null or _progress_fill == null:
		return
	_progress_fill.size = Vector2(_progress_root.size.x * _displayed_progress, _progress_root.size.y)

func _change_to_loaded_scene() -> void:
	if _finishing:
		return
	_finishing = true
	var packed_scene := ResourceLoader.load_threaded_get(_target_scene_path) as PackedScene
	if packed_scene == null:
		push_error("LoadingScreen: loaded resource is not a PackedScene: %s" % _target_scene_path)
		_finishing = false
		_change_to_target_scene_sync()
		return
	get_tree().change_scene_to_packed(packed_scene)

func _change_to_target_scene_sync() -> void:
	if _finishing:
		return
	_finishing = true
	get_tree().change_scene_to_file(_target_scene_path)

func _apply_layout() -> void:
	var viewport_size := _get_layout_size()
	_set_full_rect(self)
	_set_full_rect(_background)

	if _progress_root == null:
		return
	var content_rect := _get_background_content_rect(viewport_size)
	var scale := content_rect.size.x / DESIGN_SIZE.x
	var progress_rect := Rect2(
		content_rect.position + PROGRESS_FILL_RECT.position * scale,
		PROGRESS_FILL_RECT.size * scale
	)

	_progress_root.set_anchors_preset(Control.PRESET_TOP_LEFT)
	_progress_root.position = progress_rect.position
	_progress_root.size = progress_rect.size
	_progress_root.custom_minimum_size = progress_rect.size
	_apply_progress_style(progress_rect.size.y)
	_set_progress(_displayed_progress)

func _get_layout_size() -> Vector2:
	var viewport_size := get_viewport_rect().size
	if viewport_size.x <= 1.0 or viewport_size.y <= 1.0:
		return DESIGN_SIZE
	return viewport_size

func _get_background_content_rect(viewport_size: Vector2) -> Rect2:
	var texture_size := BACKGROUND_TEXTURE.get_size()
	if texture_size.x <= 0.0 or texture_size.y <= 0.0:
		texture_size = DESIGN_SIZE
	var scale := maxf(viewport_size.x / texture_size.x, viewport_size.y / texture_size.y)
	var content_size := texture_size * scale
	return Rect2((viewport_size - content_size) * 0.5, content_size)

func _set_full_rect(control: Control) -> void:
	if control == null:
		return
	control.set_anchors_preset(Control.PRESET_FULL_RECT)
	control.offset_left = 0.0
	control.offset_top = 0.0
	control.offset_right = 0.0
	control.offset_bottom = 0.0

func _apply_progress_style(progress_height: float) -> void:
	if _progress_fill == null:
		return
	var fill_style := StyleBoxFlat.new()
	fill_style.bg_color = Color(1.0, 0.62, 0.16, 0.92)
	fill_style.border_color = Color(1.0, 0.88, 0.44, 0.82)
	fill_style.set_border_width_all(maxi(1, int(round(progress_height * 0.05))))
	fill_style.set_corner_radius_all(maxi(2, int(round(progress_height * 0.5))))
	fill_style.shadow_color = Color(1.0, 0.46, 0.10, 0.35)
	fill_style.shadow_size = maxi(2, int(round(progress_height * 0.35)))
	_progress_fill.add_theme_stylebox_override("panel", fill_style)
