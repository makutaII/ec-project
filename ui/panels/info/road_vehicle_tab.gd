class_name InfoRoadVehicleTab extends InfoTab

# XX claude-car CS4g (новый файл)
###########################
## Блок «Машина» во вкладке «Настройки» (ATTN_28, CS4g)
###########################
## Встроен в InfoSettingsTab (embed), вид в сценах layouts/blocks/road_vehicle.tscn и car_device_card.tscn (ATTN_17 §17.10, IP5). У машины с C_RoadVehicle: состояние, скорость и флаги-магниты. Флаги по умолчанию из паспорта (CarConfig.flags),
## здесь их можно назначить своей машине (bus1, bus2 и так далее): сенсор ловит машину по флагу, который записан в его настройках, и передаёт сигнал в свою группу.

const LAYOUT := preload("res://ui/panels/info/layouts/blocks/road_vehicle.tscn")
const DEVICE_CARD := preload("res://ui/panels/info/layouts/blocks/car_device_card.tscn")

var _info: Label
var _flags: LineEdit
var _syncing := false
var _charge_btn: BaseButton   # XX claude-car CS6 D4: ручная зарядка
var _motor_btn: Button    # ATTN_28: выключатель мотора вне дороги
## XX claude-car CS6 D2: блок «Устройства» (карточки по списку C_RoadVehicle.devices, перестраиваются по devices_version)
var _dev_list: Control
var _dev_add: OptionButton
var _dev_reset: BaseButton
var _dev_hint: Label
var _dev_empty: Control
var _dev_ver := -1
## Свет машины: по строке на группу ламп (C_CarSignals)
var _light_box: Control
var _power_btn: BaseButton


func _setup() -> void:
	var layout := make_layout_block(LAYOUT)
	_info = layout.get_node("%Info") as Label
	_flags = layout.get_node("%Flags") as LineEdit
	_flags.text_submitted.connect(_on_flags_submitted)
	_flags.focus_exited.connect(_on_flags_exited)
	(layout.get_node("%FlagsReset") as BaseButton).pressed.connect(_on_reset_pressed)
	_charge_btn = layout.get_node("%Charge") as BaseButton
	_charge_btn.pressed.connect(func() -> void:
		var vv := _veh()
		if vv != null:
			vv.set_charge(1.0))
	_motor_btn = layout.get_node("%Motor") as Button
	_motor_btn.pressed.connect(func() -> void:
		var vv := _veh()
		if vv != null:
			vv.set_table_motor(not vv.table_motor_running())
			refresh())
	_power_btn = layout.get_node("%Power") as BaseButton
	_power_btn.toggled.connect(func(on: bool) -> void:
		var vv := _veh()
		if vv != null:
			vv.power_on = on)
	(layout.get_node("%Reverse") as BaseButton).pressed.connect(func() -> void:
		var vv := _veh()
		if vv != null and not vv.start_reverse():
			Toasts.say("Задний ход: машина должна быть на дороге с тянущим мотором", Toasts.WARN))
	_light_box = layout.get_node("%LightBox") as Control
	_dev_hint = layout.get_node("%DevHint") as Label
	_dev_empty = layout.get_node("%DevEmpty") as Control
	_dev_list = layout.get_node("%DevList") as Control
	_dev_add = layout.get_node("%DevAdd") as OptionButton
	(layout.get_node("%DevInstall") as BaseButton).pressed.connect(_on_dev_add_pressed)
	_dev_reset = layout.get_node("%DevReset") as BaseButton
	_dev_reset.pressed.connect(_on_dev_reset_pressed)


func can_show(entity: Entity) -> bool:
	return entity != null and not entity.has_comp(C_Ghost) and entity.has_comp(C_RoadVehicle)


func _veh() -> C_RoadVehicle:
	return target.get_comp(C_RoadVehicle) as C_RoadVehicle if target != null else null


func _on_bind() -> void:
	_sync_flags()
	_dev_ver = -1
	_rebuild_lights()
	refresh()


func refresh() -> void:
	var v := _veh()
	if v == null:
		return
	var mode_text := "едет"
	match v.mode:
		C_RoadVehicle.Mode.OFF_ROAD:
			mode_text = "не на дороге"
		C_RoadVehicle.Mode.FREE:
			mode_text = "вне провода"
		C_RoadVehicle.Mode.HALTED:
			mode_text = "стоит" + (" (держит навес)" if v.halt_reason == &"control" else " (конец дороги)")
		C_RoadVehicle.Mode.CRASHED:
			mode_text = "авария"
	var text := "%s, скорость %.1f ю/с" % [mode_text, v.speed]
	if not v.motor_on():
		text += "\nМотор отключён: %s" % ("защита" if v.motor_cut == &"protection" else String(v.motor_cut))
	elif v.mode == C_RoadVehicle.Mode.CRASHED:
		text += "\nМотор тянет, колёса буксуют"
	if v.mode == C_RoadVehicle.Mode.DRIVING and not v.why.is_empty():   # S1: что сейчас ограничивает скорость (-: нет ограничения)
		var parts: PackedStringArray = []
		for k in ["curve", "follow", "merge", "control", "ahead"]:
			var w := float(v.why.get(k, -1.0))
			parts.append("%s %s" % [k, "-" if w < 0.0 else "%.1f" % w])
		text += "\nОграничения: " + " ".join(parts)
		var by := String(v.why.get("by", ""))   # C2: какое ограничение сработало (минимум)
		if by != "":
			text += "\nОграничивает: %s (%s)" % [by, String(v.why.get("kind", ""))]
	if not v.crash.is_empty():
		text += "\n" + v.crash_text()
	if v.magnet_limit > 0.0:
		text += "\nПредел скорости по магниту: %.1f ю/с" % v.magnet_limit
	if v.motor_cut == &"stop":
		text += "\nСтоит по магниту, ещё %.0f с" % ceilf(v.magnet_hold_t)
	if v.reads_magnets():
		text += "\nМагниты читает (датчик Холла)"
	if v.battery_on():
		text += "\nЗаряд: %d %%%s" % [roundi(v.charge() * 100.0), " (разряжена, мотор отключён)" if v.motor_cut == &"battery" else ""]
	else:
		text += "\nАккумулятор: не расходуется"
	_power_btn.set_pressed_no_signal(v.power_on)
	_charge_btn.visible = v.battery_on()
	_motor_btn.visible = v.has_table_motor()
	_motor_btn.text = "Выключить мотор" if v.table_motor_running() else "Включить мотор"
	match v.distance_mode():
		&"help":
			text += "\nДистанция: по помощи или цифровой системе"
		&"ir":
			text += "\nДистанция: ИК-датчик, дальность %.0f ю" % v.ir_config().range_dist
		_:
			text += "\nДистанция: не держит (слепая)"
	var cf := CarConfig.from_entity(v.entity)
	if cf != null and v.max_speed() < cf.max_speed - 0.001:
		text += "\nПредел скорости %.1f ю/с (паспорт %.1f, ограничитель)" % [v.max_speed(), cf.max_speed]
	_info.text = text
	if v.devices_version != _dev_ver:
		_rebuild_devices(v)


# ==========================================
# Свет машины
# ==========================================

func _signals() -> C_CarSignals:
	return target.get_comp(C_CarSignals) as C_CarSignals if target != null else null


func _rebuild_lights() -> void:
	for c in _light_box.get_children():
		_light_box.remove_child(c)
		c.queue_free()
	var sig := _signals()
	if sig == null:
		return
	var groups := CarLights.groups_of(sig.roles)
	if sig.roles.is_empty():
		return
	block_heading(_light_box, "Свет")
	for g in groups:
		InfoSectionView.list_row(_light_box, CarLights.GROUP_TITLES[g], ["Авто", "Вкл", "Выкл"],   # порядок CarLights.Mode
				sig.mode_of(g), _on_light_mode.bind(g))
	_add_gain_rows(sig)


## Яркость по группам ламп, как слайдеры света у вагона
func _add_gain_rows(sig: C_CarSignals) -> void:
	_light_box.add_child(InfoSectionView.make_head("Яркость"))
	for g in CarLights.GAIN_GROUPS:
		if not sig.roles.any(func(id: StringName) -> bool: return CarLights.gain_group(String(id)) == g):
			continue
		var row := (InfoSectionView.ROWS[&"slider"] as PackedScene).instantiate() as InfoRow
		row.caption = CarLights.GAIN_TITLES[g]
		var spin := row.get_node_or_null("%Spin") as Control
		if spin != null:
			spin.hide()
		var slider := row.get_node("%Control") as Range
		slider.max_value = LightConfig.GAIN_MAX
		slider.step = 0.05
		slider.set_value_no_signal(sig.gain_of(g))
		slider.value_changed.connect(func(v: float) -> void:
			var s := _signals()
			if s != null:
				s.set_gain(g, v))
		_light_box.add_child(row)


func _on_light_mode(index: int, group: StringName) -> void:
	var sig := _signals()
	if sig != null:
		sig.set_mode(group, index)


# ==========================================
# Устройства машины (CS6 D2)
# ==========================================

func _rebuild_devices(v: C_RoadVehicle) -> void:
	_dev_ver = v.devices_version
	for c in _dev_list.get_children():
		c.queue_free()
	var list := v.devices()
	_dev_hint.text = ("Устройства назначены в игре." if v.has_custom_devices() else "Устройства из паспорта.") \
			+ (" Цифровая машина." if v.is_digital() else " Аналоговая машина, слепая.")
	_dev_empty.visible = list.is_empty()
	for d in list:
		_dev_list.add_child(_build_device(v, d))
	_dev_add.clear()
	for k in CarDeviceConfig.KINDS:
		if not v.has_device(k):
			_dev_add.add_item(String(CarDeviceConfig.NAMES[k]))
			_dev_add.set_item_metadata(_dev_add.item_count - 1, k)
	_dev_add.disabled = _dev_add.item_count == 0
	_dev_reset.disabled = not v.has_custom_devices()


func _build_device(v: C_RoadVehicle, d: CarDeviceConfig) -> Control:
	var card := DEVICE_CARD.instantiate() as Control
	(card.get_node("%Title") as Label).text = String(CarDeviceConfig.NAMES.get(d.kind(), d.kind()))
	(card.get_node("%Remove") as BaseButton).pressed.connect(_on_dev_remove_pressed.bind(d.kind()))
	(card.get_node("%Hint") as Label).text = String(CarDeviceConfig.HINTS.get(d.kind(), ""))
	var params := card.get_node("%Params") as Control
	for p in d.params():
		var cb := _on_dev_param.bind(d.kind(), p.key)
		if p.type == &"bool":
			InfoSectionView.check_row(params, String(p.title), bool(d.get(p.key)), cb)
		else:
			InfoSectionView.spin_row(params, String(p.title), float(d.get(p.key)), float(p.min), float(p.max), float(p.step), cb)
	return card


func _on_dev_param(value: Variant, kind: StringName, key: StringName) -> void:
	var v := _veh()
	if v != null:
		v.set_device_param(kind, key, value)
		_dev_ver = v.devices_version   # свои правки панель не перестраивает: иначе у поля теряется фокус


func _on_dev_add_pressed() -> void:
	var v := _veh()
	if v == null or _dev_add.item_count == 0 or _dev_add.selected < 0:
		return
	v.add_device(_dev_add.get_item_metadata(_dev_add.selected))
	_rebuild_devices(v)


func _on_dev_remove_pressed(kind: StringName) -> void:
	var v := _veh()
	if v != null:
		v.remove_device(kind)
		_rebuild_devices(v)


func _on_dev_reset_pressed() -> void:
	var v := _veh()
	if v != null:
		v.clear_custom_devices()
		_rebuild_devices(v)


## Поле флагов показывает действующие флаги, подсказка говорит, откуда они
func _sync_flags() -> void:
	var v := _veh()
	if v == null:
		return
	_syncing = true
	var names: PackedStringArray = []
	for f in v.flags():
		names.append(String(f))
	_flags.text = ", ".join(names)
	var cf := CarConfig.from_entity(v.entity)
	var passport: PackedStringArray = []
	if cf != null:
		for f in cf.flags:
			passport.append(String(f))
	_flags.placeholder_text = "без флага"
	_flags.tooltip_text = "Флаги назначены в игре. В паспорте: %s" % (", ".join(passport) if not passport.is_empty() else "нет") if v.has_custom_flags() \
			else "Флаги из паспорта. Впишите свои через запятую (bus1, bus2): они заменят паспортные, пусто значит без флага"
	_syncing = false


func _apply(text: String) -> void:
	var v := _veh()
	if _syncing or v == null:
		return
	v.set_custom_flags(C_RoadVehicle.parse_flags(text))
	_sync_flags()


func _on_flags_submitted(text: String) -> void:
	_apply(text)


func _on_flags_exited() -> void:
	var v := _veh()
	if v == null:
		return
	# Фокус ушёл без правки не должен превращать паспортные флаги в назначенные
	var shown: PackedStringArray = []
	for f in v.flags():
		shown.append(String(f))
	if _flags.text.strip_edges() != ", ".join(shown):
		_apply(_flags.text)


func _on_reset_pressed() -> void:
	var v := _veh()
	if v == null:
		return
	v.clear_custom_flags()
	_sync_flags()
