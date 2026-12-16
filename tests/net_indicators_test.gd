extends Node

# XX claude-wire W9f (новый файл)
## ATTN_23 W9f: панель индикаторов сетей (DC и шина). Запуск: открыть tests/net_indicators_test.tscn и нажать F6.
## Результат в Output: во всех строках OK, в конце ИТОГ: OK.
## Проверяет: панель создаётся сама по себе, без 2D-контроллера; в хедере выбор сети (показан один индикатор, выбор запоминается);
## DC-индикатор считает источники рельсов и сеть; индикатор шины считает пульты шины, защиту и сброс; полоса места панели.

var _bad := 0


func check(label: String, cond: bool, detail: String = "") -> void:
	if not cond:
		_bad += 1
	print("  %s %s %s" % ["OK " if cond else "ОШИБКА", label, detail])


func _ready() -> void:
	print("### net_indicators_test")
	print("== 1. Панель без 2D-контроллера")
	var net_was := String(Settings.get_value("ui", "indicator_net", "dc"))
	Settings.set_value("ui", "indicator_net", "dc")   # прежний запуск мог оставить «шина»
	var dock := (load("res://ui/hud/indicator_dock.tscn") as PackedScene).instantiate() as IndicatorDock
	add_child(dock)
	await get_tree().process_frame
	check("по умолчанию DC", dock.shown_net() == &"dc" and dock._dc.visible and not dock._bus.visible)
	check("панель закреплена (не закрывается сама)", dock.pinned)
	dock._bus_btn.button_pressed = true
	check("выбор «Шина»: виден только индикатор шины", dock.shown_net() == &"bus" and dock._bus.visible and not dock._dc.visible)
	check("выбор запомнен в Settings", String(Settings.get_value("ui", "indicator_net", "")) == "bus")
	dock._dc_btn.button_pressed = true
	check("выбор «DC» возвращает DC", dock.shown_net() == &"dc" and dock._dc.visible and not dock._bus.visible)
	var span := dock.available_span()
	check("полоса места не пустая и сверху лежит ниже края", span.x >= 0.0 and span.y >= span.x, str(span))
	var vp_h := get_viewport().get_visible_rect().size.y
	check("2D-контроллера нет: место под него зарезервировано, панель не ползёт вниз", is_equal_approx(span.y, vp_h - IndicatorDock.MIN_BOTTOM - dock._slot_h - IndicatorDock.GAP), "%s, слот %.0f" % [str(span), dock._slot_h])

	print("== 2. DC-индикатор")
	var src := PGM.register_source(PowerModels.MULTI, self)
	var dc := dock._dc
	dc.refresh()
	check("источник учтён в заголовке", dc._model.text.begins_with("Рельсы до 12 В: источников"), dc._model.text)
	check("полоса тока имеет предел по выводам", dc._bar.max_value > 0.1)
	check("ток цепи подписан пределом защиты", dc._bar_label.text.contains("Ток цепи") and dc._bar_label.text.contains("предел защиты") and dc._bar_label.text.contains("Мощность цепи"), dc._bar_label.text)
	check("строка питающей сети есть и разбита по сетям", dc._supply.visible and dc._supply.text.contains("Питающая сеть 230 В") and dc._supply.text.contains("рельсы") and dc._supply.text.contains("шина"), dc._supply.text)
	check("предел источника считается по выводам, способным отдать ток", PGM.source_limit_a(src) > 0.0 and PGM.rails_limit_a() >= PGM.source_limit_a(src))
	PGM.emergency_stop(true, src)
	check("аварийный стоп убирает выводы источника из предела", is_equal_approx(PGM.source_limit_a(src), 0.0))
	PGM.emergency_stop(false, src)
	check("после снятия стопа предел вернулся", PGM.source_limit_a(src) > 0.0)
	PGM.apply_preset(DCSPresets.SIMPLE)
	dc.refresh()
	check("«Простая»: токи не считаются, сказано в индикаторе", dc._bar_label.text.contains("не считаются правилами"), dc._bar_label.text)
	check("«Простая»: питающая сеть не требуется, строки нет", not dc._supply.visible)
	PGM.apply_preset(DCSPresets.STANDARD)
	dc.refresh()
	var mains_was: bool = PGM.mains.on
	PGM.set_mains(false)
	dc.refresh()
	check("сеть выключена: лампа «Сеть» красная", dc._lamps[0].text.begins_with("○") and dc._lamps[0].theme_type_variation == &"LampBad")
	PGM.set_mains(true)
	dc.refresh()
	check("сеть включена: лампа горит", dc._lamps[0].text.begins_with("●"))
	check("кнопка «Сброс» без защиты выключена", dc._reset_btn.disabled)
	var idle := PGM.register_source(PowerModels.MULTI, null)
	for o in idle.outputs:
		o.command = 0
		o.current = 0.0
	check("свободный источник без команд и тока в индикатор не входит", idle.is_free() and not PGM.indicator_sources().has(idle))
	idle.outputs[0].command = 50
	check("с командой входит", PGM.indicator_sources().has(idle))
	idle.outputs[0].command = 0
	var dead := PowerTerminal.new()
	dead.free()
	check("terminal_volts на освобождённой клемме не падает, ноль", is_equal_approx(PGM.terminal_volts(dead), 0.0))
	PGM.remove_source(src)
	PGM.set_mains(mains_was)

	print("== 3. Индикатор шины")
	check("пультов шины пока нет: предел это предел общей шины", PGM.bus_pults().is_empty() and is_equal_approx(PGM.bus_capacity_a(), PGM.bus.i_max if PGM.bus.enabled else 0.0))
	var f := EntityFactory.new()
	var e := f.create_from_setting(load("res://data/power/objects/bus_box_01.tres") as EntitySetting)
	f.free()
	add_child(e)
	var pult := e.get_comp(C_BusSource) as C_BusSource
	await get_tree().process_frame
	dock._bus_btn.button_pressed = true
	var bus := dock._bus
	bus.refresh()
	check("без света ток шины помечен «не считается правилами»", not PGM.rules.load_for_lights and bus._bar_label.text.contains("не считается правилами"), bus._bar_label.text)
	check("пульт шины в заголовке", bus._model.text.contains("пультов 1") and bus._model.text.contains("выводов %d" % pult.outputs), bus._model.text)
	check("строка на пульт", bus._list.visible and bus._list.text.contains("Пульт шины"))
	check("предел пульта в строке пульта", bus._list.text.contains("предел"), bus._list.text)
	check("питающая сеть в шине та же, что в DC", bus._supply.visible and bus._supply.text == dock._dc._supply_text(), bus._supply.text)
	check("защиты нет: лампа погашена, сброс выключен", bus._lamps[2].text.begins_with("○") and bus._reset_btn.disabled)
	pult.trip_output(0)
	bus.refresh()
	check("защита сработала: лампа «Защита» горит, сброс доступен", bus._lamps[2].text.begins_with("●") and not bus._reset_btn.disabled)
	bus._on_reset()
	bus.refresh()
	check("сброс снял защиту", not pult.output_tripped(0) and bus._lamps[2].text.begins_with("○"))
	e.queue_free()

	dock._dc_btn.button_pressed = true
	Settings.set_value("ui", "indicator_net", net_was)
	print("ИТОГ: ", "OK" if _bad == 0 else "ОШИБОК %d" % _bad)
