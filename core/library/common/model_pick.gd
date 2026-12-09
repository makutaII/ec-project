class_name ModelPick extends RefCounted

# XX claude-library (новый файл)
########################
## ModelPick. Луч камеры в точку модели без движка кисти (ATTN_22, этап I7a)
########################
## Режим «Надписи» ставит узлы Decal по точке на модели. Раньше луч и опорный меш брались у PaintEngine (карта кисти), поэтому
## надписи были доступны только моделям с UV2 без перекрытий и только внутри режима «Кисть». ModelPick делает то же без карты:
## треугольники всех видимых мешей модели, ближайшее попадание, результат в пространстве опорного меша (target), как у движка.
## Опорный меш выбирается по тому же правилу, что у PaintEngine (больше всего вершин; среди мешей с UV2, если они есть, иначе среди
## всех), поэтому записи надписей, поставленные при старой схеме (mesh = имя опорного меша движка, pos и n в его пространстве),
## остаются верными. UV2, запекание и поток не нужны: строится сразу.

var target: MeshInstance3D         ## опорный меш: пространство pos и n записей надписей
var is_built := false              ## есть хотя бы один меш с треугольниками
var meshes: Array[MeshInstance3D] = []   ## меши, по которым идёт луч

var _parts: Array = []             # [{mi, tri, to_root}]: to_root это поза меша в пространстве опорного меша (по позе покоя)


## Строит ModelPick по мешам модели (Library: screen.body_meshes()). Без пригодных мешей is_built = false
static func make(source: Array) -> ModelPick:
	var p := ModelPick.new()
	p._setup(source)
	return p


## Число вершин меша (по всем поверхностям): основа выбора опорного меша, как у PaintBake.collect
static func vertex_count(mesh: Mesh) -> int:
	var n := 0
	if mesh == null:
		return 0
	for si in mesh.get_surface_count():
		var v: Variant = mesh.surface_get_arrays(si)[Mesh.ARRAY_VERTEX]
		if v is PackedVector3Array:
			n += (v as PackedVector3Array).size()
	return n


## Индекс опорного меша в списке: больше всего вершин, при равенстве первый (как PaintBake.seed_index). -1 для пустого списка
static func seed_of(list: Array) -> int:
	var best := -1
	var best_n := -1
	for i in list.size():
		var n := vertex_count((list[i] as MeshInstance3D).mesh)
		if n > best_n:
			best = i
			best_n = n
	return best


func _setup(source: Array) -> void:
	var list: Array[MeshInstance3D] = []
	for m in source:
		if m is MeshInstance3D and is_instance_valid(m):
			var mi := m as MeshInstance3D
			if mi.mesh != null and mi.mesh.get_surface_count() > 0:
				list.append(mi)
	if list.is_empty():
		return
	var pool: Array = PaintEngine.candidates(list)
	if pool.is_empty():
		pool = list
	target = pool[seed_of(pool)]
	var inv := Transform3D.IDENTITY
	var posed := target.is_inside_tree()
	if posed:
		inv = target.global_transform.affine_inverse()
	for mi in list:
		var tri := mi.mesh.generate_triangle_mesh()
		if tri == null:
			continue
		var xf := Transform3D.IDENTITY
		if posed and mi.is_inside_tree():
			xf = inv * mi.global_transform
		_parts.append({"mi": mi, "tri": tri, "to_root": xf})
		meshes.append(mi)
	is_built = not _parts.is_empty() and target != null


## Луч камеры в точку мыши: ближайшее попадание среди видимых мешей. {position, normal, mesh} в пространстве опорного меша или {}
func raycast(camera: Camera3D, mouse: Vector2) -> Dictionary:
	if not is_built or target == null or not is_instance_valid(target) or camera == null:
		return {}
	var from := camera.project_ray_origin(mouse)
	var dir := camera.project_ray_normal(mouse)
	var best_d := INF
	var best_hit: Dictionary = {}
	var best_part: Dictionary = {}
	for part in _parts:
		var mi := part["mi"] as MeshInstance3D
		if not is_instance_valid(mi) or not mi.is_visible_in_tree():
			continue
		var d := _ray_dist(part["tri"] as TriangleMesh, mi, from, dir)
		if d.is_empty() or float(d["dist"]) >= best_d:
			continue
		best_d = d["dist"]
		best_hit = d
		best_part = part
	if best_hit.is_empty():
		return {}
	var to_root: Transform3D = best_part["to_root"]
	var n := (to_root.basis.inverse().transposed() * (best_hit["normal"] as Vector3)).normalized()
	return {"position": to_root * (best_hit["position"] as Vector3), "normal": n, "mesh": best_part["mi"]}


## Попадание луча в меш: {position, normal} в локальных координатах меша и dist до точки в мире; {} при промахе
func _ray_dist(tri: TriangleMesh, mi: MeshInstance3D, from: Vector3, dir: Vector3) -> Dictionary:
	var xf := mi.global_transform
	var inv := xf.affine_inverse()
	var h := tri.intersect_ray(inv * from, (inv.basis * dir).normalized())
	if h.is_empty():
		return {}
	h["dist"] = from.distance_to(xf * (h["position"] as Vector3))
	return h
