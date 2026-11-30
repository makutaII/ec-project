extends Node

# XX claude-car CS4d (новый файл)
## Тест остальных кусков базового набора Faller (ATTN_28, этап CS4d). Запуск: tests/road_set_test.tscn, F6, смотреть Output.
## Сценарии:
##   1) автобусная остановка 161930: путь 42.5, полотно 8.3 ю с платформой справа или слева, материал с платформой
##   2) разворотная петля 161945: U-образный путь (прямые 26 + полуокружность R14), два порта на одном торце, радиус только на дуге, машина проходит петлю
##   3) гибкий участок 161931: C_RoadPath, flex-компоненты, слой roads, без шейпов рельсов, свои пределы формы
## Красных строк FAIL в Output быть не должно.

const ROAD_DIR := "res://data/roads/objects/"
const CAR_PATH := "res://data/cars/objects/car_red.tres"
const MAX_FRAMES := 3000

var _fails := 0


func piece(s: EntitySetting, pos: Vector3) -> Entity:
	var e: Entity = EntityFactory.new().create_from_setting(s)
	add_child(e)
	e.global_transform = Transform3D(Basis.IDENTITY, pos)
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


func _ready() -> void:
	var roads := Global.active_layers([&"roads"])

	print("== 1. автобусная остановка")
	for side in ["r", "l"]:
		var e := piece(load(ROAD_DIR + "road_busstop_%s.tres" % side), Vector3.ZERO)
		await frames(5)
		var pc := e.get_comp(C_Path) as C_Path
		var sv := e.get_comp(C_StyleVisual) as C_StyleVisual
		var ab := sv.mesh_node.mesh.get_aabb() if sv != null and sv.mesh_node != null and sv.mesh_node.mesh != null else AABB()
		check("остановка %s: путь дороги длиной 42.5" % side, pc is C_RoadPath and absf(pc.curve.get_baked_length() - 42.5) < 0.1)
		check("остановка %s: полотно 8.3 ю (полоса 5 и платформа 3.3)" % side, absf(ab.size.x - 8.3) < 0.1)
		var platform_out := ab.end.x > 5.7 if side == "r" else ab.position.x < -5.7
		check("остановка %s: платформа с нужной стороны" % side, platform_out)
		var mat := sv.mesh_node.mesh.surface_get_material(0) as ShaderMaterial if sv != null else null
		check("остановка %s: материал с платформой (platform_enabled, доли)" % side, mat != null and bool(mat.get_shader_parameter(&"platform_enabled"))
			and float(mat.get_shader_parameter(&"platform_to")) > float(mat.get_shader_parameter(&"platform_from")))
		check("остановка %s: основание на слое roads, шейпов рельсов нет" % side, sv.ballast.collision_layer == roads and sv.head.get_child_count() == sv.ballast.get_child_count())
		e.free()
		await frames(2)

	print("== 2. разворотная петля")
	var loop_s: EntitySetting = load(ROAD_DIR + "road_loop_r.tres")
	var lp := piece(loop_s, Vector3.ZERO)
	await frames(5)
	var lpc := lp.get_comp(C_Path) as C_Path
	check("петля: путь C_RoadLoopPath", lpc is C_RoadLoopPath)
	var want_len := 2.0 * 26.0 + PI * 14.0
	check("длина пути 2 * 26 + pi * 14 = %.2f" % want_len, absf(lpc.curve.get_baked_length() - want_len) < 0.3)
	var p0 := lpc.curve.sample_baked(0.0)
	var pe := lpc.curve.sample_baked(lpc.curve.get_baked_length())
	check("порты на одном торце: вход и выход на расстоянии 2 * R = 28 ю друг от друга", absf(p0.z - pe.z) < 0.1 and absf(absf(pe.x - p0.x) - 28.0) < 0.1)
	check("габарит петли: длина 40 ю (26 + R14), дуга уходит от торца на 40", absf(absf(lpc.curve.sample_baked(26.0 + PI * 7.0).z - p0.z) - 40.0) < 0.2)
	check("два сокета (вход и выход)", (lp.get_comp(C_Socket) as C_Socket).sockets.size() == 2)
	check("радиус только на дуге: INF на прямой, 14 на дуге", lpc.radius_at(5.0) == INF and absf(lpc.radius_at(30.0) - 14.0) < 0.01)
	await clear()
	lp = piece(loop_s, Vector3.ZERO)
	await frames(5)
	lpc = lp.get_comp(C_Path) as C_Path
	var car := piece(load(CAR_PATH), Vector3(0, 20, 0))
	await frames(3)
	var v := car.get_comp(C_RoadVehicle) as C_RoadVehicle
	var cfg := CarConfig.from_entity(car)
	var dir0 := (lpc.path_node.global_basis * -lpc.curve.sample_baked_with_rotation(2.0).basis.z).normalized()
	check("машина села на петлю", v.snap_to(lp, 0, 2.0, dir0))
	var peak := 0.0
	var seen_halt := false
	for i in MAX_FRAMES:
		if v.state.has("dist") and float(v.state.dist) > 26.0 and float(v.state.dist) < 26.0 + PI * 14.0:
			peak = maxf(peak, v.speed)   # скорость на дуге
		if v.mode == C_RoadVehicle.Mode.HALTED:
			seen_halt = true
			break
		await get_tree().physics_frame
	var limit := minf(cfg.max_speed, sqrt(cfg.lat_accel_max * 14.0))
	check("машина прошла петлю и встала на выходе", seen_halt and v.halt_reason == &"end" and absf(float(v.state.dist) - lpc.curve.get_baked_length()) < 0.3)
	check("на дуге R14 скорость не выше %.1f (пик %.1f)" % [limit, peak], peak <= limit + 0.3 and peak > 1.0)

	print("== 3. гибкий участок")
	await clear()
	var flex_s: EntitySetting = load(ROAD_DIR + "road_flex.tres")
	var fx := piece(flex_s, Vector3.ZERO)
	await frames(5)
	var fp := fx.get_comp(C_Path) as C_Path
	var ff := fx.get_comp(C_FlexVisual) as C_FlexVisual
	check("flex: путь C_RoadPath, сеть road, C_FlexShape и C_FlexVisual", fp is C_RoadPath and C_Path.network_of(fx) == &"road"
		and fx.get_comp(C_FlexShape) != null and ff != null)
	check("flex: основание на слое roads, шейпов рельсов нет", ff.ballast.collision_layer == roads and ff.head.get_child_count() == ff.ballast.get_child_count())
	var fcfg := (fx.get_comp(C_Identity) as C_Identity).object_config as RoadFlexConfig
	var lim := fcfg.flex_limits() if fcfg != null else null
	check("свои пределы формы: радиус от 15, длина 5-100, уклон 6%", lim != null and absf(lim.r_min - 15.0) < 0.01 and absf(lim.l_min - 5.0) < 0.01
		and absf(lim.l_max - 100.0) < 0.01 and absf(lim.max_grade - 0.06) < 0.001)
	check("стартовая прямая 10 ю до растяжения", absf(fp.curve.get_baked_length() - 10.0) < 0.2)

	await clear()
	print("== Итого: %s" % ("всё прошло" if _fails == 0 else "провалено проверок: %d" % _fails))
