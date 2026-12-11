extends Node

# XX claude-wire W9e (новый файл)
## ATTN_23 W9e: выбор рамкой в Operate и опция «Клеммы». Запуск: открыть tests/operate_group_test.tscn и нажать F6.
## Результат в Output: во всех строках OK, в конце ИТОГ: OK.
## Проверяет: в Operate рамка берёт блоки и провода (ключи block, wire), не берёт траки и поезда; фильтр по ключам; скрытое видом Operate
## (LYM.wiring_active) рамка не берёт; провод попадает в рамку по точкам ломаной, а не по нулю мира; в Build блоки рамкой не берутся;
## опция «Клеммы» (PGM.set_terminals_visible) прячет клеммы клипа, дома и фонаря, клеммы прибора (предохранитель) остаются.

var _bad := 0


func check(label: String, cond: bool, detail: String = "") -> void:
	if not cond:
		_bad += 1
	print("  %s %s %s" % ["OK " if cond else "ОШИБКА", label, detail])


func _entity(root: Node3D, category: StringName, pos: Vector3, selectable := true) -> Entity:
	var s := EntitySetting.new()
	s.key = StringName("og_test_" + String(category))
	s.category = category
	s.components.append(IdentitySetting.new())
	if selectable:
		s.components.append(SelectableSetting.new())
	var f := EntityFactory.new()
	var e := f.create_from_setting(s)
	f.free()
	root.add_child(e)
	e.global_position = pos
	return e


func _real_entity(path: String, pos: Vector3) -> Entity:
	var f := EntityFactory.new()
	var e := f.create_from_setting(load(path) as EntitySetting)
	f.free()
	add_child(e)
	e.global_position = pos
	return e


func _ready() -> void:
	var mode_was: StringName = Global.current_mode
	var root := Node3D.new()
	add_child(root)
	var cam := Camera3D.new()
	add_child(cam)
	cam.global_position = Vector3(100, 50, 0)
	cam.look_at(Vector3(100, 0, 0), Vector3.FORWARD)
	cam.current = true
	await get_tree().process_frame
	var full := Rect2(Vector2.ZERO, get_viewport().get_visible_rect().size)

	var block := _entity(root, &"dc_controller", Vector3(100, 0, 5))
	var track := _entity(root, &"track", Vector3(100, 0, -5))
	var train := _entity(root, &"train", Vector3(95, 0, 0))
	var wire_in := C_Wire.create_wire(root, null, null, PackedVector3Array([Vector3(90, 0.2, 10), Vector3(110, 0.2, 10)]))
	var wire_off := C_Wire.create_wire(root, null, null, PackedVector3Array([Vector3(-300, 0.2, 10), Vector3(-280, 0.2, 10)]))
	var ghost := _entity(root, &"dc_controller", Vector3(102, 0, 5))
	ghost.add_component(C_Ghost.new())
	var group := GroupSelection.new()

	print("### operate_group_test")
	print("== 1. Ключи группы")
	Global.current_mode = &"operate"
	check("блок в Operate: ключ block", GroupSelection.key_of(block) == &"block")
	check("провод в Operate: ключ wire", GroupSelection.key_of(wire_in) == &"wire")
	check("трак в Operate: ключ track", GroupSelection.key_of(track) == &"track")
	check("рамка Operate берёт block и wire", GroupSelection.categories_for_mode(&"operate") == ([&"block", &"wire"] as Array[StringName]))
	check("у ключей есть подписи", GroupSelection.LABELS.has(&"block") and GroupSelection.LABELS.has(&"wire") and group.enabled.has(&"block") and group.enabled.has(&"wire"))

	print("== 2. Рамка в Operate")
	group.select_in_rect(full, root, cam)
	check("в группе блок и видимый провод, траки, поезда, призрак и провод вне экрана нет",
			group.members.has(block) and group.members.has(wire_in) and group.members.size() == 2 and not group.candidates.has(wire_off),
			str(group.members.size()))
	var counts := group.counts()
	check("сводка: 1 блок и 1 провод", counts.get(&"block", 0) == 1 and counts.get(&"wire", 0) == 1)
	check("члены помечены фиолетовым контуром", block.has_comp(C_MultiSelected) and wire_in.has_comp(C_MultiSelected))
	group.set_category_enabled(&"wire", false)
	check("фильтр: без проводов остаётся блок", group.members == ([block] as Array[Entity]) and not wire_in.has_comp(C_MultiSelected))
	group.set_category_enabled(&"wire", true)
	check("фильтр снят: снова оба", group.members.size() == 2)
	var taken := group.take_members()
	check("take_members отдаёт обоих и снимает группу", taken.size() == 2 and group.members.is_empty() and group.candidates.is_empty() and not block.has_comp(C_MultiSelected))

	print("== 3. Скрытое видом Operate")
	LYM.wiring_active = true
	block.visible = false
	group.select_in_rect(full, root, cam)
	check("скрытый блок рамка не берёт, видимый провод берёт", not group.members.has(block) and group.members.has(wire_in))
	block.visible = true
	LYM.wiring_active = false
	group.clear()

	print("== 4. Build")
	Global.current_mode = &"build"
	check("в Build блок это dc_controller, не block", GroupSelection.key_of(block) == &"dc_controller")
	group.select_in_rect(full, root, cam)
	check("рамка Build берёт трак и поезд, не берёт блок и провод", group.members.has(track) and group.members.has(train) and not group.members.has(block) and not group.members.has(wire_in))
	group.clear()
	Global.current_mode = mode_was

	print("== 5. Опция «Клеммы»")
	var host := _entity(root, &"track", Vector3(100, 0, 0))
	var t_clip := PowerTerminal.create(host, host, PowerTerminal.Kind.TRACK, PowerTerminal.Role.SINK, &"clip", Vector3(1, 0, 0))
	var house := _entity(root, &"building", Vector3(98, 0, 0))
	var t_house := PowerTerminal.create(house, house, PowerTerminal.Kind.ACCESSORY, PowerTerminal.Role.SINK, &"bus", Vector3.ZERO)
	var fuse_e := _real_entity("res://data/power/objects/fuse_01.tres", Vector3(96, 0, 0))
	var t_dev := fuse_e.get_comp(C_PowerDevice).term(&"in") as PowerTerminal
	await get_tree().process_frame
	check("по умолчанию клеммы показаны", PGM.terminals_visible and t_clip.is_shown() and t_house.is_shown() and t_dev.is_shown())
	PGM.set_terminals_visible(false)
	check("опция выключена: клемма клипа на траке скрыта", not t_clip.is_shown() and not (t_clip.get_child(1) as MeshInstance3D).visible)
	check("опция выключена: клемма дома скрыта", not t_house.is_shown() and not (t_house.get_child(1) as MeshInstance3D).visible)
	check("опция выключена: клемма прибора остаётся", t_dev.is_shown() and (t_dev.get_child(1) as MeshInstance3D).visible)
	var late := PowerTerminal.create(house, house, PowerTerminal.Kind.ACCESSORY, PowerTerminal.Role.SINK, &"bus2", Vector3(2, 0, 0))
	await get_tree().process_frame
	check("новая клемма потребителя при выключенной опции скрыта", not (late.get_child(1) as MeshInstance3D).visible)
	PGM.set_terminals_visible(true)
	check("опция включена: все показаны", t_clip.is_shown() and (t_clip.get_child(1) as MeshInstance3D).visible and (late.get_child(1) as MeshInstance3D).visible)

	print("ИТОГ: ", "OK" if _bad == 0 else "ОШИБОК %d" % _bad)
