extends Node

## Тест дистанции (ATTN_28): колонна с прицепами у переезда и на прямой. Запуск: tests/car_follow_test.tscn, F6. FAIL быть не должно.

const ROAD := "res://data/roads/objects/road_s20.tres"
const CROSSING := "res://data/roads/objects/road_crossing_1w_1t.tres"
const CARS := "res://data/cars/objects/"
const FWD := Vector3(0, 0, -1)
const PIECES := 16
const CROSS_AT := 8

var _fails := 0


func check(title: String, ok: bool) -> void:
	if not ok:
		_fails += 1
	print(("  OK    " if ok else "  FAIL  "), title)


func _spawn(setting: EntitySetting, pos: Vector3) -> Entity:
	var e: Entity = EntityFactory.new().create_from_setting(setting)
	add_child(e)
	e.global_position = pos
	return e


func _frames(n: int) -> void:
	for i in n:
		await get_tree().physics_frame


## Переезд с заводскими числами: значения в .tres игрок меняет под себя
func _crossing() -> EntitySetting:
	var s := (load(CROSSING) as EntitySetting).duplicate_deep(Resource.DEEP_DUPLICATE_INTERNAL) as EntitySetting
	for part in s.components:
		if part.get("object_config") is RoadCrossingConfig:
			part.set("object_config", RoadCrossingConfig.new())
	return s


## Крайние точки видимых моделей по ходу колонны (она едет в -Z): [перед, зад]. Не зависит от формул длины в игре
func _extent(e: Entity) -> Vector2:
	var front := INF
	var back := -INF
	for m: MeshInstance3D in e.find_children("*", "MeshInstance3D", true, false):
		if m.is_visible_in_tree():
			var box: AABB = m.global_transform * m.get_aabb()
			front = minf(front, box.position.z)
			back = maxf(back, box.end.z)
	return Vector2(front, back)


## Наименьший зазор между кузовами соседей колонны (задний бампер переднего, передний бампер заднего)
func _gap(cols: Array) -> float:
	var res := INF
	for i in range(1, cols.size()):
		var a: C_RoadVehicle = cols[i - 1]
		var b: C_RoadVehicle = cols[i]
		var rear := _extent(a.entity).y
		var towed := C_Trailer.towed_by(get_tree(), a.entity)
		if towed != null:
			rear = maxf(rear, _extent(towed.entity).y)
		var nose := _extent(b.entity).x
		res = minf(res, nose - rear)
	return res


func _ready() -> void:
	var saved := CSM.rules.duplicate()
	CSM.apply_preset(CarPresets.STANDARD)
	CSM.rules.sensors_required = true   # переезд закрывается только вручную
	for round_no in 2:
		var closed_first := round_no == 0
		print("== колонна, переезд %s" % ("закрыт, потом открыт" if closed_first else "открыт, закрывается на ходу"))
		var roads: Array[Entity] = []
		var crossing: Entity
		for i in PIECES:
			var e := _spawn(_crossing() if i == CROSS_AT else load(ROAD), Vector3(0, 0, -20.0 * i))
			roads.append(e)
			if i == CROSS_AT:
				crossing = e
		await _frames(5)
		var cr := crossing.get_comp(C_RoadCrossing) as C_RoadCrossing
		if closed_first:
			cr.set_mode(C_RoadCrossing.Mode.CLOSE)
		var plan := [["tractor_unit", "semitrailer_flatbed"], ["car_red", ""], ["truck_flatbed", "trailer_flatbed"],
				["car_bus", ""], ["car_blue", ""], ["tractor_unit", "semitrailer_flatbed"], ["car_red", ""]]
		var cols: Array = []
		var min_gap := INF
		var crashed := 0
		var frame := 0
		var next := 0
		while frame < 3600:
			if next < plan.size() and frame % 150 == 0:
				var free: bool = cols.is_empty() or cols.back().entity.global_position.z < -30.0
				if free:
					var car := _spawn(load(CARS + plan[next][0] + ".tres"), Vector3(500, 0, 40.0 * next))
					var tr: Entity = null
					if plan[next][1] != "":
						tr = _spawn(load(CARS + plan[next][1] + ".tres"), Vector3(500, 0, 40.0 * next + 15.0))
					await _frames(3)
					var v := car.get_comp(C_RoadVehicle) as C_RoadVehicle
					v.snap_to(roads[0], 0, 12.0, FWD)
					if tr != null:
						(tr.get_comp(C_Trailer) as C_Trailer).couple(car)
					cols.append(v)
					next += 1
			if closed_first and frame == 2400:
				cr.set_mode(C_RoadCrossing.Mode.OPEN)
			if not closed_first and frame == 500:
				cr.set_mode(C_RoadCrossing.Mode.CLOSE)
			if not closed_first and frame == 2400:
				cr.set_mode(C_RoadCrossing.Mode.OPEN)
			await get_tree().physics_frame
			frame += 1
			min_gap = minf(min_gap, _gap(cols))
			crashed = maxi(crashed, cols.filter(func(v): return v.mode == C_RoadVehicle.Mode.CRASHED).size())
		check("в колонне %d машин" % cols.size(), cols.size() == plan.size())
		check("аварий нет (%d)" % crashed, crashed == 0)
		check("зазор между кузовами не меньше 0.6 ю (%.2f)" % min_gap, min_gap >= 0.6)
		for c in get_children():
			c.free()
		await _frames(5)
	CSM.rules = saved
	print("ИТОГ: ", "всё OK" if _fails == 0 else "FAIL: %d" % _fails)
