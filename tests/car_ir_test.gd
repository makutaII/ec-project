extends Node

# XX claude-car CS6 D3 (новый файл)
## Тест ИК-датчика дистанции (ATTN_28, D3). Запуск: tests/car_ir_test.tscn, F6, смотреть Output. FAIL быть не должно.
## Идущая следом машина видит ведущую (ограничение «ведущий» или «обломок» в её плане) так: по помощи `distance_assist` или цифровой системе на любой дальности;
## своим ИК-датчиком, если ведущая ближе его дальности и у неё есть передатчик сзади; иначе слепая. Ведущая стоит на той же полосе (HALTED).
## Раскладка: односторонняя прямая 42.5 ю на оси, ведомая на dist 1, ведущая на dist 1 + d. Тест возвращает правила как было.

const ROAD_PATH := "res://data/roads/objects/road_s42_5.tres"
const CAR_PATH := "res://data/cars/objects/car_red.tres"

var _fails := 0
var _road: Entity
var _follower: C_RoadVehicle
var _leader: C_RoadVehicle


func check(title: String, ok: bool) -> void:
	if not ok:
		_fails += 1
	print(("  OK    " if ok else "  FAIL  "), title)


func spawn(path: String, pos: Vector3) -> Entity:
	var e: Entity = EntityFactory.new().create_from_setting(load(path))
	add_child(e)
	e.global_transform = Transform3D(Basis.IDENTITY, pos)
	return e


## Ведущая стоит на расстоянии d впереди ведомой. Сколько допустимая скорость по ведущей (INF: не видит)
func follow_limit(d: float) -> float:
	_leader.snap_to(_road, 0, 1.0 + d, Vector3.FORWARD)
	_leader.mode = C_RoadVehicle.Mode.HALTED
	_leader.speed = 0.0
	_follower.snap_to(_road, 0, 1.0, Vector3.FORWARD)
	return _follower.plan_constraints().min_of_kinds([Constraint.Kind.LEADER, Constraint.Kind.OBSTACLE])


func strip(v: C_RoadVehicle) -> void:
	for k in CarDeviceConfig.KINDS:
		v.remove_device(k)


func _ready() -> void:
	var saved := CarRules.from_dict(CSM.rules.to_dict())
	_road = spawn(ROAD_PATH, Vector3.ZERO)
	var fe := spawn(CAR_PATH, Vector3(0, 20, 60))
	var le := spawn(CAR_PATH, Vector3(0, 20, 80))
	await get_tree().physics_frame
	await get_tree().physics_frame
	_follower = fe.get_comp(C_RoadVehicle) as C_RoadVehicle
	_leader = le.get_comp(C_RoadVehicle) as C_RoadVehicle
	var len := _follower.body_length()
	print("   длина кузова %.1f ю" % len)

	print("== 1. «Реалистичный»: помощи нет, система не запитана")
	CSM.apply_preset(CarPresets.REALISTIC)
	CSM.set_option(&"virtual_controller", false)
	strip(_follower)
	strip(_leader)
	check("ни помощи, ни датчика: слепая", _follower.distance_mode() == &"none")
	check("ведущую впереди не видит (дальность не важна)", follow_limit(len + 6.0) == INF)

	print("== 2. ИК-датчик")
	_follower.add_device(&"ir_distance")
	_follower.set_device_param(&"ir_distance", &"range_dist", 10.0)
	check("с датчиком режим «ir»", _follower.distance_mode() == &"ir")
	check("у ведущей нет передатчика: не видит", follow_limit(len + 6.0) == INF)
	_leader.add_device(&"ir_distance")
	check("у ведущей есть передатчик, она ближе дальности (зазор 6 ю из 10): видит", follow_limit(len + 6.0) < INF)
	check("дальше дальности (зазор 14 ю из 10): не видит", follow_limit(len + 14.0) == INF)
	_follower.set_device_param(&"ir_distance", &"range_dist", 18.0)
	check("дальность 18: зазор 14 ю виден", follow_limit(len + 14.0) < INF)
	check("зазор 20 ю из 18 не виден", follow_limit(len + 20.0) == INF)
	_leader.set_device_param(&"ir_distance", &"transmitter", false)
	check("передатчик ведущей выключен: не видит", follow_limit(len + 6.0) == INF)
	_leader.set_device_param(&"ir_distance", &"transmitter", true)

	print("== 3. Помощь заменяет датчик")
	CSM.apply_preset(CarPresets.STANDARD)
	strip(_follower)
	strip(_leader)
	check("«Стандарт»: помощь дистанции, слепая машина тоже держит дистанцию", _follower.distance_mode() == &"help")
	check("видит на любой дальности (зазор 30 ю)", follow_limit(len + 30.0) < INF)

	print("== 4. Устройства не обязательны: виртуальный датчик")
	CSM.apply_preset(CarPresets.REALISTIC)
	CSM.set_option(&"virtual_controller", false)
	CSM.set_option(&"devices_required", false)
	strip(_follower)
	strip(_leader)
	check("виртуальный датчик: режим «ir»", _follower.distance_mode() == &"ir")
	check("зазор 6 ю в пределах дальности по умолчанию: видит", follow_limit(len + 6.0) < INF)
	check("зазор 30 ю: не видит", follow_limit(len + 30.0) == INF)

	print("== 5. Цифровая система")
	CSM.apply_preset(CarPresets.REALISTIC)
	CSM.set_option(&"virtual_controller", true)
	strip(_follower)
	_follower.add_device(&"decoder")
	check("цифровая машина под системой: помощь, видит на любой дальности (зазор 30 ю)", _follower.distance_mode() == &"help" and follow_limit(len + 30.0) < INF)
	strip(_follower)
	check("без декодера (устройства обязательны) под систему не попадает", _follower.distance_mode() == &"none")

	CSM.apply_rules(saved)
	print("== Итого: %s" % ("всё прошло" if _fails == 0 else "провалено проверок: %d" % _fails))
