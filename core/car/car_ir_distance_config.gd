class_name CarIrDistanceConfig extends CarDeviceConfig

# XX claude-car CS6 D2 (новый файл)
## ИК-датчик дистанции: приёмник спереди, передатчик сзади (D3).

## Дальность приёмника, ю (OpenCar, CarMotion: 2-18 ю)
@export_range(2.0, 18.0, 0.5, "suffix:ю") var range_dist := 10.0
## Передатчик сзади: передаёт категорию машины и полосу, чтобы машина на другой полосе не мешала
@export var transmitter := true


func kind() -> StringName:
	return CarDeviceConfig.KIND_IR_DISTANCE


func params() -> Array[Dictionary]:
	return [
		{"key": &"range_dist", "title": "Дальность, ю", "type": &"float", "min": 2.0, "max": 18.0, "step": 0.5},
		{"key": &"transmitter", "title": "Передатчик сзади", "type": &"bool"},
	]
