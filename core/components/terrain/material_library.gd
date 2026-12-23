class_name MaterialLibrary extends RefCounted

# XX claude-terra ATTN_31 TM3 (новый файл)
###################################
## Текстуры для поля и листов из папок игры и игрока (ATTN_31 TM3).
## Материал задаётся путём к файлу цвета. Соседние файлы с тем же именем дают карту нормалей (OpenGL) и шероховатость:
## <имя>_Color, <имя>_NormalGL или <имя>_Normal, <имя>_Roughness, <имя>_ORM или <имя>_Metallic_Roughness (шероховатость в G).
## Папки игры: GAME_DIRS и их подпапки. Папка игрока user://textures/: то же, а одиночная картинка в ней это материал только с цветом.
###################################

const GAME_DIRS: PackedStringArray = ["res://data/textures/track/", "res://data/textures/paint/", "res://data/textures/in_one/"]
const USER_DIR := "user://textures/"
const EXTS: PackedStringArray = ["webp", "png", "jpg", "jpeg"]
const ROUGH_DEFAULT := 0.95
## Список папок читается не чаще раза в это время: панель спрашивает его при каждом показе
const LIST_TTL_MSEC := 2000

static var _thumbs := {}   # путь -> ImageTexture или null
static var _listed: Array[Dictionary] = []
static var _listed_at := -LIST_TTL_MSEC


## Все материалы: [{path, title, user}], папки игры, затем игрока; внутри по названию
static func entries() -> Array[Dictionary]:
	if Time.get_ticks_msec() - _listed_at < LIST_TTL_MSEC and not _listed.is_empty():
		return _listed
	_listed_at = Time.get_ticks_msec()
	var res: Array[Dictionary] = []
	for dir in GAME_DIRS:
		_scan(dir, false, res, true)
	var own: Array[Dictionary] = []
	DirAccess.make_dir_recursive_absolute(USER_DIR)   # чтобы игроку было куда положить файлы
	_scan(USER_DIR, true, own, true)
	res.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return String(a.title) < String(b.title))
	own.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return String(a.title) < String(b.title))
	res.append_array(own)
	_listed = res
	return res


## Маленькая картинка материала для списка в панели, null если файла нет
static func thumb(path: String) -> Texture2D:
	if not _thumbs.has(path):
		var img := load_image(path)
		if img != null:
			if img.has_mipmaps():
				img.clear_mipmaps()
			img.resize(32, 32, Image.INTERPOLATE_BILINEAR)
		_thumbs[path] = ImageTexture.create_from_image(img) if img != null else null
	return _thumbs[path]


static func title_of(path: String) -> String:
	var name := path.get_file().get_basename()
	if name.to_lower() == "color":
		name = path.get_base_dir().get_file()
	name = name.replace("_Color", "").replace("_1K-WebP", "").replace("_1K-PNG", "")
	return ("своя: " + name) if path.begins_with("user://") else name


static func exists(path: String) -> bool:
	if path.is_empty():
		return false
	return ResourceLoader.exists(path) if path.begins_with("res://") else FileAccess.file_exists(path)


## Картинка файла без сжатия, null если файла нет или он не читается
static func load_image(path: String) -> Image:
	if not exists(path):
		return null
	var img: Image = null
	if path.begins_with("res://"):
		var tex := load(path) as Texture2D
		if tex != null:
			img = tex.get_image()
	else:
		img = Image.load_from_file(path)
	if img == null or img.is_empty():
		return null
	if img.is_compressed():
		img.decompress()
	return img


static func normal_path(color_path: String) -> String:
	return _sibling(color_path, ["NormalGL", "Normal"])


## Средняя шероховатость по карте рядом с файлом цвета; без карты ROUGH_DEFAULT
static func roughness_of(color_path: String) -> float:
	var channel := 0
	var p := _sibling(color_path, ["Roughness"])
	if p.is_empty():
		p = _sibling(color_path, ["ORM", "Metallic_Roughness"])
		channel = 1
	var img := load_image(p)
	if img == null:
		return ROUGH_DEFAULT
	if img.has_mipmaps():
		img.clear_mipmaps()
	img.convert(Image.FORMAT_RGBA8)
	img.resize(16, 16, Image.INTERPOLATE_BILINEAR)
	var sum := 0.0
	for y in 16:
		for x in 16:
			var c := img.get_pixel(x, y)
			sum += c.g if channel == 1 else c.r
	return clampf(sum / 256.0, 0.05, 1.0)


static func _sibling(color_path: String, suffixes: Array) -> String:
	if color_path.is_empty():
		return ""
	var dir := color_path.get_base_dir()
	var name := color_path.get_file().get_basename()
	for suf: String in suffixes:
		var base := suf.to_lower() if name.to_lower() == "color" else name.trim_suffix("_Color") + "_" + suf
		for ext in EXTS:
			var p := dir.path_join(base + "." + ext)
			if exists(p):
				return p
	return ""


static func _scan(dir: String, user: bool, res: Array[Dictionary], deeper: bool) -> void:
	var files: PackedStringArray
	var subs := PackedStringArray()
	if user:
		files = DirAccess.get_files_at(dir)
		subs = DirAccess.get_directories_at(dir)
	else:
		if not DirAccess.dir_exists_absolute(dir):
			return
		for n in ResourceLoader.list_directory(dir):   # работает и в собранной игре
			if n.ends_with("/"):
				subs.append(n.trim_suffix("/"))
			else:
				files.append(n)
	for f in files:
		if not EXTS.has(f.get_extension().to_lower()):
			continue
		var base := f.get_basename()
		var color := base.ends_with("_Color") or base.to_lower() == "color"
		if not color and user and dir == USER_DIR:
			var low := base.to_lower()
			color = not (low.contains("normal") or low.contains("rough") or low.ends_with("_orm"))
		if color:
			var p := dir.path_join(f)
			res.append({"path": p, "title": title_of(p), "user": user})
	if deeper:
		for s in subs:
			_scan(dir.path_join(s) + "/", user, res, false)
