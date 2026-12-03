extends RefCounted

static var _cache: Dictionary = {}

static func get_texture(source: String) -> Texture2D:
	if source.is_empty():
		return null
	if _cache.has(source):
		return _cache[source] as Texture2D
	var thumbnail := "res://assets/ui/thumbnails/" + source.trim_prefix("res://assets/")
	var path := thumbnail if ResourceLoader.exists(thumbnail) else source
	var texture: Texture2D = load(path) as Texture2D if ResourceLoader.exists(path) else null
	_cache[source] = texture
	return texture
