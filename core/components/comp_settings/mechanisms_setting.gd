class_name MechanismsSetting extends ComponentSettings

## Собирает C_Mechanisms. Данные (WagonConfig.mechanisms и WagonConfig.lights) берет из паспорта,
## поэтому в массиве компонентов вагона он стоит ПОСЛЕ Identity и TrainVisual.

func create_component(entity: Entity) -> Component:
	var comp := C_Mechanisms.new()
	var cfg := WagonConfig.from_entity(entity)
	if cfg == null:
		push_error("MechanismsSetting: в паспорте (C_Identity.object_config) нет WagonConfig, параметры по умолчанию")
	else:
		comp.mechanism_configs = cfg.mechanisms
		comp.light_configs = cfg.lights
	var vis := entity.get_comp(C_Visual) as C_Visual
	if vis != null and vis.instance != null:   # механизмы mech_<id> и плафоны модели без записи в паспорте
		comp.mechanism_configs = C_Mechanisms.with_model_mechanisms(vis.instance, comp.mechanism_configs)
		var lamps: Array[LightConfig] = []
		lamps.append_array(comp.light_configs)
		lamps.append_array(CarLights.build_rolling_stock(vis.parts, vis.instance, comp.light_configs))
		comp.light_configs = lamps
	comp.name = 'C_Mechanisms'
	entity.add_component(comp)
	return comp
