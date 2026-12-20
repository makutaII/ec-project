extends Node
# class_name PowerGridManager название класса отменяем, так как теперь это синглтон PGM
###########################
##💡 PGM - Системный сервис(autoload), контроль енергосети (фасад DCS)
############################
##
## Пульт (2D панель или 3D сущность) это устройство ввода: он владеет `PowerSource` и шлёт команды `set_command`.
## PGM хранит источники, питающую сеть, порты потребителей, считает цепи (RailNetBuilder, D1) и нагрузку (PowerSolver, D3).
##
## D2 (ATTN_10): состояние пульта живёт в `PowerSource` и `PowerOutput`; метка вывода это номер цепи у фидеров.
## `power_pwm` остался производным представлением для сторонних читателей (тесты): {"voltage": команда, "is_stopped": стоп или защита}.
## Напряжение на рельсах: `get_power(метка)`, состояние вывода: `get_output(метка)`.
## D3: решатель нагрузки с шагом 10 Гц, защита (перегрузка, КЗ), питающая сеть `mains`, порты `PowerPort`.

## Политика конфликта фидеров с разными выводами в одной цепи (ATTN_10 §10.5.4, Q7)
enum ConflictPolicy { MERGE, TRIP }

## Шаг решателя нагрузки, с
const SOLVER_STEP := 0.1

## Источники питания (пульты). Один свободный `multi` создаётся на старте, панель забирает его (register_source)
var sources: Array[PowerSource] = []
## Питающая сеть макета (розетка). Источники с `needs_supply` без неё мертвы
var mains := PowerSupply.new()
## Порты потребителей (моторы локо)
var ports: Array[PowerPort] = []
## MERGE: ведёт фидер с наименьшим номером, остальные подсвечены. TRIP: конфликт отключает оба вывода (правила режима D7)
var conflict_policy: ConflictPolicy = ConflictPolicy.MERGE
## Физическая проводка обязательна (D4): клип без провода до вывода обесточен. false: клип без провода питает по метке
## (виртуальная проводка), клип с проводом питается по проводу
var wiring_required := false
## Свет вагонов нагружает вывод (правило режима D7, по умолчанию нет)
var load_for_lights := false
## Шина аксессуаров 12 В (D6): свет домов и фонарей, привод стрелок. Один на макет
var bus := AccessoryBus.new()
## Сущность трака -> корень связного участка (после последнего пересчёта, для датчиков занятости)
var _track_roots: Dictionary = {}
## Корень участка -> занят (прошлый шаг), для событий net_occupied
var _occupied_prev: Dictionary = {}
## Правила электрики макета (D7). Меняются через apply_rules, пишутся в сейв
var rules: DCSRules = DCSPresets.make(DCSPresets.STANDARD)
## Метка -> время срабатывания защиты, мс (автосброс при ShortProtection.AUTO)
var _trip_at: Dictionary = {}

## Производное представление (метка -> {"voltage": команда, "is_stopped": стоп или защита}). Источник правды это PowerOutput
var power_pwm : Dictionary = {}

# Список всех активных КЛИПОВ на столе
var active_clips: Array[C_PowerClip] = []

# Флаг включения визуального повер-слоя
var is_power_layer_active: bool = false

## XX claude-wire W9e: показаны ли клеммы на объектах (опция «Клеммы» боковой панели, по умолчанию да, как раньше)
var terminals_visible: bool = true
## XX claude-wire W10s: проводка есть в игре (DCSRules.wiring_enabled). false: провода ничего не проводят, клемм и кнопки «Провод» нет
var wiring_enabled: bool = true

# флаг ожидания пересчета сети
var _recalc_pending: bool = false

## Строит граф цепей (хранит список виденных траков между пересчетами)
var _builder := RailNetBuilder.new()
var _solver := PowerSolver.new()
var _solver_acc := 0.0
var _next_source_id := 1
## метка -> [источник, вывод]
var _label_index: Dictionary = {}

## Сводка по цепям после последнего пересчета: net_id -> {feeders, tracks, conflicts, short}
var net_info: Dictionary = {}

## Цепи, которые сейчас в КЗ полярности (net_id -> true). При подаче напряжения такая цепь отключается защитой
var shorted_nets: Dictionary = {}
## Метки в конфликте выводов при политике TRIP (метка -> true)
var conflict_nets: Dictionary = {}

## Время последнего пересчета сети, мкс (замер для бюджета, ATTN_10 §10.5.1)
var last_recalc_usec: int = 0
## Печатать время пересчета в Output (только debug)
var log_recalc: bool = false

## ⚡Сигналы
# ⚡Сигнал о включении визуального повер-слоя на столе
signal power_layer_toggled(is_active: bool)
## XX claude-wire W9e: клеммы на объектах показаны или скрыты (PowerTerminal.is_shown)
signal terminals_visibility_changed(on: bool)

# ⚡Сигналы в UI
@warning_ignore("unused_signal")
signal power_tab_updated()  # вся панель обновляется
signal power_updated(contour_id: int, new_voltage: float) # Обновл. данные трака по ручке
# XX claude-switch: контур отключен защитой (КЗ на крестовине стрелки или полярности, перегрузка). Сброс: reset_output
signal contour_tripped(contour_id: int, reason: String)
## ⚡Состояние сети сброшено (новая партия): пульты обновляют ручки
signal state_reset()
## ⚡Состояние сети загружено из сейва: пульты обновляют ручки
signal state_loaded()
## ⚡Набор источников изменился (создан, удалён)
signal sources_changed()
## ⚡Шаг решателя (10 Гц): токи и состояния выводов обновлены. Индикаторы пультов читают их по этому сигналу
signal solver_stepped()
## ⚡Событие защиты вывода: kind "overload", "clear" или "trip"
signal output_event(label: int, kind: String, reason: String)
## ⚡Правила электрики сменились (пресет или тумблер): UI обновляет подписи и скрывает отключённые опции
signal rules_changed()
## XX claude-wire W10b: появилось, исчезло или изменилось смешение сетей (острова проводки, WireMix); count это число смешанных островов
signal mix_changed(count: int)
## ⚡Участок цепи занят или освобождён тележкой (D6): net это метка питающего вывода участка (0: участок без питания)
signal net_occupied(net: int, occupied: bool)
## ⚡Датчик занятости сменил состояние (D6)
signal sensor_triggered(sensor: C_OccupancySensor, occupied: bool)
## ⚡Событие шины аксессуаров: kind "trip" (защита), "reset"
signal bus_event(kind: String)



func _ready() -> void:
	_ensure_default_source()
	set_physics_process(true)


func _physics_process(delta: float) -> void:
	_solver_acc += delta
	if _solver_acc < SOLVER_STEP:
		return
	var dt := _solver_acc
	_solver_acc = 0.0
	_step_solver(dt)
	_step_peripherals(dt)


## Шина аксессуаров и датчики занятости (10 Гц, независимо от наличия пультов)
func _step_peripherals(dt: float) -> void:
	var pults := _bus_pults()
	if not pults.is_empty():
		_sync_bus_from_pults(pults)
	bus.skip_fn = Callable(self, "_bus_consumer_wired")
	if bus.step(dt, mains, rules.supply_required, load_for_lights, short_protection_on()) == "trip":
		print("⚡ Шина аксессуаров отключена защитой (нагрузка выше %.1f А)" % bus.i_max)
		bus_event.emit("trip")
	_step_bus_groups(dt)
	# XX claude-wire W9b: сеть питает и рельсы, и шину: нагрузка шины входит в нагрузку сети
	mains.bus_w = (bus.load_a + _groups_a) * AccessoryBus.VOLTS
	mains.overloaded = mains.total_w() > mains.capacity_w
	_step_occupancy()


## XX claude-wire W9b: пульты шины на столе (C_BusSource). У пульта несколько выводов, у каждого свой включатель, пульты питают независимые цепи.
## Без проводки (правило физической проводки выключено) шина общая: все выводы всех пультов объединены. С проводкой (правило включено) потребитель с
## клеммой питается по проводам от своих выводов, цепь ограничена суммой пределов её выводов; выводы разных пультов соединяют перемычкой шины (мощность складывается)
## Пульты шины на столе (индикатор шины, XX claude-wire W9f)
func bus_pults() -> Array[C_BusSource]:
	return _bus_pults()


func _bus_pults() -> Array[C_BusSource]:
	var res: Array[C_BusSource] = []
	for n in get_tree().get_nodes_in_group(&"bus_pult"):
		var p := n as C_BusSource
		if p != null and p.entity != null and not p.entity.is_queued_for_deletion() and not p.entity.has_comp(C_Ghost):
			res.append(p)
	return res


## Общая шина по пультам: включена, пока включён хоть один вывод; предел тока это сумма пределов включённых выводов.
## Если пультов на столе нет, шина управляется как раньше (отладочная вкладка, бывший выключатель)
func _sync_bus_from_pults(pults: Array[C_BusSource]) -> void:
	var on := false
	var cap := 0.0
	for p in pults:
		for i in p.outputs:
			if p.output_on(i):
				on = true
				cap += p.limit_a
	bus.enabled = on
	bus.i_max = maxf(cap, 0.1)


## Нагрузку потребителя на проводной цепи шина не считает: её считает группа (_step_bus_groups). Только при правиле физической проводки
func _bus_consumer_wired(c: Object) -> bool:
	if not wiring_required:
		return false
	return input_for(c.get("entity") as Entity, C_BusTerminal) != null


## Нагрузка проводных цепей шины в этом шаге, А
var _groups_a := 0.0
## Время перегрузки группы, с (ключ: номер группы)
var _group_over: Dictionary = {}
## Перемычки шины: вывод -> соединённые с ним выводы (строится в _solve_wiring)
var _bus_ties: Dictionary = {}
## XX claude-wire W10a: острова проводки (связные группы клемм по проводам), пересобираются в _solve_wiring вместе с графом устройств.
## Расчёт не меняют, это основа для классификации смешения сетей (ATTN_23 §23.12.3)
var islands := WireIslands.new()
## Смешанные острова текущей проводки: id острова -> разбор WireMix.analyze (только смешанные). Пересчитывается вместе с островами
var mix_by_island: Dictionary = {}
var _mix_sig := ""
## XX claude-wire W10c: выводы рельсов в смешанном острове с двумя сетями питания (метка вывода -> true) и выводы шины ("узел:i" -> [пульт, i]),
## которые защита «смешение» держит отключёнными, пока смешение есть
var mix_nets: Dictionary = {}
var _mix_bus: Dictionary = {}
var _mix_reason_terms: Array = []


## Выводы, соединённые перемычками с выводом t (включая сам t): цепь пультов, мощность которых складывается
func tied_outputs(t: PowerTerminal) -> Array[PowerTerminal]:
	var res: Array[PowerTerminal] = []
	if t == null:
		return res
	var stack: Array = [t]
	var seen := {t: true}
	while not stack.is_empty():
		var cur: PowerTerminal = stack.pop_back()
		res.append(cur)
		for o in (_bus_ties.get(cur, []) as Array):
			if not seen.has(o) and is_instance_valid(o):
				seen[o] = true
				stack.append(o)
	return res


## Проводные цепи шины: у каждого потребителя C_BusTerminal с проводом цепь это его источники (с перемычками). Нагрузка цепи это нагрузки её потребителей,
## предел это сумма пределов её включённых выводов. Перегрузка дольше AccessoryBus.DELAY (или вдвое сразу) отключает все выводы цепи
func _step_bus_groups(dt: float) -> void:
	_groups_a = 0.0
	if not wiring_required or not short_protection_on() or not load_for_lights:
		_group_over.clear()
		if wiring_required and load_for_lights:
			_groups_a = _total_wired_watts() / AccessoryBus.VOLTS
		return
	var per_input: Dictionary = {}
	for c in bus.consumers:
		if not is_instance_valid(c):
			continue
		var inp := input_for(c.get("entity") as Entity, C_BusTerminal)
		if inp != null and inp.is_fed():
			per_input[inp] = float(per_input.get(inp, 0.0)) + float(c.bus_watts())
	var groups: Dictionary = {}
	for n in get_tree().get_nodes_in_group(&"bus_terminal"):
		var inp := n as C_PowerInput
		if inp == null or not inp.is_fed():
			continue
		var srcs: Array = inp.trace.get("sources", [])
		if srcs.is_empty():
			continue
		var gid := 0
		for s in srcs:
			var tid: int = (s["terminal"] as Object).get_instance_id()
			gid = tid if gid == 0 else mini(gid, tid)
		if not groups.has(gid):
			groups[gid] = {"outs": srcs, "watts": 0.0}
		groups[gid]["watts"] += float(per_input.get(inp, 0.0))
	for gid in _group_over.keys():
		if not groups.has(gid):
			_group_over.erase(gid)
	for gid in groups:
		var grp: Dictionary = groups[gid]
		var cap := 0.0
		for s in (grp["outs"] as Array):
			var term: PowerTerminal = s["terminal"]
			var pr = term.get_meta(&"bus_out", null)
			if pr != null and (pr[0] as C_BusSource).output_live(int(pr[1])):
				cap += (pr[0] as C_BusSource).limit_a
		var load_a: float = float(grp["watts"]) / AccessoryBus.VOLTS
		_groups_a += load_a
		var limit := maxf(cap, 0.001)
		if load_a > limit * AccessoryBus.INSTANT_FACTOR or (load_a > limit and float(_group_over.get(gid, 0.0)) + dt >= AccessoryBus.DELAY):
			for s in (grp["outs"] as Array):
				var pr2 = (s["terminal"] as PowerTerminal).get_meta(&"bus_out", null)
				if pr2 != null:
					(pr2[0] as C_BusSource).trip_output(int(pr2[1]))
			_group_over.erase(gid)
			print("⚡ Цепь шины отключена защитой (нагрузка %.2f А, предел %.1f А)" % [load_a, cap])
			bus_event.emit("trip")
		elif load_a > limit:
			_group_over[gid] = float(_group_over.get(gid, 0.0)) + dt
		else:
			_group_over.erase(gid)


## Суммарная нагрузка проводных потребителей шины, Вт (для индикатора, когда защита выключена)
func _total_wired_watts() -> float:
	var w := 0.0
	for c in bus.consumers:
		if is_instance_valid(c) and _bus_consumer_wired(c):
			var inp := input_for(c.get("entity") as Entity, C_BusTerminal)
			if inp != null and inp.is_fed():
				w += float(c.bus_watts())
	return w


## Общий предел тока включённых выводов всех пультов шины, А (для индикатора)
func bus_capacity_a() -> float:
	var pults := _bus_pults()
	if pults.is_empty():
		return bus.i_max if bus.enabled else 0.0   # XX claude-wire W10h: пультов нет, предел общей шины
	var cap := 0.0
	for p in pults:
		for i in p.outputs:
			if p.output_live(i):
				cap += p.limit_a
	return cap


## XX claude-wire W10h: показания индикатора рельсов (ATTN_23 §23.12.4). Ток рельсов, А: сумма токов всех выводов всех источников
func rails_total_a() -> float:
	var total := 0.0
	for s in indicator_sources():
		for o: PowerOutput in s.outputs:
			total += o.current
	return total


## Источники для индикатора рельсов: те, кого кто-то держит (2D-панель, 3D-пульт) или кто что-то отдаёт (команда, ток, аварийный стоп).
## Отпущенный виртуальный источник без команд и тока (запасной «пульт стола», который создают при старте) не считается: на пустом столе его нет
func indicator_sources() -> Array[PowerSource]:
	var res: Array[PowerSource] = []
	for s in sources:
		if not s.is_free() or s.estop:
			res.append(s)
			continue
		for o: PowerOutput in s.outputs:
			if o.command != 0 or absf(o.current) > 0.0001:
				res.append(s)
				break
	return res


## Предел защиты рельсов, А: сумма пределов тех выводов, что могут отдать ток (не остановлены: нет аварийного стопа, защиты, выключенного источника, сети)
func rails_limit_a() -> float:
	var cap := 0.0
	for s in indicator_sources():
		cap += source_limit_a(s)
	return cap


## Предел защиты одного источника, А: сумма `i_max` его выводов, которые могут отдать ток
func source_limit_a(s: PowerSource) -> float:
	var cap := 0.0
	for o: PowerOutput in s.outputs:
		if not is_output_stopped(o.label):
			cap += o.i_max
	return cap


## Мощность рельсов, Вт: часть нагрузки питающей сети
func rails_w() -> float:
	return mains.load_w


## Мощность шины, Вт: часть нагрузки питающей сети
func bus_power_w() -> float:
	return mains.bus_w


## Общая нагрузка шины, А: виртуальные потребители и проводные цепи
func bus_total_a() -> float:
	return bus.load_a + _groups_a


func bus_powered() -> bool:
	return bus.powered(mains, rules.supply_required)


## XX claude-wire W8b: напряжения источников и входов. Шина 12 В (из AccessoryBus), сигнал 5 В при уровне. Сеть 230 В виртуальная (PGM.mains), проводов к ней нет
const SIGNAL_VOLTS := 5.0
## XX claude-wire W10d: напряжение на рельсах при команде 100 %, В (шина 12 В, поэтому полный газ перебивает шину)
const RAIL_FULL_VOLTS := 14.0


## Напряжение, которое отдаёт вывод-источник t (PowerTerminal SRC вида ACCESSORY или SIGNAL), В. 0: источник не отдаёт
func terminal_volts(t) -> float:   # без типа: в кэше трассы может оказаться клемма удалённой сущности (уже освобождённая)
	if t == null or not is_instance_valid(t):
		return 0.0
	if t.volts_fn.is_valid():
		return float(t.volts_fn.call())   # XX claude-wire W9b: вывод пульта шины сам знает, включён ли он
	match t.kind:
		PowerTerminal.Kind.ACCESSORY:
			return bus.voltage(mains, rules.supply_required)
		PowerTerminal.Kind.SIGNAL:
			return SIGNAL_VOLTS if t.level else 0.0
		PowerTerminal.Kind.TRACK:
			return absf(_rail_signed_volts(t))   # W10d: вывод рельсов для потребителя шины (PHYSICAL), знак см. terminal_inverted
	return 0.0


## XX claude-wire W10d: вывод рельсов отдаёт отрицательное напряжение (обратная полярность). Для остальных источников false
func terminal_inverted(t) -> bool:
	if t == null or not is_instance_valid(t) or t.kind != PowerTerminal.Kind.TRACK:
		return false
	return _rail_signed_volts(t) < 0.0


## Что отдаёт вывод рельсов на клемме t, В со знаком: команда 100 % даёт RAIL_FULL_VOLTS.
## Только при политике PHYSICAL (иначе 0): рельсы прежде не были источником для чужих потребителей
func _rail_signed_volts(t: PowerTerminal) -> float:
	if not mix_physical() or t.role != PowerTerminal.Role.SRC or t.output_label <= 0:
		return 0.0
	var o := get_output(t.output_label)
	var s := get_source_of(t.output_label)
	if o == null or s == null:
		return 0.0
	return PowerSolver.voltage_of(s, o, mains) / maxf(o.v_max, 1.0) * RAIL_FULL_VOLTS


## Что вывод рельсов задаёт по команде, В со знаком, без учёта защиты: отключение защитой не должно менять, кто из источников сильнее (W10d)
func rail_command_volts(label: int) -> float:
	var o := get_output(label)
	var s := get_source_of(label)
	if o == null or s == null or not s.enabled or s.estop:
		return 0.0
	return clampf(float(o.command), -o.v_max, o.v_max) / maxf(o.v_max, 1.0) * RAIL_FULL_VOLTS


## Общее напряжение вида без конкретного источника (для входов без трассы): шина, сигнал (0)
func kind_volts(kind: int) -> float:
	match kind:
		PowerTerminal.Kind.ACCESSORY:
			return bus.voltage(mains, rules.supply_required)
	return 0.0


## Вход потребителя нужного вида на объекте (C_BusTerminal, C_SignalTerminal). null: нет
func input_for(e: Entity, script: Script) -> C_PowerInput:
	return e.get_comp(script) as C_PowerInput if e != null else null


## XX claude-wire W8: запитан ли потребитель шины. Без правила физической проводки или без клеммы шины на объекте шина питает его виртуально,
## с правилом и клеммой нужен провод, дошедший до клеммы шины (C_BusTerminal)
func bus_powered_for(e: Entity) -> bool:
	if not bus_powered():
		return false
	if not wiring_required or e == null:
		return true
	var bt := e.get_comp(C_BusTerminal) as C_BusTerminal
	return bt == null or bt.powered()


func reset_bus() -> void:
	bus.reset()
	bus_event.emit("reset")


## Занятость участков: тележка на рельсах (не сошедшая, не в руке) занимает связный участок трака, на котором стоит
func _step_occupancy() -> void:
	var sensors := get_tree().get_nodes_in_group(&"occupancy_sensor")
	if sensors.is_empty() and _occupied_prev.is_empty():
		return
	var occ: Dictionary = {}
	for node in get_tree().get_nodes_in_group(C_Bogie.GROUP):
		var wagon := node as Entity
		if wagon == null or wagon.is_queued_for_deletion():
			continue
		var bc := wagon.get_comp(C_Bogie) as C_Bogie
		if bc == null or bc.is_derailed:
			continue
		var ch := wagon.get_comp(C_Chassis) as C_Chassis
		if ch != null and not ch.is_on_rails:
			continue
		for b in bc.bogies_data:
			if b.current_track != null and _track_roots.has(b.current_track):
				occ[_track_roots[b.current_track]] = true
	for s in sensors:
		var sensor := s as C_OccupancySensor
		if sensor == null or sensor.entity == null or not _track_roots.has(sensor.entity):
			continue
		var is_occ := occ.has(_track_roots[sensor.entity])
		if sensor.set_occupied(is_occ):
			sensor_triggered.emit(sensor, is_occ)
	for root in occ:
		if not _occupied_prev.has(root):
			net_occupied.emit(_root_net(root), true)
	for root in _occupied_prev:
		if not occ.has(root):
			net_occupied.emit(_root_net(root), false)
	_occupied_prev = occ


## Метка питающего вывода участка (по любому траку участка), 0 если участок не питается
func _root_net(root: Variant) -> int:
	for e in _track_roots:
		if _track_roots[e] == root and is_instance_valid(e):
			var pt := (e as Entity).get_comp(C_PowerTrack) as C_PowerTrack
			if pt != null and pt.net_id != 0:
				return pt.net_id
	return 0


## Шаг решателя: токи, защита, нагрузка сети. События защиты разбираются здесь
func _step_solver(dt: float) -> void:
	if sources.is_empty():
		return
	var events := _solver.step(sources, ports, mains, dt, load_for_lights)
	for ev in events:
		var out := get_output(int(ev.label))
		if out == null:
			continue
		match String(ev.kind):
			"trip":
				_apply_output(out)
				power_updated.emit(out.label, 0.0)
				contour_tripped.emit(out.label, String(ev.reason))
				print("⚡ Перегрузка: вывод ", out.label, " отключен защитой")
			_:
				_refresh_clips()
		output_event.emit(out.label, String(ev.kind), String(ev.reason))
	_retrip_mix()   # XX claude-wire W10c: сброшенный вручную вывод смешанного острова снова отключается
	_auto_reset_step()
	_refresh_clip_labels()
	solver_stepped.emit()


# --- ИСТОЧНИКИ ---

## Создать свободный источник `multi`, если источников нет (старт игры, тесты без панели, сброс)
func _ensure_default_source() -> void:
	if sources.is_empty():
		_create_source(PowerModels.MULTI)


## Метки по порядку с 1, не занятые другими источниками
func _alloc_labels(n: int) -> Array[int]:
	var res: Array[int] = []
	var l := 1
	while res.size() < n:
		if not _label_index.has(l):
			res.append(l)
		l += 1
	return res


## `controller` подключается до сигнала sources_changed: слушатели сразу видят, кто источником управляет
func _create_source(model_id: StringName, forced_labels: Array = [], controller: Object = null) -> PowerSource:
	var md := PowerModels.get_model(model_id)
	var s := PowerSource.new()
	s.id = _next_source_id
	_next_source_id += 1
	s.model = model_id
	var labels: Array = forced_labels if not forced_labels.is_empty() else _alloc_labels(int(md.outputs))
	var suffix: Array = md.suffix
	for i in labels.size():
		var o := PowerOutput.new()
		o.label = int(labels[i])
		o.v_max = float(md.v_max)
		o.i_max = float(md.i_max)
		o.suffix = String(suffix[i]) if i < suffix.size() else ""
		s.outputs.append(o)
	s.add_controller(controller)
	sources.append(s)
	_rebuild_index()
	_sync_view()
	sources_changed.emit()
	return s


func _rebuild_index() -> void:
	_label_index.clear()
	for s in sources:
		for o in s.outputs:
			_label_index[o.label] = [s, o]


## Зарегистрировать источник за хозяином (панель или сущность). Свободный источник той же модели забирается
## (старт с одной панелью, смена дизайна панели: питание не пропадает и не дублируется), иначе создаётся новый
func register_source(model_id: StringName, owner_obj: Object = null) -> PowerSource:
	if not PowerModels.has_model(model_id):
		model_id = PowerModels.MULTI
	for s in sources:
		if s.model == model_id and s.is_free():
			s.add_controller(owner_obj)
			return s
	return _create_source(model_id, [], owner_obj)


## XX claude-wire W10j: подключить ещё одного управляющего к источнику на столе (2D-панель берёт 3D-пульт). Первый подключённый
## остаётся хозяином. false: источника на столе нет или управляющий не задан
func attach_controller(src: PowerSource, controller) -> bool:
	if src == null or not sources.has(src) or not is_instance_valid(controller):
		return false
	src.add_controller(controller)
	return true


## Отключить одного управляющего. Источник остаётся на столе со своими командами; без управляющих он свободен
func detach_controller(src: PowerSource, controller) -> void:
	if src != null:
		src.remove_controller(controller)


## Все управляющие отпускают источник. Без управляющих это «виртуальный пульт стола игрока»: следующая панель той же модели
## его заберёт. Полное удаление: remove_source (3D, D4)
func unregister_source(src: PowerSource) -> void:
	if src != null:
		src.controllers.clear()


func remove_source(src: PowerSource) -> void:
	if src == null or not sources.has(src):
		return
	sources.erase(src)
	_rebuild_index()
	_sync_view()
	_refresh_all()
	sources_changed.emit()


## Источнику сущности (3D-пульт) после загрузки возвращают номер и метки из сейва. Источник создан с новыми метками
## при сборке сущности, загрузка вернёт прежние, и PGM.load_state опознает его по id
func restore_source_identity(src: PowerSource, id: int, labels: Array) -> void:
	if src == null or not sources.has(src) or labels.size() != src.outputs.size():
		return
	src.id = id
	for i in labels.size():
		src.outputs[i].label = int(labels[i])
	_next_source_id = maxi(_next_source_id, id + 1)
	_rebuild_index()
	sources_changed.emit()


# --- 3D-ПУЛЬТЫ ДЛЯ 2D-ПАНЕЛИ (W10k) ---

## XX claude-wire W10k: 3D-пульт на столе, который держит источник. null: это не источник пульта (виртуальный, удалён, призрак)
func pult_of(src: PowerSource) -> C_PowerSource:
	if src == null or not sources.has(src):
		return null
	for c in src.controllers:
		if is_instance_valid(c) and c is C_PowerSource:
			var p := c as C_PowerSource
			if is_instance_valid(p.entity) and not p.entity.is_queued_for_deletion():
				return p
	return null


## Источники 3D-пультов на столе по номеру источника: ими может управлять 2D-панель
func pult_sources() -> Array[PowerSource]:
	var res: Array[PowerSource] = []
	for s in sources:
		if pult_of(s) != null:
			res.append(s)
	res.sort_custom(func(a: PowerSource, b: PowerSource) -> bool: return a.id < b.id)
	return res


## Источник 3D-пульта с номером id, null: такого пульта на столе нет
func pult_source(id: int) -> PowerSource:
	for s in pult_sources():
		if s.id == id:
			return s
	return null


func get_output(label: int) -> PowerOutput:
	return _label_index[label][1] if _label_index.has(label) else null


func get_source_of(label: int) -> PowerSource:
	return _label_index[label][0] if _label_index.has(label) else null


## Все метки выводов по порядку
func all_labels() -> Array[int]:
	var res: Array[int] = []
	for k in _label_index.keys():
		res.append(int(k))
	res.sort()
	return res


## Подпись вывода для списков: «Вывод 3», «Вывод 11 · A»
func label_text(label: int) -> String:
	var o := get_output(label)
	if o == null:
		return "Вывод %d" % label
	return "Вывод %d" % label + (" · " + o.suffix if o.suffix != "" else "")


# --- ИНТЕРФЕЙС ДЛЯ ПУЛЬТА (UI или 3D Entity) ---

## Команда на вывод. label = -1: все выводы источника `source` (или все источники, если null), 0: никуда
func set_command(label: int, value: int, source: PowerSource = null) -> void:
	if label == 0:
		return # Нейтралка
	var outs: Array[PowerOutput] = []
	if label == -1:
		for s in sources:
			if source == null or s == source:
				outs.append_array(s.outputs)
	else:
		var o := get_output(label)
		if o != null and (source == null or get_source_of(label) == source):
			outs.append(o)
	for o in outs:
		o.command = clampi(value, -int(o.v_max), int(o.v_max))
	for o in outs:
		_apply_output(o)

	# ⚡Сигнал для UI
	power_updated.emit(label, value)

	# Подали напряжение в цепь с КЗ или конфликтом: защита отключает вывод
	if value != 0:
		for o in outs:
			_retrip_output(o)


## Совместимость: команда на вывод по метке. -1: все выводы всех источников
func set_power_pwm( _cid: int = 0, _voltage :int = 0) -> void:
	set_command(_cid, _voltage)


## Напряжение на рельсах для метки, % команды со знаком (с учётом аварийного стопа, защиты, сети)
func get_power(_cid: int) -> float:
	if not _label_index.has(_cid):
		return 0.0
	# P0: КЗ полярности обнуляет цепь без отключения вывода (D7)
	if rules.fidelity == DCSRules.Fidelity.P0 and shorted_nets.has(_cid):
		return 0.0
	return PowerSolver.voltage_of(_label_index[_cid][0], _label_index[_cid][1], mains)


## Вывод остановлен: аварийный стоп, защита, источник выключен или нет сети
func is_output_stopped(_cid: int) -> bool:
	if not _label_index.has(_cid):
		return false
	var s: PowerSource = _label_index[_cid][0]
	var o: PowerOutput = _label_index[_cid][1]
	return s.estop or not s.enabled or o.tripped or (rules.supply_required and s.needs_supply() and not mains.on) \
			or (rules.fidelity == DCSRules.Fidelity.P0 and shorted_nets.has(_cid))


## Производное представление, клипы, шейдер полос: всё, что зависит от состояния вывода
func _apply_output(o: PowerOutput) -> void:
	_sync_view()
	var v := get_power(o.label)
	for clip in active_clips:
		if is_instance_valid(clip) and clip.feed_net() == o.label:
			clip.voltage = v
			clip._change_clip_label()
	_update_shader_voltage(o.label, v)


func _sync_view() -> void:
	power_pwm.clear()
	for k in _label_index.keys():
		var o: PowerOutput = _label_index[k][1]
		power_pwm[k] = {"voltage": o.command, "is_stopped": is_output_stopped(int(k))}


## Все выводы: клипы, шейдер, представление (после загрузки, сброса, смены сети)
func _refresh_all() -> void:
	_sync_view()
	for k in _label_index.keys():
		_update_shader_voltage(int(k), get_power(int(k)))
	_refresh_clips()


func _refresh_clips() -> void:
	for clip in active_clips:
		if is_instance_valid(clip):
			clip.refresh_power()


## Метки клипов показывают ток: обновляем с шагом решателя
func _refresh_clip_labels() -> void:
	for clip in active_clips:
		if is_instance_valid(clip):
			clip._change_clip_label()


# ---Хелпер для связи с C_TrackVisual---
func _update_shader_voltage(cid: int, voltage: float) -> void:
	# Материалы контура в кэше: "<cid>_false" / "<cid>_true", у рельсов с нестандартным UV (Track Studio, ATTN_20)
	# с суффиксом "_<scale>_<swap>". Обновляем все варианты по префиксу
	var prefix_normal := str(cid) + "_false"
	var prefix_flipped := str(cid) + "_true"
	for key in C_TrackVisual.power_materials_cache.keys():
		var k := String(key)
		var mat: ShaderMaterial = C_TrackVisual.power_materials_cache[key]
		if k.begins_with(prefix_normal):
			# Передаем напряжение в шейдер
			mat.set_shader_parameter("scroll_speed", voltage * 0.01)
		elif k.begins_with(prefix_flipped):
			# Для перевернутых траков инвертируем скорость/направление
			mat.set_shader_parameter("scroll_speed", -voltage * 0.01)


# --- СТОП, ЗАЩИТА, СЕТЬ ---

## ⚡Аварийный стоп рукой: источник `source` (null: все) без напряжения, команды сохраняются. На защиту не влияет (Q8)
func emergency_stop(_stop : bool, source: PowerSource = null) -> void:
	for s in sources:
		if source != null and s != source:
			continue
		s.estop = _stop
		for o in s.outputs:
			_apply_output(o)
			power_updated.emit(o.label, get_power(o.label))
	# Сняли стоп, а КЗ в цепи осталось: защита отключает вывод снова
	if not _stop:
		_retrip_shorted()


## Включить или выключить питающую сеть (кнопка «Сеть» на панели)
func set_mains(on: bool) -> void:
	if mains.on == on:
		return
	mains.on = on
	_refresh_all()
	for l in all_labels():
		power_updated.emit(l, get_power(l))
	if on:
		_retrip_shorted()


# XX claude-switch. Отключает вывод защитой (КЗ полярности, крестовина, конфликт, перегрузка).
# Сброс: reset_output(метка) или reset_protection()
func trip_contour(_cid: int, reason: String = "") -> void:
	var o := get_output(_cid)
	if o == null or o.tripped:
		return
	PowerSolver.trip(o, reason)
	_apply_output(o)
	power_updated.emit(_cid, 0.0)
	contour_tripped.emit(_cid, reason)
	output_event.emit(_cid, "trip", reason)
	print("⚡ КЗ (", reason, "): контур ", _cid, " отключен")


## Вернуть питание вывода после отключения защитой. Если причина не устранена, защита сработает снова
func reset_output(_cid: int) -> void:
	var o := get_output(_cid)
	if o == null or not o.tripped:
		return
	PowerSolver.reset(o)
	_apply_output(o)
	power_updated.emit(_cid, get_power(_cid))
	output_event.emit(_cid, "clear", "")
	if o.command != 0 or mix_nets.has(_cid):   # W10c: смешение держит вывод отключённым и без команды
		_retrip_output(o)


## Прежнее имя
func reset_contour(_cid: int) -> void:
	reset_output(_cid)


# --- ПРАВИЛА (D7) ---

## Применить правила: проводка, конфликт, свет, лимиты решателя, изостыки сборщика, питающая сеть. Пересчитывает сеть
func apply_rules(r: DCSRules) -> void:
	rules = r if r != null else DCSPresets.make(DCSPresets.STANDARD)
	wiring_enabled = rules.wiring_enabled
	wiring_required = rules.wiring_required and wiring_enabled   # W10s: без проводки физическая проводка не может быть обязательной
	conflict_policy = rules.conflict_policy as ConflictPolicy
	load_for_lights = rules.load_for_lights
	PowerSolver.supply_required = rules.supply_required
	_solver.fidelity_limits = rules.fidelity != DCSRules.Fidelity.P0
	_solver.protection = rules.short_protection != DCSRules.ShortProtection.NONE and _solver.fidelity_limits
	_builder.gaps_enabled = rules.gaps_enabled
	if not _solver.protection:
		for s in sources:
			for o in s.outputs:
				if o.tripped:
					PowerSolver.reset(o)
	_trip_at.clear()
	_refresh_all()
	if is_inside_tree():
		_solve_wiring()   # XX claude-wire W10r: правило соединения изменилось, недопустимые провода выпадают или возвращаются
	request_recalculate()
	rules_changed.emit()
	power_tab_updated.emit()


func apply_preset(id: StringName) -> void:
	apply_rules(DCSPresets.make(id))


## XX claude-diff L0: поменять одну опцию правил (страница «Игра»). Пресет пересчитывается по опциям
func set_option(key: StringName, value: Variant) -> void:
	if not DCSRules.OPTION_KEYS.has(key):
		return
	var r := DCSRules.from_dict(rules.to_dict())
	r.set(key, value)
	r.preset = DCSPresets.identify(r)
	apply_rules(r)


## Защита по КЗ полярности и конфликту включена (P1 и выше, не NONE)
func short_protection_on() -> bool:
	return rules.fidelity != DCSRules.Fidelity.P0 and rules.short_protection != DCSRules.ShortProtection.NONE


## ShortProtection.AUTO: сработавший вывод возвращается через DCSRules.AUTO_RESET_S, если КЗ и конфликта больше нет
func _auto_reset_step() -> void:
	if rules.short_protection != DCSRules.ShortProtection.AUTO:
		_trip_at.clear()
		return
	var now := Time.get_ticks_msec()
	for s in sources:
		for o in s.outputs:
			if not o.tripped:
				_trip_at.erase(o.label)
				continue
			if not _trip_at.has(o.label):
				_trip_at[o.label] = now
			elif now - int(_trip_at[o.label]) >= int(DCSRules.AUTO_RESET_S * 1000.0) \
					and not shorted_nets.has(o.label) and not conflict_nets.has(o.label) and not mix_nets.has(o.label):
				_trip_at.erase(o.label)
				reset_output(o.label)


## Сбросить защиту всех выводов источника `source` (null: всех источников)
func reset_protection(source: PowerSource = null) -> void:
	for s in sources:
		if source != null and s != source:
			continue
		for o in s.outputs:
			reset_output(o.label)


## Причина не устранена: КЗ полярности или конфликт выводов (политика TRIP)
func _retrip_output(o: PowerOutput) -> void:
	if o.tripped or not short_protection_on():
		return
	if mix_nets.has(o.label):
		trip_contour(o.label, "mix")   # W10c: смешение отключает вывод и без команды
		return
	if o.command == 0:
		return
	if shorted_nets.has(o.label):
		trip_contour(o.label, "polarity")
	elif conflict_nets.has(o.label):
		trip_contour(o.label, "conflict")


## Выводы с КЗ или конфликтом и поданной командой отключаются защитой
func _retrip_shorted() -> void:
	for cid in shorted_nets.keys():
		var o := get_output(int(cid))
		if o != null:
			_retrip_output(o)
	for cid in conflict_nets.keys():
		var o := get_output(int(cid))
		if o != null:
			_retrip_output(o)


# --- ПОРТЫ ПОТРЕБИТЕЛЕЙ ---

func register_port(port: PowerPort) -> void:
	if port != null and not ports.has(port):
		ports.append(port)


func unregister_port(port: PowerPort) -> void:
	ports.erase(port)


# --- СБРОС И СЕЙВ ---

## Сброс состояния сети: команды 0, аварийный стоп и защита сняты, сеть включена, мертвые клипы убраны.
## Зовут на новой и загруженной партии, иначе в сессии остаются старые значения (ATTN_10 P5)
func reset_state() -> void:
	for s in sources:
		s.estop = false
		s.enabled = true
		s.selected = -1
		for o in s.outputs:
			o.command = 0
			o.current = 0.0
			PowerSolver.reset(o)
	mains.on = true
	bus.load_data({})
	_occupied_prev.clear()
	shorted_nets.clear()
	conflict_nets.clear()
	net_info.clear()
	var alive: Array[C_PowerClip] = []
	for clip in active_clips:
		if is_instance_valid(clip) and is_instance_valid(clip.entity) and not clip.entity.is_queued_for_deletion():
			alive.append(clip)
	active_clips = alive
	_ensure_default_source()
	apply_rules(DCSPresets.make(DCSPresets.STANDARD))   # новая партия: «Стандарт» (D7), сейв перепишет правила в load_state
	_refresh_all()
	state_reset.emit()


## Состояние источников и сети для сейва (SavedGame.power_state)
func save_state() -> Dictionary:
	var arr: Array = []
	for s in sources:
		arr.append(s.save_data())
	return {"version": 2, "sources": arr, "mains": mains.save_data(), "next_id": _next_source_id, "rules": rules.to_dict(), "bus": bus.save_data()}


## Загрузка состояния. Пустой словарь (сейв до D2): остаются нули после reset_state.
## Источники с тем же id и моделью обновляются на месте (панель держит ссылку), остальные создаются
func load_state(d: Dictionary) -> void:
	# Правила: в сейве до D7 их нет, такой макет получает «Стандарт»
	apply_rules(DCSRules.from_dict(d.get("rules", {})) if d.has("rules") else DCSPresets.make(DCSPresets.STANDARD))
	if d.is_empty():
		return
	bus.load_data(d.get("bus", {}))
	mains.load_data(d.get("mains", {}))
	var saved: Array = d.get("sources", [])
	var kept: Array[PowerSource] = []
	for sd: Dictionary in saved:
		var model := StringName(sd.get("model", "multi"))
		if not PowerModels.has_model(model):
			model = PowerModels.MULTI
		var labels: Array = []
		for od: Dictionary in sd.get("outputs", []):
			labels.append(int(od.get("label", 0)))
		var src: PowerSource = null
		for e in sources:
			if e.id == int(sd.get("id", -1)) and e.model == model and not kept.has(e) and e.outputs.size() == labels.size():
				src = e
				break
		if src == null:
			# нет подходящего: перекладываем метки на первый свободный источник той же модели или создаём новый
			for e in sources:
				if e.model == model and not kept.has(e) and e.outputs.size() == labels.size():
					src = e
					break
		if src == null:
			# метки заняты чужими источниками: освобождаем их в индексе перед созданием
			src = _create_source(model, labels)
		else:
			for i in src.outputs.size():
				src.outputs[i].label = int(labels[i])
		src.id = int(sd.get("id", src.id))
		src.enabled = bool(sd.get("enabled", true))
		src.estop = bool(sd.get("estop", false))
		src.selected = int(sd.get("selected", -1))
		var outs: Array = sd.get("outputs", [])
		for i in src.outputs.size():
			src.outputs[i].load_data(outs[i])
		kept.append(src)
	# источники без пары в сейве: свободные удаляются, с панелью обнуляются
	for s in sources.duplicate():
		if kept.has(s):
			continue
		if s.is_free():
			sources.erase(s)
		else:
			s.estop = false
			for o in s.outputs:
				o.command = 0
				PowerSolver.reset(o)
	_next_source_id = maxi(int(d.get("next_id", 1)), _max_source_id() + 1)
	_ensure_default_source()
	_rebuild_index()
	_refresh_all()
	request_recalculate()
	sources_changed.emit()
	state_loaded.emit()


func _max_source_id() -> int:
	var m := 0
	for s in sources:
		m = maxi(m, s.id)
	return m


# --- КЛИПЫ И ЦЕПИ ---

# Создает клип на траке по кнопке инфопанели
func create_power_clip(_entity: Entity, _cid: int, _pressed: bool) -> int:

	# Проверяем: если контур равен 0 (игрок не выбрал конкретный канал) - берем первый свободный
	if _pressed and _cid == 0:
		_cid = get_free_contour_id()
		if _cid == 0:
			return 0   # свободных номеров нет

	#💡 нажата
	if  _pressed:
		# Вешаем C_PowerClip
		var power_clip = C_PowerClip.new()

		#power_clip.net_id = target_contour # set_power сделает
		_entity.add_component(power_clip)

		# Задает электрику в клип из пгм
		power_clip.set_power(_cid, get_power(_cid))

		# Вешаем на трак контур
		_entity.get_comp(C_PowerTrack).net_id = _cid

	else : # отжата
		_entity.remove_component(C_PowerClip)
		# Снимаем контур с трака
		_entity.get_comp(C_PowerTrack).net_id = 0

	return _cid


# --- ИНТЕРФЕЙС ДЛЯ ТОПОЛОГИИ (Вызывается из C_PowerClip ) ---
# Регистрация клипов в сети
func register_clip(_clip):
	if not active_clips.has(_clip):
		active_clips.append(_clip)
		request_recalculate() # запрос пересчета



func unregister_clip(_clip):
	if active_clips.has(_clip):
		active_clips.erase(_clip)
		request_recalculate() # запрос пересчета



# Возвращает список ID контуров, которые СЕЙЧАС заняты
func get_occupied_contours() -> Array[int]:
	var occupied: Array[int] = []
	for clip in active_clips:
		var n: int = clip.feed_net() if is_instance_valid(clip) else 0
		if n > 0 and not n in occupied:
			occupied.append(n)
	return occupied



## Возвращает первую метку вывода, не занятую клипами. Если все заняты, возвращает 0.
func get_free_contour_id() -> int:
	var occupied = get_occupied_contours()
	for id in all_labels():
		if not id in occupied:
			return id
	return 0



# буферный метод, который ждет, пока физика Godot уложит все рельсы на места.
func request_recalculate() -> void:
	if _recalc_pending: return # если ожидание вкл - выход
	_recalc_pending = true
	# Ждем 2 кадра физики, чтобы двойные угловые снапы и Area3D успели обновить overlap
	await get_tree().physics_frame
	await get_tree().physics_frame

	recalculate_grid()
	_recalc_pending = false
	#await get_tree().physics_frame


# Пересчет всей сети: граф цепей, лидеры и конфликты клипов, КЗ полярности. Подробно: RailNetBuilder
func recalculate_grid() -> void:
	# Освобожденные без on_removed клипы (free сущности, тесты) убираем до расчета
	active_clips = active_clips.filter(func(c): return is_instance_valid(c))
	_solve_wiring()
	var t0 := Time.get_ticks_usec()
	var res: Dictionary = _builder.solve(get_tree(), active_clips)
	last_recalc_usec = Time.get_ticks_usec() - t0
	net_info = res.nets
	_track_roots = res.roots

	# Вид обновляем только у тех, у кого цепь, полярность или авария изменились (и у новых траков)
	for e in res.changed:
		if is_instance_valid(e):
			e.send_event("on_power_view_changed", {"active": is_power_layer_active})

	# Метки клипов (конфликт, знак «−»)
	for clip in active_clips:
		if is_instance_valid(clip):
			clip._change_clip_label()

	# КЗ полярности: цепи с напряжением отключаются защитой
	shorted_nets.clear()
	for cid in res.shorts:
		shorted_nets[cid] = true
	# Политика TRIP (Q7): конфликт выводов на одной цепи отключает оба вывода, как КЗ между пультами
	conflict_nets.clear()
	if conflict_policy == ConflictPolicy.TRIP:
		for clip in active_clips:
			if is_instance_valid(clip) and clip.conflict == "label":
				conflict_nets[clip.feed_net()] = true
				conflict_nets[clip.conflict_with] = true
	_retrip_shorted()

	if log_recalc and Global.debug_mode:
		print("PGM: пересчет сети %d мкс, траков в цепях %d, клипов %d" % [last_recalc_usec, _tracks_in_nets(), active_clips.size()])

	power_tab_updated.emit()


## Физическая проводка (DeviceGraph): провода и устройства определяют метку и чётность каждого клипа
## Разбор смешения на островах (W10b): только классификация и сигнал, на расчёт не влияет
func _update_mix() -> void:
	mix_by_island.clear()
	var sig: PackedStringArray = []
	for id in islands.count():
		var a := WireMix.analyze(islands, id)
		if not bool(a["mixed"]):
			continue
		a["id"] = id
		mix_by_island[id] = a
		var ids: Array = []
		for w in islands.wires(id):
			ids.append(int((w as Object).get_instance_id()))
		ids.sort()
		sig.append("%d:%s:%s" % [int(a["class"]), ",".join(PackedStringArray(a["cases"].map(func(c): return str(c)))), ",".join(PackedStringArray(ids.map(func(i): return str(i))))])
	sig.sort()
	var joined := "|".join(sig)
	_apply_mix_reasons()
	_apply_mix_protection()
	if joined != _mix_sig:
		_mix_sig = joined
		mix_changed.emit(mix_by_island.size())


## Защита от смешения включена: «Реалистичная» (FREE), политика ISOLATE или PHYSICAL, защита от КЗ не «Нет» (D-3: без защиты только показ)
func mix_protection_active() -> bool:
	return rules.connect_policy == DCSRules.ConnectPolicy.FREE and short_protection_on()


## XX claude-wire W10d: политика «предсказуемое поведение» (только при соединении любых сетей)
func mix_physical() -> bool:
	return rules.connect_policy == DCSRules.ConnectPolicy.FREE and rules.mix_policy == DCSRules.MixPolicy.PHYSICAL


## Причина «чужая сеть» у потребителей смешанных островов, чей вид не совпадает ни с одним источником острова (W10c)
func _apply_mix_reasons() -> void:
	for t in _mix_reason_terms:
		if is_instance_valid(t):
			(t as PowerTerminal).mix_reason = ""
	_mix_reason_terms.clear()
	if rules.connect_policy != DCSRules.ConnectPolicy.FREE:
		return
	for id in mix_by_island:
		var src_kinds := islands.kinds(id, [PowerTerminal.Role.SRC])
		for t in islands.sinks(id):
			var pt := t as PowerTerminal
			if not src_kinds.has(pt.kind):
				if mix_physical() and pt.kind == PowerTerminal.Kind.ACCESSORY and src_kinds.has(PowerTerminal.Kind.TRACK):
					continue   # W10d: потребитель шины на выводе рельсов питается по модулю напряжения (M2)
				pt.mix_reason = "чужая сеть"
				_mix_reason_terms.append(pt)


## Какие источники острова с M1 отключает защита `mix`. ISOLATE: оба вида. PHYSICAL (W10d): только слабый, сильный держит узел.
## Сила: модуль напряжения вывода рельсов по команде против 12 В включённого вывода шины (выключенный вывод ни с кем не спорит).
## Равны и полярность одна: тока нет, никто не отключается; равны и полярность противоположная: КЗ, отключаются оба.
## Возвращает {"rails": bool, "bus": bool}
func _mix_weak(id: int) -> Dictionary:
	if not mix_physical():
		return {"rails": true, "bus": true}
	var rail := 0.0
	var rail_any := false
	var bus_any := false
	for t in islands.sources(id):
		var pt := t as PowerTerminal
		if pt.kind == PowerTerminal.Kind.TRACK and pt.output_label > 0:
			var v := rail_command_volts(pt.output_label)
			if not rail_any or absf(v) > absf(rail):
				rail = v
			rail_any = true
		elif pt.kind == PowerTerminal.Kind.ACCESSORY:
			var pr = pt.get_meta(&"bus_out", null)
			if pr != null and is_instance_valid(pr[0]) and (pr[0] as C_BusSource).output_on(int(pr[1])) and (pr[0] as C_BusSource).mains_ok():
				bus_any = true
	if not rail_any or not bus_any:
		return {"rails": false, "bus": false}
	var diff := absf(rail) - AccessoryBus.VOLTS
	if absf(diff) <= 0.5:
		return {"rails": rail < 0.0, "bus": rail < 0.0}
	return {"rails": diff < 0.0, "bus": diff > 0.0}


## Защита от смешения (W10c, W10d): в островах с источниками двух сетей питания (M1) выводы отключаются защитой `mix`.
## Когда смешение ушло, отключённое нами возвращается (даже при ручном сбросе: причина устранена)
func _apply_mix_protection() -> void:
	var rails := {}
	var bus := {}
	if mix_protection_active():
		for id in mix_by_island:
			if not (mix_by_island[id]["cases"] as Array).has(WireMix.Case.M1):
				continue
			var weak := _mix_weak(id)
			for t in islands.sources(id):
				var pt := t as PowerTerminal
				if pt.kind == PowerTerminal.Kind.TRACK and pt.output_label > 0:
					if bool(weak["rails"]):
						rails[pt.output_label] = true
				elif pt.kind == PowerTerminal.Kind.ACCESSORY and bool(weak["bus"]):
					var pr = pt.get_meta(&"bus_out", null)
					if pr != null and is_instance_valid(pr[0]):
						bus["%d:%d" % [(pr[0] as Object).get_instance_id(), int(pr[1])]] = pr
	# Новые наборы принимаем до сброса: reset_output смотрит в mix_nets и иначе сразу отключил бы вывод снова (W10d)
	var old_rails := mix_nets
	var old_bus := _mix_bus
	mix_nets = rails
	_mix_bus = bus
	for cid in old_rails.keys():
		if not rails.has(cid):
			var o := get_output(int(cid))
			if o != null and o.tripped and o.trip_reason == "mix":
				reset_output(int(cid))
	for key in old_bus.keys():
		if not bus.has(key):
			var pr = old_bus[key]
			if is_instance_valid(pr[0]):
				(pr[0] as C_BusSource).clear_trip(int(pr[1]))
	_retrip_mix()


## Выводы смешения держатся отключёнными: сброс игроком не помогает, пока провод между сетями есть
func _retrip_mix() -> void:
	for cid in mix_nets.keys():
		var o := get_output(int(cid))
		if o != null and not o.tripped:
			trip_contour(int(cid), "mix")
	for key in _mix_bus.keys():
		var pr = _mix_bus[key]
		if is_instance_valid(pr[0]) and not (pr[0] as C_BusSource).output_tripped(int(pr[1])):
			(pr[0] as C_BusSource).trip_output(int(pr[1]))


## Разбор смешения для острова клеммы или пусто, если клемма не в смешанном острове
func mix_of_terminal(t) -> Dictionary:
	if t == null or not is_instance_valid(t):
		return {}
	var id := islands.island_of(t)
	return mix_by_island.get(id, {}) if id >= 0 else {}


## Разбор смешения для провода (по острову его клемм) или пусто
func mix_of_wire(w: C_Wire) -> Dictionary:
	if w == null or not is_instance_valid(w):
		return {}
	return mix_of_terminal(w.a if is_instance_valid(w.a) else w.b)


func _solve_wiring() -> void:
	get_tree().call_group(&"power_device", "sync_terminals")
	var g := DeviceGraph.new()
	_bus_ties.clear()
	islands = WireIslands.new()   # W10a: новый объект, чтобы не менять острова, на которые кто-то уже смотрит
	for w in get_tree().get_nodes_in_group(&"power_wire"):
		if not wiring_enabled:
			break   # XX claude-wire W10s: проводки нет, всё питается виртуально; провода лежат скрытыми и возвращаются с правилом
		var cw := w as C_Wire
		if cw != null and cw.is_valid_wire() and not cw.is_illegal():   # XX claude-wire W10r: недопустимый по правилам провод ничего не проводит
			g.add_wire(cw.a, cw.b, cw.twist)
			islands.add_wire(cw.a, cw.b, cw)
			if PowerTerminal.is_bus_tie(cw.a, cw.b):   # XX claude-wire W9b
				(_bus_ties.get_or_add(cw.a, []) as Array).append(cw.b)
				(_bus_ties.get_or_add(cw.b, []) as Array).append(cw.a)
	_update_mix()   # XX claude-wire W10b: смешение сетей на островах (показ, без влияния на расчёт)
	for clip in active_clips:
		if not is_instance_valid(clip) or clip.terminal == null or not is_instance_valid(clip.terminal):
			continue
		clip.apply_drive(g.drive(clip.terminal))
	# XX claude-wire W8, W8b: входы потребителей не от рельсов (шина, сеть, сигнал): путь по проводам до источника своего вида
	for n in get_tree().get_nodes_in_group(&"power_input"):
		var inp := n as C_PowerInput
		if inp != null and is_instance_valid(inp.terminal):
			# W10d, PHYSICAL: потребитель шины видит и выводы рельсов (M2)
			var extra: Array = [PowerTerminal.Kind.TRACK] if mix_physical() and inp.kind == PowerTerminal.Kind.ACCESSORY else []
			inp.apply_trace(g.trace(inp.terminal, inp.kind, extra))


func _tracks_in_nets() -> int:
	var n := 0
	for k in net_info:
		n += int(net_info[k].tracks)
	return n



## Опция «Клеммы» боковой панели: показать или скрыть клеммы на объектах (клипы на траках остаются)
func set_terminals_visible(on: bool) -> void:
	if on == terminals_visible:
		return
	terminals_visible = on
	terminals_visibility_changed.emit(on)


# Срабатывает при переключении слоя электрики в топ панели
func toggle_power_layer(state: bool):
	is_power_layer_active = state
	power_layer_toggled.emit(state)
	# Получаем список всех сущностей с C_PowerTrack
	var all_tracks = get_tree().get_nodes_in_group("power_track")
	for track_entity in all_tracks:
		track_entity.send_event("on_power_view_changed", {"active": state})
