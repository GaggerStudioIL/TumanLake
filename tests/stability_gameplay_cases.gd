extends RefCounted

const WRITE_FAILURES := ["directory", "temporary_open", "temporary_write", "temporary_validate", "backup_copy", "backup_validate", "backup_replace", "primary_replace"]
const Weather := preload("res://scripts/ui/helpers/WeatherUIHelper.gd")
var t
var main
var first_fish: Dictionary

func run(suite) -> void:
	t = suite
	_test_fishing_states()
	_test_progression_and_catalogs()
	await _test_economy()
	await _test_ui_and_environment()

func _test_fishing_states() -> void:
	t.fixture("stability_fishing", t.baseline)
	t.fishing.cancel_current_fishing()
	t.fishing.start_fishing("old_oak_pier")
	t.check(t.fishing.is_fishing and t.fishing.fishing_state == t.fishing.FishingState.WAITING_FOR_BITE, "Real float cast enters the active waiting state")
	t.fishing.try_hook()
	t.check(not t.fishing.is_reeling and t.player.current_xp == 0, "Early hook cannot create a catch or XP")
	t.check(t.fishing.cancel_current_fishing() and not t.fishing.is_fishing, "Waiting/early-hook fishing can be stopped")
	for state in [t.fishing.FishingState.CASTING, t.fishing.FishingState.BITE_WINDOW, t.fishing.FishingState.HOOKED, t.fishing.FishingState.REELING]:
		t.fishing.is_fishing = true
		t.fishing.is_reeling = state == t.fishing.FishingState.REELING
		t.fishing.fishing_state = state
		t.fishing._current_catch = t.sample_fish()
		t.check(t.fishing.cancel_current_fishing(), "Stop fishing state %d" % state)
		t.fishing._process(5.0)
		t.check(not t.fishing.is_fishing and not t.fishing.is_reeling and t.fishing._current_catch.is_empty() and t.saver.pending_catch_reward.is_empty(), "Stopped state has no stale catch or active fight")
	for outcome in ["escape", "line_break"]:
		t.fixture("stability_failure_" + outcome, t.baseline)
		t.fishing._tackle_stats = t.player.get_tackle_stats()
		t.fishing._start_reeling(t.sample_fish())
		t.fishing._finish_reeling_failed("Controlled failure", outcome)
		t.check(not t.fishing.is_fishing and not t.fishing.is_reeling and t.fishing.fishing_state == t.fishing.FishingState.FAILED, "Escape/break ends the real fight")
		t.check(t.inventory.inventory.is_empty() and t.player.current_xp == 0, "Failed fight grants no fish or XP")
		t.fishing.cancel_current_fishing()
	for slot in ["line", "hook"]:
		t.fixture("stability_lost_" + slot, t.baseline)
		var item_id: String = str(t.player.current_tackle[slot].id)
		var wear := {"line_broken": slot == "line", "hook_lost": slot == "hook"}
		t.player.apply_tackle_wear(wear)
		t.check(t.player._get_owned_item_quantity(item_id) == 0 and t.player.current_tackle[slot].is_empty(), "Broken line/lost hook is removed from ownership and equipment")
		t.check(t.saver.save_game() and t.saver.load_game(true) and t.player._get_owned_item_quantity(item_id) == 0, "Lost terminal tackle does not return after reload")
	t.fixture("stability_spinning", t.baseline)
	t.player.set_progression(8, 0)
	t.player.claim_level_reward(8)
	for item_id in t.player.STARTER_REEL_TACKLE_ITEM_IDS:
		t.check(t.player.equip_item(item_id), "Equip unlocked starter spinning component")
	t.check(t.player.get_current_tackle_type() == "spinning", "Starter gear forms spinning tackle")
	t.fishing.start_fishing("old_oak_pier")
	t.check(t.fishing.is_fishing and t.fishing._fight_mode == "reel", "Real spinning cast starts a retrieve")
	t.fishing._lure_retrieve_progress = 1.0
	t.fishing._finish_lure_retrieve_no_bite()
	t.check(not t.fishing.is_fishing and t.fishing.fishing_state == t.fishing.FishingState.IDLE and t.inventory.inventory.is_empty(), "Empty spinning retrieve returns idle without a catch")
	t.check(t.player.equip_item("simple_pole_rod_4m"), "Can switch back to float tackle after empty retrieve")
	for mode in ["float", "spinning"]:
		_test_controlled_fight(mode)
	t.report.append("PASS: real float/spinning casts, early hook, stop states, escape/break, lost terminal gear and empty retrieve")

func _test_controlled_fight(mode: String) -> void:
	t.fixture("stability_full_fight_" + mode, t.baseline)
	seed(8008)
	if mode == "spinning":
		t.player.set_progression(8, 0)
		t.player.claim_level_reward(8)
		for item_id in t.player.STARTER_REEL_TACKLE_ITEM_IDS:
			t.player.equip_item(item_id)
	t.fishing.start_fishing("old_oak_pier")
	t.fishing._start_reeling(t.sample_fish())
	var start := Time.get_ticks_usec()
	var steps := 0
	while t.fishing.is_reeling and steps < 10000:
		var state: Dictionary = t.fishing._get_reeling_state()
		var target: float = (float(state.green_min) + float(state.green_max)) * 0.5
		t.fishing.set_reel_input(float(state.tension) < target)
		t.fishing._process(1.0 / 60.0)
		steps += 1
	var milliseconds := float(Time.get_ticks_usec() - start) / 1000.0
	t.check(not t.saver.pending_catch_reward.is_empty(), "Controlled %s fight completes naturally through per-frame simulation (steps=%d, outcome=%s)" % [mode, steps, t.fishing._last_fail_kind])
	if not t.saver.pending_catch_reward.is_empty():
		var xp: int = t.player.current_xp
		t.check(t.saver.resolve_catch_reward("keep") and t.player.total_fish_caught == 1, "Full fight commits exactly one catch")
		t.check(t.saver.load_game(true) and t.player.current_xp == xp and t.inventory.inventory.size() == 1, "Full fight/save/restart retains one fish and one XP award")
	t.report.append("PROFILE: %s fight, %d logical 60 Hz updates, %.3f ms total CPU simulation (not rendered FPS)" % [mode, steps, milliseconds])
	t.fishing.cancel_current_fishing()

func _test_progression_and_catalogs() -> void:
	t.fixture("stability_progression", t.baseline)
	var spots: Array = t.root.get_node("SpotDatabase").get_spots_for_waterbody("agamin_lake")
	var active_spots: Array = []
	for spot in spots:
		if not bool(spot.get("legacy", false)):
			active_spots.append(spot)
	t.check(active_spots.size() == 11, "Agamim has exactly the existing 11 active fishing spots")
	for level in range(1, 16):
		t.player.set_progression(level, 0)
		t.player.sync_progression_unlocks()
		for spot in active_spots:
			var required: int = t.root.get_node("ProgressionDatabase").get_spot_unlock_level(str(spot.id))
			t.check(t.player.can_use_spot(str(spot.id)) == (level >= required), "Spot access matches its existing level gate")
	for spot in active_spots:
		t.check(t.player.can_use_spot(str(spot.id)), "All 11 Agamim spots are accessible at beta's final level")
	var all_items: Array = t.player.get_tackle_catalog_items("all")
	for category in ["rod", "reel", "line", "leader", "hook", "float", "lure", "bait"]:
		var expected: Dictionary = {}
		for item in all_items:
			if str(item.get("type", item.get("category", "misc"))) == category:
				expected[str(item.id)] = item
		var actual: Dictionary = {}
		var previous_price := -1.0
		for item in t.player.get_tackle_catalog_items(category):
			actual[str(item.id)] = item
			t.check(float(item.price) >= previous_price, "Filtered catalogue preserves ascending price order")
			previous_price = float(item.price)
		t.check(actual == expected, "Filtered catalogue preserves every normalized item and price: " + category)
	t.report.append("PASS: all 11 spot level gates, progression through beta level 15 and unchanged filtered catalogues")

func _prepare_economy(operation: String, failure: String) -> Dictionary:
	var data: Dictionary = t.baseline.duplicate(true)
	data["money"] = 10000.0
	data["level"] = 6
	t.fixture("economy_%s_%s" % [operation, failure], data)
	first_fish = t.sample_fish()
	first_fish["catch_instance_id"] = "stability_first"
	t.inventory.add_fish(first_fish)
	var twin := first_fish.duplicate(true)
	twin["catch_instance_id"] = "stability_twin"
	t.inventory.add_fish(twin)
	var contracts = t.root.get_node("ContractManager")
	var day: int = t.root.get_node("TimeManager").day_index
	contracts.active_contracts = [{"id": "stability_contract", "type": "count", "difficulty": "easy",
		"supplier_id": "local_market", "fish_id": "roach", "fish_name": "Плотва", "required_status": "undersized",
		"target_count": 1, "target_weight_kg": 0.0, "progress_count": 0, "progress_weight_kg": 0.0,
		"reward_money": 50, "reward_reputation": 3, "created_day_index": day, "expires_day_index": day + 2}]
	contracts.completed_contracts = []
	contracts.refresh_contracts(false)
	if operation == "repair":
		t.player._set_owned_item_durability(str(t.player.current_tackle.rod.id), 0.55)
	t.check(t.saver.save_game(), "Commit pre-operation isolated fixture")
	return t.saver.capture_economy_transaction()

func _perform(operation: String) -> bool:
	var sales = t.root.get_node("SalesService")
	match operation:
		"purchase":
			var money: float = t.player.money
			main._on_shop_buy_pressed("worm")
			return t.player.money < money
		"repair":
			return bool(t.root.get_node("RepairService").repair_item(str(t.player.current_tackle.rod.id)).get("success", false))
		"single_sale":
			return bool(sales.sell_fish_to_buyer_result(first_fish, "local_market").get("success", false))
		"batch_sale":
			return bool(sales.sell_fish_batch_to_buyer_result(t.inventory.inventory.duplicate(true), "local_market").get("success", false))
		"sell_all":
			return sales.sell_all_fish_best_offer() > 0
	return false

func _test_economy() -> void:
	t.fixture("stability_economy_ui", t.baseline)
	main = load("res://scenes/main/Main.tscn").instantiate()
	t.root.add_child(main)
	await t.settle()
	for operation in ["purchase", "repair", "single_sale", "batch_sale", "sell_all"]:
		for failure in WRITE_FAILURES:
			var before := _prepare_economy(operation, failure)
			var disk_before := FileAccess.get_file_as_string(t.saver.save_path)
			t.saver._test_save_failure_stage = failure
			t.check(not _perform(operation), "Economic operation reports failed write: %s/%s" % [operation, failure])
			t.check(t.saver.capture_economy_transaction() == before, "Failed operation restores money, items, equipment, fish, contracts and reputation")
			t.check(FileAccess.get_file_as_string(t.saver.save_path) == disk_before, "Economic failure preserves the prior durable snapshot")
			t.saver._test_save_failure_stage = ""
			t.check(_perform(operation), "Economic operation retries successfully: " + operation)
			var committed: Dictionary = t.saver.capture_economy_transaction()
			if operation == "single_sale":
				t.check(not _perform(operation) and t.saver.capture_economy_transaction() == committed, "Repeated sale of same instance cannot sell its identical twin")
			if operation == "repair":
				t.check(not _perform(operation) and t.player.money == float(committed.money), "Repeated repair cannot charge twice")
			if operation == "purchase":
				t.check(t.player._get_owned_item_quantity("worm") == 40, "One successful retry buys exactly one existing 10-worm shop pack")
			if operation.ends_with("sale") or operation == "sell_all":
				var receipts: Array = t.root.get_node("ContractManager").completed_contracts.filter(func(c): return str(c.id) == "stability_contract")
				t.check(receipts.size() == 1, "Contract completion/reputation reward is committed once with its sale")
			t.check(t.saver.load_game(true), "Reload after economic operation")
			t.check(t.player.money == float(committed.money) and t.inventory.inventory.size() == committed.inventory.size(), "Economic money and fish persist without loss or duplication")
			t.check(t.saver.load_game(true) and t.player.money == float(committed.money), "Second reload never repeats economic rewards")
	main.queue_free()
	await t.settle()
	t.report.append("PASS: purchase, repair, single/batch/all sales and contract/reputation rewards at 8 write failures, rollback/retry/reload and exact-instance idempotency")

func _test_ui_and_environment() -> void:
	t.fixture("stability_environment", t.baseline)
	main = load("res://scenes/main/Main.tscn").instantiate()
	t.root.add_child(main)
	await t.settle()
	main.shop_ui.open()
	await t.settle()
	var card: Node = main.shop_items_container.get_child(0)
	main.shop_ui.close()
	main.shop_ui.open()
	t.check(main.shop_items_container.get_child(0) == card, "Reopening unchanged shop reuses existing cards")
	t.player.money = 10000.0
	main.shop_ui.refresh()
	t.check(main.shop_items_container.get_child(0) != card, "Shop affordability change invalidates cards")
	main.shop_ui.close()
	var radial = main.depth_radial_control
	radial.set_depth_range(0.5, 4.0)
	radial.set_depth_value(100.0, true)
	var depth_range: Dictionary = t.player.get_current_spot_depth_range()
	t.check(radial.depth_value <= minf(4.0, float(depth_range.max)) + 0.00001 and is_equal_approx(radial.depth_value, t.player.fishing_depth), "Radial depth respects spot/player limits")
	radial.cancel_press()
	t.check(not radial.is_adjusting_depth(), "Radial cancellation releases its input state")
	var clock = t.root.get_node("TimeManager")
	var day: int = clock.day_index
	clock.advance_time(1440.0)
	t.check(clock.day_index == day + 1 and is_finite(clock.day_progress), "Day rollover advances exactly one day")
	for minutes in [0.0, 360.0, 720.0, 1080.0, 1439.0]:
		clock.set_time(minutes, day + 1)
		var weather: Dictionary = Weather.get_current_weather_state(clock)
		t.check(is_finite(float(weather.temperature)) and not str(weather.weather_type).is_empty(), "Weather and temperature remain valid across day periods")
		main.day_night_controller.update_sun_position(minutes)
		main.day_night_controller.update_moon_position(minutes)
		for moon in [false, true]:
			var position: Vector2 = main.day_night_controller.get_celestial_position(minutes / 1440.0, 100.0, moon)
			t.check(position.is_finite(), "Sun/moon path remains finite")
	var radio = t.root.get_node("RadioManager")
	var children: int = radio.get_child_count()
	for attempt in 20:
		radio._ensure_players()
		radio._ensure_timers()
		radio._connect_time_manager()
	t.check(radio.get_child_count() == children, "Repeated radio setup never duplicates players or timers")
	var pool: Array = radio.choose_music_pool_by_time_and_weather()
	t.check(not pool.is_empty(), "Radio finds its current music pool")
	for path in pool:
		t.check(ResourceLoader.exists(str(path)), "Radio music resource exists: " + str(path))
	radio.start_radio()
	t.check(radio.music_player.stream != null and radio.music_player.playing, "Radio starts a valid stream on desktop")
	var playing: AudioStream = radio.music_player.stream
	var last_path := ""
	for directory in radio.RADIO_AUDIO_FILES_BY_DIR:
		if not str(directory).contains("/music/"):
			continue
		for filename in radio.RADIO_AUDIO_FILES_BY_DIR[directory]:
			last_path = str(directory).path_join(str(filename))
			t.check(radio._get_audio_stream(last_path) != null, "Radio can load every existing music stream")
	t.check(radio._audio_stream_cache.size() <= radio.MAX_CACHED_AUDIO_STREAMS, "Radio retains a bounded number of completed streams")
	t.check(radio.music_player.stream == playing and radio.music_player.playing, "Evicting a reuse entry does not interrupt active playback")
	t.check(radio._get_audio_stream(last_path) == radio._get_audio_stream(last_path), "Recent radio stream is reused without reloading")
	radio.stop_radio()
	main.queue_free()
	await t.settle()
	t.report.append("PASS: shop card reuse/invalidation, radial clamp/cancellation, day rollover, weather, sun/moon and radio resource/player lifecycle")
