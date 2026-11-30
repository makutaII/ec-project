class_name StreetLampSetting extends ComponentSettings

# XX claude-wire W9a (новый файл)
## Фонарь на шине аксессуаров (C_StreetLamp): высота, мощность и свет

## Высота столба, u (H0: 5-6 u)
@export var height := 5.5
## Мощность при полном свете, Вт (нагрузка на шину)
@export var watts := 0.5
@export var light_energy := 1.2
@export var light_range := 14.0
@export var color := Color(1.0, 0.9, 0.7)


func create_component(entity: Entity) -> Component:
	var comp := C_StreetLamp.new()
	comp.height = height
	comp.watts = watts
	comp.light_energy = light_energy
	comp.light_range = light_range
	comp.color = color
	entity.add_component(comp)
	return comp
