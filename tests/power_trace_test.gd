extends Node

# XX claude-wire W8b (новый файл)
## ATTN_23 W8b: трассировка потребителя до источника (DeviceGraph.trace). Запуск: открыть tests/power_trace_test.tscn и нажать F6.
## Результат в Output: во всех строках OK, в конце ИТОГ: OK.
## Проверяет: путь напрямую, потери на резисторе и диоде (суммируются по цепочке), полярность по скруткам и реверсорам, несколько источников
## (все в sources, основной с меньшими потерями), разомкнутое устройство, источник другого вида, via, обёртку reach.

var _bad := 0


func check(label: String, cond: bool, detail: String = "") -> void:
	if not cond:
		_bad += 1
	print("  %s %s %s" % ["OK " if cond else "ОШИБКА", label, detail])


func _term(role: PowerTerminal.Role, kind: PowerTerminal.Kind = PowerTerminal.Kind.ACCESSORY) -> PowerTerminal:
	var t := PowerTerminal.new()
	t.role = role
	t.kind = kind
	add_child(t)
	return t


## Двухклеммное устройство в цепи: связь с выходной клеммы на входную несёт потери и полярность. open: не проводит
class Part extends RefCounted:
	var ro: PowerTerminal
	var ri: PowerTerminal
	var drop_v := 0.0
	var ohm := 0.0
	var flip := false
	var open := false

	func links(_t: PowerTerminal) -> Array:
		if open:
			return []
		return [{"terminal": ri, "flip": flip, "via": self, "drop_v": drop_v, "ohm": ohm}]


func _part(drop_v := 0.0, ohm := 0.0, flip := false) -> Part:
	var p := Part.new()
	p.ro = _term(PowerTerminal.Role.DEV_OUT)
	p.ri = _term(PowerTerminal.Role.DEV_IN)
	p.drop_v = drop_v
	p.ohm = ohm
	p.flip = flip
	p.ro.link_fn = Callable(p, "links")
	return p


func _ready() -> void:
	var ACC := PowerTerminal.Kind.ACCESSORY
	print("== 1. Напрямую")
	var src := _term(PowerTerminal.Role.SRC)
	var c := _term(PowerTerminal.Role.SINK)
	var g := DeviceGraph.new()
	check("без провода: не подключён, источников нет", g.trace(c, ACC)["wired"] == false and (g.trace(c, ACC)["sources"] as Array).is_empty())
	g.add_wire(src, c, false)
	var r := g.trace(c, ACC)
	check("провод к источнику: дошёл, один источник, без потерь, полярность прямая", r["reachable"] == true and (r["sources"] as Array).size() == 1 and r["source"] == src \
			and is_zero_approx(r["drop_v"]) and is_zero_approx(r["ohm"]) and r["flip"] == false and (r["via"] as Array).is_empty())
	check("reach: коротко wired и reachable", g.reach(c, ACC) == {"wired": true, "reachable": true})

	print("== 2. Резистор и диод в цепи")
	var res := _part(0.0, 150.0)
	var c2 := _term(PowerTerminal.Role.SINK)
	var src2 := _term(PowerTerminal.Role.SRC)
	var g2 := DeviceGraph.new()
	g2.add_wire(c2, res.ro, false)
	g2.add_wire(res.ri, src2, false)
	var r2 := g2.trace(c2, ACC)
	check("резистор 150 Ом: потери по сопротивлению, устройство в via", r2["reachable"] == true and is_equal_approx(r2["ohm"], 150.0) and (r2["via"] as Array).has(res), str(r2["ohm"]))
	var diode := _part(0.7, 0.0)
	var res2 := _part(0.0, 100.0)
	var c3 := _term(PowerTerminal.Role.SINK)
	var src3 := _term(PowerTerminal.Role.SRC)
	var g3 := DeviceGraph.new()
	g3.add_wire(c3, diode.ro, false)
	g3.add_wire(diode.ri, res2.ro, false)
	g3.add_wire(res2.ri, src3, false)
	var r3 := g3.trace(c3, ACC)
	check("диод и резистор подряд: потери складываются", r3["reachable"] == true and is_equal_approx(r3["drop_v"], 0.7) and is_equal_approx(r3["ohm"], 100.0) and (r3["via"] as Array).size() == 2, str(r3))

	print("== 3. Полярность")
	var rev := _part(0.0, 0.0, true)
	var c4 := _term(PowerTerminal.Role.SINK)
	var src4 := _term(PowerTerminal.Role.SRC)
	var g4 := DeviceGraph.new()
	g4.add_wire(c4, rev.ro, false)
	g4.add_wire(rev.ri, src4, false)
	check("реверсор: полярность перевёрнута", g4.trace(c4, ACC)["flip"] == true)
	var c5 := _term(PowerTerminal.Role.SINK)
	var src5 := _term(PowerTerminal.Role.SRC)
	var g5 := DeviceGraph.new()
	g5.add_wire(c5, src5, true)
	check("скрутка провода: полярность перевёрнута", g5.trace(c5, ACC)["flip"] == true)
	var rev2 := _part(0.0, 0.0, true)
	var c6 := _term(PowerTerminal.Role.SINK)
	var src6 := _term(PowerTerminal.Role.SRC)
	var g6 := DeviceGraph.new()
	g6.add_wire(c6, rev2.ro, true)
	g6.add_wire(rev2.ri, src6, false)
	check("скрутка и реверсор вместе: чётное число, полярность прямая", g6.trace(c6, ACC)["flip"] == false)

	print("== 4. Несколько источников")
	var pa := _part(0.0, 300.0)
	var pb := _part(0.0, 50.0)
	var sa := _term(PowerTerminal.Role.SRC)
	var sb := _term(PowerTerminal.Role.SRC)
	var c7 := _term(PowerTerminal.Role.SINK)
	var g7 := DeviceGraph.new()
	g7.add_wire(c7, pa.ro, false)
	g7.add_wire(c7, pb.ro, false)
	g7.add_wire(pa.ri, sa, false)
	g7.add_wire(pb.ri, sb, false)
	var r7 := g7.trace(c7, ACC)
	check("оба источника в sources", (r7["sources"] as Array).size() == 2, str((r7["sources"] as Array).size()))
	check("основной это источник с меньшими потерями", r7["source"] == sb and is_equal_approx(r7["ohm"], 50.0), str(r7["ohm"]))

	print("== 5. Не проводит, чужой вид")
	var off := _part()
	off.open = true
	var c8 := _term(PowerTerminal.Role.SINK)
	var src8 := _term(PowerTerminal.Role.SRC)
	var g8 := DeviceGraph.new()
	g8.add_wire(c8, off.ro, false)
	g8.add_wire(off.ri, src8, false)
	var r8 := g8.trace(c8, ACC)
	check("разомкнутое устройство: подключён, но не дошёл", r8["wired"] == true and r8["reachable"] == false and (r8["sources"] as Array).is_empty())
	var c9 := _term(PowerTerminal.Role.SINK)
	var track_src := _term(PowerTerminal.Role.SRC, PowerTerminal.Kind.TRACK)
	var g9 := DeviceGraph.new()
	g9.add_wire(c9, track_src, false)
	check("источник другого вида путь не завершает", g9.trace(c9, ACC)["reachable"] == false and g9.trace(c9, PowerTerminal.Kind.TRACK)["reachable"] == true)
	var sig_src := _term(PowerTerminal.Role.SRC, PowerTerminal.Kind.SIGNAL)
	var c10 := _term(PowerTerminal.Role.SINK, PowerTerminal.Kind.SIGNAL)
	var g10 := DeviceGraph.new()
	g10.add_wire(c10, sig_src, false)
	check("сигнальный источник доходит до сигнального входа", g10.trace(c10, PowerTerminal.Kind.SIGNAL)["reachable"] == true)
	print("ИТОГ: ", "OK" if _bad == 0 else "ОШИБОК %d" % _bad)
