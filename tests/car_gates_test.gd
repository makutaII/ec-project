extends Node

# XX claude-car A2 (новый файл)
## Тест ворот уровней сложности автодорог (ATTN_28 CS6, A2): матрица «опция × уровень». Запуск: tests/car_gates_test.tscn, F6, смотреть Output. FAIL быть не должно.
## Сценарии: 1) distance_assist и keep_distance; 2) crashes: в «Простом» перекрытие не даёт аварию, в остальных даёт; 3) merge_assist: без помощи машина из кармана не уступает;
## 4) virtual_controller (A3): в «Простом» навесы запитаны без шины; 5) sensors_required: стоп группы держит без занятого датчика; 6) привод перевода работает по флагу без сенсора.
## Тест возвращает правила как были.

const ROAD_PATH := "res://data/roads/objects/road_s20.tres"
const BAY_PATH := "res://data/roads/objects/road_busstop_l.tres"
const CAR_PATH := "res://data/cars/objects/car_red.tres"
const BUS_PATH := "res://data/cars/objects/car_bus.tres"
const STOP_PATH := "res://data/roads/objects/road_stop_10.tres"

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


func _veh(path: String, on: Entity, route: int, dist: float) -> C_RoadVehicle:
	var e := piece(path, Vector3(500, 0, 0))
	await get_tree().physics_frame
	await get_tree().physics_frame
	var v := e.get_comp(C_RoadVehicle) as C_RoadVehicle
	v.snap_to(on, route, dist, Vector3(0, 0, -1))
	return v


func _ready() -> void:
	var saved := CarRules.from_dict(CSM.rules.to_dict())

	print("== 1. distance_assist и keep_distance")
	for id in CarPresets.ORDER:
		CSM.apply_preset(id)
		check("%s: keep_distance равен опции distance_assist" % id, CSM.keep_distance == CSM.rules.distance_assist)
	CSM.apply_preset(CarPresets.SIMPLE)
	check("Простой и Стандарт держат дистанцию, Реалистичный нет", CSM.keep_distance)
	CSM.apply_preset(CarPresets.REALISTIC)
	check("Реалистичный: дистанции нет", not CSM.keep_distance)

	print("== 2. crashes")
	var road := piece(ROAD_PATH, Vector3.ZERO)
	await get_tree().physics_frame
	await get_tree().physics_frame
	var n_before := CSM.crash_count
	CSM.apply_preset(CarPresets.SIMPLE)
	var a := await _veh(CAR_PATH, road, 0, 10.0)
	var b := await _veh(CAR_PATH, road, 0, 10.4)
	a.mode = C_RoadVehicle.Mode.DRIVING
	b.mode = C_RoadVehicle.Mode.DRIVING
	a.speed = 5.0
	CSM._check_crashes()
	check("Простой: перекрытие кузовов аварии не даёт", CSM.crash_count == n_before and a.mode == C_RoadVehicle.Mode.DRIVING and b.mode == C_RoadVehicle.Mode.DRIVING)
	CSM.apply_preset(CarPresets.STANDARD)
	CSM._check_crashes()
	check("Стандарт: то же перекрытие даёт аварию", CSM.crash_count == n_before + 1 and (a.mode == C_RoadVehicle.Mode.CRASHED or b.mode == C_RoadVehicle.Mode.CRASHED))

	print("== 3. merge_assist")
	var bay := piece(BAY_PATH, Vector3(0, 0, 100))
	await get_tree().physics_frame
	(bay.get_comp(C_RoadDevices) as C_RoadDevices).tick(0.0, [])
	var path := bay.get_comp(C_Path) as C_Path
	var m: Dictionary = path.merges[0]
	var bus := await _veh(BUS_PATH, bay, 1, float(m.r_from) - 2.0)
	var main := await _veh(CAR_PATH, bay, 0, float(m.m_from) - 3.0)
	main.speed = 4.0
	CSM.apply_preset(CarPresets.STANDARD)
	check("Стандарт: помощь включена, автобус из кармана уступает", bus._plan_speed() < 0.5)
	CSM.apply_preset(CarPresets.REALISTIC)
	check("Реалистичный: помощи нет, автобус едет (уступать должны устройства)", bus._plan_speed() > 1.0)
	check("в журнале ограничений слияния нет", float(bus.why.get("merge", 0.0)) < 0.0)
	CSM.apply_preset(CarPresets.SIMPLE)
	check("Простой: помощь включена, автобус уступает", bus._plan_speed() < 0.5)

	print("== 4. A3: virtual_controller")
	var sp := piece(STOP_PATH, Vector3(0, 0, 200))
	await get_tree().physics_frame
	await get_tree().physics_frame
	var sh := sp.get_comp(C_RoadDevices) as C_RoadDevices
	var stop_dev: RoadDevice = sh.devices[0]
	var bus_was := PGM.bus.enabled
	PGM.bus.enabled = false
	CSM.apply_preset(CarPresets.STANDARD)
	check("Стандарт: шина выключена, навесы без питания", not sh.bus_powered() and not stop_dev.bus_ok())
	CSM.apply_preset(CarPresets.REALISTIC)
	check("Реалистичный: то же", not sh.bus_powered())
	CSM.apply_preset(CarPresets.SIMPLE)
	check("Простой: виртуальный контроллер, навесы запитаны без шины и провода", sh.bus_powered() and stop_dev.bus_ok() and sh.power_text().contains("виртуальное"))
	PGM.bus.enabled = bus_was

	print("== 5. A3: sensors_required для стопа группы")
	stop_dev.group = &"g1"
	CSM.apply_preset(CarPresets.STANDARD)
	check("Стандарт: стоп группы без занятого датчика не держит", not stop_dev.holds_for(null))
	CSM.apply_preset(CarPresets.SIMPLE)
	check("Простой: датчик не нужен, стоп группы держит сам", stop_dev.holds_for(null))
	stop_dev.group = &""

	print("== 6. A3: sensors_required для привода перевода")
	var drive: RoadDevice = null
	var bay_host := bay.get_comp(C_RoadDevices) as C_RoadDevices
	for d in bay_host.devices.duplicate():
		if d.kind == RoadDevice.KIND_SENSOR:
			bay_host.remove_device(d)
		elif d.kind == RoadDevice.KIND_DRIVE:
			drive = d
	CSM.apply_preset(CarPresets.STANDARD)
	check("Стандарт: сенсора в группе нет, автобус привод не вызывает", drive.route_for_vehicle(bus) == drive.idle_route)
	CSM.apply_preset(CarPresets.SIMPLE)
	check("Простой: датчик не нужен, автобус с флагом группы идёт в карман", drive.route_for_vehicle(bus) == drive.target_route)
	check("Простой: легковая без флага проезжает мимо", drive.route_for_vehicle(main) == drive.idle_route)

	CSM.apply_rules(saved)
	print("ИТОГ: ", "OK" if _fails == 0 else "ОШИБОК %d" % _fails)
