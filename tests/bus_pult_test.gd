extends Node

# XX claude-wire W9b (новый файл)
## ATTN_23 W9b: пульт аксессуаров шины с независимыми выводами. Запуск: открыть tests/bus_pult_test.tscn и нажать F6.
## Результат в Output: во всех строках OK, в конце ИТОГ: OK.
## Проверяет: выводы и включатели (по одному на вывод, независимы), общую шину из выводов всех пультов, индикатор сети (нагрузка сети с шиной),
## число выводов, сейв, перемычку шины между пультами, защиту цепи по группе (мощность выводов цепи складывается), сброс защиты.

var _bad := 0
var _saved := {}


func check(label: String, cond: bool, detail: String = "") -> void:
	if not cond:
		_bad += 1
	print("  %s %s %s" % ["OK " if cond else "ОШИБКА", label, detail])


func _entity(setting: EntitySetting, pos: Vector3) -> Entity:
	var f := EntityFactory.new()
	var e := f.create_from_setting(setting)
	f.free()
	add_child(e)
	e.global_position = pos
	return e


func _lamp(pos: Vector3, watts: float) -> C_StreetLamp:
	var e := _entity(load("res://data/decor/objects/street_lamp_01.tres") as EntitySetting, pos)
	var l := e.get_comp(C_StreetLamp) as C_StreetLamp
	l.watts = watts
	return l


func _restore() -> void:
	PGM.wiring_required = _saved["wiring"]
	PGM.rules.fidelity = _saved["fidelity"]
	PGM.rules.short_protection = _saved["protection"]
	PGM.rules.supply_required = _saved["supply"]
	PGM.load_for_lights = _saved["lights"]
	PGM.bus.enabled = _saved["bus_enabled"]
	PGM.bus.tripped = _saved["bus_tripped"]
	PGM.bus.i_max = _saved["i_max"]
	PGM.mains.on = _saved["mains"]
	PGM.mains.capacity_w = _saved["cap"]
	PGM.mains.load_w = _saved["load_w"]
	PGM.mains.bus_w = _saved["bus_w"]
	PGM.mains.overloaded = _saved["over"]


func _ready() -> void:
	_saved = {"wiring": PGM.wiring_required, "fidelity": PGM.rules.fidelity, "protection": PGM.rules.short_protection, "supply": PGM.rules.supply_required,
			"lights": PGM.load_for_lights, "bus_enabled": PGM.bus.enabled, "bus_tripped": PGM.bus.tripped, "i_max": PGM.bus.i_max, "mains": PGM.mains.on,
			"cap": PGM.mains.capacity_w, "load_w": PGM.mains.load_w, "bus_w": PGM.mains.bus_w, "over": PGM.mains.overloaded}
	PGM.wiring_required = false
	PGM.rules.fidelity = DCSRules.Fidelity.P1
	PGM.rules.short_protection = DCSRules.ShortProtection.AUTO
	PGM.rules.supply_required = true
	PGM.load_for_lights = true
	PGM.mains.on = true
	PGM.bus.tripped = false

	print("== 1. Выводы и включатели")
	var ps := load("res://data/power/objects/bus_box_01.tres") as EntitySetting
	var ea := _entity(ps, Vector3(0, 0, 0))
	var eb := _entity(ps, Vector3(30, 0, 0))
	await get_tree().physics_frame
	var a := ea.get_comp(C_BusSource) as C_BusSource
	var b := eb.get_comp(C_BusSource) as C_BusSource
	check("пульты созданы, три вывода, предел 1 А", a != null and b != null and a.outputs == 3 and is_equal_approx(a.limit_a, 1.0))
	check("клеммы t1..t3: SRC шины, у каждой своё напряжение (volts_fn)", a.term(&"t3") != null and a.term(&"t4") == null and a.term(&"t1").role == PowerTerminal.Role.SRC \
			and a.term(&"t1").kind == PowerTerminal.Kind.ACCESSORY and a.term(&"t2").volts_fn.is_valid())
	check("по включателю на вывод", a._knobs.size() == 3 and a._knob_mats.size() == 3)
	check("все выводы включены, шина 12 В на каждом", PGM.terminal_volts(a.term(&"t1")) == 12.0 and PGM.terminal_volts(a.term(&"t3")) == 12.0)
	a.press_output(0)
	check("выключили вывод 1: он погас", not a.output_on(0) and PGM.terminal_volts(a.term(&"t1")) == 0.0)
	check("остальные независимы: вывод 2 и 3 работают, пульт B не тронут", a.output_on(1) and a.output_on(2) and PGM.terminal_volts(a.term(&"t2")) == 12.0 and b.output_on(0))
	a.press_output(0)
	check("включили обратно", a.output_on(0))
	var on_color := a._out_color(1)
	a.press_output(1)
	var off_color := a._out_color(1)
	a.press_output(1)
	check("цвета ручек: включён зелёный, выключен серый", on_color.g > 0.7 and off_color.g < 0.6)

	print("== 2. Общая шина из выводов всех пультов (без проводки)")
	PGM._sync_bus_from_pults(PGM._bus_pults())
	check("шесть включённых выводов: шина включена, предел 6 А", PGM.bus.enabled and is_equal_approx(PGM.bus.i_max, 6.0), str(PGM.bus.i_max))
	a.press_output(0)
	a.press_output(1)
	PGM._sync_bus_from_pults(PGM._bus_pults())
	check("два вывода пульта A выключены: предел 4 А", is_equal_approx(PGM.bus.i_max, 4.0))
	for i in 3:
		if a.output_on(i):
			a.press_output(i)
		if b.output_on(i):
			b.press_output(i)
	PGM._sync_bus_from_pults(PGM._bus_pults())
	check("все выводы выключены: шина выключена", not PGM.bus.enabled)
	for i in 3:
		a.press_output(i)
		b.press_output(i)
	PGM._sync_bus_from_pults(PGM._bus_pults())

	print("== 3. Индикатор сети")
	PGM.mains.load_w = 2.0
	PGM.mains.bus_w = 5.0
	check("нагрузка сети включает шину", is_equal_approx(PGM.mains.total_w(), 7.0))
	PGM.mains.capacity_w = 60.0
	PGM.mains.overloaded = false
	PGM.bus.tripped = false
	a._refresh()
	check("в подписи сеть с шиной и предел шины", a.state_text().contains("сеть 7.0 / 60 Вт") and a.state_text().contains("шина") and a.state_text().contains("/ 6.0 А"), a.state_text())
	check("лампа «Сеть» зелёная", a._knob_color().g > 0.7)
	PGM.mains.overloaded = true
	check("перегрузка сети: красная, подпись называет перегрузку", a._knob_color().r > 0.9 and a.state_text().contains("ПЕРЕГРУЗКА"))
	PGM.mains.overloaded = false
	PGM.mains.on = false
	check("сети нет: лампа серая, подпись «сеть выключена», выводы не отдают напряжение", a._knob_color().g < 0.6 and a.state_text().begins_with("сеть выключена") and PGM.terminal_volts(a.term(&"t1")) == 0.0)
	PGM.mains.on = true
	PGM.mains.load_w = 0.0
	PGM.mains.bus_w = 0.0

	print("== 4. Число выводов и сейв")
	check("до двух: третий вывод и ручка убраны", a.set_outputs(2) == "" and a.outputs == 2 and a.term(&"t3") == null and a._knobs.size() == 2 and a._on.size() == 2)
	await get_tree().physics_frame
	var no_freed := true
	for mn in a.mesh_nodes:
		no_freed = no_freed and is_instance_valid(mn) and not mn.is_queued_for_deletion()
	check("список мешей без освобождённых", no_freed)
	check("до четырёх: клеммы и ручки добавлены, ряд по центру", a.set_outputs(4) == "" and a.term(&"t4") != null and a._knobs.size() == 4 \
			and is_equal_approx(a.term(&"t1").position.x, -1.65) and is_equal_approx(a.term(&"t4").position.x, 1.65))
	check("вывод 4 новый: включён, volts_fn задан", a.output_on(3) and a.term(&"t4").volts_fn.is_valid())
	a.set_limit(2.5)
	a.press_output(2)
	var d := a.save_data()
	check("сейв: число выводов, предел, включатели", d["outputs"] == 4 and is_equal_approx(d["limit"], 2.5) and d["on"] == [true, true, false, true], str(d))
	a.load_data({"outputs": 2, "limit": 0.5, "on": [false, true]})
	check("загрузка: два вывода, предел 0.5, первый выключен", a.outputs == 2 and is_equal_approx(a.limit_a, 0.5) and not a.output_on(0) and a.output_on(1))
	a.load_data({"outputs": 3, "limit": 1.0, "on": [true, true, true]})
	a.set_limit(100.0)
	check("предел зажат в границы", is_equal_approx(a.limit_a, C_BusSource.MAX_LIMIT))
	a.set_limit(1.0)
	var lamp0 := _lamp(Vector3(10, 0, 10), 0.5)
	await get_tree().physics_frame
	var w0 := C_Wire.create_wire(self, a.term(&"t3"), lamp0.entity.get_comp(C_BusTerminal).terminal, PackedVector3Array())
	check("к выводу подключён потребитель", w0 != null)
	check("вывод с проводом убрать нельзя", a.set_outputs(2) != "" and a.outputs == 3)
	w0.kill_me()
	await get_tree().physics_frame
	await get_tree().physics_frame

	print("== 5. Перемычка шины")
	var t_a1 := a.term(&"t1")
	var t_b1 := b.term(&"t1")
	check("перемычка допустима между выводами разных пультов", PowerTerminal.is_bus_tie(t_a1, t_b1) and PowerTerminal.can_connect(t_a1, t_b1) and PowerTerminal.refuse_reason(t_a1, t_b1) == "")
	check("но не между выводами одного пульта", not PowerTerminal.is_bus_tie(t_a1, a.term(&"t2")))
	var rail_a := PowerTerminal.new()
	rail_a.role = PowerTerminal.Role.SRC
	var rail_b := PowerTerminal.new()
	rail_b.role = PowerTerminal.Role.SRC
	add_child(rail_a)
	add_child(rail_b)
	check("выводы рельсов (TRACK) перемычкой шины не считаются", not PowerTerminal.is_bus_tie(rail_a, rail_b))   # W9d: соединять их можно, но это не перемычка

	print("== 6. Проводные цепи: защита по группе, мощность складывается")
	PGM.wiring_required = true
	var l1 := _lamp(Vector3(10, 0, 20), 18.0)    # 1.5 А
	var l2 := _lamp(Vector3(40, 0, 20), 18.0)
	await get_tree().physics_frame
	var i1 := l1.entity.get_comp(C_BusTerminal) as C_BusTerminal
	var i2 := l2.entity.get_comp(C_BusTerminal) as C_BusTerminal
	var wa := C_Wire.create_wire(self, a.term(&"t2"), i1.terminal, PackedVector3Array())
	var wb := C_Wire.create_wire(self, b.term(&"t2"), i2.terminal, PackedVector3Array())
	PGM._solve_wiring()
	check("потребители подключены каждый к своему выводу, цепи независимы", i1.is_fed() and i2.is_fed() and i1.trace["sources"].size() == 1 and i2.trace["sources"].size() == 1)
	l1.level = 1.0
	l2.level = 0.0
	PGM._step_bus_groups(AccessoryBus.DELAY)
	check("нагрузка 1.5 А выше предела вывода 1 А: цепь A отключена защитой", a.output_tripped(1) and PGM.terminal_volts(a.term(&"t2")) == 0.0)
	check("цепь пульта B не затронута", not b.output_tripped(1) and PGM.terminal_volts(b.term(&"t2")) == 12.0)
	check("остальные выводы пульта A работают (защита по цепи, не по пульту)", not a.output_tripped(0) and not a.output_tripped(2))
	check("виртуальная шина нагрузку проводного потребителя не считает", PGM._bus_consumer_wired(l1))
	a.press_output(1)
	check("нажатие ручки сбрасывает защиту цепи", not a.output_tripped(1) and PGM.terminal_volts(a.term(&"t2")) == 12.0)
	# перемычка: мощность выводов складывается
	var tie := C_Wire.create_wire(self, a.term(&"t2"), b.term(&"t2"), PackedVector3Array([Vector3(0, 0.2, 0), Vector3(30, 0.2, 0)]))
	check("перемычка создана, выводы вышли в одну цепь", tie != null)
	PGM._solve_wiring()
	check("цепь видит оба вывода и оба пульта", PGM.tied_outputs(a.term(&"t2")).size() == 2 and i1.trace["sources"].size() == 2, str(i1.trace["sources"].size()))
	l1.level = 1.0
	PGM._step_bus_groups(AccessoryBus.DELAY)
	check("1.5 А при двух выводах по 1 А (предел 2 А): защита не срабатывает", not a.output_tripped(1) and not b.output_tripped(1))
	l2.level = 1.0
	l1.level = 1.0
	PGM._step_bus_groups(AccessoryBus.DELAY)
	check("3.0 А выше 2 А: отключены оба вывода цепи на обоих пультах", a.output_tripped(1) and b.output_tripped(1))
	b.press_output(1)
	check("сброс с любого пульта цепи сбрасывает оба", not a.output_tripped(1) and not b.output_tripped(1))
	tie.kill_me()
	await get_tree().physics_frame
	await get_tree().physics_frame
	PGM._solve_wiring()
	l1.level = 1.0
	l2.level = 0.0
	PGM._step_bus_groups(AccessoryBus.DELAY)
	check("без перемычки 1.5 А снова выше предела 1 А: цепь A отключена", a.output_tripped(1) and not b.output_tripped(1))
	a.press_output(1)

	_restore()
	print("ИТОГ: ", "OK" if _bad == 0 else "ОШИБОК %d" % _bad)
