extends Node

# XX claude-wire W10i (новый файл)
## ATTN_23 W10i: 2D DC-контроллер без кнопки Power. Запуск: открыть tests/dc_panel_buttons_test.tscn и нажать F6.
## Результат в Output: во всех строках OK, в конце ИТОГ: OK.
## Проверяет: во всех трёх дизайнах панели (dc_controller, dc_controller_1, dc_controller_mini) нет кнопки PowerButton и нет обработчика
## _on_power_button_pressed; sync_from_source работает без неё, в том числе при аварийном стопе источника с 3D-пульта; сам аварийный стоп
## источника в PGM остался (PGM.emergency_stop).

var _bad := 0

const DESIGNS := [
	"res://ui/dc_controllers/dc_controller.tscn",
	"res://ui/dc_controllers/dc_controller_1.tscn",
	"res://ui/dc_controllers/dc_controller_mini.tscn",
]


func check(label: String, cond: bool, detail: String = "") -> void:
	if not cond:
		_bad += 1
	print("  %s %s %s" % ["OK " if cond else "ОШИБКА", label, detail])


func _ready() -> void:
	print("### dc_panel_buttons_test")
	for path in DESIGNS:
		var name := String(path).get_file().get_basename()
		print("== %s" % name)
		var panel := (load(path) as PackedScene).instantiate() as DCController
		add_child(panel)
		await get_tree().process_frame
		check("кнопки PowerButton нет", panel.find_child("PowerButton", true, false) == null)
		check("обработчика кнопки нет", not panel.has_method("_on_power_button_pressed"))
		check("источник есть", panel.source != null)
		if panel.source != null:
			panel.source.selected = 2
			PGM.emergency_stop(true, panel.source)
			panel.sync_from_source()
			check("при аварийном стопе источника активный контур 0", panel.active_contour == 0)
			PGM.emergency_stop(false, panel.source)
			panel.sync_from_source()
			check("после снятия стопа контур по слайдеру", panel.active_contour != 0 or int(panel.get_node("%ContourSlider").value) == 0)
		panel.queue_free()
		await get_tree().process_frame
	PGM.reset_state()
	print("ИТОГ: ", "OK" if _bad == 0 else "ОШИБОК %d" % _bad)
