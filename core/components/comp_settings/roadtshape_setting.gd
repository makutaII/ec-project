class_name RoadTShapeSettings extends ComponentSettings

## Форма Т-образного перекрёстка. В массиве компонентов .tres после PathSetting и до SocketSettings, как SwitchShapeSettings.
## Значения берёт из паспорта RoadTConfig

func create_component(entity: Entity) -> Component:
	var comp := C_RoadTShape.new()
	comp.name = 'C_RoadTShape'
	var idc := entity.get_comp(C_Identity) as C_Identity
	var cfg := idc.object_config as RoadTConfig if idc else null
	if cfg == null:
		push_error("RoadTShapeSettings: в паспорте (C_Identity.object_config) нет RoadTConfig, форма по умолчанию")
	else:
		comp.length = cfg.radius
		comp.stem_length = cfg.stem_length
		comp.turn_radius = cfg.turn_radius
		comp.hand = 1.0 if cfg.hand >= 0 else -1.0
		comp.start_route = cfg.start_route
	entity.add_component(comp)
	return comp
