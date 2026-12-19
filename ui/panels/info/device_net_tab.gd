class_name InfoDeviceNetTab extends InfoTab

# XX claude-ui W10p (новый файл)
###########################
## Блок «Прибор» во вкладке «Сеть» (ATTN_23 W10p, D-13, D-18): состояние переключателя, кнопки, реверсора, предохранителя, клеммника, пульта шины
###########################
## Встроен в InfoPowerTab (embed). Только чтение: положения, лимит, число клемм меняет блок «Коммутатор» во вкладке «Настройки».

var _state: Label


func _setup() -> void:
	var box := make_page("Прибор")
	block_heading(box, "Прибор")
	_state = Label.new()
	_state.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_state.custom_minimum_size = Vector2(120, 0)
	box.add_child(_state)


func can_show(entity: Entity) -> bool:
	# Те же приборы, что у блока «Коммутатор»; у контроллера дорог своя шина (D-16)
	return entity != null and not entity.has_comp(C_Ghost) and entity.has_comp(C_PowerDevice) and not entity.has_comp(C_RoadController) and not entity.has_comp(C_DigitalController)


func _on_bind() -> void:
	refresh()


func refresh() -> void:
	var dev := target.get_comp(C_PowerDevice) as C_PowerDevice if target != null else null
	if dev == null:
		return
	_state.text = "%s: %s" % [dev.title(), dev.state_text()]
