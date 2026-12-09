extends Node3D

# XX claude-library (новый файл)
## Проверка: луч в точку модели без движка кисти (ModelPick, ATTN_22 I7a): опорный меш, ближайшее попадание, невидимые меши,
## пространство опорного меша, промах. Рендер не нужен, но узлы и камера стоят в дереве.
## Запуск: tests/library_model_pick_test.tscn, F6. Итог в Output: строки PASS/FAIL и «Library model pick: n/m».

var _ok := 0
var _all := 0
var _camera: Camera3D


func _ready() -> void:
	_camera = Camera3D.new()
	add_child(_camera)
	_camera.position = Vector3(0, 0, 5)
	_camera.current = true
	await get_tree().process_frame
	await _test_target_rule()
	await _test_hits()
	await _test_rotated_target()
	_test_empty()
	print("Library model pick: %d/%d" % [_ok, _all])
	get_tree().quit(0 if _ok == _all else 1)


func _mesh(mesh: Mesh, pos: Vector3, title: String) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.name = title
	add_child(mi)
	mi.position = pos
	return mi


func _box(size: Vector3) -> BoxMesh:
	var b := BoxMesh.new()
	b.size = size
	return b


func _sphere(r: float) -> SphereMesh:
	var s := SphereMesh.new()
	s.radius = r
	s.height = r * 2.0
	return s


## Точка экрана, в которую проецируется точка мира
func _screen(world: Vector3) -> Vector2:
	return _camera.unproject_position(world)


func _test_target_rule() -> void:
	var body := _mesh(_box(Vector3(2, 1, 1)), Vector3.ZERO, "Body")
	var ball := _mesh(_sphere(0.3), Vector3(4, 0, 0), "Ball")
	_check("vertex_count: у шара вершин больше, чем у коробки; у null ноль", ModelPick.vertex_count(ball.mesh) > ModelPick.vertex_count(body.mesh) and ModelPick.vertex_count(null) == 0)
	_check("seed_of: больше всего вершин (шар); пустой список даёт -1; при равенстве первый",
		ModelPick.seed_of([body, ball]) == 1 and ModelPick.seed_of([]) == -1 and ModelPick.seed_of([body, body]) == 0)
	var pick := ModelPick.make([body, ball])
	_check("опорный меш: самый крупный по вершинам (модель без UV2 тоже строится, без карты и потока)", pick.is_built and pick.target == ball and pick.meshes.size() == 2)
	body.queue_free()
	ball.queue_free()
	await get_tree().process_frame


func _test_hits() -> void:
	var body := _mesh(_box(Vector3(2, 1, 1)), Vector3.ZERO, "Body")
	var ball := _mesh(_sphere(0.3), Vector3(4, 0, 0), "Ball")
	var pick := ModelPick.make([body, ball])
	var hit := pick.raycast(_camera, _screen(Vector3(0, 0, 0.5)))
	_check("луч в переднюю грань коробки: попадание в Body, позиция в пространстве шара (мир минус (4, 0, 0)), нормаль к камере",
		not hit.is_empty() and hit["mesh"] == body and (hit["position"] as Vector3).is_equal_approx(Vector3(-4, 0, 0.5)) and (hit["normal"] as Vector3).is_equal_approx(Vector3(0, 0, 1)))
	var sh := pick.raycast(_camera, _screen(Vector3(4, 0, 0.3)))
	_check("луч в шар: попадание в Ball на расстоянии радиуса от центра, нормаль наружу к камере",
		not sh.is_empty() and sh["mesh"] == ball and absf((sh["position"] as Vector3).length() - 0.3) < 0.02 and (sh["normal"] as Vector3).dot(Vector3(0, 0, 1)) > 0.95)
	_check("луч мимо всего (угол экрана): пусто", pick.raycast(_camera, Vector2.ZERO).is_empty())
	var front := _mesh(_box(Vector3(1, 1, 0.2)), Vector3(0, 0, 1.0), "Front")
	var pick2 := ModelPick.make([body, ball, front])
	var near := pick2.raycast(_camera, _screen(Vector3(0, 0, 0.5)))
	_check("два меша на луче: берётся ближайший к камере (Front, плоскость z = 1.1)", not near.is_empty() and near["mesh"] == front and absf((near["position"] as Vector3).z - 1.1) < 0.001)
	front.visible = false
	var behind := pick2.raycast(_camera, _screen(Vector3(0, 0, 0.5)))
	_check("невидимый меш луч пропускает: снова Body", not behind.is_empty() and behind["mesh"] == body)
	_check("без камеры луч даёт пусто, без ошибок", pick.raycast(null, Vector2.ZERO).is_empty())
	body.queue_free()
	ball.queue_free()
	front.queue_free()
	await get_tree().process_frame


func _test_rotated_target() -> void:
	var body := _mesh(_box(Vector3(2, 1, 1)), Vector3.ZERO, "Body")
	var ball := _mesh(_sphere(0.3), Vector3(4, 0, 0), "Ball")
	ball.rotation = Vector3(0, deg_to_rad(90.0), 0)
	var pick := ModelPick.make([body, ball])
	var hit := pick.raycast(_camera, _screen(Vector3(0, 0, 0.5)))
	var inv := ball.global_transform.affine_inverse()
	_check("опорный меш повёрнут: позиция и нормаль в его осях (обратная поза), как у записей надписей",
		not hit.is_empty() and (hit["position"] as Vector3).is_equal_approx(inv * Vector3(0, 0, 0.5)) and (hit["normal"] as Vector3).is_equal_approx(inv.basis * Vector3(0, 0, 1)))
	body.queue_free()
	ball.queue_free()
	await get_tree().process_frame


func _test_empty() -> void:
	var none := ModelPick.make([])
	_check("пустой список: не построен, луч пусто", not none.is_built and none.target == null and none.raycast(_camera, Vector2(100, 100)).is_empty())
	var bare := MeshInstance3D.new()
	add_child(bare)
	var no_mesh := ModelPick.make([bare, null, "не узел"])
	_check("меш без геометрии, null и не узел пропускаются без ошибок", not no_mesh.is_built)
	bare.queue_free()


func _check(title: String, cond: bool) -> void:
	_all += 1
	if cond:
		_ok += 1
		print("PASS  ", title)
	else:
		print("FAIL  ", title)
