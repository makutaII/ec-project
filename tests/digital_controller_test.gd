extends Node

# XX claude-car B1 (новый файл)
## Тест цифрового контроллера (ATTN_28 CS6, B1). Запуск: tests/digital_controller_test.tscn, F6, смотреть Output. FAIL быть не должно.
## Сценарии: 1) паспорт, номер, у второго другой; 2) питание: выключатель, защита, нет сети; 3) ворота: в «Реалистичном» дистанция и слияние работают только при запитанном
## контроллере, виртуальный контроллер «Простого»; 4) машина без цифровой системы ведущего не видит, с контроллером тормозит за ним; 5) защита D7 следует за цифровой системой, тайм-аут зон конфликта;
## 6) застрявшие машины; 7) сейв; 8) контроллер удалён.

const DIG_PATH := "res://data/power/objects/digital_controller_01.tres"
const ROAD_PATH := "res://data/roads/objects/road_s20.tres"
const CAR_PATH := "res://data/cars/objects/car_red.tres"
const FWD := Vector3(0, 0, -1)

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


func _dig(e: Entity) -> C_DigitalController:
	return e.get_comp(C_DigitalController) as C_DigitalController


func _spawn() -> C_RoadVehicle:
	var e := piece(CAR_PATH, Vector3(500, 0, 0))
	await get_tree().physics_frame
	await get_tree().physics_frame
	return e.get_comp(C_RoadVehicle) as C_RoadVehicle


func _ready() -> void:
	_saved = {"bus": PGM.bus.enabled, "tripped": PGM.bus.tripped, "mains": PGM.mains.on, "supply": PGM.rules.supply_required, "load": PGM.load_for_lights, "rules": CSM.rules.duplicate()}
	PGM.bus.enabled = true
	PGM.bus.tripped = false
	PGM.mains.on = true
	PGM.rules.supply_required = false
	PGM.load_for_lights = true
	CSM.apply_preset(CarPresets.REALISTIC)

	print("== 1. Контроллер")
	var setting := load(DIG_PATH) as EntitySetting
	check("паспорт загружен", setting != null)
	if setting == null:
		print("ИТОГ: ОШИБОК %d" % (_fails + 1))
		return
	var e1 := piece(DIG_PATH, Vector3(100, 0, 0))
	await get_tree().physics_frame
	var d1 := _dig(e1)
	check("у объекта есть компонент цифрового контроллера и номер", d1 != null and d1.dig_id > 0)
	var e2 := piece(DIG_PATH, Vector3(110, 0, 0))
	await get_tree().physics_frame
	var d2 := _dig(e2)
	check("у второго контроллера другой номер", d2 != null and d2.dig_id != d1.dig_id)
	check("оба известны CSM по порядку номеров", CSM.digital_controllers().size() == 2 and CSM.digital_controllers()[0] == d1)
	e2.queue_free()
	await get_tree().process_frame
	await get_tree().process_frame

	print("== 2. Питание")
	check("включён и в сети: запитан", d1.powered() and CSM.digital_active())
	d1.activate()
	check("выключен: не запитан, система не работает", not d1.powered() and not CSM.digital_active())
	d1.activate()
	PGM.mains.on = true
	PGM.rules.supply_required = true
	PGM.mains.on = false
	check("нет сети макета при обязательном питании: не работает", not d1.powered() and not CSM.digital_active())
	PGM.mains.on = true
	PGM.rules.supply_required = false
	check("сеть вернулась: работает", d1.powered() and CSM.digital_active())
	d1.bus.tripped = true
	check("защита сработала: не работает", not CSM.digital_active())
	d1.activate()
	check("ручка сбрасывает защиту", not d1.bus.tripped and CSM.digital_active())

	print("== 3. Ворота")
	d1.bus.enabled = false
	check("Реалистичный без запитанного контроллера: дистанции и слияния нет", not CSM.distance_on() and not CSM.merge_on())
	d1.bus.enabled = true
	check("с запитанным контроллером дистанция и слияние включены", CSM.distance_on() and CSM.merge_on())
	d1.bus.enabled = false
	CSM.apply_preset(CarPresets.SIMPLE)
	check("«Простой»: виртуальный контроллер, прибор не нужен", CSM.digital_active() and CSM.distance_on() and CSM.merge_on())
	CSM.apply_preset(CarPresets.REALISTIC)
	check("зона тайм-аут: без цифровой системы постоянный", is_equal_approx(CSM.zone_timeout(), ConflictZone.WAIT_TIMEOUT))
	d1.bus.enabled = true
	check("зона тайм-аут: у цифровой системы emergency_timeout «Реалистичного»", is_equal_approx(CSM.zone_timeout(), CSM.rules.emergency_timeout))
	d1.bus.enabled = false

	print("== 4. Машина за ведущим")
	var road := piece(ROAD_PATH, Vector3.ZERO)
	await get_tree().physics_frame
	await get_tree().physics_frame
	var lead := await _spawn()
	var back := await _spawn()
	lead.snap_to(road, 0, 14.0, FWD)
	back.snap_to(road, 0, 8.0, FWD)
	lead.speed = 0.0
	back.speed = 4.0
	var blind := back.plan_constraints()
	check("без цифровой системы машина ведущего не видит", blind.min_of_kinds([Constraint.Kind.LEADER, Constraint.Kind.OBSTACLE]) == INF)
	d1.bus.enabled = true
	var seeing := back.plan_constraints()
	check("с запитанным контроллером ведущий учтён", seeing.min_of_kinds([Constraint.Kind.LEADER, Constraint.Kind.OBSTACLE]) < INF)
	check("и машина тормозит сильнее слепой", seeing.limit() < blind.limit())
	check("защита D7 (снятие мотора у застрявшей) включена цифровой системой", back._protection_on())
	d1.bus.enabled = false
	check("контроллер выключили: машина снова слепая, защита выключена", is_equal_approx(back.plan_constraints().limit(), blind.limit()) and not back._protection_on())

	print("== 5. Застрявшие")
	CSM.set_option(&"emergency_timeout", 1.0)
	lead.snap_to(road, 0, 14.0, FWD)
	lead.speed = 0.0
	lead.track_idle(0.6)
	lead.track_idle(0.6)
	check("без цифровой системы простой идёт, но застрявшей не называется", lead.idle_t > 1.1 and not lead.stuck)
	d1.bus.enabled = true
	lead.track_idle(0.1)
	check("с запитанным контроллером прошедшая выдержка делает машину застрявшей", lead.stuck)
	check("контроллер называет её в списке и в сводке", d1.stuck_vehicles().has(lead) and int(d1.counts().stuck) == 1)
	lead.speed = 2.0
	lead.track_idle(0.1)
	check("тронулась: простой сброшен", lead.idle_t == 0.0 and not lead.stuck)
	d1.bus.enabled = false
	check("выключенный контроллер никого не знает", d1.known_vehicles().is_empty())

	print("== 6. Сейв")
	d1.bus.i_max = 2.5
	var data := d1.save_data()
	d1.bus.i_max = 1.0
	d1.load_data(data)
	check("предел тока и номер переживают сейв", is_equal_approx(d1.bus.i_max, 2.5) and d1.dig_id == int(data.id))

	print("== 7. Удаление")
	d1.bus.enabled = true
	check("пока контроллер стоит, система работает", CSM.digital_active())
	e1.queue_free()
	await get_tree().process_frame
	await get_tree().process_frame
	check("контроллер удалён: цифровой системы нет, машины слепые", not CSM.digital_active() and CSM.digital_controllers().is_empty())

	CSM.apply_rules(_saved.rules)
	PGM.bus.enabled = _saved.bus
	PGM.bus.tripped = _saved.tripped
	PGM.mains.on = _saved.mains
	PGM.rules.supply_required = _saved.supply
	PGM.load_for_lights = _saved.load
	print("ИТОГ: ", "OK" if _fails == 0 else "ОШИБОК %d" % _fails)
