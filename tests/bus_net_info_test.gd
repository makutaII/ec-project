extends Node

# XX claude-car CS4f (новый файл)
## Тест сведений о шине для вкладки «Сеть» (ATTN_28, CS4f-4). Запуск: tests/bus_net_info_test.tscn, F6, смотреть Output. FAIL быть не должно.
## Сценарии: 1) объект вне шины даёт пустой ответ; 2) контроллер и подключённый сегмент: шина контроллера, нагрузка, число, вклад; 3) тот же сегмент на общей шине;
## 4) фонарь на общей шине; 5) текст вкладки.

var _fails := 0
var _saved := {}


func check(title: String, ok: bool) -> void:
	if not ok:
		_fails += 1
	print(("  OK    " if ok else "  FAIL  "), title)


func piece(path: String, pos: Vector3) -> Entity:
	var f := EntityFactory.new()
	var e := f.create_from_setting(load(path) as EntitySetting)
	f.free()
	add_child(e)
	e.global_position = pos
	return e


func _ready() -> void:
	_saved = {"bus": PGM.bus.enabled, "tripped": PGM.bus.tripped, "mains": PGM.mains.on, "supply": PGM.rules.supply_required, "load": PGM.load_for_lights}
	PGM.bus.enabled = true
	PGM.bus.tripped = false
	PGM.mains.on = true
	PGM.rules.supply_required = false
	PGM.load_for_lights = true

	print("== 1. Вне шины")
	var bare := piece("res://data/roads/objects/road_s10.tres", Vector3(0, 0, 40))
	await get_tree().physics_frame
	check("сегмент без навесов: сведений нет", BusNetInfo.of(bare).is_empty())
	check("пустой ответ даёт пустой текст", BusNetInfo.text_of({}) == "")
	check("null: сведений нет", BusNetInfo.of(null).is_empty())

	print("== 2. Шина контроллера")
	var ce := piece("res://data/power/objects/road_controller_01.tres", Vector3(100, 0, 0))
	var seg := piece("res://data/roads/objects/road_stop_10.tres", Vector3(0, 0, 0))
	await get_tree().physics_frame
	var c := ce.get_comp(C_RoadController) as C_RoadController
	var h := seg.get_comp(C_RoadDevices) as C_RoadDevices
	h.set_controller(c.ctrl_id)
	c._physics_process(0.1)
	var ci := BusNetInfo.of(ce)
	check("у контроллера шина «контроллер N», запитана", ci["name"] == "контроллер %d" % c.ctrl_id and ci["state"] == "запитана" and ci["powered"])
	check("нагрузка и предел шины контроллера", is_equal_approx(float(ci["load_a"]), c.bus.load_a) and is_equal_approx(float(ci["limit_a"]), c.bus.i_max))
	check("подключён один сегмент", int(ci["count"]) == 1)
	var si := BusNetInfo.of(seg)
	check("сегмент на шине контроллера, вклад равен мощности навесов", si["name"] == ci["name"] and is_equal_approx(float(si["own_w"]), h.device_watts()) and float(si["own_w"]) > 0.0)
	c.activate()
	check("выключенный контроллер: шина выключена", BusNetInfo.of(seg)["state"] == "выключена" and not BusNetInfo.of(seg)["powered"])
	c.activate()
	c.bus.tripped = true
	check("защита: отключена защитой", BusNetInfo.of(ce)["state"] == "отключена защитой")
	c.activate()
	var gone := c.ctrl_id
	h.set_controller(gone + 50)
	check("контроллера нет: «контроллер не найден»", BusNetInfo.of(seg)["state"] == "контроллер не найден")

	print("== 3. Тот же сегмент на общей шине")
	h.set_controller(0)
	var gi := BusNetInfo.of(seg)
	check("общая шина, вклад равен мощности навесов", gi["name"] == "общая" and is_equal_approx(float(gi["own_w"]), h.device_watts()))
	check("общая шина считает этот сегмент", int(gi["count"]) >= 1)
	check("предел общей шины как у PGM.bus", is_equal_approx(float(gi["limit_a"]), PGM.bus.i_max))

	print("== 4. Фонарь")
	var lamp := piece("res://data/decor/objects/street_lamp_01.tres", Vector3(50, 0, 0))
	await get_tree().physics_frame
	var li := BusNetInfo.of(lamp)
	check("фонарь на общей шине", li["name"] == "общая" and int(li["count"]) >= 2)
	check("общая нагрузка шины у фонаря и сегмента одна", is_equal_approx(float(li["load_a"]), float(gi["load_a"])))

	print("== 5. Текст")
	var t := BusNetInfo.text_of(si)
	check("текст: шина, нагрузка, потребители, объект", t.contains("Шина аксессуаров") and t.contains("Нагрузка шины") and t.contains("Подключено потребителей") and t.contains("Этот объект"))
	PGM.load_for_lights = false
	check("правило нагрузки выключено: пояснение", BusNetInfo.text_of(BusNetInfo.of(seg)).contains("Нагрузка не считается"))

	PGM.bus.enabled = _saved["bus"]
	PGM.bus.tripped = _saved["tripped"]
	PGM.mains.on = _saved["mains"]
	PGM.rules.supply_required = _saved["supply"]
	PGM.load_for_lights = _saved["load"]
	print("ИТОГ: ", "OK" if _fails == 0 else "ОШИБОК %d" % _fails)
