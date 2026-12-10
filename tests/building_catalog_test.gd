extends Node

# XX claude-buildings BG1 (новый файл)
## Проверка этапа BG1 (ATTN_29 §29.10): разбор ролей, чтение пакета блоков из сцены и из .glb, каталог.
## Запуск: открыть tests/building_catalog_test.tscn и нажать F6.
## Итог в Output: строки PASS/FAIL/SKIP и «Building catalog: n/m». Сцена закрывается сама с кодом 0 (всё прошло) или 1.
## Часть «из файла» читает data/buildings/packs/ref/ref.glb: Godot должен был его импортировать (открыть проект в редакторе один раз).
## Если файл не импортирован, эти проверки пропускаются (SKIP) и в итог не входят.

const REF_ID := &"ref"

var _ok := 0
var _all := 0


func _ready() -> void:
	_test_roles()
	_test_group_of()
	_test_pack_from_tree()
	_test_broken_trees()
	_test_catalog_missing()
	_test_catalog_ref()
	print("Building catalog: %d/%d" % [_ok, _all])
	get_tree().quit(0 if _ok == _all else 1)


func _check(label: String, cond: bool, detail := "") -> void:
	_all += 1
	if cond:
		_ok += 1
	print("%s %s %s" % ["PASS" if cond else "FAIL", label, detail])


# --- роли и группы ---

func _test_roles() -> void:
	var cases := {
		"bld_pack": ["pack", &"bld_pack", 1, &"pack"],
		"blk_wall_span_low": ["block", &"blk_wall_span_low", 1, &"wall"],
		"blk_wall_span_low_v3": ["block", &"blk_wall_span_low", 3, &"wall"],
		"blk_found_corner": ["block", &"blk_found_corner", 1, &"found"],
		"blk_roof_ridge_end_v2": ["block", &"blk_roof_ridge_end", 2, &"roof"],
		"det_window_2": ["detail", &"det_window", 2, &"window"],
		"det_chimney_1": ["detail", &"det_chimney", 1, &"chimney"],
		"slot_door": ["slot", &"slot_door", 1, &"door"],
	}
	for r: String in cases:
		var p := BuildingElement.parse_role(r)
		var exp: Array = cases[r]
		_check("parse_role %s" % r, not p.is_empty() and p["kind"] == exp[0] and p["base"] == exp[1] and p["variant"] == exp[2] and p["segment"] == exp[3], str(p))
	for bad in ["blk_wall", "det_window", "det_window_x", "slot_shutter", "blk_wall_span_low_v1", "BLK", "", "buffer_1", "body"]:
		_check("parse_role отвергает '%s'" % bad, BuildingElement.parse_role(bad).is_empty())
	_check("все блоки BLOCK_ROLES разбираются", BuildingElement.BLOCK_ROLES.size() == 13 and BuildingElement.BLOCK_ROLES.keys().all(func(k: StringName) -> bool: return not BuildingElement.parse_role(String(k)).is_empty()))


func _test_group_of() -> void:
	_check("группы: paint_wall", BuildingElement.group_of("paint_wall") == BuildingStyles.Surf.WALL)
	_check("группы: paint_wall_2", BuildingElement.group_of("paint_wall_2") == BuildingStyles.Surf.WALL)
	_check("группы: paint_roof", BuildingElement.group_of("paint_roof") == BuildingStyles.Surf.ROOF)
	_check("группы: paint_plinth", BuildingElement.group_of("paint_plinth") == BuildingStyles.Surf.PLINTH)
	_check("группы: trim_frame", BuildingElement.group_of("trim_frame") == BuildingStyles.Surf.TRIM)
	_check("группы: glass_window", BuildingElement.group_of("glass_window") == BuildingStyles.Surf.GLASS)
	_check("группы: чужое имя это отделка", BuildingElement.group_of("Material.001") == BuildingStyles.Surf.TRIM)
	_check("известные материалы", BuildingElement.is_known_material("glass_x") and not BuildingElement.is_known_material("Material"))


# --- дерево в коде (оси Godot: стена вдоль X, высота Y, наружу +Z, толщина в -Z) ---

func _mat(n: String) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.resource_name = n
	return m


func _add_box(am: ArrayMesh, lo: Vector3, hi: Vector3, mat_name: String) -> void:
	var v := PackedVector3Array()
	var nr := PackedVector3Array()
	var ix := PackedInt32Array()
	var faces := [
		[Vector3.RIGHT, [Vector3(hi.x, lo.y, hi.z), Vector3(hi.x, lo.y, lo.z), Vector3(hi.x, hi.y, lo.z), Vector3(hi.x, hi.y, hi.z)]],
		[Vector3.LEFT, [Vector3(lo.x, lo.y, lo.z), Vector3(lo.x, lo.y, hi.z), Vector3(lo.x, hi.y, hi.z), Vector3(lo.x, hi.y, lo.z)]],
		[Vector3.UP, [Vector3(lo.x, hi.y, hi.z), Vector3(hi.x, hi.y, hi.z), Vector3(hi.x, hi.y, lo.z), Vector3(lo.x, hi.y, lo.z)]],
		[Vector3.DOWN, [Vector3(lo.x, lo.y, lo.z), Vector3(hi.x, lo.y, lo.z), Vector3(hi.x, lo.y, hi.z), Vector3(lo.x, lo.y, hi.z)]],
		[Vector3.BACK, [Vector3(lo.x, lo.y, hi.z), Vector3(hi.x, lo.y, hi.z), Vector3(hi.x, hi.y, hi.z), Vector3(lo.x, hi.y, hi.z)]],
		[Vector3.FORWARD, [Vector3(hi.x, lo.y, lo.z), Vector3(lo.x, lo.y, lo.z), Vector3(lo.x, hi.y, lo.z), Vector3(hi.x, hi.y, lo.z)]],
	]
	for f in faces:
		var k := v.size()
		for p: Vector3 in f[1]:
			v.append(p)
			nr.append(f[0])
		ix.append_array(PackedInt32Array([k, k + 1, k + 2, k, k + 2, k + 3]))
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = v
	arrays[Mesh.ARRAY_NORMAL] = nr
	arrays[Mesh.ARRAY_INDEX] = ix
	am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	am.surface_set_material(am.get_surface_count() - 1, _mat(mat_name))


## Блок: x 0..w, y 0..h, z -t..0 (origin в углу габарита)
func _block(role: String, w: float, h: float, t: float, mat_name: String) -> MeshInstance3D:
	var am := ArrayMesh.new()
	_add_box(am, Vector3(0, 0, -t), Vector3(w, h, 0), mat_name)
	var mi := MeshInstance3D.new()
	mi.name = role
	mi.mesh = am
	mi.set_meta("extras", {"role": role})
	return mi


func _slot(role: String, pos: Vector3, w: Variant, h: Variant) -> Node3D:
	var n := Node3D.new()
	n.name = role
	n.position = pos
	var ex := {"role": role}
	if w != null:
		ex["w"] = w
	if h != null:
		ex["h"] = h
	n.set_meta("extras", ex)
	return n


func _window() -> MeshInstance3D:
	var am := ArrayMesh.new()
	_add_box(am, Vector3(-0.6, -0.7, 0.0), Vector3(0.6, 0.7, 0.08), "trim_frame")
	_add_box(am, Vector3(-0.5, -0.6, 0.08), Vector3(0.5, 0.6, 0.1), "glass_window")
	var mi := MeshInstance3D.new()
	mi.name = "det_window_1"
	mi.mesh = am
	mi.set_meta("extras", {"role": "det_window_1"})
	return mi


func _tree(style := "t", module: Variant = 0.5) -> Node3D:
	var root := Node3D.new()
	root.name = "pack_root"
	root.set_meta("extras", {"role": "bld_pack", "style": style, "module": module})
	root.add_child(_block("blk_found_span", 2.0, 0.5, 0.5, "paint_plinth"))
	root.add_child(_block("blk_wall_corner_low", 1.0, 3.0, 1.0, "paint_wall"))
	var span := _block("blk_wall_span_low", 2.0, 3.0, 0.5, "paint_wall")
	span.add_child(_slot("slot_window", Vector3(1.0, 1.5, 0.0), 1.0, 1.2))
	root.add_child(span)
	root.add_child(_block("blk_wall_span_low_v2", 4.0, 3.0, 0.5, "paint_wall"))
	root.add_child(_block("blk_roof_slope", 2.0, 1.5, 3.0, "paint_roof"))
	root.add_child(_window())
	return root


func _test_pack_from_tree() -> void:
	var root := _tree()
	var p := BuildingPack.read(root, &"t")
	_check("дерево: пакет пригоден", p.usable(), str(p.errors))
	_check("дерево: нет ошибок и предупреждений", p.errors.is_empty() and p.warnings.is_empty(), str(p.warnings))
	_check("дерево: style и module", p.style == "t" and is_equal_approx(p.module, 0.5))
	_check("дерево: шесть элементов", p.elements.size() == 6, str(p.elements.keys()))
	var span := p.block(&"blk_wall_span_low")
	_check("дерево: блок найден по роли", span != null and span.kind == BuildingElement.Kind.BLOCK and span.segment == &"wall")
	_check("дерево: габарит блока (2, 3, 0.5)", span != null and span.aabb.size.is_equal_approx(Vector3(2.0, 3.0, 0.5)), str(span.aabb if span else null))
	_check("дерево: origin блока в углу", span != null and span.aabb.position.is_equal_approx(Vector3(0, 0, -0.5)))
	_check("дерево: ширина, высота, глубина", span != null and is_equal_approx(span.width(), 2.0) and is_equal_approx(span.height(), 3.0) and is_equal_approx(span.depth(), 0.5))
	_check("дерево: группа покраски стены", span != null and span.surface_group.size() == 1 and span.surface_group[0] == BuildingStyles.Surf.WALL)
	_check("дерево: 12 треугольников у коробки", span != null and span.tris == 12, str(span.tris if span else -1))
	var v2 := p.block(&"blk_wall_span_low", 2)
	_check("дерево: вариант _v2", v2 != null and v2.variant == 2 and is_equal_approx(v2.width(), 4.0))
	var vs := p.variants(&"blk_wall_span_low")
	_check("дерево: варианты по порядку", vs.size() == 2 and vs[0].variant == 1 and vs[1].variant == 2)
	_check("дерево: нет такого варианта", p.block(&"blk_wall_span_low", 3) == null)
	_check("дерево: слот окна", span != null and span.slots.size() == 1 and span.slots[0]["type"] == &"window" and span.slots[0]["size"].is_equal_approx(Vector2(1.0, 1.2)) and span.slots[0]["position"].is_equal_approx(Vector3(1.0, 1.5, 0.0)))
	var ss := p.slots_of(&"window")
	_check("дерево: slots_of", ss.size() == 1 and ss[0]["block"] == span)
	_check("дерево: нет слотов двери", p.slots_of(&"door").is_empty())
	var wins := p.details(&"window")
	_check("дерево: деталь окна", wins.size() == 1 and wins[0].kind == BuildingElement.Kind.DETAIL and wins[0].variant == 1)
	_check("дерево: у окна две поверхности (отделка, стекло)", wins.size() == 1 and wins[0].surface_group.size() == 2 and wins[0].surface_group[0] == BuildingStyles.Surf.TRIM and wins[0].surface_group[1] == BuildingStyles.Surf.GLASS)
	_check("дерево: окно 24 треугольника", wins.size() == 1 and wins[0].tris == 24)
	var miss := p.missing_blocks()
	_check("дерево: недостающие блоки", miss.size() == 13 - 4 and miss.has(&"blk_wall_corner_up") and not miss.has(&"blk_wall_span_low"), str(miss))
	root.free()


func _test_broken_trees() -> void:
	var p := BuildingPack.read(null, &"x")
	_check("битый: пустая сцена не падает", not p.usable() and not p.errors.is_empty())
	var bare := Node3D.new()
	bare.add_child(_block("blk_wall_span_low", 2.0, 3.0, 0.5, "paint_wall"))
	p = BuildingPack.read(bare, &"x")
	_check("битый: нет корня пакета", not p.usable() and _has(p.errors, "Нет корня пакета"), str(p.errors))
	bare.free()

	var two := _tree()
	var extra := Node3D.new()
	extra.set_meta("extras", {"role": "bld_pack", "style": "b"})
	two.add_child(extra)
	p = BuildingPack.read(two, &"x")
	_check("битый: два корня", not p.usable() and _has(p.errors, "Корней пакета 2"))
	two.free()

	var wrong := _tree("t", 1.0)
	p = BuildingPack.read(wrong, &"x")
	_check("битый: module не 0.5", not p.usable() and _has(p.errors, "module = 1"), str(p.errors))
	wrong.free()

	var dup := _tree()
	var d2 := _block("blk_wall_span_low", 2.0, 3.0, 0.5, "paint_wall")
	d2.name = "copy"
	dup.add_child(d2)
	p = BuildingPack.read(dup, &"x")
	_check("битый: две части с одной ролью", not p.usable() and _has(p.errors, "Две части с ролью"))
	dup.free()

	var unk := _tree()
	var u := _block("blk_wall_top", 2.0, 3.0, 0.5, "paint_wall")
	unk.add_child(u)
	p = BuildingPack.read(unk, &"x")
	_check("битый: неизвестная роль это предупреждение", p.usable() and _has(p.warnings, "Неизвестная роль 'blk_wall_top'"))
	unk.free()

	var off := _tree()
	var o := _block("blk_wall_span_mid", 2.3, 3.0, 0.5, "paint_wall")
	off.add_child(o)
	p = BuildingPack.read(off, &"x")
	_check("битый: размер не по сетке", p.usable() and _has(p.warnings, "не кратен модулю"), str(p.warnings))
	off.free()

	var org := _tree()
	var o2 := _block("blk_wall_span_up", 2.0, 3.0, 0.5, "paint_wall")
	(o2.mesh as ArrayMesh).clear_surfaces()
	_add_box(o2.mesh as ArrayMesh, Vector3(-1, 0, -0.5), Vector3(1, 3, 0), "paint_wall")
	org.add_child(o2)
	p = BuildingPack.read(org, &"x")
	_check("битый: origin не в углу блока", _has(p.warnings, "origin не в углу"), str(p.warnings))
	org.free()

	var mat := _tree()
	mat.add_child(_block("blk_roof_ridge", 2.0, 1.0, 1.0, "Material.001"))
	p = BuildingPack.read(mat, &"x")
	_check("битый: материал вне групп", p.usable() and _has(p.warnings, "не входит в пять групп"))
	mat.free()

	var nm := _tree()
	var notmesh := Node3D.new()
	notmesh.name = "empty_part"
	notmesh.set_meta("extras", {"role": "blk_roof_gable"})
	nm.add_child(notmesh)
	p = BuildingPack.read(nm, &"x")
	_check("битый: роль на не-меше", p.usable() and _has(p.warnings, "не меш"))
	nm.free()

	var ns := _tree()
	var spanx := ns.get_node("blk_wall_span_low")
	spanx.add_child(_slot("slot_door", Vector3(1.0, 1.0, 0.0), null, 2.0))
	p = BuildingPack.read(ns, &"x")
	_check("битый: слот без w пропущен", p.usable() and _has(p.warnings, "нет размеров") and p.slots_of(&"door").is_empty())
	ns.free()

	var empty_root := Node3D.new()
	empty_root.set_meta("extras", {"role": "bld_pack", "style": "e"})
	p = BuildingPack.read(empty_root, &"e")
	_check("битый: корень без элементов не пригоден", not p.usable() and p.errors.is_empty() and _has(p.warnings, "нет ни одного блока"))
	empty_root.free()


func _has(lines: PackedStringArray, frag: String) -> bool:
	for l in lines:
		if l.contains(frag):
			return true
	return false


# --- каталог ---

func _test_catalog_missing() -> void:
	BuildingCatalog.reload()
	var p := BuildingCatalog.pack(&"no_such_pack")
	_check("каталог: нет файла, пакет не null и не пригоден", p != null and not p.usable() and not p.errors.is_empty())
	_check("каталог: путь пакета", BuildingCatalog.pack_path(&"ref") == "res://data/buildings/packs/ref/ref.glb")
	_check("каталог: ответ кэшируется", BuildingCatalog.pack(&"no_such_pack") == p)
	BuildingCatalog.reload()
	_check("каталог: reload сбрасывает кэш", BuildingCatalog.pack(&"no_such_pack") != p)


func _test_catalog_ref() -> void:
	BuildingCatalog.reload()
	if not ResourceLoader.exists(BuildingCatalog.pack_path(REF_ID)):
		print("SKIP каталог: %s не импортирован (откройте проект в редакторе один раз)" % BuildingCatalog.pack_path(REF_ID))
		return
	_check("каталог: ref в списке пакетов", BuildingCatalog.ids().has(REF_ID), str(BuildingCatalog.ids()))
	var p := BuildingCatalog.pack(REF_ID)
	_check("ref.glb: пакет пригоден", p.usable(), str(p.errors))
	_check("ref.glb: нет ошибок и предупреждений", p.errors.is_empty() and p.warnings.is_empty(), str(p.warnings))
	_check("ref.glb: style, module, источник", p.style == "ref" and is_equal_approx(p.module, 0.5) and p.source == BuildingCatalog.pack_path(REF_ID))
	_check("ref.glb: семь элементов (6 блоков, окно)", p.elements.size() == 7, str(p.elements.keys()))
	var span := p.block(&"blk_wall_span_low")
	_check("ref.glb: блок стены 2 x 3 x 0.5", span != null and span.aabb.size.is_equal_approx(Vector3(2.0, 3.0, 0.5)), str(span.aabb if span else null))
	_check("ref.glb: origin блока в углу", span != null and span.aabb.position.is_equal_approx(Vector3(0, 0, -0.5)), str(span.aabb if span else null))
	_check("ref.glb: блок красится как стена", span != null and span.surface_group.size() == 1 and span.surface_group[0] == BuildingStyles.Surf.WALL)
	_check("ref.glb: слот окна 1.0 x 1.2 в (1, 1.5, 0)", span != null and span.slots.size() == 1 and span.slots[0]["size"].is_equal_approx(Vector2(1.0, 1.2)) and span.slots[0]["position"].is_equal_approx(Vector3(1.0, 1.5, 0.0)), str(span.slots if span else null))
	var found := p.block(&"blk_found_span")
	_check("ref.glb: фундамент 2 x 0.5 x 0.5, цоколь", found != null and found.aabb.size.is_equal_approx(Vector3(2.0, 0.5, 0.5)) and found.surface_group[0] == BuildingStyles.Surf.PLINTH)
	var roof := p.block(&"blk_roof_slope")
	_check("ref.glb: скат красится как крыша", roof != null and roof.surface_group[0] == BuildingStyles.Surf.ROOF)
	var wins := p.details(&"window")
	_check("ref.glb: окно, две поверхности", wins.size() == 1 and wins[0].surface_group.size() == 2 and wins[0].surface_group[0] == BuildingStyles.Surf.TRIM and wins[0].surface_group[1] == BuildingStyles.Surf.GLASS)
	_check("ref.glb: окно по правилу origin (центр, задняя грань)", wins.size() == 1 and wins[0].aabb.get_center().is_equal_approx(Vector3(0.0, 0.0, wins[0].aabb.get_center().z)) and absf(wins[0].aabb.position.z) < 0.011, str(wins[0].aabb if wins.size() else null))
	_check("ref.glb: недостающие блоки заменит v1", p.missing_blocks().size() == 13 - 6, str(p.missing_blocks()))
	_check("ref.glb: validate() чист", BuildingCatalog.validate().is_empty(), str(BuildingCatalog.validate()))
	_check("ref.glb: второй вызов из кэша", BuildingCatalog.pack(REF_ID) == p)
