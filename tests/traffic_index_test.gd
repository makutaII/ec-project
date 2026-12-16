extends Node

# XX claude-car C1 (новый файл)
## Тест индекса движения и плана пути (ATTN_28 CS6, C1). Запуск: tests/traffic_index_test.tscn, F6, смотреть Output. FAIL быть не должно.
## Сценарии: 1) двоичный поиск против перебора; 2) индекс на реальных машинах: порядок, впереди и позади, исключение, направление, не на дороге; 3) индекс в CSM строится каждый тик;
## 4) план пути через два стыкующихся куска и до конца дороги; 5) дальность просмотра.

const ROAD_PATH := "res://data/roads/objects/road_s20.tres"
const CAR_PATH := "res://data/cars/objects/car_red.tres"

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


func _car(on: Entity, dist: float, dir := Vector3(0, 0, -1)) -> C_RoadVehicle:
	var e := piece(CAR_PATH, Vector3(500, 0, 0))
	await get_tree().physics_frame
	await get_tree().physics_frame
	var v := e.get_comp(C_RoadVehicle) as C_RoadVehicle
	if on != null:
		v.snap_to(on, 0, dist, dir)
	return v


func _ready() -> void:
	print("== 1. Двоичный поиск")
	var rng := RandomNumberGenerator.new()
	rng.seed = 42
	var arr: Array = []
	for i in 500:
		var e := TrafficIndex.Entry.new()
		e.dist = float(rng.randi_range(0, 400)) * 0.5
		arr.append(e)
	arr.sort_custom(TrafficIndex._by_dist)
	var ok_u := true
	var ok_l := true
	for q in 300:
		var d := float(rng.randi_range(-4, 410)) * 0.5
		var iu := 0
		while iu < arr.size() and (arr[iu] as TrafficIndex.Entry).dist <= d:
			iu += 1
		var il := 0
		while il < arr.size() and (arr[il] as TrafficIndex.Entry).dist < d:
			il += 1
		if TrafficIndex.upper_bound(arr, d) != iu:
			ok_u = false
		if TrafficIndex.lower_bound(arr, d) != il:
			ok_l = false
	check("upper_bound совпадает с перебором на 300 запросах", ok_u)
	check("lower_bound совпадает с перебором", ok_l)
	check("пустой массив: границы 0", TrafficIndex.upper_bound([], 5.0) == 0 and TrafficIndex.lower_bound([], 5.0) == 0)

	print("== 2. Индекс на машинах")
	var road := piece(ROAD_PATH, Vector3.ZERO)
	await get_tree().physics_frame
	await get_tree().physics_frame
	var c2 := await _car(road, 2.0)
	var c5 := await _car(road, 5.0)
	var c9 := await _car(road, 9.0)
	var c14 := await _car(road, 14.0)
	var opp := await _car(road, 7.0, Vector3(0, 0, 1))
	var off := await _car(null, 0.0)
	# пока создавались остальные машины, первые успели чуть поехать: ставим всех на точные места и строим индекс в том же кадре
	for pair in [[c2, 2.0], [c5, 5.0], [c9, 9.0], [c14, 14.0]]:
		(pair[0] as C_RoadVehicle).snap_to(road, 0, float(pair[1]), Vector3(0, 0, -1))
	opp.snap_to(road, 0, 7.0, Vector3(0, 0, 1))
	var idx := TrafficIndex.new()
	var s0 := idx.stamp
	idx.rebuild([c14, c2, c9, opp, c5, off])
	check("машина не на дороге в индекс не попадает: пять", idx.count == 5)
	var lane := idx.lane(road, 0)
	var sorted_ok := lane.size() == 5
	for i in range(lane.size() - 1):
		if (lane[i] as TrafficIndex.Entry).dist > (lane[i + 1] as TrafficIndex.Entry).dist:
			sorted_ok = false
	check("маршрут куска отсортирован по возрастанию dist", sorted_ok)
	check("stamp вырос на единицу", idx.stamp == s0 + 1)
	var ah := idx.nearest_ahead(road, 0, 6.0, 1.0)
	check("впереди от 6 по ходу +1 в ту же сторону: машина на 9 (встречная на 7 не считается)", ah != null and ah.v == c9)
	var ah_any := idx.nearest_ahead(road, 0, 6.0, 1.0, null, false)
	check("с учётом встречных: машина на 7", ah_any != null and ah_any.v == opp)
	var bh := idx.nearest_behind(road, 0, 6.0, 1.0)
	check("позади от 6: машина на 5", bh != null and bh.v == c5)
	check("исключение: впереди от 5 без самой машины на 5 это 9", idx.nearest_ahead(road, 0, 5.0, 1.0, c5).v == c9)
	check("за последней машиной впереди никого", idx.nearest_ahead(road, 0, 14.0, 1.0) == null)
	check("перед первой позади никого", idx.nearest_behind(road, 0, 2.0, 1.0) == null)
	var ah_back := idx.nearest_ahead(road, 0, 12.0, -1.0, null, false)
	check("по ходу -1 впереди это меньший dist: от 12 это 9", ah_back != null and ah_back.v == c9)
	var rev := idx.nearest_ahead(road, 0, 12.0, -1.0)
	check("по ходу -1 в ту же сторону нашлась только встречная по отношению к +1: машина с dir -1 на 7", rev != null and rev.v == opp)
	check("on_track даёт все пять", idx.on_track(road).size() == 5)
	check("скорости неподвижных машин нули, у едущей своя", (idx.nearest_ahead(road, 0, 6.0, 1.0) as TrafficIndex.Entry).speed == 0.0)
	check("половина длины кузова положительна", (lane[0] as TrafficIndex.Entry).half_len > 0.0)
	check("несуществующий маршрут и кусок: пусто", idx.lane(road, 3).is_empty() and idx.lane(null, 0).is_empty())
	idx.rebuild([])
	check("пустой список: индекс пуст", idx.count == 0 and idx.lane(road, 0).is_empty())

	print("== 3. Индекс в CSM")
	await CSM.ticked
	check("CSM строит индекс каждый тик: машины на дороге учтены", CSM.traffic.count >= 5 and CSM.traffic.stamp > 0)
	check("замер построения записан", CSM.traffic.build_usec >= 0)

	print("== 4. План пути")
	var road_b := piece(ROAD_PATH, Vector3(0, 0, -20))
	await get_tree().physics_frame
	await get_tree().physics_frame
	c5.snap_to(road, 0, 5.0, Vector3(0, 0, -1))
	var pa := c5.path_ahead(30.0)
	check("два отрезка: остаток первого куска и второй кусок", pa.size() == 2 and pa.segments[0].track == road and pa.segments[1].track == road_b)
	check("длина первого отрезка около 15 (20 минус 5)", absf(pa.segments[0].length - 15.0) < 0.1)
	check("второй отрезок входит на расстоянии около 15", absf(pa.segments[1].offset - 15.01) < 0.1)
	check("план покрывает дальность просмотра", absf(pa.covered - 30.0) < 0.5 and not pa.ends and pa.end_distance < 0.0)
	var s20 := pa.state_at(20.0)
	check("точка на 20 ю впереди это второй кусок около dist 5", not s20.is_empty() and s20.track == road_b and absf(float(s20.dist) - 4.99) < 0.2)
	var s5 := pa.state_at(5.0)
	check("точка на 5 ю впереди это первый кусок около dist 10", s5.track == road and absf(float(s5.dist) - 10.0) < 0.1)
	check("перед машиной точки нет", pa.state_at(-1.0).is_empty() and pa.seg_at(-1.0) == null)
	var cb := await _car(road_b, 5.0)
	cb.snap_to(road_b, 0, 5.0, Vector3(0, 0, -1))
	var pe := cb.path_ahead(40.0)
	check("до конца дороги: один отрезок, путь кончается примерно через 15", pe.size() == 1 and pe.ends and absf(pe.end_distance - 15.0) < 0.2)
	check("за концом дороги состояние пустое", pe.state_at(20.0).is_empty() and not pe.state_at(10.0).is_empty())
	check("пустое состояние даёт пустой план", PathAhead.build({}, 10.0, &"roads", 0.0).size() == 0)

	print("== 5. Дальность просмотра")
	c5.speed = 0.0
	check("стоящая машина смотрит на запас LOOK_MARGIN", is_equal_approx(c5.look_distance(), C_RoadVehicle.LOOK_MARGIN))
	c5.speed = 8.0
	var expect := minf(64.0 / (2.0 * maxf(c5.brake(), 0.1)) + C_RoadVehicle.LOOK_MARGIN, C_RoadVehicle.LOOK_MAX)
	check("скорость 8: тормозной путь плюс запас, не больше LOOK_MAX", is_equal_approx(c5.look_distance(), expect))

	print("ИТОГ: ", "OK" if _fails == 0 else "ОШИБОК %d" % _fails)
