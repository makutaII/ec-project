@tool
extends EditorScript

###########################
## Проверка зоны «перегрузка» и замыкания с набором высоты (ATTN_27, шаг C8.4)
###########################
## Запуск: открыть файл, File → Run. Сцена не нужна. Итог в Output: «OK» или список ошибок.
## Зона «перегрузка» в подсветке flex красит участки, где на расчётной скорости нагрузка вагона (RideDynamics) выходит за пределы
## схода: отрыв (n ниже airtime_min_load) или вылет через борт (|l| выше side_load_max).

const TOL := 0.01
const G_EFF := 19.6   # G_ROLL · grade_k (9,8 · 2)


func _run() -> void:
	var errors: Array[String] = []

	# 1. Условие нарушения: те же пределы, что у схода (n < n_min или |l| > l_max)
	_expect_bool(errors, "в норме", RideDynamics.exceeds(Vector2(1.0, 0.0), 0.0, 1.2), false)
	_expect_bool(errors, "отрыв n < 0", RideDynamics.exceeds(Vector2(-0.1, 0.0), 0.0, 1.2), true)
	_expect_bool(errors, "ровно на пределе n", RideDynamics.exceeds(Vector2(0.0, 0.0), 0.0, 1.2), false)
	_expect_bool(errors, "боковая справа", RideDynamics.exceeds(Vector2(1.0, 1.3), 0.0, 1.2), true)
	_expect_bool(errors, "боковая слева (знак не важен)", RideDynamics.exceeds(Vector2(1.0, -1.3), 0.0, 1.2), true)
	# Vector2 хранит float32: 1,2 в нём больше, чем 1,2 в double, и «ровно на пределе» давало бы true. 1,25 точно представимо
	_expect_bool(errors, "ровно на пределе l", RideDynamics.exceeds(Vector2(1.0, 1.25), 0.0, 1.25), false)
	_expect_bool(errors, "чуть выше предела l", RideDynamics.exceeds(Vector2(1.0, 1.3), 0.0, 1.25), true)

	# 2. Горб радиуса 10: κ вниз 1/R, «верх» вверх. n = 1 − v²/(R·g). На v 12: 0,27 (норма), на v 15: −0,15 (отрыв)
	var crest_k := Vector3(0.0, -0.1, 0.0)
	var up := Vector3.UP
	var right := Vector3.RIGHT
	_expect(errors, "горб R10, v 12: n", RideDynamics.loads(12.0, crest_k, up, right, G_EFF).x, 1.0 - 144.0 / (10.0 * G_EFF), 0.001)
	_expect_bool(errors, "горб R10, v 12: в норме", RideDynamics.exceeds(RideDynamics.loads(12.0, crest_k, up, right, G_EFF), 0.0, 1.2), false)
	_expect_bool(errors, "горб R10, v 15: отрыв", RideDynamics.exceeds(RideDynamics.loads(15.0, crest_k, up, right, G_EFF), 0.0, 1.2), true)

	# 3. Плоский поворот R 8 без крена: l = v²/(R·g_eff). На v 12 это 0,92 (норма), на v 14 это 1,25 (вылет через борт)
	var turn_k := Vector3(0.125, 0.0, 0.0)
	_expect(errors, "поворот R8, v 12: l", RideDynamics.loads(12.0, turn_k, up, right, G_EFF).y, 144.0 * 0.125 / G_EFF, 0.001)
	_expect_bool(errors, "поворот R8, v 12: в норме", RideDynamics.exceeds(RideDynamics.loads(12.0, turn_k, up, right, G_EFF), 0.0, 1.2), false)
	_expect_bool(errors, "поворот R8, v 14: вылет через борт", RideDynamics.exceeds(RideDynamics.loads(14.0, turn_k, up, right, G_EFF), 0.0, 1.2), true)

	# 4. Замыкание кольца с набором высоты: flex соединяет цепной подъём 15° (уклон tan 15° = 0,268) с верхней полкой (уклон 0).
	# Прямая длиной 20, набор 4. Эрмит по высоте: концы и уклоны концов точные, горб не круче предела горок 0,7
	var pts := PackedVector2Array()
	for i in 21:
		pts.append(Vector2(0.0, float(i)))
	var slope := tan(deg_to_rad(15.0))
	var ring := FlexSolver.to_curve3d(pts, 0.0, 4.0, slope, 0.0)
	var curve: Curve3D = ring.curve
	var L: float = ring.length
	_expect(errors, "замыкание: высота начала", FlexSolver.y_at(0.0, L, 0.0, 4.0, slope, 0.0), 0.0)
	_expect(errors, "замыкание: набор высоты 4", FlexSolver.y_at(L, L, 0.0, 4.0, slope, 0.0), 4.0)
	_expect(errors, "замыкание: уклон в начале как у цепного подъёмника", FlexSolver.grade_at(0.0, L, 0.0, 4.0, slope, 0.0), slope, 0.001)
	_expect(errors, "замыкание: уклон в конце как у полки", FlexSolver.grade_at(L, L, 0.0, 4.0, slope, 0.0), 0.0, 0.001)
	_expect_bool(errors, "замыкание: уклон в пределах горок (0,7)", float(ring.max_grade) <= 0.7, true)
	_expect_bool(errors, "замыкание: подъём с цепи не круче 15° по максимуму", float(ring.max_grade) < 0.35, true)

	# 5. Горб замыкания: плавный выход на полку на малой скорости в норме, на большой это зона «перегрузка» (отрыв на горбе)
	var baked := RideDynamics.bake(curve)
	var n_slow := _min_n(baked, L, 6.0)
	var n_fast := _min_n(baked, L, 40.0)
	_expect_bool(errors, "горб замыкания: на v 6 нагрузка в норме (n > 0,8)", n_slow > 0.8, true)
	_expect_bool(errors, "горб замыкания: на v 40 отрыв (n < 0)", n_fast < 0.0, true)
	_expect_bool(errors, "горб замыкания: v 6 не в зоне перегрузки", n_slow >= 0.0, true)
	_expect_bool(errors, "горб замыкания: скорость растёт, запас падает", n_fast < n_slow, true)

	if errors.is_empty():
		print("OK")
	else:
		print("ОШИБКИ (%d):" % errors.size())
		for e in errors:
			print("  - ", e)


## Минимальная нормальная нагрузка по запечённому профилю на скорости speed. Базис мира единичный: кривая в локальных осях
func _min_n(baked: Dictionary, length: float, speed: float) -> float:
	var worst := INF
	var steps := int(length / 0.5)
	for i in range(1, steps):
		var smp := RideDynamics.sample(baked, 0.5 * float(i))
		var ld := RideDynamics.loads(speed, smp.kappa as Vector3, smp.up as Vector3, smp.right as Vector3, G_EFF)
		worst = minf(worst, ld.x)
	return worst


func _expect(errors: Array[String], what: String, got: float, want: float, tol: float = TOL) -> void:
	if absf(got - want) > tol:
		errors.append("%s: получено %f, ожидалось %f" % [what, got, want])


func _expect_bool(errors: Array[String], what: String, got: bool, want: bool) -> void:
	if got != want:
		errors.append("%s: получено %s, ожидалось %s" % [what, str(got), str(want)])
