class_name DebugCarTab extends DebugTab

# XX claude-car CS6 D7 (новый файл)
###########################
## Вкладка F3 «Car»: поведение машины вне провода (D7)
###########################
## Числа общие для всех машин (CarTuning) и живут в настройках пользователя. Падение и кувырок, проба препятствий, толкание.
## «Вернуть все» и «R» у строки возвращают умолчания. «В умолчания» записывает текущие числа в data/car_tuning.tres (общие умолчания для всех машин,
## в репозитории; паспорта машин их не хранят), «Копировать» кладёт отличия от умолчаний в буфер текстом «ключ = значение».
## Имена переменных под подписью показывает галка «Переменные» в заголовке панели. Поведение вагона правит вкладка Tuning, здесь только машины.

var _spins: Dictionary = {}
var _passport_btn: Button
var _copy_btn: Button
var _status: Label
var _confirm: ConfirmationDialog


func _init() -> void:
	name = &"Car"
	add_child(make_note("Поведение машины вне провода: падение, кувырок, упор в препятствие и толкание. Числа общие для всех машин и сохраняются в настройках. «В умолчания» записывает их в data/car_tuning.tres для всех."))
	var reset_all := Button.new()
	reset_all.text = "Вернуть все (умолчания)"
	reset_all.pressed.connect(_reset_all)
	add_child(reset_all)
	var prow := HBoxContainer.new()
	add_child(prow)
	_passport_btn = Button.new()
	_passport_btn.text = "В умолчания..."
	_passport_btn.pressed.connect(_ask_save)
	prow.add_child(_passport_btn)
	_copy_btn = Button.new()
	_copy_btn.text = "Копировать"
	_copy_btn.tooltip_text = "Скопировать отличия от умолчаний текстом «ключ = значение»"
	_copy_btn.pressed.connect(_copy_diff)
	prow.add_child(_copy_btn)
	_status = make_note("")
	_status.hide()
	add_child(_status)
	_confirm = ConfirmationDialog.new()
	_confirm.title = "В умолчания"
	_confirm.ok_button_text = "Записать"
	_confirm.dialog_autowrap = true
	_confirm.confirmed.connect(_write_defaults)
	add_child(_confirm)
	for g in CarTuning.GROUPS:
		var fold := FoldableContainer.new()
		fold.title = String(g.title)
		var grid := GridContainer.new()
		grid.columns = 3
		grid.add_theme_constant_override(&"h_separation", 6)
		fold.add_child(grid)
		add_child(fold)
		for p in CarTuning.PARAMS:
			if p[1] != g.id:
				continue
			_add_row(grid, p)
	_update_buttons()


func _add_row(grid: GridContainer, p: Array) -> void:
	var key: StringName = p[0]
	var cell := VBoxContainer.new()
	cell.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	cell.mouse_filter = Control.MOUSE_FILTER_PASS
	cell.add_theme_constant_override(&"separation", -2)
	cell.tooltip_text = String(p[7])
	var lab := Label.new()
	lab.text = String(p[2])
	cell.add_child(lab)
	cell.add_child(make_var_label("CarTuning.%s" % String(key)))
	grid.add_child(cell)
	var sp := make_spin(float(p[3]), float(p[4]), float(p[5]))
	sp.set_value_no_signal(CarTuning.v(key))
	sp.value_changed.connect(func(v: float) -> void:
		CarTuning.set_v(key, v)
		_update_buttons())
	grid.add_child(sp)
	_spins[key] = sp
	var rb := Button.new()
	rb.text = "R"
	rb.flat = true
	rb.tooltip_text = "Вернуть умолчание: %s" % String.num(CarTuning.default_of(key), 4)
	rb.pressed.connect(func() -> void:
		CarTuning.reset(key)
		sp.set_value_no_signal(CarTuning.v(key))
		_update_buttons())
	grid.add_child(rb)


func opened() -> void:
	for k in _spins:
		(_spins[k] as SpinBox).set_value_no_signal(CarTuning.v(k))
	_update_buttons()


func _reset_all() -> void:
	CarTuning.reset_all()
	for k in _spins:
		(_spins[k] as SpinBox).set_value_no_signal(CarTuning.v(k))
	_update_buttons()


func _update_buttons() -> void:
	var changed := not CarTuning.diff().is_empty()
	_passport_btn.disabled = not changed
	_passport_btn.tooltip_text = "Записать текущие числа в data/car_tuning.tres: общие умолчания всех машин (в репозитории)"
	_copy_btn.disabled = not changed


func _ask_save() -> void:
	var text := "Записать текущие числа в %s?\n\n" % CarTuning.PATH
	for d in CarTuning.diff():
		text += "%s: %s -> %s\n" % [d.label, String.num(d.old, 4), String.num(d.value, 4)]
	text += "\nЭто общие умолчания для всех машин, не паспорт одного типа. Файл попадает в репозиторий; у других игроков значения из настроек остаются своими, пока они не нажмут «Вернуть все»."
	_confirm.dialog_text = text
	_confirm.popup_centered(Vector2i(480, 0))


func _write_defaults() -> void:
	var result := CarTuning.save_defaults()
	_status.text = String(result.message)
	_status.add_theme_color_override(&"font_color", Color(0.4, 1.0, 0.5) if result.ok else Color(1.0, 0.5, 0.4))
	_status.show()
	_update_buttons()


func _copy_diff() -> void:
	DisplayServer.clipboard_set(CarTuning.diff_text())
	_status.text = "Отличия от умолчаний скопированы в буфер."
	_status.add_theme_color_override(&"font_color", Color(0.7, 0.7, 0.7))
	_status.show()
