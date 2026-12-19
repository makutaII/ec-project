class_name DeviceGraph extends RefCounted

#####################
## Граф проводки (ATTN_10 §10.5.7, D4)
#####################
## Узлы это клеммы (PowerTerminal), рёбра это провода и внутренние связи устройств (`PowerTerminal.links`).
## `drive(feeder)` идёт от клеммы клипа вверх по току до вывода источника и отвечает:
##   wired: к клемме подключён провод (физическая проводка), reachable: путь дошёл до вывода,
##   label: метка вывода (при нескольких доступных берётся меньшая), flip: нечётное число «скруток» и реверсоров на пути,
##   via: устройства (`link["via"]`), через которые идёт выбранный путь (для предохранителя: чей ток считать).
## Чистая логика без сцены: проверяется tests/device_graph_test.tscn.

var _adj: Dictionary = {}   # клемма -> Array[[другая клемма, twist: bool]]


func clear() -> void:
	_adj.clear()


func add_wire(a: PowerTerminal, b: PowerTerminal, twist: bool) -> void:
	if a == null or b == null:
		return
	if not _adj.has(a):
		_adj[a] = []
	if not _adj.has(b):
		_adj[b] = []
	_adj[a].append([b, twist])
	_adj[b].append([a, twist])


func has_wire(t: PowerTerminal) -> bool:
	return _adj.has(t) and not (_adj[t] as Array).is_empty()


## XX claude-wire W8b: потребитель не от рельсов (шина аксессуаров, сеть, сигнал). Идёт от клеммы вверх по проводам и связям устройств (link)
## до выводов источников вида kind. Ответ:
##   wired: к клемме подключён провод; reachable: дошёл хотя бы до одного источника;
##   sources: все достигнутые источники [{terminal, flip, drop_v, ohm, via}], у каждого свои потери и полярность пути;
##   source, flip, drop_v, ohm, via: основной путь (источник с наименьшими потерями);
## Связь устройства (`link`) может нести: terminal, flip (реверсор, скрутка), via (устройство), drop_v (падение В: диод 0.7, светодиодный драйвер),
## ohm (сопротивление Ом: резистор). Устройство, которое не проводит (выключатель разомкнут, предохранитель сгорел), просто не отдаёт связь.
## Источник другого вида путь не завершает и дальше не проводит. Чистая логика: tests/power_trace_test.tscn
## extra_kinds (W10d, политика PHYSICAL): виды источников, которые тоже засчитываются (вывод рельсов для потребителя шины)
func trace(start: PowerTerminal, kind: int, extra_kinds: Array = []) -> Dictionary:
	var res := {"wired": has_wire(start), "reachable": false, "sources": [], "source": null, "flip": false, "drop_v": 0.0, "ohm": 0.0, "via": []}
	if not res.wired:
		return res
	var seen: Dictionary = {start: true}
	var stack: Array = [[start, false, 0.0, 0.0, []]]
	while not stack.is_empty():
		var cur: Array = stack.pop_back()
		var t: PowerTerminal = cur[0]
		var next: Array = []
		for e in (_adj.get(t, []) as Array):
			next.append([e[0], bool(cur[1]) != bool(e[1]), cur[2], cur[3], cur[4]])
		for l in t.links():
			var via: Array = cur[4]
			if l.get("via") != null:
				via = via + [l["via"]]
			next.append([l["terminal"], bool(cur[1]) != bool(l.get("flip", false)), float(cur[2]) + float(l.get("drop_v", 0.0)), float(cur[3]) + float(l.get("ohm", 0.0)), via])
		for n in next:
			var nt: PowerTerminal = n[0]
			if nt == null or seen.has(nt):
				continue
			seen[nt] = true
			if nt.role == PowerTerminal.Role.SRC:
				if nt.kind == kind or extra_kinds.has(nt.kind):
					(res.sources as Array).append({"terminal": nt, "flip": n[1], "drop_v": n[2], "ohm": n[3], "via": n[4]})
					# XX claude-wire W9b: перемычки шины: выводы, соединённые с достигнутым, тоже источники этой цепи (мощность складывается)
					var ties: Array = [[nt, n[1]]]
					while not ties.is_empty():
						var tie: Array = ties.pop_back()
						for te in (_adj.get(tie[0], []) as Array):
							var other: PowerTerminal = te[0]
							if other == null or seen.has(other) or other.role != PowerTerminal.Role.SRC or other.kind != kind:
								continue
							seen[other] = true
							var fl := bool(tie[1]) != bool(te[1])
							(res.sources as Array).append({"terminal": other, "flip": fl, "drop_v": n[2], "ohm": n[3], "via": n[4]})
							ties.append([other, fl])
				continue
			stack.append(n)
	var best: Dictionary = {}
	for s in (res.sources as Array):
		if best.is_empty() or float(s["drop_v"]) + float(s["ohm"]) * 0.02 < float(best["drop_v"]) + float(best["ohm"]) * 0.02:
			best = s
	if not best.is_empty():
		res.reachable = true
		res.source = best["terminal"]
		res.flip = best["flip"]
		res.drop_v = best["drop_v"]
		res.ohm = best["ohm"]
		res.via = best["via"]
	return res


## W8: коротко wired и reachable (trace без подробностей)
func reach(start: PowerTerminal, kind: int) -> Dictionary:
	var r := trace(start, kind)
	return {"wired": r["wired"], "reachable": r["reachable"]}


## Ответ для клеммы клипа
func drive(feeder: PowerTerminal) -> Dictionary:
	var res := {"wired": has_wire(feeder), "reachable": false, "label": 0, "flip": false, "via": []}
	if not res.wired:
		return res
	var best_label := 0
	var best_flip := false
	var best_via: Array = []
	var seen: Dictionary = {feeder: true}
	var stack: Array = [[feeder, false, []]]
	while not stack.is_empty():
		var cur: Array = stack.pop_back()
		var t: PowerTerminal = cur[0]
		var fl: bool = cur[1]
		var path: Array = cur[2]
		var next: Array = []
		for e in (_adj.get(t, []) as Array):
			next.append([e[0], fl != bool(e[1]), path])
		for l in t.links():
			var p2: Array = path
			if l.get("via") != null:
				p2 = path + [l["via"]]
			next.append([l["terminal"], fl != bool(l["flip"]), p2])
		for n in next:
			var nt: PowerTerminal = n[0]
			if nt == null or seen.has(nt):
				continue
			seen[nt] = true
			if nt.role == PowerTerminal.Role.SRC and nt.output_label > 0:
				if best_label == 0 or nt.output_label < best_label:
					best_label = nt.output_label
					best_flip = n[1]
					best_via = n[2]
				continue   # источник не проводит дальше
			stack.append([nt, n[1], n[2]])
	res.reachable = best_label > 0
	res.label = best_label
	res.flip = best_flip
	res.via = best_via
	return res
