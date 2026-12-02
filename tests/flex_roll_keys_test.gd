@tool
extends EditorScript

###########################
## Проверка крена по ключам (ATTN_27, шаг C8.5: кольца крена на начале, конце и ручках flex)
###########################
## Запуск: открыть файл, File → Run. Сцена не нужна. Итог в Output: «OK» или список ошибок.
## Ключ крена это Vector2(доля длины 0..1, крен в градусах). Между ключами крен идёт линейно.

const TOL := 0.001


func _run() -> void:
	var errors: Array[String] = []

	# 1. Интерполяция: два ключа на концах это прежнее линейное скручивание
	var ends: Array[Vector2] = [Vector2(0.0, 0.0), Vector2(1.0, 30.0)]
	_expect(errors, "начало", TrackMeshBuilder.roll_interp(ends, 0.0), 0.0)
	_expect(errors, "середина", TrackMeshBuilder.roll_interp(ends, 0.5), 15.0)
	_expect(errors, "конец", TrackMeshBuilder.roll_interp(ends, 1.0), 30.0)

	# 2. Ключ в середине (ручка со своим креном): крен проходит через него и ломается в нём
	var mid: Array[Vector2] = [Vector2(0.0, 0.0), Vector2(0.5, 40.0), Vector2(1.0, 0.0)]
	_expect(errors, "до ручки", TrackMeshBuilder.roll_interp(mid, 0.25), 20.0)
	_expect(errors, "на ручке", TrackMeshBuilder.roll_interp(mid, 0.5), 40.0)
	_expect(errors, "после ручки", TrackMeshBuilder.roll_interp(mid, 0.75), 20.0)

	# 3. Крайние случаи: нет ключей это 0; один ключ даёт его значение везде; вне ключей берётся ближайший; ключи в одной точке
	var none: Array[Vector2] = []
	_expect(errors, "нет ключей", TrackMeshBuilder.roll_interp(none, 0.4), 0.0)
	var one: Array[Vector2] = [Vector2(0.5, 12.0)]
	_expect(errors, "один ключ до", TrackMeshBuilder.roll_interp(one, 0.0), 12.0)
	_expect(errors, "один ключ после", TrackMeshBuilder.roll_interp(one, 1.0), 12.0)
	var inner: Array[Vector2] = [Vector2(0.3, 10.0), Vector2(0.7, 30.0)]
	_expect(errors, "до первого ключа", TrackMeshBuilder.roll_interp(inner, 0.1), 10.0)
	_expect(errors, "после последнего ключа", TrackMeshBuilder.roll_interp(inner, 0.9), 30.0)
	var twin: Array[Vector2] = [Vector2(0.0, 0.0), Vector2(0.5, 10.0), Vector2(0.5, 50.0), Vector2(1.0, 50.0)]
	_expect(errors, "две ручки в одной точке не делят на ноль", TrackMeshBuilder.roll_interp(twin, 0.5), 10.0)
	_expect(errors, "после двух ручек в одной точке", TrackMeshBuilder.roll_interp(twin, 0.75), 50.0)

	# 4. Запись в наклон точек кривой: пять точек стоят на долях 0, 0,25, 0,5, 0,75, 1. Ключи на концах дают то же, что apply_roll
	var a := _curve5()
	var b := _curve5()
	TrackMeshBuilder.apply_roll(a, 0.0, 30.0)
	TrackMeshBuilder.apply_roll_keys(b, ends)
	for i in 5:
		_expect(errors, "ключи на концах как apply_roll, точка %d" % i, b.get_point_tilt(i), a.get_point_tilt(i))
	var c := _curve5()
	TrackMeshBuilder.apply_roll_keys(c, mid)
	_expect(errors, "точка 1 до ручки", rad_to_deg(c.get_point_tilt(1)), 20.0)
	_expect(errors, "точка 2 на ручке", rad_to_deg(c.get_point_tilt(2)), 40.0)
	_expect(errors, "точка 4 в конце", rad_to_deg(c.get_point_tilt(4)), 0.0)
	# И roll_at читает это обратно (радианы): на середине кривой 40°
	_expect(errors, "roll_at на ручке", rad_to_deg(TrackMeshBuilder.roll_at(c, 5.0, 10.0)), 40.0)

	if errors.is_empty():
		print("OK")
	else:
		print("ОШИБКИ (%d):" % errors.size())
		for e in errors:
			print("  - ", e)


## Прямая из пяти точек через 2,5 ю: длина 10
func _curve5() -> Curve3D:
	var cv := Curve3D.new()
	for i in 5:
		cv.add_point(Vector3(0.0, 0.0, -2.5 * float(i)))
	return cv


func _expect(errors: Array[String], what: String, got: float, want: float) -> void:
	if absf(got - want) > TOL:
		errors.append("%s: получено %f, ожидалось %f" % [what, got, want])
