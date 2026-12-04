class_name RoadDevicesSettings extends ComponentSettings

## Собирает C_RoadDevices. Есть в каждом сегменте дороги (ATTN_28, CS4c). devices это готовая сборка навесов сегмента: словари с ключами
## kind (sensor, switch_drive, stop, parking), s (положение вдоль маршрута, ю), route (-1 любой), group, flag, zone, enabled, hold_time,
## target_route, idle_route. Пусто: голый сегмент, навесы вешает игрок в инфопанели

@export var devices: Array[Dictionary] = []


func create_component(entity: Entity) -> Component:
	var comp := C_RoadDevices.new()
	comp.name = 'C_RoadDevices'
	comp.defaults = devices.duplicate(true)
	entity.add_component(comp)
	return comp
