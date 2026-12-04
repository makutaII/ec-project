class_name InfoMainTab extends InfoTab

###########################
## Вкладка «Сведения»: иконка и описание объекта (до двух строк), для трака длина, радиус, угол, уровень,
## подъём, уклон, стиль, для вагона масса, тяга, макс. скорость и сцепки с кнопкой «В шаблон»
###########################
## Страница строится кодом (в info_panel.tscn у MainTab только корень). Под описанием кнопка «Открыть в Library».
## Положение и поворот (кнопка «Позиция» в заголовке), метка «на траке», камера вагона и кнопки трака живут в самой
## панели (InfoPanel: заголовок и подвал, видны на всех вкладках), категория и тег здесь не показываются.
## Спидометр и тюнинг физики вагона убраны (DebugPanel, U14), скорость и центробежная сила из панели ушли совсем.

## Длина и радиус трака в одну строку
var _track_line: Control
var _len_label: Label
var _radius_label: Label
var _icon: TextureRect
## Таблица трака (угол, уровень, подъём, уклон, стиль) и таблица вагона (масса, тяга, макс. скорость)
var _track_facts: GridContainer
var _train_facts: GridContainer
var _deg_label: Label
var _lvl_label: Label
var _rise_label: Label
var _slope_label: Label
var _style_label: Label
var _mass_label: Label
var _power_label: Label
var _speed_label: Label
var _desc: Label
var _library_btn: Button
## Размер, слои и уровни листа террейна (бывшая вкладка «Материал», U5a.3)
var _terrain_label: Label

var _coupler: C_Coupler
## Таблица «Сцепка 1 / Сцепка 2» с кнопкой «В шаблон» в ряду второй сцепки
var _coupler_grid: GridContainer
## Строки сцепок: пары [подпись, значение] (индекс = торец)
var _coupler_rows: Array = []
var _record_button: Button


func _setup() -> void:
	var margin := MarginContainer.new()
	margin.add_theme_constant_override("margin_left", 10)
	margin.add_theme_constant_override("margin_right", 10)
	margin.add_theme_constant_override("margin_top", 4)
	control.add_child(margin)
	var box := VBoxContainer.new()
	margin.add_child(box)
	_build_track_line(box)
	_build_icon_row(box)
	_build_couplers(box)
	box.add_child(HSeparator.new())
	_build_description(box)
	_terrain_label = Label.new()
	_terrain_label.visible = false
	box.add_child(_terrain_label)


func _caption(text: String) -> Label:
	var l := Label.new()
	l.text = text
	return l


## Добавляет в таблицу пару подпись и значение, возвращает значение
func _add_row(grid: GridContainer, title: String) -> Label:
	grid.add_child(_caption(title))
	var v := Label.new()
	grid.add_child(v)
	return v


## «Длина: ... Радиус: ...» в одну строку, только у трака
func _build_track_line(box: Control) -> void:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 6)
	row.visible = false
	box.add_child(row)
	row.add_child(_caption("Длина:"))
	_len_label = Label.new()
	row.add_child(_len_label)
	var gap := Control.new()
	gap.custom_minimum_size = Vector2(18, 0)
	row.add_child(gap)
	row.add_child(_caption("Радиус:"))
	_radius_label = Label.new()
	row.add_child(_radius_label)
	_track_line = row


## Иконка слева, справа таблица трака или вагона (видна одна из двух)
func _build_icon_row(box: Control) -> void:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 12)
	box.add_child(row)
	_icon = TextureRect.new()
	_icon.custom_minimum_size = Vector2(50, 50)
	_icon.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	row.add_child(_icon)

	_track_facts = GridContainer.new()
	_track_facts.columns = 2
	_track_facts.add_theme_constant_override("h_separation", 8)
	row.add_child(_track_facts)
	_deg_label = _add_row(_track_facts, "Угол:")
	_lvl_label = _add_row(_track_facts, "Уровень:")
	_rise_label = _add_row(_track_facts, "Подъём:")
	_slope_label = _add_row(_track_facts, "Уклон:")
	_style_label = _add_row(_track_facts, "Стиль:")

	_train_facts = GridContainer.new()
	_train_facts.columns = 2
	_train_facts.add_theme_constant_override("h_separation", 8)
	row.add_child(_train_facts)
	_mass_label = _add_row(_train_facts, "Масса:")
	_power_label = _add_row(_train_facts, "Тяга:")
	_speed_label = _add_row(_train_facts, "Макс. скорость:")


## Сцепка 1 и сцепка 2 (торцы 0 и 1). Кнопка «В шаблон» стоит в ряду сцепки 2 у правого края,
## без сцепленных вагонов она неактивна
func _build_couplers(box: Control) -> void:
	_coupler_grid = GridContainer.new()
	_coupler_grid.columns = 3
	_coupler_grid.add_theme_constant_override("h_separation", 8)
	_coupler_grid.visible = false
	box.add_child(_coupler_grid)
	for end in 2:
		var caption := _caption("Сцепка %d:" % (end + 1))
		var value := Label.new()
		value.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		value.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		_coupler_grid.add_child(caption)
		_coupler_grid.add_child(value)
		if end == 0:
			_coupler_grid.add_child(Control.new())
		else:
			_record_button = Button.new()
			_record_button.text = "В шаблон"
			_record_button.theme_type_variation = &"ButtonSmall"
			_record_button.size_flags_horizontal = Control.SIZE_SHRINK_END
			_record_button.tooltip_text = "Сохранить все сцепленные вагоны как кнопку «Составы» в каталоге"
			_record_button.disabled = true
			_record_button.pressed.connect(_on_record_pressed)
			_coupler_grid.add_child(_record_button)
		_coupler_rows.append([caption, value])


## Описание не длиннее двух строк (лишнее обрезается многоточием, полный текст в подсказке)
func _build_description(box: Control) -> void:
	_desc = Label.new()
	_desc.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_desc.max_lines_visible = 2
	_desc.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_desc.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_desc.mouse_filter = Control.MOUSE_FILTER_PASS   # без этого нет подсказки
	box.add_child(_desc)
	_library_btn = Button.new()
	_library_btn.text = "Открыть в Library"
	_library_btn.theme_type_variation = &"ButtonSmall"
	_library_btn.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	_library_btn.tooltip_text = "Открыть эту модель в Library с её текущим исполнением: докрасить, поставить надписи, потом применить обратно к этому объекту или ко всем однотипным"
	_library_btn.visible = false
	_library_btn.pressed.connect(func() -> void: InfoLibraryTab.open(target))
	box.add_child(_library_btn)


func components_changed() -> void:
	if target == null:
		return
	_coupler = target.get_comp(C_Coupler) as C_Coupler


func _on_unbind() -> void:
	_coupler = null


## Живые строки: сцепки; для трака еще уровень (низ балласта в слоях над столом), подъем
## и уклон выбранного трака, призрака или трака в драге
func refresh() -> void:
	if target == null or not is_instance_valid(target) or not target.is_inside_tree():
		return
	_library_btn.visible = InfoLibraryTab.can_open(target)
	_refresh_couplers()
	_refresh_track()
	_refresh_terrain()


## Статус сцепок: у объектов без C_Coupler таблица скрыта, вечная сцепка выделена цветом.
## Кнопка «В шаблон» активна, когда сцеплено два вагона и больше
func _refresh_couplers() -> void:
	_coupler_grid.visible = _coupler != null
	if _coupler == null:
		return
	_record_button.disabled = _coupler.get_consist().size() < 2
	for end in _coupler_rows.size():
		var value := _coupler_rows[end][1] as Label
		value.text = _coupler.end_status(end)
		_set_lamp(value, _coupler.is_permanent(end))


## Подсветка «включено» цветом темы (вариация LampOn), иначе обычный цвет
func _set_lamp(label: Label, on: bool) -> void:
	var variation: StringName = &"LampOn" if on else &""
	if label.theme_type_variation != variation:
		label.theme_type_variation = variation


func _on_record_pressed() -> void:
	if target == null:
		return
	var res := ConsistStore.record(target)
	if res["ok"]:
		footer_message(&"record", "Записано: %s" % res["name"], &"ok")
	else:
		footer_message(&"record", "Не записано: %s" % res["error"], &"bad")


func _refresh_terrain() -> void:
	var text := InfoTerrainTab.info_text(target)
	_terrain_label.visible = text != ""
	_terrain_label.text = text


## Уровень, подъем и уклон трака. Жесткий трак: подъем rise из TrackConfig, длина вдоль уклона.
## Flex: подъем и уклон из C_FlexShape (максимальный)
func _refresh_track() -> void:
	var path := target.get_comp(C_Path) as C_Path
	if path == null or not is_instance_valid(path):
		return
	var T: float = Global.settings.layer_height

	# низ балласта: самая низкая точка кривой (у пандуса нижний конец), origin пандуса стоит в середине
	var y_low := target.global_position.y
	var samples := path.ballast_samples(4.0)
	if not samples.is_empty():
		y_low = INF
		for d in samples:
			y_low = minf(y_low, float(d["y"]))
	_lvl_label.text = "%.1f сл. (%.1f ю)" % [y_low / T, y_low]

	var flex := target.get_comp(C_FlexShape) as C_FlexShape
	var rise := path.rise
	var slope_pct := 0.0
	var slope_deg := 0.0
	if flex:
		rise = flex.dy
		slope_pct = flex.grade * 100.0
		slope_deg = rad_to_deg(atan(flex.grade))
		_len_label.text = "%.1f u/sm" % flex.length
		_radius_label.text = "inf" if is_inf(flex.radius) else "%d u/sm" % roundi(flex.radius)
		_deg_label.text = "-"
	else:
		var L := path.get_length()   # у жесткого трака длина вдоль уклона
		if absf(rise) > 0.0001 and L > absf(rise):
			slope_deg = rad_to_deg(asin(absf(rise) / L))
			slope_pct = absf(rise) / sqrt(L * L - rise * rise) * 100.0
	_rise_label.text = "%+.1f ю" % rise if absf(rise) > 0.0001 else "0"
	_slope_label.text = "%.2f%% (%.1f°)" % [slope_pct, slope_deg] if slope_pct > 0.0 else "0"


## Стиль трака (ATTN_17 §17.13): style_id из набора проекта. Стиль-сцена budget у формы без сцены строится
## запасным стилем, об этом сказано в строке. Стиль, зафиксированный в самом объекте, id в набор не пишет
func _style_text() -> String:
	var vis := target.get_comp(C_StyleVisual) as C_StyleVisual
	if target.style_id != &"":
		var st := TSM.get_style(target.style_id)
		if vis != null and vis.style != null and st != null and st.use_scene:
			return "%s (нет сцены, как %s)" % [target.style_id, vis.style.id]
		return String(target.style_id)
	if vis != null and vis.style != null:
		return "%s (в объекте)" % vis.style.id
	return "-"


func _on_bind() -> void:
	components_changed()
	var identity = target.get_comp(C_Identity)
	_track_line.hide()
	_track_facts.hide()
	_train_facts.hide()
	if identity:
		_n("HeaderLabel").text = '  ' + identity.get_name_e()
		_n("HeaderRLabel").text = ('node : ' + target.name) if Global.debug_mode else ""   # имя узла только в отладке
		_desc.text = identity.get_description()
		_desc.tooltip_text = _desc.text
		_icon.texture = identity.get_icon()

		match identity.get_category():
			&'track', &'coaster_track', &'road':   # XX claude-coaster C3: те же поля формы; road: XX claude-car CS1
				var _path = target.get_comp(C_Path)
				_track_line.show()
				_track_facts.show()
				if _path:
					_radius_label.text = str(_path.radius) + ' u/sm'
					_deg_label.text = str(_path.deg) + '°'
					_len_label.text = str(_path.get_length()) + ' u/sm'
				_style_label.text = _style_text()
			&'train', &'coaster_car':   # XX claude-coaster C3: те же поля вагона
				_train_facts.show()
				# Типизированное чтение. Раньше брались поля 'power' и 'maxspeed', которых в WagonConfig нет (всегда дефолт 0.0 и 700.0)
				var wc := identity.object_config as WagonConfig
				if wc:
					var is_loco := target.has_comp(C_Engine)
					_mass_label.text = str(wc.mass)
					_power_label.text = str(wc.max_tractive_force) if is_loco else "-"
					_speed_label.text = str(wc.max_theoretical_speed) if is_loco else "-"
			_:   # terrain, table, building, dc_controller и прочее: числа трака и вагона не показываем
				pass
	else:
		# Если это какой-то системный объект без паспорта
		_n("HeaderLabel").text = "Системный объект"
		_n("HeaderRLabel").text = ""
		_desc.text = ""
		_desc.tooltip_text = ""
		_icon.texture = null
	refresh()
