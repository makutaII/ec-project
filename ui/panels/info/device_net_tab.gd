class_name InfoDeviceNetTab extends InfoTab

# XX claude-ui W10p (новый файл)
###########################
## Блок «Прибор» во вкладке «Сеть» (ATTN_23 W10p, D-13, D-18): состояние переключателя, кнопки, реверсора, предохранителя, клеммника, пульта шины
###########################
## Встроен в InfoPowerTab (embed). Только чтение: положения, лимит, число клемм меняет блок «Коммутатор» во вкладке «Настройки».

## Вид блока в сцене layouts/blocks/device_net.tscn (ATTN_17 §17.10, IP5): положение, подписи, подсказки
const LAYOUT := preload("res://ui/panels/info/layouts/blocks/device_net.tscn")

var _state: Label


func _setup() -> void:
	var layout := make_layout_block(LAYOUT)
	_state = layout.get_node("%State") as Label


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
