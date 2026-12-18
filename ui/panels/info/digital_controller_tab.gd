class_name InfoDigitalControllerTab extends InfoTab

###########################
## Блок «Цифровой контроллер» во вкладке «Настройки» (ATTN_28 §28.7, CS6, B1)
###########################
## Встроен в InfoSettingsTab (embed), создаётся кодом. У цифрового контроллера (C_DigitalController): номер, состояние шины, нагрузка к пределу тока, кнопки «Включить / выключить»
## и «Сбросить защиту», предел тока, сводка по машинам (едут, стоят, остановлены, в аварии, застряли), список застрявших со временем простоя, статус цифровой системы.

var _info: Label
var _limit: SpinBox
var _list: Label
var _syncing := false


func _setup() -> void:
	var box := make_page("Цифровой контроллер")
	block_heading(box, "Цифровой контроллер (Car System)")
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
	power_btn.text = "Включить / выключить"
	power_btn.pressed.connect(_on_power_pressed)
	box.add_child(power_btn)
	var reset_btn := Button.new()
	reset_btn.text = "Сбросить защиту"
	reset_btn.pressed.connect(_on_reset_pressed)
	box.add_child(reset_btn)
	box.add_child(HSeparator.new())
	_list = Label.new()
	_list.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_list.custom_minimum_size = Vector2(120, 0)
	box.add_child(_list)


func can_show(entity: Entity) -> bool:
	return entity != null and not entity.has_comp(C_Ghost) and entity.has_comp(C_DigitalController)


func _ctl() -> C_DigitalController:
	return target.get_comp(C_DigitalController) as C_DigitalController if target != null else null


func _on_bind() -> void:
	refresh()


## Шина и машины меняют состояние без участия панели, поэтому значения живые
func refresh() -> void:
	var c := _ctl()
	if c == null:
		return
	_syncing = true
	var text := "Номер контроллера: %d\n%s" % [c.dig_id, c.state_text()]
	if not PGM.load_for_lights:
		text += "\nНагрузка не считается: правило расчёта нагрузки шины выключено"
	if CSM.rules.virtual_controller:
		text += "\nВиртуальный цифровой контроллер уровня включён правилами: система работает и без прибора"
	_info.text = text
	_limit.set_value_no_signal(c.bus.i_max)
	_syncing = false
	var lines: PackedStringArray = []
	if not c.powered():
		lines.append("Нет питания: цифровая система не работает, машины едут слепыми (если не включены помощь дистанции и очередь на слиянии)")
	else:
		var n := c.counts()
		lines.append("Машин на дороге: %d (едут %d, стоят %d, остановлены %d, в аварии %d)" % [c.known_vehicles().size(), n.driving, n.standing, n.halted, n.crashed])
		var limit := CSM.rules.emergency_timeout
		lines.append("Тайм-аут простоя: %s" % ("%.0f с" % limit if limit > 0.0 else "выключен"))
		for v in c.stuck_vehicles():
			lines.append("Застряла: «%s», %.0f с без движения" % [String(v.entity.name), v.idle_t])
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
	c.activate()
	refresh()


func _on_reset_pressed() -> void:
	var c := _ctl()
	if c == null:
		return
	c.bus.reset()
	c._refresh()
	refresh()
