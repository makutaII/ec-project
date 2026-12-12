extends Node

# XX claude-car P2 (новый файл)
## Тест левостороннего движения (ATTN_28, R3d, P2). Запуск: tests/road_hand_test.tscn, F6, смотреть Output. FAIL быть не должно.
## Сценарии: 1) правостороннее по умолчанию; 2) смена стороны пересобирает полосы и разворачивает машину на двусторонней дороге; 3) односторонняя дорога и её машины не затронуты;
## 4) настройка пишется в Settings; 5) повторная установка того же значения ничего не делает; 6) возврат правостороннего.
## Тест возвращает CSM.left_hand и запись в Settings, как было.

const TWO_PATH := "res://data/roads/objects/road2_s20.tres"
const ONE_PATH := "res://data/roads/objects/road_s20.tres"
const CAR_PATH := "res://data/cars/objects/car_red.tres"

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


func _car(on: Entity, route: int, dist: float, dir: Vector3) -> C_RoadVehicle:
	var ce := piece(CAR_PATH, Vector3(500, 0, 0))
	await get_tree().physics_frame
	await get_tree().physics_frame
	var v := ce.get_comp(C_RoadVehicle) as C_RoadVehicle
	v.snap_to(on, route, dist, dir)
	return v


func _ready() -> void:
	var saved_hand := CSM.left_hand
	var had := Settings.has_value("game", "left_hand")
	var saved_value: Variant = Settings.get_value("game", "left_hand", false)
	CSM.left_hand = false

	print("== 1. Правостороннее по умолчанию")
	var two := piece(TWO_PATH, Vector3.ZERO)
	var one := piece(ONE_PATH, Vector3(0, 0, 60))
	await get_tree().physics_frame
	await get_tree().physics_frame
	var tp := two.get_comp(C_Path) as C_Path
	check("двусторонний кусок: левая полоса назад, правая вперёд", tp.has_lanes() and tp.lane_dir(0) == -1 and tp.lane_dir(1) == 1)
	check("кусок состоит в группе road_lanes", get_tree().get_nodes_in_group(&"road_lanes").size() >= 1)
	var on_two := await _car(two, 1, 5.0, Vector3(0, 0, -1))
	var on_one := await _car(one, 0, 5.0, Vector3(0, 0, -1))
	check("машина на правой полосе едет вперёд", float(on_two.state.dir) > 0.0)
	var one_dir := float(on_one.state.dir)

	print("== 2. Левостороннее")
	CSM.set_left_hand(true, false)
	check("флаг включён", CSM.left_hand)
	check("направления полос поменялись: левая вперёд, правая назад", tp.lane_dir(0) == 1 and tp.lane_dir(1) == -1)
	check("машина на двусторонней развёрнута по новой полосе", float(on_two.state.dir) < 0.0 and int(on_two.state.route) == 1)

	print("== 3. Односторонняя не затронута")
	check("односторонний кусок без полос", not (one.get_comp(C_Path) as C_Path).has_lanes())
	check("машина на односторонней не развёрнута", is_equal_approx(float(on_one.state.dir), one_dir))

	print("== 4. Настройка")
	check("значение записано в Settings", bool(Settings.get_value("game", "left_hand", false)) == true)

	print("== 5. Повтор")
	var before := float(on_two.state.dir)
	CSM.set_left_hand(true, false)
	check("то же значение: ничего не меняется", is_equal_approx(float(on_two.state.dir), before) and tp.lane_dir(1) == -1)

	print("== 6. Назад к правостороннему")
	CSM.set_left_hand(false, false)
	check("направления вернулись, машина развёрнута обратно", tp.lane_dir(0) == -1 and tp.lane_dir(1) == 1 and float(on_two.state.dir) > 0.0)

	# вернуть как было
	CSM.left_hand = saved_hand
	if had:
		Settings.set_value("game", "left_hand", saved_value)
	else:
		Settings.set_value("game", "left_hand", false)
	print("ИТОГ: ", "OK" if _fails == 0 else "ОШИБОК %d" % _fails)
