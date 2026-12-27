extends Node

## Шаблоны строк инфопанели и раскладка кисти (ATTN_17 §17.10, IP1 и IP2).
## Запуск: открыть tests/info_rows_test.tscn и нажать F6. Результат в Output: во всех строках OK, в конце ИТОГ: OK.

var _bad := 0
var _radius := 3.0


## Поставщик настроек с раскладкой кисти: строка с местом в сцене, строка без места и два пояснения
class FakeTool extends RefCounted:
	var owner_test: Node

	func settings_title() -> String:
		return "Кисть · тест"

	func settings_id() -> StringName:
		return &"brush"

	func get_info_sections() -> Array[InfoSection]:
		return [InfoSection.make("Проба", [
			InfoSection.named(&"radius", InfoSection.slider("Радиус, ю", 1.0, 10.0, 0.5, Callable(owner_test, "_get_radius"), Callable(owner_test, "_set_radius"))),
			InfoSection.named(&"new_param", InfoSection.toggle("Новый параметр", func() -> bool: return true, func(_v: bool) -> void: pass)),
			InfoSection.note("Пояснение"),
			InfoSection.note("Предупреждение", &"warn"),
		])]


func _get_radius() -> float:
	return _radius


func _set_radius(v: float) -> void:
	_radius = v


func check(label: String, cond: bool, detail: String = "") -> void:
	if not cond:
		_bad += 1
	print("  %s %s %s" % ["OK " if cond else "ОШИБКА", label, detail])


func _ready() -> void:
	print("### info_rows_test")
	for type: StringName in InfoSectionView.ROWS:
		var row := (InfoSectionView.ROWS[type] as PackedScene).instantiate() as InfoRow
		check("шаблон %s: тип и %%Control" % type, row != null and row.kind == type and row.get_node_or_null("%Control") != null)
		if row != null:
			row.free()

	# у каждой строки настоящей кисти есть место в сцене того же типа
	var layout := (load("res://ui/panels/info/layouts/brush_layout.tscn") as PackedScene).instantiate() as Control
	var slots := InfoToolTab._collect_slots(layout)
	BrushTool.saved.clear()
	var gravel := (load("res://data/terrain/brushes/relief_gravel.tres") as EntitySetting).components[0] as TerrainBrush
	var brush := BrushTool.new()
	brush.brush = gravel
	brush._fb.load_brush(gravel)
	brush._restore_settings()
	for section in brush.get_info_sections():
		for row in section.rows:
			if row.type == &"note":
				continue
			var slot := slots.get(StringName(row.get("id", &""))) as InfoRow
			check("кисть: «%s» есть в раскладке" % row.title, slot != null and slot.kind == row.type)
	brush.free()
	layout.free()

	var panel := (load("res://ui/panels/info_panel.tscn") as PackedScene).instantiate() as InfoPanel
	add_child(panel)
	await get_tree().process_frame
	var tool := FakeTool.new()
	tool.owner_test = self
	panel.set_tool_settings(tool)
	var tab := panel._tool_tab
	check("раскладка кисти подставлена", tab._layout != null)
	if tab._layout != null:
		var radius := tab._layout.find_child("radius", true, false) as InfoRow
		var slider := radius.get_node("%Control") as Range
		check("строка radius связана с узлом сцены", is_equal_approx(slider.value, 3.0))
		slider.value = 4.5
		check("ползунок вызывает setter", is_equal_approx(_radius, 4.5))
		var rest := tab._layout.find_child("Rest", true, false)
		check("строка без места попала в Rest (заголовок и строка)", rest.get_child_count() == 2)
		check("строка сцены без данных скрыта", not (tab._layout.find_child("preset", true, false) as Control).visible)
		check("пояснение в Notes", tab._layout.find_child("Notes", true, false).get_child_count() == 1)
		check("предупреждение в подвале", tab._footer_labels.size() == 1)

	panel.queue_free()
	print("ИТОГ: ", "OK" if _bad == 0 else "ОШИБОК %d" % _bad)
