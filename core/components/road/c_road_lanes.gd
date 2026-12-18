class_name C_RoadLanes extends ICapability

# XX claude-car R3 (новый файл)
###########################
## Полосы машин двустороннего куска дороги (ATTN_28 §28.6, R3)
###########################
## По стилю дороги (зоны-полосы, TrackStyle.road_zones) строит полосы машин: смещённые копии главной кривой пути (C_Path.curve), по одной на зону-полосу.
## Главная кривая остаётся осью куска: по ней меш, коллизия, сокеты и опоры (один сокет на конец, как у обычного куска). Машина едет по полосе
## (номер маршрута машины это номер полосы слева направо), направление задаёт RoadZone.direction (правостороннее: правая полоса «вперёд», у левостороннего
## направления меняются местами, CSM.left_hand). Полос меньше двух: компонент ничего не делает, кусок обычный (сеть road).
## Смещение считается по рамке кадра профиля (TrackMeshBuilder.frame), поэтому работает на дугах, подъёмах и у flex; кривую пересобирает событие on_curve_changed.
## Ставится после C_Path и C_StyleVisual (или C_FlexVisual). Для проверок стиль можно подставить через style_override.

## Шаг выборки главной кривой, ю: смещённая кривая это ломаная с таким шагом
const STEP := 0.5

## Стиль вместо стиля визуала (тесты и призраки)
var style_override: TrackStyle


func on_entity_ready() -> void:
	add_to_group(&"road_lanes")   # R3d: смена стороны движения пересобирает полосы всех двусторонних кусков
	rebuild()


func on_curve_changed(_d: Dictionary) -> void:
	rebuild()


func _style() -> TrackStyle:
	if style_override != null:
		return style_override
	var sv := get_comp(C_StyleVisual) as C_StyleVisual
	if sv != null and sv.style != null:
		return sv.style
	var fv := get_comp(C_FlexVisual) as C_FlexVisual
	return fv.style if fv != null else null


## Пересобрать полосы по стилю и главной кривой
func rebuild() -> void:
	var path := get_comp(C_Path) as C_Path
	if path == null or path.curve == null:
		return
	var st := _style()
	var offs: Array[float] = st.road_lane_offsets() if st != null else []
	if st == null or not st.has_road_zones() or offs.size() < 2:
		if path.has_lanes():
			path.set_lanes([], [])
		return
	var dirs := st.road_lane_dirs()
	var flip := -1 if CSM.left_hand else 1
	for i in dirs.size():
		dirs[i] *= flip
	var own := path.make_lane_curves(offs)   # XX claude-car E2: переход строит полосы по-своему
	path.set_lanes(own if not own.is_empty() else build_lanes(path.curve, offs), dirs)


## Смещённые копии кривой base на offs (ю, + вправо по ходу). Чистая функция: годится для тестов
static func build_lanes(base: Curve3D, offs: Array[float]) -> Array[Curve3D]:
	var res: Array[Curve3D] = []
	var L := base.get_baked_length()
	for off in offs:
		var c := Curve3D.new()
		var s := 0.0
		while s < L:
			c.add_point(_shifted(base, s, L, off))
			s += STEP
		c.add_point(_shifted(base, L, L, off))
		res.append(c)
	return res


static func _shifted(base: Curve3D, s: float, L: float, off: float) -> Vector3:
	var fr := TrackMeshBuilder.frame(base, s, L)
	return fr.p + fr.r * off
