class_name SheetPaint extends RefCounted

# XX claude-terra ATTN_31 TM7a (новый файл)
###################################
## Мазки краски по листу (ATTN_31 TM7a). У листа нет развёртки, краска лежит в пяти проекциях местных координат:
## верх (x, z), стороны ±X (z, y) и ±Z (x, y). Грань берёт проекцию по своей нормали; параллельные грани одного
## направления делят краску. Краска привязана к форме (sig): после смены формы не показывается.
## TM7b: у пикселя есть цвет (RGB оттенок, A покрытие) и номер материала листа (mats); 0 это чистый цвет. Текстуры
## накладывает шейдер с повтором, поэтому чёткость текстуры не зависит от RES.
###################################

enum { TOP, PX, NX, PZ, NZ }

const RES := 8.0        # пикселей на ю
const PX_MIN := 8
const PX_MAX := 1024
## Материалов на одном листе, вместе с чистым цветом
const MATS_MAX := 8
## Слоёв в общих массивах текстур всех листов и сторона слоя
const LAYERS_MAX := 32
const LAYER_PX := 512

static var _paths: Array[String] = [""]   # слой массива -> путь файла цвета; номера только добавляются
static var _arr: Texture2DArray
static var _narr: Texture2DArray
static var _rough := PackedFloat32Array([0.9])
static var _built := 0

var sig := ""
var lo := Vector3.ZERO
var size := Vector3.ONE
var images := {}        # проекция -> Image RGBA8
var textures := {}      # проекция -> ImageTexture
var indices := {}       # проекция -> Image R8: номер материала в mats
var index_textures := {}
var mats: Array = [["", 1.0]]   # [путь, повтор ю]
var full := false       # последний мазок не нашёл места для материала


## Проекция по местной нормали; -1: низ, его не красят
static func plane_of(n: Vector3) -> int:
	if n.y > 0.75:
		return TOP
	if n.y < -0.75:
		return -1
	if absf(n.x) > absf(n.z):
		return PX if n.x > 0.0 else NX
	return PZ if n.z > 0.0 else NZ


static func _uv(v: Vector3, plane: int) -> Vector2:
	if plane == TOP:
		return Vector2(v.x, v.z)
	if plane == PX or plane == NX:
		return Vector2(v.z, v.y)
	return Vector2(v.x, v.y)


## Начать заново под форму p_sig с габаритом box (местный)
func reset(p_sig: String, box: AABB) -> void:
	sig = p_sig
	lo = box.position
	size = box.size.max(Vector3(0.1, 0.1, 0.1))
	images.clear()
	textures.clear()
	indices.clear()
	index_textures.clear()
	mats = [["", 1.0]]


## Номер материала в листе; -1: мест нет
func _mat_index(path: String, tile: float) -> int:
	if path.is_empty():
		return 0
	for i in mats.size():
		if mats[i][0] == path and is_equal_approx(mats[i][1], tile):
			return i
	if mats.size() >= MATS_MAX:
		return -1
	mats.append([path, tile])
	return mats.size() - 1


## Круглое пятно радиуса r (ю) в точке p с нормалью n. erase: снимать краску. true, если что-то изменилось
func stamp(p: Vector3, n: Vector3, r: float, color: Color, opacity: float, erase: bool, path := "", tile := 3.0) -> bool:
	var plane := plane_of(n)
	if plane < 0 or r <= 0.0 or opacity <= 0.0:
		return false
	var ext := _uv(size, plane)
	var mat := 0 if erase else _mat_index(path, tile)
	full = mat < 0
	if full:
		return false
	var img := images.get(plane) as Image
	if img == null:
		if erase:
			return false
		img = Image.create(clampi(ceili(ext.x * RES), PX_MIN, PX_MAX), clampi(ceili(ext.y * RES), PX_MIN, PX_MAX), false, Image.FORMAT_RGBA8)
		images[plane] = img
	var idx := indices.get(plane) as Image
	if idx == null:
		idx = Image.create(img.get_width(), img.get_height(), false, Image.FORMAT_R8)
		indices[plane] = idx
	var w := img.get_width()
	var h := img.get_height()
	var scale_ := Vector2(float(w) / ext.x, float(h) / ext.y)
	var c := _uv(p - lo, plane)
	var feather := maxf(r * 0.3, 0.5 / RES)
	var changed := false
	var reach := r + 2.0 / RES   # кайма вокруг пятна получает цвет без покрытия, иначе фильтрация даёт тёмный ободок
	for y in range(maxi(floori((c.y - reach) * scale_.y), 0), mini(ceili((c.y + reach) * scale_.y), h)):
		for x in range(maxi(floori((c.x - reach) * scale_.x), 0), mini(ceili((c.x + reach) * scale_.x), w)):
			var d := Vector2((float(x) + 0.5) / scale_.x, (float(y) + 0.5) / scale_.y).distance_to(c)
			var a := clampf((r - d) / feather, 0.0, 1.0) * clampf(opacity, 0.0, 1.0)
			if a <= 0.0:
				if not erase and d < reach and img.get_pixel(x, y).a <= 0.0:
					img.set_pixel(x, y, Color(color.r, color.g, color.b, 0.0))
					idx.set_pixel(x, y, Color8(mat, 0, 0))
				continue
			var old := img.get_pixel(x, y)
			var res := old
			var was := idx.get_pixel(x, y).r8
			var now := was
			if erase:
				res.a = old.a * (1.0 - a)
			else:
				var out_a := a + old.a * (1.0 - a)
				if old.a < 0.05:
					res = color
					now = mat
				elif was == mat:
					res = old.lerp(color, a / out_a)
				elif a >= 0.5:   # между двумя материалами граница чёткая, по середине мягкого края пятна
					res = color
					now = mat
				res.a = out_a
			if res != old or now != was:
				img.set_pixel(x, y, res)
				idx.set_pixel(x, y, Color8(now, 0, 0))
				changed = true
	if changed:
		_upload(plane)
	return changed


func _upload(plane: int) -> void:
	var img := images[plane] as Image
	var tex := textures.get(plane) as ImageTexture
	if tex == null:
		textures[plane] = ImageTexture.create_from_image(img)
	else:
		tex.update(img)
	var idx := indices.get(plane) as Image
	if idx == null:
		return
	var it := index_textures.get(plane) as ImageTexture
	if it == null:
		index_textures[plane] = ImageTexture.create_from_image(idx)
	else:
		it.update(idx)


## Слои общих массивов для материалов этого листа: номер материала -> слой
func layers() -> PackedInt32Array:
	var res := PackedInt32Array()
	res.resize(MATS_MAX)
	for i in mats.size():
		var path := String(mats[i][0])
		var at := _paths.find(path)
		if at < 0 and _paths.size() < LAYERS_MAX and MaterialLibrary.exists(path):
			_paths.append(path)
			at = _paths.size() - 1
		res[i] = maxi(at, 0)   # файла нет или слои кончились: чистый цвет
	return res


func tiles() -> PackedFloat32Array:
	var res := PackedFloat32Array()
	res.resize(MATS_MAX)
	res.fill(1.0)
	for i in mats.size():
		res[i] = maxf(float(mats[i][1]), 0.1)
	return res


## Общие массивы цвета и нормалей; перестраиваются, когда появился новый материал
static func arrays() -> Array:
	if _built != _paths.size():
		var colors: Array[Image] = []
		var normals: Array[Image] = []
		_rough.resize(LAYERS_MAX)
		for i in _paths.size():
			var path := _paths[i]
			var c := _layer_image(MaterialLibrary.load_image(path), Color.WHITE)
			var nrm := _layer_image(MaterialLibrary.load_image(MaterialLibrary.normal_path(path)), Color(0.5, 0.5, 1.0))
			colors.append(c)
			normals.append(nrm)
			_rough[i] = 0.9 if path.is_empty() else MaterialLibrary.roughness_of(path)
		_arr = Texture2DArray.new()
		_narr = Texture2DArray.new()
		_arr.create_from_images(colors)
		_narr.create_from_images(normals)
		_built = _paths.size()
	return [_arr, _narr, _rough]


static func _layer_image(src: Image, blank: Color) -> Image:
	var img := src
	if img == null:
		img = Image.create(LAYER_PX, LAYER_PX, false, Image.FORMAT_RGBA8)
		img.fill(blank)
	else:
		if img.has_mipmaps():
			img.clear_mipmaps()
		img.convert(Image.FORMAT_RGBA8)
		img.resize(LAYER_PX, LAYER_PX, Image.INTERPOLATE_BILINEAR)
	img.generate_mipmaps()
	return img


func is_empty() -> bool:
	return images.is_empty()


## Копия краски для отмены
func snapshot() -> Dictionary:
	var copy := {}
	var idx := {}
	for k: int in images:
		copy[k] = (images[k] as Image).duplicate()
		if indices.has(k):
			idx[k] = (indices[k] as Image).duplicate()
	return {"sig": sig, "lo": lo, "size": size, "images": copy, "indices": idx, "mats": mats.duplicate(true)}


func restore(s: Dictionary) -> void:
	sig = s["sig"]
	lo = s["lo"]
	size = s["size"]
	mats = (s["mats"] as Array).duplicate(true)
	images.clear()
	textures.clear()
	indices.clear()
	index_textures.clear()
	for k: int in s["images"]:
		images[k] = (s["images"][k] as Image).duplicate()
		if s["indices"].has(k):
			indices[k] = (s["indices"][k] as Image).duplicate()
		_upload(k)


func save() -> Dictionary:
	var png := {}
	var idx := {}
	for k: int in images:
		png[k] = (images[k] as Image).save_png_to_buffer()
		if indices.has(k):
			idx[k] = (indices[k] as Image).get_data()   # по байту на пиксель, размер как у картинки цвета
	var res := {"sig": sig, "lo": lo, "size": size, "p": png}
	if mats.size() > 1:
		res["i"] = idx
		res["m"] = mats.duplicate(true)
	return res


func load_from(d: Dictionary) -> void:
	sig = String(d.get("sig", ""))
	lo = d.get("lo", Vector3.ZERO)
	size = d.get("size", Vector3.ONE)
	mats = (d.get("m", [["", 1.0]]) as Array).duplicate(true)
	images.clear()
	textures.clear()
	indices.clear()
	index_textures.clear()
	var png: Dictionary = d.get("p", {})
	var idx: Dictionary = d.get("i", {})
	for k: int in png:
		var img := Image.new()
		if img.load_png_from_buffer(png[k]) != OK:
			continue
		img.convert(Image.FORMAT_RGBA8)
		images[k] = img
		var data: PackedByteArray = idx.get(k, PackedByteArray())
		if data.size() == img.get_width() * img.get_height():
			indices[k] = Image.create_from_data(img.get_width(), img.get_height(), false, Image.FORMAT_R8, data)
		else:   # краска TM7a: весь лист чистым цветом
			indices[k] = Image.create(img.get_width(), img.get_height(), false, Image.FORMAT_R8)
		_upload(k)
