class_name RoadSwitchDriveConfig extends RoadDeviceConfig

# XX claude-car CS4f (новый файл)
## 161677 Перевод: привод стрелки сегмента. Пока сенсор группы (или этого же сегмента) занят, переводит стрелку на `target_route`, иначе возвращает на `idle_route`

## Маршрут стрелки при срабатывании сенсора
@export var target_route := 1
## Маршрут стрелки по умолчанию, когда сенсор свободен
@export var idle_route := 0


func kind() -> StringName:
	return RoadDevice.KIND_DRIVE


func to_dict() -> Dictionary:
	var d := super()
	d["target_route"] = target_route
	d["idle_route"] = idle_route
	return d
