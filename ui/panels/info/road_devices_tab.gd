class_name InfoRoadDevicesTab extends InfoTab

###########################
## Блок «Навесы» во вкладке «Настройки» (ATTN_28 §28.5, CS4c)
###########################
## Встроен в InfoSettingsTab (embed), вид в сценах layouts/blocks/road_devices.tscn и road_device_card.tscn (ATTN_17 §17.10, IP5). Моделист вешает на сегмент дороги электроустройства Car System: тип (161673 сенсор,
## 161677 перевод, 161675 стоп, 161674 парковка), положение на сегменте (ю от начала маршрута, кнопки «Начало», «Середина», «Конец»),
## маршрут сегмента, метку группы и параметры типа. Меняет компонент C_RoadDevices цели (список навесов и их состояние в игре), паспорт не трогает.
## Список виджетов перестраивается при добавлении и удалении навеса (host.version), статус живой (refresh).

const KIND_HINTS := {
	RoadDevice.KIND_SENSOR: "Определяет тип авто по флагу-магниту. Группа связывает его с переводом и стопом.",
	RoadDevice.KIND_DRIVE: "Привод стрелки сегмента: сенсор группы занят, значит маршрут срабатывания, иначе маршрут по умолчанию.",
	RoadDevice.KIND_STOP: "Кратковременная остановка (автобусная): держит заданное время и отпускает. 0 с: держит, пока катушка включена.",
	RoadDevice.KIND_PARKING: "Долгая стоянка: держит, пока не дадут импульс «Поехали» (клик по лампе или кнопка). Может заряжать стоящие машины.",
	RoadDevice.KIND_MAGNET: "Постоянный магнит CarMotion: машина с датчиком Холла, проезжая его, выполняет команду. Шина не нужна. Условный код полярности: N стоп, S предел скорости, SS снять предел, NS свет, SN смена полосы.",
	RoadDevice.KIND_CHARGER: "Индукционная зарядка: заряжает машину с приёмником, стоящую или едущую шагом над станцией. Нужна шина аксессуаров.",
}

const LAYOUT := preload("res://ui/panels/info/layouts/blocks/road_devices.tscn")
const DEVICE_CARD := preload("res://ui/panels/info/layouts/blocks/road_device_card.tscn")

var _list: Control
var _empty: Control
var _add_kind: OptionButton
var _ctrl_opt: OptionButton
var _ctrl_state: Label
var _ctrl_sig := ""
var _syncing := false
## XX claude-car CS4g: свёрнуты ли карточки навесов (по умолчанию свёрнуты, чтобы не занимать место); помним между перестроениями
var _folded := {}
var _version := -1
var _status: Array = []   # пары [RoadDevice, Label] для живого статуса


func _setup() -> void:
	var layout := make_layout_block(LAYOUT)
	# XX claude-car CS4f: подключение к контроллеру сети дорог (у контроллера своя шина)
	_ctrl_opt = layout.get_node("%Ctrl") as OptionButton
	_ctrl_opt.clear()   # в сцене образцы
	_ctrl_opt.item_selected.connect(_on_ctrl_selected)
	_ctrl_state = layout.get_node("%CtrlState") as Label
	_list = layout.get_node("%List") as Control
	_empty = layout.get_node("%Empty") as Control
	_add_kind = layout.get_node("%AddKind") as OptionButton
	_add_kind.clear()
	for k in RoadDevice.KINDS:
		_add_kind.add_item(String(RoadDevice.NAMES[k]))
	(layout.get_node("%AddButton") as BaseButton).pressed.connect(_on_add_pressed)


func can_show(entity: Entity) -> bool:
	return _host_of(entity) != null


static func _host_of(entity: Entity) -> C_RoadDevices:
	if entity == null or entity.has_comp(C_Ghost):
		return null
	return entity.get_comp(C_RoadDevices) as C_RoadDevices


func _get_host() -> C_RoadDevices:
	return _host_of(target)


func _on_bind() -> void:
	footer_message(&"road_devices", "")
	_version = -1
	_ctrl_sig = ""
	_sync_ctrl()
	_rebuild()


## Статус живой: сенсоры, катушки и переводы меняют состояние без участия панели
func refresh() -> void:
	var h := _get_host()
	if h == null:
		return
	_sync_ctrl()
	if h.version != _version:
		_rebuild()
	else:
		_update_status()


# ==========================================
# Контроллер сети (CS4f)
# ==========================================

## Список контроллеров перестраиваем, когда он или выбор поменялись, подпись питания живая
func _sync_ctrl() -> void:
	var h := _get_host()
	if h == null:
		return
	var ids: Array = []
	for c in CSM.controllers():
		ids.append(c.ctrl_id)
	var wired := h.wired_controller_id()
	var shown := h.effective_controller_id()
	var sig := "%s|%d|%d" % [str(ids), shown, wired]
	if sig != _ctrl_sig:
		_ctrl_sig = sig
		_syncing = true
		_ctrl_opt.clear()
		_ctrl_opt.add_item("общая шина")
		_ctrl_opt.set_item_metadata(0, 0)
		var sel := 0
		for id in ids:
			_ctrl_opt.add_item("контроллер %d" % int(id))
			_ctrl_opt.set_item_metadata(_ctrl_opt.item_count - 1, int(id))
			if int(id) == shown:
				sel = _ctrl_opt.item_count - 1
		if shown > 0 and sel == 0:
			_ctrl_opt.add_item("контроллер %d (нет в сцене)" % shown)
			_ctrl_opt.set_item_metadata(_ctrl_opt.item_count - 1, shown)
			sel = _ctrl_opt.item_count - 1
		_ctrl_opt.select(sel)
		_ctrl_opt.disabled = wired > 0   # провод важнее выбора: чтобы сменить контроллер, снимите провод
		_syncing = false
	var text := h.power_text()
	if wired > 0:
		text += "; подключён фиолетовым проводом к контроллеру %d" % wired
	elif is_instance_valid(h.link):
		text += "; фиолетовая клемма связи на сегменте, провод к контроллеру не проложен"
	_ctrl_state.text = text


func _on_ctrl_selected(idx: int) -> void:
	var h := _get_host()
	if _syncing or h == null:
		return
	h.set_controller(int(_ctrl_opt.get_item_metadata(idx)))
	_ctrl_sig = ""
	_sync_ctrl()
	_update_status()


# ==========================================
# Построение
# ==========================================

func _rebuild() -> void:
	for c in _list.get_children():
		c.queue_free()
	_status.clear()
	var h := _get_host()
	if h == null:
		return
	_version = h.version
	_empty.visible = h.devices.is_empty()
	for dev in h.devices:
		_list.add_child(_build_device(h, dev))
	_update_status()


func _build_device(h: C_RoadDevices, dev: RoadDevice) -> Control:
	var fold := DEVICE_CARD.instantiate() as FoldableContainer
	var title := fold.get_node("%Title") as Label
	title.text = dev.display_name()
	title.tooltip_text = String(KIND_HINTS.get(dev.kind, ""))   # пояснение к типу навеса подсказкой на названии
	(fold.get_node("%Remove") as BaseButton).pressed.connect(_on_remove_pressed.bind(dev))

	# Положение на сегменте
	var length := h.route_length(maxi(dev.route, 0))
	var pspin := fold.get_node("%Pos") as SpinBox
	pspin.min_value = 0.0
	pspin.max_value = maxf(length, 0.1)
	pspin.value = clampf(dev.s, 0.0, maxf(length, 0.1))
	pspin.value_changed.connect(_on_pos_changed.bind(dev))
	for preset in [["%PosStart", 0.0], ["%PosMid", 0.5], ["%PosEnd", 1.0]]:
		(fold.get_node(String(preset[0])) as BaseButton).pressed.connect(_on_preset_pressed.bind(dev, pspin, float(preset[1])))

	# Маршрут (у сегментов с несколькими маршрутами)
	(fold.get_node("%RouteRow") as Control).visible = h.route_count() > 1
	var ro := fold.get_node("%Route") as OptionButton
	ro.clear()
	ro.add_item("Любой")
	for i in h.route_count():
		ro.add_item("%d" % i)
	ro.select(dev.route + 1)
	ro.item_selected.connect(_on_route_selected.bind(dev))

	# Группа
	var ge := fold.get_node("%Group") as LineEdit
	ge.text = String(dev.group)
	ge.text_submitted.connect(_on_group_submitted.bind(dev, ge))
	ge.focus_exited.connect(_on_group_exited.bind(dev, ge))

	_build_params(fold.get_node("%Params") as Control, h, dev)
	_status.append([dev, fold.get_node("%Status") as Label])
	# XX claude-car CS4g: настройка навеса сворачивается под заголовком (вид и положение), по умолчанию свёрнута
	fold.title = dev.display_name()
	fold.folded = bool(_folded.get(dev, true))
	fold.folding_changed.connect(_on_fold_changed.bind(dev))
	return fold


## Параметры вида навеса
func _build_params(box: Control, h: C_RoadDevices, dev: RoadDevice) -> void:
	var last_route := float(maxi(h.route_count() - 1, 0))
	match dev.kind:
		RoadDevice.KIND_SENSOR:
			var fe := InfoSectionView.text_row(box, "Флаг-магнит", String(dev.flag), "любой")
			fe.text_submitted.connect(_on_flag_submitted.bind(dev, fe))
			fe.focus_exited.connect(_on_flag_exited.bind(dev, fe))
			InfoSectionView.spin_row(box, "Зона срабатывания, ю", dev.zone, 0.5, 20.0, 0.5, _on_zone_changed.bind(dev))
		RoadDevice.KIND_STOP:
			InfoSectionView.check_row(box, "Катушка включена", dev.enabled, _on_enabled_toggled.bind(dev))
			InfoSectionView.spin_row(box, "Время остановки, с (0: пока включена)", dev.hold_time, 0.0, 600.0, 0.5, _on_hold_changed.bind(dev))
			_heading_row(box, dev)
		RoadDevice.KIND_DRIVE:
			InfoSectionView.spin_row(box, "Маршрут при срабатывании", float(dev.target_route), 0.0, last_route, 1.0, _on_target_changed.bind(dev))
			InfoSectionView.spin_row(box, "Маршрут по умолчанию", float(dev.idle_route), 0.0, last_route, 1.0, _on_idle_changed.bind(dev))
		RoadDevice.KIND_PARKING:
			_heading_row(box, dev)
			var go_row := (InfoSectionView.ROWS[&"button"] as PackedScene).instantiate() as InfoRow
			go_row.caption = "Поехали (импульс)"
			(go_row.get_node("%Control") as BaseButton).pressed.connect(_on_release_pressed.bind(dev))
			box.add_child(go_row)
			InfoSectionView.spin_row(box, "Зарядка стоящих, × (0: нет)", dev.power, 0.0, 20.0, 0.1, _on_power_changed.bind(dev))
		RoadDevice.KIND_MAGNET:
			var names: Array = []
			for c in RoadDevice.COMMANDS:
				names.append(RoadDevice.COMMAND_NAMES[c])
			InfoSectionView.list_row(box, "Команда", names, maxi(RoadDevice.COMMANDS.find(dev.command), 0), _on_command_selected.bind(dev))
			match dev.command:
				RoadDevice.CMD_STOP:
					InfoSectionView.spin_row(box, "Стоит, с", dev.hold_time, 0.5, 600.0, 0.5, _on_hold_changed.bind(dev))
				RoadDevice.CMD_SPEED:
					InfoSectionView.spin_row(box, "Предел скорости, ю/с (0: снять)", dev.limit, 0.0, 60.0, 0.5, _on_limit_changed.bind(dev))
				RoadDevice.CMD_LIGHT:
					InfoSectionView.check_row(box, "Включить свет (иначе выключить)", dev.light_on, _on_light_toggled.bind(dev))
		RoadDevice.KIND_CHARGER:
			InfoSectionView.check_row(box, "Станция включена", dev.enabled, _on_enabled_toggled.bind(dev))
			InfoSectionView.spin_row(box, "Зона зарядки, ю", dev.zone, 0.5, 20.0, 0.5, _on_zone_changed.bind(dev))
			InfoSectionView.spin_row(box, "Мощность, ×", dev.power, 0.1, 20.0, 0.1, _on_power_changed.bind(dev))
			InfoSectionView.spin_row(box, "Заряжает не быстрее, ю/с", dev.crawl, 0.0, 20.0, 0.5, _on_crawl_changed.bind(dev))


## Направление хода, для которого действует стоп или парковка (порядок пунктов: 0, 1, -1)
const HEADINGS := [0, 1, -1]


func _heading_row(box: Control, dev: RoadDevice) -> void:
	InfoSectionView.list_row(box, "Действует", ["В обе стороны", "По ходу маршрута", "Против хода"], maxi(HEADINGS.find(dev.heading), 0), _on_heading_selected.bind(dev))


func _on_heading_selected(index: int, dev: RoadDevice) -> void:
	var h := _get_host()
	if h != null:
		dev.heading = int(HEADINGS[index])
		_changed(h)


func _on_fold_changed(is_folded: bool, dev: RoadDevice) -> void:
	_folded[dev] = is_folded


func _update_status() -> void:
	for pair in _status:
		var dev: RoadDevice = pair[0]
		var lab: Label = pair[1]
		if not is_instance_valid(lab) or dev.host == null:
			continue
		lab.text = device_status(dev)


## Статус навеса одной строкой (и в блоке контроллера дорог, CS4f)
static func device_status(dev: RoadDevice) -> String:
	var power := dev.host.power_text()
	match dev.kind:
		RoadDevice.KIND_SENSOR:
			return "%s; %s" % ["занят (%s)" % dev.detected if dev.occupied else "свободен", power]
		RoadDevice.KIND_DRIVE:
			var sw := dev.host.entity.get_comp(C_Switch) as C_Switch
			var pos := "маршрут %d" % sw.route if sw != null else "нет стрелки"
			return "%s; %s%s" % [pos, power, ("; " + dev.last_action) if not dev.last_action.is_empty() else ""]
		RoadDevice.KIND_STOP:
			return "%s; %s" % ["держит" if dev.enabled else "пропускает", power]
		RoadDevice.KIND_PARKING:
			var waiting := 0
			for v in CSM.get_vehicles():
				if v.hold_device == dev and v.mode == C_RoadVehicle.Mode.HALTED:
					waiting += 1
			return "стоит машин: %d%s; %s" % [waiting, "; заряжает" if dev.charging else "", power]
		RoadDevice.KIND_MAGNET:
			return "магнит %s: %s" % [dev.polarity_code(), String(RoadDevice.COMMAND_NAMES.get(dev.command, ""))]
		RoadDevice.KIND_CHARGER:
			return "%s; %s" % ["заряжает" if dev.charging else ("ждёт машину" if dev.enabled else "выключена"), power]
	return ""


# ==========================================
# Действия
# ==========================================

func _on_add_pressed() -> void:
	var h := _get_host()
	if h == null:
		return
	h.add_device(RoadDevice.KINDS[_add_kind.selected])
	_rebuild()


func _on_remove_pressed(dev: RoadDevice) -> void:
	var h := _get_host()
	if h == null:
		return
	h.remove_device(dev)
	_rebuild()


func _changed(h: C_RoadDevices) -> void:
	h.touch()
	_version = h.version


func _on_pos_changed(value: float, dev: RoadDevice) -> void:
	var h := _get_host()
	if h == null:
		return
	dev.s = value
	h.reposition()
	_changed(h)


func _on_preset_pressed(dev: RoadDevice, spin: SpinBox, frac: float) -> void:
	spin.value = spin.max_value * frac   # value_changed сам обновит навес


func _on_route_selected(index: int, dev: RoadDevice) -> void:
	var h := _get_host()
	if h == null:
		return
	dev.route = index - 1
	h.reposition()
	_rebuild()


func _on_group_submitted(text: String, dev: RoadDevice, _edit: LineEdit) -> void:
	_set_group(text, dev)


func _on_group_exited(dev: RoadDevice, edit: LineEdit) -> void:
	_set_group(edit.text, dev)


func _set_group(text: String, dev: RoadDevice) -> void:
	var h := _get_host()
	if h == null:
		return
	dev.group = StringName(text.strip_edges())
	_changed(h)


func _on_flag_submitted(text: String, dev: RoadDevice, _edit: LineEdit) -> void:
	_set_flag(text, dev)


func _on_flag_exited(dev: RoadDevice, edit: LineEdit) -> void:
	_set_flag(edit.text, dev)


func _set_flag(text: String, dev: RoadDevice) -> void:
	var h := _get_host()
	if h == null:
		return
	dev.flag = StringName(text.strip_edges())
	_changed(h)


func _on_zone_changed(value: float, dev: RoadDevice) -> void:
	var h := _get_host()
	if h != null:
		dev.zone = value
		_changed(h)


func _on_command_selected(index: int, dev: RoadDevice) -> void:
	var h := _get_host()
	if h != null and index >= 0 and index < RoadDevice.COMMANDS.size():
		dev.command = RoadDevice.COMMANDS[index]
		_changed(h)
		_version = -1   # карточка перестраивается: у команд разные числа


func _on_limit_changed(value: float, dev: RoadDevice) -> void:
	var h := _get_host()
	if h != null:
		dev.limit = value
		_changed(h)


func _on_light_toggled(on: bool, dev: RoadDevice) -> void:
	var h := _get_host()
	if h != null:
		dev.light_on = on
		_changed(h)


func _on_power_changed(value: float, dev: RoadDevice) -> void:
	var h := _get_host()
	if h != null:
		dev.power = value
		_changed(h)


func _on_crawl_changed(value: float, dev: RoadDevice) -> void:
	var h := _get_host()
	if h != null:
		dev.crawl = value
		_changed(h)


func _on_enabled_toggled(on: bool, dev: RoadDevice) -> void:
	var h := _get_host()
	if h != null:
		dev.set_enabled(on)
		_version = h.version


func _on_hold_changed(value: float, dev: RoadDevice) -> void:
	var h := _get_host()
	if h != null:
		dev.hold_time = value
		_changed(h)


func _on_target_changed(value: float, dev: RoadDevice) -> void:
	var h := _get_host()
	if h != null:
		dev.target_route = int(value)
		_changed(h)


func _on_idle_changed(value: float, dev: RoadDevice) -> void:
	var h := _get_host()
	if h != null:
		dev.idle_route = int(value)
		_changed(h)


func _on_release_pressed(dev: RoadDevice) -> void:
	if not dev.release():
		footer_message(&"road_devices", "Команда не принята: нет питания шины", &"bad")
	else:
		footer_message(&"road_devices", "")
