extends Node

# XX claude-car C2 (новый файл), C6 (сверка с прежним расчётом удалена вместе с ним)
## Тест модели ограничений (ATTN_28 CS6, C2). Запуск: tests/constraint_test.tscn, F6, смотреть Output. FAIL быть не должно.
## Сценарии: 1) формулы `Constraint` и набор `ConstraintSet`; 2) вид ограничения: ведущий, обломок, конец дороги, ограничивающая метка в `why`;
## 3) снимок индекса: решение в тике читает снимок, вызов вне тика строит индекс заново; 4) флаг `crashed` записи индекса.

const ROAD_PATH := "res://data/roads/objects/road_s20.tres"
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


func _ready() -> void:
	var saved_keep := CSM.keep_distance

	print("== 1. Формулы и набор")
	var br := 12.0
	check("потолок в текущей точке равен пределу", is_equal_approx(Constraint.ceiling(6.0, 0.0, br, &"curve").speed, 6.0))
	check("потолок впереди: sqrt(v² + 2·b·d)", is_equal_approx(Constraint.ceiling(6.0, 5.0, br, &"ahead").speed, sqrt(36.0 + 2.0 * br * 5.0)))
	check("остановка: sqrt(2·b·d)", is_equal_approx(Constraint.stop(3.0, br, &"end").speed, sqrt(2.0 * br * 3.0)))
	check("остановка в нуле или за спиной: 0", Constraint.stop(0.0, br, &"end").speed == 0.0 and Constraint.stop(-2.0, br, &"end").speed == 0.0)
	check("ведущий совпадает с safe_behind", is_equal_approx(Constraint.leader(4.0, 3.0, br, 5.0, &"follow").speed, Constraint.safe_behind(4.0, 3.0, br)))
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

	print("== 2. Вид ограничения")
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

	print("== 3. Снимок индекса")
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

	print("== 4. Запись индекса")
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
