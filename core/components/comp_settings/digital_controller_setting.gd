class_name DigitalControllerSetting extends ComponentSettings

# XX claude-car B1 (новый файл)
## Цифровой контроллер (C_DigitalController): прибор со своей шиной аксессуаров, включает цифровую «голову» машин (контроль дистанции и очередь на слиянии)


func create_component(entity: Entity) -> Component:
	var comp := C_DigitalController.new()
	entity.add_component(comp)
	return comp
