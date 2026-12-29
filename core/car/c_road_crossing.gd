class_name C_RoadCrossing extends Component

###########################
## Логика переезда (ATTN_28): состояния, встроенные стопы, ручное управление
###########################
## OPEN -> WARNING (свет и стопы) -> LOWERING -> CLOSED -> RAISING -> OPEN. Стопы держат во всех состояниях, кроме OPEN.
## Без питания переезд открыт: шлагбаум поднят, стопы не держат (как в модели).
## Поезд в «Простом» переезд видит сам (тележки в зоне вдоль рельсов, локальная ось X). Где датчики обязательны, автоматика
## ждёт провод от датчика (следующий этап), пока работает только ручное управление.

enum State { OPEN, WARNING, LOWERING, CLOSED, RAISING }
enum Mode { AUTO, CLOSE, OPEN }

const STATE_TEXT := ["открыт", "предупреждение", "шлагбаум опускается", "закрыт", "шлагбаум поднимается"]
## Запас поперёк рельсов вокруг крайних осей, ю
const ZONE_HALF_WIDTH := 2.5

var state := State.OPEN
var mode := Mode.AUTO
## Положение шлагбаума: 0 поднят, 1 опущен
var progress := 0.0

var _t := 0.0
var _clear_t := 0.0
var _stops: Array[RoadDevice] = []
var _refused := ""


func _cfg() -> RoadCrossingConfig:
	var idc := entity.get_comp(C_Identity) as C_Identity
	return idc.object_config as RoadCrossingConfig if idc != null else null


func on_entity_ready() -> void:
	_build_stops()


## Два стопа, по одному на направление подъезда. Принадлежат переезду: не сохраняются и в списке навесов не видны
func _build_stops() -> void:
	var cfg := _cfg()
	var host := entity.get_comp(C_RoadDevices) as C_RoadDevices
	var path := entity.get_comp(C_Path) as C_RoadCrossingPath
	if cfg == null or host == null or path == null or path.curve == null or not _stops.is_empty():
		return
	var axes := path.track_axes()
	# Пандусы удлиняют кривую относительно горизонтали, поровну с двух сторон
	var extra := (path.curve.get_baked_length() - cfg.length()) * 0.5
	for spec: Array in [[axes[0] - cfg.stop_offset + extra, 1], [axes[axes.size() - 1] + cfg.stop_offset + extra, -1]]:
		var dev := RoadDevice.make(RoadDevice.KIND_STOP)
		dev.host = host
		dev.s = spec[0]
		dev.heading = spec[1]
		dev.enabled = false
		_stops.append(dev)
		host.builtin.append(dev)


func stops() -> Array[RoadDevice]:
	return _stops


func powered() -> bool:
	var host := entity.get_comp(C_RoadDevices) as C_RoadDevices
	return host != null and host.bus_powered()


func _inactive() -> bool:
	return entity.has_comp(C_Ghost) or entity.has_comp(C_Drag)


## Игра предупреждает ошибки игрока («Простой», «Стандарт»): поезд сильнее режима «Открыт»
func _assisted() -> bool:
	return CSM.rules.distance_assist


func sensor_needed() -> bool:
	return CSM.rules.sensors_required


## Есть ли поезд. С обязательными датчиками пока всегда false: провода от датчика ещё нет
func train_present() -> bool:
	if sensor_needed():
		return false
	var cfg := _cfg()
	if cfg == null:
		return false
	var half_z := (maxi(cfg.track_count, 1) - 1) * cfg.track_spacing * 0.5 + ZONE_HALF_WIDTH
	var inv := entity.global_transform.affine_inverse()
	for node in get_tree().get_nodes_in_group(C_Bogie.GROUP):
		var train := node as Node3D
		if train == null or train.is_queued_for_deletion():
			continue
		var p := inv * train.global_position
		if absf(p.x) <= cfg.auto_distance and absf(p.z) <= half_z and absf(p.y) <= 5.0:
			return true
	return false


## Режим из инфопанели. false: отказ («Открыть» при занятом переезде там, где игра предупреждает ошибки)
func set_mode(m: int) -> bool:
	_refused = ""
	if m == Mode.OPEN and _assisted() and train_present():
		_refused = "открыть нельзя: на переезде поезд"
		return false
	mode = m as Mode
	return true


func wants_closed() -> bool:
	match mode:
		Mode.CLOSE:
			return true
		Mode.OPEN:
			return _assisted() and train_present()
	return train_present()


func _physics_process(delta: float) -> void:
	if entity == null or _stops.is_empty():
		return
	step(delta)


func step(delta: float) -> void:
	var cfg := _cfg()
	if cfg == null:
		return
	if _inactive() or not powered():
		_enter(State.OPEN)
		progress = 0.0
	else:
		_advance(cfg, delta, wants_closed())
	for dev in _stops:
		dev.enabled = state != State.OPEN


func _advance(cfg: RoadCrossingConfig, delta: float, want: bool) -> void:
	_t += delta
	_clear_t = 0.0 if want else _clear_t + delta
	var release := _clear_t >= cfg.release_delay or mode != Mode.AUTO
	match state:
		State.OPEN:
			if want:
				_enter(State.WARNING)
		State.WARNING:
			if not want and release:
				_enter(State.OPEN)
			elif want and _t >= cfg.warn_time:
				_enter(State.LOWERING)
		State.LOWERING:
			if not want and release:
				_enter(State.RAISING)
			else:
				progress = minf(progress + delta / maxf(cfg.lower_time, 0.01), 1.0)
				if progress >= 1.0:
					_enter(State.CLOSED)
		State.CLOSED:
			if not want and release:
				_enter(State.RAISING)
		State.RAISING:
			if want:
				_enter(State.LOWERING)
			else:
				progress = maxf(progress - delta / maxf(cfg.raise_time, 0.01), 0.0)
				if progress <= 0.0:
					_enter(State.OPEN)


func _enter(s: State) -> void:
	if s != state:
		state = s
		_t = 0.0


# ==========================================
# Инфопанель и сейв
# ==========================================

func state_text() -> String:
	if not powered():
		return "нет питания шины, переезд открыт"
	if not _refused.is_empty():
		return "%s; %s" % [STATE_TEXT[state], _refused]
	if mode == Mode.AUTO and sensor_needed():
		return "%s; нет датчика, работает только ручное управление" % STATE_TEXT[state]
	return STATE_TEXT[state]


func get_info_sections() -> Array[InfoSection]:
	return [InfoSection.make("Переезд", [
		InfoSection.list("Режим", [Mode.AUTO, Mode.CLOSE, Mode.OPEN], ["Авто", "Закрыт", "Открыт"],
				Callable(self, "_get_mode"), Callable(self, "_set_mode_row")),
		InfoSection.label("Состояние", Callable(self, "state_text")),
	], &"settings")]


func _get_mode() -> Variant:
	return mode


func _set_mode_row(v: Variant) -> void:
	set_mode(int(v))


func save_data() -> Dictionary:
	return {
		"comp_path": get_script().resource_path,
		"comp_name": get_script().resource_path.get_file().get_basename(),
		"mode": mode,
	}


func load_data(d: Dictionary) -> void:
	mode = clampi(int(d.get("mode", Mode.AUTO)), Mode.AUTO, Mode.OPEN) as Mode
