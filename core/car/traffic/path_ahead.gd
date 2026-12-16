class_name PathAhead extends RefCounted

# XX claude-car C1 (новый файл)
#####################
## План пути вперёд (ATTN_28 §28.7, CS6, шаг C1)
#####################
## Один обход пути машины вперёд на дальность просмотра: список отрезков {кусок, маршрут, направление, расстояние от машины до входа, длина}. Обход повторяет просмотр
## `C_RoadVehicle._plan_speed` (переходы на следующий кусок через `PathWalker.advance` с тем же выбором маршрута на развилке), но делается один раз и кэшируется, а правила
## (ведущий, слияние, остановки, обломок) читают готовый список вместо своих обходов и лишних лучей физики (C2 переключает их на него).
## Расстояния по линии движения: 0 это машина, d ю впереди это точка на пути. Стык кусков занимает 0.01 ю (как в прежнем просмотре).

## Отрезок пути на одном куске и маршруте
class Seg extends RefCounted:
	var track: Entity
	var route := 0
	var dir := 1.0
	var from_dist := 0.0      # положение на маршруте, откуда путь входит на отрезок (у первого это положение машины)
	var offset := 0.0         # расстояние от машины до входа на отрезок
	var length := 0.0         # длина пути по отрезку до выхода по ходу dir
	var state: Dictionary     # состояние входа {track, route, dist, dir} для PathWalker

## Максимум отрезков в одном плане: защита от замкнутых контуров и бесконечного обхода
const MAX_SEGS := 16
## Зазор на стыке кусков, ю (как `step + 0.01` в просмотре)
const JOINT := 0.01

var segments: Array[Seg] = []
## Расстояние, покрытое планом: до дальности просмотра или до конца дороги
var covered := 0.0
## Путь кончается (конца дороги достигли раньше дальности просмотра)
var ends := false
## Расстояние от машины до конца дороги, -1 если путь не кончается в пределах просмотра
var end_distance := -1.0


## План пути от состояния start {track, route, dist, dir} на дальность look. layer, cross, picker как у `PathWalker.advance`
static func build(start: Dictionary, look: float, layer: StringName, cross: float, picker: Callable = Callable()) -> PathAhead:
	var pa := PathAhead.new()
	if start.is_empty() or not start.has("track"):
		return pa
	var st := start.duplicate()
	var off := 0.0
	for _i in MAX_SEGS:
		var seg := Seg.new()
		seg.track = st.track as Entity
		seg.route = int(st.route)
		seg.dir = float(st.dir)
		seg.from_dist = float(st.dist)
		seg.offset = off
		seg.length = PathWalker.dist_to_end(st)
		seg.state = st.duplicate()
		pa.segments.append(seg)
		off += seg.length
		if off >= look:
			break
		var nxt := PathWalker.advance(st, seg.length + JOINT, layer, cross, picker)
		if nxt.is_empty():
			pa.ends = true
			pa.end_distance = off
			break
		off += JOINT
		st = nxt
	pa.covered = off if pa.ends else minf(off, maxf(look, 0.0))
	return pa


## Отрезок, в котором лежит точка на расстоянии d от машины (последний, если d дальше плана; null, если план пуст)
func seg_at(d: float) -> Seg:
	var found: Seg = null
	for s in segments:
		if s.offset <= d:
			found = s
		else:
			break
	return found


## Состояние пути в точке на расстоянии d от машины: тот же словарь {track, route, dist, dir}, dist сдвинут по ходу. Пустой словарь, если плана нет или d за концом дороги
func state_at(d: float) -> Dictionary:
	var s := seg_at(d)
	if s == null or d < 0.0:
		return {}
	var local := d - s.offset
	if local > s.length + JOINT and (ends and s == segments[segments.size() - 1]):
		return {}
	var st := s.state.duplicate()
	st.dist = float(s.from_dist) + s.dir * local
	return st


## Сколько отрезков в плане
func size() -> int:
	return segments.size()
