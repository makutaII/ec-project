class_name BusNetIndicator extends NetIndicator

# XX claude-wire W9f (новый файл)
## Индикатор шины аксессуаров 12 В: пульты шины на столе и общая шина (PGM.bus, PGM.bus_total_a, PGM.bus_capacity_a). Лампы «Сеть»,
## «Перегрузка», «Защита»; ток цепи к пределу защиты (включённые выводы пультов, без пультов предел общей шины), мощность шины,
## строка питающей сети 230 В (одинаковая с DC), строка на пульт; кнопка «Сеть» и «Сброс» защиты шины и выводов пультов (ATTN_23 §23.12.4).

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
			var l := "• Пульт шины: выводов включено %d из %d, предел %.1f А" % [on, p.outputs, p.limit_a * float(on)]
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
	_set_lamp(0, "Сеть", net_ok, &"LampOn" if net_ok else &"LampBad")   # сеть выключена: знак ○, красный
	_set_lamp(1, "Перегрузка", over or PGM.mains.overloaded, &"LampWarn" if not tripped else &"LampBad")
	_set_lamp(2, "Защита", tripped, &"LampBad")
	_set_bar(total, cap, over, tripped)
	if not PGM.rules.load_for_lights:
		_bar_label.text = "Ток цепи: нагрузка света не считается правилами\nПредел защиты: %.1f А\nМощность цепи: %.1f Вт" % [cap, PGM.bus_power_w()]
	else:
		_bar_label.text = "Ток цепи: %.2f А из %.1f А (предел защиты)%s\nМощность цепи: %.1f Вт" % [total, cap, "" if PGM.bus_powered() else " · шина не запитана", PGM.bus_power_w()]
	_set_supply()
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
