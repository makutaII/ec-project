class_name C_RoadCrossing extends Component

###########################
## Логика переезда (ATTN_28): состояния, встроенные стопы, ручное управление
###########################
## OPEN -> WARNING (свет и стопы) -> LOWERING -> CLOSED -> RAISING -> OPEN. Стопы держат во всех состояниях, кроме OPEN.
## Без питания переезд открыт: шлагбаум поднят, стопы не держат (как в модели).
## Пути под собой переезд находит сам (только читает геометрию): по ним накладка, боковины, стоп-линии и поиск поезда.
## Поезд в «Простом» переезд видит сам. Где датчики обязательны, автоматика
## ждёт провод от датчика (следующий этап), пока работает только ручное управление.

enum State { OPEN, WARNING, LOWERING, CLOSED, RAISING }
enum Mode { AUTO, CLOSE, OPEN }

const STATE_TEXT := ["открыт", "предупреждение", "шлагбаум опускается", "закрыт", "шлагбаум поднимается"]
## Как часто смотреть, не изменились ли траки под переездом, с
const SCAN_PERIOD := 0.5
const SCAN_STEP := 0.25
const RAIL_X := 0.875
## Дальше этого от переезда траки не проверяются, ю
const SCAN_RADIUS := 100.0
## Запас поперёк пути при поиске поезда по прямой, ю
const ZONE_HALF_WIDTH := 2.5

var state := State.OPEN
var mode := Mode.AUTO
## Положение шлагбаума: 0 поднят, 1 опущен
var progress := 0.0

var _t := 0.0
var _clear_t := 0.0
var _stops: Array[RoadDevice] = []
var _refused := ""
## Накладка между рельсами: авто или нет
var overlay := true
## Обочины со скруглёнными углами
var shoulders := false
## Обочины не прерываются на путях
var solid_shoulders := false
## Оборудование: RoadCrossingGear.Barrier, светофоры, андреевские кресты
var barrier: int = RoadCrossingGear.Barrier.HALF
var lights := true
var signs := false

var _gear: RoadCrossingGear
var _blink := 0.0
var _lo := 0.0               # крайние пересечения путей с полотном, расстояния от начала куска
var _hi := 0.0
## Рельсы выходят с плоского настила на пандусы (большой угол или крутая дуга)
var off_deck := false

var _runs: Array = []        # участки путей под переездом (система кривой)
var _tracks: Array[Entity] = []
var _sig := 0
var _scan_t := SCAN_PERIOD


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
	for heading: int in [1, -1]:
		var dev := RoadDevice.make(RoadDevice.KIND_STOP)
		dev.host = host
		dev.heading = heading
		dev.enabled = false
		_stops.append(dev)
		host.builtin.append(dev)
	_place_stops(path, cfg)


# ==========================================
# Пути под переездом
# ==========================================

func found_tracks() -> Array[Entity]:
	return _tracks


func _near_tracks() -> Array[Entity]:
	var res: Array[Entity] = []
	for e in TGM.get_tracks():
		if C_Path.network_family(C_Path.network_of(e)) != &"rail":
			continue
		if e.global_position.distance_to(entity.global_position) <= SCAN_RADIUS:
			res.append(e)
	return res


## Перечитать пути, если рядом что-то поставили, убрали или подвинули (или сдвинули сам переезд)
func refresh_tracks() -> void:
	var path := entity.get_comp(C_Path) as C_RoadCrossingPath
	var cfg := _cfg()
	if path == null or path.path_node == null or cfg == null:
		return
	var near: Array[Entity] = []
	if not _inactive():
		near = _near_tracks()
	var parts: Array = [entity.global_transform, overlay, shoulders, solid_shoulders, _inactive(), barrier, lights, signs, CSM.left_hand]
	for e in near:
		parts.append(e.get_instance_id())
		parts.append(e.global_transform)
	var sig := hash(parts)
	if sig == _sig:
		return
	_sig = sig
	_scan(path, cfg, near)
	path.rebuild_extras(_runs, overlay, shoulders, solid_shoulders)
	_place_stops(path, cfg)
	_build_gear(path, cfg)


func gear() -> RoadCrossingGear:
	return _gear


func _build_gear(path: C_RoadCrossingPath, cfg: RoadCrossingConfig) -> void:
	if is_instance_valid(_gear):
		_gear.get_parent().remove_child(_gear)
		_gear.queue_free()
	_gear = null
	if _inactive() or (barrier == RoadCrossingGear.Barrier.NONE and not lights and not signs):
		return
	var total := cfg.length()
	var vis := entity.get_comp(C_StyleVisual) as C_StyleVisual
	var surface := vis.style.head_height() if vis != null and vis.style != null else 0.3
	var d: Array[float] = [clampf(_lo - cfg.barrier_offset, 0.5, total - 0.5), clampf(_hi + cfg.barrier_offset, 0.5, total - 0.5)]
	var road_y: Array[float] = [path.height_at(d[0]) + surface, path.height_at(d[1]) + surface]
	_gear = RoadCrossingGear.new()
	_gear.name = "CrossingGear"
	path.path_node.add_child(_gear)
	_gear.build(cfg, d, road_y, path.half_width(), path.lanes.size() > 1, barrier, lights, signs, CSM.left_hand)
	_animate_gear()


func _animate_gear() -> void:
	if is_instance_valid(_gear):
		_gear.animate(progress, state != State.OPEN, _blink)


func _scan(path: C_RoadCrossingPath, cfg: RoadCrossingConfig, near: Array[Entity]) -> void:
	_runs = []
	_tracks = []
	off_deck = false
	var inv := path.path_node.global_transform.affine_inverse()
	var hw := path.half_width()
	var total := cfg.length()
	var reach := hw + C_RoadCrossingPath.TRACK_CLEAR + (cfg.shoulder_width if shoulders else 0.0)
	for e in near:
		var track := e.get_comp(C_Path) as C_Path
		if track.path_node == null:
			continue
		var vis := e.get_comp(C_StyleVisual) as C_StyleVisual
		var rail_x := vis.style.rail_x if vis != null and vis.style != null else RAIL_X
		var xf := inv * track.path_node.global_transform
		var curves: Array = track.routes if not track.routes.is_empty() else [track.curve]
		for curve: Curve3D in curves:
			if curve == null or curve.get_baked_length() <= 0.0:
				continue
			var length := curve.get_baked_length()
			var n := ceili(length / SCAN_STEP)
			var run := PackedVector3Array()
			for i in n + 1:
				var q := xf * curve.sample_baked(length * i / n)
				if absf(q.x) <= reach and -q.z >= 0.0 and -q.z <= total and q.y > -1.0 and q.y < 1.0:
					run.append(q)
				elif not run.is_empty():
					_add_run(e, run, rail_x - RAIL_X)
					run = PackedVector3Array()
			_add_run(e, run, rail_x - RAIL_X)
	for r: Dictionary in _runs:
		var pts: PackedVector3Array = r.pts
		for i in pts.size() - 1:
			var t := pts[i + 1] - pts[i]
			var side := Vector3(-t.z, 0.0, t.x).normalized() * (RAIL_X + float(r.extra))
			for q: Vector3 in [pts[i] + side, pts[i] - side]:
				if absf(q.x) <= hw and (-q.z < cfg.ramp_length or -q.z > total - cfg.ramp_length):
					off_deck = true


## Участок считается путём под переездом, только если заходит под полотно
func _add_run(track: Entity, run: PackedVector3Array, extra: float) -> void:
	if run.size() < 2:
		return
	var path := entity.get_comp(C_Path) as C_RoadCrossingPath
	for q in run:
		if absf(q.x) <= path.half_width():
			_runs.append({"pts": run, "extra": extra})
			if not _tracks.has(track):
				_tracks.append(track)
			return


## Стоп-линии: stop_offset от крайних пересечений путей с полотном; без траков от осей из паспорта
func _place_stops(path: C_RoadCrossingPath, cfg: RoadCrossingConfig) -> void:
	if _stops.size() != 2:
		return
	var lo := INF
	var hi := -INF
	for r: Dictionary in _runs:
		for q: Vector3 in r.pts:
			if absf(q.x) <= path.half_width():
				lo = minf(lo, -q.z)
				hi = maxf(hi, -q.z)
	if lo > hi:
		var axes := path.track_axes()
		lo = axes[0]
		hi = axes[axes.size() - 1]
	_lo = lo
	_hi = hi
	var total := cfg.length()
	var extra := (path.curve.get_baked_length() - total) * 0.5   # пандусы удлиняют кривую поровну с двух сторон
	_stops[0].s = clampf(lo - cfg.stop_offset, 0.2, total - 0.2) + extra
	_stops[1].s = clampf(hi + cfg.stop_offset, 0.2, total - 0.2) + extra


func stops() -> Array[RoadDevice]:
	return _stops


func powered() -> bool:
	var host := entity.get_comp(C_RoadDevices) as C_RoadDevices
	# Шина аксессуаров: где проводка обязательна, нужен и провод к клемме переезда
	return host != null and host.bus_powered() and (CSM.rules.virtual_controller or PGM.bus_powered_for(entity))


func _inactive() -> bool:
	return entity.has_comp(C_Ghost) or entity.has_comp(C_Drag)


## Игра предупреждает ошибки игрока («Простой», «Стандарт»): поезд сильнее режима «Открыт»
func _assisted() -> bool:
	return CSM.rules.distance_assist


func sensor_needed() -> bool:
	return CSM.rules.sensors_required


## Нужен ли провод от датчика. Если датчики обязательны, а проводки в правилах нет, переезд видит поезд сам
func wire_needed() -> bool:
	return sensor_needed() and PGM.wiring_enabled


func signal_input() -> C_SignalTerminal:
	return entity.get_comp(C_SignalTerminal) as C_SignalTerminal


## Есть ли поезд: по проводу от датчика занятости (несколько проводов работают как ИЛИ) или, где провод не нужен, по тележкам
func train_present() -> bool:
	if wire_needed():
		var input := signal_input()
		return input != null and input.signal_level()
	var cfg := _cfg()
	if cfg == null or _tracks.is_empty():
		return false
	var roots := {}
	for e in _tracks:
		if PGM._track_roots.has(e):
			roots[PGM._track_roots[e]] = true
	var path := entity.get_comp(C_Path) as C_RoadCrossingPath
	var here := entity.global_position
	for node in get_tree().get_nodes_in_group(C_Bogie.GROUP):
		var train := node as Entity
		if train == null or train.is_queued_for_deletion():
			continue
		var at := train.global_position
		if Vector2(at.x - here.x, at.z - here.z).length() > cfg.auto_distance or absf(at.y - here.y) > 5.0:
			continue
		# Тележка на том же участке рельсов (в том числе за поворотом)
		var bc := train.get_comp(C_Bogie) as C_Bogie
		if bc != null:
			for b in bc.bogies_data:
				if b.current_track != null and (_tracks.has(b.current_track) or (PGM._track_roots.has(b.current_track) and roots.has(PGM._track_roots[b.current_track]))):
					return true
		# Иначе по прямой вдоль пути под переездом
		var local := path.path_node.global_transform.affine_inverse() * at
		for r: Dictionary in _runs:
			var pts: PackedVector3Array = r.pts
			var along := (pts[pts.size() - 1] - pts[0]).normalized()
			var rel := local - pts[pts.size() / 2]
			rel.y = 0.0
			if (rel - along * rel.dot(along)).length() <= ZONE_HALF_WIDTH:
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
	_scan_t += delta
	if _scan_t >= SCAN_PERIOD:
		_scan_t = 0.0
		refresh_tracks()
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
	_blink = fmod(_blink + delta * cfg.blink_hz, 1.0)
	_animate_gear()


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
	var warn := "; рельсы выходят за плоский настил" if off_deck else ""
	if not powered():
		return "нет питания шины, переезд открыт" + warn
	if not _refused.is_empty():
		return "%s; %s" % [STATE_TEXT[state], _refused] + warn
	if mode == Mode.AUTO and wire_needed():
		var input := signal_input()
		if input == null or not input.is_fed():
			return "%s; нет провода от датчика" % STATE_TEXT[state] + warn
	return STATE_TEXT[state] + warn


func get_info_sections() -> Array[InfoSection]:
	return [InfoSection.make("Переезд", [
		InfoSection.list("Режим", [Mode.AUTO, Mode.CLOSE, Mode.OPEN], ["Авто", "Закрыт", "Открыт"],
				Callable(self, "_get_mode"), Callable(self, "_set_mode_row")),
		InfoSection.list("Накладка", [true, false], ["Авто", "Нет"], Callable(self, "_get_overlay"), Callable(self, "set_overlay")),
		InfoSection.list("Обочины", [false, true], ["Нет", "Скруглённые"], Callable(self, "_get_shoulders"), Callable(self, "set_shoulders")),
		InfoSection.list("Обочина на путях", [false, true], ["С разрывом", "Сплошная"], Callable(self, "_get_solid"), Callable(self, "set_solid_shoulders")),
		InfoSection.list("Шлагбаум", [0, 1, 2], ["Нет", "Полушлагбаум", "Полный"], Callable(self, "_get_barrier"), Callable(self, "set_barrier")),
		InfoSection.list("Светофоры", [false, true], ["Нет", "Есть"], Callable(self, "_get_lights"), Callable(self, "set_lights")),
		InfoSection.list("Знаки", [false, true], ["Нет", "Есть"], Callable(self, "_get_signs"), Callable(self, "set_signs")),
		InfoSection.label("Состояние", Callable(self, "state_text")),
	], &"settings")]


func _get_overlay() -> Variant:
	return overlay


func set_overlay(v: Variant) -> void:
	overlay = bool(v)
	refresh_tracks()


func _get_shoulders() -> Variant:
	return shoulders


func set_shoulders(v: Variant) -> void:
	shoulders = bool(v)
	refresh_tracks()


func _get_solid() -> Variant:
	return solid_shoulders


func set_solid_shoulders(v: Variant) -> void:
	solid_shoulders = bool(v)
	refresh_tracks()


func _get_barrier() -> Variant:
	return barrier


func set_barrier(v: Variant) -> void:
	barrier = clampi(int(v), RoadCrossingGear.Barrier.NONE, RoadCrossingGear.Barrier.FULL)
	refresh_tracks()


func _get_lights() -> Variant:
	return lights


func set_lights(v: Variant) -> void:
	lights = bool(v)
	refresh_tracks()


func _get_signs() -> Variant:
	return signs


func set_signs(v: Variant) -> void:
	signs = bool(v)
	refresh_tracks()


func _get_mode() -> Variant:
	return mode


func _set_mode_row(v: Variant) -> void:
	set_mode(int(v))


func save_data() -> Dictionary:
	return {
		"comp_path": get_script().resource_path,
		"comp_name": get_script().resource_path.get_file().get_basename(),
		"mode": mode,
		"overlay": overlay,
		"shoulders": shoulders,
		"solid_shoulders": solid_shoulders,
		"barrier": barrier,
		"lights": lights,
		"signs": signs,
	}


func load_data(d: Dictionary) -> void:
	mode = clampi(int(d.get("mode", Mode.AUTO)), Mode.AUTO, Mode.OPEN) as Mode
	overlay = bool(d.get("overlay", true))
	shoulders = bool(d.get("shoulders", false))
	solid_shoulders = bool(d.get("solid_shoulders", false))
	barrier = clampi(int(d.get("barrier", RoadCrossingGear.Barrier.HALF)), RoadCrossingGear.Barrier.NONE, RoadCrossingGear.Barrier.FULL)
	lights = bool(d.get("lights", true))
	signs = bool(d.get("signs", false))
