class_name CarHallConfig extends CarDeviceConfig

# XX claude-car CS6 D2 (новый файл)
## Датчик Холла (CarMotion), магниты дороги (D5).

## Реагирует на магниты дороги
@export var reads_magnets := true


func kind() -> StringName:
	return CarDeviceConfig.KIND_HALL


func params() -> Array[Dictionary]:
	return [
		{"key": &"reads_magnets", "title": "Читает магниты дороги", "type": &"bool"},
	]
