class_name C_PowerDevice extends C_Visual

#####################
## Устройство коммутации (ATTN_10 §10.5.7, D5): основа селектора блоков, реверсора и предохранителя
#####################
## Коробка из примитивов с клеммами на лицевой грани и одной областью управления на слое handles
## (SelectTool при нажатии шлёт `on_lever_pressed`, как у рычага стрелки и ручек пульта).
## Наследник задаёт клеммы (`_build_terminals`), положения (`positions`, `pos_text`) и внутренние связи (`_links_of`).
## Клеммы: DEV_IN принимает один провод (ниже по току), DEV_OUT несколько (выше по току для следующего потребителя).
## Состояние `pos` и наследника лежит в сейве сущности.

const W := 5.0
const H := 1.2
const DEPTH := 3.0

var pos := 0

var _body: StaticBody3D
var _ctl: StaticBody3D
var _knob: MeshInstance3D
var _terms: Dictionary = {}   # key -> PowerTerminal
## Габарит корпуса: у кодового корпуса W, H, DEPTH (ширина растёт у пульта шины), у сцены из конфига по её мешам (PowerScene.bounds)
var _width := W
var _top := H
var _depth := DEPTH
var _body_mesh: MeshInstance3D
var _body_shape: CollisionShape3D


# --- для наследников ---

## Подпись устройства
func title() -> String:
	return "Коммутатор"


## Сколько положений у переключателя (0 если переключателя нет)
func positions() -> int:
	return 2


func pos_text(p: int) -> String:
	return str(p)


## Создать клеммы через `_add_term`
func _build_terminals() -> void:
	pass


## Внутренняя проводимость: клемма -> [{"terminal", "flip", "via"}]
func _links_of(_t: PowerTerminal) -> Array:
	return []


## Дополнительный текст состояния на подписи и во вкладке
func state_text() -> String:
	return pos_text(pos)


## Нажатие на область управления (по умолчанию переключатель: следующее положение)
func activate() -> void:
	var n := positions()
	if n > 0:
		set_pos((pos + 1) % n)


# --- общее ---

func on_added() -> void:
	name = "C_PowerDevice"
	add_to_group(&"power_device")
	_build()
	_collect_meshes()


func _build() -> void:
	var custom := PowerScene.instantiate(scene)
	if custom != null:
		# XX claude-wire W9f: корпус из сцены конфига, габарит по её мешам
		instance = custom
		instance.name = "PowerDevice"
		entity.add_child(instance)
		var b := PowerScene.bounds(instance)
		if b.size != Vector3.ZERO:
			_width = b.size.x
			_top = b.end.y
			_depth = b.size.z
		_body = PowerScene.ensure_body(instance, Global.active_layers(["power"]))
	else:
		instance = Node3D.new()
		instance.name = "PowerDevice"
		entity.add_child(instance)
		_body = StaticBody3D.new()
		_body.name = "Body"
		_body.collision_layer = Global.active_layers(["power"])
		_body.collision_mask = 0
		instance.add_child(_body)
		_body_shape = CollisionShape3D.new()
		var box := BoxShape3D.new()
		box.size = Vector3(W, H, DEPTH)
		_body_shape.shape = box
		_body_shape.position = Vector3(0, H * 0.5, 0)
		_body.add_child(_body_shape)
		_body_mesh = _box(_body, Vector3(W, H, DEPTH), Vector3(0, H * 0.5, 0), Color(0.3, 0.3, 0.34))

	_ctl = StaticBody3D.new()
	_ctl.collision_layer = Global.active_layers(["handles"])
	_ctl.collision_mask = 0
	_ctl.position = PowerScene.local_pos(instance, "Ctl", Vector3(0, _top, -0.5))
	var cs := CollisionShape3D.new()
	var cyl := CylinderShape3D.new()
	cyl.radius = 0.7
	cyl.height = 0.6
	cs.shape = cyl
	cs.position = Vector3(0, 0.3, 0)
	_ctl.add_child(cs)
	instance.add_child(_ctl)
	_knob = MeshInstance3D.new()
	var m := CylinderMesh.new()
	m.top_radius = 0.6
	m.bottom_radius = 0.6
	m.height = 0.5
	_knob.mesh = m
	_knob.position = Vector3(0, 0.25, 0)
	_knob.material_override = StandardMaterial3D.new()
	_ctl.add_child(_knob)

	_build_terminals()
	_refresh()


func _box(parent: Node3D, size: Vector3, p: Vector3, color: Color) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var m := BoxMesh.new()
	m.size = size
	mi.mesh = m
	mi.position = p
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mi.material_override = mat
	parent.add_child(mi)
	return mi


## XX claude-wire W8: вид клемм прибора (TRACK: рельсовая проводка; ACCESSORY: шина 12 В у C_BusSource и клеммника в режиме шины)
var term_kind: PowerTerminal.Kind = PowerTerminal.Kind.TRACK


func _add_term(key: StringName, role: PowerTerminal.Role, x: float) -> PowerTerminal:
	# XX claude-wire W9f: метка Term_<ключ> сцены конфига важнее места по умолчанию
	var t := PowerTerminal.create(instance, entity, term_kind, role, key, PowerScene.local_pos(instance, "Term_" + String(key), Vector3(x, 0.6, _depth * 0.5 + 0.2)))
	t.link_fn = Callable(self, "_links_of")
	_terms[key] = t
	return t


## Сдвинуть клемму по X, когда меняется их число. Клемма на метке сцены конфига стоит на ней и не двигается
func _move_term(t: PowerTerminal, key: StringName, x: float) -> void:
	if t != null and not PowerScene.has_anchor(instance, "Term_" + String(key)):
		t.position.x = x


## Ширина кодового корпуса (пульт шины растёт с числом выводов). У корпуса из сцены конфига ширина своя, не меняется
func _set_body_width(w: float) -> void:
	if _body_mesh == null or _body_shape == null:
		return
	w = maxf(w, W)
	_width = w
	(_body_mesh.mesh as BoxMesh).size = Vector3(w, H, DEPTH)
	(_body_shape.shape as BoxShape3D).size = Vector3(w, H, DEPTH)


func term(key: StringName) -> PowerTerminal:
	return _terms.get(key)


## XX claude-wire W9b: убрать клемму прибора. Из дерева сразу, не только queue_free (иначе список мешей C_Visual видит освобождённую сферу)
func _remove_term(key: StringName) -> void:
	var t: PowerTerminal = _terms.get(key)
	_terms.erase(key)
	if t == null:
		return
	t.collision_layer = 0
	t.remove_from_group(&"power_terminal")
	if t.get_parent() != null:
		t.get_parent().remove_child(t)
	t.queue_free()


## Есть ли провод хотя бы на одной клемме прибора
func _any_wire() -> bool:
	for t: PowerTerminal in _terms.values():
		if t.has_wire():
			return true
	return false


## Вид клемм прибора сменился (рельсы или шина): все клеммы получают вид, цвет обновляется
func _apply_term_kind(k: PowerTerminal.Kind) -> void:
	term_kind = k
	for t: PowerTerminal in _terms.values():
		t.kind = k
		t.set_highlight(false)


func on_select_layer(data: Dictionary) -> void:
	if _body == null:
		return
	_body.collision_layer = Global.active_layers(["ghost"]) if data.get("enabled", false) else Global.active_layers(["power"])


## Призрак стройки не устройство: клеммы выключаем
func on_component_added(type: Script) -> void:
	super(type)
	if type == C_Ghost:
		remove_from_group(&"power_device")
		for t: PowerTerminal in _terms.values():
			t.collision_layer = 0
			t.remove_from_group(&"power_terminal")


func on_lever_pressed(data: Dictionary) -> void:
	if entity.has_comp(C_Ghost) or data.get("collider") != _ctl:
		return
	activate()
	data.consumed = true


func set_pos(p: int) -> void:
	var n := positions()
	if n <= 0:
		return
	p = clampi(p, 0, n - 1)
	if p == pos:
		return
	pos = p
	_changed()


## Состояние изменилось: обновить вид и пересчитать проводку
func _changed() -> void:
	_refresh()
	PGM.request_recalculate()


func sync_terminals() -> void:
	pass


func _refresh() -> void:
	if _knob == null:
		return
	var c := _knob_color()
	var mat := _knob.material_override as StandardMaterial3D
	mat.albedo_color = c
	mat.emission_enabled = true
	mat.emission = c
	mat.emission_energy_multiplier = 0.4
	var n := positions()
	if n > 1:
		_ctl.rotation_degrees.y = -90.0 * pos / float(n - 1) + 45.0


func _knob_color() -> Color:
	return Color(0.8, 0.8, 0.85)


# ------ СЕЙВ ------

func save_data() -> Dictionary:
	return {"pos": pos}


func load_data(d: Dictionary) -> void:
	pos = clampi(int(d.get("pos", 0)), 0, maxi(positions() - 1, 0))
	_refresh()
	PGM.request_recalculate()
