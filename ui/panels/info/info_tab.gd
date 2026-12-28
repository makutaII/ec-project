class_name InfoTab extends RefCounted

###########################
## InfoTab. Базовый класс вкладки InfoPanel (U5)
###########################
## Вкладка получает цель (bind), решает, показываться ли ей у этой цели (can_show), и обновляет свои значения
## в refresh(): InfoPanel зовет его 10 раз в секунду и только у активной вкладки.
## Вид вкладок и блоков задан сценами (ATTN_17 §17.10): info_panel.tscn (узлы ищутся по имени, _n) и info/layouts/
## (make_layout_page, make_layout_block). Страницу без своей сцены создаёт make_page.
## У каждой вкладки внизу свой подвал (U5a): оперативные сообщения и действия, см. footer_message и footer_add_action.

var panel: InfoPanel
## Контрол вкладки в TabContainer
var control: Control
## Выбранная сущность, null пока вкладка не привязана
var target: Entity
## Вкладка-хозяин, если эта вкладка встроена блоком в другую (U5a.3): её подвал общий с хозяином
var host: InfoTab
## Для вкладки-хозяина: встроенные блоки и контейнер под них (его создаёт сама вкладка в _setup)
var _blocks: Array[InfoTab] = []
var _blocks_box: VBoxContainer

## Типы сообщений подвала и вариации темы для них (цвета задаёт тема, в коде их нет)
const FOOTER_VARIATIONS := {&"info": &"InfoNote", &"ok": &"LampOn", &"warn": &"LampWarn", &"bad": &"LampBad"}

var _footer: Control
var _footer_actions: HFlowContainer
var _footer_messages: VBoxContainer
## Сообщения подвала: ключ -> Label
var _footer_labels: Dictionary = {}


## Зовет InfoPanel один раз. control_in_scene: готовая вкладка из info_panel.tscn или null для код-вкладки
func setup(p: InfoPanel, control_in_scene: Control = null) -> void:
	panel = p
	control = control_in_scene
	_setup()
	_build_footer()
	_setup_footer()


## Встраивает вкладку блоком в другую вкладку: интерфейс строится в контейнере хозяина (add_block),
## сообщения и действия идут в подвал хозяина. Хозяин сам зовёт bind, unbind, refresh и can_show блока
func embed(p: InfoPanel, host_tab: InfoTab) -> void:
	panel = p
	host = host_tab
	_setup()
	_setup_footer()


## Для хозяина блоков: создаёт контейнер под новый блок в _blocks_box (его зовёт make_page у встроенной вкладки)
func add_block() -> VBoxContainer:
	var block := VBoxContainer.new()
	block.add_theme_constant_override("separation", 6)
	_blocks_box.add_child(block)
	return block


## Хозяин встраивает блоки (в _setup, когда _blocks_box уже создан)
func _embed_blocks(blocks: Array) -> void:
	for block: InfoTab in blocks:
		block.embed(panel, self)
		_blocks.append(block)


## Хозяин: подходит ли сущность хоть одному блоку
func _blocks_can_show(entity: Entity) -> bool:
	for block in _blocks:
		if block.can_show(entity):
			return true
	return false


## Хозяин: привязывает блоки к цели и показывает только подходящие
func _bind_blocks() -> void:
	for block in _blocks:
		block.bind(target)
		block.control.visible = block.can_show(target)


func _unbind_blocks() -> void:
	for block in _blocks:
		block.unbind()
		block.control.visible = false


func _refresh_blocks() -> void:
	for block in _blocks:
		if block.control.visible:
			block.refresh()


## Заголовок блока внутри вкладки-хозяина (вариация темы InfoHeading). tip: пояснение к блоку, показывается подсказкой на заголовке
func block_heading(box: Control, text: String, tip: String = "") -> void:
	var head := InfoSectionView.make_head(text)
	if tip != "":
		head.mouse_filter = Control.MOUSE_FILTER_PASS   # без этого подсказку надпись не показывает
		head.tooltip_text = tip
	box.add_child(head)


## Показывать ли вкладку у этой сущности. Определяется компонентами цели, а не номером вкладки
func can_show(_entity: Entity) -> bool:
	return true


func bind(entity: Entity) -> void:
	target = entity
	_on_bind()


func unbind() -> void:
	target = null
	_on_unbind()
	if host == null:
		footer_clear()   # сообщения относились к прежней цели (у блока их снимает хозяин)


## Периодическое обновление живых значений (10 Гц, только активная вкладка). Команд не шлет
func refresh() -> void:
	pass


## У цели добавили или убрали компонент
func components_changed() -> void:
	pass


# --- для наследников ---

func _setup() -> void:
	pass


## Подвал уже построен: здесь вкладка добавляет свои кнопки действий (footer_add_action)
func _setup_footer() -> void:
	pass


func _on_bind() -> void:
	pass


func _on_unbind() -> void:
	pass


## Узел панели по имени (узлы info_panel.tscn с unique_name_in_owner и без)
func _n(node_name: String) -> Variant:
	return panel.find_child(node_name, true, false)


## Создает код-вкладку: страницу в TabContainer с отступами. Возвращает контейнер для содержимого
func make_page(title: String) -> VBoxContainer:
	if host != null:   # блок внутри другой вкладки: свой контейнер у хозяина, без отступов и подвала
		var block := host.add_block()
		control = block
		return block
	var page := VBoxContainer.new()
	page.name = title
	panel.tab_container.add_child(page)
	var margin := MarginContainer.new()
	for side in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 10)
	page.add_child(margin)
	var box := VBoxContainer.new()
	margin.add_child(box)
	control = page
	return box


## Блок из сцены раскладки (ATTN_17 §17.10, IP5): корень сцены и есть контейнер блока. Только у встроенного блока
func make_layout_block(scene: PackedScene) -> Control:
	var layout := scene.instantiate() as Control
	host._blocks_box.add_child(layout)
	control = layout
	return layout


## Вкладка из сцены раскладки (ATTN_17 §17.10): страница в TabContainer, внутри неё сцена
func make_layout_page(title: String, scene: PackedScene) -> Control:
	var page := VBoxContainer.new()
	page.name = title
	panel.tab_container.add_child(page)
	var layout := scene.instantiate() as Control
	page.add_child(layout)
	control = page
	return layout


# --- подвал вкладки ---

## Содержимое страницы кладёт в прокрутку: высота вкладки не растягивает панель, лишнее прокручивается,
## подвал остаётся внизу страницы вне прокрутки
func _wrap_page_in_scroll() -> void:
	var scroll := ScrollContainer.new()
	scroll.name = "TabScroll"
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var body := VBoxContainer.new()
	body.name = "TabBody"
	body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.add_child(body)
	control.add_child(scroll)
	for child in control.get_children():
		if child == scroll or child.is_queued_for_deletion():
			continue
		child.reparent(body, false)   # владелец узлов сцены сохраняется


## Строит подвал внизу страницы: прокрутка занимает всё место над ним, пустой подвал скрыт
func _build_footer() -> void:
	if control == null:
		return
	_wrap_page_in_scroll()
	_footer = VBoxContainer.new()
	_footer.name = "TabFooter"
	_footer.visible = false
	control.add_child(_footer)
	_footer.add_child(HSeparator.new())
	var margin := MarginContainer.new()
	for side in ["left", "right"]:
		margin.add_theme_constant_override("margin_" + side, 8)
	for side in ["top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 4)
	_footer.add_child(margin)
	var box := VBoxContainer.new()
	margin.add_child(box)
	_footer_actions = HFlowContainer.new()
	box.add_child(_footer_actions)
	_footer_messages = VBoxContainer.new()
	box.add_child(_footer_messages)


## Сообщение в подвале по ключу: тот же ключ обновляет строку, пустой текст убирает её.
## kind: info, ok, warn, bad (цвет из темы). Сообщения снимаются при смене цели
func footer_message(key: StringName, text: String, kind: StringName = &"info") -> void:
	if host != null:
		host.footer_message(key, text, kind)
		return
	if _footer_messages == null:
		return
	var label := _footer_labels.get(key) as Label
	if text.is_empty():
		if label != null:
			_footer_labels.erase(key)
			_footer_messages.remove_child(label)
			label.queue_free()
		refresh_footer()
		return
	if label == null:
		label = Label.new()
		label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		label.custom_minimum_size = Vector2(160, 0)   # без ширины перенос по слову на первой раскладке раздувает высоту подвала
		_footer_messages.add_child(label)
		_footer_labels[key] = label
	label.text = text
	var variation: StringName = FOOTER_VARIATIONS.get(kind, &"LabelDim")
	if label.theme_type_variation != variation:
		label.theme_type_variation = variation
	refresh_footer()


## Кнопка или другой контрол действия вкладки: ставится в ряд подвала, подвал виден, пока виден хоть один
func footer_add_action(action: Control) -> void:
	if host != null:
		host.footer_add_action(action)
		return
	if _footer_actions == null:
		return
	_footer_actions.add_child(action)
	refresh_footer()


## Убирает все сообщения подвала (действия остаются)
func footer_clear() -> void:
	if host != null:
		host.footer_clear()
		return
	for label in _footer_labels.values():
		if is_instance_valid(label):
			_footer_messages.remove_child(label)
			label.queue_free()
	_footer_labels.clear()
	refresh_footer()


## Показывает подвал, если в нём есть сообщение или видимое действие. Зовут сами footer_*,
## вкладка зовёт, когда сама меняет видимость своей кнопки действия
func refresh_footer() -> void:
	if host != null:
		host.refresh_footer()
		return
	if _footer == null:
		return
	var has := not _footer_labels.is_empty()
	if not has:
		for c in _footer_actions.get_children():
			if c is Control and (c as Control).visible:
				has = true
				break
	_footer.visible = has


## Пишет значение в SpinBox без сигнала и не мешает вводу (поле в фокусе не трогаем)
static func set_spin(spin: SpinBox, value: float) -> void:
	if spin.get_line_edit().has_focus():
		return
	spin.set_value_no_signal(value)
