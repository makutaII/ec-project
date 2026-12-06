class_name InfoSwitchboxTab extends InfoTab

###########################
## Блок «Коммутатор» во вкладке «Настройки» (ATTN_10 D5, U5a.4)
###########################
## Встроен в InfoSettingsTab (embed). У универсального переключателя, кнопки, реверсора и предохранителя: положение, замена предохранителя, лимит тока,
## «Автопроводка» устройства, список игровых задач с проверкой условий (PowerTasks).

var _state: Label
var _pos_box: HBoxContainer
var _fuse_box: VBoxContainer
var _limit: SpinBox
var _replace: Button
# XX claude-wire W6: клеммник: число клемм
var _count_box: HBoxContainer
var _count: SpinBox
var _count_label: Label
var _accessory: CheckBox
# XX claude-wire W9b: кнопка (с фиксацией) и пульт шины (предел тока вывода)
var _latching: CheckBox
var _limit_box: HBoxContainer
var _out_limit: SpinBox
var _tasks: Label
var _syncing := false


func _setup() -> void:
	var box := make_page("Коммутатор")
	block_heading(box, "Коммутатор")
	_state = Label.new()
	_state.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_state.custom_minimum_size = Vector2(120, 0)
	box.add_child(_state)
	_pos_box = HBoxContainer.new()
	box.add_child(_pos_box)

	_fuse_box = VBoxContainer.new()
	box.add_child(_fuse_box)
	var row := HBoxContainer.new()
	_fuse_box.add_child(row)
	var l := Label.new()
	l.text = "Лимит, А"
	row.add_child(l)
	_limit = SpinBox.new()
	_limit.min_value = 0.1
	_limit.max_value = 10.0
	_limit.step = 0.1
	_limit.value_changed.connect(_on_limit_changed)
	row.add_child(_limit)
	_replace = Button.new()
	_replace.text = "Заменить предохранитель"
	_replace.pressed.connect(_on_replace)
	_fuse_box.add_child(_replace)

	# строка параметров устройства: число клемм, входов или выводов; вид клемм; с фиксацией (кнопка); предел вывода (пульт шины)
	_count_box = HBoxContainer.new()
	box.add_child(_count_box)
	_count_label = Label.new()
	_count_box.add_child(_count_label)
	_count = SpinBox.new()
	_count.step = 1
	_count.value_changed.connect(_on_count_changed)
	_count_box.add_child(_count)
	_latching = CheckBox.new()
	_latching.text = "С фиксацией"
	_latching.tooltip_text = "Кнопка с фиксацией: нажатие переключает. Без фиксации: замыкает на 0.4 с"
	_latching.toggled.connect(_on_latching_toggled)
	_count_box.add_child(_latching)
	_accessory = CheckBox.new()
	_accessory.text = "Шина 12 В"
	_accessory.tooltip_text = "Клеммы на шину аксессуаров (дома, лампы, приводы) вместо рельсовой проводки. Менять можно, пока нет проводов"
	_accessory.toggled.connect(_on_accessory_toggled)
	_count_box.add_child(_accessory)
	_limit_box = HBoxContainer.new()
	box.add_child(_limit_box)
	var ol := Label.new()
	ol.text = "Предел вывода, А"
	_limit_box.add_child(ol)
	_out_limit = SpinBox.new()
	_out_limit.min_value = C_BusSource.MIN_LIMIT
	_out_limit.max_value = C_BusSource.MAX_LIMIT
	_out_limit.step = 0.1
	_out_limit.value_changed.connect(_on_out_limit_changed)
	_limit_box.add_child(_out_limit)

	var auto_btn := Button.new()
	auto_btn.text = "Автопроводка (пульт → устройство → клипы)"
	auto_btn.pressed.connect(_on_autowire)
	box.add_child(auto_btn)

	box.add_child(HSeparator.new())
	block_heading(box, "Задачи")
	_tasks = Label.new()
	_tasks.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_tasks.custom_minimum_size = Vector2(120, 0)
	box.add_child(_tasks)


func can_show(entity: Entity) -> bool:
	return entity != null and not entity.has_comp(C_Ghost) and entity.has_comp(C_PowerDevice)


func _on_bind() -> void:
	footer_message(&"auto_dev", "")
	footer_message(&"terminal_count", "")
	var dev := _dev()
	if dev != null:
		_build_positions(dev)
	refresh()


## Кнопки положений: по числу положений прибора (у переключателя оно меняется с числом входов)
func _build_positions(dev: C_PowerDevice) -> void:
	for c in _pos_box.get_children():
		_pos_box.remove_child(c)
		c.queue_free()
	for i in dev.positions():
		var b := Button.new()
		b.text = dev.pos_text(i)
		b.pressed.connect(_on_pos.bind(i))
		_pos_box.add_child(b)


func _dev() -> C_PowerDevice:
	return target.get_comp(C_PowerDevice) as C_PowerDevice if target else null


func refresh() -> void:
	var dev := _dev()
	if dev == null:
		return
	if _pos_box.get_child_count() != dev.positions():
		_build_positions(dev)
	_state.text = "%s: %s" % [dev.title(), dev.state_text()]
	var fuse := dev as C_Fuse
	_fuse_box.visible = fuse != null
	if fuse != null:
		_syncing = true
		_limit.set_value_no_signal(fuse.limit_a)
		_syncing = false
		_replace.disabled = not fuse.blown
	_refresh_options(dev)
	var parts: PackedStringArray = []
	for id in PowerTasks.TASKS:
		var r := PowerTasks.evaluate(id, panel.get_tree())
		parts.append("%s %s\n%s" % ["✔" if r.done else "•", PowerTasks.TASKS[id], "\n".join(PackedStringArray(r.lines))])
	_tasks.text = "\n\n".join(parts)


func _on_pos(i: int) -> void:
	var dev := _dev()
	if dev:
		dev.set_pos(i)
		refresh()


func _on_limit_changed(v: float) -> void:
	if _syncing:
		return
	var f := _dev() as C_Fuse
	if f:
		f.set_limit(v)


## Строка параметров по виду устройства (клеммник, переключатель, кнопка, пульт шины)
func _refresh_options(dev: C_PowerDevice) -> void:
	var tb := dev as C_TerminalBlock
	var sel := dev as C_BlockSelector
	var btn := dev as C_PowerButton
	var bp := dev as C_BusSource
	_count_box.visible = tb != null or sel != null or btn != null or bp != null
	_limit_box.visible = bp != null
	_syncing = true
	_count_label.visible = btn == null
	_count.visible = btn == null
	_latching.visible = btn != null
	_accessory.visible = bp == null
	if tb != null:
		_count_label.text = "Клемм (вход и выходы)"
		_count.min_value = C_TerminalBlock.MIN_TERMS
		_count.max_value = C_TerminalBlock.MAX_TERMS
		_count.set_value_no_signal(tb.count)
		_accessory.set_pressed_no_signal(tb.accessory)
	elif sel != null:
		_count_label.text = "Входов"
		_count.min_value = C_BlockSelector.MIN_INPUTS
		_count.max_value = C_BlockSelector.MAX_INPUTS
		_count.set_value_no_signal(sel.inputs)
		_accessory.set_pressed_no_signal(sel.accessory)
	elif btn != null:
		_latching.set_pressed_no_signal(btn.latching)
		_accessory.set_pressed_no_signal(btn.accessory)
	elif bp != null:
		_count_label.text = "Выводов (включателей)"
		_count.min_value = C_BusSource.MIN_OUTPUTS
		_count.max_value = C_BusSource.MAX_OUTPUTS
		_count.set_value_no_signal(bp.outputs)
		_out_limit.set_value_no_signal(bp.limit_a)
	_syncing = false


func _on_count_changed(v: float) -> void:
	if _syncing:
		return
	var dev := _dev()
	var why := ""
	if dev is C_TerminalBlock:
		why = (dev as C_TerminalBlock).set_count(int(v))
	elif dev is C_BlockSelector:
		why = (dev as C_BlockSelector).set_inputs(int(v))
	elif dev is C_BusSource:
		why = (dev as C_BusSource).set_outputs(int(v))
	footer_message(&"terminal_count", why, &"bad")
	refresh()   # отказ: возвращает прежнее число


func _on_accessory_toggled(on: bool) -> void:
	if _syncing:
		return
	var dev := _dev()
	var why := ""
	if dev is C_TerminalBlock:
		why = (dev as C_TerminalBlock).set_accessory(on)
	elif dev is C_BlockSelector:
		why = (dev as C_BlockSelector).set_accessory(on)
	elif dev is C_PowerButton:
		why = (dev as C_PowerButton).set_accessory(on)
	footer_message(&"terminal_count", why, &"bad")
	refresh()


func _on_latching_toggled(on: bool) -> void:
	if _syncing:
		return
	var btn := _dev() as C_PowerButton
	if btn != null:
		btn.set_latching(on)
	refresh()


func _on_out_limit_changed(v: float) -> void:
	if _syncing:
		return
	var bp := _dev() as C_BusSource
	if bp != null:
		bp.set_limit(v)


func _on_replace() -> void:
	var f := _dev() as C_Fuse
	if f:
		f.replace_fuse()
		refresh()


func _on_autowire() -> void:
	var dev := _dev()
	if dev == null:
		return
	var n := dev.autowire(target.get_parent())
	if n > 0:
		footer_message(&"auto_dev", "Создано проводов: %d" % n, &"ok")
	else:
		footer_message(&"auto_dev", "Нечего подключать: нужен пульт с выводом, клипы с метками его вывода", &"warn")
	refresh()
