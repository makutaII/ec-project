class_name CarContact extends RefCounted

# XX claude-car CS6 D7 (новый файл)
###########################
## CarContact. Точный контакт двух кузовов-прямоугольников на плоскости (D7: упор и толкание машин)
###########################
## Кузов это прямоугольник: центр, курс (единичный вектор вперёд в плоскости XZ как Vector2(x, z)), полудлина, полуширина. Движущийся кузов A
## коснётся неподвижного B через расстояние t вдоль dir, когда вектор t*dir попадёт в выпуклую оболочку разностей точек B - A (сумма Минковского).
## Так кузовы упираются друг в друга по контуру, а не по габариту центров: повёрнутая поперёк машина считается по ширине, а не по длине.

## Сколько пройдёт A по dir до касания B: 0 уже перекрываются, INF не заденет
static func travel(a: Vector2, fa: Vector2, la: float, wa: float, b: Vector2, fb: Vector2, lb: float, wb: float, dir: Vector2) -> float:
	var ca := _corners(fa, la, wa)
	var cb := _corners(fb, lb, wb)
	var pts := PackedVector2Array()
	for q in cb:
		for p in ca:
			pts.append(b - a + q - p)
	var hull := Geometry2D.convex_hull(pts)
	if hull.size() > 1 and hull[0] == hull[hull.size() - 1]:
		hull.remove_at(hull.size() - 1)
	if hull.size() < 3:
		return INF
	if Geometry2D.is_point_in_polygon(Vector2.ZERO, hull):
		return 0.0
	return _ray_to_hull(hull, dir)


## Расстояние по лучу из начала координат вдоль dir до первого ребра выпуклой оболочки, INF если луч мимо. Считаем в float (двойная точность):
## отрезок длиной 1e5 в Vector2 (одинарная точность) давал ошибку в сотые доли ю
static func _ray_to_hull(hull: PackedVector2Array, dir: Vector2) -> float:
	var len_d := dir.length()
	if len_d <= 0.0:
		return INF
	var dx: float = dir.x / len_d
	var dy: float = dir.y / len_d
	var best := INF
	for i in hull.size():
		var p := hull[i]
		var q := hull[(i + 1) % hull.size()]
		var ex: float = q.x - p.x
		var ey: float = q.y - p.y
		var den: float = dx * ey - dy * ex
		if absf(den) < 1.0e-9:
			continue
		var t: float = (p.x * ey - p.y * ex) / den
		var u: float = (p.x * dy - p.y * dx) / den
		if t >= 0.0 and u >= -1.0e-6 and u <= 1.0 + 1.0e-6:
			best = minf(best, t)
	return best


static func _corners(f: Vector2, l: float, w: float) -> Array[Vector2]:
	var u := f.normalized() * l
	var s := Vector2(-f.y, f.x).normalized() * w
	return [u + s, u - s, -u + s, -u - s]


## Сколько надо пройти кузову A по dir, чтобы выйти из перекрытия с B (поезд выталкивает машину перед собой): 0 не перекрываются, INF не выйдет
static func exit_distance(a: Vector2, fa: Vector2, la: float, wa: float, b: Vector2, fb: Vector2, lb: float, wb: float, dir: Vector2) -> float:
	var ca := _corners(fa, la, wa)
	var cb := _corners(fb, lb, wb)
	var pts := PackedVector2Array()
	for q in cb:
		for p in ca:
			pts.append(b - a + q - p)
	var hull := Geometry2D.convex_hull(pts)
	if hull.size() > 1 and hull[0] == hull[hull.size() - 1]:
		hull.remove_at(hull.size() - 1)
	if hull.size() < 3 or not Geometry2D.is_point_in_polygon(Vector2.ZERO, hull):
		return 0.0
	return _ray_to_hull(hull, dir)
