extends Node

# XX claude-car CS6 D5 (новый файл)
## Тест магнитов и датчика Холла (ATTN_28, D5). Запуск: tests/car_magnet_test.tscn, F6, смотреть Output. FAIL быть не должно.
## Сценарии: 1) без датчика Холла магниты не читаются; 2) с датчиком: S ставит предел скорости, SS снимает, N останавливает на время; 3) виртуальный датчик при
## необязательных устройствах; 4) свет и «смена полосы» запоминаются; 5) паспорт магнита и сейв. Тест возвращает правила как было.
## Раскладка: односторонняя прямая 42.5 ю, магниты S (5 ю/с) в 10 ю, SS в 22 ю, N (2 с) в 32 ю, машина с dist 1.

const ROAD_PATH := "res://data/roads/objects/road_s42_5.tres"
const CAR_PATH := "res://data/cars/objects/car_red.tres"

var _fails := 0


func check(title: String, ok: bool) -> void:
	if not ok:
		_fails += 1
	print(("  OK    " if ok else "  FAIL  "), title)


func spawn(path: String, pos: Vector3) -> Entity:
	var e: Entity = EntityFactory.new().create_from_setting(load(path))
	add_child(e)
	e.global_transform = Transform3D(Basis.IDENTITY, pos)
	return e


func frames(n: int) -> void:
	for i in n:
		await get_tree().physics_frame


func wait_until(cond: Callable, limit := 1500) -> bool:
	for i in limit:
		if cond.call():
			return true
		await get_tree().physics_frame
	return cond.call()


func _ready() -> void:
	var saved := CarRules.from_dict(CSM.rules.to_dict())
	CSM.apply_preset(CarPresets.REALISTIC)
	CSM.set_option(&"end_of_road", int(CarRules.EndOfRoad.HALT))
	CSM.set_option(&"virtual_controller", true)   # шина запитана без прибора (магнитам она не нужна, но навесы дороги её ждут)
	var road := spawn(ROAD_PATH, Vector3.ZERO)
	var host := road.get_comp(C_RoadDevices) as C_RoadDevices
	var m1 := host.add_device(RoadDevice.KIND_MAGNET)
	m1.s = 10.0
	m1.command = RoadDevice.CMD_SPEED
	m1.limit = 5.0
	var m2 := host.add_device(RoadDevice.KIND_MAGNET)
	m2.s = 22.0
	m2.command = RoadDevice.CMD_SPEED
	m2.limit = 0.0
	var m3 := host.add_device(RoadDevice.KIND_MAGNET)
	m3.s = 32.0
	m3.command = RoadDevice.CMD_STOP
	m3.hold_time = 2.0
	var ce := spawn(CAR_PATH, Vector3(0, 20, 60))
	await frames(3)
	var v := ce.get_comp(C_RoadVehicle) as C_RoadVehicle
	var vmax := v._config().max_speed

	print("== 1. Без датчика Холла магниты не читаются")
	check("коды полярности: S, SS, N", m1.polarity_code() == "S" and m2.polarity_code() == "SS" and m3.polarity_code() == "N")
	check("устройства обязательны, датчика нет: магниты не читает", CSM.rules.devices_required and not v.reads_magnets())
	v.snap_to(road, 0, 1.0, Vector3.FORWARD)
	await wait_until(func(): return float(v.state.dist) > 14.0)
	check("прошла магнит S в 10 ю: предела нет (%.1f)" % v.max_speed(), v.magnet_limit == 0.0 and absf(v.max_speed() - vmax) < 0.01)

	print("== 2. С датчиком Холла")
	v.add_device(&"hall")
	v.snap_to(road, 0, 1.0, Vector3.FORWARD)
	check("с датчиком читает магниты", v.reads_magnets())
	await wait_until(func(): return float(v.state.dist) > 12.0)
	check("прошла S: предел 5 (%.1f)" % v.magnet_limit, absf(v.magnet_limit - 5.0) < 0.01 and absf(v.max_speed() - 5.0) < 0.01)
	await frames(120)   # торможение от 15 до 5 при тормозе 12 занимает около секунды
	check("и едет не быстрее предела (%.1f)" % v.speed, v.speed < 5.3)
	await wait_until(func(): return float(v.state.dist) > 24.0)
	check("прошла SS в 22 ю: предел снят", v.magnet_limit == 0.0 and absf(v.max_speed() - vmax) < 0.01)
	await wait_until(func(): return v.motor_cut == &"stop")
	check("прошла N в 32 ю: мотор отключён по магниту на 2 с", v.motor_cut == &"stop" and v.magnet_hold_t > 0.0 and v.max_speed() == 0.0)
	await wait_until(func(): return v.speed < 0.05)
	check("машина остановилась на проводе", v.speed < 0.05 and v.mode == C_RoadVehicle.Mode.DRIVING)
	var stopped_at := float(v.state.dist)
	await wait_until(func(): return v.motor_on(), 400)
	check("через 2 с мотор снова тянет", v.motor_on())
	await frames(60)
	check("и машина поехала дальше (%.1f > %.1f)" % [float(v.state.dist), stopped_at], float(v.state.dist) > stopped_at + 0.2 or v.mode == C_RoadVehicle.Mode.HALTED)

	print("== 3. Виртуальный датчик при необязательных устройствах")
	CSM.set_option(&"devices_required", false)
	var ce2 := spawn(CAR_PATH, Vector3(0, 20, 80))
	await frames(3)
	var v2 := ce2.get_comp(C_RoadVehicle) as C_RoadVehicle
	v2.remove_device(&"decoder")
	check("датчика нет, но устройства не обязательны: магниты читает", v2.reads_magnets())
	v2.snap_to(road, 0, 1.0, Vector3.FORWARD)
	await wait_until(func(): return float(v2.state.dist) > 12.0)
	check("предел магнита действует", absf(v2.magnet_limit - 5.0) < 0.01)
	CSM.set_option(&"devices_required", true)

	print("== 4. Свет и смена полосы")
	var lt := RoadDevice.make(RoadDevice.KIND_MAGNET, {"command": "light", "light_on": true})
	var ln := RoadDevice.make(RoadDevice.KIND_MAGNET, {"command": "lane"})
	check("коды: свет NS, смена полосы SN", lt.polarity_code() == "NS" and ln.polarity_code() == "SN")
	v._on_magnet(lt)
	v._on_magnet(ln)
	check("свет включён, «скоро смена полосы» запомнена", v.lights_on and v.lane_notice_t > 2.0)

	print("== 5. Паспорт и сейв")
	var cfg := RoadMagnetConfig.new()
	check("паспорт магнита: вид, команда speed, предел 5, стоит 5 с", cfg.kind() == RoadDevice.KIND_MAGNET and cfg.command == &"speed" and cfg.limit == 5.0 and cfg.hold_time == 5.0)
	var back := RoadDevice.make(RoadDevice.KIND_MAGNET, m3.to_dict())
	check("сейв навеса возвращает команду и числа", back.command == &"stop" and absf(back.hold_time - 2.0) < 0.001 and back.to_dict() == m3.to_dict())
	v.magnet_limit = 7.0
	var data := v.save_data()
	var ce3 := spawn(CAR_PATH, Vector3(0, 20, 100))
	await frames(3)
	var v3 := ce3.get_comp(C_RoadVehicle) as C_RoadVehicle
	v3.load_data(data)
	check("предел магнита и свет в сейве машины", absf(v3.magnet_limit - 7.0) < 0.001 and v3.lights_on)

	CSM.apply_rules(saved)
	print("== Итого: %s" % ("всё прошло" if _fails == 0 else "провалено проверок: %d" % _fails))
