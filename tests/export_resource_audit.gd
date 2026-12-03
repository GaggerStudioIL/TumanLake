# Produces the manifest checked against the actual APK ZIP by verify_android_apk.ps1.
extends SceneTree

var required: Dictionary = {}
var missing_catalog_images: Array = []
var optional_missing_literals: Array = []
var dynamic_path_templates: Array = []

func _initialize() -> void:
	call_deferred("_run")

func _walk(directory: String, extensions: Array) -> Array:
	var result: Array = []
	var dir := DirAccess.open(directory)
	if dir == null:
		return result
	for file in dir.get_files():
		if file.get_extension().to_lower() in extensions:
			result.append(directory.path_join(file))
	for child in dir.get_directories():
		result.append_array(_walk(directory.path_join(child), extensions))
	return result

func _run() -> void:
	var saver = root.get_node("SaveManager")
	if not str(saver.save_path).begins_with("res://build/regression-saves/"):
		push_error("Refusing resource audit outside isolated test profiles")
		quit(2)
		return
	var expression := RegEx.new()
	expression.compile("res://[^\"'\r\n]+\\.(png|jpg|webp|ogg|mp3|wav|ttf|otf|tscn|tres)")
	for source in _walk("res://scripts", ["gd"]):
		for match_value in expression.search_all(FileAccess.get_file_as_string(source)):
			var path := match_value.get_string()
			if path.contains("%"):
				if not dynamic_path_templates.has(path):
					dynamic_path_templates.append(path)
				continue
			if ResourceLoader.exists(path) or FileAccess.file_exists(path):
				required[path] = true
			elif not optional_missing_literals.has(path):
				optional_missing_literals.append(path)
	for item in root.get_node("PlayerData").get_tackle_catalog_items("all"):
		var path := str(item.get("image_path", ""))
		if path.is_empty():
			continue
		if ResourceLoader.exists(path):
			required[path] = true
		else:
			missing_catalog_images.append({"item_id": str(item.id), "path": path})
	for entry in JSON.parse_string(FileAccess.get_file_as_string("res://assets/ui/thumbnails/manifest.json")):
		required[str(entry.thumbnail)] = true
	for path in _walk("res://assets/audio/radio", ["mp3", "ogg", "wav"]):
		required[path] = true
	for path in _walk("res://assets/intro", ["png"]):
		required[path] = true
	for path in _walk("res://assets/fish", ["png", "jpg", "webp"]):
		required[path] = true
	for path in ["res://scenes/loading/LoadingScreen.tscn", "res://scenes/intro/IntroCinematic.tscn", "res://scenes/main/Main.tscn"]:
		required[path] = true
	var paths := required.keys()
	paths.sort()
	var report := {"required": paths, "missing_catalog_images": missing_catalog_images,
		"optional_missing_literals": optional_missing_literals, "dynamic_path_templates": dynamic_path_templates}
	DirAccess.make_dir_recursive_absolute("res://build/stability-review")
	var file := FileAccess.open("res://build/stability-review/required-resources.json", FileAccess.WRITE)
	file.store_string(JSON.stringify(report, "\t"))
	file.close()
	print("RESOURCE AUDIT: %d required, %d missing catalogue images, %d optional missing literals" % [paths.size(), missing_catalog_images.size(), optional_missing_literals.size()])
	quit(0 if missing_catalog_images.is_empty() else 1)
