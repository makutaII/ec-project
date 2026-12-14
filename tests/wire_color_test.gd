extends Node3D

# XX claude-wire W9b (новый файл)
## ATTN_23 W9b: цвет провода и цвет клемм. Запуск: открыть tests/wire_color_test.tscn и нажать F6.
## Результат в Output: во всех строках OK, в конце ИТОГ: OK.
## Проверяет: палитры изоляции жил, автоматический синий провод шины, выбор цвета (инфопанель), сейв цвета, смену цвета при смене вида клемм,
## цвета клемм: вход устройства зелёный, шина синяя, рельсы красные и чёрные, подсветка при наведении.

var _bad := 0


func check(label: String, cond: bool, detail: String = "") -> void:
	if not cond:
		_bad += 1
	print("  %s %s %s" % ["OK " if cond else "ОШИБКА", label, detail])


func _term(role: PowerTerminal.Role, kind: PowerTerminal.Kind, pos := Vector3.ZERO, polarity := 1) -> PowerTerminal:
	return PowerTerminal.create(self, null, kind, role, &"x", pos, polarity)


func _col(t: PowerTerminal) -> Color:
	return (t._mesh.material_override as StandardMaterial3D).albedo_color


func _is_green(c: Color) -> bool:
	return c.g > 0.7 and c.r < 0.3 and c.b < 0.4


func _is_blue(c: Color) -> bool:
	return c.b > 0.9 and c.r < 0.3


func _wire(a: PowerTerminal, b: PowerTerminal) -> C_Wire:
	var e := C_Wire.create_wire(self, a, b, PackedVector3Array([Vector3(a.position.x, 0.2, 0), Vector3(b.position.x, 0.2, 0)]))
	return e.get_comp(C_Wire) as C_Wire if e != null else null


func _ready() -> void:
	print("== 1. Палитры")
	check("семь палитр (шестая фиолетовая для дорог), у каждой название и две жилы", C_Wire.PALETTES.size() == 7 and String(C_Wire.PALETTES[0]["name"]) != "" and C_Wire.PALETTES[1]["a"] is Color and C_Wire.PALETTES[1]["b"] is Color)
	check("палитра шины это синяя", C_Wire.PALETTE_BUS == 1 and _is_blue(C_Wire.PALETTES[1]["a"]))
	check("палитра по умолчанию красная и чёрная", C_Wire.PALETTES[0]["a"].r > 0.8 and C_Wire.PALETTES[0]["b"].r < 0.2)

	print("== 2. Цвет провода по виду клемм")
	var src_t := _term(PowerTerminal.Role.SRC, PowerTerminal.Kind.TRACK, Vector3(0, 0, 0))
	var sink_t := _term(PowerTerminal.Role.SINK, PowerTerminal.Kind.TRACK, Vector3(10, 0, 0))
	var rail := _wire(src_t, sink_t)
	await get_tree().physics_frame
	check("рельсовый провод: красный и чёрный", rail.effective_palette() == 0 and rail._mats[0].albedo_color.is_equal_approx(C_Wire.PALETTES[0]["a"]))
	var bus_src := _term(PowerTerminal.Role.SRC, PowerTerminal.Kind.ACCESSORY, Vector3(0, 0, 10))
	var bus_sink := _term(PowerTerminal.Role.SINK, PowerTerminal.Kind.ACCESSORY, Vector3(10, 0, 10))
	var bus_w := _wire(bus_src, bus_sink)
	await get_tree().physics_frame
	check("провод шины сам синий", bus_w.effective_palette() == C_Wire.PALETTE_BUS and _is_blue(bus_w._mats[0].albedo_color) and bus_w.palette == -1)
	var free_w := C_Wire.create_wire(self, null, null, PackedVector3Array([Vector3(0, 0.2, 20), Vector3(5, 0.2, 20)])).get_comp(C_Wire) as C_Wire
	check("провод без клемм: красный и чёрный", free_w.effective_palette() == 0)
	var half := C_Wire.create_wire(self, bus_src, null, PackedVector3Array([Vector3(0, 0.2, 10), Vector3(5, 0.2, 30)])).get_comp(C_Wire) as C_Wire
	check("провод со свободным концом от клеммы шины синий", half.effective_palette() == C_Wire.PALETTE_BUS)

	print("== 3. Выбор цвета")
	rail.set_palette(3)
	check("выбран жёлтый: палитра 3, материалы обновлены", rail.palette == 3 and rail.effective_palette() == 3 and rail._mats[0].albedo_color.is_equal_approx(C_Wire.PALETTES[3]["a"]) and rail._mats[1].albedo_color.is_equal_approx(C_Wire.PALETTES[3]["b"]))
	bus_w.set_palette(0)
	check("шинному проводу можно выбрать красный и чёрный", bus_w.effective_palette() == 0 and bus_w._mats[0].albedo_color.r > 0.8)
	bus_w.set_palette(-1)
	check("«Авто» возвращает синий", bus_w.palette == -1 and bus_w.effective_palette() == C_Wire.PALETTE_BUS)
	rail.set_palette(99)
	check("номер зажат в границы", rail.palette == C_Wire.PALETTES.size() - 1)
	rail.set_palette(3)
	print("== 4. Сейв цвета")
	var d := rail.save_data()
	check("выбранный цвет в сейве", d.get("color", -1) == 3, str(d))
	check("авто в сейв не пишется", not bus_w.save_data().has("color"))
	var e2 := C_Wire.create_wire(self, _term(PowerTerminal.Role.SRC, PowerTerminal.Kind.TRACK, Vector3(0, 0, 40)), _term(PowerTerminal.Role.SINK, PowerTerminal.Kind.TRACK, Vector3(10, 0, 40)), PackedVector3Array([Vector3(0, 0.2, 40), Vector3(10, 0.2, 40)]))
	var w2 := e2.get_comp(C_Wire) as C_Wire
	w2.load_data({"points": PackedVector3Array(), "twist": false, "color": 4})
	check("загрузка выбирает палитру", w2.palette == 4)
	w2.load_data({"points": PackedVector3Array(), "twist": false})
	check("старый сейв без цвета: авто", w2.palette == -1)

	print("== 5. Смена вида клемм меняет цвет провода")
	var blk_e := C_Wire.create_wire(self, _term(PowerTerminal.Role.SRC, PowerTerminal.Kind.TRACK, Vector3(0, 0, 50)), _term(PowerTerminal.Role.SINK, PowerTerminal.Kind.TRACK, Vector3(10, 0, 50)), PackedVector3Array([Vector3(0, 0.2, 50), Vector3(10, 0.2, 50)]))
	var w3 := blk_e.get_comp(C_Wire) as C_Wire
	check("до смены: красный и чёрный", w3.effective_palette() == 0)
	w3.a.kind = PowerTerminal.Kind.ACCESSORY
	w3.b.kind = PowerTerminal.Kind.ACCESSORY
	await get_tree().physics_frame
	check("клеммы стали шиной: провод стал синим сам", w3.effective_palette() == C_Wire.PALETTE_BUS and _is_blue(w3._mats[0].albedo_color))

	print("== 6. Цвета клемм")
	var t_in := _term(PowerTerminal.Role.DEV_IN, PowerTerminal.Kind.TRACK)
	var t_in_bus := _term(PowerTerminal.Role.DEV_IN, PowerTerminal.Kind.ACCESSORY)
	var t_out := _term(PowerTerminal.Role.DEV_OUT, PowerTerminal.Kind.TRACK)
	var t_src := _term(PowerTerminal.Role.SRC, PowerTerminal.Kind.TRACK)
	var t_src_neg := _term(PowerTerminal.Role.SRC, PowerTerminal.Kind.TRACK, Vector3.ZERO, -1)
	var t_sink := _term(PowerTerminal.Role.SINK, PowerTerminal.Kind.TRACK)
	var t_sink_bus := _term(PowerTerminal.Role.SINK, PowerTerminal.Kind.ACCESSORY)
	check("вход устройства (рельсы) зелёный", _is_green(_col(t_in)))
	check("вход устройства (шина) тоже зелёный", _is_green(_col(t_in_bus)))
	check("выход устройства и источник рельсов красные", _col(t_out).r > 0.8 and _col(t_src).r > 0.8 and not _is_green(_col(t_out)))
	check("отрицательная клемма чёрная", _col(t_src_neg).r < 0.2 and _col(t_src_neg).g < 0.2)
	check("конечный потребитель рельсов не зелёный", not _is_green(_col(t_sink)))
	check("конечный потребитель шины синий, не зелёный", _is_blue(_col(t_sink_bus)) and not _is_green(_col(t_sink_bus)))
	t_in.set_highlight(true)
	check("наведение: жёлтый", _col(t_in).r > 0.9 and _col(t_in).g > 0.7 and _col(t_in).b < 0.4)
	t_in.set_highlight(false)
	check("после наведения вход снова зелёный", _is_green(_col(t_in)))
	t_in.kind = PowerTerminal.Kind.ACCESSORY
	t_in.set_highlight(false)
	check("смена вида клеммы вход остаётся зелёным", _is_green(_col(t_in)))
	print("ИТОГ: ", "OK" if _bad == 0 else "ОШИБОК %d" % _bad)
