class_name DcNetIndicator extends NetIndicator

# XX claude-wire W9f (новый файл)
## Индикатор рельсовой сети (DC): источники питания рельсов на столе (PGM.indicator_sources: 2D-пульт, 3D-пульты, работающие отпущенные), независимо от того,
## есть ли на экране 2D-контроллер. Лампы «Сеть», «Перегрузка», «КЗ»; ток цепи к пределу защиты (выводы, которые могут отдать ток),
## мощность рельсов, строка питающей сети 230 В (одинаковая с шиной), строка на источник с его пределом; кнопка «Сеть» (если источнику
## нужно питание) и «Сброс» защиты всех источников (ATTN_23 §23.12.4).

const MAX_LINES := 6


func _update() -> void:
	var srcs := PGM.indicator_sources()   # без запасного пустого источника: на пустом столе его нет
	var needs := false
	var over := false
	var short := false
	var any_tripped := false
	var outs := 0
	var lines: PackedStringArray = []
	for s in srcs:
		needs = needs or s.needs_supply()
		var cur := 0.0
		var state := ""
		for o in s.outputs:
			cur += o.current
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
		if lines.size() < MAX_LINES:
			var l := "• %s: %.2f А из %.1f А" % [String(s.data().name), cur, PGM.source_limit_a(s)]
			if state != "":
				l += " · " + state
			lines.append(l)
	if srcs.size() > MAX_LINES:
		lines.append("… и ещё %d" % (srcs.size() - MAX_LINES))

	var total := PGM.rails_total_a()
	var limit := PGM.rails_limit_a()
	if srcs.is_empty():
		_model.text = "Рельсы до 12 В: источников питания нет"
	else:
		_model.text = "Рельсы до 12 В: источников %d, выводов %d" % [srcs.size(), outs]
	var net_ok: bool = (not needs) or PGM.mains.on
	_set_lamp(0, "Сеть", net_ok, &"LampOn", &"LampBad")   # сеть выключена: знак ○, красный
	_set_lamp(1, "Перегрузка", over, &"LampWarn" if not any_tripped else &"LampBad")
	_set_lamp(2, "КЗ", short, &"LampBad")
	_set_bar(total, limit, over, any_tripped)
	if PGM.rules.fidelity == DCSRules.Fidelity.P0:
		_bar_label.text = "Ток и мощность не считаются правилами «Простая»"
	else:
		_bar_label.text = "Ток цепи: %.2f А из %.1f А (предел защиты)\nМощность цепи: %.1f Вт" % [total, limit, PGM.rails_w()]
	_set_supply()
	_list.text = "\n".join(lines)
	_list.visible = not lines.is_empty()
	_mains_btn.visible = needs
	_mains_btn.set_pressed_no_signal(PGM.mains.on)
	_reset_btn.disabled = not any_tripped


func _on_reset() -> void:
	PGM.reset_protection(null)
