class_name TrafficIndex extends RefCounted

# XX claude-car C1 (новый файл)
#####################
## Индекс движения (ATTN_28 §28.7, CS6, шаг C1)
#####################
## Машины по куску дороги и маршруту (полосе), отсортированные по положению `dist` вдоль маршрута. Строится раз за тик CSM (20 Гц) из списка машин; запросы
## «ближайшая впереди» и «ближайшая позади» работают двоичным поиском, то есть O(log N) вместо перебора всех машин на каждый шаг просмотра (прежний перебор всех машин мира был O(N) на запрос, O(N²) за тик).
## Потребители индекса: ведущие и слияния в `C_RoadVehicle` (C2), брони зон конфликта (C3).
## В индекс попадают машины на дороге (есть кусок в `state.track`), не `OFF_ROAD`. Машина в аварии (CRASHED) и стоящая (HALTED) в индексе есть: это препятствия.

## Запись о машине в индексе (снимок на момент построения)
class Entry extends RefCounted:
	var v: C_RoadVehicle
	var dist := 0.0          # положение вдоль маршрута, ю
	var dir := 1.0           # направление движения по маршруту: 1 или -1
	var speed := 0.0         # скорость, ю/с (у стоящей и аварийной 0)
	var half_len := 0.0      # половина длины кузова, ю
	var rear_len := 0.0      # от центра до заднего конца состава (с прицепом), ю
	var moving := false      # едет (DRIVING)
	var crashed := false     # в аварии (CRASHED): обломок, препятствие на полосе (C2)

## track_id (instance id куска) -> {route -> Array[Entry] по возрастанию dist}
var _lanes: Dictionary = {}
## Сколько машин в индексе
var count := 0
## Самый длинный «хвост» (от центра машины до конца состава) среди машин индекса: на столько дальше надо искать ведущих
var max_rear := 0.0
## Сколько мкс ушло на последнее построение (для отладки и замеров)
var build_usec := 0
## Номер построения (растёт с каждым rebuild): по нему кэши понимают, что индекс обновился
var stamp := 0


## Построить заново по списку машин. Недействительные и не стоящие на дороге пропускаются
func rebuild(vehicles: Array) -> void:
	var t0 := Time.get_ticks_usec()
	_lanes.clear()
	count = 0
	max_rear = 0.0
	for v in vehicles:
		if not is_instance_valid(v) or v.mode == C_RoadVehicle.Mode.OFF_ROAD or not v.state.has("track"):
			continue
		var track := v.state.track as Object
		if track == null or not is_instance_valid(track):
			continue
		var e := Entry.new()
		e.v = v
		e.dist = float(v.state.dist)
		e.dir = float(v.state.dir)
		e.moving = v.mode == C_RoadVehicle.Mode.DRIVING
		e.crashed = v.mode == C_RoadVehicle.Mode.CRASHED
		e.speed = float(v.speed) if e.moving else 0.0
		e.half_len = v.body_length() * 0.5
		e.rear_len = e.half_len + v.tail_length()
		max_rear = maxf(max_rear, e.rear_len)
		var tid := track.get_instance_id()
		if not _lanes.has(tid):
			_lanes[tid] = {}
		var routes: Dictionary = _lanes[tid]
		var r := int(v.state.route)
		if not routes.has(r):
			routes[r] = []
		(routes[r] as Array).append(e)
		count += 1
	for tid in _lanes:
		for r in _lanes[tid]:
			(_lanes[tid][r] as Array).sort_custom(_by_dist)
	stamp += 1
	build_usec = Time.get_ticks_usec() - t0


static func _by_dist(a: Entry, b: Entry) -> bool:
	return a.dist < b.dist


## Машины маршрута куска по возрастанию dist (пустой массив, если нет)
func lane(track: Object, route: int) -> Array:
	if track == null or not _lanes.has(track.get_instance_id()):
		return []
	var routes: Dictionary = _lanes[track.get_instance_id()]
	return routes.get(route, [])


## Все машины куска (всех маршрутов), порядок не определён
func on_track(track: Object) -> Array:
	var res: Array = []
	if track == null or not _lanes.has(track.get_instance_id()):
		return res
	for r in _lanes[track.get_instance_id()]:
		res.append_array(_lanes[track.get_instance_id()][r])
	return res


## Ближайшая машина впереди по ходу dir (1 или -1) от положения dist на маршруте, строго дальше dist. same_dir: учитывать только едущих в ту же сторону.
## exclude: сама машина, её не считать. null: впереди никого
func nearest_ahead(track: Object, route: int, dist: float, dir: float, exclude: C_RoadVehicle = null, same_dir := true) -> Entry:
	var arr := lane(track, route)
	if arr.is_empty():
		return null
	if dir >= 0.0:
		var i := upper_bound(arr, dist)
		while i < arr.size():
			var e: Entry = arr[i]
			if e.v != exclude and (not same_dir or e.dir == dir):
				return e
			i += 1
	else:
		var j := lower_bound(arr, dist) - 1
		while j >= 0:
			var e: Entry = arr[j]
			if e.v != exclude and (not same_dir or e.dir == dir):
				return e
			j -= 1
	return null


## Ближайшая машина позади (противоположная сторона от хода dir), строго дальше dist
func nearest_behind(track: Object, route: int, dist: float, dir: float, exclude: C_RoadVehicle = null, same_dir := true) -> Entry:
	return nearest_ahead(track, route, dist, -dir, exclude, same_dir) if not same_dir else _behind_same_dir(track, route, dist, dir, exclude)


## Позади по ходу dir едущие в ту же сторону dir: ищем против хода, но направление записи сравниваем с dir
func _behind_same_dir(track: Object, route: int, dist: float, dir: float, exclude: C_RoadVehicle) -> Entry:
	var arr := lane(track, route)
	if arr.is_empty():
		return null
	if dir >= 0.0:
		var j := lower_bound(arr, dist) - 1
		while j >= 0:
			var e: Entry = arr[j]
			if e.v != exclude and e.dir == dir:
				return e
			j -= 1
	else:
		var i := upper_bound(arr, dist)
		while i < arr.size():
			var e: Entry = arr[i]
			if e.v != exclude and e.dir == dir:
				return e
			i += 1
	return null


## Индекс первой записи с dist строго больше d (arr отсортирован по возрастанию)
static func upper_bound(arr: Array, d: float) -> int:
	var lo := 0
	var hi := arr.size()
	while lo < hi:
		var mid := (lo + hi) >> 1
		if (arr[mid] as Entry).dist <= d:
			lo = mid + 1
		else:
			hi = mid
	return lo


## Индекс первой записи с dist не меньше d
static func lower_bound(arr: Array, d: float) -> int:
	var lo := 0
	var hi := arr.size()
	while lo < hi:
		var mid := (lo + hi) >> 1
		if (arr[mid] as Entry).dist < d:
			lo = mid + 1
		else:
			hi = mid
	return lo
