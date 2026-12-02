class_name TrainLod extends RefCounted

###################################
## Ярус детализации поезда по расстоянию до камеры (ATTN_24 §24.13, этап LOD)
###################################
## Два яруса: близкий (привод, дым и пар, искры, вращение колёс) и дальний (ничего из этого не считается и не рисуется).
## Ярус считает C_TrainVisual раз в 0.25 с по расстоянию от камеры до вагона (detail_near), порог это QualityPreset.train_detail_range.
## Гистерезис: чтобы ярус не мигал на границе, переход в дальний идёт на дальности + MARGIN, обратно на дальности - MARGIN.
## Детали привода (drv_*) дополнительно прячет сам движок по visibility_range_end (apply_range): это бесплатно и без скрипта.

## Запас гистерезиса, доля от порога
const MARGIN := 0.15

## Общий выключатель яруса для сравнения (F3, вкладка Toggles): false: у всех поездов всегда близкий ярус, детали привода
## не прячутся. Не пишется в сейв и настройки, на старте включено
static var enabled := true


## Что делать с подвеской кузова (визуальное смещение rb: качка, рыскание, стыки) на этом ярусе:
## RUN считать как обычно, DECAY дальний ярус: входы гасим, подвеска сама возвращается в покой и засыпает,
## SKIP дальний ярус и подвеска уже спит: не будим, update не зовём
enum Susp { RUN, DECAY, SKIP }


static func suspension_step(near_tier: bool, at_rest: bool) -> int:
	if near_tier:
		return Susp.RUN
	return Susp.SKIP if at_rest else Susp.DECAY


## Новый ярус: true близкий. prev: прежний, dist: расстояние до камеры, detail_range: порог (<= 0: всегда близкий)
static func near(prev: bool, dist: float, detail_range: float, margin := MARGIN) -> bool:
	if detail_range <= 0.0:
		return true
	return dist <= detail_range * (1.0 + margin) if prev else dist <= detail_range * (1.0 - margin)


## Порог с учётом общего выключателя: ярус выключен, порог 0 (всегда близкий)
static func effective_range(q_range: float) -> float:
	return q_range if enabled else 0.0


## Порог уровня качества (QualityPreset.train_detail_range); без менеджера графики или при выключенном ярусе 0 (всегда близкий)
static func quality_range() -> float:
	if not is_instance_valid(GFX):
		return 0.0
	var q: QualityPreset = GFX.get_quality()
	return 0.0 if q == null else effective_range(q.train_detail_range)


## Прячет меши узла (и вложенных) дальше detail_range от камеры средствами движка (visibility_range_end).
## detail_range <= 0: ограничение снимается
static func apply_range(node: Node, detail_range: float, margin := MARGIN) -> void:
	if node is GeometryInstance3D:
		var g := node as GeometryInstance3D
		g.visibility_range_end = maxf(detail_range, 0.0)
		g.visibility_range_end_margin = maxf(detail_range, 0.0) * margin
		g.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_DISABLED
	for c in node.get_children():
		apply_range(c, detail_range, margin)
