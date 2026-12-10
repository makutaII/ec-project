class_name BuildingCatalog extends RefCounted

# XX claude-buildings BG1 (новый файл)
########################
## BuildingCatalog. Каталог пакетов блоков зданий (ATTN_29 §29.10, этап BG1)
########################
## Источник один: data/buildings/packs/<id>/<id>.glb (экспорт Blender-плагина ec_building_tools.py, один .glb это один стиль).
## Каталог читает только эти папки, без рекурсии. Пакет загружается один раз и кэшируется; reload() сбрасывает кэш.
## pack(id) никогда не возвращает null и не бросает: нет файла или он битый, пакет приходит с errors, usable() = false.
## Расширение каталога: положить папку с .glb, кода менять не нужно.

const PACKS_DIR := "res://data/buildings/packs"

static var _cache: Dictionary = {}


## Путь .glb пакета
static func pack_path(id: StringName) -> String:
	return "%s/%s/%s.glb" % [PACKS_DIR, id, id]


## Id всех пакетов, у которых есть импортированный .glb (по алфавиту)
static func ids() -> Array[StringName]:
	var out: Array[StringName] = []
	for d in DirAccess.get_directories_at(PACKS_DIR):
		var id := StringName(d)
		if ResourceLoader.exists(pack_path(id)):
			out.append(id)
	out.sort()
	return out


## Пакет по id (кэшируется). Не null: при ошибке в errors причина
static func pack(id: StringName) -> BuildingPack:
	if _cache.has(id):
		return _cache[id]
	var p := _load(id)
	_cache[id] = p
	return p


static func reload() -> void:
	_cache.clear()


## Строки для проверки каталога: по каждому пакету ошибки и предупреждения; пусто, если всё чисто
static func validate() -> PackedStringArray:
	var out := PackedStringArray()
	for id in ids():
		var p := pack(id)
		for e in p.errors:
			out.append("%s: ERROR %s" % [id, e])
		for w in p.warnings:
			out.append("%s: WARN %s" % [id, w])
	return out


static func _load(id: StringName) -> BuildingPack:
	var path := pack_path(id)
	if not ResourceLoader.exists(path):
		var miss := BuildingPack.new()
		miss.id = id
		miss.source = path
		miss.errors.append("Файл пакета не найден или не импортирован: %s" % path)
		return miss
	var scene := ResourceLoader.load(path) as PackedScene
	if scene == null:
		var bad := BuildingPack.new()
		bad.id = id
		bad.source = path
		bad.errors.append("Файл не загрузился как сцена: %s" % path)
		return bad
	var root := scene.instantiate()
	var p := BuildingPack.read(root, id)
	p.source = path
	root.free()   # меши остаются: ими владеют ресурсы, а не узлы
	return p
