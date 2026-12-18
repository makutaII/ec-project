extends Node

# XX claude-ui (новый файл)
## Вкладка «Инструмент» без выбранного объекта: заголовок с названием инструмента, ползунки не мешают прокрутке.
## Запуск: открыть tests/info_tool_tab_test.tscn и нажать F6. Результат в Output: во всех строках OK, в конце ИТОГ: OK.

var _bad := 0


## Поставщик настроек по контракту ToolSettings
class FakeTool extends RefCounted:
	var title := "Кисть · тест"

	func settings_title() -> String:
		return title

	func get_info_sections() -> Array[InfoSection]:
		return [InfoSection.make("Форма", [InfoSection.slider("Радиус", 1.0, 10.0, 1.0, func() -> float: return 3.0, func(_v: float) -> void: pass)])]


func check(label: String, cond: bool, detail: String = "") -> void:
	if not cond:
		_bad += 1
	print("  %s %s %s" % ["OK " if cond else "ОШИБКА", label, detail])


func _ready() -> void:
	print("### info_tool_tab_test")
	var panel := (load("res://ui/panels/info_panel.tscn") as PackedScene).instantiate() as InfoPanel
	add_child(panel)
	await get_tree().process_frame
	var header := panel.find_child("HeaderLabel", true, false) as Label
	var tool := FakeTool.new()

	panel.set_tool_settings(tool)
	check("панель показана", panel.visible)
	check("вкладка «Инструмент» подходит", panel._tool_tab.can_show(null))
	check("«Сведения» без объекта нет", not panel._main.can_show(null))
	check("в заголовке название инструмента", header.text.strip_edges() == "Кисть · тест", header.text)

	tool.title = "Кисть · другая"
	panel._tool_tab.refresh()
	check("живое название перечитывается", header.text.strip_edges() == "Кисть · другая", header.text)

	header.text = "  прежний объект"
	panel.set_target(null)
	check("снятие выбора ставит название инструмента", header.text.strip_edges() == "Кисть · другая", header.text)

	var sliders := panel._tool_tab.control.find_children("*", "HSlider", true, false)
	check("ползунок есть", sliders.size() == 1)
	check("колесо над ползунком его не меняет", sliders.size() == 1 and not (sliders[0] as HSlider).scrollable)

	panel.queue_free()
	print("ИТОГ: ", "OK" if _bad == 0 else "ОШИБОК %d" % _bad)
