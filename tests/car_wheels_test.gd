extends Node

## Тест колёс машины (ATTN_28 D8). Запуск: tests/car_wheels_test.tscn, F6, смотреть Output. FAIL быть не должно.
## Сценарии: 1) узлы с ролями, собранные кодом (как из .glb): числа из extras, вращение, руление; 2) машина-примитив из каталога.

const CAR_PATH := "res://data/cars/objects/car_blue.tres"

var _fails := 0


func check(title: String, ok: bool) -> void:
	if not ok:
		_fails += 1
	print(("  OK    " if ok else "  FAIL  "), title)


func _wheel(model: Node3D, n: int, pos: Vector3, props: Dictionary) -> Node3D:
	var w := Node3D.new()
	w.position = pos
	w.set_meta(&"extras", props.merged({"role": "wheel_%d" % n}))
	model.add_child(w)
	return w


func _ready() -> void:
	print("== 1. Узлы с ролями")
	var model := Node3D.new()
	add_child(model)
	var front := _wheel(model, 1, Vector3(-1.0, 0.5, -1.5), {"radius": 0.5, "steer": 1, "driven": 0})
	var rear := _wheel(model, 3, Vector3(-1.0, 0.5, 1.5), {"radius": 0.5, "steer": 0, "driven": 1})
	var rig := CarWheels.build(PartRegistry.build(model), model, 0.45)
	check("два колеса", rig.wheels.size() == 2)
	rig.spin(0.1, 1.0, 0.0)
	rig.apply()
	check("буксует только ведущее", front.basis.is_equal_approx(Basis.IDENTITY) and not rear.basis.is_equal_approx(Basis.IDENTITY))
	check("вперёд: верх колеса идёт к носу (-Z)", (rear.basis * Vector3.UP).z < 0.0)
	check("origin колеса не сдвинулся", rear.position.is_equal_approx(Vector3(-1.0, 0.5, 1.5)))
	for i in 60:
		rig.steer_sample(1.0 / 60.0, 0.01, 0.1)   # кривизна 0.1: левый поворот радиусом 10
	rig.apply()
	var nose := front.basis * Vector3.FORWARD
	check("передние повёрнуты влево, задние прямо", nose.x < -0.2 and absf((rear.basis * Vector3.RIGHT).x - 1.0) < 0.001)
	check("угол по базе и радиусу", absf(rig.wheel_angle(rig.wheels[0]) - atan(0.3)) < 0.02 or absf(rig.wheel_angle(rig.wheels[1]) - atan(0.3)) < 0.02)
	rig.steer_sample(0.1, 1.5, 0.1)
	check("перестановка кузова не рулит", absf(rig.steer_angle - 0.1) < 0.01)

	print("== 2. Машина из каталога")
	var e: Entity = EntityFactory.new().create_from_setting(load(CAR_PATH))
	add_child(e)
	await get_tree().physics_frame
	var vis := e.get_comp(C_CarVisual) as C_CarVisual
	var cfg := CarConfig.from_entity(e)
	if cfg.scene == null:
		check("у примитива четыре колеса, два рулевых", vis.wheels.wheels.size() == 4 and vis.wheels.wheels.filter(func(w: CarWheels.Wheel) -> bool: return w.steer).size() == 2)
	else:
		print("  --    у машины своя модель, колёс в ней: %d" % vis.wheels.wheels.size())

	print("== Итого: %s" % ("всё прошло" if _fails == 0 else "провалено проверок: %d" % _fails))
