@tool
class_name RideRun extends RefCounted

###########################
## Один заезд: часы и показатели (ATTN_27 §27.8, шаг C9)
###########################
## Чистая логика без нод, годится для теста в редакторе (tests/ride_run_test.gd). Сюда пишет RideSession:
## пинок запускает часы, дальше кадр за кадром копятся показатели, заезд кончается финишем или провалом.
## Фазы: IDLE (ждёт первого пинка), RUNNING (часы идут), FINISHED (прошёл финиш), FAILED (сход, остановка, столкновение).
## Показатели версии 1 (§27.8): время, максимум скорости, максимум перегрузки (нормальная нагрузка вагона в долях g), время в воздухе,
## число пинков. Оценка сложности трассы и рекорды в файле отложены (версия 2).

enum Phase { IDLE, RUNNING, FINISHED, FAILED }

var phase: Phase = Phase.IDLE
## Время с первого пинка, с
var time := 0.0
var kicks := 0
## Максимум скорости, ю/с
var max_speed := 0.0
## Максимум нормальной нагрузки (прижатие в горку, долей g) и боковой по модулю
var max_n := 0.0
var max_l := 0.0
## Сколько секунд хоть один вагон был в воздухе (нормальная нагрузка ниже RideProfile.air_load)
var air_time := 0.0
## Круги: пройдено и сколько нужно для финиша (метка «Старт и финиш», шаг C9.2)
var laps := 0
var laps_target := 1
## Время каждого пройденного круга, с (круг считается с первого пинка или с предыдущей метки)
var lap_times: Array[float] = []
var _lap_start := 0.0
## Обстоятельства провала (как derail_info вагона: reason, speed, load_n, load_l, track, offset, length)
var fail_info: Dictionary = {}
## Результат лучше прежнего лучшего времени сессии (ставит сессия)
var is_best := false


func reset() -> void:
	phase = Phase.IDLE
	time = 0.0
	kicks = 0
	max_speed = 0.0
	max_n = 0.0
	max_l = 0.0
	air_time = 0.0
	laps = 0
	lap_times.clear()
	_lap_start = 0.0
	fail_info = {}
	is_best = false


func is_over() -> bool:
	return phase == Phase.FINISHED or phase == Phase.FAILED


## Пинок: первый запускает часы, дальше только растёт счётчик. После конца заезда пинки не считаются
func kick() -> void:
	if phase == Phase.IDLE:
		phase = Phase.RUNNING
	if phase == Phase.RUNNING:
		kicks += 1


## Кадр заезда: dt секунд, скорость (ю/с), нормальная и боковая нагрузка (в долях g), in_air: хоть один вагон сейчас в воздухе
func tick(dt: float, speed: float, n: float, l: float, in_air: bool) -> void:
	if phase != Phase.RUNNING:
		return
	time += dt
	max_speed = maxf(max_speed, speed)
	max_n = maxf(max_n, n)
	max_l = maxf(max_l, absf(l))
	if in_air:
		air_time += dt


## Метка круга пройдена. true, если это был последний круг и заезд закончен финишем
func lap() -> bool:
	if phase != Phase.RUNNING:
		return false
	laps += 1
	lap_times.append(time - _lap_start)
	_lap_start = time
	if laps >= laps_target:
		phase = Phase.FINISHED
		return true
	return false


func finish() -> void:
	if phase == Phase.RUNNING:
		phase = Phase.FINISHED


func fail(info: Dictionary) -> void:
	if phase == Phase.RUNNING:
		phase = Phase.FAILED
		fail_info = info


## Новое время лучше лучшего (best <= 0: лучшего ещё нет)
static func improves(best: float, t: float) -> bool:
	return t > 0.0 and (best <= 0.0 or t < best)


## Время для экрана: «м:сс.сс»
static func format_time(t: float) -> String:
	var tt := maxf(t, 0.0)
	var m := int(tt / 60.0)
	return "%d:%05.2f" % [m, tt - 60.0 * float(m)]


## Строка состояния заезда для HUD
func status_text() -> String:
	match phase:
		Phase.IDLE:
			return "Заезд: пните вагон, часы пойдут с пинка"
		Phase.RUNNING:
			if laps_target > 1:
				return "Идёт заезд  %s  (круг %d из %d)" % [format_time(time), laps + 1, laps_target]
			return "Идёт заезд  %s" % format_time(time)
		Phase.FINISHED:
			return "Финиш  %s%s" % [format_time(time), "  · лучшее время!" if is_best else ""]
	var why := RideReport.reason_text(str(fail_info.get("reason", "?"))).split("\n")[0]
	return "Заезд прерван (%s): %s" % [format_time(time), why]


## Строка показателей заезда для HUD
func metrics_text() -> String:
	return "v макс %.1f · прижатие макс %.1f g · воздух %.1f с · пинков %d" % [max_speed, max_n, air_time, kicks]
