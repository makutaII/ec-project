extends Node

# XX claude-car CS4c (новый файл, заменяет road_control_test)
## Тест навесов дороги (ATTN_28, этап CS4c). Запуск: tests/road_devices_test.tscn, F6, смотреть Output.
## Сценарии:
##   1) у каждого сегмента есть C_RoadDevices; готовые сборки: стоп, парковка, датчик (CS4a) и остановка 161930 (сенсор, перевод, стоп)
##   2) стоп (катушка): держит в точке навеса, выключенный отпускает; клик по лампе; без питания не держит
##   3) стоп с временем остановки: держит заданное время и отпускает сам
##   4) парковка, навешенная на обычный сегмент: держит до команды, потом отпускает, следующая встаёт снова
##   5) сенсор с флагом: автомобиль без флага не срабатывает, автобус срабатывает
##   6) остановка 161930 в сборе: автобус уходит в карман и стоит, легковая едет прямо; стрелка возвращается
##   7) замок развилки: в общей зоне у входа перекладка под машиной разрешена, в середине нет
##   8) сейв навесов
## Красных строк FAIL в Output быть не должно.

const ROAD_DIR := "res://data/roads/objects/"
const CAR_PATH := "res://data/cars/objects/car_red.tres"
const BUS_PATH := "res://data/cars/objects/car_bus.tres"
const MAX_FRAMES := 3600

var _fails := 0


func piece_xf(s: EntitySetting, xf: Transform3D) -> Entity:
	var e: Entity = EntityFactory.new().create_from_setting(s)
	add_child(e)
	e.global_transform = xf
	return e


func piece(s: EntitySetting, pos: Vector3) -> Entity:
	return piece_xf(s, Transform3D(Basis.IDENTITY, pos))


func clear() -> void:
	for c in get_children():
		c.free()
	await get_tree().physics_frame


func frames(n: int) -> void:
	for i in n:
		await get_tree().physics_frame


func wait_until(cond: Callable) -> bool:
	for i in MAX_FRAMES:
		if cond.call():
			return true
		await get_tree().physics_frame
	return cond.call()


func check(title: String, ok: bool) -> void:
	if not ok:
		_fails += 1
	print(("  OK    " if ok else "  FAIL  "), title)


func _car(s: EntitySetting, on: Entity, dist: float, dir := Vector3(0, 0, -1)) -> C_RoadVehicle:
	var car := piece(s, Vector3.ZERO)
	await frames(3)
	var v := car.get_comp(C_RoadVehicle) as C_RoadVehicle
	v.snap_to(on, 0, dist, dir)
	return v


func _host(e: Entity) -> C_RoadDevices:
	return e.get_comp(C_RoadDevices) as C_RoadDevices


func _clear_devices(h: C_RoadDevices) -> void:
	for d in h.devices.duplicate():
		h.remove_device(d)


## Концы маршрута r куска в мире: p0 начало, p1 конец, d0 направление в начале
func _ends(e: Entity, r: int) -> Dictionary:
	var pc := e.get_comp(C_Path) as C_Path
	var c: Curve3D = pc.routes[r] if not pc.routes.is_empty() else pc.curve
	var L := c.get_baked_length()
	var p0 := pc.path_node.to_global(c.sample_baked(0.0))
	var p1 := pc.path_node.to_global(c.sample_baked(L))
	return {"p0": p0, "p1": p1, "d0": (pc.path_node.to_global(c.sample_baked(0.5)) - p0).normalized()}


func _ready() -> void:
	var s20: EntitySetting = load(ROAD_DIR + "road_s20.tres")
	var stop_s: EntitySetting = load(ROAD_DIR + "road_stop_10.tres")
	var car_s: EntitySetting = load(CAR_PATH)
	var bus_s: EntitySetting = load(BUS_PATH)

	print("== 1. хозяин навесов и готовые сборки")
	var bare := piece(s20, Vector3(0, 0, 0))
	var e_stop := piece(stop_s, Vector3(20, 0, 0))
	var e_park := piece(load(ROAD_DIR + "road_parking_10.tres"), Vector3(40, 0, 0))
	var e_sens := piece(load(ROAD_DIR + "road_sensor_10.tres"), Vector3(60, 0, 0))
	var e_bus := piece_xf(load(ROAD_DIR + "road_busstop_r.tres"), Transform3D(Basis.IDENTITY, Vector3(80, 0, 0)))
	await frames(5)
	check("у обычного сегмента есть C_RoadDevices без навесов", _host(bare) != null and _host(bare).devices.is_empty())
	check("стоп-секция: один навес stop в середине куска (5 ю)", _host(e_stop).devices.size() == 1 and _host(e_stop).devices[0].kind == RoadDevice.KIND_STOP and absf(_host(e_stop).devices[0].s - 5.0) < 0.01)
	check("парковка: один навес parking", _host(e_park).devices.size() == 1 and _host(e_park).devices[0].kind == RoadDevice.KIND_PARKING)
	check("датчик: один навес sensor", _host(e_sens).devices.size() == 1 and _host(e_sens).devices[0].kind == RoadDevice.KIND_SENSOR)
	var kinds := []
	for d in _host(e_bus).devices:
		kinds.append(d.kind)
	check("остановка 161930 в сборе: сенсор, перевод, стоп (161673 + 161677 + 161675)", kinds == [RoadDevice.KIND_SENSOR, RoadDevice.KIND_DRIVE, RoadDevice.KIND_STOP])
	check("потребители шины: стоп и сенсор в сборе дают мощность, перевод и парковка в покое нет", _host(e_bus).bus_watts() > 0.0 and PGM.bus.consumers.has(_host(e_bus)))
	check("CSM отдаёт хозяина навесов по куску дороги", CSM.devices_of(e_stop) == _host(e_stop))
	check("у кусков с навесами есть лампы, у стопа и парковки лампа-рычаг на слое handles", e_stop.get_node_or_null("DeviceLamp0") != null
		and (e_stop.get_node("DeviceLever0") as Area3D).collision_layer == Global.active_layers([&"handles"]) and e_sens.get_node_or_null("DeviceLever0") == null)

	print("== 2. стоп: катушка, клик, питание")
	await clear()
	var a0 := piece(s20, Vector3(0, 0, 0))
	var a1 := piece(stop_s, Vector3(0, 0, -15))
	var a2 := piece(s20, Vector3(0, 0, -30))
	await frames(5)
	var stop_dev := _host(a1).devices[0]
	var v1 := await _car(car_s, a0, 1.0)
	var held := await wait_until(func(): return v1.mode == C_RoadVehicle.Mode.HALTED and v1.halt_reason == &"control")
	check("включённая катушка остановила машину носом у линии (z около -15)", held and absf(v1.entity.global_position.z - v1.body_length() * 0.5 + 15.0) < 0.6 and v1.state.track == a1)
	await frames(60)
	check("и держит её", v1.mode == C_RoadVehicle.Mode.HALTED)
	stop_dev.set_enabled(false)
	check("выключили катушку: машина поехала дальше", await wait_until(func(): return v1.state.has("track") and v1.state.track == a2))
	await clear()
	a0 = piece(s20, Vector3(0, 0, 0))
	a1 = piece(stop_s, Vector3(0, 0, -15))
	a2 = piece(s20, Vector3(0, 0, -30))
	await frames(5)
	stop_dev = _host(a1).devices[0]
	var press := {"collider": a1.get_node("DeviceLever0"), "consumed": false}
	_host(a1).on_lever_pressed(press)
	check("клик по лампе забран и переключил катушку", bool(press.consumed) and not stop_dev.enabled)
	var press2 := {"collider": a1, "consumed": false}
	_host(a1).on_lever_pressed(press2)
	check("клик не по лампе навесом не забирается", not bool(press2.consumed))
	stop_dev.set_enabled(true)
	PGM.bus.tripped = true
	var v2 := await _car(car_s, a0, 1.0)
	check("без питания шины стоп-секция не держит", await wait_until(func(): return v2.state.has("track") and v2.state.track == a2))
	PGM.bus.reset()

	print("== 3. стоп с временем остановки")
	await clear()
	var b0 := piece(s20, Vector3(0, 0, 0))
	var b1 := piece(s20, Vector3(0, 0, -20))
	await frames(5)
	var hb := _host(b1)
	var dwell := hb.add_device(RoadDevice.KIND_STOP)
	dwell.hold_time = 1.5
	dwell.s = 10.0
	var v3 := await _car(car_s, b0, 1.0)
	var parked := await wait_until(func(): return v3.mode == C_RoadVehicle.Mode.HALTED and v3.halt_reason == &"control")
	check("стоп на обычном сегменте остановил машину в точке навеса (нос в 10 ю от начала)", parked and absf(float(v3.state.dist) + v3.body_length() * 0.5 - 10.0) < 0.3)
	var t0 := Engine.get_physics_frames()   # время игры, а не часы: прогон может быть ускоренным
	var left := await wait_until(func(): return v3.mode == C_RoadVehicle.Mode.DRIVING)
	var waited := float(Engine.get_physics_frames() - t0) / Engine.physics_ticks_per_second
	check("через время остановки отпустил сам (около 1.5 с)", left and waited > 1.0 and waited < 3.5)
	await frames(60)
	check("и машина не встала снова на том же месте", v3.mode == C_RoadVehicle.Mode.DRIVING and float(v3.state.dist) > 8.5 or v3.state.track != b1)

	print("== 3а. линия в начале куска и направление стопа")
	await clear()
	var n0 := piece(s20, Vector3(0, 0, 0))
	var n1 := piece(s20, Vector3(0, 0, -20))
	var n2 := piece(s20, Vector3(0, 0, -40))
	await frames(5)
	var near := _host(n1).add_device(RoadDevice.KIND_STOP)
	near.s = 1.0
	near.hold_time = 1.5
	var n_v := await _car(car_s, n0, 1.0)
	near.s = 1.0 if int(n_v.state.dir) > 0 else 19.0   # 1 ю от въезда при любом направлении кривой
	var n_held := await wait_until(func(): return n_v.mode == C_RoadVehicle.Mode.HALTED and n_v.halt_reason == &"control")
	check("центр на предыдущем куске, нос в 1 ю за стыком", n_held and n_v.state.track == n0 and absf(n_v.entity.global_position.z - n_v.body_length() * 0.5 + 11.0) < 0.3)
	check("отпустил по времени и не поймал снова", await wait_until(func(): return n_v.state.has("track") and n_v.state.track == n2))
	await clear()
	n0 = piece(s20, Vector3(0, 0, 0))
	n1 = piece(s20, Vector3(0, 0, -20))
	n2 = piece(s20, Vector3(0, 0, -40))
	await frames(5)
	var one := _host(n1).add_device(RoadDevice.KIND_STOP)
	one.s = 10.0
	var o_v := await _car(car_s, n0, 1.0)
	one.heading = -int(o_v.state.dir)
	check("стоп чужого направления машину не держит", await wait_until(func(): return o_v.state.has("track") and o_v.state.track == n2))
	one.heading = int(o_v.state.dir)
	var back := RoadDevice.make(RoadDevice.KIND_STOP, one.to_dict())
	check("направление сохраняется", back.heading == one.heading)
	var o_v2 := await _car(car_s, n0, 1.0)
	check("стоп своего направления держит", await wait_until(func(): return o_v2.mode == C_RoadVehicle.Mode.HALTED and o_v2.halt_reason == &"control"))

	print("== 4. парковка на обычном сегменте")
	await clear()
	var c0 := piece(s20, Vector3(0, 0, 0))
	var c1 := piece(s20, Vector3(0, 0, -20))
	var c2 := piece(s20, Vector3(0, 0, -40))
	await frames(5)
	var park := _host(c1).add_device(RoadDevice.KIND_PARKING)
	park.s = 10.0
	var p1 := await _car(car_s, c0, 1.0)
	var parked1 := await wait_until(func(): return p1.mode == C_RoadVehicle.Mode.HALTED and p1.halt_reason == &"control")
	check("парковка держит машину носом у линии", parked1 and absf(float(p1.state.dist) + p1.body_length() * 0.5 - 10.0) < 0.3)
	await frames(120)
	check("и стоит, пока нет импульса", p1.mode == C_RoadVehicle.Mode.HALTED)
	check("импульс «поехали» принят (шина есть)", park.release())
	check("машина уехала", await wait_until(func(): return p1.state.has("track") and p1.state.track == c2))
	var p2 := await _car(car_s, c0, 1.0)
	check("следующая машина встала на той же парковке", await wait_until(func(): return p2.mode == C_RoadVehicle.Mode.HALTED and p2.halt_reason == &"control"))

	print("== 5. сенсор с флагом")
	await clear()
	var d0 := piece(s20, Vector3(0, 0, 0))
	var d1 := piece(s20, Vector3(0, 0, -20))
	var d2 := piece(s20, Vector3(0, 0, -40))
	await frames(5)
	var sens := _host(d1).add_device(RoadDevice.KIND_SENSOR)
	sens.s = 10.0
	sens.flag = &"bus"
	var red := await _car(car_s, d0, 1.0)
	var red_seen := false
	for i in 600:
		if sens.occupied:
			red_seen = true
		if red.state.has("track") and red.state.track == d2:
			break
		await get_tree().physics_frame
	check("легковая без флага сенсор bus не срабатывает", not red_seen)
	var red_has := red.has_flag(&"bus")
	red.entity.free()
	var bus := await _car(bus_s, d0, 1.0)
	var bus_seen := await wait_until(func(): return sens.occupied)
	check("автобус с флагом bus: сенсор занят и определил флаг", bus_seen and sens.detected.contains("bus"))
	check("у автобуса флаг bus есть, у легковой нет", bus.has_flag(&"bus") and not red_has)

	print("== 6. остановка 161930 в сборе")
	await clear()
	var bs := piece_xf(load(ROAD_DIR + "road_busstop_r.tres"), Transform3D(Basis.IDENTITY, Vector3.ZERO))
	await frames(5)
	var bpc := bs.get_comp(C_Path) as C_Path
	var bsw := bs.get_comp(C_Switch) as C_Switch
	var ends := _ends(bs, 0)
	var dm: Vector3 = ends.d0
	var before := piece_xf(s20, Transform3D(Basis.looking_at(dm, Vector3.UP), ends.p0 - dm * 10.0))
	var after := piece_xf(s20, Transform3D(Basis.looking_at(dm, Vector3.UP), ends.p1 + dm * 10.0))
	await frames(5)
	var bv := await _car(bus_s, before, 3.0, dm)
	var bay_halt := await wait_until(func(): return bv.mode == C_RoadVehicle.Mode.HALTED and bv.halt_reason == &"control" and bv.state.track == bs)
	check("автобус с флагом ушёл в карман: перевод сработал, маршрут 1", bay_halt and bsw.route == 1)
	check("и встал в точке стопа (нос в 31.6 ю по маршруту кармана)", absf(float(bv.state.dist) + bv.body_length() * 0.5 - 31.6) < 0.5)
	var out := await wait_until(func(): return bv.state.has("track") and bv.state.track == after)
	check("постояв (время остановки), автобус выехал на выход B", out)
	check("стрелка вернулась на маршрут 0, когда автобус уехал", await wait_until(func(): return bsw.route == 0))
	var rv := await _car(car_s, before, 3.0, dm)
	var rpass := await wait_until(func(): return rv.state.has("track") and rv.state.track == after)
	check("легковая без флага проехала остановку прямо, не заезжая в карман", rpass and bsw.route == 0)

	print("== 7. замок развилки в общей зоне")
	await clear()
	var lk := piece_xf(load(ROAD_DIR + "road_busstop_r.tres"), Transform3D(Basis.IDENTITY, Vector3.ZERO))
	await frames(5)
	_clear_devices(_host(lk))
	var lsw := lk.get_comp(C_Switch) as C_Switch
	var le := _ends(lk, 0)
	var ld: Vector3 = le.d0
	var lv := await _car(car_s, lk, 1.5, ld)
	check("общая зона: сигнал замка свободен (машина у входа, до 3.8 ю)", lsw.free_start > 3.0 and not lsw.is_occupied())
	check("перекладка под машиной в общей зоне разрешена", lsw.request(1, &"manual") and lsw.route == 1)
	lv.snap_to(lk, 0, 15.0, ld)
	check("в середине куска замок держит: перекладка отказывает", lsw.is_occupied() and not lsw.request(0, &"manual"))

	print("== 8. сейв навесов")
	await clear()
	var sv1 := piece(s20, Vector3.ZERO)
	await frames(5)
	var h1 := _host(sv1)
	var dsv := h1.add_device(RoadDevice.KIND_SENSOR)
	dsv.s = 7.5
	dsv.flag = &"bus"
	dsv.group = &"g7"
	var dst := h1.add_device(RoadDevice.KIND_STOP)
	dst.hold_time = 4.0
	var saved := h1.save_data()
	var sv2 := piece(s20, Vector3(40, 0, 0))
	await frames(5)
	_host(sv2).load_data(saved)
	var hd := _host(sv2).devices
	check("save_data: список навесов с comp_path", saved.has("comp_path") and (saved.devices as Array).size() == 2)
	check("load_data восстановил тип, положение, флаг, группу и время остановки", hd.size() == 2 and hd[0].kind == RoadDevice.KIND_SENSOR
		and absf(hd[0].s - 7.5) < 0.01 and hd[0].flag == &"bus" and hd[0].group == &"g7" and absf(hd[1].hold_time - 4.0) < 0.01)

	await clear()
	print("== Итого: %s" % ("всё прошло" if _fails == 0 else "провалено проверок: %d" % _fails))
