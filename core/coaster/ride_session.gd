class_name RideSession extends Node

###########################
## Сессия заезда режима Coaster (ATTN_27 §27.8, шаг C9)
###########################
## Узел-контроллер режима (не автолоад): его добавляет ModeController (XX claude-coaster C9) и он живёт рядом с ним.
## Два состояния режима:
##  «Строить»: инструменты Build, вагоны стоят на местах, пинать их можно как всегда (часы не идут);
##  «Заезд»: стройка заблокирована (Coaster.ride_active: переключение на инструменты стройки, драг и Del закрыты в ToolController и
##           SelectTool), вагоны ждут пинка. Первый пинок любого вагона запускает часы (RideRun), дальше пинать можно в любой точке.
## При входе в «Заезд» стартовые места вагонов запоминаются (позиция, сцепки). «↺ Заново» и возврат в «Строить» ставят вагоны на
## эти места тем же путём, что загрузка сейва (C_Chassis.restore_snap_after_load, C_Coupler.restore_links_after_load).
## Конец заезда: сход, остановка или столкновение любого вагона (state_changed вагона) это провал с причиной; финиш и круги по меткам
## придут частью C9.2 (RideRun.lap, RideRun.finish). Лучшее время сессии живёт в памяти (Q7: файл рекордов это версия 2).
## Сохранения макета ничего о заезде не знают: состояние только в этом узле.

signal ride_changed(on: bool)

var ride := false
var run := RideRun.new()
## Лучшее время завершённых заездов за сессию игры, с (0: ещё нет)
var best_time := 0.0

var _cars: Array[C_RideCar] = []
## Стартовые места: {entity, xf, coupled}
var _starts: Array[Dictionary] = []
var _hud: RideHud
var _resetting := false


func _ready() -> void:
	add_to_group(&"ride_session")
	_hud = RideHud.new()
	_hud.name = "RideHud"
	add_child(_hud)
	_hud.toggle_requested.connect(func() -> void: set_ride(not ride))
	_hud.restart_requested.connect(restart)
	var mc := get_parent()
	if mc != null and mc.has_signal(&"current_mode_changed"):
		mc.current_mode_changed.connect(_on_mode_changed)
	_on_mode_changed(Global.current_mode)


func _exit_tree() -> void:
	Coaster.ride_active = false


func _on_mode_changed(mode: StringName) -> void:
	_hud.set_shown(mode == Coaster.MODE)
	if mode != Coaster.MODE and ride:
		set_ride(false)


## Переключить «Строить» ↔ «Заезд»
func set_ride(on: bool) -> void:
	if on == ride or _resetting:
		return
	if on:
		_begin()
	else:
		_end()


## «Заново»: вагоны на стартовые места, новый заезд (лучшее время остаётся)
func restart() -> void:
	if not ride or _resetting:
		return
	await _restore_starts()
	run.reset()


func _begin() -> void:
	_collect_cars()
	if _cars.is_empty():
		LYM.notice.emit("Заезд: поставьте вагон на трак")
		return
	var off := 0
	for c in _cars:
		if c.is_off_rails():
			off += 1
	if off > 0:
		LYM.notice.emit("Заезд: вагонов не на траке: %d. Посадите их на трак и начните снова" % off)
		return
	_take_starts()
	# Инструмент стройки, оставшийся активным, сменяем на выбор до того, как стройка закроется
	var tc := get_tree().get_first_node_in_group(&"tool_controller") as ToolController
	if tc != null and tc.active_tool != tc.select_tool:
		tc.switch_tool(tc.select_tool)
	ride = true
	Coaster.ride_active = true
	for c in _cars:
		c.kicked.connect(_on_kicked)
		c.state_changed.connect(_on_car_state)
	run.reset()
	ride_changed.emit(true)


func _end() -> void:
	ride = false
	Coaster.ride_active = false
	for c in _cars:
		if is_instance_valid(c):
			if c.kicked.is_connected(_on_kicked):
				c.kicked.disconnect(_on_kicked)
			if c.state_changed.is_connected(_on_car_state):
				c.state_changed.disconnect(_on_car_state)
	ride_changed.emit(false)
	await _restore_starts()
	run.reset()


func _collect_cars() -> void:
	_cars.clear()
	for node in get_tree().get_nodes_in_group(Coaster.GROUP_CARS):
		var c := node as C_RideCar
		if c != null and c.is_inside_tree() and c.entity != null and not c.entity.has_comp(C_Ghost):
			_cars.append(c)


func _take_starts() -> void:
	_starts.clear()
	for c in _cars:
		var cp := c.entity.get_comp(C_Coupler) as C_Coupler
		_starts.append({
			"entity": c.entity,
			"xf": c.entity.global_transform,
			"coupled": [cp != null and cp.is_coupled(C_Coupler.FRONT), cp != null and cp.is_coupled(C_Coupler.REAR)],
		})


func _on_kicked(_car: C_RideCar) -> void:
	if ride and not _resetting:
		run.kick()


func _on_car_state(car: C_RideCar) -> void:
	if not ride or _resetting or run.phase != RideRun.Phase.RUNNING:
		return
	if car.state == C_RideCar.STATE_DERAILED or car.state == C_RideCar.STATE_STALLED:
		run.fail(car.derail_info)


func _physics_process(delta: float) -> void:
	if not ride or _resetting or run.phase != RideRun.Phase.RUNNING:
		return
	var prof := Coaster.profile()
	var speed := 0.0
	var n := 0.0
	var l := 0.0
	var air := false
	for c in _cars:
		if not is_instance_valid(c):
			continue
		speed = maxf(speed, c.speed_abs())
		n = maxf(n, c.load_n)
		l = maxf(l, c.load_l)
		air = air or c.load_n < prof.air_load
	run.tick(delta, speed, n, l, air)


func _process(_delta: float) -> void:
	if _hud.visible:
		_hud.refresh(ride, run, best_time)


## Заезд закончен успехом (вызывают метки старта и финиша, шаг C9.2): обновляет лучшее время
func complete_run() -> void:
	if run.phase != RideRun.Phase.RUNNING:
		return
	run.finish()
	_record_best()


func _record_best() -> void:
	if run.phase != RideRun.Phase.FINISHED:
		return
	run.is_best = RideRun.improves(best_time, run.time)
	if run.is_best:
		best_time = run.time


## Вагоны на стартовые места тем же путём, что загрузка сейва
func _restore_starts() -> void:
	_resetting = true
	var snaps: Array[Dictionary] = []
	for s in _starts:
		if is_instance_valid(s.entity):
			snaps.append(s)
	for s in snaps:
		var e := s.entity as Entity
		var ch := e.get_comp(C_Chassis) as C_Chassis
		var kin := e.get_comp(C_Kinematics) as C_Kinematics
		var cp := e.get_comp(C_Coupler) as C_Coupler
		if ch == null:
			continue
		ch.on_drag_started({})   # сходит с рельс, сбрасывает скорость и силы
		if cp != null:
			cp.on_drag_started({})   # связи рвём, потом восстановим
		if kin != null:
			kin.on_is_dragging({"on": true, "freeze": true})
		e.global_transform = s.xf
		ch.load_data({"is_on_rails": true})   # restore_snap_after_load садится только «бывших на рельсах»
	await get_tree().physics_frame
	var pending := snaps.duplicate()
	for _try in 20:
		var left: Array[Dictionary] = []
		for s in pending:
			var ch := (s.entity as Entity).get_comp(C_Chassis) as C_Chassis
			if ch != null and not ch.restore_snap_after_load():
				left.append(s)
		pending = left
		if pending.is_empty():
			break
		await get_tree().physics_frame
	for s in snaps:
		var kin := (s.entity as Entity).get_comp(C_Kinematics) as C_Kinematics
		if kin != null:
			kin.on_is_dragging({"on": false, "freeze": false})
	# Сцепки: после того, как все вагоны стоят на местах
	for s in snaps:
		var cp := (s.entity as Entity).get_comp(C_Coupler) as C_Coupler
		if cp != null:
			cp.load_data({"coupled": s.coupled})
	for _try in 5:
		var unrestored := false
		for s in snaps:
			var cp := (s.entity as Entity).get_comp(C_Coupler) as C_Coupler
			if cp != null:
				cp.restore_links_after_load()
				unrestored = unrestored or cp.has_unrestored_links()
		if not unrestored:
			break
		await get_tree().physics_frame
	for s in snaps:
		var rc := (s.entity as Entity).get_comp(C_RideCar) as C_RideCar
		if rc != null:
			rc.reset_state()
	_resetting = false
