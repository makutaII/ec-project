extends Node

# XX claude-wire W10c (новый файл)
## ATTN_23 W10c: политика смешения «защита» (ISOLATE) в «Реалистичной». Запуск: открыть tests/mix_protection_test.tscn и нажать F6.
## Результат в Output: во всех строках OK, в конце ИТОГ: OK.
## Проверяет: вывод рельсов и вывод шины одним проводом (M1) отключаются защитой `mix`, сброс игроком не помогает, пока провод есть;
## снятие провода возвращает вывод автоматически; при защите «Нет» только показ (D-3); в «Стандарте» такой провод недопустим и ничего не
## отключает; потребитель чужой сети (M2) не питается с причиной «чужая сеть» и строкой подсказки, источник при этом не отключается.

var _bad := 0


func check(label: String, cond: bool, detail: String = "") -> void:
	if not cond:
		_bad += 1
	print("  %s %s %s" % ["OK " if cond else "ОШИБКА", label, detail])


func _entity(path: String, pos: Vector3) -> Entity:
	var f := EntityFactory.new()
	var e := f.create_from_setting(load(path) as EntitySetting)
	f.free()
	add_child(e)
	e.global_position = pos
	return e


func _wire(a: PowerTerminal, b: PowerTerminal, y := 5.0) -> Entity:
	return C_Wire.create_wire(self, a, b, PackedVector3Array([Vector3(a.global_position.x, 0.2, y), Vector3(b.global_position.x, 0.2, y)]))


func _ready() -> void:
	print("### mix_protection_test")
	PGM.apply_preset(DCSPresets.REALISTIC)
	var pm := _entity("res://ui/dc_controllers/objects/dc_3d_1.tres", Vector3(0, 0, 0))
	var bp := _entity("res://data/power/objects/bus_box_01.tres", Vector3(40, 0, 0))
	var lamp_e := _entity("res://data/decor/objects/street_lamp_01.tres", Vector3(80, 0, 0))
	await get_tree().process_frame
	await get_tree().process_frame
	var rail := (pm.get_comp(C_PowerSource) as C_PowerSource)._terms[0] as PowerTerminal
	var bus := (bp.get_comp(C_BusSource) as C_BusSource)
	var bus_t := bus.term(&"t1")
	var label := rail.output_label
	check("есть вывод рельсов с меткой и вывод шины", label > 0 and bus_t != null, str(label))
	check("правила: Реалистичная, защита включена", PGM.rules.connect_policy == DCSRules.ConnectPolicy.FREE and PGM.mix_protection_active())

	print("== 1. M1: вывод рельсов и вывод шины одним проводом")
	var out := PGM.get_output(label)
	check("до провода ничего не отключено", not out.tripped and not bus.output_tripped(0))
	var w := _wire(rail, bus_t)
	PGM._solve_wiring()
	check("смешанный остров с M1", PGM.mix_by_island.size() == 1 and (PGM.mix_by_island.values()[0]["cases"] as Array).has(WireMix.Case.M1))
	check("вывод рельсов отключён защитой mix", out.tripped and out.trip_reason == "mix", out.trip_reason)
	check("вывод шины отключён", bus.output_tripped(0))
	check("состояние вывода называет смешение сетей", out.state_text().contains("смешение"), out.state_text())
	PGM.reset_output(label)
	check("сброс игроком вывод рельсов не возвращает, пока провод есть", out.tripped and out.trip_reason == "mix")
	bus.reset_trip(0)
	PGM._retrip_mix()
	check("сброс вывода шины тоже: снова отключён", bus.output_tripped(0))
	check("автосброс при MANUAL не снимает (смешение есть)", PGM.mix_nets.has(label))

	print("== 2. Провод снят: вывод возвращается сам")
	w.queue_free()
	await get_tree().process_frame
	PGM._solve_wiring()
	check("вывод рельсов вернулся", not out.tripped and out.trip_reason == "" and PGM.mix_nets.is_empty())
	check("вывод шины вернулся", not bus.output_tripped(0))

	print("== 3. Защита «Нет»: только показ")
	var r := DCSPresets.make(DCSPresets.REALISTIC)
	r.short_protection = DCSRules.ShortProtection.NONE
	PGM.apply_rules(r)
	var w2 := _wire(rail, bus_t)
	PGM._solve_wiring()
	check("смешение показано", PGM.mix_by_island.size() == 1)
	check("защита не включалась: выводы не отключены", not PGM.mix_protection_active() and not out.tripped and not bus.output_tripped(0))
	w2.queue_free()
	await get_tree().process_frame
	PGM.apply_preset(DCSPresets.REALISTIC)

	print("== 4. «Стандарт»: такой провод недопустим")
	var w3 := _wire(rail, bus_t)
	PGM.apply_preset(DCSPresets.STANDARD)
	PGM._solve_wiring()
	check("смешения нет, выводы не отключены", PGM.mix_by_island.is_empty() and not out.tripped and not bus.output_tripped(0))
	PGM.apply_preset(DCSPresets.REALISTIC)
	check("возврат «Реалистичной»: провод снова смешивает и отключает", out.tripped and out.trip_reason == "mix")
	PGM.apply_preset(DCSPresets.STANDARD)
	check("смена на «Стандарт»: отключённое нами возвращается", not out.tripped and not bus.output_tripped(0))
	w3.queue_free()
	await get_tree().process_frame
	PGM.apply_preset(DCSPresets.REALISTIC)

	print("== 5. M2: потребитель чужой сети")
	var lamp := lamp_e.get_comp(C_BusTerminal) as C_BusTerminal   # клемма шины фонаря
	var w4 := _wire(rail, lamp.terminal)
	PGM._solve_wiring()
	check("фонарь с шиной на выводе рельсов: смешанный остров M2", PGM.mix_by_island.size() == 1 and (PGM.mix_by_island.values()[0]["cases"] as Array).has(WireMix.Case.M2))
	check("у потребителя причина «чужая сеть»", lamp.terminal.mix_reason == "чужая сеть", lamp.terminal.mix_reason)
	var lines := lamp.get_hover_lines()
	check("строка подсказки о том, что не питается", lines.size() == 1 and String(lines[0]["text"]).contains("чужая сеть"))
	check("источник при M2 не отключается", not out.tripped)
	w4.queue_free()
	await get_tree().process_frame
	PGM._solve_wiring()
	check("провод снят: причина у потребителя пропала", lamp.terminal.mix_reason == "" and lamp.get_hover_lines().is_empty())
	PGM.apply_preset(DCSPresets.STANDARD)
	print("ИТОГ: ", "OK" if _bad == 0 else "ОШИБОК %d" % _bad)
