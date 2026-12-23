class_name TunnelView extends Node3D

# XX claude-terra ATTN_31 TM8 (новый файл)
###################################
## Проход сквозь поле высот (ATTN_31 TM8). Объёмы это порталы и траки с флагом U: внутри них шейдер поля не рисует
## поверхность (вершины и коллизия не меняются). Под траком в холме без листов строится облицовка: стенки по склону и свод,
## с затемнением в глубину. Изменения проверяются по таймеру: траки и порталы двигают без общего сигнала.
###################################

const PORTAL_GROUP := &"tunnel_portals"
## Столько отрезков принимает шейдер (tun_a, tun_b в field_surface.gdshader)
const MAX_SEGMENTS := 96
const PERIOD := 0.25
const SAMPLE_STEP := 0.5
## Насколько проём портала выступает из его лицевой плоскости, ю
const PORTAL_FRONT := 0.6
## Яркость облицовки у входа и в глубине; на такой длине темнеет, ю
const LIGHT := 0.32
const DARK := 0.03
const FADE := 4.0

var field: TerrainField
var view: FieldView

var _lining: MeshInstance3D
var _wait := 0.0
var _rev := 0
var _sig := 0


func bind(f: TerrainField, v: FieldView) -> void:
	field = f
	view = v
	field.changed.connect(func(_keys: Array) -> void: _rev += 1)
	_lining = MeshInstance3D.new()
	_lining.name = "TunnelLining"
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.vertex_color_use_as_albedo = true
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	_lining.material_override = mat
	add_child(_lining)


func _process(delta: float) -> void:
	_wait -= delta
	if field == null or _wait > 0.0:
		return
	_wait = PERIOD
	refresh()


func refresh() -> void:
	var tracks := _tracks()
	var portals := _portals()
	var sig := hash([tracks, portals, _rev])
	if sig == _sig:
		return
	_sig = sig
	var a := PackedVector4Array()
	var b := PackedVector4Array()
	for p: Array in portals:
		_push(a, b, p[0], p[1], p[2], p[3])
	var verts := PackedVector3Array()
	var colors := PackedColorArray()
	var roofed := func(x: float, z: float, y: float) -> bool:
		return field.floor_at(roundi(x / TerrainField.STEP), roundi(z / TerrainField.STEP)) > y + 0.05
	for t: Array in tracks:
		var line := simplify(t[0], 0.1)
		for i in line.size() - 1:
			_push(a, b, line[i], line[i + 1], t[1], t[2])
		if not field.is_empty():
			lining(t[0], float(t[1]) + 0.02, t[2], Callable(field, "ground_top"), roofed, verts, colors)
	view.set_tunnels(a, b)
	var mesh: ArrayMesh = null
	if not verts.is_empty():
		var arr: Array = []
		arr.resize(Mesh.ARRAY_MAX)
		arr[Mesh.ARRAY_VERTEX] = verts
		arr[Mesh.ARRAY_COLOR] = colors
		mesh = ArrayMesh.new()
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	_lining.mesh = mesh


static func _push(a: PackedVector4Array, b: PackedVector4Array, from: Vector3, to: Vector3, hw: float, h: float) -> void:
	if a.size() >= MAX_SEGMENTS:
		return
	a.append(Vector4(from.x, from.y, from.z, hw))
	b.append(Vector4(to.x, to.y, to.z, h))


## [точки оси, полуширина, высота] каждого поставленного трака с флагом U
func _tracks() -> Array:
	var res: Array = []
	var h: float = Global.settings.get_track_height() + float(Global.settings.tunnel_clearance)
	for e in TGM.get_tracks():
		var path := e.get_comp(C_Path) as C_Path
		if path == null or not e.has_comp(C_Tunnel) or e.has_comp(C_Ghost):
			continue
		var line := PackedVector3Array()
		for s: Dictionary in path.ballast_samples(SAMPLE_STEP):
			var m: Vector2 = ((s["l"] as Vector2) + (s["r"] as Vector2)) * 0.5
			line.append(Vector3(m.x, float(s["y"]), m.y))
		if line.size() >= 2:
			res.append([line, path.bed_half_width() + float(Global.settings.terrain_cut_margin), h])
	return res


## [начало, конец, полуширина, высота] проёма каждого поставленного портала
func _portals() -> Array:
	var res: Array = []
	for n in get_tree().get_nodes_in_group(PORTAL_GROUP):
		var e := n as Entity
		if e == null or e.is_queued_for_deletion() or e.has_comp(C_Ghost):
			continue
		var p := e.get_comp(C_TunnelPortal) as C_TunnelPortal
		if p == null or p.body == null:
			continue
		var xf := p.body.global_transform
		var shift := p.anchor_shift()
		res.append([xf * Vector3(0.0, 0.0, shift + PORTAL_FRONT), xf * Vector3(0.0, 0.0, shift - float(p.depth)),
				p.opening_width() * 0.5, p.opening_height()])
	return res


## Ломаная с отклонением от исходной не больше tol
static func simplify(line: PackedVector3Array, tol: float) -> PackedVector3Array:
	var res := PackedVector3Array()
	if line.size() < 2:
		return res
	var start := 0
	res.append(line[0])
	for end in range(2, line.size()):
		for k in range(start + 1, end):
			if line[k].distance_to(Geometry3D.get_closest_point_to_segment(line[k], line[start], line[end])) > tol:
				start = end - 1
				res.append(line[start])
				break
	res.append(line[line.size() - 1])
	return res


## Треугольники облицовки вдоль оси line. top(x, z) -> верх поля (-INF: поля нет), roofed(x, z, y): трак идёт под крышей листа
## (там стенки дают сами листы). Стенка не выше поверхности поля; свод только там, где поле выше него с обеих сторон
static func lining(line: PackedVector3Array, hw: float, h: float, top: Callable, roofed: Callable,
		verts: PackedVector3Array, colors: PackedColorArray) -> void:
	var n := line.size()
	if n < 2:
		return
	var left := PackedVector3Array()
	var right := PackedVector3Array()
	var tl := PackedFloat32Array()   # высота стенки над низом, 0: стенки нет
	var th := PackedFloat32Array()
	for i in n:
		var d := line[mini(i + 1, n - 1)] - line[maxi(i - 1, 0)]
		var side := Vector3(-d.z, 0.0, d.x).normalized() * hw
		var under := bool(roofed.call(line[i].x, line[i].z, line[i].y))
		for s: float in [1.0, -1.0]:
			var p := line[i] + side * s
			var y := float(top.call(p.x, p.z))
			var wall := 0.0 if under or y == -INF else clampf(y - line[i].y, 0.0, h)
			if s > 0.0:
				left.append(p)
				tl.append(wall)
			else:
				right.append(p)
				th.append(wall)
	# расстояние до ближайшего места без свода: по нему темнеет
	var depth := PackedFloat32Array()
	depth.resize(n)
	for i in n:
		depth[i] = FADE if (tl[i] >= h - 0.01 and th[i] >= h - 0.01 and i > 0 and i < n - 1) else 0.0
	for i in range(1, n):
		depth[i] = minf(depth[i], depth[i - 1] + line[i].distance_to(line[i - 1]))
	for i in range(n - 2, -1, -1):
		depth[i] = minf(depth[i], depth[i + 1] + line[i].distance_to(line[i + 1]))
	for i in n - 1:
		var j := i + 1
		var ci := _shade(depth[i])
		var cj := _shade(depth[j])
		for pair: Array in [[left, tl], [right, th]]:
			var p: PackedVector3Array = pair[0]
			var t: PackedFloat32Array = pair[1]
			if t[i] > 0.05 or t[j] > 0.05:
				_quad(verts, colors, p[i], p[j], p[j] + Vector3.UP * t[j], p[i] + Vector3.UP * t[i], ci, cj)
		if minf(minf(tl[i], tl[j]), minf(th[i], th[j])) >= h - 0.01:
			var up := Vector3.UP * h
			_quad(verts, colors, left[i] + up, left[j] + up, right[j] + up, right[i] + up, ci, cj)


static func _shade(dist: float) -> Color:
	var v := lerpf(LIGHT, DARK, clampf(dist / FADE, 0.0, 1.0))
	return Color(v, v * 0.96, v * 0.9)


## a, d у начала отрезка (цвет ci), b, c у конца (cj)
static func _quad(verts: PackedVector3Array, colors: PackedColorArray, a: Vector3, b: Vector3, c: Vector3, d: Vector3, ci: Color, cj: Color) -> void:
	for v: Vector3 in [a, b, c, a, c, d]:
		verts.append(v)
	for col: Color in [ci, cj, cj, ci, cj, ci]:
		colors.append(col)
