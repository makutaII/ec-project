class_name CarKinematicsSetting extends ComponentSettings

## Собирает C_KinematicsCar (ATTN_28 §28.12). Физические параметры берутся из паспорта CarConfig.

func create_component(entity: Entity) -> Component:
	var comp := C_KinematicsCar.new()
	var cfg := CarConfig.from_entity(entity)
	if cfg == null:
		push_error("CarKinematicsSetting: в паспорте (C_Identity.object_config) нет CarConfig, параметры по умолчанию")
	else:
		comp.mass = cfg.mass
		comp.roll_resistance = cfg.roll_resistance
		comp.slide_friction = cfg.slide_friction
		comp.longitudinal_grip = cfg.longitudinal_grip
		comp.locked_wheel_friction = cfg.locked_wheel_friction
	comp.name = 'C_KinematicsCar'
	entity.add_component(comp)
	return comp
