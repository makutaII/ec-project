extends Node

# XX claude-wire W9f (новый файл)
## ATTN_23 W9f: сцена внешнего вида пульта и устройства в конфиге; пульт шины на 8 выводов. Запуск: открыть tests/power_scene_test.tscn и нажать F6.
## Результат в Output: во всех строках OK, в конце ИТОГ: OK.
## Проверяет: без сцены всё как раньше; со сценой клемма, орган и лампы встают на метки (Term_<ключ>, Ctl, Ctl_<ключ>, Btn_*, Lamp_*),
## без метки на место по умолчанию с габаритом сцены; корпус получает тело по мешам сцены; пульт шины растёт до 8 выводов (корпус шире,
## метки сцены не сдвигаются).

var _bad := 0


func check(label: String, cond: bool, detail: String = "") -> void:
	if not cond:
		_bad += 1
	print("  %s %s %s" % ["OK " if cond else "ОШИБКА", label, detail])


func _near(a: Vector3, b: Vector3) -> bool:
	return a.distance_to(b) < 0.001


## Сцена: корпус-бокс 8 x 2 x 4 с метками. anchors: имя -> положение
func _scene(anchors: Dictionary) -> PackedScene:
	var root := Node3D.new()
	root.name = "Model"
	var mi := MeshInstance3D.new()
	mi.name = "Housing"
	var box := BoxMesh.new()
	box.size = Vector3(8, 2, 4)
	mi.mesh = box
	mi.position = Vector3(0, 1, 0)
	root.add_child(mi)
	mi.owner = root
	for n in anchors:
		var m := Marker3D.new()
		m.name = n
		m.position = anchors[n]
		root.add_child(m)
		m.owner = root
	var ps := PackedScene.new()
	ps.pack(root)
	root.free()
	return ps


func _make(path: String, scene: PackedScene) -> Entity:
	var setting := load(path) as EntitySetting
	for c in setting.components:
		if c is PowerDeviceSetting:
			(c as PowerDeviceSetting).scene = scene
	var f := EntityFactory.new()
	var e := f.create_from_setting(setting)
	f.free()
	add_child(e)
	for c in setting.components:
		if c is PowerDeviceSetting:
			(c as PowerDeviceSetting).scene = null   # общий ресурс вернуть как был
	return e


func _ready() -> void:
	print("### power_scene_test")
	print("== 1. Устройство без сцены (как раньше)")
	var d0 := _make("res://data/power/objects/fuse_01.tres", null)
	var dev0 := d0.get_comp(C_PowerDevice) as C_PowerDevice
	var tin0 := dev0.term(&"in")
	check("клемма in по умолчанию", _near(tin0.position, Vector3(-1.2, 0.6, C_PowerDevice.DEPTH * 0.5 + 0.2)), str(tin0.position))
	check("корпус кодовый: тело и форма есть", dev0._body != null and dev0._body_shape != null and dev0._body_mesh != null)

	print("== 2. Устройство со сценой и метками")
	var ps := _scene({"Term_in": Vector3(-3, 0.5, 2.5), "Term_out": Vector3(3, 0.5, 2.5), "Ctl": Vector3(0, 2.2, -1)})
	var d1 := _make("res://data/power/objects/fuse_01.tres", ps)
	var dev1 := d1.get_comp(C_PowerDevice) as C_PowerDevice
	check("клемма in на метке", _near(dev1.term(&"in").position, Vector3(-3, 0.5, 2.5)), str(dev1.term(&"in").position))
	check("клемма out на метке", _near(dev1.term(&"out").position, Vector3(3, 0.5, 2.5)))
	check("орган управления на метке Ctl", _near(dev1._ctl.position, Vector3(0, 2.2, -1)), str(dev1._ctl.position))
	var shape := dev1._body.get_child(dev1._body.get_child_count() - 1) as CollisionShape3D
	check("тело корпуса по мешам сцены: 8 x 2 x 4", dev1._body != null and shape != null and (shape.shape as BoxShape3D).size.is_equal_approx(Vector3(8, 2, 4)))
	check("слой тела power", dev1._body.collision_layer == Global.active_layers(["power"]))
	check("габарит сцены запомнен", is_equal_approx(dev1._width, 8.0) and is_equal_approx(dev1._top, 2.0) and is_equal_approx(dev1._depth, 4.0))

	print("== 3. Метки нет: место по умолчанию с габаритом сцены")
	var ps2 := _scene({"Term_out": Vector3(3, 0.5, 2.5)})
	var d2 := _make("res://data/power/objects/fuse_01.tres", ps2)
	var dev2 := d2.get_comp(C_PowerDevice) as C_PowerDevice
	check("in без метки: по умолчанию, глубина сцены", _near(dev2.term(&"in").position, Vector3(-1.2, 0.6, 2.2)), str(dev2.term(&"in").position))
	check("out с меткой на метке", _near(dev2.term(&"out").position, Vector3(3, 0.5, 2.5)))
	check("Ctl без метки: сверху корпуса сцены", _near(dev2._ctl.position, Vector3(0, 2.0, -0.5)), str(dev2._ctl.position))

	print("== 4. 3D-пульт со сценой")
	var ps3 := _scene({"Term_out_0": Vector3(-2, 0.9, 2.4), "Ctl_out_0": Vector3(-2, 2.1, -0.3), "Btn_estop": Vector3(3, 2.1, 1), "Lamp_mains": Vector3(2, 2.1, 0)})
	var p1 := _make("res://ui/dc_controllers/objects/dc_3d_1.tres", ps3)
	var src := p1.get_comp(C_PowerSource) as C_PowerSource
	check("клемма out_0 на метке", src != null and _near(src._terms[0].position, Vector3(-2, 0.9, 2.4)), str(src._terms[0].position) if src != null else "")
	var knob_ctl: Node3D = src._knobs[0].get_parent()
	check("ручка вывода 0 на метке Ctl_out_0", _near(knob_ctl.position, Vector3(-2, 2.1, -0.3)), str(knob_ctl.position))
	check("лампа сети на метке", _near((src._lamps["mains"] as Node3D).position, Vector3(2, 2.2, 0)), str((src._lamps["mains"] as Node3D).position))
	check("клемма без метки по умолчанию", src._terms.size() < 2 or _near(src._terms[1].position, Vector3(src._terms[1].position.x, 0.8, 4 * 0.5 + 0.2)))

	print("== 5. Пульт шины: до 8 выводов")
	check("предел выводов 8", C_BusSource.MAX_OUTPUTS == 8)
	var b := _make("res://data/power/objects/bus_box_01.tres", null)
	var bus := b.get_comp(C_BusSource) as C_BusSource
	var w3: float = (bus._body_shape.shape as BoxShape3D).size.x
	check("отказа нет, выводов 8", bus.set_outputs(8) == "" and bus.outputs == 8 and bus.term(&"t8") != null)
	var w8: float = (bus._body_shape.shape as BoxShape3D).size.x
	check("корпус стал шире под 8 выводов", w8 > w3 and w8 >= 8.0 * C_BusSource.SPACING + 1.9 - 0.01, "%.2f -> %.2f" % [w3, w8])   # BoxShape3D хранит float32
	check("выводы по порядку слева направо", bus.term(&"t1").position.x < bus.term(&"t8").position.x)
	check("9 выводов зажимается до 8", bus.set_outputs(9) == "" and bus.outputs == 8)
	check("можно вернуть 3 без проводов", bus.set_outputs(3) == "" and bus.outputs == 3 and bus.term(&"t4") == null)
	var ps4 := _scene({"Term_t1": Vector3(-3, 0.5, 2.5), "Ctl_t1": Vector3(-3, 2, 0)})
	var b2 := _make("res://data/power/objects/bus_box_01.tres", ps4)
	var bus2 := b2.get_comp(C_BusSource) as C_BusSource
	bus2.set_outputs(6)
	check("метки сцены у пульта шины не сдвигаются при смене числа выводов", _near(bus2.term(&"t1").position, Vector3(-3, 0.5, 2.5)) and _near(bus2._knobs[0].position, Vector3(-3, 2, 0)))
	check("вывод без метки встаёт в ряд по умолчанию", bus2.term(&"t6") != null and not _near(bus2.term(&"t6").position, bus2.term(&"t1").position))

	print("ИТОГ: ", "OK" if _bad == 0 else "ОШИБОК %d" % _bad)
