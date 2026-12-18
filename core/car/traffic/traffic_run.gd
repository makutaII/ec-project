class_name TrafficRun extends RefCounted

# XX claude-car C5 (новый файл)
#####################
## Прогон мира и метрики (ATTN_28 §28.7, CS6, шаг C5)
#####################
## Один прогон сценария: `CSM.run_for(seconds, speed, run)` шагает мир и на каждом тике CSM снимает метрики. Время считается по тикам CSM (игровое), а не по кадрам, поэтому результат
## не зависит от ускорения. Метрики: число аварий (новые группы) и присоединившихся к ним машин, пройденный путь каждой машины, суммарное время стоящих (едут режимом, скорость нуль),
## время достижения цели машиной (`watch`), реальное время прогона. Критерий сценариев цифрового режима: аварий нет (`crashes == 0`).

## Игровое время прогона, с
var time := 0.0
## Тиков CSM за прогон
var ticks := 0
## Новые аварии (группы) за прогон
var crashes := 0
## Машины, присоединившиеся к уже идущим авариям (цепочки)
var joined := 0
## Суммарное время, которое машины стояли в режиме «едет» со скоростью нуль, машино-секунд
var idle_s := 0.0
## Реальное время прогона, мс
var wall_ms := 0.0

var _crash_ids: Array[int] = []
var _distance := {}   # id машины -> пройденный путь, ю
var _last := {}       # id машины -> последнее положение
var _goals := {}      # id машины -> Callable(v) -> bool
var _reached := {}    # id машины -> игровое время достижения цели, с
var _names := {}      # id машины -> имя для отчёта
var _wall_t0 := 0
var _on := false


## Следить за целью машины: `goal.call(vehicle)` вернёт true, когда она доехала
func watch(v: C_RoadVehicle, goal: Callable) -> void:
	var id := v.get_instance_id()
	_goals[id] = goal
	_names[id] = v.type_name()


func begin() -> void:
	if _on:
		return
	_on = true
	_wall_t0 = Time.get_ticks_usec()
	CSM.ticked.connect(_on_tick)
	CSM.crashed.connect(_on_crashed)
	CSM.crash_joined.connect(_on_joined)


func end() -> void:
	if not _on:
		return
	_on = false
	wall_ms = (Time.get_ticks_usec() - _wall_t0) / 1000.0
	CSM.ticked.disconnect(_on_tick)
	CSM.crashed.disconnect(_on_crashed)
	CSM.crash_joined.disconnect(_on_joined)


func _on_crashed(_c: C_RoadVehicle, _v: C_RoadVehicle, _r: StringName) -> void:
	crashes += 1


func _on_joined(_v: C_RoadVehicle, _d: C_RoadVehicle, _g: int) -> void:
	joined += 1


func _on_tick(dt: float) -> void:
	time += dt
	ticks += 1
	for v in CSM.get_vehicles():
		if v.entity == null or not v.entity.is_inside_tree():
			continue
		var id := v.get_instance_id()
		var p := v.entity.global_position
		if _last.has(id) and v.mode != C_RoadVehicle.Mode.OFF_ROAD:
			_distance[id] = float(_distance.get(id, 0.0)) + p.distance_to(_last[id])
		_last[id] = p
		if v.mode == C_RoadVehicle.Mode.DRIVING and v.speed < 0.05:
			idle_s += dt
		if _goals.has(id) and not _reached.has(id) and (_goals[id] as Callable).call(v):
			_reached[id] = time


## Все наблюдаемые машины доехали
func all_reached() -> bool:
	return _goals.size() > 0 and _reached.size() == _goals.size()


## Игровое время достижения цели машиной, -1 если не доехала
func reached_at(v: C_RoadVehicle) -> float:
	return float(_reached.get(v.get_instance_id(), -1.0))


## Пройденный машиной путь, ю
func distance_of(v: C_RoadVehicle) -> float:
	return float(_distance.get(v.get_instance_id(), 0.0))


## Сводка для вывода и сравнения
func result() -> Dictionary:
	var total := 0.0
	for id in _distance:
		total += float(_distance[id])
	return {
		"time": time, "ticks": ticks, "crashes": crashes, "joined": joined, "idle_s": idle_s, "distance": total,
		"avg_speed": total / maxf(time * maxf(float(_distance.size()), 1.0), 0.001), "reached": _reached.size(), "watched": _goals.size(), "wall_ms": wall_ms,
	}


func summary() -> String:
	var r := result()
	return "время %.1f с, аварий %d (+%d в цепочках), стояли %.1f маш.-с, средняя скорость %.2f ю/с, достигли цели %d из %d, прогон %.0f мс" % [r.time, r.crashes, r.joined, r.idle_s, r.avg_speed, r.reached, r.watched, r.wall_ms]
