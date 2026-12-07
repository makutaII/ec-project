class_name RoadStopConfig extends RoadDeviceConfig

# XX claude-car CS4f (новый файл)
## 161675 Стоп: кратковременная остановка (автобусная остановка). Держит машину в точке `s`, пока включена катушка и есть питание контроллера или шины

## Катушка включена: стоп держит машину. Выключенный пропускает
@export var enabled := true
## Время остановки, с. 0: держит, пока катушка включена. Больше нуля: после остановки держит столько и отпускает сам
@export var hold_time := 0.0


func kind() -> StringName:
	return RoadDevice.KIND_STOP


func to_dict() -> Dictionary:
	var d := super()
	d["enabled"] = enabled
	d["hold_time"] = hold_time
	return d
