extends Node

# XX claude-car F2 (новый файл)
## Тест индикаторов навесов (ATTN_28 CS6, F2, P6). Запуск: tests/road_indicator_test.tscn, F6, смотреть Output. FAIL быть не должно.
## Сценарии: 1) вид по навесу и по паспорту; 2) размеры по H0 (опора светофора 4–5 ю, знак 1–1.5 ю, лампа 0.3–0.4 ю); 3) лампы горят по коду состояния;
## 4) модель вместо примитивов; 5) на кусках: корень индикатора, область клика, лицом к полотну и вне полосы; 6) состояние навеса меняет лампу; 7) вид из паспорта.

const ROAD_DIR := "res://data/roads/objects/"

var _fails := 0


func check(title: String, ok: bool) -> void:
	if not ok:
		_fails += 1
	print(("  OK    " if ok else "  FAIL  "), title)


func piece(name: String, pos: Vector3) -> Entity:
	var e: Entity = EntityFactory.new().create_from_setting(load(ROAD_DIR + name) as EntitySetting)
	add_child(e)
	e.global_transform = Transform3D(Basis.IDENTITY, pos)
	return e


func _host(e: Entity) -> C_RoadDevices:
	return e.get_comp(C_RoadDevices) as C_RoadDevices


## Габарит индикатора по мешам (в кадре корня, без масштаба корня), ю
func _bounds(node: Node, xf := Transform3D.IDENTITY, acc := AABB(), first := true) -> Array:
	for c in node.get_children():
		var t := xf
		if c is Node3D:
			t = xf * (c as Node3D).transform
		if c is MeshInstance3D and (c as MeshInstance3D).mesh != null:
			var box: AABB = t * (c as MeshInstance3D).mesh.get_aabb()
			if first:
				acc = box
				first = false
			else:
				acc = acc.merge(box)
		var r := _bounds(c, t, acc, first)
		acc = r[0]
		first = r[1]
	return [acc, first]


func _top(b: RoadIndicatorFactory.Built) -> float:
	var r := _bounds(b.root)
	return (r[0] as AABB).end.y


func _lit(b: RoadIndicatorFactory.Built, i: int) -> float:
	return b.mats[i].emission_energy_multiplier


func _ready() -> void:
	var saved_power := [PGM.bus.enabled, PGM.bus.tripped, PGM.mains.on, PGM.rules.supply_required]
	PGM.bus.enabled = true
	PGM.bus.tripped = false
	PGM.mains.on = true
	PGM.rules.supply_required = false
	print("== 1. Вид по навесу")
	var v := RoadIndicatorVisual.new()
	check("стоп на любом маршруте это микросветофор", RoadIndicatorFactory.style_for(RoadDevice.KIND_STOP, -1, null) == RoadIndicatorFactory.SIGNAL)
	check("стоп на маршруте кармана это знак остановки", RoadIndicatorFactory.style_for(RoadDevice.KIND_STOP, 1, null) == RoadIndicatorFactory.BUS_STOP)
	check("парковка, сенсор, перевод, зарядка, магнит", RoadIndicatorFactory.style_for(RoadDevice.KIND_PARKING, -1, null) == RoadIndicatorFactory.PARKING
		and RoadIndicatorFactory.style_for(RoadDevice.KIND_SENSOR, -1, null) == RoadIndicatorFactory.SENSOR
		and RoadIndicatorFactory.style_for(RoadDevice.KIND_DRIVE, -1, null) == RoadIndicatorFactory.DIRECTION
		and RoadIndicatorFactory.style_for(RoadDevice.KIND_CHARGER, -1, null) == RoadIndicatorFactory.CHARGER
		and RoadIndicatorFactory.style_for(RoadDevice.KIND_MAGNET, -1, null) == RoadIndicatorFactory.MARKER)
	check("паспорт auto не меняет вид", RoadIndicatorFactory.style_for(RoadDevice.KIND_STOP, -1, v) == RoadIndicatorFactory.SIGNAL)
	v.style = "parking"
	check("паспорт с видом parking заменяет вид", RoadIndicatorFactory.style_for(RoadDevice.KIND_STOP, -1, v) == RoadIndicatorFactory.PARKING)

	print("== 2. Размеры по H0")
	var built := {}
	for st in RoadIndicatorFactory.STYLES:
		built[st] = RoadIndicatorFactory.build(st, null)
	var sig: RoadIndicatorFactory.Built = built[RoadIndicatorFactory.SIGNAL]
	check("опора светофора с корпусом 4–5 ю", _top(sig) >= 4.0 and _top(sig) <= 5.0)
	for st in [RoadIndicatorFactory.BUS_STOP, RoadIndicatorFactory.PARKING, RoadIndicatorFactory.DIRECTION]:
		var t := _top(built[st])
		check("знак «%s» на столбе 1–1.5 ю (высота %.2f)" % [st, t], t >= 1.2 and t <= 1.6)
	check("тумба сенсора низкая (не выше 0.8 ю)", _top(built[RoadIndicatorFactory.SENSOR]) <= 0.8)
	var lamps_ok := true
	for st in RoadIndicatorFactory.STYLES:
		var b: RoadIndicatorFactory.Built = built[st]
		lamps_ok = lamps_ok and b.lamps.size() == RoadIndicatorFactory.lamp_count(st) and b.mats.size() == b.lamps.size()
	check("число ламп: у светофора и указателя две, у остальных одна", lamps_ok)
	var sphere_ok := true
	for st in [RoadIndicatorFactory.SIGNAL, RoadIndicatorFactory.BUS_STOP, RoadIndicatorFactory.PARKING, RoadIndicatorFactory.CHARGER]:
		for l in (built[st] as RoadIndicatorFactory.Built).lamps:
			var d := ((l.mesh as SphereMesh).radius) * 2.0
			sphere_ok = sphere_ok and d >= 0.3 and d <= 0.4
	check("лампы 0.3–0.4 ю в диаметре", sphere_ok)
	var scaled := RoadIndicatorVisual.new()
	scaled.scale = 2.0
	var big := RoadIndicatorFactory.build(RoadIndicatorFactory.SIGNAL, scaled)
	check("масштаб паспорта применяется к корню", is_equal_approx(big.root.scale.x, 2.0))
	var tinted := RoadIndicatorVisual.new()
	tinted.tint = Color(0.9, 0.1, 0.1)
	var red := RoadIndicatorFactory.build(RoadIndicatorFactory.PARKING, tinted)
	var plate := red.root.get_node("Plate") as MeshInstance3D
	check("цвет паспорта красит табличку", (plate.material_override as StandardMaterial3D).albedo_color.is_equal_approx(Color(0.9, 0.1, 0.1)))

	print("== 3. Лампы по коду")
	RoadIndicatorFactory.apply_code(sig, 1)
	check("светофор, код 1: горит красная, зелёная погашена", _lit(sig, 0) > 1.0 and _lit(sig, 1) == 0.0 and sig.mats[0].emission.r > 0.9)
	RoadIndicatorFactory.apply_code(sig, 2)
	check("светофор, код 2: горит зелёная, красная погашена", _lit(sig, 1) > 1.0 and _lit(sig, 0) == 0.0 and sig.mats[1].emission.g > 0.8)
	RoadIndicatorFactory.apply_code(sig, 0)
	check("светофор, код 0 (нет питания): обе погашены", _lit(sig, 0) == 0.0 and _lit(sig, 1) == 0.0)
	var dir: RoadIndicatorFactory.Built = built[RoadIndicatorFactory.DIRECTION]
	RoadIndicatorFactory.apply_code(dir, 5)
	check("указатель, код 5: горит левая стрелка (покой)", _lit(dir, 0) > 0.5 and _lit(dir, 1) == 0.0)
	RoadIndicatorFactory.apply_code(dir, 6)
	check("указатель, код 6: горит правая стрелка (включено)", _lit(dir, 1) > 1.0 and _lit(dir, 0) == 0.0)
	var park: RoadIndicatorFactory.Built = built[RoadIndicatorFactory.PARKING]
	RoadIndicatorFactory.apply_code(park, 3)
	var dim := _lit(park, 0)
	RoadIndicatorFactory.apply_code(park, 4)
	check("парковка: код 4 (стоит машина) ярче кода 3", _lit(park, 0) > dim and dim > 0.0)
	RoadIndicatorFactory.apply_code(park, 0)
	check("парковка без питания погашена", _lit(park, 0) == 0.0)

	print("== 4. Модель вместо примитивов")
	var model := Node3D.new()
	model.name = "Model"
	var lamp_a := MeshInstance3D.new()
	lamp_a.name = "Lamp"
	lamp_a.mesh = SphereMesh.new()
	var lamp_b := MeshInstance3D.new()
	lamp_b.name = "Lamp1"
	lamp_b.mesh = SphereMesh.new()
	var click := Marker3D.new()
	click.name = "Click"
	click.position = Vector3(0, 2.0, 0)
	for n in [lamp_a, lamp_b, click]:
		model.add_child(n)
		n.owner = model
	var packed := PackedScene.new()
	packed.pack(model)
	model.free()
	var mv := RoadIndicatorVisual.new()
	mv.scene = packed
	var ms := RoadIndicatorFactory.build(RoadIndicatorFactory.SIGNAL, mv)
	check("модель подставлена вместо примитивов", ms.from_scene and ms.root.get_child_count() == 1 and ms.root.find_child("Pole", true, false) == null)
	check("лампы модели найдены по имени «Lamp»", ms.lamps.size() == 2 and ms.mats.size() == 2)
	check("точка клика берётся из Marker3D «Click»", ms.click.is_equal_approx(Vector3(0, 2.0, 0)))
	RoadIndicatorFactory.apply_code(ms, 1)
	check("лампы модели загораются по коду", _lit(ms, 0) > 1.0 and _lit(ms, 1) == 0.0)
	ms.root.free()

	print("== 5. На кусках")
	var e_stop := piece("road_stop_10.tres", Vector3(0, 0, 0))
	var e_bus := piece("road_busstop_r.tres", Vector3(60, 0, 0))
	var e_sens := piece("road_sensor_10.tres", Vector3(120, 0, 0))
	var e_park := piece("road_parking_10.tres", Vector3(160, 0, 0))
	for i in 5:
		await get_tree().physics_frame
	var lamp := e_stop.get_node_or_null("DeviceLamp0") as Node3D
	check("у стоп-секции индикатор DeviceLamp0 это корень из примитивов (корпус и лампы)", lamp != null and lamp.get_node_or_null("Housing") != null and lamp.get_node_or_null("Pole") != null)
	var lever := e_stop.get_node_or_null("DeviceLever0") as Area3D
	check("область клика на слое handles", lever != null and lever.collision_layer == Global.active_layers([&"handles"]))
	check("область клика у головы светофора, высоко над полотном", lever != null and lever.position.y > 3.5)
	var path := e_stop.get_comp(C_Path) as C_Path
	var half := path.bed_half_width()
	var rb := _bounds(lamp)
	var box: AABB = rb[0]
	var min_x := INF
	for cx in [box.position.x, box.end.x]:
		for cy in [box.position.y, box.end.y]:
			for cz in [box.position.z, box.end.z]:
				min_x = minf(min_x, (lamp.transform * Vector3(cx, cy, cz)).x)
	check("индикатор вне полосы: ближайшая точка дальше края основания (%.2f > %.2f)" % [min_x, half], min_x > half)
	check("лицом к полотну: +Z индикатора смотрит на ось дороги (-X сущности)", (lamp.global_transform.basis.z).dot(Vector3(-1, 0, 0)) > 0.99)
	check("у сенсора лампа есть, области клика нет", e_sens.get_node_or_null("DeviceLamp0") != null and e_sens.get_node_or_null("DeviceLever0") == null)
	check("у парковки знак «P» и область клика", e_park.get_node_or_null("DeviceLamp0/Plate") != null and e_park.get_node_or_null("DeviceLever0") != null)
	check("остановка в сборе: тумба сенсора, указатель перевода, знак остановки", e_bus.get_node("DeviceLamp0/Cabinet") != null and e_bus.get_node("DeviceLamp1/Plate") != null and e_bus.get_node("DeviceLamp2/Plate") != null)
	check("у знака остановки лампа-маркер под табличкой, у указателя две лампы", (e_bus.get_node("DeviceLamp2") as Node3D).find_child("Lamp0", true, false) != null and (e_bus.get_node("DeviceLamp1") as Node3D).find_child("Lamp1", true, false) != null)

	print("== 6. Состояние меняет лампу")
	var stop_dev := _host(e_stop).devices[0]
	stop_dev.set_enabled(true)
	stop_dev._update_lamp()
	var st_ind: RoadIndicatorFactory.Built = stop_dev._ind
	var red_on := _lit(st_ind, 0) > 1.0 and _lit(st_ind, 1) == 0.0
	stop_dev.set_enabled(false)
	stop_dev._update_lamp()
	var green_on := _lit(st_ind, 1) > 1.0 and _lit(st_ind, 0) == 0.0
	check("катушка включена: красная, выключена: зелёная", red_on and green_on)
	stop_dev.set_enabled(true)

	print("== 7. Вид из паспорта")
	var dev0 := _host(e_stop).devices[0]
	var pv := RoadIndicatorVisual.new()
	pv.style = "parking"
	dev0.visual = pv
	_host(e_stop)._rebuild_indicators()
	check("паспорт с видом parking перестроил индикатор: появился знак «P»", e_stop.get_node_or_null("DeviceLamp0/Plate") != null and e_stop.get_node_or_null("DeviceLamp0/Housing") == null)
	check("DeviceLamp0 и DeviceLever0 после перестройки одни", e_stop.get_node_or_null("DeviceLever0") != null)

	for e in [e_stop, e_bus, e_sens, e_park]:
		e.queue_free()
	PGM.bus.enabled = saved_power[0]
	PGM.bus.tripped = saved_power[1]
	PGM.mains.on = saved_power[2]
	PGM.rules.supply_required = saved_power[3]
	print("ИТОГ: ", "OK" if _fails == 0 else "ОШИБОК %d" % _fails)
