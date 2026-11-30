class_name WheelSparks extends RefCounted

###################################
## Искры из-под буксующего колеса (паровоз: этап K1b, быстрый вариант)
###################################
## Одна GPUParticles3D на колёсную пару, создаётся лениво при первой заметной пробуксовке и живёт ребёнком узла тележки
## (не колеса: колесо вращается). Точки излучения: два рельса (±rail_x) на уровне головки, поэтому искры идут из-под обоих колёс пары.
## Эмиттер ставится по данным колеса (положение узла и радиус круга катания), для моделей из .glb ничего особого не нужно:
## ModelRig уже отдаёт wheel_node, radius и родителя (узел unit_<n>). Колея берётся у трака под тележкой (TrackStyle.rail_x).
## Частицы в мировых координатах (local_coords = false): искры остаются на рельсе, пока состав едет дальше.
## Материалы общие: один процессный материал на колею и один материал отрисовки на всю игру.
## Числа ниже подбираются на глаз в редакторе (размер и дальность зависят от масштаба сцены).

## Порог пробуксовки (0..1, slip_normalized из C_Bogie), с которого идут искры
const THRESHOLD := 0.15
## Частиц на эмиттер при полной пробуксовке и время жизни искры, с
const AMOUNT := 12
const LIFETIME := 0.45
## Размер искры (сторона квадрата), ед.
const SIZE := 0.08
## Дальше от камеры искры не рисуются (visibility_range_end), ед.
const VISIBLE_RANGE := 120.0
## Колея по умолчанию (половина), если у трака нет стиля: обычный стиль рельсов
const DEFAULT_RAIL_X := 0.875
## Скорость вылета, ед/с. Искры летят назад по ходу и вверх
const SPEED_MIN := 8.0
const SPEED_MAX := 12.0
## Яркость в начале жизни (HDR, для glow) и цвет к концу (альфа 0: затухание)
const COLOR_HOT := Color(4.0, 2.4, 0.9, 1.0)
const COLOR_END := Color(1.0, 0.3, 0.05, 0.0)

static var _quad: QuadMesh
static var _materials := {}   # колея (тысячные доли) -> ParticleProcessMaterial


## Включает, гасит и ориентирует искры колеса. wheel: словарь колеса из C_TrainVisual (wheel_node, radius), value: пробуксовка 0..1,
## forward: знак хода колеса (+1 вперёд, искры летят назад), rail_x: половина колеи для нового эмиттера
static func update(wheel: Dictionary, value: float, forward: float, rail_x: float) -> void:
	if value < THRESHOLD:
		var old: Variant = wheel.get("sparks")
		if is_instance_valid(old) and (old as GPUParticles3D).emitting:
			(old as GPUParticles3D).emitting = false
		return
	var em := _emitter(wheel, rail_x)
	if em == null:
		return
	var node := wheel.wheel_node as Node3D
	em.position = node.position + Vector3(0.0, -float(wheel.get("radius", 0.5)), 0.0)   # точка касания рельса
	em.rotation.y = 0.0 if forward >= 0.0 else PI
	em.amount_ratio = clampf(remap(value, THRESHOLD, 1.0, 0.25, 1.0), 0.25, 1.0)
	if not em.emitting:
		em.emitting = true


static func _emitter(wheel: Dictionary, rail_x: float) -> GPUParticles3D:
	var old: Variant = wheel.get("sparks")
	if is_instance_valid(old):
		return old as GPUParticles3D
	var node: Variant = wheel.get("wheel_node")
	if not is_instance_valid(node) or (node as Node).get_parent() == null:
		return null
	var em := GPUParticles3D.new()
	em.name = "WheelSparks"
	em.emitting = false
	em.amount = AMOUNT
	em.lifetime = LIFETIME
	em.local_coords = false
	em.draw_pass_1 = _get_quad()
	em.process_material = _get_material(rail_x)
	em.visibility_aabb = AABB(Vector3(-12.0, -3.0, -12.0), Vector3(24.0, 8.0, 24.0))   # частицы в мире: рамка с запасом
	em.visibility_range_end = VISIBLE_RANGE
	em.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	(node as Node).get_parent().add_child(em)
	wheel["sparks"] = em
	return em


static func _get_quad() -> QuadMesh:
	if _quad == null:
		_quad = QuadMesh.new()
		_quad.size = Vector2(SIZE, SIZE)
		var m := StandardMaterial3D.new()
		m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		m.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
		m.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
		m.billboard_keep_scale = true
		m.vertex_color_use_as_albedo = true
		_quad.material = m
	return _quad


## Процессный материал на колею: точки излучения на двух рельсах
static func _get_material(rail_x: float) -> ParticleProcessMaterial:
	var key := int(round(rail_x * 1000.0))
	if _materials.has(key):
		return _materials[key]
	var m := ParticleProcessMaterial.new()
	var img := Image.create_empty(2, 1, false, Image.FORMAT_RGBF)
	img.set_pixel(0, 0, Color(-rail_x, 0.0, 0.0))
	img.set_pixel(1, 0, Color(rail_x, 0.0, 0.0))
	m.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_POINTS
	m.emission_point_texture = ImageTexture.create_from_image(img)
	m.emission_point_count = 2
	m.direction = Vector3(0.0, 0.7, 1.0)   # +Z узла: назад по ходу (нос в -Z), эмиттер разворачивается на ход назад
	m.spread = 25.0
	m.initial_velocity_min = SPEED_MIN
	m.initial_velocity_max = SPEED_MAX
	m.gravity = Vector3(0.0, -9.8, 0.0)
	m.scale_min = 0.6
	m.scale_max = 1.4
	m.color = COLOR_HOT
	var g := Gradient.new()
	g.set_color(0, Color(1.0, 1.0, 1.0, 1.0))
	g.set_color(1, COLOR_END)
	var gt := GradientTexture1D.new()
	gt.gradient = g
	m.color_ramp = gt
	_materials[key] = m
	return m
