class_name CarBatteryConfig extends CarDeviceConfig

# XX claude-car CS6 D2 (новый файл)
## Аккумулятор машины (D4).

## Ёмкость, с хода на полном расходе
@export_range(10.0, 3600.0, 10.0, "suffix:с") var capacity := 600.0
## Расход при работающем моторе, доля ёмкости в секунду делённая на ёмкость: 1.0 это расход на полной тяге, меньше при малом ходе
@export_range(0.1, 5.0, 0.1) var drain := 1.0
## Начальный заряд, доля
@export_range(0.0, 1.0, 0.05) var charge := 1.0


func kind() -> StringName:
	return CarDeviceConfig.KIND_BATTERY


func params() -> Array[Dictionary]:
	return [
		{"key": &"capacity", "title": "Ёмкость, с", "type": &"float", "min": 10.0, "max": 3600.0, "step": 10.0},
		{"key": &"drain", "title": "Расход", "type": &"float", "min": 0.1, "max": 5.0, "step": 0.1},
		{"key": &"charge", "title": "Заряд, доля", "type": &"float", "min": 0.0, "max": 1.0, "step": 0.05},
	]
