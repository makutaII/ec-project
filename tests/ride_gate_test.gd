@tool
extends EditorScript

###########################
## Проверка линии финиша RideGateLogic и кругов RideRun (ATTN_27, шаг C9.2)
###########################
## Запуск: открыть файл, File → Run. Сцена не нужна. Итог в Output: «OK» или список ошибок.

const TOL := 0.001


func _run() -> void:
	var errors: Array[String] = []

	# 1. Один кадр: сработала только взведённая линия, занятая тележкой; взводится, когда на ней никого нет
	_expect_bool(errors, "взведена и занята: срабатывает", RideGateLogic.step(true, true).fire, true)
	_expect_bool(errors, "срабатывание снимает взвод", RideGateLogic.step(true, true).armed, false)
	_expect_bool(errors, "не взведена и занята: не срабатывает", RideGateLogic.step(false, true).fire, false)
	_expect_bool(errors, "не взведена и свободна: взводится", RideGateLogic.step(false, false).armed, true)
	_expect_bool(errors, "взведена и свободна: не срабатывает", RideGateLogic.step(true, false).fire, false)
	_expect_bool(errors, "начало: на линии стоит вагон, не взведена", RideGateLogic.initial_armed(true), false)
	_expect_bool(errors, "начало: на линии пусто, взведена", RideGateLogic.initial_armed(false), true)

	# 2. Сцепка из трёх вагонов проезжает линию: занято много кадров подряд, срабатывание ровно одно
	var armed := RideGateLogic.initial_armed(false)
	var fires := 0
	for occ in [false, true, true, true, true, true, false, false]:
		var r := RideGateLogic.step(armed, occ)
		armed = r.armed
		fires += 1 if r.fire else 0
	_expect(errors, "проезд сцепки: одно срабатывание", float(fires), 1.0)
	_expect_bool(errors, "после проезда линия снова взведена", armed, true)

	# 3. Старт на линии «Старт и финиш»: вагон съехал, объехал круг, вернулся: засчитывается только возврат
	armed = RideGateLogic.initial_armed(true)
	fires = 0
	for occ in [true, true, false, false, false, true, true, false]:
		var r := RideGateLogic.step(armed, occ)
		armed = r.armed
		fires += 1 if r.fire else 0
	_expect(errors, "старт на линии не считается, возврат считается", float(fires), 1.0)

	# 4. Три круга с одной линией: два круга, потом финиш; время каждого круга копится; после финиша метки не считаются
	var run := RideRun.new()
	run.laps_target = 3
	run.kick()
	run.tick(10.0, 5.0, 1.0, 0.0, false)
	_expect_bool(errors, "круг 1 не финиш", run.lap(), false)
	run.tick(12.5, 5.0, 1.0, 0.0, false)
	_expect_bool(errors, "круг 2 не финиш", run.lap(), false)
	run.tick(9.0, 5.0, 1.0, 0.0, false)
	_expect_bool(errors, "круг 3 финиш", run.lap(), true)
	_expect(errors, "кругов пройдено", float(run.laps), 3.0)
	_expect(errors, "время круга 1", run.lap_times[0], 10.0)
	_expect(errors, "время круга 2", run.lap_times[1], 12.5)
	_expect(errors, "время круга 3", run.lap_times[2], 9.0)
	_expect(errors, "общее время", run.time, 31.5)
	_expect_bool(errors, "после финиша метка ничего не делает", run.lap(), false)
	_expect(errors, "после финиша круги не растут", float(run.laps), 3.0)

	# 5. Лучшее время: финиш 31,5, потом 33 (хуже), потом 30 (лучше)
	var best := 0.0
	_expect_bool(errors, "первый финиш лучший", RideRun.improves(best, 31.5), true)
	best = 31.5
	_expect_bool(errors, "33 хуже 31,5", RideRun.improves(best, 33.0), false)
	_expect_bool(errors, "30 лучше 31,5", RideRun.improves(best, 30.0), true)

	# 6. reset чистит время кругов, но число кругов цели остаётся (его ставит сессия по линиям)
	run.reset()
	_expect(errors, "reset: времена кругов очищены", float(run.lap_times.size()), 0.0)
	_expect(errors, "reset: цель кругов осталась", float(run.laps_target), 3.0)
	run.kick()
	run.tick(4.0, 5.0, 1.0, 0.0, false)
	run.lap()
	_expect(errors, "после reset первый круг считается от нуля", run.lap_times[0], 4.0)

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
