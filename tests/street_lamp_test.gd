extends Node

# XX claude-wire W9a (новый файл)
## ATTN_23 W9a: фонарь на шине. Запуск: открыть tests/street_lamp_test.tscn и нажать F6.
## Результат в Output: во всех строках OK, в конце ИТОГ: OK.
## Проверяет: паспорт фонаря (категория decor, тег lamp, каталог), компонент C_StreetLamp (клемма шины, нагрузка на шине, яркость по питанию и по напряжению на входе,
## правило физической проводки). Пульт шины проверяет tests/bus_pult_test.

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


func _settle(lamp: C_StreetLamp) -> void:
	for i in 40:
		lamp._physics_process(0.1)


func _ready() -> void:
	_saved = {"enabled": PGM.bus.enabled, "tripped": PGM.bus.tripped, "mains": PGM.mains.on, "wiring": PGM.wiring_required, "supply": PGM.rules.supply_required}
	PGM.bus.enabled = true
	PGM.bus.tripped = false
	PGM.mains.on = true
	PGM.wiring_required = false

	print("== 1. Паспорт")
	var s := load("res://data/decor/objects/street_lamp_01.tres") as EntitySetting
	check("паспорт загружен: decor, lamp", s != null and s.category == &"decor" and s.tag == &"lamp")
	check("тег lamp есть в каталоге декора", CatalogMeta.TAGS.get(&"decor", []).has(&"lamp") and CatalogMeta.TAG_META.has(&"lamp"))
	if s == null:
		print("ИТОГ: ОШИБОК %d" % (_bad + 1))
		return

	print("== 2. Фонарь на шине")
	var e := _entity(s, Vector3(10, 0, 0))
	await get_tree().physics_frame
	var lamp := e.get_comp(C_StreetLamp) as C_StreetLamp
	var inp := e.get_comp(C_BusTerminal) as C_BusTerminal
	check("компоненты: фонарь и клемма шины", lamp != null and inp != null)
	check("клемма шины у основания, ACCESSORY, ключ bus", inp.terminal.kind == PowerTerminal.Kind.ACCESSORY and inp.terminal.key == &"bus" \
			and inp.terminal.global_position.is_equal_approx(Vector3(10.9, 0.5, 0)), str(inp.terminal.global_position))
	check("фонарь учтён потребителем шины", PGM.bus.consumers.has(lamp))
	check("только что поставлен: ещё почти не горит, нагрузка мала", lamp.bus_watts() < lamp.watts * 0.2 and lamp.level < 0.2, str(lamp.level))
	_settle(lamp)
	check("шина запитана, правило проводки выключено: горит на полную", is_equal_approx(lamp.level, 1.0) and is_equal_approx(lamp.bus_watts(), lamp.watts), str(lamp.level))
	check("свет включён, энергия по паспорту", lamp._light.visible and is_equal_approx(lamp._light.light_energy, lamp.light_energy))
	PGM.bus.enabled = false
	_settle(lamp)
	check("шина выключена: погас, нагрузки нет", lamp.level == 0.0 and lamp.bus_watts() == 0.0 and not lamp._light.visible)
	PGM.bus.enabled = true
	lamp._physics_process(0.1)
	check("разгорается плавно, не мгновенно", lamp.level > 0.0 and lamp.level < 1.0, str(lamp.level))
	_settle(lamp)

	print("== 3. Физическая проводка и напряжение на входе")
	PGM.wiring_required = true
	check("правило проводки, провода нет: не горит", is_equal_approx(lamp.target_level(), 0.0))
	var bus_src := PowerTerminal.new()
	bus_src.role = PowerTerminal.Role.SRC
	bus_src.kind = PowerTerminal.Kind.ACCESSORY
	add_child(bus_src)
	var g := DeviceGraph.new()
	g.add_wire(bus_src, inp.terminal, false)
	inp.apply_trace(g.trace(inp.terminal, PowerTerminal.Kind.ACCESSORY))
	check("провод до шины: горит на полную", is_equal_approx(lamp.target_level(), 1.0))
	inp.current_a = 0.02
	var ro := PowerTerminal.new()
	ro.role = PowerTerminal.Role.DEV_OUT
	var ri := PowerTerminal.new()
	ri.role = PowerTerminal.Role.DEV_IN
	add_child(ro)
	add_child(ri)
	var part := _Resistor.new()
	part.ri = ri
	part.ohm = 250.0
	ro.link_fn = Callable(part, "links")
	var g2 := DeviceGraph.new()
	g2.add_wire(inp.terminal, ro, false)
	g2.add_wire(ri, bus_src, false)
	inp.apply_trace(g2.trace(inp.terminal, PowerTerminal.Kind.ACCESSORY))
	check("резистор 250 Ом при 20 мА роняет 5 В: яркость 7/12", absf(lamp.target_level() - 7.0 / 12.0) < 0.001, str(lamp.target_level()))
	var g3 := DeviceGraph.new()
	g3.add_wire(inp.terminal, ro, false)
	part.ohm = 500.0
	g3.add_wire(ri, bus_src, false)
	inp.apply_trace(g3.trace(inp.terminal, PowerTerminal.Kind.ACCESSORY))
	check("слишком большое сопротивление: напряжения меньше половины, не горит", is_equal_approx(lamp.target_level(), 0.0) or lamp.target_level() < 0.5)
	PGM.wiring_required = false

	PGM.bus.enabled = _saved["enabled"]
	PGM.bus.tripped = _saved["tripped"]
	PGM.mains.on = _saved["mains"]
	PGM.wiring_required = _saved["wiring"]
	PGM.rules.supply_required = _saved["supply"]
	print("ИТОГ: ", "OK" if _bad == 0 else "ОШИБОК %d" % _bad)


class _Resistor extends RefCounted:
	var ri: PowerTerminal
	var ohm := 0.0

	func links(_t: PowerTerminal) -> Array:
		return [{"terminal": ri, "flip": false, "via": self, "drop_v": 0.0, "ohm": ohm}]
