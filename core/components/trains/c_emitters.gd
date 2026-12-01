class_name C_Emitters extends ICapability

###################################
## Дым и пар локо (ATTN_24 §24.13, этап K3, быстрый вариант)
###################################
## Излучатели из WagonConfig.emitters (EmitterConfig): труба, цилиндровые краны, свисток. Каждый это GPUParticles3D, ребёнок узла-родителя
## (корень сцены модели или anchor_role), частицы в мировых координатах: дым остаётся позади.
## Сила 0..1 по правилу Drive: THROTTLE от напряжения контроллера (C_Engine.power), STARTING от тяги и скорости, ALWAYS.
## Бюджет: QualityPreset.emitter_scale умножает число частиц (0: излучателей нет), дальность видимости visibility_range_end у каждого.
## Рабочая копия EmitterConfig у вагона своя: F3 правит её (refresh), «В паспорт» пишет в WagonConfig.emitters.
## Не сделано (следующий шаг): выхлопы в такт колеса (4 за оборот, C_Bogie.wheel_phase), свисток по команде, ветер.

class Emit extends RefCounted:
	var cfg: EmitterConfig      # рабочая копия паспортной (F3 правит её)
	var node: GPUParticles3D
	var level := 0.0            # текущая сила 0..1 (сглаженная по cfg.response)

## Из паспорта (EmittersSetting)
var emitter_configs: Array[EmitterConfig] = []
var emits: Array[Emit] = []

var _ghost := false
var _scale := 1.0

static var _quad: QuadMesh


func on_entity_ready() -> void:
	var vis := get_comp(C_Visual) as C_Visual
	if vis == null or vis.instance == null:
		return
	_ghost = has_comp(C_Ghost)
	_scale = _quality_scale()
	if is_instance_valid(GFX) and not GFX.quality_changed.is_connected(_on_quality_changed):
		GFX.quality_changed.connect(_on_quality_changed)
	for c in emitter_configs:
		if c == null:
			continue
		var e := Emit.new()
		e.cfg = c.duplicate() as EmitterConfig
		var parent: Node3D = vis.instance
		if e.cfg.anchor_role != &"":
			parent = vis.parts.find_one(e.cfg.anchor_role, e.cfg.anchor_aliases, &"Node3D", null, str(entity.name)) as Node3D
		if parent == null:
			push_warning("[C_Emitters] %s: излучатель '%s': узла-родителя '%s' нет в модели" % [entity.name, e.cfg.id, e.cfg.anchor_role])
			continue
		e.node = make_node(e.cfg, _scale)
		parent.add_child(e.node)
		emits.append(e)
	set_physics_process(not emits.is_empty())


func on_removed() -> void:
	if is_instance_valid(GFX) and GFX.quality_changed.is_connected(_on_quality_changed):
		GFX.quality_changed.disconnect(_on_quality_changed)


func on_component_added(type: Script) -> void:
	if type == C_Ghost:
		_ghost = true


func on_component_removed(type: Script) -> void:
	if type == C_Ghost:
		_ghost = false


func _physics_process(delta: float) -> void:
	var eng := get_comp(C_Engine) as C_Engine
	var chs := get_comp(C_Chassis) as C_Chassis
	var volt := absf(float(eng.power.voltage)) if eng != null else 0.0
	var powered := eng != null and chs != null and chs.is_on_rails and volt > 0.0
	var throttle := clampf(volt / 100.0, 0.0, 1.0)
	var speed := absf(chs.current_speed) if chs != null else 0.0
	for e in emits:
		var target := 0.0 if (_ghost or _scale <= 0.0) else level_of(e.cfg, throttle, powered, speed)
		e.level = move_toward(e.level, target, delta / maxf(e.cfg.response, 0.01))
		var on := e.level > 0.02
		if e.node.emitting != on:
			e.node.emitting = on
		if on:
			e.node.amount_ratio = clampf(e.level, 0.05, 1.0)


## Применяет рабочую копию EmitterConfig i к узлу (после правки в F3)
func refresh(i: int) -> void:
	if i < 0 or i >= emits.size():
		return
	var e := emits[i]
	apply_config(e.node, e.cfg, _scale)


func _on_quality_changed(_id: StringName) -> void:
	_scale = _quality_scale()
	for e in emits:
		apply_config(e.node, e.cfg, _scale)


func _quality_scale() -> float:
	if not is_instance_valid(GFX):
		return 1.0
	var q: QualityPreset = GFX.get_quality()
	return 1.0 if q == null else q.emitter_scale


## Сила излучателя 0..1: throttle (0..1, модуль напряжения / 100), powered (локо запитано на рельсах), speed (модуль, юнит/с)
static func level_of(cfg: EmitterConfig, throttle: float, powered: bool, speed: float) -> float:
	match cfg.drive:
		EmitterConfig.Drive.ALWAYS:
			return 1.0
		EmitterConfig.Drive.STARTING:
			if not powered or throttle < 0.02 or cfg.speed_cutoff <= 0.0 or speed >= cfg.speed_cutoff:
				return 0.0
			return clampf(1.0 - speed / cfg.speed_cutoff, 0.0, 1.0) * minf(1.0, throttle * 4.0)
	# THROTTLE
	if not powered:
		return 0.0
	return lerpf(cfg.idle, 1.0, throttle)


## Узел излучателя по конфигу (без родителя). scale: QualityPreset.emitter_scale
static func make_node(cfg: EmitterConfig, scale: float) -> GPUParticles3D:
	var p := GPUParticles3D.new()
	p.name = "Emitter_" + String(cfg.id)
	p.emitting = false
	p.local_coords = false
	p.draw_order = GPUParticles3D.DRAW_ORDER_VIEW_DEPTH
	p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	p.visibility_aabb = AABB(Vector3(-20.0, -10.0, -20.0), Vector3(40.0, 40.0, 40.0))   # частицы в мире: рамка с запасом
	p.draw_pass_1 = _get_quad()
	apply_config(p, cfg, scale)
	return p


## Числа конфига в узел: при создании и когда их правят в F3
static func apply_config(p: GPUParticles3D, cfg: EmitterConfig, scale: float) -> void:
	p.position = cfg.position
	p.amount = maxi(int(round(cfg.amount * scale)), 1)
	p.lifetime = maxf(cfg.lifetime, 0.05)
	p.visibility_range_end = cfg.visible_range
	p.visible = scale > 0.0
	p.process_material = _make_material(cfg)


static func _make_material(cfg: EmitterConfig) -> ParticleProcessMaterial:
	var m := ParticleProcessMaterial.new()
	m.direction = cfg.direction.normalized() if cfg.direction.length() > 0.001 else Vector3.UP
	m.spread = cfg.spread_deg
	m.initial_velocity_min = minf(cfg.speed_min, cfg.speed_max)
	m.initial_velocity_max = maxf(cfg.speed_min, cfg.speed_max)
	m.gravity = Vector3(0.0, cfg.rise, 0.0)
	m.damping_min = cfg.damping
	m.damping_max = cfg.damping
	m.angle_min = 0.0
	m.angle_max = 360.0
	# Размер: от size_start к size_end (кривая множит scale)
	var size_end := maxf(cfg.size_end, 0.001)
	m.scale_min = size_end * 0.8
	m.scale_max = size_end * 1.2
	var curve := Curve.new()
	curve.add_point(Vector2(0.0, clampf(cfg.size_start / size_end, 0.0, 1.0)))
	curve.add_point(Vector2(1.0, 1.0))
	var ct := CurveTexture.new()
	ct.curve = curve
	m.scale_curve = ct
	# Прозрачность: быстро проявляется, медленно тает
	var g := Gradient.new()
	g.offsets = PackedFloat32Array([0.0, 0.12, 1.0])
	g.colors = PackedColorArray([Color(1.0, 1.0, 1.0, 0.0), Color(1.0, 1.0, 1.0, 1.0), Color(1.0, 1.0, 1.0, 0.0)])
	var gt := GradientTexture1D.new()
	gt.gradient = g
	m.color_ramp = gt
	m.color = cfg.color
	return m


## Квадрат 1x1 с мягким круглым пятном: клуб, а не квадрат
static func _get_quad() -> QuadMesh:
	if _quad == null:
		_quad = QuadMesh.new()
		_quad.size = Vector2.ONE
		var soft := Gradient.new()
		soft.offsets = PackedFloat32Array([0.0, 1.0])
		soft.colors = PackedColorArray([Color(1.0, 1.0, 1.0, 1.0), Color(1.0, 1.0, 1.0, 0.0)])
		var tex := GradientTexture2D.new()
		tex.gradient = soft
		tex.fill = GradientTexture2D.FILL_RADIAL
		tex.fill_from = Vector2(0.5, 0.5)
		tex.fill_to = Vector2(1.0, 0.5)
		tex.width = 64
		tex.height = 64
		var mat := StandardMaterial3D.new()
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		mat.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
		mat.billboard_keep_scale = true
		mat.vertex_color_use_as_albedo = true
		mat.albedo_texture = tex
		_quad.material = mat
	return _quad
