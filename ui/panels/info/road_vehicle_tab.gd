class_name InfoRoadVehicleTab extends InfoTab

# XX claude-car CS4g (новый файл)
###########################
## Блок «Машина» во вкладке «Настройки» (ATTN_28, CS4g)
###########################
## Встроен в InfoSettingsTab (embed), создаётся кодом. У машины с C_RoadVehicle: состояние, скорость и флаги-магниты. Флаги по умолчанию из паспорта (CarConfig.flags),
## здесь их можно назначить своей машине (bus1, bus2 и так далее): сенсор ловит машину по флагу, который записан в его настройках, и передаёт сигнал в свою группу.

var _info: Label
var _flags: LineEdit
var _syncing := false
var _charge_btn: Button   # XX claude-car CS6 D4: ручная зарядка
var _motor_btn: Button    # ATTN_28: выключатель мотора вне дороги
## XX claude-car CS6 D2: блок «Устройства» (карточки по списку C_RoadVehicle.devices, перестраиваются по devices_version)
var _dev_list: VBoxContainer
var _dev_add: OptionButton
var _dev_reset: Button
var _dev_hint: Label
var _dev_ver := -1
## Свет машины: по строке на группу ламп (C_CarSignals)
var _light_box: VBoxContainer
var _light_opts: Dictionary = {}   # StringName группы -> OptionButton
var _power_btn: CheckButton


func _setup() -> void:
	var box := make_page("Машина")
	block_heading(box, "Машина")
	_info = Label.new()
	_info.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_info.custom_minimum_size = Vector2(120, 0)
	box.add_child(_info)
	var row := HBoxContainer.new()
	var lab := Label.new()
	lab.text = "Флаги"
	row.add_child(lab)
	_flags = LineEdit.new()
	_flags.custom_minimum_size.x = 140.0
	_flags.text_submitted.connect(_on_flags_submitted)
	_flags.focus_exited.connect(_on_flags_exited)
	row.add_child(_flags)
	box.add_child(row)
	var reset := Button.new()
	reset.text = "Флаги как в паспорте"
	reset.tooltip_text = "Возвращает флаги из паспорта машины (CarConfig.flags)"
	reset.pressed.connect(_on_reset_pressed)
	box.add_child(reset)
	_charge_btn = Button.new()
	_charge_btn.text = "Зарядить аккумулятор"
	_charge_btn.tooltip_text = "Ручная зарядка: заряд до 100 %"
	_charge_btn.pressed.connect(func() -> void:
		var vv := _veh()
		if vv != null:
			vv.set_charge(1.0))
	box.add_child(_charge_btn)
	_motor_btn = Button.new()
	_motor_btn.tooltip_text = "Мотор машины вне дороги: включённый толкает её по столу"
	_motor_btn.pressed.connect(func() -> void:
		var vv := _veh()
		if vv != null:
			vv.set_table_motor(not vv.table_motor_running())
			refresh())
	box.add_child(_motor_btn)
	_power_btn = CheckButton.new()
	_power_btn.text = "Машина включена"
	_power_btn.tooltip_text = "Выключатель: выключенная машина не едет и не светит. То же кликом по выключателю на крыше выделенной машины"
	_power_btn.toggled.connect(func(on: bool) -> void:
		var vv := _veh()
		if vv != null:
			vv.power_on = on)
	box.add_child(_power_btn)
	var back := Button.new()
	back.text = "Сдать назад"
	back.tooltip_text = "Короткий задний ход по той же полосе, потом машина едет дальше. Того, что сзади, она не видит"
	back.pressed.connect(func() -> void:
		var vv := _veh()
		if vv != null and not vv.start_reverse():
			Toasts.say("Задний ход: машина должна быть на дороге с тянущим мотором", Toasts.WARN))
	box.add_child(back)
	_light_box = VBoxContainer.new()
	box.add_child(_light_box)
	# XX claude-car CS6 D2: устройства машины
	block_heading(box, "Устройства машины")
	_dev_hint = Label.new()
	_dev_hint.theme_type_variation = &"LabelDim"
	_dev_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_dev_hint.custom_minimum_size = Vector2(120, 0)
	box.add_child(_dev_hint)
	_dev_list = VBoxContainer.new()
	_dev_list.add_theme_constant_override("separation", 8)
	box.add_child(_dev_list)
	var arow := HBoxContainer.new()
	_dev_add = OptionButton.new()
	arow.add_child(_dev_add)
	var abtn := Button.new()
	abtn.text = "Установить"
	abtn.pressed.connect(_on_dev_add_pressed)
	arow.add_child(abtn)
	box.add_child(arow)
	_dev_reset = Button.new()
	_dev_reset.text = "Устройства как в паспорте"
	_dev_reset.pressed.connect(_on_dev_reset_pressed)
	box.add_child(_dev_reset)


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
	_light_opts.clear()
	var sig := _signals()
	if sig == null:
		return
	var groups := CarLights.groups_of(sig.roles)
	if sig.roles.is_empty():
		return
	block_heading(_light_box, "Свет")
	for g in groups:
		var row := HBoxContainer.new()
		var lab := Label.new()
		lab.text = CarLights.GROUP_TITLES[g]
		lab.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(lab)
		var opt := OptionButton.new()
		for t in ["Авто", "Вкл", "Выкл"]:   # порядок CarLights.Mode
			opt.add_item(t)
		opt.select(sig.mode_of(g))
		opt.item_selected.connect(_on_light_mode.bind(g))
		row.add_child(opt)
		_light_box.add_child(row)
		_light_opts[g] = opt
	_add_gain_rows(sig)


## Яркость по группам ламп, как слайдеры света у вагона
func _add_gain_rows(sig: C_CarSignals) -> void:
	var head := Label.new()
	head.text = "Яркость"
	head.theme_type_variation = &"LabelDim"
	_light_box.add_child(head)
	for g in CarLights.GAIN_GROUPS:
		if not sig.roles.any(func(id: StringName) -> bool: return CarLights.gain_group(String(id)) == g):
			continue
		var row := HBoxContainer.new()
		var lab := Label.new()
		lab.text = CarLights.GAIN_TITLES[g]
		lab.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(lab)
		var slider := HSlider.new()
		slider.max_value = LightConfig.GAIN_MAX
		slider.step = 0.05
		slider.custom_minimum_size.x = 80
		slider.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		slider.set_value_no_signal(sig.gain_of(g))
		slider.value_changed.connect(func(v: float) -> void:
			var s := _signals()
			if s != null:
				s.set_gain(g, v))
		row.add_child(slider)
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
	if list.is_empty():
		var empty := Label.new()
		empty.text = "Устройств нет"
		empty.theme_type_variation = &"LabelDim"
		_dev_list.add_child(empty)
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
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 2)
	var head := HBoxContainer.new()
	var name_l := Label.new()
	name_l.text = String(CarDeviceConfig.NAMES.get(d.kind(), d.kind()))
	name_l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(name_l)
	var del := Button.new()
	del.text = "Снять"
	del.pressed.connect(_on_dev_remove_pressed.bind(d.kind()))
	head.add_child(del)
	box.add_child(head)
	var hint := Label.new()
	hint.text = String(CarDeviceConfig.HINTS.get(d.kind(), ""))
	hint.theme_type_variation = &"LabelDim"
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	hint.custom_minimum_size = Vector2(120, 0)
	box.add_child(hint)
	for p in d.params():
		var row := HBoxContainer.new()
		if p.type == &"bool":
			var cb := CheckBox.new()
			cb.text = String(p.title)
			cb.button_pressed = bool(d.get(p.key))
			cb.toggled.connect(_on_dev_param.bind(d.kind(), p.key))
			row.add_child(cb)
		else:
			var lab := Label.new()
			lab.text = String(p.title)
			lab.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			row.add_child(lab)
			var sp := SpinBox.new()
			sp.min_value = float(p.min)
			sp.max_value = float(p.max)
			sp.step = float(p.step)
			sp.value = float(d.get(p.key))
			sp.value_changed.connect(_on_dev_param.bind(d.kind(), p.key))
			row.add_child(sp)
		box.add_child(row)
	return box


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
