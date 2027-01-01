extends Node

# XX claude-car CS6 E2 (новый файл)
## Тест «штанов»: перехода односторонних дорог в двустороннюю (ATTN_28, E2). Запуск: tests/road_trousers_test.tscn, F6, смотреть Output. FAIL быть не должно.
## Сценарии: 1) сети сокетов (в том числе у обычных кусков: двусторонний кусок стыкуется со своей сетью) и меш; 2) полосы; 3) машина с односторонней
## в правую штанину и на двустороннюю; 4) с двусторонней по левой полосе в левую штанину; 5) въезд в левую штанину закрыт; 6) левостороннее.
## Раскладка вдоль -Z: штаны на оси (талия B на z = -15, торцы штанин A на z = +15, штанины на x = ±7.5), односторонние S20 за торцами
## штанин (z = +25), двусторонняя S20 за талией (z = -25). Тест возвращает CSM.left_hand и правила как было.

const ROAD_DIR := "res://data/roads/objects/"
const CAR_PATH := "res://data/cars/objects/car_red.tres"
const MAX_FRAMES := 3000
const SPREAD := 15.0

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


## Пресет с расчётными размерами: значения в .tres игрок меняет под себя, форму куска тест проверяет на своих
func designed() -> EntitySetting:
	var s := (load(ROAD_DIR + "road_trousers_30.tres") as EntitySetting).duplicate_deep(Resource.DEEP_DUPLICATE_INTERNAL) as EntitySetting
	for part in s.components:
		var cfg: Variant = part.get("object_config")
		if cfg != null:
			cfg.set("radius", 30.0)
			cfg.set("leg_spread", 15.0)
	return s


func spawn_setting(s: EntitySetting, at: Variant) -> Entity:
	var e: Entity = EntityFactory.new().create_from_setting(s)
	add_child(e)
	e.global_transform = at if at is Transform3D else Transform3D(Basis.IDENTITY, at)
	return e


func frames(n: int) -> void:
	for i in n:
		await get_tree().physics_frame


func drive(v: C_RoadVehicle, until: Callable) -> bool:
	for i in MAX_FRAMES:
		if until.call():
			return true
		if v.mode == C_RoadVehicle.Mode.HALTED:
			break
		await get_tree().physics_frame
	return until.call()


## Разброс x вершин меша у торца с наибольшим и наименьшим z
func widths(mi: MeshInstance3D) -> Vector2:
	var zmax := -INF
	var zmin := INF
	var verts: Array[Vector3] = []
	for s in mi.mesh.get_surface_count():
		for p: Vector3 in mi.mesh.surface_get_arrays(s)[Mesh.ARRAY_VERTEX]:
			verts.append(p)
			zmax = maxf(zmax, p.z)
			zmin = minf(zmin, p.z)
	var a := [INF, -INF]
	var b := [INF, -INF]
	for p in verts:
		if p.z > zmax - 0.01:
			a = [minf(a[0], p.x), maxf(a[1], p.x)]
		if p.z < zmin + 0.01:
			b = [minf(b[0], p.x), maxf(b[1], p.x)]
	return Vector2(a[1] - a[0], b[1] - b[0])


func _ready() -> void:
	var saved_hand := CSM.left_hand
	var saved_rules := CarRules.from_dict(CSM.rules.to_dict())
	CSM.set_left_hand(false, false)
	CSM.apply_preset(CarPresets.STANDARD)

	var legs := spawn_setting(designed(), Vector3.ZERO)
	var one_r := spawn(ROAD_DIR + "road_s20.tres", Vector3(SPREAD * 0.5, 0, 25))
	var one_l := spawn(ROAD_DIR + "road_s20.tres", Vector3(-SPREAD * 0.5, 0, 25))
	var two := spawn(ROAD_DIR + "road2_s20.tres", Vector3(0, 0, -25))
	await frames(8)

	print("== 1. Сети сокетов и меш")
	var pc := legs.get_comp(C_Path) as C_Path
	var sk := legs.get_comp(C_Socket) as C_Socket
	check("путь C_RoadTrousersPath, сущность в сети road2", pc is C_RoadTrousersPath and C_Path.network_of(legs) == &"road2")
	var nets: Array[String] = []   # StringName сортируются не по алфавиту
	for s in sk.sockets:
		nets.append(String(sk.socket_net(s)))
	nets.sort()
	check("три сокета: две штанины road и талия road2", nets == ["road", "road", "road2"])
	var two_sk := two.get_comp(C_Socket) as C_Socket
	var one_sk := one_r.get_comp(C_Socket) as C_Socket
	var waist: Dictionary = sk.sockets.filter(func(s): return sk.socket_net(s) == &"road2")[0]
	var leg_s: Dictionary = sk.sockets.filter(func(s): return sk.socket_net(s) == &"road")[0]
	check("сеть сокета двустороннего куска совпадает с талией (стыкуются)", C_Socket.area_net(two_sk.sockets[0].socket) == C_Socket.area_net(waist.socket))
	check("сеть сокета односторонней дороги совпадает со штаниной", C_Socket.area_net(one_sk.sockets[0].socket) == C_Socket.area_net(leg_s.socket))
	check("талия не стыкуется с односторонней, штанина с двусторонней", C_Socket.area_net(one_sk.sockets[0].socket) != C_Socket.area_net(waist.socket)
			and C_Socket.area_net(two_sk.sockets[0].socket) != C_Socket.area_net(leg_s.socket))
	check("длина 30 ю", absf(pc.curve.get_baked_length() - 30.0) < 0.05)
	var vis := legs.get_comp(C_StyleVisual) as C_StyleVisual
	var w := widths(vis.mesh_node)
	check("полотно у торцев штанин %.1f ю (ждали 20), у талии %.1f ю (ждали 10)" % [w.x, w.y], absf(w.x - (SPREAD + 5.0)) < 0.3 and absf(w.y - 10.0) < 0.3)

	print("== 2. Полосы")
	check("две полосы: левая назад, правая вперёд", pc.has_lanes() and pc.lanes.size() == 2 and pc.lane_dir(0) == -1 and pc.lane_dir(1) == 1)
	var l0 := pc.lanes[0]
	var l1 := pc.lanes[1]
	check("полосы начинаются на осях штанин (x = ±7.5)", absf(l0.sample_baked(0.0).x + 7.5) < 0.05 and absf(l1.sample_baked(0.0).x - 7.5) < 0.05)
	check("в талии на осях полос двусторонней (x = ±1.5)", absf(l0.sample_baked(l0.get_baked_length()).x + 1.5) < 0.05 and absf(l1.sample_baked(l1.get_baked_length()).x - 1.5) < 0.05)
	check("въезд: в правую штанину можно, в левую нельзя",
			pc.lane_for_entry(pc.path_node.to_global(l1.sample_baked(0.0)), 1.0, 0) == 1
			and pc.lane_for_entry(pc.path_node.to_global(l0.sample_baked(0.0)), 1.0, 1) == -1)

	print("== 3. Машина с односторонней дороги в правую штанину")
	var car := spawn(CAR_PATH, Vector3(0, 20, 80))
	await frames(3)
	var v := car.get_comp(C_RoadVehicle) as C_RoadVehicle
	check("машина села на правую одностороннюю", v.snap_to(one_r, 0, 4.0, Vector3.FORWARD))
	var on_legs := await drive(v, func() -> bool: return v.state.has("track") and v.state.track == legs)
	check("въехала в штаны по правой полосе", on_legs and int(v.state.route) == 1)
	var on_two := await drive(v, func() -> bool: return v.state.has("track") and v.state.track == two)
	check("выехала на двустороннюю, правая полоса (x около +1.5)", on_two and int(v.state.route) == 1 and absf(car.global_position.x - 1.5) < 0.4)
	car.free()
	await frames(2)

	print("== 4. Машина с двусторонней дороги в левую штанину")
	car = spawn(CAR_PATH, Vector3(0, 20, 80))
	await frames(3)
	v = car.get_comp(C_RoadVehicle) as C_RoadVehicle
	check("машина села на левую полосу двусторонней, лицом к штанам", v.snap_to(two, 0, 6.0, Vector3.BACK) and int(v.state.route) == 0)
	on_legs = await drive(v, func() -> bool: return v.state.has("track") and v.state.track == legs)
	check("въехала в штаны по левой полосе", on_legs and int(v.state.route) == 0)
	var on_one := await drive(v, func() -> bool: return v.state.has("track") and v.state.track == one_l)
	check("выехала на левую одностороннюю, ось (x около -7.5)", on_one and absf(car.global_position.x + 7.5) < 0.4)
	car.free()
	await frames(2)

	print("== 5. Въезд в левую штанину закрыт")
	car = spawn(CAR_PATH, Vector3(0, 20, 80))
	await frames(3)
	v = car.get_comp(C_RoadVehicle) as C_RoadVehicle
	v.snap_to(one_l, 0, 4.0, Vector3.FORWARD)
	var entered := false
	for i in MAX_FRAMES:
		if v.state.has("track") and v.state.track == legs:
			entered = true
			break
		if v.mode == C_RoadVehicle.Mode.HALTED:
			break
		await get_tree().physics_frame
	check("машина с левой односторонней не въехала в штаны и встала на краю", not entered and v.mode == C_RoadVehicle.Mode.HALTED)
	car.free()

	print("== 6. Левостороннее")
	CSM.set_left_hand(true, false)
	check("направления полос поменялись", pc.lane_dir(0) == 1 and pc.lane_dir(1) == -1)
	check("въезд теперь в левую штанину", pc.lane_for_entry(pc.path_node.to_global(pc.lanes[0].sample_baked(0.0)), 1.0, 1) == 0
			and pc.lane_for_entry(pc.path_node.to_global(pc.lanes[1].sample_baked(0.0)), 1.0, 0) == -1)

	print("== 7. Блокировка при драге")
	check("одно- и двусторонние дороги одно семейство, рельсы другое", C_Path.network_family(&"road") == C_Path.network_family(&"road2")
			and C_Path.network_family(&"rail") != C_Path.network_family(&"road2"))

	CSM.set_left_hand(saved_hand, false)
	CSM.apply_rules(saved_rules)
	print("== Итого: %s" % ("всё прошло" if _fails == 0 else "провалено проверок: %d" % _fails))
