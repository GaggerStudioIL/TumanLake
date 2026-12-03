# Desktop rendering/retention probe. Always pass a fresh --test-profile.
extends SceneTree

var main
var saver
var player
var fishing
var label := "baseline"
var duration := 60.0
var measuring := false
var last_frame_usec := 0
var frame_samples := PackedFloat64Array()
var frame_count := 0
var frame_peak_ms := 0.0
var opening_ms := {"inventory": [], "shop": [], "harbor": []}
var samples: Array = []
var failures: Array = []
var catches := 0

func _initialize() -> void:
	call_deferred("_run")

func _sample_frame() -> void:
	var now := Time.get_ticks_usec()
	if measuring and last_frame_usec > 0:
		var milliseconds := float(now - last_frame_usec) / 1000.0
		frame_samples[frame_count % frame_samples.size()] = milliseconds
		frame_count += 1
		frame_peak_ms = maxf(frame_peak_ms, milliseconds)
	last_frame_usec = now

func _settle(frames := 4) -> void:
	for frame in frames:
		await process_frame

func _snapshot() -> Dictionary:
	return {
		"static_bytes": int(Performance.get_monitor(Performance.MEMORY_STATIC)),
		"texture_bytes": RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TEXTURE_MEM_USED),
		"objects": int(Performance.get_monitor(Performance.OBJECT_COUNT)),
		"nodes": int(Performance.get_monitor(Performance.OBJECT_NODE_COUNT)),
		"orphans": int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT)),
		"time_connections": root.get_node("TimeManager").get_signal_connection_list("time_changed").size(),
		"catch_connections": fishing.get_signal_connection_list("fish_caught").size(),
		"radio_children": root.get_node("RadioManager").get_child_count()
	}

func _cycle(record: bool) -> void:
	for screen in ["inventory", "shop", "harbor"]:
		var start := Time.get_ticks_usec()
		match screen:
			"inventory": main.inventory_ui.open()
			"shop": main.shop_ui.open()
			"harbor": main.fish_harbor_ui.open()
		if record:
			opening_ms[screen].append(float(Time.get_ticks_usec() - start) / 1000.0)
		await _settle(5)
		match screen:
			"inventory": main.inventory_ui.close()
			"shop": main.shop_ui.close()
			"harbor": main.fish_harbor_ui.close()
		await _settle(4)

func _catch_and_sell() -> void:
	fishing._tackle_stats = player.get_tackle_stats()
	fishing._current_catch = {"id": "roach", "name": "Плотва", "weight": 0.3,
		"price": 12, "base_xp": 1, "rarity": "common", "behavior": "calm",
		"catch_rank": "normal", "fish_status": "normal", "tackle_type": "float"}
	fishing.is_reeling = true
	fishing._finish_reeling_success()
	for attempt in 300:
		if main._catch_reward_buttons_ready:
			break
		await create_timer(0.02).timeout
	if not main._catch_reward_buttons_ready:
		failures.append("Catch popup did not become ready")
		return
	var receipt: Dictionary = saver.pending_catch_reward.duplicate(true)
	main._on_catch_keep_button_pressed()
	if not saver.pending_catch_reward.is_empty():
		failures.append("Catch confirmation failed")
		return
	var sale: Dictionary = root.get_node("SalesService").sell_fish_to_buyer_result(receipt, "local_market")
	if not sale.get("success", false) or not saver.save_game():
		failures.append("Sale/save failed")
	catches += 1
	await _settle(6)

func _run() -> void:
	saver = root.get_node("SaveManager")
	player = root.get_node("PlayerData")
	fishing = root.get_node("FishingManager")
	if not str(saver.save_path).begins_with("res://build/regression-saves/"):
		push_error("Refusing soak outside isolated test profiles")
		quit(2)
		return
	for argument in OS.get_cmdline_user_args():
		if argument.begins_with("--soak-seconds="):
			duration = clampf(float(argument.trim_prefix("--soak-seconds=")), 10.0, 3600.0)
		if argument.begins_with("--soak-label="):
			label = argument.trim_prefix("--soak-label=")
	if not label.is_valid_identifier():
		quit(2)
		return
	player.player_name = "Stability probe"
	saver.intro_enabled = false
	saver.save_game()
	frame_samples.resize(4096)
	process_frame.connect(_sample_frame)
	main = load("res://scenes/main/Main.tscn").instantiate()
	root.add_child(main)
	await _settle(20)
	for warmup in 5:
		await _cycle(false)
	await _settle(30)
	var before := _snapshot()
	var started := Time.get_ticks_msec()
	var next_sample := started
	var cycles := 0
	measuring = true
	while Time.get_ticks_msec() - started < duration * 1000.0:
		await _cycle(true)
		cycles += 1
		if cycles % 10 == 0:
			await _catch_and_sell()
		if Time.get_ticks_msec() >= next_sample:
			var sample := _snapshot()
			sample["elapsed_seconds"] = float(Time.get_ticks_msec() - started) / 1000.0
			sample["cycles"] = cycles
			samples.append(sample)
			next_sample = Time.get_ticks_msec() + 15000
			print("SOAK %s: %.1fs, %d UI cycles, %d catches, %d nodes, %d orphans" % [label, sample.elapsed_seconds, cycles, catches, sample.nodes, sample.orphans])
	measuring = false
	await _settle(30)
	var after := _snapshot()
	var values := frame_samples.slice(0, mini(frame_count, frame_samples.size()))
	values.sort()
	var timings := {}
	for screen in opening_ms:
		var durations: Array = opening_ms[screen]
		durations.sort()
		timings[screen] = {"samples": durations.size(), "p50_ms": durations[durations.size() / 2], "p95_ms": durations[mini(int(durations.size() * 0.95), durations.size() - 1)], "max_ms": durations.back()}
	for key in ["time_connections", "catch_connections", "radio_children"]:
		if after[key] != before[key]:
			failures.append("Retained subscriptions/players changed: " + key)
	if after.orphans > before.orphans:
		failures.append("Orphan node count grew")
	var report := {"label": label, "platform": OS.get_name(), "renderer": RenderingServer.get_current_rendering_method(),
		"seconds": float(Time.get_ticks_msec() - started) / 1000.0, "cycles": cycles, "catches": catches,
		"before": before, "after": after, "samples": samples, "opening": timings,
		"frames": frame_count, "frame_p95_ms": values[mini(int(values.size() * 0.95), values.size() - 1)],
		"frame_max_ms": frame_peak_ms, "failures": failures}
	DirAccess.make_dir_recursive_absolute("res://build/stability-review")
	var file := FileAccess.open("res://build/stability-review/soak_%s.json" % label, FileAccess.WRITE)
	file.store_string(JSON.stringify(report, "\t"))
	file.close()
	print("SOAK RESULT: " + JSON.stringify(report))
	main.queue_free()
	await _settle()
	quit(0 if failures.is_empty() else 1)
