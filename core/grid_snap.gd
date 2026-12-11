class_name GridSnap extends RefCounted

## Привязка к сетке (ATTN_17 §17.4, SideDock). Чистая математика без сцены: решётка мировая, начало в (0, 0) по XZ,
## высота Y не трогается (уровень задают слои, R/F). Единицы мира: 1 ю = 1 см модели, 1.0 = 10 мм HO.

## Шаги ползунка по возрастанию, ю. Первые шесть обычные, дальше междупутья
const STEPS: Array[float] = [0.1, 0.2, 0.5, 1.0, 2.0, 4.0, 4.6, 5.0, 5.2]

## Подписи особых шагов (междупутье, ю). Остальные шаги подписаны просто числом
const SPECIAL := {
	4.0: "4.0 междупутье 40 мм (3.5 м прототипа, C-трак вплотную)",
	4.6: "4.6 междупутье перегона, NEM 112 (46 мм)",
	5.2: "5.2 междупутье станции, NEM 112 (52 мм)",
}

const DEFAULT_STEP := 1.0


## Индекс ближайшего допустимого шага (для ползунка)
static func index_of(step: float) -> int:
	var best := 0
	var best_d := INF
	for i in STEPS.size():
		var d := absf(STEPS[i] - step)
		if d < best_d:
			best_d = d
			best = i
	return best


## Ближайший допустимый шаг (значение из старого сейва или настроек приводится к списку)
static func nearest_step(step: float) -> float:
	return STEPS[index_of(step)]


## Подпись шага для панели: число, у особых с пояснением
static func label(step: float) -> String:
	var s := nearest_step(step)
	if SPECIAL.has(s):
		return SPECIAL[s]
	return "%.1f" % s


## Короткая подпись справа от ползунка
static func short_label(step: float) -> String:
	return "%.1f" % nearest_step(step)


## Число на решётке с шагом step. Шаг не больше нуля: число как есть
static func snap_value(v: float, step: float) -> float:
	if step <= 0.0001:
		return v
	return snappedf(v, step)


## Точка на решётке по XZ, Y прежний
static func snap_xz(p: Vector3, step: float) -> Vector3:
	return Vector3(snap_value(p.x, step), p.y, snap_value(p.z, step))


## Точка уже на решётке (с допуском), например трак, поставленный при включенной сетке
static func on_grid(p: Vector3, step: float, eps: float = 0.001) -> bool:
	var g := snap_xz(p, step)
	return absf(g.x - p.x) <= eps and absf(g.z - p.z) <= eps
