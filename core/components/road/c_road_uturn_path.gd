class_name C_RoadUturnPath extends C_RoadPath

###########################
## Путь U-разворота (ATTN_28 CS6, E1)
###########################
## Один маршрут в координатах стыка: начало у правой полосы (x = +HALF_PITCH), S-образная ветка наружу до x = R за длину bulb,
## полукруг радиуса R вокруг конца, такая же ветка обратно в левую полосу (x = -HALF_PITCH). Сокет один, на оси стыка (socket_points).
## Правостороннее движение идёт по кривой вперёд, левостороннее назад (lane_dir). Полос (C_RoadLanes) здесь нет.

## Половина шага полос двустороннего куска, ю (стиль asphalt_2way: полосы по 3 ю)
const HALF_PITCH := 1.5

var _bulb := 18.0


func generate_track_curve(_radius: float, _deg: float) -> Curve3D:
	var idc := get_comp(C_Identity) as C_Identity
	var cfg := idc.object_config as RoadUturnConfig if idc else null
	if cfg != null:
		_bulb = maxf(cfg.bulb, 1.0)
	return build_curve(maxf(_radius, HALF_PITCH), _bulb)


## Чистая функция: годится для тестов
static func build_curve(r: float, bulb: float) -> Curve3D:
	var k := (4.0 / 3.0) * tan(PI / 8.0) * r
	var h := bulb * 0.5
	var c := Curve3D.new()
	c.add_point(Vector3(HALF_PITCH, 0.0, 0.0), Vector3.ZERO, Vector3(0.0, 0.0, -h))
	c.add_point(Vector3(r, 0.0, -bulb), Vector3(0.0, 0.0, h), Vector3(0.0, 0.0, -k))
	c.add_point(Vector3(0.0, 0.0, -bulb - r), Vector3(k, 0.0, 0.0), Vector3(-k, 0.0, 0.0))
	c.add_point(Vector3(-r, 0.0, -bulb), Vector3(0.0, 0.0, -k), Vector3(0.0, 0.0, h))
	c.add_point(Vector3(-HALF_PITCH, 0.0, 0.0), Vector3(0.0, 0.0, -h), Vector3.ZERO)
	return c


## Радиус для скорости машины: на полукруге R, на ветках наименьший радиус S-изгиба (3 * bulb^2 / (8 * смещение)), у прямой ветки INF
func radius_at(s: float) -> float:
	var r := maxf(radius, HALF_PITCH)
	var shift := r - HALF_PITCH
	var total := curve.get_baked_length() if curve != null else 0.0
	var branch := (total - PI * r) * 0.5
	if s > branch and s < total - branch:
		return r
	return 3.0 * _bulb * _bulb / (8.0 * shift) if shift > 0.01 else INF


func socket_points() -> Array[Dictionary]:
	return [{"pos": Vector3.ZERO, "dir": Vector3(0.0, 0.0, 1.0)}]


func lane_dir(_r: int) -> int:
	return -1 if CSM.left_hand else 1


func get_length() -> float:
	return snapped(curve.get_baked_length(), 0.1) if curve != null else 0.0


func radius_is_constant() -> bool:
	return false
