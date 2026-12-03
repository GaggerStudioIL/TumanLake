extends SceneTree

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	var saver = root.get_node("SaveManager")
	if not str(saver.save_path).begins_with("res://build/regression-saves/"):
		quit(2)
		return
	var label := "baseline"
	for argument in OS.get_cmdline_user_args():
		if argument.begins_with("--probe-label="):
			label = argument.trim_prefix("--probe-label=")
	if not label.is_valid_identifier():
		quit(2)
		return
	var radio = root.get_node("RadioManager")
	var paths: Array = []
	for directory in radio.RADIO_AUDIO_FILES_BY_DIR:
		if str(directory).contains("/music/"):
			for filename in radio.RADIO_AUDIO_FILES_BY_DIR[directory]:
				paths.append(str(directory).path_join(str(filename)))
	paths.sort()
	var before := int(Performance.get_monitor(Performance.MEMORY_STATIC))
	var loaded := 0
	var started := Time.get_ticks_usec()
	for path in paths.slice(0, 20):
		var stream: AudioStream = radio._get_audio_stream(str(path))
		if stream == null:
			push_error("RADIO PROBE: missing stream " + str(path))
			quit(1)
			return
		loaded += 1
	var after := int(Performance.get_monitor(Performance.MEMORY_STATIC))
	var report := {"tracks_loaded": loaded, "cached_streams": radio._audio_stream_cache.size(),
		"static_before_bytes": before, "static_after_bytes": after, "static_delta_bytes": after - before,
		"elapsed_ms": float(Time.get_ticks_usec() - started) / 1000.0}
	var file := FileAccess.open("res://build/stability-review/radio_%s.json" % label, FileAccess.WRITE)
	file.store_string(JSON.stringify(report, "\t"))
	file.close()
	print("RADIO PROBE: " + JSON.stringify(report))
	quit()
