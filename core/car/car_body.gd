class_name CarBody extends RigidBody3D

###########################
## Физическое тело машины (ATTN_28 §28.12, этапы 2 и 3). Создаёт и держит C_RoadVehicle
###########################
## На проводе и в покое тело заморожено (FREEZE_MODE_STATIC) и едет за сущностью как ребёнок. Вне провода размораживается,
## и тогда сущность идёт за телом. Мотор толкает кузов, колёса только крутятся визуально. Подвески нет: кузов лежит коллизией на опоре.
## Гравитация проекта стандартная (TDD §9). Добавка до масштаба вагона (CarTuning fall_gravity) в воздухе направлена вниз, а на опоре
## по её нормали: так вдоль уклона остаётся только стандартная гравитация, а опрокидывание и кувырок идут в том же темпе, что падение.

## Скос низа коллизии спереди и сзади, ю: чтобы не цепляться за стыки коробок дороги
const CHAMFER := 0.35
## Подъём нижних боковых рёбер внутрь, ю
const SIDE_INSET := 0.1
## Контакт с нормалью круче этого это стена, а не опора
const SUPPORT_Y := 0.5
const ANGULAR_DAMPING := 0.3
## Доля массы на точку колеса в боковом трении: меньше 1, чтобы импульсы четырёх точек не перелетали ноль
const LATERAL_SHARE := 0.8
const BOUNCE := 0.1

var vehicle: C_RoadVehicle
## Есть опора под телом (по контактам прошлого шага)
var grounded := false
## Скорость вдоль носа со знаком, ю/с
var forward_speed := 0.0
## Мотор тянет и после схода с провода (съехала на ходу). false: стояла или брошена, только тормозит редуктором
var drive := false

var _size := Vector3(2.2, 1.8, 5.0)


func setup(owner_vehicle: C_RoadVehicle, size: Vector3, car_mass: float) -> void:
	vehicle = owner_vehicle
	_size = size
	name = "CarBody"
	mass = maxf(car_mass, 0.05)
	# Статическая, как у вагона: в KINEMATIC физика сама переписывает позицию узла, и тело отстаёт от сущности (драг, поворот, посадка)
	freeze_mode = RigidBody3D.FREEZE_MODE_STATIC
	freeze = true
	contact_monitor = true
	max_contacts_reported = 8
	continuous_cd = true   # падает со скоростью в сотни ю/с, а стол тонкий
	linear_damp_mode = RigidBody3D.DAMP_MODE_REPLACE
	linear_damp = 0.0   # damp действует и на вертикаль: испортил бы падение
	angular_damp_mode = RigidBody3D.DAMP_MODE_REPLACE
	angular_damp = ANGULAR_DAMPING
	center_of_mass_mode = RigidBody3D.CENTER_OF_MASS_MODE_CUSTOM
	var pm := PhysicsMaterial.new()
	pm.friction = 0.0   # всё трение считаем сами
	pm.bounce = BOUNCE
	physics_material_override = pm
	var shape := CollisionShape3D.new()
	var hull := ConvexPolygonShape3D.new()
	hull.points = _hull_points(size)
	shape.shape = hull
	add_child(shape)
	_apply_com()


static func _hull_points(size: Vector3) -> PackedVector3Array:
	var w := size.x * 0.5
	var h := size.y
	var l := size.z * 0.5
	var c := minf(CHAMFER, h * 0.3)
	var pts := PackedVector3Array()
	for sx: float in [-1.0, 1.0]:
		for sz: float in [-1.0, 1.0]:
			pts.append(Vector3(sx * (w - SIDE_INSET), 0.0, sz * (l - c)))   # дно
			pts.append(Vector3(sx * w, c, sz * l))
			pts.append(Vector3(sx * w * 0.9, h, sz * l))
	return pts


func _apply_com() -> void:
	center_of_mass = Vector3(0.0, _size.y * CarTuning.v(&"com_k"), 0.0)


## Убранное из мира тело (машина в руках или призрак) ни с чем не сталкивается
func set_solid(on: bool) -> void:
	collision_layer = Global.active_layers([&"cars"]) if on else 0
	collision_mask = Global.active_layers([&"ground", &"roads", &"tracks", &"supports", &"room", &"trains", &"cars"]) if on else 0


## Разморозить: тело начинает там, где стоит сущность
func release(linear: Vector3, angular: Vector3, motor_drives: bool) -> void:
	if not top_level:
		var at := global_transform
		top_level = true
		global_transform = at
	_apply_com()
	drive = motor_drives
	grounded = false
	forward_speed = linear.dot(-global_basis.z)
	freeze = false
	sleeping = false
	linear_velocity = linear
	angular_velocity = angular


## Заморозить и вернуть под сущность
func attach() -> void:
	freeze = true
	top_level = false
	transform = Transform3D.IDENTITY
	linear_velocity = Vector3.ZERO
	angular_velocity = Vector3.ZERO
	grounded = false
	drive = false
	forward_speed = 0.0


## Сущность идёт за телом. Возвращает скорость, ю/с
func sync(motor_pulls: bool) -> float:
	can_sleep = not (drive and motor_pulls)
	if sleeping:
		return 0.0
	vehicle.entity.global_transform = global_transform
	return absf(forward_speed)


## Импульс J на высоте height над центром масс (height > 0 даёт кувырок)
func push(impulse: Vector3, height: float) -> void:
	sleeping = false
	apply_impulse(impulse, global_basis * center_of_mass + Vector3.UP * height)


func _integrate_forces(state: PhysicsDirectBodyState3D) -> void:
	if freeze:
		return
	var dt := state.step
	var normal := Vector3.ZERO
	for i in state.get_contact_count():
		var n := state.get_contact_local_normal(i)
		if n.y > SUPPORT_Y:
			normal += n
	grounded = normal != Vector3.ZERO
	var support := normal.normalized() if grounded else Vector3.UP
	var gravity := CarTuning.v(&"fall_gravity")
	state.apply_central_force(-support * mass * maxf(gravity - RailPhysics.G_ROLL, 0.0))

	var b := state.transform.basis
	var v := state.linear_velocity
	forward_speed = v.dot(-b.z)
	if not grounded or dt <= 0.0:
		return
	if b.y.dot(support) < cos(deg_to_rad(CarTuning.v(&"flip_deg"))):
		# Лежит на боку или крыше: скользит корпусом, колёса не тянут
		var slide := v.slide(support)
		var spd := slide.length()
		if spd > 0.01:
			var dv := minf(CarTuning.v(&"body_friction") * gravity * dt, spd)
			state.apply_central_force(-slide / spd * (mass * dv / dt))
		return

	var fwd := (-b.z).slide(support)
	if fwd.length_squared() < 0.0001:
		return
	fwd = fwd.normalized()
	_motor(state, fwd, dt)
	_tyres(state, fwd, support, gravity, dt)


## Мотор толкает кузов вдоль носа; без тяги тормозит редуктором (motor_drag)
func _motor(state: PhysicsDirectBodyState3D, fwd: Vector3, dt: float) -> void:
	var along := state.linear_velocity.dot(fwd)
	var a := 0.0
	if drive and vehicle.motor_on():
		a = clampf((vehicle.max_speed() - along) / dt, -vehicle.brake(), vehicle.accel())
	else:
		var drag := vehicle.motor_drag()
		a = clampf(-along / dt, -drag, drag)
	state.apply_central_force(fwd * (a * mass))


## Боковое трение в точках колёс: рыскание получается само
func _tyres(state: PhysicsDirectBodyState3D, fwd: Vector3, support: Vector3, gravity: float, dt: float) -> void:
	var points := vehicle.wheel_points()
	if points.is_empty():
		return
	var grip := CarTuning.v(&"grip_lat")
	var share := mass / float(points.size()) * LATERAL_SHARE
	var b := state.transform.basis
	for p in points:   # p: x и z колеса в машине, y угол поворота колеса
		var rel := b * Vector3(p.x, 0.0, p.z)
		var vp := state.linear_velocity + state.angular_velocity.cross(rel - state.center_of_mass)
		var side := support.cross(fwd.rotated(support, p.y)).normalized()
		var a := RailPhysics.friction_dv(vp.dot(side), grip, gravity, dt) / dt
		state.apply_force(side * (a * share), rel)
