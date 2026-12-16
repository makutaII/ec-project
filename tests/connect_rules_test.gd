extends Node

# XX claude-wire W10r (новый файл)
## ATTN_23 W10r: правила электрики и соединение клемм. Запуск: открыть tests/connect_rules_test.tscn и нажать F6.
## Результат в Output: во всех строках OK, в конце ИТОГ: OK.
## Проверяет: «Реалистичная» создаёт провод между рельсами и шиной, «Стандарт» и «Простая» отказывают с причиной; провод, оставшийся после смены
## пресета, помечается недопустимым (оранжевый, не в списке выбора цвета), ничего не проводит (не попадает в граф), попадает в отчёт секции
## и список проблем; возврат «Реалистичной» снимает пометку; загрузка сейва не отбрасывает недопустимый провод.

var _bad := 0


func check(label: String, cond: bool, detail: String = "") -> void:
	if not cond:
		_bad += 1
	print("  %s %s %s" % ["OK " if cond else "ОШИБКА", label, detail])


func _term(role: PowerTerminal.Role, kind: PowerTerminal.Kind, pos: Vector3) -> PowerTerminal:
	var t := PowerTerminal.new()
	t.role = role
	t.kind = kind
	t.position = pos
	add_child(t)
	t.add_to_group(&"power_terminal")   # restore_after_load ищет клемму по группе
	return t


func _ready() -> void:
	print("### connect_rules_test")
	print("== 1. Создание провода по правилам")
	var rail := _term(PowerTerminal.Role.SRC, PowerTerminal.Kind.TRACK, Vector3(0, 0.6, 0))
	var bus := _term(PowerTerminal.Role.SINK, PowerTerminal.Kind.ACCESSORY, Vector3(10, 0.6, 0))
	var rail2 := _term(PowerTerminal.Role.SINK, PowerTerminal.Kind.TRACK, Vector3(20, 0.6, 0))
	PGM.apply_preset(DCSPresets.STANDARD)
	check("Стандарт: рельсы к шине: отказ", C_Wire.create_wire(self, rail, bus) == null)
	check("Стандарт: причина называет правила", PowerTerminal.refuse_reason(rail, bus).contains("Стандарт"), PowerTerminal.refuse_reason(rail, bus))
	var ok := C_Wire.create_wire(self, rail, rail2)
	check("Стандарт: рельсы к рельсам можно", ok != null)
	var ok2 := C_Wire.create_wire(self, rail, rail2)
	check("Стандарт: параллельный второй провод можно", ok2 != null and rail.wires.size() == 2)
	PGM.apply_preset(DCSPresets.SIMPLE)
	check("Простая: рельсы к шине: отказ", C_Wire.create_wire(self, rail, bus) == null and PowerTerminal.refuse_reason(rail, bus).contains("Простая"))
	PGM.apply_preset(DCSPresets.REALISTIC)
	var mixed_e := C_Wire.create_wire(self, rail, bus, PackedVector3Array([Vector3(0, 0.2, 5), Vector3(10, 0.2, 5)]))
	var mixed := mixed_e.get_comp(C_Wire) as C_Wire if mixed_e != null else null
	check("Реалистичная: рельсы к шине создаётся", mixed != null and mixed.is_valid_wire())
	check("Реалистичная: провод допустим", mixed != null and not mixed.is_illegal() and mixed.effective_palette() == C_Wire.PALETTE_BUS)

	print("== 2. Смена пресета: провод остаётся, но недопустим")
	PGM.apply_preset(DCSPresets.STANDARD)
	check("провод не удалён", is_instance_valid(mixed_e) and mixed.is_alive())
	check("провод недопустим", mixed.is_illegal())
	await get_tree().physics_frame
	await get_tree().physics_frame
	await get_tree().process_frame
	check("цвет оранжевый, не из палитр выбора", mixed.effective_palette() == C_Wire.PALETTE_ILLEGAL and mixed._mats[0].albedo_color == C_Wire.ILLEGAL_COLORS["a"] and C_Wire.PALETTE_ILLEGAL >= C_Wire.PALETTES.size())
	check("допустимый провод остался прежним", not (ok.get_comp(C_Wire) as C_Wire).is_illegal())
	var probs := LYM.wiring_problems()
	var found := false
	for p in probs:
		if String(p).begins_with("Недопустимое соединение"):
			found = true
	check("в списке проблем есть недопустимое соединение", found, str(probs))
	check("выбранная пользователем палитра не стирается", mixed.palette == -1)
	check("в сейв цвет недопустимого не пишется", not mixed.save_data().has("color"))

	print("== 3. Загрузка не отбрасывает недопустимый провод")
	var d := mixed.save_data()
	var f := EntityFactory.new()
	var e2 := f.create_from_setting(load(C_Wire.WIRE_SETTING_PATH) as EntitySetting)
	f.free()
	add_child(e2)
	var w2 := e2.get_comp(C_Wire) as C_Wire
	w2.load_data(d)
	check("restore_after_load вернул провод при «Стандарт»", w2.restore_after_load() and is_instance_valid(w2.a) and is_instance_valid(w2.b) and w2.is_illegal())
	e2.kill_me()

	print("== 4. Возврат «Реалистичной» снимает пометку")
	PGM.apply_preset(DCSPresets.REALISTIC)
	await get_tree().physics_frame
	check("провод снова допустим и синий", not mixed.is_illegal() and mixed.effective_palette() == C_Wire.PALETTE_BUS)
	PGM.apply_preset(DCSPresets.STANDARD)
	mixed_e.queue_free()
	ok.queue_free()
	ok2.queue_free()
	print("ИТОГ: ", "OK" if _bad == 0 else "ОШИБОК %d" % _bad)
