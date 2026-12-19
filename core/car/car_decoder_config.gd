class_name CarDecoderConfig extends CarDeviceConfig

# XX claude-car CS6 D2 (новый файл)
## Декодер машины: цифровой или аналоговый.

## Цифровой декодер (иначе аналоговый, без возможности цифровой защиты и контроллера)
@export var digital := true


func kind() -> StringName:
	return CarDeviceConfig.KIND_DECODER


func params() -> Array[Dictionary]:
	return [
		{"key": &"digital", "title": "Цифровой", "type": &"bool"},
	]
