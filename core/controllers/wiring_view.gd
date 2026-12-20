class_name WiringView extends Node

# XX claude-wire W3 (новый файл), W4: вид «Монтаж» внутри Operate, W9c: три сети вместо «Монтаж», «Схема» отдельно
#####################
## WiringView. Что показано на столе в Operate (ATTN_23 §23.9)
#####################
## Кнопки в полосе действий ToolDock (ToolbarController): «Плита», «Траки», «Шина», «Дороги», «Схема». Кнопки «Монтаж» нет:
## все пять работают независимо в любое время в Operate, по умолчанию всё показано, вид как в обычной игре.
##
## Сеть (Net) это один вид проводки. Выключенная сеть прячет три вещи: потребителей, провода и источники своего вида.
##   TRACK  «Траки»: пути, поезда (рельсы питают их), пульты и блоки с клеммами рельсов, провода рельсов (красно-чёрные);
##   BUS    «Шина»: потребители шины (дом, фонарь), пульт шины, блоки и клеммники в режиме шины, провода шины (синие) и сигналов;
##   ROAD   «Дороги»: дороги, машины, контроллер дорог, фиолетовые провода связи.
## Что к какой сети относится, решают клеммы PowerTerminal сущности (вид клеммы) и категория (track, train, road). Сущность с клеммами
## нескольких сетей прячется, только когда выключены все её сети. Сущность без сети (пульт без клемм, плита) сетями не прячется.
## Провод относится к сети по виду клеммы на его конце.
##
## «Схема» прячет всё, что нельзя подключить к питанию: поезда, здания без клеммы, декор, воду, машины, листы пенопласта, а также
## рельеф (шпатлёвка FieldView, это узел TGM, не сущность). Остаются пути (дорога и рельсы), блоки и пульты,
## провода и всё, у чего есть клемма. «Плита» это отдельная кнопка (LYM.plate_visible), схема её не трогает.
##
## Прячет через Entity.visible: коллизии, физика и логика не меняются. Чтобы скрытое не ловило мышь, пока вид не по умолчанию
## (LYM.wiring_active), ToolController.get_mouse_ray пропускает невидимые коллайдеры, SelectTool выбирает только пульты, блоки и провода,
## блоки ставятся на низ плиты и на раму (Mount). Выход из Operate возвращает всё: плита показана, скрытые объекты видны (с прежней
## видимостью, если её ставил кто-то другой), сети включены, схема выключена. Состояние в сейв не пишется.
## Слой питания (кнопка «Слой питания» в боковой панели) вид не трогает: его игрок включает сам.

## ⚡Сигнал: сменился вид (плита, сеть или схема)
signal view_changed

enum Net { TRACK, BUS, ROAD }

## Названия кнопок
const NET_TITLES := {Net.TRACK: "Траки", Net.BUS: "Шина", Net.ROAD: "Дороги"}
const META_PREV := &"_wiring_prev_visible"
## Режим, внутри которого живёт вид
const HOST_MODE := &"operate"
## Категории, которые можно подключить к питанию сами по себе (вместе с тем, у чего есть клемма или провод)
const CONNECTABLE_CATEGORIES: Array[StringName] = [&"track", &"road", &"dc_controller", &"table"]

## Сеть показана
var shown := {Net.TRACK: true, Net.BUS: true, Net.ROAD: true}
## «Схема» включена
var scheme := false
## Где лежат сущности (ToolController.entities_root)
var entities_root: Node3D

var _hidden: Dictionary = {}   # Entity -> true: кого спрятал вид
var _terrain_hidden := false
var _refresh_queued := false


func _ready() -> void:
	LYM.plate_visible_changed.connect(_on_plate_changed)
	PGM.rules_changed.connect(_apply)   # XX claude-wire W10s: правила без проводки прячут провода
	if entities_root != null:
		entities_root.child_entered_tree.connect(_on_entity_entered)   # новый провод, машина: прячется по текущему виду


func _unhandled_input(event: InputEvent) -> void:
	if Global.current_mode != HOST_MODE or UIPointer.modal_open():
		return
	if Actions.pressed(event, &"plate_toggle"):
		LYM.set_plate_visible(not LYM.plate_visible)
		get_viewport().set_input_as_handled()


## Зовёт ToolController при смене режима: вне Operate всё возвращается
func on_mode_changed(mode: StringName) -> void:
	if mode != HOST_MODE:
		reset()


## Вид не по умолчанию: плита скрыта, схема включена или выключена какая-то сеть
func is_filtering() -> bool:
	return scheme or not LYM.plate_visible or not is_all_shown()


func is_all_shown() -> bool:
	for net in shown:
		if not shown[net]:
			return false
	return true


func is_net_shown(net: int) -> bool:
	return bool(shown.get(net, true))


func set_net_shown(net: int, on: bool) -> void:
	if is_net_shown(net) == on:
		return
	shown[net] = on
	_changed()


func set_scheme(on: bool) -> void:
	if on == scheme:
		return
	scheme = on
	_changed()


## Всё по умолчанию: плита показана, сети включены, схема выключена, скрытое возвращено
func reset() -> void:
	var was := scheme or not is_all_shown() or not _hidden.is_empty() or _terrain_hidden
	scheme = false
	for net in shown:
		shown[net] = true
	LYM.set_plate_visible(true)
	if was:
		_changed()
	else:
		_sync_flag()


## Применить вид заново (новые сущности, сменились клеммы)
func refresh() -> void:
	_apply()


func _changed() -> void:
	_apply()
	_sync_flag()
	view_changed.emit()


func _sync_flag() -> void:
	LYM.wiring_active = is_filtering()


func _on_plate_changed(_on: bool) -> void:
	_sync_flag()
	view_changed.emit()


func _on_entity_entered(_node: Node) -> void:
	if _refresh_queued or not (scheme or not is_all_shown() or not PGM.wiring_enabled):
		return
	_refresh_queued = true
	_deferred_refresh.call_deferred()


func _deferred_refresh() -> void:
	_refresh_queued = false
	if is_inside_tree() and (scheme or not is_all_shown() or not PGM.wiring_enabled):
		_apply()


# ==============================================
# Сети и «Схема»
# ==============================================

## Сеть по виду клеммы. Сигналы и шина аксессуаров вместе («Шина»), сеть к пульту (SUPPLY) к рельсам
static func net_of_kind(kind: int) -> int:
	match kind:
		PowerTerminal.Kind.ACCESSORY, PowerTerminal.Kind.SIGNAL:
			return Net.BUS
		PowerTerminal.Kind.ROAD:
			return Net.ROAD
	return Net.TRACK


## Маска сетей (бит 1 << Net), к которым относится сущность. 0: ни к одной. hosts: Entity -> маска по её клеммам (_terminal_hosts)
static func nets_mask(e: Entity, hosts: Dictionary) -> int:
	var mask: int = hosts.get(e, 0)
	var wire := e.get_comp(C_Wire) as C_Wire
	if wire != null:
		for t in [wire.a, wire.b]:
			if is_instance_valid(t):
				mask |= 1 << net_of_kind((t as PowerTerminal).kind)
	match GroupSelection.category_of(e):
		&"track", &"train":
			mask |= 1 << Net.TRACK   # рельсы и то, что по ним едет
		&"road":
			mask |= 1 << Net.ROAD   # дорога и машины
	return mask


## Можно ли подключить к питанию: клемма, провод, прибор, дорога и рельсы (клип ставится на любой трак). Машина и поезд нет
static func is_connectable(e: Entity, hosts: Dictionary) -> bool:
	if hosts.has(e) or e.has_comp(C_Wire) or e.has_comp(C_PowerSource) or e.has_comp(C_PowerDevice) \
			or e.has_comp(C_PowerInput) or e.has_comp(C_TableSection):
		return true
	if e.has_comp(C_RoadVehicle):
		return false
	return CONNECTABLE_CATEGORIES.has(GroupSelection.category_of(e))


## Entity -> маска сетей по клеммам, которые стоят на этой сущности
func _terminal_hosts() -> Dictionary:
	var hosts := {}
	for n in get_tree().get_nodes_in_group(&"power_terminal"):
		var t := n as PowerTerminal
		if t == null or t.host == null or not is_instance_valid(t.host):
			continue
		hosts[t.host] = int(hosts.get(t.host, 0)) | (1 << net_of_kind(t.kind))
	return hosts


func _enabled_mask() -> int:
	var m := 0
	for net in shown:
		if shown[net]:
			m |= 1 << net
	return m


func _should_hide(e: Entity, hosts: Dictionary, enabled: int) -> bool:
	if e.has_comp(C_TableSection):
		return false   # плита: кнопка «Плита»
	if not PGM.wiring_enabled and e.has_comp(C_Wire):
		return true   # XX claude-wire W10s: проводки нет («Простая»): провода скрыты в любом виде
	if scheme and not is_connectable(e, hosts):
		return true
	var mask := nets_mask(e, hosts)
	return mask != 0 and (mask & enabled) == 0


func _apply() -> void:
	if not is_inside_tree():
		return
	var want := {}
	if entities_root != null:
		var hosts := _terminal_hosts()
		var enabled := _enabled_mask()
		for child in entities_root.get_children():
			var e := child as Entity
			if e == null or e.is_queued_for_deletion() or e.has_comp(C_Ghost):
				continue
			if not e.visible and not _hidden.has(e):
				continue   # скрыт кем-то другим: вид его не трогает
			if _should_hide(e, hosts, enabled):
				want[e] = true
	for e in _hidden.keys():
		if not want.has(e):
			_show(e)
	for e in want.keys():
		if not _hidden.has(e):
			e.set_meta(META_PREV, true)
			e.visible = false
			_hidden[e] = true
	_apply_terrain()


func _show(e: Entity) -> void:
	_hidden.erase(e)
	if is_instance_valid(e):
		e.visible = bool(e.get_meta(META_PREV, true))
		e.remove_meta(META_PREV)


## Рельеф это не сущность: шпатлёвка (FieldView) лежит узлом в TGM. Коллизия рельефа не меняется
func _apply_terrain() -> void:
	if scheme == _terrain_hidden:
		return
	_terrain_hidden = scheme
	for n in [TGM.field_view]:
		if is_instance_valid(n):
			(n as Node3D).visible = not scheme
