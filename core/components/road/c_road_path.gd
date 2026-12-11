class_name C_RoadPath extends C_Path

###########################
## Путь сегмента дороги (ATTN_28 §28.3)
###########################
## Тот же C_Path (get_comp(C_Path) находит и его: Entity ищет по is_instance_of), поэтому сокеты, блокировка,
## ложе рельефа и опоры видят дорогу как трак. Кривая строится как у обычного трака: прямая или дуга по radius и deg
## из паспорта RoadConfig (PathSetting.apply_passport). Отличия от рельса:
##  - сеть &"road": сокеты дороги не стыкуются с рельсом и наоборот (C_Socket.network);
##  - основание лежит на физическом слое roads, а не tracks: рельсовые траки и вагоны дорогу не видят.
## Ложе рельефа берёт ширину полотна (bed_half_width, CS1b), опоры эстакады (C_TrackSupport) строятся по размерам из support_beam_size (CS1c).


## Сеть из паспорта RoadConfig; без паспорта &"road"
## XX claude-car R3: двусторонний кусок (есть полосы) это сеть road2: стыкуется только с двусторонними, до переходных сегментов
func network_id() -> StringName:
	if has_lanes():
		return &"road2"
	var idc := get_comp(C_Identity) as C_Identity
	var cfg := idc.object_config as RoadConfig if idc else null
	return cfg.network if cfg else &"road"


## Половина видимой ширины полотна для ложа рельефа (ATTN_28 Р10): по профилю стиля (TrackStyle.ballast_half_width).
## Ширина коллизии (collision_width стиля или паспорта) ложе не меняет
func bed_half_width() -> float:
	var vis := get_comp(C_StyleVisual) as C_StyleVisual
	if vis != null and vis.style != null:
		return vis.style.ballast_half_width()
	var sv := get_comp(C_SwitchVisual) as C_SwitchVisual   # развилка (CS4b)
	if sv != null and sv.style != null:
		return sv.style.ballast_half_width()
	return super.bed_half_width()


## Ригель по ширине полотна (CS1c): края дороги не свисают, ригель не шире полотна. Глубина 1.0 вдоль пути
func support_beam_size() -> Vector3:
	return Vector3(bed_half_width() * 2.0, 0.3, 1.0)


## Столб шире рельсового: треть ширины полотна, но не меньше 1.0 и не больше 2.0
func support_pillar_size() -> Vector2:
	return Vector2(clampf(bed_half_width() * 2.0 * 0.3, 1.0, 2.0), 1.0)


## Рельсов у дороги нет: шейпы рельсов в HeadStaticBody3D не строятся (остаётся один бокс основания на сегмент)
func has_rail_shapes() -> bool:
	return false


## Основание дороги на слое roads (Global.active_layers)
func solid_layer_bit() -> int:
	return Global.active_layers([&"roads"])
