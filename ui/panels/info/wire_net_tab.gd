class_name InfoWireNetTab extends InfoTab

# XX claude-ui W10p (новый файл)
###########################
## Блок «Провод» во вкладке «Сеть» (ATTN_23 W10p, D-13, D-18): от какого вывода, скрутка, не подключён, смешение сетей. Только чтение
###########################
## Встроен в InfoPowerTab (embed). Скрутку и цвет меняет блок «Провод» во вкладке «Настройки» (InfoDevicesTab).

var _info: Label


func _setup() -> void:
	var box := make_page("Провод")
	block_heading(box, "Провод")
	_info = Label.new()
	_info.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_info.custom_minimum_size = Vector2(120, 0)
	box.add_child(_info)


func can_show(entity: Entity) -> bool:
	return entity != null and not entity.has_comp(C_Ghost) and entity.has_comp(C_Wire)


func _on_bind() -> void:
	refresh()


func refresh() -> void:
	var w := target.get_comp(C_Wire) as C_Wire if target != null else null
	if w == null:
		return
	var t := w.a if is_instance_valid(w.a) and w.a.is_upstream() else w.b
	var lines: PackedStringArray = []
	if is_instance_valid(t) and t.role == PowerTerminal.Role.SRC:
		lines.append("От вывода %d" % t.output_label)
	lines.append("Скрутка: %s" % ("да" if w.twist else "нет"))
	if not w.is_valid_wire():
		lines.append("Не подключён: свободный конец, тока нет")   # XX claude-wire W5
	var mixed_text := w.mix_text()   # XX claude-wire W10b: смешение сетей на узле провода
	if mixed_text != "":
		lines.append(mixed_text)
	_info.text = "\n".join(lines)
