class_name InfoRoadControllerTab extends InfoTab

###########################
## Блок «Контроллер дорог» во вкладке «Настройки» (ATTN_28 §28.5, CS4f)
###########################
## Встроен в InfoSettingsTab (embed), создаётся кодом. У контроллера сети дорог (C_RoadController): номер, состояние шины, нагрузка к пределу тока,
## кнопки «Включить / выключить шину» и «Сбросить защиту», предел тока шины и список подключённых навесов со статусом и питанием.
## Подключение навесов делается у самого сегмента (блок «Навесы», строка «Питание от»).

var _info: Label
var _limit: SpinBox
var _list: Label
var _syncing := false


func _setup() -> void:
	var box := make_page("Контроллер дорог")
	block_heading(box, "Контроллер дорог (Car System)")
	_info = Label.new()
	_info.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_info.custom_minimum_size = Vector2(120, 0)
	box.add_child(_info)
	var row := HBoxContainer.new()
	var lab := Label.new()
	lab.text = "Предел тока шины, А"
	row.add_child(lab)
	_limit = SpinBox.new()
	_limit.min_value = 0.1
	_limit.max_value = 20.0
	_limit.step = 0.1
	_limit.value_changed.connect(_on_limit_changed)
	row.add_child(_limit)
	box.add_child(row)
	var power_btn := Button.new()
	power_btn.text = "Включить / выключить шину"
	power_btn.pressed.connect(_on_power_pressed)
	box.add_child(power_btn)
	var reset_btn := Button.new()
	reset_btn.text = "Сбросить защиту"
	reset_btn.pressed.connect(_on_reset_pressed)
	box.add_child(reset_btn)
	_list = Label.new()
	_list.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_list.custom_minimum_size = Vector2(120, 0)
	box.add_child(_list)


func can_show(entity: Entity) -> bool:
	return entity != null and not entity.has_comp(C_Ghost) and entity.has_comp(C_RoadController)


func _ctl() -> C_RoadController:
	return target.get_comp(C_RoadController) as C_RoadController if target != null else null


func _on_bind() -> void:
	refresh()


## Шина и навесы меняют состояние без участия панели, поэтому значения живые
func refresh() -> void:
	var c := _ctl()
	if c == null:
		return
	_syncing = true
	var text := "Номер контроллера: %d\n%s" % [c.ctrl_id, c.state_text()]
	if not PGM.load_for_lights:
		text += "\nНагрузка не считается: правило расчёта нагрузки шины выключено"
	_info.text = text
	_limit.set_value_no_signal(c.bus.i_max)
	_syncing = false
	var lines: PackedStringArray = []
	var hosts := c.connected_hosts()
	lines.append("Подключено сегментов: %d, мощность навесов %.1f Вт" % [hosts.size(), c.bus_watts()])
	for h in hosts:
		var nm := String(h.entity.name)
		if h.devices.is_empty():
			lines.append("%s: навесов нет" % nm)
		for d in h.devices:
			lines.append("%s, %s: %s" % [nm, d.display_name(), InfoRoadDevicesTab.device_status(d)])
	_list.text = "\n".join(lines)


func _on_limit_changed(v: float) -> void:
	var c := _ctl()
	if _syncing or c == null:
		return
	c.bus.i_max = clampf(v, 0.1, 20.0)
	refresh()


func _on_power_pressed() -> void:
	var c := _ctl()
	if c == null:
		return
	if c.bus.tripped:
		c.bus.reset()
	else:
		c.bus.enabled = not c.bus.enabled
	c._refresh()
	refresh()


func _on_reset_pressed() -> void:
	var c := _ctl()
	if c == null:
		return
	c.bus.reset()
	c._refresh()
	refresh()
