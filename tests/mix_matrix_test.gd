extends Node

# XX claude-wire W10f (новый файл)
## ATTN_23 W10f: сводная матрица смешения сетей, случаи M1, M2, M5, M6 × политики ISOLATE и PHYSICAL (§23.12.3).
## Запуск: открыть tests/mix_matrix_test.tscn и нажать F6. Результат в Output: во всех строках OK, в конце ИТОГ: OK.
## M3 (вывод шины и клип рельсов) и M4 (клемма дорог) в матрице не проверяются: по D-2 они в обеих политиках дают «чужая сеть», это видно в игре.
## Заодно: политика переживает сейв партии и приходит в «Реалистичную» только при выборе пользователя.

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


func _drop(w: Entity) -> void:
	w.queue_free()
	await get_tree().process_frame
	PGM._solve_wiring()


func _ready() -> void:
	print("### mix_matrix_test")
	PGM.apply_preset(DCSPresets.REALISTIC)
	var pm := _entity("res://ui/dc_controllers/objects/dc_3d_1.tres", Vector3(0, 0, 0))
	var pm2 := _entity("res://ui/dc_controllers/objects/dc_3d_2.tres", Vector3(0, 0, 30))
	var bp := _entity("res://data/power/objects/bus_box_01.tres", Vector3(40, 0, 0))
	var lamp_e := _entity("res://data/decor/objects/street_lamp_01.tres", Vector3(80, 0, 0))
	await get_tree().process_frame
	await get_tree().process_frame
	var ps := pm.get_comp(C_PowerSource) as C_PowerSource
	var rail := ps._terms[0] as PowerTerminal
	var ps2 := pm2.get_comp(C_PowerSource) as C_PowerSource
	var bus := bp.get_comp(C_BusSource) as C_BusSource
	var bus_a := bus.term(&"t1")
	var bus_b := bus.term(&"t2")
	var lamp := lamp_e.get_comp(C_BusTerminal) as C_BusTerminal
	var out := PGM.get_output(rail.output_label)
	if not bus.output_on(0):
		bus.press_output(0)

	for policy in [DCSRules.MixPolicy.ISOLATE, DCSRules.MixPolicy.PHYSICAL]:
		var physical: bool = policy == DCSRules.MixPolicy.PHYSICAL
		print("== Политика %s" % ("PHYSICAL" if physical else "ISOLATE"))
		PGM.set_option(&"mix_policy", int(policy))
		PGM.set_command(rail.output_label, 50, ps.source)

		var w1 := _wire(rail, bus_a)
		PGM._solve_wiring()
		check("M1: вывод рельсов (7 В) против шины (12 В): рельсы отключены защитой", out.tripped and out.trip_reason == "mix")
		check("M1: вывод шины %s" % ("отключён (ISOLATE отключает оба)" if not physical else "держит узел"), bus.output_tripped(0) != physical)
		await _drop(w1)
		check("M1: провод снят, всё вернулось", not out.tripped and not bus.output_tripped(0))

		var w2 := _wire(rail, lamp.terminal)
		PGM._solve_wiring()
		check("M2: потребитель шины на выводе рельсов %s" % ("работает" if physical else "не питается"), lamp.powered() == physical and (lamp.terminal.mix_reason == "") == physical)
		check("M2: источник не отключается", not out.tripped)
		await _drop(w2)

		var w5 := _wire(ps2._terms[0], ps2._terms[1])
		PGM._solve_wiring()
		check("M5: два вывода рельсов одного пульта: не смешение", PGM.mix_by_island.is_empty())
		await _drop(w5)

		var w6 := _wire(bus_a, bus_b)
		PGM._solve_wiring()
		check("M6: два вывода шины (перемычка): не смешение, ничего не отключено", PGM.mix_by_island.is_empty() and not bus.output_tripped(0) and not bus.output_tripped(1))
		await _drop(w6)

	print("== Сейв партии")
	PGM.set_option(&"mix_policy", int(DCSRules.MixPolicy.PHYSICAL))
	var saved := PGM.save_state()
	PGM.apply_preset(DCSPresets.STANDARD)
	check("«Стандарт»: PHYSICAL не действует", not PGM.mix_physical())
	PGM.load_state(saved)
	check("после загрузки политика PHYSICAL на месте", PGM.rules.mix_policy == DCSRules.MixPolicy.PHYSICAL and PGM.mix_physical())
	PGM.apply_preset(DCSPresets.STANDARD)
	print("ИТОГ: ", "OK" if _bad == 0 else "ОШИБОК %d" % _bad)
