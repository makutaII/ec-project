class_name TrailerSetting extends ComponentSettings

## Прицеп (ATTN_28 §28.4). Ставится вместо RoadVehicleSettings, после CarVisualSettings

func create_component(entity: Entity) -> Component:
	var comp := C_Trailer.new()
	comp.name = 'C_Trailer'
	entity.add_component(comp)
	return comp
