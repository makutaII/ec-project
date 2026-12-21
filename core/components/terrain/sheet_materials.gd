class_name SheetMaterials extends RefCounted

# XX claude-terra ATTN_31 TM4 (новый файл)
###################################
## Материалы заливки листа (ATTN_31 TM4). Запись это [путь файла цвета, оттенок html, повтор ю]; пустой путь: чистый цвет.
## Лист хранит запись сам, слоты палитры поля не занимаются. Материалы и текстуры общие для всех листов (кэш).
###################################

const ROUGH_PLAIN := 0.95

static var _materials := {}   # ключ записи -> StandardMaterial3D
static var _textures := {}    # путь -> ImageTexture или null


## Материал по записи. null: файла нет (лист остаётся со своим материалом стадии, запись не стирается)
static func material(rec: Array) -> StandardMaterial3D:
	if rec.size() < 3:
		return null
	var path := String(rec[0])
	var tint := Color.html(String(rec[1]))
	var tile := maxf(float(rec[2]), 0.1)
	var key := "%s|%s|%.2f" % [path, tint.to_html(false), tile]
	if _materials.has(key):
		return _materials[key]
	if not path.is_empty() and not MaterialLibrary.exists(path):
		push_warning("SheetMaterials: нет файла %s" % path)
		return null
	var m := StandardMaterial3D.new()
	m.albedo_color = tint
	m.roughness = ROUGH_PLAIN
	if not path.is_empty():
		m.albedo_texture = _texture(path)
		var np := MaterialLibrary.normal_path(path)
		if not np.is_empty():
			m.normal_enabled = true
			m.normal_texture = _texture(np)
			m.normal_scale = FieldView.normal_strength
		m.roughness = MaterialLibrary.roughness_of(path)
		m.uv1_triplanar = true
		m.uv1_world_triplanar = true
		m.uv1_scale = Vector3.ONE / tile
	_materials[key] = m
	return m


## Сила рельефа текстур изменилась (панель инструмента)
static func set_normal_strength(v: float) -> void:
	for m: StandardMaterial3D in _materials.values():
		m.normal_scale = v


static func _texture(path: String) -> ImageTexture:
	if not _textures.has(path):
		var img := MaterialLibrary.load_image(path)
		if img != null and not img.has_mipmaps():
			img.generate_mipmaps()
		_textures[path] = ImageTexture.create_from_image(img) if img != null else null
	return _textures[path]
