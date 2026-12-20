extends Node

# XX claude-car C3 (новый файл)
## Тест зон конфликта по времени без сцены (ATTN_28 CS6, C3). Запуск: tests/conflict_zone_test.tscn, F6, смотреть Output. FAIL быть не должно.
## Сценарии: 1) время прохода с разгона; 2) уступает та, кого бьют (приоритет, право, очередь прибытия); 3) пересечение интервалов; 4) разрешение выдаётся и держится;
## 5) тайм-аут ожидания; 6) права снимаются, когда машины нет в плане.

var _fails := 0


func check(title: String, ok: bool) -> void:
	if not ok:
		_fails += 1
	print(("  OK    " if ok else "  FAIL  "), title)


func _res(z: ConflictZone, v: C_RoadVehicle, part: int, t_in: float, t_out: float, committed := false) -> ConflictZone.Res:
	var r := ConflictZone.Res.new()
	r.v = v
	r.zone = z
	r.part = part
	r.priority = z.parts[part].priority
	r.t_in = t_in
	r.t_out = t_out
	r.committed = committed
	z.reserve(r)
	return r


func _zone(pa: int, pb: int) -> ConflictZone:
	var z := ConflictZone.new()
	var a := ConflictZone.Part.new()
	a.priority = pa
	var b := ConflictZone.Part.new()
	b.route = 1
	b.priority = pb
	z.parts = [a, b]
	return z


func _ready() -> void:
	print("== 1. Время прохода")
	check("нулевое расстояние: 0", ConflictZone.travel_time(0.0, 3.0, 6.0, 10.0) == 0.0)
	check("с места на 3 ю при разгоне 6: 1 с", absf(ConflictZone.travel_time(3.0, 0.0, 6.0, 10.0) - 1.0) < 0.001)
	check("на предельной скорости: d / v", absf(ConflictZone.travel_time(10.0, 10.0, 6.0, 10.0) - 1.0) < 0.001)
	check("разгон и затем ровно: 10 ю с места, a 5, vmax 5 это 1 с разгона на 2.5 ю и ещё 1.5 с, всего 2.5 с", absf(ConflictZone.travel_time(10.0, 0.0, 5.0, 5.0) - 2.5) < 0.001)
	check("ехать нельзя (предел 0): бесконечность", ConflictZone.travel_time(5.0, 0.0, 6.0, 0.0) == INF)

	var va := C_RoadVehicle.new()
	var vb := C_RoadVehicle.new()
	var vc := C_RoadVehicle.new()

	print("== 2. Кто уступает")
	var z := _zone(1, 0)   # участник 0 сильнее
	z.begin()
	var ra := _res(z, va, 0, 1.0, 3.0)
	var rb := _res(z, vb, 1, 0.5, 2.5)
	check("слабая уступает сильной при пересечении интервалов", z.resolve(rb, 0.0))
	check("сильная не уступает", not z.resolve(ra, 0.0))
	check("сильной выдано право (до входа 1 с)", z.granted.has(va.get_instance_id()))
	check("слабая права не получила", not z.granted.has(vb.get_instance_id()))

	var z2 := _zone(0, 0)   # равные
	z2.begin()
	var r1 := _res(z2, va, 0, 1.0, 3.0)
	var r2 := _res(z2, vb, 1, 2.0, 4.0)
	check("равные приоритеты: уступает пришедшая позже", z2.resolve(r2, 0.0) and not z2.resolve(r1, 0.0))

	print("== 3. Интервалы не пересекаются")
	var z3 := _zone(1, 0)
	z3.begin()
	var s1 := _res(z3, va, 0, 10.0, 12.0)
	var s2 := _res(z3, vb, 1, 0.5, 2.5)
	check("слабая успевает до сильной: едет и получает право", not z3.resolve(s2, 0.0) and z3.granted.has(vb.get_instance_id()))
	check("сильная до входа далеко: права пока нет, но и не уступает", not z3.resolve(s1, 0.0) and not z3.granted.has(va.get_instance_id()))
	s1.t_in = 3.0
	s1.t_out = 5.0
	check("интервалы сблизились, слабая с правом у сильной выигрывает", not z3.resolve(s2, 0.0))
	check("сильная без права уступает машине с правом, если пересеклись", z3.resolve(s1, 0.0) == (s1.t_in - ConflictZone.TIME_GAP < s2.t_out + ConflictZone.TIME_GAP))

	print("== 4. Въехавшая машина")
	var z4 := _zone(1, 0)
	z4.begin()
	var q1 := _res(z4, va, 0, 0.0, 2.0, true)
	var q2 := _res(z4, vb, 1, 0.0, 2.0, true)
	check("обе в зоне: никто не уступает (дальше это авария, не зона)", not z4.resolve(q1, 0.0) and not z4.resolve(q2, 0.0))
	var q3 := _res(z4, vc, 1, 0.2, 3.0)
	check("третья без права уступает въехавшей", z4.resolve(q3, 0.0))
	check("въехавшая машина держит зону и позже", z4.resolve(q3, 1.0))

	print("== 5. Тайм-аут ожидания")
	var z5 := _zone(1, 0)
	z5.begin()
	_res(z5, va, 0, 1.0, 3.0)
	var w := _res(z5, vb, 1, 0.5, 2.5)
	check("сначала ждёт", z5.resolve(w, 0.0))
	check("в начале ожидания время запомнено", z5.wait_since.has(vb.get_instance_id()))
	check("до тайм-аута ещё ждёт", z5.resolve(w, ConflictZone.WAIT_TIMEOUT - 1.0))
	check("после тайм-аута перестаёт уступать невъехавшей", not z5.resolve(w, ConflictZone.WAIT_TIMEOUT + 1.0))
	var z6 := _zone(1, 0)
	z6.begin()
	_res(z6, va, 0, 0.0, INF, true)
	var w2 := _res(z6, vb, 1, 0.5, 2.5)
	z6.wait_since[vb.get_instance_id()] = -100.0
	check("тайм-аут не пускает под машину, уже стоящую в зоне", z6.resolve(w2, 100.0))

	print("== 6. Права снимаются")
	var z7 := _zone(1, 0)
	z7.begin()
	var g := _res(z7, va, 0, 1.0, 3.0)
	z7.resolve(g, 0.0)
	z7.finish()
	check("машина в плане: право осталось", z7.granted.has(va.get_instance_id()))
	z7.begin()
	z7.finish()
	check("машины больше нет в плане: право снято", z7.granted.is_empty() and z7.wait_since.is_empty())

	for v in [va, vb, vc]:
		v.free()
	print("ИТОГ: ", "OK" if _fails == 0 else "ОШИБОК %d" % _fails)
