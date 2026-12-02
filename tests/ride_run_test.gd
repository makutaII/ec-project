@tool
extends EditorScript

###########################
## Проверка заезда RideRun (ATTN_27, шаг C9)
###########################
## Запуск: открыть файл, File → Run. Сцена не нужна. Итог в Output: «OK» или список ошибок.

const TOL := 0.001


func _run() -> void:
	var errors: Array[String] = []

	# 1. Часы идут только после первого пинка; пока ждём, показатели не копятся
	var r := RideRun.new()
	_expect_bool(errors, "новый заезд ждёт пинка", r.phase == RideRun.Phase.IDLE, true)
	r.tick(1.0, 9.0, 2.0, 0.5, false)
	_expect(errors, "до пинка время 0", r.time, 0.0)
	_expect(errors, "до пинка скорость не копится", r.max_speed, 0.0)
	r.kick()
	_expect_bool(errors, "первый пинок запускает часы", r.phase == RideRun.Phase.RUNNING, true)
	_expect(errors, "первый пинок считается", float(r.kicks), 1.0)
	r.kick()
	r.kick()
	_expect(errors, "повторные пинки считаются в любой точке", float(r.kicks), 3.0)

	# 2. Показатели: время, максимумы, воздух
	r.tick(0.5, 4.0, 1.0, -0.3, false)
	r.tick(0.5, 12.5, 2.4, 0.8, false)
	r.tick(0.25, 9.0, 0.1, -1.1, true)
	_expect(errors, "время", r.time, 1.25)
	_expect(errors, "максимум скорости", r.max_speed, 12.5)
	_expect(errors, "максимум прижатия", r.max_n, 2.4)
	_expect(errors, "максимум боковой по модулю", r.max_l, 1.1)
	_expect(errors, "время в воздухе", r.air_time, 0.25)

	# 3. Финиш: круг за кругом. Круг не последний: заезд идёт, последний: финиш, дальше часы стоят и пинки не считаются
	var f := RideRun.new()
	f.laps_target = 2
	f.kick()
	f.tick(1.0, 5.0, 1.0, 0.0, false)
	_expect_bool(errors, "первый круг не финиш", f.lap(), false)
	_expect_bool(errors, "после первого круга идёт заезд", f.phase == RideRun.Phase.RUNNING, true)
	f.tick(1.0, 5.0, 1.0, 0.0, false)
	_expect_bool(errors, "последний круг: финиш", f.lap(), true)
	_expect_bool(errors, "фаза финиш", f.phase == RideRun.Phase.FINISHED, true)
	f.tick(5.0, 5.0, 1.0, 0.0, false)
	f.kick()
	_expect(errors, "после финиша время стоит", f.time, 2.0)
	_expect(errors, "после финиша пинки не считаются", float(f.kicks), 1.0)
	_expect_bool(errors, "после финиша метка круга ничего не делает", f.lap(), false)

	# 4. Провал: причина запоминается, часы встают; повторный провал и финиш после провала ничего не меняют
	var p := RideRun.new()
	p.kick()
	p.tick(2.0, 8.0, 1.0, 0.0, false)
	p.fail({"reason": "airtime", "speed": 11.0})
	_expect_bool(errors, "фаза провал", p.phase == RideRun.Phase.FAILED, true)
	_expect_bool(errors, "причина провала", str(p.fail_info.get("reason")) == "airtime", true)
	p.fail({"reason": "side"})
	p.finish()
	_expect_bool(errors, "причина первого провала остаётся", str(p.fail_info.get("reason")) == "airtime", true)
	_expect_bool(errors, "финиш после провала не работает", p.phase == RideRun.Phase.FAILED, true)
	p.tick(3.0, 8.0, 1.0, 0.0, false)
	_expect(errors, "после провала время стоит", p.time, 2.0)
	_expect_bool(errors, "провал виден как «конец заезда»", p.is_over(), true)

	# 5. Провал до пинка невозможен (заезд не начался), финиш до пинка тоже
	var q := RideRun.new()
	q.fail({"reason": "x"})
	q.finish()
	_expect_bool(errors, "до пинка провал не принимается", q.phase == RideRun.Phase.IDLE, true)

	# 6. reset возвращает всё в начало
	p.reset()
	_expect_bool(errors, "reset: ждёт пинка", p.phase == RideRun.Phase.IDLE, true)
	_expect(errors, "reset: время", p.time, 0.0)
	_expect(errors, "reset: пинки", float(p.kicks), 0.0)
	_expect_bool(errors, "reset: причина очищена", p.fail_info.is_empty(), true)

	# 7. Лучшее время: первый результат лучший, дальше только быстрее; нулевое время не результат
	_expect_bool(errors, "первый результат лучший", RideRun.improves(0.0, 42.0), true)
	_expect_bool(errors, "быстрее лучшего", RideRun.improves(42.0, 41.9), true)
	_expect_bool(errors, "медленнее лучшего", RideRun.improves(42.0, 43.0), false)
	_expect_bool(errors, "равное время не улучшение", RideRun.improves(42.0, 42.0), false)
	_expect_bool(errors, "нулевое время не результат", RideRun.improves(0.0, 0.0), false)

	# 8. Время для экрана и строки состояния
	_expect_str(errors, "0 секунд", RideRun.format_time(0.0), "0:00.00")
	_expect_str(errors, "5,5 с", RideRun.format_time(5.5), "0:05.50")
	_expect_str(errors, "минута с хвостом", RideRun.format_time(72.34), "1:12.34")
	_expect_str(errors, "отрицательное это ноль", RideRun.format_time(-3.0), "0:00.00")
	var s := RideRun.new()
	_expect_bool(errors, "строка ожидания про пинок", s.status_text().contains("пните"), true)
	s.kick()
	s.tick(12.34, 5.0, 1.0, 0.0, false)
	_expect_bool(errors, "строка заезда с временем", s.status_text().contains("0:12.34"), true)
	s.finish()
	s.is_best = true
	_expect_bool(errors, "строка финиша с рекордом", s.status_text().contains("лучшее время"), true)
	_expect_bool(errors, "показатели: пинки", s.metrics_text().contains("пинков 1"), true)
	var fl := RideRun.new()
	fl.kick()
	fl.tick(3.0, 5.0, 1.0, 0.0, false)
	fl.fail({"reason": "stalled"})
	_expect_bool(errors, "строка провала с причиной", fl.status_text().contains("остановился"), true)

	if errors.is_empty():
		print("OK")
	else:
		print("ОШИБКИ (%d):" % errors.size())
		for e in errors:
			print("  - ", e)


func _expect(errors: Array[String], what: String, got: float, want: float) -> void:
	if absf(got - want) > TOL:
		errors.append("%s: получено %f, ожидалось %f" % [what, got, want])


func _expect_bool(errors: Array[String], what: String, got: bool, want: bool) -> void:
	if got != want:
		errors.append("%s: получено %s, ожидалось %s" % [what, str(got), str(want)])


func _expect_str(errors: Array[String], what: String, got: String, want: String) -> void:
	if got != want:
		errors.append("%s: получено «%s», ожидалось «%s»" % [what, got, want])
