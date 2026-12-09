class_name RoadControllerSetting extends ComponentSettings

# XX claude-car CS4f (новый файл)
## Контроллер сети дорог (C_RoadController): прибор со своей шиной аксессуаров, к нему подключают навесы дороги


## Готовые программы контроллера (по образцу Traffic-Control): игрок выбирает одну и крутит два времени. Пусто: набор по умолчанию (без программы, остановки по времени, чередование маршрутов, запуск парковки по таймеру)
@export var programs: Array[RoadProgram] = []
## Какая программа выбрана у нового контроллера (ключ программы: none, stops, cycle, parking_timer)
@export var default_program: StringName = &"none"


func create_component(entity: Entity) -> Component:
	var comp := C_RoadController.new()
	for p in programs:
		if p != null:
			comp.programs.append(p.duplicate() as RoadProgram)
	comp.program_id = default_program
	entity.add_component(comp)
	return comp
