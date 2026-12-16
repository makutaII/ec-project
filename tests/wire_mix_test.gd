extends Node

# XX claude-wire W10b (новый файл)
## ATTN_23 W10b: классификация смешения сетей на островах (WireMix). Запуск: открыть tests/wire_mix_test.tscn и нажать F6.
## Результат в Output: во всех строках OK, в конце ИТОГ: OK.
## Проверяет: классы острова (PURE, FOREIGN_SINK, CROSS_SOURCES, LOGIC_MIX) и случаи M1 до M6, OTHER; M5 и M6 остров смешанным не делают;
## тексты для игрока; в PGM смешанный остров виден через mix_of_wire, сигнал mix_changed идёт только при изменении, недопустимый по
## правилам провод в смешение не входит; строки подсказки провода (смешение, недопустимо); на расчёт ничего не влияет.

const T := PowerTerminal.Kind
const R := PowerTerminal.Role

var _bad := 0
var _mix_signals: Array[int] = []


func check(label: String, cond: bool, detail: String = "") -> void:
	if not cond:
		_bad += 1
	print("  %s %s %s" % ["OK " if cond else "ОШИБКА", label, detail])


func _t(role: PowerTerminal.Role, kind: PowerTerminal.Kind, label := 0, host: Entity = null) -> PowerTerminal:
	var t := PowerTerminal.new()
	t.role = role
	t.kind = kind
	t.output_label = label
	t.host = host
	add_child(t)
	return t


## Остров из терминалов: каждый соединён с первым
func _island(terms: Array) -> Dictionary:
	var isl := WireIslands.new()
	for i in range(1, terms.size()):
		isl.add_wire(terms[0], terms[i])
	return WireMix.analyze(isl, 0)


func _has(a: Dictionary, c: int) -> bool:
	return (a["cases"] as Array).has(c)


func _ready() -> void:
	print("### wire_mix_test")
	print("== 1. Чистые острова")
	var a := _island([_t(R.SRC, T.TRACK, 1), _t(R.SINK, T.TRACK)])
	check("рельсы к рельсам: PURE без случаев", a["class"] == WireMix.Class.PURE and (a["cases"] as Array).is_empty() and not a["mixed"] and WireMix.text(a) == "")
	a = _island([_t(R.SRC, T.TRACK, 1), _t(R.SRC, T.TRACK, 1)])
	check("только источники одной метки: PURE, M5 нет", a["class"] == WireMix.Class.PURE and not _has(a, WireMix.Case.M5))
	a = _island([_t(R.SINK, T.TRACK), _t(R.SINK, T.ACCESSORY)])
	check("только потребители разных видов: PURE (источников нет)", a["class"] == WireMix.Class.PURE)

	print("== 2. Случаи M1 до M4 и прочее")
	a = _island([_t(R.SRC, T.TRACK, 1), _t(R.SINK, T.ACCESSORY)])
	check("M2: вывод рельсов к потребителю шины", a["class"] == WireMix.Class.FOREIGN_SINK and _has(a, WireMix.Case.M2) and a["mixed"])
	check("M2: текст называет сети и случай", WireMix.text(a).contains("рельсы") and WireMix.text(a).contains("шина") and WireMix.text(a).begins_with("Смешение"), WireMix.text(a))
	a = _island([_t(R.SRC, T.ACCESSORY), _t(R.SINK, T.TRACK)])
	check("M3: вывод шины к клипу рельсов", a["class"] == WireMix.Class.FOREIGN_SINK and _has(a, WireMix.Case.M3))
	a = _island([_t(R.SRC, T.TRACK, 1), _t(R.SRC, T.ACCESSORY), _t(R.SINK, T.TRACK)])
	check("M1: источники рельсов и шины на одном узле: CROSS_SOURCES", a["class"] == WireMix.Class.CROSS_SOURCES and _has(a, WireMix.Case.M1))
	check("M1 и M3 вместе: класс по приоритету CROSS_SOURCES, оба случая названы", _has(a, WireMix.Case.M3) and WireMix.text(a).contains(";"))
	a = _island([_t(R.SRC, T.ROAD), _t(R.SINK, T.ACCESSORY)])
	check("M4: клемма дорог и питание: LOGIC_MIX", a["class"] == WireMix.Class.LOGIC_MIX and _has(a, WireMix.Case.M4))
	a = _island([_t(R.SRC, T.SIGNAL), _t(R.SINK, T.TRACK)])
	check("сигнал к рельсам: OTHER, FOREIGN_SINK", a["class"] == WireMix.Class.FOREIGN_SINK and _has(a, WireMix.Case.OTHER) and not _has(a, WireMix.Case.M2))

	print("== 3. M5 и M6 сообщают, но смешением не считаются")
	a = _island([_t(R.SRC, T.TRACK, 1), _t(R.SRC, T.TRACK, 2), _t(R.SINK, T.TRACK)])
	check("M5: выводы разных меток, класс PURE", _has(a, WireMix.Case.M5) and a["class"] == WireMix.Class.PURE and not a["mixed"])
	check("M5: текст начинается «На узле»", WireMix.text(a).begins_with("На узле"), WireMix.text(a))
	var h1 := Entity.new()
	var h2 := Entity.new()
	add_child(h1)
	add_child(h2)
	a = _island([_t(R.SRC, T.ACCESSORY, 0, h1), _t(R.SRC, T.ACCESSORY, 0, h2), _t(R.SINK, T.ACCESSORY)])
	check("M6: два пульта шины, перемычка, класс PURE", _has(a, WireMix.Case.M6) and a["class"] == WireMix.Class.PURE)
	a = _island([_t(R.SRC, T.ACCESSORY, 0, h1), _t(R.SRC, T.ACCESSORY, 0, h1), _t(R.SINK, T.ACCESSORY)])
	check("два вывода одного пульта: M6 нет", not _has(a, WireMix.Case.M6))
	check("названия классов", WireMix.class_name_of(WireMix.Class.CROSS_SOURCES) == "CROSS_SOURCES" and WireMix.class_name_of(WireMix.Class.PURE) == "PURE")

	print("== 4. Смешение в PGM")
	PGM.mix_changed.connect(func(n: int) -> void: _mix_signals.append(n))
	var rail := _t(R.SRC, T.TRACK, 1)
	var rail2 := _t(R.SINK, T.TRACK)
	var bus := _t(R.SINK, T.ACCESSORY)
	rail.position = Vector3(0, 0.6, 0)
	rail2.position = Vector3(10, 0.6, 0)
	bus.position = Vector3(20, 0.6, 0)
	PGM.apply_preset(DCSPresets.REALISTIC)
	_mix_signals.clear()
	var e1 := C_Wire.create_wire(self, rail, rail2)
	PGM._solve_wiring()
	check("чистый провод: смешения нет, сигнала нет", PGM.mix_by_island.is_empty() and _mix_signals.is_empty())
	var e2 := C_Wire.create_wire(self, rail, bus, PackedVector3Array([Vector3(0, 0.2, 5), Vector3(20, 0.2, 5)]))
	var w2 := e2.get_comp(C_Wire) as C_Wire
	PGM._solve_wiring()
	check("рельсы к шине: остров смешанный FOREIGN_SINK", PGM.mix_by_island.size() == 1 and PGM.mix_of_wire(w2).get("class", -1) == WireMix.Class.FOREIGN_SINK)
	check("клемма тоже знает о смешении", not PGM.mix_of_terminal(bus).is_empty() and not PGM.mix_of_terminal(rail2).is_empty())
	check("сигнал mix_changed один раз со счётом 1", _mix_signals.size() == 1 and _mix_signals[0] == 1, str(_mix_signals))
	PGM._solve_wiring()
	check("пересчёт без изменений сигнала не даёт", _mix_signals.size() == 1)
	check("подсказка провода: строка о смешении", w2.get_hover_lines().size() == 1 and String(w2.get_hover_lines()[0]["text"]).begins_with("Смешение") and w2.mix_text().begins_with("Смешение"))
	check("провод того же острова тоже сообщает смешение (остров один узел)", (e1.get_comp(C_Wire) as C_Wire).mix_text().begins_with("Смешение"))
	var clean_a := _t(R.SRC, T.TRACK, 5, null)
	var clean_b := _t(R.SINK, T.TRACK)
	clean_a.position = Vector3(0, 0.6, 40)
	clean_b.position = Vector3(10, 0.6, 40)
	var e3 := C_Wire.create_wire(self, clean_a, clean_b)
	PGM._solve_wiring()
	check("чистый провод отдельного острова без строк", (e3.get_comp(C_Wire) as C_Wire).get_hover_lines().is_empty() and (e3.get_comp(C_Wire) as C_Wire).mix_text() == "")
	PGM.apply_preset(DCSPresets.STANDARD)
	check("Стандарт: недопустимый провод в смешение не входит", PGM.mix_by_island.is_empty() and PGM.mix_of_wire(w2).is_empty())
	check("Стандарт: сигнал о снятии смешения (счёт 0)", _mix_signals.size() == 2 and _mix_signals[1] == 0, str(_mix_signals))
	check("Стандарт: подсказка провода «недопустимо»", w2.get_hover_lines().size() == 1 and w2.get_hover_lines()[0]["kind"] == &"bad" and w2.mix_text().begins_with("Недопустимо"))
	e1.queue_free()
	e2.queue_free()
	e3.queue_free()
	await get_tree().process_frame
	PGM._solve_wiring()
	check("провода удалены: смешения нет", PGM.mix_by_island.is_empty())
	print("ИТОГ: ", "OK" if _bad == 0 else "ОШИБОК %d" % _bad)
