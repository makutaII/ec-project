class_name C_PowerInput extends Component

# XX claude-wire W8b (новый файл)
#####################
## Входная клемма потребителя (ATTN_23 §23.10, W8b)
#####################
## Общая основа для потребителей, которых питают проводами не от рельсов: шина аксессуаров (C_BusTerminal) и управляющий сигнал
## (C_SignalTerminal). Питающая сеть 230 В виртуальная (PGM.mains, ATTN_23 §23.10): входа сети нет. Создаёт на объекте клемму SINK нужного вида и получает от PGM результат трассировки
## (DeviceGraph.trace): подключён ли провод, до какого источника дошёл путь, сколько напряжения потеряно на пути, перевёрнута ли полярность.
## Сам объект (лампа, привод стрелки, сигнал, переезд, пульт) ничего не знает о проводах: он спрашивает вход (powered, ratio, polarity_ok,
## signal_level, state) или PGM.*_for(entity). Объект без такого компонента питается виртуально, как раньше.
##
## Профиль потребителя (в паспорте объекта, PowerInputSetting):
##   nominal_v: рабочее напряжение, В (лампа и мотор 12, логика 0: важен только сигнал);
##   polarity_sensitive: полярность важна (светодиод, мотор: обратная полярность не горит или едет в другую сторону);
##   demand: CONTINUOUS (лампа, светодиод), MOTOR (стрелочный мотор: направление по полярности), PULSE (соленоид: короткий импульс, не постоянный ток),
##           LOGIC (вход управления: сигнал, реле, декодер);
##   current_a: рабочий ток, А (для падения на сопротивлениях в цепи: резистор светодиода и т.п.).

enum Demand { CONTINUOUS, MOTOR, PULSE, LOGIC }

## Напряжение ниже этой доли номинала: объект не работает (лампа не горит, мотор не трогается)
const MIN_RATIO := 0.5
## Выше этой доли: перенапряжение (лампа сгорит, светодиод без резистора), решает сам объект
const OVER_RATIO := 1.3

var kind: PowerTerminal.Kind = PowerTerminal.Kind.ACCESSORY
var key: StringName = &"bus"
## Положение клеммы на объекте (локальные координаты сущности)
var offset := Vector3(0.0, 1.0, 0.0)
## -1: по умолчанию вида (шина 12, сигнал 0)
var nominal_v := -1.0
var polarity_sensitive := false
var demand: Demand = Demand.CONTINUOUS
var current_a := 0.02

var terminal: PowerTerminal
## Результат DeviceGraph.trace для клеммы (PGM._solve_wiring)
var wired := false
var reachable := false
var trace := {}


## Напряжение по умолчанию для вида клеммы, В
static func default_nominal(k: int) -> float:
	match k:
		PowerTerminal.Kind.ACCESSORY:
			return 12.0
		_:
			return 0.0


func _comp_name() -> String:
	return "C_PowerInput"


func on_added() -> void:
	name = _comp_name()
	if nominal_v < 0.0:
		nominal_v = default_nominal(kind)
	terminal = PowerTerminal.create(entity, entity, kind, PowerTerminal.Role.SINK, key, offset)
	if entity.has_comp(C_Ghost):
		_disable()
	else:
		_join()


func _join() -> void:
	add_to_group(&"power_input")
	if kind == PowerTerminal.Kind.ACCESSORY:
		add_to_group(&"bus_terminal")   # группа шины: потребители шины для PGM


func _leave() -> void:
	remove_from_group(&"power_input")
	remove_from_group(&"bus_terminal")


## Призрак стройки не потребитель: клемма выключена
func on_component_added(type: Script) -> void:
	if type == C_Ghost:
		_disable()


## Призрак стал настоящим объектом: клемма включается
func on_component_removed(type: Script) -> void:
	if type == C_Ghost and is_instance_valid(terminal):
		terminal.collision_layer = Global.active_layers(["power"])
		terminal.add_to_group(&"power_terminal")
		_join()
		PGM.request_recalculate()


func _disable() -> void:
	_leave()
	if is_instance_valid(terminal):
		terminal.collision_layer = 0
		terminal.remove_from_group(&"power_terminal")


## Ответ DeviceGraph.trace (или упрощённый {wired, reachable}) для этой клеммы
func apply_trace(res: Dictionary) -> void:
	wired = bool(res.get("wired", false))
	reachable = bool(res.get("reachable", false))
	trace = res


## Прежнее имя (W8)
func apply_bus(res: Dictionary) -> void:
	apply_trace(res)


## Провод подключён и путь дошёл до источника нужного вида
func is_fed() -> bool:
	return wired and reachable


## Лучший живой источник: больше всего напряжения на входе после потерь пути. Пусто: ни один не живой.
## Без трассы (прежний упрощённый ответ) источником считается общая шина или сеть вида клеммы
func best_source() -> Dictionary:
	var srcs: Array = trace.get("sources", [])
	if srcs.is_empty():
		var v := PGM.kind_volts(kind)
		return {} if v <= 0.0 else {"volts": v, "flip": false, "via": [], "terminal": null}
	var best := {}
	var best_v := -1.0
	for s in srcs:
		if not is_instance_valid(s["terminal"]):
			continue   # источник удалён, трасса обновится при следующей пересборке проводки
		var base := PGM.terminal_volts(s["terminal"])
		if base <= 0.0:
			continue
		var v := maxf(0.0, base - float(s["drop_v"]) - float(s["ohm"]) * current_a)
		if v > best_v:
			best_v = v
			# W10d: вывод рельсов с отрицательной командой подаёт обратную полярность
			best = {"volts": v, "flip": bool(s["flip"]) != PGM.terminal_inverted(s["terminal"]), "via": s["via"], "terminal": s["terminal"]}
	return best


## Источник отдаёт напряжение или уровень (шина включена, сеть есть, на выходе сигнала уровень)
func live() -> bool:
	return not best_source().is_empty()


## Напряжение на входе после потерь на пути (диоды, резисторы), В
func volts() -> float:
	var b := best_source()
	return float(b.get("volts", 0.0))


## Доля номинала. Без номинала (логика) 1 при живом источнике
func ratio() -> float:
	if nominal_v <= 0.0:
		return 1.0 if live() else 0.0
	return clampf(volts() / nominal_v, 0.0, 2.0)


## Полярность на входе перевёрнута нечётным числом скруток и реверсоров на пути
func flipped() -> bool:
	return bool(best_source().get("flip", false))


func polarity_ok() -> bool:
	return not polarity_sensitive or not flipped()


## Уровень сигнала на входе управления: хотя бы один живой источник (ИЛИ). Для входов вида SIGNAL
func signal_level() -> bool:
	if not is_fed():
		return false
	var srcs: Array = trace.get("sources", [])
	if srcs.is_empty():
		return PGM.kind_volts(kind) > 0.0
	for s in srcs:
		if is_instance_valid(s["terminal"]) and PGM.terminal_volts(s["terminal"]) > 0.0:
			return true
	return false


## Потребитель работает: провод подключён, источник жив, напряжение не меньше половины номинала, полярность верна
func powered() -> bool:
	return is_fed() and live() and ratio() >= MIN_RATIO and polarity_ok()


## Состояние для подсказки и звука: unwired, dead, reversed, low, over, ok
func state() -> StringName:
	if not is_fed():
		return &"unwired"
	if not live():
		return &"dead"
	if not polarity_ok():
		return &"reversed"
	var r := ratio()
	if r < MIN_RATIO:
		return &"low"
	if r > OVER_RATIO:
		return &"over"
	return &"ok"


## XX claude-wire W10c: строка подсказки при наведении: потребитель не питается из-за смешения сетей («чужая сеть»)
func get_hover_lines() -> Array:
	if is_instance_valid(terminal) and terminal.mix_reason != "":
		return [HoverLines.line("Не питается: %s (смешение сетей)" % terminal.mix_reason, &"warn")]
	return []
