extends Node

# XX claude-ui W10l+ (новый файл)
## Вкладка «Сведения» есть только у выбранного объекта. Запуск: открыть tests/info_main_tab_test.tscn и нажать F6.
## Результат в Output: во всех строках OK, в конце ИТОГ: OK.
## Проверяет: без объекта вкладка не показывается (панель с настройками инструмента не открывает пустую «Сведения»),
## с объектом показывается, а заголовок после снятия выбора пустой.

var _bad := 0


func check(label: String, cond: bool, detail: String = "") -> void:
	if not cond:
		_bad += 1
	print("  %s %s %s" % ["OK " if cond else "ОШИБКА", label, detail])


func _ready() -> void:
	print("### info_main_tab_test")
	var tab := InfoMainTab.new()
	var e := Entity.new()
	check("без объекта вкладки нет", not tab.can_show(null))
	check("у объекта вкладка есть", tab.can_show(e))
	e.free()

	var panel := (load("res://ui/panels/info_panel.tscn") as PackedScene).instantiate() as InfoPanel
	add_child(panel)
	await get_tree().process_frame
	check("в панели «Сведения» без объекта не подходят", not panel._main.can_show(null))
	var header := panel.find_child("HeaderLabel", true, false) as Label
	header.text = "  прежний объект"
	panel._main.unbind()
	check("после снятия выбора заголовок пуст", header.text == "")
	panel.queue_free()
	print("ИТОГ: ", "OK" if _bad == 0 else "ОШИБОК %d" % _bad)
