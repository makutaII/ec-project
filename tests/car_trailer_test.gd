extends Node3D

## Тест прицепа (ATTN_28 §28.4). Запуск: tests/car_trailer_test.tscn, F6, смотреть Output. FAIL быть не должно.
## Сценарий: прицеп цепляется к грузовику, едет за ним по прямой и по кругу, расцепляется при опрокидывании.

const TRUCK := "res://data/cars/objects/truck_flatbed.tres"
const TRAILER := "res://data/cars/objects/trailer_flatbed.tres"

var _fails := 0


func check(title: String, ok: bool) -> void:
	if not ok:
		_fails += 1
	print(("  OK    " if ok else "  FAIL  "), title)


func _spawn(path: String, pos: Vector3) -> Entity:
	var e: Entity = EntityFactory.new().create_from_setting(load(path))
	e.position = pos
	add_child(e)
	return e


func _frames(n: int) -> void:
	for i in n:
		await get_tree().physics_frame


func _gap(truck: Entity, t: C_Trailer) -> float:
	return (truck.global_transform * C_Trailer.hitch_point(truck)).distance_to(t.entity.global_transform * t.coupler_point())


func _ready() -> void:
	var truck := _spawn(TRUCK, Vector3.ZERO)
	var trailer := _spawn(TRAILER, Vector3(0.5, 0.0, 9.5))
	await _frames(6)
	var t := trailer.get_comp(C_Trailer) as C_Trailer
	check("сцепился с грузовиком", t.tractor == truck)
	check("петля на крюке", _gap(truck, t) < 0.05)
	for i in 120:
		truck.global_position += Vector3(0, 0, -0.1)
		await get_tree().physics_frame
	check("по прямой идёт следом", absf(trailer.global_position.x) < 0.1 and _gap(truck, t) < 0.2)
	check("колёса получают скорость вперёд", t.speed > 1.0)
	var center := truck.global_position + Vector3(-15, 0, 0)
	var a := 0.0
	for i in 300:
		a += 0.012
		truck.global_transform = Transform3D(Basis(Vector3.UP, a), center + Vector3(cos(a), 0.0, -sin(a)) * 15.0)
		await get_tree().physics_frame
	var hitch := truck.global_transform * C_Trailer.hitch_point(truck)
	var axle := trailer.global_transform * t.axle_point()
	check("в повороте ось срезает внутрь", Vector2(axle.x - center.x, axle.z - center.z).length() < Vector2(hitch.x - center.x, hitch.z - center.z).length() - 0.3)
	check("сцепка не расходится", _gap(truck, t) < 0.3)
	var sig := trailer.get_comp(C_CarSignals) as C_CarSignals
	check("у прицепа нет фар", not sig.roles.has(&"headlight_l") and sig.roles.has(&"taillight_l"))
	var data := t.save_data()
	check("сейв помнит сцепку", data.coupled and (data.tractor_at as Vector3).is_equal_approx(truck.global_position))
	truck.global_basis = Basis(Vector3.FORWARD, PI * 0.5)
	await _frames(3)
	check("тягач опрокинулся: прицеп отцепился", not t.is_coupled())

	# Дорога над столом: пол на 0.8 ниже машин (как под щелью стыка), прицеп не должен проваливаться на него
	var floor_body := StaticBody3D.new()
	floor_body.collision_layer = Global.active_layers([&"ground"])
	var shape := CollisionShape3D.new()
	var slab := BoxShape3D.new()
	slab.size = Vector3(60, 0.2, 60)
	shape.shape = slab
	floor_body.add_child(shape)
	add_child(floor_body)
	floor_body.global_position = Vector3(200, 4.1, 0)
	var truck2 := _spawn(TRUCK, Vector3(200, 5, 0))
	var trailer2 := _spawn(TRAILER, Vector3(200, 5, 9.5))
	await _frames(6)
	var lowest := 100.0
	for i in 120:
		truck2.global_position += Vector3(0, 0, -0.1)
		await get_tree().physics_frame
		lowest = minf(lowest, trailer2.global_position.y)
	check("без дороги под осью прицеп держит высоту тягача", lowest > 4.95)

	print("== Итого: %s" % ("всё прошло" if _fails == 0 else "провалено проверок: %d" % _fails))
