class_name C_RoadCrossingPath extends C_RoadPath

###########################
## Путь переезда (ATTN_28): пандус, плоский настил, пандус
###########################
## Кривая ломаная в вертикальной плоскости, концы на уровне обычной дороги, поэтому сокеты стыкуются с любым куском.
## Полотно и разметку строит C_StyleVisual по этой кривой, это и есть настил (один меш). Здесь добавляются боковины
## (до стола) и накладка между рельсами с желобками. Пути находит C_RoadCrossing, накладка только визуальная.

## Полуширина разрыва боковин под трак, ю (балласт 3.2)
const TRACK_CLEAR := 1.7
const WALL_STEP := 0.25
const SHOULDER_CELLS := 8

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
	rebuild_extras([], false)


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


## Боковины и накладка по найденным путям. runs: [{"pts": PackedVector3Array в системе кривой, "extra": float, надбавка к колее}].
## Пустой список: боковины сплошные, накладки нет
func rebuild_extras(runs: Array, overlay: bool, shoulders := false) -> void:
	var cfg := _cfg()
	if path_node == null or cfg == null:
		return
	for child_name in ["CrossingFill", "CrossingOverlay", "CrossingGrooves", "CrossingShoulders"]:
		var old := path_node.get_node_or_null(NodePath(child_name))
		if old != null:
			path_node.remove_child(old)
			old.queue_free()
	_build_walls(cfg, runs)
	if overlay and not runs.is_empty():
		_build_overlay(cfg, runs)
	if shoulders and cfg.shoulder_width > 0.0:
		_build_shoulders(cfg, runs)


func half_width() -> float:
	var st := _style()
	return st.ballast_half_width() if st != null else 2.5


## Боковины до стола вдоль краёв полотна, с разрывами там, где под край заходит путь
func _build_walls(cfg: RoadCrossingConfig, runs: Array) -> void:
	var hw := half_width()
	var top := _surface() - 0.01
	var total := cfg.length()
	var fill := SurfaceTool.new()
	fill.begin(Mesh.PRIMITIVE_TRIANGLES)
	var steps := ceili(total / WALL_STEP)
	for x: float in [-hw, hw]:
		for i in steps:
			var d0 := total * i / steps
			var d1 := total * (i + 1) / steps
			if _blocked(runs, Vector2(x, -(d0 + d1) * 0.5)):
				continue
			_quad(fill, Vector3(x, 0.0, -d0), Vector3(x, height_at(d0) + top, -d0),
				Vector3(x, height_at(d1) + top, -d1), Vector3(x, 0.0, -d1))
	_add_mesh(fill, "CrossingFill", Color(0.32, 0.32, 0.33))


## Ширина обочины на расстоянии d от начала куска: у концов скруглена
func shoulder_width_at(d: float) -> float:
	var cfg := _cfg()
	var w := cfg.shoulder_width
	var r := clampf(cfg.shoulder_radius, 0.0, minf(w, cfg.length() * 0.5))
	var edge := clampf(minf(d, cfg.length() - d), 0.0, r)
	return w - r + sqrt(maxf(r * r - (r - edge) * (r - edge), 0.0))


## Обочины по обе стороны полотна: верх на уровне дороги, стенка по внешнему краю. Клетки, где идёт путь, пропускаются
func _build_shoulders(cfg: RoadCrossingConfig, runs: Array) -> void:
	var tool_st := SurfaceTool.new()
	tool_st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var hw := half_width()
	var top := _surface() - 0.02
	var total := cfg.length()
	var steps := ceili(total / WALL_STEP)
	var used := false
	for side: float in [-1.0, 1.0]:
		for i in steps:
			var d0 := total * i / steps
			var d1 := total * (i + 1) / steps
			var w0 := shoulder_width_at(d0)
			var w1 := shoulder_width_at(d1)
			var y0 := height_at(d0) + top
			var y1 := height_at(d1) + top
			for k in SHOULDER_CELLS:
				var a := float(k) / SHOULDER_CELLS
				var b := float(k + 1) / SHOULDER_CELLS
				var centre := Vector2(side * (hw + (w0 + w1) * 0.5 * (a + b) * 0.5), -(d0 + d1) * 0.5)
				if _blocked(runs, centre):
					continue
				used = true
				_quad(tool_st, Vector3(side * (hw + w0 * a), y0, -d0), Vector3(side * (hw + w0 * b), y0, -d0),
					Vector3(side * (hw + w1 * b), y1, -d1), Vector3(side * (hw + w1 * a), y1, -d1))
				if k == SHOULDER_CELLS - 1:
					_quad(tool_st, Vector3(side * (hw + w0), 0.0, -d0), Vector3(side * (hw + w0), y0, -d0),
						Vector3(side * (hw + w1), y1, -d1), Vector3(side * (hw + w1), 0.0, -d1))
		for d: float in [0.0, total]:
			var x := side * (hw + shoulder_width_at(d))
			var y := height_at(d) + top
			used = true
			_quad(tool_st, Vector3(side * hw, 0.0, -d), Vector3(side * hw, y, -d), Vector3(x, y, -d), Vector3(x, 0.0, -d))
	if used:
		_add_mesh(tool_st, "CrossingShoulders", cfg.shoulder_color)


## p: (x, z) в системе кривой
func _blocked(runs: Array, p: Vector2) -> bool:
	for run: Dictionary in runs:
		for q: Vector3 in run.pts:
			if p.distance_squared_to(Vector2(q.x, q.z)) < TRACK_CLEAR * TRACK_CLEAR:
				return true
	return false


## Накладка на плоском настиле: лента между рельсами и тёмные желобки по краям. Ниже головки рельса, поэтому рельсы видны
func _build_overlay(cfg: RoadCrossingConfig, runs: Array) -> void:
	var deck := SurfaceTool.new()
	deck.begin(Mesh.PRIMITIVE_TRIANGLES)
	var grooves := SurfaceTool.new()
	grooves.begin(Mesh.PRIMITIVE_TRIANGLES)
	var hw := half_width()
	var y := deck_rise + _surface() + 0.01
	var lo := cfg.ramp_length
	var hi := cfg.length() - cfg.ramp_length
	var used := false
	for run: Dictionary in runs:
		var pts: PackedVector3Array = run.pts
		var half: float = cfg.groove_spacing * 0.5 + float(run.extra)
		var inner := half - cfg.groove_width * 0.5
		var outer := half + cfg.groove_width * 0.5
		var along := 0.0
		for i in pts.size() - 1:
			var v0 := along
			along += pts[i].distance_to(pts[i + 1])
			var a := pts[i]
			var b := pts[i + 1]
			var mid_d := -(a.z + b.z) * 0.5
			if mid_d < lo or mid_d > hi or absf((a.x + b.x) * 0.5) > hw + outer:
				continue
			var na := _side(pts, i)
			var nb := _side(pts, i + 1)
			used = true
			_strip(deck, a, b, na, nb, -inner, inner, y, hw, Vector2(v0, along) / cfg.overlay_texture_size, cfg.overlay_texture_size)
			if cfg.groove_width > 0.0:
				_strip(grooves, a, b, na, nb, -outer, -inner, y, hw)
				_strip(grooves, a, b, na, nb, inner, outer, y, hw)
	if not used:
		return
	_add_mesh(deck, "CrossingOverlay", cfg.overlay_color, cfg.overlay_texture)
	if cfg.groove_width > 0.0:
		_add_mesh(grooves, "CrossingGrooves", cfg.groove_color)


## Горизонтальная нормаль к пути в точке i
func _side(pts: PackedVector3Array, i: int) -> Vector3:
	var t := pts[mini(i + 1, pts.size() - 1)] - pts[maxi(i - 1, 0)]
	return Vector3(-t.z, 0.0, t.x).normalized()


## Полоса между смещениями o0 и o1 от оси пути; за краем полотна вершины прижимаются к краю
func _strip(tool_st: SurfaceTool, a: Vector3, b: Vector3, na: Vector3, nb: Vector3, o0: float, o1: float, y: float, hw: float, v_range := Vector2.ZERO, tile := 1.0) -> void:
	var v: Array[Vector3] = [a + na * o0, a + na * o1, b + nb * o1, b + nb * o0]
	for i in v.size():
		v[i] = Vector3(clampf(v[i].x, -hw, hw), y, v[i].z)
	var u0 := o0 / tile
	var u1 := o1 / tile
	_quad(tool_st, v[0], v[1], v[2], v[3], PackedVector2Array([
		Vector2(u0, v_range.x), Vector2(u1, v_range.x), Vector2(u1, v_range.y), Vector2(u0, v_range.y)]))


func _quad(tool_st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, d: Vector3, uv := PackedVector2Array()) -> void:
	var n := (c - a).cross(b - a).normalized()
	if n.y < 0.0:
		n = -n   # горизонтальные грани освещаются сверху при любом обходе вершин
	var v: Array[Vector3] = [a, b, c, d]
	for i: int in [0, 1, 2, 0, 2, 3]:
		tool_st.set_normal(n)
		tool_st.set_uv(uv[i] if not uv.is_empty() else Vector2.ZERO)
		tool_st.add_vertex(v[i])


## Дочерний узел Path3D: та же система координат, что у кривой
func _add_mesh(tool_st: SurfaceTool, node_name: String, color: Color, texture: Texture2D = null) -> void:
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.albedo_texture = texture
	mat.roughness = 0.95
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	var mi := MeshInstance3D.new()
	mi.name = node_name
	mi.mesh = tool_st.commit()
	mi.material_override = mat
	path_node.add_child(mi)
