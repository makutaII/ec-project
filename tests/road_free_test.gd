extends Node

# XX claude-car CS6 D1 (новый файл)
## Тест ухода с дороги (ATTN_28, D1 и D7, правило end_of_road = COAST). Запуск: tests/road_free_test.tscn, F6, смотреть Output. FAIL быть не должно.
## Качения по инерции у машины нет (D7): вне провода её ведёт мотор, пока не упрётся, не упадёт или защита (emergency_timeout цифрового контроллера,
## здесь виртуальный) не отключит мотор; отключённый гасится редуктором.
## Сценарии: 1) HALT как раньше: стоит на краю; 2) COAST: у края не тормозит, едет прямо от мотора, на столе ниже дороги на высоту головки,
## защита через 1 с отключает мотор, редуктор останавливает; 3) разрыв провода 1 ю: машина ловит следующий кусок; 4) разрыв 2.5 ю: не ловит;
## 5) край стола: падает, снимается с дороги, сообщение; 10) стена: упирается, буксует, защита отключает мотор; 11) низкий предмет не замечает;
## 12) ящик толкает; 13) стоящую вне дороги машину толкает; 6) стол ниже конца дороги: падает на него и стоит на его высоте;
## 7) съезд с подъёма: уходит вверх по баллистике и приземляется на стол.
## Раскладка вдоль -Z: односторонняя прямая S20 (ось по z = 0, концы +10 и -10). Стол это StaticBody3D на слое ground. Тест возвращает правила как было.

const ROAD_PATH := "res://data/roads/objects/road_s20.tres"
const CAR_PATH := "res://data/cars/objects/car_red.tres"
const MAX_FRAMES := 3000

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


func table(z_from: float, z_to: float, top := 0.0) -> void:
	var b := StaticBody3D.new()
	b.collision_layer = Global.active_layers([&"ground"])
	b.collision_mask = 0
	var cs := CollisionShape3D.new()
	var sh := BoxShape3D.new()
	sh.size = Vector3(40.0, 1.0, absf(z_to - z_from))
	cs.shape = sh
	b.add_child(cs)
	add_child(b)
	b.global_position = Vector3(0.0, top - 0.5, (z_from + z_to) * 0.5)


## Стена на слое room поперёк хода: ширина 40, высота h, у z
func wall(z: float, h: float) -> void:
	var b := StaticBody3D.new()
	b.collision_layer = Global.active_layers([&"room"])
	b.collision_mask = 0
	var cs := CollisionShape3D.new()
	var sh := BoxShape3D.new()
	sh.size = Vector3(40.0, h, 1.0)
	cs.shape = sh
	b.add_child(cs)
	add_child(b)
	b.global_position = Vector3(0.0, h * 0.5, z)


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


## Машина на первой прямой у dist 2, лицом вдоль -Z
func start_car(road: Entity) -> C_RoadVehicle:
	var car := spawn(CAR_PATH, Vector3(0, 20, 60))
	await frames(3)
	var v := car.get_comp(C_RoadVehicle) as C_RoadVehicle
	v.snap_to(road, 0, 2.0, Vector3.FORWARD)
	return v


func _ready() -> void:
	var saved := CarRules.from_dict(CSM.rules.to_dict())

	print("== 1. HALT, как раньше")
	CSM.set_option(&"end_of_road", int(CarRules.EndOfRoad.HALT))
	table(30.0, -120.0)
	var road := spawn(ROAD_PATH, Vector3.ZERO)
	await frames(5)
	var v := await start_car(road)
	check("встала на краю", await wait_until(func(): return v.mode == C_RoadVehicle.Mode.HALTED and v.halt_reason == &"end"))
	check("у самого края (z около -10)", absf(v.entity.global_position.z + 10.0) < 0.4)

	print("== 2. COAST: едет от мотора, защита отключает")
	CSM.set_option(&"end_of_road", int(CarRules.EndOfRoad.COAST))
	CSM.set_option(&"virtual_controller", true)   # защита есть (D7): мотор снимается через emergency_timeout
	CSM.set_option(&"emergency_timeout", 1.0)
	await clear()
	table(30.0, -120.0)
	road = spawn(ROAD_PATH, Vector3.ZERO)
	await frames(5)
	v = await start_car(road)
	var y_road := v.entity.global_position.y
	var was_free := false
	var saved_on_road := true
	var free_speed := 0.0
	for i in MAX_FRAMES:
		if v.mode == C_RoadVehicle.Mode.FREE:
			if not was_free:
				free_speed = v.speed
				saved_on_road = bool(v.save_data().on_road)
			was_free = true
		elif was_free:
			break
		await get_tree().physics_frame
	check("сошла с провода у края и покатилась (скорость %.1f)" % free_speed, was_free and free_speed > 5.0)
	check("в сейве катящаяся не помечена как стоящая на дороге", not saved_on_road)
	check("остановилась от трения вне дороги", v.mode == C_RoadVehicle.Mode.OFF_ROAD and v.speed == 0.0)
	var z := v.entity.global_position.z
	var drag := v._config().motor_drag
	var want := -10.0 - (free_speed * 1.0 + free_speed * free_speed / (2.0 * drag))   # секунда тяги, затем редуктор
	check("мотор отключён защитой: %s" % String(v.motor_cut), v.motor_cut == &"protection")
	check("прошла по касательной: x около 0, z около %.1f (получилось %.1f)" % [want, z], absf(v.entity.global_position.x) < 0.3 and absf(z - want) < 4.0)
	var y_table := v.entity.global_position.y
	check("на столе колёса на его высоте: y = %.2f (стол на 0, на дороге было %.2f)" % [y_table, y_road], absf(y_table) < 0.03 and y_road > y_table)

	print("== 3. Разрыв провода 1 ю")
	await clear()
	table(30.0, -120.0)
	road = spawn(ROAD_PATH, Vector3.ZERO)
	var next := spawn(ROAD_PATH, Vector3(0, 0, -21.0))   # зазор 1 ю между концами (z -10 и -11)
	await frames(5)
	v = await start_car(road)
	var saw_free := false
	var caught := false
	for i in MAX_FRAMES:
		if v.mode == C_RoadVehicle.Mode.FREE:
			saw_free = true
		if v.state.has("track") and v.state.track == next:
			caught = true
			break
		await get_tree().physics_frame
	check("через разрыв машина шла без провода и поймала следующий кусок", saw_free and caught)
	check("скорость при ловле сохранена", caught and v.speed > 5.0)

	print("== 4. Разрыв 2.5 ю")
	await clear()
	table(30.0, -120.0)
	road = spawn(ROAD_PATH, Vector3.ZERO)
	next = spawn(ROAD_PATH, Vector3(0, 0, -22.5))
	await frames(5)
	v = await start_car(road)
	caught = false
	for i in MAX_FRAMES:
		if v.state.has("track") and v.state.track == next:
			caught = true
			break
		if v.mode == C_RoadVehicle.Mode.OFF_ROAD:
			break
		await get_tree().physics_frame
	check("слишком большой разрыв: провод не пойман, машина остановилась вне дороги", not caught and v.mode == C_RoadVehicle.Mode.OFF_ROAD)

	print("== 5. Край стола")
	await clear()
	table(30.0, -15.0)   # стол кончается через 5 ю после края дороги
	road = spawn(ROAD_PATH, Vector3.ZERO)
	await frames(5)
	v = await start_car(road)
	var fell := await wait_until(func(): return v.mode == C_RoadVehicle.Mode.OFF_ROAD and v.entity.global_position.y < -20.0)
	check("упала со стола и снята с дороги", fell)

	print("== 6. Стол ниже конца дороги")
	await clear()
	table(30.0, -120.0, -3.0)
	road = spawn(ROAD_PATH, Vector3.ZERO)
	await frames(5)
	v = await start_car(road)
	y_road = v.entity.global_position.y
	await wait_until(func(): return v.mode == C_RoadVehicle.Mode.OFF_ROAD)
	var y_end := v.entity.global_position.y
	check("упала на стол и встала на его высоте (получилось %.2f, ждали -3.00)" % y_end, v.mode == C_RoadVehicle.Mode.OFF_ROAD and absf(y_end + 3.0) < 0.05)

	print("== 7. Съезд с подъёма")
	await clear()
	table(30.0, -120.0, -1.0)
	var ramp := spawn(ROAD_PATH, Vector3.ZERO)
	ramp.global_basis = Basis(Vector3.RIGHT, deg_to_rad(15.0))   # конец дороги (z = -10) поднят: ход идёт вверх
	await frames(5)
	v = await start_car(ramp)
	var max_y := -INF
	var took_off := false
	for i in MAX_FRAMES:
		max_y = maxf(max_y, v.entity.global_position.y)
		if v.mode == C_RoadVehicle.Mode.FREE:
			took_off = true
		elif took_off:
			break
		await get_tree().physics_frame
	check("ушла с подъёма вверх (макс. высота %.2f)" % max_y, took_off and max_y > 1.0)
	check("приземлилась на стол и встала на нём", v.mode == C_RoadVehicle.Mode.OFF_ROAD and absf(v.entity.global_position.y + 1.0) < 0.05)

	print("== 7б. Гравитация как у вагона")
	check("падение подчиняется вертикальному масштабу вагона (%.0f ю/с²)" % CarTuning.v(&"fall_gravity"), absf(CarTuning.code_default(&"fall_gravity") - 9.8 * RailPhysics.VERTICAL_SCALE) < 0.01)

	print("== 8. Кувырок при падении")
	await clear()
	table(30.0, -120.0, -3.0)
	road = spawn(ROAD_PATH, Vector3.ZERO)
	await frames(5)
	v = await start_car(road)
	await wait_until(func(): return v.mode == C_RoadVehicle.Mode.OFF_ROAD)
	check("небольшое падение: на колёса, не перевернулась", not v.flipped and v.entity.global_basis.y.y > 0.95)
	await clear()
	table(30.0, -120.0, -40.0)
	road = spawn(ROAD_PATH, Vector3.ZERO)
	await frames(5)
	v = await start_car(road)
	await wait_until(func(): return v.mode == C_RoadVehicle.Mode.OFF_ROAD)
	var up := v.entity.global_basis.y.y
	check("падение с 40 ю: поза согласована с флагом (flipped %s, верх кузова y %.2f)" % [v.flipped, up], (v.flipped and up < -0.95) or (not v.flipped and up > 0.95))
	if v.flipped:
		v.on_component_added(C_Drag)
		check("взятая в руки перестаёт быть перевёрнутой", not v.flipped)

	print("== 9. Без защиты мотор тянет без остановки")
	CSM.set_option(&"virtual_controller", false)
	await clear()
	table(30.0, -400.0)
	road = spawn(ROAD_PATH, Vector3.ZERO)
	await frames(5)
	v = await start_car(road)
	await wait_until(func(): return v.mode == C_RoadVehicle.Mode.FREE)
	await frames(180)   # три секунды вне провода
	check("через 3 с вне провода мотор всё ещё тянет, скорость паспортная (%.1f)" % v.speed, v.mode == C_RoadVehicle.Mode.FREE and v.motor_on() and v.speed > v._config().max_speed - 0.5)
	check("колёса крутятся", v.wheel_speed() > 5.0)

	print("== 10. Препятствие: упирается и буксует, защита отключает мотор")
	CSM.set_option(&"virtual_controller", true)
	CSM.set_option(&"emergency_timeout", 3.0)
	await clear()
	table(30.0, -120.0)
	wall(-30.0, 5.0)
	road = spawn(ROAD_PATH, Vector3.ZERO)
	await frames(5)
	v = await start_car(road)
	await wait_until(func(): return v.mode == C_RoadVehicle.Mode.FREE)
	await wait_until(func(): return v._stalled)
	var zc := v.entity.global_position.z
	var half := v._config().length * 0.5
	var face := -30.0 + 0.5   # стена толщиной 1 на z = -30: ближняя грань на -29.5
	check("упёрлась в стену: передок у грани z = %.1f (центр %.2f)" % [face, zc], v.mode == C_RoadVehicle.Mode.FREE and zc > face + half - 0.4 and zc < face + half + 0.4)
	check("мотор тянет, скорость нуль, колёса буксуют (%.1f)" % v.wheel_speed(), v.motor_on() and v.speed == 0.0 and v.wheel_speed() > 5.0)
	await wait_until(func(): return v.mode == C_RoadVehicle.Mode.OFF_ROAD)
	check("защита отключила мотор, машина стоит у стены", v.motor_cut == &"protection" and v.entity.global_position.z > face + half - 0.4)

	print("== 11. Низкий предмет не замечает")
	await clear()
	table(30.0, -120.0)
	wall(-30.0, 0.3)
	road = spawn(ROAD_PATH, Vector3.ZERO)
	await frames(5)
	v = await start_car(road)
	await wait_until(func(): return v.mode == C_RoadVehicle.Mode.OFF_ROAD)
	check("ниже PROBE_LIFT предмет проезжает (остановилась на z = %.1f)" % v.entity.global_position.z, v.entity.global_position.z < -40.0)

	print("== 12. Толкание предмета")
	await clear()
	table(30.0, -120.0)
	var crate := RigidBody3D.new()
	crate.mass = 0.5
	crate.linear_damp = 1.0
	crate.collision_layer = Global.active_layers([&"trains"])
	crate.collision_mask = Global.active_layers([&"ground"])
	var cs := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(3.0, 3.0, 3.0)
	cs.shape = box
	crate.add_child(cs)
	add_child(crate)
	crate.global_position = Vector3(0.0, 1.6, -25.0)
	road = spawn(ROAD_PATH, Vector3.ZERO)
	await frames(5)
	v = await start_car(road)
	await wait_until(func(): return v.mode == C_RoadVehicle.Mode.FREE)
	await frames(240)
	check("ящик сдвинут вперёд (z = %.1f)" % crate.global_position.z, crate.global_position.z < -28.0)
	check("машина не прошла сквозь ящик", v.entity.global_position.z > crate.global_position.z)

	print("== 13. Толкание машины")
	await clear()
	table(30.0, -120.0)
	road = spawn(ROAD_PATH, Vector3.ZERO)
	var other := spawn(CAR_PATH, Vector3(0.0, 0.0, -25.0))
	await frames(5)
	var ov := other.get_comp(C_RoadVehicle) as C_RoadVehicle
	v = await start_car(road)
	await wait_until(func(): return v.mode == C_RoadVehicle.Mode.FREE)
	await frames(240)
	var oz := other.global_position.z
	check("стоящая вне дороги машина сдвинута (z = %.1f)" % oz, oz < -27.0)
	check("толкающая не прошла сквозь (разница центров %.1f)" % (v.entity.global_position.z - oz), v.entity.global_position.z - oz > v._config().length * 0.8)

	print("== 14. Толкание машины, повёрнутой поперёк: упор по корпусу")
	await clear()
	table(30.0, -120.0)
	road = spawn(ROAD_PATH, Vector3.ZERO)
	other = spawn(CAR_PATH, Vector3(0.0, 0.0, -25.0))
	other.global_basis = Basis(Vector3.UP, PI * 0.5)   # стоит боком к ходу
	await frames(5)
	v = await start_car(road)
	await wait_until(func(): return v.mode == C_RoadVehicle.Mode.FREE)
	await frames(240)
	oz = other.global_position.z
	var cfm := v._config()
	var gap := v.entity.global_position.z - oz   # расстояние между центрами
	var want_gap := cfm.length * 0.5 + cfm.width * 0.5   # передок упирается в борт: полудлина толкающей плюс полуширина боком стоящей
	check("боком стоящую толкает по борту: центры в %.2f ю, ждали около %.2f (по длинам было бы %.2f)" % [gap, want_gap, cfm.length], absf(gap - want_gap) < 0.45)

	print("== 15. Толкаемая машина видит стену перед собой")
	await clear()
	table(30.0, -120.0)
	wall(-34.0, 5.0)
	road = spawn(ROAD_PATH, Vector3.ZERO)
	other = spawn(CAR_PATH, Vector3(0.0, 0.0, -25.0))
	await frames(5)
	v = await start_car(road)
	await wait_until(func(): return v.mode == C_RoadVehicle.Mode.FREE)
	await frames(360)
	check("толкаемая упёрлась в стену и дальше не прошла (z = %.1f)" % other.global_position.z, other.global_position.z > -34.0 + cfm.length * 0.5 - 0.5)
	check("толкающая упёрлась в неё и буксует", v._stalled and v.wheel_speed() > 5.0)

	CSM.apply_rules(saved)
	print("== Итого: %s" % ("всё прошло" if _fails == 0 else "провалено проверок: %d" % _fails))
