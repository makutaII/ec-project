class_name InfoTerrainTab extends InfoTab

###########################
## Блок «Лист пенопласта» во вкладке «Вид»: стадия отделки (T7, XX claude-terra, U5a.3). Толщина листа переехала в «Настройки» (InfoFoamSettingsTab, W10p)
###########################
## Встроен в InfoVisualTab (embed), создаётся кодом. Виден только у настоящего листа (C_TerrainLayer без C_Ghost).
## Стадия: C_TerrainLayer.FoamStage. Размер, слои и уровни показывает вкладка «Сведения» (info_text).

const STAGE_NAMES := ["Сырой пенопласт", "Шпаклёвка", "Краска", "Трава"]

var _stage_option: OptionButton


func _setup() -> void:
	var box := make_page("Лист")
	var head := Label.new()
	head.text = "Отделка листа"
	head.theme_type_variation = &"LabelDim"
	box.add_child(head)
	var lbl := Label.new()
	lbl.text = "Стадия отделки листа"
	box.add_child(lbl)
	_stage_option = OptionButton.new()
	for n in STAGE_NAMES:
		_stage_option.add_item(n)
	_stage_option.item_selected.connect(_on_stage_selected)
	box.add_child(_stage_option)


func can_show(entity: Entity) -> bool:
	return _layer_of(entity) != null


static func _layer_of(entity: Entity) -> C_TerrainLayer:
	if entity == null or entity.has_comp(C_Ghost):
		return null
	return entity.get_comp(C_TerrainLayer) as C_TerrainLayer


func _get_terrain_layer() -> C_TerrainLayer:
	return _layer_of(target)


func _on_bind() -> void:
	var layer := _get_terrain_layer()
	if layer:
		_stage_option.select(layer.stage)


## Размер в плане, толщина и положение по уровням одной подписью (для вкладки «Сведения»).
## Пустая строка, если у цели нет настоящего листа
static func info_text(entity: Entity) -> String:
	var layer := _layer_of(entity)
	if layer == null:
		return ""
	var T: float = Global.settings.layer_height
	# XX claude-terra 13.2 B1: размер берем из контура листа, а не из TerrainConfig (лист может быть любой формы)
	var contour := entity.get_comp(C_Contour) as C_Contour
	var _size := Vector2.ZERO
	if contour:
		_size = contour.size()
	else:
		var tcfg := TerrainConfig.from_entity(entity)
		_size = tcfg.size if tcfg else Vector2.ZERO
	var base := roundi(layer.base_y() / T)
	var shape_text := ""
	if contour and not contour.is_rect():
		shape_text = "Вершин: %d, площадь: %.0f u²\n" % [contour.points.size(), contour.area()]
	return "Размер: %d × %d u\n%sСлоёв: %d (высота %.1f u)\nНижний уровень: %d, верхний: %d\nВырезов: %d" % [
		roundi(_size.x), roundi(_size.y), shape_text, layer.levels, layer.levels * T, base, base + layer.levels, layer.cuts.size()]


func _on_stage_selected(index: int) -> void:
	if _get_terrain_layer():
		target.send_event("on_terrain_stage_set", {"stage": index})
