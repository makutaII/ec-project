class_name CargoVisualSetting extends ComponentSettings

## Модель груза берётся из паспорта CargoConfig.scene

func create_component(entity: Entity) -> Component:
	var comp := C_CargoVisual.new()
	var cfg := CargoConfig.from_entity(entity)
	if cfg != null:
		comp.scene = cfg.scene
	comp.name = 'C_CargoVisual'
	entity.add_component(comp)
	return comp
