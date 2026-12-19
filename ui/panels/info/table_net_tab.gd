class_name InfoTableNetTab extends InfoTab

# XX claude-ui W10p (новый файл)
###########################
## Блок «Проводка секции» во вкладке «Сеть» (ATTN_23 W10p, D-13, D-18): что стоит на секции стола и проблемы проводки. Только чтение
###########################
## Встроен в InfoPowerTab (embed). Опоры, высоту и проход меняет блок «Стол» во вкладке «Настройки» (InfoTableTab).

var _info: Label
var _problems: Label


func _setup() -> void:
	var box := make_page("Проводка секции")
	block_heading(box, "Проводка секции")
	# XX claude-wire W6: секция хранит проводку: что на ней и что осталось без опоры
	_info = Label.new()
	_info.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_info.custom_minimum_size = Vector2(120, 0)
	box.add_child(_info)
	_problems = Label.new()
	_problems.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_problems.custom_minimum_size = Vector2(120, 0)
	_problems.add_theme_color_override("font_color", Color(1.0, 0.75, 0.25))
	box.add_child(_problems)


func can_show(entity: Entity) -> bool:
	return entity != null and not entity.has_comp(C_Ghost) and entity.has_comp(C_TableSection)


func _on_bind() -> void:
	refresh()


func refresh() -> void:
	if not can_show(target):
		return
	var rep := LYM.wiring_report(target)
	_info.text = "Проводка секции: блоков %d, пультов %d, проводов %d (%d u), вводов в плиту %d, свободных концов %d" % [
			rep["blocks"], rep["sources"], rep["wires"], roundi(rep["length"]), rep["holes"], rep["free_ends"]]
	if int(rep["illegal"]) > 0:
		_info.text += ", недопустимых по правилам %d" % int(rep["illegal"])   # XX claude-wire W10r
	var problems := LYM.wiring_problems()
	_problems.visible = not problems.is_empty()
	_problems.text = "Проблемы проводки:\n" + "\n".join(problems.slice(0, 6)) + ("\n…" if problems.size() > 6 else "")
