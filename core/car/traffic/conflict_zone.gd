class_name ConflictZone extends RefCounted

# XX claude-car C3 (новый файл)
#####################
## Зона конфликта маршрутов по времени (ATTN_28 §28.7, CS6, шаг C3)
#####################
## Место, где пути машин пересекаются или сливаются: выезд из кармана остановки на главную (позже перекрёстки, B1). Зона знает участников: у каждого свой маршрут куска,
## отрезок маршрута [from_d, to_d] внутри зоны и приоритет. Машина, которой по её плану пути предстоит пройти зону, бронирует её на интервал времени [t_in, t_out]
## (когда её нос дойдёт до входа и когда хвост выйдет из зоны, с разгона от её текущей скорости). Конфликт это пересечение интервалов машин разных участников (с запасом TIME_GAP).
## Уступает та, которую «бьёт» другая: у той уже есть право (въехала или получила разрешение, `granted`), либо выше приоритет, либо при равных приоритетах раньше приходит.
## Разрешение выдаётся машине, которой до входа не больше GRANT_T секунд и которую никто не бьёт; держится, пока машина в зоне и в плане. Уступающая встаёт на линию ожидания
## перед зоной (`Res.d_stop`), если она ждёт дольше WAIT_TIMEOUT, она перестаёт уступать тем, кто ещё не въехал (сброс тупика).
## Бронь собирается каждый тик в `CSM.refresh_traffic` по плану пути каждой машины (соседние куски учтены), решение принимается в `C_RoadVehicle.plan_constraints`.

## Запас по времени между интервалами, с
const TIME_GAP := 0.6
## Разрешение выдаётся, когда до входа в зону не больше, с
const GRANT_T := 1.5
## Ожидание, после которого тупик сбрасывается, с
const WAIT_TIMEOUT := 20.0
## Горизонт брони по времени: машина смотрит вперёд на скорость * HORIZON_T + 10 ю, не дальше HORIZON_MAX
const HORIZON_T := 4.0
const HORIZON_MAX := 80.0


## Участник зоны: маршрут куска, отрезок маршрута, приоритет (больше сильнее)
class Part extends RefCounted:
	var route := 0
	var from_d := 0.0
	var to_d := 0.0
	var priority := 0


## Бронь машины на этот тик
class Res extends RefCounted:
	var v: C_RoadVehicle
	var zone: ConflictZone
	var part := 0
	var priority := 0
	var t_in := 0.0             ## когда нос дойдёт до входа, с (0: уже в зоне)
	var t_out := 0.0            ## когда хвост выйдет из зоны, с (бесконечность: стоит в зоне)
	var committed := false      ## центр машины дошёл до входа: она в зоне и право у неё
	var d_stop := 0.0           ## расстояние от центра машины до точки остановки перед зоной (может быть меньше нуля)


var parts: Array[Part] = []
var reservations: Array[Res] = []
## Машины с правом на въезд: id машины, значение true
var granted := {}
## Когда машина начала ждать: id машины, время CSM.zone_time
var wait_since := {}
var _seen := {}


## Зона слияния из записи `C_Path.merges`: ветка (приоритет 0) сливается в главную (приоритет 1)
static func from_merge(m: Dictionary) -> ConflictZone:
	var z := ConflictZone.new()
	var b := Part.new()
	b.route = int(m.route)
	b.from_d = float(m.r_from)
	b.to_d = float(m.r_to)
	b.priority = 0
	var a := Part.new()
	a.route = int(m.main)
	a.from_d = float(m.m_from)
	a.to_d = float(m.m_to)
	a.priority = 1
	z.parts = [b, a]
	return z


## Номер участника по маршруту, -1 если маршрут не из зоны
func part_of_route(route: int) -> int:
	for i in parts.size():
		if parts[i].route == route:
			return i
	return -1


func begin() -> void:
	reservations.clear()
	_seen.clear()


func reserve(r: Res) -> void:
	reservations.append(r)
	_seen[r.v.get_instance_id()] = true


## После сбора броней: права и ожидание машин, которых в зоне и в плане больше нет, снимаются
func finish() -> void:
	for id in granted.keys():
		if not _seen.has(id):
			granted.erase(id)
	for id in wait_since.keys():
		if not _seen.has(id):
			wait_since.erase(id)


## Время, за которое машина пройдёт расстояние d, если сейчас едет со скоростью v0, разгоняется с a до vmax. Бесконечность, если ехать нельзя
static func travel_time(d: float, v0: float, a: float, vmax: float) -> float:
	if d <= 0.0:
		return 0.0
	if vmax <= 0.001:
		return INF
	var v := minf(v0, vmax)
	if a <= 0.001:
		return d / maxf(v, 0.001) if v > 0.001 else INF
	var s_acc := (vmax * vmax - v * v) / (2.0 * a)
	if d <= s_acc:
		return (sqrt(v * v + 2.0 * a * d) - v) / a
	return (vmax - v) / a + (d - s_acc) / vmax


func _has_right(r: Res) -> bool:
	return r.committed or granted.has(r.v.get_instance_id())


func _earlier(o: Res, r: Res) -> bool:
	if absf(o.t_in - r.t_in) > 0.001:
		return o.t_in < r.t_in
	return o.v.get_instance_id() < r.v.get_instance_id()


## Бьёт ли бронь o бронь r (r должна уступить o, если интервалы пересекаются)
func _beats(o: Res, r: Res) -> bool:
	var o_right := _has_right(o)
	var r_right := _has_right(r)
	if o_right != r_right:
		return o_right
	if o_right:
		if o.committed != r.committed:
			return o.committed
		return _earlier(o, r)
	if o.priority != r.priority:
		return o.priority > r.priority
	return _earlier(o, r)


func _overlap(o: Res, r: Res) -> bool:
	return o.t_in - TIME_GAP < r.t_out + TIME_GAP and r.t_in - TIME_GAP < o.t_out + TIME_GAP


## Решение для брони r: true уступить (встать на линию ожидания), false ехать. now: время CSM.zone_time, timeout: сколько ждать до сброса тупика (B1: у цифровой системы emergency_timeout)
func resolve(r: Res, now: float, timeout := WAIT_TIMEOUT) -> bool:
	var id := r.v.get_instance_id()
	if r.committed:
		granted[id] = true
		wait_since.erase(id)
		return false
	var timed_out := wait_since.has(id) and now - float(wait_since[id]) >= timeout
	var block := false
	for o in reservations:
		if o.v == r.v or o.part == r.part:
			continue
		if not _beats(o, r) or not _overlap(o, r):
			continue
		if timed_out and not o.committed:
			continue
		block = true
		break
	if block:
		granted.erase(id)
		if not wait_since.has(id):
			wait_since[id] = now
		return true
	wait_since.erase(id)
	if r.t_in <= GRANT_T:
		granted[id] = true
	return false
