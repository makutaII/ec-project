@tool
extends EditorScript

###########################
## Проверка привода трака горок RideDriveMath (ATTN_27, шаги C7.1 и C7.2)
###########################
## Запуск: открыть файл, File → Run. Сцена не нужна. Итог в Output: «OK» или список ошибок.
## u: скорость вагона вдоль привода (u > 0 едет туда, куда тянет привод).

const TOL := 0.01
const G := 9.8


func _run() -> void:
	var errors: Array[String] = []

	# 1. Ускорение: стоит (u = 0), цель 3,5, gain 4: 14, но не больше a_max 12 (формулы те же при любом gain)
	_expect(errors, "старт: предел a_max", RideDriveMath.accel(0.0, 3.5, 4.0, 12.0), 12.0)
	# около цели: gain · (target − u) = 4 · 0,5 = 2
	_expect(errors, "около цели", RideDriveMath.accel(3.0, 3.5, 4.0, 12.0), 2.0)
	# на цели и быстрее цели: 0 (цепь не тормозит)
	_expect(errors, "на цели", RideDriveMath.accel(3.5, 3.5, 4.0, 12.0), 0.0)
	_expect(errors, "быстрее цели", RideDriveMath.accel(10.0, 3.5, 4.0, 12.0), 0.0)
	# встречный вагон (u < 0) получает предел
	_expect(errors, "встречный: предел", RideDriveMath.accel(-5.0, 12.0, 3.0, 10.0), 10.0)
	# отрицательный предел не даёт обратной силы
	_expect(errors, "a_max < 0 это 0", RideDriveMath.accel(0.0, 3.5, 4.0, -1.0), 0.0)

	# 2. Знак: привод к концу кривой (1), тележка едет к концу при current_speed > 0 (1): +1; любая из двух развёрнута: −1
	_expect(errors, "знак ++", RideDriveMath.sign_to_chassis(1.0, 1.0), 1.0)
	_expect(errors, "знак +−", RideDriveMath.sign_to_chassis(1.0, -1.0), -1.0)
	_expect(errors, "знак −+", RideDriveMath.sign_to_chassis(-1.0, 1.0), -1.0)
	_expect(errors, "знак −−", RideDriveMath.sign_to_chassis(-1.0, -1.0), 1.0)

	# 3. Собачка: откат (u < 0) обнуляется, ход вперёд и покой остаются; sgn = 0 это «собачки нет»
	_expect(errors, "собачка: откат", RideDriveMath.pawl(-2.0, 1.0), 0.0)
	_expect(errors, "собачка: вперёд", RideDriveMath.pawl(2.0, 1.0), 2.0)
	_expect(errors, "собачка: знак −1, откат", RideDriveMath.pawl(2.0, -1.0), 0.0)
	_expect(errors, "собачка: знак −1, вперёд", RideDriveMath.pawl(-2.0, -1.0), -2.0)
	_expect(errors, "собачки нет", RideDriveMath.pawl(-2.0, 0.0), -2.0)

	# 4. Подъём 15° одной точкой массы (m = 1): уклон G · grade_k · sin θ, трение 0,04 · G.
	# Цепь 12 вытягивает и держит скорость цепи, назад не катится; цепь 3 слабее уклона 5,1: вагон стоит (собачка), не откатывается
	var strong := _lift(12.0, 3.5, 20.0, 2.0, 15.0, 0.0, 20.0)
	# просадка под уклоном (5,07 + трение 0,39) / gain 20 = 0,27: скорость между 3,1 и 3,5
	_expect_ge(errors, "цепь 12: скорость цепи не ниже 3,1", strong.x, 3.1)
	_expect_lt(errors, "цепь 12: скорость цепи не выше цели", strong.x, 3.5001)
	_expect_ge(errors, "цепь 12: назад не катится", strong.y, -0.0001)
	var weak := _lift(3.0, 3.5, 20.0, 2.0, 15.0, 0.0, 20.0)
	_expect(errors, "цепь 3 слабее уклона: стоит", weak.x, 0.0)
	_expect_ge(errors, "цепь 3: назад не катится", weak.y, -0.0001)

	# 5. Вагон, въехавший быстрее цепи (8), цепь не тормозит: скорость падает только от уклона и трения
	var fast := _lift(12.0, 3.5, 20.0, 2.0, 15.0, 8.0, 0.3)
	_expect_lt(errors, "быстрый вагон: цепь не тормозит (тормозит только уклон)", fast.x, 8.0)
	_expect_ge(errors, "быстрый вагон: ещё едет", fast.x, 5.0)

	# 6. Бустер на ровном: разгон до цели 12 за вменяемое время и не больше цели
	var boost := _flat_boost(10.0, 12.0, 6.0, 0.0, 6.0)
	_expect_ge(errors, "бустер: вышел на скорость (просадка от трения 0,39 / gain 6 = 0,07)", boost, 11.8)
	_expect_lt(errors, "бустер: не выше цели", boost, 12.0001)

	# 7. Бустер навстречу (u = −6 против привода): за секунду останавливает вагон и выталкивает назад
	var rev := _flat_boost(10.0, 12.0, 6.0, -6.0, 1.0)
	_expect_ge(errors, "встречный бустер: вагон остановлен и вытолкнут (u больше нуля)", rev, 0.0)

	# 8. Колёса бустера (C7.2): обод вёз вагон по direction. Правое колесо вращается против левого, знак зависит от direction,
	# скорость обода target: ω = target / R
	_expect(errors, "колесо справа, direction +1", RideDriveMath.wheel_omega(12.0, 1.0, 0.4, 1.0), -30.0)
	_expect(errors, "колесо слева, direction +1", RideDriveMath.wheel_omega(12.0, 1.0, 0.4, -1.0), 30.0)
	_expect(errors, "колесо справа, direction −1", RideDriveMath.wheel_omega(12.0, -1.0, 0.4, 1.0), 30.0)
	_expect(errors, "радиус 0 это нет вращения", RideDriveMath.wheel_omega(12.0, 1.0, 0.0, 1.0), 0.0)

	# 9. Лента цепи (C7.2): число сечений вдоль кривой, не меньше двух
	_expect(errors, "лента 10 с шагом 0,5", float(RideDriveMath.ribbon_steps(10.0, 0.5)), 21.0)
	_expect(errors, "лента 10,2 с шагом 0,5", float(RideDriveMath.ribbon_steps(10.2, 0.5)), 22.0)
	_expect(errors, "очень короткая лента", float(RideDriveMath.ribbon_steps(0.1, 0.5)), 2.0)

	if errors.is_empty():
		print("OK")
	else:
		print("ОШИБКИ (%d):" % errors.size())
		for e in errors:
			print("  - ", e)


## Подъём с цепью, одна точка массы 1. Возвращает Vector2(скорость в конце, минимальная скорость за время)
## u это скорость вдоль привода (в гору). Тот же порядок, что в C_Chassis: сила, интегрирование, собачка
func _lift(a_max: float, target: float, gain: float, grade_k: float, slope_deg: float, u0: float, seconds: float) -> Vector2:
	var incline := G * grade_k * sin(deg_to_rad(slope_deg))
	var friction := G * 0.04
	var u := u0
	var u_min := u0
	var dt := 1.0 / 60.0
	for i in int(seconds / dt):
		var a := RideDriveMath.accel(u, target, gain, a_max)
		var f := a - incline
		var move_sign := signf(u) if u != 0.0 else signf(f)
		var net := f - friction * move_sign
		var nu := u + net * dt
		if move_sign != 0.0 and signf(nu) != move_sign and absf(f) < absf(friction * move_sign):
			nu = 0.0
		u = RideDriveMath.pawl(nu, 1.0)
		u_min = minf(u_min, u)
	return Vector2(u, u_min)


## Бустер на ровном (без уклона, трение 0,04 · G, собачки нет). Скорость в конце, u вдоль привода
func _flat_boost(a_max: float, target: float, gain: float, u0: float, seconds: float) -> float:
	var friction := G * 0.04
	var u := u0
	var dt := 1.0 / 60.0
	for i in int(seconds / dt):
		var a := RideDriveMath.accel(u, target, gain, a_max)
		var move_sign := signf(u) if u != 0.0 else signf(a)
		var nu := u + (a - friction * move_sign) * dt
		u = nu
	return u


func _expect(errors: Array[String], what: String, got: float, want: float, tol: float = TOL) -> void:
	if absf(got - want) > tol:
		errors.append("%s: получено %f, ожидалось %f" % [what, got, want])


func _expect_ge(errors: Array[String], what: String, got: float, min_v: float) -> void:
	if got < min_v:
		errors.append("%s: получено %f, ожидалось не меньше %f" % [what, got, min_v])


func _expect_lt(errors: Array[String], what: String, got: float, max_v: float) -> void:
	if got >= max_v:
		errors.append("%s: получено %f, ожидалось меньше %f" % [what, got, max_v])
