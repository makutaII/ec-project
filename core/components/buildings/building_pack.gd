class_name BuildingPack extends RefCounted

# XX claude-buildings BG1 (новый файл)
########################
## BuildingPack. Пакет блоков одного стиля, прочитанный из .glb (ATTN_29 §29.10, этап BG1)
########################
## Один .glb это один пакет: корень с role = bld_pack (свойства style, module), под ним блоки (blk_*) и детали (det_*) мешами,
## под блоками слоты (slot_*) пустышками. Blender-плагин tools/blender/ec_building_tools.py ставит роли как Custom Properties,
## Godot-импортёр кладёт их в метаданные узла "extras" (как у комнат, RoomGlb). read() разбирает уже загруженную сцену:
## его можно вызвать и на дереве, собранном в коде (тест), файл для этого не нужен.
## Нарушения не бросают: errors (пакет непригоден: нет корня, module не 0.5, две части с одной ролью), warnings (читается, но есть замечания).
## Остальные проверки (стыки, высота этажа, слоты в блоке) делает Blender-плагин и glb_preflight (этап BG2): здесь только то,
## без чего раскладка не соберёт здание.

const MODULE := 0.5
## Допуск на сетку и положение origin, ю (как у Blender-плагина с запасом на float32 в .glb)
const GRID_TOL := 0.011

## Id пакета = имя папки и файла (data/buildings/packs/<id>/<id>.glb)
var id: StringName = &""
var source := ""
## Свойство style корня (id стиля внутри файла)
var style := ""
var module := MODULE
## Роль (StringName) -> BuildingElement. Роль полная: blk_wall_span_low_v2
var elements: Dictionary = {}
var errors := PackedStringArray()
var warnings := PackedStringArray()


## Пакет пригоден, если нет ошибок и есть хотя бы один элемент
func usable() -> bool:
	return errors.is_empty() and not elements.is_empty()


## Блок по роли без варианта и номеру варианта (1 основной). null, если такого нет
func block(base: StringName, variant := 1) -> BuildingElement:
	for e: BuildingElement in elements.values():
		if e.kind == BuildingElement.Kind.BLOCK and e.base == base and e.variant == variant:
			return e
	return null


## Все варианты блока по возрастанию номера (основной первым)
func variants(base: StringName) -> Array[BuildingElement]:
	var out: Array[BuildingElement] = []
	for e: BuildingElement in elements.values():
		if e.kind == BuildingElement.Kind.BLOCK and e.base == base:
			out.append(e)
	out.sort_custom(func(a: BuildingElement, b: BuildingElement) -> bool: return a.variant < b.variant)
	return out


## Детали типа (window, door, chimney, shutter) по возрастанию номера
func details(type: StringName) -> Array[BuildingElement]:
	var out: Array[BuildingElement] = []
	for e: BuildingElement in elements.values():
		if e.kind == BuildingElement.Kind.DETAIL and e.segment == type:
			out.append(e)
	out.sort_custom(func(a: BuildingElement, b: BuildingElement) -> bool: return a.variant < b.variant)
	return out


## Блоки, которых в пакете нет совсем (ни основного, ни вариантов): их подставит процедурная замена v1
func missing_blocks() -> Array[StringName]:
	var out: Array[StringName] = []
	for b: StringName in BuildingElement.BLOCK_ROLES:
		if block(b) == null and variants(b).is_empty():
			out.append(b)
	return out


## Слоты типа во всех блоках: [{block: BuildingElement, type, position, size}]
func slots_of(type: StringName) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for e: BuildingElement in elements.values():
		for s in e.slots:
			if s["type"] == type:
				out.append({"block": e, "type": type, "position": s["position"], "size": s["size"]})
	return out


## Метаданные Blender узла (пустой словарь, если их нет)
static func extras_of(n: Node) -> Dictionary:
	if n == null or not n.has_meta("extras"):
		return {}
	var v: Variant = n.get_meta("extras")
	if v is Dictionary:
		return v
	return {}


static func role_of(n: Node) -> String:
	return str(extras_of(n).get("role", ""))


static func _collect(n: Node, out: Array[Node]) -> void:
	out.append(n)
	for c in n.get_children():
		_collect(c, out)


static func _on_grid(v: float) -> bool:
	var k := roundf(v / MODULE)
	return k >= 1.0 and absf(v - k * MODULE) <= GRID_TOL


## Разбор сцены root (корень импортированного .glb или дерево, собранное в коде). Не бросает: всё в errors и warnings
static func read(root: Node, pack_id: StringName) -> BuildingPack:
	var p := BuildingPack.new()
	p.id = pack_id
	if root == null:
		p.errors.append("Сцена пакета пуста.")
		return p
	var nodes: Array[Node] = []
	_collect(root, nodes)
	var roots: Array[Node] = []
	for n in nodes:
		if role_of(n) == String(BuildingElement.ROLE_PACK):
			roots.append(n)
	if roots.is_empty():
		p.errors.append("Нет корня пакета: узла с role = bld_pack.")
	elif roots.size() > 1:
		p.errors.append("Корней пакета %d, нужен ровно один." % roots.size())
	else:
		var ex := extras_of(roots[0])
		p.style = str(ex.get("style", ""))
		if p.style == "":
			p.warnings.append("У корня пакета нет свойства style.")
		var mod: Variant = ex.get("module", MODULE)
		if (mod is float or mod is int):
			p.module = float(mod)
		else:
			p.warnings.append("Свойство module корня не число, принято %s." % MODULE)
		if absf(p.module - MODULE) > 1e-6:
			p.errors.append("module = %s, сетка пакета зафиксирована: %s ю." % [p.module, MODULE])
	for n in nodes:
		var r := role_of(n)
		if r == "" or r == String(BuildingElement.ROLE_PACK):
			continue
		var parsed := BuildingElement.parse_role(r)
		if parsed.is_empty():
			p.warnings.append("Неизвестная роль '%s' (узел '%s'): пропущена." % [r, n.name])
			continue
		var kind: String = parsed["kind"]
		if kind == "slot":
			continue   # слоты читаются с блоком
		var mi := n as MeshInstance3D
		if mi == null or mi.mesh == null:
			p.warnings.append("Узел '%s' с ролью '%s' не меш: пропущен." % [n.name, r])
			continue
		if p.elements.has(StringName(r)):
			p.errors.append("Две части с ролью '%s' (узлы '%s' и '%s')." % [r, (p.elements[StringName(r)] as BuildingElement).node_name, n.name])
			continue
		var e := BuildingElement.from_mesh_node(mi, parsed, r)
		p._check_element(e, mi)
		if kind == "block":
			p._read_slots(e, mi)
		p.elements[e.role] = e
	if roots.size() == 1 and p.elements.is_empty():
		p.warnings.append("В пакете нет ни одного блока или детали с ролью.")
	return p


## Предупреждения по одному элементу: размеры на сетке, origin, масштаб, материалы. Всё необязательное для чтения
func _check_element(e: BuildingElement, mi: MeshInstance3D) -> void:
	var sc := mi.transform.basis.get_scale()
	if not (is_equal_approx(sc.x, 1.0) and is_equal_approx(sc.y, 1.0) and is_equal_approx(sc.z, 1.0)):
		warnings.append("Узел '%s': масштаб %s, ожидается (1, 1, 1)." % [e.node_name, sc])
	if e.surface_group.is_empty():
		warnings.append("Узел '%s': у меша нет поверхностей." % e.node_name)
	for s in mi.mesh.get_surface_count():
		var mat := mi.mesh.surface_get_material(s)
		var nm := mat.resource_name if mat != null else ""
		if nm == "":
			warnings.append("Узел '%s': у поверхности %d нет материала." % [e.node_name, s])
		elif not BuildingElement.is_known_material(nm):
			warnings.append("Узел '%s': материал '%s' не входит в пять групп (paint_wall, paint_roof, paint_plinth, trim_, glass_): красится как отделка." % [e.node_name, nm])
	var a := e.aabb
	if e.kind == BuildingElement.Kind.BLOCK:
		for ax in 3:
			if not _on_grid(a.size[ax]):
				warnings.append("Блок '%s': размер %s не кратен модулю %s." % [e.node_name, a.size, MODULE])
				break
		if absf(a.position.x) > GRID_TOL or absf(a.position.y) > GRID_TOL or absf(a.end.z) > GRID_TOL:
			warnings.append("Блок '%s': origin не в углу габарита (ожидается x 0..W, y 0..H, z -T..0), габарит %s." % [e.node_name, a])
	else:
		var c := a.get_center()
		if absf(c.x) > GRID_TOL or absf(c.y) > GRID_TOL or absf(a.position.z) > GRID_TOL:
			warnings.append("Деталь '%s': origin не по правилу (центр по X и Y, задняя грань на Z = 0), габарит %s." % [e.node_name, a])


func _read_slots(e: BuildingElement, mi: MeshInstance3D) -> void:
	for c in mi.get_children():
		var r := role_of(c)
		if r == "":
			continue
		var parsed := BuildingElement.parse_role(r)
		if parsed.is_empty() or parsed["kind"] != "slot":
			continue
		var n3 := c as Node3D
		if n3 == null:
			warnings.append("Слот '%s' не Node3D: пропущен." % c.name)
			continue
		var ex := extras_of(c)
		var w: Variant = ex.get("w", null)
		var h: Variant = ex.get("h", null)
		if not ((w is float or w is int) and (h is float or h is int)) or float(w) <= 0.0 or float(h) <= 0.0:
			warnings.append("У слота '%s' нет размеров w и h (числа больше нуля): пропущен." % c.name)
			continue
		e.slots.append({"type": parsed["segment"], "position": n3.position, "size": Vector2(float(w), float(h))})
