class_name RoadDeviceConfig extends Resource

# XX claude-car CS4f (новый файл)
###########################
## Паспорт навеса сегмента дороги (ATTN_28 §28.5, CS4f)
###########################
## Один навес это один ресурс-наследник в списке `RoadDevicesSettings.devices` паспорта сегмента: RoadSensorConfig (161673), RoadSwitchDriveConfig (161677),
## RoadStopConfig (161675), RoadParkingConfig (161674). Выбирается в инспекторе кнопкой «Добавить элемент» у массива. Все числа навеса живут здесь,
## в паспорте, с подсказками в редакторе; значения по умолчанию навесов, которые игрок вешает в инфопанели, тоже берутся отсюда (RoadDeviceConfig.for_kind).
## Навес в игре это RoadDevice (состояние, лампа, логика), паспорт задаёт только начальные значения. Сейв хранит состояние навеса словарём (RoadDevice.to_dict).

## Положение вдоль маршрута сегмента от его начала, ю. Стоп и парковка: стоп-линия (нос машины); сенсор: центр зоны; перевод: метка лампы (переводит всю стрелку)
@export var s := 5.0
## Стоп и парковка: для какого направления хода действует
@export_enum("Оба:0", "По маршруту:1", "Против маршрута:-1") var heading := 0
## На каком маршруте сегмента действует навес (индекс маршрута). -1: на любом (общие участки, сенсор у входа)
@export var route := -1
## Метка группы: связывает сенсор с переводом и стопом. Пусто: навес сам по себе
@export var group: StringName = &""
## Вид индикатора на столе (F2): знак, светофор, табличка; пусто: по виду навеса из примитивов. См. RoadIndicatorVisual
@export var visual: RoadIndicatorVisual


## Вид навеса (ключ RoadDevice.KIND_*)
func kind() -> StringName:
	return &""


## Значения в виде словаря для RoadDevice.apply
func to_dict() -> Dictionary:
	return {"kind": String(kind()), "s": s, "heading": heading, "route": route, "group": String(group), "visual": visual}


## Паспорт по умолчанию для вида навеса (null: такого вида нет)
static func for_kind(k: StringName) -> RoadDeviceConfig:
	match k:
		RoadDevice.KIND_SENSOR:
			return RoadSensorConfig.new()
		RoadDevice.KIND_DRIVE:
			return RoadSwitchDriveConfig.new()
		RoadDevice.KIND_STOP:
			return RoadStopConfig.new()
		RoadDevice.KIND_PARKING:
			return RoadParkingConfig.new()
		RoadDevice.KIND_CHARGER:
			return RoadChargerConfig.new()
		RoadDevice.KIND_MAGNET:
			return RoadMagnetConfig.new()
	return null
