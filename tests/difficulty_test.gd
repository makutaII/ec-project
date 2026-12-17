extends Node

# XX claude-diff L0 (новый файл)
## Тест реестра уровней сложности (ATTN_30, L0). Запуск: tests/difficulty_test.tscn, F6, смотреть Output. FAIL быть не должно.
## Сценарии: 1) состав реестра и строки опций; 2) уровень применяется ко всем системам; 3) правка опции даёт «custom» и обратно;
## 4) расхождение систем; 5) уровень восстанавливается из словарей сейва. Тест возвращает правила как было.

var _fails := 0
var _signals := 0


func check(title: String, ok: bool) -> void:
	if not ok:
		_fails += 1
	print(("  OK    " if ok else "  FAIL  "), title)


func _on_level(_level: StringName) -> void:
	_signals += 1


func _ready() -> void:
	var saved_power := DCSRules.from_dict(PGM.rules.to_dict())
	var saved_road := CarRules.from_dict(CSM.rules.to_dict())
	Difficulty.level_changed.connect(_on_level)

	print("== 1. Реестр")
	check("зарегистрированы электрика и автодороги", not Difficulty.find(&"power").is_empty() and not Difficulty.find(&"road").is_empty())
	var keys_ok := true
	for s in Difficulty.systems():
		var rules: Resource = s.rules.call()
		for o: Dictionary in s.options:
			keys_ok = keys_ok and o.key in rules
	check("у каждой строки есть такая опция в правилах", keys_ok)

	print("== 2. Уровни")
	for id in Difficulty.ORDER:
		_signals = 0
		Difficulty.apply_level(id)
		check("уровень %s: обе системы, один сигнал" % id,
				Difficulty.level() == id and PGM.rules.preset == id and CSM.rules.preset == id and _signals == 1)
	Difficulty.apply_level(Difficulty.CUSTOM)
	check("«custom» не применяется", Difficulty.level() == Difficulty.REALISTIC)

	print("== 3. Правка опции")
	Difficulty.apply_level(Difficulty.STANDARD)
	Difficulty.set_option(&"road", &"crashes", false)
	check("опция автодорог: custom", Difficulty.is_custom() and not CSM.rules.crashes)
	Difficulty.set_option(&"road", &"crashes", true)
	check("вернули: Стандарт", Difficulty.level() == Difficulty.STANDARD)
	Difficulty.set_option(&"power", &"wiring_required", true)
	check("опция электрики: custom и пресет custom", Difficulty.is_custom() and PGM.rules.wiring_required and PGM.rules.preset == &"custom")
	Difficulty.set_option(&"power", &"wiring_required", false)
	check("вернули: Стандарт", Difficulty.level() == Difficulty.STANDARD and PGM.rules.preset == &"standard")

	print("== 4. Расхождение систем")
	CSM.apply_preset(CarPresets.SIMPLE)
	check("системы на разных пресетах: custom", Difficulty.is_custom())

	print("== 5. Сейв")
	Difficulty.apply_level(Difficulty.REALISTIC)
	var power := PGM.rules.to_dict()
	var road := CSM.save_state()
	Difficulty.apply_level(Difficulty.SIMPLE)
	PGM.apply_rules(DCSRules.from_dict(power))
	CSM.load_state(road)
	check("загрузка правил возвращает уровень", Difficulty.level() == Difficulty.REALISTIC)

	PGM.apply_rules(saved_power)
	CSM.apply_rules(saved_road)
	Difficulty.level_changed.disconnect(_on_level)
	print("Ошибок: %d" % _fails)
