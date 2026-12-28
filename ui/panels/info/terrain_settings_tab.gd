class_name InfoFoamSettingsTab extends InfoTab

# XX claude-ui W10p (новый файл)
###########################
## Блок «Лист пенопласта» во вкладке «Настройки»: толщина листа (T7, XX claude-terra 13.2 B4, ATTN_23 W10p)
###########################
## Встроен в InfoSettingsTab (embed). Виден только у настоящего листа (C_TerrainLayer без C_Ghost). Стадия отделки осталась во вкладке «Вид»
## (InfoTerrainTab). Причина отказа в изменении толщины идёт в подвал вкладки.

## Вид блока в сцене layouts/blocks/foam_settings.tscn (ATTN_17 §17.10, IP5): положение, подписи, подсказки
const LAYOUT := preload("res://ui/panels/info/layouts/blocks/foam_settings.tscn")

var _levels_spin: SpinBox
var _wall_row: Control
var _wall_spin: SpinBox
var _batter_box: Control
var _side_opt: OptionButton
var _batter_spin: SpinBox
var _sides: Array = []


func _setup() -> void:
	var layout := make_layout_block(LAYOUT)
	_levels_spin = layout.get_node("%Levels") as SpinBox
	_levels_spin.min_value = 1
	_levels_spin.max_value = C_TerrainLayer.MAX_LEVELS
	_levels_spin.step = 1
	_levels_spin.rounded = true
	_levels_spin.value_changed.connect(_on_levels_changed)
	_wall_row = layout.get_node("%WallRow") as Control
	_wall_spin = layout.get_node("%Wall") as SpinBox
	# ATTN_31 TM5: толщина стены (только у листа с флагом «Стена»)
	_wall_spin.min_value = C_TerrainLayer.WALL_THICK_MIN
	_wall_spin.max_value = C_TerrainLayer.WALL_THICK_MAX
	_wall_spin.step = 0.5
	_wall_spin.value_changed.connect(_on_wall_changed)
	_batter_box = layout.get_node("%BatterRow") as Control
	_side_opt = layout.get_node("%Side") as OptionButton
	_side_opt.clear()   # в сцене образец
	_side_opt.focus_mode = Control.FOCUS_NONE
	_side_opt.item_selected.connect(_on_side_selected)
	_batter_spin = layout.get_node("%Batter") as SpinBox
	_batter_spin.min_value = 0.0
	_batter_spin.max_value = C_TerrainLayer.BATTER_MAX
	_batter_spin.step = 1.0
	_batter_spin.suffix = "°"
	_batter_spin.value_changed.connect(_on_batter_changed)


func can_show(entity: Entity) -> bool:
	return InfoTerrainTab._layer_of(entity) != null


## Толщина меняется ручками и инструментами: поле следует за ней, пока в нём не идёт ввод
func refresh() -> void:
	var layer := InfoTerrainTab._layer_of(target)
	if layer:
		set_spin(_levels_spin, layer.levels)
		_wall_row.visible = layer.wall
		if layer.wall and layer.wall_thickness() > 0.0:
			set_spin(_wall_spin, layer.wall_thickness())
		_batter_box.visible = layer.wall
		if layer.wall:
			_fill_sides(layer)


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


func _on_wall_changed(value: float) -> void:
	var layer := InfoTerrainTab._layer_of(target)
	if layer == null or not layer.wall or is_equal_approx(value, layer.wall_thickness()):
		return
	footer_message(&"terrain", layer.set_wall_thickness(value), &"bad")
	if layer.wall_thickness() > 0.0:
		_wall_spin.set_value_no_signal(layer.wall_thickness())


## Список граней пересобирается, только когда изменился их набор
func _fill_sides(layer: C_TerrainLayer) -> void:
	_sides = layer.wall_sides()
	var same := _side_opt.item_count == _sides.size()
	for i in _sides.size():
		if same and _side_opt.get_item_text(i) != String(_sides[i][0]):
			same = false
	if not same:
		_side_opt.clear()
		for s: Array in _sides:
			_side_opt.add_item(String(s[0]))
	if _side_opt.selected >= 0 and _side_opt.selected < _sides.size():
		set_spin(_batter_spin, layer.edge_batter(_sides[_side_opt.selected][1]))


func _on_side_selected(i: int) -> void:
	var layer := InfoTerrainTab._layer_of(target)
	if layer == null or i >= _sides.size():
		return
	layer.flash_edges(_sides[i][1])
	_batter_spin.set_value_no_signal(layer.edge_batter(_sides[i][1]))


func _on_batter_changed(value: float) -> void:
	var layer := InfoTerrainTab._layer_of(target)
	if layer == null or not layer.wall or _side_opt.selected < 0 or _side_opt.selected >= _sides.size():
		return
	footer_message(&"terrain", layer.set_batter(_sides[_side_opt.selected][1], value), &"bad")
