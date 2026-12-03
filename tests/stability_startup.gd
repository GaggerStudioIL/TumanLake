extends SceneTree

var failures: Array = []
var checks := 0

func _initialize() -> void:
	call_deferred("_run")

func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok:
		failures.append(message)
		push_error("STARTUP: " + message)

func wait_for_scene(path: String) -> bool:
	for attempt in 1500:
		if current_scene != null and current_scene.scene_file_path == path:
			await create_timer(0.1).timeout
			return true
		await create_timer(0.02).timeout
	return false

func _run() -> void:
	var saver = root.get_node("SaveManager")
	var player = root.get_node("PlayerData")
	if not str(saver.save_path).begins_with("res://build/regression-saves/"):
		quit(2)
		return
	check(saver.initialized and player.level == 1 and is_zero_approx(player.money), "Fresh character exists before the loading scene")
	check(change_scene_to_file("res://scenes/loading/LoadingScreen.tscn") == OK, "Actual loading scene starts")
	var intro_ready := await wait_for_scene("res://scenes/intro/IntroCinematic.tscn")
	check(intro_ready, "Threaded loader reaches intro")
	if not intro_ready:
		quit(1)
		return
	current_scene._finish_intro()
	var main_ready := await wait_for_scene("res://scenes/main/Main.tscn")
	check(main_ready, "Finishing intro reaches Main through the loader")
	if not main_ready:
		quit(1)
		return
	var main = current_scene
	check(player.level == 1 and is_zero_approx(player.money) and player.get_current_bait_quantity() == 30, "Scene transitions preserve the ordinary new profile without bonuses")
	main.profile_ui._open_avatar_picker()
	main.profile_ui.avatar_picker_grid.get_child(1).pressed.emit()
	var avatar: String = player.get_selected_avatar_id()
	check(saver.save_game() and saver.load_game(true) and player.get_selected_avatar_id() == avatar, "Profile avatar chosen through its existing button persists")
	for dimensions in [Vector2i(1200, 540), Vector2i(960, 600)]:
		root.size = dimensions
		await create_timer(0.15).timeout
		main.shop_ui.open()
		await create_timer(0.1).timeout
		var viewport: Rect2 = main.get_viewport_rect()
		check(viewport.encloses(main.shop_panel.get_global_rect()), "Shop panel remains within the desktop viewport at " + str(dimensions))
		main.shop_ui.close()
		main.inventory_ui.open()
		await create_timer(0.1).timeout
		check(viewport.encloses(main.inventory_panel.get_global_rect()), "Inventory panel remains within the desktop viewport at " + str(dimensions))
		if DisplayServer.get_name() != "headless":
			await RenderingServer.frame_post_draw
			root.get_texture().get_image().save_png("res://build/stability-review/startup_%dx%d.png" % [dimensions.x, dimensions.y])
		main.inventory_ui.close()
	var report := "STARTUP RESULT: %d checks, %d failures" % [checks, failures.size()]
	print(report)
	var file := FileAccess.open("res://build/stability-review/startup-report.txt", FileAccess.WRITE)
	file.store_string(report + "\n" + "\n".join(failures))
	file.close()
	quit(0 if failures.is_empty() else 1)
