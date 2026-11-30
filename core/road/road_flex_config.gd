class_name RoadFlexConfig extends RoadConfig

###########################
## Паспорт гибкого участка дороги (ATTN_28 §28.2, CS4d)
###########################
## Faller 161931: гибкая улица 250 x 50 мм. Строится тем же C_FlexShape и C_FlexVisual, что flex рельсов и горок (клик: начало, второй клик:
## конец, ручки изгибов), но путь C_RoadPath (сеть road, слой roads). Пределы формы свои, как у RideFlexConfig: радиус, длина и уклон
## у дороги другие, чем у рельсового flex (GlobalSetting). radius это начальная прямая до первого растяжения (как у flex рельсов, 10).
## Числа стартовые (у Faller предельный изгиб полотна не указан), автор подбирает.

## Минимальный радиус изгиба, ю
@export var flex_r_min := 15.0
## Минимальная и максимальная длина, ю
@export var flex_l_min := 5.0
@export var flex_l_max := 100.0
## Максимальный уклон (dy/ds): 0.06 это 6%, чуть больше пандусов набора (5%)
@export var flex_max_grade := 0.06


## C_FlexShape спрашивает пределы у паспорта
func flex_limits() -> FlexSolver.Limits:
	var lim := FlexSolver.Limits.new()
	lim.r_min = flex_r_min
	lim.l_min = flex_l_min
	lim.l_max = flex_l_max
	lim.max_grade = flex_max_grade
	return lim
