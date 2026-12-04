class_name FlexEndHandleSetting extends ComponentSettings

## Ручка свободного конца flex (ATTN_27 §27.15, шаг C9.1). Ставится в список компонентов flex горок после C_FlexShape;
## у рельсового flex не нужна (там конец после постановки не меняется).

func create_component(entity: Entity) -> Component:
	var comp := C_FlexEndHandle.new()
	comp.name = 'C_FlexEndHandle'
	entity.add_component(comp)
	return comp
