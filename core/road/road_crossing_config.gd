class_name RoadCrossingConfig extends RoadConfig

###########################
## Паспорт переезда (ATTN_28): сегмент дороги, который ложится поверх трака
###########################
## Пути сегмент не строит и траков не ищет. Ось пути k идёт поперёк дороги, оси расставлены симметрично середине куска.
## Длина куска считается из полей, radius держать равным length() (его показывает каталог).

## Число путей под настилом
@export_range(1, 4) var track_count := 1
## Шаг между осями путей, ю
@export var track_spacing := 6.0
## Высота настила над низом куска, ю. Головка рельса 0.85: настил чуть ниже, чтобы рельс был виден
@export var deck_height := 0.83
## Длина пандуса, ю
@export var ramp_length := 6.0
## Начало пандуса с уклоном 3°, ю
@export var ease_length := 2.0
## Плоский настил от оси крайнего пути до пандуса, ю
@export var flat_margin := 4.0

## Расстояние между серединами двух желобков одного пути, ю (середины рельсов стоят на 1.75)
@export_range(0.5, 3.0, 0.01) var groove_spacing := 1.5
## Ширина желобка, ю. 0: желобков нет
@export_range(0.0, 0.5, 0.01) var groove_width := 0.12


func length() -> float:
	return 2.0 * (ramp_length + flat_margin) + (maxi(track_count, 1) - 1) * track_spacing


func create_path() -> C_Path:
	return C_RoadCrossingPath.new()
