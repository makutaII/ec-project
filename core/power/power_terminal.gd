class_name PowerTerminal extends Area3D

#####################
## Клемма (ATTN_10 §10.5.7, D4)
#####################
## Точка подключения провода на корпусе пульта или у клипа. Область на слое `power` (ловит луч мыши),
## маленький меш для вида. Клемма принимает любое число проводов (параллельная разводка, W9d).
## Роль задаёт направление в расчёте: источник (SRC, DEV_OUT) отдаёт, потребитель (SINK, DEV_IN) берёт, но на то, что соединять, она не влияет.
## Устройства коммутации (D5) задают `link_fn`: какие клеммы устройства соединены внутри и с какой чётностью.

## XX claude-car CS4f: ROAD это связь навесов сегмента дороги с контроллером (фиолетовый провод), добавлен в конец, чтобы номера прежних видов не менялись
enum Kind { TRACK, SUPPLY, ACCESSORY, SIGNAL, ROAD }
enum Role { SRC, SINK, DEV_IN, DEV_OUT }

const RADIUS := 0.45

var kind: Kind = Kind.TRACK
## XX claude-wire W8b: уровень на выходе вида SIGNAL (датчик занят, кнопка нажата, геркон замкнут). Читают входы C_SignalTerminal на лету
var level := false
## XX claude-wire W9b: напряжение, которое отдаёт этот вывод-источник (Callable без аргументов, В). Пусто: считает PGM по виду. Задают пульты шины, у каждого вывода своё
var volts_fn := Callable()
var role: Role = Role.SRC
## +1 или -1: маркировка клеммы (цвет), на расчёт не влияет: чётность меняет «скрутка» провода
var polarity := 1
## Метка вывода источника (у SRC), иначе 0
var output_label := 0
## Стабильный ключ клеммы внутри хозяина: "out_1", "clip", "in_a"
var key: StringName = &""
## Сущность-хозяин
var host: Entity
## Провода на клемме (C_Wire), любое число (W9d: раньше клемма ниже по току принимала один)
var wires: Array = []
## Внутренняя проводимость устройства: Callable(terminal) -> Array[{"terminal": PowerTerminal, "flip": bool}]
var link_fn: Callable = Callable()

var _mesh: MeshInstance3D


static func create(parent: Node3D, owner_entity: Entity, term_kind: Kind, term_role: Role, term_key: StringName, local_pos: Vector3, term_polarity := 1) -> PowerTerminal:
	var t := PowerTerminal.new()
	t.name = "Terminal_" + String(term_key)
	t.kind = term_kind
	t.role = term_role
	t.key = term_key
	t.host = owner_entity
	t.polarity = term_polarity
	t.position = local_pos
	t.collision_layer = Global.active_layers(["power"])
	t.collision_mask = 0
	t.monitoring = false
	var shape := CollisionShape3D.new()
	var sph := SphereShape3D.new()
	sph.radius = RADIUS
	shape.shape = sph
	t.add_child(shape)
	t._mesh = MeshInstance3D.new()
	var m := SphereMesh.new()
	m.radius = RADIUS * 0.7
	m.height = RADIUS * 1.4
	t._mesh.mesh = m
	t.add_child(t._mesh)
	t.set_highlight(false)
	t.add_to_group(&"power_terminal")
	parent.add_child(t)
	return t


func _ready() -> void:
	PGM.terminals_visibility_changed.connect(_on_terminals_visibility_changed)
	PGM.rules_changed.connect(refresh_shown)   # XX claude-wire W10s: правила без проводки прячут и клеммы приборов
	refresh_shown()


## XX claude-wire W9e, W9f: показана ли клемма. Опция «Клеммы» боковой панели (PGM.terminals_visible) скрывает клеммы на объектах сети:
## клипы на траках, дороги, дома, фонари и прочих потребителей. Клеммы приборов (пульты, контроллеры, контакторы, селекторы, клеммники)
## видны всегда: это обслуживание сети. Скрытую клемму нельзя взять мышью
func is_shown() -> bool:
	if not PGM.wiring_enabled:
		return false   # XX claude-wire W10s: проводки нет («Простая»), клемм нет совсем
	return PGM.terminals_visible or _is_device_terminal()


func _is_device_terminal() -> bool:
	return host != null and (host.has_comp(C_PowerSource) or host.has_comp(C_PowerDevice))


func refresh_shown() -> void:
	if _mesh != null:
		_mesh.visible = is_shown()


func _on_terminals_visibility_changed(_on: bool) -> void:
	refresh_shown()


## XX claude-wire W10c: почему потребитель не питается из-за смешения сетей («чужая сеть»), пусто если смешения нет. Ставит PGM._update_mix
var mix_reason := ""


func is_upstream() -> bool:
	return role == Role.SRC or role == Role.DEV_OUT


## Нет ли на клемме провода, мешающего автопроводке (источник «свободен» всегда). Ручное соединение это не проверяет: клемма принимает любое число проводов
func is_free() -> bool:
	_prune()
	return is_upstream() or wires.is_empty()


func _prune() -> void:
	wires = wires.filter(func(w): return is_instance_valid(w))


func add_wire(w: Object) -> void:
	_prune()
	if not wires.has(w):
		wires.append(w)


func remove_wire(w: Object) -> void:
	wires.erase(w)


func has_wire() -> bool:
	_prune()
	return not wires.is_empty()


## Перемычка шины: два вывода шины аксессуаров (SRC, ACCESSORY) разных приборов: расчёт объединяет их в одну цепь, мощность складывается
static func is_bus_tie(a: PowerTerminal, b: PowerTerminal) -> bool:
	return a != null and b != null and a != b and a.kind == Kind.ACCESSORY and b.kind == Kind.ACCESSORY \
			and a.role == Role.SRC and b.role == Role.SRC and not (a.host != null and a.host == b.host)


## Можно ли соединить две клеммы по правилам электрики партии (DCSRules.connect_policy, W10r). Две разные клеммы всегда; при FREE
## («Реалистичная») любого вида и роли, занятые тоже (параллельная разводка), в том числе клеммы одного прибора; при STRICT
## («Стандарт», «Простая») только одного вида: острова разных типов не соединяются. Что получится при смешении, решает расчёт
## (политика смешения, ATTN_23 §23.12)
static func can_connect(a: PowerTerminal, b: PowerTerminal) -> bool:
	if a == null or b == null or a == b:
		return false
	return PGM.rules.connect_policy == DCSRules.ConnectPolicy.FREE or a.kind == b.kind


## Соединение недопустимо по правилам, хотя провод уже есть (пришёл из сейва или пресет сменили): клеммы разных видов при STRICT
static func link_illegal(a: PowerTerminal, b: PowerTerminal) -> bool:
	return a != null and b != null and a != b and PGM.rules.connect_policy == DCSRules.ConnectPolicy.STRICT and a.kind != b.kind


## Причина отказа для подсказки игроку, пусто если можно
static func refuse_reason(a: PowerTerminal, b: PowerTerminal) -> String:
	if a == null or b == null or a == b:
		return "нужна вторая клемма"
	if not can_connect(a, b):
		if DCSPresets.TITLES.has(PGM.rules.preset):
			return "по правилам «%s» нельзя соединять клеммы разных сетей" % String(DCSPresets.TITLES[PGM.rules.preset])
		return "по текущим правилам нельзя соединять клеммы разных сетей"
	return ""


## Внутренние связи клеммы через устройство: [{"terminal", "flip"}]
func links() -> Array:
	if link_fn.is_valid():
		return link_fn.call(self)
	return []


func set_highlight(on: bool) -> void:
	if _mesh == null:
		return
	var mat := StandardMaterial3D.new()
	var base := Color(0.9, 0.15, 0.1) if polarity > 0 else Color(0.1, 0.1, 0.1)
	if kind == Kind.ACCESSORY:   # XX claude-wire W8: шина 12 В отличается от рельсовой проводки
		base = Color(0.2, 0.5, 1.0)
	if kind == Kind.ROAD:   # XX claude-car CS4f: красный, чёрный, синий и зелёный заняты, связь с контроллером фиолетовая
		base = Color(0.62, 0.28, 0.88)
	if role == Role.DEV_IN:   # XX claude-wire W9b: вход зелёный у всех устройств со входом, конечные потребители не в счёт
		base = Color(0.15, 0.75, 0.25)
	mat.albedo_color = Color(1.0, 0.85, 0.2) if on else base
	mat.emission_enabled = on
	mat.emission = Color(1.0, 0.85, 0.2)
	_mesh.material_override = mat


func world_pos() -> Vector3:
	return global_position
