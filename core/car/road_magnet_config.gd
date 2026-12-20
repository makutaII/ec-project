class_name RoadMagnetConfig extends RoadDeviceConfig

# XX claude-car CS6 D5 (новый файл)
## Магнит дороги (CarMotion): постоянный магнит в точке `s`. Читает его машина с датчиком Холла (CarHallConfig), когда проезжает точку, и выполняет команду.
## Питание шины не нужно. Последовательность полярностей: стоп N, ограничение скорости S, снятие ограничения SS, свет NS, «скоро смена полосы» SN

## Команда: stop, speed, light или lane
@export var command: StringName = &"speed"
## Команда speed: предел скорости, ю/с (0: снять предел)
@export_range(0.0, 60.0, 0.5, "suffix:ю/с") var limit := 5.0
## Команда stop: сколько секунд стоит (тормозит редуктором, потом едет дальше)
@export_range(0.5, 600.0, 0.5, "suffix:с") var hold_time := 5.0
## Команда light: включить (иначе выключить) свет
@export var light_on := true


func kind() -> StringName:
	return RoadDevice.KIND_MAGNET


func to_dict() -> Dictionary:
	var d := super()
	d["command"] = String(command)
	d["limit"] = limit
	d["hold_time"] = hold_time
	d["light_on"] = light_on
	return d
