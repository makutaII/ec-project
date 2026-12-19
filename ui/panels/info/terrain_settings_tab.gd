class_name InfoFoamSettingsTab extends InfoTab

# XX claude-ui W10p (новый файл)
###########################
## Блок «Лист пенопласта» во вкладке «Настройки»: толщина листа (T7, XX claude-terra 13.2 B4, ATTN_23 W10p)
###########################
## Встроен в InfoSettingsTab (embed). Виден только у настоящего листа (C_TerrainLayer без C_Ghost). Стадия отделки осталась во вкладке «Вид»
## (InfoTerrainTab). Причина отказа в изменении толщины идёт в подвал вкладки.

var _levels_spin: SpinBox


func _setup() -> void:
	var box := make_page("Лист")
	block_heading(box, "Лист пенопласта")
	# XX claude-terra 13.2 B4: толщина листа в слоях (верх растёт, низ на месте)
	var row := HBoxContainer.new()
	var row_lbl := Label.new()
	row_lbl.text = "Толщина, слоёв  "
	row.add_child(row_lbl)
	_levels_spin = SpinBox.new()
	_levels_spin.min_value = 1
	_levels_spin.max_value = C_TerrainLayer.MAX_LEVELS
	_levels_spin.step = 1
	_levels_spin.rounded = true
	_levels_spin.tooltip_text = "Верх листа растёт, низ остаётся на месте"
	_levels_spin.value_changed.connect(_on_levels_changed)
	row.add_child(_levels_spin)
	box.add_child(row)


func can_show(entity: Entity) -> bool:
	return InfoTerrainTab._layer_of(entity) != null


## Толщина меняется ручками и инструментами: поле следует за ней, пока в нём не идёт ввод
func refresh() -> void:
	var layer := InfoTerrainTab._layer_of(target)
	if layer:
		set_spin(_levels_spin, layer.levels)


func _on_bind() -> void:
	var layer := InfoTerrainTab._layer_of(target)
	if layer:
		footer_message(&"terrain", "")
		_levels_spin.set_value_no_signal(layer.levels)


## XX claude-terra 13.2 B4. Толщина из SpinBox: C_TerrainLayer либо принимает, либо пишет причину отказа в "error"
func _on_levels_changed(value: float) -> void:
	var layer := InfoTerrainTab._layer_of(target)
	if layer == null:
		return
	var d := {"levels": int(value)}
	target.send_event("on_terrain_levels_set", d)
	footer_message(&"terrain", String(d.get("error", "")), &"bad")
	_levels_spin.set_value_no_signal(layer.levels)   # при отказе вернёт в поле прежнее значение
