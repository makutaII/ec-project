extends Node

# XX claude-wire W10a (новый файл)
## ATTN_23 W10a: острова проводки (WireIslands). Запуск: открыть tests/wire_islands_test.tscn и нажать F6.
## Результат в Output: во всех строках OK, в конце ИТОГ: OK.
## Проверяет: остров это связная группа клемм по проводам (цепочка, петля, параллельные провода); разные группы разные острова; склейка
## при добавлении провода; роли и виды клемм острова; пересборка по запросу; в PGM острова собираются из допустимых проводов, недопустимый
## по правилам («Стандарт») провод в остров не входит, «Реалистичная» берёт и смешанный провод.

var _bad := 0


func check(label: String, cond: bool, detail: String = "") -> void:
	if not cond:
		_bad += 1
	print("  %s %s %s" % ["OK " if cond else "ОШИБКА", label, detail])


func _term(role: PowerTerminal.Role, kind: PowerTerminal.Kind, pos := Vector3.ZERO) -> PowerTerminal:
	var t := PowerTerminal.new()
	t.role = role
	t.kind = kind
	t.position = pos
	add_child(t)
	return t


func _ready() -> void:
	print("### wire_islands_test")
	var a := _term(PowerTerminal.Role.SRC, PowerTerminal.Kind.TRACK, Vector3(0, 0.6, 0))
	var b := _term(PowerTerminal.Role.SINK, PowerTerminal.Kind.TRACK, Vector3(10, 0.6, 0))
	var c := _term(PowerTerminal.Role.SINK, PowerTerminal.Kind.TRACK, Vector3(20, 0.6, 0))
	var d := _term(PowerTerminal.Role.SRC, PowerTerminal.Kind.ACCESSORY, Vector3(30, 0.6, 0))
	var e := _term(PowerTerminal.Role.SINK, PowerTerminal.Kind.ACCESSORY, Vector3(40, 0.6, 0))
	var f := _term(PowerTerminal.Role.DEV_IN, PowerTerminal.Kind.TRACK, Vector3(50, 0.6, 0))

	print("== 1. Пустой набор и мусор")
	var isl := WireIslands.new()
	check("пусто: островов нет, клемма вне острова", isl.count() == 0 and isl.island_of(a) == -1)
	isl.add_wire(a, a)
	isl.add_wire(null, a)
	isl.add_wire(a, null)
	check("провод сам с собой и пустой конец игнорируются", isl.count() == 0)
	check("несуществующий остров даёт пустые списки", isl.terminals(0).is_empty() and isl.wires(5).is_empty() and isl.sources(-1).is_empty())

	print("== 2. Цепочка, разные группы, петля, параллельные провода")
	isl.add_wire(a, b)
	isl.add_wire(b, c)
	isl.add_wire(d, e)
	check("две группы: два острова", isl.count() == 2)
	check("цепочка a, b, c в одном острове", isl.connected(a, c) and isl.island_of(a) == isl.island_of(b))
	check("группа d, e отдельно", isl.connected(d, e) and not isl.connected(a, d))
	check("в цепочке три клеммы", isl.terminals(isl.island_of(a)).size() == 3)
	check("клемма без проводов вне островов", isl.island_of(f) == -1)
	isl.add_wire(c, a)   # петля
	isl.add_wire(a, b)   # параллельный второй провод
	check("петля и параллельный провод остров не размножают", isl.count() == 2 and isl.terminals(isl.island_of(a)).size() == 3)
	check("в острове все четыре провода (цепочка, петля, параллель)", isl.wires(isl.island_of(a)).size() == 4)

	print("== 3. Склейка и пересборка")
	check("до склейки a и d в разных островах", not isl.connected(a, d))
	isl.add_wire(c, d)
	check("провод между группами склеивает их: один остров", isl.count() == 1 and isl.connected(a, e))
	check("в склеенном острове пять клемм", isl.terminals(0).size() == 5)

	print("== 4. Роли и виды клемм острова")
	var id := isl.island_of(a)
	check("источники: a (рельсы) и d (шина)", isl.sources(id).size() == 2 and isl.sources(id).has(a) and isl.sources(id).has(d))
	check("потребители: b, c, e", isl.sinks(id).size() == 3 and isl.sinks(id).has(e))
	check("приборных клемм нет", isl.device_terminals(id).is_empty())
	var kinds := isl.kinds(id)
	check("виды острова: рельсы и шина", kinds.size() == 2 and kinds.has(PowerTerminal.Kind.TRACK) and kinds.has(PowerTerminal.Kind.ACCESSORY))
	var src_kinds := isl.kinds(id, [PowerTerminal.Role.SRC])
	check("виды источников острова тоже два: смешение источников", src_kinds.size() == 2)
	isl.add_wire(e, f)
	check("клемма прибора входит в остров и видна в device_terminals", isl.device_terminals(isl.island_of(f)).has(f))
	isl.clear()
	check("clear очищает", isl.count() == 0 and isl.island_of(a) == -1)

	print("== 5. Острова в PGM")
	var rail := _term(PowerTerminal.Role.SRC, PowerTerminal.Kind.TRACK, Vector3(0, 0.6, 20))
	var rail2 := _term(PowerTerminal.Role.SINK, PowerTerminal.Kind.TRACK, Vector3(10, 0.6, 20))
	var bus := _term(PowerTerminal.Role.SINK, PowerTerminal.Kind.ACCESSORY, Vector3(20, 0.6, 20))
	PGM.apply_preset(DCSPresets.REALISTIC)
	var w1 := C_Wire.create_wire(self, rail, rail2)
	var w2 := C_Wire.create_wire(self, rail, bus, PackedVector3Array([Vector3(0, 0.2, 25), Vector3(20, 0.2, 25)]))
	PGM._solve_wiring()
	check("Реалистичная: рельсы и шина одним проводом в одном острове", PGM.islands.connected(rail, bus) and PGM.islands.connected(rail, rail2))
	check("остров смешанный: источник рельсов, потребители обоих видов", PGM.islands.kinds(PGM.islands.island_of(rail), [PowerTerminal.Role.SINK]).size() == 2)
	PGM.apply_preset(DCSPresets.STANDARD)   # apply_rules сам пересобирает проводку
	check("Стандарт: недопустимый провод в остров не входит", not PGM.islands.connected(rail, bus) and PGM.islands.island_of(bus) == -1)
	check("Стандарт: допустимый провод остался в острове", PGM.islands.connected(rail, rail2))
	PGM.apply_preset(DCSPresets.REALISTIC)
	check("возврат «Реалистичной» вернул смешанный провод в остров", PGM.islands.connected(rail, bus))
	PGM.apply_preset(DCSPresets.STANDARD)
	w1.queue_free()
	w2.queue_free()
	await get_tree().process_frame
	PGM._solve_wiring()
	check("провода удалены: островов у этих клемм нет", PGM.islands.island_of(rail) == -1 and PGM.islands.island_of(rail2) == -1)
	print("ИТОГ: ", "OK" if _bad == 0 else "ОШИБОК %d" % _bad)
