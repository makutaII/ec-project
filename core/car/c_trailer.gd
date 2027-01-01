class_name C_Trailer extends ICapability

###########################
## Прицеп и полуприцеп (ATTN_28 §28.4): сцепка с машиной и движение за ней
###########################
## Без полосы и физики в сцепке: точка сцепки прицепа сидит на крюке тягача, а ось катится только вдоль себя (трактриса),
## поэтому в повороте прицеп сам срезает внутрь. Отцепленный это свободное тело (C_KinematicsCar).
## Точки берутся из ролей модели: `coupler` на прицепе (петля дышла или шкворень), `hitch` на тягаче (крюк или седло);
## без ролей передний и задний торец кузова. Ось это среднее колёс прицепа.

## Ближе этого (по горизонтали) брошенный прицеп сцепляется с крюком, ю
const COUPLE_DIST := 3.0
## Дальше складываться нельзя: угол между тягачом и прицепом
const MAX_ANGLE := deg_to_rad(80.0)
## Крен тягача (косинус к вертикали), после которого сцепка рвётся
const TIP_DOT := 0.7
const HITCH_HEIGHT := 0.8
## Крюк ушёл дальше этого за кадр: тягача переставили, прицеп встаёт прямо за ним
const JUMP := 5.0
const LOAD_FRAMES := 30
## След тягача: шаг записи и сколько точек хранить (хватает на самый длинный полуприцеп и задний ход)
const TRAIL_STEP := 0.25
const TRAIL_POINTS := 160
## Точка следа дальше этого по высоте от оси это другой уровень (мост над дорогой)
const TRAIL_LEVEL := 1.5

var tractor: Entity
var speed := 0.0                # вдоль носа со знаком, ю/с: вращение колёс
var _axle := Vector3.ZERO       # ось в мире
var _trail := PackedVector3Array()   # где прошёл тягач: по нему высота оси, а не лучом (на стыках луч проходит мимо дороги)
var _pending := true            # ещё не решено, сцепляться или стать телом
var _frames := 0
var _want_at := Vector3.INF     # из сейва: где стоял тягач


func on_entity_ready() -> void:
	process_physics_priority = 90   # после тягача, до груза (100)
	add_to_group(&"trailers")


func is_coupled() -> bool:
	return tractor != null and is_instance_valid(tractor)


## Насколько прицеп машины car выступает за её задний торец, ю (0: прицепа нет). Для дистанции и зон конфликта
static func tail_of(tree: SceneTree, car: Entity) -> float:
	var t := towed_by(tree, car)
	if t == null:
		return 0.0
	var mine := car.get_comp(C_CarVisual) as C_CarVisual
	var vis := t.entity.get_comp(C_CarVisual) as C_CarVisual
	if mine == null or vis == null:
		return 0.0
	# Кузов прицепа стоит вокруг центра масс, а не вокруг origin: без этой добавки задний конец считался короче настоящего
	var body := t.entity.get_comp(C_KinematicsCar) as C_KinematicsCar
	var offset := body.rb.center_of_mass.z if body != null and body.rb != null else 0.0
	var reach := hitch_point(car).z + offset + vis.body_size.z * 0.5 - t.coupler_point().z
	return maxf(reach - mine.body_size.z * 0.5, 0.0)


## Коробка кузова в мире для проверки аварий: [центр, курс, длина, ширина]
func world_box() -> Array:
	var vis := entity.get_comp(C_CarVisual) as C_CarVisual
	var body := entity.get_comp(C_KinematicsCar) as C_KinematicsCar
	var dims := vis.body_size if vis != null else C_CarVisual.DEFAULT_SIZE
	var center := body.rb.center_of_mass if body != null and body.rb != null else Vector3.ZERO
	var f := -entity.global_basis.z
	return [entity.global_transform * center, Vector2(f.x, f.z).normalized(), dims.z, dims.x]


# ---------- точки сцепки в осях своей машины ----------

static func hitch_point(e: Entity) -> Vector3:
	var vis := e.get_comp(C_CarVisual) as C_CarVisual
	if vis == null:
		return Vector3(0.0, HITCH_HEIGHT, 0.0)
	return vis.point("hitch", Vector3(0.0, HITCH_HEIGHT, vis.body_size.z * 0.5 + 0.1))


func coupler_point() -> Vector3:
	var vis := entity.get_comp(C_CarVisual) as C_CarVisual
	if vis == null:
		return Vector3(0.0, HITCH_HEIGHT, -2.0)
	return vis.point("coupler", Vector3(0.0, HITCH_HEIGHT, -vis.body_size.z * 0.5 - 0.1))


func axle_point() -> Vector3:
	var vis := entity.get_comp(C_CarVisual) as C_CarVisual
	if vis == null:
		return Vector3(0.0, 0.0, 1.0)
	var z := vis.body_size.z * 0.3
	if vis.wheels != null and not vis.wheels.is_empty():
		z = 0.0
		for w in vis.wheels.wheels:
			z += w.z
		z /= vis.wheels.wheels.size()
	return Vector3(0.0, 0.0, maxf(z, coupler_point().z + 1.0))


# ---------- сцепка ----------

## Свободный тягач, крюк которого рядом с петлёй этого прицепа, или null
func find_tractor() -> Entity:
	var eye := entity.global_transform * coupler_point()
	var best: Entity = null
	var best_d := COUPLE_DIST
	for v in CSM.get_vehicles():
		var e := v.entity
		if e == null or e == entity or e.has_comp(C_Ghost) or towed_by(get_tree(), e) != null:
			continue
		var p := e.global_transform * hitch_point(e)
		var d := Vector2(p.x - eye.x, p.z - eye.z).length()
		if d < best_d and absf(p.y - eye.y) < 2.0:
			best_d = d
			best = e
	return best


static func towed_by(tree: SceneTree, car: Entity) -> C_Trailer:
	for n in tree.get_nodes_in_group(&"trailers"):
		var t := n as C_Trailer
		if t != null and t.tractor == car:
			return t
	return null


func couple(to: Entity) -> void:
	tractor = to
	_pending = false
	var body := _body()
	if body != null:
		body.attach()
		body.set_solid(true)
	_link_bodies(true)
	_stand_behind()


## Отцепить и стать телом со скоростью velocity
func uncouple(velocity := Vector3.ZERO) -> void:
	_link_bodies(false)
	tractor = null
	speed = 0.0
	_pending = false
	var body := _body()
	if body != null:
		body.set_solid(true)
		body.release(velocity, Vector3.ZERO, false)


func _body() -> C_KinematicsCar:
	var body := entity.get_comp(C_KinematicsCar) as C_KinematicsCar
	return body if body != null and body.ensure_body() else null


## Тела сцепки друг друга не толкают
func _link_bodies(on: bool) -> void:
	if not is_coupled():
		return
	var mine := _body()
	var other := tractor.get_comp(C_KinematicsCar) as C_KinematicsCar
	if mine == null or other == null or other.rb == null:
		return
	if on:
		mine.rb.add_collision_exception_with(other.rb)
	else:
		mine.rb.remove_collision_exception_with(other.rb)


## Прямо за тягачом, петля на крюке
func _stand_behind() -> void:
	var fwd := _flat(-tractor.global_basis.z, Vector3.FORWARD)
	var hitch := tractor.global_transform * hitch_point(tractor)
	var arm := absf(axle_point().z - coupler_point().z)
	_axle = hitch - fwd * arm
	_axle.y = _surface_near(_axle, arm)
	_trail = PackedVector3Array([_axle, tractor.global_position])
	_follow(0.0)


func _flat(v: Vector3, fallback: Vector3) -> Vector3:
	v.y = 0.0
	return v.normalized() if v.length_squared() > 0.0001 else fallback


func _surface(at: Vector3, fallback: float) -> float:
	var q := PhysicsRayQueryParameters3D.create(at + Vector3.UP * 2.0, at + Vector3.DOWN * 4.0,
			Global.active_layers([&"ground", &"roads", &"tracks"]))
	var hit := entity.get_world_3d().direct_space_state.intersect_ray(q)
	return hit.position.y if not hit.is_empty() else fallback


## Поверхность под точкой, если она на уровне тягача (подъём до 12%), иначе уровень тягача: под мостом и в щели стыка стол не в счёт
func _surface_near(at: Vector3, arm: float) -> float:
	var level := tractor.global_position.y
	var y := _surface(at, level)
	return y if absf(y - level) <= 0.1 + arm * 0.12 else level


func _record(at: Vector3) -> void:
	if not _trail.is_empty() and _trail[_trail.size() - 1].distance_to(at) < TRAIL_STEP:
		return
	_trail.append(at)
	if _trail.size() > TRAIL_POINTS:
		_trail.remove_at(0)


## Высота оси: ближайшая по плану точка следа на том же уровне. Следа рядом нет: поверхность под осью
func _trail_height(at: Vector3, arm: float) -> float:
	var best := arm
	var res := NAN
	var p := Vector2(at.x, at.z)
	for i in range(_trail.size() - 1):
		var a := _trail[i]
		var b := _trail[i + 1]
		var a2 := Vector2(a.x, a.z)
		var seg := Vector2(b.x, b.z) - a2
		var k := clampf((p - a2).dot(seg) / maxf(seg.length_squared(), 0.0001), 0.0, 1.0)
		var d := p.distance_to(a2 + seg * k)
		var y := lerpf(a.y, b.y, k)
		if d < best and absf(y - _axle.y) < TRAIL_LEVEL:
			best = d
			res = y
	return res if not is_nan(res) else _surface_near(at, arm)


## Один шаг трактрисы: петля на крюке, ось смотрит на неё
func _follow(delta: float) -> void:
	var cp := coupler_point()
	var ap := axle_point()
	var arm := cp - ap                       # от оси к петле, в осях прицепа
	var hitch := tractor.global_transform * hitch_point(tractor)
	var lead := _flat(-tractor.global_basis.z, Vector3.FORWARD)
	var dir := _flat(hitch - _axle, lead)
	var angle := lead.signed_angle_to(dir, Vector3.UP)
	if absf(angle) > MAX_ANGLE:
		dir = lead.rotated(Vector3.UP, clampf(angle, -MAX_ANGLE, MAX_ANGLE))
	var flat := absf(arm.z)
	var axle := hitch - dir * flat
	_record(tractor.global_position)
	axle.y = _trail_height(axle, arm.length())
	var rise := clampf(hitch.y - axle.y, -arm.length() * 0.7, arm.length() * 0.7)
	var run := sqrt(maxf(arm.length_squared() - rise * rise, 0.01))
	var pitch := atan2(rise, run) - atan2(arm.y, -arm.z)
	var basis := Basis(Vector3.UP, atan2(-dir.x, -dir.z)) * Basis(Vector3.RIGHT, pitch)
	var old := _axle
	entity.global_transform = Transform3D(basis, hitch - basis * cp)
	_axle = entity.global_transform * ap
	if delta > 0.0 and old.distance_to(_axle) < JUMP:
		speed = (_axle - old).dot(dir) / delta


func on_component_added(t: Script) -> void:
	if t == C_Drag or t == C_Ghost:
		_link_bodies(false)
		tractor = null
		speed = 0.0
		var body := entity.get_comp(C_KinematicsCar) as C_KinematicsCar
		if body != null:
			body.attach()
			body.set_solid(false)


func on_component_removed(t: Script) -> void:
	if t == C_Drag or t == C_Ghost:
		_pending = true   # бросили: сцепиться, если крюк рядом, иначе упасть
		_frames = 0


func _physics_process(delta: float) -> void:
	if has_comp(C_Drag) or has_comp(C_Ghost):
		return
	if _pending:
		_frames += 1
		if _frames < 3:
			return
		if _want_at != Vector3.INF:
			for v in CSM.get_vehicles():
				if v.entity != null and v.entity.global_position.distance_to(_want_at) < 2.0:
					_want_at = Vector3.INF
					couple(v.entity)
					return
			if _frames <= LOAD_FRAMES:
				return
			_want_at = Vector3.INF
		var found := find_tractor()
		if found != null:
			couple(found)
		else:
			uncouple()
		return
	if tractor == null:
		var body := _body()
		if body != null:
			body.sync(false)
		return
	if not is_instance_valid(tractor) or tractor.is_queued_for_deletion():
		tractor = null
		uncouple()
		return
	if not tractor.has_comp(C_Drag) and tractor.global_basis.y.y < TIP_DOT:
		uncouple()
		return
	var hitch := tractor.global_transform * hitch_point(tractor)
	if hitch.distance_to(_axle) > absf(axle_point().z - coupler_point().z) + JUMP:
		_stand_behind()
		return
	_follow(delta)


func save_data() -> Dictionary:
	return {
		'comp_path': get_script().resource_path,
		'comp_name': get_script().resource_path.get_file().get_basename(),
		'coupled': is_coupled(),
		'tractor_at': tractor.global_position if is_coupled() else Vector3.ZERO,
	}


func load_data(data: Dictionary) -> void:
	_want_at = data.get('tractor_at', Vector3.INF) if bool(data.get('coupled', false)) else Vector3.INF
	_pending = true
	_frames = 0
