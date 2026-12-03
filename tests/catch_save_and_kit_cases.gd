extends RefCounted

const FAILURES := ["directory", "temporary_open", "temporary_write", "temporary_validate", "backup_copy", "backup_validate", "backup_replace", "primary_replace"]
var t

func run(suite) -> void:
	t = suite
	_test_kit_migration()
	_test_initial_write_failures()
	_test_decision_write_failures()
	_test_real_replace_failure()
	await _test_ui_retry()

func _kit_count() -> int:
	var count := 0
	for item_id in t.player.STARTER_REEL_TACKLE_ITEM_IDS:
		count += t.player._get_owned_item_quantity(item_id)
	return count

func _old_kit_data(level: int) -> Dictionary:
	var data: Dictionary = t.baseline.duplicate(true)
	data["level"] = level
	data["claimed_level_rewards"] = {}
	data.erase("starter_spinning_kit_granted")
	data.erase("starter_spinning_kit_migration_version")
	return data

func _test_kit_migration() -> void:
	for erroneous_flag in [false, true]:
		for level in [3, 8]:
			var data := _old_kit_data(level)
			if erroneous_flag:
				data["starter_spinning_kit_granted"] = true
			t.fixture("kit_%d_%s" % [level, erroneous_flag], data)
			t.check(not t.player.starter_spinning_kit_granted and _kit_count() == 0, "Pre-unlock/unclaimed profile is not treated as supplied")
			t.check(t.saver.load_game(true) and not t.player.starter_spinning_kit_granted, "Corrected marker survives reload")
			if level < 8:
				t.player.set_progression(7, t.player.get_xp_to_next_level(7) - 1)
				t.player.add_xp(1)
			t.player.sync_progression_unlocks()
			t.check(_kit_count() == 0, "Level 8 waits for its reward")
			t.check(t.player.claim_level_reward(8).get("success", false), "First legitimate level 8 reward")
			t.check(t.player.starter_spinning_kit_granted and _kit_count() == 3, "First spinning kit is granted exactly once")
			var owned: Array = t.player.owned_items.duplicate(true)
			t.player.sync_progression_unlocks()
			t.player.claim_level_reward(8)
			t.check(t.player.owned_items == owned, "Repeated reward/sync does not duplicate gear")
			t.check(t.saver.save_game() and t.saver.load_game(true) and t.player.owned_items == owned, "Repeated kit migration/reload is idempotent")
	# A real receipt remains authoritative even if the items have been spent.
	for condition in ["absent", "worn", "broken"]:
		var received := _old_kit_data(8)
		received["claimed_level_rewards"] = {"8": true}
		if condition != "absent":
			for item_id in t.player.STARTER_REEL_TACKLE_ITEM_IDS:
				var item: Dictionary = t.player._make_owned_catalog_item(item_id, 1)
				item["stats"]["durability"] = 0.45 if condition == "worn" else 0.0
				if condition == "broken":
					item["quantity"] = 0
				received["owned_items"].append(item)
		t.fixture("kit_received_" + condition, received)
		var owned: Array = t.player.owned_items.duplicate(true)
		t.player.sync_progression_unlocks()
		t.player.claim_level_reward(8)
		t.check(t.saver.load_game(true) and t.player.owned_items == owned, "Previously supplied gear is never replenished or repaired")
		t.check(t.player.starter_spinning_kit_granted and _kit_count() == (3 if condition == "worn" else 0), "Receipt survives absent, worn or broken items")
	var legacy_high := _old_kit_data(12)
	t.fixture("kit_legacy_high", legacy_high)
	t.check(t.player.starter_spinning_kit_granted and _kit_count() == 0, "Historical above-level-8 supply does not replenish sold gear")
	legacy_high["starter_spinning_kit_granted"] = true
	t.fixture("kit_ambiguous_f8_high", legacy_high)
	t.check(t.player.starter_spinning_kit_granted and _kit_count() == 0, "Ambiguous high-level f8 marker is preserved without replenishment")
	var no_ledger := _old_kit_data(8)
	no_ledger.erase("claimed_level_rewards")
	t.fixture("kit_legacy_missing_ledger", no_ledger)
	t.check(t.player.starter_spinning_kit_granted and _kit_count() == 0, "Legacy profiles without a ledger retain historical claimed-through-level policy")
	t.fixture("kit_new_player", t.baseline)
	for next_level in range(2, 9):
		var xp_result: Dictionary = t.player.add_xp(t.player.xp_to_next_level - t.player.current_xp)
		t.player.claim_level_rewards_for_xp_result(xp_result)
		t.check(t.player.level == next_level, "New player advances normally to level %d" % next_level)
	t.check(t.player.level == 8 and _kit_count() == 3, "New player reaches spinning through ordinary XP and reward")
	t.check(t.saver.save_game() and t.saver.load_game(true) and _kit_count() == 3, "New player's kit remains single after reload")
	# Crossing multiple levels may supply the kit before the reward UI is shown.
	t.fixture("kit_level_jump", t.baseline)
	t.player.set_progression(9, 0)
	t.player.sync_progression_unlocks()
	t.check(_kit_count() == 3, "Existing level-jump condition still supplies the kit")
	t.player.owned_items = t.player.get_default_owned_items()
	t.player.claim_level_reward(8)
	t.check(_kit_count() == 0, "Deferred reward cannot replenish an already supplied kit")
	t.report.append("PASS: legacy/new spinning kit, erroneous f8 marker repair, reward receipts, spent/worn gear, repeated sync/load")

func _land(catch_data: Dictionary = {}) -> Dictionary:
	t.fishing._tackle_stats = t.player.get_tackle_stats()
	t.fishing._current_catch = t.sample_fish() if catch_data.is_empty() else catch_data.duplicate(true)
	t.fishing.is_reeling = true
	t.fishing._finish_reeling_success()
	return t.saver.pending_catch_reward.duplicate(true)

func _test_initial_write_failures() -> void:
	for failure in FAILURES:
		t.fixture("initial_" + failure, t.baseline)
		var disk_before := FileAccess.get_file_as_string(t.saver.save_path)
		t.saver._test_save_failure_stage = failure
		var pending := _land()
		var xp: int = t.player.current_xp
		t.check(not pending.is_empty() and not t.saver.pending_catch_saved, "Initial write failure keeps the catch available for retry: " + failure)
		t.check(t.inventory.inventory.size() == 1 and xp > 0, "Initial failed write awards one in-memory fish and XP")
		t.check(not t.saver.stage_catch_reward(pending) and t.inventory.inventory.size() == 1 and t.player.current_xp == xp, "Restaging the same catch only retries persistence")
		t.check(FileAccess.get_file_as_string(t.saver.save_path) == disk_before, "Initial failed write never replaces the working primary")
		_land()
		t.fishing.start_fishing("old_oak_pier")
		t.check(t.inventory.inventory.size() == 1 and t.player.current_xp == xp and t.saver.pending_catch_reward == pending, "Next catch/cast cannot overwrite pending result or duplicate XP")
		var another := pending.duplicate(true)
		another["catch_instance_id"] = "another_instance"
		t.check(not t.saver.stage_catch_reward(another) and t.saver.pending_catch_reward == pending, "Stage rejects replacement by another catch")
		t.check(not t.saver.resolve_catch_reward("keep") and t.player.total_fish_caught == 0, "Failed initial retry never applies confirmation")
		t.saver._test_save_failure_stage = ""
		t.check(t.saver.resolve_catch_reward("keep"), "Initial error -> retry -> durable confirmation")
		t.check(t.player.current_xp == xp and t.player.total_fish_caught == 1 and t.inventory.inventory.size() == 1, "Successful retry applies each effect once")
		t.check(not t.saver.resolve_catch_reward("keep"), "Duplicate confirmation is rejected")
		t.check(t.saver.load_game(true) and t.player.current_xp == xp and t.player.total_fish_caught == 1, "Retry result persists")
		# Separate branch: process exits before a failed initial write is retried.
		t.fixture("initial_reload_" + failure, t.baseline)
		t.saver._test_save_failure_stage = failure
		_land()
		t.check(t.saver.load_game(true) and t.player.current_xp == 0 and t.inventory.inventory.is_empty() and t.saver.pending_catch_reward.is_empty(), "Restart restores the prior intact snapshot after initial failure")
		t.saver._test_save_failure_stage = ""
	t.report.append("PASS: initial catch save failures at all 8 write boundaries, safe retry/reload and blocked next catch")

func _test_decision_write_failures() -> void:
	for choice in ["keep", "release"]:
		for failure in FAILURES:
			t.fixture("decision_%s_%s" % [choice, failure], t.baseline)
			# Same species/weight/price; only catch_instance_id distinguishes it.
			var other: Dictionary = t.sample_fish()
			other["catch_instance_id"] = "existing_identical_fish"
			t.inventory.add_fish(other)
			var caught: Dictionary = t.sample_fish()
			if choice == "keep":
				caught["catch_rank"] = "rarity"
			var pending := _land(caught)
			var xp: int = t.player.current_xp
			var stats: Dictionary = t.player.get_catch_stats_save_data().duplicate(true)
			var fish: Array = t.inventory.inventory.duplicate(true)
			var disk_before := FileAccess.get_file_as_string(t.saver.save_path)
			t.saver._test_save_failure_stage = failure
			for attempt in 2:
				t.check(not t.saver.resolve_catch_reward(choice), "Decision reports write failure: %s/%s" % [choice, failure])
				t.check(t.player.get_catch_stats_save_data() == stats and t.inventory.inventory == fish and t.saver.pending_catch_reward == pending, "Failed decision rolls back counters, records, inventory and receipt exactly")
				t.check(t.player.current_xp == xp, "Failed decision never re-awards XP")
			t.check(FileAccess.get_file_as_string(t.saver.save_path) == disk_before, "Failed decision preserves working disk snapshot")
			t.check(t.saver.load_game(true) and t.saver.pending_catch_reward == JSON.parse_string(JSON.stringify(pending)) and t.player.total_fish_caught == 0 and t.inventory.inventory.size() == 2, "Reload after failed decision restores pending catch without partial statistics")
			t.saver._test_save_failure_stage = ""
			t.check(t.saver.resolve_catch_reward(choice), "Decision error -> retry -> success")
			t.check(not t.saver.resolve_catch_reward(choice), "Repeated confirmation cannot apply twice")
			t.check(t.player.current_xp == xp and t.player.total_fish_caught == (1 if choice == "keep" else 0), "Successful decision has exactly one intended effect")
			if choice == "keep":
				t.check(t.player.total_trophies_caught == 1 and t.player.total_rarity_caught == 1 and t.player.trophy_catches.size() == 1, "Trophy/rarity counters and nested records are applied once after retries")
			t.check(t.inventory.inventory.size() == (2 if choice == "keep" else 1), "Successful release removes exactly one instance")
			if choice == "release":
				t.check(t.inventory.inventory[0].catch_instance_id == "existing_identical_fish", "Release preserves the other identical fish")
			t.check(t.saver.load_game(true) and t.saver.pending_catch_reward.is_empty() and t.player.current_xp == xp, "Committed decision stays consistent after reload")
	t.report.append("PASS: keep/release rollback and retries at all 8 write boundaries, exact-instance removal and reload consistency")

func _test_real_replace_failure() -> void:
	t.fixture("actual_replace_failure", t.baseline)
	var pending := _land()
	var path: String = t.saver.save_path
	var safe_root := ProjectSettings.globalize_path("res://build/regression-saves/")
	if not ProjectSettings.globalize_path(path).begins_with(safe_root):
		t.check(false, "Refusing filesystem failure test outside isolated profiles")
		return
	t.check(DirAccess.copy_absolute(path, path + ".bak") == OK, "Prepare actual failure's intact backup")
	t.check(DirAccess.rename_absolute(path, path + ".held") == OK, "Preserve actual failure's original file")
	t.check(DirAccess.make_dir_recursive_absolute(path) == OK, "Use an isolated empty directory to block file replacement")
	t.saver._primary_valid = false
	t.check(not t.saver.resolve_catch_reward("keep") and t.saver.pending_catch_reward == pending and t.player.total_fish_caught == 0, "Actual OS primary-rename error rolls back the decision")
	t.check(t.saver.load_game(true) and t.saver.pending_catch_reward == JSON.parse_string(JSON.stringify(pending)), "Actual rename failure recovers the intact backup")
	# Preserve the empty obstruction too; no save or backup is deleted.
	t.check(DirAccess.rename_absolute(path, path + ".blocked-directory") == OK, "Remove the obstruction by moving only the isolated empty directory")
	t.check(t.saver.resolve_catch_reward("keep") and t.player.total_fish_caught == 1, "Actual filesystem error -> retry -> success")
	t.report.append("PASS: real file-to-directory primary replacement failure, backup recovery and successful retry")

func _test_ui_retry() -> void:
	for choice in ["keep", "release"]:
		var before_unlock := _old_kit_data(7)
		before_unlock["starter_spinning_kit_granted"] = true
		before_unlock["current_xp"] = t.player.get_xp_to_next_level(7) - 1
		t.fixture("ui_retry_" + choice, before_unlock)
		t.saver._test_save_failure_stage = "primary_replace"
		var pending := _land()
		var main = load("res://scenes/main/Main.tscn").instantiate()
		t.root.add_child(main)
		for attempt in 150:
			if main._catch_reward_buttons_ready:
				break
			await t.create_timer(0.02).timeout
		t.check(main._is_catch_reward_open() and main._catch_reward_buttons_ready, "Initial save error still opens a usable catch popup")
		t.check(t.player.level == 8 and _kit_count() == 3, "Catch reaching level 8 claims its first spinning reward despite initial save failure")
		main._on_catch_keep_button_pressed() if choice == "keep" else main._on_catch_release_button_pressed()
		t.check(main._is_catch_reward_open() and main._pending_reward_catch.get("catch_instance_id") == pending.catch_instance_id and main.result_label.text.contains("Не удалось"), "UI keeps the popup and a clear message after failed confirmation")
		t.saver._test_save_failure_stage = ""
		t.check(t.saver.retry_pending_catch_save(), "UI catch can be staged before testing decision write failure")
		t.saver._test_save_failure_stage = "primary_replace"
		var fish_before: Array = t.inventory.inventory.duplicate(true)
		var stats_before: Dictionary = t.player.get_catch_stats_save_data().duplicate(true)
		main._on_catch_keep_button_pressed() if choice == "keep" else main._on_catch_release_button_pressed()
		t.check(main._is_catch_reward_open() and not main._pending_reward_catch.is_empty() and main.result_label.text.contains("Не удалось записать решение"), "Failed decision write also leaves the existing popup available")
		t.check(t.inventory.inventory == fish_before and t.player.get_catch_stats_save_data() == stats_before, "Decision failure through the popup rolls back fish and statistics")
		t.saver._test_save_failure_stage = ""
		main._on_catch_keep_button_pressed() if choice == "keep" else main._on_catch_release_button_pressed()
		t.check(t.saver.pending_catch_reward.is_empty() and main._pending_reward_catch.is_empty(), "Existing confirmation button retries without redesign")
		var xp: int = t.player.current_xp
		var count: int = t.player.total_fish_caught
		var money: float = t.player.money
		main._on_catch_keep_button_pressed() if choice == "keep" else main._on_catch_release_button_pressed()
		t.check(t.player.current_xp == xp and t.player.total_fish_caught == count, "Repeated UI click has no effect")
		main.queue_free()
		await t.settle()
		t.check(t.saver.load_game(true) and _kit_count() == 3 and t.player.current_xp == xp and t.player.total_fish_caught == count and t.player.money == money, "Level reward, kit and catch remain single after UI retry and reload")
	t.report.append("PASS: initial error and keep/release retry through unchanged popup buttons, messages and duplicate clicks")
