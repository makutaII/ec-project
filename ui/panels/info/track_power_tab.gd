class_name InfoTrackPowerTab extends InfoTab

# XX claude-ui W10n (новый файл)
###########################
## Блок «Питание трака» во вкладке «Настройки» (ATTN_23 W10n, D-13): то, что у рельсового трака меняют руками.
###########################
## Бывшие элементы вкладки «Сеть» (D1, D6): клипса питания, номер контура клипа, «Поменять полярность», изостыки и датчик занятости.
## «Сеть» теперь только читается: контур, напряжение, полярность, состояние цепи и сброс защиты (подвал) остались там.
## Пояснения лежат в подсказках элементов. После каждого действия «Сеть» обновляется сигналом PGM.power_tab_updated.

var _clip: CheckButton
var _contour: OptionButton
var _rev_box: CheckBox
var _gap_title: Label
var _gap_row: HFlowContainer
var _gap_boxes: Array[CheckBox] = []
## Для какой сущности построены чекбоксы изостыков
var _gap_for: Entity
var _sensor_box: CheckBox
## Идёт программная расстановка виджетов: сигналы не обрабатываем
var _syncing := false
## Состав списка контуров: список пересобирается, только когда он изменился (не закрывать открытый список раз в 0,1 с)
var _list_key := ""


func _setup() -> void:
	var box := make_page("Питание трака")
	block_heading(box, "Питание трака")

	_clip = CheckButton.new()
	_clip.text = "Клипса питания"
	_clip.tooltip_text = "Подаёт питание от выбранного вывода пульта на этот трак. Клип можно поставить и на уже питаемый трак: это второй питающий провод цепи"
	_clip.toggled.connect(_on_clip_toggled)
	box.add_child(_clip)

	var row := HBoxContainer.new()
	box.add_child(row)
	var caption := Label.new()
	caption.text = "Номер: "
	row.add_child(caption)
	_contour = OptionButton.new()
	_contour.tooltip_text = "Вывод пульта, от которого питается клип. Меняется, когда клипса включена"
	_contour.item_selected.connect(_on_contour_selected)
	row.add_child(_contour)

	_rev_box = CheckBox.new()
	_rev_box.text = "Поменять полярность"
	_rev_box.tooltip_text = "Меняет полярность проводов клипа"
	_rev_box.toggled.connect(_on_reversed_toggled)
	box.add_child(_rev_box)

	_gap_title = Label.new()
	_gap_title.text = "Изостыки"
	_gap_title.mouse_filter = Control.MOUSE_FILTER_PASS
	_gap_title.tooltip_text = "Разрыв цепи на стыке трака. Доступен и без клипа"
	box.add_child(_gap_title)
	_gap_row = HFlowContainer.new()
	box.add_child(_gap_row)

	_sensor_box = CheckBox.new()
	_sensor_box.text = "Датчик занятости участка"
	_sensor_box.tooltip_text = "Сообщает, что на участке есть вагон. Состояние участка видно во вкладке «Сеть»"
	_sensor_box.toggled.connect(_on_sensor_toggled)
	box.add_child(_sensor_box)


func can_show(entity: Entity) -> bool:
	return entity != null and not entity.has_comp(C_Ghost) and entity.has_comp(C_PowerTrack)


func _on_bind() -> void:
	_gap_for = null
	_update_block()


func refresh() -> void:
	_update_block()


## Положение виджетов по компонентам трака
func _update_block() -> void:
	if target == null:
		return
	var track := target.get_comp(C_PowerTrack) as C_PowerTrack
	if track == null:
		return
	var clip := target.get_comp(C_PowerClip) as C_PowerClip
	_syncing = true
	_clip.set_pressed_no_signal(clip != null)
	_contour.disabled = clip == null   # номер меняется только у клипа
	_fill_contours(clip.net_id if clip else track.net_id)
	_rev_box.visible = clip != null
	if clip != null:
		_rev_box.set_pressed_no_signal(clip.reversed)
	_sensor_box.set_pressed_no_signal(target.has_comp(C_OccupancySensor))

	# Изостыки: чекбокс на каждый сокет (пересобираются при смене цели)
	var sock := target.get_comp(C_Socket) as C_Socket
	var count: int = sock.sockets.size() if sock else 0
	if _gap_for != target or _gap_boxes.size() != count:
		_rebuild_gap_boxes(sock, count)
	for i in _gap_boxes.size():
		_gap_boxes[i].set_pressed_no_signal(sock.is_gap(i))
	var gaps_on: bool = PGM.rules.gaps_enabled   # D7: при gaps_enabled = false изостыки скрыты
	_gap_title.visible = count > 0 and gaps_on
	_gap_row.visible = count > 0 and gaps_on
	_syncing = false


## Номера выводов: у цепи может быть несколько фидеров, занятый номер отмечается, но выбирается.
## D2: список выводов всех источников («Вывод 3», у dual «Вывод 11 · A»)
func _fill_contours(current_id: int) -> void:
	var occupied := PGM.get_occupied_contours()
	var ids: Array[int] = [0]
	var texts: PackedStringArray = ["0: Отключено"]
	for i in PGM.all_labels():
		var text := PGM.label_text(i)
		text += " (занят)" if (i != current_id and i in occupied) else " (свободен)"
		ids.append(i)
		texts.append(text)
	var key := "%d|%s" % [current_id, "|".join(texts)]
	if key == _list_key:
		return
	_list_key = key
	_contour.clear()
	for k in ids.size():
		_contour.add_item(texts[k], ids[k])
	for k in _contour.item_count:
		if _contour.get_item_id(k) == current_id:
			_contour.select(k)
			break


func _rebuild_gap_boxes(sock: C_Socket, count: int) -> void:
	for b in _gap_boxes:
		if is_instance_valid(b):
			_gap_row.remove_child(b)   # queue_free оставляет узел в дереве до конца кадра
			b.queue_free()
	_gap_boxes.clear()
	_gap_for = target
	for i in count:
		var box := CheckBox.new()
		box.text = "%d: %s" % [i, sock.socket_label(i)]
		box.toggled.connect(_on_gap_toggled.bind(i))
		_gap_row.add_child(box)
		_gap_boxes.append(box)


## Сеть и подвал «Сети» перечитывают состояние
func _notify() -> void:
	PGM.power_tab_updated.emit()
	_update_block()


func _on_clip_toggled(pressed: bool) -> void:
	if _syncing or target == null or not target.has_comp(C_PowerTrack):
		return
	# Выбор контура: трак уже в цепи (второй фидер), иначе номер из списка (0 = первый свободный)
	var contour: int = (target.get_comp(C_PowerTrack) as C_PowerTrack).net_id
	if contour == 0:
		contour = _contour.get_item_id(_contour.selected) if _contour.selected >= 0 else 0
	# Менеджер проверит и создаст (0 если свободных номеров нет)
	contour = PGM.create_power_clip(target, contour, pressed)
	if pressed and contour == 0:
		_clip.set_pressed_no_signal(false)
	_notify()


func _on_contour_selected(index: int) -> void:
	if _syncing or target == null:
		return
	var clip := target.get_comp(C_PowerClip) as C_PowerClip
	if clip == null:
		return
	var new_id := _contour.get_item_id(index)
	if clip.net_id == new_id:
		return
	clip.set_contour(new_id)
	# Вешаем на трак новый контур (пересчет сети поправит остальные траки)
	(target.get_comp(C_PowerTrack) as C_PowerTrack).net_id = new_id
	PGM.request_recalculate()
	_notify()


func _on_reversed_toggled(on: bool) -> void:
	if _syncing or target == null:
		return
	var clip := target.get_comp(C_PowerClip) as C_PowerClip
	if clip:
		clip.set_reversed(on)
	_notify()


func _on_gap_toggled(on: bool, socket_index: int) -> void:
	if _syncing or target == null:
		return
	var sock := target.get_comp(C_Socket) as C_Socket
	if sock:
		sock.set_gap(socket_index, on)
	_notify()


## D6: датчик занятости участка
func _on_sensor_toggled(on: bool) -> void:
	if _syncing or target == null:
		return
	if on and not target.has_comp(C_OccupancySensor):
		target.add_component(C_OccupancySensor.new())
	elif not on:
		target.remove_component(C_OccupancySensor)
	_notify()
