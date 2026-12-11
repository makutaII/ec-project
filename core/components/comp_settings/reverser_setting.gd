class_name ReverserSetting extends PowerDeviceSetting

## Устройство коммутации (D5): создает C_Reverser


func create_component(entity: Entity) -> Component:
	var comp := C_Reverser.new()
	comp.scene = scene

	entity.add_component(comp)
	return comp
