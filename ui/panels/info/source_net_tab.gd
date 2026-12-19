class_name InfoSourceNetTab extends InfoTab

# XX claude-ui W10p (новый файл)
###########################
## Блок «Пульт» во вкладке «Сеть» (ATTN_23 W10p, D-13, D-18): модель, выводы с токами и состоянием, аварийный стоп. Только чтение
###########################
## Встроен в InfoPowerTab (embed). Сброс защиты источника стоит в подвале «Сети» (InfoPowerTab), «Проводка обязательна» убрана
## из инфопанели: правило остаётся в правилах электрики (Difficulty, D-17).

var _info: Label


func _setup() -> void:
	var box := make_page("Пульт")
	block_heading(box, "Пульт")
	_info = Label.new()
	_info.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_info.custom_minimum_size = Vector2(120, 0)
	box.add_child(_info)


func can_show(entity: Entity) -> bool:
	return entity != null and not entity.has_comp(C_Ghost) and entity.has_comp(C_PowerSource)


func _on_bind() -> void:
	refresh()


func refresh() -> void:
	var ps := target.get_comp(C_PowerSource) as C_PowerSource if target != null else null
	if ps == null or ps.source == null:
		return
	var s := ps.source
	var lines: PackedStringArray = ["Модель: %s, источник %d" % [String(s.data().get("name", s.model)), s.id]]
	for o in s.outputs:
		lines.append("Вывод %d%s: %+d%%, %.2f А из %.1f А, %s" % [o.label, (" " + o.suffix) if o.suffix != "" else "", o.command, o.current, o.i_max, o.state_text()])
	if s.estop:
		lines.append("Аварийный стоп включён")
	_info.text = "\n".join(lines)
