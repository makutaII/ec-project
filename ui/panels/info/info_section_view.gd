class_name InfoSectionView extends RefCounted

# XX claude-terra 13.14 H2d (новый файл; код вынесен из InfoVisualTab, поведение то же)
###########################
## Рисует строки InfoSection контролами и обновляет их значения. Общий для вкладки «Вид» (секции компонентов цели) и вкладки
## «Инструмент» (секции настроек инструмента). Строки типа note сюда не попадают: их выносит вкладка в подвал.
###########################

## Готовые цвета строки color: выбираются одним щелчком, любой другой даёт кнопка палитры в конце ряда
const SWATCHES: PackedStringArray = ["ffffff", "bfbfbf", "808080", "404040", "d9c9a3", "a9825a", "6e4a2e", "9e3b2f",
		"c8732f", "d9b23a", "5f7d3a", "2f5d46", "4c7fa6", "2f4a7a"]


## Контрол строки InfoSection (button, label, toggle, slider, list, pick, color). Живые строки дописываются в live: [{type, row, control, spin}]
## (spin: поле числа у слайдера, у остальных строк null)
static func make_row(row: Dictionary, live: Array[Dictionary]) -> Control:
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", 8)
	var type: StringName = row.type
	if type == &"button":
		var b := Button.new()
		b.text = String(row.title)
		b.pressed.connect(func() -> void: (row.action as Callable).call())
		h.add_child(b)
		return h
	var cap := Label.new()
	cap.text = String(row.title)
	cap.custom_minimum_size = Vector2(100, 0)
	cap.theme_type_variation = &"LabelSmall"
	cap.clip_text = true
	cap.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	cap.tooltip_text = cap.text
	cap.mouse_filter = Control.MOUSE_FILTER_PASS
	h.add_child(cap)
	var ctl: Control
	var extra: SpinBox   # H2f: поле числа у слайдера
	match type:
		&"label":
			ctl = Label.new()
		&"toggle":
			var t := CheckButton.new()
			t.focus_mode = Control.FOCUS_NONE
			t.toggled.connect(func(on: bool) -> void: (row.setter as Callable).call(on))
			ctl = t
		&"slider":
			var s := HSlider.new()
			s.min_value = float(row.min)
			s.max_value = float(row.max)
			s.step = float(row.step)
			s.custom_minimum_size = Vector2(80, 0)
			s.size_flags_vertical = Control.SIZE_SHRINK_CENTER
			ctl = s
			# H2f: рядом с ползунком число: показывает значение и принимает точный ввод (Enter или выход из поля применяют)
			var sp := SpinBox.new()
			sp.min_value = s.min_value
			sp.max_value = s.max_value
			sp.step = s.step
			sp.custom_minimum_size = Vector2(72, 0)
			sp.get_line_edit().alignment = HORIZONTAL_ALIGNMENT_RIGHT
			sp.get_line_edit().text_submitted.connect(func(_t: String) -> void: sp.get_line_edit().release_focus())
			s.value_changed.connect(func(v: float) -> void:
				sp.set_value_no_signal(v)
				(row.setter as Callable).call(v))
			sp.value_changed.connect(func(v: float) -> void:
				s.set_value_no_signal(v)
				(row.setter as Callable).call(v))
			extra = sp
		&"color":
			var flow := HFlowContainer.new()
			var c := ColorPickerButton.new()
			c.focus_mode = Control.FOCUS_NONE
			c.edit_alpha = false
			c.custom_minimum_size = Vector2(44, 20)
			c.tooltip_text = "Другой цвет"
			c.popup_closed.connect(func() -> void: (row.setter as Callable).call(c.color))
			for html in SWATCHES:
				flow.add_child(_swatch(Color.html(html), row, c))
			flow.add_child(c)
			ctl = flow
		&"pick":
			var il := ItemList.new()
			il.focus_mode = Control.FOCUS_NONE
			il.fixed_icon_size = Vector2i(24, 24)
			il.custom_minimum_size = Vector2(120, 130)
			var ids: Array = row.ids
			var titles: Array = row.titles
			var icons: Array = row.icons
			for i in ids.size():
				il.add_item(String(titles[i]), icons[i] as Texture2D)
				il.set_item_metadata(i, ids[i])
			il.item_selected.connect(func(i: int) -> void: (row.setter as Callable).call(il.get_item_metadata(i)))
			ctl = il
		&"list":
			var o := OptionButton.new()
			o.focus_mode = Control.FOCUS_NONE
			o.fit_to_longest_item = false   # ширину не задает самый длинный пункт
			o.clip_text = true
			o.custom_minimum_size.x = 80
			var ids: Array = row.ids
			var titles: Array = row.titles
			for i in ids.size():
				o.add_item(String(titles[i]), i)
				o.set_item_metadata(i, ids[i])
			o.item_selected.connect(func(i: int) -> void: (row.setter as Callable).call(o.get_item_metadata(i)))
			ctl = o
		_:
			ctl = Label.new()
	ctl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	h.add_child(ctl)
	if extra != null:
		h.add_child(extra)
	live.append({"type": type, "row": row, "control": ctl, "spin": extra})
	return h


## Обновить контрол живой строки значением из getter (без сигнала setter)
static func refresh_row(v: Dictionary) -> void:
	var row: Dictionary = v.row
	var ctl: Control = v.control
	if not is_instance_valid(ctl):
		return
	match v.type:
		&"label":
			var val: Variant = row.value
			(ctl as Label).text = str((val as Callable).call() if val is Callable else val)
		&"toggle":
			(ctl as CheckButton).set_pressed_no_signal(bool((row.getter as Callable).call()))
		&"slider":
			var sl := ctl as HSlider
			var val := float((row.getter as Callable).call())
			sl.set_value_no_signal(val)
			var spin: SpinBox = v.get("spin")
			if spin != null and is_instance_valid(spin) and not spin.get_line_edit().has_focus():
				spin.set_value_no_signal(val)   # пока игрок печатает число, живое значение его не перебивает
		&"color":
			var c := ctl.get_child(ctl.get_child_count() - 1) as ColorPickerButton
			if not c.get_popup().visible:
				c.color = (row.getter as Callable).call()
		&"pick":
			var il := ctl as ItemList
			var cur: Variant = (row.getter as Callable).call()
			for i in il.item_count:
				if typeof(il.get_item_metadata(i)) == typeof(cur) and il.get_item_metadata(i) == cur:
					if not il.is_selected(i):   # прокрутка к выбранному только при смене: игроку можно листать список
						il.select(i)
						il.ensure_current_is_visible()
					return
			il.deselect_all()
		&"list":
			var o := ctl as OptionButton
			var cur: Variant = (row.getter as Callable).call()
			for i in o.item_count:
				if typeof(o.get_item_metadata(i)) == typeof(cur) and o.get_item_metadata(i) == cur:
					o.select(i)
					break


static func _swatch(col: Color, row: Dictionary, picker: ColorPickerButton) -> Button:
	var b := Button.new()
	b.focus_mode = Control.FOCUS_NONE
	b.custom_minimum_size = Vector2(20, 20)
	var box := StyleBoxFlat.new()
	box.bg_color = col
	box.set_border_width_all(1)
	box.border_color = Color(0, 0, 0, 0.5)
	for state: String in ["normal", "hover", "pressed"]:
		b.add_theme_stylebox_override(state, box)
	b.pressed.connect(func() -> void:
		picker.color = col
		(row.setter as Callable).call(col))
	return b
