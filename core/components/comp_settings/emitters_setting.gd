class_name EmittersSetting extends ComponentSettings

## Собирает C_Emitters (дым и пар). Данные (WagonConfig.emitters) берет из паспорта,
## поэтому в массиве компонентов вагона он стоит ПОСЛЕ Identity, TrainVisual и Engine.

func create_component(entity: Entity) -> Component:
	var comp := C_Emitters.new()
	var cfg := WagonConfig.from_entity(entity)
	if cfg != null:
		comp.emitter_configs = cfg.emitters
	comp.name = 'C_Emitters'
	entity.add_component(comp)
	return comp
