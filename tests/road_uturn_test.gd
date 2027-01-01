extends Node

# XX claude-car CS6 E1 (новый файл)
## Тест U-разворота (ATTN_28, E1). Запуск: tests/road_uturn_test.tscn, F6, смотреть Output. FAIL быть не должно.
## Сценарии: 1) форма кривой и радиусы; 2) один сокет на оси, сеть road2; 3) машина приезжает по правой полосе и уезжает по левой;
## 4) левостороннее движение: направление обратное. Тест возвращает CSM.left_hand как было.

const ROAD_DIR := "res://data/roads/objects/"
const CAR_PATH := "res://data/cars/objects/car_red.tres"
const MAX_FRAMES := 3000

var _fails := 0


func check(title: String, ok: bool) -> void:
	if not ok:
		_fails += 1
	print(("  OK    " if ok else "  FAIL  "), title)


func spawn(path: String, xf: Transform3D) -> Entity:
	var e: Entity = EntityFactory.new().create_from_setting(load(path))
	add_child(e)
	e.global_transform = xf
	return e


## Пресет с расчётными размерами: значения в .tres игрок меняет под себя, форму куска тест проверяет на своих
func designed() -> EntitySetting:
	var s := (load(ROAD_DIR + "road2_uturn.tres") as EntitySetting).duplicate_deep(Resource.DEEP_DUPLICATE_INTERNAL) as EntitySetting
	for part in s.components:
		var cfg: Variant = part.get("object_config")
		if cfg != null:
			cfg.set("radius", 12.0)
			cfg.set("bulb", 18.0)
	return s


func spawn_setting(s: EntitySetting, at: Variant) -> Entity:
	var e: Entity = EntityFactory.new().create_from_setting(s)
	add_child(e)
	e.global_transform = at if at is Transform3D else Transform3D(Basis.IDENTITY, at)
	return e


func frames(n: int) -> void:
	for i in n:
		await get_tree().physics_frame


func _ready() -> void:
	var saved_hand := CSM.left_hand
	CSM.set_left_hand(false, false)

	print("== 1. Форма")
	var c := C_RoadUturnPath.build_curve(12.0, 18.0)
	var L := c.get_baked_length()
	check("начало у правой полосы, конец у левой", c.sample_baked(0.0).distance_to(Vector3(1.5, 0, 0)) < 0.01
			and c.sample_baked(L).distance_to(Vector3(-1.5, 0, 0)) < 0.05)
	check("вершина на вылет плюс радиус", c.sample_baked(L * 0.5).distance_to(Vector3(0, 0, -30)) < 0.2)

	print("== 2. Кусок")
	var road := spawn(ROAD_DIR + "road2_s20.tres", Transform3D.IDENTITY)
	# стык прямой в z = -10, начало кривой разворота в локальной точке (0, 0, 30) от origin
	var turn := spawn_setting(designed(), Transform3D(Basis.IDENTITY, Vector3(0, 0, -40)))
	await frames(8)
	var pc := turn.get_comp(C_Path) as C_Path
	check("путь C_RoadUturnPath, сеть road2", pc is C_RoadUturnPath and C_Path.network_of(turn) == &"road2")
	check("стык встал на конец прямой", pc.path_node.to_global(Vector3.ZERO).distance_to(Vector3(0, 0, -10)) < 0.05)
	check("один сокет", (turn.get_comp(C_Socket) as C_Socket).sockets.size() == 1)
	check("радиус на дуге 12", absf(pc.radius_at(pc.curve.get_baked_length() * 0.5) - 12.0) < 0.01)

	print("== 3. Машина")
	var car := spawn(CAR_PATH, Transform3D(Basis.IDENTITY, Vector3(0, 20, 0)))
	await frames(3)
	var v := car.get_comp(C_RoadVehicle) as C_RoadVehicle
	check("машина на правой полосе", v.snap_to(road, 1, 4.0, Vector3.FORWARD))
	var was_on_turn := false
	var back := false
	for i in MAX_FRAMES:
		if v.state.has("track") and v.state.track == turn:
			was_on_turn = true
		elif was_on_turn and v.state.has("track") and v.state.track == road:
			back = true
		if v.mode == C_RoadVehicle.Mode.HALTED:
			break
		await get_tree().physics_frame
	check("проехала разворот и вернулась на прямую", was_on_turn and back)
	check("вернулась по левой полосе и встала на краю", back and int(v.state.route) == 0 and absf(car.global_position.x + 1.5) < 0.2
			and v.halt_reason == &"end")

	print("== 4. Левостороннее")
	check("правостороннее: вперёд по кривой", pc.lane_dir(0) == 1)
	CSM.set_left_hand(true, false)
	check("левостороннее: назад по кривой", pc.lane_dir(0) == -1)
	check("посадка на вершину даёт направление назад", v.snap_to(turn, 0, pc.curve.get_baked_length() * 0.5, Vector3.FORWARD)
			and float(v.state.dir) < 0.0)

	CSM.set_left_hand(saved_hand, false)
	print("== Итого: %s" % ("всё прошло" if _fails == 0 else "провалено проверок: %d" % _fails))
