extends Node

signal catch_save_failed(message: String)

const SAVE_PATH := "user://save_game.json"
const SAVE_VERSION := 2

var save_path := SAVE_PATH
var initialized := false
var saving_blocked := false
var last_load_error := ""
var last_save_error := ""
var recovered_from_backup := false
var pending_catch_reward: Dictionary = {}
var pending_catch_saved := false
var last_catch_error := ""
# Fault injection is honored only for editor-only, isolated regression profiles.
var _test_save_failure_stage := ""
var starter_tackle_granted := false
var _primary_valid := false
var _needs_save := false

var intro_enabled: bool = true
var _intro_setting_loaded_from_disk: bool = false

func _ready() -> void:
	# Isolated profiles are available only when running from the editor binary.
	if OS.has_feature("editor"):
		for argument in OS.get_cmdline_user_args():
			if argument.begins_with("--test-profile="):
				var profile := argument.trim_prefix("--test-profile=")
				if profile.is_valid_identifier():
					save_path = "res://build/regression-saves/%s/save_game.json" % profile
	load_game()

func save_game() -> bool:
	if not initialized or saving_blocked:
		last_save_error = last_load_error if saving_blocked else "Сохранение ещё не готово."
		return false

	var time_save_data := _get_time_save_data()
	var save_data := {
		"save_version": SAVE_VERSION,
		"money": PlayerData.money,
		"alpha_tester_bonus_claimed": PlayerData.alpha_tester_bonus_claimed,
		"level": PlayerData.level,
		"current_xp": PlayerData.current_xp,
		"xp": PlayerData.current_xp,
		"xp_to_next_level": PlayerData.xp_to_next_level,
		"health": PlayerData.health,
		"body_temperature": PlayerData.body_temperature,
		"hunger": PlayerData.hunger,
		"condition": PlayerData.get_condition_save_data() if PlayerData.has_method("get_condition_save_data") else {},
		"claimed_level_rewards": PlayerData.get_claimed_level_rewards_save_data() if PlayerData.has_method("get_claimed_level_rewards_save_data") else {},
		"skill_points": PlayerData.skill_points,
		"total_skill_points_earned": PlayerData.total_skill_points_earned,
		"learned_skills": PlayerData.get_skill_ranks_save_data() if PlayerData.has_method("get_skill_ranks_save_data") else PlayerData.learned_skills,
		"skill_availability_migration_done": PlayerData.skill_availability_migration_done,
		"starter_tackle_granted": starter_tackle_granted,
		"starter_spinning_kit_granted": PlayerData.starter_spinning_kit_granted,
		"starter_spinning_kit_migration_version": PlayerData.starter_spinning_kit_migration_version,
		"pending_catch_reward": pending_catch_reward.duplicate(true),
		"skill_tree_points": PlayerData.get_skill_tree_points_save_data() if PlayerData.has_method("get_skill_tree_points_save_data") else {},
		"player_name": PlayerData.player_name,
		"selected_avatar_id": PlayerData.get_selected_avatar_id() if PlayerData.has_method("get_selected_avatar_id") else str(PlayerData.selected_avatar_id),
		"total_fish_caught": PlayerData.total_fish_caught,
		"total_fish_weight": PlayerData.total_fish_weight,
		"daily_catch_day": PlayerData.daily_catch_day,
		"daily_fish_weight": PlayerData.daily_fish_weight,
		"best_daily_fish_weight": PlayerData.best_daily_fish_weight,
		"total_trophies_caught": PlayerData.total_trophies_caught,
		"total_rarity_caught": PlayerData.total_rarity_caught,
		"biggest_fish": PlayerData.biggest_fish,
		"biggest_fish_by_species": PlayerData.biggest_fish_by_species,
		"trophy_catches": PlayerData.trophy_catches,
		"personal_records": PlayerData.personal_records,
		"rescue_kit_claims_total": PlayerData.rescue_kit_claims_total,
		"rescue_kit_last_claim_day": PlayerData.rescue_kit_last_claim_day,
		"current_waterbody": PlayerData.current_waterbody,
		"unlocked_waterbodies": PlayerData.unlocked_waterbodies,
		"current_spot": PlayerData.current_spot,
		"unlocked_spots": PlayerData.unlocked_spots,
		"upgrades": PlayerData.upgrades,
		"fishing_depth": PlayerData.fishing_depth,
		"spinning_retrieve_speed": PlayerData.get_spinning_retrieve_speed() if PlayerData.has_method("get_spinning_retrieve_speed") else 25,
		"owned_items": PlayerData.owned_items,
		"current_tackle": PlayerData.current_tackle,
		"recent_tackle_items": PlayerData.get_recent_tackle_items_save_data(),
		"equipped_clothing": PlayerData.get_equipped_clothing_save_data() if PlayerData.has_method("get_equipped_clothing_save_data") else {},
		"starter_survival_kit_granted": PlayerData.starter_survival_kit_granted,
		"inventory": InventoryManager.inventory,
		"max_items": InventoryManager.max_items,
		"economy": _get_economy_save_data(),
		"audio": _get_audio_save_data(),
		"radio": _get_radio_save_data(),
		"gameplay": _get_gameplay_save_data(),
		"game_time": time_save_data,
		"total_game_minutes": float(time_save_data.get("total_game_minutes", 525.0)),
		"current_game_minutes": float(time_save_data.get("current_game_minutes", 525.0)),
		"day_index": int(time_save_data.get("day_index", 1)),
		"last_real_utc_unix_time": float(time_save_data.get("last_real_utc_unix_time", 0.0))
	}

	var temporary_path := save_path + ".tmp"
	var directory_error := DirAccess.make_dir_recursive_absolute(save_path.get_base_dir())
	if directory_error != OK or _test_write_fails("directory"):
		return _save_failed("Не удалось создать папку сохранения.")
	var file: FileAccess = null if _test_write_fails("temporary_open") else FileAccess.open(temporary_path, FileAccess.WRITE)
	if file == null:
		return _save_failed("Не удалось открыть временное сохранение.")

	file.store_string(JSON.stringify(save_data))
	file.flush()
	var write_error := file.get_error()
	file.close()
	if write_error != OK or _test_write_fails("temporary_write") or _test_write_fails("temporary_validate") or not bool(_read_valid_save(temporary_path).get("ok", false)):
		return _save_failed("Не удалось проверить новое сохранение; прежний прогресс сохранён.")
	# Never rotate a corrupt primary over a known-good backup after recovery.
	if _primary_valid and FileAccess.file_exists(save_path):
		var backup_temporary_path := save_path + ".bak.tmp"
		if _test_write_fails("backup_copy") or DirAccess.copy_absolute(save_path, backup_temporary_path) != OK:
			return _save_failed("Не удалось сохранить резервную копию.")
		if _test_write_fails("backup_validate") or not bool(_read_valid_save(backup_temporary_path).get("ok", false)):
			return _save_failed("Резервная копия не прошла проверку.")
		if _test_write_fails("backup_replace") or DirAccess.rename_absolute(backup_temporary_path, save_path + ".bak") != OK:
			return _save_failed("Не удалось обновить резервную копию.")
	if _test_write_fails("primary_replace") or DirAccess.rename_absolute(temporary_path, save_path) != OK:
		return _save_failed("Не удалось заменить сохранение; рабочая копия сохранена.")
	_primary_valid = true
	last_save_error = ""
	pending_catch_saved = not pending_catch_reward.is_empty()
	last_catch_error = ""
	return true

func _test_write_fails(stage: String) -> bool:
	return OS.has_feature("editor") and save_path.begins_with("res://build/regression-saves/") and _test_save_failure_stage == stage

func _save_failed(message: String) -> bool:
	last_save_error = message
	push_error(message)
	return false

func capture_economy_transaction() -> Dictionary:
	return {
		"money": PlayerData.money,
		"owned_items": PlayerData.owned_items.duplicate(true),
		"current_tackle": PlayerData.current_tackle.duplicate(true),
		"inventory": InventoryManager.inventory.duplicate(true),
		"economy": _get_economy_save_data().duplicate(true)
	}

func commit_economy_transaction(before: Dictionary) -> bool:
	if save_game():
		return true
	# Restore exact in-memory values, without load-time grants or repairs.
	PlayerData.money = float(before.money)
	PlayerData.owned_items = before.owned_items
	PlayerData.current_tackle = before.current_tackle
	InventoryManager.inventory = before.inventory
	_load_economy_save_data(before.economy)
	return false

func stage_catch_reward(catch_data: Dictionary) -> bool:
	if not pending_catch_reward.is_empty():
		if str(pending_catch_reward.get("catch_instance_id", "")) != str(catch_data.get("catch_instance_id", "")):
			return report_catch_save_error("Сначала сохраните и подтвердите предыдущий улов.")
		return retry_pending_catch_save()
	pending_catch_reward = catch_data.duplicate(true)
	pending_catch_saved = false
	return retry_pending_catch_save()

func report_catch_save_error(message: String) -> bool:
	last_catch_error = message
	catch_save_failed.emit(message)
	return false

func retry_pending_catch_save() -> bool:
	if pending_catch_reward.is_empty():
		return report_catch_save_error("Улов уже подтверждён.")
	if save_game():
		return true
	return report_catch_save_error("Не удалось сохранить улов. Нажмите «Оставить» или «Отпустить», чтобы повторить запись. " + last_save_error)

func resolve_catch_reward(choice: String) -> bool:
	if pending_catch_reward.is_empty() or not choice in ["keep", "release"]:
		return false
	if not pending_catch_saved and not retry_pending_catch_save():
		return false
	var pending_before := pending_catch_reward.duplicate(true)
	var catch_data := pending_before.duplicate(true)
	# register_catch_stats mutates its argument and nested record collections.
	# Keep the original receipt and a deep snapshot until the rename commits.
	var stats_before: Dictionary = PlayerData.get_catch_stats_save_data().duplicate(true)
	var inventory_before: Array = InventoryManager.inventory.duplicate(true)
	if choice == "keep":
		PlayerData.register_catch_stats(catch_data)
	else:
		if not InventoryManager.remove_fish(catch_data):
			return report_catch_save_error("Не удалось найти этот экземпляр рыбы. Улов не подтверждён.")
	# XP was awarded at landing. Confirmation must never award it again.
	pending_catch_reward.clear()
	if save_game():
		return true
	PlayerData.set_catch_stats_from_save(stats_before)
	InventoryManager.inventory = inventory_before
	pending_catch_reward = pending_before
	pending_catch_saved = true
	return report_catch_save_error("Не удалось записать решение. Улов не изменён; повторите «Оставить» или «Отпустить». " + last_save_error)

func load_game(force_reload := false) -> bool:
	if initialized and not force_reload:
		return not saving_blocked
	initialized = false
	saving_blocked = false
	last_load_error = ""
	recovered_from_backup = false
	_primary_valid = false
	_needs_save = false
	pending_catch_saved = false
	last_catch_error = ""
	var found_file := false
	var loaded: Dictionary = {}
	for candidate in [save_path, save_path + ".bak", save_path + ".tmp"]:
		if not FileAccess.file_exists(candidate):
			continue
		found_file = true
		var result := _read_valid_save(candidate)
		if bool(result.get("unsupported_version", false)):
			saving_blocked = true
			last_load_error = "Сохранение создано более новой версией игры. Автосохранение отключено; файлы не изменены."
			initialized = true
			return false
		if bool(result.get("ok", false)):
			loaded = result.get("data", {})
			_primary_valid = candidate == save_path
			recovered_from_backup = candidate != save_path
			break
	if loaded.is_empty() and found_file:
		saving_blocked = true
		last_load_error = "Сохранение и резервная копия повреждены или недоступны. Автосохранение отключено, прежние файлы не изменены."
		initialized = true
		push_error(last_load_error)
		return false
	if loaded.is_empty():
		var time_manager := _get_time_manager()
		if time_manager != null and time_manager.has_method("initialize_new_game_time"):
			time_manager.call("initialize_new_game_time", false)
		if PlayerData.has_method("initialize_new_player_survival_state"):
			PlayerData.call("initialize_new_player_survival_state")
		if PlayerData.has_method("sync_progression_unlocks"):
			PlayerData.call("sync_progression_unlocks")
		if BuildConfig.ENABLE_TEST_UNLOCK_PROFILE:
			_apply_test_unlock_profile()
		starter_tackle_granted = true
		PlayerData.skill_availability_migration_done = true
		initialized = true
		save_game()
		return true
	_apply_loaded_save(loaded)
	initialized = true
	if _needs_save or recovered_from_backup:
		save_game()
	return true

func _read_valid_save(path: String) -> Dictionary:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return {"ok": false}
	var json := JSON.new()
	var error := json.parse(file.get_as_text())
	file.close()
	if error != OK or not (json.data is Dictionary):
		return {"ok": false}
	var data: Dictionary = json.data
	if not data.has("money") or not data.has("level"):
		return {"ok": false}
	for key in ["save_version", "starter_spinning_kit_migration_version", "money", "level", "current_xp", "xp", "xp_to_next_level", "skill_points", "total_skill_points_earned", "health", "hunger", "body_temperature", "total_fish_caught", "total_fish_weight", "total_trophies_caught", "total_rarity_caught", "rescue_kit_claims_total", "rescue_kit_last_claim_day", "fishing_depth", "spinning_retrieve_speed", "max_items", "total_game_minutes", "current_game_minutes", "day_index", "last_real_utc_unix_time"]:
		if data.has(key) and (not (data[key] is int or data[key] is float) or not is_finite(float(data[key]))):
			return {"ok": false}
	if int(data.get("save_version", 0)) > SAVE_VERSION:
		return {"ok": false, "unsupported_version": true}
	if int(data.level) < 1:
		return {"ok": false}
	for key in ["owned_items", "inventory", "upgrades", "unlocked_spots", "unlocked_waterbodies", "trophy_catches"]:
		if data.has(key) and not (data[key] is Array):
			return {"ok": false}
	for key in ["current_tackle", "condition", "economy", "gameplay", "pending_catch_reward", "personal_records", "biggest_fish_by_species", "audio", "radio", "claimed_level_rewards", "recent_tackle_items", "equipped_clothing", "game_time", "skill_tree_points"]:
		if data.has(key) and not (data[key] is Dictionary):
			return {"ok": false}
	for key in ["inventory", "owned_items"]:
		for item in data.get(key, []):
			if not (item is Dictionary):
				return {"ok": false}
			if not _valid_numeric_fields(item, ["weight", "price", "quantity", "durability"]):
				return {"ok": false}
			if item.has("stats") and (not (item.stats is Dictionary) or not _valid_numeric_fields(item.stats, ["durability", "wear_rate", "required_level"])):
				return {"ok": false}
	if not _valid_numeric_fields(data.get("condition", {}), ["health", "hunger", "body_temperature"]):
		return {"ok": false}
	if not _valid_numeric_fields(data.get("game_time", {}), ["total_game_minutes", "current_game_minutes", "day_index", "last_real_utc_unix_time"]):
		return {"ok": false}
	for component in data.get("current_tackle", {}).values():
		if not (component is Dictionary) or not _valid_numeric_fields(component, ["quantity", "durability", "price"]):
			return {"ok": false}
	var pending: Dictionary = data.get("pending_catch_reward", {})
	if not pending.is_empty():
		if not pending.has_all(["id", "name", "weight", "price", "catch_instance_id"]):
			return {"ok": false}
		if not _valid_numeric_fields(pending, ["weight", "price"]) or not (pending.get("xp_result", {}) is Dictionary):
			return {"ok": false}
		if not _valid_numeric_fields(pending.get("xp_result", {}), ["gained_xp", "level", "levels_gained", "current_xp", "previous_level", "xp_to_next_level", "skill_points_gained"]):
			return {"ok": false}
		var found_catch := false
		for fish in data.get("inventory", []):
			if str(fish.get("catch_instance_id", "")) == str(pending.catch_instance_id) and str(pending.catch_instance_id) != "":
				found_catch = true
				break
		if not found_catch:
			return {"ok": false}
	var ranks = data.get("learned_skills", {})
	if not (ranks is Dictionary or ranks is Array):
		return {"ok": false}
	if ranks is Dictionary:
		for rank in ranks.values():
			if rank is Dictionary:
				if not _valid_numeric_fields(rank, ["rank", "current_rank"]):
					return {"ok": false}
			elif not (rank is bool or rank is int or rank is float):
				return {"ok": false}
	return {"ok": true, "data": data}

func _valid_numeric_fields(data: Dictionary, fields: Array) -> bool:
	for field in fields:
		if data.has(field) and (not (data[field] is int or data[field] is float) or not is_finite(float(data[field]))):
			return false
	return true

func _apply_loaded_save(save_data: Dictionary) -> void:
	var migrated_save := not (save_data as Dictionary).has("save_version")
	save_data = _migrate_save_data(save_data as Dictionary)

	PlayerData.money = float(save_data.get("money", 0.0))
	PlayerData.alpha_tester_bonus_claimed = bool(save_data.get("alpha_tester_bonus_claimed", false))
	PlayerData.set_progression(
		int(save_data.get("level", 1)),
		int(save_data.get("current_xp", save_data.get("xp", 0)))
	)
	var missing_condition_state := not (save_data as Dictionary).has("condition") and not (save_data as Dictionary).has("health")
	var repaired_condition_state := false
	if PlayerData.has_method("set_condition_from_save"):
		repaired_condition_state = bool(PlayerData.set_condition_from_save(save_data.get("condition", save_data)))
	var missing_level_rewards := not (save_data as Dictionary).has("claimed_level_rewards")
	if PlayerData.has_method("set_claimed_level_rewards"):
		PlayerData.set_claimed_level_rewards(save_data.get("claimed_level_rewards", {}), missing_level_rewards)
	var migrated_spinning_kit := PlayerData.migrate_starter_spinning_kit_state(save_data)
	PlayerData.set_skill_state(
		int(save_data.get("skill_points", 0)),
		save_data.get("learned_skills", {}),
		int(save_data.get("total_skill_points_earned", -1)),
		save_data.get("skill_tree_points", {})
	)
	PlayerData.skill_availability_migration_done = bool(save_data.get("skill_availability_migration_done", false))
	var refunded_skills := PlayerData.migrate_disabled_skill_ranks()
	starter_tackle_granted = bool(save_data.get("starter_tackle_granted", true))
	pending_catch_reward = (save_data.get("pending_catch_reward", {}) as Dictionary).duplicate(true)
	pending_catch_saved = not pending_catch_reward.is_empty()
	PlayerData.player_name = str(save_data.get("player_name", PlayerData.player_name))
	PlayerData.set_catch_stats_from_save(save_data)
	var missing_avatar_state := not (save_data as Dictionary).has("selected_avatar_id")
	if PlayerData.has_method("set_selected_avatar_id"):
		PlayerData.set_selected_avatar_id(str(save_data.get("selected_avatar_id", "")))
	PlayerData.rescue_kit_claims_total = max(int(save_data.get("rescue_kit_claims_total", 0)), 0)
	PlayerData.rescue_kit_last_claim_day = int(save_data.get("rescue_kit_last_claim_day", -1))
	PlayerData.set_unlocked_waterbodies(save_data.get("unlocked_waterbodies", ["agamin_lake"]))
	if PlayerData.has_method("set_unlocked_spots"):
		PlayerData.set_unlocked_spots(save_data.get("unlocked_spots", ["old_oak_pier"]))
	else:
		PlayerData.unlocked_spots = save_data.get("unlocked_spots", ["old_oak_pier"])
	PlayerData.set_owned_items(save_data.get("owned_items", PlayerData.get_default_owned_items()))
	var repaired_progression := false
	if PlayerData.has_method("sync_progression_unlocks"):
		repaired_progression = bool(PlayerData.call("sync_progression_unlocks"))
	var repaired_location := _sanitize_loaded_location(save_data)
	PlayerData.upgrades = save_data.get("upgrades", [])
	PlayerData.set_fishing_depth(float(save_data.get("fishing_depth", PlayerData.fishing_depth)))
	if PlayerData.has_method("set_spinning_retrieve_speed"):
		PlayerData.set_spinning_retrieve_speed(float(save_data.get("spinning_retrieve_speed", PlayerData.get_spinning_retrieve_speed())))
	var missing_survival_state := not (save_data as Dictionary).has("starter_survival_kit_granted") or not (save_data as Dictionary).has("equipped_clothing")
	var migrated_survival_state := false
	if PlayerData.has_method("migrate_survival_state"):
		migrated_survival_state = bool(PlayerData.call(
			"migrate_survival_state",
			save_data.get("equipped_clothing", {}),
			save_data.get("starter_survival_kit_granted", false),
			(save_data as Dictionary).has("starter_survival_kit_granted")
		))
	PlayerData.set_current_tackle(save_data.get("current_tackle", {}))
	PlayerData.set_recent_tackle_items(save_data.get("recent_tackle_items", {}))
	if PlayerData.has_method("sync_progression_unlocks"):
		repaired_progression = bool(PlayerData.call("sync_progression_unlocks")) or repaired_progression

	InventoryManager.inventory = save_data.get("inventory", [])
	InventoryManager.max_items = maxi(int(save_data.get("max_items", 30)), 30)
	_load_economy_save_data(save_data.get("economy", {}))
	var applied_test_unlock_profile := false
	if BuildConfig.ENABLE_TEST_UNLOCK_PROFILE:
		applied_test_unlock_profile = _apply_test_unlock_profile()
	_load_audio_save_data(save_data.get("audio", {}))
	_load_radio_save_data(save_data.get("radio", {}))
	_load_gameplay_save_data(save_data.get("gameplay", {}))
	var time_manager := _get_time_manager()
	var should_save_after_time_load := false
	var missing_recent_tackle_items := not (save_data as Dictionary).has("recent_tackle_items")
	var missing_ranked_skill_state := not (save_data as Dictionary).has("total_skill_points_earned") or not (save_data as Dictionary).has("skill_tree_points")
	if time_manager != null and time_manager.has_method("load_time_from_save"):
		time_manager.call("load_time_from_save", save_data)
		should_save_after_time_load = true
	elif time_manager != null and time_manager.has_method("set_time"):
		time_manager.call(
			"set_time",
			float(save_data.get("current_game_minutes", _get_time_value("current_game_minutes", 525.0))),
			int(save_data.get("day_index", int(_get_time_value("day_index", 1.0))))
		)
		should_save_after_time_load = true

	var migrated_freshness := false
	if InventoryManager.has_method("ensure_inventory_freshness_metadata"):
		migrated_freshness = InventoryManager.ensure_inventory_freshness_metadata()
	var removed_zero_value_fish := false

	if BuildConfig.ENABLE_VERBOSE_LOGS:
		print("Game loaded")
	if should_save_after_time_load or migrated_freshness or migrated_save or removed_zero_value_fish or missing_recent_tackle_items or missing_ranked_skill_state or missing_level_rewards or missing_condition_state or repaired_condition_state or repaired_location or repaired_progression or missing_survival_state or migrated_survival_state or missing_avatar_state or applied_test_unlock_profile:
		_needs_save = true
	_needs_save = _needs_save or migrated_spinning_kit or refunded_skills > 0 or not bool(save_data.get("skill_availability_migration_done", false))

func delete_save() -> void:
	if FileAccess.file_exists(SAVE_PATH):
		DirAccess.remove_absolute(SAVE_PATH)
		if BuildConfig.ENABLE_VERBOSE_LOGS:
			print("Save deleted")
	var time_manager := _get_time_manager()
	if time_manager != null and time_manager.has_method("initialize_new_game_time"):
		time_manager.call("initialize_new_game_time", false)

func _apply_test_unlock_profile() -> bool:
	if not BuildConfig.ENABLE_TEST_UNLOCK_PROFILE:
		return false
	if not BuildConfig.ENABLE_TEST_UNLOCK_PROFILE:
		return false
	var changed := false
	if PlayerData.has_method("apply_test_unlock_profile"):
		changed = bool(PlayerData.call(
			"apply_test_unlock_profile",
			BuildConfig.TEST_UNLOCK_PROFILE_MONEY,
			BuildConfig.TEST_UNLOCK_PROFILE_LEVEL
		)) or changed

	var reputation_system: Node = get_node_or_null("/root/ReputationSystem")
	var supplier_manager: Node = get_node_or_null("/root/SupplierManager")
	if reputation_system == null or supplier_manager == null:
		return changed
	if not reputation_system.has_method("load_save_data"):
		return changed
	if not supplier_manager.has_method("get_supplier_ids"):
		return changed

	var supplier_ids_value = supplier_manager.call("get_supplier_ids")
	if not (supplier_ids_value is Array):
		return changed

	var supplier_reputation: Dictionary = {}
	for raw_supplier_id in supplier_ids_value:
		var supplier_id := str(raw_supplier_id)
		if supplier_id == "":
			continue
		var current_reputation := 0
		if reputation_system.has_method("get_reputation"):
			current_reputation = int(reputation_system.call("get_reputation", supplier_id))
		var target_reputation := maxi(current_reputation, BuildConfig.TEST_UNLOCK_SUPPLIER_REPUTATION)
		supplier_reputation[supplier_id] = target_reputation
		if target_reputation != current_reputation:
			changed = true

	if changed:
		reputation_system.call("load_save_data", {"supplier_reputation": supplier_reputation})
	return changed

func _get_time_manager() -> Node:
	return get_node_or_null("/root/TimeManager")

func _get_audio_manager() -> Node:
	return get_node_or_null("/root/AudioManager")

func _get_radio_manager() -> Node:
	return get_node_or_null("/root/RadioManager")

func _get_fishing_manager() -> Node:
	return get_node_or_null("/root/FishingManager")

func is_intro_enabled() -> bool:
	if not initialized:
		load_game()
	return intro_enabled

func set_intro_enabled(enabled: bool) -> void:
	intro_enabled = enabled
	_intro_setting_loaded_from_disk = true

func _read_intro_enabled_from_save(fallback: bool = true) -> bool:
	if not FileAccess.file_exists(SAVE_PATH):
		return fallback

	var file := FileAccess.open(SAVE_PATH, FileAccess.READ)
	if file == null:
		return fallback

	var text := file.get_as_text()
	file.close()

	var json := JSON.new()
	if json.parse(text) != OK or typeof(json.data) != TYPE_DICTIONARY:
		return fallback

	var save_data: Dictionary = json.data as Dictionary
	var gameplay = save_data.get("gameplay", {})
	if gameplay is Dictionary:
		return bool((gameplay as Dictionary).get("intro_enabled", fallback))
	return fallback

func _get_audio_save_data() -> Dictionary:
	var audio_manager := _get_audio_manager()
	if audio_manager != null and audio_manager.has_method("get_volume_settings"):
		var value = audio_manager.call("get_volume_settings")
		if value is Dictionary:
			return value as Dictionary
	return {}

func _load_audio_save_data(data) -> void:
	if not (data is Dictionary):
		return
	var audio_manager := _get_audio_manager()
	if audio_manager != null and audio_manager.has_method("set_volume_settings"):
		audio_manager.call("set_volume_settings", data)

func _get_radio_save_data() -> Dictionary:
	var radio_manager: Node = _get_radio_manager()
	if radio_manager != null and radio_manager.has_method("get_radio_settings"):
		var value = radio_manager.call("get_radio_settings")
		if value is Dictionary:
			return value as Dictionary
	return {}

func _load_radio_save_data(data) -> void:
	if not (data is Dictionary):
		return
	var radio_manager: Node = _get_radio_manager()
	if radio_manager != null and radio_manager.has_method("set_radio_settings"):
		radio_manager.call("set_radio_settings", data)

func _get_gameplay_save_data() -> Dictionary:
	var result := {
		"intro_enabled": intro_enabled
	}
	var fishing_manager: Node = _get_fishing_manager()
	if fishing_manager != null and fishing_manager.has_method("get_gameplay_settings"):
		var value = fishing_manager.call("get_gameplay_settings")
		if value is Dictionary:
			for key in (value as Dictionary).keys():
				result[key] = (value as Dictionary)[key]
	if not result.has("vibration_enabled"):
		result["vibration_enabled"] = true
	return result

func _load_gameplay_save_data(data) -> void:
	if not (data is Dictionary):
		return
	intro_enabled = bool((data as Dictionary).get("intro_enabled", true))
	_intro_setting_loaded_from_disk = true
	var fishing_manager: Node = _get_fishing_manager()
	if fishing_manager != null and fishing_manager.has_method("set_gameplay_settings"):
		fishing_manager.call("set_gameplay_settings", data)

func _get_time_save_data() -> Dictionary:
	var time_manager := _get_time_manager()

	if time_manager != null and time_manager.has_method("get_time_save_data"):
		var time_data = time_manager.call("get_time_save_data")
		if time_data is Dictionary:
			return time_data as Dictionary

	return {
		"initialized": false,
		"total_game_minutes": 525.0,
		"current_game_minutes": _get_time_value("current_game_minutes", 525.0),
		"day_index": int(_get_time_value("day_index", 1.0)),
		"last_real_utc_unix_time": 0.0
	}

func _get_economy_save_data() -> Dictionary:
	var result: Dictionary = {}
	var reputation_system: Node = get_node_or_null("/root/ReputationSystem")
	if reputation_system != null and reputation_system.has_method("get_save_data"):
		var reputation_data = reputation_system.call("get_save_data")
		if reputation_data is Dictionary:
			result["reputation"] = reputation_data

	var contract_manager: Node = get_node_or_null("/root/ContractManager")
	if contract_manager != null and contract_manager.has_method("get_save_data"):
		var contract_data = contract_manager.call("get_save_data")
		if contract_data is Dictionary:
			result["contracts"] = contract_data

	var market_manager: Node = get_node_or_null("/root/DynamicMarketManager")
	if market_manager != null and market_manager.has_method("get_save_data"):
		var market_data = market_manager.call("get_save_data")
		if market_data is Dictionary:
			result["market"] = market_data

	return result


func _load_economy_save_data(value) -> void:
	if typeof(value) != TYPE_DICTIONARY:
		return

	var economy_data: Dictionary = value
	var reputation_system: Node = get_node_or_null("/root/ReputationSystem")
	if reputation_system != null and reputation_system.has_method("load_save_data"):
		reputation_system.call("load_save_data", economy_data.get("reputation", {}))

	var contract_manager: Node = get_node_or_null("/root/ContractManager")
	if contract_manager != null and contract_manager.has_method("load_save_data"):
		contract_manager.call("load_save_data", economy_data.get("contracts", {}))

	var market_manager: Node = get_node_or_null("/root/DynamicMarketManager")
	if market_manager != null and market_manager.has_method("load_save_data"):
		market_manager.call("load_save_data", economy_data.get("market", {}))


func _get_time_value(property_name: String, fallback: float) -> float:
	var time_manager := _get_time_manager()

	if time_manager == null:
		return fallback

	return float(time_manager.get(property_name))

func _normalize_saved_waterbody_id(waterbody_id: String) -> String:
	var waterbody_db := get_node_or_null("/root/WaterbodyDatabase")
	if waterbody_db != null and waterbody_db.has_method("normalize_waterbody_id"):
		return str(waterbody_db.call("normalize_waterbody_id", waterbody_id))
	if waterbody_id == "":
		return "agamin_lake"
	return waterbody_id


func _sanitize_loaded_location(save_data: Dictionary) -> bool:
	var repaired := false
	var saved_waterbody := str(save_data.get("current_waterbody", "agamin_lake")).strip_edges()
	var waterbody_id := _normalize_saved_waterbody_id(saved_waterbody)
	if waterbody_id != saved_waterbody:
		repaired = true
	if not PlayerData.can_use_waterbody(waterbody_id):
		waterbody_id = "agamin_lake"
		repaired = true

	PlayerData.current_waterbody = waterbody_id

	var saved_spot_id := str(save_data.get("current_spot", "old_oak_pier")).strip_edges()
	var spot_id := saved_spot_id
	var current_spot: Dictionary = SpotDatabase.get_spot(spot_id) if spot_id != "" else {}
	var spot_invalid := spot_id == ""
	spot_invalid = spot_invalid or current_spot.is_empty()
	spot_invalid = spot_invalid or bool(current_spot.get("legacy", false))
	spot_invalid = spot_invalid or str(current_spot.get("waterbody_id", "agamin_lake")) != PlayerData.current_waterbody
	spot_invalid = spot_invalid or not PlayerData.can_use_spot(spot_id)

	if spot_invalid:
		spot_id = _get_first_usable_spot(PlayerData.current_waterbody)
		if spot_id == "":
			PlayerData.current_waterbody = "agamin_lake"
			spot_id = _get_first_usable_spot(PlayerData.current_waterbody)
		if spot_id == "":
			spot_id = "old_oak_pier"

	if spot_id != saved_spot_id:
		repaired = true

	PlayerData.current_spot = spot_id
	return repaired


func _get_first_usable_spot(waterbody_id: String) -> String:
	for spot in SpotDatabase.get_spots_for_waterbody(waterbody_id):
		if typeof(spot) != TYPE_DICTIONARY:
			continue
		var spot_id := str((spot as Dictionary).get("id", ""))
		if spot_id != "" and PlayerData.can_use_spot(spot_id):
			return spot_id

	var primary_spot := WaterbodyDatabase.get_primary_spot(waterbody_id)
	if primary_spot != "" and PlayerData.can_use_spot(primary_spot):
		return primary_spot
	return ""


func _migrate_save_data(save_data: Dictionary) -> Dictionary:
	var result := save_data.duplicate(true)
	var version := int(result.get("save_version", 0))
	if version <= 0:
		result["save_version"] = SAVE_VERSION
		if not result.has("economy") or typeof(result.get("economy")) != TYPE_DICTIONARY:
			result["economy"] = {}
		if not result.has("inventory") or typeof(result.get("inventory")) != TYPE_ARRAY:
			result["inventory"] = []
		if not result.has("max_items"):
			result["max_items"] = 30
		result["max_items"] = maxi(int(result.get("max_items", 30)), 30)
	return result
