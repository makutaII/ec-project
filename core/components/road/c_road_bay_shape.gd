class_name C_RoadBayShape extends ICapability

###########################
## Форма остановки с обводным заездом (ATTN_28, CS4d)
###########################
## Как C_SwitchShape, но второй маршрут возвращается на главную: S в карман, параллельный участок, S обратно, прямая до торца.
## Маршрут 0 прямая A -> B, маршрут 1 через карман A -> B (концы общие, сокеты сливаются по положению). Стоять в массиве
## компонентов после C_Path и до C_Socket. Параметры задаёт RoadBayShapeSettings из паспорта (RoadBayConfig).

var length := 42.5
var bay_offset := 3.3
var lead := 3.8
var out_len := 8.0
var mid_len := 10.6
var back_len := 7.5
var hand := 1.0
var start_route := 0


func on_entity_ready() -> void:
	var path := get_comp(C_Path) as C_Path
	if path == null:
		push_error("C_RoadBayShape: нужен C_Path перед компонентом")
		return
	path.set_routes(build_routes(length, bay_offset, lead, out_len, mid_len, back_len, hand), start_route)
	path.merges = build_merges(path.routes, length, bay_offset, lead, out_len, mid_len, hand)
	CSM.register_zone_path(path)   # C3: зоны конфликта кармана бронируются машинами (ConflictZone)
	# маршруты совпадают на прямой до заезда и на прямой после слияния: машина в них перекладке не мешает (CS4c)
	var sw := get_comp(C_Switch) as C_Switch
	if sw != null:
		var total := minf(lead + out_len + mid_len + back_len, length)
		sw.free_start = lead
		sw.free_end = maxf(length - total, 0.0)


## Зона слияния кармана с главной (CS4h): с начала S обратно (z3) до торца куска. Расстояния ветки и главной берутся по их кривым.
## Чистая функция по готовым маршрутам: годится для тестов
static func build_merges(routes: Array[Curve3D], main_len: float, offset: float, a: float, s1: float, m: float, side: float) -> Array[Dictionary]:
	var res: Array[Dictionary] = []
	if routes.size() < 2:
		return res
	var sd := 1.0 if side >= 0.0 else -1.0
	var total := a + s1 + m
	var z3 := minf(total, main_len)
	var main: Curve3D = routes[0]
	var bay: Curve3D = routes[1]
	res.append({
		"route": 1, "main": 0,
		"r_from": bay.get_closest_offset(Vector3(sd * offset, 0.0, -z3)), "r_to": bay.get_baked_length(),
		"m_from": main.get_closest_offset(Vector3(0.0, 0.0, -z3)), "m_to": main.get_baked_length(),
	})
	return res


## Кривые маршрутов в системе координат пути (вперёд -Z, A в начале координат). Чистая функция: годится для призраков и тестов
static func build_routes(main_len: float, offset: float, a: float, s1: float, m: float, s2: float, side: float) -> Array[Curve3D]:
	var res: Array[Curve3D] = []
	var sd := 1.0 if side >= 0.0 else -1.0
	# участки должны уместиться в кусок: лишнее срезаем с хвоста параллельного участка
	var total := a + s1 + m + s2
	var mm := m
	if total > main_len:
		mm = maxf(m - (total - main_len), 0.0)
	var z1 := a
	var z2 := a + s1
	var z3 := z2 + mm
	var z4 := z3 + s2
	var h1 := s1 * 0.5
	var h2 := s2 * 0.5
	var main := Curve3D.new()
	main.add_point(Vector3.ZERO, Vector3.ZERO, Vector3.ZERO)
	main.add_point(Vector3(0.0, 0.0, -main_len), Vector3.ZERO, Vector3.ZERO)
	res.append(main)
	var bay := Curve3D.new()
	bay.add_point(Vector3.ZERO, Vector3.ZERO, Vector3.ZERO)
	bay.add_point(Vector3(0.0, 0.0, -z1), Vector3.ZERO, Vector3(0.0, 0.0, -h1))
	bay.add_point(Vector3(sd * offset, 0.0, -z2), Vector3(0.0, 0.0, h1), Vector3.ZERO)
	bay.add_point(Vector3(sd * offset, 0.0, -z3), Vector3.ZERO, Vector3(0.0, 0.0, -h2))
	bay.add_point(Vector3(0.0, 0.0, -z4), Vector3(0.0, 0.0, h2), Vector3.ZERO)
	bay.add_point(Vector3(0.0, 0.0, -main_len), Vector3.ZERO, Vector3.ZERO)
	res.append(bay)
	return res
