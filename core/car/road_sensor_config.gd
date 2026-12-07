class_name RoadSensorConfig extends RoadDeviceConfig

# XX claude-car CS4f (новый файл)
## 161673 Сенсор: определяет тип авто по флагу-магниту (CarConfig.flags). Занят, пока подходящая машина в зоне вокруг положения `s`

## Какой флаг-магнит искать у машины (например bus). Пусто: любая машина
@export var flag: StringName = &""
## Полуширина зоны срабатывания вокруг положения, ю
@export var zone := 2.0


func kind() -> StringName:
	return RoadDevice.KIND_SENSOR


func to_dict() -> Dictionary:
	var d := super()
	d["flag"] = String(flag)
	d["zone"] = zone
	return d
