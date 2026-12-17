class_name Constraint extends RefCounted

# XX claude-car C2 (новый файл)
#####################
## Ограничение скорости машины (ATTN_28 §28.7, CS6, шаг C2)
#####################
## Одна причина, по которой машине нельзя ехать быстрее: что это за вид, какая допустимая скорость из неё следует сейчас, на каком расстоянии точка ограничения и кто его дал.
## Скорость машины это минимум по всем ограничениям (`ConstraintSet.limit`). Формулы безопасной скорости собраны здесь, правила машины (`C_RoadVehicle.plan_constraints`)
## только создают ограничения. Допустимая скорость во всех видах считается от тормоза машины `br` так, чтобы успеть остановиться: v <= sqrt(v_предел² + 2·br·d).

## Вид ограничения (первые пять из плана ATTN_28, шестой это место для внешних запретов)
enum Kind {
	CEILING,    ## потолок скорости: паспорт и поворот в точке пути (в точке на расстоянии d машина должна успеть снизить скорость до предела)
	STOP,       ## остановка в точке: край дороги, стоп-секция, парковка (предел 0)
	LEADER,     ## ведущий: машина впереди на той же полосе, скорость ведущего, зазор и его тормоз
	ZONE,       ## зона конфликта: слияние (ветка ждёт перед зоной, главная уступает машине ветки)
	OBSTACLE,   ## препятствие: обломок (машина в аварии стоит на полосе)
	EXTERNAL,   ## внешний запрет (цифровой контроллер, B1): пока никто не создаёт
}

var kind := Kind.CEILING
## Допустимая скорость сейчас, ю/с (бесконечность: ограничения нет)
var speed := INF
## Расстояние от машины до точки ограничения, ю (0: в текущей точке)
var dist := 0.0
## Метка для журнала `why`: curve, ahead, end, follow, merge, control
var tag: StringName = &""
## Кто дал ограничение (машина, навес), может быть null
var source: Object = null


## Безопасная скорость за ведущим, который едет со скоростью lead_v на расстоянии gap и тормозит так же, как мы: v <= sqrt(lead_v² + 2·br·gap).
## gap <= 0: едем со скоростью ведущего, стоящий ведущий (lead_v 0) даёт sqrt(2·br·gap) (S1, исправление A1)
static func safe_behind(lead_v: float, gap: float, br: float) -> float:
	return sqrt(lead_v * lead_v + 2.0 * br * maxf(gap, 0.0))


## Скорость, с которой ещё можно остановиться на расстоянии d: sqrt(2·br·d)
static func stop_speed(d: float, br: float) -> float:
	return sqrt(2.0 * br * maxf(d, 0.0))


static func make(k: Kind, v: float, d: float, t: StringName, src: Object = null) -> Constraint:
	var c := Constraint.new()
	c.kind = k
	c.speed = v
	c.dist = d
	c.tag = t
	c.source = src
	return c


## Потолок v_limit в точке на расстоянии d: сейчас можно ехать sqrt(v_limit² + 2·br·d) (в самой точке предел v_limit)
static func ceiling(v_limit: float, d: float, br: float, t: StringName, src: Object = null) -> Constraint:
	return make(Kind.CEILING, v_limit if d <= 0.0 else sqrt(v_limit * v_limit + 2.0 * br * d), maxf(d, 0.0), t, src)


## Остановка в точке на расстоянии d. k: STOP или ZONE (ветка перед зоной слияния встаёт так же)
static func stop(d: float, br: float, t: StringName, src: Object = null, k: Kind = Kind.STOP) -> Constraint:
	return make(k, stop_speed(d, br), maxf(d, 0.0), t, src)


## Ведущий: lead_v скорость, gap зазор между кузовами с запасами, d расстояние до него. k по умолчанию LEADER; OBSTACLE для обломка (машина в аварии),
## ZONE для машины ветки, на которую тормозит главная
static func leader(lead_v: float, gap: float, br: float, d: float, t: StringName, src: Object = null, k: Kind = Kind.LEADER) -> Constraint:
	return make(k, safe_behind(lead_v, gap, br), d, t, src)


## Название вида для журнала и инфопанели
func kind_name() -> String:
	return String(Kind.keys()[kind]).to_lower()
