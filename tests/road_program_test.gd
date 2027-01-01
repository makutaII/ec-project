extends Node

# XX claude-car CS4f (новый файл)
## Тест программ контроллера сети дорог (ATTN_28, CS4f-5). Запуск: tests/road_program_test.tscn, F6, смотреть Output. FAIL быть не должно.
## Сценарии: 1) набор программ из паспорта; 2) «остановки по времени»; 3) нет питания и отключение сегмента; 4) «чередование маршрутов»;
## 5) «запуск парковки по таймеру»; 6) сейв; 7) чужой контроллер не затронут.

const CTRL_PATH := "res://data/power/objects/road_controller_01.tres"
const STOP_PATH := "res://data/roads/objects/road_stop_10.tres"
const BAY_PATH := "res://data/roads/objects/road_busstop_l.tres"
const PARK_PATH := "res://data/roads/objects/road_parking_10.tres"
const CAR_PATH := "res://data/cars/objects/car_red.tres"

var _fails := 0
var _saved := {}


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


func _step(c: C_RoadController, n: int) -> void:
	for i in n:
		c._physics_process(0.1)


func _ready() -> void:
	_saved = {"bus": PGM.bus.enabled, "tripped": PGM.bus.tripped, "mains": PGM.mains.on, "supply": PGM.rules.supply_required}
	PGM.bus.enabled = true
	PGM.bus.tripped = false
	PGM.mains.on = true
	PGM.rules.supply_required = false

	print("== 1. Набор программ")
	var ce := piece(CTRL_PATH, Vector3(300, 0, 0))
	var ce2 := piece(CTRL_PATH, Vector3(320, 0, 0))
	var seg_stop := piece(STOP_PATH, Vector3(0, 0, 0))
	var seg_bay := piece(BAY_PATH, Vector3(0, 0, 40))
	var seg_park := piece(PARK_PATH, Vector3(0, 0, 80))
	var car := piece(CAR_PATH, Vector3(340, 0, 0))
	await get_tree().physics_frame
	var c := ce.get_comp(C_RoadController) as C_RoadController
	var c2 := ce2.get_comp(C_RoadController) as C_RoadController
	var hs := seg_stop.get_comp(C_RoadDevices) as C_RoadDevices
	var hb := seg_bay.get_comp(C_RoadDevices) as C_RoadDevices
	var hp := seg_park.get_comp(C_RoadDevices) as C_RoadDevices
	var vc := car.get_comp(C_RoadVehicle) as C_RoadVehicle
	var ids: Array = []
	for p in c.programs:
		ids.append(p.id())
	check("четыре программы: без, остановки, чередование, парковка", ids == [&"none", &"stops", &"cycle", &"parking_timer"])
	check("по умолчанию без программы", c.program_id == &"none" and c.program().title() == "Без программы")
	check("времена из паспорта: чередование 10 и 10, парковка 20", is_equal_approx(c.programs[2].time_a, 10.0) and is_equal_approx(c.programs[2].time_b, 10.0) and is_equal_approx(c.programs[3].time_a, 20.0))
	check("у программ есть подписи времён", c.programs[1].label_a() != "" and c.programs[1].label_b() == "" and c.programs[2].label_b() != "")
	check("у второго контроллера свои копии программ", c.programs[1] != c2.programs[1])

	print("== 2. Остановки по времени")
	hs.set_controller(c.ctrl_id)
	var stop_dev := hs.devices[0]
	var own_hold := stop_dev.hold_time   # своё время навеса из пресета
	c.set_program(&"stops")
	c.program().time_a = 3.0
	_step(c, 2)
	check("стоп держит программное время", is_equal_approx(stop_dev.program_hold, 3.0) and is_equal_approx(stop_dev.hold_time_eff(), 3.0) and is_equal_approx(stop_dev.hold_time, own_hold))
	c.program().time_a = 6.5
	_step(c, 1)
	check("регулятор времени действует сразу", is_equal_approx(stop_dev.hold_time_eff(), 6.5))
	check("статус программы называет время", c.program().status().contains("6.5"))

	print("== 3. Питание и отключение сегмента")
	c.activate()
	check("контроллер выключен: время стопа своё", is_equal_approx(stop_dev.hold_time_eff(), stop_dev.hold_time))
	c.activate()
	_step(c, 1)
	check("включён: время от программы", is_equal_approx(stop_dev.hold_time_eff(), 6.5))
	hs.set_controller(0)
	_step(c, 1)
	check("сегмент отключён от контроллера: время своё", is_equal_approx(stop_dev.hold_time_eff(), stop_dev.hold_time))
	hs.set_controller(c.ctrl_id)
	c.set_program(&"none")
	_step(c, 1)
	check("без программы наложения сняты", stop_dev.program_hold < 0.0 and stop_dev.program_owner == 0)

	print("== 4. Чередование маршрутов")
	hb.set_controller(c.ctrl_id)
	hb.tick(0.0, [])
	var drive: RoadDevice = null
	for d in hb.devices:
		if d.kind == RoadDevice.KIND_DRIVE:
			drive = d
	c.programs[2].time_a = 0.5
	c.programs[2].time_b = 0.5
	c.set_program(&"cycle")
	_step(c, 1)
	check("сначала исходный маршрут для любой машины", drive.program_route == drive.idle_route and drive.route_for_vehicle(vc) == drive.idle_route)
	_step(c, 5)
	var seen := {}
	for i in 12:
		_step(c, 1)
		seen[drive.program_route] = true
	check("маршруты чередуются: были оба", seen.has(drive.idle_route) and seen.has(drive.target_route))
	check("программа считает смены", c.program().fired >= 2)
	c.set_program(&"none")
	_step(c, 1)
	check("без программы привод снова по флагам: легковая без флага мимо", drive.program_route < 0 and drive.route_for_vehicle(vc) == drive.idle_route)

	print("== 5. Запуск парковки по таймеру")
	hp.set_controller(c.ctrl_id)
	c.programs[3].time_a = 0.5
	c.set_program(&"parking_timer")
	_step(c, 8)
	check("парковка получила команды запуска", c.program().fired >= 1)
	check("статус называет следующий запуск", c.program().status().begins_with("следующий запуск"))

	print("== 6. Сейв")
	c.program().time_a = 7.5
	var data := c.save_data()
	check("сейв хранит выбранную программу и времена", data["program"] == "parking_timer" and (data["program_times"] as Dictionary).has("cycle"))
	var ce3 := piece(CTRL_PATH, Vector3(360, 0, 0))
	await get_tree().physics_frame
	var c3 := ce3.get_comp(C_RoadController) as C_RoadController
	c3.load_data(data)
	check("загруженный контроллер: программа и время", c3.program_id == &"parking_timer" and is_equal_approx(c3.program().time_a, 7.5))
	check("времена других программ тоже", is_equal_approx(c3.programs[2].time_a, 0.5))

	print("== 7. Чужой контроллер")
	hs.set_controller(c2.ctrl_id)
	c.set_program(&"stops")
	_step(c, 2)
	_step(c2, 2)
	check("программа первого контроллера не трогает сегмент второго", stop_dev.program_owner == 0 and is_equal_approx(stop_dev.hold_time_eff(), stop_dev.hold_time))
	c.set_program(&"none")

	PGM.bus.enabled = _saved["bus"]
	PGM.bus.tripped = _saved["tripped"]
	PGM.mains.on = _saved["mains"]
	PGM.rules.supply_required = _saved["supply"]
	print("ИТОГ: ", "OK" if _fails == 0 else "ОШИБОК %d" % _fails)
