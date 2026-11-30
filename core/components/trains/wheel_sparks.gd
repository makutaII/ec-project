class_name WheelSparks extends RefCounted

###################################
## Искры из-под буксующего колеса (паровоз: этап K1b, быстрый вариант)
###################################
## Одна GPUParticles3D на колёсную пару, создаётся лениво при первой заметной пробуксовке и живёт ребёнком узла тележки
## (не колеса: колесо вращается). Точки излучения: два рельса (±rail_x) на уровне головки, поэтому искры идут из-под обоих колёс пары.
## Эмиттер ставится по данным колеса (положение узла и радиус круга катания), для моделей из .glb ничего особого не нужно:
## ModelRig уже отдаёт wheel_node, radius и родителя (узел unit_<n>). Колея берётся у трака под тележкой (TrackStyle.rail_x).
## Частицы в мировых координатах (local_coords = false): искры остаются на рельсе, пока состав едет дальше.
## Числа (количество, скорость, высота, размер...) это SparkTuning вагона: по умолчанию значения ресурса, правятся в F3.
## Процессные материалы общие: один на колею и набор чисел, материал отрисовки на размер.

## Колея по умолчанию (половина), если у трака нет стиля: обычный стиль рельсов
const DEFAULT_RAIL_X := 0.875
## Базовый HDR-цвет в начале жизни (множится на SparkTuning.brightness) и цвет к концу (альфа 0: затухание)
const COLOR_HOT := Color(4.0, 2.4, 0.9, 1.0)
const COLOR_END := Color(1.0, 0.3, 0.05, 0.0)
## Сколько материалов держим в кэше: при подборе чисел ползунком F3 набегает много вариантов
const CACHE_MAX := 64

static var _quads := {}       # размер (тысячные доли) -> QuadMesh
static var _materials := {}   # колея и числа -> ParticleProcessMaterial
static var _default: SparkTuning


## Включает, гасит и ориентирует искры колеса. wheel: словарь колеса из C_TrainVisual (wheel_node, radius), value: пробуксовка 0..1,
## forward: знак хода колеса (+1 вперёд, искры летят назад), rail_x: половина колеи для нового эмиттера, t: числа (null: по умолчанию)
static func update(wheel: Dictionary, value: float, forward: float, rail_x: float, t: SparkTuning = null) -> void:
	if t == null:
		t = _default_tuning()
	if value < t.threshold:
		var old: Variant = wheel.get("sparks")
		if is_instance_valid(old) and (old as GPUParticles3D).emitting:
			(old as GPUParticles3D).emitting = false
		return
	var em := _emitter(wheel, rail_x, t)
	if em == null:
		return
	var node := wheel.wheel_node as Node3D
	em.position = node.position + Vector3(0.0, -float(wheel.get("radius", 0.5)), 0.0)   # точка касания рельса
	em.rotation.y = 0.0 if forward >= 0.0 else PI
	em.amount_ratio = clampf(remap(value, t.threshold, 1.0, 0.25, 1.0), 0.25, 1.0)
	if not em.emitting:
		em.emitting = true


## Применяет числа к эмиттеру (при создании и когда их правят в F3)
static func configure(em: GPUParticles3D, rail_x: float, t: SparkTuning) -> void:
	em.amount = maxi(t.amount, 1)
	em.lifetime = maxf(t.lifetime, 0.01)
	em.draw_pass_1 = _get_quad(t.size)
	em.process_material = _get_material(rail_x, t)
	em.visibility_range_end = t.visible_range


static func _default_tuning() -> SparkTuning:
	if _default == null:
		_default = SparkTuning.new()
	return _default


static func _emitter(wheel: Dictionary, rail_x: float, t: SparkTuning) -> GPUParticles3D:
	var old: Variant = wheel.get("sparks")
	if is_instance_valid(old):
		return old as GPUParticles3D
	var node: Variant = wheel.get("wheel_node")
	if not is_instance_valid(node) or (node as Node).get_parent() == null:
		return null
	var em := GPUParticles3D.new()
	em.name = "WheelSparks"
	em.emitting = false
	em.local_coords = false
	em.visibility_aabb = AABB(Vector3(-12.0, -3.0, -12.0), Vector3(24.0, 8.0, 24.0))   # частицы в мире: рамка с запасом
	em.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	configure(em, rail_x, t)
	(node as Node).get_parent().add_child(em)
	wheel["sparks"] = em
	return em


static func _get_quad(size: float) -> QuadMesh:
	var key := int(round(size * 1000.0))
	if _quads.has(key):
		return _quads[key]
	var q := QuadMesh.new()
	q.size = Vector2(size, size)
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	m.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	m.billboard_keep_scale = true
	m.vertex_color_use_as_albedo = true
	q.material = m
	if _quads.size() >= CACHE_MAX:
		_quads.clear()
	_quads[key] = q
	return q


## Процессный материал на колею и числа: точки излучения на двух рельсах
static func _get_material(rail_x: float, t: SparkTuning) -> ParticleProcessMaterial:
	var key := "%d|%.3f|%.3f|%.3f|%.1f|%.2f|%.2f" % [int(round(rail_x * 1000.0)), t.speed_min, t.speed_max, t.height, t.spread_deg, t.gravity, t.brightness]
	if _materials.has(key):
		return _materials[key]
	var m := ParticleProcessMaterial.new()
	var img := Image.create_empty(2, 1, false, Image.FORMAT_RGBF)
	img.set_pixel(0, 0, Color(-rail_x, 0.0, 0.0))
	img.set_pixel(1, 0, Color(rail_x, 0.0, 0.0))
	m.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_POINTS
	m.emission_point_texture = ImageTexture.create_from_image(img)
	m.emission_point_count = 2
	m.direction = Vector3(0.0, t.height, 1.0).normalized()   # +Z узла: назад по ходу (нос в -Z), эмиттер разворачивается на ход назад
	m.spread = t.spread_deg
	m.initial_velocity_min = minf(t.speed_min, t.speed_max)
	m.initial_velocity_max = maxf(t.speed_min, t.speed_max)
	m.gravity = Vector3(0.0, -t.gravity, 0.0)
	m.scale_min = 0.6
	m.scale_max = 1.4
	m.color = Color(COLOR_HOT.r * t.brightness, COLOR_HOT.g * t.brightness, COLOR_HOT.b * t.brightness, 1.0)
	var g := Gradient.new()
	g.set_color(0, Color(1.0, 1.0, 1.0, 1.0))
	g.set_color(1, COLOR_END)
	var gt := GradientTexture1D.new()
	gt.gradient = g
	m.color_ramp = gt
	if _materials.size() >= CACHE_MAX:
		_materials.clear()
	_materials[key] = m
	return m
