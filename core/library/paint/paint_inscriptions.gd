class_name PaintInscriptions extends Node3D

# XX claude-library (новый файл)
########################
## PaintInscriptions. Надписи на модели узлами Decal (ATTN_22 §22.7.2.1, этапы D1 и D2)
########################
## Надпись это не слой краски, а проекция картинки полного разрешения (узел Decal): резкость не зависит ни от разрешения слоя
## краски, ни от раскладки UV2. Картинка строится из текста в SubViewport (белые буквы на прозрачном фоне, без обработки
## пикселей в скрипте), цвет задаёт modulate декали. Размер задаётся высотой заглавной буквы в метрах, а кегль картинки
## выбирается по «чёткости» (мм на пиксель): знак 10 см при 1.5 мм/px это картинка около 100 px по высоте строки, а не 256.
## Узел стоит в World3D студии (дочерний узел StudioWorld); позиции и направления в мировых координатах.
## Ориентация как у PaintCursor: базис (вправо вдоль строки, нормаль поверхности, вправо x нормаль), картинка читается снаружи
## поверхности, «вверх» картинки это ось Y модели (PaintBrushes.decal_right).
## Запись надписи (entries): decal, size (ширина, высота в мире), а также метаданные, которые ставит вызывающий код
## (text, font, cap_m, mm, angle, color, pos_local, n_local, scale, img): по ним надпись можно перестроить и сохранить.
## Шрифты: встроенные (стандартный, Play, Play Bold) и файлы ttf, otf, woff, woff2 в папках FONT_DIRS (id "f:<имя файла>").

const EM_PER_CAP := 1.4              ## высота кегля (em) в высотах заглавной буквы (у шрифтов по умолчанию заглавная около 0.7 em, ±5%)
const MAX_TEX_W := 2048              ## наибольшая ширина картинки надписи, px
const MAX_FONT_PX := 256
const MIN_FONT_PX := 16
const DEFAULT_MM_PER_PX := 1.5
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
const SHADER_TEXT := "shader_type canvas_item;\nrender_mode blend_premul_alpha;\nvoid fragment() {\n\tCOLOR = vec4(1.0, 1.0, 1.0, COLOR.a);\n}\n"

static var _fonts := {}
static var _shaders := {}

var entries: Array[Dictionary] = []
var selected := -1
var _frame: Decal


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
static func plan_font_px(cap_m: float, mm_per_px: float, text_w100: float) -> int:
	var want := int(ceil(cap_m * EM_PER_CAP / maxf(mm_per_px * 0.001, 0.00005)))
	var fit := int(floor(100.0 * float(MAX_TEX_W - 16) / maxf(text_w100, 1.0)))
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


# ==========================================
# УЗЛЫ DECAL
# ==========================================

## Ставит надпись: pos и normal в мире, right направление строки (мир), tex картинка, size_xy размер картинки в мире
## (ширина, высота), color цвет букв. Возвращает узел Decal; запись в entries без метаданных (их добавляет вызывающий код)
func place(pos: Vector3, normal: Vector3, right: Vector3, tex: Texture2D, size_xy: Vector2, color: Color) -> Decal:
	var d := Decal.new()
	d.normal_fade = 0.3
	d.upper_fade = 0.3
	d.lower_fade = 0.3
	d.distance_fade_enabled = true
	d.distance_fade_begin = FADE_BEGIN
	d.distance_fade_length = FADE_LENGTH
	add_child(d)
	entries.append({"decal": d, "size": size_xy})
	var i := entries.size() - 1
	restyle(i, tex, size_xy, color)
	reorient(i, pos, normal, right)
	return d


## Новая картинка, размер и цвет у существующей надписи (место и ориентация прежние)
func restyle(i: int, tex: Texture2D, size_xy: Vector2, color: Color) -> void:
	if i < 0 or i >= entries.size():
		return
	var d: Decal = entries[i]["decal"]
	d.texture_albedo = tex
	d.modulate = color
	d.size = Vector3(size_xy.x, clampf(0.6 * size_xy.y, DEPTH_MIN, DEPTH_MAX), size_xy.y)
	entries[i]["size"] = size_xy
	if i == selected:
		_refresh_frame()


## Новое место и направление строки у существующей надписи
func reorient(i: int, pos: Vector3, normal: Vector3, right: Vector3) -> void:
	if i < 0 or i >= entries.size():
		return
	var n := normal.normalized()
	var t := right - n * right.dot(n)
	if t.length() < 0.00001:
		t = n.cross(Vector3.RIGHT) if absf(n.dot(Vector3.RIGHT)) < 0.9 else n.cross(Vector3.UP)
	t = t.normalized()
	(entries[i]["decal"] as Decal).global_transform = Transform3D(Basis(t, n, t.cross(n)), pos)
	if i == selected:
		_refresh_frame()


func count() -> int:
	return entries.size()


## Какая надпись лежит под точкой мира (в её коробке Decal); при нескольких ближайшая к центру, при пересечении верхняя (последняя). -1 если нет
func pick(world_pos: Vector3) -> int:
	var best := -1
	var best_d := INF
	for i in range(entries.size() - 1, -1, -1):
		var d: Decal = entries[i]["decal"]
		var l := d.global_transform.affine_inverse() * world_pos
		var half := d.size * 0.5
		if absf(l.x) > half.x or absf(l.y) > half.y or absf(l.z) > half.z:
			continue
		var dist := Vector2(l.x / maxf(half.x, 0.0001), l.z / maxf(half.z, 0.0001)).length()
		if dist < best_d:
			best_d = dist
			best = i
	return best


func select(i: int) -> void:
	selected = i if i >= 0 and i < entries.size() else -1
	_refresh_frame()


func remove(i: int) -> bool:
	if i < 0 or i >= entries.size():
		return false
	var d: Decal = entries[i]["decal"]
	if is_instance_valid(d):
		d.queue_free()
	entries.remove_at(i)
	if selected == i:
		selected = -1
	elif selected > i:
		selected -= 1
	_refresh_frame()
	return true


func remove_last() -> bool:
	return remove(entries.size() - 1)


func clear() -> void:
	for e in entries:
		var d: Decal = e["decal"]
		if is_instance_valid(d):
			d.queue_free()
	entries.clear()
	selected = -1
	_refresh_frame()


## Рамка выбранной надписи: тот же Decal с картинкой рамки (как у курсора кисти), чуть больше надписи
func _refresh_frame() -> void:
	if selected < 0 or selected >= entries.size():
		if _frame != null and is_instance_valid(_frame):
			_frame.visible = false
		return
	if _frame == null or not is_instance_valid(_frame):
		_frame = Decal.new()
		_frame.normal_fade = 0.3
		_frame.upper_fade = 0.3
		_frame.lower_fade = 0.3
		_frame.texture_albedo = PaintCursor.ring_texture("box")
		_frame.texture_emission = PaintCursor.ring_texture("box")
		_frame.modulate = FRAME_COLOR
		add_child(_frame)
	var d: Decal = entries[selected]["decal"]
	_frame.size = Vector3(d.size.x * FRAME_SCALE, d.size.y, d.size.z * FRAME_SCALE)
	_frame.global_transform = d.global_transform
	_frame.visible = true
