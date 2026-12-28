class_name C_RoadCrossingPath extends C_RoadPath

###########################
## Путь переезда (ATTN_28): пандус, плоский настил, пандус
###########################
## Кривая ломаная в вертикальной плоскости, концы на уровне обычной дороги, поэтому сокеты стыкуются с любым куском.
## Полотно и разметку строит C_StyleVisual по этой кривой, это и есть настил (один меш). Здесь добавляются только
## боковины с торцами (до стола) и нарисованные желобки под реборды. Желобки только визуальные.

## Середина головки рельса от оси пути, ю (как track_head_segment.offset_x)
const RAIL_X := 0.875
const GROOVE_WIDTH := 0.2
## Сдвиг желобка от середины головки внутрь колеи, ю
const GROOVE_INSET := 0.22
## Полуширина разрыва боковин под трак, ю (балласт 3.2)
const TRACK_CLEAR := 1.7

## Подъём кривой на настиле, ю
var deck_rise := 0.53


func _cfg() -> RoadCrossingConfig:
	var idc := get_comp(C_Identity) as C_Identity
	return idc.object_config as RoadCrossingConfig if idc else null


func _style() -> TrackStyle:
	var vis := get_comp(C_StyleVisual) as C_StyleVisual
	return vis.style if vis != null else null


func _surface() -> float:
	var st := _style()
	return st.head_height() if st != null else 0.3


func on_entity_ready() -> void:
	var cfg := _cfg()
	if cfg == null:
		push_error("C_RoadCrossingPath: в паспорте нет RoadCrossingConfig")
		return
	radius = cfg.length()
	deck_rise = maxf(cfg.deck_height - _surface(), 0.0)
	super.on_entity_ready()
	_build_extras(cfg)


## Профиль: x это расстояние по горизонтали от начала, y высота кривой
func profile() -> PackedVector2Array:
	var cfg := _cfg()
	var total := cfg.length()
	var ramp := cfg.ramp_length
	var ease := minf(cfg.ease_length, ramp * 0.5)
	var low := minf(ease * tan(deg_to_rad(3.0)), deck_rise)
	return PackedVector2Array([
		Vector2(0.0, 0.0), Vector2(ease, low), Vector2(ramp, deck_rise),
		Vector2(total - ramp, deck_rise), Vector2(total - ease, low), Vector2(total, 0.0)])


func height_at(d: float) -> float:
	var p := profile()
	for i in p.size() - 1:
		if d <= p[i + 1].x:
			return lerpf(p[i].y, p[i + 1].y, clampf((d - p[i].x) / maxf(p[i + 1].x - p[i].x, 0.001), 0.0, 1.0))
	return 0.0


## Расстояния осей путей от начала куска по горизонтали
func track_axes() -> PackedFloat32Array:
	var cfg := _cfg()
	var res := PackedFloat32Array()
	var n := maxi(cfg.track_count, 1)
	for k in n:
		res.append(cfg.length() * 0.5 + (k - (n - 1) * 0.5) * cfg.track_spacing)
	return res


func generate_track_curve(_radius: float, _deg: float) -> Curve3D:
	var c := Curve3D.new()
	for p in profile():
		c.add_point(Vector3(0.0, p.y, -p.x))
	return c


## Origin в середине куска по горизонтали и на уровне его концов (а не на высоте настила)
func center_offset(_c: Curve3D) -> Vector3:
	return Vector3(0.0, 0.0, _cfg().length() * 0.5)


## Коробки коллизии ровно по прямым участкам профиля
func collision_cuts_override(inset: float) -> PackedFloat32Array:
	var p := profile()
	var cuts := PackedFloat32Array([inset])
	var s := 0.0
	for i in p.size() - 1:
		s += p[i].distance_to(p[i + 1])
		if i < p.size() - 2:
			cuts.append(s)
	cuts.append(s - inset)
	return cuts


## Под переездом рельеф не режется и листы не подгоняются: кусок лежит поверх трака
func has_bed() -> bool:
	return false


func is_flat() -> bool:
	return false


func _build_extras(cfg: RoadCrossingConfig) -> void:
	if path_node == null:
		return
	var st := _style()
	var hw := st.ballast_half_width() if st != null else 2.5
	var top := _surface() - 0.01
	var total := cfg.length()
	var fill := SurfaceTool.new()
	fill.begin(Mesh.PRIMITIVE_TRIANGLES)
	# Участки без траков
	var spans: Array[Vector2] = []
	var from := 0.0
	for a in track_axes():
		spans.append(Vector2(from, a - TRACK_CLEAR))
		from = a + TRACK_CLEAR
	spans.append(Vector2(from, total))
	for span in spans:
		if span.y - span.x < 0.01:
			continue
		var cuts: Array[float] = [span.x]
		for p in profile():
			if p.x > span.x and p.x < span.y:
				cuts.append(p.x)
		cuts.append(span.y)
		for i in cuts.size() - 1:
			var d0 := cuts[i]
			var d1 := cuts[i + 1]
			for x: float in [-hw, hw]:
				_quad(fill, Vector3(x, 0.0, -d0), Vector3(x, height_at(d0) + top, -d0),
					Vector3(x, height_at(d1) + top, -d1), Vector3(x, 0.0, -d1))
		for d: float in [span.x, span.y]:
			if d > 0.01 and d < total - 0.01:
				var y := height_at(d) + top
				_quad(fill, Vector3(-hw, 0.0, -d), Vector3(-hw, y, -d), Vector3(hw, y, -d), Vector3(hw, 0.0, -d))
	_add_mesh(fill, "CrossingFill", Color(0.32, 0.32, 0.33))

	var grooves := SurfaceTool.new()
	grooves.begin(Mesh.PRIMITIVE_TRIANGLES)
	var gy := deck_rise + _surface() + 0.004
	for a in track_axes():
		for side: float in [-1.0, 1.0]:
			var c := a + side * (RAIL_X - GROOVE_INSET)
			var near_d := c - GROOVE_WIDTH * 0.5
			var far_d := c + GROOVE_WIDTH * 0.5
			_quad(grooves, Vector3(-hw, gy, -near_d), Vector3(-hw, gy, -far_d), Vector3(hw, gy, -far_d), Vector3(hw, gy, -near_d))
	_add_mesh(grooves, "CrossingGrooves", Color(0.06, 0.06, 0.06))


func _quad(tool_st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, d: Vector3) -> void:
	var n := (c - a).cross(b - a).normalized()
	for v: Vector3 in [a, b, c, a, c, d]:
		tool_st.set_normal(n)
		tool_st.add_vertex(v)


## Дочерний узел Path3D: та же система координат, что у кривой
func _add_mesh(tool_st: SurfaceTool, node_name: String, color: Color) -> void:
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.roughness = 0.95
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	var mi := MeshInstance3D.new()
	mi.name = node_name
	mi.mesh = tool_st.commit()
	mi.material_override = mat
	path_node.add_child(mi)
