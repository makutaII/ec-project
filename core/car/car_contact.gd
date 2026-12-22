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
	var d := dir.normalized()
	var far := d * 1.0e5
	var best := INF
	for i in hull.size():
		var hit: Variant = Geometry2D.segment_intersects_segment(Vector2.ZERO, far, hull[i], hull[(i + 1) % hull.size()])
		if hit != null:
			best = minf(best, (hit as Vector2).length())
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
	var far := dir.normalized() * 1.0e5
	var best := INF
	for i in hull.size():
		var hit: Variant = Geometry2D.segment_intersects_segment(Vector2.ZERO, far, hull[i], hull[(i + 1) % hull.size()])
		if hit != null:
			best = minf(best, (hit as Vector2).length())
	return best
