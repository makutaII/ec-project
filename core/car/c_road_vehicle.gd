class_name C_RoadVehicle extends Component

###########################
## Состояние и движение машины по дороге (ATTN_28 §28.4, CS2 и CS3)
###########################
## Положение это состояние ходьбы {track, route, dist, dir} (PathWalker, как у частей состава). Машина едет по оси полосы.
## Скорость (CS3): целевая v = min(max_speed, sqrt(lat_accel_max * R)) по радиусу кривой R (C_Path.radius_at), и машина успевает
## затормозить заранее: вперёд по пути на тормозной путь смотрятся ограничения и допустимая скорость в точке на расстоянии d считается
## как sqrt(v_огр^2 + 2 * brake * d). Конец дороги это ограничение 0: машина тормозит и встаёт у самого края (Р6).
## Фактическая скорость меняется не быстрее accel (разгон) и brake (торможение) из паспорта CarConfig.
## Дистанцию до машины впереди машина не держит (Р7): догнавшая машина врезается, это авария. Авария находится в тике CSM по
## перекрытию кузовов, обе машины встают (CRASHED), причина уходит тостом сверху (CSM, ATTN_28 P3), CSM.crashed даёт событие.
## Положение интегрируется каждый физический кадр, решения (целевая скорость, продолжить езду, потеря полосы) в тике CSM, 20 Гц.
## Вне провода (FREE: конец дороги при COAST, пинок, бросок с высоты) машину ведёт физическое тело (C_KinematicsCar), сущность идёт за ним (ATTN_28 §28.12).
## На проводе и в покое тело заморожено и едет за сущностью.

## Слой пути, по которому ходит машина
## C5: множитель половины ширины кузова в допуске, насколько ось машины на соседнем маршруте того же куска может быть сдвинута от моего маршрута, чтобы мешать (допуск ещё включает 0.6 длины кузова)
const SHARED_LATERAL := 1.0
const ROAD_LAYER := &"roads"
## Параметры по умолчанию, если в паспорте нет CarConfig
const DEFAULT_SPEED := 10.0
const DEFAULT_ACCEL := 6.0
const DEFAULT_BRAKE := 12.0
const DEFAULT_LAT_ACCEL := 3.0
## Насколько вперёд заглядываем из остановки, ю: есть ли дальше дорога
## Насколько дальше края куска вставшая машина ищет продолжение, ю. С прибавкой _cross точка не должна уйти дальше допуска въезда (1 ю)
const RESUME_PROBE := 0.05
## Шаг просмотра пути вперёд при выборе скорости, ю, и запас к тормозному пути, ю
const LOOK_STEP := 1.0
const LOOK_MARGIN := 2.0
const LOOK_MAX := 40.0
## Контроль дистанции (CS4g, CSM.keep_distance): зазор между кузовами, ю, и выдержка по времени, с
const FOLLOW_GAP := 1.5
## Уступка на слиянии (CS4h, C3): линия ожидания перед зоной конфликта: остановка за MERGE_STOP_BEFORE до входа в зону
const MERGE_STOP_BEFORE := 1.5
const FOLLOW_HEADWAY := 0.25
## Насколько дальше за край смотрит луч при переходе на следующий кусок, ю, минимум (коллизия куска короче его на collision_end_inset стиля
## с торца, по умолчанию 0.2, PathWalker.advance). Реально берётся максимум из этого и отступа стиля плюс запас CROSS_MARGIN
const CROSS_PROBE := 0.3
const CROSS_MARGIN := 0.15
## Запас луча вниз при поиске дороги под машиной после загрузки, ю
const LOAD_RAY_UP := 1.0
const LOAD_RAY_DOWN := 2.0

## Короткий задний ход (как у CarMotion): сколько проехать назад, ю, и с какой скоростью, ю/с
const REVERSE_DIST := 6.0
const REVERSE_SPEED := 3.0

enum Mode { OFF_ROAD, DRIVING, HALTED, CRASHED, FREE }   # не на полосе, едет, стоит на конце дороги, авария, вне провода на физике

## Ниже этой высоты провалившуюся машину замораживаем
const FALL_KILL_Y := -1000.0

## Луч к опоре под брошенной машиной: от точки выше на SURFACE_PROBE_UP вниз на SURFACE_PROBE_DOWN, ю
const SURFACE_PROBE_UP := 0.6
const SURFACE_PROBE_DOWN := 400.0

var mode := Mode.OFF_ROAD
## Выключатель машины (как геркон в крыше у CarMotion): выключена не едет и не светит, зарядка идёт
var power_on := true
## Физика вне провода: тело из сцены машины. null: у сущности нет C_KinematicsCar, машина живёт только на проводе
var body: C_KinematicsCar
var _exit_speed := 0.0      # с какой скоростью дошли до края
var _drop_pending := false   # бросить на физику, как только машину отпустят
var _saved_free := false
var _saved_drive := false
## Состояние ходьбы {track, route, dist, dir}. Пусто, когда машина не на полосе
var state: Dictionary = {}
var speed := 0.0
## Сколько ещё ехать задним ходом, ю; 0: не сдаёт. `speed` при этом 0: для идущих сзади машина стоит
var reverse_left := 0.0
## Скорость, к которой машина стремится (обновляется в тике CSM)
var target_speed := 0.0
## Описание аварии {reason, role, other, speed}, пока mode == CRASHED
var crash: Dictionary = {}
## Почему стоит в HALTED: &"end" (конец дороги) или &"control" (держит стоп-секция или парковка)
var halt_reason: StringName = &""
## Навес (стоп, парковка), который держит или собирается держать машину на текущем куске (CS4c), иначе null
var hold_device: RoadDevice = null
var _cand: RoadDevice = null     # лучший навес, найденный последним вызовом _control_dist

var _charge := -1.0         # D4: заряд аккумулятора, доля 0..1 (-1: ещё не задан, берётся из паспорта устройства при первом обращении)
## XX claude-car CS6 D7: причина отключения мотора. Пусто: мотор тянет. &"protection" цифровая защита (emergency_timeout), позже &"battery" (D4)
## и &"stop" (автоматика дороги). У мотора нет качения: пока он тянет, машина едет
var motor_cut := &""
var _prot_t := 0.0          # D7: сколько мотор тянет впустую (после аварии), с
var _saved_on_road := false
var _held := false          # машина призрак или в драге: не едет
var _hold_s := -1.0         # положение центра кузова у стопа на текущем маршруте (dist), -1 нет
## Стоп, перед которым машина уже тормозит: небольшой проскок носа за линию (смена куска между решениями) не отменяет остановку
var _stop_commit: RoadDevice = null
const STOP_SLACK := 0.5
var _cfg: CarConfig
var _flags: Array[StringName] = []     # флаги, назначенные в игре (CS4g)
var _flags_custom := false
var _devices: Array[CarDeviceConfig] = []   # XX claude-car CS6 D2: устройства, назначенные в игре (копии), если _devices_custom
var _devices_custom := false
## Счётчик правок списка устройств: по нему инфопанель перестраивает карточки
var devices_version := 0
# Кэш пути под колёсами: шаг в кадр не должен искать компоненты
var _track: Entity
var _pc: C_Path
var _crv: Curve3D
var _node: Path3D
var _len := 0.0
var _head_h := 0.0
var _cross := CROSS_PROBE    # проба за край для текущего куска
var _dist := 0.0
var _dir := 1.0
var _picker := Callable()   # выбор маршрута на развилке по флагам машины (CS4g)
## Какие ограничения скорости видела машина при последнем решении (S1, диагностика аварий): ключи curve, follow, merge, control, ahead, result; -1: ограничения нет
var why: Dictionary = {}


func on_entity_ready() -> void:
	_cfg = CarConfig.from_entity(entity)
	_picker = Callable(self, "_pick_route")
	_held = entity.has_comp(C_Drag) or entity.has_comp(C_Ghost)
	var kin := entity.get_comp(C_KinematicsCar) as C_KinematicsCar
	if kin != null and kin.ensure_body():
		body = kin
	if body != null:
		body.set_solid(not _held)
	CSM.register(self)


func _exit_tree() -> void:
	if is_instance_valid(CSM):
		CSM.unregister(self)


func on_component_added(t: Script) -> void:
	if t == C_Drag or t == C_Ghost:
		_held = true
		_drop_pending = false
		reverse_left = 0.0
		_reset_motor()
		if body != null:
			body.attach()
			body.set_solid(false)


func on_component_removed(t: Script) -> void:
	_held = (t != C_Drag and entity.has_comp(C_Drag)) or (t != C_Ghost and entity.has_comp(C_Ghost))
	if body != null:
		body.set_solid(not _held)


# ==========================================
# Паспорт
# ==========================================

## Призрак или машина в драге: не едет и в проверке аварий не участвует
func is_held() -> bool:
	return _held


## Предел скорости: паспортная скорость, а если на машине стоит ограничитель (D2), то не выше его предела; предел магнита (D5); садящийся аккумулятор (D4) снижает его.
## Отключённый мотор (разряд, остановка по магниту, защита): 0, на проводе машина тормозит и стоит
func max_speed() -> float:
	if not motor_on():
		return 0.0
	var m := _config().max_speed if _config() != null else DEFAULT_SPEED
	var lim := device(CarDeviceConfig.KIND_SPEED_LIMITER) as CarSpeedLimiterConfig
	if lim != null:
		m = minf(m, lim.limit)
	if magnet_limit > 0.0:
		m = minf(m, magnet_limit)
	return m * battery_speed_factor()


func accel() -> float:
	return _config().accel if _config() != null else DEFAULT_ACCEL


func brake() -> float:
	return _config().brake if _config() != null else DEFAULT_BRAKE



func lat_accel() -> float:
	return _config().lat_accel_max if _config() != null else DEFAULT_LAT_ACCEL


func _config() -> CarConfig:
	if _cfg == null:
		_cfg = CarConfig.from_entity(entity)
	return _cfg


## Флаги-магниты машины: по ним сенсор определяет тип авто, например &"bus". Берутся из паспорта (CarConfig.flags), если игрок не назначил свои
## в инфопанели машины (CS4g, bus1, bus2 и так далее): назначенные заменяют флаги паспорта целиком, пустой список значит «без флага»
func flags() -> Array[StringName]:
	if _flags_custom:
		return _flags
	var cf := _config()
	if cf == null:
		var none: Array[StringName] = []
		return none
	return cf.flags


func has_flag(f: StringName) -> bool:
	return flags().has(f)


## Назначены ли флаги в игре (иначе действуют флаги паспорта)
func has_custom_flags() -> bool:
	return _flags_custom


## Назначить флаги машине в игре. Пустой список: машина без флага
func set_custom_flags(list: Array[StringName]) -> void:
	_flags = list.duplicate()
	_flags_custom = true


## Вернуть флаги паспорта
func clear_custom_flags() -> void:
	_flags = []
	_flags_custom = false


## Флаги из строки «bus1, bus2» (запятая, пробел или точка с запятой)
static func parse_flags(text: String) -> Array[StringName]:
	var res: Array[StringName] = []
	for part in text.replace(";", ",").replace(" ", ",").split(",", false):
		var f := StringName(part.strip_edges())
		if not f.is_empty() and not res.has(f):
			res.append(f)
	return res


# ---------- устройства машины (CS6 D2) ----------

## Действующий список устройств: назначенные в игре, иначе паспортные (их не менять: правка идёт через add_device и set_device_param)
func devices() -> Array[CarDeviceConfig]:
	if _devices_custom:
		return _devices
	var cf := _config()
	if cf == null:
		var none: Array[CarDeviceConfig] = []
		return none
	return cf.devices


func device(kind: StringName) -> CarDeviceConfig:
	for d in devices():
		if d != null and d.kind() == kind:
			return d
	return null


func has_device(kind: StringName) -> bool:
	return device(kind) != null


## Цифровая машина: стоит цифровой декодер. Без него аналоговая, слепая (D7: защита и B1 различают их по этому признаку)
func is_digital() -> bool:
	var d := device(CarDeviceConfig.KIND_DECODER) as CarDecoderConfig
	return d != null and d.digital


func has_custom_devices() -> bool:
	return _devices_custom


# ---------- Датчик Холла и магниты дороги (CS6 D5) ----------

## Сколько секунд держится «скоро смена полосы» после магнита SN (для поворотников, D6)
const MAGNET_LANE_NOTICE := 3.0
## Предел скорости от магнита S, ю/с; 0: нет. Держится, пока магнит SS не снимет
var magnet_limit := 0.0
## Остаток остановки по магниту N, с (мотор отключён с причиной &"stop")
var magnet_hold_t := 0.0
## Свет включён магнитом NS (читает D6)
var lights_on := false
## Остаток «скоро смена полосы», с
var lane_notice_t := 0.0
var _mag_track: Entity
var _mag_prev := 0.0
static var _virtual_hall: CarHallConfig


## Датчик Холла: установленное устройство, а если устройства не обязательны, виртуальный. Иначе null (магниты не читаются)
func hall_config() -> CarHallConfig:
	var d := device(CarDeviceConfig.KIND_HALL) as CarHallConfig
	if d != null:
		return d
	if CSM.rules.devices_required:
		return null
	if _virtual_hall == null:
		_virtual_hall = CarHallConfig.new()
	return _virtual_hall


func reads_magnets() -> bool:
	var h := hall_config()
	return h != null and h.reads_magnets


## Магниты на пройденном за кадр участке куска: срабатывают, если машина их читает (датчик Холла). Положение предыдущего кадра помнится по куску
func _scan_magnets(to := -1.0) -> void:
	if _track == null or not reads_magnets():
		_mag_track = null
		return
	var cur := _dist if to < 0.0 else to   # to: край куска, когда машина уходит на следующий
	if _track != _mag_track:
		_mag_track = _track
		_mag_prev = 0.0 if _dir > 0.0 else _len   # вошли на кусок с его начала или конца
	var lo := minf(_mag_prev, cur)
	var hi := maxf(_mag_prev, cur)
	_mag_prev = cur
	if hi - lo < 0.0001:
		return
	var host := _track.get_comp(C_RoadDevices) as C_RoadDevices
	if host == null or host.is_inactive():
		return
	for d in host.devices:
		if d.kind == RoadDevice.KIND_MAGNET and d.s >= lo and d.s <= hi and (d.route < 0 or d.route == int(state.get("route", 0))):
			_on_magnet(d)


func _on_magnet(d: RoadDevice) -> void:
	match d.command:
		RoadDevice.CMD_STOP:
			if motor_on():
				motor_cut = &"stop"
				magnet_hold_t = maxf(d.hold_time, 0.5)
		RoadDevice.CMD_SPEED:
			magnet_limit = maxf(d.limit, 0.0)
		RoadDevice.CMD_LIGHT:
			lights_on = d.light_on
		RoadDevice.CMD_LANE:
			lane_notice_t = MAGNET_LANE_NOTICE


## Таймеры магнитов: остановка по N кончается, мотор снова тянет
func _tick_magnets(delta: float) -> void:
	if magnet_hold_t > 0.0:
		magnet_hold_t -= delta
		if magnet_hold_t <= 0.0:
			magnet_hold_t = 0.0
			if motor_cut == &"stop":
				motor_cut = &""
	if lane_notice_t > 0.0:
		lane_notice_t = maxf(lane_notice_t - delta, 0.0)


# ---------- Аккумулятор и зарядка (CS6 D4) ----------

## Ниже этого заряда (доля) аккумулятор садится: предел скорости плавно падает до BATTERY_LOW_SPEED от паспортного, а при нуле мотор отключается (причина &"battery")
const BATTERY_LOW := 0.15
const BATTERY_LOW_SPEED := 0.3
## Заряд, с которого отключённый разрядом мотор снова тянет (гистерезис)
const BATTERY_RESUME := 0.02
## Виртуальный аккумулятор для машин, когда устройства не обязательны (правило `devices_required` выключено): числа по умолчанию
static var _virtual_battery: CarBatteryConfig
static var _virtual_rx: CarChargerRxConfig


## Аккумулятор этой машины: установленное устройство, а если устройства не обязательны, виртуальный. Иначе null (нечему садиться)
func battery_config() -> CarBatteryConfig:
	var d := device(CarDeviceConfig.KIND_BATTERY) as CarBatteryConfig
	if d != null:
		return d
	if CSM.rules.devices_required:
		return null
	if _virtual_battery == null:
		_virtual_battery = CarBatteryConfig.new()
	return _virtual_battery


## Приёмник зарядки: установленное устройство, а если устройства не обязательны, виртуальный
func charger_rx_config() -> CarChargerRxConfig:
	var d := device(CarDeviceConfig.KIND_CHARGER_RX) as CarChargerRxConfig
	if d != null:
		return d
	if CSM.rules.devices_required:
		return null
	if _virtual_rx == null:
		_virtual_rx = CarChargerRxConfig.new()
	return _virtual_rx


## Аккумулятор расходуется: правило `battery` (G3, «Реалистичный») включено и у машины есть аккумулятор. Иначе заряд бесконечный
func battery_on() -> bool:
	return CSM.rules.battery and battery_config() != null


## Заряд, доля 0..1 (1 для машины без расхода). Первое обращение берёт начальный заряд из паспорта устройства
func charge() -> float:
	if _charge < 0.0:
		var b := battery_config()
		_charge = b.charge if b != null else 1.0
	return _charge


func set_charge(f: float) -> void:
	_charge = clampf(f, 0.0, 1.0)


## Множитель предела скорости от заряда: 1 до BATTERY_LOW, дальше падает до BATTERY_LOW_SPEED, при нуле 0 (машина встаёт)
func battery_speed_factor() -> float:
	if not battery_on():
		return 1.0
	var c := charge()
	if c <= 0.0:
		return 0.0
	if c >= BATTERY_LOW:
		return 1.0
	return lerpf(BATTERY_LOW_SPEED, 1.0, c / BATTERY_LOW)


## Зарядка от станции или парковки: power это множитель мощности станции. Нужен приёмник (устройство или виртуальный). true: заряд принят
func receive_charge(dt: float, power: float) -> bool:
	var rx := charger_rx_config()
	var b := battery_config()
	if rx == null or b == null or not CSM.rules.battery:
		return false
	var c := charge()
	if c >= 1.0:
		return false
	_charge = minf(c + rx.rate * power * dt, 1.0)
	return true


## Расход за кадр: мотор тянет и едет (расход растёт со скоростью), буксует (авария) на полном токе; стоит с отключённым
## автоматикой мотором (HALTED) не тратит. Садится в ноль: мотор отключается (battery), заряжен снова: тянет
func _update_battery(delta: float) -> void:
	if not battery_on():
		if motor_cut == &"battery":
			motor_cut = &""
		return
	var b := battery_config()
	var c := charge()
	var factor := 0.0
	if motor_on():
		var vmax := maxf(_config().max_speed, 0.1) if _config() != null else DEFAULT_SPEED
		match mode:
			Mode.DRIVING:
				factor = 0.3 + 0.7 * clampf(speed / vmax, 0.0, 1.0) if speed > 0.05 else 0.1
			Mode.CRASHED:
				factor = 1.0
			Mode.FREE:
				if body != null and body.drive:
					factor = 1.0 if speed < 0.5 else 0.3 + 0.7 * clampf(speed / vmax, 0.0, 1.0)
	if factor > 0.0:
		c = maxf(c - b.drain * factor * delta / maxf(b.capacity, 1.0), 0.0)
		_charge = c
	if c <= 0.0 and motor_cut == &"":
		motor_cut = &"battery"
	elif motor_cut == &"battery" and c > BATTERY_RESUME:
		motor_cut = &""


# ---------- ИК-датчик дистанции (CS6 D3) ----------

## Виртуальный ИК-датчик для машин, когда устройства не обязательны (правило `devices_required` выключено): числа по умолчанию
static var _virtual_ir: CarIrDistanceConfig


## Помощь дистанции без устройства: опция `distance_assist` или цифровая система, видящая эту машину (B1, D2). Знает всех ведущих индекса движения на любой дальности
func distance_help() -> bool:
	return CSM.rules.distance_assist or digital_covered()


## ИК-датчик этой машины: установленное устройство, а если устройства не обязательны, виртуальный с числами по умолчанию. Иначе null
func ir_config() -> CarIrDistanceConfig:
	var d := device(CarDeviceConfig.KIND_IR_DISTANCE) as CarIrDistanceConfig
	if d != null:
		return d
	if CSM.rules.devices_required:
		return null
	if _virtual_ir == null:
		_virtual_ir = CarIrDistanceConfig.new()
	return _virtual_ir


## Передатчик сзади: ведущую по нему видят датчики идущих следом. Установленное устройство с передатчиком, а если устройства не обязательны, виртуальный
func ir_transmits() -> bool:
	var d := device(CarDeviceConfig.KIND_IR_DISTANCE) as CarIrDistanceConfig
	if d != null:
		return d.transmitter
	return not CSM.rules.devices_required


## Как машина узнаёт о ведущем: &"help" помощь или цифровая система (любая дальность), &"ir" свой ИК-датчик (в пределах дальности и при передатчике у ведущей),
## &"none" слепая: ведущих не видит, едет в неё (аварии C4 решают остальное)
func distance_mode() -> StringName:
	if distance_help():
		return &"help"
	return &"ir" if ir_config() != null else &"none"


## Видит ли машина ведущую e, до которой от её передка путь total_ahead (с учётом пройденного по просмотру)
func _sees_leader(e: TrafficIndex.Entry, total_ahead: float) -> bool:
	if distance_help():
		return true
	var ir := ir_config()
	if ir == null or e.v == null or not is_instance_valid(e.v) or not e.v.ir_transmits():
		return false
	return total_ahead - body_length() * 0.5 - e.rear_len <= ir.range_dist


## Первая правка в игре: копируем паспортный список, дальше правим копию
func _own_devices() -> Array[CarDeviceConfig]:
	if not _devices_custom:
		_devices = []
		for d in devices():
			if d != null:
				_devices.append(d.copy())
		_devices_custom = true
	return _devices


## Навесить устройство вида kind со значениями по умолчанию. Одно устройство вида на машину: повтор игнорируется
func add_device(kind: StringName) -> bool:
	if has_device(kind):
		return false
	var c := CarDeviceConfig.for_kind(kind)
	if c == null:
		return false
	_own_devices().append(c)
	devices_version += 1
	return true


func remove_device(kind: StringName) -> void:
	var list := _own_devices()
	for i in list.size():
		if list[i].kind() == kind:
			list.remove_at(i)
			devices_version += 1
			return


## Поменять число устройства (ключ из CarDeviceConfig.params). Значение зажимается в пределы описания
func set_device_param(kind: StringName, key: StringName, value: Variant) -> void:
	var d := device(kind)
	if d == null:
		return
	if d.get(key) == value:
		return
	var own := _own_devices()
	for c in own:
		if c.kind() == kind:
			c.apply({String(key): value})
			devices_version += 1
			return


## Вернуть устройства паспорта
func clear_custom_devices() -> void:
	_devices = []
	_devices_custom = false
	devices_version += 1


## Длина маршрута, по которому едет машина (кэш), ю; для замка развилки в CSM
func route_length() -> float:
	return _len


## Габариты по коллизии сцены (C_CarVisual.body_size)
func _body_size() -> Vector3:
	var vis := entity.get_comp(C_CarVisual) as C_CarVisual
	return vis.body_size if vis != null else C_CarVisual.DEFAULT_SIZE


## Габариты кузова для проверки аварий, ю
## Выступ прицепа за задний торец, ю (0 без прицепа)
func tail_length() -> float:
	return C_Trailer.tail_of(entity.get_tree(), entity) if entity != null and entity.is_inside_tree() else 0.0


func body_length() -> float:
	return _body_size().z


func body_width() -> float:
	return _body_size().x


# ==========================================
# Посадка и потеря полосы
# ==========================================

## Посадка на полосу. world_dir: в какую сторону смотрит машина, по нему выбирается направление ходьбы. false: полосы нет
func snap_to(track: Entity, route: int, dist: float, world_dir: Vector3) -> bool:
	_plan_stamp = -1   # C3: переставили, кэш плана пути недействителен
	reverse_left = 0.0
	var st := PathWalker.from_snap(track, route, dist, world_dir)
	if st.is_empty():
		return false
	# XX claude-car R3: направление по полосе двустороннего куска задаёт полоса, машину разворачиваем по ней
	var lpc := track.get_comp(C_Path) as C_Path
	if lpc != null:
		var ld := lpc.lane_dir(route)   # 0 у обычных кусков; у полос и U-разворота направление задано
		if ld != 0:
			st.dir = float(ld)
	_clear_crash()
	_reset_motor()
	if body != null:
		body.attach()
	_mag_track = null   # D5: посадили заново, магниты считаем с этого места
	_set_state(st)
	hold_device = null
	halt_reason = &""
	_hold_s = -1.0
	_stop_commit = null
	mode = Mode.DRIVING
	speed = 0.0
	target_speed = max_speed()
	_apply_pose()
	return true


## ⚡ Драг посадил машину на полосу: {track, route, offset, world_dir}
func on_car_snapped(data: Dictionary) -> void:
	snap_to(data.track, int(data.get("route", 0)), float(data.offset), data.world_dir)


## ⚡ Машину сняли с полосы (взяли в драг или бросили мимо дороги)
func on_car_unsnapped(_data: Dictionary) -> void:
	_lose_road()


func _lose_road() -> void:
	reverse_left = 0.0
	if body != null:
		body.attach()
	_clear_crash()
	state = {}
	_track = null
	_pc = null
	_crv = null
	hold_device = null
	halt_reason = &""
	_hold_s = -1.0
	_stop_commit = null
	mode = Mode.OFF_ROAD
	speed = 0.0
	target_speed = 0.0
	_prot_t = 0.0   # D7: отключение мотора (защита, разряд) остаётся, пока машину не возьмут в руки или не посадят на провод


## Кэш пути по новому состоянию ходьбы
func _set_state(st: Dictionary) -> void:
	state = st
	_dist = float(st.dist)
	_dir = float(st.dir)
	if st.track != _track or _pc == null or _crv == null or _pc.curve_of(int(st.route)) != _crv:
		_track = st.track
		_pc = (st.track as Entity).get_comp(C_Path) as C_Path
		_crv = _pc.curve_of(int(st.route)) if _pc != null else null
		_node = _pc.path_node if _pc != null else null
		_len = _crv.get_baked_length() if _crv != null else 0.0
		_head_h = _pc.head_height() if _pc != null else 0.0
		var sv := _track.get_comp(C_StyleVisual) as C_StyleVisual
		_cross = maxf(CROSS_PROBE, (sv.style.collision_end_inset if sv != null and sv.style != null else 0.2) + CROSS_MARGIN)


func _road_valid() -> bool:
	return _track != null and is_instance_valid(_track) and not _track.is_queued_for_deletion()


# ==========================================
# Движение каждый физический кадр
# ==========================================

func _physics_process(delta: float) -> void:
	if mode != Mode.OFF_ROAD and not _held:
		_update_battery(delta)   # D4: расход и разряд
		_tick_magnets(delta)     # D5: остановка по магниту N, «смена полосы»
	if mode == Mode.CRASHED and not _held:
		_crashed_step(delta)
	if _drop_pending and not _held:
		_drop_pending = false
		release(Vector3.ZERO, Vector3.ZERO, _saved_drive)
		_saved_drive = false
	if mode == Mode.FREE and not _held:
		_free_step(delta)
		return
	if reverse_left > 0.0:
		if mode == Mode.DRIVING and not _held and motor_on() and _road_valid():
			_reverse_step(delta)
			return
		reverse_left = 0.0
	if mode != Mode.DRIVING or _held:
		return
	var t0 := Time.get_ticks_usec()
	if not _road_valid():
		_road_lost()
		return
	if _pc != null and _pc.curve != _crv and not _pc.parallel_routes and not _pc.per_vehicle_route():
		_resync_curve()   # развилку переключили под машиной: другой активный маршрут
	var a := accel() if target_speed > speed else brake()
	speed = move_toward(speed, target_speed, a * delta)
	var target := _dist + _dir * speed * delta
	if target >= 0.0 and target <= _len:
		_dist = target
		state.dist = target
		_apply_pose_fast()
		_scan_magnets()   # D5: магниты, пройденные за кадр
		if _hold_s >= 0.0 and ((_dir > 0.0 and _dist >= _hold_s) or (_dir < 0.0 and _dist <= _hold_s)):
			_hold_stop()   # дошли до точки остановки элемента управления
	else:
		_hold_s = -1.0
		_scan_magnets(_len if _dir > 0.0 else 0.0)   # D5: магниты до края куска
		var nxt := PathWalker.advance(state, speed * delta, ROAD_LAYER, _cross, _picker)
		if nxt.is_empty():
			_leave_road_end()
		else:
			_set_state(nxt)
			_apply_pose()
	CSM.add_step_usec(Time.get_ticks_usec() - t0)


## Решения 20 Гц (вызывает CSM)
func decide(_dt: float) -> void:
	if reverse_left > 0.0:
		return   # сдаёт назад: план пути смотрит вперёд и не нужен
	match mode:
		Mode.DRIVING:
			if not _road_valid():
				_road_lost()
			elif not _held:
				target_speed = _plan_speed(true)   # C2: решения тика читают общий снимок индекса движения
		Mode.HALTED:
			if not _road_valid():
				_road_lost()
			elif halt_reason == &"control":
				if hold_device == null or hold_device.host == null or not hold_device.holds_for(self) or not hold_device.faces(_dir):
					_resume()   # катушку выключили, вышло время стопа, на парковке дали «поехали» или пропало питание
			elif not PathWalker.advance(state, PathWalker.dist_to_end(state) + RESUME_PROBE, ROAD_LAYER, _cross).is_empty():
				_resume()   # дорогу достроили
		Mode.CRASHED:
			if not _road_valid():
				_road_lost()


## B1: сколько секунд машина стоит без движения (едет режимом, скорость нуль, устройство её не держит) и застряла ли она по тайм-ауту цифровой системы
var idle_t := 0.0
var stuck := false
## C3: брони зон конфликта этой машины на тик и кэш плана пути
var _zone_res: Array[ConflictZone.Res] = []
var _plan_cache: PathAhead = null
var _plan_stamp := -1
var _plan_reach := 0.0


## Скорость, с которой можно ехать сейчас: минимум по ограничениям (C2, `plan_constraints`) и запись в журнал `why`.
## use_snapshot: решение в тике CSM читает общий снимок индекса движения; вызов вне тика (тесты, отладка) сначала строит индекс заново, чтобы видеть актуальные положения
func _plan_speed(use_snapshot := false) -> float:
	var cs := plan_constraints(use_snapshot)
	_log_why(cs)
	return cs.limit()


## Ограничения скорости на этом решении (ATTN_28, CS6, C2): потолок в точке (паспорт и поворот), ведущие по индексу движения (при `distance_assist`), зоны слияния
## (при `merge_assist`), остановка у навеса, потолки и конец дороги по плану пути вперёд на тормозной путь (`PathAhead`). Допустимая скорость каждого ограничения
## считается так, чтобы успеть затормозить: sqrt(v_предел² + 2 * brake * d). Побочно обновляет `hold_device` и `_hold_s` (точка остановки навеса на текущем куске)
func plan_constraints(use_snapshot := false) -> ConstraintSet:
	if not use_snapshot:
		CSM.refresh_traffic()
	var br := maxf(brake(), 0.1)
	var cs := ConstraintSet.new()
	cs.add(Constraint.ceiling(_limit_at(state), 0.0, br, &"curve", self))
	var dmode := distance_mode()   # D3: помощь, свой ИК-датчик или слепая
	if dmode != &"none":
		_add_leaders(cs, state, 0.0, br)   # CS4g, ворота G2 `distance_assist`, D3: не наезжаем на машину впереди, которую видим
	if CSM.merge_on():
		_add_zone_constraints(cs, br)   # CS6 A2, ворота G2: без помощи уступку на слиянии должны давать устройства (C3: по броням зон конфликта)
	# Элемент управления на текущем куске (стоп-секция, парковка): тормозим так, чтобы у линии остановился нос
	var committed := _stop_commit
	_stop_commit = null
	_hold_s = -1.0
	hold_device = null
	var cd := _control_dist(state, 0.0, committed)
	# Нашли стоп: обход не обрываем, впереди него по пути может стоять машина или длинный прицеп той, что уехала дальше.
	# За стопом ищем только машины: повороты и конец дороги там, как и раньше, не учитываются
	var stop_found := cd >= 0.0
	if stop_found:
		_aim_stop(cs, cd, br)
	# Вперёд по плану пути: шаг LOOK_STEP внутри куска, на стыке вход на следующий кусок. Запас LOOK_STEP + JOINT к дальности нужен, чтобы в плане был кусок,
	# на который прежний просмотр успевал перейти, пока пройденное меньше дальности
	var look := look_distance() + body_length() * 0.5   # линия в начале дальнего куска может быть ближе к центру, чем сам стык
	# Ведущих ищем дальше: центр длинного состава может быть далеко за тормозным путём, а его задний конец уже рядом
	var reach := look
	if dmode != &"none":
		reach += CSM.traffic.max_rear + FOLLOW_GAP + speed * FOLLOW_HEADWAY
	var pa := _plan_cached(reach + LOOK_STEP + PathAhead.JOINT)
	var n := pa.size()
	var d := 0.0
	var si := 0
	var local := 0.0   # пройдено по текущему отрезку плана
	while d < reach and si < n:
		var seg: PathAhead.Seg = pa.segments[si]
		# Внутри куска с постоянным радиусом ограничение то же, что на входе, а дальнее всегда слабее ближнего: не шагаем
		var pc := seg.track.get_comp(C_Path) as C_Path
		if seg.length - local > LOOK_STEP and (pc == null or not pc.radius_is_constant()):
			var near_step := d < look and not stop_found
			local += LOOK_STEP
			d += LOOK_STEP
			var st: Dictionary = seg.state.duplicate()
			st.dist = float(seg.from_dist) + seg.dir * local
			if near_step:
				cs.add(Constraint.ceiling(_limit_at(st), d, br, &"ahead"))
			continue
		d += seg.length - local
		var near := d - LOOK_STEP < look and not stop_found   # навесы, повороты и конец дороги нужны только на тормозном пути
		if si + 1 >= n:
			if near and pa.ends and CSM.rules.end_of_road != CarRules.EndOfRoad.COAST:   # при уходе по инерции у края не тормозим
				cs.add(Constraint.stop(d, br, &"end"))   # конец дороги: остановиться у самого края
			break
		si += 1
		seg = pa.segments[si]
		local = 0.0
		d += PathAhead.JOINT
		var entry: Dictionary = seg.state
		if dmode != &"none":
			_add_leaders(cs, entry, d, br)
		# Элемент управления на следующем куске: остановка у его точки
		if near:
			var cd_next := _control_dist(entry, d, committed)
			if cd_next >= 0.0:
				stop_found = true
				_aim_stop(cs, cd_next, br)
				continue
			cs.add(Constraint.ceiling(_limit_at(entry), d, br, &"ahead"))
	return cs


## Журнал «кто ограничил» (S1): допустимая скорость по каждой причине, -1 нет ограничения. ahead это потолки и конец дороги по плану пути вперёд, result итог,
## by и kind (C2) метка и вид ограничения, давшего минимум
func _log_why(cs: ConstraintSet) -> void:
	var b := cs.binding()
	why = {
		"curve": _fin(cs.min_of_tag(&"curve")),
		"follow": _fin(cs.min_of_kinds([Constraint.Kind.LEADER, Constraint.Kind.OBSTACLE])),
		"merge": _fin(cs.min_of_kinds([Constraint.Kind.ZONE])),
		"control": _fin(cs.min_of_tag(&"control")),
		"ahead": _fin(minf(cs.min_of_tag(&"ahead"), cs.min_of_tag(&"end"))),
		"result": _fin(cs.limit()),
		"by": String(b.tag) if b != null else "",
		"kind": b.kind_name() if b != null else "",
	}


## Дальность просмотра для плана пути: тормозной путь с запасом, не больше LOOK_MAX (как в `_plan_speed`)
func look_distance() -> float:
	var br := maxf(brake(), 0.1)
	return minf(speed * speed / (2.0 * br) + LOOK_MARGIN, LOOK_MAX)


## План пути вперёд на дальность look (по умолчанию look_distance): один обход с тем же выбором маршрута на развилках (C1, потребители в C2)
func path_ahead(look := -1.0) -> PathAhead:
	return PathAhead.build(state, look_distance() if look < 0.0 else look, ROAD_LAYER, _cross, _picker)


## Простой машины для цифровой системы (B1): считает время без движения, при `emergency_timeout` у запитанной цифровой системы помечает машину застрявшей (один раз пишет в журнал)
func track_idle(dt: float) -> void:
	if mode == Mode.DRIVING and speed < 0.05 and hold_device == null and power_on and not is_reversing():   # выключенная не застряла
		idle_t += dt
	else:
		idle_t = 0.0
	var limit := CSM.rules.emergency_timeout
	var now_stuck := limit > 0.0 and idle_t >= limit and digital_covered()
	if now_stuck and not stuck:
		print("🚧 Машина «%s» стоит без движения %.0f с: цифровая система считает её застрявшей" % [entity.name if entity != null else "?", idle_t])
	stuck = now_stuck


## Бронь зон конфликта этой машиной (C3, зовёт `CSM.refresh_traffic` перед решениями тика). Едущая машина бронирует зоны своего плана пути на скорость * ConflictZone.HORIZON_T + 10 ю вперёд
## (соседние куски учтены), с интервалом времени, за который она дойдёт до входа и выйдет из зоны с разгона. Стоящая или в аварии машина бронирует только зону, в которой стоит (интервал до бесконечности)
func register_zones() -> void:
	_zone_res = []
	if mode == Mode.OFF_ROAD or not state.has("track") or not CSM.has_zones():
		return
	var moving := mode == Mode.DRIVING
	var half := body_length() * 0.5
	var tail := tail_length()   # прицеп держит зону, пока не выехал весь
	var pa: PathAhead
	if moving:
		var reach := maxf(look_distance() + LOOK_STEP + PathAhead.JOINT, minf(speed * ConflictZone.HORIZON_T + 10.0, ConflictZone.HORIZON_MAX))
		pa = _plan_cached(reach)
	else:
		pa = path_ahead(0.1)
	for seg in pa.segments:
		if seg.dir <= 0.0:
			continue
		var zs := CSM.zones_of(seg.track)
		for z in zs:
			var pi := z.part_of_route(int(seg.route))
			if pi < 0:
				continue
			var p: ConflictZone.Part = z.parts[pi]
			var rel_in := seg.offset + (p.from_d - float(seg.from_dist))
			var rel_out := seg.offset + (p.to_d - float(seg.from_dist))
			if rel_out + half + tail <= 0.0:
				continue   # зону проехали целиком
			if not moving and rel_in - half > 0.0:
				continue   # стоящая машина вне зоны её не занимает
			var r := ConflictZone.Res.new()
			r.v = self
			r.zone = z
			r.part = pi
			r.priority = p.priority
			r.d_stop = rel_in - MERGE_STOP_BEFORE - half
			if moving:
				r.committed = rel_in <= 0.0
				r.t_in = ConflictZone.travel_time(maxf(rel_in - half, 0.0), speed, accel(), max_speed())
				r.t_out = ConflictZone.travel_time(rel_out + half + tail, speed, accel(), max_speed())
			else:
				r.committed = true
				r.t_in = 0.0
				r.t_out = INF
			z.reserve(r)
			_zone_res.append(r)


## Уступки по зонам конфликта (C3): у каждой брони машины зона решает, уступать ли. Уступающая встаёт на линию ожидания MERGE_STOP_BEFORE перед зоной,
## с ограничением вида ZONE (метка merge)
func _add_zone_constraints(cs: ConstraintSet, br: float) -> void:
	for r in _zone_res:
		if r.zone.resolve(r, CSM.zone_time, CSM.zone_timeout()):
			cs.add(Constraint.stop(r.d_stop, br, &"merge", r.zone, Constraint.Kind.ZONE))


## План пути, построенный в этом тике (общий для брони зон и решения машины). Кэш держится, пока не перестроен индекс движения и машину не переставляли
func _plan_cached(reach: float) -> PathAhead:
	if _plan_cache != null and _plan_stamp == CSM.traffic.stamp and _plan_reach >= reach:
		return _plan_cache
	_plan_cache = path_ahead(reach)
	_plan_stamp = CSM.traffic.stamp
	_plan_reach = reach
	return _plan_cache


## Ведущие на маршруте состояния st (CS4g): все машины впереди по ходу, едущие в ту же сторону, минимум по всем, не только по ближайшей.
## d0: сколько уже прошли по просмотру вперёд. За машиной впереди едем не быстрее неё плюс тормозной запас до зазора FOLLOW_GAP (между кузовами) и с выдержкой по времени
## FOLLOW_HEADWAY. Стоящая в аварии машина (обломок) даёт вид OBSTACLE. C2: перебор идёт по машинам этой полосы из индекса от границы поиска, а не по всем машинам мира
func _add_leaders(cs: ConstraintSet, st: Dictionary, d0: float, br: float) -> void:
	_add_shared_leaders(cs, st, d0, br)
	var arr := CSM.traffic.lane(st.track, int(st.route))
	if arr.is_empty():
		return
	var dir := float(st.dir)
	var at := float(st.dist)
	var step := 1 if dir >= 0.0 else -1
	var i := TrafficIndex.upper_bound(arr, at) if dir >= 0.0 else TrafficIndex.lower_bound(arr, at) - 1
	while i >= 0 and i < arr.size():
		var e: TrafficIndex.Entry = arr[i]
		i += step
		if e.v == self or e.dir != dir:
			continue
		var ahead := (e.dist - at) * dir
		_add_leader(cs, e, d0, ahead, br)


## Один ведущий e на расстоянии ahead впереди по пути, d0 пройдено по просмотру (общая часть `_add_leaders` и `_add_shared_leaders`)
func _add_leader(cs: ConstraintSet, e: TrafficIndex.Entry, d0: float, ahead: float, br: float) -> void:
	if not _sees_leader(e, d0 + ahead):
		return   # D3: ИК-датчик не видит (дальше дальности или у ведущей нет передатчика), слепая машина тем более
	var gap := d0 + ahead - body_length() * 0.5 - e.rear_len - FOLLOW_GAP - speed * FOLLOW_HEADWAY
	var k := Constraint.Kind.OBSTACLE if e.crashed else Constraint.Kind.LEADER
	cs.add(Constraint.leader(e.speed, gap, br, d0 + ahead, &"follow", e.v, k))


## C5: ведущие на других маршрутах того же куска (развилка, карман), пока маршруты идут рядом: у развилки они выходят из одного места и расходятся плавно, кузовы
## на соседних маршрутах перекрываются на всём начале. Индекс ведёт полосы по (кусок, маршрут), поэтому машину на ответвлении по прежнему коду видели бы только те, что на нём же.
## Машина на другом маршруте считается ведущей, если по положению (кривая её маршрута в кадре куска) она ближе ширины кузова к моему маршруту и впереди по ходу
func _add_shared_leaders(cs: ConstraintSet, st: Dictionary, d0: float, br: float) -> void:
	var track := st.track as Entity
	if track == null or not is_instance_valid(track):
		return
	var pc := track.get_comp(C_Path) as C_Path
	if pc == null or pc.routes.size() < 2:
		return
	var r := int(st.route)
	if r < 0 or r >= pc.routes.size():
		return
	var mine: Curve3D = pc.routes[r]
	var dir := float(st.dir)
	var at := float(st.dist)
	var reach := body_length() * 0.6 + body_width() * SHARED_LATERAL * 0.5   # кузовы повёрнуты друг к другу на расхождении маршрутов: перекрываются и при смещении осей больше ширины
	for r2 in pc.routes.size():
		if r2 == r:
			continue
		var arr := CSM.traffic.lane(track, r2)
		if arr.is_empty():
			continue
		var other: Curve3D = pc.routes[r2]
		for e in arr:
			if e.v == self or e.dir != dir:
				continue
			var p := other.sample_baked(e.dist)
			var off := mine.get_closest_offset(p)
			if mine.sample_baked(off).distance_to(p) > reach:
				continue   # на своём маршруте, но не на моём пути
			var ahead := (off - at) * dir
			if ahead > 0.0:
				_add_leader(cs, e, d0, ahead, br)


## Маршрут при въезде на кусок с развилкой, у которого выбор за машиной (C_Path.vehicle_routes): по флагам машины (C_RoadDevices.route_for)
func _pick_route(track: Entity, entry: int, probe: Vector3) -> int:
	var host := CSM.devices_of(track)
	return host.route_for(self, entry, probe) if host != null else entry


## Значение для журнала: бесконечность это «ограничения нет» (-1)
static func _fin(v: float) -> float:
	return -1.0 if v >= INF else v


## Ограничение скорости в точке состояния: предел паспорта и поворот
func _limit_at(st: Dictionary) -> float:
	var v := max_speed()
	var r := PathWalker.radius_at(st)
	if r < INF:
		v = minf(v, sqrt(lat_accel() * maxf(absf(r), 0.01)))
	return v


## Сколько центру кузова ехать до остановки у ближайшего стопа куска st, ю (нос встаёт на линию `s`); before: путь от машины до состояния st.
## -1: навеса нет, он не держит эту машину, не тот маршрут или направление, или нос уже за линией. Лучший навес остаётся в _cand
func _control_dist(st: Dictionary, before := 0.0, committed: RoadDevice = null) -> float:
	_cand = null
	var host = CSM.devices_of(st.track)
	if host == null:
		return -1.0
	var pc := (st.track as Entity).get_comp(C_Path) as C_Path
	var active := pc.active_route if pc != null else 0
	if pc != null and pc.per_vehicle_route():
		active = int(st.route)   # развилка с выбором маршрута машиной: навес действует для тех, кто едет по его маршруту
	var half := body_length() * 0.5
	var best := -1.0
	for d in host.holders():
		if not d.can_hold() or not d.applies(active) or not d.faces(float(st.dir)) or not d.holds_for(self):
			continue
		var to: float = before + (d.s - float(st.dist)) * float(st.dir) - half
		if to < (-STOP_SLACK if d == committed else -0.02):
			continue
		to = maxf(to, 0.0)
		if best < 0.0 or to < best:
			best = to
			_cand = d
	return best


## Ограничение перед найденным стопом. Если точка остановки центра лежит на текущем куске, запоминаем её: _physics_process встанет ровно в ней
func _aim_stop(cs: ConstraintSet, to: float, br: float) -> void:
	_stop_commit = _cand
	cs.add(Constraint.stop(to, br, &"control", _cand))
	var target := _dist + _dir * to
	if target >= -0.001 and target <= _len + 0.001:
		hold_device = _cand
		_hold_s = clampf(target, 0.0, _len)


## Дошли до точки остановки: встаём ровно в ней
func _hold_stop() -> void:
	_dist = _hold_s
	state.dist = _hold_s
	_apply_pose_fast()
	_hold_s = -1.0
	mode = Mode.HALTED
	halt_reason = &"control"
	speed = 0.0
	target_speed = 0.0


## Трогаемся после остановки
# ---------- Задний ход ----------

func is_reversing() -> bool:
	return reverse_left > 0.0


## Сдать назад на dist ю по той же полосе и поехать дальше вперёд. Только на проводе, с тянущим мотором. Того, что сзади, машина не видит
func start_reverse(dist := REVERSE_DIST) -> bool:
	if _held or not motor_on() or not _road_valid() or (mode != Mode.DRIVING and mode != Mode.HALTED):
		return false
	mode = Mode.DRIVING
	halt_reason = &""
	hold_device = null
	_hold_s = -1.0
	speed = 0.0
	target_speed = 0.0
	reverse_left = dist
	return true


## Шаг назад: ходьба в обратную сторону, нос машины (dir) не меняется. Дальше конца дороги не сдаёт
func _reverse_step(delta: float) -> void:
	var step := minf(REVERSE_SPEED * delta, reverse_left)
	var back := state.duplicate()
	back.dir = -_dir
	var nxt := PathWalker.advance(back, step, ROAD_LAYER, _cross)
	if nxt.is_empty():
		_end_reverse()
		return
	nxt.dir = -float(nxt.dir)
	_set_state(nxt)
	_apply_pose()
	reverse_left -= step
	if reverse_left <= 0.0001:
		_end_reverse()


func _end_reverse() -> void:
	reverse_left = 0.0
	_plan_stamp = -1
	_mag_track = null   # магниты считаем заново с этого места


func _resume() -> void:
	mode = Mode.DRIVING
	halt_reason = &""
	hold_device = null
	_hold_s = -1.0
	target_speed = _plan_speed(true)   # зовётся из `decide`, то есть внутри тика


## Встали на самом краю маршрута
func _halt() -> void:
	_exit_speed = speed
	if _crv != null:
		state.dist = _len if _dir > 0.0 else 0.0
		_dist = float(state.dist)
		_apply_pose_fast()
	mode = Mode.HALTED
	halt_reason = &"end"
	speed = 0.0
	target_speed = 0.0


# ==========================================
# Вне провода (ATTN_28 §28.12)
# ==========================================

## Конец дороги: встать у края или, по правилу COAST, уехать с него на физике
func _leave_road_end() -> void:
	_halt()
	if CSM.rules.end_of_road != CarRules.EndOfRoad.COAST or body == null:
		return
	release(-entity.global_basis.z * _exit_speed, Vector3.ZERO, true)


## Снять машину с провода и отдать физике. motor_drives: мотор тянет дальше (съехала на ходу)
func release(linear: Vector3, angular: Vector3, motor_drives: bool) -> void:
	if _held or body == null:
		return
	_lose_road()
	mode = Mode.FREE
	body.release(linear, angular, motor_drives)


# ---------- Сход с провода, как on_derailed у вагона ----------

## Сойти с провода с заданной скоростью тела. motor_drives: мотор тянет дальше. Данные аварии остаются для инфопанели
func derail(linear: Vector3, motor_drives: bool) -> void:
	if _held or body == null:
		return
	var info := crash
	release(linear, Vector3.ZERO, motor_drives)
	crash = info


## Дорогу под машиной убрали: падает, сохраняя ход
func _road_lost() -> void:
	if _held or body == null or mode == Mode.OFF_ROAD:
		_lose_road()
		return
	var back := -1.0 if reverse_left > 0.0 else 1.0
	derail(-entity.global_basis.z * speed * back, mode == Mode.DRIVING)


## Скорость удара, с которой авария сбивает эту машину с провода, ю/с; 0: не сбивает
func crash_derail_speed() -> float:
	return _config().crash_derail_speed if _config() != null else 0.0


func body_mass() -> float:
	return _config().mass if _config() != null else 1.0


func body_height() -> float:
	return _body_size().y


## Скорость тела вне провода, ю/с; у замороженного нуль
func body_velocity() -> Vector3:
	return Vector3.ZERO if body == null or body.rb.freeze else body.rb.linear_velocity


## Есть ли выключатель мотора вне дороги (машины с C_KinematicsCar)
func has_table_motor() -> bool:
	return body != null and (mode == Mode.OFF_ROAD or mode == Mode.FREE)


func table_motor_running() -> bool:
	return mode == Mode.FREE and body != null and body.drive and motor_on()


## Мотор на столе: включение снимает защиту и пускает машину, выключение блокирует колёса редуктором
func set_table_motor(on: bool) -> void:
	if _held or not has_table_motor():
		return
	if not on:
		if mode == Mode.FREE:
			body.drive = false
		return
	_reset_motor()
	if mode == Mode.FREE:
		body.drive = true
	else:
		release(Vector3.ZERO, Vector3.ZERO, true)


## Кадр вне провода: сущность идёт за телом
func _free_step(delta: float) -> void:
	if body == null:
		return
	if body.drive:
		_protect(delta)   # защита снимает мотор только у уехавшей на ходу
	speed = body.sync(motor_on())
	if entity.global_position.y < FALL_KILL_Y:
		_lose_road()


## ⚡ Пинок PgUp (вперёд) и PgDn (назад), как у вагона
func on_train_kicked(data: Dictionary) -> void:
	var power := float(data.get("power_kick", 0.0))
	if _held or body == null or power == 0.0:
		return
	var fwd := -entity.global_basis.z
	fwd.y = 0.0
	if fwd.length_squared() < 0.0001:
		return
	var dir := fwd.normalized().rotated(Vector3.UP, float(data.get("angle", 0.0)))
	if mode != Mode.FREE:
		var moving := mode == Mode.DRIVING or mode == Mode.CRASHED
		release(-entity.global_basis.z * speed, Vector3.ZERO, moving)
	body.push(dir * power * RailPhysics.KICK_IMPULSE_K, float(data.get("height", 0.0)))


## Точки колёс для бокового трения: x и z в машине, y угол поворота колеса, рад
func wheel_points() -> PackedVector3Array:
	var res := PackedVector3Array()
	var vis := entity.get_comp(C_CarVisual) as C_CarVisual
	if vis != null and vis.wheels != null:
		for w in vis.wheels.wheels:
			res.append(Vector3(w.x, vis.wheels.wheel_angle(w), w.z))
	if res.size() < 3:   # у модели нет ролей wheel_<n>: четыре угла по габаритам
		res.clear()
		for sx: float in [-1.0, 1.0]:
			for sz: float in [-1.0, 1.0]:
				res.append(Vector3(sx * body_width() * 0.42, 0.0, sz * body_length() * 0.32))
	return res


## D7: машину, оставшуюся вне дороги, ставим на высоту опоры под ней (стол: колёса на его высоте)
func _snap_height() -> void:
	var sy := _surface_y(entity.global_position)
	if not is_nan(sy):
		entity.global_position.y = sy


## ⚡ Машину бросили мимо дороги: на нулевом уровне колёса на опору под ней (в драге машина парит над столом), с высоты падает
func on_car_dropped(data: Dictionary) -> void:
	if body != null:
		_drop_pending = true   # на физику, как только драг снят, как вагон на столе
	elif int(data.get("lift_levels", 0)) == 0:
		_snap_height()


## D7: мотор тянет (не отключён автоматикой, защитой или разрядом)
func motor_on() -> bool:
	return power_on and motor_cut == &""


## D7: скорость вращения колёс, ю/с. Мотор тянет, а кузов не едет (авария, упёрлась, в воздухе): колёса крутятся на паспортной скорости
func wheel_speed() -> float:
	if reverse_left > 0.0:
		return -REVERSE_SPEED
	if mode == Mode.FREE and body != null:
		var spinning: bool = body.drive and motor_on() and (not body.grounded or speed < max_speed() * 0.5)
		return max_speed() if spinning else body.forward_speed
	if not motor_on():
		return speed
	return max_speed() if mode == Mode.CRASHED else speed


## Скорость колёс без привода, ю/с (вне провода со знаком: машина может катиться назад)
func roll_speed() -> float:
	if reverse_left > 0.0:
		return -REVERSE_SPEED
	return body.forward_speed if mode == Mode.FREE and body != null else speed


## B1 + D2: видит ли цифровая система эту машину. Система работает (виртуальный контроллер «Простого» или запитанный цифровой контроллер, `CSM.digital_active`)
## и либо устройства не обязательны (правило `devices_required` выключено: виртуальные устройства), либо на машине цифровой декодер (`is_digital`).
## Аналоговая машина без декодера для цифровой системы слепая: ни застрявшей, ни защиты
func digital_covered() -> bool:
	return CSM.digital_active() and (not CSM.rules.devices_required or is_digital())


## D7: защита. Есть ли цифровая система, которая снимает мотор у потерявшейся машины (`digital_covered`)
func _protection_on() -> bool:
	return digital_covered()


## D7: мотор тянет впустую (после аварии) дольше emergency_timeout: защита его отключает
func _protect(delta: float) -> void:
	if not motor_on() or not _protection_on():
		return
	_prot_t += delta
	if _prot_t >= CSM.rules.emergency_timeout:
		motor_cut = &"protection"


## D7: авария: мотор остаётся включённым, колёса крутятся, пока защита не отключит его
func _crashed_step(delta: float) -> void:
	_protect(delta)


## Луч к опоре мимо вагонов: у сцены вагона вложенные коллизии могут лежать на слое ground (по умолчанию), и машина «садилась» на крышу вагона
func _ray_past_wagons(from: Vector3, to: Vector3, mask: int) -> Dictionary:
	var q := PhysicsRayQueryParameters3D.create(from, to, mask)
	var space := entity.get_world_3d().direct_space_state
	for i in 8:
		var hit := space.intersect_ray(q)
		if hit.is_empty() or CSM.wagon_of(hit.get("collider") as Node) == null:
			return hit
		var skip := q.exclude
		skip.append(hit.rid)
		q.exclude = skip
	return {}


## Высота колёс над ближайшей опорой под точкой (стол, дорога, рельсы) или NAN, если опоры под ней нет
func _surface_y(pos: Vector3) -> float:
	var from := pos + Vector3.UP * SURFACE_PROBE_UP
	var hit := _ray_past_wagons(from, from + Vector3.DOWN * SURFACE_PROBE_DOWN, Global.active_layers([&"ground", ROAD_LAYER, &"tracks"]))
	if hit.is_empty():
		return NAN
	return float(hit.position.y)


## Активный маршрут куска сменился (CS4b): остаёмся на ближайшей точке новой кривой и идём в ту же сторону
func _resync_curve() -> void:
	var heading := -entity.global_basis.z
	_crv = _pc.curve
	_node = _pc.path_node
	if _crv == null or _node == null:
		_road_lost()
		return
	_len = _crv.get_baked_length()
	_dist = clampf(_crv.get_closest_offset(_node.to_local(entity.global_position)), 0.0, _len)
	var t := _node.global_transform * _crv.sample_baked_with_rotation(_dist)
	_dir = 1.0 if (-t.basis.z).dot(heading) >= 0.0 else -1.0
	state.dist = _dist
	state.dir = _dir


## Положение по общему пути (после смены куска, посадки, остановки)
func _apply_pose() -> void:
	if _crv == null:
		return
	_apply_pose_fast()


## Доля длины кузова от центра до оси
const AXLE_SHARE := 0.35
const SLOPE_RATE := 0.05
var _slope := 0.0
var _slope_at := Vector3.INF


## Мировая высота кривой на расстоянии d; за концом куска продолжается по его крайнему уклону
func _height_on_curve(d: float) -> float:
	var length := _crv.get_baked_length()
	var inside := clampf(d, 0.0, length)
	var xf := _node.global_transform
	var y := (xf * _crv.sample_baked(inside)).y
	if not is_equal_approx(d, inside):
		var back := clampf(inside + (0.3 if d < inside else -0.3), 0.0, length)
		if absf(back - inside) > 0.001:
			y += (y - (xf * _crv.sample_baked(back)).y) / absf(back - inside) * absf(d - inside)
	return y


## Центр кузова над точкой сплайна (точка плюс высота головки), смотрит вдоль хода. Один замер сплайна и одна запись transform
func _apply_pose_fast() -> void:
	var gt := _node.global_transform * _crv.sample_baked_with_rotation(_dist)
	var heading := (-gt.basis.z * _dir).normalized()
	# Наклон по базе машины, а не по одной точке под центром: на перегибах профиля кузов поворачивается постепенно
	var half := body_length() * AXLE_SHARE
	var slope := (_height_on_curve(_dist + half * _dir) - _height_on_curve(_dist - half * _dir)) / maxf(2.0 * half, 0.01)
	# Наклон меняется не быстрее SLOPE_RATE на ю пути: на стыке кусков кривая соседа ещё не видна и наклон появлялся бы разом
	var pos := gt.origin
	var moved := pos.distance_to(_slope_at)
	slope = move_toward(_slope, slope, SLOPE_RATE * moved) if moved < 2.0 else slope
	_slope = slope
	_slope_at = pos
	var flat := Vector3(heading.x, 0.0, heading.z)
	if flat.length_squared() > 0.0001:
		heading = (flat.normalized() + Vector3.UP * slope).normalized()
	var basis := entity.global_basis
	if absf(heading.y) < 0.99:
		basis = Basis.looking_at(heading, Vector3.UP)
	entity.global_transform = Transform3D(basis, gt.origin + Vector3(0.0, _head_h, 0.0))


# ==========================================
# Авария (CS3)
# ==========================================

func set_crashed(reason: StringName, role: StringName, other: C_RoadVehicle, rel_speed: float, group := 0) -> void:
	if mode == Mode.CRASHED or mode == Mode.OFF_ROAD:
		return
	mode = Mode.CRASHED
	speed = 0.0
	target_speed = 0.0
	crash = {"reason": reason, "role": role, "other": other, "speed": rel_speed, "snapshot": snapshot(), "group": group}


## Снимок состояния для журнала аварий (S1): где машина, как едет и что ограничивало скорость
func snapshot() -> Dictionary:
	var tr := state.get("track") as Node
	return {
		"name": type_name(), "track": String(tr.name) if tr != null else "", "route": int(state.get("route", 0)), "dist": float(state.get("dist", 0.0)),
		"dir": float(state.get("dir", 1.0)), "speed": speed, "target": target_speed, "mode": int(mode), "why": why.duplicate(),
	}


## Строка снимка для «Вывода»: «Красная куска Road_12 маршрут 1 dist 14.2 v 3.4→6.0 | curve 10 follow 4.1 merge - control - ahead 8.0»
static func snapshot_line(sn: Dictionary) -> String:
	var w: Dictionary = sn.get("why", {})
	var parts: PackedStringArray = []
	for k in ["curve", "follow", "merge", "control", "ahead"]:
		var v := float(w.get(k, -1.0))
		parts.append("%s %s" % [k, "-" if v < 0.0 else "%.1f" % v])
	var by := String(w.get("by", ""))
	return "«%s» кусок %s маршрут %d dist %.1f dir %+d v %.1f цель %.1f | %s%s" % [sn.get("name", ""), sn.get("track", ""), int(sn.get("route", 0)), float(sn.get("dist", 0.0)), int(float(sn.get("dir", 1.0))), float(sn.get("speed", 0.0)), float(sn.get("target", 0.0)), " ".join(parts), (" | ограничивает: " + by) if by != "" else ""]


## Причина аварии, видимая игроку
func crash_text() -> String:
	if crash.is_empty():
		return ""
	var v := "%.1f ю/с" % float(crash.get("speed", 0.0))
	match crash.reason:
		&"rear_end":
			return "Авария: догнала машину впереди (%s)" % v if crash.role == &"culprit" else "Авария: в машину врезалась другая сзади (%s)" % v
		&"head_on":
			return "Авария: встречная машина на той же полосе (%s)" % v
		&"train":
			return "Авария: столкновение с поездом (%s)" % v
	return "Авария: машины пересеклись (%s)" % v


## Название машины для сообщений (тип из паспорта)
func type_name() -> String:
	var idc: C_Identity = entity.get_comp(C_Identity) as C_Identity if entity != null else null
	var n: String = idc.get_name_e() if idc != null else ""
	return n if n != "" and n != "Unknown" else "без названия"


## Текст тоста об аварии пары (один на пару, для CSM). Слово «машина» в тексте, чтобы глагол не зависел от рода названия
## Тост цепочки (C4): в аварию вошли ещё машины, врезавшиеся в обломок. n всего машин в группе, первая пара из начала аварии
static func crash_chain_message(n: int, first_culprit: String, first_victim: String) -> String:
	return "Авария: цепочка из %d машин, началась со столкновения «%s» и «%s»" % [n, first_culprit, first_victim]


static func crash_message(reason: StringName, culprit_name: String, victim_name: String, rel_speed: float) -> String:
	var v := "%.1f ю/с" % rel_speed
	match reason:
		&"rear_end":
			return "Авария: машина «%s» догнала машину «%s» (%s)" % [culprit_name, victim_name, v]
		&"head_on":
			return "Авария: встречные машины «%s» и «%s» на одной полосе (%s)" % [culprit_name, victim_name, v]
		&"train":
			return "Авария: машина «%s» и вагон «%s» столкнулись (%s)" % [victim_name, culprit_name, v]
	return "Авария: машины «%s» и «%s» пересеклись (%s)" % [culprit_name, victim_name, v]


func _clear_crash() -> void:
	crash = {}


## D7: мотор снова тянет (посадили на провод, взяли в руки)
func _reset_motor() -> void:
	magnet_hold_t = 0.0
	motor_cut = &""
	_prot_t = 0.0


# ==========================================
# Сейв и загрузка
# ==========================================

func save_data() -> Dictionary:
	return {
		'comp_path': get_script().resource_path,
		'comp_name': get_script().resource_path.get_file().get_basename(),
		'on_road': mode != Mode.OFF_ROAD and mode != Mode.FREE,
		'free': mode == Mode.FREE,
		'free_drive': mode == Mode.FREE and body != null and body.drive,
		'flags_custom': _flags_custom,
		'flags': ",".join(_flags),
		'charge': _charge,
		'magnet_limit': magnet_limit,
		'lights_on': lights_on,
		'power_on': power_on,
		'devices_custom': _devices_custom,
		'devices': _devices.map(func(d: CarDeviceConfig) -> Dictionary: return d.to_dict()),
	}


func load_data(data: Dictionary) -> void:
	_saved_on_road = bool(data.get("on_road", false))
	_saved_free = bool(data.get("free", false))
	_saved_drive = bool(data.get("free_drive", false))
	if bool(data.get("flags_custom", false)):
		set_custom_flags(C_RoadVehicle.parse_flags(String(data.get("flags", ""))))
	_charge = float(data.get("charge", -1.0))
	magnet_limit = float(data.get("magnet_limit", 0.0))
	lights_on = bool(data.get("lights_on", false))
	power_on = bool(data.get("power_on", true))
	if bool(data.get("devices_custom", false)):
		_devices = []
		for d in data.get("devices", []):
			var c := CarDeviceConfig.from_dict(d)
			if c != null:
				_devices.append(c)
		_devices_custom = true
		devices_version += 1


## Вызывается из SaveManager после того, как все объекты расставлены. Положение и поворот машина уже получила из сейва вместе с
## сущностью, здесь только находим полосу под ней. false: машина была на полосе, но дороги под ней пока нет (коллизии не готовы),
## SaveManager повторит попытку через кадр. true: села или садиться не нужно
func restore_after_load() -> bool:
	if _saved_free:
		_saved_free = false
		_drop_pending = true   # сохранена вне провода: снова на физику, могла быть в воздухе
	if not _saved_on_road:
		return true
	if not entity.is_inside_tree():
		return false
	var from := entity.global_position + Vector3.UP * LOAD_RAY_UP
	var q := PhysicsRayQueryParameters3D.create(from, from + Vector3.DOWN * LOAD_RAY_DOWN, Global.active_layers([ROAD_LAYER]))
	var hit := entity.get_world_3d().direct_space_state.intersect_ray(q)
	if hit.is_empty():
		return false
	var node: Node = hit.collider
	while node != null and not node is Entity:
		node = node.get_parent()
	var road := node as Entity
	var pc := road.get_comp(C_Path) as C_Path if road != null else null
	if pc == null or pc.path_node == null or pc.curve == null:
		return false
	var local := pc.path_node.to_local(entity.global_position)
	var route := pc.route_at(local)
	var dist := pc.curve_of(route).get_closest_offset(local)
	return snap_to(road, route, dist, -entity.global_basis.z)
