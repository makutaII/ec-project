extends Node
# class_name не задаём: это синглтон CSM (autoload), как TGM, LYM и PGM
###########################
## CSM. Менеджер системы машин (autoload), ATTN_28 CS2 и CS3
###########################
## Хранит машины (C_RoadVehicle регистрируется сам при готовности сущности) и гоняет решения с частотой TICK_HZ.
## Положение машина интегрирует сама каждый физический кадр (C_RoadVehicle._physics_process), а решения (целевая скорость,
## остановиться на конце дороги, поехать снова, потеря полосы) и проверка аварий считаются здесь реже: 20 Гц, как в Wunderland (ATTN_28 §28.6).
## Авария (CS3, Р7): контроля дистанции нет, поэтому машина, догнавшая другую, врезается. Перекрытие кузовов ищется в тике по сетке
## ячеек CELL (соседние ячейки), а не перебором всех пар: стоимость растёт с числом машин линейно.
## Навесы дороги (CS4a, CS4c): C_RoadDevices каждого сегмента регистрируется сам, CSM отдаёт его машинам по куску дороги (devices_of), гоняет тик
## навесов (сенсор, перевод, стоп с временем остановки) и хранит занятость групп для автоматики «занято, значит стоп».

## Частота решений, Гц
const TICK_HZ := 20.0
const TICK := 1.0 / TICK_HZ
## Размер ячейки сетки аварий, ю (больше длины кузова)
const CELL := 6.0
## Кузова считаются чуть меньше, чтобы касание без перекрытия не было аварией
const BODY_SHRINK := 0.95
## Удар при аварии: упругость разлёта и на сколько самое большее раздвигаем сбитые машины перед передачей физике, ю
const CRASH_BOUNCE := 0.3
const CRASH_SEPARATE_MAX := 1.0
## Поезд: вагон медленнее этого считается стоящим (ю/с); скорость сбитой машины в долях скорости вагона вдоль хода и вбок с пути
const TRAIN_MIN_SPEED := 0.3
const TRAIN_KICK := 1.2
const TRAIN_SIDE := 0.3
## Разница высот, выше которой машины на разных уровнях (эстакада над дорогой) не сталкиваются, ю
const LEVEL_GAP := 1.5

## ⚡ Тик решений. dt это прошедшее с прошлого тика время, с
signal ticked(dt: float)
## ⚡ Авария двух машин. culprit врезалась (догнала), victim пострадала; при лобовом culprit более быстрая.
## reason: &"rear_end", &"head_on", &"side"
signal crashed(culprit: C_RoadVehicle, victim: C_RoadVehicle, reason: StringName)
## XX claude-car C4: машина врезалась в обломок уже идущей аварии (цепочка): новой аварии нет, машина вступает в группу
signal crash_joined(vehicle: C_RoadVehicle, debris: C_RoadVehicle, group: int)
## Сколько аварий было с начала сессии
var crash_count := 0
## XX claude-car C4: группы аварий. Номер -> {id, culprit, victim, reason, members (машины в аварии), chain (сколько присоединилось), names (виновная и пострадавшая первой аварии)}.
## Группа живёт, пока в аварии хотя бы одна её машина; столкновения с обломком этой группы входят в неё
var crash_groups: Dictionary = {}
var _next_crash_group := 1

## ⚡ Датчик сменил состояние
signal sensor_changed(device: RoadDevice, occupied: bool)

var _vehicles: Array[C_RoadVehicle] = []
var _devices: Dictionary = {}      # instance_id куска дороги -> C_RoadDevices
var _groups_occupied: Dictionary = {}   # метка группы -> занят ли какой-либо датчик группы
var _controllers: Dictionary = {}   # номер -> C_RoadController (CS4f)
## XX claude-car CS4g, CS6 A2: контроль дистанции между машинами. Теперь это опция правил `distance_assist` (G2, помощь без устройства на машине): включена в «Простом» и «Стандарте»,
## в «Реалистичном» выключена (нужен ИК-датчик или цифровой контроллер). Выключена: машина не держит дистанцию и догнавшая врезается (Р7). Переключатель на странице «Игра»,
## из Sidedock убран. Свойство оставлено, чтобы прежний код и тесты читали и писали одно значение
## XX claude-car C1: индекс движения (машины по куску и маршруту по возрастанию dist), строится раз за тик перед решениями машин. Потребители: шаг C2
var traffic := TrafficIndex.new()
## XX claude-car C3: время зон конфликта (накапливается по тикам, для тайм-аута ожидания) и куски с зонами (id -> C_Path)
var zone_time := 0.0
## XX claude-car B1: живые цифровые контроллеры (номер -> C_DigitalController)
var _digital: Dictionary = {}
var _next_digital_id := 1
var _zone_paths: Dictionary = {}

var keep_distance: bool:
	get:
		return rules.distance_assist
	set(v):
		set_option(&"distance_assist", v)
## XX claude-car S1: журнал последних аварий (до CRASH_LOG_MAX): время, причина, скорость, снимки обеих машин с ограничениями, которые они видели
const CRASH_LOG_MAX := 20
var crash_log: Array[Dictionary] = []
## XX claude-car R3: левостороннее движение (опция настроек игры, по умолчанию правостороннее). Меняет местами направления полос двустороннего куска
var left_hand := false

## XX claude-car A1: правила автодорог (уровни сложности, ATTN_28 CS6). Пока только хранятся и пишутся в сейв, ворота над логикой ставят шаги A2 и A3
var rules: CarRules = CarPresets.make(CarPresets.STANDARD)
signal rules_changed()


## XX claude-car R3d: значение настройки игры «Левостороннее движение» читается при старте (Settings грузится раньше CSM)
func _ready() -> void:
	left_hand = bool(Settings.get_value("game", "left_hand", false))


## Применить правила целиком (выбор пресета, загрузка сейва)
func apply_rules(r: CarRules) -> void:
	rules = r if r != null else CarPresets.make(CarPresets.STANDARD)
	rules_changed.emit()


func apply_preset(id: StringName) -> void:
	apply_rules(CarPresets.make(id))


## Поменять одну опцию правил (страница «Игра»). Пресет пересчитывается: равны опции пресету, остаётся он, иначе «custom»
func set_option(key: StringName, value: Variant) -> void:
	if not CarRules.OPTION_KEYS.has(key):
		return
	var r := CarRules.from_dict(rules.to_dict())
	r.set(key, value)
	r.preset = CarPresets.identify(r)
	rules = r
	rules_changed.emit()


## Состояние для сейва (SavedGame.car_rules)
func save_state() -> Dictionary:
	return {"rules": rules.to_dict()}


## Загрузка из сейва. Пусто (сейв до CS6): «Стандарт»
func load_state(d: Dictionary) -> void:
	apply_rules(CarRules.from_dict(d["rules"]) if d.has("rules") else CarPresets.make(CarPresets.STANDARD))


## Сменить сторону движения (окно настроек, R3d): пишет настройку, пересобирает полосы всех двусторонних кусков (C_RoadLanes, группа road_lanes) и
## разворачивает машины, стоящие на двусторонних кусках, по новому направлению их полос (посадка сбрасывает скорость). Односторонние куски не затронуты.
## notify: показать тост (при старте и в тестах не нужен)
func set_left_hand(on: bool, notify := true) -> void:
	if on == left_hand:
		return
	left_hand = on
	Settings.set_value("game", "left_hand", on)
	for c in get_tree().get_nodes_in_group(&"road_lanes"):
		if c is C_RoadLanes:
			(c as C_RoadLanes).rebuild()
	var turned := 0
	for v in get_vehicles():
		if v.mode == C_RoadVehicle.Mode.OFF_ROAD or not v.state.has("track"):
			continue
		var track := v.state.track as Entity
		var pc := track.get_comp(C_Path) as C_Path if track != null else null
		if pc == null or not (pc.has_lanes() or pc.lane_dir(0) != 0):   # E1: U-разворот тоже меняет направление
			continue
		var old := float(v.state.dir)
		if v.snap_to(track, int(v.state.route), float(v.state.dist), Vector3.FORWARD) and float(v.state.dir) != old:
			turned += 1
	if notify:
		var text := "Левостороннее движение" if on else "Правостороннее движение"
		if turned > 0:
			text += ". Машины на двусторонних дорогах развёрнуты: %d" % turned
		Toasts.say(text, Toasts.INFO, Toasts.DEFAULT_SECONDS, &"hand")
var _next_controller_id := 1
var _acc := 0.0
var _step_usec := 0


func register(v: C_RoadVehicle) -> void:
	if v != null and not _vehicles.has(v):
		_vehicles.append(v)


func unregister(v: C_RoadVehicle) -> void:
	_vehicles.erase(v)


## Живые машины (без удаляемых)
func get_vehicles() -> Array[C_RoadVehicle]:
	var res: Array[C_RoadVehicle] = []
	for v in _vehicles:
		if is_instance_valid(v) and not v.is_queued_for_deletion():
			res.append(v)
	return res


func count() -> int:
	return get_vehicles().size()


## XX claude-car CS4b. Сколько машин сейчас на этом куске дороги (на полосе, не в драге): замок развилки.
## free_start, free_end (CS4c): участки у входа и выхода, где маршруты совпадают (расстояние от начала и от конца маршрута), машина в них
## замка не держит: перекладка под ней безопасна, она просто остаётся на другой кривой (C_RoadVehicle._resync_curve)
func vehicles_on(track: Entity, free_start := 0.0, free_end := 0.0) -> int:
	var n := 0
	for v in _vehicles:
		if not is_instance_valid(v) or v.mode == C_RoadVehicle.Mode.OFF_ROAD or not v.state.has("track") or v.state.track != track:
			continue
		if free_start > 0.0 or free_end > 0.0:
			var len_v := v.route_length()
			var dist_v := float(v.state.dist)
			if dist_v <= free_start or len_v - dist_v <= free_end:
				continue
		n += 1
	return n


## XX claude-car CS4c. Хозяин навесов куска дороги (C_RoadDevices) или null
func devices_of(track: Entity) -> C_RoadDevices:
	if track == null or not is_instance_valid(track):
		return null
	var h = _devices.get(track.get_instance_id())
	if h == null or not is_instance_valid(h):
		return null
	return h as C_RoadDevices


func register_devices(h: C_RoadDevices) -> void:
	if h != null and h.entity != null:
		_devices[h.entity.get_instance_id()] = h


func unregister_devices(h: C_RoadDevices) -> void:
	if h != null and h.entity != null and _devices.get(h.entity.get_instance_id()) == h:
		_devices.erase(h.entity.get_instance_id())


# XX claude-car CS4f. Контроллеры сети дорог: у каждого своя шина аксессуаров, навесы подключаются к нему по номеру

## Контроллер регистрируется при готовности сущности. Номер 0 или занятый другим живым контроллером заменяется свободным
func register_controller(c: C_RoadController) -> void:
	if c == null:
		return
	var other = _controllers.get(c.ctrl_id)
	if c.ctrl_id <= 0 or (other != null and other != c and is_instance_valid(other)):
		while _controllers.has(_next_controller_id) and is_instance_valid(_controllers[_next_controller_id]):
			_next_controller_id += 1
		c.ctrl_id = _next_controller_id
	_controllers[c.ctrl_id] = c
	_next_controller_id = maxi(_next_controller_id, c.ctrl_id + 1)


func unregister_controller(c: C_RoadController) -> void:
	if c != null and _controllers.get(c.ctrl_id) == c:
		_controllers.erase(c.ctrl_id)


## Контроллер с этим номером или null
func controller_by_id(id: int) -> C_RoadController:
	var c = _controllers.get(id)
	return c as C_RoadController if c != null and is_instance_valid(c) else null


## Живые контроллеры по возрастанию номера
func controllers() -> Array[C_RoadController]:
	var res: Array[C_RoadController] = []
	var ids := _controllers.keys()
	ids.sort()
	for id in ids:
		var c := controller_by_id(int(id))
		if c != null:
			res.append(c)
	return res


## Хозяева навесов, подключённые к контроллеру с этим номером
func hosts_of_controller(id: int) -> Array[C_RoadDevices]:
	var res: Array[C_RoadDevices] = []
	if id <= 0:
		return res
	for k in _devices.keys():
		var h := _devices[k] as C_RoadDevices
		if h != null and is_instance_valid(h) and h.effective_controller_id() == id:
			res.append(h)
	return res


## Подходит ли машина v датчикам группы group (CS4g): хотя бы один сенсор группы без флага или с флагом, который есть у машины. Пустая группа: сенсоры самого хозяина host
func group_accepts(group: StringName, v: C_RoadVehicle, host: C_RoadDevices) -> bool:
	# CS6 A3, ворота G4: датчиков в группе нет и они не обязательны (Простой): подходит машина с флагом, равным названию группы (автобус для группы bus)
	if not rules.sensors_required and not group.is_empty() and not _group_has_sensor(group):
		return v.has_flag(group)
	var hosts: Array = [host] if group.is_empty() else _devices.values()
	for h in hosts:
		if h == null or not is_instance_valid(h):
			continue
		for d in (h as C_RoadDevices).devices:
			if d.kind == RoadDevice.KIND_SENSOR and (group.is_empty() or d.group == group) and (d.flag.is_empty() or v.has_flag(d.flag)):
				return true
	return false


func _group_has_sensor(group: StringName) -> bool:
	for h in _devices.values():
		if h == null or not is_instance_valid(h):
			continue
		for d in (h as C_RoadDevices).devices:
			if d.kind == RoadDevice.KIND_SENSOR and d.group == group:
				return true
	return false


## Занят ли какой-либо датчик группы (по состоянию последнего тика)
func group_occupied(group: StringName) -> bool:
	return bool(_groups_occupied.get(group, false))


## Замер: машины прибавляют сюда время своего физического шага, мкс. Бенч забирает через take_step_usec
func add_step_usec(us: int) -> void:
	_step_usec += us


func take_step_usec() -> int:
	var us := _step_usec
	_step_usec = 0
	return us


## Снимок движения: индекс положений и брони зон конфликта по планам пути всех машин (C1, C3). Тик зовёт его перед решениями машин;
## вызов вне тика (тесты, отладка) нужен, чтобы увидеть положения, изменённые вручную
func refresh_traffic(dt := 0.0) -> void:
	traffic.rebuild(_vehicles)
	zone_time += dt
	if _zone_paths.is_empty():
		return
	var live: Array[ConflictZone] = []
	for id in _zone_paths.keys():
		var p = _zone_paths[id]
		if not is_instance_valid(p):
			_zone_paths.erase(id)
			continue
		for z in (p as C_Path).conflict_zones():
			z.begin()
			live.append(z)
	for v in _vehicles:
		if is_instance_valid(v):
			v.register_zones()
	for z in live:
		z.finish()


## Кусок с зонами конфликта сообщает о себе при построении (карман остановки)
func register_zone_path(p: C_Path) -> void:
	_zone_paths[p.get_instance_id()] = p


func has_zones() -> bool:
	return not _zone_paths.is_empty()


## Зоны конфликта куска (пусто, если их нет)
func zones_of(track: Entity) -> Array[ConflictZone]:
	var none: Array[ConflictZone] = []
	if _zone_paths.is_empty() or track == null or not is_instance_valid(track):
		return none
	var p := track.get_comp(C_Path) as C_Path
	if p == null or not _zone_paths.has(p.get_instance_id()):
		return none
	return p.conflict_zones()


# XX claude-car B1. Цифровые контроллеры: цифровая «голова» машин (контроль дистанции и очередь на слиянии) работает, пока запитан хотя бы один

func register_digital(c: C_DigitalController) -> void:
	if c == null:
		return
	var other = _digital.get(c.dig_id)
	if c.dig_id <= 0 or (other != null and other != c and is_instance_valid(other)):
		while _digital.has(_next_digital_id) and is_instance_valid(_digital[_next_digital_id]):
			_next_digital_id += 1
		c.dig_id = _next_digital_id
	_digital[c.dig_id] = c
	_next_digital_id = maxi(_next_digital_id, c.dig_id + 1)


func unregister_digital(c: C_DigitalController) -> void:
	if c != null and _digital.get(c.dig_id) == c:
		_digital.erase(c.dig_id)


## Живые цифровые контроллеры по возрастанию номера
func digital_controllers() -> Array[C_DigitalController]:
	var res: Array[C_DigitalController] = []
	var ids := _digital.keys()
	ids.sort()
	for id in ids:
		var c = _digital[id]
		if c != null and is_instance_valid(c):
			res.append(c as C_DigitalController)
	return res


## Цифровая система работает: виртуальный контроллер «Простого» или хотя бы один запитанный цифровой контроллер на столе
func digital_active() -> bool:
	if rules.virtual_controller:
		return true
	for c in _digital.values():
		if is_instance_valid(c) and (c as C_DigitalController).powered():
			return true
	return false


## Контроль дистанции включён: помощь `distance_assist` или цифровая система
func distance_on() -> bool:
	return rules.distance_assist or digital_active()


## Очередь на слиянии включена: помощь `merge_assist` или цифровая система
func merge_on() -> bool:
	return rules.merge_assist or digital_active()


## Тайм-аут ожидания в зонах конфликта, с: у цифровой системы `emergency_timeout` (если не ноль), иначе постоянный
func zone_timeout() -> float:
	if rules.emergency_timeout > 0.0 and digital_active():
		return rules.emergency_timeout
	return ConflictZone.WAIT_TIMEOUT


# XX claude-car C5. Харнесс сценариев: прогон мира с метриками без участия игрока

## Шагает мир `seconds` игровых секунд от этого вызова (по тикам CSM) и собирает метрики в `run` (`TrafficRun`, если не передан, создаётся). speed: ускорение времени (Engine.time_scale), на результат не влияет.
## until: необязательное условие досрочного конца (Callable без аргументов, true: хватит). Корутина: `var run := await CSM.run_for(30.0, 4.0)`
func run_for(seconds: float, speed := 1.0, run: TrafficRun = null, until := Callable()) -> TrafficRun:
	if run == null:
		run = TrafficRun.new()
	var old_scale := Engine.time_scale
	Engine.time_scale = maxf(speed, 0.1)
	run.begin()
	var guard := int(seconds * Engine.physics_ticks_per_second) * 3 + 600   # на случай, если тики CSM встали
	var until_time := run.time + seconds   # секунды считаются от этого вызова: один прогон можно продолжать несколькими вызовами
	while run.time < until_time and guard > 0:
		await get_tree().physics_frame
		guard -= 1
		if until.is_valid() and until.call():
			break
	run.end()
	Engine.time_scale = old_scale
	return run


func _physics_process(delta: float) -> void:
	_acc += delta
	if _acc < TICK:
		return
	var dt := _acc
	_acc = 0.0
	refresh_traffic(dt)   # C1: снимок положений на начало тика, решения всех машин считаются по одному и тому же снимку; C3: брони зон конфликта
	var alive: Array[C_RoadVehicle] = []
	for v in _vehicles:
		if is_instance_valid(v):
			alive.append(v)
			v.decide(dt)
			v.track_idle(dt)   # B1: простой для списка застрявших
	_vehicles = alive
	_update_controls(dt)
	_check_crashes()
	_check_trains()
	ticked.emit(dt)


# ==========================================
# Управляющие элементы
# ==========================================

func _update_controls(dt: float) -> void:
	if _devices.is_empty():
		return
	var by_track := {}
	for v in _vehicles:
		if v.mode != C_RoadVehicle.Mode.OFF_ROAD and v.state.has("track") and is_instance_valid(v.state.track):
			var id: int = (v.state.track as Object).get_instance_id()
			if not by_track.has(id):
				by_track[id] = []
			(by_track[id] as Array).append(v)
	var groups := {}
	for id in _devices.keys():
		var h: C_RoadDevices = _devices[id]
		if not is_instance_valid(h):
			_devices.erase(id)
			continue
		h.tick(dt, by_track.get(id, []))
		for d in h.devices:
			if d.kind == RoadDevice.KIND_SENSOR and not d.group.is_empty() and d.occupied:
				groups[d.group] = true
	_groups_occupied = groups


# ==========================================
# Аварии
# ==========================================

func _check_crashes() -> void:
	_prune_crash_groups()   # C4
	if not rules.crashes:   # CS6 A2, ворота G3: в «Простом» машины не бьются (перекрытие кузовов аварией не считается)
		return
	var grid := {}
	var list: Array[C_RoadVehicle] = []
	for v in _vehicles:
		if v.mode == C_RoadVehicle.Mode.OFF_ROAD or v.mode == C_RoadVehicle.Mode.FREE or v.is_held() or not v.entity.is_inside_tree():
			continue
		list.append(v)
		var p := v.entity.global_position
		var key := Vector2i(floori(p.x / CELL), floori(p.z / CELL))
		if not grid.has(key):
			grid[key] = []
		(grid[key] as Array).append(v)
	var reach := 1 if get_tree().get_nodes_in_group(&"trailers").is_empty() else 4   # прицеп уходит далеко от тягача
	for a in list:
		var pa := a.entity.global_position
		var ka := Vector2i(floori(pa.x / CELL), floori(pa.z / CELL))
		for ox in range(-reach, reach + 1):
			for oz in range(-reach, reach + 1):
				var cell: Array = grid.get(Vector2i(ka.x + ox, ka.y + oz), [])
				for b in cell:
					if b.get_instance_id() <= a.get_instance_id():
						continue   # каждую пару один раз
					_check_pair(a, b)


## Вагон (сущность с шасси), которому принадлежит тело; null, если это не вагон
func wagon_of(node: Node) -> Entity:
	while node != null and not node is Entity:
		node = node.get_parent()
	var e := node as Entity
	return e if e != null and e.has_comp(C_Chassis) else null


func _check_pair(a: C_RoadVehicle, b: C_RoadVehicle) -> void:
	for v: C_RoadVehicle in [a, b]:   # могла сойти с провода на этом же тике
		if v.mode == C_RoadVehicle.Mode.FREE or v.mode == C_RoadVehicle.Mode.OFF_ROAD:
			return
	var a_dead := a.mode == C_RoadVehicle.Mode.CRASHED
	var b_dead := b.mode == C_RoadVehicle.Mode.CRASHED
	if a_dead and b_dead:
		return
	var hit := _overlap_of(a, b)
	if hit.is_empty():
		return
	# коробки, которые пересеклись: кузов машины или её прицепа
	var pa: Vector3 = hit[0][0]
	var fa: Vector2 = hit[0][1]
	var la: float = hit[0][2]
	var wa: float = hit[0][3]
	var pb: Vector3 = hit[1][0]
	var fb: Vector2 = hit[1][1]
	var lb: float = hit[1][2]
	var wb: float = hit[1][3]
	var same := fa.dot(fb)
	var reason := &"side"
	if same > 0.5:
		reason = &"rear_end"
	elif same < -0.5:
		reason = &"head_on"
	# C4: виновник. Обломок никогда не виноват: виновна машина, которая в него въехала. Иначе по очерёдности на оси движения:
	# сзади идущая при попутной аварии, при встречной та, что быстрее, при боковой та, чьим носом пробит бок другой (нос внутри кузова другой)
	var culprit := a
	var victim := b
	var rel := 0.0
	if a_dead or b_dead:
		culprit = b if a_dead else a
		victim = a if a_dead else b
		rel = culprit.speed
	else:
		match reason:
			&"rear_end":
				var ahead := Vector2(pb.x - pa.x, pb.z - pa.z).dot(fa) > 0.0
				culprit = a if ahead else b
				victim = b if ahead else a
				rel = maxf(culprit.speed - victim.speed, 0.0)
			&"head_on":
				culprit = _faster(a, b)
				victim = b if culprit == a else a
				rel = a.speed + b.speed
			_:
				var a_hits := _front_inside(pa, fa, la, pb, fb, lb, wb)
				var b_hits := _front_inside(pb, fb, lb, pa, fa, la, wa)
				if a_hits != b_hits:
					culprit = a if a_hits else b
				else:
					culprit = _faster(a, b)
				victim = b if culprit == a else a
				rel = sqrt(a.speed * a.speed + b.speed * b.speed)
	# Скорости до удара: set_crashed их обнулит
	var vc := -culprit.entity.global_basis.z * culprit.speed
	var vv := -victim.entity.global_basis.z * victim.speed
	# C4: цепочка. Удар в обломок идущей аварии входит в её группу: новой аварии нет, тост один на группу
	var gid := int(victim.crash.get("group", 0)) if victim.mode == C_RoadVehicle.Mode.CRASHED else 0
	if gid > 0 and crash_groups.has(gid):
		var g: Dictionary = crash_groups[gid]
		culprit.set_crashed(reason, &"culprit", victim, rel, gid)
		(g.members as Array).append(culprit)
		g.chain = int(g.chain) + 1
		_log_crash(culprit, victim, reason, rel, gid, true)
		crash_joined.emit(culprit, victim, gid)
		_toast_crash(culprit, victim, reason, rel, g)
		_derail_crashed(culprit, victim, vc, vv, rel)
		return
	gid = _next_crash_group
	_next_crash_group += 1
	var group := {"id": gid, "culprit": culprit.type_name(), "victim": victim.type_name(), "reason": reason, "members": [culprit, victim], "chain": 0}
	crash_groups[gid] = group
	culprit.set_crashed(reason, &"culprit", victim, rel, gid)
	victim.set_crashed(reason, &"victim", culprit, rel, gid)
	crash_count += 1
	_log_crash(culprit, victim, reason, rel, gid, false)
	crashed.emit(culprit, victim, reason)
	_toast_crash(culprit, victim, reason, rel, group)
	_derail_crashed(culprit, victim, vc, vv, rel)


## Первая пересёкшаяся пара коробок двух составов на одном уровне: [коробка a, коробка b] или пусто
func _overlap_of(a: C_RoadVehicle, b: C_RoadVehicle) -> Array:
	for ba in _boxes_of(a):
		for bb in _boxes_of(b):
			if absf((ba[0] as Vector3).y - (bb[0] as Vector3).y) > LEVEL_GAP:
				continue   # разные уровни (эстакада)
			if _boxes_overlap(ba[0], ba[1], ba[2], ba[3], bb[0], bb[1], bb[2], bb[3]):
				return [ba, bb]
	return []


## Коробки состава [центр, курс, длина, ширина]: сама машина и её прицеп. Высота центра у всех на уровне дороги
func _boxes_of(v: C_RoadVehicle) -> Array:
	var res := [[v.entity.global_position, _flat(-v.entity.global_basis.z), v.body_length(), v.body_width()]]
	var t := C_Trailer.towed_by(get_tree(), v.entity)
	if t != null:
		var box := t.world_box()
		var at: Vector3 = box[0]
		at.y = t.entity.global_position.y
		box[0] = at
		res.append(box)
	return res


## Сильный удар (rel не меньше CarConfig.crash_derail_speed машины): она сходит с провода и получает скорость по обмену импульсом
## вдоль линии центров. Слабый удар или 0 в паспорте: машина стоит на проводе, как раньше
func _derail_crashed(a: C_RoadVehicle, b: C_RoadVehicle, va: Vector3, vb: Vector3, rel: float) -> void:
	var off_a := a.crash_derail_speed() > 0.0 and rel >= a.crash_derail_speed()
	var off_b := b.crash_derail_speed() > 0.0 and rel >= b.crash_derail_speed()
	if not off_a and not off_b:
		return
	var n := b.entity.global_position - a.entity.global_position
	n.y = 0.0
	n = n.normalized() if n.length_squared() > 0.0001 else -a.entity.global_basis.z
	var ma := a.body_mass()
	var mb := b.body_mass()
	var closing := maxf((va - vb).dot(n), 0.0)
	var j := (1.0 + CRASH_BOUNCE) * closing / (1.0 / ma + 1.0 / mb)
	# Кузова уже перекрылись: раздвигаем, иначе физика разбросает их взрывом
	var pen := clampf(_half_extent(a, n) + _half_extent(b, n) - absf((b.entity.global_position - a.entity.global_position).dot(n)), 0.0, CRASH_SEPARATE_MAX)
	var share := 0.5 if off_a and off_b else 1.0
	if off_a:
		a.entity.global_position -= n * pen * share
		a.derail(va - n * (j / ma), false)
	if off_b:
		b.entity.global_position += n * pen * share
		b.derail(vb + n * (j / mb), false)


## Полуразмер кузова вдоль горизонтального направления n
static func _half_extent(v: C_RoadVehicle, n: Vector3) -> float:
	var f := -v.entity.global_basis.z
	f.y = 0.0
	f = f.normalized()
	return absf(n.dot(f)) * v.body_length() * 0.5 + absf(n.dot(f.cross(Vector3.UP))) * v.body_width() * 0.5


## Машина и вагон (ATTN_28 §28.12, этап 2). Поезд не реагирует. Едущий вагон сбивает любую машину с провода или с места и даёт ей
## свою скорость; машина, въехавшая в стоящий, разбивается (сходит по CarConfig.crash_derail_speed). Коробка машины против тел слоя
## trains: высота отсекает эстакаду над путями. Правило crashes выключено: проверки нет
func _check_trains() -> void:
	if not rules.crashes:
		return
	var space := get_viewport().get_world_3d().direct_space_state
	var box := BoxShape3D.new()
	var params := PhysicsShapeQueryParameters3D.new()
	params.shape = box
	params.collision_mask = Global.active_layers([&"trains"])
	for v in get_vehicles():
		if v.is_held() or v.body == null or not v.entity.is_inside_tree():
			continue
		var h := v.body_height() * 0.8
		box.size = Vector3(v.body_width() * BODY_SHRINK, h, v.body_length() * BODY_SHRINK)
		var f := _flat(-v.entity.global_basis.z)
		params.transform = Transform3D(Basis.looking_at(Vector3(f.x, 0.0, f.y), Vector3.UP), v.entity.global_position + Vector3.UP * (h * 0.5 + 0.1))
		for hit in space.intersect_shape(params, 4):
			var wagon := wagon_of(hit.get("collider") as Node)
			if wagon != null:
				_train_contact(v, wagon)
				break


func _train_contact(v: C_RoadVehicle, wagon: Entity) -> void:
	var vis := wagon.get_comp(C_TrainVisual) as C_TrainVisual
	var rb := vis.rb if vis != null else null
	if rb == null:
		return
	var chassis := wagon.get_comp(C_Chassis) as C_Chassis
	var wv := rb.linear_velocity   # сошедший вагон
	if rb.freeze:   # на рельсах тело заморожено, скорость знает шасси
		wv = chassis.current_velocity_3d if absf(chassis.current_speed) >= TRAIN_MIN_SPEED else Vector3.ZERO
	wv.y = 0.0
	var on_wire := v.mode == C_RoadVehicle.Mode.DRIVING or v.mode == C_RoadVehicle.Mode.HALTED
	var wspeed := wv.length()
	if wspeed < TRAIN_MIN_SPEED:
		if v.mode == C_RoadVehicle.Mode.DRIVING and v.speed > TRAIN_MIN_SPEED:   # въехала в стоящий вагон
			var rel := v.speed
			var nose := -v.entity.global_basis.z
			_train_record(v, wagon, rel)
			if v.crash_derail_speed() > 0.0 and rel >= v.crash_derail_speed():
				v.derail(-nose * rel * CRASH_BOUNCE, false)
		return
	var dir := wv / wspeed
	var car_v := -v.entity.global_basis.z * v.speed if on_wire else v.body_velocity()
	if car_v.dot(dir) >= wspeed:
		return   # уже отлетает быстрее вагона
	var rel_speed := (wv - car_v).length()
	if on_wire:
		_train_record(v, wagon, rel_speed)
	var side := v.entity.global_position - rb.global_position
	side.y = 0.0
	side = side.slide(dir)
	side = side.normalized() if side.length_squared() > 0.01 else Vector3.ZERO
	_train_separate(v, rb, dir)
	v.derail(dir * (wspeed * TRAIN_KICK) + side * (wspeed * TRAIN_SIDE), false)


## Вывести машину из кузова вагона по короткой стороне (вперёд по ходу или вбок), не дальше CRASH_SEPARATE_MAX
func _train_separate(v: C_RoadVehicle, rb: RigidBody3D, dir: Vector3) -> void:
	var half := Vector2.ZERO   # полудлина и полуширина вагона по первой коробке тела
	for node in rb.find_children("*", "CollisionShape3D", true, false):
		var cs := node as CollisionShape3D
		if cs.shape is BoxShape3D:
			var size := (cs.shape as BoxShape3D).size
			half = Vector2(size.z, size.x) * 0.5
			break
	if half == Vector2.ZERO:
		return
	var d := v.entity.global_position - rb.global_position
	d.y = 0.0
	var fwd := -rb.global_basis.z
	fwd.y = 0.0
	fwd = fwd.normalized()
	var right := fwd.cross(Vector3.UP)
	var along := d.dot(fwd)
	var across := d.dot(right)
	var pen_along := half.x + _half_extent(v, fwd) - absf(along)
	var pen_across := half.y + _half_extent(v, right) - absf(across)
	if pen_along <= 0.0 or pen_across <= 0.0:
		return
	var shift := fwd * (pen_along * signf(along)) if pen_along < pen_across else right * (pen_across * (1.0 if across >= 0.0 else -1.0))
	v.entity.global_position += shift.limit_length(CRASH_SEPARATE_MAX)


## Запись аварии «машина и вагон»: группа, журнал, тост. Один раз: дальше машина уже не на ходу
func _train_record(v: C_RoadVehicle, wagon: Entity, rel: float) -> void:
	var idc := wagon.get_comp(C_Identity) as C_Identity
	var train_name := idc.get_name_e() if idc != null else ""
	var gid := _next_crash_group
	_next_crash_group += 1
	crash_groups[gid] = {"id": gid, "culprit": train_name, "victim": v.type_name(), "reason": &"train", "members": [v], "chain": 0}
	v.set_crashed(&"train", &"victim", null, rel, gid)
	crash_count += 1
	crash_log.append({"time": Time.get_ticks_msec(), "reason": &"train", "rel": rel, "culprit": {"name": train_name}, "victim": v.snapshot(), "group": gid, "chained": false})
	while crash_log.size() > CRASH_LOG_MAX:
		crash_log.pop_front()
	print("[CSM авария группа %d] train %.1f ю/с | вагон «%s» | пострадавшая %s" % [gid, rel, train_name, C_RoadVehicle.snapshot_line(v.snapshot())])
	Toasts.say(C_RoadVehicle.crash_message(&"train", train_name, v.type_name(), rel), Toasts.BAD, Toasts.DEFAULT_SECONDS, StringName("crash:g%d" % gid))


## Из двух машин более быстрая, при равенстве меньший номер (чтобы выбор не зависел от порядка пары)
static func _faster(a: C_RoadVehicle, b: C_RoadVehicle) -> C_RoadVehicle:
	return a if (a.speed > b.speed + 0.01 or (absf(a.speed - b.speed) <= 0.01 and a.get_instance_id() < b.get_instance_id())) else b


## Нос машины (центр + ход * половина длины) лежит внутри кузова другой
static func _front_inside(p: Vector3, f: Vector2, length: float, other_p: Vector3, other_f: Vector2, other_len: float, other_w: float) -> bool:
	var nose := Vector2(p.x, p.z) + f * (length * 0.5)
	var d := nose - Vector2(other_p.x, other_p.z)
	var right := Vector2(-other_f.y, other_f.x)
	return absf(d.dot(other_f)) <= other_len * 0.5 and absf(d.dot(right)) <= other_w * 0.5


## Группы, в которых не осталось машин в аварии, закрываются (машину сняли драгом или поставили заново)
func _prune_crash_groups() -> void:
	for id in crash_groups.keys():
		var alive := false
		for v in (crash_groups[id].members as Array):
			if is_instance_valid(v) and v.mode == C_RoadVehicle.Mode.CRASHED and int(v.crash.get("group", 0)) == id:
				alive = true
				break
		if not alive:
			crash_groups.erase(id)


## Запись в журнал и строка в «Вывод»: по ней видно, что ограничивало каждую машину (curve, follow, merge, control, ahead) перед столкновением
func _log_crash(culprit: C_RoadVehicle, victim: C_RoadVehicle, reason: StringName, rel: float, group := 0, chained := false) -> void:
	var a := culprit.snapshot()
	var b := victim.snapshot()
	crash_log.append({"time": Time.get_ticks_msec(), "reason": reason, "rel": rel, "culprit": a, "victim": b, "group": group, "chained": chained})
	while crash_log.size() > CRASH_LOG_MAX:
		crash_log.pop_front()
	print("[CSM авария%s] %s %.1f ю/с | виновная %s | пострадавшая %s" % [" группа %d, цепочка" % group if chained else (" группа %d" % group if group > 0 else ""), reason, rel, C_RoadVehicle.snapshot_line(a), C_RoadVehicle.snapshot_line(b)])


## Тост об аварии (ATTN_28 P3, ATTN_17 §17.6.10). C4: один тост на группу аварий, ключ по группе: пока тост жив, цепочка обновляет его (число машин), а не плодит новый
func _toast_crash(culprit: C_RoadVehicle, victim: C_RoadVehicle, reason: StringName, rel: float, group: Dictionary) -> void:
	var key := StringName("crash:g%d" % int(group.id))
	var text := C_RoadVehicle.crash_message(reason, culprit.type_name(), victim.type_name(), rel)
	if int(group.chain) > 0:
		text = C_RoadVehicle.crash_chain_message(int((group.members as Array).size()), String(group.culprit), String(group.victim))
	Toasts.say(text, Toasts.BAD, Toasts.DEFAULT_SECONDS, key)


static func _flat(v: Vector3) -> Vector2:
	var f := Vector2(v.x, v.z)
	return f.normalized() if f.length_squared() > 0.0001 else Vector2(0.0, -1.0)


## Пересечение двух прямоугольников (вид сверху) по теореме о разделяющей оси. Длина вдоль хода, ширина поперёк
static func _boxes_overlap(pa: Vector3, fa: Vector2, la: float, wa: float, pb: Vector3, fb: Vector2, lb: float, wb: float) -> bool:
	var d := Vector2(pb.x - pa.x, pb.z - pa.z)
	var ra := Vector2(-fa.y, fa.x)
	var rb := Vector2(-fb.y, fb.x)
	var ha_l := la * 0.5 * BODY_SHRINK
	var ha_w := wa * 0.5 * BODY_SHRINK
	var hb_l := lb * 0.5 * BODY_SHRINK
	var hb_w := wb * 0.5 * BODY_SHRINK
	for axis in [fa, ra, fb, rb]:
		var rad_a := ha_l * absf(fa.dot(axis)) + ha_w * absf(ra.dot(axis))
		var rad_b := hb_l * absf(fb.dot(axis)) + hb_w * absf(rb.dot(axis))
		if absf(d.dot(axis)) > rad_a + rad_b:
			return false
	return true
