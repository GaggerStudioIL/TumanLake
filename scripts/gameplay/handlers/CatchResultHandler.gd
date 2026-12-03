# Handles the player's intent after a successful catch.
extends RefCounted


func handle_keep(catch_data: Dictionary) -> Dictionary:
	var result := _base_result(catch_data)
	if catch_data.is_empty():
		result["success"] = false
		result["message"] = "Рыба в садке."
		return result

	if not SaveManager.resolve_catch_reward("keep"):
		result["success"] = false
		result["message"] = SaveManager.last_catch_error if not SaveManager.pending_catch_reward.is_empty() else "Улов уже подтверждён."
		return result
	result["success"] = true
	result["message"] = "Рыба в садке: %s\nНажми “Вытянуть”, чтобы закончить цикл." % str(catch_data.get("name", "-"))
	return result


func handle_release(catch_data: Dictionary) -> Dictionary:
	var result := _base_result(catch_data)
	if not catch_data.is_empty() and SaveManager.resolve_catch_reward("release"):
		result["success"] = true
		result["message"] = "Рыба отпущена: %s\nXP за поимку сохранён. Нажми “Вытянуть”." % str(catch_data.get("name", "-"))
		return result

	result["success"] = false
	result["message"] = SaveManager.last_catch_error if not SaveManager.pending_catch_reward.is_empty() else "Улов уже подтверждён."
	return result


func _base_result(catch_data: Dictionary) -> Dictionary:
	return {
		"success": false,
		"message": "",
		"catch_data": catch_data
	}
