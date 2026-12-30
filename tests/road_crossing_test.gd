extends Node

## Тест переезда (ATTN_28): геометрия сегмента и проезд. Запуск: tests/road_crossing_test.tscn, F6, смотреть Output.
## Красных строк FAIL быть не должно.

const ROAD_DIR := "res://data/roads/objects/"
const CAR_PATH := "res://data/cars/objects/car_red.tres"
const MAX_FRAMES := 3600
const RAIL_PATH := "res://data/tracks/objects/g239.tres"

var _fails := 0


func piece(s: EntitySetting, pos: Vector3) -> Entity:
	var e: Entity = EntityFactory.new().create_from_setting(s)
	add_child(e)
	e.global_transform = Transform3D(Basis.IDENTITY, pos)
	return e


func frames(n: int) -> void:
	for i in n:
		await get_tree().physics_frame


## Пресет переезда с заводскими числами: значения в .tres игрок меняет под себя, тест от них не зависит
func crossing(preset: String) -> EntitySetting:
	var s := (load(ROAD_DIR + preset + ".tres") as EntitySetting).duplicate_deep(Resource.DEEP_DUPLICATE_INTERNAL) as EntitySetting
	for part in s.components:
		var old: Variant = part.get("object_config")
		if old is RoadCrossingConfig:
			var cfg := RoadCrossingConfig.new()
			cfg.track_count = old.track_count
			cfg.radius = cfg.length()
			part.set("object_config", cfg)
	return s


func piece_turned(s: EntitySetting, pos: Vector3, angle: float) -> Entity:
	var e := piece(s, pos)
	e.global_transform = Transform3D(Basis(Vector3.UP, angle), pos)
	return e


func wait_state(cr: C_RoadCrossing, s: int) -> void:
	for i in MAX_FRAMES:
		if cr.state == s:
			return
		await get_tree().physics_frame


func clear() -> void:
	for c in get_children():
		c.free()
	await get_tree().physics_frame


func check(title: String, ok: bool) -> void:
	if not ok:
		_fails += 1
	print(("  OK    " if ok else "  FAIL  "), title)


func _ready() -> void:
	await frames(2)
	var s_rail: EntitySetting = load(RAIL_PATH)
	print("== 1. геометрия")
	for spec: Array in [["road_crossing_1w_1t", 20.0, 0], ["road_crossing_1w_2t", 26.0, 0], ["road_crossing_2w_1t", 20.0, 2], ["road_crossing_2w_2t", 26.0, 2]]:
		var n: String = spec[0]
		var x := piece(crossing(n), Vector3.ZERO)
		await frames(5)
		var p := x.get_comp(C_Path) as C_RoadCrossingPath
		check("%s: путь переезда" % n, p != null)
		if p == null:
			await clear()
			continue
		var total: float = spec[1]
		var a := p.path_node.to_global(p.curve.sample_baked(0.0))
		var b := p.path_node.to_global(p.curve.sample_baked(p.curve.get_baked_length()))
		check("%s: концы на уровне куска, длина %s" % [n, total], absf(a.y) < 0.01 and absf(b.y) < 0.01 and absf(absf(a.z - b.z) - total) < 0.05)
		var mid := p.path_node.to_global(p.curve.sample_baked(p.curve.get_baked_length() * 0.5))
		var vis := x.get_comp(C_StyleVisual) as C_StyleVisual
		check("%s: настил на 0.83, середина в origin" % n, absf(mid.y + vis.style.head_height() - 0.83) < 0.01 and absf(mid.z) < 0.05)
		check("%s: коробки основания по участкам профиля" % n, vis.ballast.get_child_count() == 11)
		check("%s: боковины есть, накладки без трака нет" % n, p.path_node.has_node("CrossingFill") and not p.path_node.has_node("CrossingOverlay"))
		check("%s: ложа рельефа нет" % n, not p.has_bed() and not x.has_comp(C_TrackSupport))
		if int(spec[2]) == 2:
			check("%s: две полосы, поднимаются вместе с настилом" % n, p.lanes.size() == 2
				and absf(p.lanes[0].sample_baked(p.lanes[0].get_baked_length() * 0.5).y - p.deck_rise) < 0.02)
		await clear()

	print("== 2. проезд")
	var s20: EntitySetting = load(ROAD_DIR + "road_s20.tres")
	var r0 := piece(s20, Vector3(0, 0, 0))
	piece(crossing("road_crossing_1w_1t"), Vector3(0, 0, -20))
	var r2 := piece(s20, Vector3(0, 0, -40))
	await frames(5)
	var car := piece(load(CAR_PATH), Vector3.ZERO)
	await frames(3)
	var v := car.get_comp(C_RoadVehicle) as C_RoadVehicle
	v.snap_to(r0, 0, 1.0, Vector3(0, 0, -1))
	await frames(2)
	var y0 := car.global_position.y
	var top := 0.0
	var done := false
	var last_pitch := 0.0
	var jump := 0.0
	var steep := 0.0
	for i in MAX_FRAMES:
		await get_tree().physics_frame
		top = maxf(top, car.global_position.y - y0)
		var pitch := rad_to_deg(asin(clampf(-car.global_basis.z.y, -1.0, 1.0)))
		jump = maxf(jump, absf(pitch - last_pitch))
		steep = maxf(steep, absf(pitch))
		last_pitch = pitch
		if v.state.has("track") and v.state.track == r2:
			done = true
			break
	check("машина проехала переезд", done)
	check("наклон меняется без скачков (за кадр %.2f°, наибольший %.1f°)" % [jump, steep], jump < 1.5 and steep > 4.0)
	check("на настиле машина выше дороги на 0.53 (получено %.2f)" % top, absf(top - 0.53) < 0.06)

	await clear()
	var sensors := CSM.rules.sensors_required
	var assist := CSM.rules.distance_assist
	CSM.rules.sensors_required = true
	CSM.rules.distance_assist = true

	print("== 3. стопы и ручное управление")
	for dir_z: float in [-1.0, 1.0]:
		r0 = piece(s20, Vector3(0, 0, 0))
		var x := piece(crossing("road_crossing_1w_1t"), Vector3(0, 0, -20))
		r2 = piece(s20, Vector3(0, 0, -40))
		await frames(5)
		var cr := x.get_comp(C_RoadCrossing) as C_RoadCrossing
		check("два встроенных стопа, в списке навесов их нет", cr.stops().size() == 2 and (x.get_comp(C_RoadDevices) as C_RoadDevices).devices.is_empty())
		cr.set_mode(C_RoadCrossing.Mode.CLOSE)
		var from := r0 if dir_z < 0.0 else r2
		var to := r2 if dir_z < 0.0 else r0
		car = piece(load(CAR_PATH), Vector3(0, 0, 0.0 if dir_z < 0.0 else -40.0))   # середина подъезда
		await frames(3)
		v = car.get_comp(C_RoadVehicle) as C_RoadVehicle
		v.snap_to(from, 0, 10.0, Vector3(0, 0, dir_z))
		var held := false
		for i in MAX_FRAMES:
			await get_tree().physics_frame
			if v.mode == C_RoadVehicle.Mode.HALTED:
				held = true
				break
		# Ось пути в z = -20, линия в 4.5 ю от неё со стороны подъезда
		var line := -20.0 - dir_z * 4.5
		var nose := car.global_position.z + dir_z * v.body_length() * 0.5
		check("закрыт: нос у линии (направление %s, нос %.2f, линия %.2f)" % [dir_z, nose, line], held and absf(nose - line) < 0.4)
		await wait_state(cr, C_RoadCrossing.State.CLOSED)
		check("после предупреждения шлагбаум опустился", cr.state == C_RoadCrossing.State.CLOSED and is_equal_approx(cr.progress, 1.0))
		cr.set_mode(C_RoadCrossing.Mode.OPEN)
		var passed := false
		for i in MAX_FRAMES:
			await get_tree().physics_frame
			if v.state.has("track") and v.state.track == to:
				passed = true
				break
		check("открыт: машина проехала", passed and cr.state == C_RoadCrossing.State.OPEN)
		cr.set_mode(C_RoadCrossing.Mode.CLOSE)
		var copy := C_RoadCrossing.new()
		copy.load_data(cr.save_data())
		check("режим сохраняется", copy.mode == C_RoadCrossing.Mode.CLOSE)
		copy.free()
		await clear()

	print("== 3а. оборудование")
	var x3 := piece(crossing("road_crossing_2w_1t"), Vector3(0, 0, -20))
	await frames(5)
	var c3 := x3.get_comp(C_RoadCrossing) as C_RoadCrossing
	check("по умолчанию полушлагбаум и светофор", c3.gear() != null and c3.gear().booms.size() == 2 and c3.gear().lamps_l.size() == 2)
	c3.set_barrier(RoadCrossingGear.Barrier.HALF)
	c3.set_lights(true)
	c3.set_signs(true)
	check("полушлагбаумы: две стрелы, по две лампы на сторону", c3.gear().booms.size() == 2 and c3.gear().lamps_l.size() == 2 and c3.gear().lamps_r.size() == 2)
	var tip := func() -> float:   # высота точки стрелы в 2 ю от оси
		var b: Dictionary = c3.gear().booms[0]
		return ((b.node as Node3D).global_transform * Vector3(float(b.sign) * 2.0, 0.0, 0.0)).y
	var up: float = tip.call()
	check("открыт: стрела поднята, лампы не горят", up > 2.0 and not c3.gear().lamps_l[0].visible and not c3.gear().lamps_r[0].visible)
	c3.set_mode(C_RoadCrossing.Mode.CLOSE)
	await wait_state(c3, C_RoadCrossing.State.CLOSED)
	await frames(2)
	check("закрыт: стрела опущена, горит одна лампа из двух", tip.call() < up - 0.5
		and c3.gear().lamps_l[0].visible != c3.gear().lamps_r[0].visible)
	c3.set_barrier(RoadCrossingGear.Barrier.FULL)
	check("полный: четыре стрелы", c3.gear().booms.size() == 4)
	var saved := C_RoadCrossing.new()
	saved.load_data(c3.save_data())
	check("оборудование сохраняется", saved.barrier == RoadCrossingGear.Barrier.FULL and saved.lights and saved.signs)
	saved.free()
	var model := Node3D.new()
	var arm := Node3D.new()
	arm.name = "boom"
	model.add_child(arm)
	arm.owner = model
	var packed := PackedScene.new()
	packed.pack(model)
	model.free()
	var cfg3 := (x3.get_comp(C_Identity) as C_Identity).object_config as RoadCrossingConfig
	cfg3.barrier_scene = packed
	c3.set_barrier(RoadCrossingGear.Barrier.HALF)
	check("своя модель: стрела это узел boom", c3.gear().booms.size() == 2 and (c3.gear().booms[0].node as Node3D).name == &"boom")
	cfg3.barrier_scene = null
	c3.set_barrier(RoadCrossingGear.Barrier.NONE)
	c3.set_lights(false)
	c3.set_signs(false)
	check("всё выключено: оборудование убрано", c3.gear() == null)
	await clear()

	print("== 3б. провод от датчика")
	var x6 := piece(crossing("road_crossing_1w_1t"), Vector3(0, 0, -20))
	var t6 := piece_turned(s_rail, Vector3(0, 0, -20), PI * 0.5)
	await frames(60)
	var c6 := x6.get_comp(C_RoadCrossing) as C_RoadCrossing
	var sensor := C_OccupancySensor.new()
	t6.add_component(sensor)
	await frames(30)
	check("у датчика есть клемма выхода, у переезда вход и шина", is_instance_valid(sensor.terminal) and c6.signal_input() != null and x6.has_comp(C_BusTerminal))
	check("без провода: «нет провода от датчика»", c6.wire_needed() and c6.state_text().contains("нет провода"))
	C_Wire.create_wire(self, sensor.terminal, c6.signal_input().terminal)
	await frames(30)
	check("провод подключён, участок свободен: открыт", c6.signal_input().is_fed() and c6.state == C_RoadCrossing.State.OPEN)
	sensor.terminal.level = true   # уровень ставит датчик по тележкам; заглушке задаём напрямую
	await wait_state(c6, C_RoadCrossing.State.CLOSED)
	check("сигнал по проводу закрывает", c6.state == C_RoadCrossing.State.CLOSED)
	sensor.terminal.level = false
	await wait_state(c6, C_RoadCrossing.State.OPEN)
	check("сигнал снят: открыт", c6.state == C_RoadCrossing.State.OPEN)
	await clear()

	print("== 4. поезд в «Простом»")
	CSM.rules.sensors_required = false
	var x4 := piece(crossing("road_crossing_1w_1t"), Vector3(0, 0, -20))
	await frames(5)
	var c4 := x4.get_comp(C_RoadCrossing) as C_RoadCrossing
	check("без поезда открыт", c4.state == C_RoadCrossing.State.OPEN)
	piece_turned(s_rail, Vector3(0, 0, -20), PI * 0.5)
	await frames(60)
	var train := Entity.new()   # заглушка: переезду нужна только позиция участника группы тележек
	add_child(train)
	train.global_position = Vector3(30, 0.85, -20)
	train.add_to_group(C_Bogie.GROUP)
	await wait_state(c4, C_RoadCrossing.State.CLOSED)
	check("поезд в зоне: закрылся", c4.state == C_RoadCrossing.State.CLOSED)
	check("«Открыт» при поезде отклонён", not c4.set_mode(C_RoadCrossing.Mode.OPEN) and c4.mode == C_RoadCrossing.Mode.AUTO)
	train.global_position = Vector3(200, 0.85, -20)
	await wait_state(c4, C_RoadCrossing.State.OPEN)
	check("поезд уехал: открылся", c4.state == C_RoadCrossing.State.OPEN and is_equal_approx(c4.progress, 0.0))
	await clear()

	print("== 5. пути под разными углами")
	for spec: Array in [[90.0, false], [50.0, false], [15.0, true]]:
		var x5 := piece(crossing("road_crossing_1w_1t"), Vector3(0, 0, -20))
		piece_turned(s_rail, Vector3(0, 0, -20), deg_to_rad(spec[0]))
		await frames(60)
		var c5 := x5.get_comp(C_RoadCrossing) as C_RoadCrossing
		var p5 := x5.get_comp(C_Path) as C_RoadCrossingPath
		check("угол %s: трак найден, накладка и желобки есть" % spec[0], c5.found_tracks().size() == 1
			and p5.path_node.has_node("CrossingOverlay") and p5.path_node.has_node("CrossingGrooves"))
		check("угол %s: предупреждение о настиле %s" % spec, c5.off_deck == bool(spec[1]))
		var mid := p5.curve.get_baked_length() * 0.5
		check("угол %s: стоп-линии симметричны и не ближе 4.5 ю к середине" % spec[0],
			absf((c5.stops()[0].s + c5.stops()[1].s) * 0.5 - mid) < 0.3 and c5.stops()[0].s <= mid - 4.4)
		c5.set_shoulders(true)
		check("угол %s: обочины построены, по краям куска скруглены" % spec[0], p5.path_node.has_node("CrossingShoulders")
			and p5.shoulder_width_at(0.0) < p5.shoulder_width_at(10.0))
		var broken: int = (p5.path_node.get_node("CrossingShoulders") as MeshInstance3D).mesh.surface_get_array_len(0)
		c5.set_solid_shoulders(true)
		check("угол %s: сплошная обочина без разрывов" % spec[0], (p5.path_node.get_node("CrossingShoulders") as MeshInstance3D).mesh.surface_get_array_len(0) > broken)
		check("угол %s: высота обочины из паспорта" % spec[0], is_equal_approx(p5.shoulder_top_at(10.0), 0.81))
		c5.set_solid_shoulders(false)
		c5.set_shoulders(false)
		check("угол %s: обочины убираются" % spec[0], not p5.path_node.has_node("CrossingShoulders"))
		c5.set_overlay(false)
		check("угол %s: накладка выключается" % spec[0], not p5.path_node.has_node("CrossingOverlay"))
		await clear()
	CSM.rules.sensors_required = sensors
	CSM.rules.distance_assist = assist

	print("ИТОГ: ", "всё OK" if _fails == 0 else "FAIL: %d" % _fails)
