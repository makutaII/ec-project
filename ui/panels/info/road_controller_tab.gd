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
## XX claude-car CS4f-5: программа контроллера (список, описание, два времени, состояние)
var _prog_opt: OptionButton
var _prog_desc: Label
var _prog_state: Label
var _ta_label: Label
var _ta: SpinBox
var _tb_label: Label
var _tb: SpinBox
var _prog_sig := ""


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
	var psep := HSeparator.new()
	box.add_child(psep)
	var prow := HBoxContainer.new()
	var plab := Label.new()
	plab.text = "Программа"
	prow.add_child(plab)
	_prog_opt = OptionButton.new()
	_prog_opt.item_selected.connect(_on_program_selected)
	prow.add_child(_prog_opt)
	box.add_child(prow)
	_prog_desc = Label.new()
	_prog_desc.theme_type_variation = &"LabelDim"
	_prog_desc.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_prog_desc.custom_minimum_size = Vector2(120, 0)
	box.add_child(_prog_desc)
	var arow := HBoxContainer.new()
	_ta_label = Label.new()
	arow.add_child(_ta_label)
	_ta = _make_time_spin()
	_ta.value_changed.connect(_on_time_a_changed)
	arow.add_child(_ta)
	box.add_child(arow)
	var brow := HBoxContainer.new()
	_tb_label = Label.new()
	brow.add_child(_tb_label)
	_tb = _make_time_spin()
	_tb.value_changed.connect(_on_time_b_changed)
	brow.add_child(_tb)
	box.add_child(brow)
	_prog_state = Label.new()
	_prog_state.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_prog_state.custom_minimum_size = Vector2(120, 0)
	box.add_child(_prog_state)
	_list = Label.new()
	_list.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_list.custom_minimum_size = Vector2(120, 0)
	box.add_child(_list)


func _make_time_spin() -> SpinBox:
	var sp := SpinBox.new()
	sp.min_value = 0.5
	sp.max_value = 120.0
	sp.step = 0.5
	sp.suffix = "с"
	return sp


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
	_sync_program(c)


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


# ==========================================
# Программа контроллера (CS4f-5)
# ==========================================

## Список программ и выбор перестраиваем, когда они поменялись; времена, подписи и состояние живые
func _sync_program(c: C_RoadController) -> void:
	c.program()   # набор программ готов
	var sig := "%s|%d" % [str(c.program_id), c.programs.size()]
	_syncing = true
	if sig != _prog_sig:
		_prog_sig = sig
		_prog_opt.clear()
		var sel := 0
		for i in c.programs.size():
			_prog_opt.add_item(c.programs[i].title())
			_prog_opt.set_item_metadata(i, String(c.programs[i].id()))
			if c.programs[i].id() == c.program_id:
				sel = i
		_prog_opt.select(sel)
	var p := c.program()
	_prog_desc.text = p.description()
	_ta_label.text = p.label_a()
	_tb_label.text = p.label_b()
	_ta_label.get_parent().visible = p.label_a() != ""
	_tb_label.get_parent().visible = p.label_b() != ""
	_ta.set_value_no_signal(p.time_a)
	_tb.set_value_no_signal(p.time_b)
	var st := p.status()
	if not c.powered():
		st = "нет питания, программа стоит"
	_prog_state.text = st
	_prog_state.visible = st != ""
	_syncing = false


func _on_program_selected(idx: int) -> void:
	var c := _ctl()
	if _syncing or c == null:
		return
	c.set_program(StringName(String(_prog_opt.get_item_metadata(idx))))
	_prog_sig = ""
	refresh()


func _on_time_a_changed(v: float) -> void:
	var c := _ctl()
	if _syncing or c == null:
		return
	c.program().time_a = v


func _on_time_b_changed(v: float) -> void:
	var c := _ctl()
	if _syncing or c == null:
		return
	c.program().time_b = v
