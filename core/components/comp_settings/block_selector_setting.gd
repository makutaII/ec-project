class_name BlockSelectorSetting extends PowerDeviceSetting

# Универсальный переключатель (бывший селектор блоков): число входов и вид клемм (ATTN_23 W9b)
@export_range(2, 4) var inputs := 2
## Клеммы на шину аксессуаров 12 В вместо рельсовой проводки
@export var accessory := false


func create_component(entity: Entity) -> Component:
	var comp := C_BlockSelector.new()
	comp.scene = scene
	comp.inputs = inputs
	comp.accessory = accessory
	entity.add_component(comp)
	return comp
