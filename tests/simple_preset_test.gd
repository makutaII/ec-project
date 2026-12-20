extends Node

# XX claude-wire W10s (новый файл)
## ATTN_23 W10s: пресет «Простая» без проводки (решение D-10, вариант а). Запуск: открыть tests/simple_preset_test.tscn и нажать F6.
## Результат в Output: во всех строках OK, в конце ИТОГ: OK.
## Проверяет: правила пресетов и сейва; в «Простой» провода ничего не проводят и не показывают смешение, клеммы скрыты, провод не ловится мышью;
## физическая проводка там не обязательна даже в пользовательских правилах; при возврате проводки всё возвращается.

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
	print("### simple_preset_test")
	print("== 1. Правила")
	var simple := DCSPresets.make(DCSPresets.SIMPLE)
	check("«Простая»: проводки нет", not simple.wiring_enabled)
	check("«Стандарт» и «Реалистичная»: проводка есть", DCSPresets.make(DCSPresets.STANDARD).wiring_enabled and DCSPresets.make(DCSPresets.REALISTIC).wiring_enabled)
	check("набор правил опознаётся как «Простая»", DCSPresets.identify(DCSRules.from_dict(simple.to_dict())) == DCSPresets.SIMPLE)
	var custom := DCSRules.from_dict(simple.to_dict())
	custom.wiring_enabled = true
	check("«Простая» с включённой проводкой уже пользовательская", DCSPresets.identify(custom) == DCSPresets.CUSTOM)
	check("сейв без поля: «Простая» без проводки, «Реалистичная» с проводкой", not DCSRules.from_dict({"preset": "simple"}).wiring_enabled and DCSRules.from_dict({"preset": "realistic"}).wiring_enabled and DCSRules.from_dict({"preset": "standard"}).wiring_enabled)

	print("== 2. Провод до смены правил")
	PGM.apply_preset(DCSPresets.REALISTIC)
	var pm := _entity("res://ui/dc_controllers/objects/dc_3d_1.tres", Vector3(0, 0, 0))
	var lamp_e := _entity("res://data/decor/objects/street_lamp_01.tres", Vector3(80, 0, 0))
	await get_tree().process_frame
	await get_tree().process_frame
	var ps := pm.get_comp(C_PowerSource) as C_PowerSource
	var rail := ps._terms[0] as PowerTerminal
	var lamp := lamp_e.get_comp(C_BusTerminal) as C_BusTerminal
	var w := _wire(rail, lamp.terminal)
	var cw := w.get_comp(C_Wire) as C_Wire
	PGM._solve_wiring()
	check("«Реалистичная»: смешение показано, клеммы видны, провод ловится мышью", PGM.mix_by_island.size() == 1 and rail.is_shown() and cw._area.collision_layer != 0)

	print("== 3. «Простая»")
	PGM.apply_preset(DCSPresets.SIMPLE)
	PGM._solve_wiring()
	check("проводки нет: правило выключено, физическая проводка не обязательна", not PGM.wiring_enabled and not PGM.wiring_required)
	check("провод ничего не проводит: островов и смешения нет", PGM.mix_by_island.is_empty())
	check("клеммы пульта и потребителя скрыты", not rail.is_shown() and not lamp.terminal.is_shown())
	check("провод не ловится мышью (область и концы)", cw._area.collision_layer == 0 and cw.end_handles().all(func(h: WireEnd) -> bool: return h.collision_layer == 0))
	var custom_rules := DCSPresets.make(DCSPresets.SIMPLE)
	custom_rules.wiring_required = true
	PGM.apply_rules(custom_rules)
	check("даже при wiring_required в правилах без проводки физическая не обязательна", not PGM.wiring_required)

	print("== 4. Проводка возвращается")
	PGM.apply_preset(DCSPresets.REALISTIC)
	PGM._solve_wiring()
	check("провод снова проводит и показывает смешение", PGM.wiring_enabled and PGM.mix_by_island.size() == 1)
	check("клеммы видны, провод ловится мышью", rail.is_shown() and cw._area.collision_layer != 0 and cw.end_handles().all(func(h: WireEnd) -> bool: return h.collision_layer != 0))

	print("== 5. Сейв партии")
	PGM.apply_preset(DCSPresets.SIMPLE)
	var saved := PGM.save_state()
	PGM.apply_preset(DCSPresets.STANDARD)
	check("«Стандарт»: проводка есть", PGM.wiring_enabled)
	PGM.load_state(saved)
	check("после загрузки «Простая» без проводки", PGM.rules.preset == DCSPresets.SIMPLE and not PGM.wiring_enabled)
	PGM.apply_preset(DCSPresets.STANDARD)
	print("ИТОГ: ", "OK" if _bad == 0 else "ОШИБОК %d" % _bad)
