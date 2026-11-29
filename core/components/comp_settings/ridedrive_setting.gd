class_name RideDriveSetting extends ComponentSettings

## Привод трака горок (C_RideDrive, ATTN_27 §27.6). Ставится в список компонентов трака после SocketSettings.
## Числа подбирают по ощущению прямо в .tres объекта: цепь около 3-4 ю/с, бустер 10-15 ю/с.

## Режим: chain (цепной подъёмник, есть собачка) или boost (колёсный бустер)
@export_enum("chain", "boost") var mode: String = "chain"
## Куда тянет привод вдоль кривой трака: +1 к концу кривой, −1 к началу
@export_enum("К концу трака:1", "К началу трака:-1") var direction: int = 1
## Целевая скорость цепи или колёс, ю/с
@export var target_speed := 3.5
## Предел ускорения, ю/с². Больше, чем тянет уклон (G · grade_k · sin θ), иначе вагон не вытянется
@export var accel_max := 12.0
## Жёсткость разгона, 1/с: просадка скорости под нагрузкой (уклон + трение) / gain. Цепь жёсткая (20), бустер мягче (6)
@export var gain := 20.0


func create_component(entity: Entity) -> Component:
	var comp := C_RideDrive.new()
	comp.name = 'C_RideDrive'
	comp.mode = StringName(mode)
	comp.direction = 1.0 if direction >= 0 else -1.0
	comp.target_speed = target_speed
	comp.accel_max = accel_max
	comp.gain = gain
	entity.add_component(comp)
	return comp
