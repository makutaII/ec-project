class_name CarChargerRxConfig extends CarDeviceConfig

# XX claude-car CS6 D2 (новый файл)
## Приёмник индукционной зарядки (D4).

## Скорость зарядки на станции, доля ёмкости в секунду
@export_range(0.001, 1.0, 0.001) var rate := 0.05


func kind() -> StringName:
	return CarDeviceConfig.KIND_CHARGER_RX


func params() -> Array[Dictionary]:
	return [
		{"key": &"rate", "title": "Скорость зарядки", "type": &"float", "min": 0.001, "max": 1.0, "step": 0.001},
	]
