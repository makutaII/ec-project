extends Node

# XX claude-car P1 (новый файл)
## Тест четырёх двусторонних паспортов (ATTN_28, R3c, P1). Запуск: tests/road2_catalog_test.tscn, F6, смотреть Output. FAIL быть не должно.
## Сценарии: 1) общий стиль asphalt_2way; 2) паспорта в каталоге; 3) каждый кусок даёт две полосы, сеть road2, ось и смещения; 4) длины полос на дуге;
## 5) односторонние куски остались сетью road; 6) пресет «Двусторонняя Faller».

const DIR := "res://data/roads/objects/"
const STYLE := "res://data/roads/styles/asphalt_2way.tres"
const KEYS := {
	"road2_s20": "road.straight.road2_s20",
	"road2_r13_5_90": "road.curve.road2_r13_5_90",
	"road2_flex": "road.flex.road2_flex",
	"road2_ramp_20_r05": "road.ramp.road2_ramp_20_r05",
}

var _fails := 0


func check(title: String, ok: bool) -> void:
	if not ok:
		_fails += 1
	print(("  OK    " if ok else "  FAIL  "), title)


func piece(name: String, pos: Vector3) -> Entity:
	var f := EntityFactory.new()
	var e := f.create_from_setting(load(DIR + name + ".tres") as EntitySetting)
	f.free()
	add_child(e)
	e.global_position = pos
	return e


func _ready() -> void:
	print("== 1. Стиль")
	var st := load(STYLE) as TrackStyle
	check("asphalt_2way загружается: четыре зоны, две полосы", st != null and st.road_zones.size() == 4 and st.road_lane_indices().size() == 2)
	var offs := st.road_lane_offsets()
	check("полосы с шагом 3 ю: смещения -1.5 и 1.5", offs.size() == 2 and is_equal_approx(offs[0], -1.5) and is_equal_approx(offs[1], 1.5))
	check("левая полоса назад, правая вперёд", st.road_lane_dirs()[0] == -1 and st.road_lane_dirs()[1] == 1)
	check("ширина основания 10 ю, высота машин 0.3", is_equal_approx(st.ballast_half_width() * 2.0, 10.0) and is_equal_approx(st.head_height(), 0.3))
	check("коллизия по ширине полос: 8 ю", is_equal_approx(st.collision_width, 8.0))
	var mm := TrackMeshBuilder.build_mesh(st, _straight(10.0), 10.0, false)
	check("меш из четырёх поверхностей", mm.get_surface_count() == 4)

	print("== 2. Паспорта")
	for n in KEYS:
		var es := load(DIR + n + ".tres") as EntitySetting
		check("%s: ключ %s" % [n, KEYS[n]], es != null and es.key == StringName(KEYS[n]) and es.category == &"road")
	check("у дуги тег curve, у пандуса ramp, у flex flex", (load(DIR + "road2_r13_5_90.tres") as EntitySetting).tag == &"curve" and (load(DIR + "road2_ramp_20_r05.tres") as EntitySetting).tag == &"ramp" and (load(DIR + "road2_flex.tres") as EntitySetting).tag == &"flex")

	print("== 3. Куски")
	var x := 0.0
	var pieces := {}
	for n in KEYS:
		pieces[n] = piece(n, Vector3(x, 0, 0))
		x += 60.0
	await get_tree().physics_frame
	await get_tree().physics_frame
	for n in KEYS:
		var e: Entity = pieces[n]
		var path := e.get_comp(C_Path) as C_Path
		check("%s: две полосы и сеть road2" % n, path != null and path.has_lanes() and path.lanes.size() == 2 and C_Path.network_of(e) == &"road2")
		check("%s: направления -1 и 1" % n, path.lane_dir(0) == -1 and path.lane_dir(1) == 1)
		var s0 := path.curve_of(0).get_point_position(0)
		var s1 := path.curve_of(1).get_point_position(0)
		var m0 := path.curve.get_point_position(0)
		check("%s: полосы по бокам оси на 1.5 ю" % n, is_equal_approx(absf(s0.x - m0.x) + absf(s1.x - m0.x), 3.0) or absf(s0.distance_to(s1) - 3.0) < 0.05)
		check("%s: сокетов два (по одному на конец)" % n, e.get_comp(C_Socket) != null and (e.get_comp(C_Socket) as C_Socket).sockets.size() == 2)

	print("== 4. Дуга")
	var curve := pieces["road2_r13_5_90"] as Entity
	var cp := curve.get_comp(C_Path) as C_Path
	var axis := cp.curve.get_baked_length()
	var l0 := cp.curve_of(0).get_baked_length()
	var l1 := cp.curve_of(1).get_baked_length()
	check("ось дуги радиуса 13.5, 90°: длина около 21.2", absf(axis - 13.5 * PI * 0.5) < 0.4)
	check("полосы 12 и 15: внутренняя 18.85, внешняя 23.56", minf(l0, l1) < axis and maxf(l0, l1) > axis and absf(minf(l0, l1) - 12.0 * PI * 0.5) < 0.5 and absf(maxf(l0, l1) - 15.0 * PI * 0.5) < 0.5)

	print("== 5. Односторонние куски")
	var one := piece("road_s20", Vector3(0, 0, 60))
	await get_tree().physics_frame
	check("односторонняя S20: полос нет, сеть road", not (one.get_comp(C_Path) as C_Path).has_lanes() and C_Path.network_of(one) == &"road")

	print("== 6. Пресет")
	var zs := RoadPresets.preset("Двусторонняя Faller (шаг 3 ю)")
	check("пресет: обочина, две полосы по 3 ю, обочина", zs.size() == 4 and zs[0].kind == RoadZone.Kind.SHOULDER and is_equal_approx(zs[1].width, 3.0) and is_equal_approx(zs[2].width, 3.0) and zs[3].kind == RoadZone.Kind.SHOULDER)
	var ps := TrackStyle.new()
	ps.road_zones = zs
	check("пресет даёт смещения -1.5 и 1.5", ps.road_lane_offsets().size() == 2 and is_equal_approx(ps.road_lane_offsets()[1], 1.5))

	print("ИТОГ: ", "OK" if _fails == 0 else "ОШИБОК %d" % _fails)


func _straight(length: float) -> Curve3D:
	var c := Curve3D.new()
	c.add_point(Vector3.ZERO)
	c.add_point(Vector3(0, 0, -length))
	return c
