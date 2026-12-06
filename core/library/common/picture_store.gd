class_name PictureStore extends RefCounted

# XX claude-library (новый файл)
########################
## PictureStore. Картинки игрока внутри исполнения модели (ATTN_22, этап I4)
########################
## Картинка из папки пользователя (user://library/paint_decals) вкладывается в исполнение байтами PNG: ModelVariant.pictures
## (хэш -> байты). Запись надписи-картинки ссылается на неё идентификатором "h:<16 знаков хэша>". Так картинка доезжает до игры,
## сейва и другого ПК (как слои кисти, Q19); файл в user:// остаётся источником списка в Library.
## В файле исполнения (JSON) байты лежат строкой base64, в памяти, в игре и в сейве PackedByteArray.
## Пределы защищают сейв от раздувания: каждый вагон хранит свои копии, между вагонами сейв их не склеивает.
## Всё, что приходит из файла или сейва, проверяется (sanitize): размеры, хэш, заголовок PNG.

const ID_PREFIX := "h:"
const HASH_LEN := 16                   ## знаков хэша SHA-256 в идентификаторе
const MAX_PX := 512                    ## большая сторона картинки, px: больше уменьшается (512 px при ширине 6 м это 12 мм/px, Q21 допускает 10 мм/px и грубее)
const MIN_PX := 16                     ## меньше не уменьшаем: картинка бесполезна
const MAX_BYTES := 65536               ## один PNG, байт (64 КБ): большая картинка уменьшается шагами по 25%, пока не влезет
const MAX_PICTURES := 4                ## встроенных картинок на исполнение
const MAX_TOTAL_BYTES := 196608        ## все встроенные картинки исполнения, байт (192 КБ)
const WARN_TOTAL_BYTES := 131072       ## с этого объёма (128 КБ) интерфейс предупреждает о размере исполнения
const SHRINK_STEP := 0.75
const SHRINK_GUARD := 12
const _PNG_SIGNATURE := [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]


## Первые HASH_LEN знаков SHA-256 от байтов
static func hash_of(bytes: PackedByteArray) -> String:
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	ctx.update(bytes)
	return ctx.finish().hex_encode().substr(0, HASH_LEN)


static func id_of(hash: String) -> String:
	return ID_PREFIX + hash


## Идентификатор встроенной картинки: "h:" и ровно HASH_LEN строчных шестнадцатеричных цифр
static func is_embedded_id(id: String) -> bool:
	return id.begins_with(ID_PREFIX) and is_valid_hash(id.trim_prefix(ID_PREFIX))


static func hash_of_id(id: String) -> String:
	return id.trim_prefix(ID_PREFIX) if is_embedded_id(id) else ""


static func is_valid_hash(h: String) -> bool:
	if h.length() != HASH_LEN:
		return false
	for i in h.length():
		var c := h.unicode_at(i)
		if not ((c >= 48 and c <= 57) or (c >= 97 and c <= 102)):
			return false
	return true


## Размер картинки по заголовку PNG (без декодирования); (0, 0), если это не PNG
static func png_size(bytes: PackedByteArray) -> Vector2i:
	if bytes.size() < 24:
		return Vector2i.ZERO
	for i in 8:
		if bytes[i] != _PNG_SIGNATURE[i]:
			return Vector2i.ZERO
	if bytes.slice(12, 16).get_string_from_ascii() != "IHDR":
		return Vector2i.ZERO
	var w := (bytes[16] << 24) | (bytes[17] << 16) | (bytes[18] << 8) | bytes[19]
	var h := (bytes[20] << 24) | (bytes[21] << 16) | (bytes[22] << 8) | bytes[23]
	return Vector2i(w, h)


## Годны ли байты как встроенная картинка: PNG, не больше MAX_BYTES, стороны от 1 до MAX_PX (по заголовку, до декодирования)
static func is_valid_png(bytes: PackedByteArray) -> bool:
	if bytes.is_empty() or bytes.size() > MAX_BYTES:
		return false
	var s := png_size(bytes)
	return s.x >= 1 and s.y >= 1 and s.x <= MAX_PX and s.y <= MAX_PX


## Картинка RGBA8 из байтов или null (не годится по размеру, не PNG, не декодируется)
static func decode(bytes: PackedByteArray) -> Image:
	if not is_valid_png(bytes):
		return null
	var img := Image.new()
	if img.load_png_from_buffer(bytes) != OK or img.is_empty():
		return null
	if img.is_compressed():
		img.decompress()
	img.convert(Image.FORMAT_RGBA8)
	return img


## Приводит картинку к виду для вкладывания: RGBA8, большая сторона не больше MAX_PX, PNG не больше MAX_BYTES (уменьшение шагами
## по SHRINK_STEP). Пустой массив, если картинка пустая или не удалось уложиться (стала меньше MIN_PX)
static func normalize(source: Image) -> PackedByteArray:
	if source == null or source.is_empty():
		return PackedByteArray()
	var work: Image = source.duplicate()
	if work.is_compressed():
		work.decompress()
	work.convert(Image.FORMAT_RGBA8)
	var big := maxi(work.get_width(), work.get_height())
	if big > MAX_PX:
		var k := float(MAX_PX) / big
		work.resize(maxi(roundi(work.get_width() * k), 1), maxi(roundi(work.get_height() * k), 1), Image.INTERPOLATE_LANCZOS)
	var bytes := work.save_png_to_buffer()
	var guard := 0
	while bytes.size() > MAX_BYTES and guard < SHRINK_GUARD:
		var w2 := roundi(work.get_width() * SHRINK_STEP)
		var h2 := roundi(work.get_height() * SHRINK_STEP)
		if w2 < MIN_PX or h2 < MIN_PX:
			return PackedByteArray()
		work.resize(w2, h2, Image.INTERPOLATE_LANCZOS)
		bytes = work.save_png_to_buffer()
		guard += 1
	return bytes if bytes.size() <= MAX_BYTES and is_valid_png(bytes) else PackedByteArray()


## Байты для вкладывания из файла (png, jpg, webp) или пустой массив: файла нет, не картинка, не удалось уложиться в пределы
static func from_file(path: String) -> PackedByteArray:
	var img := Image.load_from_file(path)
	if img == null:
		return PackedByteArray()
	return normalize(img)


static func total_bytes(pictures: Dictionary) -> int:
	var n := 0
	for k in pictures:
		var b: Variant = pictures[k]
		if b is PackedByteArray:
			n += (b as PackedByteArray).size()
	return n


## Кладёт байты (уже normalize) в pictures. Возвращает {ok: bool, id: String, reason: String}. Та же картинка (по хэшу) второй раз
## не хранится: возвращается её идентификатор
static func add(pictures: Dictionary, bytes: PackedByteArray) -> Dictionary:
	if not is_valid_png(bytes):
		return {"ok": false, "id": "", "reason": "Картинка не годится: нужен PNG не больше %d КБ и %d px по большой стороне." % [int(MAX_BYTES / 1024.0), MAX_PX]}
	var h := hash_of(bytes)
	if pictures.has(h):
		return {"ok": true, "id": id_of(h), "reason": ""}
	if pictures.size() >= MAX_PICTURES:
		return {"ok": false, "id": "", "reason": "В исполнении уже %d встроенных картинок (предел). Уберите надписи с ненужными картинками." % MAX_PICTURES}
	if total_bytes(pictures) + bytes.size() > MAX_TOTAL_BYTES:
		return {"ok": false, "id": "", "reason": "Встроенные картинки исполнения не должны занимать больше %d КБ (сейчас %d КБ, эта %d КБ)." %
			[int(MAX_TOTAL_BYTES / 1024.0), int(total_bytes(pictures) / 1024.0), int(bytes.size() / 1024.0)]}
	pictures[h] = bytes
	return {"ok": true, "id": id_of(h), "reason": ""}


## Убирает из pictures картинки, на которые не ссылается ни одна запись-картинка. Возвращает, сколько убрано
static func prune(pictures: Dictionary, records: Array) -> int:
	var used := {}
	for r in records:
		if r is Dictionary and str((r as Dictionary).get("type", "")) == InscriptionData.TYPE_IMAGE:
			var h := hash_of_id(str((r as Dictionary).get("decal", "")))
			if h != "":
				used[h] = true
	var removed := 0
	for k in pictures.keys():
		if not used.has(str(k)):
			pictures.erase(k)
			removed += 1
	return removed


## Проверенная копия картинок из файла или сейва (недоверенный ввод): значения PackedByteArray или строки base64; ключ верный хэш, байты
## годны и дают этот хэш; не больше MAX_PICTURES штук и MAX_TOTAL_BYTES вместе. Лишнее и негодное отбрасывается
static func sanitize(raw: Variant) -> Dictionary:
	var out := {}
	if not (raw is Dictionary):
		return out
	var src: Dictionary = raw
	var keys: Array = src.keys()
	keys.sort()
	var total := 0
	for k in keys:
		if out.size() >= MAX_PICTURES:
			break
		var h := str(k)
		if not is_valid_hash(h):
			continue
		var v: Variant = src[k]
		var bytes := PackedByteArray()
		if v is PackedByteArray:
			bytes = v
		elif v is String:
			if (v as String).length() > MAX_BYTES * 2:
				continue
			bytes = Marshalls.base64_to_raw(v)
		if not is_valid_png(bytes) or hash_of(bytes) != h or total + bytes.size() > MAX_TOTAL_BYTES:
			continue
		total += bytes.size()
		out[h] = bytes
	return out


## Картинки для JSON: хэш -> строка base64
static func to_json(pictures: Dictionary) -> Dictionary:
	var out := {}
	for k in pictures:
		var b: Variant = pictures[k]
		if b is PackedByteArray:
			out[str(k)] = Marshalls.raw_to_base64(b)
	return out


## Сводка для интерфейса: «Картинок внутри: 2 из 4, 95 КБ из 192 КБ» (с предупреждением от WARN_TOTAL_BYTES)
static func summary(pictures: Dictionary) -> String:
	var total := total_bytes(pictures)
	var s := "Картинок внутри исполнения: %d из %d, %d КБ из %d КБ." % [pictures.size(), MAX_PICTURES, ceili(total / 1024.0), int(MAX_TOTAL_BYTES / 1024.0)]
	if total >= WARN_TOTAL_BYTES:
		s += " Исполнение стало тяжёлым: каждый вагон с ним хранит свои копии в сейве."
	return s
