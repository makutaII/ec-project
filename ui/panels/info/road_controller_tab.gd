class_name InfoRoadControllerTab extends InfoTab

###########################
## Блок «Контроллер дорог» во вкладке «Настройки» (ATTN_28 §28.5, CS4f)
###########################
## Встроен в InfoSettingsTab (embed), создаётся кодом. У контроллера сети дорог (C_RoadController): номер, кнопка «Включить / выключить шину»,
## предел тока шины, программа и список подключённых навесов со статусом и питанием. Состояние и нагрузка шины читаются во вкладке «Сеть»,
## там же в подвале «Сбросить защиту шины» (W10o, D-14).
## Подключение навесов делается у самого сегмента (блок «Навесы», строка «Питание от»).

## Вид блока в сцене layouts/blocks/road_controller.tscn (ATTN_17 §17.10, IP5): положение, подписи, подсказки
const LAYOUT := preload("res://ui/panels/info/layouts/blocks/road_controller.tscn")

var _info: Label
var _limit: SpinBox
var _list: Label
var _syncing := false
## XX claude-car CS4f-5: программа контроллера (список, описание, два времени, состояние)
var _prog_opt: OptionButton
var _prog_state: Label
var _ta_label: Label
var _ta: SpinBox
var _tb_label: Label
var _tb: SpinBox
var _ta_row: Control
var _tb_row: Control
var _prog_sig := ""


func _setup() -> void:
	var layout := make_layout_block(LAYOUT)
	_info = layout.get_node("%Info") as Label
	_limit = layout.get_node("%Limit") as SpinBox
	_limit.min_value = 0.1
	_limit.max_value = 20.0
	_limit.step = 0.1
	_limit.value_changed.connect(_on_limit_changed)
	(layout.get_node("%Power") as BaseButton).pressed.connect(_on_power_pressed)
	_prog_opt = layout.get_node("%Program") as OptionButton
	_prog_opt.clear()   # в сцене образец
	_prog_opt.item_selected.connect(_on_program_selected)
	_ta_row = layout.get_node("%TimeARow") as Control
	_ta_label = layout.get_node("%TimeALabel") as Label
	_ta = layout.get_node("%TimeA") as SpinBox
	_setup_time_spin(_ta)
	_ta.value_changed.connect(_on_time_a_changed)
	_tb_row = layout.get_node("%TimeBRow") as Control
	_tb_label = layout.get_node("%TimeBLabel") as Label
	_tb = layout.get_node("%TimeB") as SpinBox
	_setup_time_spin(_tb)
	_tb.value_changed.connect(_on_time_b_changed)
	_prog_state = layout.get_node("%ProgState") as Label
	_list = layout.get_node("%List") as Label


func _setup_time_spin(sp: SpinBox) -> void:
	sp.min_value = 0.5
	sp.max_value = 120.0
	sp.step = 0.5
	sp.suffix = "с"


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
	_info.text = "Номер контроллера: %d" % c.ctrl_id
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
	_prog_opt.tooltip_text = p.description()   # описание программы подсказкой на списке
	_ta_label.text = p.label_a()
	_tb_label.text = p.label_b()
	_ta_row.visible = p.label_a() != ""
	_tb_row.visible = p.label_b() != ""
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
