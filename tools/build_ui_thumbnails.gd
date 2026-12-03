# Offline asset build: preserve the entire image, alpha and aspect ratio.
# godot --headless --path . --script tools/build_ui_thumbnails.gd -- --test-profile=thumbnail_build
extends SceneTree

const SOURCE_DIRECTORIES := [
	"res://assets/ui/avatars", "res://assets/ui/shop", "res://assets/ui/tackle", "res://assets/items"
]
var manifest: Array = []

func _initialize() -> void:
	for directory in SOURCE_DIRECTORIES:
		_scan(directory)
	_build("res://assets/ui/ux/fishing_spot/avatar.png")
	var file := FileAccess.open("res://assets/ui/thumbnails/manifest.json", FileAccess.WRITE)
	file.store_string(JSON.stringify(manifest, "\t"))
	file.close()
	print("Prepared %d UI thumbnails" % manifest.size())
	quit()

func _scan(path: String) -> void:
	var directory := DirAccess.open(path)
	if directory == null:
		return
	for filename in directory.get_files():
		if filename.get_extension().to_lower() == "png":
			_build(path.path_join(filename))
	for folder in directory.get_directories():
		_scan(path.path_join(folder))

func _build(source: String) -> void:
	var image := Image.load_from_file(source)
	if image == null or image.is_empty():
		return
	var original_size := image.get_size()
	var limit := 512 if float(maxi(original_size.x, original_size.y)) / float(mini(original_size.x, original_size.y)) > 3.0 else 256
	if maxi(original_size.x, original_size.y) <= limit:
		return
	var ratio := float(limit) / float(maxi(original_size.x, original_size.y))
	var thumbnail_size := Vector2i(maxi(roundi(original_size.x * ratio), 1), maxi(roundi(original_size.y * ratio), 1))
	image.resize(thumbnail_size.x, thumbnail_size.y, Image.INTERPOLATE_LANCZOS)
	var destination := "res://assets/ui/thumbnails/" + source.trim_prefix("res://assets/")
	DirAccess.make_dir_recursive_absolute(destination.get_base_dir())
	var error := image.save_png(destination)
	if error != OK:
		push_error("Cannot create thumbnail: %s" % destination)
		quit(1)
		return
	manifest.append({
		"source": source, "thumbnail": destination,
		"source_width": original_size.x, "source_height": original_size.y,
		"width": thumbnail_size.x, "height": thumbnail_size.y,
		"source_bytes": FileAccess.get_file_as_bytes(source).size(),
		"thumbnail_bytes": FileAccess.get_file_as_bytes(destination).size()
	})
