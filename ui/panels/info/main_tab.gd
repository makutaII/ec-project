class_name InfoMainTab extends InfoTab

###########################
## Вкладка «Сведения»: иконка и описание объекта (до двух строк), для трака длина, радиус, угол, уровень,
## подъём, уклон, стиль, для вагона масса, тяга, макс. скорость и сцепки с кнопкой «В шаблон»
###########################
## Вид вкладки в сцене layouts/main_tab.tscn (ATTN_17 §17.10, IP4): там положение, размеры, подписи и вариации темы.
## Код находит узлы по уникальным именам и ставит значения и видимость групп. Положение и поворот (кнопка «Позиция» в
## заголовке), метка «на траке», камера вагона, «Открыть в Library» и кнопки трака живут в самой панели (InfoPanel:
## заголовок и подвал, видны на всех вкладках), категория и тег здесь не показываются.
## Спидометр и тюнинг физики вагона убраны (DebugPanel, U14), скорость и центробежная сила из панели ушли совсем.

const LAYOUT := preload("res://ui/panels/info/layouts/main_tab.tscn")

## Длина и радиус трака в одну строку
var _track_line: Control
var _len_label: Label
var _radius_label: Label
var _icon: TextureRect
## Таблица трака (угол, уровень, подъём, уклон, стиль) и таблица вагона (масса, тяга, макс. скорость)
var _track_facts: Control
var _train_facts: Control
var _deg_label: Label
var _lvl_label: Label
var _rise_label: Label
var _slope_label: Label
var _style_label: Label
var _mass_label: Label
var _power_label: Label
var _speed_label: Label
var _desc: Label
## Размер, слои и уровни листа террейна (бывшая вкладка «Материал», U5a.3)
var _terrain_label: Label

var _coupler: C_Coupler
## Таблица сцепок с кнопкой «В шаблон», без сцепленных вагонов кнопка неактивна
var _coupler_grid: Control
## Значения сцепок (индекс = торец) и их вариация темы из сцены
var _coupler_values: Array[Label] = []
var _coupler_variation: Array[StringName] = []
var _record_button: Button


func _setup() -> void:
	var layout := LAYOUT.instantiate() as Control
	control.add_child(layout)
	_track_line = layout.get_node("%TrackLine") as Control
	_len_label = layout.get_node("%LenLabel") as Label
	_radius_label = layout.get_node("%RadiusLabel") as Label
	_icon = layout.get_node("%Icon") as TextureRect
	_track_facts = layout.get_node("%TrackFacts") as Control
	_train_facts = layout.get_node("%TrainFacts") as Control
	_deg_label = layout.get_node("%DegLabel") as Label
	_lvl_label = layout.get_node("%LvlLabel") as Label
	_rise_label = layout.get_node("%RiseLabel") as Label
	_slope_label = layout.get_node("%SlopeLabel") as Label
	_style_label = layout.get_node("%StyleLabel") as Label
	_mass_label = layout.get_node("%MassLabel") as Label
	_power_label = layout.get_node("%PowerLabel") as Label
	_speed_label = layout.get_node("%SpeedLabel") as Label
	_desc = layout.get_node("%DescLabel") as Label
	_terrain_label = layout.get_node("%TerrainLabel") as Label
	_coupler_grid = layout.get_node("%Couplers") as Control
	for unique in ["%Coupler1Label", "%Coupler2Label"]:
		var value := layout.get_node(unique) as Label
		_coupler_values.append(value)
		_coupler_variation.append(value.theme_type_variation)
	_record_button = layout.get_node("%RecordButton") as Button
	_record_button.disabled = true
	_record_button.pressed.connect(_on_record_pressed)
	# в сцене всё показано для правки вида
	_track_line.hide()
	_coupler_grid.hide()
	_terrain_label.hide()


## Только у выбранного объекта. Без него (панель показывает настройки инструмента) вкладки нет, иначе она открывалась пустой, со старым заголовком
func can_show(entity: Entity) -> bool:
	return entity != null


func components_changed() -> void:
	if target == null:
		return
	_coupler = target.get_comp(C_Coupler) as C_Coupler


func _on_unbind() -> void:
	_coupler = null
	# Заголовок прежнего объекта не остаётся: следующий объект ставит свой, а у настроек инструмента его нет
	var head := _n("HeaderLabel") as Label
	if head != null:
		head.text = ""
	var head_r := _n("HeaderRLabel") as Label
	if head_r != null:
		head_r.text = ""


## Живые строки: сцепки; для трака еще уровень (низ балласта в слоях над столом), подъем
## и уклон выбранного трака, призрака или трака в драге
func refresh() -> void:
	if target == null or not is_instance_valid(target) or not target.is_inside_tree():
		return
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
	for end in _coupler_values.size():
		_coupler_values[end].text = _coupler.end_status(end)
		_set_lamp(end, _coupler.is_permanent(end))


## Подсветка «включено» цветом темы (вариация LampOn), иначе вариация из сцены
func _set_lamp(end: int, on: bool) -> void:
	var label := _coupler_values[end]
	var variation: StringName = &"LampOn" if on else _coupler_variation[end]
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
