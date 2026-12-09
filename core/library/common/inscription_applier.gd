class_name InscriptionApplier extends RefCounted

# XX claude-library (новый файл)
########################
## InscriptionApplier. Надписи из ModelVariant.decals на меши модели (ATTN_22 §22.7.2.1, этапы D3b и D3c)
########################
## Один код для Library и игры (его вызывает VariantApplier.apply). По записям (InscriptionData) строит узлы Decal дочерними
## мешу кузова: надпись едет за вагоном. Картинка текста строится при загрузке (SubViewport) и кэшируется по ключу
## «текст, шрифт, высота, чёткость»: все вагоны с одной надписью делят одну текстуру.
## Идемпотентно: каждое применение заменяет прежние узлы надписей меша (свои узлы помечены метой META с номером записи в ModelVariant.decals).
## Замена атомарная: старые узлы снимаются, когда готовы картинки новых (без мигания). Если за время построения картинок пришло
## новое применение к тем же мешам, прежнее обрывается.
## Картинки-записи: встроенная форма, файл папки игры (res://) или картинка игрока внутри исполнения ("h:<хэш>", PictureStore, I4):
## байты берутся из ModelVariant.pictures (apply получает их третьим параметром), текстура кэшируется по хэшу и общая у всех вагонов.
## Бюджет (D3c): число узлов надписей на сцену ограничено QualityPreset.inscription_budget (0 выключает надписи); лишние не строятся.

const META := &"library_inscription"
const CACHE_MAX := 64
const DEFAULT_BUDGET := 200

## Принудительное выключение надписей (отладка); бюджет качества 0 тоже выключает
static var enabled := true
## Для тестов: >= 0 заменяет бюджет качества
static var budget_override := -1

const PICTURE_CACHE_MAX := 32

static var _cache := {}       # ключ картинки -> словарь PaintInscriptions.render_text
static var _pic_cache := {}   # хэш встроенной картинки -> {tex, w, h}
static var _inflight := {}    # ключ -> true, пока картинка строится
static var _gen := {}         # id меша -> номер последнего применения
static var _token := 0
static var _live: Array[Decal] = []


## records: ModelVariant.decals (или variant.get("decals")); meshes: меши кузова; pictures: ModelVariant.pictures (хэш -> байты PNG,
## нужны записям "h:<хэш>"). Ничего не возвращает: надписи появляются, когда готовы картинки (обычно через 2-3 кадра, у уже построенных сразу)
static func apply(meshes: Array, records: Variant, pictures: Variant = null) -> void:
	var valid: Array[MeshInstance3D] = []
	for m in meshes:
		if m is MeshInstance3D and is_instance_valid(m):
			valid.append(m)
	if valid.is_empty():
		return
	var items := InscriptionData.sanitize_indexed(records)
	var token := _next_token()
	for m in valid:
		_gen[m.get_instance_id()] = token
	if items.is_empty() or not enabled or budget() <= 0:
		_clear(valid)
		return
	_build(valid, items, token, pictures if pictures is Dictionary else {})


## Бюджет узлов надписей на сцену из пресета качества графики (QualityPreset.inscription_budget)
static func budget() -> int:
	if not enabled:
		return 0
	if budget_override >= 0:
		return budget_override
	var q: QualityPreset = GFX.get_quality() if GFX != null else null
	return q.inscription_budget if q != null else DEFAULT_BUDGET


## Сколько узлов надписей сейчас живо (во всех моделях сцены)
static func live_count() -> int:
	_prune_live()
	return _live.size()


## Узлы надписей меша (Decal с метой META)
static func decals_of(mesh: Node) -> Array[Decal]:
	var out: Array[Decal] = []
	if mesh == null or not is_instance_valid(mesh):
		return out
	for c in mesh.get_children():
		if c is Decal and c.has_meta(META):
			out.append(c)
	return out


## Узел надписи с номером записи index у меша или null
static func decal_of(mesh: Node, index: int) -> Decal:
	for d in decals_of(mesh):
		if int(d.get_meta(META)) == index:
			return d
	return null


## Номер записи надписи, лежащей под точкой мира (в коробке её Decal); при нескольких ближайшая к центру. -1 если нет
static func pick(mesh: Node, world_pos: Vector3) -> int:
	var best := -1
	var best_d := INF
	for d in decals_of(mesh):
		var l := d.global_transform.affine_inverse() * world_pos
		var half := d.size * 0.5
		if absf(l.x) > half.x or absf(l.y) > half.y or absf(l.z) > half.z:
			continue
		var dist := Vector2(l.x / maxf(half.x, 0.0001), l.z / maxf(half.z, 0.0001)).length()
		if dist < best_d:
			best_d = dist
			best = int(d.get_meta(META))
	return best


## Картинка надписи с кэшем: тот же словарь, что у PaintInscriptions.render_text, плюс "key". {} если не построилась. Вызывать через await.
## Параллельные вызовы с одним ключом строят картинку один раз
static func image_for(host: Node, text: String, font: String, cap_m: float, mm: float, plate := {}, text_color := Color.WHITE) -> Dictionary:
	var key := InscriptionData.key_of(text, font, cap_m, mm, plate, text_color)
	if _cache.has(key):
		return _cache[key]
	while _inflight.has(key):
		if not is_instance_valid(host):
			return {}
		await host.get_tree().process_frame
		if _cache.has(key):
			return _cache[key]
	_inflight[key] = true
	var d: Dictionary
	if plate.is_empty():
		d = await PaintInscriptions.render_text(host, text, font, cap_m, mm)
	else:
		d = await PaintInscriptions.render_plate(host, text, font, cap_m, mm, text_color, plate)
	_inflight.erase(key)
	if d.is_empty():
		return {}
	d["key"] = key
	if _cache.size() >= CACHE_MAX:
		_cache.erase(_cache.keys()[0])
	_cache[key] = d
	return d


## Картинка из кэша по ключу (InscriptionData.key) без построения; {} если её там нет
static func cached(key: String) -> Dictionary:
	return _cache.get(key, {})


## Можно ли выбрать картинку-декаль для надписи: встроенная форма или файл из папок игры (res://) и пользователя (user://).
## Файл пользователя при постановке вкладывается в исполнение (PictureStore) и в записи получает идентификатор "h:<хэш>"
static func picture_allowed(id: String) -> bool:
	if PaintDecals.is_builtin(id):
		return true
	return id.begins_with(PaintDecals.FILE_PREFIX) and PaintDecals.file_path(id) != ""


## Файл из папки пользователя: на другом ПК его нет, поэтому в запись он попадает только вложенным в исполнение
static func picture_is_user_file(id: String) -> bool:
	return id.begins_with(PaintDecals.FILE_PREFIX) and PaintDecals.file_path(id).begins_with("user://")


## Картинка-декаль для узла надписи: {tex (с мипами), w, h, key, decal} или {}, если такой нет или она не читается.
## pictures: ModelVariant.pictures (для "h:<хэш>"). allow_user: брать и файлы из папки пользователя (предпросмотр в Library; в запись они
## не попадают, там вложенная картинка). Текстуру кэширует PaintDecals (для файлов) и _pic_cache (для вложенных): надписи с одной картинкой делят её
static func picture_for(id: String, pictures: Dictionary = {}, allow_user := false) -> Dictionary:
	if PictureStore.is_embedded_id(id):
		return _embedded_picture(id, pictures)
	if id.begins_with(PaintDecals.FILE_PREFIX) and not PaintDecals.has(id):
		PaintDecals.refresh()          # в игре списка файлов ещё нет: Library его не перечитывала
	if not picture_allowed(id):
		return {}
	if picture_is_user_file(id) and not allow_user:
		return {}
	var tex := PaintDecals.texture(id)
	var img := PaintDecals.image(id)
	if tex == null or img == null:
		return {}
	return {"tex": tex, "w": img.get_width(), "h": img.get_height(), "key": InscriptionData.picture_key(id), "decal": id}


## Сбросить кэш картинок (смена шрифтов в папке и т.п.)
static func clear_cache() -> void:
	_cache.clear()
	_pic_cache.clear()


## Вложенная картинка "h:<хэш>": байты из pictures (PackedByteArray или base64), хэш должен совпасть, размеры в пределах PictureStore.
## {} если байтов нет, они негодны или не декодируются
static func _embedded_picture(id: String, pictures: Dictionary) -> Dictionary:
	var h := PictureStore.hash_of_id(id)
	if h.is_empty():
		return {}
	if _pic_cache.has(h):
		return _picture_result(id, _pic_cache[h])
	var raw: Variant = pictures.get(h)
	var bytes := PackedByteArray()
	if raw is PackedByteArray:
		bytes = raw
	elif raw is String:
		bytes = Marshalls.base64_to_raw(raw)
	if PictureStore.hash_of(bytes) != h:
		return {}
	var img := PictureStore.decode(bytes)
	if img == null:
		return {}
	img.fix_alpha_edges()
	img.generate_mipmaps()
	if _pic_cache.size() >= PICTURE_CACHE_MAX:
		_pic_cache.erase(_pic_cache.keys()[0])
	_pic_cache[h] = {"tex": ImageTexture.create_from_image(img), "w": img.get_width(), "h": img.get_height()}
	return _picture_result(id, _pic_cache[h])


static func _picture_result(id: String, e: Dictionary) -> Dictionary:
	return {"tex": e["tex"], "w": e["w"], "h": e["h"], "key": InscriptionData.picture_key(id), "decal": id}


# ==========================================
# ВНУТРЕННЕЕ
# ==========================================

static func _next_token() -> int:
	_token += 1
	if _gen.size() > 256:
		for id in _gen.keys():
			if not is_instance_valid(instance_from_id(int(id))):
				_gen.erase(id)
	return _token


static func _superseded(meshes: Array[MeshInstance3D], token: int) -> bool:
	var alive := 0
	for m in meshes:
		if is_instance_valid(m):
			alive += 1
			if int(_gen.get(m.get_instance_id(), -1)) != token:
				return true
	return alive == 0


static func _prune_live() -> void:
	var keep: Array[Decal] = []
	for d in _live:
		if is_instance_valid(d) and not d.is_queued_for_deletion():
			keep.append(d)
	_live = keep


## Снимает узлы надписей с мешей
static func _clear(meshes: Array[MeshInstance3D]) -> void:
	for m in meshes:
		for d in decals_of(m):
			m.remove_child(d)
			d.queue_free()
	_prune_live()


static func _mesh_named(meshes: Array[MeshInstance3D], mesh_name: String) -> MeshInstance3D:
	for m in meshes:
		if is_instance_valid(m) and str(m.name) == mesh_name:
			return m
	return null


static func _build(meshes: Array[MeshInstance3D], items: Array, token: int, pictures: Dictionary = {}) -> void:
	var host: Node = meshes[0]
	if not host.is_inside_tree():
		await host.tree_entered
	var images := {}
	for it in items:
		var rec: Dictionary = it["rec"]
		var key := InscriptionData.key(rec)
		if images.has(key):
			continue
		if InscriptionData.is_image(rec):
			var pic := picture_for(str(rec["decal"]), pictures)
			if pic.is_empty():
				push_warning("InscriptionApplier: картинка %s недоступна (нет в папке игры res://data/library/paint_decals или внутри исполнения), запись пропущена" % str(rec["decal"]))
			images[key] = pic
			continue
		var d := await image_for(host, str(rec["text"]), str(rec["font"]), InscriptionData.cap_m(rec), float(rec["mm"]), InscriptionData.plate_of(rec), InscriptionData.color_of(rec))
		if _superseded(meshes, token):
			return
		images[key] = d
	if _superseded(meshes, token):
		return
	_clear(meshes)
	var room := budget() - _live.size()
	var skipped := 0
	for it in items:
		var rec: Dictionary = it["rec"]
		var img: Dictionary = images.get(InscriptionData.key(rec), {})
		var mi := _mesh_named(meshes, str(rec["mesh"]))
		if img.is_empty() or mi == null:
			continue
		if room <= 0:
			skipped += 1
			continue
		room -= 1
		var size: Vector2
		if InscriptionData.is_image(rec):
			var wm := InscriptionData.width_m(rec)
			size = Vector2(wm, wm * float(img["h"]) / maxf(float(img["w"]), 1.0))
		else:
			size = PaintInscriptions.world_size(int(img["w"]), int(img["h"]), int(img["font_px"]), InscriptionData.cap_m(rec), 1.0)
		# у таблички цвета внутри картинки: modulate белый (иначе цвет умножился бы второй раз)
		var dec := PaintInscriptions.build_decal(img["tex"], size, Color.WHITE if InscriptionData.has_plate(rec) else InscriptionData.color_of(rec))
		dec.set_meta(META, int(it["i"]))
		mi.add_child(dec)
		var n := InscriptionData.normal_of(rec)
		dec.transform = Transform3D(PaintInscriptions.decal_basis(n, PaintBrushes.decal_right(n, float(rec["angle"]))), InscriptionData.pos_of(rec))
		_live.append(dec)
	if skipped > 0:
		push_warning("InscriptionApplier: бюджет надписей %d исчерпан, не построено %d (QualityPreset.inscription_budget)" % [budget(), skipped])
