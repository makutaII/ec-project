class_name DebugCarTab extends DebugTab

# XX claude-car CS6 D7 (новый файл)
###########################
## Вкладка F3 «Car»: поведение машины вне провода (D7)
###########################
## Числа общие для всех машин (CarTuning), живут в настройках и переживают перезапуск. Падение и кувырок, проба препятствий, толкание.
## Кнопка «R» у строки возвращает значение по умолчанию, «Вернуть все» сбрасывает всё. Поведение вагона правит вкладка Tuning, здесь только машины.

var _spins: Dictionary = {}


func _init() -> void:
	name = &"Car"
	add_child(make_note("Поведение машины вне провода: падение, кувырок, упор в препятствие и толкание. Числа общие для всех машин и сохраняются."))
	for g in CarTuning.GROUPS:
		add_child(make_header(String(g.title)))
		var grid := GridContainer.new()
		grid.columns = 3
		grid.add_theme_constant_override(&"h_separation", 6)
		add_child(grid)
		for p in CarTuning.PARAMS:
			if p[1] != g.id:
				continue
			var key: StringName = p[0]
			var lab := Label.new()
			lab.text = String(p[2])
			lab.tooltip_text = String(p[7])
			lab.mouse_filter = Control.MOUSE_FILTER_PASS
			lab.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			grid.add_child(lab)
			var sp := make_spin(float(p[3]), float(p[4]), float(p[5]))
			sp.set_value_no_signal(CarTuning.v(key))
			sp.value_changed.connect(func(v: float) -> void: CarTuning.set_v(key, v))
			grid.add_child(sp)
			_spins[key] = sp
			var rb := Button.new()
			rb.text = "R"
			rb.tooltip_text = "Значение по умолчанию: %s" % str(p[6])
			rb.pressed.connect(func() -> void:
				CarTuning.reset(key)
				sp.set_value_no_signal(CarTuning.v(key)))
			grid.add_child(rb)
	var all := Button.new()
	all.text = "Вернуть все"
	all.pressed.connect(func() -> void:
		CarTuning.reset_all()
		for k in _spins:
			(_spins[k] as SpinBox).set_value_no_signal(CarTuning.v(k)))
	add_child(all)
