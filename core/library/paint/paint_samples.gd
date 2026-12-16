class_name PaintSamples extends RefCounted

# XX claude-library (новый файл)
########################
## PaintSamples. Образцы кисти (ATTN_22 §22.7.2.1, шаг C2.3)
########################
## Образец это бесшовная текстура 256x256 RGBA: цвет и «пятнистость» (альфа). Кисть с образцом красит не плоским цветом,
## а цветом образца, который берётся по позиции на модели (triplanar в шейдере штампа), поэтому рисунок не рвётся на
## швах UV2 и не растягивается. Образец запекается в слой краски при штампе, формат слоя не меняется.
## Встроенные образцы рисуются кодом при первом обращении с фиксированным зерном (FastNoiseLite, точки и линии с заворотом). Все
## образцы **серые** (r = g = b, яркость от 0.5 до 1.0, альфа это рисунок): образец задаёт только узор, **цвет всегда даёт палитра**
## (в шейдере штампа образец умножается на цвет кисти), поэтому одним образцом красится любым цветом. HINT_COLORS это типовые цвета
## образцов (рыжий для ржавчины и т. п.): при выборе образца в панели кисти палитра переключается на такой цвет, его можно сменить.
## Свои образцы это картинки (png, jpg, webp) в папках USER_DIRS: каждый файл становится образцом с id "f:<имя файла>" и названием
## из имени. Картинка должна быть бесшовной (края стыкуются), серой или светлой (цветная при умножении на палитру искажается),
## альфа-канал это рисунок (без альфы образец сплошной). Картинки надписей и трафарета лежат в другой папке (PaintDecals).
## Список читается при входе в режим «Кисть» (refresh).

const SIZE := 256
const LEVEL := 3          ## с какого уровня правил (paint.level) образцы доступны
const ORDER := ["rust", "dirt", "soot", "wear", "streaks", "speckle", "chips", "crackle"]       # новые id только в конец: зерно образца зависит от номера в списке
const USER_DIRS := ["res://data/library/paint_samples", "user://library/paint_samples"]
const FILE_PREFIX := "f:"
const FILE_EXT := ["png", "jpg", "jpeg", "webp"]
## Типовой цвет образца: подставляется в палитру при выборе образца в панели кисти (цвет образцу всегда даёт палитра)
const HINT_COLORS := {
	"rust": Color(0.70, 0.33, 0.12), "dirt": Color(0.32, 0.25, 0.18), "soot": Color(0.08, 0.08, 0.09),
	"wear": Color(0.78, 0.78, 0.74), "streaks": Color(0.20, 0.17, 0.13),
	"speckle": Color(0.16, 0.13, 0.10), "chips": Color(0.62, 0.62, 0.58), "crackle": Color(0.10, 0.10, 0.11),
}
const NAMES := {
	"rust": "Ржавчина", "dirt": "Грязь", "soot": "Копоть", "wear": "Потёртость", "streaks": "Подтёки", "speckle": "Крапины", "chips": "Сколы краски", "crackle": "Трещины",
}

static var dirs: Array = USER_DIRS.duplicate()   # где искать свои образцы (тест подменяет)
static var _cache := {}      # id -> {image, texture}
static var _files := {}      # id файла -> путь
static var _file_tex := {}   # id файла -> Texture2D


static func has(id: String) -> bool:
	return ORDER.has(id) or _files.has(id)


## Все образцы по порядку: встроенные, затем файлы по имени
static func ids() -> Array[String]:
	var out: Array[String] = []
	for id in ORDER:
		out.append(id)
	var names := _files.keys()
	names.sort()
	for id in names:
		out.append(str(id))
	return out


static func title(id: String) -> String:
	if _files.has(id):
		return id.trim_prefix(FILE_PREFIX).replace("_", " ")
	return str(NAMES.get(id, ""))


## Перечитать папки со своими образцами (USER_DIRS). Убранные файлы пропадают, изменённые загружаются заново
static func refresh() -> void:
	var found := {}
	for dir in dirs:
		var da := DirAccess.open(str(dir))
		if da == null:
			continue
		for f in da.get_files():
			var name := f
			# в собранной игре картинки лежат как «имя.png.import» или «имя.png.remap»
			for suffix in [".import", ".remap"]:
				if name.ends_with(suffix):
					name = name.trim_suffix(suffix)
			if not FILE_EXT.has(name.get_extension().to_lower()):
				continue
			found[FILE_PREFIX + name.get_basename()] = str(dir).path_join(name)
	for id in _files.keys():
		if not found.has(id) or found[id] != _files[id]:
			_file_tex.erase(id)
	_files = found


## Путь картинки файлового образца ("" для встроенных)
static func file_path(id: String) -> String:
	return str(_files.get(id, ""))


## Картинка встроенного образца (RGBA8, SIZE x SIZE). null: id нет или образец из файла
static func image(id: String) -> Image:
	if not ORDER.has(id):
		return null
	return _entry(id)["image"]


## Текстура образца для шейдера (повторяется). null: id нет или файл не читается
static func texture(id: String) -> Texture2D:
	if _files.has(id):
		return _file_texture(id)
	if not ORDER.has(id):
		return null
	return _entry(id)["texture"]


static func _file_texture(id: String) -> Texture2D:
	if _file_tex.has(id):
		return _file_tex[id]
	var path := str(_files[id])
	var tex: Texture2D = null
	if path.begins_with("res://") and FileAccess.file_exists(path + ".import"):
		tex = ResourceLoader.load(path) as Texture2D           # картинка импортирована Godot
	if tex == null:
		# не импортированная (папка вне импорта, файл только что добавлен) или из user://: читается напрямую
		var img := Image.load_from_file(path)
		if img != null and not img.is_empty():
			tex = ImageTexture.create_from_image(img)
	_file_tex[id] = tex
	return tex


static func _entry(id: String) -> Dictionary:
	if not _cache.has(id):
		var img := _build(id)
		_cache[id] = {"image": img, "texture": ImageTexture.create_from_image(img)}
	return _cache[id]


## Бесшовный шум 0..1 (байты L8). freq: частота шума на пиксель
static func _noise(seed_value: int, freq: float, octaves: int) -> PackedByteArray:
	var n := FastNoiseLite.new()
	n.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	n.seed = seed_value
	n.frequency = freq
	n.fractal_type = FastNoiseLite.FRACTAL_FBM
	n.fractal_octaves = octaves
	return n.get_seamless_image(SIZE, SIZE).get_data()


static func _build(id: String) -> Image:
	var px := PackedByteArray()
	px.resize(SIZE * SIZE * 4)
	var seed_base := 4100 + ORDER.find(id) * 17
	var big := _noise(seed_base, 0.012, 4)         # крупные пятна
	var fine := _noise(seed_base + 1, 0.06, 3)     # мелкая зернистость
	match id:
		"rust":
			_fill_rust(px, big, fine)
		"dirt":
			_fill_dirt(px, big, fine)
		"soot":
			_fill_soot(px, big, fine)
		"wear":
			_fill_wear(px, big, seed_base)
		"streaks":
			_fill_streaks(px, big, _noise(seed_base + 2, 0.15, 2))
		"speckle":
			_fill_speckle(px, seed_base)
		"chips":
			_fill_chips(px, seed_base)
		"crackle":
			_fill_crackle(px, seed_base, fine)
	return Image.create_from_data(SIZE, SIZE, false, Image.FORMAT_RGBA8, px)


static func _put(px: PackedByteArray, i: int, c: Color, a: float) -> void:
	px[i * 4] = int(clampf(c.r, 0.0, 1.0) * 255.0 + 0.5)
	px[i * 4 + 1] = int(clampf(c.g, 0.0, 1.0) * 255.0 + 0.5)
	px[i * 4 + 2] = int(clampf(c.b, 0.0, 1.0) * 255.0 + 0.5)
	px[i * 4 + 3] = int(clampf(a, 0.0, 1.0) * 255.0 + 0.5)


## Серый тон образца: t от 0 (тёмный) до 1 (светлый) в серый от 0.5 до 1.0 (цвет потом даёт палитра умножением)
static func _grey(t: float) -> Color:
	var v := 0.5 + 0.5 * clampf(t, 0.0, 1.0)
	return Color(v, v, v)


## Ржавчина: зёрна разной яркости, неровными пятнами (рыжий цвет даёт палитра, HINT_COLORS)
static func _fill_rust(px: PackedByteArray, big: PackedByteArray, fine: PackedByteArray) -> void:
	for i in SIZE * SIZE:
		var f1 := big[i] / 255.0
		var f2 := fine[i] / 255.0
		_put(px, i, _grey(f2 * (0.75 + 0.25 * f1)), smoothstep(0.42, 0.62, f1) * (0.65 + 0.35 * f2))


## Грязь: плотная по большей части площади, зерно разной яркости (коричневый цвет даёт палитра)
static func _fill_dirt(px: PackedByteArray, big: PackedByteArray, fine: PackedByteArray) -> void:
	for i in SIZE * SIZE:
		var f1 := big[i] / 255.0
		var f2 := fine[i] / 255.0
		_put(px, i, _grey(1.0 - f2), 0.4 + 0.6 * smoothstep(0.3, 0.7, f1))


## Копоть: мягкие облака, почти однотонные (тёмный цвет даёт палитра)
static func _fill_soot(px: PackedByteArray, big: PackedByteArray, fine: PackedByteArray) -> void:
	for i in SIZE * SIZE:
		var f1 := big[i] / 255.0
		var f2 := fine[i] / 255.0
		_put(px, i, _grey(0.6 + 0.4 * f2), 0.9 * smoothstep(0.3, 0.7, f1))


## Потёртость: тонкие царапины (линии с заворотом через край) и слабое общее пятно; тон светлый однородный (цвет металла даёт палитра)
static func _fill_wear(px: PackedByteArray, big: PackedByteArray, seed_value: int) -> void:
	var metal := Color(1.0, 1.0, 1.0)
	var alpha := PackedFloat32Array()
	alpha.resize(SIZE * SIZE)
	for i in SIZE * SIZE:
		alpha[i] = 0.12 * smoothstep(0.35, 0.75, big[i] / 255.0)
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value
	for k in 90:
		var x := rng.randf() * SIZE
		var y := rng.randf() * SIZE
		var ang := rng.randf_range(-0.5, 0.5) + (PI * 0.5 if rng.randf() < 0.25 else 0.0)
		var len_px := rng.randf_range(16.0, 70.0)
		var strength := rng.randf_range(0.55, 0.95)
		var d := Vector2(cos(ang), sin(ang))
		var s := 0.0
		while s < len_px:
			var ix := posmod(int(x + d.x * s), SIZE)
			var iy := posmod(int(y + d.y * s), SIZE)
			var idx := iy * SIZE + ix
			alpha[idx] = maxf(alpha[idx], strength * (1.0 - s / len_px * 0.5))
			s += 0.5
	for i in SIZE * SIZE:
		_put(px, i, metal, alpha[i])


## Крапины: частые мелкие точки разной яркости (брызги, оспины); точки с заворотом через край, поэтому бесшовно
static func _fill_speckle(px: PackedByteArray, seed_value: int) -> void:
	var alpha := PackedFloat32Array()
	var tone := PackedFloat32Array()
	alpha.resize(SIZE * SIZE)
	tone.resize(SIZE * SIZE)
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value
	for k in 1500:
		var cx := rng.randf() * SIZE
		var cy := rng.randf() * SIZE
		var r := rng.randf_range(0.8, 2.6)
		var t := rng.randf()
		for dy in range(-3, 4):
			for dx in range(-3, 4):
				var ix := int(floor(cx)) + dx
				var iy := int(floor(cy)) + dy
				var a := clampf(r + 0.5 - Vector2(ix + 0.5 - cx, iy + 0.5 - cy).length(), 0.0, 1.0)
				var idx := posmod(iy, SIZE) * SIZE + posmod(ix, SIZE)
				if a > alpha[idx]:
					alpha[idx] = a
					tone[idx] = t
	for i in SIZE * SIZE:
		_put(px, i, _grey(tone[i]), alpha[i])


## Сколы краски: редкие островки неправильной формы с резким краем (3-5 пересекающихся кругов), тон разный
static func _fill_chips(px: PackedByteArray, seed_value: int) -> void:
	var alpha := PackedFloat32Array()
	var tone := PackedFloat32Array()
	alpha.resize(SIZE * SIZE)
	tone.resize(SIZE * SIZE)
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_value
	for k in 120:
		var bx := rng.randf() * SIZE
		var by := rng.randf() * SIZE
		var t := rng.randf()
		for part in rng.randi_range(3, 5):
			var cx := bx + rng.randf_range(-6.0, 6.0)
			var cy := by + rng.randf_range(-6.0, 6.0)
			var r := rng.randf_range(2.0, 6.5)
			var reach := int(ceil(r)) + 1
			for dy in range(-reach, reach + 1):
				for dx in range(-reach, reach + 1):
					var ix := int(floor(cx)) + dx
					var iy := int(floor(cy)) + dy
					var a := clampf((r - Vector2(ix + 0.5 - cx, iy + 0.5 - cy).length()) * 2.0 + 0.5, 0.0, 1.0)    # край в один пиксель
					var idx := posmod(iy, SIZE) * SIZE + posmod(ix, SIZE)
					if a > alpha[idx]:
						alpha[idx] = a
						tone[idx] = t
	for i in SIZE * SIZE:
		_put(px, i, _grey(tone[i]), alpha[i])


## Трещины: сеть тонких линий по границам ячеек (клеточный шум, расстояние до границы), тон вдоль линий разный
static func _fill_crackle(px: PackedByteArray, seed_value: int, fine: PackedByteArray) -> void:
	var n := FastNoiseLite.new()
	n.noise_type = FastNoiseLite.TYPE_CELLULAR
	n.seed = seed_value
	n.frequency = 0.022
	n.cellular_jitter = 0.9
	n.cellular_return_type = FastNoiseLite.RETURN_DISTANCE2_SUB
	n.fractal_type = FastNoiseLite.FRACTAL_NONE
	var cells := n.get_seamless_image(SIZE, SIZE).get_data()
	for i in SIZE * SIZE:
		var edge := 1.0 - smoothstep(0.0, 0.10, cells[i] / 255.0)      # 1 на границе ячеек, 0 внутри
		_put(px, i, _grey(0.3 + 0.7 * fine[i] / 255.0), edge)


## Подтёки: вертикальные полосы разной плотности (ось v образца вдоль вертикали модели на боковых гранях); тёмный цвет даёт палитра
static func _fill_streaks(px: PackedByteArray, big: PackedByteArray, streak: PackedByteArray) -> void:
	for y in SIZE:
		for x in SIZE:
			var i := y * SIZE + x
			var s := smoothstep(0.5, 0.78, streak[x] / 255.0)      # полоса задана колонкой x
			var f1 := big[i] / 255.0
			_put(px, i, _grey(1.0 - f1), s * (0.3 + 0.7 * f1))
