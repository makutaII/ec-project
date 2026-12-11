class_name PaintInscriptions extends RefCounted

# XX claude-library (новый файл)
########################
## PaintInscriptions. Надписи на модели узлами Decal (ATTN_22 §22.7.2.1, этапы D1 и D2)
########################
## Надпись это не слой краски, а проекция картинки полного разрешения (узел Decal): резкость не зависит ни от разрешения слоя
## краски, ни от раскладки UV2. Картинка строится из текста в SubViewport (белые буквы на прозрачном фоне, без обработки
## пикселей в скрипте), цвет задаёт modulate декали. Размер задаётся высотой заглавной буквы в метрах, а кегль картинки
## выбирается по «чёткости» (мм на пиксель): знак 10 см при 1.5 мм/px это картинка около 100 px по высоте строки, а не 256.
## Класс только статический: шрифты, размеры, картинка текста, построение узла Decal. Данные надписей живут в ModelVariant.decals
## (InscriptionData), узлы строит InscriptionApplier (общий для Library и игры), редактор в paint.gd правит данные исполнения.
## Размеры в единицах модели (метры по соглашению glb): узел Decal стоит дочерним у меша, масштаб меша масштабирует и надпись.
## Ориентация как у PaintCursor: базис (вправо вдоль строки, нормаль поверхности, вправо x нормаль), картинка читается снаружи
## поверхности, «вверх» картинки это ось Y модели (PaintBrushes.decal_right).
## Шрифты: встроенные (стандартный, Play, Play Bold) и файлы ttf, otf, woff, woff2 в папках FONT_DIRS (id "f:<имя файла>").

const EM_PER_CAP := 1.4              ## высота кегля (em) в высотах заглавной буквы (у шрифтов по умолчанию заглавная около 0.7 em, ±5%)
const MAX_TEX_W := 2048              ## наибольшая ширина картинки надписи, px
const VRAM_BYTES_PER_PX := 21.0      ## видеопамять на пиксель картинки надписи (измерено: текстура с мипами и копия в атласе декалей)
const MAX_FONT_PX := 256
const MIN_FONT_PX := 16
const DEFAULT_MM_PER_PX := 1.5
const PLATE_MARGIN_MAX := 600        ## наибольшее поле таблички от текста до края картинки, px (рамка и поля вместе)
const DEPTH_MIN := 0.1               ## глубина проекции Decal вдоль нормали, м
const DEPTH_MAX := 0.6
const FADE_BEGIN := 80.0             ## с какого расстояния надпись начинает гаснуть, м
const FADE_LENGTH := 20.0
const FRAME_SCALE := 1.06            ## рамка выбранной надписи чуть больше самой надписи
const FRAME_COLOR := Color(1.0, 0.85, 0.25)
const FONT_DIRS := ["res://data/library/paint_fonts", "user://library/paint_fonts"]
const FONT_EXT := ["ttf", "otf", "woff", "woff2"]
const BUILTIN_FONTS := [["", "Стандартный"], ["play", "Play"], ["play_bold", "Play Bold"]]
const BUILTIN_PATHS := {"play": "res://ui/font/Play-Regular.ttf", "play_bold": "res://ui/font/Play-Bold.ttf"}
## Шейдеры картинки текста. Фон: белый с нулевой альфой (без каймы в мипах). Буквы: белые, альфа от глифа, blend_premul_alpha
## кладёт белый цвет как есть (а не умноженный на альфу)
const SHADER_BG := "shader_type canvas_item;\nrender_mode blend_disabled;\nvoid fragment() {\n\tCOLOR = vec4(1.0, 1.0, 1.0, 0.0);\n}\n"
## Плашка таблички (I8): скруглённый прямоугольник с рамкой по расстоянию до края (сглаживание по пикселю). Вне плашки альфа 0, но цвет
## рамки (в мипах нет тёмной каймы). Цвета как есть (без source_color): 2D-вьюпорт хранит значения sRGB. blend_disabled пишет COLOR точно.
## bg_alpha 0 это табличка без фона: внутри альфа 0, а цвет внутри (bg_color) задаёт вызывающий цветом текста, чтобы края букв, дорисованные
## поверх прозрачного, не получили чужой оттенок
const SHADER_PLATE := "shader_type canvas_item;\nrender_mode blend_disabled;\nuniform vec4 bg_color;\nuniform float bg_alpha;\nuniform vec4 frame_color;\nuniform vec2 size_px;\nuniform float radius_px;\nuniform float frame_px;\nvoid fragment() {\n\tvec2 p = FRAGCOORD.xy - size_px * 0.5;\n\tvec2 q = abs(p) - (size_px * 0.5 - vec2(radius_px));\n\tfloat d = length(max(q, vec2(0.0))) + min(max(q.x, q.y), 0.0) - radius_px;\n\tfloat a_out = clamp(0.5 - d, 0.0, 1.0);\n\tfloat a_in = clamp(0.5 - (d + frame_px), 0.0, 1.0);\n\tCOLOR = vec4(mix(frame_color.rgb, bg_color.rgb, a_in), (a_out - a_in) + a_in * bg_alpha);\n}\n"
const SHADER_TEXT := "shader_type canvas_item;\nrender_mode blend_premul_alpha;\nvoid fragment() {\n\tCOLOR = vec4(1.0, 1.0, 1.0, COLOR.a);\n}\n"

static var _fonts := {}
static var _shaders := {}

# ==========================================
# ШРИФТЫ
# ==========================================

## Список id шрифтов: встроенные, затем файлы из FONT_DIRS
static func font_ids() -> Array[String]:
	var ids: Array[String] = []
	for f in BUILTIN_FONTS:
		ids.append(str(f[0]))
	for dir in FONT_DIRS:
		var da := DirAccess.open(str(dir))
		if da == null:
			continue
		for f in da.get_files():
			var name := f.trim_suffix(".import").trim_suffix(".remap")     # в собранной игре: «имя.ttf.import» или «имя.ttf.remap»
			if FONT_EXT.has(name.get_extension().to_lower()) and not ids.has("f:" + name):
				ids.append("f:" + name)
	return ids


static func font_title(id: String) -> String:
	for f in BUILTIN_FONTS:
		if str(f[0]) == id:
			return str(f[1])
	return id.trim_prefix("f:").get_basename()


## Шрифт по id; неизвестный или не загрузившийся даёт стандартный
static func font_for(id: String) -> Font:
	if InscriptionData.font_id(id) != id:
		return ThemeDB.fallback_font      # путь в имени файла и прочее недопустимое: стандартный
	if _fonts.has(id):
		return _fonts[id]
	var font: Font = null
	if BUILTIN_PATHS.has(id) and ResourceLoader.exists(str(BUILTIN_PATHS[id])):
		font = load(str(BUILTIN_PATHS[id])) as Font
	elif id.begins_with("f:"):
		for dir in FONT_DIRS:
			var path := str(dir).path_join(id.trim_prefix("f:"))
			if ResourceLoader.exists(path):
				font = load(path) as Font
			elif FileAccess.file_exists(path):
				var ff := FontFile.new()
				if ff.load_dynamic_font(path) == OK:
					font = ff
			if font != null:
				break
	if font == null:
		font = ThemeDB.fallback_font
	_fonts[id] = font
	return font


# ==========================================
# РАЗМЕРЫ И КАРТИНКА ТЕКСТА
# ==========================================

## Кегль картинки в пикселях: по чёткости (мм на пиксель) при высоте заглавной буквы cap_m, но не шире MAX_TEX_W и в пределах
## MIN_FONT_PX..MAX_FONT_PX. text_w100: ширина самой длинной строки при кегле 100 px
static func plan_font_px(cap_m: float, mm_per_px: float, text_w100: float, reserve_px := 16) -> int:
	var want := int(ceil(cap_m * EM_PER_CAP / maxf(mm_per_px * 0.001, 0.00005)))
	var fit := int(floor(100.0 * float(maxi(MAX_TEX_W - reserve_px, MIN_FONT_PX)) / maxf(text_w100, 1.0)))
	return clampi(mini(want, fit), MIN_FONT_PX, MAX_FONT_PX)


## Метров на один пиксель картинки при высоте заглавной буквы cap_m и кегле font_px
static func meters_per_px(cap_m: float, font_px: int) -> float:
	return cap_m * EM_PER_CAP / float(maxi(font_px, 1))


## Размер картинки надписи в мире (ширина, высота) при масштабе модели scale_mean
static func world_size(img_w: int, img_h: int, font_px: int, cap_m: float, scale_mean: float) -> Vector2:
	var s := meters_per_px(cap_m, font_px) * scale_mean
	return Vector2(float(img_w) * s, float(img_h) * s)


## Лимит кластерных элементов (декали и источники света делят его): Project Settings, Rendering, Limits, Cluster Builder
static func cluster_limit() -> int:
	return int(ProjectSettings.get_setting("rendering/limits/cluster_builder/max_clustered_elements", 512))


static func _shader(code: String) -> Shader:
	if not _shaders.has(code):
		var s := Shader.new()
		s.code = code
		_shaders[code] = s
	return _shaders[code]


## Картинка надписи: {tex: ImageTexture с мипами, w, h, font_px, cap_m, mm, font, text} или {} при неудаче. Белый текст на прозрачном
## фоне (цвет задаёт modulate декали), строки через \n выравниваются по центру. host: узел в дереве (SubViewport временно становится
## его потомком); вызывать через await
static func render_text(host: Node, text: String, font_id := "", cap_m := 0.3, mm_per_px := DEFAULT_MM_PER_PX) -> Dictionary:
	if host == null or not host.is_inside_tree() or text.strip_edges().is_empty():
		return {}
	var font := font_for(font_id)
	var fpx := plan_font_px(cap_m, mm_per_px, font.get_multiline_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, 100).x)
	var sz := font.get_multiline_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, fpx)
	var pad := maxi(int(fpx * 0.15), 4)
	var iw := int(ceil(sz.x)) + 2 * pad
	var ih := int(ceil(sz.y)) + 2 * pad
	var vp := SubViewport.new()
	vp.size = Vector2i(iw, ih)
	vp.transparent_bg = true
	vp.disable_3d = true
	vp.render_target_update_mode = SubViewport.UPDATE_ONCE
	var bg := ColorRect.new()
	bg.size = Vector2(iw, ih)
	var bg_mat := ShaderMaterial.new()
	bg_mat.shader = _shader(SHADER_BG)
	bg.material = bg_mat
	vp.add_child(bg)
	var label := Label.new()
	label.text = text
	label.position = Vector2(pad, pad)
	label.custom_minimum_size = sz
	label.size = sz
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.add_theme_font_override("font", font)
	label.add_theme_font_size_override("font_size", fpx)
	label.add_theme_color_override("font_color", Color.WHITE)
	label.add_theme_constant_override("line_spacing", 0)
	var label_mat := ShaderMaterial.new()
	label_mat.shader = _shader(SHADER_TEXT)
	label.material = label_mat
	vp.add_child(label)
	host.add_child(vp)
	await host.get_tree().process_frame
	await RenderingServer.frame_post_draw
	if not is_instance_valid(vp):
		return {}                    # узел-хозяин удалён, пока строилась картинка
	var img := vp.get_texture().get_image()
	vp.queue_free()
	if img == null or img.is_empty():
		return {}
	img.convert(Image.FORMAT_RGBA8)
	var data := img.get_data()
	var found := false
	var white := true
	for i in range(3, data.size(), 4):
		if data[i] > 200:
			found = true
			white = data[i - 3] > 250 and data[i - 2] > 250 and data[i - 1] > 250
			break
	if not found:
		return {}
	if data[3] < 10 and (data[0] < 250 or data[1] < 250 or data[2] < 250):
		white = false            # фон тоже должен быть белым с нулевой альфой, иначе в мипах по краю букв тёмная кайма
	if not white:
		# запасной путь: рендер дал цвет, умноженный на альфу. Буквы делаем белыми в скрипте (медленно, только если шейдеры не сработали)
		for i in range(0, data.size(), 4):
			data[i] = 255
			data[i + 1] = 255
			data[i + 2] = 255
	var out := Image.create_from_data(iw, ih, false, Image.FORMAT_RGBA8, data)
	out.generate_mipmaps()
	return {"tex": ImageTexture.create_from_image(out), "w": iw, "h": ih, "font_px": fpx, "cap_m": cap_m, "mm": mm_per_px, "font": font_id, "text": text}


## Картинка таблички (I8): текст цветом text_color на плашке с рамкой и скруглением, всё в одной картинке (цвета внутри, modulate декали
## белый). plate: InscriptionData.sanitize_plate. Размер плашки = текст плюс поля (pad_cm) плюс рамка (frame_mm); радиус угла radius_cm.
## Миллиметры плашки переводятся в пиксели по фактическому масштабу картинки (метров на пиксель при выбранном кегле), поэтому на модели
## поля, рамка и радиус получаются в заданных размерах. Словарь как у render_text плюс plate: true. host: узел в дереве; вызывать через await
static func render_plate(host: Node, text: String, font_id: String, cap_m: float, mm_per_px: float, text_color: Color, plate: Dictionary) -> Dictionary:
	if host == null or not host.is_inside_tree() or text.strip_edges().is_empty() or plate.is_empty():
		return {}
	var font := font_for(font_id)
	var w100 := font.get_multiline_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, 100).x
	var frame_m := float(plate["frame_mm"]) / 1000.0
	var pad_m := float(plate["pad_cm"]) / 100.0
	var fpx := plan_font_px(cap_m, mm_per_px, w100)
	for _i in 3:                          # поля съедают ширину картинки: кегль уточняется под них
		var margin_est := mini(ceili((frame_m + pad_m) / meters_per_px(cap_m, fpx)), PLATE_MARGIN_MAX)
		var again := plan_font_px(cap_m, mm_per_px, w100, 16 + 2 * margin_est)
		if again == fpx:
			break
		fpx = again
	var mpp := meters_per_px(cap_m, fpx)
	var frame_px := roundi(frame_m / mpp)
	if frame_m > 0.0:
		frame_px = maxi(frame_px, 1)
	var margin := mini(frame_px + roundi(pad_m / mpp), PLATE_MARGIN_MAX)
	var sz := font.get_multiline_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, fpx)
	# Поля считаются от самих букв: строка шрифта даёт лишнее место над заглавными и под строкой, поэтому сначала измеряем границы чернил
	var ink := await _ink_rect(host, text, font, fpx, sz)
	if ink.size.x <= 0 or ink.size.y <= 0:
		return {}
	var iw := ink.size.x + 2 * margin
	var ih := ink.size.y + 2 * margin
	var radius_px := mini(roundi(float(plate["radius_cm"]) / 100.0 / mpp), mini(iw, ih) / 2)
	var vp := SubViewport.new()
	vp.size = Vector2i(iw, ih)
	vp.transparent_bg = true
	vp.disable_3d = true
	vp.render_target_update_mode = SubViewport.UPDATE_ONCE
	var rect := ColorRect.new()
	rect.size = Vector2(iw, ih)
	var rect_mat := ShaderMaterial.new()
	rect_mat.shader = _shader(SHADER_PLATE)
	var has_fill := str(plate["bg"]) != ""
	rect_mat.set_shader_parameter("bg_color", Color.from_string(str(plate["bg"]), Color.WHITE) if has_fill else Color(text_color.r, text_color.g, text_color.b, 1.0))
	rect_mat.set_shader_parameter("bg_alpha", 1.0 if has_fill else 0.0)
	rect_mat.set_shader_parameter("frame_color", Color.from_string(str(plate["frame"]), Color.BLACK))
	rect_mat.set_shader_parameter("size_px", Vector2(iw, ih))
	rect_mat.set_shader_parameter("radius_px", float(radius_px))
	rect_mat.set_shader_parameter("frame_px", float(frame_px))
	rect.material = rect_mat
	vp.add_child(rect)
	var label := _plate_label(text, font, fpx, sz, Color(text_color.r, text_color.g, text_color.b, 1.0))
	label.position = Vector2(margin - ink.position.x, margin - ink.position.y)
	vp.add_child(label)
	host.add_child(vp)
	await host.get_tree().process_frame
	await RenderingServer.frame_post_draw
	if not is_instance_valid(vp):
		return {}
	var img := vp.get_texture().get_image()
	vp.queue_free()
	if img == null or img.is_empty():
		return {}
	img.convert(Image.FORMAT_RGBA8)
	var data := img.get_data()
	var solid := false
	for i in range(3, data.size(), 4):
		if data[i] > 200:
			solid = true
			break
	if not solid:
		return {}
	var frame_c := Color.from_string(str(plate["frame"]), Color.BLACK)
	var fr := roundi(frame_c.r * 255.0)
	var fg := roundi(frame_c.g * 255.0)
	var fb := roundi(frame_c.b * 255.0)
	if radius_px > 0 and data[3] < 10 and (absi(data[0] - fr) > 8 or absi(data[1] - fg) > 8 or absi(data[2] - fb) > 8):
		# запасной путь: рендер хранит цвет, умноженный на альфу (угол прозрачный, но не цвета рамки): возвращаем цвет рамки у прозрачных
		# пикселей и делим на альфу у краевых, иначе в мипах по скруглению тёмная кайма
		for i in range(0, data.size(), 4):
			var a := data[i + 3]
			if a == 0:
				data[i] = fr
				data[i + 1] = fg
				data[i + 2] = fb
			elif a < 255:
				data[i] = mini(roundi(float(data[i]) * 255.0 / a), 255)
				data[i + 1] = mini(roundi(float(data[i + 1]) * 255.0 / a), 255)
				data[i + 2] = mini(roundi(float(data[i + 2]) * 255.0 / a), 255)
	var out := Image.create_from_data(iw, ih, false, Image.FORMAT_RGBA8, data)
	out.generate_mipmaps()
	return {"tex": ImageTexture.create_from_image(out), "w": iw, "h": ih, "font_px": fpx, "cap_m": cap_m, "mm": mm_per_px, "font": font_id, "text": text, "plate": true}


## Надпись таблички как Label: один и тот же вид для измерения чернил и для итоговой картинки (положение букв совпадает по пикселям)
static func _plate_label(text: String, font: Font, fpx: int, sz: Vector2, color: Color) -> Label:
	var label := Label.new()
	label.text = text
	label.custom_minimum_size = sz
	label.size = sz
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.add_theme_font_override("font", font)
	label.add_theme_font_size_override("font_size", fpx)
	label.add_theme_color_override("font_color", color)
	label.add_theme_constant_override("line_spacing", 0)
	return label


## Границы букв (чернил) внутри Label размера sz: рендер текста отдельно и Image.get_used_rect (рамка непрозрачных пикселей). Пустой
## Rect2i, если ничего не нарисовано
static func _ink_rect(host: Node, text: String, font: Font, fpx: int, sz: Vector2) -> Rect2i:
	var vp := SubViewport.new()
	vp.size = Vector2i(maxi(ceili(sz.x), 1), maxi(ceili(sz.y), 1))
	vp.transparent_bg = true
	vp.disable_3d = true
	vp.render_target_update_mode = SubViewport.UPDATE_ONCE
	vp.add_child(_plate_label(text, font, fpx, sz, Color.WHITE))
	host.add_child(vp)
	await host.get_tree().process_frame
	await RenderingServer.frame_post_draw
	if not is_instance_valid(vp):
		return Rect2i()
	var img := vp.get_texture().get_image()
	vp.queue_free()
	if img == null or img.is_empty():
		return Rect2i()
	return img.get_used_rect()


# ==========================================
# УЗЛЫ DECAL
# ==========================================

## Узел Decal надписи: картинка, цвет, размер (ширина, высота картинки в единицах модели), затухание по расстоянию. Место задаёт вызывающий код
static func build_decal(tex: Texture2D, size_xy: Vector2, color: Color) -> Decal:
	var d := Decal.new()
	d.texture_albedo = tex
	d.modulate = color
	d.normal_fade = 0.3
	d.upper_fade = 0.3
	d.lower_fade = 0.3
	d.distance_fade_enabled = true
	d.distance_fade_begin = FADE_BEGIN
	d.distance_fade_length = FADE_LENGTH
	d.size = Vector3(size_xy.x, clampf(0.6 * size_xy.y, DEPTH_MIN, DEPTH_MAX), size_xy.y)
	return d


## Базис надписи: X вдоль строки (right, спроецированный на касательную плоскость), Y нормаль, Z = X x Y
static func decal_basis(normal: Vector3, right: Vector3) -> Basis:
	var n := normal.normalized()
	var t := right - n * right.dot(n)
	if t.length() < 0.00001:
		t = n.cross(Vector3.RIGHT) if absf(n.dot(Vector3.RIGHT)) < 0.9 else n.cross(Vector3.UP)
	t = t.normalized()
	return Basis(t, n, t.cross(n))


## Рамка выбранной надписи: Decal с картинкой рамки (как у курсора кисти); размер и положение задаёт вызывающий код
static func build_frame() -> Decal:
	var f := Decal.new()
	f.normal_fade = 0.3
	f.upper_fade = 0.3
	f.lower_fade = 0.3
	f.texture_albedo = PaintCursor.ring_texture("box")
	f.texture_emission = PaintCursor.ring_texture("box")
	f.modulate = FRAME_COLOR
	return f
