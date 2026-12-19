class_name CarLightsConfig extends CarDeviceConfig

# XX claude-car CS6 D2 (новый файл)
## Свет машины (D6).

@export var headlights := true
@export var brake_lights := true
@export var turn_signals := true


func kind() -> StringName:
	return CarDeviceConfig.KIND_LIGHTS


func params() -> Array[Dictionary]:
	return [
		{"key": &"headlights", "title": "Фары", "type": &"bool"},
		{"key": &"brake_lights", "title": "Стоп-сигналы", "type": &"bool"},
		{"key": &"turn_signals", "title": "Поворотники", "type": &"bool"},
	]
