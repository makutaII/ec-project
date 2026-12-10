class_name BuildingElement extends RefCounted

# XX claude-buildings BG1 (новый файл)
########################
## BuildingElement. Элемент каталога пакета зданий: блок или деталь (ATTN_29 §29.10, этап BG1)
########################
## Блок это единица сегмента на сетке 0.5 ю (стена: угол, между углов; фундамент; крыша). Деталь это окно, дверь, труба, ставни:
## она ставится в слот блока. Элемент не знает о сцене: это данные (роль, меш, габарит, слоты), их читает BuildingPack.read.
## Оси Godot (так их отдаёт импортёр .glb): стена идёт вдоль +X, высота +Y, наружная грань смотрит в +Z, толщина уходит в -Z.
## Блок: origin в углу габарита, aabb.position = (0, 0, -глубина), то есть габарит x 0..W, y 0..H, z -T..0 (в Blender: min-угол).
## Деталь: центр по X и Y, задняя грань на Z = 0, тело уходит в +Z (наружу).
## Слот: {type, position, size}. position в системе блока (центр проёма на наружной грани, z около 0), size = (ширина, высота) проёма в ю.

enum Kind { BLOCK, DETAIL }

## Роль блока -> сегмент (ATTN_29 «Формат пакета (BG0)»). Вариант блока это та же роль с суффиксом _v2, _v3
const BLOCK_ROLES := {
	&"blk_found_corner": &"found",
	&"blk_found_span": &"found",
	&"blk_wall_corner_low": &"wall",
	&"blk_wall_corner_mid": &"wall",
	&"blk_wall_corner_up": &"wall",
	&"blk_wall_span_low": &"wall",
	&"blk_wall_span_mid": &"wall",
	&"blk_wall_span_up": &"wall",
	&"blk_roof_slope": &"roof",
	&"blk_roof_eave_corner": &"roof",
	&"blk_roof_ridge": &"roof",
	&"blk_roof_ridge_end": &"roof",
	&"blk_roof_gable": &"roof",
}
const DETAIL_TYPES: Array[StringName] = [&"window", &"door", &"chimney", &"shutter"]
const SLOT_TYPES: Array[StringName] = [&"window", &"door", &"chimney"]
const ROLE_PACK := &"bld_pack"

## Полная роль из .glb (blk_wall_span_low_v2, det_window_1)
var role: StringName = &""
## Роль без варианта (blk_wall_span_low) или тип детали с префиксом (det_window)
var base: StringName = &""
var kind: Kind = Kind.BLOCK
## Блок: found, wall, roof. Деталь: window, door, chimney, shutter
var segment: StringName = &""
## Блок: номер варианта (1 основной). Деталь: номер N из det_<тип>_<N>
var variant := 1
var node_name := ""
var mesh: Mesh
## На каждую поверхность меша: группа покраски BuildingStyles.Surf (по имени материала)
var surface_group := PackedInt32Array()
## Габарит меша с учётом масштаба узла, в системе узла элемента
var aabb := AABB()
var tris := 0
## [{type: StringName, position: Vector3, size: Vector2}]
var slots: Array[Dictionary] = []


func width() -> float:
	return aabb.size.x


func height() -> float:
	return aabb.size.y


func depth() -> float:
	return aabb.size.z


## Разбор роли: {} если роль чужая; иначе {kind: "pack"|"block"|"detail"|"slot", base, variant, segment}
static func parse_role(r: String) -> Dictionary:
	if r == String(ROLE_PACK):
		return {"kind": "pack", "base": ROLE_PACK, "variant": 1, "segment": &"pack"}
	var base_name := r
	var var_n := 1
	var rx := RegEx.create_from_string("^(blk_[a-z0-9_]+?)_v(\\d+)$")
	var m := rx.search(r)
	if m != null:
		base_name = m.get_string(1)
		var_n = m.get_string(2).to_int()
		if var_n < 2:
			return {}
	if BLOCK_ROLES.has(StringName(base_name)):
		return {"kind": "block", "base": StringName(base_name), "variant": var_n, "segment": BLOCK_ROLES[StringName(base_name)]}
	var rd := RegEx.create_from_string("^det_(window|door|chimney|shutter)_(\\d+)$")
	var md := rd.search(r)
	if md != null:
		return {"kind": "detail", "base": StringName("det_" + md.get_string(1)), "variant": md.get_string(2).to_int(), "segment": StringName(md.get_string(1))}
	var rs := RegEx.create_from_string("^slot_(window|door|chimney)$")
	var ms := rs.search(r)
	if ms != null:
		return {"kind": "slot", "base": StringName(r), "variant": 1, "segment": StringName(ms.get_string(1))}
	return {}


## Группа покраски по имени материала: paint_wall, paint_roof, paint_plinth, trim_*, glass_*. Остальное попадает в отделку (trim)
static func group_of(material_name: String) -> int:
	if material_name.begins_with("paint_wall"):
		return BuildingStyles.Surf.WALL
	if material_name.begins_with("paint_roof"):
		return BuildingStyles.Surf.ROOF
	if material_name.begins_with("paint_plinth"):
		return BuildingStyles.Surf.PLINTH
	if material_name.begins_with("glass_"):
		return BuildingStyles.Surf.GLASS
	return BuildingStyles.Surf.TRIM


## true, если material_name входит в одну из пяти групп v2 (иначе элемент всё равно читается, но красится как отделка)
static func is_known_material(material_name: String) -> bool:
	for pre in ["paint_wall", "paint_roof", "paint_plinth", "trim_", "glass_"]:
		if material_name.begins_with(pre):
			return true
	return false


## Элемент из узла-меша. parsed: результат parse_role (kind block или detail)
static func from_mesh_node(mi: MeshInstance3D, parsed: Dictionary, full_role: String) -> BuildingElement:
	var e := BuildingElement.new()
	e.role = StringName(full_role)
	e.base = parsed["base"]
	e.kind = Kind.BLOCK if parsed["kind"] == "block" else Kind.DETAIL
	e.segment = parsed["segment"]
	e.variant = parsed["variant"]
	e.node_name = String(mi.name)
	e.mesh = mi.mesh
	if mi.mesh != null:
		var sc := mi.transform.basis.get_scale()
		var box := mi.mesh.get_aabb()
		e.aabb = AABB(box.position * sc, box.size * sc.abs())
		for s in mi.mesh.get_surface_count():
			var mat := mi.mesh.surface_get_material(s)
			var nm := mat.resource_name if mat != null else ""
			e.surface_group.append(group_of(nm))
			var n_idx := mi.mesh.surface_get_array_index_len(s)
			if n_idx == 0:
				n_idx = mi.mesh.surface_get_array_len(s)
			e.tris += int(n_idx / 3.0)
	return e
