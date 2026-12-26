class_name CarSignalsSetting extends ComponentSettings

## Собирает C_Mechanisms (механизмы и лампы машины) и C_CarSignals (правила света). В паспорте стоит ПОСЛЕ CarVisualSettings:
## лампы строятся по ролям уже созданной модели.

func create_component(entity: Entity) -> Component:
	var cfg := CarConfig.from_entity(entity)
	var vis := entity.get_comp(C_CarVisual) as C_CarVisual
	if cfg == null or vis == null:
		push_error("CarSignalsSetting: нужны CarConfig и C_CarVisual раньше в списке компонентов")
		return null
	var mech := C_Mechanisms.new()
	mech.mechanism_configs = C_Mechanisms.with_model_mechanisms(vis.instance, cfg.mechanisms)
	mech.light_configs = CarLights.build(cfg, vis.parts, vis.instance)
	mech.name = 'C_Mechanisms'
	entity.add_component(mech)
	var comp := C_CarSignals.new()
	for lc in mech.light_configs:
		comp.roles.append(lc.id)
	comp.name = 'C_CarSignals'
	entity.add_component(comp)
	return comp
