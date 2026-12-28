extends Node

# XX claude-car CS6 D4 (новый файл)
## Тест аккумулятора и зарядки (ATTN_28, D4). Запуск: tests/car_battery_test.tscn, F6, смотреть Output. FAIL быть не должно.
## Сценарии: 1) когда расход действует (правило `battery`, устройство или виртуальный); 2) расход при езде, садящийся аккумулятор, остановка при нуле, возобновление;
## 3) станция зарядки: заряжает стоящую с приёмником, не заряжает без приёмника и едущую быстро; 4) парковка с зарядкой; 5) сейв заряда.
## Раскладка: односторонняя прямая 42.5 ю для езды, 10 ю с навесом для зарядки. Тест возвращает правила как было.

const LONG_PATH := "res://data/roads/objects/road_s42_5.tres"
const SHORT_PATH := "res://data/roads/objects/road_s10.tres"
const PARKING_PATH := "res://data/roads/objects/road_parking_10.tres"
const CAR_PATH := "res://data/cars/objects/car_red.tres"

var _fails := 0


func check(title: String, ok: bool) -> void:
	if not ok:
		_fails += 1
	print(("  OK    " if ok else "  FAIL  "), title)


func spawn(path: String, pos: Vector3) -> Entity:
	var e: Entity = EntityFactory.new().create_from_setting(load(path))
	add_child(e)
	e.global_transform = Transform3D(Basis.IDENTITY, pos)
	return e


func frames(n: int) -> void:
	for i in n:
		await get_tree().physics_frame


func clear() -> void:
	for c in get_children():
		c.free()
	await get_tree().physics_frame


func new_car(pos: Vector3) -> C_RoadVehicle:
	var e := spawn(CAR_PATH, pos)
	await frames(3)
	return e.get_comp(C_RoadVehicle) as C_RoadVehicle


func _ready() -> void:
	var saved := CarRules.from_dict(CSM.rules.to_dict())
	CSM.apply_preset(CarPresets.REALISTIC)
	CSM.set_option(&"virtual_controller", true)   # шина запитана без прибора, защита и цифровая система включены
	CSM.set_option(&"end_of_road", int(CarRules.EndOfRoad.HALT))

	print("== 1. Когда расход действует")
	var road := spawn(LONG_PATH, Vector3.ZERO)
	var v := await new_car(Vector3(0, 20, 60))
	check("«Реалистичный», аккумулятора в паспорте нет: расхода нет", CSM.rules.battery and not v.battery_on() and v.charge() == 1.0 and absf(v.battery_speed_factor() - 1.0) < 0.001)
	v.add_device(&"battery")
	check("с устройством расход есть", v.battery_on())
	CSM.set_option(&"battery", false)
	check("правило выключено: расхода нет", not v.battery_on())
	CSM.set_option(&"battery", true)
	CSM.set_option(&"devices_required", false)
	var v_virtual := await new_car(Vector3(0, 20, 70))
	v_virtual.remove_device(&"decoder")
	check("устройства не обязательны: виртуальный аккумулятор есть", v_virtual.battery_on())
	CSM.set_option(&"devices_required", true)

	print("== 2. Езда, разряд, возобновление")
	v.set_device_param(&"battery", &"capacity", 10.0)   # предел паспорта снизу 10 с
	v.set_device_param(&"battery", &"drain", 3.0)
	v.set_charge(1.0)
	v.snap_to(road, 0, 1.0, Vector3.FORWARD)
	await frames(180)   # 3 с
	check("за 3 с езды заряд упал (%.2f)" % v.charge(), v.charge() < 0.8 and v.charge() > 0.2)
	v.set_charge(0.10)
	var slow := v.max_speed()
	check("при заряде 10 %% предел скорости снижен (%.1f из %.1f)" % [slow, v._config().max_speed], slow < v._config().max_speed * 0.8 and slow > 0.0)
	v.snap_to(road, 0, 1.0, Vector3.FORWARD)   # снова в начало: дальше конец дороги не мешает проверке
	v.set_charge(0.01)
	await frames(240)
	check("при нуле мотор отключён разрядом и машина стоит", v.motor_cut == &"battery" and v.speed < 0.05 and v.mode == C_RoadVehicle.Mode.DRIVING)
	check("предел скорости при нуле 0", v.max_speed() == 0.0)
	v.set_charge(0.5)
	await frames(120)
	check("после зарядки мотор снова тянет и машина едет", v.motor_on() and v.speed > 1.0)
	CSM.set_option(&"battery", false)
	v.set_charge(0.0)
	await frames(30)
	check("правило выключили: даже с нулевым зарядом едет (мотор без причины)", v.motor_on())
	CSM.set_option(&"battery", true)

	print("== 3. Станция зарядки")
	await clear()
	var short := spawn(SHORT_PATH, Vector3.ZERO)
	var host := short.get_comp(C_RoadDevices) as C_RoadDevices
	var hold := host.add_device(RoadDevice.KIND_STOP)   # стоп держит машину над станцией
	hold.s = 5.0
	var st := host.add_device(RoadDevice.KIND_CHARGER)
	st.s = 5.0
	st.power = 5.0
	var c := await new_car(Vector3(0, 20, 60))
	c.add_device(&"battery")
	c.set_charge(0.2)
	hold.s = st.s + c.body_length() * 0.5   # линия стопа по носу: центр встаёт над станцией
	c.snap_to(short, 0, 1.0, Vector3.FORWARD)
	for i in 600:
		if c.mode == C_RoadVehicle.Mode.HALTED and c.hold_device == hold:
			break
		await get_tree().physics_frame
	check("машина встала над станцией (стоп держит)", c.mode == C_RoadVehicle.Mode.HALTED and c.hold_device == hold)
	await frames(60)
	check("без приёмника зарядки станция не заряжает (%.2f)" % c.charge(), absf(c.charge() - 0.2) < 0.01 and not st.charging)
	c.add_device(&"charger_rx")
	await frames(60)
	check("с приёмником заряжает (%.2f)" % c.charge(), c.charge() > 0.3 and st.charging)
	st.set_enabled(false)
	var before := c.charge()
	await frames(40)
	check("выключенная станция не заряжает", absf(c.charge() - before) < 0.001)
	st.set_enabled(true)
	c.speed = 8.0
	before = c.charge()
	await frames(40)
	check("едущая быстрее порога не заряжается", absf(c.charge() - before) < 0.001)
	c.set_charge(1.0)
	c.speed = 0.0
	await frames(20)
	check("полный заряд не растёт сверх единицы", c.charge() == 1.0)

	print("== 4. Парковка с зарядкой")
	await clear()
	var park := spawn(PARKING_PATH, Vector3.ZERO)
	var ph := park.get_comp(C_RoadDevices) as C_RoadDevices
	var pd := ph.devices[0]
	pd.power = 5.0
	var pc := await new_car(Vector3(0, 20, 60))
	pc.add_device(&"battery")
	pc.add_device(&"charger_rx")
	pc.set_charge(0.2)
	pc.snap_to(park, 0, 1.0, Vector3.FORWARD)
	var held := false
	for i in 600:
		if pc.mode == C_RoadVehicle.Mode.HALTED and pc.hold_device == pd:
			held = true
			break
		await get_tree().physics_frame
	await frames(90)
	check("машина встала на парковке и заряжается (%.2f)" % pc.charge(), held and pc.charge() > 0.3 and pd.charging)

	print("== 5. Сейв")
	pc.set_charge(0.37)
	var data := pc.save_data()
	var other := await new_car(Vector3(0, 20, 80))
	other.add_device(&"battery")
	other.load_data(data)
	check("заряд сохраняется и загружается", absf(other.charge() - 0.37) < 0.001)

	CSM.apply_rules(saved)
	print("== Итого: %s" % ("всё прошло" if _fails == 0 else "провалено проверок: %d" % _fails))
