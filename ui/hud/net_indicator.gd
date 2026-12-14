class_name NetIndicator extends VBoxContainer

# XX claude-wire W9f (новый файл)
#####################
## Индикатор сети: основа DC-индикатора и индикатора шины (ATTN_10 D3, ATTN_23 W9f)
#####################
## Независим от 2D-пульта: берёт данные своей сети из PGM, а не у панели управления. Состав: заголовок сети, три лампы (слово плюс знак ● или ○,
## цвета из темы: LampOn, LampWarn, LampBad, LampOff), полоса тока, текст нагрузки, кнопка «Сеть» (если нужна) и «Сброс».
## Наследник задаёт названия ламп и считает значения в `_update()`. Обновляется по сигналам PGM (шаг решателя 10 Гц, события защиты,
## загрузка, сброс) и только пока виден.

var _model: Label
var _lamps: Array[Label] = []
var _bar: ProgressBar
var _bar_label: Label
var _supply: Label
var _list: Label
var _mains_btn: CheckButton
var _reset_btn: Button


func _ready() -> void:
	add_theme_constant_override(&"separation", 6)
	_model = Label.new()
	_model.theme_type_variation = &"LabelSmall"
	add_child(_model)
	var row := HBoxContainer.new()
	row.add_theme_constant_override(&"separation", 16)
	add_child(row)
	for i in 3:
		var l := Label.new()
		l.theme_type_variation = &"LampOff"
		row.add_child(l)
		_lamps.append(l)
	_bar = ProgressBar.new()
	_bar.custom_minimum_size = Vector2(0, 12)
	_bar.show_percentage = false
	_bar.tooltip_text = "Ток цепи. Шкала до удвоенного предела защиты: середина полосы это предел"
	add_child(_bar)
	_bar_label = Label.new()
	_bar_label.theme_type_variation = &"LabelSmall"
	_bar_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_bar_label.custom_minimum_size = Vector2(120, 0)
	add_child(_bar_label)
	_supply = Label.new()
	_supply.theme_type_variation = &"LabelSmall"
	_supply.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_supply.custom_minimum_size = Vector2(120, 0)
	add_child(_supply)
	_list = Label.new()
	_list.theme_type_variation = &"LabelSmall"
	_list.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_list.custom_minimum_size = Vector2(120, 0)
	add_child(_list)
	var btns := HBoxContainer.new()
	btns.add_theme_constant_override(&"separation", 8)
	add_child(btns)
	_mains_btn = CheckButton.new()
	_mains_btn.text = "Сеть"
	_mains_btn.focus_mode = Control.FOCUS_NONE
	_mains_btn.toggled.connect(func(on: bool) -> void: PGM.set_mains(on))
	btns.add_child(_mains_btn)
	_reset_btn = Button.new()
	_reset_btn.text = "Сброс"
	_reset_btn.focus_mode = Control.FOCUS_NONE
	_reset_btn.pressed.connect(_on_reset)
	btns.add_child(_reset_btn)

	PGM.solver_stepped.connect(refresh)
	PGM.output_event.connect(func(_l: int, _k: String, _r: String) -> void: refresh())
	PGM.power_updated.connect(func(_l: int, _v: float) -> void: refresh())
	PGM.bus_event.connect(func(_k: String) -> void: refresh())
	PGM.sources_changed.connect(refresh)
	PGM.state_loaded.connect(refresh)
	PGM.state_reset.connect(refresh)
	visibility_changed.connect(refresh)
	refresh()


func refresh() -> void:
	if _model == null or not is_visible_in_tree():
		return
	_update()


## Наследник: заполнить _model, лампы, полосу и тексты. Помощники ниже
func _update() -> void:
	pass


## Строка питающей сети, одинаковая в обоих индикаторах: ватты всего из ёмкости и разбивка по сетям. Пусто, если правила сеть не требуют
func _supply_text() -> String:
	if not PGM.rules.supply_required:
		return ""
	var t := "Питающая сеть 230 В: %.1f из %.0f Вт (рельсы %.1f, шина %.1f)" % [PGM.mains.total_w(), PGM.mains.capacity_w, PGM.rails_w(), PGM.bus_power_w()]
	if not PGM.mains.on:
		t += " · сеть выключена"
	elif PGM.mains.overloaded:
		t += " · перегрузка сети"
	return t


func _set_supply() -> void:
	var t := _supply_text()
	_supply.text = t
	_supply.visible = t != ""


## Нажатие «Сброс»: наследник сбрасывает защиту своей сети
func _on_reset() -> void:
	pass

## Лампа i: слово, знак ● или ○ и тип темы (цвет). Погасшая LampOff, у лампы «Сеть» при выключенной сети off_type = LampBad (красная)
func _set_lamp(i: int, text: String, on: bool, lit_type: StringName, off_type: StringName = &"LampOff") -> void:
	var l := _lamps[i]
	l.text = ("● " if on else "○ ") + text
	l.theme_type_variation = lit_type if on else off_type


## Полоса тока: обычная, при перегрузке жёлтая, при срабатывании защиты красная (из темы)
func _set_bar(value: float, limit: float, over: bool, tripped: bool) -> void:
	_bar.max_value = maxf(limit * 2.0, 0.1)
	_bar.value = value
	_bar.theme_type_variation = &"ProgressBarBad" if tripped else (&"ProgressBarWarn" if over else &"")
