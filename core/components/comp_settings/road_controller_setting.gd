class_name RoadControllerSetting extends ComponentSettings

# XX claude-car CS4f (новый файл)
## Контроллер сети дорог (C_RoadController): прибор со своей шиной аксессуаров, к нему подключают навесы дороги


func create_component(entity: Entity) -> Component:
	var comp := C_RoadController.new()
	entity.add_component(comp)
	return comp
