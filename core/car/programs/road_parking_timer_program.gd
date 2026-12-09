class_name RoadParkingTimerProgram extends RoadProgram

# XX claude-car CS4f (новый файл)
## «Запуск парковки по таймеру»: каждые `time_a` секунд подаём команду «поехали» на всех парковках подключённых сегментов (RoadDevice.release),
## машины, стоящие на парковке, отпускаются. Время B не используется

var _left := 0.0


func id() -> StringName:
	return &"parking_timer"


func title() -> String:
	return "Запуск парковки по таймеру"


func description() -> String:
	return "Через заданный интервал парковки подключённых сегментов отпускают стоящие машины."


func label_a() -> String:
	return "Интервал запуска, с"


func start() -> void:
	super()
	_left = time_a


func tick(_c: C_RoadController, dt: float, hosts: Array) -> void:
	_left -= dt
	if _left > 0.0:
		return
	_left = time_a
	for d in RoadProgram.devices_of_kind(hosts, RoadDevice.KIND_PARKING):
		if d.release():
			fired += 1


func status() -> String:
	return "следующий запуск через %.0f с" % maxf(_left, 0.0)
