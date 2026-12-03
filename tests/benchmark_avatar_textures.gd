# Separate rendering process per variant to avoid cache contamination.
extends SceneTree

var textures: Array[Texture2D] = []

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	if DisplayServer.get_name() == "headless":
		push_error("Use the real renderer to measure texture memory")
		quit(2)
		return
	var original := OS.get_cmdline_user_args().has("--original")
	await process_frame
	await RenderingServer.frame_post_draw
	var before := RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TEXTURE_MEM_USED)
	for index in range(1, 13):
		var source := "res://assets/ui/avatars/big/ava%d_big.png" % index
		var path := source if original else "res://assets/ui/thumbnails/" + source.trim_prefix("res://assets/")
		var texture := load(path) as Texture2D
		textures.append(texture)
		var preview := TextureRect.new()
		preview.texture = texture
		preview.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		preview.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		preview.position = Vector2((index - 1) % 4, (index - 1) / 4) * 130.0
		preview.size = Vector2(128.0, 128.0)
		root.add_child(preview)
	for frame in 4:
		await process_frame
	await RenderingServer.frame_post_draw
	var after := RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TEXTURE_MEM_USED)
	var result := {"variant": "original" if original else "thumbnail", "renderer": RenderingServer.get_video_adapter_name(),
		"texture_bytes_before": before, "texture_bytes_after": after, "measured_texture_delta_bytes": after - before}
	print(JSON.stringify(result))
	DirAccess.make_dir_recursive_absolute("res://build/release-review")
	var file := FileAccess.open("res://build/release-review/avatar-memory-%s.json" % result.variant, FileAccess.WRITE)
	file.store_string(JSON.stringify(result, "\t"))
	file.close()
	quit()
