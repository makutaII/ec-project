extends Node

# XX claude-car CS6 E2 (новый файл)
## Тест перехода односторонней дороги в двустороннюю (ATTN_28, E2). Запуск: tests/road_transition_test.tscn, F6, смотреть Output. FAIL быть не должно.
## Сценарии: 1) сеть, сокеты и меш; 2) полосы и их направления; 3) машина с односторонней дороги едет в правую полосу двусторонней;
## 4) машина с двусторонней выезжает по левой на одностороннюю; 5) левостороннее движение.
## Раскладка вдоль -Z: односторонняя S20 (z = +20), переход (z = 0, начало A на z = +10), двусторонняя S20 (z = -20). Тест возвращает CSM.left_hand как было.

const ROAD_DIR := "res://data/roads/objects/"
const CAR_PATH := "res://data/cars/objects/car_red.tres"
const MAX_FRAMES := 3000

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


func drive(v: C_RoadVehicle, until: Callable) -> bool:
	for i in MAX_FRAMES:
		if until.call():
			return true
		if v.mode == C_RoadVehicle.Mode.HALTED:
			break
		await get_tree().physics_frame
	return until.call()


## Ширина меша (разброс x вершин) у торца с наибольшим и наименьшим z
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
		if p.z > zmax - 1.01:
			a = [minf(a[0], p.x), maxf(a[1], p.x)]
		if p.z < zmin + 1.01:
			b = [minf(b[0], p.x), maxf(b[1], p.x)]
	return Vector2(a[1] - a[0], b[1] - b[0])


func _ready() -> void:
	var saved_hand := CSM.left_hand
	CSM.set_left_hand(false, false)

	var one := spawn(ROAD_DIR + "road_s20.tres", Vector3(0, 0, 20))
	var trans := spawn(ROAD_DIR + "road_trans_20.tres", Vector3.ZERO)
	var two := spawn(ROAD_DIR + "road2_s20.tres", Vector3(0, 0, -20))
	await frames(8)

	print("== 1. Сеть, сокеты, меш")
	var pc := trans.get_comp(C_Path) as C_Path
	var sk := trans.get_comp(C_Socket) as C_Socket
	check("путь C_RoadTransitionPath, сущность в сети road2", pc is C_RoadTransitionPath and C_Path.network_of(trans) == &"road2")
	check("два сокета: начало road, конец road2", sk.sockets.size() == 2 and sk.socket_net(sk.sockets[0]) == &"road" and sk.socket_net(sk.sockets[1]) == &"road2")
	check("метки сети на областях сокетов", C_Socket.area_net(sk.sockets[0].socket) == &"road" and C_Socket.area_net(sk.sockets[1].socket) == &"road2")
	check("длина 20 ю", absf(pc.curve.get_baked_length() - 20.0) < 0.05)
	var vis := trans.get_comp(C_StyleVisual) as C_StyleVisual
	var w := widths(vis.mesh_node)
	check("полотно у начала 5 ю, у конца 10 ю (получилось %.1f и %.1f)" % [w.x, w.y], absf(w.x - 5.0) < 0.3 and absf(w.y - 10.0) < 0.3)

	print("== 2. Полосы")
	check("две полосы, направления: левая назад, правая вперёд", pc.has_lanes() and pc.lanes.size() == 2 and pc.lane_dir(0) == -1 and pc.lane_dir(1) == 1)
	var n0 := pc.lanes[0].sample_baked(0.0).distance_to(pc.lanes[1].sample_baked(0.0))
	check("обе полосы начинаются в одной точке начала", n0 < 0.01)
	var e0 := pc.lanes[0].sample_baked(pc.lanes[0].get_baked_length())
	var e1 := pc.lanes[1].sample_baked(pc.lanes[1].get_baked_length())
	check("в конце полосы на смещениях -1.5 и +1.5", absf(e0.x + 1.5) < 0.05 and absf(e1.x - 1.5) < 0.05)
	check("полоса въезда: с начала только правая, с конца только левая",
			pc.lane_for_entry(pc.path_node.to_global(pc.lanes[1].sample_baked(0.0)), 1.0, 0) == 1
			and pc.lane_for_entry(pc.path_node.to_global(e0), 1.0, 1) == 0)

	print("== 3. Машина с односторонней дороги")
	var car := spawn(CAR_PATH, Vector3(0, 20, 50))
	await frames(3)
	var v := car.get_comp(C_RoadVehicle) as C_RoadVehicle
	check("машина села на одностороннюю", v.snap_to(one, 0, 4.0, Vector3.FORWARD))
	var on_trans := await drive(v, func() -> bool: return v.state.has("track") and v.state.track == trans)
	check("въехала на переход", on_trans)
	check("на переход заехала на правую полосу", on_trans and int(v.state.route) == 1)
	var on_two := await drive(v, func() -> bool: return v.state.has("track") and v.state.track == two)
	check("выехала на двустороннюю, правая полоса (x около +1.5)", on_two and int(v.state.route) == 1 and absf(car.global_position.x - 1.5) < 0.4)
	car.free()
	await frames(2)

	print("== 4. Машина с двусторонней дороги")
	car = spawn(CAR_PATH, Vector3(0, 20, 50))
	await frames(3)
	v = car.get_comp(C_RoadVehicle) as C_RoadVehicle
	check("машина села на левую полосу двусторонней, лицом к переходу", v.snap_to(two, 0, 6.0, Vector3.BACK) and int(v.state.route) == 0)
	on_trans = await drive(v, func() -> bool: return v.state.has("track") and v.state.track == trans)
	check("въехала на переход по левой полосе", on_trans and int(v.state.route) == 0)
	var on_one := await drive(v, func() -> bool: return v.state.has("track") and v.state.track == one)
	check("выехала на одностороннюю, ось (x около 0)", on_one and absf(car.global_position.x) < 0.4)
	car.free()
	await frames(2)

	print("== 5. Левостороннее")
	CSM.set_left_hand(true, false)
	check("направления полос поменялись", pc.lane_dir(0) == 1 and pc.lane_dir(1) == -1)
	check("с начала теперь въезжает левая полоса", pc.lane_for_entry(pc.path_node.to_global(pc.lanes[0].sample_baked(0.0)), 1.0, 1) == 0)

	CSM.set_left_hand(saved_hand, false)
	print("== Итого: %s" % ("всё прошло" if _fails == 0 else "провалено проверок: %d" % _fails))
