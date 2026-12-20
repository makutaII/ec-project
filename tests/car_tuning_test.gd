extends Node

# XX claude-car CS6 D7 (новый файл)
## Тест CarTuning: значения, умолчания из файла, отличия и запись (вкладка F3 «Car»). Запуск: tests/car_tuning_test.tscn, F6, смотреть Output. FAIL быть не должно.
## Файл умолчаний пишется во временный user://car_tuning_test.tres, игровой data/car_tuning.tres тест не трогает. Тест возвращает значения как было.

const TMP := "user://car_tuning_test.tres"

var _fails := 0


func check(title: String, ok: bool) -> void:
	if not ok:
		_fails += 1
	print(("  OK    " if ok else "  FAIL  "), title)


func _ready() -> void:
	var saved := {}
	for p in CarTuning.PARAMS:
		saved[p[0]] = CarTuning.v(p[0])
	CarTuning.use_defaults_file(TMP)   # нет такого файла: умолчания из кода
	CarTuning.reset_all()
	print("== Значения и умолчания")
	check("умолчание без файла это число из кода", CarTuning.default_of(&"fall_gravity") == CarTuning.code_default(&"fall_gravity") and CarTuning.diff().is_empty())
	CarTuning.set_v(&"fall_gravity", 500.0)
	CarTuning.set_v(&"tumble_delay", 0.1)
	var d := CarTuning.diff()
	check("отличий два", d.size() == 2)
	check("текст отличий «ключ = значение»", CarTuning.diff_text().contains("fall_gravity = 500") and CarTuning.diff_text().contains("tumble_delay = 0.1"))
	print("== Запись в умолчания")
	var r := CarTuning.save_defaults(TMP)
	check("запись прошла: %s" % String(r.message), r.ok)
	check("после записи умолчание это записанное, отличий нет", CarTuning.default_of(&"fall_gravity") == 500.0 and CarTuning.diff().is_empty())
	CarTuning.set_v(&"fall_gravity", 700.0)
	CarTuning.reset(&"fall_gravity")
	check("«R» возвращает записанное умолчание", CarTuning.v(&"fall_gravity") == 500.0)
	CarTuning.set_v(&"tumble_accel", 11.0)
	CarTuning.reset_all()
	check("«Вернуть все» возвращает записанные умолчания", CarTuning.v(&"fall_gravity") == 500.0 and CarTuning.v(&"tumble_accel") == CarTuning.code_default(&"tumble_accel"))
	print("== Возврат")
	CarTuning.use_defaults_file(CarTuning.PATH)
	for k in saved:
		CarTuning.set_v(k, saved[k])
	DirAccess.remove_absolute(TMP)
	print("== Итого: %s" % ("всё прошло" if _fails == 0 else "провалено проверок: %d" % _fails))
