extends Node

# XX claude-ui W10l (новый файл)
## ATTN_23 W10l: инвентаризация вкладок инфопанели. Запуск: открыть tools/info_tabs_audit.tscn и нажать F6.
## Создаёт по объекту на каждую настройку каталога, показывает его настоящей InfoPanel и спрашивает can_show каждой вкладки
## и каждого блока. Объекты с одинаковым набором строк объединяются. Таблица (Markdown) выводится в Output и пишется в
## user://info_tabs_audit.md. «Можно менять» это видимые кнопки, списки, поля и слайдеры только что созданного объекта:
## то, что появляется от состояния (клип поставлен, сработала защита), сюда не попадает. Кнопка без текста названа по подсказке или имени узла.
## Сам по себе ничего в проекте не меняет.

const PANEL := preload("res://ui/panels/info_panel.tscn")
const OUT_FILE := "user://info_tabs_audit.md"
const MAX_KEYS := 6   # сколько объектов группы называть по имени

## Класс блока -> его заголовок в панели
const BLOCK_NAMES := {
	&"InfoTrackPowerTab": "Питание трака", &"InfoSwitchTab": "Стрелка", &"InfoRoadDevicesTab": "Навесы", &"InfoRoadControllerTab": "Контроллер дорог", &"InfoDigitalControllerTab": "Цифровой контроллер",
	&"InfoRoadVehicleTab": "Машина", &"InfoTableTab": "Стол", &"InfoDevicesTab": "Провод", &"InfoFoamSettingsTab": "Лист: толщина", &"InfoSectionsTab": "Секции компонентов",
	&"InfoSourceNetTab": "Пульт", &"InfoWireNetTab": "Провод (сеть)", &"InfoDeviceNetTab": "Прибор", &"InfoTableNetTab": "Проводка секции",
	&"InfoSwitchboxTab": "Коммутатор", &"InfoMechTab": "Механизмы, свет, дым", &"InfoTerrainTab": "Лист пенопласта",
}
## Суть содержимого: электрика, вид, поведение, сведения (задана руками, по коду её не вывести)
const KINDS := {
	&"InfoMainTab": "сведения", &"InfoPowerTab": "электрика", &"InfoHintsTab": "справка",
	&"InfoTrackPowerTab": "электрика", &"InfoSwitchTab": "поведение, электрика", &"InfoRoadDevicesTab": "электрика, поведение",
	&"InfoRoadControllerTab": "электрика, поведение", &"InfoDigitalControllerTab": "электрика, поведение", &"InfoRoadVehicleTab": "поведение", &"InfoTableTab": "стройка, вид",
	&"InfoDevicesTab": "электрика, вид (цвет провода)", &"InfoFoamSettingsTab": "стройка", &"InfoSectionsTab": "поведение",
	&"InfoSourceNetTab": "электрика", &"InfoWireNetTab": "электрика", &"InfoDeviceNetTab": "электрика", &"InfoTableNetTab": "электрика", &"InfoSwitchboxTab": "электрика", &"InfoMechTab": "вид, поведение",
	&"InfoTerrainTab": "стройка, вид",
}
const SECTION_KINDS := {"Ложе трака": "стройка, вид", "Портал тоннеля": "вид", "Привод трака": "поведение", "Линия финиша": "поведение"}
const EDIT_TYPES := {&"toggle": "переключатель", &"button": "кнопка", &"slider": "слайдер", &"list": "список"}


func _ready() -> void:
	print("### info_tabs_audit")
	PGM.reset_state()
	var panel := PANEL.instantiate() as InfoPanel
	add_child(panel)
	var factory := EntityFactory.new()
	await get_tree().process_frame

	var groups: Dictionary = {}   # набор строк -> объекты с таким набором
	var tools: PackedStringArray = []
	var total := 0
	for setting: EntitySetting in EntityCatalogProvider.load_all():
		var key := String(setting.get_key()) + (" (скрыт)" if setting.hide else "")
		if not _is_object(setting):
			tools.append(key)
			continue
		print("-- ", key)   # если создание объекта даст ошибку, видно, какого
		var entity := factory.create_from_setting(setting)
		add_child(entity)
		await get_tree().process_frame
		await get_tree().physics_frame
		panel.set_target(entity)
		var table := "\n".join(_rows(panel, entity))
		panel.set_target(null)
		if not groups.has(table):
			groups[table] = PackedStringArray()
		var keys: PackedStringArray = groups[table]
		keys.append(key)
		groups[table] = keys
		total += 1
		entity.queue_free()
		await get_tree().process_frame

	var text := PackedStringArray()
	text.append("## Инвентаризация вкладок инфопанели (W10l)")
	text.append("")
	text.append("Объектов: %d, разных наборов вкладок: %d." % [total, groups.size()])
	var number := 0
	for table: String in groups:
		number += 1
		var keys: PackedStringArray = groups[table]
		var names := ", ".join(keys.slice(0, MAX_KEYS))
		if keys.size() > MAX_KEYS:
			names += " и ещё %d" % (keys.size() - MAX_KEYS)
		text.append("")
		text.append("### %d. %s" % [number, names])
		text.append("")
		text.append("| Вкладка | Блок | Можно менять | Суть |")
		text.append("|---|---|---|---|")
		text.append(table)
	text.append("")
	var empty_shown: PackedStringArray = []
	for tab in panel._tabs:
		if tab.can_show(null):
			empty_shown.append(_tab_title(panel, tab))
	text.append("Без выбранного объекта (настройки инструмента) `can_show` пропускает вкладки: %s, плюс «Инструмент», если есть провайдер." % (", ".join(empty_shown) if not empty_shown.is_empty() else "никакие"))
	text.append("")
	text.append("Не объекты, а инструменты каталога (%d): %s" % [tools.size(), ", ".join(tools)])

	var report := "\n".join(text)
	print(report)
	var file := FileAccess.open(OUT_FILE, FileAccess.WRITE)
	if file != null:
		file.store_string(report)
		file.close()
		print("ГОТОВО: ", ProjectSettings.globalize_path(OUT_FILE))
	else:
		print("ОШИБКА: не записать ", OUT_FILE)
	factory.free()
	panel.queue_free()
	PGM.reset_state()


func _is_object(setting: EntitySetting) -> bool:
	for c in setting.components:
		if c is IdentitySetting:
			return true
	return false


## Строки таблицы для выбранного объекта
func _rows(panel: InfoPanel, entity: Entity) -> PackedStringArray:
	var rows: PackedStringArray = []
	for tab in panel._tabs:
		if not tab.can_show(entity):
			continue
		var title := _tab_title(panel, tab)
		tab.refresh()
		if tab is InfoVisualTab:
			for section in InfoVisualTab._collect(entity):
				rows.append(_row(title, section.title, _section_edits(section), SECTION_KINDS.get(section.title, "?")))
			_block_rows(rows, title, tab, entity)
		elif tab is InfoSettingsTab:
			_block_rows(rows, title, tab, entity)
		elif tab is InfoPowerTab:
			var net: Array = []
			_edits(tab.control, net)
			rows.append(_row(title, "", net, KINDS.get(_class_of(tab), "?")))
			_block_rows(rows, title, tab, entity)
		else:
			var found: Array = []
			_edits(tab.control, found)
			rows.append(_row(title, "", found, KINDS.get(_class_of(tab), "?")))
	return rows


func _block_rows(rows: PackedStringArray, title: String, tab: InfoTab, entity: Entity) -> void:
	for block in tab._blocks:
		if not block.can_show(entity):
			continue
		var found: Array = []
		_edits(block.control, found)
		var cls := _class_of(block)
		rows.append(_row(title, BLOCK_NAMES.get(cls, String(cls)), found, KINDS.get(cls, "?")))


func _row(tab: String, block: String, edits: Array, kind: String) -> String:
	var what := ", ".join(PackedStringArray(edits)) if not edits.is_empty() else "только чтение"
	return "| %s | %s | %s | %s |" % [tab, block if block != "" else "-", what.replace("|", "/").replace("\n", " "), kind]


func _tab_title(panel: InfoPanel, tab: InfoTab) -> String:
	return panel.tab_container.get_tab_title(panel.tab_container.get_tab_idx_from_control(tab.control))


func _class_of(tab: InfoTab) -> StringName:
	return (tab.get_script() as Script).get_global_name()


func _section_edits(section: InfoSection) -> Array:
	var found: Array = []
	for row in section.rows:
		if EDIT_TYPES.has(row["type"]):
			found.append("%s «%s»" % [EDIT_TYPES[row["type"]], row.get("title", "")])
	return found


## Видимые управляющие элементы внутри узла. Списку, полю и слайдеру подписью служит стоящая перед ним надпись
func _edits(node: Node, out: Array) -> void:
	var caption := ""
	for child in node.get_children():
		if child.is_queued_for_deletion() or (child is Control and not (child as Control).visible):
			continue   # удаляемые узлы (пересобранные чекбоксы прежнего объекта) ещё в дереве до конца кадра
		if child is Label:
			caption = (child as Label).text.strip_edges().trim_suffix(":")
		elif child is OptionButton:
			out.append("список «%s»" % caption)
		elif child is Button:
			var button := child as Button
			# у переключателя из шаблона строки текста нет: берём подпись слева
			var shown := button.text
			if shown == "":
				shown = caption
			if shown == "":
				shown = button.tooltip_text if button.tooltip_text != "" else String(button.name)
			out.append("«%s»" % shown)
		elif child is SpinBox:
			out.append("число «%s»" % caption)
		elif child is Slider:
			out.append("слайдер «%s»" % caption)
		elif child is LineEdit:
			out.append("поле «%s»" % caption)
		else:
			_edits(child, out)
