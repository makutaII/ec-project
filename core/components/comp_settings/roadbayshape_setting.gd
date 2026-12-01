class_name RoadBayShapeSettings extends ComponentSettings

## Форма остановки с обводным заездом. В массиве компонентов .tres после PathSetting и до SocketSettings, как SwitchShapeSettings.
## Значения берёт из паспорта RoadBayConfig

func create_component(entity: Entity) -> Component:
	var comp := C_RoadBayShape.new()
	comp.name = 'C_RoadBayShape'
	var idc := entity.get_comp(C_Identity) as C_Identity
	var cfg := idc.object_config as RoadBayConfig if idc else null
	if cfg == null:
		push_error("RoadBayShapeSettings: в паспорте (C_Identity.object_config) нет RoadBayConfig, форма по умолчанию")
	else:
		comp.length = cfg.radius
		comp.bay_offset = cfg.bay_offset
		comp.lead = cfg.lead
		comp.out_len = cfg.out_len
		comp.mid_len = cfg.mid_len
		comp.back_len = cfg.back_len
		comp.hand = 1.0 if cfg.hand >= 0 else -1.0
		comp.start_route = cfg.start_route
	entity.add_component(comp)
	return comp
