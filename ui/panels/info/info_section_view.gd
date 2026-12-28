class_name InfoSectionView extends RefCounted

# XX claude-terra 13.14 H2d (новый файл; код вынесен из InfoVisualTab, поведение то же)
###########################
## Рисует строки InfoSection контролами и обновляет их значения. Общий для вкладки «Вид» (секции компонентов цели) и вкладки
## «Инструмент» (секции настроек инструмента). Строки типа note сюда не попадают: их выносит вкладка в подвал.
## Вид строк задаётся шаблонами rows/row_*.tscn (InfoRow), здесь только связь значений и действий с их узлами.
###########################

## Готовые цвета строки color: выбираются одним щелчком, любой другой даёт кнопка палитры в конце ряда
const SWATCHES: PackedStringArray = ["ffffff", "bfbfbf", "808080", "404040", "d9c9a3", "a9825a", "6e4a2e", "9e3b2f",
		"c8732f", "d9b23a", "5f7d3a", "2f5d46", "4c7fa6", "2f4a7a"]


## Строки для блоков с прямыми сигналами (карточки навесов и устройств): значение ставится до подключения
const SPIN_ROW := preload("res://ui/panels/info/rows/row_spin.tscn")
const TEXT_ROW := preload("res://ui/panels/info/rows/row_text.tscn")


static func _row(box: Control, scene: PackedScene, caption: String) -> Control:
	var row := scene.instantiate() as InfoRow
	row.caption = caption
	box.add_child(row)
	return row.get_node("%Control") as Control


static func spin_row(box: Control, caption: String, value: float, lo: float, hi: float, step: float, cb: Callable) -> SpinBox:
	var sp := _row(box, SPIN_ROW, caption) as SpinBox
	sp.min_value = lo
	sp.max_value = hi
	sp.step = step
	sp.value = clampf(value, lo, hi)
	sp.value_changed.connect(cb)
	return sp


static func check_row(box: Control, caption: String, on: bool, cb: Callable) -> void:
	var b := _row(box, ROWS[&"toggle"], caption) as BaseButton
	b.set_pressed_no_signal(on)
	b.toggled.connect(cb)


static func list_row(box: Control, caption: String, titles: Array, selected: int, cb: Callable) -> OptionButton:
	var o := _row(box, ROWS[&"list"], caption) as OptionButton
	for title in titles:
		o.add_item(String(title))
	o.select(selected)
	o.item_selected.connect(cb)
	return o


static func text_row(box: Control, caption: String, text: String, placeholder: String) -> LineEdit:
	var e := _row(box, TEXT_ROW, caption) as LineEdit
	e.text = text
	e.placeholder_text = placeholder
	return e


## Шаблоны строк по типу InfoSection
const ROWS := {
	&"label": preload("res://ui/panels/info/rows/row_label.tscn"),
	&"toggle": preload("res://ui/panels/info/rows/row_toggle.tscn"),
	&"button": preload("res://ui/panels/info/rows/row_button.tscn"),
	&"slider": preload("res://ui/panels/info/rows/row_slider.tscn"),
	&"list": preload("res://ui/panels/info/rows/row_list.tscn"),
	&"pick": preload("res://ui/panels/info/rows/row_pick.tscn"),
	&"color": preload("res://ui/panels/info/rows/row_color.tscn"),
}
const HEAD := preload("res://ui/panels/info/rows/section_head.tscn")
const NOTE := preload("res://ui/panels/info/rows/row_note.tscn")


## Заголовок секции из шаблона
static func make_head(title: String) -> Label:
	var head := HEAD.instantiate() as Label
	head.text = title
	return head


## Строка из шаблона, уже связанная с данными. Живые строки дописываются в live: [{type, row, control, spin, picker}]
## (spin: поле числа у слайдера, picker: палитра у цвета, у остальных строк null)
static func make_row(row: Dictionary, live: Array[Dictionary]) -> Control:
	var scene: PackedScene = ROWS.get(row.type, ROWS[&"label"])
	var node := scene.instantiate() as InfoRow
	bind_row(node, row, live)
	return node


## Связывает готовый узел строки (из шаблона или из сцены раскладки) с данными.
## false: в узле нет %Control нужного класса, строка не связана
static func bind_row(node: InfoRow, row: Dictionary, live: Array[Dictionary]) -> bool:
	var type: StringName = row.type
	var ctl := node.get_node_or_null("%Control") as Control
	if not _fits(type, ctl):
		push_warning("InfoRow «%s»: нет %%Control подходящего класса для типа %s" % [node.name, type])
		return false
	node.caption = String(row.title)
	var spin: SpinBox
	var picker: ColorPickerButton
	match type:
		&"button":
			(ctl as BaseButton).pressed.connect(func() -> void: (row.action as Callable).call())
			return true
		&"toggle":
			(ctl as BaseButton).toggled.connect(func(on: bool) -> void: (row.setter as Callable).call(on))
		&"slider":
			var s := ctl as Range
			# диапазон ставится до подключения сигналов: зажатие значения не должно звать setter
			s.min_value = float(row.min)
			s.max_value = float(row.max)
			s.step = float(row.step)
			# H2f: рядом с ползунком число: показывает значение и принимает точный ввод (Enter или выход из поля применяют)
			spin = node.get_node_or_null("%Spin") as SpinBox
			var sp := spin
			if sp != null:
				sp.min_value = s.min_value
				sp.max_value = s.max_value
				sp.step = s.step
				sp.get_line_edit().text_submitted.connect(func(_t: String) -> void: sp.get_line_edit().release_focus())
				sp.value_changed.connect(func(v: float) -> void:
					s.set_value_no_signal(v)
					(row.setter as Callable).call(v))
			s.value_changed.connect(func(v: float) -> void:
				if sp != null:
					sp.set_value_no_signal(v)
				(row.setter as Callable).call(v))
		&"color":
			picker = node.get_node_or_null("%Picker") as ColorPickerButton
			if picker == null:
				push_warning("InfoRow «%s»: нет %%Picker" % node.name)
				return false
			var c := picker
			c.popup_closed.connect(func() -> void: (row.setter as Callable).call(c.color))
			for html in SWATCHES:
				ctl.add_child(_swatch(Color.html(html), row, c))
			if c.get_parent() == ctl:
				ctl.move_child(c, -1)   # палитра в конце ряда
		&"pick":
			var il := ctl as ItemList
			il.clear()
			var ids: Array = row.ids
			var titles: Array = row.titles
			var icons: Array = row.icons
			for i in ids.size():
				il.add_item(String(titles[i]), icons[i] as Texture2D)
				il.set_item_metadata(i, ids[i])
			il.item_selected.connect(func(i: int) -> void: (row.setter as Callable).call(il.get_item_metadata(i)))
		&"list":
			var o := ctl as OptionButton
			o.clear()
			var ids: Array = row.ids
			var titles: Array = row.titles
			for i in ids.size():
				o.add_item(String(titles[i]), i)
				o.set_item_metadata(i, ids[i])
			o.item_selected.connect(func(i: int) -> void: (row.setter as Callable).call(o.get_item_metadata(i)))
	live.append({"type": type, "row": row, "control": ctl, "spin": spin, "picker": picker})
	return true


static func _fits(type: StringName, ctl: Control) -> bool:
	match type:
		&"button", &"toggle":
			return ctl is BaseButton
		&"slider":
			return ctl is Range
		&"list":
			return ctl is OptionButton
		&"pick":
			return ctl is ItemList
		&"color":
			return ctl is Container
		_:
			return ctl is Label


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
			(ctl as BaseButton).set_pressed_no_signal(bool((row.getter as Callable).call()))
		&"slider":
			var sl := ctl as Range
			var val := float((row.getter as Callable).call())
			sl.set_value_no_signal(val)
			var spin: SpinBox = v.get("spin")
			if spin != null and is_instance_valid(spin) and not spin.get_line_edit().has_focus():
				spin.set_value_no_signal(val)   # пока игрок печатает число, живое значение его не перебивает
		&"color":
			var c: ColorPickerButton = v.get("picker")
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
