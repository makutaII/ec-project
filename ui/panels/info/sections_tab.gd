class_name InfoSectionsTab extends InfoTab

# XX claude-ui W10p (новый файл)
###########################
## Блок секций компонентов во вкладке «Настройки» (ATTN_23 W10p, D-13)
###########################
## Рисует секции компонентов цели с InfoSection.tab == &"settings" (привод трака, линия финиша аттракциона): то, что игрок меняет,
## но что описано данными компонента, а не кодом вкладки. Строки те же, что на «Виде» (InfoSectionView), строки note идут в подвал хозяина.

var _box: VBoxContainer
## Контролы, которым нужно обновление
var _live: Array[Dictionary] = []
var _notes: Array[Dictionary] = []


func _setup() -> void:
	_box = make_page("Параметры")


func can_show(entity: Entity) -> bool:
	return entity != null and not entity.has_comp(C_Ghost) and not _collect(entity).is_empty()


## Секции «Настройки» всех компонентов цели, у которых есть get_info_sections()
static func _collect(entity: Entity) -> Array[InfoSection]:
	var out: Array[InfoSection] = []
	for child in entity.get_children():
		if child is Component and child.has_method(&"get_info_sections"):
			var comp: Variant = child   # метод есть не у всех компонентов: вызываем без статической проверки
			for s in comp.get_info_sections():
				if s.tab == &"settings":
					out.append(s)
	return out


func _on_bind() -> void:
	_rebuild()


func _on_unbind() -> void:
	_clear()


func refresh() -> void:
	for v in _live:
		InfoSectionView.refresh_row(v)
	for i in _notes.size():
		var val: Variant = _notes[i].text
		footer_message(StringName("sect_note%d" % i), str((val as Callable).call() if val is Callable else val), _notes[i].kind)


func _clear() -> void:
	_live.clear()
	_notes.clear()
	for c in _box.get_children():
		_box.remove_child(c)
		c.queue_free()


func _rebuild() -> void:
	_clear()
	if target == null or not can_show(target):
		return
	for section in _collect(target):
		var body_rows: Array[Dictionary] = []
		for row in section.rows:
			if row.type == &"note":
				_notes.append(row)
			else:
				body_rows.append(row)
		if body_rows.is_empty():
			continue
		block_heading(_box, section.title)
		for row in body_rows:
			_box.add_child(InfoSectionView.make_row(row, _live))
	refresh()
