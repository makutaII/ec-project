class_name ButtonSetting extends PowerDeviceSetting

# XX claude-wire W9b (новый файл)
## Кнопка (C_PowerButton): с фиксацией или без, рельсы или шина аксессуаров

## С фиксацией: нажатие переключает. Без: замыкает на время HOLD_S
@export var latching := false
## Клеммы на шину аксессуаров 12 В вместо рельсовой проводки
@export var accessory := false


func create_component(entity: Entity) -> Component:
	var comp := C_PowerButton.new()
	comp.scene = scene
	comp.latching = latching
	comp.accessory = accessory
	entity.add_component(comp)
	return comp
