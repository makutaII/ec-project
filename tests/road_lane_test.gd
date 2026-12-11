extends Node

# XX claude-car R3 (новый файл)
## Тест двусторонних полос (ATTN_28, R3a и R3b). Запуск: tests/road_lane_test.tscn, F6, смотреть Output. FAIL быть не должно.
## Сценарии: 1) ось и смещения полос в стиле; 2) пресеты «Двусторонняя»; 3) смещённые кривые на прямой и дуге; 4) кусок с полосами: сеть road2, кривая, въезд и выбор полосы;
## 5) машина встаёт по направлению полосы, левостороннее меняет направления; 6) куски с одной полосой не меняются.

const STRAIGHT_PATH := "res://data/roads/objects/road_s10.tres"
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


func _two_way_style() -> TrackStyle:
	var st := TrackStyle.new()
	st.rail_enabled = false
	st.sleeper_enabled = false
	st.road_zones = RoadPresets.preset("Двусторонняя")
	return st


func _len(c: Curve3D) -> float:
	return c.get_baked_length()


func _ready() -> void:
	print("== 1. Ось и смещения полос")
	var st := _two_way_style()
	var sp := st.road_zone_spans()
	var offs := st.road_lane_offsets()
	check("полос две: зоны 1 и 2 (бордюры по краям)", st.road_lane_indices().size() == 2 and st.road_lane_indices()[0] == 1 and st.road_lane_indices()[1] == 2)
	check("ось по границе между полосами: -5..0 и 0..5", is_equal_approx(sp[1].x, -5.0) and is_equal_approx(sp[1].y, 0.0) and is_equal_approx(sp[2].x, 0.0) and is_equal_approx(sp[2].y, 5.0))
	check("бордюры снаружи: -5.3..-5 и 5..5.3", is_equal_approx(sp[0].x, -5.3) and is_equal_approx(sp[3].y, 5.3))
	check("смещения полос -2.5 и 2.5", offs.size() == 2 and is_equal_approx(offs[0], -2.5) and is_equal_approx(offs[1], 2.5))
	check("направления: левая назад, правая вперёд", st.road_lane_dirs()[0] == -1 and st.road_lane_dirs()[1] == 1)
	check("высота машин от верха полосы", is_equal_approx(st.head_height(), 0.3))
	var one := TrackStyle.new()
	one.road_zones = RoadPresets.preset("Бордюр и тротуар справа")
	check("одна полоса: ось по её центру, смещение 0", one.road_lane_offsets().size() == 1 and is_equal_approx(one.road_lane_offsets()[0], 0.0) and is_equal_approx(one.road_zone_spans()[1].x, -2.5))

	print("== 2. Пресеты")
	var l := RoadPresets.two_way_lane(true)
	var r := RoadPresets.two_way_lane(false)
	check("левая полоса назад, правая вперёд", l.direction == RoadZone.Direction.BACKWARD and r.direction == RoadZone.Direction.FORWARD)
	var lm := l.material as ShaderMaterial
	var rm := r.material as ShaderMaterial
	check("срединная линия по внутренним краям: 1 у левой, 0 у правой", is_equal_approx(float(lm.get_shader_parameter("line_pos")), 1.0) and is_equal_approx(float(rm.get_shader_parameter("line_pos")), 0.0) and lm.get_shader_parameter("line_enabled") == true)
	check("кромочные линии только снаружи", lm.get_shader_parameter("edge_line_left") == true and lm.get_shader_parameter("edge_line_right") == false and rm.get_shader_parameter("edge_line_right") == true and rm.get_shader_parameter("edge_line_left") == false)
	check("пресет с тротуарами: шесть зон, две полосы", RoadPresets.preset("Двусторонняя с тротуарами").size() == 6)
	var mm := TrackMeshBuilder.build_mesh(st, _straight(10.0), 10.0, false)
	check("меш двусторонней: поверхность на зону", mm.get_surface_count() == 4)

	print("== 3. Смещённые кривые")
	var lanes := C_RoadLanes.build_lanes(_straight(10.0), offs)
	check("на прямой: две кривые длиной 10 со смещением по x", lanes.size() == 2 and absf(_len(lanes[0]) - 10.0) < 0.05 and is_equal_approx(lanes[0].get_point_position(0).x, -2.5) and is_equal_approx(lanes[1].get_point_position(0).x, 2.5))
	var arc := _arc(20.0, 31)
	var al := C_RoadLanes.build_lanes(arc, offs)
	var rin := 17.5 * PI * 0.5
	var rout := 22.5 * PI * 0.5
	check("на дуге вправо: правая полоса короче оси, левая длиннее", _len(al[1]) < _len(arc) and _len(al[0]) > _len(arc))
	check("длины полос близки к радиусам 17.5 и 22.5", absf(_len(al[1]) - rin) < 0.6 and absf(_len(al[0]) - rout) < 0.6)
	check("концы полос на концах оси со смещением", al[1].get_point_position(0).distance_to(Vector3(2.5, 0, 0)) < 0.01)

	print("== 4. Кусок с полосами")
	var e := piece(STRAIGHT_PATH, Vector3.ZERO)
	await get_tree().physics_frame
	var path := e.get_comp(C_Path) as C_Path
	check("обычный кусок: полос нет, сеть road", not path.has_lanes() and C_Path.network_of(e) == &"road")
	var cl := C_RoadLanes.new()
	cl.style_override = st
	e.add_component(cl)
	cl.rebuild()
	check("после компонента: две полосы, сеть road2", path.has_lanes() and path.lanes.size() == 2 and C_Path.network_of(e) == &"road2")
	check("главная кривая осталась осью", is_equal_approx(path.curve.get_point_position(0).x, 0.0))
	check("кривая маршрута 0 слева, 1 справа", is_equal_approx(path.curve_of(0).get_point_position(0).x, -2.5) and is_equal_approx(path.curve_of(1).get_point_position(0).x, 2.5))
	check("направления по полосам", path.lane_dir(0) == -1 and path.lane_dir(1) == 1 and path.per_vehicle_route())
	check("route_at: левее оси полоса 0, правее полоса 1", path.route_at(Vector3(-2.4, 0, -3)) == 0 and path.route_at(Vector3(2.4, 0, -3)) == 1)
	var p1 := path.path_node.to_global(path.curve_of(1).get_point_position(0))
	var p0 := path.path_node.to_global(path.curve_of(0).get_point_position(0))
	check("въезд в конец полосы даёт её номер", path.entry_route(p1) == 1 and path.entry_route(p0) == 0)
	check("посередине дороги въезда нет", path.entry_route(path.path_node.to_global(Vector3(0, 0, -3))) == -1)
	check("сокет у куска один на конец (ось)", e.get_comp(C_Socket) != null and (e.get_comp(C_Socket) as C_Socket).sockets.size() == 2)

	print("== 5. Машина по полосе")
	var ce := piece(CAR_PATH, Vector3(100, 0, 0))
	await get_tree().physics_frame
	await get_tree().physics_frame
	var v := ce.get_comp(C_RoadVehicle) as C_RoadVehicle
	v.snap_to(e, 1, 5.0, Vector3(0, 0, 1))
	check("правая полоса вперёд: машина, поставленная лицом назад, развёрнута по полосе", float(v.state.dir) > 0.0 and int(v.state.route) == 1)
	v.snap_to(e, 0, 5.0, Vector3(0, 0, -1))
	check("левая полоса назад: развёрнута против хода", float(v.state.dir) < 0.0 and int(v.state.route) == 0)
	CSM.left_hand = true
	cl.rebuild()
	check("левостороннее: направления полос меняются местами", path.lane_dir(0) == 1 and path.lane_dir(1) == -1)
	v.snap_to(e, 0, 5.0, Vector3(0, 0, 1))
	check("левостороннее: левая полоса вперёд", float(v.state.dir) > 0.0)
	CSM.left_hand = false
	cl.rebuild()
	check("обратно правостороннее", path.lane_dir(0) == -1 and path.lane_dir(1) == 1)

	print("== 6. Одна полоса не меняется")
	var plain := piece(STRAIGHT_PATH, Vector3(0, 0, 80))
	await get_tree().physics_frame
	var cl2 := C_RoadLanes.new()
	cl2.style_override = one
	plain.add_component(cl2)
	cl2.rebuild()
	var pp := plain.get_comp(C_Path) as C_Path
	check("стиль с одной полосой: полос нет, сеть road", not pp.has_lanes() and C_Path.network_of(plain) == &"road")
	cl.style_override = one
	cl.rebuild()
	check("стиль сменили на одну полосу: двусторонность снята", not path.has_lanes() and C_Path.network_of(e) == &"road")

	print("ИТОГ: ", "OK" if _fails == 0 else "ОШИБОК %d" % _fails)


func _straight(length: float) -> Curve3D:
	var c := Curve3D.new()
	c.add_point(Vector3.ZERO)
	c.add_point(Vector3(0, 0, -length))
	return c


## Дуга вправо радиусом r на четверть круга, n точек: центр (r, 0, 0), начало в нуле, ход по -Z
func _arc(r: float, n: int) -> Curve3D:
	var c := Curve3D.new()
	for i in n:
		var a := (PI * 0.5) * float(i) / float(n - 1)
		c.add_point(Vector3(r - r * cos(a), 0.0, -r * sin(a)))
	return c
