extends Node

# XX claude-wire W10k (новый файл)
## ATTN_23 W10k: выбор источника в 2D-панели. Запуск: открыть tests/dc_panel_source_test.tscn и нажать F6.
## Результат в Output: во всех строках OK, в конце ИТОГ: OK.
## Проверяет: панель берёт источник 3D-пульта и отпускает виртуальный; ручки 2D и 3D синхронны в обе стороны; аварийный стоп пульта
## виден панели; смена дизайна и сейв не теряют привязку; старый сейв без номера даёт виртуальный пульт; удаление пульта возвращает
## панель на виртуальный (D-8).

const PULT_1 := "res://ui/dc_controllers/objects/dc_3d_1.tres"
const PULT_2 := "res://ui/dc_controllers/objects/dc_3d_2.tres"
const PANEL_A := "res://ui/dc_controllers/objects/dc_2d_a.tres"
const PANEL_1A := "res://ui/dc_controllers/objects/dc_2d_1a.tres"
const PANEL_MINI := "res://ui/dc_controllers/objects/dc_2d_mini.tres"

var _bad := 0


func check(label: String, cond: bool, detail: String = "") -> void:
	if not cond:
		_bad += 1
	print("  %s %s %s" % ["OK " if cond else "ОШИБКА", label, detail])


func _pult(path: String, pos: Vector3) -> Entity:
	var f := EntityFactory.new()
	var e := f.create_from_setting(load(path) as EntitySetting)
	f.free()
	add_child(e)
	e.global_position = pos
	return e


func _source(e: Entity) -> PowerSource:
	return (e.get_comp(C_PowerSource) as C_PowerSource).source


## Крутим ручку панели, как мышью: положение, затем расчёт и отправка команды
func _turn(panel: DCController, percent: int) -> void:
	panel._apply_command_to_controls(percent)
	panel.current_power_local()


func _knob(e: Entity, i: int) -> float:
	return (e.get_comp(C_PowerSource) as C_PowerSource)._knobs[i].rotation_degrees.y


func _ready() -> void:
	print("### dc_panel_source_test")
	PGM.reset_state()
	var e1 := _pult(PULT_1, Vector3(0, 0, 0))
	var e2 := _pult(PULT_2, Vector3(20, 0, 0))
	var host := DCPanelHost.new()
	add_child(host)
	await get_tree().process_frame
	await get_tree().process_frame
	var s1 := _source(e1)
	var s2 := _source(e2)
	var label_a := s2.outputs[0].label
	var label_b := s2.outputs[1].label

	print("== 1. Панель на виртуальном пульте")
	host.place(load(PANEL_A) as DCControllerSetting)
	var panel := host.panel
	var virt := panel.source
	var select := panel.get_node("%SourceSelect") as OptionButton
	check("свой виртуальный источник", panel.bound_id() == 0 and virt != s1 and virt != s2)
	check("в списке виртуальный и два пульта", select.item_count == 3 and select.get_item_id(2) == s2.id, str(select.item_count))
	check("в подписи пульта выводы", select.get_item_text(2).contains("%d, %d" % [label_a, label_b]), select.get_item_text(2))

	print("== 2. Выбран пульт Dual")
	panel.bind_source(s2.id)
	check("панель и пульт держат один источник", panel.source == s2 and s2.has_controller(panel) and s2.controllers.size() == 2)
	check("виртуальный отпущен", virt.is_free())
	check("слайдер контура по числу выводов", (panel.get_node("%ContourSlider") as Slider).max_value == 2.0)

	print("== 3. С 3D на 2D")
	s2.selected = label_b
	PGM.set_command(label_b, 40, s2)
	check("панель показывает вывод B и его команду", panel.active_contour == label_b and panel.power_local == 40, "%d %d" % [panel.active_contour, panel.power_local])

	print("== 4. С 2D на 3D")
	(panel.get_node("%ContourSlider") as Slider).value = 1
	check("выбран вывод A, ручка по его команде", s2.selected == label_a and panel.power_local == 0)
	_turn(panel, -60)
	var cmd := s2.outputs[0].command
	check("команда ушла в вывод A пульта", absi(cmd + 60) <= 1 and s2.outputs[1].command == 40, str(cmd))
	check("ручка 3D повернулась", absf(_knob(e2, 0) + cmd * C_PowerSource.ANGLE_RANGE / 100.0) < 0.1, str(_knob(e2, 0)))

	print("== 5. Аварийный стоп на пульте")
	PGM.emergency_stop(true, s2)
	check("панель не шлёт команды", panel.active_contour == 0)
	PGM.emergency_stop(false, s2)
	check("после снятия контур вернулся", panel.active_contour == label_a)

	print("== 6. Смена дизайна")
	host.place(load(PANEL_1A) as DCControllerSetting)
	check("1A держит тот же пульт", host.panel.bound_id() == s2.id and s2.controllers.size() == 2 and not s2.has_controller(panel))
	check("1A показывает команду", host.panel.power_local == cmd, str(host.panel.power_local))
	host.place(load(PANEL_MINI) as DCControllerSetting)
	check("mini держит тот же пульт", host.panel.bound_id() == s2.id)
	check("слайдер mini по команде", int((host.panel.get_node("%PowerSlider") as Range).value) == cmd)

	print("== 7. Сейв и загрузка")
	var net := PGM.save_state()
	var state := host.save_state()
	check("в сейве панели номер источника", int(state.get("source_id", -1)) == s2.id)
	host.remove()
	check("панель убрана: пульт держит только 3D", s2.controllers.size() == 1)
	PGM.load_state(net)
	host.load_state(state)
	check("привязка на месте", host.panel.bound_id() == s2.id and host.panel.source == s2)
	host.load_state({"setting_path": PANEL_MINI, "open": true})
	check("старый сейв без номера: виртуальный", host.panel.bound_id() == 0 and s2.controllers.size() == 1)
	host.load_state({"setting_path": PANEL_A, "open": true, "source_id": 999})
	check("номера нет на столе: виртуальный", host.panel.bound_id() == 0)

	print("== 8. Пульт удалён")
	host.panel.bind_source(s2.id)
	e2.queue_free()
	await get_tree().process_frame
	await get_tree().process_frame
	check("панель вернулась на виртуальный", host.panel.bound_id() == 0 and host.panel.source != s2 and PGM.sources.has(host.panel.source))
	check("источника пульта нет", not PGM.sources.has(s2))
	var select2 := host.panel.get_node("%SourceSelect") as OptionButton
	check("в списке виртуальный и один пульт", select2.item_count == 2 and select2.get_item_id(1) == s1.id, str(select2.item_count))

	host.remove()
	e1.queue_free()
	await get_tree().process_frame
	PGM.reset_state()
	print("ИТОГ: ", "OK" if _bad == 0 else "ОШИБОК %d" % _bad)
