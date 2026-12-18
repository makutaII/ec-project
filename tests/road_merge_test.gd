extends Node

# XX claude-car CS4h (новый файл), C3 (сценарии переписаны под зоны конфликта по времени)
## Тест выезда из кармана остановки на главную (ATTN_28, CS4h, C3). Запуск: tests/road_merge_test.tscn, F6, смотреть Output. FAIL быть не должно.
## Сценарии: 1) у кармана есть зона слияния; 2) главная идёт к зоне: машина из кармана останавливается перед зоной; 3) главная стоит вне зоны: ветка едет и получает право;
## 4) право ветки держится: главная, подошедшая позже, уступает; 5) ветка уже в зоне: уступает главная; 6) главная уже в зоне: уступает ветка; 7) движение назад по ветке не уступает;
## 8) стоящая в зоне (авария) машина держит зону.

const BAY_PATH := "res://data/roads/objects/road_busstop_l.tres"
const CAR_PATH := "res://data/cars/objects/car_red.tres"
const BUS_PATH := "res://data/cars/objects/car_bus.tres"

var _fails := 0


func check(title: String, ok: bool) -> void:
	if not ok:
		_fails += 1
	print(("  OK    " if ok else "  FAIL  "), title)


func piece(path: String, pos: Vector3) -> Entity:
	var f := EntityFactory.new()
	var e := f.create_from_setting(load(path) as EntitySetting)
	f.free()
	add_child(e)
	e.global_position = pos
	return e


func _spawn(path: String) -> C_RoadVehicle:
	var e := piece(path, Vector3(500, 0, 0))
	await get_tree().physics_frame
	await get_tree().physics_frame
	return e.get_comp(C_RoadVehicle) as C_RoadVehicle


## Ставит машину на кусок: маршрут, место, скорость, режим (без пауз, чтобы тик CSM не вмешался)
func _put(v: C_RoadVehicle, on: Entity, route: int, dist: float, speed: float, dir := Vector3(0, 0, -1)) -> void:
	v.snap_to(on, route, dist, dir)
	v.speed = speed


func _ready() -> void:
	print("== 1. Зона слияния")
	var bay := piece(BAY_PATH, Vector3.ZERO)
	await get_tree().physics_frame
	var host := bay.get_comp(C_RoadDevices) as C_RoadDevices
	host.tick(0.0, [])
	var path := bay.get_comp(C_Path) as C_Path
	check("у кармана одна зона слияния: ветка 1 в маршрут 0", path.merges.size() == 1 and int(path.merges[0].route) == 1 and int(path.merges[0].main) == 0)
	var m: Dictionary = path.merges[0]
	check("зона на ветке в пределах кривой, начало до конца", float(m.r_from) > 0.0 and float(m.r_from) < float(m.r_to) and float(m.m_from) < float(m.m_to))
	check("зона на главной начинается около z3 (22.4 ю)", absf(float(m.m_from) - 22.4) < 0.6)
	var zones := path.conflict_zones()
	check("зона конфликта построена по записи: два участника, главная сильнее", zones.size() == 1 and zones[0].parts.size() == 2 and zones[0].parts[1].priority > zones[0].parts[0].priority)
	check("кусок с зонами известен CSM", CSM.has_zones() and CSM.zones_of(bay).size() == 1)
	var z: ConflictZone = zones[0]
	var bus := await _spawn(BUS_PATH)
	var car := await _spawn(CAR_PATH)
	var fwd := Vector3(0, 0, -1)
	var m_in := float(m.m_from)
	var r_in := float(m.r_from)

	print("== 2. Главная идёт к зоне")
	_put(bus, bay, 1, r_in - 2.0, 0.0)
	_put(car, bay, 0, m_in - 3.0, 4.0)
	check("машина на главной у зоны: автобус из кармана тормозит до остановки", bus._plan_speed() < 0.5)
	check("в журнале слияние и вид zone", float(bus.why.get("merge", -1.0)) >= 0.0 and String(bus.why.get("by", "")) == "merge" and String(bus.why.get("kind", "")) == "zone")
	check("права у автобуса нет", not z.granted.has(bus.get_instance_id()))

	print("== 3. Главная стоит вне зоны")
	_put(car, bay, 0, m_in - 10.0, 0.0)
	car.mode = C_RoadVehicle.Mode.HALTED
	check("стоящая вне зоны машина зону не бронирует: автобус едет", bus._plan_speed() > 1.0)
	check("автобус получил право въезда", z.granted.has(bus.get_instance_id()))

	print("== 4. Право ветки держится")
	_put(car, bay, 0, m_in - 3.0, 4.0)
	check("машина на главной подошла позже и уступает автобусу с правом", car._plan_speed() < 0.5)
	check("автобус по-прежнему едет", bus._plan_speed() > 1.0)

	print("== 5. Ветка уже в зоне")
	_put(bus, bay, 1, r_in + 0.5, 0.0)
	_put(car, bay, 0, m_in - 3.0, 4.0)
	check("главная перед въехавшим автобусом тормозит и не въезжает в него", car._plan_speed() < 0.5)
	check("автобус в зоне не тормозит из-за главной", bus._plan_speed() > 1.0)

	print("== 6. Главная уже в зоне")
	_put(bus, bay, 1, r_in - 2.0, 0.0)
	_put(car, bay, 0, m_in + 0.5, 4.0)
	check("машина на главной въехала в зону: автобус уступает", bus._plan_speed() < 0.5)
	check("машина в зоне не тормозит", car._plan_speed() > 1.0)

	print("== 7. Движение назад")
	_put(car, bay, 0, m_in - 3.0, 4.0)
	_put(bus, bay, 1, r_in - 2.0, 0.0, Vector3(0, 0, 1))
	check("по ветке против хода слияния уступки нет (там не слияние)", bus._plan_speed() > 1.0 or float(bus.state.dir) <= 0.0)

	print("== 8. Авария в зоне")
	_put(bus, bay, 1, r_in - 2.0, 0.0)
	_put(car, bay, 0, m_in + 1.0, 0.0)
	car.mode = C_RoadVehicle.Mode.CRASHED
	check("стоящая в аварии машина держит зону: автобус ждёт", bus._plan_speed() < 0.5)
	car.mode = C_RoadVehicle.Mode.OFF_ROAD
	bus.mode = C_RoadVehicle.Mode.OFF_ROAD

	print("ИТОГ: ", "OK" if _fails == 0 else "ОШИБОК %d" % _fails)
