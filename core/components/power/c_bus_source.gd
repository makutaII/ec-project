class_name C_BusSource extends C_PowerDevice

# XX claude-wire W8 (новый файл), W9a: пульт аксессуаров шины
#####################
## Пульт аксессуаров шины 12 В на столе (ATTN_23 §23.9, W8; §23.11, W9a)
#####################
## Выключатель и индикатор шины аксессуаров плюс клеммы шины. Центральная ручка: включить и выключить шину (PGM.bus.enabled); если сработала защита
## по току (AccessoryBus.tripped), нажатие сбрасывает её (PGM.reset_bus). Цвет ручки это индикатор: зелёная шина запитана, красная защита, серая выключена или нет сети.
## В подписи: состояние и нагрузка к пределу тока. К трём клеммам (ACCESSORY, SRC) подключают провода потребителей (дом, фонарь, позже семафор и переезд),
## напрямую или через клеммник в режиме шины. Сама шина одна на макет (PGM.bus); прибор это её физический пульт и точка выхода.
## Сеть 230 В виртуальная (PGM.mains): индикатор «нет сети» показывается, пока она выключена. Автомат встроен в шину (лимит i_max).
## Правило «физическая проводка обязательна»: потребитель с клеммой запитан, только если провод дошёл до клеммы шины.
## Стоит на плите и на нижней полке, как другие блоки (C_MountDraggable).

const TERMS := 3
const SPACING := 1.4


func title() -> String:
	return "Пульт шины 12 В"


func positions() -> int:
	return 0


func state_text() -> String:
	var b := PGM.bus
	var head := "запитана"
	if b.tripped:
		head = "отключена защитой"
	elif not b.enabled:
		head = "выключена"
	elif not PGM.bus_powered():
		head = "нет сети"
	return "%s\n%.2f / %.1f А" % [head, b.load_a, b.i_max]


## Ручка: защита сработала, нажатие сбрасывает её; иначе включает и выключает шину
func activate() -> void:
	if PGM.bus.tripped:
		PGM.reset_bus()
	else:
		PGM.bus.enabled = not PGM.bus.enabled
		PGM.bus_event.emit("toggle")
	PGM.request_recalculate()
	_refresh()


func _knob_color() -> Color:
	if PGM.bus.tripped:
		return Color(0.95, 0.15, 0.1)
	if PGM.bus_powered():
		return Color(0.2, 0.85, 0.25)
	return Color(0.55, 0.55, 0.6)


## Нагрузка шины меняется с лампами и стоп-секциями: подпись обновляем два раза в секунду
var _t := 0.0


func _process(delta: float) -> void:
	_t += delta
	if _t >= 0.5:
		_t = 0.0
		_refresh()


func on_added() -> void:
	super()
	if not PGM.bus_event.is_connected(_on_bus_event):
		PGM.bus_event.connect(_on_bus_event)
	if not PGM.rules_changed.is_connected(_refresh):
		PGM.rules_changed.connect(_refresh)


func _on_bus_event(_kind: String) -> void:
	_refresh()


func _build_terminals() -> void:
	term_kind = PowerTerminal.Kind.ACCESSORY
	for i in TERMS:
		_add_term(StringName("t%d" % (i + 1)), PowerTerminal.Role.SRC, (float(i) - float(TERMS - 1) * 0.5) * SPACING)


## Автопроводка шины: каждый потребитель с клеммой без провода соединяется с ближайшей клеммой этого прибора
func autowire(parent: Node) -> int:
	_lane = 0
	var made := 0
	for n in get_tree().get_nodes_in_group(&"bus_terminal"):
		var bt := n as C_BusTerminal
		if bt == null or not is_instance_valid(bt.terminal) or not bt.terminal.is_free() or not bt.terminal.wires.is_empty():
			continue
		var best: PowerTerminal = null
		var best_d := INF
		for t: PowerTerminal in _terms.values():
			var d := t.global_position.distance_to(bt.terminal.global_position)
			if d < best_d:
				best_d = d
				best = t
		if best != null and PowerTerminal.can_connect(best, bt.terminal) and _connect(parent, best, bt.terminal):
			made += 1
	return made
