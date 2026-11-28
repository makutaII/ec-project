@tool
extends EditorScript

###########################
## Проверка карты позиций кисти: треугольник меньше текселя не выпадает из карты (PaintBake.bake)
###########################
## Запуск: открыть файл, File → Run (Ctrl+Shift+X). Сцена и модель не нужны: поверхность из двух треугольников в памяти.
## Раньше тексель отдавался треугольнику только если центр текселя попадал внутрь него, мелкие грани (UV2 из Lightmap Pack,
## скругления) оставались без текселей, и кисть не находила их поверхность. Итог в Output: «OK» или список ошибок.


func _run() -> void:
	var errors: Array[String] = []
	var res := 64

	# Крупный треугольник в углу листа и крошечный (в 0.03 текселя) в стороне от него
	var verts := PackedVector3Array([
			Vector3(0, 0, 0), Vector3(1, 0, 0), Vector3(0, 1, 0),
			Vector3(5, 5, 5), Vector3(5.1, 5, 5), Vector3(5, 5.1, 5)])
	var uv2 := PackedVector2Array([
			Vector2(0.05, 0.05), Vector2(0.45, 0.05), Vector2(0.05, 0.45),
			Vector2(0.7013, 0.5019), Vector2(0.7018, 0.5019), Vector2(0.7013, 0.5024)])
	var surf := {"verts": verts, "uv2": uv2, "norms": PackedVector3Array(), "idx": PackedInt32Array(),
			"uv1": PackedVector2Array(), "surface": 0}
	var r := PaintBake.bake([surf], res)

	_check(errors, "запекание удалось", r["ok"])
	_eq(errors, "треугольников", r["tris"], 2)
	_eq(errors, "мелких с текселем под центроидом", r["tiny"], 1)

	# Тексель под центроидом крошечного треугольника: u = 0.70147 -> 44, v = 0.50207 -> 32
	var o := (32 * res + 44) * 4
	var pos: PackedFloat32Array = r["pos"]
	_near(errors, "покрыт (a = 1)", pos[o + 3], 1.0)
	_near(errors, "позиция в центроиде x", pos[o], 5.0 + 0.1 / 3.0)
	_near(errors, "позиция в центроиде y", pos[o + 1], 5.0 + 0.1 / 3.0)
	_near(errors, "позиция в центроиде z", pos[o + 2], 5.0)

	# Крупный треугольник покрыт как раньше: много текселей, а мелкий добавил ровно один
	_check(errors, "крупный треугольник покрыт", int(r["covered"]) > 200)

	# Без мелкого треугольника тексель в той точке пуст (проверка, что он взялся именно из мелкого)
	var only_big := {"verts": verts.slice(0, 3), "uv2": uv2.slice(0, 3), "norms": PackedVector3Array(),
			"idx": PackedInt32Array(), "uv1": PackedVector2Array(), "surface": 0}
	var r2 := PaintBake.bake([only_big], res)
	_eq(errors, "без мелкого: покрытых на один меньше", int(r["covered"]) - 1, int(r2["covered"]))
	_eq(errors, "без мелкого: tiny = 0", r2["tiny"], 0)

	if errors.is_empty():
		print("OK: треугольник меньше текселя получает тексель в карте позиций кисти")
	else:
		print("ОШИБКИ (%d):" % errors.size())
		for e in errors:
			print("  - ", e)


func _check(errors: Array[String], name: String, ok: bool) -> void:
	if not ok:
		errors.append(name)


func _eq(errors: Array[String], name: String, got: Variant, want: Variant) -> void:
	if got != want:
		errors.append("%s: получили %s, ждали %s" % [name, got, want])


func _near(errors: Array[String], name: String, got: float, want: float, tol := 0.0001) -> void:
	if absf(got - want) > tol:
		errors.append("%s: получили %s, ждали %s" % [name, got, want])
