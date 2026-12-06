extends Node

# XX claude-wire W9b (новый файл)
## ATTN_23 W9b: универсальный переключатель (бывший селектор блоков) и кнопка. Запуск: открыть tests/universal_switch_test.tscn и нажать F6.
## Результат в Output: во всех строках OK, в конце ИТОГ: OK.
## Проверяет: паспорт и название, число входов 2-4, положения и проводимость, вид клемм (рельсы или шина) с отказом при проводах, зелёные входы, сейв (в том числе старый),
## кнопку: импульс без фиксации и переключение с фиксацией, проводимость вход-выход, вид клемм, сейв.

var _bad := 0


func check(label: String, cond: bool, detail: String = "") -> void:
	if not cond:
		_bad += 1
	print("  %s %s %s" % ["OK " if cond else "ОШИБКА", label, detail])


func _entity(path: String, pos: Vector3) -> Entity:
	var f := EntityFactory.new()
	var e := f.create_from_setting(load(path) as EntitySetting)
	f.free()
	add_child(e)
	e.global_position = pos
	return e


func _bare(role: PowerTerminal.Role, kind: PowerTerminal.Kind) -> PowerTerminal:
	var t := PowerTerminal.new()
	t.role = role
	t.kind = kind
	add_child(t)
	return t


func _mesh_color(t: PowerTerminal) -> Color:
	return (t._mesh.material_override as StandardMaterial3D).albedo_color


func _ready() -> void:
	print("== 1. Универсальный переключатель")
	var s := load("res://data/power/objects/block_selector_01.tres") as EntitySetting
	check("паспорт прежний (ключ), название новое", s != null and s.key == &"dc_controller.switch.block_selector_01" and s.name == "Универсальный переключатель")
	var e := _entity("res://data/power/objects/block_selector_01.tres", Vector3(10, 0, 0))
	await get_tree().physics_frame
	var sel := e.get_comp(C_BlockSelector) as C_BlockSelector
	check("по умолчанию два входа, рельсы (как у старого селектора)", sel != null and sel.inputs == 2 and not sel.accessory and sel.positions() == 3 and sel.title() == "Универсальный переключатель")
	check("клеммы in_a, in_b (DEV_IN) и out (DEV_OUT), вид TRACK", sel.term(&"in_a").role == PowerTerminal.Role.DEV_IN and sel.term(&"in_b").role == PowerTerminal.Role.DEV_IN \
			and sel.term(&"out").role == PowerTerminal.Role.DEV_OUT and sel.term(&"in_a").kind == PowerTerminal.Kind.TRACK and sel.term(&"in_c") == null)
	check("названия положений", sel.pos_text(0) == "выкл" and sel.pos_text(1) == "вход A" and sel.pos_text(2) == "вход B")
	check("положение 0: связи нет", sel._links_of(sel.term(&"out")).is_empty())
	sel.set_pos(1)
	var l1 := sel._links_of(sel.term(&"out"))
	check("положение 1: выход проводит от входа A", l1.size() == 1 and l1[0]["terminal"] == sel.term(&"in_a") and l1[0]["via"] == sel)
	sel.set_pos(2)
	check("положение 2: от входа B", sel._links_of(sel.term(&"out"))[0]["terminal"] == sel.term(&"in_b"))
	check("у входов нет внутренних связей", sel._links_of(sel.term(&"in_a")).is_empty())
	print("== 2. Входы зелёные")
	check("вход переключателя зелёный", _mesh_color(sel.term(&"in_a")).g > 0.7 and _mesh_color(sel.term(&"in_a")).r < 0.3)
	check("выход не зелёный", not (_mesh_color(sel.term(&"out")).g > 0.7 and _mesh_color(sel.term(&"out")).r < 0.3))
	sel.term(&"in_a").set_highlight(true)
	check("при наведении жёлтый", _mesh_color(sel.term(&"in_a")).r > 0.9)
	sel.term(&"in_a").set_highlight(false)
	check("после наведения снова зелёный", _mesh_color(sel.term(&"in_a")).g > 0.7 and _mesh_color(sel.term(&"in_a")).r < 0.3)
	print("== 3. Число входов")
	check("до четырёх: входы C и D добавлены, положений 5", sel.set_inputs(4) == "" and sel.inputs == 4 and sel.term(&"in_d") != null and sel.positions() == 5)
	check("ряд по центру, выход справа от входов", is_equal_approx(sel.term(&"in_a").position.x, -2.2) and is_equal_approx(sel.term(&"out").position.x, 2.2), str(sel.term(&"out").position.x))
	sel.set_pos(4)
	check("положение 4: от входа D", sel._links_of(sel.term(&"out"))[0]["terminal"] == sel.term(&"in_d"))
	var sink := _bare(PowerTerminal.Role.SRC, PowerTerminal.Kind.TRACK)
	var w := C_Wire.create_wire(self, sel.term(&"in_c"), sink, PackedVector3Array())
	check("к входу C подключён провод", w != null)
	check("вход с проводом убрать нельзя", sel.set_inputs(2) != "" and sel.inputs == 4)
	w.kill_me()
	await get_tree().physics_frame
	await get_tree().physics_frame
	check("провод снят: до двух входов, положение сброшено в 0", sel.set_inputs(2) == "" and sel.inputs == 2 and sel.pos == 0 and sel.term(&"in_c") == null)
	await get_tree().physics_frame
	var no_freed := true
	for mn in sel.mesh_nodes:
		no_freed = no_freed and is_instance_valid(mn) and not mn.is_queued_for_deletion()
	check("список мешей без освобождённых", no_freed)
	print("== 4. Пульт рельсов или пульт шины")
	check("переключить на шину: все клеммы ACCESSORY", sel.set_accessory(true) == "" and sel.accessory and sel.term(&"in_a").kind == PowerTerminal.Kind.ACCESSORY and sel.term(&"out").kind == PowerTerminal.Kind.ACCESSORY)
	check("вход шины тоже зелёный", _mesh_color(sel.term(&"in_a")).g > 0.7 and _mesh_color(sel.term(&"in_a")).r < 0.3)
	check("подпись называет шину", sel.state_text().contains("шина"))
	var bus_src := _bare(PowerTerminal.Role.SRC, PowerTerminal.Kind.ACCESSORY)
	var cons := _bare(PowerTerminal.Role.SINK, PowerTerminal.Kind.ACCESSORY)
	var g := DeviceGraph.new()
	g.add_wire(bus_src, sel.term(&"in_b"), false)
	g.add_wire(sel.term(&"out"), cons, false)
	sel.set_pos(0)
	check("выкл: потребитель шины без питания", not g.trace(cons, PowerTerminal.Kind.ACCESSORY)["reachable"])
	sel.set_pos(2)
	check("вход B: потребитель шины запитан через переключатель", g.trace(cons, PowerTerminal.Kind.ACCESSORY)["reachable"] == true)
	sel.set_pos(1)
	check("вход A без провода: не запитан", not g.trace(cons, PowerTerminal.Kind.ACCESSORY)["reachable"])
	var w2 := C_Wire.create_wire(self, bus_src, sel.term(&"in_a"), PackedVector3Array())
	check("к входу шины подключается вывод шины", w2 != null)
	check("вид клемм с проводом не меняют", sel.set_accessory(false) != "" and sel.accessory)
	w2.kill_me()
	await get_tree().physics_frame
	await get_tree().physics_frame
	print("== 5. Сейв")
	sel.set_inputs(3)
	sel.set_pos(3)
	var d := sel.save_data()
	check("в сейве положение, входы, вид", d == {"pos": 3, "inputs": 3, "accessory": true}, str(d))
	sel.load_data({"pos": 2})
	check("старый сейв (только положение) читается: входы и вид остаются", sel.pos == 2 and sel.inputs == 3 and sel.accessory)
	sel.load_data({"pos": 1, "inputs": 2, "accessory": false})
	check("загрузка: два входа, рельсы, положение 1", sel.inputs == 2 and not sel.accessory and sel.pos == 1 and sel.term(&"in_a").kind == PowerTerminal.Kind.TRACK)

	print("== 6. Кнопка")
	var bs := load("res://data/power/objects/button_01.tres") as EntitySetting
	check("паспорт кнопки: dc_controller, switch, монтаж", bs != null and bs.category == &"dc_controller" and bs.tag == &"switch" and Mount.has_mount(bs))
	var be := _entity("res://data/power/objects/button_01.tres", Vector3(40, 0, 0))
	await get_tree().physics_frame
	var btn := be.get_comp(C_PowerButton) as C_PowerButton
	check("кнопка создана: без фиксации, рельсы, вход и выход", btn != null and not btn.latching and not btn.accessory and btn.term(&"in").role == PowerTerminal.Role.DEV_IN \
			and btn.term(&"out").role == PowerTerminal.Role.DEV_OUT and btn.title() == "Кнопка" and btn.positions() == 0)
	check("вход кнопки зелёный", _mesh_color(btn.term(&"in")).g > 0.7 and _mesh_color(btn.term(&"in")).r < 0.3)
	check("разомкнута: связи нет", not btn.closed and btn._links_of(btn.term(&"out")).is_empty())
	btn.activate()
	var bl := btn._links_of(btn.term(&"out"))
	check("нажатие без фиксации: замкнута, выход проводит на вход", btn.closed and bl.size() == 1 and bl[0]["terminal"] == btn.term(&"in"))
	btn._process(C_PowerButton.HOLD_S * 0.5)
	check("пока не прошло время, замкнута", btn.closed)
	btn._process(C_PowerButton.HOLD_S)
	check("через HOLD_S разомкнулась сама", not btn.closed)
	btn.set_latching(true)
	btn.activate()
	btn._process(5.0)
	check("с фиксацией: нажатие замыкает и держит", btn.closed and btn.latching)
	btn.activate()
	check("повторное нажатие размыкает", not btn.closed)
	btn.activate()
	var bd := btn.save_data()
	check("сейв кнопки с фиксацией: режим, вид, состояние", bd == {"latching": true, "accessory": false, "closed": true}, str(bd))
	btn.set_latching(false)
	check("снять фиксацию: кнопка размыкается", not btn.latching and not btn.closed)
	btn.load_data({"latching": true, "accessory": true, "closed": true})
	check("загрузка: с фиксацией, шина, замкнута", btn.latching and btn.accessory and btn.closed and btn.term(&"in").kind == PowerTerminal.Kind.ACCESSORY)
	var src2 := _bare(PowerTerminal.Role.SRC, PowerTerminal.Kind.ACCESSORY)
	var cons2 := _bare(PowerTerminal.Role.SINK, PowerTerminal.Kind.ACCESSORY)
	var g2 := DeviceGraph.new()
	g2.add_wire(src2, btn.term(&"in"), false)
	g2.add_wire(btn.term(&"out"), cons2, false)
	check("замкнутая кнопка проводит шину к потребителю", g2.trace(cons2, PowerTerminal.Kind.ACCESSORY)["reachable"] == true)
	btn.activate()
	check("разомкнутая не проводит", not g2.trace(cons2, PowerTerminal.Kind.ACCESSORY)["reachable"])
	var w3 := C_Wire.create_wire(self, btn.term(&"out"), cons2, PackedVector3Array())
	check("к выходу кнопки подключается потребитель", w3 != null)
	check("вид клемм с проводом не меняют", btn.set_accessory(false) != "" and btn.accessory)
	print("ИТОГ: ", "OK" if _bad == 0 else "ОШИБОК %d" % _bad)
