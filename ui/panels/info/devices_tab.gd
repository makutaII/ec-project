class_name InfoDevicesTab extends InfoTab

###########################
## Блок «Провод» во вкладке «Настройки» (ATTN_10 D4, U5a.4, ATTN_23 W10p)
###########################
## Встроен в InfoSettingsTab (embed), создается кодом. У провода: «Скрутка» (меняет полярность) и цвет. Куда ведёт провод, скрутка и смешение
## сетей читаются в блоке «Провод» вкладки «Сеть» (InfoWireNetTab). Состояние пульта тоже в «Сети» (InfoSourceNetTab), «Проводка обязательна»
## убрана из инфопанели: правило остаётся в правилах электрики (Difficulty, D-17).

var _twist: CheckBox
# XX claude-wire W9b: цвет провода
var _color: OptionButton
var _syncing := false


func _setup() -> void:
	var box := make_page("Провод")
	block_heading(box, "Провод", "Удалить провод: Del")
	_twist = CheckBox.new()
	_twist.text = "Скрутка"
	_twist.tooltip_text = "Меняет полярность провода"
	_twist.toggled.connect(_on_twist_toggled)
	box.add_child(_twist)
	var color_row := HBoxContainer.new()
	box.add_child(color_row)
	var color_label := Label.new()
	color_label.text = "Цвет провода"
	color_row.add_child(color_label)
	_color = OptionButton.new()
	_color.add_item("Авто", 0)
	for i in C_Wire.PALETTES.size():
		_color.add_item(String(C_Wire.PALETTES[i]["name"]), i + 1)
	_color.item_selected.connect(_on_color_selected)
	color_row.add_child(_color)


func can_show(entity: Entity) -> bool:
	return entity != null and not entity.has_comp(C_Ghost) and entity.has_comp(C_Wire)


func _on_bind() -> void:
	refresh()


func refresh() -> void:
	var w := target.get_comp(C_Wire) as C_Wire if target != null else null
	if w == null:
		return
	_syncing = true
	_twist.set_pressed_no_signal(w.twist)
	_color.select(w.palette + 1)
	_syncing = false


func _on_color_selected(index: int) -> void:
	if _syncing or target == null:
		return
	var w := target.get_comp(C_Wire) as C_Wire
	if w != null:
		w.set_palette(index - 1)


func _on_twist_toggled(_on: bool) -> void:
	if _syncing:
		return
	var w := target.get_comp(C_Wire) as C_Wire if target else null
	if w:
		w.toggle_twist()
	refresh()
