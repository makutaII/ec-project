class_name FieldMaterials extends Resource

# XX claude-terra 13.14 H4 (новый файл), H2b (палитра материалов из карточек кистей)
###################################
## Палитра материалов поверхности поля (ATTN_13 §13.14, H4, H2b). До MAX_SLOTS материалов на игру: текстура, оттенок, повтор.
## Узел поля хранит слот материала (TerrainField.MAT_SHIFT), шейдер берёт текстуру слота из Texture2DArray.
## Слоты 0..2 служебные: SLOT_BASE плоская поверхность (узлы без кисти), SLOT_CLIFF крутые склоны, SLOT_BED ложе трака (H5).
## Остальные слоты выдаются поверхностям кистей (TerrainBrush.surfaces) по порядку: карточки в brush_dirs по имени файла, поверхности
## по порядку в карточке; одинаковые (текстура, оттенок, повтор) делят слот, в том числе со служебными.
## Чтобы кисть получила свою текстуру, достаточно назначить texture в её поверхности. Новая текстура занимает свободный слот.
## TM3: палитра сохраняется в макете (palette_data, load_palette), поэтому новые карточки и текстуры старые макеты не перекрашивают.
## Начальный порядок берётся из каталога. Когда свободных слотов нет, занимается слот, не нужный полю (used_fn).
## Набор один на всю игру (data/terrain/field_materials.tres, его читает FieldView).
###################################

const PATH := "res://data/terrain/field_materials.tres"
const SLOT_BASE := 0
const SLOT_CLIFF := 1
const SLOT_BED := 2
const SLOT_FIRST := 3
const MAX_SLOTS := TerrainField.SLOT_COUNT
## Слоёв в массивах текстур: сначала LAYERS_MIN, дальше порциями по LAYERS_STEP, чтобы не занимать видеопамять под пустые слоты
const LAYERS_MIN := 16
const LAYERS_STEP := 8

## Плоская поверхность, на которую кисть не красит материалом (слот 0)
@export var base: FieldSurface
## Крутые склоны уходят в этот материал (слот 1)
@export var cliff: FieldSurface
## Ложе трака и фиксированная насыпь (слот 2)
@export var bed: FieldSurface
## Папки карточек, где ищутся кисти рельефа
@export var brush_dirs: PackedStringArray = ["res://data/terrain/brushes/"]
## Насколько рваной получается граница двух материалов (0 только плавный переход ячеек, 1 сильно рваная)
@export_range(0.0, 1.0, 0.05) var edge_noise := 0.35
## Частота шума границы, 1/ю (больше значение: мельче рваность)
@export_range(0.5, 8.0, 0.1) var edge_scale := 2.5
## Сторона слоя текстуры в массиве, пикс. Все текстуры приводятся к ней
@export_range(256, 2048, 256) var layer_size := 1024

## Палитра заменена целиком (новый или загруженный макет)
signal palette_reset
## Слот i получил другой материал
signal slot_changed(i: int)

## TM3. Callable() -> int: маска слотов, которые нельзя отдавать (поле, история отмены, выбранное в инструментах). Пусто: слоты не отдаются
var used_fn := Callable()
## TM3. Callable() -> int: маска слотов, которыми уже покрашено поле (без выбранного в инструментах)
var painted_fn := Callable()
## TM3. То же, что used_fn, но без истории отмены
var visible_fn := Callable()
## TM3. Последний выбор не нашёл свободного слота
var full := false
var _drafts := {}   # слот -> true: вариант оттенка или повтора, его можно переписать, пока им не красили

var _slots: Array[FieldSurface] = []
var _building := false
var _images := {}   # путь -> [Image цвета или null, Image нормалей или null, шероховатость]
var _warned := {}


## Общая палитра игры (ресурс кэшируется загрузчиком)
static func shared() -> FieldMaterials:
	return load(PATH) as FieldMaterials


## Палитра: служебные слоты и поверхности кистей. Строится один раз, set_brush_surfaces перестраивает
func slots() -> Array[FieldSurface]:
	if _slots.is_empty():
		set_brush_surfaces(_catalog_surfaces())
	return _slots


## Перестроить палитру из списка поверхностей кистей (каталог или тест)
func set_brush_surfaces(list: Array[FieldSurface]) -> void:
	_build(list)
	palette_reset.emit()


func _build(list: Array[FieldSurface]) -> void:
	_building = true
	_slots.clear()
	_drafts.clear()
	_slots.append(base if base != null else FieldSurface.new())
	_slots.append(cliff if cliff != null else FieldSurface.new())
	_slots.append(bed if bed != null else FieldSurface.new())
	_warned.clear()
	for s in list:
		if s != null:
			slot_of(s, true)
	_building = false


## TM3. Слоты от SLOT_FIRST для сейва: [путь, оттенок, повтор, класс рельефа, подпись]
func palette_data() -> Array:
	var res: Array = []
	var sl := slots()
	for i in range(SLOT_FIRST, sl.size()):
		var s := sl[i]
		res.append([s.source_path(), s.tint.to_html(true), s.tile, s.kind, s.label])
	return res


## TM3. Палитра из сейва. Пусто (новый макет или старый сейв): палитра из каталога.
## Массивы текстур перестраиваются (palette_reset), только если палитра действительно стала другой
func load_palette(data: Array) -> void:
	var before := palette_data() if not _slots.is_empty() else []
	if data.is_empty():
		_build(_catalog_surfaces())
	else:
		var none: Array[FieldSurface] = []
		_build(none)
		for item: Array in data:
			if _slots.size() >= MAX_SLOTS:
				break
			var s := FieldSurface.new()
			s.source = String(item[0])
			s.tint = Color.html(String(item[1]))
			s.tile = float(item[2])
			s.kind = int(item[3])
			s.label = String(item[4])
			_slots.append(s)   # без склейки: номера слотов записаны в узлах
	if palette_data() != before:
		palette_reset.emit()


## Слот поверхности. add: занять свободный слот, если такой материал ещё не в палитре. Нет места или поверхности: слот 0
func slot_of(s: FieldSurface, add := false) -> int:
	if s == null:
		return SLOT_BASE
	if _slots.is_empty() and not _building:
		slots()
	var key := s.material_key()
	for i in _slots.size():
		if _slots[i] == s or _slots[i].material_key() == key:
			return i
	if add:
		var at := _free_slot()
		if at >= 0:
			if at == _slots.size():
				_slots.append(s)
			else:
				_slots[at] = s
			if not _building:
				slot_changed.emit(at)
			return at
	if not _warned.has(key):
		_warned[key] = true
		push_warning("FieldMaterials: нет слота для поверхности %s (занято %d из %d), красим базовым" % [key, _slots.size(), MAX_SLOTS])
	return SLOT_BASE


func _free_slot() -> int:
	if _slots.size() < MAX_SLOTS:
		return _slots.size()
	if _building or not used_fn.is_valid():
		return -1
	# сначала слот, не нужный ни полю, ни отмене; затем нужный только отмене (после Ctrl+Z цвет тех мазков будет другим)
	for fn: Callable in [used_fn, visible_fn]:
		if not fn.is_valid():
			continue
		var used := int(fn.call())
		for i in range(SLOT_FIRST, MAX_SLOTS):
			if used & (1 << i) == 0:
				return i
	return -1


## TM3. Варианты списка «Материал»: чистый цвет и каждая текстура по одному разу (id это путь файла). Оттенок и повтор
## выбираются отдельно, поэтому варианты одной текстуры в списке не повторяются
func add_options(ids: Array, titles: Array, icons: Array) -> void:
	var have := {"": true}
	ids.append("")
	titles.append("Чистый цвет")
	icons.append(null)
	var paths: Array = []
	for e in MaterialLibrary.entries():
		paths.append(e.path)
	for s in slots():
		paths.append(s.source_path())   # служебные и карточные текстуры вне папок библиотеки, свои с пропавшим файлом
	for p: String in paths:
		if not have.has(p):
			have[p] = true
			ids.append(p)
			titles.append(MaterialLibrary.title_of(p))
			icons.append(MaterialLibrary.thumb(p))


## TM3. Слот по выбору в списке: номер как есть, путь занимает слот. -1: все слоты заняты тем, что лежит на поле
func choose(v: Variant) -> int:
	if typeof(v) != TYPE_STRING:
		return int(v)
	var s := FieldSurface.new()
	s.source = v
	var at := _find(s.material_key())
	if at < 0:
		at = slot_of(s, true)
		if _slots[at].material_key() != s.material_key():
			at = -1
	full = at < 0
	return at


## Подсказка под инструментом: пусто, пока материалов хватает
func full_note() -> String:
	return "Палитра макета занята: на поле уже %d материалов" % (MAX_SLOTS - SLOT_FIRST) if full else ""


func _find(key: String) -> int:
	for i in slots().size():
		if _slots[i].material_key() == key:
			return i
	return -1


## TM3. Слот того же материала с другим оттенком или повтором (from: исходный слот)
func variant_of(from: int, tint: Color, tile: float) -> int:
	var sl := slots()
	var base_s := sl[clampi(from, 0, sl.size() - 1)]
	var s := base_s.duplicate() as FieldSurface
	s.tint = tint
	s.tile = tile
	s.label = ""
	var same := _find(s.material_key())
	if same >= 0:
		return same
	# ползунок меняет значение много раз подряд: пока вариантом не красили, переписываем тот же слот
	if _drafts.has(from) and painted_fn.is_valid() and int(painted_fn.call()) & (1 << from) == 0:
		_slots[from] = s
		slot_changed.emit(from)
		return from
	var at := slot_of(s, true)
	full = _slots[at].material_key() != s.material_key()
	if full:
		return from
	_drafts[at] = true
	return at


## Подпись слота для списка в панели: подпись поверхности (label) или имя файла текстуры без суффикса _Color, или «Материал N»
func slot_title(i: int) -> String:
	var sl := slots()
	if i < 0 or i >= sl.size():
		return "-"
	var s := sl[i]
	var name := s.label
	if name.is_empty() and not s.source_path().is_empty():
		name = MaterialLibrary.title_of(s.source_path())
	if name.is_empty():
		name = "Материал %d" % i
	return "%d: %s" % [i, name]


func _catalog_surfaces() -> Array[FieldSurface]:
	var res: Array[FieldSurface] = []
	for dir in brush_dirs:
		for path in EntityCatalogProvider.list_resources(dir):
			var es := load(path) as EntitySetting
			if es == null:
				continue
			for c in es.components:
				var tb := c as TerrainBrush
				if tb != null:
					for s in tb.surfaces:
						if s != null:
							res.append(s)
	return res


## Выставить параметры шейдера поверхности поля (field_surface.gdshader): массивы цвета и нормалей, оттенки, повторы, шероховатость.
## Слоёв layer_count(): новый материал в их пределах заменяет один слой (update_slot), а не весь массив
func apply(mat: ShaderMaterial) -> void:
	var colors: Array[Image] = []
	var normals: Array[Image] = []
	var white := _filled(Color.WHITE)
	var flat := _filled(Color(0.5, 0.5, 1.0))
	var sl := slots()
	for i in layer_count():
		var pair: Array = _layers(sl[i]) if i < sl.size() else [null, null]
		colors.append(pair[0] if pair[0] != null else white)
		normals.append(pair[1] if pair[1] != null else flat)
	var arr := Texture2DArray.new()
	var narr := Texture2DArray.new()
	if arr.create_from_images(colors) != OK or narr.create_from_images(normals) != OK:
		push_error("FieldMaterials: массив текстур не создан")
		return
	mat.set_shader_parameter("texs", arr)
	mat.set_shader_parameter("nrms", narr)
	_apply_values(mat)
	mat.set_shader_parameter("slot_cliff", SLOT_CLIFF)
	mat.set_shader_parameter("blend_max", FieldSurface.BLEND_MAX)
	mat.set_shader_parameter("edge_noise", edge_noise)
	mat.set_shader_parameter("edge_scale", edge_scale)


## Сколько слоёв нужно массивам под нынешнюю палитру
func layer_count() -> int:
	return clampi(ceili(float(slots().size()) / LAYERS_STEP) * LAYERS_STEP, LAYERS_MIN, MAX_SLOTS)


## TM3. Заменить один слой после slot_changed
func update_slot(mat: ShaderMaterial, i: int) -> void:
	var arr := mat.get_shader_parameter("texs") as Texture2DArray
	var narr := mat.get_shader_parameter("nrms") as Texture2DArray
	if arr == null or narr == null or i >= arr.get_layers():
		apply(mat)
		return
	var pair := _layers(slots()[i])
	arr.update_layer(pair[0] if pair[0] != null else _filled(Color.WHITE), i)
	narr.update_layer(pair[1] if pair[1] != null else _filled(Color(0.5, 0.5, 1.0)), i)
	_apply_values(mat)


## Материал, которым слот рисуется: без файла (убран у игрока) это базовый, ссылка в палитре остаётся
func _shown(s: FieldSurface) -> FieldSurface:
	if s.texture != null or s.source.is_empty() or MaterialLibrary.exists(s.source):
		return s
	if not _warned.has(s.source):
		_warned[s.source] = true
		push_warning("FieldMaterials: нет файла %s, показан базовый материал" % s.source)
	return _slots[SLOT_BASE]


func _apply_values(mat: ShaderMaterial) -> void:
	var sl := slots()
	var tints := PackedColorArray()
	var tiles := PackedFloat32Array()
	var roughs := PackedFloat32Array()
	for i in MAX_SLOTS:
		var s: FieldSurface = _shown(sl[i]) if i < sl.size() else null
		tints.append(s.tint if s != null else Color.WHITE)
		tiles.append(maxf(s.tile, 0.1) if s != null else 3.0)
		roughs.append(float(_maps(s.source_path())[2]) if s != null else MaterialLibrary.ROUGH_DEFAULT)
	mat.set_shader_parameter("tints", tints)
	mat.set_shader_parameter("tiles", tiles)
	mat.set_shader_parameter("roughs", roughs)


## [слой цвета или null, слой нормалей или null] поверхности
func _layers(s: FieldSurface) -> Array:
	var shown := _shown(s)
	var maps := _maps(shown.source_path())
	var color: Image = maps[0]
	if color == null and shown.texture != null:
		color = _fit(shown.texture.get_image())   # текстура без файла (создана в коде)
	return [color, maps[1]]


func _maps(path: String) -> Array:
	if path.is_empty():
		return [null, null, MaterialLibrary.ROUGH_DEFAULT]
	if not _images.has(path):
		_images[path] = [_fit(MaterialLibrary.load_image(path)), _fit(MaterialLibrary.load_image(MaterialLibrary.normal_path(path))), MaterialLibrary.roughness_of(path)]
	return _images[path]


func _size() -> int:
	return clampi(layer_size, 64, 4096)


## Картинка, приведённая к слою массива: layer_size x layer_size RGBA8 с мипами; null остаётся null
func _fit(src: Image) -> Image:
	if src == null or src.is_empty():
		return null
	var img := src.duplicate() as Image
	var size := _size()
	if img.is_compressed():
		img.decompress()
	if img.has_mipmaps():
		img.clear_mipmaps()
	img.convert(Image.FORMAT_RGBA8)
	if img.get_width() != size or img.get_height() != size:
		img.resize(size, size, Image.INTERPOLATE_LANCZOS)
	img.generate_mipmaps()
	return img


func _filled(c: Color) -> Image:
	var img := Image.create(_size(), _size(), false, Image.FORMAT_RGBA8)
	img.fill(c)
	img.generate_mipmaps()
	return img
