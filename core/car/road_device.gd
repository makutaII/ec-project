class_name RoadDevice extends RefCounted

###########################
## Навес дороги: одно электроустройство Car System на сегменте (ATTN_28 §28.5, CS4c)
###########################
## Навесы вешает на сегмент игрок (моделист) в инфопанели: тип и положение на сегменте. Срабатывают в точке установки.
## Соответствие Faller:
##   161673 сенсор (sensor): определяет тип авто по флагу-магниту (CarConfig.flags); занят, пока подходящая машина в зоне вокруг точки;
##   161677 перевод (switch_drive): привод стрелки сегмента: пока сенсор группы (или сенсор этого же сегмента) занят, переводит на target_route,
##          иначе возвращает на idle_route; ставится «в начале сегмента» (положение только метка лампы, переводит всю стрелку);
##   161675 стоп (stop): кратковременная остановка (автобусная остановка): hold_time секунд, потом отпускает; hold_time 0: держит, пока катушка включена;
##   161674 парковка (parking): длительная стоянка: отключает питание авто, включает импульсом (release), «поехали».
## Все четыре работают от шины аксессуаров (PGM.bus_powered): без питания стоп не держит, перевод и импульс парковки не работают.
## Хозяин навеса C_RoadDevices: хранит список, строит лампы, сейв, регистрируется в CSM. Логика машин (остановка в точке) в C_RoadVehicle.

const KIND_STOP := &"stop"
const KIND_PARKING := &"parking"
const KIND_SENSOR := &"sensor"
const KIND_DRIVE := &"switch_drive"
## XX claude-car CS6 D4: индукционная станция зарядки (заряжает стоящую или едущую шагом над ней машину с приёмником)
const KIND_CHARGER := &"charger"
## XX claude-car CS6 D5: магнит дороги (CarMotion): команда машине с датчиком Холла, когда она проезжает точку
const KIND_MAGNET := &"magnet"
const KINDS: Array[StringName] = [KIND_SENSOR, KIND_DRIVE, KIND_STOP, KIND_PARKING, KIND_CHARGER, KIND_MAGNET]
## Команды магнита (поле command) и условные коды полярности последовательности магнитов CarMotion: стоп N, ограничение скорости S, снятие ограничения SS,
## свет NS, «скоро смена полосы» SN
const CMD_STOP := &"stop"
const CMD_SPEED := &"speed"
const CMD_LIGHT := &"light"
const CMD_LANE := &"lane"
const COMMANDS: Array[StringName] = [CMD_STOP, CMD_SPEED, CMD_LIGHT, CMD_LANE]
const COMMAND_NAMES := {
	CMD_STOP: "Стоп (N)",
	CMD_SPEED: "Скорость (S, SS)",
	CMD_LIGHT: "Свет (NS)",
	CMD_LANE: "Смена полосы впереди (SN)",
}
## Названия для интерфейса (номера каталога Faller)
const NAMES := {
	KIND_SENSOR: "161673 Сенсор",
	KIND_DRIVE: "161677 Перевод",
	KIND_STOP: "161675 Стоп",
	KIND_PARKING: "161674 Парковка",
	KIND_CHARGER: "Станция зарядки",
	KIND_MAGNET: "Магнит",
}
const STOP_WATTS := 1.8      # 150 мА x 12 В, катушка стопа
const SENSOR_WATTS := 0.1
const CHARGER_WATTS := 6.0

var host: C_RoadDevices
var kind: StringName = KIND_STOP
## Положение вдоль маршрута от его начала, ю. Стоп и парковка: стоп-линия, у неё встаёт нос машины; сенсор: центр зоны
var s := 0.0
## Стоп и парковка: для какого направления хода. 0 оба, 1 по маршруту (s растёт), -1 против
var heading := 0
## На каком маршруте сегмента действует (индекс активного маршрута); -1: на любом (общие участки, сенсор у входа)
var route := -1
## Метка группы: связь сенсора с переводом и стопом
var group: StringName = &""
## Сенсор: какой флаг-магнит искать у машины (пусто: любая машина)
var flag: StringName = &""
## Сенсор: полуширина зоны срабатывания вокруг положения, ю
var zone := 2.0
## Стоп: катушка включена
var enabled := true
## Стоп: время остановки, с. 0: держит, пока катушка включена. Больше нуля: после остановки держит столько и отпускает (кратковременно)
var hold_time := 0.0
## XX claude-car CS4f-5: значения, которые накладывает программа контроллера (RoadProgram). program_owner это номер контроллера, 0 нет наложения;
## наложение действует, только пока сегмент подключён к этому контроллеру и контроллер запитан
var program_owner := 0
var program_hold := -1.0      # время остановки стопа вместо hold_time
var program_route := -1       # маршрут, на который привод ведёт все машины вместо выбора по флагам
## D4: станция зарядки и парковка: мощность зарядки (множитель скорости зарядки приёмника машины; у парковки 0: не заряжает) и скорость, до которой
## станция заряжает проезжающую (стоящая и едущая шагом), ю/с. charging: идёт зарядка сейчас (лампа, инфопанель)
var power := 1.0
var crawl := 2.0
var charging := false
## D5: магнит. command: что делает с машиной, читающей магниты (датчик Холла): CMD_STOP останавливает на hold_time секунд, CMD_SPEED ставит предел скорости limit
## (0: снимает предел), CMD_LIGHT включает или выключает свет (light_on), CMD_LANE сообщает «скоро смена полосы». Магнит постоянный: шина не нужна, читает его машина проездом
var command: StringName = &"speed"
var limit := 5.0
var light_on := true
## Перевод: маршрут при срабатывании сенсора и маршрут по умолчанию
var target_route := 1
var idle_route := 0

## Сенсор занят, и какой флаг определил (для инфопанели)
var occupied := false
var detected := ""
## Что сказал последний перевод сегменту (для инфопанели)
var last_action := ""

var _released := {}          # машина -> отпущена (стоп после hold_time, парковка после команды)
var _waited := {}            # машина -> секунд ожидания у стопа
var _seen := {}              # машина -> отпущенная или ждущая уже была центром на куске хозяина
## Вид индикатора на столе (F2, из паспорта RoadDeviceConfig.visual; пусто: по виду навеса). В сейв не пишется, паспорт задаёт его заново
var visual: RoadIndicatorVisual
var _ind: RoadIndicatorFactory.Built
var _lever: Area3D
var _lamp_code := -1


## Навес вида k: значения по умолчанию из паспорта вида (RoadDeviceConfig.for_kind), поверх них словарь d (сейв)
static func make(k: StringName, d: Dictionary = {}) -> RoadDevice:
	var dev := RoadDevice.new()
	dev.kind = k
	var base := RoadDeviceConfig.for_kind(k)
	if base != null:
		dev.apply(base.to_dict())
	dev.apply(d)
	dev.kind = k
	return dev


## Навес из паспорта сегмента (RoadDevicesSettings.devices)
static func make_from_config(cfg: RoadDeviceConfig) -> RoadDevice:
	return RoadDevice.make(cfg.kind(), cfg.to_dict())


## Значения из словаря (паспорт, сейв). Ключи как в to_dict
func apply(d: Dictionary) -> void:
	kind = StringName(d.get("kind", kind))
	s = float(d.get("s", s))
	heading = int(d.get("heading", heading))
	route = int(d.get("route", route))
	group = StringName(d.get("group", group))
	flag = StringName(d.get("flag", flag))
	zone = float(d.get("zone", zone))
	enabled = bool(d.get("enabled", enabled))
	hold_time = float(d.get("hold_time", hold_time))
	target_route = int(d.get("target_route", target_route))
	idle_route = int(d.get("idle_route", idle_route))
	power = float(d.get("power", power))
	crawl = float(d.get("crawl", crawl))
	command = StringName(d.get("command", command))
	limit = float(d.get("limit", limit))
	light_on = bool(d.get("light_on", light_on))
	if d.get("visual") is RoadIndicatorVisual:
		visual = d.get("visual") as RoadIndicatorVisual


func to_dict() -> Dictionary:
	return {"kind": String(kind), "s": s, "heading": heading, "route": route, "group": String(group), "flag": String(flag), "zone": zone,
		"enabled": enabled, "hold_time": hold_time, "target_route": target_route, "idle_route": idle_route, "power": power, "crawl": crawl,
		"command": String(command), "limit": limit, "light_on": light_on}


func display_name() -> String:
	return String(NAMES.get(kind, String(kind)))


## Код полярности магнита: стоп N, ограничение скорости S, снятие ограничения SS, свет NS, смена полосы SN
func polarity_code() -> String:
	match command:
		CMD_STOP:
			return "N"
		CMD_SPEED:
			return "S" if limit > 0.0 else "SS"
		CMD_LIGHT:
			return "NS"
		CMD_LANE:
			return "SN"
	return "?"


## Навес может держать машину (стоп, парковка)
func can_hold() -> bool:
	return host != null and not host.is_inactive() and (kind == KIND_STOP or kind == KIND_PARKING)


## Действует ли навес при активном маршруте сегмента active_route
func applies(active_route: int) -> bool:
	return route < 0 or route == active_route


## Действует ли навес на машину, идущую в направлении dir (знак вдоль маршрута)
func faces(dir: float) -> bool:
	return heading == 0 or signf(dir) == float(heading)


## Действует ли наложение программы контроллера: сегмент подключён к её контроллеру и тот запитан
func program_active() -> bool:
	if program_owner <= 0 or host == null:
		return false
	var c := host.controller()
	return c != null and c.ctrl_id == program_owner and c.powered()


## Снять наложение программы
func clear_program() -> void:
	program_owner = 0
	program_hold = -1.0
	program_route = -1


## Время остановки стопа: от программы контроллера или своё
func hold_time_eff() -> float:
	return program_hold if program_hold >= 0.0 and program_active() else hold_time


## Маршрут, по которому привод перевода (KIND_DRIVE) отправляет машину v: target_route, если у машины есть флаг-магнит датчиков группы привода и привод запитан,
## иначе idle_route, то есть мимо. Остальные виды: -1 (не решает) (CS4g)
func route_for_vehicle(v: C_RoadVehicle) -> int:
	if kind != KIND_DRIVE:
		return -1
	if host == null or not bus_ok():
		return idle_route
	if program_route >= 0 and program_active():
		return program_route   # программа контроллера ведёт всех по кругу, флаги и датчики не смотрим
	if not CSM.group_accepts(group, v, host):
		return idle_route
	return target_route


## Держит ли навес эту машину сейчас
func holds_for(v: C_RoadVehicle) -> bool:
	if not can_hold() or _released.has(v):
		return false
	if kind == KIND_STOP:
		# CS6 A3, ворота G4: без обязательных датчиков (Простой) стоп группы держит сам, занятость датчика не нужна
		return enabled and bus_ok() and (group.is_empty() or not CSM.rules.sensors_required or CSM.group_occupied(group))
	return true   # парковка: постоянный магнит, питание не нужно


## Есть ли питание у хозяина навеса: общая шина или шина контроллера, к которому он подключён (CS4f)
func bus_ok() -> bool:
	return host != null and host.bus_powered()


## Мощность на шине аксессуаров, Вт
func bus_watts() -> float:
	if host == null or host.is_inactive():
		return 0.0
	if kind == KIND_STOP:
		return STOP_WATTS if enabled else 0.0
	if kind == KIND_SENSOR:
		return SENSOR_WATTS
	if kind == KIND_CHARGER:
		return CHARGER_WATTS if enabled else 0.0
	return 0.0   # перевод и парковка питаются только импульсом


## Стоп: включить или выключить катушку
func set_enabled(on: bool) -> void:
	if on == enabled:
		return
	enabled = on
	_update_lamp()
	host.touch()


func toggle() -> void:
	set_enabled(not enabled)


## Парковка: команда «поехали» машинам, которые здесь стоят или подъезжают. Нужна шина. false: не приняли
func release() -> bool:
	if kind != KIND_PARKING or host == null or host.is_inactive() or not bus_ok():
		return false
	for v in CSM.get_vehicles():
		if v.hold_device == self:
			_released[v] = true
	_update_lamp()
	return true


## Перевод: щёлкнули по лампе: переложить стрелку сегмента на другой маршрут (в обход сенсора, если питание есть)
func throw() -> bool:
	var sw := host.entity.get_comp(C_Switch) as C_Switch if host != null else null
	if kind != KIND_DRIVE or sw == null or not bus_ok():
		return false
	return sw.request(-1, &"force")


# ==========================================
# Тик CSM, 20 Гц
# ==========================================

## on_track: ключи это instance_id кусков, на которых сейчас есть машины. vehicles: машины на куске хозяина
func tick(dt: float, vehicles: Array) -> void:
	if host == null or host.is_inactive():
		return
	match kind:
		KIND_SENSOR:
			_tick_sensor(vehicles)
		KIND_STOP:
			_tick_stop(dt, vehicles)
			_prune(vehicles)
		KIND_PARKING:
			_tick_parking_charge(dt, vehicles)
			_prune(vehicles)
		KIND_CHARGER:
			_tick_charger(dt, vehicles)
		KIND_DRIVE:
			_tick_drive()
	_update_lamp()


func _tick_sensor(vehicles: Array) -> void:
	var pc := host.entity.get_comp(C_Path) as C_Path
	var active := pc.active_route if pc != null else 0
	var occ := false
	var found := ""
	if applies(active):
		var by_vehicle := pc != null and pc.per_vehicle_route()
		for v in vehicles:
			if absf(float(v.state.dist) - s) > zone:
				continue
			if by_vehicle and route >= 0 and int(v.state.route) != route:
				continue   # развилка с выбором маршрута машиной: сенсор маршрута видит только машины на нём
			if not flag.is_empty() and not v.has_flag(flag):
				continue
			occ = true
			found = ",".join(v.flags()) if not v.flags().is_empty() else "без флага"
			break
	if occ != occupied:
		occupied = occ
		host.entity.send_event("on_road_sensor_changed", {"occupied": occupied})
		CSM.sensor_changed.emit(self, occupied)
		host.touch()
	detected = found if occ else detected


## D4: станция заряжает машины в зоне вокруг положения, если запитана, включена и машина движется не быстрее crawl. Приёмник машины решает, принять ли заряд
func _tick_charger(dt: float, vehicles: Array) -> void:
	var pc := host.entity.get_comp(C_Path) as C_Path
	var active := pc.active_route if pc != null else 0
	var any := false
	if enabled and bus_ok() and applies(active):
		var by_vehicle := pc != null and pc.per_vehicle_route()
		for v in vehicles:
			if absf(float(v.state.dist) - s) > zone or v.speed > crawl:
				continue
			if by_vehicle and route >= 0 and int(v.state.route) != route:
				continue
			if v.receive_charge(dt, power):
				any = true
	if any != charging:
		charging = any
		host.touch()


## D4: парковка с зарядкой (power > 0): стоящие у неё машины заряжаются, как на станции
func _tick_parking_charge(dt: float, vehicles: Array) -> void:
	var any := false
	if power > 0.0 and bus_ok():
		for v in CSM.get_vehicles():
			if v.hold_device == self and v.mode == C_RoadVehicle.Mode.HALTED and v.receive_charge(dt, power):
				any = true
	if any != charging:
		charging = any
		host.touch()


func _tick_stop(dt: float, vehicles: Array) -> void:
	var hold := hold_time_eff()
	if hold <= 0.0:
		return
	for v in CSM.get_vehicles():   # центр кузова может стоять ещё на предыдущем куске
		if v.hold_device == self and v.mode == C_RoadVehicle.Mode.HALTED and v.halt_reason == &"control":
			_waited[v] = float(_waited.get(v, 0.0)) + dt
			if float(_waited[v]) >= hold:
				_released[v] = true


## Забываем машины, которые уехали с куска или сошли с провода. Отпущенную, чей центр ещё не доехал до куска, помним, иначе стоп поймает её снова
func _prune(vehicles: Array) -> void:
	for dict in [_released, _waited]:
		for v in dict.keys():
			var gone: bool = not is_instance_valid(v) or (v.mode != C_RoadVehicle.Mode.DRIVING and v.mode != C_RoadVehicle.Mode.HALTED)
			if not gone and vehicles.has(v):
				_seen[v] = true
			elif gone or _seen.has(v):
				dict.erase(v)
	for v in _seen.keys():
		if not _released.has(v) and not _waited.has(v):
			_seen.erase(v)


func _tick_drive() -> void:
	var sw := host.entity.get_comp(C_Switch) as C_Switch
	if sw == null or not bus_ok():
		return
	var trig := false
	if group.is_empty():
		for d in host.devices:
			if d.kind == KIND_SENSOR and d.occupied:
				trig = true
	else:
		trig = CSM.group_occupied(group)
	var want := target_route if trig else idle_route
	if program_route >= 0 and program_active():
		want = program_route   # программа контроллера (CS4f-5)
	if sw.route != want and sw.state != C_Switch.State.MOVING:
		var ok := sw.request(want, &"force")
		last_action = "-> %d" % want if ok else "-> %d отказ (занято или нет маршрута)" % want


# ==========================================
# Лампа
# ==========================================

## Точка в координатах узла node, пересчитанная в координаты сущности хозяина по цепочке родителей (дерево сцены может ещё не быть собрано)
func _in_entity(node: Node3D, p: Vector3) -> Vector3:
	var xf := Transform3D.IDENTITY
	var cur: Node = node
	while cur != null and cur != host.entity:
		if cur is Node3D:
			xf = (cur as Node3D).transform * xf
		cur = cur.get_parent()
	return xf * p


## Индикатор и область клика на сущности хозяина в точке навеса (боком от полотна, за краем основания), зовёт хозяин. F2: вместо кубика опора, табличка и лампы из примитивов
## (`RoadIndicatorFactory`) или модель из паспорта; лицом к полотну (корень повёрнут к оси полотна, у двусторонней дороги полотно общее). Лампа и область клика те же по именам
## (`DeviceLamp<i>` теперь корень индикатора, `DeviceLever<i>` область клика на слое handles), состояние по коду лампы
func build_indicator(index: int) -> void:
	var path := host.entity.get_comp(C_Path) as C_Path
	var curve := host.route_curve(route)
	var at := Vector3.ZERO
	if curve != null and curve.get_baked_length() > 0.0 and path != null and path.path_node != null:
		at = _in_entity(path.path_node, curve.sample_baked(clampf(s, 0.0, curve.get_baked_length())))
	var side := (path.bed_half_width() if path != null else 2.5) + C_RoadDevices.LAMP_OUT + float(index) * C_RoadDevices.LAMP_SIZE * 1.3
	var y := path.head_height() if path != null else 0.3
	_ind = RoadIndicatorFactory.build(RoadIndicatorFactory.style_for(kind, route, visual), visual)
	_ind.root.name = "DeviceLamp%d" % index
	_ind.root.position = Vector3(at.x + side, at.y + y, at.z)
	_ind.root.rotation.y = -PI * 0.5   # лицом (+Z индикатора) к полотну (-X сущности)
	host.entity.add_child(_ind.root)
	if kind != KIND_SENSOR and kind != KIND_MAGNET:
		_lever = Area3D.new()
		_lever.name = "DeviceLever%d" % index
		_lever.set_meta(&"road_lever", true)
		_lever.set_meta(&"road_device_index", index)
		_lever.collision_layer = 0 if host.is_inactive() else Global.active_layers([&"handles"])
		_lever.collision_mask = 0
		_lever.monitoring = false
		var shape := CollisionShape3D.new()
		var box := BoxShape3D.new()
		box.size = Vector3.ONE * C_RoadDevices.LEVER_SIZE
		shape.shape = box
		_lever.add_child(shape)
		_lever.position = _ind.root.transform * _ind.click
		host.entity.add_child(_lever)
	_lamp_code = -1
	_update_lamp()


func free_indicator() -> void:
	for n in [_ind.root if _ind != null else null, _lever]:
		if n != null and is_instance_valid(n):
			if n.get_parent() != null:
				n.get_parent().remove_child(n)   # имя освобождается сразу: новый DeviceLamp<i> не переименуется, пока старый ждёт конца кадра
			n.queue_free()
	_ind = null
	_lever = null


func set_lever_active(on: bool) -> void:
	if _lever != null and is_instance_valid(_lever):
		_lever.collision_layer = Global.active_layers([&"handles"]) if on else 0


## 0 нет питания, 1 красная, 2 зелёная, 3 оранжевая, 4 яркая оранжевая, 5 синяя, 6 голубая
func _compute_lamp_code() -> int:
	if host == null or host.is_inactive():
		return 0
	match kind:
		KIND_STOP:
			if not bus_ok():
				return 0
			return 1 if (enabled and (group.is_empty() or CSM.group_occupied(group))) else 2
		KIND_PARKING:
			for v in CSM.get_vehicles():
				if v.hold_device == self and v.mode == C_RoadVehicle.Mode.HALTED:
					return 4
			return 3
		KIND_CHARGER:
			if not bus_ok() or not enabled:
				return 0
			return 2 if charging else 3
		KIND_MAGNET:
			return 3
		KIND_SENSOR:
			return 1 if occupied else 2
		KIND_DRIVE:
			if not bus_ok():
				return 0
			var sw := host.entity.get_comp(C_Switch) as C_Switch
			return 6 if (sw != null and sw.route == target_route and target_route != idle_route) else 5
	return 0


func _update_lamp() -> void:
	if _ind == null:
		return
	var code := _compute_lamp_code()
	if code == _lamp_code:
		return
	_lamp_code = code
	RoadIndicatorFactory.apply_code(_ind, code)
