class_name C_RoadTransitionPath extends C_RoadPath

###########################
## Путь перехода односторонней дороги в двустороннюю (ATTN_28 CS6, E2)
###########################
## Главная кривая прямая, по оси. Полосы (C_RoadLanes берёт их у make_lane_curves) начинаются в одной точке начала A, на оси односторонней дороги,
## и расходятся к концу B на смещения полос стиля. Левая полоса идёт назад (B -> A), правая вперёд (в левостороннем наоборот), поэтому
## машина с односторонней дороги въезжает на правую полосу, а с двусторонней выезжает по левой. Полотно у начала сужено до one_way_scale.
## Сеть сокетов разная: начало road, конец road2 (end_network). Сущность целиком считается road2 (у неё есть полосы).
## Сужение расходится с полосами у начала не больше полуширины полосы: полосы сходятся на ось в первой четверти длины.

## Доля длины, на которой полосы расходятся от оси к своим смещениям
const SPREAD_FRAC := 0.25


func _one_way_scale() -> float:
	var idc := get_comp(C_Identity) as C_Identity
	var cfg := idc.object_config as RoadTransitionConfig if idc else null
	return cfg.one_way_scale if cfg != null else 0.5


## Во сколько раз сужен профиль на доле длины f: линейно от one_way_scale до 1
static func width_scale_at(f: float, start_scale: float) -> float:
	return lerpf(start_scale, 1.0, clampf(f, 0.0, 1.0))


## Множитель смещения полосы на доле длины f: ширина профиля, умноженная на раскрытие от оси
static func lane_factor(f: float, start_scale: float) -> float:
	return width_scale_at(f, start_scale) * smoothstep(0.0, SPREAD_FRAC, f)


func network_id() -> StringName:
	return &"road2"


func end_network(is_start: bool) -> StringName:
	return &"road" if is_start else &"road2"


func width_scale_fn() -> Callable:
	var k := _one_way_scale()
	return func(f: float) -> float: return width_scale_at(f, k)


func make_lane_curves(offs: Array[float]) -> Array[Curve3D]:
	var res: Array[Curve3D] = []
	if curve == null:
		return res
	var k := _one_way_scale()
	var total := curve.get_baked_length()
	for off in offs:
		var c := Curve3D.new()
		var s := 0.0
		while s < total:
			c.add_point(_lane_point(s, total, off, k))
			s += C_RoadLanes.STEP
		c.add_point(_lane_point(total, total, off, k))
		res.append(c)
	return res


func _lane_point(s: float, total: float, off: float, k: float) -> Vector3:
	var fr := TrackMeshBuilder.frame(curve, s, total)
	return fr.p + fr.r * (off * lane_factor(s / total, k))
