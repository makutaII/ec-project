class_name C_RoadTrousersPath extends C_RoadPath

###########################
## Путь «штанов»: перехода односторонних дорог в двустороннюю (ATTN_28 CS6, E2)
###########################
## Главная кривая прямая по оси от торцев штанин (A, z = 0) к талии (B, z = -radius). Профиль стиля asphalt_2way (обочина 2 + полоса 3 + полоса 3 + обочина 2)
## по длине разрезан на две ноги: левые две зоны и правые две зоны сдвигаются от оси наружу тем сильнее, чем ближе к торцам штанин (zone_shift_fn).
## Полосы машин (C_RoadLanes берёт их у make_lane_curves) идут по тем же S-кривым: от оси односторонней дороги в торце штанины до оси полосы двусторонней
## в талии. Левая полоса идёт назад (из талии в левую штанину), правая вперёд (из правой штанины в талию), в левостороннем наоборот (lane_dir).
## Сокетов три (socket_points): два на торцах штанин (сеть road) и один в талии (road2). Коллизия основания по коробке 5 ю вдоль каждой штанины.

## Ширина штанины: одна односторонняя дорога
const LEG_W := 5.0
## Ось полосы двусторонней дороги от её оси
const LANE_OFF := 1.5

var _spread := 15.0


func generate_track_curve(_radius: float, _deg: float) -> Curve3D:
	var idc := get_comp(C_Identity) as C_Identity
	var cfg := idc.object_config as RoadTrousersConfig if idc else null
	if cfg != null:
		_spread = maxf(cfg.leg_spread, LEG_W)
	return super.generate_track_curve(_radius, 0.0)


## Плавный переход 0..1 с нулевым наклоном на концах: торцы штанин и талии параллельны оси
static func ease_f(f: float) -> float:
	return smoothstep(0.0, 1.0, f)


## Ось штанины (центр её полотна) при сдвиге spread: на торце ±spread/2, у талии ±LEG_W/2. side: -1 левая, +1 правая
static func leg_x(side: int, f: float, spread: float) -> float:
	return side * (LEG_W * 0.5 + (spread * 0.5 - LEG_W * 0.5) * (1.0 - ease_f(f)))


## Ось полосы машин: на торце на оси штанины (оси односторонней дороги), у талии на оси полосы двусторонней дороги
static func lane_x(side: int, f: float, spread: float) -> float:
	return side * (LANE_OFF + (spread * 0.5 - LANE_OFF) * (1.0 - ease_f(f)))


func network_id() -> StringName:
	return &"road2"


func zone_shift_fn() -> Callable:
	var extra := _spread * 0.5 - LEG_W * 0.5
	return func(zone: int, f: float) -> float: return (-1.0 if zone < 2 else 1.0) * extra * (1.0 - ease_f(f))


func socket_points() -> Array[Dictionary]:
	var total := curve.get_baked_length() if curve != null else 0.0
	return [
		{"pos": Vector3(-_spread * 0.5, 0.0, 0.0), "dir": Vector3(0.0, 0.0, 1.0), "net": &"road", "start": true},
		{"pos": Vector3(_spread * 0.5, 0.0, 0.0), "dir": Vector3(0.0, 0.0, 1.0), "net": &"road", "start": true},
		{"pos": Vector3(0.0, 0.0, -total), "dir": Vector3(0.0, 0.0, -1.0), "net": &"road2", "start": false},
	]


func leg_collision() -> Array[Dictionary]:
	return [
		{"curve": _leg_curve(-1, false), "width": LEG_W},
		{"curve": _leg_curve(1, false), "width": LEG_W},
	]


func make_lane_curves(_offs: Array[float]) -> Array[Curve3D]:
	return [_leg_curve(-1, true), _leg_curve(1, true)]


## Кривая штанины от торца A к талии B: по оси полотна (для коллизии) или по оси полосы машин
func _leg_curve(side: int, lane: bool) -> Curve3D:
	var c := Curve3D.new()
	if curve == null:
		return c
	var total := curve.get_baked_length()
	var s := 0.0
	while s < total:
		c.add_point(_leg_point(side, s, total, lane))
		s += C_RoadLanes.STEP
	c.add_point(_leg_point(side, total, total, lane))
	return c


func _leg_point(side: int, s: float, total: float, lane: bool) -> Vector3:
	var fr := TrackMeshBuilder.frame(curve, s, total)
	var f := s / total
	return fr.p + fr.r * (lane_x(side, f, _spread) if lane else leg_x(side, f, _spread))
