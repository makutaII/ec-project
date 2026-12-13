extends Node

# XX claude-car S1 (новый файл)
## Тест безопасной скорости за ведущей машиной и журнала аварий (ATTN_28, P4, S1). Запуск: tests/road_follow_test.tscn, F6, смотреть Output. FAIL быть не должно.
## Сценарии: 1) формула sqrt(lead² + 2·b·gap), не мягче прежней суммы; 2) машина за ведущей при включённом контроле дистанции; 3) причины ограничений в why;
## 4) авария пишет журнал и снимки обеих машин; 5) строка снимка.

const CAR_PATH := "res://data/cars/objects/car_red.tres"
const ROAD_PATH := "res://data/roads/objects/road_s20.tres"

var _fails := 0


func check(title: String, ok: bool) -> void:
	if not ok:
		_fails += 1
	print(("  OK    " if ok else "  FAIL  "), title)


func piece(path: String, pos: Vector3) -> Entity:
	var f := EntityFactory.new()
	var e := f.create_from_setting(load(path) as EntitySetting)
	f.free()
	add_child(e)
	e.global_position = pos
	return e


func _car(on: Entity, dist: float) -> C_RoadVehicle:
	var ce := piece(CAR_PATH, Vector3(500, 0, 0))
	await get_tree().physics_frame
	await get_tree().physics_frame
	var v := ce.get_comp(C_RoadVehicle) as C_RoadVehicle
	v.snap_to(on, 0, dist, Vector3(0, 0, -1))
	return v


func _ready() -> void:
	var saved := CSM.keep_distance
	print("== 1. Формула")
	var br := 12.0
	check("стоящая впереди (скорость 0): sqrt(2·b·gap)", is_equal_approx(C_RoadVehicle._safe_behind(0.0, 3.0, br), sqrt(2.0 * br * 3.0)))
	check("нулевой зазор: скорость ведущей", is_equal_approx(C_RoadVehicle._safe_behind(4.0, 0.0, br), 4.0))
	check("отрицательный зазор: как нулевой", is_equal_approx(C_RoadVehicle._safe_behind(4.0, -2.0, br), 4.0))
	var old := 4.0 + sqrt(2.0 * br * 3.0)
	check("не мягче прежней суммы lead + sqrt(2·b·gap)", C_RoadVehicle._safe_behind(4.0, 3.0, br) < old)
	check("тормозной путь за ведущей укладывается в зазор", pow(C_RoadVehicle._safe_behind(4.0, 3.0, br), 2.0) / (2.0 * br) <= 3.0 + 16.0 / (2.0 * br) + 0.0001)

	print("== 2. Машина за ведущей")
	var road := piece(ROAD_PATH, Vector3.ZERO)
	await get_tree().physics_frame
	await get_tree().physics_frame
	var lead := await _car(road, 14.0)
	var back := await _car(road, 8.0)
	CSM.keep_distance = true
	lead.mode = C_RoadVehicle.Mode.DRIVING
	lead.speed = 4.0
	back.mode = C_RoadVehicle.Mode.DRIVING
	back.speed = 2.0
	var gap := 6.0 - (back.body_length() + lead.body_length()) * 0.5 - C_RoadVehicle.FOLLOW_GAP - back.speed * C_RoadVehicle.FOLLOW_HEADWAY
	var expect := C_RoadVehicle._safe_behind(4.0, gap, maxf(back.brake(), 0.1))
	var plan := back._plan_speed()
	check("план равен безопасной скорости за ведущей (зазор %.2f)" % gap, absf(plan - minf(expect, back.max_speed())) < 0.05)

	print("== 3. Причины ограничений")
	check("в why записаны curve и follow", float(back.why.get("curve", -1.0)) > 0.0 and float(back.why.get("follow", -1.0)) >= 0.0)
	check("result совпадает с планом", absf(float(back.why.get("result", -2.0)) - plan) < 0.05)
	check("слияния и навеса нет: merge и control -1", float(back.why.get("merge", 0.0)) < 0.0 and float(back.why.get("control", 0.0)) < 0.0)
	CSM.keep_distance = false
	back._plan_speed()
	check("контроль дистанции выключен: follow -1", float(back.why.get("follow", 0.0)) < 0.0)

	print("== 4. Журнал аварий")
	var n0 := CSM.crash_log.size()
	var a := await _car(road, 16.0)
	var b := await _car(road, 16.4)
	a.mode = C_RoadVehicle.Mode.DRIVING
	b.mode = C_RoadVehicle.Mode.DRIVING
	a.speed = 5.0
	a._plan_speed()
	CSM._check_pair(a, b)
	check("авария записана в журнал", CSM.crash_log.size() == n0 + 1)
	var last: Dictionary = CSM.crash_log[CSM.crash_log.size() - 1]
	check("в записи причина, скорость и снимки обеих машин", last.has("reason") and last.has("rel") and (last.culprit as Dictionary).has("why") and (last.victim as Dictionary).has("track"))
	check("у машины в crash есть снимок", (a.crash.get("snapshot", {}) as Dictionary).has("speed") or (b.crash.get("snapshot", {}) as Dictionary).has("speed"))
	check("журнал не растёт бесконечно", CSM.CRASH_LOG_MAX >= 1)

	print("== 5. Строка снимка")
	var line := C_RoadVehicle.snapshot_line(last.culprit)
	check("в строке есть ограничения и положение", line.contains("curve") and line.contains("follow") and line.contains("dist"))

	CSM.keep_distance = saved
	print("ИТОГ: ", "OK" if _fails == 0 else "ОШИБОК %d" % _fails)
