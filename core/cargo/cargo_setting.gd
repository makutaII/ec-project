class_name CargoSetting extends ComponentSettings

func create_component(entity: Entity) -> Component:
	var comp := C_Cargo.new()
	comp.name = 'C_Cargo'
	entity.add_component(comp)
	return comp
