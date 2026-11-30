extends Node3D

# XX claude-library (новый файл)
## Проверка: надписи узлами Decal (ATTN_22 §22.7.2.1, этап D1, прототип): PaintInscriptions (кегль и размер по высоте буквы,
## картинка текста из SubViewport, постановка узла Decal с нужной ориентацией, снятие).
## Запуск: открыть tests/library_paint_inscriptions_test.tscn и нажать F6.
## Итог в Output: строки PASS/FAIL и «Library paint inscriptions: n/m».

var _ok := 0
var _all := 0


func _ready() -> void:
	_test_math()
	await _test_render()
	_test_place()
	print("Library paint inscriptions: %d/%d" % [_ok, _all])
	get_tree().quit(0 if _ok == _all else 1)


func _test_math() -> void:
	_check("кегль: короткая строка получает наибольший (256 px), очень длинная наименьший (24 px), средняя между",
		PaintInscriptions.fit_font_px(300.0) == PaintInscriptions.MAX_FONT_PX and PaintInscriptions.fit_font_px(100000.0) == PaintInscriptions.MIN_FONT_PX
		and PaintInscriptions.fit_font_px(4000.0) > PaintInscriptions.MIN_FONT_PX and PaintInscriptions.fit_font_px(4000.0) < PaintInscriptions.MAX_FONT_PX)
	var mpp := PaintInscriptions.meters_per_px(0.3, 256)
	_check("пиксель надписи при букве 30 см и кегле 256 px около 1.6 мм (%.2f мм)" % (mpp * 1000.0), absf(mpp * 1000.0 - 1.64) < 0.05)
	var s1 := PaintInscriptions.world_size(1000, 200, 100, 0.3, 1.0)
	var s2 := PaintInscriptions.world_size(1000, 200, 100, 0.3, 2.0)
	_check("размер в мире: масштаб модели 2 даёт вдвое больше, пропорции картинки сохранены (%.3f x %.3f)" % [s1.x, s1.y],
		absf(s2.x - 2.0 * s1.x) < 0.0001 and absf(s1.x / s1.y - 5.0) < 0.0001)


func _test_render() -> void:
	var d: Dictionary = await PaintInscriptions.render_text(self, "ЕСТ 12345")
	_check("картинка текста построена: текстура, размеры, кегль", not d.is_empty() and d["tex"] is ImageTexture and int(d["w"]) > 0 and int(d["h"]) > 0 and int(d["font_px"]) >= PaintInscriptions.MIN_FONT_PX)
	if d.is_empty():
		return
	var img: Image = (d["tex"] as ImageTexture).get_image()
	var solid := 0
	var all_white := true
	var corner_empty := img.get_pixel(0, 0).a < 0.05
	for y in img.get_height():
		for x in img.get_width():
			var c := img.get_pixel(x, y)
			if c.a > 0.5:
				solid += 1
			if c.a > 0.0 and (c.r < 0.99 or c.g < 0.99 or c.b < 0.99):
				all_white = false
	_check("в картинке есть буквы (%d непрозрачных px), фон прозрачный, буквы белые до краёв" % solid, solid > 100 and corner_empty and all_white)
	_check("размер текстуры совпадает с размером картинки (%dx%d)" % [int(d["w"]), int(d["h"])], (d["tex"] as ImageTexture).get_width() == int(d["w"]) and (d["tex"] as ImageTexture).get_height() == int(d["h"]))
	_check("пустой текст не строится", (await PaintInscriptions.render_text(self, "   ")).is_empty())


func _test_place() -> void:
	var node := PaintInscriptions.new()
	add_child(node)
	var tex := PaintDecals.texture("cross")
	var d := node.place(Vector3(1, 2, 3), Vector3(0, 0, 1), Vector3(1, 0, 0), tex, Vector2(2.0, 0.5), Color(1, 0, 0))
	var b := d.global_transform.basis
	_check("надпись на поверхности с нормалью +Z: ось Y декали это нормаль, X вдоль строки", b.y.is_equal_approx(Vector3(0, 0, 1)) and b.x.is_equal_approx(Vector3(1, 0, 0)))
	_check("«вверх» картинки это +Y мира (читается снаружи, не зеркально)", (-b.z).is_equal_approx(Vector3.UP))
	_check("позиция и размер: центр (1, 2, 3), ширина 2, высота 0.5, глубина в пределах", d.global_position.is_equal_approx(Vector3(1, 2, 3)) and is_equal_approx(d.size.x, 2.0) and is_equal_approx(d.size.z, 0.5)
		and d.size.y >= PaintInscriptions.DEPTH_MIN and d.size.y <= PaintInscriptions.DEPTH_MAX)
	_check("цвет букв это modulate декали", d.modulate.is_equal_approx(Color(1, 0, 0)))
	var tilted := node.place(Vector3.ZERO, Vector3(0, 0, 1), Vector3(1, 0, 1), tex, Vector2(1, 1), Color.WHITE)
	_check("направление строки с составляющей вдоль нормали проецируется в касательную плоскость (ось X перпендикулярна нормали)", absf(tilted.global_transform.basis.x.dot(Vector3(0, 0, 1))) < 0.0001)
	var two := node.count() == 2
	var removed := node.remove_last()
	var one := node.count() == 1
	node.clear()
	_check("счётчик: две надписи, снять последнюю: одна, снять все: ноль, снимать больше нечего", two and removed and one and node.count() == 0 and not node.remove_last())
	node.queue_free()


func _check(title: String, cond: bool) -> void:
	_all += 1
	if cond:
		_ok += 1
		print("PASS  ", title)
	else:
		print("FAIL  ", title)
