class_name C_KinematicsCar extends ICapability

###########################
## Физика машины вне провода, этапы 1 и 2 (ATTN_28 §28.12): как вагон на столе (C_Kinematics), плюс толкание мотором
###########################
## Тело это корень сцены машины (RigidBody3D, инстанс C_CarVisual), коллизия из сцены. Начало координат тела на поверхности дороги
## между колёсами, поэтому пинок и центр масс считаются от центра коллизии, а не от начала координат.
## Без подвески: коробка с трением в точках колёс. Мотор тянет кузов (drive и C_RoadVehicle.motor_on), без тяги колёса заблокированы редуктором.
## В руках (и на проводе у CarConfig.rigid_wire = false) тело заморожено и едет за сущностью. Переходами управляет C_RoadVehicle
## (release, attach, set_solid, push, sync). На полном ригиде (этап 3, follow_wire) тело всегда динамическое: скорость wire_speed и угол
## передних колёс wire_steer задаёт C_RoadVehicle, а контакты с машинами уходят ему же: по ним считается авария.

## Крен больше этого (косинус к опоре): лежит на боку или крыше, как у вагона
const UPRIGHT_DOT := 0.7
## Контакт с нормалью круче этого это стена, а не опора
const SUPPORT_Y := 0.5
const ANGULAR_DAMPING := 0.3
const BOUNCE := 0.1
## Точки колёс в долях ширины и длины коллизии
const WHEEL_X := 0.42
const WHEEL_Z := 0.36

## Паспортные значения задаёт CarKinematicsSetting до add_component
var mass := 1.0
var roll_resistance := 0.05
var slide_friction := 0.8
var longitudinal_grip := 1.0        # предел тяги мотора по сцеплению
var locked_wheel_friction := 1.0    # мотор без тяги

var rb: RigidBody3D
## Есть опора под телом
var grounded := false
## Скорость вдоль носа со знаком, ю/с
var forward_speed := 0.0
## Мотор включён вне провода: машина съехала на ходу или его включили в инфопанели
var drive := false
## Едет по проводу на физике
var on_wire := false
## Команда скорости, ю/с, и угол передних колёс, рад (плюс влево), на проводе
var wire_speed := 0.0
var wire_steer := 0.0

var _size := Vector3(2.1, 2.0, 3.5)
var _wheels: Array[Vector3] = []
var _veh: C_RoadVehicle


func on_entity_ready() -> void:
	ensure_body()


## Берёт тело из сцены и настраивает его. Повторный вызов ничего не делает. false: у сцены машины корень не RigidBody3D
func ensure_body() -> bool:
	if rb != null:
		return true
	var vis := get_comp(C_CarVisual) as C_CarVisual
	rb = vis.instance as RigidBody3D if vis != null else null
	if rb == null:
		push_error("C_KinematicsCar: корень сцены машины должен быть RigidBody3D (%s)" % entity.name)
		return false
	var com := Vector3(0.0, _size.y * 0.5, 0.0)
	for child in rb.get_children():
		var cs := child as CollisionShape3D
		if cs != null and cs.shape is BoxShape3D:
			_size = (cs.shape as BoxShape3D).size
			com = cs.position
			break
	_wheels.clear()
	for sx: float in [-1.0, 1.0]:
		for sz: float in [-1.0, 1.0]:
			_wheels.append(Vector3(sx * _size.x * WHEEL_X, 0.0, sz * _size.z * WHEEL_Z))
	rb.mass = maxf(mass, 0.05)
	rb.center_of_mass_mode = RigidBody3D.CENTER_OF_MASS_MODE_CUSTOM
	rb.center_of_mass = com
	rb.freeze_mode = RigidBody3D.FREEZE_MODE_KINEMATIC
	rb.freeze = true
	rb.contact_monitor = true
	rb.max_contacts_reported = 8
	rb.continuous_cd = true
	rb.linear_damp_mode = RigidBody3D.DAMP_MODE_REPLACE
	rb.linear_damp = 0.0   # damp действует и на вертикаль: испортил бы падение
	rb.angular_damp_mode = RigidBody3D.DAMP_MODE_REPLACE
	rb.angular_damp = ANGULAR_DAMPING
	var pm := PhysicsMaterial.new()
	pm.friction = 0.0   # всё трение считаем сами
	pm.bounce = BOUNCE
	rb.physics_material_override = pm
	set_solid(not (has_comp(C_Drag) or has_comp(C_Ghost)))
	return true


## Убранное из мира тело (машина в руках или призрак) ни с чем не сталкивается
func set_solid(on: bool) -> void:
	if rb == null:
		return
	rb.collision_layer = Global.active_layers([&"cars"]) if on else 0
	rb.collision_mask = Global.active_layers([&"ground", &"roads", &"tracks", &"supports", &"room", &"trains", &"cars"]) if on else 0


## Ехать по проводу на физике. На проводе не мешают рельсы переездов и опоры; машины друг другу только по правилу crashes
func follow_wire() -> void:
	release(Vector3.ZERO, Vector3.ZERO, true)
	on_wire = true
	wire_speed = 0.0
	wire_steer = 0.0
	rb.can_sleep = false


func set_wire_mask(cars_collide: bool) -> void:
	var names: Array[StringName] = [&"ground", &"roads", &"room", &"trains"]
	if cars_collide:
		names.append(&"cars")
	var mask := Global.active_layers(names)
	if rb.collision_mask != mask:
		rb.collision_mask = mask


## Расстояние от начала координат до передней оси, ю (там «магнит»)
func front_axle() -> float:
	return _size.z * WHEEL_Z


## Разморозить: тело начинает там, где стоит сущность
func release(linear: Vector3, angular: Vector3, motor_drives: bool) -> void:
	if rb == null:
		return
	if not rb.top_level:
		var at := rb.global_transform
		rb.top_level = true
		rb.global_transform = at
	drive = motor_drives
	on_wire = false
	set_solid(true)
	grounded = false
	forward_speed = linear.dot(-rb.global_basis.z)
	rb.freeze = false
	rb.sleeping = false
	rb.linear_velocity = linear
	rb.angular_velocity = angular


## Заморозить и вернуть под сущность
func attach() -> void:
	on_wire = false
	grounded = false
	drive = false
	forward_speed = 0.0
	if rb == null:
		return
	rb.freeze = true
	rb.top_level = false
	rb.transform = Transform3D.IDENTITY
	rb.linear_velocity = Vector3.ZERO
	rb.angular_velocity = Vector3.ZERO


## Импульс J на высоте height над центром масс (height > 0 даёт кувырок), как C_Kinematics.kick_impulse
func push(impulse: Vector3, height: float) -> void:
	if rb == null or rb.freeze:
		return
	rb.sleeping = false
	rb.apply_impulse(impulse, rb.global_basis * rb.center_of_mass + Vector3.UP * height)


## Сущность идёт за телом. Возвращает скорость, ю/с
func sync(motor_pulls: bool) -> float:
	if rb == null:
		return 0.0
	rb.can_sleep = not (drive and motor_pulls)
	if drive and motor_pulls and rb.sleeping:
		rb.sleeping = false   # мотор включили у уснувшей
	if rb.sleeping:
		return 0.0
	entity.global_transform = rb.global_transform
	return rb.linear_velocity.length()


func _physics_process(delta: float) -> void:
	if rb == null or rb.freeze or rb.sleeping or delta <= 0.0:
		return
	var state := PhysicsServer3D.body_get_direct_state(rb.get_rid())
	var normal := Vector3.ZERO
	for i in state.get_contact_count():
		var n := state.get_contact_local_normal(i)
		if n.y > SUPPORT_Y:
			normal += n
	grounded = normal != Vector3.ZERO
	var support := normal.normalized() if grounded else Vector3.UP
	forward_speed = rb.linear_velocity.dot(-rb.global_basis.z)
	if _veh == null:
		_veh = get_comp(C_RoadVehicle) as C_RoadVehicle
	var pulling := drive and _veh != null and (on_wire or _veh.motor_on())   # на проводе мотор и держит, и тормозит
	_assist_vertical(support, pulling)
	if grounded:
		_assist_ground_friction(delta, support, pulling)
	if on_wire:
		_report_contacts(state)


## Касания других машин на проводе: C_RoadVehicle решает, авария ли это
func _report_contacts(state: PhysicsDirectBodyState3D) -> void:
	if _veh == null:
		return
	for i in state.get_contact_count():
		var node := state.get_contact_collider_object(i) as Node
		while node != null and not node is Entity:
			node = node.get_parent()
		var other := node as Entity
		if other == null or other == entity:
			continue
		var v := other.get_comp(C_RoadVehicle) as C_RoadVehicle
		if v != null:
			_veh.on_body_contact(v)


## Добавка гравитации до масштаба вагона: в воздухе вниз, на опоре по её нормали (вдоль уклона остаётся стандартная)
func _assist_vertical(support: Vector3, pulling: bool) -> void:
	if rb.linear_velocity.length() <= 0.01 and not pulling:
		return   # стоящую не трогаем, как вагон
	rb.apply_central_force(-support * rb.mass * RailPhysics.G_ROLL * (RailPhysics.VERTICAL_SCALE - 1.0))


## Поперёк скольжение в точках колёс; вдоль оси тяга мотора или заблокированные колёса (как локо). На боку скользит корпусом
func _assist_ground_friction(delta: float, support: Vector3, pulling: bool) -> void:
	var v := rb.linear_velocity
	var v_h := v.slide(support)
	if not pulling and v_h.length() < 0.01 and rb.angular_velocity.length() < 0.01:
		return   # даём телу уснуть
	var b := rb.global_basis
	if b.y.dot(support) < UPRIGHT_DOT:
		var spd := v_h.length()
		if spd > 0.01:
			var dv := minf(slide_friction * RailPhysics.G_SLIDE * delta, spd)
			rb.apply_central_force(-v_h / spd * (dv / delta) * rb.mass)
		return
	var fwd := (-b.z).slide(support)
	if fwd.length_squared() < 0.0001:
		return
	fwd = fwd.normalized()
	if pulling:
		_assist_motor(delta, fwd)
	var side := support.cross(fwd)
	var com := b * rb.center_of_mass
	var share := rb.mass / float(_wheels.size())
	for p in _wheels:
		var rel := b * p
		var p_side := side
		if on_wire and p.z < 0.0:   # передние рулят
			p_side = support.cross(fwd.rotated(support, wire_steer))
		var v_p := v + rb.angular_velocity.cross(rel - com)
		var a_long := 0.0 if pulling else RailPhysics.friction_dv(v_p.dot(fwd), locked_wheel_friction, RailPhysics.G_ROLL, delta) / delta
		var a_lat := RailPhysics.friction_dv(v_p.dot(p_side), slide_friction, RailPhysics.G_SLIDE, delta) / delta
		rb.apply_force((fwd * a_long + p_side * a_lat) * share, rel)


## Мотор держит паспортную скорость вдоль носа. Разгон и торможение передачей не сильнее сцепления (longitudinal_grip)
func _assist_motor(delta: float, fwd: Vector3) -> void:
	var limit := longitudinal_grip * RailPhysics.G_ROLL
	var target := wire_speed if on_wire else _veh.max_speed()
	var braking := _veh.brake() if on_wire else minf(_veh.brake(), limit)   # на проводе тормоз паспортный: от него считаются остановки
	var a := clampf((target - rb.linear_velocity.dot(fwd)) / delta, -braking, minf(_veh.accel(), limit))
	rb.apply_central_force(fwd * (a * rb.mass))
