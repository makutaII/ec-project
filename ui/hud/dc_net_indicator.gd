class_name DcNetIndicator extends NetIndicator

# XX claude-wire W9f (новый файл)
## Индикатор рельсовой сети (DC): все источники питания рельсов на столе (PGM.sources: 2D-пульт и 3D-пульты), независимо от того,
## есть ли на экране 2D-контроллер. Лампы «Сеть», «Перегрузка», «КЗ»; полоса суммарного тока к сумме пределов выводов; строка на каждый источник;
## кнопка «Сеть» (230 В, если источнику нужно питание) и «Сброс» защиты всех источников.

const MAX_LINES := 6


func _update() -> void:
	var srcs := PGM.sources
	var needs := false
	var over := false
	var short := false
	var any_tripped := false
	var total := 0.0
	var limit := 0.0
	var outs := 0
	var lines: PackedStringArray = []
	for s in srcs:
		needs = needs or s.needs_supply()
		var cur := 0.0
		var state := ""
		for o in s.outputs:
			cur += o.current
			limit += o.i_max
			outs += 1
			if o.tripped:
				any_tripped = true
				if o.trip_reason == "overload":
					over = true
				else:
					short = true
				state = o.state_text()
			elif o.state == PowerOutput.State.OVERLOAD:
				over = true
				state = o.state_text()
		total += cur
		if lines.size() < MAX_LINES:
			var md := s.data()
			var l := "• %s: %.2f А" % [String(md.name), cur]
			if state != "":
				l += " · " + state
			lines.append(l)
	if srcs.size() > MAX_LINES:
		lines.append("… и ещё %d" % (srcs.size() - MAX_LINES))

	if srcs.is_empty():
		_model.text = "Рельсы: источников питания нет"
	else:
		_model.text = "Рельсы: источников %d, выводов %d" % [srcs.size(), outs]
	var net_ok: bool = (not needs) or PGM.mains.on
	_set_lamp(0, "Сеть", net_ok, &"LampOn" if net_ok else &"LampBad")   # сеть выключена: красный, знак ○ и слово остаются
	_set_lamp(1, "Перегрузка", over, &"LampWarn" if not any_tripped else &"LampBad")
	_set_lamp(2, "КЗ", short, &"LampBad")
	_set_bar(total, limit, over, any_tripped)
	var txt := "Всего: %.2f А из %.1f А" % [total, limit]
	if needs:
		txt += "\nСеть: %.1f Вт из %.0f Вт" % [PGM.mains.total_w(), PGM.mains.capacity_w]
		if PGM.mains.overloaded:
			txt += " · перегрузка сети"
	_bar_label.text = txt
	_list.text = "\n".join(lines)
	_list.visible = not lines.is_empty()
	_mains_btn.visible = needs
	_mains_btn.set_pressed_no_signal(PGM.mains.on)
	_reset_btn.disabled = not any_tripped


func _on_reset() -> void:
	PGM.reset_protection(null)
