class_name InscriptionData extends RefCounted

# XX claude-library (новый файл)
########################
## InscriptionData. Запись надписи в ModelVariant.decals (ATTN_22 §22.7.2.1, этап D3a)
########################
## Чистые данные без узлов и рендера: формат, проверка, границы. Запись это Dictionary (JSON-совместимый):
##   type "text", text (до 200 символов, до 6 строк, строки через \n), font ("" стандартный, "play", "play_bold" или "f:<имя файла>"),
##   cap_cm (высота заглавной буквы, см), mm (чёткость, мм на пиксель картинки), angle (градусы), color "#rrggbb",
##   mesh (имя меша, в локальных координатах которого заданы pos и n), pos [x, y, z] и n [x, y, z] (нормаль поверхности, единичная).
## Табличка (ATTN_22 I8): у записи типа text может быть plate = {bg, frame, frame_mm, pad_cm, radius_cm}: текст на плашке с рамкой и
##   скруглением, всё рисуется в одну картинку узла Decal (цвета внутри картинки, modulate белый, треугольников нет). color записи при
##   табличке это цвет текста; bg цвет фона ("" без фона: только рамка и текст), frame цвет рамки, frame_mm толщина рамки (0 без рамки),
##   pad_cm поля между текстом и рамкой: считаются от самих букв (по границам чернил), поэтому сверху, снизу и по бокам одинаковы.
## Запись-картинка (ATTN_22 I3, I4): type "image", decal (идентификатор: встроенная форма из PaintDecals, например "star"; файл
##   "f:<имя>" из папки игры res://data/library/paint_decals; или "h:<хэш>" картинка игрока, вложенная в исполнение (ModelVariant.pictures,
##   PictureStore: PNG не больше 64 КБ и 512 px, до 4 на исполнение). В записи только идентификатор),
##   width_cm (ширина картинки на модели, высота по её пропорциям), color (тинт: множится на цвета картинки, белый оставляет как есть),
##   angle, mesh, pos, n как у текста.
## Исполнение хранит не больше MAX_PER_VARIANT записей. Всё, что не проходит проверку, отбрасывается (файл исполнения не доверяем),
## числа зажимаются в границы, неизвестные ключи не переносятся. Тип записи оставлен для будущих видов декалей (логотип, картинка).

const TYPE_TEXT := "text"
const TYPE_IMAGE := "image"
const MAX_PER_VARIANT := 32
const MAX_TEXT := 200
const MAX_LINES := 6
const MAX_FONT_ID := 80
const MAX_MESH_NAME := 100
const CAP_MIN_CM := 1.0
const CAP_MAX_CM := 300.0
const MM_MIN := 0.3
const MM_MAX := 30.0
const DEFAULT_CAP_CM := 10.0
const DEFAULT_MM := 1.5
const WIDTH_MIN_CM := 2.0
const WIDTH_MAX_CM := 600.0
const DEFAULT_WIDTH_CM := 50.0
const MAX_PICTURE_ID := 80
const COORD_LIMIT := 100000.0
const FRAME_MM_MAX := 50.0
const PAD_CM_MAX := 50.0
const RADIUS_CM_MAX := 30.0
const DEFAULT_FRAME_MM := 10.0          ## рамка 1 см (в интерфейсе сантиметры, в записи миллиметры)
const DEFAULT_PAD_CM := 3.0
const DEFAULT_RADIUS_CM := 2.0
## Готовые таблички: id, название, цвета (text это цвет текста). Запись хранит конкретные цвета, а не id: пресеты можно менять и
## добавлять, старые записи не изменятся
## "custom" это не готовый набор, а «свои цвета»: фон, рамка и текст берутся из полей выбора цвета
const PLATE_PRESET_IDS := ["", "light", "dark", "custom"]
const PLATE_PRESET_TITLES := ["Нет", "Белая, чёрный текст", "Чёрная, белый текст", "Свои цвета"]
const LEGIBLE_MIN := 0.3         ## меньшая разница яркости текста и фона: предупреждение «почти не читается"
const PLATE_PRESETS := {
	"light": {"bg": "#ffffff", "frame": "#000000", "text": "#000000"},
	"dark": {"bg": "#000000", "frame": "#ffffff", "text": "#ffffff"},
}


## Новая запись текстовой надписи (уже проверенная); {} если не годится (пустой текст, плохие координаты)
static func make(text: String, font: String, cap_cm: float, mm: float, angle: float, color: Color, mesh: String, pos: Vector3, normal: Vector3, plate := {}) -> Dictionary:
	var raw := {"type": TYPE_TEXT, "text": text, "font": font, "cap_cm": cap_cm, "mm": mm, "angle": angle, "color": "#" + color.to_html(false),
		"mesh": mesh, "pos": [pos.x, pos.y, pos.z], "n": [normal.x, normal.y, normal.z]}
	if not plate.is_empty():
		raw["plate"] = plate
	return sanitize_one(raw)


## Новая запись картинки (уже проверенная); {} если не годится (плохой идентификатор, плохие координаты)
static func make_image(decal: String, width_cm: float, angle: float, color: Color, mesh: String, pos: Vector3, normal: Vector3) -> Dictionary:
	return sanitize_one({"type": TYPE_IMAGE, "decal": decal, "width_cm": width_cm, "angle": angle, "color": "#" + color.to_html(false),
		"mesh": mesh, "pos": [pos.x, pos.y, pos.z], "n": [normal.x, normal.y, normal.z]})


## Проверенная копия записи или {} если запись негодна
static func sanitize_one(raw: Variant) -> Dictionary:
	if not (raw is Dictionary):
		return {}
	var d: Dictionary = raw
	var type := str(d.get("type", TYPE_TEXT))
	if type != TYPE_TEXT and type != TYPE_IMAGE:
		return {}
	var pv: Variant = _vec3(d.get("pos"))
	var nv: Variant = _vec3(d.get("n"))
	if pv == null or nv == null:
		return {}
	var n: Vector3 = nv
	if n.length() < 0.0001:
		return {}
	n = n.normalized()
	var p: Vector3 = pv
	var common := {
		"angle": snappedf(fposmod(_num(d.get("angle"), 0.0), 360.0), 0.01),
		"color": "#" + Color.from_string(str(d.get("color", "#ffffff")), Color.WHITE).to_html(false),
		"mesh": str(d.get("mesh", "")).substr(0, MAX_MESH_NAME),
		"pos": [snappedf(p.x, 0.0001), snappedf(p.y, 0.0001), snappedf(p.z, 0.0001)],
		"n": [snappedf(n.x, 0.0001), snappedf(n.y, 0.0001), snappedf(n.z, 0.0001)],
	}
	if type == TYPE_IMAGE:
		var pid := picture_id(str(d.get("decal", "")))
		if pid.is_empty():
			return {}
		common["type"] = TYPE_IMAGE
		common["decal"] = pid
		common["width_cm"] = snappedf(clampf(_num(d.get("width_cm"), DEFAULT_WIDTH_CM), WIDTH_MIN_CM, WIDTH_MAX_CM), 0.01)
		return common
	var text := _clean_text(str(d.get("text", "")))
	if text.is_empty():
		return {}
	common["type"] = TYPE_TEXT
	common["text"] = text
	common["font"] = font_id(str(d.get("font", "")))
	common["cap_cm"] = snappedf(clampf(_num(d.get("cap_cm"), DEFAULT_CAP_CM), CAP_MIN_CM, CAP_MAX_CM), 0.01)
	common["mm"] = snappedf(clampf(_num(d.get("mm"), DEFAULT_MM), MM_MIN, MM_MAX), 0.01)
	var plate := sanitize_plate(d.get("plate"))
	if not plate.is_empty():
		common["plate"] = plate
	return common


## Проверенная табличка или {} (нет таблички, не словарь). Любой словарь это табличка: цвета по умолчанию белый фон и чёрная рамка,
## числа зажимаются в границы
static func sanitize_plate(raw: Variant) -> Dictionary:
	if not (raw is Dictionary):
		return {}
	var d: Dictionary = raw
	var bg_raw := str(d.get("bg", "#ffffff")).strip_edges().to_lower()
	var no_fill := bg_raw in ["", "none", "transparent"] and d.has("bg")      # явно пустой фон: табличка только с рамкой
	return {
		"bg": "" if no_fill else "#" + Color.from_string(bg_raw, Color.WHITE).to_html(false),
		"frame": "#" + Color.from_string(str(d.get("frame", "#000000")), Color.BLACK).to_html(false),
		"frame_mm": snappedf(clampf(_num(d.get("frame_mm"), DEFAULT_FRAME_MM), 0.0, FRAME_MM_MAX), 0.01),
		"pad_cm": snappedf(clampf(_num(d.get("pad_cm"), DEFAULT_PAD_CM), 0.0, PAD_CM_MAX), 0.01),
		"radius_cm": snappedf(clampf(_num(d.get("radius_cm"), DEFAULT_RADIUS_CM), 0.0, RADIUS_CM_MAX), 0.01),
	}


## Табличка по готовому пресету ("light", "dark") и числам; {} если id не пресет (нет таблички)
static func plate_from_preset(id: String, frame_mm: float, pad_cm: float, radius_cm: float) -> Dictionary:
	if not PLATE_PRESETS.has(id):
		return {}
	var pr: Dictionary = PLATE_PRESETS[id]
	return sanitize_plate({"bg": pr["bg"], "frame": pr["frame"], "frame_mm": frame_mm, "pad_cm": pad_cm, "radius_cm": radius_cm})


## Цвет текста готового пресета (для записи это поле color); белый, если id не пресет
static func preset_text_color(id: String) -> Color:
	if not PLATE_PRESETS.has(id):
		return Color.WHITE
	return Color.from_string(str((PLATE_PRESETS[id] as Dictionary)["text"]), Color.WHITE)


## id пресета, которому соответствуют цвета таблички записи ("" если нет таблички или цвета свои)
static func preset_of(rec: Dictionary) -> String:
	var pl := plate_of(rec)
	if pl.is_empty():
		return ""
	for id in PLATE_PRESETS:
		var pr: Dictionary = PLATE_PRESETS[id]
		if str(pl["bg"]) == str(pr["bg"]) and str(pl["frame"]) == str(pr["frame"]):
			return str(id)
	return ""


## id готового набора по цветам фона, рамки и текста; "custom", если ни один не подходит
static func preset_for_colors(bg: Color, frame: Color, text: Color) -> String:
	for id in PLATE_PRESETS:
		var pr: Dictionary = PLATE_PRESETS[id]
		if bg.to_html(false) == str(pr["bg"]).trim_prefix("#") and frame.to_html(false) == str(pr["frame"]).trim_prefix("#") \
				and text.to_html(false) == str(pr["text"]).trim_prefix("#"):
			return str(id)
	return "custom"


## Яркость цвета 0..1 (по значениям sRGB, грубо: для предупреждения о нечитаемом тексте)
static func luminance(c: Color) -> float:
	return 0.2126 * c.r + 0.7152 * c.g + 0.0722 * c.b


## Читается ли текст на фоне: разница яркости не меньше LEGIBLE_MIN
static func legible(bg: Color, text: Color) -> bool:
	return absf(luminance(bg) - luminance(text)) >= LEGIBLE_MIN


## Есть ли у таблички фон (иначе только рамка и текст)
static func plate_has_fill(plate: Dictionary) -> bool:
	return not plate.is_empty() and str(plate.get("bg", "")) != ""


## Табличка записи ({} если нет): уже проверенный словарь
static func plate_of(rec: Dictionary) -> Dictionary:
	var pl: Variant = rec.get("plate")
	return pl if pl is Dictionary and not (pl as Dictionary).is_empty() else {}


static func has_plate(rec: Dictionary) -> bool:
	return not is_image(rec) and not plate_of(rec).is_empty()


## Годные записи с их номерами в исходном массиве: [{i: int, rec: Dictionary}], не больше MAX_PER_VARIANT.
## Номер нужен редактору: правка идёт по индексу в ModelVariant.decals, даже если рядом лежат негодные записи
static func sanitize_indexed(raw: Variant) -> Array:
	var out: Array = []
	if not (raw is Array):
		return out
	var arr: Array = raw
	for i in arr.size():
		if out.size() >= MAX_PER_VARIANT:
			break
		var rec := sanitize_one(arr[i])
		if not rec.is_empty():
			out.append({"i": i, "rec": rec})
	return out


## Только годные записи (без номеров)
static func sanitize(raw: Variant) -> Array:
	var out: Array = []
	for it in sanitize_indexed(raw):
		out.append(it["rec"])
	return out


## Идентификатор шрифта: "" (стандартный), "play", "play_bold" или "f:<имя файла>" без путей; иное даёт "" (стандартный)
static func font_id(id: String) -> String:
	if id.length() > MAX_FONT_ID:
		return ""
	if id == "" or id == "play" or id == "play_bold":
		return id
	if id.begins_with("f:") and _safe_file_name(id.trim_prefix("f:")):
		return id
	return ""


## Идентификатор картинки (PaintDecals): имя встроенной формы (строчные латинские буквы, цифры, подчёркивание), "f:<имя файла>"
## без путей или "h:<16 цифр хэша>" (вложенная в исполнение, PictureStore); иное даёт "" (запись отбрасывается).
## Существует ли такая картинка на этом ПК или внутри исполнения, проверяет загрузчик
static func picture_id(id: String) -> String:
	if id.length() > MAX_PICTURE_ID or id.is_empty():
		return ""
	if id.begins_with(PictureStore.ID_PREFIX):
		return id if PictureStore.is_embedded_id(id) else ""
	if id.begins_with("f:"):
		return id if _safe_file_name(id.trim_prefix("f:")) else ""
	for i in id.length():
		var c := id.unicode_at(i)
		var ok := (c >= 97 and c <= 122) or (i > 0 and ((c >= 48 and c <= 57) or c == 95))
		if not ok:
			return ""
	return id


## Ключ картинки надписи: что меняет её пиксели (место, поворот и цвет в него не входят). Одинаковые надписи делят одну текстуру
## У таблички картинка цветная (цвета внутри), поэтому в ключ входят цвет текста и все параметры таблички
static func key_of(text: String, font: String, cap_m: float, mm: float, plate := {}, text_color := Color.WHITE) -> String:
	var k := "%s|%s|%.4f|%.2f" % [text, font, cap_m, mm]
	if not plate.is_empty():
		k += "|plate|%s|%s|%s|%.2f|%.2f|%.2f" % [str(plate["bg"]), str(plate["frame"]), text_color.to_html(false), float(plate["frame_mm"]), float(plate["pad_cm"]), float(plate["radius_cm"])]
	return k


static func key(rec: Dictionary) -> String:
	if is_image(rec):
		return picture_key(str(rec["decal"]))
	return key_of(str(rec["text"]), str(rec["font"]), cap_m(rec), float(rec["mm"]), plate_of(rec), color_of(rec))


## Ключ картинки-декали: зависит только от самой картинки (размер и тинт на ней не меняют)
static func picture_key(decal: String) -> String:
	return "img|" + decal


static func is_image(rec: Dictionary) -> bool:
	return str(rec.get("type", TYPE_TEXT)) == TYPE_IMAGE


## Ширина картинки на модели, единицы модели (метры)
static func width_m(rec: Dictionary) -> float:
	return float(rec["width_cm"]) / 100.0


static func cap_m(rec: Dictionary) -> float:
	return float(rec["cap_cm"]) / 100.0


static func color_of(rec: Dictionary) -> Color:
	return Color.from_string(str(rec["color"]), Color.WHITE)


static func pos_of(rec: Dictionary) -> Vector3:
	var a: Array = rec["pos"]
	return Vector3(float(a[0]), float(a[1]), float(a[2]))


static func normal_of(rec: Dictionary) -> Vector3:
	var a: Array = rec["n"]
	return Vector3(float(a[0]), float(a[1]), float(a[2]))


# ==========================================
# ВНУТРЕННЕЕ
# ==========================================

## Имя файла без путей, схем, обратных слэшей и «..»
static func _safe_file_name(name: String) -> bool:
	return not name.is_empty() and not name.contains("/") and not name.contains("\\") and not name.contains("..") and not name.contains(":")


static func _num(v: Variant, default_value: float) -> float:
	if v is float or v is int:
		var f := float(v)
		if is_finite(f):
			return f
	return default_value


## [x, y, z] из трёх конечных чисел не дальше COORD_LIMIT, иначе null
static func _vec3(v: Variant) -> Variant:
	if not (v is Array) or (v as Array).size() != 3:
		return null
	var out: Array[float] = []
	for x in v:
		if not (x is float or x is int):
			return null
		var f := float(x)
		if not is_finite(f) or absf(f) > COORD_LIMIT:
			return null
		out.append(f)
	return Vector3(out[0], out[1], out[2])


## Текст без управляющих символов (кроме перевода строки), не больше MAX_LINES строк и MAX_TEXT символов
static func _clean_text(raw: String) -> String:
	var t := raw.replace("\r\n", "\n").replace("\r", "\n")
	var kept := PackedStringArray()
	for i in t.length():
		var c := t.substr(i, 1)
		if c == "\n" or c.unicode_at(0) >= 32:
			kept.append(c)
	t = "".join(kept).strip_edges()
	var lines := t.split("\n")
	if lines.size() > MAX_LINES:
		t = "\n".join(lines.slice(0, MAX_LINES))
	return t.substr(0, MAX_TEXT).strip_edges()
