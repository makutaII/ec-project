extends Node

# XX claude-wire W3 (новый файл)
## ATTN_23 W3, W4, W9c: вид Operate (плита, сети, схема). Запуск: открыть tests/wiring_view_test.tscn и нажать F6.
## Результат в Output: во всех строках OK, в конце ИТОГ: OK.
## Проверяет: плиту (LYM.set_plate_visible скрывает меш, коллизия ground остаётся, новая секция при скрытой плите скрыта,
## LYM.reset возвращает плиту); WiringView (сети траки, шина, дороги прячут потребителей, провода и источники своей сети независимо;
## «Схема» прячет всё неподключаемое и рельеф TGM; выход из Operate возвращает всё; чужая невидимость не ломается).

var _bad := 0


func check(label: String, cond: bool, detail: String = "") -> void:
	if not cond:
		_bad += 1
	print("  %s %s %s" % ["OK " if cond else "ОШИБКА", label, detail])


func _section(pos: Vector2) -> Entity:
	var f := EntityFactory.new()
	var e := f.create_from_setting(load("res://data/table/objects/sec_100x100.tres") as EntitySetting)
	f.free()
	e.position = Vector3(pos.x, 0.0, pos.y)
	add_child(e)
	return e


## Пробная сущность только с паспортом нужной категории
func _dummy(root: Node3D, category: StringName) -> Entity:
	var s := EntitySetting.new()
	s.key = StringName("wv_test_" + String(category))
	s.category = category
	s.components.append(IdentitySetting.new())
	var f := EntityFactory.new()
	var e := f.create_from_setting(s)
	f.free()
	root.add_child(e)
	return e


func _tag_ids(p: EntityCatalogProvider, cat: StringName) -> Array:
	var ids := []
	for t in p.get_tags(cat):
		ids.append(t["id"])
	return ids


func _ready() -> void:
	print("== 1. Плита стола")
	if Global.fast_debug:
		print("  пропуск: Global.fast_debug = true, секции не создаются")
	else:
		LYM.reset()
		var a := _section(Vector2.ZERO)
		await get_tree().physics_frame
		var ca := a.get_comp(C_TableSection) as C_TableSection
		check("плита видна по умолчанию", LYM.plate_visible and ca.mesh_node.visible)
		LYM.set_plate_visible(false)
		check("плита скрыта: меш не виден", not ca.mesh_node.visible)
		check("коллизия ground осталась", (ca.body.collision_layer & Global.active_layers(['ground'])) != 0 and ca.body.get_child_count() > 0)
		var b := _section(Vector2(100, 0))
		await get_tree().physics_frame
		check("новая секция при скрытой плите тоже скрыта", not (b.get_comp(C_TableSection) as C_TableSection).mesh_node.visible)
		LYM.set_plate_visible(true)
		check("плита показана: обе секции видны", ca.mesh_node.visible and (b.get_comp(C_TableSection) as C_TableSection).mesh_node.visible)
		LYM.set_plate_visible(false)
		LYM.reset()
		check("LYM.reset возвращает плиту", LYM.plate_visible)

	print("== 2. WiringView: сети траки, шина, дороги и «Схема»")
	var root := Node3D.new()
	add_child(root)
	var train := _dummy(root, &"train")
	var house := _dummy(root, &"building")
	var decor := _dummy(root, &"decor")
	var terrain := _dummy(root, &"terrain")
	var track := _dummy(root, &"track")
	var road := _dummy(root, &"road")
	var block := _dummy(root, &"dc_controller")
	var bus_house := _dummy(root, &"building")
	PowerTerminal.create(bus_house, bus_house, PowerTerminal.Kind.ACCESSORY, PowerTerminal.Role.SINK, &"bus", Vector3.ZERO)
	var bus_pult := _dummy(root, &"dc_controller")
	PowerTerminal.create(bus_pult, bus_pult, PowerTerminal.Kind.ACCESSORY, PowerTerminal.Role.SRC, &"out_1", Vector3.ZERO)
	var rail_pult := _dummy(root, &"dc_controller")
	PowerTerminal.create(rail_pult, rail_pult, PowerTerminal.Kind.TRACK, PowerTerminal.Role.SRC, &"out_1", Vector3.ZERO)
	var road_ctrl := _dummy(root, &"dc_controller")
	PowerTerminal.create(road_ctrl, road_ctrl, PowerTerminal.Kind.ROAD, PowerTerminal.Role.SRC, &"road", Vector3.ZERO)
	var mixed := _dummy(root, &"dc_controller")
	PowerTerminal.create(mixed, mixed, PowerTerminal.Kind.TRACK, PowerTerminal.Role.SRC, &"a", Vector3.ZERO)
	PowerTerminal.create(mixed, mixed, PowerTerminal.Kind.ACCESSORY, PowerTerminal.Role.SRC, &"b", Vector3.ZERO)
	var other_hidden := _dummy(root, &"building")
	other_hidden.visible = false   # скрыт кем-то другим: вид его не трогает
	var wv := WiringView.new()
	wv.entities_root = root
	add_child(wv)
	var everyone := [train, house, decor, terrain, track, road, block, bus_house, bus_pult, rail_pult, road_ctrl, mixed]
	check("по умолчанию всё показано, схема выключена", not wv.scheme and wv.is_all_shown() and not LYM.wiring_active)
	wv.on_mode_changed(&"operate")
	check("смена режима на Operate ничего не меняет", everyone.all(func(e: Entity) -> bool: return e.visible))

	wv.set_net_shown(WiringView.Net.BUS, false)
	check("шина выключена: потребитель, пульт шины скрыты, LYM.wiring_active", not bus_house.visible and not bus_pult.visible and LYM.wiring_active)
	check("шина выключена: рельсы, дорога, поезд, здание без клеммы остаются", track.visible and road.visible and train.visible and house.visible and rail_pult.visible and road_ctrl.visible)
	check("сущность с клеммами двух сетей остаётся, пока включена одна", mixed.visible)
	wv.set_net_shown(WiringView.Net.TRACK, false)
	check("траки выключены: рельсы, поезд, пульт рельсов скрыты", not track.visible and not train.visible and not rail_pult.visible)
	check("траки выключены: сущность с двумя выключенными сетями скрыта", not mixed.visible)
	check("траки выключены: дорога и контроллер дорог остаются", road.visible and road_ctrl.visible and block.visible)
	wv.set_net_shown(WiringView.Net.ROAD, false)
	check("дороги выключены: дорога и контроллер дорог скрыты", not road.visible and not road_ctrl.visible)
	check("блок без клемм сетями не прячется", block.visible)
	wv.set_net_shown(WiringView.Net.TRACK, true)
	check("траки включены снова: рельсы, поезд, пульт и смешанный видны", track.visible and train.visible and rail_pult.visible and mixed.visible)
	check("шина и дороги остаются выключенными", not bus_house.visible and not road.visible)
	wv.set_net_shown(WiringView.Net.BUS, true)
	wv.set_net_shown(WiringView.Net.ROAD, true)
	check("все сети включены: всё видно, кроме скрытого другими", everyone.all(func(e: Entity) -> bool: return e.visible) and not other_hidden.visible)
	check("вид по умолчанию: LYM.wiring_active снят", not LYM.wiring_active)

	wv.set_scheme(true)
	check("схема: поезд, здание без клеммы, декор, рельеф скрыты", not train.visible and not house.visible and not decor.visible and not terrain.visible)
	check("схема: рельсы, дорога, блоки и дом с клеммой шины остаются", track.visible and road.visible and block.visible and bus_house.visible and bus_pult.visible and road_ctrl.visible)
	check("схема: чужая невидимость осталась", not other_hidden.visible)
	check("схема: узлы рельефа TGM скрыты", not TGM.field_view.visible and not TGM.skin.visible)
	wv.set_net_shown(WiringView.Net.BUS, false)
	check("схема и шина выключена: дом с клеммой шины скрыт", not bus_house.visible and not house.visible)
	wv.set_net_shown(WiringView.Net.BUS, true)
	check("шина включена: дом с клеммой снова виден, схема держит остальное", bus_house.visible and not house.visible and not train.visible)
	var late := _dummy(root, &"decor")   # новая сущность при включённой схеме прячется
	await get_tree().process_frame
	await get_tree().process_frame
	check("новая сущность при схеме спрятана", not late.visible)
	wv.set_scheme(false)
	check("схема выключена: всё видно, рельеф возвращён", everyone.all(func(e: Entity) -> bool: return e.visible) and late.visible and TGM.field_view.visible and TGM.skin.visible)
	check("чужая невидимость осталась", not other_hidden.visible)
	check("метки убраны", not train.has_meta(WiringView.META_PREV))

	LYM.set_plate_visible(false)
	check("плита скрыта: вид не по умолчанию", LYM.wiring_active)
	LYM.set_plate_visible(true)
	check("плита показана: вид по умолчанию", not LYM.wiring_active)

	wv.set_scheme(true)
	wv.set_net_shown(WiringView.Net.ROAD, false)
	LYM.set_plate_visible(false)
	wv.on_mode_changed(&"build")
	check("выход из Operate сбрасывает вид", not wv.scheme and wv.is_all_shown() and LYM.plate_visible and not LYM.wiring_active)
	check("выход из Operate: всё как было", everyone.all(func(e: Entity) -> bool: return e.visible) and TGM.field_view.visible)
	check("выход из Operate: чужая невидимость осталась", not other_hidden.visible)
	print("ИТОГ: ", "OK" if _bad == 0 else "ОШИБОК %d" % _bad)
