class_name RoadPresets extends RefCounted

# XX claude-car R2 (новый файл)
###########################
## Пресеты и заготовки зон дороги для вкладки «Дорога» Track Studio (ATTN_28, R2)
###########################
## Чистая логика без интерфейса: заготовки материалов, готовые наборы зон, перевод старого профиля балласта в одну зону-полосу.
## Все ширины и высоты в ю (1 ю = 1 см модели). Наборы зон возвращаются каждый раз новыми, их можно править.

const ROAD_SHADER := "res://data/roads/shaders/road_surface.gdshader"
const PRESETS := ["Одна полоса", "Полоса с бордюрами", "Бордюр и тротуар справа", "Тротуары с двух сторон", "Двусторонняя", "Двусторонняя с тротуарами", "Двусторонняя Faller (шаг 3 ю)"]

const LANE_W := 5.0
const LANE_H := 0.3
const CURB_W := 0.3
const CURB_H := 0.45
const WALK_W := 2.0


## Материал полосы: шейдер дороги с кромочными линиями, срединная линия выключена (односторонняя дорога)
static func lane_material() -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = load(ROAD_SHADER) as Shader
	m.set_shader_parameter("line_enabled", false)
	m.set_shader_parameter("edge_line_enabled", true)
	return m


## Обычный материал зоны: цвет и шероховатость
static func plain_material(color: Color, roughness := 0.9) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = color
	m.roughness = roughness
	return m


static func make_zone(kind: RoadZone.Kind, width: float, height: float, bevel := 0.0) -> RoadZone:
	var z := RoadZone.new()
	z.kind = kind
	z.width = width
	z.height = height
	z.bevel = bevel
	z.uv_tile = Vector2(1.0, 0.0)
	match kind:
		RoadZone.Kind.LANE:
			z.material = lane_material()
		RoadZone.Kind.CURB:
			z.material = plain_material(Color(0.62, 0.62, 0.6))
		RoadZone.Kind.SIDEWALK:
			z.material = plain_material(Color(0.72, 0.7, 0.66), 0.95)
		_:
			z.material = plain_material(Color(0.4, 0.38, 0.34), 1.0)
	return z


## Обочина того же асфальта без разметки (P1): края двусторонней дороги за полосами
static func shoulder(width := 2.0) -> RoadZone:
	var z := make_zone(RoadZone.Kind.SHOULDER, width, LANE_H)
	var m := lane_material()
	m.set_shader_parameter("edge_line_enabled", false)
	z.material = m
	return z


static func lane() -> RoadZone:
	return make_zone(RoadZone.Kind.LANE, LANE_W, LANE_H)


## Полоса двустороннего куска (R3). Левая идёт назад, правая вперёд (правостороннее движение, у левостороннего игра меняет направления).
## Срединная пунктирная линия рисуется по внутреннему краю каждой полосы: левая полоса по своему правому краю (line_pos 1), правая по левому (0),
## половинки встречаются на оси. Кромочная линия только по внешнему краю
static func two_way_lane(left: bool) -> RoadZone:
	var z := make_zone(RoadZone.Kind.LANE, LANE_W, LANE_H)
	z.direction = RoadZone.Direction.BACKWARD if left else RoadZone.Direction.FORWARD
	var m := z.material as ShaderMaterial
	m.set_shader_parameter("line_enabled", true)
	m.set_shader_parameter("line_pos", 1.0 if left else 0.0)
	m.set_shader_parameter("edge_line_left", left)
	m.set_shader_parameter("edge_line_right", not left)
	return z


static func curb() -> RoadZone:
	return make_zone(RoadZone.Kind.CURB, CURB_W, CURB_H, 0.05)


static func sidewalk() -> RoadZone:
	return make_zone(RoadZone.Kind.SIDEWALK, WALK_W, CURB_H)


## Набор зон по названию из PRESETS слева направо
static func preset(name: String) -> Array[RoadZone]:
	var res: Array[RoadZone] = []
	match name:
		"Одна полоса":
			res = [lane()]
		"Полоса с бордюрами":
			res = [curb(), lane(), curb()]
		"Бордюр и тротуар справа":
			res = [curb(), lane(), curb(), sidewalk()]
		"Тротуары с двух сторон":
			res = [sidewalk(), curb(), lane(), curb(), sidewalk()]
		"Двусторонняя":
			res = [curb(), two_way_lane(true), two_way_lane(false), curb()]
		"Двусторонняя Faller (шаг 3 ю)":   # полосы по 3 ю: оси на расстоянии 30 мм, как радиусы 120 и 150 кольца Faller; обочины по 2 ю
			var l := two_way_lane(true)
			var r := two_way_lane(false)
			l.width = 3.0
			r.width = 3.0
			res = [shoulder(), l, r, shoulder()]
		"Двусторонняя с тротуарами":
			res = [sidewalk(), curb(), two_way_lane(true), two_way_lane(false), curb(), sidewalk()]
	return res


## Старый профиль балласта в одну зону-полосу: ширина по профилю, высота по поверхности катания стиля, материал и тайл балласта.
## Пустой профиль даёт пустой список
static func from_profile(style: TrackStyle) -> Array[RoadZone]:
	var res: Array[RoadZone] = []
	if style == null or style.ballast_profile.size() < 2:
		return res
	var lo := INF
	var hi := -INF
	for p in style.ballast_profile:   # ballast_profile это точки Vector2 (x от оси, y от основания)
		lo = minf(lo, p.x)
		hi = maxf(hi, p.x)
	var z := RoadZone.new()
	z.kind = RoadZone.Kind.LANE
	z.width = maxf(hi - lo, 0.02)
	z.height = style.surface_height if style.surface_height > 0.0 else style.ballast_height()
	z.uv_tile = style.ballast_uv_tile
	z.material = style.ballast_material.duplicate(true) if style.ballast_material else lane_material()
	res.append(z)
	return res


## Копия списка зон вместе с материалами: правка копии не трогает оригинал
static func deep_copy(zones: Array[RoadZone]) -> Array[RoadZone]:
	var res: Array[RoadZone] = []
	for z in zones:
		res.append(z.duplicate(true) as RoadZone)
	return res


## Короткая подпись зоны для списка: «Бордюр 0.3 × 0.45»
static func zone_title(z: RoadZone) -> String:
	var names := ["Полоса", "Бордюр", "Тротуар", "Обочина"]
	return "%s %s × %s" % [names[clampi(int(z.kind), 0, names.size() - 1)], _num(z.width), _num(z.height)]


static func _num(v: float) -> String:
	return ("%.2f" % v).rstrip("0").rstrip(".")
