class_name RoadPanel extends VBoxContainer

# XX claude-car R2 (новый файл)
########################
## Track Studio: вкладка «Дорога» (ATTN_28, R2)
########################
## Правка зон профиля дороги (TrackStyle.road_zones): список зон слева направо, у выбранной вид, ширина, высота, скос, тайл и материал.
## Материал полосы это шейдер дороги (срединная и кромочные линии, цвет асфальта), остальных зон обычный (цвет, шероховатость, текстура).
## Пресеты и перевод старого профиля балласта в зону лежат в lib/road_presets.gd. Любая правка идёт через studio.set_field("road_zones", ...),
## поэтому превью, паспорт и признак «не сохранено» работают как у остальных вкладок.

const KIND_NAMES := ["Полоса", "Бордюр", "Тротуар", "Обочина"]
const MAT_NAMES := ["Шейдер дороги", "Обычный материал"]
const DIR_NAMES := ["Любое", "Вперёд (A → B)", "Назад (B → A)"]

var studio                      # track_studio.gd: get_style(), set_field(), say()

var _note: Label
var _preset_opt: OptionButton
var _list: ItemList
var _editor: VBoxContainer
var _kind_opt: OptionButton
var _dir_row: HBoxContainer   # R3: направление движения по полосе
var _dir_opt: OptionButton
var _width: SpinBox
var _height: SpinBox
var _bevel: SpinBox
var _tile_x: SpinBox
var _tile_y: SpinBox
var _mat_opt: OptionButton
var _shader_box: VBoxContainer
var _plain_box: VBoxContainer
var _asphalt: ColorPickerButton
var _center_chk: CheckBox
var _line_color: ColorPickerButton
var _line_width: SpinBox
var _edge_chk: CheckBox
var _edge_left: CheckBox
var _edge_right: CheckBox
var _edge_color: ColorPickerButton
var _edge_width: SpinBox
var _edge_inset: SpinBox
var _alb: ColorPickerButton
var _rough: SpinBox
var _tex_label: Label
var _tex_dialog: FileDialog
var _syncing := false


func setup(studio_ref) -> void:
	studio = studio_ref
	_build()
	refresh_from_style()


# ==========================================
# Построение интерфейса
# ==========================================

func _build() -> void:
	var sc := ScrollContainer.new()
	sc.size_flags_vertical = Control.SIZE_EXPAND_FILL
	sc.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	add_child(sc)
	var v := VBoxContainer.new()
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sc.add_child(v)

	_note = Label.new()
	_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_note.custom_minimum_size = Vector2(300, 0)
	v.add_child(_note)

	var r1 := _row(v, "Пресет")
	_preset_opt = OptionButton.new()
	_preset_opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for p in RoadPresets.PRESETS:
		_preset_opt.add_item(p)
	r1.add_child(_preset_opt)
	_button(r1, "Применить", func(): apply_preset(RoadPresets.PRESETS[_preset_opt.selected]))
	var r2 := HBoxContainer.new()
	v.add_child(r2)
	_button(r2, "Из профиля балласта", convert_from_profile)
	_button(r2, "Убрать зоны", clear_zones)

	v.add_child(HSeparator.new())
	_list = ItemList.new()
	_list.custom_minimum_size = Vector2(0, 120)
	_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_list.item_selected.connect(_on_list_selected)
	v.add_child(_list)
	var r3 := HBoxContainer.new()
	v.add_child(r3)
	_button(r3, "Добавить", func(): add_zone(RoadZone.Kind.LANE if _style_zones().is_empty() else RoadZone.Kind.SIDEWALK))
	_button(r3, "Удалить", remove_selected)
	_button(r3, "Влево", func(): move_selected(-1))
	_button(r3, "Вправо", func(): move_selected(1))

	_editor = VBoxContainer.new()
	_editor.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	v.add_child(_editor)
	_build_editor()

	_tex_dialog = FileDialog.new()
	_tex_dialog.file_mode = FileDialog.FILE_MODE_OPEN_FILE
	_tex_dialog.access = FileDialog.ACCESS_RESOURCES
	_tex_dialog.filters = PackedStringArray(["*.png, *.jpg, *.jpeg, *.webp ; Текстуры"])
	_tex_dialog.title = "Текстура зоны"
	_tex_dialog.file_selected.connect(_on_texture_picked)
	add_child(_tex_dialog)


func _build_editor() -> void:
	var r := _row(_editor, "Вид")
	_kind_opt = OptionButton.new()
	_kind_opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for n in KIND_NAMES:
		_kind_opt.add_item(n)
	_kind_opt.item_selected.connect(_on_kind)
	r.add_child(_kind_opt)
	_dir_row = _row(_editor, "Направление")
	_dir_opt = OptionButton.new()
	_dir_opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for n in DIR_NAMES:
		_dir_opt.add_item(n)
	_dir_opt.item_selected.connect(_on_direction)
	_dir_row.add_child(_dir_opt)
	_width = _spin(_editor, "Ширина, ю", 0.02, 30.0, 0.05, _on_width)
	_height = _spin(_editor, "Высота верха, ю", 0.0, 5.0, 0.01, _on_height)
	_bevel = _spin(_editor, "Скос, ю", 0.0, 2.0, 0.01, _on_bevel)
	_tile_x = _spin(_editor, "Тайл вдоль, ю (0: без)", 0.0, 100.0, 0.1, _on_tile)
	_tile_y = _spin(_editor, "Тайл поперёк, ю (0: по зоне)", 0.0, 100.0, 0.1, _on_tile)

	var mr := _row(_editor, "Материал")
	_mat_opt = OptionButton.new()
	_mat_opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for n in MAT_NAMES:
		_mat_opt.add_item(n)
	_mat_opt.item_selected.connect(_on_mat_type)
	mr.add_child(_mat_opt)

	_shader_box = VBoxContainer.new()
	_editor.add_child(_shader_box)
	_asphalt = _color(_shader_box, "Цвет асфальта", _on_shader_param.bind("asphalt_color"))
	_center_chk = _check(_shader_box, "Срединная линия", _on_shader_param.bind("line_enabled"))
	_line_color = _color(_shader_box, "Цвет срединной", _on_shader_param.bind("line_color"))
	_line_width = _spin(_shader_box, "Ширина срединной (доля)", 0.0, 0.5, 0.005, _on_shader_param.bind("line_width"))
	_edge_chk = _check(_shader_box, "Кромочные линии", _on_shader_param.bind("edge_line_enabled"))
	_edge_left = _check(_shader_box, "Слева", _on_shader_param.bind("edge_line_left"))
	_edge_right = _check(_shader_box, "Справа", _on_shader_param.bind("edge_line_right"))
	_edge_color = _color(_shader_box, "Цвет кромочных", _on_shader_param.bind("edge_line_color"))
	_edge_width = _spin(_shader_box, "Ширина кромочных (доля)", 0.0, 0.3, 0.005, _on_shader_param.bind("edge_line_width"))
	_edge_inset = _spin(_shader_box, "Отступ от края (доля)", 0.0, 0.4, 0.005, _on_shader_param.bind("edge_line_inset"))

	_plain_box = VBoxContainer.new()
	_editor.add_child(_plain_box)
	_alb = _color(_plain_box, "Цвет", _on_plain_color)
	_rough = _spin(_plain_box, "Шероховатость", 0.0, 1.0, 0.01, _on_plain_rough)
	var tr := _row(_plain_box, "Текстура")
	_tex_label = Label.new()
	_tex_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_tex_label.clip_text = true
	tr.add_child(_tex_label)
	_button(tr, "Выбрать", func(): _tex_dialog.popup_centered_ratio(0.6))
	_button(tr, "Сбросить", _on_texture_cleared)


func _row(parent: Control, text: String) -> HBoxContainer:
	var h := HBoxContainer.new()
	var l := Label.new()
	l.text = text
	l.custom_minimum_size = Vector2(150, 0)
	h.add_child(l)
	parent.add_child(h)
	return h


func _button(parent: Control, text: String, cb: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.pressed.connect(cb)
	parent.add_child(b)
	return b


func _spin(parent: Control, text: String, lo: float, hi: float, step: float, cb: Callable) -> SpinBox:
	var h := _row(parent, text)
	var s := SpinBox.new()
	s.min_value = lo
	s.max_value = hi
	s.step = step
	s.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	s.value_changed.connect(cb)
	h.add_child(s)
	return s


func _check(parent: Control, text: String, cb: Callable) -> CheckBox:
	var c := CheckBox.new()
	c.text = text
	c.toggled.connect(cb)
	parent.add_child(c)
	return c


func _color(parent: Control, text: String, cb: Callable) -> ColorPickerButton:
	var h := _row(parent, text)
	var c := ColorPickerButton.new()
	c.custom_minimum_size = Vector2(60, 24)
	c.edit_alpha = false
	c.color_changed.connect(cb)
	h.add_child(c)
	return c


# ==========================================
# Данные
# ==========================================

func _style() -> TrackStyle:
	return studio.get_style() if studio != null else null


func _style_zones() -> Array[RoadZone]:
	var s := _style()
	return s.road_zones if s != null else []


func selected_index() -> int:
	var sel := _list.get_selected_items()
	return sel[0] if not sel.is_empty() else -1


func _selected_zone() -> RoadZone:
	var i := selected_index()
	var zs := _style_zones()
	return zs[i] if i >= 0 and i < zs.size() else null


## Записать список зон в стиль через студию: превью, паспорт и признак «не сохранено»
func _commit() -> void:
	var s := _style()
	if s != null:
		studio.set_field("road_zones", s.road_zones)


## Перечитать стиль: список зон, редактор выбранной зоны. Зовёт студия при смене стиля
func refresh_from_style() -> void:
	if _list == null:
		return
	var keep := selected_index()
	_syncing = true
	_list.clear()
	var zs := _style_zones()
	for z in zs:
		_list.add_item(RoadPresets.zone_title(z))
	if zs.is_empty():
		_note.text = "Зон нет: дорога строится из профиля балласта (вкладка «Профили»). Выберите пресет или переведите профиль в зону."
	else:
		_note.text = "Зоны слева направо. Ось пути по центру первой полосы, остальные зоны по сторонам от неё. Высота машин берётся от верха полосы."
	if not zs.is_empty():
		_list.select(clampi(keep, 0, zs.size() - 1) if keep >= 0 else 0)
	_syncing = false
	_fill_editor()


func _fill_editor() -> void:
	var z := _selected_zone()
	_editor.visible = z != null
	if z == null:
		return
	_syncing = true
	_kind_opt.select(int(z.kind))
	_dir_row.visible = z.kind == RoadZone.Kind.LANE
	_dir_opt.select(int(z.direction))
	_width.set_value_no_signal(z.width)
	_height.set_value_no_signal(z.height)
	_bevel.set_value_no_signal(z.bevel)
	_tile_x.set_value_no_signal(z.uv_tile.x)
	_tile_y.set_value_no_signal(z.uv_tile.y)
	var is_shader := z.material is ShaderMaterial
	_mat_opt.select(0 if is_shader else 1)
	_shader_box.visible = is_shader
	_plain_box.visible = not is_shader
	if is_shader:
		var m := z.material as ShaderMaterial
		_asphalt.color = _sp(m, "asphalt_color", Color(0.17, 0.17, 0.18))
		_center_chk.set_pressed_no_signal(bool(_sp(m, "line_enabled", true)))
		_line_color.color = _sp(m, "line_color", Color(0.9, 0.9, 0.84))
		_line_width.set_value_no_signal(float(_sp(m, "line_width", 0.04)))
		_edge_chk.set_pressed_no_signal(bool(_sp(m, "edge_line_enabled", false)))
		_edge_left.set_pressed_no_signal(bool(_sp(m, "edge_line_left", true)))
		_edge_right.set_pressed_no_signal(bool(_sp(m, "edge_line_right", true)))
		_edge_color.color = _sp(m, "edge_line_color", Color(0.9, 0.9, 0.84))
		_edge_width.set_value_no_signal(float(_sp(m, "edge_line_width", 0.03)))
		_edge_inset.set_value_no_signal(float(_sp(m, "edge_line_inset", 0.04)))
	else:
		var sm := z.material as StandardMaterial3D
		_alb.color = sm.albedo_color if sm != null else Color(0.5, 0.5, 0.5)
		_rough.set_value_no_signal(sm.roughness if sm != null else 0.9)
		_tex_label.text = sm.albedo_texture.resource_path.get_file() if sm != null and sm.albedo_texture else "нет"
	_syncing = false


## Параметр шейдера или значение по умолчанию, если он не задан в материале
func _sp(m: ShaderMaterial, name: String, default: Variant) -> Variant:
	var v: Variant = m.get_shader_parameter(name)
	return default if v == null else v


# ==========================================
# Действия над списком зон
# ==========================================

func apply_preset(name: String) -> void:
	var s := _style()
	if s == null:
		return
	s.road_zones = RoadPresets.preset(name)
	s.ballast_enabled = true
	_commit()
	refresh_from_style()
	studio.say("Пресет «%s»: %d зон" % [name, s.road_zones.size()])


func convert_from_profile() -> void:
	var s := _style()
	if s == null:
		return
	var zones := RoadPresets.from_profile(s)
	if zones.is_empty():
		studio.say("В профиле балласта нет точек: нечего переводить в зону", true)
		return
	s.road_zones = zones
	_commit()
	refresh_from_style()
	studio.say("Профиль балласта переведён в одну зону-полосу")


func clear_zones() -> void:
	var s := _style()
	if s == null or s.road_zones.is_empty():
		return
	s.road_zones = []
	_commit()
	refresh_from_style()
	studio.say("Зоны убраны: дорога строится из профиля балласта")


## Добавить зону вида kind справа от выбранной (или в конец)
func add_zone(kind: RoadZone.Kind) -> void:
	var s := _style()
	if s == null:
		return
	var z: RoadZone
	match kind:
		RoadZone.Kind.LANE:
			z = RoadPresets.lane()
		RoadZone.Kind.CURB:
			z = RoadPresets.curb()
		_:
			z = RoadPresets.sidewalk()
			z.kind = kind
	var at := selected_index() + 1 if selected_index() >= 0 else s.road_zones.size()
	var zs: Array[RoadZone] = s.road_zones.duplicate()
	zs.insert(at, z)
	s.road_zones = zs
	s.ballast_enabled = true
	_commit()
	refresh_from_style()
	_list.select(at)
	_fill_editor()


func remove_selected() -> void:
	var s := _style()
	var i := selected_index()
	if s == null or i < 0:
		return
	var zs: Array[RoadZone] = s.road_zones.duplicate()
	zs.remove_at(i)
	s.road_zones = zs
	_commit()
	refresh_from_style()


## dir -1 влево, 1 вправо
func move_selected(dir: int) -> void:
	var s := _style()
	var i := selected_index()
	var j := i + dir
	if s == null or i < 0 or j < 0 or j >= s.road_zones.size():
		return
	var zs: Array[RoadZone] = s.road_zones.duplicate()
	var t := zs[i]
	zs[i] = zs[j]
	zs[j] = t
	s.road_zones = zs
	_commit()
	refresh_from_style()
	_list.select(j)
	_fill_editor()


func select(i: int) -> void:
	if i >= 0 and i < _list.item_count:
		_list.select(i)
		_fill_editor()


func _on_list_selected(_i: int) -> void:
	_fill_editor()


# ==========================================
# Правка выбранной зоны
# ==========================================

func _edit(f: Callable) -> void:
	var z := _selected_zone()
	if _syncing or z == null:
		return
	f.call(z)
	_commit()
	_list.set_item_text(selected_index(), RoadPresets.zone_title(z))


func _on_kind(i: int) -> void:
	_edit(func(z: RoadZone): z.kind = i as RoadZone.Kind)
	_fill_editor()


func _on_direction(i: int) -> void:
	_edit(func(z: RoadZone): z.direction = i as RoadZone.Direction)


func _on_width(v: float) -> void:
	_edit(func(z: RoadZone): z.width = v)


func _on_height(v: float) -> void:
	_edit(func(z: RoadZone): z.height = v)


func _on_bevel(v: float) -> void:
	_edit(func(z: RoadZone): z.bevel = v)


func _on_tile(_v: float) -> void:
	_edit(func(z: RoadZone): z.uv_tile = Vector2(_tile_x.value, _tile_y.value))


func _on_mat_type(i: int) -> void:
	_edit(func(z: RoadZone):
		z.material = RoadPresets.lane_material() if i == 0 else RoadPresets.plain_material(Color(0.6, 0.6, 0.58)))
	_fill_editor()


func _on_shader_param(value: Variant, param: String) -> void:
	_edit(func(z: RoadZone):
		if z.material is ShaderMaterial:
			(z.material as ShaderMaterial).set_shader_parameter(param, value))


func _on_plain_color(c: Color) -> void:
	_edit(func(z: RoadZone):
		if z.material is StandardMaterial3D:
			(z.material as StandardMaterial3D).albedo_color = c)


func _on_plain_rough(v: float) -> void:
	_edit(func(z: RoadZone):
		if z.material is StandardMaterial3D:
			(z.material as StandardMaterial3D).roughness = v)


func _on_texture_picked(path: String) -> void:
	var tex := load(path) as Texture2D
	if tex == null:
		studio.say("Не удалось загрузить текстуру %s" % path, true)
		return
	_edit(func(z: RoadZone):
		if z.material is StandardMaterial3D:
			(z.material as StandardMaterial3D).albedo_texture = tex)
	_fill_editor()


func _on_texture_cleared() -> void:
	_edit(func(z: RoadZone):
		if z.material is StandardMaterial3D:
			(z.material as StandardMaterial3D).albedo_texture = null)
	_fill_editor()
