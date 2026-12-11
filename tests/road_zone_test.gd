extends Node

# XX claude-car R1 (новый файл)
## Тест зон профиля дороги (ATTN_28, R1). Запуск: tests/road_zone_test.tscn, F6, смотреть Output. Красных строк FAIL быть не должно.
## Сценарии: 1) границы зон и высоты; 2) меш по зонам (поверхности, высоты, ширина); 3) UV поперёк зоны; 4) пустой список как раньше;
## 5) пример стиля asphalt_zones и перенесённый asphalt_t; 6) список стилей Studio из обеих папок; 7) шейдер с кромочными линиями.

const ZONES_PATH := "res://data/roads/styles/asphalt_zones.tres"
const ASPHALT_T_PATH := "res://data/roads/styles/asphalt_t.tres"
const ASPHALT_PATH := "res://data/roads/styles/asphalt.tres"

var _fails := 0


func check(title: String, ok: bool) -> void:
	if not ok:
		_fails += 1
	print(("  OK    " if ok else "  FAIL  "), title)


func _zone(kind: RoadZone.Kind, w: float, h: float, bevel := 0.0) -> RoadZone:
	var z := RoadZone.new()
	z.kind = kind
	z.width = w
	z.height = h
	z.bevel = bevel
	return z


func _curve(length: float) -> Curve3D:
	var c := Curve3D.new()
	c.add_point(Vector3.ZERO)
	c.add_point(Vector3(0, 0, -length))
	return c


func _aabb_x(am: ArrayMesh, surf: int) -> Vector2:
	var arr := am.surface_get_arrays(surf)
	var xs: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
	var lo := INF
	var hi := -INF
	for v in xs:
		lo = minf(lo, v.x)
		hi = maxf(hi, v.x)
	return Vector2(lo, hi)


func _max_y(am: ArrayMesh, surf: int) -> float:
	var arr := am.surface_get_arrays(surf)
	var m := -INF
	for v in (arr[Mesh.ARRAY_VERTEX] as PackedVector3Array):
		m = maxf(m, v.y)
	return m


func _ready() -> void:
	print("== 1. Границы зон")
	var st := TrackStyle.new()
	st.rail_enabled = false
	st.sleeper_enabled = false
	st.road_zones = [_zone(RoadZone.Kind.CURB, 0.3, 0.45), _zone(RoadZone.Kind.LANE, 5.0, 0.3), _zone(RoadZone.Kind.CURB, 0.3, 0.45), _zone(RoadZone.Kind.SIDEWALK, 2.0, 0.45)]
	var sp := st.road_zone_spans()
	check("зоны есть, полоса вторая", st.has_road_zones() and st.road_lane_index() == 1)
	check("ось по центру полосы: -2.5..2.5", is_equal_approx(sp[1].x, -2.5) and is_equal_approx(sp[1].y, 2.5))
	check("бордюр слева: -2.8..-2.5", is_equal_approx(sp[0].x, -2.8) and is_equal_approx(sp[0].y, -2.5))
	check("справа бордюр и тротуар встык: 2.5..2.8..4.8", is_equal_approx(sp[2].x, 2.5) and is_equal_approx(sp[2].y, 2.8) and is_equal_approx(sp[3].y, 4.8))
	check("высота машин от верха полосы", is_equal_approx(st.head_height(), 0.3))
	check("половина ширины основания по самому дальнему краю", is_equal_approx(st.ballast_half_width(), 4.8))
	check("высота основания по самой высокой зоне", is_equal_approx(st.ballast_height(), 0.45))
	check("поверхностей балласта по числу зон", st.ballast_surface_count() == 4)
	check("зон нет у обычного стиля", not TrackStyle.new().has_road_zones() and TrackStyle.new().ballast_surface_count() == 1)

	print("== 2. Меш по зонам")
	var am := TrackMeshBuilder.build_mesh(st, _curve(10.0), 10.0, false)
	check("поверхностей четыре, по одной на зону", am.get_surface_count() == 4)
	var xl := _aabb_x(am, 1)
	check("полоса по ширине: -2.5..2.5", is_equal_approx(xl.x, -2.5) and is_equal_approx(xl.y, 2.5))
	check("верх полосы 0.3", is_equal_approx(_max_y(am, 1), 0.3))
	check("верх бордюра и тротуара 0.45", is_equal_approx(_max_y(am, 0), 0.45) and is_equal_approx(_max_y(am, 3), 0.45))
	var xs := _aabb_x(am, 3)
	check("тротуар по ширине: 2.8..4.8", is_equal_approx(xs.x, 2.8) and is_equal_approx(xs.y, 4.8))
	var bev := TrackStyle.new()
	bev.rail_enabled = false
	bev.sleeper_enabled = false
	bev.road_zones = [_zone(RoadZone.Kind.LANE, 4.0, 0.3), _zone(RoadZone.Kind.CURB, 0.4, 0.5, 0.1)]
	var bm := TrackMeshBuilder.build_mesh(bev, _curve(10.0), 10.0, false)
	check("скос бордюра не меняет высоту и ширину", is_equal_approx(_max_y(bm, 1), 0.5) and is_equal_approx(_aabb_x(bm, 1).y, 2.4))
	var flat := TrackStyle.new()
	flat.rail_enabled = false
	flat.sleeper_enabled = false
	flat.road_zones = [_zone(RoadZone.Kind.LANE, 4.0, 0.3)]
	var fm := TrackMeshBuilder.build_mesh(flat, _curve(10.0), 10.0, false)
	check("одна зона: одна поверхность, ширина 4", fm.get_surface_count() == 1 and is_equal_approx(_aabb_x(fm, 0).x, -2.0) and is_equal_approx(_aabb_x(fm, 0).y, 2.0))

	print("== 3. UV поперёк зоны")
	var uvs: PackedVector2Array = am.surface_get_arrays(3)[Mesh.ARRAY_TEX_UV]
	var lo := INF
	var hi := -INF
	for t in uvs:
		lo = minf(lo, t.y)
		hi = maxf(hi, t.y)
	check("тротуар: UV.y от 0 до 1 внутри самой зоны, не по всему профилю", lo >= -0.001 and hi <= 1.001 and hi - lo > 0.9)

	print("== 4. Без зон как раньше")
	var old := TrackStyle.new()
	old.rail_enabled = false
	old.sleeper_enabled = false
	old.ballast_profile = PackedVector2Array([Vector2(-2.5, 0), Vector2(-2.5, 0.3), Vector2(2.5, 0.3), Vector2(2.5, 0)])
	var om := TrackMeshBuilder.build_mesh(old, _curve(10.0), 10.0, false)
	check("пустой список: одна поверхность и прежняя ширина", om.get_surface_count() == 1 and is_equal_approx(_aabb_x(om, 0).y, 2.5))
	var rail := TrackStyle.new()
	check("рельсы с балластом: индекс рельсов по-прежнему 1", rail.rail_surface_index() == 1)

	print("== 5. Стили")
	var sz := load(ZONES_PATH) as TrackStyle
	check("asphalt_zones загружается: 4 зоны, полоса вторая, высота 0.3", sz != null and sz.road_zones.size() == 4 and sz.road_lane_index() == 1 and is_equal_approx(sz.head_height(), 0.3))
	check("asphalt_zones: тротуар справа, кромочные линии в шейдере полосы", sz.road_zones[3].kind == RoadZone.Kind.SIDEWALK and (sz.road_zones[1].material as ShaderMaterial).get_shader_parameter("edge_line_enabled") == true)
	var szm := TrackMeshBuilder.build_mesh(sz, _curve(10.0), 10.0, false)
	check("asphalt_zones строит меш из четырёх поверхностей", szm.get_surface_count() == 4)
	var at := load(ASPHALT_T_PATH) as TrackStyle
	check("asphalt_t перенесён в data/roads/styles и загружается", at != null and at.id == &"asphalt")
	var ap := load(ASPHALT_PATH) as TrackStyle
	check("обычный asphalt не затронут: высота 0.3, зон нет", ap != null and not ap.has_road_zones() and is_equal_approx(ap.head_height(), 0.3))

	print("== 6. Список стилей Studio")
	var paths := TrackStyleIO.list_paths()
	check("в списке стили из data/roads/styles", paths.has(ZONES_PATH) and paths.has(ASPHALT_T_PATH) and paths.has(ASPHALT_PATH))
	check("и стили траков", paths.has("res://data/tracks/styles/concrete.tres"))
	check("перенесённого asphalt_t нет в старой папке", not FileAccess.file_exists("res://data/tracks/styles/asphalt_t.tres"))

	print("== 7. Шейдер")
	var sh := load("res://data/roads/shaders/road_surface.gdshader") as Shader
	var names: Array[String] = []
	for u in sh.get_shader_uniform_list():
		names.append(String(u.name))
	check("у шейдера есть параметры кромочных линий", names.has("edge_line_enabled") and names.has("edge_line_width") and names.has("edge_line_inset") and names.has("edge_line_left") and names.has("edge_line_right"))

	print("ИТОГ: ", "OK" if _fails == 0 else "ОШИБОК %d" % _fails)
