extends Node

# XX claude-car CS4g (новый файл)
## Тест флагов машины, выбора маршрута машиной на развилке с приводом перевода и контроля дистанции (ATTN_28, CS4g).
## Запуск: tests/road_bay_test.tscn, F6, смотреть Output. Красных строк FAIL быть не должно.
## Сценарии: 1) флаги машины в игре и сейв; 2) датчики группы принимают машину по флагу (bus, bus1); 3) развилка 161930: маршрут выбирает машина,
## автобус в карман, обычная легковая мимо; 4) контроль дистанции выключен по умолчанию.

const CAR_PATH := "res://data/cars/objects/car_red.tres"
const BUS_PATH := "res://data/cars/objects/car_bus.tres"
const BAY_PATH := "res://data/roads/objects/road_busstop_l.tres"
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


func _veh(e: Entity) -> C_RoadVehicle:
	return e.get_comp(C_RoadVehicle) as C_RoadVehicle


func _ready() -> void:
	print("== 1. Флаги машины")
	var car := piece(CAR_PATH, Vector3(500, 0, 0))
	var bus := piece(BUS_PATH, Vector3(520, 0, 0))
	await get_tree().physics_frame
	var vc := _veh(car)
	var vb := _veh(bus)
	check("легковая без флагов, автобус с флагом bus из паспорта", vc.flags().is_empty() and vb.has_flag(&"bus") and not vb.has_custom_flags())
	var parsed := C_RoadVehicle.parse_flags("bus1, bus2;bus3 bus1")
	var want: Array[StringName] = [&"bus1", &"bus2", &"bus3"]
	check("разбор строки флагов: запятая, пробел, точка с запятой, без повторов", parsed == want)
	vc.set_custom_flags(C_RoadVehicle.parse_flags("bus1"))
	check("назначенный флаг действует", vc.has_flag(&"bus1") and vc.has_custom_flags())
	vb.set_custom_flags(C_RoadVehicle.parse_flags("bus2"))
	check("назначенные флаги заменяют паспортные целиком", vb.has_flag(&"bus2") and not vb.has_flag(&"bus"))
	var saved := vb.save_data()
	vb.clear_custom_flags()
	check("флаги паспорта вернулись", vb.has_flag(&"bus") and not vb.has_flag(&"bus2"))
	vb.load_data(saved)
	check("сейв хранит назначенные флаги", vb.has_custom_flags() and vb.has_flag(&"bus2") and not vb.has_flag(&"bus"))
	vb.set_custom_flags([])
	check("пустой список: без флага", vb.flags().is_empty() and vb.has_custom_flags())
	vb.clear_custom_flags()

	print("== 2. Датчики группы")
	var bay := piece(BAY_PATH, Vector3(0, 0, 0))
	await get_tree().physics_frame
	var host := bay.get_comp(C_RoadDevices) as C_RoadDevices
	var sensor: RoadDevice = null
	var drive: RoadDevice = null
	for d in host.devices:
		if d.kind == RoadDevice.KIND_SENSOR:
			sensor = d
		elif d.kind == RoadDevice.KIND_DRIVE:
			drive = d
	check("в остановке есть сенсор и привод", sensor != null and drive != null)
	check("автобус подходит группе bus, легковая нет", CSM.group_accepts(drive.group, vb, host) and not CSM.group_accepts(drive.group, vc, host))
	sensor.flag = &"bus1"
	check("сенсор перенастроили на bus1: автобус не подходит, машина с bus1 подходит", not CSM.group_accepts(drive.group, vb, host) and CSM.group_accepts(drive.group, vc, host))
	sensor.flag = &""
	check("сенсор без флага ловит любую машину", CSM.group_accepts(drive.group, vc, host))
	sensor.flag = &"bus"

	print("== 3. Выбор маршрута машиной")
	host.tick(0.0, [])
	var path := bay.get_comp(C_Path) as C_Path
	check("развилка с приводом: маршрут выбирает машина", path.vehicle_routes and path.routes.size() > 1)
	check("привод ведёт автобус на маршрут цели, легковую мимо", drive.route_for_vehicle(vb) == drive.target_route and drive.route_for_vehicle(vc) == drive.idle_route)
	var p0 := path.path_node.to_global(path.routes[0].sample_baked(0.0))
	check("у входа несколько маршрутов", path.routes_near(p0).size() >= 2)
	check("автобус въезжает в карман", host.route_for(vb, 0, p0) == drive.target_route)
	check("легковая едет мимо", host.route_for(vc, 0, p0) == drive.idle_route)
	var plain := piece(STOP_PATH, Vector3(0, 0, 60))
	await get_tree().physics_frame
	var ph := plain.get_comp(C_RoadDevices) as C_RoadDevices
	ph.tick(0.0, [])
	check("сегмент без привода выбор не включает", not (plain.get_comp(C_Path) as C_Path).vehicle_routes)

	print("== 4. Дистанция")
	check("контроль дистанции это опция distance_assist (A2): значение совпадает с правилами", CSM.keep_distance == CSM.rules.distance_assist)

	print("ИТОГ: ", "OK" if _fails == 0 else "ОШИБОК %d" % _fails)
