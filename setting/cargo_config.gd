class_name CargoConfig extends ObjectConfig

## Паспорт груза (ATTN_28 §28.4): декор, который таскают мышью и кладут в открытый кузов машины с ролью cargo_bed

## Модель груза (.glb или .tscn). Коллизию строить не нужно: игра берёт коробку по мешам
@export var scene: PackedScene
## Масса свободного груза (вагоны 1..6)
@export var mass := 0.2


static func from_entity(entity: Entity) -> CargoConfig:
	var idc := entity.get_comp(C_Identity) as C_Identity if entity != null else null
	if idc == null:
		return null
	return idc.object_config as CargoConfig
