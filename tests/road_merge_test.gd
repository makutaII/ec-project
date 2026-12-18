extends Node

# XX claude-car CS4h (новый файл)
## Тест контроля выезда из кармана остановки на главную (ATTN_28, CS4h). Запуск: tests/road_merge_test.tscn, F6, смотреть Output. FAIL быть не должно.
## Сценарии: 1) у кармана есть зона слияния; 2) главная занята: машина из кармана останавливается перед зоной; 3) главная свободна: едет; 4) уже в зоне: не тормозит;
## 5) машина на главной не тормозит из-за ветки; 6) движение назад по ветке не уступает.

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


func _veh(path: String, on: Entity, route: int, dist: float, dir := Vector3(0, 0, -1)) -> C_RoadVehicle:
	var e := piece(path, Vector3(500, 0, 0))
	await get_tree().physics_frame
	await get_tree().physics_frame
	var v := e.get_comp(C_RoadVehicle) as C_RoadVehicle
	v.snap_to(on, route, dist, dir)
	return v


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

	print("== 2. Главная занята")
	var bus := await _veh(BUS_PATH, bay, 1, float(m.r_from) - 2.0)
	var car := await _veh(CAR_PATH, bay, 0, float(m.m_from) - 3.0)
	car.speed = 4.0
	var v_busy := bus._plan_speed()
	check("машина на главной у зоны: автобус из кармана тормозит до остановки", v_busy < 0.5)

	print("== 3. Главная свободна")
	car.snap_to(bay, 0, 2.0, Vector3(0, 0, -1))
	car.speed = 4.0
	check("машина на главной далеко от зоны: автобус едет", bus._plan_speed() > 1.0)

	print("== 4. Уже в зоне")
	car.snap_to(bay, 0, float(m.m_from) - 3.0, Vector3(0, 0, -1))
	bus.snap_to(bay, 1, float(m.r_from) + 0.5, Vector3(0, 0, -1))
	check("автобус уже въехал в зону слияния: не тормозит из-за главной", bus._plan_speed() > 1.0)

	print("== 5. Главная не уступает")
	check("машина на главной не тормозит из-за ветки", car._plan_speed() > 1.0)

	print("== 6. Движение назад")
	bus.snap_to(bay, 1, float(m.r_from) - 2.0, Vector3(0, 0, 1))
	check("по ветке против хода слияния уступки нет (там не слияние)", bus._plan_speed() > 1.0 or float(bus.state.dir) <= 0.0)

	print("== 7. Главная тормозит перед выезжающим автобусом (CS4h2)")
	var busy_car := await _veh(CAR_PATH, bay, 0, float(m.m_from) - 1.0)
	busy_car.speed = 4.0
	var out_bus := await _veh(BUS_PATH, bay, 1, float(m.r_from) + 2.0)
	out_bus.speed = 1.0
	check("автобус в зоне слияния: машина на главной у зоны тормозит и не въезжает в него", busy_car._plan_speed() < 0.5)
	out_bus.snap_to(bay, 1, float(m.r_from) - 12.0, Vector3(0, 0, -1))
	check("автобус ещё далеко перед зоной: машина на главной едет", busy_car._plan_speed() > 1.0)
	out_bus.snap_to(bay, 1, float(m.r_from) - 1.0, Vector3(0, 0, -1))
	check("автобус вот-вот въедет (ближе запаса): главная уже учитывает его", busy_car._plan_speed() < 4.0)

	print("ИТОГ: ", "OK" if _fails == 0 else "ОШИБОК %d" % _fails)
