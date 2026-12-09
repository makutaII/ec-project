class_name RoadSwitchCycleProgram extends RoadProgram

# XX claude-car CS4f (новый файл)
## «Чередование маршрутов»: приводы перевода подключённых сегментов по кругу ведут все машины то по исходному маршруту (`time_a`), то по маршруту цели (`time_b`),
## независимо от датчиков и флагов. Так делают развилку, которая раздаёт машины поровну по времени

var _phase := 0           # 0 исходный маршрут, 1 маршрут цели
var _left := 0.0


func id() -> StringName:
	return &"cycle"


func title() -> String:
	return "Чередование маршрутов"


func description() -> String:
	return "Приводы перевода по кругу ведут все машины то прямо, то на ответвление. Датчики и флаги не учитываются."


func label_a() -> String:
	return "Исходный маршрут, с"


func label_b() -> String:
	return "Маршрут цели, с"


func start() -> void:
	super()
	_phase = 0
	_left = time_a


func tick(c: C_RoadController, dt: float, hosts: Array) -> void:
	_left -= dt
	while _left <= 0.0:
		_phase = 1 - _phase
		_left += time_b if _phase == 1 else time_a
		fired += 1
	for d in RoadProgram.devices_of_kind(hosts, RoadDevice.KIND_DRIVE):
		d.program_owner = c.ctrl_id
		d.program_route = d.target_route if _phase == 1 else d.idle_route


func status() -> String:
	return "%s, осталось %.0f с" % ["на маршрут цели" if _phase == 1 else "по исходному маршруту", maxf(_left, 0.0)]
