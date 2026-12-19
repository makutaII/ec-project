extends Node

# XX claude-car CS6 D2 (новый файл)
## Тест устройств машины (ATTN_28, D2). Запуск: tests/car_devices_test.tscn, F6, смотреть Output. FAIL быть не должно.
## Сценарии: 1) паспорта устройств: у каждого вида есть ресурс, словарь и копия совпадают, числа зажимаются; 2) машина: список из паспорта,
## правка идёт по копии и паспорт не меняется; 3) ограничитель скорости меняет предел; 4) сейв и загрузка возвращают устройства.

const CAR_PATH := "res://data/cars/objects/car_red.tres"

var _fails := 0


func check(title: String, ok: bool) -> void:
	if not ok:
		_fails += 1
	print(("  OK    " if ok else "  FAIL  "), title)


func spawn_car() -> C_RoadVehicle:
	var e: Entity = EntityFactory.new().create_from_setting(load(CAR_PATH))
	add_child(e)
	return e.get_comp(C_RoadVehicle) as C_RoadVehicle


func _ready() -> void:
	print("== 1. Паспорта устройств")
	var all_ok := true
	for k in CarDeviceConfig.KINDS:
		var c := CarDeviceConfig.for_kind(k)
		all_ok = all_ok and c != null and c.kind() == k and CarDeviceConfig.NAMES.has(k) and CarDeviceConfig.HINTS.has(k)
		all_ok = all_ok and c.to_dict() == CarDeviceConfig.from_dict(c.to_dict()).to_dict() and c.copy() != c
	check("у каждого вида есть ресурс, название, подсказка; словарь и копия совпадают", all_ok)
	var ir := CarDeviceConfig.from_dict({"kind": "ir_distance", "range_dist": 100.0}) as CarIrDistanceConfig
	check("дальность ИК зажата в 18 ю", ir != null and ir.range_dist == 18.0)
	check("неизвестный вид даёт null", CarDeviceConfig.from_dict({"kind": "nope"}) == null)

	print("== 2. Машина")
	var v := spawn_car()
	await get_tree().physics_frame
	var passport := CarConfig.from_entity(v.entity)
	check("в паспорте красной машины цифровой декодер и больше ничего", v.devices().size() == 1 and v.is_digital() and not v.has_custom_devices())
	var ver := v.devices_version
	check("повторный декодер не навешивается", not v.add_device(&"decoder"))
	v.remove_device(&"decoder")
	check("декодер снят: аналоговая машина, список назначен в игре", v.devices().is_empty() and not v.is_digital() and v.has_custom_devices())
	check("декодер навешивается обратно", v.add_device(&"decoder") and v.has_device(&"decoder") and v.is_digital())
	check("правка не меняет паспорт", passport.devices.size() == 1)
	check("версия списка выросла", v.devices_version > ver)
	ver = v.devices_version
	v.set_device_param(&"decoder", &"digital", true)
	check("то же значение версию не меняет", v.devices_version == ver)
	v.set_device_param(&"decoder", &"digital", false)
	check("аналоговый декодер: не цифровая", v.has_device(&"decoder") and not v.is_digital())

	print("== 3. Ограничитель скорости")
	var base := v.max_speed()
	check("без ограничителя предел паспортный (%.1f)" % base, absf(base - passport.max_speed) < 0.001)
	v.add_device(&"speed_limiter")
	v.set_device_param(&"speed_limiter", &"limit", 6.0)
	check("с ограничителем 6 предел 6", absf(v.max_speed() - 6.0) < 0.001)
	v.set_device_param(&"speed_limiter", &"limit", 60.0)
	check("ограничитель выше паспортной скорости не повышает её", absf(v.max_speed() - base) < 0.001)
	v.set_device_param(&"speed_limiter", &"limit", 6.0)

	print("== 3б. Цифровая система и декодер")
	var saved_rules := CarRules.from_dict(CSM.rules.to_dict())
	CSM.apply_preset(CarPresets.REALISTIC)
	CSM.set_option(&"virtual_controller", true)   # цифровая система работает без прибора на столе
	var v3 := spawn_car()
	await get_tree().physics_frame
	v3.remove_device(&"decoder")
	check("устройства обязательны, декодера нет: машина слепая для системы", CSM.rules.devices_required and not v3.digital_covered())
	v3.add_device(&"decoder")
	check("цифровой декодер: система видит машину", v3.digital_covered())
	CSM.apply_preset(CarPresets.SIMPLE)
	v3.remove_device(&"decoder")
	check("«Простой»: устройства виртуальные, видит и без декодера", v3.digital_covered())
	CSM.apply_rules(saved_rules)

	print("== 4. Сейв")
	var data := v.save_data()
	var v2 := spawn_car()
	await get_tree().physics_frame
	v2.load_data(data)
	check("после загрузки те же устройства и числа", v2.has_custom_devices() and v2.has_device(&"decoder") and not v2.is_digital() and absf(v2.max_speed() - 6.0) < 0.001)
	v2.remove_device(&"speed_limiter")
	check("снятое устройство пропало, предел паспортный", not v2.has_device(&"speed_limiter") and absf(v2.max_speed() - base) < 0.001)
	v2.clear_custom_devices()
	check("«как в паспорте» возвращает декодер паспорта", v2.devices().size() == 1 and v2.is_digital() and not v2.has_custom_devices())

	print("== Итого: %s" % ("всё прошло" if _fails == 0 else "провалено проверок: %d" % _fails))
