class_name RideGateSetting extends ComponentSettings

## Линия финиша горок (C_RideGate, ATTN_27 §27.8). Ставится в список компонентов прямого трака после SocketSettings.

## Кругов до финиша: 1 это обычный финиш, больше это старт и финиш на одной линии
@export_range(1, 10) var laps := 1
## Подпись на полотнище
@export var title := "ФИНИШ"


func create_component(entity: Entity) -> Component:
	var comp := C_RideGate.new()
	comp.name = 'C_RideGate'
	comp.laps = laps
	comp.title = title
	entity.add_component(comp)
	return comp
