extends Node

# XX claude-ui (новый файл)
## Плавающая панель не выше экрана: ручка размера остаётся на виду. Запуск: открыть tests/floating_panel_height_test.tscn и нажать F6.
## Результат в Output: во всех строках OK, в конце ИТОГ: OK.
## Проверяет на инфопанели с настройками инструмента: высота и нижний край в пределах экрана, а раздутая содержимым панель
## после раскладки возвращается к сохранённому размеру.

var _bad := 0


## Поставщик настроек по контракту ToolSettings: много строк, чтобы страница была выше экрана
class FakeTool extends RefCounted:
	func settings_title() -> String:
		return "Кисть · тест"

	func get_info_sections() -> Array[InfoSection]:
		var rows: Array[Dictionary] = []
		for i in 60:
			rows.append(InfoSection.slider("Параметр %d" % i, 0.0, 10.0, 1.0, func() -> float: return 1.0, func(_v: float) -> void: pass))
		return [InfoSection.make("Много строк", rows)]


func check(label: String, cond: bool, detail: String = "") -> void:
	if not cond:
		_bad += 1
	print("  %s %s %s" % ["OK " if cond else "ОШИБКА", label, detail])


func _ready() -> void:
	print("### floating_panel_height_test")
	var panel := (load("res://ui/panels/info_panel.tscn") as PackedScene).instantiate() as InfoPanel
	add_child(panel)
	await get_tree().process_frame
	panel.set_tool_settings(FakeTool.new())
	for i in 4:
		await get_tree().process_frame
	var vp := get_viewport().get_visible_rect().size
	var limit := vp.y - FloatingPanel.BOTTOM_LIMIT
	check("высота не больше предела", panel.size.y <= limit - FloatingPanel.TOP_LIMIT + 1.0, "%f из %f" % [panel.size.y, limit - FloatingPanel.TOP_LIMIT])
	check("низ панели над ToolDock", panel.position.y + panel.size.y <= limit + 1.0, "%f из %f" % [panel.position.y + panel.size.y, limit])

	var want := panel.size.y
	panel.size = Vector2(panel.size.x, vp.y * 3.0)   # как если бы содержимое раздуло панель
	for i in 4:
		await get_tree().process_frame
	check("раздутая панель вернулась в предел", panel.size.y <= limit - FloatingPanel.TOP_LIMIT + 1.0 and panel.position.y + panel.size.y <= limit + 1.0, str(panel.size.y))
	check("и к прежнему размеру", absf(panel.size.y - want) < 2.0, "%f и %f" % [panel.size.y, want])

	panel.queue_free()
	print("ИТОГ: ", "OK" if _bad == 0 else "ОШИБОК %d" % _bad)
