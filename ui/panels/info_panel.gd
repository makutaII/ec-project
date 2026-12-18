class_name InfoPanel extends FloatingPanel

###########################
## InfoPanel. Панель сведений о выбранном объекте
###########################
## Только реестр вкладок. Вся логика во вкладках ui/panels/info/ (базовый класс InfoTab, U5):
## панель привязывает цель, показывает вкладки по can_show (а не по номеру) и 10 раз в секунду
## обновляет только активную вкладку.
## Цель приходит сигналом ToolController.selection_changed.

@onready var tab_container: TabContainer = %TabContainer

## Частота обновления живых значений активной вкладки, раз в секунду
const REFRESH_HZ := 10.0

var current_target: Entity
## H2d: поставщик настроек активного инструмента (ToolSettings) и его вкладка
var tool_provider: Object = null
var _tool_tab: InfoToolTab

## ⚡Сигнал для спидометра
signal s_select_entity( sel_entity:Variant, spdmetr_on: bool, vert :bool)

var _tabs: Array[InfoTab] = []
## Вкладка, которую игрок выбрал сам (клик или колесо над заголовками вкладок). Автоматические
## переходы её не меняют: «Сведения» из-за того, что у объекта нет нужной вкладки, выбором не считается
var _wanted: InfoTab
## Вкладка, выбранная игроком, по категориям объектов: {category: InfoTab}
var _tab_by_category: Dictionary = {}
## Идёт смена вкладки самой панелью: tab_changed в это время не от игрока
var _auto_switch := false
var _power: InfoPowerTab
var _main: InfoMainTab
## Кнопка «Позиция» в заголовке: подвал панели показывает положение и поворот объекта (у всех объектов)
var show_pose := false
var _tool_controller: ToolController
## Кнопки заголовка (текста нет, символы): камера вагона и позиция; слева от кнопки сворачивания
var _hdr_row: HBoxContainer
var _lib_btn: Button
var _cam_btn: Button
var _pose_btn: Button
## Подвал панели: виден на всех вкладках. Ряд кнопок трака, сообщение об отказе, позиция и поворот
var _footer: VBoxContainer
var _act_row: HBoxContainer
var _act_tunnel: Button
var _act_embank: Button
var _act_bed: Button
var _act_zones: Button
var _act_throw: Button
var _foot_msg: Label
var _foot_msg_id := 0
var _pose_box: VBoxContainer
var _pos_label: Label
var _rot_label: Label
## Метка «на траке» по центру заголовка у объектов с шасси: зелёная на траке, жёлтая нет
var _lamp: Panel
var _lamp_style: StyleBoxFlat
var _acc := 0.0


func _ready() -> void:
	add_to_group(&"info_panel")   # по группе её находит спидометр
	# U13: плавающая панель (внизу справа по умолчанию, тянется за заголовок, сворачивается, запоминает место)
	# U5a: размер по умолчанию 360×440, минимум 320×220, меняется ручкой в углу
	min_panel_size = Vector2(320, 220)
	default_panel_size = Vector2(360, 440)
	var vbox := $VBoxContainer
	_build_header_widgets()
	var body := _build_body()
	var grip_row := HBoxContainer.new()
	vbox.add_child(grip_row)
	setup_floating(&"info_panel", $VBoxContainer/HeaderHBoxContainer/PanelContainer, body,
		_hdr_row, grip_row)
	hide() # Прячем панель на старте
	# ⚡Сигнал из ToolController: какой объект показывать
	var _tc := get_node_or_null("../../../ToolController")   # HUD → UI → GameRoot (после U8)
	_tool_controller = _tc as ToolController
	if _tc:
		_tc.selection_changed.connect(set_target)
		_tc.tool_settings_changed.connect(set_tool_settings)   # H2d: настройки активного инструмента

	_power = InfoPowerTab.new()
	_main = InfoMainTab.new()
	# Вкладки из сцены, в порядке сцены; затем вкладки, создаваемые кодом
	_add_tab(_main, tab_container.get_node("MainTab"))
	_add_tab(_power, tab_container.get_node("PowerTab"))
	_add_tab(InfoVisualTab.new(), tab_container.get_node("VisualTab"))   # U13: секции компонентов (D13); U5a.3: в ней же блоки механизмов, света и листа
	_add_tab(InfoSettingsTab.new())   # U5a.4: блоки стрелки, стола (T4), пульта и проводов (D4), коммутатора (D5)
	_add_tab(InfoHintsTab.new())   # U5a.5: описание, характеристики и клавиши выбранного объекта
	_tool_tab = InfoToolTab.new()
	_add_tab(_tool_tab)   # H2d: настройки активного инструмента (ToolSettings), видна без выбранной сущности
	_update_tab_visibility()
	tab_container.tab_changed.connect(_on_tab_chosen)
	tab_container.tab_clicked.connect(_on_tab_chosen)   # клик по уже открытой вкладке tab_changed не даёт

	# Трак питания обновляется по сигналам менеджера, поезд живыми значениями вкладки
	PGM.power_tab_updated.connect(_power.update_tab)
	PGM.power_updated.connect(_power.on_power_track_updated)
	PGM.output_event.connect(func(_l: int, _k: String, _r: String) -> void: _power.update_tab())


## Кнопка заголовка без текста: символ, подсказка, прозрачная (flat). toggle: включённая кнопка рисуется с фоном
func _icon_button(symbol: String, tip: String, toggle := false) -> Button:
	var b := Button.new()
	b.text = symbol
	b.tooltip_text = tip
	b.theme_type_variation = &"ButtonSmall"
	b.custom_minimum_size = Vector2(28, 22)
	b.focus_mode = Control.FOCUS_NONE
	b.flat = true
	if toggle:
		b.toggle_mode = true
		b.toggled.connect(func(on: bool) -> void: b.flat = not on)
	return b


## Состояние переключателя без сигнала; фон только у включённого
func _set_toggle(b: Button, on: bool) -> void:
	b.set_pressed_no_signal(on)
	b.flat = not on


## Заголовок. Всё лежит внутри его рамки (PanelContainerHeader), поэтому под прозрачными кнопками виден фон заголовка:
## слева название и «↗» Library, по центру метка «на траке», справа кнопки камеры, позиции и сворачивания
func _build_header_widgets() -> void:
	var frame := $VBoxContainer/HeaderHBoxContainer/PanelContainer as PanelContainer
	_hdr_row = HBoxContainer.new()
	_hdr_row.add_theme_constant_override("separation", 2)
	frame.add_child(_hdr_row)
	(%HeaderLabel as Control).reparent(_hdr_row, false)   # узлы сцены: владелец сохраняется

	_lib_btn = _icon_button("↗", "Открыть в Library: эта модель с её текущим исполнением (докрасить, поставить надписи, применить обратно к объекту или ко всем однотипным)")
	_lib_btn.visible = false
	_lib_btn.pressed.connect(func() -> void: InfoLibraryTab.open(current_target))
	_hdr_row.add_child(_lib_btn)
	var gap := Control.new()
	gap.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_hdr_row.add_child(gap)
	(%HeaderRLabel as Control).reparent(_hdr_row, false)

	_lamp_style = StyleBoxFlat.new()
	_lamp_style.set_corner_radius_all(6)
	_lamp = Panel.new()
	_lamp.custom_minimum_size = Vector2(12, 12)
	_lamp.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	_lamp.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_lamp.mouse_filter = Control.MOUSE_FILTER_PASS   # подсказка есть, заголовок по-прежнему тянется
	_lamp.add_theme_stylebox_override("panel", _lamp_style)
	_lamp.visible = false
	frame.add_child(_lamp)   # поверх строки заголовка, по центру

	_cam_btn = _icon_button("◉", "Камера вагона: вид из вагона (у объектов без камеры недоступна)", true)
	_cam_btn.disabled = true
	_cam_btn.toggled.connect(_on_camera_toggled)
	_hdr_row.add_child(_cam_btn)

	_pose_btn = _icon_button("⊕", "Показать позицию и поворот объекта в подвале", true)
	show_pose = bool(Settings.get_value(SECTION, "info_panel_show_pose", false))
	_set_toggle(_pose_btn, show_pose)
	_pose_btn.toggled.connect(_on_pose_toggled)
	_hdr_row.add_child(_pose_btn)


## Тело панели: вкладки и общий подвал в одном контейнере, он и сворачивается
func _build_body() -> VBoxContainer:
	var vbox := $VBoxContainer
	var body := VBoxContainer.new()
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	vbox.add_child(body)
	vbox.move_child(body, tab_container.get_index())
	tab_container.reparent(body, false)   # владелец (%TabContainer) сохраняется
	_build_footer(body)
	return body


## Общий подвал (на всех вкладках): ряд кнопок трака (активны, если действие возможно), сообщение об отказе,
## позиция и поворот (по кнопке «Позиция» в заголовке)
func _build_footer(body: Control) -> void:
	_footer = VBoxContainer.new()
	_footer.visible = false
	body.add_child(_footer)
	_footer.add_child(HSeparator.new())
	var margin := MarginContainer.new()
	margin.add_theme_constant_override("margin_left", 10)
	margin.add_theme_constant_override("margin_right", 10)
	_footer.add_child(margin)
	var box := VBoxContainer.new()
	margin.add_child(box)

	_act_row = HBoxContainer.new()
	_act_row.visible = false
	box.add_child(_act_row)
	_act_tunnel = _icon_button("∩", "Тоннельный трак (U): может уходить под листы пенопласта, ложе отключено", true)
	_act_tunnel.pressed.connect(_on_tunnel_pressed)
	_act_embank = _icon_button("▲", "Насыпь (B): построить насыпь под траком и цепочкой за ним (только в Build)")
	_act_embank.pressed.connect(_on_embankment_pressed)
	_act_bed = _icon_button("∪", "Ложе (N): зафиксировать ложе трака в поле, Ctrl+Z отменит")
	_act_bed.pressed.connect(_on_bed_pressed)
	_act_zones = _icon_button("▦", "Зоны проблем flex (Z): цветная полоса над рельсами, у flex-трака", true)
	_act_zones.pressed.connect(_on_zones_pressed)
	_act_throw = _icon_button("⇄", "Переложить стрелку в обход рычага")
	_act_throw.pressed.connect(_on_throw_pressed)
	for b in [_act_tunnel, _act_embank, _act_bed, _act_zones, _act_throw]:
		_act_row.add_child(b)

	_foot_msg = Label.new()
	_foot_msg.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_foot_msg.theme_type_variation = &"LampBad"
	_foot_msg.visible = false
	box.add_child(_foot_msg)

	_pose_box = VBoxContainer.new()
	_pose_box.visible = false
	box.add_child(_pose_box)
	_pos_label = Label.new()
	_pose_box.add_child(_pos_label)
	_rot_label = Label.new()
	_pose_box.add_child(_rot_label)


func _on_pose_toggled(on: bool) -> void:
	show_pose = on
	Settings.set_value(SECTION, "info_panel_show_pose", on)
	_update_footer()


func _on_camera_toggled(on: bool) -> void:
	if is_instance_valid(current_target):
		current_target.send_event("on_wagon_camera_selected", {"selected": on})


func _on_tunnel_pressed() -> void:
	if is_instance_valid(current_target):
		current_target.send_event("on_tunnel_toggle", {})
		_update_footer()


func _on_embankment_pressed() -> void:
	if is_instance_valid(current_target) and _tool_controller != null:
		Embankment.build(current_target, _tool_controller)


func _on_bed_pressed() -> void:
	if is_instance_valid(current_target):
		Embankment.bake_bed(current_target)


func _on_zones_pressed() -> void:
	Global.flex_zones = _act_zones.button_pressed
	_update_footer()


func _on_throw_pressed() -> void:
	if not is_instance_valid(current_target):
		return
	_say(InfoSwitchTab.throw_switch(current_target))


## Сообщение об отказе в подвале на 4 секунды (пустой текст убирает)
func _say(text: String) -> void:
	_foot_msg_id += 1
	_foot_msg.text = text
	_foot_msg.visible = text != ""
	_update_footer()
	if text == "":
		return
	var id := _foot_msg_id
	get_tree().create_timer(4.0).timeout.connect(func() -> void:
		if id == _foot_msg_id:
			_foot_msg.visible = false
			_update_footer())


## Камера вагона: кнопка доступна, если у цели есть C_CameraTarget; нажата, пока камера включена (в том числе из Observe)
func _update_header_buttons() -> void:
	var ct: C_CameraTarget = null
	if is_instance_valid(current_target):
		ct = current_target.get_comp(C_CameraTarget) as C_CameraTarget
	_cam_btn.disabled = ct == null
	_lib_btn.visible = InfoLibraryTab.can_open(current_target) if is_instance_valid(current_target) else false
	_set_toggle(_cam_btn, ct != null and ct.camera_instance != null)


## Подвал: кнопки трака (ряд виден у объектов с C_Path), отказ, позиция и поворот
func _update_footer() -> void:
	var t: Entity = current_target if is_instance_valid(current_target) else null
	var path: C_Path = null
	if t != null:
		path = t.get_comp(C_Path) as C_Path
	_act_row.visible = path != null
	_pose_box.visible = show_pose and t != null
	_footer.visible = _act_row.visible or _pose_box.visible or _foot_msg.visible
	if path != null:
		var ghost := t.has_comp(C_Ghost)
		_set_toggle(_act_tunnel, t.has_comp(C_Tunnel))
		_act_embank.disabled = Global.current_mode != &"build" or ghost
		_act_bed.disabled = ghost or not path.has_bed()
		_act_zones.disabled = not t.has_comp(C_FlexShape)
		_set_toggle(_act_zones, Global.flex_zones)
		_act_throw.disabled = ghost or not t.has_comp(C_Switch)
	if _pose_box.visible:
		var pos := t.global_position
		var rot := t.rotation_degrees
		_pos_label.text = "Позиция: (%.2f, %.2f, %.2f)" % [pos.x, pos.y, pos.z]
		_rot_label.text = "Поворот: (%.2f, %.2f, %.2f)" % [rot.x, rot.y, rot.z]


## Метка «на траке»: видна у объектов с шасси (вагоны), цвета из темы (LampOn, LampWarn)
func _update_header_lamp() -> void:
	var chassis: C_Chassis = null
	if is_instance_valid(current_target):
		chassis = current_target.get_comp(C_Chassis) as C_Chassis
	_lamp.visible = chassis != null
	if chassis == null:
		return
	var on := chassis.is_on_rails
	_lamp_style.bg_color = _lamp.get_theme_color("font_color", &"LampOn" if on else &"LampWarn")
	_lamp.tooltip_text = "На траке" if on else "Не на траке"


func _add_tab(tab: InfoTab, scene_control: Control = null) -> void:
	tab.setup(self, scene_control)
	_tabs.append(tab)


func _process(delta: float) -> void:
	if not visible or current_target == null:
		return
	_acc += delta
	if _acc < 1.0 / REFRESH_HZ:
		return
	_acc = 0.0
	_update_header_lamp()
	_update_header_buttons()
	_update_footer()
	var active := tab_container.get_current_tab_control()
	for tab in _tabs:
		if tab.control == active:
			tab.refresh()
			break


## Вызывается ToolController (selection_changed), когда выбор сменился
func set_target(entity: Entity) -> void:
	# Камера вагона включена: этот клик ее только выключает
	if _wagon_camera_active():
		_release_wagon_camera()
		return

	# 1. Отписываемся от старого объекта
	if is_instance_valid(current_target):
		current_target.component_added.disconnect(_on_components_changed)
		current_target.component_removed.disconnect(_on_components_changed)
	for tab in _tabs:
		tab.unbind()

	current_target = entity
	_foot_msg_id += 1
	_foot_msg.visible = false
	_update_header_lamp()
	_update_header_buttons()
	_update_footer()

	# 2. Если кликнули в пустоту - прячем панель (H2d: кроме случая, когда активный инструмент показывает свои настройки)
	if not current_target:
		s_select_entity.emit(null, false, false)
		if ToolSettings.is_provider(tool_provider):
			show()
			_update_tab_visibility()
			_tool_tab.push_header()
		else:
			hide()
		return

	# 3. Подписываемся на новый объект (компоненты добавляются и убираются)
	current_target.component_added.connect(_on_components_changed)
	current_target.component_removed.connect(_on_components_changed)

	# Спидометр: галочки в панели нет (убрана в U14c), он выключен до переписывания в U23
	s_select_entity.emit(current_target, false, false)

	show()

	# 4. Привязываем вкладки и выставляем видимость по can_show
	for tab in _tabs:
		tab.bind(current_target)
	_update_tab_visibility()


## Заголовок панели без выбранного объекта: название инструмента (по нему панель и тянут). У объекта заголовок ставит «Сведения»
func set_header_title(text: String) -> void:
	(%HeaderLabel as Label).text = "  " + text
	(%HeaderRLabel as Label).text = ""


## Камера вагона включена (U13: состояние в C_CameraTarget, переключатель на вкладке Visual)
func _wagon_camera_active() -> bool:
	if not is_instance_valid(current_target):
		return false
	var ct := current_target.get_comp(C_CameraTarget) as C_CameraTarget
	return ct != null and ct.camera_instance != null


func _release_wagon_camera() -> void:
	current_target.send_event("on_wagon_camera_selected", {"selected": false})


## Для вкладок: пересчитать, какие вкладки показывать (набор компонентов цели мог измениться)
func refresh_tab_visibility() -> void:
	_update_tab_visibility()


## Показывает вкладки, которые подходят цели, и выбирает активную (см. _pick_tab).
## Порядок важен: сначала открываем нужные вкладки и выбираем активную, потом прячем лишние. Если спрятать
## активную вкладку первой, TabContainer сам перепрыгнет на ближайшую видимую, а ею оказывалась «Подсказки»
func _update_tab_visibility() -> void:
	var ok: Dictionary = {}   # InfoTab -> bool; can_show у некоторых вкладок не дешёвый, зовём один раз
	for tab in _tabs:
		ok[tab] = tab.can_show(current_target)
	var want := _pick_tab(ok)
	_auto_switch = true
	for tab in _tabs:
		if ok[tab]:
			tab_container.set_tab_hidden(tab_container.get_tab_idx_from_control(tab.control), false)
	if want != null:
		tab_container.current_tab = tab_container.get_tab_idx_from_control(want.control)
	for tab in _tabs:
		if not ok[tab]:
			tab_container.set_tab_hidden(tab_container.get_tab_idx_from_control(tab.control), true)
	_auto_switch = false


## Какую вкладку открыть цели. ok: какие вкладки цели подходят.
## 1) Вкладка, которую игрок выбрал сам, если она есть у цели (общая вкладка остаётся при смене объекта).
## 2) Иначе вкладка, которую игрок выбирал у объектов этой категории.
## 3) Иначе первая подходящая («Сведения»). «Подсказки» сами не открываются никогда
func _pick_tab(ok: Dictionary) -> InfoTab:
	if current_target == null:   # без сущности (настройки инструмента): остаётся открытая вкладка, если подходит
		var cur := _tab_of_control(tab_container.get_current_tab_control())
		if cur != null and ok.get(cur, false):
			return cur
		return _first_tab(ok)
	if _wanted != null and ok.get(_wanted, false):
		return _wanted
	var remembered := _tab_by_category.get(_category_of(current_target)) as InfoTab
	if remembered != null and ok.get(remembered, false):
		return remembered
	return _first_tab(ok)


## Первая подходящая вкладка в порядке панели (null, если подходящих нет)
func _first_tab(ok: Dictionary) -> InfoTab:
	for tab in _tabs:
		if ok.get(tab, false):
			return tab
	return null


func _tab_of_control(c: Control) -> InfoTab:
	for tab in _tabs:
		if tab.control == c:
			return tab
	return null


## Категория объекта (&"track", &"train", ...) по паспорту; у объекта без паспорта пустая
func _category_of(entity: Entity) -> StringName:
	var identity := entity.get_comp(C_Identity) as C_Identity
	return identity.get_category() if identity != null else &""


## Вкладку выбрал игрок (клик, колесо над заголовками): запоминаем её и для категории объекта.
## Переходы самой панели (_auto_switch) и выбор без объекта не считаются
func _on_tab_chosen(idx: int) -> void:
	if _auto_switch or not is_instance_valid(current_target):
		return
	var tab := _tab_of_control(tab_container.get_tab_control(idx))
	if tab == null:
		return
	_wanted = tab
	_tab_by_category[_category_of(current_target)] = tab


## H2d: ToolController.tool_settings_changed. Инструмент показывает или убирает свои настройки (контракт ToolSettings)
func set_tool_settings(provider: Object) -> void:
	tool_provider = provider if ToolSettings.is_provider(provider) else null
	if _tool_tab != null:
		_tool_tab.set_provider(tool_provider)
	if is_instance_valid(current_target):
		return   # выбранная сущность важнее: вкладка инструмента скрыта, пока выбор есть
	if tool_provider != null:
		show()
		_update_tab_visibility()
	else:
		hide()


## Вызывается ТОЛЬКО когда у цели добавился или удалился компонент
func _on_components_changed(_type: Script) -> void:
	for tab in _tabs:
		tab.components_changed()
