class_name BusNetIndicator extends NetIndicator

# XX claude-wire W9f (новый файл)
## Индикатор шины аксессуаров 12 В: пульты шины на столе и общая шина (PGM.bus, PGM.bus_total_a, PGM.bus_capacity_a). Лампы «Сеть»,
## «Перегрузка», «Защита»; полоса тока шины к пределу включённых выводов; строка на каждый пульт: выводов включено и ток;
## кнопка «Сеть» (общая сеть 230 В) и «Сброс» защиты шины и выводов пультов.

const MAX_LINES := 6


func _update() -> void:
	var pults := PGM.bus_pults()
	var total := PGM.bus_total_a()
	var cap := PGM.bus_capacity_a()
	var over := total > cap and cap > 0.0
	var tripped: bool = PGM.bus.tripped
	var lines: PackedStringArray = []
	var live := 0
	var all_outs := 0
	for p in pults:
		var on := 0
		var trip := 0
		for i in p.outputs:
			all_outs += 1
			if p.output_live(i):
				on += 1
				live += 1
			if p.output_tripped(i):
				trip += 1
		tripped = tripped or trip > 0
		if lines.size() < MAX_LINES:
			var l := "• Пульт шины: выводов %d из %d включено" % [on, p.outputs]
			if trip > 0:
				l += " · защита на %d" % trip
			lines.append(l)
	if pults.size() > MAX_LINES:
		lines.append("… и ещё %d" % (pults.size() - MAX_LINES))

	if pults.is_empty():
		_model.text = "Шина 12 В: пультов шины нет (общая шина)"
	else:
		_model.text = "Шина 12 В: пультов %d, выводов %d" % [pults.size(), all_outs]
	var needs: bool = PGM.rules.supply_required
	var net_ok: bool = (not needs) or PGM.mains.on
	_set_lamp(0, "Сеть", net_ok, &"LampOn" if net_ok else &"LampBad")
	_set_lamp(1, "Перегрузка", over or PGM.mains.overloaded, &"LampWarn" if not tripped else &"LampBad")
	_set_lamp(2, "Защита", tripped, &"LampBad")
	_set_bar(total, cap, over, tripped)
	var txt := "Шина: %.2f А из %.1f А" % [total, cap]
	if not PGM.bus_powered():
		txt += " · не запитана"
	if needs or PGM.mains.bus_w > 0.0:
		txt += "\nСеть: %.1f Вт из %.0f Вт" % [PGM.mains.total_w(), PGM.mains.capacity_w]
		if PGM.mains.overloaded:
			txt += " · перегрузка сети"
	_bar_label.text = txt
	_list.text = "\n".join(lines)
	_list.visible = not lines.is_empty()
	_mains_btn.visible = needs
	_mains_btn.set_pressed_no_signal(PGM.mains.on)
	_reset_btn.disabled = not tripped


func _on_reset() -> void:
	for p in PGM.bus_pults():
		for i in p.outputs:
			if p.output_tripped(i):
				p.reset_trip(i)
	if PGM.bus.tripped:
		PGM.reset_bus()
