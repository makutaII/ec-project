extends Node

## Тест заднего хода (ATTN_28 §28.4). Запуск: tests/car_reverse_test.tscn, F6, смотреть Output. FAIL быть не должно.
## Сценарий: машина переехала стык, сдаёт назад через него же, нос не разворачивается, потом снова едет вперёд.

const ROAD := "res://data/roads/objects/road_s20.tres"
const CAR := "res://data/cars/objects/car_blue.tres"

var _fails := 0


func check(title: String, ok: bool) -> void:
	if not ok:
		_fails += 1
	print(("  OK    " if ok else "  FAIL  "), title)


func _piece(path: String, pos: Vector3) -> Entity:
	var e: Entity = EntityFactory.new().create_from_setting(load(path))
	add_child(e)
	e.global_position = pos
	return e


func _wait(cond: Callable) -> bool:
	for i in 1200:
		if cond.call():
			return true
		await get_tree().physics_frame
	return cond.call()


func _ready() -> void:
	var r0 := _piece(ROAD, Vector3.ZERO)
	var r1 := _piece(ROAD, Vector3(0, 0, -20))
	var car := _piece(CAR, Vector3(0, 30, 0))
	for i in 5:
		await get_tree().physics_frame
	var v := car.get_comp(C_RoadVehicle) as C_RoadVehicle
	check("вне дороги задний ход не включается", not v.start_reverse())
	check("посадка", v.snap_to(r0, 0, 16.0, Vector3(0, 0, -1)))
	check("переехала на второй кусок", await _wait(func() -> bool: return v.state.get("track") == r1 and v.state.dist > 1.0 and v.state.dist < 19.0))
	var z0 := car.global_position.z
	check("задний ход включился", v.start_reverse() and v.is_reversing())
	check("колёса крутятся назад", v.roll_speed() < 0.0 and v.wheel_speed() < 0.0)
	check("закончил", await _wait(func() -> bool: return not v.is_reversing()))
	check("отъехала назад на REVERSE_DIST", absf(car.global_position.z - z0 - C_RoadVehicle.REVERSE_DIST) < 0.2)
	check("нос не развернулся", (-car.global_basis.z).dot(Vector3(0, 0, -1)) > 0.99)
	var z1 := car.global_position.z
	check("снова едет вперёд", await _wait(func() -> bool: return car.global_position.z < z1 - 1.0))

	print("== Итого: %s" % ("всё прошло" if _fails == 0 else "провалено проверок: %d" % _fails))
