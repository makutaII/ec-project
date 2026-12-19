class_name InfoPowerTab extends InfoTab

###########################
## Вкладка «Сеть» (бывшая «Питание»): только чтение. Контур, напряжение и полярность трака, контур, напряжение и потребление локомотива,
## нагрузка шины, блоки состояния «Пульт», «Провод», «Прибор», «Проводка секции» (W10p, InfoSourceNetTab и другие). Клип, номер контура, полярность клипа, изостыки и датчик занятости переехали в «Настройки» (блок InfoTrackPowerTab, W10n)
###########################
## Видна только у объектов с питанием: у трака с C_PowerTrack и у локомотива с C_Engine (U5a.2).
## Узлы в info_panel.tscn (PowerTab). Трак обновляется по сигналам PGM (update_tab, on_power_track_updated),
## локомотив живыми значениями в refresh(). Скорость и центробежная сила убраны (DebugPanel), радиус, угол и длину
## показывают «Сведения».
## Подвал вкладки (U5a.2): состояние цепи, конфликты клипа, КЗ, перегрузка, состояние датчика и кнопка «Сбросить защиту вывода» (D-14).

## Сколько строк состояния цепи может быть в подвале одновременно
const STATE_SLOTS := 6

## XX claude-car CS4f-4: блок «Шина аксессуаров» (нагрузка шины, потребители, вклад объекта), строится кодом
var _bus_label: Label
## Ток локомотива, А (строка «Потребление» под напряжением)
var _train_current_label: Label
var _reset_btn: Button


func _setup() -> void:
	_build_train_current_row()
	_build_bus_block()
	# W10p: блоки состояния «Пульт», «Провод», «Прибор», «Проводка секции» (только чтение, D-13, D-18)
	_blocks_box = VBoxContainer.new()
	_blocks_box.add_theme_constant_override("separation", 6)
	control.add_child(_blocks_box)
	_embed_blocks([InfoSourceNetTab.new(), InfoWireNetTab.new(), InfoDeviceNetTab.new(), InfoTableNetTab.new()])
	PGM.sensor_triggered.connect(func(_s: C_OccupancySensor, _o: bool) -> void: update_tab())


## Питание есть у трака с C_PowerTrack и у локомотива с C_Engine, у объектов на шине, у контроллера дорог
func can_show(entity: Entity) -> bool:
	return entity != null and (entity.has_comp(C_PowerTrack) or entity.has_comp(C_Engine) or not BusNetInfo.of(entity).is_empty() or _blocks_can_show(entity))


func components_changed() -> void:
	if target == null:
		return
	update_tab()
	_bind_blocks()
	panel.refresh_tab_visibility()


func _on_bind() -> void:
	update_tab()
	_bind_blocks()


func _on_unbind() -> void:
	_unbind_blocks()


## Кнопка действия в подвале: сброс защиты вывода (видна, только когда вывод отключен защитой)
func _setup_footer() -> void:
	_reset_btn = Button.new()
	_reset_btn.text = "Сбросить защиту вывода"
	_reset_btn.visible = false
	_reset_btn.pressed.connect(_on_reset_pressed)
	footer_add_action(_reset_btn)


## Строка «Потребление» в таблице локомотива, под контуром и напряжением (в info_panel.tscn не правится)
func _build_train_current_row() -> void:
	var grid := _n("TrainVoltageLabel").get_parent() as GridContainer
	if grid == null:
		return
	var caption := Label.new()
	caption.text = "Потребление: "
	grid.add_child(caption)
	_train_current_label = Label.new()
	_train_current_label.custom_minimum_size = Vector2(50, 0)
	grid.add_child(_train_current_label)


## Блок «Шина аксессуаров» (CS4f-4): под таблицами трака и локомотива, виден у объектов на шине (общей или контроллера дорог)
func _build_bus_block() -> void:
	var page := _n("PowerTab") as Control
	if page == null:
		return
	_bus_label = Label.new()
	_bus_label.name = "BusNetInfo"
	_bus_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_bus_label.custom_minimum_size = Vector2(120, 0)
	_bus_label.visible = false
	page.add_child(_bus_label)


func _update_bus() -> void:
	if _bus_label == null:
		return
	var text := BusNetInfo.text_of(BusNetInfo.of(target))
	_bus_label.visible = text != ""
	_bus_label.text = text


func update_tab() -> void:
	if not target: return
	if _reset_btn != null:
		_reset_btn.visible = false   # дальше кнопку показывает тот, чьё это состояние (трак, контроллер дорог)
	var power_comp := target.get_comp(C_PowerTrack) as C_PowerTrack
	if power_comp != null:
		_update_track(power_comp)
	elif target.has_comp(C_Engine):
		_n("PowerTrackTab").hide()
		_n("PowerTrainTab").show()
		refresh()
	else:
		_n("PowerTrackTab").hide()
		_n("PowerTrainTab").hide()
	_update_bus()
	_update_controller()
	_update_source()


## Трак: контур, напряжение, полярность и состояние цепи в подвале
func _update_track(power_comp: C_PowerTrack) -> void:
	_n("PowerTrackTab").show()
	_n("PowerTrainTab").hide()

	var power_clip := target.get_comp(C_PowerClip) as C_PowerClip
	_update_state(power_comp, power_clip)

	# XX claude-switch: у кросса с раздельными цепями "1 | 2" (по лучу на путь)
	_n("TrackContourLabel").text = power_comp.contour_text()
	_n("TrackVoltageLabel").text = power_comp.voltage_text()
	_n("FlippedLabel").text = power_comp.flip_text()

	var _net_id: int = power_clip.net_id if power_clip else power_comp.net_id
	_set_lamp(_n("TrackVoltageLabel") as Label, PGM.get_power(_net_id))


## Локомотив: контур, напряжение его источника питания и ток, который он берёт сейчас
func refresh() -> void:
	if not target: return
	_refresh_blocks()
	_update_bus()
	_update_controller()
	_update_source()
	var engine := target.get_comp(C_Engine) as C_Engine
	if engine == null: return

	_n("EngineContourLabel").text = str(engine.power.net_id)
	_n("TrainVoltageLabel").text = str(engine.power.voltage)
	_set_lamp(_n("TrainVoltageLabel") as Label, PGM.get_power(engine.power.net_id))
	_train_current_label.text = "%.2f А" % engine.get_load_current()


## Цвет напряжения из темы: плюс (LampOn), минус (LampBad), ноль (обычный)
func _set_lamp(label: Label, value: float) -> void:
	var variation: StringName = &"LampOn" if value > 0.0 else (&"LampBad" if value < 0.0 else &"")
	if label.theme_type_variation != variation:
		label.theme_type_variation = variation


func on_power_track_updated(_contour : int, _voltage : float) ->void:
	if not target: return

	var _power_comp := target.get_comp(C_PowerTrack) as C_PowerTrack
	if _power_comp: # Если трак
		_n("TrackContourLabel").text = _power_comp.contour_text()
		_n("TrackVoltageLabel").text = _power_comp.voltage_text()
		_n("FlippedLabel").text = _power_comp.flip_text()
		_set_lamp(_n("TrackVoltageLabel") as Label, _voltage)


## Состояние в подвале: что не так с клипом, треком или цепью, датчик занятости, сброс защиты вывода
func _update_state(power_track: C_PowerTrack, clip: C_PowerClip) -> void:
	if power_track == null:
		footer_clear()
		return
	var sensor := target.get_comp(C_OccupancySensor) as C_OccupancySensor
	if sensor != null:
		footer_message(&"sensor", "Участок %s. Проходов (освобождений): %d" % [sensor.state_text(), sensor.passes], &"warn" if sensor.occupied else &"ok")
	else:
		footer_message(&"sensor", "")

	# Состояние: что не так с клипом, треком или цепью. Строки идут в подвал, у каждой свой тип
	var lines: Array = []   # [текст, тип]
	if clip and clip.conflict_text() != "":
		lines.append([clip.conflict_text(), &"warn"])
	if power_track.fault:
		lines.append(["КЗ: здесь не сходится полярность (реверсивная петля или перепутанные провода)", &"bad"])
	if clip and clip.wired:
		if clip.wire_net != 0:
			lines.append(["Питается по проводу от вывода %d%s" % [clip.wire_net, " (скрутка)" if clip.wire_flip else ""], &"info"])
		else:
			lines.append(["Провод подключен, но не доходит до вывода пульта: клип обесточен", &"warn"])
	elif clip and PGM.wiring_required:
		lines.append(["Проводка обязательна: клипу нужен провод от пульта", &"warn"])
	var net_id: int = clip.net_id if clip else power_track.net_id
	if net_id != 0 and PGM.shorted_nets.has(net_id):
		lines.append(["Цепь %d в КЗ полярности: защита отключает напряжение (сброс: кнопка ниже после устранения причины)" % net_id, &"bad"])
	var out: PowerOutput = PGM.get_output(net_id) if net_id != 0 else null
	if out != null and out.tripped:
		lines.append(["Вывод %d отключен защитой: %s" % [net_id, out.state_text()], &"bad"])
	elif out != null and out.state == PowerOutput.State.OVERLOAD:
		lines.append(["Перегрузка вывода %d: %.2f А при лимите %.2f А" % [net_id, out.current, out.i_max], &"warn"])
	for i in STATE_SLOTS:
		if i < lines.size():
			footer_message(StringName("state%d" % i), lines[i][0], lines[i][1])
		else:
			footer_message(StringName("state%d" % i), "")
	_reset_btn.text = "Сбросить защиту вывода"
	_reset_btn.visible = out != null and out.tripped
	refresh_footer()


## Контроллер дорог: шина отключена защитой, сброс в подвале рядом с состоянием (W10o, D-14)
func _update_controller() -> void:
	var c := target.get_comp(C_RoadController) as C_RoadController if target != null else null
	if c == null:
		return
	footer_message(&"bus_trip", ("Шина отключена защитой: %s" % c.state_text()) if c.bus.tripped else "", &"bad")
	_reset_btn.text = "Сбросить защиту шины"
	_reset_btn.visible = c.bus.tripped
	refresh_footer()


## Пульт 3D: защита вывода сработала, сброс источника в подвале рядом с состоянием (W10p, D-14)
func _update_source() -> void:
	var ps := target.get_comp(C_PowerSource) as C_PowerSource if target != null else null
	if ps == null or ps.source == null:
		return
	var tripped: PowerOutput = null
	for o in ps.source.outputs:
		if o.tripped:
			tripped = o
			break
	footer_message(&"src_trip", ("Вывод %d отключен защитой: %s" % [tripped.label, tripped.state_text()]) if tripped != null else "", &"bad")
	_reset_btn.text = "Сбросить защиту источника"
	_reset_btn.visible = tripped != null
	refresh_footer()


## Сброс защиты вывода этого фидера, источника пульта или шины контроллера дорог. Если причина не устранена, защита сработает снова
func _on_reset_pressed() -> void:
	if not target:
		return
	var ps := target.get_comp(C_PowerSource) as C_PowerSource
	if ps != null and ps.source != null:
		PGM.reset_protection(ps.source)
		update_tab()
		return
	var ctl := target.get_comp(C_RoadController) as C_RoadController
	if ctl != null:
		ctl.bus.reset()
		ctl._refresh()
		update_tab()
		return
	var clip := target.get_comp(C_PowerClip) as C_PowerClip
	var pt := target.get_comp(C_PowerTrack) as C_PowerTrack
	var net_id: int = clip.net_id if clip else (pt.net_id if pt else 0)
	if net_id != 0:
		PGM.reset_output(net_id)
	update_tab()
