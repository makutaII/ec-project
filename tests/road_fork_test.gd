extends Node

# XX claude-car CS4b (новый файл)
## Тест базового набора дороги Faller и развилки (ATTN_28, этап CS4b). Запуск: tests/road_fork_test.tscn, F6, смотреть Output.
## Сценарии:
##   1) базовый набор: длины прямых 42.5 и 21.25, дуги 45° радиусов 26.8 и 21.8
##   2) развилка 161940: сборка (C_RoadPath, два маршрута, слой roads, без шейпов рельсов), габарит и смещение ответвления 5.25 ю
##   3) прямой маршрут: машина с входа проезжает на выход прямой
##   4) клик по рычагу переключает на ответвление, машина идёт по нему
##   5) замок: пока на развилке машина, перекладка отказывает
## Красных строк FAIL в Output быть не должно.

const ROAD_DIR := "res://data/roads/objects/"
const CAR_PATH := "res://data/cars/objects/car_red.tres"
const MAX_FRAMES := 2400

var _fails := 0


func piece(s: EntitySetting, xf: Transform3D) -> Entity:
	var e: Entity = EntityFactory.new().create_from_setting(s)
	add_child(e)
	e.global_transform = xf
	return e


func clear() -> void:
	for c in get_children():
		c.free()
	await get_tree().physics_frame


func frames(n: int) -> void:
	for i in n:
		await get_tree().physics_frame


func wait_until(cond: Callable) -> bool:
	for i in MAX_FRAMES:
		if cond.call():
			return true
		await get_tree().physics_frame
	return cond.call()


func check(title: String, ok: bool) -> void:
	if not ok:
		_fails += 1
	print(("  OK    " if ok else "  FAIL  "), title)


## Конец и направление маршрута r куска fork в мире: {p: Vector3, d: Vector3 (по ходу от носка)}
func _route_end(fork: Entity, r: int) -> Dictionary:
	var pc := fork.get_comp(C_Path) as C_Path
	var c: Curve3D = pc.routes[r]
	var L := c.get_baked_length()
	var p0 := pc.path_node.to_global(c.sample_baked(0.0))
	var p1 := pc.path_node.to_global(c.sample_baked(L))
	var back := pc.path_node.to_global(c.sample_baked(maxf(L - 0.5, 0.0)))
	return {"p0": p0, "p1": p1, "d": (p1 - back).normalized(), "d0": (pc.path_node.to_global(c.sample_baked(0.5)) - p0).normalized()}


func _ready() -> void:
	var s20: EntitySetting = load(ROAD_DIR + "road_s20.tres")
	var car_s: EntitySetting = load(CAR_PATH)

	print("== 1. базовый набор Faller")
	var specs := [["road_s42_5", 42.5], ["road_s21_25", 21.25], ["road_c45_r26_8", 26.8 * PI / 4.0], ["road_c45_r21_8", 21.8 * PI / 4.0]]
	for sp in specs:
		var e := piece(load(ROAD_DIR + sp[0] + ".tres"), Transform3D(Basis.IDENTITY, Vector3.ZERO))
		await frames(3)
		var pc := e.get_comp(C_Path) as C_Path
		check("%s: путь дороги длиной %.2f ю" % [sp[0], sp[1]], pc is C_RoadPath and pc.curve != null and absf(pc.curve.get_baked_length() - float(sp[1])) < 0.1)
		e.free()
	await frames(2)

	print("== 2. сборка развилки")
	var fork_r: EntitySetting = load(ROAD_DIR + "road_fork_r.tres")
	var fork_l: EntitySetting = load(ROAD_DIR + "road_fork_l.tres")
	var f := piece(fork_r, Transform3D(Basis.IDENTITY, Vector3.ZERO))
	await frames(5)
	var fp := f.get_comp(C_Path) as C_Path
	var sw := f.get_comp(C_Switch) as C_Switch
	var fv := f.get_comp(C_SwitchVisual) as C_SwitchVisual
	check("развилка: путь C_RoadPath, сеть road, два маршрута", fp is C_RoadPath and C_Path.network_of(f) == &"road" and fp.routes.size() == 2)
	check("у развилки есть C_Switch, C_SwitchVisual и сокеты на концах", sw != null and fv != null and (f.get_comp(C_Socket) as C_Socket).sockets.size() >= 3)
	check("основание развилки на слое roads, не tracks", fv != null and fv.ballast.collision_layer == Global.active_layers([&"roads"])
		and (fv.ballast.collision_layer & Global.active_layers([&"tracks"])) == 0)
	check("шейпов рельсов у развилки нет (один бокс основания в head на кусок коллизии)", fv != null and fv.head.get_child_count() == fv.ballast.get_child_count())
	var e0 := _route_end(f, 0)
	var e1 := _route_end(f, 1)
	check("прямой маршрут 21.25 ю", absf((e0.p1 - e0.p0).length() - 21.25) < 0.1)
	var lateral := (e1.p1 - e1.p0).dot(Vector3(e0.d).cross(Vector3.UP).normalized())
	check("ответвление уходит в сторону на 5.25 ю (габарит 102.5 мм каталога)", absf(absf(lateral) - 5.25) < 0.2)
	check("ответвление выходит под 45° к прямой", absf(rad_to_deg(Vector3(e1.d).angle_to(e0.d)) - 45.0) < 2.0)
	check("ручное управление, стартовый маршрут прямо", sw.control == C_Switch.Drive.MANUAL and fp.active_route == 0)

	print("== 3. прямой маршрут")
	await clear()
	f = piece(fork_r, Transform3D(Basis.IDENTITY, Vector3.ZERO))
	await frames(5)
	fp = f.get_comp(C_Path) as C_Path
	sw = f.get_comp(C_Switch) as C_Switch
	e0 = _route_end(f, 0)
	e1 = _route_end(f, 1)
	var d0: Vector3 = e0.d0
	var before := piece(s20, Transform3D(Basis.looking_at(d0, Vector3.UP), e0.p0 - d0 * 10.0))
	var after_s := piece(s20, Transform3D(Basis.looking_at(e0.d, Vector3.UP), e0.p1 + e0.d * 10.0))
	var after_b := piece(s20, Transform3D(Basis.looking_at(e1.d, Vector3.UP), e1.p1 + e1.d * 10.0))
	await frames(5)
	var car := piece(car_s, Transform3D.IDENTITY)
	await frames(3)
	var v := car.get_comp(C_RoadVehicle) as C_RoadVehicle
	check("машина села на подводящий кусок", v.snap_to(before, 0, 2.0, d0))
	var via_fork := await wait_until(func(): return v.state.has("track") and v.state.track == f)
	check("машина въехала на развилку", via_fork)
	var out_s := await wait_until(func(): return v.state.has("track") and v.state.track == after_s)
	check("при маршруте «прямо» вышла на прямой выход", out_s)
	check("и не ушла на ответвление", v.state.track != after_b)

	print("== 4. рычаг и ответвление")
	await clear()
	f = piece(fork_r, Transform3D(Basis.IDENTITY, Vector3.ZERO))
	await frames(5)
	fp = f.get_comp(C_Path) as C_Path
	sw = f.get_comp(C_Switch) as C_Switch
	fv = f.get_comp(C_SwitchVisual) as C_SwitchVisual
	e0 = _route_end(f, 0)
	e1 = _route_end(f, 1)
	d0 = e0.d0
	before = piece(s20, Transform3D(Basis.looking_at(d0, Vector3.UP), e0.p0 - d0 * 10.0))
	after_s = piece(s20, Transform3D(Basis.looking_at(e0.d, Vector3.UP), e0.p1 + e0.d * 10.0))
	after_b = piece(s20, Transform3D(Basis.looking_at(e1.d, Vector3.UP), e1.p1 + e1.d * 10.0))
	await frames(5)
	var press := {"collider": fv.lever_area, "consumed": false}
	sw.on_lever_pressed(press)
	check("клик по рычагу забран и переложил на ответвление", bool(press.consumed) and fp.active_route == 1)
	# после перекладки маршруты в мире остались те же, но активной стала кривая ответвления
	car = piece(car_s, Transform3D.IDENTITY)
	await frames(3)
	v = car.get_comp(C_RoadVehicle) as C_RoadVehicle
	v.snap_to(before, 0, 2.0, d0)
	var out_b := await wait_until(func(): return v.state.has("track") and v.state.track == after_b)
	check("при маршруте «ответвление» машина вышла на съезд", out_b)
	check("и не на прямой выход", v.state.track != after_s)

	print("== 5. замок")
	await clear()
	f = piece(fork_l, Transform3D(Basis.IDENTITY, Vector3.ZERO))
	await frames(5)
	fp = f.get_comp(C_Path) as C_Path
	sw = f.get_comp(C_Switch) as C_Switch
	car = piece(car_s, Transform3D.IDENTITY)
	await frames(3)
	v = car.get_comp(C_RoadVehicle) as C_RoadVehicle
	e0 = _route_end(f, 0)
	check("машина села прямо на развилку", v.snap_to(f, 0, 3.0, e0.d0))
	check("пока машина на развилке, перекладка отказывает (занято)", not sw.request(1, &"manual") and fp.active_route == 0)
	v.on_car_unsnapped({})
	check("машину сняли: перекладка принимается", sw.request(1, &"manual") and fp.active_route == 1)

	await clear()
	print("== Итого: %s" % ("всё прошло" if _fails == 0 else "провалено проверок: %d" % _fails))
