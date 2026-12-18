extends Node

# XX claude-car C4 (новый файл)
## Тест групп аварий (ATTN_28 CS6, C4). Запуск: tests/crash_group_test.tscn, F6, смотреть Output. FAIL быть не должно.
## Сценарии: 1) удар в обломок входит в группу аварии: одно событие `crashed`, одно `crash_count`, присоединение через `crash_joined`; 2) группа закрывается, когда машин в аварии не осталось;
## 3) виновник по очерёдности: боковой удар (виновна та, чьим носом пробит бок другой, хотя она медленнее), обломок не виноват, результат не зависит от порядка пары.

const ROAD_PATH := "res://data/roads/objects/road_s20.tres"
const CAR_PATH := "res://data/cars/objects/car_red.tres"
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


func _veh(e: Entity) -> C_RoadVehicle:
	return e.get_comp(C_RoadVehicle) as C_RoadVehicle


func _wait(cond: Callable, frames := 600) -> bool:
	for i in frames:
		if cond.call():
			return true
		await get_tree().physics_frame
	return cond.call()


func _ready() -> void:
	var saved_rules := CSM.rules.duplicate()
	CSM.apply_preset(CarPresets.STANDARD)
	CSM.keep_distance = false
	var events: Array = []
	var joined: Array = []
	var on_crash := func(c: C_RoadVehicle, v: C_RoadVehicle, r: StringName) -> void: events.append([c, v, r])
	var on_join := func(c: C_RoadVehicle, d: C_RoadVehicle, g: int) -> void: joined.append([c, d, g])
	CSM.crashed.connect(on_crash)
	CSM.crash_joined.connect(on_join)

	print("== 1. Цепочка у обломка")
	var a0 := piece(ROAD_PATH, Vector3(0, 0, 0))
	var a1 := piece(ROAD_PATH, Vector3(0, 0, -20))
	var a2 := piece(ROAD_PATH, Vector3(0, 0, -40))
	var e_lead := piece(CAR_PATH, Vector3(500, 0, 0))
	var e_f1 := piece(CAR_PATH, Vector3(500, 0, 5))
	var e_f2 := piece(CAR_PATH, Vector3(500, 0, 10))
	await get_tree().physics_frame
	await get_tree().physics_frame
	var lead := _veh(e_lead)
	var f1 := _veh(e_f1)
	var f2 := _veh(e_f2)
	var n0 := CSM.crash_count
	lead.snap_to(a2, 0, 14.0, FWD)
	f1.snap_to(a0, 0, 2.0, FWD)
	var got := await _wait(func(): return events.size() > 0)
	check("первая машина врезалась в стоящую: событие аварии", got and events[0][0] == f1 and events[0][1] == lead)
	check("создана группа аварии из двух машин", CSM.crash_groups.size() == 1 and (CSM.crash_groups.values()[0].members as Array).size() == 2)
	var gid: int = CSM.crash_groups.keys()[0]
	check("у обеих машин номер группы в данных аварии", int(f1.crash.get("group", 0)) == gid and int(lead.crash.get("group", 0)) == gid)
	f2.snap_to(a0, 0, 2.0, FWD)
	var got2 := await _wait(func(): return joined.size() > 0)
	check("вторая врезалась в обломок: машина присоединилась к группе", got2 and joined[0][0] == f2 and joined[0][2] == gid)
	check("новой аварии нет: событие crashed одно, crash_count вырос на 1", events.size() == 1 and CSM.crash_count == n0 + 1)
	check("в группе три машины, цепочка 1", CSM.crash_groups.size() == 1 and (CSM.crash_groups[gid].members as Array).size() == 3 and int(CSM.crash_groups[gid].chain) == 1)
	check("вторая виновна, обломок не виноват", f2.crash.get("role") == &"culprit" and (f2.crash.get("other") == f1 or f2.crash.get("other") == lead))
	var last: Dictionary = CSM.crash_log[CSM.crash_log.size() - 1]
	check("в журнале запись цепочки с номером группы", bool(last.get("chained", false)) and int(last.get("group", 0)) == gid)
	check("текст тоста цепочки называет число машин", C_RoadVehicle.crash_chain_message(3, "А", "Б").contains("3") and C_RoadVehicle.crash_chain_message(3, "А", "Б").contains("«А»"))
	var n_events := events.size()
	for i in 90:
		await get_tree().physics_frame
	check("покой: повторных событий нет", events.size() == n_events and joined.size() == 1)

	print("== 2. Группа закрывается")
	for v in [f1, f2, lead]:
		var d := v.entity.get_comp(C_CarDraggable) as C_CarDraggable
		d.on_drag_started({})
	var closed := await _wait(func(): return CSM.crash_groups.is_empty(), 120)
	check("все сняты с аварии: группа закрыта", closed)

	print("== 3. Виновник по очерёдности")
	var sa := _veh(piece(CAR_PATH, Vector3(300, 0, 0)))
	var sb := _veh(piece(CAR_PATH, Vector3(300, 0, 20)))
	await get_tree().physics_frame
	await get_tree().physics_frame
	var results: Array = []
	var on_side := func(c: C_RoadVehicle, v: C_RoadVehicle, r: StringName) -> void: results.append([c, v, r])
	CSM.crashed.connect(on_side)
	var gap := sa.body_length() * 0.5 + 0.3
	for order in 2:
		results.clear()
		sa.entity.global_position = Vector3(300, 0, 0)
		sa.entity.global_basis = Basis.looking_at(Vector3(0, 0, -1), Vector3.UP)
		sb.entity.global_position = Vector3(300, 0, -gap)
		sb.entity.global_basis = Basis.looking_at(Vector3(1, 0, 0), Vector3.UP)
		for v in [sa, sb]:
			v.crash = {}
			v.mode = C_RoadVehicle.Mode.DRIVING
		sa.speed = 1.0
		sb.speed = 5.0
		if order == 0:
			CSM._check_pair(sa, sb)
		else:
			CSM._check_pair(sb, sa)
		for v in [sa, sb]:
			v.crash = {}
			v.mode = C_RoadVehicle.Mode.OFF_ROAD
		check("боковой удар (порядок пары %d): причина side" % order, results.size() == 1 and results[0][2] == &"side")
		check("виновна медленная, пробившая бок носом, а не быстрая (порядок %d)" % order, results.size() == 1 and results[0][0] == sa and results[0][1] == sb)
	CSM.crashed.disconnect(on_side)

	CSM.crashed.disconnect(on_crash)
	CSM.crash_joined.disconnect(on_join)
	CSM.apply_rules(saved_rules)
	print("ИТОГ: ", "OK" if _fails == 0 else "ОШИБОК %d" % _fails)
