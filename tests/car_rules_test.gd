extends Node

# XX claude-car A1 (новый файл)
## Тест правил автодорог (ATTN_28 CS6, A1). Запуск: tests/car_rules_test.tscn, F6, смотреть Output. FAIL быть не должно.
## Сценарии: 1) значения пресетов по таблице плана; 2) распознавание пресета и «custom»; 3) сейв и загрузка словаря, старый сейв; 4) CSM: применение, сигнал, правка опции;
## 5) защита от мусора в словаре; 6) keep_distance это опция distance_assist (A2), левостороннее от пресета не зависит.
## Тест возвращает CSM.rules и флаги как было.

var _fails := 0
var _signals := 0


func check(title: String, ok: bool) -> void:
	if not ok:
		_fails += 1
	print(("  OK    " if ok else "  FAIL  "), title)


func _on_rules() -> void:
	_signals += 1


func _ready() -> void:
	var saved_rules := CarRules.from_dict(CSM.rules.to_dict())
	var saved_keep := CSM.keep_distance
	var saved_hand := CSM.left_hand

	print("== 1. Пресеты")
	var s := CarPresets.make(CarPresets.SIMPLE)
	var d := CarPresets.make(CarPresets.STANDARD)
	var r := CarPresets.make(CarPresets.REALISTIC)
	check("Простой: виртуальный контроллер, помощи, нет аварий, разворот, ничего не нужно, без аккумулятора",
			s.virtual_controller and s.distance_assist and s.merge_assist and not s.crashes and s.end_of_road == CarRules.EndOfRoad.TURN_AROUND \
			and not s.sensors_required and not s.devices_required and not s.battery and is_equal_approx(s.emergency_timeout, 10.0))
	check("Стандарт: контроллер объектом, помощи, аварии, стоп, всё нужно, без аккумулятора",
			not d.virtual_controller and d.distance_assist and d.merge_assist and d.crashes and d.end_of_road == CarRules.EndOfRoad.HALT \
			and d.sensors_required and d.devices_required and not d.battery and is_equal_approx(d.emergency_timeout, 30.0))
	check("Реалистичный: помощей нет, аварии, уход по инерции, всё нужно, аккумулятор",
			not r.virtual_controller and not r.distance_assist and not r.merge_assist and r.crashes and r.end_of_road == CarRules.EndOfRoad.COAST \
			and r.sensors_required and r.devices_required and r.battery and is_equal_approx(r.emergency_timeout, 60.0))
	check("идентификаторы пресетов в объектах", s.preset == &"simple" and d.preset == &"standard" and r.preset == &"realistic")
	check("неизвестный id даёт Стандарт", CarPresets.make(&"nope").preset == &"standard")
	check("порядок и названия пресетов", CarPresets.ORDER.size() == 3 and CarPresets.ORDER[0] == &"simple" and CarPresets.TITLES[&"standard"] == "Стандарт" and CarPresets.TITLES[&"custom"] == "Пользовательский")

	print("== 2. Распознавание")
	check("каждый пресет распознаётся сам", CarPresets.identify(s) == &"simple" and CarPresets.identify(d) == &"standard" and CarPresets.identify(r) == &"realistic")
	var c := CarPresets.make(CarPresets.STANDARD)
	c.crashes = false
	check("Стандарт без аварий не равен ни одному пресету: custom", CarPresets.identify(c) == &"custom")
	c.crashes = true
	check("опцию вернули: снова Стандарт", CarPresets.identify(c) == &"standard")
	check("same_options не смотрит на поле preset", CarPresets.make(CarPresets.STANDARD).same_options(CarRules.from_dict({"preset": "custom"})))

	print("== 3. Словарь и сейв")
	var back := CarRules.from_dict(r.to_dict())
	check("круг словаря: Реалистичный сохраняется полностью", back.preset == &"realistic" and back.same_options(r))
	check("круг словаря: Простой", CarRules.from_dict(s.to_dict()).same_options(s))
	var old := CarRules.from_dict({})
	check("пустой словарь (сейв до CS6): Стандарт", old.preset == &"standard" and old.same_options(d))

	print("== 4. CSM")
	CSM.rules_changed.connect(_on_rules)
	_signals = 0
	CSM.apply_preset(CarPresets.REALISTIC)
	check("пресет применён и пришёл сигнал", CSM.rules.preset == &"realistic" and CSM.rules.battery and _signals == 1)
	CSM.set_option(&"battery", false)
	check("правка опции: пресет стал custom, сигнал", CSM.rules.preset == &"custom" and not CSM.rules.battery and _signals == 2)
	CSM.set_option(&"battery", true)
	check("опцию вернули: снова Реалистичный", CSM.rules.preset == &"realistic" and _signals == 3)
	CSM.set_option(&"left_hand", true)
	check("чужой ключ не принимается", CSM.rules.preset == &"realistic" and _signals == 3)
	CSM.set_option(&"end_of_road", int(CarRules.EndOfRoad.HALT))
	check("перечисление правится числом", CSM.rules.end_of_road == CarRules.EndOfRoad.HALT and CSM.rules.preset == &"custom")
	var st := CSM.save_state()
	CSM.apply_preset(CarPresets.SIMPLE)
	CSM.load_state(st)
	check("сейв и загрузка возвращают правила", CSM.rules.preset == &"custom" and CSM.rules.end_of_road == CarRules.EndOfRoad.HALT and CSM.rules.battery)
	CSM.load_state({})
	check("пустое состояние (сейв до CS6): Стандарт", CSM.rules.preset == &"standard")
	CSM.rules_changed.disconnect(_on_rules)

	print("== 5. Мусор в словаре")
	var junk := CarRules.from_dict({"end_of_road": 99, "emergency_timeout": -5.0})
	check("перечисление и время приводятся к допустимым", junk.end_of_road == CarRules.EndOfRoad.COAST and junk.emergency_timeout == 0.0)
	var big := CarRules.from_dict({"emergency_timeout": 9999.0})
	check("слишком большое время обрезается", is_equal_approx(big.emergency_timeout, 600.0))

	print("== 6. Поведение не тронуто")
	CSM.apply_preset(CarPresets.STANDARD)
	check("A2: контроль дистанции это опция distance_assist: в Стандарте включён", CSM.keep_distance and CSM.rules.distance_assist)
	CSM.apply_preset(CarPresets.REALISTIC)
	check("в Реалистичном выключен", not CSM.keep_distance)
	check("левостороннее не зависит от пресета", CSM.left_hand == saved_hand)
	CSM.apply_preset(CarPresets.REALISTIC)
	CSM.keep_distance = true
	check("запись keep_distance пишет опцию и переключает пресет на custom", CSM.rules.distance_assist and CSM.rules.preset == &"custom")

	CSM.apply_rules(saved_rules)
	CSM.keep_distance = saved_keep
	print("ИТОГ: ", "OK" if _fails == 0 else "ОШИБОК %d" % _fails)
