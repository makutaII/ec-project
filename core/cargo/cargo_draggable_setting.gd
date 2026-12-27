class_name CargoDraggableSetting extends ComponentSettings

func create_component(entity: Entity) -> Component:
	var comp := C_CargoDraggable.new()
	comp.name = 'C_CargoDraggable'
	entity.add_component(comp)
	return comp
