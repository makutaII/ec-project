extends Node

# XX claude-car CS6 F1 (новый файл)
## Тест столкновения машины с вагоном (ATTN_28, F1, бывший P5). Запуск: tests/car_train_test.tscn, F6, смотреть Output. FAIL быть не должно.
## Решения автора: поезд не реагирует, машина получает аварию везде, где её ударили (опция `crashes`, в «Простом» выключена).
## Сценарии: 1) вагон поперёк дороги в зоне машины: авария `train`, тост, журнал, поезд не затронут; 2) вагон рядом, не перекрывает: аварии нет;
## 3) «Простой»: аварии нет; 4) уже разбитая машина вторую аварию не получает. Вагон тут неподвижное тело (рельсов нет), коробка вагона из паспорта.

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


## Вагон замораживаем и ставим тело в точку (вагон без рельсов иначе упадёт)
func place_wagon(wagon: Entity, pos: Vector3) -> RigidBody3D:
	var rb := wagon.get_comp(C_TrainVisual).rb as RigidBody3D
	rb.freeze = true
	rb.freeze_mode = RigidBody3D.FREEZE_MODE_KINEMATIC
	rb.global_transform = Transform3D(Basis(Vector3.UP, PI * 0.5), pos)   # поперёк дороги
	return rb


func _ready() -> void:
	var saved := CarRules.from_dict(CSM.rules.to_dict())
	CSM.apply_preset(CarPresets.REALISTIC)
	CSM.set_option(&"end_of_road", int(CarRules.EndOfRoad.HALT))
	var road := spawn(ROAD_PATH, Vector3.ZERO)
	var wagon := spawn(WAGON_PATH, Vector3(0, -50, 0))
	var ce := spawn(CAR_PATH, Vector3(0, 20, 60))
	await frames(3)
	var v := ce.get_comp(C_RoadVehicle) as C_RoadVehicle
	var seen := []
	CSM.crashed_by_train.connect(func(victim: C_RoadVehicle, tn: String, rel: float) -> void: seen.append([victim, tn, rel]))

	print("== 1. Вагон на пути машины")
	v.snap_to(road, 0, 10.0, Vector3.FORWARD)
	v.mode = C_RoadVehicle.Mode.HALTED   # стоит под вагоном, чтобы проверка шла в одной точке
	v.speed = 0.0
	var rb := place_wagon(wagon, v.entity.global_position + Vector3(0, 1.0, 0))
	var n0 := CSM.crash_log.size()
	await frames(40)
	check("машина получила аварию «train»", v.mode == C_RoadVehicle.Mode.CRASHED and v.crash.get("reason") == &"train")
	check("событие и запись в журнал", seen.size() == 1 and CSM.crash_log.size() == n0 + 1 and CSM.crash_log[CSM.crash_log.size() - 1].reason == &"train")
	check("текст аварии для игрока", v.crash_text().contains("поездом"))
	check("поезд не затронут: вагон на месте", rb.freeze and rb.global_position.distance_to(v.entity.global_position + Vector3(0, 1.0, 0)) < 0.5)
	await frames(60)
	check("повторной аварии у разбитой нет", seen.size() == 1)

	print("== 2. Вагон рядом, не перекрывает")
	v.snap_to(road, 0, 10.0, Vector3.FORWARD)
	v.mode = C_RoadVehicle.Mode.HALTED
	v.speed = 0.0
	rb.global_position = v.entity.global_position + Vector3(0, 1.0, 12.0)   # 12 ю позади, кузовы не касаются
	await frames(40)
	check("не касаются: аварии нет", v.mode == C_RoadVehicle.Mode.HALTED and seen.size() == 1)

	print("== 3. «Простой»: машины не бьются")
	CSM.apply_preset(CarPresets.SIMPLE)
	rb.global_position = v.entity.global_position + Vector3(0, 1.0, 0)
	await frames(40)
	check("в «Простом» аварии с вагоном нет", v.mode == C_RoadVehicle.Mode.HALTED and seen.size() == 1)

	CSM.apply_rules(saved)
	print("== Итого: %s" % ("всё прошло" if _fails == 0 else "провалено проверок: %d" % _fails))
