class_name C_CarDraggable extends IDraggable

##################################
## Перетаскивание и посадка машины на полосу (ATTN_28 §28.4, CS2)
##################################
## Аналог C_TrainDraggable, но проще: у машины нет физики и тележек, она только садится на сплайн дороги.
## Над дорогой (коллайдер на слое roads) машина притягивается к оси полосы и смотрит вдоль неё; Q/E меняют сторону движения.
## Над столом тащится свободно, R/F и PageUp/PageDown меняют уровень, Home сбрасывает.
## Бросили на дороге: машина получает on_car_snapped и едет. Бросили мимо: стоит на месте (on_car_unsnapped).

var current_track: Entity = null
var current_curve_point := 0.0
var current_route := 0
var is_snapped_to_road := false
## Смотрит ли машина против хода сплайна (решается при первой посадке и меняется Q/E)
var is_flipped_on_road := false

var rotation_euler := Vector3.ZERO
## Уровень над поверхностью под курсором, в слоях (GlobalSetting.layer_height), пока машина не на дороге
var lift_levels := 0

var _drag_offset := Vector3.ZERO
var _snap_route := -1

## Метка позиции под машиной, как у вагона (C_TrainDraggable): контур на столе или дороге, шеврон на носу,
## цвет меняется, когда машина притянута к полосе
const MARK_SHADER := preload("res://core/visual/materials/shader_drop_marker.gdshader")
const MARK_PAD := 0.3          # контур шире и длиннее кузова
const MARK_DEPTH := 1.2        # толщина объёма проекции
const MARK_TOP := 0.08         # верх объёма над поверхностью, не выше низа колёс

var _mark: MeshInstance3D
var _mark_mat: ShaderMaterial
var _mark_k := 0.0             # 0 над столом, 1 притянута к полосе


func _init() -> void:
	set_process(false)


func _mark_start() -> void:
	if _mark != null:
		return
	var vis := entity.get_comp(C_CarVisual) as C_CarVisual
	var full := vis.body_size if vis != null else C_CarVisual.DEFAULT_SIZE
	var body_size := Vector2(full.x, full.z) + Vector2.ONE * MARK_PAD
	var size := Vector3(body_size.x + 2.0, MARK_DEPTH, body_size.y + 2.0)   # запас под ореол
	_mark_mat = ShaderMaterial.new()
	_mark_mat.shader = MARK_SHADER
	_mark_mat.set_shader_parameter("half_size", size * 0.5)
	_mark_mat.set_shader_parameter("body_half", body_size * 0.5)
	_mark_mat.set_shader_parameter("corner", minf(0.9, body_size.x * 0.3))
	_mark_mat.set_shader_parameter("chevron_back", body_size.y * 0.25)
	var box := BoxMesh.new()
	box.size = size
	_mark = MeshInstance3D.new()
	_mark.name = "DropMarker"
	_mark.mesh = box
	_mark.material_override = _mark_mat
	_mark.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_mark.top_level = true
	_mark.visible = false
	entity.add_child(_mark)
	_mark_k = 0.0
	set_process(true)


func _mark_stop() -> void:
	set_process(false)
	if _mark != null:
		_mark.queue_free()
		_mark = null


func _process(delta: float) -> void:
	if _mark == null or not entity.is_inside_tree():
		return
	var from := entity.global_position + Vector3.UP * 3.0
	var q := PhysicsRayQueryParameters3D.create(from, from + Vector3.DOWN * 500.0,
			Global.active_layers([&"ground", &"roads", &"tracks"]))
	var hit := entity.get_world_3d().direct_space_state.intersect_ray(q)
	var fwd := -entity.global_basis.z
	fwd.y = 0.0
	_mark.visible = not hit.is_empty() and fwd.length_squared() > 0.0001
	if not _mark.visible:
		return
	var top := clampf(entity.global_position.y - hit.position.y - 0.02, 0.03, MARK_TOP)
	_mark.global_transform = Transform3D(Basis.looking_at(fwd.normalized(), Vector3.UP), hit.position + Vector3.UP * (top - MARK_DEPTH * 0.5))
	_mark_k = move_toward(_mark_k, 1.0 if is_snapped_to_road else 0.0, delta * 6.0)
	var c0: Color = Outline.STYLE[Outline.S.HOVER].color
	var c1: Color = Outline.STYLE[Outline.S.GHOST].color
	_mark_mat.set_shader_parameter("col", c0.lerp(c1, _mark_k))
	_mark_mat.set_shader_parameter("snap", _mark_k)


func on_component_removed(t: Script) -> void:
	if t == C_Drag:
		_mark_stop()   # драг отменён без on_drag_ended


func on_drag_started(data: Dictionary) -> void:
	_mark_start()
	is_snapped_to_road = false   # сторону берём по носу, а не из прошлого драга
	current_track = null
	lift_levels = 0
	_drag_offset = Vector3(0.0, 0.15, 0.0)
	# Взяли лежащую или накренённую машину: ставим на колёса, курс сохраняем
	var nose := -entity.global_basis.z
	if entity.global_basis.y.y < 0.99:
		if Vector2(nose.x, nose.z).length() < 0.1:
			nose = entity.global_basis.y   # стояла на носу или корме
		entity.global_basis = Basis(Vector3.UP, atan2(-nose.x, -nose.z))
	rotation_euler = Vector3(0.0, entity.global_rotation.y, 0.0)
	if not bool(data.get("build", false)) and data.has("position"):
		# Захватили существующую машину: не центрируем курсор по её началу координат
		var raw: Vector3 = entity.global_position - data.position
		_drag_offset.x = raw.x
		_drag_offset.z = raw.z
	entity.send_event("on_select_layer", {"enabled": true})
	entity.send_event("on_car_unsnapped", {})   # пока тащим, машина не едет


func on_drag_moved(data: Dictionary) -> void:
	var mouse_pos: Vector3 = data.position
	var collider = data.get("collider")
	if collider != null and collider is CollisionObject3D \
			and collider.collision_layer == Global.active_layers([&"roads"]):
		var road := _find_entity(collider)
		if road != null:
			_snap_to_road(road, mouse_pos)
			return
	_free_move(mouse_pos)


func on_drag_ended(_data: Dictionary) -> void:
	_mark_stop()
	_emit_snap(entity)
	if not is_snapped_to_road:
		entity.send_event("on_car_dropped", {"lift_levels": lift_levels})   # D7: брошена мимо дороги: колёса на стол, а не в воздухе (в драге она парит на 0.15)
	entity.send_event("on_select_layer", {"enabled": false})
	rotation_euler = entity.rotation


## Q и E: на дороге меняют сторону движения, над столом поворачивают. R и F меняют уровень
func on_rotate_input(data: Dictionary) -> void:
	if data.axis == "x":
		lift_levels = maxi(0, lift_levels + int(signf(data.amount)))
		return
	if data.axis != "y":
		return
	if is_snapped_to_road:
		is_flipped_on_road = not is_flipped_on_road
		return
	rotation_euler.y += deg_to_rad(data.amount)
	entity.global_basis = Basis.from_euler(rotation_euler)


## Shift+R/F и PageUp/PageDown: уровень ±5 (ElevationInput)
func on_elevation_input(data: Dictionary) -> void:
	lift_levels = maxi(0, lift_levels + int(data.get("levels", 0)))


## Home в драге: без поворота и на нулевом уровне
func on_drag_reset(_data: Dictionary) -> void:
	rotation_euler = Vector3.ZERO
	lift_levels = 0
	entity.global_basis = Basis.IDENTITY
	is_flipped_on_road = false


# ==========================================
# Клонирование призрака в настоящий объект (BuildTool)
# ==========================================

## Призрак передаёт состояние настоящей машине: поворот и посадку на полосу
func on_clone_state_to(data: Dictionary) -> void:
	var target: Entity = data.target
	target.send_event("on_receive_draggable_state", {"global_transform": target.global_transform})
	_emit_snap(target)


func on_receive_draggable_state(data: Dictionary) -> void:
	if data.has("global_transform"):
		entity.global_transform = data.global_transform


# ==========================================
# Посадка
# ==========================================

func _snap_to_road(road: Entity, world_mouse: Vector3) -> void:
	var pc := road.get_comp(C_Path) as C_Path
	if pc == null or pc.path_node == null or pc.curve == null:
		_free_move(world_mouse)
		return
	var local := pc.path_node.to_local(world_mouse)
	current_route = pc.route_at(local)
	var curve := pc.curve_of(current_route)
	current_curve_point = curve.get_closest_offset(local)
	var t := curve.sample_baked_with_rotation(current_curve_point)
	var point := pc.path_node.to_global(t.origin)
	var forward := (pc.path_node.global_basis * -t.basis.z).normalized()

	# Сторону движения выбираем при первой посадке на этот маршрут по тому, куда смотрит машина
	if not is_snapped_to_road or current_track != road or _snap_route != current_route:
		is_flipped_on_road = (-entity.global_basis.z).dot(forward) < 0.0
	if is_flipped_on_road:
		forward = -forward

	entity.global_position = point + Vector3.UP * pc.head_height()
	if absf(forward.dot(Vector3.UP)) < 0.99:
		entity.global_transform.basis = Basis.looking_at(forward, Vector3.UP)
	current_track = road
	_snap_route = current_route
	is_snapped_to_road = true


func _free_move(world_mouse: Vector3) -> void:
	is_snapped_to_road = false
	current_track = null
	var T: float = Global.settings.layer_height
	entity.transform.origin = world_mouse + _drag_offset + Vector3(0.0, lift_levels * T, 0.0)
	is_snapped_to_road = false
	current_track = null


## Говорит машине target, что она посажена на полосу (если сейчас над дорогой)
func _emit_snap(target: Entity) -> void:
	if not is_snapped_to_road or current_track == null or not is_instance_valid(current_track):
		return
	target.send_event("on_car_snapped", {
		"track": current_track,
		"route": current_route,
		"offset": current_curve_point,
		"world_dir": -entity.global_basis.z,
	})


func _find_entity(node: Node) -> Entity:
	var current := node
	while current != null:
		if current is Entity:
			return current
		current = current.get_parent()
	return null
