extends Control

var values: Array = []
var accent: Color = Color(0.18, 0.78, 1.0, 1.0)


func setup(new_values: Array, new_accent: Color) -> void:
	values.clear()
	for value in new_values:
		values.append(float(value))
	accent = new_accent
	queue_redraw()


func _notification(what: int) -> void:
	if what == NOTIFICATION_RESIZED:
		queue_redraw()


func _draw() -> void:
	if values.is_empty() or size.x <= 4.0 or size.y <= 4.0:
		return

	var chart := Rect2(Vector2(6.0, 7.0), Vector2(maxf(size.x - 12.0, 1.0), maxf(size.y - 14.0, 1.0)))
	var forecast_x := chart.position.x + chart.size.x * 0.68
	draw_rect(Rect2(Vector2(forecast_x, chart.position.y), Vector2(chart.end.x - forecast_x, chart.size.y)), Color(0.20, 0.70, 0.86, 0.12), true)

	for i in range(5):
		var y := chart.position.y + chart.size.y * float(i) / 4.0
		draw_line(Vector2(chart.position.x, y), Vector2(chart.end.x, y), Color(0.82, 0.92, 0.94, 0.12), 1.0)

	var dash_y := chart.position.y
	while dash_y < chart.end.y:
		draw_line(Vector2(forecast_x, dash_y), Vector2(forecast_x, minf(dash_y + 5.0, chart.end.y)), Color(0.10, 0.88, 1.0, 0.62), 1.0)
		dash_y += 9.0

	var min_value := INF
	var max_value := -INF
	for value in values:
		min_value = minf(min_value, float(value))
		max_value = maxf(max_value, float(value))
	if absf(max_value - min_value) < 0.01:
		min_value -= 0.5
		max_value += 0.5

	var points := PackedVector2Array()
	for i in range(values.size()):
		var ratio_x := 0.0 if values.size() == 1 else float(i) / float(values.size() - 1)
		var ratio_y := (float(values[i]) - min_value) / (max_value - min_value)
		var point := Vector2(
			chart.position.x + chart.size.x * ratio_x,
			chart.end.y - chart.size.y * clampf(ratio_y, 0.0, 1.0)
		)
		points.append(point)

	if points.size() >= 2:
		for i in range(points.size() - 1):
			draw_line(points[i], points[i + 1], Color(accent.r, accent.g, accent.b, 0.28), 5.0, true)
			draw_line(points[i], points[i + 1], Color(0.92, 0.98, 1.0, 0.88), 2.0, true)

	for point in points:
		draw_circle(point, 5.0, Color(accent.r, accent.g, accent.b, 0.18))
		draw_circle(point, 3.2, Color(1.0, 1.0, 1.0, 0.94))
