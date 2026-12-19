extends Node

# XX claude-car C4 b) (новый файл)
## Тест опции crash_push (ATTN_28 CS6, C4 вариант b): после аварии виновная с работающим мотором толкает обломок вдоль провода, пока обе не съедут с него.
## Запуск: tests/crash_push_test.tscn, F6, смотреть Output. FAIL быть не должно. Сценарии: 1) опция выключена (по умолчанию): обе стоят; 2) включена: обе сдвигаются вперёд
## и сходят с провода у его конца; 3) защита мотора (цифровая система, emergency_timeout) прекращает давление.

const ROAD_PATH := "res://data/roads/objects/road_s20.tres"
const CAR_PATH := "res://data/cars/objects/car_red.tres"
const FWD := Vector3(0, 0, -1)

var _fails := 0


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


func _wait(cond: Callable, frames := 900) -> bool:
	for i in frames:
		if cond.call():
			return true
		await get_tree().physics_frame
	return cond.call()


func _clear(nodes: Array) -> void:
	for n in nodes:
		if is_instance_valid(n):
			(n as Node).queue_free()
	await get_tree().process_frame
	await get_tree().process_frame


## Две дороги подряд, стоящая у конца второй и наезжающая сзади. Возвращает [куски, стоящая, наезжающая, сущности машин]
func _crash_setup() -> Array:
	var a0 := piece(ROAD_PATH, Vector3(0, 0, 0))
	var a1 := piece(ROAD_PATH, Vector3(0, 0, -20))
	var e_lead := piece(CAR_PATH, Vector3(500, 0, 0))
	var e_back := piece(CAR_PATH, Vector3(500, 0, 5))
	await get_tree().physics_frame
	await get_tree().physics_frame
	var lead := e_lead.get_comp(C_RoadVehicle) as C_RoadVehicle
	var back := e_back.get_comp(C_RoadVehicle) as C_RoadVehicle
	lead.snap_to(a1, 0, 15.0, FWD)
	back.snap_to(a0, 0, 12.0, FWD)
	return [[a0, a1, e_lead, e_back], lead, back]


func _ready() -> void:
	var saved := CSM.rules.duplicate()
	CSM.apply_preset(CarPresets.STANDARD)
	CSM.keep_distance = false

	print("== 1. Опция выключена")
	check("по умолчанию crash_push выключен во всех пресетах", not CarPresets.make(CarPresets.SIMPLE).crash_push and not CarPresets.make(CarPresets.STANDARD).crash_push and not CarPresets.make(CarPresets.REALISTIC).crash_push)
	var s1 := await _crash_setup()
	var lead: C_RoadVehicle = s1[1]
	var back: C_RoadVehicle = s1[2]
	var n1 := CSM.crash_count
	var crashed := await _wait(func(): return CSM.crash_count > n1)
	check("наезд: авария случилась", crashed)
	var z_lead := lead.entity.global_position.z
	for i in 180:
		await get_tree().physics_frame
	check("без опции обе стоят на месте", absf(lead.entity.global_position.z - z_lead) < 0.01 and lead.mode == C_RoadVehicle.Mode.CRASHED and back.mode == C_RoadVehicle.Mode.CRASHED)
	await _clear(s1[0])

	print("== 2. Опция включена")
	CSM.set_option(&"crash_push", true)
	var s2 := await _crash_setup()
	lead = s2[1]
	back = s2[2]
	var n2 := CSM.crash_count
	crashed = await _wait(func(): return CSM.crash_count > n2)
	check("наезд: авария случилась", crashed)
	var z_back := back.entity.global_position.z
	var off := await _wait(func(): return lead.mode == C_RoadVehicle.Mode.OFF_ROAD and back.mode == C_RoadVehicle.Mode.OFF_ROAD)
	check("у конца провода обе съехали с дороги и остались стоять вне неё", off)
	check("виновная прошла вперёд вслед за обломком (не меньше метра)", back.entity.global_position.z < z_back - 1.0)
	check("обе за концом провода (конец второго куска z -30)", lead.entity.global_position.z <= -29.9 and back.entity.global_position.z <= -29.9)
	await _clear(s2[0])

	print("== 3. Защита мотора")
	# авария без цифровой системы (при ней машины не разбиваются), потом система включается: защита снимает мотор у виновной, пока она ещё на проводе
	CSM.set_option(&"emergency_timeout", 0.5)
	var s3 := await _crash_setup()
	lead = s3[1]
	back = s3[2]
	var n3 := CSM.crash_count
	crashed = await _wait(func(): return CSM.crash_count > n3)
	check("наезд: авария случилась", crashed)
	CSM.set_option(&"virtual_controller", true)
	var cut := await _wait(func(): return back.motor_cut == &"protection", 240)
	check("цифровая защита отключила мотор виновной", cut)
	check("к этому моменту виновная ещё в аварии на проводе", back.mode == C_RoadVehicle.Mode.CRASHED)
	var z_after := back.entity.global_position.z
	for i in 60:
		await get_tree().physics_frame
	check("давление прекратилось: больше не двигается", absf(back.entity.global_position.z - z_after) < 0.01)
	await _clear(s3[0])

	CSM.apply_rules(saved)
	print("ИТОГ: ", "OK" if _fails == 0 else "ОШИБОК %d" % _fails)
