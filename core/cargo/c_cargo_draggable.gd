class_name C_CargoDraggable extends IDraggable

## Перетаскивание груза: над кузовом с ролью cargo_bed груз ложится в него, мимо падает свободным телом. Q/E поворот, R/F высота

var _yaw := 0.0
var _lift := 0
var _bed: Dictionary = {}      # {car, local} под курсором


func _cargo() -> C_Cargo:
	return entity.get_comp(C_Cargo) as C_Cargo


func on_drag_started(_data: Dictionary) -> void:
	_yaw = entity.global_basis.get_euler().y
	_lift = 0
	_bed = {}
	var c := _cargo()
	if c != null:
		c.carry()


func on_drag_moved(data: Dictionary) -> void:
	var c := _cargo()
	var cam := get_viewport().get_camera_3d()
	if c == null:
		return
	_bed = {}
	if cam != null:
		var mouse := get_viewport().get_mouse_position()
		_bed = C_Cargo.find_bed(get_tree(), cam.project_ray_origin(mouse), cam.project_ray_normal(mouse), c.size(), _yaw, c)
	if not _bed.is_empty():
		entity.global_transform = (_bed.car as Entity).global_transform * (_bed.local as Transform3D)
		return
	var pos: Vector3 = data.position
	entity.global_transform = Transform3D(Basis(Vector3.UP, _yaw), pos + Vector3.UP * (0.2 + _lift * Global.settings.layer_height))


func on_drag_ended(_data: Dictionary) -> void:
	_drop(entity, _bed)
	_bed = {}


static func _drop(target: Entity, bed: Dictionary) -> void:
	var c := target.get_comp(C_Cargo) as C_Cargo
	if c == null:
		return
	if not bed.is_empty() and is_instance_valid(bed.car):
		c.load_to(bed.car, bed.local)
	else:
		c.release()


func on_rotate_input(data: Dictionary) -> void:
	if data.axis == "y":
		_yaw += deg_to_rad(data.amount)
		entity.global_basis = Basis(Vector3.UP, _yaw)
	elif data.axis == "x":
		_lift = maxi(0, _lift + int(signf(data.amount)))


func on_elevation_input(data: Dictionary) -> void:
	_lift = maxi(0, _lift + int(data.get("levels", 0)))


func on_drag_reset(_data: Dictionary) -> void:
	_yaw = 0.0
	_lift = 0
	entity.global_basis = Basis.IDENTITY


## Из призрака Build в настоящий груз
func on_clone_state_to(data: Dictionary) -> void:
	var target: Entity = data.target
	target.global_transform = entity.global_transform
	if not _bed.is_empty():
		_drop(target, _bed)
