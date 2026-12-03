# Run with a fresh isolated profile, never with the player's user:// save.
# godot --headless --path . --script tests/release_regression.gd -- --test-profile=release_suite_unique
extends SceneTree

var player
var saver
var fishing
var inventory
var skills
var condition
var baseline: Dictionary
var test_directory: String
var failures: Array[String] = []
var checks := 0
var report: Array[String] = []

func _initialize() -> void:
	call_deferred("_run")

func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok:
		failures.append(message)
		push_error("REGRESSION: " + message)

func settle() -> void:
	for frame in 4:
		await process_frame

func write_json(path: String, data: Dictionary) -> void:
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var file := FileAccess.open(path, FileAccess.WRITE)
	file.store_string(JSON.stringify(data))
	file.close()

func fixture(name: String, data: Dictionary) -> void:
	saver.save_path = test_directory.path_join(name).path_join("save_game.json")
	write_json(saver.save_path, data)
	check(saver.load_game(true), "Load fixture: " + name)

func sample_fish() -> Dictionary:
	return {"id": "roach", "name": "Плотва", "weight": 0.30, "price": 12,
		"base_xp": 100, "rarity": "common", "behavior": "calm", "catch_rank": "normal",
		"fish_status": "normal", "tackle_type": "float"}

func _run() -> void:
	player = root.get_node("PlayerData")
	saver = root.get_node("SaveManager")
	fishing = root.get_node("FishingManager")
	inventory = root.get_node("InventoryManager")
	skills = root.get_node("SkillDatabase")
	condition = root.get_node("PlayerConditionManager")
	if not str(saver.save_path).begins_with("res://build/regression-saves/"):
		push_error("Pass --test-profile=release_suite_unique; refusing to use a real save")
		quit(2)
		return
	test_directory = str(saver.save_path).get_base_dir().path_join("cases")
	baseline = saver._read_valid_save(saver.save_path).get("data", {}).duplicate(true)
	check(saver.initialized, "Autoload initializes saves before any scene")
	check(player.level == 1 and is_zero_approx(player.money), "Fresh profile starts at level 1 with zero money")
	check(player.has_usable_basic_tackle() and player.get_current_bait_quantity() == 30, "Fresh profile has the intended working starter kit")
	check(not root.get_node("BuildConfig").ENABLE_TEST_UNLOCK_PROFILE, "Test unlock profile is disabled")
	_test_thumbnails()
	_test_survival()
	await _test_save_lifecycle()
	_test_skills()
	_test_hook_and_xp()
	await _test_catch_and_commerce()
	var followup_cases = load("res://tests/catch_save_and_kit_cases.gd").new()
	await followup_cases.run(self)
	var stability_cases = load("res://tests/stability_gameplay_cases.gd").new()
	await stability_cases.run(self)
	var output := "Release regression: %d checks, %d failures\n" % [checks, failures.size()]
	output += "\n".join(report) + "\n" + "\n".join(failures)
	var file := FileAccess.open(test_directory.path_join("report.txt"), FileAccess.WRITE)
	file.store_string(output)
	file.close()
	print(output)
	quit(0 if failures.is_empty() else 1)

func _test_thumbnails() -> void:
	var manifest: Array = JSON.parse_string(FileAccess.get_file_as_string("res://assets/ui/thumbnails/manifest.json"))
	var loader = load("res://scripts/ui/helpers/UIThumbnails.gd")
	for entry in manifest:
		var texture: Texture2D = loader.get_texture(str(entry.source))
		check(texture != null and texture.resource_path == str(entry.thumbnail), "Prepared thumbnail is loaded: " + str(entry.source))
		check(texture.get_width() == int(entry.width) and texture.get_height() == int(entry.height), "Imported thumbnail retains its prepared dimensions")
		var ratio_error := absf(float(entry.width) / float(entry.source_width) - float(entry.height) / float(entry.source_height))
		check(ratio_error <= 1.0 / float(mini(int(entry.source_width), int(entry.source_height))), "Thumbnail preserves the original aspect ratio")
	report.append("PASS: all %d prepared thumbnails, import paths, dimensions and aspect ratios" % manifest.size())

func _test_survival() -> void:
	var old := baseline.duplicate(true)
	old["condition"] = {"health": 1.0, "body_temperature": 30.0, "hunger": 0.0}
	var retained_item: Dictionary = player._make_owned_survival_item(str(player.SURVIVAL_ITEM_CATALOG.keys()[0]), 2)
	old["owned_items"].append(retained_item)
	fixture("survival", old)
	var before: Dictionary = player.get_condition_save_data()
	condition._process(600.0)
	condition.update_condition(6000.0)
	condition.rest_to_safe_state()
	check(player.get_condition_save_data() == before, "Disabled survival never changes old condition values")
	check(not condition.is_processing() and condition.can_start_fishing(), "No survival timer or fishing block")
	for value in condition.get_fishing_modifiers().values():
		check(is_equal_approx(float(value), 1.0), "Every survival fishing modifier is neutral")
	for level in [1, 30]:
		for value in root.get_node("ProgressionDatabase").get_survival_multiplier_for_level(level).values():
			check(is_equal_approx(float(value), 1.0), "Progression has no hidden survival modifier")
	check(not player.use_survival_item("bread").get("success", true), "Hidden survival actions cannot consume items")
	check(player.get_survival_shop_items("food").is_empty(), "Survival purchases are disabled")
	check(saver.save_game() and saver.load_game(true), "Old condition can round-trip")
	check(player.get_condition_save_data() == before, "Reload does not restore survival or hidden penalties")
	check(player._get_owned_item_quantity(str(retained_item.id)) == 2, "Purchased survival items remain owned while disabled")
	report.append("PASS: disabled survival, old exhausted character, neutral modifiers")

func _test_save_lifecycle() -> void:
	var old := baseline.duplicate(true)
	old["money"] = 173.25
	old["level"] = 12
	old["current_xp"] = 55
	old["total_fish_caught"] = 18
	old["total_fish_weight"] = 6.4
	old["player_name"] = "Старый профиль"
	old["personal_records"] = {"roach": sample_fish()}
	old["inventory"] = [sample_fish()]
	old["owned_items"][1]["stats"]["durability"] = 0.55
	fixture("legacy", old)
	var saved_text := FileAccess.get_file_as_string(saver.save_path)
	saver.initialized = false
	root.get_node("TimeManager")._notification(MainLoop.NOTIFICATION_APPLICATION_PAUSED)
	check(FileAccess.get_file_as_string(saver.save_path) == saved_text, "Pause before initialization cannot overwrite progress")
	check(saver.load_game(true), "Initialize old progress")
	var intro = load("res://scenes/intro/IntroCinematic.tscn").instantiate()
	intro.change_scene_on_finish = false
	root.add_child(intro)
	await settle()
	root.get_node("TimeManager")._notification(MainLoop.NOTIFICATION_APPLICATION_PAUSED)
	root.get_node("TimeManager")._notification(MainLoop.NOTIFICATION_APPLICATION_RESUMED)
	check(saver.load_game(true), "Reload after pause/resume in intro")
	check(is_equal_approx(player.money, 173.25) and player.level == 12 and player.current_xp == 55, "Money, level and XP survive intro pause")
	check(player.total_fish_caught == 18 and player.personal_records.has("roach") and inventory.inventory.size() == 1, "Catch, statistics and records survive migration")
	check(is_equal_approx(float(player.owned_items[1].stats.durability), 0.55), "Loading never repairs worn equipment")
	intro.queue_free()
	await settle()
	var working: Dictionary = saver._read_valid_save(saver.save_path).data.duplicate(true)
	write_json(saver.save_path + ".bak", working)
	var corrupt := FileAccess.open(saver.save_path, FileAccess.WRITE)
	corrupt.store_string("{broken json")
	corrupt.close()
	check(saver.load_game(true) and saver.recovered_from_backup, "Corrupt primary recovers from backup")
	check(is_equal_approx(player.money, 173.25) and player.current_xp == 55, "Backup restores exact progress")
	check(saver._read_valid_save(saver.save_path + ".bak").get("ok", false), "Recovery never rotates corrupt data over backup")
	for path in [saver.save_path, saver.save_path + ".bak"]:
		var file := FileAccess.open(path, FileAccess.WRITE)
		file.store_string("{invalid")
		file.close()
	check(not saver.load_game(true) and saver.saving_blocked, "Two corrupt files block automatic saves")
	check(not saver.save_game() and FileAccess.get_file_as_string(saver.save_path) == "{invalid", "Load failure never replaces old files with defaults")
	var future := baseline.duplicate(true)
	future["save_version"] = 999
	saver.save_path = test_directory.path_join("future/save_game.json")
	write_json(saver.save_path, future)
	write_json(saver.save_path + ".bak", baseline)
	check(not saver.load_game(true) and saver.saving_blocked, "Future save versions cannot be silently downgraded to an old backup")
	check(not saver.save_game() and int(saver._read_valid_save(saver.save_path).get("unsupported_version", false)) == 1, "Unsupported progress remains untouched")
	var empty := baseline.duplicate(true)
	empty["owned_items"] = []
	empty["current_tackle"] = {}
	fixture("empty_gear", empty)
	check(player.owned_items.is_empty(), "Spent or broken starter equipment is not reissued on load")
	check(player.can_claim_rescue_kit().get("allowed", false), "Basic rescue kit remains available")
	report.append("PASS: startup/intro pause, backup recovery, corrupt-file protection, worn/empty gear")

func _test_skills() -> void:
	var data := baseline.duplicate(true)
	data["level"] = 30
	data["skill_points"] = 100
	data["total_skill_points_earned"] = 100
	fixture("skills", data)
	for tree_id in skills.get_tree_ids():
		for skill_id in skills.get_tree_skill_ids(tree_id):
			var definition: Dictionary = skills.get_skill(skill_id)
			check(skills.get_skill_effects_for_rank(skill_id, 0).is_empty(), "Zero rank: " + skill_id)
			for rank in [1, int(definition.max_rank)]:
				var effects: Dictionary = skills.get_skill_effects_for_rank(skill_id, rank)
				check(not effects.is_empty(), "First/max effect: " + skill_id)
				for effect in effects.keys():
					check(is_finite(float(effects[effect])) and float(effects[effect]) >= 0.0, "Finite bounded skill effect: " + skill_id)
	check(player.upgrade_skill("float_soft_hookset").get("success", false), "Skill purchase succeeds")
	check(player.skill_points == 99 and player.get_skill_rank("float_soft_hookset") == 1, "One purchase spends exactly one point and gives one rank")
	for rank in range(2, 6):
		check(player.upgrade_skill("float_soft_hookset").get("success", false), "Buy skill rank %d" % rank)
	check(player.skill_points == 85, "Ranks 1..5 spend exactly 15 points")
	check(not player.upgrade_skill("float_soft_hookset").get("success", true), "Maximum rank cannot be purchased again")
	player.skill_points = 0
	check(not player.upgrade_skill("float_bobber_control").get("success", true), "Insufficient points reject purchase")
	player.skill_points = 85
	player.level = 1
	check(not player.upgrade_skill("float_bobber_control").get("success", true), "Level requirement rejects purchase")
	check(not player.upgrade_skill("cooking_fish").get("success", true), "Unimplemented skills cannot be purchased")
	player.level = 30
	check(saver.save_game() and saver.load_game(true), "Purchased rank saves and reloads")
	check(player.get_skill_rank("float_soft_hookset") == 5 and player.skill_points == 85, "Rank and spent points survive reload")
	fixture("all_skills", data)
	var base_stats: Dictionary = player.get_tackle_stats()
	for skill_id in skills.get_tree_skill_ids("float_fishing"):
		for rank in skills.get_max_rank(skill_id):
			check(player.upgrade_skill(skill_id).get("success", false), "Available skill purchase: " + skill_id)
	var improved: Dictionary = player.get_tackle_stats()
	check(player.skill_points == 5, "All available maximum skills cost exactly 95 points")
	check(improved.hook_timing_bonus > base_stats.hook_timing_bonus and improved.hook_timing_bonus <= 0.20, "Hook bonus is applied and clamped")
	check(improved.float_stability_rating > base_stats.float_stability_rating and improved.float_stability_rating <= 1.0, "Bobber control affects stability")
	check(improved.fish_escape_modifier < base_stats.fish_escape_modifier, "Reeling and master skills lower escape risk")
	check(improved.break_chance < base_stats.break_chance and improved.leader_break_chance < base_stats.leader_break_chance, "Thin tackle protects both line and leader")
	check(is_equal_approx(improved.line_strength, base_stats.line_strength), "Break protection is not also applied as an extra strength bonus")
	check(player.can_use_second_bait(), "Double bait really unlocks its tackle slot")
	check(is_equal_approx(player.get_skill_effect_value("float_fishing_xp_bonus"), 0.25), "Compound master and XP effects combine once")
	var migrated := baseline.duplicate(true)
	migrated["level"] = 30
	migrated["skill_points"] = 7
	migrated["total_skill_points_earned"] = 13
	var inactive_id := ""
	for skill_id in skills.SKILLS.keys():
		if not skills.is_skill_available(skill_id):
			inactive_id = skill_id
			break
	migrated["learned_skills"] = {inactive_id: 3}
	migrated["skill_availability_migration_done"] = false
	fixture("refund", migrated)
	check(player.skill_points == 13 and not player.has_skill(inactive_id), "Refund actual rank costs, not rank count")
	check(saver.load_game(true) and player.skill_points == 13, "Migration refund is durable and never repeats")
	report.append("PASS: skill ranks 0/1/max, purchase constraints, compound effects, one-time actual-cost refund")

func _test_hook_and_xp() -> void:
	var data := baseline.duplicate(true)
	data["level"] = 12
	data["skill_points"] = 20
	data["total_skill_points_earned"] = 20
	fixture("mechanics", data)
	var catch_data := sample_fish()
	fishing._tackle_stats = player.get_tackle_stats()
	var before: Dictionary = fishing._build_bite_window_data("roach", catch_data, {})
	check(player.upgrade_skill("float_soft_hookset").get("success", false), "Purchase hook bonus")
	fishing._tackle_stats = player.get_tackle_stats()
	var after: Dictionary = fishing._build_bite_window_data("roach", catch_data, {})
	check(float(after.perfect_end) > float(before.perfect_end), "Purchased skill really widens the hook window")
	var elapsed := (float(before.perfect_end) + float(after.perfect_end)) * 0.5
	for enabled in [false, true]:
		fishing.is_fishing = true
		fishing.is_reeling = false
		fishing.fishing_state = fishing.FishingState.BITE_WINDOW
		fishing._last_hook_attempt_msec = -100000
		fishing._pending_catch = catch_data.duplicate(true)
		fishing._pending_bite_data = after.duplicate(true) if enabled else before.duplicate(true)
		fishing._bite_window_elapsed = elapsed
		fishing.try_hook()
		check(fishing.is_reeling == enabled, "Same actual hook succeeds only with the purchased timing bonus: %s" % enabled)
		fishing.cancel_current_fishing()
	player.learned_skills = {}
	var original_xp: int = fishing._award_catch_xp(catch_data).gained_xp
	player.learned_skills = {"float_fishing_xp": 1}
	var boosted_xp: int = fishing._award_catch_xp(catch_data).gained_xp
	check(boosted_xp == roundi(float(original_xp) * 1.03), "Real awarded XP includes the skill exactly once")
	check(saver.save_game() and saver.load_game(true), "XP bonus survives save/load")
	check(fishing._award_catch_xp(catch_data).gained_xp == boosted_xp, "Loaded skill still changes awarded XP")
	player.current_tackle["rod"] = player._make_tackle_component("river_spin_210")
	check(fishing._award_catch_xp(catch_data).gained_xp == original_xp, "Float XP skill does not affect spinning")
	report.append("PASS: actual hook outcome and awarded XP before/after skill purchase and reload")

func _test_catch_and_commerce() -> void:
	fixture("new_player", baseline)
	fishing._tackle_stats = player.get_tackle_stats()
	fishing._current_catch = sample_fish()
	fishing.is_reeling = true
	fishing._finish_reeling_success()
	var pending: Dictionary = saver.pending_catch_reward.duplicate(true)
	check(not pending.is_empty() and inventory.inventory.size() == 1, "Landing commits catch and pending confirmation")
	var earned_xp: int = player.current_xp
	check(earned_xp > 0 and player.total_fish_caught == 0, "XP is awarded before confirmation; statistics remain pending")
	check(saver.load_game(true), "Restart at catch popup")
	check(player.current_xp == earned_xp and inventory.inventory.size() == 1 and not saver.pending_catch_reward.is_empty(), "Restart preserves catch, XP and pending choice together")
	var restored_main = load("res://scenes/main/Main.tscn").instantiate()
	root.add_child(restored_main)
	await settle()
	check(not restored_main._pending_reward_catch.is_empty(), "Main restores the pending catch into the UI")
	for attempt in 150:
		if restored_main._catch_reward_buttons_ready:
			break
		await create_timer(0.02).timeout
	check(restored_main._is_catch_reward_open(), "Catch popup actually reopens after restarting")
	check(restored_main._catch_reward_buttons_ready, "Restored popup unlocks its confirmation buttons")
	restored_main._on_catch_keep_button_pressed()
	check(saver.pending_catch_reward.is_empty() and player.total_fish_caught == 1, "Restored popup confirms the catch")
	restored_main.queue_free()
	await settle()
	check(not saver.resolve_catch_reward("keep"), "Repeated confirmation cannot duplicate statistics")
	check(saver.load_game(true) and player.total_fish_caught == 1 and player.current_xp == earned_xp, "Confirmed catch/statistics persist without duplicate XP")
	var sale: Dictionary = root.get_node("SalesService").sell_fish_to_buyer_result(pending, "local_market")
	check(sale.get("success", false) and player.money > 0.0 and inventory.inventory.is_empty(), "First fish can be sold at the starting buyer")
	var main = load("res://scenes/main/Main.tscn").instantiate()
	root.add_child(main)
	await settle()
	check(main._should_show_first_run_hints() == (player.total_fish_caught <= 0), "First hints do not depend on beta mode")
	var affordable: Dictionary = {}
	for item in main.shop_ui._get_shop_items_for_category("bait"):
		if player.is_item_unlocked_for_player(item) and float(item.price) <= player.money:
			affordable = item
			break
	check(not affordable.is_empty(), "First sale can fund starting consumables")
	if not affordable.is_empty():
		var money_before: float = player.money
		var quantity_before: int = player._get_owned_item_quantity(str(affordable.id))
		main._on_shop_buy_pressed(str(affordable.id))
		check(player.money < money_before and player._get_owned_item_quantity(str(affordable.id)) > quantity_before, "Shop purchase charges money and adds consumables")
	var money_after: float = player.money
	var items_after: Array = player.owned_items.duplicate(true)
	check(saver.save_game() and saver.load_game(true), "Save purchased supplies")
	check(is_equal_approx(player.money, money_after) and player.owned_items == items_after and player.level < 30, "Restart never replenishes money, items or level")
	main.inventory_ui.open()
	await settle()
	check(not main.category_food_button.visible and not main.category_clothing_button.visible, "Disabled inventory categories are hidden")
	if DisplayServer.get_name() != "headless":
		await RenderingServer.frame_post_draw
		root.get_texture().get_image().save_png(test_directory.path_join("inventory.png"))
	main.inventory_ui.close()
	main.shop_ui.open()
	await settle()
	check(not main.shop_consumable_category_button.visible and not main.shop_clothing_category_button.visible, "Disabled shop categories are hidden")
	for button in [main.shop_bait_category_button, main.shop_tackle_category_button, main.shop_reel_category_button, main.shop_lure_category_button, main.shop_line_category_button, main.shop_leader_category_button, main.shop_hook_category_button, main.shop_float_category_button]:
		check(Rect2(Vector2.ZERO, main.shop_panel.size).encloses(button.get_rect()), "Remaining shop tabs stay inside the panel")
	if DisplayServer.get_name() != "headless":
		await RenderingServer.frame_post_draw
		root.get_texture().get_image().save_png(test_directory.path_join("shop.png"))
	main.shop_ui.close()
	main.profile_ui._open_avatar_picker()
	await settle()
	check(main.profile_ui.avatar_picker_grid.get_child_count() == 12, "All avatar choices are preserved")
	for button in main.profile_ui.avatar_picker_grid.get_children():
		var image: TextureRect = button.get_node("AvatarPickerImage")
		check(image.texture.get_width() <= 256 and image.texture.get_height() <= 256, "Avatar picker uses prepared thumbnails")
	check(not ResourceLoader.has_cached("res://assets/ui/avatars/big/ava1_big.png"), "Small avatar views never load full-size portraits")
	if DisplayServer.get_name() != "headless":
		await RenderingServer.frame_post_draw
		root.get_texture().get_image().save_png(test_directory.path_join("avatar-picker.png"))
	main.profile_ui._close_avatar_picker()
	main.queue_free()
	await settle()
	fishing._tackle_stats = player.get_tackle_stats()
	fishing._current_catch = sample_fish()
	fishing.is_reeling = true
	fishing._finish_reeling_success()
	var xp_before_release: int = player.current_xp
	check(saver.load_game(true) and saver.resolve_catch_reward("release"), "Restarted pending catch can be released")
	check(saver.load_game(true) and inventory.inventory.is_empty() and player.total_fish_caught == 1 and player.current_xp == xp_before_release, "Released catch keeps XP and consistent statistics after restart")
	report.append("PASS: first catch/sale/purchase/restart, pending keep/release, inventory/shop/avatar thumbnails")
