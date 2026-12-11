class_name RoadLanesSettings extends ComponentSettings

# XX claude-car R3 (новый файл)
## Полосы машин двустороннего сегмента (C_RoadLanes): строятся по зонам-полосам стиля дороги. Ставится в паспорт после компонентов пути и стиля


func create_component(entity: Entity) -> Component:
	var comp := C_RoadLanes.new()
	comp.name = "C_RoadLanes"
	entity.add_component(comp)
	return comp
