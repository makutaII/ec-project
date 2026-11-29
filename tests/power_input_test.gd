extends Node

# XX claude-wire W8b (новый файл)
## ATTN_23 W8b: входы потребителей (C_PowerInput) и питающая сеть пульта. Запуск: открыть tests/power_input_test.tscn и нажать F6.
## Результат в Output: во всех строках OK, в конце ИТОГ: OK.
## Проверяет: напряжения PGM.terminal_volts, вход по виду (C_BusTerminal, C_SupplyTerminal, C_SignalTerminal, PowerInputSetting), потери на резисторе и диоде,
## полярность, состояния входа, сигнал по ИЛИ на лету, питающую сеть пульта (PGM._update_supply, PowerSolver.voltage_of с PowerSource.supplied).

var _bad := 0
var _saved := {}


func check(label: String, cond: bool, detail: String = "") -> void:
	if not cond:
		_bad += 1
	print("  %s %s %s" % ["OK " if cond else "ОШИБКА", label, detail])


func _term(role: PowerTerminal.Role, kind: PowerTerminal.Kind, pos := Vector3.ZERO) -> PowerTerminal:
	var t := PowerTerminal.new()
	t.role = role
	t.kind = kind
	add_child(t)
	t.position = pos
	return t


func _entity(setting: PowerInputSetting, pos: Vector3) -> Entity:
	var s := EntitySetting.new()
	s.key = &"power_input_test"
	s.category = &"building"
	s.components.append(IdentitySetting.new())
	s.components.append(setting)
	var f := EntityFactory.new()
	var e := f.create_from_setting(s)
	f.free()
	add_child(e)
	e.global_position = pos
	return e


func _setting(kind: PowerTerminal.Kind, nominal := -1.0, polar := false, current := 0.02) -> PowerInputSetting:
	var st := PowerInputSetting.new()
	st.kind = kind
	st.nominal_v = nominal
	st.polarity_sensitive = polar
	st.current_a = current
	return st


class Part extends RefCounted:
	var ri: PowerTerminal
	var drop_v := 0.0
	var ohm := 0.0
	var flip := false

	func links(_t: PowerTerminal) -> Array:
		return [{"terminal": ri, "flip": flip, "via": self, "drop_v": drop_v, "ohm": ohm}]


## Вход, подключённый к источнику через необязательное устройство с потерями. Возвращает вход
func _wire_input(inp: C_PowerInput, src: PowerTerminal, drop_v := 0.0, ohm := 0.0, flip := false, twist := false) -> void:
	var g := DeviceGraph.new()
	if drop_v == 0.0 and ohm == 0.0 and not flip:
		g.add_wire(src, inp.terminal, twist)
	else:
		var ro := _term(PowerTerminal.Role.DEV_OUT, inp.kind)
		var ri := _term(PowerTerminal.Role.DEV_IN, inp.kind)
		var p := Part.new()
		p.ri = ri
		p.drop_v = drop_v
		p.ohm = ohm
		p.flip = flip
		ro.link_fn = Callable(p, "links")
		g.add_wire(inp.terminal, ro, twist)
		g.add_wire(ri, src, false)
		inp.set_meta(&"keep_part", p)   # устройство живёт, пока жив вход
	inp.apply_trace(g.trace(inp.terminal, inp.kind))


func _ready() -> void:
	_saved = {"solver_supply": PowerSolver.supply_required, "bus_enabled": PGM.bus.enabled, "bus_tripped": PGM.bus.tripped, "mains": PGM.mains.on, "wiring": PGM.wiring_required, "supply": PGM.rules.supply_required}
	PGM.bus.enabled = true
	PGM.bus.tripped = false
	PGM.mains.on = true
	PGM.rules.supply_required = true
	PowerSolver.supply_required = true

	print("== 1. Напряжения источников")
	var bus_src := _term(PowerTerminal.Role.SRC, PowerTerminal.Kind.ACCESSORY)
	var mains_src := _term(PowerTerminal.Role.SRC, PowerTerminal.Kind.SUPPLY)
	var sig_a := _term(PowerTerminal.Role.SRC, PowerTerminal.Kind.SIGNAL)
	var sig_b := _term(PowerTerminal.Role.SRC, PowerTerminal.Kind.SIGNAL)
	check("шина 12 В при включённой шине и сети", is_equal_approx(PGM.terminal_volts(bus_src), 12.0), str(PGM.terminal_volts(bus_src)))
	check("сеть 230 В, пока она включена", is_equal_approx(PGM.terminal_volts(mains_src), PGM.MAINS_VOLTS))
	var v_off := PGM.terminal_volts(sig_a)
	sig_a.level = true
	var v_on := PGM.terminal_volts(sig_a)
	sig_a.level = false
	check("сигнал 0 без уровня и 5 В с уровнем", v_off == 0.0 and is_equal_approx(v_on, PGM.SIGNAL_VOLTS))
	PGM.mains.on = false
	check("сеть выключена: сеть 0, шина при supply_required тоже 0", PGM.terminal_volts(mains_src) == 0.0 and PGM.terminal_volts(bus_src) == 0.0)
	PGM.mains.on = true
	PGM.bus.enabled = false
	check("шина выключена: 0", PGM.terminal_volts(bus_src) == 0.0)
	PGM.bus.enabled = true

	print("== 2. Вход по виду и профиль")
	var e_bus := _entity(_setting(PowerTerminal.Kind.ACCESSORY), Vector3(10, 0, 0))
	var e_sup := _entity(_setting(PowerTerminal.Kind.SUPPLY), Vector3(20, 0, 0))
	var e_sig := _entity(_setting(PowerTerminal.Kind.SIGNAL), Vector3(30, 0, 0))
	await get_tree().physics_frame
	var ib := e_bus.get_comp(C_BusTerminal) as C_BusTerminal
	var isup := e_sup.get_comp(C_SupplyTerminal) as C_SupplyTerminal
	var isig := e_sig.get_comp(C_SignalTerminal) as C_SignalTerminal
	check("настройка создаёт нужный компонент по виду", ib != null and isup != null and isig != null)
	check("вид клемм и ключи: bus, supply, signal", ib.terminal.kind == PowerTerminal.Kind.ACCESSORY and ib.terminal.key == &"bus" and isup.terminal.kind == PowerTerminal.Kind.SUPPLY \
			and isup.terminal.key == &"supply" and isig.terminal.kind == PowerTerminal.Kind.SIGNAL and isig.terminal.key == &"signal")
	check("номинал по умолчанию: шина 12, сеть 230, сигнал 0", is_equal_approx(ib.nominal_v, 12.0) and is_equal_approx(isup.nominal_v, PGM.MAINS_VOLTS) and isig.nominal_v == 0.0)
	check("профиль сигнала: логика", isig.demand == C_PowerInput.Demand.LOGIC)
	check("в группе power_input все три, в bus_terminal только шина", ib.is_in_group(&"power_input") and isup.is_in_group(&"power_input") and isig.is_in_group(&"power_input") \
			and ib.is_in_group(&"bus_terminal") and not isup.is_in_group(&"bus_terminal"))
	check("PGM.input_for находит вход по виду", PGM.input_for(e_bus, C_BusTerminal) == ib and PGM.input_for(e_bus, C_SupplyTerminal) == null and PGM.input_for(null, C_BusTerminal) == null)

	print("== 3. Шина: потери и полярность")
	_wire_input(ib, bus_src)
	check("напрямую: 12 В, доля 1, работает", is_equal_approx(ib.volts(), 12.0) and is_equal_approx(ib.ratio(), 1.0) and ib.powered() and ib.state() == &"ok")
	_wire_input(ib, bus_src, 0.7)
	check("диод 0.7 В: 11.3 В", is_equal_approx(ib.volts(), 11.3) and ib.powered())
	_wire_input(ib, bus_src, 0.0, 100.0)
	check("резистор 100 Ом при 20 мА: падение 2 В, 10 В, работает", is_equal_approx(ib.volts(), 10.0) and ib.powered(), str(ib.volts()))
	_wire_input(ib, bus_src, 0.0, 400.0)
	check("резистор 400 Ом: 4 В, меньше половины номинала, не работает, состояние low", is_equal_approx(ib.volts(), 4.0) and not ib.powered() and ib.state() == &"low")
	ib.current_a = 0.0
	check("ток 0: резистор не роняет напряжение", is_equal_approx(ib.volts(), 12.0))
	ib.current_a = 0.02
	var e_led := _entity(_setting(PowerTerminal.Kind.ACCESSORY, 12.0, true), Vector3(40, 0, 0))
	await get_tree().physics_frame
	var led := e_led.get_comp(C_BusTerminal) as C_BusTerminal
	_wire_input(led, bus_src, 0.0, 0.0, true)
	check("светодиод, полярность перевёрнута: не работает, состояние reversed", led.flipped() and not led.polarity_ok() and not led.powered() and led.state() == &"reversed")
	_wire_input(led, bus_src, 0.0, 0.0, false, true)
	check("светодиод, скрутка провода: тоже перевёрнута", not led.powered())
	_wire_input(ib, bus_src, 0.0, 0.0, true)
	check("лампа без чувствительности к полярности работает при перевёрнутой", ib.flipped() and ib.powered())
	var e_over := _entity(_setting(PowerTerminal.Kind.ACCESSORY, 3.0), Vector3(50, 0, 0))
	await get_tree().physics_frame
	var ov := e_over.get_comp(C_BusTerminal) as C_BusTerminal
	_wire_input(ov, bus_src)
	check("светодиод на 3 В без резистора: перенапряжение, состояние over", ov.state() == &"over" and ov.ratio() > C_PowerInput.OVER_RATIO)
	_wire_input(ov, bus_src, 0.0, 450.0)
	check("с резистором 450 Ом: 12 - 9 = 3 В, норма", is_equal_approx(ov.volts(), 3.0) and ov.state() == &"ok")
	var unwired := _entity(_setting(PowerTerminal.Kind.ACCESSORY), Vector3(60, 0, 0))
	await get_tree().physics_frame
	var uw := unwired.get_comp(C_BusTerminal) as C_BusTerminal
	check("вход без провода: unwired, не работает", uw.state() == &"unwired" and not uw.powered())
	PGM.bus.enabled = false
	check("шина выключена: dead", ib.state() == &"dead" and not ib.powered())
	PGM.bus.enabled = true

	print("== 4. Сигнал по ИЛИ, без пересчёта графа")
	var g := DeviceGraph.new()
	g.add_wire(sig_a, isig.terminal, false)
	g.add_wire(sig_b, isig.terminal, false)
	isig.apply_trace(g.trace(isig.terminal, PowerTerminal.Kind.SIGNAL))
	check("два выхода дошли, уровня нет: сигнала нет", (isig.trace["sources"] as Array).size() == 2 and not isig.signal_level() and not isig.powered())
	sig_b.level = true
	check("уровень на втором выходе: сигнал есть без пересчёта графа", isig.signal_level() and isig.powered() and isig.state() == &"ok")
	sig_a.level = true
	sig_b.level = false
	check("ИЛИ: хватает любого выхода", isig.signal_level())
	sig_a.level = false
	check("оба сняты: сигнала нет", not isig.signal_level())

	print("== 5. Питающая сеть пульта")
	PGM.wiring_required = true
	var psrc := PowerSource.new()
	var out := PowerOutput.new()
	out.label = 9001
	out.command = 50
	psrc.outputs.append(out)
	psrc.owner = isup   # вход сети сам Component: владелец-источник даёт сущность
	PGM.sources.append(psrc)
	PGM._update_supply()
	check("с правилами и клеммой, провода нет: пульт не запитан", not psrc.supplied)
	check("решатель: напряжение вывода 0 без питания по проводу", PowerSolver.voltage_of(psrc, out, PGM.mains) == 0.0)
	_wire_input(isup, mains_src)
	PGM._update_supply()
	check("провод до сети: пульт запитан", psrc.supplied and PowerSolver.voltage_of(psrc, out, PGM.mains) > 0.0)
	PGM.mains.on = false
	PGM._update_supply()
	check("сеть выключена: пульт без питания", not psrc.supplied and PowerSolver.voltage_of(psrc, out, PGM.mains) == 0.0)
	PGM.mains.on = true
	PGM.wiring_required = false
	PGM._update_supply()
	check("правило проводки выключено: пульт питается виртуально", psrc.supplied)
	PGM.wiring_required = true
	psrc.owner = null
	PGM._update_supply()
	check("пульт без клеммы сети питается виртуально", psrc.supplied)
	PGM.sources.erase(psrc)

	PGM.bus.enabled = _saved["bus_enabled"]
	PGM.bus.tripped = _saved["bus_tripped"]
	PGM.mains.on = _saved["mains"]
	PGM.wiring_required = _saved["wiring"]
	PGM.rules.supply_required = _saved["supply"]
	PowerSolver.supply_required = _saved["solver_supply"]
	print("ИТОГ: ", "OK" if _bad == 0 else "ОШИБОК %d" % _bad)
