extends Node

## Заголовок и подвал инфопанели стоят в сцене (ATTN_17 §17.10, IP3).
## Запуск: открыть tests/info_header_test.tscn и нажать F6. Результат в Output: во всех строках OK, в конце ИТОГ: OK.

var _bad := 0


func check(label: String, cond: bool, detail: String = "") -> void:
	if not cond:
		_bad += 1
	print("  %s %s %s" % ["OK " if cond else "ОШИБКА", label, detail])


func _ready() -> void:
	print("### info_header_test")
	var panel := (load("res://ui/panels/info_panel.tscn") as PackedScene).instantiate() as InfoPanel
	for unique in ["HeaderRow", "LibButton", "HeaderLabel", "HeaderRLabel", "CameraButton", "PoseButton", "CollapseButton",
			"RailLamp", "Body", "Footer", "ActionRow", "TunnelButton", "EmbankButton", "BedButton", "ZonesButton",
			"ThrowButton", "FootMessage", "PoseBox", "PosLabel", "RotLabel", "GripRow"]:
		check("в сцене есть %%%s" % unique, panel.get_node_or_null("%" + unique) != null)
	add_child(panel)
	await get_tree().process_frame
	check("метка «на траке» без объекта скрыта", not (panel.get_node("%RailLamp") as Control).visible)
	check("кнопка Library без объекта скрыта", not (panel.get_node("%LibButton") as Control).visible)
	check("подвал без объекта скрыт", not (panel.get_node("%Footer") as Control).visible)
	var collapse := panel.get_node("%CollapseButton") as Button
	check("кнопка сворачивания одна", (panel.get_node("%HeaderRow") as Node).find_children("*", "Button", false, false).size() == 4)
	var was := panel.is_collapsed()
	collapse.pressed.emit()
	check("кнопка из сцены сворачивает панель", panel.is_collapsed() != was)
	collapse.pressed.emit()
	check("и разворачивает", panel.is_collapsed() == was)
	panel.queue_free()
	print("ИТОГ: ", "OK" if _bad == 0 else "ОШИБОК %d" % _bad)
