class_name CarWheels extends RefCounted

########################
## Колёса машины: вращение и руление узлов с ролями wheel_<n> (ATTN_28 §28.4, D8)
########################
## Числа колеса берутся из extras узла (их пишет tools/blender/ec_road_tools.py): radius (ю в модели), steer (рулевое), driven (ведущее).
## Нет radius: половина высоты меша. Ни у одного колеса нет driven: ведущие все. Origin колеса обязан быть в центре оси.
## Ведущие крутятся по мотору (C_RoadVehicle.wheel_speed, буксуют), остальные по ходу кузова.

const MAX_STEER := deg_to_rad(35.0)
## Как быстро рулевые колёса догоняют нужный угол, 1/с
const STEER_RATE := 10.0
## Поворот кузова за один замер больше этого это перестановка, а не руление
const JUMP_YAW := 0.5
## Как быстро пружина возвращает руль в прямое положение вне провода, 1/с
const STEER_RETURN := 4.0


class Wheel extends RefCounted:
	var node: Node3D
	var rest: Basis            # поза покоя, как пришла из модели
	var axle: Vector3          # поперечная ось машины в системе родителя узла
	var up: Vector3            # вертикаль в той же системе
	var radius := 0.45         # ю в мире модели (с учётом масштаба родителей)
	var x := 0.0               # положение поперёк машины
	var z := 0.0               # положение по длине машины, -Z нос
	var steer := false
	var driven := true
	var phase := 0.0


var wheels: Array[Wheel] = []
var steer_angle := 0.0         # сглаженная кривизна пути, 1/ю (знак: плюс влево)
var _ref_z := 0.0              # ось, вокруг которой поворачивает машина: среднее нерулевых колёс


static func build(parts: PartRegistry, model: Node3D, default_radius: float) -> CarWheels:
	var rig := CarWheels.new()
	if parts == null:
		return rig
	var nodes: Dictionary = parts.meta_roles()
	var any_driven := false
	for role in nodes:
		var name := String(role)
		if not (name.begins_with("wheel_") and name.trim_prefix("wheel_").is_valid_int()):
			continue
		var node := nodes[role] as Node3D
		if node == null:
			continue
		var w := Wheel.new()
		w.node = node
		w.rest = node.basis
		var parent_xf := _relative(node.get_parent() as Node3D, model)
		var inv := parent_xf.basis.orthonormalized().inverse()
		w.axle = (inv * Vector3.RIGHT).normalized()
		w.up = (inv * Vector3.UP).normalized()
		var at := parent_xf * node.position
		w.x = at.x
		w.z = at.z
		var props := _props(node)
		var scale := parent_xf.basis.get_scale().y
		if props.has("radius"):
			w.radius = float(props["radius"]) * scale
		else:
			var mi := node as MeshInstance3D
			w.radius = mi.mesh.get_aabb().get_longest_axis_size() * 0.5 * scale * node.scale.y if mi != null and mi.mesh != null else default_radius
		w.radius = maxf(w.radius, 0.05)
		w.steer = float(props.get("steer", 0)) > 0.5
		w.driven = float(props.get("driven", 0)) > 0.5
		any_driven = any_driven or w.driven
		rig.wheels.append(w)
	var sum := 0.0
	var count := 0
	for w in rig.wheels:
		if not any_driven:
			w.driven = true
		if not w.steer:
			sum += w.z
			count += 1
	rig._ref_z = sum / count if count > 0 else 0.0
	return rig


func is_empty() -> bool:
	return wheels.is_empty()


## Кадр: путь колёс (motor_speed ведущие, body_speed остальные)
func spin(delta: float, motor_speed: float, body_speed: float) -> void:
	for w in wheels:
		var v := motor_speed if w.driven else body_speed
		w.phase = fposmod(w.phase - v / w.radius * delta, TAU)   # минус: верх колеса уходит к носу (-Z)


## Замер руления: yaw_delta поворот кузова (рад, плюс влево), dist пройденное, ю
func steer_sample(delta: float, yaw_delta: float, dist: float) -> void:
	if absf(yaw_delta) > JUMP_YAW or dist > 2.0:
		return
	var curvature := yaw_delta / dist if dist > 0.001 else steer_angle   # стоит: колёса держат угол
	steer_angle = lerpf(steer_angle, curvature, clampf(STEER_RATE * delta, 0.0, 1.0))


## Вне провода: руль плавно возвращается прямо
func relax_steer(delta: float) -> void:
	steer_angle = lerpf(steer_angle, 0.0, clampf(STEER_RETURN * delta, 0.0, 1.0))


func reset_steer() -> void:
	steer_angle = 0.0


## Угол рулевого колеса, рад (плюс влево)
func wheel_angle(w: Wheel) -> float:
	if not w.steer:
		return 0.0
	return clampf(atan((_ref_z - w.z) * steer_angle), -MAX_STEER, MAX_STEER)


func apply() -> void:
	for w in wheels:
		if is_instance_valid(w.node):
			w.node.basis = Basis(w.up, wheel_angle(w)) * Basis(w.axle, w.phase) * w.rest


static func _relative(n: Node3D, model: Node3D) -> Transform3D:
	var xf := Transform3D.IDENTITY
	var cur: Node = n
	while cur != null and cur != model:
		if cur is Node3D:
			xf = (cur as Node3D).transform * xf
		cur = cur.get_parent()
	return xf


static func _props(node: Node) -> Dictionary:
	var ex: Variant = node.get_meta(&"extras", {})
	return ex if ex is Dictionary else {}
