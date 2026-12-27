class_name InfoToolTab extends InfoTab

# XX claude-terra 13.14 H2d (новый файл)
###########################
## Вкладка «Инструмент» (ATTN_17 U5a, ATTN_13 H2d): настройки активного инструмента, см. ToolSettings.
###########################
## Привязана не к сущности, а к поставщику настроек (InfoPanel.tool_provider, его ставит ToolController.publish_tool_settings).
## Видна, только когда сущность не выбрана. Строки те же, что на «Вид» (InfoSectionView), строки note идут в подвал.
## Раскладка: если есть сцена layouts/<settings_id>_layout.tscn, строки встают в её узлы InfoRow с именем строки (InfoSection.named),
## строки без места идут в узел Rest, пояснения (note типа info) в узел Notes, остальные пояснения в подвал.
## Живая: getter-ы читаются в refresh() (10 Гц), набор строк пересобирается при смене ToolSettings.version_of.

var _box: VBoxContainer
var _title: Label
var _provider: Object
var _version := -1
var _live: Array[Dictionary] = []
var _notes: Array[Dictionary] = []
## Пояснения, стоящие в сцене раскладки: [{label, text}]
var _body_notes: Array[Dictionary] = []
var _layout: Control
var _layout_id: StringName
## Открытые вкладки и свёрнутые группы раскладок: {id: {путь узла: значение}}. Пересборка строк их не сбрасывает
var _ui_state: Dictionary = {}

const LAYOUT_PATH := "res://ui/panels/info/layouts/%s_layout.tscn"


func _setup() -> void:
	var page := make_page("Инструмент")
	_title = Label.new()
	_title.theme_type_variation = &"LabelDim"
	_title.visible = false   # название инструмента стоит в заголовке панели (push_header)
	page.add_child(_title)
	_box = VBoxContainer.new()
	_box.add_theme_constant_override("separation", 6)
	page.add_child(_box)


func can_show(entity: Entity) -> bool:
	return entity == null and ToolSettings.is_provider(_provider)


## Название инструмента в заголовок панели, когда объект не выбран («Кисть · тип»): заголовок не пустой и за него можно тянуть
func push_header() -> void:
	if not ToolSettings.is_provider(_provider) or is_instance_valid(panel.current_target):
		return
	panel.set_header_title(String(_provider.call(&"settings_title")))


## Поставщик настроек сменился (InfoPanel): строки строятся заново. null: вкладка пустеет
func set_provider(provider: Object) -> void:
	_provider = provider if ToolSettings.is_provider(provider) else null
	_rebuild()


func refresh() -> void:
	if not ToolSettings.is_provider(_provider):
		return
	if ToolSettings.version_of(_provider) != _version:
		_rebuild()
		return
	_title.text = String(_provider.call(&"settings_title"))
	push_header()
	for v in _live:
		InfoSectionView.refresh_row(v)
	for n in _body_notes:
		var note_value: Variant = n.text
		var label := n.label as Label
		label.text = str((note_value as Callable).call() if note_value is Callable else note_value)
		label.visible = label.text != ""
	for i in _notes.size():
		var val: Variant = _notes[i].text
		footer_message(StringName("note%d" % i), str((val as Callable).call() if val is Callable else val), _notes[i].kind)


func _clear() -> void:
	_save_ui_state()
	_live.clear()
	_notes.clear()
	_body_notes.clear()
	_layout = null
	footer_clear()
	if _box == null:
		return
	for c in _box.get_children():
		_box.remove_child(c)
		c.queue_free()


func _rebuild() -> void:
	_clear()
	if not ToolSettings.is_provider(_provider):
		_version = -1
		if _title != null:
			_title.text = ""
		return
	_version = ToolSettings.version_of(_provider)
	_title.text = String(_provider.call(&"settings_title"))
	push_header()

	var slots: Dictionary = {}   # имя строки -> InfoRow из сцены раскладки
	var rest: Control = _box
	var notes_box: Control
	_layout_id = ToolSettings.id_of(_provider)
	_layout = _make_layout(_layout_id)
	if _layout != null:
		_box.add_child(_layout)
		slots = _collect_slots(_layout)
		var found := _layout.find_child("Rest", true, false) as Control
		rest = found if found != null else _box
		notes_box = _layout.find_child("Notes", true, false) as Control

	var used: Dictionary = {}
	for section: InfoSection in _provider.call(&"get_info_sections"):
		var head_added := false
		for row in section.rows:
			if row.type == &"note":
				if notes_box != null and row.kind == &"info":
					var label := InfoSectionView.NOTE.instantiate() as Label
					notes_box.add_child(label)
					_body_notes.append({"label": label, "text": row.text})
				else:
					_notes.append(row)
				continue
			var id := StringName(row.get("id", &""))
			var slot := slots.get(id) as InfoRow
			if slot != null and not used.has(id):
				if slot.kind != row.type:
					push_warning("Раскладка %s: узел «%s» типа %s, а строка типа %s" % [_layout_id, id, slot.kind, row.type])
				elif InfoSectionView.bind_row(slot, row, _live):
					used[id] = true
					continue
			# строке нет места в сцене: общий шаблон, свой заголовок секции
			if not head_added:
				rest.add_child(InfoSectionView.make_head(section.title))
				head_added = true
			rest.add_child(InfoSectionView.make_row(row, _live))
	for id: StringName in slots:
		if not used.has(id):
			(slots[id] as InfoRow).hide()
	_restore_ui_state()
	refresh()


func _make_layout(id: StringName) -> Control:
	if id == &"" or not ResourceLoader.exists(LAYOUT_PATH % id):
		return null
	return (load(LAYOUT_PATH % id) as PackedScene).instantiate() as Control


## Все узлы InfoRow сцены раскладки по именам. Уникальное имя (%) не нужно
static func _collect_slots(layout: Node) -> Dictionary:
	var out: Dictionary = {}
	for node in layout.find_children("*", "", true, false):
		if node is InfoRow:
			var id := StringName(node.name)
			if out.has(id):
				push_warning("Раскладка: два узла строки «%s», работает первый" % id)
			else:
				out[id] = node
	return out


func _save_ui_state() -> void:
	if _layout == null or not is_instance_valid(_layout):
		return
	var state: Dictionary = {}
	for node in _layout.find_children("*", "", true, false):
		if node is TabContainer:
			state[_layout.get_path_to(node)] = (node as TabContainer).current_tab
		elif node is FoldableContainer:
			state[_layout.get_path_to(node)] = (node as FoldableContainer).folded
	_ui_state[_layout_id] = state


func _restore_ui_state() -> void:
	if _layout == null:
		return
	var state: Dictionary = _ui_state.get(_layout_id, {})
	for path: NodePath in state:
		var node := _layout.get_node_or_null(path)
		if node is TabContainer:
			(node as TabContainer).current_tab = int(state[path])
		elif node is FoldableContainer:
			(node as FoldableContainer).folded = bool(state[path])
