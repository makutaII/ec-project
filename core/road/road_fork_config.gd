class_name RoadForkConfig extends SwitchConfig

###########################
## Паспорт развилки дороги (ATTN_28 §28.2, CS4b)
###########################
## Подкласс SwitchConfig: форму (прямая ветка длиной radius, ответвление дугой diverge_deg с радиусом diverge_radius, сторона hand),
## стартовый маршрут, ручное или дистанционное управление и время перекладки читает вся стрелочная механика
## (C_SwitchShape, C_Switch, C_SwitchVisual), как у рельсовой стрелки. Отличия дорожные: путь C_RoadPath (сеть road, слой roads),
## без питания рельсов (power_routing и frog здесь не используются), полотно по стилю дороги.
## Развилка Faller 161940: прямая 21.25 ю, ответвление на 45° со смещением оси 5.25 ю, то есть радиус 17.92 ю
## (смещение = R * (1 - cos 45°)), ширина полотна 5 ю: габарит куска 21.25 x 10.25 ю совпадает с 212,5 x 102,5 мм каталога.

## Сеть сокетов: ключ совместимости (как у RoadConfig)
@export var network: StringName = &"road"
## Ширина полосы, ю (как у RoadConfig, читают CS2 и далее)
@export var lane_width := 5.0


## PathSetting спрашивает у паспорта, каким компонентом строить путь
func create_path() -> C_Path:
	return C_RoadPath.new()


## Основание дороги на слое roads
func solid_layer_bit() -> int:
	return Global.active_layers([&"roads"])
