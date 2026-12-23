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
## Вагоны машину не видят (слой cars), машина вагоны тоже: она только ходит по сплайну и не имеет физики.

## Слой пути, по которому ходит машина
## C4 b): давление виновной на обломок при опции `crash_push`: доля паспортной скорости под нагрузкой и предел пути, ю
const CRASH_PUSH_SPEED_FRAC := 0.25
## C5: множитель половины ширины кузова в допуске, насколько ось машины на соседнем маршруте того же куска может быть сдвинута от моего маршрута, чтобы мешать (допуск ещё включает 0.6 длины кузова)
const SHARED_LATERAL := 1.0
const CRASH_PUSH_MAX := 60.0
const ROAD_LAYER := &"roads"
## Параметры по умолчанию, если в паспорте нет CarConfig
const DEFAULT_SPEED := 10.0
const DEFAULT_ACCEL := 6.0
const DEFAULT_BRAKE := 12.0
const DEFAULT_LAT_ACCEL := 3.0
## Насколько вперёд заглядываем из остановки, ю: есть ли дальше дорога
const RESUME_PROBE := 0.5
## Шаг просмотра пути вперёд при выборе скорости, ю, и запас к тормозному пути, ю
const LOOK_STEP := 1.0
const LOOK_MARGIN := 2.0
const LOOK_MAX := 40.0
## Контроль дистанции (CS4g, CSM.keep_distance): зазор между кузовами, ю, и выдержка по времени, с
const FOLLOW_GAP := 0.8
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

## XX claude-car CS6 D1: FREE это уход с дороги по инерции (правило end_of_road = COAST): провода нет, машина катится прямо по касательной с трением
enum Mode { OFF_ROAD, DRIVING, HALTED, CRASHED, FREE }   # не на полосе, едет, стоит на конце дороги, авария, катится без провода

## XX claude-car CS6 D1 (уход с дороги)
## Разрыв направляющего провода, который машина преодолевает и «ловит» провод следующего куска, ю (ATTN_28 D1, guide_gap)
const GUIDE_GAP := 1.0
## Запас к разрыву на отступ коллизии куска от торца (у куска она короче на collision_end_inset), ю
const CATCH_EXTRA := 0.8
## Воронка: насколько машина может быть сбоку от оси полосы, ю, и насколько близко должно совпадать направление (косинус угла)
const CATCH_LATERAL := 0.9
const CATCH_MIN_COS := 0.5
## Высота, ниже которой упавшая машина снимается с дороги, ю
const FALL_KILL_Y := -30.0
## Высота поверхности под катящейся машиной (стол, дорога, рельсы) берётся лучом вниз от точки выше на FREE_PROBE_UP (ступенька вверх) на FREE_PROBE_DOWN.
## Ближе CarTuning free_snap над поверхностью машина прилипает к ней (идёт по склону), выше летит и падает.
## Числа падения, кувырка, пробы и толкания живут в CarTuning (F3, вкладка «Машина»)
const FREE_PROBE_UP := 0.6
const FREE_PROBE_DOWN := 400.0
## Меньший косинус между ходом толкающей и проводом толкаемой машины: поперёк провода машина не сдвигается
const SHOVE_MIN_COS := 0.7
## F1: быстрее этого сбитая машина не скользит, ю/с
const SLIDE_MAX := 60.0
## Глубина цепочки толкания: машина толкает машину, та толкает следующую
const PUSH_CHAIN := 4

var mode := Mode.OFF_ROAD
## Состояние ходьбы {track, route, dist, dir}. Пусто, когда машина не на полосе
var state: Dictionary = {}
var speed := 0.0
## Скорость, к которой машина стремится (обновляется в тике CSM)
var target_speed := 0.0
## Описание аварии {reason, role, other, speed}, пока mode == CRASHED
var crash: Dictionary = {}
## Почему стоит в HALTED: &"end" (конец дороги) или &"control" (держит стоп-секция или парковка)
var halt_reason: StringName = &""
## Навес (стоп, парковка), который держит или собирается держать машину на текущем куске (CS4c), иначе null
var hold_device: RoadDevice = null
var _cand: RoadDevice = null     # лучший навес, найденный последним вызовом _control_dist

var _free_dist := 0.0       # D1: сколько проехала без провода, ю
var _vy := 0.0              # D1: вертикальная скорость катящейся машины, ю/с (вверх положительная)
var _ride := 0.0            # D1: насколько центр кузова выше поверхности опоры (высота головки минус высота основания куска)
var _free_grounded := false # D1: машина касается опоры (трение действует только на ней)
var _fall_said := false     # D1: сообщение о падении уже показано
var _free_fwd := Vector3.FORWARD   # D1: горизонтальное направление качения (кувырок поворачивает кузов, но не ход)
var _air_t := 0.0           # D1: сколько в воздухе подряд, с
var _air_pitch := 0.0       # D1: накопленный угол кувырка, рад
var _tumble_w := 0.0        # D1: угловая скорость кувырка, рад/с
var _stalled := false       # D7: упёрлась в препятствие, мотор тянет (колёса буксуют)
var _charge := -1.0         # D4: заряд аккумулятора, доля 0..1 (-1: ещё не задан, берётся из паспорта устройства при первом обращении)
var _probe_shape: BoxShape3D
## F1: машина сбита поездом: она не едет по проводу, а скользит со скоростью удара (_slide, горизонтальный вектор, ю/с), гасится CarTuning slide_friction;
## train_hit: удар этого эпизода уже записан как авария (до посадки на провод или драга); _train_t: недавно толкал вагон (проба не видит вагонов)
var _slide := Vector3.ZERO
var _train_t := 0.0
var train_hit := false
var _blocked := false       # D7: проба пути упёрлась во что-то неподвижное
var _push_mu := 0.0         # D7: сопротивление толкаемого (трение предмета или машины), ограничивает скорость толкающей
## XX claude-car CS6 D7: причина отключения мотора. Пусто: мотор тянет. &"protection" цифровая защита (emergency_timeout), позже &"battery" (D4)
## и &"stop" (автоматика дороги). У мотора нет качения: пока он тянет, машина едет, пока не упрётся или не упадёт; отключённый гасится редуктором
var motor_cut := &""
var _pushed := 0.0          # C4 b): сколько виновная уже протолкнула обломок, ю
var _prot_t := 0.0          # D7: сколько мотор тянет впустую (вне провода, упёршись, после аварии), с
## Лежит вверх колёсами после падения (сбрасывается, когда машину берут в руки)
var flipped := false
var _saved_on_road := false
var _held := false          # машина призрак или в драге: не едет
var _hold_s := -1.0         # точка остановки по элементу управления на текущем маршруте (dist), -1 нет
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
	CSM.register(self)


func _exit_tree() -> void:
	if is_instance_valid(CSM):
		CSM.unregister(self)


func on_component_added(t: Script) -> void:
	if t == C_Drag or t == C_Ghost:
		_held = true
		flipped = false
		_reset_motor()
		_reset_train()


func on_component_removed(t: Script) -> void:
	_held = (t != C_Drag and entity.has_comp(C_Drag)) or (t != C_Ghost and entity.has_comp(C_Ghost))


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


## Расход за кадр: мотор тянет и едет (расход растёт со скоростью), буксует (упёршаяся, авария, вверх колёсами) на полном токе; стоит с отключённым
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
				factor = 1.0 if (_stalled or flipped or not _free_grounded) else 0.3 + 0.7 * clampf(speed / vmax, 0.0, 1.0)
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
	return total_ahead - body_length() * 0.5 - e.half_len <= ir.range_dist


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


## Габариты кузова для проверки аварий, ю
func body_length() -> float:
	return _config().length if _config() != null else 5.0


func body_width() -> float:
	return _config().width if _config() != null else 2.2


# ==========================================
# Посадка и потеря полосы
# ==========================================

## Посадка на полосу. world_dir: в какую сторону смотрит машина, по нему выбирается направление ходьбы. false: полосы нет
func snap_to(track: Entity, route: int, dist: float, world_dir: Vector3) -> bool:
	_plan_stamp = -1   # C3: переставили, кэш плана пути недействителен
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
	_mag_track = null   # D5: посадили заново, магниты считаем с этого места
	_reset_train()
	_set_state(st)
	hold_device = null
	halt_reason = &""
	_hold_s = -1.0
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
	_clear_crash()
	state = {}
	_track = null
	_pc = null
	_crv = null
	hold_device = null
	halt_reason = &""
	_hold_s = -1.0
	mode = Mode.OFF_ROAD
	speed = 0.0
	target_speed = 0.0
	_vy = 0.0
	_free_grounded = false
	_air_t = 0.0
	_air_pitch = 0.0
	_tumble_w = 0.0
	_stalled = false   # D7: отключение мотора (защита, разряд) остаётся: машина стоит с отключённым мотором, пока её не возьмут в руки или не посадят на провод
	_prot_t = 0.0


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
	if mode == Mode.FREE:
		_free_step(delta)   # D1: едет от мотора без провода
		return
	if mode == Mode.CRASHED and not _held:
		_crashed_step(delta)
	if mode != Mode.DRIVING or _held:
		return
	var t0 := Time.get_ticks_usec()
	if not _road_valid():
		_lose_road()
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
			if CSM.rules.end_of_road == CarRules.EndOfRoad.COAST:
				_go_free()   # D1: у конца дороги не тормозит, уходит по инерции
			else:
				_halt()
		else:
			_set_state(nxt)
			_apply_pose()
	CSM.add_step_usec(Time.get_ticks_usec() - t0)


## Решения 20 Гц (вызывает CSM)
func decide(_dt: float) -> void:
	match mode:
		Mode.DRIVING:
			if not _road_valid():
				_lose_road()
			elif not _held:
				target_speed = _plan_speed(true)   # C2: решения тика читают общий снимок индекса движения
		Mode.HALTED:
			if not _road_valid():
				_lose_road()
			elif halt_reason == &"control":
				if hold_device == null or hold_device.host == null or not hold_device.holds_for(self):
					_resume()   # катушку выключили, вышло время стопа, на парковке дали «поехали» или пропало питание
			elif not PathWalker.advance(state, RESUME_PROBE, ROAD_LAYER, _cross).is_empty():
				_resume()   # дорогу достроили
		Mode.CRASHED:
			if not _road_valid():
				_lose_road()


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
	# Элемент управления на текущем куске (стоп-секция, парковка): тормозим до точки остановки
	_hold_s = -1.0
	hold_device = null
	var cd := _control_dist(state)
	if cd >= 0.0:
		hold_device = _cand
		_hold_s = hold_device.s
		cs.add(Constraint.stop(cd, br, &"control", hold_device))
		return cs
	# Вперёд по плану пути: шаг LOOK_STEP внутри куска, на стыке вход на следующий кусок. Запас LOOK_STEP + JOINT к дальности нужен, чтобы в плане был кусок,
	# на который прежний просмотр успевал перейти, пока пройденное меньше дальности
	var look := look_distance()
	var pa := _plan_cached(look + LOOK_STEP + PathAhead.JOINT)
	var n := pa.size()
	var d := 0.0
	var si := 0
	var local := 0.0   # пройдено по текущему отрезку плана
	while d < look and si < n:
		var seg: PathAhead.Seg = pa.segments[si]
		if seg.length - local > LOOK_STEP:
			local += LOOK_STEP
			d += LOOK_STEP
			var st: Dictionary = seg.state.duplicate()
			st.dist = float(seg.from_dist) + seg.dir * local
			cs.add(Constraint.ceiling(_limit_at(st), d, br, &"ahead"))
			continue
		d += seg.length - local
		if si + 1 >= n:
			if pa.ends and CSM.rules.end_of_road != CarRules.EndOfRoad.COAST:   # D1: при «Уходе по инерции» у края не тормозим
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
		var cd_next := _control_dist(entry)
		if cd_next >= 0.0:
			cs.add(Constraint.stop(d + cd_next, br, &"control", _cand))
			return cs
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
	if mode == Mode.DRIVING and speed < 0.05 and hold_device == null:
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
			if rel_out + half <= 0.0:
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
				r.t_out = ConflictZone.travel_time(rel_out + half, speed, accel(), max_speed())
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
	var gap := d0 + ahead - body_length() * 0.5 - e.half_len - FOLLOW_GAP - speed * FOLLOW_HEADWAY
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


## Расстояние до ближайшей точки остановки навеса на куске состояния st, ю; -1: навеса нет, он не держит эту машину, его маршрут не активен
## или точку уже проехали. Лучший навес остаётся в _cand
func _control_dist(st: Dictionary) -> float:
	_cand = null
	var host = CSM.devices_of(st.track)
	if host == null:
		return -1.0
	var pc := (st.track as Entity).get_comp(C_Path) as C_Path
	var active := pc.active_route if pc != null else 0
	if pc != null and pc.per_vehicle_route():
		active = int(st.route)   # развилка с выбором маршрута машиной: навес действует для тех, кто едет по его маршруту
	var best := -1.0
	for d in host.devices:
		if not d.can_hold() or not d.applies(active) or not d.holds_for(self):
			continue
		var to = (d.s - float(st.dist)) * float(st.dir)
		if to < -0.02:
			continue
		to = maxf(to, 0.0)
		if best < 0.0 or to < best:
			best = to
			_cand = d
	return best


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
func _resume() -> void:
	mode = Mode.DRIVING
	halt_reason = &""
	hold_device = null
	_hold_s = -1.0
	target_speed = _plan_speed(true)   # зовётся из `decide`, то есть внутри тика


## Встали на самом краю маршрута
func _halt() -> void:
	if _crv != null:
		state.dist = _len if _dir > 0.0 else 0.0
		_dist = float(state.dist)
		_apply_pose_fast()
	mode = Mode.HALTED
	halt_reason = &"end"
	speed = 0.0
	target_speed = 0.0


## D1: сошли с провода у края маршрута: встаём на край, отпускаем кусок и катимся дальше по касательной. Вертикальная составляющая хода
## (съезд с пандуса) уходит в баллистику, горизонтальная остаётся скоростью качения
func _go_free() -> void:
	if _crv != null:
		state.dist = _len if _dir > 0.0 else 0.0
		_dist = float(state.dist)
		_apply_pose_fast()
	var f3 := (-entity.global_basis.z).normalized()
	_vy = speed * f3.y
	speed *= sqrt(maxf(1.0 - f3.y * f3.y, 0.0))
	var vis := _track.get_comp(C_StyleVisual) as C_StyleVisual if _track != null else null
	_ride = _head_h - vis.style.base_height() if vis != null and vis.style != null else 0.0
	state = {}
	_track = null
	_pc = null
	_crv = null
	hold_device = null
	halt_reason = &""
	_hold_s = -1.0
	target_speed = 0.0
	_free_dist = 0.0
	_free_grounded = false
	_fall_said = false
	_reset_motor()
	flipped = false
	_air_t = 0.0
	_air_pitch = 0.0
	_tumble_w = 0.0
	_free_fwd = Vector3(f3.x, 0.0, f3.z).normalized() if absf(f3.y) < 0.99 else Vector3.FORWARD
	mode = Mode.FREE


## D1: шаг катящейся машины каждый физический кадр: трение на опоре, движение прямо, высота по поверхности под ней (ступеньки, склоны),
## полёт и падение там, где поверхность ниже, ловля провода в первом метре
func _free_step(delta: float) -> void:
	if _held:
		_lose_road()   # взяли в драг: дальше решает посадка или бросок
		return
	var fwd := _free_fwd
	if _free_grounded:
		var cf := _config()
		if motor_on() and not flipped:   # вверх колёсами мотор вхолостую: ходу нет
			speed = move_toward(speed, max_speed(), cf.accel * delta)   # D7: мотор тянет, пока его не отключат
		else:
			speed = move_toward(speed, 0.0, cf.motor_drag * delta)   # отключён: редуктор гасит ход, не качение
	_protect(delta)
	# F1: сбитая поездом машина скользит (_slide) вместе с тягой мотора вдоль курса
	var vel := fwd * speed + _slide
	var vlen := vel.length()
	var mdir := vel / vlen if vlen > 0.0001 else fwd
	_train_t = maxf(_train_t - delta, 0.0)
	var step := _probe_free(mdir, vlen * delta)   # D7: упёрлась: едем только до препятствия, мотор тянет
	if _stalled:
		speed = 0.0
		_slide = Vector3.ZERO
	elif _push_mu > 0.0:
		# толкает: трение толкаемого ограничивает скорость
		speed = minf(speed, max_speed() / (1.0 + _push_mu * CarTuning.v(&"push_resist")))
	if _free_grounded and _slide != Vector3.ZERO:
		_slide = _slide.move_toward(Vector3.ZERO, CarTuning.v(&"slide_friction") * delta)
	var pos := entity.global_position + mdir * step
	_free_dist += step
	var sy := _surface_y(pos)
	if not is_nan(sy) and flipped:
		sy += _config().height   # вверх колёсами центр кузова выше опоры на высоту кузова
	var was_air := not _free_grounded
	_free_grounded = false
	if is_nan(sy):
		# опоры нет совсем: край стола
		if not _fall_said:
			_fall_said = true
			Toasts.say("Машина «%s» съехала с дороги и упала" % type_name(), Toasts.BAD, Toasts.DEFAULT_SECONDS, StringName("fall:%d" % entity.get_instance_id()))
		_vy -= CarTuning.v(&"fall_gravity") * delta
		pos.y += _vy * delta
		_tumble(delta)
		if pos.y < FALL_KILL_Y:
			entity.global_position = pos
			_lose_road()
			return
	elif _vy <= 0.0 and pos.y <= sy + CarTuning.v(&"free_snap"):
		pos.y = sy   # на опоре: идём по её высоте
		_vy = 0.0
		_free_grounded = true
	else:
		_vy -= CarTuning.v(&"fall_gravity") * delta
		pos.y += _vy * delta
		_tumble(delta)
		if _vy <= 0.0 and pos.y <= sy:
			pos.y = sy   # приземлилась
			_vy = 0.0
			_free_grounded = true
	if _free_grounded and was_air:
		_land()
	if _free_grounded:
		_air_t = 0.0
		if not flipped:
			entity.global_basis = entity.global_basis.orthonormalized().slerp(Basis.looking_at(fwd, Vector3.UP), clampf(8.0 * delta, 0.0, 1.0))
	entity.global_position = pos
	if not train_hit and _free_dist <= GUIDE_GAP + CATCH_EXTRA and _try_catch(fwd):
		return
	if _free_grounded and speed <= 0.0 and not motor_on() and _slide.length() < 0.05:
		_lose_road()   # мотор отключён и ход погашен: стоит на месте вне дороги (с тянущим мотором упёршаяся машина остаётся в FREE и буксует)


## D7: проба пути прямо на step: возвращает, сколько машина проехала бы до препятствия (≤ step). Упёрлась: _stalled (скорость нуль, мотор тянет,
## колёса буксуют). Лёгкий предмет (RigidBody3D) и машина сдвигаются: толкание, _push_mu это сопротивление толкаемого
func _probe_free(fwd: Vector3, step: float) -> float:
	_push_mu = 0.0
	var allowed := _probe_move(fwd, step, null, 0, speed)
	_stalled = _blocked
	return allowed


## D7: курс кузова в плоскости (у катящейся машины курс качения: кувырок поворачивает кузов, но не ход)
func _heading() -> Vector3:
	if mode == Mode.FREE:
		return _free_fwd
	var f := -entity.global_basis.z
	f.y = 0.0
	return f.normalized() if f.length_squared() > 0.0001 else Vector3.FORWARD


## D7: проба пути по направлению dir (плоскость XZ) на dist: сколько машина смогла бы пройти до препятствия (≤ dist). Препятствие: твёрдое тело или
## основание на слоях PROBE_LAYERS вагона (как у вагона, C_Coupler._probe_obstacles: коробка кузова с поднятым низом, ход вперёд на шаг плюс запас)
## и другие машины по точному контуру кузова (CarContact), кроме едущей в ту же сторону по проводу (её ведёт логика провода) и pusher (кто нас толкает).
## Предмет RigidBody3D получает импульс, машину сдвигает её _shove (цепочкой: толкаемая сама проверяет, что у неё впереди). v_push: скорость толкающей
func _probe_move(dir: Vector3, dist: float, pusher: C_RoadVehicle, depth: int, v_push: float) -> float:
	_blocked = false
	var allowed := dist
	var cf := _config()
	var pos := entity.global_position
	var heading := _heading()
	var lift := CarTuning.v(&"probe_lift")
	var look := CarTuning.v(&"probe_lookahead")
	if not flipped and is_inside_tree() and dist + look > 0.0:
		if _probe_shape == null:
			_probe_shape = BoxShape3D.new()
		var h := maxf(cf.height - lift, 0.1)
		_probe_shape.size = Vector3(cf.width, h, cf.length)
		var params := PhysicsShapeQueryParameters3D.new()
		params.shape = _probe_shape
		params.transform = Transform3D(Basis.looking_at(heading, Vector3.UP), pos + Vector3.UP * (lift + h * 0.5))
		params.motion = dir * (dist + look)
		params.collision_mask = Global.active_layers(C_Coupler.PROBE_LAYERS)
		if _train_t > 0.0:
			params.collision_mask &= ~Global.active_layers([&"trains"])   # F1: поезд толкает нас, а не мы его: вагонов не видим, пока он рядом
		params.collide_with_bodies = true
		params.collide_with_areas = true   # основание трака это Area3D
		var space := entity.get_world_3d().direct_space_state
		var res := space.cast_motion(params)
		if res.size() >= 2 and res[1] < 1.0:
			allowed = clampf((dist + look) * res[0], 0.0, dist)
			_blocked = true
			params.transform.origin += params.motion * res[1]
			params.motion = Vector3.ZERO
			var any_rb := false
			var static_hit := false
			for hit in space.intersect_shape(params, 8):
				var rb := hit.get("collider") as RigidBody3D
				if rb == null:
					static_hit = true
					continue
				any_rb = true
				var rel := v_push - rb.linear_velocity.dot(dir)
				if rel > 0.0:
					rb.sleeping = false
					rb.apply_central_impulse(dir * rel * minf(rb.mass, CarTuning.v(&"push_mass")))
				var pm: PhysicsMaterial = rb.physics_material_override
				_push_mu = maxf(_push_mu, pm.friction if pm != null else CarTuning.v(&"object_friction"))
			_blocked = static_hit or not any_rb   # одни лёгкие предметы: толкаем, иначе упёрлись
	var d2 := Vector2(dir.x, dir.z)
	var h2 := Vector2(heading.x, heading.z)
	for o in CSM.get_vehicles():
		if o == self or o == pusher or o.is_held() or o.entity == null or not o.entity.is_inside_tree():
			continue
		var oh := o._heading()
		if o.mode == Mode.DRIVING and o.speed > 0.1 and oh.dot(dir) > 0.5:
			continue   # едет в ту же сторону по проводу: решает логика провода
		var oc := o._config()
		var op := o.entity.global_position
		var d := CarContact.travel(Vector2(pos.x, pos.z), h2, cf.length * 0.5, cf.width * 0.5, Vector2(op.x, op.z), Vector2(oh.x, oh.z), oc.length * 0.5, oc.width * 0.5, d2)
		if d > dist + look:
			continue
		var overlap := maxf(dist - d, 0.0)
		var moved := o._shove(dir, overlap, self, depth + 1, v_push) if overlap > 0.0 else 0.0
		allowed = minf(allowed, d + moved)
		if moved > 0.0:
			_push_mu = maxf(_push_mu, CarTuning.v(&"car_friction") + o._push_mu)
		if moved < overlap - 0.001:
			_blocked = true
	return allowed


## D7: машину толкает другая вдоль dir на dist. Возвращает, на сколько удалось сдвинуть
func shove(dir: Vector3, dist: float) -> float:
	return _shove(dir, dist, null, 0, speed)


## Толкание с цепочкой: сначала смотрим, что впереди у самой толкаемой (стена, другая машина), и сдвигаемся не дальше. Вне дороги и вне провода сдвигается
## свободно, на проводе только вдоль провода (поперёк не движется), сдвинутая за конец провода слезает с него и остаётся вне дороги (вариант b) C4)
func _shove(dir: Vector3, dist: float, pusher: C_RoadVehicle, depth: int, v_push: float) -> float:
	if _held or dist <= 0.0 or depth > PUSH_CHAIN:
		return 0.0
	_push_mu = 0.0
	var allowed := _probe_move(dir, dist, pusher, depth, v_push)
	_blocked = false
	if allowed <= 0.0001:
		return 0.0
	if mode == Mode.OFF_ROAD or mode == Mode.FREE or _crv == null:
		entity.global_position += dir * allowed
		_snap_height()
		return allowed
	var gt := _node.global_transform * _crv.sample_baked_with_rotation(_dist)
	var along := (-gt.basis.z).normalized().dot(dir)   # вдоль возрастания dist по кривой
	if absf(along) < SHOVE_MIN_COS:
		return 0.0
	var w := allowed * signf(along)
	var st := state.duplicate()
	var flip := signf(w) != float(st.dir)
	st.dir = signf(w)
	var nxt := PathWalker.advance(st, absf(w), ROAD_LAYER, _cross)
	if not nxt.is_empty():
		if flip:
			nxt.dir = -float(nxt.dir)
		_set_state(nxt)
		_apply_pose()
		return allowed
	# конец провода: встаём на край и слезаем с него
	var edge := _len if w > 0.0 else 0.0
	var rest := maxf(absf(w) - absf(edge - _dist), 0.0)
	state.dist = edge
	_dist = edge
	_apply_pose_fast()
	_lose_road()
	entity.global_position += dir * rest
	_snap_height()
	return allowed


## D7: машину, оставшуюся вне дороги, ставим на высоту опоры под ней (стол: колёса на его высоте)
func _snap_height() -> void:
	var sy := _surface_y(entity.global_position)
	if not is_nan(sy):
		entity.global_position.y = sy


## ⚡ Машину бросили мимо дороги: колёса на опору под ней (в драге машина парит над столом)
func on_car_dropped(data: Dictionary) -> void:
	if int(data.get("lift_levels", 0)) == 0:
		_snap_height()


## D7: мотор тянет (не отключён автоматикой, защитой или разрядом)
func motor_on() -> bool:
	return motor_cut == &""


## D7: скорость вращения колёс, ю/с. Мотор тянет, а кузов не едет (упёрлась, авария, в воздухе): колёса крутятся на паспортной скорости
func wheel_speed() -> float:
	if not motor_on():
		return speed
	match mode:
		Mode.CRASHED:
			return max_speed()
		Mode.FREE:
			return max_speed() if (_stalled or flipped or not _free_grounded) else speed
	return speed


## B1 + D2: видит ли цифровая система эту машину. Система работает (виртуальный контроллер «Простого» или запитанный цифровой контроллер, `CSM.digital_active`)
## и либо устройства не обязательны (правило `devices_required` выключено: виртуальные устройства), либо на машине цифровой декодер (`is_digital`).
## Аналоговая машина без декодера для цифровой системы слепая: ни застрявшей, ни защиты
func digital_covered() -> bool:
	return CSM.digital_active() and (not CSM.rules.devices_required or is_digital())


## D7: защита. Есть ли цифровая система, которая снимает мотор у потерявшейся машины (`digital_covered`)
func _protection_on() -> bool:
	return digital_covered()


## D7: мотор тянет впустую (вне провода, упёршись, после аварии) дольше emergency_timeout: защита его отключает
func _protect(delta: float) -> void:
	if not motor_on() or not _protection_on():
		return
	_prot_t += delta
	if _prot_t >= CSM.rules.emergency_timeout:
		motor_cut = &"protection"


## D7: авария: мотор остаётся включённым, колёса крутятся, пока защита не отключит его
func _crashed_step(delta: float) -> void:
	_protect(delta)
	if CSM.rules.crash_push and motor_on():
		_push_step(delta)


## C4, вариант b) (опция `crash_push`): виновная авария машина с работающим мотором давит на обломок. Мотор под нагрузкой тянет на CRASH_PUSH_SPEED_FRAC паспортной скорости,
## пострадавшая сдвигается вдоль провода (`shove`), виновная идёт следом, пока обе не съедут с провода (конец провода: `shove` снимает машину с дороги) или не пройдёт
## CRASH_PUSH_MAX (замкнутая дорога). Защита мотора (`_protect`) и разряд батареи (D4) прекращают давление
func _push_step(delta: float) -> void:
	if crash.get("role") != &"culprit" or _pushed >= CRASH_PUSH_MAX or _held or _crv == null:
		return
	var other := crash.get("other") as C_RoadVehicle
	if other == null or not is_instance_valid(other) or other.is_held() or other.entity == null:
		return
	var fwd := -entity.global_basis.z
	fwd.y = 0.0
	fwd = fwd.normalized()
	var moved := other.shove(fwd, _config().max_speed * CRASH_PUSH_SPEED_FRAC * delta)
	if moved <= 0.0:
		return
	_pushed += moved
	shove(fwd, moved)   # виновная идёт следом, контакт не теряется; на конце провода сама слезает с него


## D1: полёт: после короткой паузы кузов крутится вокруг своей оси X носом вниз
func _tumble(delta: float) -> void:
	_air_t += delta
	if _air_t <= CarTuning.v(&"tumble_delay"):
		return
	_tumble_w = minf(_tumble_w + CarTuning.v(&"tumble_accel") * delta, CarTuning.v(&"tumble_max_w"))
	var da := _tumble_w * delta
	_air_pitch += da
	entity.global_basis = entity.global_basis.rotated(entity.global_basis.x.normalized(), -da)


## D1: приземление после кувырка: накопленный угол в пределах четверти оборота (в обе стороны) значит на колёса, иначе вверх колёсами
func _land() -> void:
	var a := fposmod(_air_pitch + PI, TAU) - PI
	flipped = _air_t > CarTuning.v(&"tumble_delay") and absf(a) > deg_to_rad(CarTuning.v(&"flip_deg"))
	if flipped:
		var level := Basis.looking_at(_free_fwd, Vector3.UP)
		entity.global_basis = level.rotated(level.x, PI)
		speed *= 0.4   # скребёт кузовом
	_air_pitch = 0.0
	_tumble_w = 0.0


## Луч к опоре мимо вагонов: у сцены вагона вложенные коллизии могут лежать на слое ground (по умолчанию), и машина «садилась» на крышу едущего вагона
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


## D1: высота центра кузова над ближайшей опорой под точкой (стол, дорога, рельсы) или NAN, если опоры под ней нет
func _surface_y(pos: Vector3) -> float:
	var from := pos + Vector3.UP * FREE_PROBE_UP
	var hit := _ray_past_wagons(from, from + Vector3.DOWN * FREE_PROBE_DOWN, Global.active_layers([&"ground", ROAD_LAYER, &"tracks"]))
	if hit.is_empty():
		return NAN
	# Колёса стоят на столе точно на его высоте; смещение высоты головки над основанием нужно только у дороги и рельсов
	var col := hit.get("collider") as CollisionObject3D
	var on_ground := col != null and (col.collision_layer & Global.active_layers([&"ground"])) != 0
	return float(hit.position.y) + (0.0 if on_ground else _ride)


## D1: «ловит» провод следующего куска, если после разрыва (до GUIDE_GAP) под машиной дорога, ось полосы рядом (воронка CATCH_LATERAL)
## и направление совпадает с полосой. Скорость сохраняется
func _try_catch(fwd: Vector3) -> bool:
	var from := entity.global_position + Vector3.UP * 1.0
	var hit := _ray_past_wagons(from, from + Vector3.DOWN * (_head_h + 2.0), Global.active_layers([ROAD_LAYER]))
	if hit.is_empty():
		return false
	var node: Node = hit.collider
	while node != null and not node is Entity:
		node = node.get_parent()
	var road := node as Entity
	var pc := road.get_comp(C_Path) as C_Path if road != null else null
	if pc == null or pc.path_node == null or pc.curve == null or road.has_comp(C_Ghost) or road.has_comp(C_Drag):
		return false
	var local := pc.path_node.to_local(entity.global_position)
	var route := pc.route_at(local)
	var crv := pc.curve_of(route)
	var dist := crv.get_closest_offset(local)
	var on := crv.sample_baked(dist)
	if Vector2(local.x - on.x, local.z - on.z).length() > CATCH_LATERAL:
		return false
	var tan := (pc.path_node.global_basis * -crv.sample_baked_with_rotation(dist).basis.z).normalized()
	var cosa := tan.dot(fwd)
	if absf(cosa) < CATCH_MIN_COS:
		return false
	var ld := pc.lane_dir(route)
	if ld != 0 and ld != (1 if cosa >= 0.0 else -1):
		return false   # полоса в другую сторону
	var v := speed
	if not snap_to(road, route, dist, fwd):
		return false
	speed = v
	return true


## Активный маршрут куска сменился (CS4b): остаёмся на ближайшей точке новой кривой и идём в ту же сторону
func _resync_curve() -> void:
	var heading := -entity.global_basis.z
	_crv = _pc.curve
	_node = _pc.path_node
	if _crv == null or _node == null:
		_lose_road()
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


## Центр кузова над точкой сплайна (точка плюс высота головки), смотрит вдоль хода. Один замер сплайна и одна запись transform
func _apply_pose_fast() -> void:
	var gt := _node.global_transform * _crv.sample_baked_with_rotation(_dist)
	var heading := (-gt.basis.z * _dir).normalized()
	var basis := entity.global_basis
	if absf(heading.y) < 0.99:
		basis = Basis.looking_at(heading, Vector3.UP)
	entity.global_transform = Transform3D(basis, gt.origin + Vector3(0.0, _head_h, 0.0))


# ==========================================
# Авария (CS3)
# ==========================================

## ⚡ CSM нашёл перекрытие. role: &"culprit" (догнала или врезалась) или &"victim". reason: &"rear_end", &"head_on", &"side"
## F1: запись аварии без остановки (машину сбил поезд и она едет дальше): тот же словарь `crash`, режим не меняется
func mark_crash(reason: StringName, role: StringName, rel_speed: float, group := 0) -> void:
	crash = {"reason": reason, "role": role, "other": null, "speed": rel_speed, "snapshot": snapshot(), "group": group}


## F1: машину сбил поезд: она слетает с провода и скользит по направлению хода вагона (dir) со скоростью удара v, дальше движение без провода (D7)
func knock(dir: Vector3, v: float) -> void:
	var d := Vector3(dir.x, 0.0, dir.z)
	if d.length_squared() < 0.0001:
		return
	d = d.normalized()
	if mode != Mode.FREE:
		if mode == Mode.OFF_ROAD:
			return
		_go_free()
	_slide = d * minf(maxf(v, _slide.dot(d)), SLIDE_MAX)
	_train_t = 1.0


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
	_pushed = 0.0


## D7: мотор снова тянет (посадили на провод, взяли в руки, съехали с провода)
func _reset_train() -> void:
	_slide = Vector3.ZERO
	_train_t = 0.0
	train_hit = false


func _reset_motor() -> void:
	magnet_hold_t = 0.0
	motor_cut = &""
	_prot_t = 0.0
	_stalled = false


# ==========================================
# Сейв и загрузка
# ==========================================

func save_data() -> Dictionary:
	return {
		'comp_path': get_script().resource_path,
		'comp_name': get_script().resource_path.get_file().get_basename(),
		'on_road': mode != Mode.OFF_ROAD and mode != Mode.FREE,   # D1: катящаяся без провода при загрузке стоит на месте вне дороги
		'flags_custom': _flags_custom,
		'flags': ",".join(_flags),
		'charge': _charge,
		'magnet_limit': magnet_limit,
		'lights_on': lights_on,
		'devices_custom': _devices_custom,
		'devices': _devices.map(func(d: CarDeviceConfig) -> Dictionary: return d.to_dict()),
	}


func load_data(data: Dictionary) -> void:
	_saved_on_road = bool(data.get("on_road", false))
	if bool(data.get("flags_custom", false)):
		set_custom_flags(C_RoadVehicle.parse_flags(String(data.get("flags", ""))))
	_charge = float(data.get("charge", -1.0))
	magnet_limit = float(data.get("magnet_limit", 0.0))
	lights_on = bool(data.get("lights_on", false))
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
