class_name C_BusSource extends C_PowerDevice

# XX claude-wire W8 (новый файл), W9b: независимые выводы
#####################
## Пульт аксессуаров шины 12 В на столе (ATTN_23 §23.9, W8; §23.11, W9a, W9b)
#####################
## Пульт шины: несколько выводов (клеммы ACCESSORY, SRC), у каждого свой включатель и свой предел тока. Выводы независимы: включение одного не трогает другие.
## Пульты на столе питают независимые цепи; выводы разных пультов можно соединить перемычкой шины (провод между двумя выводами), тогда мощность цепи складывается.
## Правило «физическая проводка обязательна» выключено: шина общая, все выводы всех пультов объединены (PGM._sync_bus_from_pults): включена, пока включён хоть
## один вывод, предел тока это сумма пределов включённых выводов. Правило включено: потребитель с клеммой питается по проводам от своих выводов.
## Ручка вывода: включить или выключить; красная после срабатывания защиты по току, нажатие сбрасывает защиту цепи. Зелёная лампа «Сеть» по образцу пульта рельсов
## (сеть 230 В виртуальная): состояние сети, нагрузка сети с шиной и нагрузка шины к её пределу. Автомат встроен: перегрузка отключает цепь.
## Стоит на плите и на нижней полке, как другие блоки (C_MountDraggable).

const MIN_OUTPUTS := 1
## Восемь выводов, как A1 до A8 у Faller Traffic-Control (161651): общий плюс и восемь отдельно коммутируемых выводов
const MAX_OUTPUTS := 8
const MIN_LIMIT := 0.2
const MAX_LIMIT := 5.0
const SPACING := 1.1

## Число выводов (и включателей)
var outputs := 3
## Предел тока каждого вывода, А
var limit_a := 1.0

var _on: Array[bool] = []
## Защита сработала на цепи этого вывода (проводка): все выводы цепи отключены. Не пишется в сейв
var _tripped: Array[bool] = []
var _knobs: Array[StaticBody3D] = []
var _knob_mats: Array[StandardMaterial3D] = []
var _t := 0.0


func title() -> String:
	return "Пульт шины 12 В"


func positions() -> int:
	return 0


func on_added() -> void:
	super()
	add_to_group(&"bus_pult")
	if not PGM.bus_event.is_connected(_on_bus_event):
		PGM.bus_event.connect(_on_bus_event)
	if not PGM.rules_changed.is_connected(_refresh):
		PGM.rules_changed.connect(_refresh)


func _on_bus_event(_kind: String) -> void:
	_refresh()


func _x(i: int) -> float:
	return (float(i) - float(outputs - 1) * 0.5) * SPACING


## Ширина кодового корпуса под число выводов: выводы в один ряд, справа место под лампу «Сеть»
func _body_width() -> float:
	return maxf(W, float(outputs) * SPACING + 1.9)


## Где стоит ручка вывода i: метка Ctl_t<i+1> сцены конфига или ряд по умолчанию
func _knob_pos(i: int) -> Vector3:
	return PowerScene.local_pos(instance, "Ctl_t%d" % (i + 1), Vector3(_x(i), _top, -0.6))


## Лампа «Сеть» справа на корпусе (метка Ctl сцены конфига или край кодового корпуса)
func _lamp_pos() -> Vector3:
	return PowerScene.local_pos(instance, "Ctl", Vector3(_width * 0.5 - 0.7, _top, 0.8))


# --- состояние выводов ---

func output_on(i: int) -> bool:
	return i >= 0 and i < _on.size() and _on[i]


## Защита отключила вывод: цепь проводки (trip_output) или, без проводки, общая шина (PGM.bus.tripped)
func output_tripped(i: int) -> bool:
	if i < 0 or i >= _tripped.size():
		return false
	return _tripped[i] or (not PGM.wiring_required and PGM.bus.tripped)


func mains_ok() -> bool:
	return not PGM.rules.supply_required or PGM.mains.on


## Вывод отдаёт напряжение: включён, не отключён защитой, есть сеть
func output_live(i: int) -> bool:
	return output_on(i) and not output_tripped(i) and mains_ok()


func _out_volts(i: int) -> float:
	return AccessoryBus.VOLTS if output_live(i) else 0.0


## Защита цепи отключила вывод (PGM._step_bus_groups)
func trip_output(i: int) -> void:
	if i >= 0 and i < _tripped.size() and not _tripped[i]:
		_tripped[i] = true
		_refresh()


## Нажатие ручки вывода: после защиты сбрасывает её (цепь, перемычки, общая шина), иначе включает или выключает вывод
func press_output(i: int) -> void:
	if i < 0 or i >= outputs:
		return
	if output_tripped(i):
		reset_trip(i)
	else:
		_on[i] = not _on[i]
		PGM.bus_event.emit("toggle")
	_changed()


## Сброс защиты: у всей цепи вывода (выводы, соединённые перемычками) и у общей шины
func reset_trip(i: int) -> void:
	var t := term(StringName("t%d" % (i + 1)))
	for o in PGM.tied_outputs(t):
		var pr = o.get_meta(&"bus_out", null)
		if pr != null:
			(pr[0] as C_BusSource).clear_trip(int(pr[1]))
	if PGM.bus.tripped:
		PGM.reset_bus()


func clear_trip(i: int) -> void:
	if i >= 0 and i < _tripped.size() and _tripped[i]:
		_tripped[i] = false
		_refresh()


# --- индикаторы ---

func state_text() -> String:
	var net := "сеть выключена"
	if PGM.mains.on:
		net = "сеть %.1f / %.0f Вт" % [PGM.mains.total_w(), PGM.mains.capacity_w]
		if PGM.mains.overloaded:
			net += " ПЕРЕГРУЗКА"
	var bus := "шина %.2f / %.1f А" % [PGM.bus_total_a(), PGM.bus_capacity_a()]
	if PGM.bus.tripped:
		bus += " ЗАЩИТА"
	return "%s\n%s" % [net, bus]


## Лампа «Сеть» (бывшая центральная ручка): зелёная сеть есть, красная перегрузка или защита, серая сети нет
func _knob_color() -> Color:
	if PGM.mains.overloaded or PGM.bus.tripped:
		return Color(0.95, 0.15, 0.1)
	if PGM.mains.on or not PGM.rules.supply_required:
		return Color(0.2, 0.85, 0.25)
	return Color(0.55, 0.55, 0.6)


func _out_color(i: int) -> Color:
	if output_tripped(i):
		return Color(0.95, 0.15, 0.1)
	if output_live(i):
		return Color(0.2, 0.85, 0.25)
	if output_on(i):
		return Color(1.0, 0.65, 0.15)   # включён, но сети нет
	return Color(0.55, 0.55, 0.6)


func _refresh() -> void:
	super()
	for i in _knob_mats.size():
		var c := _out_color(i)
		_knob_mats[i].albedo_color = c
		_knob_mats[i].emission_enabled = true
		_knob_mats[i].emission = c
		_knob_mats[i].emission_energy_multiplier = 0.4


## Нагрузка меняется с лампами и стоп-секциями: подпись обновляем два раза в секунду
func _process(delta: float) -> void:
	_t += delta
	if _t >= 0.5:
		_t = 0.0
		_refresh()


# --- сборка ---

func _build_terminals() -> void:
	term_kind = PowerTerminal.Kind.ACCESSORY
	outputs = clampi(outputs, MIN_OUTPUTS, MAX_OUTPUTS)
	_set_body_width(_body_width())
	# лампа «Сеть» вместо центральной ручки: меньше и не нажимается
	_ctl.collision_layer = 0
	_ctl.position = _lamp_pos()
	_knob.scale = Vector3(0.5, 0.5, 0.5)
	for i in outputs:
		_add_output(i)


func _add_output(i: int) -> void:
	while _on.size() <= i:
		_on.append(true)
		_tripped.append(false)
	var t := _add_term(StringName("t%d" % (i + 1)), PowerTerminal.Role.SRC, _x(i))
	t.volts_fn = Callable(self, "_out_volts").bind(i)
	t.set_meta(&"bus_out", [self, i])
	var body := StaticBody3D.new()
	body.name = "Out%d" % (i + 1)
	body.collision_layer = Global.active_layers(["handles"])
	body.collision_mask = 0
	body.position = _knob_pos(i)
	var cs := CollisionShape3D.new()
	var cyl := CylinderShape3D.new()
	cyl.radius = 0.5
	cyl.height = 0.5
	cs.shape = cyl
	cs.position = Vector3(0.0, 0.25, 0.0)
	body.add_child(cs)
	var mi := MeshInstance3D.new()
	var m := CylinderMesh.new()
	m.top_radius = 0.4
	m.bottom_radius = 0.4
	m.height = 0.4
	mi.mesh = m
	mi.position = Vector3(0.0, 0.2, 0.0)
	var mat := StandardMaterial3D.new()
	mi.material_override = mat
	body.add_child(mi)
	instance.add_child(body)
	_knobs.append(body)
	_knob_mats.append(mat)


func _remove_output(i: int) -> void:
	_remove_term(StringName("t%d" % (i + 1)))
	if i < _knobs.size():
		var body := _knobs[i]
		_knobs.remove_at(i)
		_knob_mats.remove_at(i)
		if body.get_parent() != null:
			body.get_parent().remove_child(body)
		body.queue_free()


## Число выводов 1..8. Возвращает причину отказа или пусто: убрать можно только выводы без проводов (с конца)
func set_outputs(n: int) -> String:
	n = clampi(n, MIN_OUTPUTS, MAX_OUTPUTS)
	if n == outputs:
		return ""
	var old := outputs
	if n < old:
		for i in range(n, old):
			var t := term(StringName("t%d" % (i + 1)))
			if t != null and t.has_wire():
				return "Вывод %d занят проводом: сначала отключите его" % (i + 1)
		for i in range(old - 1, n - 1, -1):
			_remove_output(i)
		_on.resize(n)
		_tripped.resize(n)
	outputs = n
	if n > old:
		for i in range(old, n):
			_add_output(i)
	_set_body_width(_body_width())
	_ctl.position = _lamp_pos()
	for i in outputs:
		var key := StringName("t%d" % (i + 1))
		_move_term(term(key), key, _x(i))
		if not PowerScene.has_anchor(instance, "Ctl_t%d" % (i + 1)):
			_knobs[i].position.x = _x(i)
	_collect_meshes()
	_changed()
	return ""


func set_limit(a: float) -> void:
	limit_a = clampf(a, MIN_LIMIT, MAX_LIMIT)
	_refresh()


func on_lever_pressed(data: Dictionary) -> void:
	if entity.has_comp(C_Ghost):
		return
	var i := _knobs.find(data.get("collider"))
	if i >= 0:
		press_output(i)
		data.consumed = true


func save_data() -> Dictionary:
	return {"outputs": outputs, "limit": limit_a, "on": _on.duplicate()}


func load_data(d: Dictionary) -> void:
	limit_a = clampf(float(d.get("limit", limit_a)), MIN_LIMIT, MAX_LIMIT)
	set_outputs(int(d.get("outputs", outputs)))
	var on: Array = d.get("on", [])
	for i in mini(on.size(), _on.size()):
		_on[i] = bool(on[i])
	_changed()
