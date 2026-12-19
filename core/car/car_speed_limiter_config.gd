class_name CarSpeedLimiterConfig extends CarDeviceConfig

# XX claude-car CS6 D2 (новый файл)
## Механический ограничитель скорости машины.

## Предел скорости, ю/с (не выше паспортной скорости машины)
@export_range(0.5, 60.0, 0.5, "suffix:ю/с") var limit := 8.0


func kind() -> StringName:
	return CarDeviceConfig.KIND_SPEED_LIMITER


func params() -> Array[Dictionary]:
	return [
		{"key": &"limit", "title": "Предел, ю/с", "type": &"float", "min": 0.5, "max": 60.0, "step": 0.5},
	]
