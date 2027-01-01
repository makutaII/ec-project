extends Node

## Тест прицепа в движении (ATTN_28 §28.4). Запуск: tests/car_trailer_traffic_test.tscn, F6, смотреть Output. FAIL быть не должно.
## Сценарии: 1) идущая сзади встаёт за прицепом, а не за тягачом; 2) удар в прицеп это авария с тягачом; 3) седельный тягач берёт полуприцеп.

const ROAD := "res://data/roads/objects/road_s20.tres"
const CAR := "res://data/cars/objects/car_red.tres"
const TRUCK := "res://data/cars/objects/truck_flatbed.tres"
const TRAILER := "res://data/cars/objects/trailer_flatbed.tres"
const TRACTOR := "res://data/cars/objects/tractor_unit.tres"
const SEMI := "res://data/cars/objects/semitrailer_flatbed.tres"
const FWD := Vector3(0, 0, -1)

var _fails := 0


func check(title: String, ok: bool) -> void:
	if not ok:
		_fails += 1
	print(("  OK    " if ok else "  FAIL  "), title)


func _spawn(path: String, pos: Vector3) -> Entity:
	var e: Entity = EntityFactory.new().create_from_setting(load(path))
	add_child(e)
	e.global_position = pos
	return e


func _frames(n: int) -> void:
	for i in n:
		await get_tree().physics_frame


func _veh(e: Entity) -> C_RoadVehicle:
	return e.get_comp(C_RoadVehicle) as C_RoadVehicle


func _ready() -> void:
	var saved := CSM.rules.duplicate()
	CSM.apply_preset(CarPresets.STANDARD)
	var roads: Array[Entity] = []
	for i in 5:
		roads.append(_spawn(ROAD, Vector3(0, 0, -20.0 * i)))
	var truck := _spawn(TRUCK, Vector3(500, 0, 0))
	var trailer := _spawn(TRAILER, Vector3(500, 0, 30))
	var car := _spawn(CAR, Vector3(600, 0, 0))
	await _frames(5)
	var t := trailer.get_comp(C_Trailer) as C_Trailer
	var lead := _veh(truck)
	lead.power_on = false   # грузовик с прицепом стоит
	lead.snap_to(roads[3], 0, 10.0, FWD)
	t.couple(truck)
	await _frames(5)
	var tail := lead.tail_length()
	check("прицеп удлиняет состав", tail > 3.0)

	print("== 1. Дистанция")
	var v := _veh(car)
	v.snap_to(roads[0], 0, 2.0, FWD)
	await _frames(900)
	var rear := trailer.global_position.z + 3.1
	check("легковая встала за прицепом без аварии", v.mode != C_RoadVehicle.Mode.CRASHED and v.speed < 0.1
			and car.global_position.z - v.body_length() * 0.5 > rear - 0.2)

	print("== 2. Удар в прицеп")
	car.global_position = trailer.global_position + Vector3(0, 0, 1.0)
	v.mode = C_RoadVehicle.Mode.DRIVING
	v.speed = 3.0
	CSM._check_pair(v, lead)
	check("наезд на прицеп это авария", v.mode == C_RoadVehicle.Mode.CRASHED)

	print("== 3. Полуприцеп")
	var tractor := _spawn(TRACTOR, Vector3(100, 0, 0))
	var semi := _spawn(SEMI, Vector3(100, 0, 6.2))
	await _frames(6)
	var s := semi.get_comp(C_Trailer) as C_Trailer
	check("сел на седло", s.tractor == tractor)
	var pin := semi.global_transform * s.coupler_point()
	check("шкворень на седле, полуприцеп ровно", pin.distance_to(tractor.global_transform * C_Trailer.hitch_point(tractor)) < 0.05
			and semi.global_basis.y.y > 0.99)

	CSM.rules = saved
	print("== Итого: %s" % ("всё прошло" if _fails == 0 else "провалено проверок: %d" % _fails))
