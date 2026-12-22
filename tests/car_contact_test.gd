extends Node

# XX claude-car CS6 D7 (новый файл)
## Тест контакта кузовов (CarContact, D7). Запуск: tests/car_contact_test.tscn, F6, смотреть Output. FAIL быть не должно.

var _fails := 0


func check(title: String, ok: bool) -> void:
	if not ok:
		_fails += 1
	print(("  OK    " if ok else "  FAIL  "), title)


func _ready() -> void:
	var fwd := Vector2(0.0, -1.0)   # курс вдоль -Z в плоскости XZ
	var side := Vector2(1.0, 0.0)
	var a := Vector2.ZERO
	print("== Контакт кузовов 5 x 2.6 (полудлина 2.5, полуширина 1.3)")
	check("впереди вдоль: расстояние между центрами минус обе полудлины = 5", absf(CarContact.travel(a, fwd, 2.5, 1.3, Vector2(0, -10), fwd, 2.5, 1.3, fwd) - 5.0) < 0.001)
	check("впереди боком (повёрнута на 90°): минус полудлина и полуширина = 6.2", absf(CarContact.travel(a, fwd, 2.5, 1.3, Vector2(0, -10), side, 2.5, 1.3, fwd) - 6.2) < 0.001)
	check("сбоку мимо (5 ю в сторону): не заденет", CarContact.travel(a, fwd, 2.5, 1.3, Vector2(5, -10), fwd, 2.5, 1.3, fwd) == INF)
	check("задевает краем (2 ю в сторону, ширины 2.6 вместе): заденет", CarContact.travel(a, fwd, 2.5, 1.3, Vector2(2, -10), fwd, 2.5, 1.3, fwd) < 6.0)
	check("уже перекрываются: 0", CarContact.travel(a, fwd, 2.5, 1.3, Vector2(0, -3), fwd, 2.5, 1.3, fwd) == 0.0)
	check("сзади: не заденет", CarContact.travel(a, fwd, 2.5, 1.3, Vector2(0, 10), fwd, 2.5, 1.3, fwd) == INF)
	var diag := Vector2(1.0, -1.0).normalized()
	var want_diag := 10.0 - 2.5 - (2.5 + 1.3) * sqrt(0.5)   # ближний угол повёрнутого кузова
	check("повёрнута на 45°: касание ближним углом (%.3f)" % want_diag, absf(CarContact.travel(a, fwd, 2.5, 1.3, Vector2(0, -10), diag, 2.5, 1.3, fwd) - want_diag) < 0.01)
	print("== Выход из перекрытия")
	check("перекрылись на 2 ю: чтобы выйти вперёд-назад по ходу надо пройти 2 ю (B сзади, идём от него)", absf(CarContact.exit_distance(a, fwd, 2.5, 1.3, Vector2(0, -3), fwd, 2.5, 1.3, Vector2(0, 1)) - 2.0) < 0.001)
	check("не перекрываются: 0", CarContact.exit_distance(a, fwd, 2.5, 1.3, Vector2(0, -10), fwd, 2.5, 1.3, Vector2(0, 1)) == 0.0)
	print("== Итого: %s" % ("всё прошло" if _fails == 0 else "провалено проверок: %d" % _fails))
