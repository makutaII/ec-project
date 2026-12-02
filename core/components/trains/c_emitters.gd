class_name C_Emitters extends ICapability

###################################
## Дым и пар локо (ATTN_24 §24.13, этап K3)
###################################
## Излучатели из WagonConfig.emitters (EmitterConfig): труба, цилиндровые краны, свисток. Каждый это GPUParticles3D, ребёнок узла-родителя
## (корень сцены модели или anchor_role), частицы в мировых координатах: дым остаётся позади.
## Сила 0..1 по правилу Drive: THROTTLE от напряжения контроллера (C_Engine.power), STARTING от тяги и скорости, ALWAYS.
## Два режима излучения:
##  - непрерывный (chuffs_per_rev = 0): узел излучает сам, сила это amount_ratio;
##  - в такт (chuffs_per_rev > 0): узел не излучает сам, код выпускает порции частиц (emit_particle) каждые 1/N оборота ведущего
##    колеса (C_Bogie.wheel_phase); когда колёса стоят, порции идут по таймеру (холостой ход). На большой скорости порции не чаще
##    max_puffs_per_sec. emit_particle и непрерывное излучение на одном узле несовместимы (Godot очищает частицы), поэтому режим выбирается по конфигу.
## Бюджет: QualityPreset.emitter_scale умножает число частиц (0: излучателей нет), дальность видимости у каждого.
## Инфопанель (вкладка «Вид», блок «Дым и пар»): включить, сила. Состояние пишется в сейв.
## Рабочая копия EmitterConfig у вагона своя: F3 правит её (refresh), «В паспорт» пишет в WagonConfig.emitters.
## Не сделано: свисток по команде, ветер.

class Emit extends RefCounted:
	var cfg: EmitterConfig      # рабочая копия паспортной (F3 правит её)
	var node: GPUParticles3D
	var enabled := true         # включён игроком (инфопанель)
	var gain := 1.0             # множитель силы 0..1 (инфопанель)
	var level := 0.0            # текущая сила 0..1 (сглаженная по cfg.response)
	var last_idx := -1          # выхлоп в такт: номер четверти оборота на прошлом кадре (-1: не было)
	var idle_t := 0.0           # выхлоп в такт: таймер холостых выхлопов

## Из паспорта (EmittersSetting)
var emitter_configs: Array[EmitterConfig] = []
var emits: Array[Emit] = []

var _ghost := false
var _scale := 1.0
var _tv_ref: C_TrainVisual
var _saved: Dictionary = {}      # id(String) -> {enabled, gain}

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
	_apply_saved()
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
	var bogie := get_comp(C_Bogie) as C_Bogie
	if _tv_ref == null:
		_tv_ref = get_comp(C_TrainVisual) as C_TrainVisual
	var near := _tv_ref == null or _tv_ref.detail_near   # дальний ярус (TrainLod): дым и пар гасим
	for e in emits:
		var target := 0.0
		if e.enabled and not _ghost and _scale > 0.0 and near:
			target = minf(level_of(e.cfg, throttle, powered, speed) * e.gain, 1.0)
		e.level = move_toward(e.level, target, delta / maxf(e.cfg.response, 0.01))
		var active := e.level > 0.02
		if e.cfg.chuffs_per_rev > 0:
			_chuff_step(e, active, bogie.wheel_phase() if bogie != null else 0.0, delta)
		else:
			if e.node.emitting != active:
				e.node.emitting = active
			if active:
				e.node.amount_ratio = clampf(e.level, 0.05, 1.0)


## Излучение в такт: выхлоп при каждом переходе через 1/N оборота (в любую сторону), без хода по таймеру
func _chuff_step(e: Emit, active: bool, phase: float, delta: float) -> void:
	if e.node.emitting:
		e.node.emitting = false   # непрерывное излучение выключено: частицы выпускает только код
	var k := e.cfg.chuffs_per_rev
	var idx := int(floor(fposmod(phase + e.cfg.chuff_phase, 1.0) * k)) % k
	var moved := chuffs_between(e.last_idx, idx, k)
	e.last_idx = idx
	if not active:
		e.idle_t = 0.0
		return
	var n := 0
	if float(moved) / maxf(delta, 0.0001) > 0.5:
		# колёса идут: выхлопы по такту, но не чаще предела (на скорости такт сливается в струю)
		n = mini(moved, maxi(1, int(ceil(e.cfg.max_puffs_per_sec * delta))))
		e.idle_t = 0.0
	elif e.cfg.idle_puffs_per_sec > 0.0:
		# колёса стоят: холостые выхлопы по таймеру
		e.idle_t += delta
		if e.idle_t >= 1.0 / e.cfg.idle_puffs_per_sec:
			e.idle_t = 0.0
			n = 1
	for _i in n:
		emit_puff(e.node, e.cfg, e.level, _scale)


## Сколько границ 1/k оборота пройдено между кадрами: last_idx и idx номера четвертей (0..k-1), в любую сторону, через круг.
## last < 0: предыдущего кадра нет, выхлопа нет
static func chuffs_between(last_idx: int, idx: int, k: int) -> int:
	if last_idx < 0 or k <= 0:
		return 0
	var d := idx - last_idx
	if d > k / 2:
		d -= k
	elif d < -(k / 2):
		d += k
	return absi(d)


## Один выхлоп: порция частиц по конусу вокруг направления. strength 0..1 (сила излучателя)
static func emit_puff(node: GPUParticles3D, cfg: EmitterConfig, strength: float, scale: float) -> void:
	var count := maxi(int(round(cfg.puff_count * scale * lerpf(0.5, 1.2, strength))), 1)
	var gt := node.global_transform
	var dir := cfg.direction.normalized() if cfg.direction.length() > 0.001 else Vector3.UP
	var side := dir.cross(Vector3.RIGHT if absf(dir.dot(Vector3.RIGHT)) < 0.9 else Vector3.UP).normalized()
	var spread := deg_to_rad(cfg.spread_deg)
	var lo := minf(cfg.speed_min, cfg.speed_max)
	var hi := maxf(cfg.speed_min, cfg.speed_max)
	for _i in count:
		var d := dir.rotated(side, randf() * spread).rotated(dir, randf() * TAU)
		var v := d * randf_range(lo, hi) * lerpf(0.6, 1.0, strength)
		node.emit_particle(Transform3D(Basis.IDENTITY, gt.origin), gt.basis * v, Color.WHITE, Color(0.0, 0.0, 0.0, 0.0),
				GPUParticles3D.EMIT_FLAG_POSITION | GPUParticles3D.EMIT_FLAG_VELOCITY)


## Применяет рабочую копию EmitterConfig i к узлу (после правки в F3)
func refresh(i: int) -> void:
	if i < 0 or i >= emits.size():
		return
	var e := emits[i]
	apply_config(e.node, e.cfg, _scale)
	e.last_idx = -1


func _on_quality_changed(_id: StringName) -> void:
	_scale = _quality_scale()
	for e in emits:
		apply_config(e.node, e.cfg, _scale)


func _quality_scale() -> float:
	if not is_instance_valid(GFX):
		return 1.0
	var q: QualityPreset = GFX.get_quality()
	return 1.0 if q == null else q.emitter_scale


# ==========================================
# Инфопанель
# ==========================================

## Строки для инфопанели: id, title, enabled, gain, level, chuff (в такт), culled (качество 0)
func get_list() -> Array[Dictionary]:
	var res: Array[Dictionary] = []
	for e in emits:
		res.append({"id": e.cfg.id, "title": e.cfg.title, "enabled": e.enabled, "gain": e.gain, "level": e.level,
				"chuff": e.cfg.chuffs_per_rev > 0, "culled": _scale <= 0.0})
	return res


func on_emitter_set(data: Dictionary) -> void:
	set_enabled(data.get("id", &""), float(data.get("state", 1.0)) > 0.5)


func on_emitter_gain(data: Dictionary) -> void:
	set_gain(data.get("id", &""), float(data.get("gain", 1.0)))


func set_enabled(id: StringName, on: bool) -> void:
	var e := _find(id)
	if e != null:
		e.enabled = on


## Множитель силы 0..1
func set_gain(id: StringName, gain: float) -> void:
	var e := _find(id)
	if e != null:
		e.gain = clampf(gain, 0.0, 1.0)


func _find(id: StringName) -> Emit:
	for e in emits:
		if e.cfg.id == StringName(id):
			return e
	return null


# ==========================================
# SAVE / LOAD
# ==========================================

func save_data() -> Dictionary:
	var d := {}
	for e in emits:
		d[String(e.cfg.id)] = {"enabled": e.enabled, "gain": e.gain}
	return {
		'comp_path': get_script().resource_path,
		'comp_name': get_script().resource_path.get_file().get_basename(),
		'emit': d,
	}


## SaveManager зовёт после add_child, то есть после on_entity_ready: применяем сразу
func load_data(data: Dictionary) -> void:
	_saved = data.get('emit', {})
	_apply_saved()


func _apply_saved() -> void:
	for key in _saved.keys():
		var e := _find(StringName(key))
		if e == null:
			continue
		var s: Dictionary = _saved[key]
		e.enabled = bool(s.get("enabled", e.enabled))
		e.gain = clampf(float(s.get("gain", e.gain)), 0.0, 1.0)


# ==========================================
# Правила и узел
# ==========================================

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


## Сколько частиц держит узел: в такт нужно хватить на выхлопы за время жизни (порция x частота x жизнь)
static func pool_size(cfg: EmitterConfig) -> int:
	if cfg.chuffs_per_rev > 0:
		return maxi(cfg.amount, int(ceil(cfg.puff_count * cfg.max_puffs_per_sec * cfg.lifetime)))
	return cfg.amount


## Числа конфига в узел: при создании и когда их правят в F3
static func apply_config(p: GPUParticles3D, cfg: EmitterConfig, scale: float) -> void:
	p.position = cfg.position
	p.amount = maxi(int(round(pool_size(cfg) * scale)), 1)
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
	# Размер: от size_start к size_end (кривая множит scale), клуб может расти и сужаться
	var big := maxf(maxf(cfg.size_start, cfg.size_end), 0.001)
	m.scale_min = big * 0.8
	m.scale_max = big * 1.2
	var curve := Curve.new()
	curve.add_point(Vector2(0.0, clampf(cfg.size_start / big, 0.0, 1.0)))
	curve.add_point(Vector2(1.0, clampf(cfg.size_end / big, 0.0, 1.0)))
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
