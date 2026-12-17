class_name ConstraintSet extends RefCounted

# XX claude-car C2 (новый файл)
#####################
## Набор ограничений машины на одно решение (ATTN_28 §28.7, CS6, шаг C2)
#####################
## Скорость машины это минимум допустимых скоростей по ограничениям набора. Набор помнит, какое ограничение сработало (`binding`), и отдаёт минимум по метке или виду
## для журнала `C_RoadVehicle.why` (кто ограничил, S1).

var items: Array[Constraint] = []


## Добавить ограничение. Без ограничения (бесконечная скорость) в набор не кладётся. Возвращает добавленное или null
func add(c: Constraint) -> Constraint:
	if c == null or c.speed >= INF:
		return null
	items.append(c)
	return c


## Допустимая скорость: минимум по набору, бесконечность если ограничений нет
func limit() -> float:
	var best := INF
	for c in items:
		best = minf(best, c.speed)
	return best


## Ограничение, давшее минимум (при равенстве первое добавленное), null если набор пуст
func binding() -> Constraint:
	var best: Constraint = null
	for c in items:
		if best == null or c.speed < best.speed:
			best = c
	return best


## Минимум по метке (бесконечность, если таких нет)
func min_of_tag(tag: StringName) -> float:
	var best := INF
	for c in items:
		if c.tag == tag:
			best = minf(best, c.speed)
	return best


## Минимум по видам (бесконечность, если таких нет)
func min_of_kinds(kinds: Array) -> float:
	var best := INF
	for c in items:
		if kinds.has(c.kind):
			best = minf(best, c.speed)
	return best


## Сколько ограничений в наборе
func size() -> int:
	return items.size()
