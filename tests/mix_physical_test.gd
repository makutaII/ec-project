extends Node

# XX claude-wire W10d (новый файл)
## ATTN_23 W10d: политика смешения «предсказуемое поведение» (PHYSICAL) в «Реалистичной». Запуск: открыть tests/mix_physical_test.tscn и нажать F6.
## Результат в Output: во всех строках OK, в конце ИТОГ: OK.
## Проверяет: потребитель шины на выводе рельсов (M2) работает по модулю напряжения и видит обратную полярность, при ISOLATE по-прежнему «чужая сеть»;
## вывод рельсов и вывод шины на одном узле (M1): слабый отключается защитой mix, сильный держит узел, равные при одной полярности не
## отключаются, равные при противоположной (КЗ) отключаются оба; при защите «Нет» только показ (D-3); политика переживает сейв правил.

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
	print("### mix_physical_test")
	PGM.apply_preset(DCSPresets.REALISTIC)
	PGM.set_option(&"mix_policy", int(DCSRules.MixPolicy.PHYSICAL))
	var pm := _entity("res://ui/dc_controllers/objects/dc_3d_1.tres", Vector3(0, 0, 0))
	var bp := _entity("res://data/power/objects/bus_box_01.tres", Vector3(40, 0, 0))
	var lamp_e := _entity("res://data/decor/objects/street_lamp_01.tres", Vector3(80, 0, 0))
	await get_tree().process_frame
	await get_tree().process_frame
	var ps := pm.get_comp(C_PowerSource) as C_PowerSource
	var rail := ps._terms[0] as PowerTerminal
	var bus := bp.get_comp(C_BusSource) as C_BusSource
	var bus_t := bus.term(&"t1")
	var lamp := lamp_e.get_comp(C_BusTerminal) as C_BusTerminal
	var label := rail.output_label
	var out := PGM.get_output(label)
	if not bus.output_on(0):
		bus.press_output(0)
	check("правила: Реалистичная, политика PHYSICAL", PGM.rules.connect_policy == DCSRules.ConnectPolicy.FREE and PGM.mix_physical())
	check("вывод шины включён", bus.output_on(0) and bus.mains_ok())

	print("== 1. M2: потребитель шины на выводе рельсов")
	var w := _wire(rail, lamp.terminal)
	PGM.set_command(label, 60, ps.source)
	PGM._solve_wiring()
	check("смешение M2 показано", PGM.mix_by_island.size() == 1 and (PGM.mix_by_island.values()[0]["cases"] as Array).has(WireMix.Case.M2))
	check("причины «чужая сеть» нет", lamp.terminal.mix_reason == "", lamp.terminal.mix_reason)
	check("потребитель получает напряжение по команде (60 % от 14 В)", absf(lamp.volts() - 8.4) < 0.05, str(lamp.volts()))
	check("потребитель работает, полярность верна", lamp.powered() and not lamp.flipped())
	PGM.set_command(label, -60, ps.source)
	check("обратная команда: тот же модуль, полярность перевёрнута", absf(lamp.volts() - 8.4) < 0.05 and lamp.flipped(), "%f %s" % [lamp.volts(), lamp.flipped()])
	PGM.set_command(label, 0, ps.source)
	check("команда 0: напряжения нет, потребитель не работает", lamp.volts() == 0.0 and not lamp.powered() and lamp.state() == &"dead")
	check("источник при M2 не отключается", not out.tripped)

	print("== 2. M2 при ISOLATE: прежнее поведение")
	PGM.set_option(&"mix_policy", int(DCSRules.MixPolicy.ISOLATE))
	PGM.set_command(label, 60, ps.source)
	PGM._solve_wiring()
	check("политика ISOLATE: причина «чужая сеть», потребитель не питается", lamp.terminal.mix_reason == "чужая сеть" and not lamp.is_fed() and not lamp.powered())
	PGM.set_option(&"mix_policy", int(DCSRules.MixPolicy.PHYSICAL))
	w.queue_free()
	await get_tree().process_frame
	PGM._solve_wiring()

	print("== 3. M1: вывод рельсов и вывод шины одним проводом")
	var w1 := _wire(rail, bus_t)
	PGM.set_command(label, 50, ps.source)
	PGM._solve_wiring()
	check("смешанный остров с M1", PGM.mix_by_island.size() == 1 and (PGM.mix_by_island.values()[0]["cases"] as Array).has(WireMix.Case.M1))
	check("50 % (7 В) слабее шины (12 В): отключается вывод рельсов", out.tripped and out.trip_reason == "mix", out.trip_reason)
	check("вывод шины держит узел", not bus.output_tripped(0))
	PGM.set_command(label, 100, ps.source)
	PGM._solve_wiring()
	check("100 % (14 В) сильнее шины: вывод рельсов вернулся, отключается вывод шины", not out.tripped and bus.output_tripped(0))
	PGM.set_command(label, 86, ps.source)
	PGM._solve_wiring()
	check("86 % (12 В) как у шины, полярность одна: тока нет, никто не отключён", not out.tripped and not bus.output_tripped(0), "%s %s" % [out.tripped, bus.output_tripped(0)])
	PGM.set_command(label, -86, ps.source)
	PGM._solve_wiring()
	check("модуль равен, полярность противоположная: КЗ, отключены оба", out.tripped and bus.output_tripped(0))
	PGM.set_command(label, 100, ps.source)
	PGM._solve_wiring()
	check("снова сильнее шины: вывод рельсов жив", not out.tripped and bus.output_tripped(0))
	w1.queue_free()
	await get_tree().process_frame
	PGM._solve_wiring()
	check("провод снят: оба возвращаются сами", not out.tripped and not bus.output_tripped(0) and PGM.mix_nets.is_empty())

	print("== 4. Выключенный вывод шины ни с кем не спорит")
	bus.press_output(0)
	var w2 := _wire(rail, bus_t)
	PGM.set_command(label, 50, ps.source)
	PGM._solve_wiring()
	check("вывод шины выключен: смешение показано, но ничего не отключено", PGM.mix_by_island.size() == 1 and not out.tripped and not bus.output_tripped(0))
	bus.press_output(0)
	w2.queue_free()
	await get_tree().process_frame
	PGM._solve_wiring()

	print("== 5. Защита «Нет»: только показ")
	var r := DCSPresets.make(DCSPresets.REALISTIC)
	r.mix_policy = DCSRules.MixPolicy.PHYSICAL
	r.short_protection = DCSRules.ShortProtection.NONE
	PGM.apply_rules(r)
	var w3 := _wire(rail, bus_t)
	PGM._solve_wiring()
	check("смешение показано, защита не включалась", PGM.mix_by_island.size() == 1 and not PGM.mix_protection_active() and not out.tripped and not bus.output_tripped(0))
	w3.queue_free()
	await get_tree().process_frame
	PGM.apply_preset(DCSPresets.REALISTIC)

	print("== 6. Правила: сейв и пресеты")
	PGM.set_option(&"mix_policy", int(DCSRules.MixPolicy.PHYSICAL))
	var back := DCSRules.from_dict(PGM.rules.to_dict())
	check("политика переживает круг to_dict и from_dict", back.mix_policy == DCSRules.MixPolicy.PHYSICAL)
	check("лишнее значение из сейва приводится к допустимому", DCSRules.from_dict({"mix_policy": 9}).mix_policy == DCSRules.MixPolicy.PHYSICAL)
	PGM.apply_preset(DCSPresets.STANDARD)
	check("«Стандарт»: политика ISOLATE, PHYSICAL не действует", PGM.rules.mix_policy == DCSRules.MixPolicy.ISOLATE and not PGM.mix_physical())
	PGM.apply_preset(DCSPresets.REALISTIC)
	check("«Реалистичная» по умолчанию ISOLATE (D-1)", PGM.rules.mix_policy == DCSRules.MixPolicy.ISOLATE)
	PGM.apply_preset(DCSPresets.STANDARD)
	print("ИТОГ: ", "OK" if _bad == 0 else "ОШИБОК %d" % _bad)
