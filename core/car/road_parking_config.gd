class_name RoadParkingConfig extends RoadDeviceConfig

# XX claude-car CS4f (новый файл)
## 161674 Парковка: долгая стоянка. Держит машину в точке `s`, пока не дадут импульс «Поехали» (клик по лампе или кнопка в инфопанели), импульсу нужно питание.
## Своих чисел у парковки нет: положение, маршрут и группа из RoadDeviceConfig


func kind() -> StringName:
	return RoadDevice.KIND_PARKING
