extends Node

# XX claude-car C2 (новый файл)
## Тест модели ограничений (ATTN_28 CS6, C2). Запуск: tests/constraint_test.tscn, F6, смотреть Output. FAIL быть не должно.
## Сценарии: 1) формулы `Constraint` и набор `ConstraintSet`; 2) сверка модели с прежним расчётом `_plan_speed_legacy` на случайных расстановках:
## цепочка кусков с навесом, контроль дистанции включён и выключен, слияние на кармане остановки; 3) вид ограничения: ведущий, обломок, конец дороги, ограничивающая метка в `why`;
## 4) снимок индекса: решение в тике читает снимок, вызов вне тика строит индекс заново; 5) флаг `crashed` записи индекса.

const ROAD_PATH := "res://data/roads/objects/road_s20.tres"
const STOP_PATH := "res://data/roads/objects/road_stop_10.tres"
const BAY_PATH := "res://data/roads/objects/road_busstop_l.tres"
const CAR_PATH := "res://data/cars/objects/car_red.tres"
const BUS_PATH := "res://data/cars/objects/car_bus.tres"
const FWD := Vector3(0, 0, -1)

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


## Сверка: модель ограничений и прежний расчёт по одному снимку индекса. Возвращает число расхождений
func _compare(vs: Array, label: String) -> int:
	CSM.traffic.rebuild(CSM.get_vehicles())
	var bad := 0
	for v in vs:
		var cv := v as C_RoadVehicle
		if cv.mode != C_RoadVehicle.Mode.DRIVING:
			continue
		var a := cv._plan_speed(true)
		var hold_a := cv._hold_s
		var b := cv._plan_speed_legacy()
		var hold_b := cv._hold_s
		if absf(a - b) > 0.001 or absf(hold_a - hold_b) > 0.001:
			bad += 1
			if bad <= 5:
				print("    расхождение (%s): модель %.4f, прежнее %.4f, точка остановки %.2f и %.2f, машина на %.2f скорость %.2f" % [label, a, b, hold_a, hold_b, float(cv.state.dist), cv.speed])
	return bad


func _free_all(nodes: Array) -> void:
	for n in nodes:
		var target: Node = (n as C_RoadVehicle).entity if n is C_RoadVehicle else n as Node   # у машины освобождаем сущность, не компонент
		if is_instance_valid(target):
			target.queue_free()
	await get_tree().process_frame
	await get_tree().process_frame


func _ready() -> void:
	var saved_keep := CSM.keep_distance

	print("== 1. Формулы и набор")
	var br := 12.0
	check("потолок в текущей точке равен пределу", is_equal_approx(Constraint.ceiling(6.0, 0.0, br, &"curve").speed, 6.0))
	check("потолок впереди: sqrt(v² + 2·b·d)", is_equal_approx(Constraint.ceiling(6.0, 5.0, br, &"ahead").speed, sqrt(36.0 + 2.0 * br * 5.0)))
	check("остановка: sqrt(2·b·d)", is_equal_approx(Constraint.stop(3.0, br, &"end").speed, sqrt(2.0 * br * 3.0)))
	check("остановка в нуле или за спиной: 0", Constraint.stop(0.0, br, &"end").speed == 0.0 and Constraint.stop(-2.0, br, &"end").speed == 0.0)
	check("ведущий совпадает с _safe_behind", is_equal_approx(Constraint.leader(4.0, 3.0, br, 5.0, &"follow").speed, C_RoadVehicle._safe_behind(4.0, 3.0, br)))
	check("виды: остановка STOP, зона ZONE, обломок OBSTACLE", Constraint.stop(1.0, br, &"end").kind == Constraint.Kind.STOP
		and Constraint.stop(1.0, br, &"merge", null, Constraint.Kind.ZONE).kind == Constraint.Kind.ZONE
		and Constraint.leader(0.0, 1.0, br, 1.0, &"follow", null, Constraint.Kind.OBSTACLE).kind_name() == "obstacle")
	var cs := ConstraintSet.new()
	check("пустой набор: ограничения нет", cs.limit() == INF and cs.binding() == null and cs.size() == 0)
	check("бесконечное ограничение в набор не кладётся", cs.add(Constraint.make(Constraint.Kind.EXTERNAL, INF, 0.0, &"x")) == null and cs.size() == 0)
	cs.add(Constraint.ceiling(10.0, 0.0, br, &"curve"))
	var lead_c := cs.add(Constraint.leader(2.0, 1.0, br, 4.0, &"follow"))
	cs.add(Constraint.stop(20.0, br, &"end"))
	check("предел набора это минимум", is_equal_approx(cs.limit(), lead_c.speed))
	check("сработавшее ограничение это ведущий", cs.binding() == lead_c and cs.binding().tag == &"follow")
	check("минимум по метке и по виду", is_equal_approx(cs.min_of_tag(&"curve"), 10.0) and is_equal_approx(cs.min_of_kinds([Constraint.Kind.LEADER]), lead_c.speed) and cs.min_of_tag(&"merge") == INF)

	print("== 2. Сверка с прежним расчётом")
	var road_a := piece(ROAD_PATH, Vector3.ZERO)
	var stop_b := piece(STOP_PATH, Vector3(0, 0, -20))
	var road_c := piece(ROAD_PATH, Vector3(0, 0, -30))
	await get_tree().physics_frame
	await get_tree().physics_frame
	var chain: Array = [road_a, stop_b, road_c]
	var lens: Array = [20.0, 10.0, 20.0]
	var cars: Array = []
	for i in 5:
		cars.append(await _spawn(CAR_PATH if i != 3 else BUS_PATH))
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	var bad := 0
	var trials := 0
	for keep in [true, false]:
		CSM.keep_distance = keep
		for t in 40:
			for c in cars:
				var cv := c as C_RoadVehicle
				var k := rng.randi_range(0, 2)
				var ok := cv.snap_to(chain[k], 0, rng.randf_range(0.2, float(lens[k]) - 0.2), FWD)
				if not ok:
					cv.mode = C_RoadVehicle.Mode.OFF_ROAD
				cv.speed = rng.randf_range(0.0, 10.0)
			bad += _compare(cars, "цепочка")
			trials += 1
	check("цепочка кусков с навесом: модель совпала с прежним расчётом на %d расстановках" % trials, bad == 0)
	# ряд впритык: контроль дистанции даёт ограничения на соседних кусках
	CSM.keep_distance = true
	var tight := 0
	for t in 20:
		var base := rng.randf_range(0.5, 16.0)
		for i in cars.size():
			var cv := cars[i] as C_RoadVehicle
			var p := base + 3.0 * i
			if p < 19.5:
				cv.snap_to(road_a, 0, p, FWD)
			else:
				cv.snap_to(stop_b, 0, maxf(p - 20.0, 0.3), FWD)
			cv.speed = rng.randf_range(0.0, 10.0)
		tight += _compare(cars, "впритык")
	check("машины вплотную через границу кусков: модель совпала", tight == 0)
	await _free_all(cars + chain)

	var bay := piece(BAY_PATH, Vector3.ZERO)
	await get_tree().physics_frame
	await get_tree().physics_frame
	(bay.get_comp(C_RoadDevices) as C_RoadDevices).tick(0.0, [])
	var m: Dictionary = (bay.get_comp(C_Path) as C_Path).merges[0]
	var bay_cars: Array = []
	for i in 4:
		bay_cars.append(await _spawn(BUS_PATH if i % 2 == 0 else CAR_PATH))
	var bad_bay := 0
	var bay_trials := 0
	for keep in [true, false]:
		CSM.keep_distance = keep
		for t in 50:
			for i in bay_cars.size():
				var cv := bay_cars[i] as C_RoadVehicle
				var on_branch := i % 2 == 0
				var d := rng.randf_range(float(m.r_from) - 6.0, float(m.r_to) + 2.0) if on_branch else rng.randf_range(float(m.m_from) - 12.0, float(m.m_to) + 2.0)
				if not cv.snap_to(bay, 1 if on_branch else 0, maxf(d, 0.2), FWD):
					cv.mode = C_RoadVehicle.Mode.OFF_ROAD
				cv.speed = rng.randf_range(0.0, 8.0)
			bad_bay += _compare(bay_cars, "карман")
			bay_trials += 1
	check("слияние на кармане: модель совпала с прежним расчётом на %d расстановках" % bay_trials, bad_bay == 0)
	await _free_all(bay_cars + [bay])

	print("== 3. Вид ограничения")
	CSM.keep_distance = true
	var road := piece(ROAD_PATH, Vector3.ZERO)
	var road_b := piece(ROAD_PATH, Vector3(0, 0, -20))
	await get_tree().physics_frame
	await get_tree().physics_frame
	var lead := await _spawn(CAR_PATH)
	var back := await _spawn(CAR_PATH)
	lead.snap_to(road, 0, 14.0, FWD)
	back.snap_to(road, 0, 8.0, FWD)
	lead.speed = 4.0
	back.speed = 2.0
	var c1 := back.plan_constraints()
	check("за едущей машиной сработал ведущий", c1.binding() != null and c1.binding().kind == Constraint.Kind.LEADER and c1.binding().source == lead)
	back._plan_speed()
	check("в why: by follow, kind leader", String(back.why.get("by", "")) == "follow" and String(back.why.get("kind", "")) == "leader")
	lead.mode = C_RoadVehicle.Mode.CRASHED
	lead.speed = 0.0
	var c2 := back.plan_constraints()
	check("стоящая в аварии машина это обломок (вид OBSTACLE)", c2.binding() != null and c2.binding().kind == Constraint.Kind.OBSTACLE)
	check("обломок тормозит не мягче стоящего ведущего: sqrt(2·b·зазор)", c2.limit() <= c1.limit() + 0.001)
	lead.snap_to(road_b, 0, 19.0, FWD)
	lead.speed = 0.0
	back.snap_to(road, 0, 18.5, FWD)
	back.speed = 4.0
	var c3 := back.plan_constraints()
	var far_lead := false
	for c in c3.items:
		if c.tag == &"follow" and c.source == lead and c.dist > 1.5:
			far_lead = true   # до границы кусков 1.5 ю, ведущий дальше неё
	check("ведущий на следующем куске учтён по плану пути", far_lead)
	CSM.keep_distance = false
	back.speed = 6.0
	var look_6 := back.look_distance()
	back.snap_to(road_b, 0, 20.0 - 0.6 * look_6, FWD)   # до конца дороги 0.6 дальности просмотра
	back.speed = 6.0
	var ahead_end := 20.0 - float(back.state.dist)
	var c4 := back.plan_constraints()
	var b4 := c4.binding()
	check("контроль дистанции выключен: ведущих нет", c4.min_of_kinds([Constraint.Kind.LEADER, Constraint.Kind.OBSTACLE]) == INF)
	check("впереди кончается дорога: сработала остановка у края (метка end)", b4 != null and b4.tag == &"end" and b4.kind == Constraint.Kind.STOP)
	check("расстояние до конца совпадает с остатком куска", b4 != null and absf(b4.dist - ahead_end) < 0.05)
	back._plan_speed()
	check("в why ahead это конец дороги, by end", float(back.why.get("ahead", -1.0)) >= 0.0 and String(back.why.get("by", "")) == "end")
	var line := C_RoadVehicle.snapshot_line(back.snapshot())
	check("строка снимка называет ограничение", line.contains("ограничивает: end"))

	print("== 4. Снимок индекса")
	CSM.keep_distance = true
	lead.mode = C_RoadVehicle.Mode.DRIVING
	lead.snap_to(road, 0, 14.0, FWD)
	back.snap_to(road, 0, 8.0, FWD)
	lead.speed = 4.0
	back.speed = 2.0
	CSM.traffic.rebuild(CSM.get_vehicles())
	var near := back.plan_constraints(true).min_of_tag(&"follow")
	lead.snap_to(road_b, 0, 15.0, FWD)
	lead.speed = 4.0
	var stale := back.plan_constraints(true).min_of_tag(&"follow")
	var fresh := back.plan_constraints(false).min_of_tag(&"follow")
	check("по снимку машина ведущего ещё на старом месте", is_equal_approx(near, stale))
	check("вызов вне тика строит индекс заново и видит новое место", absf(fresh - stale) > 0.01)

	print("== 5. Запись индекса")
	lead.snap_to(road, 0, 14.0, FWD)
	lead.mode = C_RoadVehicle.Mode.CRASHED
	var idx := TrafficIndex.new()
	idx.rebuild([lead, back])
	var e_lead := idx.nearest_ahead(road, 0, 10.0, 1.0, null, false)
	check("запись машины в аварии помечена crashed, скорость 0", e_lead != null and e_lead.crashed and not e_lead.moving and e_lead.speed == 0.0)
	var e_back := idx.nearest_behind(road, 0, 10.0, 1.0)
	check("едущая машина не помечена", e_back != null and not e_back.crashed)

	CSM.keep_distance = saved_keep
	print("ИТОГ: ", "OK" if _fails == 0 else "ОШИБОК %d" % _fails)
