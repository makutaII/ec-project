extends Node

# XX claude-car C5 (новый файл)
## Харнесс сценариев движения (ATTN_28 CS6, C5). Запуск: tests/traffic_scenarios_test.tscn, F6, смотреть Output. FAIL быть не должно.
## Каждый сценарий это прогон мира `CSM.run_for` с метриками `TrafficRun` (аварии, время, простой, скорость). Критерий цифрового режима («Стандарт» с помощью дистанции и слияния): ни одной аварии.
## Сценарии: 1) догон стоящей у конца дороги: цифровой режим без аварии, аналоговый («Реалистичный» без контроллера) бьётся (проверка, что харнесс аварии видит);
## 2) выезд из кармана остановки при быстрой машине на главной (машина с соседнего куска); 3) встречные на двусторонней дороге; 4) развилка: колонна по прямой и ответвлению;
## 5) очередь на стоп-секции и разъезд после выключения катушки; 6) тот же догон с цифровым контроллером в «Реалистичном».
## Метрики выводятся строкой после каждого сценария, чтобы сравнивать версии.

const ROAD := "res://data/roads/objects/road_s20.tres"
const ROAD2 := "res://data/roads/objects/road2_s20.tres"
const STOP := "res://data/roads/objects/road_stop_10.tres"
const BAY := "res://data/roads/objects/road_busstop_r.tres"
const FORK := "res://data/roads/objects/road_fork_r.tres"
const DIG := "res://data/power/objects/digital_controller_01.tres"
const CAR := "res://data/cars/objects/car_red.tres"
const BUS := "res://data/cars/objects/car_bus.tres"
const FWD := Vector3(0, 0, -1)
const BACK := Vector3(0, 0, 1)
const SPEEDUP := 4.0

var _fails := 0
var _nodes: Array[Node] = []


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
	_nodes.append(e)
	return e


func _car(path: String) -> C_RoadVehicle:
	var e := piece(path, Vector3(900, 0, 0))
	await get_tree().physics_frame
	await get_tree().physics_frame
	return e.get_comp(C_RoadVehicle) as C_RoadVehicle


func _settle() -> void:
	await get_tree().physics_frame
	await get_tree().physics_frame


func _clear() -> void:
	for n in _nodes:
		if is_instance_valid(n):
			n.queue_free()
	_nodes.clear()
	await get_tree().process_frame
	await get_tree().process_frame
	CSM.crash_groups.clear()


## Диагностика сбоя сценария: по каждой машине кусок, место, скорость, режим и ограничения (для разбора по Output)
func _diag(label: String, vs: Array) -> void:
	for v in vs:
		var cv := v as C_RoadVehicle
		print("    [%s] %s режим %s, мир (%.1f, %.1f): %s" % [label, cv.type_name(), C_RoadVehicle.Mode.keys()[cv.mode], cv.entity.global_position.x, cv.entity.global_position.z, C_RoadVehicle.snapshot_line(cv.snapshot())])


func _on_track(v: C_RoadVehicle, track: Entity) -> bool:
	return v.state.has("track") and v.state.track == track


func _digital() -> void:
	CSM.apply_preset(CarPresets.STANDARD)


func _analog() -> void:
	CSM.apply_preset(CarPresets.REALISTIC)
	CSM.set_option(&"end_of_road", CarRules.EndOfRoad.HALT)


func _power_on() -> void:
	PGM.bus.enabled = true
	PGM.bus.tripped = false
	PGM.mains.on = true
	PGM.rules.supply_required = false


## Сценарий 1: стоящая у конца дороги машина и быстрая догоняющая. Возвращает прогон
func _chase() -> TrafficRun:
	var roads: Array[Entity] = []
	for i in 3:
		roads.append(piece(ROAD, Vector3(0, 0, -20.0 * i)))
	var lead := await _car(CAR)
	var follow := await _car(CAR)
	await _settle()
	lead.snap_to(roads[2], 0, 17.0, FWD)
	follow.snap_to(roads[0], 0, 2.0, FWD)
	var run := TrafficRun.new()
	run.watch(follow, func(v: C_RoadVehicle) -> bool: return v.speed < 0.05 and v.state.has("track") and v.state.track == roads[2])
	await CSM.run_for(25.0, SPEEDUP, run)
	return run


## Сценарий 5: очередь на стоп-секции и разъезд после выключения катушки. speed: ускорение времени, probe: печатать состояние передней машины по секундам
func _queue(label: String, speed: float, probe: bool) -> void:
	_digital()
	_power_on()   # в предыдущих сценариях шина могла отключиться защитой: питание заново
	var a0 := piece(ROAD, Vector3(0, 0, 0))
	var a1 := piece(STOP, Vector3(0, 0, -15))
	var a2 := piece(ROAD, Vector3(0, 0, -30))
	await _settle()
	var host := a1.get_comp(C_RoadDevices) as C_RoadDevices
	var coil := host.devices[0]
	coil.set_enabled(true)
	var q: Array[C_RoadVehicle] = []
	for i in 3:
		q.append(await _car(CAR))
	await _settle()
	for i in 3:
		q[i].snap_to(a0, 0, 1.0 + 6.0 * i, FWD)
	var run5 := TrafficRun.new()
	if probe:
		for sec in 6:
			await CSM.run_for(1.0, speed, run5)
			var f := q[2]
			print("    [зонд очереди] t=%d: мир z %.1f, кусок %s, режим %s, v %.1f, hold_s %.1f, до навеса %.1f, навес «%s»" % [sec + 1, f.entity.global_position.z,
				(f.state.track.name if f.state.has("track") else "-"), C_RoadVehicle.Mode.keys()[f.mode], f.speed, f._hold_s, f._control_dist(f.state), String(f.hold_device.kind) if f.hold_device != null else "-"])
		await CSM.run_for(14.0, speed, run5)
	else:
		await CSM.run_for(20.0, speed, run5)
	print("  ожидание (%s): %s" % [label, run5.summary()])
	check("очередь собралась без аварии (%s)" % label, run5.crashes == 0)
	var halted := 0
	for v in q:
		if v.speed < 0.1:
			halted += 1
	check("все три стоят в очереди (%s)" % label, halted == 3)
	var held := _on_track(q[2], a1) and q[2].mode == C_RoadVehicle.Mode.HALTED and q[2].halt_reason == &"control"
	check("передняя держится катушкой на стоп-секции (%s)" % label, held)
	if not held:
		_diag("очередь", q)
		print("    [очередь] катушка: enabled %s, can_hold %s, bus_ok %s, holds_for(передней) %s, шина: включена %s, защита %s, сеть %s, виртуальный контроллер %s, датчики обязательны %s, группа «%s»" % [
			coil.enabled, coil.can_hold(), coil.bus_ok(), coil.holds_for(q[2]), PGM.bus.enabled, PGM.bus.tripped, PGM.mains.on, CSM.rules.virtual_controller, CSM.rules.sensors_required, String(coil.group)])
	coil.set_enabled(false)
	var run5b := TrafficRun.new()
	for v in q:
		run5b.watch(v, func(c: C_RoadVehicle) -> bool: return _on_track(c, a2))
	await CSM.run_for(40.0, speed, run5b, func() -> bool: return run5b.all_reached())
	print("  разъезд (%s): %s" % [label, run5b.summary()])
	check("катушку выключили: очередь разъехалась без аварии (%s)" % label, run5b.crashes == 0 and run5b.all_reached())
	await _clear()


func _ready() -> void:
	var saved := CSM.rules.duplicate()
	var saved_power := [PGM.bus.enabled, PGM.bus.tripped, PGM.mains.on, PGM.rules.supply_required]
	_power_on()

	print("== 1. Догон стоящей у конца дороги")
	_digital()
	var r1 := await _chase()
	print("  цифровой: ", r1.summary())
	check("цифровой режим: аварий нет", r1.crashes == 0)
	check("догоняющая доехала до конца и встала за стоящей", r1.all_reached())
	await _clear()
	_analog()
	var r1a := await _chase()
	print("  аналоговый: ", r1a.summary())
	check("аналоговый режим: харнесс видит аварию (машины слепые)", r1a.crashes >= 1)
	await _clear()

	print("== 2. Выезд из кармана при быстрой машине на главной")
	_digital()
	var bay := piece(BAY, Vector3.ZERO)
	await _settle()
	var length := ((bay.get_comp(C_Path) as C_Path).routes[0] as Curve3D).get_baked_length()
	var feeder := piece(ROAD, Vector3(0, 0, length * 0.5 + 10.0))   # все куски центрированы по своей середине: подъезд стыкуется с началом кармана (z=+L/2), выезд с его концом
	var exit_road := piece(ROAD, Vector3(0, 0, -(length * 0.5 + 10.0)))
	await _settle()
	for d in (bay.get_comp(C_RoadDevices) as C_RoadDevices).devices:
		d.set_enabled(false)   # стоп и привод остановки не нужны: проверяем слияние, а не остановку у платформы
	var bus := await _car(BUS)
	var fast := await _car(CAR)
	await _settle()
	bus.snap_to(bay, 1, 1.0, FWD)
	fast.snap_to(feeder, 0, 1.0, FWD)
	fast.speed = 10.0
	var run2 := TrafficRun.new()
	run2.watch(bus, func(v: C_RoadVehicle) -> bool: return _on_track(v, exit_road))
	run2.watch(fast, func(v: C_RoadVehicle) -> bool: return _on_track(v, exit_road))
	await CSM.run_for(45.0, SPEEDUP, run2, func() -> bool: return run2.all_reached())
	print("  ", run2.summary())
	check("аварий нет", run2.crashes == 0)
	check("обе машины проехали карман и дошли до выезда", run2.all_reached())
	if run2.crashes > 0 or not run2.all_reached():
		_diag("карман", [bus, fast])
	await _clear()

	print("== 3. Встречные на двусторонней дороге")
	_digital()
	var tw: Array[Entity] = []
	for i in 3:
		tw.append(piece(ROAD2, Vector3(0, 0, -20.0 * i)))
	var ca := await _car(CAR)
	var cb := await _car(CAR)
	await _settle()
	# правостороннее: полоса 1 («вперёд», в -Z), полоса 0 назад (в +Z); snap_to берёт направление у полосы
	ca.snap_to(tw[0], 1, 1.0, FWD)
	cb.snap_to(tw[2], 0, 1.0, BACK)
	var run3 := TrafficRun.new()
	run3.watch(ca, func(v: C_RoadVehicle) -> bool: return _on_track(v, tw[2]))
	run3.watch(cb, func(v: C_RoadVehicle) -> bool: return _on_track(v, tw[0]))
	await CSM.run_for(40.0, SPEEDUP, run3, func() -> bool: return run3.all_reached())
	print("  ", run3.summary())
	check("встречные по своим полосам разъехались без аварии", run3.crashes == 0)
	check("обе доехали до противоположного куска", run3.all_reached())
	if run3.crashes > 0 or not run3.all_reached():
		_diag("двусторонняя", [ca, cb])
	await _clear()

	print("== 4. Развилка")
	_digital()
	var fk := piece(FORK, Vector3.ZERO)
	await _settle()
	var flen := ((fk.get_comp(C_Path) as C_Path).routes[0] as Curve3D).get_baked_length()
	var out := piece(ROAD, Vector3(0, 0, -(flen * 0.5 + 10.0)))
	await _settle()
	var s1 := await _car(CAR)
	var s2 := await _car(CAR)
	var br := await _car(CAR)
	await _settle()
	# начало развилки общее для маршрутов: машины разнесены по длине, чтобы не стоять друг в друге
	br.snap_to(fk, 1, 1.0, FWD)
	s2.snap_to(fk, 0, 9.0, FWD)
	s1.snap_to(fk, 0, 17.0, FWD)
	check("машина на ответвлении видит ведущую на прямой (маршруты рядом)", br.plan_constraints().min_of_tag(&"follow") < INF)
	var run4 := TrafficRun.new()
	run4.watch(s1, func(v: C_RoadVehicle) -> bool: return _on_track(v, out))
	run4.watch(s2, func(v: C_RoadVehicle) -> bool: return _on_track(v, out))
	await CSM.run_for(40.0, SPEEDUP, run4, func() -> bool: return run4.all_reached())
	print("  ", run4.summary())
	check("колонна по прямой и машина по ответвлению: аварий нет", run4.crashes == 0)
	check("обе машины по прямой дошли до выезда за развилкой", run4.all_reached())
	check("машина на ответвлении проехала свой маршрут", run4.distance_of(br) > 5.0)
	if run4.crashes > 0 or not run4.all_reached() or run4.distance_of(br) <= 5.0:
		_diag("развилка", [s1, s2, br])
	await _clear()

	print("== 5. Очередь на стоп-секции")
	await _queue("обычная скорость", 1.0, true)
	await _queue("ускорение %d" % int(SPEEDUP), SPEEDUP, false)

	print("== 6. «Реалистичный» с цифровым контроллером")
	_analog()
	var dig := piece(DIG, Vector3(100, 0, 0))
	await _settle()
	var r6 := await _chase()
	print("  ", r6.summary())
	check("с запитанным цифровым контроллером та же ситуация без аварии", r6.crashes == 0 and r6.all_reached())
	await _clear()
	if is_instance_valid(dig):
		dig.queue_free()

	CSM.apply_rules(saved)
	PGM.bus.enabled = saved_power[0]
	PGM.bus.tripped = saved_power[1]
	PGM.mains.on = saved_power[2]
	PGM.rules.supply_required = saved_power[3]
	print("ИТОГ: ", "OK" if _fails == 0 else "ОШИБОК %d" % _fails)
