extends Node

# XX claude-car CS6 F1 (новый файл)
## Тест столкновения машины с вагоном (ATTN_28, F1, бывший P5). Запуск: tests/car_train_test.tscn, F6, смотреть Output. FAIL быть не должно.
## Решения автора: поезд не реагирует и сам сбивает машину: она слетает с провода, скользит по ходу вагона, поезд выталкивает её перед собой, дальше машина живёт
## по схеме без провода (D7). Опция `crashes` (в «Простом» выключена). Вагон тут неподвижное тело без рельсов: двигаем его сами, скорость CSM берёт по смещению.
## Сценарии: 1) едущий вагон сбивает стоящую на дороге машину; 2) едущая машина разбивается о стоящий вагон; 3) вагон мимо; 4) «Простой»: без аварий.

const ROAD_PATH := "res://data/roads/objects/road_s42_5.tres"
const CAR_PATH := "res://data/cars/objects/car_red.tres"
const WAGON_PATH := "res://data/trains/objects/wagon_01.tres"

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


## Вагон: тело замораживаем (без рельсов упадёт), слой «trains» ставим явно (созданный в тесте вагон может ещё лежать на слое выбора), курс вдоль оси X
func prepare_wagon(wagon: Entity) -> RigidBody3D:
	var rb := wagon.get_comp(C_TrainVisual).rb as RigidBody3D
	rb.freeze = true
	rb.freeze_mode = RigidBody3D.FREEZE_MODE_KINEMATIC
	rb.collision_layer = Global.active_layers([&"trains"])
	return rb


func put_wagon(wagon: Entity, rb: RigidBody3D, pos: Vector3) -> void:
	var xf := Transform3D(Basis(Vector3.UP, PI * 0.5), pos)
	wagon.global_transform = xf
	rb.global_transform = xf


## Стол под всем (слой ground): машина, сбитая с дороги, скользит по нему, а не падает в пустоту
func table() -> void:
	var b := StaticBody3D.new()
	b.collision_layer = Global.active_layers([&"ground"])
	b.collision_mask = 0
	var cs := CollisionShape3D.new()
	var sh := BoxShape3D.new()
	sh.size = Vector3(400.0, 1.0, 400.0)
	cs.shape = sh
	b.add_child(cs)
	add_child(b)
	b.global_position = Vector3(0.0, -0.5, 0.0)


func _ready() -> void:
	var saved := CarRules.from_dict(CSM.rules.to_dict())
	CSM.apply_preset(CarPresets.REALISTIC)
	CSM.set_option(&"end_of_road", int(CarRules.EndOfRoad.HALT))
	table()
	var road := spawn(ROAD_PATH, Vector3.ZERO)
	var wagon := spawn(WAGON_PATH, Vector3(0, -50, 0))
	var ce := spawn(CAR_PATH, Vector3(0, 20, 60))
	await frames(3)
	var v := ce.get_comp(C_RoadVehicle) as C_RoadVehicle
	var rb := prepare_wagon(wagon)
	var rect := CSM.wagon_rect(rb)
	check("у вагона есть прямоугольник по коробке (полудлина %.1f, полуширина %.1f)" % [float(rect.get("l", 0.0)), float(rect.get("w", 0.0))], not rect.is_empty())
	var half_len := float(rect.get("l", 12.0))
	var seen := []
	CSM.crashed_by_train.connect(func(victim: C_RoadVehicle, tn: String, rel: float) -> void: seen.append([victim, tn, rel]))

	print("== 1. Едущий вагон сбивает машину на дороге")
	v.snap_to(road, 0, 20.0, Vector3.FORWARD)   # x = 0, z около 1
	v.motor_cut = &"stop"
	v.magnet_hold_t = 1000.0   # стоит на месте: мотор отключён, вагон идёт на неё
	var cy := v.entity.global_position.y
	var cz := v.entity.global_position.z
	var x := half_len + 12.0
	var n0 := CSM.crash_log.size()
	var max_y := -INF
	for i in 240:
		x -= 8.0 / 60.0
		put_wagon(wagon, rb, Vector3(x, cy, cz))
		await get_tree().physics_frame
		max_y = maxf(max_y, v.entity.global_position.y)
	var px := v.entity.global_position.x
	check("авария «train» записана один раз", v.train_hit and v.crash.get("reason") == &"train" and seen.size() == 1 and CSM.crash_log.size() == n0 + 1)
	check("текст аварии для игрока", v.crash_text().contains("поездом"))
	check("машину сбило: слетела с провода (режим %d)" % int(v.mode), not v.state.has("track") and (v.mode == C_RoadVehicle.Mode.FREE or v.mode == C_RoadVehicle.Mode.OFF_ROAD))
	check("и её сдвинуло по ходу вагона к -X (x = %.1f); мотор без провода тянет её вперёд, поэтому по Z она уходит тоже" % px, px < -4.0)
	check("не взлетела и не села на вагон (макс. y %.2f при дороге %.2f)" % [max_y, cy], max_y < cy + 0.3)
	check("поезд выталкивает машину перед собой: она не позади вагона (передок вагона x = %.1f)" % (x - half_len), px < x - half_len + 0.5)

	print("== 2. Едущая машина разбивается о стоящий вагон")
	v.snap_to(road, 0, 3.0, Vector3.FORWARD)
	v.entity.global_position.y = cy
	put_wagon(wagon, rb, Vector3(0, cy, 0))   # поперёк дороги в середине, не движется
	await get_tree().physics_frame
	var n1 := seen.size()
	for i in 360:
		await get_tree().physics_frame
		if v.mode == C_RoadVehicle.Mode.CRASHED:
			break
	check("разбилась на месте, авария «train»", v.mode == C_RoadVehicle.Mode.CRASHED and v.crash.get("reason") == &"train" and seen.size() == n1 + 1)

	print("== 3. Вагон мимо")
	v.snap_to(road, 0, 3.0, Vector3.FORWARD)
	v.motor_cut = &"stop"
	v.magnet_hold_t = 1000.0
	var n2 := seen.size()
	x = half_len + 12.0
	for i in 200:
		x -= 8.0 / 60.0
		put_wagon(wagon, rb, Vector3(x, cy, 30.0))   # идёт вдоль, но за 30 ю от дороги
		await get_tree().physics_frame
	check("не касается: аварии нет, машина на проводе", seen.size() == n2 and v.state.has("track") and not v.train_hit)

	print("== 4. «Простой»")
	CSM.apply_preset(CarPresets.SIMPLE)
	v.snap_to(road, 0, 20.0, Vector3.FORWARD)
	v.motor_cut = &"stop"
	v.magnet_hold_t = 1000.0
	x = half_len + 12.0
	for i in 240:
		x -= 8.0 / 60.0
		put_wagon(wagon, rb, Vector3(x, cy, v.entity.global_position.z))
		await get_tree().physics_frame
	check("«Простой»: машины и поезд не взаимодействуют", seen.size() == n2 and v.state.has("track"))

	CSM.apply_rules(saved)
	print("== Итого: %s" % ("всё прошло" if _fails == 0 else "провалено проверок: %d" % _fails))
