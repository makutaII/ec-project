class_name BuildRefusal extends RefCounted

###########################
## BuildRefusal. Почему призрак красный (ATTN_17 §17.6.10, §17.16.2, T4)
###########################
## BuildTool зовёт на клик по красному призраку и показывает причину тостом (строка у призрака остаётся).
## Причину знают сами компоненты: лимиты и земля flex (C_FlexShape), отказ стыка (C_Socked), место для блока
## монтажа (C_MountDraggable); остальное разбирается по меткам призрака: чужой лист (C_TerrainLayer), пересечение (C_Blocked).
## Первая найденная причина выигрывает. Текст нужен всегда, поэтому есть запасной.

const FALLBACK := "Здесь строить нельзя"
const OVERLAP := "Пересекается с другим объектом"
const LEAF_OVERLAP := "Налезает на другой лист"


static func reason(ghost: Entity) -> String:
	if ghost == null or not is_instance_valid(ghost):
		return FALLBACK
	var flex := ghost.get_comp(C_FlexShape) as C_FlexShape
	if flex != null:
		var t := flex.refusal_text()
		if t != "":
			return t
	var socked := ghost.get_comp(C_Socked) as C_Socked
	if socked != null:
		var t := socked.reject_text()
		if t != "":
			return t
	var mount := ghost.get_comp(C_MountDraggable) as C_MountDraggable
	if mount != null and mount.reject_reason != "":
		return mount.reject_reason
	if ghost.has_comp(C_TerrainLayer) and ghost.has_comp(C_Invalid):
		return LEAF_OVERLAP
	if ghost.has_comp(C_Blocked):
		return OVERLAP
	return FALLBACK
