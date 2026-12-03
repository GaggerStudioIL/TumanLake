# Inventory layout and flat styles matching the harbor's glass panels and tabs.
extends RefCounted

const PanelStyle := preload("res://scripts/ui/components/TumanPanel.gd")
const TEXT_PRIMARY := Color(0.95, 1.0, 0.94, 1.0)
const TEXT_SECONDARY := Color(0.72, 0.86, 0.80, 0.94)
const BLUE := Color(0.05, 0.62, 1.0, 0.86)
const MIN_GRID_COLUMNS := 3
const MAX_GRID_COLUMNS := 6


static func flat(bg: Color, border := Color.TRANSPARENT, radius := 6, padding := 0) -> StyleBoxFlat:
	return PanelStyle.make_style(bg, border, radius, padding, 0, Color.TRANSPARENT)


static func apply_full_rect(control: Control, viewport_size: Vector2) -> void:
	control.set_anchors_preset(Control.PRESET_TOP_LEFT)
	control.position = Vector2.ZERO
	control.size = viewport_size
	control.custom_minimum_size = Vector2.ZERO


static func get_window_rect(viewport_size: Vector2) -> Rect2:
	return Rect2(Vector2.ZERO, viewport_size)


static func get_metrics(window_size: Vector2) -> Dictionary:
	var scale := clampf(minf(window_size.x / 960.0, window_size.y / 540.0), 0.85, 1.15)
	return {
		"scale": scale, "x_scale": scale, "y_scale": scale, "gap": 10.0 * scale,
		"tab_button_width": maxf((window_size.x - 96.0) / 10.0, 78.0),
		"tab_button_height": 38.0 * scale,
		"chip_width": 92.0 * scale, "chip_height": 32.0 * scale
	}


static func get_inventory_content_layout(window_size: Vector2) -> Dictionary:
	var scale: float = get_metrics(window_size).get("scale", 1.0)
	var inset := 20.0 * scale
	var inner_x := inset + 10.0 * scale
	var inner_width := window_size.x - inner_x * 2.0
	var details_width := clampf(inner_width * 0.30, 270.0 * scale, 310.0 * scale)
	var grid_width := inner_width - details_width - 10.0 * scale
	var body_y := 126.0 * scale
	var bottom := window_size.y - 24.0 * scale
	var footer_height := 30.0 * scale
	var footer_y := bottom - footer_height
	return {
		"frame_pos": Vector2(inset, 68.0 * scale),
		"frame_size": Vector2(window_size.x - inset * 2.0, window_size.y - 82.0 * scale),
		"header_pos": Vector2(inset, 14.0 * scale),
		"header_size": Vector2(window_size.x - inset * 2.0, 46.0 * scale),
		"close_pos": Vector2(window_size.x - inset - 34.0 * scale, 20.0 * scale),
		"close_size": Vector2(34.0, 34.0) * scale,
		"tab_pos": Vector2(inner_x, 76.0 * scale),
		"tab_size": Vector2(inner_width, 44.0 * scale),
		"toolbar_pos": Vector2(inner_x, body_y),
		"toolbar_size": Vector2(grid_width, 38.0 * scale),
		"grid_pos": Vector2(inner_x, body_y + 46.0 * scale),
		"grid_size": Vector2(grid_width, maxf(footer_y - body_y - 54.0 * scale, 100.0)),
		"details_pos": Vector2(inner_x + grid_width + 10.0 * scale, body_y),
		"details_size": Vector2(details_width, maxf(bottom - body_y, 150.0)),
		"footer_pos": Vector2(inner_x, footer_y),
		"footer_size": Vector2(grid_width, footer_height)
	}


static func get_grid_columns(grid_width: float) -> int:
	return clampi(int(floor((grid_width + 10.0) / 144.0)), MIN_GRID_COLUMNS, MAX_GRID_COLUMNS)


static func get_grid_card_size(grid_width: float, columns: int, gap: float) -> Vector2:
	# Leave room for the vertical scrollbar, even when it appears after layout.
	var width: float = floorf((grid_width - 12.0 - float(columns - 1) * gap) / float(columns))
	return Vector2(width, 126.0)


static func apply_window(panel: Panel) -> void:
	panel.add_theme_stylebox_override("panel", StyleBoxEmpty.new())


static func apply_outer_frame(panel: Panel) -> void:
	var style := flat(Color(0.008, 0.012, 0.012, 0.70), Color(0.92, 0.96, 0.94, 0.92))
	style.shadow_size = 6
	style.shadow_color = Color(0.0, 0.0, 0.0, 0.34)
	panel.add_theme_stylebox_override("panel", style)


static func apply_blue_frame(panel: Panel) -> void:
	panel.add_theme_stylebox_override("panel", flat(Color(0.006, 0.018, 0.020, 0.54), BLUE, 5))


static func apply_panel(panel: Panel, asset_name: String, _margins := Vector4.ZERO) -> void:
	match asset_name:
		"content_panel_wide":
			apply_blue_frame(panel)
		"slot_normal":
			panel.add_theme_stylebox_override("panel", StyleBoxEmpty.new())
		_:
			panel.add_theme_stylebox_override("panel", flat(Color(0.020, 0.046, 0.050, 0.70), Color(0.58, 0.86, 0.80, 0.22), 8))


static func button_states(button: Button, bg: Color, border: Color, radius: int, font_size: int) -> void:
	button.focus_mode = Control.FOCUS_NONE
	button.add_theme_stylebox_override("focus", StyleBoxEmpty.new())
	button.add_theme_stylebox_override("normal", flat(bg, border, radius, 5))
	button.add_theme_stylebox_override("hover", flat(Color(0.034, 0.074, 0.074, 0.86), Color(0.58, 0.86, 0.80, 0.48), radius, 5))
	button.add_theme_stylebox_override("pressed", flat(Color(0.028, 0.108, 0.096, 0.92), Color(0.58, 0.86, 0.80, 0.60), radius, 5))
	button.add_theme_stylebox_override("disabled", flat(Color(0.024, 0.034, 0.036, 0.60), Color(0.48, 0.56, 0.54, 0.16), radius, 5))
	button.add_theme_font_size_override("font_size", font_size)
	button.add_theme_color_override("font_color", TEXT_PRIMARY)
	button.add_theme_color_override("font_hover_color", Color.WHITE)
	button.add_theme_color_override("font_pressed_color", TEXT_PRIMARY)
	button.add_theme_color_override("font_disabled_color", Color(0.54, 0.62, 0.60, 0.88))


static func apply_close_button(button: Button) -> void:
	button_states(button, Color.TRANSPARENT, Color.TRANSPARENT, 5, 18)
	button.text = ""
	button.icon = preload("res://assets/ui/harbor/icons/close_but.png")
	button.expand_icon = true
	button.add_theme_constant_override("icon_max_width", 28)
	button.add_theme_color_override("icon_normal_color", Color(1.0, 1.0, 1.0, 0.92))
	button.tooltip_text = "Закрыть инвентарь"


static func apply_tab_button(button: Button, active: bool, font_size := 14) -> void:
	var border := Color(0.90, 0.94, 0.92, 0.82) if active else Color.TRANSPARENT
	button_states(button, Color(0.10, 0.11, 0.10, 0.72) if active else Color.TRANSPARENT, border, 17, font_size)
	button.add_theme_color_override("font_color", TEXT_PRIMARY if active else Color(0.82, 0.90, 0.86, 0.96))


static func apply_filter_button(button: Button, active: bool, font_size := 12) -> void:
	button_states(button, Color(0.016, 0.038, 0.040, 0.82) if active else Color.TRANSPARENT,
		Color(0.16, 0.78, 1.0, 0.36) if active else Color.TRANSPARENT, 7, font_size)
	button.add_theme_color_override("font_color", Color(0.16, 0.78, 1.0) if active else TEXT_SECONDARY)


static func apply_sort_option(option: OptionButton, font_size := 12) -> void:
	button_states(option, Color(0.018, 0.044, 0.046, 0.78), Color(0.50, 0.76, 0.72, 0.30), 7, font_size)
	var popup := option.get_popup()
	popup.add_theme_stylebox_override("panel", flat(Color(0.018, 0.038, 0.040, 1.0), Color(0.50, 0.76, 0.72, 0.48), 7, 8))
	popup.add_theme_stylebox_override("hover", flat(Color(0.04, 0.14, 0.16), Color.TRANSPARENT, 4, 4))
	popup.add_theme_color_override("font_color", TEXT_PRIMARY)
	popup.add_theme_font_size_override("font_size", font_size)


static func apply_item_card(button: Button, selected: bool, font_size := 12) -> void:
	button_states(button, Color(0.020, 0.046, 0.050, 0.70), BLUE if selected else Color(0.58, 0.86, 0.80, 0.22), 8, font_size)
	if selected:
		button.add_theme_stylebox_override("normal", flat(Color(0.020, 0.090, 0.100, 0.90), BLUE, 8))


static func apply_badge_label(label: Label, badge_name: String, font_size := 10) -> void:
	var equipped := badge_name == "badge_equipped"
	label.add_theme_stylebox_override("normal", flat(Color(0.035, 0.12, 0.10, 0.94) if equipped else Color(0.012, 0.030, 0.032, 0.94), Color(0.50, 0.86, 0.72, 0.30), 5, 3))
	label.add_theme_color_override("font_color", Color(0.70, 0.96, 0.78) if equipped else TEXT_PRIMARY)
	label.add_theme_font_size_override("font_size", font_size)


static func apply_chip_label(label: Label, font_size := 12) -> void:
	label.add_theme_stylebox_override("normal", StyleBoxEmpty.new())
	label.add_theme_color_override("font_color", TEXT_SECONDARY)
	label.add_theme_font_size_override("font_size", font_size)


static func apply_details_panel(panel: Panel) -> void:
	apply_blue_frame(panel)


static func apply_preview_panel(panel: Panel) -> void:
	panel.add_theme_stylebox_override("panel", flat(Color(0.020, 0.046, 0.050, 0.50), Color(0.58, 0.86, 0.80, 0.16), 8))


static func apply_description_panel(panel: Panel) -> void:
	panel.add_theme_stylebox_override("panel", StyleBoxEmpty.new())


static func apply_action_button(button: Button, variant: String, font_size := 12) -> void:
	var accent := Color(0.50, 0.76, 0.72, 0.40)
	var bg := Color(0.018, 0.044, 0.046, 0.78)
	if variant == "primary":
		accent = Color(0.62, 1.0, 0.82, 0.54)
		bg = Color(0.040, 0.145, 0.125, 0.92)
	elif variant == "danger":
		accent = Color(1.0, 0.55, 0.42, 0.42)
		bg = Color(0.10, 0.038, 0.036, 0.82)
	button_states(button, bg, accent, 7, font_size)


static func apply_pager_button(button: Button, active := false, font_size := 13) -> void:
	apply_filter_button(button, active, font_size)


static func apply_square_button(button: Button, font_size := 16) -> void:
	apply_filter_button(button, false, font_size)
