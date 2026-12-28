class_name C_CarVisual extends C_Visual

###########################
## Кузов и колёса машины (ATTN_28 §28.4, CS2)
###########################
## Модель машины это сцена из паспорта (CarConfig.scene): корень RigidBody3D с коллизией-коробкой (образец data/models/cars/car_test.tscn),
## начало координат на поверхности дороги между колёсами, вперёд -Z. Габариты машины берутся из этой коробки (body_size), цвет задаёт
## вариант объекта. Базовый C_Visual даёт подсветку состояний (ghost, selected, hovered, blocked) по mesh_nodes.
## Выбор мышью: Area3D на слое cars. Пока машину тащат или она призрак, слой снят (on_select_layer), чтобы луч видел дорогу под ней.

## Габариты (ширина, высота, длина), ю, если у сцены нет коробки коллизии
const DEFAULT_SIZE := Vector3(2.2, 1.8, 5.0)
## Радиус колеса, если у узла wheel_<n> нет ни extras, ни меша
const DEFAULT_WHEEL_RADIUS := 0.45

var pick_area: Area3D
## Габариты кузова по коллизии сцены: x ширина, y высота, z длина
var body_size := DEFAULT_SIZE
## Открытый кузов (узел с ролью cargo_bed): рамка в системе машины, верх это пол. size = 0: кузова нет
var bed := AABB()

var _cfg: CarConfig
var wheels: CarWheels              # колёса по ролям wheel_<n>
var _last_pos := Vector3.INF       # замер руления: где и куда смотрел кузов в прошлый физический кадр
var _last_yaw := 0.0


## Размер первой коробки коллизии модели (кроме области выбора)
static func size_of(model: Node3D) -> Vector3:
	if model != null:
		for node in model.find_children("*", "CollisionShape3D", true, false):
			var cs := node as CollisionShape3D
			if not cs.get_parent() is Area3D and cs.shape is BoxShape3D:
				return (cs.shape as BoxShape3D).size
	return DEFAULT_SIZE


func on_added() -> void:
	_cfg = CarConfig.from_entity(entity)
	if _cfg == null:
		push_error("C_CarVisual: в паспорте (C_Identity.object_config) нет CarConfig")
		_cfg = CarConfig.new()
	if scene == null:
		push_error("C_CarVisual: в CarConfig не задана сцена машины (%s)" % entity.name)
		return
	super.on_added()


## XX claude-car D7: ведущие колёса крутятся от мотора, а не от продвижения кузова (упёршаяся машина буксует)
func _process(delta: float) -> void:
	if wheels == null or wheels.is_empty():
		return
	var veh := entity.get_comp(C_RoadVehicle) as C_RoadVehicle
	if veh != null:
		wheels.spin(delta, veh.wheel_speed(), veh.roll_speed())
	else:
		var trailer := entity.get_comp(C_Trailer) as C_Trailer
		if trailer != null:
			wheels.spin(delta, trailer.speed, trailer.speed)
	wheels.apply()


## Руление по повороту кузова на пройденный путь: в физическом кадре, там же, где машина двигается
func _physics_process(delta: float) -> void:
	if wheels == null or wheels.is_empty():
		return
	if entity.has_comp(C_Drag) or entity.has_comp(C_Ghost):
		wheels.reset_steer()
		_last_pos = Vector3.INF
		return
	var veh := entity.get_comp(C_RoadVehicle) as C_RoadVehicle
	if veh != null and veh.mode == C_RoadVehicle.Mode.FREE:
		wheels.relax_steer(delta)
		_last_pos = Vector3.INF
		return
	var fwd := -entity.global_basis.z
	var yaw := atan2(-fwd.x, -fwd.z)   # растёт при повороте влево
	var pos := entity.global_position
	if _last_pos != Vector3.INF:
		var turned := angle_difference(_last_yaw, yaw)
		if veh != null and veh.is_reversing():
			turned = -turned   # задом кузов поворачивает в другую сторону при том же руле
		wheels.steer_sample(delta, turned, Vector2(pos.x - _last_pos.x, pos.z - _last_pos.z).length())
	_last_pos = pos
	_last_yaw = yaw


func _on_instance_ready() -> void:
	body_size = size_of(instance)
	if pick_area == null:
		_make_scene_pick_area()   # у сцены своей области выбора нет: строим по меши
	on_select_layer({"enabled": entity.has_comp(C_Ghost)})
	wheels = CarWheels.build(parts, instance, DEFAULT_WHEEL_RADIUS)
	var floor_node := parts.meta_roles().get("cargo_bed") as MeshInstance3D
	if floor_node != null and floor_node.mesh != null:
		bed = _relative_xf(floor_node) * floor_node.mesh.get_aabb()
		add_to_group(&"cargo_beds")


## Область выбора мышью по общей рамке мешей сцены (в координатах инстанса; дерево сцены ещё может быть вне дерева игры)
func _make_scene_pick_area() -> void:
	var box := AABB()
	var first := true
	for m in mesh_nodes:
		if m.mesh == null:
			continue
		var ab := _relative_xf(m) * m.mesh.get_aabb()
		box = ab if first else box.merge(ab)
		first = false
	if first:
		box = AABB(Vector3(-body_size.x * 0.5, 0.0, -body_size.z * 0.5), body_size)
	pick_area = Area3D.new()
	pick_area.name = "CarPick"
	pick_area.collision_layer = Global.active_layers([&"cars"])
	pick_area.collision_mask = 0
	pick_area.monitoring = false
	var shape := CollisionShape3D.new()
	var bs := BoxShape3D.new()
	bs.size = box.size
	shape.shape = bs
	shape.position = box.get_center()
	pick_area.add_child(shape)
	instance.add_child(pick_area)


## Точка с ролью role в осях машины (центр меша или сама пустышка), без неё fallback
func point(role: String, fallback: Vector3) -> Vector3:
	var node := parts.meta_roles().get(role) as Node3D if parts != null else null
	if node == null:
		return fallback
	var mi := node as MeshInstance3D
	return _relative_xf(node) * (mi.mesh.get_aabb().get_center() if mi != null and mi.mesh != null else Vector3.ZERO)


## Преобразование узла относительно корня инстанса по цепочке родителей (без глобальных координат)
func _relative_xf(n: Node3D) -> Transform3D:
	var xf := Transform3D.IDENTITY
	var cur: Node = n
	while cur != null and cur != instance:
		if cur is Node3D:
			xf = (cur as Node3D).transform * xf
		cur = cur.get_parent()
	return xf


## ⚡ Драг и призрак снимают слой выбора, чтобы курсор видел дорогу под машиной
func on_select_layer(data: Dictionary) -> void:
	if pick_area == null:
		return
	pick_area.collision_layer = 0 if bool(data.get("enabled", false)) else Global.active_layers([&"cars"])
