extends Node

const VERSION := "0.1.0-beta.8"
const BUILD_NAME := "Stability Update"
const BUILD_DATE := "2026-12-03"

func get_version_label() -> String:
	return "v%s — %s (%s)" % [VERSION, BUILD_NAME, BUILD_DATE]
