class_name InfoSwitchTab extends InfoTab

###########################
## Блок «Стрелка» во вкладке «Настройки» (отладка, XX claude-switch, U5a.4)
###########################
## Встроен в InfoSettingsTab (embed), вид в сцене layouts/blocks/switch.tscn (ATTN_17 §17.10, IP5). Меняет СОСТОЯНИЕ C_Switch в игре, паспорт (SwitchConfig) не трогает.
## Кнопка «Переложить» переехала в подвал InfoPanel (throw_switch).

const SWITCH_REASONS := {
	&"moving": "идет перекладка",
	&"occupied": "на стрелке вагон (замок)",
	&"single_route": "у трака один маршрут",
	&"bad_route": "нет такого маршрута",
	&"manual_only": "стрелка ручная",
	&"remote_only": "стрелка дистанционная",
	&"no_power": "нет питания привода (шина аксессуаров)",
}

const LAYOUT := preload("res://ui/panels/info/layouts/blocks/switch.tscn")
## Подписи списков по значениям C_Switch.Drive и C_Switch.Frog
const CONTROL_ITEMS := ["Ручное (рычаг у носка)", "Дистанционное (пульт, клавиша T)"]
const FROG_ITEMS := ["Пластиковая (КЗ нет)", "Токопроводящая, привязана к пути 0", "Токопроводящая, переключаемая"]

var _sw_route: Label
var _sw_state: Label
var _sw_lock: Label
var _sw_contour: Label
var _sw_frog_at: Label
var _sw_control: OptionButton
var _sw_routing: BaseButton
var _sw_frog: OptionButton
var _sw_syncing := false   # идет программная расстановка виджетов: сигналы не обрабатываем


func _setup() -> void:
	var layout := make_layout_block(LAYOUT)
	_sw_route = layout.get_node("%RouteValue") as Label
	_sw_state = layout.get_node("%StateValue") as Label
	_sw_lock = layout.get_node("%LockValue") as Label
	_sw_contour = layout.get_node("%ContourValue") as Label
	_sw_frog_at = layout.get_node("%FrogValue") as Label
	_sw_control = layout.get_node("%Control") as OptionButton
	_sw_routing = layout.get_node("%Routing") as BaseButton
	_sw_frog = layout.get_node("%FrogMode") as OptionButton
	# в сцене образцы: пункты списков ставит код, их порядок это значения C_Switch
	_sw_control.clear()
	for title: String in CONTROL_ITEMS:
		_sw_control.add_item(title)
	_sw_control.item_selected.connect(_on_switch_control_selected)
	_sw_frog.clear()
	for title: String in FROG_ITEMS:
		_sw_frog.add_item(title)
	_sw_frog.item_selected.connect(_on_switch_frog_selected)
	_sw_routing.toggled.connect(_on_switch_routing_toggled)


func can_show(entity: Entity) -> bool:
	return _switch_of(entity) != null


static func _switch_of(entity: Entity) -> C_Switch:
	if entity == null or entity.has_comp(C_Ghost):
		return null
	return entity.get_comp(C_Switch) as C_Switch


func _get_switch() -> C_Switch:
	return _switch_of(target)


func _on_bind() -> void:
	footer_message(&"switch", "")
	_update_switch_tab()


## Статус стрелки живой: рычаг, привод и пульт меняют положение без участия панели
func refresh() -> void:
	_update_switch_tab()


func _update_switch_tab() -> void:
	var sw := _get_switch()
	if sw == null:
		return
	var pt := target.get_comp(C_PowerTrack) as C_PowerTrack
	var route_txt := "Прямо (0)" if sw.route == 0 else "Ответвление (%d)" % sw.route
	var state_txt := "идет перекладка" if sw.state == C_Switch.State.MOVING else "готова"
	var lock_txt := "на стрелке вагон" if sw.is_occupied() else "свободна"
	var frog_txt := "нет"
	if sw.frog_s.size() >= 2 and sw.frog_s[1] >= 0.0:
		frog_txt = "%.1f ю (прямо), %.1f ю (ответвление)" % [sw.frog_s[0], sw.frog_s[1]]
	_sw_route.text = route_txt
	_sw_state.text = state_txt
	_sw_lock.text = lock_txt
	_sw_contour.text = pt.contour_text() if pt else "-"
	_sw_frog_at.text = frog_txt
	_sw_syncing = true
	_sw_control.select(int(sw.control))
	_sw_routing.set_pressed_no_signal(sw.power_routing)
	_sw_frog.select(int(sw.frog))
	_sw_syncing = false


## «Переложить (в обход рычага)»: кнопка в подвале InfoPanel (там же и показ отказа). Пустая строка: переложено
static func throw_switch(entity: Entity) -> String:
	if _switch_of(entity) == null:
		return "это не стрелка"
	var d := {"route": -1, "source": &"force"}
	entity.send_event("on_switch_request", d)
	if d.get("ok", false):
		return ""
	return "Отказ: %s" % SWITCH_REASONS.get(d.get("reason", &""), String(d.get("reason", &"")))


func _on_switch_control_selected(index: int) -> void:
	var sw := _get_switch()
	if sw and not _sw_syncing:
		sw.set_control(index as C_Switch.Drive)


func _on_switch_routing_toggled(on: bool) -> void:
	var sw := _get_switch()
	if sw and not _sw_syncing:
		sw.set_power_routing(on)


func _on_switch_frog_selected(index: int) -> void:
	var sw := _get_switch()
	if sw and not _sw_syncing:
		sw.set_frog_mode(index as C_Switch.Frog)
