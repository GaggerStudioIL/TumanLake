extends Node

const VERSION := "0.1.0-beta.7"
const BUILD_NAME := "Harbor UI & Loading Screen Update"
const BUILD_DATE := "2026-07-22"

func get_version_label() -> String:
	return "v%s — %s (%s)" % [VERSION, BUILD_NAME, BUILD_DATE]
