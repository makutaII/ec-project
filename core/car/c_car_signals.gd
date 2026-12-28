class_name C_CarSignals extends Component

###########################
## Автоматика света машины (ATTN_28 §28.4): решает яркость ламп по состоянию C_RoadVehicle и отдаёт её C_Mechanisms
###########################
## Лампы держит C_Mechanisms (CarLights.build), здесь только правила (CarLights.levels) и режимы игрока {группа: Авто/Вкл/Выкл}.

## Дальность, на которой машина включает поворотник перед развилкой, ю
const TURN_LOOK := 15.0
## Боковой уход маршрута, с которого это поворот, ю
const TURN_LATERAL := 1.0
const TURN_PERIOD := 0.2
## Разница целевой и текущей скорости, с которой горят стоп-сигналы, ю/с
const BRAKE_EPS := 0.3
## Радиус клика по выключателю на экране, пикс
const SWITCH_PX := 16.0

var roles: Array = []                   # id ламп
var modes: Dictionary = {}              # StringName группы -> CarLights.Mode
var turn := 0                           # -1 влево, 0 нет, 1 вправо
var _sent: Dictionary = {}              # id -> отданная яркость
var _time := 0.0
var _turn_t := 0.0


func set_mode(group: StringName, mode: int) -> void:
	modes[group] = mode
	apply_now()


## Яркость группы ламп (множитель 0..LightConfig.GAIN_MAX, как у ламп вагона). Хранит C_Mechanisms в каждой лампе
func set_gain(group: StringName, gain: float) -> void:
	var mech := entity.get_comp(C_Mechanisms) as C_Mechanisms
	if mech == null:
		return
	for id in roles:
		if CarLights.gain_group(String(id)) == group:
			mech.set_light_gain(id, gain)


func gain_of(group: StringName) -> float:
	var mech := entity.get_comp(C_Mechanisms) as C_Mechanisms
	if mech != null:
		for item in mech.get_light_list():
			if CarLights.gain_group(String(item.id)) == group:
				return item.gain
	return 1.0


func mode_of(group: StringName) -> int:
	return int(modes.get(group, CarLights.Mode.AUTO))


func _process(delta: float) -> void:
	_time += delta
	_turn_t -= delta
	if _turn_t <= 0.0:
		_turn_t = TURN_PERIOD
		turn = _find_turn()
	apply_now()


## Клик по выключателю на крыше: узел модели с ролью power_switch; машина должна быть выделена
func _unhandled_input(event: InputEvent) -> void:
	var mb := event as InputEventMouseButton
	if mb == null or not mb.pressed or mb.button_index != MOUSE_BUTTON_LEFT or not entity.has_comp(C_Selected) or entity.has_comp(C_Ghost):
		return
	var vis := entity.get_comp(C_CarVisual) as C_CarVisual
	var v := entity.get_comp(C_RoadVehicle) as C_RoadVehicle
	if vis == null or v == null or vis.parts == null:
		return
	var node := vis.parts.meta_roles().get("power_switch") as Node3D
	var cam := get_viewport().get_camera_3d()
	if node == null or cam == null:
		return
	var pos := node.global_position
	var mi := node as MeshInstance3D
	if mi != null and mi.mesh != null:
		pos = mi.global_transform * mi.mesh.get_aabb().get_center()
	if cam.is_position_behind(pos) or cam.unproject_position(pos).distance_to(mb.position) > SWITCH_PX:
		return
	v.power_on = not v.power_on
	Toasts.say("Машина включена" if v.power_on else "Машина выключена", Toasts.INFO)
	get_viewport().set_input_as_handled()


## Посчитать яркости и отдать изменившиеся
func apply_now() -> void:
	var mech := entity.get_comp(C_Mechanisms) as C_Mechanisms if entity != null else null
	if mech == null or mech.get_lamps().is_empty():   # лампы ещё не построены: не запоминаем несделанное
		return
	if entity.has_comp(C_Ghost):
		_sent.clear()
		return
	var want := CarLights.levels(roles, _state(), _time)
	for id in want:
		var v: float = want[id]
		if _sent.has(id) and is_equal_approx(float(_sent[id]), v):
			continue
		_sent[id] = v
		mech.set_light(id, v)


func _state() -> Dictionary:
	var s := {"modes": modes, "turn": turn, "night": GFX.state.time in [&"evening", &"night"]}
	var v := entity.get_comp(C_RoadVehicle) as C_RoadVehicle
	var trailer := entity.get_comp(C_Trailer) as C_Trailer
	if trailer != null:   # прицеп светит как тягач: его состояние, режимы и поворотник; отцепленный темен
		if not trailer.is_coupled():
			s["power"] = false
			return s
		v = trailer.tractor.get_comp(C_RoadVehicle) as C_RoadVehicle
		var lead := trailer.tractor.get_comp(C_CarSignals) as C_CarSignals
		if lead != null:
			s["modes"] = lead.modes
			s["turn"] = lead.turn
	if v == null:
		return s
	var driving := v.mode == C_RoadVehicle.Mode.DRIVING
	var halted := v.mode == C_RoadVehicle.Mode.HALTED
	s["power"] = v.power_on and v.motor_cut != &"battery"
	s["on_road"] = driving or halted or v.mode == C_RoadVehicle.Mode.CRASHED
	s["reversing"] = v.is_reversing()
	s["standing"] = (driving or halted) and v.speed < 0.05 and not v.is_reversing()
	s["braking"] = s["standing"] or (driving and v.target_speed < v.speed - BRAKE_EPS and not v.is_reversing())
	s["crashed"] = v.mode == C_RoadVehicle.Mode.CRASHED
	s["magnet"] = v.lights_on
	s["emergency"] = v.has_flag(&"emergency")
	s["bus"] = v.has_flag(&"bus")
	var dev := v.device(CarDeviceConfig.KIND_LIGHTS) as CarLightsConfig
	if dev != null:
		s["headlights"] = dev.headlights
		s["brake_lights"] = dev.brake_lights
		s["turn_signals"] = dev.turn_signals
	return s


## Поворот впереди: только на развилках, перекрёстках и развороте, чтобы поворотник не мигал в каждой дуге
func _find_turn() -> int:
	var v := entity.get_comp(C_RoadVehicle) as C_RoadVehicle
	if v == null or v.mode != C_RoadVehicle.Mode.DRIVING or v.state.is_empty() or v.is_reversing():
		return 0
	for seg in v.path_ahead(TURN_LOOK).segments:
		var track: Entity = seg.track
		if track == null or not is_instance_valid(track):
			continue
		var pc := track.get_comp(C_Path) as C_Path
		if pc == null or pc.path_node == null or not (track.has_comp(C_Switch) or pc is C_RoadUturnPath):
			continue
		var crv: Curve3D = pc.curve_of(seg.route)
		if crv == null:
			continue
		var len_c := crv.get_baked_length()
		var from := clampf(seg.from_dist, 0.0, len_c)
		var to := clampf(from + seg.dir * seg.length, 0.0, len_c)
		if absf(to - from) < 0.5:
			continue
		var xf: Transform3D = pc.path_node.global_transform
		var p0 := xf * crv.sample_baked(from)
		var p1 := xf * crv.sample_baked(move_toward(from, to, 0.3))
		var heading := Vector3(p1.x - p0.x, 0.0, p1.z - p0.z).normalized()
		var lateral := (xf * crv.sample_baked(to) - p0).dot(heading.cross(Vector3.UP))
		if absf(lateral) > TURN_LATERAL:
			return 1 if lateral > 0.0 else -1
	return 0


func save_data() -> Dictionary:
	var m := {}
	for g in modes:
		m[String(g)] = modes[g]
	return {
		'comp_path': get_script().resource_path,
		'comp_name': get_script().resource_path.get_file().get_basename(),
		'modes': m,
	}


func load_data(data: Dictionary) -> void:
	modes = {}
	var m: Dictionary = data.get("modes", {})
	for g in m:
		modes[StringName(g)] = int(m[g])
	_sent.clear()
