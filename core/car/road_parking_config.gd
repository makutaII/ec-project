class_name RoadParkingConfig extends RoadDeviceConfig

# XX claude-car CS4f (новый файл)
## 161674 Парковка: долгая стоянка. Держит машину в точке `s`, пока не дадут импульс «Поехали» (клик по лампе или кнопка в инфопанели), импульсу нужно питание.
## Положение, маршрут и группа из RoadDeviceConfig. D4: парковка может заряжать стоящие машины (приёмник зарядки у машины, питание шины)

## Мощность зарядки стоящих у парковки машин (множитель скорости зарядки приёмника). 0: не заряжает
@export_range(0.0, 20.0, 0.1) var power := 0.0


func kind() -> StringName:
	return RoadDevice.KIND_PARKING


func to_dict() -> Dictionary:
	var d := super()
	d["power"] = power
	return d
