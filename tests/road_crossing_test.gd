extends Node

## Тест переезда (ATTN_28): геометрия сегмента и проезд. Запуск: tests/road_crossing_test.tscn, F6, смотреть Output.
## Красных строк FAIL быть не должно.

const ROAD_DIR := "res://data/roads/objects/"
const CAR_PATH := "res://data/cars/objects/car_red.tres"
const MAX_FRAMES := 3600

var _fails := 0


func piece(s: EntitySetting, pos: Vector3) -> Entity:
	var e: Entity = EntityFactory.new().create_from_setting(s)
	add_child(e)
	e.global_transform = Transform3D(Basis.IDENTITY, pos)
	return e


func frames(n: int) -> void:
	for i in n:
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
	print("== 1. геометрия")
	for spec: Array in [["road_crossing_1w_1t", 20.0, 0], ["road_crossing_1w_2t", 26.0, 0], ["road_crossing_2w_1t", 20.0, 2], ["road_crossing_2w_2t", 26.0, 2]]:
		var n: String = spec[0]
		var x := piece(load(ROAD_DIR + n + ".tres"), Vector3.ZERO)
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
		check("%s: пять коробок основания" % n, vis.ballast.get_child_count() == 5)
		check("%s: боковины и желобки есть" % n, p.path_node.has_node("CrossingFill") and p.path_node.has_node("CrossingGrooves"))
		check("%s: ложа рельефа нет" % n, not p.has_bed() and not x.has_comp(C_TrackSupport))
		if int(spec[2]) == 2:
			check("%s: две полосы, поднимаются вместе с настилом" % n, p.lanes.size() == 2
				and absf(p.lanes[0].sample_baked(p.lanes[0].get_baked_length() * 0.5).y - p.deck_rise) < 0.02)
		await clear()

	print("== 2. проезд")
	var s20: EntitySetting = load(ROAD_DIR + "road_s20.tres")
	var r0 := piece(s20, Vector3(0, 0, 0))
	piece(load(ROAD_DIR + "road_crossing_1w_1t.tres"), Vector3(0, 0, -20))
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
	for i in MAX_FRAMES:
		await get_tree().physics_frame
		top = maxf(top, car.global_position.y - y0)
		if v.state.has("track") and v.state.track == r2:
			done = true
			break
	check("машина проехала переезд", done)
	check("на настиле машина выше дороги на 0.53 (получено %.2f)" % top, absf(top - 0.53) < 0.06)

	print("ИТОГ: ", "всё OK" if _fails == 0 else "FAIL: %d" % _fails)
