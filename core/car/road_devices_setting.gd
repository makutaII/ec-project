class_name RoadDevicesSettings extends ComponentSettings

## Собирает C_RoadDevices. Есть в каждом сегменте дороги (ATTN_28, CS4c, CS4f). Все параметры навесов лежат здесь, в паспорте, ресурсами.

## Готовая сборка навесов сегмента: список паспортов навесов (RoadSensorConfig, RoadSwitchDriveConfig, RoadStopConfig, RoadParkingConfig).
## Пусто: голый сегмент, навесы вешает игрок в инфопанели
@export var devices: Array[RoadDeviceConfig] = []


func create_component(entity: Entity) -> Component:
	var comp := C_RoadDevices.new()
	comp.name = 'C_RoadDevices'
	comp.defaults = devices.duplicate()
	entity.add_component(comp)
	return comp
