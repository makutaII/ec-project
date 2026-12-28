class_name InfoSwitchboxTab extends InfoTab

###########################
## Блок «Коммутатор» во вкладке «Настройки» (ATTN_10 D5, U5a.4)
###########################
## Встроен в InfoSettingsTab (embed). У универсального переключателя, кнопки, реверсора и предохранителя: положение, замена предохранителя, лимит тока, число клемм, вид клемм (рельсы или шина).
## Состояние прибора читается в блоке «Прибор» вкладки «Сеть» (InfoDeviceNetTab, W10p).

## Вид блока в сцене layouts/blocks/switchbox.tscn (ATTN_17 §17.10, IP5): положение, подписи, подсказки
const LAYOUT := preload("res://ui/panels/info/layouts/blocks/switchbox.tscn")

var _pos_box: Control
## Скрытый образец кнопки положения из сцены и её копии по числу положений
var _pos_sample: Button
var _pos_buttons: Array[Button] = []
var _fuse_box: Control
var _limit: SpinBox
var _replace: BaseButton
# XX claude-wire W6: клеммник: число клемм
var _count_box: Control
var _count: SpinBox
var _count_label: Label
var _accessory: BaseButton
# XX claude-wire W9b: кнопка (с фиксацией) и пульт шины (предел тока вывода)
var _latching: BaseButton
var _limit_box: Control
var _out_limit: SpinBox
var _syncing := false


func _setup() -> void:
	var layout := make_layout_block(LAYOUT)
	_pos_box = layout.get_node("%PosBox") as Control
	_pos_sample = layout.get_node("%PosSample") as Button
	_pos_sample.hide()
	_fuse_box = layout.get_node("%FuseBox") as Control
	_limit = layout.get_node("%Limit") as SpinBox
	_limit.min_value = 0.1
	_limit.max_value = 10.0
	_limit.step = 0.1
	_limit.value_changed.connect(_on_limit_changed)
	_replace = layout.get_node("%Replace") as BaseButton
	_replace.pressed.connect(_on_replace)
	# строка параметров устройства: число клемм, входов или выводов; вид клемм; с фиксацией (кнопка); предел вывода (пульт шины)
	_count_box = layout.get_node("%CountRow") as Control
	_count_label = layout.get_node("%CountLabel") as Label
	_count = layout.get_node("%Count") as SpinBox
	_count.step = 1
	_count.value_changed.connect(_on_count_changed)
	_latching = layout.get_node("%Latching") as BaseButton
	_latching.toggled.connect(_on_latching_toggled)
	_accessory = layout.get_node("%Accessory") as BaseButton
	_accessory.toggled.connect(_on_accessory_toggled)
	_limit_box = layout.get_node("%OutRow") as Control
	_out_limit = layout.get_node("%OutLimit") as SpinBox
	_out_limit.min_value = C_BusSource.MIN_LIMIT
	_out_limit.max_value = C_BusSource.MAX_LIMIT
	_out_limit.step = 0.1
	_out_limit.value_changed.connect(_on_out_limit_changed)


func can_show(entity: Entity) -> bool:
	# У контроллера дорог и цифрового контроллера своя шина и свой блок: пустой «Коммутатор» им не нужен (D-16)
	return entity != null and not entity.has_comp(C_Ghost) and entity.has_comp(C_PowerDevice) and not entity.has_comp(C_RoadController) and not entity.has_comp(C_DigitalController)


func _on_bind() -> void:
	footer_message(&"terminal_count", "")
	var dev := _dev()
	if dev != null:
		_build_positions(dev)
	refresh()


## Кнопки положений: по числу положений прибора (у переключателя оно меняется с числом входов)
func _build_positions(dev: C_PowerDevice) -> void:
	for c in _pos_buttons:
		_pos_box.remove_child(c)
		c.queue_free()
	_pos_buttons.clear()
	for i in dev.positions():
		var b := _pos_sample.duplicate() as Button
		b.show()
		b.text = dev.pos_text(i)
		b.pressed.connect(_on_pos.bind(i))
		_pos_box.add_child(b)
		_pos_buttons.append(b)


func _dev() -> C_PowerDevice:
	return target.get_comp(C_PowerDevice) as C_PowerDevice if target else null


func refresh() -> void:
	var dev := _dev()
	if dev == null:
		return
	if _pos_buttons.size() != dev.positions():
		_build_positions(dev)
	var fuse := dev as C_Fuse
	_fuse_box.visible = fuse != null
	if fuse != null:
		_syncing = true
		_limit.set_value_no_signal(fuse.limit_a)
		_syncing = false
		_replace.disabled = not fuse.blown
	_refresh_options(dev)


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
