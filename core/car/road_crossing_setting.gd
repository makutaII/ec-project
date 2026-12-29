class_name RoadCrossingSettings extends ComponentSettings

## Логика переезда (C_RoadCrossing). Ставится в паспорт после пути, стиля и навесов


func create_component(entity: Entity) -> Component:
	var comp := C_RoadCrossing.new()
	comp.name = "C_RoadCrossing"
	entity.add_component(comp)
	return comp
