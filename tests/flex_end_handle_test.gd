@tool
extends EditorScript

###########################
## Проверка математики ручки конца flex горок: C_FlexEndHandle.ahead_dir, target_for, C_FlexShape.end_gap_ok и levels_for (ATTN_27, шаги C9.1, C9.2)
###########################
## Запуск: открыть файл, File → Run. Сцена не нужна. Итог в Output: «OK» или список ошибок.

const TOL := 0.01


func _run() -> void:
	var errors: Array[String] = []

	# 1. Ход в конце кривой в горизонтали (Entity: вперёд это -Z)
	var straight := Curve3D.new()
	straight.add_point(Vector3(0, 0, 0))
	straight.add_point(Vector3(0, 0, -10))
	_expect_v(errors, "прямая вперёд", C_FlexEndHandle.ahead_dir(straight), Vector3(0, 0, -1))

	var rising := Curve3D.new()
	rising.add_point(Vector3(0, 0, 0))
	rising.add_point(Vector3(0, 3, -10))
	_expect_v(errors, "подъём: высота в ходе игнорируется", C_FlexEndHandle.ahead_dir(rising), Vector3(0, 0, -1))

	var side := Curve3D.new()
	side.add_point(Vector3(0, 0, 0))
	side.add_point(Vector3(10, 0, 0))
	_expect_v(errors, "прямая вправо", C_FlexEndHandle.ahead_dir(side), Vector3(1, 0, 0))

	var one := Curve3D.new()
	one.add_point(Vector3.ZERO)
	_expect_v(errors, "одна точка: вперёд", C_FlexEndHandle.ahead_dir(one), Vector3(0, 0, -1))
	_expect_v(errors, "нет кривой: вперёд", C_FlexEndHandle.ahead_dir(null), Vector3(0, 0, -1))

	# 2. Цель конца: курсор в осях Entity, плоскость начала (x вправо, y вперёд = -Z), минус смещение захвата
	_expect_v2(errors, "цель без захвата", C_FlexEndHandle.target_for(Vector3(3, 5, -7), Vector2.ZERO), Vector2(3, 7))
	_expect_v2(errors, "цель с захватом", C_FlexEndHandle.target_for(Vector3(3, 0, -7), Vector2(1, 2)), Vector2(2, 5))
	_expect_v2(errors, "назад от начала", C_FlexEndHandle.target_for(Vector3(-2, 0, 4), Vector2.ZERO), Vector2(-2, -4))

	# 3. Зазор конца: не ближе BEND_MIN_GAP (3) к началу и к последнему изгибу
	_expect_b(errors, "далеко от начала", C_FlexShape.end_gap_ok(Vector2(0, 10), Vector2.ZERO), true)
	_expect_b(errors, "ближе 3 к началу", C_FlexShape.end_gap_ok(Vector2(0, 2), Vector2.ZERO), false)
	_expect_b(errors, "ровно 3 к началу", C_FlexShape.end_gap_ok(Vector2(0, 3), Vector2.ZERO), true)
	_expect_b(errors, "ближе 3 к изгибу", C_FlexShape.end_gap_ok(Vector2(0, 10), Vector2(0, 8)), false)
	_expect_b(errors, "далеко от изгиба", C_FlexShape.end_gap_ok(Vector2(0, 10), Vector2(0, 5)), true)
	_expect_b(errors, "конец в начале", C_FlexShape.end_gap_ok(Vector2.ZERO, Vector2.ZERO), false)

	# 4. Уровни высоты конца по высоте над началом (отцепление сохраняет высоту)
	_expect_i(errors, "высота 3 при слое 1,5", C_FlexShape.levels_for(3.0, 1.5), 2)
	_expect_i(errors, "высота -1,4 при слое 1,5 округляется до -1", C_FlexShape.levels_for(-1.4, 1.5), -1)
	_expect_i(errors, "высота 0", C_FlexShape.levels_for(0.0, 1.5), 0)
	_expect_i(errors, "нулевой слой: без деления на ноль", C_FlexShape.levels_for(3.0, 0.0), 0)

	if errors.is_empty():
		print("OK: ручка конца flex: ход в конце, цель по курсору, зазор и уровни считаются верно")
	else:
		print("ОШИБКИ (%d):" % errors.size())
		for e in errors:
			print("  - ", e)


func _expect_v(errors: Array[String], name: String, got: Vector3, want: Vector3) -> void:
	if got.distance_to(want) > TOL:
		errors.append("%s: получили %s, ждали %s" % [name, got, want])


func _expect_v2(errors: Array[String], name: String, got: Vector2, want: Vector2) -> void:
	if got.distance_to(want) > TOL:
		errors.append("%s: получили %s, ждали %s" % [name, got, want])


func _expect_i(errors: Array[String], name: String, got: int, want: int) -> void:
	if got != want:
		errors.append("%s: получили %s, ждали %s" % [name, got, want])


func _expect_b(errors: Array[String], name: String, got: bool, want: bool) -> void:
	if got != want:
		errors.append("%s: получили %s, ждали %s" % [name, got, want])
