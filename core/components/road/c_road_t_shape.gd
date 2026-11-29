class_name C_RoadTShape extends ICapability

###########################
## Форма Т-образного перекрёстка дороги (ATTN_28, CS4b2)
###########################
## Как C_SwitchShape, но три маршрута вместо двух: строит кривые и отдаёт их в C_Path.set_routes, переключает C_Switch.
##   маршрут 0: A -> B, главная дорога прямо (A в начале координат, вперёд -Z);
##   маршрут 1: A -> C, поворот на боковую дорогу, вправо (hand = 1) или влево (hand = -1);
##   маршрут 2: B -> C, поворот с противоположного конца главной на ту же боковую (идёт от B в сторону A).
## Порты (сокеты, сливаются по положению): A, B и C, у каждого два маршрута. Стоять в массиве компонентов после C_Path и до C_Socket.
## Параметры задаёт RoadTShapeSettings из паспорта (RoadTConfig).

const ARC_K := 0.5522847498   # (4/3) * tan(90° / 4): длина ручки Безье для дуги 90° в долях радиуса

var length := 42.5
var stem_length := 28.75
var turn_radius := 15.0
var hand := 1.0
var start_route := 0


func on_entity_ready() -> void:
	var path := get_comp(C_Path) as C_Path
	if path == null:
		push_error("C_RoadTShape: нужен C_Path перед компонентом")
		return
	path.set_routes(build_routes(length, stem_length, turn_radius, hand), start_route)


## Кривые маршрутов в системе координат пути. Чистая функция: годится для призраков и тестов
static func build_routes(main_len: float, stem: float, r: float, side: float) -> Array[Curve3D]:
	var res: Array[Curve3D] = []
	var rr := clampf(r, 1.0, main_len * 0.5)             # поворот должен уместиться до оси боковой
	var s := clampf(stem, rr + 0.5, 1000.0)
	var half := main_len * 0.5
	var sd := 1.0 if side >= 0.0 else -1.0
	var a := Curve3D.new()                                # главная A -> B
	a.add_point(Vector3.ZERO, Vector3.ZERO, Vector3.ZERO)
	a.add_point(Vector3(0.0, 0.0, -main_len), Vector3.ZERO, Vector3.ZERO)
	res.append(a)
	var lead := half - rr
	var tail := s - rr
	res.append(_turn(Vector3.ZERO, Vector3(0, 0, -1), Vector3(sd, 0, 0), lead, rr, tail))                       # A -> C
	res.append(_turn(Vector3(0, 0, -main_len), Vector3(0, 0, 1), Vector3(sd, 0, 0), lead, rr, tail))           # B -> C
	return res


## Кривая: прямой участок lead по d1 от p0, дуга 90° радиуса r в сторону d2, прямой участок tail по d2.
## Четыре точки Безье: у прямых участков ручки нулевые, у дуги ручки (4/3)*tan(90°/4)*r
static func _turn(p0: Vector3, d1: Vector3, d2: Vector3, lead: float, r: float, tail: float) -> Curve3D:
	var k := ARC_K * r
	var p1 := p0 + d1 * lead
	var p2 := p1 + d1 * r + d2 * r
	var p3 := p2 + d2 * tail
	var c := Curve3D.new()
	c.add_point(p0, Vector3.ZERO, Vector3.ZERO)
	c.add_point(p1, Vector3.ZERO, d1 * k)
	c.add_point(p2, -d2 * k, Vector3.ZERO)
	c.add_point(p3, Vector3.ZERO, Vector3.ZERO)
	return c
