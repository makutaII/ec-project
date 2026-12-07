extends Node

# XX claude-car CS4f (новый файл)
## Тест контроллера сети дорог (ATTN_28, этап CS4f-1). Запуск: tests/road_controller_test.tscn, F6, смотреть Output.
## Сценарии:
##   1) паспорт контроллера, номер из CSM, у второго контроллера другой номер, у каждого своя шина
##   2) подключение навесов к контроллеру: нагрузку несёт шина контроллера, общая шина её не получает
##   3) питание: выключатель, защита по пределу тока и её сброс, нет сети макета
##   4) отключённый от контроллера сегмент возвращается на общую шину
##   4b) фиолетовый провод от клеммы контроллера к клемме сегмента: цвет, подключение, провод важнее выбора в панели, клемма есть, пока есть навесы
##   5) сейв: номер контроллера у сегмента и состояние шины у контроллера
##   6) контроллер удалён: навесы без питания, статус «не найден»
## Красных строк FAIL в Output быть не должно.

const CTRL_PATH := "res://data/power/objects/road_controller_01.tres"
const STOP_PATH := "res://data/roads/objects/road_stop_10.tres"

var _fails := 0
var _saved := {}


func check(title: String, ok: bool) -> void:
	if not ok:
		_fails += 1
	print(("  OK    " if ok else "  FAIL  "), title)


func piece(s: EntitySetting, pos: Vector3) -> Entity:
	var f := EntityFactory.new()
	var e := f.create_from_setting(s)
	f.free()
	add_child(e)
	e.global_position = pos
	return e


func _ctl(e: Entity) -> C_RoadController:
	return e.get_comp(C_RoadController) as C_RoadController


func _host(e: Entity) -> C_RoadDevices:
	return e.get_comp(C_RoadDevices) as C_RoadDevices


func _ready() -> void:
	_saved = {"bus": PGM.bus.enabled, "tripped": PGM.bus.tripped, "mains": PGM.mains.on, "supply": PGM.rules.supply_required, "load": PGM.load_for_lights}
	PGM.bus.enabled = true
	PGM.bus.tripped = false
	PGM.mains.on = true
	PGM.rules.supply_required = false
	PGM.load_for_lights = true

	print("== 1. Контроллер")
	var cs := load(CTRL_PATH) as EntitySetting
	var ss := load(STOP_PATH) as EntitySetting
	check("паспорта загружены", cs != null and ss != null)
	if cs == null or ss == null:
		print("ИТОГ: ОШИБОК %d" % (_fails + 1))
		return
	var e1 := piece(cs, Vector3(100, 0, 0))
	var e2 := piece(cs, Vector3(120, 0, 0))
	await get_tree().physics_frame
	var c1 := _ctl(e1)
	var c2 := _ctl(e2)
	check("компонент C_RoadController у обоих", c1 != null and c2 != null)
	check("номера выданы и разные", c1.ctrl_id > 0 and c2.ctrl_id > 0 and c1.ctrl_id != c2.ctrl_id)
	check("CSM находит контроллеры по номеру", CSM.controller_by_id(c1.ctrl_id) == c1 and CSM.controller_by_id(c2.ctrl_id) == c2)
	check("у каждого своя шина, не общая", c1.bus != c2.bus and c1.bus != PGM.bus)
	check("шина контроллера запитана, подпись", c1.powered() and c1.state_text().begins_with("запитан"))

	print("== 2. Нагрузка на шине контроллера")
	var seg := piece(ss, Vector3(0, 0, 0))
	await get_tree().physics_frame
	var h := _host(seg)
	check("у сегмента есть навесы (стоп), по умолчанию общая шина", h != null and not h.devices.is_empty() and h.controller_id == 0)
	var watts := h.device_watts()
	check("катушка стопа даёт нагрузку", watts > 0.0)
	check("без контроллера нагрузку несёт общая шина", is_equal_approx(h.bus_watts(), watts))
	h.set_controller(c1.ctrl_id)
	check("подключён: общая шина нагрузки не видит", h.bus_watts() == 0.0)
	check("подключён: мощность у контроллера", is_equal_approx(c1.bus_watts(), watts) and c1.connected_count() == 1)
	check("второй контроллер навесов не видит", c2.connected_count() == 0 and c2.bus_watts() == 0.0)
	c1._physics_process(0.1)
	check("ток шины контроллера равен мощности навесов на 12 В", absf(c1.bus.load_a - watts / AccessoryBus.VOLTS) < 0.001)
	c2._physics_process(0.1)
	check("шина второго контроллера без нагрузки", c2.bus.load_a == 0.0)
	check("питание навесов идёт от контроллера", h.bus_powered() and h.power_text() == "питание есть")

	print("== 3. Питание и защита")
	var dev := h.devices[0]
	c1.activate()
	check("ручка выключила шину контроллера", not c1.bus.enabled and not c1.powered())
	check("навесы без питания, общая шина ни при чём", not h.bus_powered() and not dev.bus_ok() and PGM.bus_powered())
	check("статус говорит о питании контроллера", h.power_text().contains("нет питания контроллера"))
	check("стоп без питания не держит", dev.kind == RoadDevice.KIND_STOP and not dev.holds_for(null))
	c1.activate()
	check("ручка включила обратно", c1.bus.enabled and h.bus_powered())
	c1.bus.i_max = 0.001
	for i in 12:
		c1._physics_process(0.1)
	check("перегрузка: защита отключила шину контроллера", c1.bus.tripped and not h.bus_powered())
	check("общая шина защитой не задета", not PGM.bus.tripped and PGM.bus_powered())
	c1.activate()
	check("нажатие сбрасывает защиту", not c1.bus.tripped and c1.bus.enabled)
	c1.bus.i_max = 1.0
	PGM.rules.supply_required = true
	PGM.mains.on = false
	check("сети макета нет: контроллер без питания", not c1.powered() and not h.bus_powered())
	PGM.mains.on = true
	PGM.rules.supply_required = false

	print("== 4. Отключение от контроллера")
	h.set_controller(0)
	check("снова на общей шине", h.controller_id == 0 and is_equal_approx(h.bus_watts(), watts) and c1.connected_count() == 0)

	print("== 4b. Провод к контроллеру (фиолетовый)")
	check("у сегмента с навесами есть клемма связи, вид ROAD, вход", is_instance_valid(h.link) and h.link.terminal.kind == PowerTerminal.Kind.ROAD and h.link.terminal.role == PowerTerminal.Role.SINK)
	var out := c1.term(&"road")
	check("у контроллера фиолетовая клемма связи: вид ROAD, выход", out != null and out.kind == PowerTerminal.Kind.ROAD and out.role == PowerTerminal.Role.SRC)
	var tc: Color = out._mesh.material_override.albedo_color
	check("клемма ROAD фиолетовая: не красная, не синяя и не зелёная", tc.b > 0.8 and tc.r > 0.5 and tc.g < 0.4)
	var we := C_Wire.create_wire(self, out, h.link.terminal)
	check("провод проложен", we != null)
	var w := we.get_comp(C_Wire) as C_Wire
	w._ensure_visual()
	check("палитра провода фиолетовая, не красная, не синяя, не зелёная", w.effective_palette() == C_Wire.PALETTE_ROAD and w.effective_palette() != C_Wire.PALETTE_BUS)
	check("жилы провода окрашены по палитре", w._mats[0].albedo_color.is_equal_approx(C_Wire.PALETTES[C_Wire.PALETTE_ROAD]["a"]))
	var g := DeviceGraph.new()
	g.add_wire(w.a, w.b, w.twist)
	h.link.apply_trace(g.trace(h.link.terminal, PowerTerminal.Kind.ROAD))
	check("провод ведёт к контроллеру 1", h.wired_controller_id() == c1.ctrl_id and h.effective_controller_id() == c1.ctrl_id)
	check("сегмент на шине контроллера по проводу, общая шина нагрузки не видит", h.bus_watts() == 0.0 and c1.connected_count() == 1 and h.bus_powered())
	h.set_controller(c2.ctrl_id)
	check("провод важнее выбора в инфопанели", h.effective_controller_id() == c1.ctrl_id)
	h.set_controller(0)
	g = DeviceGraph.new()
	h.link.apply_trace(g.trace(h.link.terminal, PowerTerminal.Kind.ROAD))
	check("провода нет в графе: сегмент снова на общей шине", h.wired_controller_id() == 0 and h.effective_controller_id() == 0)
	we.free()
	for d in h.devices.duplicate():
		h.remove_device(d)
	await get_tree().physics_frame
	check("навесов нет: клеммы связи нет", h.link == null)
	var added := h.add_device(RoadDevice.KIND_STOP)
	await get_tree().physics_frame
	check("навес повешен: клемма связи вернулась", is_instance_valid(h.link) and is_instance_valid(h.link.terminal))
	h.remove_device(added)
	h.add_device(RoadDevice.KIND_STOP)

	print("== 5. Сейв")
	h.set_controller(c2.ctrl_id)
	c2.bus.i_max = 3.5
	var hd := h.save_data()
	var cd := c2.save_data()
	check("сегмент хранит номер контроллера", int(hd.get("controller", -1)) == c2.ctrl_id)
	check("контроллер хранит номер, предел и состояние", int(cd.get("id", 0)) == c2.ctrl_id and is_equal_approx(float(cd.get("i_max", 0)), 3.5))
	var seg2 := piece(ss, Vector3(30, 0, 0))
	await get_tree().physics_frame
	var h2 := _host(seg2)
	h2.load_data(hd)
	check("загруженный сегмент подключён к тому же контроллеру", h2.controller_id == c2.ctrl_id and h2.bus_powered())
	var e3 := piece(cs, Vector3(140, 0, 0))
	await get_tree().physics_frame
	var c3 := _ctl(e3)
	var old_id := c3.ctrl_id
	var want := c2.ctrl_id + 10
	var d3 := {"id": want, "enabled": true, "i_max": 2.0, "tripped": false}
	c3.load_data(d3)
	check("номер из сейва применён и найден в CSM", c3.ctrl_id == want and CSM.controller_by_id(want) == c3 and CSM.controller_by_id(old_id) != c3)
	check("предел тока из сейва", is_equal_approx(c3.bus.i_max, 2.0))

	print("== 6. Контроллер удалён")
	var gone := c2.ctrl_id
	e2.free()
	await get_tree().physics_frame
	check("CSM его больше не находит", CSM.controller_by_id(gone) == null)
	check("навесы без питания", not h.bus_powered() and not h.devices[0].bus_ok())
	check("статус: контроллер не найден", h.power_text().contains("не найден"))
	h.set_controller(0)
	check("вернули общую шину: питание есть", h.bus_powered())

	PGM.bus.enabled = _saved["bus"]
	PGM.bus.tripped = _saved["tripped"]
	PGM.mains.on = _saved["mains"]
	PGM.rules.supply_required = _saved["supply"]
	PGM.load_for_lights = _saved["load"]
	print("ИТОГ: ", "OK" if _fails == 0 else "ОШИБОК %d" % _fails)
