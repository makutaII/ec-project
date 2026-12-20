class_name RoadChargerConfig extends RoadDeviceConfig

# XX claude-car CS6 D4 (новый файл)
## Станция индукционной зарядки (CarMotion): заряжает машину с приёмником (CarChargerRxConfig), стоящую или едущую шагом над ней. Работает от шины аксессуаров

## Станция включена
@export var enabled := true
## Полуширина зоны зарядки вокруг положения `s`, ю
@export_range(0.5, 20.0, 0.5, "suffix:ю") var zone := 3.0
## Мощность: множитель скорости зарядки приёмника машины
@export_range(0.1, 20.0, 0.1) var power := 1.0
## Едущая быстрее этой скорости не заряжается, ю/с
@export_range(0.0, 20.0, 0.5, "suffix:ю/с") var crawl := 2.0


func kind() -> StringName:
	return RoadDevice.KIND_CHARGER


func to_dict() -> Dictionary:
	var d := super()
	d["enabled"] = enabled
	d["zone"] = zone
	d["power"] = power
	d["crawl"] = crawl
	return d
