class_name C_Cargo extends ICapability

###########################
## Груз (ATTN_28 §28.4): свободное тело на макете или закреплённый в кузове машины
###########################
## Кузов это узел модели машины с ролью cargo_bed (C_CarVisual.bed). В кузове тела нет: груз переставляется вместе с машиной,
## борта и пол считаются по рамке кузова. Выпадает набок, когда машина опрокинулась или попала в аварию.

enum State { PENDING, CARRIED, LOADED, FREE }

## Крен машины (косинус к вертикали), после которого груз вываливается
const TIP_DOT := 0.7
## Сколько физических кадров ждать машину из сейва
const LOAD_FRAMES := 30

var state := State.PENDING
var car: Entity                       # машина, в кузове которой груз (только LOADED)
var local := Transform3D.IDENTITY     # поза в системе машины
var rb: RigidBody3D
var _frames := 0
var _want_car_at := Vector3.INF       # из сейва: где стояла машина
var _was_crashed := false


func on_entity_ready() -> void:
	process_physics_priority = 100   # после машины: кузов уже переставлен
	add_to_group(&"cargo")
	var vis := get_comp(C_CargoVisual) as C_CargoVisual
	var cfg := CargoConfig.from_entity(entity)
	var dims := vis.size if vis != null else Vector3.ONE
	rb = RigidBody3D.new()
	rb.name = "CargoBody"
	rb.mass = maxf(cfg.mass if cfg != null else 0.2, 0.01)
	rb.freeze_mode = RigidBody3D.FREEZE_MODE_STATIC
	rb.freeze = true
	rb.continuous_cd = true
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = dims
	shape.shape = box
	shape.position.y = dims.y * 0.5
	rb.add_child(shape)
	entity.add_child(rb)
	_solid(false)
	if has_comp(C_Ghost):
		carry()


func size() -> Vector3:
	var vis := entity.get_comp(C_CargoVisual) as C_CargoVisual
	return vis.size if vis != null else Vector3.ONE


func _solid(on: bool) -> void:
	if rb == null:
		return
	rb.collision_layer = Global.active_layers([&"cars"]) if on else 0
	rb.collision_mask = Global.active_layers([&"ground", &"roads", &"tracks", &"supports", &"room", &"trains", &"cars"]) if on else 0


## Заморозить тело и вернуть под сущность
func _hold() -> void:
	if rb == null:
		return
	rb.freeze = true
	rb.top_level = false
	rb.transform = Transform3D.IDENTITY
	rb.linear_velocity = Vector3.ZERO
	rb.angular_velocity = Vector3.ZERO
	_solid(false)


## Взяли в руки или это призрак
func carry() -> void:
	_hold()
	car = null
	state = State.CARRIED


## Закрепить в кузове машины в позе at (система машины)
func load_to(to: Entity, at: Transform3D) -> void:
	_hold()
	car = to
	local = at
	var veh := to.get_comp(C_RoadVehicle) as C_RoadVehicle
	_was_crashed = veh != null and veh.mode == C_RoadVehicle.Mode.CRASHED
	state = State.LOADED
	entity.global_transform = to.global_transform * local


## Свободное тело с начальной скоростью
func release(velocity := Vector3.ZERO) -> void:
	car = null
	if rb == null:
		state = State.PENDING   # тело ещё не построено: отпустит _physics_process
		return
	state = State.FREE
	rb.top_level = true
	rb.global_transform = entity.global_transform
	_solid(true)
	rb.freeze = false
	rb.sleeping = false
	rb.linear_velocity = velocity


## Вывалиться из кузова вбок: внутри коробки машины физика вытолкнула бы груз рывком
func spill() -> void:
	if car == null or not is_instance_valid(car):
		release()
		return
	var right := car.global_basis.x
	right.y = 0.0
	right = right.normalized() if right.length_squared() > 0.01 else Vector3.RIGHT
	var side := 1.0 if local.origin.x >= 0.0 else -1.0
	var vis := car.get_comp(C_CarVisual) as C_CarVisual
	var half := (vis.body_size.x if vis != null else 3.0) * 0.5 + maxf(size().x, size().z) * 0.75
	var at := car.global_position + right * side * half + Vector3.UP * maxf(local.origin.y, 0.5)
	var along := entity.global_position - car.global_position
	along -= right * along.dot(right)
	along.y = 0.0
	entity.global_position = at + along
	release(right * side * 3.0 + Vector3.UP * 2.0)


func on_component_added(type: Script) -> void:
	if type == C_Drag or type == C_Ghost:
		carry()


func on_component_removed(type: Script) -> void:
	if (type == C_Drag or type == C_Ghost) and state == State.CARRIED and not has_comp(C_Drag) and not has_comp(C_Ghost):
		state = State.PENDING   # отмена без on_drag_ended: упадёт свободным
		_frames = 0


func _physics_process(_delta: float) -> void:
	if rb == null or has_comp(C_Ghost) or has_comp(C_Drag):
		return
	match state:
		State.PENDING:
			_frames += 1
			if _want_car_at != Vector3.INF:
				var found := car_with_bed_at(get_tree(), _want_car_at)
				if found != null:
					_want_car_at = Vector3.INF
					load_to(found, local)
				elif _frames > LOAD_FRAMES:
					_want_car_at = Vector3.INF
			elif _frames >= 2:
				release()
		State.LOADED:
			if car == null or not is_instance_valid(car) or car.is_queued_for_deletion():
				release()
				return
			var veh := car.get_comp(C_RoadVehicle) as C_RoadVehicle
			var crashed := veh != null and veh.mode == C_RoadVehicle.Mode.CRASHED
			var held := car.has_comp(C_Drag)
			if not held and (car.global_basis.y.y < TIP_DOT or (crashed and not _was_crashed)):
				spill()
				return
			_was_crashed = crashed
			entity.global_transform = car.global_transform * local
		State.FREE:
			if not rb.sleeping:
				entity.global_transform = rb.global_transform


# ==========================================
# Кузова
# ==========================================

## Машины с кузовом (кроме призраков)
static func beds(tree: SceneTree) -> Array[C_CarVisual]:
	var res: Array[C_CarVisual] = []
	for n in tree.get_nodes_in_group(&"cargo_beds"):
		var vis := n as C_CarVisual
		if vis != null and vis.entity != null and not vis.entity.has_comp(C_Ghost) and not vis.entity.is_queued_for_deletion():
			res.append(vis)
	return res


static func car_with_bed_at(tree: SceneTree, at: Vector3) -> Entity:
	for vis in beds(tree):
		if vis.entity.global_position.distance_to(at) < 2.0:
			return vis.entity
	return null


## Грузы, уже лежащие в машине
static func loaded_in(tree: SceneTree, holder: Entity) -> Array[C_Cargo]:
	var res: Array[C_Cargo] = []
	for n in tree.get_nodes_in_group(&"cargo"):
		var c := n as C_Cargo
		if c != null and c.state == State.LOADED and c.car == holder:
			res.append(c)
	return res


## Половины рамки груза в осях кузова при повороте yaw
static func footprint(box: Vector3, yaw: float) -> Vector2:
	return Vector2(absf(cos(yaw)) * box.x + absf(sin(yaw)) * box.z, absf(sin(yaw)) * box.x + absf(cos(yaw)) * box.z) * 0.5


## Куда лёг бы груз по лучу мыши: {car, local} или {}. Учитывает борта и уже лежащие грузы (штабель)
static func find_bed(tree: SceneTree, from: Vector3, dir: Vector3, box: Vector3, yaw_world: float, ignore: C_Cargo = null) -> Dictionary:
	var best := {}
	var best_t := INF
	for vis in beds(tree):
		var holder := vis.entity
		var inv := holder.global_transform.affine_inverse()
		var o := inv * from
		var d := inv.basis * dir
		if absf(d.y) < 0.0001:
			continue
		var bed := vis.bed
		var t := (bed.end.y - o.y) / d.y
		if t <= 0.0 or t >= best_t:
			continue
		var p := o + d * t
		if p.x < bed.position.x or p.x > bed.end.x or p.z < bed.position.z or p.z > bed.end.z:
			continue
		var yaw := yaw_world - holder.global_basis.get_euler().y
		var half := footprint(box, yaw)
		if half.x * 2.0 > bed.size.x + 0.01 or half.y * 2.0 > bed.size.z + 0.01:
			continue   # не помещается
		var x := clampf(p.x, bed.position.x + half.x, maxf(bed.position.x + half.x, bed.end.x - half.x))
		var z := clampf(p.z, bed.position.z + half.y, maxf(bed.position.z + half.y, bed.end.z - half.y))
		var y := bed.end.y
		for other in loaded_in(tree, holder):
			if other == ignore:
				continue
			var oh := footprint(other.size(), other.local.basis.get_euler().y)
			if absf(other.local.origin.x - x) < half.x + oh.x - 0.05 and absf(other.local.origin.z - z) < half.y + oh.y - 0.05:
				y = maxf(y, other.local.origin.y + other.size().y)
		best_t = t
		best = {"car": holder, "local": Transform3D(Basis(Vector3.UP, yaw), Vector3(x, y, z))}
	return best


## Выбор мышью: груз в кузове лежит внутри области выбора машины, поэтому попадание в эту машину отдаём грузу, если луч задел и его
static func prefer_loaded(tree: SceneTree, hit: Dictionary, ray: Dictionary) -> Dictionary:
	if hit.is_empty() or not (hit.get("collider") is Node):
		return hit
	var node: Node = hit.collider
	while node != null and not node is Entity:
		node = node.get_parent()
	if node == null:
		return hit
	var from: Vector3 = ray.from
	var to: Vector3 = from + (ray.dir as Vector3) * 1000.0
	var best: C_Cargo = null
	var best_d := INF
	var at := Vector3.ZERO
	for c in loaded_in(tree, node as Entity):
		var inv := c.entity.global_transform.affine_inverse()
		var s := c.size()
		var p: Variant = AABB(Vector3(-s.x * 0.5, 0.0, -s.z * 0.5), s).intersects_segment(inv * from, inv * to)
		if p == null:
			continue
		var world: Vector3 = c.entity.global_transform * (p as Vector3)
		var dist := from.distance_to(world)
		if dist < best_d:
			best_d = dist
			best = c
			at = world
	if best == null or best.rb == null:
		return hit
	return {"collider": best.rb, "position": at, "normal": Vector3.UP}


func save_data() -> Dictionary:
	var loaded := state == State.LOADED and car != null and is_instance_valid(car)
	return {
		'comp_path': get_script().resource_path,
		'comp_name': get_script().resource_path.get_file().get_basename(),
		'loaded': loaded,
		'car_at': car.global_position if loaded else Vector3.ZERO,
		'local': local,
	}


func load_data(data: Dictionary) -> void:
	if not bool(data.get('loaded', false)):
		return
	local = data.get('local', Transform3D.IDENTITY)
	_want_car_at = data.get('car_at', Vector3.INF)
	state = State.PENDING
	_frames = 0
