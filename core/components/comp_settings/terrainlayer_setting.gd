class_name TerrainLayerSetting extends ComponentSettings

# XX claude-terra (новый файл)
## Собирает лист пенопласта одним компонентом настроек: C_Contour (прямоугольник по size), C_TerrainLayer и C_ContourHandle.
## Порядок в массиве компонентов .tres: Identity (TerrainConfig), TerrainLayer, TerrainDraggable, Hoverable, Selectable.
## Identity должен идти первым: размер и толщину берем из его TerrainConfig.

## Материалы стадий. null = встроенные
@export var style: TerrainStyle
## ATTN_31 TM5. Лист это стена: рельеф проходит сквозь неё, кисть за неё не переходит
@export var wall := false


func create_component(entity: Entity) -> Component:
	var size := Vector2(20.0, 20.0)
	var levels := 1
	var cfg := TerrainConfig.from_entity(entity)
	if cfg == null:
		push_error("TerrainLayerSetting: в паспорте (C_Identity.object_config) нет TerrainConfig, лист по умолчанию")
	else:
		size = cfg.size
		levels = cfg.levels

	# 1. Контур. set_rect до add_component: entity еще нет, событие не шлется, данные просто лежат
	var contour := C_Contour.new()
	contour.name = 'C_Contour'
	contour.set_rect(size)
	entity.add_component(contour)

	# 2. Визуал и коллизия (строятся в on_entity_ready, когда контур уже на месте)
	var layer := C_TerrainLayer.new()
	layer.name = 'C_TerrainLayer'
	layer.levels = maxi(1, levels)
	layer.style = style
	layer.wall = wall
	entity.add_component(layer)

	# 3. XX claude-terra 13.2 B3: ручки правки контура (видны только у выбранного листа)
	var handle := C_ContourHandle.new()
	entity.add_component(handle)

	return layer
