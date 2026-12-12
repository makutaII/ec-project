class_name C_CouplerVisual extends ICapability

## Процедурная сцепка вагона (ATTN_24 §24.15). Бокс на торце, рычаг на шарнире внутри кузова, на конце рычага головка-цилиндр.
## Рисуется кодом из CouplerVisualConfig (WagonConfig.coupler_visual), общие меши и материал у всех вагонов с одинаковым конфигом.
## Нагрузка: на вагон 12 узлов, 6 мешей (общие меши и материал, около 130 треугольников), расчёт не чаще 30 раз в секунду
## и только у сцепленной пары, которая движется или ещё не дошла до цели; стоящий состав и расцепленные рычаги не считаются.
## Чисто визуальная: физику сцепки (C_Coupler) не трогает и ничего не сохраняет.
##
## Зачем. Кузов стоит на хорде между тележками, на радиусе оси соседних вагонов расходятся, и головки с жёсткой сцепкой не
## совпадают. Рычаг вращается вокруг шарнира (как настоящая сцепка на оси крепления) и выдвигается по оси внутрь или наружу
## (наша хитрость), чтобы головки встретились в общей точке: середине между центрами головок в покое. Каждый вагон считает её
## сам из своих данных и данных партнёра, поэтому оба рычага приходят в одну точку без обмена состоянием.
## Допуски (CouplerVisualConfig): предельный угол, наклон, ход внутрь и наружу, дальность встречи. За допуском головки не
## доходят друг до друга: это допустимый люфт, а не ошибка.
## На торце без сцепки или с вечной сцепкой (FIXED) головки нет. Рычаги тянутся друг к другу только при сцеплении (Link.coupled), иначе стоят в покое. Меш с ролью coupler_f и coupler_r
## в модели прячется (если это меш; пустышку-точку не трогаем). Вдали (ярус детализации C_TrainVisual) позы не обновляются.

class End extends RefCounted:
	var end: int
	var group: Node3D       # группа торца под корнем модели
	var arm: Node3D         # шарнир: поворот
	var slider: Node3D      # ход по оси рычага
	var head0: Vector3      # центр головки в покое, система корня модели
	var dir0: Vector3       # наружу вдоль вагона
	var pivot: Vector3      # шарнир
	var pose := Vector3.ZERO
	var settled := false    # поза дошла до цели при положении вагонов last_mine и last_theirs
	var last_other: C_Coupler
	var last_mine := Transform3D.IDENTITY
	var last_theirs := Transform3D.IDENTITY

## Из паспорта (CouplerSetting)
var config: CouplerVisualConfig
var ends: Array = [null, null]   # [FRONT, REAR] -> End или null (нет сцепки на торце)

var _root: Node3D
var _cpl: C_Coupler
var _tv: C_TrainVisual
var _near := true
var _swing := 0.0
var _pitch := 0.0
var _acc := randf() * UPDATE_PERIOD

## Обновление поз не чаще UPDATE_HZ раз в секунду: плавность даёт сглаживание, на глаз разницы с каждым кадром нет
const UPDATE_HZ := 30.0
const UPDATE_PERIOD := 1.0 / UPDATE_HZ

static var _meshes := {}      # shape_key -> {"head": Mesh, "lever": Mesh, "box": Mesh}
static var _materials := {}   # color html -> Material


func _init() -> void:
	set_process(false)


func on_entity_ready() -> void:
	var vis := get_comp(C_Visual) as C_Visual
	_cpl = get_comp(C_Coupler) as C_Coupler
	if config == null or vis == null or vis.instance == null or _cpl == null:
		return
	_root = (vis.mesh_nodes[0] if not vis.mesh_nodes.is_empty() else vis.instance) as Node3D
	if _root == null:
		return
	_swing = deg_to_rad(config.swing_max_deg)
	_pitch = deg_to_rad(config.pitch_max_deg)
	for end in [C_Coupler.FRONT, C_Coupler.REAR]:
		# Вечная сцепка (сочленённый блок) это жёсткая тяга: процедурная головка не нужна
		var t := _cpl.type_front if end == C_Coupler.FRONT else _cpl.type_rear
		if _cpl.can_couple(end) and t != C_Coupler.FIXED:
			ends[end] = _build_end(vis, end)
	_tv = vis as C_TrainVisual
	if _tv != null:
		_near = _tv.detail_near
		if not _tv.detail_changed.is_connected(_on_detail):
			_tv.detail_changed.connect(_on_detail)
	set_process(not has_comp(C_Ghost))


func _on_detail(near: bool) -> void:
	_near = near


## Центр головки торца в покое, мировые координаты. Vector3.INF: у торца нет процедурной сцепки
func rest_head_world(end: int) -> Vector3:
	var e := ends[end] as End
	if e == null or _root == null or not is_instance_valid(_root):
		return Vector3.INF
	return _root.global_transform * e.head0


func _process(delta: float) -> void:
	if not _near or _root == null:
		return
	# Не каждый кадр: частота обновления UPDATE_HZ, у вагонов фаза разная (нагрузка не копится в одном кадре)
	_acc += delta
	if _acc < UPDATE_PERIOD:
		return
	var k := 1.0 - exp(-config.follow_speed * _acc)
	_acc = 0.0
	for e in ends:
		if e != null:
			_update_end(e, k)


## Один торец: цель по сцепке, шаг позы. Покой без сцепки и сцепленная пара, которая не двигалась и уже на месте: ничего не считаем
func _update_end(e: End, k: float) -> void:
	var l: C_Coupler.Link = _cpl.links[e.end]
	var other: C_Coupler = null
	if l != null and l.coupled:
		other = l.other(_cpl)
		if other != null and (other.entity == null or not is_instance_valid(other.entity)):
			other = null
	if other == null:
		e.last_other = null
		if e.pose != Vector3.ZERO:
			e.pose = e.pose.lerp(Vector3.ZERO, k)
			if e.pose.length() < 0.0005:
				e.pose = Vector3.ZERO
			_apply(e)
		return
	var oend: int = l.b_end if l.a == _cpl else l.a_end
	var my_xf := _root.global_transform
	var their_xf := _partner_xform(other)
	if e.settled and other == e.last_other and my_xf == e.last_mine and their_xf == e.last_theirs:
		return
	e.last_other = other
	e.last_mine = my_xf
	e.last_theirs = their_xf
	var target := _target_pose(e, my_xf, other, oend)
	e.pose = e.pose.lerp(target, k)
	if e.pose.distance_to(target) < 0.0005:
		e.pose = target
		e.settled = true
	else:
		e.settled = false
	_apply(e)


## Общая точка встречи и поза рычага к ней; головки дальше meet_range в покое: рычаг в покое
func _target_pose(e: End, my_xf: Transform3D, other: C_Coupler, oend: int) -> Vector3:
	var mine := my_xf * e.head0
	var theirs := _partner_head(other, oend, mine.y)
	if mine.distance_to(theirs) > config.meet_range:
		return Vector3.ZERO
	var meet := my_xf.affine_inverse() * ((mine + theirs) * 0.5)
	return CouplerArm.solve(e.pivot, e.dir0, config.arm_length, meet, _swing, _pitch, config.slide_in, config.slide_out)


## Положение корня модели партнёра (у партнёра без процедурной сцепки: его тела, подвеска на кэш не влияет)
func _partner_xform(other: C_Coupler) -> Transform3D:
	var pv := other.get_comp(C_CouplerVisual) as C_CouplerVisual
	if pv != null and pv._root != null and is_instance_valid(pv._root):
		return pv._root.global_transform
	return other.entity.global_transform


## Центр головки партнёра в покое. У партнёра без процедурной сцепки берём точку торца по паспорту на высоте нашей головки
func _partner_head(other: C_Coupler, oend: int, my_y: float) -> Vector3:
	var pv := other.get_comp(C_CouplerVisual) as C_CouplerVisual
	if pv != null:
		var h := pv.rest_head_world(oend)
		if h.is_finite():
			return h
	var z := -other.offset_z if oend == C_Coupler.FRONT else other.offset_z
	var p := other.entity.global_transform * Vector3(0.0, 0.0, z)
	p.y = my_y
	return p


func _apply(e: End) -> void:
	e.arm.transform = Transform3D(CouplerArm.basis_of(e.dir0, e.pose), e.pivot)
	e.slider.position = Vector3(0.0, 0.0, -e.pose.z)


# ==========================================
# СБОРКА
# ==========================================

func _build_end(vis: C_Visual, end: int) -> End:
	var sign_z := -1.0 if end == C_Coupler.FRONT else 1.0
	var e := End.new()
	e.end = end
	e.dir0 = Vector3(0.0, 0.0, sign_z)
	e.head0 = Vector3(0.0, config.head_dy, sign_z * _cpl.offset_z)
	var role: StringName = &"coupler_f" if end == C_Coupler.FRONT else &"coupler_r"
	if vis.parts != null:
		var found := vis.parts.find_all(role, [], &"Node3D")
		if not found.is_empty():
			var a := found[0] as Node3D
			if _root.is_ancestor_of(a):
				var p := ModelRig.xform_in(a, _root).origin
				e.head0 = Vector3(p.x, p.y + config.head_dy, p.z)
			if a is MeshInstance3D:
				a.visible = false   # прежний меш сцепки из модели
	e.pivot = e.head0 - e.dir0 * config.arm_length
	var m := _shared_meshes()
	var mat := _material()
	e.group = Node3D.new()
	e.group.name = "CouplerVisual_" + ("f" if end == C_Coupler.FRONT else "r")
	_root.add_child(e.group)
	# Бокс: неподвижная коробка, наружная грань на box_out от точки сцепки
	var box := _part(m["box"], mat)
	box.position = e.head0 - e.dir0 * (config.box_out + config.box_size.z * 0.5)
	e.group.add_child(box)
	# Рычаг: шарнир, ход, клин и головка
	e.arm = Node3D.new()
	e.arm.name = "Arm"
	e.arm.transform = Transform3D(CouplerArm.basis_of(e.dir0, Vector3.ZERO), e.pivot)
	e.group.add_child(e.arm)
	e.slider = Node3D.new()
	e.slider.name = "Slide"
	e.arm.add_child(e.slider)
	e.slider.add_child(_part(m["lever"], mat))
	var head := _part(m["head"], mat)
	head.position = Vector3(0.0, 0.0, -config.arm_length)
	e.slider.add_child(head)
	return e


func _part(mesh: Mesh, mat: Material) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	if config.visible_range > 0.0:
		mi.visibility_range_end = config.visible_range   # издалека деталь не рисуется (мелочь, экономит вызовы отрисовки)
	return mi


func _material() -> Material:
	var key := config.color.to_html()
	if not _materials.has(key):
		var mat := StandardMaterial3D.new()
		mat.albedo_color = config.color
		mat.roughness = 0.55
		mat.metallic = 0.2
		mat.cull_mode = BaseMaterial3D.CULL_DISABLED
		_materials[key] = mat
	return _materials[key]


func _shared_meshes() -> Dictionary:
	var key := config.shape_key()
	if _meshes.has(key):
		return _meshes[key]
	var head := CylinderMesh.new()
	head.top_radius = config.head_radius
	head.bottom_radius = config.head_radius
	head.height = config.head_height
	head.radial_segments = 10
	head.rings = 1
	var box := BoxMesh.new()
	box.size = config.box_size
	var d := {"head": head, "lever": _lever_mesh(), "box": box}
	_meshes[key] = d
	return d


## Клин рычага: узкий у головки (z = -arm_length), широкий у шарнира, хвост до +tail
func _lever_mesh() -> Mesh:
	var wh := config.lever_width_head * 0.5
	var wr := config.lever_width_root * 0.5
	var t := config.lever_thickness * 0.5
	var zf := -config.arm_length
	var zb := config.tail
	var top: Array[Vector3] = [Vector3(-wh, t, zf), Vector3(wh, t, zf), Vector3(wr, t, zb), Vector3(-wr, t, zb)]
	var bot: Array[Vector3] = [Vector3(-wh, -t, zf), Vector3(wh, -t, zf), Vector3(wr, -t, zb), Vector3(-wr, -t, zb)]
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	_quad(st, top[0], top[1], top[2], top[3])
	_quad(st, bot[3], bot[2], bot[1], bot[0])
	_quad(st, top[1], top[0], bot[0], bot[1])   # у головки
	_quad(st, top[3], top[2], bot[2], bot[3])   # у хвоста
	_quad(st, top[2], top[1], bot[1], bot[2])   # правый бок
	_quad(st, top[0], top[3], bot[3], bot[0])   # левый бок
	st.generate_normals()
	return st.commit()


static func _quad(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, d: Vector3) -> void:
	for v in [a, b, c, a, c, d]:
		st.add_vertex(v)
