class_name RoadStopTimeProgram extends RoadProgram

# XX claude-car CS4f (новый файл)
## «Остановки по времени»: у всех стопов подключённых сегментов одно время остановки `time_a` вместо настроек самих стопов. Автобус постоял и поехал,
## остановки настраиваются одним регулятором. Время B не используется


func id() -> StringName:
	return &"stops"


func title() -> String:
	return "Остановки по времени"


func description() -> String:
	return "У всех стопов подключённых сегментов одно время остановки. Машина стоит столько секунд и едет дальше."


func label_a() -> String:
	return "Время остановки, с"


func tick(c: C_RoadController, _dt: float, hosts: Array) -> void:
	for d in RoadProgram.devices_of_kind(hosts, RoadDevice.KIND_STOP):
		d.program_owner = c.ctrl_id
		d.program_hold = time_a


func status() -> String:
	return "все стопы держат машину %.1f с" % time_a
