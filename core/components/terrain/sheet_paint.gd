class_name SheetPaint extends RefCounted

# XX claude-terra ATTN_31 TM7a (новый файл)
###################################
## Мазки краски по листу (ATTN_31 TM7a). У листа нет развёртки, краска лежит в пяти проекциях местных координат:
## верх (x, z), стороны ±X (z, y) и ±Z (x, y). Грань берёт проекцию по своей нормали; параллельные грани одного
## направления делят краску. Краска привязана к форме (sig): после смены формы не показывается.
###################################

enum { TOP, PX, NX, PZ, NZ }

const RES := 8.0        # пикселей на ю
const PX_MIN := 8
const PX_MAX := 1024

var sig := ""
var lo := Vector3.ZERO
var size := Vector3.ONE
var images := {}        # проекция -> Image RGBA8
var textures := {}      # проекция -> ImageTexture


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


## Круглое пятно радиуса r (ю) в точке p с нормалью n. erase: снимать краску. true, если что-то изменилось
func stamp(p: Vector3, n: Vector3, r: float, color: Color, opacity: float, erase: bool) -> bool:
	var plane := plane_of(n)
	if plane < 0 or r <= 0.0 or opacity <= 0.0:
		return false
	var ext := _uv(size, plane)
	var img := images.get(plane) as Image
	if img == null:
		if erase:
			return false
		img = Image.create(clampi(ceili(ext.x * RES), PX_MIN, PX_MAX), clampi(ceili(ext.y * RES), PX_MIN, PX_MAX), false, Image.FORMAT_RGBA8)
		images[plane] = img
	var w := img.get_width()
	var h := img.get_height()
	var scale_ := Vector2(float(w) / ext.x, float(h) / ext.y)
	var c := _uv(p - lo, plane)
	var feather := maxf(r * 0.3, 0.5 / RES)
	var changed := false
	for y in range(maxi(floori((c.y - r) * scale_.y), 0), mini(ceili((c.y + r) * scale_.y), h)):
		for x in range(maxi(floori((c.x - r) * scale_.x), 0), mini(ceili((c.x + r) * scale_.x), w)):
			var d := Vector2((float(x) + 0.5) / scale_.x, (float(y) + 0.5) / scale_.y).distance_to(c)
			var a := clampf((r - d) / feather, 0.0, 1.0) * clampf(opacity, 0.0, 1.0)
			if a <= 0.0:
				continue
			var old := img.get_pixel(x, y)
			var res := old
			if erase:
				res.a = old.a * (1.0 - a)
			else:
				var out_a := a + old.a * (1.0 - a)
				res = color if old.a <= 0.0 else old.lerp(color, a / out_a)
				res.a = out_a
			if res != old:
				img.set_pixel(x, y, res)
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


func is_empty() -> bool:
	return images.is_empty()


## Копия краски для отмены
func snapshot() -> Dictionary:
	var copy := {}
	for k: int in images:
		copy[k] = (images[k] as Image).duplicate()
	return {"sig": sig, "lo": lo, "size": size, "images": copy}


func restore(s: Dictionary) -> void:
	sig = s["sig"]
	lo = s["lo"]
	size = s["size"]
	images.clear()
	textures.clear()
	for k: int in s["images"]:
		images[k] = (s["images"][k] as Image).duplicate()
		_upload(k)


func save() -> Dictionary:
	var png := {}
	for k: int in images:
		png[k] = (images[k] as Image).save_png_to_buffer()
	return {"sig": sig, "lo": lo, "size": size, "p": png}


func load_from(d: Dictionary) -> void:
	sig = String(d.get("sig", ""))
	lo = d.get("lo", Vector3.ZERO)
	size = d.get("size", Vector3.ONE)
	images.clear()
	textures.clear()
	var png: Dictionary = d.get("p", {})
	for k: int in png:
		var img := Image.new()
		if img.load_png_from_buffer(png[k]) == OK:
			img.convert(Image.FORMAT_RGBA8)
			images[k] = img
			_upload(k)
