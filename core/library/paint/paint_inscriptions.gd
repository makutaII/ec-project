class_name PaintInscriptions extends Node3D

# XX claude-library (новый файл)
########################
## PaintInscriptions. Надписи на модели узлами Decal (ATTN_22 §22.7.2.1, этап D1, прототип)
########################
## Надпись это не слой краски, а проекция картинки полного разрешения (узел Decal): резкость не зависит ни от разрешения слоя
## краски, ни от раскладки UV2. Картинка строится из текста в SubViewport (белые буквы на прозрачном фоне), цвет задаёт
## modulate декали. Размер задаётся высотой заглавной буквы в метрах; пиксель картинки получается около
## cap_m * EM_PER_CAP / font_px метров (30 см и 256 px дают около 1.6 мм).
## Узел стоит в World3D студии (дочерний узел StudioWorld); позиции и направления в мировых координатах.
## Ориентация как у PaintCursor: базис (вправо вдоль строки, нормаль поверхности, вправо x нормаль), картинка читается снаружи
## поверхности, «вверх» картинки это ось Y модели (PaintBrushes.decal_right).

const EM_PER_CAP := 1.4              ## высота кегля (em) в высотах заглавной буквы (у шрифта по умолчанию заглавная около 0.714 em)
const MAX_TEX_W := 2048              ## наибольшая ширина картинки надписи, px
const MAX_FONT_PX := 256
const MIN_FONT_PX := 24
const DEPTH_MIN := 0.1               ## глубина проекции Decal вдоль нормали, м
const DEPTH_MAX := 0.6

var items: Array[Decal] = []


## Кегль в пикселях: как можно крупнее (до MAX_FONT_PX), но чтобы картинка не вышла шире MAX_TEX_W.
## text_w100: ширина строки при кегле 100 px
static func fit_font_px(text_w100: float) -> int:
	return clampi(int(floor(100.0 * float(MAX_TEX_W - 16) / maxf(text_w100, 1.0))), MIN_FONT_PX, MAX_FONT_PX)


## Метров на один пиксель картинки при высоте заглавной буквы cap_m и кегле font_px
static func meters_per_px(cap_m: float, font_px: int) -> float:
	return cap_m * EM_PER_CAP / float(maxi(font_px, 1))


## Размер картинки надписи в мире (ширина, высота) при масштабе модели scale_mean
static func world_size(img_w: int, img_h: int, font_px: int, cap_m: float, scale_mean: float) -> Vector2:
	var s := meters_per_px(cap_m, font_px) * scale_mean
	return Vector2(float(img_w) * s, float(img_h) * s)


## Картинка надписи: {tex: ImageTexture с мипами, w, h, font_px} или {} при неудаче. Белый текст на прозрачном фоне
## (цвет задаёт modulate декали). host: узел в дереве (SubViewport временно становится его потомком); вызывать через await
static func render_text(host: Node, text: String) -> Dictionary:
	if host == null or not host.is_inside_tree() or text.strip_edges().is_empty():
		return {}
	var font := ThemeDB.fallback_font
	var fpx := fit_font_px(font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, 100).x)
	var sz := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, fpx)
	var pad := maxi(int(fpx * 0.15), 4)
	var iw := int(ceil(sz.x)) + 2 * pad
	var ih := int(ceil(sz.y)) + 2 * pad
	var vp := SubViewport.new()
	vp.size = Vector2i(iw, ih)
	vp.transparent_bg = true
	vp.disable_3d = true
	vp.render_target_update_mode = SubViewport.UPDATE_ONCE
	var label := Label.new()
	label.text = text
	label.position = Vector2(pad, pad)
	label.add_theme_font_override("font", font)
	label.add_theme_font_size_override("font_size", fpx)
	label.add_theme_color_override("font_color", Color.WHITE)
	vp.add_child(label)
	host.add_child(vp)
	await host.get_tree().process_frame
	await RenderingServer.frame_post_draw
	var img := vp.get_texture().get_image()
	vp.queue_free()
	if img == null or img.is_empty():
		return {}
	img.convert(Image.FORMAT_RGBA8)
	# рендер с прозрачным фоном даёт цвет, умноженный на альфу: делаем буквы белыми целиком, иначе по краю буквы тёмная кайма
	var data := img.get_data()
	for i in range(0, data.size(), 4):
		data[i] = 255
		data[i + 1] = 255
		data[i + 2] = 255
	var fixed := Image.create_from_data(iw, ih, false, Image.FORMAT_RGBA8, data)
	fixed.generate_mipmaps()
	return {"tex": ImageTexture.create_from_image(fixed), "w": iw, "h": ih, "font_px": fpx}


## Ставит надпись: pos и normal в мире, right направление строки (мир), tex картинка, size_xy размер картинки в мире
## (ширина, высота), color цвет букв. Возвращает узел Decal
func place(pos: Vector3, normal: Vector3, right: Vector3, tex: Texture2D, size_xy: Vector2, color: Color) -> Decal:
	var n := normal.normalized()
	var t := right - n * right.dot(n)
	if t.length() < 0.00001:
		t = n.cross(Vector3.RIGHT) if absf(n.dot(Vector3.RIGHT)) < 0.9 else n.cross(Vector3.UP)
	t = t.normalized()
	var d := Decal.new()
	d.texture_albedo = tex
	d.modulate = color
	d.normal_fade = 0.3
	d.upper_fade = 0.3
	d.lower_fade = 0.3
	d.size = Vector3(size_xy.x, clampf(0.6 * size_xy.y, DEPTH_MIN, DEPTH_MAX), size_xy.y)
	add_child(d)
	d.global_transform = Transform3D(Basis(t, n, t.cross(n)), pos)
	items.append(d)
	return d


func count() -> int:
	return items.size()


func remove_last() -> bool:
	if items.is_empty():
		return false
	var d: Decal = items.pop_back()
	if is_instance_valid(d):
		d.queue_free()
	return true


func clear() -> void:
	for d in items:
		if is_instance_valid(d):
			d.queue_free()
	items.clear()
